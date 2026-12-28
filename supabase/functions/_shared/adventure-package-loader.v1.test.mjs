import test from "node:test";
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { loadAdventureCampaignPackagesV1 } from "./adventure-package-loader.v1.ts";

function digest(bytes) {
  return createHash("sha256").update(bytes).digest("hex");
}
function encode(value) {
  return new TextEncoder().encode(typeof value === "string" ? value : JSON.stringify(value));
}
function key(kind, id, version) {
  return kind + ":" + id + "@" + version;
}

function makeFixture(options = {}) {
  const referenceValue = options.referenceValue ?? {
    protocol: "GM_ADVENTURE_REFERENCE_PACK_V1",
    schema_version: 1,
    package_id: "shared-entities",
    package_version: "1.0.0",
    title: "Ortak Varlıklar",
    records: [
      {
        ref_id: "npc:aldrin",
        kind: "npc",
        name: "Aldrin",
        summary: "Pazar tüccarı.",
        player_visibility: "public"
      },
      {
        ref_id: "location:market",
        kind: "location",
        name: "Pazar",
        summary: "Şehir pazarı.",
        player_visibility: "public"
      }
    ]
  };
  const referenceBytes = encode(options.referenceRaw ?? referenceValue);
  const referenceDigest = digest(referenceBytes);

  const worldValue = options.worldValue ?? {
    protocol: "GM_ADVENTURE_WORLD_PACKAGE_V1",
    schema_version: 1,
    package_id: "test-world",
    package_version: "1.0.0",
    title: "Test Dünyası",
    summary: "Test dünyasının kanonu.",
    reference_packs: [{
      package_id: "shared-entities",
      package_version: "1.0.0",
      content_sha256: referenceDigest
    }]
  };
  const worldBytes = encode(options.worldRaw ?? worldValue);
  const worldDigest = digest(worldBytes);

  const adventureValue = options.adventureValue ?? {
    protocol: "GM_ADVENTURE_PACKAGE_V1",
    schema_version: 1,
    package_id: "first-adventure",
    package_version: "1.0.0",
    title: "İlk Macera",
    start_node_id: "node:market",
    chapters: [{
      chapter_id: "chapter:opening",
      title: "Açılış",
      description: "Başlangıç sahnesi.",
      nodes: [{
        node_id: "node:market",
        title: "Pazar",
        description: "Oyuncular pazarda.",
        entry_conditions: [],
        objectives: ["Tüccarla görüş"],
        npc_refs: ["npc:aldrin"],
        location_refs: ["location:market"],
        clue_refs: [],
        secret_refs: [],
        completion_conditions: [],
        transitions: []
      }]
    }]
  };
  const adventureBytes = encode(options.adventureRaw ?? adventureValue);
  const adventureDigest = digest(adventureBytes);

  const manifestValue = options.manifestValue ?? {
    protocol: "GM_ADVENTURE_CAMPAIGN_MANIFEST_V1",
    schema_version: 1,
    campaign_id: "test-campaign",
    campaign_version: "1.0.0",
    title: "Test Kampanyası",
    world: {
      package_id: "test-world",
      package_version: "1.0.0",
      content_sha256: worldDigest
    },
    adventure_modules: [{
      package_id: "first-adventure",
      package_version: "1.0.0",
      content_sha256: adventureDigest
    }],
    reference_packs: [],
    start_adventure_id: "first-adventure"
  };

  const blobs = new Map([
    [key("world", "test-world", "1.0.0"), worldBytes],
    [key("adventure", "first-adventure", "1.0.0"), adventureBytes],
    [key("reference", "shared-entities", "1.0.0"), referenceBytes]
  ]);
  return { manifestValue, blobs, worldValue, adventureValue, referenceValue };
}

function loader(fixture, mutateSource) {
  const calls = [];
  return {
    calls,
    run: () => loadAdventureCampaignPackagesV1({
      manifestValue: fixture.manifestValue,
      fetchPackageBytes: async (request) => {
        calls.push(request);
        if (mutateSource) return mutateSource(request, fixture.blobs.get(
          key(request.package_kind, request.package_id, request.package_version)
        ));
        return fixture.blobs.get(key(request.package_kind, request.package_id, request.package_version)) ?? null;
      }
    })
  };
}

test("bütün dünya, macera ve referans paketleri ham bayt digest kontrolüyle yüklenir", async () => {
  const fixture = makeFixture();
  const subject = loader(fixture);
  const result = await subject.run();
  assert.equal(result.ok, true);
  assert.equal(result.loaded_packages.length, 3);
  assert.equal(result.campaign.world.package_id, "test-world");
  assert.equal(result.campaign.adventure_modules[0].package_id, "first-adventure");
  assert.equal(result.campaign.reference_packs[0].package_id, "shared-entities");
  assert.equal(subject.calls.length, 3);
  assert.equal(subject.calls.some((x) => x.package_kind === "world"), true);
});

test("ham bayt değiştirilirse JSON aynı görünse bile digest uyuşmazlığı reddedilir", async () => {
  const fixture = makeFixture();
  const subject = loader(fixture, (request, bytes) => {
    if (request.package_kind !== "adventure") return bytes;
    const changed = new Uint8Array(bytes.length + 1);
    changed.set(bytes);
    changed[changed.length - 1] = 0x20;
    return changed;
  });
  const result = await subject.run();
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "package_digest_mismatch"));
});

test("digest eşleşen fakat geçersiz JSON olan paket reddedilir", async () => {
  const fixture = makeFixture({ adventureRaw: "{ invalid json" });
  const result = await loader(fixture).run();
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "package_json_invalid"));
});

test("digest eşleşse bile paket şeması geçersizse reddedilir", async () => {
  const adventureValue = makeFixture().adventureValue;
  adventureValue.unrecognized_field = true;
  const fixture = makeFixture({ adventureValue });
  const result = await loader(fixture).run();
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "unknown_key"));
});

test("paket gövdesindeki kimlik veya sürüm manifestodaki pin ile eşleşmelidir", async () => {
  const adventureValue = makeFixture().adventureValue;
  adventureValue.package_id = "different-adventure";
  const fixture = makeFixture({ adventureValue });
  const result = await loader(fixture).run();
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "package_identity_mismatch"));
});

test("macera düğümündeki çözülemeyen bir referans kampanyayı reddeder", async () => {
  const adventureValue = makeFixture().adventureValue;
  adventureValue.chapters[0].nodes[0].npc_refs = ["npc:not-loaded"];
  const fixture = makeFixture({ adventureValue });
  const result = await loader(fixture).run();
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "unresolved_adventure_reference"));
});

test("dünya ve kampanya aynı referans paketini farklı sürümle pinlerse reddedilir", async () => {
  const fixture = makeFixture();
  fixture.manifestValue.reference_packs = [{
    package_id: "shared-entities",
    package_version: "2.0.0",
    content_sha256: "f".repeat(64)
  }];
  const result = await loader(fixture).run();
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "conflicting_reference_pin"));
});

test("güvenilir depoda bulunmayan paket reddedilir", async () => {
  const fixture = makeFixture();
  const subject = loader(fixture, (request, bytes) =>
    request.package_kind === "reference" ? null : bytes
  );
  const result = await subject.run();
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "package_not_found"));
});

test("depo erişim hatası güvenli hata koduna çevrilir", async () => {
  const fixture = makeFixture();
  const result = await loadAdventureCampaignPackagesV1({
    manifestValue: fixture.manifestValue,
    fetchPackageBytes: async (request) => {
      if (request.package_kind === "world") throw new Error("private storage details");
      return fixture.blobs.get(key(request.package_kind, request.package_id, request.package_version)) ?? null;
    }
  });
  assert.equal(result.ok, false);
  const issue = result.issues.find((x) => x.code === "package_fetch_failed");
  assert.ok(issue);
  assert.equal(issue.message.includes("private storage details"), false);
});

test("256 KB ham paket sınırı uygulanır", async () => {
  const fixture = makeFixture();
  const subject = loader(fixture, (request, bytes) => {
    if (request.package_kind !== "adventure") return bytes;
    return new Uint8Array(256_001);
  });
  const result = await subject.run();
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "package_byte_limit"));
});

test("manifesto geçersizse paket deposuna erişilmez", async () => {
  const fixture = makeFixture();
  fixture.manifestValue.start_adventure_id = "missing";
  let calls = 0;
  const result = await loadAdventureCampaignPackagesV1({
    manifestValue: fixture.manifestValue,
    fetchPackageBytes: async () => {
      calls++;
      return null;
    }
  });
  assert.equal(result.ok, false);
  assert.equal(calls, 0);
});

test("yükleyici ham paket kaynağının güvenli byte tipinde olmasını zorunlu tutar", async () => {
  const fixture = makeFixture();
  const result = await loadAdventureCampaignPackagesV1({
    manifestValue: fixture.manifestValue,
    fetchPackageBytes: async (request) => {
      if (request.package_kind === "world") return "not bytes";
      return fixture.blobs.get(key(request.package_kind, request.package_id, request.package_version)) ?? null;
    }
  });
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "package_bytes_invalid"));
});

test("dünya, macera veya referans paketi ham digest'i bozulursa yükleme durur", async () => {
  for (const kind of ["world", "adventure", "reference"]) {
    const fixture = makeFixture();
    const subject = loader(fixture, (request, bytes) => {
      if (request.package_kind !== kind) return bytes;
      const copy = new Uint8Array(bytes);
      copy[0] = copy[0] ^ 1;
      return copy;
    });
    const result = await subject.run();
    assert.equal(result.ok, false);
    assert.ok(result.issues.some((x) => x.code === "package_digest_mismatch"));
  }
});
