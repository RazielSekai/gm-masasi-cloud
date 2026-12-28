import {
  verifyRuntimeAttestation,
  type RuntimeAttestation,
} from "../_shared/gm-v5-attestation.ts";
import {
  NARRATIVE_BRIDGE_AUDIENCE,
  NARRATIVE_BRIDGE_CAPABILITIES,
  NARRATIVE_BRIDGE_COMMAND_TYPE,
  NARRATIVE_BRIDGE_POLICY_VERSION,
  NARRATIVE_BRIDGE_PROTOCOL,
  narrativeBridgeExpectation,
  narrativeBridgeRequestDigest,
  narrativeBridgeScopeDigest,
} from "../_shared/gm-v5-narrative-bridge.ts";
import {
  buildAutomaticToolPlan,
  buildContextBundle,
  countArchiveRecords,
  deriveSceneNpcIds,
  isPlainObjectExport,
  MAX_BODY_BYTES,
  MAX_TOOL_CALLS,
  sha256Hex,
  splitSerializedBundle,
  TOOL_REGISTRY,
  validateContextRequest,
  validateToolArguments,
} from "./context.ts";

const AUTH_TIMEOUT_MS = 5_000;
const MEMORY_TIMEOUT_MS = 8_000;
const REQUEST_TIMEOUT_MS = 25_000;
const RATE_WINDOW_MS = 60_000;
const RATE_MAX = 10;

type HandlerDeps = {
  env?: (name: string) => string | undefined;
  fetch?: typeof fetch;
  now?: () => number;
  randomUUID?: () => string;
};

type RuntimeContextInput = {
  protocol: typeof NARRATIVE_BRIDGE_PROTOCOL;
  schema_version: 1;
  request_id: string;
  operation_id: string;
  room_code: string;
  user_id: string;
  member_id: string;
  user_message: string;
  npc_ids: string[];
  runtime_attestation: RuntimeAttestation;
  query: string;
  targets: string[];
  budget_chars: number;
  tool_calls: Array<{ name: string; arguments: Record<string, unknown> }>;
};

function isExactServiceRoleApiKey(suppliedApiKey: string, serviceRoleKey: string): boolean {
  if (!serviceRoleKey || suppliedApiKey.length !== serviceRoleKey.length) return false;
  let difference = 0;
  for (let index = 0; index < serviceRoleKey.length; index++) {
    difference |= suppliedApiKey.charCodeAt(index) ^ serviceRoleKey.charCodeAt(index);
  }
  return difference === 0;
}

function validateRuntimeContextInput(value: unknown): RuntimeContextInput {
  if (!value || typeof value !== "object" || Array.isArray(value)) {
    throw new GatewayError(400, "RUNTIME_CONTEXT_INVALID", "Runtime context envelope must be an object.");
  }
  const raw = value as Record<string, unknown>;
  const allowed = [
    "protocol", "schema_version", "request_id", "operation_id", "room_code",
    "user_id", "member_id", "user_message", "npc_ids", "runtime_attestation",
    "query", "targets", "budget_chars", "tool_calls",
  ];
  if (Object.keys(raw).some((key) => !allowed.includes(key)) ||
      raw.protocol !== "GM_CONTEXT_RUNTIME_V1" || raw.schema_version !== 1 ||
      typeof raw.request_id !== "string" || !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(raw.request_id) ||
      typeof raw.operation_id !== "string" || !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(raw.operation_id) ||
      typeof raw.room_code !== "string" || !/^[A-Z0-9][A-Z0-9_-]{2,31}$/.test(raw.room_code) ||
      typeof raw.user_id !== "string" || !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(raw.user_id) ||
      typeof raw.member_id !== "string" || !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(raw.member_id) ||
      typeof raw.user_message !== "string" || !raw.user_message.trim() || raw.user_message.length > 4_000 ||
      !Array.isArray(raw.npc_ids) || raw.npc_ids.length > 8 ||
      raw.npc_ids.some((id) => typeof id !== "string" || !/^npc:[a-z0-9]+(?:-[a-z0-9]+)*$/.test(id)) ||
      new Set(raw.npc_ids).size !== raw.npc_ids.length ||
      !raw.runtime_attestation || typeof raw.runtime_attestation !== "object" ||
      typeof raw.query !== "string" || raw.query.length > 1_000 ||
      !Array.isArray(raw.targets) || !Number.isInteger(raw.budget_chars) ||
      !Array.isArray(raw.tool_calls)) {
    throw new GatewayError(400, "RUNTIME_CONTEXT_INVALID", "Runtime context envelope failed schema validation.");
  }
  return raw as unknown as RuntimeContextInput;
}

type ToolResult = {
  name: string;
  status: "ok" | "unavailable" | "error";
  elapsed_ms: number;
  count?: number;
  reason?: string;
  data?: unknown;
};

class GatewayError extends Error {
  status: number;
  code: string;
  constructor(status: number, code: string, message: string) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

function parseAllowedOrigins(raw: string | undefined): Set<string> {
  return new Set((raw ?? "").split(",").map((x) => x.trim()).filter(Boolean));
}

function corsHeaders(origin: string | null, allowedOrigins: Set<string>): HeadersInit {
  const headers: Record<string, string> = {
    "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Access-Control-Max-Age": "600",
    "Vary": "Origin",
  };
  if (origin && allowedOrigins.has(origin)) headers["Access-Control-Allow-Origin"] = origin;
  return headers;
}

function jsonResponse(status: number, payload: unknown, headers: HeadersInit): Response {
  return new Response(JSON.stringify(payload), {
    status,
    headers: { ...Object.fromEntries(new Headers(headers).entries()), "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store" },
  });
}

function errorResponse(error: GatewayError, headers: HeadersInit, requestId?: string): Response {
  return jsonResponse(error.status, {
    protocol: "GM_CONTEXT_V1",
    schema_version: 1,
    error: { code: error.code, message: error.message },
    ...(requestId ? { request_id: requestId } : {}),
  }, headers);
}

async function fetchWithTimeout(
  fetchImpl: typeof fetch,
  url: string,
  init: RequestInit,
  timeoutMs: number,
): Promise<Response> {
  const controller = new AbortController();
  const upstreamSignal = init.signal;
  const abortFromUpstream = () => controller.abort(upstreamSignal?.reason);
  if (upstreamSignal) {
    if (upstreamSignal.aborted) abortFromUpstream();
    else upstreamSignal.addEventListener("abort", abortFromUpstream, { once: true });
  }
  const timer = setTimeout(() => controller.abort(new DOMException("Timed out", "TimeoutError")), timeoutMs);
  try {
    return await fetchImpl(url, { ...init, signal: controller.signal });
  } finally {
    clearTimeout(timer);
    upstreamSignal?.removeEventListener("abort", abortFromUpstream);
  }
}

function isMissingRpc(body: string): boolean {
  return /PGRST202|could not find the function|schema cache/i.test(body);
}

function safeJsonParse(text: string): unknown {
  try {
    return JSON.parse(text);
  } catch {
    return null;
  }
}

async function readLimitedBody(request: Request, maxBytes: number): Promise<string> {
  if (!request.body) return "";
  const reader = request.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  try {
    while (true) {
      const { value, done } = await reader.read();
      if (done) break;
      total += value.byteLength;
      if (total > maxBytes) {
        await reader.cancel();
        throw new GatewayError(413, "BODY_TOO_LARGE", "Request body exceeds the allowed size.");
      }
      chunks.push(value);
    }
  } finally {
    reader.releaseLock();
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
    throw new GatewayError(400, "BODY_INVALID_UTF8", "Request body must be valid UTF-8 JSON.");
  }
}

function statusForFetchError(error: unknown): GatewayError {
  if (error instanceof DOMException && error.name === "TimeoutError") return new GatewayError(504, "UPSTREAM_TIMEOUT", "A context source did not respond within its time limit.");
  if (error instanceof Error && error.name === "AbortError") return new GatewayError(504, "UPSTREAM_TIMEOUT", "A context source did not respond within its time limit.");
  return new GatewayError(502, "UPSTREAM_UNAVAILABLE", "A required context source could not be reached.");
}

export function createHandler(deps: HandlerDeps = {}) {
  const env = deps.env ?? ((name: string) => Deno.env.get(name));
  const fetchImpl = deps.fetch ?? fetch;
  const now = deps.now ?? (() => Date.now());
  const randomUUID = deps.randomUUID ?? (() => crypto.randomUUID());
  const rate = new Map<string, number[]>();
  const allowedOrigins = parseAllowedOrigins(env("GM_CONTEXT_ALLOWED_ORIGINS"));
  allowedOrigins.add("https://cdn.jsdelivr.net");
  allowedOrigins.add("null");
  // Dedicated local playtest origin. This is a browser-origin allowance only;
  // Supabase JWT verification and GM room-key validation remain in force.
  allowedOrigins.add("http://127.0.0.1:8000");

  function allowRequest(userId: string): boolean {
    const current = now();
    const recent = (rate.get(userId) ?? []).filter((stamp) => current - stamp < RATE_WINDOW_MS);
    if (recent.length >= RATE_MAX) {
      rate.set(userId, recent);
      return false;
    }
    recent.push(current);
    rate.set(userId, recent);
    if (rate.size > 2_000) {
      for (const [key, stamps] of rate) if (!stamps.length || current - stamps[stamps.length - 1] >= RATE_WINDOW_MS) rate.delete(key);
    }
    return true;
  }

  async function authenticate(authHeader: string | null, supabaseUrl: string, apiKey: string): Promise<{ id: string }> {
    if (!authHeader || !/^Bearer\s+\S+$/i.test(authHeader)) throw new GatewayError(401, "AUTH_REQUIRED", "A valid signed-in Supabase user session is required.");
    let response: Response;
    try {
      response = await fetchWithTimeout(fetchImpl, `${supabaseUrl}/auth/v1/user`, {
        method: "GET",
        headers: { apikey: apiKey, Authorization: authHeader, Accept: "application/json" },
        cache: "no-store",
      }, AUTH_TIMEOUT_MS);
    } catch (error) {
      throw statusForFetchError(error);
    }
    if (!response.ok) throw new GatewayError(401, "AUTH_INVALID", "The supplied Supabase user session is invalid or expired.");
    const user = await response.json().catch(() => null);
    if (!user || typeof user.id !== "string") throw new GatewayError(401, "AUTH_INVALID", "The supplied Supabase user session could not be verified.");
    if (user.is_anonymous !== false) throw new GatewayError(403, "ANONYMOUS_USER_BLOCKED", "A verified non-anonymous Supabase user is required for GM context.");
    return { id: user.id };
  }

  async function authorizeRuntimeContext(
    input: unknown,
    authorization: string | null,
    suppliedApiKey: string,
    supabaseUrl: string,
    serviceRoleKey: string,
  ): Promise<{ parsed: ReturnType<typeof validateContextRequest>; userId: string; authHeader: string; apiKey: string }> {
    if (env("GM_V5_NARRATIVE_BRIDGE_ENABLED") === "false") {
      throw new GatewayError(403, "RUNTIME_CONTEXT_DISABLED", "The V5 narrative context bridge is disabled.");
    }
    if ((authorization ?? "").trim() !== "" || !isExactServiceRoleApiKey(suppliedApiKey, serviceRoleKey)) {
      throw new GatewayError(401, "RUNTIME_SERVICE_ROLE_REQUIRED", "A trusted server role is required for Runtime context.");
    }
    const bridge = validateRuntimeContextInput(input);
    const callServerRpc = async (name: string, args: Record<string, unknown>): Promise<unknown> => {
      let response: Response;
      try {
        response = await fetchWithTimeout(fetchImpl, `${supabaseUrl}/rest/v1/rpc/${name}`, {
          method: "POST",
          headers: {
            apikey: serviceRoleKey,
            "Content-Type": "application/json",
            Accept: "application/json",
          },
          body: JSON.stringify(args),
          cache: "no-store",
        }, AUTH_TIMEOUT_MS);
      } catch (error) {
        throw statusForFetchError(error);
      }
      const body = await response.text();
      if (!response.ok) throw new GatewayError(response.status >= 500 ? 503 : 403,
        "RUNTIME_CONTEXT_" + name.toUpperCase() + "_REJECTED",
        "A required server-side identity or signing-key check failed.");
      const parsed = safeJsonParse(body);
      if (parsed === null && body !== "null") throw new GatewayError(502, "RUNTIME_CONTEXT_RPC_INVALID", "A server identity RPC returned invalid JSON.");
      return parsed;
    };

    const room = await callServerRpc("s02_get_runtime_room_context_v1", {
      p_code: bridge.room_code,
      p_user_id: bridge.user_id,
    });
    if (!room || typeof room !== "object" || Array.isArray(room) ||
        (room as Record<string, unknown>).status !== "ok" ||
        (room as Record<string, unknown>).room_code !== bridge.room_code ||
        (room as Record<string, unknown>).room_id === undefined ||
        (room as Record<string, unknown>).member_id !== bridge.member_id ||
        (room as Record<string, unknown>).user_id !== bridge.user_id ||
        typeof (room as Record<string, unknown>).gm_key !== "string" ||
        ((room as Record<string, unknown>).gm_key as string).length < 16) {
      throw new GatewayError(403, "RUNTIME_ROOM_MEMBERSHIP_REJECTED", "The Runtime actor is not bound to the requested player membership.");
    }
    const roomRow = room as Record<string, unknown>;
    const roomId = String(roomRow.room_id);
    if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(roomId)) {
      throw new GatewayError(403, "RUNTIME_ROOM_SCOPE_INVALID", "The Runtime room scope is invalid.");
    }

    const key = await callServerRpc("gm_v5_get_runtime_verification_key_v1", {
      p_key_id: bridge.runtime_attestation.key_id,
    });
    if (!key || typeof key !== "object" || Array.isArray(key)) {
      throw new GatewayError(403, "RUNTIME_TRUSTED_KEY_INVALID", "The Runtime signing key is not trusted.");
    }
    const keyRow = key as Record<string, unknown>;
    if (typeof keyRow.key_id !== "string" ||
        (keyRow.algorithm !== "ES256" && keyRow.algorithm !== "EdDSA") ||
        !keyRow.public_jwk || typeof keyRow.public_jwk !== "object" ||
        typeof keyRow.status !== "string") {
      throw new GatewayError(403, "RUNTIME_TRUSTED_KEY_INVALID", "The Runtime signing key is not trusted.");
    }
    const identity = {
      request_id: bridge.request_id,
      operation_id: bridge.operation_id,
      room_code: bridge.room_code,
      room_id: roomId,
      user_id: bridge.user_id,
      member_id: bridge.member_id,
      user_message: bridge.user_message,
      npc_ids: bridge.npc_ids,
    };
    const scopeDigest = await narrativeBridgeScopeDigest(identity);
    const requestDigest = await narrativeBridgeRequestDigest(bridge);
    let claims;
    try {
      claims = await verifyRuntimeAttestation(
        bridge.runtime_attestation,
        [{
          keyId: keyRow.key_id,
          algorithm: keyRow.algorithm as "ES256" | "EdDSA",
          status: keyRow.status as "active" | "overlap" | "revoked" | "retired",
          publicJwk: keyRow.public_jwk as JsonWebKey,
          notBeforeMs: typeof keyRow.not_before_ms === "number" ? keyRow.not_before_ms : null,
          notAfterMs: typeof keyRow.not_after_ms === "number" ? keyRow.not_after_ms : null,
        }],
        narrativeBridgeExpectation(identity, scopeDigest, requestDigest, "context.read"),
        { nowMs: now() },
      );
    } catch {
      throw new GatewayError(403, "RUNTIME_ATTESTATION_INVALID", "The Runtime attestation failed cryptographic or scope validation.");
    }
    if (claims.iss !== "gm-v5-runtime" ||
        claims.sub !== "user:" + bridge.user_id ||
        claims.policy_version !== NARRATIVE_BRIDGE_POLICY_VERSION ||
        JSON.stringify(claims.capabilities) !== JSON.stringify([...NARRATIVE_BRIDGE_CAPABILITIES])) {
      throw new GatewayError(403, "RUNTIME_ATTESTATION_CLAIMS_INVALID", "The Runtime attestation does not grant the required context capability.");
    }

    const parsed = validateContextRequest({
      protocol: "GM_CONTEXT_V1",
      schema_version: 1,
      request_id: bridge.request_id,
      room_code: bridge.room_code,
      gm_key: roomRow.gm_key,
      query: bridge.query,
      npc_ids: bridge.npc_ids,
      targets: bridge.targets,
      budget_chars: bridge.budget_chars,
      tool_calls: bridge.tool_calls,
    }, randomUUID);
    return {
      parsed: { ...parsed, npc_address_query: bridge.user_message },
      userId: bridge.user_id,
      authHeader: "",
      apiKey: serviceRoleKey,
    };
  }

  async function callRpc(
    rpcName: string,
    args: Record<string, unknown>,
    authHeader: string,
    supabaseUrl: string,
    apiKey: string,
    timeoutMs: number,
  ): Promise<unknown> {
    let response: Response;
    try {
      response = await fetchWithTimeout(fetchImpl, `${supabaseUrl}/rest/v1/rpc/${rpcName}`, {
        method: "POST",
        headers: {
          apikey: apiKey,
          ...(authHeader ? { Authorization: authHeader } : {}),
          "Content-Type": "application/json",
          Accept: "application/json",
        },
        body: JSON.stringify(args),
        cache: "no-store",
      }, timeoutMs);
    } catch (error) {
      throw statusForFetchError(error);
    }
    const bodyText = await response.text();
    if (!response.ok) {
      if (isMissingRpc(bodyText)) throw new GatewayError(503, "CONTEXT_SOURCE_NOT_INSTALLED", "A required read-only context RPC is not installed yet.");
      if (response.status === 401 || response.status === 403) throw new GatewayError(403, "ROOM_ACCESS_DENIED", "The GM room credential was rejected by the context source.");
      if (response.status >= 500) throw new GatewayError(502, "UPSTREAM_DATABASE_ERROR", "The context source returned an unavailable response.");
      throw new GatewayError(400, "CONTEXT_SOURCE_REJECTED", "The context source rejected the request arguments.");
    }
    const parsed = safeJsonParse(bodyText);
    if (parsed === null && bodyText !== "null") throw new GatewayError(502, "UPSTREAM_INVALID_JSON", "The context source returned invalid JSON.");
    return parsed;
  }

  async function executeExtraTool(
    call: { name: string; arguments: Record<string, unknown> },
    request: ReturnType<typeof validateContextRequest>,
    authHeader: string,
    supabaseUrl: string,
    apiKey: string,
    deadline: number,
  ): Promise<ToolResult> {
    const started = now();
    const tool = TOOL_REGISTRY[call.name as keyof typeof TOOL_REGISTRY];
    try {
      validateToolArguments(call.name, call.arguments, request.query, request.npc_ids);
      if (!tool.readOnlyVerified) throw new GatewayError(403, "TOOL_NOT_READ_ONLY", "The requested tool is not approved for read-only context access.");
      const remaining = deadline - now();
      if (remaining <= 0) throw new GatewayError(504, "REQUEST_DEADLINE", "The context request reached its overall time limit.");
      let rpcArgs: Record<string, unknown> = {
        p_room_code: request.room_code,
        p_gm_key: request.gm_key,
      };
      if (call.name === "get_npc_context_readonly") {
        rpcArgs.p_npc_ids = call.arguments.npc_ids ?? request.npc_ids;
      } else {
        rpcArgs.p_query = call.arguments.query ?? request.query;
        rpcArgs.p_limit = call.arguments.limit ?? (call.name === "search_memory_archive" ? 4 : 6);
      }
      const data = await callRpc(tool.rpc, rpcArgs, authHeader, supabaseUrl, apiKey, Math.min(tool.timeoutMs, remaining));
      const count = call.name === "get_npc_context_readonly"
        ? (Array.isArray((data as any)?.npc_context) ? (data as any).npc_context.length : 0)
        : countArchiveRecords(data);
      return { name: call.name, status: "ok", elapsed_ms: now() - started, count, data };
    } catch (error) {
      const typed = error instanceof GatewayError ? error : statusForFetchError(error);
      const unavailable = typed.code === "CONTEXT_SOURCE_NOT_INSTALLED" || typed.code === "UPSTREAM_TIMEOUT" || typed.status >= 500;
      return {
        name: call.name,
        status: unavailable ? "unavailable" : "error",
        elapsed_ms: now() - started,
        reason: typed.code === "CONTEXT_SOURCE_NOT_INSTALLED" ? "migration_not_applied" : typed.code.toLowerCase(),
      };
    }
  }

  return async function handle(request: Request): Promise<Response> {
    const origin = request.headers.get("Origin");
    const headers = corsHeaders(origin, allowedOrigins);
    if (origin && (!allowedOrigins.size || !allowedOrigins.has(origin))) {
      return errorResponse(new GatewayError(403, "ORIGIN_NOT_ALLOWED", "This browser origin is not allowed or the origin allowlist is not configured."), headers);
    }
    if (request.method === "OPTIONS") return new Response(null, { status: 204, headers });
    if (request.method !== "POST") return errorResponse(new GatewayError(405, "METHOD_NOT_ALLOWED", "Use POST for GM context requests."), headers);
    if (!request.headers.get("content-type")?.toLowerCase().includes("application/json")) {
      return errorResponse(new GatewayError(415, "JSON_REQUIRED", "Content-Type must be application/json."), headers);
    }
    const declaredLength = request.headers.get("content-length");
    if (declaredLength !== null && (!/^\d+$/.test(declaredLength) || Number(declaredLength) > MAX_BODY_BYTES)) {
      return errorResponse(new GatewayError(413, "BODY_TOO_LARGE", "Request body exceeds the allowed size."), headers);
    }

    const supabaseUrl = (env("SUPABASE_URL") ?? "").replace(/\/+$/, "");
    let apiKey = env("SUPABASE_ANON_KEY") ?? env("SUPABASE_PUBLISHABLE_KEY") ?? "";
    const serviceRoleKey = env("SUPABASE_SERVICE_ROLE_KEY") ?? "";
    if (!supabaseUrl || !apiKey) return errorResponse(new GatewayError(503, "GATEWAY_NOT_CONFIGURED", "The context gateway is not configured."), headers);

    let authHeader = request.headers.get("Authorization");
    let bodyText = "";
    try {
      bodyText = await readLimitedBody(request, MAX_BODY_BYTES);
    } catch (error) {
      const typed = error instanceof GatewayError
        ? error
        : new GatewayError(400, "BODY_UNREADABLE", "Request body could not be read.");
      return errorResponse(typed, headers);
    }
    const input = safeJsonParse(bodyText);
    if (input === null) return errorResponse(new GatewayError(400, "INVALID_JSON", "Request body must be valid JSON."), headers);

    let parsed: ReturnType<typeof validateContextRequest>;
    let user: { id: string };
    const isRuntimeContext = !!input && typeof input === "object" && !Array.isArray(input) &&
      (input as Record<string, unknown>).protocol === "GM_CONTEXT_RUNTIME_V1";
    if (isRuntimeContext) {
      try {
        const bridge = await authorizeRuntimeContext(
          input, authHeader, request.headers.get("apikey") ?? "", supabaseUrl, serviceRoleKey,
        );
        parsed = bridge.parsed;
        user = { id: bridge.userId };
        authHeader = bridge.authHeader;
        apiKey = bridge.apiKey;
      } catch (error) {
        return errorResponse(
          error instanceof GatewayError ? error : new GatewayError(403, "RUNTIME_CONTEXT_REJECTED", "The signed Runtime context request was rejected."),
          headers,
        );
      }
    } else {
      try {
        parsed = validateContextRequest(input, randomUUID);
      } catch (error) {
        const message = error instanceof Error ? error.message : "Request validation failed.";
        return errorResponse(new GatewayError(400, "INVALID_CONTEXT_REQUEST", message), headers);
      }
      try {
        user = await authenticate(authHeader, supabaseUrl, apiKey);
      } catch (error) {
        return errorResponse(error instanceof GatewayError ? error : statusForFetchError(error), headers, parsed.request_id);
      }
    }

    const started = now();
    if (!allowRequest(user.id)) return errorResponse(new GatewayError(429, "RATE_LIMITED", "This account has reached the context request limit."), headers, parsed.request_id);

    const deadline = started + REQUEST_TIMEOUT_MS;
    let memoryData: unknown;
    try {
      memoryData = await callRpc("dnd_get_gm_memory_v1", {
        p_room_code: parsed.room_code,
        p_gm_key: parsed.gm_key,
      }, authHeader!, supabaseUrl, apiKey, MEMORY_TIMEOUT_MS);
    } catch (error) {
      const typed = error instanceof GatewayError ? error : statusForFetchError(error);
      const safe = typed.code === "ROOM_ACCESS_DENIED" || typed.code === "CONTEXT_SOURCE_REJECTED"
        ? new GatewayError(403, "ROOM_ACCESS_DENIED", "The GM room credential was rejected.")
        : typed;
      return errorResponse(safe, headers, parsed.request_id);
    }
    if (!isPlainObjectExport(memoryData) || !isPlainObjectExport(memoryData.gm_memory)) {
      return errorResponse(new GatewayError(502, "GM_MEMORY_SHAPE_INVALID", "The GM memory source returned an invalid context shape."), headers, parsed.request_id);
    }

    const effectiveRequest = {
      ...parsed,
      // The request message is authenticated (and Runtime- attested on player turns).
      // Resolve a mentioned NPC only against this room's authoritative GM-memory records.
      npc_ids: deriveSceneNpcIds(
        (memoryData as any).gm_memory,
        parsed.npc_ids,
        parsed.npc_address_query ?? parsed.query,
        true,
      ),
    };
    const automaticPlan = buildAutomaticToolPlan(effectiveRequest);
    // Runtime deliberately supplies an empty tool plan so the player cannot choose
    // context tools. The trusted gateway may still perform this one bounded,
    // read-only NPC lookup for GM-memory-derived ids; it does not enable archive
    // searches or any mutating operation.
    const runtimeNpcReadPlan = isRuntimeContext &&
      parsed.explicit_tool_plan &&
      parsed.tool_calls.length === 0 &&
      effectiveRequest.npc_ids.length > 0 &&
      (parsed.targets.includes("npc") || parsed.targets.includes("relationships"))
      ? [{ name: "get_npc_context_readonly", arguments: { npc_ids: effectiveRequest.npc_ids } }]
      : [];
    const plan = runtimeNpcReadPlan.length ? runtimeNpcReadPlan : automaticPlan;
    if (plan.length + 1 > MAX_TOOL_CALLS) {
      return errorResponse(new GatewayError(400, "TOOL_CALL_LIMIT", "The request exceeds the maximum tool-call count."), headers, parsed.request_id);
    }

    const toolResults: ToolResult[] = [{
      name: "get_gm_memory",
      status: "ok",
      elapsed_ms: 0,
      count: Object.keys((memoryData as Record<string, unknown>).gm_memory as Record<string, unknown>).length,
      data: memoryData,
    }];
    for (const call of plan) {
      if (now() >= deadline) {
        toolResults.push({ name: call.name, status: "unavailable", elapsed_ms: 0, reason: "overall_request_deadline" });
        continue;
      }
      toolResults.push(await executeExtraTool(call, effectiveRequest, authHeader!, supabaseUrl, apiKey, deadline));
    }

    const payloads: { gmMemory: Record<string, unknown>; npcContext?: unknown; memoryArchive?: unknown; storyArchive?: unknown } = {
      gmMemory: memoryData as Record<string, unknown>,
    };
    for (const result of toolResults) {
      if (result.status !== "ok" || result.data === undefined) continue;
      if (result.name === "get_npc_context_readonly") payloads.npcContext = result.data;
      if (result.name === "search_memory_archive") payloads.memoryArchive = result.data;
      if (result.name === "search_story_archive") payloads.storyArchive = result.data;
    }

    let built: ReturnType<typeof buildContextBundle>;
    try {
      built = buildContextBundle(effectiveRequest, payloads);
    } catch {
      return errorResponse(new GatewayError(502, "CONTEXT_ASSEMBLY_FAILED", "The retrieved context could not be assembled safely."), headers, parsed.request_id);
    }

    const serializedBundle = JSON.stringify(built.bundle);
    const chunks = splitSerializedBundle(serializedBundle, parsed.budget_chars);
    const cacheKey = await sha256Hex(JSON.stringify({
      room_id: (memoryData as any).room_id ?? null,
      memory_revision: (memoryData as any).memory_revision ?? null,
      query: parsed.query,
      npc_ids: effectiveRequest.npc_ids,
      targets: parsed.targets,
      tools: toolResults.map((x) => ({ name: x.name, status: x.status, data: x.data ?? null })),
      budget_chars: parsed.budget_chars,
    }));

    const warnings = [...built.warnings];
    const memoryChars = JSON.stringify((memoryData as any).gm_memory).length;
    if (memoryChars > 12_000) warnings.push("active_memory_over_12000_chars: source memory exceeds its expected server-side budget; no records were silently removed by the gateway.");
    for (const result of toolResults) {
      if (result.status !== "ok") warnings.push(`${result.name}:${result.reason ?? "unavailable"}`);
    }

    const requestedScopeExclusions = built.excluded.filter((item) => item.reason !== "target_module_not_requested");
    const incompleteTools = toolResults.filter((item) => item.status !== "ok");
    const manifest = {
      complete: requestedScopeExclusions.length === 0 && incompleteTools.length === 0 && memoryChars <= 12_000 && !warnings.some((item) => item.includes("not_loaded") || item.includes("private_character_field_excluded") || item.includes("inventory_not_loaded")),
      included: built.included,
      excluded: built.excluded,
      warnings,
      source_coverage: {
        active_gm_memory: "loaded",
        narrative_private_context: payloads.npcContext === undefined ? "not_loaded" : "loaded",
        structured_archive: payloads.memoryArchive === undefined ? "not_loaded" : "loaded",
        story_archive: payloads.storyArchive === undefined ? "not_loaded" : "loaded",
        inventory: parsed.targets.includes("inventory") ? "not_loaded_no_safe_read_rpc" : "not_requested",
      },
      budget: {
        max_part_chars: parsed.budget_chars,
        bundle_chars: serializedBundle.length,
        part_count: chunks.length,
        estimated_tokens: Math.ceil(serializedBundle.length / 4),
        estimate_note: "Rough character/4 estimate, not a tokenizer measurement.",
      },
    };
    const responsePayload = {
      protocol: "GM_CONTEXT_V1",
      schema_version: 1,
      request_id: parsed.request_id,
      request_scope: { targets: parsed.targets, npc_ids_used: effectiveRequest.npc_ids },
      room: {
        room_id: (memoryData as any).room_id ?? null,
        room_code: (memoryData as any).room_code ?? parsed.room_code,
        turn_no: Number((memoryData as any).turn_no) || 0,
        memory_revision: Number((memoryData as any).memory_revision) || 0,
      },
      bundle: chunks.length === 1 ? built.bundle : null,
      bundle_parts: chunks.length > 1 ? chunks.map((content, index) => ({ index: index + 1, total: chunks.length, content })) : [],
      parts_assembly: chunks.length > 1 ? "Concatenate bundle_parts[].content in ascending index order, then JSON.parse the joined string." : null,
      manifest,
      tool_execution: toolResults.map(({ data: _data, ...metadata }) => metadata),
      metrics: {
        duration_ms: now() - started,
        tool_calls: toolResults.length,
        candidates: built.included.length + built.excluded.length,
        selected: built.included.length,
        excluded: built.excluded.length,
        bundle_chars: serializedBundle.length,
        estimated_tokens: Math.ceil(serializedBundle.length / 4),
        active_memory_chars: memoryChars,
      },
      cache: { mode: "candidate_only", used: false, key_sha256: cacheKey, reason: "No persistent cache until source revision signals cover every retrieval source." },
    };
    return jsonResponse(200, responsePayload, headers);
  };
}
