-- D&D 5e 2014 Protection: when its disadvantage reroll produces a natural 20,
-- the now-critical attack gains the additional weapon and Sneak Attack dice.
BEGIN;

CREATE OR REPLACE FUNCTION gm_s02.extend_fighter_protection_critical_damage_2014(
  p_result jsonb,
  p_extra_weapon_dice jsonb,
  p_extra_sneak_dice jsonb,
  p_gwf_rerolls jsonb
) RETURNS jsonb
LANGUAGE plpgsql
IMMUTABLE
SET search_path=pg_catalog
AS $fn$
DECLARE
  v_formula text;
  v_match text[];
  v_weapon_count integer:=0;
  v_weapon_sides integer:=0;
  v_sneak_count integer:=0;
  v_weapon_sum integer:=0;
  v_sneak_sum integer:=0;
  v_old_damage integer:=0;
  v_old_weapon_sum integer:=0;
  v_old_sneak_sum integer:=0;
BEGIN
  IF jsonb_typeof(p_result) IS DISTINCT FROM 'object'
     OR p_result->>'critical' IS DISTINCT FROM 'true'
     OR p_result->>'fighter_protection_applied' IS DISTINCT FROM 'true'
     OR p_result->>'fighter_protection_previous_mode' IS DISTINCT FROM 'advantage'
     OR coalesce(p_result->>'fighter_protection_previous_natural','')='20'
     OR p_result->>'natural' IS DISTINCT FROM '20'
     OR p_result ? 'fighter_protection_critical_dice_added'
     OR coalesce(p_result->>'damage_total','') !~ '^[0-9]{1,6}$'
     OR coalesce(p_result->>'damage_dice_total','') !~ '^[0-9]{1,6}$'
     OR coalesce(p_result->>'sneak_attack_dice_total','0') !~ '^[0-9]{1,6}$'
     OR jsonb_typeof(coalesce(p_result->'damage_dice','[]'::jsonb)) IS DISTINCT FROM 'array'
     OR jsonb_typeof(coalesce(p_result->'sneak_attack_dice','[]'::jsonb)) IS DISTINCT FROM 'array'
     OR jsonb_typeof(coalesce(p_extra_weapon_dice,'[]'::jsonb)) IS DISTINCT FROM 'array'
     OR jsonb_typeof(coalesce(p_extra_sneak_dice,'[]'::jsonb)) IS DISTINCT FROM 'array'
     OR jsonb_typeof(coalesce(p_gwf_rerolls,'[]'::jsonb)) IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_CRITICAL_PROMOTION_INPUT_INVALID';
  END IF;

  v_formula:=coalesce(p_result->>'damage_dice_formula','');
  IF v_formula='1+STR' THEN
    v_weapon_count:=0;
    v_weapon_sides:=0;
  ELSE
    v_match:=regexp_match(v_formula,'^([1-9][0-9]?)d([2-9][0-9]*)$');
    IF v_match IS NULL THEN
      RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_CRITICAL_DAMAGE_FORMULA_INVALID';
    END IF;
    v_weapon_count:=v_match[1]::integer;
    v_weapon_sides:=v_match[2]::integer;
    IF v_weapon_count>10 OR v_weapon_sides NOT IN (4,6,8,10,12,20) THEN
      RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_CRITICAL_DAMAGE_FORMULA_INVALID';
    END IF;
  END IF;

  IF jsonb_array_length(coalesce(p_extra_weapon_dice,'[]'::jsonb))<>v_weapon_count
     OR (jsonb_array_length(coalesce(p_gwf_rerolls,'[]'::jsonb))>0
         AND coalesce(p_result->>'great_weapon_fighting_eligible','false')<>'true') THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_CRITICAL_WEAPON_DICE_COUNT_INVALID';
  END IF;

  IF coalesce(p_result->>'sneak_attack_applied','false')='true' THEN
    IF coalesce(p_result->>'sneak_attack_base_dice_count','') !~ '^[1-9][0-9]?$' THEN
      RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_CRITICAL_SNEAK_DICE_COUNT_INVALID';
    END IF;
    v_sneak_count:=(p_result->>'sneak_attack_base_dice_count')::integer;
  ELSE
    v_sneak_count:=0;
  END IF;
  IF v_sneak_count>20
     OR jsonb_array_length(coalesce(p_extra_sneak_dice,'[]'::jsonb))<>v_sneak_count THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_CRITICAL_SNEAK_DICE_COUNT_INVALID';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements_text(coalesce(p_extra_weapon_dice,'[]'::jsonb)) d(value)
    WHERE d.value !~ '^[0-9]{1,3}$'
       OR d.value::integer NOT BETWEEN 1 AND greatest(v_weapon_sides,1)
  ) OR EXISTS (
    SELECT 1 FROM jsonb_array_elements_text(coalesce(p_extra_sneak_dice,'[]'::jsonb)) d(value)
    WHERE d.value !~ '^[0-9]{1,3}$' OR d.value::integer NOT BETWEEN 1 AND 6
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_CRITICAL_EXTRA_DIE_INVALID';
  END IF;

  IF EXISTS (
    SELECT 1
      FROM jsonb_array_elements(coalesce(p_gwf_rerolls,'[]'::jsonb)) r(value)
     WHERE jsonb_typeof(r.value) IS DISTINCT FROM 'object'
        OR coalesce(r.value->>'discarded','') !~ '^[12]$'
        OR coalesce(r.value->>'used','') !~ '^[0-9]{1,3}$'
        OR (r.value->>'used')::integer NOT BETWEEN 1 AND greatest(v_weapon_sides,1)
        OR coalesce(r.value->>'die_sides','') !~ '^[0-9]{1,3}$'
        OR (r.value->>'die_sides')::integer<>v_weapon_sides
        OR r.value->>'rerolled' IS DISTINCT FROM 'true'
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_CRITICAL_GWF_REROLL_INVALID';
  END IF;

  SELECT coalesce(sum(value::integer),0)
    INTO v_weapon_sum
    FROM jsonb_array_elements_text(coalesce(p_extra_weapon_dice,'[]'::jsonb)) d(value);
  SELECT coalesce(sum(value::integer),0)
    INTO v_sneak_sum
    FROM jsonb_array_elements_text(coalesce(p_extra_sneak_dice,'[]'::jsonb)) d(value);

  v_old_damage:=(p_result->>'damage_total')::integer;
  v_old_weapon_sum:=(p_result->>'damage_dice_total')::integer;
  v_old_sneak_sum:=coalesce(nullif(p_result->>'sneak_attack_dice_total','')::integer,0);

  RETURN p_result||jsonb_build_object(
    'damage_dice',coalesce(p_result->'damage_dice','[]'::jsonb)||coalesce(p_extra_weapon_dice,'[]'::jsonb),
    'damage_dice_total',v_old_weapon_sum+v_weapon_sum,
    'sneak_attack_dice',coalesce(p_result->'sneak_attack_dice','[]'::jsonb)||coalesce(p_extra_sneak_dice,'[]'::jsonb),
    'sneak_attack_dice_total',v_old_sneak_sum+v_sneak_sum,
    'sneak_attack_dice_count',CASE WHEN v_sneak_count>0 THEN v_sneak_count*2 ELSE 0 END,
    'damage_total',v_old_damage+v_weapon_sum+v_sneak_sum,
    'great_weapon_fighting_rerolls',
      coalesce(p_result->'great_weapon_fighting_rerolls','[]'::jsonb)||coalesce(p_gwf_rerolls,'[]'::jsonb),
    'fighter_protection_critical_dice_added',true,
    'fighter_protection_critical_weapon_bonus_dice',coalesce(p_extra_weapon_dice,'[]'::jsonb),
    'fighter_protection_critical_sneak_bonus_dice',coalesce(p_extra_sneak_dice,'[]'::jsonb)
  );
END;
$fn$;

ALTER FUNCTION gm_s02.extend_fighter_protection_critical_damage_2014(jsonb,jsonb,jsonb,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.extend_fighter_protection_critical_damage_2014(jsonb,jsonb,jsonb,jsonb)
  FROM PUBLIC,anon,authenticated,service_role;

DO $patch_fighter_protection_critical_promotion$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=replace(
    pg_get_functiondef('public.s02_fighter_protection_v1(text,text,uuid,uuid)'::regprocedure),
    E'\r',''
  );

  v_old:=$old$
  v_old_total integer;
BEGIN
$old$;
  v_new:=$new$
  v_old_total integer;
  v_formula text;
  v_match text[];
  v_weapon_count integer:=0;
  v_weapon_sides integer:=0;
  v_sneak_count integer:=0;
  v_extra_weapon_dice jsonb:='[]'::jsonb;
  v_extra_sneak_dice jsonb:='[]'::jsonb;
  v_gwf_rerolls jsonb:='[]'::jsonb;
  v_gwf_die_result jsonb;
  v_natural_die integer;
  v_ordinality integer;
BEGIN
$new$;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_CRITICAL_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$
  v_result:=gm_s02.resolve_fighter_protection_roll_2014(
    v_roll_request.rpc_result->'result',
    1+floor(random()*20)::integer
  );
  v_old_total:=coalesce((v_result->>'fighter_protection_previous_total')::integer,0);
$old$;
  v_new:=$new$
  v_result:=gm_s02.resolve_fighter_protection_roll_2014(
    v_roll_request.rpc_result->'result',
    1+floor(random()*20)::integer
  );
  v_old_total:=coalesce((v_result->>'fighter_protection_previous_total')::integer,0);

  -- Advantage canceled by Protection can turn a non-critical hit into a
  -- natural-20 critical. Roll its additional weapon and Sneak Attack dice.
  IF v_result->>'critical'='true'
     AND v_result->>'fighter_protection_previous_mode'='advantage'
     AND coalesce(v_result->>'fighter_protection_previous_natural','')<>'20' THEN
    v_formula:=coalesce(v_result->>'damage_dice_formula','');
    IF v_formula='1+STR' THEN
      v_weapon_count:=0;
      v_weapon_sides:=0;
    ELSE
      v_match:=regexp_match(v_formula,'^([1-9][0-9]?)d([2-9][0-9]*)$');
      IF v_match IS NULL THEN
        RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_CRITICAL_DAMAGE_FORMULA_INVALID';
      END IF;
      v_weapon_count:=v_match[1]::integer;
      v_weapon_sides:=v_match[2]::integer;
      IF v_weapon_count>10 OR v_weapon_sides NOT IN (4,6,8,10,12,20) THEN
        RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_CRITICAL_DAMAGE_FORMULA_INVALID';
      END IF;
    END IF;

    v_sneak_count:=CASE WHEN coalesce(v_result->>'sneak_attack_applied','false')='true'
      THEN coalesce(nullif(v_result->>'sneak_attack_base_dice_count','')::integer,0)
      ELSE 0 END;
    IF v_sneak_count<0 OR v_sneak_count>20 THEN
      RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_CRITICAL_SNEAK_DICE_COUNT_INVALID';
    END IF;

    FOR v_ordinality IN 1..v_weapon_count LOOP
      v_natural_die:=1+floor(random()*v_weapon_sides)::integer;
      IF coalesce(v_result->>'great_weapon_fighting_eligible','false')='true'
         AND v_natural_die IN (1,2) THEN
        v_gwf_die_result:=gm_s02.resolve_great_weapon_fighting_die_2014(
          v_natural_die,1+floor(random()*v_weapon_sides)::integer,v_weapon_sides
        );
        v_gwf_rerolls:=v_gwf_rerolls||jsonb_build_array(v_gwf_die_result);
        v_natural_die:=(v_gwf_die_result->>'used')::integer;
      END IF;
      v_extra_weapon_dice:=v_extra_weapon_dice||jsonb_build_array(v_natural_die);
    END LOOP;

    FOR v_ordinality IN 1..v_sneak_count LOOP
      v_extra_sneak_dice:=v_extra_sneak_dice||jsonb_build_array(1+floor(random()*6)::integer);
    END LOOP;

    v_result:=gm_s02.extend_fighter_protection_critical_damage_2014(
      v_result,v_extra_weapon_dice,v_extra_sneak_dice,v_gwf_rerolls
    );
  END IF;
$old$;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_CRITICAL_ROLL_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_fighter_protection_critical_promotion$;

NOTIFY pgrst,'reload schema';
COMMIT;
