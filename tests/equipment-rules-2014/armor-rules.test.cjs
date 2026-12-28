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
