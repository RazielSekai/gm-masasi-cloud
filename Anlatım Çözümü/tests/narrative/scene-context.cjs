'use strict';

const PRESENCE = new Set(['present', 'nearby']);
const PURPOSES = new Set([
  'conversation', 'social', 'romance', 'exploration', 'investigation',
  'combat', 'travel', 'rest', 'transition', 'dramatic', 'other',
]);
const CHANNELS = new Set(['saw', 'heard', 'told', 'read', 'inferred', 'rumor']);
const EPISTEMIC = new Set(['knows', 'believes', 'suspects', 'rumor']);

function text(value) {
  return typeof value === 'string' ? value.trim() : '';
}

function list(value) {
  return Array.isArray(value) ? value : [];
}

function turnIsCurrent(evidence, currentTurn) {
  if (!Number.isInteger(currentTurn) || currentTurn < 0) return false;
  if (!Number.isInteger(evidence.validFromTurn) || evidence.validFromTurn > currentTurn) return false;
  if (evidence.validUntilTurn != null &&
      (!Number.isInteger(evidence.validUntilTurn) || evidence.validUntilTurn < currentTurn)) return false;
  return true;
}

function sceneIdentity(scene) {
  return text(scene && scene.sceneId);
}

function evidenceIsUsable(evidence, sceneId, currentTurn) {
  return !!evidence && evidence.confirmed === true &&
    !!text(evidence.sourceRef) && !!sceneId &&
    text(evidence.sceneId) === sceneId &&
    turnIsCurrent(evidence, currentTurn);
}

function resolveSceneContinuity(currentSceneId, previousSceneId, transitionConfirmed) {
  if (transitionConfirmed === true) return 'transition';
  if (!currentSceneId || !previousSceneId) return 'unknown';
  return currentSceneId === previousSceneId ? 'continue' : 'transition';
}

function resolveSceneContext(input) {
  const source = input && typeof input === 'object' ? input : {};
  const scene = source.scene && typeof source.scene === 'object' ? source.scene : {};
  const sceneId = sceneIdentity(scene);
  const currentTurn = source.turn;
  const sceneEvidenceValid = !!sceneId && scene.confirmed === true && !!text(scene.sourceRef);
  const previousSceneId = text(source.previousSceneId);
  const transitionConfirmed = scene.transitionConfirmed === true && !!text(scene.transitionSourceRef);
  const continuity = resolveSceneContinuity(sceneEvidenceValid ? sceneId : '', previousSceneId, transitionConfirmed);
  const diagnostics = [];

  if (!sceneId) diagnostics.push('SCENE_ID_MISSING');
  else if (!sceneEvidenceValid) diagnostics.push('SCENE_EVIDENCE_UNCONFIRMED');

  const npcs = list(source.npcs);
  const npcById = new Map();
  for (const npc of npcs) {
    const id = text(npc && (npc.id || npc.key));
    if (id && !npcById.has(id)) npcById.set(id, npc);
  }

  const evidenceByNpc = new Map();
  function addPresence(npcId, status, sourceRef, priority) {
    const existing = evidenceByNpc.get(npcId);
    if (!existing || (status === 'present' && existing.status !== 'present') ||
        (status === existing.status && priority < existing.priority)) {
      evidenceByNpc.set(npcId, { status, sourceRef, priority });
    }
  }

  for (const evidence of list(source.presenceEvidence)) {
    const npcId = text(evidence && evidence.npcId);
    const status = text(evidence && evidence.status);
    if (!sceneEvidenceValid || !npcById.has(npcId) || !PRESENCE.has(status)) continue;
    if (!evidenceIsUsable(evidence, sceneId, currentTurn)) continue;
    const priority = status !== 'present' ? 3 : (evidence.sourceType === 'direct_interaction' ? 1 : 2);
    addPresence(npcId, status, text(evidence.sourceRef), priority);
  }

  const combat = source.combat && typeof source.combat === 'object' ? source.combat : {};
  const combatValid = sceneEvidenceValid && combat.active === true && combat.validated === true &&
    text(combat.sceneId) === sceneId && !!text(combat.sourceRef);
  if (combatValid) {
    for (const actor of list(combat.order)) {
      if (text(actor && actor.actorType).toLowerCase() !== 'npc') continue;
      const npcId = text(actor.actorId || actor.id);
      if (!npcById.has(npcId)) continue;
      addPresence(npcId, 'present', text(combat.sourceRef), 0);
    }
  }

  const mentionedIds = new Set(list(source.mentionedNpcIds).map(text).filter(id => npcById.has(id)));
  const participants = [];
  for (const [id, npc] of npcById.entries()) {
    const proof = evidenceByNpc.get(id);
    const presence = proof ? proof.status : (mentionedIds.has(id) ? 'mentioned' : 'unknown');
    participants.push({
      npcId: id,
      name: text(npc.name) || id,
      presence,
      evidenceRef: proof ? proof.sourceRef : null,
    });
  }

  const maxNpcParticipants = Number.isInteger(source.maxNpcParticipants) && source.maxNpcParticipants > 0
    ? source.maxNpcParticipants : 8;
  const present = participants.filter(p => p.presence === 'present');
  const prioritizedPresent = present.slice().sort((a, b) =>
    (evidenceByNpc.get(a.npcId)?.priority ?? 99) - (evidenceByNpc.get(b.npcId)?.priority ?? 99));
  const nearby = participants.filter(p => p.presence === 'nearby');
  const selectedNpcIds = prioritizedPresent.slice(0, maxNpcParticipants).map(p => p.npcId);
  const omittedPresentNpcIds = prioritizedPresent.slice(maxNpcParticipants).map(p => p.npcId);
  if (omittedPresentNpcIds.length) diagnostics.push('PRESENT_NPC_LIMIT_REACHED');

  const playerActions = list(source.playerActions).map((move, index) => {
    const outcome = move && move.resolvedOutcome;
    const confirmedOutcome = outcome && outcome.confirmed === true && text(outcome.sourceRef)
      ? { value: outcome.value ?? null, sourceRef: text(outcome.sourceRef) }
      : null;
    return {
      playerId: text(move && move.playerId) || null,
      moveId: text(move && move.moveId) || 'move-' + (index + 1),
      intent: move && move.intent != null ? String(move.intent) : '',
      attempt: move && move.attempt != null ? String(move.attempt) : '',
      resolvedOutcome: confirmedOutcome,
    };
  });

  const knowledgeEvents = [];
  for (const event of list(source.knowledgeEvents)) {
    const npcId = text(event && event.npcId);
    const channel = text(event && event.channel);
    const recipient = event && event.recipientEvidence;
    const witness = event && event.witnessEvidence;
    const recipientValid = !!recipient && recipient.confirmed === true &&
      text(recipient.npcId) === npcId && text(recipient.eventId) === text(event.eventId) &&
      !!text(recipient.sourceRef);
    const witnessValid = !!witness && witness.confirmed === true &&
      text(witness.npcId) === npcId && text(witness.eventId) === text(event.eventId) &&
      !!text(witness.sourceRef);
    const valid = sceneEvidenceValid && npcById.has(npcId) && !!text(event.eventId) && !!text(event.factRef) &&
      !!text(event.sourceRef) && CHANNELS.has(channel) &&
      text(event.sceneId) === sceneId && event.confirmed === true &&
      Number.isInteger(event.turn) && event.turn >= 0 && event.turn <= currentTurn &&
      (recipientValid || witnessValid);
    if (!valid) continue;

    let status = text(event.epistemicStatus);
    if (!EPISTEMIC.has(status)) {
      status = channel === 'rumor' ? 'rumor' : channel === 'inferred' ? 'believes' : 'knows';
    }
    if (channel === 'rumor') status = 'rumor';
    if (channel === 'inferred' && status === 'knows') status = 'believes';

    knowledgeEvents.push({
      npcId,
      factRef: text(event.factRef),
      eventId: text(event.eventId),
      sourceRef: text(event.sourceRef),
      channel,
      epistemicStatus: status,
      recipientEvidenceRef: recipientValid ? text(recipient.sourceRef) : null,
      witnessEvidenceRef: witnessValid ? text(witness.sourceRef) : null,
    });
  }
  if (list(source.knowledgeEvents).length !== knowledgeEvents.length) {
    diagnostics.push('UNPROVEN_KNOWLEDGE_EVENTS_IGNORED');
  }

  const purpose = source.purpose && typeof source.purpose === 'object' ? source.purpose : {};
  const purposeValue = text(purpose.primary);
  const purposeValid = sceneEvidenceValid && PURPOSES.has(purposeValue) && purpose.confirmed === true &&
    !!text(purpose.sourceRef) && text(purpose.sceneId) === sceneId;

  return {
    scene: {
      sceneId: sceneId || null,
      confirmed: sceneEvidenceValid,
      continuity,
      sourceRef: sceneEvidenceValid ? text(scene.sourceRef) : null,
      locationRef: text(scene.locationRef) || null,
      gameTime: scene.gameTime ?? null,
      purposePrimary: purposeValid ? purposeValue : 'unspecified',
    },
    participants,
    selectedNpcIds,
    omittedPresentNpcIds,
    nearbyNpcIds: nearby.map(p => p.npcId),
    playerActions,
    knowledgeEvents,
    diagnostics,
  };
}

module.exports = { resolveSceneContext };
