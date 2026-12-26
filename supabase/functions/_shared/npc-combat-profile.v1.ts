import "../../../GM_MASASI_A16_16_ORTAK_SAVASCI_MOTORU/src/combatant-engine.v1.js";
import { digestJcs } from "./gm-v5-canonical.ts";

export type NpcProfileStatus = "draft" | "approved" | "retired";
export type NpcProfileSourceKind =
  | "official_2014"
  | "gm_authored"
  | "campaign_homebrew"
  | "verified_import";

export interface NpcCombatProfileV1 {
  schemaVersion: 1;
  roomId: string;
  actorId: string;
  name: string;
  entityKind: "npc" | "monster" | "summon";
  ruleset: "dnd5e-2014";
  statBlock: Record<string, unknown>;
  provenance: {
    kind: NpcProfileSourceKind;
    sourceTitle: string;
    sourcePage: string | null;
    referenceId: string | null;
    sourceDigest: string | null;
    ruleset: "dnd5e-2014";
    notes: string | null;
  };
  revision: number;
  contentDigest: string;
  approval: {
    status: NpcProfileStatus;
    approvedBy: string | null;
    approvedAt: string | null;
    approvedDigest: string | null;
  };
}

export interface NpcInitiativePlanV1 {
  protocol: "NPC_INITIATIVE_PLAN_V1";
  actorId: string;
  encounterId: string;
  profileRevision: number;
  profileDigest: string;
  dexScore: number;
  dexModifier: number;
  formula: "1d20 + DEX";
  diceAuthority: "S02_DICE_OWNER";
  rollRequired: true;
}

export interface ProfileValidation {
  valid: boolean;
  errors: string[];
}

type CombatantEngineApi = {
  abilityModifier(score: number): number;
  createCombatantRecord(input: Record<string, unknown>):
    | { ok: true; combatant: Record<string, unknown> }
    | { ok: false; errors: string[] };
};

declare global {
  // A16.16 UMD module installs the canonical validator in Deno's global scope.
  var GMCombatantEngineV1: CombatantEngineApi | undefined;
}

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const DIGEST_RE = /^sha256:[0-9a-f]{64}$/;
const ACTOR_RE = /^npc:[a-z0-9][a-z0-9_-]{1,78}$/;

const PROFILE_KEYS = [
  "schemaVersion","roomId","actorId","name","entityKind","ruleset",
  "statBlock","provenance","revision","contentDigest","approval",
] as const;
const PROVENANCE_KEYS = [
  "kind","sourceTitle","sourcePage","referenceId","sourceDigest","ruleset","notes",
] as const;
const APPROVAL_KEYS = ["status","approvedBy","approvedAt","approvedDigest"] as const;

function isRecord(value: unknown): value is Record<string, unknown> {
  return Boolean(value) && typeof value === "object" && !Array.isArray(value);
}

function exactKeys(value: Record<string, unknown>, keys: readonly string[]): boolean {
  return Object.keys(value).length === keys.length && Object.keys(value).every((key) => keys.includes(key));
}

function validNullableString(value: unknown, maxLength: number): boolean {
  return value === null || (typeof value === "string" && value.length <= maxLength);
}

export function npcCombatProfileDigestInput(
  profile: Pick<NpcCombatProfileV1,
    "schemaVersion"|"roomId"|"actorId"|"name"|"entityKind"|"ruleset"|"statBlock"|"provenance">,
): Record<string, unknown> {
  return {
    schema_version: profile.schemaVersion,
    room_id: profile.roomId,
    actor_id: profile.actorId,
    name: profile.name,
    entity_kind: profile.entityKind,
    ruleset: profile.ruleset,
    stat_block: profile.statBlock,
    provenance: profile.provenance,
  };
}

export async function computeNpcCombatProfileDigest(
  profile: Pick<NpcCombatProfileV1,
    "schemaVersion"|"roomId"|"actorId"|"name"|"entityKind"|"ruleset"|"statBlock"|"provenance">,
): Promise<string> {
  return await digestJcs(npcCombatProfileDigestInput(profile));
}

function validateA16StatBlock(
  actorId: string,
  name: string,
  entityKind: "npc"|"monster"|"summon",
  statBlock: Record<string, unknown>,
): string[] {
  const engine = globalThis.GMCombatantEngineV1;
  if (!engine || typeof engine.createCombatantRecord !== "function") {
    return ["A16.16 ortak savaşçı doğrulayıcısı yüklenemedi."];
  }
  const normalized = engine.createCombatantRecord({
    actorId,
    name,
    entityKind,
    disposition: "neutral",
    awareOfParty: false,
    statBlock,
    defenses: {
      damageResistances: [],
      damageImmunities: [],
      damageVulnerabilities: [],
      conditionImmunities: [],
    },
    metadata: {},
  });
  return normalized.ok ? [] : normalized.errors;
}

export async function validateNpcCombatProfileV1(
  value: unknown,
  options: { requireApproved?: boolean } = {},
): Promise<ProfileValidation> {
  const errors: string[] = [];
  if (!isRecord(value)) return { valid: false, errors: ["Profil nesne olmalı."] };
  if (!exactKeys(value, PROFILE_KEYS)) errors.push("Profil alan kümesi NPC_COMBAT_PROFILE_V1 ile eşleşmiyor.");
  if (value.schemaVersion !== 1) errors.push("schemaVersion 1 olmalı.");
  if (typeof value.roomId !== "string" || !UUID_RE.test(value.roomId)) errors.push("roomId UUID olmalı.");
  if (typeof value.actorId !== "string" || !ACTOR_RE.test(value.actorId)) errors.push("actorId npc:<slug> biçiminde olmalı.");
  if (typeof value.name !== "string" || value.name.trim().length < 1 || value.name.length > 100) errors.push("name 1–100 karakter olmalı.");
  if (!["npc","monster","summon"].includes(String(value.entityKind))) errors.push("entityKind npc/monster/summon olmalı.");
  if (value.ruleset !== "dnd5e-2014") errors.push("Yalnızca D&D 5e 2014 stat bloğu kabul edilir.");

  let provenanceOk = false;
  if (!isRecord(value.provenance)) {
    errors.push("provenance nesne olmalı.");
  } else {
    const provenance = value.provenance;
    provenanceOk = exactKeys(provenance, PROVENANCE_KEYS);
    if (!provenanceOk) errors.push("provenance alan kümesi geçersiz.");
    if (!["official_2014","gm_authored","campaign_homebrew","verified_import"].includes(String(provenance.kind))) {
      errors.push("provenance.kind geçersiz.");
    }
    if (typeof provenance.sourceTitle !== "string" || !provenance.sourceTitle.trim() || provenance.sourceTitle.length > 160) {
      errors.push("provenance.sourceTitle gerekli.");
    }
    if (!validNullableString(provenance.sourcePage,40)) errors.push("provenance.sourcePage geçersiz.");
    if (!validNullableString(provenance.referenceId,160)) errors.push("provenance.referenceId geçersiz.");
    if (!validNullableString(provenance.notes,1000)) errors.push("provenance.notes geçersiz.");
    if (provenance.sourceDigest !== null &&
        (typeof provenance.sourceDigest !== "string" || !DIGEST_RE.test(provenance.sourceDigest))) {
      errors.push("provenance.sourceDigest sha256 digest veya null olmalı.");
    }
    if (provenance.ruleset !== "dnd5e-2014") errors.push("Kaynak provenance 2014 kuralları belirtmeli.");
    if (provenance.kind === "official_2014" &&
        (typeof provenance.sourcePage !== "string" || !provenance.sourcePage.trim())) {
      errors.push("Resmî 2014 kaynaklarında sourcePage zorunlu.");
    }
  }

  if (!isRecord(value.statBlock)) {
    errors.push("statBlock nesne olmalı.");
  } else if (typeof value.actorId === "string" && typeof value.name === "string" &&
             ["npc","monster","summon"].includes(String(value.entityKind))) {
    errors.push(...validateA16StatBlock(
      value.actorId,value.name,value.entityKind as "npc"|"monster"|"summon",value.statBlock,
    ));
  }

  if (!Number.isInteger(value.revision) || Number(value.revision) < 1) errors.push("revision 1 veya büyük olmalı.");
  if (typeof value.contentDigest !== "string" || !DIGEST_RE.test(value.contentDigest)) {
    errors.push("contentDigest sha256:<hex> biçiminde olmalı.");
  } else if (provenanceOk && isRecord(value.statBlock) &&
             typeof value.roomId === "string" && typeof value.actorId === "string" &&
             typeof value.name === "string") {
    const expected = await computeNpcCombatProfileDigest(value as unknown as NpcCombatProfileV1);
    if (expected !== value.contentDigest) errors.push("contentDigest statBlock/provenance içeriğiyle eşleşmiyor.");
  }

  if (!isRecord(value.approval)) {
    errors.push("approval nesne olmalı.");
  } else {
    const approval = value.approval;
    if (!exactKeys(approval, APPROVAL_KEYS)) errors.push("approval alan kümesi geçersiz.");
    if (!["draft","approved","retired"].includes(String(approval.status))) errors.push("approval.status geçersiz.");
    if (approval.approvedBy !== null &&
        (typeof approval.approvedBy !== "string" || !UUID_RE.test(approval.approvedBy))) {
      errors.push("approval.approvedBy UUID veya null olmalı.");
    }
    if (approval.approvedAt !== null &&
        (typeof approval.approvedAt !== "string" || !Number.isFinite(Date.parse(approval.approvedAt)))) {
      errors.push("approval.approvedAt tarih veya null olmalı.");
    }
    if (approval.approvedDigest !== null &&
        (typeof approval.approvedDigest !== "string" || !DIGEST_RE.test(approval.approvedDigest))) {
      errors.push("approval.approvedDigest SHA-256 veya null olmalı.");
    }
    if (approval.status === "approved") {
      if (typeof approval.approvedBy !== "string" ||
          typeof approval.approvedAt !== "string" ||
          typeof approval.approvedDigest !== "string" ||
          approval.approvedDigest !== value.contentDigest) {
        errors.push("approved profil mevcut contentDigest için GM onayına bağlı olmalı.");
      }
    }
    if (approval.status === "draft" &&
        (approval.approvedBy !== null || approval.approvedAt !== null || approval.approvedDigest !== null)) {
      errors.push("draft profilde approval alanları null olmalı.");
    }
    if (options.requireApproved && approval.status !== "approved") {
      errors.push("NPC savaş profili GM tarafından onaylanmamış.");
    }
  }

  return { valid: errors.length === 0, errors };
}

export async function buildNpcInitiativePlanV1(
  profile: unknown,
  encounter: { encounterId: string; roomId: string; revision: number },
): Promise<{ ok: true; plan: NpcInitiativePlanV1 } | { ok: false; errors: string[] }> {
  const validation = await validateNpcCombatProfileV1(profile,{requireApproved:true});
  if (!validation.valid || !isRecord(profile) || !isRecord(profile.statBlock) ||
      !isRecord(profile.statBlock.abilityScores)) {
    return { ok:false,errors:validation.errors };
  }
  if (!UUID_RE.test(encounter.encounterId) || !UUID_RE.test(encounter.roomId) ||
      !Number.isInteger(encounter.revision) || encounter.revision < 1) {
    return { ok:false,errors:["Encounter kimliği/revision geçersiz."] };
  }
  if (profile.roomId !== encounter.roomId) {
    return { ok:false,errors:["NPC profili encounter odasıyla eşleşmiyor."] };
  }

  const engine=globalThis.GMCombatantEngineV1!;
  const dexScore=profile.statBlock.abilityScores.dex;
  if (typeof dexScore !== "number" || !Number.isInteger(dexScore) || dexScore < 1 || dexScore > 30) {
    return { ok:false,errors:["NPC DEX skoru eksik veya geçersiz."] };
  }

  return {
    ok:true,
    plan:{
      protocol:"NPC_INITIATIVE_PLAN_V1",
      actorId:String(profile.actorId),
      encounterId:encounter.encounterId,
      profileRevision:Number(profile.revision),
      profileDigest:String(profile.contentDigest),
      dexScore,
      dexModifier:engine.abilityModifier(dexScore),
      formula:"1d20 + DEX",
      diceAuthority:"S02_DICE_OWNER",
      rollRequired:true,
    },
  };
}
