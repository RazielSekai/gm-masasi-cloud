-- Private 2014 scene grid-distance helper must be installed for server-side projections.
DO $scene_grid_internal$
DECLARE
  v_fn regprocedure := to_regprocedure(
    'gm_s02.scene_grid_distance_internal_2014(uuid,uuid,text,text)'
  );
  v_def text;
BEGIN
  IF v_fn IS NULL THEN
    RAISE EXCEPTION 'S02_SCENE_GRID_DISTANCE_INTERNAL_MISSING';
  END IF;
  IF has_function_privilege('anon',v_fn,'EXECUTE')
     OR has_function_privilege('authenticated',v_fn,'EXECUTE')
     OR has_function_privilege('service_role',v_fn,'EXECUTE') THEN
    RAISE EXCEPTION 'S02_SCENE_GRID_DISTANCE_INTERNAL_ACL_INVALID';
  END IF;
  SELECT pg_get_functiondef(v_fn) INTO v_def;
  IF v_def NOT ILIKE '%scene_grid_footprint_cells_2014%'
     OR v_def NOT ILIKE '%closest_occupied_square_direct_grid%'
     OR v_def NOT ILIKE '%scene_revision%'
     OR v_def NOT ILIKE '%combatant_token_kind_mismatch%' THEN
    RAISE EXCEPTION 'S02_SCENE_GRID_DISTANCE_INTERNAL_CONTRACT_INVALID';
  END IF;
END;
$scene_grid_internal$;
SELECT 'S02_SCENE_GRID_DISTANCE_INTERNAL_PRIVATE_CONTRACT_OK' AS result;
