# Adventure Transition Contract V1

This module defines and validates typed completion policies for GM Masası adventure packages.

## What it does

- Validates transition-policy structure and transition-to-node bindings.
- Compares each required evidence type with an explicit server capability matrix.
- Fails closed when a source is absent, partial, or has no trusted transition evaluator.
- Reports package readiness without pretending that narrative text is a server receipt.

## What it does not do

This module is **not** the campaign transition executor; it is the fail-closed readiness validator. The integration branch separately contains a server-side evidence resolver, Supabase adapter and idempotent compare-and-swap transition commit. That runtime currently verifies player action attempts, S-02 ability checks, source-confirmed Memory Shadow events, applied V4 narrative receipts, V4 item add/remove operations and same-turn `quest_reward` currency credits. It does not yet bind item/currency proofs to a particular recipient actor, handle NPC item delivery/crafting, or prove combat defeat, movement, consumed spell materials or XP awards. No browser-provided claim or GM prose is accepted as proof.

## Verification

Run:

```bash
node --test adventure2014/tests/transition-policy.v1.test.mjs
```

All rules remain D&D 5e 2014-neutral; campaign policies never redefine game mechanics.
