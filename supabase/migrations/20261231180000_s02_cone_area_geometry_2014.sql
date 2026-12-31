-- D&D 5e 2014 cone geometry over the shared 5-foot scene grid.
-- The cone uses a GM-selected cast direction; no persistent token-facing guess is made.
-- A 5-foot grid cell is included when its square has positive-area overlap
-- with the exact 2014 cone triangle; width at forward distance d equals d.
BEGIN;

CREATE OR REPLACE FUNCTION gm_s02.cone_cell_intersects_2014(
  p_origin_x double precision,
  p_origin_y double precision,
  p_cell_x integer,
  p_cell_y integer,
  p_length_cells integer,
  p_direction text
) RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
SET search_path=pg_catalog
AS $fn$
DECLARE
  v_direction_x double precision;
  v_direction_y double precision;
  v_perpendicular_x double precision;
  v_perpendicular_y double precision;
  v_tip_x double precision;
  v_tip_y double precision;
  v_left_x double precision;
  v_left_y double precision;
  v_right_x double precision;
  v_right_y double precision;
  v_axis_x double precision;
  v_axis_y double precision;
  v_edge_x double precision;
  v_edge_y double precision;
  v_triangle_min double precision;
  v_triangle_max double precision;
  v_square_min double precision;
  v_square_max double precision;
  v_projection_a double precision;
  v_projection_b double precision;
  v_projection_c double precision;
  v_axis_index integer;
BEGIN
  IF p_origin_x IS NULL OR p_origin_y IS NULL
     OR p_cell_x IS NULL OR p_cell_y IS NULL
     OR p_length_cells IS NULL OR p_length_cells NOT BETWEEN 1 AND 12
     OR p_direction IS NULL THEN
    RAISE EXCEPTION 'S02_CONE_GEOMETRY_INPUT_INVALID' USING ERRCODE='22023';
  END IF;

  CASE p_direction
    WHEN 'north' THEN
      v_direction_x:=0; v_direction_y:=-1;
    WHEN 'north_east' THEN
      v_direction_x:=0.7071067811865476; v_direction_y:=-0.7071067811865476;
    WHEN 'east' THEN
      v_direction_x:=1; v_direction_y:=0;
    WHEN 'south_east' THEN
      v_direction_x:=0.7071067811865476; v_direction_y:=0.7071067811865476;
    WHEN 'south' THEN
      v_direction_x:=0; v_direction_y:=1;
    WHEN 'south_west' THEN
      v_direction_x:=-0.7071067811865476; v_direction_y:=0.7071067811865476;
    WHEN 'west' THEN
      v_direction_x:=-1; v_direction_y:=0;
    WHEN 'north_west' THEN
      v_direction_x:=-0.7071067811865476; v_direction_y:=-0.7071067811865476;
    ELSE
      RAISE EXCEPTION 'S02_CONE_DIRECTION_INVALID' USING ERRCODE='22023';
  END CASE;

  -- Exact triangular cone template: the end width equals its forward length.
  v_perpendicular_x:=-v_direction_y;
  v_perpendicular_y:=v_direction_x;
  v_tip_x:=p_origin_x+p_length_cells*v_direction_x;
  v_tip_y:=p_origin_y+p_length_cells*v_direction_y;
  v_left_x:=v_tip_x+(p_length_cells/2.0)*v_perpendicular_x;
  v_left_y:=v_tip_y+(p_length_cells/2.0)*v_perpendicular_y;
  v_right_x:=v_tip_x-(p_length_cells/2.0)*v_perpendicular_x;
  v_right_y:=v_tip_y-(p_length_cells/2.0)*v_perpendicular_y;

  -- Separating Axis Theorem for a triangle and an axis-aligned 5-foot square.
  -- Positive overlap is required; a boundary-only touch does not select a cell.
  FOR v_axis_index IN 1..5 LOOP
    CASE v_axis_index
      WHEN 1 THEN v_axis_x:=1; v_axis_y:=0;
      WHEN 2 THEN v_axis_x:=0; v_axis_y:=1;
      WHEN 3 THEN
        v_edge_x:=v_left_x-p_origin_x;
        v_edge_y:=v_left_y-p_origin_y;
        v_axis_x:=-v_edge_y; v_axis_y:=v_edge_x;
      WHEN 4 THEN
        v_edge_x:=v_right_x-v_left_x;
        v_edge_y:=v_right_y-v_left_y;
        v_axis_x:=-v_edge_y; v_axis_y:=v_edge_x;
      ELSE
        v_edge_x:=p_origin_x-v_right_x;
        v_edge_y:=p_origin_y-v_right_y;
        v_axis_x:=-v_edge_y; v_axis_y:=v_edge_x;
    END CASE;

    v_projection_a:=p_origin_x*v_axis_x+p_origin_y*v_axis_y;
    v_projection_b:=v_left_x*v_axis_x+v_left_y*v_axis_y;
    v_projection_c:=v_right_x*v_axis_x+v_right_y*v_axis_y;
    v_triangle_min:=least(v_projection_a,v_projection_b,v_projection_c);
    v_triangle_max:=greatest(v_projection_a,v_projection_b,v_projection_c);

    v_square_min:=(CASE WHEN v_axis_x>=0 THEN p_cell_x ELSE p_cell_x+1 END)*v_axis_x
                 +(CASE WHEN v_axis_y>=0 THEN p_cell_y ELSE p_cell_y+1 END)*v_axis_y;
    v_square_max:=(CASE WHEN v_axis_x>=0 THEN p_cell_x+1 ELSE p_cell_x END)*v_axis_x
                 +(CASE WHEN v_axis_y>=0 THEN p_cell_y+1 ELSE p_cell_y END)*v_axis_y;

    IF least(v_triangle_max,v_square_max)-greatest(v_triangle_min,v_square_min)<=0.0000001 THEN
      RETURN false;
    END IF;
  END LOOP;
  RETURN true;
END;
$fn$;

ALTER FUNCTION gm_s02.cone_cell_intersects_2014(double precision,double precision,integer,integer,integer,text)
  OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.cone_cell_intersects_2014(double precision,double precision,integer,integer,integer,text)
  FROM PUBLIC,anon,authenticated,service_role;


CREATE OR REPLACE FUNCTION gm_scene.area_line_of_effect_from_origin_2014(
  p_scene jsonb,
  p_origin_x integer,
  p_origin_y integer,
  p_target_cell_x integer,
  p_target_cell_y integer
) RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
SET search_path=pg_catalog,gm_scene
AS $fn$
DECLARE
  v_type text:=p_scene->>'type';
  v_target_x double precision;
  v_target_y double precision;
  v_dx double precision;
  v_dy double precision;
  v_len2 double precision;
  v_wall jsonb;
  v_cover_segment jsonb;
  v_cover_segments jsonb;
  v_x1 double precision;
  v_y1 double precision;
  v_x2 double precision;
  v_y2 double precision;
  v_o1 double precision;
  v_o2 double precision;
  v_o3 double precision;
  v_o4 double precision;
  v_steps integer;
  v_i integer;
  v_t double precision;
  v_x double precision;
  v_y double precision;
  v_cell_x integer;
  v_cell_y integer;
  v_width integer;
  v_height integer;
  v_row text;
  v_obstacle jsonb;
  v_obstacle_x double precision;
  v_obstacle_y double precision;
  v_radius double precision;
  v_projection double precision;
  v_near_x double precision;
  v_near_y double precision;
BEGIN
  IF jsonb_typeof(p_scene) IS DISTINCT FROM 'object'
     OR p_origin_x IS NULL OR p_origin_y IS NULL
     OR p_target_cell_x IS NULL OR p_target_cell_y IS NULL
     OR p_scene #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_type NOT IN ('orman','magara','han','zindan') THEN
    RETURN false;
  END IF;

  v_target_x:=p_target_cell_x+0.5;
  v_target_y:=p_target_cell_y+0.5;
  v_dx:=v_target_x-p_origin_x;
  v_dy:=v_target_y-p_origin_y;
  v_len2:=v_dx*v_dx+v_dy*v_dy;

  v_cover_segments:=p_scene #> '{geometry,coverSegments}';
  IF v_cover_segments IS NULL THEN
    v_cover_segments:='[]'::jsonb;
  ELSIF jsonb_typeof(v_cover_segments) IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_AREA_CONE_COVER_DATA_UNAVAILABLE';
  END IF;
  IF jsonb_array_length(v_cover_segments)>0 THEN
    PERFORM gm_scene.validate_cover_segments_2014(p_scene);
    FOR v_cover_segment IN
      SELECT value FROM jsonb_array_elements(v_cover_segments) AS segment(value)
    LOOP
      IF v_cover_segment->>'level'='total' THEN
        v_x1:=(v_cover_segment->>'x1')::double precision;
        v_y1:=(v_cover_segment->>'y1')::double precision;
        v_x2:=(v_cover_segment->>'x2')::double precision;
        v_y2:=(v_cover_segment->>'y2')::double precision;
        v_o1:=v_dx*(v_y1-p_origin_y)-v_dy*(v_x1-p_origin_x);
        v_o2:=v_dx*(v_y2-p_origin_y)-v_dy*(v_x2-p_origin_x);
        v_o3:=(v_x2-v_x1)*(p_origin_y-v_y1)-(v_y2-v_y1)*(p_origin_x-v_x1);
        v_o4:=(v_x2-v_x1)*(v_target_y-v_y1)-(v_y2-v_y1)*(v_target_x-v_x1);
        IF ((v_o1>0 AND v_o2<0) OR (v_o1<0 AND v_o2>0) OR v_o1=0 OR v_o2=0)
           AND ((v_o3>0 AND v_o4<0) OR (v_o3<0 AND v_o4>0) OR v_o3=0 OR v_o4=0)
           AND greatest(least(p_origin_x,v_target_x),least(v_x1,v_x2))
                 <= least(greatest(p_origin_x,v_target_x),greatest(v_x1,v_x2))
           AND greatest(least(p_origin_y,v_target_y),least(v_y1,v_y2))
                 <= least(greatest(p_origin_y,v_target_y),greatest(v_y1,v_y2)) THEN
          RETURN false;
        END IF;
      END IF;
    END LOOP;
  END IF;

  IF v_type='han' THEN
    IF jsonb_typeof(p_scene #> '{geometry,walls}') IS DISTINCT FROM 'array' THEN
      RAISE EXCEPTION 'S02_AREA_CONE_SIGHT_DATA_UNAVAILABLE';
    END IF;
    FOR v_wall IN
      SELECT value FROM jsonb_array_elements(p_scene #> '{geometry,walls}') AS wall(value)
    LOOP
      IF jsonb_typeof(v_wall) IS DISTINCT FROM 'array'
         OR jsonb_array_length(v_wall)<>4
         OR coalesce(v_wall->>0,'') !~ '^-?[0-9]+([.][0-9]+)?$'
         OR coalesce(v_wall->>1,'') !~ '^-?[0-9]+([.][0-9]+)?$'
         OR coalesce(v_wall->>2,'') !~ '^-?[0-9]+([.][0-9]+)?$'
         OR coalesce(v_wall->>3,'') !~ '^-?[0-9]+([.][0-9]+)?$' THEN
        RAISE EXCEPTION 'S02_AREA_CONE_SIGHT_DATA_UNAVAILABLE';
      END IF;
      v_x1:=(v_wall->>0)::double precision;
      v_y1:=(v_wall->>1)::double precision;
      v_x2:=(v_wall->>2)::double precision;
      v_y2:=(v_wall->>3)::double precision;
      v_o1:=v_dx*(v_y1-p_origin_y)-v_dy*(v_x1-p_origin_x);
      v_o2:=v_dx*(v_y2-p_origin_y)-v_dy*(v_x2-p_origin_x);
      v_o3:=(v_x2-v_x1)*(p_origin_y-v_y1)-(v_y2-v_y1)*(p_origin_x-v_x1);
      v_o4:=(v_x2-v_x1)*(v_target_y-v_y1)-(v_y2-v_y1)*(v_target_x-v_x1);
      IF ((v_o1>0 AND v_o2<0) OR (v_o1<0 AND v_o2>0) OR v_o1=0 OR v_o2=0)
         AND ((v_o3>0 AND v_o4<0) OR (v_o3<0 AND v_o4>0) OR v_o3=0 OR v_o4=0)
         AND greatest(least(p_origin_x,v_target_x),least(v_x1,v_x2))
               <= least(greatest(p_origin_x,v_target_x),greatest(v_x1,v_x2))
         AND greatest(least(p_origin_y,v_target_y),least(v_y1,v_y2))
               <= least(greatest(p_origin_y,v_target_y),greatest(v_y1,v_y2)) THEN
        RETURN false;
      END IF;
    END LOOP;
    RETURN true;
  END IF;

  IF v_type IN ('magara','zindan') THEN
    IF coalesce(p_scene->>'width','') !~ '^[0-9]{1,3}$'
       OR coalesce(p_scene->>'height','') !~ '^[0-9]{1,3}$'
       OR jsonb_typeof(p_scene #> '{geometry,grid}') IS DISTINCT FROM 'array' THEN
      RAISE EXCEPTION 'S02_AREA_CONE_SIGHT_DATA_UNAVAILABLE';
    END IF;
    v_width:=(p_scene->>'width')::integer;
    v_height:=(p_scene->>'height')::integer;
    IF p_target_cell_x<0 OR p_target_cell_y<0
       OR p_target_cell_x>=v_width OR p_target_cell_y>=v_height
       OR p_origin_x<0 OR p_origin_y<0
       OR p_origin_x>v_width OR p_origin_y>v_height THEN
      RETURN false;
    END IF;
    v_steps:=greatest(1,ceil(greatest(abs(v_dx),abs(v_dy))*4)::integer);
    IF v_steps>1 THEN
      FOR v_i IN 1..v_steps-1 LOOP
        v_t:=v_i::double precision/v_steps;
        v_x:=p_origin_x+v_dx*v_t;
        v_y:=p_origin_y+v_dy*v_t;
        v_cell_x:=floor(v_x)::integer;
        v_cell_y:=floor(v_y)::integer;
        IF v_cell_x<0 OR v_cell_y<0 OR v_cell_x>=v_width OR v_cell_y>=v_height THEN
          RETURN false;
        END IF;
        v_row:=p_scene #>> ARRAY['geometry','grid',v_cell_y::text];
        IF v_row IS NULL OR char_length(v_row)<>v_width THEN
          RAISE EXCEPTION 'S02_AREA_CONE_SIGHT_DATA_UNAVAILABLE';
        END IF;
        IF substr(v_row,v_cell_x+1,1) NOT IN ('.',',') THEN
          RETURN false;
        END IF;
      END LOOP;
    END IF;
    RETURN true;
  END IF;

  -- Forest obstacles are opaque circular trees and rocks.
  IF jsonb_typeof(coalesce(p_scene #> '{geometry,trees}','[]'::jsonb)) IS DISTINCT FROM 'array'
     OR jsonb_typeof(coalesce(p_scene #> '{geometry,rocks}','[]'::jsonb)) IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_AREA_CONE_SIGHT_DATA_UNAVAILABLE';
  END IF;
  FOR v_obstacle IN
    SELECT value
      FROM jsonb_array_elements(
        coalesce(p_scene #> '{geometry,trees}','[]'::jsonb)
        ||coalesce(p_scene #> '{geometry,rocks}','[]'::jsonb)
      ) AS obstacle(value)
  LOOP
    IF coalesce(v_obstacle->>'x','') !~ '^-?[0-9]+([.][0-9]+)?$'
       OR coalesce(v_obstacle->>'y','') !~ '^-?[0-9]+([.][0-9]+)?$'
       OR coalesce(v_obstacle->>'r','') !~ '^[0-9]+([.][0-9]+)?$' THEN
      RAISE EXCEPTION 'S02_AREA_CONE_SIGHT_DATA_UNAVAILABLE';
    END IF;
    v_obstacle_x:=(v_obstacle->>'x')::double precision;
    v_obstacle_y:=(v_obstacle->>'y')::double precision;
    v_radius:=(v_obstacle->>'r')::double precision;
    v_projection:=greatest(0,least(1,
      ((v_obstacle_x-p_origin_x)*v_dx+(v_obstacle_y-p_origin_y)*v_dy)
      /nullif(v_len2,0)
    ));
    v_near_x:=p_origin_x+v_projection*v_dx;
    v_near_y:=p_origin_y+v_projection*v_dy;
    IF power(v_obstacle_x-v_near_x,2)+power(v_obstacle_y-v_near_y,2)<power(v_radius,2) THEN
      RETURN false;
    END IF;
  END LOOP;
  RETURN true;
END;
$fn$;

ALTER FUNCTION gm_scene.area_line_of_effect_from_origin_2014(jsonb,integer,integer,integer,integer)
  OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.area_line_of_effect_from_origin_2014(jsonb,integer,integer,integer,integer)
  FROM PUBLIC,anon,authenticated,service_role;


CREATE OR REPLACE FUNCTION gm_s02.scene_self_cone_target_ids_2014(
  p_room_id uuid,
  p_encounter_id uuid,
  p_caster_actor_id text,
  p_length_cells integer,
  p_direction text,
  p_origin_x integer,
  p_origin_y integer
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,gm_scene,gm_combat,gm_s02
AS $fn$
DECLARE
  v_candidates jsonb;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_caster gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_caster_token jsonb;
  v_target_token jsonb;
  v_caster_x integer;
  v_caster_y integer;
  v_target_x integer;
  v_target_y integer;
  v_caster_size integer;
  v_target_size integer;
  v_origin_x double precision;
  v_origin_y double precision;
  v_actor_id text;
  v_cell_x integer;
  v_cell_y integer;
  v_in_cone boolean;
  v_line_of_effect boolean;
  v_open boolean;
  v_target_ids text[]:=ARRAY[]::text[];
BEGIN
  IF p_room_id IS NULL OR p_encounter_id IS NULL
     OR coalesce(btrim(p_caster_actor_id),'')=''
     OR p_length_cells IS NULL OR p_length_cells NOT BETWEEN 1 AND 12
     OR p_direction IS NULL
     OR p_direction NOT IN ('north','north_east','east','south_east',
                             'south','south_west','west','north_west')
     OR p_origin_x IS NULL OR p_origin_y IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_CONE_INPUT_INVALID');
  END IF;

  -- Reuse the existing exact-roster and scene-contract validator, but do not reuse its
  -- token-centre LOS candidate set: the GM-selected cone origin may differ from token centre.
  v_candidates:=gm_s02.scene_self_area_target_ids_2014(
    p_room_id,p_encounter_id,p_caster_actor_id,12,true
  );
  IF v_candidates->>'status' IS DISTINCT FROM 'ready' THEN
    RETURN v_candidates;
  END IF;
  IF jsonb_typeof(v_candidates->'target_actor_ids') IS DISTINCT FROM 'array'
     OR coalesce(v_candidates->>'scene_revision','') !~ '^[1-9][0-9]*$' THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_CONE_CANDIDATE_SET_INVALID');
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=p_room_id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.revision IS DISTINCT FROM (v_candidates->>'scene_revision')::bigint
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM p_encounter_id::text THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_SCENE_CONE_SCENE_REVISION_CHANGED');
  END IF;

  SELECT * INTO v_caster
    FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_caster_actor_id;
  IF NOT FOUND OR v_caster.actor_type NOT IN ('player','npc') THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_CONE_CASTER_NOT_IN_ROSTER');
  END IF;

  SELECT entity.value INTO v_caster_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
   WHERE entity.value->>'actorId'=p_caster_actor_id;
  IF coalesce(v_caster_token->>'x','') !~ '^[0-9]{1,3}$'
     OR coalesce(v_caster_token->>'y','') !~ '^[0-9]{1,3}$'
     OR (v_caster.actor_type='player' AND v_caster_token->>'kind'<>'pc')
     OR (v_caster.actor_type='npc' AND v_caster_token->>'kind'='pc') THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_CONE_CASTER_TOKEN_INVALID');
  END IF;

  v_caster_x:=(v_caster_token->>'x')::integer;
  v_caster_y:=(v_caster_token->>'y')::integer;
  v_caster_size:=gm_s02.scene_grid_footprint_cells_2014(v_caster.actor_type,v_caster.sheet_snapshot);
  IF v_caster_size IS NULL OR v_caster_size NOT BETWEEN 1 AND 4 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_CONE_CASTER_SIZE_INVALID');
  END IF;

  -- DMG 2014 p.251: the area origin is a selected square-grid intersection.
  -- The GM supplies an integer grid point within the caster's occupied footprint.
  IF p_origin_x NOT BETWEEN v_caster_x AND v_caster_x+v_caster_size
     OR p_origin_y NOT BETWEEN v_caster_y AND v_caster_y+v_caster_size THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_CONE_ORIGIN_OUTSIDE_CASTER_SPACE',
      'scene_revision',v_scene.revision);
  END IF;
  v_origin_x:=p_origin_x::double precision;
  v_origin_y:=p_origin_y::double precision;

  FOR v_actor_id IN
    SELECT combatant.actor_id
      FROM gm_combat.combatant_states combatant
     WHERE combatant.room_id=p_room_id
       AND combatant.encounter_id=p_encounter_id
       AND combatant.actor_type IN ('player','npc')
       AND combatant.actor_id<>p_caster_actor_id
     ORDER BY combatant.actor_id
  LOOP
    SELECT * INTO v_target
      FROM gm_combat.combatant_states
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id
       AND actor_id=v_actor_id;
    IF NOT FOUND OR v_target.actor_type NOT IN ('player','npc') THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_CONE_TARGET_NOT_IN_ROSTER',
        'actor_id',v_actor_id);
    END IF;

    SELECT entity.value INTO v_target_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_actor_id;
    IF coalesce(v_target_token->>'x','') !~ '^[0-9]{1,3}$'
       OR coalesce(v_target_token->>'y','') !~ '^[0-9]{1,3}$'
       OR (v_target.actor_type='player' AND v_target_token->>'kind'<>'pc')
       OR (v_target.actor_type='npc' AND v_target_token->>'kind'='pc') THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_CONE_TARGET_TOKEN_INVALID',
        'actor_id',v_actor_id);
    END IF;

    v_target_x:=(v_target_token->>'x')::integer;
    v_target_y:=(v_target_token->>'y')::integer;
    v_target_size:=gm_s02.scene_grid_footprint_cells_2014(v_target.actor_type,v_target.sheet_snapshot);
    IF v_target_size IS NULL OR v_target_size NOT BETWEEN 1 AND 4 THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_CONE_TARGET_SIZE_INVALID',
        'actor_id',v_actor_id);
    END IF;

    BEGIN
      v_open:=gm_scene.movement_cell_open_2014(
        p_room_id,p_encounter_id,v_scene.scene_json,v_target_x,v_target_y,v_target_size,v_actor_id
      );
    EXCEPTION WHEN OTHERS THEN
      RETURN jsonb_build_object('status','rejected',
        'error_code','S02_SCENE_CONE_MOVEMENT_GEOMETRY_INVALID','actor_id',v_actor_id,
        'scene_revision',v_scene.revision);
    END;
    IF NOT coalesce(v_open,false) THEN
      RETURN jsonb_build_object('status','rejected',
        'error_code','S02_SCENE_CONE_TARGET_TOKEN_BLOCKED','actor_id',v_actor_id,
        'scene_revision',v_scene.revision);
    END IF;

    v_in_cone:=false;
    v_line_of_effect:=false;
    FOR v_cell_x IN v_target_x..v_target_x+v_target_size-1 LOOP
      FOR v_cell_y IN v_target_y..v_target_y+v_target_size-1 LOOP
        IF gm_s02.cone_cell_intersects_2014(
          v_origin_x,v_origin_y,v_cell_x,v_cell_y,p_length_cells,p_direction
        ) THEN
          v_in_cone:=true;
          BEGIN
            v_line_of_effect:=gm_scene.area_line_of_effect_from_origin_2014(
              v_scene.scene_json,p_origin_x,p_origin_y,v_cell_x,v_cell_y
            );
          EXCEPTION WHEN OTHERS THEN
            RETURN jsonb_build_object('status','rejected',
              'error_code','S02_SCENE_CONE_SIGHT_DATA_INVALID','actor_id',v_actor_id,
              'scene_revision',v_scene.revision);
          END;
          EXIT WHEN coalesce(v_line_of_effect,false);
        END IF;
      END LOOP;
      EXIT WHEN v_line_of_effect;
    END LOOP;

    IF v_in_cone AND v_line_of_effect THEN
      v_target_ids:=array_append(v_target_ids,v_actor_id);
    END IF;
  END LOOP;

  RETURN jsonb_build_object(
    'status','ready',
    'scene_revision',v_scene.revision,
    'target_actor_ids',to_jsonb(v_target_ids),
    'target_selection','server_scene_authoritative',
    'area_shape','cone',
    'area_direction',p_direction,
    'area_origin',jsonb_build_array(p_origin_x,p_origin_y),
    'area_length_cells',p_length_cells,
    'cone_grid_policy','origin_grid_intersection_positive_cell_overlap_with_origin_los_and_total_cover'
  );
END;
$fn$;

ALTER FUNCTION gm_s02.scene_self_cone_target_ids_2014(uuid,uuid,text,integer,text,integer,integer)
  OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.scene_self_cone_target_ids_2014(uuid,uuid,text,integer,text,integer,integer)
  FROM PUBLIC,anon,authenticated,service_role;

COMMIT;
