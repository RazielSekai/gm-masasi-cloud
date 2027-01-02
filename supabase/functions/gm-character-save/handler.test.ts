import { createHandler } from "./handler.ts";

const USER_ID = "71000000-0000-4000-8000-000000000001";
const MEMBER_ID = "20000000-0000-4000-8000-000000000001";

function assert(condition: unknown, message: string): asserts condition {
  if (!condition) throw new Error(message);
}
function response(value: unknown, status = 200): Response {
  return new Response(JSON.stringify(value), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}
function character(overrides: Record<string, unknown> = {}) {
  return {
    name: "Test Savaşçı",
    class: "Fighter",
    race: "Human",
    raceVariant: "standard",
    background: "Soldier",
    abilityMethod: "pointbuy",
    baseAbilityScores: { str: 15, dex: 15, con: 15, int: 8, wis: 8, cha: 8 },
    racialBonuses: { str: 1, dex: 1, con: 1, int: 1, wis: 1, cha: 1 },
    asiBonuses: { str: 0, dex: 0, con: 0, int: 0, wis: 0, cha: 0 },
    abilityScores: { str: 16, dex: 16, con: 16, int: 9, wis: 9, cha: 9 },
    classFeatureBonuses: { str: 0, dex: 0, con: 0, int: 0, wis: 0, cha: 0 },
    asiChoices: [],
    featChoices: [],
    subclass: "",
    subclassName: "",
    ...overrides,
  };
}
function makeRequest(payload: Record<string, unknown>) {
  return new Request("https://example.test/functions/v1/gm-character-save", {
    method: "POST",
    headers: {
      Authorization: "Bearer test-user-jwt",
      "Content-Type": "application/json",
      "Content-Length": String(JSON.stringify(payload).length),
    },
    body: JSON.stringify(payload),
  });
}
function setup(existingOverrides: Record<string, unknown> = {}, progressionProjection?: Record<string, unknown>) {
  const existing = {
    class: "Fighter",
    race: "Human",
    raceVariant: "standard",
    level: 1,
    xp: 0,
    hp: 10,
    maxHp: 10,
    hitDie: 10,
    inventoryState: { version: 1, items: [], appliedOps: [], currency: { cp: 0, sp: 0, ep: 0, gp: 5, pp: 0 } },
    classResources: {
      "fighter.second_wind": { max: 1, current: 0, recharge: "short_or_long_rest" },
    },
    ...existingOverrides,
  };
  const calls: Array<{ url: string; args?: Record<string, unknown> }> = [];
  const fetcher: typeof fetch = async (input, init) => {
    const url = String(input);
    if (url.endsWith("/auth/v1/user")) {
      return response({ id: USER_ID, is_anonymous: true });
    }
    if (url.endsWith("/rest/v1/rpc/s02_character_save_context_v1")) {
      calls.push({ url });
      return response({
        member_id: MEMBER_ID,
        character: existing,
        character_digest: "a".repeat(32),
      });
    }
    if (url.endsWith("/rest/v1/rpc/gm_s02_get_character_progression_v1")) {
      calls.push({ url });
      return response(progressionProjection ?? {
        valid: true,
        readyToCommit: true,
        errors: [],
        pendingChoices: [],
        projection: { levels: { fighter: 1 }, totalLevel: 1, proficiencyBonus: 2 }
      });
    }
    if (url.endsWith("/rest/v1/rpc/gm_s02_save_character_progression_v1")) {
      calls.push({ url, args: JSON.parse(String(init?.body ?? "{}")) });
      return response({ status: "committed", member_id: MEMBER_ID, class: "fighter", level: 1 });
    }
    throw new Error("Unexpected request: " + url);
  };
  const handler = createHandler({
    env: (name) => ({
      SUPABASE_URL: "https://project.supabase.co",
      SUPABASE_ANON_KEY: "anon-test-key",
      SUPABASE_SERVICE_ROLE_KEY: "service-role-test-key",
    } as Record<string, string>)[name],
    fetch: fetcher,
  });
  return { handler, calls };
}

Deno.test("character save derives XP and resource balances from persisted S-02 state", async () => {
  const serverRestLog = { lastRest: "long", lastRestAt: "2026-12-20T10:00:00.000Z", lastLongRestAt: "2026-12-20T10:00:00.000Z" };
  const { handler, calls } = setup({ restLog: serverRestLog });
  const request = makeRequest({
    p_room_code: "GME2E01",
    p_invite_key: "fixture-invite",
    p_character: character({
      xp: 65000,
      level: 10,
      classLevels: { fighter: 10 },
      classOrder: ["fighter"],
      classResources: {
        "fighter.second_wind": { max: 1, current: 1, recharge: "short_or_long_rest" },
      },
      classProgressionV1: { forged: true },
      hitDice: { d12: 10 },
      hp: 999,
      maxHp: 999,
      restLog: { lastRest: "long", lastRestAt: "2000-01-01T00:00:00.000Z", lastLongRestAt: "2000-01-01T00:00:00.000Z" },
    }),
  });

  const result = await handler(request);
  const body = await result.json();
  assert(result.status === 200 && body.status === "committed", "save should commit");
  assert(calls.length === 2, "auth context and writer RPC should be called");
  const saveCall = calls.find(call => call.url.endsWith("gm_s02_save_character_progression_v1"));
  assert(saveCall?.args, "service-role writer should be called");
  const savedPayload = saveCall.args.p_character as Record<string, unknown>;
  const envelope = saveCall.args.p_progression as Record<string, unknown>;
  const sheet = envelope.sheet as Record<string, unknown>;
  const resources = envelope.resources as Record<string, Record<string, unknown>>;

  assert(savedPayload.xp === 0 && savedPayload.level === 1, "client XP/level must be ignored");
  assert(savedPayload.hp === 10 && savedPayload.maxHp === 13, "current HP is preserved while maximum HP is derived from 2014 class Hit Die + CON");
  assert(savedPayload.hitDie === 10, "Hit Die must be derived from the selected 2014 class");
  assert(JSON.stringify(savedPayload.restLog) === JSON.stringify(serverRestLog), "client must not modify the server-owned rest clock");
  assert(!("classProgressionV1" in savedPayload), "client progression metadata must be stripped");
  assert(JSON.stringify(savedPayload.classLevels) === JSON.stringify({ fighter: 1 }), "class level must be server-derived");
  assert(sheet.totalLevel === 1 && sheet.primaryClass === "fighter", "projection should use persisted XP level");
  assert(sheet.hp === 10 && sheet.maxHp === 13 && sheet.hitDie === 10, "HP and Hit Die projection must be included in the commit envelope");
  assert((sheet.hitDice as Record<string, number>).d10 === 1, "server progression must derive one d10 at level 1");
  assert(JSON.stringify(sheet.classHistory) === JSON.stringify(["fighter"]), "chronological class history must be part of the server projection");
  assert((sheet.combatRules as Record<string, unknown>).extraAttackCount === 1, "the default Attack action must derive one attack at fighter level 1");
  assert(resources["fighter.second_wind"].current === 0, "spent resource balance must be preserved");
  assert(saveCall.args.p_user_id === USER_ID && saveCall.args.p_member_id === MEMBER_ID, "S-02 identity must be bound");
});

Deno.test("level-up increases maximum HP and Hit Dice but does not heal current HP", async () => {
  const { handler, calls } = setup({
    level: 1,
    xp: 300,
    hp: 7,
    maxHp: 13,
    hitDie: 10,
  });
  const result = await handler(makeRequest({
    p_room_code: "GME2E01",
    p_invite_key: "fixture-invite",
    p_character: character({
      xp: 999999,
      level: 20,
      hp: 999,
      maxHp: 999,
      hitDie: 12,
    }),
  }));

  const body = await result.json();
  assert(result.status === 200 && body.status === "committed", "level-up save should commit");
  const saveCall = calls.find(call => call.url.endsWith("gm_s02_save_character_progression_v1"));
  assert(saveCall?.args, "service-role progression writer should be called");
  const savedPayload = saveCall.args.p_character as Record<string, unknown>;
  const envelope = saveCall.args.p_progression as Record<string, unknown>;
  const sheet = envelope.sheet as Record<string, unknown>;

  assert(savedPayload.hp === 7, "level-up must not restore current HP");
  assert(savedPayload.maxHp === 22, "Fighter 2 fixed HP should be first d10 + 1d10 average + CON");
  assert(savedPayload.hitDie === 10, "class Hit Die must remain the fighter d10");
  assert(sheet.totalLevel === 2, "server XP must determine level 2");
  assert((sheet.hitDice as Record<string, number>).d10 === 2, "level 2 must add one d10 to the Hit Dice pool");
  assert(JSON.stringify(sheet.classHistory) === JSON.stringify(["fighter", "fighter"]), "class history must preserve every acquired class level");
  assert((sheet.combatRules as Record<string, unknown>).extraAttackCount === 1, "Fighter 2 must not receive Extra Attack early");
});

Deno.test("character save persists the authoritative Extra Attack projection at Fighter 5", async () => {
  const { handler, calls } = setup({ level: 4, xp: 6500, hp: 18, maxHp: 49, hitDie: 10 });
  const result = await handler(makeRequest({
    p_room_code: "GME2E01",
    p_invite_key: "fixture-invite",
    p_character: character({ level: 20, xp: 355000, classLevels: { fighter: 20 } }),
  }));
  const body = await result.json();
  assert(result.status === 200 && body.status === "committed", "Fighter 5 save should commit");
  const saveCall = calls.find(call => call.url.endsWith("gm_s02_save_character_progression_v1"));
  assert(saveCall?.args, "server progression writer should be called");
  const envelope = saveCall.args.p_progression as Record<string, unknown>;
  const sheet = envelope.sheet as Record<string, unknown>;
  const combatRules = sheet.combatRules as Record<string, unknown>;
  assert(sheet.totalLevel === 5, "persisted XP, not the client class level, determines Fighter 5");
  assert(combatRules.extraAttackCount === 2, "Fighter 5 projection must grant two attacks in the Attack action");
  assert(JSON.stringify(sheet.classHistory) === JSON.stringify(["fighter","fighter","fighter","fighter","fighter"]), "the stored history must align with total level");
});

Deno.test("character save rejects multiclass until the database validator supports it", async () => {
  const { handler, calls } = setup();
  const result = await handler(makeRequest({
    p_room_code: "GME2E01",
    p_invite_key: "fixture-invite",
    p_character: character({ classLevels: { fighter: 1, rogue: 1 }, classOrder: ["fighter", "rogue"] }),
  }));
  const body = await result.json();
  assert(result.status === 409 && body.error_code === "MULTICLASS_SAVE_NOT_YET_SUPPORTED", "multiclass should fail closed");
  assert(!calls.some(call => call.url.endsWith("gm_s02_save_character_progression_v1")), "rejected multiclass must not write");
});

Deno.test("character save requires Rogue class skills and level-appropriate Expertise before commit", async () => {
  const { handler, calls } = setup({
    class: "Rogue",
    level: 1,
    xp: 0,
    hitDie: 8,
    classResources: {}
  });
  const result = await handler(makeRequest({
    p_room_code: "GME2E01",
    p_invite_key: "fixture-invite",
    p_character: character({
      class: "Rogue",
      classSkillProficiencies: [],
      classChoices: { rogue: { expertise: [] } }
    })
  }));
  const body = await result.json();
  assert(result.status === 422 && body.error_code === "ROGUE_CLASS_CHOICES_PENDING",
    "missing Rogue skills/Expertise must fail closed");
  assert(!calls.some(call => call.url.endsWith("gm_s02_save_character_progression_v1")),
    "incomplete Rogue choices must not reach the database writer");
});

Deno.test("character save accepts a complete level-1 Rogue skill and Expertise selection", async () => {
  const { handler, calls } = setup({
    class: "Rogue",
    level: 1,
    xp: 0,
    hitDie: 8,
    classResources: {}
  });
  const classSkills = ["acrobatics", "athletics", "insight", "stealth"];
  const result = await handler(makeRequest({
    p_room_code: "GME2E01",
    p_invite_key: "fixture-invite",
    p_character: character({
      class: "Rogue",
      classSkillProficiencies: classSkills,
      backgroundSkillProficiencies: ["perception"],
      classChoices: { rogue: { version: 1, expertise: ["stealth", "perception"] } }
    })
  }));
  const body = await result.json();
  assert(result.status === 200 && body.status === "committed", "complete Rogue choices should commit");
  const saveCall = calls.find(call => call.url.endsWith("gm_s02_save_character_progression_v1"));
  assert(saveCall?.args, "Rogue progression writer should be called");
  const saved = saveCall.args.p_character as Record<string, unknown>;
  assert(JSON.stringify(saved.classSkillProficiencies) === JSON.stringify(classSkills),
    "the four Rogue class skills must be preserved in the committed character");
  const choices = saved.classChoices as Record<string, Record<string, unknown>>;
  assert(JSON.stringify(choices.rogue.expertise) === JSON.stringify(["stealth", "perception"]),
    "both level-1 Expertise choices must be preserved");
});

Deno.test("character save cannot replace previously gained Rogue class skills or Expertise", async () => {
  const oldSkills = ["acrobatics", "athletics", "insight", "stealth"];
  const { handler, calls } = setup({
    class: "Rogue",
    level: 1,
    xp: 0,
    hitDie: 8,
    classResources: {},
    classSkillProficiencies: oldSkills,
    classChoices: { rogue: { version: 1, expertise: ["stealth", "perception"] } }
  }, {
    valid: true,
    readyToCommit: true,
    errors: [],
    pendingChoices: [],
    projection: { levels: { rogue: 1 }, totalLevel: 1, proficiencyBonus: 2 }
  });
  const result = await handler(makeRequest({
    p_room_code: "GME2E01",
    p_invite_key: "fixture-invite",
    p_character: character({
      class: "Rogue",
      classSkillProficiencies: ["acrobatics", "athletics", "stealth", "investigation"],
      backgroundSkillProficiencies: ["perception"],
      classChoices: { rogue: { version: 1, expertise: ["stealth", "perception"] } }
    })
  }));
  const body = await result.json();
  assert(result.status === 409 && body.error_code === "ROGUE_CLASS_CHOICES_IMMUTABLE",
    "previously gained class skills must remain immutable");
  assert(!calls.some(call => call.url.endsWith("gm_s02_save_character_progression_v1")),
    "invalid replacement must not reach the database writer");
});

Deno.test("character save accepts anonymous S-02 Auth users after member binding", async () => {
  const { handler, calls } = setup();
  const result = await handler(makeRequest({
    p_room_code: "GME2E01",
    p_invite_key: "fixture-invite",
    p_character: character(),
  }));
  assert(result.status === 200, "S-02 anonymous player accounts are supported");
  assert(calls.some(call => call.url.endsWith("s02_character_save_context_v1")), "member-bound context should be loaded");
});

Deno.test("character save blocks level acknowledgement while that level has pending ASI choices", async () => {
  const { handler, calls } = setup({
    level: 4,
    xp: 2700,
    classResources: {},
  });
  const result = await handler(makeRequest({
    p_room_code: "GME2E01",
    p_invite_key: "fixture-invite",
    p_character: character({ levelUpAcknowledgeLevel: "4" }),
  }));
  const body = await result.json();
  assert(result.status === 422 && body.error_code === "LEVEL_UP_CHOICES_PENDING", "pending ASI should block acknowledgement");
  assert(!calls.some(call => call.url.endsWith("gm_s02_save_character_progression_v1")), "unresolved level-up must not write");
});

Deno.test("character save requires an authenticated S-02 session", async () => {
  const { handler } = setup();
  const result = await handler(new Request("https://example.test/functions/v1/gm-character-save", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ p_room_code: "GME2E01", p_invite_key: "x", p_character: character() }),
  }));
  const body = await result.json();
  assert(result.status === 401 && body.error_code === "AUTH_REQUIRED", "missing JWT should be rejected");
});
