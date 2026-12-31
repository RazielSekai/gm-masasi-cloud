BEGIN;

-- Point-origin area geometry: a 2014 sphere is measured from its selected point.
-- Only opaque (total-cover) segments block area-effect lines; lesser cover modifies
-- Dexterity saves but does not remove a creature from the area.
CREATE OR REPLACE FUNCTION gm_scene.area_effect_path_clear_2014(
 p_scene jsonb,p_from_x integer,p_from_y integer,p_to_x integer,p_to_y integer
) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE SECURITY DEFINER
SET search_path=pg_catalog,gm_scene
AS $fn$
DECLARE
 v_segments jsonb; v_segment jsonb;
 v_ax double precision:=p_from_x+0.5; v_ay double precision:=p_from_y+0.5;
 v_dx double precision:=p_to_x-p_from_x; v_dy double precision:=p_to_y-p_from_y;
 v_sx double precision; v_sy double precision; v_sdx double precision; v_sdy double precision;
 v_denom double precision; v_t double precision; v_u double precision; v_cross double precision;
 v_t1 double precision; v_t2 double precision;
BEGIN
 IF NOT gm_scene.line_of_sight_clear_2014(p_scene,p_from_x,p_from_y,p_to_x,p_to_y) THEN
  RETURN false;
 END IF;
 v_segments:=p_scene #> '{geometry,coverSegments}';
 IF v_segments IS NULL THEN RETURN true; END IF;
 PERFORM gm_scene.validate_cover_segments_2014(p_scene);
 FOR v_segment IN
  SELECT value FROM jsonb_array_elements(v_segments) AS segment(value)
   WHERE value->>'level'='total'
 LOOP
  v_sx:=(v_segment->>'x1')::double precision;
  v_sy:=(v_segment->>'y1')::double precision;
  v_sdx:=(v_segment->>'x2')::double precision-v_sx;
  v_sdy:=(v_segment->>'y2')::double precision-v_sy;
  v_denom:=v_dx*v_sdy-v_dy*v_sdx;
  IF abs(v_dx)+abs(v_dy)<=0.000001 THEN CONTINUE; END IF;
  IF abs(v_denom)>0.0000001 THEN
   v_t:=((v_sx-v_ax)*v_sdy-(v_sy-v_ay)*v_sdx)/v_denom;
   v_u:=((v_sx-v_ax)*v_dy-(v_sy-v_ay)*v_dx)/v_denom;
   IF v_t>0.000001 AND v_t<0.999999 AND v_u>=-0.000001 AND v_u<=1.000001 THEN
    RETURN false;
   END IF;
  ELSE
   v_cross:=(v_sx-v_ax)*v_dy-(v_sy-v_ay)*v_dx;
   IF abs(v_cross)<=0.0000001 THEN
    IF abs(v_dx)>=abs(v_dy) AND abs(v_dx)>0.000001 THEN
     v_t1:=(v_sx-v_ax)/v_dx; v_t2:=(v_sx+v_sdx-v_ax)/v_dx;
     IF greatest(least(v_t1,v_t2),0.000001)<least(greatest(v_t1,v_t2),0.999999) THEN
      RETURN false;
     END IF;
    ELSIF abs(v_dy)>0.000001 THEN
     v_t1:=(v_sy-v_ay)/v_dy; v_t2:=(v_sy+v_sdy-v_ay)/v_dy;
     IF greatest(least(v_t1,v_t2),0.000001)<least(greatest(v_t1,v_t2),0.999999) THEN
      RETURN false;
     END IF;
    END IF;
   END IF;
  END IF;
 END LOOP;
 RETURN true;
END;
$fn$;
ALTER FUNCTION gm_scene.area_effect_path_clear_2014(jsonb,integer,integer,integer,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.area_effect_path_clear_2014(jsonb,integer,integer,integer,integer)
 FROM PUBLIC,anon,authenticated,service_role;

-- The point source is the centre of the supplied 5-foot grid cell. Cover is
-- evaluated from that source to only the target's occupied squares that lie
-- inside the sphere and have a clear area-effect line from the origin.
CREATE OR REPLACE FUNCTION gm_scene.cover_from_point_2014(
 p_room_id uuid,p_encounter_id uuid,p_origin_x integer,p_origin_y integer,
 p_radius_cells integer,p_target_actor_id text
) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=pg_catalog,gm_scene,gm_combat,gm_s02
AS $fn$
DECLARE
 v_scene gm_scene.room_scenes%ROWTYPE;
 v_target gm_combat.combatant_states%ROWTYPE;
 v_target_token jsonb;
 v_segments jsonb;
 v_segment jsonb;
 v_target_size integer;
 v_from_x double precision;
 v_from_y double precision;
 v_to_x double precision;
 v_to_y double precision;
 v_target_square_x double precision;
 v_target_square_y double precision;
 v_target_corner_x double precision;
 v_target_corner_y double precision;
 v_dx double precision;
 v_dy double precision;
 v_sx double precision;
 v_sy double precision;
 v_sdx double precision;
 v_sdy double precision;
 v_denom double precision;
 v_t double precision;
 v_u double precision;
 v_t1 double precision;
 v_t2 double precision;
 v_cross double precision;
 v_intersects boolean;
 v_segment_blocked_lines integer;
 v_segment_cap integer;
 v_segment_grid_level integer;
 v_segment_cover_level integer;
 v_candidate_level integer;
 v_candidate_blocked_lines integer;
 v_candidate_segment_level text;
 v_best_level integer:=4;
 v_best_blocked_lines integer:=4;
 v_best_segment_level text:='none';
 v_best_target_square_x double precision;
 v_best_target_square_y double precision;
 v_target_cell_x integer;
 v_target_cell_y integer;
 v_target_corner_index integer;
 v_candidate_count integer:=0;
 v_cover_level text:='none';
 v_bonus integer:=0;
BEGIN
 IF p_room_id IS NULL OR p_encounter_id IS NULL OR p_origin_x IS NULL OR p_origin_y IS NULL
    OR p_radius_cells NOT BETWEEN 1 AND 12 OR nullif(p_target_actor_id,'') IS NULL THEN
  RAISE EXCEPTION 'S02_COVER_POINT_INPUT_INVALID';
 END IF;
 SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=p_room_id;
 IF NOT FOUND OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
    OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM p_encounter_id::text THEN
  RETURN jsonb_build_object('status','no_scene','cover_level','none','ac_bonus',0,'dex_save_bonus',0,
    'sample_count',0,'ray_count',0,'candidate_count',0);
 END IF;
 IF p_origin_x<0 OR p_origin_y<0
    OR p_origin_x>=(v_scene.scene_json->>'width')::integer
    OR p_origin_y>=(v_scene.scene_json->>'height')::integer THEN
  RAISE EXCEPTION 'S02_COVER_POINT_OUT_OF_BOUNDS';
 END IF;
 v_segments:=v_scene.scene_json #> '{geometry,coverSegments}';
 IF v_segments IS NULL THEN
  RETURN jsonb_build_object('status','ok','cover_level','none','ac_bonus',0,'dex_save_bonus',0,
    'sample_count',0,'ray_count',0,'candidate_count',0);
 END IF;
 PERFORM gm_scene.validate_cover_segments_2014(v_scene.scene_json);
 IF jsonb_array_length(v_segments)=0 THEN
  RETURN jsonb_build_object('status','ok','cover_level','none','ac_bonus',0,'dex_save_bonus',0,
    'sample_count',0,'ray_count',0,'candidate_count',0);
 END IF;
 SELECT * INTO v_target FROM gm_combat.combatant_states
  WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_target_actor_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'S02_COVER_POINT_TARGET_NOT_FOUND'; END IF;
 SELECT value INTO v_target_token FROM jsonb_array_elements(coalesce(v_scene.scene_json->'entities','[]'::jsonb)) e(value)
  WHERE value->>'actorId'=p_target_actor_id;
 IF v_target_token IS NULL OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
    OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
  RAISE EXCEPTION 'S02_COVER_POINT_TOKEN_INVALID';
 END IF;
 v_target_size:=gm_s02.scene_grid_footprint_cells_2014(v_target.actor_type,v_target.sheet_snapshot);
 IF v_target_size IS NULL OR v_target_size NOT BETWEEN 1 AND 4 THEN
  RAISE EXCEPTION 'S02_COVER_POINT_TARGET_SIZE_INVALID';
 END IF;
 v_from_x:=p_origin_x::double precision+0.5;
 v_from_y:=p_origin_y::double precision+0.5;
 v_to_x:=(v_target_token->>'x')::double precision;
 v_to_y:=(v_target_token->>'y')::double precision;

 FOR v_target_cell_x IN 0..(v_target_size-1) LOOP
  FOR v_target_cell_y IN 0..(v_target_size-1) LOOP
   v_target_square_x:=v_to_x+v_target_cell_x;
   v_target_square_y:=v_to_y+v_target_cell_y;
   IF power((v_target_square_x+0.5)-(p_origin_x+0.5),2)
      +power((v_target_square_y+0.5)-(p_origin_y+0.5),2)>power(p_radius_cells,2)
      OR NOT gm_scene.area_effect_path_clear_2014(
        v_scene.scene_json,p_origin_x,p_origin_y,
        v_target_square_x::integer,v_target_square_y::integer
      ) THEN
    CONTINUE;
   END IF;
   v_candidate_count:=v_candidate_count+1;
   v_candidate_level:=0;
   v_candidate_blocked_lines:=0;
   v_candidate_segment_level:='none';
   FOR v_segment IN SELECT value FROM jsonb_array_elements(v_segments) AS segment(value)
   LOOP
    v_segment_blocked_lines:=0;
    FOR v_target_corner_index IN 0..3 LOOP
     CASE v_target_corner_index
      WHEN 0 THEN v_target_corner_x:=v_target_square_x;   v_target_corner_y:=v_target_square_y;
      WHEN 1 THEN v_target_corner_x:=v_target_square_x+1; v_target_corner_y:=v_target_square_y;
      WHEN 2 THEN v_target_corner_x:=v_target_square_x;   v_target_corner_y:=v_target_square_y+1;
      ELSE v_target_corner_x:=v_target_square_x+1;        v_target_corner_y:=v_target_square_y+1;
     END CASE;
     v_dx:=v_target_corner_x-v_from_x;
     v_dy:=v_target_corner_y-v_from_y;
     v_sx:=(v_segment->>'x1')::double precision;
     v_sy:=(v_segment->>'y1')::double precision;
     v_sdx:=(v_segment->>'x2')::double precision-v_sx;
     v_sdy:=(v_segment->>'y2')::double precision-v_sy;
     v_denom:=v_dx*v_sdy-v_dy*v_sdx;
     v_intersects:=false;
     IF abs(v_dx)+abs(v_dy)>0.000001 THEN
      IF abs(v_denom)>0.0000001 THEN
       v_t:=((v_sx-v_from_x)*v_sdy-(v_sy-v_from_y)*v_sdx)/v_denom;
       v_u:=((v_sx-v_from_x)*v_dy-(v_sy-v_from_y)*v_dx)/v_denom;
       v_intersects:=v_t>0.000001 AND v_t<0.999999 AND v_u>=-0.000001 AND v_u<=1.000001;
      ELSE
       v_cross:=(v_sx-v_from_x)*v_dy-(v_sy-v_from_y)*v_dx;
       IF abs(v_cross)<=0.0000001 THEN
        IF abs(v_dx)>=abs(v_dy) AND abs(v_dx)>0.000001 THEN
         v_t1:=(v_sx-v_from_x)/v_dx;
         v_t2:=(v_sx+v_sdx-v_from_x)/v_dx;
         v_intersects:=greatest(least(v_t1,v_t2),0.000001)<least(greatest(v_t1,v_t2),0.999999);
        ELSIF abs(v_dy)>0.000001 THEN
         v_t1:=(v_sy-v_from_y)/v_dy;
         v_t2:=(v_sy+v_sdy-v_from_y)/v_dy;
         v_intersects:=greatest(least(v_t1,v_t2),0.000001)<least(greatest(v_t1,v_t2),0.999999);
        END IF;
       END IF;
      END IF;
     END IF;
     IF v_intersects THEN v_segment_blocked_lines:=v_segment_blocked_lines+1; END IF;
    END LOOP;
    IF v_segment_blocked_lines>0 THEN
     v_segment_grid_level:=CASE WHEN v_segment_blocked_lines>=3 THEN 2 ELSE 1 END;
     IF v_segment_blocked_lines=4 AND v_segment->>'level'='total' THEN v_segment_grid_level:=3; END IF;
     v_segment_cap:=CASE v_segment->>'level'
      WHEN 'half' THEN 1 WHEN 'three_quarters' THEN 2 WHEN 'total' THEN 3 ELSE 0 END;
     v_segment_cover_level:=least(v_segment_grid_level,v_segment_cap);
     IF v_segment_cover_level>v_candidate_level
        OR (v_segment_cover_level=v_candidate_level AND v_segment_cover_level>0
            AND v_segment_blocked_lines<v_candidate_blocked_lines) THEN
      v_candidate_level:=v_segment_cover_level;
      v_candidate_blocked_lines:=v_segment_blocked_lines;
      v_candidate_segment_level:=v_segment->>'level';
     END IF;
    END IF;
   END LOOP;
   IF v_candidate_level<v_best_level
      OR (v_candidate_level=v_best_level AND v_candidate_blocked_lines<v_best_blocked_lines) THEN
    v_best_level:=v_candidate_level;
    v_best_blocked_lines:=v_candidate_blocked_lines;
    v_best_segment_level:=v_candidate_segment_level;
    v_best_target_square_x:=v_target_square_x;
    v_best_target_square_y:=v_target_square_y;
   END IF;
  END LOOP;
 END LOOP;
 IF v_candidate_count=0 THEN
  RETURN jsonb_build_object('status','total_cover','cover_level','total','ac_bonus',0,'dex_save_bonus',0,
    'sample_count',0,'ray_count',4,'candidate_count',0);
 END IF;
 v_cover_level:=CASE v_best_level WHEN 1 THEN 'half' WHEN 2 THEN 'three_quarters' WHEN 3 THEN 'total' ELSE 'none' END;
 v_bonus:=CASE v_best_level WHEN 1 THEN 2 WHEN 2 THEN 5 ELSE 0 END;
 RETURN jsonb_build_object('status','ok','cover_level',v_cover_level,'ac_bonus',v_bonus,'dex_save_bonus',v_bonus,
  'sample_count',4,'ray_count',4,'blocked_lines',v_best_blocked_lines,'cover_segment_level',v_best_segment_level,
  'source_point',jsonb_build_array(v_from_x,v_from_y),
  'target_square',jsonb_build_array(v_best_target_square_x,v_best_target_square_y),
  'candidate_count',v_candidate_count);
END;
$fn$;
ALTER FUNCTION gm_scene.cover_from_point_2014(uuid,uuid,integer,integer,integer,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.cover_from_point_2014(uuid,uuid,integer,integer,integer,text)
 FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION gm_s02.scene_point_sphere_area_target_ids_2014(
 p_room_id uuid,p_encounter_id uuid,p_caster_actor_id text,p_origin_x integer,p_origin_y integer,
 p_radius_cells integer,p_range_cells integer,p_exclude_caster boolean
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,gm_scene,gm_combat,gm_s02
AS $fn$
DECLARE
 v_scene gm_scene.room_scenes%ROWTYPE;
 v_count integer;
 v_tokens integer;
 v_distinct integer;
 v_actor_id text;
 v_targets text[]:=ARRAY[]::text[];
 v_caster gm_combat.combatant_states%ROWTYPE;
 v_target gm_combat.combatant_states%ROWTYPE;
 v_caster_token jsonb;
 v_target_token jsonb;
 v_caster_size integer;
 v_target_size integer;
 v_caster_x integer;
 v_caster_y integer;
 v_target_x integer;
 v_target_y integer;
 v_from_x integer;
 v_from_y integer;
 v_to_x integer;
 v_to_y integer;
 v_gap integer;
 v_min_gap integer;
 v_in_area boolean;
 v_path boolean;
 v_open boolean;
 v_cover jsonb;
BEGIN
 IF p_room_id IS NULL OR p_encounter_id IS NULL OR nullif(btrim(p_caster_actor_id),'') IS NULL
    OR p_origin_x IS NULL OR p_origin_y IS NULL OR p_radius_cells NOT BETWEEN 1 AND 12
    OR p_range_cells NOT BETWEEN 1 AND 60 OR p_exclude_caster IS NULL THEN
  RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_POINT_AREA_INPUT_INVALID');
 END IF;
 SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=p_room_id FOR SHARE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_POINT_AREA_NO_SCENE'); END IF;
 IF v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM p_encounter_id::text THEN
  RETURN jsonb_build_object('status','conflict','error_code','S02_SCENE_POINT_AREA_ENCOUNTER_MISMATCH','scene_revision',v_scene.revision);
 END IF;
 IF v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
    OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array'
    OR coalesce(v_scene.scene_json->>'type','') NOT IN ('orman','magara','han','zindan')
    OR coalesce(v_scene.scene_json->>'width','') !~ '^[0-9]{1,3}$'
    OR coalesce(v_scene.scene_json->>'height','') !~ '^[0-9]{1,3}$' THEN
  RETURN jsonb_build_object('status','unsupported','error_code','S02_SCENE_POINT_AREA_GEOMETRY_UNSUPPORTED',
   'scene_type',v_scene.scene_json->>'type','scene_revision',v_scene.revision);
 END IF;
 IF p_origin_x<0 OR p_origin_y<0 OR p_origin_x>=(v_scene.scene_json->>'width')::integer
    OR p_origin_y>=(v_scene.scene_json->>'height')::integer THEN
  RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_POINT_AREA_ORIGIN_OUT_OF_BOUNDS','scene_revision',v_scene.revision);
 END IF;
 SELECT count(*) INTO v_count FROM gm_combat.combatant_states
  WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_type IN ('player','npc');
 SELECT count(*) INTO v_tokens FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
  WHERE nullif(btrim(e.value->>'actorId'),'') IS NOT NULL;
 SELECT count(DISTINCT e.value->>'actorId') INTO v_distinct FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
  WHERE nullif(btrim(e.value->>'actorId'),'') IS NOT NULL;
 IF v_count<1 OR v_tokens<>v_count OR v_distinct<>v_tokens
    OR EXISTS (
      SELECT 1 FROM gm_combat.combatant_states c
       WHERE c.room_id=p_room_id AND c.encounter_id=p_encounter_id AND c.actor_type IN ('player','npc')
         AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
                          WHERE e.value->>'actorId'=c.actor_id)
    )
    OR EXISTS (
      SELECT 1 FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE nullif(btrim(e.value->>'actorId'),'') IS NOT NULL
         AND NOT EXISTS (SELECT 1 FROM gm_combat.combatant_states c
                          WHERE c.room_id=p_room_id AND c.encounter_id=p_encounter_id
                            AND c.actor_id=e.value->>'actorId' AND c.actor_type IN ('player','npc'))
    ) THEN
  RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_POINT_AREA_ROSTER_NOT_EXACT','scene_revision',v_scene.revision);
 END IF;
 SELECT * INTO v_caster FROM gm_combat.combatant_states
  WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_caster_actor_id;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_POINT_AREA_CASTER_NOT_IN_ROSTER','scene_revision',v_scene.revision); END IF;
 SELECT value INTO v_caster_token FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
  WHERE value->>'actorId'=p_caster_actor_id;
 IF v_caster_token IS NULL OR coalesce(v_caster_token->>'x','') !~ '^[0-9]{1,3}$'
    OR coalesce(v_caster_token->>'y','') !~ '^[0-9]{1,3}$'
    OR (v_caster.actor_type='player' AND v_caster_token->>'kind'<>'pc')
    OR (v_caster.actor_type='npc' AND v_caster_token->>'kind'='pc') THEN
  RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_POINT_AREA_CASTER_TOKEN_INVALID','scene_revision',v_scene.revision);
 END IF;
 v_caster_x:=(v_caster_token->>'x')::integer;
 v_caster_y:=(v_caster_token->>'y')::integer;
 v_caster_size:=gm_s02.scene_grid_footprint_cells_2014(v_caster.actor_type,v_caster.sheet_snapshot);
 IF v_caster_size IS NULL OR v_caster_size NOT BETWEEN 1 AND 4 THEN
  RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_POINT_AREA_CASTER_SIZE_INVALID','scene_revision',v_scene.revision);
 END IF;
 BEGIN
  v_open:=gm_scene.movement_cell_open_2014(p_room_id,p_encounter_id,v_scene.scene_json,
    v_caster_x,v_caster_y,v_caster_size,p_caster_actor_id);
 EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_POINT_AREA_MOVEMENT_GEOMETRY_INVALID','scene_revision',v_scene.revision);
 END;
 IF NOT coalesce(v_open,false) THEN
  RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_POINT_AREA_CASTER_BLOCKED','scene_revision',v_scene.revision);
 END IF;

 -- Grid distance is measured between the nearest occupied square centres.
 v_min_gap:=99999;
 v_path:=false;
 FOR v_from_x IN v_caster_x..v_caster_x+v_caster_size-1 LOOP
  FOR v_from_y IN v_caster_y..v_caster_y+v_caster_size-1 LOOP
   v_gap:=greatest(abs(p_origin_x-v_from_x),abs(p_origin_y-v_from_y));
   v_min_gap:=least(v_min_gap,v_gap);
   IF v_gap<=p_range_cells
      AND gm_scene.area_effect_path_clear_2014(v_scene.scene_json,v_from_x,v_from_y,p_origin_x,p_origin_y) THEN
    v_path:=true;
   END IF;
  END LOOP;
 END LOOP;
 IF NOT v_path THEN
  RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_POINT_AREA_ORIGIN_NOT_REACHABLE',
    'distance_cells',v_min_gap,'range_cells',p_range_cells,'scene_revision',v_scene.revision);
 END IF;

 FOR v_actor_id IN SELECT actor_id FROM gm_combat.combatant_states
  WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_type IN ('player','npc') ORDER BY actor_id
 LOOP
  IF p_exclude_caster AND v_actor_id=p_caster_actor_id THEN CONTINUE; END IF;
  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_actor_id;
  SELECT value INTO v_target_token FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE value->>'actorId'=v_actor_id;
  IF v_target_token IS NULL OR coalesce(v_target_token->>'x','') !~ '^[0-9]{1,3}$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]{1,3}$'
     OR (v_target.actor_type='player' AND v_target_token->>'kind'<>'pc')
     OR (v_target.actor_type='npc' AND v_target_token->>'kind'='pc') THEN
   RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_POINT_AREA_TARGET_TOKEN_INVALID',
     'actor_id',v_actor_id,'scene_revision',v_scene.revision);
  END IF;
  v_target_x:=(v_target_token->>'x')::integer;
  v_target_y:=(v_target_token->>'y')::integer;
  v_target_size:=gm_s02.scene_grid_footprint_cells_2014(v_target.actor_type,v_target.sheet_snapshot);
  IF v_target_size IS NULL OR v_target_size NOT BETWEEN 1 AND 4 THEN
   RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_POINT_AREA_TARGET_SIZE_INVALID','actor_id',v_actor_id,'scene_revision',v_scene.revision);
  END IF;
  BEGIN
   v_open:=gm_scene.movement_cell_open_2014(p_room_id,p_encounter_id,v_scene.scene_json,
     v_target_x,v_target_y,v_target_size,v_actor_id);
  EXCEPTION WHEN OTHERS THEN
   RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_POINT_AREA_MOVEMENT_GEOMETRY_INVALID',
     'actor_id',v_actor_id,'scene_revision',v_scene.revision);
  END;
  IF NOT coalesce(v_open,false) THEN
   RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_POINT_AREA_TARGET_BLOCKED',
     'actor_id',v_actor_id,'scene_revision',v_scene.revision);
  END IF;

  v_in_area:=false;
  FOR v_to_x IN v_target_x..v_target_x+v_target_size-1 LOOP
   FOR v_to_y IN v_target_y..v_target_y+v_target_size-1 LOOP
    IF power((v_to_x+0.5)-(p_origin_x+0.5),2)
       +power((v_to_y+0.5)-(p_origin_y+0.5),2)<=power(p_radius_cells,2)
       AND gm_scene.area_effect_path_clear_2014(v_scene.scene_json,p_origin_x,p_origin_y,v_to_x,v_to_y) THEN
     v_in_area:=true;
    END IF;
   END LOOP;
  END LOOP;
  IF v_in_area THEN
   BEGIN
    v_cover:=gm_scene.cover_from_point_2014(p_room_id,p_encounter_id,p_origin_x,p_origin_y,p_radius_cells,v_actor_id);
   EXCEPTION WHEN OTHERS THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_POINT_AREA_COVER_DATA_INVALID',
      'actor_id',v_actor_id,'scene_revision',v_scene.revision);
   END;
   IF v_cover->>'status' IS DISTINCT FROM 'ok'
      OR coalesce(v_cover->>'cover_level','') NOT IN ('none','half','three_quarters','total') THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_POINT_AREA_COVER_DATA_INVALID',
      'actor_id',v_actor_id,'scene_revision',v_scene.revision);
   END IF;
   IF v_cover->>'cover_level' IS DISTINCT FROM 'total' THEN
    v_targets:=array_append(v_targets,v_actor_id);
   END IF;
  END IF;
 END LOOP;
 IF cardinality(v_targets)>100 THEN
  RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_POINT_AREA_TARGET_LIMIT_EXCEEDED','scene_revision',v_scene.revision);
 END IF;
 RETURN jsonb_build_object('status','ready','scene_revision',v_scene.revision,
  'target_actor_ids',to_jsonb(v_targets),'target_selection','server_scene_authoritative',
  'area_origin',jsonb_build_object('kind','point','x',p_origin_x,'y',p_origin_y,'radius_cells',p_radius_cells),
  'distance_rule','2014_5ft_grid_cell_centres','line_of_effect','total_cover_blocks_point_area');
END;
$fn$;
ALTER FUNCTION gm_s02.scene_point_sphere_area_target_ids_2014(uuid,uuid,text,integer,integer,integer,integer,boolean) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.scene_point_sphere_area_target_ids_2014(uuid,uuid,text,integer,integer,integer,integer,boolean)
 FROM PUBLIC,anon,authenticated,service_role;


DO $point_origin_rpc_v2$
DECLARE
 v_definition text;
 v_old text;
 v_new text;
BEGIN
 v_definition:=pg_get_functiondef(
  'public.s02_roll_gm_spell_area_save_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text)'::regprocedure
 );
 v_old:='CREATE OR REPLACE FUNCTION public.s02_roll_gm_spell_area_save_v1(';
 v_new:='CREATE OR REPLACE FUNCTION public.s02_roll_gm_spell_area_save_v2(';
 IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'S02_AREA_SAVE_V1_DEFINITION_NOT_FOUND'; END IF;
 v_definition:=replace(v_definition,v_old,v_new);
 v_old:='p_operation_id uuid, p_request_digest text)';
 v_new:='p_operation_id uuid, p_request_digest text, p_area_origin_x integer, p_area_origin_y integer)';
 IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'S02_AREA_SAVE_V2_SIGNATURE_PATCH_FAILED'; END IF;
 v_definition:=replace(v_definition,v_old,v_new);

 v_old:='  v_area_exclude_caster boolean;';
 v_new:='  v_area_exclude_caster boolean;'||E'\n'
        ||'  v_area_range_feet integer;'||E'\n'
        ||'  v_area_range_cells integer;';
 IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'S02_AREA_SAVE_V2_DECLARATION_PATCH_FAILED'; END IF;
 v_definition:=replace(v_definition,v_old,v_new);

 v_old:='     OR p_expected_scene_revision IS NULL OR p_expected_scene_revision<1';
 v_new:=v_old||E'\n'
        ||'     OR ((p_area_origin_x IS NULL) <> (p_area_origin_y IS NULL))';
 IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'S02_AREA_SAVE_V2_ORIGIN_PAIR_GUARD_PATCH_FAILED'; END IF;
 v_definition:=replace(v_definition,v_old,v_new);

 v_old:='    ELSIF v_effect->''target''->''area''->>''kind''=''special''';
 v_new:='    ELSIF v_effect->''target''->''area''->>''kind''=''point'''||E'\n'
        ||'       AND v_effect->''target''->''area''->>''shape''=''sphere'''||E'\n'
        ||'       AND v_effect->''target''->''area''->''area_size''->>''unit''=''feet'''||E'\n'
        ||'       AND coalesce(v_effect->''target''->''area''->''area_size''->>''radius'','''') ~ ''^[1-9][0-9]?$'''||E'\n'
        ||'       AND v_effect->''target''->''range''->>''unit''=''feet'''||E'\n'
        ||'       AND coalesce(v_effect->''target''->''range''->>''distance'','''') ~ ''^[1-9][0-9]{0,2}$'' THEN'||E'\n'
        ||'      v_area_radius_feet:=(v_effect->''target''->''area''->''area_size''->>''radius'')::integer;'||E'\n'
        ||'      v_area_range_feet:=(v_effect->''target''->''range''->>''distance'')::integer;'||E'\n'
        ||'      v_area_exclude_caster:=coalesce((v_effect->''details''->>''caster_excluded'')::boolean,false);'||E'\n'
        ||v_old;
 IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'S02_AREA_SAVE_V2_POINT_SHAPE_PATCH_FAILED'; END IF;
 v_definition:=replace(v_definition,v_old,v_new);

 v_old:='    v_scene_targets:=gm_s02.scene_self_area_target_ids_2014('||E'\n'
        ||'      p_room_id,p_encounter_id,p_caster_member_id::text,v_area_radius_cells,v_area_exclude_caster'||E'\n'
        ||'    );';
 v_new:='    IF v_effect->''target''->''area''->>''kind''=''point'' THEN'||E'\n'
        ||'      IF p_area_origin_x IS NULL OR p_area_origin_y IS NULL'||E'\n'
        ||'         OR v_area_range_feet IS NULL OR v_area_range_feet NOT BETWEEN 5 AND 300'||E'\n'
        ||'         OR mod(v_area_range_feet,5)<>0 THEN'||E'\n'
        ||'        RETURN jsonb_build_object(''status'',''rejected'',''error_code'',''S02_SPELL_AREA_ORIGIN_REQUIRED'');'||E'\n'
        ||'      END IF;'||E'\n'
        ||'      v_area_range_cells:=v_area_range_feet/5;'||E'\n'
        ||'      v_scene_targets:=gm_s02.scene_point_sphere_area_target_ids_2014('||E'\n'
        ||'        p_room_id,p_encounter_id,p_caster_member_id::text,p_area_origin_x,p_area_origin_y,'||E'\n'
        ||'        v_area_radius_cells,v_area_range_cells,v_area_exclude_caster'||E'\n'
        ||'      );'||E'\n'
        ||'    ELSE'||E'\n'
        ||'      IF p_area_origin_x IS NOT NULL OR p_area_origin_y IS NOT NULL THEN'||E'\n'
        ||'        RETURN jsonb_build_object(''status'',''rejected'',''error_code'',''S02_SPELL_AREA_ORIGIN_UNEXPECTED'');'||E'\n'
        ||'      END IF;'||E'\n'
        ||'      v_scene_targets:=gm_s02.scene_self_area_target_ids_2014('||E'\n'
        ||'        p_room_id,p_encounter_id,p_caster_member_id::text,v_area_radius_cells,v_area_exclude_caster'||E'\n'
        ||'      );'||E'\n'
        ||'    END IF;';
 IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'S02_AREA_SAVE_V2_TARGET_HELPER_PATCH_FAILED'; END IF;
 v_definition:=replace(v_definition,v_old,v_new);

 v_old:='        v_cover:=gm_scene.cover_between_actors_2014('||E'\n'
        ||'          p_room_id,p_encounter_id,p_caster_member_id::text,v_target_id'||E'\n'
        ||'        );';
 v_new:='        IF p_area_origin_x IS NOT NULL AND p_area_origin_y IS NOT NULL THEN'||E'\n'
        ||'          v_cover:=gm_scene.cover_from_point_2014('||E'\n'
        ||'            p_room_id,p_encounter_id,p_area_origin_x,p_area_origin_y,v_area_radius_cells,v_target_id'||E'\n'
        ||'          );'||E'\n'
        ||'        ELSE'||E'\n'
        ||'          v_cover:=gm_scene.cover_between_actors_2014('||E'\n'
        ||'            p_room_id,p_encounter_id,p_caster_member_id::text,v_target_id'||E'\n'
        ||'          );'||E'\n'
        ||'        END IF;';
 IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'S02_AREA_SAVE_V2_COVER_HELPER_PATCH_FAILED'; END IF;
 v_definition:=replace(v_definition,v_old,v_new);

 v_old:='    ''target_selection'',''server_scene_authoritative'','||E'\n';
 v_new:=v_old||'    ''area_origin'',CASE WHEN p_area_origin_x IS NULL THEN NULL ELSE jsonb_build_object(''kind'',''point'',''x'',p_area_origin_x,''y'',p_area_origin_y,''radius_cells'',v_area_radius_cells) END,'||E'\n';
 IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'S02_AREA_SAVE_V2_RESULT_ORIGIN_PATCH_FAILED'; END IF;
 v_definition:=replace(v_definition,v_old,v_new);

 EXECUTE v_definition;
END;
$point_origin_rpc_v2$;

ALTER FUNCTION public.s02_roll_gm_spell_area_save_v2(
 uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text,integer,integer
) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_roll_gm_spell_area_save_v2(
 uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text,integer,integer
) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_spell_area_save_v2(
 uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text,integer,integer
) TO service_role;
NOTIFY pgrst,'reload schema';

COMMIT;
