import { buildNpcInitiativeSubject } from "./gm-v5-npc-initiative.ts";

const ENCOUNTER = "a3000000-0000-4000-8000-000000000001";
const ACTOR = "npc:goblin-scout";

function combatant(overrides: Record<string, unknown> = {}) {
  return {
    schemaVersion: 1,
    actorId: ACTOR,
    name: "Goblin Scout",
    entityKind: "monster",
    disposition: "hostile",
    awareOfParty: true,
    statBlock: {
      armorClass: 15,
      hitPoints: { current: 7, maximum: 7, temporary: 0 },
      abilityScores: { str: 8, dex: 14, con: 10, int: 10, wis: 8, cha: 8 },
      savingThrowBonuses: {},
      speed: { walk: 30 },
    },
    defenses: {
      damageResistances: [],
      damageImmunities: [],
      damageVulnerabilities: [],
      conditionImmunities: [],
    },
    conditions: [],
    activeEffects: [],
    resources: [],
    lifecycle: { state: "active", zeroHpPolicy: "dead", removedAtGameTimeSeconds: null },
    metadata: {
      loreNpcKey: null, sourceBook: null, sourcePage: null, notes: "",
      createdByMemberId: null, updatedByMemberId: null,
    },
    revision: 7,
    ...overrides,
  };
}

Deno.test("NPC initiative subject derives DEX only from canonical active combatant v1", () => {
  const result = buildNpcInitiativeSubject({
    encounterId: ENCOUNTER,
    encounterRevision: 3,
    rosterActorIds: [ACTOR],
    actorId: ACTOR,
    combatant: combatant(),
  });
  if (result.status !== "ready") throw new Error(JSON.stringify(result));
  if (result.subject.dex_score !== 14 || result.subject.dex_modifier !== 2 ||
      result.subject.combatant_revision !== 7 || result.subject.encounter_revision !== 3 ||
      result.subject.stat_source !== "a16.16.combatant.v1") {
    throw new Error("Canonical NPC initiative subject was not derived correctly");
  }
});

Deno.test("NPC initiative subject rejects actors outside the immutable encounter roster", () => {
  const result = buildNpcInitiativeSubject({
    encounterId: ENCOUNTER,
    encounterRevision: 3,
    rosterActorIds: ["npc:bandit"],
    actorId: ACTOR,
    combatant: combatant(),
  });
  if (result.status !== "blocked" || result.error_code !== "NPC_INITIATIVE_ACTOR_NOT_IN_ENCOUNTER") {
    throw new Error("Out-of-encounter NPC was accepted");
  }
});

Deno.test("NPC initiative subject rejects missing DEX instead of inventing a modifier", () => {
  const value = combatant();
  const statBlock = value.statBlock as Record<string, unknown>;
  statBlock.abilityScores = { str: 8, con: 10, int: 10, wis: 8, cha: 8 };
  const result = buildNpcInitiativeSubject({
    encounterId: ENCOUNTER,
    encounterRevision: 3,
    rosterActorIds: [ACTOR],
    actorId: ACTOR,
    combatant: value,
  });
  if (result.status !== "blocked" || result.error_code !== "NPC_DEX_STAT_MISSING_OR_INVALID") {
    throw new Error("Missing NPC DEX was accepted");
  }
});

Deno.test("NPC initiative subject rejects inactive or malformed combatant revisions", () => {
  for (const candidate of [
    combatant({ lifecycle: { state: "dead" } }),
    combatant({ revision: -1 }),
    combatant({ actorId: "npc:other" }),
  ]) {
    const result = buildNpcInitiativeSubject({
      encounterId: ENCOUNTER,
      encounterRevision: 3,
      rosterActorIds: [ACTOR],
      actorId: ACTOR,
      combatant: candidate,
    });
    if (result.status !== "blocked") throw new Error("Invalid combatant was accepted");
  }
});
