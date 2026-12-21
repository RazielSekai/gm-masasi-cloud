const fs = require('node:fs'), vm = require('node:vm'), assert = require('node:assert/strict');
const [source, candidate] = process.argv.slice(2);
const original = fs.readFileSync(source,'utf8'), modified = fs.readFileSync(candidate,'utf8');
function block(html, start, end) {
  const i=html.indexOf(start), j=html.indexOf(end,i+start.length);
  assert(i>=0 && j>i, 'Bölüm bulunamadı: '+start);
  return html.slice(i,j);
}
const snippets = [
  block(modified,'  function compactText(', '  // GM_UPDATE_V3'),
  block(modified,'  function formatNarrativeContextV1(', '  function fitGMUpdatePacketBudgetV1('),
  block(modified,'  function fitGMUpdatePacketBudgetV1(', '  function fitGMStartPacketBudgetV1('),
  block(modified,'  const GM_NARRATIVE_DIRECTOR_V1', '  function compactInventoryItemEventV4('),
  block(modified,'  function buildPacketSectionsV4(', '  function buildPacket()')
].join('\n');
function context(html, count=1, long=false) {
  const players=Array.from({length:count},(_,i)=>({id:'p'+i,role:'player',display_name:'Oyuncu '+i}));
  const sandbox={snapshot:{room:{room_code:'TEST',turn_no:15,gm_memory:{},world_state:'Atölye'},players,messages:[]},
    normalizeGmMemory:()=>({revision:2,scene:'Atölye',campaign:'Test',quests:[],npcs:[],open_threads:[],game_time_seconds:0,combat:null}),
    estimateJsonbTextLengthV4:()=>100, GM_MEMORY_ACTIVE_LIMIT:12000,GM_CHATGPT_TRANSFER_BUDGET_V1:9000,
    makeProtocolUuid:()=> '00000000-0000-4000-8000-000000000001',compactCharacterBlock:()=>long?'x'.repeat(10000):'Karakter',
    compactGMStartMemoryEntryV4:x=>x,gmOpenThreadLabelV4:x=>String(x),parsePartyRestMessage:()=>false,
    displayName:id=>id,compactInventoryEventsV4:()=>[]};
  vm.createContext(sandbox);
  vm.runInContext(snippets.replace('const GM_NARRATIVE_DIRECTOR_V1 = true;', 'const GM_NARRATIVE_DIRECTOR_V1 = '+(html===modified)+';'),sandbox);
  if (html===original) vm.runInContext(block(original,'  function buildGMUpdateV4Template(', '  function compactInventoryItemEventV4('),sandbox);
  return sandbox;
}
const current=context(modified,3);
const npc={session:{tension:0},npc_context:[{npc_id:'npc:elyra-sovan',name:'Elyra',private_agenda:'Atölyeyi açık tutmak',known_fact_refs:[],unaware_fact_refs:[],relationships:[]}]};
const sections=current.buildPacketSectionsV4(null,npc);
const packet=current.fitGMUpdatePacketBudgetV1(sections);
assert(packet.charCount<=9000);
assert(packet.text.includes('ANLATI YÖNETMENİ V1'));
assert(packet.text.includes('tekrar açısından denetle. Çözülmemiş kararı oyuncuya bırak.\nDİĞER:'));
assert(packet.text.includes('uzunluk sahneye göre değişir'));
assert(packet.text.includes('GİZLİ_GÜNDEM'));
assert(packet.text.includes('Yalnızca bir GM_UPDATE_V4 bloğu'));
const old=context(original,3).buildGMUpdateV4Template();
const next=current.buildGMUpdateV4Template();
delete old.narrative; delete next.narrative;
assert.equal(JSON.stringify(old),JSON.stringify(next),'V4 şablonu değişti');
const disabled=context(original,1).buildPacketSectionsV4(null,npc).map(x=>x.text).join('\n');
assert(!disabled.includes('ANLATI YÖNETMENİ V1'));
assert.throws(()=>context(modified,3,true).fitGMUpdatePacketBudgetV1(context(modified,3,true).buildPacketSectionsV4(null,npc)));
console.log(JSON.stringify({checks:9,syntheticPacketChars:packet.charCount,budget:9000,status:'PASS'},null,2));
