const fs=require('node:fs'),vm=require('node:vm');
const h=fs.readFileSync(require('node:path').join(__dirname,'GM_Masasi_A16_35_0_S02.html'),'utf8');
let count=0,failed=0;
for(const m of h.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script\s*>/gi)){
  if(/\bsrc=|type=["'](?:application\/json|module)/i.test(m[1]))continue;
  count++;
  try{new vm.Script(m[2],{filename:'inline-'+count+'.js'});}
  catch(e){console.error(e.message);failed++;}
}
for(const marker of ['s02_gm_visibility_content','s02-visibility-load','s02-world-publish','s02-publish','Sohbet ve anlatı','S02_ALLOWED_LEGACY_DND_RPCS','Bu eski RPC S-02 güvenlik geçişinde kapalı']){if(!h.includes(marker)){console.error('Missing publication UI marker:',marker);failed++;}}
console.log('Inline scripts:',count,'syntax errors:',failed);
if(failed)process.exitCode=1;
