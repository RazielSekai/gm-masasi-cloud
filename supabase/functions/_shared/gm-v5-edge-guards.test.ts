import {
  createHandler as createRuntimeHandler,
} from "../../supabase/functions/gm-v5-runtime/handler.ts";
import {
  createHandler as createCombatOwnerHandler,
} from "../../supabase/functions/gm-v5-combat-owner/handler.ts";

function base64Url(value: string): string {
  return btoa(value).replace(/=/g, "").replace(/\+/g, "-").replace(/\//g, "_");
}

function jwt(payload: Record<string, unknown>): string {
  return "header." + base64Url(JSON.stringify(payload)) + ".signature";
}

Deno.test("Runtime V5 flag defaults closed and never invokes a V4 fallback", async () => {
  let fetchCount = 0;
  const handler = createRuntimeHandler({
    env: () => undefined,
    fetch: async () => {
      fetchCount += 1;
      throw new Error("unexpected fetch");
    },
  });
  const response = await handler(new Request("https://edge.invalid", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({
      protocol: "GM_GAME_COMMAND_V1",
      request_id: "10000000-0000-4000-8000-000000000001",
      operation_id: "20000000-0000-4000-8000-000000000001",
      action: "execute",
    }),
  }));
  const body = await response.json();
  if (response.status !== 403 || body.error_code !== "V5_FEATURE_DISABLED" || fetchCount !== 0) {
    throw new Error("V5 disabled did not fail closed without fallback");
  }
});

Deno.test("Combat Owner rejects non-service JWTs before database access", async () => {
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
  if (response.status !== 401 || body.error_code !== "SERVICE_ROLE_REQUIRED" || fetchCount !== 0) {
    throw new Error("Combat Owner accepted a non-service JWT");
  }
});

Deno.test("Combat Owner V5 flag defaults closed even for service role", async () => {
  let fetchCount = 0;
  const handler = createCombatOwnerHandler({
    env: () => undefined,
    fetch: async () => {
      fetchCount += 1;
      throw new Error("unexpected fetch");
    },
  });
  const response = await handler(new Request("https://edge.invalid", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      Authorization: "Bearer " + jwt({ role: "service_role", exp: 4_000_000_000 }),
    },
    body: "{}",
  }));
  const body = await response.json();
  if (response.status !== 403 || body.error_code !== "V5_FEATURE_DISABLED" || fetchCount !== 0) {
    throw new Error("Combat Owner V5 flag did not default closed");
  }
});
