# Research Handoff: Batch 002 and Feature-Filter Audit

**Date:** 2026-12-20  
**Audience:** Ana Geliştirici Kamil  
**Repository:** RazielSekai/gm-masasi-cloud  
**Branch:** research/spell-library  
**PR:** #2, open / draft / unmerged  
**Rules boundary:** D&D 5e 2014; no 2024 rules or Unearthed Arcana.

## 1. Delivery summary

Batch 001's invalid Acid Splash / Spell Sniper access was removed. The semantic test suite was upgraded from checking only that access references existed to recomputing feature eligibility from typed spell mechanics and the registry filters. Batch 002 adds six complete PHB cantrip records. A parallel level 1–9 metadata/access progress audit is recorded.

## 2. Current branch and PR state

The tested data/test commit is 615b7f5520f22381de712fa7bc595e5d348e96d3. PR #2 remains open, marked draft, and unmerged. All commits are on research/spell-library.

## 3. Batch 001 correction

Acid Splash has a Dexterity saving throw and no typed melee/ranged spell attack. Its access row for feat.spell_sniper_2014 was removed. A dedicated negative assertion now protects this rule so the same mistake cannot silently return.

## 4. Typed attack detection rule

The validator treats a spell as having a qualifying spell attack only when an effect has kind=attack and its typed attack.type is melee_spell_attack or ranged_spell_attack. Prose, damage fields, saving throws, and untyped details do not satisfy Spell Sniper's requires_attack_roll filter.

## 5. Registry filter recomputation

For every spell in all canonical batch files, the validator recomputes:
- fixed grants from fixed_spell_ids;
- spell level eligibility from spell_level_filter;
- school restrictions from allowed_schools;
- attack-roll requirements from typed effects;
- specific/any class-list eligibility from source_class_list_ids;
- exact eligible_list_class_ids intersection;
- mandatory spell identity references and mandatory access presence.

It also checks feature owner scope/class/subclass/race, access_type, acquisition level, and source code. Death Domain Reaper adds the single-creature-target condition in addition to necromancy school.

## 6. Negative mutation suite

Five deliberately corrupted cases are expected to fail and are now rejected:
1. Forged Spell Sniper access on Acid Splash.
2. Forged Death Domain Reaper access on Acid Splash, which is not necromancy.
3. Changing Eldritch Knight's allowed level range to 1–3 while cantrip access remains.
4. Forging Bard into Acid Splash's Wizard-only eligible list intersection.
5. Replacing Arcane Trickster's mandatory Mage Hand ID with an unknown spell ID.

All 5/5 are rejected.

## 7. Batch 002 inventory

The new batch contains six PHB 2014 cantrips:
- Light (PHB p.255)
- Mage Hand (PHB p.256)
- Mending (PHB p.259)
- Poison Spray (PHB p.266)
- Ray of Frost (PHB p.271)
- Sacred Flame (PHB p.272)

Each record has exactly 20 top-level schema fields, a complete field_status_map, separate primary-rule and translation-reference provenance, typed effects, and matching automation rows. The batch is stored at SPELLS/batches/batch-002-phb-cantrips.json.

## 8. Batch 002 access-path coverage

The records include direct source class lists and registry-derived feature routes:
- Light: Light Domain fixed grant, Wizard-list routes, Pact of the Tome, High Elf, and Magic Initiate as applicable.
- Mage Hand: explicitly retains Arcane Trickster's mandatory spell selection, plus the valid Wizard-list, Pact, High Elf, and Magic Initiate routes.
- Mending: Bard/Cleric/Druid/Sorcerer/Wizard direct lists with relevant Wizard, Druid, Pact, High Elf, and Magic Initiate feature routes.
- Poison Spray: Druid/Sorcerer/Warlock/Wizard direct lists with eligible Wizard/Druid/Pact/High Elf/Magic Initiate routes.
- Ray of Frost: valid Spell Sniper route because it has a typed ranged spell attack.
- Sacred Flame: no Spell Sniper route; Pact of the Tome and Magic Initiate routes remain.

## 9. Batch 002 mechanics and automation

The six records contain seven effect/automation pairs because Ray of Frost is represented as two distinct effects:
- Light: object illumination, size cap, bright/dim radii, opaque-cover and dismissal/recast rules, conditional Dexterity save for an object held/worn by a hostile creature.
- Mage Hand: spectral hand, 30-foot movement/control boundaries, 10-pound capacity, permitted object interactions, forbidden attacks/magic-item activation; tier C only for unenumerated environmental adjudication.
- Mending: one break/tear, maximum one-foot dimension, physical repair without restoring magic.
- Poison Spray: Constitution save, poison damage and character-level scaling, no attack-roll mechanic.
- Ray of Frost: ranged spell attack, cold damage scaling, speed reduction only on hit until caster's next turn starts.
- Sacred Flame: Dexterity save, radiant damage scaling, target visibility, and no benefit from cover.

## 10. Provenance

Primary rule references are the 2014 Basic Rules spell text cross-referenced to the PHB page locators. Kanguen 5eTürkçe 1.44.0 is kept separately as translation_reference, not primary authority. Kanguen raw file blob SHA: 770575ed2a44c7d1330b597ca7eebca7b3fb348833b. The source URL and version are embedded in each record.

## 11. Schema validation

The generalized schema test uses the accepted Draft 2020-12 JSON Schema and checks every batch-*.json file. It verifies each record has exactly the 20 required top-level fields and one evidence/status map covering those same fields.

Command: python SPELLS/tests/validate_spell_batch_001_schema.py

Result at tested SHA: Batch 001 9/9; Batch 002 6/6; total 15/15 JSON Schema and 20-field/status-map records PASS.

## 12. Semantic validation

The semantic test checks the 460-record inventory baseline, local/remote reconciliation, source class lists, feature owner fields, filters, mandatory/fixed grants, provenance roles, typed effect/automation parity, and batch-specific mechanics.

Command: python SPELLS/tests/validate_spell_batch_001_semantics.py

Result at tested SHA: cross-record filters PASS; five negative mutations rejected; all effect/automation IDs match; Batch 001 9/9 and Batch 002 6/6 mechanics vectors PASS.

## 13. GitHub Actions evidence

Tested commit: 615b7f5520f22381de712fa7bc595e5d348e96d3.
- Validate canonical spell batches: run 50580467582, success.
- Validate spell access schema proposal: run 50580467516, success.

Batch run URL: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50580467582

The previous runs that failed on the first schema attempt correspond to pre-fix commits 91e6422 and bab7d02. Their root causes were corrected before the passing 7a5effca run: missing normalized school field, malformed copied blob SHA, and one semantic test fixture pointing to a spell not yet present in batch 002.

## 14. Parallel level 1–9 audit

Current index count is 460 (PHB 361, XGE 95, SCAG 4), of which 417 are levels 1–9. Subclass metadata occurrences from Kanguen are mapped for levels 1–5 (328 occurrences across 167 spell rows), but Kanguen reports zero subclass rows for levels 6–9. This is a metadata gap, not evidence of no official access. The current 14-entry feature registry is level-0 only and cannot be treated as a complete higher-level access catalogue.

The direct-class-list matrix and source limitation are recorded in SPELLS/inventory/level-01-09-access-audit-progress.md. Primary-source verification of higher-level subclass, domain, race and feat access remains ongoing.

## 15. Boundaries and next actions for Main Developer

Research branch only. No application HTML/JS, runtime adapter, Supabase, or merge action was performed. PR #2 must remain open/draft/unmerged.

Next research work: continue the remaining 28 cantrips in 5–10 spell groups while levels 1–9 source/access research proceeds in parallel. Extend feature registry only after source-backed rules are verified. Main Developer can review Batch 002 and the stronger generic filter tests, then continue runtime/adapter integration independently.
