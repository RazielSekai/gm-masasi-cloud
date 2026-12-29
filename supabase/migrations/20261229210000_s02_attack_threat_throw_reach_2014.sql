BEGIN;

-- D&D 5e 2014: thrown melee weapons, melee reach and close-hostile ranged disadvantage.
-- Every distance is derived from the authoritative combat scene; no client range is trusted.
CREATE OR REPLACE FUNCTION gm_scene.line_of_sight_clear_2014(
  p_scene jsonb,
  p_from_x integer,
  p_from_y integer,
  p_to_x integer,
  p_to_y integer
) RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
SET search_path=pg_catalog,gm_scene
AS $function$
DECLARE
  v_type text:=p_scene->>'type';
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
  v_ox double precision;
  v_oy double precision;
  v_radius double precision;
  v_dx double precision:=p_to_x-p_from_x;
  v_dy double precision:=p_to_y-p_from_y;
  v_len2 double precision;
  v_projection double precision;
  v_near_x double precision;
  v_near_y double precision;
BEGIN
  IF jsonb_typeof(p_scene) IS DISTINCT FROM 'object'
     OR p_from_x IS NULL OR p_from_y IS NULL
     OR p_to_x IS NULL OR p_to_y IS NULL
     OR p_scene #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_type NOT IN ('orman','magara','han','zindan') THEN
    RETURN false;
  END IF;
  IF p_from_x=p_to_x AND p_from_y=p_to_y THEN
    RETURN true;
  END IF;

  -- The inn scene stores opaque wall segments explicitly.
  IF v_type='han' THEN
    RETURN NOT gm_scene.movement_edge_blocked_2014(
      p_scene,p_from_x,p_from_y,p_to_x,p_to_y
    );
  END IF;

  -- Cave/dungeon grids encode opaque walls as non-walkable cells.
  IF v_type IN ('magara','zindan') THEN
    IF coalesce(p_scene->>'width','') !~ '^[0-9]{1,3}
    v_width:=(p_scene->>'width')::integer;
    v_height:=(p_scene->>'height')::integer;
    IF p_from_x<0 OR p_from_y<0 OR p_to_x<0 OR p_to_y<0
       OR p_from_x>=v_width OR p_to_x>=v_width
       OR p_from_y>=v_height OR p_to_y>=v_height THEN
      RETURN false;
    END IF;
    v_steps:=greatest(abs(p_to_x-p_from_x),abs(p_to_y-p_from_y))*4;
    IF v_steps>1 THEN
      FOR v_i IN 1..v_steps-1 LOOP
        v_t:=v_i::double precision/v_steps;
        v_x:=p_from_x+0.5+v_dx*v_t;
        v_y:=p_from_y+0.5+v_dy*v_t;
        v_cell_x:=floor(v_x)::integer;
        v_cell_y:=floor(v_y)::integer;
        IF v_cell_x<0 OR v_cell_y<0 OR v_cell_x>=v_width OR v_cell_y>=v_height THEN
          RAISE EXCEPTION 'S02_ATTACK_THREAT_SIGHT_DATA_UNAVAILABLE';
        END IF;
        v_row:=p_scene #>> ARRAY['geometry','grid',v_cell_y::text];
        IF v_row IS NULL OR char_length(v_row)<>v_width THEN
          RAISE EXCEPTION 'S02_ATTACK_THREAT_SIGHT_DATA_UNAVAILABLE';
        END IF;
        IF substr(v_row,v_cell_x+1,1) NOT IN ('.',',') THEN
          RETURN false;
        END IF;
      END LOOP;
    END IF;
    RETURN true;
  END IF;

  -- In forest scenes, trees and rocks are opaque circular obstacles.
  v_len2:=v_dx*v_dx+v_dy*v_dy;
  FOR v_obstacle IN
    SELECT value
      FROM jsonb_array_elements(
        coalesce(p_scene #> '{geometry,trees}','[]'::jsonb)
        ||coalesce(p_scene #> '{geometry,rocks}','[]'::jsonb)
      ) AS obstacle(value)
  LOOP
    IF coalesce(v_obstacle->>'x','') ~ '^-?[0-9]+(\.[0-9]+)?$'
       AND coalesce(v_obstacle->>'y','') ~ '^-?[0-9]+(\.[0-9]+)?$'
       AND coalesce(v_obstacle->>'r','') ~ '^[0-9]+(\.[0-9]+)?$' THEN
      v_ox:=(v_obstacle->>'x')::double precision;
      v_oy:=(v_obstacle->>'y')::double precision;
      v_radius:=(v_obstacle->>'r')::double precision;
      v_projection:=greatest(0,least(1,
        ((v_ox-(p_from_x+0.5))*v_dx+(v_oy-(p_from_y+0.5))*v_dy)
        /nullif(v_len2,0)
      ));
      v_near_x:=p_from_x+0.5+v_projection*v_dx;
      v_near_y:=p_from_y+0.5+v_projection*v_dy;
      IF power(v_ox-v_near_x,2)+power(v_oy-v_near_y,2)<power(v_radius,2) THEN
        RETURN false;
      END IF;
    END IF;
  END LOOP;
  RETURN true;
END;
$function$;

ALTER FUNCTION gm_scene.line_of_sight_clear_2014(jsonb,integer,integer,integer,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.line_of_sight_clear_2014(jsonb,integer,integer,integer,integer)
  FROM PUBLIC,anon,authenticated,service_role;

DO $patch_s02_attack_threat_throw_reach_2014$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  IF to_regprocedure('public.s02_roll_gm_weapon_attack_v1(text,text,integer)') IS NULL
     OR to_regprocedure('public.s02_scene_grid_distance_v1(text,text,text,text,text)') IS NULL THEN
    RAISE EXCEPTION 'S02_ATTACK_THREAT_REQUIRED_OWNER_MISSING';
  END IF;

  v_definition:=replace(
    pg_get_functiondef('public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure),
    E'\r',''
  );

  IF position('v_thrown_attack boolean' IN v_definition)=0 THEN
    v_old:=E'  v_long_range_disadvantage boolean := false;';
    v_new:=v_old
      ||E'\n  v_thrown_weapon boolean:=false;'
      ||E'\n  v_thrown_attack boolean:=false;'
      ||E'\n  v_reach_weapon boolean:=false;'
      ||E'\n  v_melee_reach_ft integer:=5;'
      ||E'\n  v_close_hostile_disadvantage boolean:=false;'
      ||E'\n  v_close_hostile_actor_ids jsonb:=''[]''::jsonb;'
      ||E'\n  v_scene gm_scene.room_scenes%ROWTYPE;'
      ||E'\n  v_hostile record;'
      ||E'\n  v_hostile_grid jsonb;'
      ||E'\n  v_hostile_distance_ft integer;';
    IF position(v_old IN v_definition)=0 THEN
      RAISE EXCEPTION 'S02_ATTACK_THREAT_DECLARATION_ANCHOR_MISSING';
    END IF;
    v_definition:=replace(v_definition,v_old,v_new);
  END IF;

  IF position('-- DND2014_THROW_REACH_THREAT_V1' IN v_definition)=0 THEN
    v_old:=E'  v_ranged:=v_weapon->>''equippedSlot''=''rangedWeapon''\n'
      ||E'    OR v_properties ? ''A''\n'
      ||E'    OR v_weapon_kind=''R''\n'
      ||E'    OR lower(coalesce(v_snapshot->>''weaponCategory'','''')) IN (''ranged'',''menzilli'');\n\n'
      ||E'  -- DND2014_RANGE_ENFORCEMENT_V1: only ranged attack modes are checked.\n'
      ||E'  v_range_limited:=v_ranged;\n'
      ||E'  IF v_range_limited THEN\n'
      ||E'    v_weapon_range_text:=btrim(coalesce(v_snapshot->>''range'',''''));\n'
      ||E'    IF v_weapon_range_text !~ ''^[0-9]{1,4}/[0-9]{1,4}$'' THEN\n'
      ||E'      RAISE EXCEPTION ''S02_ATTACK_WEAPON_RANGE_UNSUPPORTED'';\n'
      ||E'    END IF;\n'
      ||E'    v_range_normal_ft:=split_part(v_weapon_range_text,''/'',1)::integer;\n'
      ||E'    v_range_long_ft:=split_part(v_weapon_range_text,''/'',2)::integer;\n'
      ||E'    IF v_range_normal_ft<1 OR v_range_long_ft<v_range_normal_ft THEN\n'
      ||E'      RAISE EXCEPTION ''S02_ATTACK_WEAPON_RANGE_INVALID'';\n'
      ||E'    END IF;\n'
      ||E'    v_range_grid:=public.s02_scene_grid_distance_v1(\n'
      ||E'      v_room.room_code,v_room.invite_key,v_room.gm_key,v_member::text,v_target_id\n'
      ||E'    );\n'
      ||E'    IF coalesce(v_range_grid->>''status'','''')<>''ok''\n'
      ||E'       OR coalesce(v_range_grid->>''distance_feet'','''') !~ ''^[0-9]+$'' THEN\n'
      ||E'      RAISE EXCEPTION ''S02_ATTACK_RANGED_GRID_DISTANCE_UNAVAILABLE'';\n'
      ||E'    END IF;\n'
      ||E'    v_target_distance_ft:=(v_range_grid->>''distance_feet'')::integer;\n'
      ||E'    IF v_target_distance_ft>v_range_long_ft THEN\n'
      ||E'      RAISE EXCEPTION ''S02_ATTACK_OUTSIDE_LONG_RANGE'';\n'
      ||E'    END IF;\n'
      ||E'    v_long_range_disadvantage:=v_target_distance_ft>v_range_normal_ft;\n'
      ||E'  END IF;';
    v_new:=E'  v_ranged:=v_weapon->>''equippedSlot''=''rangedWeapon''\n'
      ||E'    OR v_properties ? ''A''\n'
      ||E'    OR v_weapon_kind=''R''\n'
      ||E'    OR lower(coalesce(v_snapshot->>''weaponCategory'','''')) IN (''ranged'',''menzilli'');\n'
      ||E'  -- DND2014_THROW_REACH_THREAT_V1: T weapons remain STR (or finesse) when thrown.\n'
      ||E'  v_thrown_weapon:=NOT v_ranged AND (v_properties ? ''T'' OR v_properties ? ''thrown'');\n'
      ||E'  v_reach_weapon:=(v_properties ? ''R'' OR v_properties ? ''reach'');\n'
      ||E'  v_melee_reach_ft:=CASE WHEN v_reach_weapon THEN 10 ELSE 5 END;\n'
      ||E'  v_range_limited:=v_ranged OR v_thrown_weapon;\n'
      ||E'  IF v_ranged OR v_thrown_weapon OR v_reach_weapon THEN\n'
      ||E'    v_range_grid:=public.s02_scene_grid_distance_v1(\n'
      ||E'      v_room.room_code,v_room.invite_key,v_room.gm_key,v_member::text,v_target_id\n'
      ||E'    );\n'
      ||E'    IF coalesce(v_range_grid->>''status'','''')<>''ok''\n'
      ||E'       OR coalesce(v_range_grid->>''distance_feet'','''') !~ ''^[0-9]+$'' THEN\n'
      ||E'      IF v_ranged THEN RAISE EXCEPTION ''S02_ATTACK_RANGED_GRID_DISTANCE_UNAVAILABLE'';\n'
      ||E'      ELSE RAISE EXCEPTION ''S02_ATTACK_MELEE_GRID_DISTANCE_UNAVAILABLE''; END IF;\n'
      ||E'    END IF;\n'
      ||E'    v_target_distance_ft:=(v_range_grid->>''distance_feet'')::integer;\n'
      ||E'    IF v_ranged OR (v_thrown_weapon AND v_target_distance_ft>v_melee_reach_ft) THEN\n'
      ||E'      v_thrown_attack:=v_thrown_weapon AND NOT v_ranged;\n'
      ||E'      v_weapon_range_text:=btrim(coalesce(v_snapshot->>''range'',''''));\n'
      ||E'      IF v_weapon_range_text !~ ''^[0-9]{1,4}/[0-9]{1,4}$'' THEN\n'
      ||E'        RAISE EXCEPTION ''S02_ATTACK_WEAPON_RANGE_UNSUPPORTED'';\n'
      ||E'      END IF;\n'
      ||E'      v_range_normal_ft:=split_part(v_weapon_range_text,''/'',1)::integer;\n'
      ||E'      v_range_long_ft:=split_part(v_weapon_range_text,''/'',2)::integer;\n'
      ||E'      IF v_range_normal_ft<1 OR v_range_long_ft<v_range_normal_ft THEN\n'
      ||E'        RAISE EXCEPTION ''S02_ATTACK_WEAPON_RANGE_INVALID'';\n'
      ||E'      END IF;\n'
      ||E'      IF v_target_distance_ft>v_range_long_ft THEN\n'
      ||E'        RAISE EXCEPTION ''S02_ATTACK_OUTSIDE_LONG_RANGE'';\n'
      ||E'      END IF;\n'
      ||E'      v_long_range_disadvantage:=v_target_distance_ft>v_range_normal_ft;\n'
      ||E'    ELSIF v_reach_weapon AND v_target_distance_ft>v_melee_reach_ft THEN\n'
      ||E'      RAISE EXCEPTION ''S02_ATTACK_MELEE_TARGET_OUTSIDE_REACH'';\n'
      ||E'    END IF;\n'
      ||E'  END IF;\n'
      ||E'  -- A visible, non-incapacitated hostile within 5 ft of the attacker\n'
      ||E'  -- imposes disadvantage on ranged weapon attacks, including thrown T weapons.\n'
      ||E'  IF v_ranged OR v_thrown_attack THEN\n'
      ||E'    SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=v_room.id;\n'
      ||E'    IF NOT FOUND OR jsonb_typeof(v_scene.scene_json->''entities'') IS DISTINCT FROM ''array'' THEN\n'
      ||E'      RAISE EXCEPTION ''S02_ATTACK_THREAT_SCENE_UNAVAILABLE'';\n'
      ||E'    END IF;\n'
      ||E'    FOR v_hostile IN\n'
      ||E'      SELECT c.actor_id,e.value AS token\n'
      ||E'        FROM jsonb_array_elements(v_scene.scene_json->''entities'') e(value)\n'
      ||E'        JOIN gm_combat.combatant_states c\n'
      ||E'          ON c.room_id=v_room.id AND c.encounter_id=v_encounter.encounter_id\n'
      ||E'         AND c.actor_id=e.value->>''actorId''\n'
      ||E'       WHERE e.value->>''kind''=''enemy''\n'
      ||E'         AND c.hit_points>0\n'
      ||E'         AND NOT EXISTS (\n'
      ||E'           SELECT 1 FROM jsonb_array_elements(coalesce(c.conditions,''[]''::jsonb)) cond(value)\n'
      ||E'            WHERE lower(coalesce(cond.value->>''condition_id'',cond.value->>''conditionId'',cond.value #>> ''{}''))\n'
      ||E'              IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'',''blinded'')\n'
      ||E'         )\n'
      ||E'       ORDER BY c.actor_id\n'
      ||E'    LOOP\n'
      ||E'      v_hostile_grid:=public.s02_scene_grid_distance_v1(\n'
      ||E'        v_room.room_code,v_room.invite_key,v_room.gm_key,v_member::text,v_hostile.actor_id\n'
      ||E'      );\n'
      ||E'      IF coalesce(v_hostile_grid->>''status'','''')<>''ok''\n'
      ||E'         OR coalesce(v_hostile_grid->>''distance_feet'','''') !~ ''^[0-9]+$'' THEN\n'
      ||E'        RAISE EXCEPTION ''S02_ATTACK_THREAT_DISTANCE_UNAVAILABLE'';\n'
      ||E'      END IF;\n'
      ||E'      v_hostile_distance_ft:=(v_hostile_grid->>''distance_feet'')::integer;\n'
      ||E'      IF v_hostile_distance_ft<=5\n'
      ||E'         AND gm_scene.line_of_sight_clear_2014(\n'
      ||E'           v_scene.scene_json,\n'
      ||E'           (v_hostile_grid #>> ''{from_position,x}'')::integer,\n'
      ||E'           (v_hostile_grid #>> ''{from_position,y}'')::integer,\n'
      ||E'           (v_hostile_grid #>> ''{to_position,x}'')::integer,\n'
      ||E'           (v_hostile_grid #>> ''{to_position,y}'')::integer\n'
      ||E'         ) THEN\n'
      ||E'        v_close_hostile_disadvantage:=true;\n'
      ||E'        v_close_hostile_actor_ids:=v_close_hostile_actor_ids||jsonb_build_array(v_hostile.actor_id);\n'
      ||E'      END IF;\n'
      ||E'    END LOOP;\n'
      ||E'  END IF;';
    IF position(v_old IN v_definition)=0 THEN
      RAISE EXCEPTION 'S02_ATTACK_THREAT_RANGE_BLOCK_ANCHOR_MISSING';
    END IF;
    v_definition:=replace(v_definition,v_old,v_new);
  END IF;

  IF position('OR v_close_hostile_disadvantage' IN v_definition)=0 THEN
    v_old:=E'v_armor_rule_disadvantage OR v_heavy_weapon_rule_disadvantage OR v_long_range_disadvantage';
    v_new:=v_old||E' OR v_close_hostile_disadvantage';
    IF position(v_old IN v_definition)=0 THEN
      RAISE EXCEPTION 'S02_ATTACK_THREAT_MODE_ANCHOR_MISSING';
    END IF;
    v_definition:=replace(v_definition,v_old,v_new);
  END IF;

  IF position('-- DND2014_ATTACK_THREAT_RESULT_V1' IN v_definition)=0 THEN
    v_old:=E'  INSERT INTO gm_s02.receipts(id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at)';
    v_new:=E'  -- DND2014_ATTACK_THREAT_RESULT_V1: expose the server-derived attack mode and threat evidence.\n'
      ||E'  v_request_result:=jsonb_set(v_request_result,''{result}'',\n'
      ||E'    (v_request_result->''result'')||jsonb_build_object(\n'
      ||E'      ''thrown_attack'',v_thrown_attack,\n'
      ||E'      ''melee_reach_ft'',v_melee_reach_ft,\n'
      ||E'      ''close_hostile_disadvantage'',v_close_hostile_disadvantage,\n'
      ||E'      ''close_hostile_actor_ids'',v_close_hostile_actor_ids,\n'
      ||E'      ''attack_distance_ft'',v_target_distance_ft\n'
      ||E'    ),true);\n'
      ||v_old;
    IF position(v_old IN v_definition)=0 THEN
      RAISE EXCEPTION 'S02_ATTACK_THREAT_RESULT_ANCHOR_MISSING';
    END IF;
    v_definition:=replace(v_definition,v_old,v_new);
  END IF;

  EXECUTE v_definition;
END;
$patch_s02_attack_threat_throw_reach_2014$;

ALTER FUNCTION public.s02_roll_gm_weapon_attack_v1(text,text,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_roll_gm_weapon_attack_v1(text,text,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_weapon_attack_v1(text,text,integer) TO authenticated;

NOTIFY pgrst,'reload schema';
COMMIT;

       OR coalesce(p_scene->>'height','') !~ '^[0-9]{1,3}
    v_width:=(p_scene->>'width')::integer;
    v_height:=(p_scene->>'height')::integer;
    IF p_from_x<0 OR p_from_y<0 OR p_to_x<0 OR p_to_y<0
       OR p_from_x>=v_width OR p_to_x>=v_width
       OR p_from_y>=v_height OR p_to_y>=v_height THEN
      RETURN false;
    END IF;
    v_steps:=greatest(abs(p_to_x-p_from_x),abs(p_to_y-p_from_y))*4;
    IF v_steps>1 THEN
      FOR v_i IN 1..v_steps-1 LOOP
        v_t:=v_i::double precision/v_steps;
        v_x:=p_from_x+0.5+v_dx*v_t;
        v_y:=p_from_y+0.5+v_dy*v_t;
        v_cell_x:=floor(v_x)::integer;
        v_cell_y:=floor(v_y)::integer;
        IF v_cell_x<0 OR v_cell_y<0 OR v_cell_x>=v_width OR v_cell_y>=v_height THEN
          RAISE EXCEPTION 'S02_ATTACK_THREAT_SIGHT_DATA_UNAVAILABLE';
        END IF;
        v_row:=p_scene #>> ARRAY['geometry','grid',v_cell_y::text];
        IF v_row IS NULL OR char_length(v_row)<>v_width THEN
          RAISE EXCEPTION 'S02_ATTACK_THREAT_SIGHT_DATA_UNAVAILABLE';
        END IF;
        IF substr(v_row,v_cell_x+1,1) NOT IN ('.',',') THEN
          RETURN false;
        END IF;
      END LOOP;
    END IF;
    RETURN true;
  END IF;

  -- In forest scenes, trees and rocks are opaque circular obstacles.
  v_len2:=v_dx*v_dx+v_dy*v_dy;
  FOR v_obstacle IN
    SELECT value
      FROM jsonb_array_elements(
        coalesce(p_scene #> '{geometry,trees}','[]'::jsonb)
        ||coalesce(p_scene #> '{geometry,rocks}','[]'::jsonb)
      ) AS obstacle(value)
  LOOP
    IF coalesce(v_obstacle->>'x','') ~ '^-?[0-9]+(\.[0-9]+)?$'
       AND coalesce(v_obstacle->>'y','') ~ '^-?[0-9]+(\.[0-9]+)?$'
       AND coalesce(v_obstacle->>'r','') ~ '^[0-9]+(\.[0-9]+)?$' THEN
      v_ox:=(v_obstacle->>'x')::double precision;
      v_oy:=(v_obstacle->>'y')::double precision;
      v_radius:=(v_obstacle->>'r')::double precision;
      v_projection:=greatest(0,least(1,
        ((v_ox-(p_from_x+0.5))*v_dx+(v_oy-(p_from_y+0.5))*v_dy)
        /nullif(v_len2,0)
      ));
      v_near_x:=p_from_x+0.5+v_projection*v_dx;
      v_near_y:=p_from_y+0.5+v_projection*v_dy;
      IF power(v_ox-v_near_x,2)+power(v_oy-v_near_y,2)<power(v_radius,2) THEN
        RETURN false;
      END IF;
    END IF;
  END LOOP;
  RETURN true;
END;
$function$;

ALTER FUNCTION gm_scene.line_of_sight_clear_2014(jsonb,integer,integer,integer,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.line_of_sight_clear_2014(jsonb,integer,integer,integer,integer)
  FROM PUBLIC,anon,authenticated,service_role;

DO $patch_s02_attack_threat_throw_reach_2014$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  IF to_regprocedure('public.s02_roll_gm_weapon_attack_v1(text,text,integer)') IS NULL
     OR to_regprocedure('public.s02_scene_grid_distance_v1(text,text,text,text,text)') IS NULL THEN
    RAISE EXCEPTION 'S02_ATTACK_THREAT_REQUIRED_OWNER_MISSING';
  END IF;

  v_definition:=replace(
    pg_get_functiondef('public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure),
    E'\r',''
  );

  IF position('v_thrown_attack boolean' IN v_definition)=0 THEN
    v_old:=E'  v_long_range_disadvantage boolean := false;';
    v_new:=v_old
      ||E'\n  v_thrown_weapon boolean:=false;'
      ||E'\n  v_thrown_attack boolean:=false;'
      ||E'\n  v_reach_weapon boolean:=false;'
      ||E'\n  v_melee_reach_ft integer:=5;'
      ||E'\n  v_close_hostile_disadvantage boolean:=false;'
      ||E'\n  v_close_hostile_actor_ids jsonb:=''[]''::jsonb;'
      ||E'\n  v_scene gm_scene.room_scenes%ROWTYPE;'
      ||E'\n  v_hostile record;'
      ||E'\n  v_hostile_grid jsonb;'
      ||E'\n  v_hostile_distance_ft integer;';
    IF position(v_old IN v_definition)=0 THEN
      RAISE EXCEPTION 'S02_ATTACK_THREAT_DECLARATION_ANCHOR_MISSING';
    END IF;
    v_definition:=replace(v_definition,v_old,v_new);
  END IF;

  IF position('-- DND2014_THROW_REACH_THREAT_V1' IN v_definition)=0 THEN
    v_old:=E'  v_ranged:=v_weapon->>''equippedSlot''=''rangedWeapon''\n'
      ||E'    OR v_properties ? ''A''\n'
      ||E'    OR v_weapon_kind=''R''\n'
      ||E'    OR lower(coalesce(v_snapshot->>''weaponCategory'','''')) IN (''ranged'',''menzilli'');\n\n'
      ||E'  -- DND2014_RANGE_ENFORCEMENT_V1: only ranged attack modes are checked.\n'
      ||E'  v_range_limited:=v_ranged;\n'
      ||E'  IF v_range_limited THEN\n'
      ||E'    v_weapon_range_text:=btrim(coalesce(v_snapshot->>''range'',''''));\n'
      ||E'    IF v_weapon_range_text !~ ''^[0-9]{1,4}/[0-9]{1,4}$'' THEN\n'
      ||E'      RAISE EXCEPTION ''S02_ATTACK_WEAPON_RANGE_UNSUPPORTED'';\n'
      ||E'    END IF;\n'
      ||E'    v_range_normal_ft:=split_part(v_weapon_range_text,''/'',1)::integer;\n'
      ||E'    v_range_long_ft:=split_part(v_weapon_range_text,''/'',2)::integer;\n'
      ||E'    IF v_range_normal_ft<1 OR v_range_long_ft<v_range_normal_ft THEN\n'
      ||E'      RAISE EXCEPTION ''S02_ATTACK_WEAPON_RANGE_INVALID'';\n'
      ||E'    END IF;\n'
      ||E'    v_range_grid:=public.s02_scene_grid_distance_v1(\n'
      ||E'      v_room.room_code,v_room.invite_key,v_room.gm_key,v_member::text,v_target_id\n'
      ||E'    );\n'
      ||E'    IF coalesce(v_range_grid->>''status'','''')<>''ok''\n'
      ||E'       OR coalesce(v_range_grid->>''distance_feet'','''') !~ ''^[0-9]+$'' THEN\n'
      ||E'      RAISE EXCEPTION ''S02_ATTACK_RANGED_GRID_DISTANCE_UNAVAILABLE'';\n'
      ||E'    END IF;\n'
      ||E'    v_target_distance_ft:=(v_range_grid->>''distance_feet'')::integer;\n'
      ||E'    IF v_target_distance_ft>v_range_long_ft THEN\n'
      ||E'      RAISE EXCEPTION ''S02_ATTACK_OUTSIDE_LONG_RANGE'';\n'
      ||E'    END IF;\n'
      ||E'    v_long_range_disadvantage:=v_target_distance_ft>v_range_normal_ft;\n'
      ||E'  END IF;';
    v_new:=E'  v_ranged:=v_weapon->>''equippedSlot''=''rangedWeapon''\n'
      ||E'    OR v_properties ? ''A''\n'
      ||E'    OR v_weapon_kind=''R''\n'
      ||E'    OR lower(coalesce(v_snapshot->>''weaponCategory'','''')) IN (''ranged'',''menzilli'');\n'
      ||E'  -- DND2014_THROW_REACH_THREAT_V1: T weapons remain STR (or finesse) when thrown.\n'
      ||E'  v_thrown_weapon:=NOT v_ranged AND (v_properties ? ''T'' OR v_properties ? ''thrown'');\n'
      ||E'  v_reach_weapon:=(v_properties ? ''R'' OR v_properties ? ''reach'');\n'
      ||E'  v_melee_reach_ft:=CASE WHEN v_reach_weapon THEN 10 ELSE 5 END;\n'
      ||E'  v_range_limited:=v_ranged OR v_thrown_weapon;\n'
      ||E'  IF v_ranged OR v_thrown_weapon OR v_reach_weapon THEN\n'
      ||E'    v_range_grid:=public.s02_scene_grid_distance_v1(\n'
      ||E'      v_room.room_code,v_room.invite_key,v_room.gm_key,v_member::text,v_target_id\n'
      ||E'    );\n'
      ||E'    IF coalesce(v_range_grid->>''status'','''')<>''ok''\n'
      ||E'       OR coalesce(v_range_grid->>''distance_feet'','''') !~ ''^[0-9]+$'' THEN\n'
      ||E'      IF v_ranged THEN RAISE EXCEPTION ''S02_ATTACK_RANGED_GRID_DISTANCE_UNAVAILABLE'';\n'
      ||E'      ELSE RAISE EXCEPTION ''S02_ATTACK_MELEE_GRID_DISTANCE_UNAVAILABLE''; END IF;\n'
      ||E'    END IF;\n'
      ||E'    v_target_distance_ft:=(v_range_grid->>''distance_feet'')::integer;\n'
      ||E'    IF v_ranged OR (v_thrown_weapon AND v_target_distance_ft>v_melee_reach_ft) THEN\n'
      ||E'      v_thrown_attack:=v_thrown_weapon AND NOT v_ranged;\n'
      ||E'      v_weapon_range_text:=btrim(coalesce(v_snapshot->>''range'',''''));\n'
      ||E'      IF v_weapon_range_text !~ ''^[0-9]{1,4}/[0-9]{1,4}$'' THEN\n'
      ||E'        RAISE EXCEPTION ''S02_ATTACK_WEAPON_RANGE_UNSUPPORTED'';\n'
      ||E'      END IF;\n'
      ||E'      v_range_normal_ft:=split_part(v_weapon_range_text,''/'',1)::integer;\n'
      ||E'      v_range_long_ft:=split_part(v_weapon_range_text,''/'',2)::integer;\n'
      ||E'      IF v_range_normal_ft<1 OR v_range_long_ft<v_range_normal_ft THEN\n'
      ||E'        RAISE EXCEPTION ''S02_ATTACK_WEAPON_RANGE_INVALID'';\n'
      ||E'      END IF;\n'
      ||E'      IF v_target_distance_ft>v_range_long_ft THEN\n'
      ||E'        RAISE EXCEPTION ''S02_ATTACK_OUTSIDE_LONG_RANGE'';\n'
      ||E'      END IF;\n'
      ||E'      v_long_range_disadvantage:=v_target_distance_ft>v_range_normal_ft;\n'
      ||E'    ELSIF v_reach_weapon AND v_target_distance_ft>v_melee_reach_ft THEN\n'
      ||E'      RAISE EXCEPTION ''S02_ATTACK_MELEE_TARGET_OUTSIDE_REACH'';\n'
      ||E'    END IF;\n'
      ||E'  END IF;\n'
      ||E'  -- A visible, non-incapacitated hostile within 5 ft of the attacker\n'
      ||E'  -- imposes disadvantage on ranged weapon attacks, including thrown T weapons.\n'
      ||E'  IF v_ranged OR v_thrown_attack THEN\n'
      ||E'    SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=v_room.id;\n'
      ||E'    IF NOT FOUND OR jsonb_typeof(v_scene.scene_json->''entities'') IS DISTINCT FROM ''array'' THEN\n'
      ||E'      RAISE EXCEPTION ''S02_ATTACK_THREAT_SCENE_UNAVAILABLE'';\n'
      ||E'    END IF;\n'
      ||E'    FOR v_hostile IN\n'
      ||E'      SELECT c.actor_id,e.value AS token\n'
      ||E'        FROM jsonb_array_elements(v_scene.scene_json->''entities'') e(value)\n'
      ||E'        JOIN gm_combat.combatant_states c\n'
      ||E'          ON c.room_id=v_room.id AND c.encounter_id=v_encounter.encounter_id\n'
      ||E'         AND c.actor_id=e.value->>''actorId''\n'
      ||E'       WHERE e.value->>''kind''=''enemy''\n'
      ||E'         AND c.hit_points>0\n'
      ||E'         AND NOT EXISTS (\n'
      ||E'           SELECT 1 FROM jsonb_array_elements(coalesce(c.conditions,''[]''::jsonb)) cond(value)\n'
      ||E'            WHERE lower(coalesce(cond.value->>''condition_id'',cond.value->>''conditionId'',cond.value #>> ''{}''))\n'
      ||E'              IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')\n'
      ||E'         )\n'
      ||E'       ORDER BY c.actor_id\n'
      ||E'    LOOP\n'
      ||E'      v_hostile_grid:=public.s02_scene_grid_distance_v1(\n'
      ||E'        v_room.room_code,v_room.invite_key,v_room.gm_key,v_member::text,v_hostile.actor_id\n'
      ||E'      );\n'
      ||E'      IF coalesce(v_hostile_grid->>''status'','''')<>''ok''\n'
      ||E'         OR coalesce(v_hostile_grid->>''distance_feet'','''') !~ ''^[0-9]+$'' THEN\n'
      ||E'        RAISE EXCEPTION ''S02_ATTACK_THREAT_DISTANCE_UNAVAILABLE'';\n'
      ||E'      END IF;\n'
      ||E'      v_hostile_distance_ft:=(v_hostile_grid->>''distance_feet'')::integer;\n'
      ||E'      IF v_hostile_distance_ft<=5\n'
      ||E'         AND gm_scene.line_of_sight_clear_2014(\n'
      ||E'           v_scene.scene_json,\n'
      ||E'           (v_hostile_grid #>> ''{from_position,x}'')::integer,\n'
      ||E'           (v_hostile_grid #>> ''{from_position,y}'')::integer,\n'
      ||E'           (v_hostile_grid #>> ''{to_position,x}'')::integer,\n'
      ||E'           (v_hostile_grid #>> ''{to_position,y}'')::integer\n'
      ||E'         ) THEN\n'
      ||E'        v_close_hostile_disadvantage:=true;\n'
      ||E'        v_close_hostile_actor_ids:=v_close_hostile_actor_ids||jsonb_build_array(v_hostile.actor_id);\n'
      ||E'      END IF;\n'
      ||E'    END LOOP;\n'
      ||E'  END IF;';
    IF position(v_old IN v_definition)=0 THEN
      RAISE EXCEPTION 'S02_ATTACK_THREAT_RANGE_BLOCK_ANCHOR_MISSING';
    END IF;
    v_definition:=replace(v_definition,v_old,v_new);
  END IF;

  IF position('OR v_close_hostile_disadvantage' IN v_definition)=0 THEN
    v_old:=E'v_armor_rule_disadvantage OR v_heavy_weapon_rule_disadvantage OR v_long_range_disadvantage';
    v_new:=v_old||E' OR v_close_hostile_disadvantage';
    IF position(v_old IN v_definition)=0 THEN
      RAISE EXCEPTION 'S02_ATTACK_THREAT_MODE_ANCHOR_MISSING';
    END IF;
    v_definition:=replace(v_definition,v_old,v_new);
  END IF;

  IF position('-- DND2014_ATTACK_THREAT_RESULT_V1' IN v_definition)=0 THEN
    v_old:=E'  INSERT INTO gm_s02.receipts(id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at)';
    v_new:=E'  -- DND2014_ATTACK_THREAT_RESULT_V1: expose the server-derived attack mode and threat evidence.\n'
      ||E'  v_request_result:=jsonb_set(v_request_result,''{result}'',\n'
      ||E'    (v_request_result->''result'')||jsonb_build_object(\n'
      ||E'      ''thrown_attack'',v_thrown_attack,\n'
      ||E'      ''melee_reach_ft'',v_melee_reach_ft,\n'
      ||E'      ''close_hostile_disadvantage'',v_close_hostile_disadvantage,\n'
      ||E'      ''close_hostile_actor_ids'',v_close_hostile_actor_ids,\n'
      ||E'      ''attack_distance_ft'',v_target_distance_ft\n'
      ||E'    ),true);\n'
      ||v_old;
    IF position(v_old IN v_definition)=0 THEN
      RAISE EXCEPTION 'S02_ATTACK_THREAT_RESULT_ANCHOR_MISSING';
    END IF;
    v_definition:=replace(v_definition,v_old,v_new);
  END IF;

  EXECUTE v_definition;
END;
$patch_s02_attack_threat_throw_reach_2014$;

ALTER FUNCTION public.s02_roll_gm_weapon_attack_v1(text,text,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_roll_gm_weapon_attack_v1(text,text,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_weapon_attack_v1(text,text,integer) TO authenticated;

NOTIFY pgrst,'reload schema';
COMMIT;

       OR jsonb_typeof(p_scene #> '{geometry,grid}') IS DISTINCT FROM 'array' THEN
      RAISE EXCEPTION 'S02_ATTACK_THREAT_SIGHT_DATA_UNAVAILABLE';
    END IF;
    v_width:=(p_scene->>'width')::integer;
    v_height:=(p_scene->>'height')::integer;
    IF p_from_x<0 OR p_from_y<0 OR p_to_x<0 OR p_to_y<0
       OR p_from_x>=v_width OR p_to_x>=v_width
       OR p_from_y>=v_height OR p_to_y>=v_height THEN
      RETURN false;
    END IF;
    v_steps:=greatest(abs(p_to_x-p_from_x),abs(p_to_y-p_from_y))*4;
    IF v_steps>1 THEN
      FOR v_i IN 1..v_steps-1 LOOP
        v_t:=v_i::double precision/v_steps;
        v_x:=p_from_x+0.5+v_dx*v_t;
        v_y:=p_from_y+0.5+v_dy*v_t;
        v_cell_x:=floor(v_x)::integer;
        v_cell_y:=floor(v_y)::integer;
        IF v_cell_x<0 OR v_cell_y<0 OR v_cell_x>=v_width OR v_cell_y>=v_height THEN
          RAISE EXCEPTION 'S02_ATTACK_THREAT_SIGHT_DATA_UNAVAILABLE';
        END IF;
        v_row:=p_scene #>> ARRAY['geometry','grid',v_cell_y::text];
        IF v_row IS NULL OR char_length(v_row)<>v_width THEN
          RAISE EXCEPTION 'S02_ATTACK_THREAT_SIGHT_DATA_UNAVAILABLE';
        END IF;
        IF substr(v_row,v_cell_x+1,1) NOT IN ('.',',') THEN
          RETURN false;
        END IF;
      END LOOP;
    END IF;
    RETURN true;
  END IF;

  -- In forest scenes, trees and rocks are opaque circular obstacles.
  v_len2:=v_dx*v_dx+v_dy*v_dy;
  FOR v_obstacle IN
    SELECT value
      FROM jsonb_array_elements(
        coalesce(p_scene #> '{geometry,trees}','[]'::jsonb)
        ||coalesce(p_scene #> '{geometry,rocks}','[]'::jsonb)
      ) AS obstacle(value)
  LOOP
    IF coalesce(v_obstacle->>'x','') ~ '^-?[0-9]+(\.[0-9]+)?$'
       AND coalesce(v_obstacle->>'y','') ~ '^-?[0-9]+(\.[0-9]+)?$'
       AND coalesce(v_obstacle->>'r','') ~ '^[0-9]+(\.[0-9]+)?$' THEN
      v_ox:=(v_obstacle->>'x')::double precision;
      v_oy:=(v_obstacle->>'y')::double precision;
      v_radius:=(v_obstacle->>'r')::double precision;
      v_projection:=greatest(0,least(1,
        ((v_ox-(p_from_x+0.5))*v_dx+(v_oy-(p_from_y+0.5))*v_dy)
        /nullif(v_len2,0)
      ));
      v_near_x:=p_from_x+0.5+v_projection*v_dx;
      v_near_y:=p_from_y+0.5+v_projection*v_dy;
      IF power(v_ox-v_near_x,2)+power(v_oy-v_near_y,2)<power(v_radius,2) THEN
        RETURN false;
      END IF;
    END IF;
  END LOOP;
  RETURN true;
END;
$function$;

ALTER FUNCTION gm_scene.line_of_sight_clear_2014(jsonb,integer,integer,integer,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.line_of_sight_clear_2014(jsonb,integer,integer,integer,integer)
  FROM PUBLIC,anon,authenticated,service_role;

DO $patch_s02_attack_threat_throw_reach_2014$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  IF to_regprocedure('public.s02_roll_gm_weapon_attack_v1(text,text,integer)') IS NULL
     OR to_regprocedure('public.s02_scene_grid_distance_v1(text,text,text,text,text)') IS NULL THEN
    RAISE EXCEPTION 'S02_ATTACK_THREAT_REQUIRED_OWNER_MISSING';
  END IF;

  v_definition:=replace(
    pg_get_functiondef('public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure),
    E'\r',''
  );

  IF position('v_thrown_attack boolean' IN v_definition)=0 THEN
    v_old:=E'  v_long_range_disadvantage boolean := false;';
    v_new:=v_old
      ||E'\n  v_thrown_weapon boolean:=false;'
      ||E'\n  v_thrown_attack boolean:=false;'
      ||E'\n  v_reach_weapon boolean:=false;'
      ||E'\n  v_melee_reach_ft integer:=5;'
      ||E'\n  v_close_hostile_disadvantage boolean:=false;'
      ||E'\n  v_close_hostile_actor_ids jsonb:=''[]''::jsonb;'
      ||E'\n  v_scene gm_scene.room_scenes%ROWTYPE;'
      ||E'\n  v_hostile record;'
      ||E'\n  v_hostile_grid jsonb;'
      ||E'\n  v_hostile_distance_ft integer;';
    IF position(v_old IN v_definition)=0 THEN
      RAISE EXCEPTION 'S02_ATTACK_THREAT_DECLARATION_ANCHOR_MISSING';
    END IF;
    v_definition:=replace(v_definition,v_old,v_new);
  END IF;

  IF position('-- DND2014_THROW_REACH_THREAT_V1' IN v_definition)=0 THEN
    v_old:=E'  v_ranged:=v_weapon->>''equippedSlot''=''rangedWeapon''\n'
      ||E'    OR v_properties ? ''A''\n'
      ||E'    OR v_weapon_kind=''R''\n'
      ||E'    OR lower(coalesce(v_snapshot->>''weaponCategory'','''')) IN (''ranged'',''menzilli'');\n\n'
      ||E'  -- DND2014_RANGE_ENFORCEMENT_V1: only ranged attack modes are checked.\n'
      ||E'  v_range_limited:=v_ranged;\n'
      ||E'  IF v_range_limited THEN\n'
      ||E'    v_weapon_range_text:=btrim(coalesce(v_snapshot->>''range'',''''));\n'
      ||E'    IF v_weapon_range_text !~ ''^[0-9]{1,4}/[0-9]{1,4}$'' THEN\n'
      ||E'      RAISE EXCEPTION ''S02_ATTACK_WEAPON_RANGE_UNSUPPORTED'';\n'
      ||E'    END IF;\n'
      ||E'    v_range_normal_ft:=split_part(v_weapon_range_text,''/'',1)::integer;\n'
      ||E'    v_range_long_ft:=split_part(v_weapon_range_text,''/'',2)::integer;\n'
      ||E'    IF v_range_normal_ft<1 OR v_range_long_ft<v_range_normal_ft THEN\n'
      ||E'      RAISE EXCEPTION ''S02_ATTACK_WEAPON_RANGE_INVALID'';\n'
      ||E'    END IF;\n'
      ||E'    v_range_grid:=public.s02_scene_grid_distance_v1(\n'
      ||E'      v_room.room_code,v_room.invite_key,v_room.gm_key,v_member::text,v_target_id\n'
      ||E'    );\n'
      ||E'    IF coalesce(v_range_grid->>''status'','''')<>''ok''\n'
      ||E'       OR coalesce(v_range_grid->>''distance_feet'','''') !~ ''^[0-9]+$'' THEN\n'
      ||E'      RAISE EXCEPTION ''S02_ATTACK_RANGED_GRID_DISTANCE_UNAVAILABLE'';\n'
      ||E'    END IF;\n'
      ||E'    v_target_distance_ft:=(v_range_grid->>''distance_feet'')::integer;\n'
      ||E'    IF v_target_distance_ft>v_range_long_ft THEN\n'
      ||E'      RAISE EXCEPTION ''S02_ATTACK_OUTSIDE_LONG_RANGE'';\n'
      ||E'    END IF;\n'
      ||E'    v_long_range_disadvantage:=v_target_distance_ft>v_range_normal_ft;\n'
      ||E'  END IF;';
    v_new:=E'  v_ranged:=v_weapon->>''equippedSlot''=''rangedWeapon''\n'
      ||E'    OR v_properties ? ''A''\n'
      ||E'    OR v_weapon_kind=''R''\n'
      ||E'    OR lower(coalesce(v_snapshot->>''weaponCategory'','''')) IN (''ranged'',''menzilli'');\n'
      ||E'  -- DND2014_THROW_REACH_THREAT_V1: T weapons remain STR (or finesse) when thrown.\n'
      ||E'  v_thrown_weapon:=NOT v_ranged AND (v_properties ? ''T'' OR v_properties ? ''thrown'');\n'
      ||E'  v_reach_weapon:=(v_properties ? ''R'' OR v_properties ? ''reach'');\n'
      ||E'  v_melee_reach_ft:=CASE WHEN v_reach_weapon THEN 10 ELSE 5 END;\n'
      ||E'  v_range_limited:=v_ranged OR v_thrown_weapon;\n'
      ||E'  IF v_ranged OR v_thrown_weapon OR v_reach_weapon THEN\n'
      ||E'    v_range_grid:=public.s02_scene_grid_distance_v1(\n'
      ||E'      v_room.room_code,v_room.invite_key,v_room.gm_key,v_member::text,v_target_id\n'
      ||E'    );\n'
      ||E'    IF coalesce(v_range_grid->>''status'','''')<>''ok''\n'
      ||E'       OR coalesce(v_range_grid->>''distance_feet'','''') !~ ''^[0-9]+$'' THEN\n'
      ||E'      IF v_ranged THEN RAISE EXCEPTION ''S02_ATTACK_RANGED_GRID_DISTANCE_UNAVAILABLE'';\n'
      ||E'      ELSE RAISE EXCEPTION ''S02_ATTACK_MELEE_GRID_DISTANCE_UNAVAILABLE''; END IF;\n'
      ||E'    END IF;\n'
      ||E'    v_target_distance_ft:=(v_range_grid->>''distance_feet'')::integer;\n'
      ||E'    IF v_ranged OR (v_thrown_weapon AND v_target_distance_ft>v_melee_reach_ft) THEN\n'
      ||E'      v_thrown_attack:=v_thrown_weapon AND NOT v_ranged;\n'
      ||E'      v_weapon_range_text:=btrim(coalesce(v_snapshot->>''range'',''''));\n'
      ||E'      IF v_weapon_range_text !~ ''^[0-9]{1,4}/[0-9]{1,4}$'' THEN\n'
      ||E'        RAISE EXCEPTION ''S02_ATTACK_WEAPON_RANGE_UNSUPPORTED'';\n'
      ||E'      END IF;\n'
      ||E'      v_range_normal_ft:=split_part(v_weapon_range_text,''/'',1)::integer;\n'
      ||E'      v_range_long_ft:=split_part(v_weapon_range_text,''/'',2)::integer;\n'
      ||E'      IF v_range_normal_ft<1 OR v_range_long_ft<v_range_normal_ft THEN\n'
      ||E'        RAISE EXCEPTION ''S02_ATTACK_WEAPON_RANGE_INVALID'';\n'
      ||E'      END IF;\n'
      ||E'      IF v_target_distance_ft>v_range_long_ft THEN\n'
      ||E'        RAISE EXCEPTION ''S02_ATTACK_OUTSIDE_LONG_RANGE'';\n'
      ||E'      END IF;\n'
      ||E'      v_long_range_disadvantage:=v_target_distance_ft>v_range_normal_ft;\n'
      ||E'    ELSIF v_reach_weapon AND v_target_distance_ft>v_melee_reach_ft THEN\n'
      ||E'      RAISE EXCEPTION ''S02_ATTACK_MELEE_TARGET_OUTSIDE_REACH'';\n'
      ||E'    END IF;\n'
      ||E'  END IF;\n'
      ||E'  -- A visible, non-incapacitated hostile within 5 ft of the attacker\n'
      ||E'  -- imposes disadvantage on ranged weapon attacks, including thrown T weapons.\n'
      ||E'  IF v_ranged OR v_thrown_attack THEN\n'
      ||E'    SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=v_room.id;\n'
      ||E'    IF NOT FOUND OR jsonb_typeof(v_scene.scene_json->''entities'') IS DISTINCT FROM ''array'' THEN\n'
      ||E'      RAISE EXCEPTION ''S02_ATTACK_THREAT_SCENE_UNAVAILABLE'';\n'
      ||E'    END IF;\n'
      ||E'    FOR v_hostile IN\n'
      ||E'      SELECT c.actor_id,e.value AS token\n'
      ||E'        FROM jsonb_array_elements(v_scene.scene_json->''entities'') e(value)\n'
      ||E'        JOIN gm_combat.combatant_states c\n'
      ||E'          ON c.room_id=v_room.id AND c.encounter_id=v_encounter.encounter_id\n'
      ||E'         AND c.actor_id=e.value->>''actorId''\n'
      ||E'       WHERE e.value->>''kind''=''enemy''\n'
      ||E'         AND c.hit_points>0\n'
      ||E'         AND NOT EXISTS (\n'
      ||E'           SELECT 1 FROM jsonb_array_elements(coalesce(c.conditions,''[]''::jsonb)) cond(value)\n'
      ||E'            WHERE lower(coalesce(cond.value->>''condition_id'',cond.value->>''conditionId'',cond.value #>> ''{}''))\n'
      ||E'              IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')\n'
      ||E'         )\n'
      ||E'       ORDER BY c.actor_id\n'
      ||E'    LOOP\n'
      ||E'      v_hostile_grid:=public.s02_scene_grid_distance_v1(\n'
      ||E'        v_room.room_code,v_room.invite_key,v_room.gm_key,v_member::text,v_hostile.actor_id\n'
      ||E'      );\n'
      ||E'      IF coalesce(v_hostile_grid->>''status'','''')<>''ok''\n'
      ||E'         OR coalesce(v_hostile_grid->>''distance_feet'','''') !~ ''^[0-9]+$'' THEN\n'
      ||E'        RAISE EXCEPTION ''S02_ATTACK_THREAT_DISTANCE_UNAVAILABLE'';\n'
      ||E'      END IF;\n'
      ||E'      v_hostile_distance_ft:=(v_hostile_grid->>''distance_feet'')::integer;\n'
      ||E'      IF v_hostile_distance_ft<=5\n'
      ||E'         AND gm_scene.line_of_sight_clear_2014(\n'
      ||E'           v_scene.scene_json,\n'
      ||E'           (v_hostile_grid #>> ''{from_position,x}'')::integer,\n'
      ||E'           (v_hostile_grid #>> ''{from_position,y}'')::integer,\n'
      ||E'           (v_hostile_grid #>> ''{to_position,x}'')::integer,\n'
      ||E'           (v_hostile_grid #>> ''{to_position,y}'')::integer\n'
      ||E'         ) THEN\n'
      ||E'        v_close_hostile_disadvantage:=true;\n'
      ||E'        v_close_hostile_actor_ids:=v_close_hostile_actor_ids||jsonb_build_array(v_hostile.actor_id);\n'
      ||E'      END IF;\n'
      ||E'    END LOOP;\n'
      ||E'  END IF;';
    IF position(v_old IN v_definition)=0 THEN
      RAISE EXCEPTION 'S02_ATTACK_THREAT_RANGE_BLOCK_ANCHOR_MISSING';
    END IF;
    v_definition:=replace(v_definition,v_old,v_new);
  END IF;

  IF position('OR v_close_hostile_disadvantage' IN v_definition)=0 THEN
    v_old:=E'v_armor_rule_disadvantage OR v_heavy_weapon_rule_disadvantage OR v_long_range_disadvantage';
    v_new:=v_old||E' OR v_close_hostile_disadvantage';
    IF position(v_old IN v_definition)=0 THEN
      RAISE EXCEPTION 'S02_ATTACK_THREAT_MODE_ANCHOR_MISSING';
    END IF;
    v_definition:=replace(v_definition,v_old,v_new);
  END IF;

  IF position('-- DND2014_ATTACK_THREAT_RESULT_V1' IN v_definition)=0 THEN
    v_old:=E'  INSERT INTO gm_s02.receipts(id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at)';
    v_new:=E'  -- DND2014_ATTACK_THREAT_RESULT_V1: expose the server-derived attack mode and threat evidence.\n'
      ||E'  v_request_result:=jsonb_set(v_request_result,''{result}'',\n'
      ||E'    (v_request_result->''result'')||jsonb_build_object(\n'
      ||E'      ''thrown_attack'',v_thrown_attack,\n'
      ||E'      ''melee_reach_ft'',v_melee_reach_ft,\n'
      ||E'      ''close_hostile_disadvantage'',v_close_hostile_disadvantage,\n'
      ||E'      ''close_hostile_actor_ids'',v_close_hostile_actor_ids,\n'
      ||E'      ''attack_distance_ft'',v_target_distance_ft\n'
      ||E'    ),true);\n'
      ||v_old;
    IF position(v_old IN v_definition)=0 THEN
      RAISE EXCEPTION 'S02_ATTACK_THREAT_RESULT_ANCHOR_MISSING';
    END IF;
    v_definition:=replace(v_definition,v_old,v_new);
  END IF;

  EXECUTE v_definition;
END;
$patch_s02_attack_threat_throw_reach_2014$;

ALTER FUNCTION public.s02_roll_gm_weapon_attack_v1(text,text,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_roll_gm_weapon_attack_v1(text,text,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_weapon_attack_v1(text,text,integer) TO authenticated;

NOTIFY pgrst,'reload schema';
COMMIT;
