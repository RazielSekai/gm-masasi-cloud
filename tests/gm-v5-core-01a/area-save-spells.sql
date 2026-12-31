DO $assert$
DECLARE
  v_s02 regprocedure := to_regprocedure(
    'public.s02_roll_gm_spell_area_save_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text)'
  );
  v_owner regprocedure := to_regprocedure(
    'public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb)'
  );
  v_scene_helper regprocedure := to_regprocedure(
    'gm_s02.scene_self_area_target_ids_2014(uuid,uuid,text,integer,boolean)'
  );
  v_generic regprocedure := to_regprocedure(
    'public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb)'
  );
  v_s02_definition text;
  v_owner_definition text;
  v_generic_definition text;
  v_scene_helper_definition text;
BEGIN
  IF v_s02 IS NULL THEN
    RAISE EXCEPTION 'AREA_SAVE_S02_RECEIPT_RPC_MISSING';
  END IF;
  IF v_owner IS NULL THEN
    RAISE EXCEPTION 'AREA_SAVE_ATOMIC_OWNER_RPC_MISSING';
  END IF;
  IF v_scene_helper IS NULL THEN
    RAISE EXCEPTION 'AREA_SAVE_SCENE_TARGET_HELPER_MISSING';
  END IF;
  IF v_generic IS NULL THEN
    RAISE EXCEPTION 'AREA_SAVE_GENERIC_CAST_OWNER_MISSING';
  END IF;

  IF has_function_privilege('anon',v_s02,'EXECUTE')
     OR has_function_privilege('authenticated',v_s02,'EXECUTE')
     OR NOT has_function_privilege('service_role',v_s02,'EXECUTE') THEN
    RAISE EXCEPTION 'AREA_SAVE_S02_RECEIPT_RPC_ACL_INVALID';
  END IF;
  IF has_function_privilege('anon',v_owner,'EXECUTE')
     OR has_function_privilege('authenticated',v_owner,'EXECUTE')
     OR NOT has_function_privilege('service_role',v_owner,'EXECUTE') THEN
    RAISE EXCEPTION 'AREA_SAVE_OWNER_RPC_ACL_INVALID';
  END IF;
  IF has_function_privilege('anon',v_scene_helper,'EXECUTE') OR has_function_privilege('authenticated',v_scene_helper,'EXECUTE') OR has_function_privilege('service_role',v_scene_helper,'EXECUTE') THEN
    RAISE EXCEPTION 'AREA_SAVE_SCENE_HELPER_ACL_INVALID';
  END IF;
  IF has_function_privilege('anon',v_generic,'EXECUTE')
     OR has_function_privilege('authenticated',v_generic,'EXECUTE')
     OR NOT has_function_privilege('service_role',v_generic,'EXECUTE') THEN
    RAISE EXCEPTION 'AREA_SAVE_GENERIC_CAST_RPC_ACL_INVALID';
  END IF;

  SELECT pg_get_functiondef(v_s02) INTO v_s02_definition;
  SELECT pg_get_functiondef(v_owner) INTO v_owner_definition;
  SELECT pg_get_functiondef(v_generic) INTO v_generic_definition;
  SELECT pg_get_functiondef(v_scene_helper) INTO v_scene_helper_definition;

  IF v_s02_definition NOT ILIKE '%SECURITY DEFINER%'
     OR v_s02_definition NOT ILIKE '%scope%'
     OR v_s02_definition NOT ILIKE '%saving_throw%'
     OR v_s02_definition NOT ILIKE '%target_actor_ids%'
     OR v_s02_definition NOT ILIKE '%scene_revision%'
     OR v_s02_definition NOT ILIKE '%S02_SPELL_AREA_TARGET_SET_NOT_SCENE_DERIVED%'
     OR v_s02_definition NOT ILIKE '%S02_SPELL_AREA_NPC_SAVE_BONUS_REQUIRED%' THEN
    RAISE EXCEPTION 'AREA_SAVE_S02_TYPED_TARGET_RECEIPT_CONTRACT_MISSING';
  END IF;
  IF v_owner_definition NOT ILIKE '%SECURITY DEFINER%'
     OR v_owner_definition NOT ILIKE '%spell_cast_applied_at%'
     OR v_owner_definition NOT ILIKE '%S02_SPELL_AREA_RECEIPT_CONSUMPTION_ATOMICITY_FAILED%'
     OR v_owner_definition NOT ILIKE '%S02_SPELL_AREA_TARGET_SAVE_RESULT_BINDING_INVALID%'
     OR v_owner_definition NOT ILIKE '%target_actor_ids%' THEN
    RAISE EXCEPTION 'AREA_SAVE_ATOMIC_OWNER_VALIDATION_MISSING';
  END IF;
  IF v_scene_helper_definition NOT ILIKE '%gm_scene.room_scenes%' OR v_scene_helper_definition NOT ILIKE '%scene_grid_distance_internal_2014%' OR v_scene_helper_definition NOT ILIKE '%movement_cell_open_2014%' OR v_scene_helper_definition NOT ILIKE '%line_of_sight_clear_2014%' OR v_scene_helper_definition NOT ILIKE '%S02_SCENE_AREA_ROSTER_NOT_EXACT%' OR v_scene_helper_definition NOT ILIKE '%S02_SCENE_AREA_LINE_OF_EFFECT_UNSUPPORTED%' THEN
    RAISE EXCEPTION 'AREA_SAVE_SCENE_TARGET_DERIVATION_MISSING';
  END IF;
  IF v_owner_definition NOT ILIKE '%gm_scene.room_scenes%' OR v_owner_definition NOT ILIKE '%SPELL_AREA_SAVE_SCENE_REVISION_CHANGED%' THEN
    RAISE EXCEPTION 'AREA_SAVE_OWNER_SCENE_REVISION_GUARD_MISSING';
  END IF;
  IF v_generic_definition NOT ILIKE '%gm_combat.save_receipt_validated%'
     OR v_generic_definition NOT ILIKE '%all_eligible_creatures%'
     OR v_generic_definition NOT ILIKE '%v_seen_effect_targets%' THEN
    RAISE EXCEPTION 'AREA_SAVE_GENERIC_CAST_BATCH_GUARD_MISSING';
  END IF;
END;
$assert$;

SELECT 'AREA_SAVE_RPC_ACL_AND_BATCH_CONTRACT_OK' AS result;
