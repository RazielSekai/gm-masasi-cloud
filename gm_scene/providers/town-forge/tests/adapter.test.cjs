const test = require("node:test");
const assert = require("node:assert/strict");
const {
  generateTownForgeMap,
  TOWN_FORGE_SIZES,
  TOWN_FORGE_TERRAINS
} = require("../dist/src/index.js");

const stable = (value) => JSON.stringify(value);

test("Town Forge engine 2 returns a structured, seeded settlement map", () => {
  const a = generateTownForgeMap({
    seed: "GM-MASASI-TOWN-FORGE-POC-001",
    terrain: "inland",
    settlementSize: "small_city",
    extent: "average",
    landmarks: { walls: true, castle: true, temple: true, market: true, tower: true, barracks: true }
  });
  assert.equal(a.provider, "town-forge");
  assert.equal(a.engineVersion, 2);
  assert.ok(a.featureCollection.features.length > 10);
  assert.ok(a.featureCollection.features.some((f) => f.properties.featureType === "road"));
  assert.ok(a.featureCollection.features.some((f) => f.properties.featureType === "house"));
  assert.ok(a.featureCollection.features.some((f) => f.properties.featureType === "forest"));
  assert.ok(a.featureCollection.features.some((f) => f.properties.featureType === "landmark"));
  assert.ok(a.bounds.width > 0 && a.bounds.height > 0);
  assert.ok(a.sourceScene.houses.length > 0);
});

test("same seed is byte-for-byte deterministic and different seeds vary", () => {
  const input = { seed: "SAME-SEED", terrain: "river", settlementSize: "small_town", extent: "auto" };
  const a = generateTownForgeMap(input);
  const b = generateTownForgeMap(input);
  assert.equal(stable(a), stable(b));
  const c = generateTownForgeMap({ ...input, seed: "OTHER-SEED" });
  assert.notEqual(stable(a.featureCollection), stable(c.featureCollection));
});

test("provider validates size, terrain, extent and seed before generation", () => {
  assert.ok(TOWN_FORGE_SIZES.includes("village"));
  assert.ok(TOWN_FORGE_TERRAINS.includes("inland"));
  assert.throws(() => generateTownForgeMap({ seed: "", settlementSize: "village" }));
  assert.throws(() => generateTownForgeMap({ seed: "x", settlementSize: "giant" }));
  assert.throws(() => generateTownForgeMap({ seed: "x", terrain: "volcano" }));
  assert.throws(() => generateTownForgeMap({ seed: "x", extent: "random" }));
});

test("all supported terrain geometry is finite and polygon rings are closed", () => {
  const maps = TOWN_FORGE_TERRAINS.map((terrain) =>
    generateTownForgeMap({ seed: "GEOMETRY-CHECK-" + terrain, terrain, settlementSize: "town" })
  );
  for (const map of maps) for (const feature of map.featureCollection.features) {
    const coordinates = feature.geometry.coordinates;
    const stack = [coordinates];
    while (stack.length) {
      const current = stack.pop();
      if (Array.isArray(current)) {
        if (current.length === 2 && current.every((n) => typeof n === "number")) {
          assert.ok(Number.isFinite(current[0]) && Number.isFinite(current[1]), feature.id + " (" + feature.properties.featureType + ") contains invalid coordinate " + JSON.stringify(current));
        } else current.forEach((v) => stack.push(v));
      }
    }
    if (feature.geometry.type === "Polygon") {
      const ring = feature.geometry.coordinates[0];
      assert.deepEqual(ring[0], ring[ring.length - 1]);
    }
  }
});
