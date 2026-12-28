import { readFileSync } from "node:fs";
import vm from "node:vm";

const target = "s02/GM_Masasi_A16_35_1_S02_V5_LIVE_STANDALONE.html";
const html = readFileSync(target, "utf8");
const scriptTag = /<script\b([^>]*)>([\s\S]*?)<\/script\s*>/gi;
let checked = 0;
let skipped = 0;
let match;

while ((match = scriptTag.exec(html)) !== null) {
  const attributes = match[1] || "";
  const source = match[2] || "";
  if (/\bsrc\s*=/i.test(attributes) || !source.trim()) {
    skipped++;
    continue;
  }

  const typeMatch = attributes.match(/\btype\s*=\s*["']?([^"'\s>]+)/i);
  const type = (typeMatch?.[1] || "").toLowerCase();
  if (type && ![
    "text/javascript",
    "application/javascript",
    "text/ecmascript",
    "application/ecmascript",
    "module",
  ].includes(type)) {
    skipped++;
    continue;
  }

  if (type === "module") {
    // The standalone production file currently uses classic inline bundles.
    // Fail closed if a future inline module needs a dedicated module parser.
    throw new Error("Unexpected inline module script; add an explicit module syntax check.");
  }

  const line = html.slice(0, match.index).split("\n").length;
  try {
    new vm.Script(source, { filename: target + ":" + line });
  } catch (error) {
    throw new Error(
      "Inline JavaScript syntax error at script tag line " + line + ": " +
      String(error?.message || error),
      { cause: error },
    );
  }
  checked++;
}

if (checked < 1) throw new Error("No inline JavaScript blocks were checked.");
process.stdout.write(
  "Standalone HTML inline JavaScript syntax: " + checked +
  " block(s) passed; " + skipped + " external/empty/non-JS block(s) skipped.\n",
);
