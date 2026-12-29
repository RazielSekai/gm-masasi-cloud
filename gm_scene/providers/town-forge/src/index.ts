import { generateFull as generateTown } from "../vendor/src/engine2/generate";
import { MAP_SIZE_BY_SIZE } from "../vendor/src/engine1/buildings";
import type { GenerateOptions, Scene } from "../vendor/src/types";

export const TOWN_FORGE_VERSION = "1.3.1";
export const TOWN_FORGE_ENGINE = 2;
export const TOWN_FORGE_SIZES = Object.keys(MAP_SIZE_BY_SIZE);
export const TOWN_FORGE_TERRAINS = ["inland", "river", "coastal", "lake", "mountain"] as const;
export const TOWN_FORGE_EXTENTS = ["auto", "small", "average", "large", "classic"] as const;

type XY = [number, number];
type Geometry =
  | { type: "Point"; coordinates: XY }
  | { type: "LineString"; coordinates: XY[] }
  | { type: "Polygon"; coordinates: XY[][] };
export interface MapFeature {
  type: "Feature";
  id: string;
  geometry: Geometry;
  properties: Record<string, unknown> & { featureType: string };
}
export interface TownForgeMap {
  schemaVersion: 1;
  provider: "town-forge";
  providerVersion: string;
  engineVersion: number;
  seed: string;
  terrain: string;
  settlementSize: string;
  coordinateSystem: "town-forge-local-units";
  bounds: { minX: number; minY: number; maxX: number; maxY: number; width: number; height: number };
  featureCollection: { type: "FeatureCollection"; features: MapFeature[] };
  sourceScene: Scene;
}
export interface GenerateTownForgeOptions {
  seed: string;
  terrain?: typeof TOWN_FORGE_TERRAINS[number];
  settlementSize?: string;
  extent?: typeof TOWN_FORGE_EXTENTS[number];
  roads?: boolean;
  forest?: boolean;
  landmarks?: Partial<{
    walls: boolean; castle: boolean; temple: boolean; market: boolean;
    barracks: boolean; tower: boolean; farmDensity: number; forestDensity: number;
  }>;
  generation?: Omit<GenerateOptions, "mode" | "size" | "extent" | "overrides">;
}

const isPoint = (v: unknown): v is { x: number; y: number } =>
  !!v && typeof v === "object" && Number.isFinite((v as any).x) && Number.isFinite((v as any).y);
const point = (p: { x: number; y: number }): XY => [p.x, p.y];
const line = (points: Array<{ x: number; y: number }>): Geometry | null =>
  points.length >= 2 ? { type: "LineString", coordinates: points.map(point) } : null;
const polygon = (points: Array<{ x: number; y: number }>): Geometry | null => {
  if (points.length < 3) return null;
  const ring = points.map(point);
  const a = ring[0], b = ring[ring.length - 1];
  if (a[0] !== b[0] || a[1] !== b[1]) ring.push([...a]);
  return { type: "Polygon", coordinates: [ring] };
};
function houseFootprint(house: { centre: { x: number; y: number }; size: [number, number]; angle: number }) {
  const [w, h] = house.size;
  const a = house.angle || 0, c = Math.cos(a), s = Math.sin(a);
  return [[-w/2,-h/2],[w/2,-h/2],[w/2,h/2],[-w/2,h/2]].map(([x,y]) =>
    ({ x: house.centre.x + x*c - y*s, y: house.centre.y + x*s + y*c }));
}
function getLandmarkPolygons(landmark: any): Array<{ part: string; points: any[] }> {
  const out: Array<{ part: string; points: any[] }> = [];
  const add = (part: string, value: unknown) => {
    if (Array.isArray(value) && value.length >= 3 && value.every(isPoint)) out.push({ part, points: value });
  };
  for (const key of ["clearPoly", "bailey", "towers", "keep", "outline", "plaza", "yard", "basePoly", "nave", "transept"]) add(key, landmark[key]);
  if (Array.isArray(landmark.stalls)) landmark.stalls.forEach((v: unknown, i: number) => add("stall-" + (i + 1), v));
  if (Array.isArray(landmark.halls)) landmark.halls.forEach((v: unknown, i: number) => add("hall-" + (i + 1), v));
  return out;
}

export function sceneToFeatures(scene: Scene) {
  const features: MapFeature[] = [];
  const push = (featureType: string, geometry: Geometry | null, properties: Record<string, unknown> = {}) => {
    if (!geometry) return;
    features.push({ type: "Feature", id: featureType + "-" + String(features.length + 1).padStart(4, "0"), geometry,
      properties: { featureType, ...properties } });
  };
  if (scene.water) push("water", polygon(scene.water), { terrain: scene.terrain });
  (scene.ridges || []).forEach((p, i) => push("mountain-ridge", polygon(p), { index: i }));
  (scene.roads || []).forEach((r, i) => push("road", line(r.points), { index: i, roadClass: r.class, role: r.role, side: r.side }));
  (scene.outlanes || []).forEach((r, i) => push("approach-lane", line(r.points), { index: i }));
  (scene.street_base || []).forEach((p, i) => push("street-block", polygon(p), { index: i }));
  (scene.parks || []).forEach((p, i) => push("park", polygon(p), { index: i }));
  (scene.forests || []).forEach((f, i) => push("forest", polygon(f.polygon), { index: i, large: f.big }));
  (scene.houses || []).forEach((h, i) => push("house", polygon(h.polygon || houseFootprint(h)), { index: i, centre: h.centre, size: h.size, angle: h.angle }));
  (scene.farms || []).forEach((f, i) => push("farm", polygon(f.polygon), { index: i, hatchAngle: f.hatchAngle, house: f.house }));
  (scene.outbuildings || []).forEach((b, i) => push("outbuilding", { type: "Point", coordinates: point(b.centre) }, { index: i, buildingType: b.type, size: b.size, angle: b.angle }));
  if (scene.walls) {
    const rings = [scene.walls, ...(scene.walls.rings || [])];
    rings.forEach((w, i) => push("city-wall", polygon(w.ring), { ring: i, open: w.open }));
    rings.forEach((w, i) => (w.gates || []).forEach((g, j) => push("city-gate", { type: "Point", coordinates: point(g.pos) }, { ring: i, gate: j, angle: g.angle })));
  }
  if (scene.townSite && isPoint(scene.townSite)) push("town-site", { type: "Point", coordinates: point(scene.townSite) });
  if (scene.dock) {
    push("dock-quay", polygon(scene.dock.quay));
    (scene.dock.jetties || []).forEach((p, i) => push("dock-jetty", polygon(p), { index: i }));
    (scene.dock.warehouses || []).forEach((p, i) => push("dock-warehouse", polygon(p), { index: i }));
    push("dock-lane", line(scene.dock.lane));
    (scene.dock.boats || []).forEach((b, i) => push("boat", { type: "Point", coordinates: point(b.pos) }, { index: i, angle: b.angle, length: b.len }));
  }
  (scene.landmarks || []).forEach((l: any, i) => {
    push("landmark", { type: "Point", coordinates: point(l.centre) }, { index: i, landmarkType: l.type });
    getLandmarkPolygons(l).forEach((p) => push("landmark-" + p.part, polygon(p.points), { index: i, landmarkType: l.type }));
    if (l.gate && isPoint(l.gate)) push("landmark-gate", { type: "Point", coordinates: point(l.gate) }, { index: i, landmarkType: l.type });
    if (l.approach) push("landmark-approach", line(l.approach), { index: i, landmarkType: l.type });
    if (l.lane) push("landmark-lane", line(l.lane), { index: i, landmarkType: l.type });
  });
  return features;
}

function getBounds(features: MapFeature[]) {
  const values: number[] = [];
  const visit = (v: unknown): void => {
    if (Array.isArray(v)) {
      if (v.length === 2 && v.every((n) => typeof n === "number" && Number.isFinite(n))) values.push(v[0], v[1]);
      else v.forEach(visit);
    }
  };
  features.forEach((f) => visit(f.geometry.coordinates));
  if (!values.length) return { minX: 0, minY: 0, maxX: 0, maxY: 0, width: 0, height: 0 };
  const xs: number[] = [], ys: number[] = [];
  for (let i = 0; i < values.length; i += 2) { xs.push(values[i]); ys.push(values[i + 1]); }
  const minX = Math.min(...xs), minY = Math.min(...ys), maxX = Math.max(...xs), maxY = Math.max(...ys);
  return { minX, minY, maxX, maxY, width: maxX - minX, height: maxY - minY };
}

export function generateTownForgeMap(input: GenerateTownForgeOptions): TownForgeMap {
  const seed = String(input?.seed ?? "").trim();
  if (!seed || seed.length > 128) throw new Error("Town Forge seed must contain 1-128 characters.");
  const terrain = input.terrain ?? "inland";
  if (!(TOWN_FORGE_TERRAINS as readonly string[]).includes(terrain)) throw new Error("Unsupported Town Forge terrain: " + terrain);
  const settlementSize = input.settlementSize ?? "village";
  if (!Object.prototype.hasOwnProperty.call(MAP_SIZE_BY_SIZE, settlementSize)) throw new Error("Unsupported Town Forge settlement size: " + settlementSize);
  const extent = input.extent ?? "auto";
  if (!(TOWN_FORGE_EXTENTS as readonly string[]).includes(extent)) throw new Error("Unsupported Town Forge extent: " + extent);
  const options: GenerateOptions = {
    ...input.generation,
    roughness: input.generation?.roughness ?? 0.6,
    octaves: input.generation?.octaves ?? 5,
    riverWidth: input.generation?.riverWidth ?? 0.06,
    lakeSize: input.generation?.lakeSize ?? 0.3,
    rangeLen: input.generation?.rangeLen ?? 0.65,
    peakCount: input.generation?.peakCount ?? 6,
    mode: "full",
    size: settlementSize,
    extent: extent as any,
    showRoads: input.roads !== false,
    showForest: input.forest !== false,
    overrides: {
      walls: input.landmarks?.walls,
      castle: input.landmarks?.castle,
      cathedral: input.landmarks?.temple,
      market: input.landmarks?.market,
      barracks: input.landmarks?.barracks,
      tower: input.landmarks?.tower,
      farmDensity: input.landmarks?.farmDensity,
      forestDensity: input.landmarks?.forestDensity
    }
  };
  const sourceScene = generateTown(terrain, seed, options);
  const features = sceneToFeatures(sourceScene);
  if (!features.length) throw new Error("Town Forge generated an empty map.");
  return {
    schemaVersion: 1,
    provider: "town-forge",
    providerVersion: TOWN_FORGE_VERSION,
    engineVersion: TOWN_FORGE_ENGINE,
    seed,
    terrain,
    settlementSize,
    coordinateSystem: "town-forge-local-units",
    bounds: getBounds(features),
    featureCollection: { type: "FeatureCollection", features },
    sourceScene
  };
}
