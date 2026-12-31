-- D&D 5e 2014: private distance projection between authoritative scene-bound combatants.
-- This helper is intentionally private; callers must be server-side SECURITY DEFINER owners.
BEGIN;

CREATE OR REPLACE FUNCTION gm_s02.scene_grid_distance_internal_2014(
  p_room_id uuid,
  p_encounter_id uuid,
  p_from_actor_id text,
  p_to_actor_id text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'gm_scene', 'gm_combat', 'gm_s02'
AS $function$
DECLARE
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_from_token jsonb;
  v_to_token jsonb;
  v_from_count integer;
  v_to_count integer;
  v_from_state gm_combat.combatant_states%ROWTYPE;
  v_to_state gm_combat.combatant_states%ROWTYPE;
  v_from_size integer;
  v_to_size integer;
  v_from_x integer;
  v_from_y integer;
  v_to_x integer;
  v_to_y integer;
  v_width integer;
  v_height integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_cells integer;
BEGIN
  IF p_room_id IS NULL OR p_encounter_id IS NULL
     OR nullif(btrim(coalesce(p_from_actor_id,'')),'') IS NULL
     OR nullif(btrim(coalesce(p_to_actor_id,'')),'') IS NULL THEN
    RETURN jsonb_build_object('status','input_invalid');
  END IF;
  IF p_from_actor_id=p_to_actor_id THEN
    RETURN jsonb_build_object('status','ok','distance_cells',0,'distance_feet',0,
      'measurement','self_touch','obstacles_checked',false);
  END IF;

  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=p_room_id FOR SHARE;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','no_scene'); END IF;
  IF v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true' THEN
    RETURN jsonb_build_object('status','grid_disabled','scene_revision',v_scene.revision);
  END IF;
  IF v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM p_encounter_id::text THEN
    RETURN jsonb_build_object('status','scene_encounter_mismatch','scene_revision',v_scene.revision);
  END IF;
  IF jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array'
     OR coalesce(v_scene.scene_json->>'width','') !~ '^[0-9]+$'
     OR coalesce(v_scene.scene_json->>'height','') !~ '^[0-9]+$' THEN
    RETURN jsonb_build_object('status','scene_geometry_invalid','scene_revision',v_scene.revision);
  END IF;
  v_width:=(v_scene.scene_json->>'width')::integer;
  v_height:=(v_scene.scene_json->>'height')::integer;

  SELECT count(*) INTO v_from_count
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_from_actor_id;
  SELECT count(*) INTO v_to_count
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_to_actor_id;
  IF v_from_count<>1 OR v_to_count<>1 THEN
    RETURN jsonb_build_object('status','actor_token_not_uniquely_mapped',
      'from_count',v_from_count,'to_count',v_to_count,'scene_revision',v_scene.revision);
  END IF;

  SELECT e.value INTO v_from_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_from_actor_id;
  SELECT e.value INTO v_to_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_to_actor_id;
  IF coalesce(v_from_token->>'kind','') NOT IN ('pc','ally','neutral','enemy')
     OR coalesce(v_to_token->>'kind','') NOT IN ('pc','ally','neutral','enemy')
     OR coalesce(v_from_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_from_token->>'y','') !~ '^[0-9]+$'
     OR coalesce(v_to_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_to_token->>'y','') !~ '^[0-9]+$' THEN
    RETURN jsonb_build_object('status','scene_token_geometry_invalid','scene_revision',v_scene.revision);
  END IF;

  SELECT * INTO v_from_state FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_from_actor_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','from_combatant_not_found'); END IF;
  SELECT * INTO v_to_state FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_to_actor_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','to_combatant_not_found'); END IF;

  IF (v_from_state.actor_type='player' AND v_from_token->>'kind'<>'pc')
     OR (v_from_state.actor_type='npc' AND v_from_token->>'kind'='pc')
     OR (v_to_state.actor_type='player' AND v_to_token->>'kind'<>'pc')
     OR (v_to_state.actor_type='npc' AND v_to_token->>'kind'='pc') THEN
    RETURN jsonb_build_object('status','combatant_token_kind_mismatch','scene_revision',v_scene.revision);
  END IF;

  v_from_size:=gm_s02.scene_grid_footprint_cells_2014(v_from_state.actor_type,v_from_state.sheet_snapshot);
  v_to_size:=gm_s02.scene_grid_footprint_cells_2014(v_to_state.actor_type,v_to_state.sheet_snapshot);
  IF v_from_size IS NULL OR v_to_size IS NULL THEN
    RETURN jsonb_build_object('status','actor_size_unknown','scene_revision',v_scene.revision);
  END IF;

  v_from_x:=(v_from_token->>'x')::integer;
  v_from_y:=(v_from_token->>'y')::integer;
  v_to_x:=(v_to_token->>'x')::integer;
  v_to_y:=(v_to_token->>'y')::integer;
  IF v_from_x<0 OR v_from_y<0 OR v_to_x<0 OR v_to_y<0
     OR v_from_x+v_from_size>v_width OR v_from_y+v_from_size>v_height
     OR v_to_x+v_to_size>v_width OR v_to_y+v_to_size>v_height THEN
    RETURN jsonb_build_object('status','combatant_token_out_of_bounds','scene_revision',v_scene.revision);
  END IF;

  v_gap_x:=greatest(0,v_from_x-(v_to_x+v_to_size-1),v_to_x-(v_from_x+v_from_size-1));
  v_gap_y:=greatest(0,v_from_y-(v_to_y+v_to_size-1),v_to_y-(v_from_y+v_from_size-1));
  v_distance_cells:=greatest(v_gap_x,v_gap_y);
  RETURN jsonb_build_object(
    'status','ok',
    'scene_revision',v_scene.revision,
    'distance_cells',v_distance_cells,
    'distance_feet',v_distance_cells*5,
    'measurement','closest_occupied_square_direct_grid',
    'obstacles_checked',false
  );
END;
$function$;

ALTER FUNCTION gm_s02.scene_grid_distance_internal_2014(uuid,uuid,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.scene_grid_distance_internal_2014(uuid,uuid,text,text)
  FROM PUBLIC,anon,authenticated,service_role;

COMMIT;
