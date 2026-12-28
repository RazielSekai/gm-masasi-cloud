# Adventure Transition Commit V1 — CAS Storage Contract

## Purpose and implementation boundary

The `adventure-transition-commit.v1.ts` module prepares a compare-and-swap (CAS) command for one declared transition. It reruns package validation and evidence resolution using trusted, room-scoped source projections.

The PostgreSQL storage adapter now exists as branch-only source in `supabase/migrations/20261228170100_adventure_transition_commit_v1.sql`. It is **not applied to any live database**. The adapter adds a private versioned package registry, cursor and receipt tables plus service-role-only RPCs. The dependency-injected shared server adapter now exists at `supabase/functions/_shared/adventure-transition-adapter.v1.ts`, alongside the concrete server-only PostgREST provider at `supabase/functions/_shared/adventure-transition-supabase.v1.ts`. Neither is yet invoked by an authenticated Edge Function/Orchestrator, and the trusted package loader is not implemented.

No merge to main, deployment, or live database write has been performed.

## Cursor model

One active adventure cursor per room is the V1 design assumption. The cursor is separate from `dnd_rooms.gm_memory`; story memory remains owned by GM_UPDATE_V4.

Cursor fields:

- protocol: `GM_ADVENTURE_CURSOR_V1`
- schema_version: 1
- room_id: authenticated room UUID
- package_id: stable package slug
- package_version: exact semver package version
- active_node_id: current node in that package version
- revision: monotonic cursor revision

The SQL storage table is `gm_adventure.cursors`. The initial cursor is created at the package's `start_node_id`, revision 0. The initialization RPC does not overwrite an existing cursor. An already-bound room cannot be silently rebound to a different package ID/version.

The cursor is deliberately small. It contains no quest, clue, NPC or player state. Those remain in their respective canonical subsystems.

## Commit request and compare-and-swap plan

The server derives a stable UUIDv5 `commit_id` from the authenticated room ID and verified runtime `operation_id` only. The transition ID is deliberately excluded: a changed model proposal for the same signed operation must collide with the original receipt and return an idempotency conflict, not create a second key. This makes retries stable across later room turns. The model and browser never choose this key; `operation_id` is accepted only after the existing runtime-attestation verification. The request also names the transition being considered, but the package remains authoritative for its source node and target node.

The planner requires all of the following:

1. The cursor belongs to the independently authenticated room and the exact package ID/version.
2. The requested transition is declared on the cursor's active node; its target exactly matches the proposal.
3. The proposal is revalidated by the existing package and evidence validators. Every operation ID referenced by the transition must resolve.
4. Every typed completion-policy requirement is satisfied. Missing, weak, stale, ambiguous or mismatched evidence blocks the plan.
5. The same evidence turn has one durable GM_UPDATE_V4 receipt, and its memory revision matches the validated room snapshot.
6. The canonical room snapshot is exactly the post-commit turn (`evidence_turn_no + 1`).
7. The cursor revision can be incremented safely.

A prepared plan contains these CAS guards:

- room_id
- package_id + package_version
- expected_active_node_id
- expected_cursor_revision
- expected_room_turn_no
- expected_memory_revision
- v4_receipt_id

The proposed write is only:

- active_node_id = next_active_node_id
- revision = expected_cursor_revision + 1

It does not update `gm_memory`, the room turn, character data, inventory, combat state or narrative.

## PostgreSQL storage adapter (research branch)

The migration creates:

- `gm_adventure.packages`: immutable versioned package payload registry, primary key (package_id, package_version).
- `gm_adventure.cursors`: one cursor per room, keyed by room_id.
- `gm_adventure.transition_receipts`: immutable receipts with primary key (room_id, commit_id) and unique (room_id, committed_revision).
- A receipt mutation guard for UPDATE/DELETE and a separate TRUNCATE guard. Deleting a room can still cascade-delete its own dependent adventure rows.
- RLS on both private tables, no client policies, and no direct table grants to anon, authenticated or service_role.
- Public RPC bridge functions with execution granted only to service_role:
  - `gm_adventure_get_package_v1(package_id, package_version)`
  - `gm_adventure_register_package_v1(package)` — exact repeated payload is idempotent; changed content for the same version is rejected.
  - `gm_adventure_get_cursor_v1(room_id)`
  - `gm_adventure_get_transition_context_v1(room_id, evidence_turn_no)` — returns canonical room state and room-scoped player, S-02 check, applied Memory Shadow and V4/narrative receipt sources.
  - `gm_adventure_get_transition_receipt_v1(room_id, commit_id)` — returns the exact persisted receipt shape required by the TypeScript replay validator.
  - `gm_adventure_initialize_cursor_v1(room_id, package_id, package_version, start_node_id)`
  - `gm_adventure_commit_transition_v1(expected_room_id, plan)`

The RPCs are SECURITY DEFINER functions owned by postgres with an empty search_path and schema-qualified table references. Each independently checks the service_role claim (with postgres/supabase_admin allowed for local administrative SQL tests). The private tables are not exposed as a direct client API. `gm_adventure_get_transition_context_v1(room_id, NULL)` derives the latest committed evidence turn as `dnd_rooms.turn_no - 1`; callers do not select that turn from a model proposal.

The commit RPC validates the complete 20-key planner payload and its identifiers, number ranges and arrays. It then:

1. Locks the authenticated room row.
2. Looks up the existing (room_id, commit_id) receipt **before** checking current room/cursor revisions. An exact retry can therefore replay after a later transition; changed intent returns idempotency_conflict.
3. Verifies the current room turn and GM memory revision.
4. Rechecks the referenced V4 receipt for the same room, evidence turn and resulting memory revision.
5. Locks the cursor and checks package/version, active node and expected revision.
6. Performs a conditional cursor update and requires exactly one affected row.
7. Inserts the immutable receipt in the same PostgreSQL transaction and returns the new cursor plus receipt.

The room row lock serializes adventure transitions with other room writes that take the same lock. The cursor CAS and unique committed-revision constraint provide a second concurrency guard. Any SQL exception during receipt insertion rolls back the cursor update with the transaction.

## Idempotency receipt

A committed receipt records:

- package ID and version;
- transition ID, source node and destination node;
- evidence turn and exact operation ID set;
- previous and committed cursor revisions;
- V4 receipt ID and memory revision;
- typed satisfied requirement IDs and matched canonical references;
- the exact plan intent and original result;
- applied status.

On retry:

- Exact same intent returns idempotent_replay without another cursor update, even if later transitions have happened.
- Reuse of the commit ID for a different plan returns idempotency_conflict.
- A new commit ID with an old cursor revision cannot replay; it fails the CAS guard.
- A missing or mismatched V4 receipt fails closed.

The stored plan is compared as JSONB on retry, so all plan fields must match, not only the transition's display fields.

## Trusted server adapter

`supabase/functions/_shared/adventure-transition-adapter.v1.ts` composes the existing package validator, evidence resolver, CAS planner and service-role RPC boundary through injected dependencies. Its current guarantees:

- Requires an internally supplied authenticated room UUID and verified runtime operation UUID; it does not expose an HTTP route or treat model/browser fields as authentication.
- Loads an existing package only by package ID/version from the persisted room cursor. A first cursor can be initialized only from a trusted `initialPackageValue` passed by server code.
- Reads the cursor and package from server dependencies, then the trusted room context RPC. The context RPC returns the latest committed evidence turn itself when called with a null turn argument.
- Derives a stable UUIDv5 commit idempotency key from room + attested operation only (not the model-selected transition), so a changed proposal for the same signed operation collides with the original receipt and an exact retry finds it even after later room turns.
- Checks a durable receipt before reading the latest evidence snapshot. Exact retries return `idempotent_replay` without calling the write RPC or requiring old room state to remain current.
- Re-runs the pure planner before any write. It sends only a `prepared` plan to the commit dependency; all rejected, ambiguous, stale or unavailable states fail closed.

The PostgREST dependency provider is `supabase/functions/_shared/adventure-transition-supabase.v1.ts`. It sends only fixed RPC names and argument shapes to the project REST endpoint, keeps the service-role key in server memory, enforces timeout and streaming response-size limits, and maps errors to sanitized codes. It loads packages from the private versioned registry by cursor identity. For the first room assignment, it validates the trusted package with `validateAdventurePackage` before calling the immutable registration RPC. Its fetch and optional package loader are injectable for tests; it has not been given any live project credentials.

This is a shared server-side adapter module, not yet an active Edge Function or a live Orchestrator integration. The dependencies are deliberately injected so the production caller and its authority can be tested separately.

## Disposable PostgreSQL acceptance

The branch adds a minimal V4-compatible fixture under `tests/adventure-transition-commit-postgres/` and a PostgreSQL 17 GitHub Actions workflow:

- `fixture.sql` creates only the room and V4-receipt columns required by the adapter plus Supabase role stubs.
- `acceptance.sql` checks grants, RLS, cursor initialization, package binding, successful commit, room/memory non-mutation, exact replay, changed-intent conflict, stale-cursor conflict, missing-V4 rejection and receipt immutability.
- `concurrency.sh` races two commit IDs against the same cursor revision and requires exactly one commit and one conflict.
- `.github/workflows/adventure-transition-commit-v1-postgres-ci.yml` runs those checks on a disposable PostgreSQL 17 service.

This is an isolated integration fixture, not a separate product runtime. It validates the SQL storage contract against the existing V4 column shapes; it does not replace the full V4 or production database acceptance suite.

## Remaining integration work

- Establish the trusted source/import path for the first package payload. The versioned immutable registry and adapter loader now exist, but no catalog/editor/import workflow supplies the first validated package to a room.
- Invoke `createAdventureTransitionSupabaseDependenciesV1` and `runAdventureTransitionAdapterV1` from the GM Orchestrator only after existing room authorization and signed runtime-operation verification. The dependency provider must receive the service-role key only from server environment; the key must never enter model/browser input or responses.
- Add a full frozen V4/S-02/Memory Shadow fixture acceptance that installs actual production migrations before the adventure migration. The focused PostgreSQL fixture validates source projection shapes and the V4 receipt contract but is still a minimal disposable schema.
- Only after review and explicit authorization should a later stage consider live migration, orchestrator wiring, or merge.

## Concurrency and failure behavior

- Two simultaneous transitions from the same cursor revision: at most one CAS update succeeds; the other receives a stale-cursor conflict.
- Same commit ID retried: receipt returns the original result and does not increase the cursor revision again.
- Same commit ID, changed intent: idempotency conflict.
- Stale room turn, memory revision, package version, active node or cursor revision: reject and reread; do not silently retry with new expectations.
- Missing V4 receipt or mismatched memory revision: reject.
- Any transaction failure: cursor update and receipt insertion both roll back.

## Explicitly not implemented

- Live migration application, live writes or deployment.
- Merge to main or a PR.
- Edge Function/orchestrator integration or browser integration.
- Automatic transition acceptance in the evidence resolver.

The current branch contains a prepared CAS planner, branch-only PostgreSQL storage adapter and dependency-injected server orchestration helper. Adventure progression is not usable in a live room until the trusted package loader, REST dependencies and Orchestrator integration are implemented, reviewed and explicitly authorized.
