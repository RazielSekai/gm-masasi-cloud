// İlk beş sahne ailesinin 1.6.1 sürümünden üçer gerçek örnek üretir.
// Çalıştırma: node gm_scene/araclar/generate_first_three_previews.js
'use strict';
const fs=require('fs');
const path=require('path');
const E=require('../gm_scene_engine.js');
const OUT=path.join(__dirname,'..','onizleme','ilk-bes-mekan');
const CASES=[
 {type:'orman',label:'Orman'},
 {type:'magara',label:'Mağara'},
 {type:'han',label:'Han'},
 {type:'zindan',label:'Zindan'},
 {type:'koy',label:'Köy / Kasaba'}
];
if(E.version!=='1.6.1')throw new Error('GMSceneEngine 1.6.1 bekleniyor; bulundu: '+E.version);
fs.rmSync(OUT,{recursive:true,force:true});
fs.mkdirSync(OUT,{recursive:true});
const all=[],sections=[];
for(let i=0;i<CASES.length;i++){
 const item=CASES[i],cards=[];
 for(let n=1;n<=3;n++){
  const seed='GMMS-FIRST-FIVE-16-'+item.type.toUpperCase()+'-'+String(n).padStart(2,'0');
  const scene=E.generateScene({type:item.type,seed,width:48,height:32,settings:{grid:true,labels:true,vignette:true}});
  const full=E.renderToString(scene,{zoom:false}),detail=E.renderToString(scene,{zoom:true});
  const stem=String(i+1).padStart(2,'0')+'-'+item.type+'-'+String(n).padStart(2,'0');
  const files={full:stem+'-tam.svg',detail:stem+'-detay.svg',json:stem+'.json'};
  if(!full.startsWith('<svg')||full.length<1000||!detail.startsWith('<svg')||detail.length<1000)throw new Error('SVG üretim hatası: '+item.type+' '+n);
  fs.writeFileSync(path.join(OUT,files.full),full,'utf8');
  fs.writeFileSync(path.join(OUT,files.detail),detail,'utf8');
  fs.writeFileSync(path.join(OUT,files.json),E.serializeScene(scene),'utf8');
  all.push({number:i+1,type:item.type,label:item.label,variant:n,seed,width:scene.width,height:scene.height,generatorVersion:E.version,files});
  cards.push('<article><h3>Örnek '+n+'</h3><p>Seed: '+seed+'</p><a href="'+files.full+'"><img src="'+files.full+'" alt="'+item.label+' tam harita"></a><p><a href="'+files.detail+'">Detay SVG</a> · <a href="'+files.json+'">Sahne JSON</a></p></article>');
 }
 sections.push('<section><h2>'+(i+1)+'. '+item.label+'</h2><div class="cards">'+cards.join('')+'</div></section>');
}
fs.writeFileSync(path.join(OUT,'manifest.json'),JSON.stringify({engine:'GMSceneEngine',version:E.version,families:CASES.length,samplesPerFamily:3,totalSamples:all.length,canvas:{width:48,height:32},samples:all},null,2),'utf8');
const html='<!doctype html><html lang="tr"><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>İlk 5 Mekân · Harita Motoru 1.6.1</title><style>body{margin:0;padding:24px;background:#15171b;color:#eee;font:15px system-ui}h1{color:#e5c2ad}section{margin:30px 0}h2{border-bottom:1px solid #62514c;padding-bottom:8px}.cards{display:grid;grid-template-columns:repeat(auto-fit,minmax(280px,1fr));gap:16px}article{background:#24272c;padding:12px;border-radius:12px}img{width:100%;height:260px;object-fit:contain;background:#111}a{color:#e0a989}p{overflow-wrap:anywhere}</style><h1>İlk Beş Mekân · Harita Motoru 1.6.1</h1><p>5 aile × 3 örnek = 15 yeni harita. Haritalar 48 × 32 boyutlarında ve üç farklı sabit seed ile üretildi. Tam harita, detay SVG ve JSON dosyaları bağımsızdır.</p>'+sections.join('')+'</html>';
fs.writeFileSync(path.join(OUT,'index.html'),html,'utf8');
fs.writeFileSync(path.join(OUT,'README.md'),'# İlk Beş Mekân — Harita Motoru 1.6.1\n\n5 aile × 3 örnek = 15 sahne. Her sahne için tam SVG, yakın plan SVG ve JSON kaydı vardır. Galeri: index.html. Seed/varlık eşlemesi: manifest.json.\n','utf8');
console.log(JSON.stringify({engine:E.version,families:CASES.length,samples:all.length,output:OUT},null,2));
