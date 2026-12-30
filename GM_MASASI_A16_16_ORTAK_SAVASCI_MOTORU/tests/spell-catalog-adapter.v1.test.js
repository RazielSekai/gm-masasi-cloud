'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const CatalogAdapter = require('../src/spell-catalog-adapter.v1.js');
const SpellEngine = require('../src/spell-engine.v1.js');
const SpellResolver = require('../src/spell-resolver.v1.js');
const CombatantEngine = require('../src/combatant-engine.v1.js');
const BattleAdapter = require('../src/spell-battle-adapter.v1.js');
const { ORC, clone, ROOM } = require('./helpers/fixtures.js');

function acidSplashRow(overrides = {}) {
  return {
    spell_id: 'acid_splash',
    name_tr: 'Asit Sıçraması',
    spell_level: 0,
    casting_time_kind: 'action',
    concentration: false,
    ritual: false,
    components: { verbal: true, somatic: true, material: false },
    material: { required: false, description_tr: null, cost_gp: null, consumed: false },
    effect_recipes: [{
      effect_id: 'acid_splash_dexterity_save_damage',
      kind: 'damage',
      trigger: { event_type: 'spell_cast', actor_role: 'caster', activation: 'automatic' },
      target: {
        entity_type: 'creature',
        role: 'selected_target',
        count: { minimum: 1, maximum: 2, unit: 'targets' },
        range: { kind: 'point', distance: 60, unit: 'feet', shape: null, area_size: null, special_text: null },
        area: null,
      },
      damage: {
        dice: '1d6',
        type: 'acid',
        per_slot_level: null,
        per_character_level: [
          { at_level: 5, dice: '2d6' },
          { at_level: 11, dice: '3d6' },
          { at_level: 17, dice: '4d6' },
        ],
      },
      save: {
        ability: 'dexterity',
        success: 'Hasar yok.',
        failure: '1d6 asit hasarı (karakter seviyesine göre yükselir).',
        damage_on_success: 'none',
        damage_on_failure: 'full',
        special_text: null,
      },
    }],
    status: 'verified',
    ruleset: 'dnd5e-2014',
    ...overrides,
  };
}

function operation() {
  return {
    state: 'resolving',
    operation_id: 'cast-acid-splash-001',
    request_digest: 'sha256:acid-splash-001',
    room_code: ROOM,
    member_id: 'member-1',
    caster_id: 'player-1',
    spell_id: 'acid_splash',
    snapshot_revisions: { character: 3, combat: 8 },
  };
}

function binding(op) {
  return {
    operation_id: op.operation_id,
    request_digest: op.request_digest,
    room_code: op.room_code,
    member_id: op.member_id,
    caster_id: op.caster_id,
    spell_id: op.spell_id,
    snapshot_revisions: { ...op.snapshot_revisions },
  };
}

test('private production catalog row adapts to the canonical spell shape consumed by V5', () => {
  const adapted = CatalogAdapter.adaptCatalogRow(acidSplashRow());
  assert.equal(adapted.ok, true);
  assert.equal(adapted.spell.id, 'acid_splash');
  assert.equal(adapted.spell.level, 0);
  assert.equal(adapted.spell.casting_time.kind, 'action');
  assert.equal(adapted.spell.effects[0].effect_id, 'acid_splash_dexterity_save_damage');
  assert.equal(SpellEngine.validateDefinition(adapted.spell).ok, true);
});

test('catalog adapter rejects unverified, non-2014, malformed and untyped save recipes', () => {
  assert.equal(CatalogAdapter.adaptCatalogRow(acidSplashRow({ status: 'needs_review' })).code,
    'CATALOG_ROW_NOT_VERIFIED');
  assert.equal(CatalogAdapter.adaptCatalogRow(acidSplashRow({ ruleset: 'dnd5e-2024' })).code,
    'CATALOG_ROW_NOT_VERIFIED');
  assert.equal(CatalogAdapter.adaptCatalogRow(acidSplashRow({ effect_recipes: [] })).code,
    'CATALOG_ROW_SHAPE_INVALID');
  const untyped = acidSplashRow();
  delete untyped.effect_recipes[0].save.damage_on_success;
  assert.equal(CatalogAdapter.adaptCatalogRow(untyped).code, 'SAVE_DAMAGE_OUTCOME_NOT_TYPED');
});

test('engine and resolver agree on per-target save/damage receipts and character-level scaling', () => {
  const adapted = CatalogAdapter.adaptCatalogRow(acidSplashRow());
  const spell = adapted.spell;
  const op = operation();
  const prepared = SpellEngine.prepareCast({
    operation: op,
    spell,
    action_run_id: op.operation_id,
    slot_level: 0,
    caster: {
      total_character_level: 5,
      spellcasting: { cantrips: ['acid_splash'] },
    },
    resources: null,
    action_economy: { action: true, bonus: true, reaction: true },
    target_ids: ['npc:target-1', 'npc:target-2'],
    target_validation: 'valid',
    component_check: 'valid',
  });

  assert.equal(prepared.status, 'needs_input');
  const damageNeeds = prepared.required_inputs.filter((item) => item.kind === 'authorized_damage_roll');
  const saveNeeds = prepared.required_inputs.filter((item) => item.kind === 'authorized_saving_throw');
  assert.equal(damageNeeds.length, 2);
  assert.deepEqual(damageNeeds.map((item) => [item.scope, item.target_id, item.dice]), [
    ['target', 'npc:target-1', '2d6'],
    ['target', 'npc:target-2', '2d6'],
  ]);
  assert.deepEqual(saveNeeds.map((item) => [item.scope, item.target_id, item.ability]), [
    ['target', 'npc:target-1', 'dexterity'],
    ['target', 'npc:target-2', 'dexterity'],
  ]);

  const plan = prepared.mechanical_plan;
  const opBinding = binding(op);
  function roll(targetId, kind, total) {
    return {
      receipt_id: targetId + '-' + kind,
      ...opBinding,
      effect_id: 'acid_splash_dexterity_save_damage',
      target_id: targetId,
      scope: 'target',
      kind,
      total,
      ...(kind === 'damage' ? { dice_expression: '2d6', critical: false } : { ability: 'dexterity' }),
    };
  }
  const resolved = SpellResolver.resolve({
    operation: op,
    spell,
    plan,
    operation_context_receipt: {
      ...opBinding,
      current_snapshot_revisions: { ...op.snapshot_revisions },
      caster_level: 5,
      total_character_level: 5,
      spell_save_dc: 14,
    },
    verifyOperationContext: () => true,
    target_validation_receipt: {
      ...opBinding,
      target_ids: ['npc:target-1', 'npc:target-2'],
      attack_instances: plan.attack_instances,
    },
    verifyTargetValidation: () => true,
    caster_level: 5,
    total_character_level: 5,
    save_dc: 14,
    target_snapshots: {
      'npc:target-1': { actorId: 'npc:target-1', armorClass: 12 },
      'npc:target-2': { actorId: 'npc:target-2', armorClass: 12 },
    },
    verifyReceipt: () => true,
    roll_receipts: [
      roll('npc:target-1', 'damage', 7),
      roll('npc:target-1', 'saving_throw', 16),
      roll('npc:target-2', 'damage', 8),
      roll('npc:target-2', 'saving_throw', 5),
    ],
  });

  assert.equal(resolved.status, 'resolved');
  assert.deepEqual(resolved.mechanical_result.targets.map((target) => [target.target_id, target.damage, target.saving_throw]), [
    ['npc:target-1', 0, 'success'],
    ['npc:target-2', 8, 'failure'],
  ]);

  const targetA = clone(ORC);
  targetA.actorId = 'npc:target-1';
  const targetB = clone(ORC);
  targetB.actorId = 'npc:target-2';
  const beforeB = targetB.statBlock.hitPoints.current;
  const battle = BattleAdapter.createAdapter({
    engine: CombatantEngine,
    combatants: { listCombatants: async () => ({ roomCode: ROOM, combatants: [targetA, targetB] }) },
  });
  return battle.prepare({
    operation: op,
    context: { roomCode: ROOM, gameTimeSeconds: 420, turnId: 'turn-acid-splash', round: 1 },
    events: resolved.event_drafts,
  }).then((projection) => {
    assert.equal(projection.status, 'prepared');
    const projectedB = projection.projected_combatants.find((combatant) => combatant.actorId === 'npc:target-2');
    assert.equal(projectedB.statBlock.hitPoints.current, beforeB - 8);
  });
});


test('level-gated attack-cantrip damage is absent below its tier and requested when it unlocks', () => {
  const effect = {
    effect_id: 'booming_blade_attack',
    kind: 'attack',
    trigger: { event_type: 'spell_cast', actor_role: 'caster', activation: 'automatic' },
    target: {
      entity_type: 'creature',
      role: 'selected_target',
      count: { minimum: 1, maximum: 1, unit: 'creatures' },
      range: { kind: 'melee', distance: 5, unit: 'feet', shape: null, area_size: null, special_text: null },
      area: null,
    },
    attack: { attacks_per_cast: 1 },
    damage: {
      dice: null,
      type: 'thunder',
      per_slot_level: null,
      per_character_level: [
        { at_level: 5, dice: '1d8' },
        { at_level: 11, dice: '2d8' },
        { at_level: 17, dice: '3d8' },
      ],
    },
  };
  const spell = {
    id: 'booming_blade',
    level: 0,
    status: 'verified',
    sources: [{ role: 'primary_rule', verified: true, book: 'PHB 2014', source_version: '2014' }],
    effects: [effect],
  };
  assert.deepEqual(SpellEngine.damageExpression(effect, spell, 0, 1),
    { dice: null, needs_character_level: false });
  assert.deepEqual(SpellEngine.damageExpression(effect, spell, 0, 5),
    { dice: '1d8', needs_character_level: false });

  const op = {
    state: 'resolving',
    operation_id: 'cast-booming-blade-001',
    request_digest: 'sha256:booming-blade-001',
    room_code: ROOM,
    member_id: 'member-1',
    caster_id: 'player-1',
    spell_id: 'booming_blade',
    snapshot_revisions: { character: 3, combat: 8 },
  };
  const opBinding = binding(op);
  const instance = {
    attack_instance_id: 'booming_blade_attack:attack:1',
    effect_id: 'booming_blade_attack',
    attack_instance_index: 1,
    target_id: 'npc:target-1',
  };
  const plan = {
    cast_id: op.operation_id,
    spell_id: 'booming_blade',
    operation_binding: opBinding,
    slot_level: 0,
    concentration: false,
    effects: [{ effect_id: effect.effect_id, kind: effect.kind, trigger: effect.trigger, target: effect.target }],
    target_ids: ['npc:target-1'],
    attack_instances: [instance],
  };
  const result = SpellResolver.resolve({
    operation: op,
    spell,
    plan,
    operation_context_receipt: {
      ...opBinding,
      current_snapshot_revisions: { ...op.snapshot_revisions },
      caster_level: 1,
      total_character_level: 1,
    },
    verifyOperationContext: () => true,
    target_validation_receipt: {
      ...opBinding,
      target_ids: ['npc:target-1'],
      attack_instances: [instance],
    },
    verifyTargetValidation: () => true,
    caster_level: 1,
    total_character_level: 1,
    target_snapshots: { 'npc:target-1': { actorId: 'npc:target-1', armorClass: 13 } },
    verifyReceipt: () => true,
    roll_receipts: [{
      receipt_id: 'bb-attack-receipt-1',
      ...opBinding,
      effect_id: effect.effect_id,
      target_id: 'npc:target-1',
      scope: 'attack_instance',
      attack_instance_id: instance.attack_instance_id,
      kind: 'attack',
      total: 15,
      natural: 12,
    }],
  });
  assert.equal(result.status, 'resolved');
  assert.equal(result.event_drafts.length, 0);
  assert.equal(result.mechanical_result.targets[0].damage_applied, false);
});


test('versioned save-outcome overlay binds typed results without mutating canonical display text', () => {
  const row = acidSplashRow();
  delete row.effect_recipes[0].save.damage_on_success;
  delete row.effect_recipes[0].save.damage_on_failure;
  const adapted = CatalogAdapter.adaptCatalogRow(row, {
    schema_version: 'spell-save-damage-outcomes.v1',
    ruleset: 'D&D 5e 2014',
    entries: [{
      spell_id: 'acid_splash',
      effect_id: 'acid_splash_dexterity_save_damage',
      status: 'verified',
      ability: 'dexterity',
      success_text: 'Hasar yok.',
      failure_text: '1d6 asit hasarı (karakter seviyesine göre yükselir).',
      damage_on_success: 'none',
      damage_on_failure: 'full',
    }],
  });
  assert.equal(adapted.ok, true);
  assert.equal(adapted.spell.effects[0].save.success, 'Hasar yok.');
  assert.equal(adapted.spell.effects[0].save.failure, '1d6 asit hasarı (karakter seviyesine göre yükselir).');
  assert.equal(adapted.spell.effects[0].save.damage_on_success, 'none');
  assert.equal(adapted.spell.effects[0].save.damage_on_failure, 'full');

  const mismatch = CatalogAdapter.adaptCatalogRow(row, {
    schema_version: 'spell-save-damage-outcomes.v1',
    ruleset: 'D&D 5e 2014',
    entries: [{
      spell_id: 'acid_splash',
      effect_id: 'acid_splash_dexterity_save_damage',
      status: 'verified',
      ability: 'dexterity',
      success_text: 'Yanlış metin',
      failure_text: '1d6 asit hasarı (karakter seviyesine göre yükselir).',
      damage_on_success: 'none',
      damage_on_failure: 'full',
    }],
  });
  assert.equal(mismatch.code, 'SAVE_OUTCOME_TEXT_MISMATCH');
});
