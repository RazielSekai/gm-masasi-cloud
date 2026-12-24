# GM Orchestrator — Gemini Interactions API read-only tool loop V1

**Status:** Draft, not deployed. This is the first bidirectional orchestration slice; it is deliberately read-only.

## What it does

1. Requires a valid Supabase user JWT, a non-anonymous Auth user, and the existing GM test-user allowlist (GM_NARRATOR_TEST_USER_IDS).
2. Requires a room code + GM key in the server request. The key is sent only from this server function to gm-context; it is never added to Gemini input, tool declarations, logs, or responses.
3. Reads initial game context from the GM Context Gateway.
4. Sends the player's/GM's message, verified context and a bounded read-only function declaration set to Gemini through the Interactions API.
5. Executes only search_story_archive, search_memory_archive, get_npc_context and refresh_game_context through the Gateway. Unknown tools and extra arguments never become RPC calls.
6. Returns each tool result as an Interactions API function_result with the exact matching call_id and name.
7. Uses stateless Interactions mode (`store: false`): the server resubmits the full request/model/function-result history on each tool turn. The provider does not persist the interaction.
8. Runs the player-facing narration call with Anlatı Yönetmeni V1 as a system-level style policy. The policy shapes scene craft, pacing, dialogue, player agency and continuity; it does not mutate game state.
9. Continues until Gemini emits a final model_output, subject to a four-round/six-call cap.

Anlatı Yönetmeni V1 applies only to the player-facing narrator call. The private NPC planner keeps its separate, restricted instruction and JSON contract. Validated NPC behavior/voice cues remain the only NPC-private-planner output shown to the narrator.

No combat, dice, spell, inventory, currency, map, character-save or GM_UPDATE_V4 write tool is declared. The director explicitly forbids inventing mechanical outcomes or changing persistent narrative state (trust, romance, jealousy, tension, hooks, time or NPC knowledge). Those remain the responsibility of their existing engines and a separately validated write path.

## Environment

- SUPABASE_URL
- SUPABASE_ANON_KEY or SUPABASE_PUBLISHABLE_KEY
- GEMINI_API_KEY (server-side secret only)
- GEMINI_MODEL (optional; default `gemini-3.1-flash-lite`; override only when the API key/project is enabled for another available model)
- GM_NARRATOR_TEST_USER_IDS (comma-separated non-anonymous Auth user UUID allowlist)
- GM_CONTEXT_ALLOWED_ORIGINS (comma-separated exact browser origins)

Keep verify_jwt enabled. The S-02 UI's default anonymous session does not satisfy this function's non-anonymous-user policy; do not disable the check to work around it. A dedicated GM test identity or a reviewed Auth integration is required.

## Google API contract

The orchestrator uses `POST /v1beta/interactions`, function tools in the Interactions API shape, and matching `function_result.call_id` values. It retains all model-generated steps unchanged between turns. This follows Google's Interactions API tool loop rather than adapting the legacy GenerateContent `contents` role protocol.

## Local checks

```sh
node --experimental-strip-types --test supabase/functions/gm-orchestrator/handler.test.mjs
deno check supabase/functions/gm-orchestrator/index.ts
```

Provider HTTP errors are surfaced as status-specific codes (for example `gemini_provider_http_503`) without returning provider error bodies or credentials to the caller. Tests verify that Anlatı Yönetmeni V1 is present on every player-narrator round, absent from the private NPC planner, and cannot add write tools or receive private NPC fields. Tests use a fake Gemini Interactions endpoint, fake Auth and fake Gateway. They prove the orchestration contract only; they do not prove a real Gemini API call, narrative-quality improvement or live engine integration.

## Deployment boundary

No Edge Function deploy, migration, live room read/write, or secret change is made by this PR. Deploying this function alone is insufficient: gm-context and its required read-only migration must also be deployed/applied in an isolated test environment. The live linked Supabase project currently has no Edge Functions deployed.
