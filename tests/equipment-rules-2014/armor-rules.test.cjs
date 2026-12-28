'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const rules = require('../../equipment2014/equipment-rules.v1.cjs');

const standalonePath = path.join(__dirname, '../../s02/GM_Masasi_A16_35_1_S02_V5_LIVE_STANDALONE.html');

test('hafif zırh Çeviklik değiştiricisinin tamamını ekler', () => {
  assert.deepEqual(rules.armorClassFromArmor({ baseAC: 11, armorType: 'Hafif', dexModifier: 4 }), {
    baseAC: 11, armorType: 'light', dexModifierApplied: 4, value: 15
  });
});

test('orta zırh en fazla +2 Çeviklik ekler', () => {
  assert.equal(rules.armorClassFromArmor({ baseAC: 13, armorType: 'Orta', dexModifier: 4 }).value, 15);
});

test('orta zırh negatif Çeviklik değiştiricisini de uygular', () => {
  assert.equal(rules.armorClassFromArmor({ baseAC: 14, armorType: 'Orta', dexModifier: -1 }).value, 13);
});

test('ağır zırh pozitif veya negatif Çeviklik değiştiricisini uygulamaz', () => {
  assert.equal(rules.armorClassFromArmor({ baseAC: 18, armorType: 'Ağır', dexModifier: 4 }).value, 18);
  assert.equal(rules.armorClassFromArmor({ baseAC: 18, armorType: 'Heavy', dexModifier: -1 }).value, 18);
});

test('ağır zırh Kuvvet gereksinimi altındayken 10 fit hız cezası üretir', () => {
  assert.equal(rules.hasStrengthRequirementPenalty({ armorType: 'Ağır', requiredStrength: 15, strength: 14 }), true);
  assert.equal(rules.hasStrengthRequirementPenalty({ armorType: 'Ağır', requiredStrength: 15, strength: 15 }), false);
});

test('Mithral etkisi ağır zırh Kuvvet gereksinimi cezasını kaldırır', () => {
  assert.equal(rules.hasStrengthRequirementPenalty({
    armorType: 'Ağır', requiredStrength: 15, strength: 8, effects: { ignoreStrengthRequirement: true }
  }), false);
});

test('ırksal ağır zırh hız istisnası da Kuvvet cezasını kaldırır', () => {
  assert.equal(rules.hasStrengthRequirementPenalty({
    armorType: 'Heavy', requiredStrength: 15, strength: 8, speedIgnoresHeavyArmor: true
  }), false);
});

test('Kanguen zırhındaki gizlenme dezavantajı korunur', () => {
  assert.equal(rules.hasStealthDisadvantage({ armor: { stealthDisadvantage: true } }), true);
});

test('Mithral gizlenme istisnasını uygular', () => {
  assert.equal(rules.hasStealthDisadvantage({
    armor: { stealthDisadvantage: true }, effects: { noStealthDisadvantage: true }
  }), false);
});

test('gizlenme dezavantajı olmayan zırh dezavantaj üretmez', () => {
  assert.equal(rules.hasStealthDisadvantage({ armor: { stealthDisadvantage: false } }), false);
});

test('zırh yeterliliği yoksa ilgili d20 zarlarında STR/DEX dezavantajı ve büyü engeli döner', () => {
  const state = rules.resolveArmorRuleState({
    armor: { armorType: 'Orta' }, armorProficient: false
  });
  assert.equal(state.nonProficient, true);
  assert.equal(state.spellcastingBlocked, true);
  assert.equal(rules.armorDisadvantageForRoll({ nonProficient: state.nonProficient, ability: 'str', rollType: 'ability-check' }), true);
  assert.equal(rules.armorDisadvantageForRoll({ nonProficient: state.nonProficient, ability: 'dex', rollType: 'saving-throw' }), true);
  assert.equal(rules.armorDisadvantageForRoll({ nonProficient: state.nonProficient, ability: 'dex', rollType: 'attack-roll' }), true);
});

test('zırh yeterliliği cezası CON/INT/WIS/CHA zarlarına veya ilgisiz zar türlerine yayılmaz', () => {
  for (const ability of ['con', 'int', 'wis', 'cha']) {
    assert.equal(rules.armorDisadvantageForRoll({ nonProficient: true, ability, rollType: 'ability-check' }), false);
  }
  assert.equal(rules.armorDisadvantageForRoll({ nonProficient: true, ability: 'dex', rollType: 'initiative' }), true);
  assert.equal(rules.armorDisadvantageForRoll({ nonProficient: true, ability: 'str', rollType: 'initiative' }), true);
});

test('yalnızca yeterliliği olmayan kalkan da ceza ve büyü engeli üretir', () => {
  const state = rules.resolveArmorRuleState({ shield: { ac: 2 }, shieldProficient: false });
  assert.equal(state.untrainedShield, true);
  assert.equal(state.spellcastingBlocked, true);
  assert.equal(rules.armorDisadvantageForRoll({ nonProficient: state.nonProficient, ability: 'dex', rollType: 'attack-roll' }), true);
});

test('sınıflandırılmamış özel zırh yeterlilik yoksa fail-closed davranır', () => {
  const state = rules.resolveArmorRuleState({ armor: {}, armorProficient: false });
  assert.equal(state.untrainedArmor, true);
  assert.equal(state.spellcastingBlocked, true);
  assert.equal(rules.armorDisadvantageForRoll({ nonProficient: state.nonProficient, ability: 'dex', rollType: 'saving-throw' }), true);
});

test('yeterlilikli zırh ve kalkan ceza üretmez', () => {
  const state = rules.resolveArmorRuleState({
    armor: { armorType: 'Ağır' }, armorProficient: true,
    shield: { ac: 2 }, shieldProficient: true
  });
  assert.equal(state.nonProficient, false);
  assert.equal(state.spellcastingBlocked, false);
});

test('üretim HTML kural çekirdeğinin birebir gömülü kopyasını taşır', { skip: !fs.existsSync(standalonePath) }, () => {
  const source = fs.readFileSync(path.join(__dirname, '../../equipment2014/equipment-rules.v1.cjs'), 'utf8').trim();
  const html = fs.readFileSync(standalonePath, 'utf8');
  const start = '  // BEGIN EQUIPMENT_RULES_V1_SOURCE';
  const end = '  // END EQUIPMENT_RULES_V1_SOURCE';
  const startAt = html.indexOf(start);
  const endAt = html.indexOf(end, startAt + start.length);
  assert.ok(startAt >= 0 && endAt > startAt, 'kural çekirdeği HTML içinde işaretli olmalı');
  assert.equal(html.slice(startAt + start.length, endAt).trim(), source);
  assert.equal(html.indexOf(start, startAt + start.length), -1, 'kural çekirdeği yalnızca bir kez gömülmeli');
});

test('üretim kataloğu Kanguen strength ve stealth alanlarını kaybetmez', { skip: !fs.existsSync(standalonePath) }, () => {
  const html = fs.readFileSync(standalonePath, 'utf8');
  assert.match(html, /strengthRequirement:\s*Number\(x\.strength\)\s*\|\|/);
  assert.match(html, /stealthDisadvantage:\s*x\.stealth\s*===\s*true/);
  assert.match(html, /stealthDisadvantage:\s*!!def\.stealthDisadvantage/);
});

test('spell selection and action submission recheck the armor proficiency gate', () => {
  const html = fs.readFileSync(standalonePath, 'utf8');
  assert.match(html, /inventoryArmorRuleState\(caster\)\.spellcastingBlocked/);
  assert.match(html, /pendingSpellId&&inventoryArmorRuleState\(current\)\.spellcastingBlocked/);
});


const catalogPath = path.join(__dirname, '../../equipment2014/kanguen-equipment-catalog.v1.json');
const catalog = JSON.parse(fs.readFileSync(catalogPath, 'utf8'));

test('standart taşıma kapasitesi Kuvvet × 15 lb, itme/çekme/kaldırma Kuvvet × 30 lb', () => {
  const result = rules.calculateCarryCapacity({ strength: 10, size: 'Orta', carriedWeightLb: 120 });
  assert.equal(result.carryingCapacityLb, 150);
  assert.equal(result.pushDragLiftCapacityLb, 300);
  assert.equal(result.remainingCapacityLb, 30);
  assert.equal(result.overCapacity, false);
});

test('standart kapasite boyut kategorisine göre PHB çarpanlarını uygular', () => {
  assert.equal(rules.calculateCarryCapacity({ strength: 10, size: 'Minik' }).carryingCapacityLb, 75);
  assert.equal(rules.calculateCarryCapacity({ strength: 10, size: 'Küçük' }).carryingCapacityLb, 150);
  assert.equal(rules.calculateCarryCapacity({ strength: 10, size: 'Büyük' }).carryingCapacityLb, 300);
  assert.equal(rules.calculateCarryCapacity({ strength: 10, size: 'Çok Büyük' }).carryingCapacityLb, 600);
  assert.equal(rules.calculateCarryCapacity({ strength: 10, size: 'Devasa' }).carryingCapacityLb, 1200);
});

test('taşınan ağırlık standart sınırı aşınca aşım miktarı belirlenir; 30× sınırı ayrı kalır', () => {
  const result = rules.calculateCarryCapacity({ strength: 10, size: 'Orta', carriedWeightLb: 175 });
  assert.equal(result.overCapacity, true);
  assert.equal(result.overCapacityByLb, 25);
  assert.equal(result.withinPushDragLiftLimit, true);
  const beyondLift = rules.calculateCarryCapacity({ strength: 10, size: 'Orta', carriedWeightLb: 301 });
  assert.equal(beyondLift.withinPushDragLiftLimit, false);
});

test('isteğe bağlı Encumbrance varsayılan olarak kapalıdır ve standart kapasiteye hız cezası eklemez', () => {
  const result = rules.calculateCarryCapacity({ strength: 10, size: 'Orta', carriedWeightLb: 60 });
  assert.equal(result.overCapacity, false);
  assert.equal(result.variantEncumbrance.enabled, false);
  assert.equal(result.variantEncumbrance.state, 'disabled');
  assert.equal(result.variantEncumbrance.speedPenaltyFt, 0);
});

test('isteğe bağlı Encumbrance yalnız açıkça etkinleştirilince eşik ve cezaları verir', () => {
  const encumbered = rules.calculateCarryCapacity({ strength: 10, carriedWeightLb: 60, variantEncumbrance: true });
  assert.equal(encumbered.variantEncumbrance.state, 'encumbered');
  assert.equal(encumbered.variantEncumbrance.speedPenaltyFt, 10);
  const heavily = rules.calculateCarryCapacity({ strength: 10, carriedWeightLb: 110, variantEncumbrance: true });
  assert.equal(heavily.variantEncumbrance.state, 'heavily_encumbered');
  assert.equal(heavily.variantEncumbrance.speedPenaltyFt, 20);
  assert.deepEqual(heavily.variantEncumbrance.disadvantageAbilities, ['str', 'dex', 'con']);
});

test('Kanguen 2014 ekipman kataloğu kaynağını, sayımlarını ve benzersiz kimlikleri korur', () => {
  assert.equal(catalog.schema_version, 1);
  assert.equal(catalog.edition, 'D&D 5e 2014');
  assert.equal(catalog.source.git_blob_sha, '584120bf97003eccf2f4bf5a515a34873b3b87f0');
  assert.equal(catalog.items.length, 178);
  assert.equal(catalog.containers.length, 13);
  assert.deepEqual(catalog.counts.groups, {
    gear: 101, tool: 36, trade_good: 13, mount: 8, mount_gear: 14, watercraft: 6
  });
  const ids = catalog.items.map(x => x.id);
  assert.equal(new Set(ids).size, ids.length);
  assert.ok(ids.every(x => /^phb:[a-z0-9-]{1,64}$/.test(x)));
});

test('tablo başlıkları eşya olarak içe aktarılmaz ve temel mühimmat kopyalanmaz', () => {
  const names = catalog.items.map(x => x.name);
  for (const forbidden of ['Mermi', 'Arcane odak', 'Druidic odak', 'Kutsal sembol', 'Zanaatkar Aletleri', 'Oyun setleri', 'Müzik enstrümanları', 'Eyer']) {
    assert.equal(names.includes(forbidden), false, forbidden);
  }
  assert.equal(names.includes('Ok (20)'), false);
  assert.equal(names.includes('Arbalet oku (20)'), false);
});

test('kap kapasitesi tablosu sırt çantası ve diğer kaplar için hacim/ağırlık bilgisini korur', () => {
  const backpack = catalog.containers.find(x => x.name.replace(/\*$/, '') === 'Sırt Çantası');
  assert.equal(backpack.volumeFt3, 1);
  assert.equal(backpack.maxWeightLb, 30);
  const barrel = catalog.containers.find(x => x.name === 'Varil');
  assert.equal(barrel.volumeFt3, 4);
  assert.equal(barrel.liquidGallons, 40);
  const attached = catalog.items.find(x => x.name === 'Sırt çantası');
  assert.equal(attached.containerCapacity.text, backpack.text);
  assert.ok(catalog.items.filter(x => x.containerCapacity).length >= 10);
});

test('binek hızı ve taşıma kapasitesi katalogda ayrı sayısal alanlardır', () => {
  const camel = catalog.items.find(x => x.name === 'Deve');
  assert.equal(camel.speedFt, 50);
  assert.equal(camel.carryingCapacityLb, 480);
  const warhorse = catalog.items.find(x => x.name === 'Savaş atı');
  assert.equal(warhorse.speedFt, 60);
  assert.equal(warhorse.carryingCapacityLb, 540);
});

test('su aracı hızı mil/saat olarak korunur; ağırlık diye yorumlanmaz', () => {
  const galley = catalog.items.find(x => x.name === 'Kalyon');
  assert.equal(galley.speedMph, 4);
  assert.equal(galley.weightLb, undefined);
});

test('üretim envanteri Kanguen Quick Reference katalog kaynağını yükler ve kategori gruplarını sunar', () => {
  const html = fs.readFileSync(standalonePath, 'utf8');
  assert.match(html, /INVENTORY_CATALOG_URLS[\s\S]{0,500}equipment2014\/kanguen-equipment-catalog\.v1\.json/);
  assert.match(html, /mapQuickReferenceEquipmentItem/);
  assert.match(html, /group:tool/);
  assert.match(html, /group:watercraft/);
});

test('envanter taşıma profili standart kapasiteyi etkin kullanır, opsiyonel yük kuralını kapalı tutar', () => {
  const html = fs.readFileSync(standalonePath, 'utf8');
  assert.match(html, /function inventoryCarryProfile\(/);
  assert.match(html, /variantEncumbrance:false/);
  assert.match(html, /pushDragLiftCapacityLb/);
  assert.match(html, /GM_MASASI_EQUIPMENT_RULES_V1\.equipmentCarryWeight/);
  assert.match(html, /TAŞIMA KAPASİTESİ/);
});

test('GM_UPDATE envanter snapshotı kapasite ve katalog grup metaverisini taşır', () => {
  const html = fs.readFileSync(standalonePath, 'utf8');
  assert.match(html, /catalogGroup:def\.catalogGroup\|\|''/);
  assert.match(html, /containerCapacity:def\.containerCapacity\|\|null/);
  assert.match(html, /carryingCapacityLb:def\.carryingCapacityLb\?\?null/);
  assert.match(html, /carryWeightMode:def\.carryWeightMode\|\|''/);
});

test('Kanguen ekipman kuralları fiyatı, ağırlığı ve kaynağı korur; bilinmeyen ağırlık null olarak kalır', () => {
  const backpack = catalog.items.find(x => x.name === 'Sırt çantası');
  assert.equal(backpack.weightLb, 5);
  assert.equal(backpack.valueText, '2 gp');
  assert.equal(backpack.containerCapacity.maxWeightLb, 30);
  const itemWithoutWeight = catalog.items.find(x => x.catalogGroup === 'gear' && x.weightLb === null);
  assert.ok(itemWithoutWeight, 'Ağırlığı kaynakta verilmemiş bir eşya bulunmalı');
});

test('D&D 5e 2014 para ağırlığı 50 madeni parada 1 lb olarak hesaplanır', () => {
  assert.equal(rules.currencyWeightLb({ cp: 20, sp: 20, ep: 5, gp: 5 }), 1);
  assert.equal(rules.currencyWeightLb({ gp: 75 }), 1.5);
  assert.equal(rules.currencyWeightLb({ gp: -10, cp: 25 }), 0.5);
});

test('13 kap kapasitesi satırı da envanter kataloğunda temsil edilir', () => {
  const bigBottle = catalog.items.find(x => x.name === 'Büyük Şişe');
  assert.equal(bigBottle.containerCapacity.liquidMl, 750);
  const waterskin = catalog.items.find(x => x.name === 'Matara veya maşrapa');
  assert.equal(waterskin.containerCapacity.liquidLiters, 0.5);
});

test('binekler, su araçları ve binek zırhı kişisel taşıma yüküne iki kez eklenmez', () => {
  const weight = rules.equipmentCarryWeight([
    { weight: 2, quantity: 3 },
    { weight: 480, quantity: 1, carryWeightMode: 'mount' },
    { weight: 600, quantity: 1, carryWeightMode: 'vehicle' },
    { weight: 0, quantity: 1, carryWeightMode: 'mount_armor_multiplier' }
  ], { gp: 50 });
  assert.equal(weight, 7);
});

test('binek zırhı ağırlığı bir pound değeri değil, Kanguen çarpanı olarak saklanır', () => {
  const barding = catalog.items.find(x => x.name === 'Binek Zırhı');
  assert.equal(barding.weightLb, null);
  assert.equal(barding.weightMultiplier, '×2');
  assert.equal(barding.carryWeightMode, 'mount_armor_multiplier');
  assert.equal(catalog.items.some(x => x.name === 'Eyer (Kızak)' || x.name === 'Eyer (Vagon)'), false);
});

test('Quick Reference katalog metin kurallarını aktarır; fiyat veya ağırlık uydurmaz', () => {
  assert.ok(catalog.items.filter(x => x.rulesFull).length >= 40);
  const largeBottle = catalog.items.find(x => x.name === 'Büyük Şişe');
  assert.equal(largeBottle.valueText, '');
  assert.equal(largeBottle.weightLb, null);
  assert.equal(largeBottle.containerCapacity.liquidMl, 750);
});

test('ağırlık sınırı bulunan bir kaba bilinen ağırlıktaki eşyalar yerleştirilebilir', () => {
  const items = [
    { instanceId: 'bag', name: 'Sırt Çantası', quantity: 1, weight: 5, weightKnown: true, containerCapacity: { maxWeightLb: 30 } },
    { instanceId: 'rope', name: 'Halat', quantity: 2, weight: 10, weightKnown: true, containerInstanceId: 'bag' },
    { instanceId: 'rations', name: 'Erzak', quantity: 1, weight: 2, weightKnown: true, containerInstanceId: 'bag' }
  ];
  const result = rules.validateContainerAssignments(items);
  assert.equal(result.valid, true);
  assert.equal(result.containers[0].weightLb, 22);
  assert.equal(result.containers[0].remainingLb, 8);
});

test('kap içeriği pound sınırını aşarsa yerleştirme reddedilir', () => {
  const result = rules.validateContainerAssignments([
    { instanceId: 'bag', name: 'Sırt Çantası', weight: 5, weightKnown: true, containerCapacity: { maxWeightLb: 30 } },
    { instanceId: 'anvil', name: 'Örs', quantity: 1, weight: 35, weightKnown: true, containerInstanceId: 'bag' }
  ]);
  assert.equal(result.valid, false);
  assert.equal(result.errors[0].code, 'container_over_capacity');
});

test('ağırlığı kaynakta belirtilmeyen eşya kaba yerleştirilemez', () => {
  const result = rules.validateContainerAssignments([
    { instanceId: 'bag', name: 'Sırt Çantası', weight: 5, weightKnown: true, containerCapacity: { maxWeightLb: 30 } },
    { instanceId: 'custom', name: 'Özel eşya', quantity: 1, weight: 0, weightKnown: false, containerInstanceId: 'bag' }
  ]);
  assert.equal(result.valid, false);
  assert.equal(result.errors[0].code, 'unknown_item_weight');
});

test('kuşanılmış eşya ve iç içe kap yerleştirme reddedilir', () => {
  const equipped = rules.validateContainerAssignments([
    { instanceId: 'bag', name: 'Çanta', weight: 2, weightKnown: true, containerCapacity: { maxWeightLb: 30 } },
    { instanceId: 'sword', name: 'Kılıç', weight: 3, weightKnown: true, equippedSlot: 'mainHand', containerInstanceId: 'bag' }
  ]);
  assert.equal(equipped.errors[0].code, 'equipped_item');
  const nested = rules.validateContainerAssignments([
    { instanceId: 'outer', name: 'Çanta', weight: 2, weightKnown: true, containerCapacity: { maxWeightLb: 30 } },
    { instanceId: 'inner', name: 'Kese', weight: 0.5, weightKnown: true, containerCapacity: { maxWeightLb: 6 }, containerInstanceId: 'outer' }
  ]);
  assert.equal(nested.errors[0].code, 'nested_container');
});

test('yalnızca hacim veya sıvı kapasitesi bilinen kaplara eşya konması otomatik kabul edilmez', () => {
  const barrel = { instanceId: 'barrel', name: 'Varil', containerCapacity: { volumeFt3: 4, liquidGallons: 40 } };
  const rope = { instanceId: 'rope', name: 'Halat', weight: 2, weightKnown: true, containerInstanceId: 'barrel' };
  const result = rules.validateContainerAssignments([barrel, rope]);
  assert.equal(result.valid, false);
  assert.equal(result.errors[0].code, 'unsupported_container');
  assert.equal(rules.containerStorageEligibility(rope, barrel).ok, false);
});

test('kap kimliği bulunmayan veya kendi içine bağlanan eşya yerleştirmesi reddedilir', () => {
  const missing = rules.validateContainerAssignments([{ instanceId: 'rope', name: 'Halat', weight: 2, weightKnown: true, containerInstanceId: 'missing' }]);
  assert.equal(missing.errors[0].code, 'missing_container');
  const self = rules.validateContainerAssignments([{ instanceId: 'bag', name: 'Çanta', weight: 2, weightKnown: true, containerCapacity: { maxWeightLb: 30 }, containerInstanceId: 'bag' }]);
  assert.equal(self.errors[0].code, 'self_container');
});

test('envanterdeki kap yerleşimi kaydedilir, legacy kayıtlar alan yoksa boş kalır ve kayıt öncesi doğrulanır', () => {
  const html = fs.readFileSync(standalonePath, 'utf8');
  assert.match(html, /containerInstanceId:String\(x\.containerInstanceId\|\|x\.container_instance_id\|\|''\)/);
  assert.match(html, /data-inventory-container-select/);
  assert.match(html, /data-inventory-store-item/);
  assert.match(html, /validateContainerAssignments\(inventoryState\.items\)/);
  assert.match(html, /inventoryContainerCapacitySummaryHtml/);
  assert.match(html, /item\.containerInstanceId=''/);
});

test('sıvı veya yalnız hacim kapasitesi olan kap başka kabın içine yerleştirilemez', () => {
  const bottle = { instanceId: 'bottle', name: 'Matara', containerCapacity: { liquidLiters: 0.5 } };
  const backpack = { instanceId: 'bag', name: 'Sırt Çantası', containerCapacity: { maxWeightLb: 30 } };
  assert.equal(rules.containerStorageEligibility(bottle, backpack).ok, false);
  const result = rules.validateContainerAssignments([backpack, { ...bottle, containerInstanceId: 'bag' }]);
  assert.equal(result.errors[0].code, 'nested_container');
});

test('kap seçimi kaynağı bilinen ağırlık ve kişisel eşya gerektirir', () => {
  const bag = { instanceId: 'bag', name: 'Sırt Çantası', containerCapacity: { maxWeightLb: 30 } };
  const rope = { instanceId: 'rope', name: 'Halat', weight: 10, weightKnown: true };
  const mystery = { instanceId: 'mystery', name: 'Bilinmeyen eşya', weight: 0, weightKnown: false };
  const mount = { instanceId: 'horse', name: 'At', weight: 0, weightKnown: false, carryWeightMode: 'mount' };
  assert.equal(rules.containerStorageEligibility(rope, bag).ok, true);
  assert.equal(rules.containerStorageEligibility(mystery, bag).ok, false);
  assert.equal(rules.containerStorageEligibility(mount, bag).ok, false);
});

test('envanter normalizasyonu bilinmeyen kap bağlantısını temizler ve eşyanın kendisini korur', () => {
  const html = fs.readFileSync(standalonePath, 'utf8');
  assert.match(html, /knownItemWeightLb\(itemDef\)===null\|\|parent\.instanceId===item\.instanceId/);
  assert.match(html, /containerInstanceId:String\(x\.containerInstanceId\|\|x\.container_instance_id\|\|''\)/);
});

test('kap eşyası yığılamaz ve eşya kuşanınca kap bağlantısı temizlenir', () => {
  const html = fs.readFileSync(standalonePath, 'utf8');
  assert.match(html, /!def\.containerCapacity/);
  assert.match(html, /item\.containerInstanceId='';item\.equippedSlot=slot/);
});

test('bir kap envanterden kaldırılırsa içindeki eşyalar kaybolmadan serbest envantere çıkar', () => {
  const html = fs.readFileSync(standalonePath, 'utf8');
  assert.match(html, /for\(const child of state\.items\)if\(child\.containerInstanceId===instanceId\)child\.containerInstanceId=''/);
});


test('Cephane özelliği yalnızca A kodlu silahlarda mühimmat gerektirir', () => {
  assert.equal(rules.weaponAmmunitionFamily({ properties: ['A'], weaponSourceName: 'Shortbow' }), 'arrow');
  assert.equal(rules.weaponAmmunitionFamily({ properties: ['T'], weaponSourceName: 'Dart', weaponKindCode: 'R' }), '');
  assert.equal(rules.weaponAmmunitionFamily({ properties: ['T'], weaponSourceName: 'Dagger' }), '');
});

test('Kanguen silah aileleri doğru PHB mühimmat ailesini ister', () => {
  assert.equal(rules.weaponAmmunitionFamily({ properties: ['A'], weaponSourceName: 'Longbow' }), 'arrow');
  assert.equal(rules.weaponAmmunitionFamily({ properties: ['A'], weaponSourceName: 'Light Crossbow' }), 'crossbow_bolt');
  assert.equal(rules.weaponAmmunitionFamily({ properties: ['A'], weaponSourceName: 'Blowgun' }), 'blowgun_needle');
  assert.equal(rules.weaponAmmunitionFamily({ properties: ['A'], weaponSourceName: 'Sling' }), 'sling_bullet');
});

test('silahın Cephane ailesi tanınmıyorsa sistem başka mühimmatı gelişigüzel seçmez', () => {
  const result = rules.findMatchingWeaponAmmunition([
    { category: 'ammunition', name: 'Ok (20)', quantity: 20 }
  ], { properties: ['A'], weaponSourceName: 'Custom Launcher' });
  assert.equal(result.required, true);
  assert.equal(result.ammunition, null);
  assert.equal(result.reason, 'unsupported_weapon_family');
});

test('yay yalnız ok; arbalet yalnız arbalet oku; üflemeli tüfek yalnız iğne; sapan yalnız mermi kullanır', () => {
  const items = [
    { category: 'ammunition', name: 'Ok (20)', quantity: 20 },
    { category: 'ammunition', name: 'Arbalet oku (20)', weaponSourceName: 'Crossbow Bolts (20)', quantity: 20 },
    { category: 'ammunition', name: 'Üflemeli Tüfek İğnesi (50)', weaponSourceName: 'Blowgun Needles (50)', quantity: 50 },
    { category: 'ammunition', name: 'Sapan Mermisi (20)', weaponSourceName: 'Sling Bullets (20)', quantity: 20 }
  ];
  for (const [weaponSourceName, expectedAmmoName] of [
    ['Longbow', 'Ok (20)'],
    ['Heavy Crossbow', 'Arbalet oku (20)'],
    ['Blowgun', 'Üflemeli Tüfek İğnesi (50)'],
    ['Sling', 'Sapan Mermisi (20)']
  ]) {
    const found = rules.findMatchingWeaponAmmunition(items, { category: 'weapon', properties: ['A'], weaponSourceName });
    assert.equal(found.ammunition?.name, expectedAmmoName, weaponSourceName);
  }
});

test('mühimmat eksikse veya aile uyuşmuyorsa saldırı için geçerli eşleşme üretilmez', () => {
  const weapon = { category: 'weapon', properties: ['A'], weaponSourceName: 'Shortbow' };
  const missing = rules.findMatchingWeaponAmmunition([], weapon);
  assert.equal(missing.reason, 'missing_ammunition');
  const mismatch = rules.findMatchingWeaponAmmunition([
    { category: 'ammunition', name: 'Arbalet oku (20)', weaponSourceName: 'Crossbow Bolts (20)', quantity: 20 }
  ], weapon);
  assert.equal(mismatch.reason, 'incompatible_ammunition');
  assert.equal(mismatch.ammunition, null);
});

test('miktarı tükenmiş mühimmat kullanılamaz; başka aileye sessizce düşülmez', () => {
  const result = rules.findMatchingWeaponAmmunition([
    { category: 'ammunition', name: 'Ok (20)', weaponSourceName: 'Arrows (20)', quantity: 0 },
    { category: 'ammunition', name: 'Arbalet oku (20)', weaponSourceName: 'Crossbow Bolts (20)', quantity: 10 }
  ], { category: 'weapon', properties: ['A'], weaponSourceName: 'Longbow' });
  assert.equal(result.ammunition, null);
  assert.equal(result.reason, 'incompatible_ammunition');
});

test('Small karakter Ağır silahla dezavantaj alır; Orta ve üzeri boyutlar almaz', () => {
  const weapon = { category: 'weapon', properties: ['H'], weaponSourceName: 'Greatsword' };
  assert.equal(rules.hasHeavyWeaponSmallWielderDisadvantage({ weapon, wielderSize: 'Küçük' }), true);
  assert.equal(rules.hasHeavyWeaponSmallWielderDisadvantage({ weapon, wielderSize: 'Orta' }), false);
  assert.equal(rules.hasHeavyWeaponSmallWielderDisadvantage({ weapon, wielderSize: 'Büyük' }), false);
});

test('Hafif ve Ağır olmayan silahlar Small wielder cezasını almaz', () => {
  assert.equal(rules.hasHeavyWeaponSmallWielderDisadvantage({
    weapon: { category: 'weapon', properties: ['L'], name: 'Shortsword' }, wielderSize: 'Small'
  }), false);
});

test('GM avantajı ile zırh veya Heavy weapon dezavantajı birbirini iptal eder', () => {
  assert.equal(rules.combineAttackRollMode('advantage', [true]), 'normal');
  assert.equal(rules.combineAttackRollMode('advantage', [false, true]), 'normal');
  assert.equal(rules.combineAttackRollMode('normal', [true]), 'disadvantage');
  assert.equal(rules.combineAttackRollMode('disadvantage', [true]), 'disadvantage');
  assert.equal(rules.combineAttackRollMode('advantage', [false, false]), 'advantage');
});

test('zırh ve Heavy weapon dezavantajı birlikte varken tek dezavantaj olarak çözülür', () => {
  assert.equal(rules.combineAttackRollMode('advantage', [true, true]), 'normal');
  assert.equal(rules.combineAttackRollMode('normal', [true, true]), 'disadvantage');
});

test('üretim saldırı hesaplayıcısı mühimmat ve Heavy weapon kural durumunu taşır', () => {
  const html = fs.readFileSync(standalonePath, 'utf8');
  assert.match(html, /findMatchingWeaponAmmunition/);
  assert.match(html, /ammoRequired/);
  assert.match(html, /ammoFailure/);
  assert.match(html, /hasHeavyWeaponSmallWielderDisadvantage/);
  assert.match(html, /weaponRuleDisadvantage/);
});
