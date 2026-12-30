-- Add a machine-readable result for damage effects with saving throws.
-- Keep the Turkish success/failure text unchanged for display and reference.
BEGIN;

WITH outcome_map(spell_id,effect_id,success_outcome,failure_outcome) AS (
  VALUES
    ('acid_splash','acid_splash_dexterity_save_damage','none','full'),
    ('arms_of_hadar','arms_of_hadar_strength_save_necrotic_damage','half','full'),
    ('burning_hands','burning_hands_cone_dexterity_save_fire_damage','half','full'),
    ('create_bonfire','create_bonfire_dexterity_save_fire_damage','none','full'),
    ('create_bonfire','create_bonfire_area_entered_damage','none','full'),
    ('create_bonfire','create_bonfire_turn_ended_in_area_damage','none','full'),
    ('dissonant_whispers','dissonant_whispers_damage','half','full'),
    ('frostbite','frostbite_constitution_save_cold_damage','none','full'),
    ('hail_of_thorns','hail_of_thorns_splash_damage','half','full'),
    ('hellish_rebuke','hellish_rebuke_fire_damage','half','full'),
    ('infestation','infestation_constitution_save_poison_damage','none','full'),
    ('poison_spray','poison_spray_constitution_save_damage','none','full'),
    ('sacred_flame','sacred_flame_dexterity_save_radiant_damage','none','full'),
    ('sword_burst','sword_burst_dexterity_save_force_damage','none','full'),
    ('thunderclap','thunderclap_constitution_save_thunder_damage','none','full'),
    ('toll_the_dead','toll_the_dead_full_hp_wisdom_save_necrotic_damage','none','full'),
    ('toll_the_dead','toll_the_dead_missing_hp_wisdom_save_necrotic_damage','none','full'),
    ('vicious_mockery','vicious_mockery_wisdom_save_psychic_damage','none','full'),
    ('word_of_radiance','word_of_radiance_selected_creatures_constitution_save_radiant_damage','none','full')
),
rebuilt AS (
  SELECT c.spell_id,
         jsonb_agg(
           CASE WHEN m.effect_id IS NULL THEN e.value
             ELSE jsonb_set(
               jsonb_set(e.value,'{save,damage_on_success}',to_jsonb(m.success_outcome),true),
               '{save,damage_on_failure}',to_jsonb(m.failure_outcome),true
             )
           END ORDER BY e.ordinality
         ) AS effect_recipes
    FROM gm_combat.spell_catalog_v1 c
    CROSS JOIN LATERAL jsonb_array_elements(c.effect_recipes) WITH ORDINALITY AS e(value,ordinality)
    LEFT JOIN outcome_map m
      ON m.spell_id=c.spell_id AND m.effect_id=e.value->>'effect_id'
   WHERE c.status='verified' AND c.ruleset='dnd5e-2014'
   GROUP BY c.spell_id
)
UPDATE gm_combat.spell_catalog_v1 c
   SET effect_recipes=r.effect_recipes,
       updated_at=clock_timestamp()
  FROM rebuilt r
 WHERE c.spell_id=r.spell_id
   AND c.effect_recipes IS DISTINCT FROM r.effect_recipes;

DO $verify$
DECLARE
  v_count integer;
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

  IF v_count <> 19 THEN
    RAISE EXCEPTION 'SPELL_SAVE_DAMAGE_OUTCOME_COUNT_MISMATCH: expected 19, got %',v_count;
  END IF;

  IF EXISTS (
    SELECT 1
      FROM gm_combat.spell_catalog_v1 c
      CROSS JOIN LATERAL jsonb_array_elements(c.effect_recipes) e
     WHERE c.status='verified' AND c.ruleset='dnd5e-2014'
       AND e->>'kind'='damage'
       AND e ? 'save' AND e->'save'<>'null'::jsonb
       AND (
         NOT (e->'save' ? 'damage_on_success') OR
         NOT (e->'save' ? 'damage_on_failure') OR
         e->'save'->>'damage_on_success' NOT IN ('none','half','full') OR
         e->'save'->>'damage_on_failure' NOT IN ('none','half','full')
       )
  ) THEN
    RAISE EXCEPTION 'SPELL_SAVE_DAMAGE_OUTCOME_UNTYPED_RECIPE';
  END IF;
END
$verify$;

COMMIT;
