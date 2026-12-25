# Source Audit — Kanguen Spell Catalogue Levels 0–9

**Review date:** 2026-12-20  
**Ruleset:** D&D 5e 2014  
**Kanguen site version:** 5eTürkçe 1.44.0  
**Scope:** All three spell JSON files exposed by Kanguen's current source index, PHB/XGE/SCAG.

## 1. Exact indexed corpus

| Source file | All spell records | Level 0 | Levels 1–9 | Blob SHA |
|---|---:|---:|---:|---|
| `spells-phb.json` | 361 | 27 | 334 | `770575ed2a44c7d1330b597459cb7b3fb348833b` |
| `spells-xge.json` | 95 | 12 | 83 | `4e941ed1697a619e0cb3f84ca7eebca2c4296190` |
| `spells-scag.json` | 4 | 4 | 0 | `798b33b014da8bf0f6f36eaf321e0264c50bfdbf` |
| **Total** | **460** | **43** | **417** | — |

The parsed corpus contains 460 distinct canonical English names and 460 derived IDs, with no duplicates.

## 2. Level distribution

| Level | PHB | XGE | SCAG | Total |
|---:|---:|---:|---:|---:|
| 0 | 27 | 12 | 4 | 43 |
| 1 | 62 | 10 | 0 | 72 |
| 2 | 59 | 12 | 0 | 71 |
| 3 | 50 | 12 | 0 | 62 |
| 4 | 35 | 10 | 0 | 45 |
| 5 | 42 | 16 | 0 | 58 |
| 6 | 32 | 12 | 0 | 44 |
| 7 | 20 | 4 | 0 | 24 |
| 8 | 18 | 4 | 0 | 22 |
| 9 | 16 | 3 | 0 | 19 |
| **Total** | **361** | **95** | **4** | **460** |

## 3. Legacy metadata coverage

All 460 source records contain legacy time, range, components, duration and description fields. 138 records include a Kanguen higher-level text block. 262 records have one or more of the legacy damage, save, resistance or condition tag fields.

None of the 460 Kanguen rows contains canonical typed `effects[]` or effect-level `automation[]`. Presence of a legacy text/tag does not establish that the mechanic is complete or automatable.

## 4. Class access and other routes

The inventory stores the direct `fromClassList` entries and normalized canonical class IDs, plus raw `fromSubclass` occurrences when present. The current feature registry has 14 baseline 2014 feature routes, but it is not an exhaustive access registry for all 460 spells. Race and feat access must be researched from official 2014 rulebooks and errata; absence from a Kanguen spell row does not imply no such access.

## 5. Data files and provenance

- Machine-readable full spell list: `SPELLS/inventory/catalogue-inventory-2014-kanguen-1.44.0.json`.
- Application fallback/remote match: `SPELLS/inventory/application-catalogue-reconciliation.json`.
- Current batch records: `SPELLS/batches/batch-001-phb-cantrips.json`.
- Production protocol and source scope: `SPELLS/PRODUCTION_PLAN_2014.md`.

Kanguen raw file locators:
- [Kanguen site](https://kanguen.github.io/)
- [PHB JSON](https://raw.githubusercontent.com/kanguen/kanguen.github.io/master/data/spells/spells-phb.json)
- [XGE JSON](https://raw.githubusercontent.com/kanguen/kanguen.github.io/master/data/spells/spells-xge.json)
- [SCAG JSON](https://raw.githubusercontent.com/kanguen/kanguen.github.io/master/data/spells/spells-scag.json)

## 6. Scope limitation

This is the full inventory of the current Kanguen index, not proof of all official 2014 player spell sources. Any further supported books must be established from the app's source configuration and a separately approved 2014 source register. No 2024 material or UA is included.

---

## Historical level-0 audit

The original level-0-only audit and pilot rationale are retained below for historical reference. They are not the current catalogue scope.


## 1. Exact source inventory

The three JSON files were fetched and parsed. Counts are machine-counted from each `spell[]` array; they are not inferred from a search result or estimated.

| Source file | All spell records | Level 0 records | Blob SHA |
|---|---:|---:|---|
| `spells-phb.json` | 361 | 27 | `770575ed2a44c7d1330b597459cb7b3fb348833b` |
| `spells-xge.json` | 95 | 12 | `4e941ed1697a619e0cb3f84ca7eebca2c4296190` |
| `spells-scag.json` | 4 | 4 | `798b33b014da8bf0f6f36eaf321e0264c50bfdbf` |
| **Total** | **460** | **43** | — |

- 43/43 records have `level: 0`.
- 43/43 contain a name in the source's English-plus-Turkish format, a recognized school code, casting time, range, components, duration, class list, and page value.
- The three source files contain no stable spell `id` property. Stable IDs in the inventory are generated from the canonical English spell name.
- Distinct English names: **43/43**.
- Duplicate English names in this three-file level-0 scope: **0**.
- Generated stable-ID collisions: **0**.
- Unmapped source class names: **0**.
- The 43 records are an inventory. This is **not** a claim that all 43 already have completed canonical 20-field records.

Source site and data:
- [Kanguen source/version page](https://kanguen.github.io/) — displays version 1.44.0.
- [PHB source JSON](https://raw.githubusercontent.com/kanguen/kanguen.github.io/master/data/spells/spells-phb.json)
- [XGE source JSON](https://raw.githubusercontent.com/kanguen/kanguen.github.io/master/data/spells/spells-xge.json)
- [SCAG source JSON](https://raw.githubusercontent.com/kanguen/kanguen.github.io/master/data/spells/spells-scag.json)

The blob SHAs are content identifiers for the exact downloaded JSON files and make the count reproducible if upstream changes later.

## 2. Cantrip inventory

The complete list, Turkish display names, school, source class IDs, pages, and source assignment are in `SPELLS/level-00/inventory.json`.

| Source | Cantrips | Inventory check |
|---|---:|---|
| PHB | 27 | Recounted from raw JSON |
| XGE | 12 | Recounted from raw JSON |
| SCAG | 4 | Recounted from raw JSON and errata checked |
| **Total** | **43** | **43 unique names and generated IDs** |

There are no duplicate level-0 names across the three source files. This statement is limited to PHB + XGE + SCAG, not the full wider 2014 spell corpus.

## 3. Contract comparison

The previous conversational level-0 JSON is **not canonical application data**. It used a different top-level layout (for example, `nameEn`, `nameTr`, `classes`, `subclasses`, and `fieldStatus`) and lower-case class identifiers. The application contract requires exactly 20 top-level fields and case-sensitive application class IDs such as `Wizard`, `Sorcerer`, `Warlock`, `Bard`, and `Cleric`.

The new inventory contains source metadata only. The 43 complete 20-field records must be re-authored and validated in 5–10 spell batches before integration. Do not import the earlier chat JSON unchanged.

## 4. Confirmed corrections and review findings from earlier cantrip drafts

### 4.1. Chill Touch — undead disadvantage target
The earlier draft described an undead target as having disadvantage on attack rolls generally. The 2014 effect is narrower: if the caster hits an undead target, **that target has disadvantage on attack rolls against the caster** until the end of the caster's next turn. Do not impose disadvantage on attacks against the caster's allies. The hit also prevents the target from regaining HP until the start of the caster's next turn.

Reference: [D&D Beyond, Chill Touch (2014 legacy record)](https://www.dndbeyond.com/spells/2026-chill-touch), PHB p. 221.

### 4.2. Dancing Lights — missing movement constraints
The prior draft omitted the movement procedure. Preserve all four constraints:
- The caster can move the lights up to 60 feet as a bonus action.
- The new location must remain within the spell's 120-foot range.
- Each light must remain within 20 feet of another light created by this spell.
- A light winks out if it exceeds the spell's range.
Each light sheds **dim light** in a 10-foot radius; this is not a bright-light radius.

Reference: [D&D Beyond, Dancing Lights (2014 legacy record)](https://www.dndbeyond.com/spells/2057-dancing-lights), PHB p. 230.

### 4.3. Create Bonfire — primary-source object ignition and translation omission
The Kanguen XGE record includes the initial, entry, and end-of-turn damage triggers and level scaling, but its entries omit the published effect that the bonfire ignites flammable objects in its area that are not worn or carried. This is a translation omission, not a rule exclusion. The current canonical Batch 005 record implements this as a separate object_ignition effect with effect-specific automation. It filters objects by area, flammability and worn/carried state; unresolved object classification may require GM input.

Reference: [D&D Beyond, Create Bonfire (XGE p. 152)](https://www.dndbeyond.com/spells/2373-create-bonfire).

### 4.4. Magic Stone — keep attack math separate from damage
The previous draft stored a spellcasting-ability override but did not fully specify the attack-roll calculation as its own structured rule. The 2014 wording says the stone attack uses the spellcaster's spellcasting ability modifier instead of the user's own modifier, while hit damage is `1d6 + caster spellcasting ability modifier` bludgeoning. The attack modifier and damage modifier must remain separate, and the pebble's magic ends after its attack roll whether it hits or misses. Recheck the exact attack-bonus adapter rule before final acceptance; do not silently substitute the pebble user's own ability modifier.

### 4.5. Mold Earth — concurrent effect limit
An early draft version said three timed effects. The final correction in the earlier conversation changed this to **two** simultaneous non-instantaneous effects. Keep the limit at two.

### 4.6. SCAG blade cantrips — official errata overrides raw translated fields
The Kanguen SCAG JSON contains older values for Booming Blade and Green-Flame Blade. The official SCAG errata changes both to:
- Range: `Self (5-foot radius)`
- Components: `S, M`, with a melee weapon worth at least 1 sp
- Booming Blade duration: 1 round
- Green-Flame Blade duration: instantaneous

The old Kanguen `V + M: a weapon` values must not be imported unchanged.

The same errata updates:
- Lightning Lure range to `Self (15-foot radius)` and specifies a visible creature within 15 feet.
- Sword Burst range to `Self (5-foot radius)` and its target wording to all other creatures within 5 feet that fail a Dexterity save.

Reference: [Official Wizards SCAG Errata PDF](https://media.wizards.com/2021/dnd/downloads/SCAG-Errata.pdf); [D&D Beyond SCAG Errata](https://www.dndbeyond.com/sources/dnd/sae/sword-coast-adventurers-guide).

### 4.7. SCAG page locator discrepancy
Kanguen's raw metadata lists Green-Flame Blade at p. 143, while the errata page headings identify its correction under p. 142. Keep the Kanguen source page and errata locator separately in `sources[]`; do not silently overwrite one with the other until the base-book locator is checked against the printed book.

## 5. Further source consistency rules

- The raw class label `Büyücü` maps to application ID `Wizard`; `Sorcerer` remains `Sorcerer` and is displayed as **Sihirbaz**.
- Raw class labels `Ozan`, `Rahip`, and `Kolcu` map to `Bard`, `Cleric`, and `Ranger`.
- The source uses one-letter school codes. Normalize to the eight-value English enum, localizing only in the UI.
- `damageInflict` lists damage types, not dice formulas. Parse dice separately into structured `effects[].damage.dice`.
- Absence of `damageInflict` does not mean absence of mechanics; many utility and buff cantrips do not inflict damage.
- Source `time`, `range`, `components`, and `duration` are helpful structured inputs, but do not by themselves encode all targets, areas, triggers, repeat conditions, save outcomes, or end boundaries.

## 6. Level-0 completion status

| Work item | Status |
|---|---|
| Source files fetched and parsed | Complete |
| PHB/XGE/SCAG level-0 counts | Complete |
| English/Turkish name split | Complete |
| Stable ID generation and collision check | Complete |
| Source class names mapped to app IDs | Complete |
| SCAG errata review | Complete |
| Earlier-draft discrepancy register | Complete |
| 43 complete canonical 20-field records | **Complete (43/43; Batch 007)** |
| 43 effect-level A-D maps | **Complete (43/43; one-to-one with typed effects)** |
| Full 43-record schema validation | **Complete (43/43; all seven batches)** |
| Runtime/application integration | Main Developer responsibility; not performed here |

**Do not mark level 0 integration-ready.** The inventory is verified. The full 43 canonical spell records still need to be authored and QA-checked in small batches.


### 4.8. Canonical cantrip closeout (2026-12-21)

All 43 indexed PHB/XGE/SCAG cantrips are now canonical. Batch 007 contains the four SCAG records; the SCAG errata corrections are represented explicitly. Booming Blade / Green-Flame Blade are normal melee weapon attacks, not spell attacks; because Spell Sniper PHB p.170 asks for an attack roll, both qualify for its cantrip-choice clause. The separate range-doubling benefit does not increase their errata-corrected Self range or explicit 5-foot target clause. Lightning Lure / Sword Burst are save-based and do not qualify. Green-Flame Blade's Kanguen p.143 and official errata p.142 locators are preserved as a source conflict.

Batch 005's Create Bonfire object-ignition effect is present in canonical data. The omission in Kanguen's translated entry does not override the 2014 XGE primary text.

Current payload/test SHA: `b5dd125b52b87f1c95e219cfbd5ac3ada3ef21a5`; canonical Actions #50715064297 and access schema Actions #50715064296 both passed. Exact 20-field/status-map and schema validation: 43/43.


### Spell Sniper interaction note (2014 rules)

Spell Sniper's cantrip-choice condition on PHB p.170 is an attack roll, not specifically a spell attack. Sage Advice clarifies that Booming Blade and Green-Flame Blade use normal melee weapon attacks, not spell attacks; a normal melee weapon attack uses an attack roll. Therefore both cantrips qualify for the feat's cantrip selection from Sorcerer, Warlock or Wizard, which are their source-list intersections. This is a separate question from the feat's range-doubling benefit: the errata changes each spell's range to Self (5-foot radius), and the spell's own target clause remains within 5 feet, so Spell Sniper does not extend the weapon's reach or turn the target limit into 10 feet.

Lightning Lure and Sword Burst rely on saving throws, not attack rolls, so they do not qualify for Spell Sniper's cantrip selection.


## Final Spell Sniper filter correction (2026-12-21)

The canonical feature-filter predicate now treats attack roll as the 2014 PHB p.170 feat states, rather than restricting it to spell attack rolls. It recognizes weapon attacks as attack-roll requirements when the attack is part of spell casting. Thus Booming Blade and Green-Flame Blade carry Spell Sniper feature-choice access from their Sorcerer / Warlock / Wizard list intersections; their typed attack remains melee_weapon_attack and does not use the spell attack modifier. The feat's range-doubling benefit does not extend the errata-corrected Self (5-foot radius) range or the explicit 5-foot target clause/weapon reach. Lightning Lure and Sword Burst remain ineligible because they use saving throws.

Canonical semantic regression coverage verifies the generic attack-roll predicate, exact selected spell-list intersection, source PHB p.170, typed normal melee weapon attack, and absence of Spell Sniper for save-based cantrips. Batch 007 targeted negatives are now 20/20.

Current payload/test commit SHA: `f0db9a9acb2042fa0afcdbb697c307400efec585`.

## 1st-level access audit source preflight (2026-12-21)

The 72 first-level records are enumerated in `SPELLS/inventory/level-01-access-audit-preflight.json`; 56 subclass metadata links originate from Kanguen and remain source leads only. Access-rule sources outside the spell-index boundary are listed separately in `SPELLS/inventory/level-01-access-audit-schema-gap.md` (e.g. DMG, Volo's Guide, Elemental Evil Player's Companion, Mordenkainen's Tome of Foes, Tasha's Cauldron of Everything and Eberron: Rising from the Last War). These books are access-rule sources, not permission to expand the spell-record source perimeter. Current state is preflight/schema-gate blocked, not a completed source audit.

## SRD 5.1 source audit addendum (2026-12-22)

Official source/licence record: `SPELLS/sources/srd-5.1/manifest.json`; mandatory verbatim CC-BY-4.0 attribution: `SPELLS/sources/srd-5.1/ATTRIBUTION.md`. The SRD 5.1 PDF is the primary authority; SRD 5.2/5.2.1 and 2024/5.5e are excluded.

The 460-row inventory crosswalk is `SPELLS/inventory/srd-5.1-460-spell-crosswalk.json`: 301 exact, 18 verified title aliases, 141 not in SRD 5.1, zero unresolved. Spell Descriptions headings and class-list PDF page locators (pp.104–113) are recorded per matched row.

Secondary structured export QA found five class-list and three school-field errors; those values were corrected against the publisher PDF. The Kanguen PHB metadata aligns after those source-side corrections. Do not treat the secondary export as canonical evidence. Mechanical checks align for 319 records on level, school, direct class lists, casting time, V/S/M flags, ritual and normalized duration; range area geometry is explicitly retained as a manual review requirement. The 18 title variants are preserved as aliases rather than overwriting catalogue titles.

License scope is restricted to SRD 5.1 content. The 141 non-SRD results are not evidence that those spells do not exist in the 2014 game. Kanguen translations and non-SRD subclass/racial/feat feature text are not automatically licensed by an SRD match.

The raw publisher PDF could not be downloaded to this runtime. A SHA-256 value is stored only as an externally pinned reference, not represented as a locally recalculated digest.
