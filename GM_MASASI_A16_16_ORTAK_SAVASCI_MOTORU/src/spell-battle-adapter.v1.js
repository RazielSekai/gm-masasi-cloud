(function (root, factory) {
  if (typeof module === 'object' && module.exports) module.exports = factory();
  else root.GMSpellBattleAdapterV1 = factory();
})(typeof globalThis !== 'undefined' ? globalThis : this, function () {
  'use strict';

  function obj(v) { return v !== null && typeof v === 'object' && !Array.isArray(v); }
  function str(v) { return typeof v === 'string' ? v.trim() : ''; }
  function clone(v) { return JSON.parse(JSON.stringify(v)); }
  function fail(code, message) { return { ok: false, status: 'rejected', code: code, message: message, events: [], results: [] }; }

  function createAdapter(options) {
    var opts = options || {};
    var engine = opts.engine;
    var combatants = opts.combatants;
    var atomicCommit = typeof opts.atomicCommit === 'function' ? opts.atomicCommit : null;
    if (!engine || typeof engine.validateEvent !== 'function' || typeof engine.applyEvent !== 'function' || typeof engine.makeEventId !== 'function') {
      throw new Error('ENGINE_REQUIRED');
    }
    if (!combatants || typeof combatants.listCombatants !== 'function') throw new Error('COMBATANT_READER_REQUIRED');

    async function prepare(args) {
      var a = obj(args) ? args : {};
      var operation = a.operation;
      var context = a.context;
      if (!obj(operation) || operation.state !== 'resolving' || !str(operation.operation_id) || !str(operation.request_digest)) return fail('OPERATION_NOT_RESOLVING', 'Yalnız resolving durumundaki kararlı operation hazırlanabilir.');
      if (!obj(context) || !str(context.roomCode) || context.roomCode !== operation.room_code || !Number.isInteger(context.gameTimeSeconds) || !Number.isInteger(context.round) || typeof context.turnId !== 'string') {
        return fail('AUTHORITATIVE_CONTEXT_REQUIRED', 'Oda, oyun saati, round ve turn bilgisi yetkili snapshot’tan gerekli.');
      }
      if (!Array.isArray(a.events) || !a.events.length || a.events.length > 200) return fail('EVENT_LIST_INVALID', 'Cast için 1–200 typed savaş eventi gerekli.');
      var listed;
      try { listed = await combatants.listCombatants(); } catch (err) { return fail('COMBATANT_READ_FAILED', String(err && err.message || err)); }
      if (!obj(listed) || listed.roomCode !== context.roomCode || !Array.isArray(listed.combatants)) return fail('ROOM_MISMATCH', 'Savaşçı snapshot’ı operation odasıyla eşleşmiyor.');
      var byId = new Map(listed.combatants.map(function (c) { return [c.actorId, clone(c)]; }));
      var ledgers = new Map();
      var events = [];
      var results = [];
      for (var i = 0; i < a.events.length; i++) {
        var draft = a.events[i];
        if (!obj(draft) || !str(draft.effectId) || !str(draft.targetActorId) || !str(draft.eventType) || !obj(draft.payload) || !obj(draft.source)) {
          return fail('EVENT_DRAFT_INVALID', 'Event draft effect/target/type/payload/source alanlarını taşımalı.');
        }
        var event = {
          schemaVersion: 1,
          eventId: engine.makeEventId(['spell', operation.operation_id, draft.effectId, draft.targetActorId, String(i)]),
          eventType: draft.eventType,
          roomCode: context.roomCode,
          targetActorId: draft.targetActorId,
          source: { actorId: draft.source.actorId == null ? null : String(draft.source.actorId),
            name: str(draft.source.name) || 'Büyü etkisi', itemInstanceId: null, effectId: draft.effectId },
          occurredAtGameTimeSeconds: context.gameTimeSeconds,
          turnId: context.turnId,
          round: context.round,
          payload: clone(draft.payload),
        };
        var valid = engine.validateEvent(event);
        if (!valid.valid) return fail('EVENT_INVALID', valid.errors[0].path + ' ' + valid.errors[0].message);
        var current = byId.get(event.targetActorId);
        if (!current) return fail('TARGET_NOT_FOUND', 'Savaşçı hedefi güncel snapshot’ta bulunamadı: ' + event.targetActorId);
        var ledger = ledgers.get(event.targetActorId);
        if (!ledger) { ledger = engine.createMemoryLedger(); ledgers.set(event.targetActorId, ledger); }
        var resolved = engine.applyEvent(current, event, { roomCode: context.roomCode, gameTimeSeconds: context.gameTimeSeconds,
          turnId: context.turnId, round: context.round, combat: context.combat || null, ledger: ledger });
        if (!resolved.ok || resolved.status === 'rejected') return fail(resolved.code || 'EVENT_REJECTED', resolved.message || 'Ortak savaşçı motoru eventi reddetti.');
        byId.set(event.targetActorId, resolved.combatant);
        if (resolved.ledgerEntry) ledger.record(resolved.ledgerEntry);
        events.push(event);
        results.push({ event_id: event.eventId, target_actor_id: event.targetActorId, status: resolved.status,
          changed: resolved.changed, notices: clone(resolved.notices || []), blocked: clone(resolved.blocked || []) });
      }
      return { ok: true, status: 'prepared', operation_id: operation.operation_id, request_digest: operation.request_digest,
        expected_combat_revisions: listed.combatants.reduce(function (out, c) { out[c.actorId] = c.revision; return out; }, {}),
        events: events, results: results, projected_combatants: Array.from(byId.values()) };
    }

    async function commit(prepared, resourceReservation) {
      if (!obj(prepared) || prepared.status !== 'prepared' || !str(prepared.operation_id) || !str(prepared.request_digest) || !Array.isArray(prepared.events)) {
        return fail('PREPARED_CAST_REQUIRED', 'Geçerli prepared cast gerekli.');
      }
      if (!atomicCommit) return fail('ATOMIC_COMMIT_UNAVAILABLE', 'Karakter kaynağı ve tüm savaş event’leri için ortak atomik commit adapter’ı bağlı değil. Hiçbir event gönderilmedi.');
      var response;
      try {
        response = await atomicCommit({ operationId: prepared.operation_id, requestDigest: prepared.request_digest,
          expectedCombatRevisions: clone(prepared.expected_combat_revisions), events: clone(prepared.events),
          resourceReservation: resourceReservation ? clone(resourceReservation) : null });
      } catch (err) { return fail('COMMIT_OUTCOME_UNKNOWN', 'Commit sonucu belirsiz; aynı operation_id/digest ile makbuzu sorgula.'); }
      if (!obj(response) || response.status !== 'committed' || response.requestDigest !== prepared.request_digest ||
          !str(response.transactionId) || !Array.isArray(response.eventIds)) return fail('COMMIT_RECEIPT_INVALID', 'Atomik servis eşleşen commit makbuzu döndürmedi.');
      var expected = prepared.events.map(function (event) { return event.eventId; }).sort();
      var actual = response.eventIds.slice().sort();
      if (expected.length !== actual.length || expected.some(function (id, index) { return id !== actual[index]; })) {
        return fail('COMMIT_EVENT_SET_MISMATCH', 'Commit makbuzundaki event kimlikleri hazırlanan cast ile eşleşmiyor.');
      }
      return { ok: true, status: 'committed', transaction_id: response.transactionId, operation_id: prepared.operation_id,
        request_digest: prepared.request_digest, event_ids: actual, mechanical_result: clone(response.mechanicalResult || prepared.results) };
    }

    return Object.freeze({ prepare: prepare, commit: commit });
  }

  return Object.freeze({ createAdapter: createAdapter });
});