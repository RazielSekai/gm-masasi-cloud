/**
 * Projects the server-only Adventure Transition context into a bounded,
 * GM-readable evidence index. Never forwards canonical room state or raw
 * evidence snapshots; the transition adapter re-reads and verifies both.
 */
type Dict = Record<string, unknown>;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const BIGINT = /^[1-9][0-9]{0,18}$/;
const INVENTORY_OP_ID = /^[a-z0-9_-]{1,100}$/;
const ITEM_ID = /^(?:phb|dmg|custom):[a-z0-9-]{1,64}$/;
const CURRENCY_REASONS = new Set(["quest_reward", "loot", "purchase", "sale", "refund", "fine", "transfer", "other"]);
const CURRENCY_ACTIONS = new Set(["credit", "debit", "transfer"]);
const DENOMINATIONS = ["cp", "sp", "ep", "gp", "pp"] as const;
const MAX_ROWS = 200;

function isRecord(value: unknown): value is Dict {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}
function requireArray(value: unknown, path: string): unknown[] {
  if (!Array.isArray(value) || value.length > MAX_ROWS) {
    throw new Error("ADVENTURE_EVIDENCE_PROJECTION_" + path.toUpperCase() + "_INVALID");
  }
  return value;
}
function requireTurn(value: unknown, path: string): number {
  if (!Number.isSafeInteger(value) || (value as number) < 0) {
    throw new Error("ADVENTURE_EVIDENCE_PROJECTION_" + path.toUpperCase() + "_INVALID");
  }
  return value as number;
}
function requireRoom(value: unknown, expectedRoomId: string): string {
  if (typeof value !== "string" || !UUID.test(value) ||
      value.toLowerCase() !== expectedRoomId.toLowerCase()) {
    throw new Error("ADVENTURE_EVIDENCE_PROJECTION_ROOM_MISMATCH");
  }
  return value;
}
function requireBigintId(value: unknown): string {
  const id = typeof value === "number" && Number.isSafeInteger(value) && value > 0
    ? String(value)
    : typeof value === "string" ? value : "";
  if (!BIGINT.test(id) || BigInt(id) > 9_223_372_036_854_775_807n) {
    throw new Error("ADVENTURE_EVIDENCE_PROJECTION_MESSAGE_ID_INVALID");
  }
  return id;
}
function text(value: unknown, max: number, code: string): string {
  if (typeof value !== "string" || value.length === 0 || value.length > max ||
      value !== value.trim() || /[\u0000-\u001f\u007f]/.test(value)) {
    throw new Error("ADVENTURE_EVIDENCE_PROJECTION_" + code);
  }
  return value;
}

const EVENT_MAP: Record<string, { event_type: string; prefix: string }> = Object.freeze({
  clue: { event_type: "clue_discovered", prefix: "clue:" },
  npc_record: { event_type: "npc_fact_learned", prefix: "npc:" },
  quest: { event_type: "quest_changed", prefix: "quest:" },
  decision: { event_type: "decision_recorded", prefix: "decision:" },
  open_thread: { event_type: "open_thread_changed", prefix: "thread:" },
});

/**
 * expectedRoomId is obtained from the Orchestrator's authenticated room roster.
 * The canonical_snapshot and evidence_snapshot fields are intentionally omitted.
 */
export function projectAdventureTransitionEvidenceContextV1(
  value: unknown,
  expectedRoomId: string,
): Dict {
  if (!UUID.test(expectedRoomId) || !isRecord(value) || value.status !== "found") {
    throw new Error("ADVENTURE_EVIDENCE_PROJECTION_CONTEXT_INVALID");
  }
  const roomId = requireRoom(value.room_id, expectedRoomId);
  const evidenceTurnNo = requireTurn(value.evidence_turn_no, "evidence_turn");
  if (!isRecord(value.sources)) throw new Error("ADVENTURE_EVIDENCE_PROJECTION_SOURCES_INVALID");
  const sources = value.sources;
  requireRoom(sources.room_id, expectedRoomId);

  const playerMessages = requireArray(sources.player_messages, "player_messages").map((raw) => {
    if (!isRecord(raw)) throw new Error("ADVENTURE_EVIDENCE_PROJECTION_PLAYER_MESSAGE_INVALID");
    requireRoom(raw.room_id, expectedRoomId);
    if (raw.turn_no !== evidenceTurnNo || raw.player_role !== "player" ||
        !["action", "chat"].includes(String(raw.kind))) {
      throw new Error("ADVENTURE_EVIDENCE_PROJECTION_PLAYER_MESSAGE_SCOPE_INVALID");
    }
    return { message_id: requireBigintId(raw.id), turn_no: evidenceTurnNo, kind: raw.kind };
  });

  const checkReceipts = requireArray(sources.check_receipts, "check_receipts").map((raw) => {
    if (!isRecord(raw) || typeof raw.receipt_id !== "string" || !UUID.test(raw.receipt_id)) {
      throw new Error("ADVENTURE_EVIDENCE_PROJECTION_CHECK_RECEIPT_INVALID");
    }
    requireRoom(raw.room_id, expectedRoomId);
    if (raw.turn_no !== evidenceTurnNo || raw.request_kind !== "check" || !isRecord(raw.result)) {
      throw new Error("ADVENTURE_EVIDENCE_PROJECTION_CHECK_RECEIPT_SCOPE_INVALID");
    }
    const result = raw.result;
    if (!["str", "dex", "con", "int", "wis", "cha"].includes(String(result.ability)) ||
        typeof result.success !== "boolean" || !Number.isInteger(result.dc) ||
        !Number.isInteger(result.total)) {
      throw new Error("ADVENTURE_EVIDENCE_PROJECTION_CHECK_RESULT_INVALID");
    }
    return {
      receipt_id: raw.receipt_id.toLowerCase(),
      turn_no: evidenceTurnNo,
      ability: result.ability,
      ...(typeof result.skill === "string" ? { skill: result.skill } : {}),
      dc: result.dc,
      total: result.total,
      success: result.success,
      ...(Number.isInteger(result.natural) ? { natural: result.natural } : {}),
    };
  });

  const memoryShadowRuns = requireArray(sources.memory_shadow_runs, "memory_shadow_runs").map((raw) => {
    if (!isRecord(raw) || typeof raw.run_id !== "string" || !UUID.test(raw.run_id)) {
      throw new Error("ADVENTURE_EVIDENCE_PROJECTION_MEMORY_RUN_INVALID");
    }
    requireRoom(raw.room_id, expectedRoomId);
    if (raw.turn_no !== evidenceTurnNo || raw.status !== "applied") {
      throw new Error("ADVENTURE_EVIDENCE_PROJECTION_MEMORY_RUN_SCOPE_INVALID");
    }
    const runId = raw.run_id;
    const events = requireArray(raw.events, "memory_events");
    const projectedEvents = events.flatMap((event) => {
      if (!isRecord(event)) throw new Error("ADVENTURE_EVIDENCE_PROJECTION_MEMORY_EVENT_INVALID");
      if (event.proof_status !== "source_confirmed") return [];
      const mapping = EVENT_MAP[String(event.event_kind)];
      if (!mapping || !Number.isSafeInteger(event.operation_id) ||
          (event.operation_id as number) < 1 || (event.operation_id as number) > 999_999) return [];
      const subjectKey = text(event.subject_key, 120, "SUBJECT_INVALID");
      const suffix = subjectKey.startsWith(mapping.prefix) ? subjectKey.slice(mapping.prefix.length) : subjectKey;
      if (!/^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(suffix)) return [];
      const claim = text(event.claim, 360, "CLAIM_INVALID");
      const changeType = text(event.change_type, 20, "CHANGE_TYPE_INVALID");
      const evidenceMessageIds = Array.isArray(event.evidence_message_ids)
        ? event.evidence_message_ids.map(requireBigintId) : [];
      const inventoryEventSeqs = Array.isArray(event.inventory_event_seqs)
        ? event.inventory_event_seqs.map(requireBigintId) : [];
      return [{
        operation_id: event.operation_id,
        event_type: mapping.event_type,
        subject_ref: mapping.prefix + suffix,
        claim,
        change_type: changeType,
        proof_status: "source_confirmed",
        evidence_basis: typeof event.basis === "string" ? event.basis : "unknown",
        evidence_message_ids: evidenceMessageIds,
        inventory_event_seqs: inventoryEventSeqs,
        evidence_ref: {
          source_kind: "memory_shadow_event",
          run_id: runId.toLowerCase(),
          operation_id: event.operation_id,
        },
      }];
    });
    return { run_id: runId.toLowerCase(), turn_no: evidenceTurnNo, events: projectedEvents };
  });

  const gmUpdateReceipts = requireArray(sources.gm_update_receipts, "gm_update_receipts").map((raw) => {
    if (!isRecord(raw) || typeof raw.request_id !== "string" || !UUID.test(raw.request_id)) {
      throw new Error("ADVENTURE_EVIDENCE_PROJECTION_V4_RECEIPT_INVALID");
    }
    requireRoom(raw.room_id, expectedRoomId);
    if (raw.turn !== evidenceTurnNo || raw.found !== true || raw.replayable !== true ||
        raw.mechanical_status !== "replayed" || raw.narrative_status !== "applied" ||
        !Number.isSafeInteger(raw.memory_revision) || (raw.memory_revision as number) < 1) {
      throw new Error("ADVENTURE_EVIDENCE_PROJECTION_V4_RECEIPT_SCOPE_INVALID");
    }
    return {
      request_id: raw.request_id.toLowerCase(),
      turn: evidenceTurnNo,
      memory_revision: raw.memory_revision,
      source_kind: "gm_update_v4_receipt",
    };
  });

  const v4RequestIds = new Set(gmUpdateReceipts.map((receipt) => receipt.request_id));
  const inventoryOpReceipts = requireArray(sources.inventory_op_receipts, "inventory_op_receipts").map((raw) => {
    if (!isRecord(raw) || typeof raw.request_id !== "string" || !UUID.test(raw.request_id)) {
      throw new Error("ADVENTURE_EVIDENCE_PROJECTION_INVENTORY_RECEIPT_INVALID");
    }
    const requestId = raw.request_id.toLowerCase();
    if (!v4RequestIds.has(requestId) ||
        typeof raw.op_id !== "string" || !INVENTORY_OP_ID.test(raw.op_id) ||
        !["add", "remove"].includes(String(raw.action)) ||
        typeof raw.item_id !== "string" || !ITEM_ID.test(raw.item_id) ||
        !Number.isSafeInteger(raw.quantity) || (raw.quantity as number) < 1 || (raw.quantity as number) > 99) {
      throw new Error("ADVENTURE_EVIDENCE_PROJECTION_INVENTORY_RECEIPT_SCOPE_INVALID");
    }
    return {
      request_id: requestId,
      op_id: raw.op_id,
      action: raw.action,
      item_id: raw.item_id,
      quantity: raw.quantity,
      evidence_ref: {
        source_kind: "v4_inventory_op_receipt",
        request_id: requestId,
        op_id: raw.op_id,
      },
    };
  });

  const currencyLedger = requireArray(sources.currency_ledger, "currency_ledger").map((raw) => {
    if (!isRecord(raw) || typeof raw.request_id !== "string" || !UUID.test(raw.request_id)) {
      throw new Error("ADVENTURE_EVIDENCE_PROJECTION_CURRENCY_LEDGER_INVALID");
    }
    const requestId = raw.request_id.toLowerCase();
    if (!v4RequestIds.has(requestId) ||
        typeof raw.op_id !== "string" || !INVENTORY_OP_ID.test(raw.op_id) ||
        !CURRENCY_ACTIONS.has(String(raw.action)) ||
        typeof raw.reason_code !== "string" || !CURRENCY_REASONS.has(raw.reason_code) ||
        !isRecord(raw.coins)) {
      throw new Error("ADVENTURE_EVIDENCE_PROJECTION_CURRENCY_LEDGER_SCOPE_INVALID");
    }
    const coins: Record<string, number> = {};
    let total = 0;
    for (const denomination of DENOMINATIONS) {
      const amount = raw.coins[denomination] === undefined ? 0 : raw.coins[denomination];
      if (!Number.isSafeInteger(amount) || (amount as number) < 0) {
        throw new Error("ADVENTURE_EVIDENCE_PROJECTION_CURRENCY_AMOUNT_INVALID");
      }
      coins[denomination] = amount as number;
      total += amount as number;
    }
    if (total < 1) throw new Error("ADVENTURE_EVIDENCE_PROJECTION_CURRENCY_AMOUNT_INVALID");
    return {
      request_id: requestId,
      op_id: raw.op_id,
      action: raw.action,
      reason_code: raw.reason_code,
      coins,
      evidence_ref: {
        source_kind: "v4_currency_ledger",
        request_id: requestId,
        op_id: raw.op_id,
      },
    };
  });

  return {
    protocol: "GM_ADVENTURE_EVIDENCE_CONTEXT_V1",
    schema_version: 1,
    room_id: roomId,
    evidence_turn_no: evidenceTurnNo,
    player_messages: playerMessages,
    check_receipts: checkReceipts,
    memory_shadow_runs: memoryShadowRuns,
    gm_update_receipts: gmUpdateReceipts,
    inventory_op_receipts: inventoryOpReceipts,
    currency_ledger: currencyLedger,
    canonical_state_included: false,
    note: "Bu listede yalnızca mevcut turun oda kapsamlı kanıt kimlikleri vardır. Her geçiş önerisi sunucuda yeniden doğrulanır.",
  };
}
