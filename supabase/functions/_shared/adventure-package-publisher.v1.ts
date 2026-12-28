/**
 * Server-only immutable package publisher for the dedicated private Storage bucket.
 *
 * Raw bytes are schema-validated and hashed before upload. The object path is
 * derived from the validated package's own kind, identity and exact version.
 * Upload uses x-upsert=false so published package versions cannot be replaced.
 */
import {
  validateAdventureCampaignManifestV1,
} from "./adventure-campaign-manifest.v1.ts";
import { validateAdventureWorldPackageV1 } from "./adventure-world-package.v1.ts";
import { validateAdventurePackage } from "./adventure-package.v1.ts";
import { validateAdventureReferencePackV1 } from "./adventure-reference-pack.v1.ts";
import { ADVENTURE_PRIVATE_PACKAGE_BUCKET_V1 } from "./adventure-package-storage.v1.ts";

type Dict = Record<string, unknown>;
type PackageKind = "world" | "adventure" | "reference";
type ValidPackage =
  | { package_kind: "world"; value: Dict }
  | { package_kind: "adventure"; value: Dict }
  | { package_kind: "reference"; value: Dict };

export type AdventurePackagePublishOptionsV1 = {
  supabaseUrl: string;
  serviceRoleKey: string;
  fetchImpl?: typeof fetch;
  timeoutMs?: number;
  maxPackageBytes?: number;
};

export type PublishedAdventurePackageV1 = {
  status: "uploaded";
  package_kind: PackageKind;
  package_id: string;
  package_version: string;
  content_sha256: string;
  byte_length: number;
  bucket: typeof ADVENTURE_PRIVATE_PACKAGE_BUCKET_V1;
  object_path: string;
};

const MAX_PACKAGE_BYTES = 256_000;
const DEFAULT_TIMEOUT_MS = 12_000;
const SHA256 = /^[a-f0-9]{64}$/;

function validateOptions(options: AdventurePackagePublishOptionsV1) {
  if (!options || typeof options !== "object") throw new Error("ADVENTURE_PUBLISH_OPTIONS_REQUIRED");
  if (typeof options.supabaseUrl !== "string" || !options.supabaseUrl.trim()) {
    throw new Error("ADVENTURE_PUBLISH_URL_REQUIRED");
  }
  let url: URL;
  try {
    url = new URL(options.supabaseUrl.trim());
  } catch {
    throw new Error("ADVENTURE_PUBLISH_URL_INVALID");
  }
  if (!["https:", "http:"].includes(url.protocol) || url.username || url.password ||
      url.search || url.hash || url.pathname.replace(/\/+$/, "") !== "") {
    throw new Error("ADVENTURE_PUBLISH_URL_INVALID");
  }
  if (typeof options.serviceRoleKey !== "string" || options.serviceRoleKey.trim().length < 20) {
    throw new Error("ADVENTURE_PUBLISH_SERVICE_ROLE_KEY_REQUIRED");
  }
  const timeoutMs = options.timeoutMs ?? DEFAULT_TIMEOUT_MS;
  if (!Number.isSafeInteger(timeoutMs) || timeoutMs < 500 || timeoutMs > 30_000) {
    throw new Error("ADVENTURE_PUBLISH_TIMEOUT_INVALID");
  }
  const maxPackageBytes = options.maxPackageBytes ?? MAX_PACKAGE_BYTES;
  if (!Number.isSafeInteger(maxPackageBytes) || maxPackageBytes < 1 || maxPackageBytes > MAX_PACKAGE_BYTES) {
    throw new Error("ADVENTURE_PUBLISH_SIZE_LIMIT_INVALID");
  }
  return {
    baseUrl: url.origin,
    key: options.serviceRoleKey,
    timeoutMs,
    maxPackageBytes,
    fetchImpl: options.fetchImpl ?? fetch,
  };
}

function validatePackage(kind: PackageKind, value: unknown): Dict {
  if (kind === "world") {
    const result = validateAdventureWorldPackageV1(value);
    if (!result.ok) throw new Error("ADVENTURE_PUBLISH_PACKAGE_SCHEMA_INVALID");
    return result.world;
  }
  if (kind === "adventure") {
    const result = validateAdventurePackage(value);
    if (!result.ok) throw new Error("ADVENTURE_PUBLISH_PACKAGE_SCHEMA_INVALID");
    return result.package;
  }
  const result = validateAdventureReferencePackV1(value);
  if (!result.ok) throw new Error("ADVENTURE_PUBLISH_PACKAGE_SCHEMA_INVALID");
  return result.pack;
}

function toHex(bytes: Uint8Array): string {
  return Array.from(bytes, (value) => value.toString(16).padStart(2, "0")).join("");
}
async function digestSha256(bytes: Uint8Array): Promise<string> {
  if (!globalThis.crypto?.subtle) throw new Error("ADVENTURE_PUBLISH_SHA256_UNAVAILABLE");
  const ownedBuffer = new ArrayBuffer(bytes.byteLength);
  new Uint8Array(ownedBuffer).set(bytes);
  const digest = await globalThis.crypto.subtle.digest("SHA-256", ownedBuffer);
  return toHex(new Uint8Array(digest));
}
function objectPath(kind: PackageKind, packageId: string, version: string): string {
  const parts = ["packages", kind, packageId, version + ".json"];
  return parts.map((part) => encodeURIComponent(part)).join("/");
}

/**
 * Publish one already-formed JSON package to private Storage.
 *
 * This function does not create campaign manifests or assign rooms. The
 * caller must retain the returned content_sha256 in a trusted manifest.
 */
export function createAdventurePackagePublisherV1(
  options: AdventurePackagePublishOptionsV1,
) {
  const config = validateOptions(options);

  return async function publishPackage(
    kind: PackageKind,
    rawValue: Uint8Array | ArrayBuffer,
  ): Promise<PublishedAdventurePackageV1> {
    if (kind !== "world" && kind !== "adventure" && kind !== "reference") {
      throw new Error("ADVENTURE_PUBLISH_PACKAGE_KIND_INVALID");
    }
    if (!(rawValue instanceof Uint8Array) && !(rawValue instanceof ArrayBuffer)) {
      throw new Error("ADVENTURE_PUBLISH_BYTES_INVALID");
    }

    const bytes = rawValue instanceof Uint8Array ? rawValue : new Uint8Array(rawValue);
    if (bytes.byteLength < 1 || bytes.byteLength > config.maxPackageBytes) {
      throw new Error("ADVENTURE_PUBLISH_PACKAGE_SIZE_INVALID");
    }

    let parsed: unknown;
    try {
      parsed = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(bytes));
    } catch {
      throw new Error("ADVENTURE_PUBLISH_JSON_INVALID");
    }

    const pkg = validatePackage(kind, parsed);
    if (typeof pkg.package_id !== "string" || typeof pkg.package_version !== "string") {
      throw new Error("ADVENTURE_PUBLISH_PACKAGE_IDENTITY_INVALID");
    }
    const contentSha256 = await digestSha256(bytes);
    if (!SHA256.test(contentSha256)) throw new Error("ADVENTURE_PUBLISH_SHA256_INVALID");
    const path = objectPath(kind, pkg.package_id, pkg.package_version);

    // Ensure the HTTP body owns a plain ArrayBuffer and cannot include unrelated
    // bytes from a larger SharedArrayBuffer-backed view.
    const uploadBuffer = new ArrayBuffer(bytes.byteLength);
    new Uint8Array(uploadBuffer).set(bytes);

    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), config.timeoutMs);
    try {
      const response = await config.fetchImpl(
        config.baseUrl + "/storage/v1/object/" +
          ADVENTURE_PRIVATE_PACKAGE_BUCKET_V1 + "/" + path,
        {
          method: "POST",
          headers: {
            apikey: config.key,
            authorization: "Bearer " + config.key,
            "content-type": "application/json",
            "cache-control": "no-store",
            "x-upsert": "false",
          },
          body: uploadBuffer,
          signal: controller.signal,
        },
      );

      if (!response.ok) {
        try { await response.body?.cancel(); } catch { /* best effort */ }
        if (response.status === 400 || response.status === 409) {
          throw new Error("ADVENTURE_PUBLISH_OBJECT_EXISTS_OR_REJECTED");
        }
        throw new Error("ADVENTURE_PUBLISH_HTTP_" + response.status);
      }
      try { await response.body?.cancel(); } catch { /* best effort */ }

      return {
        status: "uploaded",
        package_kind: kind,
        package_id: pkg.package_id,
        package_version: pkg.package_version,
        content_sha256: contentSha256,
        byte_length: bytes.byteLength,
        bucket: ADVENTURE_PRIVATE_PACKAGE_BUCKET_V1,
        object_path: path,
      };
    } catch (error) {
      if (controller.signal.aborted) throw new Error("ADVENTURE_PUBLISH_TIMEOUT");
      if (error instanceof Error && /^ADVENTURE_PUBLISH_(OBJECT_EXISTS_OR_REJECTED|HTTP_[0-9]{3})$/.test(error.message)) {
        throw error;
      }
      throw new Error("ADVENTURE_PUBLISH_NETWORK_ERROR");
    } finally {
      clearTimeout(timer);
    }
  };
}
