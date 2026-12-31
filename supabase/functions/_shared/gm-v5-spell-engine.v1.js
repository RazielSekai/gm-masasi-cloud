(function (root, factory) {
  if (typeof module === 'object' && module.exports) module.exports = factory();
  else root.GMSpellEngineV1 = factory();
})(typeof globalThis !== 'undefined' ? globalThis : this, function () {
  'use strict';

  var VERSION = '1.2.0';
  var STATUSES = Object.freeze(['needs_input', 'needs_target', 'needs_reaction', 'rejected', 'unsupported']);
  var MAX_TARGETS = 100;
  var ABILITIES = Object.freeze(['strength', 'dexterity', 'constitution', 'intelligence', 'wisdom', 'charisma']);

  function isObject(value) { return value !== null && typeof value === 'object' && !Array.isArray(value); }
  function own(obj, key) { return Object.prototype.hasOwnProperty.call(obj, key); }
  function cleanId(value) { return typeof value === 'string' ? value.trim() : ''; }
  function uniqueStrings(values) {
    return Array.isArray(values) ? Array.from(new Set(values.filter(function (x) { return typeof x === 'string' && x.trim(); }).map(function (x) { return x.trim(); }))) : [];
  }
  function result(status, code, message, extra) {
    return Object.assign({ schema_version: 1, status: status, code: code || null, message: message || null,
      mechanical_plan: null, required_inputs: [], narrative_handoff: null }, extra || {});
  }
  function unsupported(code, message) { return result('unsupported', code, message); }
  function rejected(code, message) { return result('rejected', code, message); }

  function validToken(value, maxLength) {
    return typeof value === 'string' && value.length > 0 && value.length <= maxLength && value.trim() === value;
  }

  function validSnapshotRevisions(value) {
    if (!isObject(value) || !Number.isSafeInteger(value.character) || value.character < 0 ||
        !Number.isSafeInteger(value.combat) || value.combat < 0) return false;
    return Object.keys(value).every(function (key) {
      return !!key && Number.isSafeInteger(value[key]) && value[key] >= 0;
    });
  }

  function validateOperationBinding(operation, actionRunId, spellId) {
    if (!isObject(operation)) return { ok: false, code: 'SPELL_OPERATION_REQUIRED',
      message: 'Büyü planı için oluşturulmuş yetkili Spell Operation gerekli.' };
    if (!validToken(operation.operation_id, 140) || operation.operation_id !== actionRunId) return { ok: false, code: 'OPERATION_ID_MISMATCH',
      message: 'action_run_id ile Spell Operation kimliği eşleşmiyor.' };
    if (!validToken(operation.request_digest, 180)) return { ok: false, code: 'REQUEST_DIGEST_REQUIRED',
      message: 'Spell Operation için kararlı request_digest gerekli.' };
    if (!validToken(operation.room_code, 128) || !validToken(operation.member_id, 180) ||
        !validToken(operation.caster_id, 180)) {
      return { ok: false, code: 'OPERATION_IDENTITY_INCOMPLETE',
        message: 'Spell Operation oda, üye ve büyücü kimliğini taşımalı.' };
    }
    if (!validToken(operation.spell_id, 120) || operation.spell_id !== spellId) return { ok: false, code: 'OPERATION_SPELL_MISMATCH',
      message: 'Spell Operation kimliği seçilen büyüyle eşleşmiyor.' };
    if (!validSnapshotRevisions(operation.snapshot_revisions)) return { ok: false, code: 'OPERATION_SNAPSHOT_REVISIONS_INVALID',
      message: 'Spell Operation güncel karakter ve savaş revizyonlarını taşımalı.' };
    return { ok: true };
  }

  function selectedSpellIds(spellcasting) {
    var sc = isObject(spellcasting) ? spellcasting : {};
    var direct = [].concat(sc.cantrips || [], sc.raceCantrip ? [sc.raceCantrip] : [], sc.known || [], sc.prepared || [],
      sc.bonusPrepared || [], sc.magicalSecrets || [], Object.values(isObject(sc.arcanum) ? sc.arcanum : {}));
    return uniqueStrings(direct);
  }

  function spellSourceVerified(spell) {
    var attestation = spell && spell.catalog_attestation;
    var fromPrivateCatalog = isObject(attestation) &&
      attestation.authority === 'gm_combat.spell_catalog_v1' &&
      attestation.status === 'verified' && attestation.ruleset === 'dnd5e-2014' &&
      attestation.spell_id === spell.id && attestation.adapter_version === '1.0.0';
    var fromCanonicalSources = Array.isArray(spell.sources) && spell.sources.some(function (source) {
      return isObject(source) && source.role === 'primary_rule' && source.verified === true &&
        /2014/.test(String(source.book || '') + ' ' + String(source.source_version || ''));
    });
    return fromPrivateCatalog || fromCanonicalSources;
  }

  function isBurningHandsObjectIgnitionEffect(effect) {
    if (!isObject(effect) || effect.effect_id !== 'burning_hands_ignite_flammable_objects' ||
        effect.kind !== 'object_ignition' || !isObject(effect.trigger) ||
        effect.trigger.event_type !== 'spell_cast' || effect.trigger.actor_role !== 'caster' ||
        effect.trigger.activation !== 'automatic' || !isObject(effect.target) ||
        effect.target.entity_type !== 'object' || effect.target.role !== 'affected_object' ||
        !isObject(effect.target.area) || effect.target.area.kind !== 'self' ||
        effect.target.area.shape !== 'cone' || !isObject(effect.target.area.area_size) ||
        effect.target.area.area_size.unit !== 'feet' || effect.target.area.area_size.length !== 15 ||
        !isObject(effect.details) || effect.details.excludes_worn_objects !== true ||
        effect.details.excludes_carried_objects !== true || effect.details.ignites_flammable_objects !== true) return false;
    return true;
  }

  function isBurningHandsBundle(spell) {
    if (!isObject(spell) || spell.id !== 'burning_hands' ||
        !Array.isArray(spell.effects) || spell.effects.length !== 2) return false;
    var damage = spell.effects.find(function (effect) {
      return isObject(effect) && effect.effect_id === 'burning_hands_cone_dexterity_save_fire_damage';
    });
    var ignition = spell.effects.find(isBurningHandsObjectIgnitionEffect);
    return !!(damage && ignition && damage.kind === 'damage' && isObject(damage.trigger) &&
      damage.trigger.event_type === 'spell_cast' && damage.trigger.actor_role === 'caster' &&
      isObject(damage.target) && damage.target.entity_type === 'creature' &&
      damage.target.role === 'all_eligible_creatures' && isObject(damage.target.area) &&
      damage.target.area.kind === 'self' && damage.target.area.shape === 'cone' &&
      isObject(damage.target.area.area_size) && damage.target.area.area_size.unit === 'feet' &&
      damage.target.area.area_size.length === 15 && isObject(damage.damage) &&
      damage.damage.type === 'fire' && damage.damage.dice === '3d6' &&
      isObject(damage.damage.per_slot_level) && damage.damage.per_slot_level.dice === '1d6' &&
      damage.damage.per_slot_level.type === 'fire' && isObject(damage.save) &&
      damage.save.ability === 'dexterity' && damage.save.damage_on_success === 'half' &&
      damage.save.damage_on_failure === 'full');
  }


  function isFireballObjectIgnitionEffect(effect) {
    if (!isObject(effect) || effect.effect_id !== 'fireball_ignite_unattended_flammable_objects' ||
        effect.kind !== 'object_ignition' || !isObject(effect.trigger) ||
        effect.trigger.event_type !== 'spell_cast' || effect.trigger.actor_role !== 'caster' ||
        effect.trigger.activation !== 'automatic' || !isObject(effect.target) ||
        effect.target.entity_type !== 'object' || effect.target.role !== 'affected_object' ||
        !isObject(effect.target.area) || effect.target.area.kind !== 'point' ||
        effect.target.area.shape !== 'sphere' || !isObject(effect.target.area.area_size) ||
        effect.target.area.area_size.unit !== 'feet' || effect.target.area.area_size.radius !== 20 ||
        !isObject(effect.details) || effect.details.excludes_worn_objects !== true ||
        effect.details.excludes_carried_objects !== true || effect.details.ignites_flammable_objects !== true) return false;
    return true;
  }

  function isFireballBundle(spell) {
    if (!isObject(spell) || spell.id !== 'fireball' || spell.level !== 3 ||
        !Array.isArray(spell.effects) || spell.effects.length !== 2) return false;
    var damage = spell.effects.find(function (effect) {
      return isObject(effect) && effect.effect_id === 'fireball_creature_save_damage';
    });
    var ignition = spell.effects.find(isFireballObjectIgnitionEffect);
    var damageArea = damage && isObject(damage.target) ? damage.target.area : null;
    var ignitionArea = ignition && isObject(ignition.target) ? ignition.target.area : null;
    var range = isObject(damage && damage.target) ? (damage.target.range || {}) : {};
    return !!(damage && ignition && damage.kind === 'damage' && isObject(damage.trigger) &&
      damage.trigger.event_type === 'spell_cast' && damage.trigger.actor_role === 'caster' &&
      damage.trigger.activation === 'automatic' && isObject(damage.target) &&
      damage.target.entity_type === 'creature' && damage.target.role === 'all_eligible_creatures' &&
      isObject(damageArea) && damageArea.kind === 'point' && damageArea.shape === 'sphere' &&
      isObject(damageArea.area_size) && damageArea.area_size.unit === 'feet' && damageArea.area_size.radius === 20 &&
      isObject(ignitionArea) && ignitionArea.kind === damageArea.kind && ignitionArea.shape === damageArea.shape &&
      isObject(ignitionArea.area_size) && ignitionArea.area_size.unit === damageArea.area_size.unit &&
      ignitionArea.area_size.radius === damageArea.area_size.radius &&
      isObject(damage.damage) && damage.damage.type === 'fire' && damage.damage.dice === '8d6' &&
      isObject(damage.damage.per_slot_level) && damage.damage.per_slot_level.dice === '1d6' &&
      damage.damage.per_slot_level.type === 'fire' && isObject(damage.save) &&
      damage.save.ability === 'dexterity' && damage.save.damage_on_success === 'half' &&
      damage.save.damage_on_failure === 'full' &&
      range.kind === 'point' && range.distance === 150 && range.unit === 'feet');
  }

  function isSupportedAreaObjectIgnitionBundle(spell) {
    return isBurningHandsBundle(spell) || isFireballBundle(spell);
  }

  function validateDefinition(spell) {
    if (!isObject(spell) || !cleanId(spell.id)) return { ok: false, code: 'SPELL_DEFINITION_INVALID', message: 'Büyü kaydı geçersiz.' };
    if (!Number.isInteger(spell.level) || spell.level < 0 || spell.level > 9) return { ok: false, code: 'SPELL_LEVEL_INVALID', message: 'Büyü seviyesi 0–9 arasında tam sayı olmalı.' };
    if (spell.status !== 'verified') return { ok: false, code: 'SPELL_NOT_VERIFIED', message: 'Kanonik 2014 kaydı doğrulanmadığı için otomatik çözümlenemiyor.' };
    if (!spellSourceVerified(spell)) return { ok: false, code: 'PRIMARY_SOURCE_UNVERIFIED', message: 'Doğrulanmış 2014 birincil kaynak provenansı bulunamadı.' };
    if (!Array.isArray(spell.effects) || !spell.effects.length) return { ok: false, code: 'EFFECTS_UNSUPPORTED', message: 'Kayıtta typed effect tarifi yok.' };
    var seen = new Set();
    var objectEffects = spell.effects.filter(function (effect) { return effect && effect.kind === 'object_ignition'; });
    if ((spell.id === 'burning_hands' && !isBurningHandsBundle(spell)) ||
        (spell.id === 'fireball' && !isFireballBundle(spell)) ||
        (objectEffects.length && !isSupportedAreaObjectIgnitionBundle(spell))) {
      return { ok: false, code: 'OBJECT_IGNITION_RECIPE_UNSUPPORTED',
        message: 'Nesne tutuşturma yalnız doğrulanmış 2014 Burning Hands koni veya Fireball küre tarifinde desteklenir.' };
    }
    for (var i = 0; i < spell.effects.length; i++) {
      var effect = spell.effects[i];
      if (!isObject(effect) || !cleanId(effect.effect_id) || !cleanId(effect.kind) || !isObject(effect.trigger) || !isObject(effect.target)) {
        return { ok: false, code: 'EFFECT_RECIPE_INVALID', message: 'Typed effect tarifi zorunlu alanları taşımıyor.' };
      }
      if (seen.has(effect.effect_id)) return { ok: false, code: 'EFFECT_ID_DUPLICATE', message: 'Effect kimliği büyü içinde tekil olmalı.' };
      seen.add(effect.effect_id);
    }
    return { ok: true };
  }

  function isSpellCastEffect(effect) {
    // Legacy records without trigger metadata are treated as immediate.
    return !isObject(effect && effect.trigger) || effect.trigger.event_type === 'spell_cast';
  }

  function targetBounds(spell) {
    if (isSupportedAreaObjectIgnitionBundle(spell)) return { minimum: 0, maximum: MAX_TARGETS, self: true, area: true };
    var min = 0, max = 0, self = false, area = false;
    spell.effects.forEach(function (effect) {
      if (!isSpellCastEffect(effect)) return;
      var target = effect.target || {};
      if (target.role === 'caster' || target.entity_type === 'self') self = true;
      if (target.area) area = true;
      var count = target.count;
      if (isObject(count) && Number.isInteger(count.minimum) && Number.isInteger(count.maximum)) {
        min = Math.max(min, count.minimum); max = Math.max(max, count.maximum);
      }
      if (target.role === 'selected_target' || target.role === 'original_target' || target.entity_type === 'creature' || target.entity_type === 'creatures_in_area') {
        min = Math.max(min, 1);
        max = Math.max(max, isObject(count) && Number.isInteger(count.maximum) ? count.maximum : (area ? MAX_TARGETS : 1));
      }
    });
    if (area && max === 0) max = MAX_TARGETS;
    return { minimum: min, maximum: max, self: self, area: area };
  }

  function attackInstanceCount(effect, caster, slotLevel) {
    if (effect.kind !== 'attack') return { ok: true, count: 0 };
    if (isObject(effect.attack) && effect.attack.type === 'none') return { ok: false, code: 'ATTACK_TYPE_INVALID' };
    var count = isObject(effect.attack) && Number.isInteger(effect.attack.attacks_per_cast) ? effect.attack.attacks_per_cast : 1;
    if (count < 1 || count > 100) return { ok: false, code: 'ATTACK_COUNT_INVALID' };
    var scales = (Array.isArray(effect.scaling) ? effect.scaling : []).filter(function (scale) {
      return isObject(scale) && ['beam_count', 'ray_count', 'attack_count'].indexOf(scale.property) >= 0;
    });
    if (!scales.length) return { ok: true, count: count };
    var dimensions = new Set(scales.map(function (scale) { return scale.by; }));
    if (dimensions.size !== 1 || ['character_level', 'spell_slot_level'].indexOf(scales[0].by) < 0) {
      return { ok: false, code: 'ATTACK_SCALING_UNSUPPORTED' };
    }
    var dimension = scales[0].by;
    var level = dimension === 'character_level' ? caster.total_character_level : slotLevel;
    if (!Number.isInteger(level) || level < 1 || level > 20) {
      return { needsInput: true, code: dimension === 'character_level' ? 'TOTAL_CHARACTER_LEVEL_REQUIRED' : 'SLOT_LEVEL_REQUIRED',
        kind: dimension === 'character_level' ? 'total_character_level' : 'slot_level' };
    }
    var seen = new Set();
    var applicable = scales.filter(function (scale) {
      if (!Number.isInteger(scale.at_level) || scale.at_level < 1 || scale.at_level > 20 ||
          !Number.isInteger(scale.value) || scale.value < 1 || scale.value > 100 || seen.has(scale.at_level)) return false;
      seen.add(scale.at_level);
      return scale.at_level <= level;
    }).sort(function (a, b) { return b.at_level - a.at_level; })[0];
    if (seen.size !== scales.length) return { ok: false, code: 'ATTACK_SCALING_INVALID' };
    if (applicable) count = applicable.value;
    return { ok: true, count: count };
  }

  function buildAttackInstances(spell, caster, slotLevel, targetIds, assignments) {
    if (assignments !== undefined && !isObject(assignments)) return { ok: false, code: 'ATTACK_TARGET_ASSIGNMENTS_INVALID' };
    var knownEffects = new Set();
    var instances = [];
    for (var i = 0; i < spell.effects.length; i++) {
      var effect = spell.effects[i];
      if (effect.kind !== 'attack' || !isSpellCastEffect(effect)) continue;
      knownEffects.add(effect.effect_id);
      var count = attackInstanceCount(effect, caster, slotLevel);
      if (count.needsInput) return { needsInput: true, code: count.code, kind: count.kind, effect_id: effect.effect_id };
      if (!count.ok) return { ok: false, code: count.code || 'ATTACK_SCALING_UNSUPPORTED' };
      var selected = assignments && Object.prototype.hasOwnProperty.call(assignments, effect.effect_id)
        ? assignments[effect.effect_id] : null;
      if (selected === null && targetIds.length === 1) {
        selected = Array.from({ length: count.count }, function () { return targetIds[0]; });
      }
      if (!Array.isArray(selected)) return { needsInput: true, code: 'ATTACK_TARGETS_REQUIRED',
        effect_id: effect.effect_id, count: count.count };
      if (selected.length !== count.count || selected.some(function (id) {
        return !validToken(id, 180) || targetIds.indexOf(id) < 0;
      })) return { ok: false, code: 'ATTACK_TARGET_ASSIGNMENT_MISMATCH', effect_id: effect.effect_id };
      selected.forEach(function (targetId, index) {
        instances.push(Object.freeze({
          attack_instance_id: effect.effect_id + ':attack:' + String(index + 1),
          effect_id: effect.effect_id,
          attack_instance_index: index + 1,
          target_id: targetId
        }));
      });
    }
    if (assignments && Object.keys(assignments).some(function (key) { return !knownEffects.has(key); })) {
      return { ok: false, code: 'ATTACK_TARGET_ASSIGNMENT_UNKNOWN_EFFECT' };
    }
    return { ok: true, instances: Object.freeze(instances) };
  }

  function diceTerms(expression) {
    var text = typeof expression === 'string' ? expression.replace(/\s+/g, '').toLowerCase() : '';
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
      return term.constant !== undefined ? Number.isSafeInteger(term.constant) && term.constant >= 0 && term.constant <= 10000 :
        Number.isSafeInteger(term.count) && term.count >= 1 && term.count <= 200 &&
        Number.isSafeInteger(term.sides) && term.sides >= 2 && term.sides <= 1000;
    })) return null;
    return terms;
  }

  function renderDice(terms) {
    return terms.map(function (term, index) {
      var body = term.constant !== undefined ? String(term.constant) : String(term.count) + 'd' + String(term.sides);
      return (index === 0 ? (term.sign < 0 ? '-' : '') : (term.sign < 0 ? '-' : '+')) + body;
    }).join('');
  }

  function damageExpression(effect, spell, slotLevel, casterLevel) {
    var damage = effect && effect.damage;
    if (!isObject(damage)) return { dice: null, needs_character_level: false };
    var base = typeof damage.dice === 'string' ? diceTerms(damage.dice) : [];
    if (typeof damage.dice === 'string' && !base) return { invalid: true };
    var scales = Array.isArray(damage.per_character_level) ? damage.per_character_level : [];
    if (scales.length) {
      if (!Number.isInteger(casterLevel) || casterLevel < 1 || casterLevel > 20) {
        return { dice: null, needs_character_level: true };
      }
      var selected = scales.filter(function (scale) {
        return isObject(scale) && Number.isInteger(scale.at_level) &&
          scale.at_level >= 1 && scale.at_level <= 20 && scale.at_level <= casterLevel;
      }).sort(function (a, b) { return b.at_level - a.at_level; })[0];
      if (selected) {
        base = diceTerms(selected.dice);
        if (!base) return { invalid: true };
      }
    }
    if (isObject(damage.per_slot_level) && slotLevel > spell.level) {
      var extra = diceTerms(damage.per_slot_level.dice);
      if (!extra) return { invalid: true };
      for (var i = 0; i < slotLevel - spell.level; i++) {
        base = base.concat(extra.map(function (term) { return Object.assign({}, term); }));
      }
    }
    return { dice: base.length ? renderDice(base) : null, needs_character_level: false };
  }

  function isSharedDamageEffect(effect) {
    if (!isObject(effect) || effect.kind !== 'damage' || !isObject(effect.target) ||
        !isObject(effect.trigger) || effect.trigger.event_type !== 'spell_cast' ||
        effect.target.entity_type !== 'creature') return false;
    if (effect.target.role === 'all_eligible_creatures') return isObject(effect.target.area);
    var count = effect.target.count;
    return effect.target.role === 'selected_target' && isObject(count) &&
      count.unit === 'creatures' && Number.isInteger(count.maximum) &&
      count.maximum >= 2 && count.maximum <= MAX_TARGETS;
  }

  function castInputRequirements(spell, attackInstances, targetIds, slotLevel, caster) {
    var required = [];
    var targets = Array.isArray(targetIds) ? targetIds : [];
    var casterLevel = isObject(caster) ? caster.total_character_level : null;
    spell.effects.forEach(function (effect) {
      if (!isSpellCastEffect(effect)) return;
      var damage = damageExpression(effect, spell, slotLevel, casterLevel);
      if (effect.kind === 'attack') {
        var instances = (attackInstances || []).filter(function (instance) {
          return instance.effect_id === effect.effect_id;
        });
        instances.forEach(function (instance) {
          required.push({ kind: 'authorized_attack_roll', effect_id: effect.effect_id,
            scope: 'attack_instance', attack_instance_id: instance.attack_instance_id,
            target_id: instance.target_id });
        });
        if (damage.needs_character_level) {
          required.push({ kind: 'total_character_level', effect_id: effect.effect_id });
        } else if (damage.invalid) {
          required.push({ kind: 'unsupported_damage_recipe', effect_id: effect.effect_id });
        } else if (damage.dice) {
          instances.forEach(function (instance) {
            required.push({ kind: 'authorized_damage_roll', effect_id: effect.effect_id,
              scope: 'attack_instance', attack_instance_id: instance.attack_instance_id,
              target_id: instance.target_id, dice: damage.dice });
          });
        }
      } else {
        if (damage.needs_character_level) {
          required.push({ kind: 'total_character_level', effect_id: effect.effect_id });
        } else if (damage.invalid) {
          required.push({ kind: 'unsupported_damage_recipe', effect_id: effect.effect_id });
        } else if (damage.dice && effect.kind === 'damage') {
          if (isSharedDamageEffect(effect)) {
            required.push({ kind: 'authorized_damage_roll', effect_id: effect.effect_id,
              scope: 'effect', target_id: null, dice: damage.dice });
          } else {
            targets.forEach(function (targetId) {
              required.push({ kind: 'authorized_damage_roll', effect_id: effect.effect_id,
                scope: 'target', target_id: targetId, dice: damage.dice });
            });
          }
        }
      }
      if (effect.save && ABILITIES.indexOf(effect.save.ability) >= 0) {
        targets.forEach(function (targetId) {
          required.push({ kind: 'authorized_saving_throw', effect_id: effect.effect_id,
            scope: 'target', target_id: targetId, ability: effect.save.ability });
        });
      }
      if (effect.kind === 'special' || effect.kind === 'utility' || effect.kind === 'summon' || effect.kind === 'teleport') {
        required.push({ kind: 'special_handler', effect_id: effect.effect_id });
      }
    });
    return required;
  }
  function selectResourcePool(resources, spell, slotLevel, requestedPoolId) {
    if (!isObject(resources) || !Array.isArray(resources.pools)) return { needsInput: true };
    var eligible = resources.pools.filter(function (pool) {
      if (!isObject(pool) || !cleanId(pool.pool_id) || !Number.isInteger(pool.available) || pool.available < 0) return false;
      if (['spell_slot', 'pact_magic', 'free_use'].indexOf(pool.kind) < 0) return false;
      if (!Number.isInteger(pool.slot_level) || pool.slot_level < spell.level || pool.slot_level > 9) return false;
      if (pool.kind !== 'free_use' && pool.slot_level !== slotLevel) return false;
      if (pool.kind === 'free_use' && (!cleanId(pool.source_id) || (Array.isArray(pool.spell_ids) && pool.spell_ids.indexOf(spell.id) < 0))) return false;
      return pool.available > 0;
    });
    if (requestedPoolId) {
      var selected = eligible.filter(function (pool) { return pool.pool_id === requestedPoolId; });
      return selected.length === 1 ? { pool: selected[0] } : { invalid: true };
    }
    if (eligible.length === 0) return { empty: true };
    if (eligible.length > 1) return { choose: eligible.map(function (pool) { return { pool_id: pool.pool_id, kind: pool.kind, slot_level: pool.slot_level, source_id: pool.source_id || null }; }) };
    return { pool: eligible[0] };
  }

  function prepareCast(input) {
    var request = isObject(input) ? input : {};
    var actionRunId = cleanId(request.action_run_id);
    if (!actionRunId || actionRunId.length > 140) return rejected('ACTION_RUN_ID_REQUIRED', 'Tekrar güvenliği için kararlı action_run_id gerekli.');
    var spell = request.spell;
    var definition = validateDefinition(spell);
    if (!definition.ok) return unsupported(definition.code, definition.message);
    var operation = request.operation;
    var operationCheck = validateOperationBinding(operation, actionRunId, spell && spell.id);
    if (!operationCheck.ok) return rejected(operationCheck.code, operationCheck.message);

    var caster = isObject(request.caster) ? request.caster : {};
    var spellcasting = isObject(caster.spellcasting) ? caster.spellcasting : null;
    if (!spellcasting) return result('needs_input', 'SPELLCASTING_CONTEXT_REQUIRED', 'Karakterin güncel büyü erişim ve kaynak bağlamı gerekli.', {
      required_inputs: [{ kind: 'spellcasting_snapshot' }]
    });
    if (selectedSpellIds(spellcasting).indexOf(spell.id) < 0) return rejected('SPELL_NOT_ACCESSIBLE', 'Bu büyü karakterin bilinen, hazırlanmış veya seçilmiş büyüleri arasında değil.');
    var arcanumIds = Object.values(isObject(spellcasting.arcanum) ? spellcasting.arcanum : {});
    var regularIds = uniqueStrings([].concat(spellcasting.cantrips || [], spellcasting.raceCantrip ? [spellcasting.raceCantrip] : [],
      spellcasting.known || [], spellcasting.prepared || [], spellcasting.bonusPrepared || [], spellcasting.magicalSecrets || []));
    if (arcanumIds.indexOf(spell.id) >= 0 && regularIds.indexOf(spell.id) < 0 && uniqueStrings(spellcasting.usedArcanum).indexOf(spell.id) >= 0) {
      return rejected('ARCANUM_ALREADY_USED', 'Bu Mistik Arkanum kullanımı dinlenmede yenilenene kadar harcanmış.');
    }

    var ritualCast = request.ritual === true;
    if (ritualCast && spell.ritual !== true) return rejected('RITUAL_NOT_ALLOWED', 'Bu büyü ritüel olarak kullanılamaz.');
    if (ritualCast && request.slot_level !== undefined && request.slot_level !== spell.level) return rejected('RITUAL_CANNOT_UPCAST', 'Ritüel kullanım büyüyü daha yüksek seviyeden atmaz.');
    var slotLevel = spell.level === 0 ? 0 : (ritualCast ? spell.level : request.slot_level);
    if (spell.level > 0 && slotLevel === undefined) return result('needs_input', 'SLOT_LEVEL_REQUIRED', 'Büyü yuvası seviyesi seçilmeli.', {
      required_inputs: [{ kind: 'slot_level', minimum: spell.level, maximum: 9 }]
    });
    if (!Number.isInteger(slotLevel) || slotLevel < spell.level || slotLevel > 9) return rejected('SLOT_LEVEL_INVALID', 'Seçilen yuva seviyesi büyü seviyesinden küçük veya 9’dan büyük olamaz.');
    var selectedPool = null;
    if (spell.level > 0 && !ritualCast) {
      var resourceSelection = selectResourcePool(request.resources, spell, slotLevel, cleanId(request.resource_pool_id));
      if (resourceSelection.needsInput) {
        return result('needs_input', 'RESOURCE_CONTEXT_REQUIRED', 'Güncel yuva toplamı ve harcama durumu gerekli.', {
          required_inputs: [{ kind: 'spell_resource_pools' }]
        });
      }
      if (resourceSelection.invalid) return rejected('RESOURCE_POOL_INVALID', 'Seçilen kaynak havuzu bu büyü için kullanılamıyor.');
      if (resourceSelection.empty) return rejected('NO_SLOT_AVAILABLE', 'Uygun ve kullanılabilir büyü kaynağı yok.');
      if (resourceSelection.choose) return result('needs_input', 'RESOURCE_POOL_REQUIRED', 'Birden fazla uygun yuva/kaynak var; kullanılacak havuzu seç.', {
        required_inputs: [{ kind: 'resource_pool_id', options: resourceSelection.choose }]
      });
      selectedPool = resourceSelection.pool;
    }

    var bounds = targetBounds(spell);
    var targetIds = uniqueStrings(request.target_ids);
    if (bounds.minimum > 0 && targetIds.length < bounds.minimum) return result('needs_target', 'TARGET_REQUIRED', 'Büyü için geçerli hedef seçimi gerekli.', {
      required_inputs: [{ kind: 'target_ids', minimum: bounds.minimum, maximum: bounds.maximum }]
    });
    if (targetIds.length > MAX_TARGETS || (bounds.maximum > 0 && targetIds.length > bounds.maximum)) return rejected('TARGET_COUNT_INVALID', 'Hedef sayısı büyünün typed target sınırını aşıyor.');
    if (bounds.minimum > 0 && request.target_validation !== 'valid') return result('needs_input', 'TARGET_VALIDATION_REQUIRED', 'Menzil, görüş ve hedef uygunluğu savaş bağlamında doğrulanmalı.', {
      required_inputs: [{ kind: 'authoritative_target_validation', target_ids: targetIds }]
    });

    var attackPlan = buildAttackInstances(spell, caster, slotLevel, targetIds, request.attack_target_ids);
    if (attackPlan.needsInput) return result('needs_target', attackPlan.code,
      'Her saldırı örneği için geçerli hedef ataması veya yetkili karakter seviyesi gerekli.', {
        required_inputs: [{ kind: attackPlan.kind || 'attack_target_ids', effect_id: attackPlan.effect_id,
          attack_count: attackPlan.count || null }]
      });
    if (!attackPlan.ok) return rejected(attackPlan.code, 'Saldırı örneklerinin hedef ataması veya ölçeklemesi geçersiz.');
    var timing = spell.casting_time || {};
    var reaction = timing.kind === 'reaction';
    var actionKey = timing.kind === 'bonus_action' ? 'bonus' : (reaction ? 'reaction' : (timing.kind === 'action' ? 'action' : null));
    if (!actionKey) return unsupported('CASTING_TIME_UNSUPPORTED', 'Büyünün eylem zamanı bu resolver sürümünde desteklenmiyor.');
    if (!isObject(request.action_economy)) return result('needs_input', 'ACTION_ECONOMY_CONTEXT_REQUIRED', 'Güncel eylem ekonomisi bağlamı gerekli.', {
      required_inputs: [{ kind: 'action_economy_snapshot', action: actionKey }]
    });
    if (request.action_economy[actionKey] !== true) return rejected('ACTION_UNAVAILABLE', 'Gerekli eylem veya tepki hakkı kullanılamıyor.');
    if (reaction && !isObject(request.reaction_trigger)) return result('needs_reaction', 'REACTION_TRIGGER_REQUIRED', 'Tepki büyüsü yalnız geçerli tetikleyici penceresinde kullanılabilir.', {
      required_inputs: [{ kind: 'reaction_window' }]
    });
    if (reaction && request.reaction_window_valid !== true) return rejected('REACTION_WINDOW_INVALID', 'Tepki penceresi güncel ve karaktere ait değil.');

    var requirements = castInputRequirements(spell, attackPlan.instances, targetIds, slotLevel, caster);
    var material = isObject(spell.material) && spell.material.required === true;
    if (material && request.component_check !== 'valid') requirements.push({ kind: 'component_validation', component: 'material' });
    if (spell.components && spell.components.somatic && request.component_check !== 'valid') requirements.push({ kind: 'component_validation', component: 'somatic' });
    if (spell.components && spell.components.verbal && request.component_check !== 'valid') requirements.push({ kind: 'component_validation', component: 'verbal' });

    var operationBinding = Object.freeze({
      operation_id: operation.operation_id,
      request_digest: operation.request_digest,
      room_code: operation.room_code,
      member_id: operation.member_id,
      caster_id: operation.caster_id,
      spell_id: operation.spell_id,
      snapshot_revisions: Object.freeze(Object.assign({}, operation.snapshot_revisions))
    });
    var plan = Object.freeze({ cast_id: actionRunId, spell_id: spell.id, operation_binding: operationBinding, slot_level: slotLevel,
      ritual: ritualCast, target_ids: targetIds, attack_instances: attackPlan.instances,
      concentration: spell.concentration === true,
      replaces_concentration: spell.concentration === true ? cleanId(spellcasting.concentration) || null : null,
      effects: spell.effects.map(function (effect) { return { effect_id: effect.effect_id, kind: effect.kind, trigger: effect.trigger, target: effect.target }; }),
      resource_reservation: selectedPool ? { kind: selectedPool.kind, pool_id: selectedPool.pool_id, level: selectedPool.slot_level,
        source_id: selectedPool.source_id || null, owner: selectedPool.kind === 'free_use' ? 'class_feature_resource' : 'character.spellcasting' } : null,
      source_ids: (spell.sources || []).filter(function (s) { return s && s.verified === true; }).map(function (s) { return s.source_id; }) });

    if (reaction) return result('needs_reaction', 'REACTION_PENDING', 'Tepki penceresi ve oyuncu kararı sunucu tarafından çözülmeli.', {
      mechanical_plan: plan, required_inputs: requirements, narrative_handoff: { text: 'Büyü tepkisi oyuncu kararını bekliyor.' }
    });
    return result('needs_input', requirements.length ? 'ROLLS_OR_COMPONENTS_REQUIRED' : 'BATTLE_ADAPTER_REQUIRED',
      'Büyü planlandı; zar, bileşen ve savaş uygulaması yetkili adapter’lardan tamamlanmalı.', {
        mechanical_plan: plan, required_inputs: requirements.length ? requirements : [{ kind: 'battle_event_commit' }],
        narrative_handoff: { text: 'Büyü çözümlemesi yetkili mekanik işlemi bekliyor.' }
      });
  }

  return Object.freeze({ VERSION: VERSION, STATUSES: STATUSES, validateDefinition: validateDefinition,
    targetBounds: targetBounds, damageExpression: damageExpression, prepareCast: prepareCast });
});