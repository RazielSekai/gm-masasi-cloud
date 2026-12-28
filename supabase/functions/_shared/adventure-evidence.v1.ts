import { validateAdventurePackage } from "./adventure-package.v1.ts";

/**
 * A model-produced watcher proposal is not an authoritative event ledger.
 * This module validates its shape and reference compatibility only.
 */
export const ADVENTURE_WATCH_PROTOCOL = "GM_ADVENTURE_WATCH_PROPOSAL_V1" as const;
export const ADVENTURE_WATCH_SCHEMA_VERSION = 1 as const;

type Dict = Record<string, unknown>;
type Issue = { code: string; path: string; message: string };
type Result =
  | { ok: true; proposal: Dict; issues: [] }
  | { ok: false; proposal: null; issues: Issue[] };

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const SUBJECT_RE = /^(?:npc|clue|quest|decision|thread|node):[a-z0-9]+(?:-[a-z0-9]+)*$/;
const EVENT_TYPES = new Set([
  "action_attempted",
  "roll_resolved",
  "clue_discovered",
  "npc_fact_learned",
  "quest_changed",
  "decision_recorded",
  "open_thread_changed",
  "node_reached",
  "narrative_committed",
  "item_granted",
  "item_removed",
  "currency_credited",
]);
const REQUIRED_SOURCE: Record<string, string> = Object.freeze({
  action_attempted: "player_message",
  roll_resolved: "s02_check_receipt",
  clue_discovered: "memory_shadow_event",
  npc_fact_learned: "memory_shadow_event",
  quest_changed: "memory_shadow_event",
  decision_recorded: "memory_shadow_event",
  open_thread_changed: "memory_shadow_event",
  node_reached: "memory_shadow_event",
  narrative_committed: "gm_update_v4_receipt",
  item_granted: "v4_inventory_op_receipt",
  item_removed: "v4_inventory_op_receipt",
  currency_credited: "v4_currency_ledger",
});
const LIMIT = Object.freeze({
  events: 20,
  transitions: 12,
  evidencePerEvent: 6,
  operationsPerTransition: 12,
  claim: 360,
  reason: 360,
  warning: 400,
  warnings: 8,
  operationId: 999_999,
});

function isRecord(value: unknown): value is Dict {
  if (value === null || typeof value !== "object" || Array.isArray(value)) return false;
  const proto = Object.getPrototypeOf(value);
  return proto === Object.prototype || proto === null;
}

function add(out: Issue[], code: string, path: string, message: string): void {
  out.push({ code, path, message });
}

function onlyKeys(value: Dict, allowed: readonly string[], path: string, out: Issue[]): void {
  const allowedSet = new Set(allowed);
  for (const key of Object.keys(value)) {
    if (!allowedSet.has(key)) add(out, "unknown_key", path + "." + key, "Bu alana izin verilmiyor.");
  }
}

function readText(value: unknown, path: string, max: number, out: Issue[]): string | null {
  if (typeof value !== "string") {
    add(out, "invalid_type", path, "Metin alanı string olmalı.");
    return null;
  }
  if (value !== value.trim() || value.length === 0) {
    add(out, "invalid_text", path, "Metin boşlukla başlayamaz/bitmez ve boş olamaz.");
    return null;
  }
  if (value.length > max) {
    add(out, "limit_exceeded", path, "Metin uzunluk sınırını aşıyor.");
    return null;
  }
  if (/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/.test(value)) {
    add(out, "control_character", path, "Desteklenmeyen kontrol karakteri içeriyor.");
    return null;
  }
  return value;
}

function positiveInteger(value: unknown, path: string, max: number, out: Issue[]): number | null {
  if (!Number.isSafeInteger(value) || (value as number) < 1 || (value as number) > max) {
    add(out, "invalid_integer", path, "Pozitif ve sınırlar içinde bir tam sayı gerekli.");
    return null;
  }
  return value as number;
}

function validateEvidenceRef(value: unknown, path: string, out: Issue[]): string | null {
  if (!isRecord(value)) {
    add(out, "invalid_type", path, "Kanıt referansı nesne olmalı.");
    return null;
  }

  if (typeof value.source_kind !== "string") {
    add(out, "invalid_source_kind", path + ".source_kind", "Kanıt kaynağı türü gerekli.");
    return null;
  }

  switch (value.source_kind) {
    case "player_message": {
      onlyKeys(value, ["source_kind", "message_id"], path, out);
      if (typeof value.message_id !== "string" || !/^[1-9][0-9]{0,18}$/.test(value.message_id)) {
        add(out, "invalid_source_id", path + ".message_id", "Mesaj kimliği pozitif BIGINT metni olmalı.");
        return null;
      }
      try {
        if (BigInt(value.message_id) > 9_223_372_036_854_775_807n) {
          add(out, "invalid_source_id", path + ".message_id", "Mesaj kimliği BIGINT sınırını aşıyor.");
          return null;
        }
      } catch {
        add(out, "invalid_source_id", path + ".message_id", "Mesaj kimliği geçersiz.");
        return null;
      }
      return "player_message:" + value.message_id;
    }
    case "gm_update_v4_receipt": {
      onlyKeys(value, ["source_kind", "request_id"], path, out);
      if (typeof value.request_id !== "string" || !UUID_RE.test(value.request_id)) {
        add(out, "invalid_source_id", path + ".request_id", "GM_UPDATE_V4 request_id UUID olmalı.");
        return null;
      }
      return "gm_update_v4_receipt:" + value.request_id.toLowerCase();
    }
    case "memory_shadow_event": {
      onlyKeys(value, ["source_kind", "run_id", "operation_id"], path, out);
      if (typeof value.run_id !== "string" || !UUID_RE.test(value.run_id)) {
        add(out, "invalid_source_id", path + ".run_id", "Memory shadow run_id UUID olmalı.");
        return null;
      }
      const operationId = positiveInteger(value.operation_id, path + ".operation_id", LIMIT.operationId, out);
      if (operationId === null) return null;
      return "memory_shadow_event:" + value.run_id.toLowerCase() + ":" + operationId;
    }
    case "v4_inventory_op_receipt": {
      onlyKeys(value, ["source_kind", "request_id", "op_id"], path, out);
      if (typeof value.request_id !== "string" || !UUID_RE.test(value.request_id) ||
          typeof value.op_id !== "string" || !/^[a-zA-Z0-9_-]{1,100}$/.test(value.op_id)) {
        add(out, "invalid_source_id", path, "V4 envanter makbuzu request_id UUID ve op_id metni olmalı.");
        return null;
      }
      return "v4_inventory_op_receipt:" + value.request_id.toLowerCase() + ":" + value.op_id;
    }
    case "v4_currency_ledger": {
      onlyKeys(value, ["source_kind", "request_id", "op_id"], path, out);
      if (typeof value.request_id !== "string" || !UUID_RE.test(value.request_id) ||
          typeof value.op_id !== "string" || !/^[a-zA-Z0-9_-]{1,100}$/.test(value.op_id)) {
        add(out, "invalid_source_id", path, "V4 para defteri request_id UUID ve op_id metni olmalı.");
        return null;
      }
      return "v4_currency_ledger:" + value.request_id.toLowerCase() + ":" + value.op_id;
    }
    case "s02_check_receipt": {
      onlyKeys(value, ["source_kind", "receipt_id"], path, out);
      if (typeof value.receipt_id !== "string" || !UUID_RE.test(value.receipt_id)) {
        add(out, "invalid_source_id", path + ".receipt_id", "S-02 kontrol makbuzu receipt_id UUID olmalı.");
        return null;
      }
      return value.source_kind + ":" + value.receipt_id.toLowerCase();
    }
    default:
      add(out, "unsupported_source_kind", path + ".source_kind", "Desteklenmeyen kanıt kaynağı.");
      return null;
  }
}

function validateWarningList(value: unknown, path: string, out: Issue[]): void {
  if (value === undefined) return;
  if (!Array.isArray(value)) {
    add(out, "invalid_type", path, "Uyarılar metin dizisi olmalı.");
    return;
  }
  if (value.length > LIMIT.warnings) add(out, "limit_exceeded", path, "En fazla sekiz uyarı verilebilir.");
  const seen = new Set<string>();
  value.forEach((item, index) => {
    const parsed = readText(item, path + "[" + index + "]", LIMIT.warning, out);
    if (parsed === null) return;
    if (seen.has(parsed)) add(out, "duplicate_value", path + "[" + index + "]", "Aynı uyarı birden fazla kez verilemez.");
    seen.add(parsed);
  });
}

/**
 * Validate a watcher proposal against a validated package and a trusted active node.
 * The room, turn and GM request are deliberately supplied/bound by the caller;
 * the model cannot choose or override them.
 */
export function validateAdventureWatchProposal(
  value: unknown,
  packageValue: unknown,
  activeNodeId: string,
): Result {
  const out: Issue[] = [];
  const packageResult = validateAdventurePackage(packageValue);
  if (!packageResult.ok) {
    add(out, "package_invalid", "package", "Önce geçerli bir macera paketi sağlanmalı.");
    return { ok: false, proposal: null, issues: out };
  }
  const adventure = packageResult.package;

  if (!isRecord(value)) {
    add(out, "invalid_root", "$", "Gözcü çıktısı JSON nesnesi olmalı.");
    return { ok: false, proposal: null, issues: out };
  }

  onlyKeys(value, [
    "protocol", "schema_version", "package_id", "package_version",
    "observed_events", "transition_candidates", "canon_warnings", "secret_leak_warnings",
  ], "$", out);

  if (value.protocol !== ADVENTURE_WATCH_PROTOCOL) add(out, "unsupported_protocol", "protocol", "Desteklenmeyen gözcü protokolü.");
  if (value.schema_version !== ADVENTURE_WATCH_SCHEMA_VERSION) add(out, "unsupported_schema_version", "schema_version", "Desteklenmeyen şema sürümü.");
  if (value.package_id !== adventure.package_id) add(out, "package_mismatch", "package_id", "Gözcü çıktısı başka bir macera paketine ait.");
  if (value.package_version !== adventure.package_version) add(out, "package_version_mismatch", "package_version", "Gözcü çıktısı başka bir paket sürümüne ait.");

  const packageChapters = Array.isArray(adventure.chapters) ? adventure.chapters : [];
  const activeNode = packageChapters
    .flatMap((chapter: unknown) => isRecord(chapter) && Array.isArray(chapter.nodes) ? chapter.nodes : [])
    .find((node: unknown) => isRecord(node) && node.node_id === activeNodeId);
  if (!isRecord(activeNode)) {
    add(out, "active_node_missing", "active_node_id", "Sunucunun sağladığı aktif düğüm paket içinde bulunmuyor.");
    return { ok: false, proposal: null, issues: out };
  }

  if (!Array.isArray(value.observed_events)) {
    add(out, "invalid_type", "observed_events", "observed_events bir dizi olmalı.");
    return { ok: false, proposal: null, issues: out };
  }
  if (value.observed_events.length > LIMIT.events) add(out, "limit_exceeded", "observed_events", "Bir turda en fazla 20 olay önerilebilir.");

  const operationIds = new Set<number>();
  value.observed_events.forEach((event, index) => {
    const path = "observed_events[" + index + "]";
    if (!isRecord(event)) {
      add(out, "invalid_type", path, "Olay önerisi nesne olmalı.");
      return;
    }
    const eventType = String(event.event_type ?? "");
    const eventKeys = [
      "operation_id", "event_type", "subject_ref", "claim", "evidence_refs",
      ...(eventType === "item_granted" || eventType === "item_removed" ? ["item_id", "quantity"] : []),
      ...(eventType === "currency_credited" ? ["reason_code", "coins"] : []),
    ];
    onlyKeys(event, eventKeys, path, out);

    const operationId = positiveInteger(event.operation_id, path + ".operation_id", LIMIT.operationId, out);
    if (operationId !== null) {
      if (operationIds.has(operationId)) add(out, "duplicate_operation_id", path + ".operation_id", "operation_id aynı turdaki olay önerileri arasında benzersiz olmalı.");
      operationIds.add(operationId);
    }

    if (typeof event.event_type !== "string" || !EVENT_TYPES.has(event.event_type)) {
      add(out, "unsupported_event_type", path + ".event_type", "Desteklenmeyen macera olayı türü.");
    }

    if (event.subject_ref !== undefined) {
      const subject = readText(event.subject_ref, path + ".subject_ref", 140, out);
      if (subject && !SUBJECT_RE.test(subject)) add(out, "invalid_subject_ref", path + ".subject_ref", "Özne referansı bilinen tür öneklerinden birini kullanmalı.");
    }
    const requiredSubject: Record<string, string> = {
      clue_discovered: "clue:",
      npc_fact_learned: "npc:",
      quest_changed: "quest:",
      decision_recorded: "decision:",
      open_thread_changed: "thread:",
      node_reached: "node:",
    };
    const prefix = typeof event.event_type === "string" ? requiredSubject[event.event_type] : undefined;
    if (prefix && (typeof event.subject_ref !== "string" || !event.subject_ref.startsWith(prefix))) {
      add(out, "subject_type_mismatch", path + ".subject_ref", "Bu olay türü için uygun türde subject_ref gerekli.");
    }

    readText(event.claim, path + ".claim", LIMIT.claim, out);
    if (eventType === "item_granted" || eventType === "item_removed") {
      const itemId = readText(event.item_id, path + ".item_id", 120, out);
      if (itemId === null || !/^[a-zA-Z0-9:_-]+$/.test(itemId) ||
          !Number.isSafeInteger(event.quantity) || (event.quantity as number) < 1 || (event.quantity as number) > 99) {
        add(out, "invalid_inventory_event", path, "Envanter olayı item_id ve 1–99 aralığında quantity içermeli.");
      }
    } else if (eventType === "currency_credited") {
      if (event.reason_code !== "quest_reward" || !isRecord(event.coins)) {
        add(out, "invalid_currency_event", path, "Para olayı yalnızca quest_reward kredisi olabilir.");
      } else {
        const keys = Object.keys(event.coins);
        if (keys.some(key => !["cp", "sp", "ep", "gp", "pp"].includes(key))) {
          add(out, "invalid_currency_event", path + ".coins", "Para birimi alanları cp, sp, ep, gp, pp ile sınırlıdır.");
        }
        let total = 0;
        for (const key of ["cp", "sp", "ep", "gp", "pp"]) {
          const amount = event.coins[key] === undefined ? 0 : event.coins[key];
          if (!Number.isSafeInteger(amount) || (amount as number) < 0) {
            add(out, "invalid_currency_event", path + ".coins." + key, "Para miktarı negatif olmayan güvenli tam sayı olmalı.");
          } else total += amount as number;
        }
        if (total < 1) add(out, "invalid_currency_event", path + ".coins", "Quest reward kredisi sıfır olamaz.");
      }
    }

    if (!Array.isArray(event.evidence_refs) || event.evidence_refs.length < 1 || event.evidence_refs.length > LIMIT.evidencePerEvent) {
      add(out, "evidence_required", path + ".evidence_refs", "Her olay 1–6 kanıt referansı taşımalı.");
      return;
    }

    const refs = new Set<string>();
    const kinds = new Set<string>();
    event.evidence_refs.forEach((ref, refIndex) => {
      const identity = validateEvidenceRef(ref, path + ".evidence_refs[" + refIndex + "]", out);
      if (identity) {
        if (refs.has(identity)) add(out, "duplicate_evidence_ref", path + ".evidence_refs[" + refIndex + "]", "Aynı kanıt referansı bu olayda tekrarlanamaz.");
        refs.add(identity);
      }
      if (isRecord(ref) && typeof ref.source_kind === "string") kinds.add(ref.source_kind);
    });

    const requiredKind = typeof event.event_type === "string" ? REQUIRED_SOURCE[event.event_type] : undefined;
    if (requiredKind && !kinds.has(requiredKind)) {
      add(out, "required_evidence_source_missing", path + ".evidence_refs", "Bu olay türü için gerekli kanıt kaynağı yok: " + requiredKind);
    }
  });

  validateWarningList(value.canon_warnings, "canon_warnings", out);
  validateWarningList(value.secret_leak_warnings, "secret_leak_warnings", out);

  if (!Array.isArray(value.transition_candidates)) {
    add(out, "invalid_type", "transition_candidates", "transition_candidates bir dizi olmalı.");
    return { ok: false, proposal: null, issues: out };
  }
  if (value.transition_candidates.length > LIMIT.transitions) add(out, "limit_exceeded", "transition_candidates", "En fazla 12 geçiş adayı verilebilir.");

  const availableTransitions = Array.isArray(activeNode.transitions) ? activeNode.transitions : [];
  const transitionsById = new Map<string, Dict>();
  for (const transition of availableTransitions) {
    if (isRecord(transition) && typeof transition.transition_id === "string") {
      transitionsById.set(transition.transition_id, transition);
    }
  }

  const proposedTransitionIds = new Set<string>();
  value.transition_candidates.forEach((candidate, index) => {
    const path = "transition_candidates[" + index + "]";
    if (!isRecord(candidate)) {
      add(out, "invalid_type", path, "Geçiş adayı nesne olmalı.");
      return;
    }
    onlyKeys(candidate, ["transition_id", "target_node_id", "reason", "evidence_operation_ids"], path, out);
    const transitionId = readText(candidate.transition_id, path + ".transition_id", 120, out);
    const targetNodeId = readText(candidate.target_node_id, path + ".target_node_id", 120, out);
    readText(candidate.reason, path + ".reason", LIMIT.reason, out);

    if (transitionId) {
      if (proposedTransitionIds.has(transitionId)) add(out, "duplicate_transition_candidate", path + ".transition_id", "Aynı geçiş bir turda iki kez önerilemez.");
      proposedTransitionIds.add(transitionId);
      const declared = transitionsById.get(transitionId);
      if (!declared) add(out, "transition_not_declared", path + ".transition_id", "Bu geçiş aktif düğümün macera paketinde tanımlı değil.");
      else if (targetNodeId && declared.target_node_id !== targetNodeId) {
        add(out, "transition_target_mismatch", path + ".target_node_id", "Hedef düğüm, pakette tanımlı geçiş hedefiyle eşleşmiyor.");
      }
    }

    const evidenceIds = candidate.evidence_operation_ids;
    if (!Array.isArray(evidenceIds) || evidenceIds.length < 1 || evidenceIds.length > LIMIT.operationsPerTransition) {
      add(out, "transition_evidence_required", path + ".evidence_operation_ids", "Geçiş adayı 1–12 olay operation_id referansı taşımalı.");
      return;
    }
    const seen = new Set<number>();
    evidenceIds.forEach((rawId, evidenceIndex) => {
      const id = positiveInteger(rawId, path + ".evidence_operation_ids[" + evidenceIndex + "]", LIMIT.operationId, out);
      if (id === null) return;
      if (seen.has(id)) add(out, "duplicate_transition_evidence", path + ".evidence_operation_ids[" + evidenceIndex + "]", "Olay referansı tekrarlanamaz.");
      seen.add(id);
      if (!operationIds.has(id)) add(out, "unknown_transition_evidence", path + ".evidence_operation_ids[" + evidenceIndex + "]", "Geçiş adayı bu turda önerilmemiş bir olaya bağlanıyor.");
    });
  });

  return out.length ? { ok: false, proposal: null, issues: out } : { ok: true, proposal: value, issues: [] };
}
