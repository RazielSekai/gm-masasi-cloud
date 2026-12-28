# Adventure Transition Commit V1 — CAS Storage Contract

## Purpose and implementation boundary

The \`adventure-transition-commit.v1.ts\` module prepares a compare-and-swap (CAS) command for one declared transition. It reruns package validation and evidence resolution using trusted, room-scoped source projections.

The PostgreSQL storage adapter now exists as branch-only source in \`supabase/migrations/20261228170100_adventure_transition_commit_v1.sql\`. It is **not applied to any live database**. The adapter adds private cursor and receipt tables plus service-role-only RPCs. The orchestration/Edge Function that loads the trusted evidence, calls the TypeScript planner, and submits its plan to the SQL RPC is still not wired.

No merge to main, deployment, or live database write has been performed.

## Cursor model

One active adventure cursor per room is the V1 design assumption. The cursor is separate from \`dnd_rooms.gm_memory\`; story memory remains owned by GM_UPDATE_V4.

Cursor fields:

- protocol: \`GM_ADVENTURE_CURSOR_V1\`
- schema_version: 1
- room_id: authenticated room UUID
- package_id: stable package slug
- package_version: exact semver package version
- active_node_id: current node in that package version
- revision: monotonic cursor revision

The SQL storage table is \`gm_adventure.cursors\`. The initial cursor is created at the package's \`start_node_id\`, revision 0. The initialization RPC does not overwrite an existing cursor. An already-bound room cannot be silently rebound to a different package ID/version.

The cursor is deliberately small. It contains no quest, clue, NPC or player state. Those remain in their respective canonical subsystems.

## Commit request and compare-and-swap plan

The server generates a UUID \`commit_id\` as the idempotency key. The model and browser must never choose it. The request also names the transition being considered, but the package remains authoritative for its source node and target node.

The planner requires all of the following:

1. The cursor belongs to the independently authenticated room and the exact package ID/version.
2. The requested transition is declared on the cursor's active node; its target exactly matches the proposal.
3. The proposal is revalidated by the existing package and evidence validators. Every operation ID referenced by the transition must resolve.
4. Every typed completion-policy requirement is satisfied. Missing, weak, stale, ambiguous or mismatched evidence blocks the plan.
5. The same evidence turn has one durable GM_UPDATE_V4 receipt, and its memory revision matches the validated room snapshot.
6. The canonical room snapshot is exactly the post-commit turn (\`evidence_turn_no + 1\`).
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

It does not update \`gm_memory\`, the room turn, character data, inventory, combat state or narrative.

## PostgreSQL storage adapter (research branch)

The migration creates:

- \`gm_adventure.cursors\`: one cursor per room, keyed by room_id.
- \`gm_adventure.transition_receipts\`: immutable receipts with primary key (room_id, commit_id) and unique (room_id, committed_revision).
- A receipt mutation guard for UPDATE/DELETE and a separate TRUNCATE guard. Deleting a room can still cascade-delete its own dependent adventure rows.
- RLS on both private tables, no client policies, and no direct table grants to anon, authenticated or service_role.
- Public RPC bridge functions with execution granted only to service_role:
  - \`gm_adventure_get_cursor_v1(room_id)\`
  - `gm_adventure_get_transition_context_v1(room_id, evidence_turn_no)` — returns canonical room state and room-scoped player, S-02 check, applied Memory Shadow and V4/narrative receipt sources.
  - \`gm_adventure_get_transition_receipt_v1(room_id, commit_id)` — returns the exact persisted receipt shape required by the TypeScript replay validator.
  - \`gm_adventure_initialize_cursor_v1(room_id, package_id, package_version, start_node_id)\`
  - \`gm_adventure_commit_transition_v1(expected_room_id, plan)\`

The RPCs are SECURITY DEFINER functions owned by postgres with an empty search_path and schema-qualified table references. Each independently checks the service_role claim (with postgres/supabase_admin allowed for local administrative SQL tests). The private tables are not exposed as a direct client API.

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

## Disposable PostgreSQL acceptance

The branch adds a minimal V4-compatible fixture under \`tests/adventure-transition-commit-postgres/\` and a PostgreSQL 17 GitHub Actions workflow:

- \`fixture.sql\` creates only the room and V4-receipt columns required by the adapter plus Supabase role stubs.
- \`acceptance.sql\` checks grants, RLS, cursor initialization, package binding, successful commit, room/memory non-mutation, exact replay, changed-intent conflict, stale-cursor conflict, missing-V4 rejection and receipt immutability.
- \`concurrency.sh\` races two commit IDs against the same cursor revision and requires exactly one commit and one conflict.
- \`.github/workflows/adventure-transition-commit-v1-postgres-ci.yml\` runs those checks on a disposable PostgreSQL 17 service.

This is an isolated integration fixture, not a separate product runtime. It validates the SQL storage contract against the existing V4 column shapes; it does not replace the full V4 or production database acceptance suite.

## Remaining integration work

- Build a trusted server-side adapter/Edge Function that independently authenticates room scope, reads cursor and this server-only transition context, loads an immutable trusted package version, accepts the model proposal only as untrusted input, generates the commit UUID, calls \`prepareAdventureTransitionCommitV1\`, and passes only a \`prepared\` plan into the service-role RPC.
- Add an adapter-level test proving the room ID and source reads cannot be selected by model/browser input.
- Add a full frozen V4 fixture acceptance that installs the actual production V4 migrations before the adventure migration. The focused PostgreSQL fixture now exercises source projection shapes and the V4 receipt contract, but it remains a minimal disposable schema rather than the full production migration chain.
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

The current implementation ends at a prepared CAS plan plus a branch-only PostgreSQL commit adapter. The remaining server-side adapter is required before adventure progression is usable in a live room.
