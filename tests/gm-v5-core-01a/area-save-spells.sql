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
  v_cover_function regprocedure := to_regprocedure('gm_scene.cover_between_actors_2014(uuid,uuid,text,text)');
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
  IF v_cover_function IS NULL THEN
    RAISE EXCEPTION 'AREA_SAVE_COVER_HELPER_MISSING';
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
  IF has_function_privilege('anon',v_cover_function,'EXECUTE') OR has_function_privilege('authenticated',v_cover_function,'EXECUTE') OR has_function_privilege('service_role',v_cover_function,'EXECUTE') THEN
    RAISE EXCEPTION 'AREA_SAVE_COVER_HELPER_ACL_INVALID';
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
     OR v_s02_definition NOT ILIKE '%S02_SPELL_AREA_NPC_SAVE_BONUS_REQUIRED%'
     OR v_s02_definition NOT ILIKE '%cover_between_actors_2014%'
     OR v_s02_definition NOT ILIKE '%cover_dex_save_bonus%' THEN
    RAISE EXCEPTION 'AREA_SAVE_S02_TYPED_TARGET_RECEIPT_CONTRACT_MISSING';
  END IF;
  IF v_owner_definition NOT ILIKE '%SECURITY DEFINER%'
     OR v_owner_definition NOT ILIKE '%spell_cast_applied_at%'
     OR v_owner_definition NOT ILIKE '%spell_cast_operation_id%'
     OR v_owner_definition NOT ILIKE '%spell_cast_apply_result%'
     OR v_owner_definition NOT ILIKE '%SPELL_AREA_SHARED_DAMAGE_RECEIPT_INVALID%'
     OR v_owner_definition NOT ILIKE '%SPELL_AREA_TARGET_SAVE_RECEIPT_INVALID%'
     OR v_owner_definition NOT ILIKE '%target_actor_ids%' THEN
    RAISE EXCEPTION 'AREA_SAVE_ATOMIC_OWNER_VALIDATION_MISSING';
  END IF;
  IF v_scene_helper_definition NOT ILIKE '%gm_scene.room_scenes%' OR v_scene_helper_definition NOT ILIKE '%scene_grid_distance_internal_2014%' OR v_scene_helper_definition NOT ILIKE '%movement_cell_open_2014%' OR v_scene_helper_definition NOT ILIKE '%line_of_sight_clear_2014%' OR v_scene_helper_definition NOT ILIKE '%S02_SCENE_AREA_ROSTER_NOT_EXACT%' OR v_scene_helper_definition NOT ILIKE '%S02_SCENE_AREA_LINE_OF_EFFECT_UNSUPPORTED%'
     OR v_scene_helper_definition NOT ILIKE '%cover_between_actors_2014%' THEN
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


-- Behavioural acceptance against the active encounter and authoritative scene tokens.
-- This runs after npc-roster, NPC initiative, combat-state and scene geometry migrations.
BEGIN;
DO $area_scene_geometry$
DECLARE
  v_room uuid:='16000000-0000-4000-8000-000000000001';
  v_gm_user uuid:='71000000-0000-4000-8000-000000000001';
  v_encounter uuid;
  v_pc_caster text;
  v_pc_near text;
  v_npc_wall text;
  v_npc_clear text;
  v_scene jsonb;
  v_result jsonb;
  v_actual text[];
  v_expected text[];
  v_injected_rejected boolean:=false;
  v_trigger_error text;
  v_scene_revision bigint;
  v_cover jsonb;
BEGIN
  SELECT encounter_id INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room AND status='active'
   ORDER BY created_at DESC LIMIT 1;
  IF v_encounter IS NULL THEN
    RAISE EXCEPTION 'AREA_SAVE_SCENE_ACTIVE_ENCOUNTER_MISSING';
  END IF;

  SELECT min(actor_id) FILTER (WHERE actor_type='player'),
         max(actor_id) FILTER (WHERE actor_type='player'),
         min(actor_id) FILTER (WHERE actor_type='npc'),
         max(actor_id) FILTER (WHERE actor_type='npc')
    INTO v_pc_caster,v_pc_near,v_npc_wall,v_npc_clear
    FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter;
  IF v_pc_caster IS NULL OR v_pc_near IS NULL OR v_npc_wall IS NULL OR v_npc_clear IS NULL
     OR v_pc_caster=v_pc_near OR v_npc_wall=v_npc_clear
     OR (SELECT count(*) FROM gm_combat.combatant_states
          WHERE room_id=v_room AND encounter_id=v_encounter
            AND actor_type IN ('player','npc'))<>4 THEN
    RAISE EXCEPTION 'AREA_SAVE_SCENE_FIXTURE_ROSTER_INVALID';
  END IF;

  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=coalesce(sheet_snapshot,'{}'::jsonb)||jsonb_build_object('size','Medium')
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_type='player';
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=coalesce(sheet_snapshot,'{}'::jsonb)
       ||jsonb_build_object('statBlock',
          coalesce(sheet_snapshot->'statBlock','{}'::jsonb)||jsonb_build_object('size','Medium'))
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_type='npc';

  v_scene:=jsonb_build_object(
    'schemaVersion',1,
    'generatorVersion','1.5.0',
    'type','han',
    'seed','AREA-SAVE-LOS-ACCEPTANCE',
    'width',40,
    'height',28,
    'settings',jsonb_build_object('grid',true,'labels',true,'vignette',true),
    'geometry',jsonb_build_object(
      'walls',jsonb_build_array(jsonb_build_array(3,0,3,6)),
      'coverSegments',jsonb_build_array(jsonb_build_object('x1',2,'y1',3.5,'x2',3,'y2',3.5,'level','half')),
      'movementTerrain',jsonb_build_object('blockedCells','[]'::jsonb,'difficultCells','[]'::jsonb),
      'bar',jsonb_build_object(),
      'fireplace',jsonb_build_object(),
      'oven',jsonb_build_object(),
      'stairs',jsonb_build_object(),
      'stools','[]'::jsonb,
      'barrels','[]'::jsonb,
      'tables','[]'::jsonb
    ),
    'entities',jsonb_build_array(
      jsonb_build_object('id','area-caster','kind','pc','name','Area Caster','x',2,'y',2,'actorId',v_pc_caster),
      jsonb_build_object('id','near-player','kind','pc','name','Near Player','x',1,'y',2,'actorId',v_pc_near),
      jsonb_build_object('id','wall-hidden-npc','kind','enemy','name','Wall Hidden','x',3,'y',2,'actorId',v_npc_wall),
      jsonb_build_object('id','visible-npc','kind','enemy','name','Visible NPC','x',2,'y',4,'actorId',v_npc_clear)
    ),
    'meta',jsonb_build_object('combatEncounterId',v_encounter::text,'nextId',5)
  );

  INSERT INTO gm_scene.room_scenes(room_id,revision,scene_json,scene_digest,updated_by)
  VALUES(v_room,9,v_scene,repeat('a',64),v_gm_user)
  ON CONFLICT(room_id) DO UPDATE
    SET revision=EXCLUDED.revision,scene_json=EXCLUDED.scene_json,
        scene_digest=EXCLUDED.scene_digest,updated_by=EXCLUDED.updated_by,updated_at=clock_timestamp();

  IF gm_scene.line_of_sight_clear_2014(v_scene,2,2,3,2) THEN
    RAISE EXCEPTION 'AREA_SAVE_WALL_DID_NOT_BLOCK_LINE_OF_EFFECT';
  END IF;
  IF NOT gm_scene.line_of_sight_clear_2014(v_scene,2,2,2,3) THEN
    RAISE EXCEPTION 'AREA_SAVE_CLEAR_LINE_OF_EFFECT_WAS_BLOCKED';
  END IF;
  v_cover:=gm_scene.cover_between_actors_2014(v_room,v_encounter,v_pc_caster,v_npc_clear);
  IF v_cover->>'status'<>'ok' OR v_cover->>'cover_level'<>'half'
     OR (v_cover->>'dex_save_bonus')::integer<>2 THEN
    RAISE EXCEPTION 'AREA_SAVE_HALF_COVER_DEX_BONUS_INVALID: %',v_cover;
  END IF;
  v_cover:=gm_scene.cover_between_actors_2014(v_room,v_encounter,v_pc_caster,v_pc_near);
  IF v_cover->>'status'<>'ok' OR v_cover->>'cover_level'<>'none'
     OR (v_cover->>'dex_save_bonus')::integer<>0 THEN
    RAISE EXCEPTION 'AREA_SAVE_COVER_UNRELATED_RAY_INVALID: %',v_cover;
  END IF;

  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(scene_json,'{geometry,coverSegments,0,level}',to_jsonb('three_quarters'::text),true),
         revision=revision+1,scene_digest=repeat('f',64)
   WHERE room_id=v_room;
  v_cover:=gm_scene.cover_between_actors_2014(v_room,v_encounter,v_pc_caster,v_npc_clear);
  IF v_cover->>'status'<>'ok' OR v_cover->>'cover_level'<>'three_quarters'
     OR (v_cover->>'dex_save_bonus')::integer<>5 THEN
    RAISE EXCEPTION 'AREA_SAVE_THREE_QUARTERS_COVER_DEX_BONUS_INVALID: %',v_cover;
  END IF;

  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(scene_json,'{geometry,coverSegments,0,level}',to_jsonb('total'::text),true),
         revision=revision+1,scene_digest=repeat('f',64)
   WHERE room_id=v_room;
  v_cover:=gm_scene.cover_between_actors_2014(v_room,v_encounter,v_pc_caster,v_npc_clear);
  IF v_cover->>'status'<>'ok' OR v_cover->>'cover_level'<>'total' THEN
    RAISE EXCEPTION 'AREA_SAVE_TOTAL_COVER_PROJECTION_INVALID: %',v_cover;
  END IF;
  v_result:=gm_s02.scene_self_area_target_ids_2014(v_room,v_encounter,v_pc_caster,2,true);
  IF v_result->>'status'<>'ready'
     OR EXISTS (
       SELECT 1 FROM jsonb_array_elements_text(v_result->'target_actor_ids') x(value)
        WHERE value=v_npc_clear
     ) THEN
    RAISE EXCEPTION 'AREA_SAVE_TOTAL_COVER_TARGET_NOT_EXCLUDED: %',v_result;
  END IF;

  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(scene_json,'{geometry,coverSegments,0,level}',to_jsonb('half'::text),true),
         revision=revision+1,scene_digest=repeat('f',64)
   WHERE room_id=v_room;

  v_result:=gm_s02.scene_self_area_target_ids_2014(
    v_room,v_encounter,v_pc_caster,2,true
  );
  IF v_result->>'status'<>'ready' THEN
    RAISE EXCEPTION 'AREA_SAVE_SCENE_TARGET_PROJECTION_FAILED: %',v_result;
  END IF;
  SELECT coalesce(array_agg(value ORDER BY value),ARRAY[]::text[])
    INTO v_actual FROM jsonb_array_elements_text(v_result->'target_actor_ids') x(value);
  SELECT ARRAY(SELECT value FROM unnest(ARRAY[v_pc_near,v_npc_clear]::text[]) x(value) ORDER BY value)
    INTO v_expected;
  IF v_actual IS DISTINCT FROM v_expected
     OR v_actual @> ARRAY[v_npc_wall]::text[]
     OR v_actual @> ARRAY[v_pc_caster]::text[] THEN
    RAISE EXCEPTION 'AREA_SAVE_TARGET_SET_DID_NOT_RESPECT_WALL_OR_CASTER_EXCLUSION: actual=% expected=% result=%',
      v_actual,v_expected,v_result;
  END IF;

  -- A blocked movement cell makes the candidate token invalid for the target set.
  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(scene_json,'{geometry,movementTerrain,blockedCells}',
       jsonb_build_array(jsonb_build_object('x',1,'y',2)),true),
         revision=revision+1,scene_digest=repeat('b',64)
   WHERE room_id=v_room;
  v_result:=gm_s02.scene_self_area_target_ids_2014(v_room,v_encounter,v_pc_caster,2,true);
  IF v_result->>'status'<>'rejected'
     OR v_result->>'error_code'<>'S02_SCENE_AREA_TARGET_TOKEN_BLOCKED' THEN
    RAISE EXCEPTION 'AREA_SAVE_BLOCKED_TARGET_TOKEN_NOT_REJECTED: %',v_result;
  END IF;

  -- The scene write trigger rejects a token not bound to the active encounter.
  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(scene_json,'{geometry,movementTerrain,blockedCells}','[]'::jsonb,true),
         revision=revision+1,scene_digest=repeat('c',64)
   WHERE room_id=v_room;
  SELECT revision INTO v_scene_revision FROM gm_scene.room_scenes WHERE room_id=v_room;
  BEGIN
    UPDATE gm_scene.room_scenes
       SET scene_json=jsonb_set(scene_json,'{entities}',
         (scene_json->'entities')||jsonb_build_array(
           jsonb_build_object('id','spoof-token','kind','enemy','name','Spoof','x',15,'y',15,'actorId','npc:spoofed')
         ),true),
           revision=revision+1,scene_digest=repeat('d',64)
     WHERE room_id=v_room;
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_trigger_error = MESSAGE_TEXT;
    v_injected_rejected:=v_trigger_error='S02_SCENE_ACTOR_BINDING_COMBATANT_NOT_FOUND_OR_KIND_MISMATCH';
  END;
  IF NOT v_injected_rejected THEN
    RAISE EXCEPTION 'AREA_SAVE_INJECTED_SCENE_TOKEN_NOT_REJECTED_BY_WRITE_GUARD: %',v_trigger_error;
  END IF;
  IF (SELECT revision FROM gm_scene.room_scenes WHERE room_id=v_room) IS DISTINCT FROM v_scene_revision
     OR EXISTS (
       SELECT 1 FROM gm_scene.room_scenes s,
         jsonb_array_elements(s.scene_json->'entities') e(value)
        WHERE s.room_id=v_room AND e.value->>'actorId'='npc:spoofed'
     ) THEN
    RAISE EXCEPTION 'AREA_SAVE_INVALID_SCENE_TOKEN_WRITE_WAS_NOT_ROLLED_BACK';
  END IF;

  -- A map family without tested LOS geometry never falls back to clear sight.
  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(scene_json,'{type}',to_jsonb('kale'::text),true),
         revision=revision+1,scene_digest=repeat('e',64)
   WHERE room_id=v_room;
  v_result:=gm_s02.scene_self_area_target_ids_2014(v_room,v_encounter,v_pc_caster,2,true);
  IF v_result->>'status'<>'unsupported'
     OR v_result->>'error_code'<>'S02_SCENE_AREA_LINE_OF_EFFECT_UNSUPPORTED' THEN
    RAISE EXCEPTION 'AREA_SAVE_UNSUPPORTED_SCENE_DID_NOT_FAIL_CLOSED: %',v_result;
  END IF;

  -- Restore a supported family and exercise the server cone selector against the live fixture tokens.
  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(scene_json,'{type}',to_jsonb('han'::text),true),
         revision=revision+1,scene_digest=repeat('f',64)
   WHERE room_id=v_room;
  v_result:=gm_s02.scene_self_cone_target_ids_2014(v_room,v_encounter,v_pc_caster,2,'south');
  IF v_result->>'status'<>'ready'
     OR v_result->>'area_shape'<>'cone'
     OR v_result->>'area_direction'<>'south'
     OR v_result->>'cone_grid_policy'<>'occupied_5ft_cell_intersects_2014_cone_template'
     OR coalesce(v_result->>'scene_revision','') !~ '^[1-9][0-9]*$'
     OR jsonb_typeof(v_result->'target_actor_ids') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'AREA_CONE_SCENE_TARGET_SELECTOR_NOT_READY: %',v_result;
  END IF;
  IF (v_result->'target_actor_ids') ? v_pc_caster THEN
    RAISE EXCEPTION 'AREA_CONE_CASTER_ORIGIN_SHOULD_BE_EXCLUDED';
  END IF;
  IF NOT ((v_result->'target_actor_ids') ? v_npc_clear)
     OR (v_result->'target_actor_ids') ? v_npc_wall
     OR (v_result->'target_actor_ids') ? v_pc_near THEN
    RAISE EXCEPTION 'AREA_CONE_SCENE_TARGETS_DID_NOT_RESPECT_DIRECTION_OR_WALL: %',v_result;
  END IF;

  RAISE NOTICE 'PASS: cone selector includes the unobstructed creature in its direction and excludes the caster, off-axis creature and wall-hidden creature.';
END;
$area_scene_geometry$;
ROLLBACK;

-- The direction is supplied by the cast command; no token-facing fallback is permitted.
DO $cone_area_geometry$
DECLARE
  v_cell regprocedure := to_regprocedure(
    'gm_s02.cone_cell_intersects_2014(double precision,double precision,integer,integer,integer,text)'
  );
  v_selector regprocedure := to_regprocedure(
    'gm_s02.scene_self_cone_target_ids_2014(uuid,uuid,text,integer,text)'
  );
  v_selector_definition text;
BEGIN
  IF v_cell IS NULL OR v_selector IS NULL THEN
    RAISE EXCEPTION 'AREA_CONE_GEOMETRY_HELPER_MISSING';
  END IF;

  IF has_function_privilege('anon',v_cell,'EXECUTE')
     OR has_function_privilege('authenticated',v_cell,'EXECUTE')
     OR has_function_privilege('service_role',v_cell,'EXECUTE') THEN
    RAISE EXCEPTION 'AREA_CONE_CELL_HELPER_ACL_INVALID';
  END IF;
  IF has_function_privilege('anon',v_selector,'EXECUTE')
     OR has_function_privilege('authenticated',v_selector,'EXECUTE')
     OR has_function_privilege('service_role',v_selector,'EXECUTE') THEN
    RAISE EXCEPTION 'AREA_CONE_TARGET_HELPER_ACL_INVALID';
  END IF;

  SELECT pg_get_functiondef(v_selector) INTO v_selector_definition;
  IF v_selector_definition NOT ILIKE '%SECURITY DEFINER%'
     OR v_selector_definition NOT ILIKE '%scene_self_area_target_ids_2014%'
     OR v_selector_definition NOT ILIKE '%cone_cell_intersects_2014%'
     OR v_selector_definition NOT ILIKE '%server_scene_authoritative%' THEN
    RAISE EXCEPTION 'AREA_CONE_TARGET_HELPER_CONTRACT_MISSING';
  END IF;

  -- 2014 cone width grows with forward distance: half-width is d/2.
  IF NOT gm_s02.cone_cell_intersects_2014(0.5,0.5,3,1,3,'east') THEN
    RAISE EXCEPTION 'AREA_CONE_EAST_INTERIOR_CELL_MISSED';
  END IF;
  IF gm_s02.cone_cell_intersects_2014(0.5,0.5,3,2,3,'east') THEN
    RAISE EXCEPTION 'AREA_CONE_EAST_OUTSIDE_CELL_INCLUDED';
  END IF;
  IF gm_s02.cone_cell_intersects_2014(0.5,0.5,4,0,3,'east') THEN
    RAISE EXCEPTION 'AREA_CONE_MAX_LENGTH_NOT_ENFORCED';
  END IF;
  IF NOT gm_s02.cone_cell_intersects_2014(0.5,0.5,0,-3,3,'north') THEN
    RAISE EXCEPTION 'AREA_CONE_NORTH_INTERIOR_CELL_MISSED';
  END IF;
  IF NOT gm_s02.cone_cell_intersects_2014(0.5,0.5,2,-2,3,'north_east') THEN
    RAISE EXCEPTION 'AREA_CONE_DIAGONAL_INTERIOR_CELL_MISSED';
  END IF;
  IF NOT gm_s02.cone_cell_intersects_2014(0.5,0.5,2,1,3,'south_east') THEN
    RAISE EXCEPTION 'AREA_CONE_SOUTH_EAST_INTERIOR_CELL_MISSED';
  END IF;
  IF NOT gm_s02.cone_cell_intersects_2014(0.5,0.5,0,3,3,'south') THEN
    RAISE EXCEPTION 'AREA_CONE_SOUTH_INTERIOR_CELL_MISSED';
  END IF;
  IF NOT gm_s02.cone_cell_intersects_2014(0.5,0.5,-2,1,3,'south_west') THEN
    RAISE EXCEPTION 'AREA_CONE_SOUTH_WEST_INTERIOR_CELL_MISSED';
  END IF;
  IF NOT gm_s02.cone_cell_intersects_2014(0.5,0.5,-3,0,3,'west') THEN
    RAISE EXCEPTION 'AREA_CONE_WEST_INTERIOR_CELL_MISSED';
  END IF;
  IF NOT gm_s02.cone_cell_intersects_2014(0.5,0.5,-2,-2,3,'north_west') THEN
    RAISE EXCEPTION 'AREA_CONE_NORTH_WEST_INTERIOR_CELL_MISSED';
  END IF;
  IF gm_s02.cone_cell_intersects_2014(0.5,0.5,1,1,3,'north_east') THEN
    RAISE EXCEPTION 'AREA_CONE_DIAGONAL_SIDE_CELL_INCLUDED';
  END IF;
  IF NOT gm_s02.cone_cell_intersects_2014(0.5,0.5,0,0,3,'east') THEN
    RAISE EXCEPTION 'AREA_CONE_ORIGIN_CELL_OVERLAP_MISSED';
  END IF;

  BEGIN
    PERFORM gm_s02.cone_cell_intersects_2014(0.5,0.5,1,0,3,'up');
    RAISE EXCEPTION 'AREA_CONE_INVALID_DIRECTION_ACCEPTED';
  EXCEPTION WHEN SQLSTATE '22023' THEN
    NULL;
  END;

  RAISE NOTICE 'PASS: 2014 cone direction, expanding width, maximum length, origin exclusion and private helper ACLs.';
END;
$cone_area_geometry$;


     OR jsonb_typeof(v_result->'target_actor_ids') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'AREA_CONE_SCENE_TARGET_SELECTOR_NOT_READY: %',v_result;
  END IF;
  IF (v_result->'target_actor_ids') ? v_pc_caster THEN
    RAISE EXCEPTION 'AREA_CONE_CASTER_ORIGIN_SHOULD_BE_EXCLUDED';
  END IF;
  IF NOT ((v_result->'target_actor_ids') ? v_npc_clear)
     OR (v_result->'target_actor_ids') ? v_npc_wall
     OR (v_result->'target_actor_ids') ? v_pc_near THEN
    RAISE EXCEPTION 'AREA_CONE_SCENE_TARGETS_DID_NOT_RESPECT_DIRECTION_OR_WALL: %',v_result;
  END IF;

  RAISE NOTICE 'PASS: area targets derive from the active roster; wall, total-cover and blocked-cell tokens are excluded; half/three-quarter cover give +2/+5 Dexterity save bonuses; roster injection and unsupported scene families fail closed.';
END;
$area_scene_geometry$;
ROLLBACK;

-- The direction is supplied by the cast command; no token-facing fallback is permitted.
DO $cone_area_geometry$
DECLARE
  v_cell regprocedure := to_regprocedure(
    'gm_s02.cone_cell_intersects_2014(double precision,double precision,integer,integer,integer,text)'
  );
  v_selector regprocedure := to_regprocedure(
    'gm_s02.scene_self_cone_target_ids_2014(uuid,uuid,text,integer,text)'
  );
  v_selector_definition text;
BEGIN
  IF v_cell IS NULL OR v_selector IS NULL THEN
    RAISE EXCEPTION 'AREA_CONE_GEOMETRY_HELPER_MISSING';
  END IF;

  IF has_function_privilege('anon',v_cell,'EXECUTE')
     OR has_function_privilege('authenticated',v_cell,'EXECUTE')
     OR has_function_privilege('service_role',v_cell,'EXECUTE') THEN
    RAISE EXCEPTION 'AREA_CONE_CELL_HELPER_ACL_INVALID';
  END IF;
  IF has_function_privilege('anon',v_selector,'EXECUTE')
     OR has_function_privilege('authenticated',v_selector,'EXECUTE')
     OR has_function_privilege('service_role',v_selector,'EXECUTE') THEN
    RAISE EXCEPTION 'AREA_CONE_TARGET_HELPER_ACL_INVALID';
  END IF;

  SELECT pg_get_functiondef(v_selector) INTO v_selector_definition;
  IF v_selector_definition NOT ILIKE '%SECURITY DEFINER%'
     OR v_selector_definition NOT ILIKE '%scene_self_area_target_ids_2014%'
     OR v_selector_definition NOT ILIKE '%cone_cell_intersects_2014%'
     OR v_selector_definition NOT ILIKE '%server_scene_authoritative%' THEN
    RAISE EXCEPTION 'AREA_CONE_TARGET_HELPER_CONTRACT_MISSING';
  END IF;

  -- 2014 cone width grows with forward distance: half-width is d/2.
  IF NOT gm_s02.cone_cell_intersects_2014(0.5,0.5,3,1,3,'east') THEN
    RAISE EXCEPTION 'AREA_CONE_EAST_INTERIOR_CELL_MISSED';
  END IF;
  IF gm_s02.cone_cell_intersects_2014(0.5,0.5,3,2,3,'east') THEN
    RAISE EXCEPTION 'AREA_CONE_EAST_OUTSIDE_CELL_INCLUDED';
  END IF;
  IF gm_s02.cone_cell_intersects_2014(0.5,0.5,4,0,3,'east') THEN
    RAISE EXCEPTION 'AREA_CONE_MAX_LENGTH_NOT_ENFORCED';
  END IF;
  IF NOT gm_s02.cone_cell_intersects_2014(0.5,0.5,0,-3,3,'north') THEN
    RAISE EXCEPTION 'AREA_CONE_NORTH_INTERIOR_CELL_MISSED';
  END IF;
  IF NOT gm_s02.cone_cell_intersects_2014(0.5,0.5,2,-2,3,'north_east') THEN
    RAISE EXCEPTION 'AREA_CONE_DIAGONAL_INTERIOR_CELL_MISSED';
  END IF;
  IF gm_s02.cone_cell_intersects_2014(0.5,0.5,1,0,3,'north_east') THEN
    RAISE EXCEPTION 'AREA_CONE_DIAGONAL_SIDE_CELL_INCLUDED';
  END IF;
  IF gm_s02.cone_cell_intersects_2014(0.5,0.5,0,0,3,'east') THEN
    RAISE EXCEPTION 'AREA_CONE_ORIGIN_CELL_INCLUDED';
  END IF;

  BEGIN
    PERFORM gm_s02.cone_cell_intersects_2014(0.5,0.5,1,0,3,'up');
    RAISE EXCEPTION 'AREA_CONE_INVALID_DIRECTION_ACCEPTED';
  EXCEPTION WHEN SQLSTATE '22023' THEN
    NULL;
  END;

  RAISE NOTICE 'PASS: 2014 cone direction, expanding width, maximum length, origin exclusion and private helper ACLs.';
END;
$cone_area_geometry$;


     OR jsonb_typeof(v_result->'target_actor_ids') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'AREA_CONE_SCENE_TARGET_SELECTOR_NOT_READY: %',v_result;
  END IF;
  IF (v_result->'target_actor_ids') ? v_pc_caster THEN
    RAISE EXCEPTION 'AREA_CONE_CASTER_ORIGIN_SHOULD_BE_EXCLUDED';
  END IF;
  IF NOT ((v_result->'target_actor_ids') ? v_npc_clear)
     OR (v_result->'target_actor_ids') ? v_npc_wall
     OR (v_result->'target_actor_ids') ? v_pc_near THEN
    RAISE EXCEPTION 'AREA_CONE_SCENE_TARGETS_DID_NOT_RESPECT_DIRECTION_OR_WALL: %',v_result;
  END IF;

  RAISE NOTICE 'PASS: cone selector includes the unobstructed creature in its direction and excludes the caster, off-axis creature and wall-hidden creature.';
END;
$area_scene_geometry$;
ROLLBACK;

-- The direction is supplied by the cast command; no token-facing fallback is permitted.
DO $cone_area_geometry$
DECLARE
  v_cell regprocedure := to_regprocedure(
    'gm_s02.cone_cell_intersects_2014(double precision,double precision,integer,integer,integer,text)'
  );
  v_selector regprocedure := to_regprocedure(
    'gm_s02.scene_self_cone_target_ids_2014(uuid,uuid,text,integer,text)'
  );
  v_selector_definition text;
BEGIN
  IF v_cell IS NULL OR v_selector IS NULL THEN
    RAISE EXCEPTION 'AREA_CONE_GEOMETRY_HELPER_MISSING';
  END IF;

  IF has_function_privilege('anon',v_cell,'EXECUTE')
     OR has_function_privilege('authenticated',v_cell,'EXECUTE')
     OR has_function_privilege('service_role',v_cell,'EXECUTE') THEN
    RAISE EXCEPTION 'AREA_CONE_CELL_HELPER_ACL_INVALID';
  END IF;
  IF has_function_privilege('anon',v_selector,'EXECUTE')
     OR has_function_privilege('authenticated',v_selector,'EXECUTE')
     OR has_function_privilege('service_role',v_selector,'EXECUTE') THEN
    RAISE EXCEPTION 'AREA_CONE_TARGET_HELPER_ACL_INVALID';
  END IF;

  SELECT pg_get_functiondef(v_selector) INTO v_selector_definition;
  IF v_selector_definition NOT ILIKE '%SECURITY DEFINER%'
     OR v_selector_definition NOT ILIKE '%scene_self_area_target_ids_2014%'
     OR v_selector_definition NOT ILIKE '%cone_cell_intersects_2014%'
     OR v_selector_definition NOT ILIKE '%server_scene_authoritative%' THEN
    RAISE EXCEPTION 'AREA_CONE_TARGET_HELPER_CONTRACT_MISSING';
  END IF;

  -- 2014 cone width grows with forward distance: half-width is d/2.
  IF NOT gm_s02.cone_cell_intersects_2014(0.5,0.5,3,1,3,'east') THEN
    RAISE EXCEPTION 'AREA_CONE_EAST_INTERIOR_CELL_MISSED';
  END IF;
  IF gm_s02.cone_cell_intersects_2014(0.5,0.5,3,2,3,'east') THEN
    RAISE EXCEPTION 'AREA_CONE_EAST_OUTSIDE_CELL_INCLUDED';
  END IF;
  IF gm_s02.cone_cell_intersects_2014(0.5,0.5,4,0,3,'east') THEN
    RAISE EXCEPTION 'AREA_CONE_MAX_LENGTH_NOT_ENFORCED';
  END IF;
  IF NOT gm_s02.cone_cell_intersects_2014(0.5,0.5,0,-3,3,'north') THEN
    RAISE EXCEPTION 'AREA_CONE_NORTH_INTERIOR_CELL_MISSED';
  END IF;
  IF NOT gm_s02.cone_cell_intersects_2014(0.5,0.5,2,-2,3,'north_east') THEN
    RAISE EXCEPTION 'AREA_CONE_DIAGONAL_INTERIOR_CELL_MISSED';
  END IF;
  IF NOT gm_s02.cone_cell_intersects_2014(0.5,0.5,2,1,3,'south_east') THEN
    RAISE EXCEPTION 'AREA_CONE_SOUTH_EAST_INTERIOR_CELL_MISSED';
  END IF;
  IF NOT gm_s02.cone_cell_intersects_2014(0.5,0.5,0,3,3,'south') THEN
    RAISE EXCEPTION 'AREA_CONE_SOUTH_INTERIOR_CELL_MISSED';
  END IF;
  IF NOT gm_s02.cone_cell_intersects_2014(0.5,0.5,-2,1,3,'south_west') THEN
    RAISE EXCEPTION 'AREA_CONE_SOUTH_WEST_INTERIOR_CELL_MISSED';
  END IF;
  IF NOT gm_s02.cone_cell_intersects_2014(0.5,0.5,-3,0,3,'west') THEN
    RAISE EXCEPTION 'AREA_CONE_WEST_INTERIOR_CELL_MISSED';
  END IF;
  IF NOT gm_s02.cone_cell_intersects_2014(0.5,0.5,-2,-2,3,'north_west') THEN
    RAISE EXCEPTION 'AREA_CONE_NORTH_WEST_INTERIOR_CELL_MISSED';
  END IF;
  IF gm_s02.cone_cell_intersects_2014(0.5,0.5,1,1,3,'north_east') THEN
    RAISE EXCEPTION 'AREA_CONE_DIAGONAL_SIDE_CELL_INCLUDED';
  END IF;
  IF NOT gm_s02.cone_cell_intersects_2014(0.5,0.5,0,0,3,'east') THEN
    RAISE EXCEPTION 'AREA_CONE_ORIGIN_CELL_OVERLAP_MISSED';
  END IF;

  BEGIN
    PERFORM gm_s02.cone_cell_intersects_2014(0.5,0.5,1,0,3,'up');
    RAISE EXCEPTION 'AREA_CONE_INVALID_DIRECTION_ACCEPTED';
  EXCEPTION WHEN SQLSTATE '22023' THEN
    NULL;
  END;

  RAISE NOTICE 'PASS: 2014 cone direction, expanding width, maximum length, origin exclusion and private helper ACLs.';
END;
$cone_area_geometry$;


     OR jsonb_typeof(v_result->'target_actor_ids') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'AREA_CONE_SCENE_TARGET_SELECTOR_NOT_READY: %',v_result;
  END IF;
  IF (v_result->'target_actor_ids') ? v_pc_caster THEN
    RAISE EXCEPTION 'AREA_CONE_CASTER_ORIGIN_SHOULD_BE_EXCLUDED';
  END IF;
  IF NOT ((v_result->'target_actor_ids') ? v_npc_clear)
     OR (v_result->'target_actor_ids') ? v_npc_wall
     OR (v_result->'target_actor_ids') ? v_pc_near THEN
    RAISE EXCEPTION 'AREA_CONE_SCENE_TARGETS_DID_NOT_RESPECT_DIRECTION_OR_WALL: %',v_result;
  END IF;

  RAISE NOTICE 'PASS: area targets derive from the active roster; wall, total-cover and blocked-cell tokens are excluded; half/three-quarter cover give +2/+5 Dexterity save bonuses; roster injection and unsupported scene families fail closed.';
END;
$area_scene_geometry$;
ROLLBACK;

-- The direction is supplied by the cast command; no token-facing fallback is permitted.
DO $cone_area_geometry$
DECLARE
  v_cell regprocedure := to_regprocedure(
    'gm_s02.cone_cell_intersects_2014(double precision,double precision,integer,integer,integer,text)'
  );
  v_selector regprocedure := to_regprocedure(
    'gm_s02.scene_self_cone_target_ids_2014(uuid,uuid,text,integer,text)'
  );
  v_selector_definition text;
BEGIN
  IF v_cell IS NULL OR v_selector IS NULL THEN
    RAISE EXCEPTION 'AREA_CONE_GEOMETRY_HELPER_MISSING';
  END IF;

  IF has_function_privilege('anon',v_cell,'EXECUTE')
     OR has_function_privilege('authenticated',v_cell,'EXECUTE')
     OR has_function_privilege('service_role',v_cell,'EXECUTE') THEN
    RAISE EXCEPTION 'AREA_CONE_CELL_HELPER_ACL_INVALID';
  END IF;
  IF has_function_privilege('anon',v_selector,'EXECUTE')
     OR has_function_privilege('authenticated',v_selector,'EXECUTE')
     OR has_function_privilege('service_role',v_selector,'EXECUTE') THEN
    RAISE EXCEPTION 'AREA_CONE_TARGET_HELPER_ACL_INVALID';
  END IF;

  SELECT pg_get_functiondef(v_selector) INTO v_selector_definition;
  IF v_selector_definition NOT ILIKE '%SECURITY DEFINER%'
     OR v_selector_definition NOT ILIKE '%scene_self_area_target_ids_2014%'
     OR v_selector_definition NOT ILIKE '%cone_cell_intersects_2014%'
     OR v_selector_definition NOT ILIKE '%server_scene_authoritative%' THEN
    RAISE EXCEPTION 'AREA_CONE_TARGET_HELPER_CONTRACT_MISSING';
  END IF;

  -- 2014 cone width grows with forward distance: half-width is d/2.
  IF NOT gm_s02.cone_cell_intersects_2014(0.5,0.5,3,1,3,'east') THEN
    RAISE EXCEPTION 'AREA_CONE_EAST_INTERIOR_CELL_MISSED';
  END IF;
  IF gm_s02.cone_cell_intersects_2014(0.5,0.5,3,2,3,'east') THEN
    RAISE EXCEPTION 'AREA_CONE_EAST_OUTSIDE_CELL_INCLUDED';
  END IF;
  IF gm_s02.cone_cell_intersects_2014(0.5,0.5,4,0,3,'east') THEN
    RAISE EXCEPTION 'AREA_CONE_MAX_LENGTH_NOT_ENFORCED';
  END IF;
  IF NOT gm_s02.cone_cell_intersects_2014(0.5,0.5,0,-3,3,'north') THEN
    RAISE EXCEPTION 'AREA_CONE_NORTH_INTERIOR_CELL_MISSED';
  END IF;
  IF NOT gm_s02.cone_cell_intersects_2014(0.5,0.5,2,-2,3,'north_east') THEN
    RAISE EXCEPTION 'AREA_CONE_DIAGONAL_INTERIOR_CELL_MISSED';
  END IF;
  IF gm_s02.cone_cell_intersects_2014(0.5,0.5,1,0,3,'north_east') THEN
    RAISE EXCEPTION 'AREA_CONE_DIAGONAL_SIDE_CELL_INCLUDED';
  END IF;
  IF gm_s02.cone_cell_intersects_2014(0.5,0.5,0,0,3,'east') THEN
    RAISE EXCEPTION 'AREA_CONE_ORIGIN_CELL_INCLUDED';
  END IF;

  BEGIN
    PERFORM gm_s02.cone_cell_intersects_2014(0.5,0.5,1,0,3,'up');
    RAISE EXCEPTION 'AREA_CONE_INVALID_DIRECTION_ACCEPTED';
  EXCEPTION WHEN SQLSTATE '22023' THEN
    NULL;
  END;

  RAISE NOTICE 'PASS: 2014 cone direction, expanding width, maximum length, origin exclusion and private helper ACLs.';
END;
$cone_area_geometry$;

