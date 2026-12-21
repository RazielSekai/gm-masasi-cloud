'use strict';

const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const test = require('node:test');
const assert = require('node:assert/strict');

const fixturesPath = path.join(__dirname, 'fixtures.json');
const fixtures = JSON.parse(fs.readFileSync(fixturesPath, 'utf8'));
const defaultHtmlPath = path.resolve(__dirname, '../../A16_33_6_Anlati_Yonetmeni_PROTOTIP.html');
const htmlPath = path.resolve(process.env.GM_NARRATIVE_HTML || defaultHtmlPath);
const sqlPath = process.env.GM_NARRATIVE_SQL ? path.resolve(process.env.GM_NARRATIVE_SQL) : null;

function readRequired(file, label) {
  if (!fs.existsSync(file)) throw new Error(label + ' bulunamadı: ' + file);
  return fs.readFileSync(file, 'utf8');
}

function sectionBetween(source, start, end, label) {
  const a = source.indexOf(start);
  const b = a < 0 ? -1 : source.indexOf(end, a + start.length);
  if (a < 0 || b < 0 || b <= a) throw new Error(label + ' kaynak bölümünün sınırları bulunamadı.');
  return source.slice(a, b);
}

const html = readRequired(htmlPath, 'Anlatı HTML kaynağı');
const code = [
  sectionBetween(html, '  function atlasSlug(value){', '  function characterAgeValue(', 'atlasSlug'),
  sectionBetween(html, '  function normalizeGmMemory(raw){', '  const GM_MEMORY_ACTIVE_LIMIT=', 'normalizeGmMemory'),
  sectionBetween(html, '  function narrativeNpcIdV1(npc){', '  async function fetchNarrativeContextV1(){', 'NPC seçim fonksiyonları'),
  sectionBetween(html, '  function compactNarrativeContextV1(', '  function fitGMUpdatePacketBudgetV1(', 'NPC bağlamı biçimlendirme'),
  sectionBetween(html, '  function fitGMUpdatePacketBudgetV1(', '  function fitGMStartPacketBudgetV1(', 'paket bütçesi'),
].join('\n');

function makeRuntime(snapshot = { room: { world_state: '' }, players: [] }) {
  const sandbox = {
    snapshot,
    GM_CHATGPT_TRANSFER_BUDGET_V1: 9000,
    // normalizeCombatState is isolated because narrativeSceneNpcIdsV1 only needs
    // the validated active flag and combat order, not the full combat engine.
    normalizeCombatState(raw) {
      return raw && typeof raw === 'object' && raw.active === true
        ? raw
        : { active: false, order: [] };
    },
    compactText(value, max = 240) {
      const text = String(value ?? '').replace(/\s+/g, ' ').trim();
      if (!text) return '';
      return text.length > max ? text.slice(0, max - 1).trimEnd() + '…' : text;
    },
  };
  vm.createContext(sandbox);
  vm.runInContext(code, sandbox, { filename: 'gm-masasi-narrative-source-extract.cjs' });
  return sandbox;
}

function memoryFromFixture(f) {
  return { version: 1, campaign: 'Denetim', scene: f.scene, game_time_seconds: 0,
    combat: f.combat, npcs: f.npcs, quests: [], clues: [], decisions: [], open_threads: [], character_facts: [] };
}

const runtime = makeRuntime({ room: { world_state: '' }, players: [
  { id: 'player-1', display_name: 'Oyuncu 1' },
  { id: 'player-2', display_name: 'Oyuncu 2' },
  { id: 'player-3', display_name: 'Oyuncu 3' },
] });

// Positive controls: cases that should be selected by the current implementation.
test('NPC seçimi — savaş sırasındaki NPC sahne listesine alınır', () => {
  const f = fixtures.npcSelection.combatParticipant;
  assert.deepEqual(Array.from(runtime.narrativeSceneNpcIdsV1(memoryFromFixture(f))), f.expectedIds);
});

test('NPC seçimi — açık mevcudiyet işareti bulunan NPC alınır', () => {
  const f = fixtures.npcSelection.explicitPresence;
  assert.deepEqual(Array.from(runtime.narrativeSceneNpcIdsV1(memoryFromFixture(f))), f.expectedIds);
});

test('NPC seçimi — aynı NPC savaş ve hafıza kaydından iki kez eklenmez', () => {
  const memory = memoryFromFixture(fixtures.npcSelection.explicitPresence);
  memory.combat = { active: true, order: [{ actorId: 'npc:elyra-sovan', actorName: 'Elyra', actorType: 'npc' }] };
  const ids = Array.from(runtime.narrativeSceneNpcIdsV1(memory));
  assert.equal(ids.filter(x => x === 'npc:elyra-sovan').length, 1);
});

// Known selection weaknesses. These tests PASS when they reproduce the defect;
// their names explicitly say REPRO so a green test run is not mistaken for safety.
test('REPRO — yalnızca adı anılan ama sahnede olmayan NPC yanlışlıkla seçiliyor', () => {
  const f = fixtures.npcSelection.mentionWithoutPresence;
  const ids = Array.from(runtime.narrativeSceneNpcIdsV1(memoryFromFixture(f)));
  assert.ok(ids.includes(f.expectedFalsePositive), 'Bilinen yanlış pozitif yeniden üretilemedi: ' + JSON.stringify(ids));
});

test('REPRO — yalnızca aynı şehir konumunda olmak NPC’yi sahneye dahil ediyor', () => {
  const f = fixtures.npcSelection.locationWithoutPresence;
  const ids = Array.from(runtime.narrativeSceneNpcIdsV1(memoryFromFixture(f)));
  assert.ok(ids.includes(f.expectedFalsePositive), 'Bilinen konum yanlış pozitifi yeniden üretilemedi: ' + JSON.stringify(ids));
});

test('NPC seçimi — mevcut sekiz NPC sınırı uygulanır ve dokuzuncu kayıt dışarıda kalır', () => {
  const f = fixtures.npcSelection.moreThanEight;
  const ids = Array.from(runtime.narrativeSceneNpcIdsV1(memoryFromFixture(f)));
  assert.equal(ids.length, f.expectedCount);
  assert.ok(!ids.includes(f.omittedId));
});

// Context compaction and serialization.
test('NPC bağlamı — sıkıştırma atlanan bilinen/bilinmeyen referansları sayar', () => {
  const original = { session: {}, npc_context: [fixtures.contextCompaction] };
  const compacted = runtime.compactNarrativeContextV1(original, 180, 5);
  const npc = compacted.npc_context[0];
  assert.equal(npc.known_fact_refs.length, 5);
  assert.equal(npc.unaware_fact_refs.length, 5);
  assert.equal(npc.context_omissions.known_fact_refs, 2);
  assert.equal(npc.context_omissions.unaware_fact_refs, 1);
  assert.equal(npc.context_omissions.agenda_compacted, true);
});

test('REPRO — biçimlendirici önceki anlatı tonu ve NPC tepkilerini aktarmıyor', () => {
  const formatted = runtime.formatNarrativeContextV1({
    session: { q_streak: 2, tension: 4, tone: 'melancholic', npc_reactions: ['Elyra konuşmayı yarıda kesti.'] },
    npc_context: [],
  });
  assert.ok(formatted.includes('q_streak=2'));
  assert.ok(!formatted.includes('melancholic'));
  assert.ok(!formatted.includes('konuşmayı yarıda kesti'));
});

test('NPC bağlamı — ilişki değerleri oyuncu kimliğiyle eşleştirilir', () => {
  runtime.snapshot.players = [{ id: 'player-1', display_name: 'Lorian' }];
  const formatted = runtime.formatNarrativeContextV1({ session: {}, npc_context: [{
    npc_id: 'npc:elyra-sovan', name: 'Elyra', relationships: [{ player_id: 'player-1', trust: 3, romance: 0, jealousy: 0 }]
  }] });
  assert.match(formatted, /İLİŞKİ Lorian güven=3 romantizm=0 kıskançlık=0/);
  runtime.snapshot.players = [];
});

// Packet budget behavior.
test('Paket bütçesi — önce sahne dışı arşivi çıkarır', () => {
  const rows = [
    { label: 'çekirdek', text: 'x'.repeat(7000) },
    { label: 'İlgili geçmiş arşiv kayıtları', text: 'a'.repeat(2500) },
  ];
  const result = runtime.fitGMUpdatePacketBudgetV1(rows);
  assert.ok(result.charCount <= 9000);
  assert.ok(result.warnings.some(x => x.includes('arşiv')));
  assert.ok(!result.text.includes('a'.repeat(100)));
});

test('Paket bütçesi — serbest konuşmalardan son dört satırı tutup satırları kısaltır', () => {
  const chats = ['SERBEST_KONUŞMA', ...Array.from({ length: 10 }, (_, i) => 'P' + i + ':' + String(i).repeat(500))].join('\n');
  const result = runtime.fitGMUpdatePacketBudgetV1([
    { label: 'çekirdek', text: 'x'.repeat(7500) },
    { label: 'Bu turun serbest konuşmaları', text: chats },
  ]);
  assert.ok(result.warnings.some(x => x.includes('son dört')));
  assert.ok(result.text.includes('P6:'));
  assert.ok(result.text.includes('P9:'));
  assert.ok(!result.text.includes('P5:'));
  assert.ok(result.charCount <= 9000);
});

test('Paket bütçesi — kritik içerik sığmıyorsa kırpmak yerine hata verir', () => {
  assert.throws(() => runtime.fitGMUpdatePacketBudgetV1([
    { label: 'kritik veri', text: 'x'.repeat(9500) },
  ]), /9\.000 sınırına sığmadı/);
});

// Static source-flow checks. These inspect the real HTML text, not rewritten app functions.
test('REPRO — genel önizleme buildPacket NPC özel bağlamını almıyor, copyPacket alıyor', () => {
  const buildPacket = sectionBetween(html, '  function buildPacket(){', '  function buildGMArchiveQueryV4(){', 'buildPacket');
  const copyPacket = sectionBetween(html, '  async function copyPacket(){', '  function buildCharacterAvatarPrompt(', 'copyPacket');
  assert.match(buildPacket, /buildPacketSectionsV4\(pendingV4InventoryBatch\)/);
  assert.doesNotMatch(buildPacket, /fetchNarrativeContextV1/);
  assert.match(copyPacket, /fetchNarrativeContextV1\(\)/);
  assert.match(copyPacket, /buildPacketSectionsV4\(pendingV4InventoryBatch,narrativeContext\)/);
});

test('Oyuncu hamleleri — V4 paketleyicisi o turdaki her hamleyi oyuncu kimliğiyle yazar', () => {
  const packetBuilder = sectionBetween(html, '  function buildPacketSectionsV4(', '  function buildPacket(){', 'buildPacketSectionsV4');
  assert.match(packetBuilder, /m\.kind==='action'&&m\.turn_no===room\.turn_no/);
  assert.match(packetBuilder, /actions\.map\(/);
  assert.match(packetBuilder, /displayName\(m\.player_id\)/);
  assert.match(packetBuilder, /m\.content/);
});

test('REPRO — ana uygulama yolundaki kısmi sonuç bildirimi NE_STORAGE_ERROR kodunu kapsamıyor', () => {
  const applyReply = sectionBetween(html, '  async function applyGMReply(){', '  // Catch newly rendered interface fragments', 'applyGMReply');
  const normalApplyPath = applyReply.slice(applyReply.indexOf('if(!pendingGMUpdate)'));
  assert.match(normalApplyPath, /NE_SCHEMA_INVALID/);
  assert.match(normalApplyPath, /NE_ATOMIC_STATE_REJECTED/);
  assert.doesNotMatch(normalApplyPath, /NE_STORAGE_ERROR/);
});

// SQL checks are opt-in because the reviewed migration is not committed beside
// the GitHub prototype in this branch. No live database is touched.
if (!sqlPath || !fs.existsSync(sqlPath)) {
  test('SQL entegrasyon kontrolleri — migration dosyası sağlanmadı (atlanıyor)', { skip: true }, () => {});
} else {
  const sql = fs.readFileSync(sqlPath, 'utf8');
  test('REPRO — bağlam okuma RPC’si aktif sahne NPC durumuna yazıyor', () => {
    const fn = sectionBetween(sql, 'CREATE OR REPLACE FUNCTION public.dnd_get_narrative_context_v1(', '$function$;', 'dnd_get_narrative_context_v1');
    assert.match(fn, /INSERT INTO public\.narrative_session_state/);
    assert.match(fn, /active_scene_npc_ids=EXCLUDED\.active_scene_npc_ids/);
  });
  test('REPRO — bilgi edinimi kontrolü NPC adı, ipucu adı ve öğrenme fiilini genel metinde arıyor', () => {
    const fn = sectionBetween(sql, 'CREATE OR REPLACE FUNCTION public.dnd_apply_gm_update_v4(', 'END;\n$function$;', 'dnd_apply_gm_update_v4');
    assert.match(fn, /position\(lower\(v_npc_name\) in v_reply_lower\)/);
    assert.match(fn, /position\(lower\(v_fact_title\) in v_reply_lower\)/);
    assert.match(fn, /v_reply_lower !~ '\(öğren\|duy/);
  });
}

console.log('Anlatı denetimi kaynağı: ' + htmlPath);
console.log('Senaryo fikstürü: ' + fixturesPath);
if (sqlPath) console.log('SQL kaynağı: ' + sqlPath);
