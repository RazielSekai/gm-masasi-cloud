-- D&D 5e 2014 Rogue Slippery Mind: Wisdom saving throw proficiency at Rogue 15.
-- Additive patch to the common saving-throw resolver; preserves Monk Diamond Soul,
-- class proficiencies and the Resilient feat path.
BEGIN;

DO $patch_rogue_slippery_mind$
DECLARE
  v_definition text;
  v_anchor text;
  v_patch text;
BEGIN
  v_definition:=pg_get_functiondef(
    'gm_combat.has_saving_throw_proficiency_2014(jsonb,text)'::regprocedure
  );

  v_anchor:='  v_prof:=coalesce(';
  v_patch:=E'  IF v_class IN (''rogue'',''duzenbaz'')\n'
    ||E'     AND coalesce(p_sheet->>''level'','''') ~ ''^[0-9]{1,2}$'' THEN\n'
    ||E'    v_level:=(p_sheet->>''level'')::integer;\n'
    ||E'    IF v_level BETWEEN 15 AND 20 AND v_ability=''wis'' THEN RETURN true; END IF;\n'
    ||E'  END IF;\n\n';
  IF position('v_class IN (''rogue'',''duzenbaz'')' IN v_definition)=0 THEN
    IF position(v_anchor IN v_definition)=0 THEN
      RAISE EXCEPTION 'S02_ROGUE_SLIPPERY_MIND_PROFICIENCY_ANCHOR_MISSING';
    END IF;
    v_definition:=replace(v_definition,v_anchor,v_patch||v_anchor);
    EXECUTE v_definition;
  END IF;
END;
$patch_rogue_slippery_mind$;

COMMIT;
