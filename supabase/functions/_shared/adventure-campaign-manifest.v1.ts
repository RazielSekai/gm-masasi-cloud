/**
 * Strict, pure campaign manifest validation and exact dependency pin resolver.
 *
 * This module validates campaign composition metadata. It does not fetch or
 * register package bytes, write room state, or initialize a live campaign.
 */
type Dict = Record<string, unknown>;
type Issue = { code: string; path: string; message: string };
type PackageKind = "world" | "adventure" | "reference";
type PackagePin = {
  package_id: string;
  package_version: string;
  content_sha256: string;
};
type ValidationResult =
  | { ok: true; manifest: Dict; issues: [] }
  | { ok: false; manifest: null; issues: Issue[] };
type ResolutionResult =
  | { ok: true; dependencies: Array<PackagePin & { package_kind: PackageKind }>; issues: [] }
  | { ok: false; dependencies: null; issues: Issue[] };

export const ADVENTURE_CAMPAIGN_MANIFEST_PROTOCOL = "GM_ADVENTURE_CAMPAIGN_MANIFEST_V1" as const;
export const ADVENTURE_CAMPAIGN_MANIFEST_SCHEMA_VERSION = 1 as const;

const ID = {
  slug: /^[a-z0-9]+(?:-[a-z0-9]+)*$/,
  version: /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-((?:0|[1-9]\d*|\d*[A-Za-z-][0-9A-Za-z-]*)(?:\.(?:0|[1-9]\d*|\d*[A-Za-z-][0-9A-Za-z-]*))*))?(?:\+([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?$/,
  sha256: /^[a-f0-9]{64}$/,
} as const;

const LIMIT = {
  bytes: 256_000,
  adventureModules: 40,
  referencePacks: 100,
  registryEntries: 500,
  title: 140,
} as const;

const PACKAGE_KINDS = ["world", "adventure", "reference"] as const;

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
  if (value !== value.trim()) add(out, "invalid_whitespace", path, "Kimlik alanlarında çevresel boşluk kullanılamaz.");
  return value;
}
function parsePin(value: unknown, path: string, out: Issue[]): PackagePin | null {
  if (!isRecord(value)) {
    add(out, "invalid_type", path, "Paket sürüm referansı nesne olmalı.");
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
    add(out, "invalid_package_version", path + ".package_version", "Paket sürümü tam SemVer olmalı; latest veya dal adı kabul edilmez.");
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
function parsePinList(
  value: unknown,
  path: string,
  max: number,
  out: Issue[],
): PackagePin[] {
  if (!Array.isArray(value)) {
    add(out, "invalid_type", path, "Paket referansları bir dizi olmalı.");
    return [];
  }
  if (value.length > max) add(out, "limit_exceeded", path, "Paket referansı sayısı sınırı aşıyor.");
  const pins: PackagePin[] = [];
  const seen = new Set<string>();
  value.forEach((item, index) => {
    const pin = parsePin(item, path + "[" + index + "]", out);
    if (!pin) return;
    if (seen.has(pin.package_id)) {
      add(out, "duplicate_package_id", path + "[" + index + "].package_id", "Aynı paket türünde bir kimlik yalnızca bir kez kullanılabilir.");
    } else {
      seen.add(pin.package_id);
      pins.push(pin);
    }
  });
  return pins;
}

/** Validate campaign composition and exact package pins. */
export function validateAdventureCampaignManifestV1(value: unknown): ValidationResult {
  const out: Issue[] = [];
  if (!isRecord(value)) {
    add(out, "invalid_root", "$", "Kampanya manifestosu düz bir JSON nesnesi olmalı.");
    return { ok: false, manifest: null, issues: out };
  }
  onlyKeys(value, [
    "protocol", "schema_version", "campaign_id", "campaign_version", "title",
    "world", "adventure_modules", "reference_packs", "start_adventure_id",
  ], "$", out);

  if (value.protocol !== ADVENTURE_CAMPAIGN_MANIFEST_PROTOCOL) {
    add(out, "unsupported_protocol", "protocol", "Desteklenmeyen kampanya manifestosu protokolü.");
  }
  if (value.schema_version !== ADVENTURE_CAMPAIGN_MANIFEST_SCHEMA_VERSION) {
    add(out, "unsupported_schema_version", "schema_version", "Desteklenmeyen kampanya manifestosu şema sürümü.");
  }

  const campaignId = text(value.campaign_id, "campaign_id", 80, out);
  if (campaignId && !ID.slug.test(campaignId)) {
    add(out, "invalid_campaign_id", "campaign_id", "Kampanya kimliği küçük harfli slug olmalı.");
  }
  const campaignVersion = text(value.campaign_version, "campaign_version", 64, out);
  if (campaignVersion && !ID.version.test(campaignVersion)) {
    add(out, "invalid_campaign_version", "campaign_version", "Kampanya sürümü SemVer biçiminde olmalı.");
  }
  text(value.title, "title", LIMIT.title, out);

  let serialized: string;
  try {
    serialized = JSON.stringify(value);
  } catch {
    add(out, "not_json_serializable", "$", "Manifesto JSON olarak serileştirilemiyor.");
    return { ok: false, manifest: null, issues: out };
  }
  if (new TextEncoder().encode(serialized).length > LIMIT.bytes) {
    add(out, "manifest_too_large", "$", "Kampanya manifestosu 256 KB sınırını aşıyor.");
  }

  const world = parsePin(value.world, "world", out);
  const adventureModules = parsePinList(value.adventure_modules, "adventure_modules", LIMIT.adventureModules, out);
  const referencePacks = parsePinList(value.reference_packs, "reference_packs", LIMIT.referencePacks, out);

  const startAdventureId = text(value.start_adventure_id, "start_adventure_id", 80, out);
  if (startAdventureId && !ID.slug.test(startAdventureId)) {
    add(out, "invalid_start_adventure_id", "start_adventure_id", "Başlangıç macera kimliği küçük harfli slug olmalı.");
  }
  if (startAdventureId && !adventureModules.some((pin) => pin.package_id === startAdventureId)) {
    add(out, "start_adventure_not_in_manifest", "start_adventure_id", "Başlangıç macerası adventure_modules içinde tam bir paket olarak pinlenmeli.");
  }

  if (out.length) return { ok: false, manifest: null, issues: out };
  return { ok: true, manifest: value, issues: [] };
}

/**
 * Resolve manifest pins against a trusted, server-read package registry index.
 * This checks exact identity, version, kind and content digest only; each
 * package's own schema validator and raw-byte digest verification remain
 * mandatory before a caller may use the loaded payload.
 */
export function resolveAdventureCampaignDependenciesV1(
  manifestValue: unknown,
  availableValue: unknown,
): ResolutionResult {
  const manifestResult = validateAdventureCampaignManifestV1(manifestValue);
  if (!manifestResult.ok) return { ok: false, dependencies: null, issues: manifestResult.issues };

  const out: Issue[] = [];
  if (!Array.isArray(availableValue)) {
    add(out, "invalid_registry_index", "available", "Güvenilir paket kayıt dizini gerekli.");
    return { ok: false, dependencies: null, issues: out };
  }
  if (availableValue.length > LIMIT.registryEntries) {
    add(out, "registry_index_too_large", "available", "Paket kayıt dizini en fazla 500 öğe içerebilir.");
  }

  const available = new Map<string, PackagePin & { package_kind: PackageKind }>();
  availableValue.forEach((entry, index) => {
    const path = "available[" + index + "]";
    if (!isRecord(entry)) {
      add(out, "invalid_registry_entry", path, "Paket kayıt girdisi nesne olmalı.");
      return;
    }
    onlyKeys(entry, ["package_kind", "package_id", "package_version", "content_sha256"], path, out);
    const kind = entry.package_kind;
    if (!PACKAGE_KINDS.includes(kind as PackageKind)) {
      add(out, "invalid_package_kind", path + ".package_kind", "Paket türü world, adventure veya reference olmalı.");
      return;
    }
    const pin = parsePin({
      package_id: entry.package_id,
      package_version: entry.package_version,
      content_sha256: entry.content_sha256,
    }, path, out);
    if (!pin) return;
    const key = String(kind) + ":" + pin.package_id + "@" + pin.package_version;
    if (available.has(key)) {
      add(out, "duplicate_registry_entry", path, "Kayıt dizininde aynı paket türü, kimliği ve sürümü birden fazla kez bulunuyor.");
      return;
    }
    available.set(key, { ...pin, package_kind: kind as PackageKind });
  });

  const manifest = manifestResult.manifest;
  const expected: Array<PackagePin & { package_kind: PackageKind }> = [
    { ...(manifest.world as PackagePin), package_kind: "world" },
    ...(manifest.adventure_modules as PackagePin[]).map((pin) => ({ ...pin, package_kind: "adventure" as const })),
    ...(manifest.reference_packs as PackagePin[]).map((pin) => ({ ...pin, package_kind: "reference" as const })),
  ];
  const resolved: Array<PackagePin & { package_kind: PackageKind }> = [];

  for (const pin of expected) {
    const key = pin.package_kind + ":" + pin.package_id + "@" + pin.package_version;
    const found = available.get(key);
    if (!found) {
      add(out, "dependency_missing", "manifest." + pin.package_kind, "Pinlenmiş paket kayıt dizininde bulunamadı: " + pin.package_id + "@" + pin.package_version);
      continue;
    }
    if (found.content_sha256 !== pin.content_sha256) {
      add(out, "dependency_digest_mismatch", "manifest." + pin.package_kind + "." + pin.package_id, "Paket içeriğinin SHA-256 özeti manifestodaki sabit özetle eşleşmiyor.");
      continue;
    }
    resolved.push(found);
  }

  return out.length
    ? { ok: false, dependencies: null, issues: out }
    : { ok: true, dependencies: resolved, issues: [] };
}
