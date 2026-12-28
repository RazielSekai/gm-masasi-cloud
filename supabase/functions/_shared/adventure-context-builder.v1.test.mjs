import test from "node:test";
import assert from "node:assert/strict";
import { buildAdventureGmContextV1 } from "./adventure-context-builder.v1.ts";

function adventurePackage() {
  return {
    protocol: "GM_ADVENTURE_PACKAGE_V1",
    schema_version: 1,
    package_id: "test-adventure",
    package_version: "1.0.0",
    title: "Test Macerası",
    start_node_id: "node:market",
    chapters: [{
      chapter_id: "chapter:opening",
      title: "Açılış",
      description: "Bölüm açıklaması.",
      nodes: [
        {
          node_id: "node:market",
          title: "Pazar Yeri",
          description: "Oyuncuların geldiği pazar.",
          entry_conditions: [],
          objectives: ["Tüccarla konuş"],
          npc_refs: ["npc:aldrin"],
          location_refs: ["location:market"],
          clue_refs: [],
          secret_refs: [],
          completion_conditions: ["Tüccarın bilgisi öğrenildi."],
          transitions: [{
            transition_id: "transition:leave-market",
            target_node_id: "node:forest",
            description: "Ormana doğru yola çık.",
            completion_policy: {
              policy_version: 1,
              requirements: [{
                requirement_id: "requirement:talked-to-merchant",
                event_type: "npc_fact_learned",
                source_kind: "memory_shadow_event",
                subject_ref: "npc:aldrin",
                memory_change_type: "added"
              }]
            }
          }]
        },
        {
          node_id: "node:forest",
          title: "Orman",
          description: "Bu sahne henüz aktif değil.",
          entry_conditions: [],
          objectives: [],
          npc_refs: ["npc:future-guide"],
          clue_refs: [],
          secret_refs: [],
          completion_conditions: [],
          transitions: []
        }
      ]
    }]
  };
}

function referencePack() {
  return {
    protocol: "GM_ADVENTURE_REFERENCE_PACK_V1",
    schema_version: 1,
    package_id: "test-reference",
    package_version: "1.0.0",
    title: "Test Referansları",
    records: [
      {
        ref_id: "npc:aldrin",
        kind: "npc",
        name: "Aldrin",
        summary: "Pazar tüccarı.",
        player_visibility: "public",
        gm_notes: "Aslında kaçakçı.",
        knowledge: [{
          knowledge_id: "knowledge:aldrin-secret",
          content: "Kaçakçıların liderini tanıyor.",
          initial_knowledge: "knows",
          player_visibility: "gm_only"
        }]
      },
      {
        ref_id: "location:market",
        kind: "location",
        name: "Pazar",
        summary: "Şehrin ticaret merkezi.",
        player_visibility: "public"
      },
      {
        ref_id: "npc:future-guide",
        kind: "npc",
        name: "Orman Rehberi",
        summary: "İleride karşılaşılacak rehber.",
        player_visibility: "discoverable"
      },
      {
        ref_id: "secret:unrelated",
        kind: "secret",
        name: "İlgisiz Sır",
        summary: "Aktif sahneyle ilgili olmayan gizli bilgi.",
        player_visibility: "gm_only"
      }
    ]
  };
}

function worldPackage() {
  return {
    protocol: "GM_ADVENTURE_WORLD_PACKAGE_V1",
    schema_version: 1,
    package_id: "test-world",
    package_version: "1.0.0",
    title: "Test Dünyası",
    summary: "Kampanyanın geçtiği test dünyası.",
    reference_packs: []
  };
}

function manifest() {
  return {
    protocol: "GM_ADVENTURE_CAMPAIGN_MANIFEST_V1",
    schema_version: 1,
    campaign_id: "test-campaign",
    campaign_version: "1.0.0",
    title: "Test Kampanyası",
    world: {
      package_id: "test-world",
      package_version: "1.0.0",
      content_sha256: "a".repeat(64)
    },
    adventure_modules: [{
      package_id: "test-adventure",
      package_version: "1.0.0",
      content_sha256: "b".repeat(64)
    }],
    reference_packs: [{
      package_id: "test-reference",
      package_version: "1.0.0",
      content_sha256: "c".repeat(64)
    }],
    start_adventure_id: "test-adventure"
  };
}

function input() {
  return {
    manifestValue: manifest(),
    worldPackageValue: worldPackage(),
    worldContentSha256: "a".repeat(64),
    adventurePackageValue: adventurePackage(),
    adventureContentSha256: "b".repeat(64),
    referencePackages: [{
      package_id: "test-reference",
      package_version: "1.0.0",
      content_sha256: "c".repeat(64),
      package_value: referencePack()
    }],
    activeNodeId: "node:market"
  };
}

test("aktif sahne bağlamı yalnızca aktif düğümün referanslarını çözer", () => {
  const result = buildAdventureGmContextV1(input());
  assert.equal(result.ok, true);
  assert.deepEqual(result.issues, []);
  assert.equal(result.context.active_scene.node_id, "node:market");
  assert.equal(result.context.references.length, 2);
  assert.ok(result.context.references.some((x) => x.ref_id === "npc:aldrin"));
  assert.ok(result.context.references.some((x) => x.ref_id === "location:market"));
});

test("bağlam oluşturucu ileri sahne içeriğini ve aktif düğümle ilgisiz referansları eklemez", () => {
  const result = buildAdventureGmContextV1(input());
  assert.equal(result.ok, true);
  const serialized = JSON.stringify(result.context);
  assert.equal(serialized.includes("Bu sahne henüz aktif değil"), false);
  assert.equal(serialized.includes("Orman Rehberi"), false);
  assert.equal(serialized.includes("İlgisiz Sır"), false);
  assert.ok(serialized.includes("Aslında kaçakçı"));
  assert.ok(serialized.includes("Kaçakçıların liderini tanıyor"));
});

test("manifestoda pinlenmemiş macera paketi reddedilir", () => {
  const value = input();
  value.manifestValue.adventure_modules = [];
  value.manifestValue.start_adventure_id = "test-adventure";
  const result = buildAdventureGmContextV1(value);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "start_adventure_not_in_manifest" || x.code === "adventure_not_pinned"));
});

test("macera digest uyuşmazlığı reddedilir", () => {
  const value = input();
  value.adventureContentSha256 = "f".repeat(64);
  const result = buildAdventureGmContextV1(value);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "adventure_digest_mismatch"));
});

test("aktif düğüm bulunamazsa bağlam oluşturulmaz", () => {
  const value = input();
  value.activeNodeId = "node:missing";
  const result = buildAdventureGmContextV1(value);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "active_node_missing"));
});

test("aktif düğümün referansı yüklenmiş ve pinlenmiş pakette yoksa reddedilir", () => {
  const value = input();
  value.referencePackages = [];
  const result = buildAdventureGmContextV1(value);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "active_reference_unavailable"));
});

test("referans paketi digest uyuşmazlığı reddedilir", () => {
  const value = input();
  value.referencePackages[0].content_sha256 = "f".repeat(64);
  const result = buildAdventureGmContextV1(value);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "reference_digest_mismatch"));
});

test("manifestoda pinlenmemiş ek referans paketi reddedilir", () => {
  const value = input();
  value.referencePackages.push({
    package_id: "other-reference",
    package_version: "1.0.0",
    content_sha256: "d".repeat(64),
    package_value: {
      ...referencePack(),
      package_id: "other-reference"
    }
  });
  const result = buildAdventureGmContextV1(value);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "reference_package_not_pinned"));
});

test("yükleme zarfı ve referans paketi iç kimliği eşleşmelidir", () => {
  const value = input();
  value.referencePackages[0].package_value.package_version = "2.0.0";
  const result = buildAdventureGmContextV1(value);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "loaded_reference_identity_mismatch"));
});

test("yinelenen referans paketi yükleri reddedilir", () => {
  const value = input();
  value.referencePackages.push({ ...value.referencePackages[0] });
  const result = buildAdventureGmContextV1(value);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "duplicate_loaded_reference_package"));
});

test("geçersiz referans paketinin içeriği bağlama alınmaz", () => {
  const value = input();
  value.referencePackages[0].package_value.records[0].gm_notes = "";
  const result = buildAdventureGmContextV1(value);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "required"));
});


test("manifesto tarafından pinlenen dünya paketi bağlama eklenir", () => {
  const result = buildAdventureGmContextV1(input());
  assert.equal(result.ok, true);
  assert.equal(result.context.world.package_id, "test-world");
  assert.equal(result.context.world.title, "Test Dünyası");
  assert.ok(JSON.stringify(result.context).includes("Kampanyanın geçtiği test dünyası"));
});

test("dünya paketinin kimlik ve sürüm uyuşmazlığı reddedilir", () => {
  const value = input();
  value.worldPackageValue.package_version = "2.0.0";
  const result = buildAdventureGmContextV1(value);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "world_identity_mismatch"));
});

test("dünya paketinin digest uyuşmazlığı reddedilir", () => {
  const value = input();
  value.worldContentSha256 = "f".repeat(64);
  const result = buildAdventureGmContextV1(value);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "world_digest_mismatch"));
});

test("dünya paketi kendi dünya referans paketlerini de yetkilendirebilir", () => {
  const value = input();
  value.manifestValue.reference_packs = [];
  value.worldPackageValue.reference_packs = [{
    package_id: "test-reference",
    package_version: "1.0.0",
    content_sha256: "c".repeat(64)
  }];
  const result = buildAdventureGmContextV1(value);
  assert.equal(result.ok, true);
  assert.equal(result.context.references.length, 2);
});

test("dünya ve kampanya aynı referans paketini farklı sürümlerle pinleyemez", () => {
  const value = input();
  value.worldPackageValue.reference_packs = [{
    package_id: "test-reference",
    package_version: "2.0.0",
    content_sha256: "c".repeat(64)
  }];
  const result = buildAdventureGmContextV1(value);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "conflicting_reference_pin"));
});

test("geçersiz dünya paketi bağlam oluşturulmadan reddedilir", () => {
  const value = input();
  value.worldPackageValue.summary = "";
  const result = buildAdventureGmContextV1(value);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "required"));
});
