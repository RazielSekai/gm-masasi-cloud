const fs=require('node:fs'),vm=require('node:vm');
const h=fs.readFileSync('outputs/GM_Masasi_A16_35_0_S02.html','utf8');
let count=0,failed=0;
for(const m of h.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script\s*>/gi)){
  if(/\bsrc=|type=["'](?:application\/json|module)/i.test(m[1]))continue;
  count++;
  try{new vm.Script(m[2],{filename:'inline-'+count+'.js'});}
  catch(e){console.error(e.message);failed++;}
}
console.log('Inline scripts:',count,'syntax errors:',failed);
if(failed)process.exitCode=1;
