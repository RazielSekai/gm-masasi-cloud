import test from "node:test";
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { createAdventurePackageImportServiceV1 } from "./adventure-package-import-service.v1.ts";
import { ADVENTURE_PRIVATE_PACKAGE_BUCKET_V1 } from "./adventure-package-storage.v1.ts";

function adventureBytes() {
  return new TextEncoder().encode(JSON.stringify({
    protocol: "GM_ADVENTURE_PACKAGE_V1",
    schema_version: 1,
    package_id: "imported-adventure",
    package_version: "1.0.0",
    title: "Imported Adventure",
    start_node_id: "node:start",
    chapters: [{
      chapter_id: "chapter:first",
      title: "First Chapter",
      description: "Chapter description.",
      nodes: [{
        node_id: "node:start",
        title: "Start",
        description: "Opening scene.",
        entry_conditions: [],
        objectives: [],
        npc_refs: [],
        clue_refs: [],
        secret_refs: [],
        completion_conditions: [],
        transitions: []
      }]
    }]
  }));
}
function packageUploadResponse() {
  return async (url, init) => {
    assert.ok(String(url).includes("/storage/v1/object/" + ADVENTURE_PRIVATE_PACKAGE_BUCKET_V1 + "/"));
    assert.equal(init.method, "POST");
    assert.equal(init.headers["x-upsert"], "false");
    return new Response("{}", { status: 200 });
  };
}
function worldBytes() {
  return new TextEncoder().encode(JSON.stringify({
    protocol: "GM_ADVENTURE_WORLD_PACKAGE_V1",
    schema_version: 1,
    package_id: "imported-world",
    package_version: "1.0.0",
    title: "Imported World",
    summary: "World summary.",
    reference_packs: []
  }));
}
function sha256(value) {
  return createHash("sha256").update(value).digest("hex");
}
function manifest() {
  return {
    protocol: "GM_ADVENTURE_CAMPAIGN_MANIFEST_V1",
    schema_version: 1,
    campaign_id: "imported-campaign",
    campaign_version: "1.0.0",
    title: "Imported Campaign",
    world: {
      package_id: "imported-world",
      package_version: "1.0.0",
      content_sha256: sha256(worldBytes())
    },
    adventure_modules: [{
      package_id: "imported-adventure",
      package_version: "1.0.0",
      content_sha256: sha256(adventureBytes())
    }],
    reference_packs: [],
    start_adventure_id: "imported-adventure"
  };
}
async function campaignStorageFetch(url, init) {
  const value = String(url);
  if (init.method !== "GET") return new Response("unexpected upload", { status: 500 });
  if (value.includes("/packages/world/imported-world/1.0.0.json")) {
    return new Response(worldBytes(), { status: 200, headers: { "content-type": "application/json" } });
  }
  if (value.includes("/packages/adventure/imported-adventure/1.0.0.json")) {
    return new Response(adventureBytes(), { status: 200, headers: { "content-type": "application/json" } });
  }
  return new Response("not found", { status: 404 });
}
function createService({ storageFetch = packageUploadResponse(), registryFetch }) {
  return createAdventurePackageImportServiceV1({
    storage: {
      supabaseUrl: "https://project.supabase.co",
      serviceRoleKey: "storage-service-role-secret-long-enough",
      fetchImpl: storageFetch
    },
    registry: {
      supabaseUrl: "https://project.supabase.co",
      serviceRoleKey: "registry-service-role-secret-long-enough",
      fetchImpl: registryFetch ?? (async () => new Response(
        JSON.stringify({ status: "registered_or_existing" }),
        { status: 200 }
      ))
    }
  });
}

test("import servisi önce private Storage upload, sonra exact metadata kayıt çağrısı yapar", async () => {
  const sequence = [];
  const service = createService({
    storageFetch: async (url, init) => {
      sequence.push("storage");
      assert.equal(init.headers["x-upsert"], "false");
      return new Response("{}", { status: 200 });
    },
    registryFetch: async (url, init) => {
      sequence.push("registry");
      assert.ok(String(url).endsWith("/rpc/gm_adventure_register_package_metadata_v1"));
      const body = JSON.parse(init.body);
      assert.equal(body.p_package_id, "imported-adventure");
      assert.equal(body.p_package_kind, "adventure");
      assert.equal(body.p_content_sha256.length, 64);
      return new Response(JSON.stringify({ status: "registered_or_existing" }), { status: 200 });
    }
  });

  const result = await service.importPackage("adventure", adventureBytes());
  assert.equal(result.status, "published_and_registered");
  assert.deepEqual(sequence, ["storage", "registry"]);
  assert.equal(result.package.package_id, "imported-adventure");
});

test("registry conflict olduğunda yüklenmiş nesne sessizce başarı sayılmaz veya silinmez", async () => {
  let storageCalls = 0;
  const service = createService({
    storageFetch: async () => {
      storageCalls++;
      return new Response("{}", { status: 200 });
    },
    registryFetch: async () => new Response(JSON.stringify({
      status: "conflict",
      error_code: "ADVENTURE_PACKAGE_VERSION_ALREADY_REGISTERED"
    }), { status: 200 })
  });
  const result = await service.importPackage("adventure", adventureBytes());
  assert.equal(result.status, "uploaded_but_unregistered");
  assert.equal(result.error_code, "ADVENTURE_PACKAGE_VERSION_ALREADY_REGISTERED");
  assert.equal(storageCalls, 1);
  assert.equal(result.package.object_path, "packages/adventure/imported-adventure/1.0.0.json");
});

test("registry bağlantısı başarısız olursa uploaded-but-unregistered durumu döner", async () => {
  const service = createService({
    registryFetch: async () => new Response("private internal detail", { status: 503 })
  });
  const result = await service.importPackage("adventure", adventureBytes());
  assert.equal(result.status, "uploaded_but_unregistered");
  assert.equal(result.error_code, "ADVENTURE_REGISTRY_HTTP_503");
  assert.equal(result.package.content_sha256.length, 64);
});

test("publisher şema hatası verirse registry'ye çağrı yapılmaz", async () => {
  let registryCalls = 0;
  const service = createService({
    registryFetch: async () => {
      registryCalls++;
      return new Response(JSON.stringify({ status: "registered_or_existing" }), { status: 200 });
    }
  });
  const result = await service.importPackage(
    "adventure",
    new TextEncoder().encode(JSON.stringify({ protocol: "invalid" }))
  );
  assert.equal(result.status, "publish_failed_or_outcome_unknown");
  assert.equal(result.error_code, "ADVENTURE_PUBLISH_PACKAGE_SCHEMA_INVALID");
  assert.equal(registryCalls, 0);
});

test("kampanya kaydı ve geri okuma strict registry API üzerinden geçer", async () => {
  const calls = [];
  const inputManifest = manifest();
  const service = createService({
    storageFetch: campaignStorageFetch,
    registryFetch: async (url, init) => {
      calls.push({ url: String(url), body: JSON.parse(init.body) });
      if (String(url).endsWith("/rpc/gm_adventure_get_package_metadata_v1")) {
        const world = worldBytes();
        const adventure = adventureBytes();
        const kind = init.body && JSON.parse(init.body).p_package_kind;
        const id = JSON.parse(init.body).p_package_id;
        const version = JSON.parse(init.body).p_package_version;
        const isWorld = kind === "world";
        return new Response(JSON.stringify({
          status: "found",
          package: {
            package_kind: kind,
            package_id: id,
            package_version: version,
            content_sha256: isWorld ? sha256(world) : sha256(adventure),
            byte_length: isWorld ? world.byteLength : adventure.byteLength,
            bucket_id: ADVENTURE_PRIVATE_PACKAGE_BUCKET_V1,
            object_path: isWorld
              ? "packages/world/imported-world/1.0.0.json"
              : "packages/adventure/imported-adventure/1.0.0.json"
          }
        }), { status: 200 });
      }
      if (String(url).endsWith("/rpc/gm_adventure_register_campaign_manifest_v1")) {
        return new Response(JSON.stringify({ status: "registered_or_existing" }), { status: 200 });
      }
      return new Response(JSON.stringify({ status: "found", manifest: inputManifest }), { status: 200 });
    }
  });
  const registered = await service.registerCampaignManifest(inputManifest);
  const loaded = await service.getCampaignManifest("imported-campaign", "1.0.0");
  assert.equal(registered.status, "registered_or_existing");
  assert.equal(loaded.campaign_id, "imported-campaign");
  assert.equal(calls.length, 4);
  assert.ok(calls.some((x) => x.url.endsWith("/rpc/gm_adventure_get_package_metadata_v1")));
});

test("campaign loader composable wrapper delegates to trusted raw-byte loader", async () => {
  const service = createService({});
  const bytes = adventureBytes();
  const { createHash } = await import("node:crypto");
  const digest = (v) => createHash("sha256").update(v).digest("hex");
  const world = {
    protocol: "GM_ADVENTURE_WORLD_PACKAGE_V1",
    schema_version: 1,
    package_id: "imported-world",
    package_version: "1.0.0",
    title: "Imported World",
    summary: "World summary.",
    reference_packs: []
  };
  const worldBytes = new TextEncoder().encode(JSON.stringify(world));
  const manifestValue = {
    protocol: "GM_ADVENTURE_CAMPAIGN_MANIFEST_V1",
    schema_version: 1,
    campaign_id: "imported-campaign",
    campaign_version: "1.0.0",
    title: "Imported Campaign",
    world: {
      package_id: "imported-world",
      package_version: "1.0.0",
      content_sha256: digest(worldBytes)
    },
    adventure_modules: [{
      package_id: "imported-adventure",
      package_version: "1.0.0",
      content_sha256: digest(bytes)
    }],
    reference_packs: [],
    start_adventure_id: "imported-adventure"
  };
  const result = await service.loadCampaign(manifestValue, async (request) => {
    if (request.package_kind === "world") return worldBytes;
    if (request.package_kind === "adventure") return bytes;
    return null;
  });
  assert.equal(result.ok, true);
});


test("paket dosyası yoksa kampanya manifestosu registry'ye kaydedilmez", async () => {
  let registryCalls = 0;
  const service = createService({
    storageFetch: async () => new Response("not found", { status: 404 }),
    registryFetch: async () => {
      registryCalls++;
      return new Response(JSON.stringify({ status: "registered_or_existing" }), { status: 200 });
    }
  });
  const result = await service.registerCampaignManifest(manifest());
  assert.equal(result.status, "rejected");
  assert.equal(result.error_code, "ADVENTURE_IMPORT_CAMPAIGN_PACKAGE_GRAPH_INVALID");
  assert.equal(registryCalls, 0);
});


test("metadata registry eksikse kampanya manifestosu kaydedilmez", async () => {
  const calls = [];
  const service = createService({
    storageFetch: campaignStorageFetch,
    registryFetch: async (url, init) => {
      const path = String(url);
      calls.push(path);
      if (path.endsWith("/rpc/gm_adventure_get_package_metadata_v1")) {
        const body = JSON.parse(init.body);
        if (body.p_package_kind === "adventure") {
          return new Response(JSON.stringify({ status: "not_found" }), { status: 200 });
        }
        const bytes = worldBytes();
        return new Response(JSON.stringify({
          status: "found",
          package: {
            package_kind: "world",
            package_id: "imported-world",
            package_version: "1.0.0",
            content_sha256: sha256(bytes),
            byte_length: bytes.byteLength,
            bucket_id: ADVENTURE_PRIVATE_PACKAGE_BUCKET_V1,
            object_path: "packages/world/imported-world/1.0.0.json"
          }
        }), { status: 200 });
      }
      throw new Error("Campaign manifest registration must not be reached");
    }
  });
  const result = await service.registerCampaignManifest(manifest());
  assert.equal(result.status, "rejected");
  assert.equal(result.error_code, "ADVENTURE_IMPORT_PACKAGE_METADATA_NOT_REGISTERED");
  assert.equal(calls.length, 2);
});
