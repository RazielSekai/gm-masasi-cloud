# Adventure Transition Commit V1 — CAS Storage Contract

## Purpose and implementation boundary

The adventure-transition-commit.v1.ts module prepares a compare-and-swap (CAS) command for one declared transition. It reruns package validation and evidence resolution using trusted, room-scoped source projections. It does **not** write a database row, call Supabase, or modify the active node.

The storage design below is a future implementation contract only. This research branch does not add a migration, table, RPC, Edge Function, deployment or live integration.

## Cursor model

One active adventure cursor per room is the V1 design assumption. The cursor is separate from dnd_rooms.gm_memory; story memory remains owned by GM_UPDATE_V4.

Example cursor fields:

- protocol: GM_ADVENTURE_CURSOR_V1
- schema_version: 1
- room_id: authenticated room UUID
- package_id: stable package slug
- package_version: exact semver package version
- active_node_id: current node in that package version
- revision: monotonic cursor revision

The first cursor is prepared at the package's start_node_id, revision 0. createInitialAdventureCursorV1 only returns this value; it does not persist it.

The cursor is deliberately small. It contains no quest, clue, NPC or player state. Those remain in their respective canonical subsystems.

## Commit request and compare-and-swap plan

The server generates a UUID commit_id as the idempotency key. The model and browser must never choose it. The request also names the transition being considered, but the package remains authoritative for its source node and target node.

The planner requires all of the following:

1. The cursor belongs to the independently authenticated room and the exact package ID/version.
2. The requested transition is declared on the cursor's active node; its target exactly matches the proposal.
3. The proposal is revalidated by the existing package and evidence validators. Every operation ID referenced by the transition must resolve.
4. Every typed completion-policy requirement is satisfied. Missing, weak, stale, ambiguous or mismatched evidence blocks the plan.
5. The same evidence turn has one durable GM_UPDATE_V4 receipt, and its memory revision matches the validated room snapshot.
6. The canonical room snapshot is exactly the post-commit turn (evidence_turn_no + 1).
7. The cursor revision can be incremented safely.

A prepared plan includes these CAS guards:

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

It does not update gm_memory, the room turn, character data, inventory, combat state or narrative.

## Idempotency receipt

A future store must keep an immutable transition receipt under a unique key (room_id, commit_id). It records:

- package ID and version;
- transition ID, source node and destination node;
- evidence turn and exact operation ID set;
- previous and committed cursor revisions;
- V4 receipt ID and memory revision;
- applied status.

On retry, the server first reads the receipt by the same authenticated room and commit ID:

- Exact same intent returns idempotent_replay without another cursor update, even if later transitions have happened.
- Reuse of the commit ID for a different room, package, version, transition, target, evidence turn or operation set returns idempotency_conflict.
- A malformed receipt is rejected fail-closed.

A new commit ID with an old cursor revision cannot replay; it fails the CAS guard.

## Required future database transaction

The eventual database adapter should use a dedicated cursor table and a dedicated immutable receipt table. Suggested constraints:

- Cursor primary key: room_id (one active adventure per room in V1).
- Receipt primary key or unique constraint: (room_id, commit_id).
- Receipt unique constraint: (room_id, committed_revision).
- Foreign keys to the room and cursor where practical.
- All writes occur in one PostgreSQL transaction.

Required transaction order:

1. Authenticate the GM/server caller and lock the room row (dnd_rooms FOR UPDATE). Verify expected post-commit room turn and gm_memory.revision.
2. Look up (room_id, commit_id). If present, compare the full immutable intent and return replay/conflict before checking the current cursor revision.
3. Lock the cursor row. Verify package ID/version, active node, and expected cursor revision.
4. Recheck the V4 receipt by ID: same room, evidence turn, applied/replayable status, and memory revision. The room's current memory revision must still equal the plan's revision.
5. Apply a conditional update whose WHERE clause includes room ID, package ID/version, active node and revision. Require exactly one affected row.
6. Insert the immutable receipt in the same transaction.
7. Return the new cursor and receipt. Any failed guard or insert rolls back both writes.

The database function must not accept arbitrary plans from an untrusted browser. The server-side orchestrator/Edge Function must build the plan from authenticated reads; the future write endpoint must be restricted to a trusted server role and independently recheck the room, cursor and V4 commit guards. The browser/player role must not execute a private write RPC.

## Concurrency and failure behavior

- Two simultaneous transitions from the same cursor revision: at most one CAS update succeeds; the other receives a stale-cursor conflict.
- Same commit ID retried: receipt returns the original result and does not increase the cursor revision again.
- Same commit ID, changed intent: idempotency conflict.
- Stale room turn, memory revision, package version, active node or cursor revision: reject and reread; do not silently retry with new expectations.
- Missing V4 receipt or mismatched memory revision: reject.
- Any transaction failure: cursor update and receipt insertion both roll back.

## Explicitly not implemented here

- Cursor or receipt database tables.
- SQL migration, RPC, RLS policies or grants.
- A database transaction or any live write.
- Edge Function orchestration or browser integration.
- Automatic transition acceptance in the evidence resolver.

This contract ends at a prepared CAS command. The next implementation must be a separately reviewed server/database adapter that honors these exact guards.
