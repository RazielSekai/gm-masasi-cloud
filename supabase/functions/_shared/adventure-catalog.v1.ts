/**
 * Strict, static catalogue contract for versioned GM Masası adventure packages.
 *
 * The catalogue is an allow-list, not a campaign selector. Callers must supply
 * an exact package_id + package_version from trusted server-side context.
 */
type Dict = Record<string, unknown>;
type Issue = { code: string; path: string; message: string };
type Entry = {
  package_id: string;
  package_version: string;
  status: "draft" | "published" | "retired";
  path: string;
};
type Catalog = {
  protocol: "GM_ADVENTURE_CATALOG_V1";
  schema_version: 1;
  packages: Entry[];
};
type Validation =
  | { ok: true; catalog: Catalog; issues: [] }
  | { ok: false; catalog: null; issues: Issue[] };

export const ADVENTURE_CATALOG_PROTOCOL = "GM_ADVENTURE_CATALOG_V1" as const;
export const ADVENTURE_CATALOG_SCHEMA_VERSION = 1 as const;
export const ADVENTURE_CATALOG_PATH = "adventures/catalog.v1.json" as const;

const PACKAGE_ID = /^[a-z0-9]+(?:-[a-z0-9]+)*$/;
const SEMVER = /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-((?:0|[1-9]\d*|\d*[A-Za-z-][0-9A-Za-z-]*)(?:\.(?:0|[1-9]\d*|\d*[A-Za-z-][0-9A-Za-z-]*))*))?(?:\+([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?$/;
const MAX_CATALOG_BYTES = 128 * 1024;
const MAX_ENTRIES = 200;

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
    if (!set.has(key)) add(out, "unknown_key", path + "." + key, "Katalogda bu alana izin verilmiyor.");
  }
}

function canonicalPackagePath(packageId: string, packageVersion: string): string {
  return "packages/" + packageId + "/" + packageVersion + ".json";
}

/** Empty catalogues are valid during source-structure setup; no package is assignable then. */
export function validateAdventureCatalog(value: unknown): Validation {
  const out: Issue[] = [];
  if (!isRecord(value)) {
    add(out, "invalid_root", "$", "Macera kataloğu düz bir JSON nesnesi olmalı.");
    return { ok: false, catalog: null, issues: out };
  }

  onlyKeys(value, ["protocol", "schema_version", "packages"], "$", out);
  if (value.protocol !== ADVENTURE_CATALOG_PROTOCOL) {
    add(out, "unsupported_protocol", "protocol", "Desteklenmeyen katalog protokolü.");
  }
  if (value.schema_version !== ADVENTURE_CATALOG_SCHEMA_VERSION) {
    add(out, "unsupported_schema_version", "schema_version", "Desteklenmeyen katalog şema sürümü.");
  }

  let serialized: string;
  try {
    serialized = JSON.stringify(value);
  } catch {
    add(out, "not_json_serializable", "$", "Katalog JSON olarak serileştirilemiyor.");
    return { ok: false, catalog: null, issues: out };
  }
  if (new TextEncoder().encode(serialized).byteLength > MAX_CATALOG_BYTES) {
    add(out, "catalog_too_large", "$", "Katalog 128 KB sınırını aşıyor.");
  }

  if (!Array.isArray(value.packages)) {
    add(out, "invalid_type", "packages", "packages bir dizi olmalı.");
    return { ok: false, catalog: null, issues: out };
  }
  if (value.packages.length > MAX_ENTRIES) {
    add(out, "limit_exceeded", "packages", "Katalog en fazla 200 paket sürümü içerebilir.");
  }

  const seen = new Set<string>();
  const entries: Entry[] = [];
  value.packages.forEach((raw, index) => {
    const path = "packages[" + index + "]";
    if (!isRecord(raw)) {
      add(out, "invalid_type", path, "Paket katalog girdisi nesne olmalı.");
      return;
    }

    onlyKeys(raw, ["package_id", "package_version", "status", "path"], path, out);
    const packageId = raw.package_id;
    const packageVersion = raw.package_version;
    const status = raw.status;
    const sourcePath = raw.path;

    if (typeof packageId !== "string" || !PACKAGE_ID.test(packageId) || packageId.length > 80) {
      add(out, "invalid_package_id", path + ".package_id", "Paket kimliği küçük harfli slug olmalı.");
    }
    if (typeof packageVersion !== "string" || packageVersion.length > 64 || !SEMVER.test(packageVersion)) {
      add(out, "invalid_package_version", path + ".package_version", "Paket sürümü semver biçiminde olmalı.");
    }
    if (status !== "draft" && status !== "published" && status !== "retired") {
      add(out, "invalid_status", path + ".status", "Durum draft, published veya retired olmalı.");
    }

    const validIdentity = typeof packageId === "string" && PACKAGE_ID.test(packageId) &&
      packageId.length <= 80 && typeof packageVersion === "string" &&
      packageVersion.length <= 64 && SEMVER.test(packageVersion);
    if (validIdentity) {
      const key = packageId + "@" + packageVersion;
      if (seen.has(key)) add(out, "duplicate_package_version", path, "Paket kimliği ve sürüm çifti benzersiz olmalı.");
      seen.add(key);

      const expectedPath = canonicalPackagePath(packageId, packageVersion);
      if (sourcePath !== expectedPath) {
        add(out, "noncanonical_package_path", path + ".path", "Kaynak yolu kimlik ve sürümden türetilen sabit yol olmalı: " + expectedPath);
      }
      if (status === "draft" || status === "published" || status === "retired") {
        entries.push({
          package_id: packageId,
          package_version: packageVersion,
          status,
          path: expectedPath,
        });
      }
    } else if (typeof sourcePath !== "string") {
      add(out, "invalid_path", path + ".path", "Paket yolu metin olmalı.");
    }
  });

  if (out.length > 0) return { ok: false, catalog: null, issues: out };
  return {
    ok: true,
    catalog: {
      protocol: ADVENTURE_CATALOG_PROTOCOL,
      schema_version: ADVENTURE_CATALOG_SCHEMA_VERSION,
      packages: entries,
    },
    issues: [],
  };
}

export type ResolveAdventureCatalogEntryResult =
  | { ok: true; entry: Entry }
  | { ok: false; code: "CATALOG_INVALID" | "PACKAGE_VERSION_NOT_LISTED" | "PACKAGE_VERSION_NOT_PUBLISHED"; issues?: Issue[] };

/**
 * Resolve only an exact, explicitly published version. No "latest", default,
 * fuzzy match, model-selected path, or implicit package assignment is allowed.
 */
export function resolvePublishedAdventureCatalogEntry(
  catalogValue: unknown,
  packageId: string,
  packageVersion: string,
): ResolveAdventureCatalogEntryResult {
  const validation = validateAdventureCatalog(catalogValue);
  if (!validation.ok) return { ok: false, code: "CATALOG_INVALID", issues: validation.issues };

  const entry = validation.catalog.packages.find((item) =>
    item.package_id === packageId && item.package_version === packageVersion
  );
  if (!entry) return { ok: false, code: "PACKAGE_VERSION_NOT_LISTED" };
  if (entry.status !== "published") return { ok: false, code: "PACKAGE_VERSION_NOT_PUBLISHED" };
  return { ok: true, entry };
}
