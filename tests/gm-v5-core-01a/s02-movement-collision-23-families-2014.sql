-- D&D 5e 2014 shared movement collision contract across all 23 scene families.
BEGIN;

DO $movement_collision_23$
DECLARE
  v_types text[]:=ARRAY[
    'orman','magara','han','zindan','koy','mahalle','pazar','tapinak','demirci',
    'mezarlik','liman','kale','maden','kanalizasyon','buyucu_kulesi','bataklik',
    'col','tundra','harabe','gemi','malikane','kale_alti_zindan','tarikat_mabedi'
  ];
  v_type text;
  v_scene jsonb;
  v_unknown jsonb;
  v_error text;
  v_checked integer:=0;
  v_room uuid:='00000000-0000-4000-8000-000000000001';
  v_encounter uuid:='00000000-0000-4000-8000-000000000002';
BEGIN
  IF to_regprocedure('gm_scene.validate_movement_terrain_2014(jsonb)') IS NULL
     OR to_regprocedure('gm_scene.movement_cell_open_2014(uuid,uuid,jsonb,integer,integer,integer,text)') IS NULL THEN
    RAISE EXCEPTION 'S02_MOVEMENT_COLLISION_23_SCHEMA_MISSING';
  END IF;
  IF has_function_privilege('anon','gm_scene.validate_movement_terrain_2014(jsonb)','EXECUTE')
     OR has_function_privilege('authenticated','gm_scene.validate_movement_terrain_2014(jsonb)','EXECUTE')
     OR has_function_privilege('service_role','gm_scene.validate_movement_terrain_2014(jsonb)','EXECUTE') THEN
    RAISE EXCEPTION 'S02_MOVEMENT_COLLISION_23_VALIDATOR_EXPOSED';
  END IF;

  FOREACH v_type IN ARRAY v_types LOOP
    v_scene:=jsonb_build_object(
      'schemaVersion',1,'generatorVersion','1.5.0','type',v_type,
      'seed','MOVEMENT-COLLISION-23','width',24,'height',18,
      'settings',jsonb_build_object('grid',true,'labels',true,'vignette',true),
      'geometry',jsonb_build_object(
        'movementTerrain',jsonb_build_object(
          'blockedCells',jsonb_build_array(jsonb_build_object('x',6,'y',6)),
          'difficultCells',jsonb_build_array(jsonb_build_object('x',7,'y',6))
        ),
        'grid',to_jsonb(array_fill(repeat('.',24),ARRAY[18])),
        'trees','[]'::jsonb,'rocks','[]'::jsonb,
        'stalagmites','[]'::jsonb,'crystals','[]'::jsonb,
        'pillars','[]'::jsonb,'chests','[]'::jsonb,
        'bar','{}'::jsonb,'fireplace','{}'::jsonb,'oven','{}'::jsonb,'stairs','{}'::jsonb,
        'stools','[]'::jsonb,'barrels','[]'::jsonb,'tables','[]'::jsonb
      ),
      'entities','[]'::jsonb,
      'meta',jsonb_build_object('nextId',1)
    );

    PERFORM gm_scene.validate_movement_terrain_2014(v_scene);
    IF NOT gm_scene.movement_cell_open_2014(v_room,v_encounter,v_scene,3,3,1,'__movement_collision_test__') THEN
      RAISE EXCEPTION 'S02_MOVEMENT_COLLISION_23_FREE_CELL_REJECTED: %',v_type;
    END IF;
    IF gm_scene.movement_cell_open_2014(v_room,v_encounter,v_scene,6,6,1,'__movement_collision_test__') THEN
      RAISE EXCEPTION 'S02_MOVEMENT_COLLISION_23_BLOCKED_CELL_OPEN: %',v_type;
    END IF;
    IF gm_scene.movement_cell_open_2014(v_room,v_encounter,v_scene,5,5,2,'__movement_collision_test__') THEN
      RAISE EXCEPTION 'S02_MOVEMENT_COLLISION_23_LARGE_FOOTPRINT_OPEN: %',v_type;
    END IF;
    v_checked:=v_checked+1;
  END LOOP;

  v_unknown:=jsonb_build_object(
    'type','unknown_scene','width',24,'height',18,
    'settings',jsonb_build_object('grid',true),
    'geometry',jsonb_build_object(),'entities','[]'::jsonb
  );
  IF gm_scene.movement_cell_open_2014(v_room,v_encounter,v_unknown,3,3,1,'__movement_collision_test__') THEN
    RAISE EXCEPTION 'S02_MOVEMENT_COLLISION_UNKNOWN_SCENE_FAIL_OPEN';
  END IF;

  v_scene:=jsonb_set(v_scene,'{geometry,movementTerrain,blockedCells}',
    '[{"x":24,"y":6}]'::jsonb,true);
  BEGIN
    PERFORM gm_scene.validate_movement_terrain_2014(v_scene);
    RAISE EXCEPTION 'S02_MOVEMENT_COLLISION_OUT_OF_BOUNDS_ACCEPTED';
  EXCEPTION WHEN raise_exception THEN
    GET STACKED DIAGNOSTICS v_error=MESSAGE_TEXT;
    IF v_error<>'S02_MOVEMENT_TERRAIN_CELL_INVALID' THEN RAISE; END IF;
  END;

  PERFORM gm_scene.validate_movement_terrain_2014(
    jsonb_build_object('width',24,'height',18,'geometry',
      jsonb_build_object('movementTerrain',
        jsonb_build_object('difficultCells',jsonb_build_array(jsonb_build_object('x',7,'y',6)))))
  );

  RAISE NOTICE 'PASS: common blocked-cell collision contract validated for % scene families; large footprints, strict bounds, legacy terrain and fail-closed unknown types.',v_checked;
END;
$movement_collision_23$;

ROLLBACK;
