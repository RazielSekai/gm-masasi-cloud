import test from "node:test";
import assert from "node:assert/strict";
import { createHandler } from "./handler.ts";

const id = "12345678-1234-1234-1234-123456789abc";
const fakeKey = "TEST_ONLY_PROVIDER_CREDENTIAL";
const jwt = "Bearer aaa.bbb.ccc";
const response = (value, status = 200) => new Response(JSON.stringify(value), { status });
const good = () => response({
  candidates: [{ content: { parts: [{ text: "GEMINI_OK" }] } }],
  usageMetadata: { promptTokenCount: 10, candidatesTokenCount: 2, totalTokenCount: 12 },
});
function setup({ auth, provider, env = {}, timeoutMs = 100, now } = {}) {
  const calls = [];
  const handler = createHandler({
    env: k => ({
      SUPABASE_URL: "https://test.supabase.co", SUPABASE_ANON_KEY: "TEST_ANON",
      GM_NARRATOR_TEST_USER_IDS: id, GM_NARRATOR_ALLOWED_ORIGINS: "https://example.test",
      ...env,
    })[k],
    geminiKey: () => fakeKey, timeoutMs, now,
    fetch: async (url, init) => {
      calls.push({ url, init });
      return String(url).includes("/auth/v1/user")
        ? (auth ? auth(init) : response({ id, is_anonymous: false }))
        : (provider ? provider(init) : good());
    },
  });
  return { handler, calls };
}
function request({ body = "{}", token = jwt, origin, method = "POST", headers = {} } = {}) {
  return new Request("https://test.supabase.co/functions/v1/gm-narrator", {
    method, headers: { "content-type": "application/json", ...(token ? { authorization: token } : {}),
      ...(origin ? { origin } : {}), ...headers },
    ...(method === "POST" ? { body } : {}),
  });
}
test("fixed prompt, secret only in provider header, sanitized success", async () => {
  const { handler, calls } = setup();
  const res = await handler(request({ origin: "https://example.test" }));
  const body = await res.json();
  assert.deepEqual(body, { ok: true, provider: "gemini", model: "gemini-4-hydrogen", text: "GEMINI_OK",
    usage: { promptTokenCount: 10, candidatesTokenCount: 2, totalTokenCount: 12 } });
  assert.equal(res.headers.get("access-control-allow-origin"), "https://example.test");
  assert.equal(calls.length, 2);
  assert.equal(calls[1].init.headers["x-goog-api-key"], fakeKey);
  assert.equal(JSON.stringify(calls[1].init.body).includes(fakeKey), false);
  assert.equal(calls[1].url.includes(fakeKey), false);
  assert.equal(JSON.stringify(body).includes(fakeKey), false);
  assert.equal(JSON.parse(calls[1].init.body).generationConfig.maxOutputTokens, 1024);
});
test("Supabase JS CORS preflight allows required client headers without wildcard origin", async () => {
  const { handler, calls } = setup();
  const res = await handler(request({
    method: "OPTIONS",
    origin: "https://example.test",
    headers: {
      "access-control-request-method": "POST",
      "access-control-request-headers": "authorization, apikey, content-type, x-client-info",
    },
  }));
  assert.equal(res.status, 204);
  assert.equal(res.headers.get("access-control-allow-origin"), "https://example.test");
  assert.notEqual(res.headers.get("access-control-allow-origin"), "*");
  assert.equal(res.headers.get("access-control-allow-methods"), "POST, OPTIONS");
  const allowed = new Set((res.headers.get("access-control-allow-headers") ?? "")
    .split(",").map(x => x.trim().toLowerCase()));
  for (const header of ["authorization", "apikey", "content-type", "x-client-info",
    "x-retry-count", "traceparent", "tracestate", "baggage"]) {
    assert.ok(allowed.has(header), `missing allowed CORS header: ${header}`);
  }
  assert.equal(calls.length, 0);
});
test("rejects missing auth, anonymous, unlisted and invalid JWT", async () => {
  let s = setup();
  assert.equal((await s.handler(request({ token: "" }))).status, 401);
  assert.equal(s.calls.length, 0);
  for (const auth of [() => response({ id, is_anonymous: true }),
    () => response({ id: "other", is_anonymous: false }), () => response({}, 401)]) {
    s = setup({ auth });
    assert.ok([401, 403].includes((await s.handler(request())).status));
    assert.equal(s.calls.length, 1);
  }
});
test("rejects origin, payload injection, oversize and missing configuration", async () => {
  const { handler, calls } = setup();
  assert.equal((await handler(request({ origin: "https://evil.test" }))).status, 403);
  assert.equal((await handler(request({ body: '{"prompt":"override"}' }))).status, 400);
  assert.equal((await handler(request({ body: "x".repeat(1025) }))).status, 413);
  assert.equal((await handler(request({ body: "{" }))).status, 400);
  assert.equal(calls.length, 0);
  assert.equal((await setup({ env: { GM_NARRATOR_TEST_USER_IDS: "" } }).handler(request())).status, 503);
});
for (const [status, expected] of [[401, 502], [403, 502], [429, 429], [500, 502], [503, 502]]) {
  test("provider " + status + " does not expose error body", async () => {
    const { handler } = setup({ provider: () => response({ error: fakeKey }, status) });
    const res = await handler(request());
    assert.equal(res.status, expected);
    assert.equal((await res.text()).includes(fakeKey), false);
  });
}
test("invalid JSON and unexpected output cannot leak provider data", async () => {
  for (const provider of [() => new Response("{bad"), () => response({
    candidates: [{ content: { parts: [{ text: fakeKey }] } }],
  })]) {
    const res = await setup({ provider }).handler(request());
    assert.equal(res.status, 502);
    assert.equal((await res.text()).includes(fakeKey), false);
  }
});
test("provider timeout", async () => {
  const provider = init => new Promise((_, reject) => {
    init.signal.addEventListener("abort", () => reject(new Error(fakeKey)), { once: true });
  });
  const res = await setup({ provider, timeoutMs: 10 }).handler(request());
  assert.equal(res.status, 504);
  assert.equal((await res.text()).includes(fakeKey), false);
});
test("per-instance rate limit and reset", async () => {
  let time = 0;
  const { handler } = setup({ now: () => time });
  for (let i = 0; i < 5; i++) assert.equal((await handler(request())).status, 200);
  assert.equal((await handler(request())).status, 429);
  time = 60_000;
  assert.equal((await handler(request())).status, 200);
});
