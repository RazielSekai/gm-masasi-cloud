'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { E, mk, ev, resetSeq, readJson, hp, clone } = require('./helpers/fixtures.js');
const ref = require('./helpers/a1615-reference.js');

const R = ref.load();
const GOLDEN = readJson('fixtures/damage-parity-golden.v1.json');

// A16.15 savunma biçimi → savaşçı kaydı savunmaları (tersine eşleme)
function defensesFromRef(d) {
  return {
    damageResistances: d.resistances.filter(x => x !== 'nonmagical'), damageImmunities: d.immunities.slice(), damageVulnerabilities: d.vulnerabilities.slice(), conditionImmunities: [],
    allDamageResistance: !!d.allDamageResistance, nonmagicalDamageResistance: d.resistances.includes('nonmagical')
  };
}
const sortDef = d => ({ resistances: d.resistances.slice().sort(), immunities: d.immunities.slice().sort(), vulnerabilities: d.vulnerabilities.slice().sort(), allDamageResistance: d.allDamageResistance, heavyArmor: d.heavyArmor, heavyArmorMaster: d.heavyArmorMaster, dungeonDelver: d.dungeonDelver });
function mulberry32(a) { return function () { a |= 0; a = a + 0x6D2B79F5 | 0; let t = Math.imul(a ^ a >>> 15, 1 | a); t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t; return ((t ^ t >>> 14) >>> 0) / 4294967296; }; }
const TYPES = ['fire', 'cold', 'poison', 'slashing', 'bludgeoning', 'piercing', 'force', 'psychic'];

function dmgOutcome(amount, damageType, magical = true) { return { kind: 'damage', amount, damageType, targetScope: 'selected', source: 'Test', magical }; }
function applyDmg(c, amount, type, magical = true, id = 'dmg-eventid-1') {
  return E.applyOutcomeToCombatant(c, dmgOutcome(amount, type, magical), { eventId: id, gameTimeSeconds: 420, round: 2, turnId: 'savas-a1b2c3', roomCode: '330776' });
}
// Oyuncu gölgesi ile aynı girişten hesapla; Can/Geçici Can eşitliğini döndür.
function both(def, hpState, outcome) {
  const c = mk({ hp: hpState, defenses: defensesFromRef(def), lifecycle: { zeroHpPolicy: 'manual' } });
  const mine = E.applyOutcomeToCombatant(c, outcome, { eventId: 'parity-eventid-01', gameTimeSeconds: 1, round: 1, turnId: 't', roomCode: '330776' });
  // A16.15 oyuncu akışı yalnızca targetScope==='self' sonucunu işler; gölge için kapsam 'self' yapılır.
  const player = R.applyOutcome({ name: 'X', hp: hpState.current, maxHp: hpState.maximum, tempHp: hpState.temporary, conditions: [], __defense: def }, Object.assign({}, outcome, { targetScope: 'self' }), 1);
  return { mine, player };
}
const none = { resistances: [], immunities: [], vulnerabilities: [], allDamageResistance: false, heavyArmor: false, heavyArmorMaster: false, dungeonDelver: false };
const withDef = o => Object.assign({}, none, o);

test('Hazırlık: A16.15 alıntıları kurcalanmamış ve motor savunma eşlemesi A16.15 biçimiyle aynı', () => {
  const integ = ref.verifyExcerptIntegrity();
  assert.deepEqual(integ.problems, [], 'alıntı bütünlük sorunları');
  for (const c of GOLDEN.cases.slice(0, 561)) {
    const rec = mk({ defenses: defensesFromRef(c.defense) });
    assert.deepEqual(sortDef(E.toReferenceDefense(E.effectiveDefenses(rec, 0))), sortDef(c.defense), c.id);
  }
});

test('Altın vektörler (561): motor sonucu A16.15 gerçek çıktısıyla BİRE BİR aynı (tüm ayrıntı alanları dahil)', () => {
  assert.equal(GOLDEN.caseCount, GOLDEN.cases.length);
  let n = 0;
  for (const c of GOLDEN.cases) {
    assert.deepEqual(E.resolveIncomingDamageWithDefense(c.defense, c.events), c.expected, c.id);
    // savaşçı yolu (etkin savunma → referans savunma → çözüm) aynı sonucu vermeli
    const rec = mk({ defenses: defensesFromRef(c.defense) });
    assert.deepEqual(E.resolveIncomingDamage(rec, c.events, 0), c.expected, 'savaşçı yolu ' + c.id);
    n++;
  }
  assert.equal(n, 561);
});

test('Canlı referans: 4000 rastgele (tohumlu) savunma × olay kombinasyonu A16.15 ile birebir aynı', () => {
  const rnd = mulberry32(20261220);
  const pick = a => a[Math.floor(rnd() * a.length)];
  const subset = () => TYPES.filter(() => rnd() < 0.2);
  for (let i = 0; i < 4000; i++) {
    const d = withDef({ resistances: subset().concat(rnd() < 0.3 ? ['nonmagical'] : []), immunities: subset(), vulnerabilities: subset(), allDamageResistance: rnd() < 0.1 });
    const events = Array.from({ length: 1 + Math.floor(rnd() * 4) }, () => { const e = { source: 's' + Math.floor(rnd() * 3), type: pick(TYPES), amount: Math.floor(rnd() * 61) }; const f = rnd(); if (f < 0.3) e.magical = true; else if (f < 0.6) e.magical = false; else if (f < 0.75) e.nonmagical_weapon = true; return e; });
    assert.deepEqual(E.resolveIncomingDamageWithDefense(d, events), R.resolveDamage(d, events), 'vaka ' + i + ' ' + JSON.stringify({ d, events }));
  }
});

test('Oyuncu gölgesi parite: 3000 rastgele sonuç (damage/damage_and_condition/healing/temporary_hp) Can & Geçici Can eşit', () => {
  const rnd = mulberry32(1615);
  const pick = a => a[Math.floor(rnd() * a.length)];
  const subset = () => TYPES.filter(() => rnd() < 0.2);
  for (let i = 0; i < 3000; i++) {
    const maximum = 1 + Math.floor(rnd() * 80), current = Math.floor(rnd() * (maximum + 1)), temporary = rnd() < 0.5 ? 0 : Math.floor(rnd() * 20);
    const d = withDef({ resistances: subset().concat(rnd() < 0.3 ? ['nonmagical'] : []), immunities: subset(), vulnerabilities: subset(), allDamageResistance: rnd() < 0.1 });
    const kind = pick(['damage', 'damage_and_condition', 'healing', 'temporary_hp']);
    const outcome = { kind, amount: Math.floor(rnd() * 50), damageType: pick(TYPES), targetScope: 'selected', source: 'X', magical: rnd() < 0.5, condition: kind === 'damage_and_condition' ? 'Zehirlenmiş' : undefined, durationSeconds: 0 };
    const { mine, player } = both(d, { current, maximum, temporary }, outcome);
    assert.ok(mine.ok, 'motor sonucu kabul etmeli ' + i + ' ' + mine.code);
    assert.equal(hp(mine.combatant).current, player.hp, 'Can ' + i + ' ' + JSON.stringify({ d, current, maximum, temporary, outcome }));
    assert.equal(hp(mine.combatant).temporary, player.tempHp, 'Geçici Can ' + i);
  }
});

// ---------------------------------------------------------------- Kabul C: #14–#24
test('#14 [C] Normal fiziksel hasar: savunmasız hedefte miktar aynen düşer (A16.15 ile eşit)', () => {
  for (const amount of [0, 1, 7, 25]) {
    const { mine, player } = both(none, { current: 40, maximum: 40, temporary: 0 }, dmgOutcome(amount, 'slashing'));
    assert.equal(hp(mine.combatant).current, 40 - amount); assert.equal(hp(mine.combatant).current, player.hp);
  }
});
test('#15 [C] Hasar türüne direnç: aşağı yuvarlanarak yarıya iner (1→0, 7→3, 9→4, 25→12)', () => {
  const d = withDef({ resistances: ['fire'] });
  for (const [a, expected] of [[1, 0], [7, 3], [9, 4], [25, 12]]) {
    const { mine, player } = both(d, { current: 40, maximum: 40, temporary: 0 }, dmgOutcome(a, 'fire'));
    assert.equal(40 - hp(mine.combatant).current, expected); assert.equal(hp(mine.combatant).current, player.hp);
  }
});
test('#16 [C] Hasar türüne bağışıklık: sıfır hasar; Can/Geçici Can değişmez, durum "no_change", yanlış hasar olayı yok', () => {
  const d = withDef({ immunities: ['fire'] });
  const { mine, player } = both(d, { current: 20, maximum: 20, temporary: 4 }, dmgOutcome(30, 'fire'));
  assert.equal(hp(mine.combatant).current, 20); assert.equal(hp(mine.combatant).temporary, 4);
  assert.equal(mine.status, 'no_change'); assert.equal(mine.changed, false);
  assert.deepEqual(mine.emittedEvents, []); assert.equal(player.hp, 20); assert.equal(player.tempHp, 4);
  assert.match(mine.notices.join(' '), /bağışıklık\/direnç nedeniyle 0/);
});
test('#17 [C] Hasar türüne zaafiyet: iki kat hasar', () => {
  const d = withDef({ vulnerabilities: ['cold'] });
  const { mine, player } = both(d, { current: 40, maximum: 40, temporary: 0 }, dmgOutcome(7, 'cold'));
  assert.equal(40 - hp(mine.combatant).current, 14); assert.equal(hp(mine.combatant).current, player.hp);
});
test('#18 [C] Aynı türe hem direnç hem zaafiyet varsa birbirini götürür (tam miktar)', () => {
  const d = withDef({ resistances: ['fire'], vulnerabilities: ['fire'] });
  const { mine, player } = both(d, { current: 40, maximum: 40, temporary: 0 }, dmgOutcome(9, 'fire'));
  assert.equal(40 - hp(mine.combatant).current, 9); assert.equal(hp(mine.combatant).current, player.hp);
  const r = E.resolveIncomingDamage(mk({ defenses: defensesFromRef(d) }), [{ source: 's', type: 'fire', amount: 9 }]);
  assert.equal(r.events[0].resistanceAndVulnerabilityCancel, true);
});
test('#19 [C] Büyülü/büyüsüz ayrımı: büyüsüz silah direnci yalnızca büyüsüz hasarı yarıya indirir', () => {
  const d = withDef({ resistances: ['nonmagical'] });
  const magical = both(d, { current: 40, maximum: 40, temporary: 0 }, dmgOutcome(10, 'slashing', true));
  const nonmagical = both(d, { current: 40, maximum: 40, temporary: 0 }, dmgOutcome(10, 'slashing', false));
  assert.equal(40 - hp(magical.mine.combatant).current, 10); assert.equal(40 - hp(nonmagical.mine.combatant).current, 5);
  assert.equal(hp(magical.mine.combatant).current, magical.player.hp); assert.equal(hp(nonmagical.mine.combatant).current, nonmagical.player.hp);
  // olay biçiminde nonmagicalWeapon bayrağı da aynı davranışı vermeli
  const rec = mk({ defenses: { nonmagicalDamageResistance: true } });
  const viaEvent = E.applyEvent(rec, ev('damage', { amount: 10, damageType: 'slashing', nonmagicalWeapon: true }), {});
  assert.equal(hp(rec).current - hp(viaEvent.combatant).current, 5);
});
test('#20 [C] Aynı uygulamada farklı hasar türleri ayrı ayrı değerlendirilir (dizi ve ardışık uygulama A16.15 ile eşit)', () => {
  const d = withDef({ resistances: ['fire'], immunities: ['poison'], vulnerabilities: ['cold'] });
  const events = [{ source: 'a', type: 'fire', amount: 9, magical: true }, { source: 'b', type: 'poison', amount: 5 }, { source: 'c', type: 'cold', amount: 4 }];
  const mine = E.resolveIncomingDamageWithDefense(d, events), theirs = R.resolveDamage(d, events);
  assert.deepEqual(mine, theirs); assert.deepEqual(mine.events.map(e => e.final), [4, 0, 8]); assert.equal(mine.total, 12);
  // ardışık uygulama (her olay kendi hesabından geçer) toplamı aynı olmalı
  let c = mk({ hp: { current: 50, maximum: 50, temporary: 0 }, defenses: defensesFromRef(d) });
  events.forEach((e, i) => { c = applyDmg(c, e.amount, e.type, true, 'seq-eventid-' + i).combatant; });
  assert.equal(50 - hp(c).current, 12);
});
test('#21 [C] Hasar önce Geçici Can\'ı tüketir; kalan miktar gerçek Can\'dan düşer', () => {
  const { mine, player } = both(none, { current: 20, maximum: 20, temporary: 5 }, dmgOutcome(8, 'slashing'));
  assert.equal(hp(mine.combatant).temporary, 0); assert.equal(hp(mine.combatant).current, 17);
  assert.equal(player.tempHp, 0); assert.equal(player.hp, 17);
  assert.match(mine.notices[0], /Geçici Can ile 5 3 Can kaybetti/);
});
test('#22 [C] Geçici Can hasarı tamamen karşılıyorsa Can değişmez; ölüm/sıfır-Can/Can-hasar olayı üretilmez', () => {
  const c = mk({ hp: { current: 1, maximum: 20, temporary: 9 }, lifecycle: { zeroHpPolicy: 'dead' } });
  const r = applyDmg(c, 6, 'slashing');
  assert.equal(hp(r.combatant).current, 1); assert.equal(hp(r.combatant).temporary, 3); assert.equal(r.combatant.lifecycle.state, 'active');
  const types = r.emittedEvents.map(e => e.type);
  for (const bad of ['damage_taken', 'zero_hp_reached', 'combatant_died', 'lifecycle_changed']) assert.ok(!types.includes(bad), bad + ' üretilmemeli');
  assert.deepEqual(types, ['temporary_hp_absorbed']);
  const player = R.applyOutcome({ name: 'X', hp: 1, maxHp: 20, tempHp: 9, conditions: [], __defense: none }, Object.assign(dmgOutcome(6, 'slashing'), { targetScope: 'self' }));
  assert.equal(player.hp, 1); assert.equal(player.tempHp, 3);
});
test('#23 [C] İyileştirme maksimum Can\'ı aşamaz (A16.15 ile eşit)', () => {
  for (const [cur, amt] of [[10, 100], [14, 1], [15, 1], [0, 15], [0, 99]]) {
    const { mine, player } = both(none, { current: cur, maximum: 15, temporary: 0 }, { kind: 'healing', amount: amt, targetScope: 'selected', source: 'T' });
    assert.equal(hp(mine.combatant).current, Math.min(15, cur + amt)); assert.equal(hp(mine.combatant).current, player.hp);
  }
});
test('#24 [C] Yeni Geçici Can mevcut Geçici Can ile TOPLANMAZ; yüksek olan korunur (A16.15 ile eşit)', () => {
  for (const [cur, add, expected] of [[5, 3, 5], [5, 8, 8], [0, 4, 4], [7, 7, 7]]) {
    const { mine, player } = both(none, { current: 10, maximum: 20, temporary: cur }, { kind: 'temporary_hp', amount: add, targetScope: 'selected', source: 'T' });
    assert.equal(hp(mine.combatant).temporary, expected); assert.equal(hp(mine.combatant).temporary, player.tempHp);
  }
});

test('Sıfır Can politikaları: dead / unconscious / defeated / death_saves / manual açıkça seçilir; sistem otomatik ölüm VARSAYMAZ', () => {
  const expect = { dead: 'dead', unconscious: 'unconscious', defeated: 'defeated', death_saves: 'unconscious', manual: 'active' };
  for (const [policy, state] of Object.entries(expect)) {
    const r = applyDmg(mk({ hp: { current: 5, maximum: 15, temporary: 0 }, lifecycle: { zeroHpPolicy: policy } }), 99, 'force');
    assert.equal(hp(r.combatant).current, 0, policy); assert.equal(r.combatant.lifecycle.state, state, policy);
    assert.ok(r.emittedEvents.some(e => e.type === 'zero_hp_reached'), policy);
    if (policy === 'manual') assert.equal(r.emittedEvents.find(e => e.type === 'zero_hp_reached').needsGmDecision, true);
    if (policy === 'unconscious' || policy === 'death_saves') assert.ok(r.combatant.conditions.some(c => c.conditionId === 'unconscious' && c.source.effectId === 'zero-hp-policy'));
  }
  // iyileştirme bilinçsizi uyandırır ve politika koşulunu kaldırır; ölü iyileştirilmez
  const down = applyDmg(mk({ hp: { current: 5, maximum: 15, temporary: 0 }, lifecycle: { zeroHpPolicy: 'unconscious' } }), 99, 'force').combatant;
  const up = E.applyOutcomeToCombatant(down, { kind: 'healing', amount: 3, targetScope: 'selected', source: 'T' }, { eventId: 'heal-eventid-1', gameTimeSeconds: 430, round: 2, roomCode: '330776' });
  assert.equal(up.combatant.lifecycle.state, 'active'); assert.equal(up.combatant.conditions.length, 0); assert.equal(hp(up.combatant).current, 3);
  const dead = applyDmg(mk({ hp: { current: 5, maximum: 15, temporary: 0 }, lifecycle: { zeroHpPolicy: 'dead' } }), 99, 'force').combatant;
  const noHeal = E.applyOutcomeToCombatant(dead, { kind: 'healing', amount: 9, targetScope: 'selected', source: 'T' }, { eventId: 'heal-eventid-2', gameTimeSeconds: 430, round: 2, roomCode: '330776' });
  assert.equal(noHeal.status, 'no_change'); assert.equal(hp(noHeal.combatant).current, 0);
});

test('Saflık: girdi nesneleri (dondurulmuş) değiştirilmez; Date.now/Math.random çağrılmaz', () => {
  const c = require('./helpers/fixtures.js').deepFreeze(mk({ defenses: { damageResistances: ['fire'] } }));
  const outcome = require('./helpers/fixtures.js').deepFreeze({ kind: 'damage_and_condition', amount: 9, damageType: 'fire', condition: 'Zehirlenmiş', durationSeconds: 60, targetScope: 'selected', source: 'T', magical: true });
  const ctx = require('./helpers/fixtures.js').deepFreeze({ eventId: 'pure-eventid-01', gameTimeSeconds: 10, round: 1, turnId: 't', roomCode: '330776' });
  const realNow = Date.now, realRand = Math.random;
  Date.now = () => { throw new Error('Date.now çağrıldı'); }; Math.random = () => { throw new Error('Math.random çağrıldı'); };
  try { const r = E.applyOutcomeToCombatant(c, outcome, ctx); assert.ok(r.ok); assert.equal(hp(r.combatant).current, 11); } finally { Date.now = realNow; Math.random = realRand; }
});
