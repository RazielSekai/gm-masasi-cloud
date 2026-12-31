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

import { preflightSpellSaveCast, preflightSpellAreaSaveCast } from "./gm-v5-spell-runtime-bridge.ts";

function saveContext(success = false, damageOutcome = "half") {
  const damageEffect = {
    effect_id: "sacred_flame_dexterity_save_radiant_damage",
    kind: "damage",
    trigger: { event_type: "spell_cast", actor_role: "caster", activation: "automatic" },
    target: {
      entity_type: "creature", role: "selected_target",
      count: { minimum: 1, maximum: 1, unit: "creatures" }, area: null,
    },
    damage: { dice: "2d8", type: "radiant" },
    save: {
      ability: "dexterity", damage_on_success: success ? damageOutcome : "none",
      damage_on_failure: success ? "none" : damageOutcome,
    },
  };
  return {
    status: "ready",
    catalog_row: {
      spell_id: "sacred_flame", name_tr: "Kutsal Alev", spell_level: 0,
      casting_time_kind: "action", concentration: false, ritual: false,
      components: { verbal: true, somatic: true, material: false },
      material: { required: false, cost_gp: null, consumed: false, description_tr: null },
      effect_recipes: [damageEffect], status: "verified", ruleset: "dnd5e-2014",
    },
    approved_sheet: {
      class: "Wizard", level: "5", spellcasting: { castingAbility: "int", cantrips: ["sacred_flame"] },
    },
    encounter: { revision: 8, initiative_state: { status: "active", turn_id: "turn-1", current_actor_id: "member-caster" } },
    turn: { turn_id: "turn-1", revision: 3, action_used: false, bonus_action_used: false, reaction_used: false },
    resources: { kind: "spell_slot", slot_level: 0, slot_total: 0, slot_used: 0 },
    target_state: { actor_id: "member-target", actor_type: "player", armor_class: 13, state_revision: 9 },
    damage_context: {
      receipt_id: "45000000-0000-4000-8000-000000000001",
      effect_id: "sacred_flame_dexterity_save_radiant_damage", spell_id: "sacred_flame",
      kind: "damage", scope: "target", target_id: "member-target",
      target_state_revision: 9, dice_expression: "2d8", critical: false,
      total: 5, dice: [2, 3], operation_id: null, request_digest: null, applied_at: null,
    },
    save_context: {
      status: "ready", spell_id: "sacred_flame", effect_id: "sacred_flame_dexterity_save_radiant_damage",
      target_id: "member-target", target_state_revision: 9, save_dc: 14,
      roll_receipt: {
        receipt_id: "44000000-0000-4000-8000-000000000001",
        parent_receipt_id: "43000000-0000-4000-8000-000000000001",
        spell_id: "sacred_flame", effect_id: "sacred_flame_dexterity_save_radiant_damage", kind: "saving_throw",
        scope: "target", target_id: "member-target", target_state_revision: 9,
        ability: "dex", dc: 14, natural: 7, total: success ? 16 : 11,
        success, auto_failure: false, dice: [7], operation_id: null, request_digest: null, applied_at: null,
      },
    },
  };
}
const saveRequest = {
  ...request,
  payload: {
    ...request.payload,
    spell_id: "sacred_flame", slot_level: 0,
    s02_receipt_id: "43000000-0000-4000-8000-000000000001",
    save_target_member_id: "member-target",
    save_effect_id: "sacred_flame_dexterity_save_radiant_damage",
    expected_target_state_revision: 9,
  },
};
function saveGlobals() {
  const root = globalThis as unknown as Record<string, unknown>;
  root.GMSpellEngineV1 = {
    prepareCast: (input: Record<string, unknown>) => ({
      status: "prepared",
      mechanical_plan: {
        operation: input.operation,
        slot_level: 0,
        target_ids: ["member-target"],
        effects: input.spell && (input.spell as Record<string, unknown>).effects,
      },
    }),
  };
  root.GMSpellCatalogAdapterV1 = { adaptCatalogRow: (row: Record<string, unknown>) => ({
    ok: true,
    spell: {
      id: row.spell_id, ruleset: "dnd5e-2014", name_tr: row.name_tr, level: row.spell_level,
      casting_time: { kind: row.casting_time_kind }, components: row.components,
      material: row.material, concentration: row.concentration, ritual: row.ritual,
      effects: row.effect_recipes,
    },
  }) };
  root.GMSpellResolverV1 = {
    resolve: (input: Record<string, unknown>) => {
      const receipts = input.roll_receipts as Record<string, unknown>[];
      const damageReceipt = receipts.find((item) => item.kind === "damage");
      const savingThrow = receipts.find((item) => item.kind === "saving_throw");
      if (!damageReceipt || !savingThrow) return { status: "needs_input", required_inputs: ["damage", "saving_throw"] };
      const outcome = savingThrow.auto_failure === true ? false : savingThrow.success === true;
      const effect = ((input.spell as Record<string, unknown>).effects as Record<string, unknown>[])[0];
      const save = effect.save as Record<string, unknown>;
      const selected = outcome ? save.damage_on_success : save.damage_on_failure;
      const rawDamage = Number(damageReceipt.total);
      const amount = selected === "none" ? 0 : selected === "half" ? Math.floor(rawDamage / 2) : rawDamage;
      return {
        status: "resolved",
        event_drafts: [{
          effectId: effect.effect_id, targetActorId: "member-target", eventType: "damage",
          payload: { amount, damageType: "radiant", magical: true },
        }],
      };
    },
  };
}
Deno.test("save-cast preflight uses a server-owned typed save receipt and returns resolver effects", async () => {
  saveGlobals();
  const data = saveContext(false, "half");
  const result = await preflightSpellSaveCast(fetchWith(data), "https://example.supabase.co", "service-role", saveRequest);
  assertEquals(result.ok, true);
  assertEquals((result.owner_effects as Record<string, unknown>[])[0].amount, 2);
  assertEquals((result.summary as Record<string, unknown>).save_success, false);
});
Deno.test("save-cast preflight rejects cross-target save receipts", async () => {
  saveGlobals();
  const data = saveContext(false, "half");
  data.save_context.roll_receipt.target_id = "member-other";
  const result = await preflightSpellSaveCast(fetchWith(data), "https://example.supabase.co", "service-role", saveRequest);
  assertEquals(result.ok, false);
  assertEquals(result.code, "SPELL_ENGINE_SAVE_RECEIPT_INVALID");
});
Deno.test("save-cast preflight rejects unsupported area and untyped save recipes", async () => {
  saveGlobals();
  const area = saveContext(false, "half");
  (area.catalog_row.effect_recipes[0].target as Record<string, unknown>).area = { shape: "sphere" };
  const areaResult = await preflightSpellSaveCast(fetchWith(area), "https://example.supabase.co", "service-role", saveRequest);
  assertEquals(areaResult.ok, false);
  assertEquals(areaResult.code, "SPELL_ENGINE_SAVE_RECIPE_UNSUPPORTED");
  const untyped = saveContext(false, "half");
  delete (untyped.catalog_row.effect_recipes[0].save as Record<string, unknown>).damage_on_success;
  const untypedResult = await preflightSpellSaveCast(fetchWith(untyped), "https://example.supabase.co", "service-role", saveRequest);
  assertEquals(untypedResult.ok, false);
  assertEquals(untypedResult.code, "SPELL_ENGINE_SAVE_RECIPE_UNSUPPORTED");
});

Deno.test("save-cast preflight honors S-02 auto-failure even when the total exceeds DC", async () => {
  saveGlobals();
  const data = saveContext(false, "half");
  data.save_context.roll_receipt.total = 16;
  data.save_context.roll_receipt.success = false;
  data.save_context.roll_receipt.auto_failure = true;
  const result = await preflightSpellSaveCast(fetchWith(data), "https://example.supabase.co", "service-role", saveRequest);
  assertEquals(result.ok, true);
  assertEquals((result.owner_effects as Record<string, unknown>[])[0].amount, 2);
});


function areaSaveContext() {
  const effectId="sword_burst_dexterity_save_force_damage";
  const spellId="sword_burst";
  const targetIds=["npc:bandit","npc:guard"];
  const effect={
    effect_id:effectId,kind:"damage",
    trigger:{event_type:"spell_cast",actor_role:"caster",activation:"automatic",
      conditions:{area:null,movement:null,resource:null,use_count:null,check_kind:null,
        attack_outcome:null,saving_throw_outcome:null}},
    target:{entity_type:"creature",role:"all_eligible_creatures",
      count:null,range:{kind:"point",unit:"feet",distance:5},
      area:{kind:"self",unit:"feet",shape:"sphere",distance:5,
        area_size:{unit:"feet",radius:5},special_text:"Self (5-foot radius)"}},
    damage:{dice:"1d6",type:"force",per_slot_level:null,
      per_character_level:[{at_level:5,dice:"2d6"},{at_level:11,dice:"3d6"},{at_level:17,dice:"4d6"}]},
    save:{ability:"dexterity",damage_on_success:"none",damage_on_failure:"full"},
  };
  const damageReceiptId="51000000-0000-4000-8000-000000000001";
  const firstSaveId="51000000-0000-4000-8000-000000000002";
  const secondSaveId="51000000-0000-4000-8000-000000000003";
  const targetStates=[
    {actor_id:targetIds[0],actor_type:"npc",armor_class:12,state_revision:7,source_revision:2,display_name:"Haydut"},
    {actor_id:targetIds[1],actor_type:"npc",armor_class:13,state_revision:9,source_revision:4,display_name:"Muhafız"},
  ];
  const targetResults=[
    {receipt_id:firstSaveId,target_id:targetIds[0],target_state_revision:7,sheet_revision:2,
      ability:"dex",save_dc:14,natural:8,total:10,success:false,auto_failure:false,
      proficient:false,save_bonus:2,dice:[8],mode:"normal"},
    {receipt_id:secondSaveId,target_id:targetIds[1],target_state_revision:9,sheet_revision:4,
      ability:"dex",save_dc:14,natural:17,total:19,success:true,auto_failure:false,
      proficient:true,save_bonus:2,dice:[17],mode:"normal"},
  ];
  return {
    status:"ready",scene_revision:12,area_origin:null,receipt_id:"50000000-0000-4000-8000-000000000001",
    request_digest:"sha256:"+"a".repeat(64),roll_kind:"spell_area_saving_throw",
    spell_id:spellId,effect_id:effectId,caster_member_id:"member-1",
    caster_sheet_revision:3,caster_state_revision:4,
    encounter_id:"20000000-0000-4000-8000-000000000001",encounter_revision:8,
    target_actor_ids:targetIds,
    catalog_row:{
      spell_id:spellId,name_tr:"Kılıç Patlaması",spell_level:0,
      casting_time_kind:"action",concentration:false,ritual:false,
      components:{verbal:true,somatic:true,material:false},
      material:{required:false,cost_gp:null,consumed:false,description_tr:null},
      effect_recipes:[effect],status:"verified",ruleset:"dnd5e-2014",
    },
    approved_sheet:{class:"Wizard",level:"5",spellcasting:{
      castingAbility:"int",cantrips:[spellId],known:[],prepared:[],usedSlots:{},createdSlots:{},
    }},
    encounter:{revision:8,initiative_state:{status:"active",current_actor_id:"member-1"}},
    turn:{turn_id:"turn-area-1",revision:3,action_used:false,bonus_action_used:false,reaction_used:false},
    caster_state:{actor_id:"member-1",actor_type:"player",armor_class:12,source_revision:3,state_revision:4},
    target_states:targetStates,resources:{kind:"cantrip",slot_level:0,slot_total:0,slot_used:0},
    save_ability:"dex",save_dc:14,target_results:targetResults,
    damage_context:{
      receipt_id:damageReceiptId,effect_id:effectId,spell_id:spellId,
      kind:"damage",scope:"effect",target_id:null,target_state_revision:4,
      dice_expression:"2d6",critical:false,total:8,dice:[3,5],
    },
    roll_receipts:[
      {receipt_id:damageReceiptId,effect_id:effectId,spell_id:spellId,kind:"damage",
        scope:"effect",target_id:null,target_state_revision:4,dice_expression:"2d6",
        critical:false,total:8,dice:[3,5]},
      {receipt_id:firstSaveId,effect_id:effectId,spell_id:spellId,kind:"saving_throw",
        scope:"target",target_id:targetIds[0],target_state_revision:7,sheet_revision:2,
        ability:"dex",dc:14,natural:8,total:10,success:false,auto_failure:false,dice:[8],mode:"normal"},
      {receipt_id:secondSaveId,effect_id:effectId,spell_id:spellId,kind:"saving_throw",
        scope:"target",target_id:targetIds[1],target_state_revision:9,sheet_revision:4,
        ability:"dex",dc:14,natural:17,total:19,success:true,auto_failure:false,dice:[17],mode:"normal"},
    ],
    engine_context:{caster_level:5,character_revision:3,turn_revision:3},
  };
}
const areaSaveRequest={
  ...request,
  payload:{
    ...request.payload,spell_id:"sword_burst",slot_level:0,
    s02_receipt_id:"50000000-0000-4000-8000-000000000001",
    save_effect_id:"sword_burst_dexterity_save_force_damage",
    save_target_actor_ids:["npc:bandit","npc:guard"],expected_scene_revision:12,
  },
};
function areaSaveGlobals() {
  const root=globalThis as unknown as Record<string,unknown>;
  root.GMSpellEngineV1={
    prepareCast:(input:Record<string,unknown>)=>({
      status:"prepared",mechanical_plan:{
        operation:input.operation,slot_level:0,target_ids:input.target_ids,
        effects:input.spell && (input.spell as Record<string,unknown>).effects,
      },
    }),
  };
  root.GMSpellCatalogAdapterV1={adaptCatalogRow:(row:Record<string,unknown>)=>({
    ok:true,spell:{
      id:row.spell_id,ruleset:"dnd5e-2014",name_tr:row.name_tr,level:row.spell_level,
      casting_time:{kind:row.casting_time_kind},components:row.components,material:row.material,
      concentration:row.concentration,ritual:row.ritual,effects:row.effect_recipes,
    },
  })};
  root.GMSpellResolverV1={
    resolve:(input:Record<string,unknown>)=>{
      const receipts=input.roll_receipts as Record<string,unknown>[];
      const damage=receipts.find((row)=>row.kind==="damage" && row.scope==="effect");
      const plan=input.plan as Record<string,unknown>;
      const ids=plan.target_ids as string[];
      if(!damage || !Array.isArray(ids)) return {status:"needs_input",code:"AREA_RECEIPTS_MISSING"};
      const effect=((input.spell as Record<string,unknown>).effects as Record<string,unknown>[])[0];
      const save=effect.save as Record<string,unknown>;
      const drafts=ids.map((targetId)=>{
        const row=receipts.find((candidate)=>candidate.kind==="saving_throw" && candidate.target_id===targetId)!;
        const success=row.auto_failure===true?false:row.success===true;
        const outcome=success?save.damage_on_success:save.damage_on_failure;
        const amount=outcome==="none"?0:outcome==="half"?Math.floor(Number(damage.total)/2):Number(damage.total);
        const damageDefinition=effect.damage as Record<string,unknown>;
        return {effectId:effect.effect_id,targetActorId:targetId,eventType:"damage",
          payload:{amount,damageType:damageDefinition.type,magical:true}};
      });
      return {status:"resolved",event_drafts:drafts};
    },
  };
}
Deno.test("area save preflight shares one effect damage roll and resolves one independent save per target",async()=>{
  areaSaveGlobals();
  const data=areaSaveContext();
  const result=await preflightSpellAreaSaveCast(fetchWith(data),"https://example.supabase.co","service-role",areaSaveRequest);
  assertEquals(result.ok,true);
  const effects=result.owner_effects as Record<string,unknown>[];
  assertEquals(result.resolved_target_actor_ids,["npc:bandit","npc:guard"]);
  assertEquals(effects.length,2);
  assertEquals(effects.map((row)=>row.amount),[8,0]);
  const summary=result.summary as Record<string,unknown>;
  assertEquals(summary.shared_damage,8);
  assertEquals(summary.damage_events,2);
  assertEquals(summary.target_selection,"server_scene_authoritative");
  assertEquals(summary.scene_revision,12);
});
Deno.test("area save preflight rejects a stale scene revision from S-02",async()=>{
  areaSaveGlobals();
  const stale=areaSaveContext();
  stale.scene_revision=13;
  const result=await preflightSpellAreaSaveCast(fetchWith(stale),"https://example.supabase.co","service-role",areaSaveRequest);
  assertEquals(result.ok,false);
  assertEquals(result.code,"SPELL_ENGINE_AREA_SAVE_CONTEXT_INVALID");
});
Deno.test("area save preflight rejects duplicate target IDs before requesting S-02",async()=>{
  areaSaveGlobals();
  let calls=0;
  const duplicateRequest={...areaSaveRequest,payload:{
    ...areaSaveRequest.payload,save_target_actor_ids:["npc:bandit","npc:bandit"],
  }};
  const result=await preflightSpellAreaSaveCast(async()=>{calls++;return new Response("{}");},
    "https://example.supabase.co","service-role",duplicateRequest);
  assertEquals(result.ok,false);
  assertEquals(result.code,"SPELL_ENGINE_AREA_SAVE_INPUT_INVALID");
  assertEquals(calls,0);
});
Deno.test("area save preflight rejects missing target save receipts and target snapshot drift",async()=>{
  areaSaveGlobals();
  const missing=areaSaveContext();
  missing.roll_receipts=missing.roll_receipts.filter((row)=>row.kind!=="saving_throw" || row.target_id!=="npc:guard");
  const missingResult=await preflightSpellAreaSaveCast(fetchWith(missing),"https://example.supabase.co","service-role",areaSaveRequest);
  assertEquals(missingResult.ok,false);
  assertEquals(missingResult.code,"SPELL_ENGINE_AREA_RECEIPT_SET_INVALID");
  const stale=areaSaveContext();
  stale.roll_receipts[2].target_state_revision=8;
  const staleResult=await preflightSpellAreaSaveCast(fetchWith(stale),"https://example.supabase.co","service-role",areaSaveRequest);
  assertEquals(staleResult.ok,false);
  assertEquals(staleResult.code,"SPELL_ENGINE_AREA_TARGET_SAVE_RECEIPT_INVALID");
});

function burningHandsAreaSaveContext() {
  const spellId="burning_hands";
  const effectId="burning_hands_cone_dexterity_save_fire_damage";
  const objectEffectId="burning_hands_ignite_flammable_objects";
  const damageEffect={
    effect_id:effectId,kind:"damage",
    trigger:{event_type:"spell_cast",actor_role:"caster",activation:"automatic"},
    target:{entity_type:"creature",role:"all_eligible_creatures",count:null,range:null,
      area:{kind:"self",unit:"feet",shape:"cone",distance:15,
        area_size:{unit:"feet",length:15},special_text:"Self (15-foot cone)"}},
    damage:{dice:"3d6",type:"fire",per_slot_level:{dice:"1d6",type:"fire"},per_character_level:[]},
    save:{ability:"dexterity",damage_on_success:"half",damage_on_failure:"full"},
  };
  const objectEffect={
    effect_id:objectEffectId,kind:"object_ignition",
    trigger:{event_type:"spell_cast",actor_role:"caster",activation:"automatic"},
    target:{entity_type:"object",role:"affected_object",count:null,range:null,
      area:{kind:"self",unit:"feet",shape:"cone",distance:15,
        area_size:{unit:"feet",length:15},special_text:"Self (15-foot cone)"}},
    details:{excludes_worn_objects:true,excludes_carried_objects:true,ignites_flammable_objects:true},
  };
  const damageReceiptId="53000000-0000-4000-8000-000000000001";
  return {
    status:"ready",scene_revision:15,receipt_id:"52000000-0000-4000-8000-000000000001",
    request_digest:"sha256:"+"a".repeat(64),roll_kind:"spell_area_saving_throw",
    spell_id:spellId,effect_id:effectId,caster_member_id:"member-1",
    caster_sheet_revision:3,caster_state_revision:4,
    encounter_id:"20000000-0000-4000-8000-000000000001",encounter_revision:8,
    target_actor_ids:[],target_states:[],target_results:[],
    area_shape:"cone",area_direction:"south",area_origin:[2,3],area_length_cells:3,
    object_target_policy:"asset_flammable_true_unworn_uncarried_unburned",
    object_entity_ids:["flammable-firewood","flammable-rug"],
    catalog_row:{
      spell_id:spellId,name_tr:"Yanan Eller",spell_level:1,
      casting_time_kind:"action",concentration:false,ritual:false,
      components:{verbal:true,somatic:true,material:false},
      material:{required:false,cost_gp:null,consumed:false,description_tr:null},
      effect_recipes:[damageEffect,objectEffect],status:"verified",ruleset:"dnd5e-2014",
    },
    approved_sheet:{class:"Wizard",level:"5",spellcasting:{
      castingAbility:"int",cantrips:[],known:[spellId],prepared:[],usedSlots:{"2":0},createdSlots:{"2":2},
    }},
    encounter:{revision:8,initiative_state:{status:"active",current_actor_id:"member-1"}},
    turn:{turn_id:"turn-burning-hands",revision:3,action_used:false,bonus_action_used:false,reaction_used:false},
    caster_state:{actor_id:"member-1",actor_type:"player",armor_class:12,source_revision:3,state_revision:4},
    resources:{kind:"spell_slot",slot_level:2,slot_total:2,slot_used:0},
    save_ability:"dex",save_dc:14,
    damage_context:{
      receipt_id:damageReceiptId,effect_id:effectId,spell_id:spellId,
      kind:"damage",scope:"effect",target_id:null,target_state_revision:4,
      dice_expression:"4d6",critical:false,total:14,dice:[2,3,4,5],
    },
    roll_receipts:[{
      receipt_id:damageReceiptId,effect_id:effectId,spell_id:spellId,kind:"damage",
      scope:"effect",target_id:null,target_state_revision:4,dice_expression:"4d6",
      critical:false,total:14,dice:[2,3,4,5],
    }],
    engine_context:{caster_level:5,character_revision:3,turn_revision:3},
  };
}
const burningHandsAreaSaveRequest={
  ...request,
  payload:{
    ...request.payload,spell_id:"burning_hands",slot_level:2,
    s02_receipt_id:"52000000-0000-4000-8000-000000000001",
    save_effect_id:"burning_hands_cone_dexterity_save_fire_damage",
    save_target_actor_ids:[],expected_scene_revision:15,
    area_direction:"south",area_origin_x:2,area_origin_y:3,
  },
};
Deno.test("Burning Hands preflight supports zero creature targets and forwards the server-bound cone origin",async()=>{
  areaSaveGlobals();
  const data=burningHandsAreaSaveContext();
  const rpcArgs:Record<string,unknown>[]=[];
  const fetcher:typeof fetch=async(_input,init)=>{
    rpcArgs.push(JSON.parse(String(init?.body??"{}")) as Record<string,unknown>);
    return new Response(JSON.stringify(data),{status:200,headers:{"Content-Type":"application/json"}});
  };
  const result=await preflightSpellAreaSaveCast(fetcher,"https://example.supabase.co","service-role",burningHandsAreaSaveRequest);
  if(result.ok!==true) throw new Error("Burning Hands area preflight diagnostic: "+JSON.stringify(result));
  assertEquals(result.ok,true);
  assertEquals(result.resolved_target_actor_ids,[]);
  assertEquals(result.owner_effects,[]);
  assertEquals(result.ignited_object_entity_ids,["flammable-firewood","flammable-rug"]);
  assertEquals(rpcArgs[0]?.p_area_direction,"south");
  assertEquals(rpcArgs[0]?.p_area_origin_x,2);
  assertEquals(rpcArgs[0]?.p_area_origin_y,3);
  assertEquals(rpcArgs[0]?.p_target_actor_ids,[]);
  const summary=result.summary as Record<string,unknown>;
  assertEquals(summary.damage_events,0);
  assertEquals(summary.ignitable_object_count,2);
});
Deno.test("Burning Hands preflight rejects a missing or forged object-target policy",async()=>{
  areaSaveGlobals();
  const data=burningHandsAreaSaveContext();
  data.object_target_policy="client_supplied_object_list";
  const result=await preflightSpellAreaSaveCast(fetchWith(data),"https://example.supabase.co","service-role",burningHandsAreaSaveRequest);
  assertEquals(result.ok,false);
  assertEquals(result.code,"SPELL_ENGINE_AREA_OBJECT_TARGETS_INVALID");
});
Deno.test("Burning Hands preflight rejects malformed cone direction before calling S-02",async()=>{
  areaSaveGlobals();
  let calls=0;
  const badRequest={...burningHandsAreaSaveRequest,payload:{...burningHandsAreaSaveRequest.payload,area_direction:"up"}};
  const result=await preflightSpellAreaSaveCast(async()=>{calls++;return new Response("{}");},
    "https://example.supabase.co","service-role",badRequest);
  assertEquals(result.ok,false);
  assertEquals(result.code,"SPELL_ENGINE_AREA_SAVE_INPUT_INVALID");
  assertEquals(calls,0);
});


function fireballAreaSaveContext() {
  // This fixture intentionally mutates a Burning Hands-shaped context into a
  // Fireball point-sphere context; keep the test-only mutable payload flexible.
  const data=burningHandsAreaSaveContext() as unknown as Record<string, any>;
  const damage=data.catalog_row.effect_recipes[0];
  const ignition=data.catalog_row.effect_recipes[1];
  const area={kind:"point",unit:"feet",shape:"sphere",distance:20,
    area_size:{unit:"feet",radius:20},special_text:"Point (20-foot radius)"};
  damage.effect_id="fireball_creature_save_damage";
  damage.target.area=area;
  damage.target.range={kind:"point",unit:"feet",distance:150};
  damage.damage.dice="8d6";
  damage.save.ability="dexterity";
  ignition.effect_id="fireball_ignite_unattended_flammable_objects";
  ignition.target.area=area;
  data.spell_id="fireball";
  data.effect_id="fireball_creature_save_damage";
  data.area_shape="sphere";
  data.area_propagation="fireball_corner_spread_grid_flood_fill";
  data.area_origin={kind:"point",x:2,y:3,radius_cells:4};
  delete data.area_direction;
  delete data.area_length_cells;
  data.catalog_row.spell_id="fireball";
  data.catalog_row.name_tr="Alevtopu";
  data.catalog_row.spell_level=3;
  data.catalog_row.effect_recipes=[damage,ignition];
  data.damage_context.effect_id="fireball_creature_save_damage";
  data.damage_context.spell_id="fireball";
  data.damage_context.dice_expression="9d6";
  data.damage_context.total=31;
  data.damage_context.dice=[1,2,3,4,5,6,4,3,3];
  data.roll_receipts=[{
    ...data.roll_receipts[0],effect_id:"fireball_creature_save_damage",
    spell_id:"fireball",dice_expression:"9d6",total:31,dice:[1,2,3,4,5,6,4,3,3],
  }];
  data.approved_sheet.spellcasting.known=["fireball"];
  data.turn.turn_id="turn-fireball";
  data.resources={kind:"spell_slot",slot_level:4,slot_total:2,slot_used:0};
  data.save_ability="dex";data.save_dc=15;
  const saveReceiptId="53000000-0000-4000-8000-000000000002";
  data.target_actor_ids=["npc:bandit"];
  data.target_states=[{actor_id:"npc:bandit",actor_type:"npc",armor_class:12,state_revision:7,source_revision:9}];
  data.target_results=[{target_id:"npc:bandit",total:10,save_dc:15,success:false,auto_failure:false,receipt_id:saveReceiptId}];
  data.roll_receipts.push({
    receipt_id:saveReceiptId,effect_id:"fireball_creature_save_damage",spell_id:"fireball",
    kind:"saving_throw",scope:"target",target_id:"npc:bandit",target_state_revision:7,
    ability:"dex",dc:15,natural:8,total:10,success:false,auto_failure:false,dice:[8],
  });
  return data;
}
const fireballAreaSaveRequest={
  ...burningHandsAreaSaveRequest,
  payload:{
    ...burningHandsAreaSaveRequest.payload,
    spell_id:"fireball",slot_level:4,
    save_effect_id:"fireball_creature_save_damage",
    save_target_actor_ids:[],expected_scene_revision:15,
    area_origin_x:2,area_origin_y:3,
    area_direction:undefined,
  },
};

Deno.test("Fireball preflight uses point-sphere S-02 receipt, shared upcast damage and server-owned flammable objects",async()=>{
  areaSaveGlobals();
  const data=fireballAreaSaveContext();
  const rpcArgs:Record<string,unknown>[]=[];
  const fetcher:typeof fetch=async(input,init)=>{
    rpcArgs.push({url:String(input),...(JSON.parse(String(init?.body??"{}")) as Record<string,unknown>)});
    return new Response(JSON.stringify(data),{status:200,headers:{"Content-Type":"application/json"}});
  };
  const result=await preflightSpellAreaSaveCast(fetcher,"https://example.supabase.co","service-role",fireballAreaSaveRequest);
  if(result.ok!==true) throw new Error("Fireball area preflight diagnostic: "+JSON.stringify(result));
  assertEquals(result.ok,true,JSON.stringify(result));
  assertEquals(result.resolved_target_actor_ids,["npc:bandit"]);
  const ownerEffects=result.owner_effects as Record<string,unknown>[];
  assertEquals(ownerEffects.length,1);
  assertEquals(ownerEffects[0].amount,31);
  assertEquals(result.ignited_object_entity_ids,["flammable-firewood","flammable-rug"]);
  assertEquals(String(rpcArgs[0]?.url).includes("/rpc/s02_roll_gm_spell_area_save_v2"),true);
  assertEquals(rpcArgs[0]?.p_area_origin_x,2);
  assertEquals(rpcArgs[0]?.p_area_origin_y,3);
  assertEquals(rpcArgs[0]?.p_target_actor_ids,[]);
  assertEquals(rpcArgs[0]?.p_area_direction,undefined);
  const summary=result.summary as Record<string,unknown>;
  assertEquals(summary.area_shape,"sphere");
  assertEquals(summary.area_origin,{kind:"point",x:2,y:3});
  assertEquals(summary.shared_damage,31);
  assertEquals(summary.damage_events,1);
  assertEquals(summary.ignitable_object_count,2);
});

Deno.test("Fireball preflight rejects client-forged object selection policy",async()=>{
  areaSaveGlobals();
  const data=fireballAreaSaveContext();
  data.object_target_policy="client_supplied_object_list";
  const result=await preflightSpellAreaSaveCast(fetchWith(data),"https://example.supabase.co","service-role",fireballAreaSaveRequest);
  assertEquals(result.ok,false);
  assertEquals(result.code,"SPELL_ENGINE_AREA_OBJECT_TARGETS_INVALID");
});

Deno.test("Fireball preflight rejects wrong effect id or missing origin before S-02",async()=>{
  areaSaveGlobals();
  let calls=0;
  const bad={...fireballAreaSaveRequest,payload:{...fireballAreaSaveRequest.payload,save_effect_id:"wrong_effect"}};
  const result=await preflightSpellAreaSaveCast(async()=>{calls++;return new Response("{}");},
    "https://example.supabase.co","service-role",bad);
  assertEquals(result.ok,false);
  assertEquals(result.code,"SPELL_ENGINE_AREA_SAVE_INPUT_INVALID");
  const missingOrigin={...fireballAreaSaveRequest,payload:{...fireballAreaSaveRequest.payload,area_origin_x:undefined}};
  const second=await preflightSpellAreaSaveCast(async()=>{calls++;return new Response("{}");},
    "https://example.supabase.co","service-role",missingOrigin);
  assertEquals(second.ok,false);
  assertEquals(second.code,"SPELL_ENGINE_AREA_ORIGIN_INVALID");
  assertEquals(calls,0);
});

Deno.test("point-origin sphere area passes the signed origin to the v2 S-02 receipt RPC",async()=>{
  areaSaveGlobals();
  const data=areaSaveContext();
  const effect=data.catalog_row.effect_recipes[0] as any;
  effect.target.area={kind:"point",unit:"feet",shape:"sphere",distance:5,
    area_size:{unit:"feet",radius:5},special_text:"Point (5-foot radius)"};
  effect.target.range={kind:"point",unit:"feet",distance:30};
  (data as any).area_origin={kind:"point",x:8,y:7,radius_cells:1};
  const pointRequest={...areaSaveRequest,payload:{
    ...areaSaveRequest.payload,area_origin_x:8,area_origin_y:7,
  }};
  let calledUrl="";
  let calledBody:Record<string,unknown>={};
  const result=await preflightSpellAreaSaveCast(async(input,init)=>{
    calledUrl=String(input);
    calledBody=JSON.parse(String(init?.body??"{}"));
    return new Response(JSON.stringify(data),{status:200,headers:{"Content-Type":"application/json"}});
  },"https://example.supabase.co","service-role",pointRequest);
  assertEquals(result.ok,true);
  assertEquals(calledUrl.includes("/rpc/s02_roll_gm_spell_area_save_v2"),true);
  assertEquals(calledBody.p_area_origin_x,8);
  assertEquals(calledBody.p_area_origin_y,7);
  assertEquals((result.summary as Record<string,unknown>).area_origin,{kind:"point",x:8,y:7});
});

Deno.test("point-origin area input rejects half-specified coordinates before S-02",async()=>{
  areaSaveGlobals();
  let calls=0;
  const invalid={...areaSaveRequest,payload:{
    ...areaSaveRequest.payload,area_origin_x:8,
  }};
  const result=await preflightSpellAreaSaveCast(async()=>{calls++;return new Response("{}");},
    "https://example.supabase.co","service-role",invalid);
  assertEquals(result.ok,false);
  assertEquals(result.code,"SPELL_ENGINE_AREA_ORIGIN_INVALID");
  assertEquals(calls,0);
});

