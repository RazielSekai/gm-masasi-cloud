-- D&D 5e 2014 Fighter Fighting Styles: class-level choice, approval,
-- style resolvers, Great Weapon Fighting one-time reroll and API ACL.
BEGIN;

DO $fighter_style_acceptance$
DECLARE
  v_weapon jsonb;
  v_die jsonb;
  v_definition text;
  v_rpc regprocedure:=to_regprocedure('public.s02_fighter_set_fighting_styles_v1(text,text,text[])');
BEGIN
  IF gm_s02.fighter_action_surge_level_2014(
    '{"class":"Fighter","level":1}'::jsonb
  )<>1 THEN
    RAISE EXCEPTION 'FIGHTER_STYLE_PRIMARY_CLASS_LEVEL_NOT_RECOGNIZED';
  END IF;
  IF gm_s02.fighter_action_surge_level_2014(
    '{"class":"Rogue","level":12,"classLevels":[{"class":"Rogue","level":10},{"class":"Fighter","level":2}]}'::jsonb
  )<>2 THEN
    RAISE EXCEPTION 'FIGHTER_STYLE_MULTICLASS_LEVEL_MUST_USE_FIGHTER_LEVEL';
  END IF;
  IF gm_s02.fighter_action_surge_level_2014(
    '{"class":"Fighter","level":12,"classLevels":[{"class":"Rogue","level":12}]}'::jsonb
  )<>0 THEN
    RAISE EXCEPTION 'FIGHTER_STYLE_EXPLICIT_CLASS_LEVELS_MUST_BE_AUTHORITATIVE';
  END IF;

  IF NOT gm_s02.fighter_fighting_style_is_valid_2014('archery')
     OR NOT gm_s02.fighter_fighting_style_is_valid_2014('defense')
     OR NOT gm_s02.fighter_fighting_style_is_valid_2014('dueling')
     OR NOT gm_s02.fighter_fighting_style_is_valid_2014('great_weapon_fighting')
     OR NOT gm_s02.fighter_fighting_style_is_valid_2014('two_weapon_fighting')
     OR gm_s02.fighter_fighting_style_is_valid_2014('protection') THEN
    RAISE EXCEPTION 'FIGHTER_STYLE_2014_SUPPORTED_SELECTION_SET_INVALID';
  END IF;

  IF NOT gm_s02.character_has_great_weapon_fighting_style_2014(
       '{"fighterFightingStyles":["great_weapon_fighting"]}'::jsonb
     ) THEN
    RAISE EXCEPTION 'GREAT_WEAPON_FIGHTING_ARRAY_STYLE_NOT_RECOGNIZED';
  END IF;
  IF NOT gm_s02.character_has_two_weapon_fighting_style(
       '{"fighterFightingStyles":["two_weapon_fighting"]}'::jsonb
     ) THEN
    RAISE EXCEPTION 'TWO_WEAPON_FIGHTING_ARRAY_STYLE_NOT_RECOGNIZED';
  END IF;

  v_weapon:='{"snapshot":{"properties":["TWO-HANDED"]}}'::jsonb;
  IF NOT gm_s02.great_weapon_fighting_eligible_2014(
       '{"fighterFightingStyles":["great_weapon_fighting"]}'::jsonb,v_weapon,false
     ) THEN
    RAISE EXCEPTION 'GREAT_WEAPON_FIGHTING_CANONICAL_TWO_HANDED_PROPERTY_NOT_RECOGNIZED';
  END IF;
  v_weapon:='{"snapshot":{"properties":["2H"]}}'::jsonb;
  IF NOT gm_s02.great_weapon_fighting_eligible_2014(
       '{"fighterFightingStyles":["great_weapon_fighting"]}'::jsonb,v_weapon,false
     ) THEN
    RAISE EXCEPTION 'GREAT_WEAPON_FIGHTING_TWO_HANDED_MELEE_NOT_ELIGIBLE';
  END IF;
  v_weapon:='{"twoHanded":true,"snapshot":{"properties":["V"]}}'::jsonb;
  IF NOT gm_s02.great_weapon_fighting_eligible_2014(
       '{"fighterFightingStyles":["great_weapon_fighting"]}'::jsonb,v_weapon,false
     ) THEN
    RAISE EXCEPTION 'GREAT_WEAPON_FIGHTING_VERSATILE_TWO_HANDED_GRIP_NOT_ELIGIBLE';
  END IF;
  v_weapon:='{"twoHanded":false,"snapshot":{"properties":["V"]}}'::jsonb;
  IF gm_s02.great_weapon_fighting_eligible_2014(
       '{"fighterFightingStyles":["great_weapon_fighting"]}'::jsonb,v_weapon,false
     ) THEN
    RAISE EXCEPTION 'GREAT_WEAPON_FIGHTING_VERSATILE_ONE_HANDED_GRIP_MUST_NOT_APPLY';
  END IF;
  v_weapon:='{"snapshot":{"properties":["V"]}}'::jsonb;
  IF gm_s02.great_weapon_fighting_eligible_2014(
       '{"fighterFightingStyles":["great_weapon_fighting"]}'::jsonb,v_weapon,false
     ) THEN
    RAISE EXCEPTION 'GREAT_WEAPON_FIGHTING_ONE_HANDED_GRIP_MUST_NOT_APPLY';
  END IF;
  v_weapon:='{"snapshot":{"properties":["2H"]}}'::jsonb;
  IF gm_s02.great_weapon_fighting_eligible_2014(
       '{"fighterFightingStyles":["great_weapon_fighting"]}'::jsonb,v_weapon,true
     ) THEN
    RAISE EXCEPTION 'GREAT_WEAPON_FIGHTING_RANGED_WEAPON_MUST_NOT_APPLY';
  END IF;
  IF gm_s02.great_weapon_fighting_eligible_2014(
       '{"fighterFightingStyles":["archery"]}'::jsonb,v_weapon,false
     ) THEN
    RAISE EXCEPTION 'GREAT_WEAPON_FIGHTING_REQUIRES_APPROVED_STYLE';
  END IF;

  -- One low die is rerolled exactly once. The replacement is used even if it
  -- is another 1 or 2; a non-low original result is never rerolled.
  v_die:=gm_s02.resolve_great_weapon_fighting_die_2014(1,2,6);
  IF v_die->>'used'<>'2' OR v_die->>'discarded'<>'1'
     OR v_die->>'rerolled'<>'true' THEN
    RAISE EXCEPTION 'GREAT_WEAPON_FIGHTING_LOW_DIE_REROLL_RESULT_INVALID';
  END IF;
  v_die:=gm_s02.resolve_great_weapon_fighting_die_2014(2,1,8);
  IF v_die->>'used'<>'1' OR v_die->>'discarded'<>'2'
     OR v_die->>'rerolled'<>'true' THEN
    RAISE EXCEPTION 'GREAT_WEAPON_FIGHTING_REPLACEMENT_LOW_DIE_MUST_BE_USED_ONCE';
  END IF;
  v_die:=gm_s02.resolve_great_weapon_fighting_die_2014(3,NULL,6);
  IF v_die->>'used'<>'3' OR v_die->>'rerolled'<>'false' THEN
    RAISE EXCEPTION 'GREAT_WEAPON_FIGHTING_MUST_KEEP_NON_LOW_DIE';
  END IF;

  v_definition:=pg_get_functiondef('public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure);
  IF position('great_weapon_fighting_eligible_2014' IN v_definition)=0
     OR position('great_weapon_fighting_rerolls' IN v_definition)=0
     OR position('resolve_great_weapon_fighting_die_2014' IN v_definition)=0 THEN
    RAISE EXCEPTION 'GREAT_WEAPON_FIGHTING_NOT_WIRED_TO_AUTHORITATIVE_ATTACK_RECEIPT';
  END IF;
  v_definition:=pg_get_functiondef('gm_s02.character_armor_class_2014(jsonb)'::regprocedure);
  IF position('fighterFightingStyles' IN v_definition)=0 THEN
    RAISE EXCEPTION 'FIGHTER_DEFENSE_STYLE_NOT_WIRED_TO_AUTHORITATIVE_AC';
  END IF;
  v_definition:=pg_get_functiondef('gm_s02.character_has_two_weapon_fighting_style(jsonb)'::regprocedure);
  IF position('fighterFightingStyles' IN v_definition)=0 THEN
    RAISE EXCEPTION 'FIGHTER_TWO_WEAPON_STYLE_NOT_WIRED_TO_AUTHORITATIVE_DAMAGE';
  END IF;
  v_definition:=pg_get_functiondef('public.s02_snapshot(text,text)'::regprocedure);
  IF position('fighterFightingStylesApproved' IN v_definition)=0 THEN
    RAISE EXCEPTION 'FIGHTER_APPROVED_STYLE_SNAPSHOT_FIELD_MISSING';
  END IF;

  IF v_rpc IS NULL
     OR NOT (SELECT prosecdef FROM pg_proc WHERE oid=v_rpc)
     OR NOT has_function_privilege('authenticated',v_rpc,'EXECUTE')
     OR has_function_privilege('anon',v_rpc,'EXECUTE') THEN
    RAISE EXCEPTION 'FIGHTER_STYLE_SELECTION_RPC_ACL_INVALID';
  END IF;
END;
$fighter_style_acceptance$;

ROLLBACK;
