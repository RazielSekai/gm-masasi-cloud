'use strict';
const fs = require('fs');
const path = require('path');
const E = require('../../src/combatant-engine.v1.js');

const ROOT = path.join(__dirname, '..', '..');
const clone = x => JSON.parse(JSON.stringify(x));
function deepFreeze(o) { if (o && typeof o === 'object' && !Object.isFrozen(o)) { Object.freeze(o); Object.values(o).forEach(deepFreeze); } return o; }
const readJson = rel => JSON.parse(fs.readFileSync(path.join(ROOT, rel), 'utf8'));

const ORC = readJson('examples/combatant.orc-raider-01.example.json');
const ROOM = '330776';
const PLAYER_A = '11111111-1111-4111-8111-111111111111';
const PLAYER_B = '22222222-2222-4222-8222-222222222222';

// Geçerli bir savaşçı kaydı üretir; yalnızca bilinen alanlar üzerine yazılır.
function mk(over = {}) {
  const r = clone(ORC);
  if (over.actorId) r.actorId = over.actorId;
  if (over.name) r.name = over.name;
  if (over.hp) Object.assign(r.statBlock.hitPoints, over.hp);
  if (over.ac !== undefined) r.statBlock.armorClass = over.ac;
  if (over.abilityScores) Object.assign(r.statBlock.abilityScores, over.abilityScores);
  if (over.savingThrowBonuses) r.statBlock.savingThrowBonuses = clone(over.savingThrowBonuses);
  if (over.defenses) Object.assign(r.defenses, clone(over.defenses));
  if (over.lifecycle) Object.assign(r.lifecycle, over.lifecycle);
  for (const k of ['conditions', 'activeEffects', 'resources']) if (over[k]) r[k] = clone(over[k]);
  for (const k of ['disposition', 'awareOfParty', 'entityKind', 'revision']) if (over[k] !== undefined) r[k] = over[k];
  return r;
}
let seq = 0;
function resetSeq() { seq = 0; }
// Şema biçiminde olay üretir (eventId kararlı sayaçtan; Date.now yok).
function ev(type, payload, o = {}) {
  seq++;
  return {
    schemaVersion: 1, eventId: o.eventId || ('evt-' + type + '-' + String(seq).padStart(4, '0')), eventType: type, roomCode: o.roomCode || ROOM,
    targetActorId: o.targetActorId || ORC.actorId,
    source: o.source || { actorId: null, name: 'Test kaynağı', itemInstanceId: 'item-instance-1', effectId: 'eff-1' },
    occurredAtGameTimeSeconds: o.t === undefined ? 420 : o.t, turnId: o.turnId === undefined ? 'savas-a1b2c3' : o.turnId, round: o.round === undefined ? 2 : o.round,
    payload: payload, ...(o.actionRunId ? { actionRunId: o.actionRunId } : {})
  };
}
const dur = (kind, extra = {}) => ({ kind, ...extra });
function combatCtx(order, turnIndex = 0) { return { combat: { active: true, round: 2, order: order.map(id => ({ actorId: id })), turnIndex } }; }
function expectOk(r, msg) { if (!r.ok) throw new Error((msg || 'beklenen başarı') + ' → ' + r.code + ': ' + r.message); return r; }
const hp = r => r.statBlock.hitPoints;

const Adapter = require('../../src/combatant-a16-adapter.v1.js');
const { createBackend } = require('./memory-room-backend.js');
const ROOM_B = '440001';
// Test dünyası: iki oda, bellek içi RPC modeli, üye/GM oturumları ve adapter'lar.
function makeWorld(opts = {}) {
  const backend = createBackend(opts.backend);
  backend.addRoom({ code: ROOM, inviteKey: 'inv-A', gmKey: 'gm-A', members: [PLAYER_A, PLAYER_B] });
  backend.addRoom({ code: ROOM_B, inviteKey: 'inv-B', gmKey: 'gm-B', members: [PLAYER_A + '-b', PLAYER_B + '-b'] });
  const sessionFor = (memberId, gm = false, code = ROOM) => ({ code, inviteKey: code === ROOM ? 'inv-A' : 'inv-B', memberId, ...(gm ? { gmKey: code === ROOM ? 'gm-A' : 'gm-B' } : {}) });
  const adapterFor = (memberId, gm = false, code = ROOM, extra = {}) => Adapter.createAdapter({ engine: E, rpc: backend.rpc, session: sessionFor(memberId, gm, code), ...extra });
  return { backend, sessionFor, adapterFor, gm: (code = ROOM, extra = {}) => adapterFor(code === ROOM ? PLAYER_A : PLAYER_A + '-b', true, code, extra), member: (id = PLAYER_B, code = ROOM, extra = {}) => adapterFor(id, false, code, extra) };
}
function snapshot(o = {}) {
  return { room: { room_code: o.roomCode || ROOM, room_name: 'Test', turn_no: 1, gm_memory: o.gm_memory || { game_time_seconds: 420, combat: null } }, players: o.players || [{ id: PLAYER_A, role: 'player', display_name: 'Aylin', character: { name: 'Aylin', hp: 20 } }, { id: PLAYER_B, role: 'player', display_name: 'Bora', character: { name: 'Bora', hp: 18 } }] };
}
function combatMemory(order, over = {}) {
  return Object.assign({ active: true, round: 2, order: order.map(o => Object.assign({ actorType: 'npc', awareOfParty: true, hostileToParty: true, initiativeRoll: 10, initiativeModifier: 0, initiativeTotal: 10 }, typeof o === 'string' ? { actorId: o, actorName: o } : o)), turnIndex: 0, currentActorId: typeof order[0] === 'string' ? order[0] : order[0].actorId, turnId: 'savas-a1b2c3-t1' }, over);
}

module.exports = { Adapter, createBackend, makeWorld, snapshot, combatMemory, ROOM_B, E, ROOT, ORC, ROOM, PLAYER_A, PLAYER_B, clone, deepFreeze, readJson, mk, ev, resetSeq, dur, combatCtx, expectOk, hp };
