BEGIN;

-- Applied after the V5 S-02 weapon attack receipt RPC is installed.
-- Apply the same server-derived rule to the authoritative weapon attack receipt.
DO $patch_s02_weapon_attack$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  IF to_regprocedure('public.s02_roll_gm_weapon_attack_v1(text,text,integer)') IS NULL THEN
    RAISE NOTICE 'S02 weapon attack RPC is not installed in this isolated fixture; attack integration will be checked by the V5 attack workflow.';
    RETURN;
  END IF;

  v_definition := replace(
    pg_get_functiondef('public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure),
    E'\r',''
  );

  v_old := E'  v_dueling boolean := false;';
  v_new := E'  v_dueling boolean := false;\n  v_armor_rule_disadvantage boolean := false;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_WEAPON_ARMOR_VARIABLE_ANCHOR_NOT_FOUND';
  END IF;
  v_definition := replace(v_definition,v_old,v_new);

  v_old := E'  v_modifier:=floor((v_score-10)::numeric/2)::integer;\n'
        || E'  v_proficiency:=2+floor((v_level-1)::numeric/4)::integer;';
  v_new := v_old || E'\n'
        || E'  v_armor_rule_disadvantage := gm_s02.character_armor_roll_disadvantage(v_sheet,v_ability,NULL);\n'
        || E'  IF v_armor_rule_disadvantage THEN\n'
        || E'    v_mode := CASE WHEN v_mode=''advantage'' THEN ''normal'' ELSE ''disadvantage'' END;\n'
        || E'  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_WEAPON_ARMOR_MODE_ANCHOR_NOT_FOUND';
  END IF;
  v_definition := replace(v_definition,v_old,v_new);

  v_old := E'      ''mode'',v_mode,''encounter_id'',v_encounter.encounter_id,';
  v_new := E'      ''mode'',v_mode,''armor_rule_disadvantage'',v_armor_rule_disadvantage,\n'
        || E'      ''encounter_id'',v_encounter.encounter_id,';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_WEAPON_ARMOR_RESULT_ANCHOR_NOT_FOUND';
  END IF;
  v_definition := replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_s02_weapon_attack$;

NOTIFY pgrst,'reload schema';
COMMIT;
