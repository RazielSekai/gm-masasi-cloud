# Level-0 Spell Source Verification Plan (Historical)

**Status:** Superseded by `SPELLS/PRODUCTION_PLAN_2014.md` on 2026-12-20.  
**Accepted production schema:** 1.2.0.  
**Current index:** 460 Kanguen 5eTürkçe 1.44.0 spell records, levels 0–9.  
**Current first production batch:** `SPELLS/batches/batch-001-phb-cantrips.json`.

The original plan below captured the first 43-cantrip pilot and remains for provenance. Its narrow 43-record boundary and “schema proposal / authoring on hold” status are no longer current. Do not use it as the production scope or current approval state.

See:
- `SPELLS/PRODUCTION_PLAN_2014.md`
- `SPELLS/inventory/catalogue-inventory-2014-kanguen-1.44.0.json`
- `SPELLS/inventory/application-catalogue-reconciliation.json`
- `PROJECT/RESEARCH_HANDOFF_BATCH_001_AND_FULL_INVENTORY.md`

---

# Level-0 Spell Source Verification and Schema 1.2.0 Proposal Plan

**Prepared:** 2026-12-20  
**Ruleset:** D&D 5e (2014)  
**Research branch:** research/spell-library  
**PR:** #2 (open, draft, not merged)  
**Current schema proposal:** 1.2.0 (not approved)  
**Main Developer decision:** PR #2 comment 7879315135  
**Status:** Source and access planning; no full canonical spell records authored.

## 1. Live project boundary

The Main Developer confirmed that the first spell-record inventory is exactly the 43 cantrips present in the Kanguen PHB (2014), XGE, and SCAG source files. Other official 2014 books may be cited for feature access rules, including DMG Death Domain Reaper. Do not add 2024 rules, UA, or other spell-source supplements to this 43-record task.

PR #2 must remain draft and unmerged until the Main Developer explicitly accepts the schema and adapter boundary.

## 2. Revalidated inventory

| Source | Cantrips |
|---|---:|
| PHB (2014) | 27 |
| XGE | 12 |
| SCAG | 4 |
| Total | 43 |

Raw source blob SHAs:
- PHB: 770575ed2a44c7d1330b597459cb7b3fb348833b
- XGE: 4e941ed1697a619e0cb3f84ca7eebca2c4296190
- SCAG: 798b33b014da8bf0f6f36eaf321e0264c50bfdbf

The Kanguen index reports version 5eTürkçe 1.44.0. All 43 records are level 0, with 43 distinct English names, 43 generated unique IDs, and no unmapped direct class-list IDs. The raw source files have no stable spell ID; inventory IDs are derived from canonical English names.

The source class-list occurrences (overlapping totals) are Bard 12, Cleric 9, Druid 18, Sorcerer 28, Warlock 19, Wizard 29. The inventory does not yet encode all subclass/race/feat acquisition routes.

## 3. Source provenance

Every future canonical spell record separates:
1. primary_rule: printed 2014 book/page/section;
2. translation_reference: Kanguen file/version/blob SHA;
3. errata: official correction, independently identified;
4. rules_clarification: official clarification, where relevant.

Kanguen's translation is not a primary rules authority. A 2024 revision must not overwrite 2014 wording.

## 4. Known mechanical/source audit items

Carry forward the earlier discrepancies:
- Chill Touch: undead disadvantage affects attacks against the caster only; hit also blocks HP recovery until the caster's next turn begins.
- Dancing Lights: bonus-action movement up to 60 feet, 120-foot overall range, 20-foot light-to-light spacing, dim light in a 10-foot radius.
- Create Bonfire: translated entry omits ignition of flammable unattended objects in the area; retain a separate object_ignition effect.
- Magic Stone: attack modifier and damage modifier are separate; magic ends after the attack roll even on a miss.
- Mold Earth: maximum two simultaneous non-instantaneous effects.
- SCAG blade cantrips: official errata overrides old Kanguen range, components, material requirement and duration. Preserve base-book locator and errata separately.
- Acid Splash: PHB errata says the selected target creature(s) must be visible to the caster.

General checks:
- Cantrip damage scaling uses total character level, not class level.
- Distinguish damage type from damage dice.
- Multiple duration entries in source JSON may be alternatives; inspect spell text before normalizing.
- Spell source book is distinct from the source label attached to a class-list membership.

## 5. Feature access routes for the 43-spell inventory

The versioned feature registry currently covers these 14 access mechanisms:

| Feature | Selection/grant |
|---|---|
| Eldritch Knight (Fighter, PHB p. 75) | Wizard cantrips; 2 initially, +1 at Fighter level 10 |
| Arcane Trickster (Rogue, PHB p. 98) | Wizard cantrips; Mage Hand mandatory; 3 initially, +1 at Rogue level 10 |
| Circle of the Land (Druid, PHB p. 68) | One additional Druid cantrip |
| Nature Domain (Cleric, PHB p. 62 + errata) | One Druid cantrip; counts as Cleric cantrip |
| Light Domain (Cleric, PHB p. 61 + errata) | Fixed Light cantrip grant |
| Arcana Domain (Cleric, SCAG p. 125) | Two Wizard cantrips; count as Cleric cantrips |
| Pact of the Tome (Warlock, PHB p. 108 + errata) | Three cantrips from any class list; each may use a different list; off-list choices count as Warlock spells |
| Death Domain Reaper (Cleric, DMG p. 96) | One Necromancy cantrip from any class list; resulting spell identity remains unresolved as instructed |
| High Elf (PHB p. 23) | One Wizard-list cantrip; Intelligence |
| Drow Magic (PHB p. 24) | Fixed Dancing Lights grant; Charisma |
| Tiefling Infernal Legacy (PHB p. 43) | Fixed Thaumaturgy grant; Charisma |
| Forest Gnome Natural Illusionist (PHB p. 37) | Fixed Minor Illusion grant; Intelligence |
| Magic Initiate (2014, PHB p. 168) | Two cantrips from one selected class list; shared-list constraint |
| Spell Sniper (2014, PHB p. 170) | One cantrip from an eligible class list; must require an attack roll |

Feature-level constraints are stored in SPELLS/access-features.json rather than duplicated into each spell record. The list-source identity, resulting spell-class identity, and casting ability are distinct properties.

## 6. Schema 1.2.0 proposal

The 1.2.0 proposal preserves exactly 20 spell-record top-level fields. It does not change the old 1.1.0 schema file.

Access-entry changes:
- eligible_list_mode: not_applicable, specific_class_lists, any_class_list.
- eligible_list_class_ids: unique canonical class IDs; specific lists require at least one ID; any-list and not-applicable require an empty array.
- Racial selection: scope=race, race_id, feature_id, access_type=feature_choice.
- Fixed racial grant: scope=race, access_type=racial, not_applicable source list.
- Feature-mediated grants/choices require a stable feature registry reference.

Registry selection structures:
- count and class-level progression;
- selected class list(s) or any-class-list;
- list-binding mode (same chosen list for all selections or independent list per choice);
- spell-level range;
- school and attack-roll filters;
- mandatory spell IDs;
- resulting spell-class identity;
- casting ability;
- owner route, acquisition level, fixed grants, sources and errata.

Examples:
- Nature Domain: Druid source list, Cleric resulting spell identity.
- Pact of the Tome: any class list, independent list per chosen cantrip, Warlock resulting spell identity.
- High Elf: Wizard source list, Intelligence casting ability.
- Death Domain Reaper: any class list, Necromancy-only filter, unresolved resulting spell identity.
- Magic Initiate: one source class list shared by both cantrips.
- Spell Sniper: attack-roll filter.
- Arcane Trickster: mandatory Mage Hand.

The schema remains a proposal. It cannot be treated as approved until the Main Developer confirms the adapter boundary.

## 7. Source locator correction log

During the implementation pass:
- Arcana Domain / Arcane Initiate was corrected from SCAG p. 106 to SCAG p. 125.
- High Elf Cantrip was corrected to PHB p. 23.
- Death Domain Reaper remains DMG p. 96.

Primary rulebook locators, Kanguen translation references, and errata must remain separate. Page locators should be checked against the printed book before canonical spell-record batches.

## 8. Test plan and current status

JSON Schema validation and semantic validation are separate:
- Draft 2020-12 validator: checks both schema documents, feature registry data, access examples, and positive/negative access fixtures.
- Custom semantic harness: checks feature IDs, owner-route equality, list-source semantics, resulting identity, casting ability, selection counts/progression, list binding, school/attack filters, mandatory spells, and spell-to-class-list membership.

The first GitHub Actions attempt installed jsonschema 4.26.0 but failed before validation due incorrect path resolution (schema/ instead of SPELLS/schema/). Both validator paths have been corrected. A successful post-fix execution has not yet been confirmed; this plan does not mark tests as passed.

No app runtime tests are performed by the research branch.

## 9. Proposed production batches after schema approval

| Batch | Source | Count | Contents |
|---|---|---:|---|
| 1 | PHB | 9 | Acid Splash, Blade Ward, Chill Touch, Dancing Lights, Druidcraft, Eldritch Blast, Fire Bolt, Friends, Guidance |
| 2 | PHB | 9 | Light, Mage Hand, Mending, Message, Minor Illusion, Poison Spray, Prestidigitation, Produce Flame, Ray of Frost |
| 3 | PHB | 9 | Resistance, Sacred Flame, Shillelagh, Shocking Grasp, Spare the Dying, Thaumaturgy, Thorn Whip, True Strike, Vicious Mockery |
| 4 | XGE + SCAG | 8 | Control Flames, Create Bonfire, Frostbite, Gust, Infestation, Magic Stone, Booming Blade, Green-Flame Blade |
| 5 | XGE + SCAG | 8 | Mold Earth, Primal Savagery, Shape Water, Thunderclap, Toll the Dead, Word of Radiance, Lightning Lure, Sword Burst |

Every batch must pass JSON parsing, actual JSON Schema validation, field-evidence coverage, class/access semantics, source provenance, unique IDs, and effect/automation mapping. Maximum batch size is 15; normal batch size is 5–10.

## 10. Hold points

Until explicit Main Developer approval:
- Do not author the 43 full canonical records.
- Do not treat schema 1.2.0 as accepted.
- Do not modify the main application HTML/JS.
- Do not merge PR #2.
- Continue only with schema proposal QA, source checking, and documented corrections on research/spell-library.

**Current status:** 43-entry inventory is verified; feature-access registry 1.0.0 is a proposal dataset; schema 1.2.0 is a proposal; canonical spell record authoring remains on hold.


## 11. Completed validation run

GitHub Actions run: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50573825151

- Run ID: 50573825151
- Checked-out commit: d20a6606096210110806a74258d74e76ee39bf81
- Conclusion: success
- Actual JSON Schema Draft 2020-12: 2/2 schema meta-checks; feature registry valid (14 records); access examples 14/14; access fixture outcomes 24/24 (14 positive, 10 negative).
- Custom semantics: selection vectors 13/13 (6 positive, 7 negative); registry reference/owner vectors 3/3.
- Custom assertions cover inventory boundary, selected spell membership in selected class list, feature owner route, resulting spell identity, casting ability, shared/independent list binding, any-list mode, filters, mandatory Mage Hand, fixed-grant references, and selection count/progression.
- These are data/schema tests only. No app runtime/integration test was run.

The run checks commit d20a660. Any commits after that SHA require another run before the newer HEAD can be called validated.
