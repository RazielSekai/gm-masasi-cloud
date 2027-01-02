-- D&D 5e 2014 Rogue Reliable Talent acceptance.
BEGIN;

DO $rogue_reliable_talent$
DECLARE
  v_rogue jsonb:=jsonb_build_object('class','Rogue','level',11);
  v_rogue_10 jsonb:=jsonb_build_object('class','Rogue','level',10);
  v_fighter jsonb:=jsonb_build_object('class','Fighter','level',20);
  v_result integer;
  v_definition text;
BEGIN
  IF to_regprocedure('gm_s02.rogue_reliable_talent_natural_2014(jsonb,integer,integer)') IS NULL THEN
    RAISE EXCEPTION 'ROGUE_RELIABLE_TALENT_HELPER_MISSING';
  END IF;

  FOREACH v_result IN ARRAY ARRAY[1,2,3,4,5,6,7,8,9] LOOP
    IF gm_s02.rogue_reliable_talent_natural_2014(v_rogue,1,v_result)<>10 THEN
      RAISE EXCEPTION 'ROGUE_RELIABLE_TALENT_D20_BELOW_TEN_NOT_RAISED: %',v_result;
    END IF;
  END LOOP;
  FOREACH v_result IN ARRAY ARRAY[10,11,12,13,14,15,16,17,18,19,20] LOOP
    IF gm_s02.rogue_reliable_talent_natural_2014(v_rogue,1,v_result)<>v_result THEN
      RAISE EXCEPTION 'ROGUE_RELIABLE_TALENT_CHANGED_D20_TEN_OR_MORE: %',v_result;
    END IF;
  END LOOP;

  IF gm_s02.rogue_reliable_talent_natural_2014(v_rogue,0,4)<>4 THEN
    RAISE EXCEPTION 'ROGUE_RELIABLE_TALENT_APPLIED_WITHOUT_PROFICIENCY';
  END IF;
  IF gm_s02.rogue_reliable_talent_natural_2014(v_rogue_10,1,4)<>4 THEN
    RAISE EXCEPTION 'ROGUE_RELIABLE_TALENT_APPLIED_BEFORE_LEVEL_11';
  END IF;
  IF gm_s02.rogue_reliable_talent_natural_2014(v_fighter,2,4)<>4 THEN
    RAISE EXCEPTION 'NON_ROGUE_RECEIVED_RELIABLE_TALENT';
  END IF;
  IF gm_s02.rogue_reliable_talent_natural_2014(v_rogue,2,4)<>10 THEN
    RAISE EXCEPTION 'ROGUE_EXPERTISE_RANK_DID_NOT_RECEIVE_RELIABLE_TALENT';
  END IF;

  v_definition:=pg_get_functiondef('public.s02_roll_v2(text,uuid,text)'::regprocedure);
  IF position('gm_s02.rogue_skill_rank_2014(c,q.skill)' IN v_definition)=0
     OR position('gm_s02.rogue_reliable_talent_natural_2014(c,rank,chosen)' IN v_definition)=0
     OR position('reliable_talent_applied' IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_SKILL_ROLL_NOT_BOUND_TO_RELIABLE_TALENT';
  END IF;

  IF has_function_privilege('anon','gm_s02.rogue_reliable_talent_natural_2014(jsonb,integer,integer)','EXECUTE')
     OR has_function_privilege('authenticated','gm_s02.rogue_reliable_talent_natural_2014(jsonb,integer,integer)','EXECUTE')
     OR has_function_privilege('service_role','gm_s02.rogue_reliable_talent_natural_2014(jsonb,integer,integer)','EXECUTE') THEN
    RAISE EXCEPTION 'ROGUE_RELIABLE_TALENT_HELPER_CLIENT_GRANT_FORBIDDEN';
  END IF;
END;
$rogue_reliable_talent$;

ROLLBACK;
