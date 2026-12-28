import test from "node:test";
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import {
  createAdventurePackagePublisherV1
} from "./adventure-package-publisher.v1.ts";
import { ADVENTURE_PRIVATE_PACKAGE_BUCKET_V1 } from "./adventure-package-storage.v1.ts";

const options = {
  supabaseUrl: "https://project.supabase.co",
  serviceRoleKey: "service-role-secret-key-long-enough"
};
function digest(bytes) {
  return createHash("sha256").update(bytes).digest("hex");
}
function packageValue(kind) {
  if (kind === "world") return {
    protocol: "GM_ADVENTURE_WORLD_PACKAGE_V1",
    schema_version: 1,
    package_id: "test-world",
    package_version: "1.0.0",
    title: "Test Dünyası",
    summary: "Dünya özeti.",
    reference_packs: []
  };
  if (kind === "reference") return {
    protocol: "GM_ADVENTURE_REFERENCE_PACK_V1",
    schema_version: 1,
    package_id: "test-reference",
    package_version: "1.0.0",
    title: "Test Referansları",
    records: [{
      ref_id: "npc:aldrin",
      kind: "npc",
      name: "Aldrin",
      summary: "Tüccar.",
      player_visibility: "public"
    }]
  };
  return {
    protocol: "GM_ADVENTURE_PACKAGE_V1",
    schema_version: 1,
    package_id: "test-adventure",
    package_version: "1.0.0",
    title: "Test Macerası",
    start_node_id: "node:start",
    chapters: [{
      chapter_id: "chapter:first",
      title: "İlk Bölüm",
      description: "İlk bölümün açıklaması.",
      nodes: [{
        node_id: "node:start",
        title: "Başlangıç",
        description: "Başlangıç sahnesinin açıklaması.",
        entry_conditions: [],
        objectives: [],
        npc_refs: ["npc:aldrin"],
        clue_refs: [],
        secret_refs: [],
        completion_conditions: [],
        transitions: []
      }]
    }]
  };
}
function encode(value) {
  return new TextEncoder().encode(JSON.stringify(value));
}

test("doğrulanmış macera paketi private bucket'a tam sürüm yolu ile yüklenir", async () => {
  const bytes = encode(packageValue("adventure"));
  let captured;
  const publish = createAdventurePackagePublisherV1({
    ...options,
    fetchImpl: async (url, init) => {
      captured = { url: String(url), init, bytes: new Uint8Array(init.body) };
      return new Response("{}", { status: 200 });
    }
  });
  const result = await publish("adventure", bytes);
  assert.equal(result.status, "uploaded");
  assert.equal(result.package_id, "test-adventure");
  assert.equal(result.package_version, "1.0.0");
  assert.equal(result.content_sha256, digest(bytes));
  assert.equal(result.byte_length, bytes.byteLength);
  assert.equal(result.bucket, ADVENTURE_PRIVATE_PACKAGE_BUCKET_V1);
  assert.equal(
    captured.url,
    "https://project.supabase.co/storage/v1/object/" +
      ADVENTURE_PRIVATE_PACKAGE_BUCKET_V1 +
      "/packages/adventure/test-adventure/1.0.0.json"
  );
  assert.deepEqual(captured.bytes, bytes);
  assert.equal(captured.init.method, "POST");
  assert.equal(captured.init.headers["content-type"], "application/json");
  assert.equal(captured.init.headers["x-upsert"], "false");
  assert.equal(captured.init.headers.authorization, "Bearer " + options.serviceRoleKey);
});

test("world, adventure ve reference paket türlerinin tamamı yayınlanabilir", async () => {
  for (const kind of ["world", "adventure", "reference"]) {
    const bytes = encode(packageValue(kind));
    let called = false;
    const publish = createAdventurePackagePublisherV1({
      ...options,
      fetchImpl: async () => {
        called = true;
        return new Response("{}", { status: 200 });
      }
    });
    const result = await publish(kind, bytes);
    assert.equal(result.package_kind, kind);
    assert.equal(called, true);
  }
});

test("manifesto veya bilinmeyen paket türü yayınlanamaz", async () => {
  const publish = createAdventurePackagePublisherV1({
    ...options,
    fetchImpl: async () => new Response("{}", { status: 200 })
  });
  await assert.rejects(publish("manifest", encode({})), /ADVENTURE_PUBLISH_PACKAGE_KIND_INVALID/);
});

test("geçersiz JSON depoya gönderilmeden reddedilir", async () => {
  let calls = 0;
  const publish = createAdventurePackagePublisherV1({
    ...options,
    fetchImpl: async () => {
      calls++;
      return new Response("{}", { status: 200 });
    }
  });
  await assert.rejects(
    publish("adventure", new TextEncoder().encode("{ invalid")),
    /ADVENTURE_PUBLISH_JSON_INVALID/
  );
  assert.equal(calls, 0);
});

test("şema hatalı paket depoya gönderilmeden reddedilir", async () => {
  const bad = packageValue("adventure");
  bad.unexpected = true;
  let calls = 0;
  const publish = createAdventurePackagePublisherV1({
    ...options,
    fetchImpl: async () => {
      calls++;
      return new Response("{}", { status: 200 });
    }
  });
  await assert.rejects(
    publish("adventure", encode(bad)),
    /ADVENTURE_PUBLISH_PACKAGE_SCHEMA_INVALID/
  );
  assert.equal(calls, 0);
});

test("paket boyutu sınırı upload öncesinde uygulanır", async () => {
  let calls = 0;
  const publish = createAdventurePackagePublisherV1({
    ...options,
    maxPackageBytes: 10,
    fetchImpl: async () => {
      calls++;
      return new Response("{}", { status: 200 });
    }
  });
  await assert.rejects(
    publish("adventure", encode(packageValue("adventure"))),
    /ADVENTURE_PUBLISH_PACKAGE_SIZE_INVALID/
  );
  assert.equal(calls, 0);
});

test("mevcut sürüm yoluna ikinci bir upload overwrite yapmadan reddedilir", async () => {
  const publish = createAdventurePackagePublisherV1({
    ...options,
    fetchImpl: async (_url, init) => {
      assert.equal(init.headers["x-upsert"], "false");
      return new Response('{"statusCode":"409"}', { status: 400 });
    }
  });
  await assert.rejects(
    publish("adventure", encode(packageValue("adventure"))),
    /ADVENTURE_PUBLISH_OBJECT_EXISTS_OR_REJECTED/
  );
});

test("Storage HTTP hataları gizli yanıt içeriğini sızdırmaz", async () => {
  const publish = createAdventurePackagePublisherV1({
    ...options,
    fetchImpl: async () => new Response("private-service-role-details", { status: 503 })
  });
  await assert.rejects(
    publish("adventure", encode(packageValue("adventure"))),
    (error) => error.message === "ADVENTURE_PUBLISH_HTTP_503" &&
      !error.message.includes("private-service-role-details")
  );
});

test("upload timeout standart güvenli hata koduyla döner", async () => {
  const publish = createAdventurePackagePublisherV1({
    ...options,
    timeoutMs: 500,
    fetchImpl: async (_url, init) => await new Promise((_resolve, reject) => {
      init.signal.addEventListener("abort", () => reject(new Error("private timeout")), { once: true });
    })
  });
  await assert.rejects(
    publish("adventure", encode(packageValue("adventure"))),
    /ADVENTURE_PUBLISH_TIMEOUT/
  );
});

test("hatalı yayın bağlantı ayarları reddedilir", () => {
  assert.throws(
    () => createAdventurePackagePublisherV1({ ...options, supabaseUrl: "not a url" }),
    /ADVENTURE_PUBLISH_URL_INVALID/
  );
  assert.throws(
    () => createAdventurePackagePublisherV1({ ...options, serviceRoleKey: "short" }),
    /ADVENTURE_PUBLISH_SERVICE_ROLE_KEY_REQUIRED/
  );
  assert.throws(
    () => createAdventurePackagePublisherV1({ ...options, maxPackageBytes: 256001 }),
    /ADVENTURE_PUBLISH_SIZE_LIMIT_INVALID/
  );
});
