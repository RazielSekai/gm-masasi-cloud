/**
 * Immutable world package contract.
 *
 * A world package owns setting-level identity and pins reusable world
 * reference packs. It does not contain mutable campaign or room state.
 */
type Dict = Record<string, unknown>;
type Issue = { code: string; path: string; message: string };
type Pin = { package_id: string; package_version: string; content_sha256: string };
type ValidationResult =
  | { ok: true; world: Dict; issues: [] }
  | { ok: false; world: null; issues: Issue[] };
type ResolutionResult =
  | { ok: true; reference_packs: Pin[]; issues: [] }
  | { ok: false; reference_packs: null; issues: Issue[] };

export const ADVENTURE_WORLD_PACKAGE_PROTOCOL = "GM_ADVENTURE_WORLD_PACKAGE_V1" as const;
export const ADVENTURE_WORLD_PACKAGE_SCHEMA_VERSION = 1 as const;

const ID = {
  slug: /^[a-z0-9]+(?:-[a-z0-9]+)*$/,
  version: /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-((?:0|[1-9]\d*|\d*[A-Za-z-][0-9A-Za-z-]*)(?:\.(?:0|[1-9]\d*|\d*[A-Za-z-][0-9A-Za-z-]*))*))?(?:\+([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?$/,
  sha256: /^[a-f0-9]{64}$/,
} as const;

const LIMIT = { bytes: 256_000, referencePacks: 100, title: 140, summary: 12_000 } as const;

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
  for (const key of Object.keys(value)) if (!set.has(key)) {
    add(out, "unknown_key", path + "." + key, "Bu alana izin verilmiyor.");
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
  if (value !== value.trim()) add(out, "invalid_whitespace", path, "Kimlik alanlarında çevresel boşluk kullanılamaz.");
  return value;
}
function parsePin(value: unknown, path: string, out: Issue[]): Pin | null {
  if (!isRecord(value)) {
    add(out, "invalid_type", path, "Referans paketi sabitlemesi nesne olmalı.");
    return null;
  }
  onlyKeys(value, ["package_id", "package_version", "content_sha256"], path, out);
  const packageId = text(value.package_id, path + ".package_id", 80, out);
  const packageVersion = text(value.package_version, path + ".package_version", 64, out);
  const digest = text(value.content_sha256, path + ".content_sha256", 64, out);
  let valid = true;
  if (packageId && !ID.slug.test(packageId)) {
    add(out, "invalid_package_id", path + ".package_id", "Paket kimliği küçük harfli slug olmalı.");
    valid = false;
  }
  if (packageVersion && !ID.version.test(packageVersion)) {
    add(out, "invalid_package_version", path + ".package_version", "Paket sürümü tam SemVer olmalı.");
    valid = false;
  }
  if (digest && !ID.sha256.test(digest)) {
    add(out, "invalid_content_digest", path + ".content_sha256", "İçerik özeti 64 küçük harfli hexadecimal SHA-256 olmalı.");
    valid = false;
  }
  if (!packageId || !packageVersion || !digest) valid = false;
  return valid ? {
    package_id: packageId as string,
    package_version: packageVersion as string,
    content_sha256: digest as string,
  } : null;
}

/** Validate the world identity and its exact world-level reference dependencies. */
export function validateAdventureWorldPackageV1(value: unknown): ValidationResult {
  const out: Issue[] = [];
  if (!isRecord(value)) {
    add(out, "invalid_root", "$", "Dünya paketi düz bir JSON nesnesi olmalı.");
    return { ok: false, world: null, issues: out };
  }
  onlyKeys(value, [
    "protocol", "schema_version", "package_id", "package_version", "title", "summary", "reference_packs",
  ], "$", out);
  if (value.protocol !== ADVENTURE_WORLD_PACKAGE_PROTOCOL) {
    add(out, "unsupported_protocol", "protocol", "Desteklenmeyen dünya paketi protokolü.");
  }
  if (value.schema_version !== ADVENTURE_WORLD_PACKAGE_SCHEMA_VERSION) {
    add(out, "unsupported_schema_version", "schema_version", "Desteklenmeyen dünya paketi şema sürümü.");
  }

  const packageId = text(value.package_id, "package_id", 80, out);
  if (packageId && !ID.slug.test(packageId)) add(out, "invalid_package_id", "package_id", "Dünya paketi kimliği küçük harfli slug olmalı.");
  const packageVersion = text(value.package_version, "package_version", 64, out);
  if (packageVersion && !ID.version.test(packageVersion)) add(out, "invalid_package_version", "package_version", "Dünya paketi sürümü SemVer biçiminde olmalı.");
  text(value.title, "title", LIMIT.title, out);
  text(value.summary, "summary", LIMIT.summary, out);

  let serialized: string;
  try {
    serialized = JSON.stringify(value);
  } catch {
    add(out, "not_json_serializable", "$", "Dünya paketi JSON olarak serileştirilemiyor.");
    return { ok: false, world: null, issues: out };
  }
  if (new TextEncoder().encode(serialized).length > LIMIT.bytes) {
    add(out, "world_package_too_large", "$", "Dünya paketi 256 KB sınırını aşıyor.");
  }

  if (!Array.isArray(value.reference_packs)) {
    add(out, "invalid_type", "reference_packs", "Dünya referans paketleri bir dizi olmalı.");
  } else {
    if (value.reference_packs.length > LIMIT.referencePacks) {
      add(out, "limit_exceeded", "reference_packs", "Dünya en fazla 100 referans paketi pinleyebilir.");
    }
    const seen = new Set<string>();
    value.reference_packs.forEach((item, index) => {
      const pin = parsePin(item, "reference_packs[" + index + "]", out);
      if (!pin) return;
      if (seen.has(pin.package_id)) {
        add(out, "duplicate_reference_package", "reference_packs[" + index + "].package_id", "Dünya içinde aynı referans paketi kimliği bir kez pinlenebilir.");
      } else {
        seen.add(pin.package_id);
      }
    });
  }

  return out.length ? { ok: false, world: null, issues: out } : { ok: true, world: value, issues: [] };
}

/**
 * Resolve world-level reference pins against a trusted server-side registry
 * index. Payload parsing and SHA-256 verification of raw stored bytes must
 * happen in the trusted loader before use.
 */
export function resolveAdventureWorldReferencePacksV1(
  worldValue: unknown,
  availableValue: unknown,
): ResolutionResult {
  const worldResult = validateAdventureWorldPackageV1(worldValue);
  if (!worldResult.ok) return { ok: false, reference_packs: null, issues: worldResult.issues };
  const out: Issue[] = [];
  if (!Array.isArray(availableValue)) {
    add(out, "invalid_registry_index", "available", "Güvenilir referans paketi kayıt dizini gerekli.");
    return { ok: false, reference_packs: null, issues: out };
  }
  if (availableValue.length > 500) add(out, "registry_index_too_large", "available", "Kayıt dizini en fazla 500 öğe içerebilir.");

  const available = new Map<string, Pin>();
  availableValue.forEach((entry, index) => {
    const path = "available[" + index + "]";
    if (!isRecord(entry)) {
      add(out, "invalid_registry_entry", path, "Kayıt girdisi nesne olmalı.");
      return;
    }
    onlyKeys(entry, ["package_id", "package_version", "content_sha256"], path, out);
    const pin = parsePin(entry, path, out);
    if (!pin) return;
    const key = pin.package_id + "@" + pin.package_version;
    if (available.has(key)) {
      add(out, "duplicate_registry_entry", path, "Aynı referans paketi sürümü kayıt dizininde birden fazla kez bulunuyor.");
      return;
    }
    available.set(key, pin);
  });

  const resolved: Pin[] = [];
  for (const expected of worldResult.world.reference_packs as Dict[]) {
    const key = String(expected.package_id) + "@" + String(expected.package_version);
    const found = available.get(key);
    if (!found) {
      add(out, "world_reference_missing", "world.reference_packs", "Dünya referans paketi bulunamadı: " + key);
      continue;
    }
    if (found.content_sha256 !== expected.content_sha256) {
      add(out, "world_reference_digest_mismatch", "world.reference_packs." + expected.package_id, "Dünya referans paketinin digest'i sabitlenmiş değerle eşleşmiyor.");
      continue;
    }
    resolved.push(found);
  }

  return out.length
    ? { ok: false, reference_packs: null, issues: out }
    : { ok: true, reference_packs: resolved, issues: [] };
}
