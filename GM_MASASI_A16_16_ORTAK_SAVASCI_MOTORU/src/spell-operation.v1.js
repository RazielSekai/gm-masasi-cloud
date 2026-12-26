(function (root, factory) {
  if (typeof module === 'object' && module.exports) module.exports = factory();
  else root.GMSpellOperationV1 = factory();
})(typeof globalThis !== 'undefined' ? globalThis : this, function () {
  'use strict';

  var VERSION = '1.0.0';
  var STATES = Object.freeze(['requested', 'validated', 'awaiting_input', 'awaiting_reaction', 'resolving',
    'committed', 'rejected', 'interrupted', 'cancelled', 'conflict', 'failed']);
  var TERMINAL = new Set(['committed', 'rejected', 'interrupted', 'cancelled', 'conflict', 'failed']);
  var NEXT = Object.freeze({
    requested: ['validated', 'awaiting_input', 'awaiting_reaction', 'resolving', 'rejected', 'cancelled'],
    validated: ['awaiting_input', 'awaiting_reaction', 'resolving', 'rejected', 'cancelled'],
    awaiting_input: ['validated', 'rejected', 'cancelled'],
    awaiting_reaction: ['resolving', 'interrupted', 'rejected', 'cancelled'],
    resolving: ['committed', 'interrupted', 'conflict', 'failed'],
  });

  function obj(v) { return v !== null && typeof v === 'object' && !Array.isArray(v); }
  function str(v) { return typeof v === 'string' ? v.trim() : ''; }
  function clone(v) { return JSON.parse(JSON.stringify(v)); }
  function deny(code, message, operation) { return { ok: false, code: code, message: message, operation: operation || null }; }

  function create(input) {
    var x = obj(input) ? input : {};
    var operationId = str(x.operation_id), digest = str(x.request_digest);
    if (!operationId || operationId.length > 140) return deny('OPERATION_ID_REQUIRED', 'Kararlı operation_id gerekli.');
    if (!digest || digest.length > 180) return deny('REQUEST_DIGEST_REQUIRED', 'Sabit request_digest gerekli.');
    if (!str(x.room_code) || !str(x.member_id) || !str(x.caster_id) || !str(x.spell_id)) return deny('OPERATION_CONTEXT_REQUIRED', 'Oda, doğrulanmış üye, caster ve spell kimliği gerekli.');
    return { ok: true, operation: {
      schema_version: 1, operation_id: operationId, request_digest: digest,
      room_code: str(x.room_code), member_id: str(x.member_id), caster_id: str(x.caster_id), spell_id: str(x.spell_id),
      state: 'requested', revision: 0, snapshot_revisions: obj(x.snapshot_revisions) ? clone(x.snapshot_revisions) : {},
      slot_reservation: null, reaction_window_id: null, required_inputs: [], roll_receipt_ids: [], event_ids: [],
      terminal_code: null, transitions: []
    } };
  }

  function transition(current, event) {
    if (!obj(current) || !STATES.includes(current.state) || !Number.isInteger(current.revision) || !Array.isArray(current.transitions)) {
      return deny('OPERATION_INVALID', 'Operation kaydı şema dışı.');
    }
    var e = obj(event) ? event : {};
    var eventId = str(e.event_id), eventDigest = str(e.event_digest);
    if (!eventId || !eventDigest) return deny('TRANSITION_IDENTITY_REQUIRED', 'Her durum değişimi için event_id ve event_digest gerekli.', current);
    if (e.operation_id !== current.operation_id || e.request_digest !== current.request_digest) return deny('IDEMPOTENCY_CONFLICT', 'Operation kimliği veya request digest eşleşmiyor.', current);
    var oldEvent = current.transitions.find(function (t) { return t.event_id === eventId; });
    if (oldEvent) {
      if (oldEvent.event_digest !== eventDigest) return deny('TRANSITION_DIGEST_CONFLICT', 'Aynı event_id farklı transition içeriğiyle tekrarlandı.', current);
      return { ok: true, duplicate: true, operation: current };
    }
    if (e.expected_revision !== current.revision) return deny('STALE_OPERATION_REVISION', 'Operation revision güncel değil.', current);
    if (TERMINAL.has(current.state)) return deny('OPERATION_TERMINAL', 'Terminal operation yeniden değiştirilemez.', current);
    if (!STATES.includes(e.to_state) || !(NEXT[current.state] || []).includes(e.to_state)) return deny('TRANSITION_NOT_ALLOWED', 'İşlem durum geçişi izinli değil.', current);
    if (e.to_state === 'committed') {
      var receipt = e.commit_receipt;
      if (!obj(receipt) || !str(receipt.transaction_id) || receipt.request_digest !== current.request_digest || !Array.isArray(receipt.event_ids)) {
        return deny('COMMIT_RECEIPT_INVALID', 'Committed durumu için eşleşen sunucu transaction makbuzu gerekli.', current);
      }
      var expectedEvents = Array.isArray(e.event_ids) ? e.event_ids.map(str).filter(Boolean) : current.event_ids;
      var actualEvents = receipt.event_ids.map(str).filter(Boolean);
      if (expectedEvents.length !== actualEvents.length || expectedEvents.slice().sort().some(function (id, index) { return id !== actualEvents.slice().sort()[index]; })) {
        return deny('COMMIT_EVENT_SET_MISMATCH', 'Commit makbuzundaki event kimlikleri hazırlanan işlemle eşleşmiyor.', current);
      }
    }
    var next = clone(current);
    next.state = e.to_state;
    next.revision += 1;
    if (obj(e.snapshot_revisions)) next.snapshot_revisions = clone(e.snapshot_revisions);
    if (Array.isArray(e.required_inputs)) next.required_inputs = clone(e.required_inputs);
    if (str(e.reaction_window_id)) next.reaction_window_id = str(e.reaction_window_id);
    if (Array.isArray(e.roll_receipt_ids)) next.roll_receipt_ids = Array.from(new Set(e.roll_receipt_ids.map(str).filter(Boolean)));
    if (Array.isArray(e.event_ids)) next.event_ids = Array.from(new Set(e.event_ids.map(str).filter(Boolean)));
    if (TERMINAL.has(e.to_state)) next.terminal_code = str(e.terminal_code) || null;
    if (e.to_state === 'committed') next.commit_receipt = clone(e.commit_receipt);
    next.transitions.push({ event_id: eventId, event_digest: eventDigest, from_state: current.state, to_state: e.to_state, revision: next.revision });
    return { ok: true, duplicate: false, operation: next };
  }

  return Object.freeze({ VERSION: VERSION, STATES: STATES, TERMINAL: TERMINAL, create: create, transition: transition });
});