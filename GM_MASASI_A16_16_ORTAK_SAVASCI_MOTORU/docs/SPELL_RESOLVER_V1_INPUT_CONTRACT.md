# Spell Resolver V1 — Input and authority contract

**Rules baseline:** D&D 5e 2014  
**Status:** Implemented in the Resolver V1 input-contract hardening slice.

## Operation binding

`SpellEngine.prepareCast` requires an existing `operation` object. Its `operation_id` must equal `action_run_id`; `request_digest`, `room_code`, `member_id`, `caster_id`, and `spell_id` must be present; and `snapshot_revisions` must contain non-negative integer `character` and `combat` revisions. Additional revision keys are permitted when they are non-negative integers.

The resulting `mechanical_plan.operation_binding` copies those identifiers and revisions. Resolver rejects a plan if the operation binding, digest, spell, caster, room, member, or revision map differs from the resolving operation. The plan's slot level, concentration flag, effect IDs/kinds, and target list are also checked against the canonical spell record and operation.

## Required authority receipts

The resolver requires three verifier callbacks supplied by the server-side owner/adapter:

- `verifyOperationContext(receipt, operation, plan)` validates that the operation's original character/combat revisions are still current and that the caster level / spell save DC are authoritative.
- `verifyTargetValidation(receipt, operation, plan, targetSnapshots)` validates range, line of sight, target eligibility, exact target IDs, and the exact target snapshots (including AC/defenses) that Resolver will use. It must compare those snapshots with authoritative encounter state or verify a digest carried by the receipt.
- `verifyReceipt(receipt, operation, plan)` validates each S-02-authorized roll receipt.

The operation context receipt binds `operation_id`, `request_digest`, `room_code`, `member_id`, `caster_id`, `spell_id`, `snapshot_revisions`, `current_snapshot_revisions`, and `caster_level`. It also carries `spell_save_dc` when relevant. Current revisions must exactly match the revisions captured by the operation. The context verifier must also verify that the operation digest represents the cast request embodied by the prepared plan, including its slot level and other request choices.

The target validation receipt binds the same operation identity and revision map plus the exact ordered `target_ids` and `attack_instances` from the plan. Each attack instance has a stable `attack_instance_id`, `effect_id`, one-based index, and selected `target_id`; repeated targets are allowed across distinct instances.

Each roll receipt binds `receipt_id`, operation identity/digest, room/member/caster/spell, snapshot revisions, `effect_id`, `scope`, roll `kind`, and its actual result.

- `scope: "target"` binds a target-specific attack, damage or saving-throw receipt to a non-empty `target_id`. Existing target-specific receipts that omit `scope` are interpreted as `target` for compatibility.
- `scope: "effect"` is reserved for one shared damage roll on a simultaneous spell-cast effect that either targets all eligible creatures in a typed area or explicitly selects more than one creature (`target.count.maximum > 1`, `unit: "creatures"`). Such a receipt must set `target_id: null`. It is not accepted for attack rolls, saving throws, or ordinary single-target effects.
- Saving-throw receipts always remain target-scoped and additionally identify the exact saving-throw ability.
- Damage receipts include the exact dice expression and an explicit critical boolean. Shared area-damage receipts must have `critical: false`.

## Area-wide damage

For a simultaneous spell-cast damage effect that targets `all_eligible_creatures` in a typed area or selects multiple creatures in one cast, Resolver requests and verifies one effect-scoped damage receipt for the whole effect. It then requests one target-scoped saving-throw receipt per affected creature. The common damage total is adjusted independently for each creature according to that creature's saving-throw result, and Resolver emits one damage event draft per affected creature. The shared roll receipt ID appears once in the operation result; it is not duplicated or consumed once per creature.

Target-specific damage effects and effects whose damage occurs on separate later triggers continue to use target-scoped damage receipts. The resolver rejects per-target damage receipts for a simultaneous multi-creature damage effect and rejects effect-scoped receipts for other effects. This behavior is driven by the typed target structure, not by spell-name checks or narrative text.

## Damage saving-throw outcomes

For the damage handler, Resolver currently automates only normalized typed outcomes: `save.success` must be `half` or `none`, and `save.failure` must explicitly be `full`. The resolver does not interpret Turkish narrative strings such as “Başarıda yarım hasar.” as mechanics. Existing catalogue records whose save fields contain display text therefore remain unsupported until a typed outcome is supplied through the canonical data contract; they are not guessed from prose.

## Failure behavior

Missing authoritative inputs return a `needs_input` result. Missing verifier capabilities return `unsupported`. A mismatched digest, identity, revision, target, duplicate receipt, reused receipt ID, or unused/extra receipt is rejected. No client-provided roll total, target selection, revision, or save DC is trusted without the corresponding verifier.

The resolver only emits event drafts; it never mutates character resources or combat state. Spell Owner / Combat Owner remain responsible for atomic commit.

## Attack outcomes independent from damage

An `attack` recipe may describe an attack roll without a `damage` object. Spell Engine requests only one authorized attack receipt per planned attack instance in that case. Resolver verifies the receipt against the current target AC and returns a separate `mechanical_result.attacks` entry with the attack instance, target, total, natural d20, AC, critical flag, and `hit`/`miss` outcome. A hit without damage is a complete result: it emits no damage event draft and does not request a damage receipt. The corresponding target result explicitly reports `damage_applied: false`.

When an attack recipe does include a damage object, the existing on-hit flow remains in force: a hit requires its own attack-instance-scoped damage receipt; a miss does not. Attack outcomes are returned separately from damage-bearing target outcomes so an owner/typed handler can use hit, miss, or critical as a trigger input without treating those values as damage. This change does not guess or execute unregistered condition/special effect kinds; those continue to fail closed until a typed handler owns their event contract.

## Attack-resolved child effects

The initial cast plan includes only effects whose typed trigger is `spell_cast` (legacy test records without trigger metadata remain treated as immediate). Target bounds, attack instances, and authorized roll requests are computed only for those immediate effects. A delayed effect must not cause a follow-up damage roll or a second attack to be requested before its trigger event occurs.

Resolver currently matches one narrow delayed-trigger contract: `trigger.event_type: "attack_resolved"`, an explicit `armed_by_effect_id` referencing an immediate `kind: "attack"` effect in the same spell cast, and `conditions.attack_outcome` set to `hit` or `miss`. Other trigger predicates must be null. Matching is per source attack instance, so a multi-attack spell may produce a different result for each beam/attack.

Matches are returned in `mechanical_result.matched_triggers`. Each entry carries the exact follow-up effect recipe, actor role, activation mode, consume flag, source actor/target, source attack instance and verified attack result. A match by itself is not an applied mechanical effect.

The Resolver has one narrow built-in follow-up handler: an automatic `damage` child triggered by `hit`, with `actor_role: "attacker"`, `consume_on_trigger: true`, and a single `original_target` creature. It must have a direct dice expression and damage type, with no save, area, secondary target, or extra detail modifiers. This supports direct hit damage such as `guiding_bolt_damage` and `inflict_wounds_damage`. It requests a second damage receipt bound to the exact source `attack_instance_id` and target. On a critical hit it requires the doubled dice expression. Only after that receipt verifies does it emit a typed `damage` event draft and mark the match `execution_status: "event_draft_created"`.

Other matches remain `execution_status: "matched_pending_handler"`; the Resolver does not pretend to apply them. It creates no event, does not consume a persistent effect, and does not infer a follow-up target or roll. The server-side owner must include all resulting state/event changes and trigger consumption in the same atomic operation.

Delayed effects armed by another delayed effect, self-armed effects, effects triggered by a later independent weapon attack, and other trigger event types (movement, turns, save outcomes, area entry, resource use, etc.) remain unsupported and fail closed with `TRIGGER_RECIPE_UNSUPPORTED`. Follow-up conditions, speed changes, forced movement, optional/secondary target damage, and area/save damage still need their dedicated typed handlers and event mappings.

## Multiple attack instances

For `attack` recipes, the prepared plan contains an `attack_instances` array. The Spell Engine derives the expected count from `attack.attacks_per_cast`, or from typed scaling properties `beam_count`, `ray_count`, or `attack_count` when the scaling dimension is `character_level` or `spell_slot_level`. Character-level scaling requires an authoritative `total_character_level` in the operation context receipt. Each instance gets a stable ID of the form `<effect_id>:attack:<index>`.

The request may provide `attack_target_ids[effect_id]` to assign a target to each attack instance. When a multi-instance attack has exactly one selected target and no explicit assignment, every instance is assigned to that target. Otherwise an exact per-instance assignment is required. The unique `target_ids` remain the target snapshot set; repeated beam targets are represented by distinct attack instances, not duplicate target IDs.

Resolver requires a unique attack receipt and, on hit, a separate damage receipt for every attack instance. Misses do not require damage receipts. The target-validation verifier receives and validates the exact ordered attack-instance assignment list.


## Catalog adapter and typed save outcomes (2026-12-30)

The private production row shape is adapted by `spell-catalog-adapter.v1.js`:
- `spell_id` → `id`, `spell_level` → `level`, `casting_time_kind` → `casting_time.kind`, and `effect_recipes` → `effects`.
- The adapter accepts only `status: verified` and `ruleset: dnd5e-2014`. It creates `catalog_attestation` for the pure Engine/Resolver modules. This attestation is valid only when minted server-side from the private catalog row; do not accept it from a client.
- Existing source-array provenance remains supported for canonical JSON records.

For damage effects with a saving throw, the authoritative mechanical outcomes are now `save.damage_on_success` and `save.damage_on_failure`, each one of `none`, `half`, or `full`. The old `save.success` and `save.failure` text stays display-only. Resolver retains compatibility with the old literal enum values `half`, `none`, and `full`, but does not parse natural-language descriptions.

Spell Engine required inputs mirror Resolver receipt scopes: target-scoped damage and saving-throw receipts per target, one effect-scoped roll only for explicit shared-area damage, and attack-instance-scoped attack/damage receipts. Damage roll expressions use the same highest applicable character-level tier and slot-level additions; a missing required character level is returned as an explicit input requirement rather than silently using base dice.

The production migration and PG 17 acceptance check cover the 19 verified production damage/save recipes. Three canonical `needs_review` recipes also carry typed outcomes in their work records, but remain excluded from the production catalog until their source attestations are complete.


The accepted canonical spell records and schema `1.2.0` remain unchanged. Typed save-damage outcomes are held in the separate versioned `SPELLS/extensions/spell-save-damage-outcomes.v1.json` overlay. The adapter applies an overlay row only when its `spell_id`, `effect_id`, save ability and exact 5eTürkçe success/failure display text match the private catalog row. Resolver consumes only the resulting typed `damage_on_success` and `damage_on_failure` values (`none`, `half`, `full`); it never parses natural-language descriptions. The canonical batch builder exposes `audit-save-outcomes` to check one-to-one parity across the spell batches.
