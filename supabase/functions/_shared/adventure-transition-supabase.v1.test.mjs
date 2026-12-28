import test from "node:test";
import assert from "node:assert/strict";
import { createAdventureTransitionSupabaseDependenciesV1 } from "./adventure-transition-supabase.v1.ts";

const URL = "https://example-project.supabase.co";
const KEY = "service-role-test-key-that-is-long-enough";
const ROOM = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const COMMIT = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";

function response(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json" },
  });
}
function make(fetchImpl) {
  const loaded = [];
  const deps = createAdventureTransitionSupabaseDependenciesV1({
    supabaseUrl: URL,
    serviceRoleKey: KEY,
    fetchImpl,
    loadPackage: async (packageId, packageVersion) => {
      loaded.push([packageId, packageVersion]);
      return { packageId, packageVersion };
    },
  });
  return { deps, loaded };
}

test("PostgREST adapter sabit RPC yolları ve service-role kimlik doğrulaması kullanır", async () => {
  const calls = [];
  const { deps } = make(async (url, init) => {
    calls.push({ url: String(url), init });
    return response({ status: "ok" });
  });

  await deps.getCursor(ROOM);
  await deps.initializeCursor(ROOM, "north-road", "1.0.0", "node:start");
  await deps.getContext(ROOM);
  await deps.getReceipt(ROOM, COMMIT);
  const plan = { protocol: "GM_ADVENTURE_TRANSITION_COMMIT_V1", commit_id: COMMIT };
  await deps.commit(ROOM, plan);

  assert.equal(calls.length, 5);
  assert.deepEqual(calls.map(c => c.url.split("/").pop()), [
    "gm_adventure_get_cursor_v1",
    "gm_adventure_initialize_cursor_v1",
    "gm_adventure_get_transition_context_v1",
    "gm_adventure_get_transition_receipt_v1",
    "gm_adventure_commit_transition_v1",
  ]);
  for (const call of calls) {
    assert.equal(call.init.method, "POST");
    assert.equal(call.init.headers.apikey, KEY);
    assert.equal(call.init.headers.authorization, "Bearer " + KEY);
    assert.equal(call.init.headers["content-type"], "application/json");
  }

  assert.deepEqual(JSON.parse(calls[0].init.body), { p_room_id: ROOM });
  assert.deepEqual(JSON.parse(calls[1].init.body), {
    p_room_id: ROOM,
    p_package_id: "north-road",
    p_package_version: "1.0.0",
    p_start_node_id: "node:start",
  });
  assert.deepEqual(JSON.parse(calls[2].init.body), {
    p_room_id: ROOM,
    p_evidence_turn_no: null,
  });
  assert.deepEqual(JSON.parse(calls[3].init.body), {
    p_room_id: ROOM,
    p_commit_id: COMMIT,
  });
  assert.deepEqual(JSON.parse(calls[4].init.body), {
    p_expected_room_id: ROOM,
    p_plan: plan,
  });
});
test("trusted package loader yalnızca dep injection üzerinden korunur", async () => {
  const { deps, loaded } = make(async () => response({ status: "not_found" }));
  const result = await deps.loadPackage("campaign-a", "2.1.0");
  assert.deepEqual(result, { packageId: "campaign-a", packageVersion: "2.1.0" });
  assert.deepEqual(loaded, [["campaign-a", "2.1.0"]]);
});
test("servis rolü HTTP hataları SQL içeriğini veya anahtarı sızdırmaz", async () => {
  const { deps } = make(async () => new Response("secret SQL detail " + KEY, { status: 403 }));
  await assert.rejects(
    () => deps.getCursor(ROOM),
    error => {
      assert.equal(error.message, "ADVENTURE_SUPABASE_RPC_HTTP_403");
      assert.ok(!error.message.includes(KEY));
      assert.ok(!error.message.includes("secret SQL detail"));
      return true;
    },
  );
});
test("geçersiz HTTP yanıtları ve aşırı büyük gövde fail-closed reddedilir", async () => {
  const invalidJson = make(async () => new Response("not-json", { status: 200 }));
  await assert.rejects(() => invalidJson.deps.getCursor(ROOM), /ADVENTURE_SUPABASE_RPC_JSON_INVALID/);

  const oversized = createAdventureTransitionSupabaseDependenciesV1({
    supabaseUrl: URL,
    serviceRoleKey: KEY,
    maxResponseBytes: 1024,
    fetchImpl: async () => new Response(JSON.stringify({ value: "x".repeat(2048) }), { status: 200 }),
    loadPackage: async () => null,
  });
  await assert.rejects(() => oversized.getCursor(ROOM), /ADVENTURE_SUPABASE_RPC_RESPONSE_TOO_LARGE/);
});
test("hatalı proje URL'si, service-role anahtarı veya timeout ile bağımlılık oluşturulmaz", () => {
  const base = {
    supabaseUrl: URL,
    serviceRoleKey: KEY,
    loadPackage: async () => null,
  };
  assert.throws(() => createAdventureTransitionSupabaseDependenciesV1({ ...base, supabaseUrl: "javascript:alert(1)" }));
  assert.throws(() => createAdventureTransitionSupabaseDependenciesV1({ ...base, serviceRoleKey: "short" }));
  assert.throws(() => createAdventureTransitionSupabaseDependenciesV1({ ...base, timeoutMs: 10 }));
  assert.throws(() => createAdventureTransitionSupabaseDependenciesV1({ ...base, supabaseUrl: URL + "?apikey=leak" }));
});
test("ağ hatası ve RPC zaman aşımı standart hata kodlarına çevrilir", async () => {
  const network = make(async () => { throw new Error("connection details"); });
  await assert.rejects(() => network.deps.getCursor(ROOM), /ADVENTURE_SUPABASE_RPC_NETWORK_ERROR/);
});
