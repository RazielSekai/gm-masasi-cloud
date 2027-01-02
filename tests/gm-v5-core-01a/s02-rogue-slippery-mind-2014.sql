-- D&D 5e 2014 Rogue Slippery Mind acceptance.
BEGIN;
DO $rogue_slippery_mind$
DECLARE
  v_rogue14 jsonb:=jsonb_build_object('class','Rogue','level',14,'abilityScores',jsonb_build_object('dex',16,'wis',12));
  v_rogue15 jsonb:=jsonb_build_object('class','Rogue','level',15,'abilityScores',jsonb_build_object('dex',16,'wis',12));
  v_rogue20 jsonb:=jsonb_build_object('class','Düzenbaz','level',20,'abilityScores',jsonb_build_object('dex',16,'wis',12));
  v_monk14 jsonb:=jsonb_build_object('class','Monk','level',14,'abilityScores',jsonb_build_object('wis',12));
  v_monk13 jsonb:=jsonb_build_object('class','Monk','level',13,'abilityScores',jsonb_build_object('wis',12));
  v_fighter20 jsonb:=jsonb_build_object('class','Fighter','level',20,'abilityScores',jsonb_build_object('wis',12));
BEGIN
  IF NOT gm_combat.has_saving_throw_proficiency_2014(v_rogue15,'wis')
     OR NOT gm_combat.has_saving_throw_proficiency_2014(v_rogue20,'wis') THEN
    RAISE EXCEPTION 'S02_ROGUE_SLIPPERY_MIND_LEVEL15_WISDOM_PROFICIENCY_MISSING';
  END IF;
  IF gm_combat.has_saving_throw_proficiency_2014(v_rogue14,'wis') THEN
    RAISE EXCEPTION 'S02_ROGUE_SLIPPERY_MIND_GRANTED_BEFORE_LEVEL15';
  END IF;
  IF gm_combat.has_saving_throw_proficiency_2014(v_rogue15,'str')
     OR gm_combat.has_saving_throw_proficiency_2014(v_rogue15,'dex')
     OR gm_combat.has_saving_throw_proficiency_2014(v_rogue15,'con')
     OR gm_combat.has_saving_throw_proficiency_2014(v_rogue15,'int')
     OR gm_combat.has_saving_throw_proficiency_2014(v_rogue15,'cha') THEN
    RAISE EXCEPTION 'S02_ROGUE_SLIPPERY_MIND_GRANTED_NON_WISDOM_SAVE';
  END IF;
  IF NOT gm_combat.has_saving_throw_proficiency_2014(v_monk14,'str')
     OR NOT gm_combat.has_saving_throw_proficiency_2014(v_monk14,'dex')
     OR NOT gm_combat.has_saving_throw_proficiency_2014(v_monk14,'wis')
     OR NOT gm_combat.has_saving_throw_proficiency_2014(v_monk14,'con')
     OR NOT gm_combat.has_saving_throw_proficiency_2014(v_monk14,'int')
     OR NOT gm_combat.has_saving_throw_proficiency_2014(v_monk14,'cha') THEN
    RAISE EXCEPTION 'S02_ROGUE_SLIPPERY_MIND_REGRESSED_MONK_DIAMOND_SOUL';
  END IF;
  IF gm_combat.has_saving_throw_proficiency_2014(v_monk13,'wis') THEN
    RAISE EXCEPTION 'S02_ROGUE_SLIPPERY_MIND_CHANGED_MONK_LEVEL_THRESHOLD';
  END IF;
  IF gm_combat.has_saving_throw_proficiency_2014(v_fighter20,'wis') THEN
    RAISE EXCEPTION 'S02_ROGUE_SLIPPERY_MIND_GRANTED_TO_OTHER_CLASS';
  END IF;
  IF has_function_privilege('anon','gm_combat.has_saving_throw_proficiency_2014(jsonb,text)','EXECUTE')
     OR has_function_privilege('authenticated','gm_combat.has_saving_throw_proficiency_2014(jsonb,text)','EXECUTE')
     OR has_function_privilege('service_role','gm_combat.has_saving_throw_proficiency_2014(jsonb,text)','EXECUTE') THEN
    RAISE EXCEPTION 'S02_ROGUE_SLIPPERY_MIND_HELPER_ACL_INVALID';
  END IF;
  RAISE NOTICE 'PASS: Rogue 15 grants Wisdom save proficiency only; Monk Diamond Soul remains unchanged.';
END;
$rogue_slippery_mind$;
ROLLBACK;
