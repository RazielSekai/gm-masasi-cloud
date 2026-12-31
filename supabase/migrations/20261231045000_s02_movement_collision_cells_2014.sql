-- D&D 5e 2014: shared server-authoritative collision cells for all 23 map families.
-- Original type-specific collision checks remain in place for Orman, Mağara, Han and Zindan.
BEGIN;

CREATE OR REPLACE FUNCTION gm_scene.validate_movement_terrain_2014(p_scene jsonb)
RETURNS void LANGUAGE plpgsql IMMUTABLE SECURITY DEFINER
SET search_path=pg_catalog
AS $fn$
DECLARE
  v_terrain jsonb;
  v_field text;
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
     WHERE field.key NOT IN ('difficultCells','blockedCells')
  ) THEN
    RAISE EXCEPTION 'S02_MOVEMENT_TERRAIN_DOCUMENT_INVALID';
  END IF;

  FOREACH v_field IN ARRAY ARRAY['difficultCells','blockedCells'] LOOP
    v_cells:=v_terrain->v_field;
    IF v_cells IS NULL THEN CONTINUE; END IF;
    IF jsonb_typeof(v_cells) IS DISTINCT FROM 'array'
       OR jsonb_array_length(v_cells)>v_width*v_height THEN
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
  END LOOP;
END;
$fn$;
ALTER FUNCTION gm_scene.validate_movement_terrain_2014(jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.validate_movement_terrain_2014(jsonb)
  FROM PUBLIC,anon,authenticated,service_role;


CREATE OR REPLACE FUNCTION gm_scene.movement_cell_open_2014(p_room_id uuid, p_encounter_id uuid, p_scene jsonb, p_x integer, p_y integer, p_size integer, p_actor_id text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'gm_scene', 'gm_combat', 'gm_s02'
AS $function$
DECLARE
  v_type text:=p_scene->>'type';
  v_width integer;
  v_height integer;
  v_cx integer;
  v_cy integer;
  v_grid_row text;
  v_key text;
  v_item jsonb;
  v_rect jsonb;
  v_entity jsonb;
  v_other_id text;
  v_other_x integer;
  v_other_y integer;
  v_other_size integer;
  v_ox double precision;
  v_oy double precision;
  v_radius double precision;
  v_near_x double precision;
  v_near_y double precision;
  v_rx double precision;
  v_ry double precision;
  v_rw double precision;
  v_rh double precision;
  v_blocked_cells jsonb;
BEGIN
  IF jsonb_typeof(p_scene) IS DISTINCT FROM 'object'
     OR p_x IS NULL OR p_y IS NULL OR p_size IS NULL OR p_size NOT BETWEEN 1 AND 4
     OR p_scene->>'settings' IS NULL
     OR p_scene #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_type NOT IN ('orman','magara','han','zindan','koy','mahalle','pazar','tapinak','demirci','mezarlik','liman','kale','maden','kanalizasyon','buyucu_kulesi','bataklik','col','tundra','harabe','gemi','malikane','kale_alti_zindan','tarikat_mabedi')
     OR coalesce(p_scene->>'width','') !~ '^[0-9]{1,3}$'
     OR coalesce(p_scene->>'height','') !~ '^[0-9]{1,3}$' THEN
    RETURN false;
  END IF;
  v_width:=(p_scene->>'width')::integer;
  v_height:=(p_scene->>'height')::integer;
  IF p_x<0 OR p_y<0 OR p_x+p_size>v_width OR p_y+p_size>v_height THEN
    RETURN false;
  END IF;

  PERFORM gm_scene.validate_movement_terrain_2014(p_scene);
  v_blocked_cells:=coalesce(p_scene #> '{geometry,movementTerrain,blockedCells}','[]'::jsonb);

  FOR v_cy IN p_y..p_y+p_size-1 LOOP
    FOR v_cx IN p_x..p_x+p_size-1 LOOP
      IF EXISTS (
        SELECT 1 FROM jsonb_array_elements(v_blocked_cells) AS blocked(value)
         WHERE (blocked.value->>'x')::integer=v_cx
           AND (blocked.value->>'y')::integer=v_cy
      ) THEN
        RETURN false;
      END IF;
      IF v_type IN ('magara','zindan') THEN
        v_grid_row:=p_scene #>> ARRAY['geometry','grid',v_cy::text];
        IF v_grid_row IS NULL OR char_length(v_grid_row)<>v_width
           OR substr(v_grid_row,v_cx+1,1) NOT IN ('.',',') THEN
          RETURN false;
        END IF;
      END IF;
      IF v_type='orman' THEN
        FOR v_item IN
          SELECT value FROM jsonb_array_elements(
            coalesce(p_scene #> '{geometry,trees}','[]'::jsonb)
            || coalesce(p_scene #> '{geometry,rocks}','[]'::jsonb)
          ) AS obstacle(value)
        LOOP
          IF coalesce(v_item->>'x','') ~ '^-?[0-9]+(\.[0-9]+)?$'
             AND coalesce(v_item->>'y','') ~ '^-?[0-9]+(\.[0-9]+)?$'
             AND coalesce(v_item->>'r','') ~ '^[0-9]+(\.[0-9]+)?$' THEN
            v_ox:=(v_item->>'x')::double precision;
            v_oy:=(v_item->>'y')::double precision;
            v_radius:=(v_item->>'r')::double precision;
            v_near_x:=greatest(v_cx::double precision,least(v_ox,v_cx+1.0));
            v_near_y:=greatest(v_cy::double precision,least(v_oy,v_cy+1.0));
            IF power(v_ox-v_near_x,2)+power(v_oy-v_near_y,2)<power(v_radius,2) THEN
              RETURN false;
            END IF;
          END IF;
        END LOOP;
      ELSIF v_type='magara' THEN
        FOR v_item IN SELECT value FROM jsonb_array_elements(
          coalesce(p_scene #> '{geometry,stalagmites}','[]'::jsonb)) AS obstacle(value)
        LOOP
          IF coalesce(v_item->>'x','') ~ '^-?[0-9]+(\.[0-9]+)?$'
             AND coalesce(v_item->>'y','') ~ '^-?[0-9]+(\.[0-9]+)?$'
             AND coalesce(v_item->>'s','') ~ '^[0-9]+(\.[0-9]+)?$' THEN
            v_ox:=(v_item->>'x')::double precision;
            v_oy:=(v_item->>'y')::double precision;
            v_radius:=(v_item->>'s')::double precision;
            v_near_x:=greatest(v_cx::double precision,least(v_ox,v_cx+1.0));
            v_near_y:=greatest(v_cy::double precision,least(v_oy,v_cy+1.0));
            IF power(v_ox-v_near_x,2)+power(v_oy-v_near_y,2)<power(v_radius,2) THEN
              RETURN false;
            END IF;
          END IF;
        END LOOP;
        FOR v_item IN SELECT value FROM jsonb_array_elements(
          coalesce(p_scene #> '{geometry,crystals}','[]'::jsonb)) AS obstacle(value)
        LOOP
          IF coalesce(v_item->>'x','') ~ '^-?[0-9]+(\.[0-9]+)?$'
             AND coalesce(v_item->>'y','') ~ '^-?[0-9]+(\.[0-9]+)?$'
             AND floor((v_item->>'x')::numeric)=v_cx
             AND floor((v_item->>'y')::numeric)=v_cy THEN
            RETURN false;
          END IF;
        END LOOP;
      ELSIF v_type='zindan' THEN
        FOR v_item IN SELECT value FROM jsonb_array_elements(
          coalesce(p_scene #> '{geometry,pillars}','[]'::jsonb)
          || coalesce(p_scene #> '{geometry,chests}','[]'::jsonb)
        ) AS obstacle(value)
        LOOP
          IF coalesce(v_item->>'x','') ~ '^-?[0-9]+(\.[0-9]+)?$'
             AND coalesce(v_item->>'y','') ~ '^-?[0-9]+(\.[0-9]+)?$'
             AND floor((v_item->>'x')::numeric)=v_cx
             AND floor((v_item->>'y')::numeric)=v_cy THEN
            RETURN false;
          END IF;
        END LOOP;
        v_rect:=p_scene #> '{geometry,altar}';
        IF jsonb_typeof(v_rect)='object'
           AND coalesce(v_rect->>'x','') ~ '^-?[0-9]+(\.[0-9]+)?$'
           AND coalesce(v_rect->>'y','') ~ '^-?[0-9]+(\.[0-9]+)?$'
           AND coalesce(v_rect->>'w','') ~ '^[0-9]+(\.[0-9]+)?$'
           AND coalesce(v_rect->>'h','') ~ '^[0-9]+(\.[0-9]+)?$'
           AND v_cx < (v_rect->>'x')::double precision+(v_rect->>'w')::double precision
           AND v_cx+1 > (v_rect->>'x')::double precision
           AND v_cy < (v_rect->>'y')::double precision+(v_rect->>'h')::double precision
           AND v_cy+1 > (v_rect->>'y')::double precision THEN
          RETURN false;
        END IF;
      ELSIF v_type='han' THEN
        FOREACH v_key IN ARRAY ARRAY['bar','fireplace','oven','stairs'] LOOP
          v_rect:=p_scene #> ARRAY['geometry',v_key];
          IF jsonb_typeof(v_rect)='object'
             AND coalesce(v_rect->>'x','') ~ '^-?[0-9]+(\.[0-9]+)?$'
             AND coalesce(v_rect->>'y','') ~ '^-?[0-9]+(\.[0-9]+)?$'
             AND coalesce(v_rect->>'w','') ~ '^[0-9]+(\.[0-9]+)?$'
             AND coalesce(v_rect->>'h','') ~ '^[0-9]+(\.[0-9]+)?$' THEN
            v_rx:=(v_rect->>'x')::double precision;
            v_ry:=(v_rect->>'y')::double precision;
            v_rw:=(v_rect->>'w')::double precision;
            v_rh:=(v_rect->>'h')::double precision;
            IF v_cx < v_rx+v_rw AND v_cx+1 > v_rx
               AND v_cy < v_ry+v_rh AND v_cy+1 > v_ry THEN
              RETURN false;
            END IF;
          END IF;
        END LOOP;
        FOR v_item IN
          SELECT value FROM jsonb_array_elements(
            coalesce(p_scene #> '{geometry,stools}','[]'::jsonb)
            || coalesce(p_scene #> '{geometry,barrels}','[]'::jsonb)
          ) AS obstacle(value)
        LOOP
          IF coalesce(v_item->>'x','') ~ '^-?[0-9]+(\.[0-9]+)?$'
             AND coalesce(v_item->>'y','') ~ '^-?[0-9]+(\.[0-9]+)?$'
             AND floor((v_item->>'x')::numeric)=v_cx
             AND floor((v_item->>'y')::numeric)=v_cy THEN
            RETURN false;
          END IF;
        END LOOP;
        FOR v_item IN SELECT value FROM jsonb_array_elements(
          coalesce(p_scene #> '{geometry,tables}','[]'::jsonb)) AS obstacle(value)
        LOOP
          IF coalesce(v_item->>'x','') ~ '^-?[0-9]+(\.[0-9]+)?$'
             AND coalesce(v_item->>'y','') ~ '^-?[0-9]+(\.[0-9]+)?$'
             AND abs((v_item->>'x')::double precision-(v_cx+0.5))<1.8
             AND abs((v_item->>'y')::double precision-(v_cy+0.5))<1.8 THEN
            RETURN false;
          END IF;
        END LOOP;
      END IF;

      -- Tokens without an actor binding are still physical objects; bound creatures
      -- occupy their authoritative size category, not just a one-cell marker.
      FOR v_entity IN SELECT value FROM jsonb_array_elements(
        coalesce(p_scene->'entities','[]'::jsonb)) AS entity(value)
      LOOP
        v_other_id:=nullif(v_entity->>'actorId','');
        IF v_other_id IS NOT DISTINCT FROM p_actor_id THEN CONTINUE; END IF;
        IF coalesce(v_entity->>'x','') !~ '^[0-9]+$'
           OR coalesce(v_entity->>'y','') !~ '^[0-9]+$' THEN CONTINUE; END IF;
        v_other_x:=(v_entity->>'x')::integer;
        v_other_y:=(v_entity->>'y')::integer;
        v_other_size:=1;
        IF v_other_id IS NOT NULL THEN
          SELECT gm_s02.scene_grid_footprint_cells_2014(c.actor_type,c.sheet_snapshot)
            INTO v_other_size
            FROM gm_combat.combatant_states c
           WHERE c.room_id=p_room_id AND c.encounter_id=p_encounter_id
             AND c.actor_id=v_other_id;
          v_other_size:=coalesce(v_other_size,1);
        END IF;
        IF p_x < v_other_x+v_other_size AND p_x+p_size > v_other_x
           AND p_y < v_other_y+v_other_size AND p_y+p_size > v_other_y THEN
          RETURN false;
        END IF;
      END LOOP;
    END LOOP;
  END LOOP;
  RETURN true;
END;
$function$
;

COMMIT;
