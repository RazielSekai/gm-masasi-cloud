-- D&D 5e 2014 Rogue Slippery Mind saving throw acceptance.
BEGIN;

DO $rogue_slippery_mind$
DECLARE
  v_rogue15 jsonb:=jsonb_build_object('class','Rogue','level',15);
  v_rogue14 jsonb:=jsonb_build_object('class','Rogue','level',14);
  v_fighter jsonb:=jsonb_build_object('class','Fighter','level',20);
  v_monk14 jsonb:=jsonb_build_object('class','Monk','level',14);
BEGIN
  IF NOT gm_combat.has_saving_throw_proficiency_2014(v_rogue15,'wis') THEN
    RAISE EXCEPTION 'ROGUE_LEVEL15_WISDOM_SAVING_THROW_PROFICIENCY_MISSING';
  END IF;
  IF gm_combat.has_saving_throw_proficiency_2014(v_rogue14,'wis') THEN
    RAISE EXCEPTION 'ROGUE_SLIPPERY_MIND_GRANTED_BEFORE_LEVEL15';
  END IF;
  IF gm_combat.has_saving_throw_proficiency_2014(v_rogue15,'dex') IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'ROGUE_BASE_DEXTERITY_SAVE_PROFICIENCY_LOST';
  END IF;
  IF gm_combat.has_saving_throw_proficiency_2014(v_rogue15,'int') IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'ROGUE_BASE_INTELLIGENCE_SAVE_PROFICIENCY_LOST';
  END IF;
  IF gm_combat.has_saving_throw_proficiency_2014(v_rogue15,'str') THEN
    RAISE EXCEPTION 'ROGUE_UNRELATED_SAVE_PROFICIENCY_GRANTED';
  END IF;
  IF gm_combat.has_saving_throw_proficiency_2014(v_fighter,'wis') THEN
    RAISE EXCEPTION 'NON_ROGUE_RECEIVED_SLIPPERY_MIND';
  END IF;
  IF NOT gm_combat.has_saving_throw_proficiency_2014(v_monk14,'wis') THEN
    RAISE EXCEPTION 'MONK_DIAMOND_SOUL_REGRESSION';
  END IF;
END;
$rogue_slippery_mind$;

ROLLBACK;
