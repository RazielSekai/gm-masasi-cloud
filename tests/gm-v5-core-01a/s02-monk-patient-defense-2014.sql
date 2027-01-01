-- D&D 5e 2014 Monk Ki resource + Patient Defense acceptance.
BEGIN;
DO $monk_patient_defense$
DECLARE
  v_room uuid:='16000000-0000-4000-8000-000000000001';
  v_pc_one uuid:='16400000-0000-4000-8000-000000000001';
  v_pc_two uuid:='16400000-0000-4000-8000-000000000002';
  v_user_one uuid:='71000000-0000-4000-8000-000000000001';
  v_user_two uuid:='71000000-0000-4000-8000-000000000002';
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_state gm_combat.combatant_states%ROWTYPE;
  v_character jsonb;
  v_order_index integer;
  v_sheet_revision bigint;
  v_result jsonb;
  v_duplicate jsonb;
  v_denied jsonb;
  v_rest jsonb;
  v_request_id uuid:='ea000000-0000-4000-8000-000000000001';
  v_request_id_two uuid:='ea000000-0000-4000-8000-000000000002';
  v_request_id_three uuid:='ea000000-0000-4000-8000-000000000003';
  v_rest_id text:='monk-ki-short-rest-2014-001';
  v_room_turn integer;
  v_event_count integer;
BEGIN
  IF to_regprocedure('public.s02_monk_patient_defense_v1(text,text,uuid,bigint,bigint)') IS NULL
     OR to_regclass('gm_s02.monk_patient_defense_receipts_2014') IS NULL
     OR to_regclass('gm_s02.class_feature_resources') IS NULL THEN
    RAISE EXCEPTION 'S02_MONK_PATIENT_DEFENSE_SCHEMA_MISSING';
  END IF;
  IF has_function_privilege('anon','public.s02_monk_patient_defense_v1(text,text,uuid,bigint,bigint)','EXECUTE')
     OR has_function_privilege('service_role','public.s02_monk_patient_defense_v1(text,text,uuid,bigint,bigint)','EXECUTE')
     OR NOT has_function_privilege('authenticated','public.s02_monk_patient_defense_v1(text,text,uuid,bigint,bigint)','EXECUTE') THEN
    RAISE EXCEPTION 'S02_MONK_PATIENT_DEFENSE_RPC_ACL_INVALID';
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND status='active'
   ORDER BY updated_at DESC,created_at DESC,encounter_id LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MONK_PATIENT_DEFENSE_ACTIVE_FIXTURE_MISSING'; END IF;
  INSERT INTO auth.users(id) VALUES(v_user_one),(v_user_two) ON CONFLICT(id) DO NOTHING;

  UPDATE public.dnd_players
     SET character=coalesce(character,'{}'::jsonb)||jsonb_build_object(
       'class','Monk','level',2,'hitDie',8,'hp',10,'maxHp',10,'tempHp',0,'speed',30,
       'abilityScores',jsonb_build_object('str',10,'dex',16,'con',14,'int',10,'wis',16,'cha',10),
       'classResources',jsonb_build_object('monk.ki',
         jsonb_build_object('max',2,'current',2,'recharge','short_or_long_rest')),
       'conditions','[]'::jsonb
     )
   WHERE id=v_pc_two AND room_id=v_room AND role='player'
   RETURNING character INTO v_character;
  IF v_character IS NULL THEN RAISE EXCEPTION 'S02_MONK_PATIENT_DEFENSE_PLAYER_FIXTURE_MISSING'; END IF;

  UPDATE gm_s02.bindings
     SET revision=revision+1,approved_revision=revision+1,approved_sheet=v_character
   WHERE room_id=v_room AND member_id=v_pc_two AND user_id=v_user_two
   RETURNING revision INTO v_sheet_revision;
  IF v_sheet_revision IS NULL THEN RAISE EXCEPTION 'S02_MONK_PATIENT_DEFENSE_BINDING_FIXTURE_MISSING'; END IF;

  SELECT (entry.ordinality-1)::integer INTO v_order_index
    FROM jsonb_array_elements(v_encounter.initiative_state->'order')
         WITH ORDINALITY entry(value,ordinality)
   WHERE entry.value->>'actor_id'=v_pc_two::text;
  IF v_order_index IS NULL THEN RAISE EXCEPTION 'S02_MONK_PATIENT_DEFENSE_ACTOR_NOT_IN_ORDER'; END IF;

  UPDATE gm_combat.combatant_states
     SET hit_points=10,maximum_hit_points=10,temporary_hit_points=0,
         ability_scores=v_character->'abilityScores',conditions='[]'::jsonb,dodge_active=false,
         source_revision=v_sheet_revision,sheet_snapshot=v_character,
         resource_snapshot=coalesce(resource_snapshot,'{}'::jsonb)
           ||jsonb_build_object('spellcasting',coalesce(v_character->'spellcasting','{}'::jsonb)),
         state_revision=state_revision+1
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MONK_PATIENT_DEFENSE_COMBATANT_FIXTURE_MISSING'; END IF;

  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(
           jsonb_set(coalesce(initiative_state,'{}'::jsonb),'{current_actor_id}',to_jsonb(v_pc_two::text),true),
           '{turn_index}',to_jsonb(v_order_index),true
         ),revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_encounter;

  UPDATE gm_combat.turn_economy
     SET actor_id=v_pc_two::text,turn_index=v_order_index,
         round_no=coalesce((v_encounter.initiative_state->>'round')::integer,1),
         turn_id=gen_random_uuid(),action_used=false,bonus_action_used=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_turn;

  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);

  v_result:=public.s02_monk_patient_defense_v1(
    'GME2E16','fixture-invite-16',v_request_id,v_encounter.revision,v_turn.revision
  );
  IF v_result->>'status'<>'committed'
     OR v_result->>'feature_key'<>'monk_ki'
     OR v_result->>'feature_outcome'<>'patient_defense'
     OR v_result->>'ki_spent'<>'1'
     OR v_result->>'ki_remaining'<>'1'
     OR v_result->>'ki_maximum'<>'2'
     OR v_result->>'bonus_action_used'<>'true'
     OR v_result->>'dodge_active'<>'true' THEN
    RAISE EXCEPTION 'S02_MONK_PATIENT_DEFENSE_COMMIT_INVALID: %',v_result;
  END IF;

  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  IF NOT v_state.dodge_active OR NOT v_turn.bonus_action_used
     OR (SELECT uses_remaining FROM gm_s02.class_feature_resources
          WHERE room_id=v_room AND member_id=v_pc_two AND feature_key='monk_ki')<>1
     OR (SELECT (character #>> '{classResources,monk.ki,current}')::integer
           FROM public.dnd_players WHERE id=v_pc_two AND room_id=v_room)<>1
     OR (SELECT (approved_sheet #>> '{classResources,monk.ki,current}')::integer
           FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc_two)<>1
     OR (v_state.resource_snapshot #>> '{monk_ki,current}')::integer<>1 THEN
    RAISE EXCEPTION 'S02_MONK_PATIENT_DEFENSE_NOT_ATOMICALLY_APPLIED';
  END IF;

  SELECT count(*) INTO v_event_count FROM gm_combat.domain_events
   WHERE room_id=v_room AND aggregate_id=v_encounter.encounter_id
     AND event_type='combat.class_feature.monk_patient_defense.applied'
     AND payload->>'request_id'=v_request_id::text;
  IF v_event_count<>1 OR
     (SELECT count(*) FROM gm_combat.transactional_outbox
       WHERE room_id=v_room AND aggregate_id=v_encounter.encounter_id
         AND topic='combat.class_feature.monk_patient_defense.applied')<>1 THEN
    RAISE EXCEPTION 'S02_MONK_PATIENT_DEFENSE_EVENT_OUTBOX_INVALID';
  END IF;

  v_duplicate:=public.s02_monk_patient_defense_v1(
    'GME2E16','fixture-invite-16',v_request_id,v_encounter.revision,v_turn.revision-1
  );
  IF v_duplicate->>'status'<>'committed'
     OR v_duplicate->>'idempotent_replay'<>'true'
     OR (SELECT uses_remaining FROM gm_s02.class_feature_resources
          WHERE room_id=v_room AND member_id=v_pc_two AND feature_key='monk_ki')<>1 THEN
    RAISE EXCEPTION 'S02_MONK_PATIENT_DEFENSE_IDEMPOTENCY_FAILED: %',v_duplicate;
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  v_denied:=public.s02_monk_patient_defense_v1(
    'GME2E16','fixture-invite-16',v_request_id_two,v_encounter.revision,v_turn.revision
  );
  IF v_denied->>'status'<>'rejected'
     OR v_denied->>'error_code'<>'S02_MONK_PATIENT_DEFENSE_BONUS_ACTION_ALREADY_SPENT' THEN
    RAISE EXCEPTION 'S02_MONK_PATIENT_DEFENSE_BONUS_ACTION_DOUBLE_SPEND_ACCEPTED: %',v_denied;
  END IF;

  UPDATE gm_combat.turn_economy
     SET turn_id=gen_random_uuid(),bonus_action_used=false,action_used=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_turn;
  IF (SELECT dodge_active FROM gm_combat.combatant_states
       WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text) THEN
    RAISE EXCEPTION 'S02_MONK_PATIENT_DEFENSE_DODGE_DID_NOT_EXPIRE_ON_NEXT_TURN';
  END IF;
  UPDATE gm_combat.encounters SET revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_encounter;

  v_result:=public.s02_monk_patient_defense_v1(
    'GME2E16','fixture-invite-16',v_request_id_two,v_encounter.revision,v_turn.revision
  );
  IF v_result->>'status'<>'committed' OR v_result->>'ki_remaining'<>'0' THEN
    RAISE EXCEPTION 'S02_MONK_PATIENT_DEFENSE_LAST_KI_POINT_INVALID: %',v_result;
  END IF;

  UPDATE gm_combat.turn_economy
     SET turn_id=gen_random_uuid(),bonus_action_used=false,action_used=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_turn;
  UPDATE gm_combat.encounters SET revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_encounter;
  v_denied:=public.s02_monk_patient_defense_v1(
    'GME2E16','fixture-invite-16',v_request_id_three,v_encounter.revision,v_turn.revision
  );
  IF v_denied->>'status'<>'rejected'
     OR v_denied->>'error_code'<>'S02_MONK_PATIENT_DEFENSE_NO_KI_REMAINING'
     OR (SELECT bonus_action_used FROM gm_combat.turn_economy
          WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id)
     OR (SELECT dodge_active FROM gm_combat.combatant_states
          WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text) THEN
    RAISE EXCEPTION 'S02_MONK_PATIENT_DEFENSE_EMPTY_KI_SIDE_EFFECT: %',v_denied;
  END IF;

  UPDATE gm_combat.encounters
     SET status='ended',revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  SELECT turn_no INTO v_room_turn FROM public.dnd_rooms WHERE id=v_room;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES
    (v_room,v_room_turn,v_pc_two,'action',
      '[[GM_REST_V1:'||jsonb_build_object(
        'version',1,'action','request','id',v_rest_id,'kind','short',
        'requesterId',v_pc_two::text,'hitDiceCount',0
      )::text||']]','party'),
    (v_room,v_room_turn,v_pc_one,'action',
      '[[GM_REST_V1:'||jsonb_build_object(
        'version',1,'action','approve','requestId',v_rest_id,'playerId',v_pc_one::text
      )::text||']]','party'),
    (v_room,v_room_turn,v_pc_two,'action',
      '[[GM_REST_V1:'||jsonb_build_object(
        'version',1,'action','applied','requestId',v_rest_id,'playerId',v_pc_two::text
      )::text||']]','party');

  v_rest:=public.s02_apply_class_feature_rest_v1('GME2E16','fixture-invite-16',v_rest_id);
  IF v_rest->>'status'<>'committed'
     OR v_rest->>'feature_key'<>'monk_ki'
     OR v_rest->>'uses_remaining'<>'2'
     OR (SELECT uses_remaining FROM gm_s02.class_feature_resources
          WHERE room_id=v_room AND member_id=v_pc_two AND feature_key='monk_ki')<>2
     OR (SELECT (character #>> '{classResources,monk.ki,current}')::integer
           FROM public.dnd_players WHERE id=v_pc_two AND room_id=v_room)<>2
     OR (SELECT (approved_sheet #>> '{classResources,monk.ki,current}')::integer
           FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc_two)<>2 THEN
    RAISE EXCEPTION 'S02_MONK_KI_SHORT_REST_RESET_INVALID: %',v_rest;
  END IF;

  RAISE NOTICE 'PASS: Monk Ki, Patient Defense, idempotency, bonus-action lockout, depletion and short-rest recovery.';
END;
$monk_patient_defense$;
ROLLBACK;
