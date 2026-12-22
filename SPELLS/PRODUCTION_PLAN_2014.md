# GM Masası — D&D 5e (2014) Spell Production Plan

**Status:** Active production plan, accepted schema 1.2.0  
**Updated:** 2026-12-21  
**Repository:** RazielSekai/gm-masasi-cloud  
**Branch:** `research/spell-library`  
**Pull request:** #2 (must remain open, draft, and unmerged)  
**Primary Turkish data reference:** Kanguen 5eTürkçe 1.44.0  
**Rules boundary:** D&D 5e 2014 only; no 2024 revisions and no UA content.

## 1. Production objective

The target is every player-usable spell represented by the application's supported 2014 catalogue, not only 43 cantrips. The 43 level-0 spells are one part of the production inventory. Existing application records are retained and matched by canonical identity; research records supplement them with verified sources, typed effect mechanics, and effect-level A/B/C/D automation potential.

The current measurable Kanguen input perimeter is PHB (2014), XGE, and SCAG. These files contain 460 spell rows, 460 unique English-title IDs, and no duplicates. This count is the current indexed corpus, not a claim that every official 2014 supplement is represented by the index.

## 2. Inventory baseline

| Spell level | PHB | XGE | SCAG | Total |
|---:|---:|---:|---:|---:|
| 0 | 27 | 12 | 4 | 43 |
| 1 | 62 | 10 | 0 | 72 |
| 2 | 59 | 12 | 0 | 71 |
| 3 | 50 | 12 | 0 | 62 |
| 4 | 35 | 10 | 0 | 45 |
| 5 | 42 | 16 | 0 | 58 |
| 6 | 32 | 12 | 0 | 44 |
| 7 | 20 | 4 | 0 | 24 |
| 8 | 18 | 4 | 0 | 22 |
| 9 | 16 | 3 | 0 | 19 |
| **Total** | **361** | **95** | **4** | **460** |

Machine-readable inventory: `SPELLS/inventory/catalogue-inventory-2014-kanguen-1.44.0.json`.

## 3. Application catalogue reconciliation

The inspected A16.8 candidate contains 159 embedded fallback records: 28 cantrips, 60 first-level spells, and 71 second-level spells. They were reconciled to the 460 Kanguen records using 153 exact canonical IDs and six explicit legacy-ID aliases. No embedded fallback record remains unmatched.

The downloaded catalogue uses the Kanguen `index.json` and the three PHB/XGE/SCAG files. The app stores a versioned downloaded snapshot under localStorage key `gm_masasi_spell_catalog_5eturkce_1440`; this is distinct from the embedded fallback arrays `SPELL_CATALOG` and `SECOND_LEVEL_SPELLS_RAW`. If download fails, the fallback catalogue remains in use. The remote catalogue has 301 records that are not present in the embedded fallback.

Reconciliation detail: `SPELLS/inventory/application-catalogue-reconciliation.json`.

## 4. Canonical schema and batch protocol

Schema 1.2.0 is accepted for production. Each spell record contains exactly 20 top-level fields. Source class-list eligibility, the class identity under which the character counts the spell, and the casting ability remain distinct. Access can be class, subclass, race, or feature owned; class/race/feat choices do not belong in per-character learned/prepared state.

Each batch contains 5–10 spells (maximum 15 only when a clear source or mechanics family justifies it). Batches must include:
- complete canonical JSON records;
- separate primary 2014 rulebook, official errata, and Kanguen translation provenance;
- exact field-status map coverage;
- typed effects with event triggers, targets, range/area, duration, saves, damage, conditions, and scaling where applicable;
- one A/B/C/D automation row per effect;
- JSON Schema validation and separate semantic tests;
- unresolved/ambiguous rule report.

A/B/C/D classifies intrinsic rule determinism, not current implementation coverage. Missing application code is not a reason to downgrade a deterministic effect.

## 5. Sequencing without a cantrip gate

The remaining cantrip records will continue in small batches, but they are not a gate for level 1–9 research. Workstreams may investigate source/access metadata for later levels while cantrip mechanics batches are authored and validated.

| Workstream | Inventory | Production approach |
|---|---:|---|
| Remaining level 0 | 0 | PHB 27/27, XGE 16/16 and SCAG 4/4 are canonical within the 43-record indexed scope. |
| Level 1 | 72 | Start source/access completeness review immediately; group records by recurring mechanic families. |
| Level 2 | 71 | Audit source and subclass access in parallel with level 1. |
| Levels 3–4 | 107 | Build source/access matrix and identify concentration, area, summon, and condition patterns. |
| Levels 5–6 | 102 | Prioritize multi-target, repeat-save, movement, summon, and upcast mechanics. |
| Levels 7–9 | 65 | Prioritize high-complexity spell effects, long duration, world-state, and persistent effects. |

Within each level stream, group by mechanics family (attack/damage, saving throw/area, healing/HP, condition/control, movement/teleport, summon/object, utility/illusion, persistent/concentration). Do not force an entire level to finish before starting source research in the next level range.

## 6. Access research

The current 14-entry feature registry is an initial feature-access baseline, not a complete 460-spell access index. For each spell, retain direct source-class lists separately from subclass expanded lists / always-prepared grants, race choices or fixed grants, and feat choices. Add feature registry entries for every access rule actually encountered; do not infer feature absence from Kanguen's list data.

Source access research is not limited to Kanguen's spell JSON. It must check official 2014 books and applicable errata for the app's agreed source perimeter. The printed rulebook is primary, official errata is a separate source role, and Kanguen is a translation/data reference.

## 7. Source boundary and expansion gate

Current Kanguen index files are PHB, XGE, and SCAG. Before claiming coverage of *all* official 2014 player spells beyond these sources, inspect the app's own source settings and establish an explicit approved book list. Additional official 2014 books may be added only after the source perimeter is documented; UA and 2024 material remain excluded.

The Kanguen index's absence of a source file is a coverage gap, not evidence that a spell does not exist. Track any additional spell sources in a separate source register before inventory counts are expanded.

## 8. Production batches

Batch 001 contains 9 PHB 2014 cantrips; Batch 002 adds 6; Batch 003 adds 7; Batch 004 adds the final 5 PHB cantrips: Minor Illusion, Prestidigitation, Thaumaturgy, Thorn Whip and True Strike. The PHB cantrip set is complete at 27/27. With XGE 16/16 and SCAG 4/4, all 43/43 indexed cantrips are canonical.

Files: `SPELLS/batches/batch-001-phb-cantrips.json`, `batch-002-phb-cantrips.json`, `batch-003-phb-cantrips.json`, and `batch-004-phb-cantrips.json`. 
Schema: `SPELLS/schema/spell.schema.1.2.0.json`.  
Validation scripts: `SPELLS/tests/validate_spell_batch_001_schema.py` and `SPELLS/tests/validate_spell_batch_001_semantics.py` validate all canonical batch files.

## 9. Responsibility boundary

Research branch work includes canonical data, source evidence, access evidence, tests, inventory and reports only. Do not edit application HTML/JS, adapter/runtime code, UI, persistence, or application integration. Main Developer owns runtime integration and app-level acceptance/regression tests. Do not merge PR #2.



## 10. Batch 004 completion record (2026-12-21)

Batch 004 canonicalizes all five remaining PHB 2014 cantrips:
- Minor Illusion (PHB p. 260)
- Prestidigitation (PHB p. 267)
- Thaumaturgy (PHB p. 282)
- Thorn Whip (PHB p. 282)
- True Strike (PHB p. 284)

Each record uses the accepted 20-field schema, direct class-list access plus registry-derived feature routes, typed effects, one automation row per effect, separate primary-rule and Kanguen translation provenance, and a current PHB errata review note. Spell-specific errata was not found for these five entries. The 2014 version of Thaumaturgy was retained without the 2024 intimidation benefit. Thorn Whip is typed as a melee spell attack despite its 30-foot range and therefore meets Spell Sniper's attack-roll criterion. True Strike is not itself an attack-roll spell and does not qualify for Spell Sniper.

**Batch 004 verified Actions results**  
Tested commit: `13c4238881e3400be4e52ca0431d42a4d3d0e31e`

- Canonical batch workflow: run `50706948742`, success: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50706948742
- Access schema workflow: run `50706948760`, success: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50706948760
- JSON Schema: Batch 001 9/9, Batch 002 6/6, Batch 003 7/7, Batch 004 5/5 PASS.
- Draft 2020-12 schema meta-validation: PASS.
- Exact 20-field + field-status maps: 27/27 PASS.
- Cross-record feature filters: PASS.
- Negative mutations rejected: 5/5 PASS.
- Effects/automation one-to-one identity parity: all records PASS.
- Spell mechanics/access vectors: Batch 001 9/9, Batch 002 6/6, Batch 003 7/7, Batch 004 5/5 PASS.
- Level 1–9 direct class-level access matrix: 417/417 PASS.

Access schema workflow:
- JSON Schema meta-checks: 2/2 PASS.
- Access examples: 14/14 PASS.
- Positive/negative fixtures: 14 positive and 10 negative PASS.
- Semantic selection checks: 13/13 PASS.
- Semantic reference checks: 3/3 PASS.

CI correction history:
- Commit `fb1d804b9d2856d4649183376d8f8682bc65ed62` failed the batch schema step because two source page locators were omitted by reading a nonexistent `page` field instead of inventory `primary_page`. This was corrected in `fc4c93615406d0e3fcd2cf7a67e2ba8ba676fed3`; all four batches then passed JSON Schema (27/27).
- The next run found a Python syntax error in the new test block because its comment used `//` instead of `#`. It was corrected in `13c4238881e3400be4e52ca0431d42a4d3d0e31e`.
- Both workflows passed on `13c4238881e3400be4e52ca0431d42a4d3d0e31e`; the failed attempts are retained here as history, not current failures.

## 11. Level 1–9 access status

The 417-record direct class-list and single-class progression matrix is validated by the existing semantic workflow. That validation does not prove subclass expanded lists, always-prepared grants, racial grants, feat choices, or every official source. Current source-backed access registry coverage remains cantrip-focused. The level 1–9 audit continues independently; no missing subclass metadata is interpreted as proof of no access.


## Batch 005 completion record (2026-12-21)

Batch 005 adds six XGE 2014 cantrips: Control Flames (p.152), Create Bonfire (p.152), Frostbite (p.156), Gust (p.157), Infestation (p.158), and Magic Stone (p.160). The XGE class spell list locator is p.150. Every record uses schema 1.2.0, exactly 20 canonical fields and a complete field-status map. Primary XGE spell text, primary class-list locator, Kanguen 5eTürkçe 1.44.0 translation, and official XGE errata review are kept as separate source roles. Kanguen XGE blob SHA: `4e941ed1697a619e0cb3f84ca7eebca2c4296190`.

Mechanics/effect counts:
- Control Flames: 4 mode-specific effects.
- Create Bonfire: 3 creature-damage event routes plus a separate object_ignition effect for flammable objects in the 5-foot cube that are not worn or carried; concentration up to 1 minute.
- Frostbite: Constitution save/cold damage plus first weapon attack disadvantage.
- Gust: creature push, light unattended object push, harmless sensory mode.
- Infestation: Constitution save/poison damage plus conditional random 5-foot forced movement without opportunity attacks.
- Magic Stone: bonus-action enchantment of 1–3 pebbles, then separate hit and miss attack-resolution routes. The downstream stone attack is not treated as an attack roll required to cast Magic Stone; it does not qualify the spell for Spell Sniper.

Cantrip access entries link to the existing 2014 feature registry: Eldritch Knight, Arcane Trickster, Circle of the Land, Nature Domain, Arcana Domain, Pact of the Tome, High Elf, and Magic Initiate where the source class list permits. No unsupported fixed racial grants or Spell Sniper entries were added for Batches 001–006; Batch 007 adds only the two mechanically valid Spell Sniper choice routes. Feature registry metadata remains the source of acquisition level, resulting spell-class identity and casting ability; the per-spell access record links to the feature and selected source-list intersection.

**Verified Actions on tested commit `0e2d92df0ec9ee7d87e62e56fd53f03d59e11cb4`:**
- Canonical batch workflow #50708369069: PASS.
- Access schema workflow #50708369067: PASS.
- Batches 001–005 JSON Schema: 9/9, 6/6, 7/7, 5/5, 6/6 PASS.
- Draft 2020-12 meta-validation: PASS.
- Exact 20-field + field-status maps: 33/33 PASS.
- Cross-record feature filters: PASS.
- Negative mutations rejected: 5/5 PASS.
- Effects/automation one-to-one: all records PASS.
- Mechanics vectors: Batch 001 9/9, Batch 002 6/6, Batch 003 7/7, Batch 004 5/5, Batch 005 6/6 PASS.
- Level 1–9 direct class-level access matrix: 417/417 PASS.

The 417/417 result remains limited to direct class-list/single-class progression consistency. It is not a completed subclass expanded-list, always-prepared, racial, or feat access audit.


## Batch 005 semantic correction and Batch 006 XGE cantrip completion (2026-12-21)

### Batch 005 correction

Correction commit: `75f27ed7a7d87b55b30d5f8c31f77442c62925b3`.

Gust now expresses the 5-foot creature push and 10-foot object push as maximum distances, and permits an object weighing exactly 5 pounds. Create Bonfire's separate object-ignition effect was restored from primary XGE p.152 because Kanguen 1.44.0 omits that published sentence; automation excludes worn/carried objects and checks flammability. Per-effect automation was corrected for all six Batch 005 spells. The Magic Stone cast-time enchantment remains a `spell_cast` effect; later pebble hit/miss consumption remains in separate `attack_resolved` effects.

- Canonical #50710735324: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50710735324
- Access schema #50710735351: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50710735351
- Both SUCCESS on the correction SHA.
- Batch 005 targeted semantic negative mutations at its original correction commit: 8/8; the subsequent Create Bonfire correction expands the current suite to 11/11.

### Batch 006

File: `SPELLS/batches/batch-006-xge-cantrips.json`

- Mold Earth — XGE p.162
- Primal Savagery — XGE p.163
- Shape Water — XGE p.164
- Thunderclap — XGE p.168
- Toll the Dead — XGE p.169
- Word of Radiance — XGE p.171

All six records use schema 1.2.0, exactly 20 canonical fields and a complete field-status map. XGE spell text, XGE spell-list locator p.150, Kanguen 5eTürkçe 1.44.0 translation and XGE errata review are separate sources. Each effect has one linked effect-specific automation entry.

Toll the Dead also has the Death Domain Reaper cantrip-choice route (DMG 2014 p.96): its eligible school is Necromancy and the route can select from any class list. The feature registry deliberately leaves resulting spell-class identity unresolved. No Cleric spell identity or casting ability has been inferred.

**Historical Batch 006 payload/test SHA:** `9d1414cee1d8051a5ca9f20a8f3337fb75663665` (later PR-head verification: `85f067455e3fc082980dd42aee4344496e033d74`).
- Canonical #50711281566: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50711281566 — SUCCESS.
- Access schema #50711281577: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50711281577 — SUCCESS.
- Historical Batch 006 baseline suite (before Batch 007 and the later Create Bonfire object-ignition restoration): Batches 001–006 schema 39/39; 20 fields/status maps 39/39; cross-record filters PASS; shared negatives 5/5; effects/automation parity PASS; mechanics 001–006: 9/9, 6/6, 7/7, 5/5, 6/6, 6/6; Batch 005 targeted negatives 8/8; Batch 006 targeted negatives 8/8; direct class-list/level matrix 417/417.

Results on that SHA:
- Batches 001–006 JSON Schema: 9/9, 6/6, 7/7, 5/5, 6/6, 6/6 PASS.
- Exact 20-field + field-status maps: 39/39 PASS.
- Cross-record feature filters, shared negative mutations 5/5, and effects/automation parity: PASS.
- Mechanics vectors: Batch 001 9/9, 002 6/6, 003 7/7, 004 5/5, 005 6/6, 006 6/6 PASS.
- Historical Batch 005 targeted negatives 8/8 and Batch 006 targeted negatives 8/8 at the Batch 006 baseline; the current expanded Batch 005 suite is 11/11.
- Direct class-list/single-class level matrix 417/417 PASS.

The broader upper-level feature access audit remains incomplete. The direct 417/417 matrix is not a claim that subclass expanded lists, always-prepared grants, racial grants and feat routes are fully enumerated.

Overall cantrip progress is **43/43** within the current PHB/XGE/SCAG index: PHB 27/27, XGE 16/16, SCAG 4/4. No indexed level-0 cantrips remain.


## Batch 007 — SCAG cantrips complete (2026-12-21)

Canonical records added: Booming Blade (p.142), Green-Flame Blade (Kanguen metadata p.143; errata heading p.142), Lightning Lure (p.143), and Sword Burst (p.143). All four use schema 1.2.0, 20 canonical fields, field-status maps, separate SCAG primary-rule / Kanguen 5eTürkçe 1.44.0 translation / errata provenance, typed effects and one-to-one effect-specific automation. Green-Flame Blade's page discrepancy is retained as a source conflict rather than silently normalizing the locators.

All four are on Sorcerer, Warlock and Wizard lists. Registry-derived choice routes: Eldritch Knight (Fighter 3), Arcane Trickster (Rogue 3), Arcana Domain (Cleric 1), Pact of the Tome (Warlock 3), High Elf and Magic Initiate. Arcana Domain uses Cleric spell identity/Wisdom casting; Pact of the Tome remains a list choice. Spell Sniper (PHB p.170) can select Booming Blade and Green-Flame Blade because its cantrip-choice clause requires an attack roll, not specifically a spell attack; these melee weapon attacks use normal weapon attack rolls. The feat's range-doubling clause does not extend their errata-corrected Self (5-foot radius) range or explicit 5-foot target clause/weapon reach. Lightning Lure and Sword Burst are save-based and do not meet the selection filter.

Current passing payload/test SHA: `b5dd125b52b87f1c95e219cfbd5ac3ada3ef21a5`.
- Canonical Actions #50715064297 PASS: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50715064297
- Access schema Actions #50715064296 PASS: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50715064296
- Batches 001–007 schema and exact 20-field/status-map coverage: 43/43 PASS.
- Mechanics vectors 001–007: 9/9, 6/6, 7/7, 5/5, 6/6, 6/6, 4/4 PASS.
- Targeted negatives: Batch 005 11/11, Batch 006 8/8, Batch 007 16/16 PASS.
- Cross-record feature filters, shared negatives 5/5, effect/automation parity, and direct class-list/single-class matrix 417/417 PASS.
- Access workflow: schema meta 2/2, examples 14/14, fixtures 14 positive / 10 negative, selection 13/13, references 3/3 PASS.

The levels 1–9 expanded-list, always-prepared, racial and feat access audit remains incomplete; 417/417 measures only direct class-list/single-class progression.


### Spell Sniper interaction note (2014 rules)

Spell Sniper's cantrip-choice condition on PHB p.170 is an attack roll, not specifically a spell attack. Sage Advice clarifies that Booming Blade and Green-Flame Blade use normal melee weapon attacks, not spell attacks; a normal melee weapon attack uses an attack roll. Therefore both cantrips qualify for the feat's cantrip selection from Sorcerer, Warlock or Wizard, which are their source-list intersections. This is a separate question from the feat's range-doubling benefit: the errata changes each spell's range to Self (5-foot radius), and the spell's own target clause remains within 5 feet, so Spell Sniper does not extend the weapon's reach or turn the target limit into 10 feet.

Lightning Lure and Sword Burst rely on saving throws, not attack rolls, so they do not qualify for Spell Sniper's cantrip selection.


## Final Spell Sniper filter correction (2026-12-21)

The canonical feature-filter predicate now treats attack roll as the 2014 PHB p.170 feat states, rather than restricting it to spell attack rolls. It recognizes weapon attacks as attack-roll requirements when the attack is part of spell casting. Thus Booming Blade and Green-Flame Blade carry Spell Sniper feature-choice access from their Sorcerer / Warlock / Wizard list intersections; their typed attack remains melee_weapon_attack and does not use the spell attack modifier. The feat's range-doubling benefit does not extend the errata-corrected Self (5-foot radius) range or the explicit 5-foot target clause/weapon reach. Lightning Lure and Sword Burst remain ineligible because they use saving throws.

Canonical semantic regression coverage verifies the generic attack-roll predicate, exact selected spell-list intersection, source PHB p.170, typed normal melee weapon attack, and absence of Spell Sniper for save-based cantrips. Batch 007 targeted negatives are now 20/20.

Current payload/test commit SHA: `f0db9a9acb2042fa0afcdbb697c307400efec585`.

## 1st-level access audit preflight gate (2026-12-21)

Preflight data: `SPELLS/inventory/level-01-access-audit-preflight.json` (72/72 records; 56 Kanguen subclass hints). Schema gate: `SPELLS/inventory/level-01-access-audit-schema-gap.md`. The current feature registry cannot represent grouped selection constraints (Eldritch Knight / Arcane Trickster), Artificer list identity (Artificer Initiate), character-level racial unlocks, or structured cast cadence/cast-at-level semantics. Do not write canonical 1st-level access rows until the schema contract is approved and expanded. Existing cantrip records remain unchanged. A preflight positive/negative test suite has been wired into both workflows; actual final run results must be recorded against the final audited SHA.

## SRD 5.1 source bridge and 460-record crosswalk (2026-12-22)

Source registration: `SPELLS/sources/srd-5.1/manifest.json`; exact required attribution: `SPELLS/sources/srd-5.1/ATTRIBUTION.md`. The source is SRD 5.1 under CC-BY-4.0, not SRD 5.2.1 or 2024 rules.

Crosswalk: `SPELLS/inventory/srd-5.1-460-spell-crosswalk.json`. All 460 inventory rows are covered once: 301 exact, 18 verified title variants, 141 not present in SRD 5.1, zero unresolved. The 141 are 42 PHB, 95 XGE and 4 SCAG; this is not a claim that they are absent from 2014 D&D.

Comparison: `SPELLS/inventory/srd-5.1-mechanics-translation-differences.md`. The direct PDF overrides five secondary-helper class-list errors and three helper school errors. After correction, 319 matched records align for level, school, direct class lists, casting time, V/S/M presence, ritual and normalized concentration/duration; range-area geometry remains a manual review flag. 90 higher-level clauses appear in SRD and in Kanguen; Kanguen has two further PHB-source higher-level entries (Animal Friendship and Heroism) not in SRD 5.1.

The existing 72 first-level preflight now links SRD status and class-list locators without changing its 56 unverified subclass hints. The SRD match licenses only the SRD material, not the complete Kanguen translation or non-SRD feature/access rules.

Regression guard: `SPELLS/tests/srd51-protected-files.lock.json` pins schema 1.2.0, seven cantrip batches and their existing validators. New crosswalk tests are wired into both Actions workflows.
