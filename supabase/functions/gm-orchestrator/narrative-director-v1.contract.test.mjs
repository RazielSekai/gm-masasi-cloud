import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { fileURLToPath } from "node:url";
import path from "node:path";

const here = path.dirname(fileURLToPath(import.meta.url));
const source = await readFile(path.join(here, "handler.ts"), "utf8");

test("Oyuncu anlatıcısı tur özeti değil, mevcut hamlenin sahnesini üretmeye yönlendirilir", () => {
  assert.match(source, /const PLAYER_NARRATION_INSTRUCTION = `OYUN İÇİ SAHNE ANLATICISI/);
  assert.match(source, /bir olay özeti, tur raporu veya karakter tanıtım özeti değil/);
  assert.match(source, /Karakter geçmişi, önceki tur anlatısı veya arka plan bilgisi mevcut eylem değildir/);
  assert.match(source, /Farklı yerlerdeki karakterleri birleştirme/);
  assert.match(source, /Küçük ve sıradan eylemleri de yaşat/);
  assert.match(source, /NPC'Yİ GÖZDE CANLANDIR \(ZORUNLU\)/);
  assert.match(source, /ırkını açıkça belirt/);
  assert.match(source, /en az 2–3 somut, görülebilir ayrıntı/);
  assert.match(source, /NPC'LERİ GERÇEKTEN OYNAT/);
  assert.match(source, /Sunucu davranış cue'ları yönlendiricidir/);
  assert.match(source, /NPC'nin kişiliği ve hedefleri gerektiriyorsa farklı tepki, replik veya eylem üretmesine engel olmaz/);
  assert.match(source, /ilk cümlede veya hemen ardından yer almalıdır/);
  assert.match(source, /Hazır seçenek menüsü dayatma/);
  assert.match(source, /sahnede gerçekten birden fazla yol varsa bunları doğal biçimde belirt/);
  assert.match(source, /memory_patch\.upsert\.npcs/);
  assert.match(source, /NPC'Yİ GÖZDE CANLANDIR \(ZORUNLU\)/);
  assert.match(source, /NPC'LERİ GERÇEKTEN OYNAT/);
  assert.match(source, /doğrulanmış NPC kaydındaki/);
  assert.match(source, /KISA VE OYNANABİLİR TUR/);
  assert.match(source, /DOĞRUDAN HAMLEYE YANIT/);
  assert.match(source, /META SORU \/ OYUNCUYA YOL GÖSTERME/);
  assert.match(source, /BAŞARILI BİLGİ\/KEŞİF KONTROLÜ/);
  assert.match(source, /muhatap NPC kaydında bulunmasa da konuşan bir irade\/varlık olarak değerlendir/);
  assert.match(source, /OYUN MEKANİĞİNİ ANLATIDAN UZAK TUT/);
  assert.match(source, /KANITSIZ GİZEM\/GEÇİT ÜRETME/);
  assert.match(source, /SOMUT VE OYNANABİLİR DEVAM/);
  assert.doesNotMatch(source, /NARRATIVE_DIRECTOR_V1_INSTRUCTION|ANLATI YÖNETMENİ V1|450–900 Türkçe karakter|mutlak üst sınır/);
  assert.match(source, /const PLAYER_NARRATOR_SYSTEM_INSTRUCTION = `\$\{SYSTEM_INSTRUCTION\}[\s\S]*?\$\{PLAYER_NARRATION_INSTRUCTION\}[\s\S]*?\$\{DND_5E_ROLL_REQUEST_INSTRUCTION\}[\s\S]*?\$\{DND_PLAY_LOOP_INSTRUCTION\}`;/);
  assert.match(source, /const DND_PLAY_LOOP_INSTRUCTION = `D&D 5E 2014 — EYLEM ÇÖZÜMLEME VE SAHNE KÖPRÜSÜ/);
  assert.match(source, /dc alanı ZORUNLUDUR ve JSON içinde sayısal tam sayı olmalıdır/);
  assert.match(source, /JSON sayısı olarak 1–30 arasında tam sayı gönder/);
  assert.match(source, /HER OYUNCU EYLEMİNİ action_resolution İLE KAYDA GEÇİR/);
  assert.match(source, /KONTROLÜN BEKLEME NOKTASI/);
  assert.match(source, /SONUÇTAN SONRA SAHNE KÖPRÜSÜ/);
  assert.match(source, /ZORUNLU YAPISAL SAHNE KÖPRÜSÜ/);
  assert.match(source, /scene_bridge\.player_hook/);
  assert.match(source, /active_hook.*NE V2 active_hooks/);
  assert.match(source, /callInteraction\(model, geminiKey, history, \{\s*tools: activeTools,\s*systemInstruction: PLAYER_NARRATOR_SYSTEM_INSTRUCTION,/);
});

test("GM anlatıcısı doğrulanmış S-02 silah saldırısı işaretini kullanır, saldırı sonucu uydurmaz", () => {
  assert.match(source, /const DND_5E_ROLL_REQUEST_INSTRUCTION/);
  assert.match(source, /SALDIRI_ISTEGI:OYUNCU_UUID:HEDEF_AKTOR_ID:SILAH_INSTANCE_ID/);
  assert.match(source, /kuşanılmış silah instanceId/i);
  assert.match(source, /S-02 makbuzu/);
  assert.match(source, /Combat Owner'ın HP uygulaması doğrulanmadan/);
  assert.match(source, /advantage veya disadvantage/);
});

test("GM-özel NPC planlayıcısı ayrı system instruction kullanmaya devam eder", () => {
  const start = source.indexOf("const PRIVATE_NPC_PLANNER_INSTRUCTION = `");
  assert.notEqual(start, -1, "private planner instruction missing");
  const end = source.indexOf("`;", start);
  assert.ok(end > start, "private planner instruction terminator missing");
  const plannerPrompt = source.slice(start, end + 2);
  assert.doesNotMatch(plannerPrompt, /OYUN İÇİ SAHNE ANLATICISI/);
  assert.match(source, /systemInstruction:\s*PRIVATE_NPC_PLANNER_INSTRUCTION/);
});

test("GM-özel NPC bağlamı ana anlatıcı paketinden ayrıdır ve cue doğrulaması allowlist kullanır", () => {
  assert.match(source, /function stripPrivateNarrativeContext\(bundle: unknown\)/);
  assert.match(source, /delete playerFacing\.narrative_context/);
  assert.match(source, /bundle:\s*stripPrivateNarrativeContext\(rawBundle\)/);
  assert.match(source, /privateNarrativeContext:\s*isRecord\(rawBundle\)\s*\?\s*rawBundle\.narrative_context\s*:\s*undefined/);
  assert.match(source, /function validatePrivateNpcPlan\(value: unknown/);
  assert.match(source, /Object\.keys\(action\)\.length !== 3/);
  assert.match(source, /Object\.hasOwn\(NPC_BEHAVIOR_TEXT, behavior\)/);
  assert.match(source, /Object\.hasOwn\(NPC_MANNER_TEXT, manner\)/);
});

test("V4 submit sözleşmesi ve tur başına tek yazma koruması korunur", () => {
  assert.match(source, /import \{ applyGmUpdateV4, readGmInventoryDeltaV4, V4_SUBMIT_TOOL, validateSceneBridgeContract \} from "\.\/v4-adapter\.mjs"/);
  assert.match(source, /readGmInventoryDeltaV4\(\{/);
  assert.match(source, /ENVANTER OLAY BATCH/);
  assert.match(source, /inventoryBatch,/);
  assert.match(source, /GM_V4_WRITE_ENABLED/);
  assert.match(source, /const narrativeTools = parsed\.runtimeBridge[\s\S]*?FUNCTION_DECLARATIONS\.filter\(\(tool\) => tool\.name !== "start_v5_encounter"\)/);
  assert.match(source, /function narrativeSubmitTool\(userMessage: string\)/);
  assert.match(source, /narrative: \{ \.\.\.narrative, minLength: minimum, maxLength: narrativeMaxOutputCharacters\(userMessage\) \}/);
  assert.ok(source.includes("const activeTools = forceV4Submit"), "forced submit tool branch must exist");
  assert.ok(source.includes(": v4WriteEnabled ? [...narrativeTools, narrativeSubmitTool(parsed.user_message)] : narrativeTools;"), "normal GM tool list remains intact");
  assert.match(source, /v4WriteAttempted\s*\|\|\s*calls\.length\s*!==\s*1/);
  assert.match(source, /applyGmUpdateV4\(call\.arguments/);
  assert.match(source, /narrative_scene_quality_rejected/);
  assert.match(source, /NARRATIVE_MAX_OUTPUT_CHARS = 1_400/);
  assert.doesNotMatch(source, /NARRATIVE_MAX_MULTI_CHARACTER_OUTPUT_CHARS|mentionsMultipleCharacters/);
  assert.match(source, /narrative_mechanics_language_leak/);
  assert.match(source, /narrative_player_question_in_body/);
  assert.match(source, /function narrativeMaxOutputCharacters\(_userMessage\?: unknown\)/);
  assert.match(source, /return NARRATIVE_MAX_OUTPUT_CHARS/);
  assert.match(source, /memory_patch\.upsert\.quests/);
  assert.match(source, /journal_updates/);
  assert.match(source, /item_added\/item_removed.*ASLA yeniden oynatma/);
});


test("substantive narration is checked before persistence and can be regenerated", () => {
  assert.match(source, /NARRATIVE_QUALITY_INPUT_CHARS = 70/);
  assert.match(source, /NARRATIVE_QUALITY_MIN_OUTPUT_CHARS = 180/);
  assert.match(source, /function narrativeNeedsExpansion\(userMessage: string, narrative: unknown\)/);
  const guard = source.indexOf("narrativeNeedsExpansion(parsed.user_message, call.arguments?.narrative)");
  const write = source.indexOf("v4WriteAttempted = true;", guard);
  assert.ok(guard >= 0 && write > guard, "quality gate must run before the durable write");
  assert.match(source, /narrative_scene_too_thin/);
  assert.match(source, /narrative_scene_quality_rejected/);
});

test("whole-narrative and player-facing style guards run before V4 persistence", () => {
  const mechanics = source.lastIndexOf("} else if (validateNarrativePlayerFacingContract(call.arguments?.narrative))");
  const question = source.lastIndexOf("} else if (validateNarrativeQuestionLoop(");
  const write = source.indexOf("v4WriteAttempted = true;", question);
  assert.ok(mechanics >= 0 && question > mechanics && write > question,
    "mechanics-language and whole-narrative question contracts must run before the durable write");
  assert.match(source, /narrativePresentationRetryCount/);
  assert.match(source, /narrative_mechanics_language_leak/);
  assert.match(source, /narrative_question_loop_active/);
  assert.match(source, /narrative_player_question_in_body/);
});

test("zar ve savaş işaretleri genişletme sırasında sunucu tarafından aynen korunur", () => {
  assert.match(source, /function preserveMechanicMarkers\(\s*sourceNarrative: unknown,\s*expandedNarrative: string,\s*sourcePlayerHook\?: unknown/);
  assert.match(source, /ZAR_ISTEGI\|SALDIRI_ISTEGI\|INISIYATIF_ISTEGI/);
  assert.match(source, /preserveMechanicMarkers\(sourceNarrative, expandedNarrative, call\.arguments\?\.scene_bridge\?\.player_hook\)/);
});

test("her oyuncu eylemi tüm D&D 5e 2014 zar türleriyle sınıflandırılır", () => {
  assert.match(source, /function validateDndActionResolutionContract/);
  assert.match(source, /DND_2014_SKILL_ABILITY/);
  for (const skill of [
    "acrobatics", "animal_handling", "arcana", "athletics", "deception", "history",
    "insight", "intimidation", "investigation", "medicine", "nature", "perception",
    "performance", "persuasion", "religion", "sleight_of_hand", "stealth", "survival",
  ]) assert.match(source, new RegExp(skill));
  assert.match(source, /kind === "ability_check"/);
  assert.match(source, /kind === "saving_throw"/);
  assert.match(source, /SALDIRI_ISTEGI/);
  assert.match(source, /INISIYATIF_ISTEGI/);
  assert.match(source, /no_roll/);
  const gate = source.indexOf("actionResolutionIssue = validateDndActionResolutionContract(");
  const write = source.indexOf("v4WriteAttempted = true;", gate);
  assert.ok(gate >= 0 && write > gate, "structured D&D action resolution and discovery outcome validation must precede the durable write");
  assert.match(source, /dnd_action_resolution_required/);
  const bridgeGate = source.indexOf("validateSceneBridgeContract(call.arguments?.scene_bridge");
  const writeBridge = source.indexOf("v4WriteAttempted = true;", bridgeGate);
  assert.ok(bridgeGate >= 0 && writeBridge > bridgeGate, "scene bridge must be validated before durable write");
  assert.match(source, /sceneBridgeRetryCount/);
});
