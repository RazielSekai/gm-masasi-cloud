-- CORE-01A: derive encounter NPCs only from active GM-memory presence.
BEGIN;
ALTER TABLE gm_combat.encounters ADD COLUMN IF NOT EXISTS source_memory_revision bigint;

DO $precheck$
BEGIN
  IF to_regprocedure('public.dnd_npc_key_from_name_a1632(text)') IS NULL
     OR to_regclass('public.narrative_session_state') IS NULL
     OR to_regclass('public.dnd_atlas_entries') IS NULL THEN
    RAISE EXCEPTION 'V5_ACTIVE_SCENE_NPC_SOURCE_MISSING';
  END IF;
END;
$precheck$;

CREATE OR REPLACE FUNCTION gm_combat.create_encounter_v1(
  p_room_id uuid,
  p_world_id uuid,
  p_campaign_id uuid,
  p_actor_user_id uuid,
  p_command_id uuid,
  p_operation_id uuid,
  p_request_id uuid,
  p_idempotency_key text,
  p_request_digest text,
  p_expected_revision bigint,
  p_npc_ids text[] DEFAULT ARRAY[]::text[]
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, gm_combat, public
AS $function$
DECLARE
  v_existing gm_combat.owner_command_receipts%ROWTYPE;
  v_room public.dnd_rooms%ROWTYPE;
  v_player_count integer;
  v_players jsonb;
  v_npcs jsonb := '[]'::jsonb;
  v_npc_ids text[] := ARRAY[]::text[];
  v_npc_record jsonb;
  v_npc_id text;
  v_npc_name text;
  v_npc_present boolean;
  v_memory_revision bigint;
  v_encounter_id uuid;
  v_event_id uuid;
  v_result_id uuid;
  v_receipt jsonb;
BEGIN
  IF current_setting('request.jwt.claim.role', true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_COMBAT_OWNER_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL
     OR p_actor_user_id IS NULL OR p_command_id IS NULL
     OR p_operation_id IS NULL OR p_request_id IS NULL
     OR p_idempotency_key IS NULL OR length(p_idempotency_key) NOT BETWEEN 8 AND 180
     OR p_request_digest IS NULL OR p_request_digest !~ '^sha256:[0-9a-f]{64}$'
     OR p_expected_revision IS NOT NULL THEN
    RAISE EXCEPTION 'V5_ENCOUNTER_COMMAND_INVALID';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM gm_runtime.room_scopes
     WHERE room_id=p_room_id AND world_id=p_world_id AND campaign_id=p_campaign_id
  ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','SCOPE_MISMATCH');
  END IF;
  -- Ignore no client-supplied NPC actor list; Combat derives it from server GM memory.
  IF coalesce(array_length(p_npc_ids,1),0) > 0 THEN
    RAISE EXCEPTION 'CLIENT_NPC_SELECTION_NOT_ALLOWED';
  END IF;

  PERFORM pg_advisory_xact_lock(
    hashtextextended('gm_combat:room:' || p_room_id::text, 0)
  );
  PERFORM pg_advisory_xact_lock(
    hashtextextended('gm_combat:idem:' || p_room_id::text || ':' || p_idempotency_key, 0)
  );

  SELECT * INTO v_existing
    FROM gm_combat.owner_command_receipts
   WHERE room_id = p_room_id AND idempotency_key = p_idempotency_key
   FOR UPDATE;

  IF FOUND THEN
    IF v_existing.request_digest <> p_request_digest
       OR v_existing.command_id <> p_command_id THEN
      RETURN jsonb_build_object('status','conflict','error_code','IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN jsonb_build_object(
      'contract_version','GM_OWNER_RESULT_V1',
      'status','duplicate',
      'request_id',p_request_id,
      'original_request_id',v_existing.request_id,
      'command_id',v_existing.command_id,
      'operation_id',v_existing.operation_id,
      'request_digest',v_existing.request_digest,
      'result_id',v_existing.result_id,
      'resulting_revision',v_existing.resulting_revision,
      'committed_event_ids',to_jsonb(v_existing.committed_event_ids),
      'receipt',v_existing.receipt,
      'retry_policy',jsonb_build_object(
        'retryable',false,'same_command_only',true,'action','do_not_retry','retry_after_ms',null
      )
    );
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE id = p_room_id
   FOR SHARE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','rejected','error_code','ROOM_NOT_FOUND');
  END IF;

  IF coalesce(v_room.gm_memory->>'revision','') ~ '^[0-9]+
         coalesce(jsonb_agg(
           jsonb_build_object(
             'actor_id',p.id::text,
             'display_name',p.display_name,
             'actor_type','player'
           ) ORDER BY p.created_at,p.id
         ),'[]'::jsonb)
    INTO v_player_count,v_players
    FROM public.dnd_players p
   WHERE p.room_id = p_room_id AND p.role = 'player';

  IF v_player_count < 1 OR v_player_count > 8 THEN
    RETURN jsonb_build_object('status','rejected','error_code','PLAYER_ROSTER_LIMIT',
      'player_count',v_player_count,'allowed_min',1,'allowed_max',8);
  END IF;

  -- Only NPCs explicitly marked present in this room's GM memory are added.
  -- Atlas contents alone are never treated as an encounter roster.
  FOR v_npc_record IN
    SELECT value
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_room.gm_memory->'npcs') = 'array'
             THEN v_room.gm_memory->'npcs' ELSE '[]'::jsonb END
      ) AS item(value)
  LOOP
    v_npc_present :=
      v_npc_record->'in_scene' = 'true'::jsonb OR
      v_npc_record->'is_present' = 'true'::jsonb OR
      v_npc_record->'present' = 'true'::jsonb OR
      lower(coalesce(v_npc_record->>'scene_presence','')) = 'present';

    IF v_npc_present THEN
      v_npc_id := coalesce(
        nullif(v_npc_record->>'key',''),
        CASE WHEN v_npc_record->>'id' LIKE 'npc:%' THEN v_npc_record->>'id' END,
        CASE WHEN v_npc_record->>'npc_id' LIKE 'npc:%' THEN v_npc_record->>'npc_id' END,
        public.dnd_npc_key_from_name_a1632(v_npc_record->>'name')
      );
      IF v_npc_id IS NULL OR v_npc_id !~ '^npc:[a-z0-9]+(-[a-z0-9]+)*
    SELECT 1 FROM gm_combat.encounters
     WHERE room_id = p_room_id AND status IN ('collecting_initiative','active','paused')
  ) THEN
    RETURN jsonb_build_object('status','conflict','error_code','ACTIVE_ENCOUNTER_EXISTS');
  END IF;

  v_encounter_id := gen_random_uuid();
  v_event_id := gen_random_uuid();
  v_result_id := gen_random_uuid();

  INSERT INTO gm_combat.encounters(
    encounter_id,room_id,world_id,campaign_id,status,revision,roster_snapshot,
    source_scene_revision,source_memory_revision,created_by
  ) VALUES (
    v_encounter_id,p_room_id,p_world_id,p_campaign_id,'collecting_initiative',1,
    jsonb_build_object(
      'players',v_players,'npcs',v_npcs,
      'source','dnd_players.id+gm_memory.active_presence',
      'source_memory_revision',v_memory_revision
    ),
    NULL,v_memory_revision,p_actor_user_id
  );

  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES (
    v_event_id,p_operation_id,p_command_id,v_encounter_id,p_world_id,p_campaign_id,p_room_id,
    1,1,'combat.encounter_created',
    jsonb_build_object(
      'encounter_id',v_encounter_id,
      'world_id',p_world_id,
      'campaign_id',p_campaign_id,
      'room_id',p_room_id,
      'status','collecting_initiative',
      'revision',1,
      'player_actor_ids',coalesce((
        SELECT jsonb_agg((x.value->>'actor_id') ORDER BY x.value->>'actor_id')
          FROM jsonb_array_elements(v_players) AS x(value)
      ),'[]'::jsonb),
      'npc_actor_ids',coalesce((
        SELECT jsonb_agg(x.value->>'actor_id' ORDER BY x.value->>'actor_id')
          FROM jsonb_array_elements(v_npcs) AS x(value)
      ),'[]'::jsonb),
      'source_memory_revision',v_memory_revision
    ),
    'room'
  );

  INSERT INTO gm_combat.transactional_outbox(
    event_id,aggregate_id,world_id,campaign_id,room_id,aggregate_revision,topic,payload,status
  ) VALUES (
    v_event_id,v_encounter_id,p_world_id,p_campaign_id,p_room_id,1,'combat.encounter_created',
    jsonb_build_object('event_id',v_event_id,'encounter_id',v_encounter_id,
      'world_id',p_world_id,'campaign_id',p_campaign_id,'room_id',p_room_id,
      'operation_id',p_operation_id,'aggregate_revision',1,
      'event_type','combat.encounter_created',
      'npc_actor_ids',coalesce((
        SELECT jsonb_agg(x.value->>'actor_id' ORDER BY x.value->>'actor_id')
          FROM jsonb_array_elements(v_npcs) AS x(value)
      ),'[]'::jsonb),
      'source_memory_revision',v_memory_revision),
    'pending'
  );

  v_receipt := jsonb_build_object(
    'encounter_id',v_encounter_id,
    'room_id',p_room_id,
    'world_id',p_world_id,
    'campaign_id',p_campaign_id,
    'status','collecting_initiative',
    'revision',1,
    'roster',jsonb_build_object('players',v_players,'npcs',v_npcs),
    'source_scene_revision',NULL,
    'source_memory_revision',v_memory_revision
  );

  INSERT INTO gm_combat.owner_command_receipts(
    command_id,operation_id,room_id,world_id,campaign_id,request_id,
    idempotency_key,request_digest,status,result_id,resulting_revision,committed_event_ids,receipt
  ) VALUES (
    p_command_id,p_operation_id,p_room_id,p_world_id,p_campaign_id,p_request_id,
    p_idempotency_key,p_request_digest,
    'committed',v_result_id,1,ARRAY[v_event_id],v_receipt
  );

  RETURN jsonb_build_object(
    'contract_version','GM_OWNER_RESULT_V1',
    'status','committed',
    'request_id',p_request_id,
    'command_id',p_command_id,
    'operation_id',p_operation_id,
    'request_digest',p_request_digest,
    'result_id',v_result_id,
    'owner_engine','combat',
    'resulting_revision',1,
    'committed_event_ids',jsonb_build_array(v_event_id),
    'receipt',v_receipt,
    'error_code',NULL,
    'retry_policy',jsonb_build_object(
      'retryable',false,'same_command_only',true,'action','do_not_retry','retry_after_ms',NULL
    ),
    'completed_at',clock_timestamp()
  );
END;
$function$;
 THEN
    v_memory_revision := (v_room.gm_memory->>'revision')::bigint;
  END IF;

  SELECT count(*),
         coalesce(jsonb_agg(
           jsonb_build_object(
             'actor_id',p.id::text,
             'display_name',p.display_name,
             'actor_type','player'
           ) ORDER BY p.created_at,p.id
         ),'[]'::jsonb)
    INTO v_player_count,v_players
    FROM public.dnd_players p
   WHERE p.room_id = p_room_id AND p.role = 'player';

  IF v_player_count < 1 OR v_player_count > 8 THEN
    RETURN jsonb_build_object('status','rejected','error_code','PLAYER_ROSTER_LIMIT',
      'player_count',v_player_count,'allowed_min',1,'allowed_max',8);
  END IF;

  IF EXISTS (
    SELECT 1 FROM gm_combat.encounters
     WHERE room_id = p_room_id AND status IN ('collecting_initiative','active','paused')
  ) THEN
    RETURN jsonb_build_object('status','conflict','error_code','ACTIVE_ENCOUNTER_EXISTS');
  END IF;

  v_encounter_id := gen_random_uuid();
  v_event_id := gen_random_uuid();
  v_result_id := gen_random_uuid();

  INSERT INTO gm_combat.encounters(
    encounter_id,room_id,world_id,campaign_id,status,revision,roster_snapshot,
    source_scene_revision,created_by
  ) VALUES (
    v_encounter_id,p_room_id,p_world_id,p_campaign_id,'collecting_initiative',1,
    jsonb_build_object('players',v_players,'npcs','[]'::jsonb,'source','dnd_players.id'),
    NULL,p_actor_user_id
  );

  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES (
    v_event_id,p_operation_id,p_command_id,v_encounter_id,p_world_id,p_campaign_id,p_room_id,
    1,1,'combat.encounter_created',
    jsonb_build_object(
      'encounter_id',v_encounter_id,
      'world_id',p_world_id,
      'campaign_id',p_campaign_id,
      'room_id',p_room_id,
      'status','collecting_initiative',
      'revision',1,
      'player_actor_ids',coalesce((
        SELECT jsonb_agg((x.value->>'actor_id') ORDER BY x.value->>'actor_id')
          FROM jsonb_array_elements(v_players) AS x(value)
      ),'[]'::jsonb),
      'npc_actor_ids','[]'::jsonb
    ),
    'room'
  );

  INSERT INTO gm_combat.transactional_outbox(
    event_id,aggregate_id,world_id,campaign_id,room_id,aggregate_revision,topic,payload,status
  ) VALUES (
    v_event_id,v_encounter_id,p_world_id,p_campaign_id,p_room_id,1,'combat.encounter_created',
    jsonb_build_object('event_id',v_event_id,'encounter_id',v_encounter_id,
      'world_id',p_world_id,'campaign_id',p_campaign_id,'room_id',p_room_id,
      'operation_id',p_operation_id,'aggregate_revision',1,
      'event_type','combat.encounter_created'),
    'pending'
  );

  v_receipt := jsonb_build_object(
    'encounter_id',v_encounter_id,
    'room_id',p_room_id,
    'world_id',p_world_id,
    'campaign_id',p_campaign_id,
    'status','collecting_initiative',
    'revision',1,
    'roster',jsonb_build_object('players',v_players,'npcs','[]'::jsonb),
    'source_scene_revision',NULL
  );

  INSERT INTO gm_combat.owner_command_receipts(
    command_id,operation_id,room_id,world_id,campaign_id,request_id,
    idempotency_key,request_digest,status,result_id,resulting_revision,committed_event_ids,receipt
  ) VALUES (
    p_command_id,p_operation_id,p_room_id,p_world_id,p_campaign_id,p_request_id,
    p_idempotency_key,p_request_digest,
    'committed',v_result_id,1,ARRAY[v_event_id],v_receipt
  );

  RETURN jsonb_build_object(
    'contract_version','GM_OWNER_RESULT_V1',
    'status','committed',
    'request_id',p_request_id,
    'command_id',p_command_id,
    'operation_id',p_operation_id,
    'request_digest',p_request_digest,
    'result_id',v_result_id,
    'owner_engine','combat',
    'resulting_revision',1,
    'committed_event_ids',jsonb_build_array(v_event_id),
    'receipt',v_receipt,
    'error_code',NULL,
    'retry_policy',jsonb_build_object(
      'retryable',false,'same_command_only',true,'action','do_not_retry','retry_after_ms',NULL
    ),
    'completed_at',clock_timestamp()
  );
END;
$function$;
 THEN
        RAISE EXCEPTION 'ACTIVE_SCENE_NPC_ID_INVALID';
      END IF;
      IF v_npc_id = ANY(v_npc_ids) THEN
        RAISE EXCEPTION 'ACTIVE_SCENE_NPC_DUPLICATE';
      END IF;
      IF coalesce(array_length(v_npc_ids,1),0) >= 8 THEN
        RAISE EXCEPTION 'ACTIVE_SCENE_NPC_LIMIT';
      END IF;

      IF NOT EXISTS (
        SELECT 1 FROM public.dnd_atlas_entries a
         WHERE a.room_id=p_room_id AND a.entry_type='npc' AND a.entry_key=v_npc_id
      ) AND NOT EXISTS (
        SELECT 1
          FROM jsonb_array_elements(
            CASE WHEN jsonb_typeof(v_room.gm_memory->'npcs')='array'
                 THEN v_room.gm_memory->'npcs' ELSE '[]'::jsonb END
          ) AS n(value)
         WHERE coalesce(
           nullif(n.value->>'key',''),
           CASE WHEN n.value->>'id' LIKE 'npc:%' THEN n.value->>'id' END,
           CASE WHEN n.value->>'npc_id' LIKE 'npc:%' THEN n.value->>'npc_id' END,
           public.dnd_npc_key_from_name_a1632(n.value->>'name')
         )=v_npc_id
      ) THEN
        RAISE EXCEPTION 'ACTIVE_SCENE_NPC_OUTSIDE_ROOM';
      END IF;

      v_npc_ids := array_append(v_npc_ids,v_npc_id);
      v_npc_name := left(btrim(coalesce(nullif(v_npc_record->>'name',''),v_npc_id)),80);
      v_npcs := v_npcs || jsonb_build_array(jsonb_build_object(
        'actor_id',v_npc_id,'display_name',v_npc_name,
        'actor_type','npc','source','gm_memory.active_presence'
      ));
    END IF;
  END LOOP;

  IF EXISTS (
    SELECT 1 FROM gm_combat.encounters
     WHERE room_id = p_room_id AND status IN ('collecting_initiative','active','paused')
  ) THEN
    RETURN jsonb_build_object('status','conflict','error_code','ACTIVE_ENCOUNTER_EXISTS');
  END IF;

  v_encounter_id := gen_random_uuid();
  v_event_id := gen_random_uuid();
  v_result_id := gen_random_uuid();

  INSERT INTO gm_combat.encounters(
    encounter_id,room_id,world_id,campaign_id,status,revision,roster_snapshot,
    source_scene_revision,created_by
  ) VALUES (
    v_encounter_id,p_room_id,p_world_id,p_campaign_id,'collecting_initiative',1,
    jsonb_build_object('players',v_players,'npcs','[]'::jsonb,'source','dnd_players.id'),
    NULL,p_actor_user_id
  );

  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES (
    v_event_id,p_operation_id,p_command_id,v_encounter_id,p_world_id,p_campaign_id,p_room_id,
    1,1,'combat.encounter_created',
    jsonb_build_object(
      'encounter_id',v_encounter_id,
      'world_id',p_world_id,
      'campaign_id',p_campaign_id,
      'room_id',p_room_id,
      'status','collecting_initiative',
      'revision',1,
      'player_actor_ids',coalesce((
        SELECT jsonb_agg((x.value->>'actor_id') ORDER BY x.value->>'actor_id')
          FROM jsonb_array_elements(v_players) AS x(value)
      ),'[]'::jsonb),
      'npc_actor_ids','[]'::jsonb
    ),
    'room'
  );

  INSERT INTO gm_combat.transactional_outbox(
    event_id,aggregate_id,world_id,campaign_id,room_id,aggregate_revision,topic,payload,status
  ) VALUES (
    v_event_id,v_encounter_id,p_world_id,p_campaign_id,p_room_id,1,'combat.encounter_created',
    jsonb_build_object('event_id',v_event_id,'encounter_id',v_encounter_id,
      'world_id',p_world_id,'campaign_id',p_campaign_id,'room_id',p_room_id,
      'operation_id',p_operation_id,'aggregate_revision',1,
      'event_type','combat.encounter_created'),
    'pending'
  );

  v_receipt := jsonb_build_object(
    'encounter_id',v_encounter_id,
    'room_id',p_room_id,
    'world_id',p_world_id,
    'campaign_id',p_campaign_id,
    'status','collecting_initiative',
    'revision',1,
    'roster',jsonb_build_object('players',v_players,'npcs','[]'::jsonb),
    'source_scene_revision',NULL
  );

  INSERT INTO gm_combat.owner_command_receipts(
    command_id,operation_id,room_id,world_id,campaign_id,request_id,
    idempotency_key,request_digest,status,result_id,resulting_revision,committed_event_ids,receipt
  ) VALUES (
    p_command_id,p_operation_id,p_room_id,p_world_id,p_campaign_id,p_request_id,
    p_idempotency_key,p_request_digest,
    'committed',v_result_id,1,ARRAY[v_event_id],v_receipt
  );

  RETURN jsonb_build_object(
    'contract_version','GM_OWNER_RESULT_V1',
    'status','committed',
    'request_id',p_request_id,
    'command_id',p_command_id,
    'operation_id',p_operation_id,
    'request_digest',p_request_digest,
    'result_id',v_result_id,
    'owner_engine','combat',
    'resulting_revision',1,
    'committed_event_ids',jsonb_build_array(v_event_id),
    'receipt',v_receipt,
    'error_code',NULL,
    'retry_policy',jsonb_build_object(
      'retryable',false,'same_command_only',true,'action','do_not_retry','retry_after_ms',NULL
    ),
    'completed_at',clock_timestamp()
  );
END;
$function$;
 THEN
    v_memory_revision := (v_room.gm_memory->>'revision')::bigint;
  END IF;

  SELECT count(*),
         coalesce(jsonb_agg(
           jsonb_build_object(
             'actor_id',p.id::text,
             'display_name',p.display_name,
             'actor_type','player'
           ) ORDER BY p.created_at,p.id
         ),'[]'::jsonb)
    INTO v_player_count,v_players
    FROM public.dnd_players p
   WHERE p.room_id = p_room_id AND p.role = 'player';

  IF v_player_count < 1 OR v_player_count > 8 THEN
    RETURN jsonb_build_object('status','rejected','error_code','PLAYER_ROSTER_LIMIT',
      'player_count',v_player_count,'allowed_min',1,'allowed_max',8);
  END IF;

  IF EXISTS (
    SELECT 1 FROM gm_combat.encounters
     WHERE room_id = p_room_id AND status IN ('collecting_initiative','active','paused')
  ) THEN
    RETURN jsonb_build_object('status','conflict','error_code','ACTIVE_ENCOUNTER_EXISTS');
  END IF;

  v_encounter_id := gen_random_uuid();
  v_event_id := gen_random_uuid();
  v_result_id := gen_random_uuid();

  INSERT INTO gm_combat.encounters(
    encounter_id,room_id,world_id,campaign_id,status,revision,roster_snapshot,
    source_scene_revision,created_by
  ) VALUES (
    v_encounter_id,p_room_id,p_world_id,p_campaign_id,'collecting_initiative',1,
    jsonb_build_object('players',v_players,'npcs','[]'::jsonb,'source','dnd_players.id'),
    NULL,p_actor_user_id
  );

  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES (
    v_event_id,p_operation_id,p_command_id,v_encounter_id,p_world_id,p_campaign_id,p_room_id,
    1,1,'combat.encounter_created',
    jsonb_build_object(
      'encounter_id',v_encounter_id,
      'world_id',p_world_id,
      'campaign_id',p_campaign_id,
      'room_id',p_room_id,
      'status','collecting_initiative',
      'revision',1,
      'player_actor_ids',coalesce((
        SELECT jsonb_agg((x.value->>'actor_id') ORDER BY x.value->>'actor_id')
          FROM jsonb_array_elements(v_players) AS x(value)
      ),'[]'::jsonb),
      'npc_actor_ids','[]'::jsonb
    ),
    'room'
  );

  INSERT INTO gm_combat.transactional_outbox(
    event_id,aggregate_id,world_id,campaign_id,room_id,aggregate_revision,topic,payload,status
  ) VALUES (
    v_event_id,v_encounter_id,p_world_id,p_campaign_id,p_room_id,1,'combat.encounter_created',
    jsonb_build_object('event_id',v_event_id,'encounter_id',v_encounter_id,
      'world_id',p_world_id,'campaign_id',p_campaign_id,'room_id',p_room_id,
      'operation_id',p_operation_id,'aggregate_revision',1,
      'event_type','combat.encounter_created'),
    'pending'
  );

  v_receipt := jsonb_build_object(
    'encounter_id',v_encounter_id,
    'room_id',p_room_id,
    'world_id',p_world_id,
    'campaign_id',p_campaign_id,
    'status','collecting_initiative',
    'revision',1,
    'roster',jsonb_build_object('players',v_players,'npcs','[]'::jsonb),
    'source_scene_revision',NULL
  );

  INSERT INTO gm_combat.owner_command_receipts(
    command_id,operation_id,room_id,world_id,campaign_id,request_id,
    idempotency_key,request_digest,status,result_id,resulting_revision,committed_event_ids,receipt
  ) VALUES (
    p_command_id,p_operation_id,p_room_id,p_world_id,p_campaign_id,p_request_id,
    p_idempotency_key,p_request_digest,
    'committed',v_result_id,1,ARRAY[v_event_id],v_receipt
  );

  RETURN jsonb_build_object(
    'contract_version','GM_OWNER_RESULT_V1',
    'status','committed',
    'request_id',p_request_id,
    'command_id',p_command_id,
    'operation_id',p_operation_id,
    'request_digest',p_request_digest,
    'result_id',v_result_id,
    'owner_engine','combat',
    'resulting_revision',1,
    'committed_event_ids',jsonb_build_array(v_event_id),
    'receipt',v_receipt,
    'error_code',NULL,
    'retry_policy',jsonb_build_object(
      'retryable',false,'same_command_only',true,'action','do_not_retry','retry_after_ms',NULL
    ),
    'completed_at',clock_timestamp()
  );
END;
$function$;


ALTER FUNCTION gm_combat.create_encounter_v1(uuid,uuid,uuid,uuid,uuid,uuid,uuid,text,text,bigint,text[]) OWNER TO postgres;

CREATE OR REPLACE FUNCTION gm_combat.get_active_encounter_v1(
  p_room_id uuid,
  p_world_id uuid,
  p_campaign_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, gm_combat, gm_runtime
AS $function$
DECLARE
  v_row gm_combat.encounters%ROWTYPE;
BEGIN
  IF current_setting('request.jwt.claim.role', true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_COMBAT_OWNER_SERVICE_REQUIRED';
  END IF;

  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL THEN
    RAISE EXCEPTION 'V5_ACTIVE_ENCOUNTER_SCOPE_REQUIRED';
  END IF;

  IF NOT EXISTS (
    SELECT 1
      FROM gm_runtime.room_scopes
     WHERE room_id=p_room_id
       AND world_id=p_world_id
       AND campaign_id=p_campaign_id
  ) THEN
    RETURN jsonb_build_object(
      'status','rejected',
      'error_code','SCOPE_MISMATCH'
    );
  END IF;

  SELECT *
    INTO v_row
    FROM gm_combat.encounters
   WHERE room_id=p_room_id
     AND world_id=p_world_id
     AND campaign_id=p_campaign_id
     AND status IN ('collecting_initiative','active','paused')
   ORDER BY created_at DESC, encounter_id
   LIMIT 1;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'contract_version','GM_OWNER_RESULT_V1',
      'status','not_found',
      'room_id',p_room_id,
      'world_id',p_world_id,
      'campaign_id',p_campaign_id,
      'encounter',NULL
    );
  END IF;

  RETURN jsonb_build_object(
    'contract_version','GM_OWNER_RESULT_V1',
    'status','found',
    'room_id',v_row.room_id,
    'world_id',v_row.world_id,
    'campaign_id',v_row.campaign_id,
    'encounter',jsonb_build_object(
      'encounter_id',v_row.encounter_id,
      'status',v_row.status,
      'revision',v_row.revision,
      'roster_snapshot',v_row.roster_snapshot,
      'source_scene_revision',v_row.source_scene_revision,
      'source_memory_revision',v_row.source_memory_revision,
      'created_by',v_row.created_by,
      'created_at',v_row.created_at,
      'updated_at',v_row.updated_at
    )
  );
END;
$function$;


ALTER FUNCTION gm_combat.get_active_encounter_v1(uuid,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_combat.get_active_encounter_v1(uuid,uuid,uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION gm_combat.get_active_encounter_v1(uuid,uuid,uuid) TO service_role;

NOTIFY pgrst, 'reload schema';
COMMIT;
