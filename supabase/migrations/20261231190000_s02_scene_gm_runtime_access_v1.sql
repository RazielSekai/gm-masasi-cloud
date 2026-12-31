BEGIN;

-- A room-bound GM scene capability for the authenticated Orchestrator.
-- The public scene RPCs continue to enforce the room invite key and GM key.
-- This internal helper resolves the invite key only after the signed-in user
-- has proved room membership and the supplied GM key has been verified.
CREATE OR REPLACE FUNCTION gm_s02.scene_gm_room_v1(
  p_code text,
  p_gm_key text
) RETURNS public.dnd_rooms
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_s02
AS $function$
DECLARE
  v_room public.dnd_rooms;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_SCENE_AUTHENTICATED_USER_REQUIRED';
  END IF;

  IF nullif(btrim(coalesce(p_gm_key,'')),'') IS NULL THEN
    RAISE EXCEPTION 'S02_SCENE_GM_PERMISSION_REQUIRED';
  END IF;

  v_room := gm_s02.room(p_code);

  IF v_room.gm_key IS DISTINCT FROM btrim(p_gm_key) THEN
    RAISE EXCEPTION 'S02_SCENE_GM_PERMISSION_REQUIRED';
  END IF;

  -- gm_s02.member() resolves auth.uid() through the room's bound player
  -- record. A valid GM key alone is not enough to authorize a room write.
  PERFORM gm_s02.member(v_room.id);

  RETURN v_room;
END;
$function$;

REVOKE ALL ON FUNCTION gm_s02.scene_gm_room_v1(text,text)
  FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.s02_scene_gm_manifest_read_v1(
  p_code text,
  p_gm_key text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_s02, gm_scene
AS $function$
DECLARE
  v_room public.dnd_rooms;
BEGIN
  v_room := gm_s02.scene_gm_room_v1(p_code,p_gm_key);
  RETURN public.s02_scene_asset_manifest_read_v1(
    p_code,v_room.invite_key,p_gm_key
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.s02_scene_gm_read_v1(
  p_code text,
  p_gm_key text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_s02, gm_scene
AS $function$
DECLARE
  v_room public.dnd_rooms;
BEGIN
  v_room := gm_s02.scene_gm_room_v1(p_code,p_gm_key);
  RETURN public.s02_scene_read_gm_v1(
    p_code,v_room.invite_key,p_gm_key
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.s02_scene_gm_save_v1(
  p_code text,
  p_gm_key text,
  p_request_id uuid,
  p_expected_revision bigint,
  p_scene jsonb
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_s02, gm_scene
AS $function$
DECLARE
  v_room public.dnd_rooms;
BEGIN
  v_room := gm_s02.scene_gm_room_v1(p_code,p_gm_key);
  RETURN public.s02_scene_save_v1(
    p_code,v_room.invite_key,p_gm_key,
    p_request_id,p_expected_revision,p_scene
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.s02_scene_gm_manifest_read_v1(text,text)
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.s02_scene_gm_read_v1(text,text)
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.s02_scene_gm_save_v1(text,text,uuid,bigint,jsonb)
  FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION public.s02_scene_gm_manifest_read_v1(text,text)
  TO authenticated;
GRANT EXECUTE ON FUNCTION public.s02_scene_gm_read_v1(text,text)
  TO authenticated;
GRANT EXECUTE ON FUNCTION public.s02_scene_gm_save_v1(text,text,uuid,bigint,jsonb)
  TO authenticated;

COMMIT;
