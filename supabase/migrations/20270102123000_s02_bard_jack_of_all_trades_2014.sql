-- D&D 5e 2014 Bard: Jack of All Trades (Her İşten Anlar).
-- The half-proficiency bonus applies only to ability checks and initiative,
-- never to saving throws or checks that already include proficiency.
BEGIN;

CREATE OR REPLACE FUNCTION gm_s02.bard_jack_of_all_trades_bonus_2014(
  p_character jsonb,
  p_skill text,
  p_permit_content text
) RETURNS integer
LANGUAGE plpgsql
IMMUTABLE
SET search_path=pg_catalog
AS $fn$
DECLARE
  v_class text:=lower(translate(coalesce(p_character->>'class',''),'çğıöşü','cgiosu'));
  v_level integer;
  v_skill_rank integer:=0;
  v_proficiency integer;
BEGIN
  IF v_class NOT IN ('bard','ozan','buyucu ozan')
     OR coalesce(p_character->>'level','') !~ '^[1-9][0-9]?$' THEN
    RETURN 0;
  END IF;
  v_level:=(p_character->>'level')::integer;
  IF v_level NOT BETWEEN 2 AND 20 THEN RETURN 0; END IF;

  -- The signed permit content binds the d20 to its GM-issued intent.
  -- Kurtarma atışları are intentionally excluded; initiative is a DEX check.
  IF position('|kontrol|' IN coalesce(p_permit_content,''))=0
     AND position('INISIYATIF_ISTEGI|' IN coalesce(p_permit_content,''))=0 THEN
    RETURN 0;
  END IF;

  IF p_skill IS NOT NULL THEN
    IF jsonb_typeof(p_character->'s02SkillRanks')='object'
       AND coalesce(p_character->'s02SkillRanks'->>p_skill,'') ~ '^[0-2]$' THEN
      v_skill_rank:=(p_character->'s02SkillRanks'->>p_skill)::integer;
    END IF;
  END IF;
  IF v_skill_rank>0 THEN RETURN 0; END IF;

  v_proficiency:=2+floor((v_level-1)::numeric/4)::integer;
  RETURN floor(v_proficiency/2)::integer;
END;
$fn$;

ALTER FUNCTION gm_s02.bard_jack_of_all_trades_bonus_2014(jsonb,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.bard_jack_of_all_trades_bonus_2014(jsonb,text,text)
  FROM PUBLIC,anon,authenticated,service_role;

DO $patch_bard_jack_of_all_trades$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=replace(
    pg_get_functiondef('public.s02_roll_v2(text,uuid,text)'::regprocedure),
    E'\r',''
  );

  v_old:='  a integer; d integer; chosen integer; res jsonb; rid uuid;';
  v_new:='  a integer; d integer; chosen integer; res jsonb; rid uuid;'
    || E'\n  jack_bonus integer:=0;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_JACK_VARIABLE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='  a:=1+floor(random()*20)::integer;';
  v_new:='  jack_bonus:=gm_s02.bard_jack_of_all_trades_bonus_2014(c,q.skill,p_content);'
    || E'\n  a:=1+floor(random()*20)::integer;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_JACK_ROLL_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- Production already carries a separate saving-throw bonus in s02_roll_v2.
  -- Prefer that newer result shape so Bard's half-proficiency bonus augments
  -- the ordinary ability/skill modifier without replacing the saving bonus.
  v_old:=E'''modifier'',ab+prof*rank+v_save_bonus,''total'',chosen+ab+prof*rank+v_save_bonus,''mode'',q.mode);';
  IF position(v_old IN v_definition)>0 THEN
    v_new:=E'''modifier'',ab+prof*rank+v_save_bonus+jack_bonus,'
      ||E'''total'',chosen+ab+prof*rank+v_save_bonus+jack_bonus,'
      ||E'''jack_of_all_trades_bonus'',jack_bonus,''mode'',q.mode);';
    v_definition:=replace(v_definition,v_old,v_new);
  ELSE
    -- Older S-02 fixtures do not have the explicit saving_throw_bonus term.
    v_old:='''modifier'',ab+prof*rank,''total'',chosen+ab+prof*rank,''mode'',q.mode);';
    v_new:='''modifier'',ab+prof*rank+jack_bonus,'
      ||E'''total'',chosen+ab+prof*rank+jack_bonus,'
      ||E'''jack_of_all_trades_bonus'',jack_bonus,''mode'',q.mode);';
    IF position(v_old IN v_definition)=0 THEN
      RAISE EXCEPTION 'S02_BARD_JACK_RESULT_ANCHOR_MISSING';
    END IF;
    v_definition:=replace(v_definition,v_old,v_new);
  END IF;

  EXECUTE v_definition;
END
$patch_bard_jack_of_all_trades$;

COMMENT ON FUNCTION gm_s02.bard_jack_of_all_trades_bonus_2014(jsonb,text,text)
  IS '2014 Bard Jack of All Trades: half proficiency bonus on unproficient ability checks and initiative only.';
NOTIFY pgrst,'reload schema';
COMMIT;
