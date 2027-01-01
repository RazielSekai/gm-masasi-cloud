import {
  digestJcs,
  ownerRequestDigest,
  parseJsonStrict,
  type OwnerDigestInput,
} from "../_shared/gm-v5-canonical.ts";
import {
  AttestationError,
  verifyRuntimeAttestation,
  type RuntimeAttestation,
  type TrustedRuntimeKey,
} from "../_shared/gm-v5-attestation.ts";
import { buildNpcInitiativeSubject, createApprovedNpcCombatProfile } from "../_shared/gm-v5-npc-initiative.ts";
import { resolveVerifiedInitiative } from "../_shared/gm-v5-initiative-resolver.ts";
import { preflightSpellCast, preflightSpellSaveCast, preflightSpellAreaSaveCast } from "../_shared/gm-v5-spell-runtime-bridge.ts";

type AnyRecord = Record<string, unknown>;
type Fetcher = typeof fetch;

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const DIGEST_RE = /^sha256:[0-9a-f]{64}$/;
const IDEM_RE = /^[A-Za-z0-9:._-]{8,180}$/;
const MAX_BODY_BYTES = 48 * 1024;
const AUDIENCE = "owner-api:combat";
const CAPABILITIES = ["combat.encounter.create", "combat.encounter.query"];
const INITIATIVE_CAPABILITIES = ["combat.encounter.create", "combat.encounter.query", "combat.initiative.resolve"];
const EFFECT_CAPABILITIES = ["combat.encounter.query", "combat.effect.apply"];
const ATTACK_RECEIPT_CAPABILITIES = ["combat.attack.receipt.apply"];
const CLASS_FEATURE_RECEIPT_CAPABILITIES = ["combat.class_feature.receipt.apply"];
const SPELL_RECEIPT_CAPABILITIES = ["combat.spell.receipt.apply"];
const TURN_ADVANCE_CAPABILITIES = ["combat.encounter.query", "combat.turn.advance"];
const OPPORTUNITY_ATTACK_QUERY_CAPABILITIES = ["combat.encounter.query", "combat.opportunity_attacks.query"];
const OPPORTUNITY_ATTACK_RESOLVE_CAPABILITIES = ["combat.encounter.query", "combat.opportunity_attack.resolve"];
const SPELL_CAST_CAPABILITIES = ["combat.encounter.query", "combat.spell.cast"];

type OwnerRequest = OwnerDigestInput & {
  request_id: string;
  request_digest: string;
};

type OwnerEnvelope = {
  action: "execute" | "query_result" | "query_encounter" | "resolve_initiative" | "apply_effects" | "cast_spell" | "apply_attack_receipt" | "apply_class_feature_receipt" | "apply_spell_receipt" | "advance_turn" | "query_opportunity_attacks" | "resolve_opportunity_attack";
  request: OwnerRequest;
  attestation: RuntimeAttestation;
};

type Dependencies = {
  env?: (name: string) => string | undefined;
  fetch?: Fetcher;
  now?: () => number;
};

function isRecord(value: unknown): value is AnyRecord {
  return Boolean(value) && typeof value === "object" && !Array.isArray(value);
}

function onlyKeys(value: AnyRecord, allowed: string[]): boolean {
  return Object.keys(value).every((key) => allowed.includes(key));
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

function errorResponse(status: number, code: string): Response {
  return jsonResponse(status, {
    protocol: "GM_OWNER_RESULT_V1",
    status: "rejected",
    error_code: code,
    retry_policy: {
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

function jwtRole(authorization: string | null): string | null {
  if (!authorization || !/^Bearer\s+\S+$/i.test(authorization)) return null;
  const token = authorization.replace(/^Bearer\s+/i, "").trim();
  const parts = token.split(".");
  if (parts.length !== 3) return null;
  try {
    const normalized = parts[1].replace(/-/g, "+").replace(/_/g, "/");
    const payload = JSON.parse(atob(normalized + "=".repeat((4 - normalized.length % 4) % 4)));
    return typeof payload?.role === "string" ? payload.role : null;
  } catch {
    return null;
  }
}

function constantTimeEqual(left: string, right: string): boolean {
  if (left.length !== right.length) return false;
  let difference = 0;
  for (let index = 0; index < left.length; index += 1) {
    difference |= left.charCodeAt(index) ^ right.charCodeAt(index);
  }
  return difference === 0;
}

function validateOwnerRequest(value: unknown, action: OwnerEnvelope["action"]): OwnerRequest {
  if (!isRecord(value)) throw new Error("OWNER_REQUEST_INVALID");
  const allowed = [
    "contract_version", "command_id", "operation_id", "request_id", "request_digest",
    "source_engine", "target_engine", "command_type", "scope_type", "world_id",
    "campaign_id", "room_id", "actor_id", "event_id", "consumer_id", "idempotency_key",
    "expected_revision", "correlation_id", "causation_id", "payload", "authorization_context",
  ];
  if (!onlyKeys(value, allowed)) throw new Error("OWNER_REQUEST_FIELDS_INVALID");
  const expectedCommandType = action === "query_encounter"
    ? "combat.query_active_encounter"
    : action === "resolve_initiative"
    ? "combat.initiative.resolve"
    : action === "apply_effects"
    ? "combat.effect.apply"
    : action === "cast_spell"
    ? "combat.spell.cast"
    : action === "apply_attack_receipt"
    ? "combat.attack.receipt.apply"
    : action === "apply_class_feature_receipt"
    ? "combat.class_feature.receipt.apply"
    : action === "apply_spell_receipt"
    ? "combat.spell.receipt.apply"
    : action === "advance_turn"
    ? "combat.turn.advance"
    : action === "query_opportunity_attacks"
    ? "combat.opportunity_attacks.query"
    : action === "resolve_opportunity_attack"
    ? "combat.opportunity_attack.resolve"
    : "combat.create_encounter";
  if (value.contract_version !== "GM_OWNER_API_V1" ||
      value.source_engine !== "runtime" ||
      value.target_engine !== "combat" ||
      value.command_type !== expectedCommandType ||
      value.scope_type !== "room") {
    throw new Error("OWNER_REQUEST_CONTRACT_INVALID");
  }
  for (const field of ["command_id", "operation_id", "request_id", "world_id", "campaign_id", "room_id"] as const) {
    if (typeof value[field] !== "string" || !UUID_RE.test(value[field] as string)) {
      throw new Error("OWNER_REQUEST_UUID_INVALID");
    }
  }
  const expectedActorPrefix = action === "apply_attack_receipt" || action === "apply_class_feature_receipt" || action === "apply_spell_receipt" ? "player:" : "gm:";
  if (typeof value.actor_id !== "string" || !value.actor_id.startsWith(expectedActorPrefix) ||
      !UUID_RE.test(value.actor_id.slice(expectedActorPrefix.length))) {
    throw new Error("OWNER_ACTOR_INVALID");
  }
  if (typeof value.idempotency_key !== "string" || !IDEM_RE.test(value.idempotency_key)) {
    throw new Error("OWNER_IDEMPOTENCY_KEY_INVALID");
  }
  if (typeof value.request_digest !== "string" || !DIGEST_RE.test(value.request_digest)) {
    throw new Error("OWNER_DIGEST_INVALID");
  }
  if (value.event_id !== null || value.consumer_id !== null ||
      value.expected_revision !== null ||
      (value.correlation_id !== null && value.correlation_id !== value.operation_id) ||
      value.causation_id !== null) {
    throw new Error("OWNER_CREATE_REVISION_OR_CAUSATION_INVALID");
  }
  if (action === "query_encounter") {
    if (!isRecord(value.payload) || Object.keys(value.payload).length !== 0) {
      throw new Error("OWNER_ACTIVE_ENCOUNTER_QUERY_PAYLOAD_INVALID");
    }
  } else if (action === "query_opportunity_attacks") {
    if (!isRecord(value.payload) ||
        !onlyKeys(value.payload, ["encounter_id"]) ||
        typeof value.payload.encounter_id !== "string" || !UUID_RE.test(value.payload.encounter_id)) {
      throw new Error("OWNER_OPPORTUNITY_ATTACK_QUERY_PAYLOAD_INVALID");
    }
  } else if (action === "resolve_opportunity_attack") {
    if (!isRecord(value.payload) ||
        !onlyKeys(value.payload, ["encounter_id", "expected_revision", "window_id", "decision"]) ||
        typeof value.payload.encounter_id !== "string" || !UUID_RE.test(value.payload.encounter_id) ||
        typeof value.payload.window_id !== "string" || !UUID_RE.test(value.payload.window_id) ||
        !Number.isSafeInteger(value.payload.expected_revision) || Number(value.payload.expected_revision)<1 ||
        (value.payload.decision !== "attack" && value.payload.decision !== "pass")) {
      throw new Error("OWNER_OPPORTUNITY_ATTACK_RESOLVE_PAYLOAD_INVALID");
    }
  } else if (action === "resolve_initiative") {
    if (!isRecord(value.payload) || !onlyKeys(value.payload, ["npc_profiles"]) ||
        !Array.isArray(value.payload.npc_profiles) || value.payload.npc_profiles.length > 8) {
      throw new Error("OWNER_INITIATIVE_PROFILE_PAYLOAD_INVALID");
    }
    const seen = new Set<string>();
    for (const raw of value.payload.npc_profiles) {
      if (!isRecord(raw) || !onlyKeys(raw, ["actorId", "name", "entityKind", "statBlock"]) ||
          typeof raw.actorId !== "string" || !/^npc:[a-z0-9][a-z0-9_-]{1,78}$/.test(raw.actorId) ||
          seen.has(raw.actorId) || typeof raw.name !== "string" ||
          !["npc", "monster", "summon"].includes(String(raw.entityKind)) ||
          !isRecord(raw.statBlock)) {
        throw new Error("OWNER_INITIATIVE_PROFILE_DRAFT_INVALID");
      }
      seen.add(raw.actorId);
    }
  } else if (action === "advance_turn") {
    if (!isRecord(value.payload) ||
        !onlyKeys(value.payload, ["encounter_id", "expected_revision"]) ||
        typeof value.payload.encounter_id !== "string" || !UUID_RE.test(value.payload.encounter_id) ||
        !Number.isSafeInteger(value.payload.expected_revision) || Number(value.payload.expected_revision)<1) {
      throw new Error("OWNER_TURN_ADVANCE_PAYLOAD_INVALID");
    }
  } else if (action === "apply_attack_receipt") {
    if (!isRecord(value.payload) ||
        !onlyKeys(value.payload, ["encounter_id", "expected_revision", "receipt_id"]) ||
        typeof value.payload.encounter_id !== "string" || !UUID_RE.test(value.payload.encounter_id) ||
        typeof value.payload.receipt_id !== "string" || !UUID_RE.test(value.payload.receipt_id) ||
        !Number.isSafeInteger(value.payload.expected_revision) || Number(value.payload.expected_revision) < 1) {
      throw new Error("OWNER_ATTACK_RECEIPT_PAYLOAD_INVALID");
    }
  } else if (action === "apply_class_feature_receipt") {
    if (!isRecord(value.payload) ||
        !onlyKeys(value.payload, ["encounter_id", "expected_revision", "receipt_id", "feature_key"]) ||
        typeof value.payload.encounter_id !== "string" || !UUID_RE.test(value.payload.encounter_id) ||
        typeof value.payload.receipt_id !== "string" || !UUID_RE.test(value.payload.receipt_id) ||
        (value.payload.feature_key !== undefined && !["second_wind", "lay_on_hands", "barbarian_rage"].includes(String(value.payload.feature_key))) ||
        !Number.isSafeInteger(value.payload.expected_revision) || Number(value.payload.expected_revision) < 1) {
      throw new Error("OWNER_CLASS_FEATURE_RECEIPT_PAYLOAD_INVALID");
    }
  } else if (action === "apply_spell_receipt") {
    if (!isRecord(value.payload) ||
        !onlyKeys(value.payload, ["encounter_id", "expected_revision", "expected_character_revision", "expected_turn_revision", "caster_member_id", "gm_user_id", "spell_id", "slot_level", "receipt_id"]) ||
        typeof value.payload.encounter_id !== "string" || !UUID_RE.test(value.payload.encounter_id) ||
        typeof value.payload.caster_member_id !== "string" || !UUID_RE.test(value.payload.caster_member_id) ||
        typeof value.payload.gm_user_id !== "string" || !UUID_RE.test(value.payload.gm_user_id) ||
        typeof value.payload.receipt_id !== "string" || !UUID_RE.test(value.payload.receipt_id) ||
        !["cure_wounds", "healing_word"].includes(String(value.payload.spell_id)) ||
        !Number.isInteger(value.payload.slot_level) || Number(value.payload.slot_level) < 1 || Number(value.payload.slot_level) > 9 ||
        !Number.isSafeInteger(value.payload.expected_revision) || Number(value.payload.expected_revision) < 1 ||
        !Number.isSafeInteger(value.payload.expected_character_revision) || Number(value.payload.expected_character_revision) < 1 ||
        !Number.isSafeInteger(value.payload.expected_turn_revision) || Number(value.payload.expected_turn_revision) < 1) {
      throw new Error("OWNER_SPELL_RECEIPT_PAYLOAD_INVALID");
    }
  } else if (action === "cast_spell") {
    if (!isRecord(value.payload) ||
        !onlyKeys(value.payload, ["encounter_id", "expected_revision", "caster_member_id",
          "expected_character_revision", "expected_turn_revision", "spell_id", "slot_level",
          "components_validated", "attack_results", "effects", "s02_receipt_id",
          "save_target_member_id", "save_effect_id", "expected_target_state_revision",
          "save_target_actor_ids", "expected_scene_revision", "area_origin_x", "area_origin_y", "area_direction"]) ||
        typeof value.payload.encounter_id !== "string" || !UUID_RE.test(value.payload.encounter_id) ||
        ((value.payload.save_target_member_id !== undefined) &&
          (typeof value.payload.save_target_member_id !== "string" || !UUID_RE.test(value.payload.save_target_member_id) ||
           typeof value.payload.save_effect_id !== "string" || !/^[a-z0-9_]{1,120}$/.test(value.payload.save_effect_id) ||
           typeof value.payload.expected_target_state_revision !== "number" || !Number.isSafeInteger(value.payload.expected_target_state_revision) ||
           typeof value.payload.s02_receipt_id !== "string" || !UUID_RE.test(value.payload.s02_receipt_id) ||
           (!Array.isArray(value.payload.attack_results) || value.payload.attack_results.length !== 0) || (!Array.isArray(value.payload.effects) || value.payload.effects.length !== 0))) ||
        ((value.payload.save_target_member_id === undefined) &&
          (value.payload.save_effect_id !== undefined || value.payload.expected_target_state_revision !== undefined)) ||
        typeof value.payload.caster_member_id !== "string" || !UUID_RE.test(value.payload.caster_member_id) ||
        !Number.isSafeInteger(value.payload.expected_revision) || Number(value.payload.expected_revision)<1 ||
        !Number.isSafeInteger(value.payload.expected_character_revision) || Number(value.payload.expected_character_revision)<1 ||
        !Number.isSafeInteger(value.payload.expected_turn_revision) || Number(value.payload.expected_turn_revision)<1 ||
        typeof value.payload.spell_id !== "string" || !/^[a-z0-9]+(?:_[a-z0-9]+)*$/.test(value.payload.spell_id) ||
        !Number.isInteger(value.payload.slot_level) || Number(value.payload.slot_level)<0 || Number(value.payload.slot_level)>9 ||
        value.payload.components_validated !== true ||
        !Array.isArray(value.payload.attack_results) || value.payload.attack_results.length>20 ||
        !Array.isArray(value.payload.effects) || value.payload.effects.length>8 ||
        (value.payload.s02_receipt_id !== undefined && value.payload.s02_receipt_id !== null &&
          (typeof value.payload.s02_receipt_id !== "string" || !UUID_RE.test(value.payload.s02_receipt_id) ||
            (!Array.isArray(value.payload.attack_results) || value.payload.attack_results.length !== 0) || (!Array.isArray(value.payload.effects) || value.payload.effects.length !== 0)))) {
      throw new Error("OWNER_SPELL_CAST_PAYLOAD_INVALID");
    }
    const hasAreaSaveTargets=value.payload.save_target_actor_ids!==undefined;
    const hasAreaOriginX=value.payload.area_origin_x!==undefined;
    const hasAreaOriginY=value.payload.area_origin_y!==undefined;
    if (hasAreaOriginX!==hasAreaOriginY ||
        hasAreaOriginX && (!Number.isSafeInteger(value.payload.area_origin_x) || Number(value.payload.area_origin_x)<0 || Number(value.payload.area_origin_x)>59 ||
          !Number.isSafeInteger(value.payload.area_origin_y) || Number(value.payload.area_origin_y)<0 || Number(value.payload.area_origin_y)>43)) {
      throw new Error("OWNER_SPELL_CAST_AREA_ORIGIN_INVALID");
    }
    if (hasAreaSaveTargets) {
      const ids=value.payload.save_target_actor_ids;
      const burningHands=value.payload.spell_id==="burning_hands";
      const validActorId=(id: unknown)=>typeof id==="string" && id.length>=1 && id.length<=100 &&
        (UUID_RE.test(id) || /^npc:[a-z0-9][a-z0-9_-]{1,78}$/.test(id));
      if (!Array.isArray(ids) || ids.length>100 || (!burningHands && ids.length<1) ||
          ids.some((id: unknown)=>!validActorId(id)) || new Set(ids).size!==ids.length ||
          typeof value.payload.save_effect_id!=="string" || !/^[a-z0-9_]{1,120}$/.test(value.payload.save_effect_id) ||
          typeof value.payload.s02_receipt_id!=="string" || !UUID_RE.test(value.payload.s02_receipt_id) ||
          !Number.isSafeInteger(value.payload.expected_scene_revision) || Number(value.payload.expected_scene_revision)<1 ||
          value.payload.save_target_member_id!==undefined || value.payload.expected_target_state_revision!==undefined ||
          value.payload.attack_results.length!==0 || value.payload.effects.length!==0) {
        throw new Error("OWNER_SPELL_CAST_AREA_SAVE_PAYLOAD_INVALID");
      }
      if (burningHands && (!hasAreaOriginX || !hasAreaOriginY ||
          !["north","north_east","east","south_east","south","south_west","west","north_west"].includes(String(value.payload.area_direction)) ||
          value.payload.save_effect_id!=="burning_hands_cone_dexterity_save_fire_damage")) {
        throw new Error("OWNER_SPELL_CAST_BURNING_HANDS_CONE_INPUT_INVALID");
      }
      if (!burningHands && value.payload.area_direction!==undefined) {
        throw new Error("OWNER_SPELL_CAST_AREA_CONE_DIRECTION_ORPHANED");
      }
    } else if (value.payload.area_origin_x!==undefined || value.payload.area_origin_y!==undefined ||
      value.payload.area_direction!==undefined) {
      throw new Error("OWNER_SPELL_CAST_AREA_ORIGIN_ORPHANED");
    } else if (value.payload.expected_scene_revision!==undefined) {
      throw new Error("OWNER_SPELL_CAST_SCENE_REVISION_ORPHANED");
    }
    for (const raw of value.payload.attack_results) {
      if (!isRecord(raw) || !onlyKeys(raw, ["effect_id", "attack_instance_id", "target_actor_id", "natural", "total"]) ||
          typeof raw.effect_id !== "string" || !/^[a-z0-9_]{1,120}$/.test(raw.effect_id) ||
          typeof raw.attack_instance_id !== "string" ||
          !new RegExp("^"+raw.effect_id+":attack:[1-9][0-9]*$").test(raw.attack_instance_id) ||
          typeof raw.target_actor_id !== "string" || raw.target_actor_id.length<1 || raw.target_actor_id.length>100 ||
          !Number.isInteger(raw.natural) || Number(raw.natural)<1 || Number(raw.natural)>20 ||
          !Number.isInteger(raw.total) || Number(raw.total)<0 || Number(raw.total)>10000) {
        throw new Error("OWNER_SPELL_ATTACK_RESULT_INVALID");
      }
    }
    const damageTypes = new Set(["acid","bludgeoning","cold","fire","force","lightning",
      "necrotic","piercing","poison","psychic","radiant","slashing","thunder"]);
    for (const raw of value.payload.effects) {
      if (!isRecord(raw) || !onlyKeys(raw, ["effect_id","target_actor_id","amount","damage_type","attack_instance_id"]) ||
          typeof raw.effect_id !== "string" || !/^[a-z0-9_]{1,120}$/.test(raw.effect_id) ||
          typeof raw.target_actor_id !== "string" || raw.target_actor_id.length<1 || raw.target_actor_id.length>100 ||
          !Number.isSafeInteger(raw.amount) || Number(raw.amount)<0 || Number(raw.amount)>99999 ||
          typeof raw.damage_type !== "string" || !damageTypes.has(raw.damage_type.toLowerCase()) ||
          (raw.attack_instance_id !== undefined &&
            (typeof raw.attack_instance_id !== "string" || !/^[a-z0-9_]+:attack:[1-9][0-9]*$/.test(raw.attack_instance_id)))) {
        throw new Error("OWNER_SPELL_EFFECT_DRAFT_INVALID");
      }
    }
  } else if (action === "apply_effects") {
    if (!isRecord(value.payload) ||
        !onlyKeys(value.payload, ["encounter_id", "expected_revision", "effects"]) ||
        typeof value.payload.encounter_id !== "string" || !UUID_RE.test(value.payload.encounter_id) ||
        !Number.isSafeInteger(value.payload.expected_revision) ||
        Number(value.payload.expected_revision) < 1 ||
        !Array.isArray(value.payload.effects) || value.payload.effects.length < 1 ||
        value.payload.effects.length > 8) {
      throw new Error("OWNER_COMBAT_EFFECT_PAYLOAD_INVALID");
    }
    const allowedEffectKeys = [
      "type", "target_actor_id", "source_actor_id", "amount", "damage_type",
      "magical", "nonmagical_weapon", "condition_id", "fall_context",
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
        throw new Error("OWNER_COMBAT_EFFECT_ENTRY_INVALID");
      }
      if (["damage", "healing", "temporary_hp"].includes(String(raw.type)) &&
          (!Number.isSafeInteger(raw.amount) || Number(raw.amount) < 0 || Number(raw.amount) > 99999)) {
        throw new Error("OWNER_COMBAT_EFFECT_AMOUNT_INVALID");
      }
      if (raw.type === "damage" &&
          (typeof raw.damage_type !== "string" || !damageTypes.has(raw.damage_type.toLowerCase()) ||
           (raw.magical !== undefined && typeof raw.magical !== "boolean") ||
           (raw.nonmagical_weapon !== undefined && typeof raw.nonmagical_weapon !== "boolean"))) {
        throw new Error("OWNER_COMBAT_DAMAGE_EFFECT_INVALID");
      }
      const fallContext = raw.fall_context;
      if (fallContext !== undefined &&
          (raw.type !== "damage" || raw.damage_type !== "bludgeoning" ||
           !isRecord(fallContext) || !onlyKeys(fallContext, ["kind", "fall_distance_ft"]) ||
           fallContext.kind !== "fall_damage" ||
           typeof fallContext.fall_distance_ft !== "number" ||
           !Number.isSafeInteger(fallContext.fall_distance_ft) ||
           fallContext.fall_distance_ft < 10 || fallContext.fall_distance_ft > 10000)) {
        throw new Error("OWNER_FALL_DAMAGE_CONTEXT_INVALID");
      }
      if ((raw.type === "condition_add" || raw.type === "condition_remove") &&
          (typeof raw.condition_id !== "string" || !/^[a-z0-9_ -]{1,60}$/i.test(raw.condition_id))) {
        throw new Error("OWNER_COMBAT_CONDITION_EFFECT_INVALID");
      }
    }
  } else if (!isRecord(value.payload) || !onlyKeys(value.payload, ["npc_ids"]) ||
      !Array.isArray(value.payload.npc_ids) || value.payload.npc_ids.length !== 0) {
    throw new Error("OWNER_NPC_SELECTION_NOT_READY");
  }

  const auth = value.authorization_context;
  if (!isRecord(auth) || !onlyKeys(auth, [
    "issuer", "subject", "capabilities", "policy_version", "scope_digest", "audience",
  ])) throw new Error("OWNER_AUTH_CONTEXT_INVALID");
  if (auth.issuer !== "gm-v5-runtime" ||
      typeof auth.subject !== "string" ||
      !auth.subject.startsWith("user:") ||
      !UUID_RE.test(auth.subject.slice(5)) ||
      (action !== "apply_attack_receipt" && action !== "apply_class_feature_receipt" && action !== "apply_spell_receipt" && auth.subject.slice(5) !== value.actor_id.slice(3)) ||
      auth.policy_version !== "core-01a-v1" ||
      auth.audience !== AUDIENCE ||
      typeof auth.scope_digest !== "string" || !DIGEST_RE.test(auth.scope_digest) ||
      !Array.isArray(auth.capabilities) ||
      JSON.stringify(auth.capabilities) !== JSON.stringify(
        action === "resolve_initiative" ? INITIATIVE_CAPABILITIES :
          action === "apply_effects" ? EFFECT_CAPABILITIES :
          action === "cast_spell" ? SPELL_CAST_CAPABILITIES :
          action === "apply_attack_receipt" ? ATTACK_RECEIPT_CAPABILITIES :
          action === "apply_class_feature_receipt" ? CLASS_FEATURE_RECEIPT_CAPABILITIES :
          action === "apply_spell_receipt" ? SPELL_RECEIPT_CAPABILITIES :
          action === "advance_turn" ? TURN_ADVANCE_CAPABILITIES :
          action === "query_opportunity_attacks" ? OPPORTUNITY_ATTACK_QUERY_CAPABILITIES :
          action === "resolve_opportunity_attack" ? OPPORTUNITY_ATTACK_RESOLVE_CAPABILITIES : CAPABILITIES
      )) {
    throw new Error("OWNER_AUTH_CONTEXT_INVALID");
  }

  return value as unknown as OwnerRequest;
}

function validateEnvelope(value: unknown): OwnerEnvelope {
  if (!isRecord(value) || !onlyKeys(value, ["action", "request", "attestation"])) {
    throw new Error("OWNER_ENVELOPE_INVALID");
  }
  if (value.action !== "execute" && value.action !== "query_result" &&
      value.action !== "query_encounter" && value.action !== "resolve_initiative" &&
      value.action !== "apply_effects" && value.action !== "cast_spell" &&
      value.action !== "apply_attack_receipt" && value.action !== "apply_class_feature_receipt" && value.action !== "apply_spell_receipt" &&
      value.action !== "advance_turn" && value.action !== "query_opportunity_attacks" &&
      value.action !== "resolve_opportunity_attack") {
    throw new Error("OWNER_ACTION_INVALID");
  }
  const ownerRequest = validateOwnerRequest(value.request, value.action);
  if (!isRecord(value.attestation) || !isRecord(value.attestation.claims) ||
      typeof value.attestation.key_id !== "string" ||
      typeof value.attestation.scheme !== "string" ||
      typeof value.attestation.signature !== "string") {
    throw new Error("OWNER_ATTESTATION_INVALID");
  }
  return {
    action: value.action,
    request: ownerRequest,
    attestation: value.attestation as unknown as RuntimeAttestation,
  };
}

async function rpc(
  fetchImpl: Fetcher,
  url: string,
  serviceKey: string,
  name: string,
  args: AnyRecord,
): Promise<unknown> {
  const response = await fetchImpl(url.replace(/\/+$/, "") + "/rest/v1/rpc/" + name, {
    method: "POST",
    headers: {
      apikey: serviceKey,
      "Content-Type": "application/json",
      Accept: "application/json",
    },
    body: JSON.stringify(args),
    cache: "no-store",
  });
  const body = await response.text();
  if (!response.ok) throw new Error("OWNER_DATABASE_" + response.status);
  try {
    return body ? JSON.parse(body) : null;
  } catch {
    throw new Error("OWNER_DATABASE_INVALID_JSON");
  }
}

function scopeDigestInput(request: OwnerRequest): Record<string, unknown> {
  return {
    scope_type: request.scope_type,
    world_id: request.world_id,
    campaign_id: request.campaign_id,
    room_id: request.room_id,
  };
}

function buildInitiativePreview(
  encounterResult: AnyRecord,
  initiativeValue: unknown,
): AnyRecord {
  if (!isRecord(initiativeValue)) {
    return { status:"unavailable",reason:"S02_RECEIPT_RESULT_INVALID" };
  }
  const initiative = initiativeValue;
  if (initiative.status !== "ready" && initiative.status !== "pending") return initiative;

  const encounter = isRecord(encounterResult.encounter) ? encounterResult.encounter : null;
  const rosterSnapshot = encounter && isRecord(encounter.roster_snapshot)
    ? encounter.roster_snapshot
    : null;
  const players = rosterSnapshot && Array.isArray(rosterSnapshot.players)
    ? rosterSnapshot.players.filter(isRecord)
    : [];
  const npcs = rosterSnapshot && Array.isArray(rosterSnapshot.npcs)
    ? rosterSnapshot.npcs.filter(isRecord)
    : [];
  const npcActorIds = npcs.map((npc) => typeof npc.actor_id === "string" ? npc.actor_id : "");
  if (npcActorIds.some((id) => !/^npc:[a-z0-9]+(-[a-z0-9]+)*$/.test(id)) ||
      new Set(npcActorIds).size !== npcActorIds.length || npcActorIds.length > 8) {
    return {
      ...initiative,
      status:"rejected",
      error_code:"ENCOUNTER_NPC_ROSTER_INVALID",
      resolution_status:"blocked",
    };
  }
  const npcNames = npcs.map((npc) => ({
    actor_id:String(npc.actor_id),
    display_name:String(npc.display_name || npc.name || npc.actor_id || "NPC"),
  }));
  const npcInitiativeStatus = npcNames.length
    ? {
        status:"awaiting_gm_initiative",
        expected_count:npcNames.length,
        received_count:0,
        pending_actor_ids:npcNames.map((npc) => npc.actor_id),
        pending_display_names:npcNames.map((npc) => npc.display_name),
      }
    : { status:"not_required",expected_count:0,received_count:0,pending_actor_ids:[] };
  const rosterIds = players
    .map((player) => typeof player.actor_id === "string" ? player.actor_id : "")
    .filter(Boolean);
  const expectedIds = Array.isArray(initiative.expected_member_ids)
    ? initiative.expected_member_ids.filter((id): id is string => typeof id === "string")
    : [];
  const unique = (values: string[]) => new Set(values).size === values.length;
  const sameSet = (left: string[], right: string[]) =>
    left.length === right.length && left.every((id) => right.includes(id));

  if (!unique(rosterIds) || !unique(expectedIds) || !sameSet(rosterIds,expectedIds)) {
    return {
      ...initiative,
      status:"rejected",
      error_code:"INITIATIVE_MARKER_ROSTER_MISMATCH",
      resolution_status:"blocked",
    };
  }

  const rows = Array.isArray(initiative.results) ? initiative.results.filter(isRecord) : [];
  const seen = new Set<string>();
  const normalized: Array<{
    member_id:string;
    display_name:string;
    initiative_total:number;
    dex_score:number;
    natural:number;
    dex_modifier:number;
    receipt_id:string;
  }> = [];
  for (const row of rows) {
    const memberId = typeof row.member_id === "string" ? row.member_id : "";
    const total = Number(row.initiative_total);
    const dexScore = Number(row.dex_score);
    const natural = Number(row.natural);
    const dexModifier = Number(row.dex_modifier);
    const player = players.find((candidate) => candidate.actor_id === memberId);
    if (!player || seen.has(memberId) ||
        !Number.isInteger(total) || total < -20 || total > 50 ||
        !Number.isInteger(dexScore) || dexScore < 3 || dexScore > 20 ||
        !Number.isInteger(natural) || natural < 1 || natural > 20 ||
        !Number.isInteger(dexModifier) || dexModifier < -5 || dexModifier > 5 ||
        total !== natural + dexModifier ||
        dexModifier !== Math.floor((dexScore - 10) / 2) ||
        typeof row.receipt_id !== "string" || !UUID_RE.test(row.receipt_id)) {
      return {
        ...initiative,
        status:"rejected",
        error_code:"INITIATIVE_RECEIPT_FIELDS_INVALID",
        resolution_status:"blocked",
      };
    }
    seen.add(memberId);
    normalized.push({
      member_id:memberId,
      display_name:String(player.display_name || player.name || "Oyuncu"),
      initiative_total:total,
      dex_score:dexScore,
      natural,
      dex_modifier:dexModifier,
      receipt_id:row.receipt_id,
    });
  }

  if (initiative.status === "pending") {
    return {
      ...initiative,
      results:normalized,
      npc_initiative_status:npcInitiativeStatus,
      resolution_status:npcNames.length
        ? "awaiting_gm_npc_initiative"
        : "waiting_for_s02_receipts",
      player_resolution_status:"waiting_for_s02_receipts",
    };
  }

  if (normalized.length !== rosterIds.length || seen.size !== expectedIds.length) {
    return {
      ...initiative,
      status:"rejected",
      error_code:"INITIATIVE_READY_RECEIPT_SET_INCOMPLETE",
      resolution_status:"blocked",
    };
  }

  // D&D 5e initiative: higher total first, then higher Dexterity score.
  // Equal totals and equal Dexterity remain unresolved for the GM; do not
  // invent a deterministic tie-break or silently use marker/player ordering.
  normalized.sort((a,b) =>
    b.initiative_total-a.initiative_total ||
    b.dex_score-a.dex_score ||
    a.member_id.localeCompare(b.member_id)
  );
  const groups = new Map<string, typeof normalized>();
  for (const row of normalized) {
    const key = row.initiative_total + ":" + row.dex_score;
    const group = groups.get(key) ?? [];
    group.push(row);
    groups.set(key,group);
  }
  const tieGroups = [...groups.entries()]
    .filter(([,group]) => group.length > 1)
    .map(([key,group],index) => ({
      tie_group_id:index+1,
      initiative_total:group[0].initiative_total,
      dex_score:group[0].dex_score,
      member_ids:group.map((row) => row.member_id),
      display_names:group.map((row) => row.display_name),
    }));

  let rank = 0;
  let previousKey = "";
  const orderPreview = normalized.map((row,index) => {
    const key = row.initiative_total + ":" + row.dex_score;
    if (index === 0 || key !== previousKey) rank = index + 1;
    previousKey = key;
    const tieGroup = tieGroups.find((group) => group.member_ids.includes(row.member_id));
    return { ...row, rank, tie_group_id:tieGroup?.tie_group_id ?? null };
  });

  return {
    ...initiative,
    results:normalized,
    order_preview:orderPreview,
    tie_groups:tieGroups,
    // Player-vs-player initiative ties are resolved by player agreement.
    // GM-controlled NPCs have a separate GM initiative state and cannot be
    // satisfied by player S-02 receipts. The combined order remains blocked.
    npc_initiative_status:npcInitiativeStatus,
    player_resolution_status:tieGroups.length
      ? "players_choose_order"
      : "ready_for_gm_confirmation",
    // NPCs are controlled by the GM and do not have player S-02 receipts.
    // Keep the combined turn order blocked until a separate GM initiative
    // decision/receipt path has been implemented and validated.
    resolution_status:npcNames.length
      ? "awaiting_gm_npc_initiative"
      : tieGroups.length ? "players_choose_order" : "ready_for_gm_confirmation",
  };
}

export function createHandler(deps: Dependencies = {}) {
  const env = deps.env ?? ((name: string) => Deno.env.get(name));
  const fetchImpl = deps.fetch ?? fetch;
  const now = deps.now ?? (() => Date.now());

  return async function handle(httpRequest: Request): Promise<Response> {
    if (httpRequest.method !== "POST") return errorResponse(405, "METHOD_NOT_ALLOWED");

    const enabled = env("GM_V5_CORE_01A_ENABLED") !== "false";
    if (!enabled) return errorResponse(403, "V5_FEATURE_DISABLED");

    const supabaseUrl = env("SUPABASE_URL") ?? "";
    const serviceKey = env("SUPABASE_SERVICE_ROLE_KEY") ?? "";
    if (!supabaseUrl || !serviceKey) return errorResponse(503, "OWNER_CONFIGURATION_MISSING");

    // New-format sb_secret_* keys are API keys, not JWTs. Internal Runtime calls
    // authenticate with the exact secret key in the apikey header; legacy
    // service_role JWTs remain accepted during migration.
    const suppliedApiKey = httpRequest.headers.get("apikey") ?? "";
    const legacyServiceRole = jwtRole(httpRequest.headers.get("authorization")) === "service_role";
    if (!legacyServiceRole && !constantTimeEqual(suppliedApiKey, serviceKey)) {
      return errorResponse(401, "SERVICE_CREDENTIAL_REQUIRED");
    }

    try {
      const raw = await readBody(httpRequest);
      const envelope = validateEnvelope(raw);
      const request = envelope.request;

      const canonicalDigest = await ownerRequestDigest(request);
      if (canonicalDigest !== request.request_digest) {
        return errorResponse(403, "OWNER_REQUEST_DIGEST_MISMATCH");
      }

      const recomputedScopeDigest = await digestJcs(scopeDigestInput(request));
      if (recomputedScopeDigest !== request.authorization_context.scope_digest) {
        return errorResponse(403, "OWNER_SCOPE_DIGEST_MISMATCH");
      }

      const keyData = await rpc(fetchImpl, supabaseUrl, serviceKey,
        "gm_v5_get_runtime_verification_key_v1", { p_key_id: envelope.attestation.key_id });
      if (!isRecord(keyData) || keyData.status === "not_found") {
        return errorResponse(403, "ATTESTATION_KEY_UNKNOWN");
      }
      if (typeof keyData.key_id !== "string" || typeof keyData.algorithm !== "string" ||
          !isRecord(keyData.public_jwk) || typeof keyData.status !== "string") {
        return errorResponse(503, "ATTESTATION_KEY_REGISTRY_INVALID");
      }

      const requiredCapability = envelope.action === "execute"
        ? "combat.encounter.create"
        : envelope.action === "resolve_initiative"
        ? "combat.initiative.resolve"
        : envelope.action === "apply_effects"
        ? "combat.effect.apply"
        : envelope.action === "apply_attack_receipt"
        ? "combat.attack.receipt.apply"
        : envelope.action === "apply_class_feature_receipt"
        ? "combat.class_feature.receipt.apply"
        : envelope.action === "apply_spell_receipt"
        ? "combat.spell.receipt.apply"
        : envelope.action === "advance_turn"
        ? "combat.turn.advance"
        : "combat.encounter.query";
      const verifiedClaims = await verifyRuntimeAttestation(
        envelope.attestation,
        [{
          keyId: keyData.key_id,
          algorithm: keyData.algorithm as "EdDSA" | "ES256",
          status: keyData.status as "active" | "overlap" | "revoked" | "retired",
          publicJwk: keyData.public_jwk as JsonWebKey,
          notBeforeMs: typeof keyData.not_before_ms === "number" ? keyData.not_before_ms : null,
          notAfterMs: typeof keyData.not_after_ms === "number" ? keyData.not_after_ms : null,
        } satisfies TrustedRuntimeKey],
        {
          audience: AUDIENCE,
          scopeDigest: request.authorization_context.scope_digest,
          commandId: request.command_id,
          operationId: request.operation_id,
          requestDigest: request.request_digest,
          actorId: request.actor_id,
          commandType: request.command_type,
          requiredCapability,
        },
        { nowMs: now() },
      );

      const auth = request.authorization_context;
      if (verifiedClaims.iss !== auth.issuer ||
          verifiedClaims.sub !== auth.subject ||
          verifiedClaims.aud !== auth.audience ||
          verifiedClaims.policy_version !== auth.policy_version ||
          verifiedClaims.scope_digest !== auth.scope_digest ||
          JSON.stringify(verifiedClaims.capabilities) !== JSON.stringify(auth.capabilities)) {
        return errorResponse(403, "ATTESTATION_AUTH_CONTEXT_MISMATCH");
      }


async function deterministicOperationUuid(seed: string): Promise<string> {
  const bytes = new TextEncoder().encode(seed);
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  const value = new Uint8Array(digest).slice(0, 16);
  value[6] = (value[6] & 0x0f) | 0x50;
  value[8] = (value[8] & 0x3f) | 0x80;
  const hex = Array.from(value, (byte) => byte.toString(16).padStart(2, "0")).join("");
  return hex.slice(0,8)+"-"+hex.slice(8,12)+"-"+hex.slice(12,16)+"-"+hex.slice(16,20)+"-"+hex.slice(20);
}

async function resolveInitiativeOperation(
  fetchImpl: Fetcher,
  supabaseUrl: string,
  serviceKey: string,
  request: OwnerRequest,
  gmUserId: string,
  now: () => number,
): Promise<AnyRecord> {
  const active = await rpc(fetchImpl,supabaseUrl,serviceKey,
    "gm_v5_get_active_encounter_v1",{
      p_room_id:request.room_id,p_world_id:request.world_id,p_campaign_id:request.campaign_id,
    });
  if (!isRecord(active) || active.status!=="found" || !isRecord(active.encounter)) {
    return {status:"not_found",error_code:"ACTIVE_ENCOUNTER_NOT_FOUND"};
  }
  const encounter=active.encounter;
  if(encounter.created_by!==gmUserId){
    return {status:"rejected",error_code:"INITIATIVE_GM_NOT_ENCOUNTER_OWNER"};
  }
  if(encounter.status==="active" && isRecord(encounter.initiative_state)){
    return {
      status:"duplicate",
      encounter,
      initiative_status:{
        status:"committed",
        resolution_status:"active",
        initiative_state:encounter.initiative_state,
        order_preview:encounter.initiative_state.order,
      },
    };
  }
  if(encounter.status!=="collecting_initiative" ||
     typeof encounter.encounter_id!=="string" ||
     !Number.isInteger(encounter.revision) || Number(encounter.revision)<1 ||
     !isRecord(encounter.roster_snapshot)){
    return {status:"conflict",error_code:"INITIATIVE_ENCOUNTER_NOT_COLLECTING"};
  }
  const players=Array.isArray(encounter.roster_snapshot.players)
    ? encounter.roster_snapshot.players.filter(isRecord) : [];
  const npcs=Array.isArray(encounter.roster_snapshot.npcs)
    ? encounter.roster_snapshot.npcs.filter(isRecord) : [];
  const npcIds=npcs.map(row=>typeof row.actor_id==="string"?row.actor_id:"");
  if(npcIds.length>8 || npcIds.some(id=>!/^npc:[a-z0-9][a-z0-9_-]{1,78}$/.test(id)) ||
     new Set(npcIds).size!==npcIds.length){
    return {status:"rejected",error_code:"ENCOUNTER_NPC_ROSTER_INVALID"};
  }
  const payload=request.payload;
  const drafts=payload && Array.isArray(payload.npc_profiles)?payload.npc_profiles:[];
  const draftIds=drafts.map(raw=>isRecord(raw)&&typeof raw.actorId==="string"?raw.actorId:"");
  if(draftIds.length!==npcIds.length || new Set(draftIds).size!==draftIds.length ||
     npcIds.some(id=>!draftIds.includes(id))){
    return {status:"rejected",error_code:"INITIATIVE_NPC_PROFILE_ROSTER_MISMATCH"};
  }

  let npcRead=await rpc(fetchImpl,supabaseUrl,serviceKey,
    "s02_get_npc_initiative_receipts_v1",{
      p_room_id:request.room_id,p_encounter_id:encounter.encounter_id,
    });
  if(!isRecord(npcRead)) return {status:"failure",error_code:"S02_NPC_RECEIPT_READ_INVALID"};

  const existingNpcReceiptIds=new Set(
    (Array.isArray(npcRead.results)?npcRead.results:[])
      .filter(isRecord).map(row=>String(row.actor_id||""))
  );
  for(const raw of drafts){
    if(!isRecord(raw)) return {status:"rejected",error_code:"INITIATIVE_NPC_PROFILE_DRAFT_INVALID"};
    const actorId=String(raw.actorId);
    if(existingNpcReceiptIds.has(actorId)) continue;

    const seed=await createApprovedNpcCombatProfile({
      roomId:request.room_id,
      gmUserId,
      actorId,
      profileRevision:1,
      approvedAt:new Date(now()).toISOString(),
      draft:{name:raw.name,entityKind:raw.entityKind,statBlock:raw.statBlock},
    });
    if(seed.status!=="ready"){
      return {status:"rejected",error_code:seed.error_code,details:seed.details??[]};
    }
    const revisionData=await rpc(fetchImpl,supabaseUrl,serviceKey,
      "gm_v5_get_npc_combat_profile_revision_v1",{
        p_room_id:request.room_id,
        p_encounter_id:encounter.encounter_id,
        p_gm_user_id:gmUserId,
        p_actor_id:actorId,
        p_profile_digest:seed.profile.contentDigest,
      });
    if(!isRecord(revisionData) ||
       !Number.isInteger(revisionData.next_revision) ||
       !["ready","existing"].includes(String(revisionData.status))){
      return {status:"rejected",error_code:"NPC_PROFILE_REVISION_LOOKUP_FAILED"};
    }
    let profile: AnyRecord;
    if(revisionData.status==="existing" && isRecord(revisionData.existing_profile)){
      profile=revisionData.existing_profile;
    }else{
      const built=await createApprovedNpcCombatProfile({
        roomId:request.room_id,
        gmUserId,
        actorId,
        profileRevision:Number(revisionData.next_revision),
        approvedAt:new Date(now()).toISOString(),
        draft:{name:raw.name,entityKind:raw.entityKind,statBlock:raw.statBlock},
      });
      if(built.status!=="ready"){
        return {status:"rejected",error_code:built.error_code,details:built.details??[]};
      }
      profile=built.profile as unknown as AnyRecord;
    }

    const subject=await buildNpcInitiativeSubject({
      encounterId:encounter.encounter_id,
      encounterRevision:encounter.revision,
      roomId:request.room_id,
      gmUserId,
      rosterActorIds:npcIds,
      actorId,
      profile,
    });
    if(subject.status!=="ready"){
      return {status:"rejected",error_code:subject.error_code,details:subject.details??[]};
    }
    if(revisionData.status!=="existing"){
      const saved=await rpc(fetchImpl,supabaseUrl,serviceKey,
        "gm_v5_put_npc_combat_profile_v1",{
          p_room_id:request.room_id,
          p_encounter_id:encounter.encounter_id,
          p_gm_user_id:gmUserId,
          p_profile:profile,
        });
      if(!isRecord(saved) || (saved.status!=="committed" && saved.status!=="duplicate")){
        return {status:"rejected",error_code:"NPC_PROFILE_PERSIST_FAILED",details:[JSON.stringify(saved)]};
      }
    }
    const operationId=await deterministicOperationUuid(
      request.operation_id+":npc-initiative:"+actorId
    );
    const rolled=await rpc(fetchImpl,supabaseUrl,serviceKey,
      "s02_roll_npc_initiative_v1",{
        p_room_id:request.room_id,
        p_encounter_id:encounter.encounter_id,
        p_encounter_revision:encounter.revision,
        p_gm_user_id:gmUserId,
        p_actor_id:subject.subject.actor_id,
        p_profile_revision:subject.subject.profile_revision,
        p_profile_digest:subject.subject.profile_digest,
        p_operation_id:operationId,
      });
    if(!isRecord(rolled) || (rolled.status!=="ready" && rolled.status!=="duplicate")){
      return {status:"rejected",error_code:"S02_NPC_INITIATIVE_ROLL_FAILED",details:[JSON.stringify(rolled)]};
    }
  }

  const [playerRead,finalNpcRead]=await Promise.all([
    rpc(fetchImpl,supabaseUrl,serviceKey,"s02_get_gm_initiative_receipts_v1",{
      p_room_id:request.room_id,
    }),
    rpc(fetchImpl,supabaseUrl,serviceKey,"s02_get_npc_initiative_receipts_v1",{
      p_room_id:request.room_id,p_encounter_id:encounter.encounter_id,
    }),
  ]);
  if(!isRecord(playerRead) || !isRecord(finalNpcRead)){
    return {status:"failure",error_code:"INITIATIVE_RECEIPT_PROJECTION_INVALID"};
  }
  if(playerRead.status!=="ready" || finalNpcRead.status!=="ready"){
    return {
      status:"pending",
      encounter,
      initiative_status:{
        status:"pending",
        resolution_status:"waiting_for_s02_receipts",
        player_receipts:playerRead,
        npc_receipts:finalNpcRead,
        pending_actor_ids:Array.isArray(finalNpcRead.missing_actor_ids)?finalNpcRead.missing_actor_ids:[],
      },
    };
  }
  const playerRows=(Array.isArray(playerRead.results)?playerRead.results:[])
    .filter(isRecord).map(row=>{
      const player=players.find(item=>item.actor_id===row.member_id);
      return {...row,display_name:String(player?.display_name||player?.name||row.member_id)};
    });
  const npcRows=(Array.isArray(finalNpcRead.results)?finalNpcRead.results:[])
    .filter(isRecord).map(row=>{
      const npc=npcs.find(item=>item.actor_id===row.actor_id);
      return {...row,display_name:String(npc?.display_name||npc?.name||row.actor_id)};
    });
  const resolution=resolveVerifiedInitiative({
    expectedPlayerIds:players.map(row=>String(row.actor_id||"")),
    expectedNpcActorIds:npcIds,
    playerReceipts:playerRows,
    npcReceipts:npcRows,
  });
  if(resolution.status==="blocked"){
    return {status:"rejected",error_code:resolution.error_code};
  }
  if(resolution.status==="awaiting_tiebreak"){
    return {
      status:"awaiting_tiebreak",
      encounter,
      initiative_status:{
        status:"ready",
        resolution_status:"awaiting_tiebreak",
        entry_count:resolution.entry_count,
        bands:resolution.bands,
        unresolved_ties:resolution.unresolved_ties,
        order_preview:resolution.bands.flatMap(band=>band.entries),
      },
    };
  }
  const order=resolution.bands.flatMap(band=>band.entries).map(entry=>({
    actor_id:entry.actor_id,
    actor_type:entry.actor_type,
    display_name:entry.display_name,
    natural:entry.natural,
    dex_score:entry.dex_score,
    dex_modifier:entry.dex_modifier,
    initiative_total:entry.initiative_total,
    receipt_id:entry.receipt_id,
  }));
  const committed=await rpc(fetchImpl,supabaseUrl,serviceKey,
    "gm_v5_commit_initiative_v1",{
      p_room_id:request.room_id,
      p_encounter_id:encounter.encounter_id,
      p_expected_revision:encounter.revision,
      p_gm_user_id:gmUserId,
      p_command_id:request.command_id,
      p_operation_id:request.operation_id,
      p_request_id:request.request_id,
      p_idempotency_key:request.idempotency_key,
      p_request_digest:request.request_digest,
      p_order:order,
    });
  if(!isRecord(committed)) return {status:"failure",error_code:"INITIATIVE_COMMIT_RESULT_INVALID"};
  const committedState=isRecord(committed.initiative_state)
    ? committed.initiative_state
    : isRecord(committed.receipt) && isRecord(committed.receipt.initiative_state)
    ? committed.receipt.initiative_state
    : null;
  if(committed.status==="awaiting_tiebreak"){
    return {
      status:"awaiting_tiebreak",encounter,
      initiative_status:{
        status:"ready",resolution_status:"awaiting_tiebreak",
        order_preview:order,tie_error:committed.error_code,
      },
    };
  }
  return {
    status:committed.status,
    commit_result:committed,
    encounter:{
      ...encounter,
      status:committed.status==="committed"?"active":encounter.status,
      revision:committed.resulting_revision??encounter.revision,
      initiative_state:committedState,
    },
    initiative_status:{
      status:committed.status==="committed"?"ready":committed.status,
      resolution_status:committed.status==="committed"?"active":"blocked",
      order_preview:order,
      initiative_state:committedState,
    },
  };
}

      if (envelope.action === "resolve_initiative") {
        const initiativeResult=await resolveInitiativeOperation(
          fetchImpl,supabaseUrl,serviceKey,request,auth.subject.slice(5),now
        );
        return jsonResponse(200,{
          contract_version:"GM_OWNER_RESULT_V1",
          ...initiativeResult,
        });
      }

      if (envelope.action === "advance_turn") {
        const payload=request.payload as AnyRecord;
        const turnResult=await rpc(fetchImpl,supabaseUrl,serviceKey,
          "gm_v5_advance_turn_v1",{
            p_room_id:request.room_id,
            p_world_id:request.world_id,
            p_campaign_id:request.campaign_id,
            p_encounter_id:payload.encounter_id,
            p_expected_revision:payload.expected_revision,
            p_gm_user_id:auth.subject.slice(5),
            p_command_id:request.command_id,
            p_operation_id:request.operation_id,
            p_request_id:request.request_id,
            p_idempotency_key:request.idempotency_key,
            p_request_digest:request.request_digest,
          });
        if(!isRecord(turnResult))return errorResponse(502,"COMBAT_TURN_ADVANCE_RESULT_INVALID");
        return jsonResponse(200,{contract_version:"GM_OWNER_RESULT_V1",...turnResult});
      }

      if (envelope.action === "query_opportunity_attacks") {
        const payload=request.payload as AnyRecord;
        const pending=await rpc(fetchImpl,supabaseUrl,serviceKey,
          "gm_v5_get_pending_opportunity_attacks_v1",{
            p_room_id:request.room_id,
            p_encounter_id:payload.encounter_id,
            p_gm_user_id:auth.subject.slice(5),
          });
        if(!isRecord(pending))return errorResponse(502,"COMBAT_OPPORTUNITY_ATTACK_QUERY_RESULT_INVALID");
        return jsonResponse(200,{contract_version:"GM_OWNER_RESULT_V1",...pending});
      }

      if (envelope.action === "resolve_opportunity_attack") {
        const payload=request.payload as AnyRecord;
        const resolved=await rpc(fetchImpl,supabaseUrl,serviceKey,
          "gm_v5_resolve_opportunity_attack_v1",{
            p_room_id:request.room_id,
            p_world_id:request.world_id,
            p_campaign_id:request.campaign_id,
            p_encounter_id:payload.encounter_id,
            p_expected_revision:payload.expected_revision,
            p_gm_user_id:auth.subject.slice(5),
            p_window_id:payload.window_id,
            p_decision:payload.decision,
          });
        if(!isRecord(resolved))return errorResponse(502,"COMBAT_OPPORTUNITY_ATTACK_RESOLVE_RESULT_INVALID");
        return jsonResponse(200,{contract_version:"GM_OWNER_RESULT_V1",...resolved});
      }

      if (envelope.action === "apply_attack_receipt") {
        const payload=request.payload as AnyRecord;
        const receiptResult=await rpc(fetchImpl,supabaseUrl,serviceKey,
          "gm_v5_apply_s02_weapon_attack_receipt_v1",{
            p_room_id:request.room_id,
            p_world_id:request.world_id,
            p_campaign_id:request.campaign_id,
            p_encounter_id:payload.encounter_id,
            p_expected_revision:payload.expected_revision,
            p_user_id:auth.subject.slice(5),
            p_member_id:request.actor_id.slice(7),
            p_command_id:request.command_id,
            p_operation_id:request.operation_id,
            p_request_id:request.request_id,
            p_idempotency_key:request.idempotency_key,
            p_request_digest:request.request_digest,
            p_receipt_id:payload.receipt_id,
          });
        if (!isRecord(receiptResult)) return errorResponse(502,"COMBAT_ATTACK_RECEIPT_RESULT_INVALID");
        return jsonResponse(200,{contract_version:"GM_OWNER_RESULT_V1",...receiptResult});
      }

      if (envelope.action === "apply_class_feature_receipt") {
        const payload=request.payload as AnyRecord;
        const featureKey=payload.feature_key === undefined ? "second_wind" : String(payload.feature_key);
        const rpcName=featureKey === "lay_on_hands"
          ? "gm_v5_apply_s02_lay_on_hands_receipt_v1"
          : featureKey === "barbarian_rage"
          ? "gm_v5_apply_s02_barbarian_rage_receipt_v1"
          : "gm_v5_apply_s02_second_wind_receipt_v1";
        const receiptResult=await rpc(fetchImpl,supabaseUrl,serviceKey,
          rpcName,{
            p_room_id:request.room_id,
            p_world_id:request.world_id,
            p_campaign_id:request.campaign_id,
            p_encounter_id:payload.encounter_id,
            p_expected_revision:payload.expected_revision,
            p_user_id:auth.subject.slice(5),
            p_member_id:request.actor_id.slice(7),
            p_command_id:request.command_id,
            p_operation_id:request.operation_id,
            p_request_id:request.request_id,
            p_idempotency_key:request.idempotency_key,
            p_request_digest:request.request_digest,
            p_receipt_id:payload.receipt_id,
          });
        if (!isRecord(receiptResult)) return errorResponse(502,"COMBAT_CLASS_FEATURE_RECEIPT_RESULT_INVALID");
        return jsonResponse(200,{contract_version:"GM_OWNER_RESULT_V1",...receiptResult});
      }

      if (envelope.action === "apply_spell_receipt") {
        const payload=request.payload as AnyRecord;
        const spellResult=await rpc(fetchImpl,supabaseUrl,serviceKey,
          "gm_v5_cast_spell_owner_v1",{
            p_room_id:request.room_id,
            p_world_id:request.world_id,
            p_campaign_id:request.campaign_id,
            p_encounter_id:payload.encounter_id,
            p_expected_revision:payload.expected_revision,
            p_expected_character_revision:payload.expected_character_revision,
            p_expected_turn_revision:payload.expected_turn_revision,
            p_gm_user_id:payload.gm_user_id,
            p_caster_member_id:request.actor_id.slice(7),
            p_command_id:request.command_id,
            p_operation_id:request.operation_id,
            p_request_id:request.request_id,
            p_idempotency_key:request.idempotency_key,
            p_request_digest:request.request_digest,
            p_spell_id:payload.spell_id,
            p_slot_level:payload.slot_level,
            p_components_validated:true,
            p_attack_results:[],
            p_effects:[],
            p_s02_receipt_id:payload.receipt_id,
          });
        if (!isRecord(spellResult)) return errorResponse(502,"COMBAT_SPELL_RECEIPT_RESULT_INVALID");
        return jsonResponse(200,{contract_version:"GM_OWNER_RESULT_V1",...spellResult});
      }

      if (envelope.action === "cast_spell") {
        const payload=request.payload as AnyRecord;
        let spellEnginePreflight: AnyRecord | null = null;
        let ownerEffects = payload.effects;
        let areaSaveReceiptId: string | null = null;
        let areaTargetActorIds: string[] | null = null;
        const hasAreaSaveReceipt = Array.isArray(payload.save_target_actor_ids);
        const hasSaveReceipt = typeof payload.save_target_member_id === "string";
        const hasAttackReceipt = payload.s02_receipt_id !== undefined && payload.s02_receipt_id !== null &&
          !hasSaveReceipt && !hasAreaSaveReceipt;
        if (hasAreaSaveReceipt && (hasSaveReceipt || payload.expected_target_state_revision !== undefined)) {
          return errorResponse(400,"SPELL_CAST_AREA_SAVE_FIELDS_CONFLICT");
        }
        if (hasAttackReceipt || hasSaveReceipt || hasAreaSaveReceipt) {
          if (typeof request.room_id !== "string" || typeof request.campaign_id !== "string") {
            return errorResponse(400,"SPELL_ENGINE_ROOM_OR_CAMPAIGN_REQUIRED");
          }
          const preflight = hasAreaSaveReceipt
            ? await preflightSpellAreaSaveCast(fetchImpl,supabaseUrl,serviceKey,{
                room_id:request.room_id,world_id:request.world_id,campaign_id:request.campaign_id,
                operation_id:request.operation_id,request_digest:request.request_digest,payload,
              })
            : hasSaveReceipt
              ? await preflightSpellSaveCast(fetchImpl,supabaseUrl,serviceKey,{
                  room_id:request.room_id,world_id:request.world_id,campaign_id:request.campaign_id,
                  operation_id:request.operation_id,request_digest:request.request_digest,payload,
                })
              : await preflightSpellCast(fetchImpl,supabaseUrl,serviceKey,{
                  room_id:request.room_id,world_id:request.world_id,campaign_id:request.campaign_id,
                  operation_id:request.operation_id,request_digest:request.request_digest,payload,
                });
          if (!isRecord(preflight) || preflight.ok !== true) {
            return jsonResponse(
              isRecord(preflight) && typeof preflight.status === "number" ? preflight.status : 409,
              {
                contract_version:"GM_OWNER_RESULT_V1",status:"rejected",
                error_code:isRecord(preflight) && typeof preflight.code === "string"
                  ? preflight.code : "SPELL_ENGINE_PREFLIGHT_REJECTED",
                message:isRecord(preflight) && typeof preflight.message === "string"
                  ? preflight.message : "Spell Engine/Resolver doğrulaması başarısız.",
              },
            );
          }
          if (hasAreaSaveReceipt) {
            if (typeof preflight.s02_area_receipt_id !== "string") {
              return errorResponse(409,"SPELL_ENGINE_AREA_SAVE_RECEIPT_ID_INVALID");
            }
            if (!Array.isArray(preflight.resolved_target_actor_ids) || preflight.resolved_target_actor_ids.length<1 ||
                preflight.resolved_target_actor_ids.length>100 || preflight.resolved_target_actor_ids.some((id: unknown)=>typeof id!=="string")) {
              return errorResponse(409,"SPELL_ENGINE_AREA_RESOLVED_TARGETS_INVALID");
            }
            areaSaveReceiptId = preflight.s02_area_receipt_id;
            areaTargetActorIds = preflight.resolved_target_actor_ids as string[];
          }
          if (hasAreaSaveReceipt || hasSaveReceipt) {
            const expectedLength = hasAreaSaveReceipt ? areaTargetActorIds!.length : 1;
            if (!Array.isArray(preflight.owner_effects) || preflight.owner_effects.length !== expectedLength) {
              return errorResponse(409,hasAreaSaveReceipt
                ? "SPELL_ENGINE_AREA_SAVE_EFFECT_SET_INVALID" : "SPELL_ENGINE_SAVE_EFFECT_SET_INVALID");
            }
            ownerEffects = preflight.owner_effects.map((effect: AnyRecord) => ({
              effect_id:effect.effect_id,target_actor_id:effect.target_actor_id,
              amount:effect.amount,damage_type:effect.damage_type,
            }));
          }
          if (isRecord(preflight.summary)) spellEnginePreflight=preflight.summary;
        }
        const spellResult=await rpc(fetchImpl,supabaseUrl,serviceKey,
          hasAreaSaveReceipt ? "gm_v5_cast_spell_area_save_owner_v1"
            : hasSaveReceipt ? "gm_v5_cast_spell_save_owner_v1" : "gm_v5_cast_spell_owner_v3",
          hasAreaSaveReceipt ? {
            p_room_id:request.room_id,p_world_id:request.world_id,p_campaign_id:request.campaign_id,
            p_encounter_id:payload.encounter_id,p_expected_revision:payload.expected_revision,
            p_expected_character_revision:payload.expected_character_revision,
            p_expected_turn_revision:payload.expected_turn_revision,p_gm_user_id:auth.subject.slice(5),
            p_caster_member_id:payload.caster_member_id,p_command_id:request.command_id,
            p_operation_id:request.operation_id,p_request_id:request.request_id,
            p_idempotency_key:request.idempotency_key,p_request_digest:request.request_digest,
            p_spell_id:payload.spell_id,p_slot_level:payload.slot_level,
            p_components_validated:payload.components_validated,
            p_target_actor_ids:areaTargetActorIds,
            p_s02_area_receipt_id:areaSaveReceiptId,
            p_effects:ownerEffects,
          } : hasSaveReceipt ? {
            p_room_id:request.room_id,p_world_id:request.world_id,p_campaign_id:request.campaign_id,
            p_encounter_id:payload.encounter_id,p_expected_revision:payload.expected_revision,
            p_expected_character_revision:payload.expected_character_revision,
            p_expected_turn_revision:payload.expected_turn_revision,p_gm_user_id:auth.subject.slice(5),
            p_caster_member_id:payload.caster_member_id,p_command_id:request.command_id,
            p_operation_id:request.operation_id,p_request_id:request.request_id,
            p_idempotency_key:request.idempotency_key,p_request_digest:request.request_digest,
            p_spell_id:payload.spell_id,p_slot_level:payload.slot_level,
            p_components_validated:payload.components_validated,
            p_target_member_id:payload.save_target_member_id,p_s02_save_receipt_id:payload.s02_receipt_id,
            p_effects:ownerEffects,
          } : {
            p_room_id:request.room_id,p_world_id:request.world_id,p_campaign_id:request.campaign_id,
            p_encounter_id:payload.encounter_id,p_expected_revision:payload.expected_revision,
            p_expected_character_revision:payload.expected_character_revision,
            p_expected_turn_revision:payload.expected_turn_revision,p_gm_user_id:auth.subject.slice(5),
            p_caster_member_id:payload.caster_member_id,p_command_id:request.command_id,
            p_operation_id:request.operation_id,p_request_id:request.request_id,
            p_idempotency_key:request.idempotency_key,p_request_digest:request.request_digest,
            p_spell_id:payload.spell_id,p_slot_level:payload.slot_level,
            p_components_validated:payload.components_validated,p_attack_results:payload.attack_results,
            p_effects:ownerEffects,p_s02_receipt_id:hasAttackReceipt ? payload.s02_receipt_id : null,
          });
        if (!isRecord(spellResult)) return errorResponse(502,"COMBAT_SPELL_CAST_RESULT_INVALID");
        return jsonResponse(200,{
          contract_version:"GM_OWNER_RESULT_V1",...spellResult,
          ...(spellEnginePreflight ? {spell_engine_preflight:spellEnginePreflight} : {}),
        });
      }
      if (envelope.action === "apply_effects") {
        const payload=request.payload as AnyRecord;
        const effectResult=await rpc(fetchImpl,supabaseUrl,serviceKey,
          "gm_v5_apply_combat_effects_v1",{
            p_room_id:request.room_id,
            p_world_id:request.world_id,
            p_campaign_id:request.campaign_id,
            p_encounter_id:payload.encounter_id,
            p_expected_revision:payload.expected_revision,
            p_gm_user_id:auth.subject.slice(5),
            p_command_id:request.command_id,
            p_operation_id:request.operation_id,
            p_request_id:request.request_id,
            p_idempotency_key:request.idempotency_key,
            p_request_digest:request.request_digest,
            p_effects:payload.effects,
          });
        if (!isRecord(effectResult)) return errorResponse(502,"COMBAT_EFFECT_RESULT_INVALID");
        return jsonResponse(200,{contract_version:"GM_OWNER_RESULT_V1",...effectResult});
      }

      const result = envelope.action === "execute"
        ? await rpc(fetchImpl, supabaseUrl, serviceKey, "gm_v5_create_encounter_v1", {
            p_room_id: request.room_id,
            p_world_id: request.world_id,
            p_campaign_id: request.campaign_id,
            p_actor_user_id: auth.subject.slice(5),
            p_command_id: request.command_id,
            p_operation_id: request.operation_id,
            p_request_id: request.request_id,
            p_idempotency_key: request.idempotency_key,
            p_request_digest: request.request_digest,
            p_expected_revision: null,
            p_npc_ids: [],
          })
        : envelope.action === "query_result"
        ? await rpc(fetchImpl, supabaseUrl, serviceKey, "gm_v5_query_result_v1", {
            p_room_id: request.room_id,
            p_command_id: request.command_id,
            p_idempotency_key: request.idempotency_key,
            p_request_digest: request.request_digest,
          })
        : await rpc(fetchImpl, supabaseUrl, serviceKey, "gm_v5_get_active_encounter_v1", {
            p_room_id: request.room_id,
            p_world_id: request.world_id,
            p_campaign_id: request.campaign_id,
          });

      if (!isRecord(result)) return errorResponse(502, "OWNER_RESULT_INVALID");

      // S-02 remains the owner of dice, permits and receipts. Combat only reads
      // its current verified initiative projection; it never trusts browser storage.
      if (envelope.action === "query_encounter" && result.status === "found") {
        const encounter = isRecord(result.encounter) ? result.encounter : null;
        const initiativeState = encounter && isRecord(encounter.initiative_state)
          ? encounter.initiative_state
          : null;
        if (encounter?.status === "active" && initiativeState) {
          result.initiative_status = {
            status: "ready",
            resolution_status: "active",
            player_resolution_status: "active",
            npc_initiative_status: { status: "committed" },
            order_preview: Array.isArray(initiativeState.order) ? initiativeState.order : [],
            initiative_state: initiativeState,
          };
          const combatState=await rpc(fetchImpl,supabaseUrl,serviceKey,
            "gm_v5_get_combatant_states_v1",{
              p_room_id:request.room_id,
              p_encounter_id:encounter.encounter_id,
              p_gm_user_id:auth.subject.slice(5),
            });
          if(isRecord(combatState)) result.combat_state=combatState;
        } else {
          try {
            const initiative = await rpc(
              fetchImpl,
              supabaseUrl,
              serviceKey,
              "s02_get_gm_initiative_receipts_v1",
              { p_room_id: request.room_id },
            );
            result.initiative_status = buildInitiativePreview(result,initiative);
          } catch (error) {
            const message = error instanceof Error ? error.message : "";
            if (message === "OWNER_DATABASE_404") {
              result.initiative_status = {
                status: "unavailable",
                reason: "S02_RECEIPT_API_NOT_INSTALLED",
              };
            } else {
              throw error;
            }
          }
        }
      }

      return jsonResponse(200, {
        contract_version: "GM_OWNER_RESULT_V1",
        ...result,
      });
    } catch (error) {
      const message = error instanceof Error ? error.message : "OWNER_REQUEST_FAILED";
      const status = message === "BODY_TOO_LARGE" ? 413 :
        message === "JSON_REQUIRED" ? 415 :
        message.startsWith("OWNER_DATABASE_") ? 503 :
        message.startsWith("OWNER_") ? 400 :
        message.startsWith("ATTESTATION_") ? 403 : 400;
      return errorResponse(status, message.replace(/[^A-Z0-9_]/g, "_").slice(0, 80));
    }
  };
}
