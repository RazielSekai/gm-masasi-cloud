import { assertEquals, assertExists } from "jsr:@std/assert";
import { preflightSpellCast } from "./gm-v5-spell-runtime-bridge.ts";

const attackEffect = {
  effect_id: "inflict_wounds_attack",
  kind: "attack",
  trigger: { event_type: "spell_cast", actor_role: "caster", activation: "automatic" },
  target: {
    entity_type: "creature", role: "selected_target",
    count: { minimum: 1, maximum: 1, unit: "creatures" },
    range: { kind: "touch" }, area: null,
  },
  attack: { type: "melee_spell_attack", attacks_per_cast: 1 },
};
const damageEffect = {
  effect_id: "inflict_wounds_damage",
  kind: "damage",
  trigger: {
    event_type: "attack_resolved", actor_role: "attacker", activation: "automatic",
    conditions: { attack_outcome: "hit", saving_throw_outcome: null, movement: null, area: null,
      resource: null, check_kind: null, use_count: null },
    armed_by_effect_id: "inflict_wounds_attack", consume_on_trigger: true,
  },
  target: { entity_type: "creature", role: "original_target", count: null, range: null, area: null },
  damage: { dice: "3d10", type: "necrotic", per_slot_level: { dice: "1d10" }, per_character_level: [] },
};
function context(hit = true) {
  return {
    status: "ready",
    catalog_row: {
      spell_id: "inflict_wounds", name_tr: "Yara Aç", spell_level: 1,
      casting_time_kind: "action", concentration: false, ritual: false,
      components: { verbal: true, somatic: true, material: false },
      material: { required: false, cost_gp: null, consumed: false, description_tr: null },
      effect_recipes: [attackEffect, damageEffect], status: "verified", ruleset: "dnd5e-2014",
    },
    approved_sheet: {
      class: "Cleric", level: "5", subclass: null,
      spellcasting: { known: ["inflict_wounds"], prepared: [], cantrips: [], usedSlots: {}, createdSlots: {} },
    },
    encounter: { revision: 8, initiative_state: { turn_id: "turn-1", current_actor_id: "member-1" } },
    turn: { turn_id: "turn-1", revision: 3, action_used: false, bonus_action_used: false, reaction_used: false },
    caster_state: { actor_id: "member-1", actor_type: "player", source_revision: 3, state_revision: 4 },
    target_state: { actor_id: "npc:bandit", actor_type: "npc", armor_class: 12, state_revision: 7 },
    resources: { kind: "spell_slot", slot_level: 1, slot_total: 4, slot_used: 0, slot_available: 4 },
    roll_receipts: [
      {
        receipt_id: "31000000-0000-4000-8000-000000000001",
        parent_receipt_id: "30000000-0000-4000-8000-000000000001",
        room_id: "10000000-0000-4000-8000-000000000001", member_id: "member-1", turn_no: 5,
        spell_id: "inflict_wounds", effect_id: "inflict_wounds_attack", kind: "attack",
        scope: "attack_instance", target_id: "npc:bandit", target_state_revision: 7,
        attack_instance_id: "inflict_wounds_attack:attack:1", natural: hit ? 14 : 3,
        total: hit ? 18 : 7, dice: hit ? [14, 9] : [3, 8],
        encounter_id: "20000000-0000-4000-8000-000000000001",
        encounter_revision: 8, sheet_revision: 3, operation_id: null, request_digest: null, applied_at: null,
      },
      ...(hit ? [{
        receipt_id: "31000000-0000-4000-8000-000000000002",
        parent_receipt_id: "30000000-0000-4000-8000-000000000001",
        room_id: "10000000-0000-4000-8000-000000000001", member_id: "member-1", turn_no: 5,
        spell_id: "inflict_wounds", effect_id: "inflict_wounds_damage", kind: "damage",
        scope: "attack_instance", target_id: "npc:bandit", target_state_revision: 7,
        attack_instance_id: "inflict_wounds_attack:attack:1", dice_expression: "3d10",
        total: 17, dice: [5, 6, 6], critical: false, encounter_id: "20000000-0000-4000-8000-000000000001",
        encounter_revision: 8, sheet_revision: 3, operation_id: null, request_digest: null, applied_at: null,
      }] : []),
    ],
    receipt: {
      id: "30000000-0000-4000-8000-000000000001",
      result: {
        roll_kind: "spell_attack", spell_id: "inflict_wounds", effect_id: "inflict_wounds_attack",
        damage_effect_id: "inflict_wounds_damage", slot_level: 1,
        total: hit ? 18 : 7, natural: hit ? 14 : 3, dice: hit ? [14, 9] : [3, 8],
        target_actor_id: "npc:bandit", target_ac: 12, hit, critical: false,
        damage_dice_formula: "3d10", damage_dice_total: hit ? 17 : 0,
        damage_dice: hit ? [5, 6, 6] : [], damage_type: "necrotic",
        damage_total: hit ? 17 : 0, encounter_id: "20000000-0000-4000-8000-000000000001",
        encounter_revision: 8, sheet_revision: 3, turn_no: 5,
      },
    },
  };
}
const request = {
  room_id: "10000000-0000-4000-8000-000000000001",
  world_id: "11000000-0000-4000-8000-000000000001",
  campaign_id: "12000000-0000-4000-8000-000000000001",
  operation_id: "13000000-0000-4000-8000-000000000001",
  request_digest: "sha256:" + "a".repeat(64),
  payload: {
    encounter_id: "20000000-0000-4000-8000-000000000001",
    expected_revision: 8, expected_character_revision: 3, expected_turn_revision: 3,
    caster_member_id: "member-1", spell_id: "inflict_wounds", slot_level: 1,
    components_validated: true, s02_receipt_id: "30000000-0000-4000-8000-000000000001",
  },
};
function fetchWith(value: unknown) {
  return async () => new Response(JSON.stringify(value), {
    status: 200, headers: { "Content-Type": "application/json" },
  });
}

Deno.test("Spell Engine + Resolver preflight resolves a server-owned S-02 hit without becoming the writer", async () => {
  const result = await preflightSpellCast(fetchWith(context(true)), "https://example.supabase.co", "service-role", request);
  assertEquals(result.ok, true);
  const summary = result.summary as Record<string, unknown>;
  assertEquals(summary.status, "resolved");
  assertEquals(summary.damage_events, 1);
  assertEquals(summary.commit_authority, "gm_v5_cast_spell_owner_v3");
});

Deno.test("Spell Engine + Resolver preflight produces no damage event on an S-02 miss", async () => {
  const result = await preflightSpellCast(fetchWith(context(false)), "https://example.supabase.co", "service-role", request);
  assertEquals(result.ok, true);
  const summary = result.summary as Record<string, unknown>;
  assertEquals(summary.outcome, "miss");
  assertEquals(summary.damage_events, 0);
});

Deno.test("stale or cross-target typed child receipts fail closed", async () => {
  const stale = context(true);
  stale.roll_receipts[0].target_state_revision = 6;
  const staleResult = await preflightSpellCast(fetchWith(stale), "https://example.supabase.co", "service-role", request);
  assertEquals(staleResult.ok, false);
  assertEquals(staleResult.code, "SPELL_ENGINE_ATTACK_RECEIPT_BINDING_INVALID");

  const crossTarget = context(true);
  crossTarget.roll_receipts[1].target_id = "npc:other";
  const targetResult = await preflightSpellCast(fetchWith(crossTarget), "https://example.supabase.co", "service-role", request);
  assertEquals(targetResult.ok, false);
  assertEquals(targetResult.code, "SPELL_ENGINE_DAMAGE_RECEIPT_BINDING_INVALID");
});

Deno.test("typed child receipts cannot be replayed under another operation digest", async () => {
  const value = context(true) as unknown as {
    roll_receipts: Array<Record<string, unknown>>;
  };
  value.roll_receipts[0].operation_id = "13000000-0000-4000-8000-000000000099";
  value.roll_receipts[0].request_digest = "sha256:" + "b".repeat(64);
  const result = await preflightSpellCast(fetchWith(value), "https://example.supabase.co", "service-role", request);
  assertEquals(result.ok, false);
  assertEquals(result.code, "SPELL_ENGINE_ATTACK_RECEIPT_BINDING_INVALID");
});

Deno.test("typed child receipts bind room, member, turn and the exact die faces", async () => {
  const cases = [
    { mutate: (value: any) => { value.roll_receipts[0].room_id = "10000000-0000-4000-8000-000000000099"; }, code: "SPELL_ENGINE_ATTACK_RECEIPT_BINDING_INVALID" },
    { mutate: (value: any) => { value.roll_receipts[0].member_id = "member-other"; }, code: "SPELL_ENGINE_ATTACK_RECEIPT_BINDING_INVALID" },
    { mutate: (value: any) => { value.roll_receipts[0].turn_no = 6; }, code: "SPELL_ENGINE_ATTACK_RECEIPT_BINDING_INVALID" },
    { mutate: (value: any) => { value.roll_receipts[0].dice = [20, 9]; }, code: "SPELL_ENGINE_ATTACK_RECEIPT_BINDING_INVALID" },
    { mutate: (value: any) => { value.roll_receipts[1].dice = [5, 6, 7]; }, code: "SPELL_ENGINE_DAMAGE_RECEIPT_BINDING_INVALID" },
    { mutate: (value: any) => { value.roll_receipts[1].operation_id = request.operation_id; }, code: "SPELL_ENGINE_DAMAGE_RECEIPT_BINDING_INVALID" },
  ];
  for (const testCase of cases) {
    const value = context(true) as any;
    testCase.mutate(value);
    const result = await preflightSpellCast(fetchWith(value), "https://example.supabase.co", "service-role", request);
    assertEquals(result.ok, false);
    assertEquals(result.code, testCase.code);
  }
});

Deno.test("unverified catalog rows fail closed before the owner commit", async () => {
  const value = context(true);
  value.catalog_row.status = "review";
  const result = await preflightSpellCast(fetchWith(value), "https://example.supabase.co", "service-role", request);
  assertEquals(result.ok, false);
  assertEquals(result.code, "CATALOG_ROW_NOT_VERIFIED");
});

Deno.test("unsupported side effects fail closed instead of being partially cast", async () => {
  const value = context(true);
  (value.catalog_row.effect_recipes as Record<string, unknown>[]).push({
    effect_id: "inflict_wounds_extra", kind: "advantage",
    trigger: { event_type: "spell_cast" }, target: { entity_type: "creature", role: "selected_target" },
  });
  const result = await preflightSpellCast(fetchWith(value), "https://example.supabase.co", "service-role", request);
  assertEquals(result.ok, false);
  assertEquals(result.code, "SPELL_ENGINE_EFFECT_NOT_SUPPORTED");
});

Deno.test("already committed receipt is passed to the SQL owner's idempotent replay path", async () => {
  const result = await preflightSpellCast(fetchWith({
    status: "duplicate", receipt_id: request.payload.s02_receipt_id,
  }), "https://example.supabase.co", "service-role", request);
  assertEquals(result.ok, true);
  const summary = result.summary as Record<string, unknown>;
  assertEquals(summary.status, "duplicate");
  assertExists(summary.s02_receipt_id);
});
