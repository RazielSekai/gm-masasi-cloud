'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const F = require('./helpers/fixtures.js');
const { E, Adapter, mk, ev, resetSeq, hp, clone, ORC, ROOM, PLAYER_A, PLAYER_B, makeWorld, snapshot } = F;

const ORC_ID = ORC.actorId;
const ctxOf = (order, idx) => ({ combat: { active: true, round: 2, order: order.map(id => ({ actorId: id })), turnIndex: idx } });
const SRC = (name = 'Zehirli Hançer', item = 'item-instance-456', eff = 'poisoned-on-failed-save') => ({ actorId: PLAYER_A, name, itemInstanceId: item, effectId: eff });
const turnEv = (type, actorId, round, t = 430, id) => ev(type, { actorId }, { round, t, eventId: id || `${type}-${actorId.slice(-4)}-r${round}-${t}` });
function addCond(c, conditionId, duration, o = {}) {
  const r = E.applyEvent(c, ev('condition_add', Object.assign({ conditionId, duration }, o.payload || {}), { source: o.source || SRC(), eventId: o.eventId, t: o.t, round: o.round }), o.ctx || {});
  assert.ok(r.ok, 'koşul eklenmeli: ' + r.code + ' ' + r.message); return r;
}

// ---------------------------------------------------------------- D. Durum ve süre
test('#25 [D] condition_add: doğru hedefe, doğru kaynak/uygulama zamanı/round/süre bilgisiyle koşul ekler', () => {
  resetSeq();
  for (const name of ['poisoned', 'Zehirlenmiş', 'ZEHİRLENMİŞ']) {
    const r = addCond(mk(), name, { kind: 'seconds', amount: 60 }, { eventId: 'cond-add-' + name.length });
    const c = r.combatant.conditions;
    assert.equal(c.length, 1); assert.equal(c[0].conditionId, 'poisoned'); assert.equal(c[0].displayName, 'Zehirlenmiş');
    assert.deepEqual(c[0].source, { actorId: PLAYER_A, name: 'Zehirli Hançer', itemInstanceId: 'item-instance-456', effectId: 'poisoned-on-failed-save', eventId: 'cond-add-' + name.length });
    assert.equal(c[0].appliedAtGameTimeSeconds, 420); assert.equal(c[0].appliedAtRound, 2);
    assert.equal(c[0].duration.kind, 'seconds'); assert.equal(c[0].duration.expiresAtGameTimeSeconds, 480);
    assert.equal(r.status, 'applied'); assert.equal(r.combatant.actorId, ORC_ID); assert.equal(r.emittedEvents[0].type, 'condition_added');
  }
  // bilinmeyen koşul adı 'other' olarak, görünen adıyla saklanır
  const o = addCond(mk(), 'Hastalık', { kind: 'manual' }, { eventId: 'cond-add-other' });
  assert.equal(o.combatant.conditions[0].conditionId, 'other'); assert.equal(o.combatant.conditions[0].displayName, 'Hastalık');
});

test('#26 [D] Hedefin koşula bağışıklığı varsa koşul uygulanmaz; sonuçta "blocked" ve bildirim ile raporlanır', () => {
  for (const imm of ['poisoned', 'Zehirlenmiş']) {
    const c = mk({ defenses: { conditionImmunities: [imm] } });
    const r = E.applyEvent(c, ev('condition_add', { conditionId: 'Zehirlenmiş', duration: { kind: 'seconds', amount: 60 } }, { eventId: 'imm-cond-' + imm.length }), {});
    assert.equal(r.combatant.conditions.length, 0); assert.equal(r.status, 'no_change');
    assert.deepEqual(r.blocked, [{ kind: 'condition_immunity', conditionId: 'poisoned', displayName: 'Zehirlenmiş' }]);
    assert.match(r.notices.join(' '), /bağışık/);
  }
  // 'other' koşul bağışıklığı da ad ile eşleşir
  const c2 = mk({ defenses: { conditionImmunities: ['Hastalık'] } });
  const r2 = E.applyEvent(c2, ev('condition_add', { conditionId: 'hastalik', duration: { kind: 'manual' } }, { eventId: 'imm-other-1' }), {});
  assert.equal(r2.blocked.length, 1);
  // etkin etkinin verdiği geçici bağışıklık da engeller; süresi dolmuşsa engellemez
  const guarded = mk({ activeEffects: [{ id: 'eff:g1', name: 'Zehir Koruması', source: { actorId: null, name: 'x', itemInstanceId: null, effectId: null, eventId: 'g1-eventid' }, startedAtGameTimeSeconds: 400, duration: { kind: 'seconds', amount: 100, unit: 'seconds', endEvent: null, endActorId: null, endTiming: null, expiresAtGameTimeSeconds: 500 }, effect: { grants: { conditionImmunities: ['poisoned'] } }, eventState: { processedEventIds: [], triggeredTurnKeys: {} } }] });
  assert.equal(E.applyEvent(guarded, ev('condition_add', { conditionId: 'poisoned', duration: { kind: 'manual' } }, { eventId: 'imm-eff-1', t: 450 }), {}).blocked.length, 1);
  const late = E.applyEvent(guarded, ev('condition_add', { conditionId: 'poisoned', duration: { kind: 'manual' } }, { eventId: 'imm-eff-2', t: 500 }), {});
  assert.equal(late.blocked.length, 0); assert.equal(late.combatant.conditions.length, 1); assert.equal(late.combatant.activeEffects.length, 0, 'süresi dolan etki süpürülmeli');
});

test('#27 [D] Aynı eventId tekrar gelirse koşul ikinci kez eklenmez (ledger ile already_applied)', () => {
  const ledger = E.createMemoryLedger();
  const e = ev('condition_add', { conditionId: 'frightened', duration: { kind: 'manual' } }, { eventId: 'dup-cond-0001' });
  const first = E.applyEvent(mk(), e, { ledger }); ledger.record(first.ledgerEntry);
  const second = E.applyEvent(first.combatant, e, { ledger });
  assert.equal(first.status, 'applied'); assert.equal(second.status, 'already_applied'); assert.equal(second.changed, false);
  assert.equal(second.combatant.conditions.length, 1); assert.deepEqual(second.notices, first.notices);
  assert.equal(second.ledgerEntry, null, 'tekrar uygulamada yeni ledger kaydı üretilmemeli');
});

test('#28 [D] condition_remove yalnızca belirtilen koşulu kaldırır; bulunamazsa no_change', () => {
  let c = mk();
  c = addCond(c, 'poisoned', { kind: 'manual' }, { eventId: 'rm-add-0001' }).combatant;
  c = addCond(c, 'frightened', { kind: 'manual' }, { eventId: 'rm-add-0002' }).combatant;
  const r = E.applyEvent(c, ev('condition_remove', { conditionId: 'Zehirlenmiş' }, { eventId: 'rm-ev-0001' }), {});
  assert.deepEqual(r.combatant.conditions.map(x => x.conditionId), ['frightened']); assert.equal(r.emittedEvents[0].type, 'condition_removed');
  const none = E.applyEvent(r.combatant, ev('condition_remove', { conditionId: 'poisoned' }, { eventId: 'rm-ev-0002' }), {});
  assert.equal(none.status, 'no_change'); assert.deepEqual(none.combatant.conditions.map(x => x.conditionId), ['frightened']);
  // kayıt kimliğiyle hedefli kaldırma: aynı türden iki kaynaklı koşuldan yalnızca biri
  let d = mk();
  d = addCond(d, 'poisoned', { kind: 'manual' }, { eventId: 'rm-add-0003' }).combatant; d = addCond(d, 'poisoned', { kind: 'manual' }, { eventId: 'rm-add-0004' }).combatant;
  const one = E.applyEvent(d, ev('condition_remove', { conditionId: 'poisoned', recordId: d.conditions[0].id }, { eventId: 'rm-ev-0003' }), {});
  assert.equal(one.combatant.conditions.length, 1); assert.equal(one.combatant.conditions[0].id, d.conditions[1].id);
});

test('#29 [D] turn_started/turn_ended yalnızca endActorId eşleştiğinde sona erdirir; başka aktörün turu tüm NPC durumlarını bitirmez', () => {
  const order = [PLAYER_A, ORC_ID, PLAYER_B];
  const endAfterOrcTurn = { kind: 'rounds', amount: 1, endEvent: 'turn_ended', endActorId: ORC_ID, endTiming: 'after' };
  // Senaryo 1: uygulama anında Orc'un turu HENÜZ gelmedi (sıra: oyuncu A oynuyor) → ilk turn_ended aynı round'da biter
  let c = addCond(mk(), 'poisoned', endAfterOrcTurn, { eventId: 'turn-add-0001', ctx: ctxOf(order, 0) }).combatant;
  assert.equal(c.conditions[0].duration.expiresAtRound, 2);
  c = E.applyEvent(c, turnEv('turn_ended', PLAYER_A, 2), {}).combatant; assert.equal(c.conditions.length, 1, 'başka oyuncunun tur sonu bitirmemeli');
  c = E.applyEvent(c, turnEv('turn_ended', PLAYER_B, 2), {}).combatant; assert.equal(c.conditions.length, 1);
  c = E.applyEvent(c, turnEv('turn_started', ORC_ID, 2), {}).combatant; assert.equal(c.conditions.length, 1, 'turn_started, turn_ended süresini bitirmemeli');
  const ended = E.applyEvent(c, turnEv('turn_ended', ORC_ID, 2), {});
  assert.equal(ended.combatant.conditions.length, 0); assert.equal(ended.emittedEvents[0].reason, 'duration_ended');
  // Senaryo 2: Orc'un KENDİ turunda uygulanır → "sonraki turu"nun sonunda (round 3) biter (mevcut tur sayılmaz)
  let d = addCond(mk(), 'poisoned', endAfterOrcTurn, { eventId: 'turn-add-0002', ctx: ctxOf(order, 1) }).combatant;
  assert.equal(d.conditions[0].duration.expiresAtRound, 3);
  d = E.applyEvent(d, turnEv('turn_ended', ORC_ID, 2, 430, 'orc-end-r2-b'), {}).combatant; assert.equal(d.conditions.length, 1);
  assert.equal(E.applyEvent(d, turnEv('turn_ended', ORC_ID, 3, 436, 'orc-end-r3-b'), {}).combatant.conditions.length, 0);
  // Senaryo 3: kaynak aktörün turu başında biten koşul (endActorId = kaynak oyuncu)
  const untilSourceStarts = { kind: 'until_event', endEvent: 'turn_started', endActorId: PLAYER_A };
  let k = addCond(mk(), 'charmed', untilSourceStarts, { eventId: 'turn-add-0003', ctx: ctxOf(order, 1) }).combatant;
  assert.equal(E.applyEvent(k, turnEv('turn_started', ORC_ID, 3, 440, 'own-start-r3'), {}).combatant.conditions.length, 1, 'hedefin kendi turu kaynağın turu değildir');
  assert.equal(E.applyEvent(k, turnEv('turn_started', PLAYER_B, 3, 440, 'b-start-r3'), {}).combatant.conditions.length, 1);
  assert.equal(E.applyEvent(k, turnEv('turn_started', PLAYER_A, 3, 440, 'a-start-r3'), {}).combatant.conditions.length, 0);
  // Çoklu durum: yalnızca eşleşen endActorId olanlar biter
  let m = mk();
  m = addCond(m, 'poisoned', { kind: 'until_event', endEvent: 'turn_ended', endActorId: PLAYER_A }, { eventId: 'multi-0001' }).combatant;
  m = addCond(m, 'frightened', { kind: 'until_event', endEvent: 'turn_ended', endActorId: PLAYER_B }, { eventId: 'multi-0002' }).combatant;
  m = addCond(m, 'charmed', { kind: 'manual' }, { eventId: 'multi-0003' }).combatant;
  const after = E.applyEvent(m, turnEv('turn_ended', PLAYER_A, 2, 430, 'multi-end-a'), {}).combatant;
  assert.deepEqual(after.conditions.map(x => x.conditionId).sort(), ['charmed', 'frightened']);
  // sıra bilgisi yoksa uzun süren tarafta güvenli varsayım ve açık not
  const unknown = addCond(mk(), 'poisoned', endAfterOrcTurn, { eventId: 'turn-add-0004' });
  assert.equal(unknown.combatant.conditions[0].duration.expiresAtRound, 3); assert.equal(unknown.assumptions.length, 1);
});

test('#29b [D] round_started: yalnızca appliedRound+amount eşiğinde sona erer; round sayacı geriye gitmez', () => {
  let c = addCond(mk(), 'prone', { kind: 'rounds', amount: 2 }, { eventId: 'rnd-add-0001' }).combatant; // round 2 → eşik 4
  const roundEv = (r, id) => ev('round_started', {}, { round: r, t: 440, eventId: id });
  c = E.applyEvent(c, roundEv(3, 'rnd-r3-0001'), {}).combatant; assert.equal(c.conditions.length, 1);
  c = E.applyEvent(c, roundEv(4, 'rnd-r4-0001'), {}).combatant; assert.equal(c.conditions.length, 0);
});

test('#30 [D] Oyun saati süresi YALNIZCA game_time_seconds artışıyla biter; cihaz saatine bakılmaz', () => {
  const realNow = Date.now;
  Date.now = () => 9_999_999_999_999; // cihaz saati çok ileri: etkisi OLMAMALI
  try {
    let c = addCond(mk(), 'poisoned', { kind: 'seconds', amount: 60 }, { eventId: 'time-add-0001', t: 420 }).combatant;
    assert.equal(c.conditions[0].duration.expiresAtGameTimeSeconds, 480);
    const adv = (t, id) => ev('time_advanced', { toGameTimeSeconds: t }, { t, eventId: id });
    let r = E.applyEvent(c, adv(479, 'time-adv-0479'), {}); assert.equal(r.status, 'no_change'); assert.equal(r.combatant.conditions.length, 1, '479 sn: henüz bitmemeli');
    r = E.applyEvent(c, adv(480, 'time-adv-0480'), {}); assert.equal(r.status, 'applied'); assert.equal(r.combatant.conditions.length, 0, '480 sn: bitmeli');
    assert.equal(r.emittedEvents[0].reason, 'duration_ended');
    // round tabanlı süre oyun saatiyle bitmez
    const rr = addCond(mk(), 'prone', { kind: 'rounds', amount: 2 }, { eventId: 'time-add-0002' }).combatant;
    assert.equal(E.applyEvent(rr, adv(99999, 'time-adv-big'), {}).combatant.conditions.length, 1);
    // aynı koşulu başka bir olay (iyileştirme) sırasında lazily süpürme: olay zamanı kullanılır, cihaz saati değil
    const late = E.applyEvent(c, ev('healing', { amount: 1 }, { t: 600, eventId: 'time-heal-0001' }), {});
    assert.equal(late.combatant.conditions.length, 0);
    const early = E.applyEvent(c, ev('healing', { amount: 1 }, { t: 450, eventId: 'time-heal-0002' }), {});
    assert.equal(early.combatant.conditions.length, 1);
  } finally { Date.now = realNow; }
});

test('#31 [D] Kurtarmayla biten koşul: ability/DC/tekrar zamanı/başarıda sona erme kuralı saklanır; bekleyen kurtarma raporlanır', () => {
  const save = { ability: 'wis', dc: 13, timing: 'turn_end', repeat: true, endsOnSuccess: true };
  const base = mk({ savingThrowBonuses: { wis: 3 } });
  let c = addCond(base, 'frightened', { kind: 'manual' }, { eventId: 'save-add-0001', payload: { saveToEnd: save } }).combatant;
  assert.deepEqual(c.conditions[0].saveToEnd, save);
  // tur sonunda bekleyen kurtarma (zar atma motorda YOK; çağıran atar)
  const t = E.applyEvent(c, turnEv('turn_ended', ORC_ID, 2, 430, 'save-te-0001'), {});
  assert.equal(t.pendingSaves.length, 1); assert.deepEqual({ ...t.pendingSaves[0], conditionRecordId: 'x' }, { conditionRecordId: 'x', conditionId: 'frightened', ability: 'wis', dc: 13, bonus: 3, bonusSource: 'stat_block', warning: null, repeat: true, endsOnSuccess: true });
  assert.equal(E.applyEvent(c, turnEv('turn_ended', PLAYER_A, 2, 430, 'save-te-0002'), {}).pendingSaves.length, 0, 'başka aktörün turunda kurtarma istenmez');
  const rid = c.conditions[0].id;
  const sv = (o, id) => ev('saving_throw_resolved', Object.assign({ ability: 'wis', total: 15, dc: 13, success: true, conditionRecordId: rid }, o), { eventId: id });
  // başarısız + repeat=true: sürer
  let fail = E.applyEvent(c, sv({ total: 9, success: false }, 'save-r-0001'), {}); assert.equal(fail.combatant.conditions.length, 1);
  // başarılı + endsOnSuccess: biter
  const ok = E.applyEvent(c, sv({}, 'save-r-0002'), {}); assert.equal(ok.combatant.conditions.length, 0); assert.equal(ok.emittedEvents[0].reason, 'save_succeeded');
  // yanlış DC/yetenek ile bitirilemez; tutarsız success reddedilir; olmayan kayıt reddedilir
  assert.equal(E.applyEvent(c, sv({ dc: 10 }, 'save-r-0003'), {}).code, 'SAVE_MISMATCH');
  assert.equal(E.applyEvent(c, sv({ ability: 'str' }, 'save-r-0004'), {}).code, 'SAVE_MISMATCH');
  assert.equal(E.applyEvent(c, sv({ total: 5, success: true }, 'save-r-0005'), {}).code, 'SAVE_INCONSISTENT');
  assert.equal(E.applyEvent(c, sv({ conditionRecordId: 'yok' }, 'save-r-0006'), {}).code, 'RECORD_NOT_FOUND');
  // repeat=false: tek hak kullanılınca kural kalkar
  const once = addCond(base, 'frightened', { kind: 'manual' }, { eventId: 'save-add-0002', payload: { saveToEnd: { ...save, repeat: false } } }).combatant;
  const used = E.applyEvent(once, ev('saving_throw_resolved', { ability: 'wis', total: 4, dc: 13, success: false, conditionRecordId: once.conditions[0].id }, { eventId: 'save-r-0007' }), {});
  assert.equal(used.combatant.conditions[0].saveToEnd, null);
  // stat bloğunda bonus yoksa: yalnızca yetenek değiştiricisi, yeterlilik UYDURULMAZ ve uyarı verilir
  const noBonus = E.getSavingThrowBonus(mk({ abilityScores: { wis: 16 } }), 'wis');
  assert.deepEqual(noBonus, { bonus: 3, source: 'ability_modifier', assumed: true, warning: 'savingThrowBonuses.wis yok: yalnızca yetenek değiştiricisi kullanıldı; yeterlilik varsayılmadı.' });
  // geçersiz kurtarma kuralı reddedilir
  const badRule = E.applyEvent(mk(), ev('condition_add', { conditionId: 'poisoned', duration: { kind: 'manual' }, saveToEnd: { ability: 'xyz', dc: 13, timing: 'turn_end' } }, { eventId: 'save-add-bad' }), {});
  assert.equal(badRule.code, 'SAVE_RULE_INVALID');
});

test('#32 [D] effect_expired ve combat_ended olayları tekilleştirilir (ledger) ve doğal olarak idempotenttir', () => {
  // effect_expired: etki + bağlı koşul
  const eff = E.applyEvent(mk(), ev('effect_applied', { name: 'Korkutucu Aura', duration: { kind: 'manual' }, effect: { conditionsAdd: ['Korkmuş'] } }, { eventId: 'exp-add-0001' }), {}).combatant;
  assert.equal(eff.activeEffects.length, 1); assert.equal(eff.conditions[0].source.effectId, eff.activeEffects[0].id);
  const ledger = E.createMemoryLedger();
  const exp = ev('effect_expired', { effectId: eff.activeEffects[0].id }, { eventId: 'exp-ev-0001' });
  const first = E.applyEvent(eff, exp, { ledger }); ledger.record(first.ledgerEntry);
  assert.equal(first.combatant.activeEffects.length, 0); assert.equal(first.combatant.conditions.length, 0, 'bağlı koşul da kalkmalı');
  const again = E.applyEvent(first.combatant, exp, { ledger }); assert.equal(again.status, 'already_applied');
  // ledger olmadan bile ikinci kez no_change (kayıt yok)
  const noLedger = E.applyEvent(first.combatant, ev('effect_expired', { effectId: eff.activeEffects[0].id }, { eventId: 'exp-ev-0002' }), {}); assert.equal(noLedger.status, 'no_change');
  // combat_ended
  let c = addCond(mk(), 'stunned', { kind: 'until_event', endEvent: 'combat_ended' }, { eventId: 'ce-add-0001' }).combatant;
  c = addCond(c, 'prone', { kind: 'rounds', amount: 5 }, { eventId: 'ce-add-0002' }).combatant; // round 2 → eşik 7
  const ce = ev('combat_ended', {}, { round: 4, t: 450, eventId: 'ce-ev-0001' });
  const l2 = E.createMemoryLedger(); const r1 = E.applyEvent(c, ce, { ledger: l2 }); l2.record(r1.ledgerEntry);
  assert.deepEqual(r1.combatant.conditions.map(x => x.conditionId), ['prone']); // stunned bitti
  assert.equal(r1.combatant.conditions[0].duration.kind, 'seconds'); assert.equal(r1.combatant.conditions[0].duration.amount, 18); // (7-4)=3 round × 6 sn
  assert.equal(r1.combatant.conditions[0].duration.expiresAtGameTimeSeconds, 468);
  assert.equal(E.applyEvent(r1.combatant, ce, { ledger: l2 }).status, 'already_applied');
  assert.equal(E.applyEvent(r1.combatant, ev('combat_ended', {}, { round: 4, t: 450, eventId: 'ce-ev-0002' }), {}).status, 'no_change', 'yeni eventId ile bile ikinci combat_ended durumu bozmaz');
});

// ---------------------------------------------------------------- E. Bileşik eşya sonuçları
const failedSaveOutcome = (over = {}) => Object.assign({ kind: 'damage_and_condition', amount: 10, damageType: 'poison', condition: 'Zehirlenmiş', durationSeconds: 0, targetScope: 'selected', targetName: 'Ork Akıncı 1', source: 'Zehirli Hançer', magical: true }, over);
const baseCtx = (id, extra = {}) => Object.assign({ eventId: id, gameTimeSeconds: 420, round: 2, turnId: 'savas-a1b2c3', roomCode: ROOM }, extra);

test('#33 [E] Başarısız kurtarma sonucu damage_and_condition: hasar + koşul TEK atomik güncellemede; tek olay, tek ledger kaydı', () => {
  const r = E.applyOutcomeToCombatant(mk(), failedSaveOutcome({ durationSeconds: 60 }), baseCtx('comp-eventid-01'));
  assert.ok(r.ok); assert.equal(r.status, 'applied');
  assert.equal(hp(r.combatant).current, 5); assert.equal(r.combatant.conditions.length, 1); assert.equal(r.combatant.conditions[0].conditionId, 'poisoned');
  assert.equal(r.event.eventType, 'damage_and_condition'); assert.equal(r.ledgerEntry.eventId, 'comp-eventid-01');
  assert.deepEqual(r.emittedEvents.map(e => e.type), ['damage_taken', 'condition_added']);
  // atomiklik: koşul kısmı reddedilirse HASAR DA uygulanmaz
  const base = mk();
  const badDur = E.applyOutcomeToCombatant(base, failedSaveOutcome({ durationSpec: { kind: 'instant' } }), baseCtx('comp-eventid-02'));
  assert.equal(badDur.status, 'rejected'); assert.equal(badDur.code, 'DURATION_INVALID'); assert.equal(hp(badDur.combatant).current, 15); assert.equal(badDur.ledgerEntry, null);
  const full = mk({ conditions: Array.from({ length: 40 }, (_, i) => ({ id: 'c' + i, conditionId: 'prone', displayName: 'Yere Serilmiş', source: { actorId: null, name: 'x', itemInstanceId: null, effectId: null, eventId: null }, appliedAtGameTimeSeconds: 0, appliedAtRound: null, duration: { kind: 'manual', amount: null, unit: null, endEvent: null, endActorId: null, endTiming: null, expiresAtGameTimeSeconds: null }, saveToEnd: null })) });
  const limit = E.applyOutcomeToCombatant(full, failedSaveOutcome(), baseCtx('comp-eventid-03'));
  assert.equal(limit.status, 'rejected'); assert.equal(limit.code, 'LIMIT_EXCEEDED'); assert.equal(hp(limit.combatant).current, 15);
});

test('#34 [E] Başarılı kurtarmada A16.15\'in ürettiği hasar politikası uygulanır; koşul eklenmez', () => {
  const resolution = { kind: 'save_damage_condition', dc: 13, ability: 'con', dice: '2d6', damageType: 'poison', success: 'half', condition: 'Zehirlenmiş', duration: '1 tur', targetType: 'selected' };
  // A16.15 resolveInventoryStructuredAction() biçimleri (birebir alan adları)
  const failed = { target: 'Ork Akıncı 1', targetScope: 'selected', success: false, rawDamage: 10, damage: 10, outcome: failedSaveOutcome(), text: '...' };
  const passed = { target: 'Ork Akıncı 1', targetScope: 'selected', success: true, rawDamage: 10, damage: 5, outcome: { kind: 'damage', amount: 5, damageType: 'poison', targetScope: 'selected', targetName: 'Ork Akıncı 1', source: 'Zehirli Hançer', magical: true }, text: '...' };
  const f = E.applyOutcomeToCombatant(mk(), Adapter.buildOutcomeFromAction({ result: failed, resolution, itemName: 'Zehirli Hançer', sourceActorId: PLAYER_A }), baseCtx('succ-eventid-01'));
  assert.equal(hp(f.combatant).current, 5); assert.equal(f.combatant.conditions.length, 1);
  assert.deepEqual({ kind: f.combatant.conditions[0].duration.kind, amount: f.combatant.conditions[0].duration.amount }, { kind: 'rounds', amount: 1 }, 'A16.15 "1 tur" süresini 0 sn sayar; adapter metinden round süresi çıkarır');
  const s = E.applyOutcomeToCombatant(mk(), Adapter.buildOutcomeFromAction({ result: passed, resolution, itemName: 'Zehirli Hançer', sourceActorId: PLAYER_A }), baseCtx('succ-eventid-02'));
  assert.equal(hp(s.combatant).current, 10); assert.equal(s.combatant.conditions.length, 0); assert.equal(s.event.eventType, 'damage');
  // sızıntı koruması: 'damage' sonucunda başıboş condition alanı koşul EKLEMEZ
  const stray = E.applyOutcomeToCombatant(mk(), { kind: 'damage', amount: 3, damageType: 'poison', condition: 'Zehirlenmiş', targetScope: 'selected', source: 'X', magical: true }, baseCtx('succ-eventid-03'));
  assert.equal(stray.combatant.conditions.length, 0);
  // self kapsamı savaşçıya uygulanmaz (oyuncu yolu)
  const self = E.applyOutcomeToCombatant(mk(), { ...passed.outcome, targetScope: 'self' }, baseCtx('succ-eventid-04'));
  assert.equal(self.code, 'SCOPE_INVALID'); assert.equal(self.changed, false);
});

test('#35 [E] Koşul bağışıklığı hasar almaya engel olmadan YALNIZCA koşul kısmını engeller (ve tersi: hasar bağışıklığı koşulu engellemez)', () => {
  const immuneCond = E.applyOutcomeToCombatant(mk({ defenses: { conditionImmunities: ['poisoned'] } }), failedSaveOutcome(), baseCtx('imm-eventid-01'));
  assert.equal(hp(immuneCond.combatant).current, 5); assert.equal(immuneCond.combatant.conditions.length, 0); assert.equal(immuneCond.blocked.length, 1); assert.equal(immuneCond.status, 'applied');
  const immuneDmg = E.applyOutcomeToCombatant(mk({ defenses: { damageImmunities: ['poison'] } }), failedSaveOutcome(), baseCtx('imm-eventid-02'));
  assert.equal(hp(immuneDmg.combatant).current, 15); assert.equal(immuneDmg.combatant.conditions.length, 1);
});

test('#36 [E] damage + condition_add iki FARKLI eventId ile de gelse aynı eylem (actionRunId) için tekrarlı uygulama engellenir', () => {
  const ledger = E.createMemoryLedger();
  const RUN = 'run-7c5f-0001';
  const d1 = ev('damage', { amount: 6, damageType: 'poison' }, { eventId: 'act-dmg-0001', actionRunId: RUN });
  const c1 = ev('condition_add', { conditionId: 'poisoned', duration: { kind: 'manual' } }, { eventId: 'act-cond-0001', actionRunId: RUN });
  let c = mk();
  for (const e of [d1, c1]) { const r = E.applyEvent(c, e, { ledger }); assert.equal(r.status, 'applied'); ledger.record(r.ledgerEntry); c = r.combatant; }
  assert.equal(hp(c).current, 9); assert.equal(c.conditions.length, 1);
  // yeniden deneme: YENİ eventId'ler, aynı actionRunId
  const d2 = ev('damage', { amount: 6, damageType: 'poison' }, { eventId: 'act-dmg-0002', actionRunId: RUN });
  const c2 = ev('condition_add', { conditionId: 'poisoned', duration: { kind: 'manual' } }, { eventId: 'act-cond-0002', actionRunId: RUN });
  for (const e of [d2, c2]) { const r = E.applyEvent(c, e, { ledger }); assert.equal(r.status, 'already_applied'); assert.equal(r.code, 'ALREADY_APPLIED_ACTION'); assert.equal(r.duplicateOf, 'actionRun'); assert.deepEqual(r.combatant, c); }
  // bileşik olay da aynı eylemin tekrarını yakalar
  const comp = ev('damage_and_condition', { amount: 6, damageType: 'poison', conditionId: 'poisoned', duration: { kind: 'manual' } }, { eventId: 'act-comp-0001', actionRunId: RUN });
  assert.equal(E.applyEvent(c, comp, { ledger }).status, 'already_applied');
  // farklı actionRunId yeni bir eylemdir
  const fresh = ev('damage', { amount: 2, damageType: 'poison' }, { eventId: 'act-dmg-0003', actionRunId: 'run-7c5f-0002' });
  assert.equal(E.applyEvent(c, fresh, { ledger }).status, 'applied');
  // farklı hasar türü aynı eylemde ayrı bir etkidir
  const other = ev('damage', { amount: 2, damageType: 'fire' }, { eventId: 'act-dmg-0004', actionRunId: RUN });
  assert.equal(E.applyEvent(c, other, { ledger }).status, 'applied');
});

test('#37 [E] healing/temporary_hp/condition_add/condition_remove/apply_effect aynı hedef yönlendirme katmanını kullanır (savaşçı→apply RPC, oyuncu→mevcut A16.15 yolu)', async () => {
  const w = makeWorld(); const gm = w.gm(); const member = w.member(PLAYER_B);
  await gm.upsertCombatant(mk({ hp: { current: 5, maximum: 15, temporary: 0 } }), null);
  const snap = snapshot();
  const base = { source: 'Test Eşyası' };
  const outcomes = [
    { kind: 'healing', amount: 4, targetScope: 'selected', ...base }, { kind: 'temporary_hp', amount: 6, targetScope: 'selected', ...base },
    { kind: 'condition_add', condition: 'Korkmuş', duration: '1 dakika', targetScope: 'selected', ...base }, { kind: 'condition_remove', condition: 'Korkmuş', targetScope: 'selected', ...base },
    { kind: 'apply_effect', name: 'Taş Deri', effects: { grants: { damageResistances: ['slashing'] } }, duration: '1 saat', targetScope: 'selected', ...base },
    { kind: 'damage', amount: 3, damageType: 'fire', targetScope: 'selected', magical: true, ...base }, failedSaveOutcome()
  ];
  w.backend.calls.length = 0;
  let i = 0;
  for (const o of outcomes) {
    i++;
    const r = await member.routeOutcome({ targetRef: { kind: 'combatant', actorId: ORC_ID }, outcome: o, actionRunId: 'run-route-' + i, snapshot: snap });
    assert.equal(r.ok, true, o.kind + ': ' + r.code + ' ' + r.message); assert.equal(r.route, 'combatant'); assert.ok(['applied', 'no_change'].includes(r.status));
    const p = await member.routeOutcome({ targetRef: { kind: 'player', playerId: PLAYER_A }, outcome: { ...o, targetScope: 'self' }, actionRunId: 'run-route-p' + i, snapshot: snap });
    assert.equal(p.route, 'player'); assert.equal(p.applied, false);
  }
  const names = new Set(w.backend.calls.map(c => c.name));
  assert.deepEqual([...names].sort(), ['dnd_apply_room_combatant_event_v1', 'dnd_get_room_combatants_v1']);
  const list = (await member.listCombatants()).combatants[0];
  // 5 Can +4 iyileşme = 9; Geçici Can 6; ateş 3 → Geçici Can 3; zehir 10 → 3'ü Geçici Can, 7'si Can → Can 2
  assert.equal(list.statBlock.hitPoints.current, 2); assert.equal(list.statBlock.hitPoints.temporary, 0);
  assert.equal(list.activeEffects.length, 1); assert.deepEqual(list.conditions.map(c => c.conditionId), ['poisoned']);
  assert.equal(list.revision, 7, 'her uygulanan olay revizyonu 1 artırmalı (Korkmuş ekle/kaldır dahil)');
});
