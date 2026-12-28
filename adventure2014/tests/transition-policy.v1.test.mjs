import test from "node:test";
import assert from "node:assert/strict";
import {
  assessTransitionPolicyReadiness,
  assertTransitionExecutable,
  validateAdventureTransitionPolicies,
  validateTransitionPolicyShape,
} from "../engine/transition-policy.v1.mjs";

const policy = (overrides = {}) => ({
  schema_version: 1,
  policy_id: "policy:test:v1",
  transition_id: "transition:test",
  from_node_id: "node:from",
  target_node_id: "node:to",
  policy_kind: "node_completion",
  evaluation_mode: "all",
  requirements: [{
    requirement_id: "requirement:test:1",
    evidence_type: "currency_ledger_receipt",
    selector: { action: "credit", reason_code: "quest_reward" },
    selector_status: "resolved",
    source_capability: "currency_ledger_receipt",
    mandatory: true,
  }],
  evaluation_status: "ready",
  blockers: [],
  ...overrides,
});

const matrix = (overrides = {}) => ({
  schema_version: 1,
  policy_engine: { status: "implemented" },
  capabilities: [{
    evidence_type: "currency_ledger_receipt",
    source_state: "stored",
    transition_evaluator: "implemented",
  }],
  ...overrides,
});

test("v1 policy shape accepts a complete typed policy", () => {
  assert.deepEqual(validateTransitionPolicyShape(policy()), { ok: true });
});

test("stored evidence without a transition evaluator remains blocked", () => {
  const cap = matrix();
  cap.capabilities[0].transition_evaluator = "missing";
  const result = assessTransitionPolicyReadiness(policy({ evaluation_status: "blocked", blockers: [
    "EVIDENCE_EVALUATOR_NOT_IMPLEMENTED:currency_ledger_receipt",
  ] }), cap);
  assert.equal(result.status, "blocked");
  assert.ok(result.blockers.includes("EVIDENCE_EVALUATOR_NOT_IMPLEMENTED:currency_ledger_receipt"));
});

test("an unimplemented transition engine blocks even otherwise complete evidence", () => {
  const cap = matrix();
  cap.policy_engine.status = "not_implemented";
  const p = policy({ evaluation_status: "blocked", blockers: ["TRANSITION_EVALUATOR_NOT_IMPLEMENTED"] });
  const result = assessTransitionPolicyReadiness(p, cap);
  assert.equal(result.status, "blocked");
  assert.deepEqual(result.blockers, ["TRANSITION_EVALUATOR_NOT_IMPLEMENTED"]);
});

test("missing evidence capability fails closed", () => {
  const p = policy({
    requirements: [{
      requirement_id: "requirement:test:1",
      evidence_type: "npc_item_delivery_receipt",
      selector: { recipient_ref: "npc:keeper" },
      selector_status: "resolved",
      source_capability: "npc_item_delivery_receipt",
      mandatory: true,
    }],
    evaluation_status: "blocked",
    blockers: [
      "EVIDENCE_EVALUATOR_NOT_IMPLEMENTED:npc_item_delivery_receipt",
      "EVIDENCE_SOURCE_MISSING:npc_item_delivery_receipt",
    ],
  });
  const result = assessTransitionPolicyReadiness(p, matrix());
  assert.equal(result.status, "blocked");
  assert.ok(result.blockers.includes("EVIDENCE_CAPABILITY_UNKNOWN:npc_item_delivery_receipt"));
});

test("duplicate requirement ids are rejected", () => {
  const p = policy();
  p.requirements.push({ ...p.requirements[0] });
  assert.equal(validateTransitionPolicyShape(p).code, "POLICY_REQUIREMENT_ID_DUPLICATE");
});

test("a declared ready policy cannot bypass an unavailable evaluator", () => {
  const cap = matrix();
  cap.policy_engine.status = "not_implemented";
  assert.throws(
    () => assertTransitionExecutable(policy(), cap),
    (error) => error.code === "ADVENTURE_TRANSITION_BLOCKED" &&
      error.blockers.includes("TRANSITION_EVALUATOR_NOT_IMPLEMENTED"),
  );
});

test("adventure package must bind policy ids to source and target nodes", () => {
  const p = policy({
    evaluation_status: "blocked",
    blockers: ["EVIDENCE_EVALUATOR_NOT_IMPLEMENTED:currency_ledger_receipt"],
  });
  const cap = matrix();
  cap.policy_engine.status = "not_implemented";
  p.blockers = ["TRANSITION_EVALUATOR_NOT_IMPLEMENTED"];
  const pkg = {
    chapters: [{
      nodes: [
        { node_id: "node:from", transitions: [{
          transition_id: "transition:test",
          target_node_id: "node:to",
          completion_policy: p,
        }] },
        { node_id: "node:to", transitions: [] },
      ],
    }],
  };
  const result = validateAdventureTransitionPolicies(pkg, cap);
  assert.equal(result.ok, true);
  assert.deepEqual(result.counts, { total: 1, ready: 0, blocked: 1, requirements: 1 });
  assert.equal(result.live_ready, false);
});

test("missing policy blocks the whole package", () => {
  const pkg = {
    chapters: [{ nodes: [
      { node_id: "node:from", transitions: [{ transition_id: "transition:test", target_node_id: "node:to" }] },
      { node_id: "node:to", transitions: [] },
    ] }],
  };
  const result = validateAdventureTransitionPolicies(pkg, matrix());
  assert.equal(result.ok, false);
  assert.equal(result.issues[0].code, "TRANSITION_POLICY_MISSING");
});

test("untrusted client evidence cannot be smuggled into policy fields", () => {
  const p = policy({
    client_evidence: [{ evidence_type: "currency_ledger_receipt", receipt_id: "invented" }],
  });
  assert.equal(validateTransitionPolicyShape(p).code, "POLICY_FIELD_UNKNOWN");
});

test("unresolved selector mapping blocks even when every evidence source is available", () => {
  const p = policy({
    requirements: [{
      requirement_id: "requirement:test:1", evidence_type: "currency_ledger_receipt",
      selector: { action: "credit", reason_code: "quest_reward" }, selector_status: "draft",
      source_capability: "currency_ledger_receipt", mandatory: true,
    }],
    evaluation_status: "blocked", blockers: ["POLICY_SELECTOR_NOT_RESOLVED:requirement:test:1"],
  });
  const result = assessTransitionPolicyReadiness(p, matrix());
  assert.equal(result.status, "blocked");
  assert.deepEqual(result.blockers, ["POLICY_SELECTOR_NOT_RESOLVED:requirement:test:1"]);
});
