# V5 Combat and Spell Engine Integration Status

**Target branch:** `feature/v5-full-integration-20261226`  
**Rules baseline:** D&D 5e 2014  
**Status:** Existing engine sources are present in the V5 code tree; authoritative end-to-end combat and spell commits remain incomplete.

## A16.16 shared combatant engine

The canonical A16.16 source remains `src/combatant-engine.v1.js` and the Edge Functions bundle remains `supabase/functions/_shared/combatant-engine.v1.js`. The existing V5 CI continues to compare the two files byte-for-byte.

A16.16 currently models NPC/monster/summon combatants under actor IDs `npc:<slug>`. It is a deterministic per-combatant event reducer (damage and defenses, healing, temporary HP, conditions, saves, turn/round/time lifecycle and idempotency ledger). It is not itself the V5 command owner or a full turn/action resolver.

## Spell Engine V1 sources added here

The existing V1 modules are kept together under `src/`:
- `spell-engine.v1.js`: validates spell access, source provenance, slot/upcast/ritual/resource-pool selection, components, targets and action economy. It prepares a plan; it does not consume character resources.
- `spell-operation.v1.js`: versioned/idempotent operation state machine; committed state requires a matching authoritative receipt and complete event set.
- `spell-resolver.v1.js`: converts the currently supported attack/damage recipes into typed event drafts using verified target and S-02-style roll receipts. Unsupported effect kinds fail closed.
- `spell-battle-adapter.v1.js`: dry-runs typed events through A16.16 and validates the atomic service receipt. It intentionally refuses commit with `ATOMIC_COMMIT_UNAVAILABLE` when no atomic resource+combat commit service is injected.

Spell V1 regression tests live in `tests/spell-*.test.js` and have a dedicated GitHub Actions workflow.

## Still required before claiming live V5 combat/spell completion

1. Combat Owner must own authoritative attack/action execution and call the shared A16.16 reducer for each NPC/monster target. It must commit all affected combatant projections, events, revision checks, receipt and outbox in one transaction.
2. Player characters require a deliberate adapter to their authoritative character records and resources. Do not coerce PC IDs into the current `npc:<slug>` schema or duplicate the authoritative character HP/resource store.
3. Runtime/Combat Owner must expose signed, capability-checked action commands; dice must be backed by S-02 receipts, not client-provided totals.
4. Spell Owner/Runtime routing and the atomic spell commit transaction must bind the Spell Operation, current character revision, resource reservation, concentration/action economy, all A16.16 event drafts, owner receipt and outbox in one commit.
5. Spell effects outside attack/damage currently require typed handlers and A16.16 event mappings before they can be enabled. No silent fallback to narrative-only mechanics.

No live Supabase migrations or Edge Functions are deployed by adding these source files. No production data is touched by the CI workflow.
