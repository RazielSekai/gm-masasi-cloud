import test from "node:test";
import assert from "node:assert/strict";
import {
  createAdventurePackageRegistrySupabaseV1
} from "./adventure-package-registry-supabase.v1.ts";
import { ADVENTURE_PRIVATE_PACKAGE_BUCKET_V1 } from "./adventure-package-storage.v1.ts";

const options = {
  supabaseUrl: "https://project.supabase.co",
  serviceRoleKey: "service-role-secret-key-long-enough"
};
function published() {
  return {
    status: "uploaded",
    package_kind: "adventure",
    package_id: "first-adventure",
    package_version: "1.0.0",
    content_sha256: "a".repeat(64),
    byte_length: 1024,
    bucket: ADVENTURE_PRIVATE_PACKAGE_BUCKET_V1,
    object_path: "packages/adventure/first-adventure/1.0.0.json"
  };
}
function manifest() {
  return {
    protocol: "GM_ADVENTURE_CAMPAIGN_MANIFEST_V1",
    schema_version: 1,
    campaign_id: "first-campaign",
    campaign_version: "1.0.0",
    title: "First Campaign",
    world: {
      package_id: "first-world",
      package_version: "1.0.0",
      content_sha256: "b".repeat(64)
    },
    adventure_modules: [{
      package_id: "first-adventure",
      package_version: "1.0.0",
      content_sha256: "a".repeat(64)
    }],
    reference_packs: [],
    start_adventure_id: "first-adventure"
  };
}
function response(value, status = 200, headers = {}) {
  return new Response(JSON.stringify(value), { status, headers });
}
function create(fetchImpl, extra = {}) {
  const calls = [];
  const client = createAdventurePackageRegistrySupabaseV1({
    ...options,
    ...extra,
    fetchImpl: async (url, init) => {
      calls.push({ url: String(url), init, body: JSON.parse(init.body) });
      return fetchImpl(url, init);
    }
  });
  return { client, calls };
}

test("yüklenmiş paket metadata RPC'sine sabit argümanlarla kaydedilir", async () => {
  const { client, calls } = create(async () => response({ status: "registered_or_existing" }));
  const result = await client.registerPublishedPackage(published());
  assert.equal(result.status, "registered_or_existing");
  assert.equal(calls.length, 1);
  assert.equal(calls[0].url, "https://project.supabase.co/rest/v1/rpc/gm_adventure_register_package_metadata_v1");
  assert.deepEqual(calls[0].body, {
    p_package_kind: "adventure",
    p_package_id: "first-adventure",
    p_package_version: "1.0.0",
    p_content_sha256: "a".repeat(64),
    p_byte_length: 1024,
    p_object_path: "packages/adventure/first-adventure/1.0.0.json"
  });
  assert.equal(calls[0].init.headers.authorization, "Bearer " + options.serviceRoleKey);
});

test("registry conflict ve rejected durumlarını başarı gibi göstermeden döndürür", async () => {
  const conflict = create(async () => response({ status: "conflict", error_code: "VERSION_EXISTS" }));
  assert.equal((await conflict.client.registerPublishedPackage(published())).status, "conflict");
  const rejected = create(async () => response({ status: "rejected", error_code: "BAD_METADATA" }));
  assert.equal((await rejected.client.registerPublishedPackage(published())).status, "rejected");
});

test("geçersiz veya path traversal içeren yayın sonucu registry'ye gönderilmez", async () => {
  let calls = 0;
  const { client } = create(async () => {
    calls++;
    return response({ status: "registered_or_existing" });
  });
  await assert.rejects(
    client.registerPublishedPackage({ ...published(), object_path: "packages/adventure/../../secret.json" }),
    /ADVENTURE_REGISTRY_PUBLISHED_PACKAGE_INVALID/
  );
  await assert.rejects(
    client.registerPublishedPackage({ ...published(), content_sha256: "invalid" }),
    /ADVENTURE_REGISTRY_PUBLISHED_PACKAGE_INVALID/
  );
  assert.equal(calls, 0);
});

test("package metadata exact lookup doğrulanmış metadata döndürür", async () => {
  const { client, calls } = create(async () => response({
    status: "found",
    package: {
      package_kind: "adventure",
      package_id: "first-adventure",
      package_version: "1.0.0",
      content_sha256: "a".repeat(64),
      byte_length: 1024,
      bucket_id: ADVENTURE_PRIVATE_PACKAGE_BUCKET_V1,
      object_path: "packages/adventure/first-adventure/1.0.0.json"
    }
  }));
  const result = await client.getPackageMetadata("adventure", "first-adventure", "1.0.0");
  assert.equal(result.package_id, "first-adventure");
  assert.equal(calls[0].url, "https://project.supabase.co/rest/v1/rpc/gm_adventure_get_package_metadata_v1");
});

test("registry'de olmayan paket metadata'sı null döndürür", async () => {
  const { client } = create(async () => response({ status: "not_found" }));
  assert.equal(await client.getPackageMetadata("reference", "missing", "1.0.0"), null);
});

test("bozuk metadata response reddedilir", async () => {
  const { client } = create(async () => response({
    status: "found",
    package: {
      package_kind: "adventure",
      package_id: "first-adventure",
      package_version: "1.0.0",
      content_sha256: "a".repeat(64),
      byte_length: 1024,
      bucket_id: "public",
      object_path: "https://example.invalid"
    }
  }));
  await assert.rejects(
    client.getPackageMetadata("adventure", "first-adventure", "1.0.0"),
    /ADVENTURE_REGISTRY_METADATA_INVALID/
  );
});

test("kampanya manifestosu strict validation sonrasında sabit RPC'ye kaydedilir", async () => {
  const { client, calls } = create(async () => response({ status: "registered_or_existing" }));
  const result = await client.registerCampaignManifest(manifest());
  assert.equal(result.status, "registered_or_existing");
  assert.equal(calls[0].url, "https://project.supabase.co/rest/v1/rpc/gm_adventure_register_campaign_manifest_v1");
  assert.deepEqual(calls[0].body, { p_manifest: manifest() });
});

test("geçersiz kampanya manifestosu registry çağrısı yapmaz", async () => {
  let calls = 0;
  const { client } = create(async () => {
    calls++;
    return response({ status: "registered_or_existing" });
  });
  const invalid = manifest();
  invalid.start_adventure_id = "not-pinned";
  await assert.rejects(
    client.registerCampaignManifest(invalid),
    /ADVENTURE_REGISTRY_CAMPAIGN_MANIFEST_INVALID/
  );
  assert.equal(calls, 0);
});

test("kampanya manifestosu exact kimlik ve sürümle geri yüklenir", async () => {
  const input = manifest();
  const { client, calls } = create(async () => response({ status: "found", manifest: input }));
  const result = await client.getCampaignManifest("first-campaign", "1.0.0");
  assert.equal(result.campaign_id, "first-campaign");
  assert.equal(calls[0].url, "https://project.supabase.co/rest/v1/rpc/gm_adventure_get_campaign_manifest_v1");
  assert.deepEqual(calls[0].body, {
    p_campaign_id: "first-campaign",
    p_campaign_version: "1.0.0"
  });
});

test("bozuk veya farklı kimlikli stored manifesto reddedilir", async () => {
  const { client } = create(async () => response({
    status: "found",
    manifest: { ...manifest(), campaign_id: "different-campaign" }
  }));
  await assert.rejects(
    client.getCampaignManifest("first-campaign", "1.0.0"),
    /ADVENTURE_REGISTRY_STORED_MANIFEST_INVALID/
  );
});

test("HTTP ve ağ hataları hassas servis ayrıntılarını dışarı sızdırmaz", async () => {
  const { client } = create(async () => new Response("service-role-secret-key-long-enough private response", { status: 503 }));
  await assert.rejects(
    client.getPackageMetadata("adventure", "first-adventure", "1.0.0"),
    (error) => error.message === "ADVENTURE_REGISTRY_HTTP_503" &&
      !error.message.includes(options.serviceRoleKey)
  );
});

test("response byte limiti ve timeout uygulanır", async () => {
  const big = create(async () => new Response(new Uint8Array(2_000), { status: 200 }), { maxResponseBytes: 1_000 });
  await assert.rejects(
    big.client.getPackageMetadata("adventure", "first-adventure", "1.0.0"),
    /ADVENTURE_REGISTRY_RESPONSE_TOO_LARGE/
  );

  const timeout = create(async (_url, init) => await new Promise((_resolve, reject) => {
    init.signal.addEventListener("abort", () => reject(new Error("private network detail")), { once: true });
  }), { timeoutMs: 500 });
  await assert.rejects(
    timeout.client.getPackageMetadata("adventure", "first-adventure", "1.0.0"),
    /ADVENTURE_REGISTRY_TIMEOUT/
  );
});

test("geçersiz URL, service key ve response sınırı reddedilir", () => {
  assert.throws(() => createAdventurePackageRegistrySupabaseV1({
    ...options, supabaseUrl: "not a url"
  }), /ADVENTURE_REGISTRY_URL_INVALID/);
  assert.throws(() => createAdventurePackageRegistrySupabaseV1({
    ...options, serviceRoleKey: "short"
  }), /ADVENTURE_REGISTRY_SERVICE_ROLE_KEY_REQUIRED/);
  assert.throws(() => createAdventurePackageRegistrySupabaseV1({
    ...options, maxResponseBytes: 2_000_001
  }), /ADVENTURE_REGISTRY_RESPONSE_LIMIT_INVALID/);
});


test("campaign directory yalnızca kompakt ve doğrulanmış GM seçim metadata'sı döndürür", async () => {
  const { client, calls } = create(async () => response({
    status: "found",
    campaigns: [{
      campaign_id: "razielin-intikami",
      campaign_version: "1.3.0",
      title: "Raziel'in İntikamı",
      world_package_id: "beowyn-world",
      world_package_version: "2.1.0",
      start_adventure_id: "birinci-bolum",
      registered_at: "2026-12-28T12:00:00.000Z"
    }]
  }));
  const campaigns = await client.listCampaignManifests();
  assert.equal(campaigns.length, 1);
  assert.equal(campaigns[0].title, "Raziel'in İntikamı");
  assert.equal(campaigns[0].campaign_version, "1.3.0");
  assert.equal(calls[0].url, "https://project.supabase.co/rest/v1/rpc/gm_adventure_list_campaigns_v1");
  assert.deepEqual(calls[0].body, {});
  assert.equal("manifest" in campaigns[0], false);
});

test("campaign directory bozuk metadata, aşırı kayıt veya yanlış response durumunda reddedilir", async () => {
  const badEntry = create(async () => response({
    status: "found",
    campaigns: [{
      campaign_id: "bad id",
      campaign_version: "latest",
      title: "",
      world_package_id: "world",
      world_package_version: "1.0.0",
      start_adventure_id: "start",
      registered_at: "yesterday"
    }]
  }));
  await assert.rejects(badEntry.client.listCampaignManifests(), /ADVENTURE_REGISTRY_CAMPAIGN_DIRECTORY_ENTRY_INVALID/);

  const tooMany = create(async () => response({
    status: "found",
    campaigns: Array.from({ length: 101 }, () => ({
      campaign_id: "campaign",
      campaign_version: "1.0.0",
      title: "Campaign",
      world_package_id: "world",
      world_package_version: "1.0.0",
      start_adventure_id: "start",
      registered_at: "2026-12-28T12:00:00Z"
    }))
  }));
  await assert.rejects(tooMany.client.listCampaignManifests(), /ADVENTURE_REGISTRY_CAMPAIGN_DIRECTORY_INVALID/);
});
