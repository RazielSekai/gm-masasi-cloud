import {
  createHandler as createRuntimeHandler,
} from "../gm-v5-runtime/handler.ts";
import {
  createHandler as createCombatOwnerHandler,
} from "../gm-v5-combat-owner/handler.ts";

import { digestJcs, ownerRequestDigest, type OwnerDigestInput } from "./gm-v5-canonical.ts";
import { signRuntimeAttestation } from "./gm-v5-attestation.ts";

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
const serviceRoleToken = "header." + btoa(JSON.stringify({ role: "service_role" })) + ".signature";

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
    SUPABASE_SERVICE_ROLE_KEY: serviceRoleToken,
  };
  return (name: string) => values[name];
}

function ownerEnv() {
  const values: Record<string, string> = {
    GM_V5_CORE_01A_ENABLED: "true",
    SUPABASE_URL: "https://project.example.supabase.co",
    SUPABASE_SERVICE_ROLE_KEY: serviceRoleToken,
  };
  return (name: string) => values[name];
}

async function makeOwnerEnvelope(
  pair: { privateJwk: JsonWebKey; publicJwk: JsonWebKey },
  action: "execute" | "query_result" | "query_encounter",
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
      : OWNER_IDEM,
    expected_revision: null,
    correlation_id: OPERATION_ID,
    causation_id: null,
    payload: action === "query_encounter" ? {} : { npc_ids: [] },
    authorization_context: {
      issuer: "gm-v5-runtime",
      subject: "user:" + USER_ID,
      capabilities: ["combat.encounter.create", "combat.encounter.query"],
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
      Authorization: "Bearer " + serviceRoleToken,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({ action, request, attestation }),
  });
}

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
  } = {},
) {
  const calls: Array<{ name: string; args: Record<string, unknown> }> = [];
  const handler = createCombatOwnerHandler({
    env: ownerEnv(),
    now: () => NOW,
    fetch: async (input, init) => {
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
