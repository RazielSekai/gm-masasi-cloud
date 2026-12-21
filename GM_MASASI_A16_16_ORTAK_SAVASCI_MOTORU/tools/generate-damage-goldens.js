'use strict';
/*
 * A16.15 GERÇEK resolveIncomingDamageEvents() fonksiyonunu (reference/a1615-excerpts.js, birebir alıntı)
 * çalıştırarak altın (golden) hasar vektörleri üretir: fixtures/damage-parity-golden.v1.json.
 * Motor testleri bu vektörlerle ve ayrıca canlı referansla karşılaştırır.
 * Çalıştırma: node tools/generate-damage-goldens.js
 */
const fs = require('fs');
const path = require('path');
const ref = require('../tests/helpers/a1615-reference.js');
const meta = ref.verifyExcerptIntegrity();
if (meta.problems.length) { console.error('Alıntı bütünlük hatası:', meta.problems); process.exit(1); }
const R = ref.load();
const base = { resistances: [], immunities: [], vulnerabilities: [], allDamageResistance: false, heavyArmor: false, heavyArmorMaster: false, dungeonDelver: false };
const D = (o) => Object.assign({}, base, o);
const defenses = {
  none: D({}),
  res_fire: D({ resistances: ['fire'] }),
  imm_fire: D({ immunities: ['fire'] }),
  vul_fire: D({ vulnerabilities: ['fire'] }),
  res_vul_fire_cancel: D({ resistances: ['fire'], vulnerabilities: ['fire'] }),
  all_resistance: D({ allDamageResistance: true }),
  nonmagical_resistance: D({ resistances: ['nonmagical'] }),
  nonmagical_plus_slashing_res: D({ resistances: ['nonmagical', 'slashing'] }),
  imm_and_vul_fire: D({ immunities: ['fire'], vulnerabilities: ['fire'] }),
  imm_and_res_fire: D({ immunities: ['fire'], resistances: ['fire'] }),
  mixed: D({ resistances: ['fire', 'nonmagical'], immunities: ['poison'], vulnerabilities: ['slashing'] })
};
const flagSets = { magical: { magical: true }, nonmagical: { magical: false }, nonmagical_weapon: { nonmagical_weapon: true }, unspecified: {} };
const cases = [];
for (const [dn, d] of Object.entries(defenses))
  for (const amount of [0, 1, 7, 25])
    for (const type of ['fire', 'slashing', 'poison'])
      for (const [fn, f] of Object.entries(flagSets)) {
        const events = [Object.assign({ source: 'golden', type, amount }, f)];
        cases.push({ id: `${dn}|${amount}|${type}|${fn}`, defense: d, events, expected: R.resolveDamage(d, events) });
      }
const multi = [
  [{ source: 'a', type: 'fire', amount: 9, magical: true }, { source: 'b', type: 'cold', amount: 4 }, { source: 'c', type: 'poison', amount: 5 }],
  [{ source: 'a', type: 'slashing', amount: 11, magical: false }, { source: 'b', type: 'slashing', amount: 11, magical: true }],
  [{ source: 'a', type: 'fire', amount: 7 }, { source: 'b', type: 'fire', amount: 7 }, { source: 'c', type: 'fire', amount: 7 }]
];
for (const [dn, d] of Object.entries(defenses)) multi.forEach((events, i) => cases.push({ id: `${dn}|multi${i + 1}`, defense: d, events, expected: R.resolveDamage(d, events) }));
const out = { schemaVersion: 1, generatedFrom: 'reference/a1615-excerpts.js (A16.15 resolveIncomingDamageEvents, birebir)', sourceHtmlSha256: meta.sourceSha256, caseCount: cases.length, cases };
fs.writeFileSync(path.join(__dirname, '..', 'fixtures', 'damage-parity-golden.v1.json'), JSON.stringify(out));
console.log('Altın vektör sayısı:', cases.length);
