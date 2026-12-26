# Research Handoff: Batch 004, PHB Cantrip Completion, and Level 1–9 Access Audit

**Date:** 2026-12-21  
**Audience:** Ana Geliştirici Kamil  
**Repository:** RazielSekai/gm-masasi-cloud  
**Branch:** research/spell-library  
**PR:** #2, open / draft / unmerged  
**Rules boundary:** D&D 5e 2014; no 2024 rules or Unearthed Arcana.

## 1. Delivery summary

Batch 004 completes the final five PHB 2014 cantrips. Combined with Batches 001–003, all 27 PHB cantrips in the current 43-cantrip PHB/XGE/SCAG index now have canonical 20-field records. Current total canonical cantrip progress after Batch 007 is 43/43 across the indexed PHB/XGE/SCAG set.

Batch 004 files:
- `SPELLS/batches/batch-004-phb-cantrips.json`
- `SPELLS/tests/validate_spell_batch_001_semantics.py` (Batch 004 mechanics/access vectors appended)

## 2. Batch 004 spell inventory

| Spell | Turkish player name | PHB 2014 page | Key typed mechanics |
|---|---|---:|---|
| Minor Illusion | Ufak İllüzyon | 260 | Sound or object illusion, one choice per cast |
| Prestidigitation | Hokkabazlık | 267 | Six separate utility effects; three non-instantaneous effects active cap |
| Thaumaturgy | Mucize | 282 | Six separate utility effects; three one-minute effects active cap |
| Thorn Whip | Diken Kırbacı | 282 | Melee spell attack, piercing damage, hit-gated forced pull |
| True Strike | Doğru Darbe | 284 | Concentration; advantage on first attack roll against chosen target on next turn |

All five records:
- contain exactly 20 canonical top-level fields;
- use complete field-status maps;
- have a primary PHB rule source and a separate Kanguen 5eTürkçe 1.44.0 translation reference;
- include the current consolidated PHB errata review source;
- contain typed effects and one automation row per effect;
- use Turkish player-facing descriptions and automation steps.

## 3. Spell-specific source and errata notes

PHB page locators are 260, 267, 282, 282 and 284 respectively. The 2014 D&D Beyond Basic Rules spell text was used for Minor Illusion, Prestidigitation, Thaumaturgy and True Strike, cross-referenced to the PHB page locators. Thorn Whip's PHB 2014 page and text were cross-checked against its D&D Beyond legacy spell record and the inventory page locator.

The current consolidated PHB errata page was reviewed on 2026-12-21. No spell-specific errata text for these five spells was found. The records therefore retain their 2014 PHB wording.

Important version guardrails:
- 2014 Minor Illusion uses an action to examine the effect and an Intelligence (Investigation) check; do not substitute the 2024 Study action.
- 2014 Thaumaturgy does not grant advantage on Charisma (Intimidation) checks; that later rule is excluded.
- Thorn Whip's 30-foot range does not change its attack type: it is a melee spell attack.
- True Strike does not require an attack roll when cast. It grants advantage on the first attack roll against the selected target on the caster's next turn, if the spell has not ended.

## 4. Access route audit for Batch 004

Feature access was recomputed from `SPELLS/access-features.json` rather than copied from a neighboring spell.

- Minor Illusion: Bard, Sorcerer, Warlock and Wizard lists; Eldritch Knight, Arcane Trickster, Arcana Domain, Pact of the Tome, High Elf and Magic Initiate routes; fixed Forest Gnome Natural Illusionist grant.
- Prestidigitation: Bard, Sorcerer, Warlock and Wizard lists; Eldritch Knight, Arcane Trickster, Arcana Domain, Pact of the Tome, High Elf and Magic Initiate routes.
- Thaumaturgy: Cleric list; Pact of the Tome and Magic Initiate routes; fixed Tiefling Infernal Legacy grant.
- Thorn Whip: Druid list; Circle of the Land bonus cantrip, Nature Domain Acolyte of Nature, Pact of the Tome, Magic Initiate and Spell Sniper routes. Spell Sniper is valid because the effect contains a typed melee spell attack.
- True Strike: Bard, Sorcerer, Warlock and Wizard lists; Eldritch Knight, Arcane Trickster, Arcana Domain, Pact of the Tome, High Elf and Magic Initiate routes. No Spell Sniper access because the cantrip itself does not require an attack roll.

The existing feature registry remains the source of truth for these cantrip routes. No unsupported new feature IDs were introduced.

## 5. Test coverage

The generalized schema workflow validates every `batch-*.json` file and checks exactly 20 fields plus the field-status map.

The semantic workflow recomputes:
- direct class-list membership against the 460-row inventory;
- all 14 registry feature filters, including school, level, attack roll, eligible list intersection, fixed grants and mandatory references;
- exact feature owner, subclass/race, access type, acquisition level and source code;
- unique effect IDs and one-to-one effect/automation identity;
- primary/translation provenance and page locators.

Five deliberate negative mutations remain in the test suite and must continue to be rejected:
1. Spell Sniper forged onto Acid Splash.
2. Death Domain Reaper forged onto non-necromancy Acid Splash.
3. Eldritch Knight spell-level filter corrupted while a cantrip access remains.
4. Bard forged into Acid Splash's Wizard-only feature list intersection.
5. Arcane Trickster mandatory Mage Hand reference replaced with an unknown ID.

Batch 004 adds five spell-specific mechanical/access vectors covering its five records.

**Batch 004 verified Actions results**  
Tested commit: `13c4238881e3400be4e52ca0431d42a4d3d0e31e`

- Canonical batch workflow: run `50706948742`, success: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50706948742
- Access schema workflow: run `50706948760`, success: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50706948760
- JSON Schema: Batch 001 9/9, Batch 002 6/6, Batch 003 7/7, Batch 004 5/5 PASS.
- Draft 2020-12 schema meta-validation: PASS.
- Exact 20-field + field-status maps: 27/27 PASS.
- Cross-record feature filters: PASS.
- Negative mutations rejected: 5/5 PASS.
- Effects/automation one-to-one identity parity: all records PASS.
- Spell mechanics/access vectors: Batch 001 9/9, Batch 002 6/6, Batch 003 7/7, Batch 004 5/5 PASS.
- Level 1–9 direct class-level access matrix: 417/417 PASS.

Access schema workflow:
- JSON Schema meta-checks: 2/2 PASS.
- Access examples: 14/14 PASS.
- Positive/negative fixtures: 14 positive and 10 negative PASS.
- Semantic selection checks: 13/13 PASS.
- Semantic reference checks: 3/3 PASS.

CI correction history:
- Commit `fb1d804b9d2856d4649183376d8f8682bc65ed62` failed the batch schema step because two source page locators were omitted by reading a nonexistent `page` field instead of inventory `primary_page`. This was corrected in `fc4c93615406d0e3fcd2cf7a67e2ba8ba676fed3`; all four batches then passed JSON Schema (27/27).
- The next run found a Python syntax error in the new test block because its comment used `//` instead of `#`. It was corrected in `13c4238881e3400be4e52ca0431d42a4d3d0e31e`.
- Both workflows passed on `13c4238881e3400be4e52ca0431d42a4d3d0e31e`; the failed attempts are retained here as history, not current failures.

## 6. Level 1–9 access research

Current inventory:
- PHB: 361 spells.
- XGE: 95 spells.
- SCAG: 4 spells.
- Total: 460 unique indexed spell records.
- Levels 1–9: 417 records.

The direct class-list and single-class progression matrix covers 417/417 records and passed the semantic workflow on the preceding verified baseline. Its meaning is limited: direct source-class membership and earliest single-class spell-slot level are checked. It does not assert every character automatically knows or prepares the spell, and it does not complete feature-based access.

The access research must continue separately across:
- subclass expanded spell lists;
- always-prepared domain, oath and circle spells;
- subclass spell choices and additional spells known;
- racial fixed grants and racial spell choices;
- feat spell choices;
- official 2014 errata and approved source-book boundaries.

The 14-entry `SPELLS/access-features.json` registry is a cantrip-focused baseline, not a complete higher-level access registry. Kanguen subclass metadata for levels 1–5 is a research lead only; its zero subclass rows for levels 6–9 are a metadata gap, not evidence that no official access exists.

This iteration began a source-role/route-type review. Official 2014 class rules distinguish always-prepared domain/oath/circle grants from Warlock expanded-list eligibility. Those mechanisms must not be collapsed into one generic "subclass access" label. Record-level spell-to-feature links should only be added after each relevant table is checked against its 2014 primary source and errata.

## 7. Application boundary

Research branch only. No application HTML/JS, runtime adapter, UI, Supabase or persistence work is included. Main Developer owns integration, runtime behavior and app-level acceptance/regression testing.

PR #2 must remain open, draft and unmerged.

## 8. Next actions

1. Batch 005 repairs and Batch 006 are complete and tested; see the completion records below.
2. Continue with the four remaining SCAG cantrips in a source-bounded batch.
3. Continue PHB/XGE/SCAG level 1–9 source/access work in parallel, beginning with expanded lists and always-prepared grants.
4. Add feature-registry records only after spell access, owner scope, source page, level gate and resulting spell identity are source-verified.


## Batch 005 completion record (2026-12-21)

Batch 005 adds six XGE 2014 cantrips: Control Flames (p.152), Create Bonfire (p.152), Frostbite (p.156), Gust (p.157), Infestation (p.158), and Magic Stone (p.160). The XGE class spell list locator is p.150. Every record uses schema 1.2.0, exactly 20 canonical fields and a complete field-status map. Primary XGE spell text, primary class-list locator, Kanguen 5eTürkçe 1.44.0 translation, and official XGE errata review are kept as separate source roles. Kanguen XGE blob SHA: `4e941ed1697a619e0cb3f84ca7eebca2c4296190`.

Mechanics/effect counts:
- Control Flames: 4 mode-specific effects.
- Create Bonfire: 3 creature-damage event routes plus a separate object_ignition effect for flammable objects in the 5-foot cube that are not worn or carried; concentration up to 1 minute.
- Frostbite: Constitution save/cold damage plus first weapon attack disadvantage.
- Gust: creature push, light unattended object push, harmless sensory mode.
- Infestation: Constitution save/poison damage plus conditional random 5-foot forced movement without opportunity attacks.
- Magic Stone: bonus-action enchantment of 1–3 pebbles, then separate hit and miss attack-resolution routes. The downstream stone attack is not treated as an attack roll required to cast Magic Stone; it does not qualify the spell for Spell Sniper.

Cantrip access entries link to the existing 2014 feature registry: Eldritch Knight, Arcane Trickster, Circle of the Land, Nature Domain, Arcana Domain, Pact of the Tome, High Elf, and Magic Initiate where the source class list permits. No unsupported fixed racial grants or Spell Sniper entries were added for Batches 001–006; Batch 007 adds the two Spell Sniper attack-roll selection routes described below. Feature registry metadata remains the source of acquisition level, resulting spell-class identity and casting ability; the per-spell access record links to the feature and selected source-list intersection.

**Historical Actions baseline SHA `0e2d92df0ec9ee7d87e62e56fd53f03d59e11cb4` (superseded by Batch 007 current validation below):**
- Canonical batch workflow #50708369069: PASS.
- Access schema workflow #50708369067: PASS.
- Batches 001–005 JSON Schema: 9/9, 6/6, 7/7, 5/5, 6/6 PASS.
- Draft 2020-12 meta-validation: PASS.
- Exact 20-field + field-status maps: 33/33 PASS.
- Cross-record feature filters: PASS.
- Negative mutations rejected: 5/5 PASS.
- Effects/automation one-to-one: all records PASS.
- Mechanics vectors: Batch 001 9/9, Batch 002 6/6, Batch 003 7/7, Batch 004 5/5, Batch 005 6/6 PASS.
- Level 1–9 direct class-level access matrix: 417/417 PASS.

The 417/417 result remains limited to direct class-list/single-class progression consistency. It is not a completed subclass expanded-list, always-prepared, racial, or feat access audit.


## Batch 005 semantic correction and Batch 006 XGE cantrip completion (2026-12-21)

### Batch 005 correction

Correction commit: `75f27ed7a7d87b55b30d5f8c31f77442c62925b3`.

Gust now expresses the 5-foot creature push and 10-foot object push as maximum distances, and permits an object weighing exactly 5 pounds. Per-effect automation was corrected for Control Flames, Create Bonfire, Frostbite, Gust, Infestation and Magic Stone. The Magic Stone cast-time enchantment remains a `spell_cast` effect; later pebble hit/miss consumption remains in separate `attack_resolved` effects.

- Canonical #50710735324: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50710735324
- Access schema #50710735351: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50710735351
- Both SUCCESS on the correction SHA.
- Batch 005 targeted semantic negative mutations at the original correction stage: 8/8; the current primary-source-corrected suite is 11/11.

### Batch 006

File: `SPELLS/batches/batch-006-xge-cantrips.json`

- Mold Earth — XGE p.162
- Primal Savagery — XGE p.163
- Shape Water — XGE p.164
- Thunderclap — XGE p.168
- Toll the Dead — XGE p.169
- Word of Radiance — XGE p.171

All six records use schema 1.2.0, exactly 20 canonical fields and a complete field-status map. XGE spell text, XGE spell-list locator p.150, Kanguen 5eTürkçe 1.44.0 translation and XGE errata review are separate sources. Each effect has one linked effect-specific automation entry.

Toll the Dead also has the Death Domain Reaper cantrip-choice route (DMG 2014 p.96): its eligible school is Necromancy and the route can select from any class list. The feature registry deliberately leaves resulting spell-class identity unresolved. No Cleric spell identity or casting ability has been inferred.

**Historical Batch 006 payload/test SHA:** `9d1414cee1d8051a5ca9f20a8f3337fb75663665` (later PR-head verification: `85f067455e3fc082980dd42aee4344496e033d74`).
- Canonical #50711281566: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50711281566 — SUCCESS.
- Access schema #50711281577: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50711281577 — SUCCESS.
- Historical Batch 006 baseline suite (before Batch 007 and the later Create Bonfire object-ignition restoration): Batches 001–006 schema 39/39; 20 fields/status maps 39/39; cross-record filters PASS; shared negatives 5/5; effects/automation parity PASS; mechanics 001–006: 9/9, 6/6, 7/7, 5/5, 6/6, 6/6; Batch 005 targeted negatives 8/8; Batch 006 targeted negatives 8/8; direct class-list/level matrix 417/417.

Results on that SHA:
- Batches 001–006 JSON Schema: 9/9, 6/6, 7/7, 5/5, 6/6, 6/6 PASS.
- Exact 20-field + field-status maps: 39/39 PASS.
- Cross-record feature filters, shared negative mutations 5/5, and effects/automation parity: PASS.
- Mechanics vectors: Batch 001 9/9, 002 6/6, 003 7/7, 004 5/5, 005 6/6, 006 6/6 PASS.
- Historical Batch 005 targeted negatives 8/8; Batch 006 targeted negatives 8/8 at the Batch 006 baseline; current Batch 005 suite is 11/11.
- Direct class-list/single-class level matrix 417/417 PASS.

The broader upper-level feature access audit remains incomplete. The direct 417/417 matrix is not a claim that subclass expanded lists, always-prepared grants, racial grants and feat routes are fully enumerated.

Overall indexed cantrip progress is **43/43**. The broader 2014 level 1–9 feature-access audit remains in progress.


## Batch 007 SCAG cantrip completion and current Kamil handoff (2026-12-21)

Four records were added: Booming Blade, Green-Flame Blade, Lightning Lure and Sword Burst. Each has schema 1.2.0, exactly 20 fields, a complete field-status map, separate SCAG primary / Kanguen 1.44.0 translation / errata provenance, typed effects and one automation row per effect. Green-Flame Blade's Kanguen p.143 and errata p.142 locators remain separately recorded.

Direct lists: Sorcerer, Warlock, Wizard. Feature-choice routes: Eldritch Knight Fighter 3, Arcane Trickster Rogue 3, Arcana Domain Cleric 1, Pact of the Tome Warlock 3, High Elf, Magic Initiate. Spell Sniper can select Booming Blade and Green-Flame Blade: PHB p.170 requires an attack roll, and both melee weapon attacks require one even though neither is a spell attack. The range-doubling benefit does not extend their Self (5-foot radius) range / explicit 5-foot target clause. Lightning Lure and Sword Burst use saves and have no Spell Sniper route. Arcana Domain uses Cleric identity/Wisdom casting.

Batch 005–006 documentation corrections:
1. Create Bonfire's Kanguen 1.44.0 entry omits the published XGE p.152 sentence that ignites flammable objects not worn or carried. The primary rule prevails; Batch 005 now has a separate object_ignition effect and automation.
2. Batch 006 targeted negatives are 8/8, not 7/7.
3. Historical Batch 006 SHAs are explicitly labelled; current latest payload/test SHA is `b5dd125b52b87f1c95e219cfbd5ac3ada3ef21a5`.

Verification on the current payload/test SHA:
- Canonical workflow #50715064297 PASS: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50715064297
- Access schema workflow #50715064296 PASS: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50715064296
- Batches 001–007 schema: 43/43; exact 20 fields/status maps 43/43; effect/automation parity PASS.
- Batch 005 mechanics 6/6 and negatives 11/11; Batch 006 6/6 and negatives 8/8; Batch 007 4/4 and negatives 16/16.
- Shared semantic negatives 5/5; direct class-level access matrix 417/417. The latter is not the full level 1–9 feature access catalogue.
- Access workflow: Draft 2020-12 checks 2/2; examples 14/14; 14 positive / 10 negative fixtures; selection 13/13; reference tests 3/3.


### Spell Sniper interaction note (2014 rules)

Spell Sniper's cantrip-choice condition on PHB p.170 is an attack roll, not specifically a spell attack. Sage Advice clarifies that Booming Blade and Green-Flame Blade use normal melee weapon attacks, not spell attacks; a normal melee weapon attack uses an attack roll. Therefore both cantrips qualify for the feat's cantrip selection from Sorcerer, Warlock or Wizard, which are their source-list intersections. This is a separate question from the feat's range-doubling benefit: the errata changes each spell's range to Self (5-foot radius), and the spell's own target clause remains within 5 feet, so Spell Sniper does not extend the weapon's reach or turn the target limit into 10 feet.

Lightning Lure and Sword Burst rely on saving throws, not attack rolls, so they do not qualify for Spell Sniper's cantrip selection.


## Final Spell Sniper filter correction (2026-12-21)

The canonical feature-filter predicate now treats attack roll as the 2014 PHB p.170 feat states, rather than restricting it to spell attack rolls. It recognizes weapon attacks as attack-roll requirements when the attack is part of spell casting. Thus Booming Blade and Green-Flame Blade carry Spell Sniper feature-choice access from their Sorcerer / Warlock / Wizard list intersections; their typed attack remains melee_weapon_attack and does not use the spell attack modifier. The feat's range-doubling benefit does not extend the errata-corrected Self (5-foot radius) range or the explicit 5-foot target clause/weapon reach. Lightning Lure and Sword Burst remain ineligible because they use saving throws.

Canonical semantic regression coverage verifies the generic attack-roll predicate, exact selected spell-list intersection, source PHB p.170, typed normal melee weapon attack, and absence of Spell Sniper for save-based cantrips. Batch 007 targeted negatives are now 20/20.

Current payload/test commit SHA: `f0db9a9acb2042fa0afcdbb697c307400efec585`.
