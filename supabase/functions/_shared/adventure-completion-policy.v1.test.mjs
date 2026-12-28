import test from "node:test";
import assert from "node:assert/strict";
import {
  validateAdventureCompletionPolicy,
  evaluateAdventureCompletionPolicy
} from "./adventure-completion-policy.v1.ts";

function cluePolicy(){
  return {policy_version:1,requirements:[{
    requirement_id:"requirement:caravan-clue",
    event_type:"clue_discovered",
    source_kind:"memory_shadow_event",
    subject_ref:"clue:northbound-caravan",
    memory_change_type:"added"
  }]};
}
function clueEvent(overrides={}){
  return {operation_id:1,event_type:"clue_discovered",subject_ref:"clue:northbound-caravan",sources:[{
    source_kind:"memory_shadow_event",proof_level:"source_confirmed_provenance",
    details:{change_type:"added"}
  }],...overrides};
}

test("geçerli, türlenmiş ipucu koşulu kabul edilir",()=>{
  const r=validateAdventureCompletionPolicy(cluePolicy());
  assert.equal(r.ok,true);
  assert.equal(r.policy.requirements[0].subject_ref,"clue:northbound-caravan");
});
test("politika sürümü ve boş/çok büyük koşul listesi reddedilir",()=>{
  const a=cluePolicy();a.policy_version=2;
  assert.equal(validateAdventureCompletionPolicy(a).ok,false);
  const b={policy_version:1,requirements:[]};
  assert.ok(validateAdventureCompletionPolicy(b).issues.some(x=>x.code==="requirement_count_invalid"));
});
test("bilinmeyen alanlar, yinelenen kimlik ve aynı koşul reddedilir",()=>{
  const a=cluePolicy();a.requirements[0].model_instruction="advance";
  assert.ok(validateAdventureCompletionPolicy(a).issues.some(x=>x.code==="unknown_key"));
  const b=cluePolicy();b.requirements.push({...b.requirements[0]});
  const r=validateAdventureCompletionPolicy(b);
  assert.ok(r.issues.some(x=>x.code==="duplicate_requirement_id"));
  assert.ok(r.issues.some(x=>x.code==="duplicate_completion_requirement"));
});
test("oyuncu eylemi veya anlatı makbuzu tamamlanma koşulu olamaz",()=>{
  const p=cluePolicy();p.requirements[0].event_type="action_attempted";
  assert.ok(validateAdventureCompletionPolicy(p).issues.some(x=>x.code==="unsupported_completion_event"));
  const q=cluePolicy();q.requirements[0].source_kind="gm_update_v4_receipt";
  assert.ok(validateAdventureCompletionPolicy(q).issues.some(x=>x.code==="completion_source_mismatch"));
});
test("Memory Shadow koşulu doğru özne öneki ve olay değişimini ister",()=>{
  const a=cluePolicy();a.requirements[0].subject_ref="npc:wrong";
  assert.ok(validateAdventureCompletionPolicy(a).issues.some(x=>x.code==="completion_subject_invalid"));
  const b=cluePolicy();b.requirements[0].memory_change_type="resolved";
  assert.ok(validateAdventureCompletionPolicy(b).issues.some(x=>x.code==="completion_change_type_invalid"));
});
test("roll koşulu S-02 yeteneği ve sonucu ile tanımlanır",()=>{
  const p={policy_version:1,requirements:[{
    requirement_id:"requirement:successful-stealth",
    event_type:"roll_resolved",source_kind:"s02_check_receipt",
    ability:"dex",check_outcome:"success"
  }]};
  assert.equal(validateAdventureCompletionPolicy(p).ok,true);
  p.requirements[0].ability="luck";
  assert.ok(validateAdventureCompletionPolicy(p).issues.some(x=>x.code==="completion_ability_invalid"));
});
test("eşleşen kanıt politikayı yalnızca incelemeye hazır kılar",()=>{
  const r=evaluateAdventureCompletionPolicy(cluePolicy(),[clueEvent()]);
  assert.equal(r.satisfied,true);
  assert.deepEqual(r.satisfied_requirement_ids,["requirement:caravan-clue"]);
  assert.deepEqual(r.matched_operation_ids,[1]);
});
test("yanlış özne veya olay türü koşulu karşılamaz",()=>{
  const a=clueEvent({subject_ref:"clue:other"});
  const r=evaluateAdventureCompletionPolicy(cluePolicy(),[a]);
  assert.equal(r.satisfied,false);
  assert.equal(r.missing_requirements[0].reason,"matching_event_missing");
});
test("GM-authored veya yalnızca girişim düzeyindeki kaynaklar yeterli değildir",()=>{
  const a=clueEvent({sources:[{source_kind:"memory_shadow_event",proof_level:"attempt_only",details:{change_type:"added"}}]});
  const b=clueEvent({sources:[{source_kind:"memory_shadow_event",proof_level:"source_confirmed_provenance",details:{change_type:"added"}}]});
  b.sources[0].proof_level="source_confirmed_provenance";
  const r=evaluateAdventureCompletionPolicy(cluePolicy(),[a]);
  assert.equal(r.satisfied,false);
  assert.equal(r.missing_requirements[0].reason,"matching_source_missing");
});
test("farklı Memory Shadow change_type koşulu karşılamaz",()=>{
  const e=clueEvent({sources:[{source_kind:"memory_shadow_event",proof_level:"source_confirmed_provenance",details:{change_type:"updated"}}]});
  assert.equal(evaluateAdventureCompletionPolicy(cluePolicy(),[e]).satisfied,false);
});
test("S-02 sonucu yetenek ve başarı durumu ile eşleşir",()=>{
  const p={policy_version:1,requirements:[{requirement_id:"requirement:stealth",event_type:"roll_resolved",source_kind:"s02_check_receipt",ability:"dex",check_outcome:"success"}]};
  const e={operation_id:2,event_type:"roll_resolved",sources:[{source_kind:"s02_check_receipt",proof_level:"mechanical_result",details:{ability:"dex",success:true}}]};
  assert.equal(evaluateAdventureCompletionPolicy(p,[e]).satisfied,true);
  e.sources[0].details.success=false;
  assert.equal(evaluateAdventureCompletionPolicy(p,[e]).satisfied,false);
});
test("tek bir olay birden fazla zorunlu koşulu karşılamak için tekrar kullanılamaz",()=>{
  const p=cluePolicy();p.requirements.push({...p.requirements[0],requirement_id:"requirement:second-clue"});
  const r=evaluateAdventureCompletionPolicy(p,[clueEvent()]);
  assert.equal(r.satisfied,false);
  assert.equal(r.satisfied_requirement_ids.length,1);
  assert.equal(r.missing_requirements.length,1);
});
test("geçersiz politika fail-closed sonuç verir",()=>{
  const r=evaluateAdventureCompletionPolicy({policy_version:1,requirements:[]},[clueEvent()]);
  assert.equal(r.satisfied,false);
  assert.deepEqual(r.matched_operation_ids,[]);
});

test("kalıcı görev durumu politikası GM hafızasındaki tamamlanmış statüsünü ister",()=>{
 const p={policy_version:1,requirements:[{
  requirement_id:"requirement:north-road-done",event_type:"quest_status_is",
  source_kind:"persisted_gm_memory",quest_ref:"quest:north-road",status:"completed"
 }]};
 assert.equal(validateAdventureCompletionPolicy(p).ok,true);
});
test("kalıcı durum koşulları sadece desteklenen koleksiyon ve referans türlerini kabul eder",()=>{
 const a={policy_version:1,requirements:[{requirement_id:"requirement:bad-clue",event_type:"clue_present",source_kind:"persisted_gm_memory",clue_ref:"quest:wrong"}]};
 assert.ok(validateAdventureCompletionPolicy(a).issues.some(x=>x.code==="completion_state_ref_invalid"));
 const b={policy_version:1,requirements:[{requirement_id:"requirement:bad-status",event_type:"quest_status_is",source_kind:"persisted_gm_memory",quest_ref:"quest:north-road",status:"done"}]};
 assert.ok(validateAdventureCompletionPolicy(b).issues.some(x=>x.code==="completion_quest_status_invalid"));
});
test("durum koşulu source olarak Memory Shadow veya GM anlatı makbuzu kullanamaz",()=>{
 const p={policy_version:1,requirements:[{requirement_id:"requirement:quest",event_type:"quest_status_is",source_kind:"memory_shadow_event",quest_ref:"quest:north-road",status:"completed"}]};
 assert.ok(validateAdventureCompletionPolicy(p).issues.some(x=>x.code==="completion_source_mismatch"));
});
test("durum koşulu yalnızca doğrulanmış kanonik snapshot üzerinden karşılanır",()=>{
 const p={policy_version:1,requirements:[{requirement_id:"requirement:quest",event_type:"quest_status_is",source_kind:"persisted_gm_memory",quest_ref:"quest:north-road",status:"completed"}]};
 const state={source:"dnd_get_gm_memory_v1",room_id:"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",turn_no:12,memory_revision:7,collections:{
  quests:[{ref:"quest:north-road",status:"completed"}],clues:[],decisions:[],open_threads:[]
 }};
 const result=evaluateAdventureCompletionPolicy(p,[],state);
 assert.equal(result.satisfied,true);
 assert.deepEqual(result.matched_canonical_refs,["quest:north-road"]);
 assert.deepEqual(result.matched_operation_ids,[]);
});
test("kanonik durum verilmezse veya görev statusu farklıysa politika karşılanmaz",()=>{
 const p={policy_version:1,requirements:[{requirement_id:"requirement:quest",event_type:"quest_status_is",source_kind:"persisted_gm_memory",quest_ref:"quest:north-road",status:"completed"}]};
 const missing=evaluateAdventureCompletionPolicy(p,[]);
 assert.equal(missing.missing_requirements[0].reason,"canonical_state_missing");
 const state={source:"dnd_get_gm_memory_v1",room_id:"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",turn_no:12,memory_revision:7,collections:{
  quests:[{ref:"quest:north-road",status:"in_progress"}],clues:[],decisions:[],open_threads:[]
 }};
 const mismatch=evaluateAdventureCompletionPolicy(p,[],state);
 assert.equal(mismatch.missing_requirements[0].reason,"canonical_value_mismatch");
});

test("Memory Shadow tamamlanma koşulu tam ve türe uygun özne kimliği ister",()=>{
 const p={policy_version:1,requirements:[{
  requirement_id:"requirement:clue",event_type:"clue_discovered",
  source_kind:"memory_shadow_event",subject_ref:"clue:",memory_change_type:"added"
 }]};
 assert.ok(validateAdventureCompletionPolicy(p).issues.some(x=>x.code==="completion_subject_invalid"));
});


test("typed item_granted/item_removed koşulları gerçek V4 envanter makbuzu ister",()=>{
 const grant={policy_version:1,requirements:[{
  requirement_id:"requirement:healing-potion",event_type:"item_granted",
  source_kind:"v4_inventory_op_receipt",item_id:"phb:healing-potion",quantity:2
 }]};
 assert.equal(validateAdventureCompletionPolicy(grant).ok,true);
 const event={operation_id:11,event_type:"item_granted",sources:[{
  source_kind:"v4_inventory_op_receipt",proof_level:"source_confirmed_provenance",
  details:{action:"add",item_id:"phb:healing-potion",quantity:2}
 }]};
 assert.equal(evaluateAdventureCompletionPolicy(grant,[event]).satisfied,true);
 event.sources[0].details.quantity=1;
 assert.equal(evaluateAdventureCompletionPolicy(grant,[event]).satisfied,false);
 const remove={policy_version:1,requirements:[{
  requirement_id:"requirement:spent-potion",event_type:"item_removed",
  source_kind:"v4_inventory_op_receipt",item_id:"phb:healing-potion",quantity:1
 }]};
 event.event_type="item_removed";
 event.sources[0].details={action:"remove",item_id:"phb:healing-potion",quantity:1};
 assert.equal(evaluateAdventureCompletionPolicy(remove,[event]).satisfied,true);
});

test("typed currency_credited koşulu yalnızca aynı tutarlı quest_reward kredi makbuzunu kabul eder",()=>{
 const policy={policy_version:1,requirements:[{
  requirement_id:"requirement:gold-reward",event_type:"currency_credited",
  source_kind:"v4_currency_ledger",reason_code:"quest_reward",
  coins:{cp:0,sp:0,ep:0,gp:100,pp:0}
 }]};
 assert.equal(validateAdventureCompletionPolicy(policy).ok,true);
 const event={operation_id:12,event_type:"currency_credited",sources:[{
  source_kind:"v4_currency_ledger",proof_level:"source_confirmed_provenance",
  details:{action:"credit",reason_code:"quest_reward",coins:{cp:0,sp:0,ep:0,gp:100,pp:0}}
 }]};
 assert.equal(evaluateAdventureCompletionPolicy(policy,[event]).satisfied,true);
 event.sources[0].details.coins.gp=99;
 assert.equal(evaluateAdventureCompletionPolicy(policy,[event]).satisfied,false);
 event.sources[0].details.coins.gp=100;
 event.sources[0].details.reason_code="other";
 assert.equal(evaluateAdventureCompletionPolicy(policy,[event]).satisfied,false);
});

test("envanter ve para politikaları yanlış kaynak sınıfını veya bilinmeyen kupürü reddeder",()=>{
 const inventory={policy_version:1,requirements:[{
  requirement_id:"requirement:item",event_type:"item_granted",
  source_kind:"memory_shadow_event",item_id:"phb:healing-potion",quantity:1
 }]};
 assert.ok(validateAdventureCompletionPolicy(inventory).issues.some(x=>x.code==="completion_source_mismatch"));
 const currency={policy_version:1,requirements:[{
  requirement_id:"requirement:coins",event_type:"currency_credited",
  source_kind:"v4_currency_ledger",reason_code:"quest_reward",coins:{gp:1,diamonds:3}
 }]};
 assert.ok(validateAdventureCompletionPolicy(currency).issues.some(x=>x.code==="completion_currency_denomination_invalid"));
});
