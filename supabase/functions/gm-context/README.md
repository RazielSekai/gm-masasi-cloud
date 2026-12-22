# GM Context Gateway + Tool Router V1

**Protocol:** `GM_CONTEXT_V1`  
**Status:** Draft implementation; no Edge Function deployment and no database migration applied.  
**Scope:** Authenticated, GM-key protected, read-only context retrieval and bounded tool routing.

## What it does

`POST /functions/v1/gm-context` always reads the current authoritative GM memory through `dnd_get_gm_memory_v1`. It then optionally routes a bounded set of read-only context tools, assembles a deterministic context bundle, and returns a source manifest, omissions, warnings, timing, character counts, and a candidate cache key.

The router executes tools sequentially, with a maximum of six calls per request including the mandatory GM-memory read. A caller may supply up to five `tool_calls`; otherwise the gateway derives a small plan from the request query and explicit `in_scene` NPC flags in active GM memory. NPC selection does not treat a name mention or co-presence as proof that an NPC knows a fact.

The function does **not** invoke Gemini or another language model. It receives caller-supplied function calls or derives a deterministic read plan. This keeps the context layer independent from provider choice and API cost. A future response gateway can consume this registry without giving the model unrestricted RPC access.

## Security model

1. `supabase/config.toml` keeps `verify_jwt = true` for `gm-context`.
2. The handler verifies the bearer session through Supabase Auth and requires `is_anonymous === false`; missing/unknown anonymous status is rejected.
3. Each database RPC uses the caller's JWT with the project's anon/publishable key. No `service_role` or secret key is used.
4. Room access requires both a valid signed-in user session and the room's `gm_key`. The GM key is accepted only in the request and RPC body; it is never returned or logged.
5. Browser origins must exactly match `GM_CONTEXT_ALLOWED_ORIGINS` (comma-separated). Calls without an `Origin` header are supported for trusted server-side clients but still require both credentials.
6. Request size is capped at 24 KiB while streaming the body (not after buffering it); search query at 1000 characters; NPC ids at eight; tools at six including the mandatory memory read; per-tool timeouts and an overall request deadline are enforced.
7. The in-memory rate limiter is worker-local (10 requests/user/minute), not a distributed limit. A shared rate-limit backend is required before production-scale exposure.

## Memory projection boundary

The Gateway fails closed when building model context. Only canonical campaign state (`campaign`, `scene`, `game_time_seconds`, `travel_days_elapsed`, combat clock/checkpoint metadata, and `combat` when requested) plus the explicitly supported NPC/quest/clue/decision/open-thread collections are projected. `character_facts`, personal-character fields, inventory/currency fields, and unknown root-level memory extensions are excluded and reported in the manifest; unknown fields are never copied through as `other_state`. Treat an incomplete manifest as a hard context warning, not as permission to infer omitted data.

## Registered tools

| Public tool | Database RPC | Status |
|---|---|---|
| `get_npc_context_readonly` | `dnd_get_narrative_context_read_v1` | New additive migration; not applied yet |
| `search_memory_archive` | `dnd_search_gm_memory_archive_v1` | Existing function body inspected; read-only SELECT path |
| `search_story_archive` | `dnd_search_gm_story_archive_v1` | Existing function body inspected; read-only SELECT path |
| Mandatory internal read | `dnd_get_gm_memory_v1` | Existing read-only GM-key protected function |

The new `dnd_get_narrative_context_read_v1` is deliberately `STABLE`. It reads `narrative_session_state`, `narrative_npc_memory`, `narrative_relationships`, Atlas NPC profiles and `gm_memory.npcs`. It does not insert a missing session row and does not update `active_scene_npc_ids`, `active_scene_fact_refs`, `updated_at`, or any other table.

### Explicitly excluded RPCs

- `dnd_get_narrative_context_v1` is **not** in the registry. Its current live definition performs an `INSERT ... ON CONFLICT DO UPDATE` to `narrative_session_state` during the context read.
- `dnd_get_gm_inventory_delta_v4` is **not** in the registry. Its current live definition creates an inventory batch, locks/initializes a cursor, and supersedes pending batches. Calling it merely to “read” inventory is state-changing.
- V4 apply/retry, currency, inventory acknowledgement, character save, NPC agenda update, memory shadow write, dice and roll-permit RPCs are excluded.

Inventory is reported as unavailable when explicitly requested. A future inventory reader must be a separate read-only snapshot RPC and must not consume or supersede V4 event batches.

## Request

See `GM_CONTEXT_V1.schema.json`. Example (use real credentials only in a secure caller; never commit them):

```json
{
  "protocol": "GM_CONTEXT_V1",
  "schema_version": 1,
  "room_code": "ROOMCODE",
  "gm_key": "<room GM key>",
  "query": "copper token caravan master",
  "npc_ids": ["npc:caravan-master"],
  "targets": ["scene", "npc", "quests", "clues", "past_events", "combat"],
  "budget_chars": 8500
}
```

When `npc_ids` is omitted, the gateway only auto-selects NPCs explicitly marked `in_scene`, `is_present`, `present`, or `scene_presence=present` in the active GM-memory record. It does not infer presence from a mention. The caller may request exact room NPC IDs explicitly.

When `tool_calls` is omitted, the automatic plan is scoped to the requested targets:
- NPC context for requested or explicitly present NPC IDs when `npc` or `relationships` is selected;
- structured memory archive search when the query has at least three characters and `past_events`, `quests`, or `clues` is selected;
- story/journal search when the query has at least three characters and `past_events` is selected.

When `tool_calls` is supplied, it replaces the optional automatic plan. The mandatory GM-memory read still occurs first. The registry rejects all unknown tools and extra arguments.

## Response and budgeting

If the serialized bundle fits `budget_chars` (default 8500, maximum 9000), it is returned as `bundle`. Otherwise, the exact JSON serialization is split into `bundle_parts[]`; concatenating their `content` in index order and parsing the joined text reconstructs the whole bundle. No fact is silently truncated to satisfy the character budget.

`manifest.included` and `manifest.excluded` describe source selection. `manifest.complete` is false when an expected source is unavailable, a candidate cap excluded records, the active memory exceeds its 12,000-character server budget, or a requested field is intentionally unavailable. `estimated_tokens` is only a rough `characters / 4` estimate, not a tokenizer result.

`cache.mode` is `candidate_only`: a deterministic SHA-256 key is returned for future caching analysis, but no context is cached. Search archives and journal rows can change independently of GM-memory revision, so persistent caching is withheld until all source revision signals are available.

The bundle preserves `gm_memory.combat` as the only combat-state authority. `game_time_seconds` remains the authoritative game-time counter; `travel_days_elapsed` is context metadata and must not be added a second time. The gateway does not compute mechanics or mutate the V4 protocol.

## Environment

- `SUPABASE_URL`
- `SUPABASE_ANON_KEY` (or `SUPABASE_PUBLISHABLE_KEY`)
- `GM_CONTEXT_ALLOWED_ORIGINS` (comma-separated exact origins for browser access)

No Gemini API key is required. No service-role key is read.

## Local tests

```bash
node --experimental-strip-types --test supabase/functions/gm-context/handler.test.mjs
```

The workflow also runs `deno check` and applies the read-only migration to an ephemeral PostgreSQL 17 test database, then runs `tests/readonly_context_acceptance.sql`.

## Deployment boundary

This branch only prepares code, a draft migration, tests and documentation. It does not deploy the Edge Function, apply the migration, touch live room data, or change S-02/V4/combat/inventory logic. The migration must be reviewed and tested before any separate deployment decision.
