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
  v_caught boolean;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_room_row public.dnd_rooms%ROWTYPE;
  v_hit boolean := false;
  v_attempt integer;
  v_target_hp_before integer;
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

  -- Weapon and class data were part of the initial GM-approved sheet before encounter seeding.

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

  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(initiative_state,'{current_actor_id}',to_jsonb(v_pc_one::text)),
         revision=revision+1,updated_at=clock_timestamp()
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
    'weapon-attack:'||v_result->>'receipt_id',
    'sha256:'||repeat('e',64),(v_result->>'receipt_id')::uuid
  );
  IF v_apply_result->>'status'<>'committed'
     OR v_apply_result->>'attack_outcome'<>'hit'
     OR v_apply_result->'attack_result'->>'receipt_id' IS NOT NULL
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
    'weapon-attack:'||v_result->>'receipt_id',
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
    'weapon-attack-second:'||v_result->>'receipt_id',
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
END;
$weapon_attack$;
