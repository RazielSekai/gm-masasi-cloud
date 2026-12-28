import test from "node:test";
import assert from "node:assert/strict";
import {
  createInitialAdventureCursorV1,
  prepareAdventureTransitionCommitV1,
  ADVENTURE_CURSOR_PROTOCOL,
  ADVENTURE_RECEIPT_PROTOCOL
} from "./adventure-transition-commit.v1.ts";

const R="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const OTHER="bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
const P="cccccccc-cccc-4ccc-8ccc-cccccccccccc";
const CHECK="dddddddd-dddd-4ddd-8ddd-dddddddddddd";
const V4="eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee";
const COMMIT="ffffffff-ffff-4fff-8fff-ffffffffffff";

function pkg(policy=true){
 const transition={transition_id:"transition:kuzey",target_node_id:"node:kuzey",description:"Kuzeye ilerle"};
 if(policy)transition.completion_policy={policy_version:1,requirements:[{
  requirement_id:"requirement:dex-check",event_type:"roll_resolved",
  source_kind:"s02_check_receipt",ability:"dex",check_outcome:"success"
 }]};
 return {protocol:"GM_ADVENTURE_PACKAGE_V1",schema_version:1,package_id:"kulkapaninin-kuzey-yolu",
  package_version:"1.0.0",title:"Kuzey Yolu",start_node_id:"node:han",
  chapters:[{chapter_id:"chapter:ilk",title:"İlk",description:"Başlangıç",
   nodes:[
    {node_id:"node:han",title:"Han",description:"Başlangıç",entry_conditions:[],objectives:[],npc_refs:[],clue_refs:[],secret_refs:[],completion_conditions:[],transitions:[transition]},
    {node_id:"node:kuzey",title:"Kuzey",description:"Yol",entry_conditions:[],objectives:[],npc_refs:[],clue_refs:[],secret_refs:[],completion_conditions:[],transitions:[]}
   ]}]};
}
function proposal(){
 return {protocol:"GM_ADVENTURE_WATCH_PROPOSAL_V1",schema_version:1,
  package_id:"kulkapaninin-kuzey-yolu",package_version:"1.0.0",
  observed_events:[
   {operation_id:1,event_type:"roll_resolved",claim:"Gizlilik kontrolü başarılı.",
    evidence_refs:[{source_kind:"s02_check_receipt",receipt_id:CHECK}]},
   {operation_id:2,event_type:"narrative_committed",claim:"GM turu kaydedildi.",
    evidence_refs:[{source_kind:"gm_update_v4_receipt",request_id:V4}]}
  ],
  transition_candidates:[{transition_id:"transition:kuzey",target_node_id:"node:kuzey",
   reason:"Kontrol başarıyla tamamlandı.",evidence_operation_ids:[1,2]}],
  canon_warnings:[],secret_leak_warnings:[]};
}
function sources(){
 return {room_id:R,player_messages:[],
  check_receipts:[{room_id:R,receipt_id:CHECK,player_id:P,turn_no:8,request_kind:"check",
   gm_message_id:"90",result:{ability:"dex",skill:"stealth",dc:12,natural:15,total:19,success:true}}],
  memory_shadow_runs:[],
  gm_update_receipts:[{room_id:R,request_id:V4,found:true,replayable:true,
   mechanical_status:"replayed",narrative_status:"applied",turn:8,memory_revision:3}]};
}
function canonical(){
 return {room_id:R,room_code:"TEST01",turn_no:9,memory_revision:3,world_state:"Kuzey yolu",
  gm_memory:{revision:3,quests:[],clues:[],decisions:[],open_threads:[]}};
}
function cursor(revision=4,active="node:han"){
 return {protocol:ADVENTURE_CURSOR_PROTOCOL,schema_version:1,room_id:R,
  package_id:"kulkapaninin-kuzey-yolu",package_version:"1.0.0",active_node_id:active,revision};
}
function input(overrides={}){
 return {expectedRoomId:R,cursorValue:cursor(),packageValue:pkg(),proposalValue:proposal(),
  transitionId:"transition:kuzey",evidenceTurnNo:8,sourceValue:sources(),
  canonicalStateValue:canonical(),commitId:COMMIT,...overrides};
}
function receiptFromPlan(plan){
 return {protocol:ADVENTURE_RECEIPT_PROTOCOL,schema_version:1,
  commit_id:plan.commit_id,room_id:plan.room_id,package_id:plan.package_id,
  package_version:plan.package_version,transition_id:plan.transition_id,
  from_node_id:plan.from_node_id,to_node_id:plan.to_node_id,
  evidence_turn_no:plan.evidence_turn_no,expected_revision:plan.expected_cursor_revision,
  committed_revision:plan.next_cursor_revision,evidence_operation_ids:plan.evidence_operation_ids,
  v4_receipt_id:plan.v4_receipt_id,memory_revision:plan.expected_memory_revision,status:"applied"};
}

test("ilk macera imleci oda ve paket kimliğiyle başlangıç düğümünde hazırlanır",()=>{
 const result=createInitialAdventureCursorV1(R,pkg());
 assert.equal(result.ok,true);
 assert.equal(result.cursor.active_node_id,"node:han");
 assert.equal(result.cursor.revision,0);
 assert.equal(result.cursor.protocol,ADVENTURE_CURSOR_PROTOCOL);
});
test("ilk imleç geçersiz oda veya paket için üretilmez",()=>{
 assert.equal(createInitialAdventureCursorV1("not-a-uuid",pkg()).ok,false);
 assert.equal(createInitialAdventureCursorV1(R,{protocol:"wrong"}).ok,false);
});
test("bütün şartlar çözülürse yalnızca CAS commit planı üretilir",()=>{
 const result=prepareAdventureTransitionCommitV1(input());
 assert.equal(result.status,"prepared");
 assert.equal(result.plan.from_node_id,"node:han");
 assert.equal(result.plan.to_node_id,"node:kuzey");
 assert.equal(result.plan.expected_cursor_revision,4);
 assert.equal(result.plan.next_cursor_revision,5);
 assert.equal(result.plan.expected_active_node_id,"node:han");
 assert.equal(result.plan.next_active_node_id,"node:kuzey");
 assert.equal(result.plan.expected_room_turn_no,9);
 assert.equal(result.plan.expected_memory_revision,3);
 assert.equal(result.plan.v4_receipt_id,V4);
 assert.deepEqual(result.plan.evidence_operation_ids,[1,2]);
 assert.deepEqual(result.plan.satisfied_requirement_ids,["requirement:dex-check"]);
});
test("çıktı yalnızca yazma komutudur; mevcut imleç nesnesini değiştirmez",()=>{
 const c=cursor(), before=structuredClone(c);
 const result=prepareAdventureTransitionCommitV1(input({cursorValue:c}));
 assert.equal(result.status,"prepared");
 assert.deepEqual(c,before);
});
test("eksik veya başarısız S-02 makbuzu geçiş planını engeller",()=>{
 const s=sources();s.check_receipts[0].result.success=false;
 const result=prepareAdventureTransitionCommitV1(input({sourceValue:s}));
 assert.equal(result.status,"rejected");
 assert.equal(result.reason,"evidence_resolution_failed");
});
test("başka odaya ait V4 makbuzu planı engeller",()=>{
 const s=sources();s.gm_update_receipts[0].room_id=OTHER;
 const result=prepareAdventureTransitionCommitV1(input({sourceValue:s}));
 assert.equal(result.status,"rejected");
});
test("V4 makbuzu yoksa tamamlanma koşulu sağlansa bile commit hazırlanmaz",()=>{
 const p=proposal();p.observed_events=p.observed_events.filter(x=>x.operation_id!==2);
 p.transition_candidates[0].evidence_operation_ids=[1];
 const result=prepareAdventureTransitionCommitV1(input({proposalValue:p}));
 assert.equal(result.status,"rejected");
});
test("V4 makbuzunun hafıza revizyonu kanonik snapshot ile uyuşmalı",()=>{
 const s=sources();s.gm_update_receipts[0].memory_revision=2;
 const result=prepareAdventureTransitionCommitV1(input({sourceValue:s}));
 assert.equal(result.status,"rejected");
 assert.equal(result.reason,"v4_commit_not_bound");
});
test("kanonik snapshot kanıt turunun post-commit sonraki turu olmalı",()=>{
 const state=canonical();state.turn_no=10;
 const result=prepareAdventureTransitionCommitV1(input({canonicalStateValue:state}));
 assert.equal(result.status,"rejected");
 assert.ok(result.issues.some(x=>x.code==="canonical_turn_mismatch"));
});
test("başka odanın kanonik snapshot'ı reddedilir",()=>{
 const state=canonical();state.room_id=OTHER;
 const result=prepareAdventureTransitionCommitV1(input({canonicalStateValue:state}));
 assert.equal(result.status,"rejected");
 assert.equal(result.reason,"evidence_resolution_failed");
});
test("başka odaya ait imleç reddedilir",()=>{
 const c=cursor();c.room_id=OTHER;
 const result=prepareAdventureTransitionCommitV1(input({cursorValue:c}));
 assert.equal(result.status,"rejected");
 assert.equal(result.reason,"cursor_invalid");
});
test("farklı paket sürümüne ait imleç reddedilir",()=>{
 const c=cursor();c.package_version="2.0.0";
 const result=prepareAdventureTransitionCommitV1(input({cursorValue:c}));
 assert.equal(result.status,"rejected");
 assert.ok(result.issues.some(x=>x.code==="cursor_package_mismatch"));
});
test("aktif düğümden çıkmayan geçiş reddedilir",()=>{
 const result=prepareAdventureTransitionCommitV1(input({cursorValue:cursor(4,"node:kuzey")}));
 assert.equal(result.status,"rejected");
 assert.equal(result.reason,"transition_not_declared_from_active_node");
});
test("pakette hedefi farklı olan model geçişi reddedilir",()=>{
 const p=proposal();p.transition_candidates[0].target_node_id="node:han";
 const result=prepareAdventureTransitionCommitV1(input({proposalValue:p}));
 assert.equal(result.status,"rejected");
});
test("tamamlanma politikası olmayan geçiş için CAS planı üretilmez",()=>{
 const result=prepareAdventureTransitionCommitV1(input({packageValue:pkg(false)}));
 assert.equal(result.status,"rejected");
 assert.equal(result.reason,"typed_completion_policy_missing");
});
test("istenen transition öneride yoksa plan üretilmez",()=>{
 const result=prepareAdventureTransitionCommitV1(input({transitionId:"transition:other"}));
 assert.equal(result.status,"rejected");
 assert.equal(result.reason,"transition_candidate_missing_or_ambiguous");
});
test("tekrar kullanılan operation_id değerleri reddedilir",()=>{
 const p=proposal();p.transition_candidates[0].evidence_operation_ids=[1,1];
 const result=prepareAdventureTransitionCommitV1(input({proposalValue:p}));
 assert.equal(result.status,"rejected");
 assert.equal(result.reason,"transition_operation_ids_invalid");
});
test("commit idempotency anahtarı UUID olmalı",()=>{
 const result=prepareAdventureTransitionCommitV1(input({commitId:"not-a-uuid"}));
 assert.equal(result.status,"rejected");
 assert.equal(result.reason,"invalid_commit_id");
});
test("geçersiz oda UUID'si reddedilir",()=>{
 const result=prepareAdventureTransitionCommitV1(input({expectedRoomId:"bad"}));
 assert.equal(result.status,"rejected");
 assert.equal(result.reason,"invalid_room_id");
});
test("commit kimliği tekrar gönderilirse aynı makbuz idempotent replay döner",()=>{
 const first=prepareAdventureTransitionCommitV1(input());
 assert.equal(first.status,"prepared");
 const receipt=receiptFromPlan(first.plan);
 const moved=cursor(5,"node:kuzey");
 const replay=prepareAdventureTransitionCommitV1(input({cursorValue:moved,priorReceiptValue:receipt}));
 assert.equal(replay.status,"idempotent_replay");
 assert.equal(replay.receipt.committed_revision,5);
});
test("aynı commit kimliği farklı hedef veya kanıt turuyla tekrar kullanılamaz",()=>{
 const first=prepareAdventureTransitionCommitV1(input());
 const receipt=receiptFromPlan(first.plan);
 const p=proposal();p.transition_candidates[0].evidence_operation_ids=[2,1];
 const conflict=prepareAdventureTransitionCommitV1(input({proposalValue:p,evidenceTurnNo:7,priorReceiptValue:receipt}));
 assert.equal(conflict.status,"rejected");
 assert.equal(conflict.reason,"idempotency_conflict");
});
test("aynı commit kimliğine ait bozuk önceki makbuz fail-closed reddedilir",()=>{
 const bad=receiptFromPlan(prepareAdventureTransitionCommitV1(input()).plan);
 bad.committed_revision=99;
 const result=prepareAdventureTransitionCommitV1(input({priorReceiptValue:bad}));
 assert.equal(result.status,"rejected");
 assert.equal(result.reason,"prior_receipt_invalid");
});
test("başka odaya ait önceki makbuz aynı commit kimliğiyle replay edilemez",()=>{
 const bad=receiptFromPlan(prepareAdventureTransitionCommitV1(input()).plan);
 bad.room_id=OTHER;
 const result=prepareAdventureTransitionCommitV1(input({priorReceiptValue:bad}));
 assert.equal(result.status,"rejected");
 assert.equal(result.reason,"prior_receipt_invalid");
});
test("paket içindeki durum politikası kanonik görev kaydını ve aynı V4 makbuzunu ister",()=>{
 const p=pkg();
 p.chapters[0].nodes[0].transitions[0].completion_policy={policy_version:1,requirements:[{
  requirement_id:"requirement:quest-complete",event_type:"quest_status_is",
  source_kind:"persisted_gm_memory",quest_ref:"quest:north-road",status:"completed"
 }]};
 const state=canonical();state.gm_memory.quests=[{id:"north-road",title:"Kuzey Yolu",status:"completed"}];
 state.gm_memory.revision=3;
 const result=prepareAdventureTransitionCommitV1(input({packageValue:p,canonicalStateValue:state}));
 assert.equal(result.status,"prepared");
 assert.deepEqual(result.plan.matched_canonical_refs,["quest:north-road"]);
});
test("cursor revisioni artırılamıyorsa CAS planı hazırlanmaz",()=>{
 const result=prepareAdventureTransitionCommitV1(input({cursorValue:cursor(Number.MAX_SAFE_INTEGER)}));
 assert.equal(result.status,"rejected");
 assert.ok(result.issues.some(x=>x.code==="cursor_revision_invalid"));
});

test("uygulanmış eski makbuz pozitif V4 memory revision taşımak zorunda",()=>{
 const receipt=receiptFromPlan(prepareAdventureTransitionCommitV1(input()).plan);
 receipt.memory_revision=0;
 const result=prepareAdventureTransitionCommitV1(input({priorReceiptValue:receipt}));
 assert.equal(result.status,"rejected");
 assert.equal(result.reason,"prior_receipt_invalid");
});
test("imleç revizyonu eski veya negatifse reddedilir",()=>{
 const negative=cursor(-1);
 const result=prepareAdventureTransitionCommitV1(input({cursorValue:negative}));
 assert.equal(result.status,"rejected");
 assert.ok(result.issues.some(x=>x.code==="cursor_revision_invalid"));
});
test("aynı imleç revizyonunda hedef düğüm farklı olan yarış CAS planı üretilmez",()=>{
 const c=cursor(2,"node:kuzey");
 const result=prepareAdventureTransitionCommitV1(input({cursorValue:c}));
 assert.equal(result.status,"rejected");
 assert.equal(result.reason,"transition_not_declared_from_active_node");
});
