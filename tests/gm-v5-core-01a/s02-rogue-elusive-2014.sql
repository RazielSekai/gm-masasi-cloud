-- D&D 5e 2014 Rogue Elusive acceptance.
BEGIN;
DO $rogue_elusive$
DECLARE
  v_rogue17 jsonb:=jsonb_build_object('class','Rogue','level',17);
  v_rogue18 jsonb:=jsonb_build_object('class','Rogue','level',18);
  v_rogue20 jsonb:=jsonb_build_object('class','Düzenbaz','level',20);
  v_fighter jsonb:=jsonb_build_object('class','Fighter','level',20);
  v_stunned jsonb:=jsonb_build_array(jsonb_build_object('condition_id','stunned'));
  v_incapacitated jsonb:=jsonb_build_array(jsonb_build_object('condition_id','incapacitated'));
  v_weapon text;
  v_spell text;
BEGIN
  IF to_regprocedure('gm_s02.rogue_elusive_active_2014(jsonb,jsonb)') IS NULL THEN
    RAISE EXCEPTION 'S02_ROGUE_ELUSIVE_HELPER_MISSING';
  END IF;
  IF gm_s02.rogue_elusive_active_2014(v_rogue17,'[]'::jsonb) THEN
    RAISE EXCEPTION 'S02_ROGUE_ELUSIVE_GRANTED_BEFORE_LEVEL18';
  END IF;
  IF NOT gm_s02.rogue_elusive_active_2014(v_rogue18,'[]'::jsonb)
     OR NOT gm_s02.rogue_elusive_active_2014(v_rogue20,'[]'::jsonb) THEN
    RAISE EXCEPTION 'S02_ROGUE_ELUSIVE_NOT_ACTIVE_LEVEL18_PLUS';
  END IF;
  IF gm_s02.rogue_elusive_active_2014(v_fighter,'[]'::jsonb) THEN
    RAISE EXCEPTION 'S02_NON_ROGUE_RECEIVED_ELUSIVE';
  END IF;
  IF gm_s02.rogue_elusive_active_2014(v_rogue18,v_stunned)
     OR gm_s02.rogue_elusive_active_2014(v_rogue18,v_incapacitated) THEN
    RAISE EXCEPTION 'S02_ROGUE_ELUSIVE_ACTIVE_WHILE_INCAPACITATED';
  END IF;

  v_weapon:=pg_get_functiondef('public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure);
  v_spell:=pg_get_functiondef('public.s02_roll_gm_spell_attack_v1(text,text,integer)'::regprocedure);
  -- Pin the actual current attack-roll ordering: requested advantage is removed
  -- before disadvantage aggregation, and the Reckless source is suppressed.
  IF position('v_elusive:=gm_s02.rogue_elusive_active_2014(v_target.sheet_snapshot,v_target.conditions)' IN v_weapon)=0
     OR position('IF v_elusive AND v_requested_mode=''advantage'' THEN v_requested_mode:=''normal''; END IF;' IN v_weapon)=0
     OR position('v_armor_rule_disadvantage OR v_heavy_weapon_rule_disadvantage OR v_long_range_disadvantage OR v_close_hostile_disadvantage' IN v_weapon)=0
     OR position('AND NOT v_elusive' IN v_weapon)=0 THEN
    RAISE EXCEPTION 'S02_ROGUE_ELUSIVE_WEAPON_MODE_ORDER_OR_RECKLESS_NOT_WIRED';
  END IF;
  IF position('v_elusive:=gm_s02.rogue_elusive_active_2014(v_target.sheet_snapshot,v_target.conditions)' IN v_spell)=0
     OR position('IF v_elusive AND v_mode=''advantage'' THEN v_mode:=''normal''; END IF;' IN v_spell)=0
     OR position('v_close_hostile_disadvantage' IN v_spell)=0
     OR position('AND NOT v_elusive' IN v_spell)=0 THEN
    RAISE EXCEPTION 'S02_ROGUE_ELUSIVE_SPELL_MODE_ORDER_OR_RECKLESS_NOT_WIRED';
  END IF;
  IF position('v_natural_b:=CASE WHEN v_mode=''normal'' THEN NULL ELSE 1+floor(random()*20)::integer END;' IN v_weapon)=0
     OR position('v_natural_b:=CASE WHEN v_mode=''normal'' THEN NULL ELSE 1+floor(random()*20)::integer END;' IN v_spell)=0 THEN
    RAISE EXCEPTION 'S02_ROGUE_ELUSIVE_D20_FINAL_MODE_NOT_CONSUMED';
  END IF;
  IF position('gm_s02.rogue_elusive_active_2014(v_target.sheet_snapshot,v_target.conditions)' IN v_weapon)=0
     OR position('IF v_elusive AND v_mode=''advantage'' THEN v_mode:=''normal''; END IF;' IN v_weapon)=0
     OR position('AND NOT v_elusive THEN' IN v_weapon)=0 THEN
    RAISE EXCEPTION 'S02_ROGUE_ELUSIVE_NOT_WIRED_TO_WEAPON_ATTACK_MODE';
  END IF;
  IF position('gm_s02.rogue_elusive_active_2014(v_target.sheet_snapshot,v_target.conditions)' IN v_spell)=0
     OR position('IF v_elusive AND v_mode=''advantage'' THEN v_mode:=''normal''; END IF;' IN v_spell)=0
     OR position('AND NOT v_elusive THEN' IN v_spell)=0 THEN
    RAISE EXCEPTION 'S02_ROGUE_ELUSIVE_NOT_WIRED_TO_SPELL_ATTACK_MODE';
  END IF;
  IF has_function_privilege('anon','gm_s02.rogue_elusive_active_2014(jsonb,jsonb)','EXECUTE')
     OR has_function_privilege('authenticated','gm_s02.rogue_elusive_active_2014(jsonb,jsonb)','EXECUTE')
     OR has_function_privilege('service_role','gm_s02.rogue_elusive_active_2014(jsonb,jsonb)','EXECUTE') THEN
    RAISE EXCEPTION 'S02_ROGUE_ELUSIVE_HELPER_CLIENT_GRANT_FORBIDDEN';
  END IF;
END;
$rogue_elusive$;
ROLLBACK;
