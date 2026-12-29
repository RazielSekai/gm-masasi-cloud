// İlk üç yeni mekân için gerçek motor çıktısı üretir.
// Çalıştırma: node gm_scene/araclar/generate_first_three_previews.js
const fs=require('fs');
const path=require('path');
const E=require('../gm_scene_engine.js');
const OUT=path.join(__dirname,'..','onizleme','ilk-uc-mekan');
fs.mkdirSync(OUT,{recursive:true});
const CASES=[
 {type:'koy',seed:'KASABA-001',name:'Köy-Kasaba'},
 {type:'mahalle',seed:'DORTYOL-001',name:'Sehir-Mahallesi'},
 {type:'pazar',seed:'CARSI-001',name:'Pazar-Carsi'}
];
for(const item of CASES){
 const scene=E.generateScene({type:item.type,seed:item.seed,width:48,height:32});
 const stem=item.type+'_'+item.seed;
 const full=E.renderToString(scene,{zoom:false});
 const detail=E.renderToString(scene,{zoom:true});
 fs.writeFileSync(path.join(OUT,stem+'_tam.svg'),full,'utf8');
 fs.writeFileSync(path.join(OUT,stem+'_detay.svg'),detail,'utf8');
 fs.writeFileSync(path.join(OUT,stem+'.json'),E.serializeScene(scene),'utf8');
 console.log(item.type+': '+full.length+' chars full; '+detail.length+' chars detail');
}
