# Canonical Spell Data Schema

**Contract reviewed:** `COORDINATION/APPLICATION_SPELL_CONTRACT.md` (main commit `9cebd16f6e599e11bb998595f6c814282e4bf8e1`)  
**Research branch:** `research/spell-library`  
**Ruleset:** D&D 5e 2014 only  
**Schema version:** 1.0.0

## Decision

The developer contract is accepted as the canonical **20 top-level field** transport shape. The previous research draft used a different shape (for example, `classes`, `subclasses`, `nameEn`, `nameTr`, and custom `fieldStatus`). Those drafts are not canonical import records and must be transformed before integration.

The schema keeps exactly these 20 top-level fields:

1. `id`
2. `name_tr`
3. `name_original`
4. `level`
5. `school`
6. `casting_time`
7. `range`
8. `components`
9. `material`
10. `duration`
11. `concentration`
12. `ritual`
13. `description`
14. `higher_levels`
15. `access`
16. `effects`
17. `automation`
18. `sources`
19. `status`
20. `notes`

No extra top-level keys are allowed.

## Refinements adopted

### Per-field evidence without breaking the 20-field contract

The developer contract has one record-level `status`, while research needs an explicit state for every one of the 20 fields. Therefore `notes` contains exactly one `field_status_map` object with all 20 field names:

- `verified`: directly supported by the cited source.
- `normalized`: source content was transformed into a stable canonical representation.
- `inferred`: derived from a 2014 rule or feature, not directly stated by the spell record.
- `not_applicable`: genuinely irrelevant to this spell.
- `unknown`: not yet verified; do not replace with false, zero, or an invented value.

Other `notes` items may be `research_note`, `translation_note`, `source_conflict`, or `scope_note`.

### Structured timing, range, materials, and duration

- `casting_time.kind` distinguishes action, bonus action, reaction, timed, and special. A reaction trigger is required when the rule defines one.
- `range.kind` distinguishes point, self, touch, sight, unlimited, and special. Self-area templates preserve shape and size in `shape` and `area_size`.
- `components` stores V/S/M flags. Material description, cost, and consumption live in `material`.
- An unstated material cost is `null`, never an inferred market price. Material consumption is `null` when unresolved.
- `duration` and `concentration` are separate. Conditional end clauses remain in `ends_when` or `special_text`.

### Access is not character state

`access` describes eligibility or a class/feature grant, never a character's saved choices. Case-sensitive class IDs are exactly:

`Barbarian, Bard, Cleric, Druid, Fighter, Monk, Paladin, Ranger, Rogue, Sorcerer, Warlock, Wizard`.

The UI localizes them. In project terminology:
- `Wizard` = **Büyücü**
- `Sorcerer` = **Sihirbaz**
- `Warlock` = **Sehhar**

`access_type` describes the source of eligibility, not the character's actual current state. `class_list` means the spell appears on a class list; `expanded_list` means the feature adds an option, not automatic learning; `always_prepared` means the rule explicitly grants automatic preparation. `feature_choice` is added for a subclass that chooses from another class's list. `eligible_list_class_id` identifies that list.

The access entry's `level` is the class/subclass level at which the access is granted, **not** the spell level.

Actual known/prepared selections, spellbook contents, used slots, Arcanum usage, racial selections, and expended resources remain in character persistence, never in the spell catalog.

### Effects are typed and separately resolvable

Each independently resolvable outcome gets its own `effects[]` item and stable `effect_id`. Damage dice and damage type are distinct. Saving throws include ability and success/failure outcomes. Multi-target effects, repeat triggers, forced movement, conditions, duration, healing, temporary HP, and scaling must be structured whenever known.

Cantrip scaling uses character level where the 2014 rule says so. It belongs in effect-level `scaling`, not in a spell-slot upcast. `higher_levels` is `null` for a cantrip unless it truly has a slot-level upcast.

### A/B/C/D is per effect

Every effect must have exactly one matching automation row with the same `effect_id`. Batch QA checks that:
- effect IDs are unique within a spell;
- every effect has one automation entry;
- no automation entry refers to a missing effect.

The JSON Schema validates each row's shape; this cross-array one-to-one rule is checked by batch QA because JSON Schema cannot conveniently enforce equality between two arbitrary arrays.

**A — Fully automatic from normal game state.** Once ordinary character/encounter state already held by the engine is known, the effect is deterministic. No additional adjudication is needed.

**B — Automatic after explicit inputs.** A player/GM supplies a target, choice, position, target state, or saving-throw result. The application then resolves the remaining mechanics deterministically.

**C — Partly automated; GM adjudication remains.** Some mechanical substeps can be resolved automatically, but at least one remaining outcome genuinely depends on a GM ruling or contextual interpretation. List the automated and manual steps separately. Missing application code alone is not a reason for C.

**D — Genuinely narrative/contextual.** The effect primarily requires narrative interpretation or context-specific GM judgment that cannot reliably be reduced to deterministic inputs. Still record any deterministic substeps.

Do not assign one tier to a whole spell when its effects differ. Classify each effect. A spell-level summary, if needed by the UI, is derived from its effect tiers and is not stored as an extra top-level field. Classify the rule's automation potential, not the application's current implementation state.

## Recommended contract clarifications

1. Add `feature_choice` and `eligible_list_class_id` to represent subclass choices from another class list without falsely adding the spell to a base class list.
2. Define access-entry `level` as class/subclass acquisition level.
3. Add `source_id`, role, and blob SHA to `sources` for field provenance and reproducibility.
4. The application contract requests complete Turkish rules text. To avoid copying long copyrighted passages, research records use concise original Turkish paraphrases that preserve every mechanical condition, choice, limit, timing clause, and result. The application must retain structured effects.
5. Missing source data is not false/zero. Use `null` and field status `unknown` or `inferred` as appropriate.

## Batch quality gate

Each 5–10 spell batch (maximum 15) must pass:
- JSON parse and JSON Schema validation.
- Exactly 20 top-level fields.
- All 20 field-status entries.
- Unique stable IDs across completed batches.
- Level and source book match the inventory.
- Class/subclass access uses canonical app IDs.
- Each effect has exactly one automation row and vice versa.
- Damage type/dice, save outcomes, component costs/consumption, concentration, reaction triggers, duration boundaries, and scaling are explicit where applicable.
- Unresolved or conflicting fields remain flagged.
- No application HTML/JavaScript files are changed on this branch.

## Initial examples and cantrip re-audit

- `SPELLS/examples/cantrip_examples.json`: three examples with distinct mechanics.
- `SPELLS/level-00/inventory.json`: the 43-record source inventory.
- `SPELLS/SOURCE_AUDIT.md`: source hashes, counts, errata/translation differences, and corrections needed before earlier chat drafts become canonical.
- `PROJECT/PROJECT_STATE.md`: batch status and next work.
