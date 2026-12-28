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
function validPackage() {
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

test("paket registry varsayılan okuyucusu sabit service-only RPC ile sürümlü paketi yükler", async () => {
  const calls = [];
  const packageValue = validPackage();
  const deps = createAdventureTransitionSupabaseDependenciesV1({
    supabaseUrl: URL,
    serviceRoleKey: KEY,
    fetchImpl: async (url, init) => {
      calls.push({ url: String(url), init });
      return response({ status: "found", package: packageValue });
    },
  });
  const loaded = await deps.loadPackage(packageValue.package_id, packageValue.package_version);
  assert.deepEqual(loaded, packageValue);
  assert.equal(calls.length, 1);
  assert.ok(calls[0].url.endsWith("/gm_adventure_get_package_v1"));
  assert.deepEqual(JSON.parse(calls[0].init.body), {
    p_package_id: packageValue.package_id,
    p_package_version: packageValue.package_version,
  });
});
test("paket registry okuyucusu bulunmayan sürümü sessizce kabul etmez", async () => {
  const deps = createAdventureTransitionSupabaseDependenciesV1({
    supabaseUrl: URL,
    serviceRoleKey: KEY,
    fetchImpl: async () => response({ status: "not_found" }),
  });
  await assert.rejects(
    () => deps.loadPackage("missing-package", "1.0.0"),
    /ADVENTURE_PACKAGE_NOT_FOUND/,
  );
});
test("paket registry yazıcısı önce kanonik TypeScript paket doğrulamasını çalıştırır", async () => {
  const calls = [];
  const packageValue = validPackage();
  const deps = createAdventureTransitionSupabaseDependenciesV1({
    supabaseUrl: URL,
    serviceRoleKey: KEY,
    fetchImpl: async (url, init) => {
      calls.push({ url: String(url), init });
      return response({ status: "registered_or_existing", package_id: packageValue.package_id });
    },
  });
  const result = await deps.registerPackage(packageValue);
  assert.equal(result.status, "registered_or_existing");
  assert.equal(calls.length, 1);
  assert.ok(calls[0].url.endsWith("/gm_adventure_register_package_v1"));
  assert.deepEqual(JSON.parse(calls[0].init.body), { p_package: packageValue });
});
test("geçersiz paket veritabanına gönderilmeden reddedilir", async () => {
  let calls = 0;
  const deps = createAdventureTransitionSupabaseDependenciesV1({
    supabaseUrl: URL,
    serviceRoleKey: KEY,
    fetchImpl: async () => {
      calls++;
      return response({ status: "registered_or_existing" });
    },
  });
  await assert.rejects(
    () => deps.registerPackage({ protocol: "wrong", schema_version: 1 }),
    /ADVENTURE_PACKAGE_REGISTRATION_VALIDATION_FAILED/,
  );
  assert.equal(calls, 0);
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

test("yanıt gövdesi beklerken timeout uygulanır ve ayrıntı sızdırılmaz", async () => {
  const deps = createAdventureTransitionSupabaseDependenciesV1({
    supabaseUrl: URL,
    serviceRoleKey: KEY,
    timeoutMs: 500,
    fetchImpl: async (_url, init) => await new Promise((_resolve, reject) => {
      init.signal.addEventListener("abort", () => reject(new Error("private network detail")), { once: true });
    }),
  });
  await assert.rejects(
    () => deps.getCursor(ROOM),
    error => error.message === "ADVENTURE_SUPABASE_RPC_TIMEOUT",
  );
});
