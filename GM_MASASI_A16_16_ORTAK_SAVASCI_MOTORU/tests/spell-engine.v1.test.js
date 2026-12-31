'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const SpellEngine = require('../src/spell-engine.v1.js');

function record(overrides = {}) {
  return {
    id: 'sample_spell', name_tr: 'Deneme Büyüsü', level: 1, status: 'verified',
    sources: [{ source_id: 'phb-2014', role: 'primary_rule', book: "Player's Handbook (2014)", verified: true }],
    casting_time: { kind: 'action' },
    components: { verbal: true, somatic: false, material: false },
    material: { required: false }, concentration: false, ritual: false,
    effects: [{ effect_id: 'sample_damage', kind: 'damage', trigger: { event_type: 'spell_cast' },
      target: { entity_type: 'creature', role: 'selected_target', count: { minimum: 1, maximum: 1 } },
      damage: { dice: '1d8', type: 'cold' } }],
    ...overrides,
  };
}
function input(spell, overrides = {}) {
  return {
    operation: { operation_id: 'cast-001', request_digest: 'sha256:request-001', room_code: 'ROOM',
      member_id: 'member-1', caster_id: 'character-1', spell_id: spell.id,
      snapshot_revisions: { character: 3, combat: 8 } },
    spell, action_run_id: 'cast-001', slot_level: spell.level,
    caster: { spellcasting: { known: [spell.id], cantrips: [], prepared: [] } },
    resources: { pools: [
      { pool_id: 'normal-1', kind: 'spell_slot', slot_level: 1, available: 2 },
      { pool_id: 'normal-2', kind: 'spell_slot', slot_level: 2, available: 1 },
    ] },
    action_economy: { action: true, bonus: true, reaction: true },
    target_ids: ['npc:target-1'], target_validation: 'valid', component_check: 'valid',
    ...overrides,
  };
}

test('prepared plan is bound to the operation digest, caster identity, and source revisions', () => {
  const spell = record();
  const operation = input(spell).operation;
  const result = SpellEngine.prepareCast(input(spell));
  assert.equal(result.mechanical_plan.operation_binding.operation_id, operation.operation_id);
  assert.equal(result.mechanical_plan.operation_binding.request_digest, operation.request_digest);
  assert.deepEqual(result.mechanical_plan.operation_binding.snapshot_revisions, operation.snapshot_revisions);
});

test('operation identity, digest, spell, and character/combat revisions are required before planning', () => {
  const spell = record();
  assert.equal(SpellEngine.prepareCast(input(spell, { operation: null })).code, 'SPELL_OPERATION_REQUIRED');
  assert.equal(SpellEngine.prepareCast(input(spell, { operation: { ...input(spell).operation, request_digest: '' } })).code, 'REQUEST_DIGEST_REQUIRED');
  assert.equal(SpellEngine.prepareCast(input(spell, { operation: { ...input(spell).operation, operation_id: 'different' } })).code, 'OPERATION_ID_MISMATCH');
  assert.equal(SpellEngine.prepareCast(input(spell, { operation: { ...input(spell).operation, spell_id: 'other' } })).code, 'OPERATION_SPELL_MISMATCH');
  assert.equal(SpellEngine.prepareCast(input(spell, { operation: { ...input(spell).operation,
    snapshot_revisions: { character: 3 } } })).code, 'OPERATION_SNAPSHOT_REVISIONS_INVALID');
});

test('Eldritch Blast creates an independent attack instance for each beam at total character levels 1, 5, 11 and 17', () => {
  const spell = record({
    id: 'eldritch_blast', level: 0,
    effects: [{
      effect_id: 'beam_attack_and_damage', kind: 'attack',
      trigger: { event_type: 'spell_cast' },
      target: { entity_type: 'creature', role: 'selected_target', count: { minimum: 1, maximum: 4, unit: 'creatures' } },
      attack: { type: 'ranged_spell_attack', range: 120, range_unit: 'feet', uses_spell_attack_modifier: true,
        ability_override: null, attacks_per_cast: null },
      damage: { dice: '1d10', type: 'force', per_slot_level: null, per_character_level: [], on_hit: true },
      scaling: [
        { by: 'character_level', at_level: 5, property: 'beam_count', value: 2 },
        { by: 'character_level', at_level: 11, property: 'beam_count', value: 3 },
        { by: 'character_level', at_level: 17, property: 'beam_count', value: 4 },
      ],
    }],
  });
  for (const [level, count] of [[1, 1], [5, 2], [11, 3], [17, 4]]) {
    const targets = Array.from({ length: count }, () => 'npc:target-1');
    const result = SpellEngine.prepareCast(input(spell, {
      caster: { total_character_level: level, spellcasting: { known: ['eldritch_blast'] } },
      resources: null, slot_level: 0, target_ids: ['npc:target-1'],
      attack_target_ids: { beam_attack_and_damage: targets },
    }));
    assert.equal(result.mechanical_plan.attack_instances.length, count);
    assert.deepEqual(result.mechanical_plan.attack_instances.map((x) => x.attack_instance_index),
      Array.from({ length: count }, (_, i) => i + 1));
    assert.ok(result.mechanical_plan.attack_instances.every((x) => x.target_id === 'npc:target-1'));
  }
});

test('attack-only recipes request an attack roll without a damage roll', () => {
  const spell = record({
    id: 'grasping_strike', level: 0,
    effects: [{
      effect_id: 'grasp',
      kind: 'attack',
      trigger: { event_type: 'spell_cast' },
      target: { entity_type: 'creature', role: 'selected_target', count: { minimum: 1, maximum: 1 } },
      attack: { type: 'melee_spell_attack', attacks_per_cast: 1 },
    }],
  });
  const result = SpellEngine.prepareCast(input(spell, { resources: null, slot_level: 0 }));
  assert.equal(result.status, 'needs_input');
  const attackNeeds = result.required_inputs.filter((item) => item.kind === 'authorized_attack_roll');
  const damageNeeds = result.required_inputs.filter((item) => item.kind === 'authorized_damage_roll');
  assert.equal(attackNeeds.length, 1);
  assert.equal(attackNeeds[0].effect_id, 'grasp');
  assert.equal(damageNeeds.length, 0);
});

test('same-cast attack outcome children are deferred from initial targets and roll requests', () => {
  const spell = record({
    id: 'guiding_bolt',
    level: 1,
    effects: [
      {
        effect_id: 'guiding_bolt_attack',
        kind: 'attack',
        trigger: { event_type: 'spell_cast' },
        target: { entity_type: 'creature', role: 'selected_target',
          count: { minimum: 1, maximum: 1, unit: 'creatures' }, area: null },
        attack: { type: 'ranged_spell_attack', attacks_per_cast: 1 },
      },
      {
        effect_id: 'guiding_bolt_damage',
        kind: 'damage',
        trigger: { event_type: 'attack_resolved', actor_role: 'attacker', activation: 'automatic',
          conditions: { attack_outcome: 'hit', saving_throw_outcome: null, movement: null, area: null,
            resource: null, check_kind: null, use_count: null },
          armed_by_effect_id: 'guiding_bolt_attack', expires_on: null, consume_on_trigger: true },
        target: { entity_type: 'creature', role: 'all_eligible_creatures',
          count: null, area: { kind: 'point', distance: null, unit: null, shape: 'sphere',
            area_size: { radius: 5, unit: 'feet' }, special_text: null } },
        damage: { dice: '4d6', type: 'radiant', per_slot_level: null, per_character_level: [], on_hit: null },
      },
      {
        effect_id: 'guiding_bolt_chain',
        kind: 'attack',
        trigger: { event_type: 'attack_resolved', actor_role: 'attacker', activation: 'automatic',
          conditions: { attack_outcome: 'hit', saving_throw_outcome: null, movement: null, area: null,
            resource: null, check_kind: null, use_count: null },
          armed_by_effect_id: 'guiding_bolt_attack', expires_on: null, consume_on_trigger: false },
        target: { entity_type: 'creature', role: 'selected_target',
          count: { minimum: 1, maximum: 100, unit: 'creatures' }, area: null },
        attack: { type: 'ranged_spell_attack', attacks_per_cast: 1 },
      },
    ],
  });
  const result = SpellEngine.prepareCast(input(spell, {
    target_ids: ['npc:target-1'],
    target_validation: 'valid',
    component_check: 'valid',
  }));
  assert.equal(result.status, 'needs_input');
  assert.deepEqual(SpellEngine.targetBounds(spell), { minimum: 1, maximum: 1, self: false, area: false });
  assert.deepEqual(result.mechanical_plan.attack_instances.map((x) => x.effect_id), ['guiding_bolt_attack']);
  const attackNeeds = result.required_inputs.filter((item) => item.kind === 'authorized_attack_roll');
  const damageNeeds = result.required_inputs.filter((item) => item.kind === 'authorized_damage_roll');
  assert.equal(attackNeeds.length, 1);
  assert.equal(attackNeeds[0].effect_id, 'guiding_bolt_attack');
  assert.equal(damageNeeds.length, 0);
});

test('multiple attack instances may be assigned to the same or different unique targets', () => {
  const spell = record({
    id: 'eldritch_blast', level: 0,
    effects: [{
      effect_id: 'beam_attack_and_damage', kind: 'attack', trigger: { event_type: 'spell_cast' },
      target: { entity_type: 'creature', role: 'selected_target', count: { minimum: 1, maximum: 4, unit: 'creatures' } },
      attack: { type: 'ranged_spell_attack', range: 120, range_unit: 'feet', uses_spell_attack_modifier: true,
        ability_override: null, attacks_per_cast: null },
      damage: { dice: '1d10', type: 'force', per_slot_level: null, per_character_level: [], on_hit: true },
      scaling: [{ by: 'character_level', at_level: 5, property: 'beam_count', value: 2 }],
    }],
  });
  const result = SpellEngine.prepareCast(input(spell, {
    caster: { total_character_level: 5, spellcasting: { known: ['eldritch_blast'] } },
    resources: null, slot_level: 0, target_ids: ['npc:a', 'npc:b'],
    attack_target_ids: { beam_attack_and_damage: ['npc:a', 'npc:b'] },
  }));
  assert.deepEqual(result.mechanical_plan.attack_instances.map((x) => x.target_id), ['npc:a', 'npc:b']);
});

test('multi-attack planning fails closed when total level or exact target assignment is absent', () => {
  const spell = record({
    id: 'eldritch_blast', level: 0,
    effects: [{
      effect_id: 'beam_attack_and_damage', kind: 'attack', trigger: { event_type: 'spell_cast' },
      target: { entity_type: 'creature', role: 'selected_target', count: { minimum: 1, maximum: 4, unit: 'creatures' } },
      attack: { type: 'ranged_spell_attack', range: 120, range_unit: 'feet', uses_spell_attack_modifier: true,
        ability_override: null, attacks_per_cast: null },
      damage: { dice: '1d10', type: 'force', per_slot_level: null, per_character_level: [], on_hit: true },
      scaling: [{ by: 'character_level', at_level: 5, property: 'beam_count', value: 2 }],
    }],
  });
  const missingLevel = SpellEngine.prepareCast(input(spell, {
    caster: { spellcasting: { known: ['eldritch_blast'] } }, resources: null, slot_level: 0,
  }));
  assert.equal(missingLevel.code, 'TOTAL_CHARACTER_LEVEL_REQUIRED');
  const missingTargets = SpellEngine.prepareCast(input(spell, {
    caster: { total_character_level: 5, spellcasting: { known: ['eldritch_blast'] } },
    resources: null, slot_level: 0, target_ids: ['npc:a', 'npc:b'],
  }));
  assert.equal(missingTargets.code, 'ATTACK_TARGETS_REQUIRED');
});

test('preparation returns an immutable event/roll request and does not consume character state', () => {
  const spell = record({ level: 0, id: 'ray_of_frost' });
  const spellcasting = { cantrips: ['ray_of_frost'], usedSlots: {} };
  const result = SpellEngine.prepareCast(input(spell, { caster: { spellcasting }, resources: null }));
  assert.equal(result.status, 'needs_input');
  assert.equal(result.mechanical_plan.spell_id, 'ray_of_frost');
  assert.deepEqual(result.mechanical_plan.resource_reservation, null);
  assert.ok(result.required_inputs.some((x) => x.kind === 'authorized_damage_roll'));
  assert.deepEqual(spellcasting, { cantrips: ['ray_of_frost'], usedSlots: {} });
});
test('missing target is requested before a spell plan is emitted', () => {
  const result = SpellEngine.prepareCast(input(record(), { target_ids: [] }));
  assert.equal(result.status, 'needs_target');
  assert.equal(result.code, 'TARGET_REQUIRED');
  assert.equal(result.mechanical_plan, null);
});
test('a spellbook entry alone does not grant permission to cast an unprepared spell', () => {
  const spell = record({ id: 'sleep' });
  const result = SpellEngine.prepareCast(input(spell, { caster: { spellcasting: { spellbook: ['sleep'] } } }));
  assert.equal(result.status, 'rejected');
  assert.equal(result.code, 'SPELL_NOT_ACCESSIBLE');
});
test('unverified records fail closed even when they contain effect-shaped data', () => {
  const spell = record({ id: 'hex', status: 'needs_review' });
  const result = SpellEngine.prepareCast(input(spell));
  assert.equal(result.status, 'unsupported');
  assert.equal(result.code, 'SPELL_NOT_VERIFIED');
});
test('reaction spells require a live trigger window and return a reaction handoff', () => {
  const spell = record({ id: 'shield', casting_time: { kind: 'reaction', trigger: 'when_hit_by_attack' },
    level: 1, effects: [{ effect_id: 'shield_ac', kind: 'armor_class', trigger: { event_type: 'spell_cast' },
      target: { entity_type: 'self', role: 'caster' }, bonus: { applies_to: 'armor_class', amount: 5 } }] });
  const missing = SpellEngine.prepareCast(input(spell, { target_ids: [], reaction_trigger: null }));
  assert.equal(missing.status, 'needs_reaction');
  assert.equal(missing.code, 'REACTION_TRIGGER_REQUIRED');
  const active = SpellEngine.prepareCast(input(spell, { target_ids: [], reaction_trigger: { window_id: 'rw-1' }, reaction_window_valid: true }));
  assert.equal(active.status, 'needs_reaction');
  assert.equal(active.code, 'REACTION_PENDING');
  assert.equal(active.mechanical_plan.resource_reservation.level, 1);
});
test('upcast reservation uses the requested legal slot without mutating it', () => {
  const spell = record({ level: 1, id: 'shield' });
  const result = SpellEngine.prepareCast(input(spell, { slot_level: 2 }));
  assert.equal(result.status, 'needs_input');
  assert.deepEqual(result.mechanical_plan.resource_reservation, { kind: 'spell_slot', pool_id: 'normal-2', level: 2, source_id: null, owner: 'character.spellcasting' });
  const low = SpellEngine.prepareCast(input(spell, { slot_level: 0 }));
  assert.equal(low.status, 'rejected');
  assert.equal(low.code, 'SLOT_LEVEL_INVALID');
});
test('resource availability and idempotency are required before making a plan', () => {
  const spell = record();
  const noSlot = SpellEngine.prepareCast(input(spell, { slot_level: 1, resources: { pools: [{ pool_id: 'normal-1', kind: 'spell_slot', slot_level: 1, available: 0 }] } }));
  assert.equal(noSlot.code, 'NO_SLOT_AVAILABLE');
  const noId = SpellEngine.prepareCast(input(spell, { action_run_id: '' }));
  assert.equal(noId.code, 'ACTION_RUN_ID_REQUIRED');
});
test('multiple slot pools require a player selection and Pact Magic remains a separate pool', () => {
  const spell = record({ id: 'shield' });
  const resources = { pools: [
    { pool_id: 'normal-1', kind: 'spell_slot', slot_level: 1, available: 2 },
    { pool_id: 'pact-1', kind: 'pact_magic', slot_level: 1, available: 1 },
  ] };
  const needsPool = SpellEngine.prepareCast(input(spell, { resources }));
  assert.equal(needsPool.code, 'RESOURCE_POOL_REQUIRED');
  const pact = SpellEngine.prepareCast(input(spell, { resources, resource_pool_id: 'pact-1' }));
  assert.equal(pact.mechanical_plan.resource_reservation.kind, 'pact_magic');
  assert.equal(pact.mechanical_plan.resource_reservation.pool_id, 'pact-1');
});
test('free-use pool carries its explicit source and ritual casts do not reserve a slot or upcast', () => {
  const ritualSpell = record({ id: 'ritual_test', ritual: true });
  const free = SpellEngine.prepareCast(input(ritualSpell, { resource_pool_id: 'feature-1', resources: { pools: [
    { pool_id: 'feature-1', kind: 'free_use', slot_level: 1, available: 1, source_id: 'feature.magic_initiate', spell_ids: ['ritual_test'] },
  ] } }));
  assert.equal(free.mechanical_plan.resource_reservation.kind, 'free_use');
  assert.equal(free.mechanical_plan.resource_reservation.source_id, 'feature.magic_initiate');
  const ritual = SpellEngine.prepareCast(input(ritualSpell, { ritual: true, slot_level: 1 }));
  assert.equal(ritual.mechanical_plan.resource_reservation, null);
  assert.equal(SpellEngine.prepareCast(input(ritualSpell, { ritual: true, slot_level: 2 })).code, 'RITUAL_CANNOT_UPCAST');
});
test('action economy is checked from supplied combat context and never decremented here', () => {
  const spell = record();
  const actionEconomy = { action: true, bonus: true, reaction: true };
  const unavailable = SpellEngine.prepareCast(input(spell, { action_economy: { ...actionEconomy, action: false } }));
  assert.equal(unavailable.code, 'ACTION_UNAVAILABLE');
  assert.deepEqual(actionEconomy, { action: true, bonus: true, reaction: true });
});
test('Burning Hands supports a server-authoritative cone with zero or more creature targets', () => {
  const damage = {
    effect_id: 'burning_hands_cone_dexterity_save_fire_damage', kind: 'damage',
    trigger: { event_type: 'spell_cast', actor_role: 'caster', activation: 'automatic' },
    target: { entity_type: 'creature', role: 'all_eligible_creatures', count: null,
      area: { kind: 'self', shape: 'cone', area_size: { length: 15, unit: 'feet' } } },
    damage: { dice: '3d6', type: 'fire', per_slot_level: { dice: '1d6', type: 'fire' }, per_character_level: [] },
    save: { ability: 'dexterity', damage_on_success: 'half', damage_on_failure: 'full' },
  };
  const ignition = {
    effect_id: 'burning_hands_ignite_flammable_objects', kind: 'object_ignition',
    trigger: { event_type: 'spell_cast', actor_role: 'caster', activation: 'automatic' },
    target: { entity_type: 'object', role: 'affected_object',
      area: { kind: 'self', shape: 'cone', area_size: { length: 15, unit: 'feet' } } },
    details: { excludes_worn_objects: true, excludes_carried_objects: true, ignites_flammable_objects: true },
  };
  const spell = record({ id: 'burning_hands', effects: [damage, ignition] });
  assert.deepEqual(SpellEngine.targetBounds(spell), { minimum: 0, maximum: 100, self: true, area: true });
  const prepared = SpellEngine.prepareCast(input(spell, { target_ids: [], target_validation: 'valid' }));
  assert.equal(prepared.status, 'needs_input');
  assert.deepEqual(prepared.mechanical_plan.target_ids, []);
  const invalid = record({ id: 'burning_hands', effects: [damage, { ...ignition,
    details: { ...ignition.details, excludes_carried_objects: false } }] });
  assert.equal(SpellEngine.prepareCast(input(invalid, { target_ids: [], target_validation: 'valid' })).code,
    'OBJECT_IGNITION_RECIPE_UNSUPPORTED');
});


test('Fireball supports only its verified 20-foot point sphere with empty or multi-creature target sets', () => {
  const area = { kind: 'point', shape: 'sphere', area_size: { radius: 20, unit: 'feet' } };
  const damage = {
    effect_id: 'fireball_creature_save_damage', kind: 'damage',
    trigger: { event_type: 'spell_cast', actor_role: 'caster', activation: 'automatic' },
    target: { entity_type: 'creature', role: 'all_eligible_creatures', count: null,
      range: { kind: 'point', distance: 150, unit: 'feet' }, area },
    damage: { dice: '8d6', type: 'fire', per_slot_level: { dice: '1d6', type: 'fire' }, per_character_level: [] },
    save: { ability: 'dexterity', damage_on_success: 'half', damage_on_failure: 'full' },
  };
  const ignition = {
    effect_id: 'fireball_ignite_unattended_flammable_objects', kind: 'object_ignition',
    trigger: { event_type: 'spell_cast', actor_role: 'caster', activation: 'automatic' },
    target: { entity_type: 'object', role: 'affected_object', area },
    details: { excludes_worn_objects: true, excludes_carried_objects: true, ignites_flammable_objects: true },
  };
  const spell = record({ id: 'fireball', level: 3, effects: [damage, ignition] });
  assert.equal(SpellEngine.validateDefinition(spell).ok, true);
  assert.deepEqual(SpellEngine.targetBounds(spell), { minimum: 0, maximum: 100, self: true, area: true });
  const prepared = SpellEngine.prepareCast(input(spell, {
    slot_level: 3, target_ids: [], target_validation: 'valid',
    resources: { pools: [{ pool_id: 'fireball-slot-3', kind: 'spell_slot', slot_level: 3, available: 1 }] },
  }));
  assert.deepEqual(prepared.mechanical_plan.target_ids, []);
  const invalidArea = { ...ignition, target: { ...ignition.target, area: { ...area, area_size: { radius: 15, unit: 'feet' } } } };
  assert.equal(SpellEngine.validateDefinition(record({ id: 'fireball', level: 3, range: { kind: 'point', distance: 150, unit: 'feet' }, effects: [damage, invalidArea] })).code,
    'OBJECT_IGNITION_RECIPE_UNSUPPORTED');
  const carriedAllowed = { ...ignition, details: { ...ignition.details, excludes_carried_objects: false } };
  assert.equal(SpellEngine.validateDefinition(record({ id: 'fireball', level: 3, range: { kind: 'point', distance: 150, unit: 'feet' }, effects: [damage, carriedAllowed] })).code,
    'OBJECT_IGNITION_RECIPE_UNSUPPORTED');
  assert.equal(SpellEngine.validateDefinition(record({ id: 'other_spell', level: 3, effects: [damage, ignition] })).code,
    'OBJECT_IGNITION_RECIPE_UNSUPPORTED');
});

test('source provenance is mandatory for automation', () => {
  const spell = record({ sources: [{ source_id: 'translation', role: 'translation_reference', book: 'Kanguen 2014', verified: true }] });
  const result = SpellEngine.prepareCast(input(spell));
  assert.equal(result.status, 'unsupported');
  assert.equal(result.code, 'PRIMARY_SOURCE_UNVERIFIED');
});