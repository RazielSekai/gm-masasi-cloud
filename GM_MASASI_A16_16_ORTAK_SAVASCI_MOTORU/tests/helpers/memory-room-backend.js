'use strict';
/*
 * ÖNERİLEN dört RPC'nin BELLEK İÇİ REFERANS MODELİ (test yardımcısı).
 *
 * ÖNEMLİ: Bu dosya SQL değildir ve SQL'in doğru çalıştığını KANITLAMAZ. Önerilen SQL'in
 * (supabase/proposed/...) iş kurallarını — yetkilendirme, oda izolasyonu, idempotency,
 * optimistic concurrency, tek-transaction atomikliği — bağımsız biçimde modelleyerek adapter'ı ve
 * kabul senaryolarını sınamayı sağlar. Gerçek Postgres'te çalıştırma, DB sözleşmesi doğrulandıktan
 * sonra supabase/proposed/verify_room_combatants_v1.sql ile yapılmalıdır (bu ortamda ÇALIŞTIRILAMADI).
 *
 * Her mantık parçası SQL'deki karşılığıyla aynı sırada ve aynı hata kodlarıyla yazılmıştır.
 */
const ACTOR_RE = /^npc:[a-z0-9][a-z0-9_-]{1,78}$/;
const TOP_KEYS = ['schemaVersion', 'actorId', 'name', 'entityKind', 'disposition', 'awareOfParty', 'statBlock', 'defenses', 'conditions', 'activeEffects', 'resources', 'lifecycle', 'metadata', 'revision'];
const MEMBER_EVENTS = ['damage', 'damage_and_condition', 'healing', 'temporary_hp', 'condition_add', 'condition_remove', 'effect_applied'];
const GM_EVENTS = ['saving_throw_resolved', 'turn_started', 'turn_ended', 'round_started', 'time_advanced', 'effect_expired', 'combat_ended'];
const clone = x => (x === undefined ? undefined : JSON.parse(JSON.stringify(x)));
const canon = v => Array.isArray(v) ? '[' + v.map(canon).join(',') + ']' : (v && typeof v === 'object') ? '{' + Object.keys(v).sort().map(k => JSON.stringify(k) + ':' + canon(v[k])).join(',') + '}' : JSON.stringify(v);
const isInt = (x, lo, hi) => Number.isInteger(x) && x >= lo && x <= hi;
const isObj = x => x !== null && typeof x === 'object' && !Array.isArray(x);

function fail(code, message) { const e = new Error('dnd_combatant:' + code + (message ? ' ' + message : '')); e.code = code; return e; }

// SQL "sunucu çekirdek doğrulaması" S1..S12 ile birebir aynı kurallar (tam şema doğrulaması istemcidedir).
function coreValidateCombatant(rec) {
  if (!isObj(rec)) return 'S1: kayıt nesne olmalı';
  const keys = Object.keys(rec);
  for (const k of keys) if (!TOP_KEYS.includes(k)) return 'S2: tanımsız üst düzey alan: ' + k;
  for (const k of TOP_KEYS) if (!(k in rec)) return 'S2: zorunlu alan eksik: ' + k;
  if (rec.schemaVersion !== 1) return 'S3: schemaVersion 1 olmalı';
  if (typeof rec.actorId !== 'string' || !ACTOR_RE.test(rec.actorId)) return 'S4: actorId biçimi geçersiz';
  if (typeof rec.name !== 'string' || rec.name.length < 1 || rec.name.length > 100) return 'S5: name 1..100';
  if (!['npc', 'monster', 'summon'].includes(rec.entityKind) || !['friendly', 'neutral', 'hostile'].includes(rec.disposition) || typeof rec.awareOfParty !== 'boolean') return 'S6: entityKind/disposition/awareOfParty geçersiz';
  const sb = rec.statBlock;
  if (!isObj(sb) || !isInt(sb.armorClass, 0, 40) || !isObj(sb.hitPoints) || !isObj(sb.abilityScores)) return 'S7: statBlock geçersiz';
  const h = sb.hitPoints;
  if (!isInt(h.current, 0, 99999) || !isInt(h.maximum, 1, 99999) || !isInt(h.temporary, 0, 99999) || h.current > h.maximum) return 'S7: hitPoints geçersiz';
  for (const a of ['str', 'dex', 'con', 'int', 'wis', 'cha']) if (!isInt(sb.abilityScores[a], 1, 30)) return 'S7: abilityScores.' + a + ' geçersiz';
  const d = rec.defenses;
  if (!isObj(d)) return 'S8: defenses nesne olmalı';
  for (const k of ['damageResistances', 'damageImmunities', 'damageVulnerabilities', 'conditionImmunities']) if (!Array.isArray(d[k])) return 'S8: defenses.' + k + ' dizi olmalı';
  if (!Array.isArray(rec.conditions) || rec.conditions.length > 40 || !Array.isArray(rec.activeEffects) || rec.activeEffects.length > 60 || !Array.isArray(rec.resources) || rec.resources.length > 40) return 'S9: dizi sınırları aşıldı';
  if (!isObj(rec.lifecycle) || !['active', 'unconscious', 'dead', 'defeated', 'removed'].includes(rec.lifecycle.state) || !['dead', 'unconscious', 'defeated', 'death_saves', 'manual'].includes(rec.lifecycle.zeroHpPolicy)) return 'S10: lifecycle geçersiz';
  if (!isObj(rec.metadata)) return 'S11: metadata nesne olmalı';
  if (JSON.stringify(rec).length > 262144) return 'S12: kayıt 256 KB sınırını aşıyor';
  return null;
}
function staticView(r) {
  const sb = clone(r.statBlock); sb.hitPoints = { maximum: sb.hitPoints.maximum };
  return canon({ schemaVersion: r.schemaVersion, actorId: r.actorId, name: r.name, entityKind: r.entityKind, disposition: r.disposition, awareOfParty: r.awareOfParty, defenses: r.defenses, metadata: r.metadata, statBlock: sb, zeroHpPolicy: r.lifecycle.zeroHpPolicy });
}
function deltaProblem(type, oldR, newR) {
  const o = oldR.statBlock.hitPoints, n = newR.statBlock.hitPoints;
  if (type === 'damage' || type === 'damage_and_condition') return (n.current <= o.current && n.temporary <= o.temporary) ? null : 'hasar olayı Can/Geçici Can artıramaz';
  if (type === 'healing') return (n.current >= o.current && n.temporary === o.temporary) ? null : 'iyileştirme olayı Can azaltamaz/Geçici Can değiştiremez';
  if (type === 'temporary_hp') return (n.current === o.current && n.temporary >= o.temporary) ? null : 'geçici Can olayı yalnızca Geçici Can artırabilir';
  return (n.current === o.current && n.temporary === o.temporary) ? null : type + ' olayı Can/Geçici Can değiştiremez';
}
// SQL'deki tekrar-koruma anahtarı türetmesi (lower(btrim())).
function dedupeKeys(ev) {
  if (!ev.actionRunId) return [];
  const p = ev.payload || {}; const s = x => String(x === undefined || x === null ? '' : x).trim().toLowerCase();
  const base = ev.actionRunId + '|';
  const dmg = base + 'damage|' + ev.targetActorId + '|' + s(p.damageType), cond = base + 'condition_add|' + ev.targetActorId + '|' + s(p.conditionId);
  switch (ev.eventType) {
    case 'damage': return [dmg];
    case 'condition_add': return [cond];
    case 'damage_and_condition': return [dmg, cond];
    case 'condition_remove': return [base + 'condition_remove|' + ev.targetActorId + '|' + s(p.conditionId)];
    case 'healing': case 'temporary_hp': return [base + ev.eventType + '|' + ev.targetActorId + '|'];
    case 'effect_applied': return [base + 'effect_applied|' + ev.targetActorId + '|' + s(p.name)];
    default: return [];
  }
}

function createBackend(options) {
  const hooks = Object.assign({ latencyTicks: 1, failBeforeCommit: false }, options || {});
  const rooms = new Map();
  const calls = [];
  function addRoom(r) { rooms.set(r.code, { id: r.id || 'room-' + r.code, code: r.code, inviteKey: r.inviteKey, gmKey: r.gmKey, members: new Set(r.members), combatants: new Map(), ledger: new Map(), dedupe: new Map() }); }
  function room(code) { const r = rooms.get(code); if (!r) throw fail('unauthorized'); return r; }
  function member(r, a) { if (!(a.p_invite_key && r.inviteKey === a.p_invite_key && r.members.has(a.p_member_id))) throw fail('unauthorized'); }
  function gm(r, a) { if (!(a.p_gm_key && r.gmKey === a.p_gm_key)) throw fail('unauthorized'); }
  const out = (row) => { const c = clone(row.record); c.revision = row.revision; return c; };

  async function rpc(name, args) {
    calls.push({ name, args: clone(args) });
    for (let i = 0; i < hooks.latencyTicks; i++) await Promise.resolve();
    const a = clone(args) || {};
    const r = room(a.p_room_code);
    switch (name) {
      case 'dnd_get_room_combatants_v1': {
        member(r, a);
        return { room_code: r.code, contract: 'combatant.v1', combatants: [...r.combatants.values()].sort((x, y) => x.record.actorId < y.record.actorId ? -1 : 1).map(out) };
      }
      case 'dnd_upsert_room_combatant_v1': {
        gm(r, a);
        const rec = a.p_combatant; const bad = coreValidateCombatant(rec);
        if (bad) return { status: 'rejected', code: 'invalid_combatant', message: bad };
        const cur = r.combatants.get(rec.actorId);
        const body = clone(rec); delete body.revision;
        if (a.p_expected_revision === null || a.p_expected_revision === undefined) {
          if (cur) return { status: 'rejected', code: 'actor_exists', message: 'Bu odada aynı actorId zaten var.' };
          r.combatants.set(rec.actorId, { record: body, revision: 0 });
          return { status: 'saved', combatant: out(r.combatants.get(rec.actorId)), revision: 0 };
        }
        if (!cur) return { status: 'rejected', code: 'not_found', message: 'Güncellenecek savaşçı yok.' };
        if (cur.revision !== a.p_expected_revision) return { status: 'stale_revision', code: 'stale_revision', combatant: out(cur) };
        r.combatants.set(rec.actorId, { record: body, revision: cur.revision + 1 });
        return { status: 'saved', combatant: out(r.combatants.get(rec.actorId)), revision: cur.revision + 1 };
      }
      case 'dnd_remove_room_combatant_v1': {
        gm(r, a);
        const cur = r.combatants.get(a.p_actor_id);
        if (!cur) return { status: 'rejected', code: 'not_found', message: 'Savaşçı yok.' };
        if (cur.record.lifecycle.state === 'removed') return { status: 'removed', combatant: out(cur), revision: cur.revision };
        if (cur.revision !== a.p_expected_revision) return { status: 'stale_revision', code: 'stale_revision', combatant: out(cur) };
        const body = clone(cur.record); body.lifecycle.state = 'removed'; body.lifecycle.removedAtGameTimeSeconds = a.p_removed_at_game_time_seconds === undefined ? null : a.p_removed_at_game_time_seconds;
        r.combatants.set(a.p_actor_id, { record: body, revision: cur.revision + 1 });
        return { status: 'removed', combatant: out(r.combatants.get(a.p_actor_id)), revision: cur.revision + 1 };
      }
      case 'dnd_apply_room_combatant_event_v1': {
        let role;
        if (a.p_gm_key) { gm(r, a); role = 'gm'; } else { member(r, a); role = 'member'; }
        const ev = a.p_event;
        // --- olay çekirdek doğrulaması (SQL E1..E8)
        if (!isObj(ev) || typeof ev.eventId !== 'string' || ev.eventId.length < 8 || ev.eventId.length > 140) throw fail('invalid_event', 'E1 eventId zorunlu (8..140)');
        if (![...MEMBER_EVENTS, ...GM_EVENTS].includes(ev.eventType)) throw fail('invalid_event', 'E2 eventType');
        if (ev.roomCode !== r.code) return { status: 'rejected', code: 'room_mismatch', message: 'Olayın roomCode alanı çağrı odasıyla aynı olmalı.' };
        if (typeof ev.targetActorId !== 'string' || !ACTOR_RE.test(ev.targetActorId)) throw fail('invalid_event', 'E4 targetActorId');
        if (!isObj(ev.payload) || !isObj(ev.source) || !isInt(ev.occurredAtGameTimeSeconds, 0, Number.MAX_SAFE_INTEGER) || !isInt(ev.round, 0, 9999)) throw fail('invalid_event', 'E5 payload/source/zaman');
        if (a.p_expected_revision === null || a.p_expected_revision === undefined) throw fail('invalid_event', 'E6 p_expected_revision zorunlu');
        if (role === 'member' && !MEMBER_EVENTS.includes(ev.eventType)) return { status: 'rejected', code: 'event_not_allowed', message: 'Bu olay türü yalnızca GM anahtarıyla gönderilebilir.' };
        if (role === 'member' && String(ev.source.actorId || '').toLowerCase() !== String(a.p_member_id).toLowerCase()) return { status: 'rejected', code: 'source_mismatch', message: 'Üye olaylarında source.actorId çağıran üyenin kimliği olmalı.' };
        // --- idempotency (oda + eventId)
        const done = r.ledger.get(ev.eventId);
        const cur = r.combatants.get(ev.targetActorId);
        if (done) return { status: 'already_applied', code: 'already_applied', combatant: cur ? out(cur) : null, result: clone(done.result), revision: cur ? cur.revision : null };
        const keys = dedupeKeys(ev);
        for (const k of keys) if (r.dedupe.has(k)) { const first = r.ledger.get(r.dedupe.get(k)); return { status: 'already_applied', code: 'already_applied_action', combatant: cur ? out(cur) : null, result: clone(first && first.result), revision: cur ? cur.revision : null }; }
        // PROBE: p_next_combatant null → yalnızca tekrar sorgusu; hiçbir şey yazılmaz (SQL ile aynı)
        if (a.p_next_combatant === null || a.p_next_combatant === undefined) return { status: 'not_applied', code: 'probe_only', revision: cur ? cur.revision : null, combatant: cur ? out(cur) : null };
        if (!cur) return { status: 'rejected', code: 'not_found', message: 'Hedef savaşçı bu odada yok.' };
        if (cur.revision !== a.p_expected_revision) return { status: 'stale_revision', code: 'stale_revision', combatant: out(cur) };
        const next = a.p_next_combatant; const bad = coreValidateCombatant(next);
        if (bad) return { status: 'rejected', code: 'invalid_combatant', message: bad };
        if (next.actorId !== ev.targetActorId) return { status: 'rejected', code: 'target_mismatch', message: 'p_next_combatant.actorId olay hedefiyle aynı olmalı.' };
        if (cur.record.lifecycle.state === 'removed') return { status: 'rejected', code: 'target_removed', message: 'Çıkarılmış savaşçıya olay uygulanamaz.' };
        if (staticView(cur.record) !== staticView(next)) return { status: 'rejected', code: 'static_fields_changed', message: 'Stat bloğu/savunma/disposition/farkındalık olay yoluyla değiştirilemez; GM upsert kullanılmalı.' };
        const dp = deltaProblem(ev.eventType, cur.record, next);
        if (dp) return { status: 'rejected', code: 'delta_inconsistent', message: dp };
        // --- tek transaction: taslak üzerinde yaz, sonunda commit (hata → hiçbir şey yazılmaz)
        const draft = { combatant: clone(cur), ledger: [ev.eventId, { eventId: ev.eventId, eventType: ev.eventType, targetActorId: ev.targetActorId, result: clone(a.p_result || {}), role }], dedupe: keys.map(k => [k, ev.eventId]) };
        const nextBody = clone(next); delete nextBody.revision;
        const changed = canon(nextBody) !== canon(cur.record);
        draft.combatant = { record: nextBody, revision: changed ? cur.revision + 1 : cur.revision };
        if (hooks.failBeforeCommit) throw fail('simulated_failure', 'commit öncesi hata (test)');
        r.combatants.set(ev.targetActorId, draft.combatant);
        r.ledger.set(draft.ledger[0], draft.ledger[1]);
        draft.dedupe.forEach(([k, id]) => r.dedupe.set(k, id));
        return { status: 'applied', combatant: out(draft.combatant), revision: draft.combatant.revision, result: clone(a.p_result || {}) };
      }
      default: throw fail('unknown_rpc', name);
    }
  }
  return { rpc, addRoom, hooks, calls, _rooms: rooms, MEMBER_EVENTS, GM_EVENTS, coreValidateCombatant, dedupeKeys };
}

module.exports = { createBackend, coreValidateCombatant, dedupeKeys, MEMBER_EVENTS, GM_EVENTS };
