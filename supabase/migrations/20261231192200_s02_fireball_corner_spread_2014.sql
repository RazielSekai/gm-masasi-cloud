BEGIN;

-- Fireball is the explicit 2014 area-spell exception: its fire spreads around
-- corners. Build a server-owned four-neighbour reachability set inside the
-- 20-foot sphere. Each crossed cell edge is checked against the same immutable
-- wall/total-cover geometry used by the existing point-area contract.
-- Fireball flood-fill walks between cell centres. The general LOS helper accepts
-- grid coordinates at its own boundary contract; for Han wall segments, check
-- the actual centre-to-centre edge directly so a wall on x/y cell borders cannot
-- be skipped when a neighbouring cell index is used.
CREATE OR REPLACE FUNCTION gm_scene.fireball_cell_edge_clear_2014(
  p_scene jsonb,
  p_from_x integer,
  p_from_y integer,
  p_to_x integer,
  p_to_y integer
) RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
SECURITY DEFINER
SET search_path=pg_catalog,gm_scene
AS $fn$
DECLARE
  v_type text:=coalesce(p_scene->>'type','');
  v_walls jsonb;
  v_wall jsonb;
  v_segments jsonb;
  v_segment jsonb;
  v_ax double precision:=p_from_x+0.5;
  v_ay double precision:=p_from_y+0.5;
  v_dx double precision:=p_to_x-p_from_x;
  v_dy double precision:=p_to_y-p_from_y;
  v_sx double precision;
  v_sy double precision;
  v_sdx double precision;
  v_sdy double precision;
  v_denom double precision;
  v_t double precision;
  v_u double precision;
  v_cross double precision;
  v_t1 double precision;
  v_t2 double precision;
BEGIN
  IF jsonb_typeof(p_scene) IS DISTINCT FROM 'object'
     OR p_from_x IS NULL OR p_from_y IS NULL OR p_to_x IS NULL OR p_to_y IS NULL
     OR abs(p_to_x-p_from_x)+abs(p_to_y-p_from_y)<>1 THEN
    RETURN false;
  END IF;

  -- Forest and cave/dungeon geometries keep their established fail-closed LOS
  -- rules. Han walls are continuous segments and require centre-based edge tests.
  IF v_type<>'han' THEN
    RETURN gm_scene.area_effect_path_clear_2014(
      p_scene,p_from_x,p_from_y,p_to_x,p_to_y
    );
  END IF;

  v_walls:=p_scene #> '{geometry,walls}';
  IF jsonb_typeof(v_walls) IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_FIREBALL_HAN_WALL_GEOMETRY_INVALID';
  END IF;

  FOR v_wall IN SELECT value FROM jsonb_array_elements(v_walls) AS wall(value)
  LOOP
    IF jsonb_typeof(v_wall) IS DISTINCT FROM 'array'
       OR jsonb_array_length(v_wall)<>4
       OR coalesce(v_wall->>0,'') !~ '^-?[0-9]+([.][0-9]+)?
  p_scene jsonb,
  p_origin_x integer,
  p_origin_y integer,
  p_radius_cells integer
) RETURNS jsonb
LANGUAGE plpgsql
IMMUTABLE
SECURITY DEFINER
SET search_path=pg_catalog,gm_scene
AS $fn$
DECLARE
  v_width integer;
  v_height integer;
  v_cells jsonb;
BEGIN
  IF jsonb_typeof(p_scene) IS DISTINCT FROM 'object'
     OR p_scene #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR coalesce(p_scene->>'type','') NOT IN ('orman','magara','han','zindan')
     OR coalesce(p_scene->>'width','') !~ '^[0-9]{1,3}$'
     OR coalesce(p_scene->>'height','') !~ '^[0-9]{1,3}$'
     OR p_origin_x IS NULL OR p_origin_y IS NULL
     OR p_radius_cells IS NULL OR p_radius_cells NOT BETWEEN 1 AND 12 THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_FIREBALL_SPREAD_SCENE_ORIGIN_INVALID');
  END IF;

  v_width:=(p_scene->>'width')::integer;
  v_height:=(p_scene->>'height')::integer;
  IF v_width NOT BETWEEN 1 AND 999 OR v_height NOT BETWEEN 1 AND 999
     OR p_origin_x<0 OR p_origin_y<0 OR p_origin_x>=v_width OR p_origin_y>=v_height THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_FIREBALL_SPREAD_ORIGIN_OUT_OF_BOUNDS');
  END IF;

  BEGIN
    IF p_scene #> '{geometry,coverSegments}' IS NOT NULL THEN
      IF jsonb_typeof(p_scene #> '{geometry,coverSegments}') IS DISTINCT FROM 'array' THEN
        RETURN jsonb_build_object('status','rejected','error_code','S02_FIREBALL_SPREAD_COVER_GEOMETRY_INVALID');
      END IF;
      PERFORM gm_scene.validate_cover_segments_2014(p_scene);
    END IF;

    WITH RECURSIVE area_cells(x,y) AS (
      SELECT gx.x,gy.y
        FROM generate_series(greatest(0,p_origin_x-p_radius_cells),
                             least(v_width-1,p_origin_x+p_radius_cells)) AS gx(x)
        CROSS JOIN generate_series(greatest(0,p_origin_y-p_radius_cells),
                                   least(v_height-1,p_origin_y+p_radius_cells)) AS gy(y)
       WHERE power((gx.x+0.5)-(p_origin_x+0.5),2)
             +power((gy.y+0.5)-(p_origin_y+0.5),2)<=power(p_radius_cells,2)
    ),
    reachable(x,y) AS (
      SELECT p_origin_x,p_origin_y
      UNION
      SELECT next_cell.x,next_cell.y
        FROM reachable current_cell
        CROSS JOIN LATERAL (VALUES
          (current_cell.x+1,current_cell.y),
          (current_cell.x-1,current_cell.y),
          (current_cell.x,current_cell.y+1),
          (current_cell.x,current_cell.y-1)
        ) AS next_cell(x,y)
        JOIN area_cells candidate
          ON candidate.x=next_cell.x AND candidate.y=next_cell.y
       WHERE gm_scene.fireball_cell_edge_clear_2014(
         p_scene,current_cell.x,current_cell.y,next_cell.x,next_cell.y
       )
    )
    SELECT coalesce(
      jsonb_agg(jsonb_build_array(x,y) ORDER BY y,x),
      '[]'::jsonb
    )
      INTO v_cells
      FROM reachable;
  EXCEPTION WHEN OTHERS THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_FIREBALL_SPREAD_GEOMETRY_INVALID');
  END;

  IF jsonb_typeof(v_cells) IS DISTINCT FROM 'array'
     OR NOT (v_cells @> jsonb_build_array(jsonb_build_array(p_origin_x,p_origin_y))) THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_FIREBALL_SPREAD_ORIGIN_NOT_REACHABLE');
  END IF;

  RETURN jsonb_build_object(
    'status','ready',
    'cells',v_cells,
    'area_shape','sphere',
    'area_origin',jsonb_build_object('kind','point','x',p_origin_x,'y',p_origin_y,'radius_cells',p_radius_cells),
    'area_propagation','fireball_corner_spread_grid_flood_fill',
    'blocked_edges','opaque_walls_and_total_cover_segments'
  );
END;
$fn$;

ALTER FUNCTION gm_scene.fireball_area_reachable_cells_2014(jsonb,integer,integer,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.fireball_area_reachable_cells_2014(jsonb,integer,integer,integer)
  FROM PUBLIC,anon,authenticated,service_role;

-- Clone the ordinary point-sphere selector without changing its semantics for
-- any other spell. Only the creature-cell membership rule and total-cover
-- projection differ for Fireball; caster range/origin, roster, token binding,
-- movement, footprint and revision checks remain identical.
DO $fireball_target_selector$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'gm_s02.scene_point_sphere_area_target_ids_2014(uuid,uuid,text,integer,integer,integer,integer,boolean)'::regprocedure
  );

  v_old:='CREATE OR REPLACE FUNCTION gm_s02.scene_point_sphere_area_target_ids_2014(';
  v_new:='CREATE OR REPLACE FUNCTION gm_s02.scene_fireball_point_sphere_area_target_ids_2014(';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_NAME_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=' v_cover jsonb;';
  v_new:=v_old||E'\n v_fireball_area jsonb;\n v_fireball_cells jsonb;';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_DECLARATION_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=' FOR v_actor_id IN SELECT actor_id FROM gm_combat.combatant_states';
  v_new:=E' v_fireball_area:=gm_scene.fireball_area_reachable_cells_2014(\n'
      ||E'   v_scene.scene_json,p_origin_x,p_origin_y,p_radius_cells\n'
      ||E' );\n'
      ||E' IF v_fireball_area->>''status'' IS DISTINCT FROM ''ready''\n'
      ||E'    OR jsonb_typeof(v_fireball_area->''cells'') IS DISTINCT FROM ''array'' THEN\n'
      ||E'   RETURN jsonb_build_object(''status'',''rejected'',\n'
      ||E'     ''error_code'',coalesce(v_fireball_area->>''error_code'',''S02_FIREBALL_SPREAD_SELECTION_UNAVAILABLE''),\n'
      ||E'     ''scene_revision'',v_scene.revision);\n'
      ||E' END IF;\n'
      ||E' v_fireball_cells:=v_fireball_area->''cells'';\n'
      ||v_old;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_REACHABILITY_INSERT_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='       AND gm_scene.area_effect_path_clear_2014(v_scene.scene_json,p_origin_x,p_origin_y,v_to_x,v_to_y) THEN';
  v_new:='       AND v_fireball_cells @> jsonb_build_array(jsonb_build_array(v_to_x,v_to_y)) THEN';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_CELL_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$   IF v_cover->>'status' IS DISTINCT FROM 'ok'
      OR coalesce(v_cover->>'cover_level','') NOT IN ('none','half','three_quarters','total') THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_POINT_AREA_COVER_DATA_INVALID',
      'actor_id',v_actor_id,'scene_revision',v_scene.revision);
   END IF;$old$;
  v_new:=$new$   -- A reachable cell behind a corner is still in Fireball's area.
   -- It has no direct cover ray to measure, so do not let the ordinary point
   -- selector's total-cover projection erase this Fireball-only target.
   IF v_cover->>'status'='total_cover' OR v_cover->>'cover_level'='total' THEN
    v_cover:=jsonb_build_object('status','ok','cover_level','none','ac_bonus',0,'dex_save_bonus',0);
   END IF;
   IF v_cover->>'status' IS DISTINCT FROM 'ok'
      OR coalesce(v_cover->>'cover_level','') NOT IN ('none','half','three_quarters','total') THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_POINT_AREA_COVER_DATA_INVALID',
      'actor_id',v_actor_id,'scene_revision',v_scene.revision);
   END IF;$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_TOTAL_COVER_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='''target_selection'',''server_scene_authoritative'','||E'\n';
  v_new:=v_old
      ||'''area_shape'',''sphere'','||E'\n'
      ||'''area_propagation'',''fireball_corner_spread_grid_flood_fill'','||E'\n';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_POLICY_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='''line_of_effect'',''total_cover_blocks_point_area''';
  v_new:='''line_of_effect'',''fireball_corner_spread_grid_flood_fill''';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_LINE_POLICY_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$fireball_target_selector$;

ALTER FUNCTION gm_s02.scene_fireball_point_sphere_area_target_ids_2014(
  uuid,uuid,text,integer,integer,integer,integer,boolean
) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.scene_fireball_point_sphere_area_target_ids_2014(
  uuid,uuid,text,integer,integer,integer,integer,boolean
) FROM PUBLIC,anon,authenticated,service_role;

-- Make the S-02 receipt use the Fireball-only creature selector. Other point
-- sphere spells continue to use the ordinary direct-line-of-effect selector.
DO $fireball_receipt_selector$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_roll_gm_spell_area_save_v2(uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text,integer,integer)'::regprocedure
  );
  v_old:=$old$      v_scene_targets:=gm_s02.scene_point_sphere_area_target_ids_2014(
        p_room_id,p_encounter_id,p_caster_member_id::text,p_area_origin_x,p_area_origin_y,
        v_area_radius_cells,v_area_range_cells,v_area_exclude_caster
      );$old$;
  v_new:=$new$      IF p_spell_id='fireball' THEN
        v_scene_targets:=gm_s02.scene_fireball_point_sphere_area_target_ids_2014(
          p_room_id,p_encounter_id,p_caster_member_id::text,p_area_origin_x,p_area_origin_y,
          v_area_radius_cells,v_area_range_cells,v_area_exclude_caster
        );
      ELSE
        v_scene_targets:=gm_s02.scene_point_sphere_area_target_ids_2014(
          p_room_id,p_encounter_id,p_caster_member_id::text,p_area_origin_x,p_area_origin_y,
          v_area_radius_cells,v_area_range_cells,v_area_exclude_caster
        );
      END IF;$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_RECEIPT_SELECTOR_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$fireball_receipt_selector$;

ALTER FUNCTION public.s02_roll_gm_spell_area_save_v2(
  uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text,integer,integer
) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_roll_gm_spell_area_save_v2(
  uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text,integer,integer
) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_spell_area_save_v2(
  uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text,integer,integer
) TO service_role;

-- Fireball's object selector uses the same immutable reachable-cell set and
-- exports the creature IDs from its authoritative preflight for the owner to
-- compare against the signed S-02 receipt.
DO $fireball_object_selector$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'gm_s02.scene_point_sphere_flammable_object_ids_2014(uuid,uuid,text,integer,integer,integer,integer)'::regprocedure
  );

  v_old:='  v_point_check jsonb;';
  v_new:=v_old||E'\n  v_fireball_area jsonb;\n  v_fireball_cells jsonb;';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OBJECT_SELECTOR_DECLARATION_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$  v_point_check:=gm_s02.scene_point_sphere_area_target_ids_2014(
    p_room_id,p_encounter_id,p_caster_actor_id,p_origin_x,p_origin_y,
    p_radius_cells,p_range_cells,false
  );$old$;
  v_new:=$new$  v_point_check:=gm_s02.scene_fireball_point_sphere_area_target_ids_2014(
    p_room_id,p_encounter_id,p_caster_actor_id,p_origin_x,p_origin_y,
    p_radius_cells,p_range_cells,false
  );$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OBJECT_SELECTOR_TARGET_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$  IF NOT FOUND OR v_scene.revision IS DISTINCT FROM (v_point_check->>'scene_revision')::bigint THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_SCENE_SPHERE_OBJECT_SCENE_REVISION_CHANGED');
  END IF;$old$;
  v_new:=v_old||E'\n'
      ||'  v_fireball_area:=gm_scene.fireball_area_reachable_cells_2014(v_scene.scene_json,p_origin_x,p_origin_y,p_radius_cells);'||E'\n'
      ||'  IF v_fireball_area->>''status'' IS DISTINCT FROM ''ready'''||E'\n'
      ||'     OR jsonb_typeof(v_fireball_area->''cells'') IS DISTINCT FROM ''array'' THEN'||E'\n'
      ||'    RETURN jsonb_build_object(''status'',''rejected'',''error_code'',coalesce(v_fireball_area->>''error_code'',''S02_FIREBALL_OBJECT_SPREAD_UNAVAILABLE''),''scene_revision'',v_scene.revision);'||E'\n'
      ||'  END IF;'||E'\n'
      ||'  v_fireball_cells:=v_fireball_area->''cells'';';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OBJECT_SELECTOR_REACHABILITY_INSERT_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$            v_line_of_effect:=gm_scene.area_effect_path_clear_2014(
              v_scene.scene_json,p_origin_x,p_origin_y,v_cell_x,v_cell_y
            );$old$;
  v_new:=$new$            v_line_of_effect:=v_fireball_cells @> jsonb_build_array(jsonb_build_array(v_cell_x,v_cell_y));$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OBJECT_SELECTOR_CELL_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$    'object_target_policy','asset_flammable_true_unworn_uncarried_unburned'
  );$old$;
  v_new:=$new$    'object_target_policy','asset_flammable_true_unworn_uncarried_unburned',
    'target_actor_ids',v_point_check->'target_actor_ids',
    'area_propagation','fireball_corner_spread_grid_flood_fill'
  );$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OBJECT_SELECTOR_RECEIPT_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$fireball_object_selector$;

ALTER FUNCTION gm_s02.scene_point_sphere_flammable_object_ids_2014(
  uuid,uuid,text,integer,integer,integer,integer
) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.scene_point_sphere_flammable_object_ids_2014(
  uuid,uuid,text,integer,integer,integer,integer
) FROM PUBLIC,anon,authenticated,service_role;

NOTIFY pgrst,'reload schema';
COMMIT;

       OR coalesce(v_wall->>1,'') !~ '^-?[0-9]+([.][0-9]+)?
  p_scene jsonb,
  p_origin_x integer,
  p_origin_y integer,
  p_radius_cells integer
) RETURNS jsonb
LANGUAGE plpgsql
IMMUTABLE
SECURITY DEFINER
SET search_path=pg_catalog,gm_scene
AS $fn$
DECLARE
  v_width integer;
  v_height integer;
  v_cells jsonb;
BEGIN
  IF jsonb_typeof(p_scene) IS DISTINCT FROM 'object'
     OR p_scene #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR coalesce(p_scene->>'type','') NOT IN ('orman','magara','han','zindan')
     OR coalesce(p_scene->>'width','') !~ '^[0-9]{1,3}$'
     OR coalesce(p_scene->>'height','') !~ '^[0-9]{1,3}$'
     OR p_origin_x IS NULL OR p_origin_y IS NULL
     OR p_radius_cells IS NULL OR p_radius_cells NOT BETWEEN 1 AND 12 THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_FIREBALL_SPREAD_SCENE_ORIGIN_INVALID');
  END IF;

  v_width:=(p_scene->>'width')::integer;
  v_height:=(p_scene->>'height')::integer;
  IF v_width NOT BETWEEN 1 AND 999 OR v_height NOT BETWEEN 1 AND 999
     OR p_origin_x<0 OR p_origin_y<0 OR p_origin_x>=v_width OR p_origin_y>=v_height THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_FIREBALL_SPREAD_ORIGIN_OUT_OF_BOUNDS');
  END IF;

  BEGIN
    IF p_scene #> '{geometry,coverSegments}' IS NOT NULL THEN
      IF jsonb_typeof(p_scene #> '{geometry,coverSegments}') IS DISTINCT FROM 'array' THEN
        RETURN jsonb_build_object('status','rejected','error_code','S02_FIREBALL_SPREAD_COVER_GEOMETRY_INVALID');
      END IF;
      PERFORM gm_scene.validate_cover_segments_2014(p_scene);
    END IF;

    WITH RECURSIVE area_cells(x,y) AS (
      SELECT gx.x,gy.y
        FROM generate_series(greatest(0,p_origin_x-p_radius_cells),
                             least(v_width-1,p_origin_x+p_radius_cells)) AS gx(x)
        CROSS JOIN generate_series(greatest(0,p_origin_y-p_radius_cells),
                                   least(v_height-1,p_origin_y+p_radius_cells)) AS gy(y)
       WHERE power((gx.x+0.5)-(p_origin_x+0.5),2)
             +power((gy.y+0.5)-(p_origin_y+0.5),2)<=power(p_radius_cells,2)
    ),
    reachable(x,y) AS (
      SELECT p_origin_x,p_origin_y
      UNION
      SELECT next_cell.x,next_cell.y
        FROM reachable current_cell
        CROSS JOIN LATERAL (VALUES
          (current_cell.x+1,current_cell.y),
          (current_cell.x-1,current_cell.y),
          (current_cell.x,current_cell.y+1),
          (current_cell.x,current_cell.y-1)
        ) AS next_cell(x,y)
        JOIN area_cells candidate
          ON candidate.x=next_cell.x AND candidate.y=next_cell.y
       WHERE gm_scene.area_effect_path_clear_2014(
         p_scene,current_cell.x,current_cell.y,next_cell.x,next_cell.y
       )
    )
    SELECT coalesce(
      jsonb_agg(jsonb_build_array(x,y) ORDER BY y,x),
      '[]'::jsonb
    )
      INTO v_cells
      FROM reachable;
  EXCEPTION WHEN OTHERS THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_FIREBALL_SPREAD_GEOMETRY_INVALID');
  END;

  IF jsonb_typeof(v_cells) IS DISTINCT FROM 'array'
     OR NOT (v_cells @> jsonb_build_array(jsonb_build_array(p_origin_x,p_origin_y))) THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_FIREBALL_SPREAD_ORIGIN_NOT_REACHABLE');
  END IF;

  RETURN jsonb_build_object(
    'status','ready',
    'cells',v_cells,
    'area_shape','sphere',
    'area_origin',jsonb_build_object('kind','point','x',p_origin_x,'y',p_origin_y,'radius_cells',p_radius_cells),
    'area_propagation','fireball_corner_spread_grid_flood_fill',
    'blocked_edges','opaque_walls_and_total_cover_segments'
  );
END;
$fn$;

ALTER FUNCTION gm_scene.fireball_area_reachable_cells_2014(jsonb,integer,integer,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.fireball_area_reachable_cells_2014(jsonb,integer,integer,integer)
  FROM PUBLIC,anon,authenticated,service_role;

-- Clone the ordinary point-sphere selector without changing its semantics for
-- any other spell. Only the creature-cell membership rule and total-cover
-- projection differ for Fireball; caster range/origin, roster, token binding,
-- movement, footprint and revision checks remain identical.
DO $fireball_target_selector$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'gm_s02.scene_point_sphere_area_target_ids_2014(uuid,uuid,text,integer,integer,integer,integer,boolean)'::regprocedure
  );

  v_old:='CREATE OR REPLACE FUNCTION gm_s02.scene_point_sphere_area_target_ids_2014(';
  v_new:='CREATE OR REPLACE FUNCTION gm_s02.scene_fireball_point_sphere_area_target_ids_2014(';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_NAME_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=' v_cover jsonb;';
  v_new:=v_old||E'\n v_fireball_area jsonb;\n v_fireball_cells jsonb;';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_DECLARATION_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=' FOR v_actor_id IN SELECT actor_id FROM gm_combat.combatant_states';
  v_new:=E' v_fireball_area:=gm_scene.fireball_area_reachable_cells_2014(\n'
      ||E'   v_scene.scene_json,p_origin_x,p_origin_y,p_radius_cells\n'
      ||E' );\n'
      ||E' IF v_fireball_area->>''status'' IS DISTINCT FROM ''ready''\n'
      ||E'    OR jsonb_typeof(v_fireball_area->''cells'') IS DISTINCT FROM ''array'' THEN\n'
      ||E'   RETURN jsonb_build_object(''status'',''rejected'',\n'
      ||E'     ''error_code'',coalesce(v_fireball_area->>''error_code'',''S02_FIREBALL_SPREAD_SELECTION_UNAVAILABLE''),\n'
      ||E'     ''scene_revision'',v_scene.revision);\n'
      ||E' END IF;\n'
      ||E' v_fireball_cells:=v_fireball_area->''cells'';\n'
      ||v_old;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_REACHABILITY_INSERT_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='       AND gm_scene.area_effect_path_clear_2014(v_scene.scene_json,p_origin_x,p_origin_y,v_to_x,v_to_y) THEN';
  v_new:='       AND v_fireball_cells @> jsonb_build_array(jsonb_build_array(v_to_x,v_to_y)) THEN';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_CELL_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$   IF v_cover->>'status' IS DISTINCT FROM 'ok'
      OR coalesce(v_cover->>'cover_level','') NOT IN ('none','half','three_quarters','total') THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_POINT_AREA_COVER_DATA_INVALID',
      'actor_id',v_actor_id,'scene_revision',v_scene.revision);
   END IF;$old$;
  v_new:=$new$   -- A reachable cell behind a corner is still in Fireball's area.
   -- It has no direct cover ray to measure, so do not let the ordinary point
   -- selector's total-cover projection erase this Fireball-only target.
   IF v_cover->>'status'='total_cover' OR v_cover->>'cover_level'='total' THEN
    v_cover:=jsonb_build_object('status','ok','cover_level','none','ac_bonus',0,'dex_save_bonus',0);
   END IF;
   IF v_cover->>'status' IS DISTINCT FROM 'ok'
      OR coalesce(v_cover->>'cover_level','') NOT IN ('none','half','three_quarters','total') THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_POINT_AREA_COVER_DATA_INVALID',
      'actor_id',v_actor_id,'scene_revision',v_scene.revision);
   END IF;$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_TOTAL_COVER_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='''target_selection'',''server_scene_authoritative'','||E'\n';
  v_new:=v_old
      ||'''area_shape'',''sphere'','||E'\n'
      ||'''area_propagation'',''fireball_corner_spread_grid_flood_fill'','||E'\n';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_POLICY_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='''line_of_effect'',''total_cover_blocks_point_area''';
  v_new:='''line_of_effect'',''fireball_corner_spread_grid_flood_fill''';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_LINE_POLICY_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$fireball_target_selector$;

ALTER FUNCTION gm_s02.scene_fireball_point_sphere_area_target_ids_2014(
  uuid,uuid,text,integer,integer,integer,integer,boolean
) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.scene_fireball_point_sphere_area_target_ids_2014(
  uuid,uuid,text,integer,integer,integer,integer,boolean
) FROM PUBLIC,anon,authenticated,service_role;

-- Make the S-02 receipt use the Fireball-only creature selector. Other point
-- sphere spells continue to use the ordinary direct-line-of-effect selector.
DO $fireball_receipt_selector$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_roll_gm_spell_area_save_v2(uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text,integer,integer)'::regprocedure
  );
  v_old:=$old$      v_scene_targets:=gm_s02.scene_point_sphere_area_target_ids_2014(
        p_room_id,p_encounter_id,p_caster_member_id::text,p_area_origin_x,p_area_origin_y,
        v_area_radius_cells,v_area_range_cells,v_area_exclude_caster
      );$old$;
  v_new:=$new$      IF p_spell_id='fireball' THEN
        v_scene_targets:=gm_s02.scene_fireball_point_sphere_area_target_ids_2014(
          p_room_id,p_encounter_id,p_caster_member_id::text,p_area_origin_x,p_area_origin_y,
          v_area_radius_cells,v_area_range_cells,v_area_exclude_caster
        );
      ELSE
        v_scene_targets:=gm_s02.scene_point_sphere_area_target_ids_2014(
          p_room_id,p_encounter_id,p_caster_member_id::text,p_area_origin_x,p_area_origin_y,
          v_area_radius_cells,v_area_range_cells,v_area_exclude_caster
        );
      END IF;$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_RECEIPT_SELECTOR_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$fireball_receipt_selector$;

ALTER FUNCTION public.s02_roll_gm_spell_area_save_v2(
  uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text,integer,integer
) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_roll_gm_spell_area_save_v2(
  uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text,integer,integer
) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_spell_area_save_v2(
  uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text,integer,integer
) TO service_role;

-- Fireball's object selector uses the same immutable reachable-cell set and
-- exports the creature IDs from its authoritative preflight for the owner to
-- compare against the signed S-02 receipt.
DO $fireball_object_selector$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'gm_s02.scene_point_sphere_flammable_object_ids_2014(uuid,uuid,text,integer,integer,integer,integer)'::regprocedure
  );

  v_old:='  v_point_check jsonb;';
  v_new:=v_old||E'\n  v_fireball_area jsonb;\n  v_fireball_cells jsonb;';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OBJECT_SELECTOR_DECLARATION_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$  v_point_check:=gm_s02.scene_point_sphere_area_target_ids_2014(
    p_room_id,p_encounter_id,p_caster_actor_id,p_origin_x,p_origin_y,
    p_radius_cells,p_range_cells,false
  );$old$;
  v_new:=$new$  v_point_check:=gm_s02.scene_fireball_point_sphere_area_target_ids_2014(
    p_room_id,p_encounter_id,p_caster_actor_id,p_origin_x,p_origin_y,
    p_radius_cells,p_range_cells,false
  );$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OBJECT_SELECTOR_TARGET_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$  IF NOT FOUND OR v_scene.revision IS DISTINCT FROM (v_point_check->>'scene_revision')::bigint THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_SCENE_SPHERE_OBJECT_SCENE_REVISION_CHANGED');
  END IF;$old$;
  v_new:=v_old||E'\n'
      ||'  v_fireball_area:=gm_scene.fireball_area_reachable_cells_2014(v_scene.scene_json,p_origin_x,p_origin_y,p_radius_cells);'||E'\n'
      ||'  IF v_fireball_area->>''status'' IS DISTINCT FROM ''ready'''||E'\n'
      ||'     OR jsonb_typeof(v_fireball_area->''cells'') IS DISTINCT FROM ''array'' THEN'||E'\n'
      ||'    RETURN jsonb_build_object(''status'',''rejected'',''error_code'',coalesce(v_fireball_area->>''error_code'',''S02_FIREBALL_OBJECT_SPREAD_UNAVAILABLE''),''scene_revision'',v_scene.revision);'||E'\n'
      ||'  END IF;'||E'\n'
      ||'  v_fireball_cells:=v_fireball_area->''cells'';';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OBJECT_SELECTOR_REACHABILITY_INSERT_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$            v_line_of_effect:=gm_scene.area_effect_path_clear_2014(
              v_scene.scene_json,p_origin_x,p_origin_y,v_cell_x,v_cell_y
            );$old$;
  v_new:=$new$            v_line_of_effect:=v_fireball_cells @> jsonb_build_array(jsonb_build_array(v_cell_x,v_cell_y));$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OBJECT_SELECTOR_CELL_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$    'object_target_policy','asset_flammable_true_unworn_uncarried_unburned'
  );$old$;
  v_new:=$new$    'object_target_policy','asset_flammable_true_unworn_uncarried_unburned',
    'target_actor_ids',v_point_check->'target_actor_ids',
    'area_propagation','fireball_corner_spread_grid_flood_fill'
  );$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OBJECT_SELECTOR_RECEIPT_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$fireball_object_selector$;

ALTER FUNCTION gm_s02.scene_point_sphere_flammable_object_ids_2014(
  uuid,uuid,text,integer,integer,integer,integer
) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.scene_point_sphere_flammable_object_ids_2014(
  uuid,uuid,text,integer,integer,integer,integer
) FROM PUBLIC,anon,authenticated,service_role;

NOTIFY pgrst,'reload schema';
COMMIT;

       OR coalesce(v_wall->>2,'') !~ '^-?[0-9]+([.][0-9]+)?
  p_scene jsonb,
  p_origin_x integer,
  p_origin_y integer,
  p_radius_cells integer
) RETURNS jsonb
LANGUAGE plpgsql
IMMUTABLE
SECURITY DEFINER
SET search_path=pg_catalog,gm_scene
AS $fn$
DECLARE
  v_width integer;
  v_height integer;
  v_cells jsonb;
BEGIN
  IF jsonb_typeof(p_scene) IS DISTINCT FROM 'object'
     OR p_scene #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR coalesce(p_scene->>'type','') NOT IN ('orman','magara','han','zindan')
     OR coalesce(p_scene->>'width','') !~ '^[0-9]{1,3}$'
     OR coalesce(p_scene->>'height','') !~ '^[0-9]{1,3}$'
     OR p_origin_x IS NULL OR p_origin_y IS NULL
     OR p_radius_cells IS NULL OR p_radius_cells NOT BETWEEN 1 AND 12 THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_FIREBALL_SPREAD_SCENE_ORIGIN_INVALID');
  END IF;

  v_width:=(p_scene->>'width')::integer;
  v_height:=(p_scene->>'height')::integer;
  IF v_width NOT BETWEEN 1 AND 999 OR v_height NOT BETWEEN 1 AND 999
     OR p_origin_x<0 OR p_origin_y<0 OR p_origin_x>=v_width OR p_origin_y>=v_height THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_FIREBALL_SPREAD_ORIGIN_OUT_OF_BOUNDS');
  END IF;

  BEGIN
    IF p_scene #> '{geometry,coverSegments}' IS NOT NULL THEN
      IF jsonb_typeof(p_scene #> '{geometry,coverSegments}') IS DISTINCT FROM 'array' THEN
        RETURN jsonb_build_object('status','rejected','error_code','S02_FIREBALL_SPREAD_COVER_GEOMETRY_INVALID');
      END IF;
      PERFORM gm_scene.validate_cover_segments_2014(p_scene);
    END IF;

    WITH RECURSIVE area_cells(x,y) AS (
      SELECT gx.x,gy.y
        FROM generate_series(greatest(0,p_origin_x-p_radius_cells),
                             least(v_width-1,p_origin_x+p_radius_cells)) AS gx(x)
        CROSS JOIN generate_series(greatest(0,p_origin_y-p_radius_cells),
                                   least(v_height-1,p_origin_y+p_radius_cells)) AS gy(y)
       WHERE power((gx.x+0.5)-(p_origin_x+0.5),2)
             +power((gy.y+0.5)-(p_origin_y+0.5),2)<=power(p_radius_cells,2)
    ),
    reachable(x,y) AS (
      SELECT p_origin_x,p_origin_y
      UNION
      SELECT next_cell.x,next_cell.y
        FROM reachable current_cell
        CROSS JOIN LATERAL (VALUES
          (current_cell.x+1,current_cell.y),
          (current_cell.x-1,current_cell.y),
          (current_cell.x,current_cell.y+1),
          (current_cell.x,current_cell.y-1)
        ) AS next_cell(x,y)
        JOIN area_cells candidate
          ON candidate.x=next_cell.x AND candidate.y=next_cell.y
       WHERE gm_scene.area_effect_path_clear_2014(
         p_scene,current_cell.x,current_cell.y,next_cell.x,next_cell.y
       )
    )
    SELECT coalesce(
      jsonb_agg(jsonb_build_array(x,y) ORDER BY y,x),
      '[]'::jsonb
    )
      INTO v_cells
      FROM reachable;
  EXCEPTION WHEN OTHERS THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_FIREBALL_SPREAD_GEOMETRY_INVALID');
  END;

  IF jsonb_typeof(v_cells) IS DISTINCT FROM 'array'
     OR NOT (v_cells @> jsonb_build_array(jsonb_build_array(p_origin_x,p_origin_y))) THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_FIREBALL_SPREAD_ORIGIN_NOT_REACHABLE');
  END IF;

  RETURN jsonb_build_object(
    'status','ready',
    'cells',v_cells,
    'area_shape','sphere',
    'area_origin',jsonb_build_object('kind','point','x',p_origin_x,'y',p_origin_y,'radius_cells',p_radius_cells),
    'area_propagation','fireball_corner_spread_grid_flood_fill',
    'blocked_edges','opaque_walls_and_total_cover_segments'
  );
END;
$fn$;

ALTER FUNCTION gm_scene.fireball_area_reachable_cells_2014(jsonb,integer,integer,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.fireball_area_reachable_cells_2014(jsonb,integer,integer,integer)
  FROM PUBLIC,anon,authenticated,service_role;

-- Clone the ordinary point-sphere selector without changing its semantics for
-- any other spell. Only the creature-cell membership rule and total-cover
-- projection differ for Fireball; caster range/origin, roster, token binding,
-- movement, footprint and revision checks remain identical.
DO $fireball_target_selector$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'gm_s02.scene_point_sphere_area_target_ids_2014(uuid,uuid,text,integer,integer,integer,integer,boolean)'::regprocedure
  );

  v_old:='CREATE OR REPLACE FUNCTION gm_s02.scene_point_sphere_area_target_ids_2014(';
  v_new:='CREATE OR REPLACE FUNCTION gm_s02.scene_fireball_point_sphere_area_target_ids_2014(';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_NAME_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=' v_cover jsonb;';
  v_new:=v_old||E'\n v_fireball_area jsonb;\n v_fireball_cells jsonb;';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_DECLARATION_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=' FOR v_actor_id IN SELECT actor_id FROM gm_combat.combatant_states';
  v_new:=E' v_fireball_area:=gm_scene.fireball_area_reachable_cells_2014(\n'
      ||E'   v_scene.scene_json,p_origin_x,p_origin_y,p_radius_cells\n'
      ||E' );\n'
      ||E' IF v_fireball_area->>''status'' IS DISTINCT FROM ''ready''\n'
      ||E'    OR jsonb_typeof(v_fireball_area->''cells'') IS DISTINCT FROM ''array'' THEN\n'
      ||E'   RETURN jsonb_build_object(''status'',''rejected'',\n'
      ||E'     ''error_code'',coalesce(v_fireball_area->>''error_code'',''S02_FIREBALL_SPREAD_SELECTION_UNAVAILABLE''),\n'
      ||E'     ''scene_revision'',v_scene.revision);\n'
      ||E' END IF;\n'
      ||E' v_fireball_cells:=v_fireball_area->''cells'';\n'
      ||v_old;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_REACHABILITY_INSERT_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='       AND gm_scene.area_effect_path_clear_2014(v_scene.scene_json,p_origin_x,p_origin_y,v_to_x,v_to_y) THEN';
  v_new:='       AND v_fireball_cells @> jsonb_build_array(jsonb_build_array(v_to_x,v_to_y)) THEN';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_CELL_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$   IF v_cover->>'status' IS DISTINCT FROM 'ok'
      OR coalesce(v_cover->>'cover_level','') NOT IN ('none','half','three_quarters','total') THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_POINT_AREA_COVER_DATA_INVALID',
      'actor_id',v_actor_id,'scene_revision',v_scene.revision);
   END IF;$old$;
  v_new:=$new$   -- A reachable cell behind a corner is still in Fireball's area.
   -- It has no direct cover ray to measure, so do not let the ordinary point
   -- selector's total-cover projection erase this Fireball-only target.
   IF v_cover->>'status'='total_cover' OR v_cover->>'cover_level'='total' THEN
    v_cover:=jsonb_build_object('status','ok','cover_level','none','ac_bonus',0,'dex_save_bonus',0);
   END IF;
   IF v_cover->>'status' IS DISTINCT FROM 'ok'
      OR coalesce(v_cover->>'cover_level','') NOT IN ('none','half','three_quarters','total') THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_POINT_AREA_COVER_DATA_INVALID',
      'actor_id',v_actor_id,'scene_revision',v_scene.revision);
   END IF;$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_TOTAL_COVER_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='''target_selection'',''server_scene_authoritative'','||E'\n';
  v_new:=v_old
      ||'''area_shape'',''sphere'','||E'\n'
      ||'''area_propagation'',''fireball_corner_spread_grid_flood_fill'','||E'\n';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_POLICY_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='''line_of_effect'',''total_cover_blocks_point_area''';
  v_new:='''line_of_effect'',''fireball_corner_spread_grid_flood_fill''';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_LINE_POLICY_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$fireball_target_selector$;

ALTER FUNCTION gm_s02.scene_fireball_point_sphere_area_target_ids_2014(
  uuid,uuid,text,integer,integer,integer,integer,boolean
) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.scene_fireball_point_sphere_area_target_ids_2014(
  uuid,uuid,text,integer,integer,integer,integer,boolean
) FROM PUBLIC,anon,authenticated,service_role;

-- Make the S-02 receipt use the Fireball-only creature selector. Other point
-- sphere spells continue to use the ordinary direct-line-of-effect selector.
DO $fireball_receipt_selector$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_roll_gm_spell_area_save_v2(uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text,integer,integer)'::regprocedure
  );
  v_old:=$old$      v_scene_targets:=gm_s02.scene_point_sphere_area_target_ids_2014(
        p_room_id,p_encounter_id,p_caster_member_id::text,p_area_origin_x,p_area_origin_y,
        v_area_radius_cells,v_area_range_cells,v_area_exclude_caster
      );$old$;
  v_new:=$new$      IF p_spell_id='fireball' THEN
        v_scene_targets:=gm_s02.scene_fireball_point_sphere_area_target_ids_2014(
          p_room_id,p_encounter_id,p_caster_member_id::text,p_area_origin_x,p_area_origin_y,
          v_area_radius_cells,v_area_range_cells,v_area_exclude_caster
        );
      ELSE
        v_scene_targets:=gm_s02.scene_point_sphere_area_target_ids_2014(
          p_room_id,p_encounter_id,p_caster_member_id::text,p_area_origin_x,p_area_origin_y,
          v_area_radius_cells,v_area_range_cells,v_area_exclude_caster
        );
      END IF;$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_RECEIPT_SELECTOR_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$fireball_receipt_selector$;

ALTER FUNCTION public.s02_roll_gm_spell_area_save_v2(
  uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text,integer,integer
) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_roll_gm_spell_area_save_v2(
  uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text,integer,integer
) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_spell_area_save_v2(
  uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text,integer,integer
) TO service_role;

-- Fireball's object selector uses the same immutable reachable-cell set and
-- exports the creature IDs from its authoritative preflight for the owner to
-- compare against the signed S-02 receipt.
DO $fireball_object_selector$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'gm_s02.scene_point_sphere_flammable_object_ids_2014(uuid,uuid,text,integer,integer,integer,integer)'::regprocedure
  );

  v_old:='  v_point_check jsonb;';
  v_new:=v_old||E'\n  v_fireball_area jsonb;\n  v_fireball_cells jsonb;';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OBJECT_SELECTOR_DECLARATION_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$  v_point_check:=gm_s02.scene_point_sphere_area_target_ids_2014(
    p_room_id,p_encounter_id,p_caster_actor_id,p_origin_x,p_origin_y,
    p_radius_cells,p_range_cells,false
  );$old$;
  v_new:=$new$  v_point_check:=gm_s02.scene_fireball_point_sphere_area_target_ids_2014(
    p_room_id,p_encounter_id,p_caster_actor_id,p_origin_x,p_origin_y,
    p_radius_cells,p_range_cells,false
  );$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OBJECT_SELECTOR_TARGET_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$  IF NOT FOUND OR v_scene.revision IS DISTINCT FROM (v_point_check->>'scene_revision')::bigint THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_SCENE_SPHERE_OBJECT_SCENE_REVISION_CHANGED');
  END IF;$old$;
  v_new:=v_old||E'\n'
      ||'  v_fireball_area:=gm_scene.fireball_area_reachable_cells_2014(v_scene.scene_json,p_origin_x,p_origin_y,p_radius_cells);'||E'\n'
      ||'  IF v_fireball_area->>''status'' IS DISTINCT FROM ''ready'''||E'\n'
      ||'     OR jsonb_typeof(v_fireball_area->''cells'') IS DISTINCT FROM ''array'' THEN'||E'\n'
      ||'    RETURN jsonb_build_object(''status'',''rejected'',''error_code'',coalesce(v_fireball_area->>''error_code'',''S02_FIREBALL_OBJECT_SPREAD_UNAVAILABLE''),''scene_revision'',v_scene.revision);'||E'\n'
      ||'  END IF;'||E'\n'
      ||'  v_fireball_cells:=v_fireball_area->''cells'';';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OBJECT_SELECTOR_REACHABILITY_INSERT_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$            v_line_of_effect:=gm_scene.area_effect_path_clear_2014(
              v_scene.scene_json,p_origin_x,p_origin_y,v_cell_x,v_cell_y
            );$old$;
  v_new:=$new$            v_line_of_effect:=v_fireball_cells @> jsonb_build_array(jsonb_build_array(v_cell_x,v_cell_y));$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OBJECT_SELECTOR_CELL_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$    'object_target_policy','asset_flammable_true_unworn_uncarried_unburned'
  );$old$;
  v_new:=$new$    'object_target_policy','asset_flammable_true_unworn_uncarried_unburned',
    'target_actor_ids',v_point_check->'target_actor_ids',
    'area_propagation','fireball_corner_spread_grid_flood_fill'
  );$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OBJECT_SELECTOR_RECEIPT_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$fireball_object_selector$;

ALTER FUNCTION gm_s02.scene_point_sphere_flammable_object_ids_2014(
  uuid,uuid,text,integer,integer,integer,integer
) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.scene_point_sphere_flammable_object_ids_2014(
  uuid,uuid,text,integer,integer,integer,integer
) FROM PUBLIC,anon,authenticated,service_role;

NOTIFY pgrst,'reload schema';
COMMIT;

       OR coalesce(v_wall->>3,'') !~ '^-?[0-9]+([.][0-9]+)?
  p_scene jsonb,
  p_origin_x integer,
  p_origin_y integer,
  p_radius_cells integer
) RETURNS jsonb
LANGUAGE plpgsql
IMMUTABLE
SECURITY DEFINER
SET search_path=pg_catalog,gm_scene
AS $fn$
DECLARE
  v_width integer;
  v_height integer;
  v_cells jsonb;
BEGIN
  IF jsonb_typeof(p_scene) IS DISTINCT FROM 'object'
     OR p_scene #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR coalesce(p_scene->>'type','') NOT IN ('orman','magara','han','zindan')
     OR coalesce(p_scene->>'width','') !~ '^[0-9]{1,3}$'
     OR coalesce(p_scene->>'height','') !~ '^[0-9]{1,3}$'
     OR p_origin_x IS NULL OR p_origin_y IS NULL
     OR p_radius_cells IS NULL OR p_radius_cells NOT BETWEEN 1 AND 12 THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_FIREBALL_SPREAD_SCENE_ORIGIN_INVALID');
  END IF;

  v_width:=(p_scene->>'width')::integer;
  v_height:=(p_scene->>'height')::integer;
  IF v_width NOT BETWEEN 1 AND 999 OR v_height NOT BETWEEN 1 AND 999
     OR p_origin_x<0 OR p_origin_y<0 OR p_origin_x>=v_width OR p_origin_y>=v_height THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_FIREBALL_SPREAD_ORIGIN_OUT_OF_BOUNDS');
  END IF;

  BEGIN
    IF p_scene #> '{geometry,coverSegments}' IS NOT NULL THEN
      IF jsonb_typeof(p_scene #> '{geometry,coverSegments}') IS DISTINCT FROM 'array' THEN
        RETURN jsonb_build_object('status','rejected','error_code','S02_FIREBALL_SPREAD_COVER_GEOMETRY_INVALID');
      END IF;
      PERFORM gm_scene.validate_cover_segments_2014(p_scene);
    END IF;

    WITH RECURSIVE area_cells(x,y) AS (
      SELECT gx.x,gy.y
        FROM generate_series(greatest(0,p_origin_x-p_radius_cells),
                             least(v_width-1,p_origin_x+p_radius_cells)) AS gx(x)
        CROSS JOIN generate_series(greatest(0,p_origin_y-p_radius_cells),
                                   least(v_height-1,p_origin_y+p_radius_cells)) AS gy(y)
       WHERE power((gx.x+0.5)-(p_origin_x+0.5),2)
             +power((gy.y+0.5)-(p_origin_y+0.5),2)<=power(p_radius_cells,2)
    ),
    reachable(x,y) AS (
      SELECT p_origin_x,p_origin_y
      UNION
      SELECT next_cell.x,next_cell.y
        FROM reachable current_cell
        CROSS JOIN LATERAL (VALUES
          (current_cell.x+1,current_cell.y),
          (current_cell.x-1,current_cell.y),
          (current_cell.x,current_cell.y+1),
          (current_cell.x,current_cell.y-1)
        ) AS next_cell(x,y)
        JOIN area_cells candidate
          ON candidate.x=next_cell.x AND candidate.y=next_cell.y
       WHERE gm_scene.area_effect_path_clear_2014(
         p_scene,current_cell.x,current_cell.y,next_cell.x,next_cell.y
       )
    )
    SELECT coalesce(
      jsonb_agg(jsonb_build_array(x,y) ORDER BY y,x),
      '[]'::jsonb
    )
      INTO v_cells
      FROM reachable;
  EXCEPTION WHEN OTHERS THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_FIREBALL_SPREAD_GEOMETRY_INVALID');
  END;

  IF jsonb_typeof(v_cells) IS DISTINCT FROM 'array'
     OR NOT (v_cells @> jsonb_build_array(jsonb_build_array(p_origin_x,p_origin_y))) THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_FIREBALL_SPREAD_ORIGIN_NOT_REACHABLE');
  END IF;

  RETURN jsonb_build_object(
    'status','ready',
    'cells',v_cells,
    'area_shape','sphere',
    'area_origin',jsonb_build_object('kind','point','x',p_origin_x,'y',p_origin_y,'radius_cells',p_radius_cells),
    'area_propagation','fireball_corner_spread_grid_flood_fill',
    'blocked_edges','opaque_walls_and_total_cover_segments'
  );
END;
$fn$;

ALTER FUNCTION gm_scene.fireball_area_reachable_cells_2014(jsonb,integer,integer,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.fireball_area_reachable_cells_2014(jsonb,integer,integer,integer)
  FROM PUBLIC,anon,authenticated,service_role;

-- Clone the ordinary point-sphere selector without changing its semantics for
-- any other spell. Only the creature-cell membership rule and total-cover
-- projection differ for Fireball; caster range/origin, roster, token binding,
-- movement, footprint and revision checks remain identical.
DO $fireball_target_selector$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'gm_s02.scene_point_sphere_area_target_ids_2014(uuid,uuid,text,integer,integer,integer,integer,boolean)'::regprocedure
  );

  v_old:='CREATE OR REPLACE FUNCTION gm_s02.scene_point_sphere_area_target_ids_2014(';
  v_new:='CREATE OR REPLACE FUNCTION gm_s02.scene_fireball_point_sphere_area_target_ids_2014(';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_NAME_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=' v_cover jsonb;';
  v_new:=v_old||E'\n v_fireball_area jsonb;\n v_fireball_cells jsonb;';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_DECLARATION_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=' FOR v_actor_id IN SELECT actor_id FROM gm_combat.combatant_states';
  v_new:=E' v_fireball_area:=gm_scene.fireball_area_reachable_cells_2014(\n'
      ||E'   v_scene.scene_json,p_origin_x,p_origin_y,p_radius_cells\n'
      ||E' );\n'
      ||E' IF v_fireball_area->>''status'' IS DISTINCT FROM ''ready''\n'
      ||E'    OR jsonb_typeof(v_fireball_area->''cells'') IS DISTINCT FROM ''array'' THEN\n'
      ||E'   RETURN jsonb_build_object(''status'',''rejected'',\n'
      ||E'     ''error_code'',coalesce(v_fireball_area->>''error_code'',''S02_FIREBALL_SPREAD_SELECTION_UNAVAILABLE''),\n'
      ||E'     ''scene_revision'',v_scene.revision);\n'
      ||E' END IF;\n'
      ||E' v_fireball_cells:=v_fireball_area->''cells'';\n'
      ||v_old;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_REACHABILITY_INSERT_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='       AND gm_scene.area_effect_path_clear_2014(v_scene.scene_json,p_origin_x,p_origin_y,v_to_x,v_to_y) THEN';
  v_new:='       AND v_fireball_cells @> jsonb_build_array(jsonb_build_array(v_to_x,v_to_y)) THEN';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_CELL_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$   IF v_cover->>'status' IS DISTINCT FROM 'ok'
      OR coalesce(v_cover->>'cover_level','') NOT IN ('none','half','three_quarters','total') THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_POINT_AREA_COVER_DATA_INVALID',
      'actor_id',v_actor_id,'scene_revision',v_scene.revision);
   END IF;$old$;
  v_new:=$new$   -- A reachable cell behind a corner is still in Fireball's area.
   -- It has no direct cover ray to measure, so do not let the ordinary point
   -- selector's total-cover projection erase this Fireball-only target.
   IF v_cover->>'status'='total_cover' OR v_cover->>'cover_level'='total' THEN
    v_cover:=jsonb_build_object('status','ok','cover_level','none','ac_bonus',0,'dex_save_bonus',0);
   END IF;
   IF v_cover->>'status' IS DISTINCT FROM 'ok'
      OR coalesce(v_cover->>'cover_level','') NOT IN ('none','half','three_quarters','total') THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_POINT_AREA_COVER_DATA_INVALID',
      'actor_id',v_actor_id,'scene_revision',v_scene.revision);
   END IF;$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_TOTAL_COVER_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='''target_selection'',''server_scene_authoritative'','||E'\n';
  v_new:=v_old
      ||'''area_shape'',''sphere'','||E'\n'
      ||'''area_propagation'',''fireball_corner_spread_grid_flood_fill'','||E'\n';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_POLICY_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='''line_of_effect'',''total_cover_blocks_point_area''';
  v_new:='''line_of_effect'',''fireball_corner_spread_grid_flood_fill''';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_LINE_POLICY_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$fireball_target_selector$;

ALTER FUNCTION gm_s02.scene_fireball_point_sphere_area_target_ids_2014(
  uuid,uuid,text,integer,integer,integer,integer,boolean
) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.scene_fireball_point_sphere_area_target_ids_2014(
  uuid,uuid,text,integer,integer,integer,integer,boolean
) FROM PUBLIC,anon,authenticated,service_role;

-- Make the S-02 receipt use the Fireball-only creature selector. Other point
-- sphere spells continue to use the ordinary direct-line-of-effect selector.
DO $fireball_receipt_selector$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_roll_gm_spell_area_save_v2(uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text,integer,integer)'::regprocedure
  );
  v_old:=$old$      v_scene_targets:=gm_s02.scene_point_sphere_area_target_ids_2014(
        p_room_id,p_encounter_id,p_caster_member_id::text,p_area_origin_x,p_area_origin_y,
        v_area_radius_cells,v_area_range_cells,v_area_exclude_caster
      );$old$;
  v_new:=$new$      IF p_spell_id='fireball' THEN
        v_scene_targets:=gm_s02.scene_fireball_point_sphere_area_target_ids_2014(
          p_room_id,p_encounter_id,p_caster_member_id::text,p_area_origin_x,p_area_origin_y,
          v_area_radius_cells,v_area_range_cells,v_area_exclude_caster
        );
      ELSE
        v_scene_targets:=gm_s02.scene_point_sphere_area_target_ids_2014(
          p_room_id,p_encounter_id,p_caster_member_id::text,p_area_origin_x,p_area_origin_y,
          v_area_radius_cells,v_area_range_cells,v_area_exclude_caster
        );
      END IF;$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_RECEIPT_SELECTOR_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$fireball_receipt_selector$;

ALTER FUNCTION public.s02_roll_gm_spell_area_save_v2(
  uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text,integer,integer
) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_roll_gm_spell_area_save_v2(
  uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text,integer,integer
) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_spell_area_save_v2(
  uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text,integer,integer
) TO service_role;

-- Fireball's object selector uses the same immutable reachable-cell set and
-- exports the creature IDs from its authoritative preflight for the owner to
-- compare against the signed S-02 receipt.
DO $fireball_object_selector$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'gm_s02.scene_point_sphere_flammable_object_ids_2014(uuid,uuid,text,integer,integer,integer,integer)'::regprocedure
  );

  v_old:='  v_point_check jsonb;';
  v_new:=v_old||E'\n  v_fireball_area jsonb;\n  v_fireball_cells jsonb;';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OBJECT_SELECTOR_DECLARATION_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$  v_point_check:=gm_s02.scene_point_sphere_area_target_ids_2014(
    p_room_id,p_encounter_id,p_caster_actor_id,p_origin_x,p_origin_y,
    p_radius_cells,p_range_cells,false
  );$old$;
  v_new:=$new$  v_point_check:=gm_s02.scene_fireball_point_sphere_area_target_ids_2014(
    p_room_id,p_encounter_id,p_caster_actor_id,p_origin_x,p_origin_y,
    p_radius_cells,p_range_cells,false
  );$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OBJECT_SELECTOR_TARGET_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$  IF NOT FOUND OR v_scene.revision IS DISTINCT FROM (v_point_check->>'scene_revision')::bigint THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_SCENE_SPHERE_OBJECT_SCENE_REVISION_CHANGED');
  END IF;$old$;
  v_new:=v_old||E'\n'
      ||'  v_fireball_area:=gm_scene.fireball_area_reachable_cells_2014(v_scene.scene_json,p_origin_x,p_origin_y,p_radius_cells);'||E'\n'
      ||'  IF v_fireball_area->>''status'' IS DISTINCT FROM ''ready'''||E'\n'
      ||'     OR jsonb_typeof(v_fireball_area->''cells'') IS DISTINCT FROM ''array'' THEN'||E'\n'
      ||'    RETURN jsonb_build_object(''status'',''rejected'',''error_code'',coalesce(v_fireball_area->>''error_code'',''S02_FIREBALL_OBJECT_SPREAD_UNAVAILABLE''),''scene_revision'',v_scene.revision);'||E'\n'
      ||'  END IF;'||E'\n'
      ||'  v_fireball_cells:=v_fireball_area->''cells'';';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OBJECT_SELECTOR_REACHABILITY_INSERT_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$            v_line_of_effect:=gm_scene.area_effect_path_clear_2014(
              v_scene.scene_json,p_origin_x,p_origin_y,v_cell_x,v_cell_y
            );$old$;
  v_new:=$new$            v_line_of_effect:=v_fireball_cells @> jsonb_build_array(jsonb_build_array(v_cell_x,v_cell_y));$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OBJECT_SELECTOR_CELL_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$    'object_target_policy','asset_flammable_true_unworn_uncarried_unburned'
  );$old$;
  v_new:=$new$    'object_target_policy','asset_flammable_true_unworn_uncarried_unburned',
    'target_actor_ids',v_point_check->'target_actor_ids',
    'area_propagation','fireball_corner_spread_grid_flood_fill'
  );$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OBJECT_SELECTOR_RECEIPT_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$fireball_object_selector$;

ALTER FUNCTION gm_s02.scene_point_sphere_flammable_object_ids_2014(
  uuid,uuid,text,integer,integer,integer,integer
) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.scene_point_sphere_flammable_object_ids_2014(
  uuid,uuid,text,integer,integer,integer,integer
) FROM PUBLIC,anon,authenticated,service_role;

NOTIFY pgrst,'reload schema';
COMMIT;
 THEN
      RAISE EXCEPTION 'S02_FIREBALL_HAN_WALL_GEOMETRY_INVALID';
    END IF;
    v_sx:=(v_wall->>0)::double precision;
    v_sy:=(v_wall->>1)::double precision;
    v_sdx:=(v_wall->>2)::double precision-v_sx;
    v_sdy:=(v_wall->>3)::double precision-v_sy;
    v_denom:=v_dx*v_sdy-v_dy*v_sdx;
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
          v_t1:=(v_sx-v_ax)/v_dx;
          v_t2:=(v_sx+v_sdx-v_ax)/v_dx;
          IF greatest(least(v_t1,v_t2),0.000001)<least(greatest(v_t1,v_t2),0.999999) THEN
            RETURN false;
          END IF;
        ELSIF abs(v_dy)>0.000001 THEN
          v_t1:=(v_sy-v_ay)/v_dy;
          v_t2:=(v_sy+v_sdy-v_ay)/v_dy;
          IF greatest(least(v_t1,v_t2),0.000001)<least(greatest(v_t1,v_t2),0.999999) THEN
            RETURN false;
          END IF;
        END IF;
      END IF;
    END IF;
  END LOOP;

  v_segments:=p_scene #> '{geometry,coverSegments}';
  IF v_segments IS NOT NULL THEN
    IF jsonb_typeof(v_segments) IS DISTINCT FROM 'array' THEN
      RAISE EXCEPTION 'S02_FIREBALL_COVER_GEOMETRY_INVALID';
    END IF;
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
            v_t1:=(v_sx-v_ax)/v_dx;
            v_t2:=(v_sx+v_sdx-v_ax)/v_dx;
            IF greatest(least(v_t1,v_t2),0.000001)<least(greatest(v_t1,v_t2),0.999999) THEN
              RETURN false;
            END IF;
          ELSIF abs(v_dy)>0.000001 THEN
            v_t1:=(v_sy-v_ay)/v_dy;
            v_t2:=(v_sy+v_sdy-v_ay)/v_dy;
            IF greatest(least(v_t1,v_t2),0.000001)<least(greatest(v_t1,v_t2),0.999999) THEN
              RETURN false;
            END IF;
          END IF;
        END IF;
      END IF;
    END LOOP;
  END IF;

  RETURN true;
END;
$fn$;

ALTER FUNCTION gm_scene.fireball_cell_edge_clear_2014(jsonb,integer,integer,integer,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.fireball_cell_edge_clear_2014(jsonb,integer,integer,integer,integer)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION gm_scene.fireball_area_reachable_cells_2014(
  p_scene jsonb,
  p_origin_x integer,
  p_origin_y integer,
  p_radius_cells integer
) RETURNS jsonb
LANGUAGE plpgsql
IMMUTABLE
SECURITY DEFINER
SET search_path=pg_catalog,gm_scene
AS $fn$
DECLARE
  v_width integer;
  v_height integer;
  v_cells jsonb;
BEGIN
  IF jsonb_typeof(p_scene) IS DISTINCT FROM 'object'
     OR p_scene #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR coalesce(p_scene->>'type','') NOT IN ('orman','magara','han','zindan')
     OR coalesce(p_scene->>'width','') !~ '^[0-9]{1,3}$'
     OR coalesce(p_scene->>'height','') !~ '^[0-9]{1,3}$'
     OR p_origin_x IS NULL OR p_origin_y IS NULL
     OR p_radius_cells IS NULL OR p_radius_cells NOT BETWEEN 1 AND 12 THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_FIREBALL_SPREAD_SCENE_ORIGIN_INVALID');
  END IF;

  v_width:=(p_scene->>'width')::integer;
  v_height:=(p_scene->>'height')::integer;
  IF v_width NOT BETWEEN 1 AND 999 OR v_height NOT BETWEEN 1 AND 999
     OR p_origin_x<0 OR p_origin_y<0 OR p_origin_x>=v_width OR p_origin_y>=v_height THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_FIREBALL_SPREAD_ORIGIN_OUT_OF_BOUNDS');
  END IF;

  BEGIN
    IF p_scene #> '{geometry,coverSegments}' IS NOT NULL THEN
      IF jsonb_typeof(p_scene #> '{geometry,coverSegments}') IS DISTINCT FROM 'array' THEN
        RETURN jsonb_build_object('status','rejected','error_code','S02_FIREBALL_SPREAD_COVER_GEOMETRY_INVALID');
      END IF;
      PERFORM gm_scene.validate_cover_segments_2014(p_scene);
    END IF;

    WITH RECURSIVE area_cells(x,y) AS (
      SELECT gx.x,gy.y
        FROM generate_series(greatest(0,p_origin_x-p_radius_cells),
                             least(v_width-1,p_origin_x+p_radius_cells)) AS gx(x)
        CROSS JOIN generate_series(greatest(0,p_origin_y-p_radius_cells),
                                   least(v_height-1,p_origin_y+p_radius_cells)) AS gy(y)
       WHERE power((gx.x+0.5)-(p_origin_x+0.5),2)
             +power((gy.y+0.5)-(p_origin_y+0.5),2)<=power(p_radius_cells,2)
    ),
    reachable(x,y) AS (
      SELECT p_origin_x,p_origin_y
      UNION
      SELECT next_cell.x,next_cell.y
        FROM reachable current_cell
        CROSS JOIN LATERAL (VALUES
          (current_cell.x+1,current_cell.y),
          (current_cell.x-1,current_cell.y),
          (current_cell.x,current_cell.y+1),
          (current_cell.x,current_cell.y-1)
        ) AS next_cell(x,y)
        JOIN area_cells candidate
          ON candidate.x=next_cell.x AND candidate.y=next_cell.y
       WHERE gm_scene.area_effect_path_clear_2014(
         p_scene,current_cell.x,current_cell.y,next_cell.x,next_cell.y
       )
    )
    SELECT coalesce(
      jsonb_agg(jsonb_build_array(x,y) ORDER BY y,x),
      '[]'::jsonb
    )
      INTO v_cells
      FROM reachable;
  EXCEPTION WHEN OTHERS THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_FIREBALL_SPREAD_GEOMETRY_INVALID');
  END;

  IF jsonb_typeof(v_cells) IS DISTINCT FROM 'array'
     OR NOT (v_cells @> jsonb_build_array(jsonb_build_array(p_origin_x,p_origin_y))) THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_FIREBALL_SPREAD_ORIGIN_NOT_REACHABLE');
  END IF;

  RETURN jsonb_build_object(
    'status','ready',
    'cells',v_cells,
    'area_shape','sphere',
    'area_origin',jsonb_build_object('kind','point','x',p_origin_x,'y',p_origin_y,'radius_cells',p_radius_cells),
    'area_propagation','fireball_corner_spread_grid_flood_fill',
    'blocked_edges','opaque_walls_and_total_cover_segments'
  );
END;
$fn$;

ALTER FUNCTION gm_scene.fireball_area_reachable_cells_2014(jsonb,integer,integer,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.fireball_area_reachable_cells_2014(jsonb,integer,integer,integer)
  FROM PUBLIC,anon,authenticated,service_role;

-- Clone the ordinary point-sphere selector without changing its semantics for
-- any other spell. Only the creature-cell membership rule and total-cover
-- projection differ for Fireball; caster range/origin, roster, token binding,
-- movement, footprint and revision checks remain identical.
DO $fireball_target_selector$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'gm_s02.scene_point_sphere_area_target_ids_2014(uuid,uuid,text,integer,integer,integer,integer,boolean)'::regprocedure
  );

  v_old:='CREATE OR REPLACE FUNCTION gm_s02.scene_point_sphere_area_target_ids_2014(';
  v_new:='CREATE OR REPLACE FUNCTION gm_s02.scene_fireball_point_sphere_area_target_ids_2014(';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_NAME_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=' v_cover jsonb;';
  v_new:=v_old||E'\n v_fireball_area jsonb;\n v_fireball_cells jsonb;';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_DECLARATION_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=' FOR v_actor_id IN SELECT actor_id FROM gm_combat.combatant_states';
  v_new:=E' v_fireball_area:=gm_scene.fireball_area_reachable_cells_2014(\n'
      ||E'   v_scene.scene_json,p_origin_x,p_origin_y,p_radius_cells\n'
      ||E' );\n'
      ||E' IF v_fireball_area->>''status'' IS DISTINCT FROM ''ready''\n'
      ||E'    OR jsonb_typeof(v_fireball_area->''cells'') IS DISTINCT FROM ''array'' THEN\n'
      ||E'   RETURN jsonb_build_object(''status'',''rejected'',\n'
      ||E'     ''error_code'',coalesce(v_fireball_area->>''error_code'',''S02_FIREBALL_SPREAD_SELECTION_UNAVAILABLE''),\n'
      ||E'     ''scene_revision'',v_scene.revision);\n'
      ||E' END IF;\n'
      ||E' v_fireball_cells:=v_fireball_area->''cells'';\n'
      ||v_old;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_REACHABILITY_INSERT_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='       AND gm_scene.area_effect_path_clear_2014(v_scene.scene_json,p_origin_x,p_origin_y,v_to_x,v_to_y) THEN';
  v_new:='       AND v_fireball_cells @> jsonb_build_array(jsonb_build_array(v_to_x,v_to_y)) THEN';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_CELL_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$   IF v_cover->>'status' IS DISTINCT FROM 'ok'
      OR coalesce(v_cover->>'cover_level','') NOT IN ('none','half','three_quarters','total') THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_POINT_AREA_COVER_DATA_INVALID',
      'actor_id',v_actor_id,'scene_revision',v_scene.revision);
   END IF;$old$;
  v_new:=$new$   -- A reachable cell behind a corner is still in Fireball's area.
   -- It has no direct cover ray to measure, so do not let the ordinary point
   -- selector's total-cover projection erase this Fireball-only target.
   IF v_cover->>'status'='total_cover' OR v_cover->>'cover_level'='total' THEN
    v_cover:=jsonb_build_object('status','ok','cover_level','none','ac_bonus',0,'dex_save_bonus',0);
   END IF;
   IF v_cover->>'status' IS DISTINCT FROM 'ok'
      OR coalesce(v_cover->>'cover_level','') NOT IN ('none','half','three_quarters','total') THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_POINT_AREA_COVER_DATA_INVALID',
      'actor_id',v_actor_id,'scene_revision',v_scene.revision);
   END IF;$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_TOTAL_COVER_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='''target_selection'',''server_scene_authoritative'','||E'\n';
  v_new:=v_old
      ||'''area_shape'',''sphere'','||E'\n'
      ||'''area_propagation'',''fireball_corner_spread_grid_flood_fill'','||E'\n';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_POLICY_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='''line_of_effect'',''total_cover_blocks_point_area''';
  v_new:='''line_of_effect'',''fireball_corner_spread_grid_flood_fill''';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_TARGET_SELECTOR_LINE_POLICY_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$fireball_target_selector$;

ALTER FUNCTION gm_s02.scene_fireball_point_sphere_area_target_ids_2014(
  uuid,uuid,text,integer,integer,integer,integer,boolean
) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.scene_fireball_point_sphere_area_target_ids_2014(
  uuid,uuid,text,integer,integer,integer,integer,boolean
) FROM PUBLIC,anon,authenticated,service_role;

-- Make the S-02 receipt use the Fireball-only creature selector. Other point
-- sphere spells continue to use the ordinary direct-line-of-effect selector.
DO $fireball_receipt_selector$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_roll_gm_spell_area_save_v2(uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text,integer,integer)'::regprocedure
  );
  v_old:=$old$      v_scene_targets:=gm_s02.scene_point_sphere_area_target_ids_2014(
        p_room_id,p_encounter_id,p_caster_member_id::text,p_area_origin_x,p_area_origin_y,
        v_area_radius_cells,v_area_range_cells,v_area_exclude_caster
      );$old$;
  v_new:=$new$      IF p_spell_id='fireball' THEN
        v_scene_targets:=gm_s02.scene_fireball_point_sphere_area_target_ids_2014(
          p_room_id,p_encounter_id,p_caster_member_id::text,p_area_origin_x,p_area_origin_y,
          v_area_radius_cells,v_area_range_cells,v_area_exclude_caster
        );
      ELSE
        v_scene_targets:=gm_s02.scene_point_sphere_area_target_ids_2014(
          p_room_id,p_encounter_id,p_caster_member_id::text,p_area_origin_x,p_area_origin_y,
          v_area_radius_cells,v_area_range_cells,v_area_exclude_caster
        );
      END IF;$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_RECEIPT_SELECTOR_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$fireball_receipt_selector$;

ALTER FUNCTION public.s02_roll_gm_spell_area_save_v2(
  uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text,integer,integer
) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_roll_gm_spell_area_save_v2(
  uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text,integer,integer
) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_spell_area_save_v2(
  uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text,integer,integer
) TO service_role;

-- Fireball's object selector uses the same immutable reachable-cell set and
-- exports the creature IDs from its authoritative preflight for the owner to
-- compare against the signed S-02 receipt.
DO $fireball_object_selector$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'gm_s02.scene_point_sphere_flammable_object_ids_2014(uuid,uuid,text,integer,integer,integer,integer)'::regprocedure
  );

  v_old:='  v_point_check jsonb;';
  v_new:=v_old||E'\n  v_fireball_area jsonb;\n  v_fireball_cells jsonb;';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OBJECT_SELECTOR_DECLARATION_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$  v_point_check:=gm_s02.scene_point_sphere_area_target_ids_2014(
    p_room_id,p_encounter_id,p_caster_actor_id,p_origin_x,p_origin_y,
    p_radius_cells,p_range_cells,false
  );$old$;
  v_new:=$new$  v_point_check:=gm_s02.scene_fireball_point_sphere_area_target_ids_2014(
    p_room_id,p_encounter_id,p_caster_actor_id,p_origin_x,p_origin_y,
    p_radius_cells,p_range_cells,false
  );$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OBJECT_SELECTOR_TARGET_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$  IF NOT FOUND OR v_scene.revision IS DISTINCT FROM (v_point_check->>'scene_revision')::bigint THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_SCENE_SPHERE_OBJECT_SCENE_REVISION_CHANGED');
  END IF;$old$;
  v_new:=v_old||E'\n'
      ||'  v_fireball_area:=gm_scene.fireball_area_reachable_cells_2014(v_scene.scene_json,p_origin_x,p_origin_y,p_radius_cells);'||E'\n'
      ||'  IF v_fireball_area->>''status'' IS DISTINCT FROM ''ready'''||E'\n'
      ||'     OR jsonb_typeof(v_fireball_area->''cells'') IS DISTINCT FROM ''array'' THEN'||E'\n'
      ||'    RETURN jsonb_build_object(''status'',''rejected'',''error_code'',coalesce(v_fireball_area->>''error_code'',''S02_FIREBALL_OBJECT_SPREAD_UNAVAILABLE''),''scene_revision'',v_scene.revision);'||E'\n'
      ||'  END IF;'||E'\n'
      ||'  v_fireball_cells:=v_fireball_area->''cells'';';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OBJECT_SELECTOR_REACHABILITY_INSERT_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$            v_line_of_effect:=gm_scene.area_effect_path_clear_2014(
              v_scene.scene_json,p_origin_x,p_origin_y,v_cell_x,v_cell_y
            );$old$;
  v_new:=$new$            v_line_of_effect:=v_fireball_cells @> jsonb_build_array(jsonb_build_array(v_cell_x,v_cell_y));$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OBJECT_SELECTOR_CELL_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$    'object_target_policy','asset_flammable_true_unworn_uncarried_unburned'
  );$old$;
  v_new:=$new$    'object_target_policy','asset_flammable_true_unworn_uncarried_unburned',
    'target_actor_ids',v_point_check->'target_actor_ids',
    'area_propagation','fireball_corner_spread_grid_flood_fill'
  );$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OBJECT_SELECTOR_RECEIPT_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$fireball_object_selector$;

ALTER FUNCTION gm_s02.scene_point_sphere_flammable_object_ids_2014(
  uuid,uuid,text,integer,integer,integer,integer
) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.scene_point_sphere_flammable_object_ids_2014(
  uuid,uuid,text,integer,integer,integer,integer
) FROM PUBLIC,anon,authenticated,service_role;

NOTIFY pgrst,'reload schema';
COMMIT;
