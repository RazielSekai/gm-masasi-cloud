-- D&D 5e 2014 line-of-sight and weapon threat helper acceptance.
BEGIN;
DO $attack_threat_helpers$
DECLARE
  v_clear_scene jsonb:=jsonb_build_object(
    'type','zindan','width',5,'height',3,
    'settings',jsonb_build_object('grid',true),
    'geometry',jsonb_build_object('grid',jsonb_build_array('.....','.....','.....'))
  );
  v_blocked_scene jsonb:=jsonb_set(
    jsonb_build_object('type','zindan','width',5,'height',3,
      'settings',jsonb_build_object('grid',true),
      'geometry',jsonb_build_object('grid',jsonb_build_array('.....','.....','.....'))),
    '{geometry,grid,1}',to_jsonb('.#...'::text),true
  );
  v_han_scene jsonb:=jsonb_build_object(
    'type','han','width',5,'height',3,
    'settings',jsonb_build_object('grid',true),
    'geometry',jsonb_build_object('walls',jsonb_build_array(jsonb_build_array(1,0,1,2)))
  );
  v_forest_scene jsonb:=jsonb_build_object(
    'type','orman','width',5,'height',3,
    'settings',jsonb_build_object('grid',true),
    'geometry',jsonb_build_object(
      'trees',jsonb_build_array(jsonb_build_object('x',1.5,'y',0.5,'r',0.45)),
      'rocks','[]'::jsonb
    )
  );
BEGIN
  IF to_regprocedure('gm_scene.line_of_sight_clear_2014(jsonb,integer,integer,integer,integer)') IS NULL THEN
    RAISE EXCEPTION 'S02_ATTACK_THREAT_LINE_OF_SIGHT_HELPER_MISSING';
  END IF;
  IF NOT gm_scene.line_of_sight_clear_2014(v_clear_scene,0,1,2,1) THEN
    RAISE EXCEPTION 'S02_ATTACK_THREAT_OPEN_GRID_WRONGLY_BLOCKED';
  END IF;
  IF gm_scene.line_of_sight_clear_2014(v_blocked_scene,0,1,2,1) THEN
    RAISE EXCEPTION 'S02_ATTACK_THREAT_DUNGEON_WALL_DID_NOT_BLOCK_SIGHT';
  END IF;
  IF gm_scene.line_of_sight_clear_2014(v_han_scene,0,0,2,0) THEN
    RAISE EXCEPTION 'S02_ATTACK_THREAT_INN_WALL_DID_NOT_BLOCK_SIGHT';
  END IF;
  IF gm_scene.line_of_sight_clear_2014(v_forest_scene,0,0,2,0) THEN
    RAISE EXCEPTION 'S02_ATTACK_THREAT_FOREST_OBSTACLE_DID_NOT_BLOCK_SIGHT';
  END IF;
  IF gm_scene.line_of_sight_clear_2014(v_clear_scene,0,1,5,1) THEN
    RAISE EXCEPTION 'S02_ATTACK_THREAT_OUT_OF_BOUNDS_SIGHT_ACCEPTED';
  END IF;
  RAISE NOTICE 'PASS: 2014 hostile-visibility helper respects open sight, dungeon walls, inn walls, forest blockers and map bounds.';
END;
$attack_threat_helpers$;
ROLLBACK;
