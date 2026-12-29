const fs = require("node:fs");
const path = require("node:path");
const { generateTownForgeMap } = require("../dist/src/index.js");

const out = path.join(__dirname, "..", "dist", "examples");
fs.mkdirSync(out, { recursive: true });
const samples = [
  {
    file: "village-inland.json",
    input: { seed: "GM-MASASI-VILLAGE-POC", terrain: "inland", settlementSize: "village", extent: "average",
      landmarks: { walls: true, temple: true, market: true, tower: true } }
  },
  {
    file: "town-river.json",
    input: { seed: "GM-MASASI-RIVER-TOWN-POC", terrain: "river", settlementSize: "town", extent: "large",
      landmarks: { walls: true, castle: true, temple: true, market: true, barracks: true } }
  },
  {
    file: "city-mountain.json",
    input: { seed: "GM-MASASI-MOUNTAIN-CITY-POC", terrain: "mountain", settlementSize: "small_city", extent: "average",
      landmarks: { walls: true, castle: true, temple: true, market: true, tower: true, barracks: true } }
  }
];
for (const sample of samples) {
  const map = generateTownForgeMap(sample.input);
  const output = path.join(out, sample.file);
  fs.writeFileSync(output, JSON.stringify(map, null, 2), "utf8");
  console.log(sample.file + ": " + map.featureCollection.features.length + " features, " +
    map.sourceScene.houses.length + " houses, " + map.sourceScene.roads.length + " roads");
}
