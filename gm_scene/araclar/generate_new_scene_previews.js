// Yeni sahne ailelerinin gerçek Sahne Motoru SVG ve JSON önizlemelerini üretir.
// Çalıştırma: node gm_scene/araclar/generate_new_scene_previews.js
const fs=require('fs');
const path=require('path');
const E=require('../gm_scene_engine.js');
const OUT=path.join(__dirname,'..','onizleme','yeni-sahne-turleri');
fs.mkdirSync(OUT,{recursive:true});
const CASES=[
 {type:'tapinak',seed:'ONIZLEME-2026',name:'Tapinak'},
 {type:'demirci',seed:'ONIZLEME-2026',name:'Demirci-Atolyesi'},
 {type:'mezarlik',seed:'ONIZLEME-2026',name:'Mezarlik'},
 {type:'liman',seed:'ONIZLEME-2026',name:'Liman-Rihtim'}
];
for(const item of CASES){
 const scene=E.generateScene({type:item.type,seed:item.seed,width:40,height:28});
 const full=E.renderToString(scene,{zoom:false});
 const detail=E.renderToString(scene,{zoom:true});
 fs.writeFileSync(path.join(OUT,item.type+'_tam.svg'),full,'utf8');
 fs.writeFileSync(path.join(OUT,item.type+'_detay.svg'),detail,'utf8');
 fs.writeFileSync(path.join(OUT,item.type+'.json'),E.serializeScene(scene),'utf8');
 console.log(item.type+': '+full.length+' chars full; '+detail.length+' chars detail');
}
