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
  function cloneJson(value) { return JSON.parse(JSON.stringify(value)); }
  function isSpellCastEffect(effect) {
    // Legacy fixtures without trigger metadata are treated as immediate.
    return !obj(effect && effect.trigger) || effect.trigger.event_type === 'spell_cast';
  }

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
    var attestation = spell && spell.catalog_attestation;
    var fromPrivateCatalog = obj(attestation) &&
      attestation.authority === 'gm_combat.spell_catalog_v1' &&
      attestation.status === 'verified' && attestation.ruleset === 'dnd5e-2014' &&
      attestation.spell_id === spell.id && attestation.adapter_version === '1.0.0';
    var fromCanonicalSources = Array.isArray(spell.sources) && spell.sources.some(function (source) {
      return obj(source) && source.role === 'primary_rule' && source.verified === true &&
        /2014/.test(String(source.book || '') + ' ' + String(source.source_version || ''));
    });
    return fromPrivateCatalog || fromCanonicalSources;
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
    if (!obj(damage)) return null;
    var base = typeof damage.dice === 'string' ? diceTerms(damage.dice) : [];
    if (typeof damage.dice === 'string' && !base) return null;
    if (Array.isArray(damage.per_character_level) && damage.per_character_level.length) {
      if (!integer(casterLevel, 1, 20)) return null;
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
    // Burning Hands upcast damage is a single pool in 2014 (3d6, +1d6 per slot above 1st).
    // Normalize the typed additive recipe to the canonical expression used by S-02 receipts.
    if (spell && spell.id === 'burning_hands' && base.length &&
        base.every(function (term) { return term.constant === undefined && term.sign === 1 && term.sides === 6; })) {
      return String(base.reduce(function (count, term) { return count + term.count; }, 0)) + 'd6';
    }
    // Burning Hands upcast damage is one 2014 dice pool: 3d6 plus 1d6 per slot above 1st.
    // Normalize the additive recipe to the canonical expression used by the signed S-02 receipt.
    if (spell && spell.id === 'burning_hands' && base.length &&
        base.every(function (term) { return term.constant === undefined && term.sign === 1 && term.sides === 6; })) {
      return String(base.reduce(function (count, term) { return count + term.count; }, 0)) + 'd6';
    }
    return base.length ? renderDice(base) : null;
  }

  function hasUnreachedCharacterDamageTier(effect, casterLevel) {
    var damage = effect && effect.damage;
    if (!obj(damage) || damage.dice !== null || !Array.isArray(damage.per_character_level) ||
        !damage.per_character_level.length || !integer(casterLevel, 1, 20)) return false;
    var scales = damage.per_character_level;
    var allValid = scales.every(function (scale) {
      return obj(scale) && integer(scale.at_level, 1, 20) && typeof scale.dice === 'string' &&
        !!diceTerms(scale.dice);
    });
    return allValid && !scales.some(function (scale) { return scale.at_level <= casterLevel; });
  }

  function isBurningHandsObjectIgnitionEffect(effect) {
    return obj(effect) && effect.effect_id === 'burning_hands_ignite_flammable_objects' &&
      effect.kind === 'object_ignition' && obj(effect.trigger) &&
      effect.trigger.event_type === 'spell_cast' && effect.trigger.actor_role === 'caster' &&
      effect.trigger.activation === 'automatic' && obj(effect.target) &&
      effect.target.entity_type === 'object' && effect.target.role === 'affected_object' &&
      obj(effect.target.area) && effect.target.area.kind === 'self' && effect.target.area.shape === 'cone' &&
      obj(effect.target.area.area_size) && effect.target.area.area_size.unit === 'feet' &&
      effect.target.area.area_size.length === 15 && obj(effect.details) &&
      effect.details.excludes_worn_objects === true && effect.details.excludes_carried_objects === true &&
      effect.details.ignites_flammable_objects === true;
  }

  function isBurningHandsBundle(spell) {
    if (!obj(spell) || spell.id !== 'burning_hands' || !Array.isArray(spell.effects) || spell.effects.length !== 2) return false;
    var damage = spell.effects.find(function (effect) {
      return obj(effect) && effect.effect_id === 'burning_hands_cone_dexterity_save_fire_damage';
    });
    var ignition = spell.effects.find(isBurningHandsObjectIgnitionEffect);
    return !!(damage && ignition && damage.kind === 'damage' && obj(damage.trigger) &&
      damage.trigger.event_type === 'spell_cast' && damage.trigger.actor_role === 'caster' &&
      obj(damage.target) && damage.target.entity_type === 'creature' &&
      damage.target.role === 'all_eligible_creatures' && obj(damage.target.area) &&
      damage.target.area.kind === 'self' && damage.target.area.shape === 'cone' &&
      obj(damage.target.area.area_size) && damage.target.area.area_size.unit === 'feet' &&
      damage.target.area.area_size.length === 15 && obj(damage.damage) &&
      damage.damage.type === 'fire' && damage.damage.dice === '3d6' &&
      obj(damage.damage.per_slot_level) && damage.damage.per_slot_level.dice === '1d6' &&
      damage.damage.per_slot_level.type === 'fire' && obj(damage.save) &&
      damage.save.ability === 'dexterity' && damage.save.damage_on_success === 'half' &&
      damage.save.damage_on_failure === 'full');
  }


  function isFireballObjectIgnitionEffect(effect) {
    return obj(effect) && effect.effect_id === 'fireball_ignite_unattended_flammable_objects' &&
      effect.kind === 'object_ignition' && obj(effect.trigger) &&
      effect.trigger.event_type === 'spell_cast' && effect.trigger.actor_role === 'caster' &&
      effect.trigger.activation === 'automatic' && obj(effect.target) &&
      effect.target.entity_type === 'object' && effect.target.role === 'affected_object' &&
      obj(effect.target.area) && effect.target.area.kind === 'point' &&
      effect.target.area.shape === 'sphere' && obj(effect.target.area.area_size) &&
      effect.target.area.area_size.unit === 'feet' && effect.target.area.area_size.radius === 20 &&
      obj(effect.details) && effect.details.excludes_worn_objects === true &&
      effect.details.excludes_carried_objects === true && effect.details.ignites_flammable_objects === true;
  }

  function isFireballBundle(spell) {
    if (!obj(spell) || spell.id !== 'fireball' || spell.level !== 3 ||
        !Array.isArray(spell.effects) || spell.effects.length !== 2) return false;
    var damage = spell.effects.find(function (effect) {
      return obj(effect) && effect.effect_id === 'fireball_creature_save_damage';
    });
    var ignition = spell.effects.find(isFireballObjectIgnitionEffect);
    var damageArea = damage && obj(damage.target) ? damage.target.area : null;
    var ignitionArea = ignition && obj(ignition.target) ? ignition.target.area : null;
    var range = damage && obj(damage.target) ? (damage.target.range || {}) : {};
    return !!(damage && ignition && damage.kind === 'damage' && obj(damage.trigger) &&
      damage.trigger.event_type === 'spell_cast' && damage.trigger.actor_role === 'caster' &&
      damage.trigger.activation === 'automatic' && obj(damage.target) &&
      damage.target.entity_type === 'creature' && damage.target.role === 'all_eligible_creatures' &&
      obj(damageArea) && damageArea.kind === 'point' && damageArea.shape === 'sphere' &&
      obj(damageArea.area_size) && damageArea.area_size.unit === 'feet' && damageArea.area_size.radius === 20 &&
      obj(ignitionArea) && ignitionArea.kind === damageArea.kind && ignitionArea.shape === damageArea.shape &&
      obj(ignitionArea.area_size) && ignitionArea.area_size.unit === damageArea.area_size.unit &&
      ignitionArea.area_size.radius === damageArea.area_size.radius &&
      obj(damage.damage) && damage.damage.type === 'fire' && damage.damage.dice === '8d6' &&
      obj(damage.damage.per_slot_level) && damage.damage.per_slot_level.dice === '1d6' &&
      damage.damage.per_slot_level.type === 'fire' && obj(damage.save) &&
      damage.save.ability === 'dexterity' && damage.save.damage_on_success === 'half' &&
      damage.save.damage_on_failure === 'full' &&
      range.kind === 'point' && range.distance === 150 && range.unit === 'feet');
  }

  function isSupportedAreaObjectIgnitionBundle(spell) {
    return isBurningHandsBundle(spell) || isFireballBundle(spell);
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
    if (!Array.isArray(plan.target_ids)) return { ok: false, code: 'PLAN_TARGET_SET_INVALID',
      message: 'Plan hedefleri bir dizi olmalı.' };
    if (!Array.isArray(plan.attack_instances) || plan.attack_instances.length > MAX_RECEIPTS) {
      return { ok: false, code: 'PLAN_ATTACK_INSTANCES_INVALID',
        message: 'Plan saldırı örneklerini dizi olarak taşımalı.' };
    }
    var attackEffectIds = new Set(spell.effects.filter(function (effect) {
      return effect.kind === 'attack' && isSpellCastEffect(effect);
    }).map(function (effect) { return effect.effect_id; }));
    var instanceIds = new Set();
    var instanceIndexes = new Set();
    for (var ai = 0; ai < plan.attack_instances.length; ai++) {
      var instance = plan.attack_instances[ai];
      if (!obj(instance) || !validToken(instance.attack_instance_id, 180) ||
          !attackEffectIds.has(instance.effect_id) || !integer(instance.attack_instance_index, 1, MAX_TARGETS) ||
          !validToken(instance.target_id, 180) || plan.target_ids.indexOf(instance.target_id) < 0 ||
          instance.attack_instance_id !== instance.effect_id + ':attack:' + String(instance.attack_instance_index) ||
          instanceIds.has(instance.attack_instance_id)) {
        return { ok: false, code: 'PLAN_ATTACK_INSTANCES_INVALID',
          message: 'Saldırı örneği kimliği, efekti, sırası veya hedefi geçersiz.' };
      }
      var indexKey = instance.effect_id + '\\u0000' + String(instance.attack_instance_index);
      if (instanceIndexes.has(indexKey)) return { ok: false, code: 'PLAN_ATTACK_INSTANCES_DUPLICATE',
        message: 'Aynı efekt içinde saldırı örneği sırası yinelenemez.' };
      instanceIds.add(instance.attack_instance_id);
      instanceIndexes.add(indexKey);
    }
    if (Array.from(attackEffectIds).some(function (effectId) {
      return !plan.attack_instances.some(function (instance) { return instance.effect_id === effectId; });
    }) || plan.attack_instances.some(function (instance) { return !attackEffectIds.has(instance.effect_id); })) {
      return { ok: false, code: 'PLAN_ATTACK_INSTANCES_MISSING',
        message: 'Saldırı efektleriyle saldırı örnekleri bire bir eşleşmeli.' };
    }
    if (!Array.isArray(plan.target_ids) || (!plan.target_ids.length && !isSupportedAreaObjectIgnitionBundle(spell)) ||
        plan.target_ids.length > MAX_TARGETS ||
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
      return source && isSpellCastEffect(source) && obj(source.save);
    });
    if (hasSave && (!integer(input.save_dc, 1, 40) || receipt.spell_save_dc !== input.save_dc)) return false;
    if (!hasSave && receipt.spell_save_dc !== undefined && receipt.spell_save_dc !== null &&
        !integer(receipt.spell_save_dc, 1, 40)) return false;
    var hasCharacterLevelScaling = input.spell.effects.some(function (effect) {
      if (!isSpellCastEffect(effect)) return false;
      var attackScaling = effect.kind === 'attack' && Array.isArray(effect.scaling) &&
        effect.scaling.some(function (scale) { return obj(scale) && scale.by === 'character_level' &&
          ['beam_count', 'ray_count', 'attack_count'].indexOf(scale.property) >= 0; });
      var damageScaling = obj(effect.damage) && Array.isArray(effect.damage.per_character_level) &&
        effect.damage.per_character_level.length > 0;
      return attackScaling || damageScaling;
    });
    if (hasCharacterLevelScaling &&
        (!integer(receipt.total_character_level, 1, 20) || receipt.total_character_level !== input.total_character_level)) return false;
    return true;
  }

  function targetValidationMatches(receipt, operation, plan) {
    return obj(receipt) && receipt.operation_id === operation.operation_id &&
      receipt.request_digest === operation.request_digest && receipt.room_code === operation.room_code &&
      receipt.member_id === operation.member_id && receipt.caster_id === operation.caster_id &&
      receipt.spell_id === operation.spell_id &&
      sameRevisionMap(receipt.snapshot_revisions, operation.snapshot_revisions) &&
      sameStrings(receipt.target_ids, plan.target_ids) &&
      sameAttackInstances(Array.isArray(receipt.attack_instances) ? receipt.attack_instances : [], plan.attack_instances);
  }

  function isSupportedAttackResolvedChildEffect(effect, effects) {
    var trigger = effect && effect.trigger;
    var conditions = obj(trigger) && obj(trigger.conditions) ? trigger.conditions : null;
    if (!obj(trigger) || trigger.event_type !== 'attack_resolved' || !conditions ||
        ['hit', 'miss'].indexOf(conditions.attack_outcome) < 0 ||
        ['automatic', 'optional', 'on_demand'].indexOf(trigger.activation) < 0 ||
        ['caster', 'attacker', 'target', 'affected_creature', 'any_creature', 'owner', 'other'].indexOf(trigger.actor_role) < 0 ||
        !validToken(trigger.armed_by_effect_id, 120) || typeof trigger.consume_on_trigger !== 'boolean') return false;
    var unsupportedConditions = ['saving_throw_outcome', 'movement', 'area', 'resource', 'check_kind', 'use_count'];
    if (unsupportedConditions.some(function (key) { return conditions[key] !== null && conditions[key] !== undefined; })) return false;
    var source = effects.find(function (candidate) { return candidate.effect_id === trigger.armed_by_effect_id; });
    return !!(source && source.kind === 'attack' && isSpellCastEffect(source));
  }

  function isSupportedAttackResolvedDamageChildEffect(effect, effects) {
    var trigger = effect && effect.trigger;
    var target = effect && effect.target;
    var damage = effect && effect.damage;
    return effect && effect.kind === 'damage' &&
      isSupportedAttackResolvedChildEffect(effect, effects) &&
      trigger.activation === 'automatic' && trigger.actor_role === 'attacker' &&
      trigger.conditions.attack_outcome === 'hit' && trigger.consume_on_trigger === true &&
      obj(target) && target.entity_type === 'creature' && target.role === 'original_target' &&
      target.count === null && target.range === null && target.area === null &&
      obj(damage) && typeof damage.dice === 'string' && typeof damage.type === 'string' &&
      !obj(effect.save) && (!obj(effect.details) || Object.keys(effect.details).length === 0);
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

  function attackInstanceCount(effect, totalCharacterLevel, slotLevel) {
    if (!obj(effect) || effect.kind !== 'attack') return 0;
    var count = obj(effect.attack) && Number.isInteger(effect.attack.attacks_per_cast)
      ? effect.attack.attacks_per_cast : 1;
    if (!integer(count, 1, MAX_TARGETS)) return null;
    var scales = (Array.isArray(effect.scaling) ? effect.scaling : []).filter(function (scale) {
      return obj(scale) && ['beam_count', 'ray_count', 'attack_count'].indexOf(scale.property) >= 0;
    });
    if (!scales.length) return count;
    var dimensions = new Set(scales.map(function (scale) { return scale.by; }));
    if (dimensions.size !== 1 || ['character_level', 'spell_slot_level'].indexOf(scales[0].by) < 0) return null;
    var dimension = scales[0].by;
    var level = dimension === 'character_level' ? totalCharacterLevel : slotLevel;
    if (!integer(level, 1, 20)) return null;
    var seen = new Set();
    var applicable = scales.filter(function (scale) {
      if (!integer(scale.at_level, 1, 20) || !integer(scale.value, 1, MAX_TARGETS) || seen.has(scale.at_level)) return false;
      seen.add(scale.at_level);
      return scale.at_level <= level;
    }).sort(function (a, b) { return b.at_level - a.at_level; })[0];
    if (seen.size !== scales.length) return null;
    return applicable ? applicable.value : count;
  }

  function sameAttackInstances(a, b) {
    if (!Array.isArray(a) || !Array.isArray(b) || a.length !== b.length) return false;
    return a.every(function (instance, index) {
      var expected = b[index];
      return obj(instance) && obj(expected) &&
        instance.attack_instance_id === expected.attack_instance_id &&
        instance.effect_id === expected.effect_id &&
        instance.attack_instance_index === expected.attack_instance_index &&
        instance.target_id === expected.target_id;
    });
  }

  function receiptKey(effectId, targetId, kind, scope, attackInstanceId) {
    var normalizedScope = scope || 'target';
    var normalizedTarget = normalizedScope === 'effect' ? '*' :
      (normalizedScope === 'attack_instance' ? String(attackInstanceId) : String(targetId));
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

    for (var attackEffectIndex = 0; attackEffectIndex < spell.effects.length; attackEffectIndex++) {
      var attackEffect = spell.effects[attackEffectIndex];
      if (attackEffect.kind !== 'attack' || !isSpellCastEffect(attackEffect)) continue;
      var expectedAttackCount = attackInstanceCount(attackEffect, operationContext.total_character_level, plan.slot_level);
      var actualAttackInstances = plan.attack_instances.filter(function (instance) { return instance.effect_id === attackEffect.effect_id; });
      if (!expectedAttackCount || actualAttackInstances.length !== expectedAttackCount ||
          actualAttackInstances.some(function (instance, index) { return instance.attack_instance_index !== index + 1; })) {
        return out('rejected', 'PLAN_ATTACK_COUNT_MISMATCH',
          'Planın saldırı örneği sayısı büyünün yetkili karakter seviyesi/yuva seviyesi ölçeklemesiyle eşleşmiyor.');
      }
    }

    if (typeof x.verifyReceipt !== 'function') return out('unsupported', 'ROLL_VERIFIER_REQUIRED',
      'Zar makbuzlarını doğrulayan yetkili adapter gerekli.');

    var unsupportedEffects = spell.effects.filter(function (effect) {
      if (!isSpellCastEffect(effect)) return false;
      if (effect.kind === 'object_ignition' && isSupportedAreaObjectIgnitionBundle(spell) &&
          (isBurningHandsObjectIgnitionEffect(effect) || isFireballObjectIgnitionEffect(effect))) return false;
      return ['attack', 'damage'].indexOf(effect.kind) < 0;
    });
    if (unsupportedEffects.length) return out('unsupported', 'EFFECT_RECIPE_UNSUPPORTED',
      'Büyü atımında hemen çözümlenmesi gereken efekt türü bu resolver sürümünde desteklenmiyor.', {
        required_inputs: unsupportedEffects.map(function (effect) {
          return { kind: 'special_handler', effect_id: effect.effect_id, effect_kind: effect.kind };
        })
      });
    var unsupportedTriggers = spell.effects.filter(function (effect) {
      return !isSpellCastEffect(effect) && !isSupportedAttackResolvedChildEffect(effect, spell.effects);
    });
    if (unsupportedTriggers.length) return out('unsupported', 'TRIGGER_RECIPE_UNSUPPORTED',
      'Gecikmeli efekt yalnızca aynı büyü atımındaki saldırının doğrulanmış isabet/ıskalama sonucuna bağlıysa bu aşamada eşleştirilebilir.', {
        required_inputs: unsupportedTriggers.map(function (effect) {
          return { kind: 'typed_trigger_handler', effect_id: effect.effect_id,
            event_type: obj(effect.trigger) ? effect.trigger.event_type || null : null,
            armed_by_effect_id: obj(effect.trigger) ? effect.trigger.armed_by_effect_id || null : null };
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
      if (receiptScope !== 'target' && receiptScope !== 'effect' && receiptScope !== 'attack_instance') {
        return out('rejected', 'ROLL_RECEIPT_SCOPE_INVALID', 'Zar makbuzunun kapsamı target, effect veya attack_instance olmalı.');
      }
      var attackInstance = receiptScope === 'attack_instance'
        ? plan.attack_instances.find(function (instance) { return instance.attack_instance_id === candidate.attack_instance_id; })
        : null;
      if (receiptScope === 'attack_instance') {
        var primaryAttackEffectReceipt = !!(attackInstance && attackInstance.effect_id === candidate.effect_id &&
          receiptEffect.kind === 'attack');
        var followupDamageReceipt = !!(attackInstance && candidate.kind === 'damage' && receiptEffect.kind === 'damage' &&
          isSupportedAttackResolvedDamageChildEffect(receiptEffect, spell.effects) &&
          receiptEffect.trigger.armed_by_effect_id === attackInstance.effect_id);
        var validAttackInstanceReceipt = candidate.kind === 'attack'
          ? primaryAttackEffectReceipt
          : candidate.kind === 'damage' && (primaryAttackEffectReceipt || followupDamageReceipt);
        if (!attackInstance || attackInstance.target_id !== candidate.target_id || !validAttackInstanceReceipt) {
          return out('rejected', 'ROLL_RECEIPT_ATTACK_INSTANCE_INVALID',
            'Saldırı/hasar makbuzu gerçek saldırı örneğiyle veya ona bağlı doğrudan takip hasarıyla eşleşmeli.');
        }
      } else if (candidate.kind === 'attack' || (receiptEffect.kind === 'attack' && candidate.kind === 'damage')) {
        return out('rejected', 'ROLL_RECEIPT_SCOPE_INVALID',
          'Saldırı ve saldırıya bağlı hasar makbuzları attack_instance kapsamı taşımalı.');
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
      if (candidate.kind === 'attack' && (receiptScope !== 'attack_instance' ||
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
        candidate.kind, receiptScope, candidate.attack_instance_id);
      if (receiptByKey.has(key)) return out('rejected', 'ROLL_RECEIPT_DUPLICATE',
        'Aynı efekt/kapsam/hedef/zar türü için birden fazla makbuz gönderildi.');
      receiptIds.add(candidate.receipt_id);
      receiptByKey.set(key, candidate);
    }

    function getReceipt(effectId, targetId, kind, expectedDice, scope, attackInstanceId) {
      var normalizedScope = scope || 'target';
      var value = receiptByKey.get(receiptKey(effectId, targetId, kind, normalizedScope, attackInstanceId));
      if (!value) return { missing: true, need: { kind: 'authorized_roll_receipt',
        scope: normalizedScope, effect_id: effectId,
        target_id: normalizedScope === 'effect' ? null : targetId,
        attack_instance_id: normalizedScope === 'attack_instance' ? attackInstanceId : null,
        roll_kind: kind, dice_expression: expectedDice || null } };
      if (expectedDice && value.dice_expression !== expectedDice) return { invalid: true };
      return { value: value };
    }

    var drafts = [];
    var attackResults = [];
    var targetResults = [];
    var required = [];
    var usedReceiptIds = new Set();
    for (var eIndex = 0; eIndex < spell.effects.length; eIndex++) {
      var effect = spell.effects[eIndex];
      if (!isSpellCastEffect(effect) || effect.kind === 'object_ignition') continue;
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

      var workItems = effect.kind === 'attack'
        ? plan.attack_instances.filter(function (instance) { return instance.effect_id === effect.effect_id; })
        : targets.map(function (targetId) { return { target_id: targetId, attack_instance_id: null }; });
      for (var tIndex = 0; tIndex < workItems.length; tIndex++) {
        var workItem = workItems[tIndex];
        var targetId = workItem.target_id;
        var attackInstanceId = workItem.attack_instance_id || null;
        var target = x.target_snapshots[targetId];
        if (!obj(target) || target.actorId !== targetId) {
          return out('rejected', 'TARGET_SNAPSHOT_INVALID', 'Hedef snapshot kimliği eşleşmiyor: ' + targetId);
        }

        var hit = true;
        var attackResult = null;
        if (effect.kind === 'attack') {
          if (!integer(target.armorClass, 0, 40)) return out('needs_input', 'TARGET_AC_REQUIRED',
            'Büyü saldırısı için güncel hedef AC gerekli.', { required_inputs: [{ kind: 'target_ac', target_id: targetId }] });
          var attack = getReceipt(effect.effect_id, targetId, 'attack', null, 'attack_instance', attackInstanceId);
          if (attack.missing) { required.push(attack.need); continue; }
          if (attack.invalid) return out('rejected', 'ATTACK_RECEIPT_INVALID', 'Saldırı makbuzunun zar ifadesi planla eşleşmiyor.');
          attackResult = attack.value;
          usedReceiptIds.add(attackResult.receipt_id);
          hit = attackResult.natural !== 1 && (attackResult.natural === 20 || attackResult.total >= target.armorClass);
          var attackCritical = attackResult.natural === 20;
          attackResults.push({
            effect_id: effect.effect_id,
            target_id: targetId,
            attack_instance_id: attackInstanceId,
            outcome: hit ? 'hit' : 'miss',
            total: attackResult.total,
            natural: attackResult.natural,
            target_ac: target.armorClass,
            critical: attackCritical
          });
        }
        if (!hit) {
          targetResults.push({ effect_id: effect.effect_id, target_id: targetId, attack_instance_id: attackInstanceId,
            outcome: 'miss', damage_applied: false, critical: false });
          continue;
        }

        // An attack recipe may describe only the attack roll. A hit is still a complete
        // mechanical outcome; it must not implicitly require a damage recipe or receipt.
        if (effect.kind === 'attack' && (effect.damage === undefined || effect.damage === null)) {
          targetResults.push({ effect_id: effect.effect_id, target_id: targetId, attack_instance_id: attackInstanceId,
            outcome: 'hit', damage: null, damage_type: null, saving_throw: null,
            critical: attackResult.natural === 20, damage_applied: false,
            damage_roll_scope: null, damage_receipt_id: null });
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
          if (!dice && effect.kind === 'attack' && hasUnreachedCharacterDamageTier(effect, x.caster_level)) {
            targetResults.push({ effect_id: effect.effect_id, target_id: targetId, attack_instance_id: attackInstanceId,
              outcome: 'hit', damage: null, damage_type: null, saving_throw: null,
              critical: critical, damage_applied: false, damage_roll_scope: null, damage_receipt_id: null });
            continue;
          }
          if (!dice) return out('unsupported', 'DAMAGE_SCALING_UNSUPPORTED',
            'Hasar tarifi güvenli zar ifadesine çözümlenemedi.');
          var expectedDamageDice = critical ? criticalDice(dice) : dice;
          var damageScope = effect.kind === 'attack' ? 'attack_instance' : 'target';
          var damage = getReceipt(effect.effect_id, targetId, 'damage', expectedDamageDice, damageScope, attackInstanceId);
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
          var hasTypedDamageOutcome = save.damage_on_success !== undefined || save.damage_on_failure !== undefined;
          var successDamage = hasTypedDamageOutcome ? save.damage_on_success : save.success;
          var failureDamage = hasTypedDamageOutcome ? save.damage_on_failure : save.failure;
          var validDamageOutcome = function (value) { return ['none', 'half', 'full'].indexOf(value) >= 0; };
          var legacyOutcomeValid = ['half', 'none'].indexOf(successDamage) >= 0 && failureDamage === 'full';
          var typedOutcomeValid = validDamageOutcome(successDamage) && validDamageOutcome(failureDamage);
          if (ABILITIES.indexOf(save.ability) < 0 ||
              !(hasTypedDamageOutcome ? typedOutcomeValid : legacyOutcomeValid)) {
            return out('unsupported', 'SAVE_OUTCOME_UNSUPPORTED',
              'Hasar büyüsünün kurtulma yeteneği ve başarı/başarısızlık hasar sonucu typed none/half/full olmalı.');
          }
          if (!integer(x.save_dc, 1, 40)) return out('needs_input', 'SAVE_DC_REQUIRED',
            'Güncel ve yetkili büyü kurtarma DC’si gerekli.', { required_inputs: [{ kind: 'spell_save_dc' }] });
          var savingThrow = getReceipt(effect.effect_id, targetId, 'saving_throw', null, 'target');
          if (savingThrow.missing) { required.push(savingThrow.need); continue; }
          if (savingThrow.invalid) return out('rejected', 'SAVE_RECEIPT_INVALID', 'Kurtulma zarı makbuzu geçersiz.');
          usedReceiptIds.add(savingThrow.value.receipt_id);
          var success = savingThrow.value.auto_failure === true
            ? false
            : (typeof savingThrow.value.success === 'boolean'
              ? savingThrow.value.success : savingThrow.value.total >= x.save_dc);
          if (savingThrow.value.auto_failure === true && !['strength','dexterity'].includes(save.ability)) {
            return out('rejected', 'SAVE_AUTO_FAILURE_ABILITY_INVALID',
              'Otomatik başarısızlık yalnız Strength/Dexterity kurtarmaları için uygulanabilir.');
          }
          saveOutcome = success ? 'success' : 'failure';
          var damageOutcome = success ? successDamage : failureDamage;
          if (amount !== null && damageOutcome === 'half') amount = Math.floor(amount / 2);
          else if (amount !== null && damageOutcome === 'none') amount = 0;
        }

        // The save results can be collected while the one shared area-damage receipt is still missing.
        if (sharedAreaDamage && sharedDamageMissing) continue;
        if (amount === null) return out('rejected', 'DAMAGE_RESULT_MISSING',
          'Hedef için doğrulanmış hasar sonucu bulunamadı.');

        drafts.push({ effectId: effect.effect_id, targetActorId: targetId, eventType: 'damage',
          source: { actorId: operation.caster_id, name: spell.name_tr || spell.id },
          payload: { amount: amount, damageType: effect.damage.type, magical: true, sourceKind: 'spell' } });
        targetResults.push({ effect_id: effect.effect_id, target_id: targetId, attack_instance_id: attackInstanceId, outcome: 'hit',
          damage: amount, damage_type: effect.damage.type, saving_throw: saveOutcome, critical: critical,
          damage_applied: true, damage_roll_scope: sharedAreaDamage ? 'effect' : 'target', damage_receipt_id: damageReceiptId });
      }
    }

    var matchedTriggers = [];
    for (var triggerIndex = 0; triggerIndex < spell.effects.length; triggerIndex++) {
      var triggerEffect = spell.effects[triggerIndex];
      if (isSpellCastEffect(triggerEffect)) continue;
      var trigger = triggerEffect.trigger;
      var expectedOutcome = trigger.conditions.attack_outcome;
      var matchingAttacks = attackResults.filter(function (attackResult) {
        return attackResult.effect_id === trigger.armed_by_effect_id && attackResult.outcome === expectedOutcome;
      });
      if (trigger.consume_on_trigger === true) matchingAttacks = matchingAttacks.slice(0, 1);

      for (var matchIndex = 0; matchIndex < matchingAttacks.length; matchIndex++) {
        var attackResult = matchingAttacks[matchIndex];
        var matchedTrigger = {
          effect_id: triggerEffect.effect_id,
          effect_kind: triggerEffect.kind,
          trigger_event: 'attack_resolved',
          actor_role: trigger.actor_role,
          activation: trigger.activation,
          attack_outcome: expectedOutcome,
          armed_by_effect_id: trigger.armed_by_effect_id,
          consume_on_trigger: trigger.consume_on_trigger,
          source_actor_id: operation.caster_id,
          source_target_id: attackResult.target_id,
          source_attack_instance_id: attackResult.attack_instance_id,
          source_attack: cloneJson(attackResult),
          effect_recipe: cloneJson(triggerEffect),
          execution_status: 'matched_pending_handler'
        };

        // Only the narrow, single-target, no-save damage contract is executed here.
        // More complex damage children remain matched for their dedicated handler.
        if (isSupportedAttackResolvedDamageChildEffect(triggerEffect, spell.effects)) {
          var followupDice = damageExpression(triggerEffect, spell, plan.slot_level, x.caster_level);
          var followupCritical = attackResult.critical === true;
          var expectedFollowupDice = followupCritical && followupDice ? criticalDice(followupDice) : followupDice;
          if (expectedFollowupDice) {
            var followupDamage = getReceipt(triggerEffect.effect_id, attackResult.target_id, 'damage',
              expectedFollowupDice, 'attack_instance', attackResult.attack_instance_id);
            if (followupDamage.missing) {
              required.push(followupDamage.need);
              matchedTrigger.execution_status = 'awaiting_damage_receipt';
            } else if (followupDamage.invalid) {
              return out('rejected', 'DAMAGE_RECEIPT_INVALID',
                'Takip hasarı makbuzundaki zar ifadesi büyü yuvası/karakter seviyesi ve kritik sonucuyla eşleşmiyor.');
            } else {
              if (followupDamage.value.critical !== followupCritical) return out('rejected', 'DAMAGE_RECEIPT_INVALID',
                'Takip hasarı makbuzundaki kritik işareti kaynak saldırı sonucuyla tutarsız.');
              usedReceiptIds.add(followupDamage.value.receipt_id);
              drafts.push({ effectId: triggerEffect.effect_id, targetActorId: attackResult.target_id, eventType: 'damage',
                source: { actorId: operation.caster_id, name: spell.name_tr || spell.id },
                payload: { amount: followupDamage.value.total, damageType: triggerEffect.damage.type,
                  magical: true, sourceKind: 'spell' } });
              targetResults.push({ effect_id: triggerEffect.effect_id, target_id: attackResult.target_id,
                attack_instance_id: attackResult.attack_instance_id, outcome: 'triggered',
                damage: followupDamage.value.total, damage_type: triggerEffect.damage.type,
                saving_throw: null, critical: followupCritical, damage_applied: true,
                damage_roll_scope: 'attack_instance', damage_receipt_id: followupDamage.value.receipt_id });
              matchedTrigger.execution_status = 'event_draft_created';
              matchedTrigger.damage = followupDamage.value.total;
              matchedTrigger.damage_type = triggerEffect.damage.type;
              matchedTrigger.critical = followupCritical;
              matchedTrigger.damage_receipt_id = followupDamage.value.receipt_id;
            }
          }
        }
        matchedTriggers.push(matchedTrigger);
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
        attacks: attackResults, targets: targetResults, matched_triggers: matchedTriggers,
        roll_receipt_ids: Array.from(usedReceiptIds) },
      narrative_handoff: { text: spell.name_tr + ' büyüsünün doğrulanmış mekanik sonucu hazır.' } });
  }

  return Object.freeze({ resolve: resolve, damageExpression: damageExpression, criticalDice: criticalDice });
});
