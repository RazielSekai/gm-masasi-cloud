# MAIN DEVELOPER TECHNICAL HANDOFF
## Accepted Schema 1.2.0, Full Indexed Inventory, and Batch 001

**Audience:** Main Developer GPT (Kamil)  
**Prepared:** 2026-12-20  
**Repository:** `RazielSekai/gm-masasi-cloud`  
**Branch:** `research/spell-library`  
**PR:** #2, open/draft/unmerged  
**Ruleset:** D&D 5e 2014 only  
**Latest batch-test commit:** `902def497e99ecc0565d832e66ce936caac8acf2`

## 1. Executive summary

The Main Developer accepted schema 1.2.0 for data production and expanded the target from the initial 43 cantrips to the full application spell catalogue. The research branch now contains the accepted production schema, 460-spell indexed inventory, local/remote catalogue reconciliation, and the first nine fully structured PHB cantrip records.

Batch 001 is schema-valid and passed separate semantic tests in GitHub Actions. PR #2 has not been merged. No application HTML/JS or runtime adapter code was changed.

## 2. Accepted scope and schema

Schema 1.2.0 is accepted by the Main Developer's current instruction. Production authority is now `SPELLS/schema/spell.schema.1.2.0.json`; the earlier `*.proposal.json` and proposal README remain historical context, not the active authoring target.

Every record contains exactly 20 top-level fields. The record separates:
- originating class spell list;
- class identity under which the character counts the spell;
- casting ability;
- feature owner and eligible source list;
- catalog access metadata versus a character's actual known/prepared state.

## 3. Repository and branch boundaries

All current task files are on `research/spell-library`. The PR remains #2, based on `main` at `9cebd16f6e599e11bb998595f6c814282e4bf8e1`. Do not merge. Research scope is data/schema/inventory/source evidence/tests/documentation only. Main Developer owns application code, adapter, UI, persistence, runtime behavior, and app acceptance tests.

## 4. Kanguen source perimeter

Kanguen 5eTürkçe 1.44.0 exposes three spell JSON files through its `data/spells/index.json`:
- PHB: 361 rows, blob SHA `770575ed2a44c7d1330b597459cb7b3fb348833b`.
- XGE: 95 rows, blob SHA `4e941ed1697a619e0cb3f84ca7eebca2c4296190`.
- SCAG: 4 rows, blob SHA `798b33b014da8bf0f6f36eaf321e0264c50bfdbf`.

Raw source locators are the corresponding files under `https://raw.githubusercontent.com/kanguen/kanguen.github.io/master/data/spells/`. The source index currently has PHB/XGE/SCAG only.

## 5. Full indexed spell inventory

The parsed source contains 460 rows and 460 distinct English-name-derived canonical IDs, with no duplicate IDs:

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

This is the complete inventory of the current Kanguen index, not a verified claim that every official 2014 supplement or all possible player spell access sources are covered. Other sourcebooks must be added only after the application's intended source perimeter is documented. No UA or 2024 material was included.

## 6. Legacy field/mechanics coverage

All 460 Kanguen rows have legacy casting-time, range, components, duration and description fields. 138 records include a higher-level text section. 262 have at least one legacy damage, save, resistance or condition tag. None of the 460 source rows contains the accepted canonical typed `effects[]` and `automation[]` model.

The inventory also stores each entry's spell level, school, primary source/page, direct class list names/IDs, Kanguen subclass occurrences, and whether its canonical ID occurs in the embedded local fallback. Race and feat access are not presumed absent merely because Kanguen's spell row does not list them.

## 7. Embedded local versus downloaded remote catalogues

The inspected A16.8 candidate file was a Library upload, not a tracked file on the GitHub main branch:
`GM_Masasi_08_6_17_ADAY_03_GM_KONTROLLU_AKSIYONLAR.html`.

Its embedded fallback has 159 entries:
- 28 level-0 cantrips;
- 60 first-level spells;
- 71 second-level spells.

The remote loader is `loadSpellCatalogue()`. It reads the Kanguen index and all indexed JSON files, normalizes the rows into runtime records, updates `SPELL_CATALOG` / `SPELL_BY_ID`, and stores a versioned snapshot under localStorage key `gm_masasi_spell_catalog_5eturkce_1440`. If remote loading fails, the embedded fallback remains active. These two sources are not the same thing and are now documented separately.

## 8. Identity reconciliation and legacy aliases

All 159 local fallback records now map to the 460-record remote indexed catalogue: 153 exact IDs plus six explicit alias mappings. There are no unmatched local fallback records. 301 remote records are not in the embedded fallback.

| Legacy local ID | Canonical indexed ID | Note |
|---|---|---|
| `detect_evil_good` | `detect_good_and_evil` | Source title order differs; confirm Turkish display correspondence before display rewrite. |
| `protection_from_evil_good` | `protection_from_evil_and_good` | Legacy slug omits “and”. |
| `purify_food_drink` | `purify_food_and_drink` | Legacy slug omits “and”. |
| `detect_poison_disease` | `detect_poison_and_disease` | Legacy slug omits “and”. |
| `hideous_laughter` | `tasha_s_hideous_laughter` | Legacy short title. |
| `hunters_mark` | `hunter_s_mark` | Legacy possessive separator. |

Do not generate replacement app records for these mappings. Keep aliases as an explicit migration/reconciliation layer.

## 9. Feature access and identity semantics

The existing feature registry contains 14 initial 2014 features covering Eldritch Knight, Arcane Trickster, Circle of the Land, Nature/Light/Arcana/Death Domains, Pact of the Tome, High Elf, Drow, Tiefling, Forest Gnome, Magic Initiate, and Spell Sniper. Batch access is generated from that registry plus direct source list records where its filters apply.

The model deliberately preserves source list, feature owner, resulting spell identity and casting ability separately. Example: Pact of the Tome owner is Warlock, but each selected cantrip may originate from any class list and counts as a Warlock spell. Death Domain/Reaper resulting spell identity remains explicitly unresolved rather than guessed. Feature registry completeness for levels 1–9 is still an active research task.

## 10. Batch 001: first nine PHB cantrips

File: `SPELLS/batches/batch-001-phb-cantrips.json`. Nine records, each exactly 20 fields:
1. Acid Splash — PHB p. 211.
2. Blade Ward — PHB p. 218.
3. Chill Touch — PHB p. 221.
4. Dancing Lights — PHB p. 230.
5. Druidcraft — PHB p. 236.
6. Eldritch Blast — PHB p. 237.
7. Fire Bolt — PHB p. 242.
8. Friends — PHB p. 244.
9. Guidance — PHB p. 248.

The nine are already present by ID in both catalogues; this delivery creates canonical research records, not duplicate app-runtime records. Effect coverage is separated by outcome (e.g., Chill Touch's attack, healing prevention and undead disadvantage; Druidcraft's four choices; Fire Bolt's creature/object attack and conditional ignition).

## 11. Source evidence and errata

Each record separates printed PHB 2014 `primary_rule` provenance from Kanguen 1.44.0 `translation_reference` provenance. Acid Splash additionally records the PHB errata source and restores the target-visibility restriction omitted from the Kanguen Turkish description. The other eight use the PHB printed-page locators and translated source rows. When public primary text is not licensed or available, book and page are still provided and URL is null.

## 12. Actual automated test results

Latest batch workflow:
- Run ID: `50578480743`
- URL: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50578480743
- Tested commit: `902def497e99ecc0565d832e66ce936caac8acf2`
- Branch: `research/spell-library`
- Conclusion: success.

At tested commit:
- Draft 2020-12 JSON Schema meta-validation: PASS.
- Nine full canonical records: 9/9 JSON Schema PASS.
- Exact 20-field contract and field-status map: 9/9 PASS.
- Separate semantic and mechanics test script: PASS.
- Local-to-remote mapping (153 exact + 6 aliases), direct class lists, feature owner references, source list/resulting class distinction, and one-to-one effect/automation IDs: PASS.
- Spell-specific vectors for acid, blade, chill, dancing lights, druidcraft, eldritch blast, fire bolt, friends, and guidance: 9/9 PASS.

The first run on the initial batch found a semantic-test assumption that a feature owner class must also be a source spell list. This was incorrect for features such as Pact of the Tome; the test was corrected to test owner route and originating list separately. The current run on the latest test commit passes. The separate old proposal workflow also succeeded on that commit; it is not an application/runtime test.

## 13. Files and relevant commits

- `SPELLS/schema/spell.schema.1.2.0.json` — production schema; commit `0eef18b3818bc2305dfaf42be25104224733b1a1`.
- `SPELLS/batches/batch-001-phb-cantrips.json` — nine records; commit `6e5a90408165245a59228b1c66d647bd256caa6a`.
- `SPELLS/inventory/catalogue-inventory-2014-kanguen-1.44.0.json` — full indexed inventory and alias-aware coverage; latest commit `e2fbdcd1dd2cc82831d5db0ee5d06200580284be`.
- `SPELLS/inventory/application-catalogue-reconciliation.json` — local/remote separation and aliases; latest commit `b500d236e088412dd302113878da6f17f47a7812`.
- `SPELLS/tests/validate_spell_batch_001_schema.py` — commit `09282dbf0e29fb1495ce94983dbf4d9fbefd6483`.
- `SPELLS/tests/validate_spell_batch_001_semantics.py` — latest test changes commit `902def497e99ecc0565d832e66ce936caac8acf2`.
- `.github/workflows/validate-spell-batch-001.yml` — commit `68816ee6576eee96e830a620e22cc0da2ca30e7d`.
- `SPELLS/PRODUCTION_PLAN_2014.md` — production sequencing and source boundaries.
- `PROJECT/RESEARCH_HANDOFF_BATCH_001_AND_FULL_INVENTORY.md` — this handoff.

Later documentation-only commits may advance branch HEAD; the Actions result above is pinned to the exact tested SHA.

## 14. Gaps, uncertainty and work not claimed

- The source index currently exposes only PHB, XGE and SCAG. Additional official 2014 sources may exist in the app's broader intended source support; coverage must be defined, not assumed.
- Full race/subclass/feat access has not been audited for all 460 spell levels. The current 14 features are an initial feature registry, not an exhaustive 2014 feature index.
- The local candidate HTML is not on GitHub main, so fallback counts refer to the exact Library file that was inspected.
- The alias `detect_evil_good` -> `detect_good_and_evil` has a title-order discrepancy requiring primary title/display confirmation.
- The 460-record inventory captures metadata coverage, not full mechanic resolution. Canonical effects and automation have not been authored for the remaining 451 spells.
- Kanguen's Turkish descriptions can omit source corrections; each production batch requires primary/errata comparison.
- No application HTML/JS, adapter, runtime or persistence test was performed by Research GPT. Those remain Main Developer responsibility.
- PR #2 was not merged.

## 15. Next production sequence and developer action

The 43-cantrip tranche is not a gate. Continue remaining level-0 cantrips in 5–10-record groups while level 1 and 2 source/access research proceeds in parallel. Begin the level-1 access-feature audit now, including subclass expanded/always-prepared routes and relevant racial/feat rules. Then produce mechanics-family batches across levels 1–9 rather than waiting for all cantrips to finish.

Main Developer review points:
1. Confirm the adapter consumes canonical 1.2.0 effects/access losslessly while preserving legacy IDs through the alias map.
2. Keep downloaded catalogue/cache source distinct from embedded fallback and canonical research transport.
3. Keep per-character choices in character persistence.
4. Add app runtime/integration tests separately; research Actions only validates data and semantics.
5. Keep PR #2 open/draft/unmerged until the normal app review process authorizes a merge.

