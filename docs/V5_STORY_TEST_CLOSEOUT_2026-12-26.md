# V5 Story Integration — Test Closeout Record

**Status:** AUTOMATED STORY TESTS CLOSED  
**Recorded:** 2026-12-26  
**Branch:** `feature/v5-full-integration-20261226`  
**Verified branch commit:** `3fd7b0b5352cea95dbfbdeb85dc2a010a98a5fc2`  
**Successful CI run:** [GM Masası V5 CORE-01A CI #51956195228](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51956195228)  
**CI result:** `completed / success`  
**Live Edge Function:** `gm-v5-runtime`, version `6`, `ACTIVE`, `verify_jwt=true`

## What was tested and closed

The following checks were run on the verified commit above and passed:

- **Automatic GM Runtime route — 6/6 new Deno tests:** authenticated GM roster authorization; rejection of anonymous sessions; rejection when a room/GM key cannot yield a valid roster; request/operation identity binding; rejection when the V4 write does not commit; rejection when the V4 receipt belongs to another operation.
- **V5 UI contract — 17/17 tests:** automatic GM turn calls `narrative.gm_turn` through `gm-v5-runtime`; the authenticated GM session JWT is used; stable request/operation identity is reused; the legacy direct Orchestrator call is absent; response receipt identity is checked; existing player-chat and Scene contracts remain valid.
- **GM Context, Orchestrator, NPC Personality, Narrative Director V1 contract and V4 adapter suites — 87/87 tests passed.**
- Deterministic Scene/Map regression tests passed.
- Runtime/Combat Owner/security guard suites and Deno type checks passed.
- PostgreSQL 17 disposable-database acceptance/regression steps passed, including the V4 baseline, NPC Personality, inventory-batch isolation, S-02 narrative bridge/idempotent chat, scene persistence, and CORE-01A acceptance checks.

The successful CI run is the evidence of closure. Earlier intermediate CI runs failed because of test assertion/regex mistakes introduced while adding the new UI contract; those were corrected. The successful run above is the final result and supersedes those intermediate failures.

## Live deployment verification

After CI passed, `gm-v5-runtime` was deployed to the main Supabase project as version 6. A read-back confirmed:

- Function status `ACTIVE` and JWT verification enabled.
- The live `handler.ts` content exactly matches the verified branch source.
- The deployed package contains the Runtime entry point and the canonical, attestation and narrative-bridge dependencies.

The two UI copies were checked and are byte-identical:
- `docs/s02/GM_Masasi_A16_35_1_V5_Test.html`
- `s02/GM_Masasi_A16_35_1_S02.html`

## Important limits — not part of this automated closeout

- Gemini provider behavior was mocked in CI. This closeout does **not** claim a real Gemini API request was exercised.
- A real browser session and real multiplayer/player acceptance test have **not** been performed.
- This record closes the automated story-integration and regression scope, not real-player acceptance.
- This work was committed to the feature branch. It does not mean the feature branch has been merged into `main`.

## Do not repeat these tests just because a new conversation starts

Treat CI run **#51956195228** on commit **`3fd7b0b5352cea95dbfbdeb85dc2a010a98a5fc2`** as the completed baseline for the story-integration test scope.

In a later conversation:
1. Read this closeout record and check the current branch/commit before proposing or running tests.
2. **Do not rerun the same story test suites solely because the conversation changed, context was reset, or the user asks for the current status.** Report this closeout and link to its CI evidence instead.
3. Reopen/re-run only the relevant tests when story Runtime/UI/Orchestrator/Context/NPC/NE V2/V4 code or contracts change after the verified commit, a new CI run fails, a defect/regression is reported, or the user explicitly asks for a fresh verification.
4. A new test run must target the changed scope and add evidence; do not blindly repeat the entire completed test package.
5. Keep real Gemini/browser/multiplayer acceptance clearly marked as pending until it is actually performed.

This note is a durable project checkpoint. Preserve it when continuing V5 work.
