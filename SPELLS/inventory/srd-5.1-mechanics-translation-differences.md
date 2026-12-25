# SRD 5.1 — 460-spell mechanics and translation comparison

**Baseline:** Kanguen 5eTürkçe 1.44.0; 460 catalogue records  
**SRD:** System Reference Document 5.1; 319 spell descriptions; D&D 5e (2014)  
**Date:** 2026-12-22  
**Crosswalk:** `SPELLS/inventory/srd-5.1-460-spell-crosswalk.json`

## 1. Coverage result

| Status | Records | Meaning |
|---|---:|---|
| Exact title match | 301 | Normalized local spell title equals SRD 5.1 title |
| Verified alias/name variant | 18 | Same spell, but SRD 5.1 uses a different title |
| Not present in SRD 5.1 | 141 | Outside this SRD spell corpus only |
| Ambiguous / unresolved | 0 | No unresolved title match remains |

The crosswalk covers **460/460** local spell IDs exactly once. Every one of the 319 SRD spell descriptions maps to exactly one local catalogue record after the 18 verified title aliases. The SRD is therefore a subset of this 460-record inventory, not a replacement catalogue.

### By source family

| Local source | Total | Exact | Alias | Not in SRD 5.1 |
|---|---:|---:|---:|---:|
| PHB | 361 | 301 | 18 | 42 |
| XGE | 95 | 0 | 0 | 95 |
| SCAG | 4 | 0 | 0 | 4 |
| **Total** | **460** | **301** | **18** | **141** |

The 141 absent entries must not be labelled “not in 2014 D&D”. They include 42 PHB-indexed spells that are outside the SRD subset, all 95 XGE records, and all four SCAG records.

## 2. Verified title variants

| Local catalogue title | SRD 5.1 title | Classification |
|---|---|---|
| Detect Good and Evil | Detect Evil and Good | Title/order variant |
| Tasha's Hideous Laughter | Hideous Laughter | SRD title variant |
| Melf's Acid Arrow | Acid Arrow | SRD title variant |
| Nystul's Magic Aura | Arcanist's Magic Aura | SRD title variant |
| Leomund's Tiny Hut | Tiny Hut | SRD title variant |
| Evard's Black Tentacles | Black Tentacles | SRD title variant |
| Leomund's Secret Chest | Secret Chest | SRD title variant |
| Mordenkainen's Faithful Hound | Faithful Hound | SRD title variant |
| Mordenkainen's Private Sanctum | Private Sanctum | SRD title variant |
| Otiluke's Resilient Sphere | Resilient Sphere | SRD title variant |
| Bigby's Hand | Arcane Hand | SRD title variant |
| Rary's Telepathic Bond | Telepathic Bond | SRD title variant |
| Mordenkainen's Magnificent Mansion | Magnificent Mansion | SRD title variant |
| Mordenkainen's Sword | Arcane Sword | SRD title variant |
| Tenser's Floating Disk | Floating Disk | SRD title variant |
| Otiluke's Freezing Sphere | Freezing Sphere | SRD title variant |
| Drawmij's Instant Summons | Instant Summons | SRD title variant |
| Otto's Irresistible Dance | Irresistible Dance | SRD title variant |

These are name crosswalks, not rule substitutions. The local catalogue's PHB-origin title is retained; the SRD title is a separate source-side identifier.

## 3. Mechanical field comparison

The crosswalk compared all 319 matched entries using the official PDF as authority and a secondary structured 2014 dataset only as a candidate-extraction aid.

| Field | Result for 319 SRD matches | Notes |
|---|---|---|
| Spell level | 319/319 aligned | No level mismatch found |
| School | 319/319 aligned after PDF verification | Three secondary-helper values were wrong; the official PDF confirms the Kanguen values |
| Direct class lists | 319/319 aligned after PDF verification | Five secondary-helper class-list values were wrong; official PDF class lists confirm the Kanguen values |
| Casting time | 319/319 aligned after Turkish/English unit normalization | No rule difference found |
| V/S/M presence | 319/319 aligned | Material wording is translated; this compares component presence, not literal English prose |
| Ritual marker | 319/319 aligned | No mismatch found |
| Concentration/duration | 319/319 aligned after normalization | “Up to”, plural units and “permanent/until dispelled” representation differences are normalized |
| Range | Area geometry remains a manual review flag | The secondary helper often collapses `Self (15-foot cone)` to `Self`; Kanguen retains shape and distance. Use the PDF entry for exact cone/line/radius geometry. |
| Higher-level casting | 90 SRD clauses are present in Kanguen; Kanguen has 2 additional PHB-source clauses not present in SRD 5.1 | See below; do not treat the two local-only clauses as SRD content |

### Secondary structured-data corrections required

A deprecated 5e-bits 2014 JSON export was useful for finding candidate records, but it is not the primary source. Direct PDF inspection revealed five class-list errors and three school errors in that secondary export. These were corrected in the crosswalk using the SRD PDF (Spell Lists pp.104–113 and the exact Spell Descriptions headings):

| Spell | Secondary export problem | Official SRD PDF result |
|---|---|---|
| Faerie Fire | Bard list omitted | Bard p.104 and Druid p.107 |
| Create Food and Water | Druid list incorrectly added | Cleric p.106 and Paladin p.108 |
| Meld into Stone | Druid list omitted | Cleric p.106 and Druid p.107 |
| Arcane Eye | Cleric list incorrectly added | Wizard pp.111–113 |
| Divination | Druid list incorrectly assigned | Cleric p.106 |
| Revivify | School incorrectly says Conjuration | Necromancy, spell entry p.175 |
| Mass Cure Wounds | School incorrectly says Conjuration | Evocation, spell entry p.162 |
| Mass Heal | School incorrectly says Conjuration | Evocation, spell entry p.162 |

This is an important provenance lesson: an SRD API mirror is a convenience, not a substitute for the published SRD.

### Higher-level clauses outside SRD scope

The secondary description census has 90 higher-level clauses. Kanguen carries a corresponding `entriesHigherLevel` entry for all 90. Kanguen also has higher-level entries on **Animal Friendship** and **Heroism**, while the SRD 5.1 PDF descriptions for those spells do not include higher-level sections. Preserve these as PHB-source material; do not import them into the SRD-derived dataset or treat their absence from SRD as a translation error.

## 4. Translation/title observations

- The 18 alias cases are the clear title-level translation/source naming differences. They should retain both the catalogue title and the exact SRD title; do not overwrite the local spell ID/name.
- The Turkish component flags, casting times, ritual markers, and core mechanical fields align across all matched spells after equivalent unit/range semantics are normalized.
- This is a structural/mechanical comparison, **not** a human line-by-line proofreading claim for every Turkish paragraph. The full text comparison should remain a separate QA layer. No blanket claim is made that every nuance of 319 Turkish descriptions has been independently proofread against the English SRD.
- Kanguen's PHB/XGE/SCAG Turkish text remains a separate translation-reference source. A match to SRD mechanics does not change the licence of the complete Kanguen translation or a commercial spell title.

## 5. Link to the first-level access audit

The 72-record first-level preflight now carries an SRD status, SRD title, open-content licence marker (only when matched), SRD class-list IDs and PDF class-list page locators. The 56 Kanguen subclass hints remain untouched as research leads.

An SRD match can establish that the **spell entry** is present in CC-BY-4.0 SRD 5.1. It does not independently license or prove a subclass, racial, feat or expanded-list access feature. Those feature routes must still be verified against their own PHB/XGE/DMG/SCAG source. Conversely, a spell marked outside SRD 5.1 can still be a valid 2014 spell from the PHB/XGE/SCAG catalogue.

The level-1 relation is available in the `srd_5_1` object on each row of `SPELLS/inventory/level-01-access-audit-preflight.json`; the original 72 records and 56 subclass hints are preserved.

## 6. Existing known source conflict retained

The earlier Batch 005 source review found that Kanguen's Create Bonfire translation omits the XGE rule igniting flammable objects in the area that are not worn or carried. That spell is outside SRD 5.1, so the fix remains sourced to XGE p.152 and remains in Batch 005 as a separate `object_ignition` effect. It is not re-attributed to SRD. The canonical record was not modified in this task.

## 7. Limits and next work

- This report does not assert that all PHB/XGE/SCAG content is open content.
- It does not update canonical spell records, schema 1.2.0, cantrip batches, class feature registry, application code or persistence.
- The original publisher PDF is linked in the source manifest. Its SHA-256 is externally pinned but **not locally recomputed in this execution** because the raw PDF download endpoint was unavailable to the runtime. Do not claim local PDF byte verification.
- The 460-record prose translation review is not complete; this delivery provides a complete inventory crosswalk and structural mechanics comparison, with exact locators and explicitly scoped findings.
