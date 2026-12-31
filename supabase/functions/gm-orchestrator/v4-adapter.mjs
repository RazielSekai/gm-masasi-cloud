const ROOT_DEFAULTS = {
  version: 1,
  revision: 0,
  last_checkpoint_turn: 0,
  last_checkpoint_revision: 0,
  checkpoint: null,
  campaign: "",
  scene: "",
  game_time_seconds: 0,
  combat_clock_round: 0,
  npcs: [],
  quests: [],
  clues: [],
  decisions: [],
  open_threads: [],
  character_facts: [],
  combat: null,
};

const COLLECTION_LIMITS = Object.freeze({
  npcs: 16,
  quests: 10,
  clues: 14,
  decisions: 12,
  open_threads: 12,
});
const PLAYER_UPDATE_ZERO = Object.freeze({
  xp_delta: 0,
  hp_delta: 0,
  damage_events: [],
  temp_hp_set: null,
  inventory_add: [],
  inventory_remove: [],
  conditions_add: [],
  conditions_remove: [],
});
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const UUID_V4_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const NPC_ID_RE = /^npc:[a-z0-9]+(?:-[a-z0-9]+)*$/;
const ID_RE = /^[a-z0-9][a-z0-9_-]{1,79}$/i;

function isObject(value) {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}
function clone(value) {
  return JSON.parse(JSON.stringify(value));
}
function fail(code) {
  const error = new Error(code);
  error.code = code;
  throw error;
}
function safeText(value, max, code) {
  if (typeof value !== "string") fail(code);
  const text = value.trim();
  if (!text || Array.from(text).length > max) fail(code);
  return text;
}
function identifier(item, collection) {
  if (typeof item === "string" || typeof item === "number") return [String(item).toLocaleLowerCase("tr-TR")];
  if (!isObject(item)) return [];
  const keys = collection === "character_facts"
    ? ["player_id", "key", "id", "slug", "name", "title"]
    : ["key", "id", "slug", "player_id", "name", "title", "quest_id", "clue_id", "decision_id"];
  return [...new Set(keys.map((key) => item[key]).filter((v) => v !== undefined && v !== null && String(v).trim()).map((v) => String(v).trim().toLocaleLowerCase("tr-TR")))];
}
function matches(a, b, collection) {
  const aa = identifier(a, collection);
  const bb = identifier(b, collection);
  return aa.some((v) => bb.includes(v));
}
function normalizedBaseMemory(raw) {
  if (typeof raw === "string") {
    try { raw = JSON.parse(raw); } catch { fail("v4_base_memory_invalid_json"); }
  }
  if (!isObject(raw)) fail("v4_base_memory_not_object");
  const base = { ...ROOT_DEFAULTS, ...clone(raw) };
  for (const key of Object.keys(COLLECTION_LIMITS)) {
    if (!Array.isArray(base[key])) fail(`v4_base_memory_${key}_not_array`);
  }
  if (!Array.isArray(base.character_facts)) fail("v4_base_memory_character_facts_not_array");
  const revision = Number(base.revision ?? 0);
  if (!Number.isSafeInteger(revision) || revision < 0) fail("v4_base_revision_invalid");
  base.revision = revision;
  const gameTime = Number(base.game_time_seconds ?? 0);
  if (!Number.isSafeInteger(gameTime) || gameTime < 0) fail("v4_base_game_time_invalid");
  base.game_time_seconds = gameTime;
  return base;
}

export function normalizeMemoryPatch(patch) {
  if (!isObject(patch)) fail("v4_memory_patch_required");

  const normalized = { set: {}, upsert: {}, remove: {} };
  for (const section of ["set", "upsert", "remove"]) {
    const value = patch[section];
    if (value === undefined) continue;
    if (!isObject(value)) fail("v4_memory_patch_sections_invalid");
    normalized[section] = clone(value);
  }

  // Gemini bazen koleksiyonları yanlışlıkla memory_patch köküne koyabiliyor.
  // Yalnızca bilinen koleksiyon dizilerini upsert altına taşı; veriyi düşürme.
  // Bilinmeyen kökleri ve dizi olmayan değerleri reddetmeye devam et.
  for (const [key, value] of Object.entries(patch)) {
    if (["set", "upsert", "remove"].includes(key)) continue;
    if (!Object.hasOwn(COLLECTION_LIMITS, key)) fail(`v4_memory_patch_unknown_root_${key}`);
    if (!Array.isArray(value)) fail(`v4_memory_patch_legacy_root_${key}_not_array`);

    const existing = normalized.upsert[key] ?? [];
    if (!Array.isArray(existing)) fail(`v4_memory_patch_${key}_upsert_invalid`);
    normalized.upsert[key] = [...existing, ...clone(value)];
  }

  return normalized;
}

function assertNoPrivateOrMechanicalFields(item, collection) {
  const forbidden = new Set([
    "characterfacts", "inventory", "inventorystate", "currency", "gold",
    "privateagenda", "hiddenagenda", "gmonly", "knownfactrefs", "unawarefactrefs", "relationships",
    "hp", "maxhp", "ac", "spellslots", "spellcasting", "resistances",
    "damageimmunities", "damageresistances", "damagevulnerabilities",
  ]);
  for (const key of Object.keys(item)) {
    const compactKey = key.toLowerCase().replace(/[^a-z0-9]/g, "");
    if (forbidden.has(compactKey)) fail(`v4_patch_forbidden_field_${collection}_${key.toLowerCase()}`);
  }
}

function validateNpc(item) {
  if (!isObject(item)) fail("v4_patch_npc_not_object");
  assertNoPrivateOrMechanicalFields(item, "npcs");
  const id = String(item.id || item.key || item.npc_id || "").trim();
  if (!NPC_ID_RE.test(id)) fail("v4_patch_npc_id_invalid");
  const name = safeText(item.name, 100, "v4_patch_npc_name_invalid");
  const allowed = new Set([
    "id", "key", "npc_id", "name", "role", "facts", "status", "quotes", "race", "age",
    "gender", "appearance", "personality", "disposition", "location", "last_location",
    "summary", "details", "in_scene", "is_present", "present", "scene_presence",
    "isMonster", "hostileToParty", "updated_turn", "created_turn", "turn",
  ]);
  for (const key of Object.keys(item)) if (!allowed.has(key)) fail(`v4_patch_npc_unknown_field_${key}`);
  if (item.facts !== undefined && (!Array.isArray(item.facts) || item.facts.length > 12 || item.facts.some((x) => typeof x !== "string" || x.length > 240))) fail("v4_patch_npc_facts_invalid");
  if (item.quotes !== undefined && (!Array.isArray(item.quotes) || item.quotes.length > 4 || item.quotes.some((x) => typeof x !== "string" || x.length > 220))) fail("v4_patch_npc_quotes_invalid");
  for (const key of ["role", "status", "race", "gender", "appearance", "personality", "disposition", "location", "last_location", "summary", "details"]) {
    if (item[key] !== undefined && (typeof item[key] !== "string" || item[key].length > ({ details: 1200, summary: 500, appearance: 500, personality: 500 }[key] ?? 240))) fail(`v4_patch_npc_${key}_invalid`);
  }
  if (item.age !== undefined && (typeof item.age !== "string" && !Number.isInteger(item.age))) fail("v4_patch_npc_age_invalid");
  for (const key of ["in_scene", "is_present", "present", "isMonster", "hostileToParty"]) if (item[key] !== undefined && typeof item[key] !== "boolean") fail(`v4_patch_npc_${key}_invalid`);
  return { ...clone(item), id, name };
}

function validateQuest(item, validPlayerIds) {
  if (!isObject(item)) fail("v4_patch_quest_not_object");
  assertNoPrivateOrMechanicalFields(item, "quests");
  const id = String(item.id || item.key || item.quest_id || "").trim();
  if (!ID_RE.test(id)) fail("v4_patch_quest_id_invalid");
  const title = safeText(item.title || item.name || item.summary, 90, "v4_patch_quest_title_invalid");
  const statuses = new Set(["offered", "accepted", "in_progress", "ready_to_turn_in", "completed", "failed"]);
  const status = statuses.has(String(item.status || "")) ? String(item.status) : "offered";
  const owner = String(item.owner_player_id || item.ownerPlayerId || item.assigned_player_id || item.player_id || "");
  const scope = item.scope === "personal" || item.scope === "party" ? item.scope : (owner ? "personal" : "party");
  if (scope === "personal" && (!UUID_RE.test(owner) || !validPlayerIds.has(owner))) fail("v4_patch_quest_personal_owner_not_in_room");
  let participants = [];
  if (scope === "party") {
    const source = Array.isArray(item.participant_player_ids) ? item.participant_player_ids
      : Array.isArray(item.player_ids) ? item.player_ids
      : Array.isArray(item.participants) ? item.participants.map((x) => typeof x === "string" ? x : x?.player_id || x?.id)
      : [];
    participants = [...new Set(source.map(String).filter((id) => validPlayerIds.has(id)))];
    if (!participants.length) participants = [...validPlayerIds];
    if (!participants.length) fail("v4_patch_quest_party_players_missing");
  }
  if (Array.isArray(item.steps) && item.steps.length > 12) fail("v4_patch_quest_steps_limit");
  const result = { ...clone(item), id, title, scope, status };
  delete result.ownerPlayerId;
  delete result.assigned_player_id;
  delete result.player_id;
  delete result.player_ids;
  delete result.participants;
  if (scope === "personal") {
    result.owner_player_id = owner;
    delete result.participant_player_ids;
  } else {
    result.participant_player_ids = participants;
    delete result.owner_player_id;
  }
  return result;
}

const NPC_PERSONALITY_PROFILE_KEYS_V1 = [
  "version", "npc_id", "status", "temperament", "moral_style", "social_strategy",
  "conflict_response", "deception_tendency", "empathy_scope", "primary_drive",
  "secondary_drive", "fears", "vulnerabilities", "boundaries", "voice",
  "confidence", "evidence", "revision",
];
const NPC_PERSONALITY_STABLE_KEYS_V1 = [
  "temperament", "moral_style", "social_strategy", "conflict_response", "deception_tendency",
  "empathy_scope", "primary_drive", "secondary_drive", "fears", "vulnerabilities", "boundaries", "voice",
];

const NPC_PERSONALITY_ENUMS_V1 = {
  temperament: ["patient","volatile","impulsive","reserved","expressive","suspicious","trusting","proud","humble","anxious","stoic","curious","calculating","reckless","disciplined","vain","cynical","warm","cold","empathetic","callous","jealous","resentful","fearful","gregarious","aloof"],
  moral_style: ["compassionate","principled","dutiful","fair","pragmatic","self_serving","opportunistic","predatory","cruel","ruthless","conflicted","idealistic","loyalist","vengeful","merciful","corruptible","unknown"],
  social_strategy: ["direct","diplomatic","charming","intimidating","manipulative","evasive","transactional","withdrawn","domineering","conciliatory","deceptive","sarcastic","cooperative","guarded","provocative","passive_aggressive"],
  conflict_response: ["confront","bargain","withdraw","flee","deceive","manipulate","intimidate","appease","retaliate","protect","exploit","freeze","seek_allies","endure"],
};
const npcProfileLength = (value) => Array.from(value).length;

function validateNpcPersonalityProfileV1(profile, npc) {
  if (!isObject(profile) || Object.keys(profile).length !== NPC_PERSONALITY_PROFILE_KEYS_V1.length ||
      Object.keys(profile).some((key) => !NPC_PERSONALITY_PROFILE_KEYS_V1.includes(key))) {
    fail("v4_npc_personality_profile_shape_invalid");
  }
  const expectedId = [npc?.npc_id, npc?.key, npc?.id]
    .find((value) => typeof value === "string" && /^npc:[a-z0-9]+(?:-[a-z0-9]+)*$/.test(value));
  if (profile.version !== 1 || typeof profile.npc_id !== "string" ||
      !/^npc:[a-z0-9]+(?:-[a-z0-9]+)*$/.test(profile.npc_id) ||
      (expectedId && expectedId !== profile.npc_id)) fail("v4_npc_personality_identity_invalid");
  if (!(["provisional", "established"].includes(profile.status)) ||
      !(["low", "medium", "high"].includes(profile.confidence)) ||
      !(["rare", "situational", "habitual", "predatory", "unknown"].includes(profile.deception_tendency)) ||
      !(["broad", "selective", "narrow", "blunted", "cruel", "unknown"].includes(profile.empathy_scope)) ||
      !Number.isInteger(profile.revision) || profile.revision < 1 || profile.revision > 999) {
    fail("v4_npc_personality_profile_enum_or_revision_invalid");
  }
  const listRules = [
    ["temperament", 4, 48, NPC_PERSONALITY_ENUMS_V1.temperament],
    ["moral_style", 3, 48, NPC_PERSONALITY_ENUMS_V1.moral_style],
    ["social_strategy", 4, 48, NPC_PERSONALITY_ENUMS_V1.social_strategy],
    ["conflict_response", 3, 48, NPC_PERSONALITY_ENUMS_V1.conflict_response],
    ["fears", 3, 90, null], ["vulnerabilities", 3, 90, null], ["boundaries", 4, 100, null],
  ];
  for (const [key, maxItems, maxLength, allowedValues] of listRules) {
    const value = profile[key];
    if (!Array.isArray(value) || value.length > maxItems || new Set(value).size !== value.length ||
        value.some((item) => typeof item !== "string" || !item.trim() || npcProfileLength(item) > maxLength ||
          (allowedValues && !allowedValues.includes(item)))) {
      fail("v4_npc_personality_profile_list_invalid_" + key);
    }
  }
  if (typeof profile.primary_drive !== "string" || !profile.primary_drive.trim() || npcProfileLength(profile.primary_drive) > 120 ||
      typeof profile.secondary_drive !== "string" || npcProfileLength(profile.secondary_drive) > 120 ||
      !isObject(profile.voice) || Object.keys(profile.voice).length !== 2 ||
      Object.keys(profile.voice).some((key) => !["register", "rhythm"].includes(key)) ||
      typeof profile.voice.register !== "string" || !profile.voice.register.trim() || npcProfileLength(profile.voice.register) > 48 ||
      typeof profile.voice.rhythm !== "string" || !profile.voice.rhythm.trim() || npcProfileLength(profile.voice.rhythm) > 48) {
    fail("v4_npc_personality_profile_text_invalid");
  }
  if (!isObject(profile.evidence) || Object.keys(profile.evidence).length !== 3 ||
      Object.keys(profile.evidence).some((key) => !["observed", "inferred", "unknown"].includes(key))) {
    fail("v4_npc_personality_profile_evidence_invalid");
  }
  for (const [key, maxLength] of [["observed",160],["inferred",160],["unknown",120]]) {
    const value = profile.evidence[key];
    if (!Array.isArray(value) || value.length > 4 || new Set(value).size !== value.length ||
        value.some((item) => typeof item !== "string" || !item.trim() || npcProfileLength(item) > maxLength)) {
      fail("v4_npc_personality_profile_evidence_invalid_" + key);
    }
  }
  if (JSON.stringify(profile).length > 1_400) fail("v4_npc_personality_profile_too_large");
  return clone(profile);
}

function mergeNpcPersonalityProfileV1(oldNpc, nextNpc) {
  const oldProfile = isObject(oldNpc?.personality_profile_v1) ? oldNpc.personality_profile_v1 : null;
  const nextProfile = isObject(nextNpc?.personality_profile_v1) ? nextNpc.personality_profile_v1 : null;
  if (!oldProfile) {
    if (nextProfile && (nextProfile.revision !== 1 || nextProfile.status !== "provisional")) {
      fail("v4_npc_personality_initial_profile_must_be_provisional_revision_1");
    }
    return;
  }
  if (!nextProfile) {
    nextNpc.personality_profile_v1 = clone(oldProfile);
    return;
  }
  if (JSON.stringify(oldProfile) === JSON.stringify(nextProfile)) return;
  if (nextProfile.revision !== oldProfile.revision + 1) fail("v4_npc_personality_revision_must_increment_once");
  if (oldProfile.status === "established" && nextProfile.status !== "established") fail("v4_npc_personality_established_cannot_regress");
  const oldObserved = Array.isArray(oldProfile.evidence?.observed) ? oldProfile.evidence.observed : [];
  const nextObserved = Array.isArray(nextProfile.evidence?.observed) ? nextProfile.evidence.observed : [];
  const newObservations = nextObserved.filter((fact) => !oldObserved.includes(fact));
  if (newObservations.length < 2) fail("v4_npc_personality_revision_requires_two_new_observations");
  const stableChanged = NPC_PERSONALITY_STABLE_KEYS_V1.some((key) =>
    JSON.stringify(oldProfile[key]) !== JSON.stringify(nextProfile[key]));
  if (!stableChanged && !(oldProfile.status === "provisional" && nextProfile.status === "established")) {
    fail("v4_npc_personality_revision_requires_stable_trait_change");
  }
}
function validateGenericRecord(item, collection) {
  if (!isObject(item)) fail(`v4_patch_${collection}_not_object`);
  assertNoPrivateOrMechanicalFields(item, collection);
  const aliases = identifier(item, collection);
  if (!aliases.length) fail(`v4_patch_${collection}_identifier_missing`);
  const serialized = JSON.stringify(item);
  if (serialized.length > 5_000) fail(`v4_patch_${collection}_record_too_large`);
  return clone(item);
}

function validateCheckpoint(raw, roomCode, turnNo, nextRevision, previous) {
  if (raw === undefined || raw === null) return previous;
  if (!isObject(raw) || typeof raw.recommended !== "boolean") fail("v4_checkpoint_invalid");
  if (!raw.recommended) return previous;
  if (!["story_break", "context_pressure", "both"].includes(raw.type)) fail("v4_checkpoint_type_invalid");
  const reason = safeText(raw.reason, 360, "v4_checkpoint_reason_invalid");
  if (Array.from(reason).length < 8) fail("v4_checkpoint_reason_too_short");
  const handoff = safeText(raw.handoff_summary, 1200, "v4_checkpoint_handoff_invalid");
  return {
    id: `cp-${String(roomCode).toLowerCase()}-r${nextRevision}-t${turnNo}`,
    status: "pending",
    type: raw.type,
    reason,
    handoff_summary: handoff,
    turn: turnNo,
    revision: nextRevision,
  };
}

export function applyMemoryPatch(baseRaw, patch, players, { roomCode, turnNo, checkpoint } = {}) {
  const before = normalizedBaseMemory(baseRaw);
  const normalizedPatch = normalizeMemoryPatch(patch);
  const { set, upsert, remove } = normalizedPatch;

  const memory = clone(before);
  for (const key of Object.keys(set)) {
    if (!["campaign", "scene", "game_time_seconds"].includes(key)) fail(`v4_memory_patch_set_not_supported_${key}`);
  }
  if (Object.hasOwn(set, "campaign")) {
    if (typeof set.campaign !== "string" || set.campaign.length > 800) fail("v4_memory_patch_campaign_invalid");
    memory.campaign = set.campaign;
  }
  if (Object.hasOwn(set, "scene")) {
    if (typeof set.scene !== "string" || set.scene.length > 800) fail("v4_memory_patch_scene_invalid");
    memory.scene = set.scene;
  }
  if (Object.hasOwn(set, "game_time_seconds")) {
    const next = Number(set.game_time_seconds);
    if (!Number.isSafeInteger(next) || next < before.game_time_seconds || next - before.game_time_seconds > 604800) fail("v4_memory_patch_game_time_invalid");
    memory.game_time_seconds = next;
  }

  const validPlayerIds = new Set(players.map((p) => p.id));
  const previousCheckpoint = memory.checkpoint;
  memory.checkpoint = validateCheckpoint(checkpoint, roomCode, turnNo, before.revision + 1, previousCheckpoint);
  if (isObject(checkpoint) && checkpoint.recommended === true) {
    memory.last_checkpoint_turn = turnNo;
    memory.last_checkpoint_revision = before.revision + 1;
  }

  for (const key of Object.keys(upsert)) if (!Object.hasOwn(COLLECTION_LIMITS, key)) fail(`v4_memory_patch_upsert_not_supported_${key}`);
  for (const key of Object.keys(remove)) if (!Object.hasOwn(COLLECTION_LIMITS, key)) fail(`v4_memory_patch_remove_not_supported_${key}`);
  for (const collection of Object.keys(COLLECTION_LIMITS)) {
    const additions = upsert[collection] ?? [];
    const removals = remove[collection] ?? [];
    if (!Array.isArray(additions) || additions.length > COLLECTION_LIMITS[collection]) fail(`v4_memory_patch_${collection}_upsert_invalid`);
    if (!Array.isArray(removals) || removals.length > COLLECTION_LIMITS[collection]) fail(`v4_memory_patch_${collection}_remove_invalid`);
    let list = [...memory[collection]];
    for (const token of removals) {
      if ((typeof token !== "string" && typeof token !== "number") || !String(token).trim() || String(token).length > 120) fail(`v4_memory_patch_${collection}_remove_token_invalid`);
      const lowered = String(token).toLocaleLowerCase("tr-TR");
      list = list.filter((item) => !identifier(item, collection).includes(lowered));
    }
    for (const rawItem of additions) {
      let item;
      if (collection === "npcs") {
        const npcInput = isObject(rawItem) ? { ...rawItem } : rawItem;
        const personalityProfile = isObject(npcInput) ? npcInput.personality_profile_v1 : undefined;
        if (isObject(npcInput)) delete npcInput.personality_profile_v1;
        item = validateNpc(npcInput);
        if (personalityProfile !== undefined) {
          item.personality_profile_v1 = validateNpcPersonalityProfileV1(personalityProfile, item);
        }
      } else if (collection === "quests") item = validateQuest(rawItem, validPlayerIds);
      else item = validateGenericRecord(rawItem, collection);
      const ids = identifier(item, collection);
      const index = list.findIndex((old) => matches(old, item, collection));
      const old = index >= 0 ? list[index] : null;
      if (collection === "npcs") mergeNpcPersonalityProfileV1(old ?? {}, item);
      if (collection === "quests" && old) {
        const oldOwner = String(old.owner_player_id || old.ownerPlayerId || old.assigned_player_id || old.player_id || "");
        const oldScope = old.scope === "personal" || oldOwner ? "personal" : "party";
        if (oldScope !== item.scope) fail("v4_quest_scope_immutable");
        if (oldScope === "personal" && oldOwner && oldOwner !== item.owner_player_id) fail("v4_quest_owner_immutable");
        const merged = { ...old, ...item };
        if (old.rewards || item.rewards) merged.rewards = { ...(old.rewards || {}), ...(item.rewards || {}) };
        merged.reward_claimed_player_ids = [...new Set([...(old.reward_claimed_player_ids || []), ...(item.reward_claimed_player_ids || [])].map(String))];
        if (Array.isArray(merged.steps)) {
          const oldSteps = Array.isArray(old.steps) ? old.steps : [];
          merged.steps = merged.steps.map((step) => {
            const previous = oldSteps.find((x) => String(x?.id || x?.key || "") === String(step?.id || step?.key || ""));
            return previous ? { ...previous, ...step, reward_claimed_player_ids: [...new Set([...(previous.reward_claimed_player_ids || []), ...(step.reward_claimed_player_ids || [])].map(String))] } : step;
          });
        }
        list[index] = merged;
      } else if (index >= 0) {
        list[index] = { ...old, ...item };
      } else {
        list.push(item);
      }
    }
    if (list.length > COLLECTION_LIMITS[collection]) fail(`v4_memory_collection_limit_${collection}`);
    memory[collection] = list;
  }

  memory.revision = before.revision + 1;
  if (memory.revision > 2_147_483_647) fail("v4_memory_revision_overflow");
  if (JSON.stringify(memory).length > 11_000) fail("v4_memory_active_budget_exceeded");
  return { before, after: memory };
}

function labelFor(record, fallback) {
  if (!isObject(record)) return fallback;
  return String(record.title || record.name || record.id || record.key || record.summary || fallback).slice(0, 180);
}
function claimFor(record, fallback) {
  if (typeof record === "string") return record.replace(/\s+/g, " ").trim().slice(0, 360) || fallback;
  if (!isObject(record)) return fallback;
  const value = record.summary || record.description || record.details || record.info ||
    record.fact || record.text || record.name || record.title || record.status || "";
  const cleaned = String(value).replace(/\s+/g, " ").trim();
  return (cleaned || fallback).slice(0, 360);
}

function claimForOperation(operation) {
  const record = operation.after ?? operation.before;
  if (typeof record === "string" || !isObject(record)) {
    return claimFor(record, String(operation.collection) + " kaydı " + String(operation.change) + ".");
  }
  const previous = isObject(operation.before) ? operation.before : null;
  const fields = ["summary", "description", "details", "info", "fact", "text", "facts", "status", "location",
    "last_location", "role", "name", "title", "disposition", "appearance"];
  const parts = [];
  for (const key of fields) {
    const value = record[key];
    if (value === undefined || value === null || value === "") continue;
    if (operation.change === "updated" && previous &&
        JSON.stringify(previous[key] ?? null) === JSON.stringify(value)) continue;
    const text = Array.isArray(value) ? value.filter((x) => typeof x === "string").join("; ") : String(value);
    if (text.trim()) parts.push(key + ": " + text.trim());
  }
  return (parts.join(" — ") || claimFor(record, String(operation.collection) + " kaydı " + String(operation.change) + ".")).slice(0, 360);
}

const EVIDENCE_STOP_WORDS = new Set([
  "acaba","ancak","artık","bile","bir","biri","bu","bunun","çok","da","de","daha","diye",
  "dolayı","eden","eder","etti","gibi","göre","hala","hem","her","hangi","için","ile","ise",
  "kadar","karşı","ki","kendi","mi","mı","mu","mü","nasıl","ne","neden","olan","olarak",
  "oldu","olur","onu","orada","sonra","şey","şu","tarafından","ve","veya","ya","yani","yeni",
  "yok","zaten",
]);

function evidenceTokens(value) {
  return new Set((String(value || "").normalize("NFKD").toLocaleLowerCase("tr-TR")
    .replace(/[\u0300-\u036f]/gu, "")
    .match(/[\p{L}\p{N}]{3,}/gu) ?? [])
    .filter((token) => !EVIDENCE_STOP_WORDS.has(token)));
}

function findNarrativeEvidenceExcerpt(claim, narrative) {
  const claimTokens = evidenceTokens(claim);
  if (claimTokens.size === 0 || typeof narrative !== "string" || !narrative.trim()) return null;
  const cleanNarrative = narrative
    .replace(/\[\[(?:ZAR_ISTEGI|SALDIRI_ISTEGI|INISIYATIF_ISTEGI):[^\]\r\n]+\]\]/gu, " ")
    .replace(/\s+/gu, " ")
    .trim();
  const sentences = cleanNarrative.split(/(?<=[.!?])\s+|\n+/u).map((x) => x.trim()).filter((x) => x.length >= 8);
  const requiredMatches = claimTokens.size === 1 ? 1 : Math.max(2, Math.ceil(Math.min(claimTokens.size, 8) * 0.5));
  let best = null;
  let bestScore = 0;
  for (const sentence of sentences) {
    const sentenceTokens = evidenceTokens(sentence);
    const shared = [...claimTokens].filter((token) =>
      [...sentenceTokens].some((candidate) =>
        candidate === token || (Math.min(candidate.length, token.length) >= 5 &&
          (candidate.startsWith(token) || token.startsWith(candidate)))));
    const score = shared.length;
    if (score > bestScore && score >= requiredMatches &&
        score / Math.max(1, Math.min(claimTokens.size, 8)) >= 0.55) {
      best = sentence.slice(0, 240);
      bestScore = score;
    }
  }
  return best;
}

function collectionDiff(collection, beforeList, afterList, events, operations) {
  const idFor = (item) => identifier(item, collection)[0] ?? "";
  const before = new Map(beforeList.map((item) => [idFor(item), item]));
  const after = new Map(afterList.map((item) => [idFor(item), item]));
  for (const [key, item] of after) {
    const old = before.get(key);
    if (!old || JSON.stringify(old) !== JSON.stringify(item)) {
      const change = old ? "updated" : "added";
      operations.push({ operation_id: operations.length + 1, collection, subject_key: key, change, before: old ?? null, after: item });
    }
  }
  for (const [key, item] of before) {
    if (!after.has(key)) operations.push({ operation_id: operations.length + 1, collection, subject_key: key, change: "removed", before: item, after: null });
  }
}

const EVENT_KIND = Object.freeze({
  npcs: "npc_record",
  quests: "quest",
  clues: "clue",
  decisions: "decision",
  open_threads: "open_thread",
  campaign: "campaign",
  scene: "scene",
  game_time_seconds: "game_time",
  game_time: "game_time",
  checkpoint: "other",
});

export function buildMemoryShadow(before, after, narrative, turnNo) {
  const operations = [];
  for (const collection of Object.keys(COLLECTION_LIMITS)) {
    collectionDiff(collection, before[collection] || [], after[collection] || [], null, operations);
  }
  for (const key of ["campaign", "scene", "game_time_seconds", "checkpoint"]) {
    if (JSON.stringify(before[key] ?? null) !== JSON.stringify(after[key] ?? null)) {
      operations.push({
        operation_id: operations.length + 1,
        collection: key === "game_time_seconds" ? "game_time" : key,
        subject_key: key,
        change: before[key] === null || before[key] === undefined || before[key] === "" ? "added" : "updated",
        before: before[key] ?? null,
        after: after[key] ?? null,
      });
    }
  }
  if (operations.length > 100) fail("v4_shadow_operation_limit");
  let gmAuthoredOperationCount = 0;
  const events = operations.map((op) => {
    const record = op.after ?? op.before;
    const claim = claimForOperation(op);
    // The submitted narrative is an authorship source, not independent proof.
    // It is stored as gm_authored only when the changed memory claim is visibly
    // represented in the player-facing narrative; otherwise it remains missing.
    const sourceExcerpt = findNarrativeEvidenceExcerpt(claim, narrative);
    const gmAuthored = Boolean(sourceExcerpt);
    if (gmAuthored) gmAuthoredOperationCount++;
    return {
      operation_id: op.operation_id,
      event_kind: EVENT_KIND[op.collection] || "other",
      collection: op.collection,
      subject_key: op.subject_key,
      change_type: op.change,
      label: labelFor(record, op.subject_key),
      claim,
      basis: gmAuthored ? "gm_narrative" : "unknown",
      proof_present: gmAuthored,
      ...(gmAuthored ? { source_excerpt: sourceExcerpt } : {}),
      evidence_message_ids: [],
      inventory_event_seqs: [],
    };
  });
  return {
    memory_diff: { version: 1, operations },
    findings: {
      schema_version: 1,
      evidence_state: gmAuthoredOperationCount === 0 ? "not_supplied_by_model" :
        gmAuthoredOperationCount === operations.length ? "gm_authored" : "partially_gm_authored",
      gm_authored_operation_count: gmAuthoredOperationCount,
      unverified_operation_count: operations.length - gmAuthoredOperationCount,
    },
    events,
  };
}

function normalizeNe(raw, turnNo, activeHooks, activeSceneNpcIds = []) {
  if (!Array.isArray(activeSceneNpcIds) || activeSceneNpcIds.length > 8 ||
      activeSceneNpcIds.some((id) => typeof id !== "string" || !NPC_ID_RE.test(id)) ||
      new Set(activeSceneNpcIds).size !== activeSceneNpcIds.length) {
    fail("v4_scene_npc_ids_invalid");
  }
  const sceneNpcIds = [...activeSceneNpcIds];
  const fallback = {
    active_scene_npc_ids: sceneNpcIds,
    v: 2,
    turn_id: `tur-${turnNo}`,
    tone: "matter_of_fact",
    active_hooks: Array.isArray(activeHooks) ? activeHooks.filter((x) => typeof x === "string").slice(0, 3) : [],
    resolved_hooks: [],
    telemetry_summary: { ended_with_question: false, npc_reactions: [], tension_delta: 0, travel_days_elapsed: 0 },
    state_updates: { relationship_deltas: [], npc_knowledge_updates: [] },
  };
  if (raw === undefined || raw === null) return fallback;
  if (!isObject(raw)) fail("v4_ne_not_object");
  const allowed = new Set(["v", "turn_id", "tone", "active_hooks", "resolved_hooks", "telemetry_summary", "state_updates"]);
  for (const key of Object.keys(raw)) if (!allowed.has(key)) fail(`v4_ne_unknown_field_${key}`);
  if (raw.v !== 2 || typeof raw.turn_id !== "string" || !raw.turn_id.trim() || raw.turn_id.length > 120 || raw.turn_id !== `tur-${turnNo}`) fail("v4_ne_version_or_turn_id_invalid");
  if (!["cheerful", "playful_flirt", "tense", "dramatic", "melancholic", "matter_of_fact"].includes(raw.tone)) fail("v4_ne_tone_invalid");
  for (const key of ["active_hooks", "resolved_hooks"]) {
    if (!Array.isArray(raw[key]) || raw[key].length > (key === "active_hooks" ? 3 : 2) || raw[key].some((x) => typeof x !== "string" || Array.from(x).length > 200)) fail(`v4_ne_${key}_invalid`);
  }
  const telemetry = raw.telemetry_summary;
  if (!isObject(telemetry)) fail("v4_ne_telemetry_invalid");
  const tAllowed = new Set(["ended_with_question", "npc_reactions", "tension_delta", "travel_days_elapsed", "romance_delta", "jealousy_delta", "trust_delta"]);
  for (const key of Object.keys(telemetry)) if (!tAllowed.has(key)) fail(`v4_ne_telemetry_unknown_${key}`);
  if (typeof telemetry.ended_with_question !== "boolean" || !Array.isArray(telemetry.npc_reactions) || telemetry.npc_reactions.length > 2 || telemetry.npc_reactions.some((x) => typeof x !== "string" || x.length > 200)) fail("v4_ne_telemetry_core_invalid");
  for (const [key, min, max] of [["tension_delta", -50, 50], ["travel_days_elapsed", 0, 36500], ["romance_delta", -30, 30], ["jealousy_delta", -30, 50], ["trust_delta", -50, 50]]) {
    if (telemetry[key] !== undefined && (!Number.isInteger(telemetry[key]) || telemetry[key] < min || telemetry[key] > max)) fail(`v4_ne_${key}_invalid`);
  }
  const state = raw.state_updates;
  if (!isObject(state) || !Array.isArray(state.relationship_deltas) || state.relationship_deltas.length > 4 || !Array.isArray(state.npc_knowledge_updates) || state.npc_knowledge_updates.length > 2) fail("v4_ne_state_updates_invalid");
  return { ...clone(raw), active_scene_npc_ids: sceneNpcIds };
}

function validateInventoryOps(raw) {
  const rows = raw ?? [];
  if (!Array.isArray(rows) || rows.length > 30) fail("v4_inventory_ops_invalid");
  return rows.map((item) => {
    if (!isObject(item)) fail("v4_inventory_op_not_object");
    const allowed = new Set(["op_id", "player_id", "action", "item_id", "name", "quantity", "item_snapshot", "bundle_id"]);
    for (const key of Object.keys(item)) if (!allowed.has(key)) fail("v4_inventory_op_unknown_field_" + key);
    if (item.op_id !== undefined && (typeof item.op_id !== "string" || !UUID_RE.test(item.op_id))) fail("v4_inventory_op_id_invalid");
    if (typeof item.player_id !== "string" || !UUID_RE.test(item.player_id)) fail("v4_inventory_player_id_invalid");
    if (!["add", "remove"].includes(item.action)) fail("v4_inventory_action_invalid");
    if (typeof item.item_id !== "string" || !/^(phb|dmg|custom):[a-z0-9-]{1,64}$/.test(item.item_id)) fail("v4_inventory_item_id_invalid");
    const name = typeof item.name === "string" ? item.name.trim() : "";
    if (item.action === "add" && (!name || Array.from(name).length > 100)) fail("v4_inventory_item_name_invalid");
    if (item.action === "remove" && Array.from(name).length > 100) fail("v4_inventory_item_name_invalid");
    const quantity = item.quantity === undefined ? 1 : item.quantity;
    if (!Number.isInteger(quantity) || quantity < 1 || quantity > 99) fail("v4_inventory_quantity_invalid");
    const snapshot = item.item_snapshot ?? {};
    if (!isObject(snapshot) || JSON.stringify(snapshot).length > 8_000) fail("v4_inventory_item_snapshot_invalid");
    if (item.bundle_id !== undefined && (typeof item.bundle_id !== "string" || !item.bundle_id.trim() || item.bundle_id.length > 100)) fail("v4_inventory_bundle_id_invalid");
    return {
      ...(item.op_id ? { op_id: item.op_id.toLowerCase() } : {}),
      player_id: item.player_id.toLowerCase(),
      action: item.action,
      item_id: item.item_id.toLowerCase(),
      ...(name ? { name } : {}),
      quantity,
      item_snapshot: clone(snapshot),
      ...(item.bundle_id ? { bundle_id: item.bundle_id.trim() } : {}),
    };
  });
}

function validateCurrencyOps(raw) {
  const rows = raw ?? [];
  if (!Array.isArray(rows) || rows.length > 20) fail("v4_currency_ops_invalid");
  const denoms = new Set(["cp", "sp", "ep", "gp", "pp"]);
  const reasons = new Set(["quest_reward", "loot", "purchase", "sale", "refund", "fine", "transfer", "other"]);
  return rows.map((item) => {
    if (!isObject(item)) fail("v4_currency_op_not_object");
    const allowed = new Set(["op_id", "action", "reason_code", "player_id", "from_player_id", "to_player_id", "coins", "bundle_id", "source_ref", "note"]);
    for (const key of Object.keys(item)) if (!allowed.has(key)) fail("v4_currency_op_unknown_field_" + key);
    if (item.op_id !== undefined && (typeof item.op_id !== "string" || !UUID_RE.test(item.op_id))) fail("v4_currency_op_id_invalid");
    if (!["credit", "debit", "transfer"].includes(item.action)) fail("v4_currency_action_invalid");
    if (!reasons.has(item.reason_code)) fail("v4_currency_reason_invalid");
    if (item.action === "transfer" && item.reason_code !== "transfer") fail("v4_currency_transfer_reason_invalid");
    if (["quest_reward", "loot", "sale", "refund"].includes(item.reason_code) && item.action !== "credit") fail("v4_currency_credit_reason_mismatch");
    if (["purchase", "fine"].includes(item.reason_code) && item.action !== "debit") fail("v4_currency_debit_reason_mismatch");
    if (item.action === "transfer") {
      if (typeof item.from_player_id !== "string" || !UUID_RE.test(item.from_player_id) ||
          typeof item.to_player_id !== "string" || !UUID_RE.test(item.to_player_id) ||
          item.from_player_id === item.to_player_id) fail("v4_currency_transfer_players_invalid");
    } else if (typeof item.player_id !== "string" || !UUID_RE.test(item.player_id)) {
      fail("v4_currency_player_id_invalid");
    }
    if (!isObject(item.coins) || !Object.keys(item.coins).length) fail("v4_currency_coins_invalid");
    const coins = {};
    let total = 0;
    for (const [denom, amount] of Object.entries(item.coins)) {
      if (!denoms.has(denom) || !Number.isSafeInteger(amount) || amount < 0) fail("v4_currency_denomination_invalid");
      coins[denom] = amount;
      total += amount;
    }
    if (total <= 0) fail("v4_currency_zero_amount");
    const bundleId = item.bundle_id === undefined ? "" : String(item.bundle_id).trim();
    if (["purchase", "sale"].includes(item.reason_code) && !bundleId) fail("v4_currency_bundle_required");
    if (bundleId.length > 100) fail("v4_currency_bundle_invalid");
    return {
      ...(item.op_id ? { op_id: item.op_id.toLowerCase() } : {}),
      action: item.action,
      reason_code: item.reason_code,
      ...(item.player_id ? { player_id: item.player_id.toLowerCase() } : {}),
      ...(item.from_player_id ? { from_player_id: item.from_player_id.toLowerCase() } : {}),
      ...(item.to_player_id ? { to_player_id: item.to_player_id.toLowerCase() } : {}),
      coins,
      ...(bundleId ? { bundle_id: bundleId } : {}),
      ...(typeof item.source_ref === "string" ? { source_ref: item.source_ref.slice(0, 120) } : {}),
      ...(typeof item.note === "string" ? { note: item.note.slice(0, 240) } : {}),
    };
  });
}

const ACTION_RESOLUTION_KINDS = new Set(["no_roll", "ability_check", "saving_throw", "weapon_attack", "initiative"]);
const ACTION_RESOLUTION_SKILLS = new Set([
  "acrobatics", "animal_handling", "arcana", "athletics", "deception", "history",
  "insight", "intimidation", "investigation", "medicine", "nature", "perception",
  "performance", "persuasion", "religion", "sleight_of_hand", "stealth", "survival",
]);

function validateActionResolution(value) {
  if (!Array.isArray(value) || value.length < 1 || value.length > 16) fail("v4_action_resolution_required");
  const allowed = new Set([
    "player_id", "action_summary", "result_kind", "ability", "skill", "dc",
    "check_mode", "check_group_id", "target_actor_id", "weapon_instance_id", "advantage", "skill_ability_override_reason",
    "marker", "rationale",
  ]);
  const seen = new Set();
  return value.map((item) => {
    if (!isObject(item) || Object.keys(item).some((key) => !allowed.has(key))) fail("v4_action_resolution_record_invalid");
    if (!UUID_RE.test(String(item.player_id || ""))) fail("v4_action_resolution_player_invalid");
    const actionSummary = safeText(item.action_summary, 180, "v4_action_resolution_action_invalid");
    const rationale = safeText(item.rationale, 240, "v4_action_resolution_rationale_invalid");
    if (!ACTION_RESOLUTION_KINDS.has(item.result_kind)) fail("v4_action_resolution_kind_invalid");
    if (typeof item.marker !== "string" || item.marker.length > 240) fail("v4_action_resolution_marker_invalid");
    const mode = item.check_mode ?? "individual";
    if (!["individual", "group"].includes(mode)) fail("v4_action_resolution_mode_invalid");
    const row = {
      player_id: item.player_id,
      action_summary: actionSummary,
      result_kind: item.result_kind,
      check_mode: mode,
      marker: item.marker,
      rationale,
    };
    if (item.check_group_id !== undefined) {
      row.check_group_id = safeText(item.check_group_id, 80, "v4_action_resolution_group_invalid");
    }
    if (item.result_kind === "ability_check" || item.result_kind === "saving_throw") {
      if (!["str", "dex", "con", "int", "wis", "cha"].includes(item.ability)) fail("v4_action_resolution_ability_invalid");
      if (!Number.isInteger(item.dc) || item.dc < 1 || item.dc > 30) fail("v4_action_resolution_dc_invalid");
      row.ability = item.ability;
      row.dc = item.dc;
      if (item.result_kind === "ability_check") {
        if (item.skill !== undefined && !ACTION_RESOLUTION_SKILLS.has(item.skill)) fail("v4_action_resolution_skill_invalid");
        if (item.skill !== undefined) row.skill = item.skill;
      if (item.skill_ability_override_reason !== undefined) row.skill_ability_override_reason = safeText(item.skill_ability_override_reason, 160, "v4_action_resolution_skill_override_invalid");
      } else if (item.skill !== undefined) {
        fail("v4_action_resolution_saving_throw_skill_forbidden");
      }
    } else if (item.result_kind === "weapon_attack") {
      if (typeof item.target_actor_id !== "string" || !item.target_actor_id.trim() || item.target_actor_id.length > 100) fail("v4_action_resolution_target_invalid");
      if (typeof item.weapon_instance_id !== "string" || !item.weapon_instance_id.trim() || item.weapon_instance_id.length > 110) fail("v4_action_resolution_weapon_invalid");
      const advantage = item.advantage ?? "normal";
      if (!["normal", "advantage", "disadvantage"].includes(advantage)) fail("v4_action_resolution_advantage_invalid");
      row.target_actor_id = item.target_actor_id;
      row.weapon_instance_id = item.weapon_instance_id;
      row.advantage = advantage;
    } else if (item.result_kind === "initiative") {
      if (item.ability !== undefined || item.skill !== undefined || item.dc !== undefined) fail("v4_action_resolution_initiative_fields_forbidden");
    } else {
      if (item.ability !== undefined || item.skill !== undefined || item.dc !== undefined ||
          item.target_actor_id !== undefined || item.weapon_instance_id !== undefined) {
        fail("v4_action_resolution_no_roll_fields_forbidden");
      }
      if (item.marker !== "") fail("v4_action_resolution_no_roll_marker_forbidden");
    }
    const identity = item.player_id.toLowerCase() + "|" + item.result_kind + "|" + actionSummary.toLocaleLowerCase("tr-TR");
    if (seen.has(identity)) fail("v4_action_resolution_duplicate");
    seen.add(identity);
    return row;
  });
}

const SCENE_LOCATION_TYPES = new Set([
  "orman", "magara", "han", "zindan", "koy", "mahalle", "pazar", "tapinak",
  "demirci", "mezarlik", "liman", "kale", "maden", "kanalizasyon", "buyucu_kulesi",
  "bataklik", "col", "tundra", "harabe", "gemi", "malikane", "kale_alti_zindan", "tarikat_mabedi",
]);

function validateSceneLocationTransition(value) {
  if (value === undefined || value === null) return null;
  if (!isObject(value)) fail("v4_scene_location_transition_invalid");
  const allowed = new Set(["location_key", "location_name", "scene_type", "object_queries"]);
  for (const key of Object.keys(value)) if (!allowed.has(key)) fail("v4_scene_location_transition_unknown_field_" + key);
  const locationKey = typeof value.location_key === "string" ? value.location_key.trim() : "";
  if (!/^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(locationKey) || locationKey.length > 96) {
    fail("v4_scene_location_transition_key_invalid");
  }
  const locationName = safeText(value.location_name, 160, "v4_scene_location_transition_name_invalid");
  if (locationName.length < 2) fail("v4_scene_location_transition_name_invalid");
  if (typeof value.scene_type !== "string" || !SCENE_LOCATION_TYPES.has(value.scene_type)) {
    fail("v4_scene_location_transition_type_invalid");
  }
  const objectQueries = value.object_queries ?? [];
  if (!Array.isArray(objectQueries) || objectQueries.length > 8 ||
      objectQueries.some((query) => typeof query !== "string" || query.trim().length < 2 || query.length > 100)) {
    fail("v4_scene_location_transition_object_queries_invalid");
  }
  return {
    location_key: locationKey,
    location_name: locationName,
    scene_type: value.scene_type,
    object_queries: [...new Set(objectQueries.map((query) => query.trim()))],
  };
}

function validateSceneBridge(value, narrative, actionResolution) {
  if (!isObject(value)) fail("v4_scene_bridge_required");
  const allowed = new Set([
    "current_stage", "resolved_beat", "transition", "next_step",
    "player_hook", "active_hook", "pending_markers", "resolved_hooks", "location_transition",
  ]);
  for (const key of Object.keys(value)) if (!allowed.has(key)) fail("v4_scene_bridge_unknown_field_" + key);
  const currentStage = safeText(value.current_stage, 120, "v4_scene_bridge_current_stage_invalid");
  const resolvedBeat = safeText(value.resolved_beat, 220, "v4_scene_bridge_resolved_beat_invalid");
  const nextStep = safeText(value.next_step, 180, "v4_scene_bridge_next_step_invalid");
  const playerHook = safeText(value.player_hook, 200, "v4_scene_bridge_player_hook_invalid");
  const activeHook = safeText(value.active_hook, 200, "v4_scene_bridge_active_hook_invalid");
  if (Array.from(playerHook).length < 18 || Array.from(activeHook).length < 12) {
    fail("v4_scene_bridge_hook_too_short");
  }
  if (!["await_roll", "await_player", "advance"].includes(value.transition)) {
    fail("v4_scene_bridge_transition_invalid");
  }
  if (!narrative.trimEnd().endsWith(playerHook)) {
    fail("v4_scene_bridge_player_hook_not_in_narrative");
  }
  if (!Array.isArray(value.pending_markers) || value.pending_markers.length > 6 ||
      value.pending_markers.some((marker) => typeof marker !== "string" || !marker.trim() || marker.length > 240)) {
    fail("v4_scene_bridge_pending_markers_invalid");
  }
  const expectedMarkers = actionResolution.map((item) => item.marker).filter(Boolean);
  const pendingMarkers = [...value.pending_markers];
  if (pendingMarkers.length !== expectedMarkers.length ||
      expectedMarkers.some((marker) => pendingMarkers.filter((candidate) => candidate === marker).length !== 1) ||
      pendingMarkers.some((marker) => expectedMarkers.filter((candidate) => candidate === marker).length !== 1)) {
    fail("v4_scene_bridge_pending_marker_mismatch");
  }
  if (value.transition === "await_roll" && pendingMarkers.length === 0) {
    fail("v4_scene_bridge_roll_transition_without_roll");
  }
  if (value.transition !== "await_roll" && pendingMarkers.length > 0) {
    fail("v4_scene_bridge_advance_before_roll");
  }
  if (value.transition === "advance" && currentStage.toLocaleLowerCase("tr-TR") === nextStep.toLocaleLowerCase("tr-TR")) {
    fail("v4_scene_bridge_advance_without_next_stage");
  }
  if (/^(ne yaparsınız|ne yapmak istersiniz)\??$/iu.test(playerHook.trim())) {
    fail("v4_scene_bridge_generic_player_hook");
  }
  const resolvedHooks = value.resolved_hooks ?? [];
  if (!Array.isArray(resolvedHooks) || resolvedHooks.length > 2 ||
      resolvedHooks.some((hook) => typeof hook !== "string" || !hook.trim() || Array.from(hook).length > 200)) {
    fail("v4_scene_bridge_resolved_hooks_invalid");
  }
  const locationTransition = validateSceneLocationTransition(value.location_transition);
  if (locationTransition && pendingMarkers.length > 0) {
    fail("v4_scene_location_transition_while_roll_pending");
  }
  return {
    current_stage: currentStage,
    resolved_beat: resolvedBeat,
    transition: value.transition,
    next_step: nextStep,
    player_hook: playerHook,
    active_hook: activeHook,
    pending_markers: pendingMarkers,
    resolved_hooks: [...new Set(resolvedHooks.map((hook) => hook.trim()))],
    ...(locationTransition ? { location_transition: locationTransition } : {}),
  };
}

export function validateSceneBridgeContract(value, narrative, actionResolution) {
  try {
    validateSceneBridge(value, narrative, Array.isArray(actionResolution) ? actionResolution : []);
    return null;
  } catch (error) {
    const code = error instanceof Error ? error.message : "v4_scene_bridge_invalid";
    const guidanceByCode = {
      v4_scene_bridge_required: "scene_bridge zorunlu. Mevcut aşama, bu turda çözülen olay, bir sonraki somut adım, player_hook ve active_hook alanlarını gönder.",
      v4_scene_bridge_player_hook_not_in_narrative: "scene_bridge.player_hook cümlesini anlatının sonuna aynen ekle; oyuncuya mevcut sahneden sonraki somut adımı veya kararı göstermeli.",
      v4_scene_bridge_pending_marker_mismatch: "scene_bridge.pending_markers alanını action_resolution içindeki bütün boş olmayan marker değerleriyle birebir eşleştir. Zar varsa transition=await_roll olmalı.",
      v4_scene_bridge_roll_transition_without_roll: "Bekleyen zar işareti yoksa transition=await_roll kullanma; await_player veya advance seç.",
      v4_scene_bridge_advance_before_roll: "Bir zar/saldırı/inisiyatif sonucu bekleniyorsa advance veya await_player kullanma; await_roll seç ve karakterleri sonraki aşamaya taşıma.",
      v4_scene_bridge_advance_without_next_stage: "advance seçtiğinde current_stage'den farklı, kanıtla açılmış sonraki aşamayı next_step alanında belirt.",
      v4_scene_bridge_generic_player_hook: "player_hook genel Ne yaparsınız? sorusu olamaz; sahnedeki gerçek nesne, kişi, ipucu veya karar eşiğine bağlı somut bir cümle yaz.",
    };
    return { code, guidance: guidanceByCode[code] || "scene_bridge alanlarını şemaya göre düzelt ve anlatıya somut bir sonraki adım köprüsü ekle." };
  }
}

const JOURNAL_UPDATE_KINDS = new Set(["battle", "conversation", "discovery", "decision", "development", "other"]);
const JOURNAL_UPDATE_REQUIRED_FIELDS = ["event_key", "chapter_key", "chapter_title", "kind", "title", "summary"];
const JOURNAL_UPDATE_FIELD_LIMITS = Object.freeze({
  event_key: 100,
  chapter_key: 80,
  chapter_title: 100,
  title: 90,
  summary: 220,
  details: 500,
});

function normalizeJournalSlug(value) {
  return String(value ?? "")
    .trim()
    .toLocaleLowerCase("tr-TR")
    .replace(/[çğıöşü]/gu, (character) => ({
      "ç": "c", "ğ": "g", "ı": "i", "ö": "o", "ş": "s", "ü": "u",
    })[character])
    .normalize("NFKD")
    .replace(/\p{M}/gu, "")
    .replace(/[^a-z0-9]+/gu, "-")
    .replace(/-+/gu, "-")
    .replace(/^-|-$/gu, "");
}

/**
 * Journal entries are supplementary narrative metadata. A malformed optional
 * row must never block the authoritative GM turn, memory, inventory or currency
 * write. Canonicalize event/chapter keys to the legacy database slug contract,
 * discard invalid or over-limit optional rows, and log only shape diagnostics.
 */
export function normalizeJournalUpdates(value) {
  if (value === undefined || value === null) return [];
  if (!Array.isArray(value)) {
    console.warn("[gm-orchestrator] discarded malformed journal_updates", {
      reason: "not_array",
      value_type: Array.isArray(value) ? "array" : typeof value,
    });
    return [];
  }

  const accepted = [];
  const rejected = [];
  for (let index = 0; index < value.length; index += 1) {
    const row = value[index];
    const issues = [];
    const fieldTypes = {};
    if (!isObject(row)) {
      rejected.push({ index, issues: ["not_object"], field_types: {} });
      continue;
    }

    for (const field of JOURNAL_UPDATE_REQUIRED_FIELDS) {
      fieldTypes[field] = typeof row[field];
      if (typeof row[field] !== "string") issues.push("not_string_" + field);
      else if (!row[field].trim()) issues.push("empty_" + field);
    }
    if (typeof row.kind === "string" && !JOURNAL_UPDATE_KINDS.has(row.kind.trim())) {
      issues.push("invalid_kind");
    }
    if (row.details !== undefined && row.details !== null && typeof row.details !== "string") {
      fieldTypes.details = typeof row.details;
      issues.push("not_string_details");
    }
    const eventKey = typeof row.event_key === "string" ? normalizeJournalSlug(row.event_key) : "";
    const chapterKey = typeof row.chapter_key === "string" ? normalizeJournalSlug(row.chapter_key) : "";
    if (!eventKey) issues.push("invalid_event_key_slug");
    if (!chapterKey) issues.push("invalid_chapter_key_slug");
    if (eventKey.length > JOURNAL_UPDATE_FIELD_LIMITS.event_key) issues.push("too_long_event_key");
    if (chapterKey.length > JOURNAL_UPDATE_FIELD_LIMITS.chapter_key) issues.push("too_long_chapter_key");
    for (const field of ["chapter_title", "title", "summary", "details"]) {
      const limit = JOURNAL_UPDATE_FIELD_LIMITS[field];
      if (typeof row[field] === "string" && Array.from(row[field]).length > limit) {
        issues.push("too_long_" + field);
      }
    }
    if (issues.length) {
      rejected.push({ index, issues, field_types: fieldTypes });
      continue;
    }

    const record = {};
    for (const field of JOURNAL_UPDATE_REQUIRED_FIELDS) record[field] = row[field].trim();
    record.event_key = eventKey;
    record.chapter_key = chapterKey;
    if (typeof row.details === "string" && row.details.trim()) record.details = row.details.trim();
    accepted.push(record);
  }

  const selected = accepted.slice(0, 1);
  if (rejected.length || accepted.length > selected.length) {
    console.warn("[gm-orchestrator] normalized optional journal_updates", {
      input_count: value.length,
      accepted_count: selected.length,
      discarded_count: value.length - selected.length,
      rejected,
      extra_valid_records_discarded: Math.max(0, accepted.length - selected.length),
    });
  }
  return selected;
}

function validateSubmission(args) {
  if (!isObject(args)) fail("v4_submission_not_object");
  const allowed = new Set(["narrative", "memory_patch", "ne", "checkpoint", "atlas_updates", "journal_updates", "inventory_ops", "currency_ops", "action_resolution", "scene_bridge", "resolved_roll_receipt_ids"]);
  for (const key of Object.keys(args)) if (!allowed.has(key)) fail(`v4_submission_unknown_field_${key}`);
  const narrative = safeText(args.narrative, 6000, "v4_narrative_invalid");
  if (Array.from(narrative).length < 1) fail("v4_narrative_empty");
  if (!isObject(args.memory_patch)) fail("v4_memory_patch_required");
  const atlas = args.atlas_updates ?? [];
  const journal = args.journal_updates ?? [];
  if (!Array.isArray(atlas) || atlas.length > 8) fail("v4_atlas_updates_invalid");
  if (!Array.isArray(journal) || journal.length > 1) fail("v4_journal_updates_invalid");
  for (const item of atlas) {
    if (!isObject(item) || !["npc", "place"].includes(item.kind) || typeof item.key !== "string" || typeof item.name !== "string" || typeof item.summary !== "string") fail("v4_atlas_record_invalid");
    if (item.summary.length > 280 || String(item.details || "").length > 1200 || String(item.name).length > 80) fail("v4_atlas_record_too_large");
  }
  for (const item of journal) {
    if (!isObject(item) || typeof item.event_key !== "string" || typeof item.chapter_key !== "string" || typeof item.chapter_title !== "string" || typeof item.kind !== "string" || typeof item.title !== "string" || typeof item.summary !== "string") fail("v4_journal_record_invalid");
    if (item.summary.length > 220 || String(item.details || "").length > 500 || item.title.length > 90 || item.chapter_title.length > 100) fail("v4_journal_record_too_large");
  }
  const inventory_ops = validateInventoryOps(args.inventory_ops);
  const currency_ops = validateCurrencyOps(args.currency_ops);
  const action_resolution = args.action_resolution === undefined ? [] : validateActionResolution(args.action_resolution);
  const scene_bridge = validateSceneBridge(args.scene_bridge, narrative, action_resolution);
  const resolved_roll_receipt_ids = args.resolved_roll_receipt_ids ?? [];
  if (!Array.isArray(resolved_roll_receipt_ids) || resolved_roll_receipt_ids.length > 8 ||
      resolved_roll_receipt_ids.some((id) => typeof id !== "string" || !UUID_RE.test(id)) ||
      new Set(resolved_roll_receipt_ids).size !== resolved_roll_receipt_ids.length) {
    fail("v4_resolved_roll_receipt_ids_invalid");
  }
  return { narrative, memory_patch: normalizeMemoryPatch(args.memory_patch), ne: args.ne, checkpoint: args.checkpoint, atlas_updates: clone(atlas), journal_updates: clone(journal), inventory_ops, currency_ops, action_resolution, scene_bridge, resolved_roll_receipt_ids };
}

async function callRpc(fetcher, supabaseUrl, apiKey, authHeader, name, args, timeoutMs = 15_000) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    const response = await fetcher(`${supabaseUrl.replace(/\/+$/, "")}/rest/v1/rpc/${name}`, {
      method: "POST",
      headers: { apikey: apiKey, ...(authHeader ? { Authorization: authHeader } : {}), "Content-Type": "application/json", Accept: "application/json" },
      body: JSON.stringify(args),
      signal: controller.signal,
      cache: "no-store",
      redirect: "error",
    });
    const text = await response.text();
    let data = null;
    try { data = text ? JSON.parse(text) : null; } catch { fail("v4_rpc_invalid_json"); }
    if (!response.ok) {
      const err = new Error("v4_rpc_rejected");
      err.httpStatus = response.status;
      err.safeCode = /NE_AUTH_REQUIRED/i.test(text) ? "NE_AUTH_REQUIRED"
        : /request_id.*different|digest.*conflict/i.test(text) ? "NE_DIGEST_CONFLICT"
        : response.status >= 500 ? "NE_STORAGE_ERROR" : "V4_RPC_REJECTED";
      throw err;
    }
    return data;
  } catch (error) {
    if (controller.signal.aborted) {
      const err = new Error("v4_rpc_timeout");
      err.safeCode = "NE_STORAGE_ERROR";
      throw err;
    }
    throw error;
  } finally {
    clearTimeout(timer);
  }
}

function byteLength(text) {
  return new TextEncoder().encode(text).length;
}

async function writeAudit({ fetcher, supabaseUrl, serviceRoleKey, requestId, roomId, turnNo, baseRevision, gameTime, payload, status, errorCode, httpStatus }) {
  if (!serviceRoleKey) return { attempted: false, ok: false, code: "audit_secret_missing" };
  const narrativeStatus = status?.narrative_status;
  const mechanicalStatus = status?.mechanical_status;
  let reason = errorCode || status?.narrative_code || null;
  let stage = "v4_rpc_apply";
  let mech = mechanicalStatus === "applied" ? "applied" : mechanicalStatus === "replayed" ? "replayed" : "rolled_back";
  let failOpen = false;
  let preAuthScope = "server_verified";
  let verifiedRoom = roomId;
  let auditHttpStatus = httpStatus || 200;
  if (!reason && mechanicalStatus === "replayed") reason = "NE_REPLAYED";
  if (!reason && ["NE_SCHEMA_INVALID", "NE_ATOMIC_STATE_REJECTED", "NE_STORAGE_ERROR", "NE_LOGICAL_TURN_CONFLICT"].includes(narrativeStatus)) reason = narrativeStatus;
  if (!reason || !["NE_REPLAYED", "NE_DIGEST_CONFLICT", "NE_LOGICAL_TURN_CONFLICT", "NE_SCHEMA_INVALID", "NE_ATOMIC_STATE_REJECTED", "NE_STORAGE_ERROR", "NE_AUTH_REQUIRED"].includes(reason)) {
    return { attempted: false, ok: true, code: "no_audit_reason_for_success" };
  }
  if (reason === "NE_AUTH_REQUIRED") {
    stage = "auth_scope";
    mech = "skipped_pre_auth";
    failOpen = false;
    preAuthScope = "room_mismatch";
    verifiedRoom = null;
    auditHttpStatus = 401;
  } else if (reason === "NE_LOGICAL_TURN_CONFLICT" || reason === "NE_REPLAYED" || reason === "NE_DIGEST_CONFLICT") {
    stage = "idempotency_check";
    failOpen = false;
    if (reason === "NE_LOGICAL_TURN_CONFLICT") mech = "not_run";
  } else {
    stage = reason === "NE_SCHEMA_INVALID" ? "schema_validation" : reason === "NE_ATOMIC_STATE_REJECTED" ? "perception_verification" : "v4_rpc_apply";
    failOpen = mech === "applied" || mech === "replayed";
  }
  const digest = status?.narrative_digest || status?.mechanical_digest || null;
  const candidateDigest = typeof digest === "string" && /^[0-9a-f]{32}$/i.test(digest) ? digest.toLowerCase() : null;
  const params = {
    p_verified_room_id: verifiedRoom,
    p_pre_auth_scope_class: preAuthScope,
    p_correlation_id: requestId,
    p_request_id: requestId,
    p_accepted_turn_no: turnNo,
    p_base_revision: baseRevision,
    p_game_time_seconds: gameTime,
    p_actor_scope: "gm_orchestrator",
    p_error_stage: stage,
    p_outcome: reason === "NE_ATOMIC_STATE_REJECTED" ? "rejected" : null,
    p_mechanical_outcome: mech,
    p_mechanical_fail_open_applied: failOpen,
    p_raw_reason_code: reason,
    p_raw_detail_code: status?.narrative_detail_code || null,
    p_digest_algorithm: candidateDigest ? "md5_legacy_ref" : null,
    p_digest_version: candidateDigest ? "a16_32_v1" : null,
    p_candidate_digest: candidateDigest,
    p_payload_bytes: byteLength(JSON.stringify(payload)),
    p_unicode_char_count: Array.from(payload.narrative).length,
    p_truncated_context: false,
    p_http_status_ref: Math.max(100, Math.min(599, Number(auditHttpStatus) || 500)),
  };
  try {
    const response = await fetcher(`${supabaseUrl.replace(/\/+$/, "")}/rest/v1/rpc/dnd_record_narrative_audit_event_v1`, {
      method: "POST",
      headers: { apikey: serviceRoleKey, "Content-Type": "application/json", Accept: "application/json" },
      body: JSON.stringify(params),
      cache: "no-store",
      redirect: "error",
    });
    if (!response.ok) return { attempted: true, ok: false, code: "audit_rpc_rejected", http_status: response.status };
    return { attempted: true, ok: true, event_id: await response.json().catch(() => null) };
  } catch {
    return { attempted: true, ok: false, code: "audit_rpc_unavailable" };
  }
}

export async function readGmInventoryDeltaV4(options) {
  const {
    fetcher = fetch, supabaseUrl, apiKey, authHeader, roomCode, gmKey, timeoutMs = 15_000,
  } = options || {};
  if (!supabaseUrl || !apiKey || !roomCode || !gmKey) fail("v4_inventory_read_context_missing");
  const batch = await callRpc(fetcher, supabaseUrl, apiKey, authHeader, "dnd_get_gm_inventory_delta_v4", {
    p_room_code: roomCode,
    p_gm_key: gmKey,
    p_force_snapshot: false,
  }, timeoutMs);
  if (!isObject(batch) || !UUID_RE.test(String(batch.batch_id || "")) ||
      !Number.isSafeInteger(Number(batch.through_seq)) || Number(batch.through_seq) < 0 ||
      !Array.isArray(batch.events) || batch.events.length > 500) fail("v4_inventory_batch_invalid");
  return { ...batch, batch_kind: "standard" };
}

function normalizedStageTokens(value) {
  if (typeof value !== "string") return new Set();
  const normalized = value.toLocaleLowerCase("tr-TR").normalize("NFD").replace(/[\u0300-\u036f]/gu, "");
  const stop = new Set(["bir", "ve", "ile", "icin", "icin", "da", "de", "bu", "su", "o", "mi", "mu", "mu", "the", "of"]);
  return new Set(normalized.split(/[^a-z0-9]+/u).filter((word) => word.length > 2 && !stop.has(word)));
}
function sameNarrativeStage(left, right) {
  const a = normalizedStageTokens(left);
  const b = normalizedStageTokens(right);
  if (!a.size || !b.size) return false;
  let common = 0;
  for (const token of a) if (b.has(token)) common++;
  return common >= Math.min(3, Math.min(a.size, b.size)) &&
    common / Math.min(a.size, b.size) >= 0.55;
}
function validatePendingRolls(submission, pendingRollOutcomes) {
  const pending = Array.isArray(pendingRollOutcomes) ? pendingRollOutcomes : [];
  const expected = pending.map((row) => row?.receipt_id).sort();
  const actual = [...submission.resolved_roll_receipt_ids].sort();
  if (expected.length !== actual.length || expected.some((id, i) => id !== actual[i])) {
    fail("v4_pending_roll_receipts_must_all_be_resolved");
  }
  for (const outcome of pending) {
    const result = outcome?.result;
    if (!UUID_RE.test(String(outcome?.receipt_id || "")) ||
        !UUID_RE.test(String(outcome?.player_id || "")) ||
        !isObject(result) || !Number.isInteger(result.dc) ||
        !Number.isInteger(result.total) || typeof result.success !== "boolean") {
      fail("v4_pending_roll_outcome_invalid");
    }
    if (result.success && !/(başarılı|başardı|aştı|geçti|başarıyla)/iu.test(submission.scene_bridge.resolved_beat)) {
      fail("v4_pending_roll_success_not_resolved_in_scene");
    }
    if (!result.success && !/(başarısız|başaramadı|aşamadı|bulamadı|başarısızlık|olmadı)/iu.test(submission.scene_bridge.resolved_beat)) {
      fail("v4_pending_roll_failure_not_resolved_in_scene");
    }
  }
}

function isPlayerDirectedClosingQuestion(value) {
  const question = String(value ?? "").trim();
  if (!question.endsWith("?") || /["“”„«»]/u.test(question)) return false;
  return /[\p{L}]+(?:sın|sin|sun|sün)\?$/iu.test(question) ||
    /(?:ister misin|ister miydin|yapar mısın|dener misin|seçer misin|arayacak mısın|deneyecek misin)\?$/iu.test(question);
}

function normalizePlayerFacingNarrative(value, playerHook) {
  if (typeof value !== "string") return value;
  const withoutMechanicalLines = value
    .replace(/\r\n?/gu, "\n")
    .split("\n")
    .filter((line) => !/^\s*(?:\*\*|__)?\s*(?:resm[iî]\s+zar\s+sonucu|zar\s+sonucu)\s*[:：][^\n]*$/iu.test(line))
    .filter((line) => !/^\s*(?:GM\s+zar\s+isteği|D20\s*\[[^\]]+\])[^\n]*$/iu.test(line))
    .join("\n");
  let changed = withoutMechanicalLines !== value;
  let narrative = withoutMechanicalLines;

  const rawParagraphs = narrative.split(/\n\s*\n+/u);
  const seenParagraphs = new Set();
  const uniqueParagraphs = rawParagraphs
    .map((paragraph) => paragraph.trim())
    .filter((paragraph) => {
      if (!paragraph) return false;
      const key = paragraph.normalize("NFKC")
        .toLocaleLowerCase("tr-TR")
        .replace(/[^\p{L}\p{N}]+/gu, " ")
        .trim();
      if (seenParagraphs.has(key)) {
        changed = true;
        return false;
      }
      seenParagraphs.add(key);
      return true;
    });
  if (changed && uniqueParagraphs.length) narrative = uniqueParagraphs.join("\n\n");

  const hook = typeof playerHook === "string" ? playerHook.trim() : "";
  const trimmed = narrative.trimEnd();
  if (!hook || !trimmed.endsWith(hook)) return narrative;

  let body = trimmed.slice(0, -hook.length);
  if (body.includes(hook)) {
    body = body.split(hook).join("");
    changed = true;
  }
  body = body.trimEnd();

  // If the model already asked the player to choose an action, remove that
  // redundant closing question; the canonical player_hook supplies the prompt.
  if (hook.endsWith("?") && body) {
    const finalQuestion = body.match(/([^.!?\n]*\?)\s*$/u)?.[1]?.trim();
    if (finalQuestion && isPlayerDirectedClosingQuestion(finalQuestion)) {
      const questionStart = body.lastIndexOf(finalQuestion);
      body = body.slice(0, questionStart).trimEnd();
      changed = true;
    }
  }

  if (!changed) return narrative;
  return body ? `${body}\n\n${hook}` : hook;
}

export function normalizePendingRollSubmission(args, pendingRollOutcomes = []) {
  if (!isObject(args) || !Array.isArray(pendingRollOutcomes)) return args;

  const normalized = clone(args);
  // The server's pending-outcome list is authoritative even when it is empty.
  // Never retain receipt IDs proposed by the model when no receipt is pending.
  normalized.resolved_roll_receipt_ids = pendingRollOutcomes.map((outcome) => outcome?.receipt_id);
  if (isObject(normalized.scene_bridge)) {
    normalized.narrative = normalizePlayerFacingNarrative(
      normalized.narrative,
      normalized.scene_bridge.player_hook,
    );
  } else if (typeof normalized.narrative === "string") {
    normalized.narrative = normalizePlayerFacingNarrative(normalized.narrative, "");
  }
  if (!Array.isArray(normalized.action_resolution)) return normalized;

  const matchedMarkers = new Set();

  for (const row of normalized.action_resolution) {
    if (!isObject(row) || !["ability_check", "saving_throw"].includes(row.result_kind)) continue;
    const matchedReceipt = pendingRollOutcomes.find((outcome) =>
      outcome?.player_id === row.player_id &&
      outcome?.result?.ability === row.ability &&
      outcome?.result?.dc === row.dc
    );
    if (!matchedReceipt) continue;

    // This player/ability/DC already has an authoritative consumed S-02 receipt.
    // Treat a model-generated repeat marker as the existing check being resolved,
    // not as a fresh check request. The receipt outcome is narrated and committed
    // below in the same atomic GM_UPDATE_V4 write.
    if (typeof row.marker === "string" && row.marker.trim()) matchedMarkers.add(row.marker);
    row.result_kind = "no_roll";
    row.marker = "";
    row.rationale = "Bu eylemin kontrolü için sunucuda zaten tüketilmiş S-02 makbuzu var; mevcut sonuç bu turda çözümleniyor, yeni zar istenmiyor.";
    delete row.ability;
    delete row.skill;
    delete row.dc;
    delete row.skill_ability_override_reason;
    delete row.check_group_id;
    delete row.advantage;
  }

  if (matchedMarkers.size > 0) {
    if (typeof normalized.narrative === "string") {
      for (const marker of matchedMarkers) normalized.narrative = normalized.narrative.split(marker).join("");
      normalized.narrative = normalized.narrative.replace(/[ \\t]+([,.;:!?])/gu, "$1").trim();
    }
    if (isObject(normalized.scene_bridge)) {
      const current = Array.isArray(normalized.scene_bridge.pending_markers)
        ? normalized.scene_bridge.pending_markers
        : [];
      normalized.scene_bridge.pending_markers = current.filter((marker) => !matchedMarkers.has(marker));
      if (normalized.scene_bridge.pending_markers.length === 0 &&
          normalized.scene_bridge.transition === "await_roll") {
        normalized.scene_bridge.transition = "await_player";
      }
    }
  }

  // Roll receipts are authoritative, but their numeric result belongs to the
  // dedicated roll log, never to player-facing story text. The scene bridge
  // records only the verified outcome word so narrative continuity is retained.
  for (const outcome of pendingRollOutcomes) {
    const result = outcome?.result;
    if (!isObject(result) || typeof result.success !== "boolean") continue;
    const successPattern = /(başarılı|başardı|aştı|geçti|başarıyla)/iu;
    const failurePattern = /(başarısız|başaramadı|aşamadı|bulamadı|başarısızlık|olmadı)/iu;
    const pattern = result.success ? successPattern : failurePattern;
    if (isObject(normalized.scene_bridge) &&
        !pattern.test(String(normalized.scene_bridge.resolved_beat || ""))) {
      const existing = String(normalized.scene_bridge.resolved_beat || "").trim();
      const outcomeSentence = result.success ? "Kontrol başarılı." : "Kontrol başarısız.";
      normalized.scene_bridge.resolved_beat = `${existing ? existing + " " : ""}${outcomeSentence}`
        .slice(0, 220)
        .trim();
    }
  }

  return normalized;
}

export async function applyGmUpdateV4(args, options) {
  const {

    fetcher = fetch,
    supabaseUrl,
    apiKey,
    authHeader,
    serviceRoleKey,
    roomCode,
    gmKey,
    uuid = () => crypto.randomUUID(),
    timeoutMs = 15_000,
    requestId: suppliedRequestId = null,
    activeHooks = [],
    activeSceneNpcIds = [],
    activeSceneNpcRecords = [],
    inventoryBatch: suppliedInventoryBatch = null,
    pendingRollOutcomes: suppliedPendingRollOutcomes = [],
    createNpcPersonalityProfile = null,
  } = options || {};
  const pendingNormalizedArgs = normalizePendingRollSubmission(args, suppliedPendingRollOutcomes);
  const normalizedArgs = isObject(pendingNormalizedArgs)
    ? {
        ...pendingNormalizedArgs,
        journal_updates: normalizeJournalUpdates(pendingNormalizedArgs.journal_updates),
      }
    : pendingNormalizedArgs;
  const submission = validateSubmission(normalizedArgs);
  if (!supabaseUrl || !apiKey || !roomCode || !gmKey) fail("v4_write_context_missing");
  if (!serviceRoleKey) fail("v4_audit_secret_missing_write_disabled");
  const requestId = suppliedRequestId ?? uuid();
  if (typeof requestId !== "string" || !UUID_RE.test(requestId)) fail("v4_write_request_id_invalid_uuid");
  if (!Array.isArray(activeSceneNpcIds) || activeSceneNpcIds.length > 8 ||
      activeSceneNpcIds.some((id) => typeof id !== "string" || !NPC_ID_RE.test(id)) ||
      new Set(activeSceneNpcIds).size !== activeSceneNpcIds.length) {
    fail("v4_scene_npc_ids_invalid");
  }
  if (!Array.isArray(activeSceneNpcRecords) || activeSceneNpcRecords.length > 8) {
    fail("v4_scene_npc_records_invalid");
  }
  if (!Array.isArray(suppliedPendingRollOutcomes) || suppliedPendingRollOutcomes.length > 8) {
    fail("v4_pending_roll_outcomes_invalid");
  }
  validatePendingRolls(submission, suppliedPendingRollOutcomes);

  // A committed V4 receipt is the authoritative replay boundary. Read only
  // the player-facing narrative and status; never repeat shadow or V4 writes.
  const priorReceipt = await callRpc(fetcher, supabaseUrl, apiKey, authHeader, "dnd_get_gm_update_v4_receipt_status_v1", {
    p_room_code: roomCode,
    p_gm_key: gmKey,
    p_request_id: requestId,
  }, timeoutMs);
  if (!isObject(priorReceipt) || typeof priorReceipt.found !== "boolean") fail("v4_write_receipt_status_invalid");
  if (priorReceipt.found) {
    if (priorReceipt.replayable !== true || typeof priorReceipt.narrative !== "string" || !priorReceipt.narrative.trim()) {
      fail("v4_write_existing_receipt_not_replayable");
    }
    return {
      ok: true,
      narrative: priorReceipt.narrative,
      mechanical_status: "replayed",
      narrative_status: priorReceipt.narrative_status === "applied" ? "applied" : "not_recorded",
      request_id: requestId,
      turn: Number.isInteger(priorReceipt.turn) ? priorReceipt.turn : null,
      memory_revision: Number.isInteger(priorReceipt.memory_revision) ? priorReceipt.memory_revision : null,
      replayed: true,
      audit: { attempted: false, ok: true, code: "committed_receipt_replayed" },
      shadow: { status: "receipt_replay", unverified_operations: 0 },
    };
  }

  const read = await callRpc(fetcher, supabaseUrl, apiKey, authHeader, "dnd_get_gm_memory_v1", {
    p_room_code: roomCode,
    p_gm_key: gmKey,
  }, timeoutMs);
  if (!isObject(read) || !UUID_RE.test(String(read.room_id || "")) || !Number.isInteger(read.turn_no) || read.turn_no < 1 || !isObject(read.gm_memory)) fail("v4_write_room_context_invalid");
  const roster = await callRpc(fetcher, supabaseUrl, apiKey, authHeader, "dnd_get_gm_player_roster_v1", {
    p_room_code: roomCode,
    p_gm_key: gmKey,
  }, timeoutMs);
  const players = Array.isArray(roster?.players) ? roster.players : Array.isArray(roster) ? roster : null;
  if (!players || players.length < 1 || players.length > 12 || (isObject(roster) && roster.room_id !== read.room_id)) fail("v4_write_player_roster_invalid");
  const ids = new Set();
  for (const player of players) {
    if (!isObject(player) || !UUID_RE.test(String(player.id || "")) || typeof player.display_name !== "string" || !player.display_name.trim() || ids.has(player.id)) fail("v4_write_player_roster_invalid");
    ids.add(player.id);
  }

  const narrativeContext = await callRpc(fetcher, supabaseUrl, apiKey, authHeader, "dnd_get_narrative_context_read_v1", {
    p_room_code: roomCode,
    p_gm_key: gmKey,
    p_npc_ids: [],
  }, timeoutMs);
  const storedHooks = Array.isArray(narrativeContext?.session?.active_hooks)
    ? narrativeContext.session.active_hooks.filter((x) => typeof x === "string").slice(0, 3)
    : activeHooks;

  const turnNo = Number(read.turn_no);
  const baseRevision = Number(read.memory_revision ?? read.gm_memory.revision ?? 0);
  if (!Number.isInteger(baseRevision) || baseRevision < 0) fail("v4_write_base_revision_invalid");
  const submittedNpcUpserts = Array.isArray(submission.memory_patch?.upsert?.npcs)
    ? submission.memory_patch.upsert.npcs
    : [];
  if (submittedNpcUpserts.some((item) =>
    isObject(item) && Object.hasOwn(item, "personality_profile_v1"))) {
    fail("v4_npc_personality_profile_server_owned");
  }
  const submittedNpcIds = new Set(
    submittedNpcUpserts
      .map((item) => String(item?.id || item?.key || item?.npc_id || "").trim())
      .filter(Boolean)
  );
  const { before, after } = applyMemoryPatch(read.gm_memory, submission.memory_patch, players, {
    roomCode,
    turnNo,
    checkpoint: submission.checkpoint,
  });
  if (before.revision !== baseRevision) fail("v4_write_memory_revision_mismatch");

  const currentStage = submission.scene_bridge.current_stage;
  for (const row of submission.action_resolution) {
    if (row.result_kind !== "ability_check" && row.result_kind !== "saving_throw") continue;
    const samePending = suppliedPendingRollOutcomes.some((outcome) =>
      outcome.player_id === row.player_id && outcome.result?.ability === row.ability &&
      outcome.result?.dc === row.dc);
    if (samePending) fail("v4_action_resolution_repeat_pending_roll");
    const previousSameChallenge = before.decisions.some((decision) =>
      decision?.kind === "s02_roll_resolution" &&
      decision.player_id === row.player_id &&
      decision.ability === row.ability &&
      (decision.skill ?? null) === (row.skill ?? null) &&
      Number.isInteger(decision.turn_no) && turnNo - decision.turn_no >= 0 &&
      turnNo - decision.turn_no <= 3 &&
      sameNarrativeStage(decision.current_stage, currentStage));
    if (previousSameChallenge) fail("v4_action_resolution_repeat_same_scene_check");
  }

  // Keep the current story stage and its immediate next step in durable V4 memory.
  after.scene = [
    currentStage,
    submission.scene_bridge.resolved_beat,
    "Sonraki adım: " + submission.scene_bridge.next_step,
  ].join(" — ").slice(0, 800);

  // The roll receipt is acknowledged only inside the same GM_UPDATE_V4 memory
  // transaction that persists the narrative. An interrupted write cannot lose it.
  for (const outcome of suppliedPendingRollOutcomes) {
    const result = outcome.result;
    const decisionId = "s02-roll-" + outcome.receipt_id;
    const success = result.success === true;
    const record = {
      id: decisionId,
      kind: "s02_roll_resolution",
      receipt_id: outcome.receipt_id,
      player_id: outcome.player_id,
      turn_no: turnNo,
      source_turn_no: outcome.turn_no,
      request_kind: outcome.request_kind || "check",
      ability: result.ability,
      skill: result.skill ?? null,
      dc: result.dc,
      natural: result.natural ?? null,
      modifier: result.modifier ?? null,
      total: result.total,
      success,
      current_stage: currentStage,
      title: (success ? "Başarılı kontrol" : "Başarısız kontrol") + " · " + String(result.ability).toUpperCase(),
      summary: (success ? "Kontrol başarılı" : "Kontrol başarısız") + ": " +
        String(result.total) + "/" + String(result.dc) + "; sahne sonucu V4 anlatısında işlendi.",
    };
    after.decisions = after.decisions.filter((item) => item?.receipt_id !== outcome.receipt_id);
    after.decisions.push(record);
  }
  while (after.decisions.length > COLLECTION_LIMITS.decisions) {
    const oldestRoll = after.decisions.findIndex((item) => item?.kind === "s02_roll_resolution");
    if (oldestRoll < 0) fail("v4_roll_resolution_memory_capacity");
    after.decisions.splice(oldestRoll, 1);
  }

  // NPCs selected from the GM-only Atlas/context RPC may not yet have a gm_memory row.
  // Materialize only their safe identity/public descriptors; private agenda and knowledge
  // remain in narrative_npc_memory and are never copied into player-facing memory.
  const activeNpcIdSet = new Set(activeSceneNpcIds);
  for (const source of activeSceneNpcRecords) {
    if (!isObject(source)) continue;
    const id = String(source.npc_id || source.id || source.key || "").trim();
    if (!activeNpcIdSet.has(id) || !NPC_ID_RE.test(id)) continue;
    if (after.npcs.some((npc) => String(npc.id || npc.key || npc.npc_id || "") === id)) continue;
    const sourceProfile = isObject(source.profile) ? source.profile : {};
    const memoryProfile = isObject(sourceProfile.memory_profile) ? sourceProfile.memory_profile : {};
    const current = isObject(source.current_state) ? source.current_state : {};
    const facts = Array.isArray(current.facts) ? current.facts.filter((x) => typeof x === "string").slice(0, 12) : [];
    const quotes = Array.isArray(sourceProfile.quotes) ? sourceProfile.quotes.filter((x) => typeof x === "string").slice(0, 4) : [];
    const candidate = {
      id,
      name: typeof source.name === "string" ? source.name.slice(0, 100) : id,
      ...(typeof memoryProfile.role === "string" ? { role: memoryProfile.role.slice(0, 240) } :
        typeof memoryProfile.occupation === "string" ? { role: memoryProfile.occupation.slice(0, 240) } :
        typeof sourceProfile.summary === "string" ? { role: sourceProfile.summary.slice(0, 240) } : {}),
      ...(typeof memoryProfile.race === "string" ? { race: memoryProfile.race.slice(0, 240) } : {}),
      ...(typeof memoryProfile.age === "string" || Number.isInteger(memoryProfile.age) ? { age: memoryProfile.age } : {}),
      ...(typeof memoryProfile.gender === "string" ? { gender: memoryProfile.gender.slice(0, 240) } : {}),
      ...(typeof memoryProfile.appearance === "string" ? { appearance: memoryProfile.appearance.slice(0, 500) } :
        typeof sourceProfile.details === "string" ? { appearance: sourceProfile.details.slice(0, 500) } : {}),
      ...(typeof memoryProfile.personality === "string" ? { personality: memoryProfile.personality.slice(0, 500) } : {}),
      ...(typeof memoryProfile.disposition === "string" ? { disposition: memoryProfile.disposition.slice(0, 240) } : {}),
      ...(typeof current.status === "string" ? { status: current.status.slice(0, 240) } : {}),
      ...(typeof current.location === "string" ? { location: current.location.slice(0, 240) } : {}),
      facts,
      quotes,
      in_scene: true,
      updated_turn: turnNo,
    };
    after.npcs.push(validateNpc(candidate));
  }

  const privateAgendaSeeds = [];
  if (typeof createNpcPersonalityProfile === "function" && (submittedNpcIds.size > 0 || activeSceneNpcIds.length > 0)) {
    const activeNpcIdSet = new Set(activeSceneNpcIds);
    const sceneRecordsById = new Map(activeSceneNpcRecords.map((record) => [
      String(record?.npc_id || record?.id || record?.key || ""), record,
    ]));
    for (const npc of after.npcs) {
      const npcId = String(npc.id || npc.key || npc.npc_id || "");
      const isActiveSceneNpc = activeNpcIdSet.has(npcId);
      const submitted = submittedNpcIds.has(npcId);
      if (!submitted && !isActiveSceneNpc) continue;
      const sceneRecord = sceneRecordsById.get(npcId);
      const existingAgenda = typeof sceneRecord?.private_agenda === "string"
        ? sceneRecord.private_agenda.trim().slice(0, 4_000) : "";
      const hasProfile = npc.personality_profile_v1 != null;
      const needsProfile = !hasProfile;
      const needsAgenda = !existingAgenda;
      if (!needsProfile && (!isActiveSceneNpc || !needsAgenda)) continue;

      try {
        const generationInput = {
          ...clone(npc),
          in_scene: npc.in_scene === true || isActiveSceneNpc,
          existing_private_agenda: existingAgenda,
        };
        const generated = await createNpcPersonalityProfile(generationInput, {
          scene: typeof after.scene === "string" ? after.scene : "",
          turnNo,
          needsProfile,
          needsAgenda,
        });
        if (generated == null) continue;

        const envelope = isObject(generated) && (Object.hasOwn(generated, "profile") || Object.hasOwn(generated, "private_agenda"));
        const generatedProfile = envelope ? generated.profile : generated;
        if (needsProfile && generatedProfile != null) {
          const validated = validateNpcPersonalityProfileV1(generatedProfile, npc);
          const candidate = { ...npc, personality_profile_v1: validated };
          mergeNpcPersonalityProfileV1({}, candidate);
          npc.personality_profile_v1 = validated;
        }

        const privateAgenda = envelope && typeof generated.private_agenda === "string"
          ? generated.private_agenda.trim() : "";
        if (needsAgenda && privateAgenda.length >= 24 && privateAgenda.length <= 1_200) {
          privateAgendaSeeds.push({ npc_id: npcId, private_agenda: privateAgenda });
        }
      } catch {
        // Personality/agenda creation is optional: preserve the normal NPC write.
        // Invalid profiles and empty agenda seeds are never attached to durable memory.
      }
    }
  }

  // Use exactly the standard inventory batch provided to Gemini before it
  // proposed these operations. PostgreSQL validates and consumes the same lease.
  const batch = suppliedInventoryBatch ?? await readGmInventoryDeltaV4({
    fetcher, supabaseUrl, apiKey, authHeader, roomCode, gmKey, timeoutMs,
  });
  if (!isObject(batch) || batch.batch_kind !== "standard" || !UUID_RE.test(String(batch.batch_id || "")) ||
      !Number.isSafeInteger(Number(batch.through_seq)) || Number(batch.through_seq) < 0) fail("v4_write_inventory_batch_invalid");
  const shadow = buildMemoryShadow(before, after, submission.narrative, turnNo);
  const shadowResult = await callRpc(fetcher, supabaseUrl, apiKey, authHeader, "dnd_record_memory_shadow_v1", {
    p_room_code: roomCode,
    p_gm_key: gmKey,
    p_request_id: requestId,
    p_turn_no: turnNo,
    p_base_revision: baseRevision,
    p_inventory_batch_id: batch.batch_id,
    p_inventory_events_through_seq: Number(batch.through_seq),
    p_memory_before: before,
    p_memory_after: after,
    p_memory_diff: shadow.memory_diff,
    p_findings: shadow.findings,
    p_events: shadow.events,
    p_narrative: submission.narrative,
  }, timeoutMs);
  if (!isObject(shadowResult) || shadowResult.saved !== true || shadowResult.status !== "previewed") fail("v4_write_shadow_preview_not_saved");

  const currentNe = normalizeNe(submission.ne, turnNo, storedHooks, activeSceneNpcIds);
  const resolvedHookSet = new Set(submission.scene_bridge.resolved_hooks);
  const priorHooks = [...new Set([...storedHooks, ...currentNe.active_hooks])];
  const supersededHooks = priorHooks.filter((hook) =>
    hook !== submission.scene_bridge.active_hook &&
    !resolvedHookSet.has(hook) &&
    sameNarrativeStage(hook, submission.scene_bridge.active_hook));
  currentNe.active_hooks = [
    submission.scene_bridge.active_hook,
    ...priorHooks.filter((hook) =>
      hook !== submission.scene_bridge.active_hook &&
      !resolvedHookSet.has(hook) &&
      !supersededHooks.includes(hook)),
  ].slice(0, 3);
  currentNe.resolved_hooks = [
    ...new Set([...currentNe.resolved_hooks, ...submission.scene_bridge.resolved_hooks, ...supersededHooks]),
  ].slice(-2);
  currentNe.telemetry_summary.ended_with_question = /\?\s*[”"')\]]*$/u.test(submission.narrative);
  const inventoryOps = submission.inventory_ops.map((op) => ({ ...op, op_id: op.op_id || uuid() }));
  const currencyOps = submission.currency_ops.map((op) => ({ ...op, op_id: op.op_id || uuid() }));
  if (inventoryOps.some((op) => !UUID_RE.test(op.op_id)) || currencyOps.some((op) => !UUID_RE.test(op.op_id))) {
    fail("v4_operation_id_generation_invalid");
  }
  const questChanges = after.quests.map((quest) => {
    const id = String(quest.id || quest.key || quest.quest_id || "");
    const previous = before.quests.find((row) => String(row.id || row.key || row.quest_id || "") === id);
    return { quest, previous };
  }).filter(({ quest, previous }) => !previous || previous.status !== quest.status);
  const journalUpdates = [...submission.journal_updates];
  if (journalUpdates.length === 0 && questChanges.length > 0) {
    const { quest, previous } = questChanges[questChanges.length - 1];
    const questTitle = String(quest.title || quest.name || "Görev").slice(0, 90);
    const status = String(quest.status || "offered");
    const stateLabel = !previous ? "Yeni görev teklifi" : status === "in_progress" ? "Görev kabul edildi" : "Görev aşaması güncellendi";
    const summary = String(quest.description || quest.summary || quest.goal || questTitle).trim().slice(0, 220);
    const details = [
      quest.issuer_name ? "Görevi veren: " + quest.issuer_name : "",
      quest.target_location ? "Hedef: " + quest.target_location : "",
      quest.status ? "Durum: " + quest.status : "",
    ].filter(Boolean).join(". ").slice(0, 500);
    const slug = normalizeJournalSlug(quest.id || quest.key || "gorev").slice(0, 40) || "gorev";
    journalUpdates.push({
      event_key: normalizeJournalSlug("gm-tur-" + turnNo + "-" + slug + "-" + status),
      chapter_key: "ana-hikaye",
      chapter_title: String(after.campaign || "Ana Hikâye").slice(0, 100),
      kind: "development",
      title: (stateLabel + ": " + questTitle).slice(0, 90),
      summary,
      details,
    });
  }
  const payload = {
    protocol: "GM_UPDATE_V4",
    schema_version: 1,
    request_id: requestId,
    inventory_mode: "standard",
    inventory_batch_id: batch.batch_id,
    turn: turnNo,
    base_revision: baseRevision,
    inventory_events_through_seq: Number(batch.through_seq),
    narrative: submission.narrative,
    updates: players.map((player) => ({ player_id: player.id, ...PLAYER_UPDATE_ZERO })),
    inventory_ops: inventoryOps,
    currency_ops: currencyOps,
    spell_ops: [],
    memory: after,
    checkpoint: submission.checkpoint ?? null,
    checkpoint_ack: null,
    atlas_updates: submission.atlas_updates,
    journal_updates: journalUpdates,
    engine_events: { combat: [], map: [] },
    ne: currentNe,
  };

  let result;
  try {
    const applyRpc = privateAgendaSeeds.length > 0
      ? "dnd_apply_gm_update_v4_with_npc_agendas"
      : "dnd_apply_gm_update_v4";
    result = await callRpc(fetcher, supabaseUrl, apiKey, authHeader, applyRpc, {
      p_room_code: roomCode,
      p_gm_key: gmKey,
      p_reply: submission.narrative,
      p_update: payload,
      p_world_state: typeof after.scene === "string" ? after.scene : null,
      ...(privateAgendaSeeds.length > 0 ? { p_private_agenda_seeds: privateAgendaSeeds } : {}),
    }, timeoutMs);
  } catch (error) {
    const safeCode = error?.safeCode || "NE_STORAGE_ERROR";
    const audit = await writeAudit({
      fetcher, supabaseUrl, serviceRoleKey, requestId,
      roomId: safeCode === "NE_AUTH_REQUIRED" ? null : read.room_id,
      turnNo, baseRevision, gameTime: before.game_time_seconds,
      payload, status: null, errorCode: safeCode,
      httpStatus: error?.httpStatus || 500,
    });
    const returned = new Error(error?.safeCode === "NE_AUTH_REQUIRED" ? "v4_write_room_auth_required" : "v4_write_apply_failed");
    returned.audit = audit;
    returned.safeCode = safeCode;
    throw returned;
  }

  if (
    !isObject(result) ||
    typeof result.ok !== "boolean" ||
    !["applied", "replayed", "not_applied"].includes(result.mechanical_status)
  ) {
    fail("v4_write_result_invalid");
  }
  const audit = await writeAudit({
    fetcher, supabaseUrl, serviceRoleKey, requestId,
    roomId: read.room_id, turnNo, baseRevision, gameTime: before.game_time_seconds,
    payload, status: result, httpStatus: 200,
  });
  if (result.mechanical_status === "not_applied" || result.ok === false) {
    return {
      ok: false,
      code: result.narrative_code || "v4_write_not_applied",
      narrative: submission.narrative,
      mechanical_status: result.mechanical_status || "not_applied",
      narrative_status: result.narrative_status || "conflict",
      audit,
      shadow: { run_id: shadowResult.run_id, status: shadowResult.status, unverified_operations: shadow.events.length },
    };
  }
  return {
    ok: true,
    narrative: submission.narrative,
    mechanical_status: result.mechanical_status || "applied",
    narrative_status: result.narrative_status || "not_provided",
    narrative_code: result.narrative_code || null,
    request_id: requestId,
    turn: turnNo,
    memory_revision: baseRevision + 1,
    audit,
    shadow: { run_id: shadowResult.run_id, status: shadowResult.status, unverified_operations: shadow.events.length },
  };
}

export const V4_SUBMIT_TOOL = {
  type: "function",
  name: "submit_gm_update_v4",
  description: "Bu tur için GM_UPDATE_V4 yazma önerisini sunucuya teslim eder. Anlatı, hafıza farkları, Günlük/Külliyat kayıtları ile doğrulanmış envanter ve para işlemlerini gönder. NPC bir eşyayı gerçekten teslim ettiyse aynı çağrıda inventory_ops.add zorunludur; teslim gerçekleşti diye anlatıp envanteri boş bırakma. Her turda action_resolution, scene_bridge, journal_updates, inventory_ops ve currency_ops dizilerini açıkça gönder. action_resolution her oyuncu hamlesini sınıflandırmalı; scene_bridge ise sahnenin mevcut aşamasını, çözülen olayı, bir sonraki somut adımı ve oyuncuya gösterilecek köprü cümlesini bildirmeli. player_hook anlatıda aynen bir kez yer almalı; active_hook sonraki turun NE V2 active_hooks kaydına taşınır. Sunucu önceki S-02 makbuzlarını verdiyse resolved_roll_receipt_ids içinde hepsini bildir ve zar sonucunu resolved_beat/narrative içinde çözümle; aynı sahne engeli için aynı beceri kontrolünü tekrarlama. Aynı yeteneği kullanıyor olsa bile farklı bir beceri gerektiren farklı yaklaşımı (ör. ikna başarısızlığından sonra açık tehdit için Gözdağı) tekrar sayma. Bekleyen zar varsa transition=await_roll ve pending_markers bütün zar işaretleriyle eşleşmeli. action_resolution her oyuncu hamlesi için tek kayıt içermeli; tüm 18 beceriyi doğru yetenekle eşleştir. Değişiklik olmayan journal_updates, inventory_ops ve currency_ops için boş dizi kullan. Eşya/para yalnızca ENVANTER OLAY BATCH'i ve oyuncu hamleleriyle doğrulanıyorsa değiştir. Sunucu işlem kimliklerini, tur/revizyon ve batch makbuzlarını doğrular. HP/XP/hasar, savaş, büyü, harita ve motor olaylarını değiştirme. Her turda yalnızca bir kez çağır.",
  parameters: {
    type: "object",
    properties: {
      narrative: { type: "string", minLength: 1, maxLength: 6000 },
      memory_patch: {
        type: "object",
        description: "Kanonik biçim: yalnızca set, upsert ve remove köklerini kullan. NPC/görev/ipucu/karar/açık konu koleksiyon dizilerini doğrudan köke değil memory_patch.upsert altına koy; kaldırma kimliklerini memory_patch.remove altında gönder. Değişiklik yoksa üç alanı da boş nesne gönder.",
        properties: {
          set: { type: "object" },
          upsert: { type: "object" },
          remove: { type: "object" },
        },
        required: ["set", "upsert", "remove"],
        additionalProperties: false,
      },
      action_resolution: {
        type: "array",
        minItems: 1,
        maxItems: 16,
        description: "Mevcut turdaki her oyuncu eylemini mekanik olarak sınıflandır. no_roll için marker boş; her zar türü için doğru ve tam işaret gerekir.",
        items: {
          type: "object",
          properties: {
            player_id: { type: "string", format: "uuid" },
            action_summary: { type: "string", minLength: 3, maxLength: 180 },
            result_kind: { type: "string", enum: ["no_roll", "ability_check", "saving_throw", "weapon_attack", "initiative"] },
            ability: { type: "string", enum: ["str", "dex", "con", "int", "wis", "cha"] },
            skill: { type: "string", enum: ["acrobatics", "animal_handling", "arcana", "athletics", "deception", "history", "insight", "intimidation", "investigation", "medicine", "nature", "perception", "performance", "persuasion", "religion", "sleight_of_hand", "stealth", "survival"] },
            skill_ability_override_reason: { type: "string", maxLength: 160 },
            dc: { type: "integer", minimum: 1, maximum: 30, description: "ZORUNLU for ability_check and saving_throw: provide a JSON integer number from 1 to 30 (not a string). Omit for no_roll, weapon_attack and initiative." },
            check_mode: { type: "string", enum: ["individual", "group"] },
            check_group_id: { type: "string", maxLength: 80 },
            target_actor_id: { type: "string", maxLength: 100 },
            weapon_instance_id: { type: "string", maxLength: 110 },
            advantage: { type: "string", enum: ["normal", "advantage", "disadvantage"] },
            marker: { type: "string", maxLength: 240 },
            rationale: { type: "string", minLength: 5, maxLength: 240 },
          },
          required: ["player_id", "action_summary", "result_kind", "check_mode", "marker", "rationale"],
          additionalProperties: false,
        },
      },
      resolved_roll_receipt_ids: {
        type: "array",
        maxItems: 8,
        description: "Bu turda çözümlenip anlatıya açıkça yansıtılan sunucu S-02 makbuzlarının receipt_id listesi. Sunucunun verdiği tüm makbuzları aynen dahil et; sonuç yoksa boş dizi.",
        items: { type: "string", format: "uuid" },
      },
      scene_bridge: {
        type: "object",
        properties: {
          current_stage: { type: "string", minLength: 5, maxLength: 120 },
          resolved_beat: { type: "string", minLength: 8, maxLength: 220 },
          transition: { type: "string", enum: ["await_roll", "await_player", "advance"] },
          next_step: { type: "string", minLength: 8, maxLength: 180 },
          player_hook: { type: "string", minLength: 18, maxLength: 200 },
          active_hook: { type: "string", minLength: 12, maxLength: 200 },
          pending_markers: { type: "array", maxItems: 6, items: { type: "string", maxLength: 240 } },
          resolved_hooks: { type: "array", maxItems: 2, items: { type: "string", maxLength: 200 } },
          location_transition: {
            type: "object",
            properties: {
              location_key: { type: "string", minLength: 1, maxLength: 96, pattern: "^[a-z0-9]+(?:-[a-z0-9]+)*$" },
              location_name: { type: "string", minLength: 2, maxLength: 160 },
              scene_type: { type: "string", enum: ["orman","magara","han","zindan","koy","mahalle","pazar","tapinak","demirci","mezarlik","liman","kale","maden","kanalizasyon","buyucu_kulesi","bataklik","col","tundra","harabe","gemi","malikane","kale_alti_zindan","tarikat_mabedi"] },
              object_queries: { type: "array", maxItems: 8, items: { type: "string", minLength: 2, maxLength: 100 } },
            },
            required: ["location_key", "location_name", "scene_type"],
            additionalProperties: false,
          },
        },
        required: ["current_stage", "resolved_beat", "transition", "next_step", "player_hook", "active_hook", "pending_markers", "resolved_hooks"],
        additionalProperties: false,
      },
      ne: { type: "object" },
      checkpoint: { type: "object" },
      atlas_updates: { type: "array", maxItems: 8 },
      journal_updates: {
        type: "array",
        maxItems: 1,
        description: "Değişiklik yoksa boş dizi. Varsa tek bir günlük olayı gönder; tüm zorunlu alanlar düz metin olmalı.",
        items: {
          type: "object",
          properties: {
            event_key: { type: "string", minLength: 1, maxLength: 100, description: "Sunucu kısa küçük-harfli slug biçimine getirir; oda ve tur için benzersiz olay anahtarı." },
            chapter_key: { type: "string", minLength: 1, maxLength: 80, description: "Sunucu kısa küçük-harfli slug biçimine getirir; bölüm boyunca sabit anahtar." },
            chapter_title: { type: "string", minLength: 1, maxLength: 100 },
            kind: { type: "string", enum: ["battle", "conversation", "discovery", "decision", "development", "other"] },
            title: { type: "string", minLength: 1, maxLength: 90 },
            summary: { type: "string", minLength: 1, maxLength: 220 },
            details: { type: "string", maxLength: 500 },
          },
          required: ["event_key", "chapter_key", "chapter_title", "kind", "title", "summary"],
          additionalProperties: false,
        },
      },
      inventory_ops: {
        type: "array",
        maxItems: 30,
        items: {
          type: "object",
          properties: {
            op_id: { type: "string", format: "uuid" },
            player_id: { type: "string", format: "uuid" },
            action: { type: "string", enum: ["add", "remove"] },
            item_id: { type: "string", pattern: "^(phb|dmg|custom):[a-z0-9-]{1,64}$" },
            name: { type: "string", maxLength: 100 },
            quantity: { type: "integer", minimum: 1, maximum: 99 },
            item_snapshot: { type: "object" },
            bundle_id: { type: "string", maxLength: 100 },
          },
          required: ["player_id", "action", "item_id", "name"],
          additionalProperties: false,
        },
      },
      currency_ops: {
        type: "array",
        maxItems: 20,
        items: {
          type: "object",
          properties: {
            op_id: { type: "string", format: "uuid" },
            action: { type: "string", enum: ["credit", "debit", "transfer"] },
            reason_code: { type: "string", enum: ["quest_reward", "loot", "purchase", "sale", "refund", "fine", "transfer", "other"] },
            player_id: { type: "string", format: "uuid" },
            from_player_id: { type: "string", format: "uuid" },
            to_player_id: { type: "string", format: "uuid" },
            coins: {
              type: "object",
              properties: {
                cp: { type: "integer", minimum: 0 },
                sp: { type: "integer", minimum: 0 },
                ep: { type: "integer", minimum: 0 },
                gp: { type: "integer", minimum: 0 },
                pp: { type: "integer", minimum: 0 },
              },
              required: ["cp", "sp", "ep", "gp", "pp"],
              additionalProperties: false,
            },
            bundle_id: { type: "string", maxLength: 100 },
            source_ref: { type: "string", maxLength: 120 },
            note: { type: "string", maxLength: 240 },
          },
          required: ["action", "reason_code", "coins"],
          additionalProperties: false,
        },
      },
    },
    required: ["narrative", "memory_patch", "journal_updates", "inventory_ops", "currency_ops", "action_resolution", "scene_bridge", "resolved_roll_receipt_ids"],
    additionalProperties: false,
  },
};
