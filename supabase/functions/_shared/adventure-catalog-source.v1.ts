/**
 * Pinned GitHub source loader for published adventure packages.
 *
 * Server-only utility. It reads a public repository at an immutable 40-char
 * commit SHA, validates the catalogue allow-list, fetches only the canonical
 * package path, and validates the package identity before returning it.
 * It does not register packages, assign rooms, or perform database writes.
 */
import { validateAdventurePackage } from "./adventure-package.v1.ts";
import {
  ADVENTURE_CATALOG_PATH,
  resolvePublishedAdventureCatalogEntry,
  validateAdventureCatalog,
} from "./adventure-catalog.v1.ts";

export type AdventureCatalogSourceOptionsV1 = {
  repositoryOwner: string;
  repositoryName: string;
  commitSha: string;
  fetchImpl?: typeof fetch;
  timeoutMs?: number;
  maxResponseBytes?: number;
};

const DEFAULT_TIMEOUT_MS = 12_000;
const DEFAULT_MAX_RESPONSE_BYTES = 256 * 1024;
const MAX_RESPONSE_BYTES = 1024 * 1024;

function validateOptions(options: AdventureCatalogSourceOptionsV1) {
  if (!options || typeof options !== "object") throw new Error("ADVENTURE_SOURCE_OPTIONS_REQUIRED");
  if (typeof options.repositoryOwner !== "string" ||
      !/^[A-Za-z0-9](?:[A-Za-z0-9-]{0,37}[A-Za-z0-9])?$/.test(options.repositoryOwner)) {
    throw new Error("ADVENTURE_SOURCE_OWNER_INVALID");
  }
  if (typeof options.repositoryName !== "string" ||
      !/^[A-Za-z0-9_.-]{1,100}$/.test(options.repositoryName) ||
      options.repositoryName === "." || options.repositoryName === "..") {
    throw new Error("ADVENTURE_SOURCE_REPOSITORY_INVALID");
  }
  if (typeof options.commitSha !== "string" || !/^[a-f0-9]{40}$/i.test(options.commitSha)) {
    throw new Error("ADVENTURE_SOURCE_COMMIT_SHA_REQUIRED");
  }
  const timeoutMs = options.timeoutMs ?? DEFAULT_TIMEOUT_MS;
  if (!Number.isSafeInteger(timeoutMs) || timeoutMs < 500 || timeoutMs > 30_000) {
    throw new Error("ADVENTURE_SOURCE_TIMEOUT_INVALID");
  }
  const maxResponseBytes = options.maxResponseBytes ?? DEFAULT_MAX_RESPONSE_BYTES;
  if (!Number.isSafeInteger(maxResponseBytes) || maxResponseBytes < 1024 || maxResponseBytes > MAX_RESPONSE_BYTES) {
    throw new Error("ADVENTURE_SOURCE_RESPONSE_LIMIT_INVALID");
  }

  return {
    owner: options.repositoryOwner,
    repository: options.repositoryName,
    commitSha: options.commitSha.toLowerCase(),
    timeoutMs,
    maxResponseBytes,
    fetchImpl: options.fetchImpl ?? fetch,
  };
}

type SourceConfig = ReturnType<typeof validateOptions>;

async function readPinnedJson(config: SourceConfig, path: string): Promise<unknown> {
  // Paths are supplied only by constants or by the catalogue's canonical-path validator.
  const url = "https://raw.githubusercontent.com/" + config.owner + "/" +
    config.repository + "/" + config.commitSha + "/" + path;
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), config.timeoutMs);

  try {
    const response = await config.fetchImpl(url, {
      method: "GET",
      headers: { accept: "application/json" },
      redirect: "error",
      cache: "no-store",
      signal: controller.signal,
    });

    if (!response.ok) {
      try { await response.body?.cancel(); } catch { /* best-effort cancellation */ }
      throw new Error("ADVENTURE_SOURCE_HTTP_" + response.status);
    }
    if (!response.body) throw new Error("ADVENTURE_SOURCE_BODY_UNAVAILABLE");

    const reader = response.body.getReader();
    const chunks: Uint8Array[] = [];
    let total = 0;
    while (true) {
      const part = await reader.read();
      if (part.done) break;
      total += part.value.byteLength;
      if (total > config.maxResponseBytes) {
        try { await reader.cancel(); } catch { /* best-effort cancellation */ }
        throw new Error("ADVENTURE_SOURCE_RESPONSE_TOO_LARGE");
      }
      chunks.push(part.value);
    }

    const bytes = new Uint8Array(total);
    let offset = 0;
    for (const chunk of chunks) {
      bytes.set(chunk, offset);
      offset += chunk.byteLength;
    }

    let sourceText: string;
    try {
      sourceText = new TextDecoder("utf-8", { fatal: true }).decode(bytes);
    } catch {
      throw new Error("ADVENTURE_SOURCE_ENCODING_INVALID");
    }
    try {
      return JSON.parse(sourceText);
    } catch {
      throw new Error("ADVENTURE_SOURCE_JSON_INVALID");
    }
  } catch (error) {
    if (controller.signal.aborted) throw new Error("ADVENTURE_SOURCE_TIMEOUT");
    if (error instanceof Error && /^ADVENTURE_SOURCE_(HTTP_[0-9]{3}|BODY_UNAVAILABLE|RESPONSE_TOO_LARGE|ENCODING_INVALID|JSON_INVALID)$/.test(error.message)) {
      throw error;
    }
    throw new Error("ADVENTURE_SOURCE_NETWORK_ERROR");
  } finally {
    clearTimeout(timer);
  }
}

export function createAdventureCatalogSourceV1(options: AdventureCatalogSourceOptionsV1) {
  const config = validateOptions(options);

  async function loadCatalog() {
    const raw = await readPinnedJson(config, ADVENTURE_CATALOG_PATH);
    const validation = validateAdventureCatalog(raw);
    if (!validation.ok) throw new Error("ADVENTURE_CATALOG_VALIDATION_FAILED");
    return validation.catalog;
  }

  async function loadPublishedPackage(packageId: string, packageVersion: string) {
    const catalog = await loadCatalog();
    const resolved = resolvePublishedAdventureCatalogEntry(catalog, packageId, packageVersion);
    if (!resolved.ok) {
      throw new Error("ADVENTURE_" + resolved.code);
    }

    const rawPackage = await readPinnedJson(config, "adventures/" + resolved.entry.path);
    const validation = validateAdventurePackage(rawPackage);
    if (!validation.ok) throw new Error("ADVENTURE_PACKAGE_SOURCE_VALIDATION_FAILED");

    if (validation.package.package_id !== resolved.entry.package_id ||
        validation.package.package_version !== resolved.entry.package_version) {
      throw new Error("ADVENTURE_PACKAGE_SOURCE_IDENTITY_MISMATCH");
    }

    return {
      package: validation.package,
      source: {
        commit_sha: config.commitSha,
        path: "adventures/" + resolved.entry.path,
      },
    };
  }

  return { loadCatalog, loadPublishedPackage };
}
