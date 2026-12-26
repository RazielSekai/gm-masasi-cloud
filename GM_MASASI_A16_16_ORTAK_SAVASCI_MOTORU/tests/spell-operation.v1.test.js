'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const Operation = require('../src/spell-operation.v1.js');

function create() {
  return Operation.create({ operation_id: 'cast-001', request_digest: 'sha256:request-001', room_code: 'ROOM',
    member_id: 'member-1', caster_id: 'character-1', spell_id: 'ray_of_frost', snapshot_revisions: { character: 3, combat: 8 } }).operation;
}
function event(current, eventId, toState, extra = {}) {
  return { operation_id: current.operation_id, request_digest: current.request_digest, expected_revision: current.revision,
    event_id: eventId, event_digest: `sha256:${eventId}`, to_state: toState, ...extra };
}

test('operation begins requested with fixed identity and source revisions', () => {
  const op = create();
  assert.equal(op.state, 'requested');
  assert.equal(op.revision, 0);
  assert.deepEqual(op.snapshot_revisions, { character: 3, combat: 8 });
});
test('transition path allows missing input and fresh revalidation, without allowing a shortcut', () => {
  let op = create();
  op = Operation.transition(op, event(op, 'v1', 'validated')).operation;
  op = Operation.transition(op, event(op, 'i1', 'awaiting_input', { required_inputs: [{ kind: 'target_ids' }] })).operation;
  assert.equal(op.required_inputs[0].kind, 'target_ids');
  op = Operation.transition(op, event(op, 'v2', 'validated', { snapshot_revisions: { character: 4, combat: 8 } })).operation;
  assert.equal(op.snapshot_revisions.character, 4);
  assert.equal(Operation.transition(op, event(op, 'bad', 'committed')).code, 'TRANSITION_NOT_ALLOWED');
});
test('reaction decline/interruption is terminal and cannot commit afterwards', () => {
  let op = create();
  op = Operation.transition(op, event(op, 'v1', 'validated')).operation;
  op = Operation.transition(op, event(op, 'r1', 'awaiting_reaction', { reaction_window_id: 'window-1' })).operation;
  op = Operation.transition(op, event(op, 'no1', 'interrupted', { terminal_code: 'REACTION_DECLINED' })).operation;
  assert.equal(Operation.transition(op, event(op, 'commit', 'committed', { commit_receipt: { transaction_id: 'tx', request_digest: op.request_digest, event_ids: [] } })).code, 'OPERATION_TERMINAL');
});
test('commit requires an authoritative matching receipt', () => {
  let op = create();
  op = Operation.transition(op, event(op, 'v1', 'validated')).operation;
  op = Operation.transition(op, event(op, 'resolve', 'resolving', { event_ids: ['evt-1'] })).operation;
  assert.equal(Operation.transition(op, event(op, 'commit-bad', 'committed')).code, 'COMMIT_RECEIPT_INVALID');
  const committed = Operation.transition(op, event(op, 'commit-ok', 'committed', { event_ids: ['evt-1'],
    commit_receipt: { transaction_id: 'tx-1', request_digest: op.request_digest, event_ids: ['evt-1'] } }));
  assert.equal(committed.operation.state, 'committed');
  const mismatch = Operation.transition(op, event(op, 'commit-mismatch', 'committed', {
    commit_receipt: { transaction_id: 'tx-2', request_digest: op.request_digest, event_ids: ['evt-other'] } }));
  assert.equal(mismatch.code, 'COMMIT_EVENT_SET_MISMATCH');
});
test('idempotent event replay returns prior operation; payload or revision conflicts are rejected', () => {
  const op = create();
  const first = Operation.transition(op, event(op, 'v1', 'validated'));
  assert.equal(Operation.transition(first.operation, event(op, 'v1', 'validated')).duplicate, true);
  assert.equal(Operation.transition(first.operation, { ...event(op, 'v1', 'validated'), event_digest: 'sha256:different' }).code, 'TRANSITION_DIGEST_CONFLICT');
  assert.equal(Operation.transition(first.operation, { ...event(op, 'late', 'resolving'), expected_revision: 0 }).code, 'STALE_OPERATION_REVISION');
});
test('same operation id with another request digest cannot cross the boundary', () => {
  const op = create();
  const bad = Operation.transition(op, { ...event(op, 'v1', 'validated'), request_digest: 'sha256:other' });
  assert.equal(bad.code, 'IDEMPOTENCY_CONFLICT');
  assert.equal(bad.operation, op);
});