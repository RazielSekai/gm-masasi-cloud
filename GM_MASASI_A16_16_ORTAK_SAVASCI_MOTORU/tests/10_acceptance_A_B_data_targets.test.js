'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const path = require('path');
const F = require('./helpers/fixtures.js');
const SV = require('./helpers/schema-validator.js');
const { E, Adapter, mk, clone, deepFreeze, readJson, ORC, ROOM, ROOM_B, PLAYER_A, PLAYER_B, makeWorld, snapshot, combatMemory, ROOT } = F;

const combatantSchema = readJson('schemas/combatant.v1.schema.json');
const eventSchema = readJson('schemas/combatant-event.v1.schema.json');
const validateSchema = SV.compile(combatantSchema);
const validateEventSchema = SV.compile(eventSchema);

// ---------------------------------------------------------------- A. Veri modeli ve kimlik
test('#01 [A] Geçerli npc:orc-raider-01 kaydı hem şema hem motor doğrulamasından geçer; örnek olaylar da geçerli', () => {
  assert.deepEqual(SV.lintSchema(combatantSchema), []); assert.deepEqual(SV.lintSchema(eventSchema), []);
  assert.equal(validateSchema(ORC).valid, true); assert.equal(E.validateCombatant(ORC).valid, true);
  const events = readJson('examples/combatant-events.examples.json').examples;
  assert.ok(events.length >= 3);
  for (const e of events) { assert.equal(validateEventSchema(e).valid, true, e.eventType); assert.equal(E.validateEvent(e).valid, true, e.eventType); }
  // kurucu yalnızca açık veriyle geçerli kayıt üretir
  const built = E.createCombatantRecord({ actorId: 'npc:goblin-scout-01', name: 'Goblin Gözcü', entityKind: 'monster', disposition: 'hostile', awareOfParty: true, statBlock: { armorClass: 13, hitPoints: { maximum: 7 }, abilityScores: { str: 8, dex: 14, con: 10, int: 10, wis: 8, cha: 8 } }, lifecycle: { zeroHpPolicy: 'dead' } });
  assert.equal(built.ok, true, JSON.stringify(built.errors)); assert.equal(validateSchema(built.combatant).valid, true);
  assert.equal(built.combatant.statBlock.hitPoints.current, 7); assert.equal(built.combatant.revision, 0);
});

test('#02 [A] Aynı odada npc:orc-raider-01 ve npc:orc-raider-02 birlikte bulunabilir', async () => {
  const w = makeWorld(); const gm = w.gm();
  assert.equal((await gm.upsertCombatant(mk({ actorId: 'npc:orc-raider-01' }), null)).ok, true);
  assert.equal((await gm.upsertCombatant(mk({ actorId: 'npc:orc-raider-02', name: 'Ork Akıncı 2' }), null)).ok, true);
  const list = (await w.member().listCombatants()).combatants;
  assert.deepEqual(list.map(c => c.actorId), ['npc:orc-raider-01', 'npc:orc-raider-02']);
});

test('#03 [A] Aynı odada aynı actorId ikinci kez eklenemez', async () => {
  const w = makeWorld(); const gm = w.gm();
  assert.equal((await gm.upsertCombatant(mk(), null)).ok, true);
  const dup = await gm.upsertCombatant(mk({ name: 'Kopya' }), null);
  assert.equal(dup.ok, false); assert.equal(dup.code, 'ACTOR_EXISTS');
  assert.equal((await w.member().listCombatants()).combatants.length, 1); assert.equal((await w.member().listCombatants()).combatants[0].name, 'Ork Akıncı 1');
});

test('#04 [A] Aynı actorId başka odada çakışmaz; odalar tam izole (Can/revizyon bağımsız)', async () => {
  const w = makeWorld();
  assert.equal((await w.gm(ROOM).upsertCombatant(mk(), null)).ok, true);
  assert.equal((await w.gm(ROOM_B).upsertCombatant(mk({ hp: { current: 9, maximum: 15, temporary: 0 } }), null)).ok, true);
  const a = (await w.member(PLAYER_B, ROOM).listCombatants()).combatants, b = (await w.member(PLAYER_B + '-b', ROOM_B).listCombatants()).combatants;
  assert.equal(a.length, 1); assert.equal(b.length, 1);
  assert.equal(a[0].statBlock.hitPoints.current, 15); assert.equal(b[0].statBlock.hitPoints.current, 9);
  // B odasındaki bir değişiklik A'yı etkilemez
  const upd = clone(b[0]); upd.statBlock.hitPoints.current = 3;
  assert.equal((await w.gm(ROOM_B).upsertCombatant(upd, 0)).revision, 1);
  assert.equal((await w.member(PLAYER_B, ROOM).listCombatants()).combatants[0].revision, 0);
});

test('#05 [A] Geçersiz kayıtlar reddedilir (şema + motor); şemanın ifade edemediği alanlar arası kurallar motor tarafından yakalanır', () => {
  const m = (fn) => { const r = clone(ORC); fn(r); return r; };
  const cases = [
    ['npc: öneki yok', m(r => { r.actorId = 'orc-raider-01'; })], ['boş slug', m(r => { r.actorId = 'npc:'; })], ['tek karakterlik slug', m(r => { r.actorId = 'npc:a'; })],
    ['büyük harf', m(r => { r.actorId = 'npc:Orc-Raider'; })], ['boşluklu slug', m(r => { r.actorId = 'npc:orc raider'; })], ['çok uzun slug', m(r => { r.actorId = 'npc:' + 'a'.repeat(80); })],
    ['boş ad', m(r => { r.name = ''; })], ['101 karakter ad', m(r => { r.name = 'x'.repeat(101); })],
    ['maksimum Can 0', m(r => { r.statBlock.hitPoints.maximum = 0; })], ['maksimum Can negatif', m(r => { r.statBlock.hitPoints.maximum = -3; })],
    ['Can negatif', m(r => { r.statBlock.hitPoints.current = -1; })], ['geçici Can negatif', m(r => { r.statBlock.hitPoints.temporary = -1; })],
    ['yetenek puanı 0', m(r => { r.statBlock.abilityScores.str = 0; })], ['yetenek puanı 31', m(r => { r.statBlock.abilityScores.dex = 31; })],
    ['yetenek puanı ondalık', m(r => { r.statBlock.abilityScores.con = 10.5; })], ['yetenek puanı metin', m(r => { r.statBlock.abilityScores.int = '10'; })],
    ['negatif AC', m(r => { r.statBlock.armorClass = -1; })], ['AC 41', m(r => { r.statBlock.armorClass = 41; })],
    ['bozuk koşul: id yok', m(r => { r.conditions = [{ conditionId: 'poisoned' }]; })],
    ['bozuk koşul: bilinmeyen tür', m(r => { r.conditions = [{ id: 'c1', conditionId: 'sleepy', source: { actorId: null, name: 'x', itemInstanceId: null, effectId: null, eventId: null }, appliedAtGameTimeSeconds: 0, appliedAtRound: null, duration: { kind: 'manual', amount: null, unit: null, endEvent: null, endActorId: null, endTiming: null, expiresAtGameTimeSeconds: null }, saveToEnd: null }]; })],
    ['bozuk koşul: süre türü', m(r => { r.conditions = [{ id: 'c1', conditionId: 'poisoned', source: { actorId: null, name: 'x', itemInstanceId: null, effectId: null, eventId: null }, appliedAtGameTimeSeconds: 0, appliedAtRound: null, duration: { kind: 'forever', amount: null, unit: null, endEvent: null, endActorId: null, endTiming: null, expiresAtGameTimeSeconds: null }, saveToEnd: null }]; })],
    ['bozuk koşul: kaynakta eventId yok', m(r => { r.conditions = [{ id: 'c1', conditionId: 'poisoned', source: { actorId: null, name: 'x', itemInstanceId: null, effectId: null }, appliedAtGameTimeSeconds: 0, appliedAtRound: null, duration: { kind: 'manual', amount: null, unit: null, endEvent: null, endActorId: null, endTiming: null, expiresAtGameTimeSeconds: null }, saveToEnd: null }]; })],
    ['tanımsız üst düzey alan', m(r => { r.hp = 5; })], ['negatif revizyon', m(r => { r.revision = -1; })],
    ['disposition geçersiz', m(r => { r.disposition = 'enemy'; })], ['awareOfParty metin', m(r => { r.awareOfParty = 'yes'; })]
  ];
  for (const [label, rec] of cases) {
    assert.equal(validateSchema(rec).valid, false, 'şema reddetmeli: ' + label);
    assert.equal(E.validateCombatant(rec).valid, false, 'motor reddetmeli: ' + label);
  }
  // alanlar arası kural: current > maximum — JSON Schema ifade edemez; motor ve sunucu çekirdeği yakalar
  const over = m(r => { r.statBlock.hitPoints.current = 16; });
  assert.equal(validateSchema(over).valid, true, '(belgelenen şema sınırı) şema alanlar arası kuralı ifade edemez');
  assert.equal(E.validateCombatant(over).valid, false); assert.ok(F.createBackend().coreValidateCombatant(over));
  // yinelenen koşul/etki kimliği motorda reddedilir
  const dupC = clone(ORC); const cond = { id: 'dup', conditionId: 'prone', displayName: 'Yere Serilmiş', source: { actorId: null, name: 'x', itemInstanceId: null, effectId: null, eventId: null }, appliedAtGameTimeSeconds: 0, appliedAtRound: null, duration: { kind: 'manual', amount: null, unit: null, endEvent: null, endActorId: null, endTiming: null, expiresAtGameTimeSeconds: null }, saveToEnd: null };
  dupC.conditions = [cond, cond]; assert.equal(E.validateCombatant(dupC).valid, false);
  // kurucu eksik stat verisini UYDURMAZ
  const noStats = E.createCombatantRecord({ actorId: 'npc:ghost-01', name: 'Hayalet', entityKind: 'monster', disposition: 'hostile', awareOfParty: true });
  assert.equal(noStats.ok, false); assert.match(noStats.errors.join(' '), /armorClass/); assert.match(noStats.errors.join(' '), /abilityScores/); assert.match(noStats.errors.join(' '), /maximum/);
});

test('#06 [A] gm_memory.npcs içindeki lore NPC otomatik savaşçıya dönüşmez; stat bloğu olmadan kayıt oluşturulamaz', async () => {
  const lore = { id: 'kapi-bekcisi', name: 'Kapı Bekçisi', role: 'Muhafız', note: 'Köy kapısında nöbet tutar.' };
  const r = E.createCombatantRecord({ actorId: 'npc:kapi-bekcisi', name: lore.name, entityKind: 'npc', disposition: 'neutral', awareOfParty: false });
  assert.equal(r.ok, false);
  const w = makeWorld();
  const snap = snapshot({ gm_memory: { game_time_seconds: 0, npcs: [lore], combat: combatMemory([{ actorId: 'npc:kapi-bekcisi', actorName: lore.name }, { actorId: PLAYER_A, actorName: 'Aylin', actorType: 'player' }]) } });
  assert.deepEqual((await w.member().listCombatants()).combatants, []);
  const link = Adapter.linkCombatOrder(Adapter.readClockContext(snap).combat, []);
  assert.deepEqual(link.unlinkedNpcEntries, ['npc:kapi-bekcisi'], 'sırada olup savaşçı kaydı olmayan NPC yalnızca raporlanır');
  assert.equal(w.backend.calls.filter(c => c.name !== 'dnd_get_room_combatants_v1').length, 0, 'okuma dışında hiçbir yazma çağrısı yok');
});

test('#07 [A] hostile/aware bilgisi açık veriden gelir; isim veya çağrışımdan "düşman" varsayılmaz', () => {
  const missing = E.createCombatantRecord({ actorId: 'npc:goblin-01', name: 'Düşman Goblin', entityKind: 'monster', awareOfParty: true, statBlock: ORC.statBlock });
  assert.equal(missing.ok, false); assert.match(missing.errors.join(' '), /disposition/);
  const noAware = E.createCombatantRecord({ actorId: 'npc:goblin-01', name: 'Goblin', entityKind: 'monster', disposition: 'hostile', statBlock: ORC.statBlock });
  assert.equal(noAware.ok, false); assert.match(noAware.errors.join(' '), /awareOfParty/);
  const neutral = mk({ name: 'Düşman Orc Savaşçısı (ismi yanıltıcı)', disposition: 'neutral', awareOfParty: true });
  assert.deepEqual(Adapter.proposeOrderEntry(neutral), { actorId: ORC.actorId, actorName: 'Düşman Orc Savaşçısı (ismi yanıltıcı)', actorType: 'npc', awareOfParty: true, hostileToParty: false });
  const hostileUnaware = mk({ disposition: 'hostile', awareOfParty: false });
  assert.equal(Adapter.proposeOrderEntry(hostileUnaware).hostileToParty, true); assert.equal(Adapter.proposeOrderEntry(hostileUnaware).awareOfParty, false);
  assert.equal(Adapter.checkCombatStartRules([Adapter.proposeOrderEntry(hostileUnaware), { actorId: PLAYER_A, actorName: 'A', actorType: 'player', awareOfParty: true, hostileToParty: false }]).ok, false);
});

test('#08 [A] actorId savaş sırasındaki girişle bire bir bağlanır; initiative savaşçı kaydına KOPYALANMAZ', () => {
  const order = combatMemory([{ actorId: PLAYER_A, actorName: 'Aylin', actorType: 'player' }, { actorId: ORC.actorId, actorName: 'Ork Akıncı 1', initiativeTotal: 14 }, { actorId: 'npc:orc-raider-02', actorName: 'Ork Akıncı 2', initiativeTotal: 9 }]);
  const combat = Adapter.normalizeCombatLite(order);
  const link = Adapter.linkCombatOrder(combat, [mk(), mk({ actorId: 'npc:orc-raider-03', name: 'Ork 3' })]);
  assert.deepEqual(link.linked.map(l => l.actorId), [ORC.actorId]); assert.deepEqual(link.unlinkedNpcEntries, ['npc:orc-raider-02']); assert.deepEqual(link.combatantsNotInOrder, ['npc:orc-raider-03']);
  assert.equal(link.linked[0].entry.initiativeTotal, 14, 'initiative yalnızca gm_memory.combat içinde');
  assert.ok(!Object.keys(Adapter.proposeOrderEntry(mk())).some(k => /initiative/i.test(k)));
  for (const key of ['initiativeTotal', 'initiativeRoll', 'initiativeModifier', 'initiative']) {
    const r = clone(ORC); r[key] = 12; assert.equal(E.validateCombatant(r).valid, false, key + ' kayıtta bulunamaz'); assert.equal(validateSchema(r).valid, false);
  }
  // sıradaki yinelenen actorId savaş başlatmayı engeller
  const dupOrder = [{ actorId: ORC.actorId, actorName: 'A', actorType: 'npc', awareOfParty: true, hostileToParty: true }, { actorId: ORC.actorId, actorName: 'B', actorType: 'npc', awareOfParty: true, hostileToParty: true }];
  assert.match(Adapter.checkCombatStartRules(dupOrder).errors.join(' '), /Tekrarlanan aktör/);
  // eşleme uyuşmazlığı (sıradaki hostile bayrağı ≠ kayıttaki disposition) raporlanır, sessizce düzeltilmez
  const mismatched = Adapter.linkCombatOrder(Adapter.normalizeCombatLite(combatMemory([{ actorId: ORC.actorId, actorName: 'x', hostileToParty: false }, { actorId: PLAYER_A, actorName: 'A', actorType: 'player' }])), [mk()]);
  assert.deepEqual(mismatched.mismatches, [{ actorId: ORC.actorId, field: 'hostileToParty', order: false, combatant: true }]);
});

// ---------------------------------------------------------------- B. Hedef çözümleme
test('#09 [B] Oyuncu hedefi odadaki gerçek oyuncu UUID\'siyle çözülür; kayıt savaşçı tablosuna kopyalanmaz, oyuncu kaydına yazılmaz', async () => {
  const w = makeWorld(); const member = w.member(PLAYER_B);
  const snap = deepFreeze(snapshot());
  const r = Adapter.resolveTargetRef({ kind: 'player', playerId: PLAYER_A }, { snapshot: snap, combatants: [] });
  assert.equal(r.ok, true); assert.equal(r.kind, 'player'); assert.equal(r.player.display_name, 'Aylin');
  const routed = await member.routeOutcome({ targetRef: { kind: 'player', playerId: PLAYER_A }, outcome: { kind: 'healing', amount: 5, targetScope: 'self', source: 'X' }, actionRunId: 'run-player-1', snapshot: snap });
  assert.equal(routed.route, 'player'); assert.equal(routed.applied, false);
  assert.deepEqual(w.backend.calls.map(c => c.name), [], 'oyuncu hedefi için hiçbir RPC çağrılmadı (oyuncu kaydı A16.15 akışında)');
  // GM rolündeki üye oyuncu hedefi değildir
  const gmish = snapshot({ players: [{ id: 'gm-1', role: 'gm', display_name: 'GM' }] });
  assert.equal(Adapter.resolveTargetRef({ kind: 'player', playerId: 'gm-1' }, { snapshot: gmish, combatants: [] }).code, 'TARGET_NOT_FOUND');
});

test('#10 [B] Savaşçı hedefi yalnızca AYNI odada çözülür', async () => {
  const w = makeWorld();
  await w.gm(ROOM).upsertCombatant(mk({ actorId: 'npc:orc-raider-01' }), null);
  await w.gm(ROOM_B).upsertCombatant(mk({ actorId: 'npc:only-in-room-b' }), null);
  const a = w.member(PLAYER_B, ROOM);
  assert.equal((await a.resolveTarget({ kind: 'combatant', actorId: 'npc:orc-raider-01' }, snapshot())).ok, true);
  const cross = await a.resolveTarget({ kind: 'combatant', actorId: 'npc:only-in-room-b' }, snapshot());
  assert.equal(cross.ok, false); assert.equal(cross.code, 'TARGET_NOT_FOUND');
  // yanıt başka odaya aitse adapter reddeder
  const evil = F.Adapter.createAdapter({ engine: E, rpc: async () => ({ room_code: ROOM_B, combatants: [mk({ actorId: 'npc:only-in-room-b' })] }), session: w.sessionFor(PLAYER_B, false, ROOM) });
  await assert.rejects(() => evil.listCombatants(), e => e.code === 'ROOM_MISMATCH');
});

test('#11 [B] Bulunamayan/başka odadaki hedef reddedilir; ad veya serbest metin ile eşleştirmeye düşülmez', async () => {
  const w = makeWorld(); await w.gm().upsertCombatant(mk(), null);
  const m = w.member(PLAYER_B); const snap = snapshot();
  const miss = await m.resolveTarget({ kind: 'combatant', actorId: 'npc:orc-raider-09' }, snap); assert.equal(miss.code, 'TARGET_NOT_FOUND');
  const byName = await m.resolveTarget({ kind: 'combatant', actorId: 'Ork Akıncı 1' }, snap); assert.equal(byName.code, 'TARGET_REF_INVALID');
  const lower = await m.resolveTarget({ kind: 'combatant', actorId: 'ork akinci 1' }, snap); assert.equal(lower.code, 'TARGET_REF_INVALID');
  assert.equal((await m.resolveTarget({ kind: 'player', playerId: 'yok-boyle-biri' }, snap)).code, 'TARGET_NOT_FOUND');
  assert.equal((await m.resolveTarget({ kind: 'player', playerId: PLAYER_A + '-b' }, snap)).code, 'TARGET_NOT_FOUND', 'başka odanın oyuncusu bu snapshot’ta yok');
  const routed = await m.routeOutcome({ targetRef: { kind: 'combatant', actorId: 'npc:orc-raider-09' }, outcome: { kind: 'damage', amount: 3, damageType: 'fire', targetScope: 'selected' }, actionRunId: 'run-miss-1', snapshot: snap });
  assert.equal(routed.ok, false); assert.equal(routed.code, 'TARGET_NOT_FOUND');
  assert.equal(w.backend.calls.filter(c => c.name === 'dnd_apply_room_combatant_event_v1').length, 0);
});

test('#12 [B] targetName kalıcı kimlik DEĞİLDİR: yalnızca ad içeren veya ad eklenmiş hedef başvuruları reddedilir', async () => {
  const w = makeWorld(); await w.gm().upsertCombatant(mk(), null); const snap = snapshot();
  for (const ref of [{ kind: 'combatant', targetName: 'Ork Akıncı 1' }, { kind: 'combatant', actorId: ORC.actorId, targetName: 'Ork Akıncı 1' }, { kind: 'player', targetName: 'Aylin' }, { kind: 'player', playerId: PLAYER_A, targetName: 'Aylin' }]) {
    const r = await w.member().resolveTarget(ref, snap); assert.equal(r.ok, false, JSON.stringify(ref)); assert.equal(r.code, 'TARGET_NAME_NOT_IDENTITY', JSON.stringify(ref));
  }
  for (const ref of [null, undefined, 'npc:orc-raider-01', 42, [], {}, { kind: 'monster', actorId: ORC.actorId }, { kind: 'combatant' }, { kind: 'player' }, { kind: 'player', playerId: '' }, { kind: 'combatant', actorId: ORC.actorId, playerId: PLAYER_A }]) {
    const r = await w.member().resolveTarget(ref, snap); assert.equal(r.ok, false, JSON.stringify(ref)); assert.ok(['TARGET_REF_INVALID', 'TARGET_NAME_NOT_IDENTITY'].includes(r.code), JSON.stringify(ref) + ' → ' + r.code);
  }
});

test('#13 [B] Oyuncu karakteri ortak savaşçı tablosuna kopyalanamaz; yinelenen kimlikler reddedilir', async () => {
  const w = makeWorld();
  // oyuncu UUID'si ile savaşçı kaydı: hem motor hem sunucu çekirdeği reddeder
  const fake = mk(); fake.actorId = PLAYER_A;
  assert.equal(E.validateCombatant(fake).valid, false); assert.equal(validateSchema(fake).valid, false);
  assert.ok(w.backend.coreValidateCombatant(fake));
  const raw = await w.backend.rpc('dnd_upsert_room_combatant_v1', { p_room_code: ROOM, p_gm_key: 'gm-A', p_combatant: fake, p_expected_revision: null });
  assert.equal(raw.status, 'rejected'); assert.equal(raw.code, 'invalid_combatant');
  assert.deepEqual((await w.member().listCombatants()).combatants, []);
  // yinelenen kimlikler
  const twin = [mk(), mk()];
  assert.equal(Adapter.resolveTargetRef({ kind: 'combatant', actorId: ORC.actorId }, { snapshot: snapshot(), combatants: twin }).code, 'TARGET_DUPLICATE_ID');
  const dupPlayers = snapshot({ players: [{ id: PLAYER_A, role: 'player', display_name: 'A1' }, { id: PLAYER_A, role: 'player', display_name: 'A2' }] });
  assert.equal(Adapter.resolveTargetRef({ kind: 'player', playerId: PLAYER_A }, { snapshot: dupPlayers, combatants: [] }).code, 'TARGET_DUPLICATE_ID');
  const dupRpc = Adapter.createAdapter({ engine: E, rpc: async () => ({ room_code: ROOM, combatants: twin }), session: w.sessionFor(PLAYER_B) });
  await assert.rejects(() => dupRpc.listCombatants(), e => e.code === 'DUPLICATE_ACTOR_ID');
  const brokenRpc = Adapter.createAdapter({ engine: E, rpc: async () => ({ room_code: ROOM, combatants: [{ actorId: 'npc:x1' }] }), session: w.sessionFor(PLAYER_B) });
  await assert.rejects(() => brokenRpc.listCombatants(), e => e.code === 'COMBATANT_INVALID');
});
