import { createHandler } from "./handler.ts";

Deno.serve(createHandler({
  env: (name) => Deno.env.get(name),
  geminiKey: () => Deno.env.get("GEMINI_API_KEY"),
  fetch: globalThis.fetch,
}));
