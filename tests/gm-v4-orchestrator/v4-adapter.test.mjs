import test from "node:test";
import assert from "node:assert/strict";
import {
  applyMemoryPatch,
  buildMemoryShadow,
  applyGmUpdateV4,
  V4_SUBMIT_TOOL,
  validateSceneBridgeContract,
} from "../../supabase/functions/gm-orchestrator/v4-adapter.mjs";

const ROOM_ID = "10000000-0000-4000-8000-000000000001";
const PLAYER_1 = "20000000-0000-4000-8000-000000000001";
const PLAYER_2 = "20000000-0000-4000-8000-000000000002";
const REQ_ID = "12345678-1234-4234-8234-123456789abc";
const ROOM_CODE = "GME2E01";
const GM_KEY = "synthetic-gm-key-only-for-test";
const memory = {
  version: 1,
  revision: 8,
  last_checkpoint_turn: 4,
  last_checkpoint_revision: 4,
  checkpoint: null,
  campaign: "Synthetic campaign",
  scene: "Külkapanı Hanı",
  game_time_seconds: 3600,
  combat_clock_round: 0,
  npcs: [{ id: "npc:arven", name: "Arven", status: "present", facts: ["Bakır jetonu verdi."] }],
  quests: [], clues: [], decisions: [], open_threads: [],
  character_facts: [{ player_id: PLAYER_1, summary: "server-only PC fact" }],
  combat: null,
};
const players = [
  { id: PLAYER_1, display_name: "Player One" },
  { id: PLAYER_2, display_name: "Player Two" },
];
const patch = {
  set: { scene: "Kuzey kervan yolu" },
  upsert: { npcs: [{ id: "npc:arven", name: "Arven", status: "departed", facts: ["Bakır jetonun izini gösterdi."] }] },
  remove: {},
};
const playerHook = "Arven'in gösterdiği işareti mi incelemek istersiniz, yoksa kuzey kervan yolunu mu takip edersiniz?";
const baseArgs = {
  narrative: "Arven bakır jetonun üzerindeki işareti gösterip kuzey kervan yolunu işaret eder. " + playerHook,
  scene_bridge: {
    current_stage: "Bakır jetonun işaretini çözme",
    resolved_beat: "Arven jeton üzerindeki işareti ve kuzey kervan yolunu gösterdi.",
    transition: "await_player",
    next_step: "Oyuncular işaretin anlamını Arven'e sorabilir veya kuzey kervan yolunu araştırabilir.",
    player_hook: playerHook,
    active_hook: "Bakır jeton işaretinin anlamı ve kuzey kervan yoluyla bağlantısı takip edilecek.",
    pending_markers: [],
    resolved_hooks: ["hook:server-authoritative"],
  },
  memory_patch: patch,
  atlas_updates: [],
  journal_updates: [],
};

function rpcResponse(data, status = 200) {
  return new Response(JSON.stringify(data), { status, headers: { "content-type": "application/json" } });
}

function makeFetch({ applyResult = { ok: true, mechanical_status: "applied", narrative_status: "applied", narrative_digest: "a".repeat(32) }, receiptStatus = { found: false }, failAt = null } = {}) {
  const calls = [];
  const fetcher = async (url, init = {}) => {
    const name = String(url).split("/rpc/")[1];
    calls.push({ name, url: String(url), init, body: init.body ? JSON.parse(init.body) : null });
    if (name === "dnd_get_gm_update_v4_receipt_status_v1") return rpcResponse(receiptStatus);
    if (name === "dnd_get_gm_memory_v1") return rpcResponse({ room_id: ROOM_ID, room_code: ROOM_CODE, turn_no: 12, memory_revision: 8, gm_memory: memory });
    if (name === "dnd_get_gm_player_roster_v1") return rpcResponse({ room_id: ROOM_ID, players });
    if (name === "dnd_get_narrative_context_read_v1") return rpcResponse({ session: { active_hooks: ["hook:server-authoritative"] } });
    if (name === "dnd_get_gm_inventory_delta_v4") return rpcResponse({ batch_id: "30000000-0000-4000-8000-000000000001", from_seq: 0, through_seq: 44, event_count: 0, events: [] });
    if (name === "dnd_record_memory_shadow_v1") {
      if (failAt === name) return rpcResponse({ message: "synthetic shadow rejected" }, 400);
      return rpcResponse({ saved: true, run_id: "40000000-0000-4000-8000-000000000001", status: "previewed" });
    }
    if (name === "dnd_apply_gm_update_v4_with_npc_agendas") {
      if (failAt === name) return rpcResponse({ message: "NE_AUTH_REQUIRED" }, 401);
      return rpcResponse(applyResult);
    }
    if (name === "dnd_apply_gm_update_v4") {
      if (failAt === name) return rpcResponse({ message: "NE_AUTH_REQUIRED" }, 401);
      return rpcResponse(applyResult);
    }
    if (name === "dnd_record_narrative_audit_event_v1") return rpcResponse("50000000-0000-4000-8000-000000000001");
    throw new Error(`unexpected_rpc_${name}`);
  };
  return { fetcher, calls };
}

const options = (fetcher) => ({
  fetcher,
  supabaseUrl: "https://supabase.example.test",
  apiKey: "TEST_PUBLISHABLE_KEY",
  authHeader: "Bearer user.jwt.token",
  serviceRoleKey: "TEST_SERVICE_ROLE_SECRET",
  roomCode: ROOM_CODE,
  gmKey: GM_KEY,
  uuid: () => REQ_ID,
  activeHooks: ["hook:existing"],
  activeSceneNpcIds: ["npc:arven"],
});

test("memory patch merges only changed records, increments revision and preserves server-only fields", () => {
  const result = applyMemoryPatch(memory, patch, players, { roomCode: ROOM_CODE, turnNo: 12 });
  assert.equal(result.before.revision, 8);
  assert.equal(result.after.revision, 9);
  assert.equal(result.after.scene, "Kuzey kervan yolu");
  assert.equal(result.after.npcs[0].status, "departed");
  assert.deepEqual(result.after.character_facts, memory.character_facts);
  assert.equal(result.after.combat, null);
});

test("memory patch rejects player facts, private NPC fields and combat changes", () => {
  assert.throws(() => applyMemoryPatch(memory, {
    set: {}, upsert: { character_facts: [{ player_id: PLAYER_1, summary: "x" }] }, remove: {},
  }, players, { roomCode: ROOM_CODE, turnNo: 12 }), /not_supported_character_facts/);
  assert.throws(() => applyMemoryPatch(memory, {
    set: {}, upsert: { npcs: [{ id: "npc:arven", name: "Arven", private_agenda: "secret" }] }, remove: {},
  }, players, { roomCode: ROOM_CODE, turnNo: 12 }), /forbidden_field_npcs_private_agenda/);
  assert.throws(() => applyMemoryPatch(memory, {
    set: { combat: { active: true } }, upsert: {}, remove: {},
  }, players, { roomCode: ROOM_CODE, turnNo: 12 }), /set_not_supported_combat/);
});

test("personal quest owner cannot be changed and foreign player IDs are rejected", () => {
  const before = { ...memory, quests: [{ id: "quest-one", title: "First", scope: "personal", owner_player_id: PLAYER_1, status: "in_progress" }] };
  assert.throws(() => applyMemoryPatch(before, {
    set: {}, upsert: { quests: [{ id: "quest-one", title: "First", scope: "personal", owner_player_id: PLAYER_2, status: "in_progress" }] }, remove: {},
  }, players, { roomCode: ROOM_CODE, turnNo: 12 }), /owner_immutable/);
  assert.throws(() => applyMemoryPatch(memory, {
    set: {}, upsert: { quests: [{ id: "quest-private", title: "Private", scope: "personal", owner_player_id: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa" }] }, remove: {},
  }, players, { roomCode: ROOM_CODE, turnNo: 12 }), /owner_not_in_room/);
});

test("shadow preview marks narrative-supported changes as GM-authored, never source-confirmed", () => {
  const { before, after } = applyMemoryPatch(memory, patch, players, { roomCode: ROOM_CODE, turnNo: 12 });
  const shadow = buildMemoryShadow(before, after, baseArgs.narrative, 12);
  assert.equal(shadow.memory_diff.version, 1);
  assert.equal(shadow.events.length, shadow.memory_diff.operations.length);
  assert.ok(shadow.events.length >= 1);
  assert.ok(shadow.events.some((event) => event.basis === "gm_narrative" && event.proof_present === true));
  for (const event of shadow.events) {
    assert.deepEqual(event.evidence_message_ids, []);
    assert.deepEqual(event.inventory_event_seqs, []);
    if (event.basis === "gm_narrative") {
      assert.equal(event.proof_present, true);
      assert.ok(event.source_excerpt.length >= 8);
      assert.ok(baseArgs.narrative.includes(event.source_excerpt));
    } else {
      assert.equal(event.basis, "unknown");
      assert.equal(event.proof_present, false);
    }
  }
  assert.equal(shadow.findings.gm_authored_operation_count, shadow.events.filter((event) => event.basis === "gm_narrative").length);
});

test("a memory claim absent from the player-facing narrative remains unverified", () => {
  const before = { ...memory, clues: [] };
  const after = {
    ...memory,
    clues: [{ id: "clue-unseen-vault", info: "The northern vault contains the lost crown beneath the black altar." }],
  };
  const shadow = buildMemoryShadow(before, after, "The guard waits beside the market gate.", 12);
  const event = shadow.events.find((row) => row.collection === "clues");
  assert.equal(event.basis, "unknown");
  assert.equal(event.proof_present, false);
  assert.equal(event.source_excerpt, undefined);
});

test("V4 operation replay returns the committed narrative without repeating reads or writes", async () => {
  const prior = {
    found: true,
    replayable: true,
    request_id: REQ_ID,
    narrative: "Daha önce kaydedilmiş anlatı.",
    mechanical_status: "replayed",
    narrative_status: "applied",
    turn: 12,
    memory_revision: 9,
  };
  const { fetcher, calls } = makeFetch({ receiptStatus: prior });
  const result = await applyGmUpdateV4(baseArgs, { ...options(fetcher), requestId: REQ_ID });

  assert.equal(result.ok, true);
  assert.equal(result.replayed, true);
  assert.equal(result.narrative, prior.narrative);
  assert.equal(result.request_id, REQ_ID);
  assert.equal(result.mechanical_status, "replayed");
  assert.equal(result.narrative_status, "applied");
  assert.deepEqual(calls.map((x) => x.name), ["dnd_get_gm_update_v4_receipt_status_v1"]);
});

test("invalid stable V4 operation id is rejected before any RPC", async () => {
  const { fetcher, calls } = makeFetch();
  await assert.rejects(
    () => applyGmUpdateV4(baseArgs, { ...options(fetcher), requestId: "not-a-uuid" }),
    /v4_write_request_id_invalid_uuid/
  );
  assert.equal(calls.length, 0);
});

test("committed V4 receipt without a safe narrative fails closed without further RPCs", async () => {
  const { fetcher, calls } = makeFetch({
    receiptStatus: { found: true, replayable: false, reason: "COMMITTED_RECEIPT_WITHOUT_NARRATIVE" },
  });
  await assert.rejects(
    () => applyGmUpdateV4(baseArgs, { ...options(fetcher), requestId: REQ_ID }),
    /v4_write_existing_receipt_not_replayable/
  );
  assert.deepEqual(calls.map((x) => x.name), ["dnd_get_gm_update_v4_receipt_status_v1"]);
});

test("V4 write path reads and consumes the same standard inventory batch before shadow and V4 RPC", async () => {
  const { fetcher, calls } = makeFetch();
  const result = await applyGmUpdateV4(baseArgs, options(fetcher));
  assert.equal(result.ok, true);
  assert.equal(result.mechanical_status, "applied");
  assert.deepEqual(calls.map((x) => x.name), [
    "dnd_get_gm_update_v4_receipt_status_v1",
    "dnd_get_gm_memory_v1",
    "dnd_get_gm_player_roster_v1",
    "dnd_get_narrative_context_read_v1",
    "dnd_get_gm_inventory_delta_v4",
    "dnd_record_memory_shadow_v1",
    "dnd_apply_gm_update_v4",
  ]);
  const v4 = calls.at(-1).body.p_update;
  assert.equal(v4.protocol, "GM_UPDATE_V4");
  assert.equal(v4.turn, 12);
  assert.equal(v4.base_revision, 8);
  assert.equal(v4.memory.revision, 9);
  assert.equal(v4.inventory_events_through_seq, 44);
  assert.equal(v4.inventory_mode, "standard");
  assert.equal(v4.updates.length, 2);
  assert.ok(v4.updates.every((x) => x.hp_delta === 0 && x.xp_delta === 0 && x.damage_events.length === 0));
  assert.deepEqual(v4.inventory_ops, []);
  assert.deepEqual(v4.currency_ops, []);
  assert.deepEqual(v4.spell_ops, []);
  assert.deepEqual(v4.engine_events, { combat: [], map: [] });
  assert.equal(v4.ne.turn_id, "tur-12");
  assert.deepEqual(v4.ne.active_hooks, [baseArgs.scene_bridge.active_hook]);
  assert.deepEqual(v4.ne.active_scene_npc_ids, ["npc:arven"]);
  assert.equal(calls.find((x) => x.name === "dnd_record_memory_shadow_v1").body.p_events.length,
    calls.find((x) => x.name === "dnd_record_memory_shadow_v1").body.p_memory_diff.operations.length);
});


test("V4 adapter applies validated inventory and currency operations and auto-journals quest transitions", async () => {
  const { fetcher, calls } = makeFetch();
  const questArgs = {
    ...baseArgs,
    memory_patch: {
      set: {},
      upsert: {
        quests: [{
          id: "barnabas-kayip-degirmen-kizi",
          title: "Eski Değirmencinin Kızını Bul",
          description: "Üç gecedir kayıp olan değirmencinin kızını orman patikasında ve eski harabelerde ara.",
          status: "offered",
          scope: "party",
          participant_player_ids: [PLAYER_1, PLAYER_2],
          issuer_name: "Barnabas",
          issuer_location: "Beowyn Hanı",
          target_location: "Eski değirmen ve orman harabeleri",
        }],
      },
      remove: {},
    },
    inventory_ops: [{
      player_id: PLAYER_1,
      action: "add",
      item_id: "phb:rapier",
      name: "Epe",
      quantity: 1,
      item_snapshot: { category: "weapon", weaponType: "martial_melee" },
    }, {
      player_id: PLAYER_2,
      action: "add",
      item_id: "phb:dagger",
      name: "Hançer",
      quantity: 1,
      item_snapshot: { category: "weapon", weaponType: "simple_melee" },
    }, {
      player_id: PLAYER_1,
      action: "add",
      item_id: "phb:gear-sirt-cantasi",
      name: "Sırt çantası",
      quantity: 1,
      item_snapshot: {
        category: "gear", catalogGroup: "gear", subgroup: "Macera Tertibatı",
        sourceSection: "Macera Tertibatı", weight: 5, weightKnown: true,
        weightDescription: "5 lb.", value: "2 gp",
        containerCapacityDescription: "1 fitlik küp/30 pound eşya",
        rulesSummary: "Kap kapasitesi: 1 fitlik küp/30 pound eşya.",
      },
    }],
    currency_ops: [{
      player_id: PLAYER_1,
      action: "credit",
      reason_code: "quest_reward",
      coins: { cp: 0, sp: 0, ep: 0, gp: 5, pp: 0 },
      note: "Synthetic verified quest reward",
    }],
  };
  const result = await applyGmUpdateV4(questArgs, options(fetcher));
  assert.equal(result.ok, true);
  const payload = calls.find((x) => x.name === "dnd_apply_gm_update_v4").body.p_update;
  assert.equal(payload.inventory_mode, "standard");
  assert.equal(payload.inventory_ops.length, 3);
  assert.ok(payload.inventory_ops.every((x) => /^[0-9a-f-]{36}$/i.test(x.op_id)));
  assert.equal(payload.inventory_ops[0].item_id, "phb:rapier");
  assert.equal(payload.inventory_ops[2].item_id, "phb:gear-sirt-cantasi");
  assert.equal(payload.inventory_ops[2].item_snapshot.weight, 5);
  assert.equal(payload.inventory_ops[2].item_snapshot.weightKnown, true);
  assert.equal(payload.inventory_ops[2].item_snapshot.value, "2 gp");
  assert.equal(payload.inventory_ops[2].item_snapshot.containerCapacityDescription, "1 fitlik küp/30 pound eşya");
  assert.equal(payload.currency_ops.length, 1);
  assert.ok(/^[0-9a-f-]{36}$/i.test(payload.currency_ops[0].op_id));
  assert.equal(payload.currency_ops[0].reason_code, "quest_reward");
  assert.equal(payload.memory.quests[0].id, "barnabas-kayip-degirmen-kizi");
  assert.equal(payload.memory.quests[0].scope, "party");
  assert.equal(payload.journal_updates.length, 1);
  assert.match(payload.journal_updates[0].title, /Yeni görev teklifi/);
  assert.equal(payload.journal_updates[0].kind, "development");
  assert.equal(calls.find((x) => x.name === "dnd_record_memory_shadow_v1").body.p_inventory_batch_id,
    payload.inventory_batch_id);
});

test("inventory and currency validation rejects unsafe balances and invalid catalog identifiers", async () => {
  const { fetcher, calls } = makeFetch();
  await assert.rejects(
    () => applyGmUpdateV4({
      ...baseArgs,
      inventory_ops: [{ player_id: PLAYER_1, action: "add", item_id: "unknown:rapier", name: "Rapier" }],
    }, options(fetcher)),
    /v4_inventory_item_id_invalid/,
  );
  await assert.rejects(
    () => applyGmUpdateV4({
      ...baseArgs,
      currency_ops: [{ player_id: PLAYER_1, action: "credit", reason_code: "quest_reward", coins: { gp: -1 } }],
    }, options(fetcher)),
    /v4_currency_denomination_invalid/,
  );
  assert.equal(calls.length, 0);
});

test("shadow preview failure prevents the V4 write", async () => {
  const { fetcher, calls } = makeFetch({ failAt: "dnd_record_memory_shadow_v1" });
  await assert.rejects(() => applyGmUpdateV4(baseArgs, options(fetcher)), /v4_rpc_rejected/);
  assert.equal(calls.some((x) => x.name === "dnd_apply_gm_update_v4"), false);
});

test("NE schema fail-open is audited with mechanical state marked applied", async () => {
  const { fetcher, calls } = makeFetch({ applyResult: {
    ok: true,
    mechanical_status: "applied",
    narrative_status: "rejected",
    narrative_code: "NE_SCHEMA_INVALID",
    narrative_digest: "b".repeat(32),
  } });
  const result = await applyGmUpdateV4(baseArgs, options(fetcher));
  assert.equal(result.ok, true);
  const audit = calls.find((x) => x.name === "dnd_record_narrative_audit_event_v1");
  assert.ok(audit);
  assert.equal(audit.body.p_raw_reason_code, "NE_SCHEMA_INVALID");
  assert.equal(audit.body.p_mechanical_outcome, "applied");
  assert.equal(audit.body.p_mechanical_fail_open_applied, true);
  assert.equal(audit.init.headers.Authorization, undefined);
  assert.equal(audit.init.headers.apikey, "TEST_SERVICE_ROLE_SECRET");
});

test("V4 RPC rejects missing or unknown success status", async () => {
  const invalidResults = [
    {},
    { mechanical_status: "applied", narrative_status: "applied" },
    { ok: true, mechanical_status: "unknown", narrative_status: "applied" },
    { ok: "true", mechanical_status: "applied", narrative_status: "applied" },
  ];

  for (const applyResult of invalidResults) {
    const { fetcher, calls } = makeFetch({ applyResult });
    await assert.rejects(
      () => applyGmUpdateV4(baseArgs, options(fetcher)),
      /v4_write_result_invalid/
    );
    assert.equal(
      calls.some((x) => x.name === "dnd_record_narrative_audit_event_v1"),
      false
    );
  }
});
test("scene bridge is required, must appear in the narrative and must match pending roll markers", async () => {
  const { fetcher, calls } = makeFetch();
  const missingHook = {
    ...baseArgs,
    narrative: "Arven bakır jetonun üzerindeki işareti gösterir.",
  };
  await assert.rejects(() => applyGmUpdateV4(missingHook, options(fetcher)), /v4_scene_bridge_player_hook_not_in_narrative/);
  assert.equal(calls.length, 0);

  const unresolvedMarker = "[[ZAR_ISTEGI:" + PLAYER_1 + ":int:13:kontrol:history]]";
  const waitingHook = baseArgs.scene_bridge.player_hook;
  const waitingArgs = {
    ...baseArgs,
    narrative: "Arven'in işaretini tarihî bir simge olarak inceler. " + unresolvedMarker + "\n\n" + waitingHook,
    action_resolution: [{
      player_id: PLAYER_1,
      action_summary: "Arven'in işareti tarihî bir simge mi diye inceler",
      result_kind: "ability_check",
      check_mode: "individual",
      ability: "int",
      skill: "history",
      dc: 13,
      marker: unresolvedMarker,
      rationale: "Tarihî simgenin anlamı kesin değil ve yanlış yorumlamanın sonucu var.",
    }],
    scene_bridge: {
      ...baseArgs.scene_bridge,
      transition: "await_roll",
      next_step: "History zarının sonucuna göre simgenin hangi kervana ait olduğu belirlenecek.",
      pending_markers: [],
    },
  };
  assert.equal(waitingArgs.narrative.trimEnd().endsWith(waitingArgs.scene_bridge.player_hook), true, "the wait-state handoff remains the final narrative sentence");
  await assert.rejects(() => applyGmUpdateV4(waitingArgs, options(fetcher)), /v4_scene_bridge_pending_marker_mismatch/);
  assert.equal(calls.length, 0);
});

test("scene bridge continuity hook is written into NE V2 and resolved hooks are closed", async () => {
  const { fetcher, calls } = makeFetch();
  await applyGmUpdateV4(baseArgs, options(fetcher));
  const update = calls.find((x) => x.name === "dnd_apply_gm_update_v4").body.p_update;
  assert.equal(update.ne.active_hooks[0], baseArgs.scene_bridge.active_hook);
  assert.equal(update.ne.active_hooks.includes("hook:server-authoritative"), false);
  assert.equal(update.ne.resolved_hooks.includes("hook:server-authoritative"), true);
});

test("write path refuses to run without the private audit secret", async () => {
  const { fetcher, calls } = makeFetch();
  await assert.rejects(() => applyGmUpdateV4(baseArgs, { ...options(fetcher), serviceRoleKey: "" }), /audit_secret_missing_write_disabled/);
  assert.equal(calls.length, 0);
});

test("model tool schema does not accept arbitrary V4 mechanics or client-owned identifiers", () => {
  assert.equal(V4_SUBMIT_TOOL.name, "submit_gm_update_v4");
  assert.equal(V4_SUBMIT_TOOL.parameters.additionalProperties, false);
  assert.ok(["journal_updates", "inventory_ops", "currency_ops", "action_resolution", "scene_bridge", "resolved_roll_receipt_ids"].every((key) => V4_SUBMIT_TOOL.parameters.required.includes(key)));
  assert.match(V4_SUBMIT_TOOL.description, /aynı çağrıda inventory_ops\.add zorunludur/);
  assert.match(V4_SUBMIT_TOOL.description, /scene_bridge/);
  assert.ok(V4_SUBMIT_TOOL.parameters.properties.scene_bridge.properties.player_hook);
  assert.ok(!Object.hasOwn(V4_SUBMIT_TOOL.parameters.properties, "request_id"));
  assert.ok(!Object.hasOwn(V4_SUBMIT_TOOL.parameters.properties, "turn"));
  assert.ok(!Object.hasOwn(V4_SUBMIT_TOOL.parameters.properties, "updates"));
});


const generatedArvenProfile = {
  version: 1,
  npc_id: "npc:arven",
  status: "provisional",
  temperament: ["patient"],
  moral_style: ["pragmatic"],
  social_strategy: ["transactional"],
  conflict_response: ["bargain"],
  deception_tendency: "unknown",
  empathy_scope: "unknown",
  primary_drive: "unknown",
  secondary_drive: "",
  fears: [],
  vulnerabilities: [],
  boundaries: [],
  voice: { register: "unknown", rhythm: "unknown" },
  confidence: "low",
  evidence: {
    observed: ["Bakır jetonun izini gösterdi."],
    inferred: [],
    unknown: ["Temel motivasyonu bilinmiyor."],
  },
  revision: 1,
};

test("server-generated NPC profile is included in the same shadow and single V4 write", async () => {
  const { fetcher, calls } = makeFetch();
  let callbackCalls = 0;

  const result = await applyGmUpdateV4(baseArgs, {
    ...options(fetcher),
    createNpcPersonalityProfile: async (npc, context) => {
      callbackCalls++;
      assert.equal(npc.id, "npc:arven");
      assert.match(context.scene, /Bakır jetonun işaretini çözme/);
      assert.match(context.scene, /Sonraki adım:/);
      return generatedArvenProfile;
    },
  });

  assert.equal(result.ok, true);
  assert.equal(callbackCalls, 1);

  const shadow = calls.find((x) => x.name === "dnd_record_memory_shadow_v1");
  const apply = calls.filter((x) => x.name === "dnd_apply_gm_update_v4");

  assert.ok(shadow);
  assert.equal(apply.length, 1);

  const shadowProfile = shadow.body.p_memory_after.npcs
    .find((npc) => npc.id === "npc:arven").personality_profile_v1;

  const appliedProfile = apply[0].body.p_update.memory.npcs
    .find((npc) => npc.id === "npc:arven").personality_profile_v1;

  assert.deepEqual(shadowProfile, generatedArvenProfile);
  assert.deepEqual(appliedProfile, generatedArvenProfile);
});

test("active Atlas NPC is materialized and receives a stable personality profile on the V4 write", async () => {
  const { fetcher, calls } = makeFetch();
  const profile = { ...generatedArvenProfile, npc_id: "npc:dahaka" };
  const args = { ...baseArgs, memory_patch: { set: { scene: "Dahaka ile ilk karşılaşma" }, upsert: {}, remove: {} } };
  const result = await applyGmUpdateV4(args, {
    ...options(fetcher),
    activeSceneNpcIds: ["npc:dahaka"],
    activeSceneNpcRecords: [{
      npc_id: "npc:dahaka",
      name: "Dahaka",
      profile: { summary: "Kadim iblis", details: "Karanlık ve heybetli bir varlık." },
      private_agenda: "",
      known_fact_refs: ["clue:dahaka-secret"],
      unaware_fact_refs: ["clue:unseen-meeting"],
      current_state: { in_scene: true, status: "present", location: "Zihinsel alan", facts: ["Dahaka kendi geçmişini hatırlıyor."] },
    }],
    createNpcPersonalityProfile: async (npc) => {
      assert.equal(npc.id, "npc:dahaka");
      assert.equal(npc.in_scene, true);
      assert.equal(npc.role, "Kadim iblis");
      assert.deepEqual(npc.facts, ["Dahaka kendi geçmişini hatırlıyor."]);
      assert.equal(npc.private_agenda, undefined);
      assert.equal(npc.known_fact_refs, undefined);
      return {
        profile,
        private_agenda: "Dahaka, kendi gücünü yeniden toplamak için Raziel'in yardımını ölçüp biçiyor; önce onun kararlılığını sınayacak, asıl amacını hemen açıklamayacak.",
      };
    },
  });
  assert.equal(result.ok, true);
  const shadow = calls.find((x) => x.name === "dnd_record_memory_shadow_v1");
  const apply = calls.find((x) => x.name === "dnd_apply_gm_update_v4_with_npc_agendas");
  const shadowNpc = shadow.body.p_memory_after.npcs.find((npc) => npc.id === "npc:dahaka");
  const appliedNpc = apply.body.p_update.memory.npcs.find((npc) => npc.id === "npc:dahaka");
  assert.deepEqual(shadowNpc.personality_profile_v1, profile);
  assert.deepEqual(appliedNpc.personality_profile_v1, profile);
  assert.equal(shadowNpc.private_agenda, undefined);
  assert.equal(shadowNpc.known_fact_refs, undefined);
  assert.deepEqual(apply.body.p_private_agenda_seeds, [{
    npc_id: "npc:dahaka",
    private_agenda: "Dahaka, kendi gücünü yeniden toplamak için Raziel'in yardımını ölçüp biçiyor; önce onun kararlılığını sınayacak, asıl amacını hemen açıklamayacak.",
  }]);
});

test("active scene NPC already in GM memory receives its initial personality without a new NPC upsert", async () => {
  const { fetcher, calls } = makeFetch();
  let generatedFor = null;
  const args = {
    ...baseArgs,
    memory_patch: { set: { scene: "Kuzey kervan yolu" }, upsert: {}, remove: {} },
  };
  const result = await applyGmUpdateV4(args, {
    ...options(fetcher),
    createNpcPersonalityProfile: async (npc, context) => {
      generatedFor = npc;
      assert.equal(context.turnNo, 12);
      return generatedArvenProfile;
    },
  });
  assert.equal(result.ok, true);
  assert.equal(generatedFor.id, "npc:arven");
  assert.equal(generatedFor.in_scene, true, "active scene roster marks the existing NPC present for first-profile generation");
  const shadow = calls.find((x) => x.name === "dnd_record_memory_shadow_v1");
  const apply = calls.find((x) => x.name === "dnd_apply_gm_update_v4");
  assert.ok(shadow);
  assert.deepEqual(shadow.body.p_memory_after.npcs.find((npc) => npc.id === "npc:arven").personality_profile_v1, generatedArvenProfile);
  assert.deepEqual(apply.body.p_update.memory.npcs.find((npc) => npc.id === "npc:arven").personality_profile_v1, generatedArvenProfile);
});

test("NPC write continues when the optional personality generator fails", async () => {
  const { fetcher, calls } = makeFetch();

  const result = await applyGmUpdateV4(baseArgs, {
    ...options(fetcher),
    createNpcPersonalityProfile: async () => {
      throw new Error("synthetic_profile_generation_failure");
    },
  });

  assert.equal(result.ok, true);

  const apply = calls.filter((x) => x.name === "dnd_apply_gm_update_v4");
  assert.equal(apply.length, 1);

  const npc = apply[0].body.p_update.memory.npcs.find((x) => x.id === "npc:arven");
  assert.ok(npc);
  assert.equal(npc.personality_profile_v1, undefined);
});


test("NE V2 scene NPC selection is server-owned and validates the roster", async () => {
  const { fetcher, calls } = makeFetch();
  await applyGmUpdateV4(baseArgs, { ...options(fetcher), activeSceneNpcIds: ["npc:arven", "npc:deneme"] });
  const update = calls.find((x) => x.name === "dnd_apply_gm_update_v4").body.p_update;
  assert.deepEqual(update.ne.active_scene_npc_ids, ["npc:arven", "npc:deneme"]);

  const modelOwned = {
    ...baseArgs,
    ne: {
      v: 2, turn_id: "tur-12", tone: "matter_of_fact",
      active_hooks: [], resolved_hooks: [],
      active_scene_npc_ids: ["npc:attacker"],
      telemetry_summary: { ended_with_question: false, npc_reactions: [], tension_delta: 0, travel_days_elapsed: 0 },
      state_updates: { relationship_deltas: [], npc_knowledge_updates: [] },
    },
  };
  await assert.rejects(
    () => applyGmUpdateV4(modelOwned, options(fetcher)),
    /v4_ne_unknown_field_active_scene_npc_ids/
  );
});

test("invalid active scene NPC selections are rejected before V4 apply", async () => {
  for (const activeSceneNpcIds of [
    ["not-an-npc"],
    ["npc:arven", "npc:arven"],
    Array.from({ length: 9 }, (_, i) => `npc:test-${i}`),
  ]) {
    const { fetcher, calls } = makeFetch();
    await assert.rejects(
      () => applyGmUpdateV4(baseArgs, { ...options(fetcher), activeSceneNpcIds }),
      /v4_scene_npc_ids_invalid/
    );
    assert.equal(calls.length, 0);
  }
});

test("NE V2 adapter caps NPC knowledge updates at the database limit", async () => {
  const { fetcher, calls } = makeFetch();
  const ne = {
    v: 2,
    turn_id: "tur-12",
    tone: "matter_of_fact",
    active_hooks: [],
    resolved_hooks: [],
    telemetry_summary: {
      ended_with_question: false,
      npc_reactions: [],
      tension_delta: 0,
      travel_days_elapsed: 0,
    },
    state_updates: {
      relationship_deltas: [],
      npc_knowledge_updates: [{}, {}, {}],
    },
  };

  await assert.rejects(
    () => applyGmUpdateV4({ ...baseArgs, ne }, options(fetcher)),
    /v4_ne_state_updates_invalid/
  );
  assert.equal(calls.some((x) => x.name === "dnd_apply_gm_update_v4"), false);
});

test("model-supplied personality profile is rejected as server-owned", async () => {
  const { fetcher, calls } = makeFetch();

  const args = {
    ...baseArgs,
    memory_patch: {
      ...patch,
      upsert: {
        npcs: [{
          ...patch.upsert.npcs[0],
          personality_profile_v1: generatedArvenProfile,
        }],
      },
    },
  };

  await assert.rejects(
    () => applyGmUpdateV4(args, options(fetcher)),
    /v4_npc_personality_profile_server_owned/
  );

  assert.equal(calls.some((x) => x.name === "dnd_apply_gm_update_v4"), false);
});

test("V4 write atomically acknowledges structured S-02 roll outcomes and persists the current scene stage", async () => {
  const receiptId = "30000000-0000-4000-8000-000000000002";
  const pending = [{
    receipt_id: receiptId,
    player_id: PLAYER_1,
    turn_no: 11,
    request_kind: "check",
    result: { ability: "wis", skill: "insight", dc: 15, natural: 6, modifier: 0, total: 6, success: false },
    gm_prompt: "Dahaka'nın zihnindeki sis perdesini aşmak için odaklan.",
  }];
  const args = {
    ...baseArgs,
    resolved_roll_receipt_ids: [receiptId],
    scene_bridge: {
      ...baseArgs.scene_bridge,
      resolved_beat: "Raziel'in Bilgelik (İçgörü) kontrolü başarısız oldu: 6, ZN 15. Sis dağılmadı ve yürümek için başka bir yol arıyor.",
    },
  };
  const { fetcher, calls } = makeFetch();
  const result = await applyGmUpdateV4(args, {
    ...options(fetcher),
    pendingRollOutcomes: pending,
  });
  assert.equal(result.ok, true);
  const apply = calls.find((x) => x.name === "dnd_apply_gm_update_v4");
  assert.ok(apply);
  const savedMemory = apply.body.p_update.memory;
  const acknowledgement = savedMemory.decisions.find((row) => row.receipt_id === receiptId);
  assert.ok(acknowledgement);
  assert.equal(acknowledgement.kind, "s02_roll_resolution");
  assert.equal(acknowledgement.success, false);
  assert.equal(acknowledgement.total, 6);
  assert.match(savedMemory.scene, /Bakır jetonun işaretini çözme/);
  assert.match(savedMemory.scene, /Sonraki adım:/);
});

test("V4 write rejects the same check again in the same recently resolved scene", async () => {
  const previousDecisions = memory.decisions;
  memory.decisions = [...previousDecisions, {
    id: "s02-roll-previous",
    kind: "s02_roll_resolution",
    receipt_id: "30000000-0000-4000-8000-000000000003",
    player_id: PLAYER_1,
    turn_no: 11,
    ability: "wis",
    skill: "insight",
    dc: 15,
    current_stage: baseArgs.scene_bridge.current_stage,
  }];
  const marker = "[[ZAR_ISTEGI:" + PLAYER_1 + ":wis:15:kontrol:insight]]";
  const args = {
    ...baseArgs,
    narrative: baseArgs.narrative.replace(
      baseArgs.scene_bridge.player_hook,
      marker + "\n\n" + baseArgs.scene_bridge.player_hook,
    ),
    action_resolution: [{
      player_id: PLAYER_1,
      action_summary: "Raziel aynı sis perdesini yeniden anlamaya çalışır.",
      result_kind: "ability_check",
      check_mode: "individual",
      ability: "wis",
      skill: "insight",
      dc: 15,
      marker,
      rationale: "Aynı sahne engeli için aynı kontrol yeniden deneniyor.",
    }],
    scene_bridge: {
      ...baseArgs.scene_bridge,
      transition: "await_roll",
      pending_markers: [marker],
    },
  };
  const { fetcher } = makeFetch();
  try {
    await assert.rejects(
      () => applyGmUpdateV4(args, options(fetcher)),
      /v4_action_resolution_repeat_same_scene_check/,
    );
  } finally {
    memory.decisions = previousDecisions;
  }
});
 
test("V4 write allows a distinct skill approach after a recent same-scene check", async () => {
  const previousDecisions = memory.decisions;
  memory.decisions = [...previousDecisions, {
    id: "s02-roll-previous-persuasion",
    kind: "s02_roll_resolution",
    receipt_id: "30000000-0000-4000-8000-000000000004",
    player_id: PLAYER_1,
    turn_no: 11,
    ability: "cha",
    skill: "persuasion",
    dc: 10,
    current_stage: baseArgs.scene_bridge.current_stage,
  }];
  const marker = "[[ZAR_ISTEGI:" + PLAYER_1 + ":cha:10:kontrol:intimidation]]";
  const args = {
    ...baseArgs,
    narrative: baseArgs.narrative.replace(
      baseArgs.scene_bridge.player_hook,
      marker + "\\n\\n" + baseArgs.scene_bridge.player_hook,
    ),
    action_resolution: [{
      player_id: PLAYER_1,
      action_summary: "Raziel Dahaka'ya açıkça tehdit ederek gözdağı verir.",
      result_kind: "ability_check",
      check_mode: "individual",
      ability: "cha",
      skill: "intimidation",
      dc: 10,
      marker,
      rationale: "Önceki ikna girişiminden farklı olarak açık tehdit kullanır; sonucun belirsizliği ve başarısızlığın bedeli vardır.",
    }],
    scene_bridge: {
      ...baseArgs.scene_bridge,
      transition: "await_roll",
      pending_markers: [marker],
    },
  };
  const { fetcher, calls } = makeFetch();
  try {
    const result = await applyGmUpdateV4(args, options(fetcher));
    assert.equal(result.ok, true);
    assert.ok(calls.some((call) => call.name === "dnd_apply_gm_update_v4"));
  } finally {
    memory.decisions = previousDecisions;
  }
});

test("scene bridge optionally validates a natural-language physical location transition", () => {
  const valid = {
    ...baseArgs.scene_bridge,
    location_transition: {
      location_key: "yalniz-kurt-hani-ana-salon",
      location_name: "Yalnız Kurt Hanı — Ana Salon",
      scene_type: "han",
      object_queries: ["ahşap masa", "şömine"],
    },
  };
  assert.equal(validateSceneBridgeContract(valid, baseArgs.narrative, []), null);
  assert.equal(
    validateSceneBridgeContract({
      ...baseArgs.scene_bridge,
      location_transition: { ...valid.location_transition, location_key: "Yalnız Kurt Hanı" },
    }, baseArgs.narrative, [] )?.code,
    "v4_scene_location_transition_key_invalid",
  );
  assert.equal(
    validateSceneBridgeContract({
      ...baseArgs.scene_bridge,
      location_transition: { ...valid.location_transition, scene_type: "2024-dungeon" },
    }, baseArgs.narrative, [] )?.code,
    "v4_scene_location_transition_type_invalid",
  );
  assert.equal(
    validateSceneBridgeContract({
      ...baseArgs.scene_bridge,
      location_transition: { ...valid.location_transition, object_queries: Array(9).fill("ahşap masa") },
    }, baseArgs.narrative, [] )?.code,
    "v4_scene_location_transition_object_queries_invalid",
  );
  assert.equal(
    validateSceneBridgeContract({
      ...baseArgs.scene_bridge,
      location_transition: { ...valid.location_transition, untrusted_sql: "drop table" },
    }, baseArgs.narrative, [] )?.code,
    "v4_scene_location_transition_unknown_field_untrusted_sql",
  );
});
