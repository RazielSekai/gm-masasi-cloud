/**
 * Server-only PostgREST RPC adapter for immutable adventure package metadata
 * and campaign manifest registries.
 *
 * No direct table access is performed. RPC names and request shapes are fixed;
 * service-role credentials must remain inside trusted Edge Function code.
 */
import { validateAdventureCampaignManifestV1 } from "./adventure-campaign-manifest.v1.ts";
import { ADVENTURE_PRIVATE_PACKAGE_BUCKET_V1 } from "./adventure-package-storage.v1.ts";
import type { PublishedAdventurePackageV1 } from "./adventure-package-publisher.v1.ts";

type Dict = Record<string, unknown>;
type PackageKind = "world" | "adventure" | "reference";

export type AdventurePackageRegistryOptionsV1 = {
  supabaseUrl: string;
  serviceRoleKey: string;
  fetchImpl?: typeof fetch;
  timeoutMs?: number;
  maxResponseBytes?: number;
};

export type AdventurePackageRegistryMetadataV1 = {
  package_kind: PackageKind;
  package_id: string;
  package_version: string;
  content_sha256: string;
  byte_length: number;
  bucket_id: typeof ADVENTURE_PRIVATE_PACKAGE_BUCKET_V1;
  object_path: string;
  registered_at?: string;
};

const SLUG = /^[a-z0-9]+(?:-[a-z0-9]+)*$/;
const SEMVER = /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-((?:0|[1-9]\d*|\d*[A-Za-z-][0-9A-Za-z-]*)(?:\.(?:0|[1-9]\d*|\d*[A-Za-z-][0-9A-Za-z-]*))*))?(?:\+([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?$/;
const SHA256 = /^[a-f0-9]{64}$/;
const DEFAULT_TIMEOUT_MS = 12_000;
const DEFAULT_MAX_RESPONSE_BYTES = 512_000;

function isRecord(value: unknown): value is Dict {
  if (value === null || typeof value !== "object" || Array.isArray(value)) return false;
  const proto = Object.getPrototypeOf(value);
  return proto === Object.prototype || proto === null;
}
function validateOptions(options: AdventurePackageRegistryOptionsV1) {
  if (!options || typeof options !== "object") throw new Error("ADVENTURE_REGISTRY_OPTIONS_REQUIRED");
  if (typeof options.supabaseUrl !== "string" || !options.supabaseUrl.trim()) {
    throw new Error("ADVENTURE_REGISTRY_URL_REQUIRED");
  }
  let url: URL;
  try { url = new URL(options.supabaseUrl.trim()); }
  catch { throw new Error("ADVENTURE_REGISTRY_URL_INVALID"); }
  if (!["https:", "http:"].includes(url.protocol) || url.username || url.password ||
      url.search || url.hash || url.pathname.replace(/\/+$/, "") !== "") {
    throw new Error("ADVENTURE_REGISTRY_URL_INVALID");
  }
  if (typeof options.serviceRoleKey !== "string" || options.serviceRoleKey.trim().length < 20) {
    throw new Error("ADVENTURE_REGISTRY_SERVICE_ROLE_KEY_REQUIRED");
  }
  const timeoutMs = options.timeoutMs ?? DEFAULT_TIMEOUT_MS;
  if (!Number.isSafeInteger(timeoutMs) || timeoutMs < 500 || timeoutMs > 30_000) {
    throw new Error("ADVENTURE_REGISTRY_TIMEOUT_INVALID");
  }
  const maxResponseBytes = options.maxResponseBytes ?? DEFAULT_MAX_RESPONSE_BYTES;
  if (!Number.isSafeInteger(maxResponseBytes) || maxResponseBytes < 1 || maxResponseBytes > 2_000_000) {
    throw new Error("ADVENTURE_REGISTRY_RESPONSE_LIMIT_INVALID");
  }
  return {
    baseUrl: url.origin,
    key: options.serviceRoleKey,
    timeoutMs,
    maxResponseBytes,
    fetchImpl: options.fetchImpl ?? fetch,
  };
}
function expectedObjectPath(kind: PackageKind, packageId: string, version: string): string {
  return [
    "packages",
    kind,
    packageId,
    encodeURIComponent(version) + ".json",
  ].join("/");
}
async function readBoundedBody(response: Response, maxBytes: number): Promise<string> {
  const declared = response.headers.get("content-length");
  if (declared && /^\d+$/.test(declared) && Number(declared) > maxBytes) {
    try { await response.body?.cancel(); } catch { /* best effort */ }
    throw new Error("ADVENTURE_REGISTRY_RESPONSE_TOO_LARGE");
  }
  if (!response.body) throw new Error("ADVENTURE_REGISTRY_RESPONSE_UNAVAILABLE");
  const reader = response.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  while (true) {
    const next = await reader.read();
    if (next.done) break;
    total += next.value.byteLength;
    if (total > maxBytes) {
      try { await reader.cancel(); } catch { /* best effort */ }
      throw new Error("ADVENTURE_REGISTRY_RESPONSE_TOO_LARGE");
    }
    chunks.push(next.value);
  }
  const bytes = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  }
  try {
    return new TextDecoder("utf-8", { fatal: true }).decode(bytes);
  } catch {
    throw new Error("ADVENTURE_REGISTRY_RESPONSE_INVALID_UTF8");
  }
}
function parseResponse(value: unknown): Dict {
  if (!isRecord(value)) throw new Error("ADVENTURE_REGISTRY_RESPONSE_INVALID");
  return value;
}
function validateMetadata(value: unknown): AdventurePackageRegistryMetadataV1 {
  if (!isRecord(value) ||
      (value.package_kind !== "world" && value.package_kind !== "adventure" && value.package_kind !== "reference") ||
      typeof value.package_id !== "string" || !SLUG.test(value.package_id) ||
      typeof value.package_version !== "string" || !SEMVER.test(value.package_version) ||
      typeof value.content_sha256 !== "string" || !SHA256.test(value.content_sha256) ||
      !Number.isSafeInteger(value.byte_length) || (value.byte_length as number) < 1 ||
      (value.byte_length as number) > 256_000 ||
      value.bucket_id !== ADVENTURE_PRIVATE_PACKAGE_BUCKET_V1 ||
      value.object_path !== expectedObjectPath(value.package_kind, value.package_id, value.package_version)) {
    throw new Error("ADVENTURE_REGISTRY_METADATA_INVALID");
  }
  return value as AdventurePackageRegistryMetadataV1;
}

export function createAdventurePackageRegistrySupabaseV1(
  options: AdventurePackageRegistryOptionsV1,
) {
  const config = validateOptions(options);

  async function rpc(name: string, args: Dict): Promise<Dict> {
    // name is selected only by the fixed internal methods below, never a caller.
    if (![
      "gm_adventure_register_package_metadata_v1",
      "gm_adventure_get_package_metadata_v1",
      "gm_adventure_register_campaign_manifest_v1",
      "gm_adventure_get_campaign_manifest_v1",
      "gm_adventure_list_campaigns_v1",
    ].includes(name)) {
      throw new Error("ADVENTURE_REGISTRY_RPC_NOT_ALLOWED");
    }
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), config.timeoutMs);
    try {
      const response = await config.fetchImpl(
        config.baseUrl + "/rest/v1/rpc/" + name,
        {
          method: "POST",
          headers: {
            apikey: config.key,
            authorization: "Bearer " + config.key,
            "content-type": "application/json",
            accept: "application/json",
            "cache-control": "no-store",
          },
          body: JSON.stringify(args),
          signal: controller.signal,
        },
      );
      if (!response.ok) {
        try { await response.body?.cancel(); } catch { /* best effort */ }
        throw new Error("ADVENTURE_REGISTRY_HTTP_" + response.status);
      }
      const raw = await readBoundedBody(response, config.maxResponseBytes);
      let parsed: unknown;
      try { parsed = JSON.parse(raw); }
      catch { throw new Error("ADVENTURE_REGISTRY_RESPONSE_INVALID_JSON"); }
      return parseResponse(parsed);
    } catch (error) {
      if (controller.signal.aborted) throw new Error("ADVENTURE_REGISTRY_TIMEOUT");
      if (error instanceof Error && /^ADVENTURE_REGISTRY_(HTTP_[0-9]{3}|RESPONSE_TOO_LARGE|RESPONSE_UNAVAILABLE|RESPONSE_INVALID_UTF8|RESPONSE_INVALID_JSON|RESPONSE_INVALID)$/.test(error.message)) {
        throw error;
      }
      throw new Error("ADVENTURE_REGISTRY_NETWORK_ERROR");
    } finally {
      clearTimeout(timer);
    }
  }

  return {
    async registerPublishedPackage(
      published: PublishedAdventurePackageV1,
    ): Promise<Dict> {
      if (!isRecord(published) ||
          published.status !== "uploaded" ||
          (published.package_kind !== "world" && published.package_kind !== "adventure" && published.package_kind !== "reference") ||
          typeof published.package_id !== "string" || !SLUG.test(published.package_id) ||
          typeof published.package_version !== "string" || !SEMVER.test(published.package_version) ||
          typeof published.content_sha256 !== "string" || !SHA256.test(published.content_sha256) ||
          !Number.isSafeInteger(published.byte_length) || published.byte_length < 1 ||
          published.byte_length > 256_000 ||
          published.bucket !== ADVENTURE_PRIVATE_PACKAGE_BUCKET_V1 ||
          published.object_path !== expectedObjectPath(published.package_kind, published.package_id, published.package_version)) {
        throw new Error("ADVENTURE_REGISTRY_PUBLISHED_PACKAGE_INVALID");
      }
      const result = await rpc("gm_adventure_register_package_metadata_v1", {
        p_package_kind: published.package_kind,
        p_package_id: published.package_id,
        p_package_version: published.package_version,
        p_content_sha256: published.content_sha256,
        p_byte_length: published.byte_length,
        p_object_path: published.object_path,
      });
      if (result.status !== "registered_or_existing" && result.status !== "conflict" && result.status !== "rejected") {
        throw new Error("ADVENTURE_REGISTRY_REGISTER_PACKAGE_RESULT_INVALID");
      }
      return result;
    },

    async getPackageMetadata(
      kind: PackageKind,
      packageId: string,
      packageVersion: string,
    ): Promise<AdventurePackageRegistryMetadataV1 | null> {
      if ((kind !== "world" && kind !== "adventure" && kind !== "reference") ||
          !SLUG.test(packageId) || !SEMVER.test(packageVersion)) {
        throw new Error("ADVENTURE_REGISTRY_PACKAGE_LOOKUP_INVALID");
      }
      const result = await rpc("gm_adventure_get_package_metadata_v1", {
        p_package_kind: kind,
        p_package_id: packageId,
        p_package_version: packageVersion,
      });
      if (result.status === "not_found") return null;
      if (result.status !== "found") throw new Error("ADVENTURE_REGISTRY_PACKAGE_LOOKUP_REJECTED");
      return validateMetadata(result.package);
    },

    async registerCampaignManifest(manifestValue: unknown): Promise<Dict> {
      const validation = validateAdventureCampaignManifestV1(manifestValue);
      if (!validation.ok) {
        throw new Error("ADVENTURE_REGISTRY_CAMPAIGN_MANIFEST_INVALID");
      }
      const result = await rpc("gm_adventure_register_campaign_manifest_v1", {
        p_manifest: validation.manifest,
      });
      if (result.status !== "registered_or_existing" && result.status !== "conflict" && result.status !== "rejected") {
        throw new Error("ADVENTURE_REGISTRY_REGISTER_MANIFEST_RESULT_INVALID");
      }
      return result;
    },

    async getCampaignManifest(campaignId: string, campaignVersion: string): Promise<Dict | null> {
      if (!SLUG.test(campaignId) || !SEMVER.test(campaignVersion)) {
        throw new Error("ADVENTURE_REGISTRY_CAMPAIGN_LOOKUP_INVALID");
      }
      const result = await rpc("gm_adventure_get_campaign_manifest_v1", {
        p_campaign_id: campaignId,
        p_campaign_version: campaignVersion,
      });
      if (result.status === "not_found") return null;
      if (result.status !== "found") throw new Error("ADVENTURE_REGISTRY_CAMPAIGN_LOOKUP_REJECTED");
      const validation = validateAdventureCampaignManifestV1(result.manifest);
      if (!validation.ok ||
          validation.manifest.campaign_id !== campaignId ||
          validation.manifest.campaign_version !== campaignVersion) {
        throw new Error("ADVENTURE_REGISTRY_STORED_MANIFEST_INVALID");
      }
      return validation.manifest;
    },

    async listCampaignManifests(): Promise<Array<{
      campaign_id: string;
      campaign_version: string;
      title: string;
      world_package_id: string;
      world_package_version: string;
      start_adventure_id: string;
      registered_at: string;
    }>> {
      const result = await rpc("gm_adventure_list_campaigns_v1", {});
      if (result.status !== "found" || !Array.isArray(result.campaigns) || result.campaigns.length > 100) {
        throw new Error("ADVENTURE_REGISTRY_CAMPAIGN_DIRECTORY_INVALID");
      }
      return result.campaigns.map((entry: unknown) => {
        if (!isRecord(entry) ||
            typeof entry.campaign_id !== "string" || !SLUG.test(entry.campaign_id) ||
            typeof entry.campaign_version !== "string" || !SEMVER.test(entry.campaign_version) ||
            typeof entry.title !== "string" || !entry.title.trim() || entry.title.length > 140 ||
            typeof entry.world_package_id !== "string" || !SLUG.test(entry.world_package_id) ||
            typeof entry.world_package_version !== "string" || !SEMVER.test(entry.world_package_version) ||
            typeof entry.start_adventure_id !== "string" || !SLUG.test(entry.start_adventure_id) ||
            typeof entry.registered_at !== "string" || !Number.isFinite(Date.parse(entry.registered_at))) {
          throw new Error("ADVENTURE_REGISTRY_CAMPAIGN_DIRECTORY_ENTRY_INVALID");
        }
        return {
          campaign_id: entry.campaign_id,
          campaign_version: entry.campaign_version,
          title: entry.title.trim(),
          world_package_id: entry.world_package_id,
          world_package_version: entry.world_package_version,
          start_adventure_id: entry.start_adventure_id,
          registered_at: entry.registered_at,
        };
      });
    },
  };
}
