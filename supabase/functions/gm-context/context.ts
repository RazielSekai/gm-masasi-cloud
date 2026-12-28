import { projectNpcPublicMemoryRecord } from "../_shared/npc-personality.ts";
export const MAX_TOOL_CALLS = 6;
export const DEFAULT_BUDGET_CHARS = 8_500;
export const MAX_BUDGET_CHARS = 9_000;
export const MAX_BODY_BYTES = 24 * 1024;

export const TARGET_MODULES = [
  "scene",
  "npc",
  "quests",
  "clues",
  "decisions",
  "hooks",
  "relationships",
  "past_events",
  "combat",
  "inventory",
] as const;

export const DEFAULT_TARGET_MODULES = [
  "scene", "npc", "quests", "clues", "decisions", "hooks", "past_events", "combat",
] as const;

export const TOOL_REGISTRY = Object.freeze({
  get_npc_context_readonly: {
    rpc: "dnd_get_narrative_context_read_v1",
    readOnlyVerified: true,
    requiresMigration: "20261226193000_gm_context_narrative_readonly_rpc_v1",
    timeoutMs: 8_000,
    description: "Read-only NPC/session/relationship context; never updates active scene state.",
  },
  search_memory_archive: {
    rpc: "dnd_search_gm_memory_archive_v1",
    readOnlyVerified: true,
    timeoutMs: 8_000,
    description: "Searches active and archived structured GM-memory records.",
  },
  search_story_archive: {
    rpc: "dnd_search_gm_story_archive_v1",
    readOnlyVerified: true,
    timeoutMs: 10_000,
    description: "Searches historical journal and message text for this GM-authenticated room.",
  },
} as const);

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const ROOM_CODE_RE = /^[A-Z0-9][A-Z0-9_-]{2,31}$/;
const NPC_ID_RE = /^npc:[a-z0-9]+(?:-[a-z0-9]+)*$/;
const SEARCH_TOOL_NAMES = new Set(["search_memory_archive", "search_story_archive"]);

function isPlainObject(value: unknown): value is Record<string, unknown> {
  return !!value && typeof value === "object" && !Array.isArray(value) &&
    (Object.getPrototypeOf(value) === Object.prototype || Object.getPrototypeOf(value) === null);
}

function onlyKeys(value: Record<string, unknown>, allowed: string[]): boolean {
  return Object.keys(value).every((key) => allowed.includes(key));
}

function fail(message: string): never {
  throw new Error(message);
}

export type ContextRequest = {
  protocol: "GM_CONTEXT_V1";
  schema_version: 1;
  request_id: string;
  room_code: string;
  gm_key: string;
  query: string;
  npc_ids: string[];
  targets: string[];
  budget_chars: number;
  tool_calls: Array<{ name: string; arguments: Record<string, unknown> }>;
  explicit_tool_plan: boolean;
  /** Full player message; Runtime populates this from its attested envelope. */
  npc_address_query?: string;
};

export function validateContextRequest(
  input: unknown,
  requestIdFactory: () => string = () => crypto.randomUUID(),
): ContextRequest {
  if (!isPlainObject(input)) fail("Request body must be a JSON object.");
  const allowedTop = ["protocol", "schema_version", "request_id", "room_code", "gm_key", "query", "npc_address_query", "npc_ids", "targets", "budget_chars", "tool_calls"];
  if (!onlyKeys(input, allowedTop)) fail("Request contains unsupported top-level fields.");
  if (input.protocol !== "GM_CONTEXT_V1" || input.schema_version !== 1) fail("Unsupported context protocol or schema version.");

  const roomCode = typeof input.room_code === "string" ? input.room_code.trim().toUpperCase() : "";
  if (!ROOM_CODE_RE.test(roomCode)) fail("room_code format is invalid.");
  const gmKey = typeof input.gm_key === "string" ? input.gm_key.trim() : "";
  if (gmKey.length < 6 || gmKey.length > 512) fail("gm_key length is invalid.");

  const suppliedRequestId = input.request_id;
  const requestId = suppliedRequestId === undefined ? requestIdFactory() : suppliedRequestId;
  if (typeof requestId !== "string" || !UUID_RE.test(requestId)) fail("request_id must be a UUID.");

  const query = input.query === undefined ? "" : (typeof input.query === "string" ? input.query.trim() : fail("query must be a string."));
  if (query.length > 1_000) fail("query exceeds 1000 characters.");
  const npcAddressQuery = input.npc_address_query === undefined
    ? undefined
    : (typeof input.npc_address_query === "string" ? input.npc_address_query.trim() : fail("npc_address_query must be a string."));
  if (npcAddressQuery !== undefined && npcAddressQuery.length > 4_000) {
    fail("npc_address_query exceeds 4000 characters.");
  }

  const npcIds = input.npc_ids === undefined ? [] : input.npc_ids;
  if (!Array.isArray(npcIds) || npcIds.length > 8 || npcIds.some((id) => typeof id !== "string" || !NPC_ID_RE.test(id))) {
    fail("npc_ids must contain at most eight valid npc:<slug> identifiers.");
  }
  if (new Set(npcIds).size !== npcIds.length) fail("npc_ids must be unique.");

  const targets = input.targets === undefined ? [...DEFAULT_TARGET_MODULES] : input.targets;
  if (!Array.isArray(targets) || targets.length === 0 || targets.length > TARGET_MODULES.length ||
      targets.some((target) => typeof target !== "string" || !(TARGET_MODULES as readonly string[]).includes(target)) ||
      new Set(targets).size !== targets.length) {
    fail("targets contains an unsupported or duplicate context module.");
  }

  const budgetChars = input.budget_chars === undefined ? DEFAULT_BUDGET_CHARS : input.budget_chars;
  if (!Number.isInteger(budgetChars) || (budgetChars as number) < 3_000 || (budgetChars as number) > MAX_BUDGET_CHARS) {
    fail(`budget_chars must be an integer between 3000 and ${MAX_BUDGET_CHARS}.`);
  }

  const explicitToolPlan = input.tool_calls !== undefined;
  const rawToolCalls = input.tool_calls === undefined ? [] : input.tool_calls;
  if (!Array.isArray(rawToolCalls) || rawToolCalls.length > MAX_TOOL_CALLS - 1) {
    fail(`tool_calls may contain at most ${MAX_TOOL_CALLS - 1} additional calls.`);
  }
  const toolCalls = rawToolCalls.map((call, index) => {
    if (!isPlainObject(call) || !onlyKeys(call, ["name", "arguments"])) fail(`tool_calls[${index}] has an invalid shape.`);
    if (typeof call.name !== "string" || !Object.hasOwn(TOOL_REGISTRY, call.name)) fail(`tool_calls[${index}] names an unsupported tool.`);
    if (call.name === "get_gm_memory") fail("get_gm_memory is executed once by the gateway and cannot be requested again.");
    if (!isPlainObject(call.arguments)) fail(`tool_calls[${index}].arguments must be an object.`);
    validateToolArguments(call.name, call.arguments, query, npcIds);
    return { name: call.name, arguments: call.arguments };
  });

  return {
    protocol: "GM_CONTEXT_V1",
    schema_version: 1,
    request_id: requestId,
    room_code: roomCode,
    gm_key: gmKey,
    query,
    npc_ids: [...npcIds],
    targets: [...targets],
    budget_chars: budgetChars as number,
    tool_calls: toolCalls,
    explicit_tool_plan: explicitToolPlan,
    ...(npcAddressQuery !== undefined ? { npc_address_query: npcAddressQuery } : {}),
  };
}

export function validateToolArguments(name: string, args: Record<string, unknown>, fallbackQuery = "", fallbackNpcIds: string[] = []): void {
  if (name === "get_npc_context_readonly") {
    if (!onlyKeys(args, ["npc_ids"])) fail("get_npc_context_readonly received unsupported arguments.");
    const ids = args.npc_ids === undefined ? fallbackNpcIds : args.npc_ids;
    if (!Array.isArray(ids) || ids.length > 8 || ids.some((id) => typeof id !== "string" || !NPC_ID_RE.test(id))) {
      fail("get_npc_context_readonly requires at most eight valid NPC ids.");
    }
    if (new Set(ids).size !== ids.length) fail("NPC ids must be unique.");
    return;
  }
  if (SEARCH_TOOL_NAMES.has(name)) {
    if (!onlyKeys(args, ["query", "limit"])) fail(`${name} received unsupported arguments.`);
    const query = args.query === undefined ? fallbackQuery : args.query;
    if (typeof query !== "string" || query.trim().length < 3 || query.length > 1_000) fail(`${name} requires a query between 3 and 1000 characters.`);
    const max = name === "search_memory_archive" ? 5 : 8;
    const limit = args.limit === undefined ? (name === "search_memory_archive" ? 4 : 6) : args.limit;
    if (!Number.isInteger(limit) || (limit as number) < 1 || (limit as number) > max) fail(`${name} limit must be between 1 and ${max}.`);
    return;
  }
  fail("Tool is not registered.");
}

export function deriveSceneNpcIds(
  memory: unknown,
  explicitIds: string[] = [],
  query = "",
  allowDirectAddressResolution = false,
): string[] {
  if (!isPlainObject(memory) || !Array.isArray(memory.npcs)) return [...explicitIds];

  // Explicit ids keep their existing priority. Only requests that opt into
  // server-side name resolution may add further ids from this room's GM memory.
  const ids = [...explicitIds];
  if (!explicitIds.length) {
    for (const npc of memory.npcs) {
      if (!isPlainObject(npc)) continue;
      const idCandidates = [npc.key, npc.id, npc.npc_id].filter(
        (value): value is string => typeof value === "string" && NPC_ID_RE.test(value),
      );
      const id = idCandidates[0];
      const explicitlyPresent = npc.in_scene === true || npc.is_present === true || npc.present === true ||
        String(npc.scene_presence ?? "").toLowerCase() === "present";
      if (id && explicitlyPresent && !ids.includes(id)) ids.push(id);
      if (ids.length >= 8) break;
    }
  }

  if (!allowDirectAddressResolution || !query.trim() || ids.length >= 8) return ids.slice(0, 8);

  // Resolve only an NPC name already present in this room's authoritative
  // memory, and only when the signed/authenticated player message addresses it.
  // The caller never gets to supply an extra arbitrary NPC id through this path.
  const queryTokens = normalizeSearchText(query).split(/\s+/u).filter(Boolean);
  const directSpeechIntentTokens = new Set([
    "konus", "anlat", "soyle", "yanit", "dinle", "acikla",
    "seslen", "cagir", "hitap", "gel",
  ]);
  const isDirectSpeechAction = (tokens: string[], index: number): boolean => {
    const token = tokens[index];
    const next = tokens[index + 1] ?? "";
    if (token === "yardim") return ["et", "edin", "etsene"].includes(next);
    if (token === "cevap") return ["ver", "verin", "versene"].includes(next);
    return directSpeechIntentTokens.has(token);
  };
  const hasVocativePunctuation = /^\s*(?:hey\s+)?[\p{L}][\p{L}\p{M}'’-]*\s*[,!:]/iu.test(query);

  for (const npc of memory.npcs) {
    if (!isPlainObject(npc)) continue;
    const idCandidates = [npc.key, npc.id, npc.npc_id].filter(
      (value): value is string => typeof value === "string" && NPC_ID_RE.test(value),
    );
    const id = idCandidates[0];
    if (!id || ids.includes(id)) continue;
    const name = typeof npc.name === "string" ? normalizeSearchText(npc.name) : "";
    const nameTokens = name.split(/\s+/u).filter((token) => token.length >= 3);
    const nameIndexes = queryTokens
      .map((token, index) => nameTokens.includes(token) ? index : -1)
      .filter((index) => index >= 0);
    if (!nameIndexes.length) continue;
    const actionNearName = queryTokens.some((token, index) =>
      isDirectSpeechAction(queryTokens, index) && nameIndexes.some((nameIndex) => Math.abs(index - nameIndex) <= 2));
    const nameAtStart = nameTokens.includes(queryTokens[0]) ||
      (queryTokens[0] === "hey" && nameTokens.includes(queryTokens[1]));
    const explicitCallAtStart = nameAtStart && (
      hasVocativePunctuation ||
      queryTokens.length === 1 ||
      (queryTokens[0] === "hey" && queryTokens.length === 2) ||
      queryTokens.slice(queryTokens[0] === "hey" ? 2 : 1, queryTokens[0] === "hey" ? 4 : 3)
        .some((_token, offset) => isDirectSpeechAction(queryTokens, (queryTokens[0] === "hey" ? 2 : 1) + offset))
    );
    if (!actionNearName && !explicitCallAtStart) continue;
    ids.push(id);
    if (ids.length >= 8) break;
  }

  return ids;
}

export function buildAutomaticToolPlan(request: ContextRequest): Array<{ name: string; arguments: Record<string, unknown> }> {
  if (request.explicit_tool_plan) return request.tool_calls;
  const plan: Array<{ name: string; arguments: Record<string, unknown> }> = [];
  const target = new Set(request.targets);
  if (request.npc_ids.length && (target.has("npc") || target.has("relationships"))) {
    plan.push({ name: "get_npc_context_readonly", arguments: { npc_ids: request.npc_ids } });
  }
  if (request.query.length >= 3 && (target.has("past_events") || target.has("quests") || target.has("clues"))) {
    plan.push({ name: "search_memory_archive", arguments: { query: request.query, limit: 4 } });
  }
  if (request.query.length >= 3 && target.has("past_events")) {
    plan.push({ name: "search_story_archive", arguments: { query: request.query, limit: 6 } });
  }
  return plan;
}

export function normalizeSearchText(value: unknown): string {
  return String(value ?? "")
    .toLocaleLowerCase("tr-TR")
    .normalize("NFKD")
    .replace(/[\u0300-\u036f]/g, "")
    .replace(/ı/g, "i")
    .replace(/[^a-z0-9çğıöşü_-]+/gi, " ")
    .trim();
}

export function getRecordId(record: unknown, fallback = "unknown"): string {
  if (!isPlainObject(record)) return fallback;
  for (const key of ["id", "key", "npc_id", "quest_id", "clue_id", "decision_id", "event_key", "record_key", "name", "title"]) {
    const value = record[key];
    if (typeof value === "string" && value.trim()) return value.trim().slice(0, 160);
  }
  return fallback;
}

function recordText(record: unknown): string {
  try {
    return normalizeSearchText(JSON.stringify(record));
  } catch {
    return "";
  }
}

function isActiveRecord(record: unknown): boolean {
  if (!isPlainObject(record)) return false;
  const status = normalizeSearchText(record.status ?? record.state ?? record.phase);
  if (["active", "in progress", "in_progress", "open", "ongoing", "devam ediyor", "suruyor", "suruyor", "aktif"].includes(status)) return true;
  return record.active === true || record.resolved === false || record.completed === false;
}

export function scoreRecord(record: unknown, query: string, npcIds: string[], collection: string): number {
  if (!isPlainObject(record)) return 0;
  const normalizedQuery = normalizeSearchText(query);
  const id = normalizeSearchText(getRecordId(record, ""));
  const fullText = recordText(record);
  let score = 0;
  if (isActiveRecord(record)) score += collection === "open_threads" || collection === "quests" ? 12 : 6;
  if (record.pinned === true || record.priority === "critical" || record.priority === "high") score += 10;
  if (npcIds.some((npcId) => id === normalizeSearchText(npcId) || fullText.includes(normalizeSearchText(npcId)))) score += 100;
  if (normalizedQuery) {
    const name = normalizeSearchText(record.name ?? record.title ?? record.label ?? "");
    if (name && normalizedQuery.includes(name)) score += 35;
    if (name && name.includes(normalizedQuery)) score += 25;
    if (fullText.includes(normalizedQuery)) score += 20;
    const terms = normalizedQuery.split(/\s+/).filter((x) => x.length >= 3);
    score += terms.reduce((sum, term) => sum + (fullText.includes(term) ? 2 : 0), 0);
  }
  return score;
}

function selectCollection(
  memory: Record<string, unknown>,
  collection: string,
  enabled: boolean,
  query: string,
  npcIds: string[],
  maxItems: number,
  included: Array<Record<string, unknown>>,
  excluded: Array<Record<string, unknown>>,
): unknown[] {
  const raw = Array.isArray(memory[collection]) ? memory[collection] as unknown[] : [];
  if (!enabled) {
    for (const record of raw) excluded.push({ source_id: `gm_memory:${collection}:${getRecordId(record)}`, reason: "target_module_not_requested" });
    return [];
  }
  const ranked = raw.map((record, index) => ({ record, index, score: scoreRecord(record, query, npcIds, collection) }))
    .sort((a, b) => b.score - a.score || a.index - b.index);
  const chosen = ranked.slice(0, maxItems);
  for (const item of chosen) {
    const id = getRecordId(item.record, `index:${item.index}`);
    included.push({ source_id: `gm_memory:${collection}:${id}`, kind: collection, reason: item.score > 0 ? "deterministic_relevance_or_active_state" : "active_memory_baseline", score: item.score });
  }
  for (const item of ranked.slice(maxItems)) excluded.push({ source_id: `gm_memory:${collection}:${getRecordId(item.record, `index:${item.index}`)}`, reason: "collection_candidate_cap" });
  return chosen.map((x) => x.record);
}

function selectNarrativeNpcContext(raw: unknown, requestedIds: string[], included: Array<Record<string, unknown>>, warnings: string[]): Record<string, unknown> | null {
  if (!isPlainObject(raw)) return null;
  const all = Array.isArray(raw.npc_context) ? raw.npc_context : [];
  const requested = new Set(requestedIds);
  const selected = all.filter((npc) => isPlainObject(npc) && (requested.size === 0 || requested.has(String(npc.npc_id ?? ""))));
  for (const npc of selected) included.push({ source_id: `narrative_npc:${String((npc as Record<string, unknown>).npc_id ?? "unknown")}`, kind: "npc_context", reason: "explicit_npc_id" });
  if (requested.size && selected.length !== requested.size) warnings.push("narrative_context_partial: one or more requested NPC ids were not returned.");
  return {
    room_turn_no: raw.room_turn_no ?? null,
    session: isPlainObject(raw.session) ? raw.session : {},
    npc_context: selected,
    context_limits: isPlainObject(raw.context_limits) ? raw.context_limits : {},
  };
}

function compactArchiveRows(rows: unknown, type: "memory" | "story", included: Array<Record<string, unknown>>, excluded: Array<Record<string, unknown>>): unknown[] {
  if (!Array.isArray(rows)) return [];
  return rows.slice(0, type === "memory" ? 5 : 8).map((row, index) => {
    const item: Record<string, any> = isPlainObject(row) ? row : { record: row };
    const key = String(item.record_key ?? item.source_id ?? item.record?.id ?? item.record?.key ?? `index:${index}`);
    included.push({ source_id: `${type}_archive:${key}`, kind: `${type}_archive`, reason: "server_ranked_full_text_search", score: Number(item.score) || 0 });
    if (type === "memory") {
      return {
        collection: item.collection ?? null,
        record_key: item.record_key ?? key,
        record: item.collection === "npcs"
          ? projectNpcPublicMemoryRecord(item.record ?? null)
          : item.record ?? null,
        source_revision: item.source_revision ?? null,
        source_turn: item.source_turn ?? null,
        source: item.source ?? null,
        score: Number(item.score) || 0,
      };
    }
    return {
      source_type: item.source_type ?? null,
      record_key: item.record_key ?? key,
      source_turn: item.source_turn ?? null,
      occurred_at: item.occurred_at ?? null,
      record: item.record ?? null,
      snippet: typeof item.snippet === "string" ? item.snippet.slice(0, 1_600) : "",
      score: Number(item.score) || 0,
    };
  });
}

export type ToolPayloads = {
  gmMemory: Record<string, unknown>;
  npcContext?: unknown;
  memoryArchive?: unknown;
  storyArchive?: unknown;
};

export function buildContextBundle(request: ContextRequest, payloads: ToolPayloads) {
  const memoryResult = payloads.gmMemory;
  const memory = isPlainObject(memoryResult.gm_memory) ? memoryResult.gm_memory : null;
  if (!memory) fail("GM memory RPC returned an invalid shape.");

  const included: Array<Record<string, unknown>> = [];
  const excluded: Array<Record<string, unknown>> = [];
  const warnings: string[] = [];
  const target = new Set(request.targets);

  const core: Record<string, unknown> = {};
  // Fail closed: only these canonical, player-safe campaign fields are projected.
  // The A16.35 V4 memory normalizer has a fixed root contract; unknown extensions
  // must never be assumed safe to forward to an external model.
  const coreKeys = [
    "campaign",
    "scene",
    "game_time_seconds",
    "travel_days_elapsed",
    "combat_clock_round",
    "last_checkpoint_turn",
    "last_checkpoint_revision",
    "checkpoint",
    "combat",
  ];
  const collectionKeys = ["npcs", "quests", "clues", "decisions", "open_threads"];
  const privateKeys = new Set([
    "character_facts", "appearance", "backstory", "biography",
    "personal_history", "ideals", "bonds", "flaws",
  ]);
  const mechanicsKeys = new Set([
    "inventory", "inventory_events", "items", "currency",
    "currency_ledger", "economy", "gold",
  ]);
  const metadataKeys = new Set(["version", "revision"]);
  for (const key of coreKeys) {
    if (memory[key] === undefined) continue;
    const allowed = key === "combat" ? target.has("combat") : key === "scene" ? target.has("scene") : true;
    if (allowed) {
      core[key] = memory[key];
      included.push({
        source_id: `gm_memory:${key}`,
        kind: key,
        reason: key === "combat" ? "mechanical_state_authoritative_memory_combat" : "canonical_active_campaign_state",
      });
    } else {
      excluded.push({ source_id: `gm_memory:${key}`, reason: "target_module_not_requested" });
    }
  }
  if (memory.travel_days_elapsed !== undefined) {
    warnings.push("game_time_seconds_is_authoritative; travel_days_elapsed is context metadata and must not be added a second time.");
  }

  const collections: Record<string, unknown[]> = {
    npcs: selectCollection(memory, "npcs", target.has("npc"), request.query, request.npc_ids, 18, included, excluded).map(projectNpcPublicMemoryRecord),
    quests: selectCollection(memory, "quests", target.has("quests"), request.query, request.npc_ids, 20, included, excluded),
    clues: selectCollection(memory, "clues", target.has("clues"), request.query, request.npc_ids, 20, included, excluded),
    decisions: selectCollection(memory, "decisions", target.has("decisions"), request.query, request.npc_ids, 20, included, excluded),
    open_threads: selectCollection(memory, "open_threads", target.has("hooks"), request.query, request.npc_ids, 20, included, excluded),
  };

  const otherState: Record<string, unknown> = {};
  const knownKeys = new Set(["revision", "version", ...coreKeys, ...collectionKeys, ...mechanicsKeys, ...privateKeys]);
  for (const [key, value] of Object.entries(memory)) {
    if (knownKeys.has(key)) {
      if (mechanicsKeys.has(key) && value !== undefined && value !== null && value !== "" &&
          !(Array.isArray(value) && value.length === 0) && !(isPlainObject(value) && Object.keys(value).length === 0)) {
        excluded.push({ source_id: `gm_memory:${key}`, reason: "separate_inventory_currency_authority_not_projected" });
        warnings.push(`mechanics_state_excluded_from_context:${key}`);
      } else if (privateKeys.has(key)) {
        const hasContent = Array.isArray(value) ? value.length > 0 : isPlainObject(value) ? Object.keys(value).length > 0 : value !== null && value !== "";
        if (hasContent) {
          excluded.push({ source_id: `gm_memory:${key}`, reason: "v4_private_character_data_boundary" });
          warnings.push(`private_character_field_excluded:${key}`);
        }
      }
      continue;
    }
    if (metadataKeys.has(key)) continue;
    excluded.push({ source_id: `gm_memory:${key}`, reason: "unknown_memory_field_not_projected" });
    warnings.push(`unknown_memory_field_not_projected:${key}`);
  }

  const narrativeNpcContext = target.has("npc") || target.has("relationships")
    ? selectNarrativeNpcContext(payloads.npcContext, request.npc_ids, included, warnings)
    : null;
  if ((target.has("npc") || target.has("relationships")) && request.npc_ids.length > 0 && payloads.npcContext === undefined) {
    warnings.push("npc_private_context_not_loaded: apply migration 20261222200000_gm_context_readonly_v1; the mutating legacy dnd_get_narrative_context_v1 is intentionally not called.");
  }
  if (target.has("npc") && request.npc_ids.length === 0) {
    warnings.push("npc_private_context_not_requested: no explicit in-scene NPC ids were available; pass npc_ids to retrieve private agenda and knowledge references.");
  }
  if (target.has("relationships") && request.npc_ids.length === 0) {
    warnings.push("relationships_need_npc_ids: provide exact npc_ids to retrieve stored player/NPC relationship values.");
  }
  if (target.has("inventory")) {
    warnings.push("inventory_not_loaded: the existing dnd_get_gm_inventory_delta_v4 mutates inventory batch/cursor state; no safe read-only inventory snapshot RPC is registered yet.");
  }

  const memoryArchiveRows = target.has("past_events") || target.has("quests") || target.has("clues")
    ? compactArchiveRows((payloads.memoryArchive as any)?.records, "memory", included, excluded)
    : [];
  const storyArchiveRows = target.has("past_events")
    ? compactArchiveRows((payloads.storyArchive as any)?.records, "story", included, excluded)
    : [];

  const meta = {
    room_id: memoryResult.room_id ?? null,
    room_code: memoryResult.room_code ?? request.room_code,
    turn_no: Number(memoryResult.turn_no) || 0,
    memory_revision: Number(memoryResult.memory_revision ?? memory.revision) || 0,
  };
  included.unshift({ source_id: "dnd_rooms.gm_memory", kind: "active_memory", reason: "authoritative_gm_read_rpc" });

  const bundle = {
    protocol: "GM_CONTEXT_V1",
    schema_version: 1,
    request_id: request.request_id,
    room: meta,
    active_state: core,
    collections,
    other_state: otherState,
    narrative_context: narrativeNpcContext,
    retrieved: {
      memory_archive: memoryArchiveRows,
      story_archive: storyArchiveRows,
    },
    instructions: {
      current_state_authority: "dnd_rooms.gm_memory",
      combat_authority: "gm_memory.combat",
      epistemic_rule: "An NPC knows a fact only when its known_fact_refs or source evidence supports it. A mention, co-presence, or absence of a record is not proof of knowledge or unawareness.",
      time_rule: "game_time_seconds is the only authoritative game-time counter; do not add travel_days_elapsed again.",
      write_rule: "This bundle is read-only context. Do not mutate mechanics, inventory, economy, or canonical memory from tool output.",
    },
  };

  if (!target.has("combat") && memory.combat !== undefined) {
    // Report omission explicitly; combat remains the single authoritative memory field.
    excluded.push({ source_id: "gm_memory:combat", reason: "target_module_not_requested" });
  }

  return { bundle, included, excluded, warnings };
}

export function splitSerializedBundle(serialized: string, maxChars: number): string[] {
  const points = Array.from(serialized);
  const chunks: string[] = [];
  let current = "";
  for (const point of points) {
    if (current.length + point.length > maxChars && current.length) {
      chunks.push(current);
      current = "";
    }
    current += point;
  }
  if (current || chunks.length === 0) chunks.push(current);
  return chunks;
}

export async function sha256Hex(value: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return Array.from(new Uint8Array(digest)).map((x) => x.toString(16).padStart(2, "0")).join("");
}

export function countArchiveRecords(result: unknown): number {
  if (!isPlainObject(result) || !Array.isArray(result.records)) return 0;
  return result.records.length;
}

export function isPlainObjectExport(value: unknown): value is Record<string, unknown> {
  return isPlainObject(value);
}
