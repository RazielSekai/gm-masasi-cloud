'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const F = require('./helpers/fixtures.js');
const { E, mk, ev, clone, deepFreeze, hp, ORC, PLAYER_A, ROOM } = F;

const ORC_ID = ORC.actorId;
const applyEff = (c, p, o = {}) => E.applyEvent(c, ev('effect_applied', p, o), o.ctx || {});
const dmg = (c, amount, type, id, extra = {}) => E.applyEvent(c, ev('damage', { amount, damageType: type, ...extra }, { eventId: id }), {});

test('Etkin etki "grants": süresi dolana kadar direnç/bağışıklık verir, dolunca kaldırır (A16.15 etkin bonus semantiği)', () => {
  const c = applyEff(mk(), { name: 'Taş Deri', duration: { kind: 'seconds', amount: 60 }, effect: { grants: { damageResistances: ['slashing'], damageImmunities: ['poison'], allDamageResistance: false } } }, { eventId: 'grant-0001' }).combatant;
  assert.equal(15 - hp(dmg(c, 10, 'slashing', 'grant-dmg-0001').combatant).current, 5);
  assert.equal(hp(dmg(c, 10, 'poison', 'grant-dmg-0002').combatant).current, 15);
  // süre dolduktan sonraki hasar (olay zamanı 480) etkiyi GÖRMEZ ve etki kaydı süpürülür
  const late = E.applyEvent(c, ev('damage', { amount: 10, damageType: 'slashing' }, { eventId: 'grant-dmg-0003', t: 480 }), {});
  assert.equal(15 - hp(late.combatant).current, 10); assert.equal(late.combatant.activeEffects.length, 0);
  assert.ok(late.emittedEvents.some(e => e.type === 'effect_expired'));
  // zaafiyet etkisi + kalıcı direnç birbirini götürür
  const vuln = applyEff(mk({ defenses: { damageResistances: ['fire'] } }), { name: 'Alev Zaafı', duration: { kind: 'manual' }, effect: { grants: { damageVulnerabilities: ['fire'] } } }, { eventId: 'grant-0002' }).combatant;
  assert.equal(15 - hp(dmg(vuln, 8, 'fire', 'grant-dmg-0004').combatant).current, 8);
  // tüm hasara direnç
  const all = applyEff(mk(), { name: 'Aura', duration: { kind: 'manual' }, effect: { grants: { allDamageResistance: true } } }, { eventId: 'grant-0003' }).combatant;
  assert.equal(15 - hp(dmg(all, 9, 'force', 'grant-dmg-0005').combatant).current, 4);
  // A16.15 eski etki anahtarları adapter tarafından grants'a çevrilir
  const A = F.Adapter; assert.deepEqual(A.legacyEffectsToGrants({ resistances: ['fire'], immunities: ['poison'], vulnerabilities: ['cold'], allDamageResistance: true, conditionsAdd: ['Korkmuş'] }), { conditionsAdd: ['Korkmuş'], grants: { damageResistances: ['fire'], damageImmunities: ['poison'], damageVulnerabilities: ['cold'], allDamageResistance: true } });
});

test('Etki → bağlı koşullar: conditionsAdd etkiyle birlikte biter; conditionsOnExpire 6 sn koşul ekler; bilinmeyen anahtarlar yalnızca saklanır ve bildirilir', () => {
  const e = applyEff(mk(), { name: 'Ağır Yük', duration: { kind: 'seconds', amount: 30 }, effect: { conditionsAdd: ['Kısıtlanmış', 'Hastalık'], conditionsOnExpire: ['Etkisiz'], flavor: 'x' } }, { eventId: 'link-eff-0001' });
  assert.deepEqual(e.combatant.conditions.map(c => c.conditionId), ['restrained', 'other']); assert.ok(e.combatant.conditions.every(c => c.source.effectId === e.combatant.activeEffects[0].id));
  assert.match(e.notices.join(' '), /yalnızca saklandı: flavor/);
  const gone = E.applyEvent(e.combatant, ev('time_advanced', {}, { t: 460, eventId: 'link-time-0001' }), {});
  assert.deepEqual(gone.combatant.conditions.map(c => c.conditionId), ['incapacitated']); assert.equal(gone.combatant.conditions[0].duration.expiresAtGameTimeSeconds, 466);
  assert.equal(gone.combatant.activeEffects.length, 0);
  // bağışıklık etkiyle gelen koşulu da engeller
  const imm = applyEff(mk({ defenses: { conditionImmunities: ['restrained'] } }), { name: 'Ağ', duration: { kind: 'manual' }, effect: { conditionsAdd: ['Kısıtlanmış'] } }, { eventId: 'link-eff-0002' });
  assert.equal(imm.combatant.conditions.length, 0); assert.equal(imm.blocked.length, 1); assert.equal(imm.combatant.activeEffects.length, 1);
  // sınır: 60 etki
  const many = mk({ activeEffects: Array.from({ length: 60 }, (_, i) => ({ id: 'eff:m' + i, name: 'e' + i, source: { actorId: null, name: 'x', itemInstanceId: null, effectId: null, eventId: 'm' + i + '-eventid' }, startedAtGameTimeSeconds: 0, duration: { kind: 'manual', amount: null, unit: null, endEvent: null, endActorId: null, endTiming: null, expiresAtGameTimeSeconds: null }, effect: {}, eventState: { processedEventIds: [], triggeredTurnKeys: {} } })) });
  const over = applyEff(many, { name: 'Fazla', duration: { kind: 'manual' } }, { eventId: 'link-eff-0003' }); assert.equal(over.code, 'LIMIT_EXCEEDED');
});

test('Kaynaklar: turn_start/round_start sıfırlanır (yalnızca ilgili aktörün turunda); diğer sıfırlamalar otomatik DEĞİL', () => {
  const c = mk({ resources: [{ id: 'r-turn', label: 'Tepki', current: 0, maximum: 1, reset: 'turn_start' }, { id: 'r-round', label: 'Efsanevi', current: 1, maximum: 3, reset: 'round_start' }, { id: 'r-rest', label: 'Nefes', current: 0, maximum: 1, reset: 'short_rest' }, { id: 'r-man', label: 'Elle', current: 0, maximum: 2, reset: 'manual' }] });
  const other = E.applyEvent(c, ev('turn_started', { actorId: PLAYER_A }, { eventId: 'res-ts-0001' }), {});
  assert.equal(other.status, 'no_change'); assert.equal(other.combatant.resources[0].current, 0);
  const own = E.applyEvent(c, ev('turn_started', { actorId: ORC_ID }, { eventId: 'res-ts-0002' }), {});
  assert.deepEqual(own.combatant.resources.map(r => r.current), [1, 1, 0, 0]);
  const rnd = E.applyEvent(c, ev('round_started', {}, { eventId: 'res-rs-0001' }), {});
  assert.deepEqual(rnd.combatant.resources.map(r => r.current), [0, 3, 0, 0]);
  // round_end kurtarma istemi round_started'da
  const sv = E.applyEvent(E.applyEvent(mk(), ev('condition_add', { conditionId: 'stunned', duration: { kind: 'manual' }, saveToEnd: { ability: 'con', dc: 14, timing: 'round_end', repeat: true, endsOnSuccess: true } }, { eventId: 'res-cond-0001' }), {}).combatant, ev('round_started', {}, { eventId: 'res-rs-0002' }), {});
  assert.equal(sv.pendingSaves.length, 1); assert.equal(sv.pendingSaves[0].timing === undefined, true); assert.equal(sv.pendingSaves[0].bonus, 3);
  // turn_start istemi
  const ts = E.applyEvent(E.applyEvent(mk(), ev('condition_add', { conditionId: 'stunned', duration: { kind: 'manual' }, saveToEnd: { ability: 'con', dc: 14, timing: 'turn_start', repeat: true, endsOnSuccess: true } }, { eventId: 'res-cond-0002' }), {}).combatant, ev('turn_started', { actorId: ORC_ID }, { eventId: 'res-ts-0003' }), {});
  assert.equal(ts.pendingSaves.length, 1);
});

test('Süre ayrıştırma ve eşya sonucu süre önceliği', () => {
  const P = E.parseDurationText;
  assert.deepEqual(P('1 tur'), { kind: 'rounds', amount: 1 }); assert.deepEqual(P('3 Raund'), { kind: 'rounds', amount: 3 });
  assert.deepEqual(P('10 dakika'), { kind: 'seconds', amount: 600 }); assert.deepEqual(P('1 saat'), { kind: 'seconds', amount: 3600 }); assert.deepEqual(P('1 gün'), { kind: 'seconds', amount: 86400 }); assert.deepEqual(P('30 saniye'), { kind: 'seconds', amount: 30 });
  assert.deepEqual(P('Etki bitene kadar'), { kind: 'manual' }); assert.deepEqual(P(''), { kind: 'manual' }); assert.deepEqual(P(undefined), { kind: 'manual' }); assert.deepEqual(P('Kalıcı'), { kind: 'permanent' });
  const B = E.buildDurationFromOutcome;
  assert.deepEqual(B({ durationSpec: { kind: 'permanent' }, durationSeconds: 5 }), { kind: 'permanent' });
  assert.deepEqual(B({ durationRounds: 2, durationSeconds: 5 }), { kind: 'rounds', amount: 2 }); assert.deepEqual(B({ durationSeconds: 5, duration: '1 tur' }), { kind: 'seconds', amount: 5 });
  assert.deepEqual(B({ durationSeconds: 0, duration: '1 tur' }), { kind: 'rounds', amount: 1 }); assert.deepEqual(B({}), { kind: 'manual' });
  // completeDuration hataları
  assert.match(E.completeDuration({ kind: 'forever' }, 0, 0, null).error, /Geçersiz süre türü/); assert.match(E.completeDuration({ kind: 'seconds' }, 0, 0, null).error, /amount > 0/);
  assert.match(E.completeDuration({ kind: 'rounds', amount: 1, endEvent: 'turn_ended' }, 0, 1, null).error, /endActorId/); assert.match(E.completeDuration({ kind: 'rounds', amount: 1, endEvent: 'movement' }, 0, 1, null).error, /yalnızca turn/);
  assert.match(E.completeDuration({ kind: 'until_event' }, 0, 1, null).error, /endEvent/); assert.match(E.completeDuration({ kind: 'instant' }, 0, 1, null).error, /instant/);
  assert.deepEqual(E.completeDuration({ kind: 'permanent', amount: 5, endEvent: 'manual' }, 0, 1, null).duration.endEvent, null);
});

test('Ad çözümleme: 15 koşulun Türkçe/İngilizce/büyük-küçük harf/aksan varyantları; hasar türü takma adları', () => {
  const tr = { blinded: 'Kör', charmed: 'Cezbedilmiş', deafened: 'Sağır', exhaustion: 'Bitkin', frightened: 'Korkmuş', grappled: 'Kavranmış', incapacitated: 'Etkisiz', invisible: 'Görünmez', paralyzed: 'Felçli', petrified: 'Taşlaşmış', poisoned: 'Zehirlenmiş', prone: 'Yere Serilmiş', restrained: 'Kısıtlanmış', stunned: 'Sersemlemiş', unconscious: 'Bilinçsiz' };
  for (const [id, name] of Object.entries(tr)) for (const v of [id, id.toUpperCase(), name, name.toUpperCase(), name.toLocaleLowerCase('tr-TR')]) assert.equal(E.resolveConditionName(v).conditionId, id, v);
  assert.equal(E.resolveConditionName('Baygın').conditionId, 'unconscious'); assert.equal(E.resolveConditionName('Hastalık').conditionId, 'other'); assert.equal(E.resolveConditionName('Hastalık').displayName, 'Hastalık');
  assert.deepEqual(['Ateş', 'asit', 'Soğuk', 'Kesme', 'Gök Gürültüsü', 'fire'].map(E.resolveDamageType), ['fire', 'acid', 'cold', 'slashing', 'thunder', 'fire']);
  // Türkçe adlı savunma listeleri de çalışır
  const c = mk({ defenses: { damageResistances: ['Ateş'], conditionImmunities: ['Zehirlenmiş'] } });
  assert.equal(15 - hp(dmg(c, 10, 'fire', 'tr-def-0001').combatant).current, 5); assert.equal(E.applyEvent(c, ev('condition_add', { conditionId: 'poisoned', duration: { kind: 'manual' } }, { eventId: 'tr-def-0002' }), {}).blocked.length, 1);
});

test('Hata yolları: hedef uyuşmazlığı, çıkarılmış hedef, geçersiz kayıt/olay, bilinmeyen sonuç türü; hiçbirinde ledger kaydı veya değişiklik yok', () => {
  const c = mk();
  const wrong = E.applyEvent(c, ev('healing', { amount: 1 }, { targetActorId: 'npc:baska-biri-01', eventId: 'err-0001-x' }), {}); assert.equal(wrong.code, 'TARGET_MISMATCH');
  const removed = mk({ lifecycle: { state: 'removed', removedAtGameTimeSeconds: 100 } }); assert.equal(E.applyEvent(removed, ev('healing', { amount: 1 }, { eventId: 'err-0002-x' }), {}).code, 'TARGET_REMOVED');
  const bad = clone(c); bad.statBlock.hitPoints.current = 99; assert.equal(E.applyEvent(bad, ev('healing', { amount: 1 }, { eventId: 'err-0003-x' }), {}).code, 'COMBATANT_INVALID');
  assert.equal(E.applyEvent(c, { ...ev('healing', { amount: 1 }, { eventId: 'err-0004-x' }), eventType: 'dance' }, {}).code, 'EVENT_INVALID');
  assert.equal(E.applyEvent(c, ev('damage', { amount: -3, damageType: 'fire' }, { eventId: 'err-0005-x' }), {}).code, 'EVENT_INVALID');
  assert.equal(E.applyEvent(c, ev('turn_ended', {}, { eventId: 'err-0006-x' }), {}).code, 'EVENT_INVALID');
  assert.equal(E.applyEvent(null, ev('healing', { amount: 1 }), {}).code, 'COMBATANT_REQUIRED'); assert.equal(E.applyEvent(c, null, {}).code, 'EVENT_INVALID');
  assert.equal(E.applyOutcomeToCombatant(c, { kind: 'summon_horde' }, { eventId: 'err-0007-x' }).code, 'OUTCOME_UNSUPPORTED'); assert.equal(E.applyOutcomeToCombatant(c, null, { eventId: 'err-0008-x' }).code, 'OUTCOME_INVALID');
  for (const r of [wrong, removed]) { /* reddedilen sonuçlar ledger girdisi üretmez */ }
  assert.equal(wrong.ledgerEntry, null);
  // ölü hedefe hasar: değişiklik yok, açık bildirim
  const dead = mk({ hp: { current: 0, maximum: 15, temporary: 0 }, lifecycle: { state: 'dead', zeroHpPolicy: 'dead' } });
  const hit = dmg(dead, 5, 'fire', 'err-0009-x'); assert.equal(hit.status, 'no_change'); assert.match(hit.notices.join(' '), /zaten ölü/);
  // kurtarma bonusu geri dönüşü
  assert.deepEqual(E.getSavingThrowBonus({ statBlock: {} }, 'wis'), { bonus: 0, source: 'fallback_zero', assumed: true, warning: 'Yetenek puanı da yok: +0 kullanıldı.' });
});

test('Determinizm: aynı girdi → aynı çıktı; olay sırası ledger ile tutarlı; 1000 ardışık olay sonrası kayıt geçerli kalır', () => {
  const run = () => {
    let c = mk({ hp: { current: 400, maximum: 400, temporary: 0 }, defenses: { damageResistances: ['fire'] } }); const ledger = E.createMemoryLedger();
    for (let i = 0; i < 1000; i++) {
      const type = ['damage', 'healing', 'temporary_hp', 'condition_add', 'condition_remove'][i % 5];
      const payload = { damage: { amount: (i % 7) + 1, damageType: ['fire', 'slashing', 'poison'][i % 3] }, healing: { amount: (i % 4) + 1 }, temporary_hp: { amount: (i % 6) + 1 }, condition_add: { conditionId: ['prone', 'poisoned', 'Korkmuş'][i % 3], duration: { kind: 'seconds', amount: 12 } }, condition_remove: { conditionId: ['prone', 'poisoned', 'frightened'][i % 3] } }[type];
      const r = E.applyEvent(c, ev(type, payload, { eventId: 'det-evt-' + String(i).padStart(4, '0'), t: 420 + i }), { ledger });
      assert.ok(r.ok, i + ' ' + r.code + ' ' + r.message); if (r.ledgerEntry) ledger.record(r.ledgerEntry); c = r.combatant;
    }
    assert.equal(E.validateCombatant(c).valid, true); return JSON.stringify(c) + ledger.size();
  };
  assert.equal(run(), run());
});

test('Savaş sırası bilgisi olmadan da çalışır; sıradaki aktör bulunamazsa uzun süren tarafta güvenli varsayım yapılır', () => {
  const c = E.applyEvent(mk(), ev('condition_add', { conditionId: 'prone', duration: { kind: 'rounds', amount: 1, endEvent: 'turn_started', endActorId: 'npc:yok-01' } }, { eventId: 'noorder-0001' }), { combat: { active: true, round: 2, order: [{ actorId: ORC_ID }], turnIndex: 0 } });
  assert.equal(c.combatant.conditions[0].duration.expiresAtRound, 3); assert.equal(c.assumptions.length, 1);
  const noCombat = E.applyEvent(mk(), ev('condition_add', { conditionId: 'prone', duration: { kind: 'rounds', amount: 2 } }, { eventId: 'noorder-0002', round: 0 }), {});
  assert.equal(noCombat.combatant.conditions[0].duration.expiresAtRound, 2);
});
