-- D&D 5e 2014 Rogue Expertise: derive proficiency rank from the approved character sheet.
-- S-02 already computes skill bonuses as ability modifier + proficiency bonus * rank (0/1/2).
-- This migration makes the approved sheet's skill proficiency and Rogue Expertise choices
-- the canonical source for that rank without trusting browser-provided modifiers.
BEGIN;

CREATE OR REPLACE FUNCTION gm_s02.rogue_skill_rank_2014(
  p_character jsonb,
  p_skill text
) RETURNS integer
LANGUAGE plpgsql
IMMUTABLE
SECURITY INVOKER
SET search_path=pg_catalog
AS $function$
DECLARE
  v_legacy_rank integer:=0;
  v_proficient boolean:=false;
  v_expertise boolean:=false;
  v_class text;
  v_level integer:=1;
BEGIN
  IF p_character IS NULL OR jsonb_typeof(p_character) IS DISTINCT FROM 'object'
     OR p_skill IS NULL OR p_skill NOT IN (
       'acrobatics','animal_handling','arcana','athletics','deception','history',
       'insight','intimidation','investigation','medicine','nature','perception',
       'performance','persuasion','religion','sleight_of_hand','stealth','survival'
     ) THEN
    RETURN 0;
  END IF;

  v_class:=lower(coalesce(p_character->>'class',''));
  IF coalesce(p_character->>'level','') ~ '^[0-9]{1,2}$' THEN
    v_level:=(p_character->>'level')::integer;
  END IF;

  IF coalesce(p_character #>> array['s02SkillRanks',p_skill],'') ~ '^[0-2]$' THEN
    v_legacy_rank:=(p_character #>> array['s02SkillRanks',p_skill])::integer;
  END IF;

  -- JSON NULL must be false here: PL/pgSQL IF treats NULL as not-true,
  -- which would otherwise fall through and incorrectly grant rank 1.
  v_proficient:=coalesce(v_legacy_rank>=1,false)
    OR coalesce(jsonb_typeof(p_character->'backgroundSkillProficiencies')='array'
        AND (p_character->'backgroundSkillProficiencies') @> jsonb_build_array(p_skill),false)
    OR coalesce(jsonb_typeof(p_character->'classSkillProficiencies')='array'
        AND (p_character->'classSkillProficiencies') @> jsonb_build_array(p_skill),false)
    OR coalesce(jsonb_typeof(p_character->'skillProficiencies')='array'
        AND (p_character->'skillProficiencies') @> jsonb_build_array(p_skill),false)
    OR lower(coalesce(p_character->>'humanSkill',''))=p_skill;

  -- Preserve higher pre-existing ranks from verified server-side character records.
  IF v_legacy_rank>=2 THEN
    RETURN 2;
  END IF;
  IF NOT v_proficient THEN
    RETURN 0;
  END IF;

  -- Rogue Expertise is gained twice at level 1 and twice more at level 6.
  IF v_class IN ('rogue','haydut','düzenbaz') AND v_level>=1 THEN
    v_expertise:=
      (jsonb_typeof(p_character #> '{classChoices,rogue,expertise}')='array'
       AND (p_character #> '{classChoices,rogue,expertise}') @> jsonb_build_array(p_skill))
      OR (jsonb_typeof(p_character->'expertiseSkills')='array'
          AND (p_character->'expertiseSkills') @> jsonb_build_array(p_skill));
  END IF;

  -- Existing feat records that explicitly select Expertise also retain their rank 2.
  IF NOT v_expertise AND jsonb_typeof(p_character->'featChoices')='array' THEN
    SELECT EXISTS (
      SELECT 1
        FROM jsonb_array_elements(p_character->'featChoices') choice(value)
       WHERE lower(coalesce(choice.value->>'featId',choice.value->>'featName',''))
           IN ('feat_xge_2014_prodigy','prodigy','feat_tce_2020_skill_expert','skill_expert')
         AND lower(coalesce(choice.value #>> '{selections,expertise}',''))=p_skill
    ) INTO v_expertise;
  END IF;

  RETURN CASE WHEN v_expertise THEN 2 ELSE 1 END;
END;
$function$;

ALTER FUNCTION gm_s02.rogue_skill_rank_2014(jsonb,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.rogue_skill_rank_2014(jsonb,text)
  FROM PUBLIC,anon,authenticated,service_role;

-- Route the existing S-02 skill check calculation through the approved-sheet rank resolver.
-- This preserves the existing permit, roll, receipt, advantage/disadvantage and idempotency flow.
DO $patch_s02_skill_rank$
DECLARE
  v_definition text;
  v_old text:='rank:=coalesce((c->''s02SkillRanks''->>q.skill)::integer,0);';
  v_new text:='rank:=gm_s02.rogue_skill_rank_2014(c,q.skill);';
BEGIN
  v_definition:=pg_get_functiondef('public.s02_roll_v2(text,uuid,text)'::regprocedure);
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_ROGUE_EXPERTISE_SKILL_RANK_PATCH_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_s02_skill_rank$;

COMMIT;
