-- D&D 5e 2014 Rogue Expertise rank resolution acceptance.
BEGIN;

DO $rogue_expertise$
DECLARE
  v_character jsonb;
  v_rank integer;
  v_definition text;
BEGIN
  IF to_regprocedure('gm_s02.rogue_skill_rank_2014(jsonb,text)') IS NULL THEN
    RAISE EXCEPTION 'ROGUE_EXPERTISE_RANK_HELPER_MISSING';
  END IF;

  v_character:=jsonb_build_object(
    'class','Rogue','level',1,
    'backgroundSkillProficiencies',jsonb_build_array('perception'),
    'classSkillProficiencies',jsonb_build_array('acrobatics','stealth','sleight_of_hand','investigation'),
    'classChoices',jsonb_build_object('rogue',jsonb_build_object(
      'version',1,'expertise',jsonb_build_array('stealth','perception')
    ))
  );

  v_rank:=gm_s02.rogue_skill_rank_2014(v_character,'stealth');
  IF v_rank<>2 THEN RAISE EXCEPTION 'ROGUE_LEVEL1_EXPERTISE_NOT_DOUBLE_PROFICIENT: %',v_rank; END IF;
  v_rank:=gm_s02.rogue_skill_rank_2014(v_character,'perception');
  IF v_rank<>2 THEN RAISE EXCEPTION 'ROGUE_BACKGROUND_SKILL_EXPERTISE_NOT_DOUBLE_PROFICIENT: %',v_rank; END IF;
  v_rank:=gm_s02.rogue_skill_rank_2014(v_character,'acrobatics');
  IF v_rank<>1 THEN RAISE EXCEPTION 'ROGUE_NORMAL_PROFICIENCY_RANK_INVALID: %',v_rank; END IF;
  v_rank:=gm_s02.rogue_skill_rank_2014(v_character,'deception');
  IF v_rank<>0 THEN RAISE EXCEPTION 'ROGUE_UNPROFICIENT_SKILL_RECEIVED_PROFICIENCY: %',v_rank; END IF;

  -- Expertise never grants proficiency to a skill the character does not possess.
  v_character:=jsonb_set(v_character,'{classChoices,rogue,expertise}',
    jsonb_build_array('deception','stealth'),true);
  v_rank:=gm_s02.rogue_skill_rank_2014(v_character,'deception');
  IF v_rank<>0 THEN RAISE EXCEPTION 'ROGUE_EXPERTISE_BYPASSED_PROFICIENCY_PREREQUISITE: %',v_rank; END IF;

  -- A non-Rogue cannot inherit the Rogue class-choice payload as Expertise.
  v_character:=jsonb_set(v_character,'{class}','"Fighter"'::jsonb,true);
  v_rank:=gm_s02.rogue_skill_rank_2014(v_character,'stealth');
  IF v_rank<>1 THEN RAISE EXCEPTION 'NON_ROGUE_GOT_ROGUE_EXPERTISE: %',v_rank; END IF;

  -- The level-6 increase is represented by the same four-entry approved-sheet list.
  v_character:=jsonb_set(v_character,'{class}','"Rogue"'::jsonb,true);
  v_character:=jsonb_set(v_character,'{level}','6'::jsonb,true);
  v_character:=jsonb_set(v_character,'{classChoices,rogue,expertise}',
    jsonb_build_array('stealth','perception','acrobatics','sleight_of_hand'),true);
  v_rank:=gm_s02.rogue_skill_rank_2014(v_character,'acrobatics');
  IF v_rank<>2 THEN RAISE EXCEPTION 'ROGUE_LEVEL6_ADDITIONAL_EXPERTISE_NOT_APPLIED: %',v_rank; END IF;

  -- Existing verified rank-2 sheet projections remain backward compatible.
  v_character:=jsonb_build_object('class','Rogue','level',1,
    's02SkillRanks',jsonb_build_object('investigation',2));
  v_rank:=gm_s02.rogue_skill_rank_2014(v_character,'investigation');
  IF v_rank<>2 THEN RAISE EXCEPTION 'ROGUE_LEGACY_RANK2_NOT_PRESERVED: %',v_rank; END IF;

  v_definition:=pg_get_functiondef('public.s02_roll_v2(text,uuid,text)'::regprocedure);
  IF position('gm_s02.rogue_skill_rank_2014(c,q.skill)' IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_SKILL_ROLL_NOT_BOUND_TO_APPROVED_EXPERTISE_RANK';
  END IF;

  IF has_function_privilege('anon','gm_s02.rogue_skill_rank_2014(jsonb,text)','EXECUTE')
     OR has_function_privilege('authenticated','gm_s02.rogue_skill_rank_2014(jsonb,text)','EXECUTE')
     OR has_function_privilege('service_role','gm_s02.rogue_skill_rank_2014(jsonb,text)','EXECUTE') THEN
    RAISE EXCEPTION 'ROGUE_EXPERTISE_HELPER_CLIENT_GRANT_FORBIDDEN';
  END IF;
END;
$rogue_expertise$;

ROLLBACK;
