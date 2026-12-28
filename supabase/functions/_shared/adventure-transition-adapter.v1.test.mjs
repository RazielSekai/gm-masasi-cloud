import test from "node:test";
import assert from "node:assert/strict";
import {
  deriveAdventureCommitIdV1,
  runAdventureTransitionAdapterV1,
} from "./adventure-transition-adapter.v1.ts";

const ROOM = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const OPERATION = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
const PLAYER = "cccccccc-cccc-4ccc-8ccc-cccccccccccc";
const CHECK = "dddddddd-dddd-4ddd-8ddd-dddddddddddd";
const V4 = "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee";
const COMMIT = "ffffffff-ffff-4fff-8fff-ffffffffffff";

function packageValue() {
  return {
    protocol: "GM_ADVENTURE_PACKAGE_V1",
    schema_version: 1,
    package_id: "kulkapaninin-kuzey-yolu",
    package_version: "1.0.0",
    title: "Kuzey Yolu",
    start_node_id: "node:han",
    chapters: [{
      chapter_id: "chapter:ilk",
      title: "İlk",
      description: "Başlangıç",
      nodes: [
        {
          node_id: "node:han",
          title: "Han",
          description: "Başlangıç",
          entry_conditions: [],
          objectives: [],
          npc_refs: [],
          clue_refs: [],
          secret_refs: [],
          completion_conditions: [],
          transitions: [{
            transition_id: "transition:kuzey",
            target_node_id: "node:kuzey",
            description: "Kuzeye ilerle",
            completion_policy: {
              policy_version: 1,
              requirements: [{
                requirement_id: "requirement:dex-check",
                event_type: "roll_resolved",
                source_kind: "s02_check_receipt",
                ability: "dex",
                check_outcome: "success",
              }],
            },
          }],
        },
        {
          node_id: "node:kuzey",
          title: "Kuzey",
          description: "Yol",
          entry_conditions: [],
          objectives: [],
          npc_refs: [],
          clue_refs: [],
          secret_refs: [],
          completion_conditions: [],
          transitions: [],
        },
      ],
    }],
  };
}
function proposal() {
  return {
    protocol: "GM_ADVENTURE_WATCH_PROPOSAL_V1",
    schema_version: 1,
    package_id: "kulkapaninin-kuzey-yolu",
    package_version: "1.0.0",
    observed_events: [
      {
        operation_id: 1,
        event_type: "roll_resolved",
        claim: "Gizlilik kontrolü başarılı.",
        evidence_refs: [{ source_kind: "s02_check_receipt", receipt_id: CHECK }],
      },
      {
        operation_id: 2,
        event_type: "narrative_committed",
        claim: "GM turu kaydedildi.",
        evidence_refs: [{ source_kind: "gm_update_v4_receipt", request_id: V4 }],
      },
    ],
    transition_candidates: [{
      transition_id: "transition:kuzey",
      target_node_id: "node:kuzey",
      reason: "Kontrol başarıyla tamamlandı.",
      evidence_operation_ids: [1, 2],
    }],
    canon_warnings: [],
    secret_leak_warnings: [],
  };
}
function cursor(revision = 4, active = "node:han") {
  return {
    protocol: "GM_ADVENTURE_CURSOR_V1",
    schema_version: 1,
    room_id: ROOM,
    package_id: "kulkapaninin-kuzey-yolu",
    package_version: "1.0.0",
    active_node_id: active,
    revision,
  };
}
function context() {
  return {
    status: "found",
    room_id: ROOM,
    evidence_turn_no: 8,
    canonical_snapshot: {
      room_id: ROOM,
      room_code: "TEST01",
      turn_no: 9,
      memory_revision: 3,
      world_state: "Kuzey yolu",
      gm_memory: { revision: 3, quests: [], clues: [], decisions: [], open_threads: [] },
    },
    sources: {
      room_id: ROOM,
      player_messages: [],
      check_receipts: [{
        room_id: ROOM,
        receipt_id: CHECK,
        player_id: PLAYER,
        turn_no: 8,
        request_kind: "check",
        gm_message_id: "90",
        result: { ability: "dex", skill: "stealth", dc: 12, natural: 15, total: 19, success: true },
      }],
      memory_shadow_runs: [],
      gm_update_receipts: [{
        room_id: ROOM,
        request_id: V4,
        found: true,
        replayable: true,
        mechanical_status: "replayed",
        narrative_status: "applied",
        turn: 8,
        memory_revision: 3,
      }],
    },
  };
}
function receipt() {
  return {
    protocol: "GM_ADVENTURE_TRANSITION_RECEIPT_V1",
    schema_version: 1,
    commit_id: COMMIT,
    room_id: ROOM,
    package_id: "kulkapaninin-kuzey-yolu",
    package_version: "1.0.0",
    transition_id: "transition:kuzey",
    from_node_id: "node:han",
    to_node_id: "node:kuzey",
    evidence_turn_no: 8,
    expected_revision: 4,
    committed_revision: 5,
    evidence_operation_ids: [1, 2],
    v4_receipt_id: V4,
    memory_revision: 3,
    status: "applied",
  };
}
function createDeps(overrides = {}) {
  const calls = [];
  const pkg = packageValue();
  const ctx = context();
  const deps = {
    async getCursor(roomId) {
      calls.push(["getCursor", roomId]);
      return { status: "found", cursor: cursor() };
    },
    async initializeCursor(...args) {
      calls.push(["initializeCursor", ...args]);
      return { status: "created_or_existing" };
    },
    async getContext(roomId) {
      calls.push(["getContext", roomId]);
      return structuredClone(ctx);
    },
    async getReceipt(roomId, commitId) {
      calls.push(["getReceipt", roomId, commitId]);
      return { status: "not_found" };
    },
    async commit(roomId, plan) {
      calls.push(["commit", roomId, plan]);
      return { status: "committed", cursor: { active_node_id: plan.next_active_node_id } };
    },
    async loadPackage(packageId, packageVersion) {
      calls.push(["loadPackage", packageId, packageVersion]);
      return structuredClone(pkg);
    },
    async deriveCommitId(roomId, operationId) {
      calls.push(["deriveCommitId", roomId, operationId]);
      return COMMIT;
    },
    ...overrides,
  };
  return { deps, calls, pkg, ctx };
}
function input(overrides = {}) {
  return {
    authenticatedRoomId: ROOM,
    authenticatedOperationId: OPERATION,
    transitionId: "transition:kuzey",
    proposalValue: proposal(),
    ...overrides,
  };
}

test("commit UUID aynı doğrulanmış oda/işlem/geçiş/tur bileşimi için kararlıdır", async () => {
  const first = await deriveAdventureCommitIdV1(ROOM, OPERATION);
  const second = await deriveAdventureCommitIdV1(ROOM, OPERATION);
  assert.match(first, /^[0-9a-f-]{36}$/i);
  assert.equal(first, second);
});
test("oda kimliği ve kanıt turu yalnızca sunucu okumalarından gelir; model alan ekleyemez", async () => {
  const { deps, calls } = createDeps();
  const result = await runAdventureTransitionAdapterV1(input(), deps);
  assert.equal(result.status, "committed");
  const plan = calls.find(x => x[0] === "commit")[2];
  assert.equal(plan.room_id, ROOM);
  assert.equal(plan.evidence_turn_no, 8);
  assert.equal(plan.expected_room_turn_no, 9);
  assert.equal(calls.find(x => x[0] === "loadPackage")[1], "kulkapaninin-kuzey-yolu");
  assert.equal(calls.find(x => x[0] === "commit")[1], ROOM);

  const { deps: hostileDeps, calls: hostileCalls } = createDeps();
  const hostileProposal = proposal();
  hostileProposal.room_id = "ffffffff-ffff-4fff-8fff-ffffffffffff";
  hostileProposal.evidence_turn_no = 999;
  const rejected = await runAdventureTransitionAdapterV1(
    input({ proposalValue: hostileProposal }),
    hostileDeps,
  );
  assert.equal(rejected.status, "rejected");
  assert.ok(!hostileCalls.some(x => x[0] === "commit"));
});
test("imleç yoksa yalnızca sunucu tarafından verilen başlangıç paketiyle başlatılır", async () => {
  const { deps, calls } = createDeps();
  let reads = 0;
  deps.getCursor = async roomId => {
    calls.push(["getCursor", roomId]);
    reads++;
    return reads === 1 ? { status: "not_found" } : { status: "found", cursor: cursor(0) };
  };
  const result = await runAdventureTransitionAdapterV1(
    input({ initialPackageValue: packageValue() }),
    deps,
  );
  assert.equal(result.status, "committed");
  assert.ok(calls.some(x => x[0] === "initializeCursor" &&
    x[1] === ROOM && x[2] === "kulkapaninin-kuzey-yolu" &&
    x[3] === "1.0.0" && x[4] === "node:han"));
});
test("mevcut imleç başka pakete bağlıysa model paketiyle yeniden bağlanmaz", async () => {
  const { deps, calls } = createDeps({
    async getCursor() {
      return { status: "found", cursor: { ...cursor(), package_id: "server-assigned-package" } };
    },
  });
  const result = await runAdventureTransitionAdapterV1(
    input({ initialPackageValue: packageValue() }),
    deps,
  );
  assert.equal(result.status, "rejected");
  assert.equal(result.code, "trusted_package_identity_mismatch");
  assert.ok(!calls.some(x => x[0] === "initializeCursor"));
});
test("önceki kalıcı makbuz varsa yeniden yazmadan idempotent replay döner", async () => {
  const { deps, calls } = createDeps({
    async getReceipt() {
      return { status: "found", receipt: receipt() };
    },
  });
  deps.getContext = async () => { throw new Error("latest snapshot is deliberately unavailable on replay"); };
  const result = await runAdventureTransitionAdapterV1(input(), deps);
  assert.equal(result.status, "idempotent_replay");
  assert.equal(result.commit_id, COMMIT);
  assert.ok(!calls.some(x => x[0] === "getContext" || x[0] === "commit"));
});
test("aynı imzalı işlem farklı geçiş önerisiyle tekrarlandığında aynı makbuz anahtarında conflict döner", async () => {
  const { deps, calls } = createDeps({
    async getReceipt() {
      return { status: "found", receipt: receipt() };
    },
  });
  deps.getContext = async () => {
    throw new Error("replay must not depend on current context");
  };
  const changedProposal = proposal();
  changedProposal.transition_candidates[0].evidence_operation_ids = [1];
  const result = await runAdventureTransitionAdapterV1(
    input({ proposalValue: changedProposal }),
    deps,
  );
  assert.equal(result.status, "conflict");
  assert.equal(result.code, "ADVENTURE_COMMIT_IDEMPOTENCY_KEY_REUSE");
  assert.ok(!calls.some(x => x[0] === "getContext" || x[0] === "commit"));
});

test("başka oda context kaynağı fail-closed engellenir", async () => {
  const { deps, calls } = createDeps();
  deps.getContext = async () => ({
    ...context(),
    sources: { ...context().sources, room_id: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb" },
  });
  const result = await runAdventureTransitionAdapterV1(input(), deps);
  assert.equal(result.status, "blocked");
  assert.equal(result.code, "transition_context_invalid");
  assert.ok(!calls.some(x => x[0] === "commit"));
});
test("cursor okunamazsa context veya commit çağrılmaz", async () => {
  const { deps, calls } = createDeps({
    async getCursor() { throw new Error("database unavailable"); },
  });
  const result = await runAdventureTransitionAdapterV1(input(), deps);
  assert.equal(result.status, "blocked");
  assert.equal(result.code, "cursor_read_unavailable");
  assert.ok(!calls.some(x => x[0] === "getContext" || x[0] === "commit"));
});
test("hazırlık kanıt şartlarını karşılamıyorsa yazma RPC'si çağrılmaz", async () => {
  const { deps, calls } = createDeps();
  deps.getContext = async () => {
    const value = context();
    value.sources.check_receipts[0].result.success = false;
    return value;
  };
  const result = await runAdventureTransitionAdapterV1(input(), deps);
  assert.equal(result.status, "rejected");
  assert.equal(result.code, "transition_prepare_rejected");
  assert.ok(!calls.some(x => x[0] === "commit"));
});
