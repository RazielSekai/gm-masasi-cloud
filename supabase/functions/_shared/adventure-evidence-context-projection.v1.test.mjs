import test from "node:test";
import assert from "node:assert/strict";
import { projectAdventureTransitionEvidenceContextV1 } from "./adventure-evidence-context-projection.v1.ts";

const roomId = "87654321-4321-4321-8321-cba987654321";
const runId = "81000000-0000-4000-8000-000000000001";
const requestId = "82000000-0000-4000-8000-000000000001";

function fixture() {
  return {
    status: "found",
    room_id: roomId,
    evidence_turn_no: 7,
    canonical_snapshot: { gm_memory: { private_secret: "CANONICAL_PRIVATE_SECRET" } },
    sources: {
      room_id: roomId,
      player_messages: [{
        id: 123, room_id: roomId, turn_no: 7, player_id: "83000000-0000-4000-8000-000000000001",
        player_role: "player", kind: "action", content: "RAW_PLAYER_MESSAGE_MUST_NOT_BE_INCLUDED"
      }],
      check_receipts: [{
        receipt_id: requestId, room_id: roomId, player_id: "83000000-0000-4000-8000-000000000001",
        turn_no: 7, request_kind: "check",
        result: { ability: "wis", skill: "insight", dc: 12, total: 15, success: true, natural: 14 }
      }],
      memory_shadow_runs: [{
        run_id: runId, room_id: roomId, turn_no: 7, status: "applied",
        events: [
          {
            operation_id: 1, event_kind: "npc_record", collection: "npcs",
            subject_key: "aldrin", change_type: "added", claim: "Aldrin kuzey kervanını gördü.",
            basis: "direct_message", proof_status: "source_confirmed",
            evidence_message_ids: ["123"], inventory_event_seqs: [],
            evidence_snapshot: { messages: [{ body: "RAW_SNAPSHOT_MUST_NOT_BE_INCLUDED" }] }
          },
          {
            operation_id: 2, event_kind: "quest", subject_key: "quest:road",
            change_type: "updated", claim: "GM kaynaklı ama kanıtlanmamış.",
            basis: "gm_narrative", proof_status: "gm_authored",
            evidence_message_ids: [], inventory_event_seqs: []
          }
        ]
      }],
      gm_update_receipts: [{
        request_id: "84000000-0000-4000-8000-000000000001", room_id: roomId,
        found: true, replayable: true, mechanical_status: "replayed",
        narrative_status: "applied", turn: 7, memory_revision: 11
      }],
      inventory_op_receipts: [{
        request_id: "84000000-0000-4000-8000-000000000001",
        op_id: "inventory-001", action: "add", item_id: "phb:healing-potion", quantity: 2
      }],
      currency_ledger: [{
        request_id: "84000000-0000-4000-8000-000000000001",
        op_id: "currency-001", action: "credit", reason_code: "quest_reward",
        coins: { cp: 0, sp: 0, ep: 0, gp: 100, pp: 0 }
      }]
    }
  };
}

test("projects only scoped same-turn evidence identifiers and omits canonical/private snapshots", () => {
  const projected = projectAdventureTransitionEvidenceContextV1(fixture(), roomId);
  assert.equal(projected.evidence_turn_no, 7);
  assert.equal(projected.player_messages[0].message_id, "123");
  assert.equal(projected.check_receipts[0].ability, "wis");
  assert.equal(projected.memory_shadow_runs[0].events.length, 1);
  assert.equal(projected.memory_shadow_runs[0].events[0].subject_ref, "npc:aldrin");
  assert.deepEqual(projected.memory_shadow_runs[0].events[0].evidence_ref, {
    source_kind: "memory_shadow_event", run_id: runId, operation_id: 1
  });
  assert.equal(projected.gm_update_receipts[0].request_id, "84000000-0000-4000-8000-000000000001");
  assert.deepEqual(projected.inventory_op_receipts[0], {
    request_id: "84000000-0000-4000-8000-000000000001",
    op_id: "inventory-001", action: "add", item_id: "phb:healing-potion", quantity: 2,
    evidence_ref: {
      source_kind: "v4_inventory_op_receipt",
      request_id: "84000000-0000-4000-8000-000000000001",
      op_id: "inventory-001",
    }
  });
  assert.equal(projected.currency_ledger[0].reason_code, "quest_reward");
  assert.equal(projected.currency_ledger[0].coins.gp, 100);
  const serialized = JSON.stringify(projected);
  assert.doesNotMatch(serialized, /CANONICAL_PRIVATE_SECRET|RAW_PLAYER_MESSAGE|RAW_SNAPSHOT/);
  assert.doesNotMatch(serialized, /canonical_snapshot|evidence_snapshot|player_id/);
  assert.equal(projected.canonical_state_included, false);
});

test("fails closed when room or evidence turn does not match authenticated scope", () => {
  assert.throws(
    () => projectAdventureTransitionEvidenceContextV1(fixture(), "99999999-4321-4321-8321-cba987654321"),
    /ROOM_MISMATCH/
  );
  const wrongTurn = fixture();
  wrongTurn.sources.player_messages[0].turn_no = 6;
  assert.throws(() => projectAdventureTransitionEvidenceContextV1(wrongTurn, roomId), /PLAYER_MESSAGE_SCOPE_INVALID/);
});

test("rejects oversized or malformed source projections", () => {
  const oversized = fixture();
  oversized.sources.player_messages = Array.from({ length: 201 }, (_, i) => ({
    id: i + 1, room_id: roomId, turn_no: 7, player_role: "player", kind: "action"
  }));
  assert.throws(() => projectAdventureTransitionEvidenceContextV1(oversized, roomId), /PLAYER_MESSAGES_INVALID/);
  const malformed = fixture();
  malformed.sources.check_receipts[0].result.success = "yes";
  assert.throws(() => projectAdventureTransitionEvidenceContextV1(malformed, roomId), /CHECK_RESULT_INVALID/);
});

test("rejects inventory and currency receipts that are not tied to the same accepted V4 request", () => {
  const wrongInventoryRequest = fixture();
  wrongInventoryRequest.sources.inventory_op_receipts[0].request_id = "85000000-0000-4000-8000-000000000001";
  assert.throws(
    () => projectAdventureTransitionEvidenceContextV1(wrongInventoryRequest, roomId),
    /INVENTORY_RECEIPT_SCOPE_INVALID/
  );
  const wrongCurrencyRequest = fixture();
  wrongCurrencyRequest.sources.currency_ledger[0].request_id = "85000000-0000-4000-8000-000000000001";
  assert.throws(
    () => projectAdventureTransitionEvidenceContextV1(wrongCurrencyRequest, roomId),
    /CURRENCY_LEDGER_SCOPE_INVALID/
  );
});

