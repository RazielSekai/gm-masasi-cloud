import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const catalogPath = fileURLToPath(new URL('../catalog/fighter-battle-master-maneuvers.v1.json', import.meta.url));
const catalog = JSON.parse(readFileSync(catalogPath, 'utf8'));

const expectedIds = [
  'commanders_strike','disarming_attack','distracting_strike','evasive_footwork',
  'feinting_attack','goading_attack','lunging_attack','maneuvering_attack',
  'menacing_attack','parry','precision_attack','pushing_attack','rally',
  'riposte','sweeping_attack','trip_attack'
];

test('Battle Master 2014 catalog contains all sixteen PHB maneuvers exactly once', () => {
  assert.equal(catalog.ruleset, 'D&D 5e 2014');
  assert.deepEqual(catalog.maneuvers.map(item => item.id).sort(), [...expectedIds].sort());
  assert.equal(new Set(catalog.maneuvers.map(item => item.id)).size, 16);
});

test('each Battle Master maneuver has Turkish player-facing action and targeting guidance', () => {
  for (const maneuver of catalog.maneuvers) {
    assert.ok(maneuver.name?.trim(), maneuver.id + ' name');
    assert.ok(maneuver.action?.trim(), maneuver.id + ' action economy');
    assert.ok(maneuver.trigger?.trim(), maneuver.id + ' trigger');
    assert.ok(maneuver.target?.trim(), maneuver.id + ' target');
    assert.ok(maneuver.range?.trim(), maneuver.id + ' range');
    assert.ok(maneuver.cost?.trim(), maneuver.id + ' resource cost');
    assert.ok(maneuver.effect?.trim(), maneuver.id + ' effect');
    assert.ok(maneuver.save === null || typeof maneuver.save === 'string', maneuver.id + ' save');
  }
});

test('maneuver catalog explicitly prevents client-side resolution without an authoritative receipt', () => {
  assert.match(catalog.source.note, /sunucu\/Combat Owner desteği tamamlanana kadar uygulanmaz/);
});
