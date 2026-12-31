'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.join(__dirname, '../..');
const dataPath = path.join(root, 'equipment2014/ordinary-equipment.v1.json');
const htmlPath = path.join(root, 's02/GM_Masasi_A16_35_1_S02_V5_LIVE_STANDALONE.html');

const catalog = JSON.parse(fs.readFileSync(dataPath, 'utf8'));
const html = fs.readFileSync(htmlPath, 'utf8');

function itemNamed(name) {
  const found = catalog.items.find((item) => item.name === name);
  assert.ok(found, `Kanguen sıradan eşya kataloğunda "${name}" bulunmalı.`);
  return found;
}

test('ordinary equipment catalogue preserves its canonical source and unique PHB IDs', () => {
  assert.equal(catalog.ruleset, 'D&D 5e 2014');
  assert.equal(catalog.locale, 'tr-TR');
  assert.equal(catalog.source.gitBlobSha, '584120bf97003eccf2f4bf5a515a34873b3b87f0');
  assert.equal(catalog.catalogCount, 144);
  assert.equal(catalog.items.length, catalog.catalogCount);
  const ids = catalog.items.map((item) => item.id);
  assert.equal(new Set(ids).size, ids.length);
  for (const item of catalog.items) {
    assert.match(item.id, /^phb:(gear|trade)-[a-z0-9-]{1,56}$/);
    assert.equal(item.category, 'gear');
    assert.equal(item.slot, 'bag');
    assert.ok(item.name);
    assert.ok(item.value);
    assert.equal(item.magic, false);
  }
});

test('adventuring gear retains prices, weights and item rules', () => {
  const acid = itemNamed('Asit (şişe)');
  assert.equal(acid.value, '25 gp');
  assert.equal(acid.weight, 1);
  assert.equal(acid.weightKnown, true);
  assert.match(acid.rulesSummary, /2d6 asit hasarı/);

  const alchemistFire = itemNamed('Simyacı Ateşi (matara)');
  assert.equal(alchemistFire.value, '50 gp');
  assert.match(alchemistFire.rulesSummary, /1d4 ateş hasarı/);

  const thievesTools = itemNamed('Hırsızlık aletleri');
  assert.equal(thievesTools.toolProficiencyType, 'Uzman Aletleri');
  assert.match(thievesTools.rulesSummary, /kilitleri açmak/);
});

test('container capacity table is preserved as metadata rather than claimed as active enforcement', () => {
  const containers = catalog.items.filter((item) => item.containerCapacityDescription);
  assert.equal(containers.length, 12);
  assert.match(itemNamed('Sırt çantası').containerCapacityDescription, /30 pound/);
  assert.match(itemNamed('Sandık').containerCapacityDescription, /300 pound/);
  assert.match(itemNamed('Kova').containerCapacityDescription, /3 gallon/);
  assert.equal(itemNamed('Sırt çantası').weight, 5);
  assert.equal(itemNamed('Sırt çantası').weightKnown, true);
});

test('tools and trade goods remain distinct ordinary inventory records', () => {
  const tools = catalog.items.filter((item) => item.sourceSection === 'Aletler' || item.sourceSection === 'Macera Tertibatı + Aletler');
  const trade = catalog.items.filter((item) => item.sourceSection === 'Ticari Mallar');
  assert.equal(tools.length, 35);
  assert.equal(trade.length, 13);
  assert.equal(itemNamed('Zar seti').catalogGroup, 'Oyun Setleri');
  assert.equal(itemNamed('Zar seti').sourceSection, 'Aletler');
  assert.equal(itemNamed('Hırsızlık aletleri').sourceSection, 'Aletler');
  assert.equal(itemNamed('1 lb. altın').sourceSection, 'Ticari Mallar');
  assert.equal(itemNamed('Gayda').catalogGroup, 'Müzik Enstrümanı');
  assert.match(itemNamed('Kristal').rulesSummary, /büyü yapma odağı olarak kullanabilir/);
  assert.match(itemNamed('Ökseotu filizi').rulesSummary, /druid/i);
  assert.match(itemNamed('Röliker').rulesSummary, /rahip ya da paladin/i);
  assert.ok(itemNamed('Zar seti').rulesSummary);
  assert.equal(itemNamed('1 lb. altın').value, '50 gp');
  assert.match(itemNamed('1 lb. altın').rulesSummary, /GM onayıyla/);
});

test('mounts, vehicles, lifestyle expenses and service prices are not fake inventory items', () => {
  assert.ok(catalog.exclusions.some((text) => /Binekler, araçlar, hizmetler/.test(text)));
  assert.ok(!catalog.items.some((item) => /binek|hizmetli|yaşam tarzı|at arabası/i.test(item.name)));
  assert.ok(!catalog.items.some((item) => /paketi$/i.test(item.name)));
});

test('the standalone production HTML embeds the complete JSON catalogue exactly once', () => {
  const start = '  // BEGIN ORDINARY_EQUIPMENT_V1_SOURCE';
  const end = '  // END ORDINARY_EQUIPMENT_V1_SOURCE';
  const startAt = html.indexOf(start);
  const endAt = html.indexOf(end, startAt + start.length);
  assert.ok(startAt >= 0 && endAt > startAt, 'ordinary catalogue source markers must exist');
  const embedded = html.slice(startAt + start.length, endAt).trim();
  const assignment = embedded.match(/^const INVENTORY_ORDINARY_CATALOG_SOURCE=(.*);$/s);
  assert.ok(assignment, 'embedded catalogue must be a single JSON-compatible array');
  const parsed = JSON.parse(assignment[1]);
  assert.deepEqual(parsed, catalog.items);
  assert.equal(html.indexOf(start, startAt + start.length), -1, 'catalogue must be embedded once');
});

test('ordinary catalogue loads even when all remote Kanguen fetches fail', () => {
  assert.match(html, /const ordinary=INVENTORY_ORDINARY_CATALOG_SOURCE\.map\(mapOrdinaryInventoryItem\)/);
  assert.match(html, /mergeOrdinaryInventoryCatalogMetadata\(existing,item\)/);
  assert.match(html, /for\(const item of INVENTORY_ORDINARY_CATALOG_SOURCE\.map\(mapOrdinaryInventoryItem\)\)/);
  assert.match(html, /counts\.ordinary=ordinary\.length/);
  assert.ok(html.includes("counts.ordinary+' gündelik eşya/alet/ticari mal"));
});

test('GM summaries, inventory snapshots and V4 item snapshots preserve catalogue metadata', () => {
  assert.match(html, /catalog_group:String\(inventoryDefinition\(x\)\.catalogGroup\|\|''\)/);
  assert.match(html, /container_capacity_description:String\(inventoryDefinition\(x\)\.containerCapacityDescription\|\|''\)/);
  assert.match(html, /tool_proficiency_type:String\(inventoryDefinition\(x\)\.toolProficiencyType\|\|''\)/);
  assert.match(html, /containerCapacityDescription:String\(item\.containerCapacityDescription\|\|''\)/);
  assert.match(html, /sourceSection:def\.sourceSection\|\|''/);
  assert.match(html, /toolProficiencyType:def\.toolProficiencyType\|\|''/);
  assert.match(html, /containerCapacityDescription:def\.containerCapacityDescription\|\|''/);
  assert.match(html, /function inventoryCatalogSearchHtml\(query='',category='all'\)/);
  assert.match(html, /inventoryCatalogSearchHtml\(q,cat\)/);
  assert.match(html, /weight:weightKnown\?Math\.max\(0,Number\(item\.weight\)\|\|0\):0,weightKnown/);
  assert.match(html, /ÇANTADAKİ EŞYA KURALI/);
});

test('inventory search shows group, price, weight, container capacity and source rule summary', () => {
  assert.match(html, /x\.catalogGroup/);
  assert.match(html, /x\.containerCapacityDescription/);
  assert.match(html, /compactText\(x\.rulesSummary,190\)/);
});
test('source groups map to selectable inventory filter keys without losing Turkish subgroup names', () => {
  assert.match(html, /sourceSection==='Ticari Mallar'\?'trade_good'/);
  assert.ok(html.includes("['Aletler','Macera Tertibatı + Aletler'].includes(sourceSection)?'tool':'gear'"));
  assert.match(html, /const subgroup=\['Macera Tertibatı','Ticari Mallar'\]\.includes\(sourceGroup\)\?'':sourceGroup/);
  assert.match(html, /toolProficiencyType:String\(item\.toolProficiencyType\|\|''\)/);
});
