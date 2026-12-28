-- Keep internal V5 combatant identifiers out of the shared player scene projection.
-- GM scene editors use a separate read RPC protected by the room GM key.
BEGIN;

CREATE OR REPLACE FUNCTION public.s02_scene_read_v1(
  p_code text,
  p_invite text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_scene
AS $function$
DECLARE
  v_room public.dnd_rooms;
  v_member uuid;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_public_scene jsonb;
  v_public_entities jsonb;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_SCENE_AUTHENTICATED_USER_REQUIRED';
  END IF;

  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_SCENE_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'status','no_scene',
      'room_id',v_room.id,
      'member_id',v_member,
      'revision',0,
      'scene',NULL
    );
  END IF;

  v_public_scene:=v_scene.scene_json;
  IF jsonb_typeof(v_public_scene->'entities')='array' THEN
    SELECT coalesce(
      jsonb_agg(entity.value-'actorId' ORDER BY entity.ordinality),
      '[]'::jsonb
    )
      INTO v_public_entities
      FROM jsonb_array_elements(v_public_scene->'entities')
           WITH ORDINALITY AS entity(value,ordinality);
    v_public_scene:=jsonb_set(v_public_scene,'{entities}',v_public_entities,true);
  END IF;
  IF jsonb_typeof(v_public_scene->'meta')='object' THEN
    v_public_scene:=jsonb_set(
      v_public_scene,'{meta}',(v_public_scene->'meta')-'combatEncounterId',true
    );
  END IF;

  RETURN jsonb_build_object(
    'status','ok',
    'room_id',v_room.id,
    'member_id',v_member,
    'revision',v_scene.revision,
    'digest',v_scene.scene_digest,
    'updated_at',v_scene.updated_at,
    'scene',v_public_scene
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.s02_scene_read_gm_v1(
  p_code text,
  p_invite text,
  p_gm_key text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_scene
AS $function$
DECLARE
  v_room public.dnd_rooms;
  v_member uuid;
  v_scene gm_scene.room_scenes%ROWTYPE;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_SCENE_AUTHENTICATED_USER_REQUIRED';
  END IF;

  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_SCENE_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  IF v_room.gm_key IS DISTINCT FROM btrim(coalesce(p_gm_key,'')) THEN
    RAISE EXCEPTION 'S02_SCENE_GM_PERMISSION_REQUIRED';
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'status','no_scene',
      'room_id',v_room.id,
      'member_id',v_member,
      'revision',0,
      'scene',NULL
    );
  END IF;

  RETURN jsonb_build_object(
    'status','ok',
    'room_id',v_room.id,
    'member_id',v_member,
    'revision',v_scene.revision,
    'digest',v_scene.scene_digest,
    'updated_at',v_scene.updated_at,
    'scene',v_scene.scene_json
  );
END;
$function$;

ALTER FUNCTION public.s02_scene_read_v1(text,text) OWNER TO postgres;
ALTER FUNCTION public.s02_scene_read_gm_v1(text,text,text) OWNER TO postgres;

REVOKE ALL ON FUNCTION public.s02_scene_read_v1(text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_scene_read_v1(text,text) TO authenticated;
REVOKE ALL ON FUNCTION public.s02_scene_read_gm_v1(text,text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_scene_read_gm_v1(text,text,text) TO authenticated;

NOTIFY pgrst,'reload schema';
COMMIT;
