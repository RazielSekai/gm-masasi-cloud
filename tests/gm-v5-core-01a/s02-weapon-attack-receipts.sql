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
  v_target_hp_before integer;
  v_approved_sheet jsonb;
  v_pc_two_sheet jsonb;
  v_pc_two_inventory jsonb;
  v_pc_two_weapon_snapshot jsonb;
  v_ammo_stack jsonb;
  v_ammo_count integer;
BEGIN
  IF to_regprocedure('public.s02_roll_gm_weapon_attack_v1(text,text,integer)') IS NULL
     OR NOT has_function_privilege('authenticated',
       'public.s02_roll_gm_weapon_attack_v1(text,text,integer)','EXECUTE')
     OR has_function_privilege('anon',
       'public.s02_roll_gm_weapon_attack_v1(text,text,integer)','EXECUTE') THEN
    RAISE EXCEPTION 'S02_WEAPON_ATTACK_RPC_PRIVILEGE_BOUNDARY_INVALID';
  END IF;
  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  SELECT * INTO v_encounter FROM gm_combat.encounters WHERE room_id=v_room AND status='active';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_WEAPON_ATTACK_ACTIVE_ENCOUNTER_FIXTURE_MISSING'; END IF;

  -- The approved sheet was created before the encounter in npc-initiative-receipts.sql.
  -- Do not mutate it here: Combat Owner must see the exact character revision captured
  -- when the encounter was seeded.
  SELECT approved_sheet INTO v_approved_sheet
    FROM gm_s02.bindings
   WHERE room_id=v_room AND member_id=v_pc_one;
  IF v_approved_sheet IS NULL
     OR v_approved_sheet->>'class'<>'Wizard'
     OR NOT (v_approved_sheet->'weaponProficiencies' @> '["Uzun Kılıç"]'::jsonb)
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
    v_pc_one::text,v_goblin,'weapon-long-sword-001');
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm',
    'Uzun Kılıç ile gobline saldır. '||v_marker,'party')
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

  SELECT hit_points INTO v_target_hp_before
    FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_goblin;
  IF v_target_hp_before IS NULL THEN RAISE EXCEPTION 'S02_WEAPON_ATTACK_TARGET_HP_MISSING'; END IF;

  -- Attack with advantage against the low fixture AC. Repeat only with a new GM
  -- message if the two random dice both show natural 1; no dice value is injectable.
  FOR v_attempt IN 1..8 LOOP
    IF v_attempt>1 THEN
      INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
      VALUES(v_room,v_room_row.turn_no-1,NULL,'gm',
        'Saldırıyı yeniden dene. '||v_marker,'party')
      RETURNING id INTO v_gm_message_id;
    END IF;
    v_result:=public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
    IF v_result->'result'->>'armor_rule_disadvantage'<>'true'
       OR v_result->'result'->>'mode'<>'normal'
       OR jsonb_array_length(v_result->'result'->'dice')<>1 THEN
      RAISE EXCEPTION 'S02_NONPROFICIENT_ARMOR_DID_NOT_CANCEL_ATTACK_ADVANTAGE: %',v_result;
    END IF;
    IF v_result->'result'->>'roll_kind'<>'weapon_attack'
       OR v_result->'result'->>'weapon_instance_id'<>'weapon-long-sword-001'
       OR v_result->'result'->>'target_actor_id'<>v_goblin
       OR (v_result->'result'->>'natural')::integer NOT BETWEEN 1 AND 20
       OR (v_result->'result'->>'target_ac')::integer<>1
       OR (v_result->'result'->>'modifier')::integer<>2
       OR (v_result->'result'->>'proficiency_bonus')::integer<>2
       OR v_result->'result'->>'ability'<>'str' THEN
      RAISE EXCEPTION 'S02_WEAPON_ATTACK_RECEIPT_INVALID: %',v_result;
    END IF;
    IF v_result->'result'->>'hit'='true' THEN
      v_hit:=true;
      EXIT;
    END IF;
  END LOOP;
  IF NOT v_hit THEN RAISE EXCEPTION 'S02_WEAPON_ATTACK_FIXTURE_NEVER_HIT'; END IF;

  IF (v_result->'result'->>'damage_total')::integer NOT BETWEEN 1 AND 16
     OR (v_result->'result'->>'damage_dice_total')::integer NOT BETWEEN 1 AND 16
     OR jsonb_array_length(v_result->'result'->'damage_dice') NOT IN (1,2)
     OR v_result->'result'->>'damage_type'<>'slashing'
     OR v_result->'result'->>'damage_applied'<>'false'
     OR v_result->>'request_kind'<>'attack' THEN
    RAISE EXCEPTION 'S02_WEAPON_DAMAGE_ROLL_RECEIPT_INVALID: %',v_result;
  END IF;
  IF (v_result->'result'->>'critical')='true'
     AND jsonb_array_length(v_result->'result'->'damage_dice')<>2 THEN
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

  -- Second acceptance: an explicit Small wielder with a Heavy crossbow.
  -- Ammo validation is server-side: missing and incompatible ammo are rejected
  -- before a receipt exists; a valid attack consumes exactly one bolt only
  -- when the Combat Owner atomically applies the signed S-02 receipt.
  IF gm_s02.character_size_category(
       jsonb_build_object('race','Buçukluk')
     )<>'small'
     OR NOT gm_s02.character_weapon_heavy_disadvantage(
       jsonb_build_object('race','Buçukluk'),
       jsonb_build_object('properties',jsonb_build_array('A','H'))
     ) THEN
    RAISE EXCEPTION 'S02_HEAVY_WEAPON_SMALL_WIELDER_RULE_HELPER_INVALID';
  END IF;
  IF gm_s02.weapon_ammunition_family(
       jsonb_build_object('properties',jsonb_build_array('A'),'weaponSourceName','Heavy Crossbow')
     )<>'crossbow_bolt'
     OR gm_s02.ammunition_family(
       jsonb_build_object('category','ammunition','weaponSourceName','Crossbow Bolts (20)')
     )<>'crossbow_bolt' THEN
    RAISE EXCEPTION 'S02_AMMUNITION_FAMILY_HELPER_INVALID';
  END IF;

  SELECT character INTO v_pc_two_sheet
    FROM public.dnd_players
   WHERE id=v_pc_two AND room_id=v_room AND role='player'
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_WEAPON_PROPERTY_SECOND_PLAYER_MISSING'; END IF;

  v_pc_two_weapon_snapshot:=jsonb_build_object(
    'id','phb:heavy-crossbow',
    'name','Ağır Arbalet',
    'category','weapon',
    'weaponCategory','Askeri',
    'weaponKindCode','R',
    'weaponSourceName','Heavy Crossbow',
    'damage','1d10',
    'damageType','piercing',
    'properties',jsonb_build_array('A','H','LD','2H'),
    'propertyLabels',jsonb_build_array('Cephane','Ağır','Yükleme','İki El'),
    'range','100/400',
    'weight',18,
    'magical',false,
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
    'race','Buçukluk',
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
   WHERE room_id=v_room AND member_id=v_pc_two AND approved_revision=revision;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_WEAPON_PROPERTY_SECOND_PLAYER_APPROVAL_WRITE_FAILED'; END IF;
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
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_WEAPON_PROPERTY_SECOND_PLAYER_COMBATANT_MISSING'; END IF;

  SELECT (entry.ordinality-1)::integer INTO v_turn_index
    FROM gm_combat.encounters e,
         jsonb_array_elements(e.initiative_state->'order') WITH ORDINALITY entry(value,ordinality)
   WHERE e.room_id=v_room AND e.encounter_id=v_encounter.encounter_id
     AND entry.value->>'actor_id'=v_pc_two::text;
  IF v_turn_index IS NULL THEN RAISE EXCEPTION 'S02_WEAPON_PROPERTY_SECOND_PLAYER_NOT_IN_ORDER'; END IF;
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
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_WEAPON_PROPERTY_SECOND_PLAYER_TURN_BUDGET_MISSING'; END IF;
  UPDATE gm_combat.combatant_states
     SET armor_class=40,hit_points=100,maximum_hit_points=100,
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_goblin;

  -- No ammunition: the attack is rejected before any roll receipt or action is consumed.
  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  v_marker:=format('[[SALDIRI_ISTEGI:%s:%s:%s:advantage]]',
    v_pc_two::text,v_goblin,'weapon-heavy-crossbow-pc2');
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm',
    'Ağır Arbalet ile saldır. '||v_marker,'party');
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

  -- Arrows are not crossbow bolts. An incompatible stack cannot be silently substituted.
  v_ammo_stack:=jsonb_build_object(
    'instanceId','ammo-arrows-pc2',
    'catalogId','phb:arrows-20',
    'name','Ok (20)',
    'quantity',20,
    'equippedSlot','',
    'snapshot',jsonb_build_object(
      'id','phb:arrows-20','name','Ok (20)','category','ammunition',
      'weaponSourceName','Arrows (20)','weight',1,'effects',jsonb_build_object()
    )
  );
  v_pc_two_inventory:=jsonb_set(
    v_pc_two_inventory,'{items}',(v_pc_two_inventory->'items')||jsonb_build_array(v_ammo_stack),true
  );
  v_pc_two_sheet:=jsonb_set(v_pc_two_sheet,'{inventoryState}',v_pc_two_inventory,true);
  UPDATE public.dnd_players SET character=v_pc_two_sheet WHERE id=v_pc_two AND room_id=v_room;
  UPDATE gm_s02.bindings SET approved_sheet=v_pc_two_sheet
   WHERE room_id=v_room AND member_id=v_pc_two AND approved_revision=revision;
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=v_pc_two_sheet,
         resource_snapshot=jsonb_set(resource_snapshot,'{inventoryState}',v_pc_two_inventory,true),
         updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;

  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm',
    'Yanlış mühimmatla tekrar saldır. '||v_marker,'party');
  v_caught:=false;
  BEGIN
    PERFORM public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_ATTACK_AMMUNITION_TYPE_MISMATCH';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_ATTACK_WITH_INCOMPATIBLE_AMMUNITION_ACCEPTED'; END IF;

  -- Replace the arrow stack with crossbow bolts, preserving the same equipped
  -- weapon instance and current approved sheet revision.
  v_ammo_stack:=jsonb_build_object(
    'instanceId','ammo-crossbow-bolts-pc2',
    'catalogId','phb:crossbow-bolts-20',
    'name','Arbalet Oku (20)',
    'quantity',20,
    'equippedSlot','',
    'snapshot',jsonb_build_object(
      'id','phb:crossbow-bolts-20','name','Arbalet Oku (20)','category','ammunition',
      'weaponSourceName','Crossbow Bolts (20)','weight',1.5,'effects',jsonb_build_object()
    )
  );
  v_pc_two_inventory:=jsonb_set(
    v_pc_two_inventory,'{items}',
    (SELECT jsonb_agg(x.value ORDER BY x.ordinality)
       FROM jsonb_array_elements(v_pc_two_inventory->'items') WITH ORDINALITY x(value,ordinality)
      WHERE coalesce(x.value->>'instanceId','')<>'ammo-arrows-pc2')
      ||jsonb_build_array(v_ammo_stack),
    true
  );
  v_pc_two_sheet:=jsonb_set(v_pc_two_sheet,'{inventoryState}',v_pc_two_inventory,true);
  UPDATE public.dnd_players SET character=v_pc_two_sheet WHERE id=v_pc_two AND room_id=v_room;
  UPDATE gm_s02.bindings SET approved_sheet=v_pc_two_sheet
   WHERE room_id=v_room AND member_id=v_pc_two AND approved_revision=revision;
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=v_pc_two_sheet,
         resource_snapshot=jsonb_set(resource_snapshot,'{inventoryState}',v_pc_two_inventory,true),
         updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;

  -- A valid heavy-weapon attack is rolled at normal mode: GM advantage and
  -- Heavy-property disadvantage cancel. The receipt binds the exact bolt stack.
  FOR v_attempt IN 1..8 LOOP
    SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
    INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
    VALUES(v_room,v_room_row.turn_no-1,NULL,'gm',
      'Ağır Arbalet ile geçerli saldırı. '||v_marker,'party');
    v_result:=public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
    IF v_result->'result'->>'natural'<>'20' THEN EXIT; END IF;
  END LOOP;
  IF v_result->'result'->>'roll_kind'<>'weapon_attack'
     OR v_result->'result'->>'hit'<>'false'
     OR v_result->'result'->>'weapon_rule_disadvantage'<>'true'
     OR v_result->'result'->>'wielder_size'<>'small'
     OR v_result->'result'->>'mode'<>'normal'
     OR jsonb_array_length(v_result->'result'->'dice')<>1
     OR v_result->'result'->>'ammunition_required'<>'true'
     OR v_result->'result'->>'ammunition_instance_id'<>'ammo-crossbow-bolts-pc2' THEN
    RAISE EXCEPTION 'S02_HEAVY_WEAPON_AMMO_RECEIPT_INVALID: %',v_result;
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
     OR v_apply_result->>'attack_outcome'<>'miss'
     OR v_apply_result->'ammunition_consumed'->>'instance_id'<>'ammo-crossbow-bolts-pc2'
     OR (v_apply_result->'ammunition_consumed'->>'quantity_consumed')::integer<>1 THEN
    RAISE EXCEPTION 'V5_AMMUNITION_COMMIT_NOT_ATOMIC: %',v_apply_result;
  END IF;

  SELECT (item.value->>'quantity')::integer INTO v_ammo_count
    FROM public.dnd_players p,
         jsonb_array_elements(p.character #> '{inventoryState,items}') item(value)
   WHERE p.id=v_pc_two AND item.value->>'instanceId'='ammo-crossbow-bolts-pc2';
  IF v_ammo_count IS DISTINCT FROM 19 THEN RAISE EXCEPTION 'V5_PLAYER_AMMO_NOT_DECREMENTED_ONCE: %',v_ammo_count; END IF;
  SELECT (item.value->>'quantity')::integer INTO v_ammo_count
    FROM gm_s02.bindings b,
         jsonb_array_elements(b.approved_sheet #> '{inventoryState,items}') item(value)
   WHERE b.room_id=v_room AND b.member_id=v_pc_two
     AND item.value->>'instanceId'='ammo-crossbow-bolts-pc2';
  IF v_ammo_count IS DISTINCT FROM 19 THEN RAISE EXCEPTION 'V5_APPROVED_SHEET_AMMO_NOT_DECREMENTED_ONCE: %',v_ammo_count; END IF;
  SELECT (item.value->>'quantity')::integer INTO v_ammo_count
    FROM gm_combat.combatant_states c,
         jsonb_array_elements(c.sheet_snapshot #> '{inventoryState,items}') item(value)
   WHERE c.room_id=v_room AND c.encounter_id=v_encounter.encounter_id
     AND c.actor_id=v_pc_two::text AND item.value->>'instanceId'='ammo-crossbow-bolts-pc2';
  IF v_ammo_count IS DISTINCT FROM 19 THEN RAISE EXCEPTION 'V5_COMBAT_SHEET_AMMO_NOT_DECREMENTED_ONCE: %',v_ammo_count; END IF;
  SELECT (item.value->>'quantity')::integer INTO v_ammo_count
    FROM gm_combat.combatant_states c,
         jsonb_array_elements(c.resource_snapshot #> '{inventoryState,items}') item(value)
   WHERE c.room_id=v_room AND c.encounter_id=v_encounter.encounter_id
     AND c.actor_id=v_pc_two::text AND item.value->>'instanceId'='ammo-crossbow-bolts-pc2';
  IF v_ammo_count IS DISTINCT FROM 19 THEN RAISE EXCEPTION 'V5_RESOURCE_SNAPSHOT_AMMO_NOT_DECREMENTED_ONCE: %',v_ammo_count; END IF;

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
END;
$weapon_attack$;
