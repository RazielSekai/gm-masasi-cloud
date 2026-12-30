-- S-02 GM-marked weapon attack roll + damage dice acceptance.
-- Requires active mixed V4/S-02/V5 encounter and 20261226210000 migration.
DO $weapon_attack$
DECLARE
  v_room uuid := '16000000-0000-4000-8000-000000000001';
  v_pc_one uuid := '16400000-0000-4000-8000-000000000001';
  v_pc_two uuid := '16400000-0000-4000-8000-000000000002';
  v_goblin text := 'npc:goblin-scout';
  v_marker text;
  v_gm_message_id bigint;
  v_result jsonb;
  v_duplicate jsonb;
  v_apply_result jsonb;
  v_apply_duplicate jsonb;
  v_apply_conflict jsonb;
  v_target_hp_after integer;
  v_expected_hp integer;
  v_turn_result jsonb;
  v_turn_duplicate jsonb;
  v_next_actor text;
  v_turn_index integer;
  v_turn_revision bigint;
  v_caught boolean;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_room_row public.dnd_rooms%ROWTYPE;
  v_hit boolean := false;
  v_attempt integer;
  v_random_slot integer;
  v_expected_natural integer;
  v_target_hp_before integer;
  v_approved_sheet jsonb;
  v_pc_two_sheet jsonb;
  v_pc_two_inventory jsonb;
  v_pc_two_weapon_snapshot jsonb;
  v_ammo_stack jsonb;
  v_ammo_count integer;
  v_hand_state jsonb;
  v_test_weapon jsonb;
  v_test_inventory jsonb;
  v_test_offhand jsonb;
  v_test_sheet jsonb;
  v_pc_two_weapon_inventory jsonb;
BEGIN
  IF to_regprocedure('public.s02_roll_gm_weapon_attack_v1(text,text,integer)') IS NULL
     OR NOT has_function_privilege('authenticated',
       'public.s02_roll_gm_weapon_attack_v1(text,text,integer)','EXECUTE')
     OR has_function_privilege('anon',
       'public.s02_roll_gm_weapon_attack_v1(text,text,integer)','EXECUTE')
     OR to_regprocedure('public.s02_roll_gm_weapon_attack_v2(text,text,integer,boolean)') IS NULL
     OR NOT has_function_privilege('authenticated',
       'public.s02_roll_gm_weapon_attack_v2(text,text,integer,boolean)','EXECUTE')
     OR has_function_privilege('anon',
       'public.s02_roll_gm_weapon_attack_v2(text,text,integer,boolean)','EXECUTE') THEN
    RAISE EXCEPTION 'S02_WEAPON_ATTACK_RPC_PRIVILEGE_BOUNDARY_INVALID';
  END IF;

  -- The rule helper recognizes canonical 2014 Small lineages and Heavy property,
  -- while unknown custom sizes are not guessed from arbitrary race names.
  IF gm_s02.character_size_category(jsonb_build_object('race','Halfling'))<>'small'
     OR gm_s02.character_size_category(jsonb_build_object('race','Gnome'))<>'small'
     OR gm_s02.character_size_category(jsonb_build_object('race','Human'))<>'unknown' THEN
    RAISE EXCEPTION 'S02_HEAVY_WEAPON_SIZE_CATEGORY_RESOLUTION_INVALID';
  END IF;
  IF NOT gm_s02.heavy_weapon_size_disadvantage(
       jsonb_build_object('race','Halfling'),
       jsonb_build_object('snapshot',jsonb_build_object('properties',jsonb_build_array('H','2H')))
     )
     OR gm_s02.heavy_weapon_size_disadvantage(
       jsonb_build_object('race','Human'),
       jsonb_build_object('snapshot',jsonb_build_object('properties',jsonb_build_array('H','2H')))
     )
     OR gm_s02.heavy_weapon_size_disadvantage(
       jsonb_build_object('race','Halfling'),
       jsonb_build_object('snapshot',jsonb_build_object('properties',jsonb_build_array('V')))
     ) THEN
    RAISE EXCEPTION 'S02_HEAVY_WEAPON_SIZE_RULE_HELPER_INVALID';
  END IF;
  IF gm_s02.resolve_attack_roll_mode('advantage',true)<>'normal'
     OR gm_s02.resolve_attack_roll_mode('normal',true)<>'disadvantage'
     OR gm_s02.resolve_attack_roll_mode('disadvantage',true)<>'disadvantage'
     OR gm_s02.resolve_attack_roll_mode('advantage',false)<>'advantage' THEN
    RAISE EXCEPTION 'S02_ATTACK_ADVANTAGE_DISADVANTAGE_COMPOSITION_INVALID';
  END IF;

  -- The normal two-weapon rule requires two different one-handed melee Light weapons.
  v_test_weapon:=jsonb_build_object(
    'instanceId','test-short-sword','quantity',1,'equippedSlot','mainHand','twoHanded',false,
    'snapshot',jsonb_build_object('category','weapon','weaponKindCode','M',
      'properties',jsonb_build_array('F','L'))
  );
  v_test_offhand:=jsonb_build_object(
    'instanceId','test-dagger','quantity',1,'equippedSlot','offHand','twoHanded',false,
    'snapshot',jsonb_build_object('category','weapon','weaponKindCode','M',
      'properties',jsonb_build_array('F','L','T'))
  );
  v_test_inventory:=jsonb_build_object('items',jsonb_build_array(v_test_weapon,v_test_offhand));
  v_test_sheet:=jsonb_build_object('inventoryState',v_test_inventory,'featChoices','[]'::jsonb);
  IF NOT gm_s02.two_weapon_attack_eligible(v_test_sheet,'test-short-sword') THEN
    RAISE EXCEPTION 'S02_TWO_LIGHT_WEAPONS_NOT_ELIGIBLE';
  END IF;

  -- Dual Wielder permits two one-handed melee weapons even when neither is Light.
  v_test_weapon:=jsonb_set(v_test_weapon,'{snapshot,properties}','[]'::jsonb,true);
  v_test_offhand:=jsonb_set(v_test_offhand,'{snapshot,properties}','[]'::jsonb,true);
  v_test_inventory:=jsonb_build_object('items',jsonb_build_array(v_test_weapon,v_test_offhand));
  v_test_sheet:=jsonb_build_object(
    'inventoryState',v_test_inventory,
    'featChoices',jsonb_build_array(jsonb_build_object(
      'featId','feat_phb_2014_dual_wielder','featName','Çift Kuşanan'
    ))
  );
  IF NOT gm_s02.character_has_dual_wielder_feat(v_test_sheet)
     OR NOT gm_s02.two_weapon_attack_eligible(v_test_sheet,'test-short-sword') THEN
    RAISE EXCEPTION 'S02_DUAL_WIELDER_LIGHT_WEAPON_EXCEPTION_NOT_APPLIED';
  END IF;
  v_test_sheet:=jsonb_set(v_test_sheet,'{featChoices}','[]'::jsonb,true);
  IF gm_s02.two_weapon_attack_eligible(v_test_sheet,'test-short-sword') THEN
    RAISE EXCEPTION 'S02_NONLIGHT_TWO_WEAPONS_ACCEPTED_WITHOUT_DUAL_WIELDER';
  END IF;
  IF NOT gm_s02.character_has_two_weapon_fighting_style(
    jsonb_build_object('fightingStyle','Two-Weapon Fighting')
  ) OR gm_s02.character_has_two_weapon_fighting_style('{}'::jsonb) THEN
    RAISE EXCEPTION 'S02_TWO_WEAPON_FIGHTING_STYLE_RESOLUTION_INVALID';
  END IF;

  -- Versatile grip is selected explicitly; fixed Two-Handed weapons always need both hands.
  v_test_weapon:=jsonb_build_object(
    'instanceId','weapon-versatile-test','twoHanded',true,
    'snapshot',jsonb_build_object(
      'category','weapon','properties',jsonb_build_array('V'),
      'damage','1d6','versatileDamage','1d8'
    )
  );
  v_test_inventory:=jsonb_build_object('items',jsonb_build_array(v_test_weapon));
  v_hand_state:=gm_s02.resolve_weapon_hand_usage(v_test_inventory,v_test_weapon);
  IF v_hand_state->>'uses_two_hands'<>'true'
     OR v_hand_state->>'versatile_grip'<>'true' THEN
    RAISE EXCEPTION 'S02_VERSATILE_TWO_HAND_GRIP_NOT_RESOLVED: %',v_hand_state;
  END IF;
  v_test_weapon:=jsonb_set(v_test_weapon,'{twoHanded}','false'::jsonb,true);
  v_test_inventory:=jsonb_build_object('items',jsonb_build_array(v_test_weapon));
  v_hand_state:=gm_s02.resolve_weapon_hand_usage(v_test_inventory,v_test_weapon);
  IF v_hand_state->>'uses_two_hands'<>'false'
     OR v_hand_state->>'versatile_grip'<>'false' THEN
    RAISE EXCEPTION 'S02_VERSATILE_ONE_HAND_GRIP_NOT_RESOLVED: %',v_hand_state;
  END IF;

  v_test_weapon:=jsonb_build_object(
    'instanceId','weapon-nonversatile-test','twoHanded',true,
    'snapshot',jsonb_build_object('category','weapon','properties',jsonb_build_array('L'))
  );
  v_test_inventory:=jsonb_build_object('items',jsonb_build_array(v_test_weapon));
  v_caught:=false;
  BEGIN
    PERFORM gm_s02.resolve_weapon_hand_usage(v_test_inventory,v_test_weapon);
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_ATTACK_VERSATILE_GRIP_NOT_SUPPORTED';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_NONVERSATILE_WEAPON_ACCEPTED_INVALID_TWO_HAND_GRIP'; END IF;

  v_test_weapon:=jsonb_build_object(
    'instanceId','weapon-two-handed-test','twoHanded',true,
    'snapshot',jsonb_build_object('category','weapon','properties',jsonb_build_array('2H'))
  );
  v_test_offhand:=jsonb_build_object(
    'instanceId','weapon-offhand-test','quantity',1,'equippedSlot','offHand',
    'snapshot',jsonb_build_object('category','weapon','properties',jsonb_build_array('L'))
  );
  v_test_inventory:=jsonb_build_object('items',jsonb_build_array(v_test_weapon,v_test_offhand));
  v_caught:=false;
  BEGIN
    PERFORM gm_s02.resolve_weapon_hand_usage(v_test_inventory,v_test_weapon);
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_ATTACK_TWO_HANDS_OCCUPIED';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_TWO_HANDED_WEAPON_ACCEPTED_OCCUPIED_OFFHAND'; END IF;

  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  SELECT * INTO v_encounter FROM gm_combat.encounters WHERE room_id=v_room AND status='active';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_WEAPON_ATTACK_ACTIVE_ENCOUNTER_FIXTURE_MISSING'; END IF;

  -- The approved sheet was created before the encounter in npc-initiative-receipts.sql.
  -- It is a Small Halfling wearing nonproficient light armor and wielding a Heavy
  -- Greatsword. Do not mutate it here: Combat Owner sees the exact seeded revision.
  SELECT approved_sheet INTO v_approved_sheet
    FROM gm_s02.bindings
   WHERE room_id=v_room AND member_id=v_pc_one;
  IF v_approved_sheet IS NULL
     OR v_approved_sheet->>'class'<>'Wizard'
     OR NOT (v_approved_sheet->'weaponProficiencies' @> '["Greatsword"]'::jsonb)
     OR NOT EXISTS (
       SELECT 1
         FROM jsonb_array_elements(coalesce(v_approved_sheet #> '{inventoryState,items}','[]'::jsonb)) item(value)
        WHERE item.value->>'equippedSlot'='armor'
          AND item.value->>'name'='Dolgu Zırh'
          AND item.value #>> '{snapshot,armorType}'='Hafif'
     ) THEN
    RAISE EXCEPTION 'V5_ARMOR_ATTACK_APPROVED_SHEET_FIXTURE_INVALID: %',v_approved_sheet;
  END IF;

  -- Make PC 1 the fixture's current actor. The encounter revision is advanced,
  -- so every later attack receipt binds to this exact combat revision.
  UPDATE gm_combat.combatant_states SET armor_class=1
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_goblin;
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(initiative_state,'{current_actor_id}',to_jsonb(v_pc_one::text)),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  SELECT * INTO v_encounter FROM gm_combat.encounters WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;

  v_marker:=format('[[SALDIRI_ISTEGI:%s:%s:%s:advantage]]',
    v_pc_one::text,v_goblin,'weapon-greatsword-001');
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm',
    'Büyük Kılıç ile gobline saldır. '||v_marker,'party')
  RETURNING id INTO v_gm_message_id;

  -- A different room member cannot consume another player's attack marker.
  PERFORM set_config('request.jwt.claim.sub','71000000-0000-4000-8000-000000000002',true);
  v_caught:=false;
  BEGIN
    PERFORM public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_NO_VALID_GM_WEAPON_ATTACK_MARKER';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_OTHER_PLAYERS_ATTACK_MARKER_CONSUMED'; END IF;

  -- Only the initiative's current player may attack.
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(initiative_state,'{current_actor_id}',to_jsonb(v_goblin)),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  PERFORM set_config('request.jwt.claim.sub','71000000-0000-4000-8000-000000000001',true);
  v_caught:=false;
  BEGIN
    PERFORM public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_ATTACK_NOT_PLAYERS_TURN';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_ATTACK_OUT_OF_TURN_WAS_ACCEPTED'; END IF;

  SELECT (entry.ordinality-1)::integer INTO v_turn_index
    FROM gm_combat.encounters e,
         jsonb_array_elements(e.initiative_state->'order') WITH ORDINALITY entry(value,ordinality)
   WHERE e.room_id=v_room AND e.encounter_id=v_encounter.encounter_id
     AND entry.value->>'actor_id'=v_pc_one::text;
  IF v_turn_index IS NULL THEN RAISE EXCEPTION 'V5_TURN_TEST_PLAYER_NOT_IN_ORDER'; END IF;
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(
       jsonb_set(initiative_state,'{current_actor_id}',to_jsonb(v_pc_one::text)),
       '{turn_index}',to_jsonb(v_turn_index),true
     ),revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  UPDATE gm_combat.turn_economy
     SET actor_id=v_pc_one::text,turn_index=v_turn_index,
         round_no=coalesce((SELECT (initiative_state->>'round')::integer
           FROM gm_combat.encounters WHERE encounter_id=v_encounter.encounter_id),1),
         action_used=false,bonus_action_used=false,reaction_used=false,revision=revision+1
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;

  -- The authoritative attack RPC must reject a fixed Two-Handed weapon when the
  -- approved sheet also has an occupied off hand. Restore the exact sheet after
  -- this rejected request; it must not create a roll request or spend the action.
  v_test_offhand:=jsonb_build_object(
    'instanceId','temporary-offhand-grip-test','catalogId','phb:dagger',
    'name','Hançer','quantity',1,'equippedSlot','offHand','twoHanded',false,
    'snapshot',jsonb_build_object(
      'id','phb:dagger','name','Hançer','category','weapon',
      'weaponKindCode','M','damage','1d4','damageType','P',
      'properties',jsonb_build_array('F','L')
    )
  );
  v_pc_two_inventory:=jsonb_set(
    v_approved_sheet #> '{inventoryState}',
    '{items}',
    (v_approved_sheet #> '{inventoryState,items}')||jsonb_build_array(v_test_offhand),
    true
  );
  v_pc_two_sheet:=jsonb_set(v_approved_sheet,'{inventoryState}',v_pc_two_inventory,true);
  UPDATE gm_s02.bindings SET approved_sheet=v_pc_two_sheet
   WHERE room_id=v_room AND member_id=v_pc_one;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_WEAPON_HAND_USAGE_TEMP_SHEET_WRITE_FAILED'; END IF;

  v_marker:=format('[[SALDIRI_ISTEGI:%s:%s:%s:normal]]',
    v_pc_one::text,v_goblin,'weapon-greatsword-001');
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm',
    'İki elli silahı dolu ikinci elle kullanmayı dene. '||v_marker,'party')
  RETURNING id INTO v_gm_message_id;
  v_caught:=false;
  BEGIN
    PERFORM public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_ATTACK_TWO_HANDS_OCCUPIED';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_ATTACK_RPC_ACCEPTED_TWO_HANDED_WEAPON_WITH_OFFHAND'; END IF;
  IF EXISTS (
    SELECT 1 FROM gm_s02.roll_requests
     WHERE room_id=v_room AND member_id=v_pc_one
       AND gm_message_id=v_gm_message_id AND request_kind='attack'
  ) THEN
    RAISE EXCEPTION 'S02_REJECTED_HAND_USAGE_CREATED_ATTACK_REQUEST';
  END IF;
  UPDATE gm_s02.bindings SET approved_sheet=v_approved_sheet
   WHERE room_id=v_room AND member_id=v_pc_one;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_WEAPON_HAND_USAGE_SHEET_RESTORE_FAILED'; END IF;

  -- Restore the normal test marker after the rejected server-side attempt.
  v_marker:=format('[[SALDIRI_ISTEGI:%s:%s:%s:advantage]]',
    v_pc_one::text,v_goblin,'weapon-greatsword-001');
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm',
    'Büyük Kılıç ile gobline saldır. '||v_marker,'party')
  RETURNING id INTO v_gm_message_id;

  SELECT hit_points INTO v_target_hp_before
    FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_goblin;
  IF v_target_hp_before IS NULL THEN RAISE EXCEPTION 'S02_WEAPON_ATTACK_TARGET_HP_MISSING'; END IF;

  -- Request advantage against low fixture AC. The server derives Heavy-weapon
  -- disadvantage from the Small Halfling sheet, so the two modes cancel to normal.
  -- The S-02 RPC pipeline may consume RNG values before the D20 itself.
  -- Select a seed whose first 64 random values contain no natural 1, so those
  -- internal draws cannot accidentally make this low-AC fixture miss. This
  -- keeps the test to one authoritative attack receipt (no speculative rolls).
  FOR v_attempt IN 1..100 LOOP
    PERFORM setseed((v_attempt::double precision-50.0)/50.0);
    v_expected_natural:=2;
    FOR v_random_slot IN 1..64 LOOP
      v_expected_natural:=1+floor(random()*20)::integer;
      EXIT WHEN v_expected_natural=1;
    END LOOP;
    EXIT WHEN v_expected_natural<>1;
  END LOOP;
  IF v_expected_natural=1 THEN
    RAISE EXCEPTION 'S02_WEAPON_ATTACK_SAFE_RANDOM_SEED_NOT_FOUND';
  END IF;
  PERFORM setseed((v_attempt::double precision-50.0)/50.0);
  v_result:=public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  IF v_result->'result'->>'armor_rule_disadvantage'<>'true'
     OR v_result->'result'->>'heavy_weapon_rule_disadvantage'<>'true'
     OR v_result->'result'->>'creature_size'<>'small'
     OR v_result->'result'->>'mode'<>'normal'
     OR jsonb_array_length(v_result->'result'->'dice')<>1 THEN
    RAISE EXCEPTION 'S02_ARMOR_AND_HEAVY_WEAPON_DISADVANTAGE_DID_NOT_CANCEL_ATTACK_ADVANTAGE: %',v_result;
  END IF;
  IF v_result->'result'->>'roll_kind'<>'weapon_attack'
     OR v_result->'result'->>'weapon_instance_id'<>'weapon-greatsword-001'
     OR v_result->'result'->>'target_actor_id'<>v_goblin
     OR (v_result->'result'->>'target_ac')::integer<>1
     OR (v_result->'result'->>'modifier')::integer<>2
     OR (v_result->'result'->>'proficiency_bonus')::integer<>2
     OR v_result->'result'->>'ability'<>'str'
     OR v_result->'result'->>'uses_two_hands'<>'true'
     OR v_result->'result'->>'versatile_grip'<>'false'
     OR v_result->'result'->>'hit'<>'true' THEN
    RAISE EXCEPTION 'S02_WEAPON_ATTACK_RECEIPT_INVALID: %',v_result;
  END IF;
  v_hit:=true;

  IF (v_result->'result'->>'damage_total')::integer NOT BETWEEN 2 AND 48
     OR (v_result->'result'->>'damage_dice_total')::integer NOT BETWEEN 2 AND 48
     OR jsonb_array_length(v_result->'result'->'damage_dice') NOT IN (2,4)
     OR v_result->'result'->>'damage_type'<>'slashing'
     OR v_result->'result'->>'damage_applied'<>'false'
     OR v_result->>'request_kind'<>'attack' THEN
    RAISE EXCEPTION 'S02_WEAPON_DAMAGE_ROLL_RECEIPT_INVALID: %',v_result;
  END IF;
  IF (v_result->'result'->>'critical')='true'
     AND jsonb_array_length(v_result->'result'->'damage_dice')<>4 THEN
    RAISE EXCEPTION 'S02_WEAPON_CRITICAL_DAMAGE_DICE_NOT_DOUBLED';
  END IF;

  -- Same GM message + marker returns the same S-02 receipt; no reroll.
  v_duplicate:=public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  IF v_duplicate->>'receipt_id'<>v_result->>'receipt_id'
     OR v_duplicate->'result'->>'natural'<>v_result->'result'->>'natural'
     OR v_duplicate->'result'->>'damage_total'<>v_result->'result'->>'damage_total' THEN
    RAISE EXCEPTION 'S02_WEAPON_ATTACK_IDEMPOTENCY_FAILED';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM gm_s02.roll_requests
     WHERE room_id=v_room AND member_id=v_pc_one
       AND gm_message_id=v_gm_message_id AND request_kind='attack'
       AND marker_index=0 AND permit_id=(v_result->>'permit_id')::uuid
  ) THEN RAISE EXCEPTION 'S02_WEAPON_ATTACK_ROLL_REQUEST_AUDIT_MISSING'; END IF;
  IF NOT EXISTS (
    SELECT 1 FROM gm_s02.receipts
     WHERE id=(v_result->>'receipt_id')::uuid AND consumed_at IS NOT NULL
  ) THEN RAISE EXCEPTION 'S02_WEAPON_ATTACK_RECEIPT_NOT_CONSUMED'; END IF;

  -- S-02 owns the roll. Before the signed Runtime -> Combat Owner receipt
  -- apply command, the S-02 RPC must not mutate target HP.
  IF (SELECT hit_points FROM gm_combat.combatant_states
       WHERE encounter_id=v_encounter.encounter_id AND actor_id=v_goblin)<>v_target_hp_before THEN
    RAISE EXCEPTION 'S02_WEAPON_ATTACK_ROLL_MUTATED_TARGET_HP: before=% after=%',
      v_target_hp_before,
      (SELECT hit_points FROM gm_combat.combatant_states
        WHERE encounter_id=v_encounter.encounter_id AND actor_id=v_goblin);
  END IF;

  IF to_regprocedure('public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)') IS NULL
     OR NOT has_function_privilege('service_role',
       'public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)','EXECUTE')
     OR has_function_privilege('anon',
       'public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)','EXECUTE') THEN
    RAISE EXCEPTION 'V5_S02_ATTACK_APPLY_RPC_PRIVILEGE_BOUNDARY_INVALID';
  END IF;

  v_apply_result:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,'71000000-0000-4000-8000-000000000001',v_pc_one,
    '65000000-0000-4000-8000-000000000001',
    '66000000-0000-4000-8000-000000000001',
    '67000000-0000-4000-8000-000000000001',
    'weapon-attack:'||(v_result->>'receipt_id'),
    'sha256:'||repeat('e',64),(v_result->>'receipt_id')::uuid
  );
  IF v_apply_result->>'status'<>'committed'
     OR v_apply_result->>'attack_outcome'<>'hit'
     OR v_apply_result->'combat_result'->>'status'<>'committed' THEN
    RAISE EXCEPTION 'V5_S02_ATTACK_RECEIPT_NOT_APPLIED_BY_COMBAT_OWNER: %',v_apply_result;
  END IF;
  v_target_hp_after:=(SELECT hit_points FROM gm_combat.combatant_states
    WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_goblin);
  v_expected_hp:=greatest(0,v_target_hp_before-(v_result->'result'->>'damage_total')::integer);
  IF v_target_hp_after<>v_expected_hp THEN
    RAISE EXCEPTION 'V5_S02_ATTACK_DAMAGE_NOT_APPLIED_ONCE: before=% expected=% actual=% receipt=%',
      v_target_hp_before,v_expected_hp,v_target_hp_after,v_result;
  END IF;

  -- Same operation replays the Combat Owner receipt; a different operation
  -- cannot consume the same S-02 receipt again.
  v_apply_duplicate:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,'71000000-0000-4000-8000-000000000001',v_pc_one,
    '65000000-0000-4000-8000-000000000001',
    '66000000-0000-4000-8000-000000000001',
    '67000000-0000-4000-8000-000000000001',
    'weapon-attack:'||(v_result->>'receipt_id'),
    'sha256:'||repeat('e',64),(v_result->>'receipt_id')::uuid
  );
  IF v_apply_duplicate->>'status'<>'duplicate' THEN
    RAISE EXCEPTION 'V5_S02_ATTACK_RECEIPT_REPLAY_NOT_IDEMPOTENT: %',v_apply_duplicate;
  END IF;

  v_apply_conflict:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,'71000000-0000-4000-8000-000000000001',v_pc_one,
    '65000000-0000-4000-8000-000000000002',
    '66000000-0000-4000-8000-000000000002',
    '67000000-0000-4000-8000-000000000002',
    'weapon-attack-second:'||(v_result->>'receipt_id'),
    'sha256:'||repeat('f',64),(v_result->>'receipt_id')::uuid
  );
  IF v_apply_conflict->>'status'<>'conflict'
     OR (SELECT hit_points FROM gm_combat.combatant_states
          WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_goblin)<>v_target_hp_after THEN
    RAISE EXCEPTION 'V5_S02_ATTACK_RECEIPT_SECOND_CONSUMPTION_NOT_REJECTED';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM gm_s02.receipts
     WHERE id=(v_result->>'receipt_id')::uuid
       AND v5_combat_applied_at IS NOT NULL
       AND v5_combat_operation_id='66000000-0000-4000-8000-000000000001'
  ) THEN RAISE EXCEPTION 'V5_S02_ATTACK_RECEIPT_CONSUMPTION_AUDIT_MISSING'; END IF;
  IF NOT EXISTS (
    SELECT 1 FROM gm_combat.turn_economy
     WHERE encounter_id=v_encounter.encounter_id AND actor_id=v_pc_one::text
       AND action_used=true
  ) THEN RAISE EXCEPTION 'V5_ATTACK_ACTION_NOT_CONSUMED'; END IF;

  -- A new GM marker cannot grant a second Attack action before the turn advances.
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm',
    'Aynı turda ikinci saldırıyı dene. '||v_marker,'party');
  v_caught:=false;
  BEGIN
    PERFORM public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_ATTACK_ACTION_ALREADY_USED';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'V5_ATTACK_ACTION_ALLOWED_SECOND_ATTACK_ROLL'; END IF;

  -- GM ends the current actor's turn. The next initiative actor receives a
  -- fresh action/bonus/reaction budget; round increments only on wraparound.
  v_next_actor:=v_encounter.initiative_state->'order'->((v_turn_index+1) %
    jsonb_array_length(v_encounter.initiative_state->'order'))->>'actor_id';
  v_turn_revision:=(v_apply_result->>'resulting_revision')::bigint;
  v_turn_result:=public.gm_v5_advance_turn_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_turn_revision,v_encounter.created_by,
    '68000000-0000-4000-8000-000000000001',
    '69000000-0000-4000-8000-000000000001',
    '6a000000-0000-4000-8000-000000000001',
    'weapon-attack-turn:'||(v_result->>'receipt_id'),
    'sha256:'||repeat('a',64)
  );
  IF v_turn_result->>'status'<>'committed'
     OR v_turn_result->'receipt'->>'current_actor_id' IS DISTINCT FROM v_next_actor THEN
    RAISE EXCEPTION 'V5_TURN_ADVANCE_FAILED: %',v_turn_result;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM gm_combat.turn_economy
     WHERE encounter_id=v_encounter.encounter_id AND room_id=v_room
       AND actor_id=v_next_actor AND action_used=false
       AND bonus_action_used=false AND reaction_used=false
  ) THEN RAISE EXCEPTION 'V5_NEXT_TURN_BUDGET_NOT_RESET'; END IF;
  IF NOT EXISTS (
    SELECT 1 FROM gm_combat.encounters
     WHERE encounter_id=v_encounter.encounter_id
       AND initiative_state->>'current_actor_id'=v_next_actor
  ) THEN RAISE EXCEPTION 'V5_TURN_ADVANCE_DID_NOT_UPDATE_INITIATIVE'; END IF;

  v_turn_duplicate:=public.gm_v5_advance_turn_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_turn_revision,v_encounter.created_by,
    '68000000-0000-4000-8000-000000000001',
    '69000000-0000-4000-8000-000000000001',
    '6a000000-0000-4000-8000-000000000001',
    'weapon-attack-turn:'||(v_result->>'receipt_id'),
    'sha256:'||repeat('a',64)
  );
  IF v_turn_duplicate->>'status'<>'duplicate'
     OR (SELECT actor_id FROM gm_combat.turn_economy
          WHERE encounter_id=v_encounter.encounter_id)<>v_next_actor THEN
    RAISE EXCEPTION 'V5_TURN_ADVANCE_IDEMPOTENCY_FAILED: %',v_turn_duplicate;
  END IF;

  -- Second acceptance: a Small Halfling with a Heavy Crossbow. The shared
  -- Heavy-weapon resolver is already covered above; this section proves the
  -- real S-02 attack receipt also requires the correct ammunition family.
  SELECT character INTO v_pc_two_sheet
    FROM public.dnd_players
   WHERE id=v_pc_two AND room_id=v_room AND role='player'
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_AMMUNITION_SECOND_PLAYER_MISSING'; END IF;

  v_pc_two_weapon_snapshot:=jsonb_build_object(
    'id','phb:heavy-crossbow',
    'name','Ağır Arbalet',
    'category','weapon',
    'weaponCategory','Martial',
    'weaponKindCode','R',
    'weaponSourceName','Heavy Crossbow',
    'damage','1d10',
    'damageType','piercing',
    'properties',jsonb_build_array('A','H','LD','2H'),
    'propertyLabels',jsonb_build_array('Cephane','Ağır','Yükleme','İki El'),
    'range','100/400',
    'weight',18,
    'effects',jsonb_build_object()
  );
  v_pc_two_inventory:=jsonb_build_object(
    'version',1,
    'weaponMode','ranged',
    'currency',jsonb_build_object('cp',0,'sp',0,'ep',0,'gp',0,'pp',0),
    'items',jsonb_build_array(
      jsonb_build_object(
        'instanceId','weapon-heavy-crossbow-pc2',
        'catalogId','phb:heavy-crossbow',
        'name','Ağır Arbalet',
        'quantity',1,
        'equippedSlot','rangedWeapon',
        'twoHanded',false,
        'attuned',false,
        'snapshot',v_pc_two_weapon_snapshot
      )
    )
  );
  v_pc_two_sheet:=v_pc_two_sheet||jsonb_build_object(
    'class','Rogue',
    'race','Halfling',
    'size','Küçük',
    'level',1,
    'abilityScores',jsonb_build_object('str',8,'dex',16,'con',14,'int',10,'wis',12,'cha',14),
    'weaponProficiencies',jsonb_build_array('Heavy Crossbow'),
    'classWeaponProficiencies','[]'::jsonb,
    'armorProficiencies','[]'::jsonb,
    'classArmorProficiencies','[]'::jsonb,
    'inventoryState',v_pc_two_inventory
  );
  UPDATE public.dnd_players SET character=v_pc_two_sheet
   WHERE id=v_pc_two AND room_id=v_room;
  UPDATE gm_s02.bindings SET approved_sheet=v_pc_two_sheet
   WHERE room_id=v_room AND member_id=v_pc_two;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_AMMUNITION_SECOND_PLAYER_APPROVAL_FAILED'; END IF;

  SELECT (entry.ordinality-1)::integer INTO v_turn_index
    FROM gm_combat.encounters e,
         jsonb_array_elements(e.initiative_state->'order') WITH ORDINALITY entry(value,ordinality)
   WHERE e.room_id=v_room AND e.encounter_id=v_encounter.encounter_id
     AND entry.value->>'actor_id'=v_pc_two::text;
  IF v_turn_index IS NULL THEN RAISE EXCEPTION 'S02_AMMUNITION_SECOND_PLAYER_NOT_IN_ORDER'; END IF;
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(
           jsonb_set(initiative_state,'{current_actor_id}',to_jsonb(v_pc_two::text),true),
           '{turn_index}',to_jsonb(v_turn_index),true
         ),
         revision=revision+1,
         updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  UPDATE gm_combat.turn_economy
     SET actor_id=v_pc_two::text,turn_index=v_turn_index,
         action_used=false,bonus_action_used=false,reaction_used=false,
         revision=revision+1
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_AMMUNITION_SECOND_PLAYER_TURN_BUDGET_MISSING'; END IF;
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=v_pc_two_sheet,
         resource_snapshot=jsonb_build_object(
           'spellcasting',coalesce(v_pc_two_sheet->'spellcasting','{}'::jsonb),
           'inventoryState',v_pc_two_inventory,
           'turnEconomy',coalesce(v_pc_two_sheet->'turnEconomy','{}'::jsonb)
         ),
         source_revision=(SELECT revision FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc_two),
         state_revision=state_revision+1,
         updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_AMMUNITION_SECOND_PLAYER_COMBATANT_MISSING'; END IF;
  UPDATE gm_combat.combatant_states
     SET armor_class=40,hit_points=100,maximum_hit_points=100,
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_goblin;

  -- No ammunition: reject before any receipt exists and do not consume the action.
  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  v_marker:=format('[[SALDIRI_ISTEGI:%s:%s:%s:advantage]]',
    v_pc_two::text,v_goblin,'weapon-heavy-crossbow-pc2');
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm','Ağır Arbalet ile saldır. '||v_marker,'party');
  PERFORM set_config('request.jwt.claim.sub','71000000-0000-4000-8000-000000000002',true);
  v_caught:=false;
  BEGIN
    PERFORM public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_ATTACK_AMMUNITION_REQUIRED';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_ATTACK_WITHOUT_AMMUNITION_ACCEPTED'; END IF;
  IF (SELECT action_used FROM gm_combat.turn_economy
       WHERE encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text) THEN
    RAISE EXCEPTION 'S02_MISSING_AMMUNITION_CONSUMED_ACTION';
  END IF;

  -- Arrows are not crossbow bolts; do not silently substitute one family.
  v_ammo_stack:=jsonb_build_object(
    'instanceId','ammo-arrows-pc2','catalogId','phb:arrows-20',
    'name','Ok (20)','quantity',20,'equippedSlot','',
    'snapshot',jsonb_build_object(
      'id','phb:arrows-20','name','Ok (20)','category','ammunition',
      'weaponSourceName','Arrows (20)','weight',1,'effects',jsonb_build_object()
    )
  );
  v_pc_two_inventory:=jsonb_set(v_pc_two_inventory,'{items}',
    (v_pc_two_inventory->'items')||jsonb_build_array(v_ammo_stack),true);
  v_pc_two_sheet:=jsonb_set(v_pc_two_sheet,'{inventoryState}',v_pc_two_inventory,true);
  UPDATE public.dnd_players SET character=v_pc_two_sheet WHERE id=v_pc_two AND room_id=v_room;
  UPDATE gm_s02.bindings SET approved_sheet=v_pc_two_sheet
   WHERE room_id=v_room AND member_id=v_pc_two;
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=v_pc_two_sheet,
         resource_snapshot=jsonb_set(resource_snapshot,'{inventoryState}',v_pc_two_inventory,true),
         source_revision=(SELECT revision FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc_two),
         updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm','Yanlış mühimmatla tekrar saldır. '||v_marker,'party');
  v_caught:=false;
  BEGIN
    PERFORM public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_ATTACK_AMMUNITION_TYPE_MISMATCH';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_ATTACK_WITH_INCOMPATIBLE_AMMUNITION_ACCEPTED'; END IF;

  -- Add the correct family, then obtain a normal-mode attack: GM advantage
  -- cancels the server-derived Small+Heavy disadvantage. Target AC 40 makes
  -- the eventual accepted roll a miss (except a natural 20).
  v_ammo_stack:=jsonb_build_object(
    'instanceId','ammo-crossbow-bolts-pc2','catalogId','phb:crossbow-bolts-20',
    'name','Arbalet Oku (20)','quantity',20,'equippedSlot','',
    'snapshot',jsonb_build_object(
      'id','phb:crossbow-bolts-20','name','Arbalet Oku (20)','category','ammunition',
      'weaponSourceName','Crossbow Bolts (20)','weight',1.5,'effects',jsonb_build_object()
    )
  );
  v_pc_two_inventory:=jsonb_set(v_pc_two_inventory,'{items}',
    (SELECT jsonb_agg(x.value ORDER BY x.ordinality)
       FROM jsonb_array_elements(v_pc_two_inventory->'items') WITH ORDINALITY x(value,ordinality)
      WHERE coalesce(x.value->>'instanceId','')<>'ammo-arrows-pc2')
      ||jsonb_build_array(v_ammo_stack),true);
  v_pc_two_sheet:=jsonb_set(v_pc_two_sheet,'{inventoryState}',v_pc_two_inventory,true);
  UPDATE public.dnd_players SET character=v_pc_two_sheet WHERE id=v_pc_two AND room_id=v_room;
  UPDATE gm_s02.bindings SET approved_sheet=v_pc_two_sheet
   WHERE room_id=v_room AND member_id=v_pc_two;
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=v_pc_two_sheet,
         resource_snapshot=jsonb_set(resource_snapshot,'{inventoryState}',v_pc_two_inventory,true),
         source_revision=(SELECT revision FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc_two),
         updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;

  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm','Ağır Arbalet ile mühimmatlı saldırı. '||v_marker,'party');
  v_result:=public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  -- The Attack roll may naturally be a critical hit; regardless of outcome
  -- the Loading/ammunition receipt must consume exactly one projectile.
  IF v_result->'result'->>'roll_kind'<>'weapon_attack'
     OR coalesce(v_result->'result'->>'hit','') NOT IN ('true','false')
     OR v_result->'result'->>'heavy_weapon_rule_disadvantage'<>'true'
     OR v_result->'result'->>'creature_size'<>'small'
     OR v_result->'result'->>'mode'<>'normal'
     OR jsonb_array_length(v_result->'result'->'dice')<>1
     OR v_result->'result'->>'ammunition_required'<>'true'
     OR v_result->'result'->>'ammunition_family'<>'crossbow_bolt'
     OR v_result->'result'->>'ammunition_instance_id'<>'ammo-crossbow-bolts-pc2' THEN
    RAISE EXCEPTION 'S02_HEAVY_WEAPON_AMMUNITION_RECEIPT_INVALID: %',v_result;
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  v_apply_result:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,'71000000-0000-4000-8000-000000000002',v_pc_two,
    '65000000-0000-4000-8000-000000000002',
    '66000000-0000-4000-8000-000000000002',
    '67000000-0000-4000-8000-000000000002',
    'weapon-attack-ammo:'||(v_result->>'receipt_id'),
    'sha256:'||repeat('b',64),(v_result->>'receipt_id')::uuid
  );
  IF v_apply_result->>'status'<>'committed'
     OR (v_result->'result'->>'hit'='true'
         AND v_apply_result->>'attack_outcome'<>'hit')
     OR (v_result->'result'->>'hit'<>'true'
         AND v_apply_result->>'attack_outcome'<>'miss')
     OR v_apply_result->'ammunition_consumed'->>'instance_id'<>'ammo-crossbow-bolts-pc2'
     OR (v_apply_result->'ammunition_consumed'->>'quantity_consumed')::integer<>1 THEN
    RAISE EXCEPTION 'V5_AMMUNITION_ATTACK_COMMIT_NOT_ATOMIC: %',v_apply_result;
  END IF;

  SELECT (item.value->>'quantity')::integer INTO v_ammo_count
    FROM public.dnd_players p,
         jsonb_array_elements(p.character #> '{inventoryState,items}') item(value)
   WHERE p.id=v_pc_two AND item.value->>'instanceId'='ammo-crossbow-bolts-pc2';
  IF v_ammo_count IS DISTINCT FROM 19 THEN RAISE EXCEPTION 'V5_PLAYER_AMMO_NOT_CONSUMED_ON_MISS: %',v_ammo_count; END IF;
  SELECT (item.value->>'quantity')::integer INTO v_ammo_count
    FROM gm_s02.bindings b,
         jsonb_array_elements(b.approved_sheet #> '{inventoryState,items}') item(value)
   WHERE b.room_id=v_room AND b.member_id=v_pc_two
     AND item.value->>'instanceId'='ammo-crossbow-bolts-pc2';
  IF v_ammo_count IS DISTINCT FROM 19 THEN RAISE EXCEPTION 'V5_APPROVED_SHEET_AMMO_NOT_CONSUMED: %',v_ammo_count; END IF;
  SELECT (item.value->>'quantity')::integer INTO v_ammo_count
    FROM gm_combat.combatant_states c,
         jsonb_array_elements(c.sheet_snapshot #> '{inventoryState,items}') item(value)
   WHERE c.room_id=v_room AND c.encounter_id=v_encounter.encounter_id
     AND c.actor_id=v_pc_two::text AND item.value->>'instanceId'='ammo-crossbow-bolts-pc2';
  IF v_ammo_count IS DISTINCT FROM 19 THEN RAISE EXCEPTION 'V5_COMBAT_SHEET_AMMO_NOT_CONSUMED: %',v_ammo_count; END IF;
  SELECT (item.value->>'quantity')::integer INTO v_ammo_count
    FROM gm_combat.combatant_states c,
         jsonb_array_elements(c.resource_snapshot #> '{inventoryState,items}') item(value)
   WHERE c.room_id=v_room AND c.encounter_id=v_encounter.encounter_id
     AND c.actor_id=v_pc_two::text AND item.value->>'instanceId'='ammo-crossbow-bolts-pc2';
  IF v_ammo_count IS DISTINCT FROM 19 THEN RAISE EXCEPTION 'V5_RESOURCE_SNAPSHOT_AMMO_NOT_CONSUMED: %',v_ammo_count; END IF;

  v_apply_duplicate:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,'71000000-0000-4000-8000-000000000002',v_pc_two,
    '65000000-0000-4000-8000-000000000002',
    '66000000-0000-4000-8000-000000000002',
    '67000000-0000-4000-8000-000000000002',
    'weapon-attack-ammo:'||(v_result->>'receipt_id'),
    'sha256:'||repeat('b',64),(v_result->>'receipt_id')::uuid
  );
  IF v_apply_duplicate->>'status'<>'duplicate' THEN
    RAISE EXCEPTION 'V5_AMMUNITION_REPLAY_NOT_IDEMPOTENT: %',v_apply_duplicate;
  END IF;
  SELECT (item.value->>'quantity')::integer INTO v_ammo_count
    FROM public.dnd_players p,
         jsonb_array_elements(p.character #> '{inventoryState,items}') item(value)
   WHERE p.id=v_pc_two AND item.value->>'instanceId'='ammo-crossbow-bolts-pc2';
  IF v_ammo_count IS DISTINCT FROM 19 THEN RAISE EXCEPTION 'V5_DUPLICATE_ATTACK_CONSUMED_AMMO_TWICE: %',v_ammo_count; END IF;

  -- Third acceptance: a Rogue with two Light melee weapons takes the Attack
  -- action, then one separate off-hand bonus attack. The server owns both costs.
  v_pc_two_weapon_inventory:=jsonb_build_object(
    'version',1,'weaponMode','melee',
    'currency',jsonb_build_object('cp',0,'sp',0,'ep',0,'gp',0,'pp',0),
    'items',jsonb_build_array(
      jsonb_build_object(
        'instanceId','weapon-short-sword-pc2','catalogId','phb:shortsword',
        'name','Kısa Kılıç','quantity',1,'equippedSlot','mainHand','twoHanded',false,
        'attuned',false,
        'snapshot',jsonb_build_object(
          'id','phb:shortsword','name','Kısa Kılıç','weaponSourceName','Shortsword',
          'category','weapon','weaponCategory','Basit','weaponKindCode','M',
          'damage','1d6','damageType','P','properties',jsonb_build_array('F','L'),
          'effects',jsonb_build_object()
        )
      ),
      jsonb_build_object(
        'instanceId','weapon-dagger-pc2','catalogId','phb:dagger',
        'name','Hançer','quantity',1,'equippedSlot','offHand','twoHanded',false,
        'attuned',false,
        'snapshot',jsonb_build_object(
          'id','phb:dagger','name','Hançer','weaponSourceName','Dagger',
          'category','weapon','weaponCategory','Basit','weaponKindCode','M',
          'damage','1d4','damageType','P','properties',jsonb_build_array('F','L','T'),
          'effects',jsonb_build_object()
        )
      )
    )
  );
  v_pc_two_sheet:=v_pc_two_sheet||jsonb_build_object(
    'class','Rogue','level',1,'race','Halfling','size','Küçük',
    'abilityScores',jsonb_build_object('str',8,'dex',16,'con',14,'int',10,'wis',12,'cha',14),
    'weaponProficiencies',jsonb_build_array('Shortsword','Dagger','Kısa Kılıç','Hançer'),
    'classWeaponProficiencies','[]'::jsonb,
    'fightingStyle','',
    'featChoices','[]'::jsonb,
    'inventoryState',v_pc_two_weapon_inventory
  );
  UPDATE public.dnd_players SET character=v_pc_two_sheet
   WHERE id=v_pc_two AND room_id=v_room;
  UPDATE gm_s02.bindings SET approved_sheet=v_pc_two_sheet,approved_revision=revision
   WHERE room_id=v_room AND member_id=v_pc_two;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_TWO_WEAPON_PLAYER_APPROVAL_FAILED'; END IF;

  SELECT (entry.ordinality-1)::integer INTO v_turn_index
    FROM gm_combat.encounters e,
         jsonb_array_elements(e.initiative_state->'order') WITH ORDINALITY entry(value,ordinality)
   WHERE e.room_id=v_room AND e.encounter_id=v_encounter.encounter_id
     AND entry.value->>'actor_id'=v_pc_two::text;
  IF v_turn_index IS NULL THEN RAISE EXCEPTION 'S02_TWO_WEAPON_PLAYER_NOT_IN_ORDER'; END IF;
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(
       jsonb_set(initiative_state,'{current_actor_id}',to_jsonb(v_pc_two::text),true),
       '{turn_index}',to_jsonb(v_turn_index),true
     ),
     revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  UPDATE gm_combat.turn_economy
     SET actor_id=v_pc_two::text,turn_index=v_turn_index,
         action_used=false,bonus_action_used=false,reaction_used=false,
         two_weapon_attack_eligible=false,attack_action_weapon_instance_id=NULL,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_TWO_WEAPON_TURN_ECONOMY_RESET_FAILED'; END IF;
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=v_pc_two_sheet,
         resource_snapshot=jsonb_build_object(
           'spellcasting',coalesce(v_pc_two_sheet->'spellcasting','{}'::jsonb),
           'inventoryState',v_pc_two_weapon_inventory,
           'turnEconomy',coalesce(v_pc_two_sheet->'turnEconomy','{}'::jsonb)
         ),
         source_revision=(SELECT revision FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc_two),
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_TWO_WEAPON_COMBATANT_SNAPSHOT_UPDATE_FAILED'; END IF;
  UPDATE gm_combat.combatant_states
     SET armor_class=1,hit_points=100,maximum_hit_points=100,
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_goblin;

  -- A miss still consumes the Attack action and unlocks the off-hand
  -- bonus attack under the 2014 rule. Commit this single receipt before
  -- requesting another attack; do not leave a natural-1 receipt pending.
  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  v_marker:=format('[[SALDIRI_ISTEGI:%s:%s:%s:advantage]]',
    v_pc_two::text,v_goblin,'weapon-short-sword-pc2');
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm','Ana el kısa kılıç saldırısı. '||v_marker,'party');
  v_result:=public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  IF v_result->'result'->>'roll_kind'<>'weapon_attack'
     OR v_result->'result'->>'bonus_action_attack'<>'false'
     OR v_result->'result'->>'action_cost'<>'action'
     OR v_result->'result'->>'two_weapon_attack_eligible'<>'true'
     OR coalesce(v_result->'result'->>'hit','') NOT IN ('true','false')
     OR (v_result->'result'->>'natural')::integer NOT BETWEEN 1 AND 20 THEN
    RAISE EXCEPTION 'S02_TWO_WEAPON_MAIN_HAND_ATTACK_RECEIPT_INVALID: %',v_result;
  END IF;

  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  v_marker:=format('[[SALDIRI_ISTEGI:%s:%s:%s:normal]]',
    v_pc_two::text,v_goblin,'weapon-dagger-pc2');
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm','Ana eylem uygulanmadan ikinci el saldırısı dene. '||v_marker,'party');
  v_caught:=false;
  BEGIN
    PERFORM public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_ATTACK_RECEIPT_PENDING';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_OFFHAND_ATTACK_ACCEPTED_BEFORE_ATTACK_ACTION_COMMIT'; END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  v_apply_result:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,'71000000-0000-4000-8000-000000000002',v_pc_two,
    '65000000-0000-4000-8000-000000000003',
    '66000000-0000-4000-8000-000000000003',
    '67000000-0000-4000-8000-000000000003',
    'two-weapon-main:'||(v_result->>'receipt_id'),
    'sha256:'||repeat('c',64),(v_result->>'receipt_id')::uuid
  );
  IF v_apply_result->>'status'<>'committed'
     OR v_apply_result->'combat_result'->>'status'<>'committed' THEN
    RAISE EXCEPTION 'V5_TWO_WEAPON_MAIN_HAND_ATTACK_NOT_COMMITTED: %',v_apply_result;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM gm_combat.turn_economy
     WHERE encounter_id=v_encounter.encounter_id AND room_id=v_room
       AND actor_id=v_pc_two::text AND action_used=true
       AND bonus_action_used=false AND two_weapon_attack_eligible=true
       AND attack_action_weapon_instance_id='weapon-short-sword-pc2'
  ) THEN RAISE EXCEPTION 'V5_TWO_WEAPON_MAIN_ATTACK_DID_NOT_UNLOCK_BONUS'; END IF;

  -- One different Light melee weapon can now be used as a bonus action.
  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  v_marker:=format('[[SALDIRI_ISTEGI:%s:%s:%s:advantage]]',
    v_pc_two::text,v_goblin,'weapon-dagger-pc2');
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm','İkinci el hançer bonus saldırısı. '||v_marker,'party');
  v_duplicate:=public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  IF v_duplicate->'result'->>'bonus_action_attack'<>'true'
     OR v_duplicate->'result'->>'action_cost'<>'bonus_action'
     OR v_duplicate->'result'->>'two_weapon_attack_eligible'<>'false'
     OR v_duplicate->'result'->>'two_weapon_fighting_style'<>'false'
     OR v_duplicate->'result'->>'damage_flat_bonus'<>'0' THEN
    RAISE EXCEPTION 'S02_TWO_WEAPON_OFFHAND_ATTACK_RECEIPT_INVALID: %',v_duplicate;
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  v_apply_duplicate:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,'71000000-0000-4000-8000-000000000002',v_pc_two,
    '65000000-0000-4000-8000-000000000004',
    '66000000-0000-4000-8000-000000000004',
    '67000000-0000-4000-8000-000000000004',
    'two-weapon-offhand:'||(v_duplicate->>'receipt_id'),
    'sha256:'||repeat('d',64),(v_duplicate->>'receipt_id')::uuid
  );
  IF v_apply_duplicate->>'status'<>'committed' THEN
    RAISE EXCEPTION 'V5_TWO_WEAPON_OFFHAND_COMMIT_FAILED: %',v_apply_duplicate;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM gm_combat.turn_economy
     WHERE encounter_id=v_encounter.encounter_id AND room_id=v_room
       AND actor_id=v_pc_two::text AND action_used=true AND bonus_action_used=true
  ) THEN RAISE EXCEPTION 'V5_TWO_WEAPON_BONUS_ACTION_NOT_CONSUMED'; END IF;

  -- Replaying the same bonus receipt is a duplicate, never a second damage/action spend.
  v_apply_result:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,'71000000-0000-4000-8000-000000000002',v_pc_two,
    '65000000-0000-4000-8000-000000000004',
    '66000000-0000-4000-8000-000000000004',
    '67000000-0000-4000-8000-000000000004',
    'two-weapon-offhand:'||(v_duplicate->>'receipt_id'),
    'sha256:'||repeat('d',64),(v_duplicate->>'receipt_id')::uuid
  );
  IF v_apply_result->>'status'<>'duplicate' THEN
    RAISE EXCEPTION 'V5_TWO_WEAPON_OFFHAND_REPLAY_NOT_IDEMPOTENT: %',v_apply_result;
  END IF;

  -- A second off-hand attack in the same turn is denied; the Attack action is spent too.
  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm','Aynı turda ikinci kez hançerle saldır. '||v_marker,'party');
  v_caught:=false;
  BEGIN
    PERFORM public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_ATTACK_BONUS_ACTION_ALREADY_USED';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_TWO_WEAPON_SECOND_BONUS_ATTACK_ACCEPTED'; END IF;

  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  v_marker:=format('[[SALDIRI_ISTEGI:%s:%s:%s:normal]]',
    v_pc_two::text,v_goblin,'weapon-short-sword-pc2');
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm','Aynı turda ikinci ana saldırı. '||v_marker,'party');
  v_caught:=false;
  BEGIN
    PERFORM public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_ATTACK_ACTION_ALREADY_USED';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_TWO_WEAPON_SECOND_ATTACK_ACTION_ACCEPTED'; END IF;


   -- Rogue Sneak Attack: PC1 is another enemy of the goblin within 5 ft.
   SELECT * INTO v_encounter
     FROM gm_combat.encounters
    WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
   SELECT (entry.ordinality-1)::integer INTO v_turn_index
     FROM gm_combat.encounters e,
          jsonb_array_elements(e.initiative_state->'order') WITH ORDINALITY entry(value,ordinality)
    WHERE e.room_id=v_room AND e.encounter_id=v_encounter.encounter_id
      AND entry.value->>'actor_id'=v_pc_two::text;
   IF v_turn_index IS NULL THEN RAISE EXCEPTION 'ROGUE_SNEAK_ATTACK_PLAYER_NOT_IN_ORDER'; END IF;

   UPDATE gm_combat.encounters
      SET initiative_state=jsonb_set(
        jsonb_set(initiative_state,'{current_actor_id}',to_jsonb(v_pc_two::text),true),
        '{turn_index}',to_jsonb(v_turn_index),true
      ),
      revision=revision+1,updated_at=clock_timestamp()
    WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
   UPDATE gm_combat.turn_economy
      SET actor_id=v_pc_two::text,turn_index=v_turn_index,
          action_used=false,bonus_action_used=false,reaction_used=false,
          sneak_attack_used=false,two_weapon_attack_eligible=false,
          attack_action_weapon_instance_id=NULL,
          attack_action_attacks_total=1,attack_action_attacks_remaining=1,
          attack_action_loading_weapon_ids=ARRAY[]::text[],
          attack_action_weapon_instance_ids=ARRAY[]::text[],
          revision=revision+1,updated_at=clock_timestamp()
    WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
   IF NOT FOUND THEN RAISE EXCEPTION 'ROGUE_SNEAK_ATTACK_TURN_ECONOMY_RESET_FAILED'; END IF;
   UPDATE gm_combat.combatant_states
      SET conditions='[]'::jsonb,state_revision=state_revision+1,updated_at=clock_timestamp()
    WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
      AND actor_id IN (v_pc_one::text,v_pc_two::text,v_goblin);
   UPDATE gm_combat.combatant_states
      SET hit_points=100,maximum_hit_points=100,temporary_hit_points=0,armor_class=1,
          defenses='{}'::jsonb,conditions='[]'::jsonb,
          state_revision=state_revision+1,updated_at=clock_timestamp()
    WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_goblin;
   UPDATE gm_combat.combatant_states
      SET sheet_snapshot=jsonb_set(coalesce(sheet_snapshot,'{}'::jsonb),'{statBlock,size}','"Small"'::jsonb,true),
          state_revision=state_revision+1,updated_at=clock_timestamp()
    WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_goblin;

   INSERT INTO gm_scene.room_scenes(room_id,revision,scene_json,scene_digest,updated_by)
   VALUES (
     v_room,1,
     jsonb_build_object(
       'schemaVersion','1','generatorVersion','1.0.0','type','zindan',
       'seed','rogue-sneak-attack-acceptance','width',20,'height',20,
       'settings',jsonb_build_object('grid',true),
       'meta',jsonb_build_object('combatEncounterId',v_encounter.encounter_id::text),
       'geometry',jsonb_build_object('grid','[]'::jsonb),
       'entities',jsonb_build_array(
         jsonb_build_object('id','rogue-token','kind','pc','x',0,'y',0,'actorId',v_pc_two::text),
         jsonb_build_object('id','goblin-token','kind','enemy','x',1,'y',0,'actorId',v_goblin),
         jsonb_build_object('id','other-pc-token','kind','pc','x',1,'y',1,'actorId',v_pc_one::text)
       )
     ),
     repeat('e',64),'71000000-0000-4000-8000-000000000001'
   )
   ON CONFLICT(room_id) DO UPDATE
     SET revision=gm_scene.room_scenes.revision+1,
         scene_json=EXCLUDED.scene_json,scene_digest=EXCLUDED.scene_digest,
         updated_by=EXCLUDED.updated_by,updated_at=clock_timestamp();

   IF NOT gm_s02.rogue_sneak_attack_adjacent_enemy_2014(
     v_room,v_encounter.encounter_id,v_pc_two::text,v_goblin
   ) THEN
     RAISE EXCEPTION 'ROGUE_SNEAK_ATTACK_ADJACENT_OTHER_ENEMY_NOT_RECOGNIZED';
   END IF;

   SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
   v_marker:=format('[[SALDIRI_ISTEGI:%s:%s:%s:normal]]',
     v_pc_two::text,v_goblin,'weapon-short-sword-pc2');
   INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
   VALUES(v_room,v_room_row.turn_no-1,NULL,'gm','Düzenbazın kısa kılıç saldırısı. '||v_marker,'party');

   FOR v_attempt IN 1..100 LOOP
     PERFORM setseed((v_attempt::double precision-50.0)/50.0);
     v_expected_natural:=2;
     FOR v_random_slot IN 1..64 LOOP
       v_expected_natural:=1+floor(random()*20)::integer;
       EXIT WHEN v_expected_natural=1;
     END LOOP;
     EXIT WHEN v_expected_natural<>1;
   END LOOP;
   IF v_expected_natural=1 THEN
     RAISE EXCEPTION 'ROGUE_SNEAK_ATTACK_SAFE_RANDOM_SEED_NOT_FOUND';
   END IF;
   PERFORM setseed((v_attempt::double precision-50.0)/50.0);
   -- The Rogue can retain Sneak Attack for a later eligible hit this turn.
   v_result:=public.s02_roll_gm_weapon_attack_v2('GME2E16','fixture-invite-16',0,false);
   IF v_result->'result'->>'roll_kind'<>'weapon_attack'
      OR v_result->'result'->>'hit'<>'true'
      OR v_result->'result'->>'mode'<>'normal'
      OR v_result->'result'->>'sneak_attack_eligible'<>'true'
      OR v_result->'result'->>'sneak_attack_selected'<>'false'
      OR v_result->'result'->>'sneak_attack_deferred'<>'true'
      OR v_result->'result'->>'sneak_attack_applied'<>'false'
      OR (v_result->'result'->>'sneak_attack_base_dice_count')::integer<>0
      OR (v_result->'result'->>'sneak_attack_dice_count')::integer<>0
      OR jsonb_array_length(v_result->'result'->'sneak_attack_dice')<>0
      OR (v_result->'result'->>'sneak_attack_dice_total')::integer<>0 THEN
     RAISE EXCEPTION 'ROGUE_SNEAK_ATTACK_DEFERRED_RECEIPT_INVALID: %',v_result;
   END IF;
   IF (v_result->'result'->>'damage_total')::integer <>
      greatest(0,(v_result->'result'->>'damage_dice_total')::integer+
                 (v_result->'result'->>'damage_flat_bonus')::integer) THEN
     RAISE EXCEPTION 'ROGUE_SNEAK_ATTACK_DEFERRED_DAMAGE_INCLUDES_UNSELECTED_DICE: %',v_result;
   END IF;
   -- Even if a retry changes the flag, the same marker must return the same
   -- server receipt and must not roll or reselect Sneak Attack.
   v_duplicate:=public.s02_roll_gm_weapon_attack_v2('GME2E16','fixture-invite-16',0,true);
   IF v_duplicate->>'receipt_id'<>v_result->>'receipt_id'
      OR v_duplicate->'result'->>'sneak_attack_applied'<>'false'
      OR v_duplicate->'result'->>'sneak_attack_deferred'<>'true' THEN
     RAISE EXCEPTION 'ROGUE_SNEAK_ATTACK_CHOICE_IDEMPOTENCY_INVALID: %',v_duplicate;
   END IF;
   IF (SELECT sneak_attack_used FROM gm_combat.turn_economy
        WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id) THEN
     RAISE EXCEPTION 'ROGUE_SNEAK_ATTACK_SPENT_BEFORE_COMBAT_OWNER_COMMIT';
   END IF;

   SELECT * INTO v_encounter FROM gm_combat.encounters
    WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
   v_target_hp_before:=100;
   v_apply_result:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
     v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
     v_encounter.revision,'71000000-0000-4000-8000-000000000002',v_pc_two,
     '65000000-0000-4000-8000-000000000005',
     '66000000-0000-4000-8000-000000000005',
     '67000000-0000-4000-8000-000000000005',
     'rogue-sneak-main:'||(v_result->>'receipt_id'),
     'sha256:'||repeat('e',64),(v_result->>'receipt_id')::uuid
   );
   IF v_apply_result->>'status'<>'committed'
      OR v_apply_result->'attack_result'->>'sneak_attack_applied'<>'false'
      OR v_apply_result->'combat_result'->>'status'<>'committed' THEN
     RAISE EXCEPTION 'V5_ROGUE_DEFERRED_ATTACK_NOT_COMMITTED: %',v_apply_result;
   END IF;
   SELECT hit_points INTO v_target_hp_after
     FROM gm_combat.combatant_states
    WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_goblin;
   IF v_target_hp_after IS DISTINCT FROM
      v_target_hp_before-(v_result->'result'->>'damage_total')::integer THEN
     RAISE EXCEPTION 'V5_ROGUE_SNEAK_ATTACK_HP_DELTA_INVALID: before=% after=% roll=%',
       v_target_hp_before,v_target_hp_after,v_result->'result';
   END IF;
   IF (SELECT sneak_attack_used FROM gm_combat.turn_economy
        WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id) THEN
     RAISE EXCEPTION 'V5_ROGUE_DEFERRED_SNEAK_ATTACK_WAS_SPENT_EARLY';
   END IF;

   v_apply_duplicate:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
     v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
     v_encounter.revision,'71000000-0000-4000-8000-000000000002',v_pc_two,
     '65000000-0000-4000-8000-000000000005',
     '66000000-0000-4000-8000-000000000005',
     '67000000-0000-4000-8000-000000000005',
     'rogue-sneak-main:'||(v_result->>'receipt_id'),
     'sha256:'||repeat('e',64),(v_result->>'receipt_id')::uuid
   );
   IF v_apply_duplicate->>'status'<>'duplicate' THEN
     RAISE EXCEPTION 'V5_ROGUE_SNEAK_ATTACK_REPLAY_NOT_IDEMPOTENT: %',v_apply_duplicate;
   END IF;

   -- The same turn's off-hand attack is a later eligible hit and consumes the retained feature.
   SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
   v_marker:=format('[[SALDIRI_ISTEGI:%s:%s:%s:normal]]',
     v_pc_two::text,v_goblin,'weapon-dagger-pc2');
   INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
   VALUES(v_room,v_room_row.turn_no-1,NULL,'gm','Düzenbazın hançer bonus saldırısı. '||v_marker,'party');
   PERFORM setseed(0.2718);
   v_duplicate:=public.s02_roll_gm_weapon_attack_v2('GME2E16','fixture-invite-16',0,true);
   IF v_duplicate->'result'->>'bonus_action_attack'<>'true'
      OR v_duplicate->'result'->>'sneak_attack_eligible'<>'true'
      OR v_duplicate->'result'->>'sneak_attack_selected'<>'true'
      OR v_duplicate->'result'->>'sneak_attack_deferred'<>'false'
      OR v_duplicate->'result'->>'sneak_attack_applied'<>'true'
      OR (v_duplicate->'result'->>'sneak_attack_dice_count')::integer<>1
      OR (v_duplicate->'result'->>'sneak_attack_dice_total')::integer NOT BETWEEN 1 AND 6
      OR (v_duplicate->'result'->>'damage_total')::integer <>
         greatest(0,(v_duplicate->'result'->>'damage_dice_total')::integer+
                    (v_duplicate->'result'->>'damage_flat_bonus')::integer)
           +(v_duplicate->'result'->>'sneak_attack_dice_total')::integer THEN
     RAISE EXCEPTION 'S02_ROGUE_DEFERRED_SNEAK_ATTACK_NOT_APPLIED_TO_LATER_HIT: %',v_duplicate;
   END IF;
   SELECT * INTO v_encounter FROM gm_combat.encounters
    WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
   v_apply_duplicate:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
     v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
     v_encounter.revision,'71000000-0000-4000-8000-000000000002',v_pc_two,
     '65000000-0000-4000-8000-000000000006',
     '66000000-0000-4000-8000-000000000006',
     '67000000-0000-4000-8000-000000000006',
     'rogue-sneak-offhand:'||(v_duplicate->>'receipt_id'),
     'sha256:'||repeat('f',64),(v_duplicate->>'receipt_id')::uuid
   );
   IF v_apply_duplicate->>'status'<>'committed'
      OR v_apply_duplicate->'attack_result'->>'sneak_attack_applied'<>'true'
      OR NOT (SELECT sneak_attack_used FROM gm_combat.turn_economy
               WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id) THEN
     RAISE EXCEPTION 'V5_ROGUE_DEFERRED_SNEAK_ATTACK_NOT_SPENT_ON_LATER_HIT: %',v_apply_duplicate;
   END IF;

   IF position('sneak_attack_used=false' IN pg_get_functiondef(
     'public.gm_v5_advance_turn_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text)'::regprocedure
   ))=0 THEN
     RAISE EXCEPTION 'V5_ROGUE_SNEAK_ATTACK_NOT_RESET_ON_TURN_ADVANCE';
   END IF;

   -- Natural 1 and natural 20 are guaranteed boundaries, not probabilistic coverage.
   -- Search deterministic PostgreSQL seeds against the real authenticated attack RPC:
   -- no assumptions are made about helper/trigger calls consuming random values.
   SELECT * INTO v_encounter
     FROM gm_combat.encounters
    WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
   SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
   PERFORM set_config('request.jwt.claim.sub','71000000-0000-4000-8000-000000000002',true);
   UPDATE gm_combat.turn_economy
      SET actor_id=v_pc_two::text,action_used=false,bonus_action_used=false,
          sneak_attack_used=false,two_weapon_attack_eligible=false,
          attack_action_weapon_instance_id=NULL,revision=revision+1,
          updated_at=clock_timestamp()
    WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
   UPDATE gm_combat.combatant_states
      SET armor_class=40,hit_points=100,maximum_hit_points=100,
          state_revision=state_revision+1,updated_at=clock_timestamp()
    WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_goblin;

   -- Natural 1 must miss even when its numeric total meets the target AC.
   UPDATE gm_combat.combatant_states
      SET armor_class=1,state_revision=state_revision+1,updated_at=clock_timestamp()
    WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_goblin;
   v_expected_natural:=0;
   FOR v_attempt IN 1..400 LOOP
     BEGIN
       PERFORM setseed((v_attempt::double precision-200.5)/200.5);
       v_marker:=format('[[SALDIRI_ISTEGI:%s:%s:%s:normal]]',
         v_pc_two::text,v_goblin,'weapon-short-sword-pc2');
       INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
       VALUES(v_room,v_room_row.turn_no-1,NULL,'gm','Doğal 1 sınır testi. '||v_marker,'party')
       RETURNING id INTO v_gm_message_id;
       v_result:=public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
       v_expected_natural:=(v_result->'result'->>'natural')::integer;
       -- Roll receipts are deliberately rolled back after inspecting the real
       -- RPC result, so the next independent trial has no pending prior receipt.
       RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='rollback natural-1 trial';
     EXCEPTION WHEN SQLSTATE 'PZ001' THEN
       NULL;
     END;
     EXIT WHEN v_expected_natural=1;
   END LOOP;
   IF v_expected_natural<>1
      OR v_result->'result'->>'natural_1'<>'true'
      OR v_result->'result'->>'natural_20'<>'false'
      OR v_result->'result'->>'critical'<>'false'
      OR v_result->'result'->>'hit'<>'false'
      OR (v_result->'result'->>'target_ac')::integer<>1
      OR (v_result->'result'->>'total')::integer<(v_result->'result'->>'target_ac')::integer
      OR jsonb_array_length(v_result->'result'->'damage_dice')<>0
      OR (v_result->'result'->>'damage_total')::integer<>0 THEN
     RAISE EXCEPTION 'S02_NATURAL_1_MUST_MISS_WITHOUT_DAMAGE: %',v_result;
   END IF;

   -- Natural 20 must hit below AC threshold and double the weapon damage dice.
   UPDATE gm_combat.combatant_states
      SET armor_class=40,state_revision=state_revision+1,updated_at=clock_timestamp()
    WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_goblin;
   v_expected_natural:=0;
   FOR v_attempt IN 1..400 LOOP
     BEGIN
       PERFORM setseed((v_attempt::double precision-200.5)/200.5);
       v_marker:=format('[[SALDIRI_ISTEGI:%s:%s:%s:normal]]',
         v_pc_two::text,v_goblin,'weapon-short-sword-pc2');
       INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
       VALUES(v_room,v_room_row.turn_no-1,NULL,'gm','Doğal 20 kritik sınır testi. '||v_marker,'party')
       RETURNING id INTO v_gm_message_id;
       v_result:=public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
       v_expected_natural:=(v_result->'result'->>'natural')::integer;
       RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='rollback natural-20 trial';
     EXCEPTION WHEN SQLSTATE 'PZ001' THEN
       NULL;
     END;
     EXIT WHEN v_expected_natural=20;
   END LOOP;
   IF v_expected_natural<>20
      OR v_result->'result'->>'natural_20'<>'true'
      OR v_result->'result'->>'natural_1'<>'false'
      OR v_result->'result'->>'critical'<>'true'
      OR v_result->'result'->>'hit'<>'true'
      OR (v_result->'result'->>'target_ac')::integer<>40
      OR (v_result->'result'->>'total')::integer>=(v_result->'result'->>'target_ac')::integer
      OR v_result->'result'->>'damage_dice_formula'<>'1d6'
      OR jsonb_array_length(v_result->'result'->'damage_dice')<>2
      OR (v_result->'result'->>'damage_dice_total')::integer NOT BETWEEN 2 AND 12
      OR v_result->'result'->>'sneak_attack_applied'<>'true'
      OR (v_result->'result'->>'sneak_attack_dice_count')::integer<>2
      OR jsonb_array_length(v_result->'result'->'sneak_attack_dice')<>2
      OR (v_result->'result'->>'sneak_attack_dice_total')::integer NOT BETWEEN 2 AND 12
      OR (v_result->'result'->>'damage_total')::integer <>
         greatest(0,(v_result->'result'->>'damage_dice_total')::integer+
                    (v_result->'result'->>'damage_flat_bonus')::integer)
           +(v_result->'result'->>'sneak_attack_dice_total')::integer THEN
     RAISE EXCEPTION 'S02_NATURAL_20_MUST_CRIT_AND_DOUBLE_DAMAGE_DICE: %',v_result;
   END IF;

   -- Do not leak the temporary map fixture into the following scene-binding acceptance.
   DELETE FROM gm_scene.room_scenes WHERE room_id=v_room;

END;
$weapon_attack$;
