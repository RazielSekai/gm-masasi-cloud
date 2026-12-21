## Level 1–9 Source and Access Audit: Progress Snapshot

**Date:** 2026-12-20  
**Ruleset:** D&D 5e 2014  
**Index scope:** Kanguen 5eTürkçe 1.44.0, PHB/XGE/SCAG only

The current index contains 460 unique entries: PHB 361, XGE 95, SCAG 4. This is not a claim that every official 2014 supplement is indexed. Levels 1–9 account for 417 entries.

| Level | Records | Rows with Kanguen subclass access | Subclass occurrences |
|---:|---:|---:|---:|
| 1 | 72 | 34 | 56 |
| 2 | 71 | 36 | 68 |
| 3 | 62 | 36 | 68 |
| 4 | 45 | 28 | 69 |
| 5 | 58 | 33 | 67 |
| 6 | 44 | 0 | 0 |
| 7 | 24 | 0 | 0 |
| 8 | 22 | 0 | 0 |
| 9 | 19 | 0 | 0 |
| **Total** | **417** | **167** | **328** |

Zero Kanguen subclass rows at levels 6–9 are a metadata coverage gap, not proof of no official subclass access.

## Direct class-list occurrences

A spell can belong to multiple class lists; columns are not additive.

| Level | Bard | Cleric | Druid | Paladin | Ranger | Sorcerer | Warlock | Wizard |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 1 | 22 | 16 | 21 | 16 | 17 | 25 | 12 | 36 |
| 2 | 25 | 17 | 23 | 8 | 14 | 34 | 15 | 45 |
| 3 | 18 | 21 | 17 | 10 | 12 | 28 | 15 | 41 |
| 4 | 9 | 8 | 20 | 7 | 6 | 15 | 9 | 30 |
| 5 | 18 | 15 | 18 | 7 | 6 | 18 | 11 | 36 |
| 6 | 7 | 10 | 16 | 0 | 0 | 16 | 15 | 29 |
| 7 | 10 | 9 | 6 | 0 | 0 | 11 | 6 | 18 |
| 8 | 5 | 4 | 7 | 0 | 0 | 6 | 6 | 17 |
| 9 | 6 | 4 | 4 | 0 | 0 | 7 | 6 | 15 |

## Registry and evidence gaps

The present access-features registry declares level 0 only. Its 14 feature records are a cantrip baseline, not an exhaustive level 1–9 feature registry. Domain/subclass expanded lists, always-prepared grants, racial and feat access must be checked against official 2014 primary sources. Kanguen subclass fields are leads, not complete authority. Legacy damage/save tags are not canonical typed effects.

## Parallel work sequence

1. Levels 1–2: 143 records, verify PHB/XGE locators, direct lists, domains/subclasses, race/feat routes, and errata.
2. Levels 3–5: 165 records, compare expanded and always-prepared lists against printed sources.
3. Levels 6–9: 109 records, independently inspect higher-level access because Kanguen subclass metadata is empty there.
4. Keep official primary sources, errata, and Kanguen translation references in separate roles.

No 2024 rules or Unearthed Arcana are included. Additional official books remain a source-perimeter gap until the app's approved source list is established.


---

## 2026-12-21 research iteration: source-role and access-route semantics

### Revalidated baseline

The 417-record direct class spell-list / single-class progression matrix remains distinct from feature-based acquisition. The canonical batch semantic workflow at baseline HEAD `56a4b7e3ff597ca8ecd95eb48f4670e0dd95fe18` reported **417/417 direct class-level access rows PASS**. This is a structural consistency result against the 460-row Kanguen index and the PHB 2014 single-class slot progression thresholds; it is not a full subclass/race/feat access audit.

### Source-verified access route distinctions

The 2014 class rules distinguish at least these patterns, which must remain separate in the eventual higher-level registry:

| Route pattern | Rule behavior to preserve | Current source evidence |
|---|---|---|
| Cleric domain spells | Gained at specified Cleric levels; always prepared; do not count against daily prepared-spell limit; non-Cleric-list grant still counts as a Cleric spell | PHB 2014 Cleric rules, official D&D Beyond Basic Rules class text |
| Paladin oath spells | Gained at specified Paladin levels; always prepared; do not count against daily prepared-spell limit; non-Paladin-list grant still counts as a Paladin spell | PHB 2014 Paladin rules, official D&D Beyond Basic Rules class text |
| Warlock expanded patron list | The patron adds spells to the Warlock spell list for the character when learning Warlock spells; this is not the same as an automatically prepared grant | PHB 2014 Warlock rules, official D&D Beyond Basic Rules class text |
| Druid Circle of the Land circle spells | Access occurs at the listed Druid levels; spells are always prepared and count as Druid spells even when absent from the base Druid list | PHB 2014 Druid rules, official D&D Beyond class/subclass text |

Relevant official reference:
- `https://www.dndbeyond.com/sources/dnd/basic-rules-2014/classes`
- `https://www.dndbeyond.com/sources/dnd/sae/players-handbook-2014`

### Registry and evidence boundary

The current feature registry contains 14 level-0 feature routes. It is not yet the production registry for 417 higher-level spells. The next research pass must enumerate every relevant source table, identify acquisition levels and resulting spell-class identity, then validate each spell against the exact subclass list or fixed/always-prepared row. Kanguen subclass fields remain leads, not authority. Race and feat routes must be audited independently from their 2014 source text.

No level 1–9 feature access was inferred from missing Kanguen rows, and no speculative access entries were added in this iteration.


### Batch 004 CI revalidation

At tested commit `13c4238881e3400be4e52ca0431d42a4d3d0e31e`, the canonical semantic workflow again passed the direct class-list / single-class progression matrix: **417/417 records PASS**. The same run also confirmed all 27 canonical cantrip records, all feature filters, the 5/5 negative mutation suite, effect/automation identity parity, and Batch 004's five additional mechanics/access vectors.

Run: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50706948742  
Access schema companion run: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50706948760

This revalidation confirms direct-list matrix consistency and the cantrip access-filter registry. It does not convert the incomplete level 1–9 subclass/race/feat audit into a completed feature-access catalogue.
