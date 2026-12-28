import test from "node:test";
import assert from "node:assert/strict";
import {
  validateAdventureWorldPackageV1,
  resolveAdventureWorldReferencePacksV1,
} from "./adventure-world-package.v1.ts";

function validWorld() {
  return {
    protocol: "GM_ADVENTURE_WORLD_PACKAGE_V1",
    schema_version: 1,
    package_id: "beowyn-world",
    package_version: "2.1.0",
    title: "Beowyn",
    summary: "Kadim ittifaklar ve parçalanmış krallıklarla şekillenmiş bir dünya.",
    reference_packs: [
      {
        package_id: "beowyn-regions",
        package_version: "1.0.0",
        content_sha256: "a".repeat(64)
      },
      {
        package_id: "beowyn-factions",
        package_version: "2.0.0",
        content_sha256: "b".repeat(64)
      }
    ]
  };
}

function validRegistry() {
  return validWorld().reference_packs.map((x) => ({ ...x }));
}

test("dünya paketi temel kimliği ve tam referans sabitlemeleriyle kabul edilir", () => {
  const result = validateAdventureWorldPackageV1(validWorld());
  assert.equal(result.ok, true);
  assert.deepEqual(result.issues, []);
});

test("dünya referans paketleri exact kimlik, sürüm ve digest ile çözülür", () => {
  const result = resolveAdventureWorldReferencePacksV1(validWorld(), validRegistry());
  assert.equal(result.ok, true);
  assert.deepEqual(result.issues, []);
  assert.equal(result.reference_packs.length, 2);
});

test("eksik dünya referans paketi reddedilir", () => {
  const result = resolveAdventureWorldReferencePacksV1(validWorld(), validRegistry().slice(1));
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "world_reference_missing"));
});

test("dünya referans paketi digest uyuşmazlığı reddedilir", () => {
  const registry = validRegistry();
  registry[0].content_sha256 = "f".repeat(64);
  const result = resolveAdventureWorldReferencePacksV1(validWorld(), registry);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "world_reference_digest_mismatch"));
});

test("dünya içindeki yinelenen referans paketi kimliği reddedilir", () => {
  const input = validWorld();
  input.reference_packs.push({
    package_id: "beowyn-regions",
    package_version: "2.0.0",
    content_sha256: "c".repeat(64)
  });
  const result = validateAdventureWorldPackageV1(input);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "duplicate_reference_package"));
});

test("bozuk paket sürümü, digest ve bilinmeyen alan reddedilir", () => {
  const input = validWorld();
  input.package_version = "latest";
  input.reference_packs[0].content_sha256 = "not-a-digest";
  input.untrusted_url = "https://example.invalid";
  const result = validateAdventureWorldPackageV1(input);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "invalid_package_version"));
  assert.ok(result.issues.some((x) => x.code === "invalid_content_digest"));
  assert.ok(result.issues.some((x) => x.code === "unknown_key"));
});

test("bozuk ve yinelenen güvenilir kayıt girdileri reddedilir", () => {
  const registry = validRegistry();
  registry.push({ ...registry[0] });
  const result = resolveAdventureWorldReferencePacksV1(validWorld(), registry);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "duplicate_registry_entry"));
});

test("boş referans listeli dünya paketi kabul edilir", () => {
  const input = validWorld();
  input.reference_packs = [];
  assert.equal(validateAdventureWorldPackageV1(input).ok, true);
});

test("dünya paketi olmayan çözümleme reddedilir", () => {
  assert.equal(resolveAdventureWorldReferencePacksV1(null, []).ok, false);
});
