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

## Remaining gates before broader live V5 spell support

The first atomic cast path and signed Runtime/Combat Owner route are now implemented and covered by CI. This does not mean every 2014 spell is live-ready.

1. **Independent spell dice receipts:** this first Owner route accepts GM-attested attack totals and damage totals in the signed command. The Owner rechecks the spell attack modifier, current target AC, natural 1/20 and hit/miss; a dedicated S-02 spell attack/damage receipt contract is still required to independently verify roll provenance and damage dice totals.
2. **Concentration lifecycle:** the cast transaction atomically replaces the character's concentration marker. It does not yet expire the previous spell's persistent typed effects or request Constitution saving throws when the concentrating caster takes damage.
3. **More effect handlers:** area and saving-throw spells, secondary/multiple targets, scaled multi-beam attacks, conditions, advantage/disadvantage, speed, forced movement, later-turn triggers, reactions, rituals, consumed material components, multiclass slot calculation and Mystic Arcanum remain fail-closed until their typed handlers and event contracts exist.
4. **Browser table wiring:** this PR exposes a signed Runtime `cast_spell` command and Owner route. The production table UI still needs to prepare the authoritative request, present the required GM roll/component confirmations, call the Runtime route, and refresh the committed projections.
5. **Production rollout:** the migration and Edge Functions are not deployed by CI. The target Supabase project's signing-key smoke test, migration apply, Edge Function deploy and a room-scoped end-to-end smoke test remain explicit rollout steps. The V5 feature flag must remain disabled until those gates pass.

The disposable PostgreSQL tests do not touch production data.


## 2026-12-30 — canonical catalog / Engine / Resolver contract alignment

The production private catalog row is not itself the canonical spell object expected by the JavaScript Engine and Resolver. The database exposes `spell_id`, `spell_level`, `casting_time_kind` and `effect_recipes`; the pure modules expect `id`, `level`, `casting_time` and `effects`, together with source provenance. `src/spell-catalog-adapter.v1.js` now performs this explicit server-side mapping and rejects non-verified or non-2014 rows, duplicate effect IDs, incomplete typed targets/triggers and untyped saving-throw damage recipes. It adds a private-catalog attestation that the Engine and Resolver recognize. The attestation is trustworthy only when created by server code after reading the private RLS-protected catalog; it must never be accepted from browser/client input.

Engine roll requirements are now scoped to match Resolver receipt validation:
- ordinary multi-target damage and every saving throw request one receipt per target;
- an explicit simultaneous shared-area damage recipe requests one effect-scoped damage receipt;
- attack damage requests an attack-instance-scoped receipt for each planned attack;
- damage dice requests use the same character-level and slot-level scaling rules as Resolver, including cantrip tiers whose base `damage.dice` is null at lower levels.

The accepted canonical spell schema `1.2.0` and its seven protected cantrip batches remain byte-for-byte unchanged. Machine-readable saving-throw damage outcomes live in the separate versioned `SPELLS/extensions/spell-save-damage-outcomes.v1.json` sidecar, with their own JSON Schema. Each of its 22 entries binds the exact canonical `spell_id + effect_id`, ability, visible 5eTürkçe success/failure text and `none/half/full` mechanical outcomes. The canonical `SPELLS/tools/spell_batch_builder.py audit-save-outcomes` command cross-checks the sidecar against all canonical batches; 19 entries are `verified`, while three `needs_review` entries are deliberately excluded from production. Migration `20261230113400_spell_save_damage_outcomes_v1` adds typed outcomes to the 19 verified records in the private live catalog only when their displayed source text and save ability match exactly.

**Boundary:** This slice aligns the private catalog data shape and the standalone V5 Engine → Resolver → A16.16 dry-run contract. It does not silently replace the existing SQL cast owner, does not claim that every effect kind is executable, and does not yet make the deployed Runtime call these JavaScript modules. The production `cast_spell` owner path remains its separate, narrower transaction until its command/receipt contract is deliberately migrated. The next integration slice must connect this adapter and resolver to the signed Runtime/Combat Owner route, add server-issued S-02 damage/save receipts, and retain atomic slot/action/concentration/combat commit.
