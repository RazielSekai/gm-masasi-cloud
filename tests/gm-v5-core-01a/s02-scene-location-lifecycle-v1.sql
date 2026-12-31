-- Authenticated GM and attested player-runtime automatic scene location lifecycle.
-- Run after the scene asset manifest and GM runtime access acceptance fixtures.
DO $scene_location_lifecycle$
DECLARE
  v_room_id uuid;
  v_member_id uuid;
  v_user_id uuid;
  v_context jsonb;
  v_read jsonb;
  v_manifest jsonb;
  v_scene jsonb;
  v_result jsonb;
  v_revision bigint;
  v_restore_expected_revision bigint;
  v_inn_request uuid := gen_random_uuid();
  v_same_request uuid := gen_random_uuid();
  v_market_request uuid := gen_random_uuid();
  v_restore_request uuid := gen_random_uuid();
  v_smith_request uuid := gen_random_uuid();
  v_caught boolean := false;
BEGIN
  IF to_regclass('gm_scene.room_scene_snapshots') IS NULL
     OR to_regclass('gm_scene.room_scene_active_locations') IS NULL
     OR to_regclass('gm_scene.scene_location_transition_receipts') IS NULL
     OR to_regprocedure('public.s02_scene_gm_location_context_read_v1(text,text)') IS NULL
     OR to_regprocedure('public.s02_scene_gm_transition_v1(text,text,uuid,bigint,text,text,jsonb)') IS NULL
     OR to_regprocedure('public.s02_scene_runtime_location_context_read_v1(uuid,uuid,uuid,text)') IS NULL
     OR to_regprocedure('public.s02_scene_runtime_manifest_read_v1(uuid,uuid,uuid,text)') IS NULL
     OR to_regprocedure('public.s02_scene_runtime_transition_v1(uuid,uuid,uuid,text,uuid,bigint,text,text,jsonb)') IS NULL THEN
    RAISE EXCEPTION 'S02_SCENE_LOCATION_LIFECYCLE_RPC_SURFACE_MISSING';
  END IF;

  IF has_table_privilege('anon','gm_scene.room_scene_snapshots','SELECT')
     OR has_table_privilege('authenticated','gm_scene.room_scene_snapshots','SELECT')
     OR has_table_privilege('service_role','gm_scene.room_scene_snapshots','SELECT')
     OR has_table_privilege('anon','gm_scene.room_scene_active_locations','SELECT')
     OR has_table_privilege('authenticated','gm_scene.room_scene_active_locations','SELECT')
     OR has_table_privilege('service_role','gm_scene.room_scene_active_locations','SELECT')
     OR has_table_privilege('anon','gm_scene.scene_location_transition_receipts','SELECT')
     OR has_table_privilege('authenticated','gm_scene.scene_location_transition_receipts','SELECT')
     OR has_table_privilege('service_role','gm_scene.scene_location_transition_receipts','SELECT') THEN
    RAISE EXCEPTION 'S02_SCENE_LOCATION_INTERNAL_TABLE_ACCESS_EXPOSED';
  END IF;

  IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid='gm_scene.room_scene_snapshots'::regclass)
     OR NOT (SELECT relrowsecurity FROM pg_class WHERE oid='gm_scene.room_scene_active_locations'::regclass)
     OR NOT (SELECT relrowsecurity FROM pg_class WHERE oid='gm_scene.scene_location_transition_receipts'::regclass) THEN
    RAISE EXCEPTION 'S02_SCENE_LOCATION_RLS_NOT_ENABLED';
  END IF;

  IF has_function_privilege('anon','public.s02_scene_gm_location_context_read_v1(text,text)','EXECUTE')
     OR has_function_privilege('anon','public.s02_scene_gm_transition_v1(text,text,uuid,bigint,text,text,jsonb)','EXECUTE')
     OR NOT has_function_privilege('authenticated','public.s02_scene_gm_location_context_read_v1(text,text)','EXECUTE')
     OR NOT has_function_privilege('authenticated','public.s02_scene_gm_transition_v1(text,text,uuid,bigint,text,text,jsonb)','EXECUTE')
     OR has_function_privilege('authenticated','public.s02_scene_runtime_location_context_read_v1(uuid,uuid,uuid,text)','EXECUTE')
     OR has_function_privilege('authenticated','public.s02_scene_runtime_transition_v1(uuid,uuid,uuid,text,uuid,bigint,text,text,jsonb)','EXECUTE')
     OR NOT has_function_privilege('service_role','public.s02_scene_runtime_location_context_read_v1(uuid,uuid,uuid,text)','EXECUTE')
     OR NOT has_function_privilege('service_role','public.s02_scene_runtime_manifest_read_v1(uuid,uuid,uuid,text)','EXECUTE')
     OR NOT has_function_privilege('service_role','public.s02_scene_runtime_transition_v1(uuid,uuid,uuid,text,uuid,bigint,text,text,jsonb)','EXECUTE')
     OR has_function_privilege('anon','public.s02_scene_runtime_transition_v1(uuid,uuid,uuid,text,uuid,bigint,text,text,jsonb)','EXECUTE')
     OR has_function_privilege('service_role','gm_s02.scene_runtime_room_v1(uuid,uuid,uuid,text)','EXECUTE') THEN
    RAISE EXCEPTION 'S02_SCENE_LOCATION_RPC_PRIVILEGE_BOUNDARY_INVALID';
  END IF;

  SELECT room.id,binding.member_id,binding.user_id
    INTO v_room_id,v_member_id,v_user_id
    FROM public.dnd_rooms AS room
    JOIN gm_s02.bindings AS binding ON binding.room_id=room.id
    JOIN public.dnd_players AS player
      ON player.id=binding.member_id AND player.room_id=binding.room_id
   WHERE room.room_code='GME2E16'
     AND room.gm_key='fixture-gm-16'
     AND binding.user_id='71000000-0000-4000-8000-000000000001'
     AND player.role='player'
   LIMIT 1;
  IF v_room_id IS NULL OR v_member_id IS NULL OR v_user_id IS NULL THEN
    RAISE EXCEPTION 'S02_SCENE_LOCATION_TEST_ROOM_MEMBER_MISSING';
  END IF;

  -- Obtain the current canonical fixture scene as the bound authenticated member.
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub',v_user_id::text,true);
  PERFORM set_config('request.jwt.claims',jsonb_build_object('role','authenticated','sub',v_user_id)::text,true);
  v_read := public.s02_scene_gm_read_v1('GME2E16','fixture-gm-16');
  IF v_read->>'status'<>'ok' OR jsonb_typeof(v_read->'scene')<>'object' THEN
    RAISE EXCEPTION 'S02_SCENE_LOCATION_FIXTURE_READ_FAILED: %',v_read;
  END IF;
  v_scene := v_read->'scene';

  v_context := public.s02_scene_gm_location_context_read_v1('GME2E16','fixture-gm-16');
  IF v_context->>'status'<>'ok'
     OR jsonb_typeof(v_context->'active_location') IS DISTINCT FROM 'null'
     OR jsonb_array_length(v_context->'saved_locations')<>0 THEN
    RAISE EXCEPTION 'S02_SCENE_LOCATION_INITIAL_CONTEXT_INVALID: %',v_context;
  END IF;

  -- The normal authenticated GM path can create the first named location.
  v_revision := (v_context->>'revision')::bigint;
  v_result := public.s02_scene_gm_transition_v1(
    'GME2E16','fixture-gm-16',v_inn_request,v_revision,
    'inn-main-hall','Yalnız Kurt Hanı — Ana Salon',v_scene
  );
  IF v_result->>'status'<>'saved'
     OR v_result->>'location_action'<>'created'
     OR v_result->>'location_key'<>'inn-main-hall' THEN
    RAISE EXCEPTION 'S02_SCENE_GM_LOCATION_CREATE_FAILED: %',v_result;
  END IF;

  -- Switch to the signed runtime role. The wrappers must re-check the exact
  -- signed user/member/room binding before projecting authenticated identity.
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  PERFORM set_config('request.jwt.claim.sub','',true);
  PERFORM set_config('request.jwt.claims','{"role":"service_role"}',true);

  v_context := public.s02_scene_runtime_location_context_read_v1(
    v_room_id,v_member_id,v_user_id,'fixture-gm-16'
  );
  IF v_context->>'status'<>'ok' OR (v_context->>'revision')::bigint<=0 THEN
    RAISE EXCEPTION 'S02_SCENE_RUNTIME_LOCATION_CONTEXT_FAILED: %',v_context;
  END IF;

  v_manifest := public.s02_scene_runtime_manifest_read_v1(
    v_room_id,v_member_id,v_user_id,'fixture-gm-16'
  );
  IF v_manifest->>'status'<>'ok' OR v_manifest->>'manifestVersion'<>'1' THEN
    RAISE EXCEPTION 'S02_SCENE_RUNTIME_LOCATION_MANIFEST_FAILED: %',v_manifest;
  END IF;

  v_context := public.s02_scene_runtime_location_context_read_v1(
    v_room_id,v_member_id,v_user_id,'fixture-gm-16'
  );
  IF v_context->'active_location'->>'location_key'<>'inn-main-hall' THEN
    RAISE EXCEPTION 'S02_SCENE_RUNTIME_ACTIVE_LOCATION_READ_FAILED: %',v_context;
  END IF;
  v_revision := (v_context->>'revision')::bigint;
  v_result := public.s02_scene_runtime_transition_v1(
    v_room_id,v_member_id,v_user_id,'fixture-gm-16',
    v_same_request,v_revision,'inn-main-hall','Yalnız Kurt Hanı — Ana Salon',NULL
  );
  IF v_result->>'status'<>'already_active'
     OR v_result->>'location_action'<>'unchanged'
     OR (v_result->>'revision')::bigint<>v_revision THEN
    RAISE EXCEPTION 'S02_SCENE_LOCATION_SAME_ROOM_NOT_IDEMPOTENT: %',v_result;
  END IF;

  -- Simulate an object mutation that already used this turn's operation id.
  -- The internal scene save must use its derived receipt identity.
  INSERT INTO gm_scene.scene_write_receipts(
    room_id,member_id,request_id,request_digest,result
  ) VALUES(
    v_room_id,v_member_id,v_market_request,repeat('b',64),
    jsonb_build_object('status','existing_object_write')
  );
  v_result := public.s02_scene_runtime_transition_v1(
    v_room_id,v_member_id,v_user_id,'fixture-gm-16',
    v_market_request,v_revision,'town-market','Kasaba Pazarı',v_scene
  );
  IF v_result->>'status'<>'saved'
     OR v_result->>'location_action'<>'created' THEN
    RAISE EXCEPTION 'S02_SCENE_LOCATION_SECOND_CREATE_FAILED: %',v_result;
  END IF;

  v_revision := (v_result->>'revision')::bigint;
  v_context := public.s02_scene_runtime_location_context_read_v1(
    v_room_id,v_member_id,v_user_id,'fixture-gm-16'
  );
  IF v_context->'active_location'->>'location_key'<>'town-market'
     OR NOT (v_context->'saved_locations' @> '[{"location_key":"inn-main-hall"}]'::jsonb)
     OR NOT (v_context->'saved_locations' @> '[{"location_key":"legacy-room-scene"}]'::jsonb) THEN
    RAISE EXCEPTION 'S02_SCENE_LOCATION_ARCHIVE_FAILED: %',v_context;
  END IF;

  -- Returning to a saved location restores the exact prior scene snapshot.
  v_restore_expected_revision := v_revision;
  v_result := public.s02_scene_runtime_transition_v1(
    v_room_id,v_member_id,v_user_id,'fixture-gm-16',
    v_restore_request,v_restore_expected_revision,'inn-main-hall','Yalnız Kurt Hanı — Ana Salon',NULL
  );
  IF v_result->>'status'<>'saved' OR v_result->>'location_action'<>'restored' THEN
    RAISE EXCEPTION 'S02_SCENE_LOCATION_RESTORE_FAILED: %',v_result;
  END IF;

  -- A request replay returns its original receipt and never changes the active room.
  v_revision := (v_result->>'revision')::bigint;
  v_context := public.s02_scene_runtime_location_context_read_v1(
    v_room_id,v_member_id,v_user_id,'fixture-gm-16'
  );
  v_result := public.s02_scene_runtime_transition_v1(
    v_room_id,v_member_id,v_user_id,'fixture-gm-16',
    v_smith_request,v_revision,'blacksmith-forge','Demirci Ocağı',v_scene
  );
  IF v_result->>'status'<>'saved' THEN
    RAISE EXCEPTION 'S02_SCENE_LOCATION_THIRD_CREATE_FAILED: %',v_result;
  END IF;

  v_result := public.s02_scene_runtime_transition_v1(
    v_room_id,v_member_id,v_user_id,'fixture-gm-16',
    v_restore_request,
    v_restore_expected_revision,
    'inn-main-hall','Yalnız Kurt Hanı — Ana Salon',NULL
  );
  IF v_result->>'idempotent_replay'<>'true' THEN
    RAISE EXCEPTION 'S02_SCENE_LOCATION_REPLAY_NOT_IDEMPOTENT: %',v_result;
  END IF;
  v_context := public.s02_scene_runtime_location_context_read_v1(
    v_room_id,v_member_id,v_user_id,'fixture-gm-16'
  );
  IF v_context->'active_location'->>'location_key'<>'blacksmith-forge' THEN
    RAISE EXCEPTION 'S02_SCENE_LOCATION_REPLAY_CHANGED_ACTIVE_ROOM: %',v_context;
  END IF;

  v_caught := false;
  BEGIN
    PERFORM public.s02_scene_runtime_location_context_read_v1(
      v_room_id,v_member_id,'71000000-0000-4000-8000-000000000099','fixture-gm-16'
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM='S02_SCENE_RUNTIME_MEMBER_BINDING_REJECTED';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_SCENE_RUNTIME_WRONG_MEMBER_ACCEPTED'; END IF;

  RAISE NOTICE 'S-02 location lifecycle passed create, archive, restore, replay, membership and privilege checks.';
END;
$scene_location_lifecycle$;
