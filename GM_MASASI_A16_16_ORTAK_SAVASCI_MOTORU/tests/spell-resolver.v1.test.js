'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const Resolver = require('../src/spell-resolver.v1.js');

const operation = { state: 'resolving', operation_id: 'cast-1', caster_id: 'player-1' };
function base(effect, overrides = {}) {
  const spell = { id: 'sample', name_tr: 'Örnek', level: 1, status: 'verified',
    sources: [{ role: 'primary_rule', verified: true, book: "Player's Handbook (2014)" }], effects: [effect] };
  return { operation, spell, plan: { cast_id: 'cast-1', spell_id: 'sample', slot_level: 1, target_ids: ['npc-1'] },
    target_validation_receipt: { operation_id: 'cast-1', spell_id: 'sample', target_ids: ['npc-1'] },
    verifyTargetValidation: () => true, caster_level: 5, target_snapshots: { 'npc-1': { actorId: 'npc-1', armorClass: 13 } },
    verifyReceipt: () => true, ...overrides };
}
function receipt(effectId, targetId, kind, extra = {}) {
  return { receipt_id: `${kind}-${targetId}`, operation_id: 'cast-1', effect_id: effectId, target_id: targetId, kind, ...extra };
}

test('damage effect resolves only from an authorized receipt and emits a typed event draft', () => {
  const effect = { effect_id: 'cold', kind: 'damage', damage: { dice: '1d8', type: 'cold' } };
  const result = Resolver.resolve(base(effect, { roll_receipts: [receipt('cold', 'npc-1', 'damage', { dice_expression: '1d8', total: 6 })] }));
  assert.equal(result.status, 'resolved');
  assert.equal(result.event_drafts[0].eventType, 'damage');
  assert.deepEqual(result.event_drafts[0].payload, { amount: 6, damageType: 'cold', magical: true, sourceKind: 'spell' });
});
test('attack roll hit and critical outcome are checked against current AC; critical doubles dice, not modifiers', () => {
  const effect = { effect_id: 'ray', kind: 'attack', damage: { dice: '1d8+3', type: 'cold' } };
  const attack = receipt('ray', 'npc-1', 'attack', { total: 23, natural: 20 });
  const damage = receipt('ray', 'npc-1', 'damage', { dice_expression: '2d8+3', total: 13, critical: true });
  const result = Resolver.resolve(base(effect, { roll_receipts: [attack, damage] }));
  assert.equal(result.status, 'resolved');
  assert.equal(result.mechanical_result.targets[0].critical, true);
  assert.equal(Resolver.criticalDice('1d8+3'), '2d8+3');
});
test('misses do not request or apply a damage roll', () => {
  const effect = { effect_id: 'ray', kind: 'attack', damage: { dice: '1d8', type: 'cold' } };
  const result = Resolver.resolve(base(effect, { roll_receipts: [receipt('ray', 'npc-1', 'attack', { total: 5, natural: 2 })] }));
  assert.equal(result.status, 'resolved');
  assert.deepEqual(result.event_drafts, []);
  assert.equal(result.mechanical_result.targets[0].outcome, 'miss');
});
test('saving throw success applies the typed half-damage rule for each target', () => {
  const effect = { effect_id: 'fireball', kind: 'damage', damage: { dice: '8d6', type: 'fire' },
    save: { ability: 'dexterity', success: 'half' } };
  const input = base(effect, { save_dc: 15, plan: { cast_id: 'cast-1', spell_id: 'sample', slot_level: 3, target_ids: ['npc-1', 'npc-2'] },
    target_validation_receipt: { operation_id: 'cast-1', spell_id: 'sample', target_ids: ['npc-1', 'npc-2'] },
    target_snapshots: { 'npc-1': { actorId: 'npc-1', armorClass: 13 }, 'npc-2': { actorId: 'npc-2', armorClass: 12 } },
    roll_receipts: [receipt('fireball', 'npc-1', 'damage', { dice_expression: '8d6', total: 25 }),
      receipt('fireball', 'npc-1', 'saving_throw', { total: 17 }),
      receipt('fireball', 'npc-2', 'damage', { dice_expression: '8d6', total: 25 }),
      receipt('fireball', 'npc-2', 'saving_throw', { total: 10 })] });
  const result = Resolver.resolve(input);
  assert.equal(result.status, 'resolved');
  assert.deepEqual(result.event_drafts.map((x) => x.payload.amount), [12, 25]);
});
test('unverified spells, unsupported effect kinds, and invalid receipts fail closed', () => {
  const effect = { effect_id: 'hex', kind: 'condition', condition: 'hexed' };
  assert.equal(Resolver.resolve(base(effect)).code, 'EFFECT_RECIPE_UNSUPPORTED');
  assert.equal(Resolver.resolve(base({ effect_id: 'x', kind: 'damage', damage: { dice: '1d8', type: 'cold' } },
    { spell: { id: 'sample', status: 'needs_review', effects: [] } })).code, 'SPELL_NOT_VERIFIED');
  const invalid = receipt('x', 'npc-1', 'damage', { dice_expression: '1d8', total: 3 });
  assert.equal(Resolver.resolve(base({ effect_id: 'x', kind: 'damage', damage: { dice: '1d8', type: 'cold' } },
    { roll_receipts: [invalid], verifyReceipt: () => false })).code, 'ROLL_RECEIPT_INVALID');
});
test('missing or mismatched provenance and target-validation receipts fail closed', () => {
  const effect = { effect_id: 'cold', kind: 'damage', damage: { dice: '1d8', type: 'cold' } };
  const unproven = base(effect, { spell: { id: 'sample', status: 'verified', sources: [], effects: [effect] } });
  assert.equal(Resolver.resolve(unproven).code, 'PRIMARY_SOURCE_UNVERIFIED');
  const unvalidated = base(effect, { target_validation_receipt: null });
  assert.equal(Resolver.resolve(unvalidated).code, 'TARGET_VALIDATION_REQUIRED');
});