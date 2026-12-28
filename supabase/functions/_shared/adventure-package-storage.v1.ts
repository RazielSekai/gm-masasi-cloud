/**
 * Server-only Supabase Storage byte source for the campaign package loader.
 *
 * This adapter addresses a fixed private bucket and derives object paths from
 * validated package identity. It never accepts URLs or arbitrary paths.
 */
import type {
  AdventurePackageByteRequestV1,
  AdventurePackageByteSourceV1,
} from "./adventure-package-loader.v1.ts";

export const ADVENTURE_PRIVATE_PACKAGE_BUCKET_V1 = "gm-adventure-private" as const;

export type AdventurePackageStorageOptionsV1 = {
  supabaseUrl: string;
  serviceRoleKey: string;
  fetchImpl?: typeof fetch;
  timeoutMs?: number;
  maxObjectBytes?: number;
};

const DEFAULT_TIMEOUT_MS = 12_000;
const DEFAULT_MAX_OBJECT_BYTES = 256_000;
const SEMVER = /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-((?:0|[1-9]\d*|\d*[A-Za-z-][0-9A-Za-z-]*)(?:\.(?:0|[1-9]\d*|\d*[A-Za-z-][0-9A-Za-z-]*))*))?(?:\+([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?$/;
const SLUG = /^[a-z0-9]+(?:-[a-z0-9]+)*$/;

function validateOptions(options: AdventurePackageStorageOptionsV1) {
  if (!options || typeof options !== "object") {
    throw new Error("ADVENTURE_STORAGE_OPTIONS_REQUIRED");
  }
  if (typeof options.supabaseUrl !== "string" || !options.supabaseUrl.trim()) {
    throw new Error("ADVENTURE_STORAGE_URL_REQUIRED");
  }
  let url: URL;
  try {
    url = new URL(options.supabaseUrl.trim());
  } catch {
    throw new Error("ADVENTURE_STORAGE_URL_INVALID");
  }
  if (!["https:", "http:"].includes(url.protocol) || url.username || url.password ||
      url.search || url.hash || url.pathname.replace(/\/+$/, "") !== "") {
    throw new Error("ADVENTURE_STORAGE_URL_INVALID");
  }
  if (typeof options.serviceRoleKey !== "string" || options.serviceRoleKey.trim().length < 20) {
    throw new Error("ADVENTURE_STORAGE_SERVICE_ROLE_KEY_REQUIRED");
  }
  const timeoutMs = options.timeoutMs ?? DEFAULT_TIMEOUT_MS;
  if (!Number.isSafeInteger(timeoutMs) || timeoutMs < 500 || timeoutMs > 30_000) {
    throw new Error("ADVENTURE_STORAGE_TIMEOUT_INVALID");
  }
  const maxObjectBytes = options.maxObjectBytes ?? DEFAULT_MAX_OBJECT_BYTES;
  if (!Number.isSafeInteger(maxObjectBytes) || maxObjectBytes < 1 || maxObjectBytes > DEFAULT_MAX_OBJECT_BYTES) {
    throw new Error("ADVENTURE_STORAGE_RESPONSE_LIMIT_INVALID");
  }
  return {
    baseUrl: url.origin,
    key: options.serviceRoleKey,
    timeoutMs,
    maxObjectBytes,
    fetchImpl: options.fetchImpl ?? fetch,
  };
}

function safeRequest(request: AdventurePackageByteRequestV1): string {
  if (!request || typeof request !== "object") {
    throw new Error("ADVENTURE_STORAGE_PACKAGE_IDENTITY_INVALID");
  }
  if (!["world", "adventure", "reference"].includes(request.package_kind) ||
      typeof request.package_id !== "string" || !SLUG.test(request.package_id) ||
      typeof request.package_version !== "string" || !SEMVER.test(request.package_version)) {
    throw new Error("ADVENTURE_STORAGE_PACKAGE_IDENTITY_INVALID");
  }
  const parts = [
    "packages",
    request.package_kind,
    request.package_id,
    request.package_version + ".json",
  ];
  return parts.map((part) => encodeURIComponent(part)).join("/");
}

export function createAdventurePackageStorageByteSourceV1(
  options: AdventurePackageStorageOptionsV1,
): AdventurePackageByteSourceV1 {
  const config = validateOptions(options);

  return async (request) => {
    const objectPath = safeRequest(request);
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), config.timeoutMs);
    try {
      const response = await config.fetchImpl(
        config.baseUrl + "/storage/v1/object/authenticated/" +
          ADVENTURE_PRIVATE_PACKAGE_BUCKET_V1 + "/" + objectPath,
        {
          method: "GET",
          headers: {
            apikey: config.key,
            authorization: "Bearer " + config.key,
            accept: "application/json",
            "cache-control": "no-store",
          },
          signal: controller.signal,
        },
      );

      if (response.status === 404) {
        try { await response.body?.cancel(); } catch { /* best effort */ }
        return null;
      }
      if (!response.ok) {
        try { await response.body?.cancel(); } catch { /* best effort */ }
        throw new Error("ADVENTURE_STORAGE_HTTP_" + response.status);
      }
      if (!response.body) throw new Error("ADVENTURE_STORAGE_BODY_UNAVAILABLE");

      const declaredLength = response.headers.get("content-length");
      if (declaredLength && /^\d+$/.test(declaredLength) &&
          Number(declaredLength) > config.maxObjectBytes) {
        try { await response.body.cancel(); } catch { /* best effort */ }
        throw new Error("ADVENTURE_STORAGE_OBJECT_TOO_LARGE");
      }

      const reader = response.body.getReader();
      const chunks: Uint8Array[] = [];
      let totalBytes = 0;
      while (true) {
        const part = await reader.read();
        if (part.done) break;
        totalBytes += part.value.byteLength;
        if (totalBytes > config.maxObjectBytes) {
          try { await reader.cancel(); } catch { /* best effort */ }
          throw new Error("ADVENTURE_STORAGE_OBJECT_TOO_LARGE");
        }
        chunks.push(part.value);
      }
      if (totalBytes < 1) throw new Error("ADVENTURE_STORAGE_OBJECT_EMPTY");

      const bytes = new Uint8Array(totalBytes);
      let offset = 0;
      for (const chunk of chunks) {
        bytes.set(chunk, offset);
        offset += chunk.byteLength;
      }
      return bytes;
    } catch (error) {
      if (controller.signal.aborted) {
        throw new Error("ADVENTURE_STORAGE_TIMEOUT");
      }
      if (error instanceof Error && /^ADVENTURE_STORAGE_(HTTP_[0-9]{3}|OBJECT_TOO_LARGE|BODY_UNAVAILABLE|OBJECT_EMPTY)$/.test(error.message)) {
        throw error;
      }
      throw new Error("ADVENTURE_STORAGE_NETWORK_ERROR");
    } finally {
      clearTimeout(timer);
    }
  };
}
