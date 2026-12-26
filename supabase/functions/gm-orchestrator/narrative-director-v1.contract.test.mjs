import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { fileURLToPath } from "node:url";
import path from "node:path";

const here = path.dirname(fileURLToPath(import.meta.url));
const source = await readFile(path.join(here, "handler.ts"), "utf8");

test("Anlatı Yönetmeni V1 yalnızca oyuncuya dönük anlatıcı çağrısına bağlanır", () => {
  assert.match(source, /const NARRATIVE_DIRECTOR_V1_INSTRUCTION = `ANLATI YÖNETMENİ V1/);
  assert.match(source, /const PLAYER_NARRATOR_SYSTEM_INSTRUCTION = `\$\{SYSTEM_INSTRUCTION\}[\s\S]*?\$\{NARRATIVE_DIRECTOR_V1_INSTRUCTION\}[\s\S]*?\$\{DND_5E_ROLL_REQUEST_INSTRUCTION\}`;/);
  assert.match(source, /callInteraction\(model, geminiKey, history, \{\s*tools: activeTools,\s*systemInstruction: PLAYER_NARRATOR_SYSTEM_INSTRUCTION,[\s\S]*?\}\)/);
  assert.match(source, /sahnenin işlevini ve oyuncu hamleleri arasındaki neden-sonuç ilişkisini/i);
  assert.match(source, /Çözülmemiş seçimleri oyuncuya bırak/i);
  const directorStart = source.indexOf("const NARRATIVE_DIRECTOR_V1_INSTRUCTION = `");
  const playerStart = source.indexOf("const PLAYER_NARRATOR_SYSTEM_INSTRUCTION =", directorStart);
  assert.ok(playerStart > directorStart, "player narrator instruction must follow the director literal");
  const rollInstructionStart = source.indexOf("const DND_5E_ROLL_REQUEST_INSTRUCTION =", directorStart);
  const directorBlock = source.slice(directorStart, rollInstructionStart > directorStart ? rollInstructionStart : playerStart);
  assert.equal((directorBlock.match(/`/g) ?? []).length, 2, "director template literal must not contain unescaped backticks");
});

test("GM narrator uses the verified S-02 weapon attack marker, never an invented attack result", () => {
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
  assert.doesNotMatch(plannerPrompt, /ANLATI YÖNETMENİ V1/);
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

test("V4 submit contract and one-write-per-turn guard are preserved", () => {
  assert.match(source, /import \{ applyGmUpdateV4, V4_SUBMIT_TOOL \} from "\.\/v4-adapter\.mjs"/);
  assert.match(source, /GM_V4_WRITE_ENABLED/);
  assert.match(source, /const narrativeTools = parsed\.runtimeBridge[\s\S]*?FUNCTION_DECLARATIONS\.filter\(\(tool\) => tool\.name !== "start_v5_encounter"\)/);
  assert.match(source, /const activeTools = v4WriteEnabled \? \[\.\.\.narrativeTools, V4_SUBMIT_TOOL\] : narrativeTools/);
  assert.match(source, /v4WriteAttempted\s*\|\|\s*calls\.length\s*!==\s*1/);
  assert.match(source, /applyGmUpdateV4\(call\.arguments/);
  assert.match(source, /if \(v4WriteEnabled && !v4WriteAttempted\) return fail\(502, "v4_write_not_submitted"\)/);
});