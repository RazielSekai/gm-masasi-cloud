import test from "node:test";
import assert from "node:assert/strict";
import {
  resolvePublishedAdventureCatalogEntry,
  validateAdventureCatalog,
} from "./adventure-catalog.v1.ts";

function catalog(packages = []) {
  return {
    protocol: "GM_ADVENTURE_CATALOG_V1",
    schema_version: 1,
    packages,
  };
}

function entry(status = "published", version = "1.0.0") {
  return {
    package_id: "sample-adventure",
    package_version: version,
    status,
    path: "packages/sample-adventure/" + version + ".json",
  };
}

test("boş katalog kaynak iskeleti olarak geçerlidir", () => {
  const result = validateAdventureCatalog(catalog());
  assert.equal(result.ok, true);
  assert.deepEqual(result.catalog.packages, []);
});

test("tam ve kanonik paket girdisi kabul edilir", () => {
  const result = validateAdventureCatalog(catalog([entry()]));
  assert.equal(result.ok, true);
  assert.equal(result.catalog.packages[0].path, "packages/sample-adventure/1.0.0.json");
});

test("taslak veya emekli sürüm atamaya çözümlenmez", () => {
  for (const status of ["draft", "retired"]) {
    const result = resolvePublishedAdventureCatalogEntry(catalog([entry(status)]), "sample-adventure", "1.0.0");
    assert.equal(result.ok, false);
    assert.equal(result.code, "PACKAGE_VERSION_NOT_PUBLISHED");
  }
});

test("yalnızca tam kimlik ve sürüm eşleşmesi yayımlanmış paketi çözümler", () => {
  const result = resolvePublishedAdventureCatalogEntry(catalog([entry()]), "sample-adventure", "1.0.0");
  assert.equal(result.ok, true);
  assert.equal(result.entry.status, "published");
  assert.equal(resolvePublishedAdventureCatalogEntry(catalog([entry()]), "sample-adventure", "2.0.0").code,
    "PACKAGE_VERSION_NOT_LISTED");
});

test("katalog dosya yolundaki traversal ve alternatif yol reddedilir", () => {
  const input = entry();
  input.path = "../../outside.json";
  const result = validateAdventureCatalog(catalog([input]));
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((issue) => issue.code === "noncanonical_package_path"));
});

test("aynı paket kimliği ve sürümü iki kez listelenemez", () => {
  const result = validateAdventureCatalog(catalog([entry(), entry()]));
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((issue) => issue.code === "duplicate_package_version"));
});

test("bilinmeyen alanlar ve geçersiz yayın durumu reddedilir", () => {
  const input = { ...entry("live"), enabled: true };
  const result = validateAdventureCatalog(catalog([input]));
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((issue) => issue.code === "unknown_key"));
  assert.ok(result.issues.some((issue) => issue.code === "invalid_status"));
});

test("katalog protokolü ve semver biçimi katı doğrulanır", () => {
  const input = entry();
  input.package_version = "01.0.0";
  const result = validateAdventureCatalog({
    protocol: "GM_ADVENTURE_CATALOG_V2",
    schema_version: 2,
    packages: [input],
  });
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((issue) => issue.code === "unsupported_protocol"));
  assert.ok(result.issues.some((issue) => issue.code === "unsupported_schema_version"));
  assert.ok(result.issues.some((issue) => issue.code === "invalid_package_version"));
});

test("null, dizi kökü ve beklenmeyen koleksiyon tipi reddedilir", () => {
  assert.equal(validateAdventureCatalog(null).ok, false);
  assert.equal(validateAdventureCatalog([]).ok, false);
  assert.equal(validateAdventureCatalog(catalog(null)).ok, false);
});
