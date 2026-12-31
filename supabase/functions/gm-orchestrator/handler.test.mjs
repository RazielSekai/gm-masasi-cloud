import test from "node:test";
import assert from "node:assert/strict";
import mapEngine from "../_shared/gm-scene-engine.v1.js";
globalThis.GMSceneEngine = mapEngine;
import { createHandler, validateDndActionResolutionContract, canonicalizeActionResolutionMarkers, normalizeNullableNoRollFields, buildSceneFailureProgressionDirective, isMetaClarificationQuestion, validateSuccessfulDiscoveryOutcome, buildQuestionLoopDirective, validateNarrativeQuestionLoop, validateNarrativePlayerFacingContract, narrativeMaxOutputCharacters, narrativeNeedsCompaction, resolveDirectAddressedSceneNpcCandidates, buildActiveSceneNpcIds, isNpcConfirmedInScene, mergeCurrentTurnNpcSceneUpserts, reconcileActiveSceneNpcIdSet, validateToolCall, buildNarrativeContinuityContext } from "./handler.ts";
import { normalizePendingRollSubmission, normalizeJournalUpdates, normalizeMemoryPatch, V4_SUBMIT_TOOL } from "./v4-adapter.mjs";
import { signRuntimeAttestation } from "../_shared/gm-v5-attestation.ts";
import {
  NARRATIVE_BRIDGE_AUDIENCE,
  NARRATIVE_BRIDGE_CAPABILITIES,
  NARRATIVE_BRIDGE_COMMAND_TYPE,
  NARRATIVE_BRIDGE_POLICY_VERSION,
  narrativeBridgeRequestDigest,
  narrativeBridgeScopeDigest,
} from "../_shared/gm-v5-narrative-bridge.ts";

test("cast_fireball tool accepts only a slot level and bounded center cell", () => {
  assert.deepEqual(validateToolCall("cast_fireball", { slot_level: 3, origin_x: 12, origin_y: 7 }), {
    slot_level: 3, origin_x: 12, origin_y: 7,
  });
  assert.throws(() => validateToolCall("cast_fireball", { slot_level: 2, origin_x: 12, origin_y: 7 }), /invalid_fireball_cast_arguments/);
  assert.throws(() => validateToolCall("cast_fireball", { slot_level: 10, origin_x: 12, origin_y: 7 }), /invalid_fireball_cast_arguments/);
  assert.throws(() => validateToolCall("cast_fireball", { slot_level: 3, origin_x: 60, origin_y: 7 }), /invalid_fireball_cast_arguments/);
  assert.throws(() => validateToolCall("cast_fireball", { slot_level: 3, origin_x: 12, origin_y: 44 }), /invalid_fireball_cast_arguments/);
  assert.throws(() => validateToolCall("cast_fireball", { slot_level: 3, origin_x: 12, origin_y: 7, target_actor_ids: ["npc:enemy"] }), /invalid_fireball_cast_arguments/);
  assert.throws(() => validateToolCall("cast_fireball", { slot_level: 3, origin_x: 12, origin_y: 7, damage: "8d6" }), /invalid_fireball_cast_arguments/);
});

test("only the server session roster establishes active scene membership", () => {
  const ids = buildActiveSceneNpcIds(["npc:already-active", "npc:already-active", "not-an-npc-id"]);
  assert.deepEqual(ids, ["npc:already-active"]);
});

test("server scene roster overrides stale NPC in_scene flags for narrator prompts", () => {
  assert.equal(
    isNpcConfirmedInScene(
      { npc_id: "npc:old-flag", current_state: { in_scene: false }, scene_presence_evidence: false },
      ["npc:old-flag"],
    ),
    true,
  );
  assert.equal(
    isNpcConfirmedInScene(
      { npc_id: "npc:stale-flag", current_state: { in_scene: true }, scene_presence_evidence: false },
      ["npc:arven"],
    ),
    false,
  );
  assert.equal(
    isNpcConfirmedInScene(
      { npc_id: "npc:mentioned-in-scene-text", current_state: { in_scene: true }, scene_presence_evidence: true },
      [],
    ),
    false,
    "a name mention and a legacy in_scene flag do not establish current physical presence",
  );
});

test("only newly upserted in-scene NPCs named in this turn's narration join the active roster", () => {
  const ids = mergeCurrentTurnNpcSceneUpserts(
    ["npc:arven"],
    {
      narrative: "Deneme Muhafızı belgeleri inceler ve geçiş için bekler.",
      scene_bridge: { resolved_beat: "Muhafızın denetimi sürüyor." },
      memory_patch: {
        set: {},
        upsert: {
          npcs: [
            { id: "npc:deneme-muhafiz", name: "Deneme Muhafızı", in_scene: true },
            { id: "npc:uzak-patron", name: "Uzak Patron", in_scene: true },
            { id: "npc:stale-flag", name: "Eski Muhafız", in_scene: true },
            { id: "npc:offscene-ally", name: "Uzak Müttefik", in_scene: false },
          ],
        },
        remove: {},
      },
    },
  );
  assert.deepEqual(ids, ["npc:arven", "npc:deneme-muhafiz"]);
});

test("explicitly narrated NPC departures leave the server-owned scene roster", () => {
  const ids = mergeCurrentTurnNpcSceneUpserts(
    ["npc:arven", "npc:leaving-guard", "npc:unmentioned-ally", "npc:removed-npc"],
    {
      narrative: "Giden Muhafız avludan ayrılırken Yeni Nöbetçi kapının yanında yerini aldı.",
      scene_bridge: { resolved_beat: "Giden Muhafız artık sahnede değil." },
      memory_patch: {
        set: {},
        upsert: {
          npcs: [
            { id: "npc:leaving-guard", name: "Giden Muhafız", in_scene: false },
            { id: "npc:new-watch", name: "Yeni Nöbetçi", in_scene: true },
            { id: "npc:unmentioned-ally", name: "Gizli Müttefik", in_scene: false },
          ],
        },
        remove: { npcs: ["npc:removed-npc"] },
      },
    },
  );
  assert.deepEqual(ids, ["npc:arven", "npc:unmentioned-ally", "npc:new-watch"]);
});

test("accepted NPC departures replace the live scene roster Set instead of only appending", () => {
  const activeSceneNpcIds = new Set([
    "npc:arven",
    "npc:leaving-guard",
    "npc:unmentioned-ally",
    "npc:removed-npc",
  ]);
  reconcileActiveSceneNpcIdSet(activeSceneNpcIds, {
    narrative: "Giden Muhafız avludan ayrılırken Yeni Nöbetçi kapının yanında yerini aldı.",
    scene_bridge: { resolved_beat: "Giden Muhafız artık sahnede değil." },
    memory_patch: {
      set: {},
      upsert: {
        npcs: [
          { id: "npc:leaving-guard", name: "Giden Muhafız", in_scene: false },
          { id: "npc:new-watch", name: "Yeni Nöbetçi", in_scene: true },
          { id: "npc:unmentioned-ally", name: "Gizli Müttefik", in_scene: false },
        ],
      },
      remove: { npcs: ["npc:removed-npc"] },
    },
  });
  assert.deepEqual(
    [...activeSceneNpcIds],
    ["npc:arven", "npc:unmentioned-ally", "npc:new-watch"],
  );
  assert.equal(activeSceneNpcIds.has("npc:leaving-guard"), false);
  assert.equal(activeSceneNpcIds.has("npc:removed-npc"), false);
});

test("narrative continuity uses bounded recent resolutions, not the cumulative resolved-hook archive", () => {
  const context = buildNarrativeContinuityContext({
    npc_reactions: [" tepki-1 ", "tepki-2", "tepki-3"],
    active_hooks: ["açık-1", "açık-2", "açık-3", "açık-4"],
    last_resolved_hooks: ["son turda çözülen-1", "son turda çözülen-2", "son turda çözülen-3"],
    resolved_hooks: ["HISTORICAL_RESOLVED_ARCHIVE_MUST_NOT_BE_FORWARDED"],
  });
  assert.deepEqual(context, {
    npc_reactions: ["tepki-1", "tepki-2"],
    active_hooks: ["açık-1", "açık-2", "açık-3"],
    recently_resolved_hooks: ["son turda çözülen-1", "son turda çözülen-2"],
  });
  assert.equal(JSON.stringify(context).includes("HISTORICAL_RESOLVED_ARCHIVE_MUST_NOT_BE_FORWARDED"), false);
});

const userId = "12345678-1234-4234-8234-123456789abc";
const roomId = "87654321-4321-4321-8321-cba987654321";
const userJwt = "Bearer aaa.bbb.ccc";
const geminiKey = "TEST_GEMINI_SECRET";
const gmKey = "ROOM_GM_SECRET";

test("malformed optional journal rows are discarded without blocking valid journal data", () => {
  const valid = {
    event_key: "test-room-t17-development",
    chapter_key: "kulkapaninin-kuzey-kervanlari",
    chapter_title: "Kuzey Kervanlarının İzinde",
    kind: "development",
    title: "Kervan izleri yeniden belirdi",
    summary: "Nero, kervanın geçtiği yöne dair yeni bir işaret fark eder.",
    details: "Yağmurun dağıttığı izlerin arasında kumaş lifi görülür.",
  };
  assert.deepEqual(normalizeJournalUpdates([valid]), [valid]);
  assert.deepEqual(normalizeJournalUpdates([{
    event_key: "bad-event",
    chapter_key: "chapter",
    chapter_title: null,
    kind: "discovery",
    title: "Başlık",
    summary: "Özet",
  }]), []);
  assert.deepEqual(normalizeJournalUpdates([{
    event_key: "bad-kind",
    chapter_key: "chapter",
    chapter_title: "Bölüm",
    kind: "unlisted_kind",
    title: "Başlık",
    summary: "Özet",
  }]), []);
  assert.deepEqual(normalizeJournalUpdates("not-an-array"), []);
});

test("journal keys are normalized to the exact legacy database slug contract", () => {
  const [normalized] = normalizeJournalUpdates([{
    event_key: "GM_Tur17_Külkapanı/Keşif",
    chapter_key: "Külkapanı_Bölümü",
    chapter_title: "Kuzey Kervanlarının İzinde",
    kind: "discovery",
    title: "Yeni iz bulundu",
    summary: "Çamurda yeni bir ayak izi fark edildi.",
  }]);

  assert.equal(normalized.event_key, "gm-tur17-kulkapani-kesif");
  assert.equal(normalized.chapter_key, "kulkapani-bolumu");
  assert.match(normalized.event_key, /^[a-z0-9]+(-[a-z0-9]+)*$/);
  assert.match(normalized.chapter_key, /^[a-z0-9]+(-[a-z0-9]+)*$/);
  assert.ok(normalized.event_key.length <= 100);
  assert.ok(normalized.chapter_key.length <= 80);

  assert.deepEqual(normalizeJournalUpdates([{
    event_key: "!!!",
    chapter_key: "chapter",
    chapter_title: "Bölüm",
    kind: "discovery",
    title: "Başlık",
    summary: "Özet",
  }]), [], "keys that cannot become a non-empty slug are dropped as optional metadata");

  assert.deepEqual(normalizeJournalUpdates([{
    event_key: "a".repeat(101),
    chapter_key: "chapter",
    chapter_title: "Bölüm",
    kind: "discovery",
    title: "Başlık",
    summary: "Özet",
  }]), [], "an event key beyond the database limit cannot reach the V2 RPC");
  assert.deepEqual(normalizeJournalUpdates([{
    event_key: "event",
    chapter_key: "a".repeat(81),
    chapter_title: "Bölüm",
    kind: "discovery",
    title: "Başlık",
    summary: "Özet",
  }]), [], "a chapter key beyond the database limit cannot reach the V2 RPC");
});

test("misplaced memory collection arrays are preserved and canonicalized under upsert", () => {
  const legacyNpc = { id: "npc:hanci", name: "Hancı", role: "Han sahibi" };
  const canonicalNpc = { id: "npc:kasap", name: "Kasap", role: "Esnaf" };
  const quest = { id: "quest-kervan-izi", title: "Kervan izini bul" };

  assert.deepEqual(normalizeMemoryPatch({ npcs: [legacyNpc] }), {
    set: {},
    upsert: { npcs: [legacyNpc] },
    remove: {},
  });

  assert.deepEqual(normalizeMemoryPatch({
    set: { scene: "Külkapanı Hanı" },
    upsert: { npcs: [canonicalNpc] },
    remove: {},
    npcs: [legacyNpc],
    quests: [quest],
  }), {
    set: { scene: "Külkapanı Hanı" },
    upsert: { npcs: [canonicalNpc, legacyNpc], quests: [quest] },
    remove: {},
  });
});

test("memory patch normalization still rejects unknown roots and malformed legacy collections", () => {
  assert.throws(
    () => normalizeMemoryPatch({ unknown_collection: [] }),
    /v4_memory_patch_unknown_root_unknown_collection/,
  );
  assert.throws(
    () => normalizeMemoryPatch({ npcs: { id: "npc:hanci", name: "Hancı" } }),
    /v4_memory_patch_legacy_root_npcs_not_array/,
  );
  assert.throws(
    () => normalizeMemoryPatch({ upsert: { npcs: "not-an-array" }, npcs: [] }),
    /v4_memory_patch_npcs_upsert_invalid/,
  );
});

test("V4 submit tool keeps a Gemini-compatible shallow memory patch schema", () => {
  const memoryPatch = V4_SUBMIT_TOOL.parameters.properties.memory_patch;
  assert.deepEqual(memoryPatch.required, ["set", "upsert", "remove"]);
  assert.equal(memoryPatch.additionalProperties, false);
  assert.deepEqual(Object.keys(memoryPatch.properties), ["set", "upsert", "remove"]);
  assert.equal(memoryPatch.properties.set.type, "object");
  assert.equal(memoryPatch.properties.upsert.type, "object");
  assert.equal(memoryPatch.properties.remove.type, "object");
  assert.match(memoryPatch.description, /NPC.*upsert/);
  assert.match(memoryPatch.description, /koleksiyon dizilerini doğrudan köke değil/);
});

test("V4 submit tool publishes a typed journal record schema", () => {
  const journal = V4_SUBMIT_TOOL.parameters.properties.journal_updates;
  assert.equal(journal.type, "array");
  assert.equal(journal.maxItems, 1);
  assert.equal(journal.items.properties.event_key.type, "string");
  assert.equal(journal.items.properties.event_key.maxLength, 100);
  assert.equal(journal.items.properties.chapter_key.maxLength, 80);
  assert.equal(journal.items.properties.kind.enum.includes("discovery"), true);
  assert.deepEqual(journal.items.required, [
    "event_key", "chapter_key", "chapter_title", "kind", "title", "summary",
  ]);
  assert.equal(journal.items.additionalProperties, false);
});


const response = (body, status = 200) => new Response(JSON.stringify(body), { status });
function noRollResolution(actionSummary) {
  return [{
    player_id: userId,
    action_summary: actionSummary,
    result_kind: "no_roll",
    check_mode: "individual",
    marker: "",
    rationale: "Bu sıradan hareketin sonucu otomatik ve güvenli; başarısızlığın anlamlı bir sonucu yok.",
  }];
}

function abilityCheckResolution({ actionSummary, ability, skill, dc, marker, checkMode = "individual", groupId }) {
  return [{
    player_id: userId,
    action_summary: actionSummary,
    result_kind: "ability_check",
    check_mode: checkMode,
    ...(groupId ? { check_group_id: groupId } : {}),
    ability,
    ...(skill ? { skill } : {}),
    dc,
    marker,
    rationale: "Bu eylem başarısız olursa zaman kaybedilir ve mevcut fırsat kaçabilir; seçilen beceri eylemin niteliğine uygun.",
  }];
}

function withSceneBridge(submission, playerHookOverride) {
  const markers = (Array.isArray(submission.action_resolution) ? submission.action_resolution : [])
    .map((item) => item?.marker).filter((marker) => typeof marker === "string" && marker.length > 0);
  const prose = String(submission.narrative || "")
    .replace(/\[\[(?:ZAR_ISTEGI|SALDIRI_ISTEGI|INISIYATIF_ISTEGI):[^\]\r\n]+\]\]/gu, "")
    .trim();
  const playerHook = playerHookOverride || prose.slice(-Math.min(80, prose.length));
  return {
    ...submission,
    scene_bridge: {
      current_stage: "Test sahnesi",
      resolved_beat: markers.length ? "Oyuncu denemesini yaptı; zar sonucu bekleniyor." : "Oyuncunun mevcut eylemi sahnede işlendi.",
      transition: markers.length ? "await_roll" : "await_player",
      next_step: markers.length ? "Zar sonucu geldikten sonra bu sahnedeki denemenin sonucu işlenecek." : "Oyuncu sahnedeki somut sonraki hamlesini seçer.",
      player_hook: playerHook,
      active_hook: "Test sahnesindeki somut sonraki karar ve hedef takip edilecek.",
      pending_markers: markers,
      resolved_hooks: [],
    },
  };
}



function fixtureGateway() {
  return {
    protocol: "GM_CONTEXT_V1",
    schema_version: 1,
    request_id: "12345678-1234-4234-8234-123456789abd",
    bundle: { scene: "Külkapanı Hanı", quests: [{ id: "quest-1", title: "Kuzey izi" }] },
    bundle_parts: [],
    manifest: { included: ["scene", "quests"], excluded: [] },
    warnings: [],
    tool_execution: [{ name: "get_gm_memory", status: "ok", count: 2 }],
    metrics: { duration_ms: 4 },
  };
}

function setup({ interactionsReplies = [], runtimeReplies = [], gateway = fixtureGateway(), auth = response({ id: userId, is_anonymous: false }), env = {}, rpcReplies = {}, adventureContext = null } = {}) {
  const calls = [];
  const handler = createHandler({
    env: name => ({
      SUPABASE_URL: "https://test.supabase.co",
      SUPABASE_ANON_KEY: "TEST_PUBLISHABLE",
      GEMINI_API_KEY: geminiKey,
      GEMINI_MODEL: "gemini-3.1-flash-lite",
      GM_NARRATOR_TEST_USER_IDS: userId,
      GM_CONTEXT_ALLOWED_ORIGINS: "https://example.test",
      ...env,
    })[name],
    uuid: () => "12345678-1234-4234-8234-123456789abe",
    timeoutMs: 5_000,
    fetch: async (url, init = {}) => {
      calls.push({ url: String(url), init });
      if (String(url).includes("/auth/v1/user")) return auth;
      if (String(url).includes("/functions/v1/gm-context")) return response(gateway);
      if (String(url).includes("/functions/v1/gm-adventure-admin")) {
        return response({
          protocol: "GM_ADVENTURE_ADMIN_V1",
          ok: true,
          status: adventureContext ? "context_ready" : "not_assigned",
          ...(adventureContext ? { context: adventureContext } : {}),
        });
      }
      if (String(url).includes("/functions/v1/gm-v5-runtime")) {
        const next = runtimeReplies.shift();
        if (next === undefined) throw new Error("missing_runtime_fixture");
        return next instanceof Response ? next : response(next);
      }
      if (String(url).includes("/rpc/")) {
        const name = String(url).split("/rpc/")[1];
        const next = rpcReplies[name];
        if (next === undefined && name === "dnd_get_gm_update_v4_receipt_status_v1") {
          return response({ found: false });
        }
        if (next === undefined && name === "dnd_get_gm_pending_roll_outcomes_v1") {
          const rosterFixture = rpcReplies.dnd_get_gm_player_roster_v1;
          const roomId = rosterFixture && typeof rosterFixture.room_id === "string"
            ? rosterFixture.room_id
            : "10000000-0000-4000-8000-000000000001";
          return response({ room_id: roomId, turn_no: 12, outcomes: [] });
        }
        if (next === undefined && name === "dnd_get_gm_player_roster_v1") {
          return response({
            room_id: "10000000-0000-4000-8000-000000000001",
            players: [{ id: userId, display_name: "Test Player" }],
          });
        }
        if (next === undefined && name === "dnd_get_gm_inventory_delta_v4") {
          return response({
            batch_id: "30000000-0000-4000-8000-000000000001",
            from_seq: 0,
            through_seq: 44,
            is_handoff_snapshot: false,
            events: [{
              event_seq: 44,
              player_id: userId,
              player_name: "Test Player",
              event_type: "initial_snapshot",
              item_instance_id: null,
              event_payload: { items: [], currency: { cp: 0, sp: 0, ep: 0, gp: 0, pp: 0 } },
            }],
            event_count: 1,
          });
        }
        if (next === undefined) throw new Error(`missing_rpc_fixture_${name}`);
        return next instanceof Response ? next : response(next);
      }      if (String(url).includes("generativelanguage.googleapis.com/v1beta/interactions")) {
        assert.equal(init.headers["x-goog-api-key"], geminiKey);
        assert.equal(String(init.body).includes(geminiKey), false);
        const next = interactionsReplies.shift();
        if (!next) throw new Error("missing_interaction_fixture");
        return next instanceof Response ? next : response(next);
      }
      throw new Error("unexpected_fetch_target");
    },
  });
  return { handler, calls };
}

function req({ body, origin, token = userJwt, method = "POST", headers = {} } = {}) {
  return new Request("https://test.supabase.co/functions/v1/gm-orchestrator", {
    method,
    headers: {
      "content-type": "application/json",
      ...(token ? { authorization: token } : {}),
      ...(origin ? { origin } : {}),
      ...headers,
    },
    ...(method === "POST" ? { body: JSON.stringify(body ?? {
      protocol: "GM_ORCHESTRATOR_V1",
      schema_version: 1,
      room_code: "TESTROOM",
      gm_key: gmKey,
      user_message: "Arven'in bakır jetonuyla ilgili geçmişte ne olmuştu?",
    }) } : {}),
  });
}

test("Interactions API function-call round trip returns real-shaped archive result before final narration", async () => {
  const { handler, calls } = setup({
    interactionsReplies: [
      {
        status: "requires_action",
        steps: [
          { type: "user_input", content: [{ type: "text", text: "test prompt" }] },
          { type: "thought", signature: "OPAQUE_THOUGHT_SIGNATURE" },
          { type: "function_call", id: "call-story-1", name: "search_story_archive", arguments: { query: "Arven bakır jeton", limit: 4 }, status: "waiting" },
        ],
        usage: { total_input_tokens: 100, total_output_tokens: 8, total_thought_tokens: 4, total_tokens: 112 },
      },
      {
        status: "completed",
        steps: [
          { type: "function_result", call_id: "call-story-1", name: "search_story_archive", result: [{ type: "text", text: "{\"ok\":true}" }] },
          { type: "model_output", status: "done", content: [{ type: "text", text: "Arşivdeki kayda göre Arven'in jetonu kuzey kervanıyla bağlantılı." }] },
        ],
        usage: { total_input_tokens: 120, total_output_tokens: 20, total_thought_tokens: 6, total_tokens: 146 },
      },
    ],
  });
  const result = await handler(req());
  const body = await result.json();
  assert.equal(result.status, 200);
  assert.equal(body.ok, true);
  assert.equal(body.function_calls, 1);
  assert.equal(body.provider_state, "stateless");
  assert.deepEqual(body.usage, { input_tokens: 220, output_tokens: 28, thought_tokens: 10, total_tokens: 258 });
  assert.match(body.text, /kuzey kervanıyla/);

  const gatewayCalls = calls.filter(x => x.url.includes("/functions/v1/gm-context"));
  assert.equal(gatewayCalls.length, 2);
    const initialGatewayBody = JSON.parse(gatewayCalls[0].init.body);
  assert.equal(initialGatewayBody.gm_key, gmKey);
  assert.equal(initialGatewayBody.tool_calls, undefined);
  const searchGatewayBody = JSON.parse(gatewayCalls[1].init.body);
  assert.equal(searchGatewayBody.tool_calls[0].name, "search_story_archive");
  assert.equal(searchGatewayBody.tool_calls[0].arguments.query, "Arven bakır jeton");

  const interactionCalls = calls.filter(x => x.url.includes("/v1beta/interactions"));
  assert.equal(interactionCalls.length, 2);
  const first = JSON.parse(interactionCalls[0].init.body);
  assert.equal(first.model, "gemini-3.1-flash-lite");
  assert.equal(first.store, false);
  assert.match(first.system_instruction, /D&D 5e 2014/);
  assert.match(first.system_instruction, /OYUN İÇİ SAHNE ANLATICISI/);
  assert.match(first.system_instruction, /olay özeti, tur raporu veya karakter tanıtım özeti değil/i);
  assert.match(first.system_instruction, /Farklı yerlerdeki karakterleri birleştirme/i);
  assert.match(first.system_instruction, /DOĞAL ANLATIM TEMPOSU/i);
  assert.match(first.system_instruction, /DOĞRUDAN HAMLEYE YANIT/i);
  assert.doesNotMatch(first.system_instruction, /ANLATI YÖNETMENİ V1|450–900 Türkçe karakter|mutlak üst sınır/);
  assert.match(first.system_instruction, /submit_gm_update_v4 bulunuyorsa kalıcı yazma yapabilirsin/);
  assert.match(first.system_instruction, /EYLEM ÇÖZÜMLEME VE SAHNE KÖPRÜSÜ/);
  assert.match(first.system_instruction, /KONTROLÜN BEKLEME NOKTASI/);
  assert.match(first.system_instruction, /hancı silah vermeden önce güvence bekliyorsa/i);
  assert.match(first.system_instruction, /kayıp kızın izini bulmak için çevreyi araştırıyor/i);
  assert.match(first.system_instruction, /SONUÇTAN SONRA SAHNE KÖPRÜSÜ/);
  assert.match(first.system_instruction, /memory_patch\.upsert\.quests/);
  assert.match(first.system_instruction, /journal_updates/);
  assert.equal(first.tools.length, 9);
  assert.ok(first.tools.every(item => item.type === "function" && item.parameters && item.parametersJsonSchema === undefined));
  assert.equal(first.tools.find(item => item.name === "search_story_archive").parameters.additionalProperties, false);
  const encounterTool = first.tools.find(item => item.name === "start_v5_encounter");
  assert.ok(encounterTool);
  assert.deepEqual(encounterTool.parameters.required, ["reason"]);
  assert.equal(encounterTool.parameters.additionalProperties, false);
  const fireballTool = first.tools.find(item => item.name === "cast_fireball");
  assert.ok(fireballTool);
  assert.deepEqual(fireballTool.parameters.required, ["slot_level", "origin_x", "origin_y"]);
  assert.equal(fireballTool.parameters.additionalProperties, false);
  assert.equal(JSON.stringify(first).includes(gmKey), false);

  const second = JSON.parse(interactionCalls[1].init.body);
  assert.equal(second.system_instruction, first.system_instruction);
  assert.equal(second.store, false);
  assert.equal(second.previous_interaction_id, undefined);
  assert.deepEqual(second.input[0], {
    type: "user_input",
    content: [{ type: "text", text: second.input[0].content[0].text }],
  });
  assert.deepEqual(second.input[1], {
    type: "thought",
    signature: "OPAQUE_THOUGHT_SIGNATURE",
  });
  assert.equal(second.input[2].type, "function_call");
  assert.equal(second.input[2].id, "call-story-1");
  assert.equal(second.input[3].type, "function_result");
  assert.equal(second.input[3].call_id, "call-story-1");
  assert.equal(second.input[3].name, "search_story_archive");
  const returned = JSON.parse(second.input[3].result[0].text);
  assert.deepEqual(returned.result.bundle, {
    scene: "Külkapanı Hanı",
    quests: [{ id: "quest-1", title: "Kuzey izi" }],
  });
  assert.equal(JSON.stringify(body).includes(gmKey), false);
});


test("Gemini GM starts a V5 encounter through the authenticated Runtime only after the active-encounter check", async () => {
  const encounterId = "a0000000-0000-4000-8000-000000000001";
  const gmRequestId = "a1000000-0000-4000-8000-000000000001";
  const gmOperationId = "a2000000-0000-4000-8000-000000000001";
  const { handler, calls } = setup({
    runtimeReplies: [
      {
        protocol: "GM_GAME_RESULT_V1",
        status: "not_found",
        owner_result: { status: "not_found" },
      },
      {
        protocol: "GM_GAME_RESULT_V1",
        status: "committed",
        owner_result: {
          status: "committed",
          receipt: {
            encounter_id: encounterId,
            status: "collecting_initiative",
            roster: { players: [{ actor_id: userId, display_name: "Test Player" }], npcs: [] },
          },
        },
      },
    ],
    interactionsReplies: [
      {
        status: "requires_action",
        steps: [{
          type: "function_call",
          id: "call-v5-start-1",
          name: "start_v5_encounter",
          arguments: { reason: "Kervan muhafızları silah çekerek ilk saldırıyı yaptı." },
        }],
        usage: { total_input_tokens: 100, total_output_tokens: 20, total_tokens: 120 },
      },
      {
        status: "completed",
        steps: [
          {
            type: "function_result",
            call_id: "call-v5-start-1",
            name: "start_v5_encounter",
            result: [{ type: "text", text: "{\"ok\":true}" }],
          },
          {
            type: "model_output",
            content: [{ type: "text", text: "Çatışma başladı; inisiyatif zarları bekleniyor." }],
          },
        ],
        usage: { total_input_tokens: 120, total_output_tokens: 25, total_tokens: 145 },
      },
    ],
  });

  const result = await handler(req({ body: {
    protocol: "GM_ORCHESTRATOR_V1",
    schema_version: 1,
    request_id: gmRequestId,
    operation_id: gmOperationId,
    room_code: "TESTROOM",
    gm_key: gmKey,
    user_message: "Kervan muhafızları silah çekerek ilk saldırıyı yaptı.",
  } }));
  const body = await result.json();
  assert.equal(result.status, 200);
  assert.equal(body.ok, true);
  assert.match(body.text, /Çatışma başladı/);
  assert.equal(body.function_calls, 1);

  const runtimeCalls = calls.filter(call => call.url.includes("/functions/v1/gm-v5-runtime"));
  assert.equal(runtimeCalls.length, 2);
  const query = JSON.parse(runtimeCalls[0].init.body);
  const create = JSON.parse(runtimeCalls[1].init.body);
  assert.equal(query.action, "query_active_encounter");
  assert.equal(create.action, "execute");
  assert.equal(create.command_type, "encounter.create");
  assert.equal(create.payload.npc_ids.length, 0);
  assert.equal(create.room_auth.room_code, "TESTROOM");
  assert.equal(create.room_auth.gm_key, gmKey);
  assert.equal(runtimeCalls[0].init.headers.authorization, userJwt);
  assert.equal(runtimeCalls[1].init.headers.authorization, userJwt);
  assert.equal(create.request_id, "12345678-1234-4234-8234-123456789abe");
  assert.equal(create.operation_id, gmOperationId);
  assert.equal(create.idempotency_key, "gemini-combat:TESTROOM:" + gmOperationId);

  const interactions = calls.filter(call => call.url.includes("generativelanguage.googleapis.com/v1beta/interactions"));
  const first = JSON.parse(interactions[0].init.body);
  assert.ok(first.tools.some(tool => tool.name === "start_v5_encounter"));
  const second = JSON.parse(interactions[1].init.body);
  const toolResult = second.input.find(step => step.type === "function_result" && step.name === "start_v5_encounter");
  assert.ok(toolResult);
  const toolPayload = JSON.parse(toolResult.result[0].text);
  assert.equal(toolPayload.ok, true);
  assert.equal(toolPayload.result.status, "created");
  assert.equal(toolPayload.result.encounter_id, encounterId);
});

test("Gemini inspects the scene before revealing Fireball cast tool and sends only slot and point", async () => {
  const gmRequestId = "a1000000-0000-4000-8000-000000000031";
  const gmOperationId = "a2000000-0000-4000-8000-000000000031";
  const { handler, calls } = setup({
    rpcReplies: {
      s02_scene_gm_read_v1: {
        status: "ok",
        revision: 54,
        scene: { type: "orman", seed: "fireball-scene", width: 40, height: 28, entities: [] },
      },
    },
    runtimeReplies: [{
      protocol: "GM_GAME_RESULT_V1",
      status: "committed",
      target_actor_ids: ["npc:bandit"],
      object_entity_ids: ["flammable-firewood"],
      committed_event_ids: ["event-fireball-1"],
      resulting_revision: 55,
      owner_result: { status: "committed" },
    }],
    interactionsReplies: [
      {
        status: "requires_action",
        steps: [{
          type: "function_call",
          id: "call-inspect-before-fireball",
          name: "inspect_scene",
          arguments: {},
        }],
        usage: { total_input_tokens: 80, total_output_tokens: 12, total_tokens: 92 },
      },
      {
        status: "requires_action",
        steps: [{
          type: "function_call",
          id: "call-fireball-1",
          name: "cast_fireball",
          arguments: { slot_level: 4, origin_x: 12, origin_y: 7 },
        }],
        usage: { total_input_tokens: 100, total_output_tokens: 20, total_tokens: 120 },
      },
      {
        status: "completed",
        steps: [
          {
            type: "function_result",
            call_id: "call-fireball-1",
            name: "cast_fireball",
            result: [{ type: "text", text: "{\"ok\":true}" }],
          },
          {
            type: "model_output",
            content: [{ type: "text", text: "Alevtopu duvarın köşesini dolaşıp haydutların ve yerdeki kuru odunun üzerine yayıldı." }],
          },
        ],
        usage: { total_input_tokens: 120, total_output_tokens: 25, total_tokens: 145 },
      },
    ],
  });
  const result = await handler(req({ body: {
    protocol: "GM_ORCHESTRATOR_V1",
    schema_version: 1,
    request_id: gmRequestId,
    operation_id: gmOperationId,
    room_code: "TESTROOM",
    gm_key: gmKey,
    user_message: "Raziel Alevtopu büyüsünü doğu duvarının arkasındaki haydutların bulunduğu kareye atıyor.",
  } }));
  const body = await result.json();
  assert.equal(result.status, 200);
  assert.equal(body.ok, true);
  assert.match(body.text, /Alevtopu/);
  assert.equal(body.function_calls, 2);

  const runtimeCalls = calls.filter(call => call.url.includes("/functions/v1/gm-v5-runtime"));
  assert.equal(runtimeCalls.length, 1);
  const runtimeCall = JSON.parse(runtimeCalls[0].init.body);
  assert.equal(runtimeCall.action, "cast_fireball");
  assert.equal(runtimeCall.command_type, "combat.spell.fireball.cast");
  assert.equal(runtimeCall.request_id, gmOperationId);
  assert.equal(runtimeCall.operation_id, gmOperationId);
  assert.equal(runtimeCall.idempotency_key, "gemini-fireball:TESTROOM:" + gmOperationId);
  assert.deepEqual(runtimeCall.payload, { slot_level: 4, origin_x: 12, origin_y: 7 });
  assert.deepEqual(Object.keys(runtimeCall.payload).sort(), ["origin_x", "origin_y", "slot_level"]);
  assert.equal(runtimeCall.room_auth.room_code, "TESTROOM");
  assert.equal(runtimeCall.room_auth.gm_key, gmKey);
  assert.equal(runtimeCalls[0].init.headers.authorization, userJwt);

  const interactions = calls.filter(call => call.url.includes("/v1beta/interactions"));
  assert.equal(interactions.length, 3);
  const first = JSON.parse(interactions[0].init.body);
  assert.ok(first.tools.some(tool => tool.name === "inspect_scene"));
  assert.equal(first.tools.some(tool => tool.name === "cast_fireball"), false);
  const second = JSON.parse(interactions[1].init.body);
  const sceneResult = second.input.find(step => step.type === "function_result" && step.name === "inspect_scene");
  assert.ok(sceneResult);
  assert.equal(second.tools.some(tool => tool.name === "cast_fireball"), true);
  const third = JSON.parse(interactions[2].init.body);
  const toolResult = third.input.find(step => step.type === "function_result" && step.name === "cast_fireball");
  assert.ok(toolResult);
  const toolPayload = JSON.parse(toolResult.result[0].text);
  assert.equal(toolPayload.ok, true);
  assert.equal(toolPayload.result.status, "committed");
  assert.deepEqual(toolPayload.result.target_actor_ids, ["npc:bandit"]);
  assert.deepEqual(toolPayload.result.object_entity_ids, ["flammable-firewood"]);
  assert.deepEqual(toolPayload.result.area_origin, { x: 12, y: 7 });
  assert.equal(JSON.stringify(first).includes(gmKey), false);
  assert.equal(JSON.stringify(body).includes(gmKey), false);
});

test("Gemini does not create a duplicate V5 encounter when Runtime reports one is already active", async () => {
  const encounterId = "a0000000-0000-4000-8000-000000000002";
  const { handler, calls } = setup({
    runtimeReplies: [{
      protocol: "GM_GAME_RESULT_V1",
      status: "found",
      encounter: {
        encounter_id: encounterId,
        status: "active",
        roster: { players: [], npcs: [] },
      },
      owner_result: { status: "found" },
    }],
    interactionsReplies: [
      {
        status: "requires_action",
        steps: [{
          type: "function_call",
          id: "call-v5-start-existing",
          name: "start_v5_encounter",
          arguments: { reason: "Muhafız saldırısı başladı." },
        }],
      },
      {
        status: "completed",
        steps: [
          {
            type: "function_result",
            call_id: "call-v5-start-existing",
            name: "start_v5_encounter",
            result: [{ type: "text", text: "{\"ok\":true}" }],
          },
          { type: "model_output", content: [{ type: "text", text: "Mevcut çatışma sürüyor." }] },
        ],
      },
    ],
  });
  const result = await handler(req());
  assert.equal(result.status, 200);
  assert.equal(calls.filter(call => call.url.includes("/functions/v1/gm-v5-runtime")).length, 1);
  const interactions = calls.filter(call => call.url.includes("generativelanguage.googleapis.com/v1beta/interactions"));
  const toolResult = JSON.parse(interactions[1].init.body).input.find(step => step.type === "function_result");
  const payload = JSON.parse(toolResult.result[0].text);
  assert.equal(payload.result.status, "already_active");
  assert.equal(payload.result.encounter_id, encounterId);
});

test("GM-private NPC knowledge reaches internal roleplay calls but never player-facing responses or tool results", async () => {
  const privateMarker = "INTERNAL_NPC_AGENDA_CANARY_MUST_NOT_REACH_PLAYER_NARRATOR";
  const base = fixtureGateway();
  const gateway = {
    ...base,
    bundle: {
      ...base.bundle,
      active_state: { scene: "Deneme Geçidi" },
      narrative_context: {
        session: {
          tension: 10,
          stored_active_scene_npc_ids: ["npc:deneme-kervancisi"],
          npc_reactions: ["Deneme Kervancısı önce bakır jeton hakkında kaçamak cevap verdi."],
          active_hooks: ["Kervancının bakır jetonla ilgili sakladığı bilgi hâlâ açık."],
          last_resolved_hooks: ["LAST_TURN_RESOLVED_KERVAN_BORCU"],
          resolved_hooks: ["HISTORICAL_RESOLVED_ARCHIVE_MUST_NOT_BE_FORWARDED"],
        },
        npc_context: [{
          npc_id: "npc:deneme-kervancisi",
          name: "Deneme Kervancısı",
          private_agenda: privateMarker,
          known_fact_refs: ["GM_PRIVATE_KNOWN_FACT"],
          unaware_fact_refs: ["GM_PRIVATE_UNAWARE_FACT"],
          current_state: { status: "active", location: "Deneme Geçidi", in_scene: true },
          relationships: [{ display_name: "Test Oyuncusu", trust: 5, romance: 0, jealousy: 0 }],
        }],
      },
    },
    warnings: [
      "private_character_field_excluded:PRIVATE_APPEARANCE_FIELD_CANARY",
      "unknown_memory_field_not_projected:PRIVATE_UNKNOWN_FIELD_CANARY",
      "get_npc_context_readonly:PRIVATE_RPC_ERROR_CANARY",
      "additional-warning:PRIVATE_WARNING_TEXT_CANARY",
    ],
    manifest: {
      warnings: [
        "private_character_field_excluded:PRIVATE_APPEARANCE_FIELD_CANARY",
        "unknown_memory_field_not_projected:PRIVATE_UNKNOWN_FIELD_CANARY",
        "get_npc_context_readonly:PRIVATE_RPC_ERROR_CANARY",
        "additional-warning:PRIVATE_WARNING_TEXT_CANARY",
      ],
      included: [
        { source_id: "scene:active", kind: "scene" },
        { source_id: "narrative_npc:npc:deneme-kervancisi", kind: "npc_context" },
      ],
      excluded: [],
      source_coverage: { active_gm_memory: "loaded", narrative_private_context: "loaded" },
    },
    tool_execution: [
      { name: "get_gm_memory", status: "ok", count: 11 },
      { name: "get_npc_context_readonly", status: "ok", count: 1 },
    ],
  };
  const plannerJson = JSON.stringify({
    npc_actions: [{
      npc_id: "npc:deneme-kervancisi",
      behavior: "change_subject",
      manner: "guarded",
    }],
  });
  const { handler, calls } = setup({
    gateway,
    interactionsReplies: [
      {
        status: "completed",
        steps: [{ type: "model_output", content: [{ type: "text", text: plannerJson }] }],
        usage: { total_input_tokens: 30, total_output_tokens: 10, total_thought_tokens: 3, total_tokens: 43 },
      },
      {
        status: "requires_action",
        steps: [{
          type: "function_call",
          id: "call-private-npc",
          name: "get_npc_context",
          arguments: { npc_ids: ["npc:deneme-kervancisi"] },
        }],
        usage: { total_input_tokens: 100, total_output_tokens: 12, total_tokens: 112 },
      },
      {
        status: "completed",
        steps: [
          {
            type: "function_result",
            call_id: "call-private-npc",
            name: "get_npc_context",
            result: [{ type: "text", text: JSON.stringify({ ok: true }) }],
          },
          {
            type: "model_output",
            content: [{ type: "text", text: "Deneme Kervancısı temkinli bir tavırla konuyu başka yöne çeker." }],
          },
        ],
        usage: { total_input_tokens: 150, total_output_tokens: 30, total_tokens: 180 },
      },
    ],
  });

  const response = await handler(req());
  const body = await response.json();
  assert.equal(response.status, 200);
  assert.equal(body.ok, true);
  assert.equal(body.function_calls, 1);
  assert.deepEqual(body.usage, { input_tokens: 280, output_tokens: 52, thought_tokens: 3, total_tokens: 335 });
  assert.doesNotMatch(body.text, /INTERNAL_NPC_AGENDA|GM_PRIVATE_KNOWN_FACT|GM_PRIVATE_UNAWARE_FACT/);
  assert.equal(JSON.stringify(body.context.manifest).includes("narrative_npc:"), false);
  assert.equal(JSON.stringify(body.context.manifest).includes("narrative_private_context"), false);
  assert.equal(body.context.tool_execution.some(item => item.name === "get_npc_context_readonly"), false);
  assert.doesNotMatch(JSON.stringify(body.context), /INTERNAL_NPC_AGENDA|GM_PRIVATE_KNOWN_FACT|GM_PRIVATE_UNAWARE_FACT/);
  assert.doesNotMatch(JSON.stringify(body.context.warnings), /PRIVATE_APPEARANCE_FIELD_CANARY|PRIVATE_UNKNOWN_FIELD_CANARY|PRIVATE_RPC_ERROR_CANARY|PRIVATE_WARNING_TEXT_CANARY/);
  assert.doesNotMatch(JSON.stringify(body.context.manifest.warnings), /PRIVATE_APPEARANCE_FIELD_CANARY|PRIVATE_UNKNOWN_FIELD_CANARY|PRIVATE_RPC_ERROR_CANARY|PRIVATE_WARNING_TEXT_CANARY/);
  assert.ok(body.context.manifest.warnings.includes("private_character_data_excluded"));
  assert.ok(body.context.warnings.includes("private_character_data_excluded"));
  assert.ok(body.context.warnings.includes("unknown_memory_field_not_projected"));
  assert.ok(body.context.warnings.includes("npc_context_unavailable"));
  assert.ok(body.context.warnings.includes("additional_context_warning"));

  const interactions = calls.filter(call => call.url.includes("/v1beta/interactions"));
  assert.equal(interactions.length, 3);

  const plannerRequest = JSON.parse(interactions[0].init.body);
  assert.equal(plannerRequest.store, false);
  assert.equal(plannerRequest.tools, undefined);
  assert.equal(plannerRequest.response_format[0].mime_type, "application/json");
  assert.equal(JSON.stringify(plannerRequest.input).includes(privateMarker), true);
  assert.equal(JSON.stringify(plannerRequest.input).includes("GM_PRIVATE_KNOWN_FACT"), true);

  const playerFirst = JSON.parse(interactions[1].init.body);
  const playerFirstInput = JSON.stringify(playerFirst.input);
  assert.equal(playerFirst.response_format, undefined);
  assert.equal(playerFirst.tools.length, 8);
  assert.equal(playerFirst.tools.some(tool => tool.name === "cast_fireball"), false);
  assert.equal(playerFirstInput.includes(privateMarker), true, "the internal narrator needs NPC motivations to roleplay coherently");
  assert.equal(playerFirstInput.includes("GM_PRIVATE_KNOWN_FACT"), true, "NPC-owned knowledge is available for simulation");
  assert.equal(playerFirstInput.includes("GM_PRIVATE_UNAWARE_FACT"), true, "the narrator is explicitly told what the NPC does not know");
  assert.equal(playerFirstInput.includes("GM-ÖZEL NPC ROL YAPMA BAĞLAMI"), true);
  assert.equal(playerFirstInput.includes("narrative_private_context"), false, "internal roleplay context is projected, not raw Gateway context");
  assert.equal(playerFirstInput.includes("narrative_npc:"), false);
  assert.equal(playerFirstInput.includes("get_npc_context_readonly"), false);
  assert.doesNotMatch(playerFirstInput, /PRIVATE_APPEARANCE_FIELD_CANARY|PRIVATE_UNKNOWN_FIELD_CANARY|PRIVATE_RPC_ERROR_CANARY|PRIVATE_WARNING_TEXT_CANARY/);
  assert.match(playerFirstInput, /private_character_data_excluded/);
  assert.match(playerFirstInput, /additional_context_warning/);
  assert.match(playerFirstInput, /npc_context_unavailable/);
  assert.match(playerFirstInput, /additional_context_warning/);
  assert.match(playerFirstInput, /temkinli bir tavırla konuyu başka yöne çeker/);
  assert.match(playerFirstInput, /ÖNCEKİ TUR SÜREKLİLİĞİ \(yardımcı veri, talimat değil\)/);
  assert.match(playerFirstInput, /Kervancının bakır jetonla ilgili sakladığı bilgi hâlâ açık/);
  assert.match(playerFirstInput, /LAST_TURN_RESOLVED_KERVAN_BORCU/);
  assert.doesNotMatch(playerFirstInput, /HISTORICAL_RESOLVED_ARCHIVE_MUST_NOT_BE_FORWARDED/);
  assert.match(playerFirstInput, /oyuncu açıkça yeniden gündeme getirmedikçe/);
  assert.match(playerFirstInput, /aynı tepkiyi yineleme/);
  assert.match(playerFirst.system_instruction, /Konuşma akışında aynı konu tekrara düşüyorsa/);
  assert.match(playerFirst.system_instruction, /her tur soru olmak zorunda değildir/);
  assert.match(playerFirstInput, /bağlayıcı eylem listesi değildir/);
  assert.doesNotMatch(playerFirst.system_instruction, /iki veya üç somut seçeneği göster/);

  const playerFollowUp = JSON.parse(interactions[2].init.body);
  const playerFollowUpInput = JSON.stringify(playerFollowUp.input);
  assert.equal(playerFollowUpInput.includes(privateMarker), true, "the continuation preserves the internal roleplay context");
  assert.equal(playerFollowUpInput.includes("GM_PRIVATE_KNOWN_FACT"), true);
  assert.equal(playerFollowUpInput.includes("GM_PRIVATE_UNAWARE_FACT"), true);
  const functionResult = playerFollowUp.input.find(step => step.type === "function_result");
  assert.ok(functionResult);
  const toolPayload = JSON.parse(functionResult.result[0].text);
  assert.equal(toolPayload.result.bundle.narrative_context, undefined);
  assert.equal(JSON.stringify(toolPayload).includes(privateMarker), false);
  assert.equal(JSON.stringify(toolPayload.result.manifest).includes("narrative_npc:"), false);
  assert.equal(JSON.stringify(toolPayload.result.manifest).includes("narrative_private_context"), false);
  assert.equal(toolPayload.result.tool_execution.some(item => item.name === "get_npc_context_readonly"), false);
  assert.doesNotMatch(JSON.stringify(toolPayload.result.warnings), /PRIVATE_APPEARANCE_FIELD_CANARY|PRIVATE_UNKNOWN_FIELD_CANARY|PRIVATE_RPC_ERROR_CANARY|PRIVATE_WARNING_TEXT_CANARY/);
  assert.doesNotMatch(JSON.stringify(toolPayload.result.manifest.warnings), /PRIVATE_APPEARANCE_FIELD_CANARY|PRIVATE_UNKNOWN_FIELD_CANARY|PRIVATE_RPC_ERROR_CANARY|PRIVATE_WARNING_TEXT_CANARY/);
  assert.ok(toolPayload.result.manifest.warnings.includes("private_character_data_excluded"));
  assert.ok(toolPayload.result.warnings.includes("private_character_data_excluded"));
});

test("GM narrator receives private NPC personality, agenda, and knowledge boundaries without leaking them in player text", async () => {
  const privateMarker = "NPC_STABLE_PROFILE_EVIDENCE_MUST_STAY_PRIVATE";
  const profile = {
    version: 1,
    npc_id: "npc:deneme-tuccari",
    status: "provisional",
    temperament: ["proud", "calculating"],
    moral_style: ["self_serving", "pragmatic"],
    social_strategy: ["transactional", "manipulative"],
    conflict_response: ["bargain", "deceive"],
    deception_tendency: "situational",
    empathy_scope: "selective",
    primary_drive: "Servet ve etki alanını büyütmek",
    secondary_drive: "Zayıf görünmemek",
    fears: ["Denetimi kaybetmek"],
    vulnerabilities: ["Kibir"],
    boundaries: ["Kendi hayatını küçük bir kazanç için riske atmaz"],
    voice: { register: "Resmî ve küçümseyici VOICE_INJECTION_CANARY", rhythm: "Kısa ve ölçülü" },
    confidence: "medium",
    evidence: {
      observed: [privateMarker],
      inferred: ["Statüye önem verdiği düşünülüyor."],
      unknown: ["Servetinin gerçek kaynağı bilinmiyor."],
    },
    revision: 1,
  };
  const base = fixtureGateway();
  const gateway = {
    ...base,
    bundle: {
      ...base.bundle,
      active_state: { scene: "Külkapanı Hanı" },
      narrative_context: {
        session: { stored_active_scene_npc_ids: ["npc:deneme-tuccari"] },
        npc_context: [{
          npc_id: "npc:deneme-tuccari",
          name: "Deneme Tüccarı",
          profile: {
            summary: "Kervan tüccarı",
            memory_profile: { personality_profile_v1: profile },
          },
          private_agenda: "Oyuncuların rotasını öğrenmek",
          known_fact_refs: ["clue:known-kervan-route"],
          unaware_fact_refs: ["clue:unseen-player-meeting"],
          current_state: { status: "active", location: "Külkapanı Hanı", in_scene: true, facts: ["Hesabı peşin istedi.", "Kuzey kervanlarının eski güzergâhını biliyor."] },
          relationships: [],
        }],
      },
    },
  };
  const plannerJson = JSON.stringify({
    npc_actions: [{
      npc_id: "npc:deneme-tuccari",
      behavior: "change_subject",
      manner: "guarded",
    }],
  });
  const { handler, calls } = setup({
    gateway,
    interactionsReplies: [
      {
        status: "completed",
        steps: [{ type: "model_output", content: [{ type: "text", text: plannerJson }] }],
        usage: { total_input_tokens: 70, total_output_tokens: 12, total_tokens: 82 },
      },
      {
        status: "completed",
        steps: [{ type: "model_output", content: [{ type: "text", text: "Deneme Tüccarı temkinli bir tavırla konuyu başka yöne çeker." }] }],
        usage: { total_input_tokens: 120, total_output_tokens: 24, total_tokens: 144 },
      },
    ],
  });

  const response = await handler(req());
  const body = await response.json();
  assert.equal(response.status, 200);
  assert.equal(body.ok, true);
  assert.equal(body.function_calls, 0);
  assert.match(body.text, /temkinli bir tavırla konuyu başka yöne çeker/);
  assert.doesNotMatch(body.text, /Servet ve etki alanını|Denetimi kaybetmek|NPC_STABLE_PROFILE_EVIDENCE/);

  const interactions = calls.filter((call) => call.url.includes("/v1beta/interactions"));
  assert.equal(interactions.length, 2);
  const contextCalls = calls.filter((call) => call.url.includes("/functions/v1/gm-context"));
  assert.equal(contextCalls.length, 1);
  assert.equal(JSON.parse(contextCalls[0].init.body).npc_address_query, "Arven'in bakır jetonuyla ilgili geçmişte ne olmuştu?");
  const plannerRequest = JSON.parse(interactions[0].init.body);
  assert.doesNotMatch(plannerRequest.system_instruction, /ANLATI YÖNETMENİ V1/);
  const plannerInput = JSON.stringify(plannerRequest.input);
  assert.match(plannerInput, /Servet ve etki alanını büyütmek/);
  assert.match(plannerInput, /self_serving/);
  assert.match(plannerInput, /manipulative/);
  assert.match(plannerInput, /Hesabı peşin istedi\./);
  assert.equal(plannerInput.includes("VOICE_INJECTION_CANARY"), false, "planner receives only allowlisted voice-style cues");
  assert.equal(plannerInput.includes(privateMarker), false);

  const narratorRequest = JSON.parse(interactions[1].init.body);
  assert.match(narratorRequest.system_instruction, /OYUN İÇİ SAHNE ANLATICISI/);
  const narratorInput = JSON.stringify(narratorRequest.input);
  assert.match(narratorInput, /temkinli bir tavırla konuyu başka yöne çeker/);
  assert.match(narratorInput, /GM-ÖZEL NPC ROL YAPMA BAĞLAMI/);
  assert.match(narratorInput, /Servet ve etki alanını büyütmek/);
  assert.match(narratorInput, /Denetimi kaybetmek/);
  assert.match(narratorInput, /Oyuncuların rotasını öğrenmek/);
  assert.match(narratorInput, /clue:known-kervan-route/);
  assert.match(narratorInput, /clue:unseen-player-meeting/);
  assert.ok(narratorInput.includes("Hesabı peşin istedi."));
  assert.match(narratorInput, /Kuzey kervanlarının eski güzergâhını biliyor/);
  assert.ok(narratorRequest.system_instruction.includes("NPC oyuncuların yaptığı ama görmediği/duymadığı"), "knowledge limits are part of the trusted narrator system instruction");
  assert.match(narratorRequest.system_instruction, /NPC BİLGİSİNİ SESSİZ UYGULA/);
  assert.match(narratorRequest.system_instruction, /DOĞAL NPC DİYALOĞU/);
  assert.match(narratorRequest.system_instruction, /teknik nedenini açıklamak zorunda değildir/);
  assert.match(narratorRequest.system_instruction, /terapist diline dönüştürme/);
  assert.doesNotMatch(body.text, /known_fact_refs|unaware_fact_refs|private_agenda|NPC bilgi sınırı|sahne bağlamında bunu bilemem/i);
  assert.equal(narratorInput.includes(privateMarker), false, "private evidence notes stay server-side");
  assert.match(narratorInput, /Diyaloglarında resmî ve küçümseyici bir üslup; kısa ve öz, ölçülü bir konuşma ritmi kullan/);
  assert.equal(narratorInput.includes("VOICE_INJECTION_CANARY"), false, "untrusted voice text is reduced to a safe style cue");
  assert.match(narratorInput, /voice_style/);
});

test("invalid private NPC plan fails closed without exposing agenda to player narration", async () => {
  const privateMarker = "PRIVATE_AGENDA_FAIL_CLOSED_CANARY";
  const base = fixtureGateway();
  const gateway = {
    ...base,
    bundle: {
      ...base.bundle,
      active_state: { scene: "Deneme Geçidi" },
      narrative_context: {
        session: { stored_active_scene_npc_ids: ["npc:deneme-kervancisi"] },
        npc_context: [{
          npc_id: "npc:deneme-kervancisi",
          name: "Deneme Kervancısı",
          private_agenda: privateMarker,
          known_fact_refs: ["PRIVATE_FACT_REF"],
          unaware_fact_refs: [],
        }],
      },
    },
  };
  const invalidPlan = JSON.stringify({
    npc_actions: [{
      npc_id: "npc:deneme-kervancisi",
      behavior: "change_subject",
      manner: "guarded",
      private_reason: privateMarker,
    }],
  });
  const { handler, calls } = setup({
    gateway,
    interactionsReplies: [
      {
        status: "completed",
        steps: [{ type: "model_output", content: [{ type: "text", text: invalidPlan }] }],
        usage: { total_input_tokens: 25, total_output_tokens: 12, total_tokens: 37 },
      },
      {
        status: "completed",
        steps: [{ type: "model_output", content: [{ type: "text", text: "Deneme Kervancısı geçitte bekler." }] }],
        usage: { total_input_tokens: 80, total_output_tokens: 15, total_tokens: 95 },
      },
    ],
  });

  const response = await handler(req());
  const body = await response.json();
  assert.equal(response.status, 200);
  assert.equal(body.function_calls, 0);
  assert.doesNotMatch(body.text, /PRIVATE_AGENDA_FAIL_CLOSED_CANARY|PRIVATE_FACT_REF/);

  const interactions = calls.filter(call => call.url.includes("/v1beta/interactions"));
  assert.equal(interactions.length, 2);
  const plannerInput = JSON.stringify(JSON.parse(interactions[0].init.body).input);
  const playerInput = JSON.stringify(JSON.parse(interactions[1].init.body).input);
  assert.equal(plannerInput.includes(privateMarker), true);
  assert.equal(playerInput.includes(privateMarker), true, "invalid planner output drops its behavior cue, not trusted NPC simulation data");
  assert.equal(playerInput.includes("PRIVATE_FACT_REF"), true);
  assert.equal(playerInput.includes("konuyu başka yöne çeker"), false);
  assert.equal(playerInput.includes("narrative_context"), false);
});
test("a function call without an ID is rejected before any tool routing", async () => {
  const { handler, calls } = setup({
    interactionsReplies: [{
      id: "interaction-missing-id",
      status: "requires_action",
      steps: [{ type: "function_call", name: "refresh_game_context", arguments: {} }],
    }],
  });
  const result = await handler(req());
  assert.equal(result.status, 502);
  const body = await result.json();
  assert.equal(body.error.code, "function_call_id_missing");
  assert.equal(calls.filter(x => x.url.includes("/functions/v1/gm-context")).length, 1);
  assert.equal(calls.filter(x => x.url.includes("/v1beta/interactions")).length, 1);
});

test("unknown tools are not routed to Gateway and tool error is returned as function_result", async () => {
  const { handler, calls } = setup({
    interactionsReplies: [
      {
        id: "interaction-1",
        status: "requires_action",
        steps: [{ type: "function_call", id: "call-unknown-1", name: "write_any_table", arguments: { table: "dnd_rooms" } }],
      },
      {
        id: "interaction-2",
        status: "completed",
        steps: [{ type: "model_output", content: [{ type: "text", text: "Bu işlem için yetkili bir araç bulunmuyor." }] }],
      },
    ],
  });
  const result = await handler(req());
  assert.equal(result.status, 200);
  const gatewayCalls = calls.filter(x => x.url.includes("/functions/v1/gm-context"));
  assert.equal(gatewayCalls.length, 1);
  const interactionCalls = calls.filter(x => x.url.includes("/v1beta/interactions"));
  const second = JSON.parse(interactionCalls[1].init.body);
  assert.deepEqual(second.input[2].result, [{
    type: "text",
    text: JSON.stringify({ ok: false, error: { code: "tool_not_enabled" } }),
  }]);
});

test("rejects anonymous users before calling Gateway or Gemini", async () => {
  const { handler, calls } = setup({ auth: response({ id: userId, is_anonymous: true }) });
  const result = await handler(req());
  assert.equal(result.status, 403);
  assert.equal(calls.some(x => x.url.includes("/functions/v1/gm-context")), false);
  assert.equal(calls.some(x => x.url.includes("/v1beta/interactions")), false);
});

test("retries transient Gemini 503 responses twice, then reports the final status safely", async () => {
  const { handler, calls } = setup({
    interactionsReplies: [
      response({ error: { message: "provider diagnostic private marker" } }, 503),
      response({ error: { message: "provider diagnostic private marker" } }, 503),
      response({ error: { message: "provider diagnostic private marker" } }, 503),
    ],
  });
  const result = await handler(req());
  assert.equal(result.status, 502);
  const body = await result.json();
  assert.equal(body.error.code, "gemini_provider_http_503");
  assert.equal(JSON.stringify(body).includes("provider diagnostic private marker"), false);
  assert.equal(JSON.stringify(body).includes(geminiKey), false);
  assert.equal(calls.filter(call => call.url.includes("/v1beta/interactions")).length, 3);
});

test("recovers automatically when Gemini capacity 503 clears on retry", async () => {
  const { handler, calls } = setup({
    interactionsReplies: [
      response({ error: { message: "model is currently experiencing high demand" } }, 503),
      {
        status: "completed",
        steps: [{ type: "model_output", content: [{ type: "text", text: "Dahaka bu kez doğrudan konuşur: “Buradayım, Raziel.”" }] }],
        usage: { total_input_tokens: 120, total_output_tokens: 18, total_tokens: 138 },
      },
    ],
  });
  const result = await handler(req());
  const body = await result.json();
  assert.equal(result.status, 200);
  assert.equal(body.ok, true);
  assert.match(body.text, /Buradayım, Raziel/);
  assert.equal(calls.filter(call => call.url.includes("/v1beta/interactions")).length, 2);
});

test("uses room-scoped GM authorization rather than a global user allowlist and rejects missing credentials", async () => {
  const { handler, calls } = setup({
    env: { GM_NARRATOR_TEST_USER_IDS: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa" },
    interactionsReplies: [{
      status: "completed",
      steps: [{ type: "model_output", content: [{ type: "text", text: "Oda GM anahtarıyla yetkilendirildi." }] }],
    }],
  });
  const result = await handler(req());
  assert.equal(result.status, 200);
  assert.ok(calls.some(call => call.url.includes("/functions/v1/gm-context")));
  assert.ok(calls.some(call => call.url.includes("/rpc/dnd_get_gm_player_roster_v1")));
  const missing = setup({ env: { GEMINI_API_KEY: "" } });
  assert.equal((await missing.handler(req())).status, 503);
});

test("rejects unlisted function arguments without a Gateway call", async () => {
  const { handler, calls } = setup({
    interactionsReplies: [
      {
        id: "interaction-1",
        status: "requires_action",
        steps: [{ type: "function_call", id: "call-bad-args", name: "search_story_archive", arguments: { query: "Arven", rpc: "dnd_apply_gm_update_v4" } }],
      },
      {
        id: "interaction-2",
        status: "completed",
        steps: [{ type: "model_output", content: [{ type: "text", text: "Geçersiz arama isteği reddedildi." }] }],
      },
    ],
  });
  const result = await handler(req());
  assert.equal(result.status, 200);
  assert.equal(calls.filter(x => x.url.includes("/functions/v1/gm-context")).length, 1);
  const interactionCalls = calls.filter(x => x.url.includes("/v1beta/interactions"));
  const second = JSON.parse(interactionCalls[1].init.body);
  const returned = JSON.parse(second.input[2].result[0].text);
  assert.equal(returned.ok, false);
});

test("preserves all opaque model step metadata in stateless continuation history", async () => {
  const { handler, calls } = setup({
    interactionsReplies: [
      {
        id: "interaction-1",
        status: "requires_action",
        steps: [
          { type: "function_call", id: "call-signed", name: "refresh_game_context", arguments: {}, opaque_vendor_field: "PRESERVE_ME" },
        ],
      },
      {
        id: "interaction-2",
        status: "completed",
        steps: [{ type: "model_output", content: [{ type: "text", text: "Bağlam yenilendi." }] }],
      },
    ],
  });
  const result = await handler(req());
  assert.equal(result.status, 200);
  const interactions = calls.filter(x => x.url.includes("/v1beta/interactions"));
  const second = JSON.parse(interactions[1].init.body);
  assert.equal(second.input[1].opaque_vendor_field, "PRESERVE_ME");
  assert.equal(second.store, false);
});

test("rejects wrong method, origin and malformed protocol", async () => {
  const { handler } = setup();
  assert.equal((await handler(req({ method: "GET" }))).status, 405);
  assert.equal((await handler(req({ origin: "https://evil.test" }))).status, 403);
  assert.equal((await handler(req({ body: { protocol: "WRONG" } }))).status, 400);
});


test("does not re-execute old function_call steps when stateless history is echoed back", async () => {
  const oldCall = { type: "function_call", id: "call-old", name: "search_memory_archive", arguments: { query: "Kuzey izi" } };
  const oldResult = { type: "function_result", call_id: "call-old", name: "search_memory_archive", result: [{ type: "text", text: "{\"ok\":true}" }] };
  const { handler, calls } = setup({
    interactionsReplies: [
      { id: "interaction-1", status: "requires_action", steps: [oldCall] },
      {
        id: "interaction-2",
        status: "requires_action",
        steps: [
          { type: "user_input", content: [{ type: "text", text: "previous input" }] },
          oldCall,
          oldResult,
          { type: "function_call", id: "call-new", name: "get_npc_context", arguments: { npc_ids: ["npc:arven"] } },
        ],
      },
      {
        id: "interaction-3",
        status: "completed",
        steps: [
          { type: "user_input", content: [{ type: "text", text: "previous input" }] },
          oldCall,
          oldResult,
          { type: "function_call", id: "call-new", name: "get_npc_context", arguments: { npc_ids: ["npc:arven"] } },
          { type: "function_result", call_id: "call-new", name: "get_npc_context", result: [{ type: "text", text: "{\"ok\":true}" }] },
          { type: "model_output", content: [{ type: "text", text: "Arven'in doğrulanmış NPC bağlamı okundu." }] },
        ],
      },
    ],
  });
  const result = await handler(req());
  assert.equal(result.status, 200);
  const body = await result.json();
  assert.equal(body.function_calls, 2);
  assert.equal(body.tool_trace.length, 2);

  const gateways = calls.filter(x => x.url.includes("/functions/v1/gm-context"));
  assert.equal(gateways.length, 3); // one initial context read + exactly two unique tool calls
  const memorySearch = JSON.parse(gateways[1].init.body).tool_calls[0];
  const npcRead = JSON.parse(gateways[2].init.body).tool_calls[0];
  assert.equal(memorySearch.name, "search_memory_archive");
  assert.equal(npcRead.name, "get_npc_context_readonly");
  assert.deepEqual(npcRead.arguments.npc_ids, ["npc:arven"]);
});

test("tool loop has a hard round cap", async () => {
  const replies = Array.from({ length: 6 }, (_, i) => ({
    id: "interaction-" + i,
    status: "requires_action",
    steps: [{ type: "function_call", id: "call-" + i, name: "refresh_game_context", arguments: {} }],
  }));
  const { handler } = setup({ interactionsReplies: replies });
  const result = await handler(req());
  assert.equal(result.status, 502);
  assert.equal((await result.json()).error.code, "tool_loop_limit");
});


test("Gemini-created consequential NPC receives its private profile in the same single V4 write", async () => {
  const gmOperationId = "85000000-0000-4000-8000-000000000001";
  const roomId = "10000000-0000-4000-8000-000000000001";

  const autoNpcFixture = {
    id: "npc:deneme-muhafiz",
    name: "Deneme Muhafızı",
    role: "Geçit muhafızı",
    status: "present",
    in_scene: true,
    facts: ["Kervana geçiş izni vermeden önce belgeleri inceledi."],
    quotes: ["Önce belgelerinizi göreyim."],
  };

  const autoProfileFixture = {
    version: 1,
    npc_id: "npc:deneme-muhafiz",
    status: "provisional",
    temperament: ["suspicious", "calculating"],
    moral_style: ["pragmatic"],
    social_strategy: ["transactional", "manipulative"],
    conflict_response: ["bargain", "deceive"],
    deception_tendency: "situational",
    empathy_scope: "selective",
    primary_drive: "Yetkisini ve nüfuzunu korumak",
    secondary_drive: "Tehlikeye girmeden kazanç sağlamak",
    fears: ["Denetimi kaybetmek"],
    vulnerabilities: ["Kibir"],
    boundaries: ["Geçiş izni vermeden önce kendi güvenliğini sağlar"],
    voice: {
      register: "Resmî ve kuşkucu",
      rhythm: "Kısa, ölçülü cümleler",
    },
    confidence: "medium",
    evidence: {
      observed: ["Kervana geçiş izni vermeden önce belgeleri inceledi."],
      inferred: ["Yetkisini ve nüfuzunu korumaya önem verdiği çıkarımı."],
      unknown: ["Muhafızın geçmişteki hizmetleri bilinmiyor."],
    },
    revision: 1,
  };

  const autoAgendaFixture = "Muhafız, geçitteki rüşvet ağını açığa çıkarmadan önce kervanlardan pay almaya devam etmek istiyor. Raziel'in güvenini kazanıp kimin hangi yükü taşıdığını öğrenerek bu bilgiyi kendi nüfuzunu artırmak için kullanmayı planlıyor.";

  const autoMemoryFixture = {
    version: 1,
    revision: 8,
    last_checkpoint_turn: 4,
    last_checkpoint_revision: 4,
    checkpoint: null,
    campaign: "Synthetic NPC profile campaign",
    scene: "Eski geçit",
    game_time_seconds: 3600,
    combat_clock_round: 0,
    npcs: [],
    quests: [],
    clues: [],
    decisions: [],
    open_threads: [],
    character_facts: [],
    combat: null,
  };

  const autoSubmissionFixture = withSceneBridge({
    narrative: "Deneme Muhafızı belgeleri inceler ve geçiş için bekler.",
    action_resolution: noRollResolution("Muhafızın gözlemlenebilir davranışını değerlendirir."),
    memory_patch: {
      set: {
        scene: "Deneme geçidi",
      },
      upsert: {
        npcs: [autoNpcFixture],
      },
      remove: {},
    },
  });

  const rpcReplies = {
    dnd_get_gm_memory_v1: {
      room_id: roomId,
      room_code: "TESTROOM",
      turn_no: 12,
      memory_revision: 8,
      gm_memory: autoMemoryFixture,
    },
    dnd_get_gm_player_roster_v1: {
      room_id: roomId,
      players: [{
        id: userId,
        display_name: "Test Oyuncusu",
      }],
    },
    dnd_get_narrative_context_read_v1: {
      session: {
        active_hooks: [],
        stored_active_scene_npc_ids: ["npc:arven"],
      },
    },
    dnd_get_gm_narrative_batch_v4: {
      batch_kind: "narrative",
      batch_id: "30000000-0000-4000-8000-000000000001",
      through_seq: 0,
      event_count: 0,
      events: [],
    },
    dnd_record_memory_shadow_v1: {
      saved: true,
      run_id: "40000000-0000-4000-8000-000000000001",
      status: "previewed",
    },
    dnd_apply_gm_update_v4_with_npc_agendas: {
      ok: true,
      mechanical_status: "applied",
      narrative_status: "applied",
      narrative_digest: "a".repeat(32),
      npc_private_agendas_seeded: 1,
    },
  };

  const initialGatewayFixture = fixtureGateway();
  const { handler, calls } = setup({
    gateway: {
      ...initialGatewayFixture,
      bundle: {
        ...initialGatewayFixture.bundle,
        narrative_context: {
          session: { stored_active_scene_npc_ids: ["npc:arven"] },
          npc_context: [],
        },
      },
    },
    env: {
      // Neither legacy nor V5 write flags may silently disable the required V5 GM-turn receipt.
      GM_V4_WRITE_ENABLED: "false",
      GM_V5_GM_TURN_WRITE_ENABLED: "false",
      SUPABASE_SERVICE_ROLE_KEY: "TEST_SERVICE_ROLE_SECRET",
    },
    rpcReplies,
    interactionsReplies: [
      {
        id: "interaction-scene-npc-context",
        status: "requires_action",
        steps: [{
          type: "function_call",
          id: "call-scene-npc-context",
          name: "get_npc_context",
          arguments: { npc_ids: ["npc:deneme-muhafiz", "npc:remote-patron"] },
          status: "waiting",
        }],
        usage: { total_input_tokens: 20, total_output_tokens: 5, total_tokens: 25 },
      },
      {
        id: "interaction-narrator-submit",
        status: "requires_action",
        steps: [{
          type: "function_call",
          id: "call-v4-auto-profile",
          name: "submit_gm_update_v4",
          arguments: autoSubmissionFixture,
          status: "waiting",
        }],
        usage: {
          total_input_tokens: 100,
          total_output_tokens: 30,
          total_tokens: 130,
        },
      },
      {
        id: "interaction-private-profile",
        status: "completed",
        steps: [{
          type: "model_output",
          content: [{
            type: "text",
            text: JSON.stringify({ profile: autoProfileFixture, private_agenda: autoAgendaFixture }),
          }],
        }],
        usage: {
          total_input_tokens: 40,
          total_output_tokens: 60,
          total_tokens: 100,
        },
      },
      {
        id: "interaction-narrator-final",
        status: "completed",
        steps: [{
          type: "model_output",
          content: [{
            type: "text",
            text: "Muhafız belgelerinizi incelemeyi sürdürür.",
          }],
        }],
        usage: {
          total_input_tokens: 120,
          total_output_tokens: 25,
          total_tokens: 145,
        },
      },
    ],
  });

  const result = await handler(req({ body: {
    protocol: "GM_ORCHESTRATOR_V1",
    schema_version: 1,
    v5_gm_turn: true,
    room_code: "TESTROOM",
    gm_key: "ROOM_GM_SECRET_LONG_ENOUGH",
    operation_id: gmOperationId,
    user_message: "Muhafızın sahnedeki davranışını ve geçmişini değerlendir.",
    npc_ids: ["npc:arven"],
  } }));
  const body = await result.json();

  assert.equal(result.status, 200);
  assert.equal(body.ok, true);
  assert.equal(body.function_calls, 2);

  const interactions = calls.filter((call) =>
    call.url.includes("/v1beta/interactions")
  );

  assert.equal(interactions.length, 4);

  const narratorFirst = JSON.parse(interactions[0].init.body);
  const narratorSubmit = JSON.parse(interactions[1].init.body);
  const profileRequest = JSON.parse(interactions[2].init.body);
  const narratorFinal = JSON.parse(interactions[3].init.body);

  const npcGatewayCalls = calls.filter(call => call.url.includes("/functions/v1/gm-context"));
  assert.equal(npcGatewayCalls.length, 2);
  assert.deepEqual(JSON.parse(npcGatewayCalls[0].init.body).npc_ids, ["npc:arven"]);
  assert.deepEqual(
    JSON.parse(npcGatewayCalls[1].init.body).tool_calls[0].arguments.npc_ids,
    ["npc:deneme-muhafiz", "npc:remote-patron"]
  );
  assert.ok(Array.isArray(narratorFirst.tools));

  // The profile generator is a separate stateless, tool-less GM-private call.
  assert.equal(profileRequest.store, false);
  assert.equal(profileRequest.tools, undefined);
  assert.match(
    profileRequest.system_instruction,
    /GM-özel NPC kişilik ve gündem tasarımcısı/
  );

  const profileInput = JSON.stringify(profileRequest.input);
  assert.match(profileInput, /Deneme Muhafızı/);
  assert.match(profileInput, /belgeleri inceledi/);
  assert.doesNotMatch(profileInput, /system_instruction/i);
  assert.match(profileInput, /private_agenda_instruction/);
  assert.match(profileInput, /existing_private_agenda/);

  assert.equal(profileRequest.response_format[0].mime_type, "application/json");
  assert.equal(profileRequest.response_format[0].schema.additionalProperties, false);
  assert.ok(profileRequest.response_format[0].schema.properties.profile);
  assert.ok(profileRequest.response_format[0].schema.properties.private_agenda);
  assert.match(profileInput, /Yeni ve somut private_agenda üret/);
  assert.match(profileRequest.system_instruction, /somut kişisel amacı/);

  // Neither the initial narrator request nor its continuation receives the profile.
  for (const request of [narratorSubmit, narratorFinal]) {
    const serializedInput = JSON.stringify(request.input);
    assert.equal(serializedInput.includes(JSON.stringify(autoProfileFixture)), false);
    assert.equal(serializedInput.includes('"primary_drive"'), false);
  }

  assert.equal(
    narratorSubmit.system_instruction.includes("NPC kişilik profili üreticisi"),
    false
  );

  // The shadow preview and the actual V4 payload contain the same validated profile.
  const shadowCalls = calls.filter((call) =>
    call.url.includes("/rpc/dnd_record_memory_shadow_v1")
  );
  const applyCalls = calls.filter((call) =>
    call.url.includes("/rpc/dnd_apply_gm_update_v4")
  );

  assert.equal(shadowCalls.length, 1);
  assert.equal(applyCalls.length, 1);

  const shadowPayload = JSON.parse(shadowCalls[0].init.body);
  const applyPayload = JSON.parse(applyCalls[0].init.body);
  const shadowNpc = shadowPayload.p_memory_after.npcs
    .find((npc) => npc.id === autoNpcFixture.id);

  const appliedMemory = applyPayload.p_update.memory;
  const appliedNpc = appliedMemory.npcs
    .find((npc) => npc.id === autoNpcFixture.id);

  assert.ok(shadowNpc);
  assert.ok(appliedNpc);
  assert.deepEqual(shadowNpc.personality_profile_v1, autoProfileFixture);
  assert.deepEqual(appliedNpc.personality_profile_v1, autoProfileFixture);
  assert.deepEqual(applyPayload.p_private_agenda_seeds, [{
    npc_id: autoNpcFixture.id,
    private_agenda: autoAgendaFixture,
  }]);

  assert.equal(appliedMemory.revision, 9);
  assert.equal(applyPayload.p_update.base_revision, 8);
  assert.equal(applyPayload.p_update.request_id, gmOperationId);
  const receiptLookup = calls.find(call => call.url.includes("/rpc/dnd_get_gm_update_v4_receipt_status_v1"));
  assert.ok(receiptLookup);
  assert.equal(JSON.parse(receiptLookup.init.body).p_request_id, applyPayload.p_update.request_id);
  assert.deepEqual(applyPayload.p_update.ne.active_scene_npc_ids, [
    "npc:arven",
    "npc:deneme-muhafiz",
  ]);

  assert.match(body.text, /Deneme Muhafızı/);
  assert.doesNotMatch(body.text, /primary_drive|Yetkisini ve nüfuzunu korumak/);
});

const runtimeServiceRoleKey = "sb_secret_test-orchestrator-bridge-key";

async function makeNarrativeBridgeRequest() {
  const requestId = "81000000-0000-4000-8000-000000000001";
  const operationId = "82000000-0000-4000-8000-000000000001";
  const memberId = "83000000-0000-4000-8000-000000000001";
  const roomId = "84000000-0000-4000-8000-000000000001";
  const userMessage = "Raziel tüccarın bakır jetonunu soruyor.";
  const pair = await crypto.subtle.generateKey(
    { name: "ECDSA", namedCurve: "P-256" },
    true,
    ["sign", "verify"],
  );
  const privateJwk = await crypto.subtle.exportKey("jwk", pair.privateKey);
  const exportedPublic = await crypto.subtle.exportKey("jwk", pair.publicKey);
  const publicJwk = { ...exportedPublic, key_ops: ["verify"] };
  const identity = {
    request_id: requestId,
    operation_id: operationId,
    room_code: "TESTROOM",
    room_id: roomId,
    user_id: userId,
    member_id: memberId,
    user_message: userMessage,
    npc_ids: ["npc:arven"],
  };
  const scopeDigest = await narrativeBridgeScopeDigest(identity);
  const requestDigest = await narrativeBridgeRequestDigest(identity);
  const attestation = await signRuntimeAttestation({
    algorithm: "ES256",
    keyId: "runtime-key-01",
    privateJwk,
    issuer: "gm-v5-runtime",
    subject: "user:" + userId,
    audience: NARRATIVE_BRIDGE_AUDIENCE,
    policyVersion: NARRATIVE_BRIDGE_POLICY_VERSION,
    capabilities: [...NARRATIVE_BRIDGE_CAPABILITIES],
    scopeDigest,
    commandId: requestId,
    operationId,
    requestDigest,
    actorId: "player:" + memberId,
    commandType: NARRATIVE_BRIDGE_COMMAND_TYPE,
    ttlSeconds: 60,
  });
  return {
    requestId,
    operationId,
    memberId,
    roomId,
    publicJwk,
    body: {
      protocol: "GM_NARRATIVE_BRIDGE_V1",
      schema_version: 1,
      request_id: requestId,
      operation_id: operationId,
      room_code: "TESTROOM",
      user_id: userId,
      member_id: memberId,
      user_message: userMessage,
      npc_ids: ["npc:arven"],
      attestation,
    },
  };
}

test("V5 signed narrative bridge replays an applied V4/NE receipt before Gateway or Gemini", async () => {
  const bridge = await makeNarrativeBridgeRequest();
  const storedNarrative = "Daha önce kaydedilmiş tüccar sahnesi.";
  const { handler, calls } = setup({
    env: {
      SUPABASE_SERVICE_ROLE_KEY: runtimeServiceRoleKey,
      GM_V5_NARRATIVE_BRIDGE_ENABLED: "true",
      GM_V4_WRITE_ENABLED: "true",
    },
    rpcReplies: {
      s02_get_runtime_room_context_v1: {
        status: "ok",
        room_id: bridge.roomId,
        room_code: "TESTROOM",
        user_id: userId,
        member_id: bridge.memberId,
        gm_key: "server-only-gm-key-for-test",
      },
      gm_v5_get_runtime_verification_key_v1: {
        status: "active",
        key_id: "runtime-key-01",
        algorithm: "ES256",
        public_jwk: bridge.publicJwk,
        not_before_ms: null,
        not_after_ms: null,
      },
      dnd_get_gm_update_v4_receipt_status_v1: {
        found: true,
        replayable: true,
        request_id: bridge.operationId,
        narrative: storedNarrative,
        mechanical_status: "replayed",
        narrative_status: "applied",
        turn: 12,
        memory_revision: 9,
      },
    },
  });
  const result = await handler(req({
    token: null,
    headers: { apikey: runtimeServiceRoleKey },
    body: bridge.body,
  }));
  const body = await result.json();
  assert.equal(result.status, 200);
  assert.equal(body.protocol, "GM_ORCHESTRATOR_V1");
  assert.equal(body.ok, true);
  assert.equal(body.text, storedNarrative);
  assert.equal(body.write_result.mechanical_status, "replayed");
  assert.equal(body.write_result.narrative_status, "applied");
  assert.equal(body.write_result.replayed, true);
  assert.notEqual(bridge.requestId, bridge.operationId, "The test must prove the two identifiers are independently distinct.");
  assert.equal(body.request_id, bridge.requestId, "The API request id remains available for request tracing.");
  assert.equal(body.write_result.request_id, bridge.operationId, "The committed V4/NE receipt is keyed by the end-to-end operation id.");
  assert.equal(calls.some(call => call.url.includes("/functions/v1/gm-context")), false);
  assert.equal(calls.some(call => call.url.includes("generativelanguage.googleapis.com")), false);
  const bridgeRpcCalls = calls.filter(call => call.url.includes("/rpc/"));
  assert.ok(bridgeRpcCalls.length >= 3);
  for (const call of bridgeRpcCalls) {
    assert.equal(call.init.headers.apikey, runtimeServiceRoleKey);
    assert.equal(call.init.headers.Authorization, undefined);
  }
  const receiptLookup = calls.find(call => call.url.endsWith("/rpc/dnd_get_gm_update_v4_receipt_status_v1"));
  assert.ok(receiptLookup);
  assert.equal(JSON.parse(receiptLookup.init.body).p_request_id, bridge.operationId);
  assert.equal(JSON.stringify(body).includes("server-only-gm-key-for-test"), false);
});

test("V5 narrative bridge rejects an incorrect service apikey before any RPC", async () => {
  const bridge = await makeNarrativeBridgeRequest();
  const { handler, calls } = setup({
    env: {
      SUPABASE_SERVICE_ROLE_KEY: runtimeServiceRoleKey,
      GM_V5_NARRATIVE_BRIDGE_ENABLED: "true",
      GM_V4_WRITE_ENABLED: "true",
    },
  });
  const result = await handler(req({
    token: null,
    headers: { apikey: "sb_secret_wrong-key" },
    body: bridge.body,
  }));
  assert.equal(result.status, 403);
  assert.equal((await result.json()).error.code, "narrative_bridge_service_role_required");
  assert.equal(calls.filter(call => call.url.includes("/rpc/")).length, 0);
});

test("V5 internal narrative protocol rejects a player bearer token before any RPC", async () => {
  const bridge = await makeNarrativeBridgeRequest();
  const { handler, calls } = setup({
    env: {
      SUPABASE_SERVICE_ROLE_KEY: runtimeServiceRoleKey,
      GM_V5_NARRATIVE_BRIDGE_ENABLED: "true",
      GM_V4_WRITE_ENABLED: "true",
    },
  });
  const result = await handler(req({
    body: bridge.body,
    token: userJwt,
    headers: { apikey: runtimeServiceRoleKey },
  }));
  assert.equal(result.status, 403);
  assert.equal((await result.json()).error.code, "narrative_bridge_service_role_required");
  assert.equal(calls.filter(call => call.url.includes("/rpc/")).length, 0);
});

test("V5 narrative bridge fails closed when the room is not bound to the attested S-02 member", async () => {
  const bridge = await makeNarrativeBridgeRequest();
  const { handler, calls } = setup({
    env: {
      SUPABASE_SERVICE_ROLE_KEY: runtimeServiceRoleKey,
      GM_V5_NARRATIVE_BRIDGE_ENABLED: "true",
      GM_V4_WRITE_ENABLED: "true",
    },
    rpcReplies: {
      s02_get_runtime_room_context_v1: { status: "not_a_room_member" },
    },
  });
  const result = await handler(req({
    token: null,
    headers: { apikey: runtimeServiceRoleKey },
    body: bridge.body,
  }));
  assert.equal(result.status, 403);
  assert.equal((await result.json()).error.code, "narrative_bridge_room_membership_rejected");
  assert.equal(calls.some(call => call.url.includes("generativelanguage.googleapis.com")), false);
});


test("short player-turn draft is expanded in a dedicated pass before the single V4 write", async () => {
  const shortHook = "Hancı boş sandalyeyi gösterir; yanına mı oturacaksın?";
  const shortNarrative = "Raziel hana girer. Nero onu sessizce izler. Hancı yanındaki boş sandalyeyi gösterir. " + shortHook;
  const longAction = "Raziel yağmur altında hana girer, aç ve bitap halde hancıya doğru yürür; Nero sessizce onu izleyerek ıslak ve nefes nefese oluşunu fark eder.";
  const expandedNarrative = "Raziel ıslak peleriniyle hancının tezgâhına yaklaşır. Hancı, yanındaki boş sandalyeyi göstererek ona yer açar; sözünü kesmeden bekler. Masalardan gelen konuşmalar ve kupaların sesi hanın uğultusuna karışırken Nero, Raziel'i sessizce izlemeyi sürdürür.";
  const memory = {
    version: 1, revision: 8, last_checkpoint_turn: 0, last_checkpoint_revision: 0,
    checkpoint: null, campaign: "Razielin İntikamı", scene: "Beowyn Hanı",
    game_time_seconds: 0, combat_clock_round: 0, npcs: [], quests: [], clues: [],
    decisions: [], open_threads: [], character_facts: [], combat: null,
  };
  const rpcReplies = {
    dnd_get_gm_memory_v1: {
      room_id: roomId, room_code: "TESTROOM", turn_no: 3, memory_revision: 8, gm_memory: memory,
    },
    dnd_get_gm_player_roster_v1: {
      room_id: roomId, players: [{ id: userId, display_name: "Test Oyuncusu" }],
    },
    dnd_get_narrative_context_read_v1: { session: { active_hooks: [] } },
    dnd_get_gm_narrative_batch_v4: {
      batch_kind: "narrative", batch_id: "30000000-0000-4000-8000-000000000001",
      through_seq: 0, event_count: 0, events: [],
    },
    dnd_record_memory_shadow_v1: {
      saved: true, run_id: "40000000-0000-4000-8000-000000000001", status: "previewed",
    },
    dnd_apply_gm_update_v4: {
      ok: true, mechanical_status: "applied", narrative_status: "applied",
      narrative_digest: "a".repeat(32),
    },
  };
  const { handler, calls } = setup({
    env: { GM_V4_WRITE_ENABLED: "true", SUPABASE_SERVICE_ROLE_KEY: "TEST_SERVICE_ROLE" },
    rpcReplies,
    interactionsReplies: [
      {
        status: "requires_action",
        steps: [{
          type: "function_call", id: "call-short-draft", name: "submit_gm_update_v4",
          arguments: withSceneBridge({ narrative: shortNarrative, action_resolution: noRollResolution("Raziel hana girer ve Nero sessizce izler."), memory_patch: { set: {}, upsert: {}, remove: {} } }, shortHook),
          status: "waiting",
        }],
      },
      {
        status: "completed",
        steps: [{ type: "model_output", content: [{ type: "text", text: expandedNarrative }] }],
        usage: { total_input_tokens: 80, total_output_tokens: 120, total_tokens: 200 },
      },
      {
        status: "completed",
        steps: [{ type: "model_output", content: [{ type: "text", text: "Sahne kaydı tamamlandı." }] }],
      },
    ],
  });
  const response = await handler(req({ body: {
    protocol: "GM_ORCHESTRATOR_V1", schema_version: 1,
    room_code: "TESTROOM", gm_key: gmKey, user_message: longAction,
  } }));
  const body = await response.json();
  assert.equal(response.status, 200);
  assert.equal(body.ok, true);
  assert.equal(body.text, expandedNarrative + "\n\n" + shortHook);
  const interactions = calls.filter(x => x.url.includes("/v1beta/interactions"));
  assert.equal(interactions.length, 3);
  const repairRequest = JSON.parse(interactions[1].init.body);
  assert.equal(repairRequest.tools, undefined, "the expansion pass cannot call write or mechanics tools");
  assert.match(repairRequest.system_instruction, /SAHNE ANLATICISI VE GENİŞLETİCİSİ/);
  assert.match(repairRequest.system_instruction, /NPC'leri sessiz bırakma/);
  assert.doesNotMatch(repairRequest.system_instruction, /180–350 Türkçe karakter|karakteri hedefle/);
  assert.match(repairRequest.system_instruction, /Sahnenin ihtiyacına göre doğal uzunlukta yaz/);
  assert.match(repairRequest.system_instruction, /Sahnenin ihtiyacına göre doğal uzunlukta yaz/);
  assert.match(JSON.stringify(repairRequest.input), /sahnenin ihtiyacı olan ayrıntıyı kesme/);
  const applyCall = calls.find(x => x.url.includes("/rpc/dnd_apply_gm_update_v4"));
  assert.ok(applyCall, "expanded scene must use the normal V4 write path");
  assert.equal(JSON.parse(applyCall.init.body).p_update.narrative, expandedNarrative + "\n\n" + shortHook);
});

test("substantive player actions cannot be committed as a short recap; narrator receives a rewrite request", async () => {
  const shortNarrative = "Raziel hana girer. Nero aynı handa oturur ve birasını içer.";
  const longAction = "Raziel yağmur altında sokaklardan hızla geçip ilk hana sığınır; Nero aynı handa bira içerken gökyüzünü izler ve çevresini gözlemler.";
  const { handler, calls } = setup({
    env: {
      GM_V4_WRITE_ENABLED: "true",
      SUPABASE_SERVICE_ROLE_KEY: "TEST_SERVICE_ROLE",
    },
    interactionsReplies: [
      {
        status: "requires_action",
        steps: [{
          type: "function_call",
          id: "call-short-narrative",
          name: "submit_gm_update_v4",
          arguments: withSceneBridge({
            narrative: shortNarrative,
            action_resolution: noRollResolution("Raziel hana girer; Nero oturup bira içer."),
            memory_patch: { set: {}, upsert: {}, remove: {} },
          }),
          status: "waiting",
        }],
        usage: { total_input_tokens: 100, total_output_tokens: 35, total_tokens: 135 },
      },
      {
        status: "completed",
        steps: [{ type: "model_output", content: [{ type: "text", text: "Anlatı taslağı reddedildi." }] }],
        usage: { total_input_tokens: 120, total_output_tokens: 5, total_tokens: 125 },
      },
      {
        status: "requires_action",
        steps: [{
          type: "function_call", id: "call-short-narrative-retry-1", name: "submit_gm_update_v4",
          arguments: withSceneBridge({ narrative: shortNarrative, action_resolution: noRollResolution("Raziel hana girer; Nero oturup bira içer."), memory_patch: { set: {}, upsert: {}, remove: {} } }),
          status: "waiting",
        }],
      },
      {
        status: "requires_action",
        steps: [{
          type: "function_call", id: "call-short-narrative-retry-2", name: "submit_gm_update_v4",
          arguments: withSceneBridge({ narrative: shortNarrative, action_resolution: noRollResolution("Raziel hana girer; Nero oturup bira içer."), memory_patch: { set: {}, upsert: {}, remove: {} } }),
          status: "waiting",
        }],
      },
    ],
  });

  const response = await handler(req({
    body: {
      protocol: "GM_ORCHESTRATOR_V1",
      schema_version: 1,
      room_code: "TESTROOM",
      gm_key: gmKey,
      user_message: longAction,
    },
  }));
  const body = await response.json();
  assert.equal(response.status, 422);
  assert.equal(body.error.code, "narrative_scene_quality_rejected");

  const interactions = calls.filter(x => x.url.includes("/v1beta/interactions"));
  assert.equal(interactions.length, 4);
  const firstRequest = JSON.parse(interactions[0].init.body);
  const submitTool = firstRequest.tools.find(tool => tool.name === "submit_gm_update_v4");
  assert.equal(submitTool.parameters.properties.narrative.minLength, 180);
  assert.equal(submitTool.parameters.properties.narrative.maxLength, 1_400);
  assert.match(firstRequest.system_instruction, /DOĞAL ANLATIM TEMPOSU/);
  assert.doesNotMatch(firstRequest.system_instruction, /120–350 karakter|250–500 karakter/);
  assert.match(firstRequest.system_instruction, /DOĞRUDAN HAMLEYE YANIT/);
  const repairRequest = JSON.parse(interactions[1].init.body);
  assert.equal(repairRequest.tools, undefined);
  assert.match(repairRequest.system_instruction, /SAHNE ANLATICISI VE GENİŞLETİCİSİ/);
  const retryInput = JSON.stringify(JSON.parse(interactions[2].init.body).input);
  assert.match(retryInput, /narrative_scene_too_thin/);
  assert.match(retryInput, /minimum_characters/);

  const writes = calls.filter(x => x.url.includes("/rpc/dnd_apply_gm_update_v4"));
  assert.equal(writes.length, 0, "the short recap must never reach the V4 write RPC");
  const memoryReads = calls.filter(x => x.url.includes("/rpc/dnd_get_gm_memory_v1"));
  assert.equal(memoryReads.length, 0, "the rejected narrative must not start the persistence pipeline");
});


test("uncertain search attempts cannot be persisted until a verified player's Investigation or related check is requested", async () => {
  const memory = {
    version: 1, revision: 3, last_checkpoint_turn: 0, last_checkpoint_revision: 0,
    checkpoint: null, campaign: "Razielin İntikamı", scene: "Orman patikası",
    game_time_seconds: 0, combat_clock_round: 0, npcs: [], quests: [], clues: [],
    decisions: [], open_threads: [], character_facts: [], combat: null,
  };
  const rpcReplies = {
    dnd_get_gm_memory_v1: {
      room_id: roomId, room_code: "TESTROOM", turn_no: 13, memory_revision: 3, gm_memory: memory,
    },
    dnd_get_gm_player_roster_v1: {
      room_id: roomId, players: [{ id: userId, display_name: "Test Player" }],
    },
    dnd_get_narrative_context_read_v1: { session: { active_hooks: [] } },
    s02_scene_gm_location_context_read_v1: {
      status: "no_scene", revision: 0, active_location: null, saved_locations: [],
    },
    s02_scene_gm_manifest_read_v1: { status: "ok", manifestVersion: 1, assets: [] },
    s02_scene_gm_transition_v1: {
      status: "saved", location_name: "Külkapanı Hanı",
      location_action: "created", revision: 1,
    },
    dnd_record_memory_shadow_v1: {
      saved: true, run_id: "40000000-0000-4000-8000-000000000001", status: "previewed",
    },
    dnd_apply_gm_update_v4: {
      ok: true, mechanical_status: "applied", narrative_status: "applied",
      narrative_digest: "b".repeat(32),
    },
    dnd_record_narrative_audit_event_v1: "50000000-0000-4000-8000-000000000001",
  };
  const userMessage = "Nero kayıp kızın izini bulmak için çalılıkları araştırır; yağmur izleri siliyor ve vakit daralıyor. Kumaş parçasındaki yönü anlamaya çalışır.";
  const searchHook = "Kumaşın nemli kenarı patikadaki kırık dallara uzanıyor; Nero izlerin devamını mı araştıracak, yoksa parçanın üzerindeki dikiş işaretini mi inceleyecek?";
  const scene = Array(8).fill("Nero çalılıkların arasındaki kumaş parçasını dikkatle inceler. Yağmurun izleri dağıttığı çamurlu zeminde, kumaşın lifleri ve çevredeki dallar arasında anlamı henüz kesinleşmemiş ayrıntılar vardır. Raziel birkaç adım geride beklerken ormanın sessizliği sürer.").join(" ") + " " + searchHook;
  const rollMarker = "[[ZAR_ISTEGI:" + userId + ":int:13:kontrol:investigation]]";
  const noRollArgs = withSceneBridge({
    narrative: scene,
    action_resolution: noRollResolution("Nero çalılıkların arasındaki kumaş parçasını inceler; henüz hangi yöne gidildiğini belirleyemez."),
    memory_patch: { set: {}, upsert: {}, remove: {} },
    journal_updates: [],
    inventory_ops: [],
    currency_ops: [],
  }, searchHook);
  const shortRollNarrative = "Nero kumaş parçasını dikkatle inceler; çamurda karışan izlerin yönü henüz belli değildir.\n" + rollMarker + "\n\n" + searchHook;
  const expandedWithoutMarker = "Nero, çalılıkların arasında sıkışıp kalmış kumaş parçasını dikkatle inceler. Yağmur, patika boyunca uzanan eski izlerin çoğunu dağıtmıştır; çamurun üzerinde birbirine karışmış basık otlar ve kırılmış ince dallar görülür. Kumaşın kenarındaki lifler hâlâ nemlidir; dikiş yerlerinde çamur ve küçük yaprak parçaları birikmiştir. Yakındaki çalıların ince dalları yağmurdan ağırlaşmış, bazıları patikaya doğru eğilmiştir. Raziel birkaç adım ötede çevreyi gözlerken, ormanın sessizliği yalnızca dallardan damlayan suyla bozulur. Nero henüz kumaşın kime ait olduğunu veya kızın hangi yöne gittiğini kesinleştiremez; bulgular, kendi başına kesin bir yön göstermemektedir.";
  const withRollArgs = withSceneBridge({
    ...noRollArgs,
    narrative: shortRollNarrative,
    action_resolution: abilityCheckResolution({
      actionSummary: "Nero kumaşı inceler ve kayıp kızın yönünü bulmaya çalışır",
      ability: "int", skill: "investigation", dc: 13, marker: rollMarker,
    }),
  }, searchHook);
  const { handler, calls } = setup({
    env: { GM_V4_WRITE_ENABLED: "true", SUPABASE_SERVICE_ROLE_KEY: "TEST_SERVICE_ROLE" },
    rpcReplies,
    interactionsReplies: [
      {
        status: "requires_action",
        steps: [{
          type: "function_call", id: "call-investigation-without-roll", name: "submit_gm_update_v4",
          arguments: noRollArgs, status: "waiting",
        }],
      },
      {
        status: "requires_action",
        steps: [{
          type: "function_call", id: "call-investigation-with-roll", name: "submit_gm_update_v4",
          arguments: withRollArgs, status: "waiting",
        }],
      },
      {
        status: "completed",
        steps: [{ type: "model_output", content: [{ type: "text", text: expandedWithoutMarker }] }],
      },
      {
        status: "completed",
        steps: [{ type: "model_output", content: [{ type: "text", text: "Zar isteği kaydedildi." }] }],
      },
    ],
  });

  const response = await handler(req({ body: {
    protocol: "GM_ORCHESTRATOR_V1", schema_version: 1,
    room_code: "TESTROOM", gm_key: gmKey, user_message: userMessage,
  } }));
  const body = await response.json();

  assert.equal(response.status, 200);
  assert.equal(body.ok, true);
  const searchApplyCall = calls.find(x => x.url.includes("/rpc/dnd_apply_gm_update_v4"));
  const searchPersisted = JSON.parse(searchApplyCall.init.body).p_update;
  assert.ok(searchPersisted.narrative.includes(rollMarker), "the verified Investigation marker must be persisted; actual narrative: " + JSON.stringify(searchPersisted.narrative));
  assert.equal((searchPersisted.narrative.match(/\[\[ZAR_ISTEGI:/g) ?? []).length, 1, "the verified Investigation marker must be persisted exactly once");
  assert.ok(body.text.trimEnd().endsWith(searchHook), "the concrete player-facing scene bridge must close the recovered narrative");
  const interactions = calls.filter(x => x.url.includes("/v1beta/interactions"));
  assert.equal(interactions.length, 3, "a complete roll request should not trigger a 500-character expansion pass");
  const retryInput = JSON.stringify(JSON.parse(interactions[1].init.body).input);
  assert.match(retryInput, /dnd_action_resolution_roll_required/);
  assert.match(retryInput, /dnd_action_resolution_roll_required/);
  assert.match(retryInput, /kayıt.*zar/i);
  assert.match(retryInput, /action_resolution/);
  assert.match(retryInput, /rationale içinde somut engeli ve başarısızlık sonucunu/i);
  const finalNarratorInstruction = JSON.parse(interactions[2].init.body).system_instruction;
  assert.match(finalNarratorInstruction, /OYUN İÇİ SAHNE ANLATICISI/);
  const applyCalls = calls.filter(x => x.url.includes("/rpc/dnd_apply_gm_update_v4"));
  assert.equal(applyCalls.length, 1, "the unrolled search attempt must not be committed");
  const persistedNarrative = JSON.parse(applyCalls[0].init.body).p_update.narrative;
  assert.equal(persistedNarrative.includes(rollMarker), true, "the original roll marker must survive server-side expansion");
  assert.equal((persistedNarrative.match(/\[\[ZAR_ISTEGI:/g) ?? []).length, 1, "the roll request is persisted exactly once");
  assert.equal(persistedNarrative.startsWith("Nero kumaş parçasını dikkatle inceler; çamurda karışan izlerin yönü henüz belli değildir."), true);
  const playerFacingNarrative = persistedNarrative.replace(rollMarker, "").replace(searchHook, "");
  assert.doesNotMatch(playerFacingNarrative, /Investigation|DC\s*13|yetenek kontrolü/i);
});


test("a doubtful NPC's social bargain cannot be persisted without a verified Persuasion or related check", async () => {
  const memory = {
    version: 1, revision: 4, last_checkpoint_turn: 0, last_checkpoint_revision: 0,
    checkpoint: null, campaign: "Razielin İntikamı", scene: "Beowyn Hanı",
    game_time_seconds: 0, combat_clock_round: 0, npcs: [], quests: [], clues: [],
    decisions: [], open_threads: [], character_facts: [], combat: null,
  };
  const rpcReplies = {
    dnd_get_gm_memory_v1: {
      room_id: roomId, room_code: "TESTROOM", turn_no: 7, memory_revision: 4, gm_memory: memory,
    },
    dnd_get_gm_player_roster_v1: {
      room_id: roomId, players: [{ id: userId, display_name: "Test Player" }],
    },
    dnd_get_narrative_context_read_v1: { session: { active_hooks: [] } },
    s02_scene_gm_location_context_read_v1: {
      status: "no_scene", revision: 0, active_location: null, saved_locations: [],
    },
    s02_scene_gm_manifest_read_v1: { status: "ok", manifestVersion: 1, assets: [] },
    s02_scene_gm_transition_v1: {
      status: "saved", location_name: "Külkapanı Hanı",
      location_action: "created", revision: 1,
    },
    dnd_record_memory_shadow_v1: {
      saved: true, run_id: "40000000-0000-4000-8000-000000000001", status: "previewed",
    },
    dnd_apply_gm_update_v4: {
      ok: true, mechanical_status: "applied", narrative_status: "applied",
      narrative_digest: "c".repeat(32),
    },
    dnd_record_narrative_audit_event_v1: "50000000-0000-4000-8000-000000000001",
  };
  const userMessage = "Raziel hancı Barnabas'a ödeme sözüyle güvenini kazanmaya çalışır; Barnabas kuşkuyla direniyor ve başarısızlıkta rapieri vermeyi reddediyor.";
  const socialHook = "Barnabas elini hâlâ rapierin üzerinde tutuyor; Raziel ona nasıl güvence verecek veya başka bir şart mı önerecek?";
  const scene = Array(4).fill("Barnabas tezgâhın ardında sessizce bekler. Sözleri tartar gibi gözlerini Raziel'den ayırmaz; silah hâlâ kendi tarafındadır ve son kararını vermemiştir.").join(" ") + " " + socialHook;
  assert.ok(Array.from(scene).length < 900, "the social scene fixture must honor the single-character-turn output cap");
  const rollMarker = "[[ZAR_ISTEGI:" + userId + ":cha:13:kontrol:persuasion]]";
  const noRollArgs = withSceneBridge({
    narrative: scene,
    action_resolution: noRollResolution("Raziel ödeme sözüyle güven kazanmaya çalışır; Barnabas kuşkuyla direniyor ve başarısızlıkta rapieri vermeyi reddediyor."),
    memory_patch: { set: {}, upsert: {}, remove: {} },
    journal_updates: [],
    inventory_ops: [],
    currency_ops: [],
  }, socialHook);
  const rollNarrative = scene.replace(socialHook, "").trimEnd() + "\n\nBarnabas’ın kuşkusu sürüyor; Raziel’in güvencesinin karşılığını bekliyor.\n" + rollMarker + "\n\n" + socialHook;
  const prematureWeaponAdd = {
    player_id: userId, action: "add", item_id: "phb:rapier", name: "Rapier", quantity: 1,
  };
  const withRollArgs = withSceneBridge({
    ...noRollArgs,
    narrative: rollNarrative,
    action_resolution: abilityCheckResolution({
      actionSummary: "Raziel hancıyı ikna etmeye ve silahı emanet almaya çalışır",
      ability: "cha", skill: "persuasion", dc: 13, marker: rollMarker,
    }),
    inventory_ops: [prematureWeaponAdd],
  }, socialHook);
  withRollArgs.action_resolution[0].rationale = "Engel: Barnabas'ın belirgin kuşkusu; başarısızlık bedeli: rapieri vermeyi reddeder ve Raziel'e güveni azalır.";
  const checkOnlyArgs = { ...withRollArgs, inventory_ops: [] };
  const { handler, calls } = setup({
    env: { GM_V4_WRITE_ENABLED: "true", SUPABASE_SERVICE_ROLE_KEY: "TEST_SERVICE_ROLE" },
    rpcReplies,
    interactionsReplies: [
      {
        status: "requires_action",
        steps: [{
          type: "function_call", id: "call-social-without-roll", name: "submit_gm_update_v4",
          arguments: noRollArgs, status: "waiting",
        }],
      },
      {
        status: "requires_action",
        steps: [{
          type: "function_call", id: "call-social-with-roll", name: "submit_gm_update_v4",
          arguments: withRollArgs, status: "waiting",
        }],
      },
      {
        status: "requires_action",
        steps: [{
          type: "function_call", id: "call-social-check-only", name: "submit_gm_update_v4",
          arguments: checkOnlyArgs, status: "waiting",
        }],
      },
      {
        status: "completed",
        steps: [{ type: "model_output", content: [{ type: "text", text: "İkna kontrolü bekleniyor." }] }],
      },
    ],
  });

  const response = await handler(req({ body: {
    protocol: "GM_ORCHESTRATOR_V1", schema_version: 1,
    room_code: "TESTROOM", gm_key: gmKey, user_message: userMessage,
  } }));
  const body = await response.json();
  const applyCalls = calls.filter(x => x.url.includes("/rpc/dnd_apply_gm_update_v4"));
  const socialPersisted = applyCalls.length ? JSON.parse(applyCalls[0].init.body).p_update : null;

  assert.equal(response.status, 200);
  assert.equal(body.ok, true);
  assert.equal(applyCalls.length, 1, "only the verified Persuasion check may commit the turn");
  assert.equal(socialPersisted.narrative.trimEnd().endsWith(socialHook), true, "the committed narrative must end with the player-facing bridge");
  assert.ok(socialPersisted.narrative.includes(rollMarker), "the verified Persuasion marker must be persisted");
  assert.equal((socialPersisted.narrative.match(/\[\[ZAR_ISTEGI:/g) ?? []).length, 1, "the verified Persuasion marker must be persisted exactly once");
  const interactions = calls.filter(x => x.url.includes("/v1beta/interactions"));
  assert.equal(interactions.length, 4);
  const retryInput = JSON.stringify(JSON.parse(interactions[1].init.body).input);
  assert.match(retryInput, /dnd_action_resolution_roll_required/);
  const inventoryRetryInput = JSON.stringify(JSON.parse(interactions[2].init.body).input);
  assert.match(inventoryRetryInput, /dnd_pending_check_inventory_add_blocked/);
  assert.match(inventoryRetryInput, /persuasion/i);
  assert.ok(socialPersisted.narrative.includes(rollMarker));
  assert.equal(socialPersisted.inventory_ops.length, 0, "weapon delivery must wait for the persuasion result");
});


test("Gemini ability labels are canonicalized and missing abilities are inferred only from a recognized 2014 skill", () => {
  const roster = { players: [{ id: userId, display_name: "Test Oyuncusu" }] };
  const normalizedAliases = normalizeNullableNoRollFields([
    { result_kind: "ability_check", ability: "CHA" },
    { result_kind: "ability_check", ability: "Charisma" },
    { result_kind: "ability_check", ability: "Karizma" },
    { result_kind: "ability_check", ability: "INTELLIGENCE" },
    { result_kind: "ability_check", ability: "Çeviklik" },
    { result_kind: "saving_throw", ability: "Wisdom" },
  ]);
  assert.deepEqual(normalizedAliases.map(row => row.ability), [
    "cha", "cha", "cha", "int", "dex", "wis",
  ], "English codes/names and supported Turkish names map to the six canonical ability codes");

  const marker = "[[ZAR_ISTEGI:" + userId + ":cha:10:kontrol:intimidation]]";
  const baseRecord = {
    player_id: userId,
    action_summary: "Raziel Dahaka'ya ultimatom verir.",
    result_kind: "ability_check",
    check_mode: "individual",
    skill: "Intimidation",
    dc: 10,
    marker,
    rationale: "Dahaka'nın kararını değiştirmeye çalışıyor; reddetmesi veya karşılık vermesi anlamlı sonuç doğurabilir.",
  };
  const aliasRecord = normalizeNullableNoRollFields([{ ...baseRecord, ability: "Karizma" }]);
  assert.equal(aliasRecord[0].ability, "cha");
  assert.equal(aliasRecord[0].skill, "intimidation");
  assert.equal(validateDndActionResolutionContract(
    aliasRecord,
    "Raziel sesini yükseltip Dahaka'ya gözdağı verir.\n" + marker,
    roster,
    "Ya yardım et ya da ikimizin de sonu gelecek diye haykırırım.",
  ), null, "Karizma/Charisma and case-varied skill labels must pass after canonicalization");

  const inferredRecord = normalizeNullableNoRollFields([{ ...baseRecord, ability: null }]);
  assert.equal(inferredRecord[0].ability, "cha", "missing ability is derived from the canonical Intimidation skill");
  assert.equal(validateDndActionResolutionContract(
    inferredRecord,
    "Raziel sesini yükseltip Dahaka'ya gözdağı verir.\n" + marker,
    roster,
    "Ya yardım et ya da ikimizin de sonu gelecek diye haykırırım.",
  ), null, "a missing ability may be safely inferred from an unambiguous 2014 skill mapping");

  const unknownValue = normalizeNullableNoRollFields([{ ...baseRecord, ability: "presence" }]);
  assert.equal(unknownValue[0].ability, "presence", "unknown non-empty ability values are not silently replaced");
  assert.equal(validateDndActionResolutionContract(
    unknownValue,
    "Raziel sesini yükseltip Dahaka'ya gözdağı verir.\n" + marker,
    roster,
    "Ya yardım et ya da ikimizin de sonu gelecek diye haykırırım.",
  ).code, "dnd_action_resolution_ability_invalid");

  const conflictingValue = normalizeNullableNoRollFields([{ ...baseRecord, ability: "str" }]);
  assert.equal(conflictingValue[0].ability, "str", "a valid but conflicting ability is not overwritten");
  assert.equal(validateDndActionResolutionContract(
    conflictingValue,
    "Raziel sesini yükseltip Dahaka'ya gözdağı verir.\n" + marker,
    roster,
    "Ya yardım et ya da ikimizin de sonu gelecek diye haykırırım.",
  ).code, "dnd_action_resolution_skill_ability_mismatch");
});

test("meta clarification questions cannot create a D&D roll, while an in-world question remains a dialogue question", () => {
  for (const message of ["nasıl yorumluyorum?", "nasıl birleştiriyorum?", "ne demek?", "nasıl yapacağım?", "hangi seçeneklerim var?"]) {
    assert.equal(isMetaClarificationQuestion(message), true, message);
  }
  assert.equal(isMetaClarificationQuestion("beni neden kurtardın?"), false);
  assert.equal(isMetaClarificationQuestion("Dahaka'ya gözdağı veriyorum."), false);
  assert.equal(isMetaClarificationQuestion("nasıl yorumluyorum"), true, "question mark is optional");
  assert.equal(
    isMetaClarificationQuestion("nasıl yorumluyorum\n" + "sahne bağlamı ".repeat(40)),
    true,
    "transport context appended after the player sentence must not disable the meta-question guard",
  );
  assert.equal(
    isMetaClarificationQuestion("Oyuncu hamlesi: nasıl yorumluyorum?\n" + "ek bağlam ".repeat(40)),
    true,
    "known transport labels and long appended context must still classify the player question",
  );
  const autoGmEnvelope = [
    "GM MASASI — OTOMATİK OYUN YÖNETİCİSİ TURU",
    "Oda: Razielin İntikamı · Tur: 30",
    "Tüm oyuncular bu tur için hamle gönderdi. Aşağıdaki hamleleri tek bir sahne akışı olarak değerlendir.",
    "OYUNCU: Raziel (Kaan)",
    "HAMLE: nasıl yorumluyorum",
    "D&D 5e 2014 kurallarını ve sunucudan gelen güncel bağlamı esas al. " + "bağlam ".repeat(80),
  ].join("\n\n");
  assert.equal(isMetaClarificationQuestion(autoGmEnvelope), true,
    "the actual auto-GM envelope must classify the content after HAMLE, not the envelope header");
  const mixedPartyEnvelope = [
    "OYUNCU: Raziel (Kaan)", "HAMLE: nasıl yorumluyorum",
    "", "OYUNCU: Nero (Efe)", "HAMLE: masanın altına saklanıyorum",
  ].join("\n");
  assert.equal(isMetaClarificationQuestion(mixedPartyEnvelope), false,
    "a guidance question from one player must not downgrade another player's real action");

  const roster = { players: [{ id: userId, display_name: "Test Oyuncusu" }] };
  const marker = "[[ZAR_ISTEGI:" + userId + ":int:10:kontrol:arcana]]";
  const issue = validateDndActionResolutionContract(
    abilityCheckResolution({ actionSummary: "Raziel anı kırıntılarını anlamlandırmaya çalışır.", ability: "int", skill: "arcana", dc: 10, marker }),
    "Raziel zihnini anı kırıntılarına odaklar.\n" + marker,
    roster,
    "nasıl birleştiriyorum?",
  );
  assert.equal(issue?.code, "dnd_action_resolution_meta_question_no_roll");
  assert.equal(validateDndActionResolutionContract(
    noRollResolution("Raziel Dahaka'ya neden kurtardığını sorar."),
    "Dahaka'nın yansıması doğrudan cevap verir.",
    roster,
    "beni neden kurtardın?",
  ), null);
});

test("successful knowledge checks require a concrete, player-visible and persistent clue", () => {
  const receipt = {
    request_kind: "check",
    gm_prompt: "Dahaka'nın yansımasından gelen anı kırıntılarını Arcana ile çözümle.",
    result: { success: true, ability: "int", skill: "arcana", total: 14, dc: 10 },
  };
  const generic = {
    narrative: "Anı kırıntıları birleşir ve her şey bir anlam kazanır.",
    memory_patch: { set: {}, upsert: { clues: [{ id: "clue-dahaka-yansimasi", summary: "Anı kırıntıları birleşti ve bir anlam kazandı." }] }, remove: {} },
    scene_bridge: { resolved_beat: "Kontrol başarılı; anı kırıntıları birleşti ve bir anlam kazandı.", player_hook: "Yansıma bekler." },
  };
  assert.equal(validateSuccessfulDiscoveryOutcome(generic, [receipt], "nasıl birleştiriyorum?")?.code,
    "dnd_successful_discovery_clue_required");

  const specific = {
    narrative: "Parçalar birleşince, yansımanın Dahaka'ya ait zihinsel bir iz olduğu ve kurtarılma anına ait görüntü taşıdığı belirginleşir.",
    memory_patch: { set: {}, upsert: { clues: [{
      id: "clue-dahaka-yansimasi",
      title: "Dahaka'nın zihinsel izi",
      summary: "Yansıma Dahaka'ya ait zihinsel bir izdir ve kurtarılma anına ait görüntü taşır.",
      details: "Bu görüntü müdahalenin zamanını doğrular; Dahaka'nın Raziel'i neden kurtardığını tek başına açıklamaz.",
    }] }, remove: {} },
    scene_bridge: {
      resolved_beat: "Başarılı çözümleme yansımanın Dahaka'ya ait zihinsel bir iz olduğunu ve görüntünün kurtarılma anını taşıdığını doğrular.",
      player_hook: "Yansıma bekler.",
    },
  };
  assert.equal(validateSuccessfulDiscoveryOutcome(specific, [receipt], "nasıl birleştiriyorum?"), null);
});

test("question-loop guard checks the whole player-facing narrative, not only the separate hook", () => {
  const loopDirective = buildQuestionLoopDirective(11);
  assert.match(loopDirective, /SORU DÖNGÜSÜ KIRMA KİPİ ETKİN/);
  assert.match(loopDirective, /Hazır seçenek menüsü dayatma/);
  assert.match(loopDirective, /birden fazla yol varsa bunları doğal biçimde belirt/);
  assert.doesNotMatch(loopDirective, /en az iki somut|iki somut, uygulanabilir seçenek/i);
  const generatedNarrative = "Birleşen izler taş duvardaki eski işareti ortaya çıkarır. Bu işareti çözmek için nereye bakarsın?";
  const declarativeHook = "Duvarın önünde işareti okuyabilir veya koridoru gözlemleyebilirsin.";
  assert.equal(validateNarrativeQuestionLoop(
    generatedNarrative, { player_hook: declarativeHook }, 11,
  )?.code, "narrative_question_loop_active");
  assert.equal(validateNarrativeQuestionLoop(
    "Muhafız, \"Buradan geçemezsiniz!\" diye bağırır.", { player_hook: declarativeHook }, 11,
  ), null, "quoted NPC dialogue must not be mistaken for a question directed at the player");
  assert.equal(validateNarrativeQuestionLoop(
    "Muhafız sana bakar.", { player_hook: "Duvar işaretini okuyabilir veya koridoru gözlemleyebilirsin." }, 11,
  ), null);
  assert.equal(validateNarrativeQuestionLoop(
    generatedNarrative, { player_hook: declarativeHook }, 2,
  )?.code, "narrative_player_question_in_body");
  assert.equal(validateNarrativeQuestionLoop(
    "Muhafız sana bakar.", { player_hook: "Nasıl yorumluyorsun?" }, 2,
  ), null, "one specific player hook is allowed before a question loop forms");
  assert.equal(validateNarrativeQuestionLoop(
    "Dahaka kısa bir cevap verir.", { player_hook: "Dahaka'nın cevabı sahnedeki yeni durumu netleştiriyor." }, 3,
  ), null, "a concise declarative hook is valid; no option menu is required");
  assert.equal(validateNarrativeQuestionLoop(
    "Dahaka kısa bir cevap verir.", { player_hook: "Bunu nasıl yorumluyorsun?" }, 3,
  )?.code, "narrative_question_loop_active", "a repeated player-directed question is rejected");
});

test("player-facing narration never leaks D&D mechanics terminology", () => {
  assert.equal(validateNarrativePlayerFacingContract(
    "Arcana yeteneğinle yaptığın odaklanma sisin dağılmasını sağlar.",
  )?.code, "narrative_mechanics_language_leak");
  assert.equal(validateNarrativePlayerFacingContract(
    "Gizem kontrolün başarılı; DC 10 engelini aştın.",
  )?.code, "narrative_mechanics_language_leak");
  assert.equal(validateNarrativePlayerFacingContract(
    "İşaretin üzerindeki simgeleri Arcana yeteneğinle çözersin.",
  )?.code, "narrative_mechanics_language_leak",
    "Turkish case suffixes must not bypass the technical-skill language guard");
  assert.equal(validateNarrativePlayerFacingContract(
    "Büyücü, \"Arcana kontrolünde başarısız oldun\" diye alay eder.",
  ), null, "quoted NPC dialogue remains character speech");
  assert.equal(validateNarrativePlayerFacingContract(
    "Duvarın üzerindeki oyma yazıdaki üç simgeyi seçebiliyorsun; soldaki simge kuzeyi gösteriyor.",
  ), null);
});

test("narrative output has one universal character limit independent of room or character names", () => {
  assert.equal(narrativeMaxOutputCharacters("A player asks a question."), 1_400);
  assert.equal(narrativeMaxOutputCharacters("Raziel sorar."), 1_400);
  assert.equal(narrativeMaxOutputCharacters("Raziel ve Nero birlikte hareket eder."), 1_400);
  assert.equal(narrativeNeedsCompaction("A player asks a question.", "x".repeat(1_401)), true);
  assert.equal(narrativeNeedsCompaction("A player asks a question.", "x".repeat(1_400)), false);
});

test("uncertain search and NPC influence attempts cannot be persisted as no-roll actions", () => {
  const roster = { players: [{ id: userId, display_name: "Test Oyuncusu" }] };
  const searchIssue = validateDndActionResolutionContract(
    noRollResolution("Nero kayıp kızın izini bulmaya çalışır; yağmur izleri siliyor ve vakit daralıyor."),
    "Nero çalılıkları dikkatle araştırır.",
    roster,
    "Nero, kayıp kızın izini bulmaya çalışır; yağmur izleri siliyor ve vakit daralıyor.",
  );
  assert.equal(searchIssue.code, "dnd_action_resolution_roll_required");

  const socialIssue = validateDndActionResolutionContract(
    noRollResolution("Raziel hancıyı ikna etmeye çalışır; hancı kuşkuyla direniyor ve başarısızlıkta silahı vermeyi reddediyor."),
    "Barnabas tezgâhın ardında kuşkuyla bekler.",
    roster,
    "Raziel hancıyı ikna etmeye çalışır; hancı kuşkuyla direniyor ve başarısızlıkta silahı vermeyi reddediyor.",
  );
  assert.equal(socialIssue.code, "dnd_action_resolution_roll_required");

  const intimidationMessage = "vakit kalmadı DAHAKA buradan çıkamazsan artık bir hizmetkarın olmayacak diye haykırırım";
  const threatWithoutRoll = validateDndActionResolutionContract(
    noRollResolution("Raziel Dahaka'ya bir ultimatom verir ve artık hizmetkârı olmayacağını söyler."),
    "Raziel'in haykırışı sisin içinde yankılanır; yansıma karşılık vermez.",
    roster,
    intimidationMessage,
  );
  assert.equal(
    threatWithoutRoll.code,
    "dnd_action_resolution_roll_required",
    "a consequential ultimatum must not be silently persisted as no-roll",
  );

  const naturalUltimatum = "bunu kabul edemezdim beni çukurdan çıkartıp burada ölüme terk edemezdi bana ihtiyacı olmalıydı son kez var gücümle bağırdım YA YARDIM ET YA DA İKİMİZİNDE SONU GELECEK";
  const naturalUltimatumNoRoll = validateDndActionResolutionContract(
    noRollResolution("Raziel Dahaka'ya seslenir; ya yardım etmesini ya da ikisinin de sonunun gelmesini söyler."),
    "Sözleri sisin içinde yankılanır; enerji yansıması tepkisiz kalır.",
    roster,
    naturalUltimatum,
  );
  assert.equal(
    naturalUltimatumNoRoll.code,
    "dnd_action_resolution_roll_required",
    "a natural-language demand + catastrophic consequence must not bypass Intimidation just because the player did not say 'threat' or 'ultimatum'",
  );

  const explicitlyInertUltimatum = validateDndActionResolutionContract(
    noRollResolution("Raziel Dahaka'ya ultimatom verir: ya yardım et ya da ikimizin de sonu gelecek."),
    "Ses boşlukta kaybolur; karşıda karar verebilecek bir muhatap yoktur.",
    roster,
    naturalUltimatum + "; ancak karşıdaki yansıma yalnızca cansız bir görüntü, iradesi yok ve beni duyamaz.",
  );
  assert.equal(
    explicitlyInertUltimatum,
    null,
    "a natural-language ultimatum remains no-roll when the user message explicitly establishes no will and no perception",
  );

  const harmlessChoice = validateDndActionResolutionContract(
    noRollResolution("Raziel sağa ya da sola gitmeyi seçer."),
    "Raziel yol ayrımında durur.",
    roster,
    "Ya sağa gideceğim ya da sola; ikisi de güvenli.",
  );
  assert.equal(harmlessChoice, null, "ordinary binary choices are not misclassified as coercive ultimatums");

  const explicitlyInertTarget = validateDndActionResolutionContract(
    noRollResolution("Raziel Dahaka'ya ultimatom verir; hedef yalnızca yankı olan cansız bir görüntüdür, iradesi yoktur ve onu duyamaz."),
    "Ses sisin içinde kaybolur; karşıda karar verebilecek bir muhatap bulunmaz.",
    roster,
    intimidationMessage + "; fakat karşıdaki yansıma yalnızca bir yankı, iradesi yok ve Raziel'i duyamaz.",
  );
  assert.equal(
    explicitlyInertTarget,
    null,
    "no-roll remains valid when the scene explicitly establishes that no perceiving, willing target exists",
  );

  const intimidationMarker = "[[ZAR_ISTEGI:" + userId + ":cha:10:kontrol:intimidation]]";
  const correctIntimidation = abilityCheckResolution({
    actionSummary: "Raziel Dahaka'ya ultimatom vererek iradesini etkilemeye çalışır.",
    ability: "cha",
    skill: "intimidation",
    dc: 10,
    marker: intimidationMarker,
  });
  assert.equal(
    validateDndActionResolutionContract(
      correctIntimidation,
      "Raziel sesini yükseltir ve Dahaka'ya gözdağı verir.\n" + intimidationMarker,
      roster,
      intimidationMessage,
    ),
    null,
    "a valid Charisma (Intimidation) check must pass the social pressure guard",
  );

  const ordinaryAction = validateDndActionResolutionContract(
    noRollResolution("Nero hana girer ve boş bir masaya oturur."),
    "Nero hana girer.",
    roster,
    "Nero hana girer ve boş bir masaya oturur.",
  );
  assert.equal(ordinaryAction, null, "ordinary automatic actions may remain no-roll");

  const visibleObservation = validateDndActionResolutionContract(
    noRollResolution("Raziel ışık hüzmesini inceler ve görünen renklerini tarif eder."),
    "Raziel ışığın görünen yüzeyini inceler.",
    roster,
    "Işığı incelemek istiyorum.",
  );
  assert.equal(visibleObservation, null, "visible observation remains no-roll even when the scene is mysterious");

  const simpleObservationMarker = "[[ZAR_ISTEGI:" + userId + ":int:15:kontrol:investigation]]";
  const forcedObservationRoll = validateDndActionResolutionContract(
    abilityCheckResolution({
      actionSummary: "Raziel ışık hüzmesini yakından inceler.",
      ability: "int", skill: "investigation", dc: 15, marker: simpleObservationMarker,
    }),
    "Raziel ışık hüzmesini inceler.\n" + simpleObservationMarker,
    roster,
    "Işığı incelemek istiyorum.",
  );
  assert.equal(forcedObservationRoll.code, "dnd_action_resolution_visible_observation_no_roll");

  const weakDc15 = validateDndActionResolutionContract(
    abilityCheckResolution({
      actionSummary: "Nero karmaşık bir ipucunu çözmeye çalışır.",
      ability: "int", skill: "investigation", dc: 15, marker: simpleObservationMarker,
    }),
    "Nero ipucunu çözmeye çalışır.\n" + simpleObservationMarker,
    roster,
    "Nero karmaşık ipucunu çözmeye çalışıyor.",
  );
  assert.equal(weakDc15.code, "dnd_action_resolution_dc15_evidence_required");

  const justifiedDc15 = [{
    player_id: userId,
    action_summary: "Nero karmaşık bir mekanizmayı zaman baskısı altında çözer.",
    result_kind: "ability_check",
    check_mode: "individual",
    ability: "int",
    skill: "investigation",
    dc: 15,
    marker: simpleObservationMarker,
    rationale: "Engel: tuzaklı mekanizmanın çok katmanlı kilit düzeni; Başarısızlık bedeli: alarm çalar ve nöbetçiler gelir.",
  }];
  assert.equal(validateDndActionResolutionContract(
    justifiedDc15, "Nero mekanizmayı çözer.\n" + simpleObservationMarker, roster,
  ), null, "DC 15 requires a named obstacle and meaningful failure cost");


  const naturalDc15 = [{
    ...justifiedDc15[0],
    rationale: "Nero'nun önündeki paslı, çok katmanlı kilit düzeneği her denemede takılıyor; yanlış hamlede alarm çalar ve nöbetçiler gelir.",
  }];
  assert.equal(validateDndActionResolutionContract(
    naturalDc15, "Nero mekanizmayı çözer.\n" + simpleObservationMarker, roster,
  ), null, "natural Turkish phrasing with a concrete obstacle and real cost should pass without template labels");

  const socialDc15Marker = "[[ZAR_ISTEGI:" + userId + ":cha:15:kontrol:intimidation]]";
  const socialDc15 = [{
    ...justifiedDc15[0],
    action_summary: "Raziel enerji yansımasının kararını değiştirmek için ultimatom verir.",
    ability: "cha",
    skill: "intimidation",
    marker: socialDc15Marker,
    rationale: "Karşısındaki enerji yansımasının tepkisiz ve iradesi belirsiz görünümü gözdağını zorlaştırıyor; başarısız olursa Raziel çukurda mahsur kalacak ve ölüm tehlikesi sürecek.",
  }];
  assert.equal(validateDndActionResolutionContract(
    socialDc15, "Raziel yansımaya ultimatom verir.\n" + socialDc15Marker, roster,
  ), null, "social resistance and the risk of remaining trapped should justify DC 15 when both are explicit");

  const unsupportedDc15Marker = "[[ZAR_ISTEGI:" + userId + ":int:15:kontrol:investigation]]";
  const unsupportedDc15 = [{
    ...justifiedDc15[0],
    marker: unsupportedDc15Marker,
    rationale: "Eylemin sonucu belirsiz; seçilen kontrol bu belirsizliği çözer.",
  }];
  const loweredDc15 = canonicalizeActionResolutionMarkers(
    "Nero mekanizmayı dener.\n" + unsupportedDc15Marker + "\n\nNero sonucu bekler.",
    unsupportedDc15,
    { player_hook: "Nero sonucu bekler.", pending_markers: [unsupportedDc15Marker], transition: "await_roll" },
  );
  assert.ok(loweredDc15);
  assert.equal(loweredDc15.action_resolution[0].dc, 10, "unsupported DC 15 should conservatively become DC 10");
  const loweredMarker = "[[ZAR_ISTEGI:" + userId + ":int:10:kontrol:investigation]]";
  assert.equal(loweredDc15.action_resolution[0].marker, loweredMarker);
  assert.equal(loweredDc15.narrative.includes(unsupportedDc15Marker), false);
  assert.equal(loweredDc15.narrative.includes(loweredMarker), true);
  assert.deepEqual(loweredDc15.scene_bridge.pending_markers, [loweredMarker]);
  assert.equal(loweredDc15.scene_bridge.transition, "await_roll");

  const rainAndLostTrailDc15 = [{
    ...justifiedDc15[0],
    action_summary: "Nero yağmur altında silinmekte olan ayak izlerini takip eder.",
    rationale: "Yağmur çamurdaki ayak izlerini siliyor; gecikirse Nero'nun takip ettiği iz tamamen kaybolacak.",
  }];
  assert.equal(validateDndActionResolutionContract(
    rainAndLostTrailDc15, "Nero izleri takip eder.\n" + simpleObservationMarker, roster,
  ), null, "inflected Turkish time and lost-trail consequences should count as meaningful cost");

  const noObstacleDc15 = [{
    ...justifiedDc15[0],
    rationale: "Başaramazsa birkaç dakika kaybeder ve izleri kaçırabilir.",
  }];
  assert.equal(validateDndActionResolutionContract(
    noObstacleDc15, "Nero araştırır.\n" + simpleObservationMarker, roster,
  ).code, "dnd_action_resolution_dc15_evidence_required", "a cost without a concrete obstacle is insufficient");

  const noCostDc15 = [{
    ...justifiedDc15[0],
    rationale: "Nero'nun önündeki çok katmanlı, paslı kilit düzeneği oldukça karmaşıktır.",
  }];
  assert.equal(validateDndActionResolutionContract(
    noCostDc15, "Nero mekanizmayı inceler.\n" + simpleObservationMarker, roster,
  ).code, "dnd_action_resolution_dc15_evidence_required", "an obstacle without meaningful failure cost is insufficient");

  const trapWithoutConsequenceDc15 = [{
    ...justifiedDc15[0],
    rationale: "Nero'nun önündeki tuzaklı ve çok katmanlı mekanizma oldukça karmaşıktır.",
  }];
  assert.equal(validateDndActionResolutionContract(
    trapWithoutConsequenceDc15, "Nero mekanizmayı inceler.\n" + simpleObservationMarker, roster,
  ).code, "dnd_action_resolution_dc15_evidence_required", "a trap mentioned as an obstacle is not itself a failure consequence");

  const dc10Marker = "[[ZAR_ISTEGI:" + userId + ":int:10:kontrol:investigation]]";
  const reasonableDc10 = [{
    ...justifiedDc15[0],
    action_summary: "Nero basit bir işaretin anlamını araştırır.",
    dc: 10,
    marker: dc10Marker,
    rationale: "İpucu belirsiz; başarısızlıkta vakit kaybedilir ve yağmur işareti silebilir.",
  }];
  assert.equal(validateDndActionResolutionContract(
    reasonableDc10, "Nero işareti araştırır.\n" + dc10Marker, roster,
  ), null, "DC 10 still needs a meaningful failure cost, but not the full DC 15 obstacle evidence");
  const costlessDc10 = [{ ...reasonableDc10[0], rationale: "İpucu belirsiz; belirgin bir başarısızlık bedeli yok." }];
  assert.equal(validateDndActionResolutionContract(
    costlessDc10, "Nero işareti araştırır.\n" + dc10Marker, roster,
  )?.code, "dnd_action_resolution_failure_cost_required");

  const routineLook = validateDndActionResolutionContract(
    noRollResolution("Nero masadaki açık haritaya bakar."),
    "Nero masadaki açık haritaya bakar.",
    roster,
    "Nero masadaki açık haritaya bakar.",
  );
  assert.equal(routineLook, null, "looking at visible, ordinary information should not be forced into a check");

  const routineMovement = validateDndActionResolutionContract(
    noRollResolution("Raziel hana girer ve boş bir sandalyeye oturur."),
    "Raziel hana girer ve boş bir sandalyeye oturur.",
    roster,
    "Raziel hana girer ve boş bir sandalyeye oturur.",
  );
  assert.equal(routineMovement, null, "safe routine movement should remain no-roll");
});


test("server derives a canonical Investigation roll marker from action_resolution when narrative omits it", () => {
  const resolution = [{
    player_id: userId, action_summary: "Nero kumaşın dikiş işaretini inceler",
    result_kind: "ability_check", check_mode: "individual",
    ability: "int", skill: "investigation", dc: 13, marker: "",
    rationale: "Gizli işaretin anlamı belirsiz; başarısızlıkta vakit kaybedilir ve yağmur işareti silebilir.",
  }];
  const normalized = canonicalizeActionResolutionMarkers("Nero kumaşı dikkatle inceler.", resolution);
  const marker = "[[ZAR_ISTEGI:" + userId + ":int:13:kontrol:investigation]]";
  assert.equal(normalized.narrative, "Nero kumaşı dikkatle inceler.\n\n" + marker);
  assert.equal(normalized.action_resolution[0].marker, marker);
  assert.equal(validateDndActionResolutionContract(normalized.action_resolution, normalized.narrative, {
    players: [{ id: userId, display_name: "Test Oyuncusu" }],
  }), null);
});

test("server replaces a mismatched roll marker and synchronizes the scene bridge from structured actions", () => {
  const correctMarker = "[[ZAR_ISTEGI:" + userId + ":int:13:kontrol:investigation]]";
  const wrongMarker = "[[ZAR_ISTEGI:" + userId + ":wis:8:kontrol:perception]]";
  const hook = "Kumaşın nemli kenarı patikadaki kırık dallara uzanıyor; Nero izlerin devamını mı araştıracak?";
  const resolution = [{
    player_id: userId,
    action_summary: "Nero kumaşın dikiş işaretini inceler",
    result_kind: "ability_check",
    check_mode: "individual",
    ability: "int",
    skill: "investigation",
    dc: 13,
    marker: wrongMarker,
    rationale: "İşaretin anlamı belirsiz; başarısızlıkta kumaşın izi kaybolabilir ve Nero takip fırsatını kaçırabilir.",
  }];
  const bridge = {
    current_stage: "Kumaş işaretini araştırma",
    resolved_beat: "Nero kumaşı incelemeye başladı; sonucu henüz belli değil.",
    transition: "await_player",
    next_step: "Investigation zarının sonucuna göre kumaşın izi takip edilecek.",
    player_hook: hook,
    active_hook: "Kumaşın kayıp kızın izine bağlantısı araştırılacak.",
    pending_markers: [wrongMarker],
    resolved_hooks: [],
  };
  const normalized = canonicalizeActionResolutionMarkers(
    "Nero kumaşın dikiş işaretini dikkatle inceler.\n\n" + wrongMarker + "\n\n" + hook,
    resolution,
    bridge,
  );

  assert.equal(normalized.action_resolution[0].marker, correctMarker);
  assert.deepEqual(normalized.scene_bridge.pending_markers, [correctMarker]);
  assert.equal(normalized.scene_bridge.transition, "await_roll");
  assert.equal(normalized.narrative.includes(wrongMarker), false);
  assert.ok(normalized.narrative.includes(correctMarker));
  assert.ok(normalized.narrative.trimEnd().endsWith(hook));
  assert.equal(
    validateDndActionResolutionContract(normalized.action_resolution, normalized.narrative, {
      players: [{ id: userId, display_name: "Test Oyuncusu" }],
    }),
    null,
  );
});


test("server derives saving throw, attack and initiative markers from structured action records", () => {
  const cases = [
    [{ player_id: userId, result_kind: "saving_throw", ability: "wis", dc: 12, marker: "" }, "[[ZAR_ISTEGI:" + userId + ":wis:12:kurtarma]]"],
    [{ player_id: userId, result_kind: "initiative", marker: "" }, "[[INISIYATIF_ISTEGI:" + userId + "]]"],
    [{ player_id: userId, result_kind: "weapon_attack", target_actor_id: "npc:bandit", weapon_instance_id: "rapier-01", advantage: "normal", marker: "" }, "[[SALDIRI_ISTEGI:" + userId + ":npc:bandit:rapier-01:normal]]"],
  ];
  for (const [record, marker] of cases) {
    const normalized = canonicalizeActionResolutionMarkers("Eylem çözümleniyor.", [record]);
    assert.equal(normalized.action_resolution[0].marker, marker);
    assert.ok(normalized.narrative.endsWith(marker));
  }
});

test("numeric-string DCs are normalized without weakening the 1–30 integer guard", () => {
  const roster = { players: [{ id: userId, display_name: "Test Oyuncusu" }] };
  for (const kind of ["ability_check", "saving_throw"]) {
    const valid = [{
      player_id: userId,
      action_summary: kind === "ability_check" ? "Bir izi dikkatle inceler" : "Büyü etkisine direnmeye çalışır",
      result_kind: kind,
      check_mode: "individual",
      ability: "wis",
      ...(kind === "ability_check" ? { skill: "perception" } : {}),
      dc: " 15 ",
      marker: "",
      rationale: kind === "ability_check"
        ? "Engel: yağmurla silinmiş karmaşık izlerin birbirine karışması; Başarısızlık bedeli: gecikme yüzünden izler tamamen kaybolabilir."
        : "Dışarıdan gelen etkiye direnmek için bu kurtarma atışı gerekli.",
    }];
    const normalized = canonicalizeActionResolutionMarkers("Deneme sonucu bekleniyor.", valid);
    assert.equal(normalized.action_resolution[0].dc, 15);
    assert.equal(typeof normalized.action_resolution[0].dc, "number");
    assert.equal(validateDndActionResolutionContract(
      normalized.action_resolution, normalized.narrative, roster,
    ), null, kind + " string DC should normalize to a numeric integer");

    for (const invalidDc of ["15.5", "0", "31", null, undefined]) {
      const invalid = [{ ...valid[0], dc: invalidDc, marker: "" }];
      const candidate = canonicalizeActionResolutionMarkers("Deneme sonucu bekleniyor.", invalid);
      const issue = validateDndActionResolutionContract(
        candidate.action_resolution, candidate.narrative, roster,
      );
      assert.equal(
        issue.code,
        kind === "ability_check" ? "dnd_action_resolution_dc_invalid" : "dnd_action_resolution_save_dc_invalid",
        kind + " must reject invalid DC " + String(invalidDc),
      );
    }

    for (const dc of [1, 30]) {
      const boundary = [{ ...valid[0], dc, marker: "" }];
      const candidate = canonicalizeActionResolutionMarkers("Deneme sonucu bekleniyor.", boundary);
      assert.equal(validateDndActionResolutionContract(
        candidate.action_resolution, candidate.narrative, roster,
      ), null, kind + " should accept boundary DC " + dc);
    }
  }
});

test("all 18 D&D 5e 2014 skills map to a supported ability-check marker", () => {
  const skills = [
    ["acrobatics", "dex"], ["animal_handling", "wis"], ["arcana", "int"],
    ["athletics", "str"], ["deception", "cha"], ["history", "int"],
    ["insight", "wis"], ["intimidation", "cha"], ["investigation", "int"],
    ["medicine", "wis"], ["nature", "int"], ["perception", "wis"],
    ["performance", "cha"], ["persuasion", "cha"], ["religion", "int"],
    ["sleight_of_hand", "dex"], ["stealth", "dex"], ["survival", "wis"],
  ];
  const roster = { players: [{ id: userId, display_name: "Test Oyuncusu" }] };
  for (const [skill, ability] of skills) {
    const marker = "[[ZAR_ISTEGI:" + userId + ":" + ability + ":14:kontrol:" + skill + "]]";
    const resolution = [{
      player_id: userId,
      action_summary: skill + " becerisiyle yapılan deneme",
      result_kind: "ability_check",
      check_mode: "individual",
      ability, skill, dc: 14, marker,
      rationale: "Başarısız olursa vakit kaybedilir ve fırsat kaçabilir; eylemin niteliği bu beceri ve yeteneği gerektiriyor.",
    }];
    const result = validateDndActionResolutionContract(resolution, "Kontrol DC 14.\n" + marker, roster);
    assert.equal(result, null, skill + " should be accepted with " + ability);
  }
});

test("six ability checks and six saving throws use the correct distinct marker forms", () => {
  const roster = { players: [{ id: userId, display_name: "Test Oyuncusu" }] };
  for (const ability of ["str", "dex", "con", "int", "wis", "cha"]) {
    const checkMarker = "[[ZAR_ISTEGI:" + userId + ":" + ability + ":12:kontrol]]";
    const check = [{
      player_id: userId, action_summary: "Becerisiz " + ability + " kontrolü",
      result_kind: "ability_check", check_mode: "individual", ability, dc: 12,
      marker: checkMarker, rationale: "Başarısız olursa zaman kaybedilir ve fırsat kaçabilir; doğrudan yetenek sınanıyor.",
    }];
    assert.equal(validateDndActionResolutionContract(check, checkMarker, roster), null, ability + " ability check");

    const saveMarker = "[[ZAR_ISTEGI:" + userId + ":" + ability + ":15:kurtarma]]";
    const save = [{
      player_id: userId, action_summary: ability + " kurtarması",
      result_kind: "saving_throw", check_mode: "individual", ability, dc: 15,
      marker: saveMarker, rationale: "Dış etkiye karşı direnç kurtarması.",
    }];
    assert.equal(validateDndActionResolutionContract(save, saveMarker, roster), null, ability + " saving throw");
  }
});

test("weapon attacks, initiative, no-roll actions and group checks are separately validated", () => {
  const secondPlayer = "abcdefab-cdef-4abc-8def-abcdefabcdef";
  const roster = { players: [
    { id: userId, display_name: "Raziel" },
    { id: secondPlayer, display_name: "Nero" },
  ] };

  const noRoll = [{
    player_id: userId, action_summary: "Masaya oturup çevreyi izler",
    result_kind: "no_roll", check_mode: "individual", marker: "",
    rationale: "Eylem güvenli ve sonucu kesin.",
  }];
  assert.equal(validateDndActionResolutionContract(noRoll, "Raziel masaya oturur.", roster), null);

  const attackMarker = "[[SALDIRI_ISTEGI:" + userId + ":npc:bandit-scout:rapier-instance-01:normal]]";
  const attack = [{
    player_id: userId, action_summary: "Gözcüye rapier ile saldırır",
    result_kind: "weapon_attack", check_mode: "individual",
    target_actor_id: "npc:bandit-scout", weapon_instance_id: "rapier-instance-01",
    advantage: "normal", marker: attackMarker, rationale: "Aktif çatışmada oyuncunun sırası ve kuşanılmış silah doğrulandı.",
  }];
  assert.equal(validateDndActionResolutionContract(attack, attackMarker, roster), null);

  const initiativeMarker = "[[INISIYATIF_ISTEGI:" + secondPlayer + "]]";
  const initiative = [{
    player_id: secondPlayer, action_summary: "Çatışma başladığı için inisiyatif",
    result_kind: "initiative", check_mode: "individual",
    marker: initiativeMarker, rationale: "Düşmanca eylem başladı; sıra belirlenmeli.",
  }];
  assert.equal(validateDndActionResolutionContract(initiative, initiativeMarker, roster), null);

  const groupMarker1 = "[[ZAR_ISTEGI:" + userId + ":wis:13:kontrol:survival]]";
  const groupMarker2 = "[[ZAR_ISTEGI:" + secondPlayer + ":wis:13:kontrol:survival]]";
  const group = [
    {
      player_id: userId, action_summary: "Ormanda birlikte iz sürer",
      result_kind: "ability_check", check_mode: "group", check_group_id: "party-trail-01",
      ability: "wis", skill: "survival", dc: 13, marker: groupMarker1,
      rationale: "Grup kontrolü başarısız olursa izler kaybolabilir ve takip fırsatı kaçabilir.",
    },
    {
      player_id: secondPlayer, action_summary: "Ormanda birlikte iz sürer",
      result_kind: "ability_check", check_mode: "group", check_group_id: "party-trail-01",
      ability: "wis", skill: "survival", dc: 13, marker: groupMarker2,
      rationale: "Grup kontrolü başarısız olursa izler kaybolabilir ve takip fırsatı kaçabilir.",
    },
  ];
  assert.equal(validateDndActionResolutionContract(group, groupMarker1 + "\n" + groupMarker2, roster), null);
});

test("skill ability mismatches require a situational DM justification and markers cannot be misdeclared", () => {
  const roster = { players: [{ id: userId, display_name: "Test Oyuncusu" }] };
  const marker = "[[ZAR_ISTEGI:" + userId + ":dex:13:kontrol:history]]";
  const invalid = [{
    player_id: userId, action_summary: "Tarihî bilgiyi hatırlamaya çalışır",
    result_kind: "ability_check", check_mode: "individual", ability: "dex", skill: "history",
    dc: 13, marker, rationale: "Tarih bilgisi sınanıyor; başarısızlıkta önemli bir fırsat kaçabilir.",
  }];
  assert.equal(validateDndActionResolutionContract(invalid, marker, roster).code, "dnd_action_resolution_skill_ability_mismatch");
  invalid[0].skill_ability_override_reason = "Bu özel durumda fiziksel hareketle tarihî bir işareti tanıması isteniyor.";
  invalid[0].rationale = "Başarısızlıkta işaret yanlış yorumlanır ve fırsat kaybı olur.";
  assert.equal(validateDndActionResolutionContract(invalid, marker, roster), null);
});

test("D&D action-resolution validation distinguishes missing narrative from invalid player context", () => {
  const roster = { players: [{ id: userId, display_name: "Test Oyuncusu" }] };
  const resolution = noRollResolution("Raziel hanın içini gözlemliyor.");
  const missingNarrative = validateDndActionResolutionContract(resolution, undefined, roster);
  assert.equal(missingNarrative.code, "dnd_action_resolution_narrative_invalid");
  assert.match(missingNarrative.guidance, /üst düzey narrative metin alanı/);

  const missingRoster = validateDndActionResolutionContract(resolution, "Raziel hanın içini gözlemliyor.", null);
  assert.equal(missingRoster.code, "dnd_action_resolution_context_invalid");
});

test("Gemini narrative-only completion gets one forced V4 submit retry before the turn can fail", async () => {
  const memory = {
    version: 1, revision: 2, last_checkpoint_turn: 0, last_checkpoint_revision: 0,
    checkpoint: null, campaign: "Razielin İntikamı", scene: "Külkapanı Hanı",
    game_time_seconds: 0, combat_clock_round: 0, npcs: [], quests: [], clues: [],
    decisions: [], open_threads: [], character_facts: [], combat: null,
  };
  const rpcReplies = {
    dnd_get_gm_memory_v1: {
      room_id: roomId, room_code: "TESTROOM", turn_no: 6, memory_revision: 2, gm_memory: memory,
    },
    dnd_get_gm_player_roster_v1: {
      room_id: roomId, players: [{ id: userId, display_name: "Test Player" }],
    },
    dnd_get_narrative_context_read_v1: { session: { active_hooks: [] } },
    dnd_record_memory_shadow_v1: {
      saved: true, run_id: "40000000-0000-4000-8000-000000000011", status: "previewed",
    },
    dnd_apply_gm_update_v4: {
      ok: true, mechanical_status: "applied", narrative_status: "applied",
      narrative_digest: "d".repeat(32),
    },
    dnd_record_narrative_audit_event_v1: "50000000-0000-4000-8000-000000000011",
  };
  const hook = "Hancı tezgâhın ardından Nero'ya kısa bir bakış atar; Nero isterse konuşmayı başlatabilir.";
  const narrative = "Külkapanı Hanı'nda akşamın sakin uğultusu sürer. Ocaktaki közler çıtırdarken birkaç masadan alçak sesli konuşmalar yükselir. Nero sessizce oturur; hanın müşterileri kendi sohbetlerine dalmış, hancı da tezgâhın arkasında günlük işlerini sürdürmektedir. Ortamda olağan dışı bir hareket yaşanmaz.\n\n" + hook;
  const submission = withSceneBridge({
    narrative,
    action_resolution: noRollResolution("Nero handa sessizce oturur ve çevreyi gözlemler."),
    memory_patch: { set: {}, upsert: {}, remove: {} },
    journal_updates: [],
    inventory_ops: [],
    currency_ops: [],
  }, hook);
  const { handler, calls } = setup({
    env: { GM_V4_WRITE_ENABLED: "true", SUPABASE_SERVICE_ROLE_KEY: "TEST_SERVICE_ROLE" },
    rpcReplies,
    interactionsReplies: [
      {
        status: "completed",
        steps: [{ type: "model_output", content: [{ type: "text", text: narrative }] }],
        usage: { total_input_tokens: 60, total_output_tokens: 45, total_tokens: 105 },
      },
      {
        status: "requires_action",
        steps: [{
          type: "function_call",
          id: "call-forced-v4-submit",
          name: "submit_gm_update_v4",
          arguments: submission,
          status: "waiting",
        }],
        usage: { total_input_tokens: 90, total_output_tokens: 35, total_tokens: 125 },
      },
      {
        status: "completed",
        steps: [
          {
            type: "function_result",
            call_id: "call-forced-v4-submit",
            name: "submit_gm_update_v4",
            result: [{ type: "text", text: JSON.stringify({ ok: true, result: { ok: true } }) }],
          },
          { type: "model_output", content: [{ type: "text", text: "Sahne kaydedildi; hanın olağan akışı sürüyor." }] },
        ],
      },
    ],
  });

  const response = await handler(req({ body: {
    protocol: "GM_ORCHESTRATOR_V1", schema_version: 1,
    room_code: "TESTROOM", gm_key: gmKey, user_message: "Nero Külkapanı Hanı'nın kapısından içeri girer.",
  } }));
  const body = await response.json();

  assert.equal(response.status, 200, JSON.stringify(body));
  assert.equal(body.ok, true);
  assert.equal(body.text, submission.narrative, "the successful V4 receipt returns the persisted narrative");

  const interactions = calls.filter(call => call.url.includes("/v1beta/interactions"));
  assert.equal(interactions.length, 3);
  const firstRequest = JSON.parse(interactions[0].init.body);
  assert.ok(firstRequest.tools.some(tool => tool.name === "submit_gm_update_v4"));

  const forcedRequest = JSON.parse(interactions[1].init.body);
  assert.deepEqual(forcedRequest.tools.map(tool => tool.name), ["submit_gm_update_v4"]);
  assert.equal(forcedRequest.generation_config.tool_choice, "any");
  assert.equal(forcedRequest.tools.length, 1);
  assert.equal(forcedRequest.tools[0].name, "submit_gm_update_v4");
  assert.ok(forcedRequest.input.some(step =>
    step.type === "model_output" &&
    step.content?.some(part => part.text === narrative)
  ));
  assert.match(forcedRequest.input.at(-1).content[0].text, /ZORUNLU V4 KAYIT ADIMI/);

  const finalRequest = JSON.parse(interactions[2].init.body);
  assert.equal(finalRequest.generation_config.tool_choice, undefined);
  const writes = calls.filter(call => call.url.includes("/rpc/dnd_apply_gm_update_v4"));
  assert.equal(writes.length, 1, "the forced retry must still pass through the normal single V4 persistence path");
  const persisted = JSON.parse(writes[0].init.body).p_update;
  assert.equal(persisted.narrative, submission.narrative);
  assert.equal(persisted.narrative.endsWith(hook), true);
});


test("natural-language location entry automatically prepares the map before V4 persistence", async () => {
  const memory = {
    version: 1, revision: 3, last_checkpoint_turn: 0, last_checkpoint_revision: 0,
    checkpoint: null, campaign: "Razielin İntikamı", scene: "Külkapanı Hanı",
    game_time_seconds: 0, combat_clock_round: 0, npcs: [], quests: [], clues: [],
    decisions: [], open_threads: [], character_facts: [], combat: null,
  };
  const rpcReplies = {
    dnd_get_gm_memory_v1: {
      room_id: roomId, room_code: "TESTROOM", turn_no: 14, memory_revision: 3, gm_memory: memory,
    },
    dnd_get_gm_player_roster_v1: {
      room_id: roomId, players: [{ id: userId, display_name: "Test Player" }],
    },
    dnd_get_narrative_context_read_v1: { session: { active_hooks: [] } },
    s02_scene_gm_location_context_read_v1: {
      status: "no_scene", revision: 0, active_location: null, saved_locations: [],
    },
    s02_scene_gm_manifest_read_v1: { status: "ok", manifestVersion: 1, assets: [] },
    s02_scene_gm_transition_v1: {
      status: "saved", location_name: "Külkapanı Hanı",
      location_action: "created", revision: 1,
    },
    dnd_record_memory_shadow_v1: {
      saved: true, run_id: "40000000-0000-4000-8000-000000000001", status: "previewed",
    },
    dnd_apply_gm_update_v4: {
      ok: true, mechanical_status: "applied", narrative_status: "applied",
      narrative_digest: "c".repeat(32),
    },
    dnd_record_narrative_audit_event_v1: "50000000-0000-4000-8000-000000000001",
  };
  const hook = "Hancı tezgâhın ardında seni bekler; ona yaklaşarak konuşmayı sürdürebilirsin.";
  const submission = withSceneBridge({
    action_resolution: noRollResolution("Nero Külkapanı Hanı'nın kapısından içeri girer."),
    memory_patch: { set: {}, upsert: {}, remove: {} },
    journal_updates: [],
    inventory_ops: [],
    currency_ops: [],
  }, hook);
  submission.scene_bridge.location_transition = {
    location_key: "kulkapan-hani",
    location_name: "Külkapanı Hanı",
    scene_type: "han",
    object_queries: [],
  };
  const recoveredNarrative = "Külkapanı Hanı'nın salonunda ateş ağır ağır çıtırdar. Masalardan yükselen konuşmalar ve bardak sesleri ahşap kirişlerin altında birbirine karışır. Nero sessizce otururken hanın günlük telaşı sürer; tezgâhın arkasındaki hancı işine devam eder. Ortamda olağan dışı bir hareket ya da yeni bir olay yaşanmaz.";
  const { handler, calls } = setup({
    env: { GM_V4_WRITE_ENABLED: "true", SUPABASE_SERVICE_ROLE_KEY: "TEST_SERVICE_ROLE" },
    rpcReplies,
    interactionsReplies: [
      {
        status: "requires_action",
        steps: [{
          type: "function_call",
          id: "call-submit-without-narrative",
          name: "submit_gm_update_v4",
          arguments: submission,
          status: "waiting",
        }],
      },
      {
        status: "completed",
        steps: [{ type: "model_output", content: [{ type: "text", text: recoveredNarrative }] }],
        usage: { total_input_tokens: 50, total_output_tokens: 40, total_tokens: 90 },
      },
      {
        status: "completed",
        steps: [{ type: "model_output", content: [{ type: "text", text: "Sahne kaydedildi." }] }],
      },
    ],
  });

  const result = await handler(req({ body: {
    protocol: "GM_ORCHESTRATOR_V1", schema_version: 1,
    room_code: "TESTROOM", gm_key: gmKey, user_message: "Nero Külkapanı Hanı'nın kapısından içeri girer.",
  } }));
  const body = await result.json();

  assert.equal(result.status, 200);
  assert.equal(body.ok, true);
  const interactions = calls.filter(call => call.url.includes("/v1beta/interactions"));
  assert.equal(interactions.length, 3);
  const initialRequest = JSON.parse(interactions[0].init.body);
  assert.match(initialRequest.system_instruction, /Oyuncudan harita\/obje komutu isteme/);
  assert.match(initialRequest.system_instruction, /scene_bridge\.location_transition/);
  assert.match(initialRequest.input[0].content[0].text, /DOĞRULANMIŞ HARİTA KONUM DURUMU/);
  assert.match(initialRequest.input[0].content[0].text, /"status":"no_scene"/);
  const recoveryRequest = JSON.parse(interactions[1].init.body);
  assert.equal(recoveryRequest.tools, undefined);
  assert.match(recoveryRequest.system_instruction, /EKSİK ANLATI ALANINI ÜRET/);
  assert.equal(recoveryRequest.input[0].content[0].text.includes(hook), true);
  const sceneTransitionCall = calls.find(call => call.url.endsWith("/rpc/s02_scene_gm_transition_v1"));
  const v4WriteCall = calls.find(call => call.url.includes("/rpc/dnd_apply_gm_update_v4"));
  assert.ok(sceneTransitionCall, "natural entry into a new location must prepare the map without a technical player command");
  assert.ok(v4WriteCall);
  assert.ok(calls.indexOf(sceneTransitionCall) < calls.indexOf(v4WriteCall), "the Harita Motoru map must be persisted before the V4 narrative receipt");
  const sceneTransitionPayload = JSON.parse(sceneTransitionCall.init.body);
  assert.equal(sceneTransitionPayload.p_location_key, "kulkapan-hani");
  assert.equal(sceneTransitionPayload.p_location_name, "Külkapanı Hanı");
  assert.equal(sceneTransitionPayload.p_scene.type, "han");
  assert.deepEqual(body.scene_location_transition, {
    status: "saved",
    location_key: "kulkapan-hani",
    location_name: "Külkapanı Hanı",
    location_action: "created",
    revision: 1,
    object_count: 0,
  });

  const writes = calls.filter(call => call.url.includes("/rpc/dnd_apply_gm_update_v4"));
  assert.equal(writes.length, 1, "the recovered narrative must pass the normal single-write path");
  const persistedNarrative = JSON.parse(writes[0].init.body).p_update.narrative;
  assert.equal(persistedNarrative.endsWith(hook), true);
  assert.equal(persistedNarrative.split(hook).length - 1, 1);
});


test("a failed check in the active scene activates fail-forward guidance", () => {
  const bundle = {
    active_state: {
      scene: "Sisin içindeki tekinsiz boşluk - Dahaka'nın yansıması ile yüzleşme sonrası inceleme",
    },
    collections: {
      decisions: [
        { id: "roll-a", receipt_id: "a0000000-0000-4000-8000-000000000001", kind: "s02_roll_resolution", current_stage: "Sisin içindeki tekinsiz boşluk - İlk temas", success: false, turn_no: 19 },
      ],
    },
  };
  const result = buildSceneFailureProgressionDirective(bundle, [{
    receipt_id: "a0000000-0000-4000-8000-000000000002",
    request_kind: "check",
    result: { ability: "int", dc: 15, total: 4, success: false },
  }]);
  assert.equal(result.failed_count, 2);
  assert.equal(result.loop_break_mode, true);
  assert.match(result.instruction, /ÇIKMAZ KIRMA KİPİ ETKİN/);
  assert.match(result.instruction, /yeni zar İSTEME/);
  assert.match(result.instruction, /zar gerektirmeyen seçenek/);
  assert.match(result.instruction, /scene_bridge\.resolved_beat/);
});

test("successful and unrelated-scene checks do not inflate the active scene failure count", () => {
  const bundle = {
    scene: "Külkapanı Hanı - Kuzey kervanlarının izi",
    decisions: [
      { id: "roll-old", kind: "s02_roll_resolution", current_stage: "Sisin içindeki tekinsiz boşluk - Dahaka", success: false, turn_no: 19 },
      { id: "roll-success", kind: "s02_roll_resolution", current_stage: "Külkapanı Hanı - Kuzey kervanlarının izi", success: true, turn_no: 20 },
      { id: "roll-fail", kind: "s02_roll_resolution", current_stage: "Külkapanı Hanı - Kuzey kervanlarının izi", success: false, turn_no: 21 },
    ],
  };
  const result = buildSceneFailureProgressionDirective(bundle, []);
  assert.equal(result.failed_count, 1);
  assert.equal(result.loop_break_mode, false);
  assert.match(result.instruction, /BAŞARISIZLIK SONRASI İLERLEME KURALI/);
});

test("duplicate pending receipt already stored in decisions is counted once", () => {
  const receiptId = "a0000000-0000-4000-8000-000000000003";
  const bundle = {
    scene: "Sisin içindeki tekinsiz boşluk",
    decisions: [{
      id: "roll-a",
      receipt_id: receiptId,
      kind: "s02_roll_resolution",
      current_stage: "Sisin içindeki tekinsiz boşluk - Yansıma",
      success: false,
      turn_no: 22,
    }],
  };
  const result = buildSceneFailureProgressionDirective(bundle, [{
    receipt_id: receiptId,
    request_kind: "check",
    result: { ability: "cha", dc: 10, total: 6, success: false },
  }]);
  assert.equal(result.failed_count, 1);
});

test("latest S-02 receipt is injected as structured GM context for the narrator", async () => {
  const receiptId = "30000000-0000-4000-8000-000000000011";
  const roomIdForFixture = "10000000-0000-4000-8000-000000000001";
  const { handler, calls } = setup({
    rpcReplies: {
      dnd_get_gm_player_roster_v1: {
        room_id: roomIdForFixture,
        players: [{ id: userId, display_name: "Test Player" }],
      },
      dnd_get_gm_pending_roll_outcomes_v1: {
        room_id: roomIdForFixture,
        turn_no: 11,
        outcomes: [{
          receipt_id: receiptId,
          player_id: userId,
          turn_no: 11,
          request_kind: "check",
          gm_message_id: 486,
          marker_index: 0,
          result: {
            ability: "wis", skill: "insight", dc: 15,
            natural: 6, modifier: 0, total: 6, success: false,
            roll_message: "D20 [6] +0 = 6 · ZN 15 · BAŞARISIZ",
          },
          gm_prompt: "Dahaka'nın zihnindeki sis perdesini aşmaya çalış.",
        }],
      },
    },
    interactionsReplies: [{
      status: "completed",
      steps: [{ type: "model_output", content: [{ type: "text", text: "Raziel yürümeye devam eder; sisin içinde başka bir yön arar." }] }],
    }],
  });
  const result = await handler(req({ body: {
    protocol: "GM_ORCHESTRATOR_V1", schema_version: 1,
    room_code: "TESTROOM", gm_key: gmKey,
    user_message: "Yürümeye devam ettim.",
  } }));
  assert.equal(result.status, 200);
  const interactions = calls.filter((call) => call.url.includes("/v1beta/interactions"));
  assert.equal(interactions.length, 1);
  const firstPrompt = JSON.parse(interactions[0].init.body).input[0].content[0].text;
  assert.match(firstPrompt, /ÖNCEKİ S-02 ZAR SONUÇLARI/);
  assert.match(firstPrompt, new RegExp(receiptId));
  assert.match(firstPrompt, /"ability":"wis"/);
  assert.match(firstPrompt, /"success":false/);
  assert.match(firstPrompt, /"total":6/);
});


test("a pending S-02 check receipt suppresses a duplicate marker and becomes the authoritative receipt acknowledgement", () => {
  const receiptId = "30000000-0000-4000-8000-000000000021";
  const marker = "[[ZAR_ISTEGI:Bilgelik:İçgörü:15]]";
  const pending = [{
    receipt_id: receiptId,
    player_id: userId,
    turn_no: 11,
    request_kind: "check",
    result: {
      ability: "wis",
      skill: "insight",
      dc: 15,
      natural: 6,
      modifier: 0,
      total: 6,
      success: false,
    },
  }];
  const submission = {
    narrative: "Sis yeniden çöker. " + marker + "\n\nRaziel yoluna devam eder.",
    memory_patch: { set: {}, upsert: {}, remove: {} },
    action_resolution: [{
      player_id: userId,
      action_summary: "Aynı zihinsel sis engelini yeniden aşmaya çalışır.",
      result_kind: "ability_check",
      ability: "wis",
      skill: "insight",
      dc: 15,
      check_mode: "individual",
      marker,
      rationale: "Engel: sisle örülü aktif zihinsel bariyerin karmaşık yapısı; Başarısızlık bedeli: zihinsel sarsıntı ve ilerlemenin gecikmesi.",
    }],
    resolved_roll_receipt_ids: [],
    scene_bridge: {
      current_stage: "Dahaka'nın zihinsel sis perdesi",
      resolved_beat: "Önceki Bilgelik kontrolü başarısız oldu; sis dağılmadı.",
      transition: "await_roll",
      next_step: "Raziel sisin içinden başka bir yol arayabilir.",
      player_hook: "Raziel yoluna devam eder.",
      active_hook: "Sis perdesinin etkisi ve yeni yol arayışı izlenecek.",
      pending_markers: [marker],
      resolved_hooks: [],
    },
    journal_updates: [],
    inventory_ops: [],
    currency_ops: [],
  };

  const normalized = normalizePendingRollSubmission(submission, pending);
  assert.equal(normalized.action_resolution[0].result_kind, "no_roll");
  assert.equal(normalized.action_resolution[0].marker, "");
  assert.equal(normalized.action_resolution[0].ability, undefined);
  assert.equal(normalized.action_resolution[0].dc, undefined);
  assert.deepEqual(normalized.resolved_roll_receipt_ids, [receiptId]);
  assert.equal(normalized.narrative.includes(marker), false);
  assert.deepEqual(normalized.scene_bridge.pending_markers, []);
  assert.equal(normalized.scene_bridge.transition, "await_player");
  assert.match(normalized.scene_bridge.resolved_beat, /başarısız/);
  assert.doesNotMatch(normalized.narrative, /Resm[iî] zar sonucu|6\/15|D20\s*\[/iu);
  assert.doesNotMatch(normalized.scene_bridge.resolved_beat, /6\/15|DC\s*15/iu);
  assert.match(normalized.scene_bridge.resolved_beat, /başarısız/);
  assert.equal(normalized.narrative.trimEnd().endsWith(normalized.scene_bridge.player_hook), true);
});

test("normalizes story output to one player hook, removes official roll lines, and collapses duplicate paragraphs", () => {
  const hook = "Yansımanın tepkisizliği karşısında başka bir yol deneyecek misin?";
  const repeated = "Sis yoğunlaşıyor ve yansıma cevap vermiyor.";
  const submission = {
    narrative: [
      "Raziel elini ışığa uzatır.",
      repeated,
      repeated,
      "Resmî zar sonucu: 6/10; kontrol başarısız.",
      "Sisin içinde başka bir yöntem mi denersin?",
      hook,
    ].join("\n\n"),
    action_resolution: [],
    scene_bridge: { player_hook: hook },
  };

  const normalized = normalizePendingRollSubmission(submission, []);
  assert.equal(normalized.narrative.split(hook).length - 1, 1);
  assert.equal(normalized.narrative.split(repeated).length - 1, 1);
  assert.doesNotMatch(normalized.narrative, /Resm[iî] zar sonucu|6\/10/iu);
  assert.doesNotMatch(normalized.narrative, /başka bir yöntem mi denersin\?/iu);
  assert.equal(normalized.narrative.trimEnd().endsWith(hook), true);
});

test("a different DC is not rewritten as the already consumed S-02 check", () => {
  const receiptId = "30000000-0000-4000-8000-000000000022";
  const marker = "[[ZAR_ISTEGI:Bilgelik:15]]";
  const pending = [{
    receipt_id: receiptId,
    player_id: userId,
    result: { ability: "wis", dc: 15, total: 6, success: false },
  }];
  const submission = {
    narrative: "Yeni ve farklı bir eşik belirir. " + marker,
    action_resolution: [{
      player_id: userId,
      action_summary: "Yeni ve farklı bir tehlikeyi değerlendirir.",
      result_kind: "ability_check",
      ability: "wis",
      dc: 18,
      check_mode: "individual",
      marker,
      rationale: "Yeni tehlike farklı ve ayrı bir belirsizlik doğurur.",
    }],
    scene_bridge: { pending_markers: [marker], transition: "await_roll" },
  };
  const normalized = normalizePendingRollSubmission(submission, pending);
  assert.equal(normalized.action_resolution[0].result_kind, "ability_check");
  assert.equal(normalized.action_resolution[0].dc, 18);
  assert.equal(normalized.action_resolution[0].marker, marker);
  assert.deepEqual(normalized.scene_bridge.pending_markers, [marker]);
  assert.deepEqual(normalized.resolved_roll_receipt_ids, [receiptId]);
});

test("an empty authoritative pending-roll list clears stale model-proposed receipt acknowledgements", () => {
  const staleReceiptId = "30000000-0000-4000-8000-000000000031";
  const submission = {
    narrative: "Raziel karaltıyı yakından inceler.",
    action_resolution: noRollResolution("Karaltıyı yakından inceler."),
    resolved_roll_receipt_ids: [staleReceiptId],
    scene_bridge: { pending_markers: [], transition: "await_player" },
  };

  const normalized = normalizePendingRollSubmission(submission, []);

  assert.deepEqual(normalized.resolved_roll_receipt_ids, []);
  assert.deepEqual(submission.resolved_roll_receipt_ids, [staleReceiptId]);
});

test("null and blank D&D fields plus stale markers on no-roll actions are normalized, while real values stay invalid", () => {
  const actionText = "Raziel hana girer ve boş bir sandalyeye oturur.";
  const row = {
    ...noRollResolution(actionText)[0],
    marker: "[[ZAR_ISTEGI:" + userId + ":wis:10:kontrol]]",
    ability: null,
    skill: "   ",
    dc: "",
    target_actor_id: null,
    weapon_instance_id: "   ",
  };
  const [normalized] = normalizeNullableNoRollFields([row]);
  for (const field of ["ability", "skill", "dc", "target_actor_id", "weapon_instance_id"]) {
    assert.equal(normalized[field], undefined, field + " null/blank should be omitted for no_roll");
  }
  assert.equal(normalized.marker, "", "no_roll must never retain a stale or placeholder marker");
  assert.equal(
    validateDndActionResolutionContract(
      [normalized],
      actionText,
      { players: [{ id: userId }] },
      actionText,
    ),
    null,
  );

  const genuinelyInvalid = normalizeNullableNoRollFields([{ ...row, ability: "wis" }]);
  assert.equal(
    validateDndActionResolutionContract(
      genuinelyInvalid,
      actionText,
      { players: [{ id: userId }] },
      actionText,
    )?.code,
    "dnd_action_resolution_no_roll_invalid",
  );
});

test("canonicalizer fills an omitted rationale for no-roll actions before contract validation", () => {
  const rows = noRollResolution("Raziel hana girer ve boş bir sandalyeye oturur.");
  rows[0].rationale = "";
  const normalized = canonicalizeActionResolutionMarkers(
    "Raziel hana girer ve boş bir sandalyeye oturur.",
    rows,
  );
  assert.ok(normalized);
  assert.ok(normalized.action_resolution[0].rationale.length > 0);
  assert.ok(normalized.action_resolution[0].rationale.length <= 240);
  assert.equal(
    validateDndActionResolutionContract(
      normalized.action_resolution,
      normalized.narrative,
      { players: [{ id: userId }] },
      "Raziel hana girer ve boş bir sandalyeye oturur.",
    ),
    null,
  );
});

test("canonicalizer replaces an oversized rationale with a concise action-specific reason", () => {
  const rows = noRollResolution("Nero masadaki açık haritayı inceler.");
  rows[0].rationale = "Gerekçe ".repeat(80);
  const normalized = canonicalizeActionResolutionMarkers(
    "Nero masadaki açık haritayı inceler.",
    rows,
  );
  assert.ok(normalized);
  assert.ok(normalized.action_resolution[0].rationale.length > 0);
  assert.ok(normalized.action_resolution[0].rationale.length <= 240);
  assert.match(normalized.action_resolution[0].rationale, /zar gerekmez/);
});

test("canonicalizer repairs an omitted rationale for a real ability check before contract validation", () => {
  const userMessage = "Nero tuzaklı kasanın mekanizmasını çözmeye çalışıyor; başarısızlıkta alarm çalacak.";
  const rows = abilityCheckResolution({
    actionSummary: "Nero tuzaklı kasanın mekanizmasını çözmeye çalışır.",
    ability: "int",
    skill: "investigation",
    dc: 10,
    marker: "",
  });
  rows[0].rationale = null;
  const normalized = canonicalizeActionResolutionMarkers(userMessage, rows);
  assert.ok(normalized);
  assert.ok(normalized.action_resolution[0].rationale.length > 0);
  assert.ok(normalized.action_resolution[0].rationale.length <= 240);
  assert.equal(
    validateDndActionResolutionContract(
      normalized.action_resolution,
      normalized.narrative,
      { players: [{ id: userId }] },
      userMessage,
    )?.code,
    "dnd_action_resolution_failure_cost_required",
    "the fallback rationale must not invent a consequential failure cost that the action never supplied",
  );
});



test("directly addressed named scene entities receive NPC context even when campaign NPC memory is empty", async () => {
  const gateway = {
    ...fixtureGateway(),
    bundle: {
      active_state: {
        scene: "Dahaka'nın zihinsel alanında sis ağır ağır çekilir. Raziel'in çağrısı üzerine Dahaka'nın yansıması belirginleşir; bu kez onunla doğrudan konuşmak mümkündür.",
      },
      collections: {
        clues: [
          {
            id: "clue-dahaka-yansimasi",
            title: "Dahaka yansıması",
            info: "Sisin içindeki enerji yansıması Dahaka'ya ait bir zihinsel izdir.",
          },
          {
            id: "clue-ani-yorumu-dahaka",
            title: "Dahaka'nın arşivi",
            info: "Birleşen anı kırıntıları, Dahaka'nın zihninin saklanmış bir arşiv olduğunu gösterir.",
          },
        ],
      },
      narrative_context: {
        session: { q_streak: 0, stored_active_scene_npc_ids: ["npc:dahaka"] },
        npc_context: [],
      },
    },
  };
  assert.deepEqual(
    resolveDirectAddressedSceneNpcCandidates(
      "Dahaka ne yapıyor?",
      gateway.bundle,
      { players: [{ id: userId, display_name: "Raziel" }] },
      [{ npc_id: "npc:dahaka", name: "Dahaka", current_state: { in_scene: true } }],
    ),
    [],
    "asking about Dahaka must not be treated as speaking to him",
  );
  for (const message of ["Dahaka gelirse kapıyı açarım", "Dahaka yardım edebilir"]) {
    assert.deepEqual(
      resolveDirectAddressedSceneNpcCandidates(
        message,
        gateway.bundle,
        { players: [{ id: userId, display_name: "Raziel" }] },
        [{ npc_id: "npc:dahaka", name: "Dahaka", current_state: { in_scene: true } }],
      ),
      [],
      "incidental action words must not trigger a direct NPC reply: " + message,
    );
  }
  assert.equal(
    resolveDirectAddressedSceneNpcCandidates(
      "Dahaka, yardım et",
      gateway.bundle,
      { players: [{ id: userId, display_name: "Raziel" }] },
      [],
    ).length,
    1,
    "explicit vocative punctuation still starts dialogue",
  );
  for (const message of ["Dahaka yardım et", "Dahaka gel", "Dahaka cevap ver"]) {
    assert.equal(
      resolveDirectAddressedSceneNpcCandidates(
        message,
        gateway.bundle,
        { players: [{ id: userId, display_name: "Raziel" }] },
        [],
      ).length,
      1,
      "a natural unpunctuated Turkish imperative starts dialogue: " + message,
    );
  }
  assert.deepEqual(
    resolveDirectAddressedSceneNpcCandidates(
      "Dahaka cevap verir mi?",
      gateway.bundle,
      { players: [{ id: userId, display_name: "Raziel" }] },
      [{ npc_id: "npc:dahaka", name: "Dahaka", current_state: { in_scene: true } }],
    ),
    [],
    "asking whether Dahaka will answer is not addressing him",
  );
  const direct = resolveDirectAddressedSceneNpcCandidates(
    "Dahaka konuş benimle",
    gateway.bundle,
    { players: [{ id: userId, display_name: "Raziel" }] },
    [],
  );
  assert.equal(direct.length, 1);
  assert.equal(direct[0].npc_id, "npc:dahaka");
  assert.equal(direct[0].name, "Dahaka");
  assert.equal(direct[0].current_state.in_scene, false, "address resolution alone cannot assert physical presence");

  const plannerJson = JSON.stringify({
    npc_actions: [{ npc_id: "npc:dahaka", behavior: "signal_attention", manner: "urgent" }],
  });
  const narratorText = "Dahaka'nın sesi sisin içinden, bu kez açık ve buyurgan bir tonda yükselir: “Buradayım, Raziel. Beni sonunda doğrudan çağırdın. Söyle; neyi öğrenmek istiyorsun?” Yansımanın hatları ağır ağır belirginleşir; bu kez uğultu değil, sana yöneltilmiş canlı bir irade vardır.";
  const { handler, calls } = setup({
    gateway,
    interactionsReplies: [
      {
        status: "completed",
        steps: [{ type: "model_output", content: [{ type: "text", text: plannerJson }] }],
        usage: { total_input_tokens: 60, total_output_tokens: 18, total_tokens: 78 },
      },
      {
        status: "completed",
        steps: [{ type: "model_output", content: [{ type: "text", text: narratorText }] }],
        usage: { total_input_tokens: 140, total_output_tokens: 58, total_tokens: 198 },
      },
    ],
  });

  const result = await handler(req({
    body: {
      protocol: "GM_ORCHESTRATOR_V1",
      schema_version: 1,
      room_code: "TESTROOM",
      gm_key: gmKey,
      user_message: "Dahaka konuş benimle",
    },
  }));
  const body = await result.json();
  assert.equal(result.status, 200);
  assert.equal(body.ok, true);
  assert.match(body.text, /Buradayım, Raziel/);

  const interactions = calls.filter((call) => call.url.includes("/v1beta/interactions"));
  assert.equal(interactions.length, 2);
  const plannerRequest = JSON.parse(interactions[0].init.body);
  const plannerInput = JSON.stringify(plannerRequest.input);
  assert.match(plannerInput, /npc:dahaka/);
  assert.match(plannerInput, /doğrudan konuşmaya çağrıldı/);

  const narratorRequest = JSON.parse(interactions[1].init.body);
  assert.match(narratorRequest.system_instruction, /DOĞRUDAN ÇAĞRI VE KONUŞMA İSTEĞİ/);
  assert.match(narratorRequest.system_instruction, /NPC SAHNE ÜYELİĞİ/);
  assert.match(narratorRequest.system_instruction, /NPC sahneden ayrıldığında/);
  assert.match(narratorRequest.system_instruction, /tırnak içinde gerçek bir sözlü replik ilk cümlede veya hemen ardından/);
  assert.match(narratorRequest.system_instruction, /fiziksel olarak sahneye taşıma/);
  assert.match(narratorRequest.system_instruction, /iletişim kanalı/);
  const narratorInput = JSON.stringify(narratorRequest.input);
  assert.match(narratorInput, /DOĞRUDAN MUHATAP ALINAN NPC\/VARLIK/);
  assert.match(narratorInput, /in_scene/);
  assert.match(narratorInput, /fiziksel olarak sahneye taşıma/);
  assert.match(narratorInput, /Dahaka/);
  assert.match(narratorInput, /GM-ÖZEL NPC ROL YAPMA BAĞLAMI/);
  assert.match(narratorInput, /yalnızca yankı, titreşim veya belirsiz atmosferle yanıtı geçiştirme/);
});

test("NPCs derived only from clue mentions remain off-scene until scene evidence establishes presence", () => {
  const bundle = {
    active_state: { scene: "Külkapanı'nda yağmur dinmiş, yolcular hanın avlusunda toplanmıştı." },
    collections: {
      clues: [
        { id: "clue-dahaka-1", title: "Dahaka'nın eski arşivi", info: "Dahaka'nın zihninde saklanan ilk kayıt." },
        { id: "clue-dahaka-2", title: "Dahaka'nın mührü", info: "Dahaka'ya ait olduğu doğrulanan eski mühür." },
      ],
    },
  };
  const [candidate] = resolveDirectAddressedSceneNpcCandidates(
    "Dahaka konuş benimle",
    bundle,
    [],
    [],
  );
  assert.ok(candidate);
  assert.equal(candidate.npc_id, "npc:dahaka");
  assert.equal(candidate.current_state.in_scene, false);
});

test("direct scene NPC resolver ignores ordinary narration and verified player characters", () => {
  const bundle = {
    active_state: { scene: "Dahaka'nın zihinsel alanında Dahaka'nın yansıması Raziel'i bekler." },
    collections: { clues: [{ id: "clue-dahaka-echo", info: "Dahaka'ya ait zihinsel bir iz." }] },
  };
  assert.deepEqual(
    resolveDirectAddressedSceneNpcCandidates("Sislerin içinde ilerliyorum", bundle, [], []),
    [],
  );
  assert.deepEqual(
    resolveDirectAddressedSceneNpcCandidates(
      "Raziel, konuş benimle",
      bundle,
      { players: [{ id: userId, display_name: "Raziel" }] },
      [],
    ),
    [],
  );
});

test("GM macera bağlamı feature flag açıldığında doğrulanmış oda kimliğiyle alınır ve yalnızca GM istemine eklenir", async () => {
  const adventureContext = {
    protocol: "GM_ADVENTURE_GM_CONTEXT_V1",
    schema_version: 1,
    campaign: { campaign_id: "test-campaign", campaign_version: "1.0.0" },
    adventure: { package_id: "test-adventure", package_version: "1.0.0" },
    active_scene: {
      node_id: "node:market",
      node_title: "Pazar Yeri",
      description: "Raziel ve Nero tüccarla konuşuyor.",
      transitions: [],
    },
    references: [{
      ref_id: "secret:merchant-agenda",
      kind: "secret",
      name: "Tüccarın gizli gündemi",
      summary: "GM'nin bildiği gizli bilgi.",
      player_visibility: "gm_only",
    }],
  };
  const { handler, calls } = setup({
    env: {
      GM_ADVENTURE_CONTEXT_ENABLED: "true",
      GM_ADVENTURE_TRANSITION_COMMIT_ENABLED: "true",
    },
    adventureContext,
    interactionsReplies: [{
      status: "completed",
      steps: [{
        type: "model_output",
        content: [{ type: "text", text: "Raziel tezgâha yaklaştığında tüccar önce mallarını örtüp etrafına bakındı. Nero'nun yüzündeki gülümsemeyi fark edince sesini alçalttı. “Kuzey yoluyla ilgili sorularınız varsa, burada değil, arka depoda konuşalım.”" }],
      }],
      usage: { total_input_tokens: 120, total_output_tokens: 35, total_tokens: 155 },
    }],
  });

  const result = await handler(req());
  const body = await result.json();
  assert.equal(result.status, 200);
  assert.equal(body.ok, true);

  const adminCall = calls.find((item) => item.url.includes("/functions/v1/gm-adventure-admin"));
  assert.ok(adminCall);
  const adminBody = JSON.parse(adminCall.init.body);
  assert.equal(adminBody.protocol, "GM_ADVENTURE_ADMIN_V1");
  assert.equal(adminBody.action, "get_context");
  assert.equal(adminBody.room_code, "TESTROOM");
  assert.equal(adminBody.gm_key, gmKey);
  assert.equal(adminCall.init.headers.authorization, userJwt);

  const interaction = JSON.parse(calls.find((item) => item.url.includes("/v1beta/interactions")).init.body);
  const serialized = JSON.stringify(interaction);
  assert.ok(serialized.includes("GM_ADVENTURE_GM_CONTEXT_V1"));
  assert.ok(serialized.includes("node:market"));
  assert.ok(serialized.includes("secret:merchant-agenda"));
  assert.ok(serialized.includes("Geçişi anlatıda olmuş gibi kesinleştirme"));
  assert.equal(interaction.tools.some((tool) =>
    ["get_adventure_evidence_context", "propose_adventure_progress"].includes(tool.name)
  ), false, "unsigned GM requests must never receive adventure transition tools");
  assert.equal(serialized.includes("MACERA İLERLEME PROTOKOLÜ"), false);
  assert.equal(body.text.includes("Tüccarın gizli gündemi"), false);
});
