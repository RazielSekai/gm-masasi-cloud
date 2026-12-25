# GM Narrator Gemini smoke adapter

This version accepts only an empty JSON object. It sends a fixed connection-test
prompt to Gemini. No campaign data, character data or GM memory is accepted.
The default is `gemini-4-hydrogen` (GA). It supports the GenerateContent API,
function calling, and structured output. Google lists free-tier input and output
pricing for this model. The previous `gemini-3.6-flash` model is blocked for new
and inactive projects as of November 19, 2026, and is scheduled for shutdown on
January 28, 2027, so it is not used as the default.

Model documentation:
https://ai.google.dev/gemini-api/docs/models/gemini-4-hydrogen

Pricing and free-tier details:
https://ai.google.dev/gemini-api/docs/pricing#gemini-4-hydrogen

## Local tests

With Node 24 or newer, run from the repository root

```sh
node --experimental-strip-types --test supabase/functions/gm-narrator/handler.test.mjs
deno check supabase/functions/gm-narrator/index.ts
```

These tests use a fake provider and fake Auth endpoint. They do not establish a
real Gemini connection.

## Deployment and manual smoke test

Deployment is a separate, explicitly authorized operation. No deployment or
database migration is performed by this change.

1. Keep `GEMINI_API_KEY` in Supabase Edge Function Secrets. Never copy it into
   source, client code, command output or a request.
2. Configure `GM_NARRATOR_TEST_USER_IDS` in Edge Function Secrets with the
   comma-separated UUIDs of approved, non-anonymous Supabase Auth users.
   Without this allowlist all calls are denied. `GEMINI_MODEL` may optionally
   override the default model. `GM_NARRATOR_ALLOWED_ORIGINS` may contain exact
   comma-separated browser origins. The default allows no browser origins.
3. After approval, use the Supabase CLI from the repository root

   ```sh
   supabase functions deploy gm-narrator --project-ref YOUR_PROJECT_REF
   ```

   Keep JWT verification enabled. Use a project compatible with the gateway's
   JWT verification; do not disable it to work around an authentication error.
4. Obtain an access token from an approved, signed-in, non-anonymous Auth
   session. Set `SUPABASE_ACCESS_TOKEN_USER` and `SUPABASE_PUBLISHABLE_KEY`
   in the local shell securely. The former is the **user session access token**,
   not a Supabase management token. Then invoke once, replacing the project ref

   ```powershell
   $headers = @{
     Authorization = "Bearer $env:SUPABASE_ACCESS_TOKEN_USER"
     apikey = $env:SUPABASE_PUBLISHABLE_KEY
   }
   Invoke-RestMethod -Method Post -Uri "https://YOUR_PROJECT_REF.supabase.co/functions/v1/gm-narrator" -Headers $headers -ContentType "application/json" -Body '{}'
   ```

   Expect `ok: true`, `provider: gemini`, the selected model, `text: GEMINI_OK`
   and numeric usage fields when supplied. The call may incur provider charges.
   Clear the user token from the shell after testing.

## Security boundaries

The gateway verifies JWTs and the handler additionally verifies the user with
Supabase Auth and requires an explicit non-anonymous user allowlist. It accepts
only POST with an empty JSON object, limits input to 1024 bytes and output to
1024 tokens, and uses 12-second upstream timeouts. No provider error bodies or
request bodies are logged or returned. The Gemini credential is sent only in
the `x-goog-api-key` header. Redirects are refused.

The five-per-minute limit is per running instance and is not a durable global
quota. Configure a gateway-level distributed rate limit and provider budget
before broader use. This endpoint is a smoke test only.
