-- D&D 5e 2014 Monk: Purity of Body (level 10).
-- Poison damage and the Poisoned condition are blocked. Disease-origin
-- condition effects must be marked with applied_by='disease' or 'disease:<id>'.
-- The Combat Owner remains the sole authority for damage and condition changes.
BEGIN;

CREATE OR REPLACE FUNCTION gm_combat.monk_purity_of_body_2014(p_sheet jsonb)
RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
PARALLEL SAFE
SET search_path=pg_catalog
AS $fn$
DECLARE
  v_class text;
  v_level integer;
BEGIN
  IF jsonb_typeof(p_sheet) IS DISTINCT FROM 'object' THEN
    RETURN false;
  END IF;

  v_class:=translate(lower(btrim(coalesce(p_sheet->>'class',''))),'çğıöşü','cgiosu');
  IF v_class NOT IN ('monk','kesis') THEN
    RETURN false;
  END IF;
  IF coalesce(p_sheet->>'level','') !~ '^[0-9]{1,2}$' THEN
    RETURN false;
  END IF;

  v_level:=(p_sheet->>'level')::integer;
  RETURN v_level BETWEEN 10 AND 20;
END;
$fn$;

ALTER FUNCTION gm_combat.monk_purity_of_body_2014(jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_combat.monk_purity_of_body_2014(jsonb)
  FROM PUBLIC,anon,authenticated,service_role;
COMMENT ON FUNCTION gm_combat.monk_purity_of_body_2014(jsonb) IS
  'D&D 5e 2014 Monk level 10 Purity of Body eligibility. Internal Combat Owner helper only.';

DO $purity_patch$
DECLARE
  v_definition text;
  v_old_damage text;
  v_new_damage text;
  v_old_condition text;
  v_new_condition text;
  v_pos integer;
BEGIN
  SELECT pg_get_functiondef(
    'public.gm_v5_apply_combat_effects_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text,jsonb)'::regprocedure
  ) INTO v_definition;

  v_old_damage:=$old$
      v_immune:=coalesce(v_def->'damageImmunities','[]'::jsonb) ? v_damage_type;
$old$;
  v_new_damage:=$new$
      v_immune:=coalesce(v_def->'damageImmunities','[]'::jsonb) ? v_damage_type;
      IF v_state.actor_type='player'
         AND v_damage_type='poison'
         AND gm_combat.monk_purity_of_body_2014(v_state.sheet_snapshot) THEN
        v_immune:=true;
      END IF;
$new$;

  v_pos:=position(v_old_damage IN v_definition);
  IF v_pos=0
     OR position(v_old_damage IN substring(v_definition FROM v_pos+length(v_old_damage)))>0 THEN
    RAISE EXCEPTION 'S02_MONK_PURITY_DAMAGE_PATCH_ANCHOR_INVALID';
  END IF;
  v_definition:=replace(v_definition,v_old_damage,v_new_damage);

  v_old_condition:=$old$
        IF coalesce(v_def->'conditionImmunities','[]'::jsonb) ? v_condition THEN
$old$;
  v_new_condition:=$new$
        IF coalesce(v_def->'conditionImmunities','[]'::jsonb) ? v_condition
           OR (
             v_state.actor_type='player'
             AND gm_combat.monk_purity_of_body_2014(v_state.sheet_snapshot)
             AND (
               v_condition='poisoned'
               OR lower(btrim(coalesce(v_effect->>'applied_by','')))='disease'
               OR left(lower(btrim(coalesce(v_effect->>'applied_by',''))),8)='disease:'
             )
           ) THEN
$new$;

  v_pos:=position(v_old_condition IN v_definition);
  IF v_pos=0
     OR position(v_old_condition IN substring(v_definition FROM v_pos+length(v_old_condition)))>0 THEN
    RAISE EXCEPTION 'S02_MONK_PURITY_CONDITION_PATCH_ANCHOR_INVALID';
  END IF;
  v_definition:=replace(v_definition,v_old_condition,v_new_condition);

  EXECUTE v_definition;

  IF position('gm_combat.monk_purity_of_body_2014' IN pg_get_functiondef(
       'public.gm_v5_apply_combat_effects_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text,jsonb)'::regprocedure
     ))=0 THEN
    RAISE EXCEPTION 'S02_MONK_PURITY_COMBAT_OWNER_WIRING_INVALID';
  END IF;
END;
$purity_patch$;

COMMIT;
