// V5 adapter from the immutable encounter NPC roster to the GM-approved
// A16.16 combat profile. It creates a roll PLAN only; dice and receipts belong
// to the S-02 Dice Owner and are deliberately not implemented here.
import { buildNpcInitiativePlanV1 } from "./npc-combat-profile.v1.ts";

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
