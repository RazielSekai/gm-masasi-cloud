BEGIN;

-- Per-turn evidence for an eligible Attack action and its distinct main-hand weapon.
ALTER TABLE gm_combat.turn_economy
  ADD COLUMN IF NOT EXISTS two_weapon_attack_eligible boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS attack_action_weapon_instance_id text;

-- Only approved 2014 character data can unlock the Dual Wielder exception.
CREATE OR REPLACE FUNCTION gm_s02.character_has_dual_wielder_feat(p_character jsonb)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
SET search_path='pg_catalog'
AS $function$
  SELECT
    EXISTS (
      SELECT 1
        FROM jsonb_array_elements(
          CASE WHEN jsonb_typeof(p_character->'featChoices')='array'
            THEN p_character->'featChoices' ELSE '[]'::jsonb END
        ) f(value)
       WHERE coalesce(f.value->>'featId',f.value->>'id','')='feat_phb_2014_dual_wielder'
          OR translate(lower(coalesce(f.value->>'featName',f.value->>'name','')),
               'çğıöşü','cgiosu') IN ('dual wielder','cift kusanan')
    )
    OR EXISTS (
      SELECT 1
        FROM jsonb_array_elements(
          CASE WHEN jsonb_typeof(p_character->'asiChoices')='array'
            THEN p_character->'asiChoices' ELSE '[]'::jsonb END
        ) f(value)
       WHERE coalesce(f.value->>'type','')='feat'
         AND (
           coalesce(f.value->>'featId',f.value->>'id','')='feat_phb_2014_dual_wielder'
           OR translate(lower(coalesce(f.value->>'featName',f.value->>'name','')),
                'çğıöşü','cgiosu') IN ('dual wielder','cift kusanan')
         )
    )
    OR (
      lower(coalesce(p_character->>'race',''))='human'
      AND lower(coalesce(p_character->>'raceVariant',''))='variant'
      AND (
        coalesce(p_character->>'humanFeat','')='feat_phb_2014_dual_wielder'
        OR translate(lower(coalesce(p_character->>'humanFeat','')),
             'çğıöşü','cgiosu') IN ('dual wielder','cift kusanan')
      )
    );
$function$;

CREATE OR REPLACE FUNCTION gm_s02.weapon_is_melee_one_handed(p_weapon jsonb)
RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
SET search_path='pg_catalog'
AS $function$
DECLARE
  v_snapshot jsonb:=coalesce(p_weapon->'snapshot','{}'::jsonb);
  v_properties jsonb;
BEGIN
  IF coalesce(v_snapshot->>'category',p_weapon->>'category','')<>'weapon' THEN
    RETURN false;
  END IF;
  v_properties:=coalesce(v_snapshot->'properties',p_weapon->'properties','[]'::jsonb);
  IF jsonb_typeof(v_properties) IS DISTINCT FROM 'array' THEN RETURN false; END IF;
  IF coalesce(v_snapshot->>'weaponKindCode',p_weapon->>'weaponKindCode','')='R'
     OR v_properties ? 'A'
     OR lower(coalesce(v_snapshot->>'weaponCategory',p_weapon->>'weaponCategory','')) IN ('ranged','menzilli')
     OR lower(coalesce(p_weapon->>'equippedSlot',''))='rangedweapon'
     OR v_properties ? '2H'
     OR coalesce((p_weapon->>'twoHanded')::boolean,false) THEN
    RETURN false;
  END IF;
  RETURN true;
END;
$function$;

CREATE OR REPLACE FUNCTION gm_s02.weapon_has_light_property(p_weapon jsonb)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
SET search_path='pg_catalog'
AS $function$
  SELECT coalesce(
    CASE
      WHEN jsonb_typeof(p_weapon #> '{snapshot,properties}')='array'
        THEN p_weapon #> '{snapshot,properties}' ? 'L'
      WHEN jsonb_typeof(p_weapon->'properties')='array'
        THEN p_weapon->'properties' ? 'L'
      ELSE false
    END,false
  );
$function$;

CREATE OR REPLACE FUNCTION gm_s02.two_weapon_attack_eligible(
  p_character jsonb,
  p_primary_weapon_instance_id text
) RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
SET search_path='pg_catalog','gm_s02'
AS $function$
DECLARE
  v_inventory jsonb:=coalesce(p_character->'inventoryState','{}'::jsonb);
  v_main jsonb;
  v_off jsonb;
  v_dual_wielder boolean;
BEGIN
  IF jsonb_typeof(v_inventory->'items') IS DISTINCT FROM 'array'
     OR p_primary_weapon_instance_id IS NULL
     OR EXISTS (
       SELECT 1 FROM jsonb_array_elements(v_inventory->'items') item(value)
        WHERE lower(coalesce(item.value->>'equippedSlot',''))='shield'
          AND coalesce(item.value->>'quantity','1') ~ '^[0-9]+$'
          AND (item.value->>'quantity')::integer>0
     ) THEN
    RETURN false;
  END IF;

  SELECT item.value INTO v_main
    FROM jsonb_array_elements(v_inventory->'items') item(value)
   WHERE coalesce(item.value->>'instanceId',item.value->>'instance_id')=p_primary_weapon_instance_id
     AND item.value->>'equippedSlot'='mainHand'
     AND coalesce(item.value->>'quantity','0') ~ '^[0-9]+$'
     AND (item.value->>'quantity')::integer>0
   LIMIT 1;
  IF v_main IS NULL OR NOT gm_s02.weapon_is_melee_one_handed(v_main) THEN
    RETURN false;
  END IF;

  SELECT item.value INTO v_off
    FROM jsonb_array_elements(v_inventory->'items') item(value)
   WHERE item.value->>'equippedSlot'='offHand'
     AND coalesce(item.value->>'quantity','0') ~ '^[0-9]+$'
     AND (item.value->>'quantity')::integer>0
   LIMIT 1;
  IF v_off IS NULL OR NOT gm_s02.weapon_is_melee_one_handed(v_off) THEN
    RETURN false;
  END IF;

  v_dual_wielder:=gm_s02.character_has_dual_wielder_feat(p_character);
  IF NOT v_dual_wielder
     AND (NOT gm_s02.weapon_has_light_property(v_main)
       OR NOT gm_s02.weapon_has_light_property(v_off)) THEN
    RETURN false;
  END IF;
  RETURN true;
END;
$function$;

CREATE OR REPLACE FUNCTION gm_s02.character_has_two_weapon_fighting_style(p_character jsonb)
RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
SET search_path='pg_catalog'
AS $function$
DECLARE
  v_text text;
BEGIN
  v_text:=translate(lower(concat_ws(' ',
    coalesce(p_character->>'fightingStyle',''),
    coalesce(p_character->'classChoices','{}'::jsonb)::text,
    coalesce(p_character->>'features','')
  )),'çğıöşü','cgiosu');
  RETURN position('two weapon fighting' IN v_text)>0
      OR position('two-weapon fighting' IN v_text)>0
      OR position('iki silahla savas' IN v_text)>0
      OR position('iki silahli dovus' IN v_text)>0;
END;
$function$;

ALTER FUNCTION gm_s02.character_has_dual_wielder_feat(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.weapon_is_melee_one_handed(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.weapon_has_light_property(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.two_weapon_attack_eligible(jsonb,text) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_two_weapon_fighting_style(jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.character_has_dual_wielder_feat(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.weapon_is_melee_one_handed(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.weapon_has_light_property(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.two_weapon_attack_eligible(jsonb,text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_two_weapon_fighting_style(jsonb) FROM PUBLIC,anon,authenticated,service_role;

-- An applied main-hand Attack action unlocks one eligible off-hand bonus attack.
-- The Combat Owner commits that bonus action in the same transaction as damage.
CREATE OR REPLACE FUNCTION gm_combat.consume_attack_action_before_receipt_apply_v1()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,gm_combat
AS $fn$
DECLARE
  v_encounter_id uuid;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_current_actor text;
  v_bonus_action_attack boolean:=false;
  v_two_weapon_eligible boolean:=false;
  v_weapon_instance_id text;
BEGIN
  IF OLD.v5_combat_applied_at IS NOT NULL OR NEW.v5_combat_applied_at IS NULL THEN
    RETURN NEW;
  END IF;
  IF coalesce(NEW.result->>'roll_kind','')<>'weapon_attack'
     OR coalesce(NEW.result->>'encounter_id','') !~* '^[0-9a-f-]{36}$' THEN
    RAISE EXCEPTION 'V5_ATTACK_ACTION_RECEIPT_INVALID';
  END IF;
  IF coalesce(NEW.result->>'bonus_action_attack','false') NOT IN ('true','false')
     OR coalesce(NEW.result->>'two_weapon_attack_eligible','false') NOT IN ('true','false') THEN
    RAISE EXCEPTION 'V5_ATTACK_ACTION_RECEIPT_ACTION_COST_INVALID';
  END IF;

  v_encounter_id:=(NEW.result->>'encounter_id')::uuid;
  v_bonus_action_attack:=(NEW.result->>'bonus_action_attack')::boolean;
  v_two_weapon_eligible:=(NEW.result->>'two_weapon_attack_eligible')::boolean;
  v_weapon_instance_id:=nullif(NEW.result->>'weapon_instance_id','');

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE encounter_id=v_encounter_id AND room_id=NEW.room_id
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'V5_TURN_ECONOMY_NOT_INITIALIZED'; END IF;

  SELECT initiative_state->>'current_actor_id'
    INTO v_current_actor
    FROM gm_combat.encounters
   WHERE encounter_id=v_encounter_id AND room_id=NEW.room_id AND status='active'
   FOR UPDATE;
  IF v_current_actor IS DISTINCT FROM NEW.member_id::text
     OR v_turn.actor_id IS DISTINCT FROM NEW.member_id::text THEN
    RAISE EXCEPTION 'V5_ATTACK_ACTION_NOT_CURRENT_ACTOR';
  END IF;

  IF v_bonus_action_attack THEN
    IF NOT v_turn.action_used
       OR v_turn.bonus_action_used
       OR NOT v_turn.two_weapon_attack_eligible
       OR v_turn.attack_action_weapon_instance_id IS NULL
       OR v_turn.attack_action_weapon_instance_id IS NOT DISTINCT FROM v_weapon_instance_id
       OR v_two_weapon_eligible THEN
      RAISE EXCEPTION 'V5_TWO_WEAPON_BONUS_ACTION_NOT_ELIGIBLE';
    END IF;
    UPDATE gm_combat.turn_economy
       SET bonus_action_used=true,revision=revision+1,updated_at=clock_timestamp()
     WHERE encounter_id=v_encounter_id AND room_id=NEW.room_id;
  ELSE
    IF v_turn.action_used THEN
      RAISE EXCEPTION 'V5_ATTACK_ACTION_ALREADY_USED';
    END IF;
    UPDATE gm_combat.turn_economy
       SET action_used=true,
           two_weapon_attack_eligible=v_two_weapon_eligible,
           attack_action_weapon_instance_id=CASE WHEN v_two_weapon_eligible
             THEN v_weapon_instance_id ELSE NULL END,
           revision=revision+1,updated_at=clock_timestamp()
     WHERE encounter_id=v_encounter_id AND room_id=NEW.room_id;
  END IF;
  RETURN NEW;
END;
$fn$;

ALTER FUNCTION gm_combat.consume_attack_action_before_receipt_apply_v1() OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_combat.consume_attack_action_before_receipt_apply_v1() FROM PUBLIC,anon,authenticated,service_role;

-- Clear the main-attack eligibility evidence when GM advances to another turn.
DO $patch_v5_turn_advance_two_weapon$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  IF to_regprocedure('public.gm_v5_advance_turn_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text)') IS NULL THEN
    RAISE EXCEPTION 'V5_TWO_WEAPON_TURN_ADVANCE_RPC_REQUIRED';
  END IF;

  v_definition:=replace(
    pg_get_functiondef('public.gm_v5_advance_turn_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text)'::regprocedure),
    E'\r',''
  );

  v_old:=E'         actor_id=v_next_actor,action_used=false,bonus_action_used=false,\n'
    ||E'         reaction_used=false,movement_remaining_ft=0,\n';
  v_new:=E'         actor_id=v_next_actor,action_used=false,bonus_action_used=false,\n'
    ||E'         reaction_used=false,movement_remaining_ft=0,\n'
    ||E'         two_weapon_attack_eligible=false,attack_action_weapon_instance_id=NULL,\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'V5_TWO_WEAPON_TURN_ADVANCE_RESET_ANCHOR_NOT_FOUND';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_v5_turn_advance_two_weapon$;

-- Extend the authoritative S-02 attack receipt: an off-hand weapon is a bonus
-- attack only after a qualifying main-hand Attack action has been committed.
DO $patch_s02_two_weapon_attack$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  IF to_regprocedure('public.s02_roll_gm_weapon_attack_v1(text,text,integer)') IS NULL THEN
    RAISE EXCEPTION 'S02_TWO_WEAPON_ATTACK_RPC_REQUIRED';
  END IF;

  v_definition:=replace(
    pg_get_functiondef('public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure),
    E'\r',''
  );

  v_old:=E'  v_action_used boolean;';
  v_new:=v_old||E'\n  v_bonus_action_used boolean;\n'
    ||E'  v_turn_two_weapon_attack_eligible boolean:=false;\n'
    ||E'  v_turn_attack_weapon_instance_id text;\n'
    ||E'  v_bonus_action_attack boolean:=false;\n'
    ||E'  v_two_weapon_attack_eligible boolean:=false;\n'
    ||E'  v_two_weapon_fighting boolean:=false;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_TWO_WEAPON_VARIABLE_ANCHOR_NOT_FOUND';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  EXECUTE ''SELECT action_used FROM gm_combat.turn_economy\n'
    ||E'    WHERE encounter_id=$1 AND room_id=$2 AND actor_id=$3 FOR UPDATE''\n'
    ||E'    INTO v_action_used\n'
    ||E'    USING v_encounter.encounter_id,v_room.id,v_member::text;\n'
    ||E'  IF v_action_used IS NULL THEN\n'
    ||E'    RAISE EXCEPTION ''S02_ATTACK_TURN_ECONOMY_NOT_INITIALIZED'';\n'
    ||E'  END IF;\n'
    ||E'  IF v_action_used THEN\n'
    ||E'    RAISE EXCEPTION ''S02_ATTACK_ACTION_ALREADY_USED'';\n'
    ||E'  END IF;';
  v_new:=E'  EXECUTE ''SELECT action_used,bonus_action_used,two_weapon_attack_eligible,attack_action_weapon_instance_id\n'
    ||E'    FROM gm_combat.turn_economy\n'
    ||E'    WHERE encounter_id=$1 AND room_id=$2 AND actor_id=$3 FOR UPDATE''\n'
    ||E'    INTO v_action_used,v_bonus_action_used,v_turn_two_weapon_attack_eligible,v_turn_attack_weapon_instance_id\n'
    ||E'    USING v_encounter.encounter_id,v_room.id,v_member::text;\n'
    ||E'  IF v_action_used IS NULL OR v_bonus_action_used IS NULL OR v_turn_two_weapon_attack_eligible IS NULL THEN\n'
    ||E'    RAISE EXCEPTION ''S02_ATTACK_TURN_ECONOMY_NOT_INITIALIZED'';\n'
    ||E'  END IF;\n'
    ||E'  IF v_action_used THEN\n'
    ||E'    SELECT item.value INTO v_weapon\n'
    ||E'      FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_sheet #> ''{inventoryState,items}'')=''array''\n'
    ||E'        THEN v_sheet #> ''{inventoryState,items}'' ELSE ''[]''::jsonb END) item(value)\n'
    ||E'     WHERE coalesce(item.value->>''instanceId'',item.value->>''instance_id'')=v_weapon_id\n'
    ||E'     LIMIT 1;\n'
    ||E'    IF v_weapon IS NULL OR v_weapon->>''equippedSlot'' IS DISTINCT FROM ''offHand'' THEN\n'
    ||E'      RAISE EXCEPTION ''S02_ATTACK_ACTION_ALREADY_USED'';\n'
    ||E'    END IF;\n'
    ||E'    IF v_bonus_action_used THEN\n'
    ||E'      RAISE EXCEPTION ''S02_ATTACK_BONUS_ACTION_ALREADY_USED'';\n'
    ||E'    END IF;\n'
    ||E'  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_TWO_WEAPON_ACTION_BUDGET_ANCHOR_NOT_FOUND';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'     OR coalesce(v_weapon->>''equippedSlot'','''') NOT IN (''mainHand'',''rangedWeapon'') THEN';
  v_new:=E'     OR coalesce(v_weapon->>''equippedSlot'','''') NOT IN (''mainHand'',''rangedWeapon'',''offHand'') THEN';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_TWO_WEAPON_SLOT_ANCHOR_NOT_FOUND';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  v_ranged:=v_weapon->>''equippedSlot''=''rangedWeapon''\n'
    ||E'    OR v_properties ? ''A''\n'
    ||E'    OR v_weapon_kind=''R''\n'
    ||E'    OR lower(coalesce(v_snapshot->>''weaponCategory'','''')) IN (''ranged'',''menzilli'');';
  v_new:=v_old||E'\n'
    ||E'  v_bonus_action_attack:=v_weapon->>''equippedSlot''=''offHand'';\n'
    ||E'  IF v_bonus_action_attack THEN\n'
    ||E'    IF NOT v_action_used THEN RAISE EXCEPTION ''S02_ATTACK_BONUS_ACTION_REQUIRES_ATTACK_ACTION''; END IF;\n'
    ||E'    IF v_bonus_action_used THEN RAISE EXCEPTION ''S02_ATTACK_BONUS_ACTION_ALREADY_USED''; END IF;\n'
    ||E'    IF NOT v_turn_two_weapon_attack_eligible\n'
    ||E'       OR v_turn_attack_weapon_instance_id IS NULL\n'
    ||E'       OR v_turn_attack_weapon_instance_id=v_weapon_id THEN\n'
    ||E'      RAISE EXCEPTION ''S02_ATTACK_TWO_WEAPON_BONUS_NOT_ELIGIBLE'';\n'
    ||E'    END IF;\n'
    ||E'    IF NOT gm_s02.weapon_is_melee_one_handed(v_weapon)\n'
    ||E'       OR (NOT gm_s02.character_has_dual_wielder_feat(v_sheet)\n'
    ||E'           AND NOT gm_s02.weapon_has_light_property(v_weapon)) THEN\n'
    ||E'      RAISE EXCEPTION ''S02_ATTACK_OFFHAND_WEAPON_INVALID'';\n'
    ||E'    END IF;\n'
    ||E'  ELSE\n'
    ||E'    IF v_action_used THEN RAISE EXCEPTION ''S02_ATTACK_ACTION_ALREADY_USED''; END IF;\n'
    ||E'  END IF;\n'
    ||E'  IF v_bonus_action_attack AND EXISTS (\n'
    ||E'    SELECT 1 FROM jsonb_array_elements(v_inventory->''items'') x(value)\n'
    ||E'     WHERE lower(coalesce(x.value->>''equippedSlot'',''''))=''shield''\n'
    ||E'       AND coalesce(x.value->>''quantity'',''1'') ~ ''^[0-9]+$''\n'
    ||E'       AND (x.value->>''quantity'')::integer>0\n'
    ||E'  ) THEN RAISE EXCEPTION ''S02_ATTACK_OFFHAND_SHIELD_CONFLICT''; END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_TWO_WEAPON_CLASSIFICATION_ANCHOR_NOT_FOUND';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  v_fighting_style:=lower(coalesce(v_sheet->>''fightingStyle'',''''));';
  v_new:=E'  v_fighting_style:=lower(concat_ws('' '',coalesce(v_sheet->>''fightingStyle'',''''),'
    ||E'    coalesce(v_sheet->''classChoices'',''{}''::jsonb)::text,coalesce(v_sheet->>''features'','''')));\n'
    ||E'  v_two_weapon_fighting:=gm_s02.character_has_two_weapon_fighting_style(v_sheet);\n'
    ||E'  IF NOT v_bonus_action_attack THEN\n'
    ||E'    v_two_weapon_attack_eligible:=gm_s02.two_weapon_attack_eligible(v_sheet,v_weapon_id);\n'
    ||E'  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_TWO_WEAPON_STYLE_ANCHOR_NOT_FOUND';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  v_damage_flat:=v_modifier\n'
    ||E'    + CASE WHEN coalesce(v_weapon->''appliedEffects''->>''damageBonusFlat'','''') ~ ''^-?[0-9]{1,3}$''';
  v_new:=E'  v_damage_flat:=CASE WHEN v_bonus_action_attack AND NOT v_two_weapon_fighting\n'
    ||E'      THEN least(v_modifier,0) ELSE v_modifier END\n'
    ||E'    + CASE WHEN coalesce(v_weapon->''appliedEffects''->>''damageBonusFlat'','''') ~ ''^-?[0-9]{1,3}$''';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_TWO_WEAPON_DAMAGE_MODIFIER_ANCHOR_NOT_FOUND';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF v_weapon->>''equippedSlot''=''offHand'' THEN\n'
    ||E'    RAISE EXCEPTION ''S02_ATTACK_OFFHAND_REQUIRES_BONUS_ACTION_OWNER'';\n'
    ||E'  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_TWO_WEAPON_OLD_OFFHAND_GUARD_NOT_FOUND';
  END IF;
  v_definition:=replace(v_definition,v_old,'');

  -- Add authoritative action-cost metadata to the result before it is persisted.
  v_old:=E'  INSERT INTO gm_s02.receipts(id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at)';
  v_new:=E'  v_request_result:=jsonb_set(v_request_result,''{result}'',\n'
    ||E'    (v_request_result->''result'')||jsonb_build_object(\n'
    ||E'      ''bonus_action_attack'',v_bonus_action_attack,\n'
    ||E'      ''action_cost'',CASE WHEN v_bonus_action_attack THEN ''bonus_action'' ELSE ''action'' END,\n'
    ||E'      ''two_weapon_attack_eligible'',v_two_weapon_attack_eligible,\n'
    ||E'      ''two_weapon_fighting_style'',v_two_weapon_fighting\n'
    ||E'    ),true);\n'
    ||E'  INSERT INTO gm_s02.receipts(id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at)';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_TWO_WEAPON_RECEIPT_INSERT_ANCHOR_NOT_FOUND';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_s02_two_weapon_attack$;

NOTIFY pgrst,'reload schema';
COMMIT;
