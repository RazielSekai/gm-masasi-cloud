# GM Masası World, Campaign and Adventure Content Architecture V1

## Decision

**Do not encode the entire world or campaign as one JSON document.** Keep JSONB package payloads bounded, immutable and purpose-specific. The current 256,000-byte guard is a per-package transport/storage safety envelope, not a limit for a world, campaign or whole setting.

The current adventure contract is suitable for a small-to-medium playable module. It is not a general-purpose world database and must not become one.

## Separate the content layers

| Layer | Responsibility | Mutability | Example |
|---|---|---|---|
| World package | Global canon: cosmology, history, regions, geography, factions and world-level truths | Versioned/immutable | Beowyn world reference |
| Campaign manifest | Selects a world version and pins the adventure modules/reference packs used by one campaign | Versioned/immutable | Raziel'in İntikamı campaign |
| Adventure module | Playable scenes, node graph, objectives, declared transitions and module-specific encounters/rewards | Versioned/immutable | Birinci Bölüm |
| Reference packs | Reusable NPCs, factions, locations, clues, secrets, item/lore records and their visibility/knowledge rules | Versioned/immutable | Neris and Marem reference pack |
| Room state | Active module/node, resolved facts, quests, decisions, NPC knowledge, player/inventory/combat state and transition receipts | Mutable, room-scoped, server-authoritative | One live table |

A world is composed from pinned packages. A campaign manifest references one world package and one or more exact adventure/reference package versions. An adventure module references entities by stable IDs; it does not copy the whole world bible into every scene.

## Proposed package graph (target, not yet implemented)

```text
world:beowyn@1.0.0
  ├── reference:factions@1.0.0
  ├── reference:places@1.0.0
  ├── reference:npcs-core@1.0.0
  └── campaign:razielin-intikami@1.0.0
        ├── reference:razielin-characters@1.0.0
        ├── reference:dahaka-and-ancients@1.0.0
        └── adventure:birinci-bolum@1.3.1-test
```

Every dependency must use an exact package ID, version and content digest. No floating `latest`, branch or mutable reference is permitted. A package upgrade creates a new immutable version and an explicit manifest update.

## Runtime loading and context projection

The server loads the campaign manifest and the active adventure module by pinned identity. It resolves only the records needed for the current scene: active node, relevant NPCs/locations, currently discoverable clues and the secrets the GM must know. The server must not send every world record or every future scene to every model call.

Reference data must carry explicit visibility and knowledge boundaries. GM-only facts are never included in player-facing projections. NPC knowledge is not inferred from a global fact list: each NPC receives only facts they know or can legitimately learn. Player-facing handouts and maps are separate projections/assets.

Immutable package content and mutable room progress must never share the same storage document. A room cursor/receipt references package identity and active node; quests, clues, decisions, NPC memory, inventory and combat remain in their existing authoritative room/mechanics stores.

## 256 KB decision

Keep the current 256,000-byte cap for each individual V1 world, adventure or reference package; this is not a limit for a composed campaign or whole setting. Do not raise an individual package cap to fit an entire world.

The current first-chapter runtime JSON is approximately 59 KB after moving the original Markdown source out of the runtime package, so it is comfortably within the existing bound. The source manuscript remains a separate private Library artifact and is linked by its SHA-256 digest. Images, maps, handouts and large reference documents should be stored as separate assets, normally in private Supabase Storage when they contain GM-only information.

PostgreSQL TOAST can store a single TOAST-able value up to 1 GB, but that is a storage-engine ceiling, not a recommended application-document size. Updating a large JSON document still locks the containing row as a whole. Package boundaries should be chosen for independent versioning, safe loading and manageable context—not merely to fit a database maximum.

## Current implementation facts

Implemented on `research/adventure-package-contract-v1`:

- Immutable `gm_adventure.packages` registry keyed by `package_id + package_version`.
- Immutable room cursor and transition receipts, service-role-only RPCs and compare-and-swap transition commits.
- Strict V1 adventure package graph validation, including node/transition IDs, dangling targets, references and byte limits.
- Reusable Reference Pack V1 contract and strict validator for NPC, location, region, faction, clue, secret, lore and item records; NPC knowledge seeds; GM/player allow-list projections that omit GM notes and undisclosed knowledge. Adventure nodes accept optional typed refs to the expanded entity kinds.
- Campaign Manifest V1 validator and exact dependency metadata resolver: pins one world package, one or more adventure modules and reference packs by exact SemVer plus SHA-256; rejects missing, wrong-kind and digest-mismatched registry entries.
- Active-scene GM context builder V1: revalidates the selected adventure/reference payloads, checks manifest identity/digest pins, resolves the active node's typed references and returns only that node plus directly used references; missing/ambiguous/unpinned references fail closed.
- World Package V1 validator and exact-pin resolver for reusable world-level reference packs; the active-scene builder includes the pinned world summary and accepts reference packs pinned either by the world package or by the campaign manifest.
- Trusted Campaign Package Loader V1: an injected server-only byte source is loaded by exact manifest pins; actual raw-byte SHA-256 is checked before UTF-8/JSON parsing, package-kind schemas are revalidated, and all adventure-node references are cross-resolved against world/campaign reference packs. Partial campaigns fail closed.
- Supabase Private Storage byte-source adapter V1: derives a fixed object path from validated package kind/slug/SemVer, reads only from the fixed private bucket with a server-held service-role key, enforces timeout and streaming size limits, returns raw bytes to the loader; no client-supplied URL/path is accepted.
- Immutable private package publisher V1: validates raw world/adventure/reference JSON and size before upload, computes the raw-byte SHA-256, and stores via the fixed private Storage path with `x-upsert=false`; returns exact package identity/digest and never silently replaces an existing version.
- Package Metadata Registry and Campaign Manifest Registry V1 migration: immutable metadata rows bind package kind/id/version, digest, byte length and fixed private bucket path; immutable campaign manifests register only when their declared world, adventure and campaign reference pins match registered package metadata. Service-role-only RPCs expose register/get operations; tables have RLS and no direct client/service-role table grants.
- Supabase Package Registry RPC Adapter V1: validates package metadata returned by the immutable publisher, invokes only fixed service-role RPCs for metadata/manifest register and lookup, validates manifests before registration and validates retrieved manifests after reading.
- Room-to-Campaign Assignment V1 migration: immutable room assignment records; a service-role-only RPC validates the registered campaign/start-adventure pin and atomically creates both the room assignment and initial adventure cursor; exact retries replay and conflicting reassignment is rejected.
- GM Adventure Admin Edge Function: permanent Supabase user JWT plus the existing room-code/GM-key roster check; validates exact private Storage bytes/metadata before assignment and returns only the active-scene GM context after verifying the room cursor.
- GM Orchestrator integration: behind `GM_ADVENTURE_CONTEXT_ENABLED=true`, fetches the authenticated GM-only active-scene context and appends it only to the internal model prompt. The default is off; player-facing responses and the public context gateway do not receive this package context.
- Campaign Directory V1 service-role RPC and GM admin action: returns a bounded list of registered campaign selection metadata (no full manifest/package content), only after the permanent-user and room-GM authorization checks.
- Evidence resolver supports only specific already-existing sources: player messages (attempt only), S-02 ability-check receipts, applied Memory Shadow provenance and committed V4/narrative receipts.
- Pinned public-GitHub source loader exists for public or sanitized content only. It is not suitable for a full GM-secret campaign in this public repository.
- A private copy of `razielin-intikami-birinci-bolum@1.3.1-test` is saved in the user's Library; the original `01_MACERA_PAKETI.md` remains a separate source artifact. Neither is registered in Supabase or assigned to a room.

## Concrete gaps discovered in the current first-chapter package

1. The 27-node graph has 30 descriptive transitions, but none declares a `completion_policy`. The transition planner explicitly rejects a transition without at least one typed requirement. Therefore **none of these transitions can currently be committed by the V1 transition engine**.
2. `entry_conditions` and `completion_conditions` are descriptive strings, not executable conditions.
3. The sample 1.3.1-test adventure module still has only typed reference IDs and has not yet been linked to real independent world/reference packages. The private Storage bucket has not been provisioned or smoke-tested; package/manifest registry, room-assignment and cursor migrations are research-branch-only and not applied live. The read/publish/import/registry adapters and GM admin endpoint are code-only and have not been deployed to a real project. NPC knowledge remains an immutable starting seed, not a live mutable knowledge system.
4. Encounter composition, rewards, treasure, crafting/material accounting, milestone XP and rules adjudication are still mainly in the source manuscript, not fully represented as typed runtime fields. The graph alone cannot safely award XP, add inventory, spend materials or apply combat effects.
5. The transition evidence system does not yet accept all evidence this adventure needs (for example encounter resolution, item delivery/resource consumption, combat receipts and scene/map arrival). These must be wired to authoritative engines, not inferred from GM prose.
6. The transition adapter and evidence-backed cursor commit are still not wired into the Orchestrator, and the existing 30 transitions lack completion policies. The new GM active-scene context lookup is wired behind the `GM_ADVENTURE_CONTEXT_ENABLED` flag, default-off, but the admin Edge Function and migrations have not been deployed/applied to a live project. Room assignment is implemented as a separate authenticated endpoint; the legacy `dnd_create_room(p_room_name, p_player_name)` signature is intentionally unchanged and room assignment happens after creation using permanent user auth plus room_code/gm_key. The production standalone HTML GM panel now has a registered-campaign selector and assignment action; it requires a permanent Supabase user session and the room GM capability. A user-facing private package import/publish UI is still missing.
7. The private adventure JSON remains in the user's Library, not in the private Storage bucket or package registry. A generic import service and server-side assignment endpoint exist in code, but there is no user-facing campaign import/publish UI, the live bucket is not provisioned, and no campaign has been registered or assigned in a live room.
8. The public GitHub catalogue must remain empty for this campaign because the complete package contains GM secrets. The generic GitHub source loader is for public or secret-scrubbed packages only.

## Safe implementation order

1. Keep source manuscripts and runtime packages separate; preserve a digest and exact source version.
2. Provision and verify the dedicated private Storage bucket; build and authorize the server-only import service that composes the publisher, package metadata RPC adapter and immutable campaign manifest registry.
3. Upgrade the adventure module contract to reference those packs by exact version/digest and add typed encounter, reward, item/material and milestone-XP declarations.
4. Define completion policies only from verifiable server evidence sources; extend those sources via their authoritative engines where required. Never replace missing evidence with a model assertion.
5. Add a trusted server-only private package import/registration path. Verify the package digest and full schema before immutable DB registration.
6. Provision the private bucket and publish the private 1.3.1-test world/adventure/reference package set and campaign manifest through an authorized server-side import workflow.
7. Build a permissioned private package import/publish workflow; the registered-campaign selector is now present in the standalone GM panel, but it will show no campaigns until a trusted import publishes them.
8. Deploy `gm-adventure-admin`, apply reviewed migrations in order, and use its authenticated GM action to assign the campaign to an existing room; the assignment transaction initializes the start cursor.
9. Enable `GM_ADVENTURE_CONTEXT_ENABLED=true` only after the admin endpoint, Storage bucket and migrations are live; then validate the active-scene prompt in a real GM session.
10. Implement and test typed completion policies backed by authoritative evidence, then wire the transition adapter into the Orchestrator. Do not advance the cursor from narration alone.

## Explicit non-goals

- Do not put all world lore, all campaign chapters, all NPCs and all maps into one JSON payload.
- Do not relax the size cap merely to avoid decomposing content.
- Do not expose GM-only packages through the public GitHub catalogue.
- Do not let the model, browser or player choose package IDs, versions, source paths, room IDs or commit IDs.
- Do not commit room progress, mutable character state or mutable NPC knowledge into immutable package files.
- Do not treat narrative prose, player messages or a GM claim as proof of a mechanical/world event.
