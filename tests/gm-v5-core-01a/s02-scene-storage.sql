-- V5 Scene Engine persistence acceptance against the canonical V4 + S-02 fixture.
BEGIN;

DO $accept$
DECLARE
  v_room_id uuid := '10000000-0000-4000-8000-000000000001';
  v_player_one uuid := '20000000-0000-4000-8000-000000000001';
  v_player_two uuid := '20000000-0000-4000-8000-000000000002';
  v_user_one uuid := '73000000-0000-4000-8000-000000000001';
  v_user_two uuid := '73000000-0000-4000-8000-000000000002';
  v_unbound_user uuid := '73000000-0000-4000-8000-000000000003';
  v_request uuid := '74000000-0000-4000-8000-000000000001';
  v_scene jsonb := jsonb_build_object(
    'schemaVersion',1,
    'generatorVersion','1.0.0',
    'type','han',
    'seed','V5-SCENE-001',
    'width',40,
    'height',28,
    'settings',jsonb_build_object('grid',true,'labels',true,'vignette',true),
    'geometry',jsonb_build_object(
      'building',jsonb_build_object(),
      'hall',jsonb_build_object(),
      'kitchen',jsonb_build_object(),
      'store',jsonb_build_object(),
      'walls','[]'::jsonb,
      'doors','[]'::jsonb,
      'windows','[]'::jsonb,
      'bar',jsonb_build_object(),
      'stools','[]'::jsonb,
      'fireplace',jsonb_build_object(),
      'oven',jsonb_build_object(),
      'tables','[]'::jsonb,
      'rugs','[]'::jsonb,
      'stairs','[]'::jsonb,
      'barrels','[]'::jsonb
    ),
    'entities',jsonb_build_array(jsonb_build_object(
      'id','e-1','kind','pc','name','Raziel','x',5,'y',6
    )),
    'meta',jsonb_build_object('nextId',2)
  );
  v_initial jsonb;
  v_saved jsonb;
  v_replay jsonb;
  v_read jsonb;
  v_conflict jsonb;
  v_write_denied boolean := false;
  v_digest_conflict boolean := false;
BEGIN
  IF to_regprocedure('public.s02_scene_read_v1(text,text)') IS NULL
     OR to_regprocedure('public.s02_scene_save_v1(text,text,text,uuid,bigint,jsonb)') IS NULL THEN
    RAISE EXCEPTION 'S02_SCENE_STORAGE_RPCS_MISSING';
  END IF;

  INSERT INTO auth.users(id)
  VALUES(v_user_one),(v_user_two),(v_unbound_user)
  ON CONFLICT(id) DO NOTHING;

  INSERT INTO gm_s02.bindings(room_id,member_id,user_id)
  VALUES(v_room_id,v_player_one,v_user_one),(v_room_id,v_player_two,v_user_two)
  ON CONFLICT(member_id) DO UPDATE SET
    room_id=EXCLUDED.room_id,user_id=EXCLUDED.user_id;

  IF NOT has_function_privilege('authenticated','public.s02_scene_read_v1(text,text)','EXECUTE')
     OR NOT has_function_privilege('authenticated','public.s02_scene_save_v1(text,text,text,uuid,bigint,jsonb)','EXECUTE')
     OR has_function_privilege('anon','public.s02_scene_read_v1(text,text)','EXECUTE')
     OR has_function_privilege('anon','public.s02_scene_save_v1(text,text,text,uuid,bigint,jsonb)','EXECUTE')
     OR has_table_privilege('authenticated','gm_scene.room_scenes','SELECT')
     OR has_table_privilege('authenticated','gm_scene.room_scenes','INSERT')
     OR has_table_privilege('authenticated','gm_scene.scene_write_receipts','SELECT') THEN
    RAISE EXCEPTION 'S02_SCENE_STORAGE_ACL_INVALID';
  END IF;

  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub',v_user_one::text,true);

  v_initial:=public.s02_scene_read_v1('GME2E01','fixture-invite-key-not-a-secret');
  IF v_initial->>'status'<>'no_scene' OR (v_initial->>'revision')::integer<>0 THEN
    RAISE EXCEPTION 'S02_SCENE_EMPTY_ROOM_READ_INVALID: %',v_initial;
  END IF;

  v_saved:=public.s02_scene_save_v1(
    'GME2E01','fixture-invite-key-not-a-secret','fixture-gm-key-not-a-secret',
    v_request,0,v_scene
  );
  IF v_saved->>'status'<>'saved' OR (v_saved->>'revision')::integer<>1
     OR v_saved->>'idempotent_replay'<>'false' THEN
    RAISE EXCEPTION 'S02_SCENE_FIRST_SAVE_INVALID: %',v_saved;
  END IF;

  v_replay:=public.s02_scene_save_v1(
    'GME2E01','fixture-invite-key-not-a-secret','fixture-gm-key-not-a-secret',
    v_request,0,v_scene
  );
  IF v_replay->>'status'<>'saved' OR v_replay->>'idempotent_replay'<>'true'
     OR (v_replay->>'revision')::integer<>1 THEN
    RAISE EXCEPTION 'S02_SCENE_IDEMPOTENT_REPLAY_INVALID: %',v_replay;
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  v_read:=public.s02_scene_read_v1('GME2E01','fixture-invite-key-not-a-secret');
  IF v_read->>'status'<>'ok'
     OR (v_read->>'revision')::integer<>1
     OR v_read->'scene' IS DISTINCT FROM v_scene
     OR v_read ? 'gm_key' THEN
    RAISE EXCEPTION 'S02_SCENE_MULTIPLAYER_READ_INVALID: %',v_read;
  END IF;

  BEGIN
    PERFORM public.s02_scene_save_v1(
      'GME2E01','fixture-invite-key-not-a-secret','wrong-gm-key',
      '74000000-0000-4000-8000-000000000002',1,v_scene
    );
  EXCEPTION WHEN OTHERS THEN
    v_write_denied := SQLERRM LIKE 'S02_SCENE_GM_PERMISSION_REQUIRED%';
  END;
  IF NOT v_write_denied THEN
    RAISE EXCEPTION 'S02_SCENE_NON_GM_WRITE_WAS_NOT_REJECTED';
  END IF;

  v_conflict:=public.s02_scene_save_v1(
    'GME2E01','fixture-invite-key-not-a-secret','fixture-gm-key-not-a-secret',
    '74000000-0000-4000-8000-000000000003',0,v_scene
  );
  IF v_conflict->>'status'<>'conflict'
     OR (v_conflict->>'current_revision')::integer<>1 THEN
    RAISE EXCEPTION 'S02_SCENE_STALE_REVISION_NOT_REJECTED: %',v_conflict;
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_user_one::text,true);
  BEGIN
    PERFORM public.s02_scene_save_v1(
      'GME2E01','fixture-invite-key-not-a-secret','fixture-gm-key-not-a-secret',
      v_request,0,v_scene||jsonb_build_object('seed','MUTATED')
    );
  EXCEPTION WHEN OTHERS THEN
    v_digest_conflict := SQLERRM LIKE 'S02_SCENE_REQUEST_DIGEST_CONFLICT%';
  END;
  IF NOT v_digest_conflict THEN
    RAISE EXCEPTION 'S02_SCENE_IDEMPOTENCY_DIGEST_CONFLICT_NOT_REJECTED';
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_unbound_user::text,true);
  BEGIN
    PERFORM public.s02_scene_read_v1('GME2E01','fixture-invite-key-not-a-secret');
    RAISE EXCEPTION 'S02_SCENE_UNBOUND_USER_READ_ACCEPTED';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='S02_SCENE_UNBOUND_USER_READ_ACCEPTED' THEN RAISE; END IF;
  END;

  RAISE NOTICE 'PASS: deterministic scene data persists by room, any bound player can read, GM key gates writes, optimistic revision conflicts and same-request replay are enforced.';
END;
$accept$;

ROLLBACK;
