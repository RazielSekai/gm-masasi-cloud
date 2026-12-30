'use strict';
const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
const engineSource=fs.readFileSync(require.resolve('./gm_scene_engine.js'),'utf8').trim();
const html=fs.readFileSync(require.resolve('../s02/GM_Masasi_A16_35_1_S02_V5_LIVE_STANDALONE.html'),'utf8');
const marker='/* GM Masası V5 standalone bundle: gm_scene/gm_scene_engine.js */';
const start=html.indexOf(marker);
assert.notEqual(start,-1,'standalone embedded engine marker missing');
const end=html.indexOf('window.GMSceneAssetManifest=',start);
assert.notEqual(end,-1,'standalone manifest bootstrap missing');
const embedded=html.slice(start+marker.length,end).trim();
assert.equal(embedded,engineSource,'standalone engine must be byte-identical to canonical gm_scene_engine.js');
let scriptCount=0;
for(const match of html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)){
  const attributes=match[1]||'';
  const type=attributes.match(/\btype\s*=\s*["']([^"']+)["']/i)?.[1]||'';
  if(type&&!/(?:javascript|ecmascript)/i.test(type))continue;
  const code=match[2]||'';
  if(!code.trim())continue;
  new vm.Script(code,{filename:'standalone-inline-'+(++scriptCount)+'.js'});
}
assert.ok(scriptCount>=2,'expected both embedded engine and application scripts to parse');
const context={TextEncoder:require('node:util').TextEncoder};context.window=context;
vm.runInNewContext(html.slice(start+marker.length,end)+'window.GMSceneAssetManifest=window.GMSceneAssetManifest||{manifestVersion:1,assets:[]};',context);
assert.equal(context.GMSceneEngine.version,'1.8.0');
assert.equal(Object.keys(context.GMSceneEngine.TYPES).length,23);
assert.equal(context.GMSceneAssetManifest.manifestVersion,1);
assert.ok(['kale','maden','kanalizasyon','buyucu_kulesi','bataklik','col','tundra','harabe','gemi','malikane','kale_alti_zindan','tarikat_mabedi'].every(key=>context.GMSceneEngine.TYPES[key]));
const contract={manifestVersion:1,assets:[{
  assetId:'ui.test-wall-door',version:'1.0.0',name:'Duvar Kapısı',category:'mimari',
  file:'assets/ui.test-wall-door/1.0.0/door.png',format:'png',widthPx:512,heightPx:512,
  footprintW:1,footprintH:1,visualFootprintW:1.5,visualFootprintH:.5,
  anchor:{x:.5,y:.5},defaultRotation:0,allowedRotations:[0,90],placementType:'wall',
  renderLayer:'fiziksel-nesne',variants:[],stateOptions:['closed','open'],tags:['kapı'],
  gameplayProperties:{blocksMovement:true,blocksVision:true,providesCover:false},
  sourceMetadata:{library:{version:'1.2.0'},sourceAsset:{qaMetrics:{visibleCoveragePct:51.1},doorState:'closed'}}
}]};
const assetScene=context.GMSceneEngine.generateScene({type:'han',seed:'STANDALONE-ASSET-CONTRACT'});
const door=context.GMSceneEngine.addEntity(assetScene,{kind:'object',assetId:'ui.test-wall-door',assetVersion:'1.0.0',x:8,y:8},contract);
assert.equal(context.GMSceneEngine.resolveAsset(contract,door.assetId,door.assetVersion).placementType,'wall');
assert.equal(JSON.stringify(context.GMSceneEngine.resolveAsset(contract,door.assetId,door.assetVersion).sourceMetadata),JSON.stringify(contract.assets[0].sourceMetadata));
assert.throws(()=>context.GMSceneEngine.moveEntity(assetScene,door.id,{x:8,y:8,rotation:45},contract),/izin verilmeyen dönüş/);
const storageBase='https://test-project.supabase.co/storage/v1/object/public/gm-scene-assets/';
assert.ok(context.GMSceneEngine.renderToString(assetScene,{assets:contract,assetBaseUrl:storageBase}).includes(storageBase+'assets/ui.test-wall-door/1.0.0/door.png'));

const legacy=context.GMSceneEngine.generateScene({type:'han',seed:'STANDALONE-PARITY'});
context.GMSceneEngine.addEntity(legacy,{kind:'object',type:'chest',name:'Sandık',x:3,y:4});
assert.ok(context.GMSceneEngine.renderToString(legacy,{assets:context.GMSceneAssetManifest}).includes('data-id="e-1"'));
assert.ok(html.includes('id="v5SceneAssetCategory"'));
assert.ok(html.includes('id="v5ScenePlacementFilter"'));
assert.ok(html.includes('id="v5SceneAssetPreview"'));
assert.ok(html.includes('window.GMSceneAssetBaseUrl='));
assert.ok(html.includes('assetBaseUrl:window.GMSceneAssetBaseUrl'));
assert.ok(html.includes('data-v5-scene-state-option'));
assert.ok(html.includes('engine.resolveAssetUrl(asset.file,window.GMSceneAssetBaseUrl||\'\')'));
assert.ok(html.includes('id="v5SceneAssetSearch"'));
assert.ok(html.includes('id="v5SceneEntityAsset"'));
assert.ok(html.includes('data-v5-scene-rotation'));
assert.ok(html.includes('data-v5-scene-variant'));
assert.ok(html.includes('data-v5-scene-state-apply'));
assert.ok(html.includes('window.GMSceneEngine.setEntityVariant'));
assert.ok(html.includes('window.GMSceneEngine.setEntityState'));
assert.ok(html.includes('window.GMSceneEngine.addEntity(v5SceneState.scene,entityInput,manifest)'));
assert.ok(html.includes('window.GMSceneEngine.deserializeScene(JSON.stringify(data.scene),{assets:window.GMSceneAssetManifest})'));
assert.ok(!html.includes("const objectType=kind==='object'?'chest':undefined;"));
assert.ok(html.includes('Yirmi üç deterministik mekân türü.'));
process.stdout.write('GEÇTİ Standalone motorda ana motorla bayt düzeyinde sürüm eşitliği; 23 mekân, eski nesne, asset kategori/arama/seçim ve döndürme kontrolleri doğrulandı.\n');
