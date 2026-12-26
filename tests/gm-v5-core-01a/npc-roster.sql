-- CORE-01A active-scene NPC roster acceptance.
-- Runs only on a disposable PostgreSQL 17 fixture after V5 migrations.

DO $npc_roster$
DECLARE
  v_room uuid := '16000000-0000-4000-8000-000000000001';
  v_actor uuid := '70000000-0000-4000-8000-000000000001';
  v_operation uuid := '16100000-0000-4000-8000-000000000001';
  v_command uuid := '16200000-0000-4000-8000-000000000001';
  v_request uuid := '16300000-0000-4000-8000-000000000001';
  v_scope jsonb;
  v_world uuid;
  v_campaign uuid;
  v_result jsonb;
  v_read jsonb;
  v_roster jsonb;
  v_event jsonb;
  v_outbox jsonb;
  v_caught boolean;
  v_npc_ids text[];
BEGIN
  INSERT INTO public.dnd_rooms(
    id,room_code,invite_key,gm_key,room_name,turn_no,world_state,gm_memory
  ) VALUES (
    v_room,'GME2E16','fixture-invite-16','fixture-gm-16','Active scene NPC roster test',
    1,'Synthetic scene',
    jsonb_build_object(
      'version',1,
      'revision',42,
      'npcs',jsonb_build_array(
        jsonb_build_object('key','npc:goblin-scout','name','Goblin Scout','in_scene',false),
        jsonb_build_object('id','npc:bandit','name','Bandit','scene_presence','absent'),
        jsonb_build_object('key','npc:town-guard','name','Town Guard','present',true)
      )
    )
  );

  INSERT INTO public.dnd_players(id,room_id,display_name,role,character)
  VALUES
    ('16400000-0000-4000-8000-000000000001',v_room,'NPC Test Player One','player','{}'::jsonb),
    ('16400000-0000-4000-8000-000000000002',v_room,'NPC Test Player Two','player','{}'::jsonb);

  -- The Atlas contains an additional NPC which is not marked present in GM memory.
  INSERT INTO public.dnd_atlas_entries(room_id,entry_key,entry_type,name)
  VALUES
    (v_room,'npc:goblin-scout','npc','Goblin Scout'),
    (v_room,'npc:town-guard','npc','Town Guard'),
    (v_room,'npc:dragon','npc','Sleeping Dragon');

  -- This is the GM-validated scene selection produced by A16.32.
  -- Goblin Scout and Bandit are explicitly selected even though their memory
  -- presence flags are false; Town Guard is marked present but not selected.
  INSERT INTO public.narrative_session_state(room_id,active_scene_npc_ids)
  VALUES (v_room,'["npc:goblin-scout","npc:bandit"]'::jsonb);

  v_scope := public.gm_v5_ensure_room_scope_v1(v_room);
  v_world := (v_scope->>'world_id')::uuid;
  v_campaign := (v_scope->>'campaign_id')::uuid;

  -- Client-injected NPCs are rejected before any encounter mutation.
  v_caught := false;
  BEGIN
    PERFORM public.gm_v5_create_encounter_v1(
      v_room,v_world,v_campaign,v_actor,
      '16200000-0000-4000-8000-000000000009',
      '16100000-0000-4000-8000-000000000009',
      '16300000-0000-4000-8000-000000000009',
      'npc-roster-client-inject','sha256:' || repeat('9',64),NULL,
      ARRAY['npc:spoofed-client-id']::text[]
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM = 'CLIENT_NPC_SELECTION_NOT_ALLOWED';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN
    RAISE EXCEPTION 'V5_CLIENT_NPC_INJECTION_WAS_NOT_REJECTED';
  END IF;
  IF EXISTS (SELECT 1 FROM gm_combat.encounters WHERE room_id=v_room) THEN
    RAISE EXCEPTION 'V5_CLIENT_NPC_INJECTION_CREATED_AN_ENCOUNTER';
  END IF;

  v_result := public.gm_v5_create_encounter_v1(
    v_room,v_world,v_campaign,v_actor,v_command,v_operation,v_request,
    'npc-roster-active-scene','sha256:' || repeat('a',64),NULL,ARRAY[]::text[]
  );

  IF v_result->>'status' <> 'committed' THEN
    RAISE EXCEPTION 'V5_ACTIVE_SCENE_NPC_ENCOUNTER_FAILED: %',v_result;
  END IF;

  v_roster := v_result->'receipt'->'roster';
  IF jsonb_array_length(v_roster->'players') <> 2
     OR jsonb_array_length(v_roster->'npcs') <> 2 THEN
    RAISE EXCEPTION 'V5_ACTIVE_SCENE_NPC_ROSTER_SIZE_INVALID: %',v_roster;
  END IF;

  SELECT array_agg(x.value->>'actor_id' ORDER BY x.value->>'actor_id')
    INTO v_npc_ids
    FROM jsonb_array_elements(v_roster->'npcs') AS x(value);

  IF v_npc_ids IS DISTINCT FROM ARRAY['npc:bandit','npc:goblin-scout']::text[] THEN
    RAISE EXCEPTION 'V5_ACTIVE_SCENE_NPC_ROSTER_IDENTITY_INVALID: %',v_npc_ids;
  END IF;

  IF v_result->'receipt'->>'source_memory_revision' <> '42'
     OR v_result->'receipt'->>'source_npc_selection_updated_at' IS NULL
     OR jsonb_array_length(v_result->'receipt'->'roster'->'npcs') <> 2 THEN
    RAISE EXCEPTION 'V5_GM_NPC_SELECTION_SOURCE_NOT_SNAPSHOTTED: %',v_result->'receipt';
  END IF;

  SELECT payload INTO v_event
    FROM gm_combat.domain_events
   WHERE operation_id=v_operation AND event_type='combat.encounter_created';
  SELECT payload INTO v_outbox
    FROM gm_combat.transactional_outbox
   WHERE aggregate_id=(v_result->'receipt'->>'encounter_id')::uuid
     AND topic='combat.encounter_created';

  IF v_event IS NULL OR v_outbox IS NULL THEN
    RAISE EXCEPTION 'V5_ACTIVE_SCENE_NPC_EVENT_OR_OUTBOX_MISSING';
  END IF;
  IF v_event->'npc_actor_ids' IS DISTINCT FROM jsonb_build_array('npc:goblin-scout','npc:bandit')
     OR v_event->>'source_memory_revision' <> '42'
     OR v_outbox->'npc_actor_ids' IS DISTINCT FROM jsonb_build_array('npc:goblin-scout','npc:bandit')
     OR v_outbox->>'source_memory_revision' <> '42'
     OR v_event->>'source_npc_selection_updated_at'
          IS DISTINCT FROM v_outbox->>'source_npc_selection_updated_at'
     OR v_event->>'source_npc_selection_updated_at'
          IS DISTINCT FROM v_result->'receipt'->>'source_npc_selection_updated_at' THEN
    RAISE EXCEPTION 'V5_ACTIVE_SCENE_NPC_EVENT_OUTBOX_MISMATCH: event=% outbox=%',v_event,v_outbox;
  END IF;

  -- Changing the GM's current scene selection after encounter creation
  -- must not retroactively mutate the persisted encounter roster.
  UPDATE public.narrative_session_state
     SET active_scene_npc_ids='["npc:town-guard"]'::jsonb,
         updated_at=clock_timestamp()
   WHERE room_id=v_room;

  v_read := public.gm_v5_get_active_encounter_v1(v_room,v_world,v_campaign);
  IF v_read->>'status' <> 'found'
     OR v_read->'encounter'->'roster_snapshot'->'npcs' <> v_roster->'npcs'
     OR v_read->'encounter'->>'source_memory_revision' <> '42'
     OR v_read->'encounter'->>'source_npc_selection_updated_at'
          IS DISTINCT FROM v_result->'receipt'->>'source_npc_selection_updated_at' THEN
    RAISE EXCEPTION 'V5_ACTIVE_ENCOUNTER_READ_DID_NOT_RETURN_NPC_SNAPSHOT: %',v_read;
  END IF;

  IF EXISTS (
    SELECT 1
      FROM jsonb_array_elements(v_read->'encounter'->'roster_snapshot'->'npcs') AS n(value)
     WHERE n.value->>'actor_id' IN ('npc:town-guard','npc:dragon')
  ) THEN
    RAISE EXCEPTION 'V5_INACTIVE_OR_ATLAS_ONLY_NPC_WAS_AUTO_ENROLLED';
  END IF;
END;
$npc_roster$;
