-- D&D 5e 2014 Burning Hands: explicit asset flammability and cone object selection.
-- Missing flammability metadata is always false; only curated catalog entries are ignitable.
BEGIN;

DO $flammable_assets$
DECLARE
  v_updated integer;
  v_expected constant integer:=11;
BEGIN
  UPDATE gm_scene.asset_catalog
     SET asset_json=jsonb_set(
       coalesce(asset_json,'{}'::jsonb),
       '{gameplayProperties,flammable}',
       'true'::jsonb,
       true
     )
   WHERE (asset_id,asset_version) IN (
     ('gm.tundra.firewood_stack','1.0.0'),
     ('gm.undercroft.straw_pallet_bundle','1.0.0'),
     ('gm.manor.royal_standard_rug','1.0.0'),
     ('gm.manor.tapestry_panel','1.0.0'),
     ('prop_bed_double_01','1.2.0'),
     ('prop_bed_single_01','1.2.0'),
     ('prop_chest_wood_01','1.2.0'),
     ('prop_sea_cargo_cargo_bale_01','1.0.0'),
     ('prop_table_large_01','1.2.0'),
     ('prop_table_round_01','1.2.0'),
     ('prop_temple_prayer_rug_01','1.2.0')
   );
  GET DIAGNOSTICS v_updated=ROW_COUNT;
  IF v_updated<>v_expected THEN
    RAISE EXCEPTION 'S02_BURNING_HANDS_FLAMMABLE_ASSET_CATALOG_INCOMPLETE: expected %, updated %',
      v_expected,v_updated;
  END IF;
END;
$flammable_assets$;


CREATE OR REPLACE FUNCTION gm_s02.object_footprint_cell_intersects_2014(
  p_anchor_x double precision,
  p_anchor_y double precision,
  p_width double precision,
  p_height double precision,
  p_anchor_local_x double precision,
  p_anchor_local_y double precision,
  p_rotation_degrees double precision,
  p_cell_x integer,
  p_cell_y integer
) RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
SET search_path=pg_catalog
AS $fn$
DECLARE
  v_angle double precision;
  v_cos double precision;
  v_sin double precision;
  v_corner_local_x double precision[];
  v_corner_local_y double precision[];
  v_corner_x double precision[];
  v_corner_y double precision[];
  v_square_x double precision[]:=ARRAY[p_cell_x::double precision,(p_cell_x+1)::double precision,
                                       (p_cell_x+1)::double precision,p_cell_x::double precision];
  v_square_y double precision[]:=ARRAY[p_cell_y::double precision,p_cell_y::double precision,
                                       (p_cell_y+1)::double precision,(p_cell_y+1)::double precision];
  v_axis_x double precision;
  v_axis_y double precision;
  v_rect_min double precision;
  v_rect_max double precision;
  v_square_min double precision;
  v_square_max double precision;
  v_projection double precision;
  v_axis_index integer;
  v_corner_index integer;
BEGIN
  IF p_anchor_x IS NULL OR p_anchor_y IS NULL OR
     p_width IS NULL OR p_height IS NULL OR
     p_anchor_local_x IS NULL OR p_anchor_local_y IS NULL OR
     p_rotation_degrees IS NULL OR p_cell_x IS NULL OR p_cell_y IS NULL OR
     p_width<=0 OR p_width>60 OR p_height<=0 OR p_height>44 OR
     p_anchor_local_x NOT BETWEEN 0 AND 1 OR p_anchor_local_y NOT BETWEEN 0 AND 1 THEN
    RAISE EXCEPTION 'S02_OBJECT_FOOTPRINT_GEOMETRY_INPUT_INVALID' USING ERRCODE='22023';
  END IF;

  v_angle:=radians(mod(mod(p_rotation_degrees::numeric,360)+360,360)::double precision);
  v_cos:=cos(v_angle);
  v_sin:=sin(v_angle);
  v_corner_local_x:=ARRAY[
    -p_anchor_local_x*p_width,
    (1-p_anchor_local_x)*p_width,
    (1-p_anchor_local_x)*p_width,
    -p_anchor_local_x*p_width
  ];
  v_corner_local_y:=ARRAY[
    -p_anchor_local_y*p_height,
    -p_anchor_local_y*p_height,
    (1-p_anchor_local_y)*p_height,
    (1-p_anchor_local_y)*p_height
  ];
  v_corner_x:=ARRAY[]::double precision[];
  v_corner_y:=ARRAY[]::double precision[];
  FOR v_corner_index IN 1..4 LOOP
    v_corner_x:=array_append(v_corner_x,
      p_anchor_x+v_corner_local_x[v_corner_index]*v_cos-v_corner_local_y[v_corner_index]*v_sin);
    v_corner_y:=array_append(v_corner_y,
      p_anchor_y+v_corner_local_x[v_corner_index]*v_sin+v_corner_local_y[v_corner_index]*v_cos);
  END LOOP;

  -- Separating Axis Theorem: world X/Y plus the rectangle's rotated local axes.
  FOR v_axis_index IN 1..4 LOOP
    CASE v_axis_index
      WHEN 1 THEN v_axis_x:=1; v_axis_y:=0;
      WHEN 2 THEN v_axis_x:=0; v_axis_y:=1;
      WHEN 3 THEN v_axis_x:=v_cos; v_axis_y:=v_sin;
      ELSE v_axis_x:=-v_sin; v_axis_y:=v_cos;
    END CASE;

    v_rect_min:=NULL; v_rect_max:=NULL;
    v_square_min:=NULL; v_square_max:=NULL;
    FOR v_corner_index IN 1..4 LOOP
      v_projection:=v_corner_x[v_corner_index]*v_axis_x+v_corner_y[v_corner_index]*v_axis_y;
      v_rect_min:=CASE WHEN v_rect_min IS NULL THEN v_projection ELSE least(v_rect_min,v_projection) END;
      v_rect_max:=CASE WHEN v_rect_max IS NULL THEN v_projection ELSE greatest(v_rect_max,v_projection) END;

      v_projection:=v_square_x[v_corner_index]*v_axis_x+v_square_y[v_corner_index]*v_axis_y;
      v_square_min:=CASE WHEN v_square_min IS NULL THEN v_projection ELSE least(v_square_min,v_projection) END;
      v_square_max:=CASE WHEN v_square_max IS NULL THEN v_projection ELSE greatest(v_square_max,v_projection) END;
    END LOOP;

    IF least(v_rect_max,v_square_max)-greatest(v_rect_min,v_square_min)<=0.0000001 THEN
      RETURN false;
    END IF;
  END LOOP;
  RETURN true;
END;
$fn$;

ALTER FUNCTION gm_s02.object_footprint_cell_intersects_2014(double precision,double precision,double precision,double precision,double precision,double precision,double precision,integer,integer)
  OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.object_footprint_cell_intersects_2014(double precision,double precision,double precision,double precision,double precision,double precision,double precision,integer,integer)
  FROM PUBLIC,anon,authenticated,service_role;


CREATE OR REPLACE FUNCTION gm_s02.scene_self_cone_flammable_object_ids_2014(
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
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_cone_check jsonb;
  v_entity record;
  v_cell_x integer;
  v_cell_y integer;
  v_min_x integer;
  v_max_x integer;
  v_min_y integer;
  v_max_y integer;
  v_width double precision;
  v_height double precision;
  v_anchor_x double precision;
  v_anchor_y double precision;
  v_rotation double precision;
  v_angle double precision;
  v_cos double precision;
  v_sin double precision;
  v_local_x double precision;
  v_local_y double precision;
  v_corner_x double precision[];
  v_corner_y double precision[];
  v_i integer;
  v_in_cone boolean;
  v_line_of_effect boolean;
  v_object_ids text[]:=ARRAY[]::text[];
  v_entity_count integer;
  v_pose_count integer;
  v_invalid_carried_count integer;
BEGIN
  IF p_room_id IS NULL OR p_encounter_id IS NULL OR
     coalesce(btrim(p_caster_actor_id),'')='' OR
     p_length_cells IS NULL OR p_length_cells NOT BETWEEN 1 AND 12 OR
     p_direction IS NULL OR
     p_direction NOT IN ('north','north_east','east','south_east','south','south_west','west','north_west') OR
     p_origin_x IS NULL OR p_origin_y IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_CONE_OBJECT_INPUT_INVALID');
  END IF;

  -- Reuse the exact scene/encounter/caster/origin validation from creature cone targeting.
  v_cone_check:=gm_s02.scene_self_cone_target_ids_2014(
    p_room_id,p_encounter_id,p_caster_actor_id,p_length_cells,p_direction,p_origin_x,p_origin_y
  );
  IF v_cone_check->>'status' IS DISTINCT FROM 'ready' THEN
    RETURN v_cone_check;
  END IF;
  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=p_room_id
   FOR SHARE;
  IF NOT FOUND OR v_scene.revision IS DISTINCT FROM (v_cone_check->>'scene_revision')::bigint THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_SCENE_CONE_OBJECT_SCENE_REVISION_CHANGED');
  END IF;

  IF jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_CONE_OBJECT_ENTITY_LIST_INVALID');
  END IF;

  SELECT count(*) INTO v_entity_count
    FROM jsonb_array_elements(v_scene.scene_json->'entities');
  WITH RECURSIVE entity_rows AS (
    SELECT value AS entity,
           value->>'id' AS id,
           coalesce(value->>'parentId',value->>'surfaceId') AS parent_id,
           (value->>'x')::double precision AS local_x,
           (value->>'y')::double precision AS local_y,
           coalesce((value->>'rotation')::double precision,0) AS local_rotation
      FROM jsonb_array_elements(v_scene.scene_json->'entities')
     WHERE jsonb_typeof(value)='object'
  ),
  world_poses AS (
    SELECT entity,id,parent_id,local_x AS world_x,local_y AS world_y,
           mod(mod(local_rotation::numeric,360)+360,360)::double precision AS world_rotation,
           ARRAY[id]::text[] AS path
      FROM entity_rows
     WHERE parent_id IS NULL
    UNION ALL
    SELECT child.entity,child.id,child.parent_id,
           parent.world_x+child.local_x*cos(radians(parent.world_rotation))
                         -child.local_y*sin(radians(parent.world_rotation)),
           parent.world_y+child.local_x*sin(radians(parent.world_rotation))
                         +child.local_y*cos(radians(parent.world_rotation)),
           mod(mod((parent.world_rotation+child.local_rotation)::numeric,360)+360,360)::double precision,
           parent.path||child.id
      FROM world_poses parent
      JOIN entity_rows child ON child.parent_id=parent.id
     WHERE NOT child.id=ANY(parent.path)
  )
  SELECT count(*) INTO v_pose_count FROM world_poses;
  IF v_pose_count<>v_entity_count THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_CONE_OBJECT_PARENT_CHAIN_INVALID',
      'scene_revision',v_scene.revision);
  END IF;

  SELECT count(*) INTO v_invalid_carried_count
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'kind'='object'
     AND (
       (e.value->'state' ? 'carried' AND jsonb_typeof(e.value->'state'->'carried')<>'boolean')
       OR (e.value->'state' ? 'worn' AND jsonb_typeof(e.value->'state'->'worn')<>'boolean')
       OR (e.value->'state' ? 'burning' AND jsonb_typeof(e.value->'state'->'burning')<>'boolean')
     );
  IF v_invalid_carried_count>0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_CONE_OBJECT_STATE_INVALID',
      'scene_revision',v_scene.revision);
  END IF;

  FOR v_entity IN
    WITH RECURSIVE entity_rows AS (
      SELECT value AS entity,
             value->>'id' AS id,
             coalesce(value->>'parentId',value->>'surfaceId') AS parent_id,
             (value->>'x')::double precision AS local_x,
             (value->>'y')::double precision AS local_y,
             coalesce((value->>'rotation')::double precision,0) AS local_rotation
        FROM jsonb_array_elements(v_scene.scene_json->'entities')
       WHERE jsonb_typeof(value)='object'
    ),
    world_poses AS (
      SELECT entity,id,parent_id,local_x AS world_x,local_y AS world_y,
             mod(mod(local_rotation::numeric,360)+360,360)::double precision AS world_rotation,
             ARRAY[id]::text[] AS path
        FROM entity_rows WHERE parent_id IS NULL
      UNION ALL
      SELECT child.entity,child.id,child.parent_id,
             parent.world_x+child.local_x*cos(radians(parent.world_rotation))
                           -child.local_y*sin(radians(parent.world_rotation)),
             parent.world_y+child.local_x*sin(radians(parent.world_rotation))
                           +child.local_y*cos(radians(parent.world_rotation)),
             mod(mod((parent.world_rotation+child.local_rotation)::numeric,360)+360,360)::double precision,
             parent.path||child.id
        FROM world_poses parent JOIN entity_rows child ON child.parent_id=parent.id
       WHERE NOT child.id=ANY(parent.path)
    )
    SELECT p.entity,p.world_x,p.world_y,p.world_rotation,a.asset_json
      FROM world_poses p
      JOIN gm_scene.asset_catalog a
        ON a.asset_id=p.entity->>'assetId'
       AND a.asset_version=p.entity->>'assetVersion'
     WHERE p.entity->>'kind'='object'
       AND a.asset_json->'gameplayProperties'->'flammable'='true'::jsonb
       AND coalesce(p.entity->'state'->>'carried','false')<>'true'
       AND coalesce(p.entity->'state'->>'worn','false')<>'true'
       AND coalesce(p.entity->'state'->>'burning','false')<>'true'
     ORDER BY p.entity->>'id'
  LOOP
    IF coalesce(v_entity.asset_json->>'footprintW','') !~ '^[0-9]+([.][0-9]+)?$'
       OR coalesce(v_entity.asset_json->>'footprintH','') !~ '^[0-9]+([.][0-9]+)?$'
       OR coalesce(v_entity.asset_json #>> '{anchor,x}','') !~ '^[0-9]+([.][0-9]+)?$'
       OR coalesce(v_entity.asset_json #>> '{anchor,y}','') !~ '^[0-9]+([.][0-9]+)?$' THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_CONE_OBJECT_ASSET_GEOMETRY_INVALID',
        'entity_id',v_entity.entity->>'id','scene_revision',v_scene.revision);
    END IF;
    v_width:=(v_entity.asset_json->>'footprintW')::double precision;
    v_height:=(v_entity.asset_json->>'footprintH')::double precision;
    v_anchor_x:=(v_entity.asset_json #>> '{anchor,x}')::double precision;
    v_anchor_y:=(v_entity.asset_json #>> '{anchor,y}')::double precision;
    v_rotation:=v_entity.world_rotation;
    v_angle:=radians(v_rotation);
    v_cos:=cos(v_angle);
    v_sin:=sin(v_angle);
    v_corner_x:=ARRAY[]::double precision[];
    v_corner_y:=ARRAY[]::double precision[];
    FOR v_i IN 1..4 LOOP
      v_local_x:=CASE v_i WHEN 1 THEN -v_anchor_x*v_width WHEN 2 THEN (1-v_anchor_x)*v_width
                          WHEN 3 THEN (1-v_anchor_x)*v_width ELSE -v_anchor_x*v_width END;
      v_local_y:=CASE v_i WHEN 1 THEN -v_anchor_y*v_height WHEN 2 THEN -v_anchor_y*v_height
                          WHEN 3 THEN (1-v_anchor_y)*v_height ELSE (1-v_anchor_y)*v_height END;
      v_corner_x:=array_append(v_corner_x,v_entity.world_x+v_local_x*v_cos-v_local_y*v_sin);
      v_corner_y:=array_append(v_corner_y,v_entity.world_y+v_local_x*v_sin+v_local_y*v_cos);
    END LOOP;
    v_min_x:=floor((SELECT min(x) FROM unnest(v_corner_x) AS x))::integer;
    v_max_x:=ceil((SELECT max(x) FROM unnest(v_corner_x) AS x))::integer-1;
    v_min_y:=floor((SELECT min(y) FROM unnest(v_corner_y) AS y))::integer;
    v_max_y:=ceil((SELECT max(y) FROM unnest(v_corner_y) AS y))::integer-1;
    v_in_cone:=false;
    v_line_of_effect:=false;
    FOR v_cell_x IN v_min_x..v_max_x LOOP
      FOR v_cell_y IN v_min_y..v_max_y LOOP
        IF gm_s02.object_footprint_cell_intersects_2014(
          v_entity.world_x,v_entity.world_y,v_width,v_height,v_anchor_x,v_anchor_y,
          v_rotation,v_cell_x,v_cell_y
        ) AND gm_s02.cone_cell_intersects_2014(
          p_origin_x::double precision,p_origin_y::double precision,
          v_cell_x,v_cell_y,p_length_cells,p_direction
        ) THEN
          v_in_cone:=true;
          BEGIN
            v_line_of_effect:=gm_scene.area_line_of_effect_from_origin_2014(
              v_scene.scene_json,p_origin_x,p_origin_y,v_cell_x,v_cell_y
            );
          EXCEPTION WHEN OTHERS THEN
            RETURN jsonb_build_object('status','rejected',
              'error_code','S02_SCENE_CONE_OBJECT_SIGHT_DATA_INVALID',
              'entity_id',v_entity.entity->>'id','scene_revision',v_scene.revision);
          END;
          EXIT WHEN coalesce(v_line_of_effect,false);
        END IF;
      END LOOP;
      EXIT WHEN coalesce(v_line_of_effect,false);
    END LOOP;

    IF v_in_cone AND v_line_of_effect THEN
      v_object_ids:=array_append(v_object_ids,v_entity.entity->>'id');
    END IF;
  END LOOP;

  RETURN jsonb_build_object(
    'status','ready',
    'scene_revision',v_scene.revision,
    'object_entity_ids',to_jsonb(v_object_ids),
    'target_selection','server_scene_authoritative',
    'area_shape','cone',
    'area_direction',p_direction,
    'area_origin',jsonb_build_array(p_origin_x,p_origin_y),
    'area_length_cells',p_length_cells,
    'object_target_policy','asset_flammable_true_unworn_uncarried_unburned'
  );
END;
$fn$;

ALTER FUNCTION gm_s02.scene_self_cone_flammable_object_ids_2014(uuid,uuid,text,integer,text,integer,integer)
  OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.scene_self_cone_flammable_object_ids_2014(uuid,uuid,text,integer,text,integer,integer)
  FROM PUBLIC,anon,authenticated,service_role;

COMMIT;
