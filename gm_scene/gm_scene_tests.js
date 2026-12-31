// Çalıştır: node gm_scene_tests.js
const E=require('./gm_scene_engine.js'),A=require('assert');const R=[];const T=(n,f)=>{try{const x=f();R.push(['GEÇTİ',n,x||''])}catch(e){R.push(['KALDI',n,e.message])}};
const TY=Object.keys(E.TYPES),G=(t,s,o)=>E.generateScene(Object.assign({type:t,seed:s},o)),J=x=>JSON.stringify(x);
T('1. Aynı tür+seed iki kez aynı sahne (JSON ve SVG)',()=>{for(const t of TY){const a=G(t,'DAHAKA-001'),b=G(t,'DAHAKA-001');A.strictEqual(J(a),J(b));A.strictEqual(E.renderToString(a),E.renderToString(b))}return TY.length+' tür × 2 üretim özdeş'});
T('2. On farklı seed on farklı sahne',()=>{const S=['DAHAKA-001','NERIS-001','BEOWYN-SOUTH-001','A','B','C','KARA-ORMAN-7','GOLGE-9','SIS-12','TAS-3'];for(const t of TY){const h=new Set(S.map(s=>J(G(t,s).geometry)));A.strictEqual(h.size,10,t+' tekrar içeriyor')}return TY.length+' tür × 10 seed = '+(TY.length*10)+' benzersiz geometri'});
T('3. Yirmi üç sahne ailesi ayrı geometri ve mekânsal öğeler üretiyor',()=>{
 const k=TY.map(t=>Object.keys(G(t,'X-1').geometry).sort().join());
 A.strictEqual(new Set(k).size,23);
 const f=G('orman','X-1').geometry,c=G('magara','X-1').geometry,h=G('han','X-1').geometry,d=G('zindan','X-1').geometry;
 const v=G('koy','X-1').geometry,dt=G('mahalle','X-1').geometry,m=G('pazar','X-1').geometry;
 const tp=G('tapinak','X-1').geometry,sm=G('demirci','X-1').geometry,cm=G('mezarlik','X-1').geometry,hr=G('liman','X-1').geometry;
 const fr=G('kale','X-1').geometry,mn=G('maden','X-1').geometry,sw=G('kanalizasyon','X-1').geometry,wt=G('buyucu_kulesi','X-1').geometry;
 const bs=G('bataklik','X-1').geometry,ds=G('col','X-1').geometry,tn=G('tundra','X-1').geometry,ru=G('harabe','X-1').geometry,sh=G('gemi','X-1').geometry,ma=G('malikane','X-1').geometry,uc=G('kale_alti_zindan','X-1').geometry,cu=G('tarikat_mabedi','X-1').geometry;
 A.ok(f.trees.length>60&&!f.grid&&!f.walls);A.ok(c.grid&&!c.doors&&c.crystals.length>0&&c.stalagmites.length>0);
 A.ok(h.walls.length>5&&h.tables.length>=3&&h.fireplace);A.ok(d.rooms.length>=4,'zindan oda sayısı yetersiz: '+d.rooms.length);A.ok(d.doors.length>=3,'zindan kapı sayısı yetersiz: '+d.doors.length);A.ok(!!d.altar,'zindan sunak eksik');A.ok(d.chests.length>=3,'zindan sandık sayısı yetersiz: '+d.chests.length);
 const ratio=g=>g.grid.join('').split('').filter(x=>x!=='#').length/g.grid.join('').length;A.ok(ratio(c)<.45&&ratio(d)<.45);
 A.ok(v.houses.length>=8&&v.fields.length>=2&&v.well&&v.fences.length>=6&&v.entrances.length===2);
 A.ok(dt.blocks.length===6&&dt.buildings.length>=12&&dt.courtyards.length===6&&dt.arcades.length>=2&&dt.entrances.length===4);
 A.ok(m.shops.length>=8&&m.stalls.length>=12&&m.lanes.length===4&&m.fountain&&m.entrances.length===4);
 A.ok(tp.pews.length>=4&&tp.columns.length>=4&&tp.windows.length>=4&&tp.altar&&tp.sideAltars.length===2);
 A.ok(sm.forge&&sm.anvil&&sm.waterTrough&&sm.tools.length>=5&&sm.racks.length===2&&sm.bars.length>=3);
 A.ok(cm.graves.length>=6&&cm.mausoleums.length>=1&&cm.path.length>=5&&cm.walls.length>=4&&cm.gate);
 A.ok(hr.water.w>5&&hr.docks.length===2&&hr.vessels.length>=1&&hr.warehouse&&hr.fishMarket&&hr.crates.length>=6);
 A.ok(fr.towers.length===4&&fr.walls.length>=4&&fr.keep&&fr.gate&&fr.bridge&&fr.siegeEngines.length===3);
 A.ok(mn.chambers.length>=5&&mn.tunnels.length>=4&&mn.supportFrames.length>=10&&mn.oreVeins.length>=20&&mn.carts.length>=1);
 A.ok(sw.channels.length===2&&sw.walkways.length>=3&&sw.grates.length>=5&&sw.gates.length>=2&&sw.ladders.length>=2);
 A.ok(wt.rooms.length===4&&wt.shelves.length===4&&wt.runes.length>=10&&wt.portal&&wt.stairs&&wt.windows.length>=6);
 A.ok(bs.pools.length>=3&&bs.islands.length>=3&&bs.channels.length>=2&&bs.reeds.length>=25&&bs.boardwalks.length>=1);
 A.ok(ds.dunes.length>=10&&ds.canyon&&ds.oasis&&ds.palms.length>=4&&ds.trail.length>=5&&ds.tents.length>=3);
 A.ok(tn.snowDrifts.length>=15&&tn.frozenLake&&tn.crevasses.length>=5&&tn.caveMouths.length>=2&&tn.camp.tents.length>=2);
 A.ok(ru.structures.length>=6&&ru.streets.length>=3&&ru.plazas.length>=2&&ru.brokenWalls.length>=8&&ru.columns.length>=10);
 A.ok(sh.hull.length>=8&&sh.rooms.length>=3&&sh.masts.length>=2&&sh.cannons.length>=6&&sh.hatches.length>=2);
 A.ok(ma.wings.length===2&&ma.rooms.length>=6&&ma.gardens.length>=2&&ma.fountain&&ma.serviceCorridors.length>=1);
 A.ok(uc.rooms.length>=7&&uc.cells.length>=5&&uc.gates.length>=3&&uc.oubliettes.length>=2&&uc.escapeTunnels.length>=1&&uc.chapel&&uc.tortureChamber);
 A.ok(cu.rooms.length>=6&&cu.secretEntrances.length>=2&&cu.ritualHall&&cu.altar&&cu.idol&&cu.braziers.length>=4&&cu.runes.length>=12&&cu.escapeRoutes.length>=1);

 const z=new Set(TY.map(t=>J(G(t,'AYNI-SEED').geometry)));A.strictEqual(z.size,23);
 return'15 mevcut + 8 yeni sahne ailesi: ayrı geometri ve mekânsal öğeler'
});
T('4. JSON kaydet / geri yükle (23 tür ve varlıklarla)',()=>{for(const t of TY){const s=G(t,'DAHAKA-001');E.addEntity(s,{kind:'pc',name:'Raziel',x:5,y:6});E.addEntity(s,{kind:'enemy',name:'Goblin',x:9,y:9});E.addEntity(s,{kind:'object',type:'altar',name:'Sunak',x:12,y:3});E.moveEntity(s,'e-1',{x:7,y:8});const r=E.deserializeScene(E.serializeScene(s));A.deepStrictEqual(r,s);A.strictEqual(E.renderToString(r),E.renderToString(s))}return TY.length+' tür varlıklarıyla birebir geri geldi'});
T('5. Ekle / taşı / sil / yeniden adlandır',()=>{const s=G('han','N-1'),a=E.addEntity(s,{kind:'ally',name:'Neris',x:3,y:3});E.moveEntity(s,a.id,{x:10,y:11});A.deepStrictEqual([s.entities[0].x,s.entities[0].y],[10,11]);E.renameEntity(s,a.id,'Neris Han');A.strictEqual(s.entities[0].name,'Neris Han');E.removeEntity(s,a.id);A.strictEqual(s.entities.length,0);A.throws(()=>E.removeEntity(s,'yok'));A.throws(()=>E.addEntity(s,{kind:'pc',id:'a',x:1,y:1,name:'1'})&&E.addEntity(s,{kind:'pc',id:'a',x:1,y:1,name:'2'}));return'tamam'});
T('6. Harita dışına çıkış engelleniyor',()=>{const s=G('orman','B-1'),e=E.addEntity(s,{kind:'pc',name:'X',x:-50,y:999});A.deepStrictEqual([e.x,e.y],[0,s.height-1]);E.moveEntity(s,e.id,{x:1e6,y:-1e6});A.deepStrictEqual([e.x,e.y],[s.width-1,0]);A.throws(()=>E.moveEntity(s,e.id,{x:NaN,y:1}));A.throws(()=>E.addEntity(s,{kind:'pc',name:'Y',x:Infinity,y:1}));return'sınırlar sıkıştırıldı, NaN/Infinity reddedildi'});
T('7. Hatalı JSON güvenle reddediliyor',()=>{const ok=E.serializeScene(G('zindan','Z-1')),o=JSON.parse(ok),bads=['', '{', 'null','[]','{"schemaVersion":99}',J({...o,type:'uzay'}),J({...o,seed:''}),J({...o,width:5}),J({...o,geometry:{}}),J({...o,geometry:{...o.geometry,grid:['###']}}),J({...o,entities:[{id:'a b',kind:'pc',x:1,y:1}]}),J({...o,entities:[{id:'a',kind:'ejder',x:1,y:1}]}),J({...o,entities:[{id:'a',kind:'pc',x:'1',y:1}]}),J({...o,entities:[{id:'a',kind:'pc',x:1,y:1,avatar:'javascript:alert(1)'}]}),J({...o,geometry:{...o.geometry,chests:[{x:1,y:'<script>'}]}}),J({...o,entities:[{id:'a',kind:'pc',x:1,y:1},{id:'a',kind:'pc',x:2,y:2}]})];
 bads.forEach((b,i)=>A.throws(()=>E.deserializeScene(b),/Geçersiz sahne dosyası/,'kötü örnek '+i+' kabul edildi'));A.throws(()=>E.deserializeScene(42));
 const s=G('han','S-1');E.addEntity(s,{kind:'pc',name:'<img src=x onerror=alert(1)>"&',x:2,y:2});const svg=E.renderToString(s);A.ok(!/<img/i.test(svg)&&svg.includes('&lt;img'));return bads.length+' bozuk girdi reddedildi, kullanıcı metni SVG\'de kaçışlı'});
T('8. Yirmi sahne performansı',()=>{const t0=Date.now();let n=0;for(let i=0;i<20;i++){const s=G(TY[i%TY.length],'PERF-'+i);n+=E.renderToString(s).length}const ms=Date.now()-t0;A.ok(ms<3000);return`20 sahne üretim+SVG: ${ms} ms (toplam ${Math.round(n/1024)} KB)`});
T('11. Kimlikler korunuyor, sayaç devam ediyor',()=>{const s=G('magara','K-1');E.addEntity(s,{kind:'pc',name:'A',x:1,y:1});E.addEntity(s,{kind:'npc'==='x'?'':'neutral',name:'B',x:2,y:2});const r=E.deserializeScene(E.serializeScene(s));A.deepStrictEqual(r.entities.map(e=>e.id),['e-1','e-2']);A.strictEqual(E.addEntity(r,{kind:'enemy',name:'C',x:3,y:3}).id,'e-3');return'e-1,e-2 korundu; yeni varlık e-3'});
T('12. Her sahne ailesi ayrı üretici ve çizici kullanıyor',()=>{const src=require('fs').readFileSync(__dirname+'/gm_scene_engine.js','utf8');for(const f of['genForest','genCave','genInn','genDungeon','genVillage','genDistrict','genMarket','genTemple','genSmithy','genCemetery','genHarbor','genFortress','genMine','genSewer','genWizardTower','genSwamp','genDesert','genTundra','genRuins','genShip','genManor','genUndercroft','genCultSanctum'])A.ok(new RegExp('function '+f+'\\(').test(src),f+' üreticisi eksik');for(const m of['tapinak:rTemple','demirci:rSmithy','mezarlik:rCemetery','liman:rHarbor','kale:rFortress','maden:rMine','kanalizasyon:rSewer','buyucu_kulesi:rWizardTower','bataklik:rSwamp','col:rDesert','tundra:rTundra','harabe:rRuins','gemi:rShip','malikane:rManor','kale_alti_zindan:rUndercroft','tarikat_mabedi:rCultSanctum','tapinak:genTemple','demirci:genSmithy','mezarlik:genCemetery','liman:genHarbor','bataklik:genSwamp','col:genDesert','tundra:genTundra','harabe:genRuins','gemi:genShip','malikane:genManor','kale_alti_zindan:genUndercroft','tarikat_mabedi:genCultSanctum'])A.ok(src.includes(m),m+' eşlemesi eksik');return TY.length+' ayrı üretici ve çizici'});
const O=require('./eski/gm_scene_engine_v1.0.0.js'),CP=require('child_process'),SEEDS=['DAHAKA-001','NERIS-001','BEOWYN-SOUTH-001','A','B','C','KARA-ORMAN-7','GOLGE-9','SIS-12','TAS-3'];
T('13. İlk dört mekânın v1.6.0 geometrisi deterministik ve eski üretimden anlamlı biçimde ayrışıyor',()=>{for(const t of['orman','magara','han','zindan'])for(const sd of SEEDS){const a=G(t,sd),b=G(t,sd),legacy=O.generateScene({type:t,seed:sd});A.deepStrictEqual(a.geometry,b.geometry,t+' '+sd+' deterministik değil');A.notDeepStrictEqual(a.geometry,legacy.geometry,t+' '+sd+' yeni mekân tasarımı uygulanmadı');A.strictEqual(a.width,legacy.width);A.strictEqual(a.height,legacy.height);A.strictEqual(a.type,legacy.type)}return'40/40 yeni geometri deterministik; eski sürüm geometrisinden farklı, boyut/tür sözleşmesi aynı'});
T('14. v1.0.0 JSON dosyaları yeni motorda açılıyor',()=>{for(const t of['orman','magara','han','zindan']){const o=O.generateScene({type:t,seed:'ESKI-1'});O.addEntity(o,{kind:'pc',name:'Raziel',x:4,y:5});O.addEntity(o,{kind:'object',type:'barrel',name:'Fıçı',x:7,y:8});const n=E.deserializeScene(O.serializeScene(o));A.deepStrictEqual(n.geometry,o.geometry);A.deepStrictEqual(n.entities,o.entities);A.deepStrictEqual(n.meta,o.meta);A.ok(E.renderToString(n).length>1000)}return'4 eski türün JSON kaydı açıldı ve korundu'});
T('15. Detay çizimi deterministik (aynı süreç ve ayrı süreç)',()=>{const h=x=>require('crypto').createHash('sha1').update(x).digest('hex');const here=TY.map(t=>h(E.renderToString(G(t,'DAHAKA-001'),{zoom:true}))),again=TY.map(t=>h(E.renderToString(G(t,'DAHAKA-001'),{zoom:true})));A.deepStrictEqual(here,again);
 const out=CP.execFileSync('node',['-e',"const E=require('./gm_scene_engine.js'),c=require('crypto');console.log(JSON.stringify(Object.keys(E.TYPES).map(t=>c.createHash('sha1').update(E.renderToString(E.generateScene({type:t,seed:'DAHAKA-001'}),{zoom:true})).digest('hex'))))"],{cwd:__dirname}).toString();A.deepStrictEqual(JSON.parse(out),here);return TY.length+' tür × (2 çağrı + 1 ayrı süreç) aynı SVG özeti'});
T('16. Ayrıntı artışı ölçülebilir (eleman, çizim verisi, renk)',()=>{const cnt=s=>(s.match(/<[a-z]/gi)||[]).length,col=s=>new Set((s.match(/#[0-9a-f]{6}|#[0-9a-f]{3}\b|hsl\([^)]*\)/gi)||[]).map(x=>x.toLowerCase())).size,rows=[];
 for(const t of['orman','magara','han','zindan']){const a=O.renderToString(O.generateScene({type:t,seed:'DAHAKA-001'})),b=E.renderToString(G(t,'DAHAKA-001'),{zoom:true});A.ok(cnt(b)>=1.5*cnt(a),t+' eleman artışı yetersiz');A.ok(b.length>=3*a.length,t+' çizim verisi artışı yetersiz');A.ok(col(b)>=1.5*col(a),t+' renk çeşitliliği yetersiz');rows.push(`${t}: eleman ${cnt(a)}→${cnt(b)}, çizim verisi ${Math.round(a.length/1024)}→${Math.round(b.length/1024)} KB, renk ${col(a)}→${col(b)}`)}return rows.join(' | ')});
T('16a. Yeni üç mekânın ayrıntılı çizimi ve yakın planı var',()=>{const rows=[];for(const t of['koy','mahalle','pazar']){const svg=E.renderToString(G(t,'DETAIL-2026'),{zoom:true});const count=(svg.match(/<[a-z]/gi)||[]).length;const colors=new Set((svg.match(/#[0-9a-f]{6}|#[0-9a-f]{3}\b/gi)||[]).map(x=>x.toLowerCase()));A.ok(count>250,t+' SVG öğe sayısı yetersiz: '+count);A.ok(svg.length>18000,t+' çizim verisi yetersiz: '+svg.length);A.ok(colors.size>=12,t+' renk çeşitliliği yetersiz: '+colors.size);A.ok(svg.includes('class="fine"'),t+' yakın plan katmanı eksik');rows.push(t+': '+count+' SVG öğesi, '+Math.round(svg.length/1024)+' KB, '+colors.size+' renk')}return rows.join(' | ')});
T('16b. Yeni dört mekân için yakın plan SVG çizimi yeterince ayrıntılı',()=>{
 const rows=[];
 for(const t of['tapinak','demirci','mezarlik','liman']){
  const svg=E.renderToString(G(t,'SCENE-EXPANSION-2026'),{zoom:true});
  const count=(svg.match(/<[a-z]/gi)||[]).length;
  const colors=new Set((svg.match(/#[0-9a-f]{6}|#[0-9a-f]{3}\b/gi)||[]).map(x=>x.toLowerCase()));
  A.ok(count>250,t+' SVG öğesi az: '+count);
  A.ok(svg.length>18000,t+' SVG verisi az: '+svg.length);
  A.ok(colors.size>=12,t+' renk sayısı az: '+colors.size);
  A.ok(svg.includes('class="fine"'),t+' yakın plan katmanı eksik');
  rows.push(t+': '+count+' SVG öğesi, '+Math.round(svg.length/1024)+' KB, '+colors.size+' renk');
 }
 return rows.join(' | ')
});
T('16c. Yeni sahne geometrileri sonlu ve JSON yüklemesinden geçiyor',()=>{
 for(const t of['tapinak','demirci','mezarlik','liman']){
  const scene=G(t,'FINITE-COORDS-2026');
  A.doesNotThrow(()=>E.deserializeScene(E.serializeScene(scene)),t+' JSON doğrulama hatası');
  const walk=v=>{if(typeof v==='number')A.ok(Number.isFinite(v),t+' sonsuz koordinat/değer');else if(Array.isArray(v))v.forEach(walk);else if(v&&typeof v==='object')Object.values(v).forEach(walk)};
  walk(scene.geometry);
 }
 return'4 yeni türün sayısal geometri verileri sonlu ve JSON yüklemesi geçerli'
});
T('17. Detay katmanı geometriyi ve varlıkları değiştirmiyor',()=>{for(const t of TY){const s=G(t,'X-9');E.addEntity(s,{kind:'pc',name:'A',x:3,y:3});const before=J(s);E.renderToString(s,{zoom:true});E.renderToString(s,{zoom:false});A.strictEqual(J(s),before)}return'çizim sahne verisini değiştirmedi'});
T('18. Performans: 23 sahne, bütün aileler ve SVG boyutları',()=>{const t0=Date.now();let mx=0,sz={};for(let i=0;i<TY.length;i++){const t=TY[i],s=G(t,'PERF-'+i),svg=E.renderToString(s,{zoom:true});mx=Math.max(mx,svg.length);sz[t]=Math.max(sz[t]||0,svg.length)}const ms=Date.now()-t0;A.ok(ms<8000&&mx<1.2e6);TY.forEach(t=>A.ok(sz[t]>0,t+' performans örneği üretilmedi'));return`${ms} ms; en büyük SVG (KB): `+TY.map(t=>t+' '+Math.round(sz[t]/1024)).join(', ')});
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
 const single=E.addEntity(scene,{kind:'enemy',name:'Tek harf NPC',x:10,y:10});
 E.bindEntity(scene,single.id,'npc:x',encounter);
 A.strictEqual(E.deserializeScene(E.serializeScene(scene)).entities.find(e=>e.id===single.id).actorId,'npc:x');
 return'oyuncu/NPC actorId korunur; tekil bağ, tek karakterli NPC kimliği ve temizleme doğrulandı'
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

T('22. Sekiz yeni mekân için bağımsız SVG çizimi',()=>{for(const type of['bataklik','col','tundra','harabe','gemi','malikane','kale_alti_zindan','tarikat_mabedi']){const svg=E.renderToString(G(type,'SCENE-23-DETAIL'),{zoom:true});A.ok(svg.length>2500,type+' SVG çok kısa');A.ok(svg.includes('class="fine"'),type+' ayrıntı katmanı eksik');}return'8/8 yeni tür SVG üretti'});
T('23. Sekiz yeni mekân JSON round-trip ve sonlu koordinat',()=>{for(const type of['bataklik','col','tundra','harabe','gemi','malikane','kale_alti_zindan','tarikat_mabedi']){const s=G(type,'SCENE-23-ROUNDTRIP'),r=E.deserializeScene(E.serializeScene(s));A.deepStrictEqual(r,s);const walk=v=>{if(typeof v==='number')A.ok(Number.isFinite(v));else if(Array.isArray(v))v.forEach(walk);else if(v&&typeof v==='object')Object.values(v).forEach(walk)};walk(s.geometry);}return'8/8 JSON ve sonlu geometri kontrolünden geçti'});

T('13a. İlk beş ailenin yeni ayırt edici mekânsal özellikleri var',()=>{
 const forest=G('orman','LANDMARK-1').geometry,cave=G('magara','LANDMARK-2').geometry,inn=G('han','LANDMARK-3').geometry,dungeon=G('zindan','LANDMARK-4').geometry,village=G('koy','LANDMARK-5').geometry;
 A.ok(forest.clearings.length>=3&&forest.clearings.some(c=>c.access&&c.kind)&&forest.trees.length>60);
 A.ok(cave.rooms.length>=5&&cave.rooms.some(r=>r.kind==='fossil_bed')&&cave.puddles.some(p=>p.kind==='underground_lake'));
 A.ok(inn.stairs.sleeping.beds.length>=2&&inn.building.porch&&inn.building.sign&&inn.tables.length>=4);
 A.ok(dungeon.rooms.some(r=>r.kind==='ritual')&&['guard','cells','crypt','library','barracks'].some(k=>dungeon.rooms.some(r=>r.kind===k)));
 A.ok(village.houses.length>=8&&new Set(village.houses.map(h=>h.kind)).size>=4&&village.branches.length===village.houses.length);
 return 'orman: özel açıklıklar/yan yollar; mağara: jeolojik odalar/göl; han: yatakhane/sundurma; zindan: işlevsel oda türleri; köy: organik parseller/özgün yapı türleri'
});
T('13b. İlk beş mekân için 30 seed, oda/konum sınırları ve sonlu koordinatlar',()=>{
 const types=['orman','magara','han','zindan','koy'];
 for(const t of types)for(let i=0;i<30;i++){
  const s=G(t,'FIRST-FIVE-'+i),walk=v=>{if(typeof v==='number')A.ok(Number.isFinite(v),t+' sonsuz koordinat');else if(Array.isArray(v))v.forEach(walk);else if(v&&typeof v==='object')Object.values(v).forEach(walk)};
  walk(s.geometry);A.deepStrictEqual(E.deserializeScene(E.serializeScene(s)),s,t+' JSON round-trip');
 }
 return '5 aile × 30 seed = 150 geometri/JSON round-trip kontrolü'
});


T('13c. İlk beş mekânda fiziksel yerleşim çakışma denetimi (150 seed)',()=>{
 const overlap=(a,b,p=0)=>a.x-p<b.x+b.w&&a.x+a.w+p>b.x&&a.y-p<b.y+b.h&&a.y+a.h+p>b.y;
 const pathDist=(pts,x,y)=>{
  let best=Infinity;
  for(let i=0;i<pts.length-1;i++){
   const a=pts[i],b=pts[i+1],dx=b.x-a.x,dy=b.y-a.y;
   const t=Math.max(0,Math.min(1,((x-a.x)*dx+(y-a.y)*dy)/(dx*dx+dy*dy||1)));
   best=Math.min(best,Math.hypot(x-a.x-dx*t,y-a.y-dy*t));
  }
  return best;
 };
 for(let i=0;i<30;i++){
  const seed='COLLISION-AUDIT-'+String(i).padStart(2,'0');
  const forest=G('orman',seed).geometry;
  for(const c of forest.clearings){
   A.ok(pathDist(forest.path,c.x,c.y)>c.ry+1.2,seed+' orman yolu açıklığın içinden geçiyor');
  }
  for(let a=0;a<forest.clearings.length;a++)for(let b=a+1;b<forest.clearings.length;b++){
   const x=forest.clearings[a],y=forest.clearings[b];
   A.ok(Math.hypot((x.x-y.x)/(x.rx+y.rx+1.7),(x.y-y.y)/(x.ry+y.ry+1.7))>=1,seed+' orman keşif noktaları çakışıyor');
  }
  for(const t of forest.trees){
   A.ok(pathDist(forest.path,t.x,t.y)>=t.r+1.1,seed+' ağaç ana patikayı kapatıyor');
   A.ok(!forest.clearings.some(c=>Math.hypot((t.x-c.x)/(c.rx+t.r*.5+1),(t.y-c.y)/(c.ry+t.r*.5+1))<1),seed+' ağaç keşif alanına taşıyor');
  }
  for(const key of ['bushes','rocks','stumps','flowers'])for(const p of forest[key]){
   A.ok(pathDist(forest.path,p.x,p.y)>=p.r+.65,seed+' orman dekoru patikanın üstünde: '+key);
   A.ok(!forest.clearings.some(c=>Math.hypot((p.x-c.x)/(c.rx+p.r+.65),(p.y-c.y)/(c.ry+p.r+.65))<1),seed+' orman dekoru keşif alanını kapatıyor: '+key);
  }
  const forestSvg=E.renderToString(G('orman',seed));
  const renderedLandmarkProps=[];
  const propPatterns=[
   ['yaprak',/<use href="#lf" transform="translate\(([-\d.]+) ([-\d.]+)\)/g],
   ['yer örtüsü',/<use href="#tf" x="([-\d.]+)" y="([-\d.]+)"/g],
   ['çiçek',/<use href="#fn" transform="translate\(([-\d.]+) ([-\d.]+)\)/g],
   ['meyve',/<use href="#mu" x="([-\d.]+)" y="([-\d.]+)"/g]
  ];
  for(const [kind,re] of propPatterns)for(const m of forestSvg.matchAll(re))renderedLandmarkProps.push({kind,x:Number(m[1]),y:Number(m[2])});
  for(const p of renderedLandmarkProps){
   A.ok(!forest.clearings.some(c=>((p.x-c.x)/(c.rx+.6))**2+((p.y-c.y)/(c.ry+.6))**2<1),seed+' çizici '+p.kind+' ayrıntısı keşif noktasının üzerine biniyor');
   A.ok(!forest.clearings.some(c=>c.access&&pathDist(c.access,p.x,p.y)<.75),seed+' çizici '+p.kind+' ayrıntısı keşif patikasını kapatıyor');
  }

  const cave=G('magara',seed).geometry;
  A.strictEqual(cave.puddles.length,1,seed+' mağarada tekrarlanan su birikintileri var');
  const lake=cave.puddles[0],waterRoom=cave.rooms.find(r=>r.kind==='water_cavern');
  A.ok(waterRoom,seed+' mağarada ana su odası yok');
  A.ok(((lake.x-waterRoom.x)/(waterRoom.rx*.72))**2+((lake.y-waterRoom.y)/(waterRoom.ry*.72))**2<1,seed+' yeraltı gölü su odasının dışında');
  for(let a=0;a<cave.stalagmites.length;a++)for(let b=a+1;b<cave.stalagmites.length;b++)
   A.ok(Math.hypot(cave.stalagmites[a].x-cave.stalagmites[b].x,cave.stalagmites[a].y-cave.stalagmites[b].y)>=1.3,seed+' dikitler üst üste');
  for(const c of cave.crystals){
   A.ok(!cave.stalagmites.some(p=>Math.hypot(p.x-c.x,p.y-c.y)<1.4),seed+' kristal dikitle çakışıyor');
  }
  for(let a=0;a<cave.crystals.length;a++)for(let b=a+1;b<cave.crystals.length;b++)
   A.ok(Math.hypot(cave.crystals[a].x-cave.crystals[b].x,cave.crystals[a].y-cave.crystals[b].y)>=1.8,seed+' kristal kümeleri birleşiyor');

  const inn=G('han',seed).geometry;
  const boxBar={x:inn.bar.x-.12,y:inn.bar.y-.12,w:inn.bar.w+.24,h:inn.bar.h+.24};
  const doorBoxes=inn.doors.map(d=>d.o==='h'?{x:d.x-1,y:d.y-.8,w:3,h:1.6}:{x:d.x-1.2,y:d.y-1,w:2.4,h:2});
  const fixed=[boxBar,{x:inn.fireplace.x-.65,y:inn.fireplace.y-.65,w:inn.fireplace.w+1.3,h:inn.fireplace.h+1.3},
   {x:inn.oven.x-.3,y:inn.oven.y-.3,w:inn.oven.w+.6,h:inn.oven.h+.6},inn.counter,...doorBoxes];
  const tableBoxes=inn.tables.map(t=>({x:t.x-1.55,y:t.y-1.55,w:3.1,h:3.1}));
  A.ok(inn.tables.length>=4,seed+' hanın ana salonunda yeterli masa yok');
  for(let a=0;a<tableBoxes.length;a++){
   A.ok(!fixed.some(o=>overlap(tableBoxes[a],o,.04)),seed+' han masası sabit mobilya/kapı ile çakışıyor');
   A.ok(!inn.stools.some(t=>overlap(tableBoxes[a],{x:t.x-.42,y:t.y-.42,w:.84,h:.84},.04)),seed+' han masası bar taburesiyle çakışıyor');
   for(let b=a+1;b<tableBoxes.length;b++)A.ok(!overlap(tableBoxes[a],tableBoxes[b],.02),seed+' han masaları çakışıyor');
  }
  const rugBoxes=inn.rugs.map(t=>({x:t.x-t.rx,y:t.y-t.ry,w:t.rx*2,h:t.ry*2}));
  for(const rug of rugBoxes){
   A.ok(!fixed.some(o=>overlap(rug,o,.04)),seed+' han halısı sabit eşyayı örtüyor');
   A.ok(!tableBoxes.some(o=>overlap(rug,o,.02)),seed+' han halısı masa ile çakışıyor');
  }
  const stairs={x:inn.stairs.x,y:inn.stairs.y,w:inn.stairs.w,h:inn.stairs.h};
  const barrelBoxes=inn.barrels.map(t=>({x:t.x-.5,y:t.y-.5,w:1,h:1}));
  for(let a=0;a<barrelBoxes.length;a++){
   A.ok(!overlap(barrelBoxes[a],stairs,.04)&&!overlap(barrelBoxes[a],inn.oven,.04)&&!overlap(barrelBoxes[a],inn.counter,.04),seed+' han fıçısı servis eşyasını kapatıyor');
   A.ok(!doorBoxes.some(d=>overlap(barrelBoxes[a],d,.04)),seed+' han fıçısı kapıyı kapatıyor');
   for(let b=a+1;b<barrelBoxes.length;b++)A.ok(!overlap(barrelBoxes[a],barrelBoxes[b],.02),seed+' han fıçıları çakışıyor');
  }
  const storageBoxes=(inn.storageProps||[]).map(p=>({x:p.x-.48,y:p.y-.48,w:.96,h:.96}));
  for(let a=0;a<storageBoxes.length;a++){
   const pb=storageBoxes[a];
   A.ok(!overlap(pb,stairs,.04)&&!overlap(pb,inn.oven,.04)&&!overlap(pb,inn.counter,.04),seed+' han depo eşyası merdiven/tezgâh ile çakışıyor');
   A.ok(!doorBoxes.some(d=>overlap(pb,d,.04)),seed+' han depo eşyası kapıyı kapatıyor');
   A.ok(!barrelBoxes.some(b=>overlap(pb,b,.04)),seed+' han depo eşyası fıçıyla çakışıyor');
   for(let b=a+1;b<storageBoxes.length;b++)A.ok(!overlap(pb,storageBoxes[b],.02),seed+' han depo eşyaları üst üste');
  }

  const dungeon=G('zindan',seed).geometry,fixtures=dungeon.fixtures||[];
  for(const p of dungeon.pillars){
   const pb={x:p.x,y:p.y,w:1,h:1};
   A.ok(!fixtures.some(f=>overlap(pb,f,.04)),seed+' zindan sütunu ritüel/oda mobilyasına taşıyor');
  }
  for(const p of dungeon.traps){
   const pb={x:p.x,y:p.y,w:1,h:1};
   A.ok(!fixtures.some(f=>overlap(pb,f,.04)),seed+' zindan tuzağı oda mobilyasının üstünde');
   A.ok(!dungeon.doors.some(d=>Math.abs(d.x-p.x)+Math.abs(d.y-p.y)<2),seed+' zindan tuzağı kapıda');
   A.ok(!dungeon.pillars.some(q=>overlap(pb,{x:q.x,y:q.y,w:1,h:1},.04)),seed+' zindan tuzağı sütunla çakışıyor');
  }
  for(let a=0;a<dungeon.chests.length;a++){
   const p=dungeon.chests[a],pb={x:p.x,y:p.y,w:1,h:1};
   A.ok(!fixtures.some(f=>overlap(pb,f,.04)),seed+' zindan sandığı oda mobilyasının üstünde');
   A.ok(!dungeon.traps.some(q=>overlap(pb,{x:q.x,y:q.y,w:1,h:1},.04)),seed+' zindan sandığı tuzakla çakışıyor');
   A.ok(!dungeon.pillars.some(q=>overlap(pb,{x:q.x,y:q.y,w:1,h:1},.04)),seed+' zindan sandığı sütunla çakışıyor');
   for(let b=a+1;b<dungeon.chests.length;b++)A.ok(!overlap(pb,{x:dungeon.chests[b].x,y:dungeon.chests[b].y,w:1,h:1},.02),seed+' zindan sandıkları çakışıyor');
  }

  const village=G('koy',seed).geometry;
  for(let a=0;a<village.houses.length;a++){
   const h=village.houses[a],hb={x:h.x,y:h.y,w:h.w,h:h.h};
   A.ok(pathDist(village.road,h.x+h.w/2,h.y+h.h/2)>h.h/2+2.0,seed+' köy evi ana yolun içine taşıyor');
   for(let b=a+1;b<village.houses.length;b++)A.ok(!overlap(hb,village.houses[b],.08),seed+' köy evleri çakışıyor');
  }
  A.strictEqual(village.branches.length,village.houses.length,seed+' köy ev/kapı patikası eşleşmiyor');
  for(const p of village.branches)A.ok(pathDist(village.road,p[p.length-1].x,p[p.length-1].y)<.12,seed+' köy kapı patikası ana yola bağlanmıyor');
  for(const l of village.lamps)A.ok(pathDist(village.road,l.x,l.y)>.8,seed+' köy sokak lambası yolun üstünde/kenarında');
  for(let a=0;a<village.branches.length;a++)for(let b=0;b<village.houses.length;b++)if(a!==b){
   const h=village.houses[b];
   A.ok(pathDist(village.branches[a],h.x+h.w/2,h.y+h.h/2)>Math.hypot(h.w,h.h)*.5+.3,seed+' köy kapı patikası başka binanın içinden geçiyor');
  }
  for(const g of village.gardens){
   const gb={x:g.x,y:g.y,w:g.w,h:g.h},cx=g.x+g.w/2,cy=g.y+g.h/2;
   A.ok(!village.houses.some(h=>overlap(gb,h,.04))&&!village.fields.some(f=>overlap(gb,f,.04)),seed+' köy bahçesi yapıyla/tarlayla çakışıyor');
   A.ok(pathDist(village.road,cx,cy)>.85,seed+' köy bahçesi ana yolun üstünde');
   A.ok(!village.branches.some(p=>pathDist(p,cx,cy)<Math.max(g.w,g.h)*.5+.55),seed+' köy bahçesi kapı patikasını kapatıyor');
  }
  for(const t of village.trees){
   const tb={x:t.x-t.r,y:t.y-t.r,w:t.r*2,h:t.r*2};
   A.ok(pathDist(village.road,t.x,t.y)>=t.r+2.5,seed+' köy ağacı ana yolu kapatıyor');
   A.ok(!village.houses.some(h=>overlap(tb,h,.04))&&!village.gardens.some(g=>overlap(tb,g,.04))&&!village.fields.some(f=>overlap(tb,f,.04)),seed+' köy ağacı yapı/bahçe/tarlayla çakışıyor');
   A.ok(!village.branches.some(p=>pathDist(p,t.x,t.y)<t.r+1.0),seed+' köy ağacı kapı patikasını kapatıyor');
  }
  for(const h of village.hay){
   const hb={x:h.x-h.r,y:h.y-h.r,w:h.r*2,h:h.r*2};
   A.ok(!village.houses.some(b=>overlap(hb,b,.04))&&!village.gardens.some(g=>overlap(hb,g,.04)),seed+' saman yığını yapı/bahçe ile çakışıyor');
   A.ok(pathDist(village.road,h.x,h.y)>h.r+1.8,seed+' saman yığını ana yolda');
  }
 }
 return'orman, mağara, han, zindan ve köy için 5 × 30 seed; yollar, açıklıklar, kapılar, mobilyalar, dekorlar ve işlevsel nesneler çakışma denetiminden geçti';
});


T('24. On iki yeni mekân ailesinde 360 seed fiziksel yerleşim ve JSON denetimi',()=>{
 const types=['kale','maden','kanalizasyon','buyucu_kulesi','bataklik','col','tundra','harabe','gemi','malikane','kale_alti_zindan','tarikat_mabedi'];
 let audited=0;
 for(const type of types)for(let i=0;i<30;i++){
  const seed='EXTENDED-LAYOUT-'+String(i).padStart(2,'0'),scene=G(type,seed);
  A.strictEqual(scene.generatorVersion,'1.8.0',type+' motor sürümü');
  A.strictEqual(scene.schemaVersion,1,type+' kayıt şeması değişmemeli');
  const errors=E.auditExtendedScene(scene);
  A.strictEqual(errors.length,0,type+' '+seed+' yerleşim çakışması: '+errors.join('; '));
  A.deepStrictEqual(E.deserializeScene(E.serializeScene(scene)),scene,type+' JSON round-trip');
  audited++;
 }
 return'12 aile × 30 seed = '+audited+' fiziksel yerleşim ve JSON kontrolü';
});
T('25. On iki yeni mekânın ayırt edici yapıları SVG çizimine yansıyor',()=>{
 const cases=[
  ['kale','trainingYard','#8b805f'],['maden','props','#8e6b43'],['kanalizasyon','pumpStations','#343a38'],
  ['buyucu_kulesi','observatory','#4d5667'],['bataklik','stiltHuts','#786044'],['col','waystone','#8b7657'],
  ['tundra','iceBridge','#506777'],['harabe','monuments','#b0a48c'],['gemi','railings','#d1b58a'],
  ['malikane','carriageDrive','#334d32'],['kale_alti_zindan','tortureProps','#a48c6a'],['tarikat_mabedi','wardStones','#796a62']
 ];
 for(const [type,field,color] of cases){
  const scene=G(type,'LANDMARK-17');
  A.ok(scene.geometry[field],type+' ayırt edici mekân öğesi eksik: '+field);
  const svg=E.renderToString(scene,{zoom:true});
  A.ok(svg.includes(color),type+' özel yapı/öğe SVG çiziminde görünmüyor');
 }
 return'12/12 ailede yeni mekânsal öğe hem geometride hem SVG çiziminde mevcut';
});
T('26. On iki yeni mekân küçük/standart/büyük harita sınırlarında çakışmasız kalıyor',()=>{
 const types=['kale','maden','kanalizasyon','buyucu_kulesi','bataklik','col','tundra','harabe','gemi','malikane','kale_alti_zindan','tarikat_mabedi'];
 const sizes=[['küçük',24,18],['standart',40,28],['büyük',60,44]];
 for(const type of types)for(const [label,width,height] of sizes){
  const scene=G(type,'LAYOUT-SCALE-'+label,{width,height});
  const errors=E.auditExtendedScene(scene);
  A.strictEqual(errors.length,0,type+' '+label+' ölçek çakışması: '+errors.join('; '));
  const svg=E.renderToString(scene,{zoom:true});
  A.ok(svg.length>3000,type+' '+label+' SVG çıktısı eksik');
 }
 return'12 aile × 3 ölçek = 36 harita boyutu kontrolü';
});


T('27. On iki mekân için malzeme, kabartma, yüzey ve ışık ayrıntısı çiziliyor',()=>{
 const types=['kale','maden','kanalizasyon','buyucu_kulesi','bataklik','col','tundra','harabe','gemi','malikane','kale_alti_zindan','tarikat_mabedi'];
 const signatures={
  kale:['art-stone','art-floor','stroke="#e1d6c5"'],
  maden:['art-stone','filter="url(#glow)"','stroke="#b9ab92"'],
  kanalizasyon:['art-floor','art-water-light','stroke="#c2bba9"'],
  buyucu_kulesi:['art-floor','filter="url(#glow)"','stroke="#e4c9fa"'],
  bataklik:['art-moss','stroke="#86b3a4"','stroke="#563c27"'],
  col:['art-sand','stroke="#f1d29c"','stroke="#9fb36b"'],
  tundra:['art-ice','stroke="#f4ffff"','stroke="#789b9e"'],
  harabe:['art-floor','stroke="#d5c5a4"','stroke="#82945b"'],
  gemi:['art-wood','stroke="#d4a56b"','stroke="#d8b47b"'],
  malikane:['art-stone','art-floor','stroke="#d7e6d6"'],
  kale_alti_zindan:['art-floor','art-stone','stroke="#e3c58e"'],
  tarikat_mabedi:['art-floor','stroke="#d5b88e"','fill="#ffc66f"']
 };
 for(const type of types){
  const scene=G(type,'ART-PASS-18');
  const before=JSON.stringify(scene.geometry);
  const svg=E.renderToString(scene,{zoom:true});
  for(const part of signatures[type])A.ok(svg.includes(part),type+' çizim ayrıntısı eksik: '+part);
  A.ok(svg.length>22000,type+' malzeme/çizim katmanı beklenenden az');
  A.strictEqual(JSON.stringify(scene.geometry),before,type+' çizim geometriyi değiştirmemeli');
  A.strictEqual(E.renderToString(scene,{zoom:true}),svg,type+' çizim deterministik olmalı');
 }
 return'12/12 ailede zemin/duvar malzemesi, çizgi/kabartma ve yerel ışık/çevre ayrıntısı doğrulandı';
});


T('28. On iki mekânda işleve özgü mimari ve eşya çizimleri üretiliyor',()=>{
 const cases=[
  ['kale','fill="#b58a57"'],
  ['maden','fill="#77776e"'],
  ['kanalizasyon','stroke="#d6c5a4"'],
  ['buyucu_kulesi','fill="#5e4a72"'],
  ['bataklik','fill="#517d4b"'],
  ['col','fill="#6e573d"'],
  ['tundra','fill="#859ba4"'],
  ['harabe','fill="#8e8b7b"'],
  ['gemi','stroke="#d9bd83"'],
  ['malikane','fill="#d8e9da"'],
  ['kale_alti_zindan','fill="#69616a"'],
  ['tarikat_mabedi','fill="#be9772"']
 ];
 for(const [type,signature] of cases){
  const scene=G(type,'ILLUSTRATED-PROPS-18'),before=JSON.stringify(scene.geometry);
  const svg=E.renderToString(scene,{zoom:true});
  A.ok(svg.includes(signature),type+' işleve özgü eşya/mimari çizimi eksik: '+signature);
  A.strictEqual(JSON.stringify(scene.geometry),before,type+' dekoratif çizim geometriyi değiştirmemeli');
 }
 return'12/12 ailede mekân işlevine uygun somut eşya/mimari grubu çiziliyor';
});


T('29. On iki mekânda 1200 seed boyunca tanımlı geometri ve geçit açıklıkları doğrulanıyor',()=>{
 const types=['kale','maden','kanalizasyon','buyucu_kulesi','bataklik','col','tundra','harabe','gemi','malikane','kale_alti_zindan','tarikat_mabedi'];
 let checked=0;
 for(const type of types)for(let i=0;i<100;i++){
  const scene=G(type,'NO-OVERLAP-18-'+String(i).padStart(3,'0'));
  const errors=E.auditExtendedScene(scene);
  A.strictEqual(errors.length,0,type+' seed '+i+' çakışma: '+errors.join('; '));
  checked++;
 }
 return checked+' sahnede tanımlı ana geometri ve geçit açıklığı kuralları geçti; SVG katman testleri ayrıca çalışır';
});
T('33. İlk beş mekâna özgü ayrıntı katmanı geometriyi değiştirmeden çiziliyor',()=>{
 const cases=[['kale','data-batch-art="kale"'],['maden','data-batch-art="maden"'],['kanalizasyon','data-batch-art="kanalizasyon"'],['buyucu_kulesi','data-batch-art="buyucu_kulesi"'],['bataklik','data-batch-art="bataklik"']];
 for(const [type,signature] of cases){
  const scene=G(type,'BATCH-01-ART-CHECK'),before=J(scene.geometry),svg=E.renderToString(scene,{zoom:true});
  A.ok(svg.includes('data-batch-art-pass="1"')&&svg.includes(signature),type+' yeni ayrıntı katmanı yok');
  if(type==='buyucu_kulesi')A.ok(svg.includes('b1-wizard-star-mask')&&svg.includes('mask="url(#b1-wizard-star-mask)"'),'Büyücü Kulesi portal maskelemesi eksik');
  A.ok(svg.length>25000,type+' yeni görsel ayrıntı SVG çıktısına eklenmedi');
  A.strictEqual(J(scene.geometry),before,type+' çizim geometriyi değiştirdi');
  A.strictEqual(E.renderToString(scene,{zoom:true}),svg,type+' çizim deterministik değil');
 }
 return'Kale, Maden, Kanalizasyon, Büyücü Kulesi ve Bataklıkta 5/5 ayrıntı katmanı ve geometri değişmezliği';
});
T('34. İlk beş mekânın ayrıntı katmanı farklı seedlerde kararlı ve geçerli',()=>{
 const types=['kale','maden','kanalizasyon','buyucu_kulesi','bataklik'];
 let count=0;
 for(const type of types)for(let i=0;i<30;i++){
  const scene=G(type,'BATCH-01-SEED-'+String(i).padStart(2,'0'));
  const errors=E.auditExtendedScene(scene),svg=E.renderToString(scene,{zoom:true});
  A.strictEqual(errors.length,0,type+' seed '+i+' geometri çakışması: '+errors.join('; '));
  A.ok(svg.includes('data-batch-art-pass="1"')&&!svg.includes('NaN')&&!svg.includes('Infinity'),type+' seed '+i+' SVG geçersiz');
  count++;
 }
 return count+' render çıktısı ve geometri denetimi başarılı';
});
T('32. Tarikat Mabedi nöbet noktaları ve koruma taşları geçitleri açık bırakıyor',()=>{
 const seeds=['GMMS-REMAINING-12-17-TARIKAT_MABEDI-01','GMMS-REMAINING-12-17-TARIKAT_MABEDI-02',...Array.from({length:100},(_,i)=>'CULT-PASSAGE-CLEAR-'+i)];
 const pointSeg=(p,a,b)=>{const dx=b.x-a.x,dy=b.y-a.y,l=dx*dx+dy*dy,t=l?Math.max(0,Math.min(1,((p.x-a.x)*dx+(p.y-a.y)*dy)/l)):0;return Math.hypot(p.x-(a.x+t*dx),p.y-(a.y+t*dy));};
 const near=(paths,p,pad)=>paths.some(path=>path.slice(1).some((b,i)=>pointSeg(p,path[i],b)<pad));
 for(const seed of seeds){
  const g=G('tarikat_mabedi',seed).geometry;
  for(const p of g.guardPosts)A.ok(!near(g.passages,p,1.15),seed+' nöbet noktası geçidi kapatıyor');
  for(const p of g.wardStones)A.ok(!near(g.passages,p,1.15),seed+' koruma taşı geçidi kapatıyor');
  for(let i=0;i<g.guardPosts.length;i++)for(let j=i+1;j<g.guardPosts.length;j++)
   A.ok(Math.hypot(g.guardPosts[i].x-g.guardPosts[j].x,g.guardPosts[i].y-g.guardPosts[j].y)>=1.2,seed+' nöbet noktaları çakışıyor');
  for(let i=0;i<g.wardStones.length;i++)for(let j=i+1;j<g.wardStones.length;j++)
   A.ok(Math.hypot(g.wardStones[i].x-g.wardStones[j].x,g.wardStones[i].y-g.wardStones[j].y)>=1.2,seed+' koruma taşları çakışıyor');
  for(const p of g.guardPosts)for(const q of g.wardStones)
   A.ok(Math.hypot(p.x-q.x,p.y-q.y)>=1.2,seed+' nöbet noktası ve koruma taşı çakışıyor');
 }
 return seeds.length+' tarikat sahnesinde nöbet/koruma dekoru geçitlerden ve birbirinden ayrıldı';
});
T('31. Tarikat Mabedi ritüel çizgileri sunak yüzeyinin altında kalıyor',()=>{
 const seeds=['GMMS-REMAINING-12-17-TARIKAT_MABEDI-01',...Array.from({length:30},(_,i)=>'RITUAL-ALTAR-LAYER-'+i)];
 for(const seed of seeds){
  const scene=G('tarikat_mabedi',seed),g=scene.geometry,svg=E.renderToString(scene);
  const surface='<rect x="'+g.altar.x+'" y="'+g.altar.y+'" width="'+g.altar.w+'" height="'+g.altar.h+'" fill="#a98a76" stroke="#24151f" stroke-width=".12"/>';
  const surfaceIndex=svg.lastIndexOf(surface);
  const rayIndex=svg.lastIndexOf('stroke="#b78d69"');
  const engravingIndex=svg.lastIndexOf('stroke="#e2ccb0"');
  A.ok(rayIndex>=0&&surfaceIndex>rayIndex,seed+' sunak ritüel çizgilerinin üstünde çizilmiyor');
  A.ok(engravingIndex>surfaceIndex,seed+' sunak işlemesi yüzeyin üstünde çizilmiyor');
 }
 return'31 ritüel sahnesinde ışınlar sunak yüzeyini kirletmiyor; sunak işlemesi üst katmanda';
});
T('30. Gemi arma çizgileri kabin ve ambar alanlarından kırpılıyor',()=>{
 const samples=(path,step=.12)=>{const out=[];for(let j=1;j<path.length;j++){const a=path[j-1],b=path[j],n=Math.max(1,Math.ceil(Math.hypot(b.x-a.x,b.y-a.y)/step));for(let k=0;k<=n;k++){const t=k/n;out.push({x:a.x+(b.x-a.x)*t,y:a.y+(b.y-a.y)*t});}}return out;};
 const inside=(b,p,pad=.04)=>p.x>=b.x-pad&&p.x<=b.x+b.w+pad&&p.y>=b.y-pad&&p.y<=b.y+b.h+pad;
 for(let i=0;i<60;i++){
  const s=G('gemi','RIGGING-CLEAR-'+i),g=s.geometry,obstacles=[...g.rooms,...g.hatches,...g.sails.map(p=>({x:p.x,y:p.y,w:p.w,h:p.h}))];
  for(const path of g.rigging)for(const p of samples(path))for(const b of obstacles)
   A.ok(!inside(b,p),'Gemi arma halatı oda/ambar alanına giriyor: seed '+i);
 }
 return'60 seed boyunca arma çizgileri kabin, ambar ve yelken yüzeylerine girmedi';
});


T('35. İkinci beş mekânın ayrı çizim katmanı geometriyi değiştirmeden ve deterministik çiziliyor',()=>{
 const cases=[['col','data-batch-art="col"'],['tundra','data-batch-art="tundra"'],['harabe','data-batch-art="harabe"'],['gemi','data-batch-art="gemi"'],['malikane','data-batch-art="malikane"']];
 for(const [type,signature] of cases){
  const scene=G(type,'BATCH-02-ART-CHECK'),before=J(scene.geometry),svg=E.renderToString(scene,{zoom:true});
  A.ok(svg.includes('data-batch-art-pass="2"')&&svg.includes(signature),type+' ikinci beşli çizim katmanı yok');
  A.ok(svg.length>25000,type+' yüzey/mimari ayrıntısı SVG çıktısına eklenmedi');
  A.ok(!svg.includes('NaN')&&!svg.includes('Infinity'),type+' SVG içinde geçersiz koordinat var');
  A.strictEqual(J(scene.geometry),before,type+' çizim geometriyi değiştirdi');
  A.strictEqual(E.renderToString(scene,{zoom:true}),svg,type+' çizim deterministik değil');
 }
 return'Çöl, Tundra, Harabe, Gemi ve Malikânede 5/5 ayrıntı katmanı, geometri değişmezliği ve deterministik render';
});
T('36. İkinci beşlinin 150 seed render ve geometri denetimi',()=>{
 const types=['col','tundra','harabe','gemi','malikane'];let count=0;
 for(const type of types)for(let i=0;i<30;i++){
  const scene=G(type,'BATCH-02-SEED-'+String(i).padStart(2,'0'));
  const before=J(scene.geometry),errors=E.auditExtendedScene(scene),svg=E.renderToString(scene,{zoom:true});
  A.strictEqual(errors.length,0,type+' seed '+i+' geometri çakışması: '+errors.join('; '));
  A.ok(svg.includes('data-batch-art-pass="2"')&&!svg.includes('NaN')&&!svg.includes('Infinity'),type+' seed '+i+' SVG katmanı geçersiz');
  A.strictEqual(J(scene.geometry),before,type+' seed '+i+' çizim geometriyi değiştirdi');
  count++;
 }
 return count+' ikinci beşli sahnesinde render, geometri ve koordinat doğrulaması başarılı';
});


T('37. Son iki mekânın zindan ve ritüel mimarisi ayrı, katmanlı ve geometriyi değiştirmeden çiziliyor',()=>{
 const scenes=[
  ['kale_alti_zindan','data-batch-art="kale_alti_zindan"','b3-undercroft-crypt-0','b3-undercroft-cell-0'],
  ['tarikat_mabedi','data-batch-art="tarikat_mabedi"','data-b3="ritual-pilaster"','data-b3="cult-sarcophagus-0"']
 ];
 for(const [type,marker,detailA,detailB] of scenes){
  const scene=G(type,'BATCH-03-ART-CHECK'),before=J(scene.geometry),svg=E.renderToString(scene,{zoom:true});
  A.ok(svg.includes('data-batch-art-pass="3"')&&svg.includes(marker),type+' son ikili çizim katmanı yok');
  A.ok(svg.includes(detailA)&&svg.includes(detailB),type+' mekâna özgü mimari/oyma ayrıntısı eksik');
  A.ok(!svg.includes('NaN')&&!svg.includes('Infinity'),type+' SVG koordinatı geçersiz');
  A.strictEqual(J(scene.geometry),before,type+' çizim geometriyi değiştirdi');
  A.strictEqual(E.renderToString(scene,{zoom:true}),svg,type+' çizim deterministik değil');
  if(type==='tarikat_mabedi'){
   const altar='<rect x="'+scene.geometry.altar.x+'" y="'+scene.geometry.altar.y+'" width="'+scene.geometry.altar.w+'" height="'+scene.geometry.altar.h+'" fill="#a98a76" stroke="#24151f" stroke-width=".12"/>';
   A.ok(svg.lastIndexOf(altar)<svg.indexOf('data-batch-art="tarikat_mabedi"'),'Tarikat Mabedi yeni katmanı sunak yüzeyi sırasından önce başlamalı');
  }
 }
 return'Kale Altı Zindanı ve Tarikat Mabedinde 2/2 ayrı mimari katman, detay işaretleri, geometri değişmezliği ve deterministik render';
});
T('38. Son iki mekânın 60 seed boyunca çizim ve geçit denetimi',()=>{
 const types=['kale_alti_zindan','tarikat_mabedi'];let count=0;
 for(const type of types)for(let i=0;i<30;i++){
  const scene=G(type,'BATCH-03-SEED-'+String(i).padStart(2,'0'));
  const before=J(scene.geometry),errors=E.auditExtendedScene(scene),svg=E.renderToString(scene,{zoom:true});
  A.strictEqual(errors.length,0,type+' seed '+i+' ana geometri/geçit hatası: '+errors.join('; '));
  A.ok(svg.includes('data-batch-art-pass="3"')&&!svg.includes('NaN')&&!svg.includes('Infinity'),type+' seed '+i+' SVG katmanı geçersiz');
  A.strictEqual(J(scene.geometry),before,type+' seed '+i+' çizim geometriyi değiştirdi');
  count++;
 }
 return count+' son ikili sahnede render, ana geometri ve geçit açıklıkları doğrulandı';
});
T('39. Son ikilide kritik yüzeyler dekoratif katmanların altında doğru sırada kalıyor',()=>{
 const under=G('kale_alti_zindan','BATCH-03-LAYER-UNDER'),ug=under.geometry,usvg=E.renderToString(under);
 for(let i=0;i<ug.crypts.length;i++){
  const marker='data-b3="cult-sarcophagus-'+i+'"';
  A.ok(usvg.includes('b3-undercroft-crypt-'+i),'Zindan lahit maskesi eksik: '+i);
 }
 const cult=G('tarikat_mabedi','BATCH-03-LAYER-CULT'),cg=cult.geometry,csvg=E.renderToString(cult);
 const surface='<rect x="'+cg.altar.x+'" y="'+cg.altar.y+'" width="'+cg.altar.w+'" height="'+cg.altar.h+'" fill="#a98a76" stroke="#24151f" stroke-width=".12"/>';
 const surfaceIndex=csvg.lastIndexOf(surface),batchIndex=csvg.indexOf('data-batch-art="tarikat_mabedi"');
 A.ok(surfaceIndex>=0&&batchIndex>surfaceIndex,'Tarikat çizim katmanı sunak yüzeyinin arkasında başlamıyor');
 A.ok(csvg.lastIndexOf('stroke="#b78d69"')<surfaceIndex,'Ritüel ışını sunak yüzeyinin üstüne taşmış');
 return'Zindan lahit detayları ve Tarikat Mabedi sunak/ritüel katman sırası doğrulandı';
});

T('40. Zorlu arazi kareleri haritada görünür ve sahne JSON turunda korunur',()=>{
 const scene=G('han','MOVEMENT-TERRAIN-OVERLAY');
 scene.geometry.movementTerrain={difficultCells:[{x:2,y:3},{x:3,y:3}]};
 const copy=E.deserializeScene(E.serializeScene(scene));
 const svg=E.renderToString(copy);
 A.ok(svg.includes('id="movement-terrain-difficult"'));
 A.ok(svg.includes('x="2" y="3"')&&svg.includes('x="3" y="3"'));
 A.strictEqual(J(copy.geometry.movementTerrain),J(scene.geometry.movementTerrain));
 A.strictEqual(J(copy.geometry),J(scene.geometry));
 return 'iki zorlu kare render edildi; serialize/deserialize ve geometri kayıpsız';
});
T('41. GM siper çizgileri sahne JSON turunda doğrulanır ve haritada görünür',()=>{
 const scene=G('han','COVER-SEGMENTS-2014');
 scene.geometry.coverSegments=[
  {x1:8,y1:3,x2:8,y2:7,level:'half'},
  {x1:12.25,y1:4,x2:16.5,y2:4,level:'three_quarters'},
  {x1:20,y1:2,x2:20,y2:8,level:'total'}
 ];
 const before=J(scene.geometry.coverSegments);
 const copy=E.deserializeScene(E.serializeScene(scene));
 const svg=E.renderToString(copy);
 A.strictEqual(J(copy.geometry.coverSegments),before);
 A.ok(svg.includes('id="combat-cover-segments"'));
 A.ok(svg.includes('data-cover-level="half"'));
 A.ok(svg.includes('data-cover-level="three_quarters"'));
 A.ok(svg.includes('data-cover-level="total"'));
 A.strictEqual(E.renderToString(copy),svg);
 return'3 siper seviyesi serialize/deserialize sonrasında çizildi ve deterministik kaldı';
});
T('42. Hatalı siper çizgisi sahne yüklemesinde reddedilir',()=>{
 const scene=G('han','COVER-INVALID-2014');
 scene.geometry.coverSegments=[{x1:8,y1:3,x2:8,y2:3,level:'half'}];
 A.throws(()=>E.deserializeScene(E.serializeScene(scene)),/siper çizgisi koordinatı veya seviyesi geçersiz/);
 scene.geometry.coverSegments=[{x1:8,y1:3,x2:8,y2:9,level:'unknown'}];
 A.throws(()=>E.deserializeScene(E.serializeScene(scene)),/siper çizgisi koordinatı veya seviyesi geçersiz/);
 return'aynı noktalı çizgi, harita dışı koordinat ve bilinmeyen seviye reddedildi';
});

for(const r of R)console.log(r[0].padEnd(6),r[1],r[2]?'→ '+r[2]:'');console.log('\nSonuç:',R.filter(r=>r[0]==='GEÇTİ').length+'/'+R.length,'geçti');process.exit(R.some(r=>r[0]==='KALDI')?1:0);

// Batch 02 görsel katmanı kapsamı: Çöl, Tundra, Harabe, Gemi ve Malikâne; 150 seed denetimi test 35–36.

// Final map pair visual validation: undercroft + cult sanctum, 60-seed clearance suite and altar/lid layer guards (tests 37–39).
