-- D&D 5e 2014 Monk Flurry of Blows: two server-rolled unarmed strikes,
-- one bonus action, one Ki, one atomic Combat Owner receipt.
BEGIN;
DO $monk_flurry$
DECLARE
  v_room uuid:='16000000-0000-4000-8000-000000000001';
  v_pc_one uuid:='16400000-0000-4000-8000-000000000001';
  v_pc_two uuid:='16400000-0000-4000-8000-000000000002';
  v_user_one uuid:='71000000-0000-4000-8000-000000000001';
  v_user_two uuid:='71000000-0000-4000-8000-000000000002';
  v_goblin text:='npc:goblin-scout';
  v_bandit text:='npc:bandit';
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_state gm_combat.combatant_states%ROWTYPE;
  v_character jsonb;
  v_order_index integer;
  v_sheet_revision bigint;
  v_result jsonb;
  v_duplicate jsonb;
  v_apply jsonb;
  v_apply_duplicate jsonb;
  v_scene jsonb;
  v_request_id uuid:='ea100000-0000-4000-8000-000000000001';
  v_bad_request uuid:='ea100000-0000-4000-8000-000000000002';
  v_range_request uuid:='ea100000-0000-4000-8000-000000000003';
  v_second_request uuid:='ea100000-0000-4000-8000-000000000004';
  v_empty_request uuid:='ea100000-0000-4000-8000-000000000005';
  v_room_turn integer;
  v_hp_goblin integer;
  v_hp_bandit integer;
  v_expected_goblin integer;
  v_expected_bandit integer;
  v_expected_outcome text;
  v_caught boolean;
  v_apply_request_id uuid:='ea200000-0000-4000-8000-000000000001';
  v_apply_command_id uuid:='ea300000-0000-4000-8000-000000000001';
  v_apply_operation_id uuid:='ea400000-0000-4000-8000-000000000001';
  v_second_apply_request_id uuid:='ea200000-0000-4000-8000-000000000002';
  v_second_apply_command_id uuid:='ea300000-0000-4000-8000-000000000002';
  v_second_apply_operation_id uuid:='ea400000-0000-4000-8000-000000000002';
BEGIN
  IF to_regprocedure('public.s02_monk_flurry_v1(text,text,uuid,bigint,bigint,text,text)') IS NULL
     OR to_regclass('gm_s02.monk_flurry_receipts_2014') IS NULL
     OR to_regprocedure('public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)') IS NULL THEN
    RAISE EXCEPTION 'S02_MONK_FLURRY_SCHEMA_MISSING';
  END IF;
  IF has_function_privilege('anon',
       'public.s02_monk_flurry_v1(text,text,uuid,bigint,bigint,text,text)','EXECUTE')
     OR has_function_privilege('service_role',
       'public.s02_monk_flurry_v1(text,text,uuid,bigint,bigint,text,text)','EXECUTE')
     OR NOT has_function_privilege('authenticated',
       'public.s02_monk_flurry_v1(text,text,uuid,bigint,bigint,text,text)','EXECUTE') THEN
    RAISE EXCEPTION 'S02_MONK_FLURRY_RPC_ACL_INVALID';
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND status='active'
   ORDER BY updated_at DESC,created_at DESC,encounter_id LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MONK_FLURRY_ACTIVE_FIXTURE_MISSING'; END IF;
  INSERT INTO auth.users(id) VALUES(v_user_one),(v_user_two) ON CONFLICT(id) DO NOTHING;

  UPDATE public.dnd_players
     SET character=coalesce(character,'{}'::jsonb)||jsonb_build_object(
       'class','Monk','level',5,'race','Halfling','size','Small','hitDie',8,'speed',40,
       'abilityScores',jsonb_build_object('str',10,'dex',16,'con',14,'int',10,'wis',16,'cha',10),
       'inventoryState',jsonb_build_object('items','[]'::jsonb),
       'classResources',jsonb_build_object('monk.ki',
         jsonb_build_object('max',5,'current',5,'recharge','short_or_long_rest')),
       'conditions','[]'::jsonb
     )
   WHERE id=v_pc_two AND room_id=v_room AND role='player'
   RETURNING character INTO v_character;
  IF v_character IS NULL THEN RAISE EXCEPTION 'S02_MONK_FLURRY_PLAYER_FIXTURE_MISSING'; END IF;

  UPDATE gm_s02.bindings
     SET revision=revision+1,approved_revision=revision+1,approved_sheet=v_character
   WHERE room_id=v_room AND member_id=v_pc_two AND user_id=v_user_two
   RETURNING revision INTO v_sheet_revision;
  IF v_sheet_revision IS NULL THEN RAISE EXCEPTION 'S02_MONK_FLURRY_BINDING_FIXTURE_MISSING'; END IF;

  SELECT (entry.ordinality-1)::integer INTO v_order_index
    FROM jsonb_array_elements(v_encounter.initiative_state->'order')
         WITH ORDINALITY entry(value,ordinality)
   WHERE entry.value->>'actor_id'=v_pc_two::text;
  IF v_order_index IS NULL THEN RAISE EXCEPTION 'S02_MONK_FLURRY_ACTOR_NOT_IN_ORDER'; END IF;

  UPDATE gm_combat.combatant_states
     SET hit_points=20,maximum_hit_points=20,temporary_hit_points=0,armor_class=14,
         ability_scores=v_character->'abilityScores',conditions='[]'::jsonb,dodge_active=false,
         source_revision=v_sheet_revision,sheet_snapshot=v_character,
         resource_snapshot=coalesce(resource_snapshot,'{}'::jsonb)
           ||jsonb_build_object('monk_ki',jsonb_build_object('current',5,'maximum',5,
             'recharge','short_or_long_rest'))
           ||jsonb_build_object('spellcasting',coalesce(v_character->'spellcasting','{}'::jsonb)),
         state_revision=state_revision+1
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MONK_FLURRY_COMBATANT_FIXTURE_MISSING'; END IF;

  UPDATE gm_combat.combatant_states
     SET hit_points=20,maximum_hit_points=20,temporary_hit_points=0,armor_class=1,
         conditions='[]'::jsonb,dodge_active=false,
         sheet_snapshot=jsonb_build_object('statBlock',jsonb_build_object('size','Small')),
         state_revision=state_revision+1
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id IN (v_goblin,v_bandit);
  IF (SELECT count(*) FROM gm_combat.combatant_states
       WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
         AND actor_id IN (v_goblin,v_bandit) AND actor_type='npc')<>2 THEN
    RAISE EXCEPTION 'S02_MONK_FLURRY_NPC_FIXTURE_MISSING';
  END IF;

  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(
           jsonb_set(coalesce(initiative_state,'{}'::jsonb),'{current_actor_id}',to_jsonb(v_pc_two::text),true),
           '{turn_index}',to_jsonb(v_order_index),true
         ),revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_encounter;

  -- A grid-bound test scene: each target is adjacent to the Monk, but both
  -- distinct target selections are independently validated by the server.
  v_scene:=jsonb_build_object(
    'schemaVersion','1','generatorVersion','1.0.0','type','zindan',
    'seed','monk-flurry-2014','width',20,'height',20,
    'settings',jsonb_build_object('grid',true),
    'meta',jsonb_build_object('combatEncounterId',v_encounter.encounter_id::text),
    'geometry',jsonb_build_object('grid',to_jsonb(array_fill(repeat('.',20),ARRAY[20]))),
    'entities',jsonb_build_array(
      jsonb_build_object('id','monk-token','kind','pc','x',0,'y',0,'actorId',v_pc_two::text),
      jsonb_build_object('id','other-pc-token','kind','pc','x',10,'y',10,'actorId',v_pc_one::text),
      jsonb_build_object('id','goblin-token','kind','enemy','x',1,'y',0,'actorId',v_goblin),
      jsonb_build_object('id','bandit-token','kind','enemy','x',1,'y',1,'actorId',v_bandit)
    )
  );
  INSERT INTO gm_scene.room_scenes(room_id,revision,scene_json,scene_digest,updated_by)
  VALUES(v_room,1,v_scene,repeat('f',64),v_user_two)
  ON CONFLICT(room_id) DO UPDATE
    SET revision=gm_scene.room_scenes.revision+1,scene_json=EXCLUDED.scene_json,
        scene_digest=EXCLUDED.scene_digest,updated_by=EXCLUDED.updated_by,
        updated_at=clock_timestamp();

  UPDATE gm_combat.turn_economy
     SET actor_id=v_pc_two::text,turn_index=v_order_index,
         round_no=coalesce((v_encounter.initiative_state->>'round')::integer,1),
         turn_id=gen_random_uuid(),action_used=false,bonus_action_used=false,
         attack_action_attacks_total=2,attack_action_attacks_remaining=1,
         attack_action_weapon_instance_ids=ARRAY['monk-main-attack-001']::text[],
         attack_action_loading_weapon_ids=ARRAY[]::text[],
         attack_action_weapon_instance_id='monk-main-attack-001',
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_turn;

  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);

  -- Flurry is not available before the complete Attack action (including Extra Attack).
  v_result:=public.s02_monk_flurry_v1(
    'GME2E16','fixture-invite-16',v_bad_request,v_encounter.revision,v_turn.revision,
    v_goblin,v_bandit
  );
  IF v_result->>'status'<>'rejected'
     OR v_result->>'error_code'<>'S02_MONK_FLURRY_ATTACK_ACTION_NOT_COMPLETE'
     OR (SELECT bonus_action_used FROM gm_combat.turn_economy
          WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id) THEN
    RAISE EXCEPTION 'S02_MONK_FLURRY_PREMATURE_USE_ACCEPTED: %',v_result;
  END IF;

  -- The second attack completes Extra Attack; now Flurry may be queued.
  UPDATE gm_combat.turn_economy
     SET action_used=true,attack_action_attacks_remaining=0,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_turn;
  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(scene_json,'{entities,3,y}','2'::jsonb,true),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room;
  v_result:=public.s02_monk_flurry_v1(
    'GME2E16','fixture-invite-16',v_range_request,v_encounter.revision,v_turn.revision,
    v_goblin,v_bandit
  );
  IF v_result->>'status'<>'rejected'
     OR v_result->>'error_code'<>'S02_MONK_FLURRY_TARGET_OUT_OF_REACH'
     OR (SELECT uses_remaining FROM gm_s02.class_feature_resources
          WHERE room_id=v_room AND member_id=v_pc_two AND feature_key='monk_ki')<>5
     OR (SELECT bonus_action_used FROM gm_combat.turn_economy
          WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id) THEN
    RAISE EXCEPTION 'S02_MONK_FLURRY_RANGE_OR_NO_SPEND_GUARD_INVALID: %',v_result;
  END IF;
  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(scene_json,'{entities,3,y}','1'::jsonb,true),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room;

  v_result:=public.s02_monk_flurry_v1(
    'GME2E16','fixture-invite-16',v_request_id,v_encounter.revision,v_turn.revision,
    v_goblin,v_bandit
  );
  IF v_result->>'status'<>'committed'
     OR v_result->'result'->>'roll_kind'<>'weapon_attack'
     OR v_result->'result'->>'monk_flurry'<>'true'
     OR jsonb_array_length(v_result->'result'->'monk_flurry_attacks')<>2
     OR v_result->'result'->>'monk_flurry_die'<>'d6'
     OR v_result->'result'->>'monk_martial_arts_active'<>'true'
     OR v_result->'result'->>'damage_type'<>'bludgeoning'
     OR v_result->'result'->>'damage_magical'<>'false' THEN
    RAISE EXCEPTION 'S02_MONK_FLURRY_ROLL_RESULT_INVALID: %',v_result;
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(v_result->'result'->'monk_flurry_attacks') a(value)
     WHERE a.value->>'damage_dice_formula'<>'1d6'
        OR a.value->>'ability'<>'dex'
        OR (a.value->>'attack_bonus')::integer<>6
        OR a.value->>'damage_type'<>'bludgeoning'
        OR a.value->>'damage_magical'<>'false'
  ) THEN
    RAISE EXCEPTION 'S02_MONK_FLURRY_MARTIAL_ARTS_RULES_INVALID: %',v_result;
  END IF;

  v_duplicate:=public.s02_monk_flurry_v1(
    'GME2E16','fixture-invite-16',v_request_id,v_encounter.revision,v_turn.revision,
    v_goblin,v_bandit
  );
  IF v_duplicate->>'status'<>'committed'
     OR v_duplicate->>'idempotent_replay'<>'true'
     OR v_duplicate->>'receipt_id'<>v_result->>'receipt_id' THEN
    RAISE EXCEPTION 'S02_MONK_FLURRY_S02_IDEMPOTENCY_FAILED: %',v_duplicate;
  END IF;

  SELECT hit_points INTO v_hp_goblin FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_goblin;
  SELECT hit_points INTO v_hp_bandit FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_bandit;
  v_expected_goblin:=CASE WHEN (v_result->'result'->'monk_flurry_attacks'->0->>'hit')::boolean
    THEN (v_result->'result'->'monk_flurry_attacks'->0->>'damage_total')::integer ELSE 0 END;
  v_expected_bandit:=CASE WHEN (v_result->'result'->'monk_flurry_attacks'->1->>'hit')::boolean
    THEN (v_result->'result'->'monk_flurry_attacks'->1->>'damage_total')::integer ELSE 0 END;

  v_apply:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_user_two,v_pc_two,
    'ea300000-0000-4000-8000-000000000001',
    'ea400000-0000-4000-8000-000000000001',
    v_apply_request_id,'monk-flurry-apply-2014-001',
    'sha256:'||repeat('a',64),(v_result->>'receipt_id')::uuid
  );
  v_expected_outcome:=CASE WHEN v_expected_goblin+v_expected_bandit>0 THEN 'hit' ELSE 'miss' END;
  IF v_apply->>'status'<>'committed'
     OR v_apply->>'attack_outcome' IS DISTINCT FROM v_expected_outcome
     OR v_apply->'attack_result'->>'monk_flurry'<>'true'
     OR v_apply->'combat_result'->>'status'<>'committed' THEN
    RAISE EXCEPTION 'V5_MONK_FLURRY_OWNER_APPLY_INVALID: %',v_apply;
  END IF;

  IF (SELECT hit_points FROM gm_combat.combatant_states
       WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_goblin)
       <>v_hp_goblin-v_expected_goblin
     OR (SELECT hit_points FROM gm_combat.combatant_states
       WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_bandit)
       <>v_hp_bandit-v_expected_bandit
     OR (SELECT uses_remaining FROM gm_s02.class_feature_resources
          WHERE room_id=v_room AND member_id=v_pc_two AND feature_key='monk_ki')<>4
     OR (SELECT bonus_action_used FROM gm_combat.turn_economy
          WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id) IS DISTINCT FROM true
     OR (SELECT (character #>> '{classResources,monk.ki,current}')::integer
           FROM public.dnd_players WHERE id=v_pc_two AND room_id=v_room)<>4
     OR (SELECT (approved_sheet #>> '{classResources,monk.ki,current}')::integer
           FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc_two)<>4
     OR (SELECT resource_snapshot #>> '{monk_ki,current}'
           FROM gm_combat.combatant_states WHERE room_id=v_room
             AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text)<>'4' THEN
    RAISE EXCEPTION 'V5_MONK_FLURRY_NOT_ATOMICALLY_APPLIED';
  END IF;

  v_apply_duplicate:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision+1,v_user_two,v_pc_two,
    'ea300000-0000-4000-8000-000000000001',
    'ea400000-0000-4000-8000-000000000001',
    v_apply_request_id,'monk-flurry-apply-2014-001',
    'sha256:'||repeat('a',64),(v_result->>'receipt_id')::uuid
  );
  IF v_apply_duplicate->>'status'<>'duplicate'
     OR (SELECT uses_remaining FROM gm_s02.class_feature_resources
          WHERE room_id=v_room AND member_id=v_pc_two AND feature_key='monk_ki')<>4 THEN
    RAISE EXCEPTION 'V5_MONK_FLURRY_COMBAT_OWNER_IDEMPOTENCY_FAILED: %',v_apply_duplicate;
  END IF;

  -- Bonus action cannot be spent twice in the same turn.
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  v_duplicate:=public.s02_monk_flurry_v1(
    'GME2E16','fixture-invite-16',v_bad_request,v_encounter.revision,v_turn.revision,
    v_goblin,v_bandit
  );
  IF v_duplicate->>'status'<>'rejected'
     OR v_duplicate->>'error_code'<>'S02_MONK_FLURRY_BONUS_ACTION_ALREADY_SPENT' THEN
    RAISE EXCEPTION 'S02_MONK_FLURRY_SECOND_BONUS_ACTION_ACCEPTED: %',v_duplicate;
  END IF;

  -- A concurrent resource change cannot leave HP damaged or the bonus action spent.
  UPDATE gm_combat.turn_economy
     SET turn_id=gen_random_uuid(),bonus_action_used=false,action_used=true,
         attack_action_attacks_total=2,attack_action_attacks_remaining=0,
         attack_action_weapon_instance_ids=ARRAY['monk-next-attack-001','monk-next-attack-002']::text[],
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_turn;
  UPDATE gm_combat.encounters SET revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_encounter;
  v_result:=public.s02_monk_flurry_v1(
    'GME2E16','fixture-invite-16',v_second_request,v_encounter.revision,v_turn.revision,
    v_goblin,v_bandit
  );
  IF v_result->>'status'<>'committed' THEN
    RAISE EXCEPTION 'S02_MONK_FLURRY_SECOND_RECEIPT_PREPARE_FAILED: %',v_result;
  END IF;
  UPDATE gm_s02.class_feature_resources SET uses_remaining=0
   WHERE room_id=v_room AND member_id=v_pc_two AND feature_key='monk_ki';
  v_caught:=false;
  BEGIN
    PERFORM public.gm_v5_apply_s02_weapon_attack_receipt_v1(
      v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
      v_encounter.revision,v_user_two,v_pc_two,
      v_second_apply_command_id,v_second_apply_operation_id,
      v_second_apply_request_id,'monk-flurry-apply-2014-002',
      'sha256:'||repeat('b',64),(v_result->>'receipt_id')::uuid
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='V5_S02_MONK_FLURRY_KI_NO_LONGER_AVAILABLE';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught
     OR (SELECT bonus_action_used FROM gm_combat.turn_economy
          WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id)
     OR (SELECT hit_points FROM gm_combat.combatant_states
          WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_goblin)
        < v_hp_goblin-v_expected_goblin THEN
    RAISE EXCEPTION 'V5_MONK_FLURRY_ATOMIC_RESOURCE_ROLLBACK_FAILED';
  END IF;

  -- No Ki means a new Flurry request is rejected without consuming the bonus action.
  UPDATE gm_combat.turn_economy
     SET turn_id=gen_random_uuid(),bonus_action_used=false,revision=revision+1
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_turn;
  UPDATE gm_combat.encounters SET revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_encounter;
  v_duplicate:=public.s02_monk_flurry_v1(
    'GME2E16','fixture-invite-16',v_empty_request,v_encounter.revision,v_turn.revision,
    v_goblin,v_bandit
  );
  IF v_duplicate->>'status'<>'rejected'
     OR v_duplicate->>'error_code'<>'S02_MONK_FLURRY_NO_KI_REMAINING'
     OR (SELECT bonus_action_used FROM gm_combat.turn_economy
          WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id) THEN
    RAISE EXCEPTION 'S02_MONK_FLURRY_EMPTY_KI_SIDE_EFFECT: %',v_duplicate;
  END IF;

  RAISE NOTICE 'PASS: Monk Flurry requires completed Attack action; two server-rolled 2014 unarmed strikes commit with one Ki/bonus action and idempotent atomic Combat Owner apply.';
END;
$monk_flurry$;
ROLLBACK;
