'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const ROOT = path.resolve(__dirname, '../..');
const overlay = JSON.parse(fs.readFileSync(
  path.join(ROOT, 'SPELLS/extensions/spell-save-damage-outcomes.v1.json'), 'utf8'));
const schema = JSON.parse(fs.readFileSync(
  path.join(ROOT, 'SPELLS/schema/spell-save-damage-outcomes.v1.schema.json'), 'utf8'));

function canonicalDamageSaveEffects() {
  const effects = new Map();
  const batchDir = path.join(ROOT, 'SPELLS/batches');
  for (const name of fs.readdirSync(batchDir).filter((file) => /^batch-.*\.json$/.test(file)).sort()) {
    const batch = JSON.parse(fs.readFileSync(path.join(batchDir, name), 'utf8'));
    for (const spell of batch.spells) {
      for (const effect of spell.effects || []) {
        if (effect.kind === 'damage' && effect.save) {
          const key = spell.id + '/' + effect.effect_id;
          assert.equal(effects.has(key), false, 'duplicate canonical damage/save effect: ' + key);
          effects.set(key, { spell, effect });
        }
      }
    }
  }
  return effects;
}

test('save outcome overlay has a versioned, closed D&D 5e 2014 schema', () => {
  assert.equal(overlay.schema_version, 'spell-save-damage-outcomes.v1');
  assert.equal(overlay.ruleset, 'D&D 5e 2014');
  assert.equal(schema.$schema, 'https://json-schema.org/draft/2020-12/schema');
  assert.equal(schema.properties.schema_version.const, overlay.schema_version);
  assert.equal(schema.properties.ruleset.const, overlay.ruleset);
  assert.equal(schema.additionalProperties, false);
  assert.deepEqual(
    schema.properties.entries.items.properties.damage_on_success.enum,
    ['none', 'half', 'full'],
  );
  assert.deepEqual(
    schema.properties.entries.items.properties.damage_on_failure.enum,
    ['none', 'half', 'full'],
  );
});

test('all overlay records bind exactly to canonical 5eTürkçe damage/save effects', () => {
  const canonical = canonicalDamageSaveEffects();
  const seen = new Set();
  for (const entry of overlay.entries) {
    const key = entry.spell_id + '/' + entry.effect_id;
    assert.equal(seen.has(key), false, 'duplicate overlay key: ' + key);
    seen.add(key);
    const source = canonical.get(key);
    assert.ok(source, 'overlay effect missing from canonical batches: ' + key);
    assert.equal(entry.status, source.spell.status, key + ' status');
    assert.equal(entry.ability, source.effect.save.ability, key + ' save ability');
    assert.equal(entry.success_text, source.effect.save.success, key + ' success display text');
    assert.equal(entry.failure_text, source.effect.save.failure, key + ' failure display text');
    assert.ok(['none', 'half', 'full'].includes(entry.damage_on_success), key + ' success outcome');
    assert.ok(['none', 'half', 'full'].includes(entry.damage_on_failure), key + ' failure outcome');
  }
  assert.deepEqual(seen, new Set(canonical.keys()), 'overlay and canonical damage/save effect scope');
  assert.equal(overlay.entries.length, 22);
  assert.equal(overlay.entries.filter((entry) => entry.status === 'verified').length, 19);
  assert.equal(overlay.entries.filter((entry) => entry.status === 'needs_review').length, 3);
});
