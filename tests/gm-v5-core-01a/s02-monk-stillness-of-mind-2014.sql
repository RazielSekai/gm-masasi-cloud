-- D&D 5e 2014 Monk Stillness of Mind acceptance.
-- Removes one chosen Charmed/Frightened condition, costs one action, no Ki,
-- and uses Combat Owner for authoritative character/condition synchronization.
BEGIN;
DO $monk_stillness$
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
  v_sheet_revision bigint;
  v_order_index integer;
  v_result jsonb;
  v_duplicate jsonb;
  v_denied jsonb;
  v_request_one uuid:='eb000000-0000-4000-8000-000000000001';
  v_request_two uuid:='eb000000-0000-4000-8000-000000000002';
  v_request_three uuid:='eb000000-0000-4000-8000-000000000003';
  v_encounter_before bigint;
  v_turn_before bigint;
  v_ki_before integer;
  v_ki_after integer;
  v_event_count integer;
  v_previous_encounter_id uuid;
  v_new_encounter_id uuid:=gen_random_uuid();
  v_initiative_state jsonb;
BEGIN
  IF to_regprocedure('public.s02_monk_stillness_of_mind_v1(text,text,uuid,bigint,bigint,text)') IS NULL
     OR to_regclass('gm_s02.monk_stillness_of_mind_receipts_2014') IS NULL THEN
    RAISE EXCEPTION 'S02_MONK_STILLNESS_SCHEMA_MISSING';
  END IF;
  IF has_function_privilege('anon',
       'public.s02_monk_stillness_of_mind_v1(text,text,uuid,bigint,bigint,text)','EXECUTE')
     OR has_function_privilege('service_role',
       'public.s02_monk_stillness_of_mind_v1(text,text,uuid,bigint,bigint,text)','EXECUTE')
     OR NOT has_function_privilege('authenticated',
       'public.s02_monk_stillness_of_mind_v1(text,text,uuid,bigint,bigint,text)','EXECUTE')
     OR has_table_privilege('authenticated','gm_s02.monk_stillness_of_mind_receipts_2014','SELECT')
     OR has_table_privilege('anon','gm_s02.monk_stillness_of_mind_receipts_2014','SELECT') THEN
    RAISE EXCEPTION 'S02_MONK_STILLNESS_ACL_INVALID';
  END IF;

  -- Clone the shared seeded encounter into a fresh ID. The source room's latest
  -- encounter may have ended in an earlier CORE-01A test; never reactivate it.
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room
   ORDER BY updated_at DESC,created_at DESC,encounter_id LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MONK_STILLNESS_ENCOUNTER_FIXTURE_MISSING'; END IF;
  v_previous_encounter_id:=v_encounter.encounter_id;

  SELECT (entry.ordinality-1)::integer INTO v_order_index
    FROM jsonb_array_elements(v_encounter.initiative_state->'order')
         WITH ORDINALITY entry(value,ordinality)
   WHERE entry.value->>'actor_id'=v_pc_two::text;
  IF v_order_index IS NULL THEN RAISE EXCEPTION 'S02_MONK_STILLNESS_ACTOR_NOT_IN_ORDER'; END IF;

  v_initiative_state:=jsonb_set(
    coalesce(v_encounter.initiative_state,'{}'::jsonb),'{status}','"active"'::jsonb,true
  );
  v_initiative_state:=jsonb_set(v_initiative_state,'{current_actor_id}',to_jsonb(v_pc_two::text),true);
  v_initiative_state:=jsonb_set(v_initiative_state,'{turn_index}',to_jsonb(v_order_index),true);
  INSERT INTO gm_combat.encounters(
    encounter_id,room_id,world_id,campaign_id,status,revision,roster_snapshot,
    source_scene_revision,created_by,source_memory_revision,
    source_npc_selection_updated_at,initiative_state
  ) VALUES (
    v_new_encounter_id,v_room,v_encounter.world_id,v_encounter.campaign_id,
    'active',1,v_encounter.roster_snapshot,v_encounter.source_scene_revision,
    v_encounter.created_by,v_encounter.source_memory_revision,
    v_encounter.source_npc_selection_updated_at,v_initiative_state
  ) RETURNING * INTO v_encounter;

  INSERT INTO auth.users(id) VALUES(v_user_one),(v_user_two) ON CONFLICT(id) DO NOTHING;

  UPDATE public.dnd_players
     SET character=coalesce(character,'{}'::jsonb)||jsonb_build_object(
       'class','Monk','level',7,'hitDie',8,'hp',30,'maxHp',30,'tempHp',0,'speed',40,
       'abilityScores',jsonb_build_object('str',10,'dex',16,'con',14,'int',10,'wis',16,'cha',10),
       'classResources',jsonb_build_object('monk.ki',
         jsonb_build_object('max',7,'current',5,'recharge','short_or_long_rest')),
       'conditions',jsonb_build_array(
         jsonb_build_object('condition_id','charmed','applied_by','acceptance-fixture'),
         jsonb_build_object('condition_id','frightened','applied_by','acceptance-fixture')
       )
     )
   WHERE id=v_pc_two AND room_id=v_room AND role='player'
   RETURNING character INTO v_character;
  IF v_character IS NULL THEN RAISE EXCEPTION 'S02_MONK_STILLNESS_PLAYER_FIXTURE_MISSING'; END IF;
  v_ki_before:=(v_character #>> '{classResources,monk.ki,current}')::integer;

  UPDATE gm_s02.bindings
     SET revision=revision+1,approved_revision=revision+1,approved_sheet=v_character
   WHERE room_id=v_room AND member_id=v_pc_two AND user_id=v_user_two
   RETURNING revision INTO v_sheet_revision;
  IF v_sheet_revision IS NULL THEN RAISE EXCEPTION 'S02_MONK_STILLNESS_BINDING_FIXTURE_MISSING'; END IF;

  -- Copy the previously seeded roster into the isolated encounter. The player
  -- fixture is updated to the level-7 Monk snapshot and two removable conditions.
  INSERT INTO gm_combat.combatant_states(
    room_id,encounter_id,actor_id,actor_type,display_name,
    hit_points,maximum_hit_points,temporary_hit_points,armor_class,
    ability_scores,defenses,conditions,source_revision,state_revision,
    sheet_snapshot,resource_snapshot,movement_speed_ft,dodge_active
  )
  SELECT old.room_id,v_encounter.encounter_id,old.actor_id,old.actor_type,old.display_name,
    CASE WHEN old.actor_id=v_pc_two::text THEN 30 ELSE old.hit_points END,
    CASE WHEN old.actor_id=v_pc_two::text THEN 30 ELSE old.maximum_hit_points END,
    CASE WHEN old.actor_id=v_pc_two::text THEN 0 ELSE old.temporary_hit_points END,
    old.armor_class,
    CASE WHEN old.actor_id=v_pc_two::text THEN v_character->'abilityScores' ELSE old.ability_scores END,
    old.defenses,
    CASE WHEN old.actor_id=v_pc_two::text THEN v_character->'conditions' ELSE old.conditions END,
    CASE WHEN old.actor_id=v_pc_two::text THEN v_sheet_revision ELSE old.source_revision END,
    old.state_revision+1,
    CASE WHEN old.actor_id=v_pc_two::text THEN v_character ELSE old.sheet_snapshot END,
    CASE WHEN old.actor_id=v_pc_two::text
      THEN coalesce(old.resource_snapshot,'{}'::jsonb)
        ||jsonb_build_object('monk_ki',jsonb_build_object(
          'current',v_ki_before,'maximum',7,'recharge','short_or_long_rest'))
      ELSE old.resource_snapshot END,
    CASE WHEN old.actor_id=v_pc_two::text
      THEN greatest(coalesce((v_character->>'speed')::integer,old.movement_speed_ft),0)
      ELSE old.movement_speed_ft END,
    CASE WHEN old.actor_id=v_pc_two::text THEN false ELSE old.dodge_active END
  FROM gm_combat.combatant_states old
  WHERE old.room_id=v_room AND old.encounter_id=v_previous_encounter_id;

  IF NOT EXISTS (
    SELECT 1 FROM gm_combat.combatant_states
     WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_pc_two::text AND actor_type='player'
  ) THEN
    RAISE EXCEPTION 'S02_MONK_STILLNESS_COMBATANT_FIXTURE_MISSING';
  END IF;

  INSERT INTO gm_combat.combatant_reaction_states(
    room_id,encounter_id,actor_id,actor_type,reaction_available,
    last_spent_at,last_refreshed_round,last_refreshed_turn_index,revision
  )
  SELECT old.room_id,v_encounter.encounter_id,old.actor_id,old.actor_type,
         old.reaction_available,old.last_spent_at,old.last_refreshed_round,
         old.last_refreshed_turn_index,old.revision+1
    FROM gm_combat.combatant_reaction_states old
   WHERE old.room_id=v_room AND old.encounter_id=v_previous_encounter_id;

  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MONK_STILLNESS_TURN_FIXTURE_MISSING'; END IF;
  UPDATE gm_combat.turn_economy
     SET actor_id=v_pc_two::text,turn_index=v_order_index,
         round_no=coalesce((v_encounter.initiative_state->>'round')::integer,1),
         action_used=false,bonus_action_used=false,movement_remaining_ft=40,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_turn;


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
  v_encounter_before:=v_encounter.revision;
  v_turn_before:=v_turn.revision;

  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);

  v_result:=public.s02_monk_stillness_of_mind_v1(
    'GME2E16','fixture-invite-16',v_request_one,
    v_encounter_before,v_turn_before,'charmed'
  );
  IF v_result->>'status'<>'committed'
     OR v_result->>'feature_key'<>'monk_stillness_of_mind'
     OR v_result->>'feature_outcome'<>'condition_ended'
     OR v_result->>'condition_id'<>'charmed'
     OR v_result->>'action_used'<>'true'
     OR v_result->>'ki_spent'<>'0' THEN
    RAISE EXCEPTION 'S02_MONK_STILLNESS_COMMIT_INVALID: %',v_result;
  END IF;

  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  SELECT character INTO v_character FROM public.dnd_players
   WHERE id=v_pc_two AND room_id=v_room;
  IF v_turn.action_used IS DISTINCT FROM true
     OR (SELECT count(*) FROM jsonb_array_elements(v_state.conditions) c(value)
          WHERE c.value->>'condition_id'='charmed')<>0
     OR (SELECT count(*) FROM jsonb_array_elements(v_state.conditions) c(value)
          WHERE c.value->>'condition_id'='frightened')<>1
     OR v_character->'conditions' IS DISTINCT FROM v_state.conditions
     OR (SELECT approved_sheet->'conditions' FROM gm_s02.bindings
          WHERE room_id=v_room AND member_id=v_pc_two) IS DISTINCT FROM v_state.conditions THEN
    RAISE EXCEPTION 'S02_MONK_STILLNESS_CONDITION_OR_ACTION_SYNC_INVALID';
  END IF;

  v_ki_after:=(v_character #>> '{classResources,monk.ki,current}')::integer;
  IF v_ki_after IS DISTINCT FROM v_ki_before
     OR (SELECT (resource_snapshot #>> '{monk_ki,current}')::integer
           FROM gm_combat.combatant_states
          WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
            AND actor_id=v_pc_two::text) IS DISTINCT FROM v_ki_before THEN
    RAISE EXCEPTION 'S02_MONK_STILLNESS_MUST_NOT_SPEND_KI';
  END IF;

  SELECT count(*) INTO v_event_count FROM gm_combat.domain_events
   WHERE room_id=v_room AND aggregate_id=v_encounter.encounter_id
     AND event_type='combat.class_feature.monk_stillness_of_mind.applied'
     AND payload->>'condition_id'='charmed';
  IF v_event_count<>1 OR
     (SELECT count(*) FROM gm_combat.transactional_outbox
       WHERE room_id=v_room AND aggregate_id=v_encounter.encounter_id
         AND topic='combat.class_feature.monk_stillness_of_mind.applied')<>1 THEN
    RAISE EXCEPTION 'S02_MONK_STILLNESS_EVENT_OUTBOX_INVALID';
  END IF;

  v_duplicate:=public.s02_monk_stillness_of_mind_v1(
    'GME2E16','fixture-invite-16',v_request_one,
    v_encounter_before,v_turn_before,'charmed'
  );
  IF v_duplicate->>'status'<>'committed'
     OR v_duplicate->>'idempotent_replay'<>'true'
     OR (SELECT count(*) FROM jsonb_array_elements(
          (SELECT conditions FROM gm_combat.combatant_states
            WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
              AND actor_id=v_pc_two::text)) c(value)
          WHERE c.value->>'condition_id'='charmed')<>0 THEN
    RAISE EXCEPTION 'S02_MONK_STILLNESS_IDEMPOTENCY_INVALID: %',v_duplicate;
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  v_denied:=public.s02_monk_stillness_of_mind_v1(
    'GME2E16','fixture-invite-16',v_request_two,
    v_encounter.revision,v_turn.revision,'frightened'
  );
  IF v_denied->>'status'<>'rejected'
     OR v_denied->>'error_code'<>'S02_MONK_STILLNESS_ACTION_ALREADY_SPENT'
     OR (SELECT action_used FROM gm_combat.turn_economy
          WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'S02_MONK_STILLNESS_ALLOWED_SECOND_ACTION: %',v_denied;
  END IF;

  -- A fresh turn can end the other condition with a new action; Ki remains unchanged.
  UPDATE gm_combat.turn_economy
     SET turn_id=gen_random_uuid(),action_used=false,bonus_action_used=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_turn;
  UPDATE gm_combat.encounters SET revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_encounter;

  v_result:=public.s02_monk_stillness_of_mind_v1(
    'GME2E16','fixture-invite-16',v_request_two,
    v_encounter.revision,v_turn.revision,'frightened'
  );
  IF v_result->>'status'<>'committed' OR v_result->>'condition_id'<>'frightened'
     OR v_result->>'ki_spent'<>'0' THEN
    RAISE EXCEPTION 'S02_MONK_STILLNESS_SECOND_CONDITION_INVALID: %',v_result;
  END IF;
  IF (SELECT conditions FROM gm_combat.combatant_states
       WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
         AND actor_id=v_pc_two::text)<>'[]'::jsonb THEN
    RAISE EXCEPTION 'S02_MONK_STILLNESS_DID_NOT_REMOVE_ONLY_REMAINING_CONDITION';
  END IF;

  -- With neither condition present, the action must remain available.
  UPDATE gm_combat.turn_economy
     SET turn_id=gen_random_uuid(),action_used=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_turn;
  UPDATE gm_combat.encounters SET revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_encounter;
  v_denied:=public.s02_monk_stillness_of_mind_v1(
    'GME2E16','fixture-invite-16',v_request_three,
    v_encounter.revision,v_turn.revision,'charmed'
  );
  IF v_denied->>'status'<>'rejected'
     OR v_denied->>'error_code'<>'S02_MONK_STILLNESS_NO_MATCHING_CONDITION'
     OR (SELECT action_used FROM gm_combat.turn_economy
          WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'S02_MONK_STILLNESS_EMPTY_CONDITION_SIDE_EFFECT: %',v_denied;
  END IF;

  RAISE NOTICE 'PASS: level-7 Monk ends one selected Charmed/Frightened effect with one action, no Ki, Combat Owner sync and idempotent receipt.';
END;
$monk_stillness$;
ROLLBACK;
