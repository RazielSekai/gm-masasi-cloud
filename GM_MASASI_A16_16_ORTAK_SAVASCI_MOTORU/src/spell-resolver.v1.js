(function (root, factory) {
  if (typeof module === 'object' && module.exports) module.exports = factory();
  else root.GMSpellResolverV1 = factory();
})(typeof globalThis !== 'undefined' ? globalThis : this, function () {
  'use strict';

  function obj(v) { return v !== null && typeof v === 'object' && !Array.isArray(v); }
  function str(v) { return typeof v === 'string' ? v.trim() : ''; }
  function integer(v, min, max) { return Number.isInteger(v) && v >= min && v <= max; }
  function sourceVerified(spell) {
    return Array.isArray(spell.sources) && spell.sources.some(function (source) {
      return obj(source) && source.role === 'primary_rule' && source.verified === true && /2014/.test(String(source.book || '') + ' ' + String(source.source_version || ''));
    });
  }
  function out(status, code, message, extra) { return Object.assign({ status: status, code: code || null, message: message || null,
    mechanical_result: null, event_drafts: [], required_inputs: [], narrative_handoff: null }, extra || {}); }

  function diceTerms(expression) {
    var text = str(expression).replace(/\s+/g, '').toLowerCase();
    if (!text) return null;
    var matches = text.match(/(?:^|[+-])\d+d\d+|(?:^|[+-])\d+/g);
    if (!matches || matches.join('') !== text) return null;
    var terms = [];
    matches.forEach(function (part) {
      var sign = part[0] === '-' ? -1 : 1;
      var body = part[0] === '+' || part[0] === '-' ? part.slice(1) : part;
      var die = body.match(/^(\d+)d(\d+)$/);
      if (die) terms.push({ sign: sign, count: Number(die[1]), sides: Number(die[2]) });
      else terms.push({ sign: sign, constant: Number(body) });
    });
    if (!terms.every(function (x) { return x.constant !== undefined ? integer(x.constant, 0, 10000) : integer(x.count, 1, 200) && integer(x.sides, 2, 1000); })) return null;
    return terms;
  }

  function renderDice(terms) {
    return terms.map(function (term, index) {
      var body = term.constant !== undefined ? String(term.constant) : String(term.count) + 'd' + String(term.sides);
      return (index === 0 ? (term.sign < 0 ? '-' : '') : (term.sign < 0 ? '-' : '+')) + body;
    }).join('');
  }

  function multiplyDice(terms, multiplier) {
    return terms.map(function (term) { return term.constant !== undefined ? { sign: term.sign, constant: term.constant } : { sign: term.sign, count: term.count * multiplier, sides: term.sides }; });
  }

  function criticalDice(expression) {
    var terms = diceTerms(expression);
    if (!terms) return null;
    return renderDice(terms.map(function (term) {
      return term.constant !== undefined ? { sign: term.sign, constant: term.constant } : { sign: term.sign, count: term.count * 2, sides: term.sides };
    }));
  }

  function damageExpression(effect, spell, slotLevel, casterLevel) {
    var damage = effect.damage;
    if (!obj(damage) || typeof damage.dice !== 'string') return null;
    var base = diceTerms(damage.dice);
    if (!base) return null;
    if (Array.isArray(damage.per_character_level)) {
      var selected = damage.per_character_level.filter(function (scale) { return obj(scale) && integer(scale.at_level, 1, 20) && scale.at_level <= casterLevel; })
        .sort(function (a, b) { return b.at_level - a.at_level; })[0];
      if (selected) { base = diceTerms(selected.dice); if (!base) return null; }
    }
    if (obj(damage.per_slot_level) && slotLevel > spell.level) {
      var extra = diceTerms(damage.per_slot_level.dice);
      if (!extra) return null;
      for (var i = 0; i < slotLevel - spell.level; i++) base = base.concat(extra.map(function (term) { return Object.assign({}, term); }));
    }
    return renderDice(base);
  }

  function resolve(input) {
    var x = obj(input) ? input : {};
    var operation = x.operation, spell = x.spell, plan = x.plan;
    if (!obj(operation) || operation.state !== 'resolving' || !obj(plan) || plan.cast_id !== operation.operation_id || !obj(spell) || spell.id !== plan.spell_id) {
      return out('rejected', 'RESOLUTION_CONTEXT_INVALID', 'Operation, büyü ve hazırlanmış plan eşleşmiyor.');
    }
    if (spell.status !== 'verified' || !Array.isArray(spell.effects)) return out('unsupported', 'SPELL_NOT_VERIFIED', 'Kanonik 2014 kayıt doğrulanmadan çözümlenemez.');
    if (!sourceVerified(spell)) return out('unsupported', 'PRIMARY_SOURCE_UNVERIFIED', 'Doğrulanmış 2014 birincil kaynak provenansı bulunamadı.');
    if (typeof x.verifyReceipt !== 'function') return out('unsupported', 'ROLL_VERIFIER_REQUIRED', 'Zar makbuzlarını doğrulayan yetkili adapter gerekli.');
    var unsupportedEffects = spell.effects.filter(function (effect) { return ['attack', 'damage'].indexOf(effect.kind) < 0; });
    if (unsupportedEffects.length) return out('unsupported', 'EFFECT_RECIPE_UNSUPPORTED', 'Bu recipe mevcut ortak savaş event modeline güvenli biçimde çevrilemiyor.', {
      required_inputs: unsupportedEffects.map(function (effect) { return { kind: 'special_handler', effect_id: effect.effect_id, effect_kind: effect.kind }; })
    });
    var targets = Array.isArray(plan.target_ids) ? plan.target_ids : [];
    if (!targets.length) return out('needs_target', 'TARGET_REQUIRED', 'Çözümlenecek yetkili hedef yok.');
    var targetReceipt = x.target_validation_receipt;
    if (typeof x.verifyTargetValidation !== 'function' || !obj(targetReceipt) || targetReceipt.operation_id !== operation.operation_id ||
        targetReceipt.spell_id !== spell.id || JSON.stringify(targetReceipt.target_ids) !== JSON.stringify(targets) || !x.verifyTargetValidation(targetReceipt, operation)) {
      return out('needs_input', 'TARGET_VALIDATION_REQUIRED', 'Menzil, görüş ve hedef uygunluğu yetkili encounter bağlamında doğrulanmalı.', {
        required_inputs: [{ kind: 'authoritative_target_validation', target_ids: targets }]
      });
    }
    if (!obj(x.target_snapshots)) return out('needs_input', 'TARGET_SNAPSHOT_REQUIRED', 'Güncel hedef savunma snapshot’ı gerekli.', { required_inputs: [{ kind: 'target_snapshots' }] });
    var receipts = Array.isArray(x.roll_receipts) ? x.roll_receipts : [];
    var usedReceiptIds = new Set();
    function receipt(effectId, targetId, kind, expectedDice) {
      var matches = receipts.filter(function (r) { return obj(r) && r.effect_id === effectId && r.target_id === targetId && r.kind === kind; });
      if (matches.length !== 1) return { missing: true, need: { kind: 'authorized_roll_receipt', effect_id: effectId, target_id: targetId, roll_kind: kind, dice_expression: expectedDice || null } };
      var r = matches[0];
      if (!str(r.receipt_id) || usedReceiptIds.has(r.receipt_id) || r.operation_id !== operation.operation_id ||
          (expectedDice && r.dice_expression !== expectedDice) || !x.verifyReceipt(r, operation)) return { invalid: true };
      if ((kind === 'attack' || kind === 'saving_throw') && !integer(r.total, 0, 10000)) return { invalid: true };
      if (kind === 'attack' && !integer(r.natural, 1, 20)) return { invalid: true };
      if (kind === 'damage' && !integer(r.total, 0, 100000)) return { invalid: true };
      usedReceiptIds.add(r.receipt_id);
      return { value: r };
    }

    var drafts = [];
    var targetResults = [];
    var required = [];
    for (var eIndex = 0; eIndex < spell.effects.length; eIndex++) {
      var effect = spell.effects[eIndex];
      for (var tIndex = 0; tIndex < targets.length; tIndex++) {
        var targetId = targets[tIndex];
        var target = x.target_snapshots[targetId];
        if (!obj(target) || target.actorId !== targetId) return out('rejected', 'TARGET_SNAPSHOT_INVALID', 'Hedef snapshot kimliği eşleşmiyor: ' + targetId);
        var hit = true;
        if (effect.kind === 'attack') {
          if (!integer(target.armorClass, 0, 40)) return out('needs_input', 'TARGET_AC_REQUIRED', 'Büyü saldırısı için güncel hedef AC gerekli.', { required_inputs: [{ kind: 'target_ac', target_id: targetId }] });
          var attack = receipt(effect.effect_id, targetId, 'attack');
          if (attack.missing) { required.push(attack.need); continue; }
          if (attack.invalid) return out('rejected', 'ROLL_RECEIPT_INVALID', 'Büyü saldırısı zar makbuzu doğrulanamadı.');
          hit = attack.value.natural !== 1 && (attack.value.natural === 20 || attack.value.total >= target.armorClass);
        }
        if (!hit) { targetResults.push({ effect_id: effect.effect_id, target_id: targetId, outcome: 'miss' }); continue; }
        var dice = damageExpression(effect, spell, plan.slot_level, x.caster_level);
        if (!dice) return out('unsupported', 'DAMAGE_SCALING_UNSUPPORTED', 'Hasar tarifi güvenli zar ifadesine çözümlenemedi.');
        var critical = effect.kind === 'attack' && attack.value.natural === 20;
        var expectedDamageDice = critical ? criticalDice(dice) : dice;
        var damage = receipt(effect.effect_id, targetId, 'damage', expectedDamageDice);
        if (damage.missing) { required.push(damage.need); continue; }
        if (damage.invalid) return out('rejected', 'ROLL_RECEIPT_INVALID', 'Hasar zar makbuzu doğrulanamadı.');
        if (!!damage.value.critical !== critical) return out('rejected', 'DAMAGE_RECEIPT_INVALID', 'Hasar zar makbuzu veya kritik zar ifadesi saldırı sonucuyla tutarsız.');
        var amount = damage.value.total;
        var save = effect.save;
        var saveOutcome = null;
        if (obj(save)) {
          if (!integer(x.save_dc, 1, 40)) return out('needs_input', 'SAVE_DC_REQUIRED', 'Güncel büyü kurtarma DC’si gerekli.', { required_inputs: [{ kind: 'spell_save_dc' }] });
          var savingThrow = receipt(effect.effect_id, targetId, 'saving_throw');
          if (savingThrow.missing) { required.push(savingThrow.need); continue; }
          if (savingThrow.invalid) return out('rejected', 'SAVE_RECEIPT_INVALID', 'Kurtulma zar makbuzu doğrulanamadı.');
          var success = savingThrow.value.total >= x.save_dc;
          saveOutcome = success ? 'success' : 'failure';
          if (success && save.success === 'half') amount = Math.floor(amount / 2);
          else if (success && save.success === 'none') amount = 0;
        }
        drafts.push({ effectId: effect.effect_id, targetActorId: targetId, eventType: 'damage',
          source: { actorId: operation.caster_id, name: spell.name_tr || spell.id },
          payload: { amount: amount, damageType: effect.damage.type, magical: true, sourceKind: 'spell' } });
        targetResults.push({ effect_id: effect.effect_id, target_id: targetId, outcome: 'hit', damage: amount, damage_type: effect.damage.type, saving_throw: saveOutcome, critical: critical });
      }
    }
    if (required.length) return out('needs_input', 'AUTHORIZED_ROLLS_REQUIRED', 'Çözüm için yetkili zar makbuzları eksik.', { required_inputs: required });
    return out('resolved', null, null, { event_drafts: drafts,
      mechanical_result: { operation_id: operation.operation_id, spell_id: spell.id, slot_level: plan.slot_level, targets: targetResults,
        roll_receipt_ids: Array.from(usedReceiptIds) },
      narrative_handoff: { text: spell.name_tr + ' büyüsünün doğrulanmış mekanik sonucu hazır.' } });
  }

  return Object.freeze({ resolve: resolve, damageExpression: damageExpression, criticalDice: criticalDice });
});