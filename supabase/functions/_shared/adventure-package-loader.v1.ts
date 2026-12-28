/**
 * Trusted, dependency-injected campaign package loader.
 *
 * The injected byte source must be server-only (for example a private Storage
 * bucket or service-role registry). This module verifies exact raw bytes,
 * hashes before parsing, validates every package schema and checks all
 * adventure-to-reference links. It has no network or database side effects.
 */
import { validateAdventureCampaignManifestV1 } from "./adventure-campaign-manifest.v1.ts";
import { validateAdventureWorldPackageV1 } from "./adventure-world-package.v1.ts";
import { validateAdventurePackage } from "./adventure-package.v1.ts";
import { validateAdventureReferencePackV1 } from "./adventure-reference-pack.v1.ts";

type Dict = Record<string, unknown>;
type Issue = { code: string; path: string; message: string };
type PackageKind = "world" | "adventure" | "reference";
type PackagePin = {
  package_kind: PackageKind;
  package_id: string;
  package_version: string;
  content_sha256: string;
};
type LoadedPackage = PackagePin & { package_value: Dict };
type LoaderResult =
  | {
      ok: true;
      campaign: {
        manifest: Dict;
        world: Dict;
        adventure_modules: Dict[];
        reference_packs: Dict[];
      };
      loaded_packages: LoadedPackage[];
      issues: [];
    }
  | { ok: false; campaign: null; loaded_packages: []; issues: Issue[] };

const SHA256 = /^[a-f0-9]{64}$/;
const REFERENCE_FIELDS = [
  ["npc_refs", "npc"],
  ["location_refs", "location"],
  ["region_refs", "region"],
  ["faction_refs", "faction"],
  ["clue_refs", "clue"],
  ["secret_refs", "secret"],
  ["lore_refs", "lore"],
  ["item_refs", "item"],
] as const;
const LIMIT = { packageBytes: 256_000, dependencies: 200 } as const;

export type AdventurePackageByteRequestV1 = {
  package_kind: PackageKind;
  package_id: string;
  package_version: string;
};

export type AdventurePackageByteSourceV1 = (
  request: AdventurePackageByteRequestV1,
) => Promise<Uint8Array | ArrayBuffer | null>;

export type LoadAdventureCampaignPackagesInputV1 = {
  manifestValue: unknown;
  fetchPackageBytes: AdventurePackageByteSourceV1;
};

function add(out: Issue[], code: string, path: string, message: string): void {
  out.push({ code, path, message });
}
function isRecord(value: unknown): value is Dict {
  if (value === null || typeof value !== "object" || Array.isArray(value)) return false;
  const proto = Object.getPrototypeOf(value);
  return proto === Object.prototype || proto === null;
}
function packageKey(kind: PackageKind, id: string, version: string): string {
  return kind + ":" + id + "@" + version;
}
function hex(bytes: Uint8Array): string {
  return Array.from(bytes, (value) => value.toString(16).padStart(2, "0")).join("");
}
async function sha256(bytes: Uint8Array): Promise<string | null> {
  if (!globalThis.crypto?.subtle) return null;
  const digest = await globalThis.crypto.subtle.digest("SHA-256", bytes);
  return hex(new Uint8Array(digest));
}
function toBytes(value: Uint8Array | ArrayBuffer): Uint8Array {
  return value instanceof Uint8Array ? value : new Uint8Array(value);
}
function identityMatches(pkg: Dict, pin: PackagePin): boolean {
  return pkg.package_id === pin.package_id && pkg.package_version === pin.package_version;
}
function validatePackage(kind: PackageKind, value: unknown) {
  if (kind === "world") return validateAdventureWorldPackageV1(value);
  if (kind === "adventure") return validateAdventurePackage(value);
  return validateAdventureReferencePackV1(value);
}
function collectPins(manifest: Dict, out: Issue[]): PackagePin[] {
  const world = manifest.world as Dict;
  const pins: PackagePin[] = [{
    package_kind: "world",
    package_id: String(world.package_id),
    package_version: String(world.package_version),
    content_sha256: String(world.content_sha256),
  }];
  for (const pin of manifest.adventure_modules as Dict[]) {
    pins.push({
      package_kind: "adventure",
      package_id: String(pin.package_id),
      package_version: String(pin.package_version),
      content_sha256: String(pin.content_sha256),
    });
  }

  const worldPins = (world as Dict & { reference_packs?: Dict[] }).reference_packs ?? [];
  const campaignPins = manifest.reference_packs as Dict[];
  const refs = new Map<string, PackagePin>();
  for (const raw of [...worldPins, ...campaignPins]) {
    const pin: PackagePin = {
      package_kind: "reference",
      package_id: String(raw.package_id),
      package_version: String(raw.package_version),
      content_sha256: String(raw.content_sha256),
    };
    const existing = refs.get(pin.package_id);
    if (existing && (existing.package_version !== pin.package_version ||
        existing.content_sha256 !== pin.content_sha256)) {
      add(out, "conflicting_reference_pin", "reference_packs." + pin.package_id,
        "Dünya ve kampanya aynı referans paketini farklı sürüm veya digest ile pinleyemez.");
      continue;
    }
    refs.set(pin.package_id, pin);
  }
  pins.push(...refs.values());

  if (pins.length > LIMIT.dependencies) {
    add(out, "dependency_limit_exceeded", "manifest", "Kampanya en fazla 200 ayrı paket bağımlılığı yükleyebilir.");
  }
  const keys = new Set<string>();
  for (const pin of pins) {
    const key = packageKey(pin.package_kind, pin.package_id, pin.package_version);
    if (keys.has(key)) add(out, "duplicate_dependency", "manifest", "Paket bağımlılığı yinelenmiş: " + key);
    keys.add(key);
  }
  return pins;
}

function resolveAdventureReferences(
  adventurePackages: Dict[],
  referencePackages: Dict[],
  out: Issue[],
): void {
  const references = new Map<string, Dict>();
  for (let packIndex = 0; packIndex < referencePackages.length; packIndex++) {
    const pack = referencePackages[packIndex];
    if (!Array.isArray(pack.records)) continue;
    for (let recordIndex = 0; recordIndex < pack.records.length; recordIndex++) {
      const record = pack.records[recordIndex];
      if (!isRecord(record) || typeof record.ref_id !== "string") continue;
      if (references.has(record.ref_id)) {
        add(out, "ambiguous_reference_id",
          "reference_packs[" + packIndex + "].records[" + recordIndex + "].ref_id",
          "Aynı referans kimliği birden fazla pakette bulunuyor: " + record.ref_id);
      } else {
        references.set(record.ref_id, record);
      }
    }
  }

  for (let packageIndex = 0; packageIndex < adventurePackages.length; packageIndex++) {
    const adventure = adventurePackages[packageIndex];
    if (!Array.isArray(adventure.chapters)) continue;
    for (let chapterIndex = 0; chapterIndex < adventure.chapters.length; chapterIndex++) {
      const chapter = adventure.chapters[chapterIndex];
      if (!isRecord(chapter) || !Array.isArray(chapter.nodes)) continue;
      for (let nodeIndex = 0; nodeIndex < chapter.nodes.length; nodeIndex++) {
        const node = chapter.nodes[nodeIndex];
        if (!isRecord(node)) continue;
        for (const [field, expectedKind] of REFERENCE_FIELDS) {
          const list = node[field];
          if (!Array.isArray(list)) continue;
          for (let refIndex = 0; refIndex < list.length; refIndex++) {
            const refId = list[refIndex];
            if (typeof refId !== "string") continue;
            const path = "adventure_modules[" + packageIndex + "].chapters[" +
              chapterIndex + "].nodes[" + nodeIndex + "]." + field + "[" + refIndex + "]";
            const record = references.get(refId);
            if (!record) {
              add(out, "unresolved_adventure_reference", path,
                "Macera referansı kampanyanın dünya/kampanya referans paketlerinde bulunamadı: " + refId);
            } else if (record.kind !== expectedKind) {
              add(out, "adventure_reference_kind_mismatch", path,
                "Macera referans türü kayıt türüyle uyuşmuyor: " + refId);
            }
          }
        }
      }
    }
  }
}

/**
 * Fetch and validate every exact dependency for a campaign.
 *
 * The manifest must come from a trusted immutable campaign registry. The byte
 * source must never be exposed to browser/player/model code.
 */
export async function loadAdventureCampaignPackagesV1(
  input: LoadAdventureCampaignPackagesInputV1,
): Promise<LoaderResult> {
  const out: Issue[] = [];
  if (!isRecord(input) || typeof input.fetchPackageBytes !== "function") {
    add(out, "invalid_loader_input", "input", "Güvenilir paket bayt kaynağı olan yükleyici girdisi gerekli.");
    return { ok: false, campaign: null, loaded_packages: [], issues: out };
  }

  const manifestResult = validateAdventureCampaignManifestV1(input.manifestValue);
  if (!manifestResult.ok) {
    return {
      ok: false,
      campaign: null,
      loaded_packages: [],
      issues: manifestResult.issues.map((issue) => ({ ...issue, path: "manifest." + issue.path })),
    };
  }
  const manifest = manifestResult.manifest;
  const pins = collectPins(manifest, out);
  if (out.length) return { ok: false, campaign: null, loaded_packages: [], issues: out };

  const loaded: LoadedPackage[] = [];
  for (const pin of pins) {
    const path = packageKey(pin.package_kind, pin.package_id, pin.package_version);
    let raw: Uint8Array | ArrayBuffer | null;
    try {
      raw = await input.fetchPackageBytes({
        package_kind: pin.package_kind,
        package_id: pin.package_id,
        package_version: pin.package_version,
      });
    } catch {
      add(out, "package_fetch_failed", path, "Pinlenmiş paket güvenilir depodan alınamadı.");
      continue;
    }
    if (raw === null) {
      add(out, "package_not_found", path, "Pinlenmiş paket güvenilir depoda bulunamadı.");
      continue;
    }
    if (!(raw instanceof Uint8Array) && !(raw instanceof ArrayBuffer)) {
      add(out, "package_bytes_invalid", path, "Depo yalnızca ham Uint8Array veya ArrayBuffer döndürmeli.");
      continue;
    }

    const bytes = toBytes(raw);
    if (bytes.byteLength < 1 || bytes.byteLength > LIMIT.packageBytes) {
      add(out, "package_byte_limit", path, "Paket ham içerik boyutu 1–256.000 bayt arasında olmalı.");
      continue;
    }
    let digest: string | null;
    try {
      digest = await sha256(bytes);
    } catch {
      digest = null;
    }
    if (digest === null) {
      add(out, "sha256_unavailable", path, "Güvenilir SHA-256 hesaplaması yapılamadı.");
      continue;
    }
    if (!SHA256.test(pin.content_sha256) || digest !== pin.content_sha256) {
      add(out, "package_digest_mismatch", path, "Paketin gerçek ham bayt SHA-256 özeti manifestodaki digest ile eşleşmiyor.");
      continue;
    }

    let parsed: unknown;
    try {
      const json = new TextDecoder("utf-8", { fatal: true }).decode(bytes);
      parsed = JSON.parse(json);
    } catch {
      add(out, "package_json_invalid", path, "Paket UTF-8 JSON olarak çözümlenemedi.");
      continue;
    }

    const validation = validatePackage(pin.package_kind, parsed);
    if (!validation.ok) {
      out.push(...validation.issues.map((issue) => ({
        ...issue,
        path: path + "." + issue.path,
      })));
      continue;
    }
    const packageValue = pin.package_kind === "world"
      ? ("world" in validation ? validation.world : null)
      : pin.package_kind === "adventure"
        ? ("package" in validation ? validation.package : null)
        : ("pack" in validation ? validation.pack : null);
    if (!isRecord(packageValue) || !identityMatches(packageValue, pin)) {
      add(out, "package_identity_mismatch", path, "Paket içindeki kimlik ve sürüm manifestodaki pin ile eşleşmiyor.");
      continue;
    }
    loaded.push({
      ...pin,
      package_value: packageValue,
    });
  }

  if (out.length) return { ok: false, campaign: null, loaded_packages: [], issues: out };

  const worldLoaded = loaded.find((item) => item.package_kind === "world");
  if (!worldLoaded) {
    add(out, "world_package_missing", "world", "Dünya paketi yüklenemedi.");
    return { ok: false, campaign: null, loaded_packages: [], issues: out };
  }
  const adventureLoaded = loaded.filter((item) => item.package_kind === "adventure");
  const referenceLoaded = loaded.filter((item) => item.package_kind === "reference");
  const expectedStart = String(manifest.start_adventure_id);
  if (!adventureLoaded.some((item) => item.package_id === expectedStart)) {
    add(out, "start_adventure_package_missing", "start_adventure_id", "Başlangıç macera paketi yüklenemedi.");
  }

  const world = worldLoaded.package_value;
  const worldReferencePins = world.reference_packs as Dict[];
  const allReferencePins = [
    ...worldReferencePins,
    ...(manifest.reference_packs as Dict[]),
  ];
  const loadedReferenceByKey = new Set(referenceLoaded.map((item) =>
    item.package_id + "@" + item.package_version + ":" + item.content_sha256
  ));
  for (const pin of allReferencePins) {
    const key = String(pin.package_id) + "@" + String(pin.package_version) + ":" + String(pin.content_sha256);
    if (!loadedReferenceByKey.has(key)) {
      add(out, "reference_package_load_missing", "reference_packs", "Pinlenmiş referans paketi yüklenemedi: " + key);
    }
  }

  resolveAdventureReferences(
    adventureLoaded.map((item) => item.package_value),
    referenceLoaded.map((item) => item.package_value),
    out,
  );

  if (out.length) return { ok: false, campaign: null, loaded_packages: [], issues: out };
  return {
    ok: true,
    campaign: {
      manifest,
      world,
      adventure_modules: adventureLoaded.map((item) => item.package_value),
      reference_packs: referenceLoaded.map((item) => item.package_value),
    },
    loaded_packages: loaded,
    issues: [],
  };
}
