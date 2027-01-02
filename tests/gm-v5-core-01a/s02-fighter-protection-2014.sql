-- D&D 5e 2014 Fighter Protection: shield, ally range/visibility,
-- attack reroll resolution, critical dice handling, reaction and RLS contract.
BEGIN;

DO $fighter_protection_acceptance$
DECLARE
  v_result jsonb;
  v_shield jsonb;
  v_def text;
  v_rpc_list regprocedure:=to_regprocedure('public.s02_fighter_protection_incoming_attacks_v1(text,text)');
  v_rpc_use regprocedure:=to_regprocedure('public.s02_fighter_protection_v1(text,text,uuid,uuid)');
BEGIN
  IF NOT gm_s02.fighter_fighting_style_is_valid_2014('protection') THEN
    RAISE EXCEPTION 'FIGHTER_PROTECTION_STYLE_NOT_IN_2014_ALLOWED_CHOICES';
  END IF;
  IF NOT gm_s02.character_has_protection_fighting_style_2014(
    '{"fighterFightingStyles":["protection"]}'::jsonb
  ) THEN
    RAISE EXCEPTION 'FIGHTER_PROTECTION_APPROVED_STYLE_NOT_RECOGNIZED';
  END IF;
  IF gm_s02.character_has_protection_fighting_style_2014(
    '{"fighterFightingStylesPending":["protection"]}'::jsonb
  ) THEN
    RAISE EXCEPTION 'FIGHTER_PROTECTION_PENDING_STYLE_MUST_NOT_ACTIVATE';
  END IF;

  v_shield:='{"inventoryState":{"items":[{"equippedSlot":"shield","quantity":1,"snapshot":{"category":"armor"}}]}}'::jsonb;
  IF NOT gm_s02.character_has_equipped_shield_2014(v_shield) THEN
    RAISE EXCEPTION 'FIGHTER_PROTECTION_EQUIPPED_SHIELD_NOT_RECOGNIZED';
  END IF;
  v_shield:='{"inventoryState":{"items":[{"equippedSlot":"mainHand","quantity":1,"snapshot":{"category":"armor"}}]}}'::jsonb;
  IF gm_s02.character_has_equipped_shield_2014(v_shield) THEN
    RAISE EXCEPTION 'FIGHTER_PROTECTION_UNEQUIPPED_SHIELD_MUST_NOT_COUNT';
  END IF;
  v_shield:='{"inventoryState":{"items":[{"equippedSlot":"shield","quantity":0,"snapshot":{"category":"armor"}}]}}'::jsonb;
  IF gm_s02.character_has_equipped_shield_2014(v_shield) THEN
    RAISE EXCEPTION 'FIGHTER_PROTECTION_EMPTY_SHIELD_STACK_MUST_NOT_COUNT';
  END IF;
  v_shield:='{"inventoryState":{"items":[{"equippedSlot":"shield","quantity":1,"snapshot":{"attunementRequired":true}}]}}'::jsonb;
  IF gm_s02.character_has_equipped_shield_2014(v_shield) THEN
    RAISE EXCEPTION 'FIGHTER_PROTECTION_UNATTUNED_SHIELD_MUST_NOT_COUNT';
  END IF;
  v_shield:='{"inventoryState":{"items":[{"equippedSlot":"shield","quantity":1,"attuned":true,"snapshot":{"attunementRequired":true}}]}}'::jsonb;
  IF NOT gm_s02.character_has_equipped_shield_2014(v_shield) THEN
    RAISE EXCEPTION 'FIGHTER_PROTECTION_ATTUNED_SHIELD_NOT_RECOGNIZED';
  END IF;

  -- Normal attack: a lower second d20 is applied as disadvantage.
  v_result:=gm_s02.resolve_fighter_protection_roll_2014(
    '{
      "roll_kind":"weapon_attack","hit":true,"damage_applied":false,
      "natural":16,"natural_20":false,"natural_1":false,"modifier":4,
      "total":20,"target_ac":18,"critical":false,"mode":"normal",
      "dice":[16],"damage_dice":[4,3],"damage_dice_total":7,
      "sneak_attack_dice":[],"sneak_attack_dice_total":0,
      "damage_flat_bonus":2,"damage_total":9
    }'::jsonb,
    8
  );
  IF v_result->>'mode'<>'disadvantage'
     OR v_result->>'natural'<>'8'
     OR v_result->>'total'<>'12'
     OR v_result->>'hit'<>'false'
     OR v_result->>'damage_total'<>'0'
     OR jsonb_array_length(v_result->'damage_dice')<>0
     OR v_result->>'fighter_protection_applied'<>'true' THEN
    RAISE EXCEPTION 'FIGHTER_PROTECTION_NORMAL_ATTACK_DID_NOT_TAKE_LOWER_DIE';
  END IF;

  -- Advantage cancels with Protection; only the new d20 remains.
  v_result:=gm_s02.resolve_fighter_protection_roll_2014(
    '{
      "roll_kind":"weapon_attack","hit":true,"damage_applied":false,
      "natural":18,"natural_20":false,"natural_1":false,"modifier":4,
      "total":22,"target_ac":15,"critical":false,"mode":"advantage",
      "dice":[12,18],"damage_dice":[4,3],"damage_dice_total":7,
      "sneak_attack_dice":[],"sneak_attack_dice_total":0,
      "damage_flat_bonus":2,"damage_total":9
    }'::jsonb,
    11
  );
  IF v_result->>'mode'<>'normal'
     OR v_result->>'natural'<>'11'
     OR v_result->>'total'<>'15'
     OR v_result->>'hit'<>'true'
     OR jsonb_array_length(v_result->'dice')<>1
     OR (v_result->'dice'->>0)<>'11'
     OR v_result->>'damage_total'<>'9' THEN
    RAISE EXCEPTION 'FIGHTER_PROTECTION_ADVANTAGE_CANCELLATION_INVALID';
  END IF;

  -- A critical hit that ceases to be critical loses exactly the extra weapon
  -- and Sneak Attack damage dice; flat damage modifiers are retained.
  v_result:=gm_s02.resolve_fighter_protection_roll_2014(
    '{
      "roll_kind":"weapon_attack","hit":true,"damage_applied":false,
      "natural":20,"natural_20":true,"natural_1":false,"modifier":5,
      "total":25,"target_ac":18,"critical":true,"mode":"normal",
      "dice":[20],"damage_dice":[1,4,2,5],"damage_dice_total":12,
      "sneak_attack_dice":[3,4],"sneak_attack_dice_total":7,
      "sneak_attack_base_dice_count":1,"sneak_attack_dice_count":2,
      "damage_flat_bonus":2,"damage_total":21
    }'::jsonb,
    14
  );
  IF v_result->>'mode'<>'disadvantage'
     OR v_result->>'natural'<>'14'
     OR v_result->>'critical'<>'false'
     OR v_result->>'hit'<>'true'
     OR v_result->>'damage_dice_total'<>'5'
     OR v_result->>'sneak_attack_dice_total'<>'3'
     OR v_result->>'damage_total'<>'10'
     OR jsonb_array_length(v_result->'fighter_protection_discarded_damage_dice')<>2
     OR jsonb_array_length(v_result->'fighter_protection_discarded_sneak_attack_dice')<>1 THEN
    RAISE EXCEPTION 'FIGHTER_PROTECTION_CRITICAL_DAMAGE_DICE_NOT_REDUCED';
  END IF;

  -- Natural 1 on the imposed roll removes the hit and all rolled damage.
  v_result:=gm_s02.resolve_fighter_protection_roll_2014(
    '{
      "roll_kind":"weapon_attack","hit":true,"damage_applied":false,
      "natural":20,"natural_20":true,"natural_1":false,"modifier":7,
      "total":27,"target_ac":18,"critical":true,"mode":"normal",
      "dice":[20],"damage_dice":[4,5,3,6],"damage_dice_total":18,
      "sneak_attack_dice":[],"sneak_attack_dice_total":0,
      "sneak_attack_base_dice_count":0,"damage_flat_bonus":2,"damage_total":20
    }'::jsonb,
    1
  );
  IF v_result->>'natural_1'<>'true'
     OR v_result->>'hit'<>'false'
     OR v_result->>'critical'<>'false'
     OR v_result->>'damage_total'<>'0' THEN
    RAISE EXCEPTION 'FIGHTER_PROTECTION_NATURAL_ONE_MUST_MISS';
  END IF;

  -- Protection cannot stack on an attack already at disadvantage.
  BEGIN
    PERFORM gm_s02.resolve_fighter_protection_roll_2014(
      '{
        "roll_kind":"weapon_attack","hit":true,"damage_applied":false,
        "natural":12,"modifier":4,"total":16,"target_ac":15,
        "critical":false,"mode":"disadvantage","dice":[12,17],
        "damage_dice":[4],"damage_dice_total":4,
        "sneak_attack_dice":[],"sneak_attack_dice_total":0,
        "damage_total":4
      }'::jsonb,
      5
    );
    RAISE EXCEPTION 'FIGHTER_PROTECTION_MUST_NOT_STACK_DISADVANTAGE';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM='FIGHTER_PROTECTION_MUST_NOT_STACK_DISADVANTAGE' THEN RAISE; END IF;
    IF SQLERRM<>'S02_FIGHTER_PROTECTION_NO_ADDITIONAL_DISADVANTAGE' THEN RAISE; END IF;
  END;

  v_def:=pg_get_functiondef(v_rpc_list);
  IF position('line_of_sight_clear_2014' IN v_def)=0
     OR position('v_distance_ft>5' IN v_def)=0
     OR position('v5_combat_applied_at IS NULL' IN v_def)=0
     OR position('fighter_protection_applied' IN v_def)=0
     OR position('re
action_available' IN v_def)=0 THEN
    RAISE EXCEPTION 'FIGHTER_PROTECTION_INCOMING_ATTACK_GATES_MISSING';
  END IF;
  v_def:=pg_get_functiondef(v_rpc_use);
  IF position('resolve_fighter_protection_roll_2014' IN v_def)=0
     OR position('fighter_protection_receipts_2014' IN v_def)=0
     OR position('reaction_available=false' IN v_def)=0
     OR position('v5_combat_applied_at' IN v_def)=0 THEN
    RAISE EXCEPTION 'FIGHTER_PROTECTION_DECISION_ATOMICITY_MISSING';
  END IF;
  IF v_rpc_list IS NULL OR v_rpc_use IS NULL
     OR NOT (SELECT prosecdef FROM pg_proc WHERE oid=v_rpc_list)
     OR NOT (SELECT prosecdef FROM pg_proc WHERE oid=v_rpc_use)
     OR NOT has_function_privilege('authenticated',v_rpc_list,'EXECUTE')
     OR NOT has_function_privilege('authenticated',v_rpc_use,'EXECUTE')
     OR has_function_privilege('anon',v_rpc_list,'EXECUTE')
     OR has_function_privilege('anon',v_rpc_use,'EXECUTE') THEN
    RAISE EXCEPTION 'FIGHTER_PROTECTION_RPC_ACL_INVALID';
  END IF;
  IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid='gm_s02.fighter_protection_receipts_2014'::regclass)
     OR has_table_privilege('authenticated','gm_s02.fighter_protection_receipts_2014','SELECT')
     OR has_table_privilege('anon','gm_s02.fighter_protection_receipts_2014','SELECT') THEN
    RAISE EXCEPTION 'FIGHTER_PROTECTION_RECEIPT_TABLE_RLS_INVALID';
  END IF;
END;
$fighter_protection_acceptance$;

ROLLBACK;
