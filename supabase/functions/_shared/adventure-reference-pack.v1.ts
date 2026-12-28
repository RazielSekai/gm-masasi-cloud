/**
 * Strict, pure validation and safe audience projection for reusable adventure
 * reference packs (NPCs, locations, factions, clues, secrets, lore and items).
 *
 * This module is deliberately storage- and model-independent. It never writes
 * state and never treats narrative text as evidence of a world change.
 */
type Dict = Record<string, unknown>;
type Issue = { code: string; path: string; message: string };
type ValidationResult =
  | { ok: true; pack: Dict; issues: [] }
  | { ok: false; pack: null; issues: Issue[] };
type ProjectionResult =
  | { ok: true; projection: Dict; issues: [] }
  | { ok: false; projection: null; issues: Issue[] };

export const ADVENTURE_REFERENCE_PACK_PROTOCOL = "GM_ADVENTURE_REFERENCE_PACK_V1" as const;
export const ADVENTURE_REFERENCE_PACK_SCHEMA_VERSION = 1 as const;

const ID = {
  package: /^[a-z0-9]+(?:-[a-z0-9]+)*$/,
  version: /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-((?:0|[1-9]\d*|\d*[A-Za-z-][0-9A-Za-z-]*)(?:\.(?:0|[1-9]\d*|\d*[A-Za-z-][0-9A-Za-z-]*))*))?(?:\+([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?$/,
  npc: /^npc:[a-z0-9]+(?:-[a-z0-9]+)*$/,
  location: /^location:[a-z0-9]+(?:-[a-z0-9]+)*$/,
  region: /^region:[a-z0-9]+(?:-[a-z0-9]+)*$/,
  faction: /^faction:[a-z0-9]+(?:-[a-z0-9]+)*$/,
  clue: /^clue:[a-z0-9]+(?:-[a-z0-9]+)*$/,
  secret: /^secret:[a-z0-9]+(?:-[a-z0-9]+)*$/,
  lore: /^lore:[a-z0-9]+(?:-[a-z0-9]+)*$/,
  item: /^item:[a-z0-9]+(?:-[a-z0-9]+)*$/,
  knowledge: /^knowledge:[a-z0-9]+(?:-[a-z0-9]+)*$/,
} as const;

const LIMIT = {
  bytes: 256_000,
  records: 200,
  knowledgePerNpc: 40,
  tagsPerRecord: 16,
  title: 140,
  name: 160,
  summary: 4_000,
  gmNotes: 8_000,
  knowledgeText: 3_000,
  tag: 48,
} as const;

const KINDS = ["npc", "location", "region", "faction", "clue", "secret", "lore", "item"] as const;
type Kind = typeof KINDS[number];
type PlayerVisibility = "gm_only" | "public" | "discoverable";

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
  for (const key of Object.keys(value)) {
    if (!set.has(key)) add(out, "unknown_key", path + "." + key, "Bu alana izin verilmiyor.");
  }
}
function text(value: unknown, path: string, max: number, out: Issue[]): string | null {
  if (typeof value !== "string") {
    add(out, "invalid_type", path, "Metin alanı string olmalı.");
    return null;
  }
  if (!value.trim()) {
    add(out, "required", path, "Boş metin kabul edilmiyor.");
    return null;
  }
  if (value.length > max) {
    add(out, "limit_exceeded", path, "Metin uzunluk sınırını aşıyor.");
    return null;
  }
  if (/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/.test(value)) {
    add(out, "control_character", path, "Desteklenmeyen kontrol karakteri içeriyor.");
    return null;
  }
  return value;
}
function stringList(
  value: unknown,
  path: string,
  maxItems: number,
  maxLength: number,
  out: Issue[],
): string[] | null {
  if (!Array.isArray(value)) {
    add(out, "invalid_type", path, "Bu alan metin dizisi olmalı.");
    return null;
  }
  if (value.length > maxItems) add(out, "limit_exceeded", path, "Dizi öğe sınırını aşıyor.");
  const result: string[] = [];
  const seen = new Set<string>();
  value.forEach((item, index) => {
    const parsed = text(item, path + "[" + index + "]", maxLength, out);
    if (parsed === null) return;
    if (parsed !== parsed.trim()) add(out, "invalid_whitespace", path + "[" + index + "]", "Kimlik ve etiketlerde çevresel boşluk kullanılamaz.");
    const normalized = parsed.trim();
    if (seen.has(normalized)) add(out, "duplicate_value", path + "[" + index + "]", "Tekrarlanan değer kullanılamaz.");
    else {
      seen.add(normalized);
      result.push(parsed);
    }
  });
  return result;
}
function visibility(value: unknown, path: string, out: Issue[]): value is PlayerVisibility {
  if (value === "gm_only" || value === "public" || value === "discoverable") return true;
  add(out, "invalid_visibility", path, "Görünürlük gm_only, public veya discoverable olmalı.");
  return false;
}
function kindForRefId(value: unknown): Kind | null {
  if (typeof value !== "string") return null;
  for (const kind of KINDS) if (ID[kind].test(value)) return kind;
  return null;
}

/**
 * Validate an immutable, versioned collection of reusable reference records.
 * Cross-package dependency resolution is intentionally a separate operation.
 */
export function validateAdventureReferencePackV1(value: unknown): ValidationResult {
  const out: Issue[] = [];
  if (!isRecord(value)) {
    add(out, "invalid_root", "$", "Referans paketi düz bir JSON nesnesi olmalı.");
    return { ok: false, pack: null, issues: out };
  }

  onlyKeys(value, [
    "protocol", "schema_version", "package_id", "package_version", "title", "records",
  ], "$", out);
  if (value.protocol !== ADVENTURE_REFERENCE_PACK_PROTOCOL) {
    add(out, "unsupported_protocol", "protocol", "Desteklenmeyen referans paketi protokolü.");
  }
  if (value.schema_version !== ADVENTURE_REFERENCE_PACK_SCHEMA_VERSION) {
    add(out, "unsupported_schema_version", "schema_version", "Desteklenmeyen referans paketi şema sürümü.");
  }

  const packageId = text(value.package_id, "package_id", 80, out);
  if (packageId && !ID.package.test(packageId)) add(out, "invalid_id", "package_id", "Paket kimliği küçük harfli slug olmalı.");
  const version = text(value.package_version, "package_version", 64, out);
  if (version && !ID.version.test(version)) add(out, "invalid_version", "package_version", "Sürüm semver biçiminde olmalı.");
  text(value.title, "title", LIMIT.title, out);

  let serialized: string;
  try {
    serialized = JSON.stringify(value);
  } catch {
    add(out, "not_json_serializable", "$", "Paket JSON olarak serileştirilemiyor.");
    return { ok: false, pack: null, issues: out };
  }
  if (new TextEncoder().encode(serialized).length > LIMIT.bytes) {
    add(out, "package_too_large", "$", "Referans paketi 256 KB sınırını aşıyor.");
  }

  if (!Array.isArray(value.records)) {
    add(out, "invalid_type", "records", "records bir dizi olmalı.");
    return { ok: false, pack: null, issues: out };
  }
  if (value.records.length < 1 || value.records.length > LIMIT.records) {
    add(out, "limit_exceeded", "records", "Paket 1–200 referans kaydı içermeli.");
  }

  const refIds = new Set<string>();
  const knowledgeIds = new Set<string>();
  value.records.forEach((record, index) => {
    const path = "records[" + index + "]";
    if (!isRecord(record)) {
      add(out, "invalid_type", path, "Referans kaydı nesne olmalı.");
      return;
    }
    onlyKeys(record, [
      "ref_id", "kind", "name", "summary", "player_visibility", "tags", "gm_notes", "knowledge",
    ], path, out);

    const refId = text(record.ref_id, path + ".ref_id", 120, out);
    const derivedKind = kindForRefId(refId);
    if (!derivedKind) {
      add(out, "invalid_reference_id", path + ".ref_id", "Referans kimliği desteklenen tür öneklerinden birini kullanmalı.");
    } else if (record.kind !== derivedKind) {
      add(out, "reference_kind_mismatch", path + ".kind", "kind alanı ref_id önekiyle eşleşmeli.");
    }
    if (refId) {
      if (refIds.has(refId)) add(out, "duplicate_reference_id", path + ".ref_id", "Referans kimliği paket genelinde benzersiz olmalı.");
      refIds.add(refId);
    }
    if (!KINDS.includes(record.kind as Kind)) {
      add(out, "invalid_kind", path + ".kind", "Desteklenmeyen referans türü.");
    }

    text(record.name, path + ".name", LIMIT.name, out);
    text(record.summary, path + ".summary", LIMIT.summary, out);
    visibility(record.player_visibility, path + ".player_visibility", out);
    if (record.tags !== undefined) stringList(record.tags, path + ".tags", LIMIT.tagsPerRecord, LIMIT.tag, out);
    if (record.gm_notes !== undefined) text(record.gm_notes, path + ".gm_notes", LIMIT.gmNotes, out);

    if (record.knowledge !== undefined) {
      if (record.kind !== "npc") {
        add(out, "knowledge_not_supported_for_kind", path + ".knowledge", "V1'de başlangıç bilgi listesi yalnızca NPC kayıtlarında kullanılabilir.");
      }
      if (!Array.isArray(record.knowledge)) {
        add(out, "invalid_type", path + ".knowledge", "knowledge bir dizi olmalı.");
        return;
      }
      if (record.knowledge.length > LIMIT.knowledgePerNpc) {
        add(out, "limit_exceeded", path + ".knowledge", "Bir NPC en fazla 40 bilgi kaydı içerebilir.");
      }
      record.knowledge.forEach((fact, factIndex) => {
        const factPath = path + ".knowledge[" + factIndex + "]";
        if (!isRecord(fact)) {
          add(out, "invalid_type", factPath, "NPC bilgi kaydı nesne olmalı.");
          return;
        }
        onlyKeys(fact, [
          "knowledge_id", "content", "initial_knowledge", "player_visibility",
        ], factPath, out);
        const knowledgeId = text(fact.knowledge_id, factPath + ".knowledge_id", 120, out);
        if (knowledgeId && !ID.knowledge.test(knowledgeId)) {
          add(out, "invalid_knowledge_id", factPath + ".knowledge_id", "Bilgi kimliği knowledge:<slug> biçiminde olmalı.");
        }
        if (knowledgeId) {
          if (knowledgeIds.has(knowledgeId)) {
            add(out, "duplicate_knowledge_id", factPath + ".knowledge_id", "Bilgi kimliği referans paketi genelinde benzersiz olmalı.");
          }
          knowledgeIds.add(knowledgeId);
        }
        text(fact.content, factPath + ".content", LIMIT.knowledgeText, out);
        if (fact.initial_knowledge !== "knows" && fact.initial_knowledge !== "does_not_know") {
          add(out, "invalid_initial_knowledge", factPath + ".initial_knowledge", "Başlangıç bilgisi knows veya does_not_know olmalı.");
        }
        visibility(fact.player_visibility, factPath + ".player_visibility", out);
      });
    }
  });

  return out.length ? { ok: false, pack: null, issues: out } : { ok: true, pack: value, issues: [] };
}

export type AdventureReferenceProjectionOptionsV1 = {
  audience: "gm" | "player";
  discovered_ref_ids?: string[];
  discovered_knowledge_ids?: string[];
};

/**
 * Project a validated reference pack for a GM or player.
 *
 * Player projections are built from an explicit allow-list. GM notes, hidden
 * records, undisclosed knowledge and initial_knowledge flags are never copied
 * into a player projection.
 */
export function projectAdventureReferencePackV1(
  value: unknown,
  options: AdventureReferenceProjectionOptionsV1,
): ProjectionResult {
  const validated = validateAdventureReferencePackV1(value);
  if (!validated.ok) return { ok: false, projection: null, issues: validated.issues };

  const out: Issue[] = [];
  if (!isRecord(options)) {
    add(out, "invalid_projection_options", "options", "Görünürlük seçenekleri nesne olmalı.");
    return { ok: false, projection: null, issues: out };
  }
  onlyKeys(options, ["audience", "discovered_ref_ids", "discovered_knowledge_ids"], "options", out);
  if (options.audience !== "gm" && options.audience !== "player") {
    add(out, "invalid_audience", "options.audience", "Hedef kitle gm veya player olmalı.");
  }
  const discoveredRefs = options.discovered_ref_ids === undefined
    ? []
    : stringList(options.discovered_ref_ids, "options.discovered_ref_ids", 2_000, 120, out) ?? [];
  const discoveredKnowledge = options.discovered_knowledge_ids === undefined
    ? []
    : stringList(options.discovered_knowledge_ids, "options.discovered_knowledge_ids", 4_000, 120, out) ?? [];
  if (out.length) return { ok: false, projection: null, issues: out };

  const pack = validated.pack;
  if (options.audience === "gm") {
    return {
      ok: true,
      projection: {
        protocol: pack.protocol,
        schema_version: pack.schema_version,
        package_id: pack.package_id,
        package_version: pack.package_version,
        title: pack.title,
        records: pack.records,
      },
      issues: [],
    };
  }

  const refAllow = new Set(discoveredRefs);
  const knowledgeAllow = new Set(discoveredKnowledge);
  const projectedRecords: Dict[] = [];
  for (const record of pack.records as Dict[]) {
    const playerVisibility = record.player_visibility;
    if (playerVisibility === "gm_only") continue;
    if (playerVisibility === "discoverable" && !refAllow.has(String(record.ref_id))) continue;

    const projected: Dict = {
      ref_id: record.ref_id,
      kind: record.kind,
      name: record.name,
      summary: record.summary,
    };
    if (Array.isArray(record.tags)) projected.tags = record.tags;
    if (Array.isArray(record.knowledge)) {
      const facts = record.knowledge
        .filter((fact): fact is Dict => isRecord(fact))
        .filter((fact) => fact.player_visibility === "public" ||
          (fact.player_visibility === "discoverable" && knowledgeAllow.has(String(fact.knowledge_id))))
        .map((fact) => ({
          knowledge_id: fact.knowledge_id,
          content: fact.content,
        }));
      if (facts.length) projected.knowledge = facts;
    }
    projectedRecords.push(projected);
  }

  return {
    ok: true,
    projection: {
      protocol: pack.protocol,
      schema_version: pack.schema_version,
      package_id: pack.package_id,
      package_version: pack.package_version,
      title: pack.title,
      records: projectedRecords,
    },
    issues: [],
  };
}
