BEGIN;

CREATE TABLE IF NOT EXISTS gm_scene.room_scene_snapshots (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  location_key text NOT NULL CHECK (location_key ~ '^[a-z0-9]+(-[a-z0-9]+)*$' AND char_length(location_key) <= 96),
  location_name text NOT NULL CHECK (char_length(btrim(location_name)) BETWEEN 2 AND 160),
  scene_revision bigint NOT NULL CHECK (scene_revision >= 1),
  scene_json jsonb NOT NULL CHECK (jsonb_typeof(scene_json)='object'),
  scene_digest text NOT NULL CHECK (scene_digest ~ '^[a-f0-9]{64}$'),
  updated_by uuid NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (room_id, location_key)
);

CREATE TABLE IF NOT EXISTS gm_scene.room_scene_active_locations (
  room_id uuid PRIMARY KEY REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  location_key text NOT NULL CHECK (location_key ~ '^[a-z0-9]+(-[a-z0-9]+)*$' AND char_length(location_key) <= 96),
  location_name text NOT NULL CHECK (char_length(btrim(location_name)) BETWEEN 2 AND 160),
  updated_by uuid NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

CREATE TABLE IF NOT EXISTS gm_scene.scene_location_transition_receipts (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  request_digest text NOT NULL CHECK (request_digest ~ '^[a-f0-9]{64}$'),
  result jsonb NOT NULL CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (room_id, member_id, request_id)
);

ALTER TABLE gm_scene.room_scene_snapshots OWNER TO postgres;
ALTER TABLE gm_scene.room_scene_active_locations OWNER TO postgres;
ALTER TABLE gm_scene.scene_location_transition_receipts OWNER TO postgres;

ALTER TABLE gm_scene.room_scene_snapshots ENABLE ROW LEVEL SECURITY;
ALTER TABLE gm_scene.room_scene_active_locations ENABLE ROW LEVEL SECURITY;
ALTER TABLE gm_scene.scene_location_transition_receipts ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE gm_scene.room_scene_snapshots FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE gm_scene.room_scene_active_locations FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE gm_scene.scene_location_transition_receipts FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.s02_scene_gm_location_context_read_v1(
  p_code text,
  p_gm_key text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_s02, gm_scene
AS $function$
DECLARE
  v_room public.dnd_rooms;
  v_member uuid;
  v_scene_revision bigint := 0;
  v_scene_updated_at timestamptz;
  v_active gm_scene.room_scene_active_locations%ROWTYPE;
  v_saved jsonb := '[]'::jsonb;
BEGIN
  v_room := gm_s02.scene_gm_room_v1(p_code,p_gm_key);
  v_member := gm_s02.member(v_room.id);

  SELECT revision,updated_at INTO v_scene_revision,v_scene_updated_at
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id;

  SELECT * INTO v_active
    FROM gm_scene.room_scene_active_locations
   WHERE room_id=v_room.id;

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'location_key',snapshot.location_key,
    'location_name',snapshot.location_name,
    'updated_at',snapshot.updated_at
  ) ORDER BY snapshot.updated_at DESC),'[]'::jsonb)
    INTO v_saved
    FROM gm_scene.room_scene_snapshots AS snapshot
   WHERE snapshot.room_id=v_room.id;

  RETURN jsonb_build_object(
    'status',CASE WHEN v_scene_revision > 0 THEN 'ok' ELSE 'no_scene' END,
    'room_id',v_room.id,
    'member_id',v_member,
    'revision',coalesce(v_scene_revision,0),
    'scene_updated_at',v_scene_updated_at,
    'active_location',CASE WHEN v_active.room_id IS NULL THEN NULL ELSE jsonb_build_object(
      'location_key',v_active.location_key,
      'location_name',v_active.location_name,
      'updated_at',v_active.updated_at
    ) END,
    'saved_locations',v_saved
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.s02_scene_gm_transition_v1(
  p_code text,
  p_gm_key text,
  p_request_id uuid,
  p_expected_revision bigint,
  p_location_key text,
  p_location_name text,
  p_scene jsonb
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_s02, gm_scene
AS $function$
DECLARE
  v_room public.dnd_rooms;
  v_member uuid;
  v_current_revision bigint := 0;
  v_current_scene gm_scene.room_scenes%ROWTYPE;
  v_active gm_scene.room_scene_active_locations%ROWTYPE;
  v_target gm_scene.room_scene_snapshots%ROWTYPE;
  v_has_current boolean := false;
  v_has_target boolean := false;
  v_target_scene jsonb;
  v_target_digest text;
  v_request_digest text;
  v_existing_digest text;
  v_existing_result jsonb;
  v_saved jsonb;
  v_result jsonb;
  v_scene_request_id uuid;
  v_action text;
  v_previous_key text;
  v_previous_name text;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_SCENE_AUTHENTICATED_USER_REQUIRED';
  END IF;
  IF p_request_id IS NULL OR p_expected_revision IS NULL OR p_expected_revision < 0 THEN
    RAISE EXCEPTION 'S02_SCENE_LOCATION_REQUEST_INVALID';
  END IF;
  IF coalesce(p_location_key,'') !~ '^[a-z0-9]+(-[a-z0-9]+)*$'
     OR char_length(p_location_key) > 96
     OR char_length(btrim(coalesce(p_location_name,''))) NOT BETWEEN 2 AND 160 THEN
    RAISE EXCEPTION 'S02_SCENE_LOCATION_IDENTITY_INVALID';
  END IF;

  v_room := gm_s02.scene_gm_room_v1(p_code,p_gm_key);
  v_member := gm_s02.member(v_room.id);

  PERFORM pg_advisory_xact_lock(hashtextextended(v_room.id::text||':gm-scene',0));

  v_request_digest := encode(sha256(convert_to(jsonb_build_object(
    'room_id',v_room.id,
    'expected_revision',p_expected_revision,
    'location_key',p_location_key,
    'location_name',btrim(p_location_name),
    'scene_type',CASE WHEN jsonb_typeof(p_scene)='object' THEN p_scene->>'type' ELSE NULL END
  )::text,'UTF8')),'hex');

  SELECT request_digest,result
    INTO v_existing_digest,v_existing_result
    FROM gm_scene.scene_location_transition_receipts
   WHERE room_id=v_room.id AND member_id=v_member AND request_id=p_request_id
   FOR UPDATE;
  IF FOUND THEN
    IF v_existing_digest IS DISTINCT FROM v_request_digest THEN
      RAISE EXCEPTION 'S02_SCENE_LOCATION_REQUEST_DIGEST_CONFLICT';
    END IF;
    RETURN v_existing_result || jsonb_build_object('idempotent_replay',true);
  END IF;

  SELECT * INTO v_current_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR UPDATE;
  v_has_current := FOUND;
  v_current_revision := CASE WHEN v_has_current THEN v_current_scene.revision ELSE 0 END;

  SELECT * INTO v_active
    FROM gm_scene.room_scene_active_locations
   WHERE room_id=v_room.id
   FOR UPDATE;

  IF v_has_current AND v_active.room_id IS NOT NULL AND v_active.location_key=p_location_key THEN
    v_result := jsonb_build_object(
      'status','already_active',
      'room_id',v_room.id,
      'location_key',p_location_key,
      'location_name',v_active.location_name,
      'revision',v_current_revision,
      'location_action','unchanged'
    );
    INSERT INTO gm_scene.scene_location_transition_receipts(
      room_id,member_id,request_id,request_digest,result
    ) VALUES(v_room.id,v_member,p_request_id,v_request_digest,v_result);
    RETURN v_result;
  END IF;

  IF p_expected_revision <> v_current_revision THEN
    RETURN jsonb_build_object(
      'status','conflict',
      'room_id',v_room.id,
      'expected_revision',p_expected_revision,
      'current_revision',v_current_revision,
      'retryable',true
    );
  END IF;

  SELECT * INTO v_target
    FROM gm_scene.room_scene_snapshots
   WHERE room_id=v_room.id AND location_key=p_location_key
   FOR UPDATE;
  v_has_target := FOUND;

  IF v_has_target THEN
    v_target_scene := v_target.scene_json;
    v_action := 'restored';
  ELSE
    IF p_scene IS NULL OR jsonb_typeof(p_scene) IS DISTINCT FROM 'object' THEN
      RAISE EXCEPTION 'S02_SCENE_LOCATION_NEW_SCENE_REQUIRED';
    END IF;
    v_target_scene := p_scene;
    v_action := 'created';
  END IF;

  IF v_has_current THEN
    v_previous_key := CASE
      WHEN v_active.room_id IS NOT NULL THEN v_active.location_key
      ELSE 'legacy-room-scene'
    END;
    v_previous_name := CASE
      WHEN v_active.room_id IS NOT NULL THEN v_active.location_name
      ELSE 'Önceki Harita'
    END;

    IF v_previous_key <> p_location_key THEN
      INSERT INTO gm_scene.room_scene_snapshots(
        room_id,location_key,location_name,scene_revision,scene_json,scene_digest,updated_by,updated_at
      ) VALUES (
        v_room.id,v_previous_key,v_previous_name,v_current_scene.revision,
        v_current_scene.scene_json,v_current_scene.scene_digest,v_member,clock_timestamp()
      )
      ON CONFLICT(room_id,location_key) DO UPDATE SET
        location_name=EXCLUDED.location_name,
        scene_revision=EXCLUDED.scene_revision,
        scene_json=EXCLUDED.scene_json,
        scene_digest=EXCLUDED.scene_digest,
        updated_by=EXCLUDED.updated_by,
        updated_at=EXCLUDED.updated_at;
    END IF;
  END IF;

  -- Keep the underlying scene-write receipt namespace separate from the logical
  -- location-transition receipt. A scene object write may already use p_request_id
  -- in this same turn; the deterministic derived id prevents cross-operation replay
  -- digest collisions while preserving idempotency for this location transition.
  v_scene_request_id := md5(p_request_id::text||':scene-location:'||p_location_key)::uuid;
  v_saved := public.s02_scene_save_v1(
    p_code,v_room.invite_key,p_gm_key,v_scene_request_id,p_expected_revision,v_target_scene
  );
  IF coalesce(v_saved->>'status','') <> 'saved' THEN
    RAISE EXCEPTION 'S02_SCENE_LOCATION_SAVE_FAILED:%',coalesce(v_saved->>'status','unknown');
  END IF;

  IF v_has_target THEN
    DELETE FROM gm_scene.room_scene_snapshots
     WHERE room_id=v_room.id AND location_key=p_location_key;
  END IF;

  INSERT INTO gm_scene.room_scene_active_locations(
    room_id,location_key,location_name,updated_by,updated_at
  ) VALUES(v_room.id,p_location_key,btrim(p_location_name),v_member,clock_timestamp())
  ON CONFLICT(room_id) DO UPDATE SET
    location_key=EXCLUDED.location_key,
    location_name=EXCLUDED.location_name,
    updated_by=EXCLUDED.updated_by,
    updated_at=EXCLUDED.updated_at;

  v_result := jsonb_build_object(
    'status','saved',
    'room_id',v_room.id,
    'location_key',p_location_key,
    'location_name',btrim(p_location_name),
    'location_action',v_action,
    'revision',coalesce((v_saved->>'revision')::bigint,v_current_revision+1),
    'previous_location_key',v_previous_key,
    'idempotent_replay',false
  );

  INSERT INTO gm_scene.scene_location_transition_receipts(
    room_id,member_id,request_id,request_digest,result
  ) VALUES(v_room.id,v_member,p_request_id,v_request_digest,v_result);

  RETURN v_result;
END;
$function$;

ALTER FUNCTION public.s02_scene_gm_location_context_read_v1(text,text) OWNER TO postgres;
ALTER FUNCTION public.s02_scene_gm_transition_v1(text,text,uuid,bigint,text,text,jsonb) OWNER TO postgres;

REVOKE ALL ON FUNCTION public.s02_scene_gm_location_context_read_v1(text,text)
  FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.s02_scene_gm_transition_v1(text,text,uuid,bigint,text,text,jsonb)
  FROM PUBLIC,anon,authenticated,service_role;

GRANT EXECUTE ON FUNCTION public.s02_scene_gm_location_context_read_v1(text,text)
  TO authenticated;
GRANT EXECUTE ON FUNCTION public.s02_scene_gm_transition_v1(text,text,uuid,bigint,text,text,jsonb)
  TO authenticated;


-- Attested player-runtime path. The Orchestrator has already verified the signed
-- runtime attestation; this helper additionally binds the service-role call to
-- the exact room/member/user tuple before projecting that identity into the
-- existing authenticated GM scene RPC contract.
CREATE OR REPLACE FUNCTION gm_s02.scene_runtime_room_v1(
  p_room_id uuid, p_member_id uuid, p_user_id uuid, p_gm_key text
) RETURNS public.dnd_rooms
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, gm_s02
AS $function$
DECLARE v_room public.dnd_rooms;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    RAISE EXCEPTION 'S02_SCENE_RUNTIME_SERVICE_ROLE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_member_id IS NULL OR p_user_id IS NULL
     OR nullif(btrim(coalesce(p_gm_key,'')),'') IS NULL THEN
    RAISE EXCEPTION 'S02_SCENE_RUNTIME_IDENTITY_REQUIRED';
  END IF;
  SELECT * INTO v_room FROM public.dnd_rooms
   WHERE id=p_room_id AND gm_key=btrim(p_gm_key);
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_SCENE_GM_PERMISSION_REQUIRED'; END IF;
  PERFORM 1
    FROM gm_s02.bindings AS binding
    JOIN public.dnd_players AS player
      ON player.id=binding.member_id AND player.room_id=binding.room_id
   WHERE binding.room_id=p_room_id AND binding.member_id=p_member_id
     AND binding.user_id=p_user_id AND player.role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_SCENE_RUNTIME_MEMBER_BINDING_REJECTED'; END IF;
  RETURN v_room;
END;
$function$;

CREATE OR REPLACE FUNCTION public.s02_scene_runtime_location_context_read_v1(
  p_room_id uuid, p_member_id uuid, p_user_id uuid, p_gm_key text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, gm_s02
AS $function$
DECLARE
  v_room public.dnd_rooms;
  v_old_role text; v_old_sub text; v_old_claims text;
  v_result jsonb;
BEGIN
  v_room := gm_s02.scene_runtime_room_v1(p_room_id,p_member_id,p_user_id,p_gm_key);
  v_old_role := current_setting('request.jwt.claim.role',true);
  v_old_sub := current_setting('request.jwt.claim.sub',true);
  v_old_claims := current_setting('request.jwt.claims',true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub',p_user_id::text,true);
  PERFORM set_config('request.jwt.claims',jsonb_build_object('role','authenticated','sub',p_user_id)::text,true);
  v_result := public.s02_scene_gm_location_context_read_v1(v_room.room_code,p_gm_key);
  PERFORM set_config('request.jwt.claim.role',coalesce(v_old_role,''),true);
  PERFORM set_config('request.jwt.claim.sub',coalesce(v_old_sub,''),true);
  PERFORM set_config('request.jwt.claims',coalesce(v_old_claims,''),true);
  RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.s02_scene_runtime_manifest_read_v1(
  p_room_id uuid, p_member_id uuid, p_user_id uuid, p_gm_key text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, gm_s02
AS $function$
DECLARE
  v_room public.dnd_rooms;
  v_old_role text; v_old_sub text; v_old_claims text;
  v_result jsonb;
BEGIN
  v_room := gm_s02.scene_runtime_room_v1(p_room_id,p_member_id,p_user_id,p_gm_key);
  v_old_role := current_setting('request.jwt.claim.role',true);
  v_old_sub := current_setting('request.jwt.claim.sub',true);
  v_old_claims := current_setting('request.jwt.claims',true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub',p_user_id::text,true);
  PERFORM set_config('request.jwt.claims',jsonb_build_object('role','authenticated','sub',p_user_id)::text,true);
  v_result := public.s02_scene_gm_manifest_read_v1(v_room.room_code,p_gm_key);
  PERFORM set_config('request.jwt.claim.role',coalesce(v_old_role,''),true);
  PERFORM set_config('request.jwt.claim.sub',coalesce(v_old_sub,''),true);
  PERFORM set_config('request.jwt.claims',coalesce(v_old_claims,''),true);
  RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.s02_scene_runtime_transition_v1(
  p_room_id uuid, p_member_id uuid, p_user_id uuid, p_gm_key text,
  p_request_id uuid, p_expected_revision bigint, p_location_key text,
  p_location_name text, p_scene jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, gm_s02
AS $function$
DECLARE
  v_room public.dnd_rooms;
  v_old_role text; v_old_sub text; v_old_claims text;
  v_result jsonb;
BEGIN
  v_room := gm_s02.scene_runtime_room_v1(p_room_id,p_member_id,p_user_id,p_gm_key);
  v_old_role := current_setting('request.jwt.claim.role',true);
  v_old_sub := current_setting('request.jwt.claim.sub',true);
  v_old_claims := current_setting('request.jwt.claims',true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub',p_user_id::text,true);
  PERFORM set_config('request.jwt.claims',jsonb_build_object('role','authenticated','sub',p_user_id)::text,true);
  v_result := public.s02_scene_gm_transition_v1(
    v_room.room_code,p_gm_key,p_request_id,p_expected_revision,
    p_location_key,p_location_name,p_scene
  );
  PERFORM set_config('request.jwt.claim.role',coalesce(v_old_role,''),true);
  PERFORM set_config('request.jwt.claim.sub',coalesce(v_old_sub,''),true);
  PERFORM set_config('request.jwt.claims',coalesce(v_old_claims,''),true);
  RETURN v_result;
END;
$function$;

ALTER FUNCTION gm_s02.scene_runtime_room_v1(uuid,uuid,uuid,text) OWNER TO postgres;
ALTER FUNCTION public.s02_scene_runtime_location_context_read_v1(uuid,uuid,uuid,text) OWNER TO postgres;
ALTER FUNCTION public.s02_scene_runtime_manifest_read_v1(uuid,uuid,uuid,text) OWNER TO postgres;
ALTER FUNCTION public.s02_scene_runtime_transition_v1(uuid,uuid,uuid,text,uuid,bigint,text,text,jsonb) OWNER TO postgres;

REVOKE ALL ON FUNCTION gm_s02.scene_runtime_room_v1(uuid,uuid,uuid,text)
  FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.s02_scene_runtime_location_context_read_v1(uuid,uuid,uuid,text)
  FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.s02_scene_runtime_manifest_read_v1(uuid,uuid,uuid,text)
  FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.s02_scene_runtime_transition_v1(uuid,uuid,uuid,text,uuid,bigint,text,text,jsonb)
  FROM PUBLIC,anon,authenticated,service_role;

GRANT EXECUTE ON FUNCTION public.s02_scene_runtime_location_context_read_v1(uuid,uuid,uuid,text) TO service_role;
GRANT EXECUTE ON FUNCTION public.s02_scene_runtime_manifest_read_v1(uuid,uuid,uuid,text) TO service_role;
GRANT EXECUTE ON FUNCTION public.s02_scene_runtime_transition_v1(uuid,uuid,uuid,text,uuid,bigint,text,text,jsonb) TO service_role;

COMMIT;
