// Canonical A16.16 combatant -> V5 NPC initiative subject adapter.
// This module validates stat provenance only. It NEVER rolls dice, creates receipts,
// chooses order, or authorizes a GM action. The combatant SQL package remains
// PROPOSED / NOT DEPLOYABLE until its room/GM DB contract is verified.

export interface NpcInitiativeSubject {
  actor_id: string;
  display_name: string;
  encounter_id: string;
  encounter_revision: number;
  combatant_revision: number;
  dex_score: number;
  dex_modifier: number;
  stat_source: "a16.16.combatant.v1";
}

export type NpcInitiativeSubjectResult =
  | { status: "ready"; subject: NpcInitiativeSubject }
  | { status: "blocked"; error_code: string };

function record(value: unknown): Record<string, unknown> | null {
  return value !== null && typeof value === "object" && !Array.isArray(value)
    ? value as Record<string, unknown>
    : null;
}

function integer(value: unknown, min: number, max: number): value is number {
  return typeof value === "number" && Number.isInteger(value) && value >= min && value <= max;
}

export function buildNpcInitiativeSubject(input: {
  encounterId: unknown;
  encounterRevision: unknown;
  rosterActorIds: unknown;
  actorId: unknown;
  combatant: unknown;
}): NpcInitiativeSubjectResult {
  if (typeof input.encounterId !== "string" ||
      !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(input.encounterId) ||
      !integer(input.encounterRevision, 1, 2147483647)) {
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

  const combatant = record(input.combatant);
  if (!combatant || combatant.schemaVersion !== 1 || combatant.actorId !== input.actorId ||
      !integer(combatant.revision, 0, 2147483647) ||
      !["npc", "monster", "summon"].includes(String(combatant.entityKind))) {
    return { status: "blocked", error_code: "NPC_COMBATANT_RECORD_INVALID" };
  }
  const lifecycle = record(combatant.lifecycle);
  if (!lifecycle || lifecycle.state !== "active") {
    return { status: "blocked", error_code: "NPC_COMBATANT_NOT_ACTIVE" };
  }
  const statBlock = record(combatant.statBlock);
  const abilityScores = statBlock && record(statBlock.abilityScores);
  const dex = abilityScores?.dex;
  if (!integer(dex, 1, 30)) {
    return { status: "blocked", error_code: "NPC_DEX_STAT_MISSING_OR_INVALID" };
  }

  return {
    status: "ready",
    subject: {
      actor_id: input.actorId,
      display_name: typeof combatant.name === "string" ? combatant.name.slice(0, 100) : input.actorId,
      encounter_id: input.encounterId,
      encounter_revision: input.encounterRevision,
      combatant_revision: combatant.revision,
      dex_score: dex,
      dex_modifier: Math.floor((dex - 10) / 2),
      stat_source: "a16.16.combatant.v1",
    },
  };
}
