import { validateAdventurePackage } from "./adventure-package.v1.ts";
import { validateAdventureWatchProposal } from "./adventure-evidence.v1.ts";
import { evaluateAdventureCompletionPolicy } from "./adventure-completion-policy.v1.ts";
import { validateCanonicalAdventureState, type CanonicalAdventureState } from "./adventure-state.v1.ts";

type Row = Record<string, unknown>;
type Issue = { code: string; path: string; message: string };
type ProofLevel = "attempt_only" | "mechanical_result" | "durable_turn_commit" | "source_confirmed_provenance";
type ResolvedSource = { source_kind: string; source_id: string; proof_level: ProofLevel; turn_no: number; details?: Row };
type ResolvedEvent = { operation_id: number; event_type: string; subject_ref?: string; claim: string; sources: ResolvedSource[]; truth_confirmed: false; advancement_eligible: false };
type CompletionMissingReason = "matching_event_missing" | "matching_source_missing" | "canonical_state_missing" | "canonical_collection_missing" | "canonical_record_missing" | "canonical_value_mismatch" | "canonical_commit_unbound";
type TransitionAssessment = { transition_id: string; target_node_id: string; status: "blocked"; reason: "unresolved_evidence" | "typed_completion_policy_missing" | "completion_requirements_not_met" | CompletionMissingReason | "transition_commit_authority_missing"; resolved_operation_ids: number[]; satisfied_requirement_ids: string[]; missing_requirements: Array<{ requirement_id: string; reason: CompletionMissingReason }>; matched_canonical_refs: string[] };
type SourceBundle = {
  room_id: string;
  player_messages: unknown[];
  check_receipts: unknown[];
  memory_shadow_runs: unknown[];
  gm_update_receipts: unknown[];
  inventory_op_receipts: unknown[];
  currency_ledger: unknown[];
};
type ReferenceResolution = { source: ResolvedSource; issue?: never } | { issue: Issue; source?: never };
type ResolveResult = {
  ok: boolean; room_id: string; evidence_turn_no: number;
  resolved_events: ResolvedEvent[];
  rejected_events: Array<{ operation_id: number | null; issues: Issue[] }>;
  transition_assessments: TransitionAssessment[];
  issues: Issue[];
};

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const DECIMAL = /^[1-9][0-9]{0,18}$/;
const MAX_ROWS = 200;
const MEMORY_POLICY: Record<string, { kind: string; collection: string; changes: readonly string[]; prefix: string }> = Object.freeze({
  clue_discovered: { kind: "clue", collection: "clues", changes: ["added"], prefix: "clue:" },
  npc_fact_learned: { kind: "npc_record", collection: "npcs", changes: ["added", "updated"], prefix: "npc:" },
  quest_changed: { kind: "quest", collection: "quests", changes: ["added", "updated", "removed", "resolved"], prefix: "quest:" },
  decision_recorded: { kind: "decision", collection: "decisions", changes: ["added", "updated", "removed", "resolved"], prefix: "decision:" },
  open_thread_changed: { kind: "open_thread", collection: "open_threads", changes: ["added", "updated", "removed", "resolved"], prefix: "thread:" },
});

function record(value: unknown): value is Row {
  if (!value || typeof value !== "object" || Array.isArray(value)) return false;
  const proto = Object.getPrototypeOf(value);
  return proto === Object.prototype || proto === null;
}
function err(code: string, path: string, message: string): Issue { return { code, path, message }; }
function sameId(a: unknown, b: unknown): boolean {
  return typeof a === "string" && typeof b === "string" && a.toLowerCase() === b.toLowerCase();
}
function decimalId(value: unknown): string | null {
  if (typeof value === "string" && DECIMAL.test(value)) {
    try { return BigInt(value) <= 9223372036854775807n ? value : null; } catch { return null; }
  }
  return Number.isSafeInteger(value) && (value as number) > 0 ? String(value) : null;
}
function rows(value: unknown, path: string, issues: Issue[]): value is unknown[] {
  if (!Array.isArray(value)) { issues.push(err("invalid_source_bundle", path, "Kaynak projeksiyonu dizi olmalı.")); return false; }
  if (value.length > MAX_ROWS) issues.push(err("source_bundle_too_large", path, "Kaynak projeksiyonu en fazla 200 kayıt içerebilir."));
  return true;
}
function sourceBundle(value: unknown, expectedRoomId: string): { bundle: SourceBundle | null; issues: Issue[] } {
  const issues: Issue[] = [];
  if (!record(value)) return { bundle: null, issues: [err("invalid_source_bundle", "sources", "Güvenilir kaynak paketi nesne olmalı.")] };
  const allowed = [
    "room_id", "player_messages", "check_receipts", "memory_shadow_runs", "gm_update_receipts",
    "inventory_op_receipts", "currency_ledger"
  ];
  for (const key of Object.keys(value)) if (!allowed.includes(key)) issues.push(err("unknown_source_bundle_key", "sources." + key, "Kaynak paketinde bu alana izin verilmiyor."));
  if (!sameId(value.room_id, expectedRoomId)) issues.push(err("source_bundle_room_mismatch", "sources.room_id", "Kaynak paketi beklenen oda kimliğiyle eşleşmiyor."));
  for (const key of ["player_messages", "check_receipts", "memory_shadow_runs", "gm_update_receipts"]) {
    rows(value[key], "sources." + key, issues);
  }
  for (const key of ["inventory_op_receipts", "currency_ledger"]) {
    if (value[key] !== undefined) rows(value[key], "sources." + key, issues);
  }
  if (issues.length) return { bundle: null, issues };
  return {
    bundle: {
      room_id: String(value.room_id),
      player_messages: value.player_messages as unknown[],
      check_receipts: value.check_receipts as unknown[],
      memory_shadow_runs: value.memory_shadow_runs as unknown[],
      gm_update_receipts: value.gm_update_receipts as unknown[],
      inventory_op_receipts: Array.isArray(value.inventory_op_receipts) ? value.inventory_op_receipts : [],
      currency_ledger: Array.isArray(value.currency_ledger) ? value.currency_ledger : [],
    },
    issues: []
  };
}
function indexRows(input: unknown[], path: string, field: string, normalize: (v: unknown) => string | null): { map: Map<string, Row>; issues: Issue[] } {
  const map = new Map<string, Row>(), issues: Issue[] = [];
  input.forEach((value, i) => {
    const p = path + "[" + i + "]";
    if (!record(value)) { issues.push(err("invalid_source_record", p, "Kaynak kaydı nesne olmalı.")); return; }
    const key = normalize(value[field]);
    if (!key) { issues.push(err("invalid_source_id", p + "." + field, "Kaynak kimliği geçersiz.")); return; }
    if (map.has(key)) issues.push(err("duplicate_source_record", p + "." + field, "Aynı kaynak kimliği iki kez sunulamaz."));
    else map.set(key, value);
  });
  return { map, issues };
}
function snapshotMatches(event: Row, turnNo: number): boolean {
  const snap = record(event.evidence_snapshot) ? event.evidence_snapshot : null;
  if (!snap) return false;
  if (event.basis === "direct_message" || event.basis === "roll_result") {
    const rawIds = Array.isArray(event.evidence_message_ids) ? event.evidence_message_ids.map(decimalId) : null;
    const messages = Array.isArray(snap.messages) ? snap.messages : null;
    if (!rawIds || rawIds.length < 1 || rawIds.some(x => x === null) || !messages || messages.length !== rawIds.length) return false;
    const expected = new Set(rawIds as string[]);
    for (const item of messages) {
      if (!record(item)) return false;
      const id = decimalId(item.id);
      if (!id || !expected.has(id) || item.turn_no !== turnNo || item.player_role !== "player") return false;
      if (event.basis === "direct_message" && !["action", "chat"].includes(String(item.kind))) return false;
      if (event.basis === "roll_result" && item.kind !== "roll") return false;
      expected.delete(id);
    }
    return expected.size === 0;
  }
  if (event.basis === "server_event") {
    const rawSeqs = Array.isArray(event.inventory_event_seqs) ? event.inventory_event_seqs.map(decimalId) : null;
    const entries = Array.isArray(snap.inventory_events) ? snap.inventory_events : null;
    if (!rawSeqs || rawSeqs.length < 1 || rawSeqs.some(x => x === null) || !entries || entries.length !== rawSeqs.length) return false;
    const expected = new Set(rawSeqs as string[]);
    for (const item of entries) {
      if (!record(item)) return false;
      const seq = decimalId(item.event_seq);
      if (!seq || !expected.has(seq) || typeof item.player_id !== "string" || !UUID.test(item.player_id) || item.event_type === "handoff_snapshot") return false;
      expected.delete(seq);
    }
    return expected.size === 0;
  }
  return false;
}
function subjectMatches(ref: unknown, key: unknown, prefix: string): boolean {
  if (typeof ref !== "string" || typeof key !== "string" || !ref.startsWith(prefix)) return false;
  const suffix = ref.slice(prefix.length);
  return suffix.length > 0 && (key === suffix || key === ref);
}


function declaredTransition(packageValue: Row, activeNodeId: string, transitionId: string): Row | null {
  if (!Array.isArray(packageValue.chapters)) return null;
  for (const chapter of packageValue.chapters) {
    if (!record(chapter) || !Array.isArray(chapter.nodes)) continue;
    for (const node of chapter.nodes) {
      if (!record(node) || node.node_id !== activeNodeId || !Array.isArray(node.transitions)) continue;
      const found = node.transitions.find(item => record(item) && item.transition_id === transitionId);
      return record(found) ? found : null;
    }
  }
  return null;
}

function resolvePlayerMessage(ref: Row, bundle: SourceBundle, turnNo: number): ReferenceResolution {
  const id = typeof ref.message_id === "string" ? ref.message_id : "";
  const row = bundle.player_messages.find(x => record(x) && decimalId(x.id) === id);
  if (!record(row)) return { issue: err("player_message_not_found", "evidence_refs", "Oyuncu mesajı aynı oda için sunulan kaynaklarda bulunamadı.") };
  if (!sameId(row.room_id, bundle.room_id)) return { issue: err("player_message_room_mismatch", "evidence_refs", "Mesaj başka bir odaya ait.") };
  if (row.turn_no !== turnNo) return { issue: err("player_message_turn_mismatch", "evidence_refs", "Mesaj kanıt turuyla eşleşmiyor.") };
  if (!UUID.test(String(row.player_id ?? "")) || row.player_role !== "player" || !["action", "chat"].includes(String(row.kind))) {
    return { issue: err("player_message_not_player_action", "evidence_refs", "Mesaj doğrulanmış oyuncu eylemi/sohbeti değil.") };
  }
  return { source: { source_kind: "player_message", source_id: id, proof_level: "attempt_only" as const, turn_no: turnNo } };
}
function resolveCheckReceipt(ref: Row, bundle: SourceBundle, turnNo: number): ReferenceResolution {
  const id = typeof ref.receipt_id === "string" ? ref.receipt_id.toLowerCase() : "";
  const row = bundle.check_receipts.find(x => record(x) && sameId(x.receipt_id, id));
  if (!record(row)) return { issue: err("check_receipt_not_found", "evidence_refs", "S-02 kontrol makbuzu kaynak projeksiyonunda bulunamadı.") };
  if (!UUID.test(id) || !UUID.test(String(row.player_id ?? "")) || row.request_kind !== "check") return { issue: err("check_receipt_identity_invalid", "evidence_refs", "S-02 kaydı doğrulanmış yetenek kontrolü makbuzu değil.") };
  if (!sameId(row.room_id, bundle.room_id)) return { issue: err("check_receipt_room_mismatch", "evidence_refs", "S-02 makbuzu başka bir odaya ait.") };
  if (row.turn_no !== turnNo) return { issue: err("check_receipt_turn_mismatch", "evidence_refs", "Zar makbuzu kanıt turuyla eşleşmiyor.") };
  if (!record(row.result)) return { issue: err("check_receipt_result_invalid", "evidence_refs", "S-02 sonuç nesnesi eksik.") };
  const r = row.result, abilities = ["str", "dex", "con", "int", "wis", "cha"];
  if (typeof r.ability !== "string" || !abilities.includes(r.ability) ||
      typeof r.dc !== "number" || !Number.isInteger(r.dc) || r.dc < 1 || r.dc > 30 ||
      typeof r.total !== "number" || !Number.isInteger(r.total) || r.total < -100 || r.total > 200 ||
      typeof r.success !== "boolean" || r.success !== (r.total >= r.dc)) {
    return { issue: err("check_receipt_result_invalid", "evidence_refs", "S-02 sonucu yetenek, DC, toplam veya başarı hesabıyla tutarsız.") };
  }
  if (r.natural != null && (typeof r.natural !== "number" || !Number.isInteger(r.natural) || r.natural < 1 || r.natural > 20)) {
    return { issue: err("check_receipt_natural_invalid", "evidence_refs", "Doğal d20 sonucu 1–20 aralığında değil.") };
  }
  if (row.gm_message_id != null && !decimalId(String(row.gm_message_id))) return { issue: err("check_receipt_gm_message_invalid", "evidence_refs", "GM mesaj referansı geçersiz.") };
  return { source: {
    source_kind: "s02_check_receipt", source_id: id, proof_level: "mechanical_result" as const, turn_no: turnNo,
    details: { ability: r.ability, skill: typeof r.skill === "string" ? r.skill : null, dc: r.dc, total: r.total, success: r.success, natural: Number.isInteger(r.natural) ? r.natural : null }
  } };
}
function resolveMemoryEvent(ref: Row, proposalEvent: Row, bundle: SourceBundle, turnNo: number): ReferenceResolution {
  const runId = typeof ref.run_id === "string" ? ref.run_id.toLowerCase() : "";
  const run = bundle.memory_shadow_runs.find(x => record(x) && sameId(x.run_id, runId));
  if (!record(run)) return { issue: err("memory_shadow_run_not_found", "evidence_refs", "Memory Shadow kaydı aynı oda kaynaklarında bulunamadı.") };
  if (!UUID.test(runId) || !sameId(run.room_id, bundle.room_id)) return { issue: err("memory_shadow_room_mismatch", "evidence_refs", "Memory Shadow başka bir odaya ait.") };
  if (run.status !== "applied") return { issue: err("memory_shadow_not_applied", "evidence_refs", "Memory Shadow uygulanmış değil; preview/stale kayıt kanıt sayılmaz.") };
  if (run.turn_no !== turnNo) return { issue: err("memory_shadow_turn_mismatch", "evidence_refs", "Memory Shadow kaydı kanıt turuyla eşleşmiyor.") };
  if (!Array.isArray(run.events)) return { issue: err("memory_shadow_events_missing", "evidence_refs", "Memory Shadow olay listesi eksik.") };
  const ev = run.events.find(x => record(x) && x.operation_id === ref.operation_id);
  if (!record(ev)) return { issue: err("memory_shadow_event_not_found", "evidence_refs", "Memory Shadow operation_id bulunamadı.") };
  if (ev.proof_status !== "source_confirmed") return { issue: err("memory_shadow_proof_not_confirmed", "evidence_refs", "Kaynak sınıfı source_confirmed değil.") };
  if (ev.claim !== proposalEvent.claim) return { issue: err("memory_shadow_claim_mismatch", "claim", "Gözcü iddiası kanonik Memory Shadow iddiasıyla birebir eşleşmiyor.") };
  const policy = MEMORY_POLICY[String(proposalEvent.event_type)];
  if (!policy || ev.event_kind !== policy.kind || ev.collection !== policy.collection ||
      !policy.changes.includes(String(ev.change_type)) ||
      !subjectMatches(proposalEvent.subject_ref, ev.subject_key, policy.prefix)) {
    return { issue: err("memory_shadow_semantics_mismatch", "evidence_refs", "Kaynak olayın türü, koleksiyonu, değişikliği veya öznesi önerilen macera olayıyla uyuşmuyor.") };
  }
  if (!snapshotMatches(ev, turnNo)) return { issue: err("memory_shadow_snapshot_invalid", "evidence_refs", "Memory Shadow kanıt snapshot'ı kaynak kimlikleriyle ve turla eşleşmiyor.") };
  return { source: { source_kind: "memory_shadow_event", source_id: runId + ":" + String(ref.operation_id), proof_level: "source_confirmed_provenance" as const, turn_no: turnNo, details: { event_kind: ev.event_kind, collection: ev.collection, change_type: ev.change_type, subject_key: ev.subject_key } } };
}
function resolveV4Receipt(ref: Row, bundle: SourceBundle, turnNo: number): ReferenceResolution {
  const id = typeof ref.request_id === "string" ? ref.request_id.toLowerCase() : "";
  const row = bundle.gm_update_receipts.find(x => record(x) && sameId(x.request_id, id));
  if (!record(row)) return { issue: err("gm_update_receipt_not_found", "evidence_refs", "GM_UPDATE_V4 makbuzu kaynak projeksiyonunda bulunamadı.") };
  if (!UUID.test(id) || !sameId(row.room_id, bundle.room_id)) return { issue: err("gm_update_receipt_room_mismatch", "evidence_refs", "V4 makbuzu doğrulanmış odaya ait değil.") };
  if (row.found !== true || row.replayable !== true || row.mechanical_status !== "replayed" || row.narrative_status !== "applied") {
    return { issue: err("gm_update_receipt_not_committed", "evidence_refs", "V4 makbuzu anlatının kaydedildiğini doğrulamıyor.") };
  }
  if (row.turn !== turnNo) return { issue: err("gm_update_receipt_turn_mismatch", "evidence_refs", "V4 makbuzu kanıt turuyla eşleşmiyor.") };
  if (typeof row.memory_revision !== "number" || !Number.isSafeInteger(row.memory_revision) || row.memory_revision < 1) {
    return { issue: err("gm_update_receipt_revision_invalid", "evidence_refs", "V4 makbuzunda geçerli bellek sürümü yok.") };
  }
  return { source: { source_kind: "gm_update_v4_receipt", source_id: id, proof_level: "durable_turn_commit" as const, turn_no: turnNo, details: { memory_revision: row.memory_revision } } };
}
function resolveInventoryOperationReceipt(
  ref: Row,
  proposalEvent: Row,
  bundle: SourceBundle,
  turnNo: number,
): ReferenceResolution {
  const requestId = typeof ref.request_id === "string" ? ref.request_id.toLowerCase() : "";
  const opId = typeof ref.op_id === "string" ? ref.op_id : "";
  const receipt = resolveV4Receipt({ request_id: requestId }, bundle, turnNo);
  if (receipt.issue) return receipt;
  const row = bundle.inventory_op_receipts.find(item =>
    record(item) && sameId(item.request_id, requestId) && item.op_id === opId
  );
  if (!record(row)) {
    return { issue: err("inventory_op_receipt_not_found", "evidence_refs", "V4 envanter makbuzu aynı turdaki kabul edilmiş GM_UPDATE_V4 işlemlerinde bulunamadı.") };
  }
  const expectedAction = proposalEvent.event_type === "item_granted" ? "add" :
    proposalEvent.event_type === "item_removed" ? "remove" : null;
  if (!expectedAction || row.action !== expectedAction ||
      typeof proposalEvent.item_id !== "string" || row.item_id !== proposalEvent.item_id ||
      !Number.isSafeInteger(proposalEvent.quantity) || row.quantity !== proposalEvent.quantity) {
    return { issue: err("inventory_op_receipt_semantics_mismatch", "evidence_refs", "Eşya işleminin yönü, katalog kimliği veya miktarı V4 makbuzuyla birebir eşleşmiyor.") };
  }
  return {
    source: {
      source_kind: "v4_inventory_op_receipt",
      source_id: requestId + ":" + opId,
      proof_level: "source_confirmed_provenance" as const,
      turn_no: turnNo,
      details: {
        request_id: requestId,
        op_id: opId,
        action: row.action,
        item_id: row.item_id,
        quantity: row.quantity,
      },
    },
  };
}

function resolveCurrencyLedgerEntry(
  ref: Row,
  proposalEvent: Row,
  bundle: SourceBundle,
  turnNo: number,
): ReferenceResolution {
  const requestId = typeof ref.request_id === "string" ? ref.request_id.toLowerCase() : "";
  const opId = typeof ref.op_id === "string" ? ref.op_id : "";
  const receipt = resolveV4Receipt({ request_id: requestId }, bundle, turnNo);
  if (receipt.issue) return receipt;
  const row = bundle.currency_ledger.find(item =>
    record(item) && sameId(item.request_id, requestId) && item.op_id === opId
  );
  if (!record(row)) {
    return { issue: err("currency_ledger_entry_not_found", "evidence_refs", "V4 para defteri girdisi aynı turdaki kabul edilmiş GM_UPDATE_V4 işlemlerinde bulunamadı.") };
  }
  const rowCoinsValue = row.coins;
  const expectedCoinsValue = proposalEvent.coins;
  if (proposalEvent.event_type !== "currency_credited" ||
      row.action !== "credit" ||
      row.reason_code !== "quest_reward" ||
      proposalEvent.reason_code !== "quest_reward" ||
      !record(rowCoinsValue) || !record(expectedCoinsValue)) {
    return { issue: err("currency_ledger_semantics_mismatch", "evidence_refs", "Yalnızca aynı V4 turunda kaydedilmiş görev ödülü para kredisi kanıt sayılabilir.") };
  }
  const rowCoins = rowCoinsValue;
  const expected = expectedCoinsValue;
  const denominations = ["cp", "sp", "ep", "gp", "pp"];
  for (const denomination of denominations) {
    const actualAmount = rowCoins[denomination] === undefined ? 0 : rowCoins[denomination];
    const expectedAmount = expected[denomination] === undefined ? 0 : expected[denomination];
    if (!Number.isSafeInteger(actualAmount) || !Number.isSafeInteger(expectedAmount) ||
        (actualAmount as number) < 0 || actualAmount !== expectedAmount) {
      return { issue: err("currency_ledger_amount_mismatch", "evidence_refs", "Ödül kupürleri V4 para defteriyle birebir eşleşmiyor.") };
    }
  }
  const extraKeys = Object.keys(rowCoins).filter(key => !denominations.includes(key));
  const expectedExtraKeys = Object.keys(expected).filter(key => !denominations.includes(key));
  if (extraKeys.length || expectedExtraKeys.length) {
    return { issue: err("currency_ledger_denomination_invalid", "evidence_refs", "Para kanıtı bilinmeyen kupür alanı içeriyor.") };
  }
  return {
    source: {
      source_kind: "v4_currency_ledger",
      source_id: requestId + ":" + opId,
      proof_level: "source_confirmed_provenance" as const,
      turn_no: turnNo,
      details: {
        request_id: requestId,
        op_id: opId,
        action: row.action,
        reason_code: row.reason_code,
        coins: Object.fromEntries(denominations.map(key => [key, rowCoins[key] ?? 0])),
      },
    },
  };
}

function resolveRef(ref: Row, event: Row, bundle: SourceBundle, turnNo: number): ReferenceResolution {
  switch (ref.source_kind) {
    case "player_message": return resolvePlayerMessage(ref, bundle, turnNo);
    case "s02_check_receipt": return resolveCheckReceipt(ref, bundle, turnNo);
    case "memory_shadow_event": return resolveMemoryEvent(ref, event, bundle, turnNo);
    case "gm_update_v4_receipt": return resolveV4Receipt(ref, bundle, turnNo);
    case "v4_inventory_op_receipt": return resolveInventoryOperationReceipt(ref, event, bundle, turnNo);
    case "v4_currency_ledger": return resolveCurrencyLedgerEntry(ref, event, bundle, turnNo);
    default: return { issue: err("unsupported_evidence_source", "evidence_refs", "Bu kanıt kaynağı Resolver tarafından desteklenmiyor.") };
  }
}

/**
 * Resolves a model proposal against trusted, room-scoped source projections.
 * expectedRoomId MUST come from independently authenticated server context.
 * This pure function never writes state, accepts transitions or advances nodes.
 */
export function resolveAdventureEvidence(
  proposal: unknown, packageValue: unknown, activeNodeId: string,
  expectedRoomId: string, evidenceTurnNo: number, sourceValue: unknown, canonicalStateValue?: unknown
): ResolveResult {
  const result: ResolveResult = {
    ok: false, room_id: expectedRoomId, evidence_turn_no: evidenceTurnNo,
    resolved_events: [], rejected_events: [], transition_assessments: [], issues: []
  };
  if (!UUID.test(expectedRoomId)) { result.issues.push(err("invalid_room_id", "expectedRoomId", "Sunucudan gelen beklenen oda UUID'si geçerli olmalı.")); return result; }
  if (!Number.isSafeInteger(evidenceTurnNo) || evidenceTurnNo < 0) { result.issues.push(err("invalid_evidence_turn", "evidenceTurnNo", "Kanıt turu sıfır veya daha büyük tam sayı olmalı.")); return result; }
  const pkg = validateAdventurePackage(packageValue);
  if (!pkg.ok) { result.issues.push(err("package_invalid", "package", "Geçerli macera paketi gerekli.")); return result; }
  const proposalCheck = validateAdventureWatchProposal(proposal, packageValue, activeNodeId);
  if (!proposalCheck.ok) { result.issues.push(...proposalCheck.issues); return result; }
  if (!record(proposal)) { result.issues.push(err("invalid_proposal", "proposal", "Doğrulanmış gözcü önerisi nesne olmalı.")); return result; }
  const observedEvents = Array.isArray(proposal.observed_events) ? proposal.observed_events : null;
  const transitionCandidates = Array.isArray(proposal.transition_candidates) ? proposal.transition_candidates : null;
  if (!observedEvents || !transitionCandidates) {
    result.issues.push(err("invalid_proposal_arrays", "proposal", "Olay ve geçiş listeleri doğrulanmış diziler olmalı."));
    return result;
  }
  let canonicalState: CanonicalAdventureState | null = null;
  if (canonicalStateValue !== undefined && canonicalStateValue !== null) {
    const canonical = validateCanonicalAdventureState(canonicalStateValue, expectedRoomId);
    if (!canonical.ok) {
      result.issues.push(...canonical.issues.map(issue => ({ ...issue, path: "canonical_state." + issue.path })));
      return result;
    }
    const expectedPostCommitTurn = evidenceTurnNo + 1;
    if (!Number.isSafeInteger(expectedPostCommitTurn) || canonical.state.turn_no !== expectedPostCommitTurn) {
      result.issues.push(err("canonical_turn_mismatch", "canonical_state.turn_no", "Kanonik oda snapshot'ı kanıt turunun V4 kayıt sonrası bir sonraki turu olmalı."));
      return result;
    }
    canonicalState = canonical.state;
  }
  const shaped = sourceBundle(sourceValue, expectedRoomId);
  if (!shaped.bundle) { result.issues.push(...shaped.issues); return result; }
  const bundle = shaped.bundle;
  const indexes = [
    indexRows(bundle.player_messages, "player_messages", "id", decimalId),
    indexRows(bundle.check_receipts, "check_receipts", "receipt_id", v => typeof v === "string" && UUID.test(v) ? v.toLowerCase() : null),
    indexRows(bundle.memory_shadow_runs, "memory_shadow_runs", "run_id", v => typeof v === "string" && UUID.test(v) ? v.toLowerCase() : null),
    indexRows(bundle.gm_update_receipts, "gm_update_receipts", "request_id", v => typeof v === "string" && UUID.test(v) ? v.toLowerCase() : null),
    indexRows(bundle.inventory_op_receipts, "inventory_op_receipts", "op_id", v => typeof v === "string" && /^[a-zA-Z0-9_-]{1,100}$/.test(v) ? v : null),
    indexRows(bundle.currency_ledger, "currency_ledger", "op_id", v => typeof v === "string" && /^[a-zA-Z0-9_-]{1,100}$/.test(v) ? v : null)
  ];
  for (const entry of indexes) result.issues.push(...entry.issues);
  if (result.issues.length) return result;

  const byOperation = new Map<number, ResolvedEvent>();
  for (let index = 0; index < observedEvents.length; index++) {
    const event = observedEvents[index];
    const operationId = record(event) && Number.isSafeInteger(event.operation_id) ? event.operation_id as number : null;
    if (!record(event) || !Array.isArray(event.evidence_refs)) {
      result.rejected_events.push({ operation_id: operationId, issues: [err("invalid_event", "observed_events[" + index + "]", "Olay önerisi veya kanıt listesi geçersiz.")] });
      continue;
    }
    const resolvedSources: ResolvedSource[] = [], eventIssues: Issue[] = [];
    for (let j = 0; j < event.evidence_refs.length; j++) {
      const ref = event.evidence_refs[j];
      if (!record(ref)) { eventIssues.push(err("invalid_evidence_ref", "observed_events[" + index + "].evidence_refs[" + j + "]", "Kanıt referansı nesne olmalı.")); continue; }
      const resolved = resolveRef(ref, event, bundle, evidenceTurnNo);
      if (resolved.issue) eventIssues.push({ ...resolved.issue, path: "observed_events[" + index + "].evidence_refs[" + j + "]" + (resolved.issue.path === "evidence_refs" ? "" : "." + resolved.issue.path) });
      else if (resolved.source) resolvedSources.push(resolved.source);
    }
    if (eventIssues.length || resolvedSources.length !== event.evidence_refs.length) {
      result.rejected_events.push({ operation_id: operationId, issues: eventIssues.length ? eventIssues : [err("evidence_incomplete", "observed_events[" + index + "].evidence_refs", "Bütün kanıt referansları çözümlenemedi.")] });
      continue;
    }
    const resolvedEvent: ResolvedEvent = {
      operation_id: operationId as number,
      event_type: String(event.event_type),
      ...(typeof event.subject_ref === "string" ? { subject_ref: event.subject_ref } : {}),
      claim: String(event.claim), sources: resolvedSources,
      truth_confirmed: false, advancement_eligible: false
    };
    result.resolved_events.push(resolvedEvent);
    byOperation.set(resolvedEvent.operation_id, resolvedEvent);
  }

  for (const candidate of transitionCandidates) {
    if (!record(candidate)) continue;
    const evidenceIds = Array.isArray(candidate.evidence_operation_ids) ? candidate.evidence_operation_ids.filter((x): x is number => Number.isSafeInteger(x)) : [];
    const resolvedIds = evidenceIds.filter(id => byOperation.has(id));
    const allResolved = evidenceIds.length > 0 && resolvedIds.length === evidenceIds.length;
    const base = {
      transition_id: String(candidate.transition_id),
      target_node_id: String(candidate.target_node_id),
      status: "blocked" as const,
      resolved_operation_ids: resolvedIds
    };
    if (!allResolved) {
      result.transition_assessments.push({
        ...base, reason: "unresolved_evidence",
        satisfied_requirement_ids: [], missing_requirements: [], matched_canonical_refs: []
      });
      continue;
    }
    const declared = declaredTransition(pkg.package, activeNodeId, String(candidate.transition_id));
    if (!declared || declared.completion_policy === undefined) {
      result.transition_assessments.push({
        ...base, reason: "typed_completion_policy_missing",
        satisfied_requirement_ids: [], missing_requirements: [], matched_canonical_refs: []
      });
      continue;
    }
    const scopedEvents = resolvedIds.map(id => byOperation.get(id)).filter((event): event is ResolvedEvent => Boolean(event));
    const evaluation = evaluateAdventureCompletionPolicy(declared.completion_policy, scopedEvents, canonicalState);
    const rawRequirements = record(declared.completion_policy) && Array.isArray(declared.completion_policy.requirements)
      ? declared.completion_policy.requirements.filter(record) : [];
    const stateRequirementIds = rawRequirements
      .filter(requirement => requirement.source_kind === "persisted_gm_memory")
      .map(requirement => String(requirement.requirement_id));
    const canonicalCommitBound = canonicalState !== null && scopedEvents.some(event =>
      event.sources.some(source =>
        source.source_kind === "gm_update_v4_receipt" &&
        source.proof_level === "durable_turn_commit" &&
        source.turn_no === evidenceTurnNo &&
        source.details?.memory_revision === canonicalState?.memory_revision
      )
    );
    const commitUnbound = evaluation.satisfied && stateRequirementIds.length > 0 && !canonicalCommitBound;
    result.transition_assessments.push({
      ...base,
      reason: commitUnbound ? "canonical_commit_unbound" :
        evaluation.satisfied ? "transition_commit_authority_missing" :
        (evaluation.missing_requirements.find(item => item.reason.startsWith("canonical_"))?.reason ?? "completion_requirements_not_met"),
      satisfied_requirement_ids: evaluation.satisfied_requirement_ids,
      missing_requirements: commitUnbound
        ? stateRequirementIds.map(requirement_id => ({ requirement_id, reason: "canonical_commit_unbound" as const }))
        : evaluation.missing_requirements,
      matched_canonical_refs: evaluation.matched_canonical_refs
    });
  }
  result.ok = result.issues.length === 0 && result.rejected_events.length === 0;
  return result;
}
