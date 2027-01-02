-- D&D 5e 2014 College of Valor: Combat Inspiration acceptance.
-- Tests both damage bonus and defensive AC reaction through live S-02 receipts
-- and the V5 Combat Owner; no client-supplied result is trusted.
DO $bard_combat_inspiration$
DECLARE
  v_room_id uuid := '16000000-0000-4000-8000-000000000001';
  v_player_one uuid := '16400000-0000-4000-8000-000000000001';
  v_player_two uuid := '16400000-0000-4000-8000-000000000002';
  v_user_one uuid := '71000000-0000-4000-8000-000000000001';
  v_user_two uuid := '71000000-0000-4000-8000-000000000002';
  v_room_code text;
  v_invite_key text;
  v_turn_no integer;
  v_encounter uuid;
  v_encounter_row gm_combat.encounters%ROWTYPE;
  v_player_one_sheet jsonb;
  v_bard_sheet jsonb;
  v_inventory jsonb;
  v_binding_revision bigint;
  v_grant jsonb;
  v_attack jsonb;
  v_inspiration jsonb;
  v_duplicate jsonb;
  v_apply jsonb;
  v_receipt uuid;
  v_seed double precision;
  v_natural integer;
  v_modifier integer;
  v_total integer;
  v_attempt integer;
  v_bonus integer;
  v_damage_before integer;
  v_damage_after integer;
  v_hp_before integer;
  v_hp_after integer;
  v_ac_before integer;
  v_reaction_available boolean;
BEGIN
  IF to_regprocedure('public.s02_bard_combat_inspiration_v1(text,text,uuid,text,uuid)') IS NULL
     OR to_regclass('gm_s02.bard_combat_inspiration_receipts_2014') IS NULL
     OR to_regprocedure('gm_s02.bard_is_college_of_valor_2014(jsonb)') IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_RPC_SURFACE_MISSING';
  END IF;

  SELECT room_code,invite_key,turn_no
    INTO v_room_code,v_invite_key,v_turn_no
    FROM public.dnd_rooms WHERE id=v_room_id;
  SELECT * INTO v_encounter_row
    FROM gm_combat.encounters
   WHERE room_id=v_room_id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC,created_at DESC LIMIT 1;
  IF v_room_code IS NULL OR v_encounter_row.encounter_id IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_ACTIVE_FIXTURE_MISSING';
  END IF;
  v_encounter:=v_encounter_row.encounter_id;

  SELECT character INTO v_player_one_sheet
    FROM public.dnd_players
   WHERE id=v_player_one AND room_id=v_room_id AND role='player';
  v_inventory:=v_player_one_sheet->'inventoryState';
  IF jsonb_typeof(v_inventory->'items') IS DISTINCT FROM 'array'
     OR NOT EXISTS (
       SELECT 1 FROM jsonb_array_elements(v_inventory->'items') item(value)
        WHERE coalesce(item.value->>'instanceId',item.value->>'instance_id')='weapon-greatsword-001'
          AND item.value->>'equippedSlot'='mainHand'
     ) THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_GREAT SWORD_FIXTURE_MISSING';
  END IF;

  -- Promote the approved level-5 Bard fixture to College of Valor and equip
  -- the canonical Greatsword so its attack proficiency is proven server-side.
  SELECT character INTO v_bard_sheet
    FROM public.dnd_players
   WHERE id=v_player_two AND room_id=v_room_id AND role='player';
  v_bard_sheet:=coalesce(v_bard_sheet,'{}'::jsonb)
    ||jsonb_build_object(
      'class','Bard','level','5','subclass','valor','size','Medium',
      'abilityScores',coalesce(v_bard_sheet->'abilityScores','{}'::jsonb)
        ||jsonb_build_object('str',10,'dex',14,'cha',16),
      'inventoryState',v_inventory,
      'weaponProficiencies','[]'::jsonb,
      'classWeaponProficiencies','[]'::jsonb
    );
  UPDATE public.dnd_players
     SET character=v_bard_sheet
   WHERE id=v_player_two AND room_id=v_room_id AND role='player';
  UPDATE gm_s02.bindings
     SET approved_sheet=v_bard_sheet
   WHERE room_id=v_room_id AND member_id=v_player_two;
  SELECT revision INTO v_binding_revision
    FROM gm_s02.bindings
   WHERE room_id=v_room_id AND member_id=v_player_two
     AND approved_sheet IS NOT NULL AND approved_revision=revision;
  IF v_binding_revision IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_VALOR_APPROVAL_INVALID';
  END IF;
  IF NOT gm_s02.bard_is_college_of_valor_2014(v_bard_sheet) THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_VALOR_SUBCLASS_INVALID';
  END IF;

  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=v_bard_sheet,
         source_revision=v_binding_revision,
         conditions='[]'::jsonb,
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter
     AND actor_id=v_player_two::text AND actor_type='player';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_BARD_COMBATANT_MISSING';
  END IF;

  INSERT INTO gm_s02.class_feature_resources(
    room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,source_revision
  ) VALUES (
    v_room_id,v_player_two,'bardic_inspiration',3,3,'short_or_long_rest',v_binding_revision
  )
  ON CONFLICT (room_id,member_id,feature_key) DO UPDATE
    SET maximum_uses=3,uses_remaining=3,reset_kind='short_or_long_rest',
        source_revision=EXCLUDED.source_revision,updated_at=clock_timestamp();

  UPDATE gm_s02.bardic_inspiration_effects_2014
     SET status='expired'
   WHERE room_id=v_room_id AND target_member_id=v_player_one AND status='active';

  -- First grant: the die recipient spends it on their own hit damage roll.
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(initiative_state,'{current_actor_id}',to_jsonb(v_player_two::text)),
         updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter;
  UPDATE gm_combat.turn_economy
     SET turn_id=gen_random_uuid(),actor_id=v_player_two::text,
         action_used=false,bonus_action_used=false,reaction_used=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claims','{"role":"authenticated","is_anonymous":false}',true);
  v_grant:=public.s02_bardic_inspiration_grant_v1(
    v_room_code,v_invite_key,v_player_one,
    'b4100000-0000-4000-8000-000000000001'
  );
  IF v_grant->>'status'<>'committed'
     OR v_grant->'result'->>'die'<>'d8' THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_DAMAGE_GRANT_FAILED: %',v_grant;
  END IF;

  -- Player one's attack turn; the test fixture sets the target AC low enough
  -- that every natural roll other than 1 hits.
  UPDATE gm_combat.combatant_states
     SET armor_class=1,state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter
     AND actor_id=v_player_two::text;
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(initiative_state,'{current_actor_id}',to_jsonb(v_player_one::text)),
         updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter;
  UPDATE gm_combat.turn_economy
     SET turn_id=gen_random_uuid(),actor_id=v_player_one::text,
         action_used=false,bonus_action_used=false,reaction_used=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter AND actor_id=v_player_one::text;
  PERFORM set_config('request.jwt.claim.sub',v_user_one::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claims','{"role":"authenticated","is_anonymous":false}',true);

  v_natural:=0;
  FOR v_attempt IN 1..400 LOOP
    v_seed:=-0.99+((v_attempt-1)*0.0049);
    BEGIN
      PERFORM setseed(v_seed);
      INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
      VALUES(v_room_id,v_turn_no-1,NULL,'gm',
        'Cesaret Esini hasar testi.'||E'\n'||
        '[[SALDIRI_ISTEGI:'||v_player_one::text||':'||v_player_two::text||
        ':weapon-greatsword-001:normal]]','party');
      v_attack:=public.s02_roll_gm_weapon_attack_v1(v_room_code,v_invite_key,0);
      v_natural:=(v_attack->'result'->>'natural')::integer;
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='rollback Valor damage seed trial';
    EXCEPTION WHEN SQLSTATE 'PZ001' THEN
      NULL;
    END;
    EXIT WHEN v_natural BETWEEN 2 AND 19;
  END LOOP;
  IF v_natural NOT BETWEEN 2 AND 19 THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_DAMAGE_SEED_NOT_FOUND';
  END IF;
  PERFORM setseed(v_seed);
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room_id,v_turn_no-1,NULL,'gm',
    'Cesaret Esini hasar testi.'||E'\n'||
    '[[SALDIRI_ISTEGI:'||v_player_one::text||':'||v_player_two::text||
    ':weapon-greatsword-001:normal]]','party');
  v_attack:=public.s02_roll_gm_weapon_attack_v1(v_room_code,v_invite_key,0);
  v_receipt:=(v_attack->>'receipt_id')::uuid;
  IF v_receipt IS NULL OR v_attack->'result'->>'hit'<>'true' THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_DAMAGE_ATTACK_NOT_HIT: %',v_attack;
  END IF;
  v_damage_before:=(v_attack->'result'->>'damage_total')::integer;
  SELECT hit_points INTO v_hp_before
    FROM gm_combat.combatant_states
   WHERE room_id=v_room_id AND encounter_id=v_encounter AND actor_id=v_player_two::text;

  v_inspiration:=public.s02_bard_combat_inspiration_v1(
    v_room_code,v_invite_key,v_receipt,'weapon_damage',
    'b4200000-0000-4000-8000-000000000001'
  );
  v_bonus:=(v_inspiration->>'bonus')::integer;
  IF v_inspiration->>'status'<>'committed'
     OR v_bonus NOT BETWEEN 1 AND 8
     OR v_inspiration->>'reaction_spent'<>'false'
     OR (v_inspiration->'result'->>'damage_total')::integer<>v_damage_before+v_bonus
     OR (SELECT result->>'damage_total' FROM gm_s02.receipts WHERE id=v_receipt)
          <>(v_damage_before+v_bonus)::text
     OR (SELECT rpc_result #>> '{result,damage_total}' FROM gm_s02.roll_requests
          WHERE room_id=v_room_id AND member_id=v_player_one
            AND rpc_result->>'receipt_id'=v_receipt::text)<>(v_damage_before+v_bonus)::text THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_DAMAGE_BONUS_NOT_COMMITTED: %',v_inspiration;
  END IF;
  IF NOT (SELECT reaction_available FROM gm_combat.combatant_reaction_states
           WHERE room_id=v_room_id AND encounter_id=v_encounter AND actor_id=v_player_one::text) THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_DAMAGE_WRONGLY_SPENT_REACTION';
  END IF;
  v_duplicate:=public.s02_bard_combat_inspiration_v1(
    v_room_code,v_invite_key,v_receipt,'weapon_damage',
    'b4200000-0000-4000-8000-000000000001'
  );
  IF v_duplicate->>'status'<>'duplicate'
     OR v_duplicate->>'bonus'<>v_inspiration->>'bonus'
     OR v_duplicate->'result'->>'damage_total'<>v_inspiration->'result'->>'damage_total' THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_DAMAGE_REPLAY_INVALID: %',v_duplicate;
  END IF;

  SELECT * INTO v_encounter_row
    FROM gm_combat.encounters WHERE room_id=v_room_id AND encounter_id=v_encounter;
  v_apply:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room_id,v_encounter_row.world_id,v_encounter_row.campaign_id,
    v_encounter_row.encounter_id,v_encounter_row.revision,
    v_user_one,v_player_one,
    '65000000-0000-4000-8000-000000000041',
    '66000000-0000-4000-8000-000000000041',
    '67000000-0000-4000-8000-000000000041',
    'valor-damage:'||v_receipt::text,
    'sha256:'||repeat('a',64),v_receipt
  );
  IF v_apply->>'status'<>'committed'
     OR v_apply->>'attack_outcome'<>'hit'
     OR v_apply->'combat_result'->>'status'<>'committed' THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_DAMAGE_OWNER_REJECTED: %',v_apply;
  END IF;
  SELECT hit_points INTO v_hp_after
    FROM gm_combat.combatant_states
   WHERE room_id=v_room_id AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  IF v_hp_after<>greatest(0,v_hp_before-v_damage_before-v_bonus) THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_DAMAGE_NOT_APPLIED: before=% damage=% bonus=% after=%',
      v_hp_before,v_damage_before,v_bonus,v_hp_after;
  END IF;

  -- Second grant: the same die recipient may spend the die defensively when
  -- the Valor Bard hits them; the die adds to AC and consumes one reaction.
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(initiative_state,'{current_actor_id}',to_jsonb(v_player_two::text)),
         updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter;
  UPDATE gm_combat.turn_economy
     SET turn_id=gen_random_uuid(),actor_id=v_player_two::text,
         action_used=false,bonus_action_used=false,reaction_used=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claims','{"role":"authenticated","is_anonymous":false}',true);
  v_grant:=public.s02_bardic_inspiration_grant_v1(
    v_room_code,v_invite_key,v_player_one,
    'b4100000-0000-4000-8000-000000000002'
  );
  IF v_grant->>'status'<>'committed' THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_AC_GRANT_FAILED: %',v_grant;
  END IF;

  -- The Bard's Valor proficiency must authorize the martial Greatsword without
  -- any explicit weapon-proficiency override in the approved character sheet.
  UPDATE gm_combat.combatant_states
     SET armor_class=10,state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter
     AND actor_id=v_player_one::text;
  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=true,last_spent_at=NULL,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter AND actor_id=v_player_one::text;
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(initiative_state,'{current_actor_id}',to_jsonb(v_player_two::text)),
         updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter;
  UPDATE gm_combat.turn_economy
     SET turn_id=gen_random_uuid(),actor_id=v_player_two::text,
         action_used=false,bonus_action_used=true,reaction_used=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter AND actor_id=v_player_two::text;

  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claims','{"role":"authenticated","is_anonymous":false}',true);
  v_natural:=0;
  FOR v_attempt IN 1..400 LOOP
    v_seed:=-0.99+((v_attempt-1)*0.0049);
    BEGIN
      PERFORM setseed(v_seed);
      INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
      VALUES(v_room_id,v_turn_no-1,NULL,'gm',
        'Cesaret Esini savunma testi.'||E'\n'||
        '[[SALDIRI_ISTEGI:'||v_player_two::text||':'||v_player_one::text||
        ':weapon-greatsword-001:normal]]','party');
      v_attack:=public.s02_roll_gm_weapon_attack_v1(v_room_code,v_invite_key,0);
      v_natural:=(v_attack->'result'->>'natural')::integer;
      v_modifier:=(v_attack->'result'->>'modifier')::integer;
      v_total:=(v_attack->'result'->>'total')::integer;
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='rollback Valor AC seed trial';
    EXCEPTION WHEN SQLSTATE 'PZ001' THEN
      NULL;
    END;
    EXIT WHEN v_natural BETWEEN 2 AND 19 AND v_modifier=3;
  END LOOP;
  IF v_natural NOT BETWEEN 2 AND 19 OR v_modifier<>3 OR v_total<>v_natural+3 THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_VALOR_MARTIAL_PROFICIENCY_INVALID: natural=% mod=% total=%',
      v_natural,v_modifier,v_total;
  END IF;

  -- Set the defender's AC to the exact attack total. The incoming roll hits
  -- before Inspiration, then the die's +1..+8 AC turns it into a miss.
  UPDATE gm_combat.combatant_states
     SET armor_class=v_total,state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter AND actor_id=v_player_one::text;
  PERFORM setseed(v_seed);
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room_id,v_turn_no-1,NULL,'gm',
    'Cesaret Esini savunma testi.'||E'\n'||
    '[[SALDIRI_ISTEGI:'||v_player_two::text||':'||v_player_one::text||
    ':weapon-greatsword-001:normal]]','party');
  v_attack:=public.s02_roll_gm_weapon_attack_v1(v_room_code,v_invite_key,0);
  v_receipt:=(v_attack->>'receipt_id')::uuid;
  IF v_receipt IS NULL
     OR v_attack->'result'->>'hit'<>'true'
     OR (v_attack->'result'->>'total')::integer<>(v_attack->'result'->>'target_ac')::integer
     OR v_attack->'result'->>'proficient'<>'true'
     OR (v_attack->'result'->>'proficiency_bonus')::integer<>3 THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_VALOR_ATTACK_INVALID: %',v_attack;
  END IF;
  v_ac_before:=(v_attack->'result'->>'target_ac')::integer;
  SELECT hit_points INTO v_hp_before
    FROM gm_combat.combatant_states
   WHERE room_id=v_room_id AND encounter_id=v_encounter AND actor_id=v_player_one::text;

  PERFORM set_config('request.jwt.claim.sub',v_user_one::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claims','{"role":"authenticated","is_anonymous":false}',true);
  v_inspiration:=public.s02_bard_combat_inspiration_v1(
    v_room_code,v_invite_key,v_receipt,'armor_class',
    'b4200000-0000-4000-8000-000000000002'
  );
  v_bonus:=(v_inspiration->>'bonus')::integer;
  IF v_inspiration->>'status'<>'committed'
     OR v_bonus NOT BETWEEN 1 AND 8
     OR v_inspiration->>'reaction_spent'<>'true'
     OR (v_inspiration->'result'->>'target_ac')::integer<>v_ac_before+v_bonus
     OR v_inspiration->'result'->>'hit'<>'false'
     OR v_inspiration->'result'->>'damage_total'<>'0'
     OR jsonb_array_length(v_inspiration->'result'->'damage_dice')<>0 THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_AC_REDUCTION_NOT_COMMITTED: %',v_inspiration;
  END IF;
  IF (SELECT reaction_available FROM gm_combat.combatant_reaction_states
       WHERE room_id=v_room_id AND encounter_id=v_encounter AND actor_id=v_player_one::text) THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_REACTION_NOT_SPENT';
  END IF;
  v_duplicate:=public.s02_bard_combat_inspiration_v1(
    v_room_code,v_invite_key,v_receipt,'armor_class',
    'b4200000-0000-4000-8000-000000000002'
  );
  IF v_duplicate->>'status'<>'duplicate'
     OR v_duplicate->>'bonus'<>v_inspiration->>'bonus'
     OR v_duplicate->'result'->>'target_ac'<>v_inspiration->'result'->>'target_ac' THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_AC_REPLAY_INVALID: %',v_duplicate;
  END IF;

  SELECT * INTO v_encounter_row
    FROM gm_combat.encounters WHERE room_id=v_room_id AND encounter_id=v_encounter;
  v_apply:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room_id,v_encounter_row.world_id,v_encounter_row.campaign_id,
    v_encounter_row.encounter_id,v_encounter_row.revision,
    v_user_two,v_player_two,
    '65000000-0000-4000-8000-000000000042',
    '66000000-0000-4000-8000-000000000042',
    '67000000-0000-4000-8000-000000000042',
    'valor-ac:'||v_receipt::text,
    'sha256:'||repeat('b',64),v_receipt
  );
  IF v_apply->>'status'<>'committed'
     OR v_apply->>'attack_outcome'<>'miss'
     OR v_apply->'combat_result'->>'status'<>'committed' THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_AC_OWNER_REJECTED: %',v_apply;
  END IF;
  SELECT hit_points INTO v_hp_after
    FROM gm_combat.combatant_states
   WHERE room_id=v_room_id AND encounter_id=v_encounter AND actor_id=v_player_one::text;
  IF v_hp_after<>v_hp_before THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_AC_DID_NOT_PREVENT_DAMAGE: before=% after=%',
      v_hp_before,v_hp_after;
  END IF;

  IF (SELECT count(*) FROM gm_s02.bard_combat_inspiration_receipts_2014
       WHERE room_id=v_room_id AND member_id=v_player_one)<>2 THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_RECEIPT_COUNT_INVALID';
  END IF;
END;
$bard_combat_inspiration$;
