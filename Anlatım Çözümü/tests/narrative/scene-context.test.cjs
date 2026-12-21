'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { resolveSceneContext } = require('./scene-context.cjs');

function base(overrides = {}) {
  return {
    turn: 5,
    previousSceneId: 'scene-a',
    scene: { sceneId: 'scene-a', confirmed: true, sourceRef: 'event:scene-open', locationRef: 'place:inn' },
    npcs: [
      { id: 'npc:elyra', name: 'Elyra' },
      { id: 'npc:veyr', name: 'Veyr' },
      { id: 'npc:neris', name: 'Neris' },
    ],
    ...overrides,
  };
}

function presentEvidence(npcId, extra = {}) {
  return {
    npcId, status: 'present', sceneId: 'scene-a', confirmed: true,
    sourceRef: 'event:' + npcId + ':present', validFromTurn: 3, ...extra,
  };
}

test('CTX-01 — NPC adının anılması onu sahneye sokmaz', () => {
  const out = resolveSceneContext(base({ mentionedNpcIds: ['npc:elyra'] }));
  assert.equal(out.participants.find(x => x.npcId === 'npc:elyra').presence, 'mentioned');
  assert.deepEqual(out.selectedNpcIds, []);
});

test('CTX-02 — geçerli ve güncel sahne kanıtı NPC’yi present yapar', () => {
  const out = resolveSceneContext(base({ presenceEvidence: [presentEvidence('npc:elyra')] }));
  assert.equal(out.participants.find(x => x.npcId === 'npc:elyra').presence, 'present');
  assert.deepEqual(out.selectedNpcIds, ['npc:elyra']);
});

test('CTX-03 — önceki turda süresi dolmuş mevcudiyet kanıtı reddedilir', () => {
  const out = resolveSceneContext(base({ presenceEvidence: [presentEvidence('npc:elyra', { validUntilTurn: 4 })] }));
  assert.equal(out.participants.find(x => x.npcId === 'npc:elyra').presence, 'unknown');
});

test('CTX-04 — başka sahneye ait kanıt geçerli sahneye taşınmaz', () => {
  const out = resolveSceneContext(base({ presenceEvidence: [presentEvidence('npc:elyra', { sceneId: 'scene-old' })] }));
  assert.equal(out.participants.find(x => x.npcId === 'npc:elyra').presence, 'unknown');
});

test('CTX-05 — kaynak referansı olmayan kanıt kabul edilmez', () => {
  const out = resolveSceneContext(base({ presenceEvidence: [presentEvidence('npc:elyra', { sourceRef: '' })] }));
  assert.equal(out.participants.find(x => x.npcId === 'npc:elyra').presence, 'unknown');
});

test('CTX-06 — nearby, present sayılmaz ve NPC seçimine girmez', () => {
  const out = resolveSceneContext(base({ presenceEvidence: [presentEvidence('npc:elyra', { status: 'nearby' })] }));
  assert.equal(out.participants.find(x => x.npcId === 'npc:elyra').presence, 'nearby');
  assert.deepEqual(out.selectedNpcIds, []);
  assert.deepEqual(out.nearbyNpcIds, ['npc:elyra']);
});

test('CTX-07 — doğrulanmış ve etkin çatışma katılımcısı sahneye alınır', () => {
  const out = resolveSceneContext(base({ combat: {
    active: true, validated: true, sceneId: 'scene-a', sourceRef: 'combat:turn-5',
    order: [{ actorId: 'npc:veyr', actorType: 'npc' }],
  } }));
  assert.deepEqual(out.selectedNpcIds, ['npc:veyr']);
});

test('CTX-08 — doğrulanmamış çatışma kaydı katılımcı kanıtı değildir', () => {
  const out = resolveSceneContext(base({ combat: {
    active: true, validated: false, sceneId: 'scene-a', sourceRef: 'combat:turn-5',
    order: [{ actorId: 'npc:veyr', actorType: 'npc' }],
  } }));
  assert.deepEqual(out.selectedNpcIds, []);
});

test('CTX-09 — etkin olmayan çatışmanın eski sırası sahneye taşınmaz', () => {
  const out = resolveSceneContext(base({ combat: {
    active: false, validated: true, sceneId: 'scene-a', sourceRef: 'combat:old',
    order: [{ actorId: 'npc:veyr', actorType: 'npc' }],
  } }));
  assert.deepEqual(out.selectedNpcIds, []);
});

test('CTX-10 — NPC sınırında dışarıda kalanlar açıkça raporlanır', () => {
  const npcs = Array.from({ length: 10 }, (_, i) => ({ id: 'npc:' + i, name: 'NPC ' + i }));
  const presenceEvidence = npcs.map(n => presentEvidence(n.id));
  const out = resolveSceneContext(base({ npcs, presenceEvidence, maxNpcParticipants: 8 }));
  assert.equal(out.selectedNpcIds.length, 8);
  assert.deepEqual(out.omittedPresentNpcIds, ['npc:8', 'npc:9']);
  assert.ok(out.diagnostics.includes('PRESENT_NPC_LIMIT_REACHED'));
});

test('CTX-11 — üç oyuncunun eylemi ayrı ayrı korunur', () => {
  const actions = [
    { playerId: 'p1', moveId: 'm1', intent: 'Kapıyı gözlüyorum', attempt: 'Yaklaşıp bakıyorum' },
    { playerId: 'p2', moveId: 'm2', intent: 'Elyra ile konuşuyorum', attempt: 'Soru soruyorum' },
    { playerId: 'p3', moveId: 'm3', intent: 'Arka çıkışı kontrol ediyorum', attempt: 'Koridora geçiyorum' },
  ];
  const out = resolveSceneContext(base({ playerActions: actions }));
  assert.deepEqual(out.playerActions.map(x => x.moveId), ['m1', 'm2', 'm3']);
  assert.equal(out.playerActions.length, 3);
});

test('CTX-12 — doğrulanmamış sonuç başarıya çevrilmez', () => {
  const out = resolveSceneContext(base({ playerActions: [{
    playerId: 'p1', moveId: 'm1', intent: 'Kapıyı aç', attempt: 'Kilidi zorluyorum',
    resolvedOutcome: { value: 'Kapı açıldı', confirmed: false, sourceRef: 'event:unverified' },
  }] }));
  assert.equal(out.playerActions[0].resolvedOutcome, null);
});

test('CTX-13 — kaynaklı ve doğrulanmış sonuç korunur', () => {
  const out = resolveSceneContext(base({ playerActions: [{
    playerId: 'p1', moveId: 'm1', intent: 'Kapıyı aç', attempt: 'Anahtarı kullanıyorum',
    resolvedOutcome: { value: 'Kapı açıldı', confirmed: true, sourceRef: 'resolution:42' },
  }] }));
  assert.deepEqual(out.playerActions[0].resolvedOutcome, { value: 'Kapı açıldı', sourceRef: 'resolution:42' });
});

test('CTX-14 — doğrudan söylenen bilgi kanıtlı alıcıya bağlanır', () => {
  const event = {
    npcId: 'npc:veyr', factRef: 'fact:neris-location', eventId: 'event:conversation-1',
    sourceRef: 'chat:line-18', sceneId: 'scene-a', turn: 5, confirmed: true, channel: 'told',
    recipientEvidence: { confirmed: true, npcId: 'npc:veyr', eventId: 'event:conversation-1', sourceRef: 'chat:recipient' },
  };
  const out = resolveSceneContext(base({ knowledgeEvents: [event] }));
  assert.equal(out.knowledgeEvents.length, 1);
  assert.equal(out.knowledgeEvents[0].epistemicStatus, 'knows');
  assert.equal(out.knowledgeEvents[0].npcId, 'npc:veyr');
});

test('CTX-15 — bilgi edinme olayı kaynak referansı olmadan kabul edilmez', () => {
  const event = {
    npcId: 'npc:veyr', factRef: 'fact:secret', eventId: 'event:1', sourceRef: '',
    sceneId: 'scene-a', turn: 5, confirmed: true, channel: 'told',
    recipientEvidence: { confirmed: true, npcId: 'npc:veyr', eventId: 'event:1', sourceRef: 'recipient:1' },
  };
  const out = resolveSceneContext(base({ knowledgeEvents: [event] }));
  assert.equal(out.knowledgeEvents.length, 0);
  assert.ok(out.diagnostics.includes('UNPROVEN_KNOWLEDGE_EVENTS_IGNORED'));
});

test('CTX-16 — alıcı/tanık kanıtı olmayan bilgi sızdırılmaz', () => {
  const event = {
    npcId: 'npc:veyr', factRef: 'fact:secret', eventId: 'event:1', sourceRef: 'event:source',
    sceneId: 'scene-a', turn: 5, confirmed: true, channel: 'heard',
  };
  const out = resolveSceneContext(base({ knowledgeEvents: [event] }));
  assert.equal(out.knowledgeEvents.length, 0);
});

test('CTX-17 — başka NPC için hazırlanmış alıcı kanıtı eşleşmez', () => {
  const event = {
    npcId: 'npc:veyr', factRef: 'fact:secret', eventId: 'event:1', sourceRef: 'event:source',
    sceneId: 'scene-a', turn: 5, confirmed: true, channel: 'told',
    recipientEvidence: { confirmed: true, npcId: 'npc:elyra', eventId: 'event:1', sourceRef: 'recipient:1' },
  };
  const out = resolveSceneContext(base({ knowledgeEvents: [event] }));
  assert.equal(out.knowledgeEvents.length, 0);
});

test('CTX-18 — söylenti, söylenti niteliğini korur', () => {
  const event = {
    npcId: 'npc:veyr', factRef: 'fact:rumor', eventId: 'event:rumor', sourceRef: 'event:source',
    sceneId: 'scene-a', turn: 5, confirmed: true, channel: 'rumor', epistemicStatus: 'knows',
    recipientEvidence: { confirmed: true, npcId: 'npc:veyr', eventId: 'event:rumor', sourceRef: 'recipient:rumor' },
  };
  const out = resolveSceneContext(base({ knowledgeEvents: [event] }));
  assert.equal(out.knowledgeEvents[0].epistemicStatus, 'rumor');
});

test('CTX-19 — çıkarım kesin bilgiye yükseltilmez', () => {
  const event = {
    npcId: 'npc:veyr', factRef: 'fact:deduction', eventId: 'event:deduction', sourceRef: 'event:source',
    sceneId: 'scene-a', turn: 5, confirmed: true, channel: 'inferred', epistemicStatus: 'knows',
    witnessEvidence: { confirmed: true, npcId: 'npc:veyr', eventId: 'event:deduction', sourceRef: 'witness:1' },
  };
  const out = resolveSceneContext(base({ knowledgeEvents: [event] }));
  assert.equal(out.knowledgeEvents[0].epistemicStatus, 'believes');
});

test('CTX-20 — sahne sürekliliği eşleşen kimlikle belirlenir', () => {
  assert.equal(resolveSceneContext(base()).scene.continuity, 'continue');
});

test('CTX-21 — farklı sahne kimliği geçiştir', () => {
  const out = resolveSceneContext(base({ scene: { sceneId: 'scene-b', confirmed: true, sourceRef: 'scene:event' } }));
  assert.equal(out.scene.continuity, 'transition');
});

test('CTX-22 — kimliklerden biri yoksa süreklilik bilinmiyor kalır', () => {
  const out = resolveSceneContext(base({ previousSceneId: null }));
  assert.equal(out.scene.continuity, 'unknown');
});

test('CTX-23 — serbest sahne metninden sahne amacı uydurulmaz', () => {
  const out = resolveSceneContext(base({ scene: {
    sceneId: 'scene-a', confirmed: true, sourceRef: 'event:scene-open',
    description: 'Romantik konuşma ve büyük bir savaş başlıyor.',
  } }));
  assert.equal(out.scene.purposePrimary, 'unspecified');
});

test('CTX-24 — kaynaklı ve doğrulanmış sahne amacı kabul edilir', () => {
  const out = resolveSceneContext(base({ purpose: {
    primary: 'romance', confirmed: true, sourceRef: 'plan:scene-5', sceneId: 'scene-a',
  } }));
  assert.equal(out.scene.purposePrimary, 'romance');
});

test('CTX-25 — çözümleyici girdiyi değiştirmez', () => {
  const input = base({
    presenceEvidence: [presentEvidence('npc:elyra')],
    playerActions: [{ playerId: 'p1', moveId: 'm1', intent: 'Konuş', attempt: 'Soru sor' }],
  });
  const before = structuredClone(input);
  resolveSceneContext(input);
  assert.deepEqual(input, before);
});

test('CTX-26 — metin içinde geçen NPC adı, yapılandırılmış anılma kaydı olmadan katılımcı yapmaz', () => {
  const out = resolveSceneContext(base({ narrationText: 'Elyra bu odada olmalı.' }));
  assert.equal(out.participants.find(x => x.npcId === 'npc:elyra').presence, 'unknown');
});

test('CTX-27 — geçersiz sahne amacı reddedilir', () => {
  const out = resolveSceneContext(base({ purpose: {
    primary: 'guaranteed-romance', confirmed: true, sourceRef: 'plan:1', sceneId: 'scene-a',
  } }));
  assert.equal(out.scene.purposePrimary, 'unspecified');
});

test('CTX-28 — aynı NPC için birden çok kanıt tekrarlı katılımcı üretmez', () => {
  const out = resolveSceneContext(base({ presenceEvidence: [
    presentEvidence('npc:elyra', { sourceRef: 'event:one' }),
    presentEvidence('npc:elyra', { sourceRef: 'event:two' }),
  ] }));
  assert.equal(out.participants.filter(x => x.npcId === 'npc:elyra').length, 1);
});

test('CTX-29 — NPC listesinde bulunmayan kimlik sahneye eklenmez', () => {
  const out = resolveSceneContext(base({ presenceEvidence: [presentEvidence('npc:unknown')] }));
  assert.ok(!out.participants.some(x => x.npcId === 'npc:unknown'));
});

test('CTX-30 — katılımcı sınırında savaş aktörleri diğer sahne katılımcılarından önce seçilir', () => {
  const npcs = Array.from({ length: 9 }, (_, i) => ({ id: 'npc:' + i, name: 'NPC ' + i }));
  const presenceEvidence = npcs.slice(0, 8).map(n => presentEvidence(n.id));
  const out = resolveSceneContext(base({
    npcs,
    presenceEvidence,
    maxNpcParticipants: 8,
    combat: {
      active: true, validated: true, sceneId: 'scene-a', sourceRef: 'combat:active',
      order: [{ actorId: 'npc:8', actorType: 'npc' }],
    },
  }));
  assert.ok(out.selectedNpcIds.includes('npc:8'));
  assert.ok(out.omittedPresentNpcIds.includes('npc:7'));
});

test('CTX-31 — doğrulanmamış sahne kimliği katılımcı ve bilgi bağlamı üretmez', () => {
  const out = resolveSceneContext(base({
    scene: { sceneId: 'scene-a', confirmed: false, sourceRef: 'event:untrusted' },
    presenceEvidence: [presentEvidence('npc:elyra')],
  }));
  assert.equal(out.scene.confirmed, false);
  assert.deepEqual(out.selectedNpcIds, []);
  assert.equal(out.scene.continuity, 'unknown');
});

test('CTX-32 — doğrudan etkileşim kuran NPC, genel sahne katılımcısından önce seçilir', () => {
  const npcs = Array.from({ length: 9 }, (_, i) => ({ id: 'npc:' + i, name: 'NPC ' + i }));
  const presenceEvidence = npcs.map(n => presentEvidence(n.id));
  presenceEvidence[8] = presentEvidence('npc:8', { sourceType: 'direct_interaction' });
  const out = resolveSceneContext(base({ npcs, presenceEvidence, maxNpcParticipants: 8 }));
  assert.ok(out.selectedNpcIds.includes('npc:8'));
  assert.ok(out.omittedPresentNpcIds.includes('npc:7'));
});
