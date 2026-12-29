import test from "node:test";
import assert from "node:assert/strict";
import {
  createAdventurePackageStorageByteSourceV1,
  ADVENTURE_PRIVATE_PACKAGE_BUCKET_V1
} from "./adventure-package-storage.v1.ts";

const options = {
  supabaseUrl: "https://project.supabase.co",
  serviceRoleKey: "service-role-secret-key-long-enough"
};
const request = {
  package_kind: "adventure",
  package_id: "first-adventure",
  package_version: "1.0.0"
};
const payload = new TextEncoder().encode('{"protocol":"GM_ADVENTURE_PACKAGE_V1"}');

test("paket kaynağı sabit private bucket yolunu kullanır ve ham bayt döndürür", async () => {
  let captured;
  const source = createAdventurePackageStorageByteSourceV1({
    ...options,
    fetchImpl: async (url, init) => {
      captured = { url: String(url), init };
      return new Response(payload, {
        status: 200,
        headers: { "content-length": String(payload.length) }
      });
    }
  });
  const bytes = await source(request);
  assert.deepEqual(bytes, payload);
  assert.equal(
    captured.url,
    "https://project.supabase.co/storage/v1/object/authenticated/" +
      ADVENTURE_PRIVATE_PACKAGE_BUCKET_V1 +
      "/packages/adventure/first-adventure/1.0.0.json"
  );
  assert.equal(captured.init.method, "GET");
  assert.equal(captured.init.headers.apikey, options.serviceRoleKey);
  assert.equal(captured.init.headers.authorization, "Bearer " + options.serviceRoleKey);
  assert.equal(captured.init.headers["cache-control"], "no-store");
});

test("sürüm ve kimlik segmentleri URL path traversal yapamaz", async () => {
  let calls = 0;
  const source = createAdventurePackageStorageByteSourceV1({
    ...options,
    fetchImpl: async () => {
      calls++;
      return new Response(payload);
    }
  });
  await assert.rejects(
    source({ ...request, package_id: "../../private-secrets" }),
    /ADVENTURE_STORAGE_PACKAGE_IDENTITY_INVALID/
  );
  await assert.rejects(
    source({ ...request, package_version: "1.0.0/../../other" }),
    /ADVENTURE_STORAGE_PACKAGE_IDENTITY_INVALID/
  );
  await assert.rejects(
    source({ ...request, package_kind: "manifest" }),
    /ADVENTURE_STORAGE_PACKAGE_IDENTITY_INVALID/
  );
  assert.equal(calls, 0);
});

test("bulunmayan private Storage nesnesi null döndürür", async () => {
  const source = createAdventurePackageStorageByteSourceV1({
    ...options,
    fetchImpl: async () => new Response("not found", { status: 404 })
  });
  assert.equal(await source(request), null);
});

test("HTTP hata gövdesi veya sırlar üst katmana sızdırılmaz", async () => {
  const source = createAdventurePackageStorageByteSourceV1({
    ...options,
    fetchImpl: async () => new Response("service-role-secret-key-long-enough internal details", { status: 500 })
  });
  await assert.rejects(
    source(request),
    (error) => error.message === "ADVENTURE_STORAGE_HTTP_500" &&
      !error.message.includes(options.serviceRoleKey)
  );
});

test("bildirilen içerik uzunluğu üst sınırı aşarsa gövde okunmadan reddedilir", async () => {
  let cancelled = false;
  const source = createAdventurePackageStorageByteSourceV1({
    ...options,
    fetchImpl: async () => new Response(new ReadableStream({
      cancel() { cancelled = true; }
    }), {
      status: 200,
      headers: { "content-length": "256001" }
    })
  });
  await assert.rejects(source(request), /ADVENTURE_STORAGE_OBJECT_TOO_LARGE/);
  assert.equal(cancelled, true);
});

test("content-length olmasa da akış boyutu sınırı uygulanır", async () => {
  const large = new Uint8Array(1_100);
  const source = createAdventurePackageStorageByteSourceV1({
    ...options,
    maxObjectBytes: 1_000,
    fetchImpl: async () => new Response(large)
  });
  await assert.rejects(source(request), /ADVENTURE_STORAGE_OBJECT_TOO_LARGE/);
});

test("boş nesne reddedilir", async () => {
  const source = createAdventurePackageStorageByteSourceV1({
    ...options,
    fetchImpl: async () => new Response(new Uint8Array())
  });
  await assert.rejects(source(request), /ADVENTURE_STORAGE_OBJECT_EMPTY/);
});

test("timeout hata ayrıntısı vermeden döner", async () => {
  const source = createAdventurePackageStorageByteSourceV1({
    ...options,
    timeoutMs: 500,
    fetchImpl: async (_url, init) => await new Promise((_resolve, reject) => {
      init.signal.addEventListener("abort", () => reject(new Error("private timeout detail")), { once: true });
    })
  });
  await assert.rejects(source(request), /ADVENTURE_STORAGE_TIMEOUT/);
});

test("hatalı bağlantı ayarları daha istek yapılmadan reddedilir", () => {
  assert.throws(
    () => createAdventurePackageStorageByteSourceV1({ ...options, supabaseUrl: "not a url" }),
    /ADVENTURE_STORAGE_URL_INVALID/
  );
  assert.throws(
    () => createAdventurePackageStorageByteSourceV1({ ...options, serviceRoleKey: "short" }),
    /ADVENTURE_STORAGE_SERVICE_ROLE_KEY_REQUIRED/
  );
  assert.throws(
    () => createAdventurePackageStorageByteSourceV1({ ...options, timeoutMs: 10 }),
    /ADVENTURE_STORAGE_TIMEOUT_INVALID/
  );
  assert.throws(
    () => createAdventurePackageStorageByteSourceV1({ ...options, maxObjectBytes: 256001 }),
    /ADVENTURE_STORAGE_RESPONSE_LIMIT_INVALID/
  );
});
