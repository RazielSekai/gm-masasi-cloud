-- D&D 5e 2014 Protection: a natural 20 after canceling advantage
-- promotes the hit to a critical and adds exactly one set of bonus damage dice.
BEGIN;

DO $fighter_protection_critical_promotion$
DECLARE
  v_result jsonb;
  v_input jsonb;
  v_definition text;
BEGIN
  v_input:=jsonb_build_object(
    'roll_kind','weapon_attack',
    'critical',true,
    'hit',true,
    'damage_applied',false,
    'damage_dice_formula','1d8',
    'damage_dice',jsonb_build_array(4),
    'damage_dice_total',4,
    'damage_flat_bonus',2,
    'damage_total',9,
    'sneak_attack_applied',true,
    'sneak_attack_base_dice_count',1,
    'sneak_attack_dice_count',1,
    'sneak_attack_dice',jsonb_build_array(3),
    'sneak_attack_dice_total',3,
    'great_weapon_fighting_eligible',true,
    'great_weapon_fighting_rerolls','[]'::jsonb,
    'fighter_protection_applied',true,
    'fighter_protection_previous_mode','advantage',
    'fighter_protection_previous_natural',18,
    'natural',20
  );

  v_result:=gm_s02.extend_fighter_protection_critical_damage_2014(
    v_input,
    '[2]'::jsonb,
    '[5]'::jsonb,
    '[{"discarded":1,"used":2,"die_sides":8,"rerolled":true}]'::jsonb
  );

  IF v_result->>'critical'<>'true'
     OR v_result->>'fighter_protection_critical_dice_added'<>'true'
     OR v_result->'damage_dice'<>'[4,2]'::jsonb
     OR v_result->>'damage_dice_total'<>'6'
     OR v_result->'sneak_attack_dice'<>'[3,5]'::jsonb
     OR v_result->>'sneak_attack_dice_total'<>'8'
     OR v_result->>'sneak_attack_dice_count'<>'2'
     OR v_result->>'damage_total'<>'16'
     OR jsonb_array_length(v_result->'great_weapon_fighting_rerolls')<>1 THEN
    RAISE EXCEPTION 'FIGHTER_PROTECTION_CRITICAL_PROMOTION_DAMAGE_INVALID: %',v_result;
  END IF;

  -- Reject a malformed critical payload instead of silently under-rolling dice.
  BEGIN
    PERFORM gm_s02.extend_fighter_protection_critical_damage_2014(
      v_input,'[]'::jsonb,'[5]'::jsonb,'[]'::jsonb
    );
    RAISE EXCEPTION 'FIGHTER_PROTECTION_CRITICAL_PROMOTION_MUST_REJECT_MISSING_WEAPON_DIE';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM='FIGHTER_PROTECTION_CRITICAL_PROMOTION_MUST_REJECT_MISSING_WEAPON_DIE' THEN RAISE; END IF;
    IF SQLERRM<>'S02_FIGHTER_PROTECTION_CRITICAL_WEAPON_DICE_COUNT_INVALID' THEN RAISE; END IF;
  END;

  v_definition:=pg_get_functiondef(
    'public.s02_fighter_protection_v1(text,text,uuid,uuid)'::regprocedure
  );
  IF position('extend_fighter_protection_critical_damage_2014' IN v_definition)=0
     OR position('fighter_protection_previous_mode' IN v_definition)=0
     OR position('great_weapon_fighting_eligible' IN v_definition)=0 THEN
    RAISE EXCEPTION 'FIGHTER_PROTECTION_CRITICAL_PROMOTION_NOT_WIRED_TO_DECISION_RPC';
  END IF;

  IF NOT has_function_privilege(
      'authenticated',
      'public.s02_fighter_protection_v1(text,text,uuid,uuid)'::regprocedure,
      'EXECUTE'
    )
     OR has_function_privilege(
      'anon',
      'public.s02_fighter_protection_v1(text,text,uuid,uuid)'::regprocedure,
      'EXECUTE'
    ) THEN
    RAISE EXCEPTION 'FIGHTER_PROTECTION_CRITICAL_PROMOTION_RPC_ACL_INVALID';
  END IF;
END;
$fighter_protection_critical_promotion$;

ROLLBACK;
