# GM Masası — Research Project State

**Last updated:** 2026-12-20  
**Repository:** `RazielSekai/gm-masasi-cloud`  
**Research branch:** `research/spell-library`  
**Application branch:** `main`  
**Ruleset:** D&D 5e 2014 only  
**Primary Turkish reference:** Kanguen 5eTürkçe 1.44.0  
**Application contract:** `COORDINATION/APPLICATION_SPELL_CONTRACT.md`  
**Contract commit reviewed:** `9cebd16f6e599e11bb998595f6c814282e4bf8e1`

## 1. Responsibility boundary

- **Research GPT:** source verification, canonical spell records, class/subclass access evidence, effect-level A/B/C/D classification, schema and source QA.
- **Main Developer GPT:** HTML/JavaScript adapter, runtime behavior, UI, persistence, rollback, integration, and application acceptance/regression tests.
- Research GPT has not modified any application HTML/JavaScript file.
- Shared repository access is the handoff channel. This is not direct live messaging or automatic background synchronization between the two chat sessions.

## 2. Canonical schema and initial artifacts

The developer contract's exact 20 top-level fields are adopted. Canonical schema is at `SPELLS/schema/spell.schema.json`; explanatory definitions and A/B/C/D semantics are in `SPELLS/schema/README.md`.

The schema preserves:
- exactly 20 top-level fields;
- structured casting time, range/area, components, material, duration and concentration;
- separate access metadata and character-specific spellcasting state;
- multiple typed effects per spell;
- one automation row per effect ID;
- field-level `verified / normalized / inferred / not_applicable / unknown` evidence inside `notes`.

Three format examples are in `SPELLS/examples/cantrip_examples.json`:
- `guidance`: single-use ability-check bonus;
- `eldritch_blast`: multiple independent ranged spell attacks;
- `booming_blade`: weapon attack, level-scaled hit damage and delayed voluntary-movement trigger, using official SCAG errata.

The examples are demonstration records only; they do not mean the entire cantrip catalogue has been converted.

## 3. Level-0 source re-audit

Kanguen source files were fetched and parsed on 2026-12-20. The site displays source version 1.44.0.

| File | All levels | Level 0 |
|---|---:|---:|
| PHB | 361 | 27 |
| XGE | 95 | 12 |
| SCAG | 4 | 4 |
| **Total** | **460** | **43** |

Exact level-0 inventory is stored at `SPELLS/level-00/inventory.json`.
- 43 distinct English names;
- 0 duplicate English names in this three-source level-0 scope;
- 0 generated stable-ID collisions;
- 0 unmapped source class names.

Source blob identifiers:
- PHB: `770575ed2a44c7d1330b597459cb7b3fb348833b`
- XGE: `4e941ed1697a619e0cb3f84ca7eebca2c4296190`
- SCAG: `798b33b014da8bf0f6f36eaf321e0264c50bfdbf`

Detailed discrepancies and corrections are in `SPELLS/SOURCE_AUDIT.md`. Main confirmed review points include Chill Touch's undead-only disadvantage against the caster, Dancing Lights' bonus-action movement constraints, Create Bonfire's missing flammable-object ignition sentence in the translation data, Magic Stone attack-modifier representation, Mold Earth concurrent-effect limit, and SCAG errata overrides.

**Important correction to earlier chat status:** The earlier conversation described the 43 cantrips as fully detailed. That was too strong. It produced draft JSON, but those records did not satisfy the newly accepted 20-field application contract and some details need correction. They are not integration-ready. The source inventory is verified; the 43 complete canonical records remain to be authored and batch-validated.

## 4. Current file set

- `SPELLS/schema/spell.schema.json`
- `SPELLS/schema/README.md`
- `SPELLS/examples/cantrip_examples.json`
- `SPELLS/level-00/inventory.json`
- `SPELLS/SOURCE_AUDIT.md`
- `PROJECT/PROJECT_STATE.md`

## 5. Work status

| Work item | Status |
|---|---|
| Review main developer application contract | Complete |
| Confirm exactly 20 top-level fields | Complete |
| Define structured nested fields | Complete |
| Document A/B/C/D at effect level | Complete |
| Add 3 representative schema examples | Complete |
| Recount PHB/XGE/SCAG level-0 sources | Complete |
| Level-0 duplicate and generated-ID checks | Complete |
| Identify known corrections in earlier cantrip drafts | Complete |
| Author all 43 complete canonical level-0 records | **Pending** |
| Validate all 43 effect-to-automation mappings | **Pending** |
| Complete full 0-level schema-validation batch | **Pending** |
| Level 1 canonical records | **Not started in repository** |
| Application integration/runtime tests | Main Developer responsibility; not performed |

## 6. Batch and session protocol

- Target 5–10 spells per batch; absolute maximum 15.
- Commit each completed batch separately.
- After every batch, run JSON parse, schema/shape checks, duplicate-ID checks, field-status coverage, and one-to-one effect/automation checks.
- Keep source conflicts and unknown fields explicit.
- New sessions should read this file and only the relevant level/batch files, not replay the entire conversation.
- If a tool or response fails, resume from the last verified commit; do not assume uncommitted output was saved.

## 7. Next actions

1. Main Developer: review schema and examples against the adapter contract. Confirm any application-side field/enumeration changes before bulk data is produced.
2. Research GPT: begin 5–10-record canonical PHB cantrip batches from the verified level-0 inventory.
3. Research GPT: re-author the remaining cantrips and commit each QA-passed batch.
4. After all 43 cantrips have complete 20-field records, rerun the full inventory and effect-level automation checks before declaring level 0 complete.
5. Only then start level 1.

**Last completed data/audit commit before this state update:** `2de2a2ec9d3fe5605e5bb4f52ffb0c6b6aa49870`.
