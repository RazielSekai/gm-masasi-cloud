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

## Atomic Spell Cast Owner V1 — implementation in progress

The additive migration `20261228190000_v5_atomic_spell_cast_owner_v1.sql` adds a verified 2014 spell catalog, 2014 single-class spell-slot progression, and `gm_v5_cast_spell_v1`. Runtime exposes a signed `GM_GAME_COMMAND_V1` `cast_spell` action and Combat Owner verifies the Runtime attestation before calling that RPC.

The database function is designed as one PostgreSQL transaction. It locks the active encounter, player character, S-02 approval binding and turn-economy row; validates the spell, casting time, known/prepared access, slot level, current slot count, current actor, action/bonus-action restrictions, target AC and spell attack modifier; updates the character's `usedSlots` and concentration marker; updates turn action markers; applies typed damage by calling the existing `gm_v5_apply_combat_effects_v1` inside the same transaction; then writes the `combat.spell.cast` domain event, transactional outbox row and owner operation receipt. A child damage/outbox failure raises an exception and rolls back the parent spell slot, concentration, action and all combat writes.

The initial handler is intentionally narrow:
- Verified PHB/XGE/SCAG catalogue entries from the current schema-1.2.0 batches are installed; only action/bonus-action spells with directly supported attack/damage recipes may commit.
- One selected creature and one attack instance per attack recipe are supported. Direct damage and hit-triggered damage to the original target are supported.
- Reactions, rituals, timed/special casting times, area/save effects, multi-target, scaled multi-beam attacks, condition/advantage/speed/forced-movement effects, consumed material components, multiclass slot calculation and Mystic Arcanum fail closed.
- Character spellcasting state remains on `dnd_players.character.spellcasting`; it is not copied into the S-02 approved mechanical signature. The current S-02 binding revision is checked and locked.
- Spell attack totals, component validation and damage totals are currently GM-attested inputs to the signed Runtime command. The Owner independently recomputes spell attack ability/proficiency and hit/miss against current AC, but this revision does not add a dedicated S-02 spell attack/damage receipt protocol or independently recompute damage dice totals.
- Concentration marker replacement is atomic. Removing an old concentration spell's ongoing typed effects and requesting Constitution saves after damage are not implemented by this bounded cast handler; those need follow-up effect/lifecycle handlers.

The matching PostgreSQL acceptance test covers slot progression, the two first-level Wizard slots, action economy, the 2014 bonus-action spell restriction, concentration marker replacement, duplicate operation replay, empty-slot rejection and rollback when the nested combat outbox insert fails.

This source implementation and its CI do not deploy migrations or Edge Functions to production. The real Supabase Edge Runtime signing-key smoke test and production deployment gates in `README.tr.md` remain separate.

## Still required before claiming live V5 combat/spell completion

1. Combat Owner must own authoritative attack/action execution and call the shared A16.16 reducer for each NPC/monster target. It must commit all affected combatant projections, events, revision checks, receipt and outbox in one transaction.
2. Player characters require a deliberate adapter to their authoritative character records and resources. Do not coerce PC IDs into the current `npc:<slug>` schema or duplicate the authoritative character HP/resource store.
3. Runtime/Combat Owner must expose signed, capability-checked action commands; dice must be backed by S-02 receipts, not client-provided totals.
4. Spell Owner/Runtime routing and the atomic spell commit transaction must bind the Spell Operation, current character revision, resource reservation, concentration/action economy, all A16.16 event drafts, owner receipt and outbox in one commit.
5. Spell effects outside attack/damage currently require typed handlers and A16.16 event mappings before they can be enabled. No silent fallback to narrative-only mechanics.

No live Supabase migrations or Edge Functions are deployed by adding these source files. No production data is touched by the CI workflow.
