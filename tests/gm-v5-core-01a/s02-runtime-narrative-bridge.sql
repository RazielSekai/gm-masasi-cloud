-- S-02 -> V5 narrative Runtime bridge acceptance.
-- Run only in the disposable PostgreSQL 17 V4 + S-02 fixture.
BEGIN;

DO $accept$
DECLARE
  v_room_id uuid := '10000000-0000-4000-8000-000000000001';
  v_player_one uuid := '20000000-0000-4000-8000-000000000001';
  v_player_two uuid := '20000000-0000-4000-8000-000000000002';
  v_user_one uuid := '71000000-0000-4000-8000-000000000001';
  v_user_two uuid := '71000000-0000-4000-8000-000000000002';
  v_unbound_user uuid := '71000000-0000-4000-8000-000000000003';
  v_membership jsonb;
  v_server_context jsonb;
  v_unbound_context jsonb;
  v_membership_rejected boolean := false;
  v_server_call_rejected boolean := false;
  v_allowed boolean;
  v_missing text[];
  v_chat_request uuid := '72000000-0000-4000-8000-000000000001';
  v_chat_first jsonb;
  v_chat_replay jsonb;
  v_chat_conflict_rejected boolean := false;
  v_chat_count integer;
BEGIN
  SELECT array_agg(signature) INTO v_missing
    FROM (VALUES
      ('public.s02_get_runtime_membership_v1(text)'),
      ('public.s02_get_runtime_room_context_v1(text,uuid)'),
      ('public.dnd_get_gm_update_v4_receipt_status_v1(text,text,uuid)')
    ) AS expected(signature)
   WHERE to_regprocedure(expected.signature) IS NULL;
  IF coalesce(cardinality(v_missing),0)>0 THEN
    RAISE EXCEPTION 'S02_V5_NARRATIVE_BRIDGE_RPC_MISSING: %',array_to_string(v_missing,', ');
  END IF;

  INSERT INTO auth.users(id)
  VALUES(v_user_one),(v_user_two),(v_unbound_user)
  ON CONFLICT(id) DO NOTHING;

  INSERT INTO gm_s02.bindings(room_id,member_id,user_id)
  VALUES(v_room_id,v_player_one,v_user_one),(v_room_id,v_player_two,v_user_two)
  ON CONFLICT(member_id) DO UPDATE SET
    room_id=EXCLUDED.room_id,user_id=EXCLUDED.user_id;

  IF NOT has_function_privilege('authenticated','public.s02_chat_v2(text,text,uuid,text)','EXECUTE')
     OR has_function_privilege('anon','public.s02_chat_v2(text,text,uuid,text)','EXECUTE')
     OR has_table_privilege('authenticated','gm_s02.chat_receipts','SELECT')
     OR has_table_privilege('authenticated','gm_s02.chat_receipts','INSERT') THEN
    RAISE EXCEPTION 'S02_V5_CHAT_RECEIPT_ACL_INVALID';
  END IF;

  IF NOT has_function_privilege('authenticated','public.s02_get_runtime_membership_v1(text)','EXECUTE')
     OR has_function_privilege('anon','public.s02_get_runtime_membership_v1(text)','EXECUTE')
     OR NOT has_function_privilege('service_role','public.s02_get_runtime_room_context_v1(text,uuid)','EXECUTE')
     OR has_function_privilege('authenticated','public.s02_get_runtime_room_context_v1(text,uuid)','EXECUTE')
     OR has_function_privilege('anon','public.s02_get_runtime_room_context_v1(text,uuid)','EXECUTE') THEN
    RAISE EXCEPTION 'S02_V5_NARRATIVE_BRIDGE_RPC_ACL_INVALID';
  END IF;

  -- The public membership RPC binds auth.uid() to one player and never returns the GM key.
  PERFORM set_config('request.jwt.claim.sub',v_user_one::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  v_membership:=public.s02_get_runtime_membership_v1('GME2E01');
  IF v_membership->>'room_id'<>v_room_id::text
     OR v_membership->>'room_code'<>'GME2E01'
     OR v_membership->>'member_id'<>v_player_one::text
     OR v_membership->>'role'<>'player'
     OR v_membership ? 'gm_key'
     OR v_membership ? 'invite_key' THEN
    RAISE EXCEPTION 'S02_V5_PUBLIC_MEMBERSHIP_SCOPE_INVALID: %',v_membership;
  END IF;

  -- An unbound authenticated user cannot request a membership for an arbitrary room.
  PERFORM set_config('request.jwt.claim.sub',v_unbound_user::text,true);
  BEGIN
    PERFORM public.s02_get_runtime_membership_v1('GME2E01');
  EXCEPTION WHEN OTHERS THEN
    v_membership_rejected:=true;
  END;
  IF NOT v_membership_rejected THEN
    RAISE EXCEPTION 'S02_V5_UNBOUND_USER_MEMBERSHIP_ACCEPTED';
  END IF;

  -- Server-only room context is bound to both the requested user and their exact player row.
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_server_context:=public.s02_get_runtime_room_context_v1('GME2E01',v_user_one);
  IF v_server_context->>'status'<>'ok'
     OR v_server_context->>'room_id'<>v_room_id::text
     OR v_server_context->>'member_id'<>v_player_one::text
     OR v_server_context->>'user_id'<>v_user_one::text
     OR v_server_context->>'gm_key'<>'fixture-gm-key-not-a-secret' THEN
    RAISE EXCEPTION 'S02_V5_SERVER_ROOM_CONTEXT_INVALID: %',v_server_context;
  END IF;

  v_unbound_context:=public.s02_get_runtime_room_context_v1('GME2E01',v_unbound_user);
  IF v_unbound_context->>'status'<>'not_a_room_member'
     OR v_unbound_context ? 'gm_key' THEN
    RAISE EXCEPTION 'S02_V5_SERVER_CONTEXT_DISCLOSED_UNBOUND_ROOM_SECRET: %',v_unbound_context;
  END IF;

  -- The service role receives only EXECUTE on the narrow GM RPC allowlist, not table reads.
  FOREACH v_allowed IN ARRAY ARRAY[
    has_function_privilege('service_role','public.dnd_get_gm_memory_v1(text,text)','EXECUTE'),
    has_function_privilege('service_role','public.dnd_get_gm_player_roster_v1(text,text)','EXECUTE'),
    has_function_privilege('service_role','public.dnd_get_narrative_context_read_v1(text,text,text[])','EXECUTE'),
    has_function_privilege('service_role','public.dnd_get_gm_narrative_batch_v4(text,text)','EXECUTE'),
    has_function_privilege('service_role','public.dnd_record_memory_shadow_v1(text,text,uuid,integer,integer,uuid,bigint,jsonb,jsonb,jsonb,jsonb,jsonb,text)','EXECUTE'),
    has_function_privilege('service_role','public.dnd_apply_gm_update_v4(text,text,text,jsonb,text)','EXECUTE'),
    has_function_privilege('service_role','public.dnd_get_gm_update_v4_receipt_status_v1(text,text,uuid)','EXECUTE')
  ] LOOP
    IF NOT v_allowed THEN RAISE EXCEPTION 'S02_V5_SERVICE_ROLE_GM_RPC_ALLOWLIST_INCOMPLETE'; END IF;
  END LOOP;

  IF has_table_privilege('service_role','public.dnd_rooms','SELECT')
     OR has_table_privilege('service_role','public.dnd_players','SELECT')
     OR has_table_privilege('service_role','gm_s02.bindings','SELECT') THEN
    RAISE EXCEPTION 'S02_V5_SERVICE_ROLE_RECEIVED_DIRECT_TABLE_READ';
  END IF;

  -- A user JWT cannot invoke the server-only room-context RPC.
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  BEGIN
    PERFORM public.s02_get_runtime_room_context_v1('GME2E01',v_user_one);
  EXCEPTION WHEN OTHERS THEN
    v_server_call_rejected := SQLERRM LIKE 'S02_RUNTIME_SERVER_ROLE_REQUIRED%';
  END;
  IF NOT v_server_call_rejected THEN
    RAISE EXCEPTION 'S02_V5_AUTHENTICATED_USER_CALLED_SERVER_ROOM_CONTEXT';
  END IF;

  -- Chat write and its request receipt commit atomically; same request replays
  -- exactly one visible message, while changed text under that id is rejected.
  PERFORM set_config('request.jwt.claim.sub',v_user_one::text,true);
  v_chat_first:=public.s02_chat_v2(
    'GME2E01','fixture-invite-key-not-a-secret',v_chat_request,
    'V5 narrative bridge idempotency acceptance message'
  );
  v_chat_replay:=public.s02_chat_v2(
    'GME2E01','fixture-invite-key-not-a-secret',v_chat_request,
    'V5 narrative bridge idempotency acceptance message'
  );
  IF v_chat_first->>'ok'<>'true'
     OR v_chat_first->>'idempotent_replay'<>'false'
     OR v_chat_replay->>'ok'<>'true'
     OR v_chat_replay->>'idempotent_replay'<>'true' THEN
    RAISE EXCEPTION 'S02_V5_CHAT_REQUEST_REPLAY_INVALID: first %, replay %',v_chat_first,v_chat_replay;
  END IF;
  SELECT count(*) INTO v_chat_count
    FROM public.dnd_messages
   WHERE room_id=v_room_id AND player_id=v_player_one
     AND kind='chat'
     AND content='V5 narrative bridge idempotency acceptance message';
  IF v_chat_count<>1 THEN
    RAISE EXCEPTION 'S02_V5_CHAT_DUPLICATED_ON_REPLAY: %',v_chat_count;
  END IF;
  BEGIN
    PERFORM public.s02_chat_v2(
      'GME2E01','fixture-invite-key-not-a-secret',v_chat_request,
      'Changed payload with the same chat request id'
    );
  EXCEPTION WHEN OTHERS THEN
    v_chat_conflict_rejected:=SQLERRM LIKE 'S02_CHAT_REQUEST_DIGEST_CONFLICT%';
  END;
  IF NOT v_chat_conflict_rejected THEN
    RAISE EXCEPTION 'S02_V5_CHAT_REQUEST_DIGEST_CONFLICT_NOT_REJECTED';
  END IF;

  RAISE NOTICE 'PASS: S-02 membership is auth.uid-bound, GM key is server-only, room/user scope is enforced, GM RPC EXECUTE allowlist is explicit, direct table reads remain denied, and chat retries are idempotent.';
END;
$accept$;

ROLLBACK;
