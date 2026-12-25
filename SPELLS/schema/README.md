# Canonical Spell Data Schema

**Ruleset:** D&D 5e 2014 only  
**Research branch:** `research/spell-library`  
**Schema version:** 1.1.0  
**Application contract:** `COORDINATION/APPLICATION_SPELL_CONTRACT.md` (main commit `9cebd16f6e599e11bb998595f6c814282e4bf8e1`)

## Canonical record boundary

The application contract's exact 20 top-level fields remain unchanged:

1. `id`, 2. `name_tr`, 3. `name_original`, 4. `level`, 5. `school`,
6. `casting_time`, 7. `range`, 8. `components`, 9. `material`,
10. `duration`, 11. `concentration`, 12. `ritual`, 13. `description`,
14. `higher_levels`, 15. `access`, 16. `effects`, 17. `automation`,
18. `sources`, 19. `status`, 20. `notes`.

No additional top-level spell fields are permitted. New semantics are nested in `access[]` and `effects[]`.

## Access: owner route versus source spell list

Each `access[]` row answers two different questions:

- **Owner route:** who may obtain/select the spell through this rule? This is represented by `scope`, `class_id`, `subclass_id`, `feature_id`, and `race_id`.
- **Eligible source list:** which class spell list is used when a feature may choose from a list? This is represented only by `eligible_list_class_id`.

### Scope invariants

- `scope=class`: `class_id` is required; `subclass_id) and `race_id` must be null. `feature_id` is normally null, but identifies the granting feature for a feature-mediated class route.
- `scope=subclass`: both `class_id` and a non-empty `subclass_id` are required; `race_id` must be null.
- `scope=race`: `race_id` is required; `class_id`, `subclass_id`, and `feature_id` must be null.
- `scope=feature`: a non-empty `feature_id` is required; an owning `class_id` may be supplied. If `subclass_id` is supplied, `class_id` is also required.
- IDs are stable machine identifiers, not display names.

### `feature_choice` is not direct subclass access

A `feature_choice` row requires an owning route (`scope=class|subclass|feature`), a non-empty `feature_id), and a non-null `eligible_list_class_id`.

Example:

```json
{
  "scope": "subclass",
  "class_id": "Fighter",
  "subclass_id": "eldritch_knight",
  "feature_id": "eldritch_knight_spellcasting",
  "race_id": null,
  "access_type": "feature_choice",
  "level": 3,
  "source": "PHB",
  "eligible_list_class_id": "Wizard"
}
```

This means an Eldritch Knight may select the spell from the Wizard list through its Spellcasting feature. It does **not** mean the spell is a direct Eldritch Knight list entry, automatically known, or automatically prepared.

A direct subclass grant/list entry instead uses its owning subclass scope and applicable direct access type (for example `feature_granted`, `expanded_list`, or `always_prepared`), with `eligible_list_class_id: null`. Never flatten `feature_choice` into a legacy `subclasses[]` value. Preserve the canonical `access[]` array on the runtime record, or derive a lossless equivalent retaining owner scope, class, subclass, feature, access type, and eligible source list. The selection resolver evaluates the character's owner class/subclass/feature eligibility **and** the eligible source list. It must not rely on a permanent hard-coded Wizard exception.

### Access types describe class rules, not character state

All access types describe rule-defined eligibility, acquisition, progression, or grant modes.

- `known`: the class rule permits learning/selecting this spell as a known spell; it does not say a given character has learned it.
- `prepared`: the class rule uses a preparation route; it does not say the spell is currently prepared on a character.
- `spellbook`: the class rule permits the spell to be recorded in a spellbook; it does not assert that a character's book contains it.
- `ritual_book`: a class feature permits a ritual spell to be added to/used from a ritual book; it does not assert that a character owns or has recorded it.
- `always_prepared`: the rule grants automatic preparation; the character-specific prepared list still belongs in persistence.

Actual learned, prepared, spellbook, ritual-book, Arcanum, racial-choice, used-slot, and expended-resource state belongs only in character persistence (for example `character.spellcasting`), never in the global spell catalogue.

The access-entry `level` is the class/subclass/feature acquisition level, **not** the spell level.

## Typed effects and event subscriptions

Each independently resolvable outcome has its own `effects[]` entry and stable `effect_id`. The resolver consumes typed `trigger` and `target` objects; it must never parse `trigger.display_text`, `target.display_text`, `trigger_text`, `constraints`, `special_text`, or `details` to infer event semantics.

### Trigger shape

A trigger defines:
- `event_type`: `spell_cast`, `effect_applied`, `attack_resolved`, `saving_throw_resolved`, `ability_check_resolved`, `turn_started`, `turn_ended`, `creature_moved`, `area_entered`, `area_exited`, `duration_expired`, `resource_expended`, or `uses_exhausted`;
- `actor_role`: caster, target, attacker, affected creature, owner, etc.;
- `activation`: `automatic`, `optional`, or `on_demand`;
- `conditions`: typed outcome, movement, area, resource, check, and use-count filters;
- `armed_by_effect_id`: optional dependency on a peer effect that must resolve first;
- `expires_on`: a separate typed event boundary;
- `consume_on_trigger`: whether this event consumes the active one-shot effect;
- `display_text`: Turkish explanation only.

Event-specific schema conditions require hit/miss for attack resolution, success/failure for saving throws, movement filters for movement events, area relations for entering/leaving an area, and resource/use counters for resource/use exhaustion.

### Typed target shape

A target specifies `entity_type` (creature/object/self/point/area), `role` (caster/selected target/original target/attacker/affected creature/all eligible creatures/selected object/affected object/point/area), optional min/max `count`, typed `range` and `area), plus Turkish `display_text`. The spell-level `range` remains the casting range; effect target range/area specifies the geometry for that particular outcome.

### Booming Blade delayed movement

The delayed damage listens for:
- `event_type: creature_moved`;
- `actor_role: target`;
- `conditions.movement.movement_type: voluntary`;
- `conditions.movement.minimum_distance: 5`, unit `feet`;
- `armed_by_effect_id: on_hit_thunder_damage`;
- `expires_on: turn_started` for actor role `caster`;
- `consume_on_trigger: true`;
- target role `original_target`, entity `creature`.

Forced movement does not satisfy the trigger, movement below 5 feet does not satisfy it, and the listener expires when the caster's next turn starts. The delayed damage is deterministic once movement events and their voluntary/forced classification are supplied.

## Automation A/B/C/D: rules potential, not implementation status

Classify each effect by the rule's intrinsic determinism, **not** by whether the current application contains code for it.

- **A:** ordinary game state already held by the engine is sufficient.
- **B:** a player/GM supplies a target, choice, position, state, event, or roll result; the remaining mechanics are deterministic. It remains B even if the application feature has not yet been implemented.
- **C:** after explicit inputs and deterministic substeps are resolved, at least one outcome genuinely requires GM adjudication because the rules leave context or interpretation open.
- **D:** the primary outcome is genuinely narrative/contextual and cannot reliably be reduced to deterministic inputs.

Missing code, UI, or integration is never a reason to use C/D or put an otherwise deterministic step in `manual_steps`. Booming Blade's movement listener is B: target, movement event, voluntariness, distance, and expiration are deterministic inputs.

Each effect ID must have exactly one matching automation row. JSON Schema validates row shapes; batch QA checks cross-array ID equality.

## Source provenance

Each spell's `sources[]` separates:
- `primary_rule`: the 2014 rulebook and printed page/section;
- `translation_reference`: Kanguen Turkish source version and raw-source blob SHA;
- `errata`: official correction that overrides the base printing;
- `rules_clarification`: additional official clarification.

A primary rule URL may be null when no lawful/public primary-text URL exists; book and page remain explicit. Translation provenance is not a substitute for the printed rulebook. Errata remains separate and does not overwrite the underlying book locator.

Example locators:
- Guidance: Player's Handbook (2014), p. 248; separate Kanguen PHB translation reference.
- Eldritch Blast: Player's Handbook (2014), p. 237; separate Kanguen PHB translation reference.
- Booming Blade: Sword Coast Adventurer's Guide (2015), p. 142; separate Kanguen SCAG translation reference and official SCAG Errata v2.0.

## Field evidence and batch quality gate

The record-level status is separate from exactly one `field_status_map` item in `notes`, covering all 20 top-level fields with `verified`, `normalized`, `inferred`, `not_applicable`, or `unknown`. Unknown values are not replaced with false or zero.

Every 5–10 spell batch (maximum 15) must pass JSON parse/schema validation, exact 20-field and evidence coverage, unique IDs, inventory/source matching, conditional access tests, typed trigger/target checks, one-to-one effect/automation mapping, source-role checks, and no application HTML/JavaScript changes on this branch.
