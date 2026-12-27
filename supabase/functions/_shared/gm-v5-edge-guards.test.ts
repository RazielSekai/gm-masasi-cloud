import {
  createHandler as createRuntimeHandler,
} from "../gm-v5-runtime/handler.ts";
import {
  createHandler as createCombatOwnerHandler,
} from "../gm-v5-combat-owner/handler.ts";

function base64Url(value: string): string {
  return btoa(value).replace(/=/g, "").replace(/\+/g, "-").replace(/\//g, "_");
}

function jwt(payload: Record<string, unknown>): string {
  return "header." + base64Url(JSON.stringify(payload)) + ".signature";
}

Deno.test("Runtime V5 is enabled by default but remains explicitly disableable", async () => {
  let fetchCount = 0;
  const handler = createRuntimeHandler({
    env: (name) => name === "GM_V5_CORE_01A_ENABLED" ? "false" : undefined,
    fetch: async () => {
      fetchCount += 1;
      throw new Error("unexpected fetch");
    },
  });
  const disabled = await handler(new Request("https://edge.invalid", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({
      protocol: "GM_GAME_COMMAND_V1",
      request_id: "10000000-0000-4000-8000-000000000001",
      operation_id: "20000000-0000-4000-8000-000000000001",
      action: "execute",
    }),
  }));
  const disabledBody = await disabled.json();
  if (disabled.status !== 403 || disabledBody.error_code !== "V5_FEATURE_DISABLED" || fetchCount !== 0) {
    throw new Error("Explicit false did not disable V5 before network access");
  }

  const defaultHandler = createRuntimeHandler({
    env: () => undefined,
    fetch: async () => {
      fetchCount += 1;
      throw new Error("unexpected fetch");
    },
  });
  const defaultResponse = await defaultHandler(new Request("https://edge.invalid", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({
      protocol: "GM_GAME_COMMAND_V1",
      request_id: "10000000-0000-4000-8000-000000000001",
      operation_id: "20000000-0000-4000-8000-000000000001",
      action: "execute",
    }),
  }));
  const defaultBody = await defaultResponse.json();
  if (defaultResponse.status !== 503 || defaultBody.error_code !== "RUNTIME_CONFIGURATION_MISSING" || fetchCount !== 0) {
    throw new Error("Default-enabled V5 did not proceed to configuration validation");
  }
});

Deno.test("Combat Owner rejects non-service credentials before database access", async () => {
  let fetchCount = 0;
  const handler = createCombatOwnerHandler({
    env: () => "true",
    fetch: async () => {
      fetchCount += 1;
      throw new Error("unexpected fetch");
    },
  });
  const response = await handler(new Request("https://edge.invalid", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      Authorization: "Bearer " + jwt({ role: "authenticated", exp: 4_000_000_000 }),
    },
    body: "{}",
  }));
  const body = await response.json();
  if (response.status !== 401 || body.error_code !== "SERVICE_CREDENTIAL_REQUIRED" || fetchCount !== 0) {
    throw new Error("Combat Owner accepted a non-service JWT");
  }
});

Deno.test("Combat Owner is enabled by default and explicitly disableable for service role", async () => {
  let fetchCount = 0;
  const token = "Bearer " + jwt({ role: "service_role", exp: 4_000_000_000 });
  const disabled = createCombatOwnerHandler({
    env: (name) => name === "GM_V5_CORE_01A_ENABLED" ? "false" : undefined,
    fetch: async () => {
      fetchCount += 1;
      throw new Error("unexpected fetch");
    },
  });
  const disabledResponse = await disabled(new Request("https://edge.invalid", {
    method: "POST",
    headers: { "Content-Type": "application/json", Authorization: token },
    body: "{}",
  }));
  const disabledBody = await disabledResponse.json();
  if (disabledResponse.status !== 403 || disabledBody.error_code !== "V5_FEATURE_DISABLED" || fetchCount !== 0) {
    throw new Error("Explicit false did not disable Combat Owner");
  }

  const enabledByDefault = createCombatOwnerHandler({
    env: () => undefined,
    fetch: async () => {
      fetchCount += 1;
      throw new Error("unexpected fetch");
    },
  });
  const defaultResponse = await enabledByDefault(new Request("https://edge.invalid", {
    method: "POST",
    headers: { "Content-Type": "application/json", Authorization: token },
    body: "{}",
  }));
  const defaultBody = await defaultResponse.json();
  if (defaultResponse.status !== 503 || defaultBody.error_code !== "OWNER_CONFIGURATION_MISSING" || fetchCount !== 0) {
    throw new Error("Default-enabled Combat Owner did not proceed to configuration validation");
  }
});


Deno.test("Runtime responds to CORS preflight only for configured browser origins", async () => {
  const handler = createRuntimeHandler({
    env: (name) => name === "GM_V5_RUNTIME_ALLOWED_ORIGINS" ? "https://game.example" : undefined,
    fetch: async () => {
      throw new Error("OPTIONS must not call upstream services");
    },
  });

  const allowed = await handler(new Request("https://edge.invalid", {
    method: "OPTIONS",
    headers: { Origin: "https://game.example" },
  }));
  if (allowed.status !== 204 ||
      allowed.headers.get("Access-Control-Allow-Origin") !== "https://game.example" ||
      !allowed.headers.get("Access-Control-Allow-Headers")?.includes("authorization")) {
    throw new Error("configured browser origin did not receive CORS preflight");
  }

  const localFile = await handler(new Request("https://edge.invalid", {
    method: "OPTIONS",
    headers: { Origin: "null" },
  }));
  if (localFile.status !== 204 ||
      localFile.headers.get("Access-Control-Allow-Origin") !== "null") {
    throw new Error("local-file null origin did not receive its authenticated CORS allowance");
  }

  const denied = await handler(new Request("https://edge.invalid", {
    method: "OPTIONS",
    headers: { Origin: "https://attacker.example" },
  }));
  const deniedBody = await denied.json();
  if (denied.status !== 403 || deniedBody.error_code !== "ORIGIN_NOT_ALLOWED") {
    throw new Error("unconfigured browser origin was accepted");
  }
});
