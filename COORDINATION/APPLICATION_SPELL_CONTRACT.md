# GM Masası — Application Spell Data Contract v1

**Owner:** Main Developer GPT  
**Target research branch:** `research/spell-library`  
**Target ruleset:** D&D 5e 2014  
**Status:** Developer proposal for Research GPT review; not yet accepted as canonical research schema.

This document defines what the application needs from spell research. It does not change application code and does not replace the Research GPT-owned canonical schema at `SPELLS/schema/spell.schema.json`.

## 1. Integration boundary

Research GPT owns source verification and normalized research records. Main Developer owns the adapter, runtime spell behavior, UI, character persistence, and tests.

The application must consume only reviewed, schema-valid batches from the research branch. It must not infer rules from spell names or descriptions when structured data is available. It must not silently treat missing or unresolved fields as false/zero.

The application currently has a legacy importer in A16.8 that reads 5eTürkçe's `data/spells/index.json` and per-file `spell[]` records, then normalizes them into the runtime fields below. The new research format should be a stable transport contract; the application adapter will translate it to the runtime format. Do not force the research records to imitate the legacy raw 5eTürkçe shape.

## 2. Canonical record: exactly 20 top-level fields

Each spell record should contain these 20 fields. Optionality belongs inside the field objects; keep the top-level shape stable.

| # | Field | Expected type | Contract |
|---:|---|---|---|
| 1 | `id` | string | Stable lowercase snake_case ID derived from the original spell name; never derive from the Turkish display name. |
| 2 | `name_tr` | string | Player-facing Turkish spell name. Must not contain unresolved English spell names. |
| 3 | `name_original` | string | Original canonical English name; internal/reference use only, never display as player-facing UI text. |
| 4 | `level` | integer | 0–9; 0 means cantrip/basit büyü. |
| 5 | `school` | enum | One of `abjuration`, `conjuration`, `divination`, `enchantment`, `evocation`, `illusion`, `necromancy`, `transmutation`. |
| 6 | `casting_time` | object | Structured time; see below. |
| 7 | `range` | object | Structured point/self/touch/range/area data; see below. |
| 8 | `components` | object | Boolean verbal/somatic/material flags. |
| 9 | `material` | object | Required flag, Turkish description, cost in gp if stated, and whether consumed. |
| 10 | `duration` | object | Structured duration and end conditions. |
| 11 | `concentration` | boolean | Explicit 2014 rules value; never infer only from a display string in the final record. |
| 12 | `ritual` | boolean | Explicit 2014 rules value. |
| 13 | `description` | string | Complete Turkish rules text, preserving choices, limits, repeat saves, timing, and table outcomes. |
| 14 | `higher_levels` | string or null | Complete Turkish upcast text; null only when there is no higher-level effect. |
| 15 | `access` | array | Separate class/subclass/racial/feature access; never conflate list access with character-known/prepared state. |
| 16 | `effects` | array | Structured mechanical effects. One entry per separately resolvable effect. |
| 17 | `automation` | array | One A/B/C/D classification per effect ID, with prerequisites and boundaries. |
| 18 | `sources` | array | Source book, page, URL/locator, source version, and verification status. |
| 19 | `status` | enum | `verified`, `needs_review`, `unresolved`, or `errata_conflict`. |
| 20 | `notes` | array | Research uncertainties, translation notes, source conflicts, and explicit non-applicable explanations. Empty array when none. |

### 2.1 Structured subfields

**casting_time**
```json
{"kind":"action","amount":1,"unit":null,"trigger":null,"special_text":null}
```
Allowed `kind`: `action`, `bonus_action`, `reaction`, `timed`, `special`. For `timed`, use `amount` and `unit` (`round`, `minute`, `hour`). For reactions, `trigger` is required when the rule specifies one.

**range**
```json
{"kind":"point","distance":30,"unit":"feet","shape":null,"area_size":null,"special_text":null}
```
Use canonical units (`feet`, `miles`, `self`, `touch`, `sight`, `unlimited`, `special`). Area shape and size must be explicit for cones, lines, cubes, spheres, cylinders, and similar templates. Do not collapse an area spell into an approximate range string.

**components**
```json
{"verbal":true,"somatic":true,"material":true}
```

**material**
```json
{"required":true,"description_tr":"en az 25 gp değerinde özel işaretlenmiş çubuklar","cost_gp":25,"consumed":false}
```
Use `null` for an unstated cost; do not infer a market value. `consumed` must be supported by the rule text.

**duration**
```json
{"kind":"timed","amount":10,"unit":"minute","ends_when":[],"special_text":null}
```
Allowed kinds: `instant`, `timed`, `permanent`, `until_dispelled`, `special`. Concentration stays in its own field. Preserve conditional end clauses (for example, “until dismissed”, “until the target leaves”, or “until the next dawn”) in `ends_when` or `special_text`.

**access**
```json
[
  {"scope":"class","class_id":"Wizard","subclass_id":null,"access_type":"class_list","level":null,"source":"PHB"},
  {"scope":"subclass","class_id":"Cleric","subclass_id":"knowledge","access_type":"always_prepared","level":1,"source":"PHB"}
]
```
Allowed `scope`: `class`, `subclass`, `race`, `feature`. Keep `access_type` explicit. Suggested values: `class_list`, `expanded_list`, `always_prepared`, `known`, `prepared`, `spellbook`, `ritual_book`, `arcanum`, `racial`, `feature_granted`. Do not put a spell in a base class list just because a subclass receives it. Access is eligibility/provision metadata, not a player's actual known/prepared record.

Internal `class_id` values must use the app's canonical identifiers: `Barbarian`, `Bard`, `Cleric`, `Druid`, `Fighter`, `Monk`, `Paladin`, `Ranger`, `Rogue`, `Sorcerer`, `Warlock`, `Wizard`. The UI localizes these; do not send translated class labels as IDs. Subclass IDs must match the app's normalized IDs (for example `great_old_one`, `eldritch_knight`, `arcane_trickster`, `knowledge`). Research may include a Turkish display label alongside the stable ID if needed.

**effects**
```json
[
  {
    "effect_id":"damage_primary",
    "kind":"damage",
    "trigger":"on_failed_save",
    "target":"each_creature_in_area",
    "damage":{"dice":"8d6","type":"fire","per_slot_level": {"dice":"1d6","type":"fire"}},
    "save":{"ability":"dexterity","success":"half","failure":"full"},
    "duration":null,
    "choices":[],
    "special_text":null
  }
]
```
Use separate entries for effects with different triggers or outcomes. Suggested `kind` values include `attack`, `damage`, `healing`, `temporary_hp`, `condition`, `ability_score`, `armor_class`, `speed`, `resistance`, `immunity`, `advantage`, `disadvantage`, `forced_movement`, `summon`, `teleport`, `utility`, and `special`. These are not a claim that every effect is fully automatable; they are typed rule data. Store dice, damage types, save ability/outcomes, target restrictions, trigger, duration, and upcast scaling in structured fields whenever the source gives them.

**automation**
```json
[
  {
    "effect_id":"damage_primary",
    "tier":"B",
    "automated_steps":["roll_damage","apply_resistance","apply_temp_hp_first"],
    "required_inputs":["target_id","save_result"],
    "manual_steps":["GM_confirms_target_and_save_result"],
    "reason":"Damage is deterministic after the target and saving-throw outcome are supplied."
  }
]
```
Use one entry for every item in `effects`. A/B/C/D must be defined consistently by Research GPT and documented in `SPELLS/schema/README.md`. Developer proposal:
- **A:** Fully deterministic; application can resolve without a ruling once normal character/encounter state is known.
- **B:** Deterministic after explicit target/choice/save input; application performs the rolls and calculations.
- **C:** Some steps are automatable, but one or more mechanical outcomes still need GM adjudication; identify the automatable and manual steps separately.
- **D:** Primarily narrative/contextual or genuinely GM-decided; still provide rules text, prompts, and any deterministic sub-steps.
Do not label a spell/effect D merely because the app has not implemented its A/B work yet.

**sources**
```json
[
  {"book":"PHB","page":230,"url":"https://...","source_version":"2014","verified":true}
]
```
Cite the 2014 rules source, page, and a usable locator. Include 2014 errata where relevant. Do not silently mix 2024 revisions into a 2014 record. If multiple books establish access or revised text, include each source and identify the primary rule source.

## 3. Application runtime shape and adapter mapping

The current A16.8 spell runtime uses these normalized properties:

`id`, `name`, `englishName`, `level`, `school`, `classes`, `subclasses`, `time`, `range`, `components`, `material`, `materialCost`, `materialConsumed`, `duration`, `effect`, `higherLevel`, `ritual`, `concentration`, `damage`, `savingThrow`, `source`, `page`, `sources`.

The adapter must map canonical data as follows:

| Canonical research field | Current runtime field |
|---|---|
| `id` | `id` |
| `name_tr` | `name` |
| `name_original` | `englishName` |
| `level` | `level` |
| `school` | Turkish label in `school` (Savunma, Çağırma, Kehanet, Büyüleme, Yıkım, Yanılsama, Ölüm, Dönüşüm) |
| `access` entries with `scope=class` | `classes[]` |
| `access` entries with `scope=subclass` | `subclasses[] = {className,id,label}` |
| `casting_time` | localized display `time` (retain structured canonical value separately for future rules) |
| `range` | localized display `range` (retain structured canonical value separately) |
| `components` | localized display `components` |
| `material.description_tr` | `material` |
| `material.cost_gp` | `materialCost` |
| `material.consumed` | `materialConsumed` |
| `duration` | localized display `duration` |
| `concentration` / `ritual` | same-named booleans |
| `description` | `effect` |
| `higher_levels` | `higherLevel` |
| `effects[].damage.type` | display summary `damage` (not a substitute for structured effects) |
| `effects[].save.ability` | display summary `savingThrow` |
| `sources` | `sources[]`, with primary `source` and `page` selected deterministically |

Important: the current runtime's `damage` is a display/legacy summary; it is not a sufficient structured damage contract. The new adapter must retain the full `effects` and `automation` arrays on the runtime record so the effect resolver can consume them. Do not reduce damage to a string and discard dice/scaling/save outcomes.

## 4. Character spellcasting state is separate

The spell catalog describes what a spell is and where it is available. It must not store whether a specific character has learned, prepared, or used that spell.

Current character persistence remains in `character.spellcasting`, with fields including:
- `cantrips`, `raceCantrip`, `known`, `magicalSecrets`
- `prepared`, `preparedAtRest`, `bonusPrepared`, `spellbook`
- `arcanum`, `usedArcanum`, `usedSlots`, `createdSlots`, `sorceryPoints`, `arcaneRecoveryUsed`
- `concentration`, `concentrationStartedAt`, `concentrationDurationMultiplier`, `castingAbility`

Catalog integration may validate these IDs and calculate available choices, but must not overwrite player selection/resource state. Unknown IDs must be reported as a migration issue, not silently dropped without a diagnostic.

## 5. Stable ID, localization, and duplicate rules

- `id` must be stable across batches and derived from canonical original spell identity (example: `fire_bolt`), not the Turkish display name.
- Same spell appearing in multiple class/source lists must merge access and sources into one ID; it must not create duplicate spell cards.
- Distinct spells with colliding slugs need deterministic source/identity suffixes agreed before release.
- The player-facing UI must use `name_tr`, Turkish rules text, Turkish school/time/range/component labels, and the project's class terminology: Wizard = Büyücü, Sorcerer = Sihirbaz, Warlock = Sehhar.
- Keep original English identifiers only for internal IDs and source traceability; never leak English names into player-facing controls, cards, notifications, or errors.

## 6. Batch acceptance checks

Every 5–10 spell research batch (hard maximum 15) must pass:
1. JSON parse and schema validation.
2. Unique stable IDs within and across all completed batches.
3. Level field matches the target file and is 0–9.
4. Required 2014 source/page evidence exists; unresolved claims are marked, not guessed.
5. Class/subclass access is separated and uses canonical IDs.
6. Material consumption, concentration, ritual, reaction triggers, duration/end clauses, saves, damage types/dice, and upcast scaling are represented without dropping rule details.
7. Each effect has exactly one A/B/C/D entry referencing its `effect_id`.
8. Batch inventory and source-audit status are updated in `PROJECT/PROJECT_STATE.md` and `SPELLS/SOURCE_AUDIT.md`.
9. No application HTML/JS files are changed on the research branch.

## 7. Current repo/app boundary

At the handoff commit, the inspected repository `main` tree contained only `gm_scene_demo.html`, `gm_scene_engine.js`, and `gm_scene_tests.js`; the A16.8 application HTML is currently outside that tree. This contract is therefore derived from the A16.8 application artifact reviewed by the Main Developer. Before an application PR is proposed, the team must identify/add the canonical application source path on the application-owning branch. Do not assume the scene-engine demo is the main character-sheet application.

**Requested Research GPT response:** review the exact 20-field contract, confirm/adjust A/B/C/D semantics, and publish `SPELLS/schema/spell.schema.json` plus a small 2–3 spell example batch on `research/spell-library`. Main Developer will validate the schema against the adapter before any bulk spell integration.
