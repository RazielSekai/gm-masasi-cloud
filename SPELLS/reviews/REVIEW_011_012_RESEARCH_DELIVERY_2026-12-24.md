# Batch 011–012 research delivery status
**Date:** 2026-12-24  
**Repository:** `RazielSekai/gm-masasi-cloud`  
**Branch:** `research/spell-library`  
**Ruleset:** D&D 5e 2014  
**Accepted schema:** `SPELLS/schema/spell.schema.1.2.0.json` (unchanged)

## Scope and current result
The 16 assigned 1st-level spells are represented in two eight-record research workpacks:
- Batch 011: Magic Missile, Purify Food and Drink, Ray of Sickness, Searing Smite, Silent Image, Sleep, Snare, Speak with Animals.
- Batch 012: Tasha's Hideous Laughter, Tenser's Floating Disc, Thunderous Smite, Thunderwave, Unseen Servant, Witch Bolt, Wrathful Smite, Zephyr Strike.

The tracked research workpacks contain 36 typed effects and 36 matching automation entries. The spell-specific research validator checks the 16-record set, source roles, effect/automation parity, composer receipts, and spell mechanics.

## Source and errata evidence
- Kanguen 5eTürkçe 1.44.0 is retained only as a translation reference with pinned source blob IDs.
- Official PHB 2014 / XGE 2017 errata and official consolidated errata references were fetched and SHA-pinned by the shared research engine. Per-spell errata source rows are attached to the research workpacks. A search candidate is not an automatic ruling; no missing named match is interpreted as proof that no errata exists.
- Applicable Sage Advice source rows are retained separately from errata rows.
- D&D Beyond's official 2014 Basic Rules spell text was cross-checked for the PHB entries available on that digital compendium. This does not replace a check of the physical printing or of the user's owned PDF.

## Mandatory composer adapter correction
The previous canonical batch workflow reached the Batch 011 composer step but stopped because old per-effect receipt notes were fed back into the engine. The engine correctly emitted fresh receipts, and the merge helper then found two notes for the same effect.

`SPELLS/tools/compose_batch_effects.py prepare` now removes only old generated `Typed effect ... composed with recipe ...` receipt notes from its temporary composer input. It preserves authored effects in the expected input, all non-receipt notes, and the exact source IDs. The engine still composes the effects through `spell_batch_builder.py research compose-effects`; the helper compares the resulting effect objects and retains one fresh receipt per effect.

Regression tests cover stale-receipt stripping, exact single-receipt merge, and rejection of duplicate fresh receipts.

## Primary-print attestation gate
Canonical finalization remains blocked until the user-owned PHB 2014 and XGE 2017 PDFs are privately indexed and each printed spell page is manually inspected and attested through:

`python SPELLS/tools/spell_batch_builder.py research index-primary ...`  
`python SPELLS/tools/spell_batch_builder.py research audit-primary ...`  
`python SPELLS/tools/spell_batch_builder.py research attest-primary ... --confirm-page-inspected`

The current workpacks deliberately retain `primary_rule.verified=false`, `page=null`, and `blob_sha=null`. Inventory locators such as PHB p.257 or XGE p.165 are not substitutes for page attestation. No finalizer gate is bypassed and no canonical batch JSON is written until the required evidence exists.

## Protected boundaries
No accepted schema, cantrip batch, application/runtime, UI, Supabase, migration, live record, main branch, or PR #12 change is part of this work. PR #2 remains open, draft, and unmerged.
