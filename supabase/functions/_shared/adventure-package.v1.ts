/**
 * Static, pure validation for versioned GM Masası adventure packages.
 * No database, model, player-state, or deployment side effects.
 */
import { validateAdventureCompletionPolicy } from "./adventure-completion-policy.v1.ts";

export const ADVENTURE_PACKAGE_PROTOCOL = "GM_ADVENTURE_PACKAGE_V1" as const;
export const ADVENTURE_PACKAGE_SCHEMA_VERSION = 1 as const;

type Issue = { code: string; path: string; message: string };
type Dict = Record<string, unknown>;
type Result =
  | { ok: true; package: Dict; issues: [] }
  | { ok: false; package: null; issues: Issue[] };

const ID = {
  package: /^[a-z0-9]+(?:-[a-z0-9]+)*$/,
  version: /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-((?:0|[1-9]\d*|\d*[A-Za-z-][0-9A-Za-z-]*)(?:\.(?:0|[1-9]\d*|\d*[A-Za-z-][0-9A-Za-z-]*))*))?(?:\+([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?$/,
  chapter: /^chapter:[a-z0-9]+(?:-[a-z0-9]+)*$/,
  node: /^node:[a-z0-9]+(?:-[a-z0-9]+)*$/,
  transition: /^transition:[a-z0-9]+(?:-[a-z0-9]+)*$/,
  npc: /^npc:[a-z0-9]+(?:-[a-z0-9]+)*$/,
  location: /^location:[a-z0-9]+(?:-[a-z0-9]+)*$/,
  region: /^region:[a-z0-9]+(?:-[a-z0-9]+)*$/,
  faction: /^faction:[a-z0-9]+(?:-[a-z0-9]+)*$/,
  clue: /^clue:[a-z0-9]+(?:-[a-z0-9]+)*$/,
  secret: /^secret:[a-z0-9]+(?:-[a-z0-9]+)*$/,
  lore: /^lore:[a-z0-9]+(?:-[a-z0-9]+)*$/,
  item: /^item:[a-z0-9]+(?:-[a-z0-9]+)*$/,
} as const;

const LIMIT = {
  bytes: 256_000, chapters: 40, nodesPerChapter: 100, nodes: 500,
  transitions: 30, references: 40, objectives: 12, conditions: 12,
  title: 140, description: 6_000, objective: 300, condition: 500,
} as const;

function isRecord(value: unknown): value is Dict {
  if (value === null || typeof value !== "object" || Array.isArray(value)) return false;
  const proto = Object.getPrototypeOf(value);
  return proto === Object.prototype || proto === null;
}
function add(out: Issue[], code: string, path: string, message: string): void {
  out.push({ code, path, message });
}
function onlyKeys(value: Dict, allowed: readonly string[], path: string, out: Issue[]): void {
  const set = new Set(allowed);
  for (const key of Object.keys(value)) if (!set.has(key)) add(out, "unknown_key", path + "." + key, "Bu alana izin verilmiyor.");
}
function text(value: unknown, path: string, max: number, out: Issue[]): string | null {
  if (typeof value !== "string") { add(out, "invalid_type", path, "Metin alanı string olmalı."); return null; }
  const trimmed = value.trim();
  if (!trimmed) { add(out, "required", path, "Boş metin kabul edilmiyor."); return null; }
  if (value.length > max) { add(out, "limit_exceeded", path, "Metin uzunluk sınırını aşıyor."); return null; }
  if (/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/.test(value)) {
    add(out, "control_character", path, "Desteklenmeyen kontrol karakteri içeriyor.");
    return null;
  }
  return value;
}
function stringList(value: unknown, path: string, maxItems: number, maxLength: number, out: Issue[]): string[] | null {
  if (!Array.isArray(value)) { add(out, "invalid_type", path, "Bu alan metin dizisi olmalı."); return null; }
  if (value.length > maxItems) add(out, "limit_exceeded", path, "Dizi öğe sınırını aşıyor.");
  const result: string[] = [];
  const seen = new Set<string>();
  value.forEach((item, i) => {
    const parsed = text(item, path + "[" + i + "]", maxLength, out);
    if (parsed === null) return;
    const normalized = parsed.trim();
    if (seen.has(normalized)) add(out, "duplicate_value", path + "[" + i + "]", "Tekrarlanan değer kullanılamaz.");
    else { seen.add(normalized); result.push(parsed); }
  });
  return result;
}
function refList(value: unknown, path: string, pattern: RegExp, out: Issue[]): void {
  const list = stringList(value, path, LIMIT.references, 120, out);
  list?.forEach((item, i) => {
    if (!pattern.test(item)) add(out, "invalid_reference", path + "[" + i + "]", "Referans kimliği türüyle uyuşmuyor.");
  });
}

/** Validate static package structure and graph edges; does not accept story progress. */
export function validateAdventurePackage(value: unknown): Result {
  const out: Issue[] = [];
  if (!isRecord(value)) {
    add(out, "invalid_root", "$", "Macera paketi düz bir JSON nesnesi olmalı.");
    return { ok: false, package: null, issues: out };
  }
  onlyKeys(value, ["protocol", "schema_version", "package_id", "package_version", "title", "start_node_id", "chapters", "gm_reference"], "$", out);
  if (value.protocol !== ADVENTURE_PACKAGE_PROTOCOL) add(out, "unsupported_protocol", "protocol", "Desteklenmeyen paket protokolü.");
  if (value.schema_version !== ADVENTURE_PACKAGE_SCHEMA_VERSION) add(out, "unsupported_schema_version", "schema_version", "Desteklenmeyen şema sürümü.");

  const packageId = text(value.package_id, "package_id", 80, out);
  if (packageId && !ID.package.test(packageId)) add(out, "invalid_id", "package_id", "Paket kimliği küçük harfli slug olmalı.");
  const version = text(value.package_version, "package_version", 64, out);
  if (version && !ID.version.test(version)) add(out, "invalid_version", "package_version", "Sürüm semver biçiminde olmalı.");
  text(value.title, "title", LIMIT.title, out);
  const start = text(value.start_node_id, "start_node_id", 120, out);
  if (start && !ID.node.test(start)) add(out, "invalid_id", "start_node_id", "Başlangıç kimliği node:<slug> biçiminde olmalı.");

  // Optional source-preserving GM reference. This is server-side package data,
  // not player-facing text; callers must project only the current node as needed.
  if (value.gm_reference !== undefined) {
    if (!isRecord(value.gm_reference)) {
      add(out, "invalid_type", "gm_reference", "gm_reference bir nesne olmalı.");
    } else {
      onlyKeys(
        value.gm_reference,
        ["source_file", "source_version", "source_sha256", "source_document_markdown"],
        "gm_reference",
        out,
      );
      text(value.gm_reference.source_file, "gm_reference.source_file", 160, out);
      text(value.gm_reference.source_version, "gm_reference.source_version", 64, out);
      const sourceSha = text(value.gm_reference.source_sha256, "gm_reference.source_sha256", 64, out);
      if (sourceSha && !/^[a-f0-9]{64}$/i.test(sourceSha)) {
        add(out, "invalid_source_digest", "gm_reference.source_sha256", "Kaynak SHA-256 özeti 64 onaltılık karakter olmalı.");
      }
      if (value.gm_reference.source_document_markdown !== undefined) {
        text(value.gm_reference.source_document_markdown, "gm_reference.source_document_markdown", 60_000, out);
      }
    }
  }

  let serialized: string;
  try { serialized = JSON.stringify(value); }
  catch {
    add(out, "not_json_serializable", "$", "Paket JSON olarak serileştirilemiyor.");
    return { ok: false, package: null, issues: out };
  }
  if (new TextEncoder().encode(serialized).length > LIMIT.bytes) add(out, "package_too_large", "$", "Paket 256 KB sınırını aşıyor.");

  if (!Array.isArray(value.chapters)) {
    add(out, "invalid_type", "chapters", "chapters bir dizi olmalı.");
    return { ok: false, package: null, issues: out };
  }
  if (value.chapters.length < 1 || value.chapters.length > LIMIT.chapters) add(out, "limit_exceeded", "chapters", "Paket 1–40 bölüm içermeli.");

  const chapterIds = new Set<string>();
  const nodeIds = new Set<string>();
  const transitionIds = new Set<string>();
  const edges: Array<{ path: string; target: string }> = [];
  let nodeCount = 0;

  value.chapters.forEach((chapter, ci) => {
    const cp = "chapters[" + ci + "]";
    if (!isRecord(chapter)) { add(out, "invalid_type", cp, "Bölüm nesne olmalı."); return; }
    onlyKeys(chapter, ["chapter_id", "title", "description", "nodes"], cp, out);
    const chapterId = text(chapter.chapter_id, cp + ".chapter_id", 120, out);
    if (chapterId) {
      if (!ID.chapter.test(chapterId)) add(out, "invalid_id", cp + ".chapter_id", "Kimlik chapter:<slug> biçiminde olmalı.");
      if (chapterIds.has(chapterId)) add(out, "duplicate_chapter_id", cp + ".chapter_id", "Bölüm kimliği benzersiz olmalı.");
      chapterIds.add(chapterId);
    }
    text(chapter.title, cp + ".title", LIMIT.title, out);
    text(chapter.description, cp + ".description", LIMIT.description, out);
    if (!Array.isArray(chapter.nodes)) { add(out, "invalid_type", cp + ".nodes", "nodes bir dizi olmalı."); return; }
    if (chapter.nodes.length < 1 || chapter.nodes.length > LIMIT.nodesPerChapter) add(out, "limit_exceeded", cp + ".nodes", "Bölüm 1–100 düğüm içermeli.");

    chapter.nodes.forEach((node, ni) => {
      nodeCount += 1;
      const np = cp + ".nodes[" + ni + "]";
      if (!isRecord(node)) { add(out, "invalid_type", np, "Düğüm nesne olmalı."); return; }
      onlyKeys(node, ["node_id", "title", "description", "entry_conditions", "objectives", "npc_refs", "location_refs", "region_refs", "faction_refs", "clue_refs", "secret_refs", "lore_refs", "item_refs", "completion_conditions", "transitions"], np, out);
      const nodeId = text(node.node_id, np + ".node_id", 120, out);
      if (nodeId) {
        if (!ID.node.test(nodeId)) add(out, "invalid_id", np + ".node_id", "Kimlik node:<slug> biçiminde olmalı.");
        if (nodeIds.has(nodeId)) add(out, "duplicate_node_id", np + ".node_id", "Düğüm kimliği paket genelinde benzersiz olmalı.");
        nodeIds.add(nodeId);
      }
      text(node.title, np + ".title", LIMIT.title, out);
      text(node.description, np + ".description", LIMIT.description, out);
      stringList(node.entry_conditions, np + ".entry_conditions", LIMIT.conditions, LIMIT.condition, out);
      stringList(node.objectives, np + ".objectives", LIMIT.objectives, LIMIT.objective, out);
      refList(node.npc_refs, np + ".npc_refs", ID.npc, out);
      refList(node.clue_refs, np + ".clue_refs", ID.clue, out);
      refList(node.secret_refs, np + ".secret_refs", ID.secret, out);
      if (node.location_refs !== undefined) refList(node.location_refs, np + ".location_refs", ID.location, out);
      if (node.region_refs !== undefined) refList(node.region_refs, np + ".region_refs", ID.region, out);
      if (node.faction_refs !== undefined) refList(node.faction_refs, np + ".faction_refs", ID.faction, out);
      if (node.lore_refs !== undefined) refList(node.lore_refs, np + ".lore_refs", ID.lore, out);
      if (node.item_refs !== undefined) refList(node.item_refs, np + ".item_refs", ID.item, out);
      stringList(node.completion_conditions, np + ".completion_conditions", LIMIT.conditions, LIMIT.condition, out);

      if (!Array.isArray(node.transitions)) { add(out, "invalid_type", np + ".transitions", "transitions bir dizi olmalı."); return; }
      if (node.transitions.length > LIMIT.transitions) add(out, "limit_exceeded", np + ".transitions", "Düğüm en fazla 30 geçiş içerebilir.");
      node.transitions.forEach((transition, ti) => {
        const tp = np + ".transitions[" + ti + "]";
        if (!isRecord(transition)) { add(out, "invalid_type", tp, "Geçiş nesne olmalı."); return; }
        onlyKeys(transition, ["transition_id", "target_node_id", "description", "completion_policy"], tp, out);
        if (transition.completion_policy !== undefined) {
          const policyResult = validateAdventureCompletionPolicy(transition.completion_policy);
          if (!policyResult.ok) out.push(...policyResult.issues.map(issue => ({ ...issue, path: tp + "." + issue.path })));
        }
        const transitionId = text(transition.transition_id, tp + ".transition_id", 120, out);
        const target = text(transition.target_node_id, tp + ".target_node_id", 120, out);
        text(transition.description, tp + ".description", 600, out);
        if (transitionId) {
          if (!ID.transition.test(transitionId)) add(out, "invalid_id", tp + ".transition_id", "Kimlik transition:<slug> biçiminde olmalı.");
          if (transitionIds.has(transitionId)) add(out, "duplicate_transition_id", tp + ".transition_id", "Geçiş kimliği paket genelinde benzersiz olmalı.");
          transitionIds.add(transitionId);
        }
        if (target) {
          if (!ID.node.test(target)) add(out, "invalid_id", tp + ".target_node_id", "Hedef kimliği node:<slug> biçiminde olmalı.");
          else edges.push({ path: tp + ".target_node_id", target });
        }
      });
    });
  });

  if (nodeCount > LIMIT.nodes) add(out, "limit_exceeded", "chapters", "Paket toplamda en fazla 500 düğüm içerebilir.");
  if (start && ID.node.test(start) && !nodeIds.has(start)) add(out, "missing_start_node", "start_node_id", "Başlangıç düğümü pakette tanımlı değil.");
  for (const edge of edges) if (!nodeIds.has(edge.target)) add(out, "dangling_transition", edge.path, "Geçiş hedefi pakette bulunmuyor: " + edge.target);

  return out.length ? { ok: false, package: null, issues: out } : { ok: true, package: value, issues: [] };
}
