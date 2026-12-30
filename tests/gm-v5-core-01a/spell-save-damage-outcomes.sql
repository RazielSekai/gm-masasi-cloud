-- Acceptance for the typed, display-preserving 2014 saving-throw damage contract.
DO $test$
DECLARE
  v_count integer;
  v_success text;
  v_failure text;
  v_display_success text;
BEGIN
  SELECT count(*)
    INTO v_count
    FROM gm_combat.spell_catalog_v1 c
    CROSS JOIN LATERAL jsonb_array_elements(c.effect_recipes) e
   WHERE c.status='verified' AND c.ruleset='dnd5e-2014'
     AND e->>'kind'='damage'
     AND e ? 'save' AND e->'save'<>'null'::jsonb
     AND e->'save'->>'damage_on_success' IN ('none','half','full')
     AND e->'save'->>'damage_on_failure' IN ('none','half','full');

  IF v_count<>19 THEN
    RAISE EXCEPTION 'SPELL_SAVE_DAMAGE_OUTCOME_ACCEPTANCE_COUNT: %',v_count;
  END IF;

  SELECT e->'save'->>'damage_on_success',
         e->'save'->>'damage_on_failure',
         e->'save'->>'success'
    INTO v_success,v_failure,v_display_success
    FROM gm_combat.spell_catalog_v1 c
    CROSS JOIN LATERAL jsonb_array_elements(c.effect_recipes) e
   WHERE c.spell_id='acid_splash'
     AND e->>'effect_id'='acid_splash_dexterity_save_damage';

  IF v_success<>'none' OR v_failure<>'full' OR v_display_success<>'Hasar yok.' THEN
    RAISE EXCEPTION 'ACID_SPLASH_SAVE_OUTCOME_OR_DISPLAY_TEXT_CHANGED';
  END IF;

  SELECT e->'save'->>'damage_on_success',
         e->'save'->>'damage_on_failure'
    INTO v_success,v_failure
    FROM gm_combat.spell_catalog_v1 c
    CROSS JOIN LATERAL jsonb_array_elements(c.effect_recipes) e
   WHERE c.spell_id='arms_of_hadar'
     AND e->>'effect_id'='arms_of_hadar_strength_save_necrotic_damage';

  IF v_success<>'half' OR v_failure<>'full' THEN
    RAISE EXCEPTION 'ARMS_OF_HADAR_SAVE_OUTCOME_INVALID';
  END IF;
END
$test$;
