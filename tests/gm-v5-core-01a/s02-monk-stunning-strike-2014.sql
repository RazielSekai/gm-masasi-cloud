-- D&D 5e 2014 Monk Stunning Strike: eligible hit, server CON save,
-- one Ki per strike, idempotency, mirror sync and end-of-next-turn expiry.
BEGIN;
DO $monk_stunning$
DECLARE
  v_room uuid:='16000000-0000-4000-8000-000000000001';
  v_pc_one uuid:='16400000-0000-4000-8000-000000000001';
  v_pc_two uuid:='16400000-0000-4000-8000-000000000002';
  v_user_one uuid:='71000000-0000-4000-8000-000000000001';
  v_user_two uuid:='71000000-0000-4000-8000-000000000002';
  v_bandit text:='npc:bandit';
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_state gm_combat.combatant_states%ROWTYPE;
  v_character_one jsonb;
  v_character_two jsonb;
  v_sheet_revision_one bigint;
  v_sheet_revision_two bigint;
  v_order_index integer;
  v_scene jsonb;
  v_flurry jsonb;
  v_apply jsonb;
  v_first jsonb;
  v_first_replay jsonb;
  v_second_hit_duplicate jsonb;
  v_second jsonb;
  v_receipt_id uuid;
  v_original_turn_id uuid;
  v_first_request uuid:='ea510000-0000-4000-8000-000000000001';
  v_first_apply_request uuid:='ea520000-0000-4000-8000-000000000001';
  v_first_apply_command uuid:='ea530000-0000-4000-8000-000000000001';
  v_first_apply_operation uuid:='ea540000-0000-4000-8000-000000000001';
  v_stun_request uuid:='ea550000-0000-4000-8000-000000000001';
  v_stun_replay_request uuid:='ea550000-0000-4000-8000-000000000002';
  v_second_stun_request uuid:='ea550000-0000-4000-8000-000000000003';
  v_ki integer;
BEGIN
  IF to_regprocedure('public.s02_monk_stunning_strike_v1(text,text,uuid,bigint,bigint,uuid,integer)') IS NULL
     OR to_regclass('gm_s02.monk_stunning_strike_receipts_2014') IS NULL
     OR to_regprocedure('gm_combat.expire_stunning_strike_on_source_turn_end_2014()') IS NULL THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_SCHEMA_MISSING';
  END IF;
  IF has_function_privilege('anon',
        'public.s02_monk_stunning_strike_v1(text,text,uuid,bigint,bigint,uuid,integer)','EXECUTE')
     OR has_function_privilege('service_role',
        'public.s02_monk_stunning_strike_v1(text,text,uuid,bigint,bigint,uuid,integer)','EXECUTE')
     OR NOT has_function_privilege('authenticated',
        'public.s02_monk_stunning_strike_v1(text,text,uuid,bigint,bigint,uuid,integer)','EXECUTE')
     OR NOT (SELECT relrowsecurity FROM pg_class
              WHERE oid='gm_s02.monk_stunning_strike_receipts_2014'::regclass)
     OR has_table_privilege('authenticated','gm_s02.monk_stunning_strike_receipts_2014','SELECT')
     OR has_table_privilege('anon','gm_s02.monk_stunning_strike_receipts_2014','INSERT') THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_ACL_OR_RLS_INVALID';
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND status='active'
   ORDER BY updated_at DESC,created_at DESC,encounter_id LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MONK_STUNNING_ACTIVE_FIXTURE_MISSING'; END IF;

  INSERT INTO auth.users(id) VALUES(v_user_one),(v_user_two) ON CONFLICT(id) DO NOTHING;

  -- Target PC: level-1 Rogue with CON 1 and no Constitution save proficiency.
  v_character_one:=jsonb_build_object(
    'class','Rogue','level',1,'race','Human','size','Medium','hitDie',8,'speed',30,
    'abilityScores',jsonb_build_object('str',10,'dex',12,'con',1,'int',12,'wis',10,'cha',10),
    'inventoryState',jsonb_build_object('items','[]'::jsonb),
    'classResources','{}'::jsonb,'conditions','[]'::jsonb
  );
  UPDATE public.dnd_players SET character=v_character_one
   WHERE id=v_pc_one AND room_id=v_room AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MONK_STUNNING_TARGET_PC_MISSING'; END IF;
  UPDATE gm_s02.bindings
     SET revision=revision+1,approved_revision=revision+1,approved_sheet=v_character_one
   WHERE room_id=v_room AND member_id=v_pc_one AND user_id=v_user_one
   RETURNING revision INTO v_sheet_revision_one;
  IF v_sheet_revision_one IS NULL THEN RAISE EXCEPTION 'S02_MONK_STUNNING_TARGET_BINDING_MISSING'; END IF;

  -- Attacking Monk: level 5, WIS 16 (DC 14), 5 Ki.
  v_character_two:=jsonb_build_object(
    'class','Monk','level',5,'race','Halfling','size','Small','hitDie',8,'speed',40,
    'abilityScores',jsonb_build_object('str',10,'dex',16,'con',14,'int',10,'wis',16,'cha',10),
    'inventoryState',jsonb_build_object('items','[]'::jsonb),
    'classResources',jsonb_build_object('monk.ki',
      jsonb_build_object('max',5,'current',5,'recharge','short_or_long_rest')),
    'conditions','[]'::jsonb
  );
  UPDATE public.dnd_players SET character=v_character_two
   WHERE id=v_pc_two AND room_id=v_room AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MONK_STUNNING_MONK_PC_MISSING'; END IF;
  UPDATE gm_s02.bindings
     SET revision=revision+1,approved_revision=revision+1,approved_sheet=v_character_two
   WHERE room_id=v_room AND member_id=v_pc_two AND user_id=v_user_two
   RETURNING revision INTO v_sheet_revision_two;
  IF v_sheet_revision_two IS NULL THEN RAISE EXCEPTION 'S02_MONK_STUNNING_MONK_BINDING_MISSING'; END IF;

  INSERT INTO gm_s02.class_feature_resources(
    room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,source_revision
  ) VALUES(v_room,v_pc_two,'monk_ki',5,5,'short_or_long_rest',v_sheet_revision_two)
  ON CONFLICT(room_id,member_id,feature_key) DO UPDATE
    SET maximum_uses=5,uses_remaining=5,reset_kind='short_or_long_rest',
        source_revision=EXCLUDED.source_revision,updated_at=clock_timestamp();

  SELECT (entry.ordinality-1)::integer INTO v_order_index
    FROM jsonb_array_elements(v_encounter.initiative_state->'order')
         WITH ORDINALITY entry(value,ordinality)
   WHERE entry.value->>'actor_id'=v_pc_two::text;
  IF v_order_index IS NULL THEN RAISE EXCEPTION 'S02_MONK_STUNNING_ACTOR_NOT_IN_ORDER'; END IF;

  UPDATE gm_combat.combatant_states
     SET hit_points=20,maximum_hit_points=20,temporary_hit_points=0,armor_class=14,
         ability_scores=v_character_one->'abilityScores',conditions='[]'::jsonb,
         source_revision=v_sheet_revision_one,sheet_snapshot=v_character_one,
         resource_snapshot=coalesce(resource_snapshot,'{}'::jsonb),state_revision=state_revision+1
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_one::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MONK_STUNNING_TARGET_STATE_MISSING'; END IF;

  UPDATE gm_combat.combatant_states
     SET hit_points=20,maximum_hit_points=20,temporary_hit_points=0,armor_class=14,
         ability_scores=v_character_two->'abilityScores',conditions='[]'::jsonb,dodge_active=false,
         source_revision=v_sheet_revision_two,sheet_snapshot=v_character_two,
         resource_snapshot=coalesce(resource_snapshot,'{}'::jsonb)
           ||jsonb_build_object('monk_ki',jsonb_build_object(
             'current',5,'maximum',5,'recharge','short_or_long_rest')),
         state_revision=state_revision+1
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MONK_STUNNING_MONK_STATE_MISSING'; END IF;

  -- NPC target has a canonical total Constitution save bonus of +12.
  UPDATE gm_combat.combatant_states
     SET hit_points=20,maximum_hit_points=20,temporary_hit_points=0,armor_class=1,
         ability_scores=jsonb_build_object('str',10,'dex',10,'con',10,'int',10,'wis',10,'cha',10),
         conditions='[]'::jsonb,
         sheet_snapshot=jsonb_build_object('statBlock',jsonb_build_object(
           'size','Medium','abilityScores',jsonb_build_object(
             'str',10,'dex',10,'con',10,'int',10,'wis',10,'cha',10),
           'savingThrowBonuses',jsonb_build_object('con',12)
         )),
         state_revision=state_revision+1
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_bandit;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MONK_STUNNING_NPC_TARGET_MISSING'; END IF;

  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(
           jsonb_set(coalesce(initiative_state,'{}'::jsonb),'{current_actor_id}',to_jsonb(v_pc_two::text),true),
           '{turn_index}',to_jsonb(v_order_index),true
         ),revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_encounter;

  v_scene:=jsonb_build_object(
    'schemaVersion','1','generatorVersion','1.0.0','type','zindan',
    'seed','monk-stunning-strike-2014','width',20,'height',20,
    'settings',jsonb_build_object('grid',true),
    'meta',jsonb_build_object('combatEncounterId',v_encounter.encounter_id::text),
    'geometry',jsonb_build_object('grid',to_jsonb(array_fill(repeat('.',20),ARRAY[20]))),
    'entities',jsonb_build_array(
      jsonb_build_object('id','monk-token','kind','pc','x',0,'y',0,'actorId',v_pc_two::text),
      jsonb_build_object('id','target-pc-token','kind','pc','x',1,'y',0,'actorId',v_pc_one::text),
      jsonb_build_object('id','bandit-token','kind','enemy','x',1,'y',1,'actorId',v_bandit)
    )
  );
  INSERT INTO gm_scene.room_scenes(room_id,revision,scene_json,scene_digest,updated_by)
  VALUES(v_room,1,v_scene,repeat('e',64),v_user_two)
  ON CONFLICT(room_id) DO UPDATE
    SET revision=gm_scene.room_scenes.revision+1,scene_json=EXCLUDED.scene_json,
        scene_digest=EXCLUDED.scene_digest,updated_by=EXCLUDED.updated_by,
        updated_at=clock_timestamp();

  UPDATE gm_combat.turn_economy
     SET actor_id=v_pc_two::text,turn_index=v_order_index,
         round_no=coalesce((v_encounter.initiative_state->>'round')::integer,1),
         turn_id=gen_random_uuid(),action_used=true,bonus_action_used=false,
         attack_action_attacks_total=2,attack_action_attacks_remaining=0,
         attack_action_weapon_instance_ids=ARRAY['monk-main-attack-001']::text[],
         attack_action_loading_weapon_ids=ARRAY[]::text[],
         attack_action_weapon_instance_id='monk-main-attack-001',
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_turn;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MONK_STUNNING_TURN_ECONOMY_MISSING'; END IF;

  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);

  -- Two adjacent, distinct Flurry hits create one real, signed attack receipt.
  PERFORM setseed(0.42);
  v_flurry:=public.s02_monk_flurry_v1(
    'GME2E16','fixture-invite-16','ea510000-0000-4000-8000-000000000010',
    v_encounter.revision,v_turn.revision,v_pc_one::text,v_bandit
  );
  IF v_flurry->>'status'<>'committed'
     OR v_flurry->'result'->>'monk_flurry'<>'true'
     OR jsonb_array_length(v_flurry->'result'->'monk_flurry_attacks')<>2
     OR (v_flurry->'result'->'monk_flurry_attacks'->0->>'hit')<>'true'
     OR (v_flurry->'result'->'monk_flurry_attacks'->1->>'hit')<>'true'
     OR v_flurry->'result'->>'turn_id'<>v_turn.turn_id::text THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_FLURRY_RECEIPT_INVALID: %',v_flurry;
  END IF;
  v_receipt_id:=(v_flurry->>'receipt_id')::uuid;

  v_apply:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_user_two,v_pc_two,
    'ea530000-0000-4000-8000-000000000010',
    'ea540000-0000-4000-8000-000000000010',
    'ea520000-0000-4000-8000-000000000010',
    'monk-stunning-flurry-apply-2014-010',
    'sha256:'||repeat('b',64),v_receipt_id
  );
  IF v_apply->>'status'<>'committed'
     OR v_apply->'attack_result'->>'monk_flurry'<>'true'
     OR v_apply->'combat_result'->>'status'<>'committed' THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_FLURRY_OWNER_APPLY_INVALID: %',v_apply;
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  v_original_turn_id:=v_turn.turn_id;

  -- Low CON target: deterministic d20=6, modifier -5, fails DC 14.
  PERFORM setseed(-0.1);
  v_first:=public.s02_monk_stunning_strike_v1(
    'GME2E16','fixture-invite-16',v_stun_request,
    v_encounter.revision,v_turn.revision,v_receipt_id,1
  );
  IF v_first->>'status'<>'committed'
     OR v_first->>'feature_outcome'<>'stunned'
     OR (v_first->>'save_dc')::integer<>14
     OR (v_first->>'save_roll')::integer<>6
     OR (v_first->>'save_bonus')::integer<>-5
     OR (v_first->>'save_total')::integer<>1
     OR v_first->>'condition_applied'<>'true'
     OR v_first->>'turn_id'<>v_original_turn_id::text THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_FAILED_SAVE_RESULT_INVALID: %',v_first;
  END IF;

  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_one::text;
  IF NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(v_state.conditions) c(value)
     WHERE c.value->>'condition_id'='stunned'
       AND c.value->>'source_actor_id'=v_pc_two::text
       AND c.value->>'source_turn_id'=v_original_turn_id::text
       AND c.value->>'expires_at_source_turn_end'='true'
  ) OR NOT EXISTS (
    SELECT 1 FROM public.dnd_players p,
      jsonb_array_elements(p.character->'conditions') c(value)
     WHERE p.id=v_pc_one AND p.room_id=v_room AND c.value->>'condition_id'='stunned'
  ) OR NOT EXISTS (
    SELECT 1 FROM gm_s02.bindings b,
      jsonb_array_elements(b.approved_sheet->'conditions') c(value)
     WHERE b.room_id=v_room AND b.member_id=v_pc_one AND c.value->>'condition_id'='stunned'
  ) THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_PLAYER_CONDITION_MIRRORS_INVALID';
  END IF;

  SELECT uses_remaining INTO v_ki
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room AND member_id=v_pc_two AND feature_key='monk_ki';
  IF v_ki<>3
     OR (SELECT (character #>> '{classResources,monk.ki,current}')::integer
           FROM public.dnd_players WHERE id=v_pc_two AND room_id=v_room)<>3
     OR (SELECT (approved_sheet #>> '{classResources,monk.ki,current}')::integer
           FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc_two)<>3
     OR (SELECT (resource_snapshot #>> '{monk_ki,current}')::integer
           FROM gm_combat.combatant_states
          WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text)<>3 THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_FIRST_KI_MIRROR_SYNC_INVALID';
  END IF;

  -- Same request replays; a new request for the same hit is also a duplicate.
  v_first_replay:=public.s02_monk_stunning_strike_v1(
    'GME2E16','fixture-invite-16',v_stun_request,
    v_encounter.revision,v_turn.revision,v_receipt_id,1
  );
  IF v_first_replay->>'status'<>'committed'
     OR v_first_replay->>'idempotent_replay'<>'true'
     OR v_first_replay->>'save_roll'<>v_first->>'save_roll' THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_REQUEST_IDEMPOTENCY_FAILED: %',v_first_replay;
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  v_second_hit_duplicate:=public.s02_monk_stunning_strike_v1(
    'GME2E16','fixture-invite-16',v_stun_replay_request,
    v_encounter.revision,v_turn.revision,v_receipt_id,1
  );
  IF v_second_hit_duplicate->>'status'<>'duplicate'
     OR v_second_hit_duplicate->>'original_request_id'<>v_stun_request::text THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_HIT_IDEMPOTENCY_FAILED: %',v_second_hit_duplicate;
  END IF;

  -- NPC has an approved total CON save bonus of +12: d20=15 succeeds DC 14.
  PERFORM setseed(0.42);
  v_second:=public.s02_monk_stunning_strike_v1(
    'GME2E16','fixture-invite-16',v_second_stun_request,
    v_encounter.revision,v_turn.revision,v_receipt_id,2
  );
  IF v_second->>'status'<>'committed'
     OR v_second->>'feature_outcome'<>'saved'
     OR (v_second->>'save_roll')::integer<>15
     OR (v_second->>'save_bonus')::integer<>12
     OR (v_second->>'save_total')::integer<>27
     OR v_second->>'condition_applied'<>'false' THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_SUCCESSFUL_SAVE_RESULT_INVALID: %',v_second;
  END IF;
  IF EXISTS (
    SELECT 1 FROM gm_combat.combatant_states c,
      jsonb_array_elements(coalesce(c.conditions,'[]'::jsonb)) condition(value)
     WHERE c.room_id=v_room AND c.encounter_id=v_encounter.encounter_id
       AND c.actor_id=v_bandit AND condition.value->>'condition_id'='stunned'
  ) THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_TARGET_STUNNED_AFTER_SUCCESSFUL_SAVE';
  END IF;

  SELECT uses_remaining INTO v_ki
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room AND member_id=v_pc_two AND feature_key='monk_ki';
  IF v_ki<>2 THEN RAISE EXCEPTION 'S02_MONK_STUNNING_SECOND_KI_SPEND_INVALID: %',v_ki; END IF;

  -- The condition survives the attacker's current turn and an intervening turn,
  -- then expires at the end of that Monk's next turn.
  UPDATE gm_combat.turn_economy
     SET actor_id=v_bandit,turn_id=gen_random_uuid(),revision=revision+1,
         updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  IF NOT EXISTS (
    SELECT 1 FROM gm_combat.combatant_states c,
      jsonb_array_elements(coalesce(c.conditions,'[]'::jsonb)) condition(value)
     WHERE c.room_id=v_room AND c.encounter_id=v_encounter.encounter_id
       AND c.actor_id=v_pc_one::text AND condition.value->>'condition_id'='stunned'
  ) THEN RAISE EXCEPTION 'S02_MONK_STUNNING_EXPIRED_ON_ORIGINAL_TURN_END'; END IF;

  UPDATE gm_combat.turn_economy
     SET actor_id=v_pc_two::text,turn_id=gen_random_uuid(),revision=revision+1,
         updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  UPDATE gm_combat.turn_economy
     SET actor_id=v_bandit,turn_id=gen_random_uuid(),revision=revision+1,
         updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;

  IF EXISTS (
    SELECT 1 FROM gm_combat.combatant_states c,
      jsonb_array_elements(coalesce(c.conditions,'[]'::jsonb)) condition(value)
     WHERE c.room_id=v_room AND c.encounter_id=v_encounter.encounter_id
       AND c.actor_id=v_pc_one::text AND condition.value->>'condition_id'='stunned'
  ) OR EXISTS (
    SELECT 1 FROM public.dnd_players p,
      jsonb_array_elements(coalesce(p.character->'conditions','[]'::jsonb)) condition(value)
     WHERE p.id=v_pc_one AND p.room_id=v_room AND condition.value->>'condition_id'='stunned'
  ) OR EXISTS (
    SELECT 1 FROM gm_s02.bindings b,
      jsonb_array_elements(coalesce(b.approved_sheet->'conditions','[]'::jsonb)) condition(value)
     WHERE b.room_id=v_room AND b.member_id=v_pc_one AND condition.value->>'condition_id'='stunned'
  ) THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_NEXT_TURN_EXPIRY_MIRRORS_INVALID';
  END IF;

  IF position('melee_weapon_attack' IN pg_get_functiondef(
       'public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure))=0
     OR position('turn_id' IN pg_get_functiondef(
       'public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure))=0
     OR position('stunned' IN pg_get_functiondef(
       'public.s02_roll_gm_spell_attack_v1(text,text,integer)'::regprocedure))=0
     OR position('stunned' IN pg_get_functiondef(
       'public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure))=0
     OR position('v_stunned_auto_fail' IN pg_get_functiondef(
       'public.s02_roll_gm_request(text,text,text,text,integer)'::regprocedure))=0
     OR position('v_auto_fail' IN pg_get_functiondef(
       'public.s02_roll_gm_spell_save_v1(text,text,integer)'::regprocedure))=0
     OR position('v_target_auto_failure' IN pg_get_functiondef(
       'public.s02_roll_gm_spell_area_save_v2(uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text,integer,integer)'::regprocedure))=0 THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_ATTACK_RULE_INTEGRATION_MISSING';
  END IF;
END;
$monk_stunning$;
ROLLBACK;
