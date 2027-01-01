-- Acceptance for 2014 Evasion damage outcomes.
-- Evasion applies to Dex saves for half damage, at level 7+, unless incapacitated.
DO $evasion_test$
DECLARE
  v_monk7 jsonb:=jsonb_build_object('class','Monk','level',7);
  v_monk6 jsonb:=jsonb_build_object('class','Monk','level',6);
  v_rogue7 jsonb:=jsonb_build_object('class','Rogue','level',7);
  v_fighter7 jsonb:=jsonb_build_object('class','Fighter','level',7);
  v_charmed jsonb:=jsonb_build_array(jsonb_build_object('condition_id','charmed'));
  v_incapacitated jsonb:=jsonb_build_array(jsonb_build_object('condition_id','incapacitated'));
  v_stunned jsonb:=jsonb_build_array(jsonb_build_object('condition_id','stunned'));
  v_paralyzed jsonb:=jsonb_build_array(jsonb_build_object('condition_id','paralyzed'));
  v_localized_stunned jsonb:=jsonb_build_array(jsonb_build_object('condition_id','Sersemlemiş'));
  v_single_definition text;
  v_area_definition text;
BEGIN
  IF to_regprocedure('gm_combat.evasion_damage_outcome_2014(jsonb,jsonb,text,text,text,boolean)') IS NULL THEN
    RAISE EXCEPTION 'S02_EVASION_HELPER_MISSING';
  END IF;
  IF has_function_privilege('anon',
       'gm_combat.evasion_damage_outcome_2014(jsonb,jsonb,text,text,text,boolean)','EXECUTE')
     OR has_function_privilege('authenticated',
       'gm_combat.evasion_damage_outcome_2014(jsonb,jsonb,text,text,text,boolean)','EXECUTE')
     OR has_function_privilege('service_role',
       'gm_combat.evasion_damage_outcome_2014(jsonb,jsonb,text,text,text,boolean)','EXECUTE') THEN
    RAISE EXCEPTION 'S02_EVASION_HELPER_ACL_INVALID';
  END IF;

  IF gm_combat.evasion_damage_outcome_2014(v_monk7,'[]'::jsonb,'dexterity','half','full',true)
       IS DISTINCT FROM 'none'
     OR gm_combat.evasion_damage_outcome_2014(v_monk7,'[]'::jsonb,'dex','half','full',false)
       IS DISTINCT FROM 'half' THEN
    RAISE EXCEPTION 'S02_EVASION_MONK_LEVEL_7_DAMAGE_OUTCOME_INVALID';
  END IF;

  -- Charmed does not incapacitate; stunned, paralyzed or incapacitated does.
  IF gm_combat.evasion_damage_outcome_2014(v_monk7,v_charmed,'dex','half','full',true)
       IS DISTINCT FROM 'none'
     OR gm_combat.evasion_damage_outcome_2014(v_monk7,v_incapacitated,'dex','half','full',true)
       IS DISTINCT FROM 'half'
     OR gm_combat.evasion_damage_outcome_2014(v_monk7,v_stunned,'dex','half','full',false)
       IS DISTINCT FROM 'full'
     OR gm_combat.evasion_damage_outcome_2014(v_monk7,v_paralyzed,'dex','half','full',true)
       IS DISTINCT FROM 'half'
     OR gm_combat.evasion_damage_outcome_2014(v_monk7,v_localized_stunned,'dex','half','full',true)
       IS DISTINCT FROM 'half' THEN
    RAISE EXCEPTION 'S02_EVASION_INCAPACITATION_GATE_INVALID';
  END IF;

  -- Evasion is class- and level-gated, and only modifies a Dex half-on-success save.
  IF gm_combat.evasion_damage_outcome_2014(v_monk6,'[]'::jsonb,'dex','half','full',true)
       IS DISTINCT FROM 'half'
     OR gm_combat.evasion_damage_outcome_2014(v_fighter7,'[]'::jsonb,'dex','half','full',true)
       IS DISTINCT FROM 'half'
     OR gm_combat.evasion_damage_outcome_2014(v_monk7,'[]'::jsonb,'con','half','full',true)
       IS DISTINCT FROM 'half'
     OR gm_combat.evasion_damage_outcome_2014(v_monk7,'[]'::jsonb,'dex','none','full',false)
       IS DISTINCT FROM 'full'
     OR gm_combat.evasion_damage_outcome_2014(v_monk7,'[]'::jsonb,'dex','half','half',false)
       IS DISTINCT FROM 'half'
     OR gm_combat.evasion_damage_outcome_2014(v_rogue7,'[]'::jsonb,'dex','half','full',true)
       IS DISTINCT FROM 'none' THEN
    RAISE EXCEPTION 'S02_EVASION_SCOPE_OR_LEVEL_GATE_INVALID';
  END IF;

  SELECT pg_get_functiondef(
    'public.gm_v5_cast_spell_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,uuid,uuid,jsonb)'::regprocedure
  ) INTO v_single_definition;
  SELECT pg_get_functiondef(
    'public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb)'::regprocedure
  ) INTO v_area_definition;

  IF v_single_definition NOT ILIKE '%gm_combat.evasion_damage_outcome_2014%'
     OR v_single_definition NOT ILIKE '%v_target_binding.approved_sheet%'
     OR v_single_definition NOT ILIKE '%S02_SPELL_SAVE_TARGET_APPROVAL_CHANGED%'
     OR v_area_definition NOT ILIKE '%gm_combat.evasion_damage_outcome_2014%' THEN
    RAISE EXCEPTION 'S02_EVASION_SPELL_OWNER_WIRING_INVALID';
  END IF;

  RAISE NOTICE 'PASS: 2014 Evasion applies to level-7+ Monk/Rogue Dex saves for half damage, halves failure damage, respects incapacitation, leaves other saves unchanged, and is wired to both single-target and area spell owners.';
END;
$evasion_test$;
