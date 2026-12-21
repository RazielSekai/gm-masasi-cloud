# 1st-Level Spell Access Audit — Preflight / Schema Gate

**Status:** `PRELIMINARY_AUDIT_SCHEMA_GATE_BLOCKED`  
**Ruleset:** D&D 5e (2014 rules)  
**Branch:** `research/spell-library`  
**PR:** #2 (must remain open/draft/unmerged)  
**Baseline HEAD:** `236d120da7557d95210d745b118a2c9cfbcde01d`  
**Preflight matrix commit:** `a089d0d2e0ec4e718aa92c32aab9844942e376ef`

## 1. What has actually been produced

- The Kanguen 5eTürkçe 1.44.0 inventory filter returns **72/72** first-level PHB/XGE entries.
- Machine-readable preflight inventory: `SPELLS/inventory/level-01-access-audit-preflight.json`.
- The 72 records preserve canonical IDs, English/Turkish names, spell school, spell source/page, direct class-list IDs and Kanguen's subclass access hints.
- The 72 spell rows contain **56 subclass metadata hints**. Those hints are *not* treated as verified rules; each still needs confirmation against its named primary source.
- No canonical spell records, spell schemas, feature registry, application code, runtime, UI, persistence, or Supabase files were changed.
- This is an inventory and schema-gate report, **not** a completed 72-spell rule audit and **not** a PASS.

## 2. Baseline class-list acquisition semantics

The direct class lists and their normal preparation/learning behaviour must remain separate from feature-derived routes.

| Class | Earliest class level with 1st-level spellcasting | Normal access behaviour | Ability | Primary source |
|---|---:|---|---|---|
| Bard | 1 | Learns spells known | Charisma | PHB 54 |
| Cleric | 1 | Prepares from the Cleric list | Wisdom | PHB 58 |
| Druid | 1 | Prepares from the Druid list | Wisdom | PHB 66 |
| Paladin | 2 | Prepares from the Paladin list | Charisma | PHB 84 |
| Ranger | 2 | Learns spells known | Wisdom | PHB 90 |
| Sorcerer | 1 | Learns spells known | Charisma | PHB 101 |
| Warlock | 1 | Learns spells known through Pact Magic | Charisma | PHB 107 |
| Wizard | 1 | Records spells in a spellbook, then prepares from that book | Intelligence | PHB 114 |

Important cross-checks against the 2014 rules text:
- Cleric domain spells and Paladin oath spells are **always prepared** and do **not** count against their daily prepared-spell limit.
- Warlock expanded spells are added to the Warlock spell list for selection when learning a Warlock spell. They are not automatically learned or prepared.
- Ranger subclass spells marked as additional spells known are not the same as ordinary class-list access.
- A Wizard spellbook entry is not the same state as a prepared spell.

## 3. Kanguen subclass hints requiring primary-source confirmation

The current inventory surfaces these candidate feature routes. The spell-to-feature links are preserved on each of the 72 spell rows in the JSON preflight file. Source pages below identify where the rule must be checked; they do not elevate Kanguen metadata to primary evidence.

| Owner / feature | Kanguen source hint | Rule source / page | Expected behaviour to verify |
|---|---|---|---|
| Cleric — Nature Domain | PHB | PHB 61 | Domain spells, always prepared |
| Cleric — Grave Domain | XGE | XGE 19 | Domain spells, always prepared |
| Cleric — Life Domain | PHB | PHB 60 | Domain spells, always prepared |
| Cleric — Light Domain | PHB | PHB 60 | Domain spells, always prepared |
| Cleric — Trickery Domain | PHB | PHB 63 | Domain spells, always prepared |
| Cleric — Knowledge Domain | PHB | PHB 59 | Domain spells, always prepared |
| Cleric — Arcana Domain | SCAG | SCAG 125 | Domain spells, always prepared; resulting class identity Cleric |
| Cleric — Death Domain | DMG | DMG 96 | Domain spells, always prepared; optional DMG subclass |
| Cleric — Tempest Domain | PHB | PHB 62 | Domain spells, always prepared |
| Cleric — Forge Domain | XGE | XGE 18 | Domain spells, always prepared |
| Cleric — War Domain | PHB | PHB 63 | Domain spells, always prepared |
| Paladin — Oath of Conquest | XGE | XGE 37 | Oath spells, always prepared |
| Paladin — Oath of Vengeance | PHB | PHB 88 | Oath spells, always prepared |
| Paladin — Oath of the Crown | SCAG | SCAG 132 | Oath spells, always prepared |
| Paladin — Oath of the Ancients | PHB | PHB 86 | Oath spells, always prepared |
| Paladin — Oathbreaker | DMG | DMG 97 | Oath spells, always prepared; optional DMG subclass |
| Paladin — Oath of Devotion | PHB | PHB 85 | Oath spells, always prepared |
| Paladin — Oath of Redemption | XGE | XGE 38 | Oath spells, always prepared |
| Warlock — Fiend | PHB | PHB 109 | Expanded list only; no automatic learning/preparation |
| Warlock — Celestial | XGE | XGE 54 | Expanded list only; no automatic learning/preparation |
| Warlock — Great Old One | PHB | PHB 110 | Expanded list only; no automatic learning/preparation |
| Warlock — Archfey | PHB | PHB 108 | Expanded list only; no automatic learning/preparation |
| Warlock — Undying | SCAG | SCAG 139 | Expanded list only; no automatic learning/preparation |
| Warlock — Hexblade | XGE | XGE 55 | Expanded list only; no automatic learning/preparation |
| Ranger — Gloom Stalker | XGE | XGE 42 | Additional Ranger spell known; verify does not count against known limit |
| Ranger — Horizon Walker | XGE | XGE 42 | Additional Ranger spell known; verify does not count against known limit |
| Ranger — Monster Slayer | XGE | XGE 43 | Additional Ranger spell known; verify does not count against known limit |
| Sorcerer — Divine Soul | XGE | XGE 50 | Affinity spell is an additional Sorcerer spell; separate Cleric-list selection route |

### Additional feature routes already identified (not yet written into canonical access records)

| Feature | Source / page | Route and result |
|---|---|---|
| Eldritch Knight | PHB 75 | Fighter 3; three 1st-level Wizard spells: two Abjuration/Evocation and one unrestricted; Intelligence; learned Wizard spells |
| Arcane Trickster | PHB 98 | Rogue 3; three 1st-level Wizard spells: two Enchantment/Illusion and one unrestricted; Intelligence; learned Wizard spells |
| Bard Magical Secrets | PHB 54 | Bard 10; choose from any class list; selected spell becomes a Bard spell; Charisma |
| College of Lore Additional Magical Secrets | PHB 55 | Lore Bard 6; two choices from any class list; spells count as Bard spells but do not count against spells known |
| Divine Soul: Divine Magic | XGE 50 | Sorcerer spell-learning/replacement may select from Cleric or Sorcerer list; selected spell becomes a Sorcerer spell; Charisma |
| Magic Initiate | PHB 168; Sage Advice Compendium, Magic Initiate clarification | One 1st-level spell from same chosen list as two cantrips; list choices are Bard/Cleric/Druid/Sorcerer/Warlock/Wizard; slot use is conditional on the selected class being one of the character's classes |
| Ritual Caster | PHB 169 | Two 1st-level ritual spells from one selected class list; recorded in ritual book; cast as rituals |
| Book of Ancient Secrets | PHB 110 | Warlock 3, Pact of the Tome prerequisite; two 1st-level ritual spells from any class lists, which may differ; stored in Book of Shadows and ritual-only unless learned separately |
| Drow Magic | PHB 24 | Faerie Fire from character level 3; once per long rest; Charisma |
| Infernal Legacy | PHB 43 | Hellish Rebuke from character level 3; cast as a 2nd-level spell; once per long rest; Charisma |
| Firbolg Magic | Volo's Guide to Monsters 107 | Detect Magic and Disguise Self; Wisdom; shared short/long-rest recharge |
| Fire Genasi: Reach to the Blaze | Elemental Evil Player's Companion 8 | Burning Hands from character level 3; 1st-level cast, once per long rest; Constitution |
| Githzerai Psionics | Mordenkainen's Tome of Foes 11 | Shield from character level 3; once per long rest; Intelligence |
| Fey Touched | Tasha's Cauldron of Everything 79 | One 1st-level Divination or Enchantment spell from any class list; choose Intelligence/Wisdom/Charisma; learned plus one free cast per long rest |
| Shadow Touched | Tasha's Cauldron of Everything 80 | One 1st-level Illusion or Necromancy spell from any class list; choose Intelligence/Wisdom/Charisma; learned plus one free cast per long rest |
| Artificer Initiate | Tasha's Cauldron of Everything 79 | One 1st-level Artificer-list spell; Intelligence; learned, one free cast per long rest, spell slots also usable |
| Aberrant Dragonmark | Eberron: Rising from the Last War 52 | One 1st-level Sorcerer-list spell; Constitution; exact resulting class-identity treatment remains to be checked against the original printing/errata |

The racial and feat source books above are source-perimeter exceptions for **access features only**. They do not expand the 72-spell spell-record index beyond PHB/XGE.

## 4. Concrete schema insufficiencies — stop before schema implementation

The existing access-fragment schema is broader than the feature-registry schema. The per-spell `accessEntry.access_type` enum already includes `expanded_list`, `always_prepared`, `known`, `prepared`, `spellbook`, and `ritual_book`. However, `SPELLS/schema/access-feature.schema.1.0.0.json` does not preserve the full operational meaning of several feature types.

### Gap A — mixed selection groups cannot be represented

- Eldritch Knight at Fighter 3 selects three 1st-level Wizard spells: **two** must be Abjuration or Evocation, while **one** may be from any school.
- Arcane Trickster at Rogue 3 selects three 1st-level Wizard spells: **two** must be Enchantment or Illusion, while **one** may be from any school.
- Current `selection.filters.allowed_schools` is one filter shared by the whole selection. It cannot represent the 2+1 grouped constraint without duplicating or distorting the feature.
- Required shape: `selection_groups[]`, each with its own count, list constraints and school filter.

### Gap B — Artificer is absent from the class identifier enum

- Artificer Initiate (TCoE 79) selects a 1st-level spell from the Artificer spell list.
- `classId` in the feature registry schema currently lists only the original 12 classes and excludes `Artificer`.
- The 2014 spell catalogue includes examples such as Absorb Elements (XGE 150) and Alarm/Catapult/Cure Wounds that appear in the 2014 Artificer spell access data. Artificer Initiate therefore cannot be represented as a valid class-list selection under the current enum.
- Required decision: extend class identifiers to Artificer as an explicitly sourced class-list exception, or explicitly exclude Artificer Initiate from this audit. Do not silently map it to Wizard or another class.

### Gap C — character-level spell unlocks are conflated with owner-class levels

- Fire Genasi Burning Hands, Tiefling Hellish Rebuke, and Githzerai Shield unlock at **character level 3**, not at a named class's class level.
- Feature acquisition currently supports `class_level`, `character_creation`, and `feat_selection`; it does not model a character-level threshold.
- Required field: acquisition trigger type `character_level` with threshold. Do not store 3 as an ambiguous generic level.

### Gap D — use cadence and cast-at-level are not structured

- Tiefling Hellish Rebuke is cast as a 2nd-level spell even though the canonical indexed spell is 1st level.
- Drow/Firbolg/Genasi/Githzerai racial spells and the Tasha feat spells have use limits or recharge cadence.
- Existing free-text `notes` is not a safe substitute for structured fields.
- Required fields: `use_limit`, `recharge`, and `cast_at_level` (where distinct from the spell's base level).

### Gap E — access behaviour and accounting need machine-readable state

Examples:
- Fiend `burning hands`: expanded Warlock list; it is **not** automatically learned or prepared.
- Life Domain `bless`: always prepared; it is excluded from the Cleric's normal prepared-spell limit.
- Gloom Stalker `disguise self`: additional Ranger spell known; it does not consume the normal Ranger spells-known allowance.
- Book of Ancient Secrets ritual: stored in a separate ritual book and can only be cast as a ritual through that feature.

The spell-level access enum can label some of these states, but the feature registry does not provide structured accounting such as `counts_toward_prepared_limit`, `counts_toward_known_limit`, `ritual_only`, or `adds_to_class_spell_list_without_granting_known_spell`.

## 5. Required schema decision before implementation

Recommended additive design (do not implement until Kamil approves the schema contract):

1. Add `acquisition.trigger` with `class_level`, `character_level`, `character_creation`, and `feat_selection`; retain explicit `level` only where meaningful.
2. Add `selection_groups[]` so each selected spell group has its own count, class-list set, school/attack filters and binding rules.
3. Add structured `access_behavior` values for `class_list_expansion`, `always_prepared`, `additional_known_spell`, `learned_spell`, `innate_casting`, and `ritual_book_entry`.
4. Add accounting booleans for known/prepared limits and ritual-only casting, plus optional `use_limit`, `recharge`, and `cast_at_level`.
5. Add Artificer as a class-list identity only if the project accepts an explicitly scoped TCoE/Artificer source exception.
6. Preserve the existing class/spell identity separation: a spell chosen from Cleric list by Divine Soul becomes a Sorcerer spell; a Cleric domain spell remains a Cleric spell; a Warlock expanded-list spell becomes eligible on the Warlock list but is not automatically known; racial casting does not get an invented class identity.
7. Keep existing 43 cantrip records and access semantics unchanged. Add regression tests against the exact current cantrip HEAD before migration.

## 6. Unresolved register

| ID | Question | Current safe handling |
|---|---|---|
| U-01 | Does Book of Ancient Secrets assign a resulting class identity or casting ability to cross-class rituals? | `unresolved`; do not mark as Warlock spell or assume Charisma |
| U-02 | Does every selected feat spell become a spell of the source class, or merely a spell selected from that class list? | Preserve selected-list provenance separately; apply Sage Advice to Magic Initiate slot use; no inferred identity for Fey/Shadow Touched |
| U-03 | Can the Artificer list be admitted to the spell access perimeter? | Report as schema blocker; do not map Artificer to one of 12 existing classes |
| U-04 | Are Ravnica guild backgrounds, Eberron Dragonmark spell-list additions and Strixhaven/Dragonlance setting options in this task's feature-source perimeter? | Keep as explicit scope exceptions awaiting Kamil's decision; do not omit silently |
| U-05 | Does the 72-spell inventory contain source-specific duplicate spell entries or Kanguen subclass list omissions? | Verify from raw PHB/XGE source blobs and official feature tables before marking rows complete |
| U-06 | Does each optional/setting subclass require campaign-option gating in addition to spell access? | Preserve source provenance and optional status in the audit; do not imply universal table availability |

## 7. Immediate next steps after schema approval

1. Extend the feature registry schema and spell access fragment additively, including migration compatibility tests.
2. Resolve each of the 56 Kanguen subclass hints against the cited primary book page; add missing official routes even where Kanguen metadata is absent.
3. Add the direct feature routes, racial fixed grants, feats, list-expansion features, spellbook/ritual-book routes and unresolved items to the 72-spell matrix.
4. Add positive and negative tests for every filter class: owner, selected list, resulting spell class, school groups, character/class level, always-prepared accounting, expanded-list non-learning, ritual-only, ability and rest cadence.
5. Re-run both existing GitHub Actions workflows on the exact final HEAD; report actual run IDs and SHA.
6. Re-run the cantrip regression suite; do not merge PR #2.

**No schema migration or canonical access-record write was made in this preflight commit.** The reason is deliberate: the required schema changes are now documented with concrete counterexamples and should be approved before the audit data is normalized into a contract that cannot faithfully express the rules.
