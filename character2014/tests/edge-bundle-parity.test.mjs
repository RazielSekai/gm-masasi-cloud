import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

test("Edge-bundled D&D 5e 2014 progression module matches canonical source", () => {
  const canonical = readFileSync(new URL("../engine/progression-engine.v1.mjs", import.meta.url), "utf8");
  const bundled = readFileSync(new URL("../../supabase/functions/_shared/character-progression/progression-engine.v1.mjs", import.meta.url), "utf8");
  assert.equal(bundled, canonical);
});

test("Edge-bundled Kanguen 1.44.0 class catalog matches canonical source", () => {
  const canonical = readFileSync(new URL("../catalog/classes.v1.json", import.meta.url), "utf8");
  const bundled = readFileSync(new URL("../../supabase/functions/_shared/character-progression/classes.v1.json", import.meta.url), "utf8");
  assert.equal(bundled, canonical);
});
