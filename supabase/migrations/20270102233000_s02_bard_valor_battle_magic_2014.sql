-- D&D 5e 2014 College of Valor Battle Magic.
-- A level-14 Valor Bard may make one weapon attack as a bonus action only
-- after the V5 spell owner has committed an action-time Bard spell this turn.
BEGIN;

-- Mirror the state field owned and set by the V5 Spell Cast Owner. In production
-- its turn-change reset trigger is installed by the atomic spell-cast migration.
ALTER TABLE gm_combat.turn_economy
  ADD COLUMN IF NOT EXISTS action_spell_cast boolean NOT NULL DEFAULT false;

CREATE OR REPLACE FUNCTION gm_s02.bard_has_valor_battle_magic_2014(p_character jsonb)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
SECURITY DEFINER
SET search_path=pg_catalog,gm_s02
AS $fn$
  SELECT gm_s02.bard_is_college_of_valor_2014(p_character)
     AND coalesce(p_character->>'level','') ~ '^[1-9][0-9]?$'
     AND (p_character->>'level')::integer>=14;
$fn$;

ALTER FUNCTION gm_s02.bard_has_valor_battle_magic_2014(jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.bard_has_valor_battle_magic_2014(jsonb)
  FROM PUBLIC,anon,authenticated,service_role;

-- The S-02 attack roll reads action_spell_cast from server-owned turn economy.
-- Clients never submit this flag or a Battle Magic source assertion.
DO $patch_bard_valor_battle_magic_attack_roll$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=replace(
    pg_get_functiondef('public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure),
    E'\r',''
  );

  v_old:=E'  v_two_weapon_fighting boolean:=false;';
  v_new:=v_old
    ||E'\n  v_turn_action_spell_cast boolean:=false;'
    ||E'\n  v_valor_battle_magic_attack boolean:=false;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_BATTLE_MAGIC_VARIABLE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'      attack_action_attacks_remaining,attack_action_attacks_total,attack_action_loading_weapon_ids,attack_action_weapon_instance_ids\n'
    ||E'    FROM gm_combat.turn_economy\n'
    ||E'    WHERE encounter_id=$1 AND room_id=$2 AND actor_id=$3 FOR UPDATE''\n'
    ||E'    INTO v_action_used,v_bonus_action_used,v_turn_two_weapon_attack_eligible,v_turn_attack_weapon_instance_id,\n'
    ||E'      v_turn_attack_action_attacks_remaining,v_turn_attack_action_attacks_total,\n'
    ||E'      v_turn_attack_action_loading_weapon_ids,v_turn_attack_action_weapon_instance_ids\n'
    ||E'    USING v_encounter.encounter_id,v_room.id,v_member::text;';
  v_new:=E'      attack_action_attacks_remaining,attack_action_attacks_total,attack_action_loading_weapon_ids,attack_action_weapon_instance_ids,action_spell_cast\n'
    ||E'    FROM gm_combat.turn_economy\n'
    ||E'    WHERE encounter_id=$1 AND room_id=$2 AND actor_id=$3 FOR UPDATE''\n'
    ||E'    INTO v_action_used,v_bonus_action_used,v_turn_two_weapon_attack_eligible,v_turn_attack_weapon_instance_id,\n'
    ||E'      v_turn_attack_action_attacks_remaining,v_turn_attack_action_attacks_total,\n'
    ||E'      v_turn_attack_action_loading_weapon_ids,v_turn_attack_action_weapon_instance_ids,v_turn_action_spell_cast\n'
    ||E'    USING v_encounter.encounter_id,v_room.id,v_member::text;';
  IF position(v_old IN v_definition)=0 THEN
    -- Current main also selects Sneak Attack usage and turn_id in this query.
    v_old:=E'      attack_action_attacks_remaining,attack_action_attacks_total,attack_action_loading_weapon_ids,attack_action_weapon_instance_ids,sneak_attack_used,turn_id\n'
      ||E'    FROM gm_combat.turn_economy\n'
      ||E'    WHERE encounter_id=$1 AND room_id=$2 AND actor_id=$3 FOR UPDATE''\n'
      ||E'    INTO v_action_used,v_bonus_action_used,v_turn_two_weapon_attack_eligible,v_turn_attack_weapon_instance_id,\n'
      ||E'      v_turn_attack_action_attacks_remaining,v_turn_attack_action_attacks_total,\n'
      ||E'      v_turn_attack_action_loading_weapon_ids,v_turn_attack_action_weapon_instance_ids,v_sneak_attack_used,v_turn_id\n'
      ||E'    USING v_encounter.encounter_id,v_room.id,v_member::text;';
    v_new:=E'      attack_action_attacks_remaining,attack_action_attacks_total,attack_action_loading_weapon_ids,attack_action_weapon_instance_ids,action_spell_cast,sneak_attack_used,turn_id\n'
      ||E'    FROM gm_combat.turn_economy\n'
      ||E'    WHERE encounter_id=$1 AND room_id=$2 AND actor_id=$3 FOR UPDATE''\n'
      ||E'    INTO v_action_used,v_bonus_action_used,v_turn_two_weapon_attack_eligible,v_turn_attack_weapon_instance_id,\n'
      ||E'      v_turn_attack_action_attacks_remaining,v_turn_attack_action_attacks_total,\n'
      ||E'      v_turn_attack_action_loading_weapon_ids,v_turn_attack_action_weapon_instance_ids,v_turn_action_spell_cast,v_sneak_attack_used,v_turn_id\n'
      ||E'    USING v_encounter.encounter_id,v_room.id,v_member::text;';
  END IF;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_BATTLE_MAGIC_TURN_QUERY_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'      IF v_turn_attack_action_attacks_remaining<1 THEN\n'
    ||E'        RAISE EXCEPTION ''S02_ATTACK_ACTION_ALREADY_USED'';\n'
    ||E'      END IF;';
  v_new:=E'      IF v_turn_attack_action_attacks_remaining<1 THEN\n'
    ||E'        IF v_turn_action_spell_cast AND NOT v_bonus_action_used\n'
    ||E'           AND gm_s02.bard_has_valor_battle_magic_2014(v_sheet) THEN\n'
    ||E'          v_bonus_action_attack:=true;\n'
    ||E'          v_valor_battle_magic_attack:=true;\n'
    ||E'        ELSE\n'
    ||E'          RAISE EXCEPTION ''S02_ATTACK_ACTION_ALREADY_USED'';\n'
    ||E'        END IF;\n'
    ||E'      END IF;';
  IF position(v_old IN v_definition)=0 THEN
    -- Current main also preserves Action Surge and checks the action flag.
    v_old:=E'    IF v_action_used AND v_turn_attack_action_attacks_remaining<1 AND NOT v_action_surge_available THEN\n'
      ||E'      RAISE EXCEPTION ''S02_ATTACK_ACTION_ALREADY_USED'';\n'
      ||E'    END IF;';
    v_new:=E'    IF v_action_used AND v_turn_attack_action_attacks_remaining<1 AND NOT v_action_surge_available THEN\n'
      ||E'      IF v_turn_action_spell_cast AND NOT v_bonus_action_used\n'
      ||E'         AND gm_s02.bard_has_valor_battle_magic_2014(v_sheet) THEN\n'
      ||E'        v_bonus_action_attack:=true;\n'
      ||E'        v_valor_battle_magic_attack:=true;\n'
      ||E'      ELSE\n'
      ||E'        RAISE EXCEPTION ''S02_ATTACK_ACTION_ALREADY_USED'';\n'
      ||E'      END IF;\n'
      ||E'    END IF;';
  END IF;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_BATTLE_MAGIC_BUDGET_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'    IF NOT v_turn_two_weapon_attack_eligible\n'
    ||E'       OR (v_turn_attack_weapon_instance_id IS NULL AND cardinality(coalesce(v_turn_attack_action_weapon_instance_ids,ARRAY[]::text[]))=0)\n'
    ||E'       OR v_turn_attack_weapon_instance_id=v_weapon_id\n'
    ||E'       OR v_weapon_id=ANY(coalesce(v_turn_attack_action_weapon_instance_ids,ARRAY[]::text[])) THEN\n'
    ||E'      RAISE EXCEPTION ''S02_ATTACK_TWO_WEAPON_BONUS_NOT_ELIGIBLE'';\n'
    ||E'    END IF;';
  v_new:=E'    IF NOT v_valor_battle_magic_attack AND (\n'
    ||E'       NOT v_turn_two_weapon_attack_eligible\n'
    ||E'       OR (v_turn_attack_weapon_instance_id IS NULL AND cardinality(coalesce(v_turn_attack_action_weapon_instance_ids,ARRAY[]::text[]))=0)\n'
    ||E'       OR v_turn_attack_weapon_instance_id=v_weapon_id\n'
    ||E'       OR v_weapon_id=ANY(coalesce(v_turn_attack_action_weapon_instance_ids,ARRAY[]::text[]))\n'
    ||E'    ) THEN\n'
    ||E'      RAISE EXCEPTION ''S02_ATTACK_TWO_WEAPON_BONUS_NOT_ELIGIBLE'';\n'
    ||E'    END IF;';
  IF position(v_old IN v_definition)=0 THEN
    -- Live main nests the two-weapon test inside the bonus-action branch.
    v_old:=E'      IF NOT v_turn_two_weapon_attack_eligible\n'
      ||E'         OR (v_turn_attack_weapon_instance_id IS NULL AND cardinality(coalesce(v_turn_attack_action_weapon_instance_ids,ARRAY[]::text[]))=0)\n'
      ||E'         OR v_turn_attack_weapon_instance_id=v_weapon_id\n'
      ||E'         OR v_weapon_id=ANY(coalesce(v_turn_attack_action_weapon_instance_ids,ARRAY[]::text[])) THEN\n'
      ||E'        RAISE EXCEPTION ''S02_ATTACK_TWO_WEAPON_BONUS_NOT_ELIGIBLE'';\n'
      ||E'      END IF;';
    v_new:=E'      IF NOT v_valor_battle_magic_attack AND (\n'
      ||E'         NOT v_turn_two_weapon_attack_eligible\n'
      ||E'         OR (v_turn_attack_weapon_instance_id IS NULL AND cardinality(coalesce(v_turn_attack_action_weapon_instance_ids,ARRAY[]::text[]))=0)\n'
      ||E'         OR v_turn_attack_weapon_instance_id=v_weapon_id\n'
      ||E'         OR v_weapon_id=ANY(coalesce(v_turn_attack_action_weapon_instance_ids,ARRAY[]::text[]))\n'
      ||E'      ) THEN\n'
      ||E'        RAISE EXCEPTION ''S02_ATTACK_TWO_WEAPON_BONUS_NOT_ELIGIBLE'';\n'
      ||E'      END IF;';
  END IF;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_BATTLE_MAGIC_TWF_GUARD_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF v_bonus_action_attack AND EXISTS (\n'
    ||E'    SELECT 1 FROM jsonb_array_elements(v_inventory->''items'') x(value)\n'
    ||E'     WHERE lower(coalesce(x.value->>''equippedSlot'',''''))=''shield''\n'
    ||E'       AND coalesce(x.value->>''quantity'',''1'') ~ ''^[0-9]+$''\n'
    ||E'       AND (x.value->>''quantity'')::integer>0\n'
    ||E'  ) THEN RAISE EXCEPTION ''S02_ATTACK_OFFHAND_SHIELD_CONFLICT''; END IF;';
  v_new:=E'  IF v_bonus_action_attack AND NOT v_valor_battle_magic_attack AND EXISTS (\n'
    ||E'    SELECT 1 FROM jsonb_array_elements(v_inventory->''items'') x(value)\n'
    ||E'     WHERE lower(coalesce(x.value->>''equippedSlot'',''''))=''shield''\n'
    ||E'       AND coalesce(x.value->>''quantity'',''1'') ~ ''^[0-9]+$''\n'
    ||E'       AND (x.value->>''quantity'')::integer>0\n'
    ||E'  ) THEN RAISE EXCEPTION ''S02_ATTACK_OFFHAND_SHIELD_CONFLICT''; END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_BATTLE_MAGIC_SHIELD_GUARD_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  v_damage_flat:=CASE WHEN v_bonus_action_attack AND NOT v_two_weapon_fighting';
  v_new:=E'  v_damage_flat:=CASE WHEN v_bonus_action_attack AND NOT v_valor_battle_magic_attack AND NOT v_two_weapon_fighting';
  IF position(v_old IN v_definition)=0 THEN
    -- Current main has the full weapon modifier calculation in a multiline
    -- CASE; preserve the unarmed and two-weapon branches and exempt only
    -- the Valor Battle Magic bonus-action attack from the off-hand penalty.
    v_old:=E'      WHEN v_bonus_action_attack AND NOT v_unarmed_strike AND NOT v_two_weapon_fighting\n';
    v_new:=E'      WHEN v_bonus_action_attack AND NOT v_valor_battle_magic_attack AND NOT v_unarmed_strike AND NOT v_two_weapon_fighting\n';
  END IF;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_BATTLE_MAGIC_DAMAGE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'      ''weapon_loading'',CASE WHEN v_bonus_action_attack THEN false ELSE v_weapon_loading END\n'
    ||E'    ),true);';
  v_new:=E'      ''weapon_loading'',CASE WHEN v_bonus_action_attack THEN false ELSE v_weapon_loading END,\n'
    ||E'      ''bonus_action_attack_source'',CASE WHEN v_valor_battle_magic_attack THEN ''valor_battle_magic'' WHEN v_bonus_action_attack THEN ''two_weapon'' ELSE NULL END\n'
    ||E'    ),true);';
  IF position(v_old IN v_definition)=0 THEN
    -- Live main extends this result object with AC and cover metadata after
    -- weapon_loading; append the Bard source without replacing those fields.
    v_old:=E'      ''weapon_loading'',CASE WHEN v_bonus_action_attack THEN false ELSE v_weapon_loading END,\n';
    v_new:=v_old
      ||E'      ''bonus_action_attack_source'',CASE WHEN v_valor_battle_magic_attack THEN ''valor_battle_magic'' WHEN v_bonus_action_attack THEN ''two_weapon'' ELSE NULL END,\n';
  END IF;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_BATTLE_MAGIC_RECEIPT_METADATA_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_bard_valor_battle_magic_attack_roll$;

-- Combat Owner rechecks the Valor subclass, level, committed action spell and
-- unused bonus action in the same transaction that consumes the attack receipt.
DO $patch_bard_valor_battle_magic_combat_owner$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=replace(
    pg_get_functiondef('gm_combat.consume_attack_action_before_receipt_apply_v1()'::regprocedure),
    E'\r',''
  );
  v_definition:=replace(
    v_definition,
    'SET search_path=pg_catalog,gm_combat',
    'SET search_path=pg_catalog,gm_combat,gm_s02'
  );

  v_old:=E'  v_weapon_instance_id text;';
  v_new:=v_old||E'\n  v_approved_sheet jsonb;\n  v_bonus_action_attack_source text;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'V5_BARD_BATTLE_MAGIC_TRIGGER_VARIABLE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF v_bonus_action_attack THEN\n'
    ||E'    IF NOT v_turn.action_used\n'
    ||E'       OR v_turn.bonus_action_used\n'
    ||E'       OR NOT v_turn.two_weapon_attack_eligible\n'
    ||E'       OR (\n'
    ||E'         v_turn.attack_action_weapon_instance_id IS NULL\n'
    ||E'         AND cardinality(v_weapon_ids)=0\n'
    ||E'       )\n'
    ||E'       OR v_weapon_instance_id IS NULL\n'
    ||E'       OR v_weapon_instance_id=v_turn.attack_action_weapon_instance_id\n'
    ||E'       OR v_weapon_instance_id=ANY(v_weapon_ids)\n'
    ||E'       OR v_two_weapon_eligible THEN\n'
    ||E'      RAISE EXCEPTION ''V5_TWO_WEAPON_BONUS_ACTION_NOT_ELIGIBLE'';\n'
    ||E'    END IF;\n'
    ||E'    UPDATE gm_combat.turn_economy\n'
    ||E'       SET bonus_action_used=true,revision=revision+1,updated_at=clock_timestamp()\n'
    ||E'     WHERE encounter_id=v_encounter_id AND room_id=NEW.room_id;\n';
  v_new:=E'  IF v_bonus_action_attack THEN\n'
    ||E'    v_bonus_action_attack_source:=coalesce(NEW.result->>''bonus_action_attack_source'',''two_weapon'');\n'
    ||E'    IF v_bonus_action_attack_source=''valor_battle_magic'' THEN\n'
    ||E'      SELECT approved_sheet INTO v_approved_sheet\n'
    ||E'        FROM gm_s02.bindings\n'
    ||E'       WHERE room_id=NEW.room_id AND member_id=NEW.member_id\n'
    ||E'         AND approved_sheet IS NOT NULL AND approved_revision=revision\n'
    ||E'       FOR SHARE;\n'
    ||E'      IF NOT FOUND OR NOT v_turn.action_used OR NOT v_turn.action_spell_cast\n'
    ||E'         OR v_turn.bonus_action_used\n'
    ||E'         OR NOT gm_s02.bard_has_valor_battle_magic_2014(v_approved_sheet)\n'
    ||E'         OR v_weapon_instance_id IS NULL OR v_two_weapon_eligible THEN\n'
    ||E'        RAISE EXCEPTION ''V5_VALOR_BATTLE_MAGIC_NOT_ELIGIBLE'';\n'
    ||E'      END IF;\n'
    ||E'    ELSE\n'
    ||E'      IF v_bonus_action_attack_source NOT IN (''two_weapon'','''')\n'
    ||E'         OR NOT v_turn.action_used\n'
    ||E'         OR v_turn.bonus_action_used\n'
    ||E'         OR NOT v_turn.two_weapon_attack_eligible\n'
    ||E'         OR (v_turn.attack_action_weapon_instance_id IS NULL AND cardinality(v_weapon_ids)=0)\n'
    ||E'         OR v_weapon_instance_id IS NULL\n'
    ||E'         OR v_weapon_instance_id=v_turn.attack_action_weapon_instance_id\n'
    ||E'         OR v_weapon_instance_id=ANY(v_weapon_ids)\n'
    ||E'         OR v_two_weapon_eligible THEN\n'
    ||E'        RAISE EXCEPTION ''V5_TWO_WEAPON_BONUS_ACTION_NOT_ELIGIBLE'';\n'
    ||E'      END IF;\n'
    ||E'    END IF;\n'
    ||E'    UPDATE gm_combat.turn_economy\n'
    ||E'       SET bonus_action_used=true,revision=revision+1,updated_at=clock_timestamp()\n'
    ||E'     WHERE encounter_id=v_encounter_id AND room_id=NEW.room_id;\n';
  IF position(v_old IN v_definition)=0 THEN
    -- Current Combat Owner has a separate Monk unarmed-bonus branch.
    -- Authorize Valor Battle Magic in an early, isolated branch and leave
    -- the existing Monk and two-weapon checks completely intact.
    v_old:=E'  IF v_bonus_action_attack THEN\n'
      ||E'    IF v_monk_bonus_unarmed THEN\n';
    v_new:=E'  IF v_bonus_action_attack AND coalesce(NEW.result->>''bonus_action_attack_source'','''')=''valor_battle_magic'' THEN\n'
      ||E'    SELECT approved_sheet INTO v_approved_sheet\n'
      ||E'      FROM gm_s02.bindings\n'
      ||E'     WHERE room_id=NEW.room_id AND member_id=NEW.member_id\n'
      ||E'       AND approved_sheet IS NOT NULL AND approved_revision=revision\n'
      ||E'     FOR SHARE;\n'
      ||E'    IF NOT FOUND OR NOT v_turn.action_used OR NOT v_turn.action_spell_cast\n'
      ||E'       OR v_turn.bonus_action_used\n'
      ||E'       OR NOT gm_s02.bard_has_valor_battle_magic_2014(v_approved_sheet)\n'
      ||E'       OR v_weapon_instance_id IS NULL OR v_two_weapon_eligible THEN\n'
      ||E'      RAISE EXCEPTION ''V5_VALOR_BATTLE_MAGIC_NOT_ELIGIBLE'';\n'
      ||E'    END IF;\n'
      ||E'    UPDATE gm_combat.turn_economy\n'
      ||E'       SET bonus_action_used=true,revision=revision+1,updated_at=clock_timestamp()\n'
      ||E'     WHERE encounter_id=v_encounter_id AND room_id=NEW.room_id;\n'
      ||E'    RETURN NEW;\n'
      ||E'  END IF;\n\n'
      ||E'  IF v_bonus_action_attack THEN\n'
      ||E'    IF v_monk_bonus_unarmed THEN\n';
  END IF;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'V5_BARD_BATTLE_MAGIC_TRIGGER_BRANCH_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_bard_valor_battle_magic_combat_owner$;

-- The shared Extra Attack patch contains a second, general action-budget guard
-- after slot classification. Mirror the same server-owned Battle Magic check
-- there as well, otherwise the legacy guard would reject the valid bonus attack.
DO $patch_bard_valor_battle_magic_second_attack_guard$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=replace(
    pg_get_functiondef('public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure),
    E'\r',''
  );

  v_old:=E'  ELSE\n'
    ||E'    IF v_action_used AND v_turn_attack_action_attacks_remaining<1 THEN\n'
    ||E'      RAISE EXCEPTION ''S02_ATTACK_ACTION_ALREADY_USED'';\n'
    ||E'    END IF;\n'
    ||E'  END IF;';
  v_new:=E'  ELSE\n'
    ||E'    IF v_action_used AND v_turn_attack_action_attacks_remaining<1 THEN\n'
    ||E'      IF v_turn_action_spell_cast AND NOT v_bonus_action_used\n'
    ||E'         AND gm_s02.bard_has_valor_battle_magic_2014(v_sheet) THEN\n'
    ||E'        v_bonus_action_attack:=true;\n'
    ||E'        v_valor_battle_magic_attack:=true;\n'
    ||E'      ELSE\n'
    ||E'        RAISE EXCEPTION ''S02_ATTACK_ACTION_ALREADY_USED'';\n'
    ||E'      END IF;\n'
    ||E'    END IF;\n'
    ||E'  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    -- Live main also exempts an already-authorized Fighter Action Surge.
    v_old:=E'  ELSE\n'
      ||E'    IF v_action_used AND v_turn_attack_action_attacks_remaining<1 AND NOT v_action_surge_available THEN\n'
      ||E'      RAISE EXCEPTION ''S02_ATTACK_ACTION_ALREADY_USED'';\n'
      ||E'    END IF;\n'
      ||E'  END IF;';
    v_new:=E'  ELSE\n'
      ||E'    IF v_action_used AND v_turn_attack_action_attacks_remaining<1 AND NOT v_action_surge_available THEN\n'
      ||E'      IF v_turn_action_spell_cast AND NOT v_bonus_action_used\n'
      ||E'         AND gm_s02.bard_has_valor_battle_magic_2014(v_sheet) THEN\n'
      ||E'        v_bonus_action_attack:=true;\n'
      ||E'        v_valor_battle_magic_attack:=true;\n'
      ||E'      ELSE\n'
      ||E'        RAISE EXCEPTION ''S02_ATTACK_ACTION_ALREADY_USED'';\n'
      ||E'      END IF;\n'
      ||E'    END IF;\n'
      ||E'  END IF;';
  END IF;
  IF position(v_old IN v_definition)=0 THEN
    -- The live-source compatibility branch above may already have patched
    -- this exact shared action-budget guard. Accept only that explicit
    -- Battle Magic flag+spell-cast gate; otherwise fail closed.
    IF position('v_valor_battle_magic_attack:=true' IN v_definition)=0
       OR position('v_turn_action_spell_cast AND NOT v_bonus_action_used' IN v_definition)=0 THEN
      RAISE EXCEPTION 'S02_BARD_BATTLE_MAGIC_SECOND_ACTION_GUARD_ANCHOR_MISSING';
    END IF;
    EXECUTE v_definition;
  ELSE
    EXECUTE replace(v_definition,v_old,v_new);
  END IF;
END;
$patch_bard_valor_battle_magic_second_attack_guard$;



COMMENT ON FUNCTION gm_s02.bard_has_valor_battle_magic_2014(jsonb)
  IS 'D&D 5e 2014 College of Valor Battle Magic eligibility: Bard level 14+ only.';
NOTIFY pgrst,'reload schema';
COMMIT;
