# Level-0 Spell Source Verification and Production Plan

**Prepared:** 2026-12-20  
**Ruleset:** D&D 5e (2014)  
**Research branch:** `research/spell-library`  
**PR:** #2 (draft; not merged)  
**Schema under review:** 1.1.0  
**Status:** Planning and source-boundary review only. No canonical spell records authored.

## 1. Verified repository state

Live GitHub PR metadata at review time:

- Repository: `RazielSekai/gm-masasi-cloud`
- PR #2: `[DRAFT] Add spell research schema and level-0 source audit`
- Base: `main`
- Head: `research/spell-library`
- Head commit: `73d2742124740c3b20b3ac203db2f4105a65b3c7`
- State: open
- Draft: true
- Merged: false
- Changed files: 7
- Main application contract commit: `9cebd16f6e599e11bb998595f6c814282e4bf8e1`

The latest PR conversation contains the main developer's requested changes and the research response reporting schema 1.1.0. No later main-developer approval comment was present in the retrieved PR conversation. Schema 1.1.0 therefore remains **under review**, not approved.

### Files inspected

1. `SPELLS/level-00/inventory.json`
2. `SPELLS/SOURCE_AUDIT.md`
3. `SPELLS/schema/spell.schema.json`
4. `SPELLS/schema/README.md`
5. `SPELLS/examples/cantrip_examples.json`
6. `SPELLS/tests/access-entry-cases.json`
7. `PROJECT/PROJECT_STATE.md`
8. `COORDINATION/APPLICATION_SPELL_CONTRACT.md` on `main)
9. Current PR metadata, changed filenames, and all PR conversation comments.
10. Current Kanguen raw source JSON files and the Kanguen version index.

No HTML or JavaScript application file was opened for editing or changed.

## 2. Inventory verification

The current inventory contains exactly 43 level-0 spells:

| Source book | Count | Inventory page span |
|---|---:|---|
| Player's Handbook (2014) | 27 | pp. 211–285 |
| Xanathar's Guide to Everything | 12 | pp. 152–171 |
| Sword Coast Adventurer's Guide | 4 | pp. 142–143 |
| **Total** | **43** | — |

A fresh fetch of the three Kanguen raw files returned the same blob SHAs already recorded in the inventory:

- PHB: `770575ed2a44c7d1330b597459cb7b3fb348833b`
- XGE: `4e941ed1697a619e0cb3f84ca7eebca2c4296190`
- SCAG: `798b33b014da8bf0f6f36eaf321e0264c50bfdbf`

The Kanguen index still reports version **5eTürkçe 1.44.0**.

Machine-counted inventory checks:

- 43 records; all have spell level 0.
- 43 distinct English names.
- 0 duplicate English names.
- 43 unique generated IDs; 0 ID collisions.
- 0 unmapped source class IDs.
- No stable spell ID exists in the raw source files; inventory IDs are generated from canonical English names.
- Base class-list occurrence counts (these overlap and are not unique-spell totals): Bard 12, Cleric 9, Druid 18, Sorcerer 28, Warlock 19, Wizard 29.
- No direct base-list entries for Barbarian, Fighter, Monk, Paladin, Ranger, or Rogue occur in these source files.

The last point does **not** mean those classes/subclasses cannot obtain some of these spells through features. The inventory currently records class-list metadata; it is not a complete class/subclass/race/feat access matrix.

### Important scope boundary

The 43 records are the level-0 entries in the three Kanguen files PHB, XGE, and SCAG. This is a verified inventory of that defined source set, **not proof that it is the complete cantrip corpus across every official 2014-era 5e supplement**. The main developer should confirm whether the first catalogue release is intentionally limited to these three books. Do not silently add 2024 rules, Unearthed Arcana, Eberron/Tasha's material, or later class lists to this 43-record task.

## 3. Source hierarchy and provenance rules

For each spell, keep these provenance roles separate:

1. **`primary_rule`** — printed 2014 rulebook, book title, and printed page/section.
2. **`translation_reference`** — Kanguen 5eTürkçe 1.44.0 record, source file, page metadata, raw blob SHA, and source URL.
3. **`errata`** — official Wizards correction, with its version/date/locator.
4. **`rules_clarification`** — official clarification where needed; do not present an interpretation as errata.

A public D&D Beyond legacy spell page can help cross-check the 2014 spell record, but it is not a substitute for recording the printed book/page. A 2024 spell page or updated 2024 wording must not overwrite the 2014 record.

### Official source checks already located

- The D&D Beyond PHB (2014) Sage Advice & Errata page lists a PHB erratum for **Acid Splash** (p. 211): the one- or two-creature target options specify creatures the caster can see.
- The same PHB errata page includes access-relevant text for **Cleric Bonus Cantrip** (p. 61), **Acolyte of Nature** (p. 62), **Druid Bonus Cantrip** (p. 68), and **Pact of the Tome** (p. 108).
- The PHB errata page clarifies that cantrip scaling is based on total character level, not a particular class level.
- The D&D Beyond SCAG errata text reproduces the adjusted text for Booming Blade and Green-Flame Blade, and updates the range/target text for Lightning Lure and Sword Burst.
- The D&D Beyond XGE errata page currently lists corrections for other XGE material; no cantrip entry was found in the retrieved list. This is a preliminary search result, not a substitute for checking the applicable printing and spell entry during each batch.

Useful source locators:

- PHB errata: https://www.dndbeyond.com/sources/dnd/sae/players-handbook-2014
- XGE errata: https://www.dndbeyond.com/sources/dnd/sae/xanathars-guide-to-everything
- SCAG errata: https://www.dndbeyond.com/sources/dnd/sae/sword-coast-adventurers-guide
- 2014 Basic Rules spell lists: https://www.dndbeyond.com/sources/dnd/basic-rules-2014/spells
- 2014 Basic Rules classes: https://www.dndbeyond.com/sources/dnd/basic-rules-2014/classes
- 2014 Basic Rules races: https://www.dndbeyond.com/sources/dnd/basic-rules-2014/races

## 4. Known mechanical/source review items

These are audit items to carry into the per-spell review. They are not assertions that the 43 records have already been fully re-authored or mechanically verified.

### Previously recorded in SOURCE_AUDIT.md

- **Chill Touch:** undead disadvantage applies to the undead target's attack rolls against the caster, not all attack rolls; the target cannot regain hit points until the start of the caster's next turn.
- **Dancing Lights:** retain the bonus-action move of up to 60 feet, the 120-foot spell-range limit, the 20-foot inter-light spacing rule, and dim light in a 10-foot radius.
- **Create Bonfire:** the translated record omits ignition of flammable objects in the area that are not worn or carried; model this as a separate effect.
- **Magic Stone:** separate the caster's spellcasting-ability modifier used for the attack from the damage modifier; the stone's magic ends after the attack roll whether it hits or misses.
- **Mold Earth:** retain the limit of two simultaneous non-instantaneous effects.
- **SCAG blade cantrips:** official errata overrides older Kanguen range, component, material, and duration values. Preserve base-book and errata locators separately. Green-Flame Blade's inventory page metadata (p. 143) and the errata page heading (p. 142) must not be silently collapsed into one locator.

### Additional PHB errata item found during this review

- **Acid Splash:** explicitly check the visible-creature requirement for both target-count options against the Kanguen entry and encode the correct target restrictions.

### General rules that affect multiple records

- Cantrip damage scaling uses total character level, not class level.
- PHB errata clarifies that a hand used for somatic components can also be the hand accessing material components or holding a spellcasting focus (when the rule's conditions apply).
- Multiple durations in a Kanguen array may represent alternative modes/effects; do not flatten them into one duration without checking the description.
- Kanguen `damageInflict` values are damage types, not damage dice formulas. Keep `damage.dice` separate.
- Raw class metadata inside `classes.fromClassList[].source` may identify the source of the class-list definition (often PHB), not the book that introduced the spell. Keep this distinct from the spell's own `source` field.

## 5. Access audit: known routes that must be investigated

The next source pass must distinguish a spell's direct class-list membership from a route that lets a character choose or receive it through a class feature, subclass, race, or feat.

Known routes to verify against their primary printed sources:

| Owner / feature | Choice or grant | Review implication |
|---|---|---|
| Eldritch Knight (Fighter, PHB p. 75) | Cantrips chosen from Wizard list | Feature choice, not a direct Fighter list |
| Arcane Trickster (Rogue, PHB p. 98) | Cantrips chosen from Wizard list; Mage Hand has a mandatory selection rule | Feature choice plus a required-choice constraint |
| Circle of the Land (Druid, PHB p. 68) | One additional Druid cantrip | Subclass feature choice |
| Nature Domain / Acolyte of Nature (Cleric, PHB p. 62) | One Druid cantrip; PHB errata says it counts as a Cleric cantrip for the character | Selection list and resulting spell identity differ |
| Light Domain / Bonus Cantrip (Cleric, PHB p. 61) | Light cantrip is granted | Direct subclass feature grant |
| Pact of the Tome (Warlock, PHB p. 108) | Three cantrips from any class list; if not on Warlock list, they are Warlock spells for the character | Multi-list selection and resulting spell identity differ |
| High Elf (PHB p. 23) | One chosen cantrip from Wizard list | Race-owned feature choice |
| Drow (PHB p. 24) | Dancing Lights | Direct racial spell grant |
| Tiefling / Infernal Legacy (PHB p. 43) | Thaumaturgy | Direct racial spell grant; verify rest wording against errata |
| Forest Gnome (PHB gnome traits) | Minor Illusion | Direct racial spell grant; confirm exact printed locator in source pass |
| Arcana Domain (Cleric, SCAG) | Wizard cantrip choices through Arcane Initiate | Verify exact feature wording/page and resulting spell identity in SCAG |
| Death Domain / Reaper (Cleric, DMG) | One Necromancy cantrip from any spell list | Verify primary DMG text and whether the current access model can represent the any-list + school restriction losslessly |

General feats such as **Magic Initiate** and **Spell Sniper** may also create spell-selection routes. Confirm whether catalogue access is intended to include general feats, or whether the catalogue is restricted to class/subclass/race features and the feat system resolves its own list selection.

The listed routes are a research checklist, not a claim that all have already been added to individual spell records. Each route must be checked for feature level, list restriction, fixed versus chosen spell, replacement rules, casting ability, and whether the acquired spell counts as a spell of the owner class.

## 6. Schema 1.1.0 questions requiring the main developer's decision

No schema change is made in this plan. The following model limitations need a joint decision before bulk authoring:

1. **Race-owned list choice:** current 1.1.0 `feature_choice` permits `scope=class|subclass|feature`, while `scope=race` requires `feature_id=null`. This cannot encode the High Elf's chosen Wizard cantrip as a race-owned feature choice. Decide whether race scope should permit an identified feature choice.
2. **Source list versus resulting spell identity:** Nature Domain and Pact of the Tome illustrate that a spell can be selected from one class list but count as a spell of the owner class for the character. Decide whether this needs an explicit field (for example, a resulting/casting class identity) or a documented lossless runtime derivation.
3. **Any-list features:** Pact of the Tome and Death Domain Reaper allow choices from any class spell list. Decide whether authors should emit one `feature_choice` row per eligible originating class list, or whether the schema needs a more general list-selector representation. Reaper also has a Necromancy-school filter.
4. **Required selection constraints:** Arcane Trickster's Mage Hand requirement is more specific than generic Wizard-list choice. Decide where mandatory/limited choice constraints belong so the resolver can distinguish fixed choices from unrestricted selection.
5. **Catalogue access scope:** decide whether general feats (Magic Initiate, Spell Sniper, etc.) are represented in each spell's `access[]`, or are resolved only by a separate feat/character-choice subsystem.
6. **Supported source scope:** confirm whether this initial 43-spell release is limited to PHB/XGE/SCAG and the 12 canonical classes in the application contract. The current contract class enum does not include Artificer; the 43-record inventory has no Artificer list rows.

These are contract decisions, not permission for the research branch to modify schema 1.1.0 unilaterally.

## 7. Per-spell verification checklist

For each of the 43 spells, verify and record:

1. Canonical English name, Turkish name, spell level, school, and stable ID.
2. Primary book and printed page/section.
3. Kanguen file, page metadata, source version, and blob SHA.
4. Applicable official errata and official clarifications, separately sourced.
5. Direct class lists using canonical app IDs.
6. Feature routes: subclass, race, class feature, and (if approved) feat access.
7. Casting time, including reaction trigger or bonus-action timing.
8. Range, target count, shape, area size, visibility, and geometry.
9. Verbal/somatic/material components; material description, cost, consumption, and hand/focus constraints.
10. Duration alternatives, concentration, end conditions, and any one-shot/use-count expiration.
11. All independent effects, attack/save outcomes, damage formula/type, healing, conditions, object/terrain changes, movement, and scaling.
12. Event subscriptions and target roles as typed values; Turkish display text remains non-authoritative for resolver logic.
13. A/B/C/D automation tier per effect, based on rules determinism rather than current application implementation.
14. Field evidence/status map and unresolved uncertainties.

## 8. Proposed post-approval production batches

After explicit schema/adapter approval only, use five auditable batches. This grouping keeps records between 8 and 9 per batch and preserves the PHB/XGE/SCAG inventory boundary:

| Batch | Source | Count | Proposed contents |
|---|---|---:|---|
| 1 | PHB | 9 | Acid Splash, Blade Ward, Chill Touch, Dancing Lights, Druidcraft, Eldritch Blast, Fire Bolt, Friends, Guidance |
| 2 | PHB | 9 | Light, Mage Hand, Mending, Message, Minor Illusion, Poison Spray, Prestidigitation, Produce Flame, Ray of Frost |
| 3 | PHB | 9 | Resistance, Sacred Flame, Shillelagh, Shocking Grasp, Spare the Dying, Thaumaturgy, Thorn Whip, True Strike, Vicious Mockery |
| 4 | XGE + SCAG | 8 | Control Flames, Create Bonfire, Frostbite, Gust, Infestation, Magic Stone, Booming Blade, Green-Flame Blade |
| 5 | XGE + SCAG | 8 | Mold Earth, Primal Savagery, Shape Water, Thunderclap, Toll the Dead, Word of Radiance, Lightning Lure, Sword Burst |

Every batch must independently pass JSON parsing, formal JSON Schema validation using an agreed validator, exact field/evidence coverage, access semantics, source provenance, unique IDs, and one-to-one effect/automation ID checks. Runtime integration remains the main developer's responsibility.

## 9. Explicit hold points

Until the main developer resolves the schema questions and explicitly approves the adapter boundary:

- Do not modify `spell.schema.json`.
- Do not modify the three example records to anticipate an unapproved contract.
- Do not author any of the 43 canonical spell records.
- Do not merge PR #2.
- Do not modify application HTML/JavaScript.
- Continue source research and discrepancy logging only, on `research/spell-library`.

**Current result:** inventory integrity is re-confirmed; the source-verification plan is documented; canonical 43-record authoring remains on hold.
