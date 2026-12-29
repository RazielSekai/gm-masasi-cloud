import test from "node:test";
import assert from "node:assert/strict";
import {
  validateCanonicalAdventureState,
  evaluateCanonicalStateRequirement
} from "./adventure-state.v1.ts";

const ROOM="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const OTHER="bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
function snapshot(){
 return {
  room_id:ROOM,room_code:"TEST01",turn_no:12,memory_revision:7,
  world_state:"Kuzey yolu",
  gm_memory:{
   revision:7,
   quests:[{id:"north-road",title:"Kuzey Yolu",status:"completed"}],
   clues:[{id:"caravan-mark",title:"Kervan işareti"}],
   decisions:[{id:"follow-trail",title:"İzi takip et"}],
   open_threads:[{id:"missing-caravan",title:"Kayıp kervan"}]
  }
 };
}
test("dnd_get_gm_memory_v1 şekli ve hafıza revizyonu doğrulanır",()=>{
 const r=validateCanonicalAdventureState(snapshot(),ROOM);
 assert.equal(r.ok,true);
 assert.equal(r.state.source,"dnd_get_gm_memory_v1");
 assert.equal(r.state.authority,"persisted_gm_memory_only");
 assert.equal(r.state.collections.quests[0].ref,"quest:north-road");
 assert.equal(r.state.collections.quests[0].status,"completed");
});
test("oda kimliği bağımsız sunucu bağlamıyla eşleşmek zorunda",()=>{
 const r=validateCanonicalAdventureState(snapshot(),OTHER);
 assert.equal(r.ok,false);
 assert.ok(r.issues.some(x=>x.code==="canonical_room_mismatch"));
});
test("RPC revizyonu ile GM memory.revision uyuşmazsa reddedilir",()=>{
 const s=snapshot();s.memory_revision=8;
 const r=validateCanonicalAdventureState(s,ROOM);
 assert.equal(r.ok,false);
 assert.ok(r.issues.some(x=>x.code==="canonical_revision_mismatch"));
});
test("eksik koleksiyon bilinmeyen kalır, boş koleksiyonla karıştırılmaz",()=>{
 const s=snapshot();delete s.gm_memory.clues;
 const r=validateCanonicalAdventureState(s,ROOM);
 assert.equal(r.ok,true);
 assert.equal(r.state.collections.clues,null);
 assert.deepEqual(r.state.collections.decisions,[
  {ref:"decision:follow-trail"}
 ]);
});
test("koleksiyonun yanlış tipi reddedilir",()=>{
 const s=snapshot();s.gm_memory.quests={};
 const r=validateCanonicalAdventureState(s,ROOM);
 assert.equal(r.ok,false);
 assert.ok(r.issues.some(x=>x.code==="canonical_collection_invalid"));
});
test("kimliği olmayan kayıt reddedilir",()=>{
 const s=snapshot();s.gm_memory.clues.push({title:"Kimliksiz"});
 const r=validateCanonicalAdventureState(s,ROOM);
 assert.equal(r.ok,false);
 assert.ok(r.issues.some(x=>x.code==="canonical_identity_missing"));
});
test("yinelenen normalize kimlikler reddedilir",()=>{
 const s=snapshot();s.gm_memory.clues.push({key:"clue:caravan-mark"});
 const r=validateCanonicalAdventureState(s,ROOM);
 assert.equal(r.ok,false);
 assert.ok(r.issues.some(x=>x.code==="canonical_identity_duplicate"));
});
test("paket referans biçimine çevrilemeyen kimlik reddedilir",()=>{
 const s=snapshot();s.gm_memory.decisions[0].id="decision_with_underscore";
 const r=validateCanonicalAdventureState(s,ROOM);
 assert.equal(r.ok,false);
 assert.ok(r.issues.some(x=>x.code==="canonical_identity_invalid"));
});
test("görev durumu bilinen enumdan alınır; bilinmeyen durum başarı sayılmaz",()=>{
 const s=snapshot();s.gm_memory.quests[0].status="mystery";
 const r=validateCanonicalAdventureState(s,ROOM);
 assert.equal(r.ok,true);
 assert.equal(r.state.collections.quests[0].status,null);
});
test("kalıcı görev durumu tam referans ve statü ile eşleşir",()=>{
 const state=validateCanonicalAdventureState(snapshot(),ROOM).state;
 const r=evaluateCanonicalStateRequirement(state,{requirement_id:"requirement:quest-done",kind:"quest_status_is",ref:"quest:north-road",status:"completed"});
 assert.equal(r.status,"matched");
});
test("görev farklı statüdeyse koşul karşılanmaz",()=>{
 const state=validateCanonicalAdventureState(snapshot(),ROOM).state;
 const r=evaluateCanonicalStateRequirement(state,{requirement_id:"requirement:quest-done",kind:"quest_status_is",ref:"quest:north-road",status:"failed"});
 assert.deepEqual(r,{status:"missing",requirement_id:"requirement:quest-done",reason:"canonical_value_mismatch"});
});
test("ipucu, karar ve açık konu varlığı kanonik koleksiyonlardan eşleşir",()=>{
 const state=validateCanonicalAdventureState(snapshot(),ROOM).state;
 assert.equal(evaluateCanonicalStateRequirement(state,{requirement_id:"requirement:clue",kind:"clue_present",ref:"clue:caravan-mark"}).status,"matched");
 assert.equal(evaluateCanonicalStateRequirement(state,{requirement_id:"requirement:decision",kind:"decision_present",ref:"decision:follow-trail"}).status,"matched");
 assert.equal(evaluateCanonicalStateRequirement(state,{requirement_id:"requirement:thread",kind:"open_thread_present",ref:"thread:missing-caravan"}).status,"matched");
});
test("eksik durum, koleksiyon veya kayıt fail-closed ayrıştırılır",()=>{
 const missingState=evaluateCanonicalStateRequirement(null,{requirement_id:"requirement:a",kind:"clue_present",ref:"clue:a"});
 assert.equal(missingState.reason,"canonical_state_missing");
 const s=snapshot();delete s.gm_memory.clues;
 const state=validateCanonicalAdventureState(s,ROOM).state;
 const missingCollection=evaluateCanonicalStateRequirement(state,{requirement_id:"requirement:b",kind:"clue_present",ref:"clue:a"});
 assert.equal(missingCollection.reason,"canonical_collection_missing");
 const full=validateCanonicalAdventureState(snapshot(),ROOM).state;
 const missingRecord=evaluateCanonicalStateRequirement(full,{requirement_id:"requirement:c",kind:"clue_present",ref:"clue:other"});
 assert.equal(missingRecord.reason,"canonical_record_missing");
});
test("geçersiz oda, tur ve revizyon değerleri reddedilir",()=>{
 const a=snapshot();a.room_id="not-a-uuid";
 assert.equal(validateCanonicalAdventureState(a,ROOM).ok,false);
 const b=snapshot();b.turn_no=-1;
 assert.equal(validateCanonicalAdventureState(b,ROOM).ok,false);
 const c=snapshot();c.memory_revision=1.5;
 assert.equal(validateCanonicalAdventureState(c,ROOM).ok,false);
});

test("kanonik kimlik seçiminde V4 adapter key önceliği korunur",()=>{
 const s=snapshot();s.gm_memory.clues[0]={key:"caravan-mark",id:"secondary-alias"};
 const r=validateCanonicalAdventureState(s,ROOM);
 assert.equal(r.ok,true);
 assert.equal(r.state.collections.clues[0].ref,"clue:caravan-mark");
});

test("kanonik koleksiyonlar V4 kapasite sınırlarını aşamaz",()=>{
 const s=snapshot();
 s.gm_memory.clues=Array.from({length:15},(_,i)=>({id:"clue-"+i}));
 const r=validateCanonicalAdventureState(s,ROOM);
 assert.equal(r.ok,false);
 assert.ok(r.issues.some(x=>x.code==="canonical_collection_limit_exceeded"));
});
test("referans slug uzunluğu V4 kayıt sınırıyla uyumlu olmalı",()=>{
 const s=snapshot();s.gm_memory.quests[0].id="q".repeat(81);
 const r=validateCanonicalAdventureState(s,ROOM);
 assert.equal(r.ok,false);
 assert.ok(r.issues.some(x=>x.code==="canonical_identity_invalid"));
});
