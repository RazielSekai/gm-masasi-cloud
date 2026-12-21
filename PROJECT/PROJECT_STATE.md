# GM Masası — Research Project State

**Last updated:** 2026-12-21  
**Repository:** RazielSekai/gm-masasi-cloud  
**Research branch:** research/spell-library  
**Ruleset:** D&D 5e 2014 only  
**Accepted production schema:** 1.2.0  
**Current indexed inventory:** 460 Kanguen records, levels 0–9  
**Primary Turkish reference:** Kanguen 5eTürkçe 1.44.0  
**PR:** #2, open/draft/unmerged  
**Latest passing batch-test SHA:** pending Batch 004 Actions run on the commit containing Batch 004 and its semantic tests; baseline before Batch 004: `56a4b7e3ff597ca8ecd95eb48f4670e0dd95fe18`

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

Batch 001 contains 9 PHB cantrips, Batch 002 adds 6, Batch 003 adds 7 and Batch 004 completes the remaining 5 PHB cantrips. The PHB 2014 cantrip set is therefore complete at 27/27. Across the current PHB/XGE/SCAG index, canonical cantrip coverage is 27/43; 16 XGE/SCAG cantrips remain.

Batch files: `SPELLS/batches/batch-001-phb-cantrips.json`, `batch-002-phb-cantrips.json`, `batch-003-phb-cantrips.json`, and `batch-004-phb-cantrips.json`. Every record has exactly 20 top-level fields, typed effects and a one-to-one automation row per effect. Batch 004 adds Minor Illusion, Prestidigitation, Thaumaturgy, Thorn Whip and True Strike. Acid Splash remains excluded from Spell Sniper because it uses a Dexterity saving throw rather than a spell attack. Thorn Whip is correctly eligible because it uses a typed melee spell attack.

## 6. Test results

Pre-Batch-004 baseline at `56a4b7e3ff597ca8ecd95eb48f4670e0dd95fe18`:
- Canonical batches 001–003: 22/22 JSON Schema and exact 20-field/status-map PASS.
- Cross-record feature filters: PASS; negative mutations 5/5 rejected.
- Batch-specific mechanics: 001 9/9, 002 6/6, 003 7/7 PASS.
- Level 1–9 direct class-level access matrix: 417/417 PASS.

Batch 004 test results and exact tested SHA are to be recorded from the Actions runs triggered by the Batch 004 commit. Previous passing baseline runs: [canonical batches](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50704111163) and [access schema](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50704111080).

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
- Next work: complete the remaining 16 XGE/SCAG cantrips while level 1–9 subclass expanded lists, always-prepared grants, racial routes and feat routes are audited against 2014 primary sources.
- App adapter/runtime integration tests remain with Main Developer.
- PR #2 remains open, draft and unmerged.

