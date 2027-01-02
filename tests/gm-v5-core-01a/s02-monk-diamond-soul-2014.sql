-- D&D 5e 2014 Monk Diamond Soul contract checks.
BEGIN;
DO $diamond_soul$
DECLARE
  v_monk_13 jsonb:=jsonb_build_object('class','Monk','level',13,
    'abilityScores',jsonb_build_object('str',10,'dex',10,'con',10,'int',10,'wis',10,'cha',10));
  v_monk_14 jsonb:=jsonb_build_object('class','Monk','level',14,
    'abilityScores',jsonb_build_object('str',10,'dex',10,'con',10,'int',10,'wis',10,'cha',10));
  v_ability text;
BEGIN
  IF to_regprocedure('public.s02_monk_diamond_soul_reroll_v1(text,text,uuid,uuid)') IS NULL
     OR to_regclass('gm_s02.monk_diamond_soul_receipts_2014') IS NULL
     OR NOT EXISTS (SELECT 1 FROM information_schema.columns
       WHERE table_schema='gm_s02' AND table_name='permits' AND column_name='is_saving_throw') THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_SCHEMA_MISSING';
  END IF;
  IF position('gm_combat.has_saving_throw_proficiency_2014' IN
       pg_get_functiondef('public.s02_roll_v2(text,uuid,text)'::regprocedure))=0
     OR position('is_saving_throw' IN
       pg_get_functiondef('public.s02_roll_gm_request(text,text,text,text,integer)'::regprocedure))=0
     OR position('gm_combat.has_saving_throw_proficiency_2014' IN
       pg_get_functiondef('public.s02_roll_concentration_save_v1(text,text,uuid)'::regprocedure))=0 THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_COMMON_S02_SAVE_ROLL_NOT_INTEGRATED';
  END IF;
  FOREACH v_ability IN ARRAY ARRAY['str','dex','con','int','wis','cha'] LOOP
    IF NOT gm_combat.has_saving_throw_proficiency_2014(v_monk_14,v_ability) THEN
      RAISE EXCEPTION 'DIAMOND_SOUL_LEVEL_14_MISSING_PROFICIENCY: %',v_ability;
    END IF;
  END LOOP;
  IF NOT gm_combat.has_saving_throw_proficiency_2014(v_monk_13,'str')
     OR NOT gm_combat.has_saving_throw_proficiency_2014(v_monk_13,'dex') THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_MUST_PRESERVE_BASE_MONK_PROFICIENCIES';
  END IF;
  FOREACH v_ability IN ARRAY ARRAY['con','int','wis','cha'] LOOP
    IF gm_combat.has_saving_throw_proficiency_2014(v_monk_13,v_ability) THEN
      RAISE EXCEPTION 'DIAMOND_SOUL_GRANTED_BEFORE_LEVEL_14: %',v_ability;
    END IF;
  END LOOP;
  IF has_function_privilege('anon',
       'public.s02_monk_diamond_soul_reroll_v1(text,text,uuid,uuid)','EXECUTE')
     OR has_function_privilege('service_role',
       'public.s02_monk_diamond_soul_reroll_v1(text,text,uuid,uuid)','EXECUTE')
     OR NOT has_function_privilege('authenticated',
       'public.s02_monk_diamond_soul_reroll_v1(text,text,uuid,uuid)','EXECUTE')
     OR has_table_privilege('authenticated','gm_s02.monk_diamond_soul_receipts_2014','SELECT')
     OR has_table_privilege('anon','gm_s02.monk_diamond_soul_receipts_2014','SELECT') THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_ACL_INVALID';
  END IF;
END;
$diamond_soul$;
ROLLBACK;
