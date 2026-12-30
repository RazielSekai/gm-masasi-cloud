-- D&D 5e 2014: difficult terrain and prone crawling movement costs.
-- Shared resolver is used during player preflight and after pending OA windows.
BEGIN;

CREATE OR REPLACE FUNCTION gm_scene.validate_movement_terrain_2014(p_scene jsonb)
RETURNS void LANGUAGE plpgsql IMMUTABLE SECURITY DEFINER
SET search_path=pg_catalog
AS $fn$
DECLARE
  v_terrain jsonb;
  v_cells jsonb;
  v_cell jsonb;
  v_width integer;
  v_height integer;
  v_duplicate_count integer;
BEGIN
  IF jsonb_typeof(p_scene) IS DISTINCT FROM 'object'
     OR coalesce(p_scene->>'width','') !~ '^[0-9]{1,3}$'
     OR coalesce(p_scene->>'height','') !~ '^[0-9]{1,3}$' THEN
    RAISE EXCEPTION 'S02_MOVEMENT_TERRAIN_SCENE_INVALID';
  END IF;
  v_width:=(p_scene->>'width')::integer;
  v_height:=(p_scene->>'height')::integer;
  IF v_width NOT BETWEEN 24 AND 60 OR v_height NOT BETWEEN 18 AND 44 THEN
    RAISE EXCEPTION 'S02_MOVEMENT_TERRAIN_SCENE_INVALID';
  END IF;

  v_terrain:=p_scene #> '{geometry,movementTerrain}';
  IF v_terrain IS NULL THEN RETURN; END IF;
  IF jsonb_typeof(v_terrain) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'S02_MOVEMENT_TERRAIN_DOCUMENT_INVALID';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_object_keys(v_terrain) AS field(key)
     WHERE field.key<>'difficultCells'
  ) THEN
    RAISE EXCEPTION 'S02_MOVEMENT_TERRAIN_DOCUMENT_INVALID';
  END IF;

  v_cells:=v_terrain->'difficultCells';
  IF v_cells IS NULL THEN RETURN; END IF;
  IF jsonb_typeof(v_cells) IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_MOVEMENT_TERRAIN_CELLS_INVALID';
  END IF;
  IF jsonb_array_length(v_cells)>v_width*v_height THEN
    RAISE EXCEPTION 'S02_MOVEMENT_TERRAIN_CELLS_INVALID';
  END IF;

  FOR v_cell IN SELECT value FROM jsonb_array_elements(v_cells) AS cell(value) LOOP
    IF jsonb_typeof(v_cell) IS DISTINCT FROM 'object' THEN
      RAISE EXCEPTION 'S02_MOVEMENT_TERRAIN_CELL_INVALID';
    END IF;
    IF NOT (v_cell ?& ARRAY['x','y'])
       OR EXISTS (
         SELECT 1 FROM jsonb_object_keys(v_cell) AS field(key)
          WHERE field.key NOT IN ('x','y')
       )
       OR jsonb_typeof(v_cell->'x') IS DISTINCT FROM 'number'
       OR jsonb_typeof(v_cell->'y') IS DISTINCT FROM 'number'
       OR (v_cell->>'x')::numeric<>trunc((v_cell->>'x')::numeric)
       OR (v_cell->>'y')::numeric<>trunc((v_cell->>'y')::numeric)
       OR (v_cell->>'x')::numeric<0 OR (v_cell->>'x')::numeric>=v_width
       OR (v_cell->>'y')::numeric<0 OR (v_cell->>'y')::numeric>=v_height THEN
      RAISE EXCEPTION 'S02_MOVEMENT_TERRAIN_CELL_INVALID';
    END IF;
  END LOOP;

  SELECT count(*) INTO v_duplicate_count
    FROM (
      SELECT (value->>'x')::numeric,(value->>'y')::numeric
        FROM jsonb_array_elements(v_cells) AS cell(value)
       GROUP BY (value->>'x')::numeric,(value->>'y')::numeric
      HAVING count(*)>1
    ) duplicates;
  IF v_duplicate_count>0 THEN
    RAISE EXCEPTION 'S02_MOVEMENT_TERRAIN_CELL_DUPLICATE';
  END IF;
END;
$fn$;
ALTER FUNCTION gm_scene.validate_movement_terrain_2014(jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.validate_movement_terrain_2014(jsonb)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION gm_scene.is_prone_2014(p_conditions jsonb)
RETURNS boolean LANGUAGE sql IMMUTABLE SECURITY DEFINER
SET search_path=pg_catalog
AS $fn$
  SELECT EXISTS (
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(coalesce(p_conditions,'[]'::jsonb))='array'
             THEN coalesce(p_conditions,'[]'::jsonb) ELSE '[]'::jsonb END
      ) AS cond(value)
     WHERE lower(coalesce(
       cond.value->>'condition_id',
       cond.value->>'conditionId',
       cond.value #>> '{}'
     )) IN ('prone','yere_serilmis','yere serilmis')
  );
$fn$;
ALTER FUNCTION gm_scene.is_prone_2014(jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.is_prone_2014(jsonb)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION gm_scene.movement_step_cost_2014(
  p_scene jsonb,p_x integer,p_y integer,p_size integer,p_base_cost integer,p_is_prone boolean
) RETURNS integer
LANGUAGE plpgsql IMMUTABLE SECURITY DEFINER
SET search_path=pg_catalog,gm_scene
AS $fn$
DECLARE
  v_cells jsonb;
  v_difficult boolean:=false;
BEGIN
  IF p_x IS NULL OR p_y IS NULL OR p_size IS NULL OR p_size NOT BETWEEN 1 AND 4
     OR p_base_cost IS NULL OR p_base_cost NOT IN (5,10) THEN
    RAISE EXCEPTION 'S02_MOVEMENT_STEP_COST_INPUT_INVALID';
  END IF;
  PERFORM gm_scene.validate_movement_terrain_2014(p_scene);
  v_cells:=coalesce(p_scene #> '{geometry,movementTerrain,difficultCells}','[]'::jsonb);
  SELECT EXISTS (
    SELECT 1 FROM jsonb_array_elements(v_cells) AS cell(value)
     WHERE (cell.value->>'x')::integer>=p_x
       AND (cell.value->>'x')::integer<p_x+p_size
       AND (cell.value->>'y')::integer>=p_y
       AND (cell.value->>'y')::integer<p_y+p_size
  ) INTO v_difficult;

  -- Difficult terrain and crawling each add one foot per foot travelled.
  -- Multiple difficult terrain sources do not stack; a Large footprint pays once.
  RETURN p_base_cost
    + CASE WHEN coalesce(p_is_prone,false) THEN p_base_cost ELSE 0 END
    + CASE WHEN v_difficult THEN p_base_cost ELSE 0 END;
END;
$fn$;
ALTER FUNCTION gm_scene.movement_step_cost_2014(jsonb,integer,integer,integer,integer,boolean) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.movement_step_cost_2014(jsonb,integer,integer,integer,integer,boolean)
  FROM PUBLIC,anon,authenticated,service_role;

DO $patch_scene_save$
DECLARE
  v_definition text;
  v_old text:=$anchor$  END IF;

  SELECT count(*) INTO v_entity_count
    FROM jsonb_array_elements(p_scene->'entities') AS entity(value)$anchor$;
  v_new text:=$anchor$  END IF;

  PERFORM gm_scene.validate_movement_terrain_2014(p_scene);

  SELECT count(*) INTO v_entity_count
    FROM jsonb_array_elements(p_scene->'entities') AS entity(value)$anchor$;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_scene_save_v1(text,text,text,uuid,bigint,jsonb)'::regprocedure
  );
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MOVEMENT_SCENE_SAVE_PATCH_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_scene_save$;

DO $patch_move_preflight$
DECLARE
  v_definition text;
  v_old text:=$anchor$    END IF;
    IF NOT gm_scene.movement_cell_open_2014(
      v_room.id,v_encounter.encounter_id,v_scene.scene_json,v_next_x,v_next_y,v_size,v_member::text
    ) THEN$anchor$;
  v_new text:=$anchor$    END IF;
    v_step_cost:=gm_scene.movement_step_cost_2014(
      v_scene.scene_json,v_next_x,v_next_y,v_size,v_step_cost,
      gm_scene.is_prone_2014(v_state.conditions)
    );
    IF NOT gm_scene.movement_cell_open_2014(
      v_room.id,v_encounter.encounter_id,v_scene.scene_json,v_next_x,v_next_y,v_size,v_member::text
    ) THEN$anchor$;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_move_combatant_v1(text,text,uuid,bigint,bigint,bigint,jsonb)'::regprocedure
  );
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MOVEMENT_PREFLIGHT_PATCH_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_move_preflight$;

DO $patch_pending_resume$
DECLARE
  v_definition text;
  v_old text:=$anchor$    END IF;
    IF NOT gm_scene.movement_cell_open_2014(v_move.room_id,v_move.encounter_id,
       v_scene.scene_json,v_next_x,v_next_y,v_size,v_move.mover_actor_id) THEN$anchor$;
  v_new text:=$anchor$    END IF;
    v_step_cost:=gm_scene.movement_step_cost_2014(
      v_scene.scene_json,v_next_x,v_next_y,v_size,v_step_cost,
      gm_scene.is_prone_2014(v_mover.conditions)
    );
    IF NOT gm_scene.movement_cell_open_2014(v_move.room_id,v_move.encounter_id,
       v_scene.scene_json,v_next_x,v_next_y,v_size,v_move.mover_actor_id) THEN$anchor$;
BEGIN
  v_definition:=pg_get_functiondef('gm_scene.resume_pending_movement_2014(uuid)'::regprocedure);
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MOVEMENT_RESUME_PATCH_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_pending_resume$;

COMMIT;
