(function (root, factory) {
  if (typeof module === 'object' && module.exports) module.exports = factory();
  else root.GMSpellResolverV1 = factory();
})(typeof globalThis !== 'undefined' ? globalThis : this, function () {
  'use strict';

  var ABILITIES = Object.freeze(['strength', 'dexterity', 'constitution', 'intelligence', 'wisdom', 'charisma']);
  var MAX_TARGETS = 100;
  var MAX_RECEIPTS = 500;

  function obj(v) { return v !== null && typeof v === 'object' && !Array.isArray(v); }
  function str(v) { return typeof v === 'string' ? v.trim() : ''; }
  function integer(v, min, max) { return Number.isInteger(v) && v >= min && v <= max; }
  function validToken(v, maxLength) {
    return typeof v === 'string' && v.length > 0 && v.length <= maxLength && v.trim() === v;
  }
  function out(status, code, message, extra) { return Object.assign({ status: status, code: code || null, message: message || null,
    mechanical_result: null, event_drafts: [], required_inputs: [], narrative_handoff: null }, extra || {}); }

  function sameRevisionMap(a, b) {
    if (!obj(a) || !obj(b)) return false;
    var aKeys = Object.keys(a).sort(), bKeys = Object.keys(b).sort();
    if (aKeys.length !== bKeys.length || aKeys.some(function (key, index) { return key !== bKeys[index]; })) return false;
    return aKeys.every(function (key) { return integer(a[key], 0, Number.MAX_SAFE_INTEGER) && a[key] === b[key]; });
  }

  function validRevisionMap(value) {
    if (!obj(value) || !integer(value.character, 0, Number.MAX_SAFE_INTEGER) ||
        !integer(value.combat, 0, Number.MAX_SAFE_INTEGER)) return false;
    return Object.keys(value).every(function (key) {
      return !!key && Number.isSafeInteger(value[key]) && value[key] >= 0;
    });
  }

  function sameStrings(a, b) {
    return Array.isArray(a) && Array.isArray(b) && a.length === b.length &&
      a.every(function (value, index) { return value === b[index]; });
  }

  function sameOperationBinding(binding, operation, spellId) {
    return obj(binding) &&
      binding.operation_id === operation.operation_id &&
      binding.request_digest === operation.request_digest &&
      binding.room_code === operation.room_code &&
      binding.member_id === operation.member_id &&
      binding.caster_id === operation.caster_id &&
      binding.spell_id === spellId &&
      binding.spell_id === operation.spell_id &&
      sameRevisionMap(binding.snapshot_revisions, operation.snapshot_revisions);
  }

  function sourceVerified(spell) {
    return Array.isArray(spell.sources) && spell.sources.some(function (source) {
      return obj(source) && source.role === 'primary_rule' && source.verified === true &&
        /2014/.test(String(source.book || '') + ' ' + String(source.source_version || ''));
    });
  }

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
    if (!terms.every(function (term) {
      return term.constant !== undefined ? integer(term.constant, 0, 10000) :
        integer(term.count, 1, 200) && integer(term.sides, 2, 1000);
    })) return null;
    return terms;
  }

  function renderDice(terms) {
    return terms.map(function (term, index) {
      var body = term.constant !== undefined ? String(term.constant) : String(term.count) + 'd' + String(term.sides);
      return (index === 0 ? (term.sign < 0 ? '-' : '') : (term.sign < 0 ? '-' : '+')) + body;
    }).join('');
  }

  function criticalDice(expression) {
    var terms = diceTerms(expression);
    if (!terms) return null;
    return renderDice(terms.map(function (term) {
      return term.constant !== undefined ? { sign: term.sign, constant: term.constant } :
        { sign: term.sign, count: term.count * 2, sides: term.sides };
    }));
  }

  function damageExpression(effect, spell, slotLevel, casterLevel) {
    var damage = effect && effect.damage;
    if (!obj(damage) || typeof damage.dice !== 'string') return null;
    var base = diceTerms(damage.dice);
    if (!base) return null;
    if (Array.isArray(damage.per_character_level)) {
      var selected = damage.per_character_level.filter(function (scale) {
        return obj(scale) && integer(scale.at_level, 1, 20) && scale.at_level <= casterLevel;
      }).sort(function (a, b) { return b.at_level - a.at_level; })[0];
      if (selected) { base = diceTerms(selected.dice); if (!base) return null; }
    }
    if (obj(damage.per_slot_level) && slotLevel > spell.level) {
      var extra = diceTerms(damage.per_slot_level.dice);
      if (!extra) return null;
      for (var i = 0; i < slotLevel - spell.level; i++) {
        base = base.concat(extra.map(function (term) { return Object.assign({}, term); }));
      }
    }
    return renderDice(base);
  }

  function validOperation(operation, spell, plan) {
    if (!obj(operation) || operation.state !== 'resolving') return { ok: false, code: 'OPERATION_NOT_RESOLVING',
      message: 'Yalnız resolving durumundaki Spell Operation çözümlenebilir.' };
    if (!validToken(operation.operation_id, 140) ||
        !validToken(operation.request_digest, 180) ||
        !validToken(operation.room_code, 128) || !validToken(operation.member_id, 180) ||
        !validToken(operation.caster_id, 180) ||
        !validToken(operation.spell_id, 120) || operation.spell_id !== spell.id) {
      return { ok: false, code: 'OPERATION_IDENTITY_INVALID',
        message: 'Spell Operation kimliği, digest, oda, üye, büyücü veya büyü alanı geçersiz.' };
    }
    if (!validRevisionMap(operation.snapshot_revisions)) return { ok: false, code: 'OPERATION_SNAPSHOT_REVISIONS_INVALID',
      message: 'Spell Operation karakter ve savaş revizyonlarını taşımıyor.' };
    if (!obj(plan) || plan.cast_id !== operation.operation_id || plan.spell_id !== spell.id ||
        !sameOperationBinding(plan.operation_binding, operation, spell.id)) {
      return { ok: false, code: 'PLAN_OPERATION_BINDING_MISMATCH',
        message: 'Hazırlanmış büyü planı aynı operation, digest, kimlik ve kaynak revizyonlarına bağlı değil.' };
    }
    if (!integer(plan.slot_level, spell.level, 9) || (spell.level === 0 && plan.slot_level !== 0)) {
      return { ok: false, code: 'PLAN_SLOT_LEVEL_INVALID', message: 'Planın büyü yuvası seviyesi büyü kaydıyla uyumlu değil.' };
    }
    if (plan.concentration !== (spell.concentration === true)) return { ok: false, code: 'PLAN_CONCENTRATION_MISMATCH',
      message: 'Planın konsantrasyon bilgisi kanonik büyü kaydıyla eşleşmiyor.' };
    if (!Array.isArray(plan.effects) || plan.effects.length !== spell.effects.length ||
        plan.effects.some(function (planned, index) {
          var actual = spell.effects[index];
          return !obj(planned) || !obj(actual) || planned.effect_id !== actual.effect_id || planned.kind !== actual.kind;
        })) {
      return { ok: false, code: 'PLAN_EFFECT_SET_MISMATCH',
        message: 'Hazırlanmış planın efekt kimlikleri kanonik büyü tarifleriyle eşleşmiyor.' };
    }
    if (!Array.isArray(plan.target_ids) || !plan.target_ids.length || plan.target_ids.length > MAX_TARGETS ||
        plan.target_ids.some(function (id) { return !validToken(id, 180); }) ||
        new Set(plan.target_ids).size !== plan.target_ids.length) {
      return { ok: false, code: 'PLAN_TARGET_SET_INVALID',
        message: 'Plan hedefleri boş, yinelenmiş veya sınır dışında.' };
    }
    return { ok: true };
  }

  function operationContextMatches(receipt, operation, plan, input) {
    if (!obj(receipt) || receipt.operation_id !== operation.operation_id ||
        receipt.request_digest !== operation.request_digest || receipt.room_code !== operation.room_code ||
        receipt.member_id !== operation.member_id || receipt.caster_id !== operation.caster_id ||
        receipt.spell_id !== operation.spell_id ||
        !sameRevisionMap(receipt.snapshot_revisions, operation.snapshot_revisions) ||
        !sameRevisionMap(receipt.current_snapshot_revisions, operation.snapshot_revisions)) return false;
    if (!integer(receipt.caster_level, 1, 20) || receipt.caster_level !== input.caster_level) return false;
    var hasSave = plan.effects.some(function (planned) {
      var source = input.spell.effects.find(function (candidate) { return candidate.effect_id === planned.effect_id; });
      return source && obj(source.save);
    });
    if (hasSave && (!integer(input.save_dc, 1, 40) || receipt.spell_save_dc !== input.save_dc)) return false;
    if (!hasSave && receipt.spell_save_dc !== undefined && receipt.spell_save_dc !== null &&
        !integer(receipt.spell_save_dc, 1, 40)) return false;
    return true;
  }

  function targetValidationMatches(receipt, operation, plan) {
    return obj(receipt) && receipt.operation_id === operation.operation_id &&
      receipt.request_digest === operation.request_digest && receipt.room_code === operation.room_code &&
      receipt.member_id === operation.member_id && receipt.caster_id === operation.caster_id &&
      receipt.spell_id === operation.spell_id &&
      sameRevisionMap(receipt.snapshot_revisions, operation.snapshot_revisions) &&
      sameStrings(receipt.target_ids, plan.target_ids);
  }

  function isSharedDamageEffect(effect) {
    if (!obj(effect) || effect.kind !== 'damage' || !obj(effect.target) ||
        !obj(effect.trigger) || effect.trigger.event_type !== 'spell_cast' ||
        effect.target.entity_type !== 'creature') return false;
    if (effect.target.role === 'all_eligible_creatures') return obj(effect.target.area);
    var count = effect.target.count;
    return effect.target.role === 'selected_target' && obj(count) &&
      count.unit === 'creatures' && integer(count.maximum, 2, MAX_TARGETS);
  }

  function receiptKey(effectId, targetId, kind, scope) {
    var normalizedScope = scope || 'target';
    var normalizedTarget = normalizedScope === 'effect' ? '*' : String(targetId);
    return effectId + '\u0000' + normalizedScope + '\u0000' + normalizedTarget + '\u0000' + kind;
  }

  function resolve(input) {
    var x = obj(input) ? input : {};
    var operation = x.operation, spell = x.spell, plan = x.plan;
    if (!obj(spell) || !str(spell.id) || spell.status !== 'verified' || !Array.isArray(spell.effects) || !spell.effects.length) {
      return out('unsupported', 'SPELL_NOT_VERIFIED', 'Kanonik 2014 büyü kaydı doğrulanmadan çözümlenemez.');
    }
    if (!sourceVerified(spell)) return out('unsupported', 'PRIMARY_SOURCE_UNVERIFIED', 'Doğrulanmış 2014 birincil kaynak provenansı bulunamadı.');
    var definitionIds = new Set();
    for (var i = 0; i < spell.effects.length; i++) {
      var effectDefinition = spell.effects[i];
      if (!obj(effectDefinition) || !str(effectDefinition.effect_id) || !str(effectDefinition.kind) ||
          definitionIds.has(effectDefinition.effect_id)) {
        return out('rejected', 'EFFECT_DEFINITION_INVALID', 'Büyü efekt kimliği veya tarifi geçersiz/tekrarlı.');
      }
      if (obj(effectDefinition.target) && effectDefinition.target.role === 'all_eligible_creatures' &&
          (effectDefinition.target.entity_type !== 'creature' || !obj(effectDefinition.target.area))) {
        return out('rejected', 'EFFECT_TARGET_INVALID',
          'Alan içindeki tüm yaratıkları hedefleyen efekt, yaratık türü ve typed alan tanımını taşımalı.');
      }
      definitionIds.add(effectDefinition.effect_id);
    }

    var operationCheck = validOperation(operation, spell, plan);
    if (!operationCheck.ok) return out('rejected', operationCheck.code, operationCheck.message);

    if (typeof x.verifyOperationContext !== 'function') return out('unsupported', 'OPERATION_CONTEXT_VERIFIER_REQUIRED',
      'Karakter ve savaş revizyonunu doğrulayan yetkili context verifier gerekli.');
    var operationContext = x.operation_context_receipt;
    if (!operationContextMatches(operationContext, operation, plan, x)) {
      return out('needs_input', 'OPERATION_CONTEXT_REQUIRED',
        'Operation kimliği, karakter/savaş revizyonu ve büyücü seviyesini doğrulayan güncel yetkili context makbuzu gerekli.', {
          required_inputs: [{ kind: 'authoritative_operation_context', operation_id: operation.operation_id,
            snapshot_revisions: operation.snapshot_revisions }]
        });
    }
    var contextVerified = false;
    try { contextVerified = x.verifyOperationContext(operationContext, operation, plan) === true; } catch (err) { contextVerified = false; }
    if (!contextVerified) return out('rejected', 'OPERATION_CONTEXT_INVALID',
      'Yetkili operation context makbuzu doğrulanamadı.');

    if (typeof x.verifyReceipt !== 'function') return out('unsupported', 'ROLL_VERIFIER_REQUIRED',
      'Zar makbuzlarını doğrulayan yetkili adapter gerekli.');

    var unsupportedEffects = spell.effects.filter(function (effect) { return ['attack', 'damage'].indexOf(effect.kind) < 0; });
    if (unsupportedEffects.length) return out('unsupported', 'EFFECT_RECIPE_UNSUPPORTED',
      'Bu recipe mevcut ortak savaş event modeline güvenli biçimde çevrilemiyor.', {
        required_inputs: unsupportedEffects.map(function (effect) {
          return { kind: 'special_handler', effect_id: effect.effect_id, effect_kind: effect.kind };
        })
      });

    var targets = plan.target_ids;
    var targetReceipt = x.target_validation_receipt;
    if (typeof x.verifyTargetValidation !== 'function') return out('unsupported', 'TARGET_VALIDATION_VERIFIER_REQUIRED',
      'Hedef uygunluğunu doğrulayan yetkili encounter verifier gerekli.');
    if (!targetValidationMatches(targetReceipt, operation, plan)) {
      return out('needs_input', 'TARGET_VALIDATION_REQUIRED',
        'Menzil, görüş, hedef uygunluğu ve aynı revizyon bağlamı yetkili encounter içinde doğrulanmalı.', {
          required_inputs: [{ kind: 'authoritative_target_validation', target_ids: targets }]
        });
    }
    var targetVerified = false;
    try { targetVerified = x.verifyTargetValidation(targetReceipt, operation, plan, x.target_snapshots) === true; } catch (err) { targetVerified = false; }
    if (!targetVerified) return out('rejected', 'TARGET_VALIDATION_INVALID', 'Hedef doğrulama makbuzu yetkili adapter tarafından onaylanmadı.');
    if (!obj(x.target_snapshots)) return out('needs_input', 'TARGET_SNAPSHOT_REQUIRED',
      'Güncel hedef savunma snapshot’ı gerekli.', { required_inputs: [{ kind: 'target_snapshots' }] });

    var targetSet = new Set(targets);
    var effectById = new Map(spell.effects.map(function (effect) { return [effect.effect_id, effect]; }));
    var receipts = Array.isArray(x.roll_receipts) ? x.roll_receipts : [];
    if (receipts.length > MAX_RECEIPTS) return out('rejected', 'ROLL_RECEIPT_LIMIT_EXCEEDED', 'Zar makbuzu sayısı işlem sınırını aşıyor.');
    var receiptByKey = new Map();
    var receiptIds = new Set();
    for (var ri = 0; ri < receipts.length; ri++) {
      var candidate = receipts[ri];
      if (!obj(candidate) || !validToken(candidate.receipt_id, 180) || receiptIds.has(candidate.receipt_id) ||
          candidate.operation_id !== operation.operation_id || candidate.request_digest !== operation.request_digest ||
          candidate.room_code !== operation.room_code || candidate.member_id !== operation.member_id ||
          candidate.caster_id !== operation.caster_id || candidate.spell_id !== operation.spell_id ||
          !sameRevisionMap(candidate.snapshot_revisions, operation.snapshot_revisions) ||
          !validToken(candidate.effect_id, 120) || !effectById.has(candidate.effect_id) ||
          ['attack', 'damage', 'saving_throw'].indexOf(candidate.kind) < 0) {
        return out('rejected', 'ROLL_RECEIPT_INVALID', 'Zar makbuzu işlem, büyü, efekt veya revizyon bağlamıyla eşleşmiyor.');
      }

      var receiptEffect = effectById.get(candidate.effect_id);
      var receiptScope = candidate.scope === undefined ? 'target' : candidate.scope;
      if (receiptScope !== 'target' && receiptScope !== 'effect') {
        return out('rejected', 'ROLL_RECEIPT_SCOPE_INVALID', 'Zar makbuzunun kapsamı target veya effect olmalı.');
      }
      if (receiptScope === 'effect') {
        if (candidate.kind !== 'damage' || candidate.target_id !== null || !isSharedDamageEffect(receiptEffect)) {
          return out('rejected', 'ROLL_RECEIPT_SCOPE_INVALID',
            'Effect kapsamlı zar yalnız aynı büyü atımında birden fazla yaratığa uygulanan ortak hasar zarı olabilir.');
        }
      } else if (candidate.kind === 'damage' && isSharedDamageEffect(receiptEffect)) {
        return out('rejected', 'ROLL_RECEIPT_SCOPE_INVALID',
          'Aynı anda birden fazla yaratığa hasar veren efekt için hedef başına hasar makbuzu değil, tek ortak effect makbuzu kullanılmalı.');
      } else if (!validToken(candidate.target_id, 180) || !targetSet.has(candidate.target_id)) {
        return out('rejected', 'ROLL_RECEIPT_TARGET_INVALID', 'Hedef kapsamlı zar makbuzu planın hedeflerinden birine bağlanmalı.');
      }

      if (candidate.kind === 'saving_throw' && (receiptScope !== 'target' || !obj(receiptEffect.save) ||
          candidate.ability !== receiptEffect.save.ability || ABILITIES.indexOf(candidate.ability) < 0)) {
        return out('rejected', 'SAVE_RECEIPT_INVALID', 'Kurtulma zarı makbuzundaki yetenek büyünün kurtulma tarifiyle eşleşmiyor.');
      }
      if (candidate.kind === 'attack' && (receiptScope !== 'target' ||
          !integer(candidate.total, 0, 10000) || !integer(candidate.natural, 1, 20))) {
        return out('rejected', 'ATTACK_RECEIPT_INVALID', 'Saldırı makbuzunda hedef kapsamı, geçerli toplam ve doğal d20 sonucu bulunmalı.');
      }
      if (candidate.kind === 'damage' && (!integer(candidate.total, 0, 100000) ||
          !str(candidate.dice_expression) || typeof candidate.critical !== 'boolean' ||
          (receiptScope === 'effect' && candidate.critical !== false))) {
        return out('rejected', 'DAMAGE_RECEIPT_INVALID', 'Hasar makbuzunda geçerli toplam, zar ifadesi ve tutarlı kritik işareti bulunmalı.');
      }
      if (candidate.kind === 'saving_throw' && !integer(candidate.total, 0, 10000)) {
        return out('rejected', 'SAVE_RECEIPT_INVALID', 'Kurtulma zarı makbuzunda geçerli toplam bulunmalı.');
      }
      var receiptVerified = false;
      try { receiptVerified = x.verifyReceipt(candidate, operation, plan) === true; } catch (err) { receiptVerified = false; }
      if (!receiptVerified) return out('rejected', 'ROLL_RECEIPT_INVALID', 'Zar makbuzu yetkili doğrulayıcı tarafından onaylanmadı.');

      var key = receiptKey(candidate.effect_id, receiptScope === 'effect' ? null : candidate.target_id,
        candidate.kind, receiptScope);
      if (receiptByKey.has(key)) return out('rejected', 'ROLL_RECEIPT_DUPLICATE',
        'Aynı efekt/kapsam/hedef/zar türü için birden fazla makbuz gönderildi.');
      receiptIds.add(candidate.receipt_id);
      receiptByKey.set(key, candidate);
    }

    function getReceipt(effectId, targetId, kind, expectedDice, scope) {
      var normalizedScope = scope || 'target';
      var value = receiptByKey.get(receiptKey(effectId, targetId, kind, normalizedScope));
      if (!value) return { missing: true, need: { kind: 'authorized_roll_receipt',
        scope: normalizedScope, effect_id: effectId,
        target_id: normalizedScope === 'effect' ? null : targetId,
        roll_kind: kind, dice_expression: expectedDice || null } };
      if (expectedDice && value.dice_expression !== expectedDice) return { invalid: true };
      return { value: value };
    }

    var drafts = [];
    var targetResults = [];
    var required = [];
    var usedReceiptIds = new Set();
    for (var eIndex = 0; eIndex < spell.effects.length; eIndex++) {
      var effect = spell.effects[eIndex];
      var sharedAreaDamage = isSharedDamageEffect(effect);
      var sharedDamageReceipt = null;
      var sharedDamageMissing = false;

      // An area-wide damage recipe has one damage roll for the whole effect, not one roll per creature.
      if (sharedAreaDamage) {
        var sharedDice = damageExpression(effect, spell, plan.slot_level, x.caster_level);
        if (!sharedDice) return out('unsupported', 'DAMAGE_SCALING_UNSUPPORTED',
          'Alan hasarı tarifi güvenli zar ifadesine çözümlenemedi.');
        var sharedDamage = getReceipt(effect.effect_id, null, 'damage', sharedDice, 'effect');
        if (sharedDamage.missing) {
          required.push(sharedDamage.need);
          sharedDamageMissing = true;
        } else if (sharedDamage.invalid) {
          return out('rejected', 'DAMAGE_RECEIPT_INVALID',
            'Ortak alan hasarı makbuzundaki zar ifadesi büyü tarifiyle eşleşmiyor.');
        } else {
          sharedDamageReceipt = sharedDamage.value;
          usedReceiptIds.add(sharedDamageReceipt.receipt_id);
        }
      }

      for (var tIndex = 0; tIndex < targets.length; tIndex++) {
        var targetId = targets[tIndex];
        var target = x.target_snapshots[targetId];
        if (!obj(target) || target.actorId !== targetId) {
          return out('rejected', 'TARGET_SNAPSHOT_INVALID', 'Hedef snapshot kimliği eşleşmiyor: ' + targetId);
        }

        var hit = true;
        var attackResult = null;
        if (effect.kind === 'attack') {
          if (!integer(target.armorClass, 0, 40)) return out('needs_input', 'TARGET_AC_REQUIRED',
            'Büyü saldırısı için güncel hedef AC gerekli.', { required_inputs: [{ kind: 'target_ac', target_id: targetId }] });
          var attack = getReceipt(effect.effect_id, targetId, 'attack');
          if (attack.missing) { required.push(attack.need); continue; }
          if (attack.invalid) return out('rejected', 'ATTACK_RECEIPT_INVALID', 'Saldırı makbuzunun zar ifadesi planla eşleşmiyor.');
          attackResult = attack.value;
          usedReceiptIds.add(attackResult.receipt_id);
          hit = attackResult.natural !== 1 && (attackResult.natural === 20 || attackResult.total >= target.armorClass);
        }
        if (!hit) {
          targetResults.push({ effect_id: effect.effect_id, target_id: targetId, outcome: 'miss' });
          continue;
        }

        var amount = null;
        var damageReceiptId = null;
        var critical = effect.kind === 'attack' && attackResult.natural === 20;
        if (sharedAreaDamage) {
          if (sharedDamageReceipt) {
            amount = sharedDamageReceipt.total;
            damageReceiptId = sharedDamageReceipt.receipt_id;
          }
        } else {
          var dice = damageExpression(effect, spell, plan.slot_level, x.caster_level);
          if (!dice) return out('unsupported', 'DAMAGE_SCALING_UNSUPPORTED',
            'Hasar tarifi güvenli zar ifadesine çözümlenemedi.');
          var expectedDamageDice = critical ? criticalDice(dice) : dice;
          var damage = getReceipt(effect.effect_id, targetId, 'damage', expectedDamageDice, 'target');
          if (damage.missing) { required.push(damage.need); continue; }
          if (damage.invalid) return out('rejected', 'DAMAGE_RECEIPT_INVALID',
            'Hasar makbuzundaki zar ifadesi büyü tarifiyle eşleşmiyor.');
          if (damage.value.critical !== critical) return out('rejected', 'DAMAGE_RECEIPT_INVALID',
            'Hasar makbuzundaki kritik işareti saldırı sonucuyla tutarsız.');
          amount = damage.value.total;
          damageReceiptId = damage.value.receipt_id;
          usedReceiptIds.add(damageReceiptId);
        }

        var save = effect.save;
        var saveOutcome = null;
        if (obj(save)) {
          if (ABILITIES.indexOf(save.ability) < 0 || ['half', 'none'].indexOf(save.success) < 0 ||
              save.failure !== 'full') {
            return out('unsupported', 'SAVE_OUTCOME_UNSUPPORTED',
              'Hasar büyüsünün kurtulma yeteneği veya başarılı kurtulma sonucu desteklenmiyor.');
          }
          if (!integer(x.save_dc, 1, 40)) return out('needs_input', 'SAVE_DC_REQUIRED',
            'Güncel ve yetkili büyü kurtarma DC’si gerekli.', { required_inputs: [{ kind: 'spell_save_dc' }] });
          var savingThrow = getReceipt(effect.effect_id, targetId, 'saving_throw', null, 'target');
          if (savingThrow.missing) { required.push(savingThrow.need); continue; }
          if (savingThrow.invalid) return out('rejected', 'SAVE_RECEIPT_INVALID', 'Kurtulma zarı makbuzu geçersiz.');
          usedReceiptIds.add(savingThrow.value.receipt_id);
          var success = savingThrow.value.total >= x.save_dc;
          saveOutcome = success ? 'success' : 'failure';
          if (amount !== null && success && save.success === 'half') amount = Math.floor(amount / 2);
          else if (amount !== null && success && save.success === 'none') amount = 0;
        }

        // The save results can be collected while the one shared area-damage receipt is still missing.
        if (sharedAreaDamage && sharedDamageMissing) continue;
        if (amount === null) return out('rejected', 'DAMAGE_RESULT_MISSING',
          'Hedef için doğrulanmış hasar sonucu bulunamadı.');

        drafts.push({ effectId: effect.effect_id, targetActorId: targetId, eventType: 'damage',
          source: { actorId: operation.caster_id, name: spell.name_tr || spell.id },
          payload: { amount: amount, damageType: effect.damage.type, magical: true, sourceKind: 'spell' } });
        targetResults.push({ effect_id: effect.effect_id, target_id: targetId, outcome: 'hit',
          damage: amount, damage_type: effect.damage.type, saving_throw: saveOutcome, critical: critical,
          damage_roll_scope: sharedAreaDamage ? 'effect' : 'target', damage_receipt_id: damageReceiptId });
      }
    }

    var unused = receipts.filter(function (receipt) { return !usedReceiptIds.has(receipt.receipt_id); });
    if (unused.length) return out('rejected', 'ROLL_RECEIPT_UNEXPECTED',
      'Çözümde kullanılmayan veya sonucu henüz oluşmamış bir zar makbuzu gönderildi.', {
        required_inputs: unused.map(function (receipt) { return { kind: 'remove_unmatched_roll_receipt', receipt_id: receipt.receipt_id }; })
      });
    if (required.length) return out('needs_input', 'AUTHORIZED_ROLLS_REQUIRED',
      'Çözüm için yetkili zar makbuzları eksik.', { required_inputs: required });

    return out('resolved', null, null, { event_drafts: drafts,
      mechanical_result: { operation_id: operation.operation_id, request_digest: operation.request_digest,
        spell_id: spell.id, snapshot_revisions: operation.snapshot_revisions, slot_level: plan.slot_level,
        targets: targetResults, roll_receipt_ids: Array.from(usedReceiptIds) },
      narrative_handoff: { text: spell.name_tr + ' büyüsünün doğrulanmış mekanik sonucu hazır.' } });
  }

  return Object.freeze({ resolve: resolve, damageExpression: damageExpression, criticalDice: criticalDice });
});
