-- Gemini Orchestrator scene-access wrappers: identity, GM-key, manifest and save checks.
-- Run after the S-02 scene asset manifest acceptance fixture.
DO $scene_gm_runtime_access$
DECLARE
  v_manifest jsonb;
  v_read jsonb;
  v_scene jsonb;
  v_saved jsonb;
  v_revision bigint;
  v_caught boolean;
BEGIN
  IF to_regprocedure('gm_s02.scene_gm_room_v1(text,text)') IS NULL
     OR to_regprocedure('public.s02_scene_gm_manifest_read_v1(text,text)') IS NULL
     OR to_regprocedure('public.s02_scene_gm_read_v1(text,text)') IS NULL
     OR to_regprocedure('public.s02_scene_gm_save_v1(text,text,uuid,bigint,jsonb)') IS NULL THEN
    RAISE EXCEPTION 'S02_SCENE_GM_RUNTIME_RPC_SURFACE_MISSING';
  END IF;

  IF has_function_privilege('anon','gm_s02.scene_gm_room_v1(text,text)','EXECUTE')
     OR has_function_privilege('authenticated','gm_s02.scene_gm_room_v1(text,text)','EXECUTE')
     OR has_function_privilege('anon','public.s02_scene_gm_manifest_read_v1(text,text)','EXECUTE')
     OR has_function_privilege('anon','public.s02_scene_gm_read_v1(text,text)','EXECUTE')
     OR has_function_privilege('anon','public.s02_scene_gm_save_v1(text,text,uuid,bigint,jsonb)','EXECUTE')
     OR NOT has_function_privilege('authenticated','public.s02_scene_gm_manifest_read_v1(text,text)','EXECUTE')
     OR NOT has_function_privilege('authenticated','public.s02_scene_gm_read_v1(text,text)','EXECUTE')
     OR NOT has_function_privilege('authenticated','public.s02_scene_gm_save_v1(text,text,uuid,bigint,jsonb)','EXECUTE') THEN
    RAISE EXCEPTION 'S02_SCENE_GM_RUNTIME_PRIVILEGE_BOUNDARY_INVALID';
  END IF;

  -- Existing bound room owner (the app's creator is a bound player with GM key).
  PERFORM set_config('request.jwt.claim.sub','71000000-0000-4000-8000-000000000001',true);
  PERFORM set_config(
    'request.jwt.claims',
    '{"role":"authenticated","sub":"71000000-0000-4000-8000-000000000001"}',
    true
  );

  v_manifest := public.s02_scene_gm_manifest_read_v1('GME2E16','fixture-gm-16');
  IF v_manifest->>'status' IS DISTINCT FROM 'ok'
     OR v_manifest->>'manifestVersion' IS DISTINCT FROM '1'
     OR jsonb_array_length(v_manifest->'assets') <> 2 THEN
    RAISE EXCEPTION 'S02_SCENE_GM_RUNTIME_MANIFEST_READ_FAILED: %',v_manifest;
  END IF;

  v_read := public.s02_scene_gm_read_v1('GME2E16','fixture-gm-16');
  IF v_read->>'status' IS DISTINCT FROM 'ok'
     OR v_read->'scene'->>'type' IS DISTINCT FROM 'han' THEN
    RAISE EXCEPTION 'S02_SCENE_GM_RUNTIME_READ_FAILED: %',v_read;
  END IF;

  v_scene := v_read->'scene';
  v_revision := (v_read->>'revision')::bigint;
  v_saved := public.s02_scene_gm_save_v1(
    'GME2E16','fixture-gm-16',gen_random_uuid(),v_revision,v_scene
  );
  IF v_saved->>'status' IS DISTINCT FROM 'saved'
     OR (v_saved->>'revision')::bigint <> v_revision + 1 THEN
    RAISE EXCEPTION 'S02_SCENE_GM_RUNTIME_SAVE_FAILED: %',v_saved;
  END IF;

  -- The existing optimistic-revision and idempotency contract remains active.
  v_saved := public.s02_scene_gm_save_v1(
    'GME2E16','fixture-gm-16',gen_random_uuid(),v_revision,v_scene
  );
  IF v_saved->>'status' IS DISTINCT FROM 'conflict'
     OR (v_saved->>'current_revision')::bigint <> v_revision + 1 THEN
    RAISE EXCEPTION 'S02_SCENE_GM_RUNTIME_STALE_REVISION_NOT_REJECTED: %',v_saved;
  END IF;

  v_caught := false;
  BEGIN
    PERFORM public.s02_scene_gm_read_v1('GME2E16','wrong-gm-key');
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM = 'S02_SCENE_GM_PERMISSION_REQUIRED';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN
    RAISE EXCEPTION 'S02_SCENE_GM_RUNTIME_WRONG_KEY_ACCEPTED';
  END IF;

  -- A correct GM key is insufficient without a bound room membership.
  PERFORM set_config('request.jwt.claim.sub','71000000-0000-4000-8000-000000000099',true);
  PERFORM set_config(
    'request.jwt.claims',
    '{"role":"authenticated","sub":"71000000-0000-4000-8000-000000000099"}',
    true
  );
  v_caught := false;
  BEGIN
    PERFORM public.s02_scene_gm_manifest_read_v1('GME2E16','fixture-gm-16');
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM = 'Üyelik doğrulanamadı';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN
    RAISE EXCEPTION 'S02_SCENE_GM_RUNTIME_NON_MEMBER_ACCEPTED';
  END IF;

  PERFORM set_config('request.jwt.claims','{"role":"anon"}',true);
  v_caught := false;
  BEGIN
    PERFORM public.s02_scene_gm_read_v1('GME2E16','fixture-gm-16');
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM = 'S02_SCENE_AUTHENTICATED_USER_REQUIRED';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN
    RAISE EXCEPTION 'S02_SCENE_GM_RUNTIME_ANON_ACCEPTED';
  END IF;

  RAISE NOTICE 'S-02 GM scene runtime wrappers passed membership, GM key, role, manifest, read, save and revision checks.';
END;
$scene_gm_runtime_access$;
