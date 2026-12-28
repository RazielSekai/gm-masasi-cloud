'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const rules = require('../../equipment2014/equipment-rules.v1.cjs');

const standalonePath = path.join(__dirname, '../../s02/GM_Masasi_A16_35_1_S02_V5_LIVE_STANDALONE.html');

test('Heavy property H is recognized from canonical Kanguen weapon properties', () => {
  assert.equal(rules.isHeavyWeapon(['H', '2H']), true);
  assert.equal(rules.isHeavyWeapon(['V']), false);
  assert.equal(rules.isHeavyWeapon(['L', 'T']), false);
});

test('Small creature has disadvantage with a Heavy weapon', () => {
  assert.equal(rules.heavyWeaponSizeDisadvantage({
    weaponProperties: ['H', '2H'],
    size: 'Küçük'
  }), true);
  assert.equal(rules.heavyWeaponSizeDisadvantage({
    weaponProperties: ['H'],
    size: 'Small'
  }), true);
});

test('Medium and Large creatures do not receive Heavy weapon size disadvantage', () => {
  for (const size of ['Orta', 'Büyük', 'Medium', 'Large']) {
    assert.equal(rules.heavyWeaponSizeDisadvantage({
      weaponProperties: ['H'],
      size
    }), false);
  }
});

test('non-Heavy weapons remain usable by Small creatures without this penalty', () => {
  assert.equal(rules.heavyWeaponSizeDisadvantage({
    weaponProperties: ['V'],
    size: 'Küçük'
  }), false);
});

test('one disadvantage cancels advantage to normal', () => {
  assert.equal(rules.resolveAttackRollMode('advantage', [true]), 'normal');
});

test('one or multiple disadvantages change a normal roll to disadvantage only once', () => {
  assert.equal(rules.resolveAttackRollMode('normal', [true]), 'disadvantage');
  assert.equal(rules.resolveAttackRollMode('normal', [true, true, true]), 'disadvantage');
});

test('existing disadvantage is not made stronger by another source', () => {
  assert.equal(rules.resolveAttackRollMode('disadvantage', [true, true]), 'disadvantage');
});

test('no disadvantage source preserves the requested GM mode', () => {
  assert.equal(rules.resolveAttackRollMode('advantage', []), 'advantage');
  assert.equal(rules.resolveAttackRollMode('normal', false), 'normal');
});

test('unsupported roll modes fail closed rather than silently changing dice', () => {
  assert.throws(() => rules.resolveAttackRollMode('triple-advantage', [true]), /requestedMode/);
});

test('standalone HTML embeds the exact shared weapon rule implementation', () => {
  const source = fs.readFileSync(
    path.join(__dirname, '../../equipment2014/equipment-rules.v1.cjs'),
    'utf8'
  ).trim();
  const html = fs.readFileSync(standalonePath, 'utf8');
  const start = '  // BEGIN EQUIPMENT_RULES_V1_SOURCE';
  const end = '  // END EQUIPMENT_RULES_V1_SOURCE';
  const startAt = html.indexOf(start);
  const endAt = html.indexOf(end, startAt + start.length);
  assert.ok(startAt >= 0 && endAt > startAt, 'shared rules must be embedded in standalone HTML');
  assert.equal(html.slice(startAt + start.length, endAt).trim(), source);
});
