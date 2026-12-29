import test from "node:test";
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { createHandler } from "./handler.ts";
import { ADVENTURE_PRIVATE_PACKAGE_BUCKET_V1 } from "../_shared/adventure-package-storage.v1.ts";

const SUPABASE_URL = "https://project.supabase.co";
const ANON_KEY = "public-anon-key";
const SERVICE_KEY = "service-role-secret-key-long-enough";
const USER_JWT = "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiI3N2I1Yzk5OS0xMTExLTQ0NDQtODg4OC0xMTExMTExMTExMTEifQ.signature";
const ROOM_ID = "22222222-2222-4222-8222-222222222222";
const USER_ID = "77b5c999-1111-4444-8888-111111111111";
const ROOM_CODE = "ABC123";
const GM_KEY = "gm-key-secret-123456789";
const WORLD_ID = "test-world";
const ADVENTURE_ID = "test-adventure";

function sha256(value) {
  return createHash("sha256").update(value).digest("hex");
}
function encode(value) {
  return new TextEncoder().encode(JSON.stringify(value));
}
function worldValue() {
  return {
    protocol: "GM_ADVENTURE_WORLD_PACKAGE_V1",
    schema_version: 1,
    package_id: WORLD_ID,
    package_version: "1.0.0",
    title: "Test Dünyası",
    summary: "GM bağlamında kullanılacak dünya kanonu.",
    reference_packs: []
  };
}
function adventureValue() {
  return {
    protocol: "GM_ADVENTURE_PACKAGE_V1",
    schema_version: 1,
    package_id: ADVENTURE_ID,
    package_version: "1.0.0",
    title: "Test Macerası",
    start_node_id: "node:market",
    chapters: [{
      chapter_id: "chapter:opening",
      title: "Açılış",
      description: "İlk bölüm.",
      nodes: [{
        node_id: "node:market",
        title: "Pazar Yeri",
        description: "Aktif açılış sahnesi.",
        entry_conditions: [],
        objectives: ["Tüccarla konuş"],
        npc_refs: [],
        clue_refs: [],
        secret_refs: [],
        completion_conditions: ["Tüccarın bilgisi öğrenildi."],
        transitions: [{
          transition_id: "transition:leave-market",
          target_node_id: "node:forest",
          description: "Ormana geçiş.",
          completion_policy: {
            policy_version: 1,
            requirements: [{
              requirement_id: "requirement:merchant-question",
              event_type: "npc_fact_learned",
              source_kind: "memory_shadow_event",
              subject_ref: "npc:aldrin",
              memory_change_type: "added"
            }]
          }
        }]
      }, {
        node_id: "node:forest",
        title: "Orman",
        description: "Bir sonraki sahne.",
        entry_conditions: [],
        objectives: [],
        npc_refs: [],
        clue_refs: [],
        secret_refs: [],
        completion_conditions: [],
        transitions: []
      }]
    }]
  };
}
const WORLD_BYTES = encode(worldValue());
const ADVENTURE_BYTES = encode(adventureValue());
const WORLD_SHA = sha256(WORLD_BYTES);
const ADVENTURE_SHA = sha256(ADVENTURE_BYTES);
function manifest() {
  return {
    protocol: "GM_ADVENTURE_CAMPAIGN_MANIFEST_V1",
    schema_version: 1,
    campaign_id: "test-campaign",
    campaign_version: "1.0.0",
    title: "Test Kampanyası",
    world: {
      package_id: WORLD_ID,
      package_version: "1.0.0",
      content_sha256: WORLD_SHA
    },
    adventure_modules: [{
      package_id: ADVENTURE_ID,
      package_version: "1.0.0",
      content_sha256: ADVENTURE_SHA
    }],
    reference_packs: [],
    start_adventure_id: ADVENTURE_ID
  };
}
function jsonResponse(value, status = 200) {
  return new Response(JSON.stringify(value), { status, headers: { "content-type": "application/json" } });
}
function request(body, options = {}) {
  return new Request("https://project.supabase.co/functions/v1/gm-adventure-admin", {
    method: "POST",
    headers: {
      "content-type": "application/json",
      authorization: options.authorization ?? "Bearer " + USER_JWT,
      apikey: options.apikey ?? ANON_KEY,
      ...(options.origin ? { origin: options.origin } : {})
    },
    body: JSON.stringify(body)
  });
}
function env(name) {
  return ({
    SUPABASE_URL,
    SUPABASE_ANON_KEY: ANON_KEY,
    SUPABASE_SERVICE_ROLE_KEY: SERVICE_KEY,
    GM_CONTEXT_ALLOWED_ORIGINS: "https://table.example"
  })[name];
}
function makeFetch(overrides = {}) {
  const calls = [];
  const state = { assignment: "found", cursor: "found", packageMeta: "found", manifest: "found", roster: "ok" };
  const fetchImpl = async (url, init = {}) => {
    const target = String(url);
    const method = init.method ?? "GET";
    calls.push({ url: target, method, headers: init.headers ?? {}, body: init.body ? JSON.parse(init.body) : null });
    if (target.endsWith("/auth/v1/user")) {
      return overrides.userResponse ?? jsonResponse({ id: USER_ID, is_anonymous: false });
    }
    if (target.endsWith("/rpc/dnd_get_gm_player_roster_v1")) {
      if (state.roster === "reject") return jsonResponse({ message: "bad GM key" }, 403);
      return jsonResponse({ room_id: ROOM_ID, players: [{ id: USER_ID, display_name: "Test GM" }] });
    }
    if (target.endsWith("/rpc/gm_adventure_get_campaign_manifest_v1")) {
      if (state.manifest === "missing") return jsonResponse({ status: "not_found" });
      return jsonResponse({ status: "found", manifest: manifest() });
    }
    if (target.endsWith("/rpc/gm_adventure_list_campaigns_v1")) {
      return jsonResponse({
        status: "found",
        campaigns: [{
          campaign_id: "test-campaign",
          campaign_version: "1.0.0",
          title: "Test Kampanyası",
          world_package_id: WORLD_ID,
          world_package_version: "1.0.0",
          start_adventure_id: ADVENTURE_ID,
          registered_at: "2026-12-28T12:00:00.000Z"
        }]
      });
    }
    if (target.endsWith("/rpc/gm_adventure_get_package_metadata_v1")) {
      if (state.packageMeta === "missing") return jsonResponse({ status: "not_found" });
      const body = calls.at(-1).body;
      const isWorld = body.p_package_kind === "world";
      const id = isWorld ? WORLD_ID : ADVENTURE_ID;
      const digest = isWorld ? WORLD_SHA : ADVENTURE_SHA;
      const bytes = isWorld ? WORLD_BYTES : ADVENTURE_BYTES;
      return jsonResponse({
        status: "found",
        package: {
          package_kind: body.p_package_kind,
          package_id: id,
          package_version: "1.0.0",
          content_sha256: state.packageMeta === "digest_mismatch" ? "f".repeat(64) : digest,
          byte_length: bytes.byteLength,
          bucket_id: ADVENTURE_PRIVATE_PACKAGE_BUCKET_V1,
          object_path: "packages/" + body.p_package_kind + "/" + id + "/1.0.0.json"
        }
      });
    }
    if (target.includes("/storage/v1/object/authenticated/" + ADVENTURE_PRIVATE_PACKAGE_BUCKET_V1 + "/")) {
      if (target.includes("/packages/world/")) return new Response(WORLD_BYTES, { status: 200 });
      if (target.includes("/packages/adventure/")) return new Response(ADVENTURE_BYTES, { status: 200 });
      return new Response("not found", { status: 404 });
    }
    if (target.endsWith("/rpc/gm_adventure_assign_campaign_v1")) {
      return jsonResponse(overrides.assignmentResponse ?? {
        status: "assigned",
        room_id: ROOM_ID,
        campaign_id: "test-campaign",
        campaign_version: "1.0.0"
      });
    }
    if (target.endsWith("/rpc/gm_adventure_get_cursor_v1")) {
      if (state.cursor === "missing") return jsonResponse({ status: "not_found" });
      return jsonResponse({
        status: "found",
        cursor: {
          room_id: ROOM_ID,
          package_id: ADVENTURE_ID,
          package_version: "1.0.0",
          active_node_id: "node:market",
          revision: 0
        }
      });
    }
    if (target.endsWith("/rpc/gm_adventure_get_room_assignment_v1")) {
      if (state.assignment === "missing") return jsonResponse({ status: "not_found" });
      return jsonResponse({
        status: "found",
        assignment: {
          room_id: ROOM_ID,
          campaign_id: "test-campaign",
          campaign_version: "1.0.0",
          adventure_package_id: ADVENTURE_ID,
          adventure_package_version: "1.0.0",
          start_node_id: "node:market"
        }
      });
    }
    if (target.endsWith("/rpc/gm_adventure_register_package_v1")) {
      return overrides.packageRegistrationResponse ?? jsonResponse({ status: "registered_or_existing" });
    }
    return jsonResponse({ error: "unexpected endpoint" }, 404);
  };
  return {
    calls,
    state,
    fetchImpl: async (url, init) => {
      if (overrides.fetch) return overrides.fetch(url, init, fetchImpl, calls, state);
      return fetchImpl(url, init);
    }
  };
}
function createTestHandler(mock) {
  return createHandler({ env, fetch: mock.fetchImpl, timeoutMs: 1_000 });
}

test("GM kampanya ataması permanent session ve GM key doğrulamasından sonra paketleri yükler ve ilk cursor'ı başlatır", async () => {
  const mock = makeFetch();
  const handler = createTestHandler(mock);
  const response = await handler(request({
    protocol: "GM_ADVENTURE_ADMIN_V1",
    action: "assign_campaign",
    room_code: ROOM_CODE,
    gm_key: GM_KEY,
    campaign_id: "test-campaign",
    campaign_version: "1.0.0"
  }));
  const data = await response.json();
  assert.equal(response.status, 200);
  assert.equal(data.ok, true);
  assert.equal(data.status, "assigned");
  assert.equal(data.assignment.active_node_id, "node:market");
  assert.equal(data.assignment.cursor_revision, 0);

  const rosterCall = mock.calls.find(x => x.url.endsWith("/rpc/dnd_get_gm_player_roster_v1"));
  assert.equal(rosterCall.headers.authorization, "Bearer " + USER_JWT);
  assert.equal(rosterCall.headers.apikey, ANON_KEY);
  const assignCall = mock.calls.find(x => x.url.endsWith("/rpc/gm_adventure_assign_campaign_v1"));
  assert.ok(assignCall);
  assert.equal(assignCall.headers.authorization, "Bearer " + SERVICE_KEY);
  assert.deepEqual(assignCall.body, {
    p_room_id: ROOM_ID,
    p_campaign_id: "test-campaign",
    p_campaign_version: "1.0.0",
    p_adventure_package_id: ADVENTURE_ID,
    p_adventure_package_version: "1.0.0",
    p_start_node_id: "node:market"
  });
  assert.ok(mock.calls.some(x => x.url.endsWith("/rpc/gm_adventure_get_cursor_v1")));
});

test("atama endpoint'i oyuncu invite_key ile çalışmaz; yalnızca GM key kullanır", async () => {
  const mock = makeFetch({
    fetch: async (url, init, fallback, calls, state) => {
      if (String(url).endsWith("/rpc/dnd_get_gm_player_roster_v1")) {
        calls.push({ url: String(url), method: init.method, headers: init.headers, body: JSON.parse(init.body) });
        return jsonResponse({ message: "invalid GM capability" }, 403);
      }
      return fallback(url, init);
    }
  });
  const handler = createTestHandler(mock);
  const response = await handler(request({
    protocol: "GM_ADVENTURE_ADMIN_V1",
    action: "assign_campaign",
    room_code: ROOM_CODE,
    gm_key: "player-invite-key-12345",
    campaign_id: "test-campaign",
    campaign_version: "1.0.0"
  }));
  const data = await response.json();
  assert.equal(response.status, 403);
  assert.equal(data.error.code, "gm_room_authorization_rejected");
  assert.equal(mock.calls.some(x => x.url.endsWith("/rpc/gm_adventure_assign_campaign_v1")), false);
});

test("kalıcı kullanıcı oturumu yoksa hiçbir oda veya paket RPC'si çalıştırılmaz", async () => {
  const mock = makeFetch({ userResponse: jsonResponse({ id: USER_ID, is_anonymous: true }) });
  const response = await createTestHandler(mock)(request({
    protocol: "GM_ADVENTURE_ADMIN_V1",
    action: "assign_campaign",
    room_code: ROOM_CODE,
    gm_key: GM_KEY,
    campaign_id: "test-campaign",
    campaign_version: "1.0.0"
  }));
  const data = await response.json();
  assert.equal(response.status, 403);
  assert.equal(data.error.code, "permanent_user_required");
  assert.equal(mock.calls.length, 1);
});

test("manifesto kayıtlı değilse kampanya ataması yapılmaz", async () => {
  const mock = makeFetch();
  mock.state.manifest = "missing";
  const response = await createTestHandler(mock)(request({
    protocol: "GM_ADVENTURE_ADMIN_V1",
    action: "assign_campaign",
    room_code: ROOM_CODE,
    gm_key: GM_KEY,
    campaign_id: "test-campaign",
    campaign_version: "1.0.0"
  }));
  const data = await response.json();
  assert.equal(response.status, 404);
  assert.equal(data.error.code, "campaign_not_registered");
  assert.equal(mock.calls.some(x => x.url.endsWith("/rpc/gm_adventure_assign_campaign_v1")), false);
});

test("paket metadata digest'i gerçek Storage baytlarıyla eşleşmiyorsa atama yapılmaz", async () => {
  const mock = makeFetch();
  mock.state.packageMeta = "digest_mismatch";
  const response = await createTestHandler(mock)(request({
    protocol: "GM_ADVENTURE_ADMIN_V1",
    action: "assign_campaign",
    room_code: ROOM_CODE,
    gm_key: GM_KEY,
    campaign_id: "test-campaign",
    campaign_version: "1.0.0"
  }));
  const data = await response.json();
  assert.equal(response.status, 409);
  assert.equal(data.error.code, "campaign_package_metadata_mismatch");
  assert.equal(mock.calls.some(x => x.url.endsWith("/rpc/gm_adventure_assign_campaign_v1")), false);
});

test("aynı oda için farklı kampanya zaten atanmışsa conflict olarak döner", async () => {
  const mock = makeFetch({
    assignmentResponse: { status: "conflict", error_code: "ADVENTURE_ROOM_ALREADY_ASSIGNED" }
  });
  const response = await createTestHandler(mock)(request({
    protocol: "GM_ADVENTURE_ADMIN_V1",
    action: "assign_campaign",
    room_code: ROOM_CODE,
    gm_key: GM_KEY,
    campaign_id: "test-campaign",
    campaign_version: "1.0.0"
  }));
  const data = await response.json();
  assert.equal(response.status, 409);
  assert.equal(data.error.code, "room_campaign_assignment_conflict");
});

test("GM aktif sahne bağlamı alabilir; endpoint yalnızca doğrulanmış cursor düğümünü döndürür", async () => {
  const mock = makeFetch();
  const response = await createTestHandler(mock)(request({
    protocol: "GM_ADVENTURE_ADMIN_V1",
    action: "get_context",
    room_code: ROOM_CODE,
    gm_key: GM_KEY
  }));
  const data = await response.json();
  assert.equal(response.status, 200);
  assert.equal(data.ok, true);
  assert.equal(data.status, "context_ready");
  assert.equal(data.context.active_scene.node_id, "node:market");
  assert.equal(data.context.adventure.package_id, ADVENTURE_ID);
  assert.ok(JSON.stringify(data.context).includes("dünya kanonu"));
  const registrationCall = mock.calls.find(x => x.url.endsWith("/rpc/gm_adventure_register_package_v1"));
  assert.ok(registrationCall, "active adventure must be mirrored into the transition package registry");
  assert.deepEqual(registrationCall.body.p_package, adventureValue());
  assert.equal(registrationCall.headers.apikey, SERVICE_KEY);
  assert.equal(registrationCall.headers.authorization, "Bearer " + SERVICE_KEY);
});

test("geçiş paketi immutable registry kaydı başarısızsa GM bağlamı fail-closed kalır", async () => {
  const mock = makeFetch({ packageRegistrationResponse: jsonResponse({ status: "conflict" }, 409) });
  const response = await createTestHandler(mock)(request({
    protocol: "GM_ADVENTURE_ADMIN_V1",
    action: "get_context",
    room_code: ROOM_CODE,
    gm_key: GM_KEY
  }));
  const data = await response.json();
  assert.equal(response.status, 503);
  assert.equal(data.error.code, "adventure_transition_package_registration_unavailable");
  assert.equal(mock.calls.some(x => x.url.endsWith("/rpc/gm_adventure_register_package_v1")), true);
});

test("kampanya atanmamış oda GM bağlamı için açık not_assigned döndürür", async () => {
  const mock = makeFetch();
  mock.state.assignment = "missing";
  const response = await createTestHandler(mock)(request({
    protocol: "GM_ADVENTURE_ADMIN_V1",
    action: "get_context",
    room_code: ROOM_CODE,
    gm_key: GM_KEY
  }));
  const data = await response.json();
  assert.equal(response.status, 200);
  assert.equal(data.status, "not_assigned");
  assert.equal(data.context, null);
});

test("cursor manifestodaki macera sürümüyle eşleşmiyorsa GM bağlamı üretilmez", async () => {
  const mock = makeFetch({
    fetch: async (url, init, fallback, calls, state) => {
      if (String(url).endsWith("/rpc/gm_adventure_get_cursor_v1")) {
        calls.push({ url: String(url), method: init.method, headers: init.headers, body: JSON.parse(init.body) });
        return jsonResponse({
          status: "found",
          cursor: {
            room_id: ROOM_ID,
            package_id: "other-adventure",
            package_version: "9.9.9",
            active_node_id: "node:market",
            revision: 3
          }
        });
      }
      return fallback(url, init);
    }
  });
  const response = await createTestHandler(mock)(request({
    protocol: "GM_ADVENTURE_ADMIN_V1",
    action: "get_context",
    room_code: ROOM_CODE,
    gm_key: GM_KEY
  }));
  const data = await response.json();
  assert.equal(response.status, 503);
  assert.equal(data.error.code, "adventure_cursor_invalid");
});


test("GM registered campaign directory endpoint returns compact choices after room GM auth", async () => {
  const mock = makeFetch();
  const response = await createTestHandler(mock)(request({
    protocol: "GM_ADVENTURE_ADMIN_V1",
    action: "list_campaigns",
    room_code: ROOM_CODE,
    gm_key: GM_KEY
  }));
  const data = await response.json();
  assert.equal(response.status, 200);
  assert.equal(data.ok, true);
  assert.equal(data.status, "campaigns_ready");
  assert.equal(data.campaigns.length, 1);
  assert.equal(data.campaigns[0].campaign_id, "test-campaign");
  assert.equal(data.campaigns[0].title, "Test Kampanyası");
  assert.equal("manifest" in data.campaigns[0], false);
  assert.ok(mock.calls.some(x => x.url.endsWith("/rpc/dnd_get_gm_player_roster_v1")));
  assert.ok(mock.calls.some(x => x.url.endsWith("/rpc/gm_adventure_list_campaigns_v1")));
});

test("registered campaign directory still requires permanent user and GM room capability", async () => {
  const mock = makeFetch({
    fetch: async (url, init, fallback, calls) => {
      if (String(url).endsWith("/rpc/dnd_get_gm_player_roster_v1")) {
        calls.push({ url: String(url), method: init.method, headers: init.headers, body: JSON.parse(init.body) });
        return jsonResponse({ message: "GM denied" }, 403);
      }
      return fallback(url, init);
    }
  });
  const response = await createTestHandler(mock)(request({
    protocol: "GM_ADVENTURE_ADMIN_V1",
    action: "list_campaigns",
    room_code: ROOM_CODE,
    gm_key: GM_KEY
  }));
  const data = await response.json();
  assert.equal(response.status, 403);
  assert.equal(data.error.code, "gm_room_authorization_rejected");
  assert.equal(mock.calls.some(x => x.url.endsWith("/rpc/gm_adventure_list_campaigns_v1")), false);
});
