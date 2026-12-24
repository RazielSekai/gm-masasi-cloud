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

const personalityStart=h.indexOf('function validateNpcPersonalityProfileV1(');
const personalityEnd=h.indexOf('function applyGMMemoryPatch(',personalityStart);
if(personalityStart<0||personalityEnd<=personalityStart){
  console.error('NPC personality validator is missing or not placed before the V4 memory merge.');
  failed++;
}else{
  try{
    const personalitySandbox=vm.createContext({});
    vm.runInContext(h.slice(personalityStart,personalityEnd),personalitySandbox,{timeout:1000});
    const sampleProfile=vm.runInContext(`({
      version:1,npc_id:'npc:watcher',status:'provisional',
      temperament:['calculating','proud'],moral_style:['self_serving'],
      social_strategy:['transactional','manipulative'],conflict_response:['bargain','deceive'],
      deception_tendency:'habitual',empathy_scope:'narrow',
      primary_drive:'Denetimi ve kazancı elinde tutmak',secondary_drive:'Zayıf görünmemek',
      fears:['Denetimi kaybetmek'],vulnerabilities:['Kibir'],
      boundaries:['Kendi hayatını küçük bir kazanç için riske atmaz'],
      voice:{register:'Resmî ve küçümseyici',rhythm:'Kısa ve ölçülü'},
      confidence:'medium',
      evidence:{observed:['Gelenleri uzun süre süzdü.'],inferred:['Statüye önem veriyor.'],unknown:['Servetinin kaynağı bilinmiyor.']},
      revision:1
    })`,personalitySandbox);
    personalitySandbox.sampleProfile=sampleProfile;
    const valid=personalitySandbox.validateNpcPersonalityProfileV1(sampleProfile,'npc:watcher');
    if(!valid){console.error('Valid NPC personality profile was rejected.');failed++;}
    const stored=personalitySandbox.mergeNpcPersonalityProfileV1(undefined,sampleProfile,'npc:watcher');
    const same=personalitySandbox.mergeNpcPersonalityProfileV1(stored,sampleProfile,'npc:watcher');
    if(JSON.stringify(same)!==JSON.stringify(stored)){console.error('An unchanged NPC personality profile did not remain stable.');failed++;}
    const oneEventRevision=vm.runInContext(`({...sampleProfile,revision:2,primary_drive:'Daha fazla servet',evidence:{...sampleProfile.evidence,observed:['Yalnızca bir yeni olay']}})`,personalitySandbox);
    let oneEventBlocked=false;
    try{personalitySandbox.mergeNpcPersonalityProfileV1(stored,oneEventRevision,'npc:watcher');}
    catch(error){oneEventBlocked=String(error.message).includes('iki yeni gözlemlenmiş');}
    if(!oneEventBlocked){console.error('An NPC personality revision was accepted with fewer than two new observations.');failed++;}
    const approvedRevision=vm.runInContext(`({...sampleProfile,status:'established',revision:2,temperament:['calculating','resentful'],evidence:{...sampleProfile.evidence,observed:['İlk yeni ve tutarlı olay','İkinci yeni ve tutarlı olay']}})`,personalitySandbox);
    personalitySandbox.approvedRevision=approvedRevision;
    const revised=personalitySandbox.mergeNpcPersonalityProfileV1(stored,approvedRevision,'npc:watcher');
    if(revised.revision!==2||revised.status!=='established'||!revised.temperament.includes('resentful')){console.error('An evidence-gated NPC personality revision was not accepted.');failed++;}
    const rollback=vm.runInContext(`({...approvedRevision,status:'provisional',revision:3,temperament:['calculating','cold'],evidence:{...approvedRevision.evidence,observed:['Üçüncü yeni olay','Dördüncü yeni olay']}})`,personalitySandbox);
    let rollbackBlocked=false;
    try{personalitySandbox.mergeNpcPersonalityProfileV1(revised,rollback,'npc:watcher');}
    catch(error){rollbackBlocked=String(error.message).includes('provisional durumuna');}
    if(!rollbackBlocked){console.error('An established NPC personality profile was allowed to regress to provisional.');failed++;}
    personalitySandbox.compactText=(value,max)=>String(value??'').slice(0,max);
    personalitySandbox.snapshot={players:[]};
    const formatStart=h.indexOf('function formatNarrativeContextV1(');
    const ultraStart=h.indexOf('function compactNarrativeContextUltraV1(',formatStart);
    const ultraEnd=h.indexOf('function compactArchiveSectionV1(',ultraStart);
    if(formatStart<0||ultraStart<=formatStart||ultraEnd<=ultraStart){
      console.error('S-02 NPC profile context formatters are missing.');
      failed++;
    }else{
      vm.runInContext(h.slice(formatStart,ultraStart),personalitySandbox,{timeout:1000});
      vm.runInContext(h.slice(ultraStart,ultraEnd),personalitySandbox,{timeout:1000});
      const npcContext=vm.runInContext(`({
        session:{q_streak:0,tension:0},
        npc_context:[{
          npc_id:'npc:watcher',name:'Gözcü',
          profile:{summary:'Kervan gözcüsü',memory_profile:{personality_profile_v1:sampleProfile,role:'Gözcü'}},
          current_state:{status:'Han kapısında',in_scene:true,facts:['Kervan parasını peşin istedi.']}
        }]
      })`,personalitySandbox);
      const formatted=personalitySandbox.formatNarrativeContextV1(npcContext);
      if(!formatted.includes('NPC ŞAHSİYET PROFİLİ V1')||!formatted.includes('AHLAKİ YÖNELİM self_serving')||!formatted.includes('ANA GÜDÜ Denetimi ve kazancı elinde tutmak')){
        console.error('Normal S-02 narrative context omitted structured NPC personality fields.');
        failed++;
      }
      const ultra=personalitySandbox.compactNarrativeContextUltraV1(npcContext);
      const ultraProfile=ultra.npc_context?.[0]?.profile?.memory_profile?.personality_profile_v1;
      if(!ultraProfile||ultraProfile.npc_id!=='npc:watcher'||!ultraProfile.moral_style.includes('self_serving')){
        console.error('Ultra-compacted S-02 context dropped the NPC personality profile.');
        failed++;
      }
    }
    const wrongId=vm.runInContext(`({...sampleProfile,npc_id:'npc:another-person'})`,personalitySandbox);
    if(personalitySandbox.validateNpcPersonalityProfileV1(wrongId,'npc:watcher')!==null){console.error('NPC personality profile accepted a mismatched npc_id.');failed++;}
    const badEnum=vm.runInContext(`({...sampleProfile,temperament:['nice']})`,personalitySandbox);
    if(personalitySandbox.validateNpcPersonalityProfileV1(badEnum,'npc:watcher')!==null){console.error('NPC personality profile accepted an unsupported enum.');failed++;}
  }catch(error){console.error('NPC personality profile checks failed:',error.stack||error);failed++;}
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
for(const marker of ['validateNpcPersonalityProfileV1','mergeNpcPersonalityProfileV1','NPC ŞAHSİYET PROFİLİ V1 —','NPC DAVRANIŞ MOTORU V1:','compactPersonality','s02_gm_visibility_content','s02-visibility-load','s02-world-publish','s02-publish','Sohbet ve anlatı','S02_ALLOWED_LEGACY_DND_RPCS','Bu eski RPC S-02 güvenlik geçişinde kapalı','personality_profile_v1','NPC ŞAHSİYET MOTORU','moral_style','conflict_response']){
  if(!h.includes(marker)){console.error('Missing publication UI marker:',marker);failed++;}
}
console.log('Server legacy RPCs:',sortedSql.length,'Client legacy RPCs:',sortedClient.length);
console.log('Inline scripts:',count,'syntax errors:',failed);
if(failed)process.exitCode=1;
