# D&D 5e 2014 Spell Catalogue: Canonical Audit and Batch 005 Re-review

**Audit date:** 2026-12-22  
**Repository:** `RazielSekai/gm-masasi-cloud`  
**Branch:** `research/spell-library`  
**PR:** #2 (keep open and draft; do not merge)  
**Audited HEAD:** `a7023877ea525ba3af350370f8bdf2e6ff23fe81`  
**Rules boundary:** D&D 5e 2014 only. No 2024 text or Unearthed Arcana was used.

## 1. Executive result

The Kanguen 5eTürkçe 1.44.0 input corpus contains **460 unique spells** across PHB (2014), XGE, and SCAG. The seven canonical batch files contain **43 unique cantrips**, covering all **43/43 level-0 spells** in that indexed corpus. The exact complement is **417 uncanonicalized spells of levels 1–9**.

| Level | Inventory | Canonical records | Remaining |
|---:|---:|---:|---:|
| Cantrip (0) | 43 | 43 | 0 |
| 1 | 72 | 0 | 72 |
| 2 | 71 | 0 | 71 |
| 3 | 62 | 0 | 62 |
| 4 | 45 | 0 | 45 |
| 5 | 58 | 0 | 58 |
| 6 | 44 | 0 | 44 |
| 7 | 24 | 0 | 24 |
| 8 | 22 | 0 | 22 |
| 9 | 19 | 0 | 19 |
| **Total** | **460** | **43** | **417** |

The full machine-readable backlog is `SPELLS/inventory/canonical-backlog-2014.json`. Each outstanding item retains the inventory's canonical ID, English/Turkish name, source/page and direct class-list IDs. This is an inventory/backlog, **not** a set of verified canonical spell records.

The 460 figure is the current indexed PHB/XGE/SCAG corpus. It is not a claim that every official 2014 supplement is represented in the Kanguen index.

## 2. Schema 1.2.0 validation

Active schema: `SPELLS/schema/spell.schema.1.2.0.json`.

- JSON Schema Draft 2020-12.
- Exactly 20 required top-level canonical fields.
- `additionalProperties: false`.
- Distinct storage for spell access, resulting spell-class identity, casting ability, typed effects, effect-level automation, source provenance and field evidence status.
- All 43 records satisfy the active schema and have exactly one 20-key `field_status_map`.
- No batch record has a missing canonical top-level field or an extra top-level field.

The older `spell.schema.1.2.0.proposal.json` is not the active production schema; validation is against `spell.schema.1.2.0.json`.

## 3. Canonical batch and duplication audit

| Batch | Source | Records | Schema result |
|---|---|---:|---|
| 001 | PHB | 9 | 9/9 PASS |
| 002 | PHB | 6 | 6/6 PASS |
| 003 | PHB | 7 | 7/7 PASS |
| 004 | PHB | 5 | 5/5 PASS |
| 005 | XGE | 6 | 6/6 PASS |
| 006 | XGE | 6 | 6/6 PASS |
| 007 | SCAG | 4 | 4/4 PASS |
| **Total** | | **43** | **43/43 PASS** |

Cross-batch checks found:
- 43 unique canonical IDs; no duplicate IDs.
- 43 unique English spell names; no duplicate names.
- No canonical batch record outside the 460-row inventory.
- No missing top-level canonical fields and no unexpected top-level fields.
- Every spell has one `field_status_map` with all 20 canonical keys.
- Every effect has exactly one automation row with the same `effect_id`; no duplicate effect or automation IDs.

The existing mechanics suite also reports all targeted vectors for Batches 001–007 as passing. This is bounded by the explicit regression vectors in the repository; it is not a claim that every possible table interaction has been exhaustively simulated.

## 4. Batch 005: six XGE cantrips, source and mechanics review

The source records separate XGE primary rule text, the XGE spell-list locator, the Kanguen translation reference (5eTürkçe 1.44.0), and the XGE errata review. The XGE class-list locator in the batch is page 150. The six spell-text page references are listed below.

| Spell (XGE page) | 2014 rules facts checked | Typed record / automation result |
|---|---|---|
| **Control Flames** (152) | Action; 60 ft.; S; no concentration. Four modes: expand 5 ft. if fuel is present, extinguish, adjust light/color for 1 hour, or animate a simple flame-shape for 1 hour. At most three non-instantaneous effects; dismissible as an action. | Four distinct effect IDs and four automation rows; nonmagical/visible/flame-size and fuel/choice inputs represented. No attack or save invented. |
| **Create Bonfire** (152) | Action; 60 ft.; V/S; concentration, up to 1 minute. A 5-ft. cube on visible ground; Dexterity save on cast for creatures already in the space, on first entry during a turn, and when ending a turn there. 1d8 fire, scaling at character levels 5/11/17 to 2d8/3d8/4d8. Ignites flammable objects in the area unless worn or carried. | Three separate damage event routes plus a distinct `object_ignition` route. Save ability, damage type, duration, concentration and character-level scaling are present. Worn/carried exclusions are represented. |
| **Frostbite** (156) | Action; 60 ft.; V/S; instantaneous; Constitution save. Failure: 1d6 cold and disadvantage on the target's next weapon attack roll before the end of its next turn. Damage scales at 5/11/17. | Damage/save and a distinct one-use first-weapon-attack disadvantage effect are represented. The penalty expires at the target's next-turn boundary and is consumed by the first weapon attack roll. |
| **Gust** (157) | Action; 30 ft.; V/S; instantaneous. Strength save to push a Medium or smaller creature up to 5 ft.; alternatively move one unattended/un-carried object weighing no more than 5 lb. up to 10 ft. without damage; or create a harmless sensory effect. | Three separate modes. Both movement distances are upper bounds, exactly 5 lb. is included, and the object/sensory modes do not request a save or attack result. |
| **Infestation** (158) | Action; 30 ft.; V/S/M (a live flea); instantaneous; Constitution save. Failure: 1d6 poison plus conditional 5-ft. random cardinal movement if the creature can move; no opportunity attack. Damage scales at 5/11/17. | Poison/save and separate forced-movement effect are present. d4 cardinal direction, speed/can-move conditions and no-opportunity-attack flag are represented. |
| **Magic Stone** (160) | Bonus action; touch; V/S; 1 minute; no concentration. Enchant 1–3 pebbles. A pebble can be thrown (60 ft.) or used with a sling's normal range; attack is a ranged spell attack. If another creature attacks, it uses the enchanter's spellcasting ability modifier in the attack roll. Hit damage is 1d6 plus that ability modifier; used stone loses the spell on hit or miss; recasting ends earlier pebble effects. | Enchantment is a `spell_cast` event, separate from later hit/miss `attack_resolved` events. Hit and miss consume only the used stone. No cantrip slot/upcast mechanic is invented. The attack-bonus source composition is flagged below for adapter clarification. |

### Batch 005 findings to carry forward

These are **schema-validity / automation-contract quality findings**, not reasons to mark all six spells incorrect. The accepted 43-cantrip baseline is protected by the current regression/lock tests, so this audit does not silently rewrite those canonical files.

| ID | Severity | Finding | Follow-up |
|---|---|---|---|
| `QA-005-CF-01` | Medium | For Control Flames' 1-hour light and shape modes, the one-hour value is in `details.duration_hours` and automation prose; the typed effect-level `duration` is not populated. The top-level spell duration is `special` because modes have different durations. | In a reviewed correction, add typed one-hour duration to those two effects; keep expand/extinguish instantaneous. |
| `QA-005-CF-02` | Low | All four Control Flames effects use `kind: terrain_manipulation`, although the rules manipulate nonmagical flame/light/shapes rather than terrain. | Prefer an existing neutral `utility` classification or agree a more precise taxonomy; do not silently enlarge schema 1.2.0. |
| `QA-005-CB-01` | Medium | Create Bonfire's 5-ft. cube is described in `area.special_text` and `details.area_side_feet`, rather than fully typed as a cube with `area_size.side=5`. The damage effect is keyed to the resulting area ID; cast-time placement validation (visible ground point within 60 ft.) is not a distinct required input in those damage routes. | Confirm the adapter's area-placement contract; then represent cube geometry and visible-ground placement as typed inputs without changing the event timing. |
| `QA-005-MS-01` | Medium | Magic Stone correctly separates enchantment from later attack resolution, but the attack formula combines two actors when someone else throws the stone: the enchanter's spellcasting ability modifier and the attacking creature's proficiency bonus. The current automation input names the enchanter's ability modifier for damage, but does not explicitly name the attacking creature's proficiency source. | Main developer should confirm whether the generic spell-attack resolver supplies attacker proficiency while honoring the enchanter's ability modifier. If not, expose both inputs explicitly. |
| `QA-005-MS-02` | Low | Magic Stone's `damage.dice` text currently contains both `1d6` and a natural-language ability-modifier expression. That is readable but less reliable for a dice-only parser than a pure `1d6` plus a typed modifier source. | Normalize in a reviewed record correction or add an explicit typed modifier contract; keep the enchanter as the modifier source. |

No unsupported damage, saving throw, slot consumption, concentration or upcast rule was added. Control Flames and Magic Stone findings are tracked rather than edited because the current protection test requires the 43-record baseline and accepted schema to remain byte-for-byte unchanged. No battle engine, runtime, adapter or UI files were changed.

## 5. Previous batches: regressions and known limitations

The current repository CI has these specific positive checks:
- Batches 001–004: 9/9, 6/6, 7/7 and 5/5 mechanics/access vectors.
- Batch 005: 6/6 mechanics/access vectors; 11/11 targeted negative mutations rejected.
- Batch 006: 6/6 mechanics/access vectors; 8/8 targeted negative mutations rejected.
- Batch 007: 4/4 mechanics/access vectors; 20/20 targeted negative mutations rejected.
- All canonical records: effect/automation identity parity and cross-record feature-filter checks pass.
- The 417-spell direct-class-list/single-class progression matrix passes 417/417.

No duplicate or missing canonical top-level fields were found. The tests are meaningful regression coverage but do not prove all features or contextual interactions for all 460 inventory rows.

## 6. Access and scope blockers before level-1 canonicalization

The first-level preflight contains 72 inventory entries and 56 subclass-access hints. The hints are leads, **not verified rules conclusions**. The preflight/schema gate remains `PRELIMINARY_AUDIT_SCHEMA_GATE_BLOCKED`; no canonical level-1 spell records have been produced.

The recorded schema-gate issues include:
1. Mixed/grouped school filters need explicit semantics.
2. Artificer is not in the current schema's `classId` enum. Do not alias it to another class. Decide whether the approved source perimeter includes Artificer access and, if so, approve a schema-versioned representation.
3. Some feature grants are acquired by character level rather than class level.
4. Use cadence, cast-at-level, shared recharge and spell-list accounting need structured representations.
5. Resulting spell-class identity and casting ability must remain distinct from the source list that made a spell eligible.

The 417-spell direct access matrix passing validates only source-class-list membership and single-class progression thresholds. It does not verify subclass expanded lists, always-prepared grants, racial/feat grants, all class feature acquisition routes or every additional source. Do not mark the 72-spell access audit complete based on that matrix.

## 7. Recommended next work, ordered

1. **Resolve the level-1 access schema gate before publishing level-1 canonical records.** Obtain an explicit owner decision on the known schema gaps; do not force these into existing fields or update schema 1.2.0 in place.
2. **Audit the 72 level-1 spells against 2014 primary books and errata.** Work through the 56 subclass hints as evidence leads, separating direct class lists, expanded lists, always-prepared spells, additional spells known, racial grants and feat choices.
3. **Create the first level-1 canonical batch only after the schema gate.** Use 5–10 spells per batch, grouped by mechanic family. Start with a low-ambiguity subset (for example Alarm, Detect Magic, Mage Armor, Magic Missile, Shield and Sleep) after checking each against its printed source, class access, duration and component data.
4. **In parallel, close the Batch 005 adapter questions.** Confirm Control Flames effect-duration handling, Create Bonfire area geometry/placement, and the two-actor Magic Stone spell-attack formula. Apply any record correction only with updated baseline hashes and regression tests.
5. **Continue source/access work for levels 2–9 in parallel.** Backlog count by level is in the JSON file. Do not treat a Kanguen source-list absence as proof that a spell or feature route does not exist.

## 8. Validation snapshot

On audited HEAD `a7023877ea525ba3af350370f8bdf2e6ff23fe81`:
- Canonical batch GitHub Actions: SUCCESS.
- Access/schema GitHub Actions: SUCCESS.
- Draft 2020-12 meta-schema checks: 2/2 PASS.
- Feature registry JSON Schema: PASS.
- Access example fixtures: 14/14 PASS; positive/negative fixtures: 14 positive and 10 negative PASS.
- Access semantics: 13/13 selection checks and 3/3 reference checks PASS.
- Canonical spell records: schema 43/43 PASS; exact 20 fields/status maps 43/43 PASS.
- Shared semantic mutations: 5/5 rejected.
- 1st-level preflight: 23/23 PASS (preflight completeness only; schema gate still blocked).
- SRD 5.1 crosswalk: 27/27 PASS.
- 417 direct spell-access matrix rows: 417/417 PASS.

The new inventory/backlog consistency check is wired into the canonical batch workflow and will run on this audit commit. Its result must be read from the Actions run for the new HEAD, not inferred from the preceding snapshot.

## 9. Source references

**Primary 2014 rule text / official references**
- Xanathar's Guide to Everything (official D&D Beyond source): https://www.dndbeyond.com/sources/dnd/xgte
- Control Flames, legacy 2014 spell entry: https://www.dndbeyond.com/spells/2374-control-flames
- Create Bonfire, legacy 2014 spell entry: https://www.dndbeyond.com/spells/2373-create-bonfire
- Frostbite, legacy 2014 spell entry: https://www.dndbeyond.com/spells/2382-frostbite
- Gust, legacy 2014 spell entry: https://www.dndbeyond.com/spells/2383-gust
- Magic Stone, legacy 2014 spell entry: https://www.dndbeyond.com/spells/2391-magic-stone
- D&D 5e 2014 spellcasting rules (spell save DC and spell attack modifier): https://www.dndbeyond.com/sources/dnd/basic-rules-2014/spellcasting
- D&D 5e 2014 combat / attack roll and proficiency rules: https://www.dndbeyond.com/sources/dnd/basic-rules-2014/combat
- Xanathar's Guide to Everything official errata (v1.0, 2020): https://media.wizards.com/2020/dnd/downloads/XGtE-Errata.pdf

**Turkish translation and repository evidence**
- Kanguen 5eTürkçe 1.44.0 spell corpus: https://raw.githubusercontent.com/kanguen/kanguen.github.io/master/data/spells/spells-xge.json
- Translation blob SHA: `4e941ed1697a619e0cb3f84ca7eebca2c4296190`.
- Active schema and canonical batches are stored in this repository under `SPELLS/schema/` and `SPELLS/batches/`.

Infestation's primary citation remains XGE (2017), p.158, and its repository source provenance; the indexed official digital spell profile did not surface during this search, so no third-party profile was substituted as primary authority.
