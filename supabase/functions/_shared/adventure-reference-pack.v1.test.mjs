import test from "node:test";
import assert from "node:assert/strict";
import {
  validateAdventureReferencePackV1,
  projectAdventureReferencePackV1,
} from "./adventure-reference-pack.v1.ts";

function validPack() {
  return {
    protocol: "GM_ADVENTURE_REFERENCE_PACK_V1",
    schema_version: 1,
    package_id: "raziel-world-core",
    package_version: "1.0.0",
    title: "Raziel Dünyası Temel Referansları",
    records: [
      {
        ref_id: "npc:aldrin",
        kind: "npc",
        name: "Aldrin",
        summary: "Külkapanı'nda çalışan bir tüccar.",
        player_visibility: "public",
        tags: ["merchant", "kulkapan"],
        gm_notes: "Asıl sadakati kuzey kervanlarını yöneten kişiyedir.",
        knowledge: [
          {
            knowledge_id: "knowledge:aldrin-knows-the-route",
            content: "Kuzey kervanlarının gerçek güzergâhını biliyor.",
            initial_knowledge: "knows",
            player_visibility: "discoverable"
          },
          {
            knowledge_id: "knowledge:aldrin-does-not-know-the-patron",
            content: "Dahaka'nın kimliğinden haberdar değil.",
            initial_knowledge: "does_not_know",
            player_visibility: "gm_only"
          },
          {
            knowledge_id: "knowledge:public-shop-hours",
            content: "Dükkânını gün doğumunda açıyor.",
            initial_knowledge: "knows",
            player_visibility: "public"
          }
        ]
      },
      {
        ref_id: "location:kulkapan-hani",
        kind: "location",
        name: "Külkapanı Hanı",
        summary: "Kervan yolunun üzerindeki han.",
        player_visibility: "discoverable",
        tags: ["inn"]
      },
      {
        ref_id: "region:north-road",
        kind: "region",
        name: "Kuzey Yolu",
        summary: "Kuzeye uzanan eski ticaret yolu.",
        player_visibility: "public"
      },
      {
        ref_id: "faction:ash-caravan",
        kind: "faction",
        name: "Kül Kervanı",
        summary: "Kuzey ticaretini kontrol etmeye çalışan birlik.",
        player_visibility: "discoverable"
      },
      {
        ref_id: "clue:broken-wheel",
        kind: "clue",
        name: "Kırık Tekerlek",
        summary: "Vagon sabotajına işaret eden bir iz.",
        player_visibility: "discoverable"
      },
      {
        ref_id: "secret:aldrin-identity",
        kind: "secret",
        name: "Aldrin'in Gerçek Kimliği",
        summary: "Aldrin'in geçmişine dair gizli gerçek.",
        player_visibility: "gm_only"
      },
      {
        ref_id: "lore:ancient-pact",
        kind: "lore",
        name: "Kadim Antlaşma",
        summary: "Dünyanın eski düzenini belirleyen antlaşma.",
        player_visibility: "discoverable"
      },
      {
        ref_id: "item:sealed-ledger",
        kind: "item",
        name: "Mühürlü Defter",
        summary: "Kervan kayıtlarını içeren defter.",
        player_visibility: "public"
      }
    ]
  };
}

test("desteklenen bütün referans türlerini içeren paket kabul edilir", () => {
  const result = validateAdventureReferencePackV1(validPack());
  assert.equal(result.ok, true);
  assert.deepEqual(result.issues, []);
  assert.equal(result.pack.records.length, 8);
});

test("protokol, sürüm ve paket kimliği doğrulanır", () => {
  const input = validPack();
  input.protocol = "OTHER_PROTOCOL";
  input.schema_version = 2;
  input.package_id = "Not A Slug";
  input.package_version = "01.0.0";
  const result = validateAdventureReferencePackV1(input);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "unsupported_protocol"));
  assert.ok(result.issues.some((x) => x.code === "unsupported_schema_version"));
  assert.ok(result.issues.some((x) => x.code === "invalid_id"));
  assert.ok(result.issues.some((x) => x.code === "invalid_version"));
});

test("referans kimliği türü kind alanıyla eşleşmelidir", () => {
  const input = validPack();
  input.records[1].kind = "faction";
  const result = validateAdventureReferencePackV1(input);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "reference_kind_mismatch"));
});

test("paket genelinde yinelenen referans kimlikleri reddedilir", () => {
  const input = validPack();
  input.records[1].ref_id = "npc:aldrin";
  input.records[1].kind = "npc";
  const result = validateAdventureReferencePackV1(input);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "duplicate_reference_id"));
});

test("desteklenmeyen alanlar ve görünürlük değerleri reddedilir", () => {
  const input = validPack();
  input.records[0].client_instruction = "gizli alan";
  input.records[1].player_visibility = "everyone";
  const result = validateAdventureReferencePackV1(input);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "unknown_key"));
  assert.ok(result.issues.some((x) => x.code === "invalid_visibility"));
});

test("NPC bilgi kayıtları türlenmiş ve paket genelinde benzersiz olmalıdır", () => {
  const input = validPack();
  input.records[1].knowledge = [{
    knowledge_id: "knowledge:aldrin-knows-the-route",
    content: "Bu alan NPC olmayan kayda eklenemez.",
    initial_knowledge: "knows",
    player_visibility: "public"
  }];
  const result = validateAdventureReferencePackV1(input);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "knowledge_not_supported_for_kind"));
  assert.ok(result.issues.some((x) => x.code === "duplicate_knowledge_id"));
});

test("bozuk NPC bilgi içeriği ve başlangıç bilgisi reddedilir", () => {
  const input = validPack();
  input.records[0].knowledge[0].initial_knowledge = "maybe";
  input.records[0].knowledge[1].content = "bad\u0001content";
  input.records[0].knowledge[2].unexpected = true;
  const result = validateAdventureReferencePackV1(input);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "invalid_initial_knowledge"));
  assert.ok(result.issues.some((x) => x.code === "control_character"));
  assert.ok(result.issues.some((x) => x.code === "unknown_key"));
});

test("oyuncu projeksiyonu gizli kayıtları, GM notlarını ve açılmamış NPC bilgilerini sızdırmaz", () => {
  const result = projectAdventureReferencePackV1(validPack(), { audience: "player" });
  assert.equal(result.ok, true);
  const projected = result.projection;
  const serialized = JSON.stringify(projected);
  assert.equal(serialized.includes("Asıl sadakati"), false);
  assert.equal(serialized.includes("Aldrin'in Gerçek Kimliği"), false);
  assert.equal(serialized.includes("gerçek güzergâhını"), false);
  assert.equal(serialized.includes("Dahaka'nın kimliğinden"), false);
  assert.ok(serialized.includes("Dükkânını gün doğumunda"));
  assert.ok(serialized.includes("Aldrin"));
});

test("oyuncu projeksiyonu yalnızca açıkça keşfedilmiş kayıtları ve bilgileri ekler", () => {
  const result = projectAdventureReferencePackV1(validPack(), {
    audience: "player",
    discovered_ref_ids: ["location:kulkapan-hani"],
    discovered_knowledge_ids: ["knowledge:aldrin-knows-the-route"]
  });
  assert.equal(result.ok, true);
  const records = result.projection.records;
  assert.ok(records.some((x) => x.ref_id === "location:kulkapan-hani"));
  assert.ok(!records.some((x) => x.ref_id === "faction:ash-caravan"));
  const aldrin = records.find((x) => x.ref_id === "npc:aldrin");
  assert.equal(aldrin.knowledge.length, 2);
  assert.ok(aldrin.knowledge.some((x) => x.knowledge_id === "knowledge:aldrin-knows-the-route"));
  assert.ok(aldrin.knowledge.some((x) => x.knowledge_id === "knowledge:public-shop-hours"));
  assert.ok(!aldrin.knowledge.some((x) => x.knowledge_id === "knowledge:aldrin-does-not-know-the-patron"));
  assert.equal(JSON.stringify(result.projection).includes("initial_knowledge"), false);
  assert.equal(JSON.stringify(result.projection).includes("gm_notes"), false);
});

test("GM projeksiyonu gizli verilerin tamamını korur", () => {
  const result = projectAdventureReferencePackV1(validPack(), { audience: "gm" });
  assert.equal(result.ok, true);
  const serialized = JSON.stringify(result.projection);
  assert.ok(serialized.includes("Asıl sadakati"));
  assert.ok(serialized.includes("Aldrin'in Gerçek Kimliği"));
  assert.ok(serialized.includes("initial_knowledge"));
});

test("keşif listeleri bozuksa projeksiyon reddedilir", () => {
  const result = projectAdventureReferencePackV1(validPack(), {
    audience: "player",
    discovered_ref_ids: "location:kulkapan-hani"
  });
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "invalid_type"));
});

test("paket boyutu sınırı uygulanır", () => {
  const input = validPack();
  input.records[0].gm_notes = "x".repeat(260_000);
  const result = validateAdventureReferencePackV1(input);
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "package_too_large"));
});

test("geçersiz kök, kayıt listesi ve boş paket reddedilir", () => {
  assert.equal(validateAdventureReferencePackV1(null).ok, false);
  const wrongRecords = validPack();
  wrongRecords.records = {};
  assert.equal(validateAdventureReferencePackV1(wrongRecords).ok, false);
  const emptyRecords = validPack();
  emptyRecords.records = [];
  assert.ok(validateAdventureReferencePackV1(emptyRecords).issues.some((x) => x.code === "limit_exceeded"));
});
