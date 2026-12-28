-- D&D 5e 2014: server-authoritative square-grid distance between bound scene combatants.
-- One scene cell is one 5-foot square. This reports unobstructed footprint distance only;
-- wall/corner pathfinding and attack-range enforcement are separate follow-up rules.
BEGIN;

CREATE OR REPLACE FUNCTION gm_s02.scene_grid_footprint_cells_2014(
  p_actor_type text,
  p_sheet_snapshot jsonb
) RETURNS integer
LANGUAGE plpgsql
IMMUTABLE
SET search_path=pg_catalog
AS $function$
DECLARE
  v_label text;
  v_size text;
BEGIN
  IF p_actor_type='player' THEN
    v_label:=coalesce(
      p_sheet_snapshot->>'size',
      p_sheet_snapshot->>'sizeCategory',
      p_sheet_snapshot->>'creatureSize'
    );
  ELSIF p_actor_type='npc' THEN
    v_label:=coalesce(
      p_sheet_snapshot #>> '{statBlock,size}',
      p_sheet_snapshot->>'size',
      p_sheet_snapshot #>> '{statBlock,sizeCategory}',
      p_sheet_snapshot->>'sizeCategory'
    );
  ELSE
    RETURN NULL;
  END IF;

  v_size:=regexp_replace(
    translate(lower(btrim(coalesce(v_label,''))),'çğıöşü','cgiosu'),
    '[ _-]+','','g'
  );

  RETURN CASE v_size
    WHEN 'tiny' THEN 1
    WHEN 't' THEN 1
    WHEN 'minik' THEN 1
    WHEN 'small' THEN 1
    WHEN 's' THEN 1
    WHEN 'kucuk' THEN 1
    WHEN 'medium' THEN 1
    WHEN 'm' THEN 1
    WHEN 'orta' THEN 1
    WHEN 'large' THEN 2
    WHEN 'l' THEN 2
    WHEN 'buyuk' THEN 2
    WHEN 'huge' THEN 3
    WHEN 'h' THEN 3
    WHEN 'devasa' THEN 3
    WHEN 'gargantuan' THEN 4
    WHEN 'g' THEN 4
    WHEN 'muazzam' THEN 4
    ELSE NULL
  END;
END;
$function$;

ALTER FUNCTION gm_s02.scene_grid_footprint_cells_2014(text,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.scene_grid_footprint_cells_2014(text,jsonb)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_scene_grid_distance_v1(
  p_code text,
  p_invite text,
  p_gm_key text,
  p_from_actor_id text,
  p_to_actor_id text
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $function$
DECLARE
  v_room public.dnd_rooms;
  v_member uuid;
  v_encounter_id uuid;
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
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_SCENE_AUTHENTICATED_USER_REQUIRED';
  END IF;

  IF nullif(btrim(coalesce(p_from_actor_id,'')),'') IS NULL
     OR nullif(btrim(coalesce(p_to_actor_id,'')),'') IS NULL
     OR p_from_actor_id=p_to_actor_id THEN
    RAISE EXCEPTION 'S02_SCENE_GRID_DISTANCE_ACTOR_PAIR_INVALID';
  END IF;

  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_SCENE_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  IF v_room.gm_key IS DISTINCT FROM btrim(coalesce(p_gm_key,'')) THEN
    RAISE EXCEPTION 'S02_SCENE_GM_PERMISSION_REQUIRED';
  END IF;

  SELECT encounter_id
    INTO v_encounter_id
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
   ORDER BY updated_at DESC,created_at DESC,encounter_id
   LIMIT 1;
  IF v_encounter_id IS NULL THEN
    RETURN jsonb_build_object('status','no_active_encounter','room_id',v_room.id);
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','no_scene','room_id',v_room.id);
  END IF;

  IF v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true' THEN
    RETURN jsonb_build_object('status','grid_disabled','room_id',v_room.id);
  END IF;
  IF v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter_id::text THEN
    RETURN jsonb_build_object(
      'status','scene_encounter_mismatch',
      'room_id',v_room.id,
      'active_encounter_id',v_encounter_id
    );
  END IF;

  IF jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array'
     OR coalesce(v_scene.scene_json->>'width','') !~ '^[0-9]+$'
     OR coalesce(v_scene.scene_json->>'height','') !~ '^[0-9]+$' THEN
    RETURN jsonb_build_object('status','scene_geometry_invalid','room_id',v_room.id);
  END IF;
  v_width:=(v_scene.scene_json->>'width')::integer;
  v_height:=(v_scene.scene_json->>'height')::integer;

  SELECT count(*) INTO v_from_count
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_from_actor_id;
  SELECT count(*) INTO v_to_count
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_to_actor_id;

  IF v_from_count=0 OR v_to_count=0 THEN
    RETURN jsonb_build_object(
      'status','actor_token_not_mapped',
      'from_mapped',v_from_count=1,
      'to_mapped',v_to_count=1
    );
  END IF;
  IF v_from_count<>1 OR v_to_count<>1 THEN
    RAISE EXCEPTION 'S02_SCENE_GRID_DISTANCE_DUPLICATE_ACTOR_TOKEN';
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
    RETURN jsonb_build_object('status','scene_token_geometry_invalid');
  END IF;

  v_from_x:=(v_from_token->>'x')::integer;
  v_from_y:=(v_from_token->>'y')::integer;
  v_to_x:=(v_to_token->>'x')::integer;
  v_to_y:=(v_to_token->>'y')::integer;

  SELECT * INTO v_from_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter_id
     AND actor_id=p_from_actor_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','from_combatant_not_found');
  END IF;
  SELECT * INTO v_to_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter_id
     AND actor_id=p_to_actor_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','to_combatant_not_found');
  END IF;

  IF (v_from_state.actor_type='player' AND v_from_token->>'kind'<>'pc')
     OR (v_from_state.actor_type='npc' AND v_from_token->>'kind'='pc')
     OR (v_to_state.actor_type='player' AND v_to_token->>'kind'<>'pc')
     OR (v_to_state.actor_type='npc' AND v_to_token->>'kind'='pc') THEN
    RETURN jsonb_build_object('status','combatant_token_kind_mismatch');
  END IF;

  v_from_size:=gm_s02.scene_grid_footprint_cells_2014(
    v_from_state.actor_type,v_from_state.sheet_snapshot
  );
  v_to_size:=gm_s02.scene_grid_footprint_cells_2014(
    v_to_state.actor_type,v_to_state.sheet_snapshot
  );
  IF v_from_size IS NULL OR v_to_size IS NULL THEN
    RETURN jsonb_build_object(
      'status','actor_size_unknown',
      'from_actor_id',CASE WHEN v_from_size IS NULL THEN p_from_actor_id ELSE NULL END,
      'to_actor_id',CASE WHEN v_to_size IS NULL THEN p_to_actor_id ELSE NULL END
    );
  END IF;

  IF v_from_x<0 OR v_from_y<0 OR v_to_x<0 OR v_to_y<0
     OR v_from_x+v_from_size>v_width
     OR v_from_y+v_from_size>v_height
     OR v_to_x+v_to_size>v_width
     OR v_to_y+v_to_size>v_height THEN
    RETURN jsonb_build_object('status','combatant_token_out_of_bounds');
  END IF;

  -- x/y is the top-left occupied square. Measure from the nearest pair
  -- of occupied squares; each step, including diagonal, is 5 feet in 2014 PHB grid play.
  v_gap_x:=greatest(
    0,
    v_from_x-(v_to_x+v_to_size-1),
    v_to_x-(v_from_x+v_from_size-1)
  );
  v_gap_y:=greatest(
    0,
    v_from_y-(v_to_y+v_to_size-1),
    v_to_y-(v_from_y+v_from_size-1)
  );
  v_distance_cells:=greatest(v_gap_x,v_gap_y);

  RETURN jsonb_build_object(
    'status','ok',
    'room_id',v_room.id,
    'encounter_id',v_encounter_id,
    'scene_revision',v_scene.revision,
    'from_actor_id',p_from_actor_id,
    'to_actor_id',p_to_actor_id,
    'from_position',jsonb_build_object('x',v_from_x,'y',v_from_y,'size_cells',v_from_size),
    'to_position',jsonb_build_object('x',v_to_x,'y',v_to_y,'size_cells',v_to_size),
    'distance_cells',v_distance_cells,
    'distance_feet',v_distance_cells*5,
    'grid_feet_per_square',5,
    'measurement','closest_occupied_square_direct_grid',
    'obstacles_checked',false
  );
END;
$function$;

ALTER FUNCTION public.s02_scene_grid_distance_v1(text,text,text,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_scene_grid_distance_v1(text,text,text,text,text)
  FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.s02_scene_grid_distance_v1(text,text,text,text,text)
  TO authenticated;

NOTIFY pgrst,'reload schema';
COMMIT;
