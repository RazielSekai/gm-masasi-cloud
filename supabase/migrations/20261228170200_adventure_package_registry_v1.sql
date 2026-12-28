-- Adventure Package Metadata Registry and Campaign Manifest Registry V1
-- Research branch only. Install after 20261228170100_adventure_transition_commit_v1.sql.
-- No Storage bucket is created by this migration; object bytes remain in private Storage.
BEGIN;

DO $preflight$
BEGIN
  IF to_regnamespace('gm_adventure') IS NULL
     OR to_regclass('gm_adventure.packages') IS NULL
     OR to_regprocedure('auth.role()') IS NULL THEN
    RAISE EXCEPTION 'ADVENTURE_PACKAGE_REGISTRY_REQUIRES_TRANSITION_V1';
  END IF;
END;
$preflight$;

CREATE TABLE gm_adventure.package_registry (
  package_kind text NOT NULL CHECK (package_kind IN ('world','adventure','reference')),
  package_id text NOT NULL CHECK (package_id ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  package_version text NOT NULL CHECK (package_version ~ '^(0|[1-9][0-9]*)[.](0|[1-9][0-9]*)[.](0|[1-9][0-9]*)(-((0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)([.](0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*))*))?([+]([0-9A-Za-z-]+([.][0-9A-Za-z-]+)*))?$'),
  content_sha256 text NOT NULL CHECK (content_sha256 ~ '^[a-f0-9]{64}$'),
  byte_length integer NOT NULL CHECK (byte_length BETWEEN 1 AND 256000),
  bucket_id text NOT NULL DEFAULT 'gm-adventure-private'
    CHECK (bucket_id='gm-adventure-private'),
  object_path text NOT NULL,
  registered_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(package_kind,package_id,package_version),
  CONSTRAINT gm_adventure_package_registry_path_check CHECK (
    object_path =
      'packages/' || package_kind || '/' || package_id || '/' ||
      replace(package_version,'+','%2B') || '.json'
  )
);

CREATE TABLE gm_adventure.campaign_manifests (
  campaign_id text NOT NULL CHECK (campaign_id ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  campaign_version text NOT NULL CHECK (campaign_version ~ '^(0|[1-9][0-9]*)[.](0|[1-9][0-9]*)[.](0|[1-9][0-9]*)(-((0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)([.](0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*))*))?([+]([0-9A-Za-z-]+([.][0-9A-Za-z-]+)*))?$'),
  manifest_payload jsonb NOT NULL CHECK (
    pg_catalog.jsonb_typeof(manifest_payload)='object'
    AND manifest_payload->>'protocol'='GM_ADVENTURE_CAMPAIGN_MANIFEST_V1'
    AND manifest_payload->'schema_version'='1'::jsonb
    AND manifest_payload->>'campaign_id'=campaign_id
    AND manifest_payload->>'campaign_version'=campaign_version
    AND pg_catalog.jsonb_typeof(manifest_payload->'world')='object'
    AND pg_catalog.jsonb_typeof(manifest_payload->'adventure_modules')='array'
    AND pg_catalog.jsonb_typeof(manifest_payload->'reference_packs')='array'
    AND pg_catalog.octet_length(manifest_payload::text)<=256000
  ),
  registered_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(campaign_id,campaign_version)
);

ALTER TABLE gm_adventure.package_registry ENABLE ROW LEVEL SECURITY;
ALTER TABLE gm_adventure.campaign_manifests ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON gm_adventure.package_registry FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON gm_adventure.campaign_manifests FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION gm_adventure.prevent_package_registry_mutation_v1()
RETURNS trigger
LANGUAGE plpgsql
SET search_path=''
AS $trigger$
BEGIN
  RAISE EXCEPTION 'GM_ADVENTURE_PACKAGE_REGISTRY_IMMUTABLE';
END;
$trigger$;
ALTER FUNCTION gm_adventure.prevent_package_registry_mutation_v1() OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_adventure.prevent_package_registry_mutation_v1() FROM PUBLIC, anon, authenticated, service_role;

CREATE TRIGGER gm_adventure_package_registry_immutable
BEFORE UPDATE OR DELETE ON gm_adventure.package_registry
FOR EACH ROW EXECUTE FUNCTION gm_adventure.prevent_package_registry_mutation_v1();
CREATE TRIGGER gm_adventure_package_registry_no_truncate
BEFORE TRUNCATE ON gm_adventure.package_registry
FOR EACH STATEMENT EXECUTE FUNCTION gm_adventure.prevent_package_registry_mutation_v1();

CREATE TRIGGER gm_adventure_campaign_manifests_immutable
BEFORE UPDATE OR DELETE ON gm_adventure.campaign_manifests
FOR EACH ROW EXECUTE FUNCTION gm_adventure.prevent_package_registry_mutation_v1();
CREATE TRIGGER gm_adventure_campaign_manifests_no_truncate
BEFORE TRUNCATE ON gm_adventure.campaign_manifests
FOR EACH STATEMENT EXECUTE FUNCTION gm_adventure.prevent_package_registry_mutation_v1();

CREATE OR REPLACE FUNCTION public.gm_adventure_register_package_metadata_v1(
  p_package_kind text,
  p_package_id text,
  p_package_version text,
  p_content_sha256 text,
  p_byte_length integer,
  p_object_path text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  v_existing gm_adventure.package_registry%ROWTYPE;
  v_expected_path text;
BEGIN
  IF coalesce(auth.role(),'') IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'GM_ADVENTURE_SERVICE_ROLE_REQUIRED';
  END IF;

  IF p_package_kind IS NULL OR p_package_kind NOT IN ('world','adventure','reference')
     OR coalesce(p_package_id,'') !~ '^[a-z0-9]+(-[a-z0-9]+)*$'
     OR coalesce(p_package_version,'') !~ '^(0|[1-9][0-9]*)[.](0|[1-9][0-9]*)[.](0|[1-9][0-9]*)(-((0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)([.](0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*))*))?([+]([0-9A-Za-z-]+([.][0-9A-Za-z-]+)*))?$'
     OR coalesce(p_content_sha256,'') !~ '^[a-f0-9]{64}$'
     OR p_byte_length IS NULL OR p_byte_length<1 OR p_byte_length>256000 THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_PACKAGE_METADATA_INVALID');
  END IF;

  v_expected_path := 'packages/' || p_package_kind || '/' || p_package_id || '/' ||
    pg_catalog.replace(p_package_version,'+','%2B') || '.json';
  IF p_object_path IS DISTINCT FROM v_expected_path THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_PACKAGE_OBJECT_PATH_INVALID');
  END IF;

  INSERT INTO gm_adventure.package_registry(
    package_kind,package_id,package_version,content_sha256,byte_length,bucket_id,object_path
  ) VALUES (
    p_package_kind,p_package_id,p_package_version,p_content_sha256,p_byte_length,
    'gm-adventure-private',v_expected_path
  )
  ON CONFLICT(package_kind,package_id,package_version) DO NOTHING;

  SELECT * INTO v_existing
    FROM gm_adventure.package_registry
   WHERE package_kind=p_package_kind
     AND package_id=p_package_id
     AND package_version=p_package_version;

  IF v_existing.content_sha256 IS DISTINCT FROM p_content_sha256
     OR v_existing.byte_length IS DISTINCT FROM p_byte_length
     OR v_existing.bucket_id IS DISTINCT FROM 'gm-adventure-private'
     OR v_existing.object_path IS DISTINCT FROM v_expected_path THEN
    RETURN pg_catalog.jsonb_build_object(
      'status','conflict','error_code','ADVENTURE_PACKAGE_VERSION_ALREADY_REGISTERED',
      'package_kind',p_package_kind,'package_id',p_package_id,'package_version',p_package_version
    );
  END IF;

  RETURN pg_catalog.jsonb_build_object(
    'status','registered_or_existing',
    'package_kind',p_package_kind,'package_id',p_package_id,
    'package_version',p_package_version,'content_sha256',p_content_sha256,
    'byte_length',p_byte_length,'bucket_id','gm-adventure-private','object_path',v_expected_path
  );
END;
$function$;
ALTER FUNCTION public.gm_adventure_register_package_metadata_v1(text,text,text,text,integer,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_adventure_register_package_metadata_v1(text,text,text,text,integer,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.gm_adventure_register_package_metadata_v1(text,text,text,text,integer,text) TO service_role;

CREATE OR REPLACE FUNCTION public.gm_adventure_get_package_metadata_v1(
  p_package_kind text,
  p_package_id text,
  p_package_version text
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  v_package gm_adventure.package_registry%ROWTYPE;
BEGIN
  IF coalesce(auth.role(),'') IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'GM_ADVENTURE_SERVICE_ROLE_REQUIRED';
  END IF;
  IF p_package_kind IS NULL OR p_package_kind NOT IN ('world','adventure','reference')
     OR coalesce(p_package_id,'') !~ '^[a-z0-9]+(-[a-z0-9]+)*$'
     OR coalesce(p_package_version,'') !~ '^(0|[1-9][0-9]*)[.](0|[1-9][0-9]*)[.](0|[1-9][0-9]*)(-((0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)([.](0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*))*))?([+]([0-9A-Za-z-]+([.][0-9A-Za-z-]+)*))?$' THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_PACKAGE_METADATA_LOOKUP_INVALID');
  END IF;

  SELECT * INTO v_package
    FROM gm_adventure.package_registry
   WHERE package_kind=p_package_kind
     AND package_id=p_package_id
     AND package_version=p_package_version;
  IF NOT FOUND THEN
    RETURN pg_catalog.jsonb_build_object('status','not_found');
  END IF;
  RETURN pg_catalog.jsonb_build_object(
    'status','found',
    'package',pg_catalog.jsonb_build_object(
      'package_kind',v_package.package_kind,
      'package_id',v_package.package_id,
      'package_version',v_package.package_version,
      'content_sha256',v_package.content_sha256,
      'byte_length',v_package.byte_length,
      'bucket_id',v_package.bucket_id,
      'object_path',v_package.object_path
    )
  );
END;
$function$;
ALTER FUNCTION public.gm_adventure_get_package_metadata_v1(text,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_adventure_get_package_metadata_v1(text,text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.gm_adventure_get_package_metadata_v1(text,text,text) TO service_role;

CREATE OR REPLACE FUNCTION public.gm_adventure_register_campaign_manifest_v1(
  p_manifest jsonb
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  v_campaign_id text;
  v_campaign_version text;
  v_pin jsonb;
  v_start text;
  v_count integer;
  v_found boolean;
  v_existing jsonb;
  v_pin_ids text[] := ARRAY[]::text[];
BEGIN
  IF coalesce(auth.role(),'') IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'GM_ADVENTURE_SERVICE_ROLE_REQUIRED';
  END IF;

  IF pg_catalog.jsonb_typeof(p_manifest) IS DISTINCT FROM 'object'
     OR p_manifest->>'protocol' IS DISTINCT FROM 'GM_ADVENTURE_CAMPAIGN_MANIFEST_V1'
     OR p_manifest->'schema_version' IS DISTINCT FROM '1'::jsonb
     OR pg_catalog.jsonb_typeof(p_manifest->'world') IS DISTINCT FROM 'object'
     OR pg_catalog.jsonb_typeof(p_manifest->'adventure_modules') IS DISTINCT FROM 'array'
     OR pg_catalog.jsonb_typeof(p_manifest->'reference_packs') IS DISTINCT FROM 'array'
     OR pg_catalog.octet_length(p_manifest::text)>256000
     OR coalesce(p_manifest->>'title','')=''
     OR coalesce(p_manifest->>'start_adventure_id','') !~ '^[a-z0-9]+(-[a-z0-9]+)*$' THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_CAMPAIGN_MANIFEST_ENVELOPE_INVALID');
  END IF;

  v_campaign_id := p_manifest->>'campaign_id';
  v_campaign_version := p_manifest->>'campaign_version';
  v_start := p_manifest->>'start_adventure_id';

  IF coalesce(v_campaign_id,'') !~ '^[a-z0-9]+(-[a-z0-9]+)*$'
     OR coalesce(v_campaign_version,'') !~ '^(0|[1-9][0-9]*)[.](0|[1-9][0-9]*)[.](0|[1-9][0-9]*)(-((0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)([.](0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*))*))?([+]([0-9A-Za-z-]+([.][0-9A-Za-z-]+)*))?$'
     OR pg_catalog.jsonb_typeof(p_manifest->'world'->'content_sha256') IS DISTINCT FROM 'string'
     OR coalesce(p_manifest->'world'->>'package_id','') !~ '^[a-z0-9]+(-[a-z0-9]+)*$'
     OR coalesce(p_manifest->'world'->>'package_version','') !~ '^(0|[1-9][0-9]*)[.](0|[1-9][0-9]*)[.](0|[1-9][0-9]*)(-((0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)([.](0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*))*))?([+]([0-9A-Za-z-]+([.][0-9A-Za-z-]+)*))?$'
     OR coalesce(p_manifest->'world'->>'content_sha256','') !~ '^[a-f0-9]{64}$' THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_CAMPAIGN_MANIFEST_IDENTITY_INVALID');
  END IF;

  IF pg_catalog.jsonb_array_length(p_manifest->'adventure_modules')<1
     OR pg_catalog.jsonb_array_length(p_manifest->'adventure_modules')>40
     OR pg_catalog.jsonb_array_length(p_manifest->'reference_packs')>100 THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_CAMPAIGN_MANIFEST_DEPENDENCY_LIMIT');
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM gm_adventure.package_registry r
     WHERE r.package_kind='world'
       AND r.package_id=p_manifest->'world'->>'package_id'
       AND r.package_version=p_manifest->'world'->>'package_version'
       AND r.content_sha256=p_manifest->'world'->>'content_sha256'
  ) INTO v_found;
  IF NOT v_found THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_CAMPAIGN_WORLD_PIN_NOT_REGISTERED');
  END IF;

  v_pin_ids := ARRAY[]::text[];
  FOR v_pin IN SELECT value FROM pg_catalog.jsonb_array_elements(p_manifest->'adventure_modules')
  LOOP
    IF pg_catalog.jsonb_typeof(v_pin) IS DISTINCT FROM 'object'
       OR coalesce(v_pin->>'package_id','') !~ '^[a-z0-9]+(-[a-z0-9]+)*$'
       OR coalesce(v_pin->>'package_version','') !~ '^(0|[1-9][0-9]*)[.](0|[1-9][0-9]*)[.](0|[1-9][0-9]*)(-((0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)([.](0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*))*))?([+]([0-9A-Za-z-]+([.][0-9A-Za-z-]+)*))?$'
       OR coalesce(v_pin->>'content_sha256','') !~ '^[a-f0-9]{64}$' THEN
      RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_CAMPAIGN_ADVENTURE_PIN_INVALID');
    END IF;
    IF (v_pin->>'package_id')=ANY(v_pin_ids) THEN
      RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_CAMPAIGN_DUPLICATE_ADVENTURE_PIN');
    END IF;
    v_pin_ids := pg_catalog.array_append(v_pin_ids,v_pin->>'package_id');
    SELECT EXISTS (
      SELECT 1 FROM gm_adventure.package_registry r
       WHERE r.package_kind='adventure'
         AND r.package_id=(v_pin->>'package_id')
         AND r.package_version=(v_pin->>'package_version')
         AND r.content_sha256=(v_pin->>'content_sha256')
    ) INTO v_found;
    IF NOT v_found THEN
      RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_CAMPAIGN_ADVENTURE_PIN_NOT_REGISTERED');
    END IF;
  END LOOP;

  IF NOT (v_start=ANY(v_pin_ids)) THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_CAMPAIGN_START_ADVENTURE_NOT_PINNED');
  END IF;

  v_pin_ids := ARRAY[]::text[];
  FOR v_pin IN SELECT value FROM pg_catalog.jsonb_array_elements(p_manifest->'reference_packs')
  LOOP
    IF pg_catalog.jsonb_typeof(v_pin) IS DISTINCT FROM 'object'
       OR coalesce(v_pin->>'package_id','') !~ '^[a-z0-9]+(-[a-z0-9]+)*$'
       OR coalesce(v_pin->>'package_version','') !~ '^(0|[1-9][0-9]*)[.](0|[1-9][0-9]*)[.](0|[1-9][0-9]*)(-((0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)([.](0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*))*))?([+]([0-9A-Za-z-]+([.][0-9A-Za-z-]+)*))?$'
       OR coalesce(v_pin->>'content_sha256','') !~ '^[a-f0-9]{64}$' THEN
      RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_CAMPAIGN_REFERENCE_PIN_INVALID');
    END IF;
    IF v_pin->>'package_id'=ANY(v_pin_ids) THEN
      RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_CAMPAIGN_DUPLICATE_REFERENCE_PIN');
    END IF;
    v_pin_ids := pg_catalog.array_append(v_pin_ids,v_pin->>'package_id');
    SELECT EXISTS (
      SELECT 1 FROM gm_adventure.package_registry r
       WHERE r.package_kind='reference'
         AND r.package_id=v_pin->>'package_id'
         AND r.package_version=v_pin->>'package_version'
         AND r.content_sha256=v_pin->>'content_sha256'
    ) INTO v_found;
    IF NOT v_found THEN
      RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_CAMPAIGN_REFERENCE_PIN_NOT_REGISTERED');
    END IF;
  END LOOP;

  INSERT INTO gm_adventure.campaign_manifests(campaign_id,campaign_version,manifest_payload)
  VALUES(v_campaign_id,v_campaign_version,p_manifest)
  ON CONFLICT(campaign_id,campaign_version) DO NOTHING;

  SELECT manifest_payload INTO v_existing
    FROM gm_adventure.campaign_manifests
   WHERE campaign_id=v_campaign_id AND campaign_version=v_campaign_version;

  IF v_existing IS DISTINCT FROM p_manifest THEN
    RETURN pg_catalog.jsonb_build_object(
      'status','conflict','error_code','ADVENTURE_CAMPAIGN_VERSION_ALREADY_REGISTERED',
      'campaign_id',v_campaign_id,'campaign_version',v_campaign_version
    );
  END IF;

  RETURN pg_catalog.jsonb_build_object(
    'status','registered_or_existing',
    'campaign_id',v_campaign_id,'campaign_version',v_campaign_version
  );
END;
$function$;
ALTER FUNCTION public.gm_adventure_register_campaign_manifest_v1(jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_adventure_register_campaign_manifest_v1(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.gm_adventure_register_campaign_manifest_v1(jsonb) TO service_role;

CREATE OR REPLACE FUNCTION public.gm_adventure_get_campaign_manifest_v1(
  p_campaign_id text,
  p_campaign_version text
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  v_manifest jsonb;
BEGIN
  IF coalesce(auth.role(),'') IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'GM_ADVENTURE_SERVICE_ROLE_REQUIRED';
  END IF;
  IF coalesce(p_campaign_id,'') !~ '^[a-z0-9]+(-[a-z0-9]+)*$'
     OR coalesce(p_campaign_version,'') !~ '^(0|[1-9][0-9]*)[.](0|[1-9][0-9]*)[.](0|[1-9]*)(-((0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)([.](0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*))*))?([+]([0-9A-Za-z-]+([.][0-9A-Za-z-]+)*))?
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_CAMPAIGN_LOOKUP_INVALID');
  END IF;
  SELECT manifest_payload INTO v_manifest
    FROM gm_adventure.campaign_manifests
   WHERE campaign_id=p_campaign_id AND campaign_version=p_campaign_version;
  IF NOT FOUND THEN RETURN pg_catalog.jsonb_build_object('status','not_found'); END IF;
  RETURN pg_catalog.jsonb_build_object('status','found','manifest',v_manifest);
END;
$function$;
ALTER FUNCTION public.gm_adventure_get_campaign_manifest_v1(text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_adventure_get_campaign_manifest_v1(text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.gm_adventure_get_campaign_manifest_v1(text,text) TO service_role;

NOTIFY pgrst, 'reload schema';
COMMIT;
 THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_CAMPAIGN_LOOKUP_INVALID');
  END IF;
  SELECT manifest_payload INTO v_manifest
    FROM gm_adventure.campaign_manifests
   WHERE campaign_id=p_campaign_id AND campaign_version=p_campaign_version;
  IF NOT FOUND THEN RETURN pg_catalog.jsonb_build_object('status','not_found'); END IF;
  RETURN pg_catalog.jsonb_build_object('status','found','manifest',v_manifest);
END;
$function$;
ALTER FUNCTION public.gm_adventure_get_campaign_manifest_v1(text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_adventure_get_campaign_manifest_v1(text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.gm_adventure_get_campaign_manifest_v1(text,text) TO service_role;

NOTIFY pgrst, 'reload schema';
COMMIT;
