// V5 adapter from the immutable encounter NPC roster to the GM-approved
// A16.16 combat profile. It creates a roll PLAN only; dice and receipts belong
// to the S-02 Dice Owner and are deliberately not implemented here.
import {
  buildNpcInitiativePlanV1,
  computeNpcCombatProfileDigest,
  validateNpcCombatProfileV1,
  type NpcCombatProfileV1,
} from "./npc-combat-profile.v1.ts";


export type ApprovedNpcProfileResult =
  | { status: "ready"; profile: NpcCombatProfileV1 }
  | { status: "blocked"; error_code: string; details?: string[] };

/** Build a GM-attested profile from explicitly supplied A16.16 statistics. No stat is inferred. */
export async function createApprovedNpcCombatProfile(input: {
  roomId: unknown;
  gmUserId: unknown;
  actorId: unknown;
  profileRevision: unknown;
  approvedAt: unknown;
  draft: unknown;
}): Promise<ApprovedNpcProfileResult> {
  if (typeof input.roomId !== "string" ||
      typeof input.gmUserId !== "string" ||
      typeof input.actorId !== "string" ||
      !/^npc:[a-z0-9][a-z0-9_-]{1,78}$/.test(input.actorId) ||
      !Number.isInteger(input.profileRevision) || Number(input.profileRevision) < 1 ||
      typeof input.approvedAt !== "string" || !Number.isFinite(Date.parse(input.approvedAt))) {
    return { status: "blocked", error_code: "NPC_PROFILE_APPROVAL_CONTEXT_INVALID" };
  }
  if (!input.draft || typeof input.draft !== "object" || Array.isArray(input.draft)) {
    return { status: "blocked", error_code: "NPC_PROFILE_DRAFT_INVALID" };
  }
  const draft = input.draft as Record<string, unknown>;
  const allowed = ["name", "entityKind", "statBlock"];
  if (Object.keys(draft).some((key) => !allowed.includes(key)) ||
      typeof draft.name !== "string" || !draft.name.trim() || draft.name.length > 100 ||
      !["npc", "monster", "summon"].includes(String(draft.entityKind)) ||
      !draft.statBlock || typeof draft.statBlock !== "object" || Array.isArray(draft.statBlock)) {
    return { status: "blocked", error_code: "NPC_PROFILE_DRAFT_INVALID" };
  }
  const profileBase = {
    schemaVersion: 1 as const,
    roomId: input.roomId,
    actorId: input.actorId,
    name: draft.name.trim(),
    entityKind: draft.entityKind as "npc" | "monster" | "summon",
    ruleset: "dnd5e-2014" as const,
    statBlock: draft.statBlock as Record<string, unknown>,
    provenance: {
      kind: "gm_authored" as const,
      sourceTitle: "GM tarafından onaylanan savaş profili",
      sourcePage: null,
      referenceId: null,
      sourceDigest: null,
      ruleset: "dnd5e-2014" as const,
      notes: "A16.16 kanonik savaşçı şeması; GM tarafından açıkça girildi.",
    },
  };
  const contentDigest = await computeNpcCombatProfileDigest(profileBase);
  const profile: NpcCombatProfileV1 = {
    ...profileBase,
    revision: Number(input.profileRevision),
    contentDigest,
    approval: {
      status: "approved",
      approvedBy: input.gmUserId,
      approvedAt: input.approvedAt,
      approvedDigest: contentDigest,
    },
  };
  const validation = await validateNpcCombatProfileV1(profile, { requireApproved: true });
  if (!validation.valid) {
    return {
      status: "blocked",
      error_code: "NPC_PROFILE_A16_16_VALIDATION_FAILED",
      details: validation.errors,
    };
  }
  return { status: "ready", profile };
}

export interface NpcInitiativeSubject {
  actor_id: string;
  display_name: string;
  encounter_id: string;
  encounter_revision: number;
  profile_revision: number;
  profile_digest: string;
  dex_score: number;
  dex_modifier: number;
  formula: "1d20 + DEX";
  dice_authority: "S02_DICE_OWNER";
}

export type NpcInitiativeSubjectResult =
  | { status: "ready"; subject: NpcInitiativeSubject }
  | { status: "blocked"; error_code: string; details?: string[] };

export async function buildNpcInitiativeSubject(input: {
  encounterId: unknown;
  encounterRevision: unknown;
  roomId: unknown;
  gmUserId: unknown;
  rosterActorIds: unknown;
  actorId: unknown;
  profile: unknown;
}): Promise<NpcInitiativeSubjectResult> {
  if (typeof input.encounterId !== "string" ||
      typeof input.roomId !== "string" ||
      !Number.isInteger(input.encounterRevision) ||
      Number(input.encounterRevision) < 1) {
    return { status: "blocked", error_code: "NPC_INITIATIVE_ENCOUNTER_REVISION_INVALID" };
  }
  if (!Array.isArray(input.rosterActorIds) ||
      input.rosterActorIds.length < 1 || input.rosterActorIds.length > 8 ||
      input.rosterActorIds.some((id) => typeof id !== "string") ||
      new Set(input.rosterActorIds).size !== input.rosterActorIds.length) {
    return { status: "blocked", error_code: "NPC_INITIATIVE_ROSTER_INVALID" };
  }
  if (typeof input.actorId !== "string" ||
      !/^npc:[a-z0-9][a-z0-9_-]{1,78}$/.test(input.actorId) ||
      !input.rosterActorIds.includes(input.actorId)) {
    return { status: "blocked", error_code: "NPC_INITIATIVE_ACTOR_NOT_IN_ENCOUNTER" };
  }

  const planned = await buildNpcInitiativePlanV1(input.profile, {
    encounterId: input.encounterId,
    roomId: input.roomId,
    revision: Number(input.encounterRevision),
  });
  if (!planned.ok) {
    return {
      status: "blocked",
      error_code: "NPC_INITIATIVE_PROFILE_NOT_APPROVED",
      details: planned.errors,
    };
  }
  if (planned.plan.actorId !== input.actorId) {
    return { status: "blocked", error_code: "NPC_INITIATIVE_PROFILE_ACTOR_MISMATCH" };
  }

  const profile = input.profile as Record<string, unknown>;
  const approval = profile.approval as Record<string, unknown>;
  if (typeof input.gmUserId !== "string" || approval.approvedBy !== input.gmUserId) {
    return { status: "blocked", error_code: "NPC_INITIATIVE_PROFILE_GM_APPROVAL_MISMATCH" };
  }
  return {
    status: "ready",
    subject: {
      actor_id: planned.plan.actorId,
      display_name: typeof profile.name === "string" ? profile.name : planned.plan.actorId,
      encounter_id: planned.plan.encounterId,
      encounter_revision: Number(input.encounterRevision),
      profile_revision: planned.plan.profileRevision,
      profile_digest: planned.plan.profileDigest,
      dex_score: planned.plan.dexScore,
      dex_modifier: planned.plan.dexModifier,
      formula: planned.plan.formula,
      dice_authority: planned.plan.diceAuthority,
    },
  };
}
