/**
 * Typed, declarative completion policy for adventure transitions.
 * Conditions are conjunctive and evidence-based; evaluation never confirms truth
 * or authorizes node advancement.
 */
export type CompletionEventType =
  | "clue_discovered"
  | "npc_fact_learned"
  | "quest_changed"
  | "decision_recorded"
  | "open_thread_changed"
  | "roll_resolved";

export type CompletionRequirement = {
  requirement_id: string;
  event_type: CompletionEventType;
  source_kind: "memory_shadow_event" | "s02_check_receipt";
  subject_ref?: string;
  memory_change_type?: "added" | "updated" | "removed" | "resolved";
  ability?: "str" | "dex" | "con" | "int" | "wis" | "cha";
  check_outcome?: "success" | "failure";
};

export type CompletionPolicy = {
  policy_version: 1;
  requirements: CompletionRequirement[];
};

type Dict = Record<string, unknown>;
type Issue = { code: string; path: string; message: string };
type ValidationResult =
  | { ok: true; policy: CompletionPolicy; issues: [] }
  | { ok: false; policy: null; issues: Issue[] };

type EvidenceSource = {
  source_kind: string;
  proof_level: string;
  details?: Dict;
};
type EvidenceEvent = {
  operation_id: number;
  event_type: string;
  subject_ref?: string;
  sources: EvidenceSource[];
};

export type CompletionPolicyEvaluation = {
  satisfied: boolean;
  satisfied_requirement_ids: string[];
  missing_requirements: Array<{
    requirement_id: string;
    reason: "matching_event_missing" | "matching_source_missing";
  }>;
  matched_operation_ids: number[];
};

const REQUIREMENT_ID = /^requirement:[a-z0-9]+(?:-[a-z0-9]+)*$/;
const SUBJECT = /^(?:npc|clue|quest|decision|thread):[a-z0-9]+(?:-[a-z0-9]+)*$/;
const PREFIX: Record<Exclude<CompletionEventType, "roll_resolved">, string> = {
  clue_discovered: "clue:",
  npc_fact_learned: "npc:",
  quest_changed: "quest:",
  decision_recorded: "decision:",
  open_thread_changed: "thread:",
};
const MEMORY_CHANGES: Record<Exclude<CompletionEventType, "roll_resolved">, readonly string[]> = {
  clue_discovered: ["added"],
  npc_fact_learned: ["added", "updated"],
  quest_changed: ["added", "updated", "removed", "resolved"],
  decision_recorded: ["added", "updated", "removed", "resolved"],
  open_thread_changed: ["added", "updated", "removed", "resolved"],
};
const MEMORY_EVENTS = new Set(Object.keys(PREFIX));
const ABILITIES = new Set(["str", "dex", "con", "int", "wis", "cha"]);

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
  for (const key of Object.keys(value)) {
    if (!accepted.has(key)) add(out, "unknown_key", path + "." + key, "Bu tamamlama politikası alanına izin verilmiyor.");
  }
}
function cleanText(value: unknown): value is string {
  return typeof value === "string" && value.length > 0 && value === value.trim() &&
    value.length <= 140 && !/[\u0000-\u001F\u007F]/.test(value);
}

/** Validate a small, bounded, all-of policy. Empty or executable conditions are not supported. */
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
    const allowed = memoryEvent
      ? ["requirement_id", "event_type", "source_kind", "subject_ref", "memory_change_type"]
      : rollEvent
        ? ["requirement_id", "event_type", "source_kind", "ability", "check_outcome"]
        : ["requirement_id", "event_type", "source_kind"];
    exactKeys(item, allowed, path, issues);

    if (!cleanText(item.requirement_id) || !REQUIREMENT_ID.test(String(item.requirement_id))) {
      add(issues, "invalid_requirement_id", path + ".requirement_id", "Koşul kimliği requirement:<slug> biçiminde olmalı.");
    } else if (ids.has(String(item.requirement_id))) {
      add(issues, "duplicate_requirement_id", path + ".requirement_id", "Koşul kimliği politika içinde benzersiz olmalı.");
    } else {
      ids.add(String(item.requirement_id));
    }

    if (!memoryEvent && !rollEvent) {
      add(issues, "unsupported_completion_event", path + ".event_type", "Bu olay türü tamamlanma koşulu olarak desteklenmiyor.");
      return;
    }

    const expectedSource = memoryEvent ? "memory_shadow_event" : "s02_check_receipt";
    if (item.source_kind !== expectedSource) {
      add(issues, "completion_source_mismatch", path + ".source_kind", "Olay türü için gerekli kanıt kaynağı " + expectedSource + " olmalı.");
    }

    let requirement: CompletionRequirement | null = null;
    if (memoryEvent) {
      const prefix = PREFIX[eventType as keyof typeof PREFIX];
      if (!cleanText(item.subject_ref) || !SUBJECT.test(String(item.subject_ref)) || !String(item.subject_ref).startsWith(prefix)) {
        add(issues, "completion_subject_invalid", path + ".subject_ref", "Koşul, olay türüne uygun tam bir subject_ref taşımalı.");
      }
      const changes = MEMORY_CHANGES[eventType as keyof typeof MEMORY_CHANGES];
      if (typeof item.memory_change_type !== "string" || !changes.includes(item.memory_change_type)) {
        add(issues, "completion_change_type_invalid", path + ".memory_change_type", "Bu olay türü için desteklenen bir Memory Shadow change_type gerekli.");
      }
      if (cleanText(item.requirement_id) && prefix && cleanText(item.subject_ref) &&
          typeof item.memory_change_type === "string" && changes.includes(item.memory_change_type)) {
        requirement = {
          requirement_id: item.requirement_id, event_type: eventType as CompletionEventType,
          source_kind: "memory_shadow_event", subject_ref: item.subject_ref,
          memory_change_type: item.memory_change_type as CompletionRequirement["memory_change_type"]
        };
      }
    } else {
      if (typeof item.ability !== "string" || !ABILITIES.has(item.ability)) {
        add(issues, "completion_ability_invalid", path + ".ability", "Yetenek koşulu str, dex, con, int, wis veya cha olmalı.");
      }
      if (item.check_outcome !== "success" && item.check_outcome !== "failure") {
        add(issues, "completion_outcome_invalid", path + ".check_outcome", "Kontrol sonucu success veya failure olmalı.");
      }
      if (cleanText(item.requirement_id) && typeof item.ability === "string" && ABILITIES.has(item.ability) &&
          (item.check_outcome === "success" || item.check_outcome === "failure")) {
        requirement = {
          requirement_id: item.requirement_id, event_type: "roll_resolved",
          source_kind: "s02_check_receipt", ability: item.ability as CompletionRequirement["ability"],
          check_outcome: item.check_outcome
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

/**
 * Checks whether distinct resolved event records satisfy every policy requirement.
 * A match is evidence readiness only; it never establishes truth or advancement.
 */
export function evaluateAdventureCompletionPolicy(
  policyValue: unknown,
  events: readonly EvidenceEvent[]
): CompletionPolicyEvaluation {
  const validated = validateAdventureCompletionPolicy(policyValue);
  if (!validated.ok) {
    return {
      satisfied: false, satisfied_requirement_ids: [],
      missing_requirements: [{ requirement_id: "requirement:invalid-policy", reason: "matching_event_missing" }],
      matched_operation_ids: []
    };
  }

  const usedOperations = new Set<number>();
  const satisfiedIds: string[] = [];
  const missing: CompletionPolicyEvaluation["missing_requirements"] = [];
  const matchedOperationIds: number[] = [];

  for (const requirement of validated.policy.requirements) {
    const eventCandidates = events.filter(event =>
      event.event_type === requirement.event_type &&
      (requirement.subject_ref === undefined || event.subject_ref === requirement.subject_ref) &&
      !usedOperations.has(event.operation_id)
    );
    if (!eventCandidates.length) {
      missing.push({ requirement_id: requirement.requirement_id, reason: "matching_event_missing" });
      continue;
    }
    const match = eventCandidates.find(event => event.sources.some(source => {
      if (source.source_kind !== requirement.source_kind) return false;
      if (requirement.source_kind === "memory_shadow_event") {
        return source.proof_level === "source_confirmed_provenance" &&
          source.details?.change_type === requirement.memory_change_type;
      }
      const details = source.details;
      return source.proof_level === "mechanical_result" &&
        details?.ability === requirement.ability &&
        details?.success === (requirement.check_outcome === "success");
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
    matched_operation_ids: matchedOperationIds
  };
}
