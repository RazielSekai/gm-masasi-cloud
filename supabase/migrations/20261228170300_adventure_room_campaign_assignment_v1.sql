-- Adventure room-to-campaign assignment V1.
-- Research branch only. Apply after the immutable package/manifest registry V1.
-- Assignment is server-authoritative and initializes the first adventure cursor atomically.
BEGIN;

DO $preflight$
BEGIN
  IF to_regclass('public.dnd_rooms') IS NULL
     OR to_regclass('gm_adventure.cursors') IS NULL
     OR to_regclass('gm_adventure.campaign_manifests') IS NULL
     OR to_regclass('gm_adventure.package_registry') IS NULL
     OR to_regprocedure('auth.role()') IS NULL THEN
    RAISE EXCEPTION 'ADVENTURE_ROOM_ASSIGNMENT_V1_DEPENDENCY_MISSING';
  END IF;
END;
$preflight$;

CREATE TABLE gm_adventure.room_campaign_assignments (
  room_id uuid PRIMARY KEY REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  campaign_id text NOT NULL CHECK (campaign_id ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  campaign_version text NOT NULL CHECK (campaign_version ~ '^(0|[1-9][0-9]*)[.](0|[1-9][0-9]*)[.](0|[1-9]*)(-((0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)([.](0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*))*))?([+]([0-9A-Za-z-]+([.][0-9A-Za-z-]+)*))?$'),
  adventure_package_id text NOT NULL CHECK (adventure_package_id ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  adventure_package_version text NOT NULL CHECK (adventure_package_version ~ '^(0|[1-9][0-9]*)[.](0|[1-9][0-9]*)[.](0|[1-9]*)(-((0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)([.](0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*))*))?([+]([0-9A-Za-z-]+([.][0-9A-Za-z-]+)*))?$'),
  start_node_id text NOT NULL CHECK (start_node_id ~ '^node:[a-z0-9]+(-[a-z0-9]+)*$'),
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT room_campaign_assignment_immutable_identity
    UNIQUE(room_id,campaign_id,campaign_version,adventure_package_id,adventure_package_version,start_node_id)
);

ALTER TABLE gm_adventure.room_campaign_assignments ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON gm_adventure.room_campaign_assignments FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION gm_adventure.prevent_room_campaign_assignment_mutation_v1()
RETURNS trigger
LANGUAGE plpgsql
SET search_path=''
AS $trigger$
BEGIN
  IF TG_OP='DELETE' AND pg_catalog.pg_trigger_depth()>1 THEN
    RETURN OLD;
  END IF;
  RAISE EXCEPTION 'GM_ADVENTURE_ROOM_CAMPAIGN_ASSIGNMENT_IMMUTABLE';
END;
$trigger$;
ALTER FUNCTION gm_adventure.prevent_room_campaign_assignment_mutation_v1() OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_adventure.prevent_room_campaign_assignment_mutation_v1() FROM PUBLIC, anon, authenticated, service_role;

CREATE TRIGGER gm_adventure_room_campaign_assignment_immutable
BEFORE UPDATE OR DELETE ON gm_adventure.room_campaign_assignments
FOR EACH ROW EXECUTE FUNCTION gm_adventure.prevent_room_campaign_assignment_mutation_v1();
CREATE TRIGGER gm_adventure_room_campaign_assignment_no_truncate
BEFORE TRUNCATE ON gm_adventure.room_campaign_assignments
FOR EACH STATEMENT EXECUTE FUNCTION gm_adventure.prevent_room_campaign_assignment_mutation_v1();

CREATE OR REPLACE FUNCTION public.gm_adventure_assign_campaign_v1(
  p_room_id uuid,
  p_campaign_id text,
  p_campaign_version text,
  p_adventure_package_id text,
  p_adventure_package_version text,
  p_start_node_id text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_manifest jsonb;
  v_world_package_id text;
  v_world_package_version text;
  v_world_digest text;
  v_adventure_pin jsonb;
  v_registered_digest text;
  v_existing gm_adventure.room_campaign_assignments%ROWTYPE;
  v_cursor gm_adventure.cursors%ROWTYPE;
BEGIN
  IF coalesce(auth.role(),'') IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'GM_ADVENTURE_SERVICE_ROLE_REQUIRED';
  END IF;
  IF p_room_id IS NULL
     OR coalesce(p_campaign_id,'') !~ '^[a-z0-9]+(-[a-z0-9]+)*$'
     OR coalesce(p_campaign_version,'') !~ '^(0|[1-9][0-9]*)[.](0|[1-9][0-9]*)[.](0|[1-9]*)(-((0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)([.](0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*))*))?([+]([0-9A-Za-z-]+([.][0-9A-Za-z-]+)*))?$'
     OR coalesce(p_adventure_package_id,'') !~ '^[a-z0-9]+(-[a-z0-9]+)*$'
     OR coalesce(p_adventure_package_version,'') !~ '^(0|[1-9][0-9]*)[.](0|[1-9][0-9]*)[.](0|[1-9]*)(-((0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)([.](0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*))*))?([+]([0-9A-Za-z-]+([.][0-9A-Za-z-]+)*))?$'
     OR coalesce(p_start_node_id,'') !~ '^node:[a-z0-9]+(-[a-z0-9]+)*$' THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_ASSIGNMENT_INPUT_INVALID');
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE id=p_room_id
   FOR UPDATE;
  IF NOT FOUND THEN
    RETURN pg_catalog.jsonb_build_object('status','not_found','error_code','ADVENTURE_ASSIGNMENT_ROOM_NOT_FOUND');
  END IF;

  SELECT * INTO v_existing
    FROM gm_adventure.room_campaign_assignments
   WHERE room_id=p_room_id;
  IF FOUND THEN
    IF v_existing.campaign_id=p_campaign_id
       AND v_existing.campaign_version=p_campaign_version
       AND v_existing.adventure_package_id=p_adventure_package_id
       AND v_existing.adventure_package_version=p_adventure_package_version
       AND v_existing.start_node_id=p_start_node_id THEN
      RETURN pg_catalog.jsonb_build_object(
        'status','already_assigned',
        'room_id',p_room_id,
        'campaign_id',v_existing.campaign_id,
        'campaign_version',v_existing.campaign_version,
        'adventure_package_id',v_existing.adventure_package_id,
        'adventure_package_version',v_existing.adventure_package_version,
        'active_node_id',v_existing.start_node_id
      );
    END IF;
    RETURN pg_catalog.jsonb_build_object('status','conflict','error_code','ADVENTURE_ROOM_ALREADY_ASSIGNED');
  END IF;

  SELECT * INTO v_cursor
    FROM gm_adventure.cursors
   WHERE room_id=p_room_id;
  IF FOUND THEN
    RETURN pg_catalog.jsonb_build_object('status','conflict','error_code','ADVENTURE_CURSOR_ALREADY_INITIALIZED');
  END IF;

  SELECT manifest_payload INTO v_manifest
    FROM gm_adventure.campaign_manifests
   WHERE campaign_id=p_campaign_id
     AND campaign_version=p_campaign_version;
  IF NOT FOUND THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_CAMPAIGN_NOT_REGISTERED');
  END IF;

  IF v_manifest->>'start_adventure_id' IS DISTINCT FROM p_adventure_package_id THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_START_PACKAGE_NOT_MANIFEST_START');
  END IF;

  SELECT value INTO v_adventure_pin
    FROM pg_catalog.jsonb_array_elements(v_manifest->'adventure_modules')
   WHERE value->>'package_id'=p_adventure_package_id
     AND value->>'package_version'=p_adventure_package_version;
  IF v_adventure_pin IS NULL THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_START_PACKAGE_NOT_PINNED');
  END IF;

  SELECT r.content_sha256 INTO v_registered_digest
    FROM gm_adventure.package_registry r
   WHERE r.package_kind='adventure'
     AND r.package_id=p_adventure_package_id
     AND r.package_version=p_adventure_package_version;
  IF v_registered_digest IS NULL
     OR v_registered_digest IS DISTINCT FROM v_adventure_pin->>'content_sha256' THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_START_PACKAGE_METADATA_MISMATCH');
  END IF;

  INSERT INTO gm_adventure.room_campaign_assignments(
    room_id,campaign_id,campaign_version,
    adventure_package_id,adventure_package_version,start_node_id
  ) VALUES (
    p_room_id,p_campaign_id,p_campaign_version,
    p_adventure_package_id,p_adventure_package_version,p_start_node_id
  );

  INSERT INTO gm_adventure.cursors(
    room_id,package_id,package_version,active_node_id,revision
  ) VALUES (
    p_room_id,p_adventure_package_id,p_adventure_package_version,p_start_node_id,0
  );

  RETURN pg_catalog.jsonb_build_object(
    'status','assigned',
    'room_id',p_room_id,
    'campaign_id',p_campaign_id,
    'campaign_version',p_campaign_version,
    'adventure_package_id',p_adventure_package_id,
    'adventure_package_version',p_adventure_package_version,
    'active_node_id',p_start_node_id,
    'cursor_revision',0
  );
END;
$function$;
ALTER FUNCTION public.gm_adventure_assign_campaign_v1(uuid,text,text,text,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_adventure_assign_campaign_v1(uuid,text,text,text,text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.gm_adventure_assign_campaign_v1(uuid,text,text,text,text,text) TO service_role;

CREATE OR REPLACE FUNCTION public.gm_adventure_get_room_assignment_v1(p_room_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  v_assignment gm_adventure.room_campaign_assignments%ROWTYPE;
BEGIN
  IF coalesce(auth.role(),'') IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'GM_ADVENTURE_SERVICE_ROLE_REQUIRED';
  END IF;
  IF p_room_id IS NULL THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_ASSIGNMENT_ROOM_ID_REQUIRED');
  END IF;
  SELECT * INTO v_assignment
    FROM gm_adventure.room_campaign_assignments
   WHERE room_id=p_room_id;
  IF NOT FOUND THEN
    RETURN pg_catalog.jsonb_build_object('status','not_found');
  END IF;
  RETURN pg_catalog.jsonb_build_object(
    'status','found',
    'assignment',pg_catalog.jsonb_build_object(
      'room_id',v_assignment.room_id,
      'campaign_id',v_assignment.campaign_id,
      'campaign_version',v_assignment.campaign_version,
      'adventure_package_id',v_assignment.adventure_package_id,
      'adventure_package_version',v_assignment.adventure_package_version,
      'start_node_id',v_assignment.start_node_id,
      'created_at',v_assignment.created_at
    )
  );
END;
$function$;
ALTER FUNCTION public.gm_adventure_get_room_assignment_v1(uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_adventure_get_room_assignment_v1(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.gm_adventure_get_room_assignment_v1(uuid) TO service_role;

NOTIFY pgrst, 'reload schema';
COMMIT;
