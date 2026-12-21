'use strict';

const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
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

function bootLab() {
  const elements = new Map();
  const handlers = new Map();
  const body = { last: null, appendChild(node) { this.last = node; }, };
  const radios = new Map(['passed', 'failed', 'inconclusive'].map(value => [value, { value, checked: false }]));
  const state = { selectedVerdict: 'inconclusive', copiedText: '', exportedBlob: null, downloadName: '' };
  function element(id) {
    if (!elements.has(id)) {
      elements.set(id, {
        id, value: '', textContent: '', innerHTML: '', checked: false, href: '', download: '',
        addEventListener(type, callback) { handlers.set(id + ':' + type, callback); },
        select() { state.selectedText = this.value; },
        remove() {},
        click() { if (this.download) state.downloadName = this.download; },
      });
    }
    return elements.get(id);
  }
  const document = {
    body,
    getElementById: element,
    createElement: tag => element('created-' + tag + '-' + (elements.size + 1)),
    querySelectorAll(selector) {
      if (selector === '.case-btn' || selector === '#checklist input' || selector === '#checklist input:checked') return [];
      return [];
    },
    querySelector(selector) {
      if (selector === 'input[name="verdict"]:checked') return radios.get(state.selectedVerdict);
      const match = selector.match(/input\[name="verdict"\]\[value="([^"]+)"\]/);
      return match ? radios.get(match[1]) : null;
    },
    execCommand(command) {
      if (command === 'copy' && body.last) state.copiedText = body.last.value;
      return command === 'copy';
    },
  };
  class FakeBlob {
    constructor(parts, options) { this.parts = parts; this.type = options && options.type; }
  }
  const URLApi = {
    createObjectURL(blob) { state.exportedBlob = blob; return 'blob:test-export'; },
    revokeObjectURL() {},
  };
  const context = {
    document,
    navigator: {},
    window: { isSecureContext: false },
    confirm: () => true,
    Blob: FakeBlob,
    URL: URLApi,
  };
  vm.createContext(context);
  vm.runInContext(scripts[0], context, { filename: 'Anlati_Laboratuvari_V1.inline.js' });
  return { elements, handlers, radios, state };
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

test('Laboratuvar gezinti, kopyalama, yanıtı koruma ve dışa aktarma akışını yürütür', async () => {
  const lab = bootLab();
  assert.equal(lab.elements.get('caseNumber').textContent, 'TEST 01 / 10');

  await lab.handlers.get('copyPrompt:click')();
  assert.match(lab.state.copiedText, /Sen GM Masası'nın mevcut hikâye motorunu sınayan/);
  assert.match(lab.state.copiedText, /Güney Hanı/);

  lab.elements.get('output').value = 'Örnek model yanıtı';
  lab.elements.get('notes').value = 'İlk gözlem';
  lab.state.selectedVerdict = 'passed';
  lab.handlers.get('saveNext:click')();
  assert.equal(lab.elements.get('caseNumber').textContent, 'TEST 02 / 10');

  lab.handlers.get('prev:click')();
  assert.equal(lab.elements.get('caseNumber').textContent, 'TEST 01 / 10');
  assert.equal(lab.elements.get('output').value, 'Örnek model yanıtı');
  assert.equal(lab.elements.get('notes').value, 'İlk gözlem');

  lab.handlers.get('exportAll:click')();
  assert.equal(lab.state.downloadName, 'gm-masasi-anlati-laboratuvari-sonuclari.json');
  assert.ok(lab.state.exportedBlob);
  const json = JSON.parse(lab.state.exportedBlob.parts[0]);
  assert.equal(json.cases.length, 10);
  assert.equal(json.cases[0].evaluation.output, 'Örnek model yanıtı');
});
