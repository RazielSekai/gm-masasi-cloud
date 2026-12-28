-- Acceptance for atomic room-to-campaign assignment V1.
-- Runs after transition V1 and package registry V1 migrations in disposable PostgreSQL 17.
BEGIN;
SET LOCAL request.jwt.claim.role = 'service_role';

DO $test$
DECLARE
  v_room_id uuid;
  v_preinitialized_room_id uuid;
  v_result jsonb;
  v_manifest jsonb;
  v_assignment jsonb;
  v_cursor jsonb;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_tables
     WHERE schemaname='gm_adventure' AND tablename='room_campaign_assignments'
  ) THEN
    RAISE EXCEPTION 'ROOM_CAMPAIGN_ASSIGNMENT_TABLE_MISSING';
  END IF;

  IF NOT (
    SELECT c.relrowsecurity
      FROM pg_catalog.pg_class c
      JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
     WHERE n.nspname='gm_adventure' AND c.relname='room_campaign_assignments'
  ) THEN
    RAISE EXCEPTION 'ROOM_CAMPAIGN_ASSIGNMENT_RLS_NOT_ENABLED';
  END IF;

  IF pg_catalog.has_table_privilege('anon','gm_adventure.room_campaign_assignments','SELECT')
     OR pg_catalog.has_table_privilege('authenticated','gm_adventure.room_campaign_assignments','SELECT')
     OR pg_catalog.has_table_privilege('service_role','gm_adventure.room_campaign_assignments','SELECT')
     OR pg_catalog.has_function_privilege('anon',
       'public.gm_adventure_assign_campaign_v1(uuid,text,text,text,text,text)','EXECUTE')
     OR pg_catalog.has_function_privilege('authenticated',
       'public.gm_adventure_assign_campaign_v1(uuid,text,text,text,text,text)','EXECUTE')
     OR NOT pg_catalog.has_function_privilege('service_role',
       'public.gm_adventure_assign_campaign_v1(uuid,text,text,text,text,text)','EXECUTE')
     OR pg_catalog.has_function_privilege('anon',
       'public.gm_adventure_list_campaigns_v1()','EXECUTE')
     OR pg_catalog.has_function_privilege('authenticated',
       'public.gm_adventure_list_campaigns_v1()','EXECUTE')
     OR NOT pg_catalog.has_function_privilege('service_role',
       'public.gm_adventure_list_campaigns_v1()','EXECUTE') THEN
    RAISE EXCEPTION 'ROOM_CAMPAIGN_ASSIGNMENT_GRANTS_INVALID';
  END IF;

  v_result := public.gm_adventure_register_package_metadata_v1(
    'world','assignment-world','1.0.0',pg_catalog.repeat('a',64),120,
    'packages/world/assignment-world/1.0.0.json'
  );
  IF v_result->>'status' IS DISTINCT FROM 'registered_or_existing' THEN
    RAISE EXCEPTION 'ASSIGNMENT_WORLD_REGISTRATION_FAILED: %',v_result;
  END IF;
  v_result := public.gm_adventure_register_package_metadata_v1(
    'adventure','assignment-adventure','1.0.0',pg_catalog.repeat('b',64),140,
    'packages/adventure/assignment-adventure/1.0.0.json'
  );
  IF v_result->>'status' IS DISTINCT FROM 'registered_or_existing' THEN
    RAISE EXCEPTION 'ASSIGNMENT_ADVENTURE_REGISTRATION_FAILED: %',v_result;
  END IF;

  v_manifest := pg_catalog.jsonb_build_object(
    'protocol','GM_ADVENTURE_CAMPAIGN_MANIFEST_V1',
    'schema_version',1,
    'campaign_id','assignment-campaign',
    'campaign_version','1.0.0',
    'title','Assignment Test Campaign',
    'world',pg_catalog.jsonb_build_object(
      'package_id','assignment-world',
      'package_version','1.0.0',
      'content_sha256',pg_catalog.repeat('a',64)
    ),
    'adventure_modules',pg_catalog.jsonb_build_array(
      pg_catalog.jsonb_build_object(
        'package_id','assignment-adventure',
        'package_version','1.0.0',
        'content_sha256',pg_catalog.repeat('b',64)
      )
    ),
    'reference_packs','[]'::jsonb,
    'start_adventure_id','assignment-adventure'
  );
  v_result := public.gm_adventure_register_campaign_manifest_v1(v_manifest);
  IF v_result->>'status' IS DISTINCT FROM 'registered_or_existing' THEN
    RAISE EXCEPTION 'ASSIGNMENT_MANIFEST_REGISTRATION_FAILED: %',v_result;
  END IF;

  v_result := public.gm_adventure_list_campaigns_v1();
  IF v_result->>'status' IS DISTINCT FROM 'found'
     OR pg_catalog.jsonb_array_length(v_result->'campaigns')<>1
     OR v_result#>>'{campaigns,0,campaign_id}' IS DISTINCT FROM 'assignment-campaign'
     OR v_result#>>'{campaigns,0,campaign_version}' IS DISTINCT FROM '1.0.0'
     OR v_result#>>'{campaigns,0,title}' IS DISTINCT FROM 'Assignment Test Campaign'
     OR v_result#>>'{campaigns,0,start_adventure_id}' IS DISTINCT FROM 'assignment-adventure'
     OR v_result#>>'{campaigns,0,world_package_id}' IS DISTINCT FROM 'assignment-world'
     OR v_result#>>'{campaigns,0,world_package_version}' IS DISTINCT FROM '1.0.0'
     OR coalesce(v_result#>>'{campaigns,0,registered_at}','') !~ '^20[0-9]{2}-[0-9]{2}-[0-9]{2}T'
     OR (v_result->'campaigns'->0) ? 'manifest' THEN
    RAISE EXCEPTION 'CAMPAIGN_DIRECTORY_LOOKUP_FAILED: %',v_result;
  END IF;

  INSERT INTO public.dnd_rooms(room_code,gm_key,room_name)
  VALUES('ASG001','gm-assignment-secret-00000001','Assignment Test Room')
  RETURNING id INTO v_room_id;

  v_result := public.gm_adventure_assign_campaign_v1(
    v_room_id,'assignment-campaign','1.0.0',
    'assignment-adventure','1.0.0','node:opening'
  );
  IF v_result->>'status' IS DISTINCT FROM 'assigned'
     OR v_result->>'active_node_id' IS DISTINCT FROM 'node:opening'
     OR v_result->>'cursor_revision' IS DISTINCT FROM '0' THEN
    RAISE EXCEPTION 'ROOM_CAMPAIGN_ASSIGNMENT_FAILED: %',v_result;
  END IF;

  SELECT pg_catalog.to_jsonb(a) INTO v_assignment
    FROM gm_adventure.room_campaign_assignments a WHERE a.room_id=v_room_id;
  SELECT pg_catalog.to_jsonb(c) INTO v_cursor
    FROM gm_adventure.cursors c WHERE c.room_id=v_room_id;
  IF v_assignment->>'campaign_id' IS DISTINCT FROM 'assignment-campaign'
     OR v_assignment->>'adventure_package_id' IS DISTINCT FROM 'assignment-adventure'
     OR v_assignment->>'start_node_id' IS DISTINCT FROM 'node:opening'
     OR v_cursor->>'package_id' IS DISTINCT FROM 'assignment-adventure'
     OR v_cursor->>'active_node_id' IS DISTINCT FROM 'node:opening'
     OR v_cursor->>'revision' IS DISTINCT FROM '0' THEN
    RAISE EXCEPTION 'ROOM_ASSIGNMENT_CURSOR_ATOMIC_STATE_INVALID';
  END IF;

  v_result := public.gm_adventure_get_room_assignment_v1(v_room_id);
  IF v_result->>'status' IS DISTINCT FROM 'found'
     OR v_result#>>'{assignment,campaign_id}' IS DISTINCT FROM 'assignment-campaign'
     OR v_result#>>'{assignment,start_node_id}' IS DISTINCT FROM 'node:opening' THEN
    RAISE EXCEPTION 'ROOM_CAMPAIGN_ASSIGNMENT_LOOKUP_FAILED: %',v_result;
  END IF;

  v_result := public.gm_adventure_assign_campaign_v1(
    v_room_id,'assignment-campaign','1.0.0',
    'assignment-adventure','1.0.0','node:opening'
  );
  IF v_result->>'status' IS DISTINCT FROM 'already_assigned' THEN
    RAISE EXCEPTION 'ROOM_CAMPAIGN_ASSIGNMENT_IDEMPOTENT_RETRY_FAILED: %',v_result;
  END IF;

  v_result := public.gm_adventure_assign_campaign_v1(
    v_room_id,'assignment-campaign','1.0.0',
    'assignment-adventure','1.0.0','node:other'
  );
  IF v_result->>'status' IS DISTINCT FROM 'conflict'
     OR v_result->>'error_code' IS DISTINCT FROM 'ADVENTURE_ROOM_ALREADY_ASSIGNED' THEN
    RAISE EXCEPTION 'ROOM_CAMPAIGN_REASSIGNMENT_NOT_BLOCKED: %',v_result;
  END IF;

  v_result := public.gm_adventure_assign_campaign_v1(
    v_room_id,'missing-campaign','1.0.0',
    'assignment-adventure','1.0.0','node:opening'
  );
  IF v_result->>'status' IS DISTINCT FROM 'conflict' THEN
    RAISE EXCEPTION 'ROOM_CAMPAIGN_ALREADY_ASSIGNED_MUST_REMAIN_IMMUTABLE: %',v_result;
  END IF;

  INSERT INTO public.dnd_rooms(room_code,gm_key,room_name)
  VALUES('ASG002','gm-assignment-secret-00000002','Preinitialized Cursor Room')
  RETURNING id INTO v_preinitialized_room_id;
  INSERT INTO gm_adventure.cursors(room_id,package_id,package_version,active_node_id,revision)
  VALUES(v_preinitialized_room_id,'assignment-adventure','1.0.0','node:opening',0);

  v_result := public.gm_adventure_assign_campaign_v1(
    v_preinitialized_room_id,'assignment-campaign','1.0.0',
    'assignment-adventure','1.0.0','node:opening'
  );
  IF v_result->>'status' IS DISTINCT FROM 'conflict'
     OR v_result->>'error_code' IS DISTINCT FROM 'ADVENTURE_CURSOR_ALREADY_INITIALIZED' THEN
    RAISE EXCEPTION 'PREINITIALIZED_CURSOR_ASSIGNMENT_NOT_BLOCKED: %',v_result;
  END IF;

  BEGIN
    UPDATE gm_adventure.room_campaign_assignments
       SET campaign_version='2.0.0'
     WHERE room_id=v_room_id;
    RAISE EXCEPTION 'TEST_EXPECTED_ASSIGNMENT_IMMUTABILITY';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='TEST_EXPECTED_ASSIGNMENT_IMMUTABILITY' THEN RAISE; END IF;
    IF SQLERRM<>'GM_ADVENTURE_ROOM_CAMPAIGN_ASSIGNMENT_IMMUTABLE' THEN RAISE; END IF;
  END;

  v_result := public.gm_adventure_assign_campaign_v1(
    gen_random_uuid(),'assignment-campaign','1.0.0',
    'assignment-adventure','1.0.0','node:opening'
  );
  IF v_result->>'status' IS DISTINCT FROM 'not_found' THEN
    RAISE EXCEPTION 'MISSING_ROOM_ASSIGNMENT_NOT_REJECTED: %',v_result;
  END IF;

  RAISE NOTICE 'ROOM_CAMPAIGN_ASSIGNMENT_ACCEPTANCE_OK';
END;
$test$;

ROLLBACK;
