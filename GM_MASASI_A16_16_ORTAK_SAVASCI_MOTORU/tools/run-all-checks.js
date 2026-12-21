'use strict';
// Tüm denetimleri sırayla çalıştırır ve özet tablo verir. Çıkış kodu: hepsi geçtiyse 0.
const { spawnSync } = require('child_process'); const path = require('path');
const root = path.join(__dirname, '..');
const steps = [
  ['Node sözdizimi (node --check) + py_compile', process.execPath, ['tools/check-syntax.js']],
  ['Otomatik testler (node --test)', process.execPath, ['--test', ...require('fs').readdirSync(path.join(root, 'tests')).filter(f => f.endsWith('.test.js')).map(f => 'tests/' + f)]],
  ['SQL statik inceleme (Postgres ayrıştırması DEĞİL)', 'python3', ['tools/sql_static_review.py', 'supabase/proposed/PROPOSED_NOT_DEPLOYABLE_20261221000000_room_combatants_v1.sql', 'supabase/proposed/PROPOSED_NOT_DEPLOYABLE_20261221000000_room_combatants_v1.rollback.sql']],
  ['Entegrasyon demosu', process.execPath, ['examples/integration/demo-node.js']]
];
const rows = []; let failed = 0;
for (const [name, cmd, args] of steps) { const r = spawnSync(cmd, args, { cwd: root, encoding: 'utf8' }); const ok = r.status === 0; if (!ok) { failed++; process.stdout.write(r.stdout + r.stderr); } rows.push([ok ? 'GEÇTİ' : 'KALDI', name]); }
console.log('\n=== ÖZET ==='); rows.forEach(r => console.log(`[${r[0]}] ${r[1]}`));
console.log('\nNOT: resmi ajv 2020-12 doğrulaması (npm run test:schema:ajv) ve gerçek Postgres doğrulaması (supabase/proposed/verify_room_combatants_v1.sql) ayrı adımlardır; bu çalıştırmaya dahil DEĞİLDİR.');
process.exit(failed ? 1 : 0);
