import {
  createHandler as createRuntimeHandler,
  NARRATIVE_TIMEOUT_MS,
} from "../gm-v5-runtime/handler.ts";
import {
  createHandler as createCombatOwnerHandler,
} from "../gm-v5-combat-owner/handler.ts";
import {
  createHandler as createOrchestratorHandler,
  DEFAULT_GEMINI_TIMEOUT_MS,
} from "../gm-orchestrator/handler.ts";

import { isValidDeflectMissileEffect } from "./gm-deflect-missiles-contract.ts";
import { digestJcs, ownerRequestDigest, type OwnerDigestInput } from "./gm-v5-canonical.ts";
import { signRuntimeAttestation, verifyRuntimeAttestation } from "./gm-v5-attestation.ts";
import {
  NARRATIVE_BRIDGE_AUDIENCE,
  NARRATIVE_BRIDGE_CAPABILITIES,
  NARRATIVE_BRIDGE_COMMAND_TYPE,
  NARRATIVE_BRIDGE_POLICY_VERSION,
  narrativeBridgeExpectation,
  narrativeBridgeRequestDigest,
  narrativeBridgeScopeDigest,
} from "./gm-v5-narrative-bridge.ts";

const USER_ID = "70000000-0000-4000-8000-000000000001";
const ROOM_ID = "10000000-0000-4000-8000-000000000001";
const WORLD_ID = "20000000-0000-4000-8000-000000000001";
const CAMPAIGN_ID = "30000000-0000-4000-8000-000000000001";
const OPERATION_ID = "40000000-0000-4000-8000-000000000001";
const OWNER_COMMAND_ID = "50000000-0000-4000-8000-000000000001";
const REQUEST_ID = "60000000-0000-4000-8000-000000000001";
const ENCOUNTER_ID = "80000000-0000-4000-8000-000000000001";
const RESULT_ID = "90000000-0000-4000-8000-000000000001";
const NOW = Date.UTC(2026, 11, 26, 10, 0, 0);
const ROOT_IDEM = "encounter:ROOM01:" + OPERATION_ID;
const OWNER_IDEM = "combat:" + ROOM_ID + ":" + OPERATION_ID;
const REQUEST_DIGEST = "sha256:" + "2".repeat(64);
const SCOPE_DIGEST = "sha256:" + "1".repeat(64);
const serviceApiKey = "sb_secret_test-full-runtime-bridge-key";

Deno.test("Gemini and Runtime narrative timeout budgets leave room for a durable V4 commit", () => {
  if (DEFAULT_GEMINI_TIMEOUT_MS !== 35_000) {
    throw new Error("Gemini Interaction API must have its own 35s upstream timeout");
  }
  if (NARRATIVE_TIMEOUT_MS !== 120_000) {
    throw new Error("Runtime must allow bounded model retries plus the durable write");
  }
  if (NARRATIVE_TIMEOUT_MS <= DEFAULT_GEMINI_TIMEOUT_MS * 2 ||
      NARRATIVE_TIMEOUT_MS >= 150_000) {
    throw new Error("Runtime budget must cover multiple model calls but remain below the 150s platform request limit");
  }
});

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

async function makeSigningPair() {
  const pair = await crypto.subtle.generateKey(
    { name: "ECDSA", namedCurve: "P-256" },
    true,
    ["sign", "verify"],
  ) as CryptoKeyPair;
  const privateJwk = await crypto.subtle.exportKey("jwk", pair.privateKey);
  const publicJwk = await crypto.subtle.exportKey("jwk", pair.publicKey);
  return {
    privateJwk,
    publicJwk: { ...publicJwk, key_ops: ["verify"] },
  };
}

function runtimeEnv(privateJwk: JsonWebKey) {
  const values: Record<string, string> = {
    GM_V5_CORE_01A_ENABLED: "true",
    GM_V5_RUNTIME_ALLOWED_ORIGINS: "https://game.example",
    GM_V5_ATTESTATION_ALGORITHM: "ES256",
    GM_V5_RUNTIME_SIGNING_KEY_ID: "runtime-key-01",
    GM_V5_RUNTIME_PRIVATE_JWK: JSON.stringify(privateJwk),
    SUPABASE_URL: "https://project.example.supabase.co",
    SUPABASE_ANON_KEY: "public-test-key",
    SUPABASE_SERVICE_ROLE_KEY: serviceApiKey,
  };
  return (name: string) => values[name];
}

function ownerEnv() {
  const values: Record<string, string> = {
    GM_V5_CORE_01A_ENABLED: "true",
    SUPABASE_URL: "https://project.example.supabase.co",
    SUPABASE_SERVICE_ROLE_KEY: serviceApiKey,
  };
  return (name: string) => values[name];
}

async function makeOwnerEnvelope(
  pair: { privateJwk: JsonWebKey; publicJwk: JsonWebKey },
  action: "execute" | "query_result" | "query_encounter" | "resolve_initiative" |
    "query_opportunity_attacks" | "resolve_opportunity_attack",
  payload?: Record<string, unknown>,
): Promise<Request> {
  const scope = {
    scope_type: "room" as const,
    world_id: WORLD_ID,
    campaign_id: CAMPAIGN_ID,
    room_id: ROOM_ID,
  };
  const scopeDigest = await digestJcs(scope);
  const commandType = action === "query_encounter"
    ? "combat.query_active_encounter"
    : action === "query_result"
    ? "combat.encounter.query"
    : action === "resolve_initiative"
    ? "combat.initiative.resolve"
    : action === "query_opportunity_attacks"
    ? "combat.opportunity_attacks.query"
    : action === "resolve_opportunity_attack"
    ? "combat.opportunity_attack.resolve"
    : "combat.create_encounter";
  const digestInput: OwnerDigestInput = {
    contract_version: "GM_OWNER_API_V1",
    command_id: OWNER_COMMAND_ID,
    operation_id: OPERATION_ID,
    source_engine: "runtime",
    target_engine: "combat",
    command_type: commandType,
    scope_type: "room",
    world_id: WORLD_ID,
    campaign_id: CAMPAIGN_ID,
    room_id: ROOM_ID,
    actor_id: "gm:" + USER_ID,
    event_id: null,
    consumer_id: null,
    idempotency_key: action === "query_encounter"
      ? "combat-query:" + ROOM_ID + ":" + OPERATION_ID
      : action === "query_opportunity_attacks"
      ? "oa-query:" + ROOM_ID + ":" + OPERATION_ID
      : action === "resolve_opportunity_attack"
      ? "opportunity-attack:" + OPERATION_ID
      : action === "resolve_initiative"
      ? "initiative:" + ROOM_ID + ":" + OPERATION_ID
      : OWNER_IDEM,
    expected_revision: null,
    correlation_id: OPERATION_ID,
    causation_id: null,
    payload: action === "query_encounter" ? {} :
      action === "query_opportunity_attacks" ? { encounter_id: payload?.encounter_id ?? ENCOUNTER_ID } :
      action === "resolve_opportunity_attack" ? {
        encounter_id: payload?.encounter_id ?? ENCOUNTER_ID,
        expected_revision: payload?.expected_revision ?? 8,
        window_id: payload?.window_id ?? "a8000000-0000-4000-8000-000000000001",
        decision: payload?.decision ?? "attack",
      } : action === "resolve_initiative"
      ? { npc_profiles: payload?.npc_profiles ?? [] }
      : { npc_ids: [] },
    authorization_context: {
      issuer: "gm-v5-runtime",
      subject: "user:" + USER_ID,
      capabilities: action === "resolve_initiative"
        ? ["combat.encounter.create", "combat.encounter.query", "combat.initiative.resolve"]
        : action === "query_opportunity_attacks"
        ? ["combat.encounter.query", "combat.opportunity_attacks.query"]
        : action === "resolve_opportunity_attack"
        ? ["combat.encounter.query", "combat.opportunity_attack.resolve"]
        : ["combat.encounter.create", "combat.encounter.query"],
      policy_version: "core-01a-v1",
      scope_digest: scopeDigest,
      audience: "owner-api:combat",
    },
  };
  const request = {
    ...digestInput,
    request_id: REQUEST_ID,
    request_digest: await ownerRequestDigest(digestInput),
  };
  const attestation = await signRuntimeAttestation({
    algorithm: "ES256",
    keyId: "runtime-key-01",
    privateJwk: pair.privateJwk,
    issuer: digestInput.authorization_context.issuer,
    subject: digestInput.authorization_context.subject,
    audience: digestInput.authorization_context.audience,
    policyVersion: digestInput.authorization_context.policy_version,
    capabilities: digestInput.authorization_context.capabilities,
    scopeDigest,
    commandId: digestInput.command_id,
    operationId: digestInput.operation_id,
    requestDigest: request.request_digest,
    actorId: digestInput.actor_id,
    commandType: digestInput.command_type,
    ttlSeconds: 60,
  }, { nowMs: NOW, randomUUID: () => "c0000000-0000-4000-8000-000000000001" });

  return new Request("https://owner.example/functions/v1/gm-v5-combat-owner", {
    method: "POST",
    headers: {
      apikey: serviceApiKey,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({ action, request, attestation }),
  });
}

Deno.test("Combat Owner rejects a mismatched service API key before database access", async () => {
  let dependencyCalls = 0;
  const handler = createCombatOwnerHandler({
    env: ownerEnv(),
    now: () => NOW,
    fetch: async () => {
      dependencyCalls += 1;
      throw new Error("Unauthorized request reached the database dependency.");
    },
  });
  const response = await handler(new Request("https://owner.example/functions/v1/gm-v5-combat-owner", {
    method: "POST",
    headers: {
      apikey: "sb_secret_wrong-key",
      "Content-Type": "application/json",
    },
    body: "{}",
  }));
  const body = await response.json();
  if (response.status !== 401 ||
      body.error_code !== "SERVICE_CREDENTIAL_REQUIRED" ||
      dependencyCalls !== 0) {
    throw new Error("Combat Owner did not reject an untrusted service key: " + JSON.stringify(body));
  }
});

function makeCommand() {
  return {
    protocol: "GM_GAME_COMMAND_V1",
    action: "execute",
    request_id: REQUEST_ID,
    operation_id: OPERATION_ID,
    idempotency_key: ROOT_IDEM,
    command_type: "encounter.create",
    expected_revisions: { combat: null },
    payload: { npc_ids: [] },
    room_auth: { room_code: "ROOM01", gm_key: "g".repeat(32) },
  };
}

async function makeOwnerHandler(
  publicJwk: JsonWebKey,
  handlers: {
    create?: (args: Record<string, unknown>) => unknown;
    query?: (args: Record<string, unknown>) => unknown;
    active?: (args: Record<string, unknown>) => unknown;
    initiative?: (args: Record<string, unknown>) => unknown;
    npcRead?: (args: Record<string, unknown>) => unknown;
    profileRevision?: (args: Record<string, unknown>) => unknown;
    profileSave?: (args: Record<string, unknown>) => unknown;
    npcRoll?: (args: Record<string, unknown>) => unknown;
    initiativeCommit?: (args: Record<string, unknown>) => unknown;
    attackReceipt?: (args: Record<string, unknown>) => unknown;
    classFeatureReceipt?: (args: Record<string, unknown>) => unknown;
    barbarianRageReceipt?: (args: Record<string, unknown>) => unknown;
    turnAdvance?: (args: Record<string, unknown>) => unknown;
    opportunityAttackQuery?: (args: Record<string, unknown>) => unknown;
    opportunityAttackResolve?: (args: Record<string, unknown>) => unknown;
    spellCast?: (args: Record<string, unknown>) => unknown;
    spellContext?: (args: Record<string, unknown>) => unknown;
  } = {},
) {
  const calls: Array<{ name: string; args: Record<string, unknown> }> = [];
  const handler = createCombatOwnerHandler({
    env: ownerEnv(),
    now: () => NOW,
    fetch: async (input, init) => {
      const headers = new Headers(init?.headers);
      if (headers.get("apikey") !== serviceApiKey || headers.has("authorization")) {
        throw new Error("Combat Owner database RPC must use the configured secret key on apikey only.");
      }
      const url = String(input);
      if (url.includes("/rest/v1/rpc/gm_v5_get_runtime_verification_key_v1")) {
        return json({
          status: "active",
          key_id: "runtime-key-01",
          algorithm: "ES256",
          public_jwk: publicJwk,
          not_before_ms: NOW - 60_000,
          not_after_ms: null,
        });
      }
      if (url.includes("/rest/v1/rpc/gm_v5_create_encounter_v1")) {
        const args = JSON.parse(String(init?.body || "{}"));
        calls.push({ name: "create_encounter", args });
        return json(handlers.create ? handlers.create(args) : {
          contract_version: "GM_OWNER_RESULT_V1",
          status: "committed",
          request_id: args.p_request_id,
          command_id: args.p_command_id,
          operation_id: args.p_operation_id,
          request_digest: args.p_request_digest,
          result_id: RESULT_ID,
          resulting_revision: 1,
          committed_event_ids: ["a0000000-0000-4000-8000-000000000001"],
          receipt: {
            encounter_id: ENCOUNTER_ID,
            room_id: ROOM_ID,
            world_id: WORLD_ID,
            campaign_id: CAMPAIGN_ID,
            status: "collecting_initiative",
            revision: 1,
            roster: { players: [], npcs: [] },
          },
        });
      }
      if (url.includes("/rest/v1/rpc/gm_v5_query_result_v1")) {
        const args = JSON.parse(String(init?.body || "{}"));
        calls.push({ name: "query_result", args });
        return json(handlers.query ? handlers.query(args) : {
          contract_version: "GM_OWNER_RESULT_V1",
          status: "pending",
          command_id: args.p_command_id,
          request_digest: args.p_request_digest,
          receipt_state: "absent_at_locked_lookup",
        });
      }
      if (url.includes("/rest/v1/rpc/gm_v5_get_active_encounter_v1")) {
        const args = JSON.parse(String(init?.body || "{}"));
        calls.push({ name: "get_active_encounter", args });
        return json(handlers.active ? handlers.active(args) : {
          contract_version: "GM_OWNER_RESULT_V1",
          status: "not_found",
          room_id: args.p_room_id,
          world_id: args.p_world_id,
          campaign_id: args.p_campaign_id,
          encounter: null,
        });
      }
      if (url.includes("/rest/v1/rpc/s02_get_gm_initiative_receipts_v1")) {
        const args = JSON.parse(String(init?.body || "{}"));
        calls.push({ name: "s02_initiative_receipts", args });
        return json(handlers.initiative ? handlers.initiative(args) : {
          status: "not_ready",
          reason: "TEST_S02_RECEIPT_STATE_NOT_CONFIGURED",
          expected_count: 0,
          received_count: 0,
          results: [],
        });
      }
      if (url.includes("/rest/v1/rpc/s02_get_npc_initiative_receipts_v1")) {
        const args = JSON.parse(String(init?.body || "{}"));
        calls.push({ name: "s02_npc_initiative_receipts", args });
        return json(handlers.npcRead ? handlers.npcRead(args) : {
          status:"pending",expected_count:0,received_count:0,
          missing_actor_ids:[],results:[],
        });
      }
      if (url.includes("/rest/v1/rpc/gm_v5_get_npc_combat_profile_revision_v1")) {
        const args = JSON.parse(String(init?.body || "{}"));
        calls.push({ name:"npc_profile_revision",args });
        return json(handlers.profileRevision ? handlers.profileRevision(args) : {
          status:"ready",actor_id:args.p_actor_id,next_revision:1,
        });
      }
      if (url.includes("/rest/v1/rpc/gm_v5_put_npc_combat_profile_v1")) {
        const args = JSON.parse(String(init?.body || "{}"));
        calls.push({ name:"npc_profile_save",args });
        return json(handlers.profileSave ? handlers.profileSave(args) : {status:"committed"});
      }
      if (url.includes("/rest/v1/rpc/s02_roll_npc_initiative_v1")) {
        const args = JSON.parse(String(init?.body || "{}"));
        calls.push({ name:"s02_npc_roll",args });
        return json(handlers.npcRoll ? handlers.npcRoll(args) : {status:"ready"});
      }
      if (url.includes("/rest/v1/rpc/gm_v5_commit_initiative_v1")) {
        const args = JSON.parse(String(init?.body || "{}"));
        calls.push({ name:"initiative_commit",args });
        return json(handlers.initiativeCommit ? handlers.initiativeCommit(args) : {status:"committed"});
      }
      if (url.includes("/rest/v1/rpc/gm_v5_apply_s02_weapon_attack_receipt_v1")) {
        const args = JSON.parse(String(init?.body || "{}"));
        calls.push({ name:"attack_receipt_apply",args });
        return json(handlers.attackReceipt ? handlers.attackReceipt(args) : {
          contract_version:"GM_OWNER_RESULT_V1",
          status:"committed",
          receipt_id:args.p_receipt_id,
          attack_outcome:"hit",
          resulting_revision:8,
          combat_result:{status:"committed",resulting_revision:8},
        });
      }
      if (url.includes("/rest/v1/rpc/gm_v5_apply_s02_lay_on_hands_receipt_v1")) {
        const args = JSON.parse(String(init?.body || "{}"));
        calls.push({ name:"lay_on_hands_receipt_apply",args });
        return json({
          contract_version:"GM_OWNER_RESULT_V1",
          status:"committed",
          receipt_id:args.p_receipt_id,
          feature_key:"lay_on_hands",
          feature_outcome:"healing",
          healing_amount:7,
          healed_amount:7,
          points_spent:7,
          points_remaining:8,
          resulting_revision:8,
          combat_result:{status:"committed",resulting_revision:8},
        });
      }
      if (url.includes("/rest/v1/rpc/gm_v5_apply_s02_barbarian_rage_receipt_v1")) {
        const args = JSON.parse(String(init?.body || "{}"));
        calls.push({ name:"class_feature_receipt_apply",args });
        return json(handlers.barbarianRageReceipt ? handlers.barbarianRageReceipt(args) : {
          contract_version:"GM_OWNER_RESULT_V1",
          status:"committed",
          receipt_id:args.p_receipt_id,
          feature_key:"barbarian_rage",
          feature_outcome:"started",
          action:"start",
          active:true,
          benefits_active:true,
          heavy_armor_worn:false,
          uses_remaining:1,
          maximum_uses:2,
          damage_bonus:2,
          resulting_revision:8,
          receipt:{status:"committed",active:true,uses_remaining:1},
        });
      }
      if (url.includes("/rest/v1/rpc/gm_v5_apply_s02_second_wind_receipt_v1")) {
        const args = JSON.parse(String(init?.body || "{}"));
        calls.push({ name:"class_feature_receipt_apply",args });
        return json(handlers.classFeatureReceipt ? handlers.classFeatureReceipt(args) : {
          contract_version:"GM_OWNER_RESULT_V1",
          status:"committed",
          receipt_id:args.p_receipt_id,
          feature_key:"second_wind",
          feature_outcome:"healing",
          healing_amount:5,
          healed_amount:5,
          resulting_revision:8,
          combat_result:{status:"committed",resulting_revision:8},
        });
      }
      if (url.includes("/rest/v1/rpc/gm_v5_get_spell_engine_context_v3")) {
        const args = JSON.parse(String(init?.body || "{}"));
        calls.push({ name:"spell_engine_context",args });
        return json(handlers.spellContext ? handlers.spellContext(args) : { status:"not_configured" });
      }
      if (url.includes("/rest/v1/rpc/gm_v5_cast_spell_owner_v3") ||
           url.includes("/rest/v1/rpc/gm_v5_cast_spell_owner_v2") ||
          url.includes("/rest/v1/rpc/gm_v5_cast_spell_owner_v1")) {
        const args = JSON.parse(String(init?.body || "{}"));
        calls.push({ name:"spell_cast",args });
        return json(handlers.spellCast ? handlers.spellCast(args) : {
          contract_version:"GM_OWNER_RESULT_V1",
          status:"committed",
          operation_id:args.p_operation_id,
          request_digest:args.p_request_digest,
          spell_id:args.p_spell_id,
          slot_level:args.p_slot_level,
          resulting_revision:9,
          committed_event_ids:["a9000000-0000-4000-8000-000000000001"],
          receipt:{status:"committed",spell_id:args.p_spell_id,slot_level:args.p_slot_level},
        });
      }
      if (url.includes("/rest/v1/rpc/gm_v5_advance_turn_v1")) {
        const args = JSON.parse(String(init?.body || "{}"));
        calls.push({ name:"turn_advance",args });
        return json(handlers.turnAdvance ? handlers.turnAdvance(args) : {
          contract_version:"GM_OWNER_RESULT_V1",
          status:"committed",
          resulting_revision:9,
          receipt:{
            encounter_id:args.p_encounter_id,
            previous_actor_id:"a1000000-0000-4000-8000-000000000001",
            current_actor_id:"a2000000-0000-4000-8000-000000000002",
            round:1,turn_index:1,
            turn_id:"aa000000-0000-4000-8000-000000000001",
            resulting_revision:9,status:"committed",
          },
        });
      }
      if (url.includes("/rest/v1/rpc/gm_v5_get_pending_opportunity_attacks_v1")) {
        const args=JSON.parse(String(init?.body||"{}"));
        calls.push({name:"opportunity_attack_query",args});
        return json(handlers.opportunityAttackQuery ? handlers.opportunityAttackQuery(args) : {
          contract_version:"GM_OWNER_RESULT_V1",status:"pending",encounter_id:args.p_encounter_id,
          encounter_revision:8,movement:{movement_id:"a7000000-0000-4000-8000-000000000001"},
          windows:[{window_id:"a8000000-0000-4000-8000-000000000001",attacker_actor_id:"npc:goblin-scout",mover_actor_id:"a2000000-0000-4000-8000-000000000002",reach_ft:5,status:"pending"}],
        });
      }
      if (url.includes("/rest/v1/rpc/gm_v5_resolve_opportunity_attack_v1")) {
        const args=JSON.parse(String(init?.body||"{}"));
        calls.push({name:"opportunity_attack_resolve",args});
        return json(handlers.opportunityAttackResolve ? handlers.opportunityAttackResolve(args) : {
          contract_version:"GM_OWNER_RESULT_V1",status:"committed",
          encounter_revision:9,window_resolved:args.p_window_id,decision:args.p_decision,
          attack_result:{attack_type:"opportunity_attack",natural:12,hit:true,damage_total:4},
          continuation:{status:"committed",movement_spent_ft:5},
        });
      }
      throw new Error("Unexpected Combat Owner dependency request: " + url);
    },
  });
  return { handler, calls };
}

async function requestRuntime(fetch: typeof globalThis.fetch, privateJwk: JsonWebKey) {
  const handler = createRuntimeHandler({
    env: runtimeEnv(privateJwk),
    fetch,
    now: () => NOW,
    randomUUID: () => "b0000000-0000-4000-8000-000000000001",
  });
  return await handler(new Request("https://edge.example/functions/v1/gm-v5-runtime", {
    method: "POST",
    headers: {
      Origin: "https://game.example",
      Authorization: "Bearer permanent-user-token",
      "Content-Type": "application/json",
    },
    body: JSON.stringify(makeCommand()),
  }));
}

Deno.test("Runtime signs GM_OWNER_API_V1 and Combat Owner commits one encounter end to end", async () => {
  const pair = await makeSigningPair();
  const owner = await makeOwnerHandler(pair.publicJwk);
  const rpcCalls: Array<{ name: string; args: Record<string, unknown> }> = [];

  const fetch: typeof globalThis.fetch = async (input, init) => {
    const url = String(input);
    if (url.endsWith("/auth/v1/user")) {
      return json({ id: USER_ID, is_anonymous: false });
    }
    if (url.endsWith("/rest/v1/rpc/dnd_get_gm_player_roster_v1")) {
      return json({
        room_id: ROOM_ID,
        players: [{
          id: "a1000000-0000-4000-8000-000000000001",
          display_name: "Raziel",
        }],
      });
    }
    if (url.endsWith("/rest/v1/rpc/gm_v5_ensure_room_scope_v1")) {
      return json({ room_id: ROOM_ID, world_id: WORLD_ID, campaign_id: CAMPAIGN_ID });
    }
    if (url.endsWith("/rest/v1/rpc/gm_v5_get_runtime_verification_key_v1")) {
      return json({
        status: "active",
        key_id: "runtime-key-01",
        algorithm: "ES256",
        public_jwk: pair.publicJwk,
        not_before_ms: NOW - 60_000,
        not_after_ms: null,
      });
    }
    if (url.endsWith("/rest/v1/rpc/gm_v5_begin_operation_v1")) {
      const args = JSON.parse(String(init?.body || "{}"));
      rpcCalls.push({ name: "begin_operation", args });
      return json({
        status: "accepted",
        operation_id: OPERATION_ID,
        owner_command_id: OWNER_COMMAND_ID,
        root_request_digest: args.p_root_request_digest,
      });
    }
    if (url.endsWith("/rest/v1/rpc/gm_v5_mark_owner_dispatched_v1")) {
      const args = JSON.parse(String(init?.body || "{}"));
      rpcCalls.push({ name: "mark_owner_dispatched", args });
      return json({ status: "pending", operation_id: OPERATION_ID });
    }
    if (url.endsWith("/functions/v1/gm-v5-combat-owner")) {
      const ownerRequest = new Request(url, {
        method: init?.method,
        headers: init?.headers,
        body: init?.body,
      });
      return await owner.handler(ownerRequest);
    }
    if (url.endsWith("/rest/v1/rpc/gm_v5_finish_operation_v1")) {
      const args = JSON.parse(String(init?.body || "{}"));
      rpcCalls.push({ name: "finish_operation", args });
      return json({ status: "committed", operation_id: OPERATION_ID });
    }
    throw new Error("Unexpected Runtime dependency request: " + url);
  };

  const response = await requestRuntime(fetch, pair.privateJwk);
  const body = await response.json();
  if (response.status !== 200 || body.protocol !== "GM_GAME_RESULT_V1" || body.status !== "committed") {
    throw new Error("Runtime did not return committed GM_GAME_RESULT_V1: " + JSON.stringify(body));
  }
  if (owner.calls.filter((call) => call.name === "create_encounter").length !== 1) {
    throw new Error("Combat Owner did not receive exactly one create command.");
  }
  const ownerArgs = owner.calls[0].args;
  if (ownerArgs.p_room_id !== ROOM_ID ||
      ownerArgs.p_world_id !== WORLD_ID ||
      ownerArgs.p_campaign_id !== CAMPAIGN_ID ||
      ownerArgs.p_actor_user_id !== USER_ID ||
      ownerArgs.p_command_id !== OWNER_COMMAND_ID ||
      ownerArgs.p_operation_id !== OPERATION_ID ||
      ownerArgs.p_idempotency_key !== OWNER_IDEM ||
      ownerArgs.p_expected_revision !== null ||
      JSON.stringify(ownerArgs.p_npc_ids) !== "[]") {
    throw new Error("Combat Owner received incorrect authoritative command arguments.");
  }
  if (!rpcCalls.some((call) => call.name === "mark_owner_dispatched") ||
      !rpcCalls.some((call) => call.name === "finish_operation")) {
    throw new Error("Runtime root lifecycle receipts were not completed.");
  }
  if (rpcCalls.some((call) => call.name.includes("dnd_apply_gm_update_v4"))) {
    throw new Error("Runtime used a V4 fallback.");
  }
});

Deno.test("A definitive Combat Owner rejection is stored as rejected, not left pending", async () => {
  const pair = await makeSigningPair();
  const rpcCalls: Array<{ name: string; args: Record<string, unknown> }> = [];
  let ownerAttempted = 0;

  const fetch: typeof globalThis.fetch = async (input, init) => {
    const url = String(input);
    if (url.endsWith("/auth/v1/user")) return json({ id: USER_ID, is_anonymous: false });
    if (url.endsWith("/rest/v1/rpc/dnd_get_gm_player_roster_v1")) {
      return json({ room_id: ROOM_ID, players: [{ id: "a1000000-0000-4000-8000-000000000001", display_name: "Raziel" }] });
    }
    if (url.endsWith("/rest/v1/rpc/gm_v5_ensure_room_scope_v1")) {
      return json({ room_id: ROOM_ID, world_id: WORLD_ID, campaign_id: CAMPAIGN_ID });
    }
    if (url.endsWith("/rest/v1/rpc/gm_v5_get_runtime_verification_key_v1")) {
      return json({
        status: "active",
        key_id: "runtime-key-01",
        algorithm: "ES256",
        public_jwk: pair.publicJwk,
      });
    }
    if (url.endsWith("/rest/v1/rpc/gm_v5_begin_operation_v1")) {
      const args = JSON.parse(String(init?.body || "{}"));
      rpcCalls.push({ name: "begin_operation", args });
      return json({ status: "accepted", operation_id: OPERATION_ID, owner_command_id: OWNER_COMMAND_ID });
    }
    if (url.endsWith("/rest/v1/rpc/gm_v5_mark_owner_dispatched_v1")) return json({ status: "pending" });
    if (url.endsWith("/functions/v1/gm-v5-combat-owner")) {
      ownerAttempted += 1;
      return json({
        protocol: "GM_OWNER_RESULT_V1",
        status: "rejected",
        error_code: "ATTESTATION_KEY_REVOKED",
      }, 403);
    }
    if (url.endsWith("/rest/v1/rpc/gm_v5_finish_operation_v1")) {
      const args = JSON.parse(String(init?.body || "{}"));
      rpcCalls.push({ name: "finish_operation", args });
      return json({ status: "rejected" });
    }
    if (url.endsWith("/rest/v1/rpc/gm_v5_query_operation_v1") ||
        url.endsWith("/rest/v1/rpc/gm_v5_query_result_v1")) {
      throw new Error("Definitive Owner rejection must not enter ambiguous query flow.");
    }
    throw new Error("Unexpected Runtime dependency request: " + url);
  };

  const handler = createRuntimeHandler({
    env: runtimeEnv(pair.privateJwk),
    fetch,
    now: () => NOW,
    randomUUID: () => "b0000000-0000-4000-8000-000000000001",
  });
  const response = await handler(new Request("https://edge.example/functions/v1/gm-v5-runtime", {
    method: "POST",
    headers: {
      Origin: "https://game.example",
      Authorization: "Bearer permanent-user-token",
      "Content-Type": "application/json",
    },
    body: JSON.stringify(makeCommand()),
  }));
  const body = await response.json();
  if (ownerAttempted !== 1 || body.status !== "rejected" ||
      !rpcCalls.some((call) => call.name === "finish_operation") ||
      rpcCalls.some((call) => call.name === "query_operation" || call.name === "query_result")) {
    throw new Error("Definitive Owner rejection did not terminate root operation safely: " + JSON.stringify(body));
  }
});


Deno.test("Active encounter read remains available when the current player roster is empty", async () => {
  const pair = await makeSigningPair();
  const activeEncounter = {
    encounter_id: ENCOUNTER_ID,
    status: "collecting_initiative",
    revision: 1,
    roster_snapshot: {
      players: [{ actor_id: "a1000000-0000-4000-8000-000000000001", display_name: "Raziel", actor_type: "player" }],
      npcs: [],
      source: "dnd_players.id",
    },
  };
  const owner = await makeOwnerHandler(pair.publicJwk, {
    active: () => ({
      contract_version: "GM_OWNER_RESULT_V1",
      status: "found",
      room_id: ROOM_ID,
      world_id: WORLD_ID,
      campaign_id: CAMPAIGN_ID,
      encounter: activeEncounter,
    }),
    initiative: () => ({
      status:"pending",
      gm_message_id:"1001",
      expected_count:2,
      received_count:1,
      expected_member_ids:["a1000000-0000-4000-8000-000000000001","a1000000-0000-4000-8000-000000000002"],
      missing_member_ids:["a1000000-0000-4000-8000-000000000002"],
      results:[{
        member_id:"a1000000-0000-4000-8000-000000000001",
        initiative_total:17,natural:11,dex_modifier:6,marker_index:0,
      }],
    }),
  });
  const fetch: typeof globalThis.fetch = async (input, init) => {
    const url = String(input);
    if (url.endsWith("/auth/v1/user")) return json({ id: USER_ID, is_anonymous: false });
    if (url.endsWith("/rest/v1/rpc/dnd_get_gm_player_roster_v1")) {
      return json({ room_id: ROOM_ID, players: [] });
    }
    if (url.endsWith("/rest/v1/rpc/gm_v5_get_room_scope_v1")) {
      return json({ status:"found",room_id:ROOM_ID,world_id:WORLD_ID,campaign_id:CAMPAIGN_ID });
    }
    if (url.endsWith("/rest/v1/rpc/gm_v5_get_runtime_verification_key_v1")) {
      return json({
        status:"active",key_id:"runtime-key-01",algorithm:"ES256",
        public_jwk:pair.publicJwk,not_before_ms:NOW-60_000,not_after_ms:null,
      });
    }
    if (url.endsWith("/functions/v1/gm-v5-combat-owner")) {
      return await owner.handler(new Request(url,{
        method:init?.method,headers:init?.headers,body:init?.body,
      }));
    }
    throw new Error("Unexpected active encounter read dependency: "+url);
  };
  const handler = createRuntimeHandler({
    env:runtimeEnv(pair.privateJwk),fetch,now:()=>NOW,
    randomUUID:()=>"b0000000-0000-4000-8000-000000000001",
  });
  const response=await handler(new Request("https://edge.example/functions/v1/gm-v5-runtime",{
    method:"POST",
    headers:{
      Origin:"https://game.example",
      Authorization:"Bearer permanent-user-token",
      "Content-Type":"application/json",
    },
    body:JSON.stringify({
      protocol:"GM_GAME_COMMAND_V1",
      action:"query_active_encounter",
      request_id:REQUEST_ID,
      operation_id:OPERATION_ID,
      room_auth:{room_code:"ROOM01",gm_key:"g".repeat(32)},
    }),
  }));
  const body=await response.json();
  if(response.status!==200 || body.status!=="found" || body.encounter?.encounter_id!==ENCOUNTER_ID) {
    throw new Error("Empty current roster blocked active encounter read: "+JSON.stringify(body));
  }
});

Deno.test("Combat Owner joins the active encounter with authoritative S-02 initiative receipt status", async () => {
  const pair = await makeSigningPair();
  const initiative = {
    status:"ready",
    room_id:ROOM_ID,
    gm_message_id:"1001",
    expected_count:2,
    received_count:2,
    expected_member_ids:[
      "a1000000-0000-4000-8000-000000000001",
      "a1000000-0000-4000-8000-000000000002",
    ],
    missing_member_ids:[],
    results:[
      {
        member_id:"a1000000-0000-4000-8000-000000000001",
        initiative_total:10,natural:8,dex_modifier:2,dex_score:14,
        receipt_id:"a2000000-0000-4000-8000-000000000001",marker_index:0,
      },
      {
        member_id:"a1000000-0000-4000-8000-000000000002",
        initiative_total:10,natural:8,dex_modifier:2,dex_score:14,
        receipt_id:"a2000000-0000-4000-8000-000000000002",marker_index:1,
      },
    ],
  };
  const owner = await makeOwnerHandler(pair.publicJwk,{
    active:args=>({
      contract_version:"GM_OWNER_RESULT_V1",
      status:"found",
      room_id:args.p_room_id,
      world_id:args.p_world_id,
      campaign_id:args.p_campaign_id,
      encounter:{
        encounter_id:ENCOUNTER_ID,
        status:"collecting_initiative",
        revision:1,
        roster_snapshot:{
          players:[
            { actor_id:"a1000000-0000-4000-8000-000000000001",display_name:"Raziel",actor_type:"player" },
            { actor_id:"a1000000-0000-4000-8000-000000000002",display_name:"Nero",actor_type:"player" },
          ],
          npcs:[],
        },
      },
    }),
    initiative:args=>({
      ...initiative,
      room_id:args.p_room_id,
    }),
  });
  const envelope = await makeOwnerEnvelope(pair,"query_encounter");
  const response = await owner.handler(envelope);
  const body = await response.json();
  const tieChecks = {
    httpStatus:response.status,
    ownerStatus:body.status,
    initiativeStatus:body.initiative_status?.status,
    resolutionStatus:body.initiative_status?.resolution_status,
    tieGroupCount:body.initiative_status?.tie_groups?.length,
    firstRank:body.initiative_status?.order_preview?.[0]?.rank,
    secondRank:body.initiative_status?.order_preview?.[1]?.rank,
  };
  if(tieChecks.httpStatus!==200 ||
     tieChecks.ownerStatus!=="found" ||
     tieChecks.initiativeStatus!=="ready" ||
     tieChecks.resolutionStatus!=="players_choose_order" ||
     tieChecks.tieGroupCount!==1 ||
     tieChecks.firstRank!==1 ||
     tieChecks.secondRank!==1) {
    throw new Error("Player initiative tie assertion failed: "+JSON.stringify(tieChecks)+"; response="+JSON.stringify(body));
  }
  const receiptCalls=owner.calls.filter(call=>call.name==="s02_initiative_receipts");
  if(receiptCalls.length!==1 || receiptCalls[0].args.p_room_id!==ROOM_ID) {
    throw new Error("Combat Owner did not make exactly one room-scoped S-02 receipt read.");
  }
});

Deno.test("Active encounter remains visible when S-02 receipt migration is unavailable", async () => {
  const pair = await makeSigningPair();
  const owner = await makeOwnerHandler(pair.publicJwk,{
    active:args=>({
      contract_version:"GM_OWNER_RESULT_V1",
      status:"found",
      room_id:args.p_room_id,
      world_id:args.p_world_id,
      campaign_id:args.p_campaign_id,
      encounter:{
        encounter_id:ENCOUNTER_ID,
        status:"collecting_initiative",
        revision:1,
        roster_snapshot:{players:[],npcs:[]},
      },
    }),
    initiative:()=>({status:"unavailable",reason:"S02_RECEIPT_API_NOT_INSTALLED"}),
  });
  const envelope=await makeOwnerEnvelope(pair,"query_encounter");
  const response=await owner.handler(envelope);
  const body=await response.json();
  if(response.status!==200 || body.status!=="found" ||
     body.initiative_status?.status!=="unavailable" ||
     body.initiative_status?.reason!=="S02_RECEIPT_API_NOT_INSTALLED") {
    throw new Error("Missing S-02 read API hid an existing encounter: "+JSON.stringify(body));
  }
});

Deno.test("GM Game Runtime returns a signed read-only active encounter projection", async () => {
  const pair = await makeSigningPair();
  const activeEncounter = {
    encounter_id: ENCOUNTER_ID,
    status: "collecting_initiative",
    revision: 1,
    roster_snapshot: {
      players: [{ actor_id: "a1000000-0000-4000-8000-000000000001", display_name: "Raziel", actor_type: "player" }],
      npcs: [],
      source: "dnd_players.id",
    },
    source_scene_revision: null,
    created_by: USER_ID,
    created_at: "2026-12-26T10:00:00Z",
    updated_at: "2026-12-26T10:00:00Z",
  };
  const owner = await makeOwnerHandler(pair.publicJwk, {
    active: (args) => ({
      contract_version: "GM_OWNER_RESULT_V1",
      status: "found",
      room_id: args.p_room_id,
      world_id: args.p_world_id,
      campaign_id: args.p_campaign_id,
      encounter: activeEncounter,
    }),
  });

  const fetch: typeof globalThis.fetch = async (input, init) => {
    const url = String(input);
    if (url.endsWith("/auth/v1/user")) {
      return json({ id: USER_ID, is_anonymous: false });
    }
    if (url.endsWith("/rest/v1/rpc/dnd_get_gm_player_roster_v1")) {
      return json({
        room_id: ROOM_ID,
        players: [{ id: "a1000000-0000-4000-8000-000000000001", display_name: "Raziel" }],
      });
    }
    if (url.endsWith("/rest/v1/rpc/gm_v5_get_room_scope_v1")) {
      return json({ status:"found",room_id:ROOM_ID,world_id:WORLD_ID,campaign_id:CAMPAIGN_ID });
    }
    if (url.endsWith("/rest/v1/rpc/gm_v5_get_runtime_verification_key_v1")) {
      return json({
        status: "active",
        key_id: "runtime-key-01",
        algorithm: "ES256",
        public_jwk: pair.publicJwk,
        not_before_ms: NOW - 60_000,
        not_after_ms: null,
      });
    }
    if (url.endsWith("/functions/v1/gm-v5-combat-owner")) {
      return await owner.handler(new Request(url,{
        method:init?.method,
        headers:init?.headers,
        body:init?.body,
      }));
    }
    throw new Error("Active read-only query must not create a root operation or write: " + url);
  };

  const handler = createRuntimeHandler({
    env: runtimeEnv(pair.privateJwk),
    fetch,
    now: () => NOW,
    randomUUID: () => "b0000000-0000-4000-8000-000000000001",
  });
  const response = await handler(new Request("https://edge.example/functions/v1/gm-v5-runtime",{
    method:"POST",
    headers:{
      Origin:"https://game.example",
      Authorization:"Bearer permanent-user-token",
      "Content-Type":"application/json",
    },
    body:JSON.stringify({
      protocol:"GM_GAME_COMMAND_V1",
      action:"query_active_encounter",
      request_id:REQUEST_ID,
      operation_id:OPERATION_ID,
      room_auth:{room_code:"ROOM01",gm_key:"g".repeat(32)},
    }),
  }));
  const body = await response.json();
  if(response.status!==200 || body.status!=="found" ||
     body.encounter?.encounter_id!==ENCOUNTER_ID ||
     body.encounter?.status!=="collecting_initiative" ||
     body.encounter?.roster_snapshot?.players?.[0]?.display_name!=="Raziel") {
    throw new Error("Runtime active encounter projection was invalid: "+JSON.stringify(body));
  }
  const activeCalls = owner.calls.filter((call) => call.name === "get_active_encounter");
  const initiativeCalls = owner.calls.filter((call) => call.name === "s02_initiative_receipts");
  if(activeCalls.length!==1 || initiativeCalls.length!==1 ||
     activeCalls[0].args.p_room_id!==ROOM_ID ||
     initiativeCalls[0].args.p_room_id!==ROOM_ID ||
     body.owner_result?.initiative_status?.status!=="not_ready") {
    throw new Error("Active encounter read did not use both dedicated read-only Owner projections.");
  }
});


Deno.test("Player initiative ties require player agreement; they are never auto-ordered", async () => {
  const pair = await makeSigningPair();
  const initiative = {
    status:"ready",
    expected_count:2,
    received_count:2,
    expected_member_ids:[
      "a1000000-0000-4000-8000-000000000001",
      "a1000000-0000-4000-8000-000000000002",
    ],
    missing_member_ids:[],
    results:[
      {
        member_id:"a1000000-0000-4000-8000-000000000001",
        initiative_total:12,natural:10,dex_modifier:2,dex_score:14,
        receipt_id:"a2000000-0000-4000-8000-000000000001",
      },
      {
        member_id:"a1000000-0000-4000-8000-000000000002",
        initiative_total:12,natural:10,dex_modifier:2,dex_score:14,
        receipt_id:"a2000000-0000-4000-8000-000000000002",
      },
    ],
  };
  const owner=await makeOwnerHandler(pair.publicJwk,{
    active:args=>({
      contract_version:"GM_OWNER_RESULT_V1",status:"found",
      room_id:args.p_room_id,world_id:args.p_world_id,campaign_id:args.p_campaign_id,
      encounter:{
        encounter_id:ENCOUNTER_ID,status:"collecting_initiative",revision:1,
        roster_snapshot:{
          players:[
            {actor_id:"a1000000-0000-4000-8000-000000000001",display_name:"Raziel"},
            {actor_id:"a1000000-0000-4000-8000-000000000002",display_name:"Nero"},
          ],
          npcs:[],
        },
      },
    }),
    initiative:()=>initiative,
  });
  const envelope=await makeOwnerEnvelope(pair,"query_encounter");
  const response=await owner.handler(envelope);
  const body=await response.json();
  if(response.status!==200 ||
     body.initiative_status?.status!=="ready" ||
     body.initiative_status?.resolution_status!=="players_choose_order" ||
     body.initiative_status?.tie_groups?.length!==1 ||
     body.initiative_status?.order_preview?.[0]?.rank!==1 ||
     body.initiative_status?.order_preview?.[1]?.rank!==1) {
    throw new Error("Tied player initiative was not left for player agreement: "+JSON.stringify(body));
  }
});

Deno.test("Higher Dexterity breaks an initiative-total tie before any order confirmation", async () => {
  const pair = await makeSigningPair();
  const initiative = {
    status:"ready",
    expected_count:2,
    received_count:2,
    expected_member_ids:[
      "a1000000-0000-4000-8000-000000000001",
      "a1000000-0000-4000-8000-000000000002",
    ],
    missing_member_ids:[],
    results:[
      {
        member_id:"a1000000-0000-4000-8000-000000000001",
        initiative_total:12,natural:10,dex_modifier:2,dex_score:14,
        receipt_id:"a2000000-0000-4000-8000-000000000001",
      },
      {
        member_id:"a1000000-0000-4000-8000-000000000002",
        initiative_total:12,natural:8,dex_modifier:4,dex_score:18,
        receipt_id:"a2000000-0000-4000-8000-000000000002",
      },
    ],
  };
  const owner=await makeOwnerHandler(pair.publicJwk,{
    active:args=>({
      contract_version:"GM_OWNER_RESULT_V1",status:"found",
      room_id:args.p_room_id,world_id:args.p_world_id,campaign_id:args.p_campaign_id,
      encounter:{
        encounter_id:ENCOUNTER_ID,status:"collecting_initiative",revision:1,
        roster_snapshot:{
          players:[
            {actor_id:"a1000000-0000-4000-8000-000000000001",display_name:"Raziel"},
            {actor_id:"a1000000-0000-4000-8000-000000000002",display_name:"Nero"},
          ],
          npcs:[],
        },
      },
    }),
    initiative:()=>initiative,
  });
  const response=await owner.handler(await makeOwnerEnvelope(pair,"query_encounter"));
  const body=await response.json();
  const preview=body.initiative_status?.order_preview;
  if(response.status!==200 ||
     body.initiative_status?.resolution_status!=="ready_for_gm_confirmation" ||
     body.initiative_status?.tie_groups?.length!==0 ||
     preview?.[0]?.member_id!=="a1000000-0000-4000-8000-000000000002" ||
     preview?.[0]?.rank!==1 ||
     preview?.[1]?.member_id!=="a1000000-0000-4000-8000-000000000001" ||
     preview?.[1]?.rank!==2) {
    throw new Error("Higher Dexterity did not break equal initiative totals: "+JSON.stringify(body));
  }
});

Deno.test("Combat Owner rejects an initiative total that is not natural d20 plus Dexterity modifier", async () => {
  const pair = await makeSigningPair();
  const initiative = {
    status:"ready",
    expected_count:2,
    received_count:2,
    expected_member_ids:[
      "a1000000-0000-4000-8000-000000000001",
      "a1000000-0000-4000-8000-000000000002",
    ],
    missing_member_ids:[],
    results:[
      {
        member_id:"a1000000-0000-4000-8000-000000000001",
        initiative_total:19,natural:10,dex_modifier:2,dex_score:14,
        receipt_id:"a2000000-0000-4000-8000-000000000001",
      },
      {
        member_id:"a1000000-0000-4000-8000-000000000002",
        initiative_total:12,natural:8,dex_modifier:4,dex_score:18,
        receipt_id:"a2000000-0000-4000-8000-000000000002",
      },
    ],
  };
  const owner=await makeOwnerHandler(pair.publicJwk,{
    active:args=>({
      contract_version:"GM_OWNER_RESULT_V1",status:"found",
      room_id:args.p_room_id,world_id:args.p_world_id,campaign_id:args.p_campaign_id,
      encounter:{
        encounter_id:ENCOUNTER_ID,status:"collecting_initiative",revision:1,
        roster_snapshot:{
          players:[
            {actor_id:"a1000000-0000-4000-8000-000000000001",display_name:"Raziel"},
            {actor_id:"a1000000-0000-4000-8000-000000000002",display_name:"Nero"},
          ],
          npcs:[],
        },
      },
    }),
    initiative:()=>initiative,
  });
  const response=await owner.handler(await makeOwnerEnvelope(pair,"query_encounter"));
  const body=await response.json();
  if(response.status!==200 ||
     body.initiative_status?.status!=="rejected" ||
     body.initiative_status?.error_code!=="INITIATIVE_RECEIPT_FIELDS_INVALID" ||
     body.initiative_status?.order_preview) {
    throw new Error("Invalid S-02 initiative total was accepted: "+JSON.stringify(body));
  }
});


Deno.test("Player S-02 initiative cannot stand in for GM-controlled NPC initiative", async () => {
  const pair = await makeSigningPair();
  const initiative = {
    status:"ready",
    expected_count:2,
    received_count:2,
    expected_member_ids:[
      "a1000000-0000-4000-8000-000000000001",
      "a1000000-0000-4000-8000-000000000002",
    ],
    missing_member_ids:[],
    results:[
      {
        member_id:"a1000000-0000-4000-8000-000000000001",
        initiative_total:15,natural:13,dex_modifier:2,dex_score:14,
        receipt_id:"a2000000-0000-4000-8000-000000000001",
      },
      {
        member_id:"a1000000-0000-4000-8000-000000000002",
        initiative_total:15,natural:13,dex_modifier:2,dex_score:14,
        receipt_id:"a2000000-0000-4000-8000-000000000002",
      },
    ],
  };
  const owner=await makeOwnerHandler(pair.publicJwk,{
    active:args=>({
      contract_version:"GM_OWNER_RESULT_V1",
      status:"found",
      room_id:args.p_room_id,
      world_id:args.p_world_id,
      campaign_id:args.p_campaign_id,
      encounter:{
        encounter_id:ENCOUNTER_ID,
        status:"collecting_initiative",
        revision:1,
        roster_snapshot:{
          players:[
            {actor_id:"a1000000-0000-4000-8000-000000000001",display_name:"Raziel"},
            {actor_id:"a1000000-0000-4000-8000-000000000002",display_name:"Nero"},
          ],
          npcs:[
            {actor_id:"npc:goblin-scout",display_name:"Goblin Scout",actor_type:"npc"},
          ],
          source:"dnd_players.id+narrative_session_state.active_scene_npc_ids",
          source_npc_selection_updated_at:"2026-12-26T10:00:00Z",
          source_memory_revision:42,
        },
      },
    }),
    initiative:()=>initiative,
  });
  const response=await owner.handler(await makeOwnerEnvelope(pair,"query_encounter"));
  const body=await response.json();
  const result=body.initiative_status;
  if(response.status!==200 ||
     result?.status!=="ready" ||
     result?.resolution_status!=="awaiting_gm_npc_initiative" ||
     result?.player_resolution_status!=="players_choose_order" ||
     result?.tie_groups?.length!==1 ||
     result?.npc_initiative_status?.status!=="awaiting_gm_initiative" ||
     result?.npc_initiative_status?.expected_count!==1 ||
     result?.npc_initiative_status?.pending_actor_ids?.[0]!=="npc:goblin-scout" ||
     result?.order_preview?.length!==2) {
    throw new Error("Player tie and GM NPC initiative states were not kept independent: "+JSON.stringify(body));
  }
});

Deno.test("Combat Owner rejects malformed or duplicate NPC identities in persisted encounter snapshots", async () => {
  const pair = await makeSigningPair();
  const initiative = {
    status:"ready",
    expected_count:1,
    received_count:1,
    expected_member_ids:["a1000000-0000-4000-8000-000000000001"],
    missing_member_ids:[],
    results:[{
      member_id:"a1000000-0000-4000-8000-000000000001",
      initiative_total:12,natural:10,dex_modifier:2,dex_score:14,
      receipt_id:"a2000000-0000-4000-8000-000000000001",
    }],
  };
  const owner=await makeOwnerHandler(pair.publicJwk,{
    active:args=>({
      contract_version:"GM_OWNER_RESULT_V1",status:"found",
      room_id:args.p_room_id,world_id:args.p_world_id,campaign_id:args.p_campaign_id,
      encounter:{
        encounter_id:ENCOUNTER_ID,status:"collecting_initiative",revision:1,
        roster_snapshot:{
          players:[{actor_id:"a1000000-0000-4000-8000-000000000001",display_name:"Raziel"}],
          npcs:[
            {actor_id:"npc:goblin-scout",display_name:"Scout"},
            {actor_id:"npc:goblin-scout",display_name:"Duplicate"},
          ],
        },
      },
    }),
    initiative:()=>initiative,
  });
  const response=await owner.handler(await makeOwnerEnvelope(pair,"query_encounter"));
  const body=await response.json();
  if(response.status!==200 ||
     body.initiative_status?.status!=="rejected" ||
     body.initiative_status?.error_code!=="ENCOUNTER_NPC_ROSTER_INVALID" ||
     body.initiative_status?.order_preview) {
    throw new Error("Malformed persisted NPC roster was allowed into initiative: "+JSON.stringify(body));
  }
});


Deno.test("Combat Owner connects GM-approved A16.16 NPC profile, S-02 NPC d20 receipt and player receipts into one atomic initiative commit", async () => {
  const pair = await makeSigningPair();
  const npcId = "npc:goblin-scout";
  const npcReceiptId = "a2000000-0000-4000-8000-000000000001";
  const playerReceiptId = "a2000000-0000-4000-8000-000000000002";
  let npcReadCount = 0;
  const npcProfile = {
    actorId:npcId,
    name:"Goblin İzci",
    entityKind:"monster",
    statBlock:{
      size:"small",
      creatureType:"humanoid (goblinoid)",
      armorClass:15,
      hitPoints:{current:7,maximum:7,temporary:0},
      hitDice:"2d6",
      abilityScores:{str:8,dex:14,con:10,int:10,wis:8,cha:8},
      savingThrowBonuses:{},
      skillBonuses:{stealth:6},
      proficiencyBonus:2,
      speed:{walk:30},
      senses:{darkvision:60},
      challengeRating:"1/4",
      passivePerception:9,
      traits:[],
      actions:[],
    },
  };
  const initiativeState = {
    status:"active",round:1,turn_index:0,
    current_actor_id:npcId,
    order:[
      {actor_id:npcId,actor_type:"npc",display_name:"Goblin İzci",natural:17,dex_score:14,dex_modifier:2,initiative_total:19,receipt_id:npcReceiptId},
      {actor_id:"a1000000-0000-4000-8000-000000000001",actor_type:"player",display_name:"Raziel",natural:10,dex_score:18,dex_modifier:4,initiative_total:14,receipt_id:playerReceiptId},
    ],
  };
  const owner=await makeOwnerHandler(pair.publicJwk,{
    active:args=>({
      contract_version:"GM_OWNER_RESULT_V1",
      status:"found",
      room_id:args.p_room_id,
      world_id:args.p_world_id,
      campaign_id:args.p_campaign_id,
      encounter:{
        encounter_id:ENCOUNTER_ID,
        room_id:ROOM_ID,
        created_by:USER_ID,
        status:"collecting_initiative",
        revision:1,
        roster_snapshot:{
          players:[{actor_id:"a1000000-0000-4000-8000-000000000001",display_name:"Raziel"}],
          npcs:[{actor_id:npcId,display_name:"Goblin İzci",actor_type:"npc"}],
        },
      },
    }),
    initiative:()=>({
      status:"ready",expected_count:1,received_count:1,
      expected_member_ids:["a1000000-0000-4000-8000-000000000001"],
      missing_member_ids:[],
      results:[{
        member_id:"a1000000-0000-4000-8000-000000000001",
        initiative_total:14,natural:10,dex_score:18,dex_modifier:4,
        receipt_id:playerReceiptId,
      }],
    }),
    npcRead:()=> {
      npcReadCount+=1;
      return npcReadCount===1
        ? {status:"pending",expected_count:1,received_count:0,
            missing_actor_ids:[npcId],results:[]}
        : {status:"ready",expected_count:1,received_count:1,
            missing_actor_ids:[],results:[{
              actor_id:npcId,receipt_id:npcReceiptId,
              dex_score:14,dex_modifier:2,natural:17,initiative_total:19,
            }]};
    },
    profileRevision:args=>({status:"ready",actor_id:args.p_actor_id,next_revision:1}),
    profileSave:args=>{
      const profile=args.p_profile as Record<string,unknown>;
      const approval=profile.approval as Record<string,unknown>;
      const statBlock=profile.statBlock as Record<string,unknown>;
      const scores=statBlock.abilityScores as Record<string,unknown>;
      return {
        status:approval.approvedBy===USER_ID &&
          approval.status==="approved" && scores.dex===14 ? "committed" : "rejected",
      };
    },
    npcRoll:args=>({
      status:args.p_actor_id===npcId && args.p_profile_revision===1 &&
        args.p_encounter_revision===1 ? "ready" : "rejected",
    }),
    initiativeCommit:args=>{
      const order=Array.isArray(args.p_order)
        ? args.p_order as Array<Record<string,unknown>>
        : [];
      return {
        status:order.length===2 &&
          order[0]?.actor_id===npcId &&
          order[0]?.initiative_total===19
            ? "committed" : "rejected",
        result_id:RESULT_ID,
        resulting_revision:2,
        initiative_state:initiativeState,
        receipt:{initiative_state:initiativeState},
      };
    },
  });
  const runtime=createRuntimeHandler({
    env:runtimeEnv(pair.privateJwk),
    now:()=>NOW,
    randomUUID:()=>"b0000000-0000-4000-8000-000000000001",
    fetch:async(input,init)=>{
      const url=String(input);
      if(url.endsWith("/auth/v1/user")) {
        return json({id:USER_ID,is_anonymous:false});
      }
      if(url.endsWith("/rest/v1/rpc/dnd_get_gm_player_roster_v1")) {
        return json({
          room_id:ROOM_ID,
          players:[{id:"a1000000-0000-4000-8000-000000000001",display_name:"Raziel"}],
        });
      }
      if(url.endsWith("/rest/v1/rpc/gm_v5_get_room_scope_v1")) {
        return json({room_id:ROOM_ID,world_id:WORLD_ID,campaign_id:CAMPAIGN_ID});
      }
      if(url.endsWith("/rest/v1/rpc/gm_v5_get_runtime_verification_key_v1")) {
        return json({
          status:"active",key_id:"runtime-key-01",algorithm:"ES256",
          public_jwk:pair.publicJwk,not_before_ms:NOW-60_000,not_after_ms:null,
        });
      }
      if(url.endsWith("/functions/v1/gm-v5-combat-owner")) {
        return await owner.handler(new Request(url,{
          method:init?.method,
          headers:init?.headers,
          body:init?.body,
        }));
      }
      throw new Error("Unexpected Runtime initiative dependency: "+url);
    },
  });
  const response=await runtime(new Request("https://edge.example/functions/v1/gm-v5-runtime",{
    method:"POST",
    headers:{
      Origin:"https://game.example",
      Authorization:"Bearer permanent-user-token",
      "Content-Type":"application/json",
    },
    body:JSON.stringify({
      protocol:"GM_GAME_COMMAND_V1",
      action:"resolve_initiative",
      request_id:REQUEST_ID,
      operation_id:OPERATION_ID,
      idempotency_key:"initiative:"+ROOM_ID+":"+OPERATION_ID,
      payload:{npc_profiles:[npcProfile]},
      room_auth:{room_code:"ROOM01",gm_key:"g".repeat(32)},
    }),
  }));
  const body=await response.json();
  if(response.status!==200 || body.status!=="committed" ||
     body.initiative_status?.resolution_status!=="active" ||
     body.initiative_status?.initiative_state?.order?.length!==2) {
    throw new Error("GM initiative did not reach atomic combined commit: "+JSON.stringify(body));
  }
  const names=owner.calls.map(call=>call.name);
  for(const expected of [
    "npc_profile_revision","npc_profile_save","s02_npc_roll",
    "s02_npc_initiative_receipts","s02_initiative_receipts","initiative_commit",
  ]) {
    if(!names.includes(expected)) throw new Error("Missing initiative integration dependency: "+expected+" / "+names.join(","));
  }
  const committed=owner.calls.find(call=>call.name==="initiative_commit");
  if((committed?.args.p_order as Array<Record<string,unknown>>)?.length!==2) {
    throw new Error("Combat Owner did not pass the complete verified player/NPC roster to atomic commit");
  }
});


Deno.test("Anonymous S-02 player sends a signed narrative turn through Runtime without receiving GM credentials", async () => {
  const pair = await makeSigningPair();
  const memberId = "a1000000-0000-4000-8000-000000000001";
  const userMessage = "  Raziel, tüccarın bakır jetonunu soruyor.  ";
  const stableMessage = userMessage.trim();
  const commandRequestId = "61000000-0000-4000-8000-000000000001";
  const operationId = "62000000-0000-4000-8000-000000000001";
  const playerToken = "anonymous-player-access-token";
  const calls: Array<{ url: string; init: RequestInit; body: Record<string, unknown> | null }> = [];
  let orchestratorCalls = 0;

  const envBase = runtimeEnv(pair.privateJwk);
  const env = (name: string) => name === "GM_V5_NARRATIVE_BRIDGE_ENABLED"
    ? "true"
    : envBase(name);

  const runtime = createRuntimeHandler({
    env,
    now: () => NOW,
    randomUUID: () => "63000000-0000-4000-8000-000000000001",
    fetch: async (input, init) => {
      const url = String(input);
      const body = init?.body ? JSON.parse(String(init.body)) as Record<string, unknown> : null;
      calls.push({ url, init: init ?? {}, body });

      if (url.endsWith("/auth/v1/user")) {
        if (init?.headers && (init.headers as Record<string, string>).Authorization !== "Bearer " + playerToken) {
          throw new Error("Runtime did not use the player's own Supabase session");
        }
        return json({ id: USER_ID, is_anonymous: true });
      }
      if (url.endsWith("/rest/v1/rpc/s02_get_runtime_membership_v1")) {
        if ((init?.headers as Record<string, string>)?.Authorization !== "Bearer " + playerToken ||
            (body?.p_code !== "ROOM01")) {
          return json({ status: "not_a_room_member" }, 403);
        }
        return json({
          room_id: ROOM_ID,
          room_code: "ROOM01",
          member_id: memberId,
          role: "player",
        });
      }
      if (url.endsWith("/rest/v1/rpc/gm_v5_get_runtime_verification_key_v1")) {
        return json({
          status: "active",
          key_id: "runtime-key-01",
          algorithm: "ES256",
          public_jwk: pair.publicJwk,
          not_before_ms: NOW - 60_000,
          not_after_ms: null,
        });
      }
      if (url.endsWith("/functions/v1/gm-orchestrator")) {
        orchestratorCalls += 1;
        const headers = new Headers(init?.headers);
        if (headers.has("authorization") || headers.get("apikey") !== serviceApiKey) {
          throw new Error("Runtime did not call the Orchestrator with apikey-only server authentication");
        }
        if (body?.protocol !== "GM_NARRATIVE_BRIDGE_V1" ||
            body?.user_id !== USER_ID ||
            body?.member_id !== memberId ||
            body?.user_message !== stableMessage ||
            body?.operation_id !== operationId ||
            body?.request_id !== commandRequestId ||
            "gm_key" in body ||
            JSON.stringify(body).includes("fixture-gm-key")) {
          throw new Error("Runtime narrative bridge body included invalid or privileged fields");
        }

        const identity = {
          request_id: commandRequestId,
          operation_id: operationId,
          room_code: "ROOM01",
          room_id: ROOM_ID,
          user_id: USER_ID,
          member_id: memberId,
          user_message: stableMessage,
          npc_ids: ["npc:deneme-tuccari"],
        };
        const scopeDigest = await narrativeBridgeScopeDigest(identity);
        const requestDigest = await narrativeBridgeRequestDigest(identity);
        const claims = await verifyRuntimeAttestation(
          body.attestation as Awaited<ReturnType<typeof signRuntimeAttestation>>,
          [{
            keyId: "runtime-key-01",
            algorithm: "ES256",
            status: "active",
            publicJwk: pair.publicJwk,
            notBeforeMs: NOW - 60_000,
            notAfterMs: null,
          }],
          narrativeBridgeExpectation(identity, scopeDigest, requestDigest, "narrative.turn"),
          { nowMs: NOW },
        );
        if (claims.iss !== "gm-v5-runtime" ||
            claims.sub !== "user:" + USER_ID ||
            claims.actor_id !== "player:" + memberId ||
            claims.aud !== NARRATIVE_BRIDGE_AUDIENCE ||
            claims.command_type !== NARRATIVE_BRIDGE_COMMAND_TYPE ||
            claims.policy_version !== NARRATIVE_BRIDGE_POLICY_VERSION ||
            JSON.stringify(claims.capabilities) !== JSON.stringify([...NARRATIVE_BRIDGE_CAPABILITIES])) {
          throw new Error("Runtime narrative attestation claims did not preserve the S-02 player scope");
        }
        return json({
          protocol: "GM_ORCHESTRATOR_V1",
          ok: true,
          request_id: commandRequestId,
          text: "Tüccar bakır jetonu görünce bir an susar.",
          write_result: {
            ok: true,
            mechanical_status: "applied",
            narrative_status: "applied",
            request_id: commandRequestId,
          },
          context: { scene: "Külkapanı Hanı" },
          usage: { input_tokens: 100, output_tokens: 30, thought_tokens: 0, total_tokens: 130 },
          provider_state: "stateless",
        });
      }
      throw new Error("Unexpected Runtime narrative bridge dependency: " + url);
    },
  });

  const response = await runtime(new Request("https://edge.example/functions/v1/gm-v5-runtime", {
    method: "POST",
    headers: {
      Origin: "https://game.example",
      Authorization: "Bearer " + playerToken,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      protocol: "GM_GAME_COMMAND_V1",
      action: "narrative.turn",
      request_id: commandRequestId,
      operation_id: operationId,
      idempotency_key: "narrative:ROOM01:" + operationId,
      command_type: "narrative.turn",
      room_auth: { room_code: "room01" },
      payload: { user_message: userMessage, npc_ids: ["npc:deneme-tuccari"] },
    }),
  }));
  const result = await response.json();
  if (response.status !== 200 || result.status !== "committed" ||
      result.protocol !== "GM_GAME_RESULT_V1" ||
      result.narrative !== "Tüccar bakır jetonu görünce bir an susar." ||
      result.member_id !== memberId ||
      orchestratorCalls !== 1) {
    throw new Error("Anonymous S-02 narrative turn did not commit through Runtime: " + JSON.stringify(result));
  }
  const membershipCall = calls.find((call) => call.url.endsWith("/s02_get_runtime_membership_v1"));
  if (!membershipCall ||
      (membershipCall.init.headers as Record<string, string>).Authorization !== "Bearer " + playerToken) {
    throw new Error("S-02 membership was not checked with the player's own JWT");
  }
});

Deno.test("An anonymous S-02 player without a room binding cannot invoke the Orchestrator", async () => {
  const pair = await makeSigningPair();
  const envBase = runtimeEnv(pair.privateJwk);
  const env = (name: string) => name === "GM_V5_NARRATIVE_BRIDGE_ENABLED" ? "true" : envBase(name);
  let orchestratorCalls = 0;
  const runtime = createRuntimeHandler({
    env,
    now: () => NOW,
    fetch: async (input) => {
      const url = String(input);
      if (url.endsWith("/auth/v1/user")) return json({ id: USER_ID, is_anonymous: true });
      if (url.endsWith("/rest/v1/rpc/s02_get_runtime_membership_v1")) {
        return json({ status: "not_a_room_member" }, 403);
      }
      if (url.endsWith("/functions/v1/gm-orchestrator")) {
        orchestratorCalls += 1;
        return json({ protocol: "GM_ORCHESTRATOR_V1", ok: true }, 200);
      }
      throw new Error("Unexpected Runtime dependency: " + url);
    },
  });
  const response = await runtime(new Request("https://edge.example/functions/v1/gm-v5-runtime", {
    method: "POST",
    headers: {
      Origin: "https://game.example",
      Authorization: "Bearer player-without-binding",
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      protocol: "GM_GAME_COMMAND_V1",
      action: "narrative.turn",
      request_id: "64000000-0000-4000-8000-000000000001",
      operation_id: "65000000-0000-4000-8000-000000000001",
      idempotency_key: "narrative:ROOM01:65000000-0000-4000-8000-000000000001",
      command_type: "narrative.turn",
      room_auth: { room_code: "ROOM01" },
      payload: { user_message: "Merhaba" },
    }),
  }));
  const body = await response.json();
  if (response.status < 400 || orchestratorCalls !== 0 ||
      body.protocol !== "GM_GAME_RESULT_V1") {
    throw new Error("Unbound anonymous user reached GM Orchestrator: " + JSON.stringify(body));
  }
});


Deno.test("actual Runtime + Orchestrator + Gemini + V4/NE narrative integration commits one operation-scoped receipt", async () => {
  const pair = await makeSigningPair();
  const memberId = "a2000000-0000-4000-8000-000000000001";
  const secondMemberId = "a2000000-0000-4000-8000-000000000002";
  const commandRequestId = "a3000000-0000-4000-8000-000000000001";
  const operationId = "a4000000-0000-4000-8000-000000000001";
  const chatMessage = "Raziel tüccarın bakır jetonunu soruyor.";
  const committedNarrative = "Tüccar bakır jetonu avucunda çevirir. Hanın gürültüsü bir anlığına uzaklaşır. Tüccarın işaretin anlamını mı, yoksa jetonun geldiği yeri mi açıklamasını istersiniz?";
  const playerToken = "anonymous-player-access-token-for-full-integration";
  const gmKey = "server-only-room-gm-key-never-for-player-or-model";
  const roomContext = {
    status: "ok",
    room_id: ROOM_ID,
    room_code: "ROOM01",
    user_id: USER_ID,
    member_id: memberId,
    gm_key: gmKey,
    turn_no: 7,
  };
  const publicMemory = {
    version: 1,
    revision: 3,
    last_checkpoint_turn: 0,
    last_checkpoint_revision: 0,
    checkpoint: null,
    campaign: "Razielin İntikamı",
    scene: "Külkapanı Hanı",
    game_time_seconds: 0,
    combat_clock_round: 0,
    npcs: [],
    quests: [],
    clues: [],
    decisions: [],
    open_threads: [],
    character_facts: [],
    combat: null,
  };
  const v4Submission = {
    narrative: committedNarrative,
    action_resolution: [{
      player_id: memberId,
      action_summary: "Raziel tüccara bakır jetonun ne olduğunu sorar",
      result_kind: "no_roll",
      check_mode: "individual",
      marker: "",
      rationale: "Bu basit bir bilgi sorusu; tek başına başarısızlık riski veya mekanik engel yok.",
    }],
    scene_bridge: {
      current_stage: "Tüccarın bakır jetonu tanımlaması",
      resolved_beat: "Tüccar jetonu inceledi ve üzerindeki işarete dikkat çekti.",
      transition: "await_player",
      next_step: "Oyuncular işaretin anlamını veya jetonun geldiği yeri tüccara sorabilir.",
      player_hook: "Tüccarın işaretin anlamını mı, yoksa jetonun geldiği yeri mi açıklamasını istersiniz?",
      active_hook: "Tüccarın bakır jetondaki işaretin anlamı ve kökeni araştırılacak.",
      pending_markers: [],
      resolved_hooks: [],
    },
    memory_patch: {
      set: { scene: "Külkapanı Hanı — tüccar bakır jetonu inceliyor." },
      upsert: { npcs: [], quests: [], clues: [], decisions: [], open_threads: [] },
      remove: { npcs: [], quests: [], clues: [], decisions: [], open_threads: [] },
    },
    atlas_updates: [],
    journal_updates: [],
    inventory_ops: [],
    currency_ops: [],
  };
  const interactionReplies: Record<string, unknown>[] = [
    {
      status: "requires_action",
      steps: [
        { type: "thought", signature: "OPAQUE_GEMINI_STEP_SIGNATURE" },
        {
          type: "function_call",
          id: "call-v4-write-01",
          name: "submit_gm_update_v4",
          arguments: v4Submission,
          status: "waiting",
        },
      ],
      usage: { total_input_tokens: 240, total_output_tokens: 80, total_thought_tokens: 16, total_tokens: 336 },
    },
    {
      status: "completed",
      steps: [{
        type: "model_output",
        status: "done",
        content: [{ type: "text", text: "Sahne kaydedildi; anlatı sonucu V4 makbuzundan alınmalıdır." }],
      }],
      usage: { total_input_tokens: 300, total_output_tokens: 48, total_thought_tokens: 8, total_tokens: 356 },
    },
  ];
  const interactionRequests: Record<string, unknown>[] = [];
  const orchestratorCalls: Array<{ url: string; authorization: string; apiKey: string; body: Record<string, unknown> }> = [];
  const rpcCalls: Array<{ name: string; args: Record<string, unknown>; authorization: string; apiKey: string }> = [];
  let v4ApplyCount = 0;
  let shadowCount = 0;

  const orchestratorEnvValues: Record<string, string> = {
    SUPABASE_URL: "https://project.example.supabase.co",
    SUPABASE_ANON_KEY: "public-test-key",
    SUPABASE_SERVICE_ROLE_KEY: serviceApiKey,
    GEMINI_API_KEY: "TEST_GEMINI_SECRET",
    GEMINI_MODEL: "gemini-3.1-flash-lite",
    GM_V4_WRITE_ENABLED: "true",
    GM_V5_NARRATIVE_BRIDGE_ENABLED: "true",
    GM_CONTEXT_ALLOWED_ORIGINS: "https://game.example",
  };
  const orchestrator = createOrchestratorHandler({
    env: (name) => orchestratorEnvValues[name],
    now: () => NOW,
    uuid: () => "a5000000-0000-4000-8000-000000000001",
    timeoutMs: 5_000,
    fetch: async (input, init = {}) => {
      const url = String(input);
      const headers = new Headers(init.headers);
      const authorization = headers.get("authorization") ?? "";
      const rawBody = typeof init.body === "string" ? init.body : "";
      const body = rawBody ? JSON.parse(rawBody) as Record<string, unknown> : {};
      if (url.endsWith("/functions/v1/gm-context")) {
        if ((authorization !== "" || headers.get("apikey") !== serviceApiKey)) {
          throw new Error("Orchestrator did not use apikey-only service authentication for GM Context");
        }
        if (body.protocol !== "GM_CONTEXT_RUNTIME_V1" ||
            body.user_id !== USER_ID ||
            body.member_id !== memberId ||
            body.operation_id !== operationId ||
            body.room_code !== "ROOM01" ||
            "gm_key" in body ||
            JSON.stringify(body).includes(gmKey)) {
          throw new Error("Orchestrator sent an invalid or privileged Runtime Context envelope");
        }
        return json({
          protocol: "GM_CONTEXT_V1",
          bundle: {
            active_state: { scene: "Külkapanı Hanı", campaign: "Razielin İntikamı" },
          },
          manifest: { included: ["scene", "campaign"], excluded: ["private_npc_agendas"] },
          warnings: [],
          tool_execution: [],
          metrics: { duration_ms: 4 },
        });
      }
      if (url.includes("/rest/v1/rpc/")) {
        const name = url.split("/rest/v1/rpc/")[1];
        rpcCalls.push({ name, args: body, authorization, apiKey: headers.get("apikey") ?? "" });
        if (name === "s02_get_runtime_room_context_v1") {
          if ((authorization !== "" || headers.get("apikey") !== serviceApiKey) ||
              body.p_code !== "ROOM01" || body.p_user_id !== USER_ID) {
            throw new Error("Orchestrator requested a room context outside the Runtime identity");
          }
          return json(roomContext);
        }
        if (name === "gm_v5_get_runtime_verification_key_v1") {
          return json({
            status: "active",
            key_id: "runtime-key-01",
            algorithm: "ES256",
            public_jwk: pair.publicJwk,
            not_before_ms: NOW - 60_000,
            not_after_ms: null,
          });
        }
        if (name === "dnd_get_gm_update_v4_receipt_status_v1") {
          return json({ found: false });
        }
        if (name === "dnd_get_gm_player_roster_v1") {
          return json({
            room_id: ROOM_ID,
            players: [
              { id: memberId, display_name: "Raziel" },
              { id: secondMemberId, display_name: "Nero" },
            ],
          });
        }
        if (name === "dnd_get_gm_pending_roll_outcomes_v1") {
          if ((authorization !== "" || headers.get("apikey") !== serviceApiKey) ||
              body.p_gm_key !== gmKey || body.p_room_code !== "ROOM01" || body.p_limit !== 8) {
            throw new Error("Pending S-02 roll projection was not scoped to the authenticated GM room");
          }
          return json({ room_id: ROOM_ID, turn_no: 7, outcomes: [] });
        }
        if (name === "dnd_get_gm_memory_v1") {
          return json({
            room_id: ROOM_ID,
            turn_no: 7,
            memory_revision: 3,
            gm_memory: publicMemory,
          });
        }
        if (name === "dnd_get_narrative_context_read_v1") {
          return json({ session: { active_hooks: [] } });
        }
        if (name === "dnd_get_gm_inventory_delta_v4") {
          return json({
            batch_id: "a6000000-0000-4000-8000-000000000001",
            from_seq: 0,
            through_seq: 0,
            is_handoff_snapshot: false,
            events: [],
            event_count: 0,
          });
        }
        if (name === "dnd_record_memory_shadow_v1") {
          shadowCount += 1;
          if (body.p_request_id !== operationId) {
            throw new Error("Memory shadow did not use the V5 operation id");
          }
          return json({
            saved: true,
            status: "previewed",
            run_id: "a7000000-0000-4000-8000-000000000001",
          });
        }
        if (name === "dnd_apply_gm_update_v4") {
          v4ApplyCount += 1;
          const update = body.p_update as Record<string, unknown>;
          if (body.p_gm_key !== gmKey ||
              update.request_id !== operationId ||
              update.inventory_mode !== "standard" ||
              update.turn !== 7 ||
              update.base_revision !== 3 ||
              JSON.stringify(update.inventory_ops) !== "[]" ||
              JSON.stringify(update.currency_ops) !== "[]" ||
              JSON.stringify(update.engine_events) !== JSON.stringify({ combat: [], map: [] })) {
            throw new Error("V4 write payload lost its operation id or standard inventory batch boundary");
          }
          return json({
            ok: true,
            mechanical_status: "applied",
            narrative_status: "applied",
            narrative_code: null,
            mechanical_digest: "0123456789abcdef0123456789abcdef",
            narrative_digest: "abcdef0123456789abcdef0123456789",
          });
        }
        throw new Error("Unexpected Orchestrator RPC dependency: " + name);
      }
      if (url.includes("generativelanguage.googleapis.com/v1beta/interactions")) {
        if (headers.get("x-goog-api-key") !== "TEST_GEMINI_SECRET") {
          throw new Error("Gemini API credential was not attached to the provider request");
        }
        const payload = JSON.parse(rawBody) as Record<string, unknown>;
        interactionRequests.push(payload);
        if (payload.model !== "gemini-3.1-flash-lite" || payload.store !== false) {
          throw new Error("Gemini request was not stateless or did not use the configured model");
        }
        const serialized = JSON.stringify(payload);
        for (const secret of [serviceApiKey, gmKey, playerToken, "TEST_GEMINI_SECRET"]) {
          if (serialized.includes(secret)) {
            throw new Error("A server credential was included in Gemini model input");
          }
        }
        const next = interactionReplies.shift();
        if (!next) throw new Error("Unexpected additional Gemini Interaction request");
        return json(next);
      }
      throw new Error("Unexpected Orchestrator fetch target: " + url);
    },
  });

  const runtimeEnvBase = runtimeEnv(pair.privateJwk);
  const runtimeBridgeEnv = (name: string) => name === "GM_V5_NARRATIVE_BRIDGE_ENABLED"
    ? "true"
    : runtimeEnvBase(name);
  const runtime = createRuntimeHandler({
    env: runtimeBridgeEnv,
    now: () => NOW,
    randomUUID: () => "a8000000-0000-4000-8000-000000000001",
    fetch: async (input, init = {}) => {
      const url = String(input);
      const headers = new Headers(init.headers);
      if (url.endsWith("/auth/v1/user")) {
        if (headers.get("authorization") !== "Bearer " + playerToken) {
          throw new Error("Runtime authentication did not use the player's session JWT");
        }
        return json({ id: USER_ID, is_anonymous: true });
      }
      if (url.endsWith("/rest/v1/rpc/s02_get_runtime_membership_v1")) {
        if (headers.get("authorization") !== "Bearer " + playerToken) {
          throw new Error("Runtime membership lookup did not use the player's session JWT");
        }
        const requestBody = typeof init.body === "string" ? JSON.parse(init.body) : {};
        if (requestBody.p_code !== "ROOM01") return json({ status: "not_a_room_member" }, 403);
        return json({
          room_id: ROOM_ID,
          room_code: "ROOM01",
          member_id: memberId,
          role: "player",
        });
      }
      if (url.endsWith("/rest/v1/rpc/gm_v5_get_runtime_verification_key_v1")) {
        return json({
          status: "active",
          key_id: "runtime-key-01",
          algorithm: "ES256",
          public_jwk: pair.publicJwk,
          not_before_ms: NOW - 60_000,
          not_after_ms: null,
        });
      }
      if (url.endsWith("/functions/v1/gm-orchestrator")) {
        const authorization = headers.get("authorization") ?? "";
        if ((authorization !== "" || headers.get("apikey") !== serviceApiKey)) {
          throw new Error("Runtime did not authenticate the internal Orchestrator call with apikey-only service credentials");
        }
        const rawBody = typeof init.body === "string" ? init.body : "";
        const bridgeBody = JSON.parse(rawBody) as Record<string, unknown>;
        orchestratorCalls.push({ url, authorization, apiKey: headers.get("apikey") ?? "", body: bridgeBody });
        const orchestratorResponse = await orchestrator(new Request(url, {
          method: "POST",
          headers: init.headers,
          body: rawBody,
        }));
        return orchestratorResponse;
      }
      throw new Error("Unexpected Runtime fetch target: " + url);
    },
  });

  const response = await runtime(new Request("https://edge.example/functions/v1/gm-v5-runtime", {
    method: "POST",
    headers: {
      Origin: "https://game.example",
      Authorization: "Bearer " + playerToken,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      protocol: "GM_GAME_COMMAND_V1",
      action: "narrative.turn",
      request_id: commandRequestId,
      operation_id: operationId,
      idempotency_key: "narrative:ROOM01:" + operationId,
      command_type: "narrative.turn",
      room_auth: { room_code: "ROOM01" },
      payload: { user_message: chatMessage, npc_ids: [] },
    }),
  }));
  const result = await response.json();
  if (response.status !== 200 ||
      result.protocol !== "GM_GAME_RESULT_V1" ||
      result.status !== "committed" ||
      result.operation_id !== operationId ||
      result.request_id !== commandRequestId ||
      result.member_id !== memberId ||
      result.narrative !== committedNarrative ||
      result.write_result?.ok !== true ||
      result.write_result?.mechanical_status !== "applied" ||
      result.write_result?.narrative_status !== "applied" ||
      result.write_result?.request_id !== operationId) {
    throw new Error("Full Runtime → Orchestrator → Gemini → V4/NE narrative chain did not commit: " + JSON.stringify(result));
  }

  if (orchestratorCalls.length !== 1 ||
      orchestratorCalls[0].body.protocol !== "GM_NARRATIVE_BRIDGE_V1" ||
      orchestratorCalls[0].body.request_id !== commandRequestId ||
      orchestratorCalls[0].body.operation_id !== operationId ||
      "gm_key" in orchestratorCalls[0].body ||
      JSON.stringify(orchestratorCalls[0].body).includes(gmKey)) {
    throw new Error("Runtime-to-Orchestrator bridge did not preserve the signed player scope");
  }
  if (interactionRequests.length !== 2 ||
      interactionReplies.length !== 0 ||
      v4ApplyCount !== 1 ||
      shadowCount !== 1) {
    throw new Error("Expected exactly two Gemini rounds, one memory shadow and one V4/NE commit");
  }

  const receiptLookups = rpcCalls.filter((call) => call.name === "dnd_get_gm_update_v4_receipt_status_v1");
  const shadowWrite = rpcCalls.find((call) => call.name === "dnd_record_memory_shadow_v1");
  const v4Write = rpcCalls.find((call) => call.name === "dnd_apply_gm_update_v4");
  if (receiptLookups.length !== 2 ||
      receiptLookups.some((call) => call.args.p_request_id !== operationId) ||
      !shadowWrite || shadowWrite.args.p_request_id !== operationId ||
      !v4Write || (v4Write.args.p_update as Record<string, unknown>).request_id !== operationId) {
    throw new Error("V4 receipt lookup, shadow and apply did not share the same operation id");
  }
  const appliedUpdate = v4Write.args.p_update as Record<string, unknown>;
  const persistedNe = appliedUpdate.ne as Record<string, unknown>;
  const persistedHooks = persistedNe.active_hooks as string[];
  if (!Array.isArray(persistedHooks) || !persistedHooks.includes(v4Submission.scene_bridge.active_hook as string)) {
    throw new Error("Scene bridge continuity hook was not persisted into the NE V2 context");
  }

  const contextCall = rpcCalls.find((call) => call.name === "s02_get_runtime_room_context_v1");
  if (!contextCall || contextCall.authorization !== "" || contextCall.apiKey !== serviceApiKey ||
      contextCall.args.p_user_id !== USER_ID || contextCall.args.p_code !== "ROOM01") {
    throw new Error("Orchestrator did not rebind the Runtime attestation to the S-02 user and room");
  }
  console.log("PASS: player JWT → S-02 membership → Runtime signature → actual Orchestrator → Gemini tool call → V4/NE write, all sharing one operation id.");
});


function makeGmNarrativeCommand(input: {
  requestId: string;
  operationId: string;
  gmKey?: string;
  userMessage?: string;
}) {
  return {
    protocol: "GM_GAME_COMMAND_V1",
    action: "narrative.gm_turn",
    request_id: input.requestId,
    operation_id: input.operationId,
    idempotency_key: "narrative-gm:ROOM01:" + input.operationId,
    command_type: "narrative.gm_turn",
    room_auth: {
      room_code: "room01",
      gm_key: input.gmKey ?? "server-only-room-gm-key-for-runtime-test",
    },
    payload: {
      user_message: input.userMessage ?? "Oyuncular handaki tüccarla konuştu.",
      npc_ids: ["npc:deneme-tuccari"],
    },
  };
}

function makeGmNarrativeRequest(command: ReturnType<typeof makeGmNarrativeCommand>, token: string) {
  return new Request("https://edge.example/functions/v1/gm-v5-runtime", {
    method: "POST",
    headers: {
      Origin: "https://game.example",
      Authorization: "Bearer " + token,
      "Content-Type": "application/json",
    },
    body: JSON.stringify(command),
  });
}

Deno.test("Authenticated automatic GM turn is roster-authorized and routed through V5 Runtime", async () => {
  const requestId = "b1000000-0000-4000-8000-000000000001";
  const operationId = requestId;
  const gmToken = "permanent-gm-access-token";
  const gmKey = "server-only-room-gm-key-for-runtime-test";
  const expectedNarrative = "Tüccar bakır jetonu sessizce tezgâha bırakır.";
  const rpcCalls: Array<{ name: string; args: Record<string, unknown>; authorization: string }> = [];
  const orchestratorCalls: Array<{ authorization: string; body: Record<string, unknown> }> = [];
  const runtime = createRuntimeHandler({
    env: runtimeEnv({} as JsonWebKey),
    now: () => NOW,
    fetch: async (input, init = {}) => {
      const url = String(input);
      const headers = new Headers(init.headers);
      const authorization = headers.get("authorization") ?? "";
      const rawBody = typeof init.body === "string" ? init.body : "";
      const body = rawBody ? JSON.parse(rawBody) as Record<string, unknown> : {};
      if (url.endsWith("/auth/v1/user")) {
        if (authorization !== "Bearer " + gmToken) throw new Error("GM session JWT was not forwarded to Auth");
        return json({ id: USER_ID, is_anonymous: false });
      }
      if (url.endsWith("/rest/v1/rpc/dnd_get_gm_player_roster_v1")) {
        if (authorization !== "Bearer " + gmToken ||
            body.p_room_code !== "ROOM01" || body.p_gm_key !== gmKey) {
          throw new Error("GM roster authorization did not bind the submitted room and GM key");
        }
        rpcCalls.push({ name: "dnd_get_gm_player_roster_v1", args: body, authorization });
        return json({
          room_id: ROOM_ID,
          players: [
            { id: "a2000000-0000-4000-8000-000000000001", display_name: "Raziel" },
            { id: "a2000000-0000-4000-8000-000000000002", display_name: "Nero" },
          ],
        });
      }
      if (url.endsWith("/functions/v1/gm-orchestrator")) {
        if (authorization !== "Bearer " + gmToken) {
          throw new Error("Runtime changed the authenticated GM identity before Orchestrator");
        }
        orchestratorCalls.push({ authorization, body });
        return json({
          protocol: "GM_ORCHESTRATOR_V1",
          ok: true,
          request_id: requestId,
          text: expectedNarrative,
          write_result: {
            ok: true,
            mechanical_status: "applied",
            narrative_status: "applied",
            request_id: operationId,
            memory_revision: 8,
          },
          context: { scene: "Külkapanı Hanı" },
          provider_state: "stateless",
        });
      }
      throw new Error("Unexpected Runtime dependency: " + url);
    },
  });

  const response = await runtime(makeGmNarrativeRequest(
    makeGmNarrativeCommand({ requestId, operationId, gmKey }),
    gmToken,
  ));
  const result = await response.json();

  if (response.status !== 200 ||
      result.protocol !== "GM_GAME_RESULT_V1" ||
      result.status !== "committed" ||
      result.operation_id !== operationId ||
      result.request_id !== requestId ||
      result.narrative !== expectedNarrative ||
      result.write_result?.ok !== true ||
      result.write_result?.request_id !== operationId ||
      rpcCalls.length !== 1 ||
      orchestratorCalls.length !== 1) {
    throw new Error("Automatic GM narrative turn did not commit through V5 Runtime: " + JSON.stringify(result));
  }

  const orchestratorBody = orchestratorCalls[0].body;
  if (orchestratorBody.protocol !== "GM_ORCHESTRATOR_V1" ||
      orchestratorBody.schema_version !== 1 ||
      orchestratorBody.request_id !== operationId ||
      orchestratorBody.operation_id !== operationId ||
      orchestratorBody.room_code !== "ROOM01" ||
      orchestratorBody.gm_key !== gmKey ||
      orchestratorBody.v5_gm_turn !== true ||
      orchestratorBody.user_message !== "Oyuncular handaki tüccarla konuştu." ||
      JSON.stringify(orchestratorBody.npc_ids) !== JSON.stringify(["npc:deneme-tuccari"]) ||
      orchestratorBody.budget_chars !== 8_500) {
    throw new Error("V5 Runtime did not preserve the GM narrative command for Orchestrator");
  }

  if (rpcCalls[0].authorization !== "Bearer " + gmToken ||
      orchestratorCalls[0].authorization !== "Bearer " + gmToken) {
    throw new Error("The GM session identity changed during the Runtime-to-Orchestrator route");
  }
});

Deno.test("Automatic GM narrative turn rejects anonymous sessions before roster or Orchestrator access", async () => {
  let rosterCalls = 0;
  let orchestratorCalls = 0;
  const runtime = createRuntimeHandler({
    env: runtimeEnv({} as JsonWebKey),
    fetch: async (input) => {
      const url = String(input);
      if (url.endsWith("/auth/v1/user")) return json({ id: USER_ID, is_anonymous: true });
      if (url.endsWith("/rest/v1/rpc/dnd_get_gm_player_roster_v1")) rosterCalls += 1;
      if (url.endsWith("/functions/v1/gm-orchestrator")) orchestratorCalls += 1;
      throw new Error("Anonymous GM request reached a protected dependency: " + url);
    },
  });
  const response = await runtime(makeGmNarrativeRequest(
    makeGmNarrativeCommand({
      requestId: "b2000000-0000-4000-8000-000000000001",
      operationId: "b2000000-0000-4000-8000-000000000001",
    }),
    "anonymous-gm-token",
  ));
  const body = await response.json();
  if (response.status !== 403 || body.error_code !== "ANONYMOUS_USER_BLOCKED" ||
      rosterCalls !== 0 || orchestratorCalls !== 0) {
    throw new Error("Anonymous session was not rejected before GM narrative access: " + JSON.stringify(body));
  }
});

Deno.test("Automatic GM narrative turn rejects a room/GM key that cannot produce a verified roster", async () => {
  const gmToken = "permanent-gm-access-token";
  let orchestratorCalls = 0;
  const runtime = createRuntimeHandler({
    env: runtimeEnv({} as JsonWebKey),
    fetch: async (input, init = {}) => {
      const url = String(input);
      if (url.endsWith("/auth/v1/user")) return json({ id: USER_ID, is_anonymous: false });
      if (url.endsWith("/rest/v1/rpc/dnd_get_gm_player_roster_v1")) {
        const headers = new Headers(init.headers);
        const args = JSON.parse(String(init.body)) as Record<string, unknown>;
        if (headers.get("authorization") !== "Bearer " + gmToken ||
            args.p_room_code !== "ROOM01" ||
            args.p_gm_key !== "invalid-gm-key-from-client") {
          throw new Error("Runtime did not ask the room-scoped roster RPC to verify GM access");
        }
        return json({ room_id: ROOM_ID, players: [] });
      }
      if (url.endsWith("/functions/v1/gm-orchestrator")) orchestratorCalls += 1;
      throw new Error("Unexpected invalid-GM-key dependency: " + url);
    },
  });
  const response = await runtime(makeGmNarrativeRequest(
    makeGmNarrativeCommand({
      requestId: "b3000000-0000-4000-8000-000000000001",
      operationId: "b3000000-0000-4000-8000-000000000001",
      gmKey: "invalid-gm-key-from-client",
    }),
    gmToken,
  ));
  const body = await response.json();
  if (response.status !== 403 || body.error_code !== "GM_ROSTER_INVALID" || orchestratorCalls !== 0) {
    throw new Error("A room without a verified GM roster reached Orchestrator: " + JSON.stringify(body));
  }
});

Deno.test("Automatic GM narrative turn requires request and V4 receipt operation ids to match", async () => {
  let dependencyCalls = 0;
  const runtime = createRuntimeHandler({
    env: runtimeEnv({} as JsonWebKey),
    fetch: async () => {
      dependencyCalls += 1;
      throw new Error("Mismatched receipt ids must be rejected before Auth or RPC");
    },
  });
  const response = await runtime(makeGmNarrativeRequest(
    makeGmNarrativeCommand({
      requestId: "b4000000-0000-4000-8000-000000000001",
      operationId: "b5000000-0000-4000-8000-000000000001",
    }),
    "permanent-gm-access-token",
  ));
  const body = await response.json();
  if (response.status !== 400 ||
      body.error_code !== "NARRATIVE_GM_TURN_OPERATION_ID_MISMATCH" ||
      dependencyCalls !== 0) {
    throw new Error("Runtime accepted a GM request whose V4 receipt id was not operation-scoped: " + JSON.stringify(body));
  }
});

Deno.test("Automatic GM narrative turn never reports commit when the V4 write was rejected", async () => {
  const requestId = "b6000000-0000-4000-8000-000000000001";
  const gmToken = "permanent-gm-access-token";
  const runtime = createRuntimeHandler({
    env: runtimeEnv({} as JsonWebKey),
    fetch: async (input, init = {}) => {
      const url = String(input);
      if (url.endsWith("/auth/v1/user")) return json({ id: USER_ID, is_anonymous: false });
      if (url.endsWith("/rest/v1/rpc/dnd_get_gm_player_roster_v1")) {
        return json({
          room_id: ROOM_ID,
          players: [{ id: "a2000000-0000-4000-8000-000000000001", display_name: "Raziel" }],
        });
      }
      if (url.endsWith("/functions/v1/gm-orchestrator")) {
        const headers = new Headers(init.headers);
        if (headers.get("authorization") !== "Bearer " + gmToken) {
          throw new Error("GM JWT changed before Orchestrator");
        }
        return json({
          protocol: "GM_ORCHESTRATOR_V1",
          ok: true,
          request_id: requestId,
          text: "Bu metin henüz kaydedilmedi.",
          write_result: {
            ok: false,
            code: "v4_write_not_applied",
            request_id: requestId,
          },
        });
      }
      throw new Error("Unexpected V4 rejection dependency: " + url);
    },
  });
  const response = await runtime(makeGmNarrativeRequest(
    makeGmNarrativeCommand({ requestId, operationId: requestId }),
    gmToken,
  ));
  const body = await response.json();
  if (response.status !== 400 ||
      body.protocol !== "GM_GAME_RESULT_V1" ||
      body.status !== "rejected" ||
      body.operation_id !== requestId ||
      body.error_code !== "NARRATIVE_GM_TURN_NOT_COMMITTED") {
    throw new Error("Runtime marked an uncommitted V4 narrative as committed: " + JSON.stringify(body));
  }
});

Deno.test("Automatic GM narrative turn rejects a V4 receipt that belongs to a different operation", async () => {
  const requestId = "b7000000-0000-4000-8000-000000000001";
  const gmToken = "permanent-gm-access-token";
  const runtime = createRuntimeHandler({
    env: runtimeEnv({} as JsonWebKey),
    fetch: async (input) => {
      const url = String(input);
      if (url.endsWith("/auth/v1/user")) return json({ id: USER_ID, is_anonymous: false });
      if (url.endsWith("/rest/v1/rpc/dnd_get_gm_player_roster_v1")) {
        return json({
          room_id: ROOM_ID,
          players: [{ id: "a2000000-0000-4000-8000-000000000001", display_name: "Raziel" }],
        });
      }
      if (url.endsWith("/functions/v1/gm-orchestrator")) {
        return json({
          protocol: "GM_ORCHESTRATOR_V1",
          ok: true,
          request_id: requestId,
          text: "Başka bir makbuzun metni.",
          write_result: {
            ok: true,
            request_id: "b8000000-0000-4000-8000-000000000001",
          },
        });
      }
      throw new Error("Unexpected mismatched-receipt dependency: " + url);
    },
  });
  const response = await runtime(makeGmNarrativeRequest(
    makeGmNarrativeCommand({ requestId, operationId: requestId }),
    gmToken,
  ));
  const body = await response.json();
  if (response.status !== 400 ||
      body.status !== "rejected" ||
      body.error_code !== "NARRATIVE_GM_TURN_RECEIPT_ID_MISMATCH") {
    throw new Error("Runtime accepted a V4 receipt from a different operation: " + JSON.stringify(body));
  }
});

Deno.test("GM Runtime signs one atomic spell cast command through Combat Owner", async () => {
  const pair = await makeSigningPair();
  const casterMemberId = "a1000000-0000-4000-8000-000000000001";
  const requestId = "b1000000-0000-4000-8000-000000000071";
  const operationId = "b2000000-0000-4000-8000-000000000071";
  const encounterId = "b3000000-0000-4000-8000-000000000071";
  const commandId = operationId;
  const ownerEnvelopeCapture: { value: Record<string, unknown> | null } = { value: null };
  const owner = await makeOwnerHandler(pair.publicJwk, {
    spellContext: (args) => ({
      status:"ready",
      catalog_row:{
        spell_id:"inflict_wounds",name_tr:"Yara Aç",spell_level:1,casting_time_kind:"action",
        concentration:false,ritual:false,
        components:{verbal:true,somatic:true,material:false},
        material:{required:false,cost_gp:null,consumed:false,description_tr:null},
        effect_recipes:[
          {
            effect_id:"inflict_wounds_attack",kind:"attack",
            trigger:{event_type:"spell_cast",actor_role:"caster",activation:"automatic"},
            target:{entity_type:"creature",role:"selected_target",
              count:{minimum:1,maximum:1,unit:"creatures"},range:{kind:"touch"},area:null},
            attack:{type:"melee_spell_attack",attacks_per_cast:1},
          },
          {
            effect_id:"inflict_wounds_damage",kind:"damage",
            trigger:{event_type:"attack_resolved",actor_role:"attacker",activation:"automatic",
              conditions:{attack_outcome:"hit",saving_throw_outcome:null,movement:null,area:null,
                resource:null,check_kind:null,use_count:null},
              armed_by_effect_id:"inflict_wounds_attack",consume_on_trigger:true},
            target:{entity_type:"creature",role:"original_target",count:null,range:null,area:null},
            damage:{dice:"3d10",type:"necrotic",per_slot_level:{dice:"1d10"},per_character_level:[]},
          },
        ],
        status:"verified",ruleset:"dnd5e-2014",
      },
      approved_sheet:{
        class:"Cleric",level:"5",subclass:null,
        spellcasting:{known:["inflict_wounds"],prepared:[],cantrips:[],usedSlots:{},createdSlots:{}},
      },
      encounter:{encounter_id:args.p_encounter_id,revision:7,
        initiative_state:{turn_id:"turn-1",current_actor_id:"a1000000-0000-4000-8000-000000000001"}},
      turn:{turn_id:"turn-1",revision:3,action_used:false,bonus_action_used:false,reaction_used:false},
      caster_state:{actor_id:"a1000000-0000-4000-8000-000000000001",actor_type:"player",
        source_revision:4,state_revision:5},
      target_state:{actor_id:"npc:bandit",actor_type:"npc",armor_class:12,state_revision:8},
      roll_receipts:[
        {
          receipt_id:"a8100000-0000-4000-8000-000000000071",
          parent_receipt_id:args.p_s02_receipt_id,room_id:ROOM_ID,member_id:"a1000000-0000-4000-8000-000000000001",turn_no:5,
          spell_id:"inflict_wounds",effect_id:"inflict_wounds_attack",kind:"attack",scope:"attack_instance",
          target_id:"npc:bandit",target_state_revision:8,
          attack_instance_id:"inflict_wounds_attack:attack:1",natural:14,total:18,dice:[14,9],
          encounter_id:args.p_encounter_id,encounter_revision:7,sheet_revision:4,
          operation_id:null,request_digest:null,applied_at:null,
        },
        {
          receipt_id:"a8100000-0000-4000-8000-000000000072",
          parent_receipt_id:args.p_s02_receipt_id,room_id:ROOM_ID,member_id:"a1000000-0000-4000-8000-000000000001",turn_no:5,
          spell_id:"inflict_wounds",effect_id:"inflict_wounds_damage",kind:"damage",scope:"attack_instance",
          target_id:"npc:bandit",target_state_revision:8,
          attack_instance_id:"inflict_wounds_attack:attack:1",
          dice_expression:"3d10",total:17,dice:[5,6,6],critical:false,
          encounter_id:args.p_encounter_id,encounter_revision:7,sheet_revision:4,
          operation_id:null,request_digest:null,applied_at:null,
        },
      ],
      resources:{kind:"spell_slot",slot_level:1,slot_total:4,slot_used:0,slot_available:4},
      receipt:{
        id:args.p_s02_receipt_id,
        result:{
          roll_kind:"spell_attack",spell_id:"inflict_wounds",effect_id:"inflict_wounds_attack",
          damage_effect_id:"inflict_wounds_damage",slot_level:1,
          total:18,natural:14,dice:[14,9],target_actor_id:"npc:bandit",target_ac:12,hit:true,critical:false,
          damage_dice_formula:"3d10",damage_dice:[5,6,6],damage_dice_total:17,
          damage_type:"necrotic",damage_total:17,encounter_id:args.p_encounter_id,
          encounter_revision:7,sheet_revision:4,turn_no:5,
        },
      },
    }),
    spellCast: (args) => ({
      contract_version: "GM_OWNER_RESULT_V1",
      status: "committed",
      operation_id: args.p_operation_id,
      request_digest: args.p_request_digest,
      spell_id: args.p_spell_id,
      slot_level: args.p_slot_level,
      resulting_revision: 9,
      committed_event_ids: ["a9000000-0000-4000-8000-000000000071"],
      receipt: { status: "committed", spell_id: args.p_spell_id, slot_level: args.p_slot_level },
    }),
  });
  const gmToken = "permanent-gm-access-token-for-spell-cast";
  const gmKey = "room-gm-key-for-spell-cast-acceptance";
  const runtime = createRuntimeHandler({
    env: runtimeEnv(pair.privateJwk),
    now: () => NOW,
    randomUUID: () => "b4000000-0000-4000-8000-000000000071",
    fetch: async (input, init = {}) => {
      const url = String(input);
      const headers = new Headers(init.headers);
      if (url.endsWith("/auth/v1/user")) return json({ id: USER_ID, is_anonymous: false });
      if (url.endsWith("/rest/v1/rpc/dnd_get_gm_player_roster_v1")) {
        const args = JSON.parse(String(init.body || "{}")) as Record<string, unknown>;
        if (headers.get("authorization") !== "Bearer " + gmToken ||
            args.p_room_code !== "ROOM01" || args.p_gm_key !== gmKey) {
          throw new Error("Runtime did not validate GM room authority for spell cast.");
        }
        return json({
          room_id: ROOM_ID,
          players: [{ id: casterMemberId, display_name: "Raziel" }],
        });
      }
      if (url.endsWith("/rest/v1/rpc/gm_v5_get_room_scope_v1")) {
        return json({ status: "found", room_id: ROOM_ID, world_id: WORLD_ID, campaign_id: CAMPAIGN_ID });
      }
      if (url.endsWith("/rest/v1/rpc/gm_v5_get_runtime_verification_key_v1")) {
        return json({
          status: "active", key_id: "runtime-key-01", algorithm: "ES256",
          public_jwk: pair.publicJwk, not_before_ms: NOW - 60_000, not_after_ms: null,
        });
      }
      if (url.endsWith("/functions/v1/gm-v5-combat-owner")) {
        ownerEnvelopeCapture.value = JSON.parse(String(init.body || "{}"));
        const ownerResponse = await owner.handler(new Request(url, {
          method: init.method,
          headers: init.headers,
          body: init.body,
        }));
        if (!ownerResponse.ok) {
          console.error("Spell-cast Owner diagnostic", ownerResponse.status, await ownerResponse.clone().text());
        }
        return ownerResponse;
      }
      throw new Error("Unexpected Runtime dependency in spell-cast test: " + url);
    },
  });
  const command = {
    protocol: "GM_GAME_COMMAND_V1",
    action: "cast_spell",
    request_id: requestId,
    operation_id: operationId,
    idempotency_key: "spell-cast:" + operationId,
    command_type: "combat.spell.cast",
    expected_revisions: { combat: 7 },
    room_auth: { room_code: "ROOM01", gm_key: gmKey },
    payload: {
      encounter_id: encounterId,
      expected_revision: 7,
      caster_member_id: casterMemberId,
      expected_character_revision: 4,
      expected_turn_revision: 3,
      spell_id: "inflict_wounds",
      slot_level: 1,
      components_validated: true,
      attack_results: [],
      effects: [],
      s02_receipt_id: "b7000000-0000-4000-8000-000000000071",
    },
  };
  const response = await runtime(new Request("https://edge.example/functions/v1/gm-v5-runtime", {
    method: "POST",
    headers: {
      Origin: "https://game.example",
      Authorization: "Bearer " + gmToken,
      "Content-Type": "application/json",
    },
    body: JSON.stringify(command),
  }));
  const body = await response.json();
  if (response.status !== 200 || body.protocol !== "GM_GAME_RESULT_V1" ||
      body.status !== "committed" || body.operation_id !== operationId ||
      body.spell_id !== "inflict_wounds" || body.resulting_revision !== 9) {
    throw new Error("Atomic spell cast did not return the committed Owner result: " + JSON.stringify(body));
  }
  const ownerResult = body.owner_result as Record<string, unknown>;
  const enginePreflight = ownerResult.spell_engine_preflight as Record<string, unknown>;
  if (!enginePreflight || enginePreflight.status !== "resolved" ||
      enginePreflight.outcome !== "hit" || enginePreflight.damage_events !== 1 ||
      !Array.isArray(enginePreflight.spell_roll_receipt_ids) ||
      enginePreflight.spell_roll_receipt_ids.length !== 2 ||
      enginePreflight.target_state_revision !== 8) {
    throw new Error("Combat Owner skipped Spell Engine/Resolver preflight: " + JSON.stringify(ownerResult));
  }
  const contextCalls = owner.calls.filter(call => call.name === "spell_engine_context");
  if (contextCalls.length !== 1 ||
      contextCalls[0].args.p_s02_receipt_id !== "b7000000-0000-4000-8000-000000000071" ||
      contextCalls[0].args.p_operation_id !== operationId ||
      typeof contextCalls[0].args.p_request_digest !== "string" ||
      !String(contextCalls[0].args.p_request_digest).startsWith("sha256:")) {
    throw new Error("Combat Owner did not bind preflight to the S-02 receipt and signed operation.");
  }
  const castCalls = owner.calls.filter(call => call.name === "spell_cast");
  if (castCalls.length !== 1) throw new Error("Combat Owner did not execute exactly one spell cast RPC.");
  const args = castCalls[0].args;
  if (args.p_room_id !== ROOM_ID || args.p_world_id !== WORLD_ID || args.p_campaign_id !== CAMPAIGN_ID ||
      args.p_encounter_id !== encounterId || args.p_expected_revision !== 7 ||
      args.p_expected_character_revision !== 4 || args.p_expected_turn_revision !== 3 ||
      args.p_gm_user_id !== USER_ID || args.p_caster_member_id !== casterMemberId ||
      args.p_command_id !== commandId || args.p_operation_id !== operationId ||
      args.p_request_id !== requestId || args.p_spell_id !== "inflict_wounds" ||
      args.p_slot_level !== 1 || args.p_components_validated !== true ||
      args.p_s02_receipt_id !== "b7000000-0000-4000-8000-000000000071" ||
      JSON.stringify(args.p_attack_results) !== "[]" || JSON.stringify(args.p_effects) !== "[]") {
    throw new Error("Combat Owner received incorrect spell cast revision/source binding: " + JSON.stringify(args));
  }
  const envelope = ownerEnvelopeCapture.value || {};
  const signedRequest = (envelope.request || {}) as Record<string, unknown>;
  const signedPayload = (signedRequest.payload || {}) as Record<string, unknown>;
  const auth = (signedRequest.authorization_context || {}) as Record<string, unknown>;
  if (envelope.action !== "cast_spell" ||
      signedRequest.actor_id !== "gm:" + USER_ID ||
      signedRequest.command_type !== "combat.spell.cast" ||
      JSON.stringify(Object.keys(signedPayload).sort()) !== JSON.stringify([
        "attack_results","caster_member_id","components_validated","effects","encounter_id",
        "expected_character_revision","expected_revision","expected_turn_revision","s02_receipt_id","slot_level","spell_id",
      ]) ||
      JSON.stringify(auth.capabilities) !== JSON.stringify(["combat.encounter.query","combat.spell.cast"])) {
    throw new Error("Runtime signed an invalid or over-broad spell cast Owner payload: " + JSON.stringify(envelope));
  }
});

Deno.test("GM Runtime signs save-cast target and effect revisions into the Owner digest", async () => {
  const pair = await makeSigningPair();
  const casterMemberId = "a1000000-0000-4000-8000-000000000081";
  const targetMemberId = "a2000000-0000-4000-8000-000000000081";
  const requestId = "b1000000-0000-4000-8000-000000000081";
  const operationId = "b2000000-0000-4000-8000-000000000081";
  const encounterId = "b3000000-0000-4000-8000-000000000081";
  const ownerEnvelopeCapture: { value: Record<string, unknown> | null } = { value: null };
  const gmToken = "permanent-gm-access-token-for-save-spell";
  const gmKey = "room-gm-key-for-save-spell-acceptance";
  const runtime = createRuntimeHandler({
    env: runtimeEnv(pair.privateJwk),
    now: () => NOW,
    randomUUID: () => "b4000000-0000-4000-8000-000000000081",
    fetch: async (input, init = {}) => {
      const url = String(input);
      const headers = new Headers(init.headers);
      if (url.endsWith("/auth/v1/user")) return json({ id: USER_ID, is_anonymous: false });
      if (url.endsWith("/rest/v1/rpc/dnd_get_gm_player_roster_v1")) {
        const args = JSON.parse(String(init.body || "{}")) as Record<string, unknown>;
        if (headers.get("authorization") !== "Bearer " + gmToken ||
            args.p_room_code !== "ROOM01" || args.p_gm_key !== gmKey) {
          throw new Error("Runtime did not validate GM room authority for save cast.");
        }
        return json({ room_id: ROOM_ID, players: [{ id: casterMemberId, display_name: "Raziel" }] });
      }
      if (url.endsWith("/rest/v1/rpc/gm_v5_get_room_scope_v1")) {
        return json({ status: "found", room_id: ROOM_ID, world_id: WORLD_ID, campaign_id: CAMPAIGN_ID });
      }
      if (url.endsWith("/rest/v1/rpc/gm_v5_get_runtime_verification_key_v1")) {
        return json({
          status: "active", key_id: "runtime-key-01", algorithm: "ES256",
          public_jwk: pair.publicJwk, not_before_ms: NOW - 60_000, not_after_ms: null,
        });
      }
      if (url.endsWith("/functions/v1/gm-v5-combat-owner")) {
        ownerEnvelopeCapture.value = JSON.parse(String(init.body || "{}"));
        return json({
          protocol: "GM_OWNER_RESULT_V1",
          status: "committed",
          operation_id: operationId,
          resulting_revision: 8,
          committed_event_ids: ["c9000000-0000-4000-8000-000000000081"],
          receipt: { status: "committed", spell_id: "sacred_flame", slot_level: 0 },
        });
      }
      throw new Error("Unexpected Runtime dependency in save-cast test: " + url);
    },
  });
  const command = {
    protocol: "GM_GAME_COMMAND_V1",
    action: "cast_spell",
    request_id: requestId,
    operation_id: operationId,
    idempotency_key: "spell-save-cast:" + operationId,
    command_type: "combat.spell.cast",
    expected_revisions: { combat: 7 },
    room_auth: { room_code: "ROOM01", gm_key: gmKey },
    payload: {
      encounter_id: encounterId,
      expected_revision: 7,
      caster_member_id: casterMemberId,
      expected_character_revision: 4,
      expected_turn_revision: 3,
      spell_id: "sacred_flame",
      slot_level: 0,
      components_validated: true,
      attack_results: [],
      effects: [],
      s02_receipt_id: "b7000000-0000-4000-8000-000000000081",
      save_target_member_id: targetMemberId,
      save_effect_id: "sacred_flame_dexterity_save_radiant_damage",
      expected_target_state_revision: 12,
    },
  };
  const response = await runtime(new Request("https://edge.example/functions/v1/gm-v5-runtime", {
    method: "POST",
    headers: {
      Origin: "https://game.example",
      Authorization: "Bearer " + gmToken,
      "Content-Type": "application/json",
    },
    body: JSON.stringify(command),
  }));
  const body = await response.json();
  if (response.status !== 200 || body.status !== "committed" || body.operation_id !== operationId) {
    throw new Error("Runtime did not pass a valid save cast through Owner: " + JSON.stringify(body));
  }
  const envelope = ownerEnvelopeCapture.value || {};
  const signedRequest = (envelope.request || {}) as Record<string, unknown>;
  const signedPayload = (signedRequest.payload || {}) as Record<string, unknown>;
  if (envelope.action !== "cast_spell" ||
      signedPayload.save_target_member_id !== targetMemberId ||
      signedPayload.save_effect_id !== "sacred_flame_dexterity_save_radiant_damage" ||
      signedPayload.expected_target_state_revision !== 12) {
    throw new Error("Runtime did not forward save target/effect revision fields: " + JSON.stringify(envelope));
  }
  const { request_id: _requestId, request_digest: actualDigest, ...digestInput } = signedRequest;
  const expectedDigest = await ownerRequestDigest(digestInput as unknown as OwnerDigestInput);
  if (actualDigest !== expectedDigest) {
    throw new Error("Runtime owner request digest did not bind save target/effect fields.");
  }
});

Deno.test("Spell cast Runtime rejects client-provided damage extensions and mismatched revisions before Auth", async () => {
  let dependencyCalls = 0;
  const runtime = createRuntimeHandler({
    env: runtimeEnv({} as JsonWebKey),
    fetch: async () => {
      dependencyCalls += 1;
      throw new Error("An invalid spell cast must be rejected before dependencies.");
    },
  });
  const base = {
    protocol: "GM_GAME_COMMAND_V1",
    action: "cast_spell",
    request_id: "b5000000-0000-4000-8000-000000000071",
    operation_id: "b6000000-0000-4000-8000-000000000071",
    idempotency_key: "spell-cast:invalid-test",
    command_type: "combat.spell.cast",
    expected_revisions: { combat: 7 },
    room_auth: { room_code: "ROOM01", gm_key: "room-gm-key-for-spell-cast-acceptance" },
    payload: {
      encounter_id: ENCOUNTER_ID,
      expected_revision: 7,
      caster_member_id: "a1000000-0000-4000-8000-000000000001",
      expected_character_revision: 4,
      expected_turn_revision: 3,
      spell_id: "inflict_wounds",
      slot_level: 1,
      components_validated: true,
      attack_results: [],
      effects: [],
      s02_receipt_id: null,
    },
  };
  const invalidPayload = structuredClone(base);
  (invalidPayload.payload.effects as Array<Record<string, unknown>>).push({
    effect_id: "inflict_wounds_damage", target_actor_id: "npc:bandit",
    amount: 99999, damage_type: "necrotic", client_authorized: true,
  });
  const invalid = await runtime(new Request("https://edge.example/functions/v1/gm-v5-runtime", {
    method: "POST",
    headers: { Origin: "https://game.example", Authorization: "Bearer permanent-gm-access-token", "Content-Type": "application/json" },
    body: JSON.stringify(invalidPayload),
  }));
  const invalidBody = await invalid.json();
  if (invalid.status !== 400 || invalidBody.error_code !== "SPELL_CAST_EFFECT_DRAFT_INVALID" || dependencyCalls !== 0) {
    throw new Error("Runtime accepted an extended client damage draft: " + JSON.stringify(invalidBody));
  }

  const mismatchedRevision = structuredClone(base);
  mismatchedRevision.payload.expected_revision = 8;
  const mismatch = await runtime(new Request("https://edge.example/functions/v1/gm-v5-runtime", {
    method: "POST",
    headers: { Origin: "https://game.example", Authorization: "Bearer permanent-gm-access-token", "Content-Type": "application/json" },
    body: JSON.stringify(mismatchedRevision),
  }));
  const mismatchBody = await mismatch.json();
  if (mismatch.status !== 400 || mismatchBody.error_code !== "SPELL_CAST_COMMAND_INVALID" || dependencyCalls !== 0) {
    throw new Error("Runtime accepted a mismatched encounter revision on spell cast: " + JSON.stringify(mismatchBody));
  }

  const receiptWithClientTotals = structuredClone(base);
  const receiptPayload = receiptWithClientTotals.payload as Record<string, unknown>;
  receiptPayload.s02_receipt_id = "b7000000-0000-4000-8000-000000000072";
  receiptPayload.attack_results = [{
    effect_id: "inflict_wounds_attack", attack_instance_id: "inflict_wounds_attack:attack:1",
    target_actor_id: "npc:bandit", natural: 20, total: 999,
  }];
  const receiptTotalsResponse = await runtime(new Request("https://edge.example/functions/v1/gm-v5-runtime", {
    method: "POST",
    headers: { Origin: "https://game.example", Authorization: "Bearer permanent-gm-access-token", "Content-Type": "application/json" },
    body: JSON.stringify(receiptWithClientTotals),
  }));
  const receiptTotalsBody = await receiptTotalsResponse.json();
  if (receiptTotalsResponse.status !== 400 || receiptTotalsBody.error_code !== "SPELL_CAST_COMMAND_INVALID" || dependencyCalls !== 0) {
    throw new Error("Runtime allowed client attack totals alongside an S-02 spell receipt: " + JSON.stringify(receiptTotalsBody));
  }

  const incompleteSave = structuredClone(base);
  const incompleteSavePayload = incompleteSave.payload as Record<string, unknown>;
  incompleteSavePayload.save_target_member_id = "a2000000-0000-4000-8000-000000000001";
  incompleteSavePayload.expected_target_state_revision = 12;
  const incompleteSaveResponse = await runtime(new Request("https://edge.example/functions/v1/gm-v5-runtime", {
    method: "POST",
    headers: { Origin: "https://game.example", Authorization: "Bearer permanent-gm-access-token", "Content-Type": "application/json" },
    body: JSON.stringify(incompleteSave),
  }));
  const incompleteSaveBody = await incompleteSaveResponse.json();
  if (incompleteSaveResponse.status !== 400 ||
      incompleteSaveBody.error_code !== "SPELL_CAST_SAVE_TARGET_INVALID" || dependencyCalls !== 0) {
    throw new Error("Runtime accepted a save target without its effect binding: " + JSON.stringify(incompleteSaveBody));
  }

  const orphanSave = structuredClone(base);
  (orphanSave.payload as Record<string, unknown>).save_effect_id = "sacred_flame_dexterity_save_radiant_damage";
  const orphanSaveResponse = await runtime(new Request("https://edge.example/functions/v1/gm-v5-runtime", {
    method: "POST",
    headers: { Origin: "https://game.example", Authorization: "Bearer permanent-gm-access-token", "Content-Type": "application/json" },
    body: JSON.stringify(orphanSave),
  }));
  const orphanSaveBody = await orphanSaveResponse.json();
  if (orphanSaveResponse.status !== 400 ||
      orphanSaveBody.error_code !== "SPELL_CAST_SAVE_TARGET_FIELDS_ORPHANED" || dependencyCalls !== 0) {
    throw new Error("Runtime accepted orphaned save effect metadata: " + JSON.stringify(orphanSaveBody));
  }


});

Deno.test("Player S-02 weapon receipt is signed to Combat Owner and bound to the authenticated room member", async () => {
  const pair=await makeSigningPair();
  const owner=await makeOwnerHandler(pair.publicJwk);
  const playerMemberId="a2000000-0000-4000-8000-000000000001";
  const receiptId="a3000000-0000-4000-8000-000000000001";
  const requestId="a4000000-0000-4000-8000-000000000001";
  const operationId="a5000000-0000-4000-8000-000000000001";
  const encounterRevision=7;
  const ownerEnvelopeCapture: { value: Record<string, unknown> | null } = { value: null };
  const runtime=createRuntimeHandler({
    env:runtimeEnv(pair.privateJwk),
    now:()=>NOW,
    randomUUID:()=>"a6000000-0000-4000-8000-000000000001",
    fetch:async(input,init)=>{
      const url=String(input);
      if(url.endsWith("/auth/v1/user")) return json({id:USER_ID,is_anonymous:false});
      if(url.endsWith("/rest/v1/rpc/s02_get_runtime_membership_v1")){
        const args=JSON.parse(String(init?.body||"{}"));
        if(args.p_code!=="ROOM01") throw new Error("Runtime membership used a different room code.");
        return json({status:"member",room_id:ROOM_ID,member_id:playerMemberId,room_code:"ROOM01",role:"player"});
      }
      if(url.endsWith("/rest/v1/rpc/gm_v5_get_room_scope_v1")){
        const args=JSON.parse(String(init?.body||"{}"));
        if(args.p_room_id!==ROOM_ID) throw new Error("Runtime scope lookup used a different room.");
        return json({status:"found",room_id:ROOM_ID,world_id:WORLD_ID,campaign_id:CAMPAIGN_ID});
      }
      if(url.endsWith("/rest/v1/rpc/gm_v5_get_active_encounter_v1")){
        return json({status:"found",encounter:{encounter_id:ENCOUNTER_ID,status:"active",revision:encounterRevision}});
      }
      if(url.endsWith("/rest/v1/rpc/gm_v5_get_runtime_verification_key_v1")){
        return json({
          status:"active",key_id:"runtime-key-01",algorithm:"ES256",
          public_jwk:pair.publicJwk,not_before_ms:NOW-60_000,not_after_ms:null,
        });
      }
      if(url.endsWith("/functions/v1/gm-v5-combat-owner")){
        ownerEnvelopeCapture.value=JSON.parse(String(init?.body||"{}"));
        return await owner.handler(new Request(url,{
          method:init?.method,headers:init?.headers,body:init?.body,
        }));
      }
      throw new Error("Unexpected Runtime attack-receipt dependency: "+url);
    },
  });
  const command={
    protocol:"GM_GAME_COMMAND_V1",
    action:"apply_attack_receipt",
    request_id:requestId,
    operation_id:operationId,
    idempotency_key:"weapon-attack:"+receiptId,
    command_type:"combat.attack.receipt.apply",
    expected_revisions:{combat:encounterRevision},
    payload:{encounter_id:ENCOUNTER_ID,expected_revision:encounterRevision,receipt_id:receiptId},
    room_auth:{room_code:"ROOM01"},
  };
  const response=await runtime(new Request("https://edge.example/functions/v1/gm-v5-runtime",{
    method:"POST",
    headers:{
      Origin:"https://game.example",
      Authorization:"Bearer permanent-player-token",
      "Content-Type":"application/json",
    },
    body:JSON.stringify(command),
  }));
  const body=await response.json();
  if(response.status!==200||body.protocol!=="GM_GAME_RESULT_V1"||body.status!=="committed"||
     body.receipt_id!==receiptId||body.attack_outcome!=="hit"){
    throw new Error("Player attack receipt did not reach Combat Owner: "+JSON.stringify(body));
  }
  const applied=owner.calls.filter(call=>call.name==="attack_receipt_apply");
  if(applied.length!==1) throw new Error("Combat Owner did not consume exactly one S-02 attack receipt.");
  const args=applied[0].args;
  if(args.p_room_id!==ROOM_ID||args.p_world_id!==WORLD_ID||args.p_campaign_id!==CAMPAIGN_ID||
     args.p_encounter_id!==ENCOUNTER_ID||args.p_expected_revision!==encounterRevision||
     args.p_user_id!==USER_ID||args.p_member_id!==playerMemberId||
     args.p_receipt_id!==receiptId||args.p_operation_id!==operationId||
     args.p_idempotency_key!=="weapon-attack:"+receiptId){
    throw new Error("Combat Owner received a forged/incorrect player receipt binding: "+JSON.stringify(args));
  }
  const signedRequest=(ownerEnvelopeCapture.value?.request||{}) as Record<string,unknown>;
  const signedPayload=(signedRequest.payload||{}) as Record<string,unknown>;
  if(JSON.stringify(Object.keys(signedPayload).sort())!==JSON.stringify(["encounter_id","expected_revision","receipt_id"])||
     signedRequest.actor_id!=="player:"+playerMemberId||
     signedRequest.command_type!=="combat.attack.receipt.apply"){
    throw new Error("Runtime signed extra client damage data or failed to bind the S-02 player actor: "+JSON.stringify(ownerEnvelopeCapture.value));
  }
});

Deno.test("Player attack receipt Runtime command rejects client-supplied damage fields before Auth", async () => {
  let calls=0;
  const runtime=createRuntimeHandler({
    env:runtimeEnv({} as JsonWebKey),
    fetch:async()=>{calls+=1;throw new Error("Invalid command must be rejected before dependencies.");},
  });
  const response=await runtime(new Request("https://edge.example/functions/v1/gm-v5-runtime",{
    method:"POST",
    headers:{Origin:"https://game.example",Authorization:"Bearer permanent-player-token","Content-Type":"application/json"},
    body:JSON.stringify({
      protocol:"GM_GAME_COMMAND_V1",action:"apply_attack_receipt",
      request_id:"a7000000-0000-4000-8000-000000000001",
      operation_id:"a8000000-0000-4000-8000-000000000001",
      idempotency_key:"weapon-attack:tamper",
      command_type:"combat.attack.receipt.apply",
      expected_revisions:{combat:7},
      room_auth:{room_code:"ROOM01"},
      payload:{
        encounter_id:ENCOUNTER_ID,expected_revision:7,
        receipt_id:"a9000000-0000-4000-8000-000000000001",
        damage_total:9999,
      },
    }),
  }));
  const body=await response.json();
  if(response.status!==400||body.error_code!=="COMBAT_ATTACK_RECEIPT_COMMAND_INVALID"||calls!==0){
    throw new Error("Runtime accepted client damage fields in an S-02 receipt command: "+JSON.stringify(body));
  }
});

Deno.test("GM turn-advance command is signed to Combat Owner and bound to the current encounter revision", async () => {
  const pair=await makeSigningPair();
  const owner=await makeOwnerHandler(pair.publicJwk);
  const requestId="ab000000-0000-4000-8000-000000000001";
  const operationId="ac000000-0000-4000-8000-000000000001";
  const expectedRevision=8;
  const signedEnvelopeCapture:{value:Record<string,unknown>|null}={value:null};
  const runtime=createRuntimeHandler({
    env:runtimeEnv(pair.privateJwk),
    now:()=>NOW,
    fetch:async(input,init)=>{
      const url=String(input);
      if(url.endsWith("/auth/v1/user"))return json({id:USER_ID,is_anonymous:false});
      if(url.endsWith("/rest/v1/rpc/dnd_get_gm_player_roster_v1")){
        const args=JSON.parse(String(init?.body||"{}"));
        if(args.p_room_code!=="ROOM01"||args.p_gm_key!=="g".repeat(32))
          throw new Error("GM roster lookup did not bind the room and GM credential.");
        return json({room_id:ROOM_ID,players:[{id:"a1000000-0000-4000-8000-000000000001",display_name:"Raziel"}]});
      }
      if(url.endsWith("/rest/v1/rpc/gm_v5_get_room_scope_v1"))
        return json({status:"found",room_id:ROOM_ID,world_id:WORLD_ID,campaign_id:CAMPAIGN_ID});
      if(url.endsWith("/rest/v1/rpc/gm_v5_get_active_encounter_v1"))
        return json({status:"found",encounter:{encounter_id:ENCOUNTER_ID,status:"active",revision:expectedRevision}});
      if(url.endsWith("/rest/v1/rpc/gm_v5_get_runtime_verification_key_v1"))
        return json({status:"active",key_id:"runtime-key-01",algorithm:"ES256",
          public_jwk:pair.publicJwk,not_before_ms:NOW-60_000,not_after_ms:null});
      if(url.endsWith("/functions/v1/gm-v5-combat-owner")){
        signedEnvelopeCapture.value=JSON.parse(String(init?.body||"{}"));
        return await owner.handler(new Request(url,{
          method:init?.method,headers:init?.headers,body:init?.body,
        }));
      }
      throw new Error("Unexpected Runtime turn advance dependency: "+url);
    },
  });
  const command={
    protocol:"GM_GAME_COMMAND_V1",
    action:"advance_turn",
    request_id:requestId,
    operation_id:operationId,
    idempotency_key:"advance-turn:"+ROOM_ID+":"+operationId,
    command_type:"combat.turn.advance",
    expected_revisions:{combat:expectedRevision},
    room_auth:{room_code:"ROOM01",gm_key:"g".repeat(32)},
    payload:{encounter_id:ENCOUNTER_ID,expected_revision:expectedRevision},
  };
  const response=await runtime(new Request("https://edge.example/functions/v1/gm-v5-runtime",{
    method:"POST",
    headers:{Origin:"https://game.example",Authorization:"Bearer permanent-gm-token","Content-Type":"application/json"},
    body:JSON.stringify(command),
  }));
  const body=await response.json();
  if(response.status!==200||body.protocol!=="GM_GAME_RESULT_V1"||body.status!=="committed"||
     body.turn?.current_actor_id!=="a2000000-0000-4000-8000-000000000002"||
     body.resulting_revision!==9){
    throw new Error("GM turn advance did not reach Combat Owner: "+JSON.stringify(body));
  }
  const calls=owner.calls.filter(call=>call.name==="turn_advance");
  if(calls.length!==1)throw new Error("Combat Owner did not apply exactly one turn advance.");
  const args=calls[0].args;
  if(args.p_room_id!==ROOM_ID||args.p_world_id!==WORLD_ID||args.p_campaign_id!==CAMPAIGN_ID||
     args.p_encounter_id!==ENCOUNTER_ID||args.p_expected_revision!==expectedRevision||
     args.p_gm_user_id!==USER_ID||args.p_operation_id!==operationId||
     args.p_idempotency_key!=="advance-turn:"+ROOM_ID+":"+operationId){
    throw new Error("Combat Owner received incorrect GM turn scope or revision: "+JSON.stringify(args));
  }
  const signedRequest=(signedEnvelopeCapture.value?.request||{}) as Record<string,unknown>;
  const payload=(signedRequest.payload||{}) as Record<string,unknown>;
  const auth=(signedRequest.authorization_context||{}) as Record<string,unknown>;
  if(signedRequest.actor_id!=="gm:"+USER_ID||
     signedRequest.command_type!=="combat.turn.advance"||
     JSON.stringify(Object.keys(payload).sort())!==JSON.stringify(["encounter_id","expected_revision"])||
     JSON.stringify(auth.capabilities)!==JSON.stringify(["combat.encounter.query","combat.turn.advance"])){
    throw new Error("Runtime signed an invalid GM turn-advance Owner request: "+JSON.stringify(signedEnvelopeCapture.value));
  }
});

Deno.test("GM turn advance rejects arbitrary client initiative or actor changes", async () => {
  let calls=0;
  const runtime=createRuntimeHandler({
    env:runtimeEnv({} as JsonWebKey),
    fetch:async()=>{calls++;throw new Error("Invalid turn advance must fail before dependencies.");},
  });
  const response=await runtime(new Request("https://edge.example/functions/v1/gm-v5-runtime",{
    method:"POST",
    headers:{Origin:"https://game.example",Authorization:"Bearer permanent-gm-token","Content-Type":"application/json"},
    body:JSON.stringify({
      protocol:"GM_GAME_COMMAND_V1",action:"advance_turn",
      request_id:"ad000000-0000-4000-8000-000000000001",
      operation_id:"ae000000-0000-4000-8000-000000000001",
      idempotency_key:"advance-turn:tamper",
      command_type:"combat.turn.advance",
      expected_revisions:{combat:8},
      room_auth:{room_code:"ROOM01",gm_key:"g".repeat(32)},
      payload:{encounter_id:ENCOUNTER_ID,expected_revision:8,current_actor_id:"npc:evil",turn_index:999},
    }),
  }));
  const body=await response.json();
  if(response.status!==400||body.error_code!=="COMBAT_TURN_ADVANCE_COMMAND_INVALID"||calls!==0){
    throw new Error("Runtime accepted a client-supplied actor/order in turn advancement: "+JSON.stringify(body));
  }
});


Deno.test("Automatic GM Runtime preserves the Orchestrator's structured rejection code", async () => {
  const requestId = "b9000000-0000-4000-8000-000000000001";
  const operationId = requestId;
  const gmToken = "permanent-gm-access-token-for-orchestrator-error-test";
  const runtime = createRuntimeHandler({
    env: runtimeEnv({} as JsonWebKey),
    now: () => NOW,
    fetch: async (input) => {
      const url = String(input);
      if (url.endsWith("/auth/v1/user")) {
        return json({ id: USER_ID, is_anonymous: false });
      }
      if (url.endsWith("/rest/v1/rpc/dnd_get_gm_player_roster_v1")) {
        return json({
          room_id: ROOM_ID,
          players: [{ id: "a2000000-0000-4000-8000-000000000001", display_name: "Raziel" }],
        });
      }
      if (url.endsWith("/functions/v1/gm-orchestrator")) {
        return json({
          protocol: "GM_ORCHESTRATOR_V1",
          ok: false,
          error: { code: "narrative_scene_quality_rejected" },
        }, 422);
      }
      throw new Error("Unexpected Runtime dependency in Orchestrator error test: " + url);
    },
  });

  const response = await runtime(makeGmNarrativeRequest(
    makeGmNarrativeCommand({
      requestId,
      operationId,
      gmKey: "server-only-room-gm-key-for-runtime-error-test",
    }),
    gmToken,
  ));
  const body = await response.json();
  if (response.status !== 502 ||
      body.protocol !== "GM_GAME_RESULT_V1" ||
      body.status !== "failure" ||
      body.error_code !== "NARRATIVE_ORCHESTRATOR_NARRATIVE_SCENE_QUALITY_REJECTED") {
    throw new Error("Runtime hid the Orchestrator's structured failure code: " + JSON.stringify(body));
  }
});

Deno.test("Player Barbarian Rage receipt is signed to Combat Owner and bound to the authenticated room member", async () => {
  const pair=await makeSigningPair();
  const owner=await makeOwnerHandler(pair.publicJwk);
  const playerMemberId="a2000000-0000-4000-8000-000000000004";
  const receiptId="a3000000-0000-4000-8000-000000000004";
  const requestId="a4000000-0000-4000-8000-000000000004";
  const operationId="a5000000-0000-4000-8000-000000000004";
  const encounterRevision=7;
  const ownerEnvelopeCapture:{value:Record<string,unknown>|null}={value:null};
  const runtime=createRuntimeHandler({
    env:runtimeEnv(pair.privateJwk),
    now:()=>NOW,
    randomUUID:()=>"a6000000-0000-4000-8000-000000000004",
    fetch:async(input,init)=>{
      const url=String(input);
      if(url.endsWith("/auth/v1/user")) return json({id:USER_ID,is_anonymous:true});
      if(url.endsWith("/rest/v1/rpc/s02_get_runtime_membership_v1")){
        const args=JSON.parse(String(init?.body||"{}"));
        if(args.p_code!=="ROOM01") throw new Error("Barbarian Rage membership used a different room code.");
        return json({status:"member",room_id:ROOM_ID,member_id:playerMemberId,room_code:"ROOM01",role:"player"});
      }
      if(url.endsWith("/rest/v1/rpc/gm_v5_get_room_scope_v1")){
        const args=JSON.parse(String(init?.body||"{}"));
        if(args.p_room_id!==ROOM_ID) throw new Error("Barbarian Rage scope lookup used a different room.");
        return json({status:"found",room_id:ROOM_ID,world_id:WORLD_ID,campaign_id:CAMPAIGN_ID});
      }
      if(url.endsWith("/rest/v1/rpc/gm_v5_get_active_encounter_v1")){
        return json({status:"found",encounter:{encounter_id:ENCOUNTER_ID,status:"active",revision:encounterRevision}});
      }
      if(url.endsWith("/rest/v1/rpc/gm_v5_get_runtime_verification_key_v1")){
        return json({
          status:"active",key_id:"runtime-key-01",algorithm:"ES256",
          public_jwk:pair.publicJwk,not_before_ms:NOW-60_000,not_after_ms:null,
        });
      }
      if(url.endsWith("/functions/v1/gm-v5-combat-owner")){
        ownerEnvelopeCapture.value=JSON.parse(String(init?.body||"{}"));
        return await owner.handler(new Request(url,{
          method:init?.method,headers:init?.headers,body:init?.body,
        }));
      }
      throw new Error("Unexpected Runtime Barbarian Rage dependency: "+url);
    },
  });
  const command={
    protocol:"GM_GAME_COMMAND_V1",
    action:"apply_class_feature_receipt",
    request_id:requestId,
    operation_id:operationId,
    idempotency_key:"barbarian-rage:"+receiptId,
    command_type:"combat.class_feature.receipt.apply",
    expected_revisions:{combat:encounterRevision},
    payload:{encounter_id:ENCOUNTER_ID,expected_revision:encounterRevision,receipt_id:receiptId,feature_key:"barbarian_rage"},
    room_auth:{room_code:"ROOM01"},
  };
  const response=await runtime(new Request("https://edge.example/functions/v1/gm-v5-runtime",{
    method:"POST",
    headers:{
      Origin:"https://game.example",
      Authorization:"Bearer permanent-player-token",
      "Content-Type":"application/json",
    },
    body:JSON.stringify(command),
  }));
  const body=await response.json();
  if(response.status!==200||body.protocol!=="GM_GAME_RESULT_V1"||body.status!=="committed"||
     body.receipt_id!==receiptId||body.feature_key!=="barbarian_rage"||
     body.feature_outcome!=="started"||body.active!==true||body.damage_bonus!==2){
    throw new Error("Player Barbarian Rage receipt did not reach Combat Owner: "+JSON.stringify(body));
  }
  const applied=owner.calls.filter(call=>call.name==="class_feature_receipt_apply");
  if(applied.length!==1) throw new Error("Combat Owner did not consume exactly one Barbarian Rage receipt.");
  const args=applied[0].args;
  if(args.p_room_id!==ROOM_ID||args.p_world_id!==WORLD_ID||args.p_campaign_id!==CAMPAIGN_ID||
     args.p_encounter_id!==ENCOUNTER_ID||args.p_expected_revision!==encounterRevision||
     args.p_user_id!==USER_ID||args.p_member_id!==playerMemberId||
     args.p_receipt_id!==receiptId||args.p_operation_id!==operationId||
     args.p_idempotency_key!=="barbarian-rage:"+receiptId){
    throw new Error("Combat Owner received an incorrect Barbarian Rage receipt binding: "+JSON.stringify(args));
  }
  const envelope=ownerEnvelopeCapture.value||{};
  const signedRequest=(envelope.request||{}) as Record<string,unknown>;
  const signedPayload=(signedRequest.payload||{}) as Record<string,unknown>;
  const auth=(signedRequest.authorization_context||{}) as Record<string,unknown>;
  if(JSON.stringify(Object.keys(signedPayload).sort())!==
       JSON.stringify(["encounter_id","expected_revision","feature_key","receipt_id"])||
     signedRequest.actor_id!=="player:"+playerMemberId||
     signedRequest.command_type!=="combat.class_feature.receipt.apply"||
     JSON.stringify(auth.capabilities)!==JSON.stringify(["combat.class_feature.receipt.apply"])||
     signedPayload.feature_key!=="barbarian_rage"){
    throw new Error("Runtime signed untrusted class-feature values or omitted the dedicated capability: "+JSON.stringify(envelope));
  }
});


Deno.test("Player Second Wind receipt is signed to Combat Owner and bound to the authenticated room member", async () => {
  const pair=await makeSigningPair();
  const owner=await makeOwnerHandler(pair.publicJwk);
  const playerMemberId="a2000000-0000-4000-8000-000000000002";
  const receiptId="a3000000-0000-4000-8000-000000000002";
  const requestId="a4000000-0000-4000-8000-000000000002";
  const operationId="a5000000-0000-4000-8000-000000000002";
  const encounterRevision=7;
  const ownerEnvelopeCapture:{value:Record<string,unknown>|null}={value:null};
  const runtime=createRuntimeHandler({
    env:runtimeEnv(pair.privateJwk),
    now:()=>NOW,
    randomUUID:()=>"a6000000-0000-4000-8000-000000000002",
    fetch:async(input,init)=>{
      const url=String(input);
      if(url.endsWith("/auth/v1/user")) return json({id:USER_ID,is_anonymous:true});
      if(url.endsWith("/rest/v1/rpc/s02_get_runtime_membership_v1")){
        const args=JSON.parse(String(init?.body||"{}"));
        if(args.p_code!=="ROOM01") throw new Error("Second Wind membership used a different room code.");
        return json({status:"member",room_id:ROOM_ID,member_id:playerMemberId,room_code:"ROOM01",role:"player"});
      }
      if(url.endsWith("/rest/v1/rpc/gm_v5_get_room_scope_v1")){
        const args=JSON.parse(String(init?.body||"{}"));
        if(args.p_room_id!==ROOM_ID) throw new Error("Second Wind scope lookup used a different room.");
        return json({status:"found",room_id:ROOM_ID,world_id:WORLD_ID,campaign_id:CAMPAIGN_ID});
      }
      if(url.endsWith("/rest/v1/rpc/gm_v5_get_active_encounter_v1")){
        return json({status:"found",encounter:{encounter_id:ENCOUNTER_ID,status:"active",revision:encounterRevision}});
      }
      if(url.endsWith("/rest/v1/rpc/gm_v5_get_runtime_verification_key_v1")){
        return json({
          status:"active",key_id:"runtime-key-01",algorithm:"ES256",
          public_jwk:pair.publicJwk,not_before_ms:NOW-60_000,not_after_ms:null,
        });
      }
      if(url.endsWith("/functions/v1/gm-v5-combat-owner")){
        ownerEnvelopeCapture.value=JSON.parse(String(init?.body||"{}"));
        return await owner.handler(new Request(url,{
          method:init?.method,headers:init?.headers,body:init?.body,
        }));
      }
      throw new Error("Unexpected Runtime Second Wind dependency: "+url);
    },
  });
  const command={
    protocol:"GM_GAME_COMMAND_V1",
    action:"apply_class_feature_receipt",
    request_id:requestId,
    operation_id:operationId,
    idempotency_key:"second-wind:"+receiptId,
    command_type:"combat.class_feature.receipt.apply",
    expected_revisions:{combat:encounterRevision},
    payload:{encounter_id:ENCOUNTER_ID,expected_revision:encounterRevision,receipt_id:receiptId},
    room_auth:{room_code:"ROOM01"},
  };
  const response=await runtime(new Request("https://edge.example/functions/v1/gm-v5-runtime",{
    method:"POST",
    headers:{
      Origin:"https://game.example",
      Authorization:"Bearer permanent-player-token",
      "Content-Type":"application/json",
    },
    body:JSON.stringify(command),
  }));
  const body=await response.json();
  if(response.status!==200||body.protocol!=="GM_GAME_RESULT_V1"||body.status!=="committed"||
     body.receipt_id!==receiptId||body.feature_outcome!=="healing"||
     body.healing_amount!==5||body.healed_amount!==5){
    throw new Error("Player Second Wind receipt did not reach Combat Owner: "+JSON.stringify(body));
  }
  const applied=owner.calls.filter(call=>call.name==="class_feature_receipt_apply");
  if(applied.length!==1) throw new Error("Combat Owner did not consume exactly one Second Wind receipt.");
  const args=applied[0].args;
  if(args.p_room_id!==ROOM_ID||args.p_world_id!==WORLD_ID||args.p_campaign_id!==CAMPAIGN_ID||
     args.p_encounter_id!==ENCOUNTER_ID||args.p_expected_revision!==encounterRevision||
     args.p_user_id!==USER_ID||args.p_member_id!==playerMemberId||
     args.p_receipt_id!==receiptId||args.p_operation_id!==operationId||
     args.p_idempotency_key!=="second-wind:"+receiptId){
    throw new Error("Combat Owner received an incorrect Second Wind receipt binding: "+JSON.stringify(args));
  }
  const envelope=ownerEnvelopeCapture.value||{};
  const signedRequest=(envelope.request||{}) as Record<string,unknown>;
  const signedPayload=(signedRequest.payload||{}) as Record<string,unknown>;
  const auth=(signedRequest.authorization_context||{}) as Record<string,unknown>;
  if(JSON.stringify(Object.keys(signedPayload).sort())!==
       JSON.stringify(["encounter_id","expected_revision","receipt_id"])||
     signedRequest.actor_id!=="player:"+playerMemberId||
     signedRequest.command_type!=="combat.class_feature.receipt.apply"||
     JSON.stringify(auth.capabilities)!==JSON.stringify(["combat.class_feature.receipt.apply"])){
    throw new Error("Runtime signed untrusted class-feature values or omitted the dedicated capability: "+JSON.stringify(envelope));
  }
});

Deno.test("Player Paladin Lay on Hands receipt is signed to Combat Owner and bound to the authenticated room member", async () => {
  const pair=await makeSigningPair();
  const owner=await makeOwnerHandler(pair.publicJwk);
  const playerMemberId="a2000000-0000-4000-8000-000000000003";
  const receiptId="a3000000-0000-4000-8000-000000000003";
  const requestId="a4000000-0000-4000-8000-000000000003";
  const operationId="a5000000-0000-4000-8000-000000000003";
  const encounterRevision=7;
  const ownerEnvelopeCapture:{value:Record<string,unknown>|null}={value:null};
  const runtime=createRuntimeHandler({
    env:runtimeEnv(pair.privateJwk),
    now:()=>NOW,
    randomUUID:()=>"a6000000-0000-4000-8000-000000000003",
    fetch:async(input,init)=>{
      const url=String(input);
      if(url.endsWith("/auth/v1/user")) return json({id:USER_ID,is_anonymous:true});
      if(url.endsWith("/rest/v1/rpc/s02_get_runtime_membership_v1")){
        const args=JSON.parse(String(init?.body||"{}"));
        if(args.p_code!=="ROOM01") throw new Error("Paladin Lay on Hands membership used a different room code.");
        return json({status:"member",room_id:ROOM_ID,member_id:playerMemberId,room_code:"ROOM01",role:"player"});
      }
      if(url.endsWith("/rest/v1/rpc/gm_v5_get_room_scope_v1")){
        const args=JSON.parse(String(init?.body||"{}"));
        if(args.p_room_id!==ROOM_ID) throw new Error("Paladin Lay on Hands scope lookup used a different room.");
        return json({status:"found",room_id:ROOM_ID,world_id:WORLD_ID,campaign_id:CAMPAIGN_ID});
      }
      if(url.endsWith("/rest/v1/rpc/gm_v5_get_active_encounter_v1")){
        return json({status:"found",encounter:{encounter_id:ENCOUNTER_ID,status:"active",revision:encounterRevision}});
      }
      if(url.endsWith("/rest/v1/rpc/gm_v5_get_runtime_verification_key_v1")){
        return json({
          status:"active",key_id:"runtime-key-01",algorithm:"ES256",
          public_jwk:pair.publicJwk,not_before_ms:NOW-60_000,not_after_ms:null,
        });
      }
      if(url.endsWith("/functions/v1/gm-v5-combat-owner")){
        ownerEnvelopeCapture.value=JSON.parse(String(init?.body||"{}"));
        return await owner.handler(new Request(url,{
          method:init?.method,headers:init?.headers,body:init?.body,
        }));
      }
      throw new Error("Unexpected Runtime Paladin Lay on Hands dependency: "+url);
    },
  });
  const command={
    protocol:"GM_GAME_COMMAND_V1",
    action:"apply_class_feature_receipt",
    request_id:requestId,
    operation_id:operationId,
    idempotency_key:"lay-on-hands:"+receiptId,
    command_type:"combat.class_feature.receipt.apply",
    expected_revisions:{combat:encounterRevision},
    payload:{encounter_id:ENCOUNTER_ID,expected_revision:encounterRevision,receipt_id:receiptId,feature_key:"lay_on_hands"},
    room_auth:{room_code:"ROOM01"},
  };
  const response=await runtime(new Request("https://edge.example/functions/v1/gm-v5-runtime",{
    method:"POST",
    headers:{
      Origin:"https://game.example",
      Authorization:"Bearer permanent-player-token",
      "Content-Type":"application/json",
    },
    body:JSON.stringify(command),
  }));
  const body=await response.json();
  if(response.status!==200||body.protocol!=="GM_GAME_RESULT_V1"||body.status!=="committed"||
     body.receipt_id!==receiptId||body.feature_outcome!=="healing"||
     body.healing_amount!==7||body.healed_amount!==7||body.feature_key!=="lay_on_hands"){
    throw new Error("Player Paladin Lay on Hands receipt did not reach Combat Owner: "+JSON.stringify(body));
  }
  const applied=owner.calls.filter(call=>call.name==="lay_on_hands_receipt_apply");
  if(applied.length!==1) throw new Error("Combat Owner did not consume exactly one Paladin Lay on Hands receipt.");
  const args=applied[0].args;
  if(args.p_room_id!==ROOM_ID||args.p_world_id!==WORLD_ID||args.p_campaign_id!==CAMPAIGN_ID||
     args.p_encounter_id!==ENCOUNTER_ID||args.p_expected_revision!==encounterRevision||
     args.p_user_id!==USER_ID||args.p_member_id!==playerMemberId||
     args.p_receipt_id!==receiptId||args.p_operation_id!==operationId||
     args.p_idempotency_key!=="lay-on-hands:"+receiptId){
    throw new Error("Combat Owner received an incorrect Paladin Lay on Hands receipt binding: "+JSON.stringify(args));
  }
  const envelope=ownerEnvelopeCapture.value||{};
  const signedRequest=(envelope.request||{}) as Record<string,unknown>;
  const signedPayload=(signedRequest.payload||{}) as Record<string,unknown>;
  const auth=(signedRequest.authorization_context||{}) as Record<string,unknown>;
  if(JSON.stringify(Object.keys(signedPayload).sort())!==
       JSON.stringify(["encounter_id","expected_revision","feature_key","receipt_id"])||
     signedRequest.actor_id!=="player:"+playerMemberId||
     signedRequest.command_type!=="combat.class_feature.receipt.apply"||
     JSON.stringify(auth.capabilities)!==JSON.stringify(["combat.class_feature.receipt.apply"])){
    throw new Error("Runtime signed untrusted class-feature values or omitted the dedicated capability: "+JSON.stringify(envelope));
  }
});

Deno.test("Player Second Wind Runtime command rejects client-supplied healing values before Auth", async () => {
  let calls=0;
  const runtime=createRuntimeHandler({
    env:runtimeEnv({} as JsonWebKey),
    fetch:async()=>{calls+=1;throw new Error("Invalid class-feature command must be rejected before dependencies.");},
  });
  const response=await runtime(new Request("https://edge.example/functions/v1/gm-v5-runtime",{
    method:"POST",
    headers:{Origin:"https://game.example",Authorization:"Bearer permanent-player-token","Content-Type":"application/json"},
    body:JSON.stringify({
      protocol:"GM_GAME_COMMAND_V1",action:"apply_class_feature_receipt",
      request_id:"a7000000-0000-4000-8000-000000000002",
      operation_id:"a8000000-0000-4000-8000-000000000002",
      idempotency_key:"second-wind:tamper",
      command_type:"combat.class_feature.receipt.apply",
      expected_revisions:{combat:7},
      room_auth:{room_code:"ROOM01"},
      payload:{
        encounter_id:ENCOUNTER_ID,expected_revision:7,
        receipt_id:"a9000000-0000-4000-8000-000000000002",
        healing_amount:99999,
      },
    }),
  }));
  const body=await response.json();
  if(response.status!==400||body.error_code!=="COMBAT_CLASS_FEATURE_RECEIPT_COMMAND_INVALID"||calls!==0){
    throw new Error("Runtime accepted client healing values in a class-feature receipt: "+JSON.stringify(body));
  }
});


Deno.test("Player 2014 healing spell receipt is signed to Combat Owner and bound to the authenticated room member", async () => {
  const pair=await makeSigningPair();
  const owner=await makeOwnerHandler(pair.publicJwk);
  const playerMemberId="a2000000-0000-4000-8000-000000000020";
  const receiptId="a3000000-0000-4000-8000-000000000020";
  const requestId="a4000000-0000-4000-8000-000000000020";
  const operationId="a5000000-0000-4000-8000-000000000020";
  const encounterRevision=7;
  const characterRevision=4;
  const turnRevision=9;
  const ownerEnvelopeCapture:{value:Record<string,unknown>|null}={value:null};
  const runtime=createRuntimeHandler({
    env:runtimeEnv(pair.privateJwk),
    now:()=>NOW,
    randomUUID:()=>"a6000000-0000-4000-8000-000000000020",
    fetch:async(input,init)=>{
      const url=String(input);
      if(url.endsWith("/auth/v1/user")) return json({id:USER_ID,is_anonymous:false});
      if(url.endsWith("/rest/v1/rpc/s02_get_runtime_membership_v1")){
        const args=JSON.parse(String(init?.body||"{}"));
        if(args.p_code!=="ROOM01") throw new Error("Healing spell membership used a different room code.");
        return json({status:"member",room_id:ROOM_ID,member_id:playerMemberId,room_code:"ROOM01",role:"player"});
      }
      if(url.endsWith("/rest/v1/rpc/gm_v5_get_room_scope_v1")){
        const args=JSON.parse(String(init?.body||"{}"));
        if(args.p_room_id!==ROOM_ID) throw new Error("Healing spell scope lookup used a different room.");
        return json({status:"found",room_id:ROOM_ID,world_id:WORLD_ID,campaign_id:CAMPAIGN_ID});
      }
      if(url.endsWith("/rest/v1/rpc/gm_v5_get_runtime_verification_key_v1")){
        const runtimePublicJwk={...pair.privateJwk} as JsonWebKey & {d?:string};
        delete runtimePublicJwk.d;
        runtimePublicJwk.key_ops=["verify"];
        return json({
          status:"active",
          key_id:"runtime-key-01",
          algorithm:"ES256",
          public_jwk:runtimePublicJwk,
        });
      }
      if(url.endsWith("/rest/v1/rpc/gm_v5_get_active_encounter_v1")){
        return json({status:"found",encounter:{
          encounter_id:ENCOUNTER_ID,status:"active",revision:encounterRevision,created_by:USER_ID,
        }});
      }
      if(url.endsWith("/functions/v1/gm-v5-combat-owner")){
        ownerEnvelopeCapture.value=JSON.parse(String(init?.body||"{}"));
        return await owner.handler(new Request(url,{
          method:init?.method,headers:init?.headers,body:init?.body,
        }));
      }
      throw new Error("Unexpected Runtime healing spell dependency: "+url);
    },
  });
  const command={
    protocol:"GM_GAME_COMMAND_V1",
    action:"apply_spell_receipt",
    request_id:requestId,
    operation_id:operationId,
    idempotency_key:"spell-healing:"+receiptId,
    command_type:"combat.spell.receipt.apply",
    expected_revisions:{combat:encounterRevision},
    payload:{
      encounter_id:ENCOUNTER_ID,
      expected_revision:encounterRevision,
      expected_character_revision:characterRevision,
      expected_turn_revision:turnRevision,
      spell_id:"healing_word",
      slot_level:1,
      receipt_id:receiptId,
    },
    room_auth:{room_code:"ROOM01"},
  };
  const response=await runtime(new Request("https://edge.example/functions/v1/gm-v5-runtime",{
    method:"POST",
    headers:{
      Origin:"https://game.example",
      Authorization:"Bearer permanent-player-token",
      "Content-Type":"application/json",
    },
    body:JSON.stringify(command),
  }));
  const body=await response.json();
  if(response.status!==200||body.protocol!=="GM_GAME_RESULT_V1"||body.status!=="committed"||
     body.receipt_id!==receiptId||body.spell_id!=="healing_word"||body.slot_level!==1){
    throw new Error("Player healing spell receipt did not reach Combat Owner: "+JSON.stringify(body));
  }
  const applied=owner.calls.filter(call=>call.name==="spell_cast");
  if(applied.length!==1) throw new Error("Combat Owner did not consume exactly one player healing spell receipt.");
  const args=applied[0].args;
  if(args.p_room_id!==ROOM_ID||args.p_world_id!==WORLD_ID||args.p_campaign_id!==CAMPAIGN_ID||
     args.p_encounter_id!==ENCOUNTER_ID||args.p_expected_revision!==encounterRevision||
     args.p_gm_user_id!==USER_ID||args.p_caster_member_id!==playerMemberId||
     args.p_expected_character_revision!==characterRevision||args.p_expected_turn_revision!==turnRevision||
     args.p_spell_id!=="healing_word"||args.p_slot_level!==1||
     args.p_s02_receipt_id!==receiptId||args.p_operation_id!==operationId||
     args.p_idempotency_key!=="spell-healing:"+receiptId){
    throw new Error("Combat Owner received an incorrect player healing spell receipt binding: "+JSON.stringify(args));
  }
  const envelope=ownerEnvelopeCapture.value||{};
  const signedRequest=(envelope.request||{}) as Record<string,unknown>;
  const signedPayload=(signedRequest.payload||{}) as Record<string,unknown>;
  const auth=(signedRequest.authorization_context||{}) as Record<string,unknown>;
  const expectedPayloadKeys=[
    "caster_member_id","encounter_id","expected_character_revision","expected_revision",
    "expected_turn_revision","gm_user_id","receipt_id","slot_level","spell_id",
  ];
  if(JSON.stringify(Object.keys(signedPayload).sort())!==JSON.stringify(expectedPayloadKeys)||
     signedRequest.actor_id!=="player:"+playerMemberId||
     signedRequest.command_type!=="combat.spell.receipt.apply"||
     JSON.stringify(auth.capabilities)!==JSON.stringify(["combat.spell.receipt.apply"])||
     signedPayload.gm_user_id!==USER_ID||
     signedPayload.caster_member_id!==playerMemberId){
    throw new Error("Runtime did not sign a strictly bound player spell receipt: "+JSON.stringify(envelope));
  }
});

Deno.test("Player healing spell receipt rejects client-supplied healing totals before Auth", async () => {
  let dependencyCalls=0;
  const runtime=createRuntimeHandler({
    env:runtimeEnv({} as JsonWebKey),
    fetch:async()=>{dependencyCalls+=1;throw new Error("Invalid healing command must be rejected before dependencies.");},
  });
  const response=await runtime(new Request("https://edge.example/functions/v1/gm-v5-runtime",{
    method:"POST",
    headers:{Origin:"https://game.example",Authorization:"Bearer permanent-player-token","Content-Type":"application/json"},
    body:JSON.stringify({
      protocol:"GM_GAME_COMMAND_V1",
      action:"apply_spell_receipt",
      request_id:"a4000000-0000-4000-8000-000000000021",
      operation_id:"a5000000-0000-4000-8000-000000000021",
      idempotency_key:"spell-healing:invalid-client-total",
      command_type:"combat.spell.receipt.apply",
      expected_revisions:{combat:7},
      payload:{
        encounter_id:ENCOUNTER_ID,expected_revision:7,expected_character_revision:4,
        expected_turn_revision:9,spell_id:"cure_wounds",slot_level:2,
        receipt_id:"a3000000-0000-4000-8000-000000000021",healing_total:999,
      },
      room_auth:{room_code:"ROOM01"},
    }),
  }));
  const body=await response.json();
  if(response.status!==400||body.error_code!=="COMBAT_SPELL_RECEIPT_COMMAND_INVALID"||dependencyCalls!==0){
    throw new Error("Runtime accepted a client-supplied healing total: "+JSON.stringify(body));
  }
});



Deno.test("Combat Owner enforces signed GM opportunity attack read and atomic resolve capabilities", async () => {
  const pair=await makeSigningPair();
  const owner=await makeOwnerHandler(pair.publicJwk);

  const queryRequest=await makeOwnerEnvelope(pair,"query_opportunity_attacks",{
    encounter_id:ENCOUNTER_ID,
  });
  const queryResponse=await owner.handler(queryRequest);
  const queryBody=await queryResponse.json();
  if(queryResponse.status!==200||queryBody.status!=="pending"||
     queryBody.encounter_id!==ENCOUNTER_ID||
     !Array.isArray(queryBody.windows)||queryBody.windows.length!==1){
    throw new Error("Combat Owner failed to expose the signed GM opportunity attack window: "+JSON.stringify(queryBody));
  }
  const queryCalls=owner.calls.filter(call=>call.name==="opportunity_attack_query");
  if(queryCalls.length!==1||
     queryCalls[0].args.p_room_id!==ROOM_ID||
     queryCalls[0].args.p_encounter_id!==ENCOUNTER_ID||
     queryCalls[0].args.p_gm_user_id!==USER_ID){
    throw new Error("Combat Owner opportunity query was not bound to the authenticated GM and room.");
  }

  const windowId="a8000000-0000-4000-8000-000000000001";
  const resolveRequest=await makeOwnerEnvelope(pair,"resolve_opportunity_attack",{
    encounter_id:ENCOUNTER_ID,expected_revision:8,window_id:windowId,decision:"attack",
  });
  const resolveSigned=(await resolveRequest.clone().json()) as Record<string,unknown>;
  const resolveResponse=await owner.handler(resolveRequest);
  const resolveBody=await resolveResponse.json();
  if(resolveResponse.status!==200||resolveBody.status!=="committed"||
     resolveBody.window_resolved!==windowId||
     resolveBody.attack_result?.attack_type!=="opportunity_attack"||
     resolveBody.continuation?.status!=="committed"){
    throw new Error("Combat Owner failed to resolve a signed GM opportunity attack: "+JSON.stringify(resolveBody));
  }
  const resolveCalls=owner.calls.filter(call=>call.name==="opportunity_attack_resolve");
  if(resolveCalls.length!==1||
     resolveCalls[0].args.p_room_id!==ROOM_ID||
     resolveCalls[0].args.p_world_id!==WORLD_ID||
     resolveCalls[0].args.p_campaign_id!==CAMPAIGN_ID||
     resolveCalls[0].args.p_encounter_id!==ENCOUNTER_ID||
     resolveCalls[0].args.p_expected_revision!==8||
     resolveCalls[0].args.p_gm_user_id!==USER_ID||
     resolveCalls[0].args.p_window_id!==windowId||
     resolveCalls[0].args.p_decision!=="attack"){
    throw new Error("Combat Owner forwarded an unbound opportunity attack decision.");
  }
  const querySigned=(await (await makeOwnerEnvelope(pair,"query_opportunity_attacks",{
    encounter_id:ENCOUNTER_ID,
  })).json() as Record<string,unknown>);
  const signedRequest=(resolveSigned.request||{}) as Record<string,unknown>;
  const auth=(signedRequest.authorization_context||{}) as Record<string,unknown>;
  const signedPayload=(signedRequest.payload||{}) as Record<string,unknown>;
  if(querySigned.action!=="query_opportunity_attacks"||
     signedRequest.actor_id!=="gm:"+USER_ID||
     signedRequest.command_type!=="combat.opportunity_attack.resolve"||
     JSON.stringify(auth.capabilities)!==JSON.stringify(["combat.encounter.query","combat.opportunity_attack.resolve"])||
     JSON.stringify(Object.keys(signedPayload).sort())!==
       JSON.stringify(["decision","encounter_id","expected_revision","window_id"])){
    throw new Error("Combat Owner opportunity attack request was not signed with the narrow GM capability.");
  }
});

Deno.test("Runtime signs the GM opportunity window query and returns pending movement state", async () => {
  const pair=await makeSigningPair();
  const owner=await makeOwnerHandler(pair.publicJwk);
  const requestId="a1000000-0000-4000-8000-000000000031";
  const operationId="a2000000-0000-4000-8000-000000000031";
  const signedEnvelopeCapture:{value:Record<string,unknown>|null}={value:null};
  const runtime=createRuntimeHandler({
    env:runtimeEnv(pair.privateJwk),
    now:()=>NOW,
    randomUUID:()=>"a3000000-0000-4000-8000-000000000031",
    fetch:async(input,init)=>{
      const url=String(input);
      if(url.endsWith("/auth/v1/user"))return json({id:USER_ID,is_anonymous:false});
      if(url.endsWith("/rest/v1/rpc/dnd_get_gm_player_roster_v1")){
        const args=JSON.parse(String(init?.body||"{}"));
        if(args.p_room_code!=="ROOM01"||args.p_gm_key!=="g".repeat(32))
          throw new Error("OA query did not authenticate the GM room.");
        return json({room_id:ROOM_ID,players:[{id:"a1000000-0000-4000-8000-000000000001",display_name:"Raziel"}]});
      }
      if(url.endsWith("/rest/v1/rpc/gm_v5_get_room_scope_v1"))
        return json({status:"found",room_id:ROOM_ID,world_id:WORLD_ID,campaign_id:CAMPAIGN_ID});
      if(url.endsWith("/rest/v1/rpc/gm_v5_get_runtime_verification_key_v1"))
        return json({status:"active",key_id:"runtime-key-01",algorithm:"ES256",
          public_jwk:pair.publicJwk,not_before_ms:NOW-60_000,not_after_ms:null});
      if(url.endsWith("/functions/v1/gm-v5-combat-owner")){
        signedEnvelopeCapture.value=JSON.parse(String(init?.body||"{}"));
        return await owner.handler(new Request(url,{method:init?.method,headers:init?.headers,body:init?.body}));
      }
      throw new Error("Unexpected OA query Runtime dependency: "+url);
    },
  });
  const command={
    protocol:"GM_GAME_COMMAND_V1",action:"query_opportunity_attacks",
    request_id:requestId,operation_id:operationId,
    command_type:"combat.opportunity_attacks.query",
    room_auth:{room_code:"ROOM01",gm_key:"g".repeat(32)},
    payload:{encounter_id:ENCOUNTER_ID},
  };
  const response=await runtime(new Request("https://edge.example/functions/v1/gm-v5-runtime",{
    method:"POST",
    headers:{Origin:"https://game.example",Authorization:"Bearer permanent-gm-token","Content-Type":"application/json"},
    body:JSON.stringify(command),
  }));
  const body=await response.json();
  if(response.status!==200||body.protocol!=="GM_GAME_RESULT_V1"||
     body.status!=="pending"||
     body.pending_opportunity_attacks?.windows?.length!==1){
    throw new Error("Runtime failed to return pending opportunity attack windows to the GM: "+JSON.stringify(body));
  }
  const calls=owner.calls.filter(call=>call.name==="opportunity_attack_query");
  if(calls.length!==1||calls[0].args.p_room_id!==ROOM_ID||
     calls[0].args.p_encounter_id!==ENCOUNTER_ID||calls[0].args.p_gm_user_id!==USER_ID){
    throw new Error("Runtime query did not reach the room-bound Combat Owner query.");
  }
  const envelope=signedEnvelopeCapture.value||{};
  const signedRequest=(envelope.request||{}) as Record<string,unknown>;
  const payload=(signedRequest.payload||{}) as Record<string,unknown>;
  const auth=(signedRequest.authorization_context||{}) as Record<string,unknown>;
  if(envelope.action!=="query_opportunity_attacks"||
     signedRequest.actor_id!=="gm:"+USER_ID||
     signedRequest.command_type!=="combat.opportunity_attacks.query"||
     JSON.stringify(Object.keys(payload).sort())!==JSON.stringify(["encounter_id"])||
     JSON.stringify(auth.capabilities)!==JSON.stringify(["combat.encounter.query","combat.opportunity_attacks.query"])){
    throw new Error("Runtime signed an invalid OA query Owner request: "+JSON.stringify(envelope));
  }
});

Deno.test("Runtime signs GM attack/pass decision and forwards only window identity and choice", async () => {
  const pair=await makeSigningPair();
  const owner=await makeOwnerHandler(pair.publicJwk);
  const requestId="a1000000-0000-4000-8000-000000000041";
  const operationId="a2000000-0000-4000-8000-000000000041";
  const expectedRevision=8;
  const windowId="a8000000-0000-4000-8000-000000000041";
  const signedEnvelopeCapture:{value:Record<string,unknown>|null}={value:null};
  const runtime=createRuntimeHandler({
    env:runtimeEnv(pair.privateJwk),
    now:()=>NOW,
    randomUUID:()=>"a3000000-0000-4000-8000-000000000041",
    fetch:async(input,init)=>{
      const url=String(input);
      if(url.endsWith("/auth/v1/user"))return json({id:USER_ID,is_anonymous:false});
      if(url.endsWith("/rest/v1/rpc/dnd_get_gm_player_roster_v1")){
        const args=JSON.parse(String(init?.body||"{}"));
        if(args.p_room_code!=="ROOM01"||args.p_gm_key!=="g".repeat(32))
          throw new Error("OA resolution did not authenticate the GM room.");
        return json({room_id:ROOM_ID,players:[{id:"a1000000-0000-4000-8000-000000000001",display_name:"Raziel"}]});
      }
      if(url.endsWith("/rest/v1/rpc/gm_v5_get_room_scope_v1"))
        return json({status:"found",room_id:ROOM_ID,world_id:WORLD_ID,campaign_id:CAMPAIGN_ID});
      if(url.endsWith("/rest/v1/rpc/gm_v5_get_active_encounter_v1"))
        return json({status:"found",encounter:{encounter_id:ENCOUNTER_ID,status:"active",revision:expectedRevision}});
      if(url.endsWith("/rest/v1/rpc/gm_v5_get_runtime_verification_key_v1"))
        return json({status:"active",key_id:"runtime-key-01",algorithm:"ES256",
          public_jwk:pair.publicJwk,not_before_ms:NOW-60_000,not_after_ms:null});
      if(url.endsWith("/functions/v1/gm-v5-combat-owner")){
        signedEnvelopeCapture.value=JSON.parse(String(init?.body||"{}"));
        return await owner.handler(new Request(url,{method:init?.method,headers:init?.headers,body:init?.body}));
      }
      throw new Error("Unexpected OA resolve Runtime dependency: "+url);
    },
  });
  const decision="pass";
  const command={
    protocol:"GM_GAME_COMMAND_V1",action:"resolve_opportunity_attack",
    request_id:requestId,operation_id:operationId,
    idempotency_key:"opportunity-attack:"+windowId+":"+operationId,
    command_type:"combat.opportunity_attack.resolve",
    expected_revisions:{combat:expectedRevision},
    room_auth:{room_code:"ROOM01",gm_key:"g".repeat(32)},
    payload:{encounter_id:ENCOUNTER_ID,expected_revision:expectedRevision,window_id:windowId,decision},
  };
  const response=await runtime(new Request("https://edge.example/functions/v1/gm-v5-runtime",{
    method:"POST",
    headers:{Origin:"https://game.example",Authorization:"Bearer permanent-gm-token","Content-Type":"application/json"},
    body:JSON.stringify(command),
  }));
  const body=await response.json();
  if(response.status!==200||body.protocol!=="GM_GAME_RESULT_V1"||
     body.status!=="committed"||body.continuation?.status!=="committed"){
    throw new Error("Runtime did not resolve the GM opportunity attack choice: "+JSON.stringify(body));
  }
  const calls=owner.calls.filter(call=>call.name==="opportunity_attack_resolve");
  if(calls.length!==1||
     calls[0].args.p_room_id!==ROOM_ID||calls[0].args.p_world_id!==WORLD_ID||
     calls[0].args.p_campaign_id!==CAMPAIGN_ID||calls[0].args.p_encounter_id!==ENCOUNTER_ID||
     calls[0].args.p_expected_revision!==expectedRevision||calls[0].args.p_gm_user_id!==USER_ID||
     calls[0].args.p_window_id!==windowId||calls[0].args.p_decision!==decision){
    throw new Error("Runtime forwarded an unbound opportunity attack decision.");
  }
  const envelope=signedEnvelopeCapture.value||{};
  const signedRequest=(envelope.request||{}) as Record<string,unknown>;
  const payload=(signedRequest.payload||{}) as Record<string,unknown>;
  const auth=(signedRequest.authorization_context||{}) as Record<string,unknown>;
  if(envelope.action!=="resolve_opportunity_attack"||
     signedRequest.actor_id!=="gm:"+USER_ID||
     signedRequest.command_type!=="combat.opportunity_attack.resolve"||
     JSON.stringify(Object.keys(payload).sort())!==
       JSON.stringify(["decision","encounter_id","expected_revision","window_id"])||
     JSON.stringify(auth.capabilities)!==JSON.stringify(["combat.encounter.query","combat.opportunity_attack.resolve"])||
     payload.decision!=="pass"||payload.window_id!==windowId){
    throw new Error("Runtime signed arbitrary attack data or omitted its scoped OA capability: "+JSON.stringify(envelope));
  }
});

Deno.test("Runtime rejects client-provided opportunity attack damage before Auth or signing", async () => {
  let calls=0;
  const runtime=createRuntimeHandler({
    env:runtimeEnv({} as JsonWebKey),
    fetch:async()=>{calls++;throw new Error("Tampered OA data must be rejected before dependencies.");},
  });
  const response=await runtime(new Request("https://edge.example/functions/v1/gm-v5-runtime",{
    method:"POST",
    headers:{Origin:"https://game.example",Authorization:"Bearer permanent-gm-token","Content-Type":"application/json"},
    body:JSON.stringify({
      protocol:"GM_GAME_COMMAND_V1",action:"resolve_opportunity_attack",
      request_id:"a1000000-0000-4000-8000-000000000051",
      operation_id:"a2000000-0000-4000-8000-000000000051",
      idempotency_key:"opportunity-attack:tamper",
      command_type:"combat.opportunity_attack.resolve",
      expected_revisions:{combat:8},
      room_auth:{room_code:"ROOM01",gm_key:"g".repeat(32)},
      payload:{
        encounter_id:ENCOUNTER_ID,expected_revision:8,
        window_id:"a8000000-0000-4000-8000-000000000051",
        decision:"attack",damage_total:9999,
      },
    }),
  }));
  const body=await response.json();
  if(response.status!==400||
     body.error_code!=="COMBAT_OPPORTUNITY_ATTACK_RESOLVE_COMMAND_INVALID"||calls!==0){
    throw new Error("Runtime accepted client-provided OA damage: "+JSON.stringify(body));
  }
});

Deno.test("GM Runtime signs the ordered area-save target list into the Owner digest", async () => {
  const pair = await makeSigningPair();
  const casterMemberId = "a1000000-0000-4000-8000-000000000091";
  const requestId = "b1000000-0000-4000-8000-000000000091";
  const operationId = "b2000000-0000-4000-8000-000000000091";
  const encounterId = "b3000000-0000-4000-8000-000000000091";
  const targetIds = ["npc:bandit-1","npc:guard-2"];
  const ownerEnvelopeCapture: { value: Record<string, unknown> | null } = { value: null };
  const gmToken = "permanent-gm-access-token-for-area-save";
  const gmKey = "room-gm-key-for-area-save-acceptance";
  const runtime = createRuntimeHandler({
    env: runtimeEnv(pair.privateJwk),
    now: () => NOW,
    randomUUID: () => "b4000000-0000-4000-8000-000000000091",
    fetch: async (input, init = {}) => {
      const url = String(input);
      const headers = new Headers(init.headers);
      if (url.endsWith("/auth/v1/user")) return json({ id: USER_ID, is_anonymous: false });
      if (url.endsWith("/rest/v1/rpc/dnd_get_gm_player_roster_v1")) {
        const args = JSON.parse(String(init.body || "{}")) as Record<string, unknown>;
        if (headers.get("authorization") !== "Bearer " + gmToken ||
            args.p_room_code !== "ROOM01" || args.p_gm_key !== gmKey) {
          throw new Error("Runtime did not validate GM room authority for area save cast.");
        }
        return json({ room_id: ROOM_ID, players: [{ id: casterMemberId, display_name: "Raziel" }] });
      }
      if (url.endsWith("/rest/v1/rpc/gm_v5_get_room_scope_v1")) {
        return json({ status: "found", room_id: ROOM_ID, world_id: WORLD_ID, campaign_id: CAMPAIGN_ID });
      }
      if (url.endsWith("/rest/v1/rpc/gm_v5_get_runtime_verification_key_v1")) {
        return json({
          status: "active", key_id: "runtime-key-01", algorithm: "ES256",
          public_jwk: pair.publicJwk, not_before_ms: NOW - 60_000, not_after_ms: null,
        });
      }
      if (url.endsWith("/functions/v1/gm-v5-combat-owner")) {
        ownerEnvelopeCapture.value = JSON.parse(String(init.body || "{}"));
        return json({
          protocol: "GM_OWNER_RESULT_V1",status: "committed",operation_id: operationId,
          resulting_revision: 8,committed_event_ids: ["c9000000-0000-4000-8000-000000000091"],
          receipt: { status: "committed",spell_id: "sword_burst",slot_level: 0 },
        });
      }
      throw new Error("Unexpected Runtime dependency in area-save test: " + url);
    },
  });
  const command = {
    protocol: "GM_GAME_COMMAND_V1",action: "cast_spell",
    request_id: requestId,operation_id: operationId,
    idempotency_key: "spell-area-save-cast:" + operationId,
    command_type: "combat.spell.cast",
    expected_revisions: { combat: 7 },
    room_auth: { room_code: "ROOM01",gm_key: gmKey },
    payload: {
      encounter_id: encounterId,expected_revision: 7,caster_member_id: casterMemberId,
      expected_character_revision: 4,expected_turn_revision: 3,expected_scene_revision: 12,
      spell_id: "sword_burst",slot_level: 0,components_validated: true,
      attack_results: [],effects: [],
      s02_receipt_id: "b7000000-0000-4000-8000-000000000091",
      save_effect_id: "sword_burst_dexterity_save_force_damage",
      save_target_actor_ids: targetIds,
    },
  };
  const response = await runtime(new Request("https://edge.example/functions/v1/gm-v5-runtime", {
    method: "POST",
    headers: {
      Origin: "https://game.example",Authorization: "Bearer " + gmToken,
      "Content-Type": "application/json",
    },
    body: JSON.stringify(command),
  }));
  const body = await response.json();
  if (response.status !== 200 || body.status !== "committed" || body.operation_id !== operationId) {
    throw new Error("Runtime did not pass a valid area save cast through Owner: " + JSON.stringify(body));
  }
  const envelope=ownerEnvelopeCapture.value || {};
  const signedRequest=(envelope.request || {}) as Record<string,unknown>;
  const signedPayload=(signedRequest.payload || {}) as Record<string,unknown>;
  if(envelope.action!=="cast_spell" ||
     JSON.stringify(signedPayload.save_target_actor_ids)!==JSON.stringify(targetIds) ||
     signedPayload.save_effect_id!=="sword_burst_dexterity_save_force_damage" ||
     signedPayload.expected_scene_revision!==12) {
    throw new Error("Runtime did not forward the ordered GM target list and save effect: "+JSON.stringify(envelope));
  }
  const {request_id:_requestId,request_digest:actualDigest,...digestInput}=signedRequest;
  const expectedDigest=await ownerRequestDigest(digestInput as unknown as OwnerDigestInput);
  if(actualDigest!==expectedDigest) {
    throw new Error("Runtime owner digest did not bind the area save target list.");
  }
});


Deno.test("GM Runtime accepts Fireball only through the GM-authorized, scene-bound atomic spell owner", async () => {
  const pair = await makeSigningPair();
  const casterMemberId = "a1000000-0000-4000-8000-000000000091";
  const requestId = "b1000000-0000-4000-8000-000000000091";
  const operationId = requestId;
  const gmToken = "permanent-gm-access-token-for-fireball";
  const gmKey = "room-gm-key-for-fireball-acceptance";
  const ownerEnvelopeCapture: { value: Record<string, unknown> | null } = { value: null };
  const rpcCalls: Array<{ name: string; args: Record<string, unknown> }> = [];
  let ownerCalls = 0;
  const runtime = createRuntimeHandler({
    env: runtimeEnv(pair.privateJwk),
    now: () => NOW,
    fetch: async (input, init = {}) => {
      const url = String(input);
      const headers = new Headers(init.headers);
      const args = typeof init.body === "string" ? JSON.parse(init.body) as Record<string, unknown> : {};
      if (url.endsWith("/auth/v1/user")) {
        if (headers.get("authorization") !== "Bearer " + gmToken) {
          throw new Error("Fireball Runtime did not authenticate the GM session.");
        }
        return json({ id: USER_ID, is_anonymous: false });
      }
      if (url.endsWith("/rest/v1/rpc/dnd_get_gm_player_roster_v1")) {
        if (args.p_room_code !== "ROOM01" || args.p_gm_key !== gmKey) {
          throw new Error("Fireball Runtime did not bind the GM room key to the roster.");
        }
        rpcCalls.push({ name: "gm_roster", args });
        return json({ room_id: ROOM_ID, players: [{ id: casterMemberId, display_name: "Raziel" }] });
      }
      if (url.endsWith("/rest/v1/rpc/gm_v5_get_room_scope_v1")) {
        rpcCalls.push({ name: "room_scope", args });
        return json({ status: "found", room_id: ROOM_ID, world_id: WORLD_ID, campaign_id: CAMPAIGN_ID });
      }
      if (url.endsWith("/rest/v1/rpc/gm_v5_get_fireball_cast_replay_v1")) {
        return json({ status: "not_found", error_code: "FIREBALL_REPLAY_RECEIPT_NOT_FOUND" });
      }
      if (url.endsWith("/rest/v1/rpc/gm_v5_get_fireball_cast_context_v1")) {
        rpcCalls.push({ name: "fireball_cast_context", args });
        return json({
          status: "ready",
          encounter_id: ENCOUNTER_ID,
          encounter_revision: 7,
          turn_revision: 3,
          caster_member_id: casterMemberId,
          character_revision: 4,
          caster_state_revision: 8,
          scene_revision: 12,
          scene_width: 30,
          scene_height: 20,
          action_used: false,
          bonus_action_used: false,
          leveled_spell_cast: false,
        });
      }
      if (url.endsWith("/rest/v1/rpc/gm_v5_get_runtime_verification_key_v1")) {
        rpcCalls.push({ name: "runtime_verification_key", args });
        return json({
          status: "active",
          key_id: "runtime-key-01",
          algorithm: "ES256",
          public_jwk: pair.publicJwk,
          not_before_ms: NOW - 60_000,
          not_after_ms: null,
        });
      }
      if (url.endsWith("/functions/v1/gm-v5-combat-owner")) {
        ownerCalls += 1;
        ownerEnvelopeCapture.value = args;
        return json({
          protocol: "GM_OWNER_RESULT_V1",
          status: "committed",
          operation_id: operationId,
          request_digest: (args.request as Record<string, unknown>).request_digest,
          spell_id: "fireball",
          slot_level: 3,
          resulting_revision: 8,
          target_actor_ids: ["npc:guard", "npc:bandit"],
          object_entity_ids: ["corner-firewood"],
          committed_event_ids: ["c9000000-0000-4000-8000-000000000091"],
          owner_result: { status: "committed" },
        });
      }
      throw new Error("Unexpected Fireball Runtime dependency: " + url);
    },
  });

  const command = {
    protocol: "GM_GAME_COMMAND_V1",
    action: "cast_fireball",
    request_id: requestId,
    operation_id: operationId,
    idempotency_key: "gemini-fireball:ROOM01:" + operationId,
    command_type: "combat.spell.fireball.cast",
    room_auth: { room_code: "ROOM01", gm_key: gmKey },
    payload: { slot_level: 3, origin_x: 5, origin_y: 6 },
  };
  const response = await runtime(new Request("https://edge.example/functions/v1/gm-v5-runtime", {
    method: "POST",
    headers: {
      Origin: "https://game.example",
      Authorization: "Bearer " + gmToken,
      "Content-Type": "application/json",
    },
    body: JSON.stringify(command),
  }));
  const body = await response.json();
  if (response.status !== 200 || body.protocol !== "GM_GAME_RESULT_V1" ||
      body.status !== "committed" || body.operation_id !== operationId ||
      body.spell_id !== "fireball" || body.slot_level !== 3 ||
      body.resulting_revision !== 8 ||
      JSON.stringify(body.target_actor_ids) !== JSON.stringify(["npc:guard", "npc:bandit"]) ||
      JSON.stringify(body.object_entity_ids) !== JSON.stringify(["corner-firewood"]) ||
      ownerCalls !== 1) {
    throw new Error("GM Runtime did not complete the Fireball owner route: " + JSON.stringify(body));
  }

  const contextCalls = rpcCalls.filter((x) => x.name === "fireball_cast_context");
  if (contextCalls.length !== 1 ||
      contextCalls[0].args.p_room_id !== ROOM_ID ||
      contextCalls[0].args.p_world_id !== WORLD_ID ||
      contextCalls[0].args.p_campaign_id !== CAMPAIGN_ID) {
    throw new Error("Fireball did not bind its active player/turn/scene context to the room scope.");
  }
  const envelope = ownerEnvelopeCapture.value ?? {};
  const signedRequest = (envelope.request ?? {}) as Record<string, unknown>;
  const signedPayload = (signedRequest.payload ?? {}) as Record<string, unknown>;
  const auth = (signedRequest.authorization_context ?? {}) as Record<string, unknown>;
  if (envelope.action !== "cast_spell" ||
      signedRequest.actor_id !== "gm:" + USER_ID ||
      signedRequest.command_type !== "combat.spell.cast" ||
      signedPayload.caster_member_id !== casterMemberId ||
      signedPayload.expected_revision !== 7 ||
      signedPayload.expected_character_revision !== 4 ||
      signedPayload.expected_turn_revision !== 3 ||
      signedPayload.spell_id !== "fireball" ||
      signedPayload.slot_level !== 3 ||
      signedPayload.s02_receipt_id !== requestId ||
      signedPayload.save_effect_id !== "fireball_creature_save_damage" ||
      signedPayload.expected_scene_revision !== 12 ||
      signedPayload.area_origin_x !== 5 || signedPayload.area_origin_y !== 6 ||
      JSON.stringify(signedPayload.save_target_actor_ids) !== "[]" ||
      JSON.stringify(auth.capabilities) !== JSON.stringify(["combat.encounter.query", "combat.spell.cast"])) {
    throw new Error("Fireball Owner request is not bound to the verified active-turn context: " + JSON.stringify(envelope));
  }
  const { request_id: _requestId, request_digest: actualDigest, ...digestInput } = signedRequest;
  const expectedDigest = await ownerRequestDigest(digestInput as unknown as OwnerDigestInput);
  if (actualDigest !== expectedDigest) {
    throw new Error("Fireball Owner request digest does not bind its scene origin and S-02 receipt.");
  }
});

Deno.test("GM Runtime rejects Fireball when a leveled spell has already been cast this turn", async () => {
  const gmToken = "permanent-gm-access-token-for-fireball";
  const gmKey = "room-gm-key-for-fireball-acceptance";
  let ownerCalls = 0;
  const runtime = createRuntimeHandler({
    env: runtimeEnv({} as JsonWebKey),
    fetch: async (input, init = {}) => {
      const url = String(input);
      if (url.endsWith("/auth/v1/user")) return json({ id: USER_ID, is_anonymous: false });
      if (url.endsWith("/rest/v1/rpc/dnd_get_gm_player_roster_v1")) {
        return json({ room_id: ROOM_ID, players: [{ id: "a1000000-0000-4000-8000-000000000092", display_name: "Raziel" }] });
      }
      if (url.endsWith("/rest/v1/rpc/gm_v5_get_room_scope_v1")) {
        return json({ status: "found", room_id: ROOM_ID, world_id: WORLD_ID, campaign_id: CAMPAIGN_ID });
      }
      if (url.endsWith("/rest/v1/rpc/gm_v5_get_fireball_cast_replay_v1")) {
        return json({ status: "not_found", error_code: "FIREBALL_REPLAY_RECEIPT_NOT_FOUND" });
      }
      if (url.endsWith("/rest/v1/rpc/gm_v5_get_fireball_cast_context_v1")) {
        return json({
          status: "ready",
          encounter_id: ENCOUNTER_ID,
          encounter_revision: 7,
          turn_revision: 3,
          caster_member_id: "a1000000-0000-4000-8000-000000000092",
          character_revision: 4,
          caster_state_revision: 8,
          scene_revision: 12,
          scene_width: 30,
          scene_height: 20,
          action_used: false,
          bonus_action_used: false,
          leveled_spell_cast: true,
        });
      }
      if (url.endsWith("/functions/v1/gm-v5-combat-owner")) ownerCalls += 1;
      throw new Error("A used spell action must stop before the Owner: " + url);
    },
  });
  const response = await runtime(new Request("https://edge.example/functions/v1/gm-v5-runtime", {
    method: "POST",
    headers: {
      Origin: "https://game.example",
      Authorization: "Bearer " + gmToken,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      protocol: "GM_GAME_COMMAND_V1",
      action: "cast_fireball",
      request_id: "b1000000-0000-4000-8000-000000000092",
      operation_id: "b1000000-0000-4000-8000-000000000092",
      idempotency_key: "gemini-fireball:ROOM01:b1000000-0000-4000-8000-000000000092",
      command_type: "combat.spell.fireball.cast",
      room_auth: { room_code: "ROOM01", gm_key: gmKey },
      payload: { slot_level: 3, origin_x: 5, origin_y: 6 },
    }),
  }));
  const body = await response.json();
  if (response.status !== 400 || body.error_code !== "SPELL_SLOT_LEVELLED_CAST_ALREADY_USED" || ownerCalls !== 0) {
    throw new Error("Fireball ignored the once-per-turn leveled spell restriction: " + JSON.stringify(body));
  }
});


Deno.test("GM Runtime replays a committed Fireball receipt before checking the now-used turn", async () => {
  const gmToken = "permanent-gm-access-token-for-fireball";
  const gmKey = "room-gm-key-for-fireball-acceptance";
  const requestId = "b1000000-0000-4000-8000-000000000093";
  const operationId = requestId;
  const replayCalls: Array<Record<string, unknown>> = [];
  let contextCalls = 0;
  let ownerCalls = 0;
  const runtime = createRuntimeHandler({
    env: runtimeEnv({} as JsonWebKey),
    fetch: async (input, init = {}) => {
      const url = String(input);
      const args = typeof init.body === "string" ? JSON.parse(init.body) as Record<string, unknown> : {};
      if (url.endsWith("/auth/v1/user")) return json({ id: USER_ID, is_anonymous: false });
      if (url.endsWith("/rest/v1/rpc/dnd_get_gm_player_roster_v1")) {
        if (args.p_room_code !== "ROOM01" || args.p_gm_key !== gmKey) {
          throw new Error("Fireball replay did not authenticate the GM room.");
        }
        return json({ room_id: ROOM_ID, players: [{ id: "a1000000-0000-4000-8000-000000000093", display_name: "Raziel" }] });
      }
      if (url.endsWith("/rest/v1/rpc/gm_v5_get_room_scope_v1")) {
        return json({ status: "found", room_id: ROOM_ID, world_id: WORLD_ID, campaign_id: CAMPAIGN_ID });
      }
      if (url.endsWith("/rest/v1/rpc/gm_v5_get_fireball_cast_replay_v1")) {
        replayCalls.push(args);
        return json({
          status: "duplicate",
          operation_id: operationId,
          spell_id: "fireball",
          slot_level: 4,
          result: {
            spell_id: "fireball",
            slot_level: 4,
            replayed: true,
            resulting_revision: 12,
            target_actor_ids: ["npc:guard"],
            ignited_object_entity_ids: ["corner-firewood"],
            ignited_object_count: 1,
            committed_event_ids: ["c9000000-0000-4000-8000-000000000093"],
          },
        });
      }
      if (url.endsWith("/rest/v1/rpc/gm_v5_get_fireball_cast_context_v1")) {
        contextCalls += 1;
        throw new Error("A committed replay must not read the advanced turn context.");
      }
      if (url.endsWith("/functions/v1/gm-v5-combat-owner")) {
        ownerCalls += 1;
        throw new Error("A committed replay must not dispatch another Combat Owner cast.");
      }
      throw new Error("Unexpected Fireball replay dependency: " + url);
    },
  });
  const response = await runtime(new Request("https://edge.example/functions/v1/gm-v5-runtime", {
    method: "POST",
    headers: {
      Origin: "https://game.example",
      Authorization: "Bearer " + gmToken,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      protocol: "GM_GAME_COMMAND_V1",
      action: "cast_fireball",
      request_id: requestId,
      operation_id: operationId,
      idempotency_key: "gemini-fireball:ROOM01:" + operationId,
      command_type: "combat.spell.fireball.cast",
      room_auth: { room_code: "ROOM01", gm_key: gmKey },
      payload: { slot_level: 4, origin_x: 5, origin_y: 6 },
    }),
  }));
  const body = await response.json();
  if (response.status !== 200 || body.status !== "duplicate" ||
      body.operation_id !== operationId || body.spell_id !== "fireball" ||
      body.slot_level !== 4 || body.resulting_revision !== 12 ||
      JSON.stringify(body.object_entity_ids) !== JSON.stringify(["corner-firewood"]) ||
      replayCalls.length !== 1 || replayCalls[0].p_room_id !== ROOM_ID ||
      replayCalls[0].p_s02_receipt_id !== requestId ||
      replayCalls[0].p_operation_id !== operationId ||
      contextCalls !== 0 || ownerCalls !== 0) {
    throw new Error("Committed Fireball retry was not replayed without a second cast: " + JSON.stringify(body));
  }
});

Deno.test("Deflect Missiles nested context validates the caught weapon damage die", () => {
  const base = {
    type: "damage",
    source_actor_id: "npc:goblin",
    target_actor_id: "pc:monk",
    amount: 7,
    damage_type: "piercing",
    missile_context: {
      attack_kind: "ranged_weapon",
      missile_name: "El Baltası",
      missile_catchable: true,
      weapon_name: "El Baltası",
      magical: false,
      damage_dice_formula: "1d6",
    },
  };
  if (!isValidDeflectMissileEffect(base)) {
    throw new Error("A valid catchable weapon missile with its own damage die was rejected");
  }
  if (isValidDeflectMissileEffect({
    ...base,
    missile_context: { ...base.missile_context, damage_dice_formula: "1d7" },
  })) {
    throw new Error("An unsupported caught-weapon damage die was accepted");
  }
  if (isValidDeflectMissileEffect({
    ...base,
    missile_context: { ...base.missile_context, damage_dice_formula: undefined },
  })) {
    throw new Error("A catchable missile without a damage die was accepted");
  }
  if (isValidDeflectMissileEffect({
    ...base,
    missile_context: { ...base.missile_context, unexpected: true },
  })) {
    throw new Error("An unknown missile context field was accepted");
  }
});
