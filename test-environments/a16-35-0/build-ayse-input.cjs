const fs = require("node:fs");
const crypto = require("node:crypto");
const vm = require("node:vm");
const source = fs.readFileSync("s02/GM_Masasi_A16_35_0_S02.html", "utf8");
const sourceSha = crypto.createHash("sha1").update("blob " + Buffer.byteLength(source) + "\0" + source).digest("hex");
const expectedBlobSha = "92135f47329df7139670c2d8bf14fe566e067b3a";
if (sourceSha !== expectedBlobSha) throw new Error("A16.35.0 kaynak SHA uyuşmadı: " + sourceSha);
function extractFunction(name) {
  const start = source.indexOf("  function " + name + "(");
  if (start < 0) throw new Error("Kaynak fonksiyon bulunamadı: " + name);
  const end = source.indexOf("\n  }\n", start);
  if (end < 0) throw new Error("Kaynak fonksiyon sonu bulunamadı: " + name);
  return source.slice(start, end + "\n  }".length);
}
const compactFn = extractFunction("compactText");
const formatterFn = extractFunction("formatNarrativeContextV1");
const tick = String.fromCharCode(96);
const directorStart = source.indexOf("const GM_NARRATIVE_DIRECTOR_V1_1_1=String.raw");
const directorBodyStart = source.indexOf(tick, directorStart) + 1;
const directorBodyEnd = source.indexOf(tick + ";", directorBodyStart);
if (directorStart < 0 || directorBodyStart < 1 || directorBodyEnd < 0) throw new Error("A16.35.0 anlatı yönergesi bulunamadı.");
let director = source.slice(directorBodyStart, directorBodyEnd);
director = director.replace(/^ANLATI YÖNETMENİ V1\.1\.1 — .+$/m, "OYUN YÖNETİCİSİ İÇİN SAHNE NOTLARI");
const rawContext = JSON.parse(fs.readFileSync("test-environments/a16-35-0/generated-context.json", "utf8"));
if (!Array.isArray(rawContext.npc_context) || rawContext.npc_context.length !== 1 || rawContext.npc_context[0].npc_id !== "npc:odran") {
  throw new Error("Yalıtılmış bağlam beklenen tek NPC'yi döndürmedi.");
}
const facts = rawContext.npc_context[0].current_state?.facts || [];
if (facts.length !== 2 || !facts.every(x => typeof x === "string")) throw new Error("Odran'ın iki kayıtlı bilgisi beklenmedik biçimde değişti.");
const sandbox = { snapshot: { players: [{ id: "00000000-0000-4000-8000-000000003502", display_name: "Kaan" }] } };
const expression = compactFn + "\n" + formatterFn + "\nglobalThis.__formatted = formatNarrativeContextV1(" + JSON.stringify(rawContext) + ");";
vm.runInNewContext(expression, sandbox, { timeout: 3000 });
const contextText = String(sandbox.__formatted || "");
if (!contextText.includes("NPC npc:odran | Odran")) throw new Error("A16.35.0 bağlam biçimleyicisi Odran'ı üretmedi.");
if (!contextText.includes("Gece nöbetinde yan kapıya iki kez vurulduğunu duydu.")) throw new Error("İlk kayıtlı bilgi kayboldu.");
if (!contextText.includes("Kapı aralığından çamurlu botlu birinin içeri girdiğini gördü; yüzünü seçemedi.")) throw new Error("İkinci kayıtlı bilgi kayboldu.");
const output = [
  "# Oyun yöneticisi için sahne aktarımı", "",
  "## Sahne notları", director, "",
  "## Güncel anlatı bağlamı", contextText, "",
  "## Bu tur",
  "Mekân: Gümrük binasının arka salonu. Gece nöbeti sürüyor.", "",
  "Oyuncu hamlesi: Kaan, Odran'a doğrudan soruyor: “Dün gece kilitli arşiv odasına kim girdi? Sandığın mührünün orada değiştiğini gördüm.”", "",
  "Sahneyi Türkçe olarak doğal biçimde sürdür. Odran'ın hemen verdiği tepkiyi, sözlerini ve davranışını anlat. Oyuncu karakteri adına karar verme veya onun yerine konuşma. Zar ya da kural sonucu gerektiren bir başarıyı olmuş gibi ilan etme.", ""
].join("\n");
if (output.length > 9000) throw new Error("Ayşecik aktarımı 9.000 karakteri aşıyor.");
fs.mkdirSync("test-environments/a16-35-0/generated", { recursive: true });
fs.writeFileSync("test-environments/a16-35-0/generated/ayse-input.md", output, "utf8");
console.log(JSON.stringify({status:"PASS",source_blob_sha:sourceSha,context_npc_count:rawContext.npc_context.length,context_fact_count:facts.length,ayse_input_chars:output.length,under_9000:output.length<=9000},null,2));
