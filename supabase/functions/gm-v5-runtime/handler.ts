import {
  canonicalizeJcs,
  digestJcs,
  ownerRequestDigest,
  parseJsonStrict,
  rootRequestDigest,
  type OwnerDigestInput,
  type RootCommandDigestInput,
} from "../_shared/gm-v5-canonical.ts";
import {
  AttestationError,
  signRuntimeAttestation,
  type RuntimeAttestation,
} from "../_shared/gm-v5-attestation.ts";
import {
  NARRATIVE_BRIDGE_AUDIENCE,
  NARRATIVE_BRIDGE_CAPABILITIES,
  NARRATIVE_BRIDGE_COMMAND_TYPE,
  NARRATIVE_BRIDGE_POLICY_VERSION,
  NARRATIVE_BRIDGE_PROTOCOL,
  narrativeBridgeRequestDigest,
  narrativeBridgeScopeDigest,
} from "../_shared/gm-v5-narrative-bridge.ts";

type AnyRecord = Record<string, unknown>;
type Fetcher = typeof fetch;

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const ROOM_RE = /^[A-Z0-9][A-Z0-9_-]{2,31}$/;
const IDEM_RE = /^[A-Za-z0-9:._-]{8,180}$/;
const MAX_BODY_BYTES = 24 * 1024;
const AUTH_TIMEOUT_MS = 5_000;
const RPC_TIMEOUT_MS = 8_000;
const OWNER_TIMEOUT_MS = 12_000;
// The orchestrator may perform multiple bounded Gemini interactions and one durable V4 write.
// Keep the end-to-end Runtime wait below Supabase's 150s request idle limit.
export const NARRATIVE_TIMEOUT_MS = 120_000;
const AUDIENCE = "owner-api:combat";
const ISSUER = "gm-v5-runtime";
const POLICY_VERSION = "core-01a-v1";
const CAPABILITIES = ["combat.encounter.create", "combat.encounter.query"];
const EFFECT_CAPABILITIES = ["combat.encounter.query", "combat.effect.apply"];
const ATTACK_RECEIPT_CAPABILITIES = ["combat.attack.receipt.apply"];
const CLASS_FEATURE_RECEIPT_CAPABILITIES = ["combat.class_feature.receipt.apply"];
const SPELL_RECEIPT_CAPABILITIES = ["combat.spell.receipt.apply"];
const TURN_ADVANCE_CAPABILITIES = ["combat.encounter.query", "combat.turn.advance"];
const OPPORTUNITY_ATTACK_QUERY_CAPABILITIES = ["combat.encounter.query", "combat.opportunity_attacks.query"];
const OPPORTUNITY_ATTACK_RESOLVE_CAPABILITIES = ["combat.encounter.query", "combat.opportunity_attack.resolve"];
const SPELL_CAST_CAPABILITIES = ["combat.encounter.query", "combat.spell.cast"];

type RuntimeCommand = {
  protocol: "GM_GAME_COMMAND_V1";
  action: "execute" | "query_operation" | "query_active_encounter" | "resolve_initiative" | "apply_effects" | "cast_spell" | "cast_fireball" | "apply_attack_receipt" | "apply_class_feature_receipt" | "apply_spell_receipt" | "advance_turn" | "query_opportunity_attacks" | "resolve_opportunity_attack" | "narrative.turn" | "narrative.gm_turn";
  request_id: string;
  operation_id: string;
  idempotency_key?: string;
  command_type?: "encounter.create" | "combat.effect.apply" | "combat.spell.cast" | "combat.spell.fireball.cast" | "combat.attack.receipt.apply" | "combat.class_feature.receipt.apply" | "combat.spell.receipt.apply" | "combat.turn.advance" | "combat.opportunity_attacks.query" | "combat.opportunity_attack.resolve" | "narrative.turn" | "narrative.gm_turn";
  expected_revisions?: { combat: number | null };
  payload?: {
    npc_ids?: string[];
    npc_profiles?: Array<Record<string, unknown>>;
    user_message?: string;
    encounter_id?: string;
    expected_revision?: number;
    effects?: Array<Record<string, unknown>>;
    caster_member_id?: string;
    expected_character_revision?: number;
    expected_turn_revision?: number;
    spell_id?: string;
    slot_level?: number;
    components_validated?: boolean;
    attack_results?: Array<Record<string, unknown>>;
    s02_receipt_id?: string | null;
    save_target_member_id?: string;
    save_effect_id?: string;
    expected_target_state_revision?: number;
    expected_scene_revision?: number;
    save_target_actor_ids?: string[];
    area_origin_x?: number;
    area_origin_y?: number;
    area_direction?: string;
    origin_x?: number;
    origin_y?: number;
    receipt_id?: string;
    feature_key?: "second_wind" | "lay_on_hands" | "barbarian_rage";
    window_id?: string;
    decision?: "attack" | "pass";
  };
  room_auth: { room_code: string; gm_key?: string };
  trace_id?: string;
};

type Dependencies = {
  env?: (name: string) => string | undefined;
  fetch?: Fetcher;
  now?: () => number;
  randomUUID?: () => string;
};

class OwnerHttpError extends Error {
  readonly status: number;
  readonly payload: AnyRecord;

  constructor(status: number, payload: AnyRecord) {
    super("OWNER_HTTP_" + status);
    this.name = "OwnerHttpError";
    this.status = status;
    this.payload = payload;
  }
}

function isRecord(value: unknown): value is AnyRecord {
  return Boolean(value) && typeof value === "object" && !Array.isArray(value);
}

function onlyKeys(value: AnyRecord, allowed: string[]): boolean {
  return Object.keys(value).every((key) => allowed.includes(key));
}

function corsHeaders(origin: string | null): HeadersInit {
  const headers: Record<string, string> = {
    "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Access-Control-Max-Age": "600",
    "Vary": "Origin",
  };
  if (origin) headers["Access-Control-Allow-Origin"] = origin;
  return headers;
}

function withCors(response: Response, origin: string | null): Response {
  const headers = new Headers(response.headers);
  const additions = new Headers(corsHeaders(origin));
  additions.forEach((value, key) => headers.set(key, value));
  return new Response(response.body, {
    status: response.status,
    statusText: response.statusText,
    headers,
  });
}

function jsonResponse(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": "no-store",
    },
  });
}

function result(
  status: string,
  operationId: string | null,
  extra: AnyRecord = {},
): Response {
  return jsonResponse(status === "rejected" || status === "failure" ? 400 : 200, {
    protocol: "GM_GAME_RESULT_V1",
    status,
    operation_id: operationId,
    ...extra,
  });
}

function errorResponse(status: number, code: string): Response {
  return jsonResponse(status, {
    protocol: "GM_GAME_RESULT_V1",
    status: status >= 500 ? "failure" : "rejected",
    error_code: code,
    retry: {
      retryable: false,
      same_command_only: true,
      action: "do_not_retry",
      retry_after_ms: null,
    },
  });
}

async function readBody(request: Request): Promise<unknown> {
  if (!request.headers.get("content-type")?.toLowerCase().includes("application/json")) {
    throw new Error("JSON_REQUIRED");
  }
  const text = await request.text();
  if (new TextEncoder().encode(text).byteLength > MAX_BODY_BYTES) throw new Error("BODY_TOO_LARGE");
  return parseJsonStrict(text);
}

async function timedFetch(
  fetchImpl: Fetcher,
  url: string,
  init: RequestInit,
  timeoutMs: number,
): Promise<Response> {
  const controller = new AbortController();
  const upstream = init.signal;
  const abort = () => controller.abort(upstream?.reason);
  if (upstream) {
    if (upstream.aborted) abort();
    else upstream.addEventListener("abort", abort, { once: true });
  }
  const timer = setTimeout(() => controller.abort(new DOMException("Timed out", "TimeoutError")), timeoutMs);
  try {
    return await fetchImpl(url, { ...init, signal: controller.signal });
  } finally {
    clearTimeout(timer);
    upstream?.removeEventListener("abort", abort);
  }
}

function parseJsonText(text: string): unknown {
  try {
    return text ? JSON.parse(text) : null;
  } catch {
    throw new Error("UPSTREAM_INVALID_JSON");
  }
}

async function rpc(
  fetchImpl: Fetcher,
  url: string,
  apiKey: string,
  authorization: string | null,
  name: string,
  args: AnyRecord,
  timeoutMs = RPC_TIMEOUT_MS,
): Promise<unknown> {
  const response = await timedFetch(fetchImpl, url.replace(/\/+$/, "") + "/rest/v1/rpc/" + name, {
    method: "POST",
    headers: {
      apikey: apiKey,
      ...(authorization ? { Authorization: authorization } : {}),
      "Content-Type": "application/json",
      Accept: "application/json",
    },
    body: JSON.stringify(args),
    cache: "no-store",
  }, timeoutMs);
  const body = await response.text();
  if (!response.ok) throw new Error("RPC_" + name.toUpperCase() + "_" + response.status);
  return parseJsonText(body);
}

async function authenticateUser(
  fetchImpl: Fetcher,
  supabaseUrl: string,
  apiKey: string,
  authorization: string | null,
): Promise<{ userId: string; isAnonymous: boolean }> {
  if (!authorization || !/^Bearer\s+\S+$/i.test(authorization)) throw new Error("AUTH_REQUIRED");
  const response = await timedFetch(fetchImpl, supabaseUrl.replace(/\/+$/, "") + "/auth/v1/user", {
    method: "GET",
    headers: { apikey: apiKey, Authorization: authorization, Accept: "application/json" },
    cache: "no-store",
  }, AUTH_TIMEOUT_MS);
  if (!response.ok) throw new Error("AUTH_INVALID");
  const user = await response.json().catch(() => null);
  if (!isRecord(user) || typeof user.id !== "string" || !UUID_RE.test(user.id)) {
    throw new Error("AUTH_INVALID");
  }
  return { userId: user.id, isAnonymous: user.is_anonymous !== false };
}

function validateCommand(value: unknown): RuntimeCommand {
  if (!isRecord(value)) throw new Error("COMMAND_INVALID");
  const allowed = [
    "protocol", "action", "request_id", "operation_id", "idempotency_key",
    "command_type", "expected_revisions", "payload", "room_auth", "trace_id",
  ];
  if (!onlyKeys(value, allowed) || value.protocol !== "GM_GAME_COMMAND_V1") {
    throw new Error("COMMAND_PROTOCOL_INVALID");
  }
  if (value.action !== undefined && value.action !== "execute" &&
      value.action !== "query_operation" && value.action !== "query_active_encounter" &&
      value.action !== "resolve_initiative" && value.action !== "apply_effects" &&
      value.action !== "cast_spell" && value.action !== "cast_fireball" && value.action !== "apply_attack_receipt" && value.action !== "apply_class_feature_receipt" && value.action !== "apply_spell_receipt" && value.action !== "advance_turn" &&
      value.action !== "query_opportunity_attacks" && value.action !== "resolve_opportunity_attack" && value.action !== "narrative.turn" &&
      value.action !== "narrative.gm_turn") {
    throw new Error("COMMAND_ACTION_INVALID");
  }
  const action = (value.action ?? "execute") as RuntimeCommand["action"];
  if (typeof value.request_id !== "string" || !UUID_RE.test(value.request_id) ||
      typeof value.operation_id !== "string" || !UUID_RE.test(value.operation_id)) {
    throw new Error("COMMAND_ID_INVALID");
  }
  const normalizedRoomCode = isRecord(value.room_auth) && typeof value.room_auth.room_code === "string"
    ? value.room_auth.room_code.trim().toUpperCase()
    : "";
  if (!isRecord(value.room_auth) || !ROOM_RE.test(normalizedRoomCode)) {
    throw new Error("ROOM_AUTH_INVALID");
  }
  if (action === "narrative.turn" || action === "narrative.gm_turn") {
    const isGmTurn = action === "narrative.gm_turn";
    if (!onlyKeys(value.room_auth, isGmTurn ? ["room_code", "gm_key"] : ["room_code"]) ||
        (isGmTurn && (typeof value.room_auth.gm_key !== "string" ||
          value.room_auth.gm_key.length < 16 || value.room_auth.gm_key.length > 256)) ||
        typeof value.idempotency_key !== "string" || !IDEM_RE.test(value.idempotency_key) ||
        value.command_type !== action ||
        !isRecord(value.payload) || !onlyKeys(value.payload, ["user_message", "npc_ids"]) ||
        typeof value.payload.user_message !== "string" ||
        !value.payload.user_message.trim() || value.payload.user_message.length > 4_000) {
      throw new Error(isGmTurn ? "NARRATIVE_GM_TURN_COMMAND_INVALID" : "NARRATIVE_TURN_COMMAND_INVALID");
    }
    if (isGmTurn && value.request_id !== value.operation_id) {
      throw new Error("NARRATIVE_GM_TURN_OPERATION_ID_MISMATCH");
    }
    const npcIds = value.payload.npc_ids === undefined ? [] : value.payload.npc_ids;
    if (!Array.isArray(npcIds) || npcIds.length > 8 ||
        npcIds.some((id) => typeof id !== "string" || !/^npc:[a-z0-9]+(?:-[a-z0-9]+)*$/.test(id)) ||
        new Set(npcIds).size !== npcIds.length) {
      throw new Error("NARRATIVE_TURN_NPC_IDS_INVALID");
    }
  } else if (action === "cast_fireball") {
    if (!onlyKeys(value.room_auth, ["room_code", "gm_key"]) ||
        typeof value.room_auth.gm_key !== "string" ||
        value.room_auth.gm_key.length < 16 || value.room_auth.gm_key.length > 256 ||
        typeof value.idempotency_key !== "string" || !IDEM_RE.test(value.idempotency_key) ||
        value.command_type !== "combat.spell.fireball.cast" ||
        !isRecord(value.payload) || !onlyKeys(value.payload, ["slot_level","origin_x","origin_y"]) ||
        !Number.isInteger(value.payload.slot_level) || Number(value.payload.slot_level)<3 || Number(value.payload.slot_level)>9 ||
        !Number.isSafeInteger(value.payload.origin_x) || Number(value.payload.origin_x)<0 || Number(value.payload.origin_x)>59 ||
        !Number.isSafeInteger(value.payload.origin_y) || Number(value.payload.origin_y)<0 || Number(value.payload.origin_y)>43) {
      throw new Error("FIREBALL_CAST_COMMAND_INVALID");
    }
    if (value.request_id !== value.operation_id) {
      throw new Error("FIREBALL_CAST_OPERATION_ID_MISMATCH");
    }
  } else if (action === "cast_spell") {
    if (!onlyKeys(value.room_auth, ["room_code", "gm_key"]) ||
        typeof value.room_auth.gm_key !== "string" ||
        value.room_auth.gm_key.length < 16 || value.room_auth.gm_key.length > 256 ||
        typeof value.idempotency_key !== "string" || !IDEM_RE.test(value.idempotency_key) ||
        value.command_type !== "combat.spell.cast" ||
        !isRecord(value.expected_revisions) || !onlyKeys(value.expected_revisions, ["combat"]) ||
        !Number.isSafeInteger(value.expected_revisions.combat) || Number(value.expected_revisions.combat) < 1 ||
        !isRecord(value.payload) ||
        !onlyKeys(value.payload, ["encounter_id", "expected_revision", "caster_member_id",
          "expected_character_revision", "expected_turn_revision", "spell_id", "slot_level",
          "components_validated", "attack_results", "effects", "s02_receipt_id",
          "save_target_member_id", "save_effect_id", "expected_target_state_revision", "save_target_actor_ids", "expected_scene_revision", "area_origin_x", "area_origin_y", "area_direction"]) ||
        typeof value.payload.encounter_id !== "string" || !UUID_RE.test(value.payload.encounter_id) ||
        typeof value.payload.caster_member_id !== "string" || !UUID_RE.test(value.payload.caster_member_id) ||
        !Number.isSafeInteger(value.payload.expected_revision) || Number(value.payload.expected_revision) < 1 ||
        Number(value.expected_revisions.combat) !== Number(value.payload.expected_revision) ||
        !Number.isSafeInteger(value.payload.expected_character_revision) || Number(value.payload.expected_character_revision) < 1 ||
        !Number.isSafeInteger(value.payload.expected_turn_revision) || Number(value.payload.expected_turn_revision) < 1 ||
        typeof value.payload.spell_id !== "string" || !/^[a-z0-9]+(?:_[a-z0-9]+)*$/.test(value.payload.spell_id) ||
        !Number.isInteger(value.payload.slot_level) || Number(value.payload.slot_level) < 0 || Number(value.payload.slot_level) > 9 ||
        value.payload.components_validated !== true ||
        !Array.isArray(value.payload.attack_results) || value.payload.attack_results.length > 20 ||
        !Array.isArray(value.payload.effects) || value.payload.effects.length > 8 ||
        (value.payload.s02_receipt_id !== undefined && value.payload.s02_receipt_id !== null &&
          (typeof value.payload.s02_receipt_id !== "string" || !UUID_RE.test(value.payload.s02_receipt_id) ||
            value.payload.attack_results.length !== 0 || value.payload.effects.length !== 0))) {
      throw new Error("SPELL_CAST_COMMAND_INVALID");
    }
    const hasSaveTarget = value.payload.save_target_member_id !== undefined;
    const hasSaveEffect = value.payload.save_effect_id !== undefined;
    const hasTargetRevision = value.payload.expected_target_state_revision !== undefined;
    const hasAreaSaveTargets = value.payload.save_target_actor_ids !== undefined;
    if (hasAreaSaveTargets) {
      const hasAreaOriginX=value.payload.area_origin_x!==undefined;
      const hasAreaOriginY=value.payload.area_origin_y!==undefined;
      if (hasAreaOriginX!==hasAreaOriginY ||
          hasAreaOriginX && (!Number.isSafeInteger(value.payload.area_origin_x) || Number(value.payload.area_origin_x)<0 || Number(value.payload.area_origin_x)>59 ||
            !Number.isSafeInteger(value.payload.area_origin_y) || Number(value.payload.area_origin_y)<0 || Number(value.payload.area_origin_y)>43)) {
        throw new Error("SPELL_CAST_AREA_ORIGIN_INVALID");
      }
      const ids=value.payload.save_target_actor_ids;
      const burningHands=value.payload.spell_id==="burning_hands";
      const fireball=value.payload.spell_id==="fireball";
      const areaObjectIgnition=burningHands||fireball;
      const validActorId=(id: unknown)=>typeof id==="string" && id.length>=1 && id.length<=100 &&
        (UUID_RE.test(id) || /^npc:[a-z0-9][a-z0-9_-]{1,78}$/.test(id));
      if (!Array.isArray(ids) || ids.length>100 || (!areaObjectIgnition && ids.length<1) ||
          ids.some((id: unknown)=>!validActorId(id)) || new Set(ids).size!==ids.length) {
        throw new Error("SPELL_CAST_AREA_SAVE_TARGET_IDS_INVALID");
      }
      if (burningHands && (!hasAreaOriginX || !hasAreaOriginY ||
          !["north","north_east","east","south_east","south","south_west","west","north_west"].includes(String(value.payload.area_direction)) ||
          value.payload.save_effect_id!=="burning_hands_cone_dexterity_save_fire_damage")) {
        throw new Error("SPELL_CAST_BURNING_HANDS_CONE_INPUT_INVALID");
      }
      if (fireball && (!hasAreaOriginX || !hasAreaOriginY || ids.length!==0 ||
          value.payload.save_effect_id!=="fireball_creature_save_damage" ||
          value.payload.area_direction!==undefined)) {
        throw new Error("SPELL_CAST_FIREBALL_SPHERE_INPUT_INVALID");
      }
      if (!areaObjectIgnition && value.payload.area_direction!==undefined) {
        throw new Error("SPELL_CAST_AREA_CONE_DIRECTION_ORPHANED");
      }
      if (typeof value.payload.save_effect_id!=="string" ||
          !/^[a-z0-9_]{1,120}$/.test(value.payload.save_effect_id)) {
        throw new Error("SPELL_CAST_AREA_SAVE_EFFECT_ID_INVALID");
      }
      if (typeof value.payload.s02_receipt_id!=="string" || !UUID_RE.test(value.payload.s02_receipt_id)) {
        throw new Error("SPELL_CAST_AREA_RECEIPT_ID_INVALID");
      }
      if (!Number.isSafeInteger(value.payload.expected_scene_revision) ||
          Number(value.payload.expected_scene_revision)<1) {
        throw new Error("SPELL_CAST_AREA_SCENE_REVISION_INVALID");
      }
      if (hasSaveTarget || hasTargetRevision) {
        throw new Error("SPELL_CAST_AREA_TARGET_MODES_CONFLICT");
      }
      if (value.payload.attack_results.length!==0 || value.payload.effects.length!==0) {
        throw new Error("SPELL_CAST_AREA_LEGACY_EFFECTS_CONFLICT");
      }
    } else if (value.payload.area_origin_x!==undefined || value.payload.area_origin_y!==undefined ||
      value.payload.area_direction!==undefined) {
      throw new Error("SPELL_CAST_AREA_ORIGIN_ORPHANED");
    } else if (hasSaveTarget) {
      if (typeof value.payload.save_target_member_id !== "string" ||
          !UUID_RE.test(value.payload.save_target_member_id) ||
          typeof value.payload.save_effect_id !== "string" ||
          !/^[a-z0-9_]{1,120}$/.test(value.payload.save_effect_id) ||
          !Number.isSafeInteger(value.payload.expected_target_state_revision) ||
          Number(value.payload.expected_target_state_revision) < 1 ||
          typeof value.payload.s02_receipt_id !== "string" ||
          !UUID_RE.test(value.payload.s02_receipt_id) ||
          value.payload.attack_results.length !== 0 ||
          value.payload.effects.length !== 0) {
        throw new Error("SPELL_CAST_SAVE_TARGET_INVALID");
      }
    } else if (hasSaveEffect || hasTargetRevision || value.payload.expected_scene_revision !== undefined) {
      throw new Error("SPELL_CAST_SAVE_TARGET_FIELDS_ORPHANED");
    }
    for (const raw of value.payload.attack_results) {
      if (!isRecord(raw) || !onlyKeys(raw, ["effect_id", "attack_instance_id", "target_actor_id", "natural", "total"]) ||
          typeof raw.effect_id !== "string" || !/^[a-z0-9_]{1,120}$/.test(raw.effect_id) ||
          typeof raw.attack_instance_id !== "string" || !new RegExp("^" + raw.effect_id + ":attack:[1-9][0-9]*$").test(raw.attack_instance_id) ||
          typeof raw.target_actor_id !== "string" || raw.target_actor_id.length < 1 || raw.target_actor_id.length > 100 ||
          !Number.isInteger(raw.natural) || Number(raw.natural) < 1 || Number(raw.natural) > 20 ||
          !Number.isInteger(raw.total) || Number(raw.total) < 0 || Number(raw.total) > 10000) {
        throw new Error("SPELL_CAST_ATTACK_RESULT_INVALID");
      }
    }
    const damageTypes = new Set(["acid", "bludgeoning", "cold", "fire", "force", "lightning",
      "necrotic", "piercing", "poison", "psychic", "radiant", "slashing", "thunder"]);
    for (const raw of value.payload.effects) {
      if (!isRecord(raw) || !onlyKeys(raw, ["effect_id", "target_actor_id", "amount", "damage_type", "attack_instance_id"]) ||
          typeof raw.effect_id !== "string" || !/^[a-z0-9_]{1,120}$/.test(raw.effect_id) ||
          typeof raw.target_actor_id !== "string" || raw.target_actor_id.length < 1 || raw.target_actor_id.length > 100 ||
          !Number.isSafeInteger(raw.amount) || Number(raw.amount) < 0 || Number(raw.amount) > 99999 ||
          typeof raw.damage_type !== "string" || !damageTypes.has(raw.damage_type.toLowerCase()) ||
          (raw.attack_instance_id !== undefined &&
            (typeof raw.attack_instance_id !== "string" || !/^[a-z0-9_]+:attack:[1-9][0-9]*$/.test(raw.attack_instance_id)))) {
        throw new Error("SPELL_CAST_EFFECT_DRAFT_INVALID");
      }
    }
  } else if (action === "apply_attack_receipt") {
    if (!onlyKeys(value.room_auth, ["room_code"]) ||
        typeof value.idempotency_key !== "string" || !IDEM_RE.test(value.idempotency_key) ||
        value.command_type !== "combat.attack.receipt.apply" ||
        !isRecord(value.expected_revisions) || !onlyKeys(value.expected_revisions, ["combat"]) ||
        !Number.isSafeInteger(value.expected_revisions.combat) || Number(value.expected_revisions.combat) < 1 ||
        !isRecord(value.payload) ||
        !onlyKeys(value.payload, ["encounter_id", "expected_revision", "receipt_id"]) ||
        typeof value.payload.encounter_id !== "string" || !UUID_RE.test(value.payload.encounter_id) ||
        typeof value.payload.receipt_id !== "string" || !UUID_RE.test(value.payload.receipt_id) ||
        !Number.isSafeInteger(value.payload.expected_revision) ||
        Number(value.payload.expected_revision) !== Number(value.expected_revisions.combat)) {
      throw new Error("COMBAT_ATTACK_RECEIPT_COMMAND_INVALID");
    }
  } else if (action === "apply_class_feature_receipt") {
    if (!onlyKeys(value.room_auth, ["room_code"]) ||
        typeof value.idempotency_key !== "string" || !IDEM_RE.test(value.idempotency_key) ||
        value.command_type !== "combat.class_feature.receipt.apply" ||
        !isRecord(value.expected_revisions) || !onlyKeys(value.expected_revisions, ["combat"]) ||
        !Number.isSafeInteger(value.expected_revisions.combat) || Number(value.expected_revisions.combat) < 1 ||
        !isRecord(value.payload) ||
        !onlyKeys(value.payload, ["encounter_id", "expected_revision", "receipt_id", "feature_key"]) ||
        typeof value.payload.encounter_id !== "string" || !UUID_RE.test(value.payload.encounter_id) ||
        typeof value.payload.receipt_id !== "string" || !UUID_RE.test(value.payload.receipt_id) ||
        (value.payload.feature_key !== undefined && !["second_wind", "lay_on_hands", "barbarian_rage"].includes(String(value.payload.feature_key))) ||
        !Number.isSafeInteger(value.payload.expected_revision) ||
        Number(value.payload.expected_revision) !== Number(value.expected_revisions.combat)) {
      throw new Error("COMBAT_CLASS_FEATURE_RECEIPT_COMMAND_INVALID");
    }
  } else if (action === "apply_spell_receipt") {
    if (!onlyKeys(value.room_auth, ["room_code"]) ||
        typeof value.idempotency_key !== "string" || !IDEM_RE.test(value.idempotency_key) ||
        value.command_type !== "combat.spell.receipt.apply" ||
        !isRecord(value.expected_revisions) || !onlyKeys(value.expected_revisions, ["combat"]) ||
        !Number.isSafeInteger(value.expected_revisions.combat) || Number(value.expected_revisions.combat) < 1 ||
        !isRecord(value.payload) ||
        !onlyKeys(value.payload, ["encounter_id", "expected_revision", "expected_character_revision", "expected_turn_revision", "spell_id", "slot_level", "receipt_id"]) ||
        typeof value.payload.encounter_id !== "string" || !UUID_RE.test(value.payload.encounter_id) ||
        typeof value.payload.receipt_id !== "string" || !UUID_RE.test(value.payload.receipt_id) ||
        !Number.isSafeInteger(value.payload.expected_revision) ||
        Number(value.payload.expected_revision) !== Number(value.expected_revisions.combat) ||
        !Number.isSafeInteger(value.payload.expected_character_revision) || Number(value.payload.expected_character_revision) < 1 ||
        !Number.isSafeInteger(value.payload.expected_turn_revision) || Number(value.payload.expected_turn_revision) < 1 ||
        !["cure_wounds", "healing_word"].includes(String(value.payload.spell_id)) ||
        !Number.isInteger(value.payload.slot_level) || Number(value.payload.slot_level) < 1 || Number(value.payload.slot_level) > 9) {
      throw new Error("COMBAT_SPELL_RECEIPT_COMMAND_INVALID");
    }
  } else {
    if (!onlyKeys(value.room_auth, ["room_code", "gm_key"]) ||
        typeof value.room_auth.gm_key !== "string" ||
        value.room_auth.gm_key.length < 16 || value.room_auth.gm_key.length > 256) {
      throw new Error("ROOM_AUTH_INVALID");
    }
  }

  if (action === "execute") {
    if (typeof value.idempotency_key !== "string" || !IDEM_RE.test(value.idempotency_key) ||
        value.command_type !== "encounter.create" ||
        !isRecord(value.expected_revisions) ||
        !onlyKeys(value.expected_revisions, ["combat"]) ||
        value.expected_revisions.combat !== null ||
        !isRecord(value.payload) ||
        !onlyKeys(value.payload, ["npc_ids"]) ||
        !Array.isArray(value.payload.npc_ids) ||
        value.payload.npc_ids.length !== 0) {
      throw new Error("ENCOUNTER_CREATE_COMMAND_INVALID");
    }
  }
  if (action === "advance_turn") {
    if (typeof value.idempotency_key !== "string" || !IDEM_RE.test(value.idempotency_key) ||
        value.command_type !== "combat.turn.advance" ||
        !isRecord(value.expected_revisions) || !onlyKeys(value.expected_revisions, ["combat"]) ||
        !Number.isSafeInteger(value.expected_revisions.combat) || Number(value.expected_revisions.combat) < 1 ||
        !isRecord(value.payload) ||
        !onlyKeys(value.payload, ["encounter_id", "expected_revision"]) ||
        typeof value.payload.encounter_id !== "string" || !UUID_RE.test(value.payload.encounter_id) ||
        !Number.isSafeInteger(value.payload.expected_revision) ||
        Number(value.payload.expected_revision) !== Number(value.expected_revisions.combat)) {
      throw new Error("COMBAT_TURN_ADVANCE_COMMAND_INVALID");
    }
  }
  if (action === "query_opportunity_attacks") {
    if (value.command_type !== "combat.opportunity_attacks.query" ||
        !isRecord(value.payload) || !onlyKeys(value.payload, ["encounter_id"]) ||
        typeof value.payload.encounter_id !== "string" || !UUID_RE.test(value.payload.encounter_id)) {
      throw new Error("COMBAT_OPPORTUNITY_ATTACK_QUERY_COMMAND_INVALID");
    }
  }
  if (action === "resolve_opportunity_attack") {
    if (typeof value.idempotency_key !== "string" || !IDEM_RE.test(value.idempotency_key) ||
        value.command_type !== "combat.opportunity_attack.resolve" ||
        !isRecord(value.expected_revisions) || !onlyKeys(value.expected_revisions, ["combat"]) ||
        !Number.isSafeInteger(value.expected_revisions.combat) || Number(value.expected_revisions.combat) < 1 ||
        !isRecord(value.payload) ||
        !onlyKeys(value.payload, ["encounter_id", "expected_revision", "window_id", "decision"]) ||
        typeof value.payload.encounter_id !== "string" || !UUID_RE.test(value.payload.encounter_id) ||
        typeof value.payload.window_id !== "string" || !UUID_RE.test(value.payload.window_id) ||
        !Number.isSafeInteger(value.payload.expected_revision) ||
        Number(value.payload.expected_revision) !== Number(value.expected_revisions.combat) ||
        (value.payload.decision !== "attack" && value.payload.decision !== "pass")) {
      throw new Error("COMBAT_OPPORTUNITY_ATTACK_RESOLVE_COMMAND_INVALID");
    }
  }
  if (action === "apply_effects") {
    if (typeof value.idempotency_key !== "string" || !IDEM_RE.test(value.idempotency_key) ||
        value.command_type !== "combat.effect.apply" ||
        !isRecord(value.expected_revisions) || !onlyKeys(value.expected_revisions, ["combat"]) ||
        !Number.isSafeInteger(value.expected_revisions.combat) || Number(value.expected_revisions.combat) < 1 ||
        !isRecord(value.payload) ||
        !onlyKeys(value.payload, ["encounter_id", "expected_revision", "effects"]) ||
        typeof value.payload.encounter_id !== "string" || !UUID_RE.test(value.payload.encounter_id) ||
        !Number.isSafeInteger(value.payload.expected_revision) ||
        Number(value.payload.expected_revision) !== Number(value.expected_revisions.combat) ||
        !Array.isArray(value.payload.effects) || value.payload.effects.length < 1 ||
        value.payload.effects.length > 8) {
      throw new Error("COMBAT_EFFECT_APPLY_COMMAND_INVALID");
    }
    const allowedEffectKeys = [
      "type", "target_actor_id", "source_actor_id", "amount", "damage_type",
      "magical", "nonmagical_weapon", "condition_id", "missile_context",
    ];
    const damageTypes = new Set([
      "acid", "bludgeoning", "cold", "fire", "force", "lightning",
      "necrotic", "piercing", "poison", "psychic", "radiant", "slashing", "thunder",
    ]);
    for (const raw of value.payload.effects) {
      if (!isRecord(raw) || !onlyKeys(raw, allowedEffectKeys) ||
          !["damage", "healing", "temporary_hp", "condition_add", "condition_remove"].includes(String(raw.type)) ||
          typeof raw.target_actor_id !== "string" || raw.target_actor_id.length < 1 ||
          raw.target_actor_id.length > 100 ||
          (raw.source_actor_id !== undefined &&
            (typeof raw.source_actor_id !== "string" || raw.source_actor_id.length > 100))) {
        throw new Error("COMBAT_EFFECT_ENTRY_INVALID");
      }
      if (["damage", "healing", "temporary_hp"].includes(String(raw.type)) &&
          (!Number.isSafeInteger(raw.amount) || Number(raw.amount) < 0 || Number(raw.amount) > 99999)) {
        throw new Error("COMBAT_EFFECT_AMOUNT_INVALID");
      }
      if (raw.type === "damage" &&
          (typeof raw.damage_type !== "string" || !damageTypes.has(raw.damage_type.toLowerCase()) ||
           (raw.magical !== undefined && typeof raw.magical !== "boolean") ||
           (raw.nonmagical_weapon !== undefined && typeof raw.nonmagical_weapon !== "boolean"))) {
        throw new Error("COMBAT_DAMAGE_EFFECT_INVALID");
      }
      if (raw.missile_context !== undefined) {
        const missile = raw.missile_context;
        if (raw.type !== "damage" || typeof raw.source_actor_id !== "string" ||
            !isRecord(missile) ||
            !onlyKeys(missile, ["attack_kind", "missile_name", "missile_catchable", "weapon_name", "magical", "damage_dice_formula"]) ||
            missile.attack_kind !== "ranged_weapon" ||
            typeof missile.missile_name !== "string" || !missile.missile_name.trim() ||
            missile.missile_name.length > 100 ||
            (missile.missile_catchable !== undefined && typeof missile.missile_catchable !== "boolean") ||
            (missile.magical !== undefined && typeof missile.magical !== "boolean") ||
            (missile.weapon_name !== undefined &&
              (typeof missile.weapon_name !== "string" || missile.weapon_name.length > 100)) ||
            (missile.damage_dice_formula !== undefined &&
              (typeof missile.damage_dice_formula !== "string" ||
               !/^(?:[1-9]|10)d(?:4|6|8|10|12|20)$/i.test(missile.damage_dice_formula))) ||
            (missile.missile_catchable === true &&
              (typeof missile.damage_dice_formula !== "string" ||
               !/^(?:[1-9]|10)d(?:4|6|8|10|12|20)$/i.test(missile.damage_dice_formula)))) {
          throw new Error("COMBAT_DEFLECT_MISSILES_ATTACK_CONTEXT_INVALID");
        }
      }
      if ((raw.type === "condition_add" || raw.type === "condition_remove") &&
          (typeof raw.condition_id !== "string" || !/^[a-z0-9_ -]{1,60}$/i.test(raw.condition_id))) {
        throw new Error("COMBAT_CONDITION_EFFECT_INVALID");
      }
    }
  }
  if (action === "resolve_initiative") {
    if (typeof value.idempotency_key !== "string" || !IDEM_RE.test(value.idempotency_key) ||
        !isRecord(value.payload) || !onlyKeys(value.payload, ["npc_profiles"]) ||
        !Array.isArray(value.payload.npc_profiles) || value.payload.npc_profiles.length > 8) {
      throw new Error("INITIATIVE_RESOLVE_COMMAND_INVALID");
    }
    const seen = new Set<string>();
    for (const raw of value.payload.npc_profiles) {
      if (!isRecord(raw) || !onlyKeys(raw, ["actorId", "name", "entityKind", "statBlock"]) ||
          typeof raw.actorId !== "string" || !/^npc:[a-z0-9][a-z0-9_-]{1,78}$/.test(raw.actorId) ||
          seen.has(raw.actorId) || typeof raw.name !== "string" ||
          !["npc", "monster", "summon"].includes(String(raw.entityKind)) ||
          !isRecord(raw.statBlock)) {
        throw new Error("INITIATIVE_NPC_PROFILE_DRAFT_INVALID");
      }
      seen.add(raw.actorId);
    }
  }

  return {
    protocol: "GM_GAME_COMMAND_V1",
    action,
    request_id: value.request_id,
    operation_id: value.operation_id,
    ...(typeof value.idempotency_key === "string" ? { idempotency_key: value.idempotency_key } : {}),
    ...(value.command_type === "encounter.create" || value.command_type === "combat.effect.apply" ||
      value.command_type === "combat.attack.receipt.apply" || value.command_type === "combat.turn.advance" ||
      value.command_type === "combat.opportunity_attacks.query" || value.command_type === "combat.opportunity_attack.resolve" ||
      value.command_type === "narrative.turn" || value.command_type === "narrative.gm_turn"
      ? { command_type: value.command_type as "encounter.create" | "combat.effect.apply" | "combat.attack.receipt.apply" | "combat.turn.advance" | "combat.opportunity_attacks.query" | "combat.opportunity_attack.resolve" | "narrative.turn" | "narrative.gm_turn" } : {}),
    ...(isRecord(value.expected_revisions) ? { expected_revisions: value.expected_revisions as { combat: number | null } } : {}),
    ...(isRecord(value.payload) ? { payload: value.payload as RuntimeCommand["payload"] } : {}),
    room_auth: {
      room_code: normalizedRoomCode,
      ...(typeof value.room_auth.gm_key === "string" ? { gm_key: value.room_auth.gm_key } : {}),
    },
    ...(typeof value.trace_id === "string" ? { trace_id: value.trace_id.slice(0, 120) } : {}),
  };
}

function validateRoster(
  value: unknown,
  enforceEncounterPlayerLimit = true,
): { roomId: string; players: Array<{ id: string; displayName: string }> } {
  if (!isRecord(value) || typeof value.room_id !== "string" || !UUID_RE.test(value.room_id) ||
      !Array.isArray(value.players)) {
    throw new Error("GM_ROSTER_INVALID");
  }
  if (enforceEncounterPlayerLimit && (value.players.length < 1 || value.players.length > 8)) {
    throw new Error("PLAYER_ROSTER_LIMIT");
  }
  const seen = new Set<string>();
  const players = value.players.map((raw) => {
    if (!isRecord(raw) || typeof raw.id !== "string" || !UUID_RE.test(raw.id) ||
        typeof raw.display_name !== "string") throw new Error("GM_ROSTER_INVALID");
    if (seen.has(raw.id)) throw new Error("GM_ROSTER_DUPLICATE_PLAYER");
    seen.add(raw.id);
    return { id: raw.id, displayName: raw.display_name };
  });
  return { roomId: value.room_id, players };
}

function asRecord(value: unknown, code: string): AnyRecord {
  if (!isRecord(value)) throw new Error(code);
  return value;
}

async function readSigningKey(
  fetchImpl: Fetcher,
  supabaseUrl: string,
  serviceKey: string,
  env: (name: string) => string | undefined,
): Promise<{ algorithm: string; keyId: string; privateJwk: JsonWebKey }> {
  const algorithm = env("GM_V5_ATTESTATION_ALGORITHM") ?? "EdDSA";
  const keyId = env("GM_V5_RUNTIME_SIGNING_KEY_ID") ?? "gm-v5-runtime-ed25519-20261226";
  let rawJwk = env("GM_V5_RUNTIME_PRIVATE_JWK");
  if (algorithm !== "EdDSA" && algorithm !== "ES256") {
    throw new Error("ATTESTATION_ALGORITHM_UNSUPPORTED");
  }
  if (!rawJwk) {
    const vaultValue = await rpc(fetchImpl, supabaseUrl, serviceKey,
      null, "gm_v5_read_runtime_private_jwk_v1", {});
    if (typeof vaultValue !== "string" || !vaultValue) {
      throw new Error("ATTESTATION_SIGNING_SECRET_NOT_CONFIGURED");
    }
    rawJwk = vaultValue;
  }
  const parsed = parseJsonStrict(rawJwk);
  if (!isRecord(parsed) || typeof parsed.d !== "string") throw new Error("ATTESTATION_PRIVATE_KEY_INVALID");
  const privateJwk = parsed as JsonWebKey;
  const publicJwk = { ...parsed };
  delete publicJwk.d;
  publicJwk.key_ops = ["verify"];
  const key = asRecord(await rpc(fetchImpl, supabaseUrl, serviceKey,
    null, "gm_v5_get_runtime_verification_key_v1", { p_key_id: keyId }), "ATTESTATION_KEY_REGISTRY_INVALID");
  if (key.status !== "active" && key.status !== "overlap") throw new Error("ATTESTATION_KEY_NOT_ACTIVE");
  if (key.key_id !== keyId || key.algorithm !== algorithm || !isRecord(key.public_jwk) ||
      canonicalizeJcs(key.public_jwk) !== canonicalizeJcs(publicJwk)) {
    throw new Error("ATTESTATION_KEY_MISMATCH");
  }
  return { algorithm, keyId, privateJwk };
}

async function buildOwnerRequest(
  command: RuntimeCommand,
  userId: string,
  scope: { worldId: string; campaignId: string; roomId: string },
  ownerCommandId: string,
  now: () => number,
): Promise<{ request: OwnerDigestInput & { request_id: string; request_digest: string }; scopeDigest: string }> {
  const actorId = "gm:" + userId;
  const ownerIdempotencyKey = "combat:" + scope.roomId + ":" + command.operation_id;
  const scopeDigest = await digestJcs({
    scope_type: "room",
    world_id: scope.worldId,
    campaign_id: scope.campaignId,
    room_id: scope.roomId,
  });
  const authContext = {
    issuer: ISSUER,
    subject: "user:" + userId,
    capabilities: CAPABILITIES,
    policy_version: POLICY_VERSION,
    scope_digest: scopeDigest,
    audience: AUDIENCE,
  };

  const digestInput: OwnerDigestInput = {
    contract_version: "GM_OWNER_API_V1",
    command_id: ownerCommandId,
    operation_id: command.operation_id,
    source_engine: "runtime",
    target_engine: "combat",
    command_type: "combat.create_encounter",
    scope_type: "room",
    world_id: scope.worldId,
    campaign_id: scope.campaignId,
    room_id: scope.roomId,
    actor_id: actorId,
    event_id: null,
    consumer_id: null,
    idempotency_key: ownerIdempotencyKey,
    expected_revision: null,
    correlation_id: command.operation_id,
    causation_id: null,
    payload: { npc_ids: [] },
    authorization_context: authContext,
  };
  const requestDigest = await ownerRequestDigest(digestInput);
  return {
    scopeDigest,
    request: {
      ...digestInput,
      request_id: command.request_id,
      request_digest: requestDigest,
    },
  };
}

async function buildActiveEncounterQueryOwnerRequest(
  command: RuntimeCommand,
  userId: string,
  scope: { worldId: string; campaignId: string; roomId: string },
  ownerCommandId: string,
): Promise<{ request: OwnerDigestInput & { request_id: string; request_digest: string }; scopeDigest: string }> {
  const scopeDigest = await digestJcs({
    scope_type: "room",
    world_id: scope.worldId,
    campaign_id: scope.campaignId,
    room_id: scope.roomId,
  });
  const digestInput: OwnerDigestInput = {
    contract_version: "GM_OWNER_API_V1",
    command_id: ownerCommandId,
    operation_id: command.operation_id,
    source_engine: "runtime",
    target_engine: "combat",
    command_type: "combat.query_active_encounter",
    scope_type: "room",
    world_id: scope.worldId,
    campaign_id: scope.campaignId,
    room_id: scope.roomId,
    actor_id: "gm:" + userId,
    event_id: null,
    consumer_id: null,
    idempotency_key: "combat-query:" + scope.roomId + ":" + command.operation_id,
    expected_revision: null,
    correlation_id: command.operation_id,
    causation_id: null,
    payload: {},
    authorization_context: {
      issuer: ISSUER,
      subject: "user:" + userId,
      capabilities: CAPABILITIES,
      policy_version: POLICY_VERSION,
      scope_digest: scopeDigest,
      audience: AUDIENCE,
    },
  };
  const requestDigest = await ownerRequestDigest(digestInput);
  return {
    scopeDigest,
    request: {
      ...digestInput,
      request_id: command.request_id,
      request_digest: requestDigest,
    },
  };
}

async function buildInitiativeResolveOwnerRequest(
  command: RuntimeCommand,
  userId: string,
  scope: { worldId: string; campaignId: string; roomId: string },
): Promise<{ request: OwnerDigestInput & { request_id: string; request_digest: string }; scopeDigest: string }> {
  const scopeDigest = await digestJcs({
    scope_type: "room",
    world_id: scope.worldId,
    campaign_id: scope.campaignId,
    room_id: scope.roomId,
  });
  const digestInput: OwnerDigestInput = {
    contract_version: "GM_OWNER_API_V1",
    command_id: command.operation_id,
    operation_id: command.operation_id,
    source_engine: "runtime",
    target_engine: "combat",
    command_type: "combat.initiative.resolve",
    scope_type: "room",
    world_id: scope.worldId,
    campaign_id: scope.campaignId,
    room_id: scope.roomId,
    actor_id: "gm:" + userId,
    event_id: null,
    consumer_id: null,
    idempotency_key: "initiative:" + scope.roomId + ":" + command.operation_id,
    expected_revision: null,
    correlation_id: command.operation_id,
    causation_id: null,
    payload: { npc_profiles: command.payload?.npc_profiles ?? [] },
    authorization_context: {
      issuer: ISSUER,
      subject: "user:" + userId,
      capabilities: ["combat.encounter.create", "combat.encounter.query", "combat.initiative.resolve"],
      policy_version: POLICY_VERSION,
      scope_digest: scopeDigest,
      audience: AUDIENCE,
    },
  };
  const requestDigest = await ownerRequestDigest(digestInput);
  return {
    scopeDigest,
    request: { ...digestInput, request_id: command.request_id, request_digest: requestDigest },
  };
}

async function buildCombatEffectsOwnerRequest(
  command: RuntimeCommand,
  userId: string,
  scope: { worldId: string; campaignId: string; roomId: string },
): Promise<{ request: OwnerDigestInput & { request_id: string; request_digest: string }; scopeDigest: string }> {
  const scopeDigest = await digestJcs({
    scope_type: "room",
    world_id: scope.worldId,
    campaign_id: scope.campaignId,
    room_id: scope.roomId,
  });
  const payload = command.payload!;
  const digestInput: OwnerDigestInput = {
    contract_version: "GM_OWNER_API_V1",
    command_id: command.operation_id,
    operation_id: command.operation_id,
    source_engine: "runtime",
    target_engine: "combat",
    command_type: "combat.effect.apply",
    scope_type: "room",
    world_id: scope.worldId,
    campaign_id: scope.campaignId,
    room_id: scope.roomId,
    actor_id: "gm:" + userId,
    event_id: null,
    consumer_id: null,
    idempotency_key: command.idempotency_key!,
    expected_revision: null,
    correlation_id: command.operation_id,
    causation_id: null,
    payload: {
      encounter_id: payload.encounter_id!,
      expected_revision: payload.expected_revision!,
      effects: payload.effects!,
    },
    authorization_context: {
      issuer: ISSUER,
      subject: "user:" + userId,
      capabilities: EFFECT_CAPABILITIES,
      policy_version: POLICY_VERSION,
      scope_digest: scopeDigest,
      audience: AUDIENCE,
    },
  };
  const requestDigest = await ownerRequestDigest(digestInput);
  return {
    scopeDigest,
    request: { ...digestInput, request_id: command.request_id, request_digest: requestDigest },
  };
}

async function buildSpellCastOwnerRequest(
  command: RuntimeCommand,
  userId: string,
  scope: { worldId: string; campaignId: string; roomId: string },
): Promise<{ request: OwnerDigestInput & { request_id: string; request_digest: string }; scopeDigest: string }> {
  const scopeDigest = await digestJcs({
    scope_type: "room", world_id: scope.worldId, campaign_id: scope.campaignId, room_id: scope.roomId,
  });
  const payload = command.payload!;
  const digestInput: OwnerDigestInput = {
    contract_version: "GM_OWNER_API_V1",
    command_id: command.operation_id,
    operation_id: command.operation_id,
    source_engine: "runtime",
    target_engine: "combat",
    command_type: "combat.spell.cast",
    scope_type: "room",
    world_id: scope.worldId,
    campaign_id: scope.campaignId,
    room_id: scope.roomId,
    actor_id: "gm:" + userId,
    event_id: null,
    consumer_id: null,
    idempotency_key: command.idempotency_key!,
    expected_revision: null,
    correlation_id: command.operation_id,
    causation_id: null,
    payload: {
      encounter_id: payload.encounter_id!,
      expected_revision: payload.expected_revision!,
      caster_member_id: payload.caster_member_id!,
      expected_character_revision: payload.expected_character_revision!,
      expected_turn_revision: payload.expected_turn_revision!,
      spell_id: payload.spell_id!,
      slot_level: payload.slot_level!,
      components_validated: payload.components_validated!,
      attack_results: payload.attack_results!,
      effects: payload.effects!,
      s02_receipt_id: payload.s02_receipt_id ?? null,
      ...(payload.save_target_member_id !== undefined ? {
        save_target_member_id: payload.save_target_member_id,
        save_effect_id: payload.save_effect_id,
        expected_target_state_revision: payload.expected_target_state_revision,
      } : {}),
      ...(payload.save_target_actor_ids !== undefined ? {
        save_target_actor_ids: payload.save_target_actor_ids,
        save_effect_id: payload.save_effect_id,
        expected_scene_revision: payload.expected_scene_revision,
        ...(payload.area_origin_x !== undefined && payload.area_origin_y !== undefined ? {
          area_origin_x: payload.area_origin_x, area_origin_y: payload.area_origin_y,
        } : {}),
      } : {}),
    },
    authorization_context: {
      issuer: ISSUER,
      subject: "user:" + userId,
      capabilities: SPELL_CAST_CAPABILITIES,
      policy_version: POLICY_VERSION,
      scope_digest: scopeDigest,
      audience: AUDIENCE,
    },
  };
  const requestDigest = await ownerRequestDigest(digestInput);
  return { scopeDigest, request: { ...digestInput, request_id: command.request_id, request_digest: requestDigest } };
}

async function buildAttackReceiptOwnerRequest(
  command: RuntimeCommand,
  userId: string,
  memberId: string,
  scope: { worldId: string; campaignId: string; roomId: string },
): Promise<{ request: OwnerDigestInput & { request_id: string; request_digest: string }; scopeDigest: string }> {
  const scopeDigest = await digestJcs({
    scope_type: "room", world_id: scope.worldId,
    campaign_id: scope.campaignId, room_id: scope.roomId,
  });
  const payload = command.payload!;
  const digestInput: OwnerDigestInput = {
    contract_version: "GM_OWNER_API_V1",
    command_id: command.operation_id,
    operation_id: command.operation_id,
    source_engine: "runtime",
    target_engine: "combat",
    command_type: "combat.attack.receipt.apply",
    scope_type: "room",
    world_id: scope.worldId,
    campaign_id: scope.campaignId,
    room_id: scope.roomId,
    actor_id: "player:" + memberId,
    event_id: null,
    consumer_id: null,
    idempotency_key: command.idempotency_key!,
    expected_revision: null,
    correlation_id: command.operation_id,
    causation_id: null,
    payload: {
      encounter_id: payload.encounter_id!,
      expected_revision: payload.expected_revision!,
      receipt_id: payload.receipt_id!,
    },
    authorization_context: {
      issuer: ISSUER,
      subject: "user:" + userId,
      capabilities: ATTACK_RECEIPT_CAPABILITIES,
      policy_version: POLICY_VERSION,
      scope_digest: scopeDigest,
      audience: AUDIENCE,
    },
  };
  const requestDigest = await ownerRequestDigest(digestInput);
  return { scopeDigest, request: { ...digestInput, request_id: command.request_id, request_digest: requestDigest } };
}

async function buildClassFeatureReceiptOwnerRequest(
  command: RuntimeCommand,
  userId: string,
  memberId: string,
  scope: { worldId: string; campaignId: string; roomId: string },
): Promise<{ request: OwnerDigestInput & { request_id: string; request_digest: string }; scopeDigest: string }> {
  const scopeDigest = await digestJcs({
    scope_type: "room", world_id: scope.worldId,
    campaign_id: scope.campaignId, room_id: scope.roomId,
  });
  const payload = command.payload!;
  const digestInput: OwnerDigestInput = {
    contract_version: "GM_OWNER_API_V1",
    command_id: command.operation_id,
    operation_id: command.operation_id,
    source_engine: "runtime",
    target_engine: "combat",
    command_type: "combat.class_feature.receipt.apply",
    scope_type: "room",
    world_id: scope.worldId,
    campaign_id: scope.campaignId,
    room_id: scope.roomId,
    actor_id: "player:" + memberId,
    event_id: null,
    consumer_id: null,
    idempotency_key: command.idempotency_key!,
    expected_revision: null,
    correlation_id: command.operation_id,
    causation_id: null,
    payload: {
      encounter_id: payload.encounter_id!,
      expected_revision: payload.expected_revision!,
      receipt_id: payload.receipt_id!,
      ...(payload.feature_key ? { feature_key: payload.feature_key } : {}),
    },
    authorization_context: {
      issuer: ISSUER,
      subject: "user:" + userId,
      capabilities: CLASS_FEATURE_RECEIPT_CAPABILITIES,
      policy_version: POLICY_VERSION,
      scope_digest: scopeDigest,
      audience: AUDIENCE,
    },
  };
  const requestDigest = await ownerRequestDigest(digestInput);
  return { scopeDigest, request: { ...digestInput, request_id: command.request_id, request_digest: requestDigest } };
}

async function buildSpellReceiptOwnerRequest(
  command: RuntimeCommand,
  userId: string,
  memberId: string,
  gmUserId: string,
  scope: { worldId: string; campaignId: string; roomId: string },
): Promise<{ request: OwnerDigestInput & { request_id: string; request_digest: string }; scopeDigest: string }> {
  const scopeDigest = await digestJcs({
    scope_type: "room", world_id: scope.worldId,
    campaign_id: scope.campaignId, room_id: scope.roomId,
  });
  const payload = command.payload!;
  const digestInput: OwnerDigestInput = {
    contract_version: "GM_OWNER_API_V1",
    command_id: command.operation_id,
    operation_id: command.operation_id,
    source_engine: "runtime",
    target_engine: "combat",
    command_type: "combat.spell.receipt.apply",
    scope_type: "room",
    world_id: scope.worldId,
    campaign_id: scope.campaignId,
    room_id: scope.roomId,
    actor_id: "player:" + memberId,
    event_id: null,
    consumer_id: null,
    idempotency_key: command.idempotency_key!,
    expected_revision: null,
    correlation_id: command.operation_id,
    causation_id: null,
    payload: {
      encounter_id: payload.encounter_id!,
      expected_revision: payload.expected_revision!,
      expected_character_revision: payload.expected_character_revision!,
      expected_turn_revision: payload.expected_turn_revision!,
      caster_member_id: memberId,
      gm_user_id: gmUserId,
      spell_id: payload.spell_id!,
      slot_level: payload.slot_level!,
      receipt_id: payload.receipt_id!,
    },
    authorization_context: {
      issuer: ISSUER,
      subject: "user:" + userId,
      capabilities: SPELL_RECEIPT_CAPABILITIES,
      policy_version: POLICY_VERSION,
      scope_digest: scopeDigest,
      audience: AUDIENCE,
    },
  };
  const requestDigest = await ownerRequestDigest(digestInput);
  return { scopeDigest, request: { ...digestInput, request_id: command.request_id, request_digest: requestDigest } };
}

async function buildOpportunityAttackQueryOwnerRequest(
  command: RuntimeCommand,
  userId: string,
  scope: { worldId: string; campaignId: string; roomId: string },
  ownerCommandId: string,
): Promise<{ request: OwnerDigestInput & { request_id: string; request_digest: string }; scopeDigest: string }> {
  const scopeDigest=await digestJcs({
    scope_type:"room",world_id:scope.worldId,campaign_id:scope.campaignId,room_id:scope.roomId,
  });
  const digestInput:OwnerDigestInput={
    contract_version:"GM_OWNER_API_V1",
    command_id:ownerCommandId,
    operation_id:command.operation_id,
    source_engine:"runtime",
    target_engine:"combat",
    command_type:"combat.opportunity_attacks.query",
    scope_type:"room",
    world_id:scope.worldId,
    campaign_id:scope.campaignId,
    room_id:scope.roomId,
    actor_id:"gm:"+userId,
    event_id:null,consumer_id:null,
    idempotency_key:"oa-query:"+scope.roomId+":"+command.operation_id,
    expected_revision:null,correlation_id:command.operation_id,causation_id:null,
    payload:{encounter_id:command.payload!.encounter_id!},
    authorization_context:{
      issuer:ISSUER,subject:"user:"+userId,capabilities:OPPORTUNITY_ATTACK_QUERY_CAPABILITIES,
      policy_version:POLICY_VERSION,scope_digest:scopeDigest,audience:AUDIENCE,
    },
  };
  const requestDigest=await ownerRequestDigest(digestInput);
  return {scopeDigest,request:{...digestInput,request_id:command.request_id,request_digest:requestDigest}};
}

async function buildOpportunityAttackResolveOwnerRequest(
  command: RuntimeCommand,
  userId: string,
  scope: { worldId: string; campaignId: string; roomId: string },
): Promise<{ request: OwnerDigestInput & { request_id: string; request_digest: string }; scopeDigest: string }> {
  const scopeDigest=await digestJcs({
    scope_type:"room",world_id:scope.worldId,campaign_id:scope.campaignId,room_id:scope.roomId,
  });
  const payload=command.payload!;
  const digestInput:OwnerDigestInput={
    contract_version:"GM_OWNER_API_V1",
    command_id:command.operation_id,operation_id:command.operation_id,
    source_engine:"runtime",target_engine:"combat",
    command_type:"combat.opportunity_attack.resolve",scope_type:"room",
    world_id:scope.worldId,campaign_id:scope.campaignId,room_id:scope.roomId,
    actor_id:"gm:"+userId,event_id:null,consumer_id:null,
    idempotency_key:command.idempotency_key!,expected_revision:null,
    correlation_id:command.operation_id,causation_id:null,
    payload:{
      encounter_id:payload.encounter_id!,expected_revision:payload.expected_revision!,
      window_id:payload.window_id!,decision:payload.decision!,
    },
    authorization_context:{
      issuer:ISSUER,subject:"user:"+userId,capabilities:OPPORTUNITY_ATTACK_RESOLVE_CAPABILITIES,
      policy_version:POLICY_VERSION,scope_digest:scopeDigest,audience:AUDIENCE,
    },
  };
  const requestDigest=await ownerRequestDigest(digestInput);
  return {scopeDigest,request:{...digestInput,request_id:command.request_id,request_digest:requestDigest}};
}

async function buildTurnAdvanceOwnerRequest(
  command: RuntimeCommand,
  userId: string,
  scope: { worldId: string; campaignId: string; roomId: string },
): Promise<{ request: OwnerDigestInput & { request_id: string; request_digest: string }; scopeDigest: string }> {
  const scopeDigest=await digestJcs({
    scope_type:"room",world_id:scope.worldId,campaign_id:scope.campaignId,room_id:scope.roomId,
  });
  const payload=command.payload!;
  const digestInput:OwnerDigestInput={
    contract_version:"GM_OWNER_API_V1",
    command_id:command.operation_id,
    operation_id:command.operation_id,
    source_engine:"runtime",
    target_engine:"combat",
    command_type:"combat.turn.advance",
    scope_type:"room",
    world_id:scope.worldId,
    campaign_id:scope.campaignId,
    room_id:scope.roomId,
    actor_id:"gm:"+userId,
    event_id:null,
    consumer_id:null,
    idempotency_key:command.idempotency_key!,
    expected_revision:null,
    correlation_id:command.operation_id,
    causation_id:null,
    payload:{
      encounter_id:payload.encounter_id!,
      expected_revision:payload.expected_revision!,
    },
    authorization_context:{
      issuer:ISSUER,subject:"user:"+userId,
      capabilities:TURN_ADVANCE_CAPABILITIES,
      policy_version:POLICY_VERSION,scope_digest:scopeDigest,audience:AUDIENCE,
    },
  };
  const requestDigest=await ownerRequestDigest(digestInput);
  return {scopeDigest,request:{...digestInput,request_id:command.request_id,request_digest:requestDigest}};
}

async function signOwnerRequest(
  request: OwnerDigestInput & { request_id: string; request_digest: string },
  scopeDigest: string,
  signer: { algorithm: string; keyId: string; privateJwk: JsonWebKey },
  now: () => number,
): Promise<RuntimeAttestation> {
  return await signRuntimeAttestation({
    algorithm: signer.algorithm,
    keyId: signer.keyId,
    privateJwk: signer.privateJwk,
    issuer: request.authorization_context.issuer,
    subject: request.authorization_context.subject,
    audience: request.authorization_context.audience,
    policyVersion: request.authorization_context.policy_version,
    capabilities: request.authorization_context.capabilities,
    scopeDigest,
    commandId: request.command_id,
    operationId: request.operation_id,
    requestDigest: request.request_digest,
    actorId: request.actor_id,
    commandType: request.command_type,
    ttlSeconds: 60,
  }, { nowMs: now() });
}

function throwNarrativeOrchestratorFailure(response: Response, body: unknown): void {
  if (response.ok) return;
  const envelope = body !== null && typeof body === "object" && !Array.isArray(body)
    ? body as Record<string, unknown>
    : {};
  const nestedError = envelope.error !== null && typeof envelope.error === "object" && !Array.isArray(envelope.error)
    ? envelope.error as Record<string, unknown>
    : {};
  const candidate = nestedError.code ?? envelope.error_code ?? envelope.code;
  if (typeof candidate === "string" && /^[A-Za-z0-9_-]{1,80}$/.test(candidate)) {
    throw new Error("NARRATIVE_ORCHESTRATOR_" + candidate);
  }
  throw new Error("NARRATIVE_ORCHESTRATOR_HTTP_" + response.status);
}

async function callNarrativeOrchestrator(
  fetchImpl: Fetcher,
  supabaseUrl: string,
  serviceKey: string,
  request: AnyRecord,
  attestation: RuntimeAttestation,
): Promise<AnyRecord> {
  const response = await timedFetch(fetchImpl,
    supabaseUrl.replace(/\/+$/, "") + "/functions/v1/gm-orchestrator", {
      method: "POST",
      headers: {
        apikey: serviceKey,
        "Content-Type": "application/json",
        Accept: "application/json",
      },
      body: JSON.stringify({ ...request, attestation }),
      cache: "no-store",
    }, NARRATIVE_TIMEOUT_MS);
  const body = parseJsonText(await response.text());
  throwNarrativeOrchestratorFailure(response, body);
  return asRecord(body, "NARRATIVE_ORCHESTRATOR_RESULT_INVALID");
}

async function callGmNarrativeOrchestrator(
  fetchImpl: Fetcher,
  supabaseUrl: string,
  apiKey: string,
  authorization: string,
  request: AnyRecord,
): Promise<AnyRecord> {
  const response = await timedFetch(fetchImpl,
    supabaseUrl.replace(/\/+$/, "") + "/functions/v1/gm-orchestrator", {
      method: "POST",
      headers: {
        apikey: apiKey,
        Authorization: authorization,
        "Content-Type": "application/json",
        Accept: "application/json",
      },
      body: JSON.stringify(request),
      cache: "no-store",
    }, NARRATIVE_TIMEOUT_MS);
  const body = parseJsonText(await response.text());
  throwNarrativeOrchestratorFailure(response, body);
  return asRecord(body, "NARRATIVE_ORCHESTRATOR_RESULT_INVALID");
}

async function callOwner(
  fetchImpl: Fetcher,
  supabaseUrl: string,
  serviceKey: string,
  action: "execute" | "query_result" | "query_encounter" | "resolve_initiative" | "apply_effects" | "cast_spell" | "cast_fireball" | "apply_attack_receipt" | "apply_class_feature_receipt" | "apply_spell_receipt" | "advance_turn" | "query_opportunity_attacks" | "resolve_opportunity_attack",
  request: OwnerDigestInput & { request_id: string; request_digest: string },
  attestation: RuntimeAttestation,
): Promise<AnyRecord> {
  const response = await timedFetch(fetchImpl, supabaseUrl.replace(/\/+$/, "") + "/functions/v1/gm-v5-combat-owner", {
    method: "POST",
    headers: {
      apikey: serviceKey,
      "Content-Type": "application/json",
      Accept: "application/json",
    },
    body: JSON.stringify({ action, request, attestation }),
    cache: "no-store",
  }, OWNER_TIMEOUT_MS);
  const body = parseJsonText(await response.text());
  if (!response.ok) {
    throw new OwnerHttpError(
      response.status,
      isRecord(body) ? body : { status: "rejected", error_code: "OWNER_HTTP_" + response.status },
    );
  }
  return asRecord(body, "OWNER_RESULT_INVALID");
}

function rootResult(
  status: string,
  operationId: string,
  rootDigest: string,
  extra: AnyRecord = {},
): AnyRecord {
  return {
    protocol: "GM_GAME_RESULT_V1",
    status,
    operation_id: operationId,
    root_request_digest: rootDigest,
    ...extra,
  };
}

export function createHandler(deps: Dependencies = {}) {
  const env = deps.env ?? ((name: string) => Deno.env.get(name));
  const fetchImpl = deps.fetch ?? fetch;
  const now = deps.now ?? (() => Date.now());
  const randomUUID = deps.randomUUID ?? (() => crypto.randomUUID());
  const allowedOrigins = new Set(
    [
      "https://cdn.jsdelivr.net",
      "null",
      ...(env("GM_V5_RUNTIME_ALLOWED_ORIGINS") ?? "")
        .split(",")
        .map((value) => value.trim())
        .filter(Boolean),
    ],
  );

  const handleInternal = async function handleInternal(httpRequest: Request): Promise<Response> {
    if (httpRequest.method !== "POST") return errorResponse(405, "METHOD_NOT_ALLOWED");
    if (env("GM_V5_CORE_01A_ENABLED") === "false") {
      return errorResponse(403, "V5_FEATURE_DISABLED");
    }

    const supabaseUrl = (env("SUPABASE_URL") ?? "").replace(/\/+$/, "");
    const apiKey = env("SUPABASE_ANON_KEY") ?? env("SUPABASE_PUBLISHABLE_KEY") ?? "";
    const serviceKey = env("SUPABASE_SERVICE_ROLE_KEY") ?? "";
    if (!supabaseUrl || !apiKey || !serviceKey) return errorResponse(503, "RUNTIME_CONFIGURATION_MISSING");

    let diagnosticCommand: RuntimeCommand | null = null;
    try {
      const command = validateCommand(await readBody(httpRequest));
      diagnosticCommand = command;
      const authorization = httpRequest.headers.get("authorization");
      const { userId, isAnonymous } = await authenticateUser(fetchImpl, supabaseUrl, apiKey, authorization);

      if (command.action === "narrative.gm_turn") {
        if (isAnonymous) throw new Error("ANONYMOUS_USER_BLOCKED");
        if (env("GM_V5_NARRATIVE_BRIDGE_ENABLED") === "false") {
          return errorResponse(403, "NARRATIVE_BRIDGE_DISABLED");
        }
        const rosterData = await rpc(fetchImpl, supabaseUrl, apiKey,
          authorization ?? "", "dnd_get_gm_player_roster_v1", {
            p_room_code: command.room_auth.room_code,
            p_gm_key: command.room_auth.gm_key,
          });
        const roster = validateRoster(rosterData, false);
        if (roster.players.length < 1 || roster.players.length > 12) {
          throw new Error("GM_ROSTER_INVALID");
        }

        const narrative = await callGmNarrativeOrchestrator(
          fetchImpl, supabaseUrl, apiKey, authorization ?? "", {
            protocol: "GM_ORCHESTRATOR_V1",
            schema_version: 1,
            request_id: command.request_id,
            operation_id: command.operation_id,
            room_code: command.room_auth.room_code,
            gm_key: command.room_auth.gm_key,
            user_message: (command.payload?.user_message ?? "").trim(),
            npc_ids: command.payload?.npc_ids ?? [],
            budget_chars: 8_500,
            v5_gm_turn: true,
          },
        );
        if (isRecord(narrative.write_result) &&
            narrative.write_result.ok === true &&
            narrative.write_result.request_id !== command.operation_id) {
          return result("rejected", command.operation_id, {
            error_code: "NARRATIVE_GM_TURN_RECEIPT_ID_MISMATCH",
            request_id: command.request_id,
            orchestrator_result: {
              protocol: narrative.protocol ?? null,
              ok: narrative.ok ?? false,
              write_result: narrative.write_result,
            },
            retry: { retryable: false, same_command_only: true, action: "narrative.gm_turn", retry_after_ms: 0 },
          });
        }
        if (narrative.protocol !== "GM_ORCHESTRATOR_V1" ||
            narrative.ok !== true || typeof narrative.text !== "string" ||
            !narrative.text.trim() ||
            !isRecord(narrative.write_result) || narrative.write_result.ok !== true) {
          return result("rejected", command.operation_id, {
            error_code: "NARRATIVE_GM_TURN_NOT_COMMITTED",
            request_id: command.request_id,
            orchestrator_result: {
              protocol: narrative.protocol ?? null,
              ok: narrative.ok ?? false,
              error: narrative.error ?? null,
              write_result: narrative.write_result ?? null,
            },
            retry: { retryable: false, same_command_only: true, action: "narrative.gm_turn", retry_after_ms: 0 },
          });
        }
        return result("committed", command.operation_id, {
          request_id: command.request_id,
          room_id: roster.roomId,
          narrative: narrative.text,
          write_result: narrative.write_result,
          context: narrative.context ?? null,
          usage: narrative.usage ?? null,
          provider_state: narrative.provider_state ?? "stateless",
          retry: { retryable: false, same_command_only: true, action: "narrative.gm_turn", retry_after_ms: 0 },
        });
      }

      if (command.action === "narrative.turn") {
        if (env("GM_V5_NARRATIVE_BRIDGE_ENABLED") === "false") {
          return errorResponse(403, "NARRATIVE_BRIDGE_DISABLED");
        }
        const membership = asRecord(await rpc(fetchImpl, supabaseUrl, apiKey,
          authorization ?? "", "s02_get_runtime_membership_v1", {
            p_code: command.room_auth.room_code,
          }), "S02_RUNTIME_MEMBERSHIP_INVALID");
        if (membership.status === "not_a_room_member" ||
            typeof membership.room_id !== "string" || !UUID_RE.test(membership.room_id) ||
            typeof membership.member_id !== "string" || !UUID_RE.test(membership.member_id) ||
            membership.room_code !== command.room_auth.room_code ||
            membership.role !== "player") {
          throw new Error("S02_RUNTIME_MEMBERSHIP_REQUIRED");
        }

        const identity = {
          request_id: command.request_id,
          operation_id: command.operation_id,
          room_code: command.room_auth.room_code,
          room_id: membership.room_id,
          user_id: userId,
          member_id: membership.member_id,
          user_message: (command.payload?.user_message ?? "").trim(),
          npc_ids: command.payload?.npc_ids ?? [],
        };
        const scopeDigest = await narrativeBridgeScopeDigest(identity);
        const requestDigest = await narrativeBridgeRequestDigest(identity);
        const signer = await readSigningKey(fetchImpl, supabaseUrl, serviceKey, env);
        const attestation = await signRuntimeAttestation({
          algorithm: signer.algorithm,
          keyId: signer.keyId,
          privateJwk: signer.privateJwk,
          issuer: "gm-v5-runtime",
          subject: "user:" + userId,
          audience: NARRATIVE_BRIDGE_AUDIENCE,
          policyVersion: NARRATIVE_BRIDGE_POLICY_VERSION,
          capabilities: [...NARRATIVE_BRIDGE_CAPABILITIES],
          scopeDigest,
          commandId: command.request_id,
          operationId: command.operation_id,
          requestDigest,
          actorId: "player:" + membership.member_id,
          commandType: NARRATIVE_BRIDGE_COMMAND_TYPE,
          ttlSeconds: 60,
        }, { nowMs: now(), randomUUID });

        const bridgeRequest = {
          protocol: NARRATIVE_BRIDGE_PROTOCOL,
          schema_version: 1,
          request_id: command.request_id,
          operation_id: command.operation_id,
          room_code: command.room_auth.room_code,
          user_id: userId,
          member_id: membership.member_id,
          user_message: (command.payload?.user_message ?? "").trim(),
          npc_ids: command.payload?.npc_ids ?? [],
        };
        const narrative = await callNarrativeOrchestrator(
          fetchImpl, supabaseUrl, serviceKey, bridgeRequest, attestation
        );
        if (narrative.protocol !== "GM_ORCHESTRATOR_V1" ||
            narrative.ok !== true || typeof narrative.text !== "string" ||
            !isRecord(narrative.write_result) || narrative.write_result.ok !== true) {
          return result("rejected", command.operation_id, {
            error_code: "NARRATIVE_TURN_NOT_COMMITTED",
            request_id: command.request_id,
            orchestrator_result: {
              protocol: narrative.protocol ?? null,
              ok: narrative.ok ?? false,
              error: narrative.error ?? null,
              write_result: narrative.write_result ?? null,
            },
            retry: { retryable: false, same_command_only: true, action: "query_operation", retry_after_ms: 0 },
          });
        }
        return result("committed", command.operation_id, {
          request_id: command.request_id,
          member_id: membership.member_id,
          narrative: narrative.text,
          write_result: narrative.write_result,
          context: narrative.context ?? null,
          usage: narrative.usage ?? null,
          provider_state: "stateless",
          retry: { retryable: false, same_command_only: true, action: "query_operation", retry_after_ms: 0 },
        });
      }

      if (command.action === "apply_attack_receipt") {
        if (isAnonymous) throw new Error("ANONYMOUS_USER_BLOCKED");
        const membership = asRecord(await rpc(fetchImpl,supabaseUrl,apiKey,
          authorization ?? "","s02_get_runtime_membership_v1",{
            p_code:command.room_auth.room_code,
          }),"S02_RUNTIME_MEMBERSHIP_INVALID");
        if (membership.status === "not_a_room_member" ||
            typeof membership.room_id !== "string" || !UUID_RE.test(membership.room_id) ||
            typeof membership.member_id !== "string" || !UUID_RE.test(membership.member_id) ||
            membership.room_code !== command.room_auth.room_code ||
            membership.role !== "player") {
          throw new Error("S02_RUNTIME_MEMBERSHIP_REQUIRED");
        }
        const scopeData = asRecord(await rpc(fetchImpl,supabaseUrl,serviceKey,
          null,"gm_v5_get_room_scope_v1",{p_room_id:membership.room_id}),
          "V5_SCOPE_INVALID");
        if (scopeData.status !== "found" || scopeData.room_id !== membership.room_id ||
            typeof scopeData.world_id !== "string" || !UUID_RE.test(scopeData.world_id) ||
            typeof scopeData.campaign_id !== "string" || !UUID_RE.test(scopeData.campaign_id)) {
          throw new Error("V5_SCOPE_INVALID");
        }
        const scope={roomId:membership.room_id,worldId:scopeData.world_id,campaignId:scopeData.campaign_id};
        const active=asRecord(await rpc(fetchImpl,supabaseUrl,serviceKey,
          null,"gm_v5_get_active_encounter_v1",{
            p_room_id:scope.roomId,p_world_id:scope.worldId,p_campaign_id:scope.campaignId,
          }),"ACTIVE_ENCOUNTER_INVALID");
        if(active.status!=="found" || !isRecord(active.encounter) ||
           active.encounter.encounter_id!==command.payload?.encounter_id ||
           active.encounter.status!=="active"){
          return result("not_found",command.operation_id,{error_code:"ACTIVE_ENCOUNTER_NOT_FOUND"});
        }
        // An already-applied receipt must reach the Owner again so it can replay
        // as duplicate even though its first commit advanced the encounter revision.
        const signer=await readSigningKey(fetchImpl,supabaseUrl,serviceKey,env);
        const built=await buildAttackReceiptOwnerRequest(command,userId,membership.member_id,scope);
        const attestation=await signOwnerRequest(built.request,built.scopeDigest,signer,now);
        const ownerResult=await callOwner(fetchImpl,supabaseUrl,serviceKey,
          "apply_attack_receipt",built.request,attestation);
        return result(String(ownerResult.status??"failure"),command.operation_id,{
          request_id:command.request_id,member_id:membership.member_id,
          owner_result:ownerResult,receipt_id:ownerResult.receipt_id??command.payload?.receipt_id,
          attack_outcome:ownerResult.attack_outcome??null,
          resulting_revision:ownerResult.resulting_revision??null,
          combat_result:ownerResult.combat_result??null,
          scope:{room_id:scope.roomId,world_id:scope.worldId,campaign_id:scope.campaignId},
          retry:{retryable:false,same_command_only:true,action:"same_command",retry_after_ms:0},
        });
      }

      if (command.action === "apply_class_feature_receipt") {
        // S-02 player identities can be anonymous Auth users; exact room membership
        // binding is the authorization boundary for this player action.
        const membership = asRecord(await rpc(fetchImpl,supabaseUrl,apiKey,
          authorization ?? "","s02_get_runtime_membership_v1",{
            p_code:command.room_auth.room_code,
          }),"S02_RUNTIME_MEMBERSHIP_INVALID");
        if (membership.status === "not_a_room_member" ||
            typeof membership.room_id !== "string" || !UUID_RE.test(membership.room_id) ||
            typeof membership.member_id !== "string" || !UUID_RE.test(membership.member_id) ||
            membership.room_code !== command.room_auth.room_code ||
            membership.role !== "player") {
          throw new Error("S02_RUNTIME_MEMBERSHIP_REQUIRED");
        }
        const scopeData = asRecord(await rpc(fetchImpl,supabaseUrl,serviceKey,
          null,"gm_v5_get_room_scope_v1",{p_room_id:membership.room_id}),
          "V5_SCOPE_INVALID");
        if (scopeData.status !== "found" || scopeData.room_id !== membership.room_id ||
            typeof scopeData.world_id !== "string" || !UUID_RE.test(scopeData.world_id) ||
            typeof scopeData.campaign_id !== "string" || !UUID_RE.test(scopeData.campaign_id)) {
          throw new Error("V5_SCOPE_INVALID");
        }
        const scope={roomId:membership.room_id,worldId:scopeData.world_id,campaignId:scopeData.campaign_id};
        const active=asRecord(await rpc(fetchImpl,supabaseUrl,serviceKey,
          null,"gm_v5_get_active_encounter_v1",{
            p_room_id:scope.roomId,p_world_id:scope.worldId,p_campaign_id:scope.campaignId,
          }),"ACTIVE_ENCOUNTER_INVALID");
        if(active.status!=="found" || !isRecord(active.encounter) ||
           active.encounter.encounter_id!==command.payload?.encounter_id ||
           active.encounter.status!=="active"){
          return result("not_found",command.operation_id,{error_code:"ACTIVE_ENCOUNTER_NOT_FOUND"});
        }
        const signer=await readSigningKey(fetchImpl,supabaseUrl,serviceKey,env);
        const built=await buildClassFeatureReceiptOwnerRequest(command,userId,membership.member_id,scope);
        const attestation=await signOwnerRequest(built.request,built.scopeDigest,signer,now);
        const ownerResult=await callOwner(fetchImpl,supabaseUrl,serviceKey,
          "apply_class_feature_receipt",built.request,attestation);
        return result(String(ownerResult.status??"failure"),command.operation_id,{
          request_id:command.request_id,member_id:membership.member_id,
          owner_result:ownerResult,receipt_id:ownerResult.receipt_id??command.payload?.receipt_id,
          feature_key:ownerResult.feature_key??command.payload?.feature_key??"second_wind",
          feature_outcome:ownerResult.feature_outcome??null,
          action:ownerResult.action??null,
          active:ownerResult.active??null,
          benefits_active:ownerResult.benefits_active??null,
          heavy_armor_worn:ownerResult.heavy_armor_worn??null,
          uses_remaining:ownerResult.uses_remaining??null,
          maximum_uses:ownerResult.maximum_uses??null,
          damage_bonus:ownerResult.damage_bonus??null,
          healing_amount:ownerResult.healing_amount??null,
          healed_amount:ownerResult.healed_amount??null,
          points_spent:ownerResult.points_spent??null,
          points_remaining:ownerResult.points_remaining??null,
          target_actor_id:ownerResult.target_actor_id??null,
          resulting_revision:ownerResult.resulting_revision??null,
          combat_result:ownerResult.combat_result??null,
          scope:{room_id:scope.roomId,world_id:scope.worldId,campaign_id:scope.campaignId},
          retry:{retryable:false,same_command_only:true,action:"same_command",retry_after_ms:0},
        });
      }

      if (command.action === "apply_spell_receipt") {
        const membership = asRecord(await rpc(fetchImpl,supabaseUrl,apiKey,
          authorization ?? "","s02_get_runtime_membership_v1",{
            p_code:command.room_auth.room_code,
          }),"S02_RUNTIME_MEMBERSHIP_INVALID");
        if (membership.status === "not_a_room_member" ||
            typeof membership.room_id !== "string" || !UUID_RE.test(membership.room_id) ||
            typeof membership.member_id !== "string" || !UUID_RE.test(membership.member_id) ||
            membership.room_code !== command.room_auth.room_code ||
            membership.role !== "player") {
          throw new Error("S02_RUNTIME_MEMBERSHIP_REQUIRED");
        }
        const scopeData = asRecord(await rpc(fetchImpl,supabaseUrl,serviceKey,
          null,"gm_v5_get_room_scope_v1",{p_room_id:membership.room_id}),
          "V5_SCOPE_INVALID");
        if (scopeData.status !== "found" || scopeData.room_id !== membership.room_id ||
            typeof scopeData.world_id !== "string" || !UUID_RE.test(scopeData.world_id) ||
            typeof scopeData.campaign_id !== "string" || !UUID_RE.test(scopeData.campaign_id)) {
          throw new Error("V5_SCOPE_INVALID");
        }
        const scope={roomId:membership.room_id,worldId:scopeData.world_id,campaignId:scopeData.campaign_id};
        const active=asRecord(await rpc(fetchImpl,supabaseUrl,serviceKey,
          null,"gm_v5_get_active_encounter_v1",{
            p_room_id:scope.roomId,p_world_id:scope.worldId,p_campaign_id:scope.campaignId,
          }),"ACTIVE_ENCOUNTER_INVALID");
        if(active.status!=="found" || !isRecord(active.encounter) ||
           active.encounter.encounter_id!==command.payload?.encounter_id ||
           active.encounter.status!=="active") {
          return result("not_found",command.operation_id,{error_code:"ACTIVE_ENCOUNTER_NOT_FOUND"});
        }
        if(typeof active.encounter.created_by!=="string" || !UUID_RE.test(active.encounter.created_by)) {
          throw new Error("ACTIVE_ENCOUNTER_OWNER_INVALID");
        }
        // Let the Owner replay an already-applied receipt even if the first commit
        // advanced the encounter revision. The Owner checks revisions on first use.
        const signer=await readSigningKey(fetchImpl,supabaseUrl,serviceKey,env);
        const built=await buildSpellReceiptOwnerRequest(
          command,userId,membership.member_id,active.encounter.created_by,scope
        );
        const attestation=await signOwnerRequest(built.request,built.scopeDigest,signer,now);
        const ownerResult=await callOwner(fetchImpl,supabaseUrl,serviceKey,
          "apply_spell_receipt",built.request,attestation);
        return result(String(ownerResult.status??"failure"),command.operation_id,{
          request_id:command.request_id,
          member_id:membership.member_id,
          receipt_id:command.payload?.receipt_id,
          owner_result:ownerResult,
          spell_id:command.payload?.spell_id,
          slot_level:command.payload?.slot_level,
          resulting_revision:ownerResult.resulting_revision??null,
          spell_healing:ownerResult.spell_healing??null,
          scope:{room_id:scope.roomId,world_id:scope.worldId,campaign_id:scope.campaignId},
          retry:{retryable:false,same_command_only:true,action:"same_command",retry_after_ms:0},
        });
      }

      if (isAnonymous) throw new Error("ANONYMOUS_USER_BLOCKED");

      const rosterData = await rpc(fetchImpl, supabaseUrl, apiKey,
        httpRequest.headers.get("authorization") ?? "", "dnd_get_gm_player_roster_v1", {
          p_room_code: command.room_auth.room_code,
          p_gm_key: command.room_auth.gm_key,
        });
      const roster = validateRoster(rosterData,command.action === "execute");

      const scopeRpc = command.action === "execute"
        ? "gm_v5_ensure_room_scope_v1"
        : "gm_v5_get_room_scope_v1";
      const scopeData = asRecord(await rpc(fetchImpl, supabaseUrl, serviceKey,
        null, scopeRpc, { p_room_id: roster.roomId }), "V5_SCOPE_INVALID");
      if (command.action !== "execute" && scopeData.status === "not_found") {
        return result("not_found",command.operation_id,{
          owner_result:{status:"not_found",room_id:roster.roomId},
          retry:{retryable:false,same_command_only:true,action:command.action,retry_after_ms:0},
        });
      }
      if (scopeData.room_id !== roster.roomId ||
          typeof scopeData.world_id !== "string" || !UUID_RE.test(scopeData.world_id) ||
          typeof scopeData.campaign_id !== "string" || !UUID_RE.test(scopeData.campaign_id)) {
        throw new Error("V5_SCOPE_INVALID");
      }
      const scope = { roomId: roster.roomId, worldId: scopeData.world_id, campaignId: scopeData.campaign_id };

      if (command.action === "query_active_encounter") {
        const ownerCommandId = randomUUID();
        if (!UUID_RE.test(ownerCommandId)) throw new Error("ROOT_OWNER_COMMAND_ID_INVALID");
        const signer = await readSigningKey(fetchImpl, supabaseUrl, serviceKey, env);
        const built = await buildActiveEncounterQueryOwnerRequest(command,userId,scope,ownerCommandId);
        const attestation = await signOwnerRequest(built.request,built.scopeDigest,signer,now);
        const ownerResult = await callOwner(
          fetchImpl,supabaseUrl,serviceKey,"query_encounter",built.request,attestation
        );
        return result(String(ownerResult.status ?? "failure"),command.operation_id,{
          owner_result:ownerResult,
          encounter:ownerResult.encounter ?? null,
          scope:{room_id:scope.roomId,world_id:scope.worldId,campaign_id:scope.campaignId},
          retry:{retryable:false,same_command_only:true,action:"query_active_encounter",retry_after_ms:0},
        });
      }

      if (command.action === "query_opportunity_attacks") {
        const ownerCommandId=randomUUID();
        if(!UUID_RE.test(ownerCommandId))throw new Error("ROOT_OWNER_COMMAND_ID_INVALID");
        const signer=await readSigningKey(fetchImpl,supabaseUrl,serviceKey,env);
        const built=await buildOpportunityAttackQueryOwnerRequest(command,userId,scope,ownerCommandId);
        const attestation=await signOwnerRequest(built.request,built.scopeDigest,signer,now);
        const ownerResult=await callOwner(
          fetchImpl,supabaseUrl,serviceKey,"query_opportunity_attacks",built.request,attestation
        );
        return result(String(ownerResult.status??"failure"),command.operation_id,{
          owner_result:ownerResult,
          pending_opportunity_attacks:ownerResult.pending_opportunity_attacks??ownerResult,
          scope:{room_id:scope.roomId,world_id:scope.worldId,campaign_id:scope.campaignId},
          retry:{retryable:false,same_command_only:true,action:"query_opportunity_attacks",retry_after_ms:0},
        });
      }

      if (command.action === "resolve_initiative") {
        const signer = await readSigningKey(fetchImpl, supabaseUrl, serviceKey, env);
        const built = await buildInitiativeResolveOwnerRequest(command,userId,scope);
        const attestation = await signOwnerRequest(built.request,built.scopeDigest,signer,now);
        const ownerResult = await callOwner(
          fetchImpl,supabaseUrl,serviceKey,"resolve_initiative",built.request,attestation
        );
        return result(String(ownerResult.status ?? "failure"),command.operation_id,{
          owner_result:ownerResult,
          initiative_status:ownerResult.initiative_status ?? null,
          encounter:ownerResult.encounter ?? null,
          scope:{room_id:scope.roomId,world_id:scope.worldId,campaign_id:scope.campaignId},
          retry:{retryable:false,same_command_only:true,action:"resolve_initiative",retry_after_ms:0},
        });
      }

      if (command.action === "apply_effects") {
        const active = asRecord(await rpc(fetchImpl,supabaseUrl,serviceKey,
          null,"gm_v5_get_active_encounter_v1",{
            p_room_id:scope.roomId,p_world_id:scope.worldId,p_campaign_id:scope.campaignId,
          }),"ACTIVE_ENCOUNTER_INVALID");
        if (active.status!=="found" || !isRecord(active.encounter)) {
          return result("not_found",command.operation_id,{error_code:"ACTIVE_ENCOUNTER_NOT_FOUND"});
        }
        const encounter=active.encounter;
        if (encounter.encounter_id!==command.payload?.encounter_id ||
            encounter.status!=="active" ||
            encounter.revision!==command.payload?.expected_revision) {
          return result("conflict",command.operation_id,{
            error_code:"COMBAT_ENCOUNTER_REVISION_MISMATCH",
            current_revision:encounter.revision??null,
          });
        }
        const signer=await readSigningKey(fetchImpl,supabaseUrl,serviceKey,env);
        const built=await buildCombatEffectsOwnerRequest(command,userId,scope);
        const attestation=await signOwnerRequest(built.request,built.scopeDigest,signer,now);
        const ownerResult=await callOwner(
          fetchImpl,supabaseUrl,serviceKey,"apply_effects",built.request,attestation
        );
        return result(String(ownerResult.status??"failure"),command.operation_id,{
          request_id:command.request_id,
          owner_result:ownerResult,
          encounter_id:encounter.encounter_id,
          resulting_revision:ownerResult.resulting_revision??null,
          effects:ownerResult.receipt && isRecord(ownerResult.receipt)
            ? ownerResult.receipt.effects ?? null : null,
          scope:{room_id:scope.roomId,world_id:scope.worldId,campaign_id:scope.campaignId},
          retry:{retryable:false,same_command_only:true,action:"query_operation",retry_after_ms:0},
        });
      }

      if (command.action === "cast_fireball") {
        // A timed-out retry must replay the committed S-02 receipt before
        // consulting the now-advanced turn or scene revisions.
        const replay=asRecord(await rpc(fetchImpl,supabaseUrl,serviceKey,
          null,"gm_v5_get_fireball_cast_replay_v1",{
            p_room_id:scope.roomId,
            p_s02_receipt_id:command.request_id,
            p_operation_id:command.operation_id,
          }),"FIREBALL_CAST_REPLAY_INVALID");
        if(replay.status==="duplicate") {
          const saved=asRecord(replay.result,"FIREBALL_CAST_REPLAY_RESULT_INVALID");
          return result("duplicate",command.operation_id,{
            request_id:command.request_id,
            spell_id:"fireball",
            slot_level:Number(replay.slot_level??command.payload?.slot_level??3),
            owner_result:saved,
            encounter_id:saved.encounter_id??null,
            resulting_revision:saved.resulting_revision??null,
            target_actor_ids:saved.target_actor_ids??[],
            object_entity_ids:saved.ignited_object_entity_ids??saved.object_entity_ids??[],
            committed_event_ids:saved.committed_event_ids??[],
            scope:{room_id:scope.roomId,world_id:scope.worldId,campaign_id:scope.campaignId},
            retry:{retryable:false,same_command_only:true,action:"query_operation",retry_after_ms:0},
          });
        }
        if(replay.status!=="not_found") {
          return result(String(replay.status??"failure"),command.operation_id,{
            request_id:command.request_id,
            error_code:String(replay.error_code??"FIREBALL_CAST_REPLAY_LOOKUP_FAILED"),
            retry:{retryable:false,same_command_only:true,action:"query_operation",retry_after_ms:0},
          });
        }
        const context=asRecord(await rpc(fetchImpl,supabaseUrl,serviceKey,
          null,"gm_v5_get_fireball_cast_context_v1",{
            p_room_id:scope.roomId,p_world_id:scope.worldId,p_campaign_id:scope.campaignId,
          }),"FIREBALL_CAST_CONTEXT_INVALID");
        if(context.status!=="ready" ||
           typeof context.encounter_id!=="string" || !UUID_RE.test(context.encounter_id) ||
           !Number.isSafeInteger(context.encounter_revision) || Number(context.encounter_revision)<1 ||
           typeof context.caster_member_id!=="string" || !UUID_RE.test(context.caster_member_id) ||
           !Number.isSafeInteger(context.character_revision) || Number(context.character_revision)<1 ||
           !Number.isSafeInteger(context.turn_revision) || Number(context.turn_revision)<1 ||
           !Number.isSafeInteger(context.scene_revision) || Number(context.scene_revision)<1) {
          return result(String(context.status??"rejected"),command.operation_id,{
            request_id:command.request_id,
            error_code:String(context.error_code??"FIREBALL_CAST_CONTEXT_NOT_READY"),
            context_status:context.status??null,
            retry:{retryable:false,same_command_only:true,action:"query_operation",retry_after_ms:0},
          });
        }
        if(context.leveled_spell_cast===true) {
          return result("rejected",command.operation_id,{
            request_id:command.request_id,error_code:"SPELL_SLOT_LEVELLED_CAST_ALREADY_USED",
            retry:{retryable:false,same_command_only:true,action:"query_operation",retry_after_ms:0},
          });
        }
        const castCommand:RuntimeCommand={
          protocol:"GM_GAME_COMMAND_V1",
          action:"cast_spell",
          request_id:command.request_id,
          operation_id:command.operation_id,
          idempotency_key:command.idempotency_key!,
          command_type:"combat.spell.cast",
          expected_revisions:{combat:Number(context.encounter_revision)},
          room_auth:command.room_auth,
          payload:{
            encounter_id:String(context.encounter_id),
            expected_revision:Number(context.encounter_revision),
            caster_member_id:String(context.caster_member_id),
            expected_character_revision:Number(context.character_revision),
            expected_turn_revision:Number(context.turn_revision),
            spell_id:"fireball",
            slot_level:Number(command.payload?.slot_level),
            components_validated:true,
            attack_results:[],
            effects:[],
            s02_receipt_id:command.request_id,
            save_target_actor_ids:[],
            save_effect_id:"fireball_creature_save_damage",
            expected_scene_revision:Number(context.scene_revision),
            area_origin_x:Number(command.payload?.origin_x),
            area_origin_y:Number(command.payload?.origin_y),
          },
        };
        const signer=await readSigningKey(fetchImpl,supabaseUrl,serviceKey,env);
        const built=await buildSpellCastOwnerRequest(castCommand,userId,scope);
        const attestation=await signOwnerRequest(built.request,built.scopeDigest,signer,now);
        const ownerResult=await callOwner(fetchImpl,supabaseUrl,serviceKey,"cast_spell",built.request,attestation);
        return result(String(ownerResult.status??"failure"),command.operation_id,{
          request_id:command.request_id,
          owner_result:ownerResult,
          spell_id:"fireball",
          slot_level:Number(command.payload?.slot_level),
          area_origin:{x:Number(command.payload?.origin_x),y:Number(command.payload?.origin_y)},
          target_actor_ids:ownerResult.target_actor_ids??(isRecord(ownerResult.receipt)?ownerResult.receipt.target_actor_ids:[])??[],
          object_entity_ids:ownerResult.object_entity_ids??ownerResult.ignited_object_entity_ids??[],
          resulting_revision:ownerResult.resulting_revision??null,
          committed_event_ids:ownerResult.committed_event_ids??[],
          scope:{room_id:scope.roomId,world_id:scope.worldId,campaign_id:scope.campaignId},
          retry:{retryable:false,same_command_only:true,action:"query_operation",retry_after_ms:0},
        });
      }

      if (command.action === "cast_spell") {
        const signer = await readSigningKey(fetchImpl,supabaseUrl,serviceKey,env);
        const built = await buildSpellCastOwnerRequest(command,userId,scope);
        const attestation = await signOwnerRequest(built.request,built.scopeDigest,signer,now);
        const ownerResult = await callOwner(
          fetchImpl,supabaseUrl,serviceKey,"cast_spell",built.request,attestation
        );
        return result(String(ownerResult.status ?? "failure"),command.operation_id,{
          request_id:command.request_id,
          owner_result:ownerResult,
          encounter_id:command.payload?.encounter_id ?? null,
          spell_id:command.payload?.spell_id ?? null,
          slot_level:command.payload?.slot_level ?? null,
          resulting_revision:ownerResult.resulting_revision ?? null,
          committed_event_ids:ownerResult.committed_event_ids ?? [],
          scope:{room_id:scope.roomId,world_id:scope.worldId,campaign_id:scope.campaignId},
          retry:{retryable:false,same_command_only:true,action:"query_operation",retry_after_ms:0},
        });
      }

      if (command.action === "advance_turn") {
        const active=asRecord(await rpc(fetchImpl,supabaseUrl,serviceKey,
          null,"gm_v5_get_active_encounter_v1",{
            p_room_id:scope.roomId,p_world_id:scope.worldId,p_campaign_id:scope.campaignId,
          }),"ACTIVE_ENCOUNTER_INVALID");
        if(active.status!=="found"||!isRecord(active.encounter)){
          return result("not_found",command.operation_id,{error_code:"ACTIVE_ENCOUNTER_NOT_FOUND"});
        }
        const encounter=active.encounter;
        if(encounter.encounter_id!==command.payload?.encounter_id||
           encounter.status!=="active"||
           encounter.revision!==command.payload?.expected_revision){
          return result("conflict",command.operation_id,{
            error_code:"COMBAT_ENCOUNTER_REVISION_MISMATCH",
            current_revision:encounter.revision??null,
          });
        }
        const signer=await readSigningKey(fetchImpl,supabaseUrl,serviceKey,env);
        const built=await buildTurnAdvanceOwnerRequest(command,userId,scope);
        const attestation=await signOwnerRequest(built.request,built.scopeDigest,signer,now);
        const ownerResult=await callOwner(
          fetchImpl,supabaseUrl,serviceKey,"advance_turn",built.request,attestation
        );
        return result(String(ownerResult.status??"failure"),command.operation_id,{
          request_id:command.request_id,
          owner_result:ownerResult,
          turn:ownerResult.receipt??null,
          resulting_revision:ownerResult.resulting_revision??null,
          scope:{room_id:scope.roomId,world_id:scope.worldId,campaign_id:scope.campaignId},
          retry:{retryable:false,same_command_only:true,action:"query_operation",retry_after_ms:0},
        });
      }

      if (command.action === "resolve_opportunity_attack") {
        const active=asRecord(await rpc(fetchImpl,supabaseUrl,serviceKey,
          null,"gm_v5_get_active_encounter_v1",{
            p_room_id:scope.roomId,p_world_id:scope.worldId,p_campaign_id:scope.campaignId,
          }),"ACTIVE_ENCOUNTER_INVALID");
        if(active.status!=="found"||!isRecord(active.encounter)){
          return result("not_found",command.operation_id,{error_code:"ACTIVE_ENCOUNTER_NOT_FOUND"});
        }
        const encounter=active.encounter;
        if(encounter.encounter_id!==command.payload?.encounter_id||
           encounter.status!=="active"||
           encounter.revision!==command.payload?.expected_revision){
          return result("conflict",command.operation_id,{
            error_code:"COMBAT_ENCOUNTER_REVISION_MISMATCH",
            current_revision:encounter.revision??null,
          });
        }
        const signer=await readSigningKey(fetchImpl,supabaseUrl,serviceKey,env);
        const built=await buildOpportunityAttackResolveOwnerRequest(command,userId,scope);
        const attestation=await signOwnerRequest(built.request,built.scopeDigest,signer,now);
        const ownerResult=await callOwner(
          fetchImpl,supabaseUrl,serviceKey,"resolve_opportunity_attack",built.request,attestation
        );
        return result(String(ownerResult.status??"failure"),command.operation_id,{
          request_id:command.request_id,owner_result:ownerResult,
          attack_result:ownerResult.attack_result??null,
          continuation:ownerResult.continuation??null,
          pending_windows:ownerResult.pending_windows??null,
          resulting_revision:ownerResult.encounter_revision??ownerResult.resulting_revision??null,
          scope:{room_id:scope.roomId,world_id:scope.worldId,campaign_id:scope.campaignId},
          retry:{retryable:false,same_command_only:true,action:"query_opportunity_attacks",retry_after_ms:0},
        });
      }

      if (command.action === "query_operation") {
        const status = asRecord(await rpc(fetchImpl, supabaseUrl, serviceKey,
          null, "gm_v5_query_operation_v1", {
            p_operation_id: command.operation_id,
            p_room_id: scope.roomId,
          }), "ROOT_QUERY_INVALID");
        return result(String(status.status ?? "failure"), command.operation_id, {
          root_request_digest: status.root_request_digest ?? null,
          owner_result: status.owner_result ?? null,
          root_result: status.root_result ?? null,
          owner_dispatched: status.owner_dispatched === true,
          retry: {
            retryable: false,
            same_command_only: true,
            action: "query_operation",
            retry_after_ms: 0,
          },
        });
      }

      const digestInput: RootCommandDigestInput = {
        protocol: "GM_GAME_COMMAND_V1",
        operation_id: command.operation_id,
        idempotency_key: command.idempotency_key!,
        principal: { user_id: userId, role: "gm" },
        scope: {
          scope_type: "room",
          world_id: scope.worldId,
          campaign_id: scope.campaignId,
          room_id: scope.roomId,
        },
        actor_id: "gm:" + userId,
        command_type: "encounter.create",
        expected_revisions: { combat: null },
        payload: { npc_ids: [] },
      };
      const rootDigest = await rootRequestDigest(digestInput);
      const proposedOwnerCommandId = randomUUID();

      const begin = asRecord(await rpc(fetchImpl, supabaseUrl, serviceKey,
        null, "gm_v5_begin_operation_v1", {
          p_operation_id: command.operation_id,
          p_room_id: scope.roomId,
          p_world_id: scope.worldId,
          p_campaign_id: scope.campaignId,
          p_principal_user_id: userId,
          p_command_type: "encounter.create",
          p_idempotency_key: command.idempotency_key,
          p_root_request_digest: rootDigest,
          p_owner_command_id: proposedOwnerCommandId,
        }), "ROOT_BEGIN_INVALID");

      if (begin.status === "conflict") {
        return result("conflict", command.operation_id, {
          root_request_digest: rootDigest,
          error_code: begin.error_code ?? "ROOT_IDEMPOTENCY_CONFLICT",
        });
      }
      if (begin.status !== "accepted" && begin.status !== "duplicate") {
        throw new Error("ROOT_BEGIN_INVALID");
      }

      const ownerCommandId = typeof begin.owner_command_id === "string"
        ? begin.owner_command_id
        : proposedOwnerCommandId;
      if (!UUID_RE.test(ownerCommandId)) throw new Error("ROOT_OWNER_COMMAND_ID_INVALID");

      const operationState = begin.status === "accepted"
        ? { status: "accepted", owner_dispatched: false, owner_request_digest: null, root_result: null, owner_result: null }
        : asRecord(await rpc(fetchImpl, supabaseUrl, serviceKey,
            null, "gm_v5_query_operation_v1", {
              p_operation_id: command.operation_id,
              p_room_id: scope.roomId,
            }), "ROOT_QUERY_INVALID");

      if (operationState.status === "committed" && isRecord(operationState.root_result)) {
        return result("duplicate", command.operation_id, {
          ...operationState.root_result,
          root_request_digest: rootDigest,
          retry: { retryable: false, same_command_only: true, action: "query_operation", retry_after_ms: 0 },
        });
      }
      if (operationState.status !== "accepted" && operationState.status !== "pending") {
        return result(String(operationState.status ?? "failure"), command.operation_id, {
          root_request_digest: rootDigest,
          root_result: operationState.root_result ?? null,
          owner_result: operationState.owner_result ?? null,
          retry: { retryable: false, same_command_only: true, action: "query_operation", retry_after_ms: 0 },
        });
      }

      const signer = await readSigningKey(fetchImpl, supabaseUrl, serviceKey, env);
      const built = await buildOwnerRequest(command, userId, scope, ownerCommandId, now);
      if (typeof operationState.owner_request_digest === "string" &&
          operationState.owner_request_digest !== built.request.request_digest) {
        throw new Error("ROOT_OWNER_DIGEST_MISMATCH");
      }

      if (operationState.owner_dispatched === true) {
        const queryAttestation = await signOwnerRequest(built.request, built.scopeDigest, signer, now);
        const ownerResult = await callOwner(fetchImpl, supabaseUrl, serviceKey,
          "query_result", built.request, queryAttestation);
        if (ownerResult.status === "pending") {
          return result("pending", command.operation_id, {
            root_request_digest: rootDigest,
            owner_result: ownerResult,
            retry: { retryable: false, same_command_only: true, action: "query_operation", retry_after_ms: 0 },
          });
        }
        const root = rootResult(ownerResult.status === "duplicate" ? "duplicate" : String(ownerResult.status),
          command.operation_id, rootDigest, {
            receipt_id: ownerResult.result_id ?? null,
            owner_result: ownerResult,
            visibility: "room",
            retry: { retryable: false, same_command_only: true, action: "query_operation", retry_after_ms: 0 },
          });
        const finish = asRecord(await rpc(fetchImpl, supabaseUrl, serviceKey,
          null, "gm_v5_finish_operation_v1", {
            p_operation_id: command.operation_id,
            p_owner_result: ownerResult,
            p_root_result: root,
          }), "ROOT_FINISH_INVALID");
        return result(String(finish.status ?? root.status), command.operation_id, root);
      }

      await rpc(fetchImpl, supabaseUrl, serviceKey, null,
        "gm_v5_mark_owner_dispatched_v1", {
          p_operation_id: command.operation_id,
          p_owner_request_digest: built.request.request_digest,
        });

      try {
        const attestation = await signOwnerRequest(built.request, built.scopeDigest, signer, now);
        const ownerResult = await callOwner(fetchImpl, supabaseUrl, serviceKey, "execute", built.request, attestation);
        const root = rootResult(ownerResult.status === "duplicate" ? "duplicate" : String(ownerResult.status),
          command.operation_id, rootDigest, {
            receipt_id: ownerResult.result_id ?? null,
            owner_result: ownerResult,
            visibility: "room",
            retry: { retryable: false, same_command_only: true, action: "query_operation", retry_after_ms: 0 },
          });
        const finish = asRecord(await rpc(fetchImpl, supabaseUrl, serviceKey,
          null, "gm_v5_finish_operation_v1", {
            p_operation_id: command.operation_id,
            p_owner_result: ownerResult,
            p_root_result: root,
          }), "ROOT_FINISH_INVALID");
        return result(String(finish.status ?? root.status), command.operation_id, root);
      } catch (executeError) {
        // A definitive Owner 4xx response is a pre-commit rejection. Persist it
        // at the root; only transport/timeout/5xx ambiguity goes through query_result.
        if (executeError instanceof OwnerHttpError &&
            executeError.status >= 400 && executeError.status < 500 &&
            executeError.status !== 408 && executeError.status !== 429) {
          const ownerResult = executeError.payload;
          const root = rootResult(
            ownerResult.status === "conflict" ? "conflict" : "rejected",
            command.operation_id,
            rootDigest,
            {
              owner_result: ownerResult,
              error_code: ownerResult.error_code ?? "OWNER_COMMAND_REJECTED",
              retry: { retryable: false, same_command_only: true, action: "do_not_retry", retry_after_ms: null },
            },
          );
          const finish = asRecord(await rpc(fetchImpl, supabaseUrl, serviceKey,
            null, "gm_v5_finish_operation_v1", {
              p_operation_id: command.operation_id,
              p_owner_result: ownerResult,
              p_root_result: root,
            }), "ROOT_FINISH_INVALID");
          return result(String(finish.status ?? root.status), command.operation_id, root);
        }

        // The owner may have committed before the transport failed. Query only;
        // absence or ambiguity remains pending and is never re-executed here.
        try {
          const attestation = await signOwnerRequest(built.request, built.scopeDigest, signer, now);
          const ownerResult = await callOwner(fetchImpl, supabaseUrl, serviceKey,
            "query_result", built.request, attestation);
          if (ownerResult.status !== "pending") {
            const root = rootResult(ownerResult.status === "duplicate" ? "duplicate" : String(ownerResult.status),
              command.operation_id, rootDigest, {
                receipt_id: ownerResult.result_id ?? null,
                owner_result: ownerResult,
                visibility: "room",
                retry: { retryable: false, same_command_only: true, action: "query_operation", retry_after_ms: 0 },
              });
            const finish = asRecord(await rpc(fetchImpl, supabaseUrl, serviceKey,
              null, "gm_v5_finish_operation_v1", {
                p_operation_id: command.operation_id,
                p_owner_result: ownerResult,
                p_root_result: root,
              }), "ROOT_FINISH_INVALID");
            return result(String(finish.status ?? root.status), command.operation_id, root);
          }
          return result("pending", command.operation_id, {
            root_request_digest: rootDigest,
            owner_result: ownerResult,
            retry: { retryable: false, same_command_only: true, action: "query_operation", retry_after_ms: 0 },
          });
        } catch {
          return result("pending", command.operation_id, {
            root_request_digest: rootDigest,
            retry: { retryable: false, same_command_only: true, action: "query_operation", retry_after_ms: 0 },
          });
        }
      }
    } catch (error) {
      const message = error instanceof Error ? error.message : "RUNTIME_REQUEST_FAILED";
      console.error("[gm-v5-runtime] request failed", {
        action: diagnosticCommand?.action ?? null,
        request_id: diagnosticCommand?.request_id ?? null,
        operation_id: diagnosticCommand?.operation_id ?? null,
        code: message,
        error_name: error instanceof Error ? error.name : "unknown",
      });
      const status = message === "BODY_TOO_LARGE" ? 413 :
        message === "JSON_REQUIRED" ? 415 :
        message.startsWith("AUTH") ? 401 :
        message === "ANONYMOUS_USER_BLOCKED" ? 403 :
        message.startsWith("GM_ROSTER") || message === "PLAYER_ROSTER_LIMIT" ? 403 :
        message.startsWith("ATTESTATION") || message.startsWith("ROOT_") ? 503 :
        message.startsWith("RPC_") ? 503 :
        message.startsWith("NARRATIVE_ORCHESTRATOR_") ? 502 :
        400;
      return errorResponse(status, message.toUpperCase().replace(/[^A-Z0-9_]/g, "_").slice(0, 80));
    }
  };

  return async function handle(httpRequest: Request): Promise<Response> {
    const origin = httpRequest.headers.get("Origin");
    if (origin && !allowedOrigins.has(origin)) {
      return errorResponse(403, "ORIGIN_NOT_ALLOWED");
    }
    if (httpRequest.method === "OPTIONS") {
      return new Response(null, { status: 204, headers: corsHeaders(origin) });
    }
    return withCors(await handleInternal(httpRequest), origin);
  };
}
