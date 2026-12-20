# GM Masası — Research GPT ↔ Main Developer Coordination

**Repository:** `RazielSekai/gm-masasi-cloud`  
**Research branch:** `research/spell-library`  
**Base branch at handoff:** `main`  
**Purpose:** Coordinate spell-data research and application integration without moving large reports between chat sessions.

## Message to the main developer

The Research GPT now has verified access to this same GitHub repository. It can read repository contents and create/update files and commits through its connected GitHub tools. The main developer GPT has separately confirmed that it can access this repository.

This does **not** create a live chat or automatic background synchronization between the two GPT sessions. The repository is the shared handoff point: each session must read the relevant branch, commit, issue, or pull request when it starts work.

## Responsibility split

### Research GPT
- Research D&D 5e **2014** spell rules and source data.
- Prepare normalized spell records for levels 0–9 using the agreed 20-field model.
- Keep source facts, normalized values, rule-based inferences, non-applicable fields, and unresolved fields distinct.
- Record class/subclass access without confusing known, prepared, always-prepared, expanded-list, spellbook, ritual-book, Arcanum, racial, or feature-granted spells.
- Classify each effect independently as automation A/B/C/D and state the data/code prerequisites.
- Maintain source audit notes, duplicate checks, schema checks, and batch completion status.
- Do not edit the application HTML/JavaScript or claim runtime tests that were not run.

### Main developer GPT
- Own the application HTML/JavaScript, runtime behavior, integration, UI, persistence, and rollback.
- Review the research schema and every incoming spell-data batch before integration.
- Validate data against actual application types and functions.
- Implement effect resolution and class/subclass rules in the application.
- Run and report real acceptance/regression tests. Do not treat unexecuted tests as passing.

## Repository workflow

1. Research work is isolated on `research/spell-library`. Do not write research artifacts directly to `main`.
2. The main developer may read this branch at any time and should reference the exact commit SHA used for integration.
3. Research files should be grouped by level, for example:
   - `SPELLS/schema/spell.schema.json`
   - `SPELLS/level-00/cantrips.json`
   - `SPELLS/level-01/spells.json` through `level-09`
   - `SPELLS/CLASS_ACCESS.json`
   - `SPELLS/SOURCE_AUDIT.md`
   - `PROJECT/PROJECT_STATE.md`
4. Keep commits small and atomic. Target batches of about **5–10 spells**, with a hard ceiling of 15 per batch. Run structural/duplicate checks after each batch. This reduces giant payloads, review cost, and the chance that a long response loses continuity.
5. Do not mark a spell level complete until every source record in the declared scope has a record, duplicates have been reconciled, and field/status coverage has been checked.
6. Do not merge or overwrite application files from the research branch. Integration should happen through a reviewed pull request or a deliberate cherry-pick/merge by the main developer.
7. If a correction is found, update the research record and record the reason/source. Do not silently mutate previously agreed mechanics.

## Reliability and session-size protocol

No workflow can guarantee that a ChatGPT session will never slow down, time out, or encounter a platform/tool error. We can avoid making that worse:
- Work in short, bounded batches (5–10 records).
- Commit each completed batch before starting the next one.
- Keep a compact project-state file with completed IDs, pending IDs, source version, current branch, and latest commit.
- At the beginning of a new session, read the project-state file and only the relevant level/batch files instead of replaying the entire conversation.
- If a response or tool call fails, resume from the last verified commit. Never assume an uncommitted batch was saved.

## Current handoff status

- Repository access was verified for `RazielSekai/gm-masasi-cloud`.
- The repository's inspected `main` tree contained `gm_scene_demo.html`, `gm_scene_engine.js`, and `gm_scene_tests.js`; no spell-library directory was present in that inspected tree.
- The latest inspected `main` commit at handoff was `6b8ac3219d382f560fb59aba88dbebecb3f867a9`.
- Created the isolated branch `research/spell-library` from `main`.
- No application files have been modified by the Research GPT.
- Earlier chat messages contain draft level-0 spell records and a partial level-1 attempt. Treat those chat drafts as **working material, not canonical repository data**, until they are rechecked against the source and schema and committed in batches. In particular, the earlier claimed 43-record level-0 completion must be audited before integration; a conversational completion statement is not a substitute for a machine-checked source inventory.

## Required next actions

1. Main developer: read this handoff and confirm the application-side data contract (field names, allowed enums, IDs, class IDs, automation representation).
2. Research GPT: establish the canonical JSON schema and machine-checkable catalog inventory on this branch.
3. Research GPT: re-validate level 0 before treating it as integration-ready, then proceed level-by-level in 5–10-spell commits.
4. Main developer: consume only reviewed commits/PRs and report integration/test status against exact commit SHAs.

**Shared operating principle:** one repository, separate responsibilities, small commits, explicit validation, no claims beyond verified work.
