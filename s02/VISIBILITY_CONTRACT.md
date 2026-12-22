# S-02 Player Visibility Contract v1

This is a stacked, draft-only extension of PR #9. It does not change the identity binding model and has not been applied to live Supabase.

## Visibility defaults

| Data | Default | Player read rule |
|---|---|---|
| Existing/new chat, action, roll, GM narration messages | `party` | Visible to room members |
| Explicit owner-only message | `owner` | Only `recipient_player_id = auth-bound member` |
| Explicit hidden GM note | `gm_only` | Never included in player snapshot |
| Atlas NPC/place entry | `gm_only` | GM must publish to party or assign to one player |
| Journal entry | `gm_only` | GM must publish or assign to one player |
| Legacy source-less journal row | `gm_only` | Never auto-published |
| Raw `dnd_rooms.world_state` | GM-only | Player sees only `public_world_state` |
| Personal quest | owner | Only when `scope='personal'` and `owner_player_id` equals the bound member |
| Shared party quest | party | Retains the S-01 shared quest projection |
| Combat bonus/reaction option | owner | Only option objects with `playerId` equal to the bound member are returned |

Normal GM narration remains party-visible by default. The `kind='gm'` label alone does not make a message private. GM-only notes must be explicitly marked `gm_only`.

## Server-side changes

- `s02_snapshot` resolves the member using `auth.uid()`; it does not trust a client-supplied player id.
- Other players' character JSON is removed; the caller's own character remains.
- Messages, atlas entries and journal summaries are re-selected under visibility predicates, not merely hidden in the browser.
- Source-linked archive access validates room, membership, exact source message, publication/owner policy, and GM-message content before returning text.
- Personal quests are rebuilt from a strict allow-list and appended only for the authenticated owner.
- Bonus actions and reaction windows are filtered in the RPC response.
- Player snapshots replace raw `world_state` with an explicit GM-published `public_world_state`.
- `s02_set_content_visibility`, `s02_publish_world_state`, and `s02_gm_visibility_content` require the room GM key.

## Legacy data handling

The migration deliberately does not guess that old atlas rows or source-less journal rows are public. They start as `gm_only`. A source-linked journal row is backfilled as party-visible only if its exact `full_text` matches an existing `kind='gm'` message in the same room.

Existing room `world_state` is not copied into `public_world_state`; a GM must deliberately publish a safe summary. This avoids silently exposing an old internal scene/world brief.

## GM publication UI

The standalone S-02 panel adds a GM-only publication area backed by `s02_gm_visibility_content`, `s02_set_content_visibility`, and `s02_publish_world_state`. It lists recent message metadata with content previews capped at 240 characters plus Atlas and Journal metadata without returning archived full text, lets the GM choose `gm_only`, `party`, or one selected owner, and publishes the player-facing world summary separately. The panel stays hidden for player sessions. The SQL acceptance test checks owner-only message publication; the browser test checks GM publication, player-panel hiding, and the published-summary read path.

## Required acceptance

- Apply all three S-02 migrations to the data-free S-01-derived fixture.
- Run `tests_v2.sql`, `tests_visibility_s01_compat.sql`, and `concurrency.cjs` against that same PostgreSQL test database.
- The fixture models the live S-01 column/nullability/check/FK/index/RLS contract for the five S-02-facing tables and uses the exact live `get_snapshot_base_v1`, `project_public_state_v1`, player snapshot, and journal archive function definitions captured read-only. The compatibility test covers two distinct players and a separate GM Auth identity.
- CI also runs `html-check.cjs` and a separate local Supabase Auth/browser workflow for the standalone HTML.
- This is a scoped, data-free integration contract, not a full dump of every V4/narrative table or every production function. Non-visibility mechanical helpers outside this test surface are explicit test stubs. Full V4 schema parity, all legacy mechanical RPC migration, and a later live deployment rehearsal remain outstanding.
- Keep PR #9 and this stacked PR open/draft; do not merge or apply to production until the scoped compatibility tests and player-facing acceptance are reviewed.

## Explicit non-goals

No changes to combat rules, GM_UPDATE_V4 mechanics, S-02 identity binding, live project settings, or live room data.
