-- D&D 5e 2014 Alevtopu catalogue activation.
-- Rule source: Kanguen 5eTürkçe 1.44.0 PHB data snapshot.
-- File: data/spells/spells-phb.json
-- Pinned Git blob SHA: 770575ed2a44c7d1330b597459cb7b3fb348833b
-- Kanguen inventory locator: PHB p.241; source fields below follow this exact record.
-- Unstated table/scene interpretations are not invented here; the GM/authoritative
-- scene engine retains adjudication responsibility for cases not specified by Kanguen.
BEGIN;

INSERT INTO gm_combat.spell_catalog_v1 (
  spell_id,name_tr,spell_level,casting_time_kind,concentration,ritual,
  components,material,effect_recipes,status,ruleset,updated_at
) VALUES (
  'fireball',
  'Alevtopu',
  3,
  'action',
  false,
  false,
  '{"verbal":true,"somatic":true,"material":true}'::jsonb,
  '{"cost_gp":null,"consumed":false,"required":true,"description_tr":"küçük bir yarasa guanosu ve kükürt topu"}'::jsonb,
  '[{"kind":"damage","save":{"ability":"dexterity","failure":"Başarısız kurtarmada tam hasar alınır.","success":"Başarılı kurtarmada hasarın yarısı alınır.","special_text":null,"damage_on_failure":"full","damage_on_success":"half"},"damage":{"dice":"8d6","type":"fire","on_hit":null,"per_slot_level":{"dice":"1d6","type":"fire"},"per_character_level":[]},"target":{"area":{"kind":"point","distance":null,"unit":null,"shape":"sphere","area_size":{"radius":20,"unit":"feet"},"special_text":null},"role":"all_eligible_creatures","count":null,"range":{"kind":"point","distance":150,"unit":"feet","shape":null,"area_size":null,"special_text":null},"entity_type":"creature","display_text":"Menzilde seçilen noktada merkezlenen 20 fit yarıçaplı küredeki her yaratık."},"trigger":{"activation":"automatic","actor_role":"caster","conditions":{"area":null,"movement":null,"resource":null,"use_count":null,"check_kind":null,"attack_outcome":null,"saving_throw_outcome":null},"event_type":"spell_cast","expires_on":null,"display_text":"Alevtopu kullanıldığında alandaki her uygun yaratık için Çeviklik kurtarması çözülür.","armed_by_effect_id":null,"consume_on_trigger":false},"effect_id":"fireball_creature_save_damage"},{"kind":"object_ignition","target":{"area":{"kind":"point","distance":null,"unit":null,"shape":"sphere","area_size":{"radius":20,"unit":"feet"},"special_text":null},"role":"affected_object","count":null,"range":null,"entity_type":"object","display_text":"Alanın içindeki giyilmeyen veya taşınmayan yanıcı nesneler."},"details":{"excludes_worn_objects":true,"excludes_carried_objects":true,"ignites_flammable_objects":true},"trigger":{"activation":"automatic","actor_role":"caster","conditions":{"area":null,"movement":null,"resource":null,"use_count":null,"check_kind":null,"attack_outcome":null,"saving_throw_outcome":null},"event_type":"spell_cast","expires_on":null,"display_text":"Alevtopu kullanıldığında alandaki uygun yanıcı nesneler tutuşturulur.","armed_by_effect_id":null,"consume_on_trigger":false},"effect_id":"fireball_ignite_unattended_flammable_objects"}]'::jsonb,
  'verified',
  'dnd5e-2014',
  clock_timestamp()
)
ON CONFLICT (spell_id) DO NOTHING;

DO $fireball_kanguen_catalogue_verify$
DECLARE
  v_spell gm_combat.spell_catalog_v1%ROWTYPE;
BEGIN
  SELECT * INTO v_spell
    FROM gm_combat.spell_catalog_v1
   WHERE spell_id='fireball';

  IF NOT FOUND THEN
    RAISE EXCEPTION 'FIREBALL_KANGUEN_CATALOGUE_ROW_MISSING';
  END IF;

  IF v_spell.name_tr IS DISTINCT FROM 'Alevtopu'
     OR v_spell.spell_level IS DISTINCT FROM 3
     OR v_spell.casting_time_kind IS DISTINCT FROM 'action'
     OR v_spell.concentration IS DISTINCT FROM false
     OR v_spell.ritual IS DISTINCT FROM false
     OR v_spell.components IS DISTINCT FROM '{"verbal":true,"somatic":true,"material":true}'::jsonb
     OR v_spell.material IS DISTINCT FROM '{"cost_gp":null,"consumed":false,"required":true,"description_tr":"küçük bir yarasa guanosu ve kükürt topu"}'::jsonb
     OR v_spell.status IS DISTINCT FROM 'verified'
     OR v_spell.ruleset IS DISTINCT FROM 'dnd5e-2014'
     OR jsonb_array_length(v_spell.effect_recipes)<>2 THEN
    RAISE EXCEPTION 'FIREBALL_KANGUEN_CATALOGUE_HEADER_MISMATCH';
  END IF;

  IF v_spell.effect_recipes->0->>'effect_id' IS DISTINCT FROM 'fireball_creature_save_damage'
     OR v_spell.effect_recipes->0->>'kind' IS DISTINCT FROM 'damage'
     OR v_spell.effect_recipes->0->'save'->>'ability' IS DISTINCT FROM 'dexterity'
     OR v_spell.effect_recipes->0->'save'->>'damage_on_success' IS DISTINCT FROM 'half'
     OR v_spell.effect_recipes->0->'save'->>'damage_on_failure' IS DISTINCT FROM 'full'
     OR v_spell.effect_recipes->0->'damage'->>'dice' IS DISTINCT FROM '8d6'
     OR v_spell.effect_recipes->0->'damage'->>'type' IS DISTINCT FROM 'fire'
     OR v_spell.effect_recipes->0->'damage'->'per_slot_level'->>'dice' IS DISTINCT FROM '1d6'
     OR v_spell.effect_recipes->0->'target'->'area'->>'kind' IS DISTINCT FROM 'point'
     OR v_spell.effect_recipes->0->'target'->'area'->>'shape' IS DISTINCT FROM 'sphere'
     OR v_spell.effect_recipes->0->'target'->'area'->'area_size'->>'radius' IS DISTINCT FROM '20'
     OR v_spell.effect_recipes->0->'target'->'area'->'area_size'->>'unit' IS DISTINCT FROM 'feet'
     OR v_spell.effect_recipes->0->'target'->'range'->>'distance' IS DISTINCT FROM '150'
     OR v_spell.effect_recipes->0->'target'->'range'->>'unit' IS DISTINCT FROM 'feet' THEN
    RAISE EXCEPTION 'FIREBALL_KANGUEN_CREATURE_RECIPE_MISMATCH';
  END IF;

  IF v_spell.effect_recipes->1->>'effect_id' IS DISTINCT FROM 'fireball_ignite_unattended_flammable_objects'
     OR v_spell.effect_recipes->1->>'kind' IS DISTINCT FROM 'object_ignition'
     OR v_spell.effect_recipes->1->'target'->>'entity_type' IS DISTINCT FROM 'object'
     OR v_spell.effect_recipes->1->'target'->>'role' IS DISTINCT FROM 'affected_object'
     OR v_spell.effect_recipes->1->'target'->'area'->>'kind' IS DISTINCT FROM 'point'
     OR v_spell.effect_recipes->1->'target'->'area'->>'shape' IS DISTINCT FROM 'sphere'
     OR v_spell.effect_recipes->1->'target'->'area'->'area_size'->>'radius' IS DISTINCT FROM '20'
     OR v_spell.effect_recipes->1->'details'->>'ignites_flammable_objects' IS DISTINCT FROM 'true'
     OR v_spell.effect_recipes->1->'details'->>'excludes_worn_objects' IS DISTINCT FROM 'true'
     OR v_spell.effect_recipes->1->'details'->>'excludes_carried_objects' IS DISTINCT FROM 'true' THEN
    RAISE EXCEPTION 'FIREBALL_KANGUEN_OBJECT_IGNITION_RECIPE_MISMATCH';
  END IF;
END
$fireball_kanguen_catalogue_verify$;

COMMIT;
