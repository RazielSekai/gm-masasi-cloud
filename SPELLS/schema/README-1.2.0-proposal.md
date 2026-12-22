# Historical Schema 1.2.0 Proposal Notes (Superseded)

**Status:** Superseded on 2026-12-20. Main Developer accepted schema 1.2.0 for production; see `SPELLS/schema/README-1.2.0.md` and `SPELLS/schema/spell.schema.1.2.0.json`.
**Ruleset:** D&D 5e 2014.
**Original scope:** 43 cantrips. This limitation was superseded by the full-catalogue task; see `SPELLS/PRODUCTION_PLAN_2014.md`.
**Previous draft:** Schema 1.1.0 remains unchanged.

## 1. What stays unchanged

The canonical spell record keeps exactly 20 top-level fields. The field-status map remains mandatory and covers exactly those 20 fields. The existing typed effect trigger/target model, source-role separation, and per-effect A/B/C/D automation remain intact.

This file preserves the original design rationale only. It is not the active production guide.

## 2. New access entry representation

Schema 1.2.0 proposal removes the singular `eligible_list_class_id` and adds:

- `eligible_list_mode`: `not_applicable`, `specific_class_lists`, or `any_class_list`.
- `eligible_list_class_ids[]`: unique canonical class IDs. It must be non-empty for `specific_class_lists`; it must be empty for `any_class_list` and `not_applicable`.

No magic string such as `"any"` is used.

### Racial feature choice vs fixed racial grant

A racial list choice such as High Elf is:
- `scope: "race"`
- `race_id: "high_elf"`
- stable `feature_id`
- `access_type: "feature_choice"`
- `eligible_list_mode: "specific_class_lists"`
- `eligible_list_class_ids: ["Wizard"]`

A fixed racial grant such as Drow Magic is:
- `scope: "race"`
- `race_id: "drow"`
- stable `feature_id`
- `access_type: "racial"`
- `eligible_list_mode: "not_applicable"`
- empty `eligible_list_class_ids`

Both use a feature registry record, but one is a choice and the other a fixed grant.

## 3. Three distinct spell identities

The model distinguishes:

1. **Source list identity:** which class spell list the spell is selected from.
2. **Resulting spell-class identity:** which class's spell the feature says it counts as for the character.
3. **Casting ability:** which ability score governs the spell under that feature.

Examples:
- Nature Domain selects a Druid cantrip; PHB errata says it counts as a Cleric cantrip.
- Arcana Domain selects from the Wizard list; the resulting cantrip counts as a Cleric cantrip.
- Pact of the Tome can select each cantrip from a different class list; each counts as a Warlock spell.
- High Elf selects from Wizard but uses Intelligence.
- Magic Initiate selects one source class list shared by both cantrip choices; spell identity and casting ability follow that list.
- Eldritch Knight and Arcane Trickster select Wizard spells while their subclass spellcasting rules determine casting ability. Arcane Trickster must include Mage Hand.
- Death Domain Reaper selects a Necromancy cantrip from any spell list. The registry marks resulting spell-class identity unresolved rather than assuming it is a Cleric spell.

The registry's `spell_class_identity` and `casting_ability` fields are separate. If a rules interpretation is unresolved, retain a source note and an explicit unresolved status instead of inferring.

## 4. Any-list choices, multiple lists, and filters

`eligible_lists.mode` is either:
- `specific_class_lists`: a non-empty unique set of canonical class IDs;
- `any_class_list`: an empty class-ID array, meaning the resolver may inspect all eligible class lists represented by the supported catalogue.

`eligible_lists.binding` defines whether all selections share a single selected class list or whether each selection may use an independent list.

Required patterns:
- Magic Initiate: selected from one of Bard, Cleric, Druid, Sorcerer, Warlock, Wizard; two cantrips share the same selected list.
- Pact of the Tome: any class list; three cantrips may come from different lists.
- Death Domain Reaper: any class list, filtered to Necromancy.
- Spell Sniper: selected from one of six 2014 class lists and must require an attack roll.

The registry also holds selection count, class-level progression, spell-level filter, mandatory spell IDs, and casting/identity rules. The Magic Initiate registry item represents only the two cantrips in this 43-cantrip audit; its level-1 spell choice is outside the current inventory.

## 5. Versioned feature registry

Files:
- `SPELLS/access-features.json` (dataset version 1.0.0).
- `SPELLS/schema/access-feature.schema.1.0.0.json` (registry schema version 1.0.0).

The registry contains 14 initial features:
1. Eldritch Knight spellcasting cantrips.
2. Arcane Trickster spellcasting cantrips.
3. Circle of the Land Bonus Cantrip.
4. Nature Domain Acolyte of Nature.
5. Light Domain Bonus Cantrip.
6. Arcana Domain Arcane Initiate.
7. Pact of the Tome.
8. Death Domain Reaper.
9. High Elf Cantrip.
10. Drow Magic.
11. Tiefling Infernal Legacy.
12. Forest Gnome Natural Illusionist.
13. Magic Initiate (2014).
14. Spell Sniper (2014).

Every record stores the owner route, acquisition kind/level, access type, fixed grant or list choice, selection count and progression, list selectors, list-binding behavior, level/school/attack filters, required spell IDs, spell-class identity, casting-ability rule, and primary/errata sources.

Individual spell rows reference stable feature IDs. Feature-wide selection rules are not duplicated into every spell record.

## 6. Runtime adapter boundary

The application adapter must retain canonical `access[]`, `effects[]`, and `automation[]` losslessly. Legacy `classes[]` and `subclasses[]` are compatibility projections only, not the authoritative feature resolver.

The resolver evaluates:
1. character's owner route (class/subclass/race/feat);
2. whether the referenced feature is present;
3. the feature registry's selection rules;
4. eligible source list(s) and filters;
5. character-specific selected list, spell, and casting-ability choices.

Character choices remain in character persistence, never the global spell catalogue. Access does not automatically learn or prepare a spell.

## 7. Validation

Run both types separately:
- Actual JSON Schema validation: Python `jsonschema` Draft 2020-12 validator, or equivalent AJV 2020-12.
- Custom semantic tests: registry foreign-key references, owner-route equality, list-mode/list-ID consistency, shared vs independent list selection, class identity, casting ability, spell filters, and mandatory spell constraints.

Commands:
```bash
python -m pip install -r SPELLS/tests/requirements-validation.txt
python SPELLS/tests/validate_json_schema_1_2_0.py
python SPELLS/tests/validate_access_semantics_1_2_0.py
```

These commands validate proposal artifacts only. They do not validate app runtime behavior and do not assert that the 43 canonical spell records have been authored.


### Verified run result (proposal snapshot)

GitHub Actions run: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50573825151  
Validated commit: `d20a6606096210110806a74258d74e76ee39bf81`

- Draft 2020-12 schema meta-checks: 2/2 passed.
- Feature registry validation: 14 records passed.
- Access examples: 14/14 passed.
- Access-entry fixtures: 14 positive, 10 negative, all expected outcomes passed.
- Custom semantic vectors: 13/13 selection and 3/3 feature reference/owner tests passed.

This run validates the proposal snapshot only. It does not approve the schema, create the 43 full spell records, or test application runtime compatibility.
