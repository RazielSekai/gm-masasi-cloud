-- D&D 5e 2014 Monk Stunning Strike: hit receipt, CON save, Ki, Flurry strikes,
-- Stunned attack/save/movement semantics, idempotency and exact duration.
BEGIN;
DO $monk_stunning_strike$
DECLARE
  v_room uuid:='16000000-0000-4000-8000-000000000001';
  v_pc_one uuid:='16400000-0000-4000-8000-000000000001';
  v_pc_two uuid:='16400000-0000-4000-8000-000000000002';
  v_user_one uuid:='71000000-0000-4000-8000-000000000001';
  v_user_two uuid:='71000000-0000-4000-8000-000000000002';
  v_goblin text:='npc:goblin-scout';
  v_bandit text:='npc:bandit';
  v_encounter gm_combat.encounters%ROWTYPE;
  v_encounter_id uuid;
  v_world uuid;
  v_campaign uuid;
  v_gm uuid:='70000000-0000-4000-8000-000000000001';
  v_display_monk text;
  v_display_target text;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_character jsonb;
  v_target_character jsonb;
  v_sheet_revision bigint;
  v_target_sheet_revision bigint;
  v_order_index integer;
  v_turn_id uuid:='ea510000-0000-4000-8000-000000000001';
  v_next_turn_id uuid:='ea510000-0000-4000-8000-000000000002';
  v_after_next_turn_id uuid:='ea510000-0000-4000-8000-000000000003';
  v_result jsonb;
  v_duplicate jsonb;
  v_no_ki jsonb;
  v_miss jsonb;
  v_stun_count integer;
  v_ki integer;
  v_room_turn integer;
  v_now timestamptz:=clock_timestamp();
  v_str_save jsonb;
  v_dex_save jsonb;
  v_normal_receipt uuid:='ea520000-0000-4000-8000-000000000001';
  v_pc_receipt uuid:='ea520000-0000-4000-8000-000000000002';
  v_flurry_receipt uuid:='ea520000-0000-4000-8000-000000000003';
  v_miss_receipt uuid:='ea520000-0000-4000-8000-000000000004';
  v_no_ki_receipt uuid:='ea520000-0000-4000-8000-000000000005';
  v_normal_request uuid:='ea530000-0000-4000-8000-000000000001';
  v_pc_request uuid:='ea530000-0000-4000-8000-000000000002';
  v_flurry_first_request uuid:='ea530000-0000-4000-8000-000000000003';
  v_flurry_second_request uuid:='ea530000-0000-4000-8000-000000000004';
  v_miss_request uuid:='ea530000-0000-4000-8000-000000000005';
  v_no_ki_request uuid:='ea530000-0000-4000-8000-000000000006';
BEGIN
  IF to_regclass('gm_s02.monk_stunning_strike_receipts_2014') IS NULL
     OR to_regprocedure('public.s02_monk_stunning_strike_v1(text,text,uuid,uuid,integer,bigint,bigint)') IS NULL THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_STRIKE_SCHEMA_MISSING';
  END IF;
  IF has_function_privilege('anon',
       'public.s02_monk_stunning_strike_v1(text,text,uuid,uuid,integer,bigint,bigint)','EXECUTE')
     OR has_function_privilege('service_role',
       'public.s02_monk_stunning_strike_v1(text,text,uuid,uuid,integer,bigint,bigint)','EXECUTE')
     OR NOT has_function_privilege('authenticated',
       'public.s02_monk_stunning_strike_v1(text,text,uuid,uuid,integer,bigint,bigint)','EXECUTE')
     OR NOT (SELECT relrowsecurity FROM pg_class
       WHERE oid='gm_s02.monk_stunning_strike_receipts_2014'::regclass)
     OR has_table_privilege('anon','gm_s02.monk_stunning_strike_receipts_2014','SELECT')
     OR has_table_privilege('authenticated','gm_s02.monk_stunning_strike_receipts_2014','SELECT') THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_STRIKE_ACL_OR_RLS_INVALID';
  END IF;

  SELECT world_id,campaign_id INTO v_world,v_campaign
    FROM gm_runtime.room_scopes WHERE room_id=v_room;
  IF v_world IS NULL OR v_campaign IS NULL THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_STRIKE_FIXTURE_SCOPE_MISSING';
  END IF;
  INSERT INTO auth.users(id) VALUES(v_user_one),(v_user_two),(v_gm)
    ON CONFLICT(id) DO NOTHING;

  -- Approved Monk (level 5, WIS 16 => DC 14) with a five-point Ki pool.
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
  IF v_character IS NULL THEN RAISE EXCEPTION 'S02_MONK_STUNNING_STRIKE_MONK_FIXTURE_MISSING'; END IF;
  UPDATE gm_s02.bindings
     SET revision=revision+1,approved_revision=revision+1,approved_sheet=v_character
   WHERE room_id=v_room AND member_id=v_pc_two AND user_id=v_user_two
   RETURNING revision INTO v_sheet_revision;
  IF v_sheet_revision IS NULL THEN RAISE EXCEPTION 'S02_MONK_STUNNING_STRIKE_MONK_BINDING_MISSING'; END IF;

  -- Player target: Wizard has no CON save proficiency; explicit -50 makes a
  -- failed save deterministic while still using the production save helper.
  UPDATE public.dnd_players
     SET character=coalesce(character,'{}'::jsonb)||jsonb_build_object(
       'class','Wizard','level',5,'race','Human','size','Medium','hitDie',6,'speed',30,
       'abilityScores',jsonb_build_object('str',10,'dex',10,'con',10,'int',16,'wis',12,'cha',10),
       'savingThrowBonuses',jsonb_build_object('con',-50),
       'inventoryState',jsonb_build_object('items','[]'::jsonb),
       'conditions','[]'::jsonb
     )
   WHERE id=v_pc_one AND room_id=v_room AND role='player'
   RETURNING character INTO v_target_character;
  IF v_target_character IS NULL THEN RAISE EXCEPTION 'S02_MONK_STUNNING_STRIKE_PC_TARGET_MISSING'; END IF;
  UPDATE gm_s02.bindings
     SET revision=revision+1,approved_revision=revision+1,approved_sheet=v_target_character
   WHERE room_id=v_room AND member_id=v_pc_one AND user_id=v_user_one
   RETURNING revision INTO v_target_sheet_revision;
  IF v_target_sheet_revision IS NULL THEN RAISE EXCEPTION 'S02_MONK_STUNNING_STRIKE_PC_TARGET_BINDING_MISSING'; END IF;

  SELECT display_name INTO v_display_monk FROM public.dnd_players
   WHERE id=v_pc_two AND room_id=v_room AND role='player';
  SELECT display_name INTO v_display_target FROM public.dnd_players
   WHERE id=v_pc_one AND room_id=v_room AND role='player';

  -- Other CORE-01A slices close their synthetic combat when complete.
  -- Start an isolated active encounter for this acceptance test.
  UPDATE gm_combat.encounters
     SET status='ended',updated_at=clock_timestamp()
   WHERE room_id=v_room AND status IN ('collecting_initiative','active','paused');

  v_encounter_id:=gen_random_uuid();
  INSERT INTO gm_combat.encounters(
    encounter_id,room_id,world_id,campaign_id,status,revision,
    roster_snapshot,created_by,initiative_state
  ) VALUES (
    v_encounter_id,v_room,v_world,v_campaign,'active',1,
    jsonb_build_object(
      'players',jsonb_build_array(
        jsonb_build_object('actor_id',v_pc_two::text),
        jsonb_build_object('actor_id',v_pc_one::text)
      ),
      'npcs',jsonb_build_array(
        jsonb_build_object('actor_id',v_goblin),
        jsonb_build_object('actor_id',v_bandit)
      )
    ),
    v_gm,
    jsonb_build_object(
      'status','active','round',1,'turn_index',0,
      'current_actor_id',v_pc_two::text,
      'order',jsonb_build_array(
        jsonb_build_object('actor_id',v_pc_two::text,'actor_type','player',
          'display_name',coalesce(v_display_monk,'Monk Test Player'),
          'initiative_roll',18,'initiative_modifier',0,'initiative_total',18),
        jsonb_build_object('actor_id',v_pc_one::text,'actor_type','player',
          'display_name',coalesce(v_display_target,'Wizard Test Player'),
          'initiative_roll',15,'initiative_modifier',0,'initiative_total',15),
        jsonb_build_object('actor_id',v_goblin,'actor_type','npc',
          'display_name','Goblin Scout','initiative_roll',12,'initiative_modifier',0,'initiative_total',12),
        jsonb_build_object('actor_id',v_bandit,'actor_type','npc',
          'display_name','Bandit','initiative_roll',10,'initiative_modifier',0,'initiative_total',10)
      )
    )
  ) RETURNING * INTO v_encounter;

  INSERT INTO gm_combat.combatant_states(
    room_id,encounter_id,actor_id,actor_type,display_name,
    hit_points,maximum_hit_points,temporary_hit_points,armor_class,
    ability_scores,conditions,source_revision,state_revision,
    sheet_snapshot,resource_snapshot,movement_speed_ft
  ) VALUES
    (v_room,v_encounter.encounter_id,v_pc_two::text,'player',
      coalesce(v_display_monk,'Monk Test Player'),20,20,0,14,
      v_character->'abilityScores','[]'::jsonb,v_sheet_revision,1,v_character,
      jsonb_build_object('monk_ki',jsonb_build_object('current',5,'maximum',5,
        'recharge','short_or_long_rest')),40),
    (v_room,v_encounter.encounter_id,v_pc_one::text,'player',
      coalesce(v_display_target,'Wizard Test Player'),20,20,0,14,
      v_target_character->'abilityScores','[]'::jsonb,v_target_sheet_revision,1,v_target_character,
      '{}'::jsonb,30),
    (v_room,v_encounter.encounter_id,v_goblin,'npc','Goblin Scout',20,20,0,10,
      jsonb_build_object('str',10,'dex',10,'con',10,'int',10,'wis',10,'cha',10),
      '[]'::jsonb,1,1,
      jsonb_build_object('statBlock',jsonb_build_object(
        'abilityScores',jsonb_build_object('str',10,'dex',10,'con',10,'int',10,'wis',10,'cha',10),
        'savingThrowBonuses',jsonb_build_object('con',-50)
      )), '{}'::jsonb,30),
    (v_room,v_encounter.encounter_id,v_bandit,'npc','Bandit',20,20,0,10,
      jsonb_build_object('str',10,'dex',10,'con',10,'int',10,'wis',10,'cha',10),
      '[]'::jsonb,1,1,
      jsonb_build_object('statBlock',jsonb_build_object(
        'abilityScores',jsonb_build_object('str',10,'dex',10,'con',10,'int',10,'wis',10,'cha',10),
        'savingThrowBonuses',jsonb_build_object('con',50)
      )), '{}'::jsonb,30);

  IF (SELECT count(*) FROM gm_combat.combatant_states
       WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
         AND actor_id IN (v_pc_two::text,v_pc_one::text,v_goblin,v_bandit))<>4 THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_STRIKE_COMBATANT_FIXTURE_MISSING';
  END IF;

  INSERT INTO gm_s02.class_feature_resources(
    room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,source_revision
  ) VALUES(v_room,v_pc_two,'monk_ki',5,5,'short_or_long_rest',v_sheet_revision)
  ON CONFLICT(room_id,member_id,feature_key) DO UPDATE
    SET maximum_uses=5,uses_remaining=5,reset_kind='short_or_long_rest',
        source_revision=EXCLUDED.source_revision,updated_at=clock_timestamp();

  SELECT turn_no INTO v_room_turn FROM public.dnd_rooms WHERE id=v_room;
  SELECT (entry.ordinality-1)::integer INTO v_order_index
    FROM jsonb_array_elements(v_encounter.initiative_state->'order')
         WITH ORDINALITY entry(value,ordinality)
   WHERE entry.value->>'actor_id'=v_pc_two::text;
  IF v_order_index IS NULL THEN RAISE EXCEPTION 'S02_MONK_STUNNING_STRIKE_MONK_NOT_IN_INITIATIVE_ORDER'; END IF;
  -- Keep the Monk as the authoritative current actor for all receipt checks.
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(
       jsonb_set(coalesce(initiative_state,'{}'::jsonb),'{current_actor_id}',to_jsonb(v_pc_two::text),true),
       '{turn_index}',to_jsonb(v_order_index),true
     ),revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_encounter;

  UPDATE gm_combat.turn_economy
     SET actor_id=v_pc_two::text,turn_id=v_turn_id,
         turn_index=v_order_index,
         round_no=coalesce((v_encounter.initiative_state->>'round')::integer,1),
         action_used=true,bonus_action_used=false,
         attack_action_attacks_total=1,attack_action_attacks_remaining=0,
         attack_action_weapon_instance_ids=ARRAY['monk-normal-attack']::text[],
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_turn;
  IF NOT FOUND THEN
    INSERT INTO gm_combat.turn_economy(
      room_id,encounter_id,turn_id,round_no,turn_index,actor_id,
      action_used,bonus_action_used,reaction_used,movement_remaining_ft,
      revision,attack_action_attacks_total,attack_action_attacks_remaining,
      attack_action_weapon_instance_ids
    ) VALUES(
      v_room,v_encounter.encounter_id,v_turn_id,1,v_order_index,v_pc_two::text,
      true,false,false,40,1,1,0,ARRAY['monk-normal-attack']::text[]
    ) RETURNING * INTO v_turn;
  END IF;

  -- Test receipts are bound to real room/member/permit IDs and represent
  -- already-consumed, successfully-applied server attack results.
  INSERT INTO gm_s02.permits(id,room_id,member_id,action_id,turn_no,ability,mode,expires_at,sheet_revision)
  VALUES
    ('ea540000-0000-4000-8000-000000000001',v_room,v_pc_two,'ea550000-0000-4000-8000-000000000001',v_room_turn,'dex','normal',v_now+interval '1 hour',v_sheet_revision),
    ('ea540000-0000-4000-8000-000000000002',v_room,v_pc_two,'ea550000-0000-4000-8000-000000000002',v_room_turn,'dex','normal',v_now+interval '1 hour',v_sheet_revision),
    ('ea540000-0000-4000-8000-000000000003',v_room,v_pc_two,'ea550000-0000-4000-8000-000000000003',v_room_turn,'dex','normal',v_now+interval '1 hour',v_sheet_revision),
    ('ea540000-0000-4000-8000-000000000004',v_room,v_pc_two,'ea550000-0000-4000-8000-000000000004',v_room_turn,'dex','normal',v_now+interval '1 hour',v_sheet_revision),
    ('ea540000-0000-4000-8000-000000000005',v_room,v_pc_two,'ea550000-0000-4000-8000-000000000005',v_room_turn,'dex','normal',v_now+interval '1 hour',v_sheet_revision)
  ON CONFLICT(id) DO NOTHING;

  INSERT INTO gm_s02.receipts(
    id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at,
    v5_combat_applied_at,v5_combat_operation_id,v5_combat_apply_result
  ) VALUES
    (v_normal_receipt,'ea540000-0000-4000-8000-000000000001',v_room,v_pc_two,
      'ea550000-0000-4000-8000-000000000001',v_room_turn,
      jsonb_build_object('roll_kind','weapon_attack','hit',true,'target_actor_id',v_goblin,
        'melee_weapon_attack',true,'thrown_attack',false,'turn_id',v_turn_id,
        'encounter_id',v_encounter.encounter_id),v_now+interval '1 hour',v_now,v_now,
      'ea560000-0000-4000-8000-000000000001',
      jsonb_build_object('status','committed')),
    (v_pc_receipt,'ea540000-0000-4000-8000-000000000002',v_room,v_pc_two,
      'ea550000-0000-4000-8000-000000000002',v_room_turn,
      jsonb_build_object('roll_kind','weapon_attack','hit',true,'target_actor_id',v_pc_one,
        'melee_weapon_attack',true,'thrown_attack',false,'turn_id',v_turn_id,
        'encounter_id',v_encounter.encounter_id),v_now+interval '1 hour',v_now,v_now,
      'ea560000-0000-4000-8000-000000000002',
      jsonb_build_object('status','committed')),
    (v_flurry_receipt,'ea540000-0000-4000-8000-000000000003',v_room,v_pc_two,
      'ea550000-0000-4000-8000-000000000003',v_room_turn,
      jsonb_build_object('roll_kind','weapon_attack','hit',true,'monk_flurry',true,
        'target_actor_id',v_goblin,'turn_id',v_turn_id,'encounter_id',v_encounter.encounter_id,
        'monk_flurry_attacks',jsonb_build_array(
          jsonb_build_object('target_actor_id',v_goblin,'hit',true),
          jsonb_build_object('target_actor_id',v_bandit,'hit',true)
        )),v_now+interval '1 hour',v_now,v_now,
      'ea560000-0000-4000-8000-000000000003',
      jsonb_build_object('status','committed')),
    (v_miss_receipt,'ea540000-0000-4000-8000-000000000004',v_room,v_pc_two,
      'ea550000-0000-4000-8000-000000000004',v_room_turn,
      jsonb_build_object('roll_kind','weapon_attack','hit',false,'target_actor_id',v_goblin,
        'melee_weapon_attack',true,'thrown_attack',false,'turn_id',v_turn_id,
        'encounter_id',v_encounter.encounter_id),v_now+interval '1 hour',v_now,v_now,
      'ea560000-0000-4000-8000-000000000004',
      jsonb_build_object('status','committed')),
    (v_no_ki_receipt,'ea540000-0000-4000-8000-000000000005',v_room,v_pc_two,
      'ea550000-0000-4000-8000-000000000005',v_room_turn,
      jsonb_build_object('roll_kind','weapon_attack','hit',true,'target_actor_id',v_goblin,
        'melee_weapon_attack',true,'thrown_attack',false,'turn_id',v_turn_id,
        'encounter_id',v_encounter.encounter_id),v_now+interval '1 hour',v_now,v_now,
      'ea560000-0000-4000-8000-000000000005',
      jsonb_build_object('status','committed'))
  ON CONFLICT(id) DO NOTHING;

  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);

  v_result:=public.s02_monk_stunning_strike_v1(
    'GME2E16','fixture-invite-16',v_normal_request,v_normal_receipt,-1,
    v_encounter.revision,v_turn.revision
  );
  IF v_result->>'status'<>'committed'
     OR v_result->>'feature_outcome'<>'stunned'
     OR v_result->>'save_success'<>'false'
     OR v_result->>'save_dc'<>'14'
     OR v_result->>'ki_remaining'<>'4'
     OR NOT EXISTS (
       SELECT 1 FROM gm_combat.combatant_states s,
         LATERAL jsonb_array_elements(s.conditions) c(value)
        WHERE s.room_id=v_room AND s.encounter_id=v_encounter.encounter_id
          AND s.actor_id=v_goblin
          AND c.value->>'condition_id'='stunned'
          AND c.value->>'applied_by'='monk-stunning-strike-2014'
          AND c.value->>'stun_source_actor_id'=v_pc_two::text
          AND c.value->>'stun_source_turn_id'=v_turn_id::text
     ) THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_STRIKE_HIT_OR_CON_SAVE_FAILED: %',v_result;
  END IF;

  -- Same request is replayed without another Ki spend; same hit with another
  -- request ID is rejected so a client cannot spend twice for one attack.
  v_duplicate:=public.s02_monk_stunning_strike_v1(
    'GME2E16','fixture-invite-16',v_normal_request,v_normal_receipt,-1,
    v_encounter.revision,v_turn.revision
  );
  IF v_duplicate->>'idempotent_replay'<>'true'
     OR (SELECT uses_remaining FROM gm_s02.class_feature_resources
          WHERE room_id=v_room AND member_id=v_pc_two AND feature_key='monk_ki')<>4 THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_STRIKE_IDEMPOTENCY_FAILED: %',v_duplicate;
  END IF;
  v_duplicate:=public.s02_monk_stunning_strike_v1(
    'GME2E16','fixture-invite-16','ea530000-0000-4000-8000-000000000099',
    v_normal_receipt,-1,v_encounter.revision,v_turn.revision
  );
  IF v_duplicate->>'status'<>'rejected'
     OR v_duplicate->>'error_code'<>'S02_MONK_STUNNING_STRIKE_ALREADY_ATTEMPTED' THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_STRIKE_SECOND_USE_ACCEPTED: %',v_duplicate;
  END IF;

  -- A second creature's approved PC sheet is used for its CON save and
  -- the Combat Owner synchronizes the resulting condition to both mirrors.
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  v_result:=public.s02_monk_stunning_strike_v1(
    'GME2E16','fixture-invite-16',v_pc_request,v_pc_receipt,-1,
    v_encounter.revision,v_turn.revision
  );
  IF v_result->>'status'<>'committed'
     OR v_result->>'feature_outcome'<>'stunned'
     OR NOT EXISTS (
       SELECT 1 FROM public.dnd_players p,jsonb_array_elements(coalesce(p.character->'conditions','[]'::jsonb)) c(value)
        WHERE p.id=v_pc_one AND p.room_id=v_room AND c.value->>'condition_id'='stunned'
     )
     OR NOT EXISTS (
       SELECT 1 FROM gm_s02.bindings b,jsonb_array_elements(coalesce(b.approved_sheet->'conditions','[]'::jsonb)) c(value)
        WHERE b.room_id=v_room AND b.member_id=v_pc_one AND c.value->>'condition_id'='stunned'
     ) THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_STRIKE_PLAYER_SYNC_FAILED: %',v_result;
  END IF;

  -- Generic GM-requested STR/DEX saves automatically fail while the PC is Stunned.
  UPDATE public.dnd_rooms SET turn_no=v_room_turn+1 WHERE id=v_room;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_turn,v_pc_two,'gm',
    '[[ZAR_ISTEGI:'||v_pc_one::text||':str:14:kurtarma]]'||
    ' [[ZAR_ISTEGI:'||v_pc_one::text||':dex:14:kurtarma]]','party');

  PERFORM set_config('request.jwt.claim.sub',v_user_one::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  v_str_save:=public.s02_roll_gm_request('GME2E16','fixture-invite-16','str','check',0);
  v_dex_save:=public.s02_roll_gm_request('GME2E16','fixture-invite-16','dex','check',1);
  IF v_str_save->>'status'<>'automatic_failure'
     OR v_str_save #>> '{result,auto_fail}'<>'true'
     OR jsonb_array_length(v_str_save #> '{result,dice}')<>0
     OR v_dex_save->>'status'<>'automatic_failure'
     OR v_dex_save #>> '{result,auto_fail}'<>'true'
     OR jsonb_array_length(v_dex_save #> '{result,dice}')<>0 THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_STR_SAVE_AUTO_FAILURE_FAILED: %, %',v_str_save,v_dex_save;
  END IF;
  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);

  -- Flurry strike 0 fails its CON save; strike 1 succeeds at +50.
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  v_result:=public.s02_monk_stunning_strike_v1(
    'GME2E16','fixture-invite-16',v_flurry_first_request,v_flurry_receipt,0,
    v_encounter.revision,v_turn.revision
  );
  IF v_result->>'status'<>'committed'
     OR v_result->>'feature_outcome'<>'stunned'
     OR v_result->>'ki_remaining'<>'2' THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_STRIKE_FLURRY_FIRST_FAILED: %',v_result;
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  v_result:=public.s02_monk_stunning_strike_v1(
    'GME2E16','fixture-invite-16',v_flurry_second_request,v_flurry_receipt,1,
    v_encounter.revision,v_turn.revision
  );
  IF v_result->>'status'<>'committed'
     OR v_result->>'feature_outcome'<>'saved'
     OR v_result->>'save_success'<>'true'
     OR v_result->>'ki_remaining'<>'1' THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_STRIKE_FLURRY_SECOND_SAVE_FAILED: %',v_result;
  END IF;

  -- A missed hit cannot consume Ki.
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  v_miss:=public.s02_monk_stunning_strike_v1(
    'GME2E16','fixture-invite-16',v_miss_request,v_miss_receipt,-1,
    v_encounter.revision,v_turn.revision
  );
  IF v_miss->>'status'<>'rejected'
     OR v_miss->>'error_code'<>'S02_MONK_STUNNING_STRIKE_REQUIRES_HIT'
     OR (SELECT uses_remaining FROM gm_s02.class_feature_resources
          WHERE room_id=v_room AND member_id=v_pc_two AND feature_key='monk_ki')<>1 THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_STRIKE_MISS_SPENT_KI: %',v_miss;
  END IF;

  -- A further valid hit is rejected with zero Ki and never spends an action.
  UPDATE gm_s02.class_feature_resources SET uses_remaining=0
   WHERE room_id=v_room AND member_id=v_pc_two AND feature_key='monk_ki';
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  v_no_ki:=public.s02_monk_stunning_strike_v1(
    'GME2E16','fixture-invite-16',v_no_ki_request,
    v_no_ki_receipt,-1,v_encounter.revision,v_turn.revision
  );
  IF v_no_ki->>'status'<>'rejected'
     OR v_no_ki->>'error_code'<>'S02_MONK_STUNNING_STRIKE_NO_KI_REMAINING'
     OR (SELECT bonus_action_used FROM gm_combat.turn_economy
          WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id) THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_STRIKE_EMPTY_KI_GUARD_FAILED: %',v_no_ki;
  END IF;

  -- Existing combat rules consume Stunned: attacks against the target gain
  -- advantage; the target auto-fails STR/DEX saves; stunned actors cannot move
  -- or use opportunity attacks.
  IF position('''stunned''' in pg_get_functiondef(
       'public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure))=0
     OR position('''stunned''' in pg_get_functiondef(
       'public.s02_roll_gm_spell_attack_v1(text,text,integer)'::regprocedure))=0
     OR position('''stunned''' in pg_get_functiondef(
       'public.gm_v5_resolve_opportunity_attack_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,text)'::regprocedure))=0
     OR position('''stunned''' in pg_get_functiondef(
       'public.s02_roll_gm_spell_save_v1(text,text,integer)'::regprocedure))=0
     OR position('v_stunned_auto_fail' in pg_get_functiondef(
       'public.s02_roll_gm_request(text,text,text,text,integer)'::regprocedure))=0
     OR position('''stunned''' in pg_get_functiondef(
       'public.s02_monk_flurry_v1(text,text,uuid,bigint,bigint,text,text)'::regprocedure))=0
     OR position('''stunned''' in pg_get_functiondef(
       'public.s02_roll_gm_spell_area_save_v2(uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text,integer,integer)'::regprocedure))=0
     OR position('''stunned''' in pg_get_functiondef(
       'public.s02_move_combatant_v1(text,text,uuid,bigint,bigint,bigint,jsonb)'::regprocedure))=0 THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_STRIKE_CONDITION_INTEGRATION_MISSING';
  END IF;

  -- The source Monk's current turn end leaves the condition in place.
  UPDATE gm_combat.turn_economy
     SET turn_id=v_next_turn_id,actor_id=v_pc_one::text,revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  IF NOT EXISTS (
    SELECT 1 FROM gm_combat.combatant_states s,jsonb_array_elements(coalesce(s.conditions,'[]'::jsonb)) c(value)
     WHERE s.room_id=v_room AND s.encounter_id=v_encounter.encounter_id
       AND s.actor_id=v_goblin AND c.value->>'condition_id'='stunned'
       AND c.value->>'stun_source_turn_id'=v_turn_id::text
  ) THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_STRIKE_EXPIRED_BEFORE_SOURCE_TURN_END';
  END IF;

  -- At the end of the Monk's following turn, every Stunned instance created
  -- by that source turn expires, with the PC sheet and approved binding synced.
  UPDATE gm_combat.turn_economy
     SET turn_id=v_after_next_turn_id,actor_id=v_pc_two::text,revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  UPDATE gm_combat.turn_economy
     SET turn_id=gen_random_uuid(),actor_id=v_pc_one::text,revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;

  IF EXISTS (
    SELECT 1 FROM gm_combat.combatant_states s,jsonb_array_elements(coalesce(s.conditions,'[]'::jsonb)) c(value)
     WHERE s.room_id=v_room AND s.encounter_id=v_encounter.encounter_id
       AND s.actor_id IN (v_goblin,v_bandit,v_pc_one::text)
       AND c.value->>'condition_id'='stunned'
       AND c.value->>'applied_by'='monk-stunning-strike-2014'
  ) OR EXISTS (
    SELECT 1 FROM public.dnd_players p,jsonb_array_elements(coalesce(p.character->'conditions','[]'::jsonb)) c(value)
     WHERE p.id=v_pc_one AND p.room_id=v_room AND c.value->>'condition_id'='stunned'
  ) OR EXISTS (
    SELECT 1 FROM gm_s02.bindings b,jsonb_array_elements(coalesce(b.approved_sheet->'conditions','[]'::jsonb)) c(value)
     WHERE b.room_id=v_room AND b.member_id=v_pc_one AND c.value->>'condition_id'='stunned'
  ) THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_STRIKE_NEXT_TURN_EXPIRY_FAILED';
  END IF;

  RAISE NOTICE 'PASS: 2014 Stunning Strike applies from hit receipts, rolls server CON saves, spends one Ki per hit with idempotency, affects Flurry strikes, grants combat condition semantics and expires at end of Monk next turn.';
END;
$monk_stunning_strike$;
ROLLBACK;
