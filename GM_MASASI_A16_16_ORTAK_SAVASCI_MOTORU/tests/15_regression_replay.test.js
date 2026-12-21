'use strict';
/*
 * REGRESYON: Bileşik/kimlik üreten eylemlerin YENİDEN GÖNDERİLMESİ.
 * Hata (demo sırasında yakalandı): kayıt artık güncelken aynı eventId'yi yerel motorda ikinci kez uygulamak
 * (yinelenen koşul/etki kimliği) RESULT_INVALID ile reddediliyor ve sunucunun already_applied yanıtına hiç ulaşılmıyordu.
 * Düzeltme: yerel hesap reddedilirse adapter, sunucuya yazmayan bir PROBE (p_next_combatant=null) gönderir.
 */
const test = require('node:test');
const assert = require('node:assert/strict');
const F = require('./helpers/fixtures.js');
const { E, mk, ORC, ROOM, PLAYER_B, makeWorld, snapshot } = F;
const REF = { kind: 'combatant', actorId: ORC.actorId };
const APPLY = 'dnd_apply_room_combatant_event_v1';
const room = w => w.backend._rooms.get(ROOM);
const orc = async w => (await w.member().listCombatants()).combatants[0];
const kinds = {
  damage_and_condition: { kind: 'damage_and_condition', amount: 4, damageType: 'poison', condition: 'Zehirlenmiş', durationSeconds: 60, targetScope: 'selected', source: 'Zehirli Hançer', magical: true },
  condition_add: { kind: 'condition_add', condition: 'Korkmuş', duration: '1 dakika', targetScope: 'selected', source: 'Çığlık' },
  apply_effect: { kind: 'apply_effect', name: 'Zehir Kaplaması', effects: { conditionsAdd: ['Zehirlenmiş'] }, duration: '1 saat', targetScope: 'selected', source: 'Kaplama' },
  temporary_hp: { kind: 'temporary_hp', amount: 5, targetScope: 'selected', source: 'Koruma' }
};

for (const [name, outcome] of Object.entries(kinds)) {
  test('Regresyon: ' + name + ' eylemi AYNI eventId ile yeniden gönderilirse tekrar uygulanmaz (probe → already_applied)', async () => {
    const w = makeWorld(); await w.gm().upsertCombatant(mk(), null); const m = w.member();
    const args = { targetRef: REF, outcome, eventId: 'replay-' + name + '-0001', snapshot: snapshot() };
    const first = await m.routeOutcome(args); assert.equal(first.status, 'applied');
    const afterFirst = await orc(w); w.backend.calls.length = 0;
    const second = await m.routeOutcome(args);
    assert.equal(second.ok, true); assert.equal(second.status, 'already_applied');
    assert.deepEqual(await orc(w), afterFirst, 'ikinci gönderim kaydı değiştirmemeli'); assert.equal(room(w).ledger.size, 1);
    assert.deepEqual(second.notices, first.notices, 'önceki sonuç bildirimleri döner');
  });
}

test('Regresyon: gerçek (tekrar OLMAYAN) yerel ret → probe "not_applied" döner, ledger\'a/kayda HİÇBİR şey yazılmaz, yerel ret aynen iletilir', async () => {
  const w = makeWorld(); await w.gm().upsertCombatant(mk(), null); const m = w.member();
  w.backend.calls.length = 0;
  const r = await m.routeOutcome({ targetRef: REF, outcome: { ...kinds.condition_add, durationSpec: { kind: 'instant' } }, eventId: 'genuine-reject-01', snapshot: snapshot() });
  assert.equal(r.ok, false); assert.equal(r.code, 'DURATION_INVALID');
  const probes = w.backend.calls.filter(c => c.name === APPLY); assert.equal(probes.length, 1); assert.equal(probes[0].args.p_next_combatant, null);
  assert.equal(room(w).ledger.size, 0); assert.equal(room(w).dedupe.size, 0); assert.equal((await orc(w)).revision, 0);
  // ham probe: hiçbir şey yazmaz
  const raw = await w.backend.rpc(APPLY, { p_room_code: ROOM, p_invite_key: 'inv-A', p_member_id: PLAYER_B, p_event: { ...F.ev('damage', { amount: 1, damageType: 'fire' }, { eventId: 'probe-only-0001', source: { actorId: PLAYER_B, name: 't', itemInstanceId: null, effectId: null } }) }, p_expected_revision: 0, p_next_combatant: null });
  assert.equal(raw.status, 'not_applied'); assert.equal(room(w).ledger.size, 0);
  // geçersiz olay/yanlış hedef için probe gönderilmez (sunucuya gereksiz çağrı yok)
  w.backend.calls.length = 0;
  const bad = await m.routeOutcome({ targetRef: REF, outcome: { kind: 'summon_horde' }, eventId: 'genuine-reject-02', snapshot: snapshot() });
  assert.equal(bad.code, 'OUTCOME_UNSUPPORTED'); assert.equal(w.backend.calls.filter(c => c.name === APPLY).length, 0);
});

test('Regresyon: yetkisiz çağıran probe ile bile bilgi alamaz; SQL metninde probe dalı yazma yapmadan döner', () => {
  const fs = require('fs'), path = require('path');
  const sql = fs.readFileSync(path.join(F.ROOT, 'supabase', 'proposed', 'PROPOSED_NOT_DEPLOYABLE_20261221000000_room_combatants_v1.sql'), 'utf8');
  const probe = sql.slice(sql.indexOf('if p_next_combatant is null then'), sql.indexOf('if v_cur.actor_id is null then return jsonb_build_object(\'status\', \'rejected\', \'code\', \'not_found\''));
  assert.match(probe, /'not_applied'/); assert.ok(!/\b(insert|update|delete)\b/i.test(probe), 'probe dalında yazma olmamalı');
  const apply = sql.indexOf('create or replace function public.dnd_apply_room_combatant_event_v1');
  const authAt = sql.indexOf("raise exception 'dnd_combatant:unauthorized'", apply), probeAt = sql.indexOf('if p_next_combatant is null then', apply);
  assert.ok(authAt > apply && probeAt > authAt, 'apply fonksiyonunda probe dalı yetkilendirmeden SONRA gelir (yetkisiz çağıran probe ile bilgi alamaz)');
  const w = makeWorld();
  return assert.rejects(() => w.backend.rpc(APPLY, { p_room_code: ROOM, p_invite_key: 'yanlis', p_member_id: PLAYER_B, p_event: F.ev('damage', { amount: 1, damageType: 'fire' }, { eventId: 'probe-noauth-01' }), p_expected_revision: 0, p_next_combatant: null }), /unauthorized/);
});
