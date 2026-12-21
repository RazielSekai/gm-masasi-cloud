'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const F = require('./helpers/fixtures.js');
const SV = require('./helpers/schema-validator.js');
const { E, Adapter, mk, ev, clone, deepFreeze, readJson, ORC, ROOM, ROOM_B, PLAYER_A, PLAYER_B, makeWorld, snapshot, combatMemory } = F;

const ORC_ID = ORC.actorId;
const APPLY = 'dnd_apply_room_combatant_event_v1';
const dmg = (amount, source = 'Test Kılıcı') => ({ kind: 'damage', amount, damageType: 'slashing', targetScope: 'selected', source, magical: true });
const REF = { kind: 'combatant', actorId: ORC_ID };
const room = (w, code = ROOM) => w.backend._rooms.get(code);
async function seeded(opts) { const w = makeWorld(opts); const r = await w.gm().upsertCombatant(mk(), null); assert.equal(r.ok, true); return w; }
const orcOf = async (w, id = PLAYER_B, code = ROOM) => (await w.member(id, code).listCombatants()).combatants.find(c => c.actorId === ORC_ID);

// ---------------------------------------------------------------- F. Olay bütünlüğü ve eşzamanlılık
test('#38 [F] eventId olmayan/boş/boşluk olan istek reddedilir; Date.now() ile kimlik ÜRETİLMEZ', async () => {
  for (const id of [undefined, null, '', '   ']) {
    assert.equal(E.applyEvent(mk(), Object.assign(ev('healing', { amount: 1 }), { eventId: id }), {}).code, 'EVENT_ID_REQUIRED', 'engine applyEvent ' + JSON.stringify(id));
    assert.equal(E.applyOutcomeToCombatant(mk(), dmg(3), { eventId: id, gameTimeSeconds: 1, round: 1, roomCode: ROOM }).code, 'EVENT_ID_REQUIRED', 'engine outcome ' + JSON.stringify(id));
  }
  assert.equal(E.applyEvent(mk(), ev('healing', { amount: 1 }, { eventId: 'short' }), {}).code, 'EVENT_INVALID', 'şema eventId ≥ 8 karakter ister');
  const w = await seeded(); w.backend.calls.length = 0;
  const realNow = Date.now; Date.now = () => { throw new Error('Date.now çağrıldı'); };
  try {
    const r = await w.member().routeOutcome({ targetRef: REF, outcome: dmg(3), snapshot: snapshot() });
    assert.equal(r.ok, false); assert.equal(r.code, 'EVENT_ID_REQUIRED');
    assert.equal(w.backend.calls.filter(c => c.name === APPLY).length, 0);
    // actionRunId'den türetilen kimlik kararlıdır (aynı girdi → aynı kimlik)
    const a = E.makeEventId(['item', 'run-1', ORC_ID, 'damage']), b = E.makeEventId(['item', 'run-1', ORC_ID, 'damage']);
    assert.equal(a, b); assert.throws(() => E.makeEventId(['item', '', ORC_ID]), /boş parça/);
  } finally { Date.now = realNow; }
  // sunucu da kısa/boş eventId'yi reddeder
  await assert.rejects(() => w.backend.rpc(APPLY, { p_room_code: ROOM, p_invite_key: 'inv-A', p_member_id: PLAYER_B, p_event: { ...ev('healing', { amount: 1 }, { eventId: 'x', source: { actorId: PLAYER_B, name: 't', itemInstanceId: null, effectId: null } }) }, p_expected_revision: 0, p_next_combatant: mk() }), /invalid_event/);
});

test('#39 [F] Aynı oda + aynı eventId iki kez gelirse etki YALNIZCA bir kez uygulanır; ikincisi önceki sonucu döndürür', async () => {
  const w = await seeded(); const m = w.member();
  const args = { targetRef: REF, outcome: dmg(4), eventId: 'dup-event-0001', snapshot: snapshot() };
  const first = await m.routeOutcome(args); const second = await m.routeOutcome(args);
  assert.equal(first.status, 'applied'); assert.equal(second.status, 'already_applied');
  assert.equal((await orcOf(w)).statBlock.hitPoints.current, 11); assert.equal((await orcOf(w)).revision, 1);
  assert.deepEqual(second.notices, first.notices); assert.equal(room(w).ledger.size, 1);
  // aynı eventId'yi başka içerikle göndermek de etkisizdir (ilk kayıt geçerli)
  const tamper = await m.routeOutcome({ ...args, outcome: dmg(9) });
  assert.equal(tamper.status, 'already_applied'); assert.equal((await orcOf(w)).statBlock.hitPoints.current, 11);
  // actionRunId tabanlı koruma sunucuda da çalışır (farklı eventId, aynı eylem)
  const r1 = await m.routeOutcome({ targetRef: REF, outcome: dmg(2), eventId: 'act-event-0001', actionRunId: 'run-77-aaa', snapshot: snapshot() });
  const r2 = await m.routeOutcome({ targetRef: REF, outcome: dmg(2), eventId: 'act-event-0002', actionRunId: 'run-77-aaa', snapshot: snapshot() });
  assert.equal(r1.status, 'applied'); assert.equal(r2.status, 'already_applied'); assert.equal(r2.code, 'ALREADY_APPLIED_ACTION'); assert.equal((await orcOf(w)).statBlock.hitPoints.current, 9);
});

test('#40 [F] Başka odanın eventId\'si bu odadaki olayı ETKİLEMEZ (ledger oda bazlıdır); roomCode uyuşmazlığı reddedilir', async () => {
  const w = makeWorld();
  await w.gm(ROOM).upsertCombatant(mk(), null); await w.gm(ROOM_B).upsertCombatant(mk(), null);
  const snapA = snapshot(), snapB = snapshot({ roomCode: ROOM_B, players: [{ id: PLAYER_A + '-b', role: 'player', display_name: 'A' }] });
  const a = await w.member(PLAYER_B, ROOM).routeOutcome({ targetRef: REF, outcome: dmg(4), eventId: 'shared-event-id-1', snapshot: snapA });
  const b = await w.member(PLAYER_B + '-b', ROOM_B).routeOutcome({ targetRef: REF, outcome: dmg(6), eventId: 'shared-event-id-1', snapshot: snapB });
  assert.equal(a.status, 'applied'); assert.equal(b.status, 'applied', 'aynı eventId başka odada bağımsız uygulanır');
  assert.equal((await orcOf(w, PLAYER_B, ROOM)).statBlock.hitPoints.current, 11); assert.equal((await orcOf(w, PLAYER_B + '-b', ROOM_B)).statBlock.hitPoints.current, 9);
  // A odasının kimlik bilgileriyle B odasının olayı gönderilemez
  const evil = ev('damage', { amount: 1, damageType: 'fire' }, { eventId: 'cross-room-evt-1', roomCode: ROOM_B, source: { actorId: PLAYER_B, name: 't', itemInstanceId: null, effectId: null } });
  const cur = await orcOf(w);
  const res = await w.backend.rpc(APPLY, { p_room_code: ROOM, p_invite_key: 'inv-A', p_member_id: PLAYER_B, p_event: evil, p_expected_revision: cur.revision, p_next_combatant: cur });
  assert.equal(res.status, 'rejected'); assert.equal(res.code, 'room_mismatch');
});

test('#41 [F] Eski expectedRevision reddedilir (stale_revision); sessiz üzerine yazma YOK; yeniden deneme tükenirse açık hata', async () => {
  const w = await seeded(); const m = w.member();
  const cur0 = await orcOf(w); // revizyon 0
  await m.routeOutcome({ targetRef: REF, outcome: dmg(4), eventId: 'rev-event-0001', snapshot: snapshot() }); // → revizyon 1, Can 11
  const stale = clone(cur0); stale.statBlock.hitPoints.current = 1;
  const raw = await w.backend.rpc(APPLY, { p_room_code: ROOM, p_invite_key: 'inv-A', p_member_id: PLAYER_B, p_event: ev('damage', { amount: 14, damageType: 'slashing' }, { eventId: 'rev-event-0002', source: { actorId: PLAYER_B, name: 't', itemInstanceId: null, effectId: null } }), p_expected_revision: 0, p_next_combatant: stale });
  assert.equal(raw.status, 'stale_revision'); assert.equal(raw.combatant.statBlock.hitPoints.current, 11);
  assert.equal((await orcOf(w)).statBlock.hitPoints.current, 11, 'eski revizyonla yazılan Can=1 uygulanmadı'); assert.equal(room(w).ledger.has('rev-event-0002'), false, 'reddedilen olay ledger\'a yazılmaz');
  // araya giren yazma + maxRetries=0 → STALE_REVISION_EXHAUSTED
  let injected = false;
  const sneaky = async (name, args) => { if (name === APPLY && !injected) { injected = true; await w.member(PLAYER_A).routeOutcome({ targetRef: REF, outcome: dmg(1), eventId: 'inj-event-0001', snapshot: snapshot() }); } return w.backend.rpc(name, args); };
  const strict = Adapter.createAdapter({ engine: E, rpc: sneaky, session: w.sessionFor(PLAYER_B), maxRetries: 0 });
  const r = await strict.routeOutcome({ targetRef: REF, outcome: dmg(2), eventId: 'rev-event-0003', snapshot: snapshot() });
  assert.equal(r.ok, false); assert.equal(r.code, 'STALE_REVISION_EXHAUSTED');
  assert.equal((await orcOf(w)).statBlock.hitPoints.current, 10, 'yalnızca araya giren 1 hasar uygulandı');
  // varsayılan yeniden deneme: aynı eventId ile güvenle tekrar, sonuç kayıpsız
  injected = false; const lenient = Adapter.createAdapter({ engine: E, rpc: sneaky, session: w.sessionFor(PLAYER_B) });
  const ok = await lenient.routeOutcome({ targetRef: REF, outcome: dmg(2), eventId: 'rev-event-0003', snapshot: snapshot() });
  assert.equal(ok.status, 'applied'); assert.equal((await orcOf(w)).statBlock.hitPoints.current, 8);
});

test('#42 [F] Hasar + durum + ledger tek transaction: commit öncesi hata hiçbir şeyi (HP, koşul, ledger, revizyon) değiştirmez; aynı eventId ile güvenle yeniden denenir', async () => {
  const w = await seeded(); const m = w.member();
  w.backend.hooks.failBeforeCommit = true;
  const before = await orcOf(w);
  const outcome = { kind: 'damage_and_condition', amount: 6, damageType: 'poison', condition: 'Zehirlenmiş', durationSeconds: 60, targetScope: 'selected', source: 'Zehirli Hançer', magical: true };
  await assert.rejects(() => m.routeOutcome({ targetRef: REF, outcome, eventId: 'atomic-evt-0001', snapshot: snapshot() }), e => e.code === 'RPC_FAILED' && /simulated_failure/.test(e.message));
  const after = await orcOf(w);
  assert.deepEqual(after, before); assert.equal(room(w).ledger.size, 0); assert.equal(room(w).dedupe.size, 0);
  w.backend.hooks.failBeforeCommit = false;
  const retry = await m.routeOutcome({ targetRef: REF, outcome, eventId: 'atomic-evt-0001', snapshot: snapshot() });
  assert.equal(retry.status, 'applied'); const done = await orcOf(w);
  assert.equal(done.statBlock.hitPoints.current, 9); assert.equal(done.conditions.length, 1); assert.equal(room(w).ledger.size, 1); assert.equal(done.revision, 1, 'hasar+durum TEK revizyon artışı');
});

test('#43 [F] İki eşzamanlı farklı hasar olayı kilit/revizyon ile kayıpsız birikir', async () => {
  const w = await seeded({ backend: { latencyTicks: 3 } });
  const a = w.member(PLAYER_A), b = w.member(PLAYER_B);
  const [ra, rb] = await Promise.all([
    a.routeOutcome({ targetRef: REF, outcome: dmg(4, 'A'), eventId: 'conc-evt-0001', snapshot: snapshot() }),
    b.routeOutcome({ targetRef: REF, outcome: dmg(5, 'B'), eventId: 'conc-evt-0002', snapshot: snapshot() })
  ]);
  assert.equal(ra.status, 'applied'); assert.equal(rb.status, 'applied');
  assert.ok(Math.max(ra.attempts, rb.attempts) >= 2, 'biri stale_revision alıp yeniden denemeli');
  const o = await orcOf(w); assert.equal(o.statBlock.hitPoints.current, 6); assert.equal(o.revision, 2); assert.equal(room(w).ledger.size, 2);
  // 6 eşzamanlı olay, 3 deneme sınırı yetmeyebilir ama kayıp OLMAZ: ya uygulanır ya açık hata
  const w2 = await seeded({ backend: { latencyTicks: 2 } });
  const results = await Promise.all(Array.from({ length: 6 }, (_, i) => w2.member(i % 2 ? PLAYER_A : PLAYER_B, ROOM, { maxRetries: 8 }).routeOutcome({ targetRef: REF, outcome: dmg(1), eventId: 'many-evt-000' + i, snapshot: snapshot() })));
  const applied = results.filter(r => r.status === 'applied').length;
  assert.equal(applied, 6); assert.equal((await orcOf(w2)).statBlock.hitPoints.current, 9);
});

// ---------------------------------------------------------------- G. Savaş sırası ve güvenlik
test('#44 [G] gm_memory.combat TEK otoritedir: adapter yalnızca okur, hiçbir snapshot/savaş verisini değiştirmez, savaş yazan RPC çağırmaz', async () => {
  const w = await seeded(); const gm = w.gm();
  const combat = combatMemory([{ actorId: PLAYER_A, actorName: 'Aylin', actorType: 'player' }, { actorId: ORC_ID, actorName: 'Ork Akıncı 1' }]);
  const prev = deepFreeze(snapshot({ gm_memory: { game_time_seconds: 420, combat } }));
  const next = deepFreeze(snapshot({ gm_memory: { game_time_seconds: 426, combat: { ...combat, turnIndex: 1, currentActorId: ORC_ID, turnId: 'savas-a1b2c3-t2' } } }));
  const before = JSON.stringify([prev, next]);
  w.backend.calls.length = 0;
  const summary = await gm.dispatchClockEvents({ previousSnapshot: prev, nextSnapshot: next });
  assert.equal(JSON.stringify([prev, next]), before, 'snapshot değişmedi (dondurulmuş olduğu için yazma olsaydı hata verirdi)');
  assert.ok(summary.planned >= 2);
  const allowed = new Set(Object.values(Adapter.RPC));
  for (const c of w.backend.calls) assert.ok(allowed.has(c.name), 'izinli RPC dışı çağrı: ' + c.name);
  assert.ok(!w.backend.calls.some(c => /gm_update|gm_memory|memory/.test(c.name)), 'gm_memory/combat yazan RPC çağrılmadı');
  const link = Adapter.linkCombatOrder(Adapter.readClockContext(next).combat, (await gm.listCombatants()).combatants);
  assert.equal(link.linked.length, 1);
});

test('#45 [G] Savaşçı kaydında round/turnIndex/currentActorId/turnId/initiative için ALTERNATİF kaynak yoktur (şema, motor ve sunucu)', () => {
  const FORBIDDEN = ['round', 'turnIndex', 'currentActorId', 'currentActorName', 'turnId', 'initiative', 'initiativeRoll', 'initiativeModifier', 'initiativeTotal', 'order', 'combat'];
  const schemaKeys = new Set(); const walk = n => { if (n && typeof n === 'object') { if (n.properties) Object.keys(n.properties).forEach(k => schemaKeys.add(k)); Object.values(n).forEach(walk); } };
  walk(readJson('schemas/combatant.v1.schema.json'));
  for (const k of FORBIDDEN) assert.equal(schemaKeys.has(k), false, 'combatant şemasında ' + k + ' alanı olmamalı');
  const backend = F.createBackend();
  for (const k of FORBIDDEN) {
    for (const where of ['top', 'statBlock', 'metadata', 'lifecycle']) {
      const r = clone(ORC); if (where === 'top') r[k] = 1; else r[where][k] = 1;
      assert.equal(E.validateCombatant(r).valid, false, where + '.' + k);
      if (where === 'top') assert.ok(backend.coreValidateCombatant(r), 'sunucu çekirdeği ' + k);
    }
  }
});

test('#46 [G] Combatant oluşturma/stat bloğu/disposition/farkındalık değişikliği YALNIZCA GM anahtarıyla; üye bunu olay yoluyla da yapamaz', async () => {
  const w = await seeded(); const member = w.member(PLAYER_B);
  await assert.rejects(() => member.upsertCombatant(mk({ actorId: 'npc:sneaky-01' }), null), e => e.code === 'GM_KEY_REQUIRED');
  await assert.rejects(() => member.removeCombatant(ORC_ID, 0), e => e.code === 'GM_KEY_REQUIRED');
  const up = { p_room_code: ROOM, p_combatant: mk({ actorId: 'npc:sneaky-01' }), p_expected_revision: null };
  await assert.rejects(() => w.backend.rpc('dnd_upsert_room_combatant_v1', { ...up, p_invite_key: 'inv-A', p_member_id: PLAYER_B }), /unauthorized/);
  await assert.rejects(() => w.backend.rpc('dnd_upsert_room_combatant_v1', { ...up, p_gm_key: 'yanlis-gm' }), /unauthorized/);
  await assert.rejects(() => w.backend.rpc('dnd_upsert_room_combatant_v1', { ...up, p_gm_key: 'gm-B' }), /unauthorized/, 'başka odanın GM anahtarı geçmez');
  // üye olay yoluyla stat bloğu / disposition / farkındalık / savunma değiştirmeye çalışır
  const cur = await orcOf(w); const e = id => ev('damage', { amount: 1, damageType: 'fire' }, { eventId: id, source: { actorId: PLAYER_B, name: 't', itemInstanceId: null, effectId: null } });
  const tamper = async (fn, id) => { const next = clone(cur); fn(next); next.statBlock.hitPoints.current = 14; return w.backend.rpc(APPLY, { p_room_code: ROOM, p_invite_key: 'inv-A', p_member_id: PLAYER_B, p_event: e(id), p_expected_revision: cur.revision, p_next_combatant: next }); };
  for (const [label, fn] of [['AC', n => { n.statBlock.armorClass = 30; }], ['maksimum Can', n => { n.statBlock.hitPoints.maximum = 999; }], ['disposition', n => { n.disposition = 'friendly'; }], ['awareOfParty', n => { n.awareOfParty = false; }], ['bağışıklık', n => { n.defenses.damageImmunities = ['fire']; }], ['ad', n => { n.name = 'Hile'; }], ['yetenek', n => { n.statBlock.abilityScores.str = 30; }], ['sıfır Can politikası', n => { n.lifecycle.zeroHpPolicy = n.lifecycle.zeroHpPolicy === 'manual' ? 'dead' : 'manual'; }]]) {
    const r = await tamper(fn, 'tamper-evt-' + label.length + label.charCodeAt(0));
    assert.equal(r.status, 'rejected', label); assert.equal(r.code, 'static_fields_changed', label);
  }
  assert.deepEqual(await orcOf(w), cur);
  // HP yönü: hasar olayı ile iyileşme, iyileştirme olayı ile hasar gizlenemez
  const heal = clone(cur); heal.statBlock.hitPoints.current = 15;
  const hp1 = await w.backend.rpc(APPLY, { p_room_code: ROOM, p_invite_key: 'inv-A', p_member_id: PLAYER_B, p_event: e('dir-evt-0001'), p_expected_revision: 0, p_next_combatant: Object.assign(clone(cur), { statBlock: Object.assign(clone(cur.statBlock), { hitPoints: { current: 15, maximum: 15, temporary: 5 } }) }) });
  assert.equal(hp1.code, 'delta_inconsistent');
  // başka üye adına olay gönderilemez
  const spoof = await w.backend.rpc(APPLY, { p_room_code: ROOM, p_invite_key: 'inv-A', p_member_id: PLAYER_B, p_event: ev('damage', { amount: 1, damageType: 'fire' }, { eventId: 'spoof-evt-0001', source: { actorId: PLAYER_A, name: 't', itemInstanceId: null, effectId: null } }), p_expected_revision: 0, p_next_combatant: Object.assign(clone(cur), { statBlock: Object.assign(clone(cur.statBlock), { hitPoints: { current: 14, maximum: 15, temporary: 0 } }) }) });
  assert.equal(spoof.code, 'source_mismatch'); void heal;
});

test('#47 [G] Oda üyesi yalnızca yetkilendirilmiş mekanik olayı uygulayabilir; başka odaya/yetkisiz okumaya erişemez', async () => {
  const w = await seeded(); const member = w.member(PLAYER_B);
  // GM'e özgü olay türleri üyeyle gönderilemez (adapter ve sunucu)
  const turn = ev('turn_ended', { actorId: PLAYER_A }, { eventId: 'gm-only-evt-01' });
  await assert.rejects(() => member.applyEvent({ actorId: ORC_ID, event: turn }), e => e.code === 'GM_KEY_REQUIRED');
  const cur = await orcOf(w);
  const raw = await w.backend.rpc(APPLY, { p_room_code: ROOM, p_invite_key: 'inv-A', p_member_id: PLAYER_B, p_event: { ...turn, source: { actorId: PLAYER_B, name: 't', itemInstanceId: null, effectId: null } }, p_expected_revision: 0, p_next_combatant: cur });
  assert.equal(raw.status, 'rejected'); assert.equal(raw.code, 'event_not_allowed');
  // GM anahtarı ile aynı olay kabul edilir
  const viaGm = await w.gm().applyEvent({ actorId: ORC_ID, event: turn });
  assert.ok(['no_change', 'applied'].includes(viaGm.status), viaGm.status + ' ' + viaGm.code);
  // yetkisiz okuma/yanlış anahtar/yanlış üye/başka oda
  const get = (o) => w.backend.rpc('dnd_get_room_combatants_v1', { p_room_code: ROOM, ...o });
  await assert.rejects(() => get({ p_invite_key: 'yanlis', p_member_id: PLAYER_B }), /unauthorized/);
  await assert.rejects(() => get({ p_invite_key: 'inv-A', p_member_id: 'oda-disi-uye' }), /unauthorized/);
  await assert.rejects(() => get({ p_invite_key: 'inv-B', p_member_id: PLAYER_B }), /unauthorized/);
  await assert.rejects(() => w.backend.rpc('dnd_get_room_combatants_v1', { p_room_code: 'YOKODA', p_invite_key: 'inv-A', p_member_id: PLAYER_B }), /unauthorized/, 'oda yokluğu yetkisizlikten ayırt edilemez (sızıntı yok)');
  await assert.rejects(() => w.backend.rpc(APPLY, { p_room_code: ROOM, p_event: ev('damage', { amount: 1, damageType: 'fire' }, { eventId: 'noauth-evt-01' }), p_expected_revision: 0, p_next_combatant: cur }), /unauthorized/);
  // üye izinli türlerden herhangi birini uygulayabilir (eşya sonucu)
  assert.equal((await member.routeOutcome({ targetRef: REF, outcome: dmg(1), eventId: 'allowed-evt-0001', snapshot: snapshot() })).status, 'applied');
});

test('#49 [G] Savaşçı eklemek TEK BAŞINA savaşı başlatmaz; savaş başlatma kuralı partiden haberdar + düşman NPC ister', async () => {
  const w = makeWorld(); const gm = w.gm();
  const snap = deepFreeze(snapshot({ gm_memory: { game_time_seconds: 0, combat: null } }));
  w.backend.calls.length = 0;
  await gm.upsertCombatant(mk({ disposition: 'hostile', awareOfParty: true }), null);
  assert.deepEqual(w.backend.calls.map(c => c.name), ['dnd_upsert_room_combatant_v1'], 'ekleme yalnızca savaşçı RPC\'sini çağırır; savaş durumu yazılmaz');
  assert.equal(Adapter.readClockContext(snap).combat.active, false);
  const p = { actorId: PLAYER_A, actorName: 'Aylin', actorType: 'player', awareOfParty: true, hostileToParty: false };
  const rules = (...npcs) => Adapter.checkCombatStartRules([p, ...npcs.map(Adapter.proposeOrderEntry)]);
  assert.equal(rules(mk({ disposition: 'neutral', awareOfParty: true })).ok, false);
  assert.equal(rules(mk({ disposition: 'friendly', awareOfParty: true })).ok, false);
  assert.equal(rules(mk({ disposition: 'hostile', awareOfParty: false })).ok, false);
  assert.equal(rules(mk({ disposition: 'hostile', awareOfParty: true })).ok, true);
  assert.match(rules(mk({ disposition: 'neutral', awareOfParty: true })).errors.join(' '), /haberdar ve düşmanca davranan en az bir NPC/);
});

test('#50 [G] Savaş sırası en çok 24 aktör: 25. aktör kural ihlalidir; sırada olmayan pasif NPC otomatik girişimci olmaz', async () => {
  const mkEntry = i => ({ actorId: 'npc:orc-' + String(i).padStart(2, '0'), actorName: 'Ork ' + i, actorType: 'npc', awareOfParty: true, hostileToParty: true });
  assert.equal(Adapter.checkCombatStartRules(Array.from({ length: 24 }, (_, i) => mkEntry(i + 1))).ok, true);
  const over = Adapter.checkCombatStartRules(Array.from({ length: 25 }, (_, i) => mkEntry(i + 1)));
  assert.equal(over.ok, false); assert.match(over.errors.join(' '), /2–24/);
  assert.equal(Adapter.checkCombatStartRules([mkEntry(1)]).ok, false, 'tek aktör savaş sayılmaz');
  // gm_memory.combat 30 giriş içerse bile A16.15 gibi 24'te kesilir
  const big = Adapter.normalizeCombatLite(combatMemory(Array.from({ length: 30 }, (_, i) => mkEntry(i + 1))));
  assert.equal(big.order.length, 24);
  // 30 savaşçı kayıtlı, sırada 3 aktör: kalan 27'si "sırada değil" olarak raporlanır, sıraya EKLENMEZ
  const w = makeWorld(); const gm = w.gm();
  for (let i = 1; i <= 30; i++) assert.equal((await gm.upsertCombatant(mk({ actorId: mkEntry(i).actorId, name: 'Ork ' + i }), null)).ok, true);
  const order = Adapter.normalizeCombatLite(combatMemory([mkEntry(1), mkEntry(2), { actorId: PLAYER_A, actorName: 'Aylin', actorType: 'player' }]));
  const link = Adapter.linkCombatOrder(order, (await gm.listCombatants()).combatants);
  assert.equal(link.linked.length, 2); assert.equal(link.combatantsNotInOrder.length, 28);
  assert.equal(w.backend.calls.filter(c => !/combatant/.test(c.name)).length, 0);
  // haberdar olmayan NPC sıraya konamaz
  const unaware = { ...mkEntry(5), awareOfParty: false };
  assert.match(Adapter.checkCombatStartRules([unaware, mkEntry(6), { actorId: PLAYER_A, actorName: 'A', actorType: 'player', awareOfParty: true, hostileToParty: false }]).errors.join(' '), /haberdar değil/);
});

test('Ek [G] Saat olayları: aynı snapshot farkı her istemcide AYNI eventId\'leri üretir ve çok istemcili tekrar ledger ile engellenir; bekleyen kurtarmalar çağırana döner', async () => {
  const w = await seeded(); const gm = w.gm(); const gm2 = w.gm();
  // Orc'a iki durum: (1) kurtarmayla biten korku (süre elle), (2) Orc'un tur sonunda biten sersemlik
  await w.member(PLAYER_A).routeOutcome({ targetRef: REF, eventId: 'clk-cond-evt-01', snapshot: snapshot(), outcome: { kind: 'condition_add', condition: 'Korkmuş', durationSpec: { kind: 'manual' }, saveToEnd: { ability: 'wis', dc: 13, timing: 'turn_end', repeat: true, endsOnSuccess: true }, targetScope: 'selected', source: 'Korkutucu Çığlık' } });
  await w.member(PLAYER_A).routeOutcome({ targetRef: REF, eventId: 'clk-cond-evt-02', snapshot: snapshot(), outcome: { kind: 'condition_add', condition: 'Sersemlemiş', durationSpec: { kind: 'until_event', endEvent: 'turn_ended', endActorId: ORC_ID }, targetScope: 'selected', source: 'Sersemletici Vuruş' } });
  const combat = combatMemory([{ actorId: PLAYER_A, actorName: 'Aylin', actorType: 'player' }, { actorId: ORC_ID, actorName: 'Ork Akıncı 1' }]);
  const t1 = deepFreeze(snapshot({ gm_memory: { game_time_seconds: 420, combat: { ...combat, turnIndex: 1, currentActorId: ORC_ID, turnId: 'savas-t-orc' } } }));
  const t2 = deepFreeze(snapshot({ gm_memory: { game_time_seconds: 426, combat: { ...combat, turnIndex: 0, currentActorId: PLAYER_A, turnId: 'savas-t-a', round: 3 } } }));
  const list = (await gm.listCombatants()).combatants;
  const p1 = Adapter.buildClockEventPlan(Adapter.readClockContext(t1), Adapter.readClockContext(t2), list, ROOM), p2 = Adapter.buildClockEventPlan(Adapter.readClockContext(t1), Adapter.readClockContext(t2), list, ROOM);
  assert.deepEqual(p1.map(x => x.event.eventId), p2.map(x => x.event.eventId)); assert.ok(p1.every(x => x.event.eventId.length <= 140 && SV.compile(readJson('schemas/combatant-event.v1.schema.json'))(x.event).valid), 'plan olayları şemaya uygun');
  assert.deepEqual(p1.map(x => x.event.eventType), ['turn_ended', 'time_advanced', 'round_started', 'turn_started']);
  const s1 = await gm.dispatchClockEvents({ previousSnapshot: t1, nextSnapshot: t2 });
  assert.equal(s1.rejected.length, 0, JSON.stringify(s1.rejected)); assert.equal(s1.pendingSaves.length, 1); assert.equal(s1.pendingSaves[0].ability, 'wis'); assert.equal(s1.pendingSaves[0].targetActorId, ORC_ID);
  // ikinci istemci aynı farkı işler: yeni yazma olmaz
  const revBefore = (await orcOf(w)).revision;
  const s2 = await gm2.dispatchClockEvents({ previousSnapshot: t1, nextSnapshot: t2 });
  assert.equal(s2.rejected.length, 0); assert.equal((await orcOf(w)).revision, revBefore);
  // Orc'un turu bitti: sersemlik (turn_ended + endActorId=Orc) sona erdi; korku kurtarma bekliyor ve DURUYOR
  assert.deepEqual((await orcOf(w)).conditions.map(c => c.conditionId), ['frightened']);
});
