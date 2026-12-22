type Dependencies = {
  env: (name: string) => string | undefined;
  geminiKey: () => string | undefined;
  fetch: typeof globalThis.fetch;
  now?: () => number;
  timeoutMs?: number;
};

const PROMPT = "GM Masası bağlantı testi. Yalnızca GEMINI_OK yaz.";
const DEFAULT_MODEL = "gemini-4-hydrogen";
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const MAX_BODY = 1024;
const TIMEOUT_MS = 12_000;

async function readLimited(stream: ReadableStream<Uint8Array> | null, max: number): Promise<string> {
  if (!stream) return "";
  const reader = stream.getReader();
  const chunks: Uint8Array[] = [];
  let size = 0;
  try {
    while (true) {
      const { value, done } = await reader.read();
      if (done) break;
      size += value.byteLength;
      if (size > max) {
        await reader.cancel();
        throw new Error("too_large");
      }
      chunks.push(value);
    }
  } finally {
    reader.releaseLock();
  }
  const bytes = new Uint8Array(size);
  let offset = 0;
  for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.length; }
  return new TextDecoder("utf-8", { fatal: true }).decode(bytes);
}

async function fetchJson(fetcher: typeof fetch, url: string, init: RequestInit, timeoutMs: number) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    const response = await fetcher(url, { ...init, signal: controller.signal, redirect: "error" });
    if (!response.ok) {
      await response.body?.cancel();
      return { status: response.status, data: null };
    }
    const data: unknown = JSON.parse(await readLimited(response.body, 65_536));
    return { status: response.status, data };
  } catch {
    if (controller.signal.aborted) throw new Error("timeout");
    throw new Error("upstream_invalid");
  } finally {
    clearTimeout(timer);
  }
}

function record(value: unknown): Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value)
    ? value as Record<string, unknown> : {};
}

export function createHandler(deps: Dependencies) {
  // Best-effort per-instance protection. Configure a gateway quota for distributed limits.
  const attempts = new Map<string, { start: number; count: number }>();
  const now = deps.now ?? Date.now;
  const timeoutMs = deps.timeoutMs ?? TIMEOUT_MS;
  return async (req: Request): Promise<Response> => {
    const origin = req.headers.get("origin");
    const origins = new Set((deps.env("GM_NARRATOR_ALLOWED_ORIGINS") ?? "")
      .split(",").map(x => x.trim()).filter(x => x && x !== "*"));
    const headers: Record<string, string> = {
      "content-type": "application/json", "cache-control": "no-store", "vary": "Origin",
    };
    if (origin && origins.has(origin)) headers["access-control-allow-origin"] = origin;
    const reply = (status: number, body: unknown) => new Response(JSON.stringify(body), { status, headers });
    const fail = (status: number, error: string) => reply(status, { ok: false, error });
    if (origin && !origins.has(origin)) return fail(403, "origin_denied");
    if (req.method === "OPTIONS") {
      if (!origin) return fail(403, "origin_required");
      headers["access-control-allow-methods"] = "POST, OPTIONS";
      headers["access-control-allow-headers"] = "authorization, x-client-info, apikey, content-type, x-retry-count, traceparent, tracestate, baggage";
      return new Response(null, { status: 204, headers });
    }
    if (req.method !== "POST") return fail(405, "method_not_allowed");
    const bearer = req.headers.get("authorization") ?? "";
    if (!/^Bearer [A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/i.test(bearer)) {
      return fail(401, "user_jwt_required");
    }
    const length = req.headers.get("content-length");
    if (length && (!/^\d+$/.test(length) || Number(length) > MAX_BODY)) return fail(413, "body_too_large");
    if (!(req.headers.get("content-type") ?? "").toLowerCase().startsWith("application/json")) {
      return fail(415, "json_required");
    }
    try {
      const body = JSON.parse(await readLimited(req.body, MAX_BODY));
      if (!body || typeof body !== "object" || Array.isArray(body) || Object.keys(body).length) {
        return fail(400, "empty_object_required");
      }
    } catch (e) {
      return fail(e instanceof Error && e.message === "too_large" ? 413 : 400, "invalid_body");
    }
    const allowed = new Set((deps.env("GM_NARRATOR_TEST_USER_IDS") ?? "")
      .split(",").map(x => x.trim().toLowerCase()).filter(x => UUID.test(x)));
    const url = deps.env("SUPABASE_URL");
    const anon = deps.env("SUPABASE_ANON_KEY");
    if (!url || !anon || !allowed.size) return fail(503, "auth_not_configured");
    let user: Record<string, unknown>;
    try {
      const auth = await fetchJson(deps.fetch, url.replace(/\/$/, "") + "/auth/v1/user", {
        headers: { authorization: bearer, apikey: anon },
      }, timeoutMs);
      if (auth.status === 401 || auth.status === 403) return fail(401, "invalid_user_jwt");
      if (auth.status !== 200) return fail(503, "auth_unavailable");
      user = record(auth.data);
    } catch (e) {
      return fail(e instanceof Error && e.message === "timeout" ? 504 : 503, "auth_unavailable");
    }
    if (user.is_anonymous !== false || typeof user.id !== "string" ||
      !allowed.has(user.id.toLowerCase())) return fail(403, "user_not_allowed");
    const time = now();
    for (const [id, entry] of attempts) if (time - entry.start >= 60_000) attempts.delete(id);
    const entry = attempts.get(user.id) ?? { start: time, count: 0 };
    if (entry.count >= 5) return fail(429, "local_rate_limit");
    entry.count++;
    attempts.set(user.id, entry);
    const key = deps.geminiKey();
    const model = deps.env("GEMINI_MODEL") || DEFAULT_MODEL;
    if (!key || !/^gemini-[a-z0-9][a-z0-9.-]{0,70}$/.test(model)) return fail(503, "provider_not_configured");
    try {
      const upstream = await fetchJson(deps.fetch,
        "https://generativelanguage.googleapis.com/v1beta/models/" + model + ":generateContent", {
          method: "POST",
          headers: { "content-type": "application/json", "x-goog-api-key": key },
          body: JSON.stringify({
            contents: [{ role: "user", parts: [{ text: PROMPT }] }],
            generationConfig: { maxOutputTokens: 1024, temperature: 0 },
          }),
        }, timeoutMs);
      if (upstream.status === 429) return fail(429, "provider_rate_limited");
      if (upstream.status === 401 || upstream.status === 403) return fail(502, "provider_auth_error");
      if (upstream.status !== 200) return fail(502, "provider_error");
      const data = record(upstream.data);
      const candidate = Array.isArray(data.candidates) ? record(data.candidates[0]) : {};
      const parts = record(candidate.content).parts;
      const text = Array.isArray(parts) ? parts.map(record)
        .filter(p => p.thought !== true && typeof p.text === "string")
        .map(p => p.text as string).join("").trim() : "";
      if (text !== "GEMINI_OK") return fail(502, "unexpected_provider_output");
      const raw = record(data.usageMetadata);
      const usage: Record<string, number> = {};
      for (const k of ["promptTokenCount", "candidatesTokenCount", "thoughtsTokenCount", "totalTokenCount"]) {
        if (typeof raw[k] === "number" && Number.isSafeInteger(raw[k]) && (raw[k] as number) >= 0) {
          usage[k] = raw[k] as number;
        }
      }
      return reply(200, { ok: true, provider: "gemini", model, text,
        ...(data.usageMetadata ? { usage } : {}) });
    } catch (e) {
      return fail(e instanceof Error && e.message === "timeout" ? 504 : 502, "provider_unavailable");
    }
  };
}
