-- D&D 5e 2014 Rogue Reliable Talent: proficient skill checks treat a d20 result below 10 as 10.
BEGIN;

CREATE OR REPLACE FUNCTION gm_s02.rogue_reliable_talent_natural_2014(
  p_character jsonb,
  p_skill_rank integer,
  p_natural integer
) RETURNS integer
LANGUAGE plpgsql
IMMUTABLE
SECURITY INVOKER
SET search_path=pg_catalog
AS $function$
DECLARE
  v_class text;
  v_level integer:=1;
BEGIN
  IF p_natural IS NULL OR p_natural NOT BETWEEN 1 AND 20 THEN
    RAISE EXCEPTION 'ROGUE_RELIABLE_TALENT_NATURAL_INVALID';
  END IF;
  IF p_skill_rank IS NULL OR p_skill_rank NOT BETWEEN 0 AND 2 THEN
    RAISE EXCEPTION 'ROGUE_RELIABLE_TALENT_RANK_INVALID';
  END IF;
  IF p_character IS NULL OR jsonb_typeof(p_character) IS DISTINCT FROM 'object' THEN
    RETURN p_natural;
  END IF;
  v_class:=lower(coalesce(p_character->>'class',''));
  IF coalesce(p_character->>'level','') ~ '^[0-9]{1,2}$' THEN
    v_level:=(p_character->>'level')::integer;
  END IF;
  IF v_class IN ('rogue','haydut','düzenbaz')
     AND v_level>=11 AND p_skill_rank>0 AND p_natural<=9 THEN
    RETURN 10;
  END IF;
  RETURN p_natural;
END;
$function$;

ALTER FUNCTION gm_s02.rogue_reliable_talent_natural_2014(jsonb,integer,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.rogue_reliable_talent_natural_2014(jsonb,integer,integer)
  FROM PUBLIC,anon,authenticated,service_role;

DO $patch_reliable_talent$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
  v_position integer;
BEGIN
  v_definition:=pg_get_functiondef('public.s02_roll_v2(text,uuid,text)'::regprocedure);

  -- Add feature bookkeeping before the function body without depending on
  -- the exact order/spacing of existing save proficiency declarations.
  v_old:=E'\\nbegin\\n';
  v_new:=E'\\n  v_natural_before_features integer;\\n'
    ||E'  v_reliable_talent_applied boolean:=false;\\n'
    ||E'begin\\n';
  v_position:=position(v_old IN lower(v_definition));
  IF v_position=0 THEN
    RAISE EXCEPTION 'S02_RELIABLE_TALENT_BODY_ANCHOR_MISSING';
  END IF;
  v_definition:=overlay(v_definition placing v_new from v_position for length(v_old));

  v_old:=E'  chosen:=case q.mode when ''advantage'' then greatest(a,d) when ''disadvantage'' then least(a,d) else a end;';
  v_new:=v_old||E'\n  v_natural_before_features:=chosen;\n'
    ||E'  IF q.skill IS NOT NULL AND rank>0 THEN\n'
    ||E'    chosen:=gm_s02.rogue_reliable_talent_natural_2014(c,rank,chosen);\n'
    ||E'    v_reliable_talent_applied:=chosen<>v_natural_before_features;\n'
    ||E'  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_RELIABLE_TALENT_ROLL_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'''natural'',chosen,''natural_20'',chosen=20,''natural_1'',chosen=1,''ability'',q.ability,';
  v_new:=E'''natural'',chosen,''rolled_natural'',v_natural_before_features,'
    ||E'''reliable_talent_applied'',v_reliable_talent_applied,'
    ||E'''natural_20'',chosen=20,''natural_1'',chosen=1,''ability'',q.ability,';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_RELIABLE_TALENT_RECEIPT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_reliable_talent$;

COMMIT;
