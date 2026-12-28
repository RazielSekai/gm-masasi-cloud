/**
 * Typed, declarative completion policy for adventure transitions.
 * All requirements are conjunctive. Evaluation reports evidence/state matches
 * only; it never mutates game state, confirms narrative truth, or advances nodes.
 */
import {
  evaluateCanonicalStateRequirement,
  type CanonicalAdventureState,
  type CanonicalRequirementResult
} from "./adventure-state.v1.ts";

export type MemoryCompletionEventType =
  | "clue_discovered" | "npc_fact_learned" | "quest_changed"
  | "decision_recorded" | "open_thread_changed";
export type CompletionEventType = MemoryCompletionEventType | "roll_resolved"
  | "item_granted" | "item_removed" | "currency_credited"
  | "quest_status_is" | "clue_present" | "decision_present" | "open_thread_present";
export type QuestStatus = "offered" | "accepted" | "in_progress" | "ready_to_turn_in" | "completed" | "failed";

export type CompletionRequirement = {
  requirement_id: string;
  event_type: CompletionEventType;
  source_kind: "memory_shadow_event" | "s02_check_receipt" | "persisted_gm_memory"
    | "v4_inventory_op_receipt" | "v4_currency_ledger";
  subject_ref?: string;
  memory_change_type?: "added" | "updated" | "removed" | "resolved";
  ability?: "str" | "dex" | "con" | "int" | "wis" | "cha";
  check_outcome?: "success" | "failure";
  item_id?: string;
  quantity?: number;
  reason_code?: "quest_reward";
  coins?: { cp?: number; sp?: number; ep?: number; gp?: number; pp?: number };
  quest_ref?: string;
  clue_ref?: string;
  decision_ref?: string;
  thread_ref?: string;
  status?: QuestStatus;
};

export type CompletionPolicy = { policy_version: 1; requirements: CompletionRequirement[] };
type Dict = Record<string, unknown>;
type Issue = { code: string; path: string; message: string };
type ValidationResult =
  | { ok: true; policy: CompletionPolicy; issues: [] }
  | { ok: false; policy: null; issues: Issue[] };

type EvidenceSource = { source_kind: string; proof_level: string; details?: Dict };
type EvidenceEvent = { operation_id: number; event_type: string; subject_ref?: string; sources: EvidenceSource[] };

export type CompletionPolicyEvaluation = {
  satisfied: boolean;
  satisfied_requirement_ids: string[];
  missing_requirements: Array<{
    requirement_id: string;
    reason:
      | "matching_event_missing" | "matching_source_missing"
      | "canonical_state_missing" | "canonical_collection_missing"
      | "canonical_record_missing" | "canonical_value_mismatch";
  }>;
  matched_operation_ids: number[];
  matched_canonical_refs: string[];
};

const REQUIREMENT_ID = /^requirement:[a-z0-9]+(?:-[a-z0-9]+)*$/;
const SUBJECT_PREFIX: Record<MemoryCompletionEventType, string> = {
  clue_discovered: "clue:", npc_fact_learned: "npc:", quest_changed: "quest:",
  decision_recorded: "decision:", open_thread_changed: "thread:"
};
const SUBJECT_PATTERNS: Record<MemoryCompletionEventType, RegExp> = {
  clue_discovered: /^clue:[a-z0-9]+(?:-[a-z0-9]+)*$/,
  npc_fact_learned: /^npc:[a-z0-9]+(?:-[a-z0-9]+)*$/,
  quest_changed: /^quest:[a-z0-9]+(?:-[a-z0-9]+)*$/,
  decision_recorded: /^decision:[a-z0-9]+(?:-[a-z0-9]+)*$/,
  open_thread_changed: /^thread:[a-z0-9]+(?:-[a-z0-9]+)*$/
};
const MEMORY_CHANGES: Record<MemoryCompletionEventType, readonly string[]> = {
  clue_discovered: ["added"],
  npc_fact_learned: ["added", "updated"],
  quest_changed: ["added", "updated", "removed", "resolved"],
  decision_recorded: ["added", "updated", "removed", "resolved"],
  open_thread_changed: ["added", "updated", "removed", "resolved"]
};
const MEMORY_EVENTS = new Set(Object.keys(SUBJECT_PREFIX));
const INVENTORY_EVENTS = new Set(["item_granted", "item_removed"]);
const CURRENCY_EVENTS = new Set(["currency_credited"]);
const STATE_EVENTS = new Set(["quest_status_is", "clue_present", "decision_present", "open_thread_present"]);
const DENOMINATIONS = ["cp", "sp", "ep", "gp", "pp"] as const;
const ABILITIES = new Set(["str", "dex", "con", "int", "wis", "cha"]);
const QUEST_STATUSES = new Set(["offered", "accepted", "in_progress", "ready_to_turn_in", "completed", "failed"]);
const REF_PATTERNS: Record<string, RegExp> = {
  quest_ref: /^quest:[a-z0-9]+(?:-[a-z0-9]+)*$/,
  clue_ref: /^clue:[a-z0-9]+(?:-[a-z0-9]+)*$/,
  decision_ref: /^decision:[a-z0-9]+(?:-[a-z0-9]+)*$/,
  thread_ref: /^thread:[a-z0-9]+(?:-[a-z0-9]+)*$/
};

function isRecord(value: unknown): value is Dict {
  if (value === null || typeof value !== "object" || Array.isArray(value)) return false;
  const proto = Object.getPrototypeOf(value);
  return proto === Object.prototype || proto === null;
}
function add(out: Issue[], code: string, path: string, message: string): void {
  out.push({ code, path, message });
}
function exactKeys(value: Dict, allowed: readonly string[], path: string, out: Issue[]): void {
  const accepted = new Set(allowed);
  for (const key of Object.keys(value)) if (!accepted.has(key)) {
    add(out, "unknown_key", path + "." + key, "Bu tamamlama politikası alanına izin verilmiyor.");
  }
}
function cleanText(value: unknown, max = 140): value is string {
  return typeof value === "string" && value.length > 0 && value === value.trim() &&
    value.length <= max && !/[\u0000-\u001F\u007F]/.test(value);
}

/** Validate a bounded, declarative AND policy. Free-form expressions are rejected. */
export function validateAdventureCompletionPolicy(value: unknown): ValidationResult {
  const issues: Issue[] = [];
  if (!isRecord(value)) {
    add(issues, "invalid_completion_policy", "completion_policy", "Tamamlama politikası nesne olmalı.");
    return { ok: false, policy: null, issues };
  }
  exactKeys(value, ["policy_version", "requirements"], "completion_policy", issues);
  if (value.policy_version !== 1) add(issues, "unsupported_policy_version", "completion_policy.policy_version", "Yalnızca tamamlama politikası sürüm 1 desteklenir.");
  if (!Array.isArray(value.requirements)) {
    add(issues, "invalid_requirements", "completion_policy.requirements", "requirements bir dizi olmalı.");
    return { ok: false, policy: null, issues };
  }
  if (value.requirements.length < 1 || value.requirements.length > 12) {
    add(issues, "requirement_count_invalid", "completion_policy.requirements", "Politika 1–12 zorunlu koşul içermeli.");
  }

  const ids = new Set<string>();
  const predicates = new Set<string>();
  const parsed: CompletionRequirement[] = [];
  value.requirements.forEach((item, index) => {
    const path = "completion_policy.requirements[" + index + "]";
    if (!isRecord(item)) {
      add(issues, "invalid_requirement", path, "Tamamlama koşulu nesne olmalı.");
      return;
    }
    const eventType = typeof item.event_type === "string" ? item.event_type : "";
    const memoryEvent = MEMORY_EVENTS.has(eventType);
    const rollEvent = eventType === "roll_resolved";
    const stateEvent = STATE_EVENTS.has(eventType);
    const inventoryEvent = INVENTORY_EVENTS.has(eventType);
    const currencyEvent = CURRENCY_EVENTS.has(eventType);
    const allowed = memoryEvent
      ? ["requirement_id", "event_type", "source_kind", "subject_ref", "memory_change_type"]
      : rollEvent
        ? ["requirement_id", "event_type", "source_kind", "ability", "check_outcome"]
        : inventoryEvent
          ? ["requirement_id", "event_type", "source_kind", "item_id", "quantity"]
          : currencyEvent
            ? ["requirement_id", "event_type", "source_kind", "reason_code", "coins"]
            : stateEvent
              ? ["requirement_id", "event_type", "source_kind",
                 ...(eventType === "quest_status_is" ? ["quest_ref", "status"] :
                   eventType === "clue_present" ? ["clue_ref"] :
                   eventType === "decision_present" ? ["decision_ref"] : ["thread_ref"])]
              : ["requirement_id", "event_type", "source_kind"];
    exactKeys(item, allowed, path, issues);

    if (!cleanText(item.requirement_id) || !REQUIREMENT_ID.test(String(item.requirement_id))) {
      add(issues, "invalid_requirement_id", path + ".requirement_id", "Koşul kimliği requirement:<slug> biçiminde olmalı.");
    } else if (ids.has(String(item.requirement_id))) {
      add(issues, "duplicate_requirement_id", path + ".requirement_id", "Koşul kimliği politika içinde benzersiz olmalı.");
    } else ids.add(String(item.requirement_id));

    if (!memoryEvent && !rollEvent && !inventoryEvent && !currencyEvent && !stateEvent) {
      add(issues, "unsupported_completion_event", path + ".event_type", "Bu olay türü tamamlanma koşulu olarak desteklenmiyor.");
      return;
    }

    let requirement: CompletionRequirement | null = null;
    if (memoryEvent) {
      if (item.source_kind !== "memory_shadow_event") {
        add(issues, "completion_source_mismatch", path + ".source_kind", "Memory Shadow olayı için memory_shadow_event gerekli.");
      }
      const prefix = SUBJECT_PREFIX[eventType as MemoryCompletionEventType];
      const changes = MEMORY_CHANGES[eventType as MemoryCompletionEventType];
      if (!cleanText(item.subject_ref) || !SUBJECT_PATTERNS[eventType as MemoryCompletionEventType].test(String(item.subject_ref))) {
        add(issues, "completion_subject_invalid", path + ".subject_ref", "Koşul olay türüne uygun tam subject_ref taşımalı.");
      }
      if (typeof item.memory_change_type !== "string" || !changes.includes(item.memory_change_type)) {
        add(issues, "completion_change_type_invalid", path + ".memory_change_type", "Bu olay türü için desteklenen Memory Shadow change_type gerekli.");
      }
      if (cleanText(item.requirement_id) && cleanText(item.subject_ref) &&
          String(item.subject_ref).startsWith(prefix) && typeof item.memory_change_type === "string" && changes.includes(item.memory_change_type)) {
        requirement = { requirement_id: item.requirement_id, event_type: eventType as MemoryCompletionEventType,
          source_kind: "memory_shadow_event", subject_ref: item.subject_ref,
          memory_change_type: item.memory_change_type as CompletionRequirement["memory_change_type"] };
      }
    } else if (rollEvent) {
      if (item.source_kind !== "s02_check_receipt") add(issues, "completion_source_mismatch", path + ".source_kind", "Zar koşulu için s02_check_receipt gerekli.");
      if (typeof item.ability !== "string" || !ABILITIES.has(item.ability)) add(issues, "completion_ability_invalid", path + ".ability", "Yetenek str, dex, con, int, wis veya cha olmalı.");
      if (item.check_outcome !== "success" && item.check_outcome !== "failure") add(issues, "completion_outcome_invalid", path + ".check_outcome", "Kontrol sonucu success veya failure olmalı.");
      if (cleanText(item.requirement_id) && typeof item.ability === "string" && ABILITIES.has(item.ability) &&
          (item.check_outcome === "success" || item.check_outcome === "failure")) {
        requirement = { requirement_id: item.requirement_id, event_type: "roll_resolved", source_kind: "s02_check_receipt",
          ability: item.ability as CompletionRequirement["ability"], check_outcome: item.check_outcome };
      }
    } else if (inventoryEvent) {
      const expectedAction = eventType === "item_granted" ? "add" : "remove";
      if (item.source_kind !== "v4_inventory_op_receipt") {
        add(issues, "completion_source_mismatch", path + ".source_kind", "Eşya koşulu için v4_inventory_op_receipt gerekli.");
      }
      if (!cleanText(item.item_id, 120) || !/^[a-zA-Z0-9:_-]+$/.test(String(item.item_id))) {
        add(issues, "completion_item_id_invalid", path + ".item_id", "Geçerli katalog item_id gerekli.");
      }
      if (!Number.isSafeInteger(item.quantity) || (item.quantity as number) < 1 || (item.quantity as number) > 99) {
        add(issues, "completion_item_quantity_invalid", path + ".quantity", "Eşya miktarı 1–99 aralığında olmalı.");
      }
      if (cleanText(item.requirement_id) && item.source_kind === "v4_inventory_op_receipt" &&
          cleanText(item.item_id, 120) && /^[a-zA-Z0-9:_-]+$/.test(String(item.item_id)) &&
          Number.isSafeInteger(item.quantity) && (item.quantity as number) >= 1 && (item.quantity as number) <= 99) {
        requirement = {
          requirement_id: item.requirement_id,
          event_type: eventType as "item_granted" | "item_removed",
          source_kind: "v4_inventory_op_receipt",
          item_id: item.item_id,
          quantity: item.quantity as number,
        };
      }
      void expectedAction;
    } else if (currencyEvent) {
      if (item.source_kind !== "v4_currency_ledger") {
        add(issues, "completion_source_mismatch", path + ".source_kind", "Görev ödülü para koşulu için v4_currency_ledger gerekli.");
      }
      if (item.reason_code !== "quest_reward") {
        add(issues, "completion_currency_reason_invalid", path + ".reason_code", "Yalnızca quest_reward kredi hareketi desteklenir.");
      }
      const coinsValue = item.coins;
      if (!isRecord(coinsValue)) {
        add(issues, "completion_currency_amount_invalid", path + ".coins", "Para kupürleri nesne olmalı.");
      } else {
        const coins = coinsValue;
        const keys = Object.keys(coins);
        if (keys.some(key => !DENOMINATIONS.includes(key as typeof DENOMINATIONS[number]))) {
          add(issues, "completion_currency_denomination_invalid", path + ".coins", "Yalnızca cp, sp, ep, gp ve pp kupürleri desteklenir.");
        }
        let total = 0;
        for (const key of DENOMINATIONS) {
          const amount = coins[key] === undefined ? 0 : coins[key];
          if (!Number.isSafeInteger(amount) || (amount as number) < 0) {
            add(issues, "completion_currency_amount_invalid", path + ".coins." + key, "Para kupürü negatif olmayan güvenli tam sayı olmalı.");
          } else total += amount as number;
        }
        if (total < 1) add(issues, "completion_currency_amount_invalid", path + ".coins", "Görev ödülü sıfır olamaz.");
        if (cleanText(item.requirement_id) && item.source_kind === "v4_currency_ledger" &&
            item.reason_code === "quest_reward" && total > 0 &&
            keys.every(key => DENOMINATIONS.includes(key as typeof DENOMINATIONS[number])) &&
            DENOMINATIONS.every(key => Number.isSafeInteger(coins[key] === undefined ? 0 : coins[key]) &&
              ((coins[key] === undefined ? 0 : coins[key]) as number) >= 0)) {
          requirement = {
            requirement_id: item.requirement_id,
            event_type: "currency_credited",
            source_kind: "v4_currency_ledger",
            reason_code: "quest_reward",
            coins: Object.fromEntries(DENOMINATIONS.map(key => [key, coins[key] ?? 0])),
          };
        }
      }
    } else {
      if (item.source_kind !== "persisted_gm_memory") add(issues, "completion_source_mismatch", path + ".source_kind", "Durum koşulu için persisted_gm_memory gerekli.");
      const refKey = eventType === "quest_status_is" ? "quest_ref" :
        eventType === "clue_present" ? "clue_ref" :
        eventType === "decision_present" ? "decision_ref" : "thread_ref";
      const pattern = REF_PATTERNS[refKey];
      if (!cleanText(item[refKey]) || !pattern.test(String(item[refKey]))) {
        add(issues, "completion_state_ref_invalid", path + "." + refKey, "Kanonik durum referansı türü ve biçimiyle eşleşmeli.");
      }
      if (eventType === "quest_status_is" && (typeof item.status !== "string" || !QUEST_STATUSES.has(item.status))) {
        add(issues, "completion_quest_status_invalid", path + ".status", "Görev durumu desteklenen V4 görev durumlarından biri olmalı.");
      }
      if (cleanText(item.requirement_id) && cleanText(item[refKey]) && pattern.test(String(item[refKey])) &&
          (eventType !== "quest_status_is" || (typeof item.status === "string" && QUEST_STATUSES.has(item.status)))) {
        requirement = {
          requirement_id: item.requirement_id, event_type: eventType as CompletionRequirement["event_type"],
          source_kind: "persisted_gm_memory",
          ...(eventType === "quest_status_is" ? { quest_ref: item.quest_ref as string, status: item.status as QuestStatus } :
            eventType === "clue_present" ? { clue_ref: item.clue_ref as string } :
            eventType === "decision_present" ? { decision_ref: item.decision_ref as string } :
            { thread_ref: item.thread_ref as string })
        };
      }
    }
    if (requirement) {
      const predicate = JSON.stringify(requirement);
      if (predicates.has(predicate)) add(issues, "duplicate_completion_requirement", path, "Aynı tamamlanma koşulu yinelenemez.");
      predicates.add(predicate);
      parsed.push(requirement);
    }
  });

  if (issues.length) return { ok: false, policy: null, issues };
  return { ok: true, policy: { policy_version: 1, requirements: parsed }, issues: [] };
}

function isStateRequirement(requirement: CompletionRequirement): boolean {
  return requirement.source_kind === "persisted_gm_memory";
}
function evaluateStateRequirement(
  state: CanonicalAdventureState | null | undefined,
  requirement: CompletionRequirement
): CanonicalRequirementResult {
  if (requirement.event_type === "quest_status_is" && requirement.quest_ref && requirement.status) {
    return evaluateCanonicalStateRequirement(state, {
      requirement_id: requirement.requirement_id, kind: "quest_status_is",
      ref: requirement.quest_ref, status: requirement.status
    });
  }
  if (requirement.event_type === "clue_present" && requirement.clue_ref) {
    return evaluateCanonicalStateRequirement(state, {
      requirement_id: requirement.requirement_id, kind: "clue_present", ref: requirement.clue_ref
    });
  }
  if (requirement.event_type === "decision_present" && requirement.decision_ref) {
    return evaluateCanonicalStateRequirement(state, {
      requirement_id: requirement.requirement_id, kind: "decision_present", ref: requirement.decision_ref
    });
  }
  if (requirement.event_type === "open_thread_present" && requirement.thread_ref) {
    return evaluateCanonicalStateRequirement(state, {
      requirement_id: requirement.requirement_id, kind: "open_thread_present", ref: requirement.thread_ref
    });
  }
  return { status: "missing", requirement_id: requirement.requirement_id, reason: "canonical_value_mismatch" };
}

/**
 * Evaluates evidence events and, when required, a separately validated room snapshot.
 * State-backed requirements use persisted GM state, not model prose or event claims.
 */
export function evaluateAdventureCompletionPolicy(
  policyValue: unknown,
  events: readonly EvidenceEvent[],
  canonicalState?: CanonicalAdventureState | null
): CompletionPolicyEvaluation {
  const validated = validateAdventureCompletionPolicy(policyValue);
  if (!validated.ok) return {
    satisfied: false, satisfied_requirement_ids: [],
    missing_requirements: [{ requirement_id: "requirement:invalid-policy", reason: "matching_event_missing" }],
    matched_operation_ids: [], matched_canonical_refs: []
  };

  const usedOperations = new Set<number>();
  const satisfiedIds: string[] = [];
  const missing: CompletionPolicyEvaluation["missing_requirements"] = [];
  const matchedOperationIds: number[] = [];
  const matchedCanonicalRefs: string[] = [];

  for (const requirement of validated.policy.requirements) {
    if (isStateRequirement(requirement)) {
      const evaluated = evaluateStateRequirement(canonicalState, requirement);
      if (evaluated.status === "matched") {
        satisfiedIds.push(requirement.requirement_id);
        matchedCanonicalRefs.push(evaluated.ref);
      } else {
        missing.push({ requirement_id: requirement.requirement_id, reason: evaluated.reason });
      }
      continue;
    }

    const candidates = events.filter(event =>
      event.event_type === requirement.event_type &&
      (requirement.subject_ref === undefined || event.subject_ref === requirement.subject_ref) &&
      !usedOperations.has(event.operation_id)
    );
    if (!candidates.length) {
      missing.push({ requirement_id: requirement.requirement_id, reason: "matching_event_missing" });
      continue;
    }
    const match = candidates.find(event => event.sources.some(source => {
      if (source.source_kind !== requirement.source_kind) return false;
      if (requirement.source_kind === "memory_shadow_event") {
        return source.proof_level === "source_confirmed_provenance" &&
          source.details?.change_type === requirement.memory_change_type;
      }
      if (requirement.source_kind === "s02_check_receipt") {
        return source.proof_level === "mechanical_result" &&
          source.details?.ability === requirement.ability &&
          source.details?.success === (requirement.check_outcome === "success");
      }
      if (requirement.source_kind === "v4_inventory_op_receipt") {
        return source.proof_level === "source_confirmed_provenance" &&
          source.details?.action === (requirement.event_type === "item_granted" ? "add" : "remove") &&
          source.details?.item_id === requirement.item_id &&
          source.details?.quantity === requirement.quantity;
      }
      if (requirement.source_kind === "v4_currency_ledger") {
        if (source.proof_level !== "source_confirmed_provenance" ||
            source.details?.action !== "credit" ||
            source.details?.reason_code !== requirement.reason_code ||
            !isRecord(source.details?.coins) || !requirement.coins) return false;
        return DENOMINATIONS.every(key =>
          (source.details?.coins as Dict)[key] === (requirement.coins as Dict)[key]
        );
      }
      return false;
    }));
    if (!match) {
      missing.push({ requirement_id: requirement.requirement_id, reason: "matching_source_missing" });
      continue;
    }
    usedOperations.add(match.operation_id);
    satisfiedIds.push(requirement.requirement_id);
    matchedOperationIds.push(match.operation_id);
  }

  return {
    satisfied: missing.length === 0 && satisfiedIds.length === validated.policy.requirements.length,
    satisfied_requirement_ids: satisfiedIds,
    missing_requirements: missing,
    matched_operation_ids: matchedOperationIds,
    matched_canonical_refs: matchedCanonicalRefs
  };
}
