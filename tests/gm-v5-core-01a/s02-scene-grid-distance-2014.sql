-- D&D 5e 2014 grid-distance acceptance for bound V5 scene combatants.
-- Run after scene storage, combatant binding, and read-privacy migrations.
BEGIN;

DO $scene_grid_distance$
DECLARE
  v_room uuid := '16000000-0000-4000-8000-000000000001';
  v_pc_one uuid := '16400000-0000-4000-8000-000000000001';
  v_pc_two uuid := '16400000-0000-4000-8000-000000000002';
  v_gm_user uuid := '71000000-0000-4000-8000-000000000001';
  v_player_user uuid := '71000000-0000-4000-8000-000000000002';
  v_encounter gm_combat.encounters%ROWTYPE;
  v_npc_one text;
  v_npc_two text;
  v_scene jsonb;
  v_saved jsonb;
  v_result jsonb;
BEGIN
  IF to_regprocedure('public.s02_scene_grid_distance_v1(text,text,text,text,text)') IS NULL
     OR to_regprocedure('gm_s02.scene_grid_footprint_cells_2014(text,jsonb)') IS NULL THEN
    RAISE EXCEPTION 'S02_SCENE_GRID_DISTANCE_SURFACE_MISSING';
  END IF;

  INSERT INTO auth.users(id) VALUES(v_gm_user),(v_player_user) ON CONFLICT(id) DO NOTHING;
  INSERT INTO gm_s02.bindings(room_id,member_id,user_id)
  VALUES(v_room,v_pc_one,v_gm_user),(v_room,v_pc_two,v_player_user)
  ON CONFLICT(member_id) DO UPDATE SET
    room_id=EXCLUDED.room_id,user_id=EXCLUDED.user_id;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room AND status='active';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'S02_SCENE_GRID_ACTIVE_ENCOUNTER_MISSING';
  END IF;

  SELECT min(actor_id) FILTER (WHERE actor_type='npc'),
         max(actor_id) FILTER (WHERE actor_type='npc')
    INTO v_npc_one,v_npc_two
    FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  IF v_npc_one IS NULL OR v_npc_two IS NULL OR v_npc_one=v_npc_two THEN
    RAISE EXCEPTION 'S02_SCENE_GRID_NPC_FIXTURE_INVALID: %, %',v_npc_one,v_npc_two;
  END IF;

  -- Size-category parsing is explicit. Tiny uses sub-square space and is
  -- intentionally unsupported by this first whole-square grid metric.
  IF gm_s02.scene_grid_footprint_cells_2014('player',jsonb_build_object('size','Orta'))<>1
     OR gm_s02.scene_grid_footprint_cells_2014('player',jsonb_build_object('size','Small'))<>1
     OR gm_s02.scene_grid_footprint_cells_2014('npc',jsonb_build_object('statBlock',jsonb_build_object('size','Large')))<>2
     OR gm_s02.scene_grid_footprint_cells_2014('npc',jsonb_build_object('statBlock',jsonb_build_object('size','Huge')))<>3
     OR gm_s02.scene_grid_footprint_cells_2014('npc',jsonb_build_object('statBlock',jsonb_build_object('size','Gargantuan')))<>4
     OR gm_s02.scene_grid_footprint_cells_2014('npc',jsonb_build_object('statBlock',jsonb_build_object('size','Tiny'))) IS NOT NULL THEN
    RAISE EXCEPTION 'S02_SCENE_GRID_2014_SIZE_CATEGORY_MAPPING_INVALID';
  END IF;

  -- Deterministic fixture sizes live in the authoritative combatant snapshots.
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=jsonb_set(sheet_snapshot,'{size}',to_jsonb('Medium'::text),true)
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND actor_id IN (v_pc_one::text,v_pc_two::text);
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=jsonb_set(
       sheet_snapshot,'{statBlock}',
       coalesce(sheet_snapshot->'statBlock','{}'::jsonb)||jsonb_build_object('size','Large'),true
     )
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_npc_one;
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=jsonb_set(
       sheet_snapshot,'{statBlock}',
       coalesce(sheet_snapshot->'statBlock','{}'::jsonb)||jsonb_build_object('size','Huge'),true
     )
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_npc_two;

  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub',v_gm_user::text,true);

  v_scene:=jsonb_build_object(
    'schemaVersion',1,
    'generatorVersion','1.0.0',
    'type','han',
    'seed','SCENE-GRID-DISTANCE-2014',
    'width',40,
    'height',28,
    'settings',jsonb_build_object('grid',true,'labels',true,'vignette',true),
    'geometry',jsonb_build_object(
      'building',jsonb_build_object(),
      'hall',jsonb_build_object(),
      'kitchen',jsonb_build_object(),
      'store',jsonb_build_object(),
      'walls','[]'::jsonb,
      'doors','[]'::jsonb,
      'windows','[]'::jsonb,
      'bar',jsonb_build_object(),
      'stools','[]'::jsonb,
      'fireplace',jsonb_build_object(),
      'oven',jsonb_build_object(),
      'tables','[]'::jsonb,
      'rugs','[]'::jsonb,
      'stairs','[]'::jsonb,
      'barrels','[]'::jsonb
    ),
    'entities',jsonb_build_array(
      jsonb_build_object('id','e-1','kind','pc','name','Raziel','x',5,'y',7,'actorId',v_pc_one::text),
      jsonb_build_object('id','e-2','kind','pc','name','Nero','x',10,'y',10,'actorId',v_pc_two::text),
      jsonb_build_object('id','e-3','kind','enemy','name','Büyük düşman','x',6,'y',5,'actorId',v_npc_one),
      jsonb_build_object('id','e-4','kind','enemy','name','Devasa düşman','x',7,'y',7,'actorId',v_npc_two)
    ),
    'meta',jsonb_build_object('nextId',5,'combatEncounterId',v_encounter.encounter_id::text)
  );

  v_saved:=public.s02_scene_save_v1(
    'GME2E16','fixture-invite-16','fixture-gm-16',
    '75100000-0000-4000-8000-000000000001',0,v_scene
  );
  IF v_saved->>'status'<>'saved' OR (v_saved->>'revision')::integer<>1 THEN
    RAISE EXCEPTION 'S02_SCENE_GRID_SCENE_SAVE_FAILED: %',v_saved;
  END IF;

  -- Two 1x1 spaces: dx=5 cells, dy=3 cells -> shortest open-grid range 25 ft.
  v_result:=public.s02_scene_grid_distance_v1(
    'GME2E16','fixture-invite-16','fixture-gm-16',v_pc_one::text,v_pc_two::text
  );
  IF v_result->>'status'<>'ok'
     OR (v_result->>'distance_cells')::integer<>5
     OR (v_result->>'distance_feet')::integer<>25
     OR v_result->>'grid_feet_per_square'<>'5'
     OR v_result->>'obstacles_checked'<>'false' THEN
    RAISE EXCEPTION 'S02_SCENE_GRID_MEDIUM_DISTANCE_INVALID: %',v_result;
  END IF;

  -- A 2x2 Large creature touches the Medium creature diagonally by its
  -- occupied footprint; nearest-square distance is still one square (5 ft).
  v_result:=public.s02_scene_grid_distance_v1(
    'GME2E16','fixture-invite-16','fixture-gm-16',v_npc_one,v_pc_one::text
  );
  IF v_result->>'status'<>'ok'
     OR (v_result->>'from_position'->>'size_cells')::integer<>2
     OR (v_result->>'distance_cells')::integer<>1
     OR (v_result->>'distance_feet')::integer<>5 THEN
    RAISE EXCEPTION 'S02_SCENE_GRID_LARGE_FOOTPRINT_DISTANCE_INVALID: %',v_result;
  END IF;

  -- A 3x3 Huge creature's nearest occupied square is adjacent to the second PC.
  v_result:=public.s02_scene_grid_distance_v1(
    'GME2E16','fixture-invite-16','fixture-gm-16',v_npc_two,v_pc_two::text
  );
  IF v_result->>'status'<>'ok'
     OR (v_result->'from_position'->>'size_cells')::integer<>3
     OR (v_result->>'distance_cells')::integer<>1
     OR (v_result->>'distance_feet')::integer<>5 THEN
    RAISE EXCEPTION 'S02_SCENE_GRID_HUGE_FOOTPRINT_DISTANCE_INVALID: %',v_result;
  END IF;

  -- Unknown sizes fail closed instead of silently assuming Medium.
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=jsonb_set(sheet_snapshot,'{size}',to_jsonb('Unknown Size'::text),true)
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  v_result:=public.s02_scene_grid_distance_v1(
    'GME2E16','fixture-invite-16','fixture-gm-16',v_pc_one::text,v_pc_two::text
  );
  IF v_result->>'status'<>'actor_size_unknown' THEN
    RAISE EXCEPTION 'S02_SCENE_GRID_UNKNOWN_SIZE_DID_NOT_FAIL_CLOSED: %',v_result;
  END IF;

  -- Without an enabled tactical grid the RPC does not invent square distances.
  v_scene:=jsonb_set(v_scene,'{settings,grid}','false'::jsonb,true);
  v_saved:=public.s02_scene_save_v1(
    'GME2E16','fixture-invite-16','fixture-gm-16',
    '75100000-0000-4000-8000-000000000002',1,v_scene
  );
  IF v_saved->>'status'<>'saved' OR (v_saved->>'revision')::integer<>2 THEN
    RAISE EXCEPTION 'S02_SCENE_GRID_DISABLE_SAVE_FAILED: %',v_saved;
  END IF;
  v_result:=public.s02_scene_grid_distance_v1(
    'GME2E16','fixture-invite-16','fixture-gm-16',v_pc_one::text,v_pc_two::text
  );
  IF v_result->>'status'<>'grid_disabled' THEN
    RAISE EXCEPTION 'S02_SCENE_GRID_DISABLED_DISTANCE_WAS_INFERRED: %',v_result;
  END IF;

  -- GM access is required; a wrong key never receives a distance projection.
  BEGIN
    PERFORM public.s02_scene_grid_distance_v1(
      'GME2E16','fixture-invite-16','wrong-gm-key',v_pc_one::text,v_pc_two::text
    );
    RAISE EXCEPTION 'S02_SCENE_GRID_DISTANCE_EXPOSED_WITHOUT_GM_KEY';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM<>'S02_SCENE_GM_PERMISSION_REQUIRED'
       AND SQLERRM<>'S02_SCENE_GRID_DISTANCE_EXPOSED_WITHOUT_GM_KEY' THEN
      RAISE;
    END IF;
    IF SQLERRM='S02_SCENE_GRID_DISTANCE_EXPOSED_WITHOUT_GM_KEY' THEN RAISE; END IF;
  END;
END;
$scene_grid_distance$;

ROLLBACK;
