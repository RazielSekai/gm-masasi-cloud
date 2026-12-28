BEGIN;

-- One Attack action may contain multiple attacks under the 2014 class rules.
-- Keep its remaining count and per-weapon Loading use under Combat Owner control.
ALTER TABLE gm_combat.turn_economy
  ADD COLUMN IF NOT EXISTS attack_action_attacks_total integer NOT NULL DEFAULT 1,
  ADD COLUMN IF NOT EXISTS attack_action_attacks_remaining integer NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS attack_action_loading_weapon_ids text[] NOT NULL DEFAULT ARRAY[]::text[],
  ADD COLUMN IF NOT EXISTS attack_action_weapon_instance_ids text[] NOT NULL DEFAULT ARRAY[]::text[];

DO $attack_action_turn_economy_constraints$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
     WHERE conrelid='gm_combat.turn_economy'::regclass
       AND conname='turn_economy_attack_action_attacks_total_check'
  ) THEN
    ALTER TABLE gm_combat.turn_economy
      ADD CONSTRAINT turn_economy_attack_action_attacks_total_check
      CHECK (attack_action_attacks_total BETWEEN 1 AND 4);
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
     WHERE conrelid='gm_combat.turn_economy'::regclass
       AND conname='turn_economy_attack_action_attacks_remaining_check'
  ) THEN
    ALTER TABLE gm_combat.turn_economy
      ADD CONSTRAINT turn_economy_attack_action_attacks_remaining_check
      CHECK (attack_action_attacks_remaining BETWEEN 0 AND attack_action_attacks_total);
  END IF;
END;
$attack_action_turn_economy_constraints$;

-- Canonical single-class D&D 5e (2014) Attack-action counts.
-- Multiclass progression is deliberately not inferred by this v1 helper.
CREATE OR REPLACE FUNCTION gm_s02.attack_action_attack_count_2014(p_character jsonb)
RETURNS integer
LANGUAGE plpgsql
IMMUTABLE
SET search_path='pg_catalog'
AS $function$
DECLARE
  v_class text;
  v_subclass text;
  v_level integer;
  v_warlock jsonb;
  v_invocations jsonb;
BEGIN
  IF jsonb_typeof(p_character) IS DISTINCT FROM 'object' THEN RETURN 1; END IF;
  IF jsonb_typeof(p_character->'classLevels')='array'
     AND jsonb_array_length(p_character->'classLevels')>1 THEN
    RETURN 1;
  END IF;
  IF jsonb_typeof(p_character->'classes')='array'
     AND jsonb_array_length(p_character->'classes')>1 THEN
    RETURN 1;
  END IF;

  v_class:=translate(lower(btrim(coalesce(p_character->>'class',''))),'çğıöşü','cgiosu');
  IF coalesce(p_character->>'level','') !~ '^[1-9][0-9]?$' THEN RETURN 1; END IF;
  v_level:=(p_character->>'level')::integer;
  IF v_level NOT BETWEEN 1 AND 20 THEN RETURN 1; END IF;

  IF v_class IN ('fighter','savasci','savasci','savaşçı') THEN
    IF v_level>=20 THEN RETURN 4; END IF;
    IF v_level>=11 THEN RETURN 3; END IF;
    IF v_level>=5 THEN RETURN 2; END IF;
    RETURN 1;
  END IF;

  IF v_class IN ('barbarian','barbar','monk','kesis','kesish','paladin',
                 'ranger','korucu','guard') THEN
    RETURN CASE WHEN v_level>=5 THEN 2 ELSE 1 END;
  END IF;

  IF v_class IN ('bard','ozan') AND v_level>=6 THEN
    v_subclass:=translate(lower(btrim(concat_ws(' ',
      coalesce(p_character->>'subclass',''),
      coalesce(p_character->>'subclassName',''),
      coalesce(p_character #>> '{classChoices,bard,subclass}','')
    ))),'çğıöşü','cgiosu');
    IF v_subclass='valor'
       OR position('college of valor' IN v_subclass)>0
       OR position('yigitlik koleji' IN v_subclass)>0 THEN
      RETURN 2;
    END IF;
  END IF;

  IF v_class IN ('warlock','sehhar','sehar') AND v_level>=5 THEN
    v_warlock:=coalesce(p_character #> '{classChoices,warlock}','{}'::jsonb);
    v_invocations:=CASE
      WHEN jsonb_typeof(v_warlock->'invocations')='array' THEN v_warlock->'invocations'
      ELSE '[]'::jsonb
    END;
    IF coalesce(v_warlock->>'pactBoon','')='blade'
       AND v_invocations @> '["thirsting_blade"]'::jsonb THEN
      RETURN 2;
    END IF;
  END IF;

  RETURN 1;
END;
$function$;

-- Loading is read only from the approved weapon snapshot, never from a client flag.
CREATE OR REPLACE FUNCTION gm_s02.weapon_has_loading_property(p_weapon jsonb)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
SET search_path='pg_catalog'
AS $function$
  SELECT EXISTS (
    SELECT 1
      FROM jsonb_array_elements_text(
        CASE
          WHEN jsonb_typeof(p_weapon #> '{snapshot,properties}')='array'
            THEN p_weapon #> '{snapshot,properties}'
          WHEN jsonb_typeof(p_weapon->'properties')='array'
            THEN p_weapon->'properties'
          ELSE '[]'::jsonb
        END
      ) property(value)
     WHERE upper(btrim(property.value)) IN ('LD','LOADING','DOLDURMA','YÜKLEME','YUKLEME')
  );
$function$;

ALTER FUNCTION gm_s02.attack_action_attack_count_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.weapon_has_loading_property(jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.attack_action_attack_count_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.weapon_has_loading_property(jsonb) FROM PUBLIC,anon,authenticated,service_role;

-- Main Attack action attacks and the one TWF bonus attack are committed atomically.
-- The primary action count is decremented only when Combat Owner applies its receipt.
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
  v_weapon_loading boolean:=false;
  v_weapon_instance_id text;
  v_attack_count integer;
  v_weapon_ids text[];
  v_loading_ids text[];
BEGIN
  IF OLD.v5_combat_applied_at IS NOT NULL OR NEW.v5_combat_applied_at IS NULL THEN
    RETURN NEW;
  END IF;
  IF coalesce(NEW.result->>'roll_kind','')<>'weapon_attack'
     OR coalesce(NEW.result->>'encounter_id','') !~* '^[0-9a-f-]{36}$' THEN
    RAISE EXCEPTION 'V5_ATTACK_ACTION_RECEIPT_INVALID';
  END IF;
  IF coalesce(NEW.result->>'bonus_action_attack','false') NOT IN ('true','false')
     OR coalesce(NEW.result->>'two_weapon_attack_eligible','false') NOT IN ('true','false')
     OR coalesce(NEW.result->>'weapon_loading','false') NOT IN ('true','false') THEN
    RAISE EXCEPTION 'V5_ATTACK_ACTION_RECEIPT_ACTION_COST_INVALID';
  END IF;

  v_encounter_id:=(NEW.result->>'encounter_id')::uuid;
  v_bonus_action_attack:=(NEW.result->>'bonus_action_attack')::boolean;
  v_two_weapon_eligible:=(NEW.result->>'two_weapon_attack_eligible')::boolean;
  v_weapon_loading:=(NEW.result->>'weapon_loading')::boolean;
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

  v_weapon_ids:=coalesce(v_turn.attack_action_weapon_instance_ids,ARRAY[]::text[]);
  v_loading_ids:=coalesce(v_turn.attack_action_loading_weapon_ids,ARRAY[]::text[]);

  IF v_bonus_action_attack THEN
    IF NOT v_turn.action_used
       OR v_turn.bonus_action_used
       OR NOT v_turn.two_weapon_attack_eligible
       OR (
         v_turn.attack_action_weapon_instance_id IS NULL
         AND cardinality(v_weapon_ids)=0
       )
       OR v_weapon_instance_id IS NULL
       OR v_weapon_instance_id=v_turn.attack_action_weapon_instance_id
       OR v_weapon_instance_id=ANY(v_weapon_ids)
       OR v_two_weapon_eligible THEN
      RAISE EXCEPTION 'V5_TWO_WEAPON_BONUS_ACTION_NOT_ELIGIBLE';
    END IF;
    UPDATE gm_combat.turn_economy
       SET bonus_action_used=true,revision=revision+1,updated_at=clock_timestamp()
     WHERE encounter_id=v_encounter_id AND room_id=NEW.room_id;
  ELSE
    v_attack_count:=CASE
      WHEN coalesce(NEW.result->>'attack_action_attacks_total','') ~ '^[1-4]$'
        THEN (NEW.result->>'attack_action_attacks_total')::integer
      ELSE 1
    END;

    IF v_weapon_instance_id IS NULL THEN
      RAISE EXCEPTION 'V5_ATTACK_ACTION_WEAPON_INSTANCE_REQUIRED';
    END IF;

    IF v_turn.action_used THEN
      IF v_turn.attack_action_attacks_remaining<1 THEN
        RAISE EXCEPTION 'V5_ATTACK_ACTION_ALREADY_USED';
      END IF;
      IF v_turn.attack_action_attacks_total<>v_attack_count THEN
        RAISE EXCEPTION 'V5_ATTACK_ACTION_ATTACK_COUNT_CHANGED';
      END IF;
      IF v_weapon_loading AND v_weapon_instance_id=ANY(v_loading_ids) THEN
        RAISE EXCEPTION 'V5_ATTACK_LOADING_PROPERTY_LIMIT_REACHED';
      END IF;
      IF NOT v_weapon_instance_id=ANY(v_weapon_ids) THEN
        v_weapon_ids:=array_append(v_weapon_ids,v_weapon_instance_id);
      END IF;
      IF v_weapon_loading THEN
        v_loading_ids:=array_append(v_loading_ids,v_weapon_instance_id);
      END IF;
      UPDATE gm_combat.turn_economy
         SET attack_action_attacks_remaining=attack_action_attacks_remaining-1,
             attack_action_weapon_instance_ids=v_weapon_ids,
             attack_action_loading_weapon_ids=v_loading_ids,
             two_weapon_attack_eligible=two_weapon_attack_eligible OR v_two_weapon_eligible,
             attack_action_weapon_instance_id=CASE
               WHEN attack_action_weapon_instance_id IS NOT NULL THEN attack_action_weapon_instance_id
               WHEN v_two_weapon_eligible THEN v_weapon_instance_id
               ELSE NULL END,
             revision=revision+1,updated_at=clock_timestamp()
       WHERE encounter_id=v_encounter_id AND room_id=NEW.room_id;
    ELSE
      v_weapon_ids:=ARRAY[v_weapon_instance_id];
      v_loading_ids:=CASE WHEN v_weapon_loading
        THEN ARRAY[v_weapon_instance_id] ELSE ARRAY[]::text[] END;
      UPDATE gm_combat.turn_economy
         SET action_used=true,
             attack_action_attacks_total=v_attack_count,
             attack_action_attacks_remaining=v_attack_count-1,
             attack_action_weapon_instance_ids=v_weapon_ids,
             attack_action_loading_weapon_ids=v_loading_ids,
             two_weapon_attack_eligible=v_two_weapon_eligible,
             attack_action_weapon_instance_id=CASE WHEN v_two_weapon_eligible
               THEN v_weapon_instance_id ELSE NULL END,
             revision=revision+1,updated_at=clock_timestamp()
       WHERE encounter_id=v_encounter_id AND room_id=NEW.room_id;
    END IF;
  END IF;
  RETURN NEW;
END;
$fn$;

ALTER FUNCTION gm_combat.consume_attack_action_before_receipt_apply_v1() OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_combat.consume_attack_action_before_receipt_apply_v1() FROM PUBLIC,anon,authenticated,service_role;

-- The Attack action and Loading weapon use are both reset only on GM turn advance.
DO $patch_v5_turn_advance_extra_attack$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  IF to_regprocedure('public.gm_v5_advance_turn_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text)') IS NULL THEN
    RAISE EXCEPTION 'V5_EXTRA_ATTACK_TURN_ADVANCE_RPC_REQUIRED';
  END IF;

  v_definition:=replace(
    pg_get_functiondef('public.gm_v5_advance_turn_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text)'::regprocedure),
    E'\r',''
  );

  v_old:=E'         two_weapon_attack_eligible=false,attack_action_weapon_instance_id=NULL,\n';
  v_new:=v_old
    ||E'         attack_action_attacks_total=1,attack_action_attacks_remaining=0,\n'
    ||E'         attack_action_loading_weapon_ids=ARRAY[]::text[],\n'
    ||E'         attack_action_weapon_instance_ids=ARRAY[]::text[],\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'V5_EXTRA_ATTACK_TURN_ADVANCE_RESET_ANCHOR_NOT_FOUND';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_v5_turn_advance_extra_attack$;

-- Patch the S-02 RPC to let a supported Extra Attack consume one receipt at a time,
-- and to reject a second attack with the same Loading weapon in this Attack action.
DO $patch_s02_extra_attack_loading$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  IF to_regprocedure('public.s02_roll_gm_weapon_attack_v1(text,text,integer)') IS NULL THEN
    RAISE EXCEPTION 'S02_EXTRA_ATTACK_RPC_REQUIRED';
  END IF;

  v_definition:=replace(
    pg_get_functiondef('public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure),
    E'\r',''
  );

  v_old:=E'  v_two_weapon_fighting boolean:=false;';
  v_new:=v_old||E'\n  v_turn_attack_action_attacks_remaining integer:=0;\n'
    ||E'  v_turn_attack_action_attacks_total integer:=1;\n'
    ||E'  v_turn_attack_action_loading_weapon_ids text[]:=ARRAY[]::text[];\n'
    ||E'  v_turn_attack_action_weapon_instance_ids text[]:=ARRAY[]::text[];\n'
    ||E'  v_attack_action_attacks_total integer:=1;\n'
    ||E'  v_weapon_loading boolean:=false;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_EXTRA_ATTACK_VARIABLE_ANCHOR_NOT_FOUND';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  EXECUTE ''SELECT action_used,bonus_action_used,two_weapon_attack_eligible,attack_action_weapon_instance_id\n'
    ||E'    FROM gm_combat.turn_economy\n'
    ||E'    WHERE encounter_id=$1 AND room_id=$2 AND actor_id=$3 FOR UPDATE''\n'
    ||E'    INTO v_action_used,v_bonus_action_used,v_turn_two_weapon_attack_eligible,v_turn_attack_weapon_instance_id\n'
    ||E'    USING v_encounter.encounter_id,v_room.id,v_member::text;';
  v_new:=E'  EXECUTE ''SELECT action_used,bonus_action_used,two_weapon_attack_eligible,attack_action_weapon_instance_id,\n'
    ||E'      attack_action_attacks_remaining,attack_action_attacks_total,attack_action_loading_weapon_ids,attack_action_weapon_instance_ids\n'
    ||E'    FROM gm_combat.turn_economy\n'
    ||E'    WHERE encounter_id=$1 AND room_id=$2 AND actor_id=$3 FOR UPDATE''\n'
    ||E'    INTO v_action_used,v_bonus_action_used,v_turn_two_weapon_attack_eligible,v_turn_attack_weapon_instance_id,\n'
    ||E'      v_turn_attack_action_attacks_remaining,v_turn_attack_action_attacks_total,\n'
    ||E'      v_turn_attack_action_loading_weapon_ids,v_turn_attack_action_weapon_instance_ids\n'
    ||E'    USING v_encounter.encounter_id,v_room.id,v_member::text;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_EXTRA_ATTACK_TURN_ECONOMY_QUERY_ANCHOR_NOT_FOUND';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- An applied Attack receipt may unlock the next Extra Attack. A pending receipt
  -- must be committed before another attack roll can be requested.
  v_old:=E'  IF v_action_used THEN\n'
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
  v_new:=E'  IF v_action_used THEN\n'
    ||E'    SELECT item.value INTO v_weapon\n'
    ||E'      FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_sheet #> ''{inventoryState,items}'')=''array''\n'
    ||E'        THEN v_sheet #> ''{inventoryState,items}'' ELSE ''[]''::jsonb END) item(value)\n'
    ||E'     WHERE coalesce(item.value->>''instanceId'',item.value->>''instance_id'')=v_weapon_id\n'
    ||E'     LIMIT 1;\n'
    ||E'    IF v_weapon IS NULL THEN\n'
    ||E'      RAISE EXCEPTION ''S02_ATTACK_WEAPON_NOT_EQUIPPED'';\n'
    ||E'    ELSIF v_weapon->>''equippedSlot''=''offHand'' THEN\n'
    ||E'      IF v_bonus_action_used THEN\n'
    ||E'        RAISE EXCEPTION ''S02_ATTACK_BONUS_ACTION_ALREADY_USED'';\n'
    ||E'      END IF;\n'
    ||E'    ELSE\n'
    ||E'      IF v_turn_attack_action_attacks_remaining<1 THEN\n'
    ||E'        RAISE EXCEPTION ''S02_ATTACK_ACTION_ALREADY_USED'';\n'
    ||E'      END IF;\n'
    ||E'      IF gm_s02.weapon_has_loading_property(v_weapon)\n'
    ||E'         AND v_weapon_id=ANY(coalesce(v_turn_attack_action_loading_weapon_ids,ARRAY[]::text[])) THEN\n'
    ||E'        RAISE EXCEPTION ''S02_ATTACK_LOADING_PROPERTY_LIMIT_REACHED'';\n'
    ||E'      END IF;\n'
    ||E'    END IF;\n'
    ||E'  END IF;\n'
    ||E'  IF NOT (coalesce(v_weapon->>''equippedSlot'','''')=''offHand'' AND NOT v_action_used)\n'
    ||E'     AND EXISTS (\n'
    ||E'       SELECT 1 FROM gm_s02.receipts pending\n'
    ||E'        WHERE pending.room_id=v_room.id AND pending.member_id=v_member\n'
    ||E'          AND pending.v5_combat_applied_at IS NULL\n'
    ||E'          AND pending.result->>''roll_kind''=''weapon_attack''\n'
    ||E'          AND pending.result->>''encounter_id''=v_encounter.encounter_id::text\n'
    ||E'     ) THEN\n'
    ||E'    RAISE EXCEPTION ''S02_ATTACK_RECEIPT_PENDING'';\n'
    ||E'  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_EXTRA_ATTACK_BUDGET_GUARD_ANCHOR_NOT_FOUND';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'      IF v_weapon->>''equippedSlot'' NOT IN (''mainHand'',''rangedWeapon'',''offHand'') THEN';
  v_new:=E'      IF v_weapon->>''equippedSlot'' NOT IN (''mainHand'',''rangedWeapon'',''offHand'') THEN';
  -- Verify that the Two-Weapon Fighting patch remains in the expected pipeline.
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_EXTRA_ATTACK_SLOT_PIPELINE_NOT_FOUND';
  END IF;

  v_old:=E'    IF NOT v_turn_two_weapon_attack_eligible\n'
    ||E'       OR v_turn_attack_weapon_instance_id IS NULL\n'
    ||E'       OR v_turn_attack_weapon_instance_id=v_weapon_id THEN\n'
    ||E'      RAISE EXCEPTION ''S02_ATTACK_TWO_WEAPON_BONUS_NOT_ELIGIBLE'';\n'
    ||E'    END IF;';
  v_new:=E'    IF NOT v_turn_two_weapon_attack_eligible\n'
    ||E'       OR (v_turn_attack_weapon_instance_id IS NULL AND cardinality(coalesce(v_turn_attack_action_weapon_instance_ids,ARRAY[]::text[]))=0)\n'
    ||E'       OR v_turn_attack_weapon_instance_id=v_weapon_id\n'
    ||E'       OR v_weapon_id=ANY(coalesce(v_turn_attack_action_weapon_instance_ids,ARRAY[]::text[])) THEN\n'
    ||E'      RAISE EXCEPTION ''S02_ATTACK_TWO_WEAPON_BONUS_NOT_ELIGIBLE'';\n'
    ||E'    END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_EXTRA_ATTACK_TWO_WEAPON_ARRAY_ANCHOR_NOT_FOUND';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  ELSE\n'
    ||E'    IF v_action_used THEN RAISE EXCEPTION ''S02_ATTACK_ACTION_ALREADY_USED''; END IF;\n'
    ||E'  END IF;';
  v_new:=E'  ELSE\n'
    ||E'    IF v_action_used AND v_turn_attack_action_attacks_remaining<1 THEN\n'
    ||E'      RAISE EXCEPTION ''S02_ATTACK_ACTION_ALREADY_USED'';\n'
    ||E'    END IF;\n'
    ||E'  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_EXTRA_ATTACK_ACTION_COUNT_ANCHOR_NOT_FOUND';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'    v_two_weapon_attack_eligible:=gm_s02.two_weapon_attack_eligible(v_sheet,v_weapon_id);\n'
    ||E'  END IF;';
  v_new:=E'    v_two_weapon_attack_eligible:=gm_s02.two_weapon_attack_eligible(v_sheet,v_weapon_id);\n'
    ||E'    v_attack_action_attacks_total:=gm_s02.attack_action_attack_count_2014(v_sheet);\n'
    ||E'    v_weapon_loading:=gm_s02.weapon_has_loading_property(v_weapon);\n'
    ||E'  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_EXTRA_ATTACK_RULE_METADATA_ANCHOR_NOT_FOUND';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'      ''two_weapon_attack_fighting_style'',v_two_weapon_fighting_style\n'
    ||E'    ),true);';
  v_new:=E'      ''two_weapon_attack_fighting_style'',v_two_weapon_fighting_style\n'
    ||E'    ),true);';
  -- The stable pre-receipt result injection point is patched below.
  v_old:=E'      ''two_weapon_fighting_style'',v_two_weapon_fighting_style\n'
    ||E'    ),true);';
  v_new:=E'      ''two_weapon_fighting_style'',v_two_weapon_fighting_style,\n'
    ||E'      ''attack_action_attacks_total'',CASE WHEN v_bonus_action_attack THEN 0 ELSE v_attack_action_attacks_total END,\n'
    ||E'      ''weapon_loading'',CASE WHEN v_bonus_action_attack THEN false ELSE v_weapon_loading END\n'
    ||E'    ),true);';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_EXTRA_ATTACK_RESULT_METADATA_ANCHOR_NOT_FOUND';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_s02_extra_attack_loading$;

NOTIFY pgrst,'reload schema';
COMMIT;
