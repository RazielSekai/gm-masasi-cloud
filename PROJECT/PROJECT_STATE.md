# GM Masası — Research Project State

**Last updated:** 2026-12-20  
**Repository:** RazielSekai/gm-masasi-cloud  
**Research branch:** research/spell-library  
**Ruleset:** D&D 5e 2014 only  
**Spell inventory scope:** 43 cantrips from PHB (2014), XGE, and SCAG  
**Access evidence:** Any official 2014-era source, including DMG and official errata  
**Primary Turkish reference:** Kanguen 5eTürkçe 1.44.0  
**Main Developer decision:** PR #2 comment 7879315135  
**Application contract:** COORDINATION/APPLICATION_SPELL_CONTRACT.md (main commit 9cebd16f6e599e11bb998595f6c814282e4bf8e1)

## 1. Responsibility boundary

- Research GPT: official rules/source research, canonical spell records, class/subclass/race/feat access evidence, effect-level A/B/C/D classification, schema proposals and data QA.
- Main Developer GPT: application HTML/JavaScript adapter, runtime behavior, UI, persistence, rollback, integration, and acceptance/regression tests.
- Research work is restricted to research/spell-library.
- No application HTML/JS file was changed in this task.
- PR #2 remains open/draft/unmerged. No merge is authorized.

## 2. Main Developer's latest decision

Decision: https://github.com/RazielSekai/gm-masasi-cloud/pull/2#issuecomment-7879315135

The first spell inventory is exactly 43 cantrips from PHB (2014), XGE, and SCAG. Access evidence may cite other official 2014-era sources, including DMG Reaper and applicable errata. No 2024 rules, UA, or other supplement spell inventories are to be added.

The data model distinguishes:
1. originating/source class spell list;
2. resulting spell-class identity for the character;
3. casting ability.

It supports racial fixed grants and racial list choices, specific lists and any-list selection, shared or independent list bindings, filters, mandatory spells, counts/progression, and a separate versioned feature registry.

## 3. Schema 1.2.0 proposal

**Proposal only. Not approved for canonical authoring.**

The previous SPELLS/schema/spell.schema.json 1.1.0 file remains unchanged. The new proposal is SPELLS/schema/spell.schema.1.2.0.proposal.json.

The proposal preserves exactly 20 top-level canonical spell fields. Its access entry replaces the single eligible_list_class_id with:
- eligible_list_mode: not_applicable, specific_class_lists, or any_class_list;
- eligible_list_class_ids: unique canonical class IDs; non-empty for specific lists and empty for any-list/not-applicable.

Racial list choices use scope=race, race_id, feature_id, and access_type=feature_choice. Fixed racial grants use scope=race, access_type=racial, and no eligible source list.

The feature registry stores spell_class_identity and casting_ability at feature level, including for fixed grants. Unresolved identity is explicit rather than guessed.

## 4. Feature-access registry

- Dataset: SPELLS/access-features.json, version 1.0.0.
- Registry schema: SPELLS/schema/access-feature.schema.1.0.0.json, version 1.0.0.
- 14 initial feature records:
  1. Eldritch Knight spellcasting cantrips.
  2. Arcane Trickster spellcasting cantrips, with Mage Hand required.
  3. Circle of the Land Bonus Cantrip.
  4. Nature Domain Acolyte of Nature.
  5. Light Domain Bonus Cantrip.
  6. Arcana Domain Arcane Initiate.
  7. Pact of the Tome.
  8. Death Domain Reaper.
  9. High Elf Cantrip.
  10. Drow Magic.
  11. Tiefling Infernal Legacy.
  12. Forest Gnome Natural Illusionist.
  13. Magic Initiate (2014).
  14. Spell Sniper (2014).

The registry stores owner route, acquisition, grant/choice kind, selection count, progression, source lists, list binding, spell-level/school/attack filters, mandatory spell IDs, resulting identity, casting ability, and primary/errata provenance.

## 5. Proposal artifacts

- SPELLS/schema/spell.schema.1.2.0.proposal.json
- SPELLS/schema/access-feature.schema.1.0.0.json
- SPELLS/access-features.json
- SPELLS/schema/README-1.2.0-proposal.md
- SPELLS/examples/access-model-examples.1.2.0.json
- SPELLS/tests/access-model-cases.1.2.0.json
- SPELLS/tests/validate_json_schema_1_2_0.py
- SPELLS/tests/validate_access_semantics_1_2_0.py
- SPELLS/tests/requirements-validation.txt
- .github/workflows/validate-spell-access-proposal.yml

Access examples are fragments only, not full 20-field spell records.

## 6. Source locator corrections

- Arcana Domain / Arcane Initiate: corrected from SCAG p. 106 to SCAG p. 125.
- High Elf Cantrip: corrected to PHB p. 23.
- Death Domain / Reaper: DMG p. 96.
- Nature Domain / Acolyte of Nature: PHB p. 62 plus PHB errata.
- Primary printed rules, Kanguen translation, and official errata remain separate source roles.

The individual feature sources must still be checked against printed sources during per-feature/batch QA.

## 7. Validation results (GitHub Actions, actual HEAD)

Latest verified run: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50573825151

Run ID: `50573825151`; workflow: `Validate spell access schema proposal`; branch: `research/spell-library`; checked-out HEAD: `d20a6606096210110806a74258d74e76ee39bf81`; conclusion: **success**.

**Actual JSON Schema validator (`jsonschema` 4.26.0 / Draft 2020-12):**
- Schema meta-validation: 2/2.
- Feature registry: valid (14 feature records).
- Access examples: 14/14 valid.
- Access-entry fixtures: 14 positive + 10 negative = 24/24 expected outcomes.

**Custom semantic harness (separate from JSON Schema):**
- Selection vectors: 13/13 expected outcomes (6 valid, 7 invalid).
- Feature-reference/owner vectors: 3/3 expected outcomes.
- Inventory boundary, feature IDs, selected spell-to-class-list membership, owner routes, source/result class identity, casting ability metadata, list binding, filters, mandatory spell IDs, counts and progression: PASS.

Two test layers are separate.

**Actual JSON Schema layer**
- Python jsonschema Draft 2020-12.
- Checks both schema documents with Draft202012Validator.check_schema.
- Validates all 14 feature registry records.
- Validates all 14 access-only examples and the positive/negative access fixtures.

**Custom semantic layer**
- Registry feature IDs and owner-route equality.
- Source-list mode and class-list equality.
- Source list versus resulting spell-class identity.
- Casting ability and owner-class/subclass constraints.
- Shared versus independent selection lists.
- Any-list selections and filters.
- Selection counts and progression.
- Necromancy filter for Reaper.
- Attack-roll filter for Spell Sniper.
- Mandatory Mage Hand for Arcane Trickster.
- Fixed/mandatory spell references against the 43-entry inventory.
- Selected spells must belong to the selected class list.

The first Actions attempts exposed and fixed a validator path error (`schema/` instead of `SPELLS/schema/`). The successful run above checked out the exact PR head SHA `d20a6606096210110806a74258d74e76ee39bf81`; the run logs independently show both validation steps completed successfully.

Application runtime tests are not part of these tests and remain the Main Developer's responsibility.

## 8. Inventory boundary

The inventory remains unchanged:
- PHB: 27
- XGE: 12
- SCAG: 4
- Total: 43

Raw source blob SHAs:
- PHB: 770575ed2a44c7d1330b597459cb7b3fb348833b
- XGE: 4e941ed1697a619e0cb3f84ca7eebca2c4296190
- SCAG: 798b33b014da8bf0f6f36eaf321e0264c50bfdbf

All 43 are cantrips with unique English names and generated IDs. The inventory is not a claim that 43 complete canonical records exist.

## 9. Work intentionally held

- 43 complete canonical spell records: not authored.
- Bulk authoring: on hold pending explicit schema/adapter approval.
- Schema 1.2.0: proposal only.
- App runtime/integration tests: not performed.
- PR #2 merge: not performed.

## 10. Next gate

1. Obtain a successful post-fix Draft 2020-12 validator run.
2. Run and inspect custom semantic tests separately.
3. Correct all failures before calling the proposal validated.
4. Main Developer reviews the 1.2.0 proposal, registry schema/data, examples, and tests.
5. Main Developer confirms the lossless adapter and character-choice persistence boundary.
6. Only after explicit approval may canonical spell authoring begin in 5–10 record batches (maximum 15).
