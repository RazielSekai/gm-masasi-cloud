# Access Feature Schema 1.1.0 — Design Proposal

**Status:** design-only; not approved for canonical access records or migration  
**Ruleset:** D&D 5e (2014) only  
**Refresh baseline:** `main` HEAD `2eaa599c56084efde564ec3e9436d992f0eff288` (2026-12-31)  
**Original research branch:** `research/access-schema-1.1-design`

## 1. Decision summary

Schema 1.1.0 is an additive proposal to solve the five blockers documented in `SPELLS/inventory/level-01-access-audit-schema-gap.md`. It does not edit that report, the accepted spell schema 1.2.0, any of the 43 cantrip records, the old 1.0.0 feature schema, or the old feature registry.

The proposal treats three independent dimensions as separate data:

1. **Feature owner:** who grants the route (class, subclass, race, or feat/feature).
2. **Selected source list:** which class list a chosen spell must come from.
3. **Resulting spell-class identity:** which class, if any, the rules explicitly say the selected/granted spell is associated with.

The third dimension may remain `unresolved`; it is never inferred merely from the owner or selected list.

## 2. Selection groups: 2 restricted + 1 unrestricted

Each feature has `selection_total` and `selection_groups[]`. A group carries its own count, selected class-list constraints, spell-level bounds, school/ritual/attack-roll filters, and casting profile. This permits a single feature to express multiple independent choice pools.

| Feature | Source | Group A | Group B |
|---|---|---|---|
| Eldritch Knight | PHB 2014 p.75 | 2 first-level Wizard-list spells, Abjuration or Evocation | 1 first-level Wizard-list spell, any school |
| Arcane Trickster | PHB 2014 p.98 | 2 first-level Wizard-list spells, Enchantment or Illusion | 1 first-level Wizard-list spell, any school |

The two group counts must sum to `selection_total`. A choice in the unrestricted group does not relax the restricted group's filter. Source-list class identity is recorded as Wizard because both PHB features expressly describe the choices as Wizard spells; the owner remains Fighter/Rogue.

## 3. Class identifiers and Artificer source perimeter

`Artificer` is added as a distinct 2014 class identifier. It must not be aliased to Wizard or any other core class.

- **Artificer class:** Tasha's Cauldron of Everything (2020), pp.9–14.
- **Artificer Initiate:** Tasha's Cauldron of Everything (2020), p.79.
- **Open-source status:** outside SRD 5.1. Tasha's content does not gain SRD 5.1 / CC-BY-4.0 coverage by being modelled in this schema.
- **Reason to represent it:** Artificer Initiate expressly selects a 1st-level spell from the Artificer spell list and specifies Intelligence. The proposal therefore needs a distinct list identifier to represent the printed 2014 feature faithfully.
- **Catalogue boundary:** Artificer is not part of the current 460-row Kanguen PHB/XGE/SCAG index. This is an optional TCoE 2014 supplement access-route exception only; it does not add TCoE spells to the current indexed inventory or imply app/runtime support.

Artificer Initiate's `spell_class_identity` is `unresolved`: p.79 names the Artificer list and casting ability but does not expressly state that the result is an Artificer class spell. Its selected-list provenance remains Artificer. The two choice groups also preserve its cantrip choice separately from its first-level spell choice. Only the first-level choice has the feat's once-per-long-rest free cast; spell-slot casting is separately allowed.

## 4. Acquisition and availability triggers

`acquisition` represents when the feature itself is gained. `availability_trigger` represents a later threshold before a specific spell becomes available.

| Trigger | Required data | Example |
|---|---|---|
| `class_level` | class_id + level | Eldritch Knight at Fighter 3 (PHB 75) |
| `character_level` | level; class_id must be null | Tiefling Hellish Rebuke at character level 3 (PHB 43) |
| `character_creation` | no class_id or level | Drow racial trait acquired at character creation (PHB 24) |
| `feat_selection` | feat_id; no class_id or level | Artificer Initiate (TCoE 79), Ritual Caster (PHB 169) |

The Drow example intentionally combines `character_creation` acquisition with a `character_level` 3 spell-availability trigger. This prevents character level 3 from being misread as Drow or class level 3.

## 5. Casting routes: independent resource paths

The old `casting.slot_casting_allowed` boolean is removed from the 1.1 proposal. Its feature-level and selection-group copies could contradict one another and required an implicit precedence rule.

The replacement is `casting_routes[]`:

- `at_will`: repeatable cantrip route with no feature-use counter and no spell-slot expenditure.
- `limited_free_cast`: a route whose own `use_limit` and `recharge` govern only casts made through this route.
- `spell_slot`: a separate route paid from the character's available spell slots; it carries no `use_limit` or `recharge` from the feature.
- `ritual`: a ritual route, kept distinct from an ordinary spell-slot route.

**Scope / no-precedence rule:** a feature with `selection_groups[]` must keep feature-level `casting_routes[]` empty. Every selection group declares its own route list. A feature without selection groups may declare feature-level routes for its `fixed_spell_ids`. There is no inheritance between feature and group levels. The legacy `casting` object is rejected by `additionalProperties: false`.

### Artificer Initiate (TCoE 2020 p.79)

The first-level spell selection group has exactly two independent routes:

| Route | Type | Limit | Recharge | Effect |
|---|---|---|---|---|
| `free_once_per_long_rest` | `limited_free_cast` | 1 per spell | long rest | One cast without spending a spell slot |
| `spell_slot` | `spell_slot` | none in this route | none in this route | Further casts may spend any spell slots the character has |

The free route's counter is not a total-casts counter. After using the free route once, the character may still use the spell-slot route. The two routes are separate resources, not alternatives with a shared count. The cantrip choice is a separate `at_will` route.

JSON Schema requires this route pair for Artificer Initiate, forbids feature-level routes on the same selection feature, and rejects legacy feature/group `casting` booleans. The semantic route test simulates one free cast followed by multiple spell-slot casts in the same recharge cycle, as well as a second free cast before a long rest.

For racial innate spells, a source that states a limited use but does not address a separate spell-slot route gets only the `limited_free_cast` route; no additional slot route is inferred.

## 6. Access behavior and accounting

`access.behaviors[]` supports the six requested meanings. `access.accounting` is separate and explicit.

| Behavior | Semantics | Accounting contract |
|---|---|---|
| `class_list_expansion` | adds eligible spells to a class list only | does not automatically learn or prepare; both limits false |
| `always_prepared` | spell is available without consuming an ordinary preparation choice | `counts_toward_prepared_limit=false` |
| `additional_known_spell` | feature adds a spell known beyond the class's normal known allowance | `counts_toward_known_limit=false` |
| `learned_spell` | the character learns the spell through the feature | known-limit accounting is independently specified |
| `innate_casting` | feature-granted racial/feat casting route | no class known/prepared limit unless a source explicitly says otherwise |
| `ritual_book_entry` | spell is written to a separate ritual book | `ritual_only=true`; not a known/prepared class spell by default |

Specific source-backed safeguards:

- **Warlock expanded list:** PHB 2014 p.109 adds spells to the Warlock list. The official Sage Advice Compendium (2020), Warlock clarification, PDF p.7, states that those spells are not automatically known; a Warlock chooses one when learning a spell of the appropriate level. The schema forces `automatically_learned=false` and `automatically_prepared=false`.
- **Cleric Domain:** PHB 2014 p.58 gives the ordinary preparation rule; Life Domain p.60 supplies domain spells. Domain spells are always prepared and do not count against the ordinary prepared-spell limit. The rule also says a domain spell is a Cleric spell even if it is absent from the Cleric list; the schema stores the resulting identity as Cleric.
- **Ritual Caster:** PHB 2014 p.169 grants a ritual book with two 1st-level ritual spells from one chosen class list. The initial entries require the ritual tag and are represented as `ritual_only=true`.
- **Additional known spell:** Gloom Stalker (XGE 2017 p.42) grants Disguise Self as an additional Ranger spell known which does not count against the Ranger spells-known allowance.
- **Innate casting:** Tiefling Infernal Legacy (PHB 2014 p.43) and Drow Magic (PHB 2014 p.24) show racial routes with character-level unlocks and long-rest use limits.

## 7. Source fields and page references

Every source entry requires `source_id`, `book`, `page`, `url`, `source_version`, `role`, `content_scope`, and `scope_rationale`.

| Schema field / rule | Primary source and page | Purpose |
|---|---|---|
| `owner`, `acquisition.trigger.class_level` | PHB 2014 pp.75, 98, 109; PHB 2014 p.60 | owner and class progression route |
| `selection_groups[]`, group `count`, `eligible_lists`, `spell_level_filter`, `allowed_schools` | PHB 2014 pp.75, 98 | EK/AT 2+1 grouped constraints |
| `class_id=Artificer`, Artificer class exception | TCoE 2020 pp.9–14 | distinct official 2014 class/list identity, outside SRD 5.1 |
| Artificer Initiate list choice, Intelligence, independent free-cast and spell-slot routes | TCoE 2020 p.79 | Artificer feat route |
| `character_creation`, `character_level` | PHB 2014 pp.24, 43 | racial feature gained at creation with later spell unlock |
| `feat_selection` | PHB 2014 p.169; TCoE 2020 p.79 | Ritual Caster and Artificer Initiate |
| `use_limit`, `recharge`, `cast_at_level` | PHB 2014 p.43; PHB 2014 p.24; TCoE 2020 p.79 | racial uses and feature-specific casting |
| `class_list_expansion` | PHB 2014 p.109; Sage Advice Compendium (2020), Warlock clarification, PDF p.7 | list eligibility vs learned spell |
| `always_prepared`, `counts_toward_prepared_limit` | PHB 2014 pp.58, 60 | domain spell preparation accounting |
| `additional_known_spell`, `counts_toward_known_limit` | XGE 2017 p.42 | Gloom Stalker additional Ranger spell |
| `ritual_book_entry`, `ritual_only`, ritual-tag filter | PHB 2014 p.169 | Ritual Caster book semantics |
| `spell_class_identity` | PHB 2014 pp.75, 98, 109; PHB 2014 p.60; TCoE 2020 p.79; PHB 2014 p.169 | explicit identity only; ambiguous identity remains unresolved |
| `casting_ability` | PHB 2014 pp.75, 98, 43; TCoE 2020 p.79; PHB 2014 p.169 | Intelligence, Charisma, or chosen-list ability |

The exact page locators, rule role and content-scope classification are also embedded in each proposed feature's `sources[]`.

## 8. Compatibility and migration notes

- `SPELLS/schema/access-feature.schema.1.0.0.json` is unchanged. It remains the validator for existing 1.0.0 documents.
- The proposal has a new ID and explicit `1.1.0-proposal` status. It does not silently reinterpret or rewrite any existing 1.0.0 feature.
- The 1.1 proposal removes the ambiguous legacy `casting` object and replaces it with route-scoped `casting_routes[]`; legacy feature/group `casting` fields are rejected, not migrated automatically.
- A legacy single `selection` can be mapped to one 1.1 `selection_groups[]` entry with `count=selection.count`; its existing eligible-list, spell-level and filter constraints transfer to that group. This is a design mapping only, not an executed migration.
- A 1.0 `acquisition.kind=class_level` maps to `acquisition.type=class_level`; the owning class ID must be copied explicitly. `character_creation` and `feat_selection` map to same-named trigger types. No legacy field can map to `character_level` without primary-source evidence.
- Existing `spell_class_identity` remains separate from owner/list provenance. The proposal's Artificer class ID is an explicit `outside_srd_5_1` exception; it is not a canonical expansion of the active PHB/XGE/SCAG catalogue and must not be inferred as currently supported by the app.
- Existing per-spell access fragments, canonical feature registry records, and database/app representations are not migrated.
- The accepted `spell.schema.1.2.0.json` and 43 cantrip batch records are unchanged and protected by the existing Git-blob lock.

## 9. General semantic validator

`SPELLS/tests/validate_access_schema_1_1_proposal.py` applies the reusable `validate_feature_semantics()` function to every item in `feature_examples`. It checks unique group IDs, selection count totals, zero-selection rules, selected-source-list identity consistency, owner/acquisition relationships, owner-class identity/ability relationships, route ID uniqueness, and matching `use_limit.scope` / `recharge.pool`. Structurally valid negative semantic fixtures prove these checks work independently of JSON Schema. Artificer Initiate also has route-sequence cases for one free cast per long rest, additional spell-slot casts, and exhaustion of only the free route.

## 10. Approval gate and exclusions

This proposal contains schema design, fixture data, a validator and regression checks only. It does not write canonical access records, create migrations, or change app/runtime/UI/Supabase.

The 72-spell first-level access audit is now present on `main`: 72/72 inventory rows were audited and 56/56 Kanguen subclass hints were individually resolved. Five source-provenance conflicts still require licensed original-print review, and class identity remains unresolved for several feat/ritual routes (including Ritual Caster, Book of Ancient Secrets, Fey/Shadow Touched, Artificer Initiate and Aberrant Dragonmark). This proposal's nine feature fixtures are illustrative schema cases, not canonical access records or a replacement for the completed audit artefacts.

Do not promote this proposal to canonical status or create a migration until the Main Developer explicitly approves the contract and the unresolved source/identity cases. Accepted spell schema 1.2.0 and feature registry 1.0.0 remain authoritative and unchanged; the old research PR #2 is closed as superseded by current `main`.
