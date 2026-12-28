import test from "node:test";
import assert from "node:assert/strict";
import { resolveAdventureEvidence } from "./adventure-evidence-resolver.v1.ts";

const R="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa", O="bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
const P="cccccccc-cccc-4ccc-8ccc-cccccccccccc", RUN="dddddddd-dddd-4ddd-8ddd-dddddddddddd";
const REQ="eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee", CHECK="ffffffff-ffff-4fff-8fff-ffffffffffff";

function pkg(){return {protocol:"GM_ADVENTURE_PACKAGE_V1",schema_version:1,package_id:"kulkapaninin-kuzey-yolu",package_version:"1.0.0",title:"Kuzey Yolu",start_node_id:"node:han",chapters:[{chapter_id:"chapter:ilk",title:"İlk",description:"Başlangıç",nodes:[{node_id:"node:han",title:"Han",description:"Başlangıç",entry_conditions:[],objectives:[],npc_refs:[],clue_refs:[],secret_refs:[],completion_conditions:[],transitions:[{transition_id:"transition:kuzey",target_node_id:"node:kuzey",description:"Kuzeye"}]},{node_id:"node:kuzey",title:"Kuzey",description:"Yol",entry_conditions:[],objectives:[],npc_refs:[],clue_refs:[],secret_refs:[],completion_conditions:[],transitions:[]}]}]};}
function proposal(type="action_attempted"){
 const event={operation_id:1,event_type:type,claim:"Oyuncu eylemi yaptı.",evidence_refs:[{source_kind:"player_message",message_id:"101"}]};
 if(type==="roll_resolved")event.evidence_refs=[{source_kind:"s02_check_receipt",receipt_id:CHECK}];
 if(type==="clue_discovered"){event.subject_ref="clue:kervan-izi";event.claim="Kervan izi bulundu.";event.evidence_refs=[{source_kind:"memory_shadow_event",run_id:RUN,operation_id:4}];}
 if(type==="narrative_committed")event.evidence_refs=[{source_kind:"gm_update_v4_receipt",request_id:REQ}];
 return {protocol:"GM_ADVENTURE_WATCH_PROPOSAL_V1",schema_version:1,package_id:"kulkapaninin-kuzey-yolu",package_version:"1.0.0",observed_events:[event],transition_candidates:[],canon_warnings:[],secret_leak_warnings:[]};
}
function sources(){return {room_id:R,
 player_messages:[{id:"101",room_id:R,turn_no:8,kind:"action",player_id:P,player_role:"player"}],
 check_receipts:[{room_id:R,receipt_id:CHECK,player_id:P,turn_no:8,request_kind:"check",gm_message_id:"90",result:{ability:"dex",skill:"stealth",dc:12,natural:15,total:19,success:true}}],
 memory_shadow_runs:[{room_id:R,run_id:RUN,turn_no:8,status:"applied",events:[{operation_id:4,event_kind:"clue",collection:"clues",subject_key:"kervan-izi",change_type:"added",claim:"Kervan izi bulundu.",basis:"direct_message",proof_status:"source_confirmed",evidence_message_ids:[101],inventory_event_seqs:[],evidence_snapshot:{messages:[{id:101,turn_no:8,kind:"action",player_role:"player"}]}}]}],
 gm_update_receipts:[{room_id:R,request_id:REQ,found:true,replayable:true,mechanical_status:"replayed",narrative_status:"applied",turn:8,memory_revision:3}]
 };}
function run(p=proposal(),s=sources(),room=R,turn=8,packageValue=pkg(),stateValue){return resolveAdventureEvidence(p,packageValue,"node:han",room,turn,s,stateValue);}

test("oyuncu mesajı yalnızca girişim kanıtıdır",()=>{const r=run();assert.equal(r.ok,true);assert.equal(r.resolved_events[0].sources[0].proof_level,"attempt_only");assert.equal(r.resolved_events[0].truth_confirmed,false);assert.equal(r.resolved_events[0].advancement_eligible,false);});
test("başka oda veya turdan mesaj reddedilir",()=>{const s=sources();s.player_messages[0].room_id=O;assert.equal(run(proposal(),s).ok,false);const t=sources();t.player_messages[0].turn_no=7;assert.equal(run(proposal(),t).ok,false);});
test("GM mesajı veya zar mesajı oyuncu eylemi sayılmaz",()=>{const s=sources();s.player_messages[0].player_role="gm";assert.equal(run(proposal(),s).ok,false);const t=sources();t.player_messages[0].kind="roll";assert.equal(run(proposal(),t).ok,false);});
test("S-02 kontrol makbuzu oda/tur ve başarı hesabıyla eşleşir",()=>{const r=run(proposal("roll_resolved"));assert.equal(r.ok,true);assert.equal(r.resolved_events[0].sources[0].proof_level,"mechanical_result");const s=sources();s.check_receipts[0].result.success=false;assert.equal(run(proposal("roll_resolved"),s).ok,false);});
test("uygulanmış source_confirmed Memory Shadow iddiası ve snapshot ile eşleşir",()=>{const r=run(proposal("clue_discovered"));assert.equal(r.ok,true);assert.equal(r.resolved_events[0].sources[0].proof_level,"source_confirmed_provenance");assert.equal(r.resolved_events[0].truth_confirmed,false);});
test("previewed veya gm_authored Memory Shadow ilerleme kanıtı değildir",()=>{const a=sources();a.memory_shadow_runs[0].status="previewed";assert.equal(run(proposal("clue_discovered"),a).ok,false);const b=sources();b.memory_shadow_runs[0].events[0].proof_status="gm_authored";assert.equal(run(proposal("clue_discovered"),b).ok,false);});
test("Memory Shadow iddia, semantik veya snapshot uyuşmazlığı reddedilir",()=>{const a=sources();a.memory_shadow_runs[0].events[0].claim="Başka iddia";assert.equal(run(proposal("clue_discovered"),a).ok,false);const b=sources();b.memory_shadow_runs[0].events[0].evidence_snapshot.messages[0].id=999;assert.equal(run(proposal("clue_discovered"),b).ok,false);});
test("V4 makbuzu yalnızca kaydedilmiş turu kanıtlar, dünya gerçeğini değil",()=>{const r=run(proposal("narrative_committed"));assert.equal(r.ok,true);assert.equal(r.resolved_events[0].sources[0].proof_level,"durable_turn_commit");assert.equal(r.resolved_events[0].truth_confirmed,false);const s=sources();s.gm_update_receipts[0].narrative_status="not_recorded";assert.equal(run(proposal("narrative_committed"),s).ok,false);});

test("V4 eşya makbuzu aynı turdaki add işlemini item_granted kanıtı olarak çözer",()=>{
 const p=proposal("item_granted");
 p.observed_events[0]={
  operation_id:1,event_type:"item_granted",claim:"İksir verildi.",
  item_id:"phb:healing-potion",quantity:2,
  evidence_refs:[{source_kind:"v4_inventory_op_receipt",request_id:REQ,op_id:"inventory-001"}]
 };
 const s=sources();
 s.inventory_op_receipts=[{
  request_id:REQ,op_id:"inventory-001",action:"add",item_id:"phb:healing-potion",quantity:2
 }];
 const result=run(p,s);
 assert.equal(result.ok,true);
 assert.equal(result.resolved_events[0].sources[0].proof_level,"source_confirmed_provenance");
 assert.equal(result.resolved_events[0].sources[0].details.action,"add");
});

test("V4 envanter kanıtı yanlış request, action, item veya quantity ile eşleşmez",()=>{
 const p=proposal("item_granted");
 p.observed_events[0]={
  operation_id:1,event_type:"item_granted",claim:"İksir verildi.",
  item_id:"phb:healing-potion",quantity:2,
  evidence_refs:[{source_kind:"v4_inventory_op_receipt",request_id:REQ,op_id:"inventory-001"}]
 };
 const wrongRequest=sources();
 wrongRequest.inventory_op_receipts=[{
  request_id:O,op_id:"inventory-001",action:"add",item_id:"phb:healing-potion",quantity:2
 }];
 assert.equal(run(p,wrongRequest).ok,false);
 const wrongAction=sources();
 wrongAction.inventory_op_receipts=[{
  request_id:REQ,op_id:"inventory-001",action:"remove",item_id:"phb:healing-potion",quantity:2
 }];
 assert.equal(run(p,wrongAction).ok,false);
 const wrongQuantity=sources();
 wrongQuantity.inventory_op_receipts=[{
  request_id:REQ,op_id:"inventory-001",action:"add",item_id:"phb:healing-potion",quantity:1
 }];
 assert.equal(run(p,wrongQuantity).ok,false);
});

test("V4 para defteri yalnızca aynı turdaki quest_reward kredisini doğrular",()=>{
 const p=proposal("currency_credited");
 p.observed_events[0]={
  operation_id:1,event_type:"currency_credited",claim:"Görev ödülü verildi.",
  reason_code:"quest_reward",coins:{cp:0,sp:0,ep:0,gp:100,pp:0},
  evidence_refs:[{source_kind:"v4_currency_ledger",request_id:REQ,op_id:"currency-001"}]
 };
 const s=sources();
 s.currency_ledger=[{
  request_id:REQ,op_id:"currency-001",action:"credit",reason_code:"quest_reward",
  coins:{cp:0,sp:0,ep:0,gp:100,pp:0}
 }];
 const result=run(p,s);
 assert.equal(result.ok,true);
 assert.equal(result.resolved_events[0].sources[0].proof_level,"source_confirmed_provenance");
 assert.equal(result.resolved_events[0].sources[0].details.coins.gp,100);
 const mismatch=sources();
 mismatch.currency_ledger=[{
  request_id:REQ,op_id:"currency-001",action:"credit",reason_code:"quest_reward",
  coins:{cp:0,sp:0,ep:0,gp:99,pp:0}
 }];
 assert.equal(run(p,mismatch).ok,false);
});

test("kanıtları çözülen geçiş dahi typed completion policy olmadan bloke kalır",()=>{const p=proposal();p.transition_candidates=[{transition_id:"transition:kuzey",target_node_id:"node:kuzey",reason:"İlerleme değerlendirilsin.",evidence_operation_ids:[1]}];const r=run(p);assert.equal(r.ok,true);assert.equal(r.transition_assessments[0].status,"blocked");assert.equal(r.transition_assessments[0].reason,"typed_completion_policy_missing");});
test("beklenen oda kimliği kaynak paketinden bağımsızdır",()=>{const r=run(proposal(),sources(),O);assert.equal(r.ok,false);assert.ok(r.issues.some(x=>x.code==="source_bundle_room_mismatch"));});
test("hatalı tur, bilinmeyen kaynak alanı ve yinelenen kayıt fail-closed reddedilir",()=>{assert.equal(run(proposal(),sources(),R,-1).ok,false);const s=sources();s.admin_override=true;assert.equal(run(proposal(),s).ok,false);const d=sources();d.player_messages.push({...d.player_messages[0]});assert.equal(run(proposal(),d).ok,false);});

test("politika koşulları eşleşse bile geçiş yalnızca GM incelemesine açılır",()=>{
 const p=proposal("clue_discovered");
 p.transition_candidates=[{transition_id:"transition:kuzey",target_node_id:"node:kuzey",reason:"İnceleme",evidence_operation_ids:[1]}];
 const k=pkg();
 k.chapters[0].nodes[0].transitions[0].completion_policy={policy_version:1,requirements:[{
  requirement_id:"requirement:kervan-izi",event_type:"clue_discovered",
  source_kind:"memory_shadow_event",subject_ref:"clue:kervan-izi",memory_change_type:"added"
 }]};
 const r=run(p,sources(),R,8,k);
 assert.equal(r.ok,true);
 assert.equal(r.transition_assessments[0].status,"blocked");
 assert.equal(r.transition_assessments[0].reason,"transition_commit_authority_missing");
 assert.deepEqual(r.transition_assessments[0].satisfied_requirement_ids,["requirement:kervan-izi"]);
 assert.equal(r.resolved_events[0].advancement_eligible,false);
 assert.equal(r.resolved_events[0].truth_confirmed,false);
});

test("olay öznesi politika koşuluyla eşleşmezse geçiş bloke kalır",()=>{
 const p=proposal("clue_discovered");
 p.transition_candidates=[{transition_id:"transition:kuzey",target_node_id:"node:kuzey",reason:"İnceleme",evidence_operation_ids:[1]}];
 const k=pkg();
 k.chapters[0].nodes[0].transitions[0].completion_policy={policy_version:1,requirements:[{
  requirement_id:"requirement:diger-ipucu",event_type:"clue_discovered",
  source_kind:"memory_shadow_event",subject_ref:"clue:diger-ipucu",memory_change_type:"added"
 }]};
 const r=run(p,sources(),R,8,k);
 assert.equal(r.ok,true);
 assert.equal(r.transition_assessments[0].reason,"completion_requirements_not_met");
 assert.equal(r.transition_assessments[0].missing_requirements[0].reason,"matching_event_missing");
});

test("başarılı S-02 koşulu doğru yetenek ve sonuç ile eşleşir ancak geçişi kabul etmez",()=>{
 const p=proposal("roll_resolved");
 p.transition_candidates=[{transition_id:"transition:kuzey",target_node_id:"node:kuzey",reason:"İnceleme",evidence_operation_ids:[1]}];
 const k=pkg();
 k.chapters[0].nodes[0].transitions[0].completion_policy={policy_version:1,requirements:[{
  requirement_id:"requirement:dex-check",event_type:"roll_resolved",
  source_kind:"s02_check_receipt",ability:"dex",check_outcome:"success"
 }]};
 const r=run(p,sources(),R,8,k);
 assert.equal(r.transition_assessments[0].reason,"transition_commit_authority_missing");
 assert.equal(r.transition_assessments[0].status,"blocked");
});

test("S-02 sonucu politika koşuluyla uyuşmazsa geçiş bloke kalır",()=>{
 const p=proposal("roll_resolved");
 p.transition_candidates=[{transition_id:"transition:kuzey",target_node_id:"node:kuzey",reason:"İnceleme",evidence_operation_ids:[1]}];
 const k=pkg();
 k.chapters[0].nodes[0].transitions[0].completion_policy={policy_version:1,requirements:[{
  requirement_id:"requirement:failed-dex-check",event_type:"roll_resolved",
  source_kind:"s02_check_receipt",ability:"dex",check_outcome:"failure"
 }]};
 const r=run(p,sources(),R,8,k);
 assert.equal(r.transition_assessments[0].reason,"completion_requirements_not_met");
 assert.equal(r.transition_assessments[0].missing_requirements[0].reason,"matching_source_missing");
});


function canonicalState(status="completed"){
 return {room_id:R,room_code:"TEST01",turn_no:9,memory_revision:3,world_state:"Kuzey yolu",
  gm_memory:{revision:3,quests:[{id:"north-road",title:"Kuzey Yolu",status}],
   clues:[],decisions:[],open_threads:[]}};
}
function withV4Commit(p){
 p.observed_events.push({operation_id:2,event_type:"narrative_committed",claim:"GM turu kaydedildi.",evidence_refs:[{source_kind:"gm_update_v4_receipt",request_id:REQ}]});
 return p;
}
function questPolicyPackage(){
 const k=pkg();
 k.chapters[0].nodes[0].transitions[0].completion_policy={policy_version:1,requirements:[{
  requirement_id:"requirement:north-road-complete",event_type:"quest_status_is",
  source_kind:"persisted_gm_memory",quest_ref:"quest:north-road",status:"completed"
 }]};
 return k;
}
test("kalıcı görev durumu tamamlanma şartını karşılar ama geçiş commit yetkisi olmadığı için bloke kalır",()=>{
 const p=withV4Commit(proposal());
 p.transition_candidates=[{transition_id:"transition:kuzey",target_node_id:"node:kuzey",reason:"Görev tamamlandı.",evidence_operation_ids:[1,2]}];
 const r=run(p,sources(),R,8,questPolicyPackage(),canonicalState());
 assert.equal(r.ok,true);
 assert.equal(r.transition_assessments[0].reason,"transition_commit_authority_missing");
 assert.deepEqual(r.transition_assessments[0].matched_canonical_refs,["quest:north-road"]);
 assert.equal(r.resolved_events[0].advancement_eligible,false);
});
test("kalıcı görev durumu yoksa resolver eksik canonical state kaynağını bildirir",()=>{
 const p=proposal();
 p.transition_candidates=[{transition_id:"transition:kuzey",target_node_id:"node:kuzey",reason:"Görev tamamlandı.",evidence_operation_ids:[1]}];
 const r=run(p,sources(),R,8,questPolicyPackage());
 assert.equal(r.transition_assessments[0].reason,"canonical_state_missing");
 assert.equal(r.transition_assessments[0].missing_requirements[0].reason,"canonical_state_missing");
});
test("başka odaya ait kanonik durum tüm çözümlemeyi reddeder",()=>{
 const s=canonicalState();s.room_id=O;
 const r=run(proposal(),sources(),R,8,pkg(),s);
 assert.equal(r.ok,false);
 assert.ok(r.issues.some(x=>x.code==="canonical_room_mismatch"));
});
test("görev tamamlanmadıysa geçiş canonical statü uyuşmazlığıyla bloke kalır",()=>{
 const p=withV4Commit(proposal());
 p.transition_candidates=[{transition_id:"transition:kuzey",target_node_id:"node:kuzey",reason:"Görev tamamlandı.",evidence_operation_ids:[1,2]}];
 const r=run(p,sources(),R,8,questPolicyPackage(),canonicalState("in_progress"));
 assert.equal(r.transition_assessments[0].reason,"canonical_value_mismatch");
});
test("eksik kanonik koleksiyon boş kabul edilmez",()=>{
 const p=withV4Commit(proposal());
 p.transition_candidates=[{transition_id:"transition:kuzey",target_node_id:"node:kuzey",reason:"İpucu bulundu.",evidence_operation_ids:[1,2]}];
 const k=pkg();k.chapters[0].nodes[0].transitions[0].completion_policy={policy_version:1,requirements:[{
  requirement_id:"requirement:clue",event_type:"clue_present",source_kind:"persisted_gm_memory",clue_ref:"clue:caravan-mark"
 }]};
 const state=canonicalState();delete state.gm_memory.clues;
 const r=run(p,sources(),R,8,k,state);
 assert.equal(r.transition_assessments[0].reason,"canonical_collection_missing");
});

test("kanonik durum snapshot'ı kanıt turunun post-commit sonraki turu olmalı",()=>{
 const p=proposal();
 p.transition_candidates=[{transition_id:"transition:kuzey",target_node_id:"node:kuzey",reason:"Görev tamamlandı.",evidence_operation_ids:[1]}];
 const state=canonicalState();state.turn_no=10;
 const r=run(p,sources(),R,8,questPolicyPackage(),state);
 assert.equal(r.ok,false);
 assert.ok(r.issues.some(x=>x.code==="canonical_turn_mismatch"));
});

test("kanonik durum revisionu aynı GM_UPDATE_V4 makbuzuyla bağlanmıyorsa geçiş bloke kalır",()=>{
 const p=withV4Commit(proposal());
 p.transition_candidates=[{transition_id:"transition:kuzey",target_node_id:"node:kuzey",reason:"Görev tamamlandı.",evidence_operation_ids:[1,2]}];
 const s=sources();s.gm_update_receipts[0].memory_revision=2;
 const r=run(p,s,R,8,questPolicyPackage(),canonicalState());
 assert.equal(r.transition_assessments[0].reason,"canonical_commit_unbound");
 assert.equal(r.transition_assessments[0].missing_requirements[0].reason,"canonical_commit_unbound");
});
test("aynı tur için V4 durable commit makbuzu sunulmazsa kanonik durum bağlanamaz",()=>{
 const p=proposal();
 p.transition_candidates=[{transition_id:"transition:kuzey",target_node_id:"node:kuzey",reason:"Görev tamamlandı.",evidence_operation_ids:[1]}];
 const r=run(p,sources(),R,8,questPolicyPackage(),canonicalState());
 assert.equal(r.transition_assessments[0].reason,"canonical_commit_unbound");
});
