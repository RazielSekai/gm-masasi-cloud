/**
 * Static, pure validation for versioned GM Masası adventure packages.
 * No database, model, player-state, or deployment side effects.
 */
export const ADVENTURE_PACKAGE_PROTOCOL = "GM_ADVENTURE_PACKAGE_V1" as const;
export const ADVENTURE_PACKAGE_SCHEMA_VERSION = 1 as const;

type Issue = { code: string; path: string; message: string };
type Result =
  | { ok: true; package: Record<string, unknown>; issues: [] }
  | { ok: false; package: null; issues: Issue[] };
type Dict = Record<string, unknown>;

const ID = {
  package: /^[a-z0-9]+(?:-[a-z0-9]+)*$/,
  version: /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?$/,
  chapter: /^chapter:[a-z0-9]+(?:-[a-z0-9]+)*$/,
  node: /^node:[a-z0-9]+(?:-[a-z0-9]+)*$/,
  transition: /^transition:[a-z0-9]+(?:-[a-z0-9]+)*$/,
  npc: /^npc:[a-z0-9]+(?:-[a-z0-9]+)*$/,
  clue: /^clue:[a-z0-9]+(?:-[a-z0-9]+)*$/,
  secret: /^secret:[a-z0-9]+(?:-[a-z0-9]+)*$/,
} as const;

const LIMIT = {
  bytes: 256_000, chapters: 40, nodesPerChapter: 100, nodes: 500,
  transitions: 30, lists: 40, objectives: 12, conditions: 12,
  title: 140, description: 6_000, objective: 300, condition: 500,
} as const;

function isRecord(value: unknown): value is Dict {
  if (value === null || typeof value !== "object" || Array.isArray(value)) return false;
  const proto = Object.getPrototypeOf(value);
  return proto === Object.prototype || proto === null;
}
function issue(out: Issue[], code: string, path: string, message: string): void {
  out.push({ code, path, message });
}
function keys(value: Dict, allowed: string[], path: string, out: Issue[]): void {
  for (const key of Object.keys(value)) {
    if (!allowed.includes(key)) issue(out, "unknown_key", path + "." + key, "Bu alana izin verilmiyor.");
  }
}
function text(value: unknown, path: string, max: number, out: Issue[]): string | null {
  if (typeof value !== "string") {
    issue(out, "invalid_type", path, "Metin alanı string olmalı.");
    return null;
  }
  const v = value.trim();
  if (!v) { issue(out, "required", path, "Boş metin kabul edilmiyor."); return null; }
  if (v.length > max) { issue(out, "limit_exceeded", path, "Metin uzunluk sınırını aşıyor."); return null; }
  if (/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/.test(v)) {
    issue(out, "control_character", path, "Desteklenmeyen kontrol karakteri içeriyor.");
    return null;
  }
  return v;
}
function stringList(value: unknown, path: string, maxItems: number, maxLength: number, out: Issue[]): string[] | null {
  if (!Array.isArray(value)) { issue(out, "invalid_type", path, "Bu alan metin dizisi olmalı."); return null; }
  if (value.length > maxItems) issue(out, "limit_exceeded", path, "Dizi öğe sınırını aşıyor.");
  const result: string[] = [];
  const seen = new Set<string>();
  value.forEach((item, i) => {
    const v = text(item, path + "[" + i + "]", maxLength, out);
    if (v === null) return;
    if (seen.has(v)) issue(out, "duplicate_value", path + "[" + i + "]", "Tekrarlanan değer kullanılamaz.");
    else { seen.add(v); result.push(v); }
  });
  return result;
}
function refList(value: unknown, path: string, pattern: RegExp, out: Issue[]): void {
  const list = stringList(value, path, LIMIT.lists, 120, out);
  list?.forEach((v, i) => {
    if (!pattern.test(v)) issue(out, "invalid_reference", path + "[" + i + "]", "Referans kimliği türüyle uyuşmuyor.");
  });
}

/** Validate static package structure and graph integrity; never decides story progression. */
export function validateAdventurePackage(value: unknown): Result {
  const out: Issue[] = [];
  if (!isRecord(value)) {
    issue(out, "invalid_root", "$", "Macera paketi düz bir JSON nesnesi olmalı.");
    return { ok: false, package: null, issues: out };
  }

  keys(value, ["protocol", "schema_version", "package_id", "package_version", "title", "start_node_id", "chapters"], "$", out);
  if (value.protocol !== ADVENTURE_PACKAGE_PROTOCOL) issue(out, "unsupported_protocol", "protocol", "Desteklenmeyen paket protokolü.");
  if (value.schema_version !== ADVENTURE_PACKAGE_SCHEMA_VERSION) issue(out, "unsupported_schema_version", "schema_version", "Desteklenmeyen şema sürümü.");

  const packageId = text(value.package_id, "package_id", 80, out);
  if (packageId && !ID.package.test(packageId)) issue(out, "invalid_id", "package_id", "Paket kimliği küçük harfli slug olmalı.");
  const version = text(value.package_version, "package_version", 64, out);
  if (version && !ID.version.test(version)) issue(out, "invalid_version", "package_version", "Sürüm semver biçiminde olmalı.");
  text(value.title, "title", LIMIT.title, out);
  const start = text(value.start_node_id, "start_node_id", 120, out);
  if (start && !ID.node.test(start)) issue(out, "invalid_id", "start_node_id", "Başlangıç kimliği node:<slug> biçiminde olmalı.");

  let json: string;
  try { json = JSON.stringify(value); }
  catch {
    issue(out, "not_json_serializable", "$", "Paket JSON olarak serileştirilemiyor.");
    return { ok: false, package: null, issues: out };
  }
  if (new TextEncoder().encode(json).length > LIMIT.bytes) issue(out, "package_too_large", "$", "Paket 256 KB sınırını aşıyor.");

  if (!Array.isArray(value.chapters)) {
    issue(out, "invalid_type", "chapters", "chapters bir dizi olmalı.");
    return { ok: false, package: null, issues: out };
  }
  if (value.chapters.length < 1 || value.chapters.length > LIMIT.chapters) {
    issue(out, "limit_exceeded", "chapters", "Paket 1–40 bölüm içermeli.");
  }

  const chapterIds = new Set<string>();
  const nodeIds = new Set<string>();
  const transitionIds = new Set<string>();
  const targets: Array<{ path: string; id: string }> = [];
  let totalNodes = 0;

  value.chapters.forEach((chapter, ci) => {
    const cp = "chapters[" + ci + "]";
    if (!isRecord(chapter)) { issue(out, "invalid_type", cp, "Bölüm nesne olmalı."); return; }
    keys(chapter, ["chapter_id", "title", "description", "nodes"], cp, out);
    const cid = text(chapter.chapter_id, cp + ".chapter_id", 120, out);
    if (cid) {
      if (!ID.chapter.test(cid)) issue(out, "invalid_id", cp + ".chapter_id", "Kimlik chapter:<slug> biçiminde olmalı.");
      if (chapterIds.has(cid)) issue(out, "duplicate_chapter_id", cp + ".chapter_id", "Bölüm kimliği benzersiz olmalı.");
      chapterIds.add(cid);
    }
    text(chapter.title, cp + ".title", LIMIT.title, out);
    text(chapter.description, cp + ".description", LIMIT.description, out);
    if (!Array.isArray(chapter.nodes)) { issue(out, "invalid_type", cp + ".nodes", "nodes bir dizi olmalı."); return; }
    if (chapter.nodes.length < 1 || chapter.nodes.length > LIMIT.nodesPerChapter) {
      issue(out, "limit_exceeded", cp + ".nodes", "Bölüm 1–100 düğüm içermeli.");
    }

    chapter.nodes.forEach((node, ni) => {
      totalNodes += 1;
      const np = cp + ".nodes[" + ni + "]";
      if (!isRecord(node)) { issue(out, "invalid_type", np, "Düğüm nesne olmalı."); return; }
      keys(node, ["node_id", "title", "description", "entry_conditions", "objectives", "npc_refs", "clue_refs", "secret_refs", "completion_conditions", "transitions"], np, out);
      const nid = text(node.node_id, np + ".node_id", 120, out);
      if (nid) {
        if (!ID.node.test(nid)) issue(out, "invalid_id", np + ".node_id", "Kimlik node:<slug> biçiminde olmalı.");
        if (nodeIds.has(nid)) issue(out, "duplicate_node_id", np + ".node_id", "Düğüm kimliği paket genelinde benzersiz olmalı.");
        nodeIds.add(nid);
      }
      text(node.title, np + ".title", LIMIT.title, out);
      text(node.description, np + ".description", LIMIT.description, out);
      stringList(node.entry_conditions, np + ".entry_conditions", LIMIT.conditions, LIMIT.condition, out);
      stringList(node.objectives, np + ".objectives", LIMIT.objectives, LIMIT.objective, out);
      refList(node.npc_refs, np + ".npc_refs", ID.npc, out);
      refList(node.clue_refs, np + ".clue_refs", ID.clue, out);
      refList(node.secret_refs, np + ".secret_refs", ID.secret, out);
      stringList(node.completion_conditions, np + ".completion_conditions", LIMIT.conditions, LIMIT.condition, out);

      if (!Array.isArray(node.transitions)) { issue(out, "invalid_type", np + ".transitions", "transitions bir dizi olmalı."); return; }
      if (node.transitions.length > LIMIT.transitions) issue(out, "limit_exceeded", np + ".transitions", "Düğüm en fazla 30 geçiş içerebilir.");
      node.transitions.forEach((transition, ti) => {
        const tp = np + ".transitions[" + ti + "]";
        if (!isRecord(transition)) { issue(out, "invalid_type", tp, "Geçiş nesne olmalı."); return; }
        keys(transition, ["transition_id", "target_node_id", "description"], tp, out);
        const tid = text(transition.transition_id, tp + ".transition_id", 120, out);
        const target = text(transition.target_node_id, tp + ".target_node_id", 120, out);
        text(transition.description, tp + ".description", 600, out);
        if (tid) {
          if (!ID.transition.test(tid)) issue(out, "invalid_id", tp + ".transition_id", "Kimlik transition:<slug> biçiminde olmalı.");
          if (transitionIds.has(tid)) issue(out, "duplicate_transition_id", tp + ".transition_id", "Geçiş kimliği paket genelinde benzersiz olmalı.");
          transitionIds.add(tid);
        }
        if (target) {
          if (!ID.node.test(target)) issue(out, "invalid_id", tp + ".target_node_id", "Hedef kimliği node:<slug> biçiminde olmalı.");
          else targets.push({ path: tp + ".target_node_id", id: target });
        }
      });
    });
  });

  if (totalNodes > LIMIT.nodes) issue(out, "limit_exceeded", "chapters", "Paket toplamda en fazla 500 düğüm içerebilir.");
  if (start && ID.node.test(start) && !nodeIds.has(start)) issue(out, "missing_start_node", "start_node_id", "Başlangıç düğümü pakette tanımlı değil.");
  for (const edge of targets) {
    if (!nodeIds.has(edge.id)) issue(out, "dangling_transition", edge.path, "Geçiş hedefi pakette bulunmuyor: " + edge.id);
  }

  return out.length ? { ok: false, package: null, issues: out } : { ok: true, package: value, issues: [] };
}
