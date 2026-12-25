# GM Context Gateway + Tool Router V1

**Protocol:** GM_CONTEXT_V1  
**Status:** Deployed as v5 to the isolated `gm-masasi-gemini-test` project for playtest only; not deployed to the primary game project.  
**Scope:** Authenticated, GM-key protected, read-only context retrieval and bounded tool routing.

## What it does

POST /functions/v1/gm-context reads authoritative GM memory through dnd_get_gm_memory_v1. It then optionally routes bounded read-only context tools, assembles a deterministic context bundle, and returns a source manifest, omissions, warnings, timing, character counts and a candidate cache key.

The router executes tools sequentially, with a maximum of six calls per request including the mandatory GM-memory read. NPC selection is limited to exact room NPC IDs explicitly provided or records marked present in active GM memory. A name mention or co-presence is not proof that an NPC knows a fact.

The function does **not** invoke Gemini. It receives validated calls from the server-side orchestrator or derives a deterministic read plan. The orchestrator is the only provider-facing component.

## Security model

1. verify_jwt = true remains enabled for both Edge Functions.
2. The handler verifies the bearer session through Supabase Auth and requires is_anonymous === false; missing/unknown anonymous status is rejected.
3. Each database RPC uses the caller's JWT with the project's anon/publishable key. No service_role or secret key is used.
4. Room access requires a valid signed-in user session and the room's gm_key. The GM key is accepted only in the orchestrator/Gateway request and RPC body; it is never returned or logged.
5. Browser origins must exactly match GM_CONTEXT_ALLOWED_ORIGINS; the isolated playtest deployment additionally admits only `http://127.0.0.1:8000`.
6. Request size is capped at 24 KiB while streaming; search query at 1000 characters; NPC ids at eight; tools at six including mandatory memory read; per-tool timeouts and overall deadline are enforced.
7. The in-memory rate limiter is worker-local (10 requests/user/minute), not a distributed limit. A shared rate-limit backend is required before production-scale exposure.

## Memory projection boundary

Only canonical campaign state (campaign, scene, game_time_seconds, travel_days_elapsed, combat clock/checkpoint metadata, and combat when requested) plus supported NPC/quest/clue/decision/open-thread collections are projected. character_facts, personal-character fields, inventory/currency and unknown root-level extensions are excluded. Unknown fields are never copied through as other_state.

## Database migrations

The new blank Free test project uses two migrations in this exact order:

1. 20261222190000_gm_gemini_test_readonly_bootstrap.sql: test-only minimal schema, synthetic-context tables, and read-only RPCs needed for context retrieval.
2. 20261222200000_gm_context_readonly_v1.sql: additive read-only narrative NPC context RPC.

**This is not the full GM Masası schema.** The bootstrap is deliberately scoped to the isolated Gemini E2E test project. Its dnd_get_gm_memory_v1 is a test-only compatibility implementation of the A16.35 GM-memory read contract, not a replacement for or a claim about the exact live S-01 SQL function. It must never be applied to the live project. It does not install V4 write RPCs, dice/combat/spell/inventory/currency/character-save actions, or transfer any existing campaign/player data.

## Registered tools

| Public tool | Database RPC | Provisioning |
|---|---|---|
| get_npc_context_readonly | dnd_get_narrative_context_read_v1 | Second test migration |
| search_memory_archive | dnd_search_gm_memory_archive_v1 | Test bootstrap |
| search_story_archive | dnd_search_gm_story_archive_v1 | Test bootstrap |
| Mandatory internal read | dnd_get_gm_memory_v1 | Test bootstrap |

The new dnd_get_narrative_context_read_v1 is deliberately STABLE. It reads narrative_session_state, narrative_npc_memory, narrative_relationships, Atlas NPC profiles and gm_memory.npcs. It does not insert a missing session row or update active scene IDs, fact refs, timestamps or any other table.

## Explicitly excluded RPCs

- dnd_get_narrative_context_v1 is not in the registry because its existing implementation mutates session state during reads.
- dnd_get_gm_inventory_delta_v4 is not in the registry because it creates/advances an inventory batch/cursor.
- V4 apply/retry, currency, inventory acknowledgement, character save, NPC agenda update, memory shadow writes, dice and roll-permit RPCs are excluded.

Inventory is reported unavailable when requested. A future inventory reader must be a separate read-only snapshot RPC and must not consume or supersede V4 event batches.

## Response and budgeting

Default bundle budget is 8500 characters, maximum 9000. If the bundle exceeds the budget, it is split into exact JSON parts; concatenating parts in order reconstructs the same JSON. No fact is silently truncated.

The manifest reports included/excluded sources and warnings. It is incomplete when a required source is missing, a candidate cap excluded records, the active memory exceeds its 12,000-character server budget, or an explicitly requested field is unavailable.

cache.mode is candidate_only: a deterministic SHA-256 key is returned, but no context is cached until all source revision signals are available.

## CI

GitHub Actions runs:

- Node handler tests
- Deno type-check
- Ephemeral PostgreSQL 17 acceptance from an empty database: create roles, apply test bootstrap, apply read-only NPC migration, insert only synthetic fixtures, and verify GM-key rejection, per-room isolation, authenticated-only execution, RLS/direct-table grants and no persistent write side-effects.

CI Postgres is an ephemeral GitHub Actions service, not the user's connected Supabase test project. Passing CI does not mean the test project has been migrated or either Edge Function has been deployed.

## Deployment boundary

The playtest deployment is limited to the isolated `gm-masasi-gemini-test` project. No migrations were applied in this turn. The primary game project and its live room data were not changed.
