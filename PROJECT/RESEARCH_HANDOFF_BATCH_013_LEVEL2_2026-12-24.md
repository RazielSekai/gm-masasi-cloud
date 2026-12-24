# Technical handoff — Batch 013 / second-level research workpack

**Repository:** \`RazielSekai/gm-masasi-cloud\`  
**Branch:** \`research/spell-library\`  
**PR:** #2, open / draft / unmerged  
**Ruleset/schema:** D&D 5e 2014 / schema 1.2.0  
**Task:** PR #2 issue comment 8018497667, Batch 013 first eight level-2 spells.

## Delivery status

The implementation is staged for the canonical research workflow. This file must be completed with the exact tested commit SHA and the Actions run URLs after the pipeline runs. Do not report success until those results have been read back from GitHub Actions.

## Scope

Batch 013 includes these eight canonical backlog IDs:
\`aganazzar_s_scorcher\`, \`aid\`, \`alter_self\`, \`animal_messenger\`, \`arcane_lock\`, \`augury\`, \`barkskin\`, \`beast_sense\`.

Their primary locator hints and direct class-list IDs are read from \`SPELLS/inventory/canonical-backlog-2014.json\`. The builder independently rechecks the eight IDs, level, name, book code, printed page locator and non-empty unique direct class-list list before writing the workpack.

## New and changed implementation files

- \`SPELLS/tools/build_batch_013_research_workpack.py\`: authored research-stage 2014 mechanics and 10 typed effect candidates with matched automation.
- \`SPELLS/tools/compose_batch_effects.py\`: adds explicit recipe mappings for all 10 Batch 013 effect IDs; retains the stale-receipt stripping and exact effect-object merge guard from Batch 011/012.
- \`SPELLS/tools/test_compose_batch_effects.py\`: pins all 10 Batch 013 effect-to-recipe mappings.
- \`SPELLS/tests/validate_spell_batch_013_level02_research_drafts.py\`: 20-field, backlog/source, PDF-attestation guard, typed-effect schema, effect/automation parity, 2014 spell-mechanics and six negative-mutation checks.
- \`.github/workflows/validate-spell-batch-001.yml\`: adds Batch 013 prepare/hydrate, official authority audit, research dossier, shared-engine composition, workpack validator and 24-record pending-primary gate.
- \`SPELLS/reviews/REVIEW_013_BATCH_LEVEL2_RESEARCH_DELIVERY_2026-12-24.md\`: source/review decision record.
- \`SPELLS/reviews/REVIEW_013_OFFICIAL_AUTHORITY_SEARCH_2026-12-24.json\`: generated official-source search receipts and hash pins.
- \`SPELLS/workpacks/completed/batch-013-level-2.completed.json\`: generated completed research-stage workpack, not canonical spell data.

## Effect and automation counts

- Aganazzar's Scorcher: 1
- Aid: 1
- Alter Self: 3 distinct option effects (Aquatic option switching uses an action; Change Appearance preserves game statistics; clothing/equipment transformation is not defined by spell text and is not automated).
- Animal Messenger: 1
- Arcane Lock: 1
- Augury: 1
- Barkskin: 1
- Beast Sense: 1

**Expected total:** 10 typed effects + 10 one-to-one automation entries. The spell-level validator and composer receipts must confirm the actual result.

## Critical rules/version decisions

- Animal Messenger follows the 2014 no-save spell text. The 2024 revision's CHA save is excluded.
- Barkskin follows 2014 PHB AC floor 16, not the current Sage Advice AC 17 wording, which is treated as a revision/version conflict pending printed-PHB inspection.
- Aganazzar's Scorcher follows the backlog's XGE 2017 p.150 reprint locator; the digital spell-card's Elemental Evil Player's Companion provenance is noted for manual reprint verification.
- Beast Sense uses the special-senses / self-blinded-and-deafened wording as a review candidate because the hydrated Kanguen text omits that sentence. PHB p.217 PDF inspection is mandatory before canonical finalization.
- Augury's omen selection remains a DM decision; its repeat-casting random result remains a manual secret roll.

## Attestation / finalization gate

All eight Batch 013 primary_rule source rows must remain \`verified=false\`, \`page=null\`, \`blob_sha=null\`, and record status \`needs_review\` until user-owned PHB 2014 / XGE 2017 PDFs are privately indexed, printed pages manually inspected and \`attest-primary --confirm-page-inspected\` executed. Do not run the canonical finalizer. No \`SPELLS/batches/batch-013-level-2.json\` should be created.

Batches 011 and 012 remain unchanged, with their existing 16 primary attestations pending. Aggregate research-stage pending count: 24 records.

## CI results and exact SHA

Pending final update after the actual Actions runs. Only real run URLs and the exact tested SHA are to be written here.
