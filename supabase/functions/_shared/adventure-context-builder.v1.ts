/**
 * Build a bounded GM context for the active adventure node.
 *
 * All package bytes and digests must already have been obtained and verified
 * by a trusted server-side loader. This module validates identities and
 * schemas, resolves only references used by the active node, and has no I/O.
 */
import { validateAdventurePackage } from "./adventure-package.v1.ts";
import { validateAdventureReferencePackV1 } from "./adventure-reference-pack.v1.ts";
import { validateAdventureCampaignManifestV1 } from "./adventure-campaign-manifest.v1.ts";
import { validateAdventureWorldPackageV1 } from "./adventure-world-package.v1.ts";

type Dict = Record<string, unknown>;
type Issue = { code: string; path: string; message: string };
type Result =
  | { ok: true; context: Dict; issues: [] }
  | { ok: false; context: null; issues: Issue[] };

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

function isRecord(value: unknown): value is Dict {
  if (value === null || typeof value !== "object" || Array.isArray(value)) return false;
  const proto = Object.getPrototypeOf(value);
  return proto === Object.prototype || proto === null;
}
function add(out: Issue[], code: string, path: string, message: string): void {
  out.push({ code, path, message });
}
function packageKey(packageId: unknown, packageVersion: unknown): string {
  return String(packageId) + "@" + String(packageVersion);
}

export type LoadedAdventureReferencePackV1 = {
  package_id: string;
  package_version: string;
  content_sha256: string;
  package_value: unknown;
};

export type BuildAdventureGmContextInputV1 = {
  manifestValue: unknown;
  worldPackageValue: unknown;
  worldContentSha256: string;
  adventurePackageValue: unknown;
  adventureContentSha256: string;
  referencePackages: LoadedAdventureReferencePackV1[];
  activeNodeId: string;
};

export function buildAdventureGmContextV1(
  input: BuildAdventureGmContextInputV1,
): Result {
  const out: Issue[] = [];
  if (!isRecord(input)) {
    add(out, "invalid_context_input", "input", "GM bağlam girdisi nesne olmalı.");
    return { ok: false, context: null, issues: out };
  }

  const manifestResult = validateAdventureCampaignManifestV1(input.manifestValue);
  if (!manifestResult.ok) {
    return { ok: false, context: null, issues: manifestResult.issues.map((issue) => ({
      ...issue, path: "manifest." + issue.path,
    })) };
  }
  const manifest = manifestResult.manifest;

  const worldResult = validateAdventureWorldPackageV1(input.worldPackageValue);
  if (!worldResult.ok) {
    return { ok: false, context: null, issues: worldResult.issues.map((issue) => ({
      ...issue, path: "world." + issue.path,
    })) };
  }
  const world = worldResult.world;
  const worldPin = manifest.world as Dict;
  if (world.package_id !== worldPin.package_id || world.package_version !== worldPin.package_version) {
    add(out, "world_identity_mismatch", "world", "Yüklenen dünya paketi manifestodaki kimlik ve sürümle eşleşmiyor.");
  }
  if (typeof input.worldContentSha256 !== "string" || !SHA256.test(input.worldContentSha256)) {
    add(out, "invalid_world_digest", "world.content_sha256", "Sunucu tarafından doğrulanmış dünya SHA-256 özeti gerekli.");
  } else if (input.worldContentSha256 !== worldPin.content_sha256) {
    add(out, "world_digest_mismatch", "world.content_sha256", "Yüklenen dünya paketi özeti manifestodaki digest ile eşleşmiyor.");
  }

  const adventureResult = validateAdventurePackage(input.adventurePackageValue);
  if (!adventureResult.ok) {
    return { ok: false, context: null, issues: adventureResult.issues.map((issue) => ({
      ...issue, path: "adventure." + issue.path,
    })) };
  }
  const adventure = adventureResult.package;
  const adventurePin = (manifest.adventure_modules as Dict[]).find((pin) =>
    pin.package_id === adventure.package_id && pin.package_version === adventure.package_version
  );
  if (!adventurePin) {
    add(out, "adventure_not_pinned", "adventure", "Yüklenen macera paketi kampanya manifestosunda tam sürümüyle pinlenmemiş.");
  } else if (adventurePin.content_sha256 !== input.adventureContentSha256) {
    add(out, "adventure_digest_mismatch", "adventure.content_sha256", "Yüklenen macera paketi özeti manifestodaki digest ile eşleşmiyor.");
  }
  if (typeof input.adventureContentSha256 !== "string" || !SHA256.test(input.adventureContentSha256)) {
    add(out, "invalid_adventure_digest", "adventure.content_sha256", "Sunucu tarafından doğrulanmış macera SHA-256 özeti gerekli.");
  }

  if (typeof input.activeNodeId !== "string" || !/^node:[a-z0-9]+(?:-[a-z0-9]+)*$/.test(input.activeNodeId)) {
    add(out, "invalid_active_node_id", "activeNodeId", "Aktif düğüm kimliği node:<slug> biçiminde olmalı.");
  }

  const selected: { chapter: Dict; node: Dict }[] = [];
  if (Array.isArray(adventure.chapters)) {
    for (const chapter of adventure.chapters) {
      if (!isRecord(chapter) || !Array.isArray(chapter.nodes)) continue;
      for (const node of chapter.nodes) {
        if (isRecord(node) && node.node_id === input.activeNodeId) selected.push({ chapter, node });
      }
    }
  }
  if (selected.length !== 1) {
    add(out, selected.length ? "ambiguous_active_node" : "active_node_missing", "activeNodeId", "Aktif düğüm seçili macera paketinde tam bir kez bulunmalı.");
  }

  if (!Array.isArray(input.referencePackages)) {
    add(out, "invalid_reference_packages", "referencePackages", "Yüklenmiş referans paketleri bir dizi olmalı.");
  }

  const manifestPins = manifest.reference_packs as Dict[];
  const worldPins = world.reference_packs as Dict[];
  const authorizedPins = new Map<string, Dict>();
  for (const pin of [...worldPins, ...manifestPins]) {
    const existing = authorizedPins.get(String(pin.package_id));
    if (existing && (existing.package_version !== pin.package_version || existing.content_sha256 !== pin.content_sha256)) {
      add(out, "conflicting_reference_pin", "reference_packs." + pin.package_id, "Dünya ve kampanya aynı referans paketi kimliğini farklı sürüm veya digest ile pinleyemez.");
    } else {
      authorizedPins.set(String(pin.package_id), pin);
    }
  }
  const loadedPackageKeys = new Set<string>();
  const referenceIndex = new Map<string, Dict>();
  const loadedReferencePackageKeys = new Set<string>();

  if (Array.isArray(input.referencePackages)) {
    input.referencePackages.forEach((loaded, index) => {
      const path = "referencePackages[" + index + "]";
      if (!isRecord(loaded)) {
        add(out, "invalid_loaded_reference_package", path, "Yüklenmiş referans paketi nesne olmalı.");
        return;
      }
      const key = packageKey(loaded.package_id, loaded.package_version);
      if (loadedPackageKeys.has(key)) {
        add(out, "duplicate_loaded_reference_package", path, "Aynı referans paketi sürümü birden fazla kez yüklenmiş.");
        return;
      }
      loadedPackageKeys.add(key);

      const pin = authorizedPins.get(String(loaded.package_id));
      if (pin && pin.package_version !== loaded.package_version) {
        add(out, "reference_package_version_not_pinned", path, "Yüklenen referans paketi dünya/kampanya tarafından pinlenen sürümle eşleşmiyor.");
        return;
      }
      if (!pin) {
        add(out, "reference_package_not_pinned", path, "Yüklenen referans paketi kampanya manifestosunda pinlenmemiş.");
        return;
      }
      if (typeof loaded.content_sha256 !== "string" || !SHA256.test(loaded.content_sha256)) {
        add(out, "invalid_reference_digest", path + ".content_sha256", "Sunucu tarafından doğrulanmış referans SHA-256 özeti gerekli.");
      } else if (loaded.content_sha256 !== pin.content_sha256) {
        add(out, "reference_digest_mismatch", path + ".content_sha256", "Referans paketi özeti manifestodaki digest ile eşleşmiyor.");
      }

      const referenceResult = validateAdventureReferencePackV1(loaded.package_value);
      if (!referenceResult.ok) {
        out.push(...referenceResult.issues.map((issue) => ({ ...issue, path: path + "." + issue.path })));
        return;
      }
      const pack = referenceResult.pack;
      if (pack.package_id !== loaded.package_id || pack.package_version !== loaded.package_version) {
        add(out, "loaded_reference_identity_mismatch", path + ".package_value", "Referans paketinin içerik kimliği yükleme zarfıyla eşleşmiyor.");
        return;
      }
      loadedReferencePackageKeys.add(key);

      for (const record of pack.records as Dict[]) {
        const refId = String(record.ref_id);
        if (referenceIndex.has(refId)) {
          add(out, "ambiguous_reference_id", path + ".records", "Aynı referans kimliği birden fazla yüklenmiş pakette bulunuyor: " + refId);
        } else {
          referenceIndex.set(refId, record);
        }
      }
    });
  }

  const active = selected.length === 1 ? selected[0] : null;
  const resolvedReferences: Dict[] = [];
  const resolvedIds = new Set<string>();
  if (active) {
    for (const [field, expectedKind] of REFERENCE_FIELDS) {
      const values = active.node[field];
      if (!Array.isArray(values)) continue; // The adventure validator already reports malformed arrays.
      for (let index = 0; index < values.length; index++) {
        const refId = values[index];
        if (typeof refId !== "string") continue;
        if (resolvedIds.has(refId)) {
          add(out, "duplicate_active_node_reference", "activeNode." + field + "[" + index + "]", "Aktif düğüm aynı referansı birden fazla alanda veya kez kullanıyor.");
          continue;
        }
        resolvedIds.add(refId);
        const record = referenceIndex.get(refId);
        if (!record) {
          add(out, "active_reference_unavailable", "activeNode." + field + "[" + index + "]", "Aktif düğümün referansı yüklenmiş ve pinlenmiş referans paketlerinde bulunamadı: " + refId);
          continue;
        }
        if (record.kind !== expectedKind) {
          add(out, "active_reference_kind_mismatch", "activeNode." + field + "[" + index + "]", "Aktif düğüm referans alanı kayıt türüyle eşleşmiyor: " + refId);
          continue;
        }
        resolvedReferences.push(record);
      }
    }
  }

  if (out.length) return { ok: false, context: null, issues: out };
  const { chapter, node } = active as { chapter: Dict; node: Dict };

  return {
    ok: true,
    context: {
      protocol: "GM_ADVENTURE_GM_CONTEXT_V1",
      schema_version: 1,
      campaign: {
        campaign_id: manifest.campaign_id,
        campaign_version: manifest.campaign_version,
        title: manifest.title,
      },
      world: {
        package_id: world.package_id,
        package_version: world.package_version,
        title: world.title,
        summary: world.summary,
        content_sha256: worldPin.content_sha256,
      },
      adventure: {
        package_id: adventure.package_id,
        package_version: adventure.package_version,
        title: adventure.title,
      },
      active_scene: {
        chapter_id: chapter.chapter_id,
        chapter_title: chapter.title,
        chapter_description: chapter.description,
        node_id: node.node_id,
        node_title: node.title,
        node_description: node.description,
        entry_conditions: node.entry_conditions,
        objectives: node.objectives,
        completion_conditions: node.completion_conditions,
        transitions: node.transitions,
      },
      references: resolvedReferences,
    },
    issues: [],
  };
}
