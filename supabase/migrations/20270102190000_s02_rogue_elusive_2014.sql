-- D&D 5e 2014 Rogue Elusive: no attack roll has advantage against a level-18+ Rogue
-- while the Rogue is not incapacitated. Suppress advantage before disadvantage resolution
-- so Elusive never erases a real disadvantage.
BEGIN;

CREATE OR REPLACE FUNCTION gm_s02.rogue_elusive_active_2014(
  p_sheet jsonb,
  p_conditions jsonb
) RETURNS boolean
LANGUAGE sql
IMMUTABLE
SECURITY INVOKER
SET search_path=pg_catalog
AS $function$
  SELECT CASE
    WHEN jsonb_typeof(p_sheet) IS DISTINCT FROM 'object' THEN false
    WHEN translate(lower(coalesce(p_sheet->>'class',p_sheet->>'className','')),'çğıöşü','cgiosu')
           NOT IN ('rogue','duzenbaz') THEN false
    WHEN coalesce(p_sheet->>'level','') !~ '^[0-9]{1,2}$'
         OR (p_sheet->>'level')::integer NOT BETWEEN 18 AND 20 THEN false
    WHEN EXISTS (
      SELECT 1
        FROM jsonb_array_elements(
          CASE WHEN jsonb_typeof(p_conditions)='array' THEN p_conditions ELSE '[]'::jsonb END
        ) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
    ) THEN false
    ELSE true
  END;
$function$;

ALTER FUNCTION gm_s02.rogue_elusive_active_2014(jsonb,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.rogue_elusive_active_2014(jsonb,jsonb)
  FROM PUBLIC,anon,authenticated,service_role;
COMMENT ON FUNCTION gm_s02.rogue_elusive_active_2014(jsonb,jsonb) IS
  'D&D 5e 2014: level-18+ Rogue Elusive is active unless the Rogue is incapacitated.';

DO $patch_rogue_elusive_2014$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  -- Weapon attacks: remove a pre-existing advantage marker before range/cover/Dodge
  -- disadvantages are applied, and suppress incoming advantage from Reckless Attack.
  v_definition:=pg_get_functiondef('public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure);
  v_old:=E'  v_reckless_attack_incoming boolean := false;\n';
  v_new:=v_old||E'  v_elusive boolean := false;\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_ROGUE_ELUSIVE_WEAPON_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF v_target.actor_id=v_member::text OR v_target.hit_points<=0 OR EXISTS (\n'
    ||E'    SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,''[]''::jsonb)) condition(value)\n'
    ||E'     WHERE lower(coalesce(condition.value->>''condition_id'',\n'
    ||E'       condition.value->>''conditionId'',condition.value #>> ''{}''))=''unconscious''\n'
    ||E'  ) THEN\n'
    ||E'    RAISE EXCEPTION ''S02_ATTACK_TARGET_NOT_VALID'';\n'
    ||E'  END IF;\n';
  v_new:=v_old
    ||E'  v_elusive:=gm_s02.rogue_elusive_active_2014(v_target.sheet_snapshot,v_target.conditions);\n'
    ||E'  IF v_elusive AND v_mode=''advantage'' THEN v_mode:=''normal''; END IF;\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_ROGUE_ELUSIVE_WEAPON_TARGET_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='  IF v_reckless_attack_outgoing OR v_reckless_attack_incoming THEN';
  v_new:='  IF (v_reckless_attack_outgoing OR v_reckless_attack_incoming) AND NOT v_elusive THEN';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_ROGUE_ELUSIVE_WEAPON_RECKLESS_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;

  -- Spell attacks obey the same 2014 defensive feature.
  v_definition:=pg_get_functiondef('public.s02_roll_gm_spell_attack_v1(text,text,integer)'::regprocedure);
  v_old:=E'  v_reckless_attack_incoming boolean:=false;\n';
  v_new:=v_old||E'  v_elusive boolean:=false;\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_ROGUE_ELUSIVE_SPELL_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF NOT FOUND OR v_target.actor_id=v_member::text OR v_target.hit_points<=0\n'
    ||E'     OR EXISTS (\n'
    ||E'       SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,''[]''::jsonb)) condition(value)\n'
    ||E'        WHERE lower(coalesce(condition.value->>''condition_id'',\n'
    ||E'          condition.value->>''conditionId'',condition.value #>> ''{}''))=''unconscious''\n'
    ||E'     ) THEN\n'
    ||E'    RAISE EXCEPTION ''S02_SPELL_ATTACK_TARGET_NOT_VALID'';\n'
    ||E'  END IF;\n';
  v_new:=v_old
    ||E'  v_elusive:=gm_s02.rogue_elusive_active_2014(v_target.sheet_snapshot,v_target.conditions);\n'
    ||E'  IF v_elusive AND v_mode=''advantage'' THEN v_mode:=''normal''; END IF;\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_ROGUE_ELUSIVE_SPELL_TARGET_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='  IF v_reckless_attack_incoming THEN';
  v_new:='  IF v_reckless_attack_incoming AND NOT v_elusive THEN';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_ROGUE_ELUSIVE_SPELL_RECKLESS_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_rogue_elusive_2014$;

COMMIT;
