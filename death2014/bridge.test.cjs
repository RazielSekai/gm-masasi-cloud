'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { createDeathBridge } = require('./bridge.cjs');

function setup(status = { status: 'dying' }) {
  const calls = [];
  const bridge = createDeathBridge(async (name, args) => {
    calls.push({ name, args });
    return { data: name === 'death2014_status' ? status : { ok: true }, error: null };
  }, 'ROOM');
  return { bridge, calls };
}
test('only the current dying player requests a server roll', async () => {
  const { bridge, calls } = setup();
  const combat = { active: true, currentActorId: 'a', turnId: 't1' };
  assert.equal(await bridge.onTurn(combat, 'b', 'event'), null);
  assert.equal(calls.length, 0);
  await bridge.onTurn(combat, 'a', 'event');
  assert.deepEqual(calls.map(c => c.name), ['death2014_status', 'death2014_turn_result']);
  assert.deepEqual(calls[1].args, { p_code: 'ROOM', p_turn: 't1' });
});
test('stable and active players do not roll', async () => {
  const { bridge, calls } = setup(null);
  assert.equal(await bridge.onTurn({ active: true, currentActorId: 'a', turnId: 't' }, 'a'), null);
  assert.equal(calls.length, 1);
});
test('GM events carry revision, critical and receipt to the server', async () => {
  const { bridge, calls } = setup();
  await bridge.gmEvent('key', 'target', 'event', 3, 'damage', { amount: 7, critical: true });
  assert.deepEqual(calls[0].args, { p_code: 'ROOM', p_gm_key: 'key', p_member: 'target',
    p_event: 'event', p_revision: 3, p_kind: 'damage', p_amount: 7, p_critical: true, p_receipt: null });
  await bridge.authorizeMedicine('key', 'healer', 'target', 'action');
  await bridge.rollMedicine('permit', 'target');
  assert.equal(calls[1].args.p_skill, 'medicine');
  assert.equal(calls[1].args.p_ability, 'wis');
  assert.equal(calls[1].args.p_content, calls[2].args.p_content);
});
test('server errors propagate', async () => {
  const bridge = createDeathBridge(async () => ({ error: { message: 'stale revision' } }), 'ROOM');
  await assert.rejects(bridge.status(), /stale revision/);
});
