## Level 1–9 Source and Access Audit: Progress Snapshot

**Date:** 2026-12-20  
**Ruleset:** D&D 5e 2014  
**Index scope:** Kanguen 5eTürkçe 1.44.0, PHB/XGE/SCAG only

The current index contains 460 unique entries: PHB 361, XGE 95, SCAG 4. This is not a claim that every official 2014 supplement is indexed. Levels 1–9 account for 417 entries.

| Level | Records | Rows with Kanguen subclass access | Subclass occurrences |
|---:|---:|---:|---:|
| 1 | 72 | 34 | 56 |
| 2 | 71 | 36 | 68 |
| 3 | 62 | 36 | 68 |
| 4 | 45 | 28 | 69 |
| 5 | 58 | 33 | 67 |
| 6 | 44 | 0 | 0 |
| 7 | 24 | 0 | 0 |
| 8 | 22 | 0 | 0 |
| 9 | 19 | 0 | 0 |
| **Total** | **417** | **167** | **328** |

Zero Kanguen subclass rows at levels 6–9 are a metadata coverage gap, not proof of no official subclass access.

## Direct class-list occurrences

A spell can belong to multiple class lists; columns are not additive.

| Level | Bard | Cleric | Druid | Paladin | Ranger | Sorcerer | Warlock | Wizard |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 1 | 22 | 16 | 21 | 16 | 17 | 25 | 12 | 36 |
| 2 | 25 | 17 | 23 | 8 | 14 | 34 | 15 | 45 |
| 3 | 18 | 21 | 17 | 10 | 12 | 28 | 15 | 41 |
| 4 | 9 | 8 | 20 | 7 | 6 | 15 | 9 | 30 |
| 5 | 18 | 15 | 18 | 7 | 6 | 18 | 11 | 36 |
| 6 | 7 | 10 | 16 | 0 | 0 | 16 | 15 | 29 |
| 7 | 10 | 9 | 6 | 0 | 0 | 11 | 6 | 18 |
| 8 | 5 | 4 | 7 | 0 | 0 | 6 | 6 | 17 |
| 9 | 6 | 4 | 4 | 0 | 0 | 7 | 6 | 15 |

## Registry and evidence gaps

The present access-features registry declares level 0 only. Its 14 feature records are a cantrip baseline, not an exhaustive level 1–9 feature registry. Domain/subclass expanded lists, always-prepared grants, racial and feat access must be checked against official 2014 primary sources. Kanguen subclass fields are leads, not complete authority. Legacy damage/save tags are not canonical typed effects.

## Parallel work sequence

1. Levels 1–2: 143 records, verify PHB/XGE locators, direct lists, domains/subclasses, race/feat routes, and errata.
2. Levels 3–5: 165 records, compare expanded and always-prepared lists against printed sources.
3. Levels 6–9: 109 records, independently inspect higher-level access because Kanguen subclass metadata is empty there.
4. Keep official primary sources, errata, and Kanguen translation references in separate roles.

No 2024 rules or Unearthed Arcana are included. Additional official books remain a source-perimeter gap until the app's approved source list is established.


---

## 2026-12-21 research iteration: source-role and access-route semantics

### Revalidated baseline

The 417-record direct class spell-list / single-class progression matrix remains distinct from feature-based acquisition. The canonical batch semantic workflow at baseline HEAD `56a4b7e3ff597ca8ecd95eb48f4670e0dd95fe18` reported **417/417 direct class-level access rows PASS**. This is a structural consistency result against the 460-row Kanguen index and the PHB 2014 single-class slot progression thresholds; it is not a full subclass/race/feat access audit.

### Source-verified access route distinctions

The 2014 class rules distinguish at least these patterns, which must remain separate in the eventual higher-level registry:

| Route pattern | Rule behavior to preserve | Current source evidence |
|---|---|---|
| Cleric domain spells | Gained at specified Cleric levels; always prepared; do not count against daily prepared-spell limit; non-Cleric-list grant still counts as a Cleric spell | PHB 2014 Cleric rules, official D&D Beyond Basic Rules class text |
| Paladin oath spells | Gained at specified Paladin levels; always prepared; do not count against daily prepared-spell limit; non-Paladin-list grant still counts as a Paladin spell | PHB 2014 Paladin rules, official D&D Beyond Basic Rules class text |
| Warlock expanded patron list | The patron adds spells to the Warlock spell list for the character when learning Warlock spells; this is not the same as an automatically prepared grant | PHB 2014 Warlock rules, official D&D Beyond Basic Rules class text |
| Druid Circle of the Land circle spells | Access occurs at the listed Druid levels; spells are always prepared and count as Druid spells even when absent from the base Druid list | PHB 2014 Druid rules, official D&D Beyond class/subclass text |

Relevant official reference:
- `https://www.dndbeyond.com/sources/dnd/basic-rules-2014/classes`
- `https://www.dndbeyond.com/sources/dnd/sae/players-handbook-2014`

### Registry and evidence boundary

The current feature registry contains 14 level-0 feature routes. It is not yet the production registry for 417 higher-level spells. The next research pass must enumerate every relevant source table, identify acquisition levels and resulting spell-class identity, then validate each spell against the exact subclass list or fixed/always-prepared row. Kanguen subclass fields remain leads, not authority. Race and feat routes must be audited independently from their 2014 source text.

No level 1–9 feature access was inferred from missing Kanguen rows, and no speculative access entries were added in this iteration.


### Batch 004 CI revalidation

At tested commit `13c4238881e3400be4e52ca0431d42a4d3d0e31e`, the canonical semantic workflow again passed the direct class-list / single-class progression matrix: **417/417 records PASS**. The same run also confirmed all 27 canonical cantrip records, all feature filters, the 5/5 negative mutation suite, effect/automation identity parity, and Batch 004's five additional mechanics/access vectors.

Run: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50706948742  
Access schema companion run: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50706948760

This revalidation confirms direct-list matrix consistency and the cantrip access-filter registry. It does not convert the incomplete level 1–9 subclass/race/feat audit into a completed feature-access catalogue.


---

## 2026-12-21 research iteration: XGE Batch 005 cantrip access and mechanics

### Source perimeter and direct lists

XGE p.150 supplies the spell-list table; individual spell entries are located at p.152, 156, 157, 158 and 160. Direct class-list membership was cross-checked against the indexed source rows:
- Control Flames: Druid, Sorcerer, Wizard.
- Create Bonfire: Druid, Sorcerer, Warlock, Wizard.
- Frostbite: Druid, Sorcerer, Warlock, Wizard.
- Gust: Druid, Sorcerer, Wizard.
- Infestation: Druid, Sorcerer, Warlock, Wizard.
- Magic Stone: Druid, Warlock.

### Feature-based cantrip routes

The following routes are supported by the existing PHB/SCAG 2014 feature registry and are added only where the spell belongs to the selected source class list:
- Eldritch Knight (PHB p.75): Wizard cantrip choices at Fighter 3; resulting spell identity and casting ability follow the Fighter subclass spellcasting feature (Intelligence).
- Arcane Trickster (PHB p.98): Wizard cantrip choices at Rogue 3; Mage Hand remains mandatory in its feature definition; Intelligence casting.
- Circle of the Land (PHB p.68): one additional Druid cantrip at Druid 2; Wisdom casting.
- Nature Domain (PHB p.62): one Druid cantrip at Cleric 1, treated as a Cleric cantrip; Wisdom casting.
- Arcana Domain (SCAG p.125): two Wizard cantrips at Cleric 1, treated as Cleric cantrips; Wisdom casting.
- Pact of the Tome (PHB p.108): three cantrips from any class lists at Warlock 3, treated as Warlock spells; Charisma casting.
- High Elf (PHB p.23): one Wizard cantrip at character creation; Intelligence casting.
- Magic Initiate (PHB p.168): two cantrips from the same chosen class list; casting ability follows the chosen class.

No fixed racial grant of these six spells was found in the current PHB/XGE/SCAG feature registry. No Spell Sniper access was added: the cantrips themselves do not require an attack roll to cast. Magic Stone's later pebble attack is downstream of its bonus-action creation effect, not a cast-time attack requirement.

### Level 1–9 parallel audit boundary

The XGE class-list cross-check above improves cantrip-level access coverage only. It does not expand the 417-record direct class-level matrix into a feature-based access catalogue. Subclass expanded spell lists, Domain/Oath/Circle always-prepared grants, racial fixed/choice grants, and feat choices for levels 1–9 remain separate source-audit workstreams. In particular, Warlock patron expanded lists must remain distinct from automatically prepared Domain/Oath/Circle grants and from class spell-list membership.

XGE official errata (2020) was checked; no spell-specific change was identified for these six cantrips. No 2024 or UA material was used.

Batch 005 Actions:
- Canonical: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50708369069
- Access schema: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50708369067
- Tested commit: `0e2d92df0ec9ee7d87e62e56fd53f03d59e11cb4`

---

## Batch 005 repair and Batch 006 XGE cantrip access iteration

Batch 005 corrected commit `75f27ed7a7d87b55b30d5f8c31f77442c62925b3`:
- Gust: max-distance, not exact forced movement; object weight includes exactly 5 pounds.
- Effect-level automation rewrites remove fake save/attack/level inputs and separate Magic Stone creation from subsequent hit/miss events.
- Historical Batch 005 semantic negatives before the Create Bonfire source correction: 8/8; current suite after adding object-ignition guards: 11/11.
- Canonical: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50710735324
- Access schema: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50710735351
- Both passed.

Batch 006 contains Mold Earth p.162, Primal Savagery p.163, Shape Water p.164, Thunderclap p.168, Toll the Dead p.169, and Word of Radiance p.171. All six records have 20 fields, field-status maps, sourced access entries, typed effects and per-effect automation.

Toll the Dead qualifies for Death Domain Reaper (DMG 2014 p.96): any class list, Necromancy only. The registry's resulting spell-class identity remains unresolved; the per-spell route does not fabricate Cleric identity/casting ability. This DMG rule is explicitly sourced as a feature-access exception to the PHB/XGE/SCAG cantrip index perimeter.

Batch006 initial payload/test SHA: `9d1414cee1d8051a5ca9f20a8f3337fb75663665`; later pre-Batch007 PR-head verification: `85f067455e3fc082980dd42aee4344496e033d74`.
- Canonical workflow #50711281566: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50711281566
- Access schema workflow #50711281577: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50711281577
- Both succeeded; all six batch schema/mechanics/access checks passed.
- Exact 20-field + status map records: 39/39.
- Batch 005 targeted negatives 8/8; Batch 006 targeted negatives 8/8, including absence of Death Domain Reaper access.
- Cross-record feature filters, effects/automation parity, and 417/417 direct class-level matrix passed. The 417/417 result is not the full feature access catalogue.

Cantrip progress is now 43/43; Batch 007 canonicalizes the four SCAG cantrips. The broader levels 1–9 expanded lists, always-prepared, racial and feat access workstreams remain in progress.


## Batch 007 — SCAG cantrip access closure (2026-12-21)

Batch 007 contains Booming Blade, Green-Flame Blade, Lightning Lure and Sword Burst. Direct class lists for each: Sorcerer, Warlock, Wizard. Registry-derived choice routes: Eldritch Knight Fighter 3, Arcane Trickster Rogue 3, Arcana Domain Cleric 1, Pact of the Tome Warlock 3, High Elf and Magic Initiate. Pact of the Tome remains a choice from any class list; no automatic prepared grant is inferred. Arcana Domain's SCAG p.125 consequence is Cleric spell identity and Wisdom spellcasting.

Spell Sniper (PHB p.170) can select Booming Blade and Green-Flame Blade because its cantrip-choice clause requires an attack roll rather than a spell attack; each blade cantrip requires a normal melee weapon attack roll. Its range-doubling benefit does not extend the errata-corrected Self (5-foot radius) range or explicit 5-foot target clause/weapon reach. Lightning Lure and Sword Burst use saving throws and are not eligible.

Current payload/test SHA: `b5dd125b52b87f1c95e219cfbd5ac3ada3ef21a5`.
- Canonical Actions #50715064297 PASS; Access schema Actions #50715064296 PASS.
- Indexed cantrips: 43/43, exact 20 fields and status maps; direct class-level levels 1–9 matrix 417/417 PASS.
- Batch 005 mechanics 6/6, negatives 11/11; Batch 006 mechanics 6/6, negatives 8/8; Batch 007 mechanics 4/4, negatives 16/16.
- Access workflow fixtures 14 positive / 10 negative, semantic selection 13/13, references 3/3 PASS.

The 417/417 direct class-list / single-class spell-slot matrix is not a completed level 1–9 subclass expanded-list, always-prepared, racial or feat access catalogue.


### Spell Sniper interaction note (2014 rules)

Spell Sniper's cantrip-choice condition on PHB p.170 is an attack roll, not specifically a spell attack. Sage Advice clarifies that Booming Blade and Green-Flame Blade use normal melee weapon attacks, not spell attacks; a normal melee weapon attack uses an attack roll. Therefore both cantrips qualify for the feat's cantrip selection from Sorcerer, Warlock or Wizard, which are their source-list intersections. This is a separate question from the feat's range-doubling benefit: the errata changes each spell's range to Self (5-foot radius), and the spell's own target clause remains within 5 feet, so Spell Sniper does not extend the weapon's reach or turn the target limit into 10 feet.

Lightning Lure and Sword Burst rely on saving throws, not attack rolls, so they do not qualify for Spell Sniper's cantrip selection.


## Final Spell Sniper filter correction (2026-12-21)

The canonical feature-filter predicate now treats attack roll as the 2014 PHB p.170 feat states, rather than restricting it to spell attack rolls. It recognizes weapon attacks as attack-roll requirements when the attack is part of spell casting. Thus Booming Blade and Green-Flame Blade carry Spell Sniper feature-choice access from their Sorcerer / Warlock / Wizard list intersections; their typed attack remains melee_weapon_attack and does not use the spell attack modifier. The feat's range-doubling benefit does not extend the errata-corrected Self (5-foot radius) range or the explicit 5-foot target clause/weapon reach. Lightning Lure and Sword Burst remain ineligible because they use saving throws.

Canonical semantic regression coverage verifies the generic attack-roll predicate, exact selected spell-list intersection, source PHB p.170, typed normal melee weapon attack, and absence of Spell Sniper for save-based cantrips. Batch 007 targeted negatives are now 20/20.

Current payload/test commit SHA: `f0db9a9acb2042fa0afcdbb697c307400efec585`.

## 1st-level feature access audit preflight (2026-12-21)

- Kanguen 5eTürkçe 1.44.0 first-level inventory: **72/72** records captured.
- Subclass-access hints preserved: **56**; all are leads pending primary-source verification, not confirmed access conclusions.
- Preflight files: `level-01-access-audit-preflight.json` and `level-01-access-audit-schema-gap.md`.
- Positive/negative preflight test: `SPELLS/tests/validate_spell_batch_001_level01_access_preflight.py`, wired into both existing Actions workflows.
- Schema gate: `PRELIMINARY_AUDIT_SCHEMA_GATE_BLOCKED`. Concrete blockers include mixed grouped school filters, missing Artificer class ID, missing character-level acquisition trigger, missing structured use cadence/cast-at-level and list-accounting semantics.
- No 1st-level canonical access records or schema changes have been made. Do not mark the requested 72-spell audit complete until Kamil approves the schema changes, every source route is cross-checked and both workflows pass on the exact final HEAD.

## SRD 5.1 access crosswalk update (2026-12-22)

- First-level spell preflight: 72/72 still present.
- SRD relationship: **46 exact matches, 3 verified title aliases, 23 not present in SRD 5.1**.
- Each preflight row now carries the SRD title/status, CC-BY marker only for an SRD spell match, direct SRD class-list IDs and PDF list-page locators.
- Existing **56 Kanguen subclass hints remain unchanged and unverified**. SRD spell presence does not prove any subclass, race, feat, expanded-list or always-prepared feature route.
- Original access preflight status remains schema-gate blocked; no canonical level-1 access entries or access schema migration were created.
- Related source files: `SPELLS/inventory/srd-5.1-460-spell-crosswalk.json`, `SPELLS/inventory/srd-5.1-mechanics-translation-differences.md`, `SPELLS/inventory/level-01-access-audit-srd51-links.md`.
