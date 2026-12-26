'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const Engine = require('../src/combatant-engine.v1.js');
const BattleAdapter = require('../src/spell-battle-adapter.v1.js');
const { ORC, clone, ROOM } = require('./helpers/fixtures.js');

function operation() {
  return { state: 'resolving', operation_id: 'cast-test-1', request_digest: 'sha256:cast-test-1', room_code: ROOM };
}
function context() { return { roomCode: ROOM, gameTimeSeconds: 420, turnId: 'round-2-turn-a', round: 2, combat: null }; }
function draft(extra = {}) {
  return { effectId: 'ray_damage', targetActorId: ORC.actorId, eventType: 'damage',
    source: { actorId: 'player-1', name: 'Buz Işını' }, payload: { amount: 6, damageType: 'cold', magical: true, sourceKind: 'spell' }, ...extra };
}

test('battle adapter dry-runs typed spell events through the shared combatant engine without mutation', async () => {
  const original = clone(ORC);
  const adapter = BattleAdapter.createAdapter({ engine: Engine, combatants: { listCombatants: async () => ({ roomCode: ROOM, combatants: [clone(ORC)] }) } });
  const prepared = await adapter.prepare({ operation: operation(), context: context(), events: [draft()] });
  assert.equal(prepared.status, 'prepared');
  assert.equal(prepared.events[0].eventType, 'damage');
  assert.equal(prepared.results[0].status, 'applied');
  assert.equal(prepared.projected_combatants[0].statBlock.hitPoints.current, 9);
  assert.equal(ORC.statBlock.hitPoints.current, original.statBlock.hitPoints.current);
});
test('event IDs are deterministic for an operation and event order', async () => {
  const adapter = BattleAdapter.createAdapter({ engine: Engine, combatants: { listCombatants: async () => ({ roomCode: ROOM, combatants: [clone(ORC)] }) } });
  const a = await adapter.prepare({ operation: operation(), context: context(), events: [draft()] });
  const b = await adapter.prepare({ operation: operation(), context: context(), events: [draft()] });
  assert.equal(a.events[0].eventId, b.events[0].eventId);
});
test('room or target mismatch fails before commit preparation', async () => {
  const adapter = BattleAdapter.createAdapter({ engine: Engine, combatants: { listCombatants: async () => ({ roomCode: ROOM, combatants: [clone(ORC)] }) } });
  const wrongRoom = await adapter.prepare({ operation: operation(), context: { ...context(), roomCode: 'OTHER' }, events: [draft()] });
  assert.equal(wrongRoom.code, 'AUTHORITATIVE_CONTEXT_REQUIRED');
  const missingTarget = await adapter.prepare({ operation: operation(), context: context(), events: [draft({ targetActorId: 'npc:unknown' })] });
  assert.equal(missingTarget.code, 'TARGET_NOT_FOUND');
});
test('commit refuses per-event fallback when atomic resource and combat commit is absent', async () => {
  const adapter = BattleAdapter.createAdapter({ engine: Engine, combatants: { listCombatants: async () => ({ roomCode: ROOM, combatants: [clone(ORC)] }) } });
  const prepared = await adapter.prepare({ operation: operation(), context: context(), events: [draft()] });
  const result = await adapter.commit(prepared, { kind: 'spell_slot', pool_id: 'slot-1', level: 1 });
  assert.equal(result.code, 'ATOMIC_COMMIT_UNAVAILABLE');
});
test('atomic commit is called once and its receipt must exactly match prepared event IDs', async () => {
  let calls = 0;
  let request;
  const adapter = BattleAdapter.createAdapter({ engine: Engine, combatants: { listCombatants: async () => ({ roomCode: ROOM, combatants: [clone(ORC)] }) },
    atomicCommit: async (value) => { calls++; request = value; return { status: 'committed', transactionId: 'tx-1', requestDigest: value.requestDigest,
      eventIds: value.events.map((event) => event.eventId), mechanicalResult: { status: 'resolved' } }; } });
  const prepared = await adapter.prepare({ operation: operation(), context: context(), events: [draft()] });
  const result = await adapter.commit(prepared, { kind: 'spell_slot', pool_id: 'slot-1', level: 1 });
  assert.equal(calls, 1);
  assert.equal(request.resourceReservation.pool_id, 'slot-1');
  assert.equal(result.status, 'committed');
  const mismatch = await BattleAdapter.createAdapter({ engine: Engine, combatants: { listCombatants: async () => ({ roomCode: ROOM, combatants: [clone(ORC)] }) },
    atomicCommit: async (value) => ({ status: 'committed', transactionId: 'tx-2', requestDigest: value.requestDigest, eventIds: [] }) })
    .commit(prepared, null);
  assert.equal(mismatch.code, 'COMMIT_EVENT_SET_MISMATCH');
});