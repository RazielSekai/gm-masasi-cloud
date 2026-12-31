BEGIN;

CREATE OR REPLACE FUNCTION gm_s02.scene_point_sphere_flammable_object_ids_2014(
  p_room_id uuid,p_encounter_id uuid,p_caster_actor_id text,
  p_radius_cells integer,p_range_cells integer,p_origin_x integer,p_origin_y integer
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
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
  IF p_room_id IS NULL OR p_encounter_id IS NULL OR coalesce(btrim(p_caster_actor_id),'')=''
     OR p_radius_cells NOT BETWEEN 1 AND 12 OR p_range_cells NOT BETWEEN 1 AND 60
     OR p_origin_x IS NULL OR p_origin_y IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_SPHERE_OBJECT_INPUT_INVALID');
  END IF;

  v_point_check:=gm_s02.scene_point_sphere_area_target_ids_2014(
    p_room_id,p_encounter_id,p_caster_actor_id,p_origin_x,p_origin_y,
    p_radius_cells,p_range_cells,false
  );
  IF v_point_check->>'status' IS DISTINCT FROM 'ready' THEN
    RETURN v_point_check;
  END IF;
  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=p_room_id FOR SHARE;
  IF NOT FOUND OR v_scene.revision IS DISTINCT FROM (v_point_check->>'scene_revision')::bigint THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_SCENE_SPHERE_OBJECT_SCENE_REVISION_CHANGED');
  END IF;
  IF jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_SPHERE_OBJECT_ENTITY_LIST_INVALID');
  END IF;
  SELECT count(*) INTO v_entity_count FROM jsonb_array_elements(v_scene.scene_json->'entities');

  WITH RECURSIVE entity_rows AS (
    SELECT value AS entity,value->>'id' AS id,
      coalesce(value->>'parentId',value->>'surfaceId') AS parent_id,
      (value->>'x')::double precision AS local_x,(value->>'y')::double precision AS local_y,
      coalesce((value->>'rotation')::double precision,0) AS local_rotation
    FROM jsonb_array_elements(v_scene.scene_json->'entities') WHERE jsonb_typeof(value)='object'
  ), world_poses AS (
    SELECT entity,id,parent_id,local_x AS world_x,local_y AS world_y,
      mod(mod(local_rotation::numeric,360)+360,360)::double precision AS world_rotation,
      ARRAY[id]::text[] AS path
    FROM entity_rows WHERE parent_id IS NULL
    UNION ALL
    SELECT child.entity,child.id,child.parent_id,
      parent.world_x+child.local_x*cos(radians(parent.world_rotation))-child.local_y*sin(radians(parent.world_rotation)),
      parent.world_y+child.local_x*sin(radians(parent.world_rotation))+child.local_y*cos(radians(parent.world_rotation)),
      mod(mod((parent.world_rotation+child.local_rotation)::numeric,360)+360,360)::double precision,
      parent.path||child.id
    FROM world_poses parent JOIN entity_rows child ON child.parent_id=parent.id
    WHERE NOT child.id=ANY(parent.path)
  )
  SELECT count(*) INTO v_pose_count FROM world_poses;
  IF v_pose_count<>v_entity_count THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_SPHERE_OBJECT_PARENT_CHAIN_INVALID',
      'scene_revision',v_scene.revision);
  END IF;

  SELECT count(*) INTO v_invalid_state_count
  FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
  WHERE e.value->>'kind'='object' AND (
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
      SELECT value AS entity,value->>'id' AS id,
        coalesce(value->>'parentId',value->>'surfaceId') AS parent_id,
        (value->>'x')::double precision AS local_x,(value->>'y')::double precision AS local_y,
        coalesce((value->>'rotation')::double precision,0) AS local_rotation
      FROM jsonb_array_elements(v_scene.scene_json->'entities') WHERE jsonb_typeof(value)='object'
    ), world_poses AS (
      SELECT entity,id,parent_id,local_x AS world_x,local_y AS world_y,
        mod(mod(local_rotation::numeric,360)+360,360)::double precision AS world_rotation,
        ARRAY[id]::text[] AS path
      FROM entity_rows WHERE parent_id IS NULL
      UNION ALL
      SELECT child.entity,child.id,child.parent_id,
        parent.world_x+child.local_x*cos(radians(parent.world_rotation))-child.local_y*sin(radians(parent.world_rotation)),
        parent.world_y+child.local_x*sin(radians(parent.world_rotation))+child.local_y*cos(radians(parent.world_rotation)),
        mod(mod((parent.world_rotation+child.local_rotation)::numeric,360)+360,360)::double precision,
        parent.path||child.id
      FROM world_poses parent JOIN entity_rows child ON child.parent_id=parent.id
      WHERE NOT child.id=ANY(parent.path)
    )
    SELECT p.entity,p.world_x,p.world_y,p.world_rotation,a.asset_json
    FROM world_poses p
    JOIN gm_scene.asset_catalog a ON a.asset_id=p.entity->>'assetId' AND a.asset_version=p.entity->>'assetVersion'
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
    v_cos:=cos(v_angle); v_sin:=sin(v_angle);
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
    v_in_sphere:=false; v_line_of_effect:=false;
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
            RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_SPHERE_OBJECT_SIGHT_DATA_INVALID',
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

  RETURN jsonb_build_object('status','ready','scene_revision',v_scene.revision,
    'object_entity_ids',to_jsonb(v_object_ids),'target_selection','server_scene_authoritative',
    'area_shape','sphere','area_origin',jsonb_build_object('kind','point','x',p_origin_x,'y',p_origin_y,'radius_cells',p_radius_cells),
    'object_target_policy','asset_flammable_true_unworn_uncarried_unburned');
END;
$fn$;

ALTER FUNCTION gm_s02.scene_point_sphere_flammable_object_ids_2014(uuid,uuid,text,integer,integer,integer,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.scene_point_sphere_flammable_object_ids_2014(uuid,uuid,text,integer,integer,integer,integer)
  FROM PUBLIC,anon,authenticated,service_role;

DO $fireball_point_sphere_s02$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_roll_gm_spell_area_save_v2(uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text,integer,integer)'::regprocedure
  );

  -- Idempotent Fireball retries bind to the signed request digest and origin;
  -- actor IDs are derived by the server after the scene selector runs.
  v_old:=$old$       OR v_parent.result->'target_actor_ids' IS DISTINCT FROM to_jsonb(v_target_actor_ids) THEN$old$;
  v_new:=$new$       OR (p_spell_id<>'fireball' AND v_parent.result->'target_actor_ids' IS DISTINCT FROM to_jsonb(v_target_actor_ids)) THEN$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_S02_IDEMPOTENT_TARGET_BINDING_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$    IF v_derived_target_ids IS DISTINCT FROM v_target_actor_ids THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_TARGET_SET_NOT_SCENE_DERIVED',
        'scene_revision',v_scene.revision,'expected_target_actor_ids',to_jsonb(v_derived_target_ids));
    END IF;$old$;
  v_new:=$new$    IF p_spell_id='fireball' THEN
      IF cardinality(v_target_actor_ids)<>0 THEN
        RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_FIREBALL_CLIENT_TARGETS_FORBIDDEN');
      END IF;
      v_target_actor_ids:=v_derived_target_ids;
    ELSIF v_derived_target_ids IS DISTINCT FROM v_target_actor_ids THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_TARGET_SET_NOT_SCENE_DERIVED',
        'scene_revision',v_scene.revision,'expected_target_actor_ids',to_jsonb(v_derived_target_ids));
    END IF;$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_S02_TARGETS_SERVER_DERIVE_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='  v_scene_targets jsonb;';
  v_new:=v_old||E'\n  v_object_selection jsonb;\n  v_object_ids text[]:=ARRAY[]::text[];';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_S02_VARIABLE_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='     OR coalesce(cardinality(p_target_actor_ids),0)<1';
  v_new:='     OR (coalesce(cardinality(p_target_actor_ids),0)<1 AND p_spell_id<>''fireball'')';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_S02_EMPTY_TARGET_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='  IF NOT FOUND OR v_spell.spell_level IS DISTINCT FROM p_slot_level';
  v_new:='  IF NOT FOUND OR v_spell.spell_level>p_slot_level OR p_slot_level>9';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_S02_SLOT_LEVEL_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='     OR jsonb_array_length(v_spell.effect_recipes)<>1 THEN';
  v_new:='     OR (p_spell_id<>''fireball'' AND jsonb_array_length(v_spell.effect_recipes)<>1)'||E'\n'||
         '     OR (p_spell_id=''fireball'' AND jsonb_array_length(v_spell.effect_recipes)<>2) THEN';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_S02_RECIPE_COUNT_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='     OR (v_effect->''damage''->''per_slot_level'' IS NOT NULL'||E'\n'||
         '         AND v_effect->''damage''->''per_slot_level''<>''null''::jsonb)'||E'\n';
  v_new:='     OR ((v_effect->''damage''->''per_slot_level'' IS NOT NULL'||E'\n'||
         '         AND v_effect->''damage''->''per_slot_level''<>''null''::jsonb)'||E'\n'||
         '         AND p_spell_id<>''fireball'')'||E'\n';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_S02_SLOT_SCALING_RECIPE_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='    RETURN jsonb_build_object(''status'',''unsupported'',''error_code'',''S02_SPELL_AREA_SAVE_RECIPE_UNSUPPORTED'');'||E'\n'||
         '  END IF;'||E'\n'||E'\n'||
         '  v_area:=v_effect->''target''->>''role''=''all_eligible_creatures''';
  v_new:='    RETURN jsonb_build_object(''status'',''unsupported'',''error_code'',''S02_SPELL_AREA_SAVE_RECIPE_UNSUPPORTED'');'||E'\n'||
         '  END IF;'||E'\n'||
         '  IF p_spell_id=''fireball'' AND NOT EXISTS ('||E'\n'||
         '    SELECT 1 FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)'||E'\n'||
         '    WHERE recipe.value->>''effect_id''=''fireball_ignite_unattended_flammable_objects'''||E'\n'||
         '      AND recipe.value->>''kind''=''object_ignition'''||E'\n'||
         '      AND recipe.value->''trigger''->>''event_type''=''spell_cast'''||E'\n'||
         '      AND recipe.value->''trigger''->>''actor_role''=''caster'''||E'\n'||
         '      AND recipe.value->''trigger''->>''activation''=''automatic'''||E'\n'||
         '      AND recipe.value->''target''->>''entity_type''=''object'''||E'\n'||
         '      AND recipe.value->''target''->>''role''=''affected_object'''||E'\n'||
         '      AND recipe.value->''target''->''area''->>''kind''=''point'''||E'\n'||
         '      AND recipe.value->''target''->''area''->>''shape''=''sphere'''||E'\n'||
         '      AND recipe.value->''target''->''area''->''area_size''->>''unit''=''feet'''||E'\n'||
         '      AND recipe.value->''target''->''area''->''area_size''->>''radius''=''20'''||E'\n'||
         '      AND recipe.value->''details''->>''excludes_worn_objects''=''true'''||E'\n'||
         '      AND recipe.value->''details''->>''excludes_carried_objects''=''true'''||E'\n'||
         '      AND recipe.value->''details''->>''ignites_flammable_objects''=''true'''||E'\n'||
         '  ) THEN'||E'\n'||
         '    RETURN jsonb_build_object(''status'',''unsupported'',''error_code'',''S02_SPELL_AREA_FIREBALL_OBJECT_RECIPE_INVALID'');'||E'\n'||
         '  END IF;'||E'\n'||E'\n'||
         '  v_area:=v_effect->''target''->>''role''=''all_eligible_creatures''';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_S02_OBJECT_RECIPE_INSERT_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='  v_formula_match:=regexp_match(v_damage_formula,';
  v_new:='  IF p_spell_id=''fireball'' THEN'||E'\n'||
         '    IF v_damage_formula<>''8d6'' OR v_effect->''damage''->>''type''<>''fire'''||E'\n'||
         '       OR v_effect->''save''->>''ability''<>''dexterity'''||E'\n'||
         '       OR v_effect->''target''->''area''->>''kind''<>''point'''||E'\n'||
         '       OR v_effect->''target''->''area''->>''shape''<>''sphere'''||E'\n'||
         '       OR v_effect->''target''->''area''->''area_size''->>''radius''<>''20'''||E'\n'||
         '       OR v_effect->''target''->''area''->''area_size''->>''unit''<>''feet'''||E'\n'||
         '       OR v_effect->''target''->''range''->>''distance''<>''150'''||E'\n'||
         '       OR v_effect->''target''->''range''->>''unit''<>''feet'''||E'\n'||
         '       OR v_effect->''damage''->''per_slot_level''->>''dice''<>''1d6'''||E'\n'||
         '       OR v_effect->''damage''->''per_slot_level''->>''type''<>''fire'''||E'\n'||
         '       OR p_slot_level<3 THEN'||E'\n'||
         '      RETURN jsonb_build_object(''status'',''unsupported'',''error_code'',''S02_SPELL_AREA_FIREBALL_RECIPE_INVALID'');'||E'\n'||
         '    END IF;'||E'\n'||
         '    v_damage_formula:=(8+(p_slot_level-3))::text||''d6'';'||E'\n'||
         '  END IF;'||E'\n'||
         '  v_formula_match:=regexp_match(v_damage_formula,';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_S02_FORMULA_SCALE_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='  SELECT array_agg(value ORDER BY value) INTO v_target_actor_ids FROM unnest(p_target_actor_ids) x(value);';
  v_new:='  SELECT coalesce(array_agg(value ORDER BY value),ARRAY[]::text[]) INTO v_target_actor_ids FROM unnest(p_target_actor_ids) x(value);';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_S02_EMPTY_TARGET_ARRAY_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- Fireball target IDs are never accepted from the caller. Use the scene-derived
  -- corner-spread set as the canonical target list for the per-target save loop.
  v_old:=$old$    IF v_derived_target_ids IS DISTINCT FROM v_target_actor_ids THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_TARGET_SET_NOT_SCENE_DERIVED',
        'scene_revision',v_scene.revision,'expected_target_actor_ids',to_jsonb(v_derived_target_ids));
    END IF;$old$;
  v_new:=$new$    IF p_spell_id='fireball' THEN
      IF cardinality(v_target_actor_ids)<>0 THEN
        RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_FIREBALL_CLIENT_TARGETS_FORBIDDEN');
      END IF;
      v_target_actor_ids:=v_derived_target_ids;
    ELSIF v_derived_target_ids IS DISTINCT FROM v_target_actor_ids THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_TARGET_SET_NOT_SCENE_DERIVED',
        'scene_revision',v_scene.revision,'expected_target_actor_ids',to_jsonb(v_derived_target_ids));
    END IF;$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_S02_TARGETS_SERVER_DERIVE_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='  v_response:=jsonb_build_object(';
  v_new:='  IF p_spell_id=''fireball'' THEN'||E'\n'||
         '    v_object_selection:=gm_s02.scene_point_sphere_flammable_object_ids_2014('||E'\n'||
         '      p_room_id,p_encounter_id,p_caster_member_id::text,v_area_radius_cells,v_area_range_cells,p_area_origin_x,p_area_origin_y'||E'\n'||
         '    );'||E'\n'||
         '    IF v_object_selection->>''status'' IS DISTINCT FROM ''ready'''||E'\n'||
         '       OR coalesce(v_object_selection->>''scene_revision'','''') !~ ''^[1-9][0-9]*$'''||E'\n'||
         '       OR (v_object_selection->>''scene_revision'')::bigint IS DISTINCT FROM v_scene.revision THEN'||E'\n'||
         '      RETURN jsonb_build_object(''status'',''conflict'',''error_code'',''S02_SPELL_AREA_OBJECT_TARGET_SELECTION_CONFLICT'');'||E'\n'||
         '    END IF;'||E'\n'||
         '    SELECT coalesce(array_agg(value ORDER BY value),ARRAY[]::text[]) INTO v_object_ids'||E'\n'||
         '      FROM jsonb_array_elements_text(v_object_selection->''object_entity_ids'') x(value);'||E'\n'||
         '  END IF;'||E'\n'||
         '  v_response:=jsonb_build_object(';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_S02_OBJECT_SELECTION_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='    ''target_selection'',''server_scene_authoritative'','||E'\n';
  v_new:=v_old||
         '    ''area_shape'',CASE WHEN p_spell_id=''fireball'' THEN v_scene_targets->>''area_shape'' ELSE NULL END,'||E'\n'||
         '    ''area_propagation'',CASE WHEN p_spell_id=''fireball'' THEN v_scene_targets->>''area_propagation'' ELSE NULL END,'||E'\n'||
         '    ''object_entity_ids'',CASE WHEN p_spell_id=''fireball'' THEN to_jsonb(v_object_ids) ELSE NULL END,'||E'\n'||
         '    ''object_target_policy'',CASE WHEN p_spell_id=''fireball'' THEN ''asset_flammable_true_unworn_uncarried_unburned'' ELSE NULL END,'||E'\n';
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_S02_OBJECT_RECEIPT_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$fireball_point_sphere_s02$;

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
