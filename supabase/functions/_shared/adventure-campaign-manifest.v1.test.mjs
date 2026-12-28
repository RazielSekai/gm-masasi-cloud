import test from "node:test";
import assert from "node:assert/strict";
import {
  validateAdventureCampaignManifestV1,
  resolveAdventureCampaignDependenciesV1,
} from "./adventure-campaign-manifest.v1.ts";

function validManifest() {
  return {
    protocol: "GM_ADVENTURE_CAMPAIGN_MANIFEST_V1",
    schema_version: 1,
    campaign_id: "razielin-intikami",
    campaign_version: "1.0.0",
    title: "Raziel'in İntikamı",
    world: {
      package_id: "beowyn-world",
      package_version: "2.1.0",
      content_sha256: "a".repeat(64)
    },
    adventure_modules: [
      {
        package_id: "birinci-bolum",
        package_version: "1.3.1",
        content_sha256: "b".repeat(64)
      },
      {
        package_id: "ikinci-bolum",
        package_version: "1.0.0",
        content_sha256: "c".repeat(64)
      }
    ],
    reference_packs: [
      {
        package_id: "npc-core",
        package_version: "1.2.0",
        content_sha256: "d".repeat(64)
      },
      {
        package_id: "world-places",
        package_version: "1.0.0",
        content_sha256: "e".repeat(64)
      }
    ],
    start_adventure_id: "birinci-bolum"
  };
}

function validRegistry() {
  const manifest = validManifest();
  return [
    { package_kind: "world", ...manifest.world },
    ...manifest.adventure_modules.map((x) => ({ package_kind: "adventure", ...x })),
    ...manifest.reference_packs.map((x) => ({ package_kind: "reference", ...x }))
  ];
}

test("dünya, macera modülleri ve referans paketleri pinleyen manifesto kabul edilir", () => {
  const result = validateAdventureCampaignManifestV1(validManifest());
  assert.equal(result.ok, true);
  assert.deepEqual(result.issues, []);
});

test("başlangıç macerası manifestodaki modüllerden biri olmalıdır", () => {
  const input = validManifest();
  input.start_adventure_id = "not-included";
  const result = validateAdventureCampaignManifestV1(input);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "start_adventure_not_in_manifest"));
});

test("paket sürümleri exact SemVer olmalı; latest ve branch adı kabul edilmez", () => {
  const input = validManifest();
  input.adventure_modules[0].package_version = "latest";
  input.reference_packs[0].package_version = "main";
  const result = validateAdventureCampaignManifestV1(input);
  assert.equal(result.ok, false);
  assert.ok(result.issues.filter((x) => x.code === "invalid_package_version").length >= 2);
});

test("içerik SHA-256 özeti zorunlu ve küçük harfli olmalıdır", () => {
  const input = validManifest();
  input.world.content_sha256 = "A".repeat(64);
  const result = validateAdventureCampaignManifestV1(input);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "invalid_content_digest"));
});

test("aynı paket türünde aynı paket kimliği iki kez pinlenemez", () => {
  const input = validManifest();
  input.reference_packs.push({
    package_id: "npc-core",
    package_version: "2.0.0",
    content_sha256: "f".repeat(64)
  });
  const result = validateAdventureCampaignManifestV1(input);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "duplicate_package_id"));
});

test("bilinmeyen manifest alanları ve protokol sürümü reddedilir", () => {
  const input = validManifest();
  input.untrusted_source_url = "https://example.invalid/latest.json";
  input.schema_version = 3;
  const result = validateAdventureCampaignManifestV1(input);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "unknown_key"));
  assert.ok(result.issues.some((x) => x.code === "unsupported_schema_version"));
});

test("tam kimlik, sürüm, tür ve digest eşleşmesiyle bağımlılıklar çözülür", () => {
  const result = resolveAdventureCampaignDependenciesV1(validManifest(), validRegistry());
  assert.equal(result.ok, true);
  assert.deepEqual(result.issues, []);
  assert.equal(result.dependencies.length, 5);
});

test("kayıt dizininde olmayan tam sürüm reddedilir", () => {
  const registry = validRegistry().slice(1);
  const result = resolveAdventureCampaignDependenciesV1(validManifest(), registry);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "dependency_missing"));
});

test("aynı paket sürümünün digest'i değişmişse bağımlılık reddedilir", () => {
  const registry = validRegistry();
  registry[1].content_sha256 = "f".repeat(64);
  const result = resolveAdventureCampaignDependenciesV1(validManifest(), registry);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "dependency_digest_mismatch"));
});

test("aynı kimlik ve sürüm başka paket türünde kayıtlıysa yanlış tür kabul edilmez", () => {
  const registry = validRegistry().filter((x) => x.package_kind !== "world");
  registry.push({
    package_kind: "reference",
    package_id: "beowyn-world",
    package_version: "2.1.0",
    content_sha256: "a".repeat(64)
  });
  const result = resolveAdventureCampaignDependenciesV1(validManifest(), registry);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "dependency_missing"));
});

test("kayıt dizinindeki yinelenen paket girdileri reddedilir", () => {
  const registry = validRegistry();
  registry.push({ ...registry[0] });
  const result = resolveAdventureCampaignDependenciesV1(validManifest(), registry);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "duplicate_registry_entry"));
});

test("bozuk kayıt dizini ve bozuk manifestolu çözümleme reddedilir", () => {
  assert.equal(resolveAdventureCampaignDependenciesV1(validManifest(), {}).ok, false);
  const invalid = validManifest();
  invalid.world = null;
  assert.equal(resolveAdventureCampaignDependenciesV1(invalid, validRegistry()).ok, false);
});

test("boş referans paketi listesi kabul edilir", () => {
  const input = validManifest();
  input.reference_packs = [];
  assert.equal(validateAdventureCampaignManifestV1(input).ok, true);
});
