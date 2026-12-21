'use strict';

const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const assert = require('node:assert/strict');

const htmlPath = path.resolve(__dirname, '../../Anlati_Laboratuvari_V1.html');
const html = fs.readFileSync(htmlPath, 'utf8');
const scripts = [...html.matchAll(/<script>([\s\S]*?)<\/script>/g)].map(match => match[1]);

function loadScenarioData() {
  assert.equal(scripts.length, 1, 'Laboratuvarda tek bir yerel betik olmalı.');
  const script = scripts[0];
  const start = script.indexOf('const common =');
  const end = script.indexOf('let current=0;');
  assert.ok(start >= 0 && end > start, 'Senaryo veri bölümü bulunamadı.');
  return new Function(script.slice(start, end) + '\nreturn { common, cases };')();
}

test('Laboratuvar sayfası Türkçe belge olarak tanımlı', () => {
  assert.match(html, /<html lang="tr">/);
  assert.match(html, /<title>GM Masası — Anlatı Laboratuvarı V1<\/title>/);
});

test('Laboratuvar harici betik, stil veya uzak servis yüklemiyor', () => {
  assert.doesNotMatch(html, /<script[^>]+src=/i);
  assert.doesNotMatch(html, /<link[^>]+stylesheet/i);
  assert.doesNotMatch(html, /\b(fetch|XMLHttpRequest|WebSocket)\s*\(/);
});

test('Laboratuvarda tam on sabit senaryo bulunuyor', () => {
  const { cases } = loadScenarioData();
  assert.equal(cases.length, 10);
});

test('Her senaryonun girdisi, beklentisi, hata işaretleri ve kontrol listesi var', () => {
  const { cases } = loadScenarioData();
  for (const [index, scenario] of cases.entries()) {
    assert.ok(scenario.title, 'Başlık eksik: ' + index);
    assert.ok(scenario.category, 'Kategori eksik: ' + scenario.title);
    assert.ok(scenario.prompt && scenario.prompt.length > 80, 'Test girdisi eksik: ' + scenario.title);
    assert.ok(Array.isArray(scenario.expected) && scenario.expected.length >= 3, 'Beklenti eksik: ' + scenario.title);
    assert.ok(Array.isArray(scenario.failure) && scenario.failure.length >= 3, 'Hata işareti eksik: ' + scenario.title);
    assert.ok(Array.isArray(scenario.checks) && scenario.checks.length >= 3, 'Kontrol listesi eksik: ' + scenario.title);
    assert.ok(Array.isArray(scenario.scores) && scenario.scores.length === 5, 'Puan ölçütleri eksik: ' + scenario.title);
  }
});

test('Senaryo girdileri ortak irade ve bilgi güvenliği kurallarını içeriyor', () => {
  const { common, cases } = loadScenarioData();
  assert.match(common, /yalnızca aşağıdaki test sahnesinin doğrulanmış bilgilerini kullan/i);
  assert.match(common, /düşüncelerini, duygularını veya kararlarını/i);
  assert.match(common, /Niyet ile girişimi gerçekleşmiş sonuç sayma/i);
  assert.match(common, /Verilmemiş zar sonucu/i);
  assert.ok(cases.every(scenario => scenario.prompt.length > 0));
});

test('Laboratuvar yanıtı ve değerlendirmeyi dışa aktarma arayüzüne sahip', () => {
  assert.match(html, /id="output"/);
  assert.match(html, /id="notes"/);
  assert.match(html, /id="exportAll"/);
  assert.match(html, /gm-masasi-anlati-laboratuvari-sonuclari\.json/);
});

test('Laboratuvarın tüm istemci betiği sözdizimi açısından geçerli', () => {
  assert.equal(scripts.length, 1);
  assert.doesNotThrow(() => new Function(scripts[0]));
});
