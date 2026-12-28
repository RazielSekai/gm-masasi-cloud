-- Acceptance for Adventure Package Metadata Registry and Campaign Manifest Registry V1.
-- Runs after the transition V1 migration in the disposable PostgreSQL 17 workflow.
BEGIN;
SET LOCAL request.jwt.claim.role = 'service_role';

DO $test$
DECLARE
  v_result jsonb;
  v_manifest jsonb;
  v_changed jsonb;
  v_missing jsonb;
  v_wrong_start jsonb;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_tables
     WHERE schemaname='gm_adventure' AND tablename='package_registry'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_tables
     WHERE schemaname='gm_adventure' AND tablename='campaign_manifests'
  ) THEN
    RAISE EXCEPTION 'PACKAGE_REGISTRY_TABLES_MISSING';
  END IF;

  IF NOT (
    SELECT c.relrowsecurity
      FROM pg_catalog.pg_class c
      JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
     WHERE n.nspname='gm_adventure' AND c.relname='package_registry'
  ) OR NOT (
    SELECT c.relrowsecurity
      FROM pg_catalog.pg_class c
      JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
     WHERE n.nspname='gm_adventure' AND c.relname='campaign_manifests'
  ) THEN
    RAISE EXCEPTION 'PACKAGE_REGISTRY_RLS_NOT_ENABLED';
  END IF;

  IF pg_catalog.has_table_privilege('anon','gm_adventure.package_registry','SELECT')
     OR pg_catalog.has_table_privilege('authenticated','gm_adventure.package_registry','SELECT')
     OR pg_catalog.has_table_privilege('service_role','gm_adventure.package_registry','SELECT')
     OR pg_catalog.has_table_privilege('anon','gm_adventure.campaign_manifests','SELECT')
     OR pg_catalog.has_table_privilege('authenticated','gm_adventure.campaign_manifests','SELECT')
     OR pg_catalog.has_table_privilege('service_role','gm_adventure.campaign_manifests','SELECT') THEN
    RAISE EXCEPTION 'PACKAGE_REGISTRY_DIRECT_TABLE_GRANTS_PRESENT';
  END IF;

  IF pg_catalog.has_function_privilege('anon',
       'public.gm_adventure_register_package_metadata_v1(text,text,text,text,integer,text)','EXECUTE')
     OR pg_catalog.has_function_privilege('authenticated',
       'public.gm_adventure_register_package_metadata_v1(text,text,text,text,integer,text)','EXECUTE')
     OR NOT pg_catalog.has_function_privilege('service_role',
       'public.gm_adventure_register_package_metadata_v1(text,text,text,text,integer,text)','EXECUTE')
     OR pg_catalog.has_function_privilege('anon',
       'public.gm_adventure_register_campaign_manifest_v1(jsonb)','EXECUTE')
     OR pg_catalog.has_function_privilege('authenticated',
       'public.gm_adventure_register_campaign_manifest_v1(jsonb)','EXECUTE')
     OR NOT pg_catalog.has_function_privilege('service_role',
       'public.gm_adventure_register_campaign_manifest_v1(jsonb)','EXECUTE') THEN
    RAISE EXCEPTION 'PACKAGE_REGISTRY_RPC_GRANTS_INVALID';
  END IF;

  v_result := public.gm_adventure_register_package_metadata_v1(
    'world','registry-world','1.0.0',pg_catalog.repeat('a',64),120,
    'packages/world/registry-world/1.0.0.json'
  );
  IF v_result->>'status' IS DISTINCT FROM 'registered_or_existing' THEN
    RAISE EXCEPTION 'WORLD_PACKAGE_METADATA_REGISTER_FAILED: %',v_result;
  END IF;

  v_result := public.gm_adventure_register_package_metadata_v1(
    'adventure','registry-adventure','1.0.0',pg_catalog.repeat('b',64),140,
    'packages/adventure/registry-adventure/1.0.0.json'
  );
  IF v_result->>'status' IS DISTINCT FROM 'registered_or_existing' THEN
    RAISE EXCEPTION 'ADVENTURE_PACKAGE_METADATA_REGISTER_FAILED: %',v_result;
  END IF;

  v_result := public.gm_adventure_register_package_metadata_v1(
    'reference','registry-reference','1.0.0',pg_catalog.repeat('c',64),160,
    'packages/reference/registry-reference/1.0.0.json'
  );
  IF v_result->>'status' IS DISTINCT FROM 'registered_or_existing' THEN
    RAISE EXCEPTION 'REFERENCE_PACKAGE_METADATA_REGISTER_FAILED: %',v_result;
  END IF;

  -- Exact retries are idempotent.
  v_result := public.gm_adventure_register_package_metadata_v1(
    'adventure','registry-adventure','1.0.0',pg_catalog.repeat('b',64),140,
    'packages/adventure/registry-adventure/1.0.0.json'
  );
  IF v_result->>'status' IS DISTINCT FROM 'registered_or_existing' THEN
    RAISE EXCEPTION 'PACKAGE_METADATA_IDEMPOTENT_RETRY_FAILED: %',v_result;
  END IF;

  -- A different digest/size for an existing identity must never replace it.
  v_result := public.gm_adventure_register_package_metadata_v1(
    'adventure','registry-adventure','1.0.0',pg_catalog.repeat('d',64),141,
    'packages/adventure/registry-adventure/1.0.0.json'
  );
  IF v_result->>'status' IS DISTINCT FROM 'conflict' THEN
    RAISE EXCEPTION 'PACKAGE_METADATA_REPLACEMENT_NOT_BLOCKED: %',v_result;
  END IF;

  -- Object paths are derived, not caller-selectable.
  v_result := public.gm_adventure_register_package_metadata_v1(
    'reference','traversal-attempt','1.0.0',pg_catalog.repeat('e',64),90,
    'packages/reference/../../private/secret.json'
  );
  IF v_result->>'error_code' IS DISTINCT FROM 'ADVENTURE_PACKAGE_OBJECT_PATH_INVALID' THEN
    RAISE EXCEPTION 'PACKAGE_OBJECT_PATH_TRAVERSAL_NOT_BLOCKED: %',v_result;
  END IF;

  -- URL-encoded SemVer build metadata has one canonical immutable object path.
  v_result := public.gm_adventure_register_package_metadata_v1(
    'reference','build-package','1.0.0+build.7',pg_catalog.repeat('f',64),90,
    'packages/reference/build-package/1.0.0%2Bbuild.7.json'
  );
  IF v_result->>'status' IS DISTINCT FROM 'registered_or_existing' THEN
    RAISE EXCEPTION 'PACKAGE_BUILD_VERSION_PATH_FAILED: %',v_result;
  END IF;

  v_result := public.gm_adventure_get_package_metadata_v1(
    'reference','registry-reference','1.0.0'
  );
  IF v_result->>'status' IS DISTINCT FROM 'found'
     OR v_result#>>'{package,content_sha256}' IS DISTINCT FROM pg_catalog.repeat('c',64)
     OR v_result#>>'{package,bucket_id}' IS DISTINCT FROM 'gm-adventure-private' THEN
    RAISE EXCEPTION 'PACKAGE_METADATA_LOOKUP_FAILED: %',v_result;
  END IF;

  v_manifest := pg_catalog.jsonb_build_object(
    'protocol','GM_ADVENTURE_CAMPAIGN_MANIFEST_V1',
    'schema_version',1,
    'campaign_id','registry-campaign',
    'campaign_version','1.0.0',
    'title','Registry Test Campaign',
    'world',pg_catalog.jsonb_build_object(
      'package_id','registry-world',
      'package_version','1.0.0',
      'content_sha256',pg_catalog.repeat('a',64)
    ),
    'adventure_modules',pg_catalog.jsonb_build_array(
      pg_catalog.jsonb_build_object(
        'package_id','registry-adventure',
        'package_version','1.0.0',
        'content_sha256',pg_catalog.repeat('b',64)
      )
    ),
    'reference_packs',pg_catalog.jsonb_build_array(
      pg_catalog.jsonb_build_object(
        'package_id','registry-reference',
        'package_version','1.0.0',
        'content_sha256',pg_catalog.repeat('c',64)
      )
    ),
    'start_adventure_id','registry-adventure'
  );

  v_result := public.gm_adventure_register_campaign_manifest_v1(v_manifest);
  IF v_result->>'status' IS DISTINCT FROM 'registered_or_existing' THEN
    RAISE EXCEPTION 'CAMPAIGN_MANIFEST_REGISTER_FAILED: %',v_result;
  END IF;

  v_result := public.gm_adventure_register_campaign_manifest_v1(v_manifest);
  IF v_result->>'status' IS DISTINCT FROM 'registered_or_existing' THEN
    RAISE EXCEPTION 'CAMPAIGN_MANIFEST_IDEMPOTENT_RETRY_FAILED: %',v_result;
  END IF;

  v_changed := v_manifest || pg_catalog.jsonb_build_object('title','Changed Campaign');
  v_result := public.gm_adventure_register_campaign_manifest_v1(v_changed);
  IF v_result->>'status' IS DISTINCT FROM 'conflict' THEN
    RAISE EXCEPTION 'CAMPAIGN_MANIFEST_REPLACEMENT_NOT_BLOCKED: %',v_result;
  END IF;

  v_missing := pg_catalog.jsonb_set(
    v_manifest,
    '{adventure_modules,0,package_id}',
    '"not-registered"',
    false
  );
  v_result := public.gm_adventure_register_campaign_manifest_v1(v_missing);
  IF v_result->>'error_code' IS DISTINCT FROM 'ADVENTURE_CAMPAIGN_ADVENTURE_PIN_NOT_REGISTERED' THEN
    RAISE EXCEPTION 'MISSING_CAMPAIGN_DEPENDENCY_NOT_BLOCKED: %',v_result;
  END IF;

  v_wrong_start := v_manifest || pg_catalog.jsonb_build_object('start_adventure_id','not-registered');
  v_result := public.gm_adventure_register_campaign_manifest_v1(v_wrong_start);
  IF v_result->>'error_code' IS DISTINCT FROM 'ADVENTURE_CAMPAIGN_START_ADVENTURE_NOT_PINNED' THEN
    RAISE EXCEPTION 'UNPINNED_CAMPAIGN_START_NOT_BLOCKED: %',v_result;
  END IF;

  v_result := public.gm_adventure_get_campaign_manifest_v1('registry-campaign','1.0.0');
  IF v_result->>'status' IS DISTINCT FROM 'found'
     OR v_result->'manifest' IS DISTINCT FROM v_manifest THEN
    RAISE EXCEPTION 'CAMPAIGN_MANIFEST_LOOKUP_FAILED: %',v_result;
  END IF;

  -- Append-only guards must reject row mutation.
  BEGIN
    UPDATE gm_adventure.package_registry
       SET byte_length=byte_length+1
     WHERE package_kind='adventure' AND package_id='registry-adventure' AND package_version='1.0.0';
    RAISE EXCEPTION 'TEST_EXPECTED_PACKAGE_REGISTRY_IMMUTABILITY';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='TEST_EXPECTED_PACKAGE_REGISTRY_IMMUTABILITY' THEN RAISE; END IF;
    IF SQLERRM<>'GM_ADVENTURE_PACKAGE_REGISTRY_IMMUTABLE' THEN RAISE; END IF;
  END;

  BEGIN
    UPDATE gm_adventure.campaign_manifests
       SET manifest_payload=v_changed
     WHERE campaign_id='registry-campaign' AND campaign_version='1.0.0';
    RAISE EXCEPTION 'TEST_EXPECTED_CAMPAIGN_MANIFEST_IMMUTABILITY';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='TEST_EXPECTED_CAMPAIGN_MANIFEST_IMMUTABILITY' THEN RAISE; END IF;
    IF SQLERRM<>'GM_ADVENTURE_PACKAGE_REGISTRY_IMMUTABLE' THEN RAISE; END IF;
  END;

  RAISE NOTICE 'PACKAGE_REGISTRY_ACCEPTANCE_OK';
END;
$test$;

ROLLBACK;
