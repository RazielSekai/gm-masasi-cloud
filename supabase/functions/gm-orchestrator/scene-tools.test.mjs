import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import mapEngine from "../_shared/gm-scene-engine.v1.js";

globalThis.GMSceneEngine = mapEngine;
import {
  validateToolCall,
  searchSceneAssets,
  applySceneObjectOperations,
  buildSceneLocationObjectOperations,
} from "./handler.ts";

const manifest = {
  manifestVersion: 1,
  assets: [{
    assetId: "fixture.wooden-crate",
    version: "1.0.0",
    name: "Ahşap Sandık",
    category: "mobilya",
    file: "assets/furniture/wooden-crate.webp",
    format: "webp",
    widthPx: 256,
    heightPx: 256,
    footprintW: 0.6,
    footprintH: 0.6,
    anchor: { x: 0.5, y: 0.5 },
    defaultRotation: 0,
    placementType: "floor",
    renderLayer: "fiziksel-nesne",
    variants: [],
    stateOptions: [],
    tags: ["sandık", "kasa"],
    gameplayProperties: {
      blocksMovement: false,
      blocksVision: false,
      providesCover: false,
      interactable: true,
      walkable: false,
      supportsItems: false,
    },
  }],
};

test("Edge Function scene engine is byte-identical to the canonical Harita Motoru", () => {
  const canonical = readFileSync(fileURLToPath(new URL("../../../gm_scene/gm_scene_engine.js", import.meta.url)), "utf8");
  const edgeCopy = readFileSync(fileURLToPath(new URL("../_shared/gm-scene-engine.v1.js", import.meta.url)), "utf8");
  assert.equal(edgeCopy, canonical);
});

test("scene asset search finds Turkish names, tags and optional category", () => {
  const result = searchSceneAssets(manifest, "ahşap sandık", "mobilya", 8);
  assert.equal(result.total_matches, 1);
  assert.equal(result.assets[0].assetId, "fixture.wooden-crate");
  assert.equal(result.assets[0].version, "1.0.0");
  assert.equal(result.assets[0].name, "Ahşap Sandık");
  assert.equal(result.assets[0].file, undefined);
  assert.equal(searchSceneAssets(manifest, "kasa").assets[0].assetId, "fixture.wooden-crate");
});

test("scene tool argument validation rejects unsupported fields and unsafe scene operations", () => {
  assert.deepEqual(validateToolCall("inspect_scene", {}), {});
  assert.deepEqual(
    validateToolCall("search_scene_assets", { query: "sandık", limit: 3 }),
    { query: "sandık", limit: 3 },
  );
  assert.throws(
    () => validateToolCall("apply_scene_objects", { operations: [{ action: "add", asset_id: "fixture.wooden-crate", asset_version: "1.0.0", image_url: "https://bad.invalid/x" }] }),
    /unsupported|invalid_scene_operation/,
  );
  assert.throws(
    () => validateToolCall("apply_scene_objects", { operations: [{ action: "move", entity_id: "e-1", x: 999, y: 1 }] }),
    /invalid_scene_move_operation/,
  );
  assert.throws(
    () => validateToolCall("apply_scene_objects", { operations: Array.from({ length: 13 }, () => ({ action: "remove", entity_id: "e-1" })) }),
    /invalid_scene_operations/,
  );
});

test("object operations use the canonical Harita Motoru placement and validation", () => {
  const engine = globalThis.GMSceneEngine;
  assert.ok(engine);
  const scene = engine.generateScene({ type: "han", seed: "GM-SCENE-OPS-TEST" });
  const added = applySceneObjectOperations(scene, manifest, [{
    action: "add",
    asset_id: "fixture.wooden-crate",
    asset_version: "1.0.0",
  }]);
  assert.equal(added.operations[0].action, "added");
  assert.equal(added.entity_count, 1);
  const entityId = added.operations[0].entity_id;
  assert.match(entityId, /^e-[0-9]+$/);
  assert.equal(added.scene.entities[0].assetId, "fixture.wooden-crate");

  const renamed = applySceneObjectOperations(added.scene, manifest, [{
    action: "rename", entity_id: entityId, name: "Depo Sandığı",
  }]);
  assert.equal(renamed.operations[0].name, "Depo Sandığı");
  assert.equal(renamed.scene.entities[0].name, "Depo Sandığı");

  const removed = applySceneObjectOperations(renamed.scene, manifest, [{
    action: "remove", entity_id: entityId,
  }]);
  assert.equal(removed.operations[0].action, "removed");
  assert.equal(removed.entity_count, 0);
});

test("automatic location set dressing uses only unique catalog floor assets", () => {
  const operations = buildSceneLocationObjectOperations(manifest, ["ahşap sandık", "kasa", "ahşap sandık"]);
  assert.equal(operations.length, 1);
  assert.deepEqual(operations[0], {
    action: "add",
    asset_id: "fixture.wooden-crate",
    asset_version: "1.0.0",
    name: "Ahşap Sandık",
  });
  assert.deepEqual(buildSceneLocationObjectOperations(manifest, []), []);
});
