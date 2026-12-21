const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');
const source = process.argv[2];
const target = process.argv[3];
if (!source || !target) throw Error('Kullanım: node build_narrative_prototype.cjs kaynak.html hedef.html');
if (path.resolve(source) === path.resolve(target)) throw Error('Kaynak dosya üzerine yazılamaz.');
const original = fs.readFileSync(source, 'utf8');
let html = original;
function replaceOnce(from, to) {
  const i = html.indexOf(from);
  if (i < 0 || html.indexOf(from, i + from.length) >= 0) throw Error('Beklenen tek kaynak parçası bulunamadı: ' + from.slice(0, 90));
  html = html.slice(0, i) + to + html.slice(i + from.length);
}
const director = 'ANLATI YÖNETMENİ V1: Hamleleri niyet ve girişim olarak ayır. Onaylı olayları, zarları ve mevcut kuralları koru; gerekirse zar iste ve sonucu bekle. Sahnenin işlevini seç, oyuncuların katkılarını neden-sonuç bağıyla birleştir. NPC kendi amacı, bilgisi, sınırları ve geçmişine göre tepki versin. Somut duyusal ayrıntıları seç; diyalog ve tempoyu çeşitlendir. Oyuncu adına duygu veya karar yazma. Romantizmi otomatik artırma. Son metni bilgi sızıntısı, süreklilik, mekanik çelişki ve tekrar açısından denetle. Çözülmemiş kararı oyuncuya bırak.';
replaceOnce('  function buildGMUpdateV4Template(inventoryBatch=null){',
  '  // A16.33.5 tabanlı anlatı prototipi. Geri dönüş için false yapın.\n  const GM_NARRATIVE_DIRECTOR_V1 = true;\n  const GM_NARRATIVE_DIRECTOR_RULES_V1 = ' + JSON.stringify(director) + ';\n  function buildGMUpdateV4Template(inventoryBatch=null){');
replaceOnce("narrative:'[Türkçe oyun anlatısı; 450–900 karakter hedef, 2.500 karakter üst sınır.]'",
  "narrative:GM_NARRATIVE_DIRECTOR_V1?'[Türkçe oyun anlatısı; uzunluk sahneye göre değişir, en fazla 2.500 karakter.]':'[Türkçe oyun anlatısı; 450–900 karakter hedef, 2.500 karakter üst sınır.]'");
replaceOnce('DİĞER: spell_ops ve engine_events.combat/map boş.',
  "${GM_NARRATIVE_DIRECTOR_V1 ? GM_NARRATIVE_DIRECTOR_RULES_V1 + String.fromCharCode(10) : ''}DİĞER: spell_ops ve engine_events.combat/map boş.");
replaceOnce('Anlatıyı kısaltıp yeniden gönder. Okunabilir oyun akışı için hedef 450–900 karakter.',
  'Anlatıyı sahnenin anlamını koruyarak kısaltıp yeniden gönder.');
function compileScripts(text) {
  let count = 0, errors = [];
  const re = /<script\b([^>]*)>([\s\S]*?)<\/script\s*>/gi;
  for (const m of text.matchAll(re)) {
    if (/\bsrc\s*=|\btype\s*=\s*["'](?:application\/json|text\/plain)/i.test(m[1])) continue;
    count++;
    try { new vm.Script(m[2], {filename: 'inline-' + count + '.js'}); }
    catch (e) { errors.push({script: count, error: String(e.message)}); }
  }
  return {count, errors};
}
const before = compileScripts(original), after = compileScripts(html);
if (JSON.stringify(before) !== JSON.stringify(after)) throw Error('JavaScript sözdizimi değişti: ' + JSON.stringify({before,after}));
if (after.errors.length) throw Error('Kaynakta veya çıktıda sözdizimi hatası var: ' + JSON.stringify(after));
fs.writeFileSync(target, html, 'utf8');
console.log(JSON.stringify({source,target,originalChars:original.length,prototypeChars:html.length,inlineScripts:after.count,syntaxErrors:after.errors.length,addedPromptChars:director.length},null,2));
