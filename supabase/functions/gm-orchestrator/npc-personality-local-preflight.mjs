import { createHandler } from "./handler.ts";

const get = (name) => {
  const value = Deno.env.get(name);
  if (!value) throw new Error("missing_local_test_env_" + name);
  return value;
};

const supabaseUrl = get("GM_LOCAL_SUPABASE_URL").replace(/\/+$/, "");
const anonKey = get("GM_LOCAL_ANON_KEY");
const authHeader = get("GM_LOCAL_AUTH_HEADER");
const userId = get("GM_LOCAL_USER_ID");
const gmKey = get("GM_LOCAL_GM_KEY");

const origin = new URL(supabaseUrl).origin;
if (!["127.0.0.1", "localhost", "::1"].includes(new URL(origin).hostname)) {
  throw new Error("non_local_supabase_url_blocked");
}

const replies = [
  {
    status: "completed",
    steps: [{
      type: "model_output",
      status: "done",
      content: [{ type: "text", text: "Yerel okuma provası tamamlandı." }]
    }],
    usage: {}
  },
  {
    status: "completed",
    steps: [{
      type: "model_output",
      status: "done",
      content: [{ type: "text", text: "Yerel okuma provası tamamlandı." }]
    }],
    usage: {}
  }
];

let mockedGoogleCalls = 0;
let localRequests = 0;
let gatewayStatus = null;
let gatewayKeys = [];

const env = {
  SUPABASE_URL: supabaseUrl,
  SUPABASE_ANON_KEY: anonKey,
  GEMINI_API_KEY: "LOCAL_MOCK_ONLY",
  GEMINI_MODEL: "gemini-3.1-flash-lite",
  GM_NARRATOR_TEST_USER_IDS: userId,
  GM_V4_WRITE_ENABLED: "false",
  GM_CONTEXT_ALLOWED_ORIGINS: ""
};

const handler = createHandler({
  env: (name) => env[name],
  fetch: async (input, init = {}) => {
    const url = new URL(String(input));

    if (url.hostname === "generativelanguage.googleapis.com") {
      if (url.pathname !== "/v1beta/interactions") {
        throw new Error("unexpected_google_endpoint_blocked");
      }
      mockedGoogleCalls++;
      const next = replies.shift();
      if (!next) throw new Error("unexpected_extra_mock_interaction");
      return new Response(JSON.stringify(next), {
        status: 200,
        headers: { "content-type": "application/json" }
      });
    }

    if (url.origin !== origin) {
      throw new Error("external_network_request_blocked");
    }

    localRequests++;
    const result = await fetch(input, init);

    if (url.pathname.endsWith("/functions/v1/gm-context")) {
      gatewayStatus = result.status;
      const data = await result.clone().json().catch(() => ({}));
      gatewayKeys = Object.keys(data);
    }

    return result;
  }
});

const request = new Request("http://local-test/gm-orchestrator", {
  method: "POST",
  headers: {
    "content-type": "application/json",
    authorization: authHeader
  },
  body: JSON.stringify({
    protocol: "GM_ORCHESTRATOR_V1",
    schema_version: 1,
    room_code: "GME2E01",
    gm_key: gmKey,
    user_message: "Mevcut sahne bağlamını yalnızca oku. Hiçbir oyun kaydını değiştirme.",
    npc_ids: [],
    budget_chars: 8500
  })
});

const response = await handler(request);
const body = await response.json();

console.log(JSON.stringify({
  http_status: response.status,
  handler_ok: body.ok === true,
  error_code: body.error?.code ?? null,
  gateway_http_status: gatewayStatus,
  gateway_response_fields: gatewayKeys,
  local_supabase_requests: localRequests,
  mocked_google_calls: mockedGoogleCalls,
  writing_enabled: false
}, null, 2));

if (response.status !== 200 || body.ok !== true || gatewayStatus !== 200) {
  throw new Error("local_read_preflight_failed");
}
