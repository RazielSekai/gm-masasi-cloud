BEGIN;

-- Fireball's point-origin sphere reuses the same immutable scene geometry and
-- asset_catalog material flag as Burning Hands, but uses a 20-foot point sphere.
-- Client object IDs are never accepted as input; this function derives them from
-- the locked authoritative scene revision.

CREATE OR REPLACE FUNCTION gm_s02.scene_point_sphere_flammable_object_ids_2014(
  p_room_id uuid,
  p_encounter_id uuid,
  p_caster_actor_id text,
  p_radius_cells integer,
  p_range_cells integer,
  p_origin_x integer,
  p_origin_y integer
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,gm_scene,gm_combat,gm_s02
AS $fn$
DECLARE
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_point_check jsonb;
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
  v_in_sphere boolean;
  v_line_of_effect boolean;
  v_object_ids text[]:=ARRAY[]::text[];
  v_entity_count integer;
  v_pose_count integer;
  v_invalid_state_count integer;
BEGIN
  IF p_room_id IS NULL OR p_encounter_id IS NULL OR
     coalesce(btrim(p_caster_actor_id),'')='' OR
     p_radius_cells IS NULL OR p_radius_cells NOT BETWEEN 1 AND 12 OR
     p_range_cells IS NULL OR p_range_cells NOT BETWEEN 1 AND 60 OR
     p_origin_x IS NULL OR p_origin_y IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_SPHERE_OBJECT_INPUT_INVALID');
  END IF;

  -- Reuse the scene/encounter/roster/caster/range/origin checks from creature sphere targeting.
  v_point_check:=gm_s02.scene_point_sphere_area_target_ids_2014(
    p_room_id,p_encounter_id,p_caster_actor_id,p_origin_x,p_origin_y,
    p_radius_cells,p_range_cells,false
  );
  IF v_point_check->>'status' IS DISTINCT FROM 'ready' THEN
    RETURN v_point_check;
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=p_room_id
   FOR SHARE;
  IF NOT FOUND OR v_scene.revision IS DISTINCT FROM (v_point_check->>'scene_revision')::bigint THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_SCENE_SPHERE_OBJECT_SCENE_REVISION_CHANGED');
  END IF;

  IF jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_SPHERE_OBJECT_ENTITY_LIST_INVALID');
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
    RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_SPHERE_OBJECT_PARENT_CHAIN_INVALID',
      'scene_revision',v_scene.revision);
  END IF;

  SELECT count(*) INTO v_invalid_state_count
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'kind'='object'
     AND (
       (e.value->'state' ? 'carried' AND jsonb_typeof(e.value->'state'->'carried')<>'boolean')
       OR (e.value->'state' ? 'worn' AND jsonb_typeof(e.value->'state'->'worn')<>'boolean')
       OR (e.value->'state' ? 'burning' AND jsonb_typeof(e.value->'state'->'burning')<>'boolean')
     );
  IF v_invalid_state_count>0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_SPHERE_OBJECT_STATE_INVALID',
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
      RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_SPHERE_OBJECT_ASSET_GEOMETRY_INVALID',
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
    v_in_sphere:=false;
    v_line_of_effect:=false;
    FOR v_cell_x IN v_min_x..v_max_x LOOP
      FOR v_cell_y IN v_min_y..v_max_y LOOP
        IF gm_s02.object_footprint_cell_intersects_2014(
          v_entity.world_x,v_entity.world_y,v_width,v_height,v_anchor_x,v_anchor_y,
          v_rotation,v_cell_x,v_cell_y
        ) AND power((v_cell_x+0.5)-(p_origin_x+0.5),2)
              +power((v_cell_y+0.5)-(p_origin_y+0.5),2)<=power(p_radius_cells,2) THEN
          v_in_sphere:=true;
          BEGIN
            v_line_of_effect:=gm_scene.area_effect_path_clear_2014(
              v_scene.scene_json,p_origin_x,p_origin_y,v_cell_x,v_cell_y
            );
          EXCEPTION WHEN OTHERS THEN
            RETURN jsonb_build_object('status','rejected',
              'error_code','S02_SCENE_SPHERE_OBJECT_SIGHT_DATA_INVALID',
              'entity_id',v_entity.entity->>'id','scene_revision',v_scene.revision);
          END;
          EXIT WHEN coalesce(v_line_of_effect,false);
        END IF;
      END LOOP;
      EXIT WHEN coalesce(v_line_of_effect,false);
    END LOOP;

    IF v_in_sphere AND v_line_of_effect THEN
      v_object_ids:=array_append(v_object_ids,v_entity.entity->>'id');
    END IF;
  END LOOP;

  RETURN jsonb_build_object(
    'status','ready',
    'scene_revision',v_scene.revision,
    'object_entity_ids',to_jsonb(v_object_ids),
    'target_selection','server_scene_authoritative',
    'area_shape','sphere',
    'area_origin',jsonb_build_object('kind','point','x',p_origin_x,'y',p_origin_y,'radius_cells',p_radius_cells),
    'object_target_policy','asset_flammable_true_unworn_uncarried_unburned'
  );
END;
$fn$;

ALTER FUNCTION gm_s02.scene_point_sphere_flammable_object_ids_2014(uuid,uuid,text,integer,integer,integer,integer)
  OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.scene_point_sphere_flammable_object_ids_2014(uuid,uuid,text,integer,integer,integer,integer)
  FROM PUBLIC,anon,authenticated,service_role;

COMMIT;
