const E=require('/mnt/user-data/outputs/gm_scene/gm_scene_engine.js'),O=require('/mnt/user-data/outputs/gm_scene/eski/gm_scene_engine_v1.0.0.js'),fs=require('fs');
const S=[['orman','BEOWYN-SOUTH-001',[3,13]],['magara','DAHAKA-001',null],['han','NERIS-001',[8,22]],['zindan','DAHAKA-001',null]];
const D='/mnt/user-data/outputs/gm_scene/onizleme/';
for(const [t,sd,p0] of S){
 const mk=L=>{const sc=L.generateScene({type:t,seed:sd});let p=p0;if(!p){const r=sc.geometry.rooms[0];p=t==='magara'?[Math.round(r.x),Math.round(r.y)]:[r.x+1,r.y+1]}
  L.addEntity(sc,{kind:'pc',name:'Raziel',x:p[0],y:p[1]});L.addEntity(sc,{kind:'ally',name:'Neris',x:p[0]+1,y:p[1]});L.addEntity(sc,{kind:'enemy',name:'Goblin',x:p[0]+3,y:p[1]-1});L.addEntity(sc,{kind:'object',type:'chest',name:'Sandık',x:p[0]+2,y:p[1]+2});return sc};
 const n=mk(E),o=mk(O);
 fs.writeFileSync(D+t+'_'+sd+'.svg',E.renderToString(n,{zoom:true}));fs.writeFileSync('/tmp/old_'+t+'.svg',O.renderToString(o));fs.writeFileSync('/tmp/new_'+t+'.svg',E.renderToString(n,{zoom:false}));
 if(t==='han')fs.writeFileSync('/mnt/user-data/outputs/gm_scene/ornek_sahne_han_NERIS-001.json',E.serializeScene(n))}
