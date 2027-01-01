-- D&D 5e 2014 Monk Evasion acceptance.
-- Proves passive Dexterity-save damage conversion and all key eligibility gates.
DO $monk_evasion$
DECLARE
  v_result jsonb;
  v_sheet jsonb:=jsonb_build_object('class','Monk','level',7);
  v_conditions jsonb:='[]'::jsonb;
BEGIN
  IF to_regprocedure('gm_combat.monk_evasion_damage_2014(jsonb,jsonb,text,text,text,boolean,integer,integer)') IS NULL THEN
    RAISE EXCEPTION 'MONK_EVASION_HELPER_MISSING';
  END IF;
  IF has_function_privilege('anon',
       'gm_combat.monk_evasion_damage_2014(jsonb,jsonb,text,text,text,boolean,integer,integer)','EXECUTE')
     OR has_function_privilege('authenticated',
       'gm_combat.monk_evasion_damage_2014(jsonb,jsonb,text,text,text,boolean,integer,integer)','EXECUTE')
     OR has_function_privilege('service_role',
       'gm_combat.monk_evasion_damage_2014(jsonb,jsonb,text,text,text,boolean,integer,integer)','EXECUTE') THEN
    RAISE EXCEPTION 'MONK_EVASION_HELPER_MUST_REMAIN_PRIVATE';
  END IF;

  -- Successful save: Evasion converts the normal half damage to zero.
  v_result:=gm_combat.monk_evasion_damage_2014(
    v_sheet,v_conditions,'dexterity','half','full',true,18,30
  );
  IF v_result->>'applied'<>'true' OR v_result->>'outcome'<>'none'
     OR (v_result->>'amount')::integer<>0
     OR v_result->>'base_outcome'<>'half' THEN
    RAISE EXCEPTION 'MONK_EVASION_SUCCESS_DAMAGE_INVALID: %',v_result;
  END IF;

  -- Failed save: Evasion halves the otherwise full damage, rounded down.
  v_result:=gm_combat.monk_evasion_damage_2014(
    v_sheet,v_conditions,'dex','half','full',false,19,30
  );
  IF v_result->>'applied'<>'true' OR v_result->>'outcome'<>'half'
     OR (v_result->>'amount')::integer<>9
     OR v_result->>'base_outcome'<>'full' THEN
    RAISE EXCEPTION 'MONK_EVASION_FAILURE_DAMAGE_INVALID: %',v_result;
  END IF;

  -- Restraint does not disable Evasion; the level gate includes the full 7-20 range.
  v_result:=gm_combat.monk_evasion_damage_2014(
    jsonb_set(v_sheet,'{level}','20'::jsonb),'["restrained"]'::jsonb,
    'dexterity','half','full',false,19,30
  );
  IF v_result->>'applied'<>'true' OR v_result->>'outcome'<>'half'
     OR (v_result->>'amount')::integer<>9 THEN
    RAISE EXCEPTION 'MONK_EVASION_RESTRAINED_OR_LEVEL_20_INVALID: %',v_result;
  END IF;

  -- Level 6 and non-Monk characters retain the catalogue outcome.
  v_result:=gm_combat.monk_evasion_damage_2014(
    jsonb_set(v_sheet,'{level}','6'::jsonb),v_conditions,'dex','half','full',true,18,30
  );
  IF v_result->>'applied'<>'false' OR v_result->>'outcome'<>'half'
     OR (v_result->>'amount')::integer<>9 THEN
    RAISE EXCEPTION 'MONK_EVASION_LEVEL_GATE_INVALID: %',v_result;
  END IF;
  v_result:=gm_combat.monk_evasion_damage_2014(
    jsonb_set(v_sheet,'{class}','"Rogue"'::jsonb),v_conditions,'dex','half','full',true,18,30
  );
  IF v_result->>'applied'<>'false' OR v_result->>'amount'<>'9' THEN
    RAISE EXCEPTION 'MONK_EVASION_CLASS_GATE_INVALID: %',v_result;
  END IF;

  -- No Evasion for non-Dexterity saves, or a save whose success does not halve damage.
  v_result:=gm_combat.monk_evasion_damage_2014(
    v_sheet,v_conditions,'str','half','full',true,18,30
  );
  IF v_result->>'applied'<>'false' OR v_result->>'amount'<>'9' THEN
    RAISE EXCEPTION 'MONK_EVASION_NON_DEX_SAVE_GATE_INVALID: %',v_result;
  END IF;
  v_result:=gm_combat.monk_evasion_damage_2014(
    v_sheet,v_conditions,'dex','none','full',true,18,30
  );
  IF v_result->>'applied'<>'false' OR v_result->>'amount'<>'0' THEN
    RAISE EXCEPTION 'MONK_EVASION_NON_HALF_SUCCESS_GATE_INVALID: %',v_result;
  END IF;

  -- Incapacitated and its 2014 sources disable Evasion.
  FOR v_conditions IN
    SELECT value FROM jsonb_array_elements(
      '[
        ["incapacitated"],
        ["stunned"],
        [{"condition_id":"paralyzed"}],
        [{"conditionId":"unconscious"}],
        ["petrified"],
        ["aciz"]
      ]'::jsonb
    )
  LOOP
    v_result:=gm_combat.monk_evasion_damage_2014(
      v_sheet,v_conditions,'dex','half','full',true,18,30
    );
    IF v_result->>'applied'<>'false' OR v_result->>'amount'<>'9'
       OR v_result->>'reason'<>'incapacitated' THEN
      RAISE EXCEPTION 'MONK_EVASION_INCAPACITATED_GATE_INVALID: conditions=% result=%',
        v_conditions,v_result;
    END IF;
  END LOOP;

  -- At 0 HP the target is unable to benefit; malformed condition payloads fail closed.
  v_result:=gm_combat.monk_evasion_damage_2014(
    v_sheet,'[]'::jsonb,'dex','half','full',true,18,0
  );
  IF v_result->>'applied'<>'false' THEN
    RAISE EXCEPTION 'MONK_EVASION_ZERO_HP_GATE_INVALID: %',v_result;
  END IF;
  v_result:=gm_combat.monk_evasion_damage_2014(
    v_sheet,'{}'::jsonb,'dex','half','full',true,18,30
  );
  IF v_result->>'applied'<>'false' THEN
    RAISE EXCEPTION 'MONK_EVASION_MALFORMED_CONDITIONS_NOT_FAIL_CLOSED: %',v_result;
  END IF;

  IF position('monk_evasion_damage_2014' IN pg_get_functiondef(
       'public.gm_v5_cast_spell_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,uuid,uuid,jsonb)'::regprocedure
     ))=0
     OR position('v_resolved_effects' IN pg_get_functiondef(
       'public.gm_v5_cast_spell_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,uuid,uuid,jsonb)'::regprocedure
     ))=0
     OR position('monk_evasion_damage_2014' IN pg_get_functiondef(
       'public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb)'::regprocedure
     ))=0
     OR position('v_resolved_effects' IN pg_get_functiondef(
       'public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb)'::regprocedure
     ))=0 THEN
    RAISE EXCEPTION 'MONK_EVASION_NOT_CONNECTED_TO_BOTH_SPELL_SAVE_OWNERS';
  END IF;

  RAISE NOTICE 'PASS: Monk Evasion is passive at level 7+, only for Dex saves that normally halve damage; success=0, failure=half, incapacitation disables it, both spell-save owners sanitize damage server-side.';
END;
$monk_evasion$;
