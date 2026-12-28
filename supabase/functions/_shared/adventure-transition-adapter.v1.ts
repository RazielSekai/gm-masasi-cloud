/**
 * Trusted server-side orchestration adapter for Adventure Transition Commit V1.
 *
 * This module is not an HTTP endpoint and performs no authentication itself.
 * Call it only after the GM Orchestrator has independently authenticated the
 * room and verified the signed runtime operation. Room IDs, operation IDs and
 * the optional initial package are internal server values; never copy them
 * directly from an unverified model/browser body.
 */
import { validateAdventurePackage } from "./adventure-package.v1.ts";
import { prepareAdventureTransitionCommitV1 } from "./adventure-transition-commit.v1.ts";

type Dict = Record<string, unknown>;
type AdapterIssue = { code: string; path: string; message: string };

export type AdventureTransitionAdapterResult =
  | { status: "committed"; commit_id: string; result: unknown; issues: [] }
  | { status: "idempotent_replay"; commit_id: string; result: unknown; issues: [] }
  | { status: "blocked" | "rejected" | "conflict"; code: string; details?: unknown; issues: AdapterIssue[] };

export type AdventureTransitionAdapterDependencies = {
  getCursor: (roomId: string) => Promise<unknown>;
  initializeCursor: (roomId: string, packageId: string, packageVersion: string, startNodeId: string) => Promise<unknown>;
  getContext: (roomId: string) => Promise<unknown>;
  getReceipt: (roomId: string, commitId: string) => Promise<unknown>;
  commit: (roomId: string, plan: Dict) => Promise<unknown>;
  loadPackage: (packageId: string, packageVersion: string) => Promise<unknown>;
  registerPackage?: (packageValue: unknown) => Promise<unknown>;
  deriveCommitId?: (roomId: string, operationId: string) => Promise<string>;
};

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const TRANSITION_ID = /^transition:[a-z0-9]+(?:-[a-z0-9]+)*$/;
const UUID_V5_NAMESPACE = "6ba7b810-9dad-11d1-80b4-00c04fd430c8";

function isRecord(value: unknown): value is Dict {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}
function blocked(code: string, details?: unknown, issues: AdapterIssue[] = []): AdventureTransitionAdapterResult {
  return { status: "blocked", code, ...(details === undefined ? {} : { details }), issues };
}
function rejected(code: string, details?: unknown, issues: AdapterIssue[] = []): AdventureTransitionAdapterResult {
  return { status: "rejected", code, ...(details === undefined ? {} : { details }), issues };
}
function uuidBytes(value: string): Uint8Array {
  const hex = value.replaceAll("-", "");
  const bytes = new Uint8Array(16);
  for (let i = 0; i < 16; i++) bytes[i] = Number.parseInt(hex.slice(i * 2, i * 2 + 2), 16);
  return bytes;
}
function formatUuid(bytes: Uint8Array): string {
  const hex = [...bytes].map(value => value.toString(16).padStart(2, "0")).join("");
  return hex.slice(0,8) + "-" + hex.slice(8,12) + "-" + hex.slice(12,16) + "-" +
    hex.slice(16,20) + "-" + hex.slice(20);
}

/**
 * Stable, server-derived UUIDv5 idempotency key. operationId must already be
 * authenticated by the runtime attestation; model proposal fields are excluded.
 */
export async function deriveAdventureCommitIdV1(
  roomId: string,
  operationId: string,
 ): Promise<string> {
  if (!UUID.test(roomId) || !UUID.test(operationId)) {
    throw new Error("ADVENTURE_COMMIT_IDENTITY_INVALID");
  }
  const namespace = uuidBytes(UUID_V5_NAMESPACE);
  const name = new TextEncoder().encode(
    "GM_ADVENTURE_TRANSITION_COMMIT_V1|" + roomId.toLowerCase() + "|" +
    operationId.toLowerCase(),
  );
  const input = new Uint8Array(namespace.length + name.length);
  input.set(namespace, 0);
  input.set(name, namespace.length);
  const digest = new Uint8Array(await crypto.subtle.digest("SHA-1", input));
  const result = digest.slice(0, 16);
  result[6] = (result[6] & 0x0f) | 0x50;
  result[8] = (result[8] & 0x3f) | 0x80;
  return formatUuid(result);
}

function unwrapCursor(value: unknown): { status: string; cursor: unknown } | null {
  if (!isRecord(value) || typeof value.status !== "string") return null;
  return { status: value.status, cursor: value.cursor };
}
function unwrapContext(value: unknown): {
  room_id: string;
  evidence_turn_no: number;
  canonical_snapshot: unknown;
  sources: unknown;
} | null {
  if (!isRecord(value) || value.status !== "found" ||
      typeof value.room_id !== "string" ||
      !Number.isSafeInteger(value.evidence_turn_no) ||
      !("canonical_snapshot" in value) || !("sources" in value)) return null;
  return {
    room_id: value.room_id,
    evidence_turn_no: value.evidence_turn_no as number,
    canonical_snapshot: value.canonical_snapshot,
    sources: value.sources,
  };
}
function unwrapReceipt(value: unknown): { status: string; receipt?: unknown } | null {
  if (!isRecord(value) || typeof value.status !== "string") return null;
  return { status: value.status, ...(value.receipt === undefined ? {} : { receipt: value.receipt }) };
}

/**
 * Execute one transition using only server-loaded state and a model proposal
 * that is revalidated by the pure planner. The latest committed evidence turn
 * comes from the server RPC, not from the proposal.
 */
export async function runAdventureTransitionAdapterV1(
  input: {
    authenticatedRoomId: string;
    authenticatedOperationId: string;
    transitionId: string;
    proposalValue: unknown;
    initialPackageValue?: unknown;
  },
  deps: AdventureTransitionAdapterDependencies,
): Promise<AdventureTransitionAdapterResult> {
  const roomId = input.authenticatedRoomId;
  const operationId = input.authenticatedOperationId;
  if (!UUID.test(roomId)) return rejected("authenticated_room_id_invalid");
  if (!UUID.test(operationId)) return rejected("authenticated_operation_id_invalid");
  if (!TRANSITION_ID.test(input.transitionId)) return rejected("transition_id_invalid");

  let cursorReply: unknown;
  try {
    cursorReply = await deps.getCursor(roomId);
  } catch (error) {
    return blocked("cursor_read_unavailable", error instanceof Error ? error.message : undefined);
  }
  let cursorEnvelope = unwrapCursor(cursorReply);
  if (!cursorEnvelope) return blocked("cursor_read_response_invalid", cursorReply);

  if (cursorEnvelope.status === "not_found") {
    if (input.initialPackageValue === undefined) return blocked("adventure_not_initialized");
    const initial = validateAdventurePackage(input.initialPackageValue);
    if (!initial.ok) return rejected("initial_package_invalid", undefined, initial.issues);
    if (deps.registerPackage) {
      try {
        const registered = await deps.registerPackage(initial.package);
        if (!isRecord(registered) || !["registered_or_existing", "registered", "already_registered"].includes(String(registered.status))) {
          return blocked("trusted_package_registration_rejected", registered);
        }
      } catch (error) {
        return blocked("trusted_package_registration_unavailable", error instanceof Error ? error.message : undefined);
      }
    }
    try {
      const initialized = await deps.initializeCursor(
        roomId,
        String(initial.package.package_id),
        String(initial.package.package_version),
        String(initial.package.start_node_id),
      );
      if (!isRecord(initialized) || !["created_or_existing", "existing"].includes(String(initialized.status))) {
        return blocked("cursor_initialization_rejected", initialized);
      }
    } catch (error) {
      return blocked("cursor_initialization_unavailable", error instanceof Error ? error.message : undefined);
    }
    try {
      cursorReply = await deps.getCursor(roomId);
    } catch (error) {
      return blocked("cursor_read_after_initialize_unavailable", error instanceof Error ? error.message : undefined);
    }
    cursorEnvelope = unwrapCursor(cursorReply);
    if (!cursorEnvelope || cursorEnvelope.status !== "found") return blocked("cursor_missing_after_initialize", cursorReply);
  } else if (cursorEnvelope.status !== "found") {
    return blocked("cursor_unavailable_or_conflicted", cursorReply);
  }

  if (!isRecord(cursorEnvelope.cursor) ||
      typeof cursorEnvelope.cursor.package_id !== "string" ||
      typeof cursorEnvelope.cursor.package_version !== "string") {
    return blocked("cursor_shape_invalid", cursorEnvelope.cursor);
  }

  let packageValue: unknown;
  try {
    // The package identity comes from the persisted cursor, never from model input.
    packageValue = await deps.loadPackage(
      cursorEnvelope.cursor.package_id,
      cursorEnvelope.cursor.package_version,
    );
  } catch (error) {
    return blocked("trusted_package_load_unavailable", error instanceof Error ? error.message : undefined);
  }
  const checkedPackage = validateAdventurePackage(packageValue);
  if (!checkedPackage.ok) return rejected("trusted_package_invalid", undefined, checkedPackage.issues);
  if (checkedPackage.package.package_id !== cursorEnvelope.cursor.package_id ||
      checkedPackage.package.package_version !== cursorEnvelope.cursor.package_version) {
    return rejected("trusted_package_identity_mismatch");
  }

  let commitId: string;
  try {
    // Stable across retries and later room turns: a verified runtime operation
    // can create at most one transition intent for this room/transition pair.
    commitId = deps.deriveCommitId
      ? await deps.deriveCommitId(roomId, operationId)
      : await deriveAdventureCommitIdV1(roomId, operationId);
  } catch (error) {
    return rejected("commit_id_derivation_failed", error instanceof Error ? error.message : undefined);
  }
  if (!UUID.test(commitId)) return rejected("derived_commit_id_invalid");

  let receiptReply: unknown;
  try {
    receiptReply = await deps.getReceipt(roomId, commitId);
  } catch (error) {
    return blocked("transition_receipt_read_unavailable", error instanceof Error ? error.message : undefined);
  }
  const receipt = unwrapReceipt(receiptReply);
  if (!receipt || !["found", "not_found"].includes(receipt.status)) {
    return blocked("transition_receipt_read_invalid", receiptReply);
  }

  // A replay is resolved from the immutable receipt without reading the latest
  // room snapshot. The room may have moved forward since the original commit.
  if (receipt.status === "found") {
    const prior = receipt.receipt;
    const priorTurn = isRecord(prior) && Number.isSafeInteger(prior.evidence_turn_no)
      ? prior.evidence_turn_no as number
      : 0;
    const replay = prepareAdventureTransitionCommitV1({
      expectedRoomId: roomId,
      cursorValue: cursorEnvelope.cursor,
      packageValue,
      proposalValue: input.proposalValue,
      transitionId: input.transitionId,
      evidenceTurnNo: priorTurn,
      sourceValue: { room_id: roomId },
      canonicalStateValue: { room_id: roomId },
      commitId,
      priorReceiptValue: prior,
    });
    if (replay.status === "idempotent_replay") {
      return { status: "idempotent_replay", commit_id: commitId, result: replay.receipt, issues: [] };
    }
    if (replay.status === "rejected" &&
        ["idempotency_conflict", "replay_proposal_invalid"].includes(replay.reason)) {
      return {
        status: "conflict",
        code: "ADVENTURE_COMMIT_IDEMPOTENCY_KEY_REUSE",
        details: replay,
        issues: replay.issues,
      };
    }
    if (replay.status === "rejected") {
      return rejected("transition_replay_rejected", replay.reason, replay.issues);
    }
    return blocked("transition_replay_unexpected_state", replay);
  }

  let contextReply: unknown;
  try {
    contextReply = await deps.getContext(roomId);
  } catch (error) {
    return blocked("transition_context_unavailable", error instanceof Error ? error.message : undefined);
  }
  const context = unwrapContext(contextReply);
  if (!context || context.room_id.toLowerCase() !== roomId.toLowerCase() ||
      !isRecord(context.sources) || context.sources.room_id !== roomId) {
    return blocked("transition_context_invalid", contextReply);
  }

  const prepared = prepareAdventureTransitionCommitV1({
    expectedRoomId: roomId,
    cursorValue: cursorEnvelope.cursor,
    packageValue,
    proposalValue: input.proposalValue,
    transitionId: input.transitionId,
    evidenceTurnNo: context.evidence_turn_no,
    sourceValue: context.sources,
    canonicalStateValue: context.canonical_snapshot,
    commitId,
    priorReceiptValue: null,
  });

  if (prepared.status === "rejected") {
    return rejected("transition_prepare_rejected", prepared.reason, prepared.issues);
  }
  if (prepared.status === "idempotent_replay") {
    return { status: "idempotent_replay", commit_id: commitId, result: prepared.receipt, issues: [] };
  }
  if (prepared.status !== "prepared") {
    return blocked("transition_prepare_not_ready", prepared);
  }

  let commitReply: unknown;
  try {
    commitReply = await deps.commit(roomId, prepared.plan as unknown as Dict);
  } catch (error) {
    // A timeout is ambiguous; a retry with the same authenticated operation ID
    // derives the same commit UUID and resolves through the durable receipt.
    return blocked("transition_commit_outcome_unknown", error instanceof Error ? error.message : undefined);
  }
  if (!isRecord(commitReply) || typeof commitReply.status !== "string") {
    return blocked("transition_commit_response_invalid", commitReply);
  }
  if (commitReply.status === "committed") {
    return { status: "committed", commit_id: commitId, result: commitReply, issues: [] };
  }
  if (commitReply.status === "idempotent_replay") {
    return { status: "idempotent_replay", commit_id: commitId, result: commitReply, issues: [] };
  }
  if (commitReply.status === "conflict" || commitReply.status === "idempotency_conflict") {
    return { status: "conflict", code: String(commitReply.error_code ?? commitReply.status), details: commitReply, issues: [] };
  }
  return { status: "rejected", code: String(commitReply.error_code ?? commitReply.status), details: commitReply, issues: [] };
}
