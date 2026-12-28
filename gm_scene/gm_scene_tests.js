// Çalıştır: node gm_scene_tests.js
const E=require('./gm_scene_engine.js'),A=require('assert');const R=[];const T=(n,f)=>{try{const x=f();R.push(['GEÇTİ',n,x||''])}catch(e){R.push(['KALDI',n,e.message])}};
const TY=Object.keys(E.TYPES),G=(t,s,o)=>E.generateScene(Object.assign({type:t,seed:s},o)),J=x=>JSON.stringify(x);
T('1. Aynı tür+seed iki kez aynı sahne (JSON ve SVG)',()=>{for(const t of TY){const a=G(t,'DAHAKA-001'),b=G(t,'DAHAKA-001');A.strictEqual(J(a),J(b));A.strictEqual(E.renderToString(a),E.renderToString(b))}return'4 tür × 2 üretim özdeş'});
T('2. On farklı seed on farklı sahne',()=>{const S=['DAHAKA-001','NERIS-001','BEOWYN-SOUTH-001','A','B','C','KARA-ORMAN-7','GOLGE-9','SIS-12','TAS-3'];for(const t of TY){const h=new Set(S.map(s=>J(G(t,s).geometry)));A.strictEqual(h.size,10,t+' tekrar içeriyor')}return'4 tür × 10 seed = 40 benzersiz geometri'});
T('3. Dört mekân mimari olarak farklı',()=>{const k=TY.map(t=>Object.keys(G(t,'X-1').geometry).sort().join());A.strictEqual(new Set(k).size,4);const f=G('orman','X-1').geometry,c=G('magara','X-1').geometry,h=G('han','X-1').geometry,d=G('zindan','X-1').geometry;
 A.ok(f.trees.length>60&&!f.grid&&!f.walls);A.ok(c.grid&&!c.doors&&c.crystals.length>0&&c.stalagmites.length>0);A.ok(h.walls.length>5&&h.tables.length>=3&&h.fireplace);A.ok(d.rooms.length>=4&&d.doors.length>=3&&d.altar&&d.chests.length>=3);
 const ratio=g=>g.grid.join('').split('').filter(x=>x!=='#').length/g.grid.join('').length;A.ok(ratio(c)<.45&&ratio(d)<.45);
 const z=new Set(TY.map(t=>J(G(t,'AYNI-SEED').geometry)));A.strictEqual(z.size,4);return'anahtarlar, nesne türleri ve aynı seed çıktıları farklı'});
T('4. JSON kaydet / geri yükle (varlıklarla)',()=>{for(const t of TY){const s=G(t,'DAHAKA-001');E.addEntity(s,{kind:'pc',name:'Raziel',x:5,y:6});E.addEntity(s,{kind:'enemy',name:'Goblin',x:9,y:9});E.addEntity(s,{kind:'object',type:'altar',name:'Sunak',x:12,y:3});E.moveEntity(s,'e-1',{x:7,y:8});const r=E.deserializeScene(E.serializeScene(s));A.deepStrictEqual(r,s);A.strictEqual(E.renderToString(r),E.renderToString(s))}return'4 tür birebir geri geldi'});
T('5. Ekle / taşı / sil / yeniden adlandır',()=>{const s=G('han','N-1'),a=E.addEntity(s,{kind:'ally',name:'Neris',x:3,y:3});E.moveEntity(s,a.id,{x:10,y:11});A.deepStrictEqual([s.entities[0].x,s.entities[0].y],[10,11]);E.renameEntity(s,a.id,'Neris Han');A.strictEqual(s.entities[0].name,'Neris Han');E.removeEntity(s,a.id);A.strictEqual(s.entities.length,0);A.throws(()=>E.removeEntity(s,'yok'));A.throws(()=>E.addEntity(s,{kind:'pc',id:'a',x:1,y:1,name:'1'})&&E.addEntity(s,{kind:'pc',id:'a',x:1,y:1,name:'2'}));return'tamam'});
T('6. Harita dışına çıkış engelleniyor',()=>{const s=G('orman','B-1'),e=E.addEntity(s,{kind:'pc',name:'X',x:-50,y:999});A.deepStrictEqual([e.x,e.y],[0,s.height-1]);E.moveEntity(s,e.id,{x:1e6,y:-1e6});A.deepStrictEqual([e.x,e.y],[s.width-1,0]);A.throws(()=>E.moveEntity(s,e.id,{x:NaN,y:1}));A.throws(()=>E.addEntity(s,{kind:'pc',name:'Y',x:Infinity,y:1}));return'sınırlar sıkıştırıldı, NaN/Infinity reddedildi'});
T('7. Hatalı JSON güvenle reddediliyor',()=>{const ok=E.serializeScene(G('zindan','Z-1')),o=JSON.parse(ok),bads=['', '{', 'null','[]','{"schemaVersion":99}',J({...o,type:'uzay'}),J({...o,seed:''}),J({...o,width:5}),J({...o,geometry:{}}),J({...o,geometry:{...o.geometry,grid:['###']}}),J({...o,entities:[{id:'a b',kind:'pc',x:1,y:1}]}),J({...o,entities:[{id:'a',kind:'ejder',x:1,y:1}]}),J({...o,entities:[{id:'a',kind:'pc',x:'1',y:1}]}),J({...o,entities:[{id:'a',kind:'pc',x:1,y:1,avatar:'javascript:alert(1)'}]}),J({...o,geometry:{...o.geometry,chests:[{x:1,y:'<script>'}]}}),J({...o,entities:[{id:'a',kind:'pc',x:1,y:1},{id:'a',kind:'pc',x:2,y:2}]})];
 bads.forEach((b,i)=>A.throws(()=>E.deserializeScene(b),/Geçersiz sahne dosyası/,'kötü örnek '+i+' kabul edildi'));A.throws(()=>E.deserializeScene(42));
 const s=G('han','S-1');E.addEntity(s,{kind:'pc',name:'<img src=x onerror=alert(1)>"&',x:2,y:2});const svg=E.renderToString(s);A.ok(!/<img/i.test(svg)&&svg.includes('&lt;img'));return bads.length+' bozuk girdi reddedildi, kullanıcı metni SVG\'de kaçışlı'});
T('8. Yirmi sahne performansı',()=>{const t0=Date.now();let n=0;for(let i=0;i<20;i++){const s=G(TY[i%4],'PERF-'+i);n+=E.renderToString(s).length}const ms=Date.now()-t0;A.ok(ms<3000);return`20 sahne üretim+SVG: ${ms} ms (toplam ${Math.round(n/1024)} KB)`});
T('11. Kimlikler korunuyor, sayaç devam ediyor',()=>{const s=G('magara','K-1');E.addEntity(s,{kind:'pc',name:'A',x:1,y:1});E.addEntity(s,{kind:'npc'==='x'?'':'neutral',name:'B',x:2,y:2});const r=E.deserializeScene(E.serializeScene(s));A.deepStrictEqual(r.entities.map(e=>e.id),['e-1','e-2']);A.strictEqual(E.addEntity(r,{kind:'enemy',name:'C',x:3,y:3}).id,'e-3');return'e-1,e-2 korundu; yeni varlık e-3'});
T('12. Her tür ayrı üretim mantığı kullanıyor',()=>{const src=require('fs').readFileSync(__dirname+'/gm_scene_engine.js','utf8');for(const f of['genForest','genCave','genInn','genDungeon'])A.ok(new RegExp('function '+f+'\\(').test(src));A.ok(/GEN=\{orman:genForest,magara:genCave,han:genInn,zindan:genDungeon\}/.test(src));return'4 ayrı üretici fonksiyon, ortak yalnızca RNG'});
T('Ek. Math.random kullanılmıyor (motor)',()=>{A.ok(!/Math\.random/.test(require('fs').readFileSync(__dirname+'/gm_scene_engine.js','utf8')))});
const O=require('./eski/gm_scene_engine_v1.0.0.js'),CP=require('child_process'),SEEDS=['DAHAKA-001','NERIS-001','BEOWYN-SOUTH-001','A','B','C','KARA-ORMAN-7','GOLGE-9','SIS-12','TAS-3'];
T('13. Ana yerleşim v1.0.0 ile birebir aynı (4 tür × 10 seed)',()=>{for(const t of TY)for(const sd of SEEDS)A.strictEqual(J(G(t,sd)),J(O.generateScene({type:t,seed:sd})),t+' '+sd+' yerleşimi değişti');return'40/40 sahne: geometri, kimlik ve JSON alanları özdeş'});
T('14. v1.0.0 ile kaydedilmiş JSON yeni motorda açılıyor',()=>{for(const t of TY){const o=O.generateScene({type:t,seed:'ESKI-1'});O.addEntity(o,{kind:'pc',name:'Raziel',x:4,y:5});O.addEntity(o,{kind:'object',type:'barrel',name:'Fıçı',x:7,y:8});const n=E.deserializeScene(O.serializeScene(o));A.deepStrictEqual(n,o);A.ok(E.renderToString(n).length>1000)}return'4 tür: eski JSON aynen yüklendi ve çizildi'});
T('15. Detay çizimi deterministik (aynı süreç ve ayrı süreç)',()=>{const h=x=>require('crypto').createHash('sha1').update(x).digest('hex');const here=TY.map(t=>h(E.renderToString(G(t,'DAHAKA-001'),{zoom:true}))),again=TY.map(t=>h(E.renderToString(G(t,'DAHAKA-001'),{zoom:true})));A.deepStrictEqual(here,again);
 const out=CP.execFileSync('node',['-e',"const E=require('./gm_scene_engine.js'),c=require('crypto');console.log(JSON.stringify(['orman','magara','han','zindan'].map(t=>c.createHash('sha1').update(E.renderToString(E.generateScene({type:t,seed:'DAHAKA-001'}),{zoom:true})).digest('hex'))))"],{cwd:__dirname}).toString();A.deepStrictEqual(JSON.parse(out),here);return'4 tür × (2 çağrı + 1 ayrı süreç) aynı SVG özeti'});
T('16. Ayrıntı artışı ölçülebilir (eleman, çizim verisi, renk)',()=>{const cnt=s=>(s.match(/<[a-z]/gi)||[]).length,col=s=>new Set((s.match(/#[0-9a-f]{6}|#[0-9a-f]{3}\b|hsl\([^)]*\)/gi)||[]).map(x=>x.toLowerCase())).size,rows=[];
 for(const t of TY){const a=O.renderToString(O.generateScene({type:t,seed:'DAHAKA-001'})),b=E.renderToString(G(t,'DAHAKA-001'),{zoom:true});A.ok(cnt(b)>=1.5*cnt(a),t+' eleman artışı yetersiz');A.ok(b.length>=3*a.length,t+' çizim verisi artışı yetersiz');A.ok(col(b)>=1.5*col(a),t+' renk çeşitliliği yetersiz');rows.push(`${t}: eleman ${cnt(a)}→${cnt(b)}, çizim verisi ${Math.round(a.length/1024)}→${Math.round(b.length/1024)} KB, renk ${col(a)}→${col(b)}`)}return rows.join(' | ')});
T('17. Detay katmanı geometriyi ve varlıkları değiştirmiyor',()=>{for(const t of TY){const s=G(t,'X-9');E.addEntity(s,{kind:'pc',name:'A',x:3,y:3});const before=J(s);E.renderToString(s,{zoom:true});E.renderToString(s,{zoom:false});A.strictEqual(J(s),before)}return'çizim sahne verisini değiştirmedi'});
T('18. Performans: 20 sahne, SVG boyutları',()=>{const t0=Date.now();let mx=0,sz={};for(let i=0;i<20;i++){const t=TY[i%4],s=G(t,'PERF-'+i),svg=E.renderToString(s,{zoom:true});mx=Math.max(mx,svg.length);sz[t]=Math.max(sz[t]||0,svg.length)}const ms=Date.now()-t0;A.ok(ms<8000&&mx<1.2e6);return`${ms} ms; en büyük SVG (KB): `+TY.map(t=>t+' '+Math.round(sz[t]/1024)).join(', ')});
T('19. Yakınlaştırma katmanı ve tıklanabilirlik yapısı',()=>{for(const t of TY){const a=E.renderToString(G(t,'L-1')),b=E.renderToString(G(t,'L-1'),{zoom:true});A.ok(!/<svg[^>]*class="zoom"/.test(a)&&/<svg[^>]*class="zoom"/.test(b));A.ok(/class="fine"/.test(b));const i=b.indexOf('<g pointer-events="none">'),j=b.indexOf('<g id="entities">');A.ok(i>0&&j>i)}return'zoom sınıfı, .fine katmanı ve pointer-events="none" sahne grubu var'});
T('20. Savaşçı bağlantıları JSON içinde korunur ve güvenle kaldırılır',()=>{
 const scene=G('han','ACTOR-BIND-1'),pc=E.addEntity(scene,{kind:'pc',name:'Raziel',x:4,y:5});
 const npc=E.addEntity(scene,{kind:'enemy',name:'Goblin',x:8,y:9});
 const encounter='30000000-0000-4000-8000-000000000001';
 const player='20000000-0000-4000-8000-000000000001',enemy='npc:goblin-scout';
 E.bindEntity(scene,pc.id,player,encounter);E.bindEntity(scene,npc.id,enemy,encounter);
 A.strictEqual(scene.meta.combatEncounterId,encounter);
 const roundTrip=E.deserializeScene(E.serializeScene(scene));
 A.deepStrictEqual(roundTrip.entities.map(e=>e.actorId),[player,enemy]);
 A.strictEqual(roundTrip.meta.combatEncounterId,encounter);
 A.throws(()=>E.bindEntity(scene,npc.id,player,encounter),/zaten haritada bağlı/);
 E.bindEntity(scene,pc.id,'',encounter);
 A.strictEqual(scene.entities[0].actorId,undefined);
 A.strictEqual(scene.meta.combatEncounterId,encounter);
 E.bindEntity(scene,npc.id,'',encounter);
 A.strictEqual(scene.meta.combatEncounterId,undefined);
 return'oyuncu/NPC actorId korunur; tekil bağ ve temizleme doğrulandı'
});
T('21. Nesneye savaşçı bağlanamaz; bozuk bağlantılar JSON yüklemesinde reddedilir',()=>{
 const scene=G('han','ACTOR-BIND-2'),obj=E.addEntity(scene,{kind:'object',type:'chest',name:'Sandık',x:4,y:5});
 A.throws(()=>E.bindEntity(scene,obj.id,'npc:goblin-scout','30000000-0000-4000-8000-000000000002'),/Nesne savaşçıya bağlanamaz/);
 const base=E.generateScene({type:'han',seed:'ACTOR-BIND-3'});
 const a=E.addEntity(base,{kind:'pc',name:'A',x:4,y:5});
 const b=E.addEntity(base,{kind:'pc',name:'B',x:5,y:5});
 E.bindEntity(base,a.id,'20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000003');
 const raw=JSON.parse(E.serializeScene(base));raw.entities.find(x=>x.id===b.id).actorId=a.actorId;
 A.throws(()=>E.deserializeScene(JSON.stringify(raw)),/birden fazla harita varlığına bağlanmış/);
 return'nesne bağlama ve yinelenen savaşçı tokenı reddedildi'
});
for(const r of R)console.log(r[0].padEnd(6),r[1],r[2]?'→ '+r[2]:'');console.log('\nSonuç:',R.filter(r=>r[0]==='GEÇTİ').length+'/'+R.length,'geçti');process.exit(R.some(r=>r[0]==='KALDI')?1:0);
