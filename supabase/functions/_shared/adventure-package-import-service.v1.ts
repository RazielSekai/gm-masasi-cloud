/**
 * Trusted import orchestration for structured adventure content packages.
 *
 * Upload is performed first, then immutable metadata registration. A failure
 * between those independent systems is reported as uploaded-but-unregistered;
 * the immutable Storage object is never deleted or overwritten implicitly.
 */
import {
  createAdventurePackagePublisherV1,
  type AdventurePackagePublishOptionsV1,
  type PublishedAdventurePackageV1,
} from "./adventure-package-publisher.v1.ts";
import {
  createAdventurePackageRegistrySupabaseV1,
  type AdventurePackageRegistryOptionsV1,
} from "./adventure-package-registry-supabase.v1.ts";
import type { AdventurePackageByteSourceV1 } from "./adventure-package-loader.v1.ts";
import { loadAdventureCampaignPackagesV1 } from "./adventure-package-loader.v1.ts";
import { createAdventurePackageStorageByteSourceV1 } from "./adventure-package-storage.v1.ts";

type Dict = Record<string, unknown>;
type PackageKind = "world" | "adventure" | "reference";

export type AdventurePackageImportServiceOptionsV1 = {
  storage: AdventurePackagePublishOptionsV1;
  registry: AdventurePackageRegistryOptionsV1;
};

export type AdventurePackageImportResultV1 =
  | {
      status: "published_and_registered";
      package: PublishedAdventurePackageV1;
      registration: Dict;
    }
  | {
      status: "uploaded_but_unregistered";
      package: PublishedAdventurePackageV1;
      error_code: string;
      registry_result?: Dict;
    }
  | {
      status: "publish_failed_or_outcome_unknown";
      error_code: string;
    };

function safeErrorCode(error: unknown, fallback: string): string {
  if (error instanceof Error && /^ADVENTURE_[A-Z0-9_]+$/.test(error.message)) {
    return error.message;
  }
  return fallback;
}

export function createAdventurePackageImportServiceV1(
  options: AdventurePackageImportServiceOptionsV1,
) {
  const publish = createAdventurePackagePublisherV1(options.storage);
  const registry = createAdventurePackageRegistrySupabaseV1(options.registry);
  const fetchStoredPackageBytes = createAdventurePackageStorageByteSourceV1({
    supabaseUrl: options.storage.supabaseUrl,
    serviceRoleKey: options.storage.serviceRoleKey,
    fetchImpl: options.storage.fetchImpl,
    timeoutMs: options.storage.timeoutMs,
    maxObjectBytes: options.storage.maxPackageBytes ?? 256_000,
  });

  return {
    /**
     * Upload one structured world/adventure/reference JSON package and then
     * register its exact digest and private Storage object identity.
     */
    async importPackage(
      kind: PackageKind,
      rawBytes: Uint8Array | ArrayBuffer,
    ): Promise<AdventurePackageImportResultV1> {
      let published: PublishedAdventurePackageV1;
      try {
        published = await publish(kind, rawBytes);
      } catch (error) {
        return {
          status: "publish_failed_or_outcome_unknown",
          error_code: safeErrorCode(error, "ADVENTURE_IMPORT_PUBLISH_FAILED"),
        };
      }

      try {
        const registration = await registry.registerPublishedPackage(published);
        if (registration.status !== "registered_or_existing") {
          return {
            status: "uploaded_but_unregistered",
            package: published,
            error_code: typeof registration.error_code === "string"
              ? registration.error_code
              : "ADVENTURE_IMPORT_REGISTRATION_REJECTED",
            registry_result: registration,
          };
        }
        return {
          status: "published_and_registered",
          package: published,
          registration,
        };
      } catch (error) {
        return {
          status: "uploaded_but_unregistered",
          package: published,
          error_code: safeErrorCode(error, "ADVENTURE_IMPORT_REGISTRATION_FAILED"),
        };
      }
    },

    /**
     * Register a campaign only after all exact-pinned package metadata records
     * have been imported. The database RPC also checks the registered pins.
     */
    async registerCampaignManifest(manifestValue: unknown): Promise<Dict> {
      // Before pinning this manifest in the DB, verify every actual private
      // object by raw bytes and resolve every world/adventure/reference link.
      const loaded = await loadAdventureCampaignPackagesV1({
        manifestValue,
        fetchPackageBytes: fetchStoredPackageBytes,
      });
      if (!loaded.ok) {
        return {
          status: "rejected",
          error_code: "ADVENTURE_IMPORT_CAMPAIGN_PACKAGE_GRAPH_INVALID",
          issues: loaded.issues,
        };
      }
      for (const pkg of loaded.loaded_packages) {
        const metadata = await registry.getPackageMetadata(pkg.package_kind, pkg.package_id, pkg.package_version);
        if (!metadata || metadata.content_sha256 !== pkg.content_sha256) {
          return {
            status: "rejected",
            error_code: "ADVENTURE_IMPORT_PACKAGE_METADATA_NOT_REGISTERED",
            package_kind: pkg.package_kind,
            package_id: pkg.package_id,
            package_version: pkg.package_version,
          };
        }
      }
      return registry.registerCampaignManifest(manifestValue);
    },

    getCampaignManifest(campaignId: string, campaignVersion: string): Promise<Dict | null> {
      return registry.getCampaignManifest(campaignId, campaignVersion);
    },

    listCampaignManifests() {
      return registry.listCampaignManifests();
    },

    listCampaignManifests() {
      return registry.listCampaignManifests();
    },

    getPackageMetadata(
      kind: PackageKind,
      packageId: string,
      packageVersion: string,
    ) {
      return registry.getPackageMetadata(kind, packageId, packageVersion);
    },

    /**
     * Load a registered campaign using a trusted private Storage source.
     * This verifies the complete raw-byte package graph before returning it.
     */
    loadCampaign(
      manifestValue: unknown,
      fetchPackageBytes: AdventurePackageByteSourceV1,
    ) {
      return loadAdventureCampaignPackagesV1({
        manifestValue,
        fetchPackageBytes,
      });
    },
  };
}
