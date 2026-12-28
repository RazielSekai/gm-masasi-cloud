import { readFile } from "node:fs/promises";
import { resolve } from "node:path";
import { validateAdventureTransitionPolicies } from "../engine/transition-policy.v1.mjs";

async function readJson(path, label) {
  try {
    return JSON.parse(await readFile(resolve(path), "utf8"));
  } catch (error) {
    throw new Error(label + " okunamadı: " + error.message);
  }
}

const [adventurePath, capabilityPath] = process.argv.slice(2);
if (!adventurePath || !capabilityPath) {
  console.error("Kullanım: node adventure2014/tools/validate-transition-policies.v1.mjs <adventure.json> <evidence-capabilities.json>");
  process.exit(2);
}

try {
  const [adventure, capabilities] = await Promise.all([
    readJson(adventurePath, "Macera paketi"),
    readJson(capabilityPath, "Kanıt yetkinlik matrisi"),
  ]);
  const result = validateAdventureTransitionPolicies(adventure, capabilities);
  if (!result.ok) {
    console.error(JSON.stringify(result, null, 2));
    process.exit(1);
  }
  console.log(JSON.stringify({
    ok: true,
    package_id: adventure.package_id ?? null,
    package_version: adventure.package_version ?? null,
    counts: result.counts,
    live_ready: result.live_ready,
    conclusion: result.live_ready
      ? "All transition policies have executable server evidence evaluators."
      : "Policies are structurally valid but blocked; this is not a playable campaign runtime.",
  }, null, 2));
} catch (error) {
  console.error(error.message);
  process.exit(1);
}
