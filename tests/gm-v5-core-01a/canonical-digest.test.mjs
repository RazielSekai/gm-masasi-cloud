import test from "node:test";
import assert from "node:assert/strict";
import {
  canonicalizeJcs,
  digestJcs,
  ownerDigestSemantic,
  parseJsonStrict,
  rootDigestSemantic,
  rootRequestDigest,
} from "../../supabase/functions/_shared/gm-v5-canonical.ts";

const rootV1 = {
  protocol: "GM_GAME_COMMAND_V1",
  operation_id: "op-1",
  idempotency_key: "root:room-1:op-1",
  principal: { user_id: "user-1", role: "gm" },
  scope: {
    scope_type: "room",
    world_id: "world-1",
    campaign_id: "campaign-1",
    room_id: "room-1",
  },
  actor_id: "character:1",
  command_type: "encounter.create",
  expected_revisions: { combat: 4 },
  payload: { mode: "combat" },
};

const rootV1Canonical =
  '{"actor_id":"character:1","command_type":"encounter.create","expected_revisions":{"combat":4},' +
  '"idempotency_key":"root:room-1:op-1","operation_id":"op-1","payload":{"mode":"combat"},' +
  '"principal":{"role":"gm","user_id":"user-1"},"protocol":"GM_GAME_COMMAND_V1",' +
  '"scope":{"campaign_id":"campaign-1","room_id":"room-1","scope_type":"room","world_id":"world-1"}}';

const ownerInput = {
  contract_version: "GM_OWNER_API_V1",
  command_id: "cmd-c1",
  operation_id: "op-c1",
  source_engine: "runtime",
  target_engine: "combat",
  command_type: "combat.create_encounter",
  scope_type: "room",
  world_id: "world-1",
  campaign_id: "campaign-1",
  room_id: "room-1",
  actor_id: "user:gm-1",
  event_id: null,
  consumer_id: null,
  idempotency_key: "combat:room-1:op-c1",
  expected_revision: null,
  correlation_id: "op-c1",
  causation_id: null,
  payload: { npc_ids: [], mode: "combat" },
  authorization_context: {
    issuer: "gm-runtime",
    subject: "user:gm-1",
    capabilities: ["combat.encounter.create", "combat.encounter.query"],
    policy_version: "authz-v1",
    scope_digest: "sha256:1111111111111111111111111111111111111111111111111111111111111111",
    audience: "owner-api:combat",
    issued_at: "2026-12-26T00:00:00Z",
    expires_at: "2026-12-26T00:01:00Z",
    attestation: { scheme: "EdDSA", key_id: "test", signature: "proof-bytes-not-digested" },
  },
};

test("Root V1 canonical bytes and fixed SHA-256 vector match 04-GAME-RUNTIME", async () => {
  assert.equal(canonicalizeJcs(rootDigestSemantic(rootV1)), rootV1Canonical);
  assert.equal(
    await rootRequestDigest(rootV1),
    "sha256:62e94756c5053f3c14ae21cd677de4fa9573ad3147ddd1c9255a784d52d728bd",
  );
});

test("Root V2 exploration vector has its own digest", async () => {
  const input = structuredClone(rootV1);
  input.payload.mode = "exploration";
  assert.equal(
    await rootRequestDigest(input),
    "sha256:d2c31c3635352584639aa5767c0cd6a5535003d1cc91bb38b6f5954a179794a0",
  );
});

test("Root digest selects only server-resolved semantic fields", async () => {
  const baseline = await rootRequestDigest(rootV1);
  const withTransport = {
    ...rootV1,
    request_id: "transport-1",
    trace_id: "trace-1",
    requested_at: "2026-12-26T00:00:00Z",
    principal: { ...rootV1.principal, jwt: "not-semantic" },
    scope: { ...rootV1.scope, client_extra: "ignored" },
  };
  assert.equal(await rootRequestDigest(withTransport), baseline);
  assert.notEqual(
    await rootRequestDigest({ ...rootV1, payload: { mode: "exploration" } }),
    baseline,
  );
});

test("Strict parser rejects duplicate keys at every object depth", () => {
  assert.throws(() => parseJsonStrict('{"a":1,"a":2}'), /Duplicate object member/);
  assert.throws(() => parseJsonStrict('{"outer":{"a":1,"a":2}}'), /Duplicate object member/);
  const parsed = parseJsonStrict('{"a":[true,null,3]}');
  assert.equal(parsed.a[0], true);
  assert.equal(parsed.a[1], null);
  assert.equal(parsed.a[2], 3);
});

test("JCS rejects values outside I-JSON and preserves Unicode without normalization", async () => {
  assert.throws(() => canonicalizeJcs(Number.NaN), /non-finite/);
  assert.throws(() => canonicalizeJcs({ value: undefined }), /I-JSON/);
  assert.notEqual(await digestJcs({ value: "é" }), await digestJcs({ value: "e\u0301" }));
});

test("Owner semantic digest excludes proof bytes but binds semantic authorization claims", () => {
  const semantic = ownerDigestSemantic(ownerInput);
  assert.equal("issued_at" in (semantic.authorization_context), false);
  assert.equal("expires_at" in (semantic.authorization_context), false);
  assert.equal("attestation" in (semantic.authorization_context), false);
  assert.deepEqual(
    semantic.authorization_context.capabilities,
    ["combat.encounter.create", "combat.encounter.query"],
  );
});

test("Owner capabilities must already be unique and ASCII-ordinal ascending", () => {
  const reversed = structuredClone(ownerInput);
  reversed.authorization_context.capabilities = [
    "combat.encounter.query",
    "combat.encounter.create",
  ];
  assert.throws(() => ownerDigestSemantic(reversed), /ASCII-ordinal ascending/);
  const duplicate = structuredClone(ownerInput);
  duplicate.authorization_context.capabilities = [
    "combat.encounter.create",
    "combat.encounter.create",
  ];
  assert.throws(() => ownerDigestSemantic(duplicate), /ASCII-ordinal ascending/);
});
