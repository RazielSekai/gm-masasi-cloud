/**
 * PostgREST dependency provider for Adventure Transition Commit V1.
 *
 * Construct this only inside trusted server code with the service-role key
 * from server environment. Never expose the key or these dependencies to a
 * browser, model tool or player request.
 */
import type { AdventureTransitionAdapterDependencies } from "./adventure-transition-adapter.v1.ts";
import { validateAdventurePackage } from "./adventure-package.v1.ts";

export type AdventureTransitionSupabaseOptionsV1 = {
  supabaseUrl: string;
  serviceRoleKey: string;
  loadPackage?: (packageId: string, packageVersion: string) => Promise<unknown>;
  fetchImpl?: typeof fetch;
  timeoutMs?: number;
  maxResponseBytes?: number;
};

const RPC_PATH = "/rest/v1/rpc/";
const DEFAULT_TIMEOUT_MS = 12_000;
const MAX_RESPONSE_BYTES = 256 * 1024;

function validateOptions(options: AdventureTransitionSupabaseOptionsV1): {
  baseUrl: string;
  key: string;
  timeoutMs: number;
  maxResponseBytes: number;
  fetchImpl: typeof fetch;
} {
  if (!options || typeof options !== "object") throw new Error("ADVENTURE_SUPABASE_OPTIONS_REQUIRED");
  if (typeof options.supabaseUrl !== "string" || !options.supabaseUrl.trim()) {
    throw new Error("ADVENTURE_SUPABASE_URL_REQUIRED");
  }
  let url: URL;
  try {
    url = new URL(options.supabaseUrl.trim());
  } catch {
    throw new Error("ADVENTURE_SUPABASE_URL_INVALID");
  }
  if (!["https:", "http:"].includes(url.protocol) || url.username || url.password ||
      url.search || url.hash || url.pathname.replace(/\/+$/, "") !== "") {
    throw new Error("ADVENTURE_SUPABASE_URL_INVALID");
  }
  if (typeof options.serviceRoleKey !== "string" || options.serviceRoleKey.trim().length < 20) {
    throw new Error("ADVENTURE_SUPABASE_SERVICE_ROLE_KEY_REQUIRED");
  }
  const timeoutMs = options.timeoutMs ?? DEFAULT_TIMEOUT_MS;
  if (!Number.isSafeInteger(timeoutMs) || timeoutMs < 500 || timeoutMs > 30_000) {
    throw new Error("ADVENTURE_SUPABASE_TIMEOUT_INVALID");
  }
  const maxResponseBytes = options.maxResponseBytes ?? MAX_RESPONSE_BYTES;
  if (!Number.isSafeInteger(maxResponseBytes) || maxResponseBytes < 1024 || maxResponseBytes > 1024 * 1024) {
    throw new Error("ADVENTURE_SUPABASE_RESPONSE_LIMIT_INVALID");
  }
  return {
    baseUrl: url.origin,
    key: options.serviceRoleKey,
    timeoutMs,
    maxResponseBytes,
    fetchImpl: options.fetchImpl ?? fetch,
  };
}

export type AdventureTransitionSupabaseDependenciesV1 = AdventureTransitionAdapterDependencies & {
  registerPackage: (packageValue: unknown) => Promise<unknown>;
};

export function createAdventureTransitionSupabaseDependenciesV1(
  options: AdventureTransitionSupabaseOptionsV1,
): AdventureTransitionSupabaseDependenciesV1 {
  const config = validateOptions(options);

  async function rpc(name: string, args: Record<string, unknown>): Promise<unknown> {
    if (!/^[a-z][a-z0-9_]{2,80}$/.test(name)) throw new Error("ADVENTURE_SUPABASE_RPC_NAME_INVALID");
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), config.timeoutMs);
    try {
      const response = await config.fetchImpl(config.baseUrl + RPC_PATH + name, {
        method: "POST",
        headers: {
          apikey: config.key,
          authorization: "Bearer " + config.key,
          "content-type": "application/json",
          accept: "application/json",
        },
        body: JSON.stringify(args),
        signal: controller.signal,
      });

      if (!response.ok) {
        try { await response.body?.cancel(); } catch { /* best-effort cancellation */ }
        throw new Error("ADVENTURE_SUPABASE_RPC_HTTP_" + response.status);
      }
      if (!response.body) throw new Error("ADVENTURE_SUPABASE_RPC_BODY_UNAVAILABLE");

      const reader = response.body.getReader();
      const chunks: Uint8Array[] = [];
      let totalBytes = 0;
      while (true) {
        const part = await reader.read();
        if (part.done) break;
        totalBytes += part.value.byteLength;
        if (totalBytes > config.maxResponseBytes) {
          try { await reader.cancel(); } catch { /* best-effort cancellation */ }
          throw new Error("ADVENTURE_SUPABASE_RPC_RESPONSE_TOO_LARGE");
        }
        chunks.push(part.value);
      }

      const bytes = new Uint8Array(totalBytes);
      let offset = 0;
      for (const chunk of chunks) {
        bytes.set(chunk, offset);
        offset += chunk.byteLength;
      }

      let text: string;
      try {
        text = new TextDecoder("utf-8", { fatal: true }).decode(bytes);
      } catch {
        throw new Error("ADVENTURE_SUPABASE_RPC_JSON_INVALID");
      }
      try {
        return JSON.parse(text);
      } catch {
        throw new Error("ADVENTURE_SUPABASE_RPC_JSON_INVALID");
      }
    } catch (error) {
      if (controller.signal.aborted) throw new Error("ADVENTURE_SUPABASE_RPC_TIMEOUT");
      if (error instanceof Error && /^ADVENTURE_SUPABASE_RPC_(HTTP_[0-9]{3}|RESPONSE_TOO_LARGE|BODY_UNAVAILABLE|JSON_INVALID)$/.test(error.message)) {
        throw error;
      }
      throw new Error("ADVENTURE_SUPABASE_RPC_NETWORK_ERROR");
    } finally {
      clearTimeout(timer);
    }
  }

  const loadPackage = options.loadPackage ?? (async (packageId: string, packageVersion: string) => {
    const reply = await rpc("gm_adventure_get_package_v1", {
      p_package_id: packageId,
      p_package_version: packageVersion,
    });
    if (!reply || typeof reply !== "object" || Array.isArray(reply) ||
        (reply as Record<string, unknown>).status !== "found" ||
        !("package" in reply)) {
      throw new Error("ADVENTURE_PACKAGE_NOT_FOUND");
    }
    return (reply as Record<string, unknown>).package;
  });

  async function registerPackage(packageValue: unknown): Promise<unknown> {
    const validated = validateAdventurePackage(packageValue);
    if (!validated.ok) throw new Error("ADVENTURE_PACKAGE_REGISTRATION_VALIDATION_FAILED");
    return rpc("gm_adventure_register_package_v1", {
      p_package: validated.package,
    });
  }

  return {
    getCursor: (roomId) => rpc("gm_adventure_get_cursor_v1", { p_room_id: roomId }),
    initializeCursor: (roomId, packageId, packageVersion, startNodeId) =>
      rpc("gm_adventure_initialize_cursor_v1", {
        p_room_id: roomId,
        p_package_id: packageId,
        p_package_version: packageVersion,
        p_start_node_id: startNodeId,
      }),
    // Passing null instructs SQL to derive the latest committed evidence turn.
    getContext: (roomId) => rpc("gm_adventure_get_transition_context_v1", {
      p_room_id: roomId,
      p_evidence_turn_no: null,
    }),
    getReceipt: (roomId, commitId) =>
      rpc("gm_adventure_get_transition_receipt_v1", {
        p_room_id: roomId,
        p_commit_id: commitId,
      }),
    commit: (roomId, plan) =>
      rpc("gm_adventure_commit_transition_v1", {
        p_expected_room_id: roomId,
        p_plan: plan,
      }),
    loadPackage,
    registerPackage,
  };
}
