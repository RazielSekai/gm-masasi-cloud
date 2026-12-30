-- Add machine-readable 2014 damage results while preserving exact canonical Turkish prose.
-- Values are joined only when the 5eTürkçe visible text and save ability match byte-for-byte.
BEGIN;

WITH outcome_map(spell_id,effect_id,ability,success_text,failure_text,success_outcome,failure_outcome) AS (
  VALUES
    ('acid_splash','acid_splash_dexterity_save_damage','dexterity','Hasar yok.','1d6 asit hasarı (karakter seviyesine göre yükselir).','none','full'),
    ('arms_of_hadar','arms_of_hadar_strength_save_necrotic_damage','strength','Başarılı kurtarmada hasarın yarısı alınır.','Başarısız kurtarmada tam hasar alınır.','half','full'),
    ('burning_hands','burning_hands_cone_dexterity_save_fire_damage','dexterity','Başarılı kurtarmada yarım hasar alınır.','Başarısız kurtarmada tam hasar alınır.','half','full'),
    ('create_bonfire','create_bonfire_dexterity_save_fire_damage','dexterity','Başarılı kurtarmada hasar alınmaz.','Başarısız kurtarmada ateş hasarı alınır.','none','full'),
    ('create_bonfire','create_bonfire_area_entered_damage','dexterity','Başarılı kurtarmada hasar alınmaz.','Başarısız kurtarmada ateş hasarı alınır.','none','full'),
    ('create_bonfire','create_bonfire_turn_ended_in_area_damage','dexterity','Başarılı kurtarmada hasar alınmaz.','Başarısız kurtarmada ateş hasarı alınır.','none','full'),
    ('dissonant_whispers','dissonant_whispers_damage','wisdom','Başarıda yarım hasar.','Başarısızlıkta tam hasar ve kaçış.','half','full'),
    ('frostbite','frostbite_constitution_save_cold_damage','constitution','Başarılı kurtarmada hasar alınmaz.','Başarısız kurtarmada soğuk hasarı alınır.','none','full'),
    ('hail_of_thorns','hail_of_thorns_splash_damage','dexterity','Başarıda yarım hasar.','Başarısızlıkta tam hasar.','half','full'),
    ('hellish_rebuke','hellish_rebuke_fire_damage','dexterity','Başarıda yarım hasar.','Başarısızlıkta tam hasar.','half','full'),
    ('infestation','infestation_constitution_save_poison_damage','constitution','Başarılı kurtarmada hasar ve hareket uygulanmaz.','Başarısız kurtarmada zehir hasarı ve uygun koşullarda hareket uygulanır.','none','full'),
    ('poison_spray','poison_spray_constitution_save_damage','constitution','Başarılı kurtarmada hasar almaz.','Başarısız kurtarmada seviyeye uygun zehir hasarı alır.','none','full'),
    ('sacred_flame','sacred_flame_dexterity_save_radiant_damage','dexterity','Başarılı kurtarmada hasar almaz.','Başarısız kurtarmada seviyeye uygun radyant hasarı alır.','none','full'),
    ('sword_burst','sword_burst_dexterity_save_force_damage','dexterity','Başarılı kurtarmada hasar alınmaz.','Başarısız kurtarmada kuvvet hasarı alınır.','none','full'),
    ('thunderclap','thunderclap_constitution_save_thunder_damage','constitution','Başarılı kurtarmada hasar alınmaz.','Başarısız kurtarmada ses hasarı alınır.','none','full'),
    ('toll_the_dead','toll_the_dead_full_hp_wisdom_save_necrotic_damage','wisdom','Başarılı kurtarmada hasar uygulanmaz.','Başarısız kurtarmada belirtilen etki uygulanır.','none','full'),
    ('toll_the_dead','toll_the_dead_missing_hp_wisdom_save_necrotic_damage','wisdom','Başarılı kurtarmada hasar uygulanmaz.','Başarısız kurtarmada belirtilen etki uygulanır.','none','full'),
    ('vicious_mockery','vicious_mockery_wisdom_save_psychic_damage','wisdom','Başarılı kurtarmada hasar ve dezavantaj uygulanmaz.','Başarısız kurtarmada seviyeye uygun psişik hasar alır.','none','full'),
    ('word_of_radiance','word_of_radiance_selected_creatures_constitution_save_radiant_damage','constitution','Başarılı kurtarmada hasar alınmaz.','Başarısız kurtarmada ışık hasarı alınır.','none','full')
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
      ON m.spell_id=c.spell_id
     AND m.effect_id=e.value->>'effect_id'
     AND m.ability=e.value->'save'->>'ability'
     AND m.success_text=e.value->'save'->>'success'
     AND m.failure_text=e.value->'save'->>'failure'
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
  v_acid_success text;
  v_acid_failure text;
  v_acid_outcome text;
  v_hadar_outcome text;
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

  SELECT e->'save'->>'success',
         e->'save'->>'failure',
         e->'save'->>'damage_on_success'
    INTO v_acid_success,v_acid_failure,v_acid_outcome
    FROM gm_combat.spell_catalog_v1 c
    CROSS JOIN LATERAL jsonb_array_elements(c.effect_recipes) e
   WHERE c.spell_id='acid_splash' AND e->>'effect_id'='acid_splash_dexterity_save_damage';

  IF v_acid_success<>'Hasar yok.' OR
     v_acid_failure<>'1d6 asit hasarı (karakter seviyesine göre yükselir).' OR
     v_acid_outcome<>'none' THEN
    RAISE EXCEPTION 'ACID_SPLASH_CANONICAL_TEXT_OR_TYPED_OUTCOME_MISMATCH';
  END IF;

  SELECT e->'save'->>'damage_on_success'
    INTO v_hadar_outcome
    FROM gm_combat.spell_catalog_v1 c
    CROSS JOIN LATERAL jsonb_array_elements(c.effect_recipes) e
   WHERE c.spell_id='arms_of_hadar' AND e->>'effect_id'='arms_of_hadar_strength_save_necrotic_damage';

  IF v_hadar_outcome<>'half' THEN
    RAISE EXCEPTION 'ARMS_OF_HADAR_HALF_DAMAGE_OUTCOME_MISMATCH';
  END IF;
END
$verify$;

COMMIT;
