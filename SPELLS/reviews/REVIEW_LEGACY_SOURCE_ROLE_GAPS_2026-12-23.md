# REVIEW — Legacy spell records missing a separate errata source role

**Date:** 2026-12-23  
**Ruleset:** D&D 5e (2014)  
**Scope:** Canonical batches 001–003 only  
**Status:** Evidence-metadata gap identified; research decision still required. No canonical spell record was modified by this audit.

## Finding

A repository-wide audit of the current 99 canonical spell records found that 21 records in Batches 001–003 contain primary_rule and translation_reference source roles but do not contain a separate errata source role.

All 21 records currently have status "verified" and both recorded source rows have verified=true. That does not prove that an errata review was or was not performed; it means the separate errata review provenance is not represented in the canonical record. This review does not fabricate a negative errata finding or add an unverified source row to a canonical spell.

New batches are already protected by the universal helper's finalizer, which requires exactly one primary_rule, one translation_reference, and one errata role, with a pinned blob SHA on the translation reference.

## Affected records

| Batch | Spell ID | PHB page | Current status |
|---|---|---:|---|
| 001 | blade_ward | 218 | verified |
| 001 | chill_touch | 221 | verified |
| 001 | dancing_lights | 230 | verified |
| 001 | druidcraft | 236 | verified |
| 001 | eldritch_blast | 237 | verified |
| 001 | fire_bolt | 242 | verified |
| 001 | friends | 244 | verified |
| 001 | guidance | 248 | verified |
| 002 | light | 255 | verified |
| 002 | mage_hand | 256 | verified |
| 002 | mending | 259 | verified |
| 002 | poison_spray | 266 | verified |
| 002 | ray_of_frost | 271 | verified |
| 002 | sacred_flame | 272 | verified |
| 003 | message | 259 | verified |
| 003 | produce_flame | 269 | verified |
| 003 | resistance | 272 | verified |
| 003 | shillelagh | 275 | verified |
| 003 | shocking_grasp | 275 | verified |
| 003 | spare_the_dying | 277 | verified |
| 003 | vicious_mockery | 285 | verified |

## Required remediation

For each listed record, inspect the applicable official 2014 PHB errata and add a distinct errata source row containing the actual reviewed source/version and result. If no spell-specific change applies, record that conclusion only after review. If review cannot be substantiated, keep the provenance gap explicit and consider downgrading the record status; do not silently treat a missing row as "no errata".

Do not rewrite spell mechanics, translated descriptions, or page locators as part of this metadata-only review unless a separate evidence-based finding requires it.

## Audit controls

The global canonical validator now checks, for every record:
- exact direct class-list parity with the 460-row inventory;
- no duplicate effect_id or automation ID, with one-to-one set equality;
- no duplicate source IDs;
- a verified status cannot coexist with unknown field evidence or an unverified source.

The 21 legacy source-role gaps are emitted as a visible CI warning and are not silently counted as fully provenance-complete.
