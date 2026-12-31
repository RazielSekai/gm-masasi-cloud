'use strict';
const assert=require('node:assert/strict');
const E=require('./gm_scene_engine.js');

const ASSETS={manifestVersion:1,assets:[
 {assetId:'furniture.wood-table',version:'1.0.0',name:'Ahşap Masa',category:'mobilya',file:'assets/furniture/wood-table.webp',format:'webp',widthPx:512,heightPx:256,footprintW:2,footprintH:1,anchor:{x:.5,y:.5},defaultRotation:0,renderLayer:'fiziksel-nesne',variants:[{id:'oak',file:'assets/furniture/wood-table-oak.webp'},{id:'dark',file:'assets/furniture/wood-table-dark.webp'}],tags:['masa','mobilya'],gameplayProperties:{blocksMovement:true,interactable:true,supportsItems:true}},
 {assetId:'furniture.wooden-chair',version:'1.0.0',name:'Ahşap Sandalye',category:'mobilya',file:'assets/furniture/chair.png',format:'png',widthPx:256,heightPx:256,footprintW:1,footprintH:1,anchor:{x:.5,y:.5},defaultRotation:0,renderLayer:'fiziksel-nesne',variants:[],tags:['sandalye'],gameplayProperties:{blocksMovement:true,interactable:true}},
 {assetId:'furniture.wardrobe',version:'1.0.0',name:'Dolap',category:'mobilya',file:'assets/furniture/wardrobe.webp',format:'webp',widthPx:512,heightPx:512,footprintW:2,footprintH:2,anchor:{x:.5,y:.5},defaultRotation:0,renderLayer:'fiziksel-nesne',variants:[],tags:['dolap'],gameplayProperties:{blocksMovement:true,interactable:true}},
 {assetId:'decor.candle',version:'1.0.0',name:'Mum',category:'dekor',file:'assets/decor/candle.png',format:'png',widthPx:128,heightPx:256,footprintW:.25,footprintH:.35,anchor:{x:.5,y:.5},defaultRotation:0,renderLayer:'yuzey-esyasi',variants:[],tags:['mum'],gameplayProperties:{interactable:true}},
 {assetId:'decor.rug',version:'1.0.0',name:'Halı',category:'dekor',file:'assets/decor/rug.svg',format:'svg',widthPx:512,heightPx:256,footprintW:2,footprintH:1,anchor:{x:.5,y:.5},defaultRotation:0,renderLayer:'zemin-dekoru',variants:[],tags:['hali'],gameplayProperties:{walkable:true}},
 {assetId:'furniture.restricted-door',version:'1.0.0',name:'Sınırlı Dönen Kapı',category:'kapı',file:'assets/doors/door.png',format:'png',widthPx:512,heightPx:256,footprintW:1,footprintH:1,visualFootprintW:1.5,visualFootprintH:.5,anchor:{x:.5,y:.5},defaultRotation:0,allowedRotations:[0,90],placementType:'wall',renderLayer:'fiziksel-nesne',variants:[],stateOptions:['closed','open'],tags:['kapı'],gameplayProperties:{blocksMovement:true,blocksVision:true,providesCover:false,coverLevel:'none'}}
]};
const scene=(seed='ASSET-V1')=>E.generateScene({type:'han',seed});
let passed=0;
function test(name,fn){fn();passed++;process.stdout.write('GEÇTİ '+name+'\n')}

test('Yanıcılık asset manifestinde açık ve sunucu için tek anlamlı boolean olarak korunur',()=>{
 const raw={...ASSETS.assets[0],assetId:'test.flammable.wood',gameplayProperties:{...ASSETS.assets[0].gameplayProperties,flammable:true}};
 const manifest=E.validateAssetManifest({manifestVersion:1,assets:[raw]});
 const asset=manifest.assets.find(item=>item.assetId==='test.flammable.wood');
 assert.equal(asset.gameplayProperties.flammable,true);
 const notFlammable=E.validateAssetManifest({manifestVersion:1,assets:[{...ASSETS.assets[0],assetId:'test.not-flammable',gameplayProperties:{blocksMovement:true}}]});
 assert.equal(notFlammable.assets[0].gameplayProperties.flammable,false);
 const explicitlyFalse=E.validateAssetManifest({manifestVersion:1,assets:[{...ASSETS.assets[0],assetId:'test.explicit-false',gameplayProperties:{flammable:false}}]});
 assert.equal(explicitlyFalse.assets[0].gameplayProperties.flammable,false);
 assert.throws(()=>E.validateAssetManifest({manifestVersion:1,assets:[{...raw,gameplayProperties:{...raw.gameplayProperties,flammable:'yes'}}]}));
});

test('Asset manifest alanları doğrulanıyor ve normalize ediliyor',()=>{
 const m=E.validateAssetManifest(ASSETS);assert.equal(m.assets.length,6);assert.equal(m.assets[0].gameplayProperties.supportsItems,true);
 assert.equal(E.validateAssetManifest({manifestVersion:1,assets:[{...ASSETS.assets[0],tags:['ahşap','şömine']}]}).assets[0].tags[0],'ahşap');
 assert.throws(()=>E.validateAssetManifest({manifestVersion:1,assets:[{...ASSETS.assets[0],widthPx:512.5}]}),/boyutu/);
 assert.throws(()=>E.validateAssetManifest({manifestVersion:2,assets:[]}),/manifestVersion/);
 assert.throws(()=>E.validateAssetManifest({manifestVersion:1,assets:[{...ASSETS.assets[0],file:'../../secret.webp'}]}),/dosya yolu/);
 assert.throws(()=>E.validateAssetManifest({manifestVersion:1,assets:[{...ASSETS.assets[0],file:'https://evil.invalid/a.webp'}]}),/dosya yolu/);
 assert.throws(()=>E.validateAssetManifest({manifestVersion:1,assets:[ASSETS.assets[0],ASSETS.assets[0]]}),/yinelenen/);
});

test('Asset referansı, sürüm, varyant ve durum JSON içinde korunuyor',()=>{
 const s=scene();const t=E.addEntity(s,{kind:'object',assetId:'furniture.wood-table',assetVersion:'1.0.0',variant:'oak',state:{open:false,condition:'intact'},x:15,y:12},ASSETS);
 E.setEntityVariant(s,t.id,'dark',ASSETS);E.updateEntityState(s,t.id,{open:true,condition:'damaged'});
 E.setEntityState(s,t.id,{open:false,condition:'restored'});
 assert.equal(t.variant,'dark');assert.deepEqual(t.state,{open:false,condition:'restored'});
 assert.throws(()=>E.setEntityVariant(s,t.id,'missing',ASSETS),/bulunamadı/);
 const r=E.deserializeScene(E.serializeScene(s),{assets:ASSETS});
 assert.deepEqual(r.entities[0],t);assert.equal(r.entities[0].assetId,'furniture.wood-table');assert.equal(r.entities[0].assetVersion,'1.0.0');
 assert.throws(()=>E.deserializeScene(E.serializeScene(s)),/manifest/i);
 assert.throws(()=>E.addEntity(scene(),{kind:'object',assetId:'missing.table',assetVersion:'1.0.0',x:10,y:10},ASSETS),/bulunamadı/);
 assert.throws(()=>E.addEntity(scene(),{kind:'object',assetId:'furniture.wood-table',assetVersion:'9.9.9',x:10,y:10},ASSETS),/bulunamadı/);
 assert.throws(()=>E.addEntity(scene(),{kind:'object',assetId:'furniture.wood-table',assetVersion:'1.0.0',variant:'unknown',x:10,y:10},ASSETS),/varyant/);
});

test('PNG, WebP ve SVG asset referansları SVG içinde güvenli biçimde çiziliyor',()=>{
 const s=scene();E.addEntity(s,{kind:'object',assetId:'furniture.wood-table',assetVersion:'1.0.0',variant:'oak',name:'Masa',x:15,y:12},ASSETS);
 E.addEntity(s,{kind:'object',assetId:'decor.candle',assetVersion:'1.0.0',x:15,y:12},ASSETS);
 E.addEntity(s,{kind:'object',assetId:'decor.rug',assetVersion:'1.0.0',x:15,y:12},ASSETS);
 const svg=E.renderToString(s,{assets:ASSETS});
 assert.ok(svg.includes('href="assets/furniture/wood-table-oak.webp"'));
 assert.ok(svg.includes('href="assets/decor/candle.png"'));
 assert.ok(svg.includes('href="assets/decor/rug.svg"'));
 assert.ok(svg.includes('data-asset-version="1.0.0"'));
 assert.ok(svg.indexOf('decor.rug')<svg.indexOf('furniture.wood-table'));
});

test('Footprint harita sınırını denetliyor, 90 derece ve serbest dönüş destekleniyor',()=>{
 const s=scene();const t=E.addEntity(s,{kind:'object',assetId:'furniture.wood-table',assetVersion:'1.0.0',x:10,y:10,rotation:90},ASSETS);
 assert.equal(t.rotation,90);assert.ok(E.renderToString(s,{assets:ASSETS}).includes('rotate(90)'));
 E.moveEntity(s,t.id,{x:12.25,y:10.5,rotation:45},ASSETS);assert.equal(t.rotation,45);
 assert.throws(()=>E.addEntity(scene(),{kind:'object',assetId:'furniture.wood-table',assetVersion:'1.0.0',x:.5,y:.5},ASSETS),/sınırlarını/);
});

test('1×1, 2×1 ve 2×2 hücre footprint ölçüleri birbirinden bağımsız korunuyor',()=>{
 const s=scene();
 const chair=E.addEntity(s,{kind:'object',assetId:'furniture.wooden-chair',assetVersion:'1.0.0',x:5,y:5},ASSETS);
 const table=E.addEntity(s,{kind:'object',assetId:'furniture.wood-table',assetVersion:'1.0.0',x:10,y:10},ASSETS);
 const wardrobe=E.addEntity(s,{kind:'object',assetId:'furniture.wardrobe',assetVersion:'1.0.0',x:16,y:16},ASSETS);
 assert.deepEqual([E.resolveAsset(ASSETS,chair.assetId,chair.assetVersion).footprintW,E.resolveAsset(ASSETS,chair.assetId,chair.assetVersion).footprintH],[1,1]);
 assert.deepEqual([E.resolveAsset(ASSETS,table.assetId,table.assetVersion).footprintW,E.resolveAsset(ASSETS,table.assetId,table.assetVersion).footprintH],[2,1]);
 assert.deepEqual([E.resolveAsset(ASSETS,wardrobe.assetId,wardrobe.assetVersion).footprintW,E.resolveAsset(ASSETS,wardrobe.assetId,wardrobe.assetVersion).footprintH],[2,2]);
 assert.throws(()=>E.addEntity(scene(),{kind:'object',assetId:'furniture.wardrobe',assetVersion:'1.0.0',x:.5,y:.5},ASSETS),/sınırlarını/);
});
test('Fiziksel çarpışma engelleniyor, dekoratif üst üste binme serbest',()=>{
 const s=scene();const a=E.addEntity(s,{kind:'object',assetId:'furniture.wood-table',assetVersion:'1.0.0',x:10,y:10},ASSETS);
 assert.throws(()=>E.addEntity(s,{kind:'object',assetId:'furniture.wood-table',assetVersion:'1.0.0',x:11,y:10},ASSETS),/çarpışan footprint/);
 const b=E.addEntity(s,{kind:'object',assetId:'decor.rug',assetVersion:'1.0.0',x:10,y:10},ASSETS);assert.ok(b);
 const other=E.addEntity(s,{kind:'object',assetId:'furniture.wood-table',assetVersion:'1.0.0',x:20,y:10},ASSETS);
 assert.throws(()=>E.moveEntity(s,other.id,{x:10.5,y:10},ASSETS),/çarpışan footprint/);
 assert.equal(other.x,20);assert.equal(other.y,10);
});

test('Yüzeye eşya bağlama, ebeveyn taşıma, ayırma ve silme koruması',()=>{
 const s=scene();const table=E.addEntity(s,{kind:'object',assetId:'furniture.wood-table',assetVersion:'1.0.0',x:20,y:15},ASSETS);
 const candle=E.addEntity(s,{kind:'object',assetId:'decor.candle',assetVersion:'1.0.0',x:19,y:15},ASSETS);
 E.attachEntity(s,candle.id,table.id,{x:.4,y:0},ASSETS);
 assert.equal(candle.surfaceId,table.id);assert.deepEqual(E.getEntityWorldPose(s,candle.id),{x:20.4,y:15,rotation:0});
 E.moveEntity(s,table.id,{x:23,y:16},ASSETS);assert.deepEqual(E.getEntityWorldPose(s,candle.id),{x:23.4,y:16,rotation:0});
 assert.throws(()=>E.removeEntity(s,table.id),/bağlı eşyaları/);
 const restored=E.deserializeScene(E.serializeScene(s),{assets:ASSETS});assert.equal(E.getEntityWorldPose(restored,candle.id).x,23.4);
 E.detachEntity(s,candle.id,ASSETS);assert.equal(candle.parentId,undefined);assert.equal(candle.surfaceId,undefined);assert.deepEqual([candle.x,candle.y],[23.4,16]);
 E.removeEntity(s,table.id);
});

test('Geçersiz yüzey ilişkileri ve ilişki döngüsü reddediliyor',()=>{
 const s=scene();const a=E.addEntity(s,{kind:'object',assetId:'furniture.wood-table',assetVersion:'1.0.0',x:12,y:12},ASSETS);
 const c=E.addEntity(s,{kind:'object',assetId:'decor.candle',assetVersion:'1.0.0',x:12,y:12},ASSETS);
 const rug=E.addEntity(s,{kind:'object',assetId:'decor.rug',assetVersion:'1.0.0',x:20,y:12},ASSETS);
 const b=E.addEntity(s,{kind:'object',assetId:'furniture.wood-table',assetVersion:'1.0.0',x:25,y:12},ASSETS);
 assert.throws(()=>E.attachEntity(s,c.id,rug.id,{x:0,y:0},ASSETS),/eşya destekleyen bir yüzey/);
 E.attachEntity(s,a.id,b.id,{x:0,y:0},ASSETS);
 assert.throws(()=>E.attachEntity(s,b.id,a.id,{x:0,y:0},ASSETS),/Döngüsel/);
});

test('Kaynak kütüphane metadata alanları korunuyor ve dönüş/durum seçenekleri doğrulanıyor',()=>{
 const s=scene();
 const door=E.addEntity(s,{kind:'object',assetId:'furniture.restricted-door',assetVersion:'1.0.0',x:10,y:10,rotation:90,state:{assetState:'closed'}},ASSETS);
 const asset=E.resolveAsset(ASSETS,door.assetId,door.assetVersion);
 assert.equal(asset.visualFootprintW,1.5);assert.equal(asset.visualFootprintH,.5);
 assert.equal(asset.placementType,'wall');assert.deepEqual(asset.allowedRotations,[0,90]);
 assert.deepEqual(asset.stateOptions,['closed','open']);assert.equal(asset.gameplayProperties.coverLevel,'none');
 assert.throws(()=>E.addEntity(scene(),{kind:'object',assetId:'furniture.restricted-door',assetVersion:'1.0.0',x:10,y:10,rotation:45},ASSETS),/izin verilmeyen dönüş/);
 assert.throws(()=>E.addEntity(scene(),{kind:'object',assetId:'furniture.restricted-door',assetVersion:'1.0.0',x:10,y:10,state:{assetState:'ajar'}},ASSETS),/durum desteklenmiyor/);
 E.updateEntityState(s,door.id,{assetState:'open'},ASSETS);assert.equal(door.state.assetState,'open');
 assert.throws(()=>E.updateEntityState(s,door.id,{assetState:'ajar'},ASSETS),/durum desteklenmiyor/);
 const html=E.renderToString(s,{assets:ASSETS,assetBaseUrl:'https://test-project.supabase.co/storage/v1/object/public/gm-scene-assets/'});
 assert.ok(html.includes('href="https://test-project.supabase.co/storage/v1/object/public/gm-scene-assets/assets/doors/door.png"'));
 assert.ok(html.includes('width="1.5" height="0.5"'));
 assert.throws(()=>E.renderToString(s,{assets:ASSETS,assetBaseUrl:'https://evil.invalid/assets/'}),/izin verilen Storage bucket/);
});

test('Eski v1 sahne ve gömülü SVG nesne kayıtları aynen çalışıyor',()=>{
 const s=scene();const chest=E.addEntity(s,{kind:'object',type:'chest',name:'Eski sandık',x:4,y:5});
 const loaded=E.deserializeScene(E.serializeScene(s));
 assert.deepEqual(loaded.entities[0],chest);assert.ok(E.renderToString(loaded).includes('data-id="e-1"'));
});

test('Özgün kaynak metadata kayıpsız korunuyor ve 32 KiB sınırı uygulanıyor',()=>{
 const sourceMetadata={library:{id:'gm-masasi-object-library',version:'1.2.0'},sourceAsset:{equipmentType:'furniture',doorState:'closed',qaMetrics:{visibleCoveragePct:51.1}}};
 const input={manifestVersion:1,assets:[{...ASSETS.assets[0],sourceMetadata}]};
 const normalized=E.validateAssetManifest(input).assets[0];
 assert.deepEqual(normalized.sourceMetadata,sourceMetadata);
 assert.throws(()=>E.validateAssetManifest({manifestVersion:1,assets:[{...ASSETS.assets[0],sourceMetadata:[]}]}),/sourceMetadata/);
 assert.throws(()=>E.validateAssetManifest({manifestVersion:1,assets:[{...ASSETS.assets[0],sourceMetadata:{raw:'x'.repeat(32769)}}]}),/32 KiB/);
});


test('Görsel footprint fiziksel footprintten bağımsız denetleniyor ve zemin katmanı serbestçe katmanlanıyor',()=>{
 const wide={assetId:'decor.wide-prop',version:'1.0.0',name:'Geniş Dekor',category:'dekor',file:'assets/decor/wide.png',format:'png',widthPx:512,heightPx:512,footprintW:1,footprintH:1,visualFootprintW:2.5,visualFootprintH:2.5,anchor:{x:.5,y:.5},defaultRotation:0,renderLayer:'fiziksel-nesne',variants:[],tags:['dekor'],gameplayProperties:{blocksMovement:false}};
 const manifest={manifestVersion:1,assets:[...ASSETS.assets,wide]};
 const s=scene();
 E.addEntity(s,{kind:'object',assetId:wide.assetId,assetVersion:wide.version,x:10,y:10},manifest);
 E.addEntity(s,{kind:'object',assetId:wide.assetId,assetVersion:wide.version,x:11.5,y:10},manifest);
 const audit=E.auditScenePlacements(s,manifest);
 assert.equal(audit.checkedEntityCount,2);
 assert.equal(audit.issues.length,1);
 assert.equal(audit.issues[0].code,'visual-overlap');
 const rug=E.addEntity(s,{kind:'object',assetId:'decor.rug',assetVersion:'1.0.0',x:10,y:10},manifest);
 assert.ok(rug);
 assert.equal(E.auditScenePlacements(s,manifest).issues.length,1);
});

test('Deterministik boş konum araması görsel çakışmadan kaçıyor',()=>{
 const wide={assetId:'decor.wide-prop',version:'1.0.0',name:'Geniş Dekor',category:'dekor',file:'assets/decor/wide.png',format:'png',widthPx:512,heightPx:512,footprintW:1,footprintH:1,visualFootprintW:2.5,visualFootprintH:2.5,anchor:{x:.5,y:.5},defaultRotation:0,renderLayer:'fiziksel-nesne',variants:[],tags:['dekor'],gameplayProperties:{blocksMovement:false}};
 const manifest={manifestVersion:1,assets:[...ASSETS.assets,wide]};
 const s=scene();
 E.addEntity(s,{kind:'object',assetId:wide.assetId,assetVersion:wide.version,x:10,y:10},manifest);
 const request={kind:'object',assetId:wide.assetId,assetVersion:wide.version,x:10,y:10};
 const a=E.findFreePlacement(s,request,manifest,{step:.5,maxRadius:5});
 const b=E.findFreePlacement(s,request,manifest,{step:.5,maxRadius:5});
 assert.deepEqual(a,b);
 assert.ok(a);
 const copy=JSON.parse(JSON.stringify(s));
 E.addEntity(copy,{...request,id:'e-placement-probe',...a},manifest);
 assert.equal(E.auditScenePlacements(copy,manifest).issues.length,0);
});

test('Görsel footprint harita sınırının dışına taşamaz',()=>{
 const wide={assetId:'decor.wide-edge',version:'1.0.0',name:'Geniş Kenar Dekoru',category:'dekor',file:'assets/decor/edge.png',format:'png',widthPx:512,heightPx:512,footprintW:1,footprintH:1,visualFootprintW:2.5,visualFootprintH:2.5,anchor:{x:.5,y:.5},defaultRotation:0,renderLayer:'fiziksel-nesne',variants:[],tags:['dekor'],gameplayProperties:{blocksMovement:false}};
 const manifest={manifestVersion:1,assets:[...ASSETS.assets,wide]};
 assert.throws(()=>E.addEntity(scene(),{kind:'object',assetId:wide.assetId,assetVersion:wide.version,x:.5,y:.5},manifest),/görsel footprint alanı/);
});


test('Otomatik yerleşim yol, koridor ve giriş açıklıklarını koruyor',()=>{
 const r=scene('PROTECTED-ROUTES');
 r.geometry.road=[{x:3,y:8},{x:34,y:8}];
 r.geometry.entrances=[{x:3,y:8}];
 const request={kind:'object',assetId:'furniture.wood-table',assetVersion:'1.0.0',x:18,y:8};
 const blocked=E.auditScenePlacements({...r,entities:[{id:'e-route',kind:'object',assetId:request.assetId,assetVersion:request.assetVersion,x:18,y:8,rotation:0}]},ASSETS);
 assert.ok(blocked.issues.some(issue=>issue.code==='protected-route'));
 const candidate=E.findFreePlacement(r,request,ASSETS,{step:.5,maxRadius:5});
 assert.ok(candidate);
 assert.ok(Math.abs(candidate.y-8)>1.9||candidate.x<1.5||candidate.x>38.5);
 const copy=JSON.parse(JSON.stringify(r));
 E.addEntity(copy,{...request,id:'e-placement-probe',...candidate},ASSETS);
 assert.equal(E.auditScenePlacements(copy,ASSETS).issues.length,0);
});

test('Grid tabanlı zindanlarda duvar ve koridor hücreleri otomatik yerleşime kapalı',()=>{
 const r=scene('GRID-PROTECTED');
 r.geometry.grid=Array.from({length:r.height},()=>'.'.repeat(r.width));
 const row=r.geometry.grid[9].split('');row[10]=',';r.geometry.grid[9]=row.join('');
 const request={kind:'object',assetId:'furniture.wood-table',assetVersion:'1.0.0',x:10.5,y:9.5};
 const blocked=E.auditScenePlacements({...r,entities:[{id:'e-grid',kind:'object',assetId:request.assetId,assetVersion:request.assetVersion,x:10.5,y:9.5,rotation:0}]},ASSETS);
 assert.ok(blocked.issues.some(issue=>issue.code==='protected-corridor'));
 const candidate=E.findFreePlacement(r,request,ASSETS,{step:.5,maxRadius:4});
 assert.ok(candidate);
 const copy=JSON.parse(JSON.stringify(r));
 E.addEntity(copy,{...request,id:'e-placement-probe',...candidate},ASSETS);
 assert.equal(E.auditScenePlacements(copy,ASSETS).issues.length,0);
});

test('Duvar ve duvar askısı objeleri yalnızca gerçek duvar çizgisine temas ettiğinde geçerli',()=>{
 for(const placementType of ['wall','wall_mount']){
  const asset={...ASSETS.assets[5],assetId:'profile.'+placementType,placementType};
  const manifest={manifestVersion:1,assets:[asset]};
  const onWall=scene('WALL-VALID-'+placementType);
  onWall.geometry={walls:[[3,8,37,8]]};
  const request={kind:'object',assetId:asset.assetId,assetVersion:asset.version,x:15,y:8};
  assert.equal(E.findFreePlacement(onWall,request,manifest),null,'Duvar objesi otomatik konumlandırılmamalı');
  E.addEntity(onWall,{...request,id:'e-on-wall'},manifest);
  assert.equal(E.auditScenePlacements(onWall,manifest).issues.length,0,'Duvar çizgisine temas eden obje geçerli olmalı');

  const away=scene('WALL-AWAY-'+placementType);
  away.geometry={walls:[[3,8,37,8]]};
  E.addEntity(away,{...request,id:'e-away',y:14},manifest);
  assert.ok(E.auditScenePlacements(away,manifest).issues.some(issue=>issue.code==='wall-surface-mismatch'));

  const rectangle=scene('WALL-RECT-'+placementType);
  rectangle.geometry={wall:{x:5,y:5,w:20,h:10}};
  E.addEntity(rectangle,{...request,id:'e-wall-rect',x:5,y:10},manifest);
  assert.equal(E.auditScenePlacements(rectangle,manifest).issues.length,0,'Dikdörtgen duvar sınırı da tanınmalı');
 }
});

test('Güverte objeleri güverte alanı içinde doğrulanıyor ancak otomatik yerleştirilmiyor',()=>{
 const deckAsset={...ASSETS.assets[0],assetId:'profile.deck-crate',placementType:'deck'};
 const manifest={manifestVersion:1,assets:[deckAsset]};
 const s=scene('DECK-VALID');
 s.geometry={deck:{x:5,y:5,w:20,h:15}};
 const request={kind:'object',assetId:deckAsset.assetId,assetVersion:deckAsset.version,x:15,y:10};
 assert.equal(E.findFreePlacement(s,request,manifest),null,'Güverte objesi otomatik konumlandırılmamalı');
 E.addEntity(s,{...request,id:'e-deck-in'},manifest);
 assert.equal(E.auditScenePlacements(s,manifest).issues.length,0,'Güverte alanı içindeki obje geçerli olmalı');

 const outside=scene('DECK-OUTSIDE');
 outside.geometry={deck:{x:5,y:5,w:20,h:15}};
 E.addEntity(outside,{...request,id:'e-deck-out',x:4},manifest);
 assert.ok(E.auditScenePlacements(outside,manifest).issues.some(issue=>issue.code==='deck-surface-mismatch'));

 const noDeck=scene('DECK-MISSING');
 noDeck.geometry={};
 E.addEntity(noDeck,{...request,id:'e-deck-missing'},manifest);
 assert.ok(E.auditScenePlacements(noDeck,manifest).issues.some(issue=>issue.code==='deck-surface-unavailable'));
});

test('Su türündeki nesneler otomatik yerleştirilmez ve yüzey yoksa açıkça uyarılır',()=>{
 const boat={...ASSETS.assets[0],assetId:'profile.water',placementType:'water'};
 const manifest={manifestVersion:1,assets:[boat]};
 const r=scene('NO-RANDOM-WATER');
 const request={kind:'object',assetId:boat.assetId,assetVersion:boat.version,x:10,y:10};
 assert.equal(E.findFreePlacement(r,request,manifest),null);
 E.addEntity(r,{...request,id:'e-water-without-surface'},manifest);
 assert.ok(E.auditScenePlacements(r,manifest).issues.some(issue=>issue.code==='water-surface-unavailable'));
});


test('Yoğun objeli han yerleşimi çoklu seed altında çakışmasız ve deterministik kalıyor',()=>{
 function buildDense(seed){
  const r=scene(seed);
  const kinds=['furniture.wooden-chair','furniture.wood-table','furniture.wardrobe'];
  const placements=[];
  for(let i=0;i<12;i++){
   const assetId=kinds[i%kinds.length];
   const request={kind:'object',assetId,assetVersion:'1.0.0',x:Math.floor(r.width/2),y:Math.floor(r.height/2)};
   const candidate=E.findFreePlacement(r,request,ASSETS,{step:.5,maxRadius:8,maxCandidates:1800});
   assert.ok(candidate,'Yoğun yerleşimde boş konum bulunmalı: '+seed+'/'+i);
   const placed=E.addEntity(r,{...request,id:'e-dense-'+i,...candidate},ASSETS);
   placements.push({assetId:placed.assetId,x:placed.x,y:placed.y,rotation:placed.rotation});
   const audit=E.auditScenePlacements(r,ASSETS);
   assert.equal(audit.issues.length,0,'Yerleşim denetimi temiz olmalı: '+seed+'/'+i);
  }
  return placements;
 }
 for(const seed of ['DENSE-INN-A','DENSE-INN-B']){
  const first=buildDense(seed);
  const second=buildDense(seed);
  assert.deepEqual(first,second,'Aynı seed aynı yerleşimleri üretmeli: '+seed);
  assert.equal(first.length,12);
 }
});

test('Gemi, malikâne ve kale üreticilerinin gerçek duvar çizgileri doğrulanıyor',()=>{
 for(const type of ['gemi','malikane','kale']){
  for(const placementType of ['wall','wall_mount']){
   const s=E.generateScene({type,seed:'REAL-WALL-'+type+'-'+placementType});
   const segment=(s.geometry.walls||[]).find(line=>Array.isArray(line)&&line.length===4&&line.every(Number.isFinite));
   assert.ok(segment,type+' üreticisi duvar segmenti vermeli');
   const asset={...ASSETS.assets[5],assetId:'real.'+type+'.'+placementType,placementType};
   const manifest={manifestVersion:1,assets:[asset]};
   const x=(segment[0]+segment[2])/2,y=(segment[1]+segment[3])/2;
   E.addEntity(s,{kind:'object',id:'e-real-wall',assetId:asset.assetId,assetVersion:asset.version,x,y},manifest);
   assert.equal(E.auditScenePlacements(s,manifest).issues.length,0,type+'/'+placementType+' duvar segmenti kabul edilmeli');
  }
 }
});

test('Kale kapı açıklığı, çevre duvar dikdörtgeninin yedek kenarıyla kapatılmıyor',()=>{
 const s=E.generateScene({type:'kale',seed:'FORTRESS-GATE-GAP'});
 const asset={...ASSETS.assets[5],assetId:'real.fortress.gate-panel',placementType:'wall'};
 const manifest={manifestVersion:1,assets:[asset]};
 const gate=s.geometry.gate,wall=s.geometry.wall;
 const request={kind:'object',assetId:asset.assetId,assetVersion:asset.version,x:gate.x+gate.w/2,y:wall.y+wall.h};
 E.addEntity(s,{...request,id:'e-gate-gap'},manifest);
 const audit=E.auditScenePlacements(s,manifest);
 assert.ok(audit.issues.some(issue=>issue.code==='wall-surface-mismatch'),'Kapı açıklığı duvar yüzeyi sayılmamalı');
});

test('Gemi üreticisinin gerçek deck alanı güverte nesneleri için kullanılıyor',()=>{
 const s=E.generateScene({type:'gemi',seed:'REAL-DECK-SURFACE'});
 const deck=s.geometry.deck;
 assert.ok(deck&&Number.isFinite(deck.x)&&Number.isFinite(deck.y)&&Number.isFinite(deck.w)&&Number.isFinite(deck.h));
 const asset={...ASSETS.assets[0],assetId:'real.ship.deck-crate',placementType:'deck'};
 const manifest={manifestVersion:1,assets:[asset]};
 const request={kind:'object',assetId:asset.assetId,assetVersion:asset.version,x:deck.x+deck.w/2,y:deck.y+deck.h/2};
 E.addEntity(s,{...request,id:'e-real-deck'},manifest);
 assert.equal(E.auditScenePlacements(s,manifest).issues.length,0);
 const outside=E.generateScene({type:'gemi',seed:'REAL-DECK-OUTSIDE'});
 const outsideDeck=outside.geometry.deck;
 E.addEntity(outside,{...request,id:'e-real-deck-out',x:outsideDeck.x-1.5,y:outsideDeck.y+outsideDeck.h/2},manifest);
 assert.ok(E.auditScenePlacements(outside,manifest).issues.some(issue=>issue.code==='deck-surface-mismatch'));
});

test('Tekneler yalnızca doğrulanmış liman su yüzeyinin içinde geçerli',()=>{
 const boat={...ASSETS.assets[0],assetId:'vessel.test-boat',placementType:'water'};
 const manifest={manifestVersion:1,assets:[boat]};
 const harbor=E.generateScene({type:'liman',seed:'REAL-HARBOR-WATER'});
 const water=harbor.geometry.water;
 assert.ok(water&&Number.isFinite(water.x)&&Number.isFinite(water.y)&&Number.isFinite(water.w)&&Number.isFinite(water.h));
 const request={kind:'object',assetId:boat.assetId,assetVersion:boat.version,x:water.x+water.w/2,y:water.y+water.h/2};
 assert.equal(E.findFreePlacement(harbor,request,manifest),null,'Tekne otomatik yerleştirilmemeli');
 E.addEntity(harbor,{...request,id:'e-boat-water'},manifest);
 assert.equal(E.auditScenePlacements(harbor,manifest).issues.length,0,'Su alanının içindeki tekne geçerli olmalı');

 const quay=E.generateScene({type:'liman',seed:'REAL-HARBOR-QUAY'});
 const quayWater=quay.geometry.water;
 E.addEntity(quay,{...request,id:'e-boat-quay',x:quayWater.x+quayWater.w+.7,y:quayWater.y+quayWater.h/2},manifest);
 assert.ok(E.auditScenePlacements(quay,manifest).issues.some(issue=>issue.code==='water-surface-mismatch'),'Rıhtıma taşan tekne uyarı almalı');

 const noWater=E.generateScene({type:'han',seed:'NO-WATER-SURFACE'});
 E.addEntity(noWater,{...request,id:'e-boat-no-water',x:10,y:10},manifest);
 assert.ok(E.auditScenePlacements(noWater,manifest).issues.some(issue=>issue.code==='water-surface-unavailable'),'Su geometrisi olmayan mekân tekneyi geçerli saymamalı');
});

test('Çatı ve tavan objeleri için yüzey kuralı yoksa güvenli hata veriliyor',()=>{
 for(const placementType of ['roof','ceiling']){
  const asset={...ASSETS.assets[5],assetId:'profile.'+placementType,placementType};
  const manifest={manifestVersion:1,assets:[asset]};
  const r=scene('NON-FLOOR-'+placementType);
  const request={kind:'object',assetId:asset.assetId,assetVersion:asset.version,x:10,y:10};
  assert.equal(E.findFreePlacement(r,request,manifest),null,placementType+' için otomatik zemin konumu olmamalı');
  const manuallyPlaced=E.addEntity(r,{...request,id:'e-profile'},manifest);
  assert.ok(manuallyPlaced);
  assert.ok(E.auditScenePlacements(r,manifest).issues.some(issue=>issue.code==='unsupported-placement-type'));
 }
});
process.stdout.write('\n'+passed+'/25 asset yerleşim kabul testi başarılı.\n');
