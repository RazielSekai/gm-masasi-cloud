/**
 * Prepare-only CAS contract for committing an adventure node transition.
 *
 * This module re-runs the evidence resolver against trusted room-scoped reads.
 * It emits a deterministic compare-and-swap command; it never writes a row,
 * calls Supabase, confirms narrative truth, or advances a live room.
 */
import { validateAdventurePackage } from "./adventure-package.v1.ts";
import { validateAdventureWatchProposal } from "./adventure-evidence.v1.ts";
import { resolveAdventureEvidence } from "./adventure-evidence-resolver.v1.ts";
import { validateCanonicalAdventureState } from "./adventure-state.v1.ts";

type Dict = Record<string, unknown>;
type Issue = { code: string; path: string; message: string };
type QuestlessPolicy = { policy_version: number; requirements: Dict[] };

export const ADVENTURE_CURSOR_PROTOCOL = "GM_ADVENTURE_CURSOR_V1" as const;
export const ADVENTURE_RECEIPT_PROTOCOL = "GM_ADVENTURE_TRANSITION_RECEIPT_V1" as const;
export const ADVENTURE_COMMIT_PROTOCOL = "GM_ADVENTURE_TRANSITION_COMMIT_V1" as const;

export type AdventureCursorV1 = {
  protocol: typeof ADVENTURE_CURSOR_PROTOCOL;
  schema_version: 1;
  room_id: string;
  package_id: string;
  package_version: string;
  active_node_id: string;
  revision: number;
};

export type AdventureTransitionReceiptV1 = {
  protocol: typeof ADVENTURE_RECEIPT_PROTOCOL;
  schema_version: 1;
  commit_id: string;
  room_id: string;
  package_id: string;
  package_version: string;
  transition_id: string;
  from_node_id: string;
  to_node_id: string;
  evidence_turn_no: number;
  expected_revision: number;
  committed_revision: number;
  evidence_operation_ids: number[];
  v4_receipt_id: string;
  memory_revision: number;
  status: "applied";
};

export type AdventureTransitionCommitPlanV1 = {
  protocol: typeof ADVENTURE_COMMIT_PROTOCOL;
  schema_version: 1;
  commit_id: string;
  room_id: string;
  package_id: string;
  package_version: string;
  transition_id: string;
  from_node_id: string;
  to_node_id: string;
  evidence_turn_no: number;
  evidence_operation_ids: number[];
  satisfied_requirement_ids: string[];
  matched_canonical_refs: string[];
  v4_receipt_id: string;
  expected_room_turn_no: number;
  expected_memory_revision: number;
  expected_cursor_revision: number;
  next_cursor_revision: number;
  expected_active_node_id: string;
  next_active_node_id: string;
};

export type PrepareAdventureTransitionResult =
  | { status: "prepared"; plan: AdventureTransitionCommitPlanV1; issues: [] }
  | { status: "idempotent_replay"; receipt: AdventureTransitionReceiptV1; issues: [] }
  | { status: "rejected"; reason: string; plan?: never; receipt?: never; issues: Issue[] };

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const NODE_ID = /^node:[a-z0-9]+(?:-[a-z0-9]+)*$/;
const TRANSITION_ID = /^transition:[a-z0-9]+(?:-[a-z0-9]+)*$/;

function isRecord(value: unknown): value is Dict {
  if (!value || typeof value !== "object" || Array.isArray(value)) return false;
  const proto = Object.getPrototypeOf(value);
  return proto === Object.prototype || proto === null;
}
function reject(code: string, path: string, message: string, reason = code): PrepareAdventureTransitionResult {
  return { status: "rejected", reason, issues: [{ code, path, message }] };
}
function sameId(a: unknown, b: unknown): boolean {
  return typeof a === "string" && typeof b === "string" && a.toLowerCase() === b.toLowerCase();
}
function exactKeys(value: Dict, allowed: readonly string[], path: string, issues: Issue[]): void {
  const keys = new Set(allowed);
  for (const key of Object.keys(value)) if (!keys.has(key)) {
    issues.push({ code: "unknown_key", path: path + "." + key, message: "Bu sözleşme alanına izin verilmiyor." });
  }
}
function packageNodes(pkg: Dict): Set<string> {
  const nodes = new Set<string>();
  if (!Array.isArray(pkg.chapters)) return nodes;
  for (const chapter of pkg.chapters) {
    if (!isRecord(chapter) || !Array.isArray(chapter.nodes)) continue;
    for (const node of chapter.nodes) if (isRecord(node) && typeof node.node_id === "string") nodes.add(node.node_id);
  }
  return nodes;
}
function declaredTransition(pkg: Dict, fromNodeId: string, transitionId: string): Dict | null {
  if (!Array.isArray(pkg.chapters)) return null;
  for (const chapter of pkg.chapters) {
    if (!isRecord(chapter) || !Array.isArray(chapter.nodes)) continue;
    for (const node of chapter.nodes) {
      if (!isRecord(node) || node.node_id !== fromNodeId || !Array.isArray(node.transitions)) continue;
      const transition = node.transitions.find(item => isRecord(item) && item.transition_id === transitionId);
      return isRecord(transition) ? transition : null;
    }
  }
  return null;
}
function proposalCandidate(proposal: unknown, transitionId: string): Dict | null {
  if (!isRecord(proposal) || !Array.isArray(proposal.transition_candidates)) return null;
  const found = proposal.transition_candidates.filter(item => isRecord(item) && item.transition_id === transitionId);
  return found.length === 1 && isRecord(found[0]) ? found[0] : null;
}
function operationIds(candidate: Dict): number[] | null {
  if (!Array.isArray(candidate.evidence_operation_ids) || candidate.evidence_operation_ids.length < 1 ||
      candidate.evidence_operation_ids.length > 32) return null;
  const values = candidate.evidence_operation_ids;
  if (values.some(value => !Number.isSafeInteger(value) || (value as number) < 1) ||
      new Set(values).size !== values.length) return null;
  return [...values] as number[];
}

function validateCursor(value: unknown, expectedRoomId: string, pkg: Dict): { cursor: AdventureCursorV1 | null; issues: Issue[] } {
  const issues: Issue[] = [];
  if (!isRecord(value)) return { cursor: null, issues: [{ code: "cursor_missing", path: "cursor", message: "Kalıcı macera imleci okuması gerekli." }] };
  exactKeys(value, ["protocol", "schema_version", "room_id", "package_id", "package_version", "active_node_id", "revision"], "cursor", issues);
  if (value.protocol !== ADVENTURE_CURSOR_PROTOCOL || value.schema_version !== 1) {
    issues.push({ code: "cursor_protocol_invalid", path: "cursor.protocol", message: "Desteklenen macera imleci V1 olmalı." });
  }
  if (!sameId(value.room_id, expectedRoomId)) {
    issues.push({ code: "cursor_room_mismatch", path: "cursor.room_id", message: "Macera imleci doğrulanmış oda ile eşleşmiyor." });
  }
  if (value.package_id !== pkg.package_id || value.package_version !== pkg.package_version) {
    issues.push({ code: "cursor_package_mismatch", path: "cursor.package_id", message: "İmleçteki paket kimliği ve sürümü bu paketle eşleşmiyor." });
  }
  if (typeof value.active_node_id !== "string" || !packageNodes(pkg).has(value.active_node_id)) {
    issues.push({ code: "cursor_active_node_invalid", path: "cursor.active_node_id", message: "Aktif düğüm bu sürümlü pakette bulunamadı." });
  }
  if (!Number.isSafeInteger(value.revision) || (value.revision as number) < 0 || value.revision === Number.MAX_SAFE_INTEGER) {
    issues.push({ code: "cursor_revision_invalid", path: "cursor.revision", message: "İmleç revizyonu artırılabilir güvenli bir tam sayı olmalı." });
  }
  return issues.length ? { cursor: null, issues } : { cursor: value as AdventureCursorV1, issues: [] };
}

function validateReceipt(value: unknown, expectedCommitId: string): { receipt: AdventureTransitionReceiptV1 | null; issues: Issue[] } {
  const issues: Issue[] = [];
  if (!isRecord(value)) return { receipt: null, issues: [{ code: "receipt_invalid", path: "prior_receipt", message: "Önceden kayıtlı commit makbuzu nesne olmalı." }] };
  exactKeys(value, [
    "protocol", "schema_version", "commit_id", "room_id", "package_id", "package_version",
    "transition_id", "from_node_id", "to_node_id", "evidence_turn_no",
    "expected_revision", "committed_revision", "evidence_operation_ids",
    "v4_receipt_id", "memory_revision", "status"
  ], "prior_receipt", issues);
  if (value.protocol !== ADVENTURE_RECEIPT_PROTOCOL || value.schema_version !== 1 ||
      !sameId(value.commit_id, expectedCommitId) || value.status !== "applied") {
    issues.push({ code: "receipt_identity_invalid", path: "prior_receipt", message: "Önceki makbuz aynı commit kimliğine ait, uygulanmış V1 makbuzu olmalı." });
  }
  if (!UUID.test(String(value.room_id)) || !UUID.test(String(value.commit_id)) ||
      !UUID.test(String(value.v4_receipt_id)) ||
      typeof value.package_id !== "string" || typeof value.package_version !== "string" ||
      typeof value.transition_id !== "string" || !TRANSITION_ID.test(value.transition_id) ||
      typeof value.from_node_id !== "string" || !NODE_ID.test(value.from_node_id) ||
      typeof value.to_node_id !== "string" || !NODE_ID.test(value.to_node_id)) {
    issues.push({ code: "receipt_fields_invalid", path: "prior_receipt", message: "Önceki makbuz kimlik alanları geçersiz." });
  }
  for (const key of ["evidence_turn_no", "expected_revision", "committed_revision", "memory_revision"]) {
    const n = value[key];
    if (!Number.isSafeInteger(n) || (n as number) < 0) issues.push({ code: "receipt_number_invalid", path: "prior_receipt." + key, message: "Makbuz sayısal alanı güvenli ve negatif olmayan tam sayı olmalı." });
  }
  if (Number.isSafeInteger(value.expected_revision) && value.committed_revision !== (value.expected_revision as number) + 1) {
    issues.push({ code: "receipt_revision_invalid", path: "prior_receipt.committed_revision", message: "Makbuz imleç revizyonunu tam bir artırmış olmalı." });
  }
  if (Number.isSafeInteger(value.memory_revision) && (value.memory_revision as number) < 1) {
    issues.push({ code: "receipt_memory_revision_invalid", path: "prior_receipt.memory_revision", message: "V4 makbuzu pozitif hafıza revizyonu taşımalı." });
  }
  if (!Array.isArray(value.evidence_operation_ids) || value.evidence_operation_ids.length < 1 ||
      value.evidence_operation_ids.some(x => !Number.isSafeInteger(x) || (x as number) < 1) ||
      new Set(value.evidence_operation_ids).size !== value.evidence_operation_ids.length) {
    issues.push({ code: "receipt_operations_invalid", path: "prior_receipt.evidence_operation_ids", message: "Makbuz benzersiz, pozitif operation_id listesi içermeli." });
  }
  return issues.length ? { receipt: null, issues } : { receipt: value as AdventureTransitionReceiptV1, issues: [] };
}

/**
 * Create the initial cursor value for a future authenticated storage adapter.
 * This only returns data; it does not insert or modify a database row.
 */
export function createInitialAdventureCursorV1(
  expectedRoomId: string,
  packageValue: unknown
): { ok: true; cursor: AdventureCursorV1; issues: [] } | { ok: false; cursor: null; issues: Issue[] } {
  if (!UUID.test(expectedRoomId)) {
    return { ok: false, cursor: null, issues: [{ code: "invalid_room_id", path: "expectedRoomId", message: "Sunucu oda UUID'si geçerli olmalı." }] };
  }
  const validated = validateAdventurePackage(packageValue);
  if (!validated.ok) return { ok: false, cursor: null, issues: validated.issues };
  return {
    ok: true,
    cursor: {
      protocol: ADVENTURE_CURSOR_PROTOCOL, schema_version: 1,
      room_id: expectedRoomId,
      package_id: String(validated.package.package_id),
      package_version: String(validated.package.package_version),
      active_node_id: String(validated.package.start_node_id),
      revision: 0
    },
    issues: []
  };
}

/**
 * Prepare an atomic compare-and-swap command for a single transition.
 *
 * expectedRoomId, cursor, sourceValue, canonicalStateValue and priorReceiptValue
 * must be loaded by a trusted server adapter using authenticated room scope.
 * commitId must be generated by that server adapter, never by the model/player.
 * No writes occur here.
 */
export function prepareAdventureTransitionCommitV1(input: {
  expectedRoomId: string;
  cursorValue: unknown;
  packageValue: unknown;
  proposalValue: unknown;
  transitionId: string;
  evidenceTurnNo: number;
  sourceValue: unknown;
  canonicalStateValue: unknown;
  commitId: string;
  priorReceiptValue?: unknown | null;
}): PrepareAdventureTransitionResult {
  if (!UUID.test(input.expectedRoomId)) return reject("invalid_room_id", "expectedRoomId", "Doğrulanmış oda UUID'si geçerli olmalı.");
  if (!UUID.test(input.commitId)) return reject("invalid_commit_id", "commitId", "Commit idempotency anahtarı sunucudan üretilmiş UUID olmalı.");
  if (!TRANSITION_ID.test(input.transitionId)) return reject("invalid_transition_id", "transitionId", "Geçiş kimliği transition:<slug> biçiminde olmalı.");
  if (!Number.isSafeInteger(input.evidenceTurnNo) || input.evidenceTurnNo < 0) {
    return reject("invalid_evidence_turn", "evidenceTurnNo", "Kanıt turu sıfır veya daha büyük tam sayı olmalı.");
  }
  const validatedPackage = validateAdventurePackage(input.packageValue);
  if (!validatedPackage.ok) return { status: "rejected", reason: "package_invalid", issues: validatedPackage.issues };
  const pkg = validatedPackage.package;
  const candidate = proposalCandidate(input.proposalValue, input.transitionId);
  if (!candidate) return reject("transition_candidate_missing_or_ambiguous", "proposal.transition_candidates", "İstenen geçiş öneride tam bir kez bulunmalı.");
  const ids = operationIds(candidate);
  if (!ids) return reject("transition_operation_ids_invalid", "proposal.transition_candidates.evidence_operation_ids", "Geçiş 1–32 benzersiz ve pozitif operation_id kullanmalı.");
  if (typeof candidate.target_node_id !== "string" || !NODE_ID.test(candidate.target_node_id)) {
    return reject("transition_target_invalid", "proposal.transition_candidates.target_node_id", "Geçiş hedef düğüm kimliği geçersiz.");
  }

  // A server-read durable receipt is the idempotency authority. A retry never
  // applies another transition, even if the room cursor has since moved onward.
  if (input.priorReceiptValue !== undefined && input.priorReceiptValue !== null) {
    const prior = validateReceipt(input.priorReceiptValue, input.commitId);
    if (!prior.receipt) return { status: "rejected", reason: "prior_receipt_invalid", issues: prior.issues };
    const receipt = prior.receipt;
    const proposalCheck = validateAdventureWatchProposal(input.proposalValue, input.packageValue, receipt.from_node_id);
    if (!proposalCheck.ok) return { status: "rejected", reason: "replay_proposal_invalid", issues: proposalCheck.issues };
    const sameIntent =
      sameId(receipt.room_id, input.expectedRoomId) &&
      receipt.package_id === pkg.package_id &&
      receipt.package_version === pkg.package_version &&
      receipt.transition_id === input.transitionId &&
      receipt.to_node_id === candidate.target_node_id &&
      receipt.evidence_turn_no === input.evidenceTurnNo &&
      ids.length === receipt.evidence_operation_ids.length &&
      ids.every(id => receipt.evidence_operation_ids.includes(id));
    if (!sameIntent) return reject("idempotency_conflict", "prior_receipt", "Aynı commit kimliği farklı oda, paket, geçiş, hedef, tur veya kanıt listesi için kullanılamaz.");
    return { status: "idempotent_replay", receipt, issues: [] };
  }

  const cursorCheck = validateCursor(input.cursorValue, input.expectedRoomId, pkg);
  if (!cursorCheck.cursor) return { status: "rejected", reason: "cursor_invalid", issues: cursorCheck.issues };
  const cursor = cursorCheck.cursor;
  const transition = declaredTransition(pkg, cursor.active_node_id, input.transitionId);
  if (!transition) return reject("transition_not_declared_from_active_node", "package.active_node_id", "Geçiş mevcut aktif düğümde tanımlı değil.");
  if (transition.target_node_id !== candidate.target_node_id) {
    return reject("transition_target_mismatch", "proposal.transition_candidates.target_node_id", "Önerilen hedef, paketteki geçiş hedefiyle uyuşmuyor.");
  }
  if (!isRecord(transition.completion_policy)) {
    return reject("typed_completion_policy_missing", "package.transition.completion_policy", "Atomik geçiş için türlenmiş tamamlanma politikası zorunlu.");
  }
  const policy = transition.completion_policy as QuestlessPolicy;
  if (!Array.isArray(policy.requirements) || policy.requirements.length < 1) {
    return reject("completion_policy_empty", "package.transition.completion_policy.requirements", "Geçiş en az bir türlenmiş tamamlanma koşulu içermeli.");
  }

  const resolution = resolveAdventureEvidence(
    input.proposalValue, input.packageValue, cursor.active_node_id,
    input.expectedRoomId, input.evidenceTurnNo, input.sourceValue, input.canonicalStateValue
  );
  if (!resolution.ok) {
    return { status: "rejected", reason: "evidence_resolution_failed", issues: [
      ...resolution.issues,
      ...resolution.rejected_events.flatMap(event => event.issues)
    ] };
  }
  const assessmentMatches = resolution.transition_assessments.filter(item => item.transition_id === input.transitionId);
  if (assessmentMatches.length !== 1) {
    return reject("transition_assessment_missing_or_ambiguous", "resolution.transition_assessments", "İstenen geçiş için tek bir değerlendirme bulunmalı.");
  }
  const assessment = assessmentMatches[0];
  if (assessment.target_node_id !== transition.target_node_id) {
    return reject("transition_assessment_target_mismatch", "resolution.transition_assessments.target_node_id", "Resolver hedefi paket geçişiyle uyuşmuyor.");
  }
  if (assessment.reason !== "transition_commit_authority_missing" ||
      assessment.missing_requirements.length !== 0 ||
      assessment.satisfied_requirement_ids.length !== policy.requirements.length) {
    return reject(
      "completion_requirements_not_satisfied",
      "resolution.transition_assessments",
      "Bütün tamamlanma koşulları güvenilir kaynaklarla karşılanmadan commit planı hazırlanamaz.",
      assessment.reason
    );
  }
  const requiredIds = new Set(policy.requirements.map(requirement => String(requirement.requirement_id)));
  if (assessment.satisfied_requirement_ids.some(id => !requiredIds.has(id)) ||
      requiredIds.size !== policy.requirements.length ||
      policy.requirements.some(requirement => !assessment.satisfied_requirement_ids.includes(String(requirement.requirement_id)))) {
    return reject("completion_requirement_set_mismatch", "resolution.transition_assessments.satisfied_requirement_ids", "Karşılanan koşul kimlikleri paket politikasının tamamıyla birebir eşleşmeli.");
  }
  if (ids.length !== assessment.resolved_operation_ids.length ||
      ids.some(id => !assessment.resolved_operation_ids.includes(id))) {
    return reject("transition_evidence_set_mismatch", "resolution.transition_assessments.resolved_operation_ids", "Geçişteki bütün operation_id değerleri Resolver tarafından çözülmüş olmalı.");
  }

  const canonical = validateCanonicalAdventureState(input.canonicalStateValue, input.expectedRoomId);
  if (!canonical.ok) return { status: "rejected", reason: "canonical_state_invalid", issues: canonical.issues };
  const expectedPostCommitTurn = input.evidenceTurnNo + 1;
  if (!Number.isSafeInteger(expectedPostCommitTurn) || canonical.state.turn_no !== expectedPostCommitTurn) {
    return reject("canonical_turn_mismatch", "canonicalState.turn_no", "Kanonik snapshot V4 kayıt sonrası tam bir sonraki oda turu olmalı.");
  }
  const v4Sources = resolution.resolved_events
    .filter(event => assessment.resolved_operation_ids.includes(event.operation_id))
    .flatMap(event => event.sources)
    .filter(source => source.source_kind === "gm_update_v4_receipt" &&
      source.proof_level === "durable_turn_commit" &&
      source.turn_no === input.evidenceTurnNo &&
      source.details?.memory_revision === canonical.state.memory_revision);
  const v4ReceiptIds = [...new Set(v4Sources.map(source => source.source_id))];
  if (v4ReceiptIds.length !== 1) {
    return reject("v4_commit_not_bound", "resolution.resolved_events.sources", "Aynı tur ve hafıza revizyonuna bağlı tek bir V4 durable commit makbuzu zorunlu.");
  }
  if (assessment.resolved_operation_ids.length !== ids.length) {
    return reject("transition_evidence_incomplete", "resolution.transition_assessments.resolved_operation_ids", "Geçiş kanıtlarının tamamı çözümlenmiş olmalı.");
  }
  const nextRevision = cursor.revision + 1;
  if (!Number.isSafeInteger(nextRevision)) return reject("cursor_revision_overflow", "cursor.revision", "Macera imleci revizyonu güvenli biçimde artırılamıyor.");

  return {
    status: "prepared",
    plan: {
      protocol: ADVENTURE_COMMIT_PROTOCOL,
      schema_version: 1,
      commit_id: input.commitId,
      room_id: input.expectedRoomId,
      package_id: String(pkg.package_id),
      package_version: String(pkg.package_version),
      transition_id: input.transitionId,
      from_node_id: cursor.active_node_id,
      to_node_id: transition.target_node_id as string,
      evidence_turn_no: input.evidenceTurnNo,
      evidence_operation_ids: [...ids].sort((a,b) => a-b),
      satisfied_requirement_ids: [...assessment.satisfied_requirement_ids].sort(),
      matched_canonical_refs: [...assessment.matched_canonical_refs].sort(),
      v4_receipt_id: v4ReceiptIds[0],
      expected_room_turn_no: canonical.state.turn_no,
      expected_memory_revision: canonical.state.memory_revision,
      expected_cursor_revision: cursor.revision,
      next_cursor_revision: nextRevision,
      expected_active_node_id: cursor.active_node_id,
      next_active_node_id: transition.target_node_id as string
    },
    issues: []
  };
}
