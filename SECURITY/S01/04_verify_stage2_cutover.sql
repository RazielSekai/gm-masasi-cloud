-- GM Masası S-01 Stage 2 — salt okunur canlı doğrulama
-- BDFC71 önceden ayrılmış boş test odasıdır. Oda yoksa veya gm_memory boş değilse
-- veri içeriğini göstermeden durur. Bu sorgu hiçbir tabloya yazmaz.

DO $$
DECLARE
  v_room_code text := 'BDFC71';
  v_invite_key text;
  v_legacy jsonb;
  v_safe jsonb;
  v_is_invoker boolean;
  v_no_public_execute boolean;
  v_anon_execute boolean;
  v_authenticated_execute boolean;
BEGIN
  SELECT invite_key INTO v_invite_key
  FROM public.dnd_rooms
  WHERE room_code = v_room_code
    AND COALESCE(gm_memory, '{}'::jsonb) = '{}'::jsonb;

  IF v_invite_key IS NULL THEN
    RAISE EXCEPTION 'S01_VERIFY_ABORTED: BDFC71 missing or gm_memory is not empty';
  END IF;

  SELECT NOT p.prosecdef,
         NOT EXISTS (
           SELECT 1
           FROM aclexplode(COALESCE(p.proacl, acldefault('f', p.proowner))) a
           WHERE a.grantee = 0 AND a.privilege_type = 'EXECUTE'
         ),
         has_function_privilege('anon', p.oid, 'EXECUTE'),
         has_function_privilege('authenticated', p.oid, 'EXECUTE')
    INTO v_is_invoker, v_no_public_execute, v_anon_execute, v_authenticated_execute
  FROM pg_proc p
  WHERE p.oid = 'public.dnd_get_snapshot(text,text)'::regprocedure;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'S01_VERIFY_FAILED: legacy snapshot function missing';
  END IF;

  v_legacy := public.dnd_get_snapshot(v_room_code, v_invite_key);
  v_safe := public.dnd_get_player_snapshot_v1(v_room_code, v_invite_key);

  IF NOT v_is_invoker
     OR NOT v_no_public_execute
     OR NOT v_anon_execute
     OR NOT v_authenticated_execute
     OR (v_legacy #> '{room,gm_memory}') IS NOT NULL
     OR (v_safe #> '{room,gm_memory}') IS NOT NULL
     OR (v_legacy #> '{room,public_state}') IS NULL
     OR (v_safe #> '{room,public_state}') IS NULL THEN
    RAISE EXCEPTION 'S01_VERIFY_FAILED: invoker=%, no_public_execute=%, anon_execute=%, authenticated_execute=%, legacy_hides_memory=%, safe_hides_memory=%, legacy_public_state=%, safe_public_state=%',
      v_is_invoker, v_no_public_execute, v_anon_execute, v_authenticated_execute,
      (v_legacy #> '{room,gm_memory}') IS NULL,
      (v_safe #> '{room,gm_memory}') IS NULL,
      (v_legacy #> '{room,public_state}') IS NOT NULL,
      (v_safe #> '{room,public_state}') IS NOT NULL;
  END IF;

  RAISE NOTICE 'S01_STAGE2_VERIFY_OK: invoker=true; public_execute=false; anon_execute=true; authenticated_execute=true; legacy_snapshot_safe=true; player_snapshot_safe=true';
END $$;
