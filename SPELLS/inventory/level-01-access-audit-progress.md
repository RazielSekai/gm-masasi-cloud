# 2014 First-Level Access Audit Progress
**Baseline:** `f932f085fdd7576c2087dd11c625b6944278330d`  
**Branch:** `research/level-01-access-audit`  
**Ruleset:** D&D 5e 2014 only  
**State:** Research files committed; latest CI run passed on prior audit HEAD. Final source-provenance note is being added and will be revalidated.

## Coverage
- 72/72 PHB/XGE first-level spell inventory rows.
- 56/56 Kanguen subclass hint occurrences independently resolved.
- Outcomes: verified=56, corrected=0, rejected=0, unresolved=0.
- Direct class spell-list access separated from class-level spellcasting start.
- Feature routes distinguish always-prepared, expanded list, additional known, learned, innate, spellbook and ritual-book behavior.
- Artificer Initiate uses an Artificer-specific list, not Wizard.

## Deliverables
- `SPELLS/inventory/level-01-access-audit-matrix.1.0.0.json`
- `SPELLS/inventory/level-01-access-audit-report.md`
- `SPELLS/tests/validate_level01_access_audit.py`
- `SPELLS/tests/level01-access-audit-cases.json`
- `SPELLS/inventory/level-01-access-audit-progress.md`

## Latest verified CI run
- Run: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50951659749
- Tested HEAD: `4d15de4d9688030f404e8ec0179ea16b48ed8102`
- Audit validator: 72/72 spells, 165 direct routes, 486 feature routes, 56/56 hints, 16/16 negative mutations PASS.
- Protected regressions: all seven cantrip schema batches, 43/43 cantrip records, 417/417 direct progression, legacy 1.2.0 checks and Access Schema 1.1 proposal regression PASS.
- Five source-provenance conflicts (XGE Kanguen locator vs EEPC D&D Beyond Legacy credit) are now recorded and require licensed original-print review.

## Open decisions
1. Access Schema 1.1.0 remains proposal-only pending Main Developer approval.
2. Unspecified class identities remain unresolved for Ritual Caster, Book of Ancient Secrets, Fey/Shadow Touched, Artificer Initiate and Aberrant Dragonmark.
3. Book of Ancient Secrets casting ability unresolved.
4. Original licensed source spot-check required where not directly accessible.
5. DMG/SCAG/XGE optional campaign gates need a decision.
6. Ravnica, Strixhaven and Dragonlance excluded.

## Exact CI commands
1. `python SPELLS/tests/validate_level01_access_audit.py`
2. `python SPELLS/tests/validate_spell_batch_001_schema.py`
3. `python SPELLS/tests/validate_spell_batch_001_semantics.py`
4. `python SPELLS/tests/validate_json_schema_1_2_0.py`
5. `python SPELLS/tests/validate_access_semantics_1_2_0.py`
6. `python SPELLS/tests/validate_access_schema_1_1_proposal.py`

No canonical access records, accepted spell schema, cantrip data, app/runtime/UI/Supabase or PR #2 files were changed.

