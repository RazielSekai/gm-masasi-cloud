# Spell Factory v1

Small, deterministic workpack and validation tool for the 2014 spell catalogue.

## Purpose

- Select uncanonicalized spells from the Kanguen 5eTürkçe 1.44.0 inventory.
- Avoid duplicates across already canonical batches and still-open workpacks.
- Generate a JSON workpack and a Turkish production prompt for Ayşecik.
- Validate submitted records against canonical schema 1.2.0 and inventory invariants.
- Keep uncertainty visible: structurally valid records with uncertain evidence are REVIEW, not PASS.

This tool does not infer spell rules, create effects, or replace primary-source research.

## Commands

From the repository root:

Prepare the next 25 first-level spells:

    python SPELLS/tools/spell_factory.py prepare --level 1 --size 25

Prepare a general batch of up to 25 spells:

    python SPELLS/tools/spell_factory.py prepare --size 25

Validate Ayşecik's submitted batch:

    python SPELLS/tools/spell_factory.py validate --batch SPELLS/batches/batch-008-level-1.json --strict

Validate all current canonical batches (legacy REVIEW items are reported):

    python SPELLS/tools/spell_factory.py validate-all

Show progress:

    python SPELLS/tools/spell_factory.py report

Install dependencies once:

    python -m pip install -r SPELLS/tests/requirements-validation.txt

## Workpack behavior

The prepare command writes a JSON workpack and a companion Markdown prompt under SPELLS/workpacks/.
IDs already in canonical batches or active workpacks are excluded. Workpacks remain reserved until
their records are canonicalized or the workpack status is explicitly changed to completed/cancelled.
The tool refuses to overwrite an existing workpack.

## First-level access boundary

For `prepare --level 1`, generated workpacks carry the separate
`research/level-01-access-audit` matrix reference. The prompt explicitly keeps
canonical `access[]` limited to direct class-list membership from the inventory.
Subclass, feat, race, and other feature-derived access candidates remain audit
evidence only; they are not copied into canonical records. The existing
`SPELLS/access-features.json` registry is cantrip-scoped and must not be treated
as the level-one feature registry.

The validator accepts both historical spell-batch labels `D&D 5e 2014`
and `D&D 5e (2014)` as the same 2014 ruleset. Existing canonical batch files
are not rewritten to normalize this metadata label.

## Validation behavior

BLOCKED means a schema, inventory, provenance, duplicate, or structural invariant failed.
REVIEW means the record is structurally valid but its status, field evidence, or source verification
requires human review.
PASS means all checks implemented by this tool passed and no review flag remains.

A PASS is not a claim that a human has independently re-read every spell's primary source. The existing
semantic/access tests and a human mechanics review remain part of acceptance. In particular, this
factory does not claim to prove the correctness of complex edge cases such as Magic Stone's separate
caster and attacker bonuses.

## Scope

- D&D 5e (2014) only.
- Schema 1.2.0 is read-only from this tool; no schema migration is performed.
- No production data, runtime spell adapter, or Supabase object is changed.
