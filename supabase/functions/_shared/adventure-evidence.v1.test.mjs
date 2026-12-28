import test from "node:test";
import assert from "node:assert/strict";
import { validateAdventureWatchProposal } from "./adventure-evidence.v1.ts";

const UUID = "11111111-1111-4111-8111-111111111111";
const RUN = "22222222-2222-4222-8222-222222222222";
const REQUEST = "33333333-3333-4333-8333-333333333333";
const ROLL = "44444444-4444-4444-8444-444444444444";

function packageFixture() {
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
      description: "Başlangıç.",
      nodes: [{
        node_id: "node:kulkapan-hani",
        title: "Külkapanı Hanı",
        description: "Başlangıç düğümü.",
        entry_conditions: [],
        objectives: [],
        npc_refs: ["npc:barnabas"],
        clue_refs: [],
        secret_refs: [],
        completion_conditions: [],
        transitions: [{
          transition_id: "transition:kuzey-kervani",
          target_node_id: "node:kuzey-kervani",
          description: "Kuzeye yola çıkış."
        }]
      }, {
        node_id: "node:kuzey-kervani",
        title: "Kuzey Kervanı",
        description: "Yol.",
        entry_conditions: [],
        objectives: [],
        npc_refs: [],
        clue_refs: [],
        secret_refs: [],
        completion_conditions: [],
        transitions: []
      }]
    }]
  };
}

function validProposal() {
  return {
    protocol: "GM_ADVENTURE_WATCH_PROPOSAL_V1",
    schema_version: 1,
    package_id: "kulkapaninin-kuzey-yolu",
    package_version: "1.0.0",
    observed_events: [{
      operation_id: 1,
      event_type: "clue_discovered",
      subject_ref: "clue:northbound-caravan",
      claim: "Oyuncular kuzey kervanlarının kaybolduğuna dair ipucunu keşfetti.",
      evidence_refs: [
        { source_kind: "memory_shadow_event", run_id: RUN, operation_id: 4 },
        { source_kind: "s02_check_receipt", receipt_id: ROLL }
      ]
    }, {
      operation_id: 2,
      event_type: "action_attempted",
      claim: "Oyuncu hancıyla konuşmaya başladı.",
      evidence_refs: [{ source_kind: "player_message", message_id: "123456" }]
    }, {
      operation_id: 3,
      event_type: "narrative_committed",
      claim: "GM turu kaydedildi.",
      evidence_refs: [{ source_kind: "gm_update_v4_receipt", request_id: REQUEST }]
    }],
    transition_candidates: [{
      transition_id: "transition:kuzey-kervani",
      target_node_id: "node:kuzey-kervani",
      reason: "Kuzeye gitme geçişi değerlendirilebilir.",
      evidence_operation_ids: [1, 2]
    }],
    canon_warnings: [],
    secret_leak_warnings: []
  };
}

test("geçerli gözcü önerisi, aktif düğümde tanımlı geçişle kabul edilir", () => {
  const result = validateAdventureWatchProposal(validProposal(), packageFixture(), "node:kulkapan-hani");
  assert.equal(result.ok, true);
  assert.deepEqual(result.issues, []);
});

test("çalışma odası, tur ve istek kimliklerini modelin seçmesine izin verilmez", () => {
  const proposal = validProposal();
  proposal.room_id = UUID;
  proposal.turn_no = 44;
  proposal.request_id = REQUEST;
  const result = validateAdventureWatchProposal(proposal, packageFixture(), "node:kulkapan-hani");
  assert.equal(result.ok, false);
  assert.ok(result.issues.filter((x) => x.code === "unknown_key").length >= 3);
});

test("model proof_status veya kaynak snapshot'ı uyduramaz", () => {
  const proposal = validProposal();
  proposal.observed_events[0].proof_status = "source_confirmed";
  proposal.observed_events[0].evidence_refs[0].proof_status = "source_confirmed";
  proposal.observed_events[0].evidence_refs[0].evidence_snapshot = { hit: true };
  const result = validateAdventureWatchProposal(proposal, packageFixture(), "node:kulkapan-hani");
  assert.equal(result.ok, false);
  assert.ok(result.issues.filter((x) => x.code === "unknown_key").length >= 3);
});

test("oyuncu mesajı eylemin yapıldığını değil yalnızca denendiğini kanıtlayabilir", () => {
  const proposal = validProposal();
  proposal.observed_events[0].evidence_refs = [{ source_kind: "player_message", message_id: "123456" }];
  const result = validateAdventureWatchProposal(proposal, packageFixture(), "node:kulkapan-hani");
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "required_evidence_source_missing"));
});

test("yetenek kontrolü sonucu yalnızca mevcut S-02 kontrol makbuzuna bağlanır", () => {
  const proposal = validProposal();
  proposal.observed_events[0].event_type = "roll_resolved";
  proposal.observed_events[0].subject_ref = undefined;
  proposal.observed_events[0].evidence_refs = [{ source_kind: "memory_shadow_event", run_id: RUN, operation_id: 8 }];
  const result = validateAdventureWatchProposal(proposal, packageFixture(), "node:kulkapan-hani");
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "required_evidence_source_missing"));

  proposal.observed_events[0].evidence_refs = [{ source_kind: "s02_check_receipt", receipt_id: ROLL }];
  assert.equal(validateAdventureWatchProposal(proposal, packageFixture(), "node:kulkapan-hani").ok, true);
});


test("saldırı sonucu, salt-okunur makbuz projeksiyonu gelene kadar desteklenmez", () => {
  const proposal = validProposal();
  proposal.observed_events[0].event_type = "attack_resolved";
  const result = validateAdventureWatchProposal(proposal, packageFixture(), "node:kulkapan-hani");
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "unsupported_event_type"));
});

test("clue, NPC, quest ve düğüm olguları memory shadow kanıtına bağlanır", () => {
  const proposal = validProposal();
  const first = proposal.observed_events[0];
  first.event_type = "npc_fact_learned";
  first.subject_ref = "npc:barnabas";
  first.evidence_refs = [{ source_kind: "gm_update_v4_receipt", request_id: REQUEST }];
  const result = validateAdventureWatchProposal(proposal, packageFixture(), "node:kulkapan-hani");
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "required_evidence_source_missing"));
});

test("memory shadow referansı run_id ve operation_id ikilisiyle kurulur", () => {
  const proposal = validProposal();
  const ref = proposal.observed_events[0].evidence_refs[0];
  delete ref.operation_id;
  ref.event_id = UUID;
  const result = validateAdventureWatchProposal(proposal, packageFixture(), "node:kulkapan-hani");
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "invalid_integer"));
  assert.ok(result.issues.some((x) => x.code === "unknown_key"));
});

test("aynı operation_id tek bir tur önerisinde tekrar kullanılamaz", () => {
  const proposal = validProposal();
  proposal.observed_events[1].operation_id = 1;
  const result = validateAdventureWatchProposal(proposal, packageFixture(), "node:kulkapan-hani");
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "duplicate_operation_id"));
});

test("geçiş pakette tanımlı olmalı ve hedefi değiştiremez", () => {
  const proposal = validProposal();
  proposal.transition_candidates[0].target_node_id = "node:missing";
  const result = validateAdventureWatchProposal(proposal, packageFixture(), "node:kulkapan-hani");
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "transition_target_mismatch"));
});

test("geçiş adayı yalnızca o turdaki önerilmiş olaylara bağlanabilir", () => {
  const proposal = validProposal();
  proposal.transition_candidates[0].evidence_operation_ids = [99];
  const result = validateAdventureWatchProposal(proposal, packageFixture(), "node:kulkapan-hani");
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "unknown_transition_evidence"));
});

test("aktif düğümün dışındaki bir geçiş reddedilir", () => {
  const result = validateAdventureWatchProposal(validProposal(), packageFixture(), "node:kuzey-kervani");
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "transition_not_declared"));
});

test("aynı kanıt referansı bir olay içinde tekrarlanamaz", () => {
  const proposal = validProposal();
  proposal.observed_events[0].evidence_refs.push({ source_kind: "memory_shadow_event", run_id: RUN, operation_id: 4 });
  const result = validateAdventureWatchProposal(proposal, packageFixture(), "node:kulkapan-hani");
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "duplicate_evidence_ref"));
});

test("büyük mesaj kimlikleri hassasiyet kaybı olmadan metin olarak doğrulanır", () => {
  const proposal = validProposal();
  proposal.observed_events[1].evidence_refs[0].message_id = "9223372036854775807";
  assert.equal(validateAdventureWatchProposal(proposal, packageFixture(), "node:kulkapan-hani").ok, true);
  proposal.observed_events[1].evidence_refs[0].message_id = "9223372036854775808";
  const result = validateAdventureWatchProposal(proposal, packageFixture(), "node:kulkapan-hani");
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "invalid_source_id"));
});

test("yanlış paket sürümü reddedilir", () => {
  const proposal = validProposal();
  proposal.package_version = "1.1.0";
  const result = validateAdventureWatchProposal(proposal, packageFixture(), "node:kulkapan-hani");
  assert.equal(result.ok, false);
  assert.ok(result.issues.some((x) => x.code === "package_version_mismatch"));
});

test("boş veya yanlış kök nesne reddedilir", () => {
  assert.equal(validateAdventureWatchProposal(null, packageFixture(), "node:kulkapan-hani").ok, false);
  assert.equal(validateAdventureWatchProposal([], packageFixture(), "node:kulkapan-hani").ok, false);
});


test("item_granted ve item_removed yalnızca aynı V4 envanter makbuz kimliğine bağlanır",()=>{
 const proposal=validProposal();
 proposal.observed_events[0]={
  operation_id:4,event_type:"item_granted",claim:"İksir eklendi.",
  item_id:"phb:healing-potion",quantity:2,
  evidence_refs:[{source_kind:"v4_inventory_op_receipt",request_id:REQUEST,op_id:"inventory-001"}]
 };
 proposal.transition_candidates[0].evidence_operation_ids=[4];
  assert.equal(validateAdventureWatchProposal(proposal,packageFixture(),"node:kulkapan-hani").ok,true);
 proposal.observed_events[0].event_type="item_removed";
 proposal.observed_events[0].evidence_refs=[{source_kind:"v4_inventory_op_receipt",request_id:REQUEST,op_id:"inventory-002"}];
 assert.equal(validateAdventureWatchProposal(proposal,packageFixture(),"node:kulkapan-hani").ok,true);
 proposal.observed_events[0].quantity=0;
 assert.equal(validateAdventureWatchProposal(proposal,packageFixture(),"node:kulkapan-hani").ok,false);
});

test("currency_credited yalnızca pozitif ve sınırlı quest_reward kupürleri kabul eder",()=>{
 const proposal=validProposal();
 proposal.observed_events[0]={
  operation_id:5,event_type:"currency_credited",claim:"Görev ödülü verildi.",
  reason_code:"quest_reward",coins:{cp:0,sp:0,ep:0,gp:100,pp:0},
  evidence_refs:[{source_kind:"v4_currency_ledger",request_id:REQUEST,op_id:"currency-001"}]
 };
 proposal.transition_candidates[0].evidence_operation_ids=[5];
  assert.equal(validateAdventureWatchProposal(proposal,packageFixture(),"node:kulkapan-hani").ok,true);
 proposal.observed_events[0].reason_code="sale";
 assert.equal(validateAdventureWatchProposal(proposal,packageFixture(),"node:kulkapan-hani").ok,false);
 proposal.observed_events[0].reason_code="quest_reward";
 proposal.observed_events[0].coins={gp:-1};
 assert.equal(validateAdventureWatchProposal(proposal,packageFixture(),"node:kulkapan-hani").ok,false);
});
