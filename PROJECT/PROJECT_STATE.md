# GM Masası — Research Project State

**Last updated:** 2026-12-21  
**Repository:** RazielSekai/gm-masasi-cloud  
**Research branch:** research/spell-library  
**Ruleset:** D&D 5e 2014 only  
**Accepted production schema:** 1.2.0  
**Current indexed inventory:** 460 Kanguen records, levels 0–9  
**Primary Turkish reference:** Kanguen 5eTürkçe 1.44.0  
**PR:** #2, open/draft/unmerged  
**Latest passing payload/test SHA:** `f0db9a9acb2042fa0afcdbb697c307400efec585`

## 1. Current target and boundaries

The target is the full player-usable spell catalogue supported by the application, not 43 cantrips alone. Kanguen's current source index contains 460 records across PHB (361), XGE (95), and SCAG (4). The 43 level-0 records are a subset, not the final target.

Rules boundary: D&D 5e 2014 only. No 2024 rules, UA, or unapproved source expansion. The current Kanguen index is the measurable source perimeter; it must not be represented as proof that all official 2014 supplement spells are included.

Research GPT owns source verification, canonical spell records, access evidence, effect-level automation classification, inventory and data QA. Main Developer owns app HTML/JS, adapter/runtime, UI, persistence, integration and app acceptance/regression tests.

## 2. Accepted schema

Main Developer's current instruction explicitly accepts schema 1.2.0 for production. Active schema:
`SPELLS/schema/spell.schema.1.2.0.json`.

The schema preserves exactly 20 top-level fields. It distinguishes source class lists, resulting spell-class identity, casting ability, feature ownership, feature access route, and character-specific learned/prepared state.

The previous `SPELLS/schema/spell.schema.1.2.0.proposal.json` and `README-1.2.0-proposal.md` are historical proposal artifacts; they are not the active production guide.

## 3. Current inventory

| Level | PHB | XGE | SCAG | Total |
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

## 4. Application catalogue state

Inspected A16.8 candidate has 159 embedded local fallback records (28 cantrips, 60 level-1, 71 level-2). All 159 are reconciled to the remote catalogue: 153 exact IDs + 6 aliases; zero unmatched local fallback IDs. 301 remote catalogue entries have no embedded fallback counterpart.

Remote loader: `loadSpellCatalogue()`. Remote index files are PHB/XGE/SCAG. The versioned localStorage snapshot key is `gm_masasi_spell_catalog_5eturkce_1440`. This downloaded cache is distinct from embedded fallback arrays `SPELL_CATALOG` and `SECOND_LEVEL_SPELLS_RAW`. Source status differentiates `fallback` and `loaded`.

The inspected HTML artefact is from the user's Library and is not a tracked file in main. No HTML/JS was changed.

## 5. Canonical production batches

Batch 001–004 canonicalize all 27 PHB 2014 cantrips; Batch 005–006 canonicalize all 16 indexed XGE cantrips; Batch 007 completes all 4 indexed SCAG cantrips. Current PHB/XGE/SCAG level-0 coverage is 43/43.

Batch files: `SPELLS/batches/batch-001-phb-cantrips.json`, `batch-002-phb-cantrips.json`, `batch-003-phb-cantrips.json`, `batch-004-phb-cantrips.json`, `batch-005-xge-cantrips.json`, and `batch-006-xge-cantrips.json`, and `batch-007-scag-cantrips.json`. Every record has exactly 20 top-level fields, typed effects and a one-to-one automation row per effect. Batch 004 adds Minor Illusion, Prestidigitation, Thaumaturgy, Thorn Whip and True Strike. Acid Splash remains excluded from Spell Sniper because it uses a Dexterity saving throw rather than a spell attack. Thorn Whip is correctly eligible because it uses a typed melee spell attack.

## 6. Test results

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

## 7. Main files

- `SPELLS/schema/spell.schema.1.2.0.json`
- `SPELLS/batches/batch-001-phb-cantrips.json`
- `SPELLS/batches/batch-002-phb-cantrips.json`
- `SPELLS/batches/batch-003-phb-cantrips.json`
- `SPELLS/batches/batch-004-phb-cantrips.json`
- `SPELLS/inventory/level-01-09-access-audit-progress.md`
- `PROJECT/RESEARCH_HANDOFF_BATCH_002_AND_FILTER_AUDIT.md`
- `SPELLS/inventory/catalogue-inventory-2014-kanguen-1.44.0.json`
- `SPELLS/inventory/application-catalogue-reconciliation.json`
- `SPELLS/tests/validate_spell_batch_001_schema.py`
- `SPELLS/tests/validate_spell_batch_001_semantics.py`
- `.github/workflows/validate-spell-batch-001.yml`
- `SPELLS/PRODUCTION_PLAN_2014.md`
- `PROJECT/RESEARCH_HANDOFF_BATCH_001_AND_FULL_INVENTORY.md`

## 8. Current limitations and next work

- Current Kanguen index has only PHB/XGE/SCAG; clarify the app's wider intended 2014 source book perimeter before claiming complete coverage beyond it.
- The 14-entry feature registry is not exhaustive for levels 1–9; audit expanded/always-prepared subclass routes, racial access and feat routes.
- 460 inventory rows have legacy metadata but no canonical effects/automation, except the 27 cantrip records in batches 001–004.
- Kanguen higher-level text exists on 138 records; 262 records have one or more legacy mechanic tags. Those tags are not normalized mechanics.
- Next work: continue the level 1–9 subclass expanded-list, always-prepared, racial and feat access audit against 2014 primary sources. The 417/417 result remains limited to direct class-list/single-class progression.
- App adapter/runtime integration tests remain with Main Developer.
- PR #2 remains open, draft and unmerged.



## Batch 005 completion record (2026-12-21)

Batch 005 adds six XGE 2014 cantrips: Control Flames (p.152), Create Bonfire (p.152), Frostbite (p.156), Gust (p.157), Infestation (p.158), and Magic Stone (p.160). The XGE class spell list locator is p.150. Every record uses schema 1.2.0, exactly 20 canonical fields and a complete field-status map. Primary XGE spell text, primary class-list locator, Kanguen 5eTürkçe 1.44.0 translation, and official XGE errata review are kept as separate source roles. Kanguen XGE blob SHA: `4e941ed1697a619e0cb3f84ca7eebca2c4296190`.

Mechanics/effect counts:
- Control Flames: 4 mode-specific effects.
- Create Bonfire: 3 creature-damage event routes plus a separate object_ignition effect for flammable objects in the 5-foot cube that are not worn or carried; concentration up to 1 minute.
- Frostbite: Constitution save/cold damage plus first weapon attack disadvantage.
- Gust: creature push, light unattended object push, harmless sensory mode.
- Infestation: Constitution save/poison damage plus conditional random 5-foot forced movement without opportunity attacks.
- Magic Stone: bonus-action enchantment of 1–3 pebbles, then separate hit and miss attack-resolution routes. The downstream stone attack is not treated as an attack roll required to cast Magic Stone; it does not qualify the spell for Spell Sniper.

Cantrip access entries link to the existing 2014 feature registry: Eldritch Knight, Arcane Trickster, Circle of the Land, Nature Domain, Arcana Domain, Pact of the Tome, High Elf, and Magic Initiate where the source class list permits. No unsupported fixed racial grants or Spell Sniper entries were added for Batches 001–006; Batch 007 access is recorded separately below. Feature registry metadata remains the source of acquisition level, resulting spell-class identity and casting ability; the per-spell access record links to the feature and selected source-list intersection.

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
- Batch 005 targeted semantic negative mutations at its original correction commit: 8/8; after restoring primary-source object ignition, the current suite is 11/11.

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
- Batch 005 targeted negatives 8/8 and Batch 006 targeted negatives 8/8 at the historical Batch 006 baseline; the current expanded Batch 005 suite is 11/11.
- Direct class-list/single-class level matrix 417/417 PASS.

The broader upper-level feature access audit remains incomplete. The direct 417/417 matrix is not a claim that subclass expanded lists, always-prepared grants, racial grants and feat routes are fully enumerated.

Overall indexed cantrip progress is **43/43**: PHB 27/27, XGE 16/16 and SCAG 4/4. No indexed level-0 cantrips remain.


## Batch 007 SCAG completion and current regression baseline (2026-12-21)

Batch 007 adds Booming Blade (SCAG p.142), Green-Flame Blade (Kanguen p.143; official errata correction heading p.142), Lightning Lure (p.143), and Sword Burst (p.143). All four records use schema 1.2.0, exactly 20 top-level fields, complete field-status maps, primary-rule / Kanguen 5eTürkçe 1.44.0 / errata provenance, typed effects and one-to-one effect-specific automation. Booming Blade and Green-Flame Blade use melee weapon attacks, not spell attacks, but those attacks require an attack roll and qualify for Spell Sniper's cantrip-choice clause; Lightning Lure and Sword Burst use saving throws and do not qualify. The feat's range-doubling benefit does not extend the errata-corrected Self (5-foot radius) range or the explicit 5-foot target clause/weapon reach.

Direct class lists: Sorcerer, Warlock and Wizard for all four. Feature-choice routes are Eldritch Knight (Fighter 3), Arcane Trickster (Rogue 3), Arcana Domain (Cleric 1), Pact of the Tome (Warlock 3), High Elf and Magic Initiate. Spell Sniper (PHB p.170) is an additional feat-choice route for Booming Blade and Green-Flame Blade from their Sorcerer, Warlock or Wizard source-list intersection; not for the two save-based cantrips. Arcana Domain's SCAG p.125 rule selects Wizard cantrips but counts them as Cleric cantrips and uses Wisdom. Pact of the Tome remains a choice from any class list, not an automatic prepared grant.

Batch 005–006 documentation corrections: (1) Create Bonfire object ignition is restored from primary XGE p.152 as a separate object_ignition effect; the Kanguen translation omission is recorded as a source conflict. (2) Batch 006 negative mutations are 8/8, not 7/7. (3) Historical Batch 006 SHAs are labelled as historical; this is the latest payload/test baseline.

Payload/test SHA: `b5dd125b52b87f1c95e219cfbd5ac3ada3ef21a5`.
- Canonical workflow #50715064297: PASS — https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50715064297
- Access schema workflow #50715064296: PASS — https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50715064296
- JSON Schema: Batches 001–007 = 9/9, 6/6, 7/7, 5/5, 6/6, 6/6, 4/4 PASS; exact 20 fields and field-status maps 43/43 PASS.
- Cross-record filters PASS; shared negative mutations 5/5 PASS; effects/automation one-to-one PASS.
- Mechanics vectors: batches 001–007 = 9/9, 6/6, 7/7, 5/5, 6/6, 6/6, 4/4 PASS.
- Targeted negative mutations: Batch 005 11/11, Batch 006 8/8, Batch 007 16/16 PASS.
- Access schema: Draft 2020-12 checks 2/2; examples 14/14; fixtures 14 positive / 10 negative; semantic selection 13/13; references 3/3 PASS.
- Direct class-list / single-class level progression matrix 417/417 PASS. It does not complete level 1–9 subclass expanded-list, always-prepared, racial or feat access.


### Spell Sniper interaction note (2014 rules)

Spell Sniper's cantrip-choice condition on PHB p.170 is an attack roll, not specifically a spell attack. Sage Advice clarifies that Booming Blade and Green-Flame Blade use normal melee weapon attacks, not spell attacks; a normal melee weapon attack uses an attack roll. Therefore both cantrips qualify for the feat's cantrip selection from Sorcerer, Warlock or Wizard, which are their source-list intersections. This is a separate question from the feat's range-doubling benefit: the errata changes each spell's range to Self (5-foot radius), and the spell's own target clause remains within 5 feet, so Spell Sniper does not extend the weapon's reach or turn the target limit into 10 feet.

Lightning Lure and Sword Burst rely on saving throws, not attack rolls, so they do not qualify for Spell Sniper's cantrip selection.


## Final Spell Sniper filter correction (2026-12-21)

The canonical feature-filter predicate now treats attack roll as the 2014 PHB p.170 feat states, rather than restricting it to spell attack rolls. It recognizes weapon attacks as attack-roll requirements when the attack is part of spell casting. Thus Booming Blade and Green-Flame Blade carry Spell Sniper feature-choice access from their Sorcerer / Warlock / Wizard list intersections; their typed attack remains melee_weapon_attack and does not use the spell attack modifier. The feat's range-doubling benefit does not extend the errata-corrected Self (5-foot radius) range or the explicit 5-foot target clause/weapon reach. Lightning Lure and Sword Burst remain ineligible because they use saving throws.

Canonical semantic regression coverage verifies the generic attack-roll predicate, exact selected spell-list intersection, source PHB p.170, typed normal melee weapon attack, and absence of Spell Sniper for save-based cantrips. Batch 007 targeted negatives are now 20/20.

Current payload/test commit SHA: `f0db9a9acb2042fa0afcdbb697c307400efec585`.

## 1st-level access audit preflight (2026-12-21)

The 72-record first-level PHB/XGE Kanguen 1.44.0 inventory has been materialized at `SPELLS/inventory/level-01-access-audit-preflight.json`. It preserves all 72 canonical IDs and 56 Kanguen subclass hints; those hints remain leads, not primary-source-verified conclusions. A concrete feature-registry schema gap report is at `SPELLS/inventory/level-01-access-audit-schema-gap.md`. Current status is `PRELIMINARY_AUDIT_SCHEMA_GATE_BLOCKED`: no canonical spell records or schema migration were made. Positive/negative preflight tests are in `SPELLS/tests/validate_spell_batch_001_level01_access_preflight.py` and are wired into both existing workflows. Schema approval is required before canonical access records are written.

## SRD 5.1 open-source bridge (2026-12-22)

- Registered the official SRD 5.1 publisher PDF and CC-BY-4.0 source metadata in `SPELLS/sources/srd-5.1/manifest.json`; the exact required attribution is held once in `SPELLS/sources/srd-5.1/ATTRIBUTION.md`.
- Full 460-row crosswalk: `SPELLS/inventory/srd-5.1-460-spell-crosswalk.json`.
- Distribution: 301 exact title matches, 18 verified title aliases, 141 not present in SRD 5.1, zero unresolved. All 319 SRD spell descriptions map to the 460-row catalogue.
- Absent breakdown: PHB 42, XGE 95, SCAG 4. This is SRD 5.1 scope only, not absence from 2014 D&D.
- Mechanics/translation notes: `SPELLS/inventory/srd-5.1-mechanics-translation-differences.md`; 319 records match level/school/class lists/casting-time/component-presence/ritual/normalized duration after primary-PDF correction of 5 class-list and 3 school errors in a secondary structured mirror. Range geometry remains a manual-PDF-review flag. Kanguen has 92 higher-level sections vs 90 in SRD; Animal Friendship and Heroism are local PHB-source additions outside SRD text.
- First-level access link: the 72-record preflight now carries SRD status, title, license marker (only for matched SRD spell content), class lists and PDF page locators; 46 exact + 3 alias + 23 SRD-out-of-scope. The 56 subclass hints remain unverified leads and were not promoted to rules.
- Existing Create Bonfire/XGE p.152 object-ignition correction remains attributed to XGE, not SRD.
- Original PDF SHA-256 is pinned from an independent manifest, not recomputed in this runtime; manifest explicitly discloses this limitation.
- The accepted 1.2.0 schema and all seven canonical cantrip batch files remain protected by SHA-1 Git-blob regression locks.
- No app/runtime/UI/Supabase or canonical spell/schema files were changed.

## Batch 013 — second-level first eight research-stage delivery (2026-12-24)

PR #2 comment 8018497667 assigns Batch 013: Aganazzar's Scorcher, Aid, Alter Self, Animal Messenger, Arcane Lock, Augury, Barkskin and Beast Sense. The eight IDs, source/page locators and direct class-list IDs are independently re-read from SPELLS/inventory/canonical-backlog-2014.json; the builder verifies the exact backlog name/source/page and non-empty unique direct class list.

Research implementation:
- SPELLS/tools/build_batch_013_research_workpack.py authors the 2014 mechanics only after the shared builder has prepared/hydrated the batch and the shared research engine has attached official authority findings.
- SPELLS/tools/compose_batch_effects.py contains 10 additional explicit recipe mappings. Existing stale-receipt stripping and exact effect-object parity remain in place.
- SPELLS/tools/test_compose_batch_effects.py pins all 10 Batch 013 recipe mappings.
- SPELLS/tests/validate_spell_batch_013_level02_research_drafts.py validates 8 IDs, level/source/page/class-list provenance, 20 fields/status map, SHA-pinned translation and official errata rows, pending primary-PDF status, 10 typed effects, exact automation parity, engine receipts, spell mechanics and six negative mutations.
- .github/workflows/validate-spell-batch-001.yml runs Batch 013 prepare/hydrate, official PHB/XGE errata and Sage Advice research, authority apply-audit, dossier, shared composer, spell-specific validator and aggregate primary-PDF attestation gate.
- SPELLS/reviews/REVIEW_013_BATCH_LEVEL2_RESEARCH_DELIVERY_2026-12-24.md and PROJECT/RESEARCH_HANDOFF_BATCH_013_LEVEL2_2026-12-24.md preserve the decision record and technical handoff.

Effect plan: Aganazzar's Scorcher 1, Aid 1, Alter Self 3 option-specific effects (Aquatic option switching uses an action; Change Appearance preserves game statistics; clothing/equipment transformation is not defined by spell text and is not automated), Animal Messenger 1, Arcane Lock 1, Augury 1, Barkskin 1, Beast Sense 1; expected 10 typed effects and 10 matching automation records.

2014/version decisions: Animal Messenger remains without a saving throw (the 2024 CHA save is excluded). Barkskin remains AC floor 16, with the current Sage Advice AC 17 wording tracked as a version conflict. Aganazzar's Scorcher follows the backlog's XGE p.150 reprint locator, with EEPC provenance noted for PDF review. Beast Sense's omitted special-senses and self-blinded/deafened sentence is modelled as a review candidate and requires manual PHB p.217 PDF inspection.

Primary PHB/XGE PDF attestation is still mandatory. All Batch 013 primary_rule sources must remain verified=false, page=null, blob_sha=null; all eight records remain needs_review. No canonical Batch 013 JSON, schema change or runtime/UI/Supabase change is allowed. Batch 011/012 retain their existing 16 pending primary attestations. Total pending primary attestations across 011–013: 24.

CI code-tested HEAD: `2064b071d0913f5ec054ff6f53aa466cc037eca7`; canonical/research [Run #155 SUCCESS](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51503775182); access/proposal [SUCCESS](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51503775030). Current branch HEAD after the workflow's generated-artifact commit: `49da88a63f3a3b824e7293886b318eed5df2044b`. Builder 17/17, composer adapter 4/4, research engine 21/21; Batch 013: 8/8 identity, 10/10 typed schema, 10/10 effect/automation parity, 8/8 mechanics, 6/6 negative mutations rejected. Existing Batch 001–012 and all other regression suites passed. Primary PDF attestation remains pending 24/24; no canonical finalization.
