const fs=require('node:fs'),vm=require('node:vm');
const path=require('node:path');
const h=fs.readFileSync(path.join(__dirname,'GM_Masasi_A16_35_0_S02.html'),'utf8');
const fixture=fs.readFileSync(path.join(__dirname,'fixture.sql'),'utf8');
const inlineSource=fs.readFileSync(path.join(__dirname,'inline.js'),'utf8').trimEnd();
const identityMigration=fs.readFileSync(path.join(__dirname,'supabase/migrations/20261222003924_s02_identity.sql'),'utf8');
const receiptMigration=fs.readFileSync(path.join(__dirname,'supabase/migrations/20261222010458_s02_approval_receipts.sql'),'utf8');

let count=0,failed=0;
const identityGrantBlock=identityMigration.match(/if f\.name in \(([\s\S]*?)\)\s*then execute format\('grant execute on function %s to authenticated'/);
const receiptGrantBlocks=[...receiptMigration.matchAll(/grant execute on function([\s\S]*?)to authenticated;/g)].map(m=>m[1]);
const sqlLegacyAllow=new Set([
  ...((identityGrantBlock?.[1]||'').match(/'dnd_[A-Za-z0-9_]+'/g)||[]).map(x=>x.slice(1,-1)),
  ...receiptGrantBlocks.flatMap(block=>[...block.matchAll(/public\.(dnd_[A-Za-z0-9_]+)\s*\(/g)].map(x=>x[1]))
]);
const clientAllowBlock=inlineSource.match(/const S02_ALLOWED_LEGACY_DND_RPCS=new Set\(\[([\s\S]*?)\]\);/);
const clientLegacyAllow=new Set((clientAllowBlock?.[1]||'').match(/'dnd_[A-Za-z0-9_]+'/g)?.map(x=>x.slice(1,-1))||[]);
if(!identityGrantBlock||!clientAllowBlock){
  console.error('Could not locate the server or client legacy RPC allowlist.');
  failed++;
}
const sortedSql=[...sqlLegacyAllow].sort();
const sortedClient=[...clientLegacyAllow].sort();
if(JSON.stringify(sortedSql)!==JSON.stringify(sortedClient)){
  console.error('Client legacy RPC allowlist differs from server SQL grants',{
    missingOnClient:sortedSql.filter(x=>!clientLegacyAllow.has(x)),
    notGrantedBySQL:sortedClient.filter(x=>!sqlLegacyAllow.has(x))
  });
  failed++;
}
const embedStart=h.indexOf('  // S-02. This code runs inside the standalone A16.35 application closure.');
const embedEnd=h.indexOf('  async function rpc(name,args,options={})',embedStart);
const embedded=embedStart>=0&&embedEnd>embedStart?h.slice(embedStart,embedEnd).trimEnd():'';
if(!embedded||embedded!==inlineSource){console.error('Standalone HTML S-02 block is out of sync with inline.js');failed++;}
const contextStart=h.indexOf('function compactNarrativeContextV1(');
const contextEnd=h.indexOf('function formatNarrativeContextV1(',contextStart);
const compactContextSource=contextStart>=0&&contextEnd>contextStart?h.slice(contextStart,contextEnd):'';
if(!compactContextSource.includes("delete npcForHandoff['unaware_'+'fact_refs']")){
  console.error('Blind NPC handoff must strip unknown fact references before serialization.');
  failed++;
}
const sceneStart=h.indexOf('function renderCurrentStorySceneBanner()');
const sceneEnd=h.indexOf('function getStoryChapterStarts()',sceneStart+32);
const sceneBody=sceneStart>=0&&sceneEnd>sceneStart?h.slice(sceneStart,sceneEnd):'';
if(!sceneBody.includes('const memory=normalizeGmMemory(roomMemoryForUI(room))')){console.error('Scene banner must use scoped, visibility-filtered room memory');failed++;}
if(!fixture.includes('create or replace function public.dnd_get_gm_memory_v1')){console.error('S-01 GM memory read RPC is missing from the auth fixture');failed++;}
for(const m of h.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script\s*>/gi)){
  if(/\bsrc=|type=["'](?:application\/json|module)/i.test(m[1]))continue;
  count++;
  try{new vm.Script(m[2],{filename:'inline-'+count+'.js'});}
  catch(e){console.error(e.message);failed++;}
}
for(const marker of ['s02_gm_visibility_content','s02-visibility-load','s02-world-publish','s02-publish','Sohbet ve anlatı','S02_ALLOWED_LEGACY_DND_RPCS','Bu eski RPC S-02 güvenlik geçişinde kapalı']){
  if(!h.includes(marker)){console.error('Missing publication UI marker:',marker);failed++;}
}
for(const marker of ['ANLATI DAYANAKLARI (GM iç tutarlılık notu','ANLATI DENETİMİ: Bu iç kayıtlar','NPC\'nin bilgi durumunu diyalog konusu yapma','narrativeContext?compactNarrativeContextV1(narrativeContext,260,8)','copyGMStartPacketBlindTest','copyGMStartPacketBlindTest()','payload.latest_gm_narrative=\'\'','payload.latest_journal_chapter=null','fitGMStartPacketBudgetV1(payload,\'\')','suppressGMArchiveForNextPacketV1','const suppressArchive=suppressGMArchiveForNextPacketV1','const archive=suppressArchive?\'\'']){
  if(!h.includes(marker)){console.error('Missing silent NPC knowledge rule:',marker);failed++;}
}
for(const forbidden of ['BİLMEDİKLERİ','GİZLİ_GÜNDEM','NPC bilgi sınırı','BİLGİ SINIRI:','context_limits']){
  if(h.includes(forbidden)){console.error('Legacy NPC knowledge prompt wording remains:',forbidden);failed++;}
}
console.log('Server legacy RPCs:',sortedSql.length,'Client legacy RPCs:',sortedClient.length);
console.log('Inline scripts:',count,'syntax errors:',failed);
if(failed)process.exitCode=1;
