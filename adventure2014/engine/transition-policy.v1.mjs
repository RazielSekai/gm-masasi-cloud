const isRecord = (value) => Boolean(value) && typeof value === "object" && !Array.isArray(value);
const ID_RE = /^[A-Za-z0-9][A-Za-z0-9:._-]{1,219}$/;

function fail(code, message, details = {}) {
  return { ok: false, code, message, ...details };
}

export function validateTransitionPolicyShape(policy) {
  if (!isRecord(policy)) return fail("POLICY_NOT_OBJECT", "Geçiş politikası nesne olmalı.");
  const required = [
    "schema_version", "policy_id", "transition_id", "from_node_id", "target_node_id",
    "policy_kind", "evaluation_mode", "requirements", "evaluation_status", "blockers",
  ];
  const allowed = new Set(required);
  if (Object.keys(policy).some((key) => !allowed.has(key))) {
    return fail("POLICY_FIELD_UNKNOWN", "Geçiş politikasında bilinmeyen alan var.");
  }
  for (const key of required) {
    if (!(key in policy)) return fail("POLICY_FIELD_MISSING", "Zorunlu politika alanı eksik.", { field: key });
  }
  if (policy.schema_version !== 1) return fail("POLICY_VERSION_UNSUPPORTED", "Yalnızca transition policy v1 desteklenir.");
  for (const key of ["policy_id", "transition_id", "from_node_id", "target_node_id"]) {
    if (typeof policy[key] !== "string" || !ID_RE.test(policy[key])) {
      return fail("POLICY_ID_INVALID", "Politika kimliği geçersiz.", { field: key });
    }
  }
  if (!["node_completion", "branch_selection"].includes(policy.policy_kind)) {
    return fail("POLICY_KIND_INVALID", "Geçersiz politika türü.");
  }
  if (!["all", "any"].includes(policy.evaluation_mode)) {
    return fail("POLICY_MODE_INVALID", "Geçersiz değerlendirme modu.");
  }
  if (!Array.isArray(policy.requirements) || policy.requirements.length < 1) {
    return fail("POLICY_REQUIREMENTS_EMPTY", "Politika en az bir kanıt gereksinimi içermeli.");
  }
  const requirementIds = new Set();
  for (let index = 0; index < policy.requirements.length; index += 1) {
    const requirement = policy.requirements[index];
    if (!isRecord(requirement)) {
      return fail("POLICY_REQUIREMENT_INVALID", "Kanıt gereksinimi nesne olmalı.", { index });
    }
    const requirementAllowed = new Set(["requirement_id", "evidence_type", "selector", "selector_status", "source_capability", "mandatory"]);
    if (Object.keys(requirement).some((key) => !requirementAllowed.has(key))) {
      return fail("POLICY_REQUIREMENT_FIELD_UNKNOWN", "Kanıt gereksiniminde bilinmeyen alan var.", { index });
    }
    for (const key of ["requirement_id", "evidence_type", "source_capability"]) {
      if (typeof requirement[key] !== "string" || !ID_RE.test(requirement[key])) {
        return fail("POLICY_REQUIREMENT_FIELD_INVALID", "Kanıt gereksinimi kimliği/türü geçersiz.", { index, field: key });
      }
    }
    if (requirementIds.has(requirement.requirement_id)) {
      return fail("POLICY_REQUIREMENT_ID_DUPLICATE", "Politika içinde yinelenen requirement_id var.", { requirement_id: requirement.requirement_id });
    }
    requirementIds.add(requirement.requirement_id);
    if (!isRecord(requirement.selector) || !["draft", "resolved"].includes(requirement.selector_status) || typeof requirement.mandatory !== "boolean") {
      return fail("POLICY_REQUIREMENT_SELECTOR_INVALID", "selector nesne ve mandatory boolean olmalı.", { index });
    }
  }
  if (!["blocked", "ready"].includes(policy.evaluation_status)) {
    return fail("POLICY_STATUS_INVALID", "evaluation_status blocked veya ready olmalı.");
  }
  if (!Array.isArray(policy.blockers) || policy.blockers.some((x) => typeof x !== "string" || !x.trim())) {
    return fail("POLICY_BLOCKERS_INVALID", "blockers boş olmayan metinlerden oluşan liste olmalı.");
  }
  if (new Set(policy.blockers).size !== policy.blockers.length) {
    return fail("POLICY_BLOCKERS_DUPLICATE", "blockers içinde yinelenen değer var.");
  }
  return { ok: true };
}

export function assessTransitionPolicyReadiness(policy, capabilityMatrix) {
  const shape = validateTransitionPolicyShape(policy);
  if (!shape.ok) return { status: "blocked", blockers: [shape.code], error: shape };

  if (!isRecord(capabilityMatrix) || capabilityMatrix.schema_version !== 1 ||
      !isRecord(capabilityMatrix.policy_engine) || !Array.isArray(capabilityMatrix.capabilities)) {
    return { status: "blocked", blockers: ["CAPABILITY_MATRIX_INVALID"] };
  }

  const blockers = new Set();
  if (capabilityMatrix.policy_engine.status !== "implemented") {
    blockers.add("TRANSITION_EVALUATOR_NOT_IMPLEMENTED");
  }

  const capabilities = new Map();
  for (const entry of capabilityMatrix.capabilities) {
    if (!isRecord(entry) || typeof entry.evidence_type !== "string" || capabilities.has(entry.evidence_type)) {
      return { status: "blocked", blockers: ["CAPABILITY_MATRIX_ENTRY_INVALID"] };
    }
    capabilities.set(entry.evidence_type, entry);
  }

  for (const requirement of policy.requirements) {
    if (requirement.selector_status !== "resolved") {
      blockers.add("POLICY_SELECTOR_NOT_RESOLVED:" + requirement.requirement_id);
    }
    if (requirement.source_capability !== requirement.evidence_type) {
      blockers.add("EVIDENCE_CAPABILITY_ALIAS_MISMATCH:" + requirement.requirement_id);
      continue;
    }
    const capability = capabilities.get(requirement.source_capability);
    if (!capability) {
      blockers.add("EVIDENCE_CAPABILITY_UNKNOWN:" + requirement.source_capability);
      continue;
    }
    if (capability.source_state !== "stored") {
      blockers.add("EVIDENCE_SOURCE_" + String(capability.source_state || "unknown").toUpperCase() + ":" + requirement.evidence_type);
    }
    if (capability.transition_evaluator !== "implemented") {
      blockers.add("EVIDENCE_EVALUATOR_NOT_IMPLEMENTED:" + requirement.evidence_type);
    }
  }

  const ordered = [...blockers].sort();
  return { status: ordered.length ? "blocked" : "ready", blockers: ordered };
}

export function validateAdventureTransitionPolicies(adventurePackage, capabilityMatrix) {
  if (!isRecord(adventurePackage) || !Array.isArray(adventurePackage.chapters)) {
    return fail("ADVENTURE_PACKAGE_INVALID", "Macera paketi chapters dizisi içermeli.");
  }
  const seenNodeIds = new Set();
  const seenTransitionIds = new Set();
  const transitions = [];
  for (const chapter of adventurePackage.chapters) {
    if (!isRecord(chapter) || !Array.isArray(chapter.nodes)) {
      return fail("ADVENTURE_CHAPTER_INVALID", "chapter.nodes dizisi gerekli.");
    }
    for (const node of chapter.nodes) {
      if (!isRecord(node) || typeof node.node_id !== "string" || !Array.isArray(node.transitions)) {
        return fail("ADVENTURE_NODE_INVALID", "node_id ve transitions gerekli.");
      }
      if (seenNodeIds.has(node.node_id)) return fail("NODE_ID_DUPLICATE", "Yinelenen node_id.", { node_id: node.node_id });
      seenNodeIds.add(node.node_id);
      for (const transition of node.transitions) transitions.push({ node, transition });
    }
  }

  const counts = { total: transitions.length, ready: 0, blocked: 0, requirements: 0 };
  const issues = [];
  for (const { node, transition } of transitions) {
    if (!isRecord(transition) || typeof transition.transition_id !== "string" ||
        typeof transition.target_node_id !== "string") {
      issues.push({ code: "TRANSITION_INVALID", transition_id: transition?.transition_id ?? null });
      continue;
    }
    if (seenTransitionIds.has(transition.transition_id)) {
      issues.push({ code: "TRANSITION_ID_DUPLICATE", transition_id: transition.transition_id });
      continue;
    }
    seenTransitionIds.add(transition.transition_id);
    if (!seenNodeIds.has(transition.target_node_id)) {
      issues.push({ code: "TRANSITION_TARGET_UNKNOWN", transition_id: transition.transition_id, target_node_id: transition.target_node_id });
      continue;
    }
    const policy = transition.completion_policy;
    if (!policy) {
      issues.push({ code: "TRANSITION_POLICY_MISSING", transition_id: transition.transition_id });
      continue;
    }
    const shape = validateTransitionPolicyShape(policy);
    if (!shape.ok) {
      issues.push({ code: shape.code, transition_id: transition.transition_id, details: shape });
      continue;
    }
    if (policy.transition_id !== transition.transition_id ||
        policy.from_node_id !== node.node_id ||
        policy.target_node_id !== transition.target_node_id) {
      issues.push({ code: "POLICY_TRANSITION_BINDING_MISMATCH", transition_id: transition.transition_id });
      continue;
    }
    const readiness = assessTransitionPolicyReadiness(policy, capabilityMatrix);
    counts.requirements += policy.requirements.length;
    if (readiness.status !== policy.evaluation_status ||
        JSON.stringify(readiness.blockers) !== JSON.stringify([...policy.blockers].sort())) {
      issues.push({
        code: "POLICY_READINESS_DECLARATION_MISMATCH",
        transition_id: transition.transition_id,
        declared_status: policy.evaluation_status,
        computed_status: readiness.status,
        declared_blockers: policy.blockers,
        computed_blockers: readiness.blockers,
      });
      continue;
    }
    counts[readiness.status] += 1;
  }

  if (issues.length) return { ok: false, code: "ADVENTURE_TRANSITION_POLICY_VALIDATION_FAILED", issues, counts };
  return { ok: true, counts, live_ready: counts.blocked === 0 && counts.total > 0 };
}

export function assertTransitionExecutable(policy, capabilityMatrix) {
  const readiness = assessTransitionPolicyReadiness(policy, capabilityMatrix);
  if (readiness.status !== "ready") {
    const error = new Error("Geçiş kanıtları doğrulanamadı; politika kapalı kalmalı.");
    error.code = "ADVENTURE_TRANSITION_BLOCKED";
    error.blockers = readiness.blockers;
    throw error;
  }
  return readiness;
}
