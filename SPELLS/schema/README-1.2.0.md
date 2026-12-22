# Canonical Spell Schema 1.2.0 — Production Guide

**Status:** Accepted for production by the Main Developer on 2026-12-20.  
**Ruleset:** D&D 5e 2014 only.  
**Production schema:** `SPELLS/schema/spell.schema.1.2.0.json`  
**Full catalogue inventory:** `SPELLS/inventory/catalogue-inventory-2014-kanguen-1.44.0.json`  
**Production plan:** `SPELLS/PRODUCTION_PLAN_2014.md`

## Record contract

Every spell record has exactly these 20 top-level fields:

`id`, `name_tr`, `name_original`, `level`, `school`, `casting_time`, `range`, `components`, `material`, `duration`, `concentration`, `ritual`, `description`, `higher_levels`, `access`, `effects`, `automation`, `sources`, `status`, `notes`.

The schema file is the validation authority. Optionality is represented inside field objects; do not omit canonical top-level fields.

## Identity and access

- Use a stable lowercase snake_case `id` derived from the canonical English spell name, never the Turkish label.
- `access[]` describes the rule-defined owner and route. It is not a character's actual known/prepared/book state.
- A spell's originating source class list (`eligible_list_mode` / `eligible_list_class_ids`) is distinct from the resulting spell-class identity and from the casting ability attached to the acquisition feature.
- Subclass, race, and feat access must use the feature registry. Preserve owner scope, owner class/subclass/race, feature ID, access type, eligible source lists, and feature level as separate values.
- Do not infer that a feature-owner class is also the originating class list. For example, Pact of the Tome can select from any class list while the selected spells count as Warlock spells.
- Fixed racial/feature grants and selectable features are different routes. Character-specific choices remain in character persistence.

## Effect and automation model

Represent each independently resolvable outcome as a separate `effects[]` entry with a stable `effect_id`. Use typed `trigger`, `target`, range/area, duration, damage, attack, save, bonus, movement, constraints, choices and scaling fields whenever the rule permits.

Every effect ID must occur exactly once in `automation[]`. Tiers describe rule determinism:
- **A:** deterministic from ordinary engine state.
- **B:** deterministic once explicit target/choice/position/event/roll/state inputs are supplied.
- **C:** at least one outcome genuinely requires GM adjudication.
- **D:** primarily narrative/contextual and not reliably reducible to deterministic inputs.

Missing runtime code is not a reason to classify an otherwise deterministic effect as C or D. Put genuine adjudication in `manual_steps`; do not put unimplemented application work there.

## Provenance

Keep source roles separate:
- `primary_rule`: printed 2014 rulebook and page.
- `errata`: official 2014 correction.
- `translation_reference`: Kanguen 5eTürkçe 1.44.0 record and blob SHA.
- `rules_clarification`: additional official clarification when applicable.

A primary book/page locator remains required even when no lawful public URL is available. Translation text must not overwrite the primary rule. Errata is recorded separately and applied to the canonical rules text.

## Batch quality gate

Each batch must pass:
1. JSON parse and Draft 2020-12 schema validation.
2. Exactly 20 fields and one complete field-status map per record.
3. Unique canonical IDs and inventory/source match.
4. Source-list membership, feature ownership and source/result class-identity semantics.
5. Correct feature/race/feat routes and no dangling feature IDs.
6. Exactly one automation row per effect ID.
7. Typed trigger/target and mechanics checks for damage, saves, area, duration, concentration, conditions and upcast progression.
8. Separate semantic tests that include positive and negative cases.
9. No application HTML/JS, runtime adapter, or merge of PR #2.

The previous file `README-1.2.0-proposal.md` is historical context only and is superseded by this production guide.
