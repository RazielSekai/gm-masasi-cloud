'use strict';
// Tüm .js dosyalarını `node --check` ile, Python aracını py_compile ile sözdizimi açısından denetler.
// UYARI: Bu yalnızca sözdizimi denetimidir; çalıştığının kanıtı DEĞİLDİR (testler ayrıca çalıştırılır).
const fs = require('fs'), path = require('path'), { spawnSync } = require('child_process');
const root = path.join(__dirname, '..');
const files = [];
(function walk(d) { for (const e of fs.readdirSync(d, { withFileTypes: true })) { if (e.name === 'node_modules' || e.name === 'test-output') continue; const p = path.join(d, e.name); if (e.isDirectory()) walk(p); else if (p.endsWith('.js')) files.push(p); } })(root);
let bad = 0;
for (const f of files) { const r = spawnSync(process.execPath, ['--check', f], { encoding: 'utf8' }); const ok = r.status === 0; if (!ok) bad++; console.log((ok ? '[SÖZDİZİMİ OK]  ' : '[SÖZDİZİMİ HATA] ') + path.relative(root, f) + (ok ? '' : '\n' + r.stderr)); }
const py = spawnSync('python3', ['-c', 'import py_compile,sys; py_compile.compile(sys.argv[1], doraise=True)', path.join(root, 'tools', 'sql_static_review.py')], { encoding: 'utf8' });
console.log((py.status === 0 ? '[SÖZDİZİMİ OK]  ' : '[SÖZDİZİMİ HATA] ') + 'tools/sql_static_review.py' + (py.status === 0 ? '' : '\n' + py.stderr)); if (py.status !== 0) bad++;
console.log(`\n${files.length + 1} dosya denetlendi, ${bad} hata.`);
process.exit(bad ? 1 : 0);
