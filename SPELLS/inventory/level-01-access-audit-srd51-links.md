# SRD 5.1 link to the first-level access audit

This note connects the current 72-spell first-level access preflight to `SPELLS/inventory/srd-5.1-460-spell-crosswalk.json`.

## What the crosswalk adds

Each first-level record now carries:
- `srd_5_1.status`: exact match, verified title alias, or not present in SRD 5.1;
- SRD spell title and CC-BY-4.0 marker only when an SRD spell match exists;
- SRD direct class-list IDs and the SRD PDF class-list page locators.

The preflight remains **72/72** and the existing **56 Kanguen subclass hints** are preserved. The access-audit schema gate remains unchanged.

## Interpretation guardrails

1. SRD presence is a statement about the spell entry, not proof that the racial, feat, subclass, expanded-list or always-prepared feature is itself in SRD.
2. SRD absence is not the same as absence from D&D 5e (2014). PHB content outside the SRD and XGE/SCAG entries remain valid catalogue candidates under their own source books.
3. An SRD class-list match may verify a direct spell list only. It does not prove any feature-derived route or resulting class identity.
4. All 56 Kanguen subclass hints still require the separate primary-source access review; no hint was promoted automatically because a spell is present in SRD.

## Existing source corrections remain independent

Create Bonfire's XGE p.152 object-ignition correction and the earlier preflight schema blockers are unchanged. The SRD crosswalk provides a licensing and source-scope layer; it does not replace the feature access research.
