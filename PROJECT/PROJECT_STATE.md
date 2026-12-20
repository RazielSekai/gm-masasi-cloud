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
- Research work remains isolated to `research/spell-library`; no application HTML/JavaScript file was changed.
- PR #2 remains a draft and must not be merged until the main developer accepts the schema and adapter boundary.

## 2. Review response and schema version 1.1.0

Main Developer review: https://github.com/RazielSekai/gm-masasi-cloud/pull/2#issuecomment-7878412668

The review accepted the 20-field shape, field-status map, A/B/C/D semantics, three example mechanics, and source inventory. Its requested changes are implemented in schema version **1.1.0**:

- `accessEntry` has explicit `feature_id` and `race_id` owner identifiers plus conditional scope/access-type validation.
- `feature_choice` requires a feature identity and an eligible source class list. All other access types require `eligible_list_class_id: null`.
- README distinguishes class-rule acquisition modes (`known`, `prepared`, `spellbook`, `ritual_book`) from actual character state.
- The runtime mapping preserves owner route and eligible source list; a borrowed-list choice must never be flattened into direct subclass access or a legacy `subclasses[]` flag.
- `effects[].trigger` and `effects[].target` are typed objects. Events cover cast/application, attack/save resolution, ability checks, turn boundaries, movement, area entry/exit, duration/resource/use expiration.
- Booming Blade's delayed effect listens for voluntary target movement of at least 5 feet, is armed only after the on-hit thunder effect resolves, and expires at the caster's next turn start.
- A/B/C/D documentation explicitly says missing application code is not GM adjudication and does not justify C/D.
- Examples now separate `primary_rule`, Kanguen `translation_reference`, and official `errata` (Booming Blade).

## 3. Artifacts

- `SPELLS/schema/spell.schema.json` — schema 1.1.0.
- `SPELLS/schema/README.md` — access/event/source/automation semantics.
- `SPELLS/examples/cantrip_examples.json` — three updated demonstration records.
- `SPELLS/tests/access-entry-cases.json` — positive and negative access-entry vectors.
- `SPELLS/level-00/inventory.json` — unchanged, verified 43-entry source inventory.
- `SPELLS/SOURCE_AUDIT.md` — unchanged source hashes/counts and discrepancy register.
- `PROJECT/PROJECT_STATE.md` — current workflow state.

## 4. Validation status

The Booming Blade arming dependency was tightened after a final semantic review: a miss must not arm the delayed movement listener. It now depends on the on-hit thunder effect. The README typo in the canonical field-boundary sentence was also corrected.

The update is checked by a custom structural/semantic harness for:
- JSON parsing;
- exact 20-field top-level shape and complete field-status coverage;
- unique effect IDs and one-to-one effect/automation IDs;
- access conditional rules against every positive/negative fixture case;
- typed trigger/target shape and event-specific condition requirements;
- primary-rule and translation source separation in each example, plus errata for Booming Blade;
- inventory counts PHB 27, XGE 12, SCAG 4, total 43, with unique English names and IDs.

This is a custom structural/semantic harness, not a claim that an external AJV/JSON Schema validator or the application runtime was run. Application/runtime tests remain the main developer's responsibility.

## 5. Work intentionally held

- 43 canonical level-0 spell records: **not authored**.
- Bulk authoring: **on hold pending schema approval**.
- Level 1 records: not started.
- Application integration/runtime tests: not performed here.

The three examples are demonstrations, not a 43-record batch. Inventory count does not imply canonical record completion.

## 6. Next gate

1. Main Developer reviews schema 1.1.0, access fixtures, and updated examples.
2. Main Developer confirms the lossless adapter/selection-resolver boundary and typed event payload compatibility.
3. Only after explicit schema approval may research authoring begin in 5–10 record batches (maximum 15).
4. PR remains draft; no merge is performed by this research branch.
