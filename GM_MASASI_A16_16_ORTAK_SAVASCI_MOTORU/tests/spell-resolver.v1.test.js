'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const Resolver = require('../src/spell-resolver.v1.js');
const CombatantEngine = require('../src/combatant-engine.v1.js');
const BattleAdapter = require('../src/spell-battle-adapter.v1.js');
const { ORC, clone } = require('./helpers/fixtures.js');

const operation = {
  state: 'resolving',
  operation_id: 'cast-1',
  request_digest: 'sha256:request-1',
  room_code: 'ROOM',
  member_id: 'member-1',
  caster_id: 'player-1',
  spell_id: 'sample',
  snapshot_revisions: { character: 3, combat: 8 },
};
const revisions = { character: 3, combat: 8 };

function binding() {
  return {
    operation_id: operation.operation_id,
    request_digest: operation.request_digest,
    room_code: operation.room_code,
    member_id: operation.member_id,
    caster_id: operation.caster_id,
    spell_id: operation.spell_id,
    snapshot_revisions: { ...revisions },
  };
}

function base(effect, overrides = {}) {
  const spell = { id: 'sample', name_tr: 'Örnek', level: 1, status: 'verified', concentration: false,
    sources: [{ role: 'primary_rule', verified: true, book: "Player's Handbook (2014)" }], effects: [effect] };
  const attackInstances = effect.kind === 'attack'
    ? [{ attack_instance_id: effect.effect_id + ':attack:1', effect_id: effect.effect_id,
        attack_instance_index: 1, target_id: 'npc-1' }] : [];
  const plan = { cast_id: 'cast-1', spell_id: 'sample', operation_binding: binding(), slot_level: 1,
    concentration: false, effects: [{ effect_id: effect.effect_id, kind: effect.kind }], target_ids: ['npc-1'],
    attack_instances: attackInstances };
  return {
    operation,
    spell,
    plan,
    operation_context_receipt: { ...binding(), current_snapshot_revisions: { ...revisions }, caster_level: 5, spell_save_dc: 15 },
    verifyOperationContext: () => true,
    target_validation_receipt: { ...binding(), target_ids: ['npc-1'], attack_instances: attackInstances },
    verifyTargetValidation: () => true,
    caster_level: 5,
    save_dc: 15,
    target_snapshots: { 'npc-1': { actorId: 'npc-1', armorClass: 13 } },
    verifyReceipt: () => true,
    ...overrides,
  };
}

function receipt(effectId, targetId, kind, extra = {}) {
  const baseFields = {
    receipt_id: effectId + '-' + kind + '-' + (extra.attack_instance_id || targetId),
    operation_id: operation.operation_id,
    request_digest: operation.request_digest,
    room_code: operation.room_code,
    member_id: operation.member_id,
    caster_id: operation.caster_id,
    spell_id: operation.spell_id,
    snapshot_revisions: { ...revisions },
    effect_id: effectId,
    target_id: targetId,
    kind,
  };
  if (kind === 'damage') Object.assign(baseFields, { dice_expression: '1d8', total: 6, critical: false });
  if (kind === 'attack') Object.assign(baseFields, { total: 23, natural: 17 });
  if (extra.attack_instance_id) baseFields.attack_instance_id = extra.attack_instance_id;
  if (kind === 'saving_throw') Object.assign(baseFields, { total: 12, ability: 'dexterity' });
  return { ...baseFields, ...extra };
}

test('damage effect resolves only from an operation-bound authorized receipt and emits a typed event draft', () => {
  const effect = { effect_id: 'cold', kind: 'damage', damage: { dice: '1d8', type: 'cold' } };
  const result = Resolver.resolve(base(effect, { roll_receipts: [receipt('cold', 'npc-1', 'damage')] }));
  assert.equal(result.status, 'resolved');
  assert.equal(result.event_drafts[0].eventType, 'damage');
  assert.deepEqual(result.event_drafts[0].payload, { amount: 6, damageType: 'cold', magical: true, sourceKind: 'spell' });
  assert.equal(result.mechanical_result.request_digest, operation.request_digest);
});

test('attack roll hit and critical outcome are checked against current AC; critical doubles dice, not modifiers', () => {
  const effect = { effect_id: 'ray', kind: 'attack', damage: { dice: '1d8+3', type: 'cold' } };
  const attack = receipt('ray', 'npc-1', 'attack', {
    scope: 'attack_instance', attack_instance_id: 'ray:attack:1', total: 23, natural: 20,
  });
  const damage = receipt('ray', 'npc-1', 'damage', {
    scope: 'attack_instance', attack_instance_id: 'ray:attack:1', dice_expression: '2d8+3', total: 13, critical: true,
  });
  const result = Resolver.resolve(base(effect, { roll_receipts: [attack, damage] }));
  assert.equal(result.status, 'resolved');
  assert.equal(result.mechanical_result.targets[0].critical, true);
  assert.equal(Resolver.criticalDice('1d8+3'), '2d8+3');
});

test('Eldritch Blast resolves each beam as an independent attack and damage receipt, including repeated targets', () => {
  const effect = {
    effect_id: 'beam_attack_and_damage',
    kind: 'attack',
    trigger: { event_type: 'spell_cast', actor_role: 'caster', activation: 'automatic' },
    target: { entity_type: 'creature', role: 'selected_target',
      count: { minimum: 1, maximum: 4, unit: 'creatures' },
      range: { kind: 'point', distance: 120, unit: 'feet', shape: null, area_size: null, special_text: null },
      area: null, display_text: 'Her ışın için ayrı hedef seçilebilir.' },
    attack: { type: 'ranged_spell_attack', range: 120, range_unit: 'feet', uses_spell_attack_modifier: true,
      ability_override: null, attacks_per_cast: null },
    damage: { dice: '1d10', type: 'force', per_slot_level: null, per_character_level: [], on_hit: true },
    scaling: [
      { by: 'character_level', at_level: 5, property: 'beam_count', value: 2 },
      { by: 'character_level', at_level: 11, property: 'beam_count', value: 3 },
      { by: 'character_level', at_level: 17, property: 'beam_count', value: 4 },
    ],
  };
  const initial = base(effect);
  const plan = { ...initial.plan, attack_instances: [
    { attack_instance_id: 'beam_attack_and_damage:attack:1', effect_id: effect.effect_id, attack_instance_index: 1, target_id: 'npc-1' },
    { attack_instance_id: 'beam_attack_and_damage:attack:2', effect_id: effect.effect_id, attack_instance_index: 2, target_id: 'npc-1' },
    { attack_instance_id: 'beam_attack_and_damage:attack:3', effect_id: effect.effect_id, attack_instance_index: 3, target_id: 'npc-2' },
  ], target_ids: ['npc-1', 'npc-2'] };
  const attacks = [
    receipt(effect.effect_id, 'npc-1', 'attack', { scope: 'attack_instance',
      attack_instance_id: 'beam_attack_and_damage:attack:1', total: 19, natural: 12 }),
    receipt(effect.effect_id, 'npc-1', 'attack', { scope: 'attack_instance',
      attack_instance_id: 'beam_attack_and_damage:attack:2', total: 4, natural: 2 }),
    receipt(effect.effect_id, 'npc-2', 'attack', { scope: 'attack_instance',
      attack_instance_id: 'beam_attack_and_damage:attack:3', total: 25, natural: 20 }),
  ];
  const damages = [
    receipt(effect.effect_id, 'npc-1', 'damage', { scope: 'attack_instance',
      attack_instance_id: 'beam_attack_and_damage:attack:1', dice_expression: '1d10', total: 7, critical: false }),
    receipt(effect.effect_id, 'npc-2', 'damage', { scope: 'attack_instance',
      attack_instance_id: 'beam_attack_and_damage:attack:3', dice_expression: '2d10', total: 12, critical: true }),
  ];
  const snapshots = {
    'npc-1': { actorId: 'npc-1', armorClass: 13 },
    'npc-2': { actorId: 'npc-2', armorClass: 15 },
  };
  const result = Resolver.resolve(base(effect, {
    total_character_level: 11,
    caster_level: 5,
    operation_context_receipt: { ...binding(), current_snapshot_revisions: { ...revisions },
      caster_level: 5, total_character_level: 11 },
    plan,
    target_validation_receipt: { ...binding(), target_ids: plan.target_ids, attack_instances: plan.attack_instances },
    target_snapshots: snapshots,
    roll_receipts: [...attacks, ...damages],
  }));
  assert.equal(result.status, 'resolved');
  assert.deepEqual(result.event_drafts.map((x) => [x.targetActorId, x.payload.amount]), [['npc-1', 7], ['npc-2', 12]]);
  assert.deepEqual(result.mechanical_result.targets.map((x) => x.attack_instance_id), [
    'beam_attack_and_damage:attack:1', 'beam_attack_and_damage:attack:2', 'beam_attack_and_damage:attack:3',
  ]);
  assert.deepEqual(result.mechanical_result.targets.map((x) => x.outcome), ['hit', 'miss', 'hit']);
  assert.equal(result.mechanical_result.targets[2].critical, true);
});

test('attack-only hit resolves independently and emits no damage event or damage receipt requirement', () => {
  const effect = {
    effect_id: 'grasp',
    kind: 'attack',
    trigger: { event_type: 'spell_cast', actor_role: 'caster', activation: 'automatic' },
    target: { entity_type: 'creature', role: 'selected_target',
      count: { minimum: 1, maximum: 1, unit: 'creatures' }, range: null, area: null },
    attack: { type: 'melee_spell_attack', attacks_per_cast: 1 },
  };
  const attack = receipt('grasp', 'npc-1', 'attack', {
    scope: 'attack_instance', attack_instance_id: 'grasp:attack:1',
    total: 23, natural: 20,
  });
  const result = Resolver.resolve(base(effect, { roll_receipts: [attack] }));
  assert.equal(result.status, 'resolved');
  assert.deepEqual(result.event_drafts, []);
  assert.deepEqual(result.mechanical_result.attacks, [{
    effect_id: 'grasp',
    target_id: 'npc-1',
    attack_instance_id: 'grasp:attack:1',
    outcome: 'hit',
    total: 23,
    natural: 20,
    target_ac: 13,
    critical: true,
  }]);
  assert.equal(result.mechanical_result.targets[0].outcome, 'hit');
  assert.equal(result.mechanical_result.targets[0].damage_applied, false);
  assert.equal(result.mechanical_result.targets[0].damage, null);
  assert.deepEqual(result.mechanical_result.roll_receipt_ids, [attack.receipt_id]);
});

test('attack-resolved direct damage waits for a source-bound receipt and then emits damage', () => {
  const attackEffect = {
    effect_id: 'guiding_bolt_attack',
    kind: 'attack',
    trigger: { event_type: 'spell_cast' },
    target: { entity_type: 'creature', role: 'selected_target',
      count: { minimum: 1, maximum: 1, unit: 'creatures' }, area: null },
    attack: { type: 'ranged_spell_attack', attacks_per_cast: 1 },
  };
  const followupDamage = {
    effect_id: 'guiding_bolt_damage',
    kind: 'damage',
    trigger: { event_type: 'attack_resolved', actor_role: 'attacker', activation: 'automatic',
      conditions: { attack_outcome: 'hit', saving_throw_outcome: null, movement: null, area: null,
        resource: null, check_kind: null, use_count: null },
      armed_by_effect_id: 'guiding_bolt_attack', expires_on: null, consume_on_trigger: true },
    target: { entity_type: 'creature', role: 'original_target', count: null, range: null, area: null },
    damage: { dice: '4d6', type: 'radiant', per_slot_level: { dice: '1d6', type: 'radiant' },
      per_character_level: [], on_hit: null },
  };
  const initial = base(attackEffect);
  const spell = { ...initial.spell, effects: [attackEffect, followupDamage] };
  const plan = { ...initial.plan, effects: spell.effects.map((effect) => ({ effect_id: effect.effect_id, kind: effect.kind,
    trigger: effect.trigger, target: effect.target })) };
  const attack = receipt('guiding_bolt_attack', 'npc-1', 'attack', {
    scope: 'attack_instance', attack_instance_id: 'guiding_bolt_attack:attack:1',
    total: 23, natural: 20,
  });
  const context = {
    spell,
    plan,
    target_validation_receipt: { ...binding(), target_ids: plan.target_ids, attack_instances: plan.attack_instances },
  };

  const awaiting = Resolver.resolve(base(attackEffect, { ...context, roll_receipts: [attack] }));
  assert.equal(awaiting.status, 'needs_input');
  assert.deepEqual(awaiting.required_inputs, [{
    kind: 'authorized_roll_receipt',
    scope: 'attack_instance',
    effect_id: 'guiding_bolt_damage',
    target_id: 'npc-1',
    attack_instance_id: 'guiding_bolt_attack:attack:1',
    roll_kind: 'damage',
    dice_expression: '8d6',
  }]);

  const damage = receipt('guiding_bolt_damage', 'npc-1', 'damage', {
    scope: 'attack_instance',
    attack_instance_id: 'guiding_bolt_attack:attack:1',
    dice_expression: '8d6',
    total: 31,
    critical: true,
  });
  const result = Resolver.resolve(base(attackEffect, { ...context, roll_receipts: [attack, damage] }));
  assert.equal(result.status, 'resolved');
  assert.deepEqual(result.event_drafts.map((draft) => ({
    effectId: draft.effectId, targetActorId: draft.targetActorId,
    eventType: draft.eventType, payload: draft.payload,
  })), [{
    effectId: 'guiding_bolt_damage',
    targetActorId: 'npc-1',
    eventType: 'damage',
    payload: { amount: 31, damageType: 'radiant', magical: true, sourceKind: 'spell' },
  }]);
  const followupResult = result.mechanical_result.targets.find((item) => item.effect_id === 'guiding_bolt_damage');
  assert.equal(followupResult.outcome, 'triggered');
  assert.equal(followupResult.damage_applied, true);
  assert.equal(followupResult.critical, true);
  assert.equal(result.mechanical_result.matched_triggers[0].execution_status, 'event_draft_created');
  assert.equal(result.mechanical_result.matched_triggers[0].damage_receipt_id, damage.receipt_id);
  assert.deepEqual(result.mechanical_result.roll_receipt_ids, [attack.receipt_id, damage.receipt_id]);

  const miss = receipt('guiding_bolt_attack', 'npc-1', 'attack', {
    scope: 'attack_instance', attack_instance_id: 'guiding_bolt_attack:attack:1',
    total: 1, natural: 1,
  });
  const missOnly = Resolver.resolve(base(attackEffect, { ...context, roll_receipts: [miss] }));
  assert.equal(missOnly.status, 'resolved');
  assert.deepEqual(missOnly.mechanical_result.matched_triggers, []);
  assert.deepEqual(missOnly.event_drafts, []);
  const unusedDamage = Resolver.resolve(base(attackEffect, { ...context, roll_receipts: [miss, damage] }));
  assert.equal(unusedDamage.code, 'ROLL_RECEIPT_UNEXPECTED');
});

test('resolver follow-up damage draft is accepted by the A16.16 battle adapter dry run', async () => {
  const targetId = 'npc:orc-raider-01';
  const attackEffect = {
    effect_id: 'inflict_wounds_attack',
    kind: 'attack',
    trigger: { event_type: 'spell_cast' },
    target: { entity_type: 'creature', role: 'selected_target',
      count: { minimum: 1, maximum: 1, unit: 'creatures' }, area: null },
    attack: { type: 'melee_spell_attack', attacks_per_cast: 1 },
  };
  const followupDamage = {
    effect_id: 'inflict_wounds_damage',
    kind: 'damage',
    trigger: { event_type: 'attack_resolved', actor_role: 'attacker', activation: 'automatic',
      conditions: { attack_outcome: 'hit', saving_throw_outcome: null, movement: null, area: null,
        resource: null, check_kind: null, use_count: null },
      armed_by_effect_id: 'inflict_wounds_attack', expires_on: null, consume_on_trigger: true },
    target: { entity_type: 'creature', role: 'original_target', count: null, range: null, area: null },
    damage: { dice: '3d10', type: 'necrotic', per_slot_level: { dice: '1d10', type: 'necrotic' },
      per_character_level: [], on_hit: null },
  };
  const initial = base(attackEffect);
  const spell = { ...initial.spell, effects: [attackEffect, followupDamage] };
  const instance = { attack_instance_id: 'inflict_wounds_attack:attack:1', effect_id: 'inflict_wounds_attack',
    attack_instance_index: 1, target_id: targetId };
  const plan = { ...initial.plan, target_ids: [targetId], attack_instances: [instance],
    effects: spell.effects.map((effect) => ({ effect_id: effect.effect_id, kind: effect.kind,
      trigger: effect.trigger, target: effect.target })) };
  const attack = receipt('inflict_wounds_attack', targetId, 'attack', {
    scope: 'attack_instance', attack_instance_id: instance.attack_instance_id,
    total: 20, natural: 16,
  });
  const damage = receipt('inflict_wounds_damage', targetId, 'damage', {
    scope: 'attack_instance', attack_instance_id: instance.attack_instance_id,
    dice_expression: '3d10', total: 12, critical: false,
  });
  const resolved = Resolver.resolve(base(attackEffect, {
    spell,
    plan,
    target_validation_receipt: { ...binding(), target_ids: [targetId], attack_instances: [instance] },
    target_snapshots: { [targetId]: { actorId: targetId, armorClass: 13 } },
    roll_receipts: [attack, damage],
  }));
  assert.equal(resolved.status, 'resolved');
  assert.equal(resolved.event_drafts.length, 1);
  assert.equal(resolved.event_drafts[0].effectId, 'inflict_wounds_damage');
  assert.equal(resolved.event_drafts[0].targetActorId, targetId);
  assert.deepEqual(resolved.event_drafts[0].payload, {
    amount: 12, damageType: 'necrotic', magical: true, sourceKind: 'spell',
  });

  const originalHp = ORC.statBlock.hitPoints.current;
  const adapter = BattleAdapter.createAdapter({
    engine: CombatantEngine,
    combatants: { listCombatants: async () => ({ roomCode: operation.room_code, combatants: [clone(ORC)] }) },
  });
  const prepared = await adapter.prepare({
    operation,
    context: { roomCode: operation.room_code, gameTimeSeconds: 420, turnId: 'round-2-turn-a', round: 2, combat: null },
    events: resolved.event_drafts,
  });
  assert.equal(prepared.status, 'prepared');
  assert.equal(prepared.events.length, 1);
  assert.equal(prepared.events[0].eventType, 'damage');
  assert.equal(prepared.results[0].status, 'applied');
  assert.equal(prepared.projected_combatants[0].actorId, targetId);
  assert.equal(prepared.projected_combatants[0].statBlock.hitPoints.current, originalHp - 12);
  assert.equal(ORC.statBlock.hitPoints.current, originalHp);
});

test('attack-resolved child triggers match each attack instance outcome independently', () => {
  const attackEffect = {
    effect_id: 'beam_attack',
    kind: 'attack',
    trigger: { event_type: 'spell_cast' },
    target: { entity_type: 'creature', role: 'selected_target',
      count: { minimum: 1, maximum: 1, unit: 'creatures' }, area: null },
    attack: { type: 'ranged_spell_attack', attacks_per_cast: 2 },
  };
  function child(effectId, outcome) {
    return {
      effect_id: effectId,
      kind: 'special',
      trigger: { event_type: 'attack_resolved', actor_role: 'attacker', activation: 'automatic',
        conditions: { attack_outcome: outcome, saving_throw_outcome: null, movement: null, area: null,
          resource: null, check_kind: null, use_count: null },
        armed_by_effect_id: 'beam_attack', expires_on: null, consume_on_trigger: false },
      target: { entity_type: 'creature', role: 'original_target', count: null, range: null, area: null },
      details: { marker: effectId },
    };
  }
  const hitChild = child('on_hit_followup', 'hit');
  const missChild = child('on_miss_followup', 'miss');
  const initial = base(attackEffect);
  const spell = { ...initial.spell, effects: [attackEffect, hitChild, missChild] };
  const plan = { ...initial.plan, effects: spell.effects.map((effect) => ({ effect_id: effect.effect_id, kind: effect.kind,
    trigger: effect.trigger, target: effect.target })), attack_instances: [
      { attack_instance_id: 'beam_attack:attack:1', effect_id: 'beam_attack', attack_instance_index: 1, target_id: 'npc-1' },
      { attack_instance_id: 'beam_attack:attack:2', effect_id: 'beam_attack', attack_instance_index: 2, target_id: 'npc-1' },
    ] };
  const attacks = [
    receipt('beam_attack', 'npc-1', 'attack', { scope: 'attack_instance',
      attack_instance_id: 'beam_attack:attack:1', total: 19, natural: 12 }),
    receipt('beam_attack', 'npc-1', 'attack', { scope: 'attack_instance',
      attack_instance_id: 'beam_attack:attack:2', total: 1, natural: 1 }),
  ];
  const result = Resolver.resolve(base(attackEffect, {
    spell,
    plan,
    target_validation_receipt: { ...binding(), target_ids: plan.target_ids, attack_instances: plan.attack_instances },
    roll_receipts: attacks,
  }));
  assert.equal(result.status, 'resolved');
  assert.deepEqual(result.mechanical_result.matched_triggers.map((item) => [
    item.effect_id, item.attack_outcome, item.source_attack_instance_id,
  ]), [
    ['on_hit_followup', 'hit', 'beam_attack:attack:1'],
    ['on_miss_followup', 'miss', 'beam_attack:attack:2'],
  ]);
  assert.deepEqual(result.event_drafts, []);
});

test('unsupported delayed trigger events remain fail-closed', () => {
  const attackEffect = {
    effect_id: 'primary_attack',
    kind: 'attack',
    trigger: { event_type: 'spell_cast' },
    target: { entity_type: 'creature', role: 'selected_target',
      count: { minimum: 1, maximum: 1, unit: 'creatures' }, area: null },
    attack: { type: 'melee_spell_attack', attacks_per_cast: 1 },
  };
  const delayed = {
    effect_id: 'on_turn_start',
    kind: 'condition',
    trigger: { event_type: 'turn_started', actor_role: 'target', activation: 'automatic',
      conditions: { attack_outcome: null, saving_throw_outcome: null, movement: null, area: null,
        resource: null, check_kind: null, use_count: null },
      armed_by_effect_id: 'primary_attack', expires_on: null, consume_on_trigger: false },
    target: { entity_type: 'creature', role: 'original_target', count: null, range: null, area: null },
    duration: { kind: 'timed', amount: 1, unit: 'round', ends_when: [], special_text: null },
    details: { condition: 'prone' },
  };
  const initial = base(attackEffect);
  const spell = { ...initial.spell, effects: [attackEffect, delayed] };
  const plan = { ...initial.plan, effects: spell.effects.map((effect) => ({ effect_id: effect.effect_id, kind: effect.kind,
    trigger: effect.trigger, target: effect.target })) };
  const result = Resolver.resolve(base(attackEffect, { spell, plan }));
  assert.equal(result.status, 'unsupported');
  assert.equal(result.code, 'TRIGGER_RECIPE_UNSUPPORTED');
});

test('attack instance receipt cannot be reassigned to another beam or target', () => {
  const effect = { effect_id: 'beam', kind: 'attack', attack: { attacks_per_cast: 2 },
    damage: { dice: '1d10', type: 'force' } };
  const initial = base(effect);
  const plan = { ...initial.plan, target_ids: ['npc-1', 'npc-2'], attack_instances: [
    { attack_instance_id: 'beam:attack:1', effect_id: 'beam', attack_instance_index: 1, target_id: 'npc-1' },
    { attack_instance_id: 'beam:attack:2', effect_id: 'beam', attack_instance_index: 2, target_id: 'npc-2' },
  ] };
  const bad = receipt('beam', 'npc-2', 'attack', {
    scope: 'attack_instance', attack_instance_id: 'beam:attack:1', total: 20, natural: 15,
  });
  const result = Resolver.resolve(base(effect, {
    plan,
    target_validation_receipt: { ...binding(), target_ids: plan.target_ids, attack_instances: plan.attack_instances },
    target_snapshots: { 'npc-1': { actorId: 'npc-1', armorClass: 12 }, 'npc-2': { actorId: 'npc-2', armorClass: 12 } },
    roll_receipts: [bad],
  }));
  assert.equal(result.code, 'ROLL_RECEIPT_ATTACK_INSTANCE_INVALID');
});

test('the operation authority receipt must bind total character level used for beam scaling', () => {
  const effect = { effect_id: 'beam', kind: 'attack', attack: { attacks_per_cast: null },
    scaling: [{ by: 'character_level', at_level: 5, property: 'beam_count', value: 2 }],
    damage: { dice: '1d10', type: 'force' } };
  const initial = base(effect);
  const plan = { ...initial.plan, attack_instances: [
    { attack_instance_id: 'beam:attack:1', effect_id: 'beam', attack_instance_index: 1, target_id: 'npc-1' },
    { attack_instance_id: 'beam:attack:2', effect_id: 'beam', attack_instance_index: 2, target_id: 'npc-1' },
  ] };
  const result = Resolver.resolve(base(effect, {
    total_character_level: 5,
    operation_context_receipt: { ...binding(), current_snapshot_revisions: { ...revisions },
      caster_level: 5, total_character_level: 4 },
    plan,
    target_validation_receipt: { ...binding(), target_ids: ['npc-1'], attack_instances: plan.attack_instances },
  }));
  assert.equal(result.code, 'OPERATION_CONTEXT_REQUIRED');
});

test('misses do not request or apply a damage roll', () => {
  const effect = { effect_id: 'ray', kind: 'attack', damage: { dice: '1d8', type: 'cold' } };
  const attack = receipt('ray', 'npc-1', 'attack', {
    scope: 'attack_instance', attack_instance_id: 'ray:attack:1', total: 5, natural: 2,
  });
  const result = Resolver.resolve(base(effect, { roll_receipts: [attack] }));
  assert.equal(result.status, 'resolved');
  assert.deepEqual(result.event_drafts, []);
  assert.equal(result.mechanical_result.targets[0].outcome, 'miss');
});

test('Fireball area damage uses one effect-scoped damage roll and separate saves for each creature', () => {
  const effect = {
    effect_id: 'fireball',
    kind: 'damage',
    trigger: { event_type: 'spell_cast', actor_role: 'caster', activation: 'automatic' },
    target: {
      entity_type: 'creature',
      role: 'all_eligible_creatures',
      count: null,
      range: null,
      area: {
        kind: 'point',
        distance: null,
        unit: null,
        shape: 'sphere',
        area_size: { radius: 20, unit: 'feet' },
        special_text: null,
      },
      display_text: 'Seçilen noktadan yayılan küredeki tüm uygun yaratıklar.',
    },
    damage: { dice: '8d6', type: 'fire' },
    save: { ability: 'dexterity', success: 'half', failure: 'full' },
  };
  const sharedDamage = receipt('fireball', null, 'damage', {
    scope: 'effect', dice_expression: '8d6', total: 25, critical: false,
  });
  const input = base(effect, {
    save_dc: 15,
    operation_context_receipt: { ...binding(), current_snapshot_revisions: { ...revisions }, caster_level: 5, spell_save_dc: 15 },
    plan: { ...base(effect).plan, slot_level: 3, target_ids: ['npc-1', 'npc-2'] },
    target_validation_receipt: { ...binding(), target_ids: ['npc-1', 'npc-2'] },
    target_snapshots: {
      'npc-1': { actorId: 'npc-1', armorClass: 13 },
      'npc-2': { actorId: 'npc-2', armorClass: 12 },
    },
    roll_receipts: [
      sharedDamage,
      receipt('fireball', 'npc-1', 'saving_throw', { total: 17, ability: 'dexterity' }),
      receipt('fireball', 'npc-2', 'saving_throw', { total: 10, ability: 'dexterity' }),
    ],
  });
  const result = Resolver.resolve(input);
  assert.equal(result.status, 'resolved');
  assert.deepEqual(result.event_drafts.map((x) => x.payload.amount), [12, 25]);
  assert.deepEqual(result.mechanical_result.targets.map((x) => x.damage_roll_scope), ['effect', 'effect']);
  assert.deepEqual(result.mechanical_result.targets.map((x) => x.damage_receipt_id), [sharedDamage.receipt_id, sharedDamage.receipt_id]);
  assert.equal(result.mechanical_result.roll_receipt_ids.filter((id) => id === sharedDamage.receipt_id).length, 1);
});

test('Acid Splash style simultaneous selected targets share one damage roll', () => {
  const effect = {
    effect_id: 'acid_splash',
    kind: 'damage',
    trigger: { event_type: 'spell_cast', actor_role: 'caster', activation: 'automatic' },
    target: {
      entity_type: 'creature',
      role: 'selected_target',
      count: { minimum: 1, maximum: 2, unit: 'creatures' },
      range: { kind: 'point', distance: 60, unit: 'feet', shape: null, area_size: null, special_text: null },
      area: null,
      display_text: 'Birbirine en fazla 5 fit uzaklıkta iki yaratık.',
    },
    damage: { dice: '1d6', type: 'acid' },
    save: { ability: 'dexterity', success: 'none', failure: 'full' },
  };
  const sharedDamage = receipt('acid_splash', null, 'damage', {
    scope: 'effect', dice_expression: '1d6', total: 5, critical: false,
  });
  const result = Resolver.resolve(base(effect, {
    plan: { ...base(effect).plan, target_ids: ['npc-1', 'npc-2'] },
    target_validation_receipt: { ...binding(), target_ids: ['npc-1', 'npc-2'] },
    target_snapshots: {
      'npc-1': { actorId: 'npc-1', armorClass: 13 },
      'npc-2': { actorId: 'npc-2', armorClass: 12 },
    },
    roll_receipts: [
      sharedDamage,
      receipt('acid_splash', 'npc-1', 'saving_throw', { total: 18, ability: 'dexterity' }),
      receipt('acid_splash', 'npc-2', 'saving_throw', { total: 8, ability: 'dexterity' }),
    ],
  }));
  assert.equal(result.status, 'resolved');
  assert.deepEqual(result.event_drafts.map((x) => x.payload.amount), [0, 5]);
  assert.ok(result.mechanical_result.targets.every((x) => x.damage_roll_scope === 'effect'));
  assert.ok(result.mechanical_result.targets.every((x) => x.damage_receipt_id === sharedDamage.receipt_id));
});

test('area-entered delayed damage remains fail-closed instead of using a shared cast-time roll', () => {
  const effect = {
    effect_id: 'later_damage',
    kind: 'damage',
    trigger: { event_type: 'area_entered', actor_role: 'target', activation: 'automatic' },
    target: {
      entity_type: 'creature',
      role: 'selected_target',
      count: { minimum: 1, maximum: 2, unit: 'creatures' },
      range: null,
      area: null,
      display_text: 'Ayrı ayrı tetiklenen yaratıklar.',
    },
    damage: { dice: '1d6', type: 'acid' },
  };
  const result = Resolver.resolve(base(effect, {
    plan: { ...base(effect).plan, target_ids: ['npc-1', 'npc-2'] },
    target_validation_receipt: { ...binding(), target_ids: ['npc-1', 'npc-2'] },
    target_snapshots: {
      'npc-1': { actorId: 'npc-1', armorClass: 13 },
      'npc-2': { actorId: 'npc-2', armorClass: 12 },
    },
    roll_receipts: [
      receipt('later_damage', null, 'damage', { scope: 'effect', dice_expression: '1d6', total: 5 }),
    ],
  }));
  assert.equal(result.code, 'TRIGGER_RECIPE_UNSUPPORTED');
});

test('missing Fireball damage requests one shared roll while saves remain target-scoped', () => {
  const effect = {
    effect_id: 'fireball',
    kind: 'damage',
    trigger: { event_type: 'spell_cast', actor_role: 'caster', activation: 'automatic' },
    target: {
      entity_type: 'creature',
      role: 'all_eligible_creatures',
      count: null,
      range: null,
      area: { kind: 'point', distance: null, unit: null, shape: 'sphere',
        area_size: { radius: 20, unit: 'feet' }, special_text: null },
      display_text: 'Alandaki tüm uygun yaratıklar.',
    },
    damage: { dice: '8d6', type: 'fire' },
    save: { ability: 'dexterity', success: 'half', failure: 'full' },
  };
  const result = Resolver.resolve(base(effect, {
    plan: { ...base(effect).plan, slot_level: 3, target_ids: ['npc-1', 'npc-2'] },
    target_validation_receipt: { ...binding(), target_ids: ['npc-1', 'npc-2'] },
    target_snapshots: {
      'npc-1': { actorId: 'npc-1', armorClass: 13 },
      'npc-2': { actorId: 'npc-2', armorClass: 12 },
    },
  }));
  assert.equal(result.status, 'needs_input');
  const damageNeeds = result.required_inputs.filter((item) => item.roll_kind === 'damage');
  const saveNeeds = result.required_inputs.filter((item) => item.roll_kind === 'saving_throw');
  assert.equal(damageNeeds.length, 1);
  assert.equal(damageNeeds[0].scope, 'effect');
  assert.equal(damageNeeds[0].target_id, null);
  assert.equal(saveNeeds.length, 2);
  assert.ok(saveNeeds.every((item) => item.scope === 'target' && item.target_id));
});

test('area-wide damage rejects per-target damage receipts', () => {
  const effect = {
    effect_id: 'fireball',
    kind: 'damage',
    trigger: { event_type: 'spell_cast', actor_role: 'caster', activation: 'automatic' },
    target: {
      entity_type: 'creature',
      role: 'all_eligible_creatures',
      count: null,
      range: null,
      area: { kind: 'point', distance: null, unit: null, shape: 'sphere',
        area_size: { radius: 20, unit: 'feet' }, special_text: null },
      display_text: 'Alandaki tüm uygun yaratıklar.',
    },
    damage: { dice: '8d6', type: 'fire' },
  };
  const result = Resolver.resolve(base(effect, {
    plan: { ...base(effect).plan, slot_level: 3, target_ids: ['npc-1', 'npc-2'] },
    target_validation_receipt: { ...binding(), target_ids: ['npc-1', 'npc-2'] },
    target_snapshots: {
      'npc-1': { actorId: 'npc-1', armorClass: 13 },
      'npc-2': { actorId: 'npc-2', armorClass: 12 },
    },
    roll_receipts: [
      receipt('fireball', 'npc-1', 'damage', { dice_expression: '8d6', total: 25 }),
      receipt('fireball', 'npc-2', 'damage', { dice_expression: '8d6', total: 25 }),
    ],
  }));
  assert.equal(result.code, 'ROLL_RECEIPT_SCOPE_INVALID');
});

test('effect-scoped damage receipts are rejected for non-area spell effects', () => {
  const effect = { effect_id: 'cold', kind: 'damage', damage: { dice: '1d8', type: 'cold' } };
  const result = Resolver.resolve(base(effect, {
    roll_receipts: [receipt('cold', null, 'damage', { scope: 'effect' })],
  }));
  assert.equal(result.code, 'ROLL_RECEIPT_SCOPE_INVALID');
});

test('duplicate shared area damage receipts are rejected', () => {
  const effect = {
    effect_id: 'fireball',
    kind: 'damage',
    trigger: { event_type: 'spell_cast', actor_role: 'caster', activation: 'automatic' },
    target: {
      entity_type: 'creature',
      role: 'all_eligible_creatures',
      count: null,
      range: null,
      area: { kind: 'point', distance: null, unit: null, shape: 'sphere',
        area_size: { radius: 20, unit: 'feet' }, special_text: null },
      display_text: 'Alandaki tüm uygun yaratıklar.',
    },
    damage: { dice: '8d6', type: 'fire' },
  };
  const one = receipt('fireball', null, 'damage', { scope: 'effect', dice_expression: '8d6', total: 25 });
  const two = receipt('fireball', null, 'damage', {
    receipt_id: 'fireball-damage-shared-duplicate', scope: 'effect', dice_expression: '8d6', total: 24,
  });
  const result = Resolver.resolve(base(effect, {
    plan: { ...base(effect).plan, slot_level: 3, target_ids: ['npc-1', 'npc-2'] },
    target_validation_receipt: { ...binding(), target_ids: ['npc-1', 'npc-2'] },
    target_snapshots: {
      'npc-1': { actorId: 'npc-1', armorClass: 13 },
      'npc-2': { actorId: 'npc-2', armorClass: 12 },
    },
    roll_receipts: [one, two],
  }));
  assert.equal(result.code, 'ROLL_RECEIPT_DUPLICATE');
});

test('all-eligible-creatures damage requires an explicit typed area definition', () => {
  const effect = {
    effect_id: 'fireball',
    kind: 'damage',
    target: { entity_type: 'creature', role: 'all_eligible_creatures', count: null, area: null },
    damage: { dice: '8d6', type: 'fire' },
  };
  assert.equal(Resolver.resolve(base(effect)).code, 'EFFECT_TARGET_INVALID');
});


test('a digest mismatch between operation and prepared plan is rejected', () => {
  const effect = { effect_id: 'cold', kind: 'damage', damage: { dice: '1d8', type: 'cold' } };
  const initial = base(effect);
  const input = base(effect, { plan: { ...initial.plan,
    operation_binding: { ...binding(), request_digest: 'sha256:other' } } });
  assert.equal(Resolver.resolve(input).code, 'PLAN_OPERATION_BINDING_MISMATCH');
});

test('a stale authoritative character or combat revision is rejected before rolling', () => {
  const effect = { effect_id: 'cold', kind: 'damage', damage: { dice: '1d8', type: 'cold' } };
  const input = base(effect, { operation_context_receipt: { ...binding(),
    current_snapshot_revisions: { character: 4, combat: 8 }, caster_level: 5, spell_save_dc: 15 } });
  assert.equal(Resolver.resolve(input).code, 'OPERATION_CONTEXT_REQUIRED');
});

test('target validation must match the operation digest, snapshots, and exact plan targets', () => {
  const effect = { effect_id: 'cold', kind: 'damage', damage: { dice: '1d8', type: 'cold' } };
  const input = base(effect, { target_validation_receipt: { ...binding(), request_digest: 'sha256:other', target_ids: ['npc-1'] } });
  assert.equal(Resolver.resolve(input).code, 'TARGET_VALIDATION_REQUIRED');
});

test('duplicate target IDs in a tampered plan are rejected', () => {
  const effect = { effect_id: 'cold', kind: 'damage', damage: { dice: '1d8', type: 'cold' } };
  const initial = base(effect);
  const input = base(effect, { plan: { ...initial.plan, target_ids: ['npc-1', 'npc-1'] } });
  assert.equal(Resolver.resolve(input).code, 'PLAN_TARGET_SET_INVALID');
});

test('duplicate semantic receipts are rejected rather than reported as missing', () => {
  const effect = { effect_id: 'cold', kind: 'damage', damage: { dice: '1d8', type: 'cold' } };
  const one = receipt('cold', 'npc-1', 'damage');
  const two = receipt('cold', 'npc-1', 'damage', { receipt_id: 'duplicate-2' });
  const result = Resolver.resolve(base(effect, { roll_receipts: [one, two] }));
  assert.equal(result.code, 'ROLL_RECEIPT_DUPLICATE');
});

test('reused receipt IDs and unrelated extra receipts are rejected', () => {
  const effect = { effect_id: 'cold', kind: 'damage', damage: { dice: '1d8', type: 'cold' } };
  const duplicateId = receipt('cold', 'npc-1', 'damage');
  const reusedId = receipt('cold', 'npc-1', 'attack', { receipt_id: duplicateId.receipt_id, total: 15, natural: 12 });
  assert.equal(Resolver.resolve(base(effect, { roll_receipts: [duplicateId, reusedId] })).code, 'ROLL_RECEIPT_INVALID');
  const extra = receipt('cold', 'other-target', 'damage');
  assert.equal(Resolver.resolve(base(effect, { roll_receipts: [receipt('cold', 'npc-1', 'damage'), extra] })).code, 'ROLL_RECEIPT_TARGET_INVALID');
});

test('saving throw auto-failure overrides a total that would otherwise meet the DC', () => {
  const effect = {
    effect_id: 'save_auto_failure',
    kind: 'damage',
    trigger: { event_type: 'spell_cast', actor_role: 'caster', activation: 'automatic' },
    target: {
      entity_type: 'creature', role: 'selected_target',
      count: { minimum: 1, maximum: 1, unit: 'creatures' },
      area: null,
    },
    damage: { dice: '1d6', type: 'acid', per_slot_level: null, per_character_level: [] },
    save: { ability: 'dexterity', damage_on_success: 'none', damage_on_failure: 'full' },
  };
  const damage = receipt('save_auto_failure', 'npc-1', 'damage', {
    scope: 'target', dice_expression: '1d6', total: 5, critical: false,
  });
  const save = receipt('save_auto_failure', 'npc-1', 'saving_throw', {
    scope: 'target', total: 18, ability: 'dexterity', success: false, auto_failure: true,
  });
  const result = Resolver.resolve(base(effect, {
    roll_receipts: [damage, save],
  }));
  assert.equal(result.status, 'resolved', JSON.stringify({ code: result.code, message: result.message, required_inputs: result.required_inputs }));
  assert.equal(result.mechanical_result.targets[0].saving_throw, 'failure');
  assert.equal(result.event_drafts[0].payload.amount, 5);
});

test('damage saves require an explicit full-damage failure outcome', () => {
  const effect = {
    effect_id: 'save_damage',
    kind: 'damage',
    damage: { dice: '2d6', type: 'fire' },
    save: { ability: 'dexterity', success: 'half', failure: 'none' },
  };
  const result = Resolver.resolve(base(effect, {
    roll_receipts: [
      receipt('save_damage', 'npc-1', 'damage', { dice_expression: '2d6', total: 7 }),
      receipt('save_damage', 'npc-1', 'saving_throw', { total: 10, ability: 'dexterity' }),
    ],
  }));
  assert.equal(result.code, 'SAVE_OUTCOME_UNSUPPORTED');
});

test('damage save outcome labels are not inferred from Turkish narrative prose', () => {
  const effect = {
    effect_id: 'save_damage',
    kind: 'damage',
    damage: { dice: '2d6', type: 'fire' },
    save: { ability: 'dexterity', success: 'Başarıda yarım hasar.', failure: 'Başarısızlıkta tam hasar.' },
  };
  const result = Resolver.resolve(base(effect, {
    roll_receipts: [
      receipt('save_damage', 'npc-1', 'damage', { dice_expression: '2d6', total: 7 }),
      receipt('save_damage', 'npc-1', 'saving_throw', { total: 10, ability: 'dexterity' }),
    ],
  }));
  assert.equal(result.code, 'SAVE_OUTCOME_UNSUPPORTED');
});

test('a save receipt for a different ability cannot satisfy the spell save', () => {
  const effect = { effect_id: 'fireball', kind: 'damage', damage: { dice: '8d6', type: 'fire' },
    save: { ability: 'dexterity', success: 'half', failure: 'full' } };
  const result = Resolver.resolve(base(effect, { roll_receipts: [
    receipt('fireball', 'npc-1', 'damage', { dice_expression: '8d6', total: 20 }),
    receipt('fireball', 'npc-1', 'saving_throw', { ability: 'wisdom', total: 18 }),
  ] }));
  assert.equal(result.code, 'SAVE_RECEIPT_INVALID');
});

test('target authority verifier receives the exact snapshots used by the resolver', () => {
  const effect = { effect_id: 'cold', kind: 'damage', damage: { dice: '1d8', type: 'cold' } };
  const snapshots = { 'npc-1': { actorId: 'npc-1', armorClass: 13 } };
  let verifiedSnapshots = null;
  const input = base(effect, {
    target_snapshots: snapshots,
    roll_receipts: [receipt('cold', 'npc-1', 'damage')],
    verifyTargetValidation: (validation, currentOperation, currentPlan, verified) => {
      verifiedSnapshots = verified;
      return true;
    },
  });
  assert.equal(Resolver.resolve(input).status, 'resolved');
  assert.equal(verifiedSnapshots, snapshots);
});


test('Fireball accepts a verified point-sphere damage plus unattended-object ignition bundle with zero targets', () => {
  const operationFB = { ...operation, spell_id: 'fireball' };
  const revisionsFB = { ...revisions };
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
  const spell = { id: 'fireball', name_tr: 'Alevtopu', level: 3, status: 'verified',
    concentration: false, range: { kind: 'point', distance: 150, unit: 'feet' },
    sources: [{ role: 'primary_rule', verified: true, book: "Player's Handbook (2014)" }],
    effects: [damage, ignition] };
  const plan = { cast_id: operationFB.operation_id, spell_id: spell.id,
    operation_binding: { operation_id: operationFB.operation_id, request_digest: operationFB.request_digest,
      room_code: operationFB.room_code, member_id: operationFB.member_id, caster_id: operationFB.caster_id,
      spell_id: spell.id, snapshot_revisions: revisionsFB },
    slot_level: 3, concentration: false,
    effects: spell.effects.map((effect) => ({ effect_id: effect.effect_id, kind: effect.kind })),
    target_ids: [], attack_instances: [] };
  const damageReceipt = {
    receipt_id: 'fireball-damage-effect', operation_id: operationFB.operation_id,
    request_digest: operationFB.request_digest, room_code: operationFB.room_code,
    member_id: operationFB.member_id, caster_id: operationFB.caster_id, spell_id: spell.id,
    snapshot_revisions: revisionsFB, effect_id: damage.effect_id, target_id: null,
    kind: 'damage', scope: 'effect', dice_expression: '8d6', total: 28,
    critical: false, dice: [4, 3, 5, 2, 6, 1, 3, 4],
  };
  const result = Resolver.resolve({
    operation: operationFB, spell, plan,
    operation_context_receipt: { operation_id: operationFB.operation_id,
      request_digest: operationFB.request_digest, room_code: operationFB.room_code,
      member_id: operationFB.member_id, caster_id: operationFB.caster_id,
      spell_id: spell.id, snapshot_revisions: revisionsFB,
      current_snapshot_revisions: revisionsFB, caster_level: 5, total_character_level: 5, spell_save_dc: 15 },
    verifyOperationContext: () => true,
    target_validation_receipt: { operation_id: operationFB.operation_id,
      request_digest: operationFB.request_digest, room_code: operationFB.room_code,
      member_id: operationFB.member_id, caster_id: operationFB.caster_id,
      spell_id: spell.id, snapshot_revisions: revisionsFB, target_ids: [], attack_instances: [] },
    verifyTargetValidation: () => true,
    caster_level: 5, total_character_level: 5, save_dc: 15,
    target_snapshots: {}, roll_receipts: [damageReceipt], verifyReceipt: () => true,
  });
  assert.equal(result.status, 'resolved');
  assert.deepEqual(result.event_drafts, []);
  assert.deepEqual(result.mechanical_result.targets, []);
});

test('missing or invalid authority verifiers fail closed', () => {
  const effect = { effect_id: 'cold', kind: 'damage', damage: { dice: '1d8', type: 'cold' } };
  assert.equal(Resolver.resolve(base(effect, { verifyOperationContext: undefined })).code, 'OPERATION_CONTEXT_VERIFIER_REQUIRED');
  assert.equal(Resolver.resolve(base(effect, { verifyOperationContext: () => false })).code, 'OPERATION_CONTEXT_INVALID');
  assert.equal(Resolver.resolve(base(effect, { target_validation_receipt: null })).code, 'TARGET_VALIDATION_REQUIRED');
});

test('unverified spells and unsupported effect kinds continue to fail closed', () => {
  const effect = { effect_id: 'hex', kind: 'condition', condition: 'hexed' };
  assert.equal(Resolver.resolve(base(effect)).code, 'EFFECT_RECIPE_UNSUPPORTED');
  assert.equal(Resolver.resolve(base({ effect_id: 'x', kind: 'damage', damage: { dice: '1d8', type: 'cold' } },
    { spell: { id: 'sample', status: 'needs_review', effects: [] } })).code, 'SPELL_NOT_VERIFIED');
  const invalid = receipt('x', 'npc-1', 'damage', { dice_expression: '1d8', total: 3 });
  assert.equal(Resolver.resolve(base({ effect_id: 'x', kind: 'damage', damage: { dice: '1d8', type: 'cold' } },
    { roll_receipts: [invalid], verifyReceipt: () => false })).code, 'ROLL_RECEIPT_INVALID');
});

test('Burning Hands upcast damage normalizes to the same single dice pool as its S-02 receipt', () => {
  const spell = { id: 'burning_hands', level: 1 };
  const effect = { damage: {
    dice: '3d6', per_slot_level: { dice: '1d6', type: 'fire' },
    per_character_level: [], type: 'fire',
  } };
  assert.equal(Resolver.damageExpression(effect, spell, 1, 5), '3d6');
  assert.equal(Resolver.damageExpression(effect, spell, 2, 5), '4d6');
  assert.equal(Resolver.damageExpression(effect, spell, 3, 5), '5d6');
});

test('Burning Hands upcast damage normalizes to the same single dice pool as its S-02 receipt', () => {
  const spell = { id: 'burning_hands', level: 1 };
  const effect = { damage: {
    dice: '3d6', per_slot_level: { dice: '1d6', type: 'fire' },
    per_character_level: [], type: 'fire',
  } };
  assert.equal(Resolver.damageExpression(effect, spell, 1, 5), '3d6');
  assert.equal(Resolver.damageExpression(effect, spell, 2, 5), '4d6');
  assert.equal(Resolver.damageExpression(effect, spell, 3, 5), '5d6');
});

test('Burning Hands resolves an empty creature cone while preserving its signed shared damage receipt', () => {
  const operationBH = { ...operation, spell_id: 'burning_hands' };
  const revisionsBH = { ...revisions };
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
  const spell = { id: 'burning_hands', name_tr: 'Yanan Eller', level: 1, status: 'verified',
    concentration: false, sources: [{ role: 'primary_rule', verified: true, book: "Player's Handbook (2014)" }],
    effects: [damage, ignition] };
  const attackInstances = [];
  const plan = { cast_id: operationBH.operation_id, spell_id: spell.id,
    operation_binding: { operation_id: operationBH.operation_id, request_digest: operationBH.request_digest,
      room_code: operationBH.room_code, member_id: operationBH.member_id, caster_id: operationBH.caster_id,
      spell_id: spell.id, snapshot_revisions: revisionsBH },
    slot_level: 1, concentration: false,
    effects: spell.effects.map((effect) => ({ effect_id: effect.effect_id, kind: effect.kind })),
    target_ids: [], attack_instances: attackInstances };
  const damageReceipt = {
    receipt_id: 'bh-damage-effect', operation_id: operationBH.operation_id,
    request_digest: operationBH.request_digest, room_code: operationBH.room_code,
    member_id: operationBH.member_id, caster_id: operationBH.caster_id, spell_id: spell.id,
    snapshot_revisions: revisionsBH, effect_id: damage.effect_id, target_id: null,
    kind: 'damage', scope: 'effect', dice_expression: '3d6', total: 11,
    critical: false, dice: [3, 4, 4],
  };
  const result = Resolver.resolve({
    operation: operationBH, spell, plan,
    operation_context_receipt: { operation_id: operationBH.operation_id,
      request_digest: operationBH.request_digest, room_code: operationBH.room_code,
      member_id: operationBH.member_id, caster_id: operationBH.caster_id,
      spell_id: spell.id, snapshot_revisions: revisionsBH,
      current_snapshot_revisions: revisionsBH, caster_level: 5,
      total_character_level: 5, spell_save_dc: 15 },
    verifyOperationContext: () => true,
    target_validation_receipt: { operation_id: operationBH.operation_id,
      request_digest: operationBH.request_digest, room_code: operationBH.room_code,
      member_id: operationBH.member_id, caster_id: operationBH.caster_id,
      spell_id: spell.id, snapshot_revisions: revisionsBH, target_ids: [], attack_instances: [] },
    verifyTargetValidation: () => true,
    caster_level: 5, total_character_level: 5, save_dc: 15,
    target_snapshots: {}, roll_receipts: [damageReceipt],
    verifyReceipt: () => true,
  });
  assert.equal(result.status, 'resolved');
  assert.deepEqual(result.event_drafts, []);
  assert.deepEqual(result.mechanical_result.targets, []);
  assert.deepEqual(result.mechanical_result.roll_receipt_ids, [damageReceipt.receipt_id]);
});

test('missing provenance fails closed', () => {
  const effect = { effect_id: 'cold', kind: 'damage', damage: { dice: '1d8', type: 'cold' } };
  const unproven = base(effect, { spell: { id: 'sample', status: 'verified', concentration: false, sources: [], effects: [effect] } });
  assert.equal(Resolver.resolve(unproven).code, 'PRIMARY_SOURCE_UNVERIFIED');
});
