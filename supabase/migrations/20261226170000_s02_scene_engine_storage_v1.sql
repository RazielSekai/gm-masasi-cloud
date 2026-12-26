-- V5 Scene Engine persistence bridge.
-- Deterministic generation remains in gm_scene_engine.js; this migration owns
-- authenticated room reads, GM-only writes, idempotency and optimistic revision checks.
BEGIN;

CREATE SCHEMA IF NOT EXISTS gm_scene AUTHORIZATION postgres;
REVOKE ALL ON SCHEMA gm_scene FROM PUBLIC, anon, authenticated, service_role;

CREATE TABLE IF NOT EXISTS gm_scene.room_scenes (
  room_id uuid PRIMARY KEY REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  revision bigint NOT NULL CHECK (revision >= 1),
  scene_json jsonb NOT NULL CHECK (jsonb_typeof(scene_json)='object'),
  scene_digest text NOT NULL CHECK (scene_digest ~ '^[a-f0-9]{64}$'),
  updated_by uuid NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

CREATE TABLE IF NOT EXISTS gm_scene.scene_revision_events (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  revision bigint NOT NULL CHECK (revision >= 1),
  request_id uuid NOT NULL,
  member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE RESTRICT,
  scene_digest text NOT NULL CHECK (scene_digest ~ '^[a-f0-9]{64}$'),
  event_kind text NOT NULL DEFAULT 'scene.saved' CHECK (event_kind='scene.saved'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY(room_id,revision),
  UNIQUE(room_id,request_id)
);

CREATE TABLE IF NOT EXISTS gm_scene.scene_write_receipts (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  request_digest text NOT NULL CHECK (request_digest ~ '^[a-f0-9]{64}$'),
  result jsonb NOT NULL CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY(room_id,member_id,request_id)
);

ALTER TABLE gm_scene.room_scenes OWNER TO postgres;
ALTER TABLE gm_scene.scene_revision_events OWNER TO postgres;
ALTER TABLE gm_scene.scene_write_receipts OWNER TO postgres;

ALTER TABLE gm_scene.room_scenes ENABLE ROW LEVEL SECURITY;
ALTER TABLE gm_scene.scene_revision_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE gm_scene.scene_write_receipts ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE gm_scene.room_scenes FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON TABLE gm_scene.scene_revision_events FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON TABLE gm_scene.scene_write_receipts FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_scene_read_v1(
  p_code text,
  p_invite text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_s02, gm_scene
AS $function$
DECLARE
  v_room public.dnd_rooms;
  v_member uuid;
  v_scene gm_scene.room_scenes%ROWTYPE;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_SCENE_AUTHENTICATED_USER_REQUIRED';
  END IF;

  v_room := gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_SCENE_ROOM_INVITE_INVALID';
  END IF;
  v_member := gm_s02.member(v_room.id);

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

CREATE OR REPLACE FUNCTION public.s02_scene_save_v1(
  p_code text,
  p_invite text,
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
  v_member uuid;
  v_current_revision bigint := 0;
  v_next_revision bigint;
  v_scene_digest text;
  v_request_digest text;
  v_existing_digest text;
  v_existing_result jsonb;
  v_result jsonb;
  v_scene_type text;
  v_geometry jsonb;
  v_expected_geometry_keys text[];
  v_entity_count integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_SCENE_AUTHENTICATED_USER_REQUIRED';
  END IF;
  IF p_request_id IS NULL OR p_expected_revision IS NULL OR p_expected_revision < 0 THEN
    RAISE EXCEPTION 'S02_SCENE_REQUEST_ID_OR_REVISION_INVALID';
  END IF;
  IF p_scene IS NULL OR jsonb_typeof(p_scene) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'S02_SCENE_DOCUMENT_INVALID';
  END IF;
  IF octet_length(p_scene::text) > 4194304 THEN
    RAISE EXCEPTION 'S02_SCENE_DOCUMENT_TOO_LARGE';
  END IF;

  v_scene_type := p_scene->>'type';
  v_geometry := p_scene->'geometry';
  v_expected_geometry_keys := CASE v_scene_type
    WHEN 'orman' THEN ARRAY['clearings','path','trees','bushes','rocks','stumps','flowers']
    WHEN 'magara' THEN ARRAY['grid','rooms','stalagmites','crystals','pebbles','puddles','dark']
    WHEN 'han' THEN ARRAY['building','hall','kitchen','store','walls','doors','windows','bar','stools','fireplace','oven','tables','rugs','stairs','barrels']
    WHEN 'zindan' THEN ARRAY['grid','rooms','doors','pillars','traps','chests','altar','tints']
    ELSE NULL
  END;

  IF p_scene->>'schemaVersion' IS DISTINCT FROM '1'
     OR coalesce(p_scene->>'generatorVersion','') !~ '^[0-9]+\.[0-9]+\.[0-9]+$'
     OR v_scene_type NOT IN ('orman','magara','han','zindan')
     OR coalesce(p_scene->>'seed','')='' OR char_length(p_scene->>'seed')>64
     OR coalesce(p_scene->>'width','') !~ '^[0-9]+$'
     OR coalesce(p_scene->>'height','') !~ '^[0-9]+$'
     OR (p_scene->>'width')::integer NOT BETWEEN 24 AND 60
     OR (p_scene->>'height')::integer NOT BETWEEN 18 AND 44
     OR jsonb_typeof(v_geometry) IS DISTINCT FROM 'object'
     OR NOT (v_geometry ?& v_expected_geometry_keys)
     OR jsonb_typeof(p_scene->'entities') IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_scene->'entities') > 500 THEN
    RAISE EXCEPTION 'S02_SCENE_DOCUMENT_SCHEMA_INVALID';
  END IF;

  SELECT count(*) INTO v_entity_count
    FROM jsonb_array_elements(p_scene->'entities') e
   WHERE jsonb_typeof(e) IS DISTINCT FROM 'object'
      OR coalesce(e->>'id','') !~ '^[A-Za-z0-9_-]{1,64}$'
      OR coalesce(e->>'kind','') NOT IN ('pc','ally','neutral','enemy','object')
      OR jsonb_typeof(e->'x') IS DISTINCT FROM 'number'
      OR jsonb_typeof(e->'y') IS DISTINCT FROM 'number';
  IF v_entity_count > 0 THEN
    RAISE EXCEPTION 'S02_SCENE_ENTITY_SCHEMA_INVALID';
  END IF;

  v_room := gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_SCENE_ROOM_INVITE_INVALID';
  END IF;
  v_member := gm_s02.member(v_room.id);
  IF v_room.gm_key IS DISTINCT FROM btrim(coalesce(p_gm_key,'')) THEN
    RAISE EXCEPTION 'S02_SCENE_GM_PERMISSION_REQUIRED';
  END IF;

  v_scene_digest := encode(sha256(convert_to(p_scene::text,'UTF8')),'hex');
  v_request_digest := encode(sha256(convert_to(
    jsonb_build_object(
      'room_id',v_room.id,
      'expected_revision',p_expected_revision,
      'scene',p_scene
    )::text,'UTF8'
  )),'hex');

  PERFORM pg_advisory_xact_lock(hashtextextended(v_room.id::text||':gm-scene',0));

  SELECT request_digest,result
    INTO v_existing_digest,v_existing_result
    FROM gm_scene.scene_write_receipts
   WHERE room_id=v_room.id
     AND member_id=v_member
     AND request_id=p_request_id
   FOR UPDATE;
  IF FOUND THEN
    IF v_existing_digest IS DISTINCT FROM v_request_digest THEN
      RAISE EXCEPTION 'S02_SCENE_REQUEST_DIGEST_CONFLICT';
    END IF;
    RETURN v_existing_result||jsonb_build_object('idempotent_replay',true);
  END IF;

  SELECT revision INTO v_current_revision
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR UPDATE;
  v_current_revision := coalesce(v_current_revision,0);

  IF p_expected_revision <> v_current_revision THEN
    RETURN jsonb_build_object(
      'status','conflict',
      'room_id',v_room.id,
      'expected_revision',p_expected_revision,
      'current_revision',v_current_revision,
      'retryable',true
    );
  END IF;

  v_next_revision := v_current_revision + 1;

  INSERT INTO gm_scene.room_scenes(
    room_id,revision,scene_json,scene_digest,updated_by,updated_at
  ) VALUES (
    v_room.id,v_next_revision,p_scene,v_scene_digest,v_member,clock_timestamp()
  )
  ON CONFLICT(room_id) DO UPDATE SET
    revision=EXCLUDED.revision,
    scene_json=EXCLUDED.scene_json,
    scene_digest=EXCLUDED.scene_digest,
    updated_by=EXCLUDED.updated_by,
    updated_at=EXCLUDED.updated_at;

  INSERT INTO gm_scene.scene_revision_events(
    room_id,revision,request_id,member_id,scene_digest
  ) VALUES(v_room.id,v_next_revision,p_request_id,v_member,v_scene_digest);

  v_result := jsonb_build_object(
    'status','saved',
    'room_id',v_room.id,
    'member_id',v_member,
    'request_id',p_request_id,
    'revision',v_next_revision,
    'digest',v_scene_digest,
    'updated_at',clock_timestamp(),
    'idempotent_replay',false
  );

  INSERT INTO gm_scene.scene_write_receipts(
    room_id,member_id,request_id,request_digest,result
  ) VALUES(v_room.id,v_member,p_request_id,v_request_digest,v_result);

  RETURN v_result;
END;
$function$;

ALTER FUNCTION public.s02_scene_read_v1(text,text) OWNER TO postgres;
ALTER FUNCTION public.s02_scene_save_v1(text,text,text,uuid,bigint,jsonb) OWNER TO postgres;

REVOKE ALL ON FUNCTION public.s02_scene_read_v1(text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.s02_scene_save_v1(text,text,text,uuid,bigint,jsonb) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_scene_read_v1(text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.s02_scene_save_v1(text,text,text,uuid,bigint,jsonb) TO authenticated;

COMMIT;
