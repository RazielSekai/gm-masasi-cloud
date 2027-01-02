-- D&D 5e 2014 Fighter Indomitable on automatic V5 Death Saving Throws.
-- Uses the disposable CORE-01A mixed V4 + S-02 + V5 fixture and rolls back all changes.
BEGIN;

CREATE TEMP SEQUENCE death_indomitable_roll_seq START 1;
CREATE OR REPLACE FUNCTION gm_death2014.die(p_sides integer)
RETURNS integer
LANGUAGE plpgsql VOLATILE
SET search_path=pg_catalog,pg_temp
AS $test_die$
DECLARE v_roll bigint;
BEGIN
  IF p_sides=4 THEN RETURN 2; END IF;
  IF p_sides<>20 THEN RAISE EXCEPTION 'DEATH_INDOMITABLE_TEST_DIE_INVALID'; END IF;
  v_roll:=nextval('pg_temp.death_indomitable_roll_seq');
  RETURN CASE WHEN v_roll IN (1,3) THEN 5 ELSE 20 END;
END;
$test_die$;

DO $fighter_indomitable_death_saves$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_player public.dnd_players%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_scope gm_runtime.room_scopes%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_state gm_combat.combatant_states%ROWTYPE;
  v_death_state gm_death2014.states%ROWTYPE;
  v_turn_id uuid;
  v_new_turn_id uuid;
  v_event_id uuid;
  v_second_event_id uuid;
  v_request_id uuid:='6e000000-0000-4000-8000-000000000001';
  v_decline_request_id uuid:='6e000000-0000-4000-8000-000000000002';
  v_replay_request_id uuid:='6e000000-0000-4000-8000-000000000003';
  v_user uuid:='71000000-0000-4000-8000-000000000002';
  v_member uuid:='16400000-0000-4000-8000-000000000002';
  v_gm uuid:='70000000-0000-4000-8000-000000000001';
  v_character jsonb;
  v_sheet jsonb;
  v_result jsonb;
  v_replay jsonb;
  v_uses integer;
  v_revision bigint;
  v_previous_death text;
  v_previous_hp text;
BEGIN
  IF to_regprocedure('gm_death2014.apply_v5(uuid,uuid,uuid,jsonb,text)') IS NULL
     OR to_regprocedure('gm_death2014.finalize_indomitable_death_save_2014(uuid,uuid,uuid,boolean,uuid)') IS NULL
     OR to_regprocedure('public.death2014_indomitable_decide(text,text,uuid,boolean)') IS NULL
     OR to_regclass('gm_death2014.indomitable_death_save_pending_2014') IS NULL
     OR to_regclass('gm_death2014.indomitable_death_save_receipts_2014') IS NULL THEN
    RAISE EXCEPTION 'DEATH_INDOMITABLE_SCHEMA_MISSING';
  END IF;

  IF NOT has_function_privilege('authenticated',
       'public.death2014_indomitable_decide(text,text,uuid,boolean)','EXECUTE')
     OR has_function_privilege('anon',
       'public.death2014_indomitable_decide(text,text,uuid,boolean)','EXECUTE')
     OR has_function_privilege('service_role',
       'public.death2014_indomitable_decide(text,text,uuid,boolean)','EXECUTE')
     OR has_function_privilege('authenticated',
       'gm_death2014.finalize_indomitable_death_save_2014(uuid,uuid,uuid,boolean,uuid)','EXECUTE')
     OR position('finalize_indomitable_death_save_2014' IN pg_get_functiondef(
       'gm_death2014.v5_domain_event_bridge_2014()'::regprocedure))=0
     OR NOT EXISTS (
       SELECT 1 FROM pg_trigger
        WHERE tgrelid='gm_combat.domain_events'::regclass
          AND tgname='domain_event_v5_death_bridge_2014' AND NOT tgisinternal
     )
     OR has_table_privilege('authenticated',
       'gm_death2014.indomitable_death_save_pending_2014','SELECT')
     OR has_table_privilege('authenticated',
       'gm_death2014.indomitable_death_save_receipts_2014','SELECT')
     OR NOT (SELECT relrowsecurity FROM pg_class
       WHERE oid='gm_death2014.indomitable_death_save_pending_2014'::regclass)
     OR NOT (SELECT relrowsecurity FROM pg_class
       WHERE oid='gm_death2014.indomitable_death_save_receipts_2014'::regclass) THEN
    RAISE EXCEPTION 'DEATH_INDOMITABLE_ACL_INVALID';
  END IF;

  SELECT * INTO v_room FROM public.dnd_rooms
   WHERE id='16000000-0000-4000-8000-000000000001'::uuid;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEATH_INDOMITABLE_ROOM_FIXTURE_MISSING'; END IF;
  SELECT * INTO v_player FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEATH_INDOMITABLE_PLAYER_FIXTURE_MISSING'; END IF;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user THEN
    RAISE EXCEPTION 'DEATH_INDOMITABLE_BINDING_FIXTURE_MISSING';
  END IF;
  SELECT * INTO v_scope FROM gm_runtime.room_scopes WHERE room_id=v_room.id;
  IF v_scope.world_id IS NULL OR v_scope.campaign_id IS NULL THEN
    RAISE EXCEPTION 'DEATH_INDOMITABLE_ROOM_SCOPE_MISSING';
  END IF;

  -- Give the test character a level-13 Fighter sheet and a 2-use long-rest pool.
  v_sheet:=coalesce(v_binding.approved_sheet,'{}'::jsonb)||jsonb_build_object(
    'class','Fighter','level',13,
    'classLevels',jsonb_build_array(jsonb_build_object('class','Fighter','level',13)),
    'abilityScores',coalesce(v_binding.approved_sheet->'abilityScores','{}'::jsonb)||
      jsonb_build_object('str',10,'dex',10,'con',10,'int',10,'wis',10,'cha',10),
    'classResources',coalesce(v_binding.approved_sheet->'classResources','{}'::jsonb)||
      jsonb_build_object('fighter.indomitable',jsonb_build_object(
        'max',2,'current',2,'recharge','long_rest'))
  );
  v_character:=v_player.character||jsonb_build_object(
    'class','Fighter','level',13,'classLevels',v_sheet->'classLevels',
    'abilityScores',v_sheet->'abilityScores','classResources',v_sheet->'classResources',
    'hp',0,'maxHp',10,'tempHp',0,'conditions','[]'::jsonb
  );
  v_previous_death:=current_setting('gm_death2014.applying',true);
  v_previous_hp:=current_setting('gm_combat.hp_write_authorized',true);
  PERFORM set_config('gm_death2014.applying','on',true);
  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  UPDATE public.dnd_players SET character=v_character
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  PERFORM set_config('gm_death2014.applying',coalesce(nullif(v_previous_death,''),'off'),true);
  PERFORM set_config('gm_combat.hp_write_authorized',coalesce(nullif(v_previous_hp,''),'off'),true);

  UPDATE gm_s02.bindings
     SET revision=revision+1,approved_revision=revision+1,approved_sheet=v_sheet
   WHERE room_id=v_room.id AND member_id=v_member
   RETURNING * INTO v_binding;
  IF v_binding.member_id IS NULL THEN RAISE EXCEPTION 'DEATH_INDOMITABLE_APPROVED_SHEET_FIXTURE_MISSING'; END IF;
  INSERT INTO gm_s02.class_feature_resources(
    room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,source_revision
  ) VALUES(v_room.id,v_member,'fighter_indomitable',2,2,'long_rest',v_binding.revision)
  ON CONFLICT(room_id,member_id,feature_key) DO UPDATE SET
    maximum_uses=2,uses_remaining=2,reset_kind='long_rest',
    source_revision=EXCLUDED.source_revision,updated_at=clock_timestamp();

  INSERT INTO gm_death2014.states(room_id,member_id,status,successes,failures,revive_at,added_unconscious,revision)
  VALUES(v_room.id,v_member,'dying',0,0,NULL,false,1)
  ON CONFLICT(member_id) DO UPDATE SET
    room_id=EXCLUDED.room_id,status='dying',successes=0,failures=0,
    revive_at=NULL,added_unconscious=false,revision=gm_death2014.states.revision+1;

  -- Own an active encounter so the authenticated choice can be bound to this
  -- player's current authoritative combat turn.
  UPDATE gm_combat.encounters SET status='ended',updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND status IN ('collecting_initiative','active','paused');
  INSERT INTO gm_combat.encounters(
    encounter_id,room_id,world_id,campaign_id,status,revision,
    roster_snapshot,created_by,initiative_state
  ) VALUES(
    gen_random_uuid(),v_room.id,v_scope.world_id,v_scope.campaign_id,'active',1,
    jsonb_build_object('players',jsonb_build_array(
      jsonb_build_object('actor_id',v_member::text)),'npcs','[]'::jsonb),
    v_gm,
    jsonb_build_object('status','active','round',1,'turn_index',0,
      'current_actor_id',v_member::text,
      'order',jsonb_build_array(jsonb_build_object(
        'actor_id',v_member::text,'actor_type','player',
        'display_name',coalesce(v_player.display_name,'Death Save Fighter'),
        'initiative_roll',12,'initiative_modifier',0,'initiative_total',12)))
  ) RETURNING * INTO v_encounter;

  INSERT INTO gm_combat.combatant_states(
    room_id,encounter_id,actor_id,actor_type,display_name,
    hit_points,maximum_hit_points,temporary_hit_points,armor_class,
    ability_scores,conditions,source_revision,state_revision,sheet_snapshot,resource_snapshot
  ) VALUES(
    v_room.id,v_encounter.encounter_id,v_member::text,'player',
    coalesce(v_player.display_name,'Death Save Fighter'),0,10,0,10,
    v_character->'abilityScores','[]'::jsonb,v_binding.revision,1,v_sheet,
    jsonb_build_object('spellcasting','{}'::jsonb,'fighter_indomitable',
      jsonb_build_object('current',2,'maximum',2,'recharge','long_rest'))
  );

  SELECT turn_id INTO v_turn_id FROM gm_combat.turn_economy
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;
  IF v_turn_id IS NULL THEN RAISE EXCEPTION 'DEATH_INDOMITABLE_TURN_FIXTURE_MISSING'; END IF;
  UPDATE gm_combat.turn_economy SET actor_id=v_member::text
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id;

  PERFORM set_config('request.jwt.claim.sub',v_user::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);

  v_event_id:=gen_random_uuid();
  UPDATE gm_combat.encounters SET revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
   RETURNING revision INTO v_revision;
  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES(
    v_event_id,gen_random_uuid(),gen_random_uuid(),v_encounter.encounter_id,
    v_encounter.world_id,v_encounter.campaign_id,v_room.id,v_revision,1,
    'combat.turn_advanced',
    jsonb_build_object('current_actor_id',v_member::text,'turn_id',v_turn_id::text),
    'room'
  );
  SELECT result INTO v_result FROM gm_death2014.events
   WHERE room_id=v_room.id AND member_id=v_member AND event_id=v_event_id;
  IF v_result->>'status'<>'reroll_available'
     OR v_result->>'original_die'<>'5'
     OR v_result->>'fighter_indomitable_reroll_available'<>'true'
     OR v_result->'fighter_indomitable'->>'uses_spent'<>'0'
     OR v_result->'fighter_indomitable'->>'uses_remaining'<>'2' THEN
    RAISE EXCEPTION 'DEATH_INDOMITABLE_FAILED_SAVE_NOT_HELD_FOR_CHOICE: %',v_result;
  END IF;
  SELECT * INTO v_death_state FROM gm_death2014.states
   WHERE room_id=v_room.id AND member_id=v_member;
  IF v_death_state.status<>'dying' OR v_death_state.failures<>0 THEN
    RAISE EXCEPTION 'DEATH_INDOMITABLE_FAILURE_APPLIED_BEFORE_CHOICE';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM gm_death2014.indomitable_death_save_pending_2014
    WHERE room_id=v_room.id AND member_id=v_member AND event_id=v_event_id
      AND encounter_id=v_encounter.encounter_id AND turn_id=v_turn_id::text) THEN
    RAISE EXCEPTION 'DEATH_INDOMITABLE_PENDING_DECISION_RECORD_MISSING';
  END IF;

  v_result:=public.death2014_indomitable_decide(
    v_room.room_code,v_turn_id::text,v_request_id,true
  );
  IF v_result->>'status'<>'active'
     OR v_result->>'hp'<>'1'
     OR v_result->>'die'<>'20'
     OR v_result->>'fighter_indomitable_decision'<>'rerolled'
     OR v_result->'fighter_indomitable'->>'uses_spent'<>'1'
     OR v_result->'fighter_indomitable'->>'uses_remaining'<>'1' THEN
    RAISE EXCEPTION 'DEATH_INDOMITABLE_REROLL_DECISION_INVALID: %',v_result;
  END IF;

  v_replay:=public.death2014_indomitable_decide(
    v_room.room_code,v_turn_id::text,v_request_id,true
  );
  IF v_replay->>'idempotent_replay'<>'true' THEN
    RAISE EXCEPTION 'DEATH_INDOMITABLE_REROLL_REPLAY_NOT_IDEMPOTENT: %',v_replay;
  END IF;
  v_replay:=public.death2014_indomitable_decide(
    v_room.room_code,v_turn_id::text,v_replay_request_id,false
  );
  IF v_replay->>'idempotent_replay'<>'true' THEN
    RAISE EXCEPTION 'DEATH_INDOMITABLE_EVENT_REPLAY_NOT_IDEMPOTENT: %',v_replay;
  END IF;
  SELECT uses_remaining INTO v_uses FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable';
  IF v_uses<>1 THEN RAISE EXCEPTION 'DEATH_INDOMITABLE_REPLAY_SPENT_EXTRA_USE: %',v_uses; END IF;

  -- Second failed save on a fresh turn is explicitly declined: the original die
  -- is applied, but the remaining Yılmaz use must stay available.
  v_previous_death:=current_setting('gm_death2014.applying',true);
  v_previous_hp:=current_setting('gm_combat.hp_write_authorized',true);
  PERFORM set_config('gm_death2014.applying','on',true);
  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  UPDATE public.dnd_players SET character=jsonb_set(
    jsonb_set(coalesce(character,'{}'::jsonb),'{hp}','0'::jsonb,true),
    '{conditions}','[]'::jsonb,true)
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  PERFORM set_config('gm_death2014.applying',coalesce(nullif(v_previous_death,''),'off'),true);
  PERFORM set_config('gm_combat.hp_write_authorized',coalesce(nullif(v_previous_hp,''),'off'),true);
  UPDATE gm_death2014.states SET status='dying',successes=0,failures=0,revive_at=NULL,
    added_unconscious=false,revision=revision+1
   WHERE room_id=v_room.id AND member_id=v_member;
  UPDATE gm_combat.combatant_states SET hit_points=0,maximum_hit_points=10,
    conditions='[]'::jsonb,state_revision=state_revision+1
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id AND actor_id=v_member::text;
  UPDATE gm_combat.turn_economy SET turn_id=gen_random_uuid(),revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id AND actor_id=v_member::text
   RETURNING turn_id INTO v_new_turn_id;

  v_second_event_id:=gen_random_uuid();
  UPDATE gm_combat.encounters SET revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
   RETURNING revision INTO v_revision;
  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES(
    v_second_event_id,gen_random_uuid(),gen_random_uuid(),v_encounter.encounter_id,
    v_encounter.world_id,v_encounter.campaign_id,v_room.id,v_revision,1,
    'combat.turn_advanced',
    jsonb_build_object('current_actor_id',v_member::text,'turn_id',v_new_turn_id::text),
    'room'
  );
  SELECT result INTO v_result FROM gm_death2014.events
   WHERE room_id=v_room.id AND member_id=v_member AND event_id=v_second_event_id;
  IF v_result->>'status'<>'reroll_available' OR v_result->>'original_die'<>'5' THEN
    RAISE EXCEPTION 'DEATH_INDOMITABLE_DECLINE_CHOICE_NOT_OFFERED: %',v_result;
  END IF;
  v_result:=public.death2014_indomitable_decide(
    v_room.room_code,v_new_turn_id::text,v_decline_request_id,false
  );
  IF v_result->>'status'<>'dying'
     OR v_result->>'failures'<>'1'
     OR v_result->>'die'<>'5'
     OR v_result->>'fighter_indomitable_decision'<>'accepted_failure'
     OR v_result->'fighter_indomitable'->>'uses_spent'<>'0'
     OR v_result->'fighter_indomitable'->>'uses_remaining'<>'1' THEN
    RAISE EXCEPTION 'DEATH_INDOMITABLE_DECLINE_RESULT_INVALID: %',v_result;
  END IF;
  SELECT uses_remaining INTO v_uses FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable';
  IF v_uses<>1 THEN RAISE EXCEPTION 'DEATH_INDOMITABLE_DECLINE_SPENT_RESOURCE: %',v_uses; END IF;

  IF EXISTS(SELECT 1 FROM gm_death2014.indomitable_death_save_pending_2014
    WHERE room_id=v_room.id AND member_id=v_member) THEN
    RAISE EXCEPTION 'DEATH_INDOMITABLE_PENDING_ROW_NOT_CLEARED';
  END IF;
END;
$fighter_indomitable_death_saves$;

ROLLBACK;
