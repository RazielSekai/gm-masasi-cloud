'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const path = require('path');
const vm = require('vm');
const { spawnSync } = require('child_process');
const { ROOT } = require('./helpers/fixtures.js');

const read = rel => fs.readFileSync(path.join(ROOT, rel), 'utf8');
function stripComments(js) { return js.replace(/\/\*[\s\S]*?\*\//g, '').replace(/(^|[^:\\'"`])\/\/.*$/gm, '$1'); }

test('Tarayıcı benzeri yükleme (UMD, module/require YOK): window.GMCombatantEngineV1 ve window.GMCombatantA16AdapterV1 tanımlanır ve çalışır', () => {
  const ctx = vm.createContext({ console }); // tarayıcı: global = window; "module" ve "require" tanımsız
  vm.runInContext(read('src/combatant-engine.v1.js'), ctx, { filename: 'combatant-engine.v1.js' });
  vm.runInContext(read('src/combatant-a16-adapter.v1.js'), ctx, { filename: 'combatant-a16-adapter.v1.js' });
  assert.equal(typeof ctx.GMCombatantEngineV1.applyOutcomeToCombatant, 'function'); assert.equal(typeof ctx.GMCombatantA16AdapterV1.createAdapter, 'function');
  const out = vm.runInContext(`
    (function () {
      var E = GMCombatantEngineV1, A = GMCombatantA16AdapterV1;
      var rec = E.createCombatantRecord({ actorId: 'npc:test-01', name: 'Test', entityKind: 'monster', disposition: 'hostile', awareOfParty: true,
        statBlock: { armorClass: 12, hitPoints: { maximum: 10 }, abilityScores: { str: 10, dex: 10, con: 10, int: 10, wis: 10, cha: 10 } } }).combatant;
      var r = E.applyOutcomeToCombatant(rec, { kind: 'damage', amount: 4, damageType: 'fire', targetScope: 'selected', source: 'T' }, { eventId: 'browser-evt-01', gameTimeSeconds: 1, round: 1, roomCode: 'R' });
      var adapter = A.createAdapter({ rpc: function () {}, session: {} });   // engine otomatik: window.GMCombatantEngineV1
      return JSON.stringify({ hp: r.combatant.statBlock.hitPoints.current, status: r.status, adapterMethods: Object.keys(adapter).sort(), rpc: A.RPC });
    })()`, ctx);
  const o = JSON.parse(out);
  assert.equal(o.hp, 6); assert.equal(o.status, 'applied');
  assert.deepEqual(o.adapterMethods, ['applyEvent', 'dispatchClockEvents', 'listCombatants', 'removeCombatant', 'resolveTarget', 'routeOutcome', 'upsertCombatant']);
  assert.deepEqual(o.rpc, { GET: 'dnd_get_room_combatants_v1', UPSERT: 'dnd_upsert_room_combatant_v1', REMOVE: 'dnd_remove_room_combatant_v1', APPLY: 'dnd_apply_room_combatant_event_v1' });
});

test('Saflık: motor ve adapter ağ/DOM/depolama/saat/rastgelelik/Supabase API\'si KULLANMAZ', () => {
  const banned = [/\bfetch\s*\(/, /XMLHttpRequest/, /\bdocument\b/, /\bwindow\b/, /\blocalStorage\b/, /\bsessionStorage\b/, /\bindexedDB\b/, /Date\.now/, /new\s+Date\b/, /Math\.random/, /\bsetTimeout\b/, /\bsetInterval\b/, /\bsupabase\b/i, /\bprocess\./, /\bimport\s*\(/, /^\s*import\s/m, /\beval\s*\(/, /new\s+Function/, /crypto\./];
  for (const f of ['src/combatant-engine.v1.js', 'src/combatant-a16-adapter.v1.js']) {
    const code = stripComments(read(f));
    for (const b of banned) assert.ok(!b.test(code), f + ' yasaklı API içeriyor: ' + b);
  }
  // motor hiçbir şey require etmez; adapter yalnızca Node dalında motoru require eder
  assert.ok(!/require\s*\(/.test(stripComments(read('src/combatant-engine.v1.js'))));
  assert.deepEqual([...stripComments(read('src/combatant-a16-adapter.v1.js')).matchAll(/require\s*\(\s*'([^']+)'/g)].map(m => m[1]), ['./combatant-engine.v1.js']);
});

test('Entegrasyon örneği: demo-node.js hatasız çalışır ve tekrar gönderimi idempotent gösterir', () => {
  const r = spawnSync('node', [path.join(ROOT, 'examples', 'integration', 'demo-node.js')], { encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr + r.stdout);
  assert.match(r.stdout, /1\) GM savaşçı ekler: saved/); assert.match(r.stdout, /2\) Eşya sonucu uygulandı: applied/);
  assert.match(r.stdout, /3\) Aynı eylem yeniden gönderildi: already_applied \| ALREADY_APPLIED \| Can: 7/); assert.match(r.stdout, /gerçek Supabase'e hiçbir şey yazılmadı/);
  assert.ok(!/dnd_apply_gm_update|dnd_save_character/.test(r.stdout));
});

test('Kabul matrisi kapsaması: #01…#50 maddelerinin her biri için en az bir test başlığı vardır (ve yinelenmez)', () => {
  const dir = path.join(ROOT, 'tests'); const seen = new Map();
  for (const f of fs.readdirSync(dir).filter(x => /\.test\.js$/.test(x) && x !== '40_umd_examples_coverage.test.js')) {
    for (const m of fs.readFileSync(path.join(dir, f), 'utf8').matchAll(/^test\('#(\d\d)(b?) /gm)) seen.set(m[1] + m[2], (seen.get(m[1] + m[2]) || 0) + 1);
  }
  const missing = []; for (let i = 1; i <= 50; i++) { const k = String(i).padStart(2, '0'); if (!seen.has(k)) missing.push(k); }
  assert.deepEqual(missing, [], 'eksik kabul maddeleri'); 
  const dups = [...seen.entries()].filter(([, n]) => n > 1); assert.deepEqual(dups, []);
});

test('Paket bütünlüğü: zorunlu teslimat dosyaları mevcut ve JSON dosyaları geçerli', () => {
  const need = ['src/combatant-engine.v1.js', 'src/combatant-a16-adapter.v1.js', 'schemas/combatant.v1.schema.json', 'schemas/combatant-event.v1.schema.json', 'schemas/original/combatant.v1.schema.json', 'schemas/original/combatant-event.v1.schema.json',
    'examples/combatant.orc-raider-01.example.json', 'examples/combatant-events.examples.json', 'fixtures/damage-parity-golden.v1.json', 'reference/a1615-excerpts.js', 'reference/a1615-excerpts.manifest.json',
    'supabase/proposed/PROPOSED_NOT_DEPLOYABLE_20261221000000_room_combatants_v1.sql', 'supabase/proposed/PROPOSED_NOT_DEPLOYABLE_20261221000000_room_combatants_v1.rollback.sql', 'supabase/proposed/verify_room_combatants_v1.sql',
    'tools/sql_static_review.py', 'tools/generate-damage-goldens.js'];
  for (const f of need) assert.ok(fs.existsSync(path.join(ROOT, f)), 'eksik: ' + f);
  for (const f of need.filter(f => f.endsWith('.json'))) JSON.parse(read(f));
});
