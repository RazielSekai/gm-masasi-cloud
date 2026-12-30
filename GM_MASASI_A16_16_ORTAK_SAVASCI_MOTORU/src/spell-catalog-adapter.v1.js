(function (root, factory) {
  if (typeof module === 'object' && module.exports) module.exports = factory();
  else root.GMSpellCatalogAdapterV1 = factory();
})(typeof globalThis !== 'undefined' ? globalThis : this, function () {
  'use strict';

  var VERSION = '1.0.0';
  var AUTHORITY = 'gm_combat.spell_catalog_v1';
  var RULESET = 'dnd5e-2014';

  function obj(value) { return value !== null && typeof value === 'object' && !Array.isArray(value); }
  function token(value, max) {
    return typeof value === 'string' && value.length > 0 && value.length <= max && value.trim() === value;
  }
  function fail(code, message) {
    return { ok: false, status: 'rejected', code: code, message: message, spell: null };
  }

  // Server-side boundary: input must be a row read from the private, RLS-protected
  // gm_combat.spell_catalog_v1 table. Never accept a client-supplied attestation.
  function adaptCatalogRow(row) {
    if (!obj(row)) return fail('CATALOG_ROW_INVALID', 'Kanonik büyü katalog satırı nesne olmalı.');
    if (row.status !== 'verified' || row.ruleset !== RULESET) {
      return fail('CATALOG_ROW_NOT_VERIFIED', 'Yalnız doğrulanmış D&D 5e 2014 katalog kayıtları kullanılabilir.');
    }
    if (!token(row.spell_id, 120) || !token(row.name_tr, 120) ||
        !Number.isInteger(row.spell_level) || row.spell_level < 0 || row.spell_level > 9 ||
        !token(row.casting_time_kind, 40) || !obj(row.components) || !obj(row.material) ||
        typeof row.concentration !== 'boolean' || typeof row.ritual !== 'boolean' ||
        !Array.isArray(row.effect_recipes) || row.effect_recipes.length === 0) {
      return fail('CATALOG_ROW_SHAPE_INVALID', 'Katalog satırının büyü kimliği, seviye, zaman, bileşen veya effect_recipes alanı geçersiz.');
    }

    var seen = new Set();
    var effects = [];
    for (var i = 0; i < row.effect_recipes.length; i++) {
      var effect = row.effect_recipes[i];
      if (!obj(effect) || !token(effect.effect_id, 120) || !token(effect.kind, 60) ||
          !obj(effect.trigger) || !obj(effect.target) || seen.has(effect.effect_id)) {
        return fail('CATALOG_EFFECT_RECIPE_INVALID', 'Her katalog efekti tekil effect_id, typed trigger ve typed target taşımalı.');
      }
      if (obj(effect.save) && effect.kind === 'damage') {
        var success = effect.save.damage_on_success;
        var failure = effect.save.damage_on_failure;
        if (['none', 'half', 'full'].indexOf(success) < 0 ||
            ['none', 'half', 'full'].indexOf(failure) < 0) {
          return fail('SAVE_DAMAGE_OUTCOME_NOT_TYPED', 'Kurtarma atışlı hasar efektinde typed damage_on_success/damage_on_failure gerekli.');
        }
      }
      seen.add(effect.effect_id);
      effects.push(JSON.parse(JSON.stringify(effect)));
    }

    return {
      ok: true,
      status: 'adapted',
      code: null,
      message: null,
      spell: {
        id: row.spell_id,
        name_tr: row.name_tr,
        level: row.spell_level,
        casting_time: { kind: row.casting_time_kind },
        components: JSON.parse(JSON.stringify(row.components)),
        material: JSON.parse(JSON.stringify(row.material)),
        concentration: row.concentration,
        ritual: row.ritual,
        effects: effects,
        status: row.status,
        ruleset: row.ruleset,
        catalog_attestation: {
          authority: AUTHORITY,
          status: 'verified',
          ruleset: RULESET,
          spell_id: row.spell_id,
          adapter_version: VERSION
        }
      }
    };
  }

  return Object.freeze({ VERSION: VERSION, adaptCatalogRow: adaptCatalogRow });
});
