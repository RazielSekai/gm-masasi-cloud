(function (root, factory) {
  if (typeof module === 'object' && module.exports) module.exports = factory();
  else root.GMSpellCatalogAdapterV1 = factory();
})(typeof globalThis !== 'undefined' ? globalThis : this, function () {
  'use strict';

  var VERSION = '1.0.0';
  var AUTHORITY = 'gm_combat.spell_catalog_v1';
  var RULESET = 'dnd5e-2014';
  var OVERLAY_RULESET = 'D&D 5e 2014';

  function obj(value) { return value !== null && typeof value === 'object' && !Array.isArray(value); }
  function token(value, max) {
    return typeof value === 'string' && value.length > 0 && value.length <= max && value.trim() === value;
  }
  function fail(code, message) {
    return { ok: false, status: 'rejected', code: code, message: message, spell: null };
  }

  // Server-side boundary: input must be a row read from the private, RLS-protected
  // gm_combat.spell_catalog_v1 table. Never accept a client-supplied attestation.
  function adaptCatalogRow(row, outcomeOverlay) {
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

    if (outcomeOverlay !== undefined && outcomeOverlay !== null &&
        (!obj(outcomeOverlay) ||
         outcomeOverlay.schema_version !== 'spell-save-damage-outcomes.v1' ||
         outcomeOverlay.ruleset !== OVERLAY_RULESET || !Array.isArray(outcomeOverlay.entries))) {
      return fail('SAVE_OUTCOME_OVERLAY_INVALID', 'Büyü kurtarma sonucu uzantısının sürümü veya kural kümesi geçersiz.');
    }
    var overlayEntries = obj(outcomeOverlay) && Array.isArray(outcomeOverlay.entries) ?
      outcomeOverlay.entries : [];
    var overlayByEffect = new Map();
    for (var overlayIndex = 0; overlayIndex < overlayEntries.length; overlayIndex++) {
      var overlay = overlayEntries[overlayIndex];
      if (!obj(overlay) || overlay.spell_id !== row.spell_id ||
          !token(overlay.effect_id, 120) || overlay.status !== 'verified' ||
          !token(overlay.success_text, 1000) || !token(overlay.failure_text, 1000) ||
          ['none', 'half', 'full'].indexOf(overlay.damage_on_success) < 0 ||
          ['none', 'half', 'full'].indexOf(overlay.damage_on_failure) < 0 ||
          overlayByEffect.has(overlay.effect_id)) {
        if (overlay && overlay.spell_id === row.spell_id) {
          return fail('SAVE_OUTCOME_OVERLAY_INVALID', 'Büyü kurtarma sonucu uzantısı geçersiz veya yinelenmiş.');
        }
        continue;
      }
      overlayByEffect.set(overlay.effect_id, overlay);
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
        var overlayEntry = overlayByEffect.get(effect.effect_id);
        if (overlayEntry) {
          if (effect.save.ability !== overlayEntry.ability ||
              effect.save.success !== overlayEntry.success_text ||
              effect.save.failure !== overlayEntry.failure_text) {
            return fail('SAVE_OUTCOME_TEXT_MISMATCH', 'Mekanik sonuç uzantısının görünen başarı/başarısızlık metni katalogla eşleşmiyor.');
          }
          if ((effect.save.damage_on_success !== undefined &&
               effect.save.damage_on_success !== overlayEntry.damage_on_success) ||
              (effect.save.damage_on_failure !== undefined &&
               effect.save.damage_on_failure !== overlayEntry.damage_on_failure)) {
            return fail('SAVE_OUTCOME_CONFLICT', 'Katalogdaki typed sonuç uzantı kaydıyla çelişiyor.');
          }
          effect = Object.assign({}, effect, { save: Object.assign({}, effect.save, {
            damage_on_success: overlayEntry.damage_on_success,
            damage_on_failure: overlayEntry.damage_on_failure
          }) });
          overlayByEffect.delete(effect.effect_id);
        }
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

    if (overlayByEffect.size) {
      return fail('SAVE_OUTCOME_OVERLAY_EFFECT_MISSING', 'Büyü kurtarma sonucu uzantısı katalogdaki bir effect_id ile eşleşmiyor.');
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
