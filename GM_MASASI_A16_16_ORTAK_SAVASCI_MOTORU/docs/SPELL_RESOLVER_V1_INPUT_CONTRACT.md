# Spell Resolver V1 — Input and authority contract

**Rules baseline:** D&D 5e 2014  
**Status:** Implemented in the Resolver V1 input-contract hardening slice.

## Operation binding

`SpellEngine.prepareCast` requires an existing `operation` object. Its `operation_id` must equal `action_run_id`; `request_digest`, `room_code`, `member_id`, `caster_id`, and `spell_id` must be present; and `snapshot_revisions` must contain non-negative integer `character` and `combat` revisions. Additional revision keys are permitted when they are non-negative integers.

The resulting `mechanical_plan.operation_binding` copies those identifiers and revisions. Resolver rejects a plan if the operation binding, digest, spell, caster, room, member, or revision map differs from the resolving operation. The plan's slot level, concentration flag, effect IDs/kinds, and target list are also checked against the canonical spell record and operation.

## Required authority receipts

The resolver requires three verifier callbacks supplied by the server-side owner/adapter:

- `verifyOperationContext(receipt, operation, plan)` validates that the operation's original character/combat revisions are still current and that the caster level / spell save DC are authoritative.
- `verifyTargetValidation(receipt, operation, plan, targetSnapshots)` validates range, line of sight, target eligibility, exact target IDs, and the exact target snapshots (including AC/defenses) that Resolver will use. It must compare those snapshots with authoritative encounter state or verify a digest carried by the receipt.
- `verifyReceipt(receipt, operation, plan)` validates each S-02-authorized roll receipt.

The operation context receipt binds `operation_id`, `request_digest`, `room_code`, `member_id`, `caster_id`, `spell_id`, `snapshot_revisions`, `current_snapshot_revisions`, and `caster_level`. It also carries `spell_save_dc` when relevant. Current revisions must exactly match the revisions captured by the operation. The context verifier must also verify that the operation digest represents the cast request embodied by the prepared plan, including its slot level and other request choices.

The target validation receipt binds the same operation identity and revision map plus the exact ordered `target_ids` from the plan.

Each roll receipt binds `receipt_id`, operation identity/digest, room/member/caster/spell, snapshot revisions, `effect_id`, `target_id`, roll `kind`, and its actual result. Saving-throw receipts additionally identify the saving-throw ability. Damage receipts include the exact dice expression and an explicit critical boolean.

## Failure behavior

Missing authoritative inputs return a `needs_input` result. Missing verifier capabilities return `unsupported`. A mismatched digest, identity, revision, target, duplicate receipt, reused receipt ID, or unused/extra receipt is rejected. No client-provided roll total, target selection, revision, or save DC is trusted without the corresponding verifier.

The resolver only emits event drafts; it never mutates character resources or combat state. Spell Owner / Combat Owner remain responsible for atomic commit.
