import test from "node:test";
import assert from "node:assert/strict";
import { createAdventureCatalogSourceV1 } from "./adventure-catalog-source.v1.ts";

const COMMIT = "a".repeat(40);

function packageValue() {
  return {
    protocol: "GM_ADVENTURE_PACKAGE_V1",
    schema_version: 1,
    package_id: "sample-adventure",
    package_version: "1.0.0",
    title: "Örnek Macera",
    start_node_id: "node:baslangic",
    chapters: [{
      chapter_id: "chapter:bolum-bir",
      title: "Birinci Bölüm",
      description: "Paket yükleyicisi için sözleşme test verisi.",
      nodes: [{
        node_id: "node:baslangic",
        title: "Başlangıç",
        description: "İçeriği yalnızca test amaçlıdır.",
        entry_conditions: [],
        objectives: [],
        npc_refs: [],
        clue_refs: [],
        secret_refs: [],
        completion_conditions: [],
        transitions: [],
      }],
    }],
  };
}

function catalog(status = "published") {
  return {
    protocol: "GM_ADVENTURE_CATALOG_V1",
    schema_version: 1,
    packages: [{
      package_id: "sample-adventure",
      package_version: "1.0.0",
      status,
      path: "packages/sample-adventure/1.0.0.json",
    }],
  };
}

function jsonResponse(value) {
  return new Response(JSON.stringify(value), {
    status: 200,
    headers: { "content-type": "application/json" },
  });
}

function makeSource(status = "published", pkg = packageValue()) {
  const calls = [];
  const source = createAdventureCatalogSourceV1({
    repositoryOwner: "RazielSekai",
    repositoryName: "gm-masasi-cloud",
    commitSha: COMMIT,
    fetchImpl: async (url, init) => {
      calls.push({ url: String(url), init });
      if (String(url).endsWith("/adventures/catalog.v1.json")) return jsonResponse(catalog(status));
      if (String(url).endsWith("/adventures/packages/sample-adventure/1.0.0.json")) return jsonResponse(pkg);
      return new Response("", { status: 404 });
    },
  });
  return { source, calls };
}

test("yükleyici yalnızca commit SHA ile sabitlenmiş katalog ve paket kaynağını okur", async () => {
  const { source, calls } = makeSource();
  const result = await source.loadPublishedPackage("sample-adventure", "1.0.0");
  assert.equal(result.package.package_id, "sample-adventure");
  assert.equal(result.source.commit_sha, COMMIT);
  assert.equal(result.source.path, "adventures/packages/sample-adventure/1.0.0.json");
  assert.equal(calls.length, 2);
  assert.ok(calls.every((call) => call.url.includes("/" + COMMIT + "/")));
  assert.ok(calls.every((call) => call.init.redirect === "error"));
});

test("taslak paket kaynağı okunmaz ve yüklenemez", async () => {
  const { source, calls } = makeSource("draft");
  await assert.rejects(
    () => source.loadPublishedPackage("sample-adventure", "1.0.0"),
    /ADVENTURE_PACKAGE_VERSION_NOT_PUBLISHED/,
  );
  assert.equal(calls.length, 1);
});

test("katalogda bulunmayan sürüm yüklenemez", async () => {
  const { source, calls } = makeSource();
  await assert.rejects(
    () => source.loadPublishedPackage("sample-adventure", "2.0.0"),
    /ADVENTURE_PACKAGE_VERSION_NOT_LISTED/,
  );
  assert.equal(calls.length, 1);
});

test("paket dosyasının kimliği katalog girdisiyle eşleşmelidir", async () => {
  const wrong = packageValue();
  wrong.package_version = "2.0.0";
  const { source } = makeSource("published", wrong);
  await assert.rejects(
    () => source.loadPublishedPackage("sample-adventure", "1.0.0"),
    /ADVENTURE_PACKAGE_SOURCE_IDENTITY_MISMATCH/,
  );
});

test("yayımlanmış paket dosyası mevcut paket sözleşmesini de geçmelidir", async () => {
  const wrong = packageValue();
  wrong.unreviewed_field = true;
  const { source } = makeSource("published", wrong);
  await assert.rejects(
    () => source.loadPublishedPackage("sample-adventure", "1.0.0"),
    /ADVENTURE_PACKAGE_SOURCE_VALIDATION_FAILED/,
  );
});

test("branch adı, kısaltılmış SHA ve URL parçası kaynak sürümü olarak kabul edilmez", () => {
  for (const commitSha of ["main", "abcdef0", COMMIT + "#fragment"]) {
    assert.throws(
      () => createAdventureCatalogSourceV1({
        repositoryOwner: "RazielSekai",
        repositoryName: "gm-masasi-cloud",
        commitSha,
        fetchImpl: fetch,
      }),
      /ADVENTURE_SOURCE_COMMIT_SHA_REQUIRED/,
    );
  }
});

test("geçersiz depo girdileri ağ isteğinden önce reddedilir", () => {
  assert.throws(
    () => createAdventureCatalogSourceV1({
      repositoryOwner: "../other",
      repositoryName: "gm-masasi-cloud",
      commitSha: COMMIT,
    }),
    /ADVENTURE_SOURCE_OWNER_INVALID/,
  );
});
