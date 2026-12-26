import { buildNpcInitiativeSubject } from "./gm-v5-npc-initiative.ts";
import {
  computeNpcCombatProfileDigest,
  type NpcCombatProfileV1,
} from "./npc-combat-profile.v1.ts";

const ROOM = "10000000-0000-4000-8000-000000000001";
const GM = "70000000-0000-4000-8000-000000000001";
const ENCOUNTER = "80000000-0000-4000-8000-000000000001";
const ACTOR = "npc:goblin-scout";

async function approvedProfile(dex: number, actorId = ACTOR): Promise<NpcCombatProfileV1> {
  const draft = {
    schemaVersion: 1 as const,
    roomId: ROOM,
    actorId,
    name: "Goblin İzci",
    entityKind: "npc" as const,
    ruleset: "dnd5e-2014" as const,
    statBlock: {
      size: "small",
      creatureType: "humanoid (goblinoid)",
      armorClass: 15,
      hitPoints: { current: 7, maximum: 7, temporary: 0 },
      hitDice: "2d6",
      abilityScores: { str: 8, dex, con: 10, int: 10, wis: 8, cha: 8 },
      savingThrowBonuses: {},
      skillBonuses: { stealth: 6 },
      proficiencyBonus: 2,
      speed: { walk: 30 },
      senses: { darkvision: 60, passivePerception: 9 },
      challengeRating: "1/4",
      passivePerception: 9,
      traits: [],
      actions: [],
    },
    provenance: {
      kind: "gm_authored" as const,
      sourceTitle: "GM tarafından oluşturuldu",
      sourcePage: null,
      referenceId: null,
      sourceDigest: null,
      ruleset: "dnd5e-2014" as const,
      notes: "CORE-01A test profili",
    },
    revision: 7,
    approval: {
      status: "draft" as const,
      approvedBy: null,
      approvedAt: null,
      approvedDigest: null,
    },
  };
  const contentDigest = await computeNpcCombatProfileDigest(draft as unknown as NpcCombatProfileV1);
  return {
    ...draft,
    contentDigest,
    approval: {
      status: "approved",
      approvedBy: GM,
      approvedAt: "2026-12-26T10:00:00.000Z",
      approvedDigest: contentDigest,
    },
  };
}

function args(profile: unknown, overrides: Record<string, unknown> = {}) {
  return {
    encounterId: ENCOUNTER,
    encounterRevision: 3,
    roomId: ROOM,
    gmUserId: GM,
    rosterActorIds: [ACTOR],
    actorId: ACTOR,
    profile,
    ...overrides,
  };
}

Deno.test("NPC initiative subject requires GM-approved, digest-bound A16.16 profile", async () => {
  const profile = await approvedProfile(14);
  const result = await buildNpcInitiativeSubject(args(profile));
  if (result.status !== "ready") throw new Error(JSON.stringify(result));
  const s = result.subject;
  if (s.dex_score !== 14 || s.dex_modifier !== 2 ||
      s.encounter_revision !== 3 || s.profile_revision !== 7 ||
      s.profile_digest !== profile.contentDigest ||
      s.formula !== "1d20 + DEX" || s.dice_authority !== "S02_DICE_OWNER") {
    throw new Error("NPC initiative subject is not bound to approved profile and revisions");
  }
  if ("natural" in s || "total" in s || "receipt_id" in s) {
    throw new Error("Plan fabricated a dice result or receipt");
  }
});

Deno.test("NPC initiative subject rejects actors outside the immutable encounter roster", async () => {
  const result = await buildNpcInitiativeSubject(args(await approvedProfile(14), {
    rosterActorIds: ["npc:bandit"],
  }));
  if (result.status !== "blocked" || result.error_code !== "NPC_INITIATIVE_ACTOR_NOT_IN_ENCOUNTER") {
    throw new Error("Out-of-encounter NPC was accepted");
  }
});

Deno.test("NPC initiative subject rejects unapproved, retired, cross-room and digest-mutated profiles", async () => {
  const approved = await approvedProfile(14);
  const draft = structuredClone(approved);
  draft.approval = { status: "draft", approvedBy: null, approvedAt: null, approvedDigest: null };
  const retired = structuredClone(approved);
  retired.approval.status = "retired";
  const crossRoom = structuredClone(approved);
  crossRoom.roomId = "20000000-0000-4000-8000-000000000002";
  const mutated = structuredClone(approved);
  (mutated.statBlock.abilityScores as Record<string, unknown>).dex = 18;

  for (const profile of [draft, retired, crossRoom, mutated]) {
    const result = await buildNpcInitiativeSubject(args(profile));
    if (result.status !== "blocked") throw new Error("Unapproved or mutated profile was accepted");
  }
  const wrongApprover = structuredClone(approved);
  wrongApprover.approval.approvedBy = "90000000-0000-4000-8000-000000000009";
  const approvalResult = await buildNpcInitiativeSubject(args(wrongApprover));
  if (approvalResult.status !== "blocked" || approvalResult.error_code !== "NPC_INITIATIVE_PROFILE_GM_APPROVAL_MISMATCH") {
    throw new Error("Profile approved by another principal was accepted");
  }
});

Deno.test("NPC initiative subject rejects missing/out-of-range DEX and actor mismatch", async () => {
  for (const dex of [0, 31, 10.5]) {
    const result = await buildNpcInitiativeSubject(args(await approvedProfile(dex)));
    if (result.status !== "blocked") throw new Error("Invalid DEX " + dex + " was accepted");
  }
  const mismatch = await buildNpcInitiativeSubject(args(await approvedProfile(14, "npc:other")));
  if (mismatch.status !== "blocked" || mismatch.error_code !== "NPC_INITIATIVE_PROFILE_ACTOR_MISMATCH") {
    throw new Error("A profile for another NPC was accepted");
  }
});
