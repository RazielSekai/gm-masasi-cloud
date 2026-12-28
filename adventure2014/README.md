# Adventure Transition Contract V1

This module defines and validates typed completion policies for GM Masası adventure packages.

## What it does

- Validates transition-policy structure and transition-to-node bindings.
- Compares each required evidence type with an explicit server capability matrix.
- Fails closed when a source is absent, partial, or has no trusted transition evaluator.
- Reports package readiness without pretending that narrative text is a server receipt.

## What it does not do

This module is **not** the campaign transition executor. It does not read client evidence, award XP, move items, move characters, end encounters, or mark nodes complete. No browser-provided claim or GM prose is accepted as proof. A transition may become executable only after a server-side evaluator binds verified database receipts to the room, campaign, transition, actors, and current campaign revision, then writes an idempotent transition decision receipt.

## Verification

Run:

```bash
node --test adventure2014/tests/transition-policy.v1.test.mjs
```

All rules remain D&D 5e 2014-neutral; campaign policies never redefine game mechanics.
