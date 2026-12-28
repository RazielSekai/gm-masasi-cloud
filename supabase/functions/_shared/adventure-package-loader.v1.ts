/**
 * Trusted, dependency-injected campaign package loader.
 *
 * The injected byte source must be server-only (for example private Storage
 * or a service-role registry). Raw bytes are hashed before parsing. Package
 * schemas and adventure-to-reference links are then validated.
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
const LIMIT = {
  packageBytes: 256_000,
  totalBytes: 8 * 1024 * 1024,
  dependencies: 200,
} as const;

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
  // Use an owned ArrayBuffer so WebCrypto receives a non-shared BufferSource.
  const ownedBuffer = new ArrayBuffer(bytes.byteLength);
  new Uint8Array(ownedBuffer).set(bytes);
  const digest = await globalThis.crypto.subtle.digest("SHA-256", ownedBuffer);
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
function validatedPackageValue(
  kind: PackageKind,
  result: ReturnType<typeof validatePackage>,
): Dict | null {
  if (!result.ok) return null;
  if (kind === "world" && "world" in result) return result.world;
  if (kind === "adventure" && "package" in result) return result.package;
  if (kind === "reference" && "pack" in result) return result.pack;
  return null;
}
function manifestBasePins(manifest: Dict): {
  worldPin: PackagePin;
  adventurePins: PackagePin[];
  campaignReferencePins: PackagePin[];
} {
  const world = manifest.world as Dict;
  const worldPin: PackagePin = {
    package_kind: "world",
    package_id: String(world.package_id),
    package_version: String(world.package_version),
    content_sha256: String(world.content_sha256),
  };
  const adventurePins = (manifest.adventure_modules as Dict[]).map((pin) => ({
    package_kind: "adventure" as const,
    package_id: String(pin.package_id),
    package_version: String(pin.package_version),
    content_sha256: String(pin.content_sha256),
  }));
  const campaignReferencePins = (manifest.reference_packs as Dict[]).map((pin) => ({
    package_kind: "reference" as const,
    package_id: String(pin.package_id),
    package_version: String(pin.package_version),
    content_sha256: String(pin.content_sha256),
  }));
  return { worldPin, adventurePins, campaignReferencePins };
}
function mergeReferencePins(
  worldPinsValue: unknown,
  campaignPins: PackagePin[],
  out: Issue[],
): PackagePin[] {
  const worldPins = Array.isArray(worldPinsValue) ? worldPinsValue : [];
  const byId = new Map<string, PackagePin>();
  for (const raw of [...worldPins, ...campaignPins]) {
    if (!isRecord(raw)) {
      add(out, "reference_pin_invalid", "reference_packs", "Dünya referans paketi sabitlemesi geçersiz.");
      continue;
    }
    const pin: PackagePin = {
      package_kind: "reference",
      package_id: String(raw.package_id),
      package_version: String(raw.package_version),
      content_sha256: String(raw.content_sha256),
    };
    const existing = byId.get(pin.package_id);
    if (existing && (existing.package_version !== pin.package_version ||
        existing.content_sha256 !== pin.content_sha256)) {
      add(out, "conflicting_reference_pin", "reference_packs." + pin.package_id,
        "Dünya ve kampanya aynı referans paketi kimliğini farklı sürüm veya digest ile pinleyemez.");
      continue;
    }
    byId.set(pin.package_id, pin);
  }
  return [...byId.values()];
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
 * First loads the world package, then discovers its reference-pack pins and
 * merges them with campaign-local pins. The manifest and byte source must be
 * trusted server-side inputs, never client/model-selected values.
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
  const { worldPin, adventurePins, campaignReferencePins } = manifestBasePins(manifest);
  if (1 + adventurePins.length + campaignReferencePins.length > LIMIT.dependencies) {
    add(out, "dependency_limit_exceeded", "manifest", "Kampanya en fazla 200 ayrı paket bağımlılığı yükleyebilir.");
    return { ok: false, campaign: null, loaded_packages: [], issues: out };
  }

  const loaded: LoadedPackage[] = [];
  let totalBytes = 0;
  const loadOne = async (pin: PackagePin): Promise<LoadedPackage | null> => {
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
      return null;
    }
    if (raw === null) {
      add(out, "package_not_found", path, "Pinlenmiş paket güvenilir depoda bulunamadı.");
      return null;
    }
    if (!(raw instanceof Uint8Array) && !(raw instanceof ArrayBuffer)) {
      add(out, "package_bytes_invalid", path, "Depo yalnızca ham Uint8Array veya ArrayBuffer döndürmeli.");
      return null;
    }

    const bytes = toBytes(raw);
    if (bytes.byteLength < 1 || bytes.byteLength > LIMIT.packageBytes) {
      add(out, "package_byte_limit", path, "Paket ham içerik boyutu 1–256.000 bayt arasında olmalı.");
      return null;
    }
    totalBytes += bytes.byteLength;
    if (totalBytes > LIMIT.totalBytes) {
      add(out, "campaign_byte_limit", "campaign", "Kampanyanın toplam yüklenen paket baytı 8 MiB sınırını aşıyor.");
      return null;
    }

    let digest: string | null;
    try {
      digest = await sha256(bytes);
    } catch {
      digest = null;
    }
    if (digest === null) {
      add(out, "sha256_unavailable", path, "Güvenilir SHA-256 hesaplaması yapılamadı.");
      return null;
    }
    if (!SHA256.test(pin.content_sha256) || digest !== pin.content_sha256) {
      add(out, "package_digest_mismatch", path, "Paketin gerçek ham bayt SHA-256 özeti manifestodaki digest ile eşleşmiyor.");
      return null;
    }

    let parsed: unknown;
    try {
      const json = new TextDecoder("utf-8", { fatal: true }).decode(bytes);
      parsed = JSON.parse(json);
    } catch {
      add(out, "package_json_invalid", path, "Paket UTF-8 JSON olarak çözümlenemedi.");
      return null;
    }

    const validation = validatePackage(pin.package_kind, parsed);
    if (!validation.ok) {
      out.push(...validation.issues.map((issue) => ({
        ...issue,
        path: path + "." + issue.path,
      })));
      return null;
    }
    const packageValue = validatedPackageValue(pin.package_kind, validation);
    if (!isRecord(packageValue) || !identityMatches(packageValue, pin)) {
      add(out, "package_identity_mismatch", path, "Paket içindeki kimlik ve sürüm manifestodaki pin ile eşleşmiyor.");
      return null;
    }
    return { ...pin, package_value: packageValue };
  };

  // Load world first: its own exact reference dependencies live inside the
  // validated world package, not in the campaign manifest.
  const worldLoaded = await loadOne(worldPin);
  if (!worldLoaded) return { ok: false, campaign: null, loaded_packages: [], issues: out };
  loaded.push(worldLoaded);

  const referencePins = mergeReferencePins(
    worldLoaded.package_value.reference_packs,
    campaignReferencePins,
    out,
  );
  if (out.length) return { ok: false, campaign: null, loaded_packages: [], issues: out };
  if (loaded.length + adventurePins.length + referencePins.length > LIMIT.dependencies) {
    add(out, "dependency_limit_exceeded", "manifest", "Dünya bağımlılıkları dahil kampanya en fazla 200 ayrı paket yükleyebilir.");
    return { ok: false, campaign: null, loaded_packages: [], issues: out };
  }

  for (const pin of [...adventurePins, ...referencePins]) {
    const item = await loadOne(pin);
    if (item) loaded.push(item);
  }
  if (out.length) return { ok: false, campaign: null, loaded_packages: [], issues: out };

  const adventureLoaded = loaded.filter((item) => item.package_kind === "adventure");
  const referenceLoaded = loaded.filter((item) => item.package_kind === "reference");
  const expectedStart = String(manifest.start_adventure_id);
  if (!adventureLoaded.some((item) => item.package_id === expectedStart)) {
    add(out, "start_adventure_package_missing", "start_adventure_id", "Başlangıç macera paketi yüklenemedi.");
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
      world: worldLoaded.package_value,
      adventure_modules: adventureLoaded.map((item) => item.package_value),
      reference_packs: referenceLoaded.map((item) => item.package_value),
    },
    loaded_packages: loaded,
    issues: [],
  };
}
