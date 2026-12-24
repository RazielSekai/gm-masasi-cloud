const JSON_HEADERS = { "content-type": "application/json; charset=utf-8", "cache-control": "no-store" };
const MAX_BODY_BYTES = 12 * 1024;
const recent = new Map<string, { started: number; count: number }>();
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

function json(status: number, body: unknown, origin?: string | null) {
  const headers = new Headers(JSON_HEADERS);
  headers.set("vary", "Origin");
  if (origin && ["http://localhost:8000", "http://127.0.0.1:8000"].includes(origin)) {
    headers.set("access-control-allow-origin", origin);
  }
  return new Response(JSON.stringify(body), { status, headers });
}
function fail(status: number, code: string, origin?: string | null) {
  return json(status, { protocol: "GM_PLAYER_TURN_V1", ok: false, error: { code } }, origin);
}
async function readBody(req: Request): Promise<string> {
  if (!req.body) return "";
  const reader = req.body.getReader();
  const chunks: Uint8Array[] = [];
  let size = 0;
  while (true) {
    const { value, done } = await reader.read();
    if (done) break;
    size += value.byteLength;
    if (size > MAX_BODY_BYTES) {
      await reader.cancel();
      throw new Error("body_too_large");
    }
    chunks.push(value);
  }
  const bytes = new Uint8Array(size);
  let offset = 0;
  for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.byteLength; }
  return new TextDecoder().decode(bytes);
}
function isRecord(v: unknown): v is Record<string, unknown> {
  return !!v && typeof v === "object" && !Array.isArray(v);
}
async function postJson(url: string, key: string, authorization: string, body: unknown) {
  const response = await fetch(url, {
    method: "POST",
    headers: {
      apikey: key,
      authorization,
      "content-type": "application/json",
      accept: "application/json",
    },
    body: JSON.stringify(body),
    cache: "no-store",
    redirect: "error",
  });
  const text = await response.text();
  let data: unknown = null;
  try { data = text ? JSON.parse(text) : null; } catch { data = null; }
  return { status: response.status, data };
}

Deno.serve(async (req: Request) => {
  const origin = req.headers.get("origin");
  if (req.method === "OPTIONS") {
    if (!origin || !["http://localhost:8000", "http://127.0.0.1:8000"].includes(origin)) {
      return fail(403, "origin_denied", origin);
    }
    const headers = new Headers(JSON_HEADERS);
    headers.set("access-control-allow-origin", origin);
    headers.set("access-control-allow-methods", "POST, OPTIONS");
    headers.set("access-control-allow-headers", "authorization, apikey, content-type, x-client-info, x-supabase-api-version");
    headers.set("vary", "Origin");
    return new Response(null, { status: 204, headers });
  }
  if (req.method !== "POST") return fail(405, "method_not_allowed", origin);
  if (origin && !["http://localhost:8000", "http://127.0.0.1:8000"].includes(origin)) {
    return fail(403, "origin_denied", origin);
  }
  if (!(req.headers.get("content-type") ?? "").toLowerCase().includes("application/json")) {
    return fail(415, "json_required", origin);
  }

  const authHeader = req.headers.get("authorization") ?? "";
  if (!/^Bearer [A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/i.test(authHeader)) {
    return fail(401, "user_jwt_required", origin);
  }

  let input: unknown;
  try { input = JSON.parse(await readBody(req)); }
  catch (e) { return fail(e instanceof Error && e.message === "body_too_large" ? 413 : 400, "invalid_json_or_body", origin); }

  if (!isRecord(input) ||
      input.protocol !== "GM_PLAYER_TURN_V1" ||
      input.schema_version !== 1 ||
      Object.keys(input).some(k => !["protocol", "schema_version", "room_code", "invite_key", "user_message"].includes(k))) {
    return fail(400, "invalid_player_turn_request", origin);
  }

  const roomCode = typeof input.room_code === "string" ? input.room_code.trim().toUpperCase() : "";
  const inviteKey = typeof input.invite_key === "string" ? input.invite_key.trim() : "";
  const userMessage = typeof input.user_message === "string" ? input.user_message.trim() : "";
  if (!/^[A-Z0-9][A-Z0-9_-]{2,31}$/.test(roomCode) ||
      inviteKey.length < 6 || inviteKey.length > 512 ||
      !userMessage || userMessage.length > 1800) {
    return fail(400, "invalid_player_turn_fields", origin);
  }

  const supabaseUrl = (Deno.env.get("SUPABASE_URL") ?? "").replace(/\/+$/, "");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? Deno.env.get("SUPABASE_PUBLISHABLE_KEY") ?? "";
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  const allowlist = new Set((Deno.env.get("GM_NARRATOR_TEST_USER_IDS") ?? "")
    .split(",").map(x => x.trim().toLowerCase()).filter(Boolean));
  if (!supabaseUrl || !anonKey || !serviceKey || !allowlist.size) {
    return fail(503, "player_bridge_not_configured", origin);
  }

  // Verify the actual, non-anonymous Supabase user behind the JWT.
  const auth = await fetch(supabaseUrl + "/auth/v1/user", {
    headers: { authorization: authHeader, apikey: anonKey, accept: "application/json" },
    cache: "no-store",
    redirect: "error",
  });
  let authUser: unknown = null;
  try { authUser = await auth.json(); } catch { authUser = null; }
  if (!auth.ok || !isRecord(authUser) || typeof authUser.id !== "string") {
    return fail(401, "invalid_user_session", origin);
  }
  if (authUser.is_anonymous !== false) return fail(403, "anonymous_user_blocked", origin);
  const userId = authUser.id.toLowerCase();
  if (!UUID_RE.test(userId) || !allowlist.has(userId)) return fail(403, "user_not_allowed", origin);

  const now = Date.now();
  for (const [id, entry] of recent) if (now - entry.started >= 60_000) recent.delete(id);
  const limit = recent.get(userId) ?? { started: now, count: 0 };
  if (limit.count >= 4) return fail(429, "player_turn_rate_limited", origin);
  limit.count++;
  recent.set(userId, limit);

  // Service-only RPC verifies the auth user is bound to this room and returns
  // the GM key to this server function only. It is never sent to the browser.
  const roomAuth = await postJson(
    supabaseUrl + "/rest/v1/rpc/s02_player_room_auth_v1",
    serviceKey,
    "Bearer " + serviceKey,
    { p_room_code: roomCode, p_invite_key: inviteKey, p_user_id: userId },
  );
  if (roomAuth.status !== 200 || !isRecord(roomAuth.data) ||
      roomAuth.data.room_code !== roomCode ||
      typeof roomAuth.data.gm_key !== "string" ||
      typeof roomAuth.data.member_id !== "string") {
    return fail(403, "player_room_membership_required", origin);
  }

  // Persist the player action through the existing server-owned room function.
  const action = await postJson(
    supabaseUrl + "/rest/v1/rpc/dnd_submit_action",
    serviceKey,
    "Bearer " + serviceKey,
    {
      p_room_code: roomCode,
      p_invite_key: inviteKey,
      p_member_id: roomAuth.data.member_id,
      p_content: userMessage,
    },
  );
  if (action.status !== 200 || !isRecord(action.data) || action.data.ok !== true) {
    return fail(502, "player_action_not_saved", origin);
  }

  // The GM key crosses only this server-to-server boundary.
  const gmTurn = await postJson(
    supabaseUrl + "/functions/v1/gm-orchestrator",
    anonKey,
    authHeader,
    {
      protocol: "GM_ORCHESTRATOR_V1",
      schema_version: 1,
      room_code: roomCode,
      gm_key: roomAuth.data.gm_key,
      user_message: userMessage,
      npc_ids: [],
      budget_chars: 8500,
    },
  );
  if (gmTurn.status !== 200 || !isRecord(gmTurn.data) || gmTurn.data.ok !== true) {
    const errorCode = isRecord(gmTurn.data) && isRecord(gmTurn.data.error) &&
      typeof gmTurn.data.error.code === "string" ? gmTurn.data.error.code : "gm_orchestrator_failed";
    return json(502, { protocol: "GM_PLAYER_TURN_V1", ok: false, action_saved: true, error: { code: errorCode } }, origin);
  }
  if (!isRecord(gmTurn.data.write_result) || gmTurn.data.write_result.ok !== true ||
      typeof gmTurn.data.text !== "string" || !gmTurn.data.text.trim()) {
    const writeCode = isRecord(gmTurn.data.write_result) && typeof gmTurn.data.write_result.code === "string"
      ? gmTurn.data.write_result.code : "gm_write_not_confirmed";
    return json(502, { protocol: "GM_PLAYER_TURN_V1", ok: false, action_saved: true, error: { code: writeCode } }, origin);
  }

  // V4 commits canonical story memory/receipts. The existing S-02 table UI
  // reads the GM narrative from dnd_messages, so publish it through the
  // established GM-key RPC after the V4 write is confirmed.
  const narrative = typeof gmTurn.data.write_result.narrative === "string"
    ? gmTurn.data.write_result.narrative
    : gmTurn.data.text;
  const published = await postJson(
    supabaseUrl + "/rest/v1/rpc/dnd_publish_gm_reply_v2",
    serviceKey,
    "Bearer " + serviceKey,
    {
      p_room_code: roomCode,
      p_gm_key: roomAuth.data.gm_key,
      p_reply: narrative,
      p_world_state: null,
      p_character_updates: [],
    },
  );
  if (published.status !== 200 || !isRecord(published.data) || published.data.ok !== true) {
    return json(502, {
      protocol: "GM_PLAYER_TURN_V1",
      ok: false,
      action_saved: true,
      v4_write_saved: true,
      error: { code: "gm_narrative_publish_failed" },
    }, origin);
  }

  return json(200, {
    protocol: "GM_PLAYER_TURN_V1",
    ok: true,
    text: narrative,
    model: typeof gmTurn.data.model === "string" ? gmTurn.data.model : null,
    tool_trace: Array.isArray(gmTurn.data.tool_trace) ? gmTurn.data.tool_trace : [],
    usage: isRecord(gmTurn.data.usage) ? gmTurn.data.usage : null,
    write_result: {
      ok: true,
      mechanical_status: gmTurn.data.write_result.mechanical_status ?? null,
      published_to_room: true,
      next_turn_no: published.data.next_turn_no ?? null,
    },
  }, origin);
});
