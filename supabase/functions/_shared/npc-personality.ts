export const NPC_PERSONALITY_VERSION = 1;
export const NPC_ID_PATTERN = /^npc:[a-z0-9]+(?:-[a-z0-9]+)*$/;

export const NPC_PERSONALITY_ENUMS = {
  temperament: [
    "patient", "volatile", "impulsive", "reserved", "expressive", "suspicious",
    "trusting", "proud", "humble", "anxious", "stoic", "curious", "calculating",
    "reckless", "disciplined", "vain", "cynical", "warm", "cold", "empathetic",
    "callous", "jealous", "resentful", "fearful", "gregarious", "aloof",
  ],
  moral_style: [
    "compassionate", "principled", "dutiful", "fair", "pragmatic", "self_serving",
    "opportunistic", "predatory", "cruel", "ruthless", "conflicted", "idealistic",
    "loyalist", "vengeful", "merciful", "corruptible", "unknown",
  ],
  social_strategy: [
    "direct", "diplomatic", "charming", "intimidating", "manipulative", "evasive",
    "transactional", "withdrawn", "domineering", "conciliatory", "deceptive",
    "sarcastic", "cooperative", "guarded", "provocative", "passive_aggressive",
  ],
  conflict_response: [
    "confront", "bargain", "withdraw", "flee", "deceive", "manipulate",
    "intimidate", "appease", "retaliate", "protect", "exploit", "freeze",
    "seek_allies", "endure",
  ],
  deception_tendency: ["rare", "situational", "habitual", "predatory", "unknown"],
  empathy_scope: ["broad", "selective", "narrow", "blunted", "cruel", "unknown"],
  status: ["provisional", "established"],
  confidence: ["low", "medium", "high"],
} as const;

const ALLOWED_PROFILE_KEYS = new Set([
  "version", "npc_id", "status", "temperament", "moral_style", "social_strategy",
  "conflict_response", "deception_tendency", "empathy_scope", "primary_drive",
  "secondary_drive", "fears", "vulnerabilities", "boundaries", "voice",
  "confidence", "evidence", "revision",
]);

const ALLOWED_VOICE_KEYS = new Set(["register", "rhythm"]);
const ALLOWED_EVIDENCE_KEYS = new Set(["observed", "inferred", "unknown"]);

function isRecord(value: unknown): value is Record<string, any> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function shortText(value: unknown, max: number, allowEmpty = false): string | null {
  if (typeof value !== "string") return null;
  const normalized = value.replace(/[\u0000-\u001f\u007f]/g, " ").replace(/\s+/g, " ").trim();
  if ((!allowEmpty && !normalized) || normalized.length > max) return null;
  return normalized;
}

function enumList(value: unknown, allowed: readonly string[], maxItems: number): string[] | null {
  if (!Array.isArray(value) || value.length > maxItems) return null;
  const result: string[] = [];
  for (const item of value) {
    if (typeof item !== "string" || !allowed.includes(item) || result.includes(item)) return null;
    result.push(item);
  }
  return result;
}

function textList(value: unknown, maxItems: number, maxLength: number): string[] | null {
  if (!Array.isArray(value) || value.length > maxItems) return null;
  const result: string[] = [];
  for (const item of value) {
    const normalized = shortText(item, maxLength);
    if (!normalized || result.includes(normalized)) return null;
    result.push(normalized);
  }
  return result;
}

/** Strictly validates a GM-private, stable NPC personality profile. */
export function normalizeNpcPersonalityProfile(value: unknown, expectedNpcId?: string) {
  if (!isRecord(value) || Object.keys(value).some((key) => !ALLOWED_PROFILE_KEYS.has(key))) return null;
  if (value.version !== NPC_PERSONALITY_VERSION || typeof value.npc_id !== "string" ||
      !NPC_ID_PATTERN.test(value.npc_id)) return null;
  if (expectedNpcId && value.npc_id !== expectedNpcId) return null;
  if (!NPC_PERSONALITY_ENUMS.status.includes(value.status)) return null;
  if (!NPC_PERSONALITY_ENUMS.confidence.includes(value.confidence)) return null;
  if (!NPC_PERSONALITY_ENUMS.deception_tendency.includes(value.deception_tendency)) return null;
  if (!NPC_PERSONALITY_ENUMS.empathy_scope.includes(value.empathy_scope)) return null;
  if (!Number.isInteger(value.revision) || value.revision < 1 || value.revision > 999) return null;

  const temperament = enumList(value.temperament, NPC_PERSONALITY_ENUMS.temperament, 4);
  const moralStyle = enumList(value.moral_style, NPC_PERSONALITY_ENUMS.moral_style, 3);
  const socialStrategy = enumList(value.social_strategy, NPC_PERSONALITY_ENUMS.social_strategy, 4);
  const conflictResponse = enumList(value.conflict_response, NPC_PERSONALITY_ENUMS.conflict_response, 3);
  const primaryDrive = shortText(value.primary_drive, 120);
  const secondaryDrive = shortText(value.secondary_drive, 120, true);
  const fears = textList(value.fears, 3, 90);
  const vulnerabilities = textList(value.vulnerabilities, 3, 90);
  const boundaries = textList(value.boundaries, 4, 100);

  if (!temperament || !moralStyle || !socialStrategy || !conflictResponse ||
      !primaryDrive || secondaryDrive === null || !fears || !vulnerabilities || !boundaries) return null;

  if (!isRecord(value.voice) || Object.keys(value.voice).some((key) => !ALLOWED_VOICE_KEYS.has(key))) return null;
  const voiceRegister = shortText(value.voice.register, 48);
  const voiceRhythm = shortText(value.voice.rhythm, 48);
  if (!voiceRegister || !voiceRhythm) return null;

  if (!isRecord(value.evidence) || Object.keys(value.evidence).some((key) => !ALLOWED_EVIDENCE_KEYS.has(key))) return null;
  const observed = textList(value.evidence.observed, 4, 160);
  const inferred = textList(value.evidence.inferred, 4, 160);
  const unknown = textList(value.evidence.unknown, 4, 120);
  if (!observed || !inferred || !unknown) return null;

  const normalized = {
    version: NPC_PERSONALITY_VERSION,
    npc_id: value.npc_id,
    status: value.status,
    temperament,
    moral_style: moralStyle,
    social_strategy: socialStrategy,
    conflict_response: conflictResponse,
    deception_tendency: value.deception_tendency,
    empathy_scope: value.empathy_scope,
    primary_drive: primaryDrive,
    secondary_drive: secondaryDrive,
    fears,
    vulnerabilities,
    boundaries,
    voice: { register: voiceRegister, rhythm: voiceRhythm },
    confidence: value.confidence,
    evidence: { observed, inferred, unknown },
    revision: value.revision,
  };
  if (JSON.stringify(normalized).length > 1_400) return null;
  return normalized;
}

export function getNpcPersonalityProfile(npc: unknown) {
  if (!isRecord(npc)) return null;
  const profile = isRecord(npc.profile) ? npc.profile : {};
  const memoryProfile = isRecord(profile.memory_profile) ? profile.memory_profile : {};
  const directMemoryProfile = isRecord(npc.memory_profile) ? npc.memory_profile : {};
  const candidate = npc.personality_profile_v1 ??
    memoryProfile.personality_profile_v1 ??
    directMemoryProfile.personality_profile_v1;
  const npcId = typeof npc.npc_id === "string" ? npc.npc_id :
    typeof npc.id === "string" && NPC_ID_PATTERN.test(npc.id) ? npc.id :
    typeof npc.key === "string" && NPC_ID_PATTERN.test(npc.key) ? npc.key : undefined;
  return normalizeNpcPersonalityProfile(candidate, npcId);
}

/** A named, consequential NPC gets one profile; anonymous crowd members do not. */
export function shouldCreateNpcPersonalityProfile(npc: unknown) {
  if (!isRecord(npc)) return false;
  const name = shortText(npc.name, 80);
  const npcId = typeof npc.npc_id === "string" ? npc.npc_id :
    typeof npc.id === "string" && NPC_ID_PATTERN.test(npc.id) ? npc.id :
    typeof npc.key === "string" && NPC_ID_PATTERN.test(npc.key) ? npc.key : "";
  if (!name || !NPC_ID_PATTERN.test(npcId) || getNpcPersonalityProfile(npc)) return false;

  const profile = isRecord(npc.profile) ? npc.profile : {};
  const memoryProfile = isRecord(profile.memory_profile) ? profile.memory_profile : {};
  const current = isRecord(npc.current_state) ? npc.current_state : {};
  const facts = Array.isArray(current.facts) ? current.facts : Array.isArray(npc.facts) ? npc.facts : [];
  const quotes = Array.isArray(profile.quotes) ? profile.quotes : Array.isArray(npc.quotes) ? npc.quotes : [];
  const role = shortText(npc.role ?? memoryProfile.role ?? memoryProfile.occupation, 100);
  const present = current.in_scene === true || npc.in_scene === true || npc.is_present === true || npc.present === true;
  const hostile = npc.hostileToParty === true || npc.hostile_to_party === true || npc.isMonster === true || npc.is_monster === true;
  const explicitlyImportant = ["important", "recurring", "major", "critical"].includes(
    String(npc.importance ?? npc.story_role ?? "").toLowerCase(),
  );
  // Do not create persistent profiles for anonymous crowd placeholders, but do create
  // one for a named present character even when no author supplied personality/facts.
  const genericCrowdLabel = /^(bir|isimsiz|rastgele)\s+(nöbetçi|muhafız|asker|yolcu|köylü|kişi|adam|kadın|kalabalık)\b/iu.test(name);
  return explicitlyImportant || hostile || (present && !genericCrowdLabel);
}

/** Small, evidence-bounded input for a one-time profile draft. */
export function buildNpcPersonalityDraftInput(npc: unknown, sceneContext = "") {
  if (!shouldCreateNpcPersonalityProfile(npc) || !isRecord(npc)) return null;
  const profile = isRecord(npc.profile) ? npc.profile : {};
  const memoryProfile = isRecord(profile.memory_profile) ? profile.memory_profile : {};
  const current = isRecord(npc.current_state) ? npc.current_state : {};
  const facts = Array.isArray(current.facts) ? current.facts : Array.isArray(npc.facts) ? npc.facts : [];
  const quotes = Array.isArray(profile.quotes) ? profile.quotes : Array.isArray(npc.quotes) ? npc.quotes : [];
  const cleanItems = (items: unknown[], max: number, length: number) =>
    items.slice(0, max).map((item) => typeof item === "string" ? item :
      isRecord(item) ? item.text ?? item.fact ?? item.summary ?? "" : "")
      .map((item) => shortText(item, length)).filter(Boolean);

  return {
    npc_id: npc.npc_id ?? npc.id ?? npc.key,
    name: shortText(npc.name, 80),
    identity: {
      role: shortText(npc.role ?? memoryProfile.role ?? memoryProfile.occupation, 100, true) ?? "",
      appearance: shortText(npc.appearance ?? memoryProfile.appearance, 180, true) ?? "",
      established_personality: shortText(npc.personality ?? memoryProfile.personality, 120, true) ?? "",
    },
    scene_context: shortText(sceneContext, 600, true) ?? "",
    observed_facts: cleanItems(facts, 4, 120),
    verified_quotes: cleanItems(quotes, 3, 120),
    instruction: "Verilen kimlik, rol ve sahne bağlamına dayanarak oynanabilir, tutarlı bir başlangıç kişiliği tasarla. Motivasyon, hedef, korku, zaaf, sosyal yaklaşım ve konuşma tarzı mutlaka belirle; bilinmeyen psikolojik boyutları makul yaratıcı çıkarımla doldur. Bu çıkarımları kalıcı başlangıç profili olarak koru ve her tur değiştirme. Yeni tarihsel olay, gizli sır veya dünya kanonu gerçeği uydurma; gözlem ile yaratıcı çıkarımı evidence alanında ayır.",
  };
}

/** Compact profile projection; evidence notes stay server-side and are not repeated. */
export function projectNpcPersonalityForPlanner(value: unknown, expectedNpcId?: string) {
  const profile = normalizeNpcPersonalityProfile(value, expectedNpcId);
  if (!profile) return null;
  return {
    status: profile.status,
    confidence: profile.confidence,
    temperament: profile.temperament,
    moral_style: profile.moral_style,
    social_strategy: profile.social_strategy,
    conflict_response: profile.conflict_response,
    deception_tendency: profile.deception_tendency,
    empathy_scope: profile.empathy_scope,
    primary_drive: profile.primary_drive,
    secondary_drive: profile.secondary_drive,
    fears: profile.fears,
    vulnerabilities: profile.vulnerabilities,
    boundaries: profile.boundaries,
    voice: profile.voice,
  };
}

/** Keep stable private psychology out of the player-facing GM_CONTEXT bundle. */
export function projectNpcPublicMemoryRecord(value: unknown) {
  if (!isRecord(value)) return value;
  const stripProfile = (record: Record<string, any>) => {
    const projected = { ...record };
    delete projected.personality_profile_v1;
    return projected;
  };
  const projected = stripProfile(value);
  if (isRecord(projected.memory_profile)) {
    projected.memory_profile = stripProfile(projected.memory_profile);
  }
  if (isRecord(projected.profile)) {
    const profile = stripProfile(projected.profile);
    if (isRecord(profile.memory_profile)) {
      profile.memory_profile = stripProfile(profile.memory_profile);
    }
    projected.profile = profile;
  }
  return projected;
}


/**
 * Gemini structured-output schema for the initial provisional NPC profile.
 * The canonical validator remains authoritative for constraints unsupported
 * by the provider's structured-output schema.
 */
export function buildNpcPersonalityGenerationSchema() {
  const stringEnum = (values: readonly string[]) => ({
    type: "string",
    enum: [...values],
  });

  const textArray = (maxItems: number) => ({
    type: "array",
    maxItems,
    items: { type: "string" },
  });

  return {
    type: "object",
    properties: {
      version: { type: "integer", minimum: 1, maximum: 1 },
      npc_id: { type: "string" },
      status: { type: "string", enum: ["provisional"] },
      temperament: {
        type: "array",
        maxItems: 4,
        items: stringEnum(NPC_PERSONALITY_ENUMS.temperament),
      },
      moral_style: {
        type: "array",
        maxItems: 3,
        items: stringEnum(NPC_PERSONALITY_ENUMS.moral_style),
      },
      social_strategy: {
        type: "array",
        maxItems: 4,
        items: stringEnum(NPC_PERSONALITY_ENUMS.social_strategy),
      },
      conflict_response: {
        type: "array",
        maxItems: 3,
        items: stringEnum(NPC_PERSONALITY_ENUMS.conflict_response),
      },
      deception_tendency: stringEnum(NPC_PERSONALITY_ENUMS.deception_tendency),
      empathy_scope: stringEnum(NPC_PERSONALITY_ENUMS.empathy_scope),
      primary_drive: {
        type: "string",
        description: "Kanıtla desteklenen temel motivasyon; bilinmiyorsa unknown.",
      },
      secondary_drive: { type: "string" },
      fears: textArray(3),
      vulnerabilities: textArray(3),
      boundaries: textArray(4),
      voice: {
        type: "object",
        properties: {
          register: { type: "string" },
          rhythm: { type: "string" },
        },
        required: ["register", "rhythm"],
        additionalProperties: false,
      },
      confidence: stringEnum(NPC_PERSONALITY_ENUMS.confidence),
      evidence: {
        type: "object",
        properties: {
          observed: textArray(4),
          inferred: textArray(4),
          unknown: textArray(4),
        },
        required: ["observed", "inferred", "unknown"],
        additionalProperties: false,
      },
      revision: { type: "integer", minimum: 1, maximum: 1 },
    },
    required: [
      "version",
      "npc_id",
      "status",
      "temperament",
      "moral_style",
      "social_strategy",
      "conflict_response",
      "deception_tendency",
      "empathy_scope",
      "primary_drive",
      "secondary_drive",
      "fears",
      "vulnerabilities",
      "boundaries",
      "voice",
      "confidence",
      "evidence",
      "revision",
    ],
    additionalProperties: false,
  };
}