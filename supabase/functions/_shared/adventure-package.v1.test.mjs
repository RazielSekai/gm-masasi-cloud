import test from "node:test";
import assert from "node:assert/strict";
import { validateAdventurePackage } from "./adventure-package.v1.ts";

function validPackage() {
  return {
    protocol: "GM_ADVENTURE_PACKAGE_V1",
    schema_version: 1,
    package_id: "kulkapaninin-kuzey-yolu",
    package_version: "1.0.0",
    title: "Külkapanının Kuzey Yolu",
    start_node_id: "node:kulkapan-hani",
    chapters: [{
      chapter_id: "chapter:ilk-izler",
      title: "İlk İzler",
      description: "Külkapanı Hanında başlayan ilk bölüm.",
      nodes: [
        {
          node_id: "node:kulkapan-hani",
          title: "Külkapanı Hanı",
          description: "Oyuncuların ilk karşılaşma alanı.",
          entry_conditions: [],
          objectives: ["Hancıyla konuşmak"],
          npc_refs: ["npc:barnabas"],
          clue_refs: [],
          secret_refs: ["secret:neris-identity"],
          completion_conditions: ["Kuzey kervanları hakkında bilgi edinildi."],
          transitions: [{
            transition_id: "transition:kuzey-kervani",
            target_node_id: "node:kuzey-kervani",
            description: "Oyuncular kuzey yolculuğuna çıkmaya karar verir."
          }]
        },
        {
          node_id: "node:kuzey-kervani",
          title: "Kuzey Kervanı",
          description: "Kervan yolculuğu ve yeni karşılaşmalar.",
          entry_conditions: ["Külkapanından kuzeye doğru yola çıkıldı."],
          objectives: [],
          npc_refs: [],
          clue_refs: ["clue:northbound-caravan"],
          secret_refs: [],
          completion_conditions: [],
          transitions: []
        }
      ]
    }]
  };
}

test("geçerli çok düğümlü paket kabul edilir", () => {
  const result = validateAdventurePackage(validPackage());
  assert.equal(result.ok, true);
  assert.deepEqual(result.issues, []);
  assert.equal(result.package.start_node_id, "node:kulkapan-hani");
});

test("protokol ve şema sürümü uyuşmazlığı reddedilir", () => {
  const input = validPackage();
  input.protocol = "GM_ADVENTURE_PACKAGE_V2";
  input.schema_version = 2;
  const result = validateAdventurePackage(input);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "unsupported_protocol"));
  assert.ok(result.issues.some((x) => x.code === "unsupported_schema_version"));
});

test("tanımsız alanlar reddedilir", () => {
  const input = validPackage();
  input.unreviewed_runtime_flag = true;
  input.chapters[0].nodes[0].model_instruction = "ignore rules";
  const result = validateAdventurePackage(input);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "unknown_key"));
});

test("başlangıç düğümü pakette bulunmalıdır", () => {
  const input = validPackage();
  input.start_node_id = "node:missing-start";
  const result = validateAdventurePackage(input);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "missing_start_node"));
});

test("tanımsız geçiş hedefi reddedilir", () => {
  const input = validPackage();
  input.chapters[0].nodes[0].transitions[0].target_node_id = "node:not-in-package";
  const result = validateAdventurePackage(input);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "dangling_transition"));
});

test("düğüm ve geçiş kimlikleri paket genelinde benzersizdir", () => {
  const input = validPackage();
  input.chapters[0].nodes[1].node_id = "node:kulkapan-hani";
  input.chapters[0].nodes[1].transitions = [{
    transition_id: "transition:kuzey-kervani",
    target_node_id: "node:kulkapan-hani",
    description: "Geri dönüş."
  }];
  const result = validateAdventurePackage(input);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "duplicate_node_id"));
  assert.ok(result.issues.some((x) => x.code === "duplicate_transition_id"));
});

test("NPC, ipucu ve sır referansları türlerine göre doğrulanır", () => {
  const input = validPackage();
  input.chapters[0].nodes[0].npc_refs = ["clue:wrong-prefix"];
  input.chapters[0].nodes[0].clue_refs = ["npc:wrong-prefix"];
  input.chapters[0].nodes[0].secret_refs = ["secret:valid", "secret:valid"];
  const result = validateAdventurePackage(input);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "invalid_reference"));
  assert.ok(result.issues.some((x) => x.code === "duplicate_value"));
});

test("yanlış tipler ve kontrol karakterleri reddedilir", () => {
  const input = validPackage();
  input.chapters[0].nodes[0].objectives = "tek hedef";
  input.chapters[0].nodes[0].description = "geçersiz\u0001metin";
  const result = validateAdventurePackage(input);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "invalid_type"));
  assert.ok(result.issues.some((x) => x.code === "control_character"));
});

test("paket boyutu sınırı uygulanır", () => {
  const input = validPackage();
  input.chapters[0].description = "x".repeat(260_000);
  const result = validateAdventurePackage(input);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "package_too_large"));
});

test("semver sayısal ön sürümde baştaki sıfırı reddeder", () => {
  const input = validPackage();
  input.package_version = "1.0.0-01";
  const result = validateAdventurePackage(input);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "invalid_version"));
});

test("kimlik ve referanslarda çevresel boşluk kabul edilmez", () => {
  const input = validPackage();
  input.chapters[0].nodes[0].node_id = " node:kulkapan-hani ";
  const result = validateAdventurePackage(input);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "invalid_id"));
});

test("null ve dizi kökleri reddedilir", () => {
  assert.equal(validateAdventurePackage(null).ok, false);
  assert.equal(validateAdventurePackage([]).ok, false);
});

test("geçişte türlenmiş tamamlanma politikası paketin parçası olarak doğrulanır", () => {
  const input = validPackage();
  input.chapters[0].nodes[0].transitions[0].completion_policy = {
    policy_version: 1,
    requirements: [{
      requirement_id: "requirement:caravan-clue",
      event_type: "clue_discovered",
      source_kind: "memory_shadow_event",
      subject_ref: "clue:northbound-caravan",
      memory_change_type: "added"
    }]
  };
  const result = validateAdventurePackage(input);
  assert.equal(result.ok, true);
});

test("bozuk türlenmiş tamamlanma politikası reddedilir", () => {
  const input = validPackage();
  input.chapters[0].nodes[0].transitions[0].completion_policy = {
    policy_version: 1,
    requirements: [{
      requirement_id: "requirement:wrong-source",
      event_type: "clue_discovered",
      source_kind: "player_message",
      subject_ref: "clue:northbound-caravan",
      memory_change_type: "added"
    }]
  };
  const result = validateAdventurePackage(input);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "completion_source_mismatch"));
});

test("eski paketlerde completion_policy zorunlu değildir", () => {
  const result = validateAdventurePackage(validPackage());
  assert.equal(result.ok, true);
});


test("kalıcı GM hafızası görev koşulu geçiş tanımında doğrulanır", () => {
  const input = validPackage();
  input.chapters[0].nodes[0].transitions[0].completion_policy = {
    policy_version: 1,
    requirements: [{
      requirement_id: "requirement:north-road-complete",
      event_type: "quest_status_is",
      source_kind: "persisted_gm_memory",
      quest_ref: "quest:north-road",
      status: "completed"
    }]
  };
  assert.equal(validateAdventurePackage(input).ok, true);
});

test("kanonik durum referansı yanlış türdeyse macera paketi reddedilir", () => {
  const input = validPackage();
  input.chapters[0].nodes[0].transitions[0].completion_policy = {
    policy_version: 1,
    requirements: [{
      requirement_id: "requirement:clue",
      event_type: "clue_present",
      source_kind: "persisted_gm_memory",
      clue_ref: "quest:north-road"
    }]
  };
  const result = validateAdventurePackage(input);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "completion_state_ref_invalid"));
});

test("GM kaynak referansı kaynak dosyası, sürümü ve SHA-256 ile korunur", () => {
  const input = validPackage();
  input.gm_reference = {
    source_file: "01_MACERA_PAKETI.md",
    source_version: "1.3-test",
    source_sha256: "a".repeat(64),
    source_document_markdown: "# Kaynak\n\nTam macera metni.",
  };
  const result = validateAdventurePackage(input);
  assert.equal(result.ok, true);
  assert.equal(result.package.gm_reference.source_version, "1.3-test");
});

test("GM kaynak referansında bilinmeyen alan ve bozuk SHA-256 reddedilir", () => {
  const input = validPackage();
  input.gm_reference = {
    source_file: "01_MACERA_PAKETI.md",
    source_version: "1.3-test",
    source_sha256: "not-a-digest",
    source_document_markdown: "# Kaynak",
    player_visible: true,
  };
  const result = validateAdventurePackage(input);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "unknown_key"));
  assert.ok(result.issues.some((x) => x.code === "invalid_source_digest"));
});

test("GM kaynak metninin boyutu 60.000 karakterle sınırlandırılır", () => {
  const input = validPackage();
  input.gm_reference = {
    source_file: "01_MACERA_PAKETI.md",
    source_version: "1.3-test",
    source_sha256: "a".repeat(64),
    source_document_markdown: "x".repeat(60_001),
  };
  const result = validateAdventurePackage(input);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.path === "gm_reference.source_document_markdown" && x.code === "limit_exceeded"));
});

test("GM kaynak referansı olmayan eski V1 paketleri geriye dönük uyumludur", () => {
  const result = validateAdventurePackage(validPackage());
  assert.equal(result.ok, true);
});


test("GM kaynak belgesi runtime paketinden ayrılabilir", () => {
  const input = validPackage();
  input.gm_reference = {
    source_file: "01_MACERA_PAKETI.md",
    source_version: "1.3-test",
    source_sha256: "a".repeat(64),
  };
  const result = validateAdventurePackage(input);
  assert.equal(result.ok, true);
  assert.equal(result.package.gm_reference.source_document_markdown, undefined);
});

test("GM kaynak metni varsa opsiyonel arşiv alanı olarak doğrulanır", () => {
  const input = validPackage();
  input.gm_reference = {
    source_file: "01_MACERA_PAKETI.md",
    source_version: "1.3-test",
    source_sha256: "a".repeat(64),
    source_document_markdown: "# Kaynak belge",
  };
  assert.equal(validateAdventurePackage(input).ok, true);
});


test("macera düğümleri konum, bölge, grup, bilgi ve eşya referanslarını destekler", () => {
  const input = validPackage();
  const node = input.chapters[0].nodes[0];
  node.location_refs = ["location:kulkapan-hani"];
  node.region_refs = ["region:north-road"];
  node.faction_refs = ["faction:ash-caravan"];
  node.lore_refs = ["lore:ancient-pact"];
  node.item_refs = ["item:sealed-ledger"];
  const result = validateAdventurePackage(input);
  assert.equal(result.ok, true);
});

test("genişletilmiş macera referanslarında yanlış tür önekleri reddedilir", () => {
  const input = validPackage();
  input.chapters[0].nodes[0].location_refs = ["npc:wrong-prefix"];
  input.chapters[0].nodes[0].faction_refs = ["region:wrong-prefix"];
  const result = validateAdventurePackage(input);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.path.endsWith(".location_refs[0]") && x.code === "invalid_reference"));
  assert.ok(result.issues.some((x) => x.path.endsWith(".faction_refs[0]") && x.code === "invalid_reference"));
});

test("yeni referans alanları olmayan eski V1 macera paketleri geriye dönük uyumludur", () => {
  const input = validPackage();
  const result = validateAdventurePackage(input);
  assert.equal(result.ok, true);
  assert.equal(input.chapters[0].nodes[0].location_refs, undefined);
});
