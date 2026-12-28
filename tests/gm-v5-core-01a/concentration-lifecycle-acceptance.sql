-- V5 authoritative concentration lifecycle acceptance.
BEGIN;
DO $concentration_test$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_room_id uuid:='16000000-0000-4000-8000-000000000001';
  v_pc uuid:='16400000-0000-4000-8000-000000000001';
  v_user uuid:='71000000-0000-4000-8000-000000000001';
  v_encounter gm_combat.encounters%ROWTYPE;
  v_state gm_combat.combatant_states%ROWTYPE;
  v_player public.dnd_players%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_character jsonb;
  v_spellcasting jsonb;
  v_sheet jsonb;
  v_result jsonb;
  v_duplicate jsonb;
  v_pending jsonb;
  v_save_id uuid;
  v_receipt_id uuid;
  v_session_id uuid;
  v_event_id uuid;
  v_operation_id uuid;
  v_revision bigint;
  v_old_hp integer;
BEGIN
  SELECT * INTO v_room FROM public.dnd_rooms WHERE id=v_room_id;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'CONCENTRATION_TEST_ROOM_NOT_FOUND'; END IF;
  PERFORM set_config('request.jwt.claim.sub',v_user::text,true);

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active' ORDER BY updated_at DESC LIMIT 1 FOR UPDATE;
  SELECT * INTO v_player FROM public.dnd_players WHERE id=v_pc AND room_id=v_room.id FOR UPDATE;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_pc FOR UPDATE;
  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc::text FOR UPDATE;
  IF v_encounter.encounter_id IS NULL OR v_player.id IS NULL
     OR v_binding.member_id IS NULL OR v_state.actor_id IS NULL
     OR v_state.actor_type<>'player' THEN
    RAISE EXCEPTION 'CONCENTRATION_TEST_FIXTURE_INCOMPLETE';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM gm_combat.spell_catalog_v1
    WHERE spell_id='dancing_lights' AND status='verified' AND concentration=true) THEN
    RAISE EXCEPTION 'CONCENTRATION_TEST_SPELL_NOT_VERIFIED';
  END IF;

  -- Set a deterministic, low-CON approved test snapshot for a guaranteed failed save.
  v_spellcasting:=coalesce(v_player.character->'spellcasting','{}'::jsonb)
    || jsonb_build_object('concentration','dancing_lights',
      'concentrationStartedAt',clock_timestamp()::text,
      'concentrationDurationMultiplier',1);
  v_character:=v_player.character
    || jsonb_build_object('class','Wizard','level',1,
      'abilityScores',jsonb_build_object('str',10,'dex',10,'con',3,'int',10,'wis',10,'cha',10),
      'featChoices','[]'::jsonb)
    || jsonb_build_object('spellcasting',v_spellcasting);
  UPDATE public.dnd_players SET character=v_character WHERE id=v_pc AND room_id=v_room.id
    RETURNING * INTO v_player;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_pc FOR UPDATE;
  v_sheet:=v_player.character||jsonb_build_object('s02SkillRanks',
    coalesce(v_binding.approved_sheet->'s02SkillRanks','{}'::jsonb));
  UPDATE gm_s02.bindings SET approved_sheet=v_sheet,approved_revision=revision
   WHERE room_id=v_room.id AND member_id=v_pc;
  UPDATE gm_combat.combatant_states
     SET hit_points=1000,maximum_hit_points=1000,conditions='[]'::jsonb,
         sheet_snapshot=v_sheet,source_revision=(SELECT revision FROM gm_s02.bindings
           WHERE room_id=v_room.id AND member_id=v_pc)
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc::text;

  UPDATE gm_combat.encounters SET revision=revision+1,updated_at=clock_timestamp()
   WHERE encounter_id=v_encounter.encounter_id RETURNING revision INTO v_revision;
  v_event_id:=gen_random_uuid();
  v_operation_id:=gen_random_uuid();
  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES (
    v_event_id,v_operation_id,gen_random_uuid(),v_encounter.encounter_id,
    v_encounter.world_id,v_encounter.campaign_id,v_room.id,v_revision,1,
    'combat.spell.cast',
    jsonb_build_object('caster_member_id',v_pc,'spell_id','dancing_lights',
      'concentration',true,'concentration_now','dancing_lights'),
    'room'
  );
  SELECT concentration_id INTO v_session_id FROM gm_combat.concentration_sessions
   WHERE room_id=v_room.id AND caster_member_id=v_pc AND spell_id='dancing_lights'
     AND status='active' ORDER BY started_at DESC LIMIT 1;
  IF v_session_id IS NULL THEN RAISE EXCEPTION 'CONCENTRATION_SESSION_NOT_STARTED'; END IF;

  -- A separate damage event creates its own pending CON save. final_damage is
  -- post-resistance and before temporary HP absorption.
  UPDATE gm_combat.encounters SET revision=revision+1,updated_at=clock_timestamp()
   WHERE encounter_id=v_encounter.encounter_id RETURNING revision INTO v_revision;
  v_event_id:=gen_random_uuid();
  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES (
    v_event_id,gen_random_uuid(),gen_random_uuid(),v_encounter.encounter_id,
    v_encounter.world_id,v_encounter.campaign_id,v_room.id,v_revision,1,
    'combat.damage.applied',
    jsonb_build_object('effect',jsonb_build_object(
      'target_actor_id',v_pc::text,'final_damage',999,'amount',999,
      'damage_type','fire')),
    'room'
  );
  SELECT save_id INTO v_save_id FROM gm_combat.pending_concentration_saves
   WHERE source_event_id=v_event_id AND caster_member_id=v_pc;
  IF v_save_id IS NULL THEN RAISE EXCEPTION 'CONCENTRATION_DAMAGE_DID_NOT_QUEUE_SAVE'; END IF;
  IF (SELECT save_dc FROM gm_combat.pending_concentration_saves WHERE save_id=v_save_id)<>499 THEN
    RAISE EXCEPTION 'CONCENTRATION_DC_NOT_HALF_FINAL_DAMAGE';
  END IF;

  v_pending:=public.s02_get_pending_concentration_saves_v1(v_room.room_code,v_room.invite_key);
  IF v_pending->>'status'<>'ok'
     OR jsonb_array_length(v_pending->'pending')<>1
     OR v_pending->'pending'->0->>'save_id' IS DISTINCT FROM v_save_id::text THEN
    RAISE EXCEPTION 'CONCENTRATION_PENDING_PROJECTION_INVALID: %',v_pending;
  END IF;

  v_result:=public.s02_roll_concentration_save_v1(v_room.room_code,v_room.invite_key,v_save_id);
  IF v_result->>'status'<>'resolved'
     OR coalesce((v_result->>'success')::boolean,true)
     OR v_result->>'roll_authority'<>'s02_server'
     OR v_result->>'dc'<>'499'
     OR jsonb_array_length(v_result->'dice')<>1 THEN
    RAISE EXCEPTION 'CONCENTRATION_FAILED_SAVE_RESOLUTION_INVALID: %',v_result;
  END IF;
  IF coalesce((SELECT character->'spellcasting'->>'concentration'
    FROM public.dnd_players WHERE id=v_pc AND room_id=v_room.id),'')<>'' THEN
    RAISE EXCEPTION 'FAILED_CONCENTRATION_SAVE_DID_NOT_CLEAR_CHARACTER_STATE';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM gm_combat.concentration_sessions
    WHERE concentration_id=v_session_id AND status='broken'
      AND end_reason='concentration_save_failed') THEN
    RAISE EXCEPTION 'FAILED_CONCENTRATION_SAVE_DID_NOT_BREAK_SESSION';
  END IF;
  v_duplicate:=public.s02_roll_concentration_save_v1(v_room.room_code,v_room.invite_key,v_save_id);
  IF v_duplicate->>'status'<>'duplicate'
     OR v_duplicate->>'receipt_id' IS DISTINCT FROM v_result->>'receipt_id'
     OR v_duplicate->>'dice' IS DISTINCT FROM v_result->>'dice' THEN
    RAISE EXCEPTION 'CONCENTRATION_SAVE_REPLAY_REROLLED: %',v_duplicate;
  END IF;

  -- New concentration replaces the previous active session. This snapshot has
  -- Constitution proficiency and War Caster: success is guaranteed and two dice are rolled.
  SELECT * INTO v_player FROM public.dnd_players WHERE id=v_pc AND room_id=v_room.id FOR UPDATE;
  v_spellcasting:=coalesce(v_player.character->'spellcasting','{}'::jsonb)
    || jsonb_build_object('concentration','dancing_lights',
      'concentrationStartedAt',clock_timestamp()::text,
      'concentrationDurationMultiplier',1);
  v_character:=v_player.character
    || jsonb_build_object('class','Wizard','level',20,
      'abilityScores',jsonb_build_object('str',10,'dex',10,'con',30,'int',10,'wis',10,'cha',10),
      'featChoices',jsonb_build_array(
        jsonb_build_object('featId','feat_phb_2014_war_caster'),
        jsonb_build_object('featId','feat_phb_2014_resilient','featAbility','con')))
    || jsonb_build_object('spellcasting',v_spellcasting);
  UPDATE public.dnd_players SET character=v_character WHERE id=v_pc AND room_id=v_room.id
    RETURNING * INTO v_player;
  SELECT * INTO v_binding FROM gm_s02.bindings WHERE room_id=v_room.id AND member_id=v_pc FOR UPDATE;
  v_sheet:=v_player.character||jsonb_build_object('s02SkillRanks',
    coalesce(v_binding.approved_sheet->'s02SkillRanks','{}'::jsonb));
  UPDATE gm_s02.bindings SET approved_sheet=v_sheet,approved_revision=revision
   WHERE room_id=v_room.id AND member_id=v_pc;
  UPDATE gm_combat.combatant_states SET sheet_snapshot=v_sheet,
      source_revision=(SELECT revision FROM gm_s02.bindings WHERE room_id=v_room.id AND member_id=v_pc),
      conditions='[]'::jsonb,hit_points=1000,maximum_hit_points=1000
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc::text;

  UPDATE gm_combat.encounters SET revision=revision+1,updated_at=clock_timestamp()
   WHERE encounter_id=v_encounter.encounter_id RETURNING revision INTO v_revision;
  v_event_id:=gen_random_uuid();
  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES (
    v_event_id,gen_random_uuid(),gen_random_uuid(),v_encounter.encounter_id,
    v_encounter.world_id,v_encounter.campaign_id,v_room.id,v_revision,1,
    'combat.spell.cast',
    jsonb_build_object('caster_member_id',v_pc,'spell_id','dancing_lights',
      'concentration',true,'concentration_now','dancing_lights'),
    'room'
  );
  SELECT concentration_id INTO v_session_id FROM gm_combat.concentration_sessions
   WHERE room_id=v_room.id AND caster_member_id=v_pc AND spell_id='dancing_lights'
     AND status='active' ORDER BY started_at DESC LIMIT 1;
  IF v_session_id IS NULL THEN RAISE EXCEPTION 'CONCENTRATION_REPLACEMENT_SESSION_MISSING'; END IF;

  UPDATE gm_combat.encounters SET revision=revision+1,updated_at=clock_timestamp()
   WHERE encounter_id=v_encounter.encounter_id RETURNING revision INTO v_revision;
  v_event_id:=gen_random_uuid();
  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES (
    v_event_id,gen_random_uuid(),gen_random_uuid(),v_encounter.encounter_id,
    v_encounter.world_id,v_encounter.campaign_id,v_room.id,v_revision,1,
    'combat.damage.applied',
    jsonb_build_object('effect',jsonb_build_object(
      'target_actor_id',v_pc::text,'final_damage',1,'amount',1,'damage_type','fire')),
    'room'
  );
  SELECT save_id INTO v_save_id FROM gm_combat.pending_concentration_saves
   WHERE source_event_id=v_event_id AND caster_member_id=v_pc;
  IF v_save_id IS NULL THEN RAISE EXCEPTION 'WARRIOR_CASTER_CONCENTRATION_SAVE_NOT_QUEUED'; END IF;
  v_result:=public.s02_roll_concentration_save_v1(v_room.room_code,v_room.invite_key,v_save_id);
  IF v_result->>'status'<>'resolved'
     OR NOT coalesce((v_result->>'success')::boolean,false)
     OR v_result->>'dc'<>'10'
     OR NOT coalesce((v_result->>'proficient')::boolean,false)
     OR NOT coalesce((v_result->>'war_caster_advantage')::boolean,false)
     OR jsonb_array_length(v_result->'dice')<>2 THEN
    RAISE EXCEPTION 'CONCENTRATION_WAR_CASTER_SAVE_INVALID: %',v_result;
  END IF;

  -- Manual/incapacitation end synchronizes the authoritative session projection.
  UPDATE public.dnd_players
     SET character=jsonb_set(character,'{spellcasting,concentration}','""'::jsonb,true)
   WHERE id=v_pc AND room_id=v_room.id;
  IF EXISTS (SELECT 1 FROM gm_combat.concentration_sessions
    WHERE concentration_id=v_session_id AND status='active') THEN
    RAISE EXCEPTION 'MANUAL_CONCENTRATION_END_DID_NOT_CLOSE_SESSION';
  END IF;
END;
$concentration_test$;
ROLLBACK;
