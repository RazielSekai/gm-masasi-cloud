import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

const html = await readFile(new URL("../../s02/GM_Masasi_A16_35_1_S02_V5_LIVE_STANDALONE.html", import.meta.url), "utf8");
const overlay = await readFile(new URL("../../s02/v5-encounter.js", import.meta.url), "utf8");
const deathPanel = (await readFile(new URL("../../death2014/html-integration.js", import.meta.url), "utf8")).trimEnd();
const hostedHtml = await readFile(new URL("../../docs/s02/GM_Masasi_A16_35_1_V5_Test.html", import.meta.url), "utf8");
const legacyUiAlias = await readFile(new URL("../../s02/GM_Masasi_A16_35_1_S02.html", import.meta.url), "utf8");
const docsLanding = await readFile(new URL("../../docs/index.html", import.meta.url), "utf8");
const s02Landing = await readFile(new URL("../../s02/index.html", import.meta.url), "utf8");
const sceneEngine = await readFile(new URL("../../gm_scene/gm_scene_engine.js", import.meta.url), "utf8");

test("Death Saves 2014 panel is embedded once in the canonical S-02 interface and legacy paths redirect to it", () => {
  assert.equal(html.split(deathPanel).length - 1, 1);
  const redirectTarget = /location\.replace\("https:\/\/cdn\.jsdelivr\.net\/gh\/RazielSekai\/gm-masasi-cloud@(?:a6614050e97ed73be9d5259aec93933c3eea5bb4|bcbf5a0a38133a6e12a1622d9d25c01404716759|a8a51f8d11993d8830b39e2d5600840b510e21cf|main)\/s02\/GM_Masasi_A16_35_1_S02_V5_LIVE_STANDALONE\.html"\+location\.search\+location\.hash\)/;
  for (const [label, alias] of [
    ["hosted V5 legacy path", hostedHtml],
    ["A16.35.1 legacy path", legacyUiAlias],
    ["docs landing page", docsLanding]
  ]) {
    assert.match(alias, redirectTarget, label);
  }
  assert.match(s02Landing, /location\.replace\('\/s02\/GM_Masasi_A16_35_1_S02_V5_LIVE_STANDALONE\.html'\+location\.search\+location\.hash\)/,
    "S-02 landing page must preserve invite query and fragment while opening the canonical UI");
  assert.match(html, /Ölüm kurtulmaları · 2014/);
  for (const marker of ["death2014_enroll", "death2014_gm_status", "death2014_gm_event",
    "death2014_turn_result", "s02_authorize", "s02_roll_v2"]) assert.ok(deathPanel.includes(marker), marker);
  assert.ok(deathPanel.includes('p_revision: current.revision'));
  assert.ok(deathPanel.includes('p_event: uuid()'));
});

test("The single canonical S-02 standalone UI routes character saves through the JWT-verified progression Edge Function", () => {
  assert.match(html, /supabase\.functions\.invoke\('gm-character-save'/);
  assert.doesNotMatch(html, /case ['"]dnd_save_character_v4['"]:\s*n=['"]s02_save['"]/);
});

test("Canonical A16.35.1 standalone interface embeds the V5 encounter control", () => {
  assert.equal((html.match(/GM Masası V5 standalone bundle: s02\/v5-encounter\.js/g) || []).length, 1);
  assert.match(html, /data-v5-encounter-title/);
  assert.match(html, /data-v5-advance-turn/);
  assert.match(html, /submitAdvanceTurn/);
  const bodyEnd = html.indexOf("\n</body>\n</html>");
  assert.ok(bodyEnd > 0);
  assert.ok(html.indexOf("GM Masası V5 standalone bundle: s02/v5-encounter.js") < bodyEnd);
});

test("V5 encounter control is embedded after the existing GM identity panel", () => {
  assert.match(overlay, /getElementById\("gmIdentityPanel"\)/);
  assert.match(overlay, /insertAdjacentElement\("afterend", panel\)/);
  assert.match(overlay, /gm_masasi_session_v1/);
  assert.match(overlay, /session\.gmKey/);
  assert.match(overlay, /gm_masasi_config_v1/);
});

test("V5 overlay shares the existing Supabase Auth client", () => {
  assert.ok(html.includes("window.__GM_MASASI_SUPABASE__ = supabase"));
  assert.ok(overlay.includes("window.__GM_MASASI_SUPABASE__"));
  assert.doesNotMatch(overlay, /authStorageKey/);
});

test("GM V5 panel advances the server-authoritative turn with a stable command", () => {
  assert.match(overlay, /data-v5-advance-turn/);
  assert.match(overlay, /submitAdvanceTurn/);
  assert.match(overlay, /callRuntime\(activeContext,operation,"advance_turn"\)/);
  assert.match(overlay, /command_type = "combat\.turn\.advance"/);
  assert.match(overlay, /expected_revisions = \{ combat: operation\.expected_revision \}/);
  assert.match(overlay, /advance-turn:/);
  assert.match(overlay, /Sıradaki Tura Geç/);
  assert.match(overlay, /await refreshActive\(\)/);
});

test("GM panel can query and render the server-side active encounter", () => {
  assert.match(overlay, /query_active_encounter/);
  assert.match(overlay, /Aktif karşılaşmayı yenile/);
  assert.match(overlay, /data-v5-encounter-title/);
  assert.match(overlay, /data-v5-encounter-roster/);
  assert.match(overlay, /renderEncounter\(/);
});

test("UI sends server-derived GM encounter command and never calls V4 write RPC", () => {
  assert.match(overlay, /GM_GAME_COMMAND_V1/);
  assert.match(overlay, /body\.command_type = "encounter\.create"/);
  assert.match(overlay, /body\.expected_revisions = \{ combat: null \}/);
  assert.match(overlay, /body\.payload = \{ npc_ids: \[\] \}/);
  assert.match(overlay, /functions\/v1\/gm-v5-runtime/);
  assert.doesNotMatch(overlay, /dnd_apply_gm_update_v4/);
  assert.doesNotMatch(overlay, /SUPABASE_SERVICE_ROLE_KEY/);
});

test("Active encounter refresh uses a separate signed read command", () => {
  assert.match(overlay, /callRuntime\(activeContext,queryOperation,"query_active_encounter"\)/);
  assert.match(overlay, /if \(action === "execute"\)/);
  assert.match(overlay, /renderEncounter\(activeEncounter,null,owner\.initiative_status,owner\.combat_state\)/);
  assert.match(overlay, /hasActiveEncounter/);
});

test("V5 combat UI reads owner combatant state and exposes only GM-authorized effect controls", () => {
  assert.match(overlay, /renderCombatState\(resolvedCombatState\)/);
  assert.match(overlay, /combat_state/);
  assert.match(overlay, /data-v5-combat-tools/);
  assert.match(overlay, /data-v5-combatant-list/);
  assert.match(overlay, /data-v5-effect-target/);
  assert.match(overlay, /data-v5-effect-type/);
  assert.match(overlay, /data-v5-effect-magical/);
  assert.match(overlay, /effect\.magical=effectMagical\.checked===true/);
  assert.match(overlay, /data-v5-apply-effect/);
  assert.match(overlay, /combat\.effect\.apply/);
  assert.match(overlay, /expected_revisions = \{ combat: operation\.expected_revision \}/);
  assert.match(overlay, /npcInitiativePendingKey\(activeContext\.roomCode\)\+"::combat-effect"/);
  assert.match(overlay, /S-02 saldırı\/hasar zarı yerine geçmez/);
});

test("UI persists the same operation and idempotency key while the result is pending", () => {
  assert.match(overlay, /gm_masasi_v5_pending_encounter_v1:/);
  assert.match(overlay, /idempotency_key:\s*"encounter:"/);
  assert.match(overlay, /Aynı karşılaşma işlemini sürdür/);
});

test("S-02 player UI renders retry-safe GM-marked weapon attack receipts", () => {
  assert.match(html, /SALDIRI_ISTEGI/);
  assert.match(html, /s02_roll_gm_weapon_attack_v2/);
  assert.match(html, /pendingStoryWeaponAttackRequests/);
  assert.match(html, /renderWeaponAttackRequestCard/);
  assert.match(html, /data-roll-weapon-attack/);
  assert.match(html, /rollWeaponAttackRequest/);
  assert.match(html, /combatApplyCommand/);
  assert.match(html, /action:'apply_attack_receipt'/);
  assert.match(html, /combat\.attack\.receipt\.apply/);
  assert.match(html, /data-apply-weapon-attack/);
  assert.match(html, /Hasarı V5’e Uygula/);
  assert.match(html, /Authorization:'Bearer '\+auth\.data\.session\.access_token/);
  assert.match(html, /receipt_id:current\.receipt_id/);
  assert.match(html, /expected_revisions:\{combat:Number\(attack\.encounter_revision\)\}/);
  assert.match(html, /damage_total/);
});

test("2014 Rogue can retain Sneak Attack and spend it on a later eligible hit", () => {
  const cardStart = html.indexOf("function renderWeaponAttackRequestCard");
  const cardEnd = html.indexOf("async function applyWeaponAttackReceipt", cardStart);
  const rollStart = html.indexOf("async function rollWeaponAttackRequest");
  const rollEnd = html.indexOf("function renderRollRequestCard", rollStart);
  assert.ok(cardStart >= 0 && cardEnd > cardStart);
  assert.ok(rollStart >= 0 && rollEnd > rollStart);
  const card = html.slice(cardStart, cardEnd);
  const roll = html.slice(rollStart, rollEnd);
  assert.match(card, /data-sneak-attack-choice checked/);
  assert.match(card, /Gizli Saldırıyı kullan \(uygunsa\)/);
  assert.match(card, /sneak_attack_deferred/);
  assert.match(roll, /s02_roll_gm_weapon_attack_v2/);
  assert.match(roll, /p_use_sneak_attack:useSneakAttack/);
  assert.match(html, /choice\?choice\.checked:true/);
});

test("UI makes NPC selection and turn-order application scope explicit", () => {
  assert.match(overlay, /GM'nin doğruladığı aktif sahne NPC listesinden karşılaşmaya katılır/);
  assert.match(overlay, /odadaki diğer NPC'ler otomatik eklenmez/);
  assert.match(overlay, /npcGateText/);
  assert.match(overlay, /GM kontrollü NPC inisiyatifi bekleniyor/);
  assert.match(overlay, /NPC'ler:/);
  assert.match(overlay, /CLIENT_NPC_SELECTION_NOT_ALLOWED/);
  assert.match(overlay, /initiative_status/);
  assert.match(overlay, /S-02 makbuzları doğrulandı/);
  assert.match(overlay, /İnisiyatif zarları bekleniyor/);
  assert.match(overlay, /Combat tur sırasına yazılmadı/);
  assert.match(overlay, /Beraberlik/);
  assert.match(overlay, /initiative\.order_preview/);
  assert.match(overlay, /players_choose_order/);
  assert.match(overlay, /Eşit oyuncular kendi aralarında sıra belirlemeli/);
  assert.match(overlay, /NPC inisiyatifinin yerine geçmez/);
  assert.match(overlay, /Birleşik sıra henüz Combat tur sırasına yazılmadı/);
});

test("GM can approve explicit A16.16 NPC stats and submit one signed initiative command", () => {
  assert.match(overlay, /data-v5-npc-profile-row/);
  for (const field of ["armorClass","hpCurrent","hpMaximum","speedWalk","str","dex","con","int","wis","cha"]) {
    assert.ok(overlay.includes(`"${field}"`), `Missing explicit NPC stat input: ${field}`);
  }
  assert.match(overlay, /data-v5-resolve-initiative/);
  assert.match(overlay, /addEventListener\("click",submitNpcInitiative\)/);
  assert.match(overlay, /callRuntime\(activeContext,operation,"resolve_initiative"\)/);
  assert.match(overlay, /npc_profiles:npcProfiles/);
  assert.match(overlay, /gm_masasi_v5_pending_npc_initiative_v1:/);
  assert.match(overlay, /S-02 NPC zarları/);
  assert.match(overlay, /Birleşik sıra atomik olarak kaydedildi/);
  assert.doesNotMatch(overlay, /Math\.random\s*\(/);
});

test("GM UI never fabricates missing NPC abilities and preserves unresolved ties", () => {
  assert.match(overlay, /Mevcut Can, Maksimum Can değerini aşamaz/);
  assert.match(overlay, /Aktif sahnedeki her NPC için ayrı savaş profili gerekli/);
  assert.match(overlay, /awaiting_tiebreak/);
  assert.match(overlay, /Sıra kaydedilmedi/);
});

function sourceBlock(source, startMarker, endMarker, label) {
  const start = source.indexOf(startMarker);
  const end = source.indexOf(endMarker, start + startMarker.length);
  assert.ok(start >= 0, `Missing ${label} start marker`);
  assert.ok(end > start, `Missing ${label} end marker`);
  return source.slice(start, end);
}

test("S-02 player chat stores one stable room/member-scoped operation for safe retries", () => {
  const pending = sourceBlock(
    html,
    "function getV5NarrativePending(content,source='chat')",
    "async function callV5NarrativeRuntime(pending)",
    "V5 narrative pending operation"
  );
  assert.match(html, /function v5NarrativePendingStorageKey\(\)/);
  assert.match(pending, /roomCode:String\(session\.code\)\.toUpperCase\(\)/);
  assert.match(pending, /memberId:String\(session\.memberId\)/);
  assert.match(pending, /requestId:crypto\.randomUUID\(\)/);
  assert.match(pending, /operationId:crypto\.randomUUID\(\)/);
  assert.match(pending, /pending\.content!==stableContent/);
  assert.match(pending, /Önce bekleyen anlatı işlemini aynı metinle tamamlamalısın/);
});

test("S-02 player calls narrative Runtime with its own JWT and no GM or invite secret", () => {
  const runtime = sourceBlock(
    html,
    "async function callV5NarrativeRuntime(pending)",
    "async function submitV5NarrativeChat(content)",
    "V5 narrative Runtime request"
  );
  assert.match(runtime, /supabase\.auth\.getSession\(\)/);
  assert.match(runtime, /Authorization:'Bearer '\+auth\.data\.session\.access_token/);
  assert.match(runtime, /action:'narrative\.turn'/);
  assert.match(runtime, /request_id:pending\.requestId/);
  assert.match(runtime, /operation_id:pending\.operationId/);
  assert.match(runtime, /idempotency_key:\x60narrative:/);
  assert.match(runtime, /room_auth:\{room_code:/);
  assert.doesNotMatch(runtime, /gm_key|gmKey|inviteKey|SUPABASE_SERVICE_ROLE_KEY/i);
});

test("S-02 chat receipt commits before Runtime narrative and clears only after commit", () => {
  const submit = sourceBlock(
    html,
    "async function submitV5NarrativeChat(content)",
    "// Exact legacy dnd_* functions intentionally retained",
    "V5 narrative chat submission"
  );
  const chatWrite = submit.indexOf("s02Call('s02_chat_v2'");
  const chatSaved = submit.indexOf("pending.chatSaved=true");
  const runtimeCall = submit.indexOf("callV5NarrativeRuntime(pending)");
  const clearPending = submit.indexOf("clearV5NarrativePending()");
  assert.ok(chatWrite >= 0 && chatSaved > chatWrite, "S-02 chat receipt must be saved first");
  assert.ok(runtimeCall > chatSaved, "Runtime must receive the already-receipted chat");
  assert.ok(clearPending > runtimeCall, "Pending operation must remain until Runtime commits");
  assert.match(submit, /p_request_id:pending\.requestId/);
  assert.match(submit, /p_content:pending\.content/);
  assert.match(submit, /if\(!pending\.chatSaved\)/);
});

test("A16.35.1 chat composer uses V5 narrative submission and preserves pending retry on failure", () => {
  const composer = sourceBlock(
    html,
    "async function submitChatMessage(e)",
    "async function submitAction(e)",
    "player chat composer"
  );
  assert.match(composer, /submitV5NarrativeChat\(content\)/);
  assert.doesNotMatch(composer, /rpc\(['"]dnd_submit_chat['"]/);
  assert.match(composer, /aynı işlem kimliğiyle devam edilecek/i);
  assert.match(html, /Önce bekleyen anlatı işlemini aynı metinle/);
});


test("Automatic GM turn enters V5 Runtime and keeps one V4 receipt identity across retries", () => {
  const runtime = sourceBlock(
    html,
    "async function callV5HostNarrativeRuntime(pending)",
    "// Exact legacy dnd_* functions intentionally retained",
    "V5 host narrative Runtime request"
  );
  assert.ok(runtime.includes("functions/v1/gm-v5-runtime"));
  assert.ok(runtime.includes("Authorization:'Bearer '+auth.data.session.access_token"));
  assert.ok(runtime.includes("action:'narrative.gm_turn'"));
  assert.ok(runtime.includes("command_type:'narrative.gm_turn'"));
  assert.ok(runtime.includes("idempotency_key:`narrative-gm:"));
  assert.ok(runtime.includes("room_auth:{room_code:roomCode,gm_key:String(session.gmKey)}"));
  assert.ok(runtime.includes("body.write_result.request_id!==pending.operationId"));
  assert.ok(!runtime.includes("SUPABASE_SERVICE_ROLE_KEY"));

  const automaticTurn = sourceBlock(
    html,
    "async function runGeminiAutoGMV1(forceRetry=false)",
    "function maybeRunGeminiAutoGMV1()",
    "automatic GM narrative turn"
  );
  assert.ok(automaticTurn.includes("previous?.request_id"));
  assert.ok(automaticTurn.includes("const operationId=requestId"));
  assert.ok(automaticTurn.includes("callV5HostNarrativeRuntime({requestId,operationId"));
  assert.ok(!automaticTurn.includes("supabase.functions.invoke('gm-orchestrator'"));
  assert.ok(automaticTurn.includes("status:'done'"));
  assert.ok(automaticTurn.includes("status:'failed'"));
});




test("S-02 GM ability checks use targeted, receipt-backed check requests", () => {
  const pending = sourceBlock(
    html,
    "function pendingStoryRollRequests()",
    "function storyRollRequestResultsStorageKey()",
    "pending player GM roll requests"
  );
  assert.ok(pending.includes("const markerIndex=index++"));
  assert.ok(pending.includes("targetPlayerId!==String(session?.memberId||'')"));
  assert.ok(pending.includes("roomPlayerCount!==1"));
  assert.ok(pending.includes("markerIndex,ability:"));

  const roll = sourceBlock(
    html,
    "async function s02Ability(ability,request=null)",
    "function s02Show(value)",
    "S-02 GM-authorized ability check"
  );
  assert.ok(roll.includes("s02Call('s02_roll_gm_request'"));
  assert.ok(roll.includes("p_request_kind:'check'"));
  assert.ok(roll.includes("p_marker_index:request.markerIndex"));
  assert.ok(!roll.includes("dnd_roll_dice"));
});


test("V5 Sahne tab uses the canonical deterministic engine inside A16.35.1", () => {
  assert.equal((html.match(/GM Masası V5 standalone bundle: gm_scene\/gm_scene_engine\.js/g) || []).length, 1);
  assert.match(html, /data-tab="scene"/);
  assert.match(html, /renderV5ScenePage\(room,players\)/);
  assert.match(html, /Ortak Sahne Haritası/);
  assert.match(html, /window\.GMSceneEngine\.generateScene/);
  assert.match(html, /engine\.renderToString/);
  assert.match(html, /window\.GMSceneEngine\.addEntity/);
  assert.match(html, /window\.GMSceneEngine\.moveEntity/);
  assert.match(html, /window\.GMSceneEngine\.removeEntity/);
});

test("D&D 5e 2014 cover is GM-authored, visible on the standalone map and server-resolved", () => {
  assert.match(html, /data-v5-scene-cover-add/);
  assert.match(html, /data-v5-scene-cover-remove/);
  assert.match(html, /Siper çizgilerini yalnızca Oyun Yöneticisi ekler/);
  assert.match(html, /saldırganın olası köşelerinden ve hedefin kapladığı karelerden dört köşe ışınlarını denetler/);
  assert.match(html, /farklı siper engelleri üst üste eklenmez/);
  assert.match(html, /combat-cover-segments/);
  assert.match(sceneEngine, /validateCoverSegments2014/);
  assert.match(sceneEngine, /data-cover-level/);
  assert.match(sceneEngine, /three_quarters/);
});

test("D&D 5e 2014 cover editor validates GM-entered map segments before save", () => {
  assert.match(html, /v5SceneCoverX1/);
  assert.match(html, /v5SceneCoverY1/);
  assert.match(html, /v5SceneCoverX2/);
  assert.match(html, /v5SceneCoverY2/);
  assert.match(html, /Bir sahnede en fazla 200 siper çizgisi/);
  assert.match(html, /Siper çizgisi harita sınırlarında/);
});

test("V5 Sahne persistence uses S-02 membership, GM key and optimistic revisions", () => {
  assert.match(html, /s02_scene_read_v1/);
  assert.match(html, /s02_scene_read_gm_v1/);
  assert.match(html, /gmSceneAccess\?'s02_scene_read_gm_v1':'s02_scene_read_v1'/);
  assert.match(html, /sceneReadArgs\.p_gm_key=session\.gmKey/);
  assert.match(html, /s02_scene_save_v1/);
  assert.match(html, /p_gm_key:session\.gmKey/);
  assert.match(html, /p_expected_revision:v5SceneState\.revision/);
  assert.match(html, /p_request_id:v5SceneState\.requestId/);
  assert.match(html, /status==='conflict'/);
  assert.match(html, /Kaydedilmemiş sahne değişiklikleri var/);
  assert.doesNotMatch(html, /SUPABASE_SERVICE_ROLE_KEY/);
});

test("V5 Sahne varlıkları aktif karşılaşma savaşçılarına GM tarafından bağlanır", () => {
  assert.match(html, /s02_scene_actor_roster_v1/);
  assert.match(html, /data-v5-scene-actor/);
  assert.match(html, /window\.GMSceneEngine\.bindEntity/);
  assert.match(html, /p_gm_key:session\.gmKey/);
  assert.match(sceneEngine, /combatEncounterId/);
  assert.match(sceneEngine, /function bindEntity\(/);
  assert.match(html, /Bir savaşçıyı yalnızca bir harita varlığına bağlayabilirsin/);
});
test("S-02 exposes a distinct off-hand bonus attack only for eligible two-weapon loadouts", () => {
  assert.match(html, /inventoryTwoWeaponEligible\(c,state\)/);
  assert.match(html, /data-offhand-attack/);
  assert.match(html, /data-turn-resource="bonus"/);
  assert.match(html, /queueOffhandWeaponAttack/);
  assert.match(html, /BONUS EYLEMİ — İKİ SİLAHLA DÖVÜŞ/);
});

test("2014 Extra Attack UI consumes the server-authoritative progression projection", () => {
  const attacks = sourceBlock(
    html,
    "function attacksPerAttackAction(c){",
    "function activeClassActions(c)",
    "2014 Extra Attack progression"
  );
  assert.ok(attacks.includes("c?.classProgressionV1?.combatRules?.extraAttackCount"));
  assert.match(attacks, /projected<=4/);
  assert.match(attacks, /return projected/);
});

test("2014 HP normalization clamps to the new maximum without healing on level-up", () => {
  const normalize = sourceBlock(
    html,
    "function normalizeCharacterRaw(input={})",
    "function normalizeCharacter(input={})",
    "2014 current HP projection"
  );
  assert.match(normalize, /const hp=clamp\(hpValue,0,maxHp\)/);
  assert.doesNotMatch(normalize, /hpValue=Number\(c\.hp\)\+\(maxHp-Number\(c\.maxHp\)\)/);
});

test("2014 short/long rest UI selects typed Hit Dice pools and never rolls or writes HP locally", () => {
  const rest = sourceBlock(
    html,
    "async function performSpellRest(kind,requestId)",
    "async function endSpellConcentration()",
    "server-authoritative typed Hit Die rest UI"
  );
  assert.match(rest, /hitDicePool/);
  assert.match(rest, /hitDiceToSpend/);
  assert.match(rest, /hitDiceToRecover/);
  assert.ok(rest.includes("/^d(6|8|10|12)$/"));
  assert.match(rest, /spentHitDice/);
  assert.doesNotMatch(rest, /hitDiceCount/);
  assert.doesNotMatch(rest, /dnd_roll_dice/);
  assert.doesNotMatch(rest, /restHp/);
  assert.doesNotMatch(rest, /hp:kind==='long'/);
  assert.doesNotMatch(rest, /inventoryState[.]hitDiceSpent\\s*=/);
  assert.doesNotMatch(rest, /lastLongRestAt/);
  assert.match(rest, /restDicePayload/);
  assert.doesNotMatch(rest, /restLog:/);
  assert.ok(rest.includes("id:`rest:${kind}:${requestId}`"));

  const inventory = sourceBlock(
    html,
    "function inventoryStateNormalize(raw)",
    "function inventoryDefinition(instance)",
    "Hit Die balance compatibility"
  );
  assert.match(inventory, /rawHitDiceSpent/);
  assert.ok(inventory.includes("inventoryCloneData(rawHitDiceSpent)"));
  assert.match(inventory, /hitDiceSpent,weaponMode/);
});

test("Rest commit errors propagate and retries reuse the same server rest request", () => {
  const submit = sourceBlock(
    html,
    "async function submitPartyRestEvent(event)",
    "async function requestPartyRest(kind)",
    "party rest server commit"
  );
  assert.match(submit, /s02_apply_class_feature_rest_v1/);
  assert.match(submit, /throw error/);
  assert.match(submit, /\['committed','duplicate'\]/);

  const rest = sourceBlock(
    html,
    "async function performSpellRest(kind,requestId)",
    "async function endSpellConcentration()",
    "party rest retry"
  );
  assert.match(rest, /partyRequest\.applied\.includes\(memberId\)/);
  assert.match(rest, /p_request_id:requestId/);
  assert.doesNotMatch(rest, /priorRest/);
  assert.doesNotMatch(rest, /lastLongRestAt/);
});


test("GM UI exposes server-owned opportunity attack decisions while movement is paused", () => {
  assert.match(overlay, /data-v5-opportunity-attacks/);
  assert.match(overlay, /data-v5-opportunity-list/);
  assert.match(overlay, /Bekleyen Fırsat Saldırıları/);
  assert.match(overlay, /Saldır/);
  assert.match(overlay, /Pas Geç/);
  assert.match(overlay, /query_opportunity_attacks/);
  assert.match(overlay, /resolve_opportunity_attack/);
  assert.match(overlay, /combat\.opportunity_attacks\.query/);
  assert.match(overlay, /combat\.opportunity_attack\.resolve/);
  assert.match(overlay, /expected_revisions = \{ combat: operation\.expected_revision \}/);
  assert.match(overlay, /opportunity-attack:/);
  assert.match(overlay, /Fırsat saldırısı kararı bekleniyor/);
  assert.match(overlay, /Hareket, güvenli karede bekliyor/);
});

test("Kanguen Alevtopu remains in the local offline catalogue with 2014 spell access", () => {
  assert.match(html, /id:'fireball',name:'Alevtopu',level:3/);
  assert.match(html, /classes:\['Sorcerer','Wizard'\]/);
  assert.match(html, /className:'Cleric',id:'light'/);
  assert.match(html, /className:'Warlock',id:'fiend'/);
  assert.match(html, /range:'150 fit'/);
  assert.match(html, /20 fitlik yarıçaptaki tüm varlıklar Çeviklik kurtulma zarı atar/);
  assert.match(html, /damage:'8d6 ateş'/);
  assert.match(html, /Bu büyüyü 4\. seviye ve üzeri bir büyü yuvası harcayarak kullandığında/);
});

test("2014 Monk Diamond Soul is shown only after a failed saving throw and calls the authenticated S-02 reroll receipt", () => {
  assert.match(html, /if\(cls==='Monk'&&Number\(character\?\.level\|\|0\)>=14\)return true/);
  assert.match(html, /data-diamond-soul-reroll/);
  assert.match(html, /s02_monk_diamond_soul_reroll_v1/);
  assert.match(html, /p_s02_receipt_id:receiptId/);
  assert.match(html, /diamondSoulUsed:true/);
  assert.match(html, /Elmas Ruh · 1 Ki ile yeniden at/);
  assert.match(html, /receipt_id:result\.receipt_id\|\|null/);
});


test("D&D 5e 2014 Bardic Inspiration and College of Lore actions are connected to S-02 receipts", () => {
  for (const [handler, rpc] of [
    ["useBardicInspiration", "s02_bardic_inspiration_grant_v1"],
    ["useBardCountercharm", "s02_bard_countercharm_v1"],
    ["useBardCuttingWords", "s02_bard_cutting_words_v1"],
    ["useBardPeerlessSkill", "s02_bard_peerless_skill_v1"],
  ]) {
    assert.match(html, new RegExp("function " + handler + "\\("));
    assert.ok(html.includes("'" + rpc + "'"), rpc);
  }
  assert.match(html, /data-class-feature="bardic_inspiration"/);
  assert.match(html, /data-class-feature="bard_countercharm"/);
  assert.match(html, /data-class-feature="bard_cutting_words"/);
  assert.match(html, /data-class-feature="bard_peerless_skill"/);
  assert.match(html, /data-bardic-target/);
  assert.match(html, /s02_bard_pending_rolls_v1/);
  assert.match(html, /bardFeatureRequestId/);
  assert.match(html, /bardFeatureSaveRequest/);
  assert.doesNotMatch(html, /plannedClassFeatureButton\('Ozan Esini'/);
  assert.doesNotMatch(html, /plannedClassFeatureButton\('Keskin Sözler'/);
  assert.doesNotMatch(html, /plannedClassFeatureButton\('Karşı Ezgi'/);
});

test("Bard resource panel displays GM-approved, server-maintained Inspiration uses", () => {
  const start = html.indexOf("if(c?.class==='Bard')");
  const end = html.indexOf("return '';", start);
  assert.ok(start >= 0 && end > start);
  const panel = html.slice(start, end);
  assert.match(panel, /state\.current/);
  assert.match(panel, /classResourcePipsHtml\(current,maximum\)/);
  assert.match(panel, /Kalan/);
  assert.doesNotMatch(panel, /sayaç entegrasyonu bekliyor/);
  assert.doesNotMatch(panel, /classResourcePipsHtml\(0,maximum\)/);
});

test("College of Lore level 14 exposes Peerless Skill only for Bard ability checks", () => {
  assert.match(html, /lv>=14&&c\.subclass==='lore'\)add\('peerless_skill'/);
  const peerless = html.slice(html.indexOf("async function useBardPeerlessSkill"), html.indexOf("let fighterActionSurgeRequestInFlight"));
  assert.match(peerless, /value\.kind==='kontrol'/);
  assert.match(peerless, /s02_bard_peerless_skill_v1/);
  assert.match(peerless, /roll_receipt_id/);
});


test("College of Valor recipient can spend Combat Inspiration before Combat Owner applies weapon damage", () => {
  assert.match(html, /function offerValorCombatInspirationForDamage\(/);
  assert.match(html, /s02_bard_combat_inspiration_available_v1/);
  assert.match(html, /s02_bard_combat_inspiration_v1/);
  assert.match(html, /p_use_kind:'weapon_damage'/);
  const rollStart = html.indexOf("async function rollWeaponAttackRequest");
  const rollEnd = html.indexOf("function renderRollRequestCard", rollStart);
  const roll = html.slice(rollStart, rollEnd);
  assert.ok(roll.indexOf("offerValorCombatInspirationForDamage(request,stored)") <
    roll.indexOf("applyWeaponAttackReceipt(request,stored)"),
    "Combat Inspiration must be committed before the attack receipt is applied to HP");
  assert.match(html, /valor_combat_inspiration_bonus/);
  assert.match(html, /valorCombatInspirationChoice='declined'/);
});


test("Bardic Inspiration is usable by any recipient on pending ability, save, or attack rolls", () => {
  assert.match(html, /function useBardicInspirationSpend\(button\)/);
  assert.match(html, /s02_bardic_inspiration_available_v1/);
  assert.match(html, /s02_bardic_inspiration_spend_v1/);
  assert.match(html, /offerBardicInspirationForAbility\(request,data\)/);
  assert.match(html, /offerBardicInspirationForAttack\(request,stored\)/);
  assert.match(html, /p_roll_receipt_id:String\(stored.receipt_id\)/);
  assert.match(html, /roll_result/);
  assert.match(html, /data-class-feature="bardic_inspiration_spend"/);
  assert.match(html, /add\('spend_bardic_inspiration'/);
});

test("Valor Combat Inspiration defensive use is recipient-scoped and updates pending AC receipts", () => {
  assert.match(html, /function useValorCombatInspirationDefense\(button\)/);
  assert.match(html, /s02_bard_valor_incoming_attacks_v1/);
  assert.match(html, /p_use_kind:'armor_class'/);
  assert.match(html, /data-class-feature="valor_combat_inspiration_defense"/);
  assert.match(html, /add\('valor_combat_inspiration_defense'/);
});
