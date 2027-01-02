-- D&D 5e 2014 Rogue Slippery Mind: Wisdom saving throw proficiency at Rogue 15.
BEGIN;

DO $patch_rogue_slippery_mind$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'gm_combat.has_saving_throw_proficiency_2014(jsonb,text)'::regprocedure
  );
  v_old:=E'  IF v_class IN (''monk'',''kesis'',''kesish'')\n'
    ||E'     AND coalesce(p_sheet->>''level'','''') ~ ''^[0-9]{1,2}$'' THEN\n'
    ||E'    v_level:=(p_sheet->>''level'')::integer;\n'
    ||E'    IF v_level BETWEEN 14 AND 20 THEN RETURN true; END IF;\n'
    ||E'  END IF;\n';
  v_new:=v_old
    ||E'  IF v_class IN (''rogue'',''duzenbaz'')\n'
    ||E'     AND coalesce(p_sheet->>''level'','''') ~ ''^[0-9]{1,2}$'' THEN\n'
    ||E'    v_level:=(p_sheet->>''level'')::integer;\n'
    ||E'    IF v_level BETWEEN 15 AND 20 AND v_ability=''wis'' THEN RETURN true; END IF;\n'
    ||E'  END IF;\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_ROGUE_SLIPPERY_MIND_PATCH_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_rogue_slippery_mind$;

COMMIT;
