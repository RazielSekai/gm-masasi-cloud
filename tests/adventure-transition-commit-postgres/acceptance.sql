-- Run after fixture.sql and 20261228170000_adventure_transition_commit_v1.sql.
BEGIN;
SET LOCAL request.jwt.claim.role='service_role';

DO $test$
DECLARE
  v_room_id uuid := '10000000-0000-4000-8000-000000000101';
  v_commit_id uuid := '20000000-0000-4000-8000-000000000101';
  v_v4_receipt_id uuid := '30000000-0000-4000-8000-000000000101';
  v_plan jsonb;
  v_result jsonb;
  v_replay jsonb;
  v_conflict jsonb;
  v_stale jsonb;
  v_missing_v4 jsonb;
  v_cursor jsonb;
  v_read_receipt jsonb;
  v_caught boolean := false;
BEGIN
  IF NOT has_schema_privilege('anon','gm_adventure','USAGE')
     AND has_schema_privilege('authenticated','gm_adventure','USAGE')=false
     AND has_schema_privilege('service_role','gm_adventure','USAGE') THEN
    NULL;
  ELSE
    RAISE EXCEPTION 'ADVENTURE_PRIVATE_SCHEMA_GRANTS_INVALID';
  END IF;

  IF NOT has_table_privilege('anon','gm_adventure.cursors','SELECT')
     AND NOT has_table_privilege('authenticated','gm_adventure.cursors','SELECT')
     AND NOT has_table_privilege('service_role','gm_adventure.cursors','SELECT')
     AND NOT has_table_privilege('service_role','gm_adventure.cursors','INSERT')
     AND NOT has_table_privilege('service_role','gm_adventure.transition_receipts','SELECT')
     AND NOT has_table_privilege('service_role','gm_adventure.transition_receipts','INSERT')
     AND has_function_privilege('service_role','public.gm_adventure_get_cursor_v1(uuid)','EXECUTE')
     AND has_function_privilege('service_role','public.gm_adventure_get_transition_receipt_v1(uuid,uuid)','EXECUTE')
     AND has_function_privilege('service_role','public.gm_adventure_initialize_cursor_v1(uuid,text,text,text)','EXECUTE')
     AND has_function_privilege('service_role','public.gm_adventure_commit_transition_v1(uuid,jsonb)','EXECUTE')
     AND NOT has_function_privilege('anon','public.gm_adventure_commit_transition_v1(uuid,jsonb)','EXECUTE')
     AND NOT has_function_privilege('authenticated','public.gm_adventure_commit_transition_v1(uuid,jsonb)','EXECUTE') THEN
    NULL;
  ELSE
    RAISE EXCEPTION 'ADVENTURE_RPC_OR_TABLE_PRIVILEGE_BOUNDARY_INVALID';
  END IF;

  IF (SELECT relrowsecurity FROM pg_class WHERE oid='gm_adventure.cursors'::regclass) IS NOT TRUE
     OR (SELECT relrowsecurity FROM pg_class WHERE oid='gm_adventure.transition_receipts'::regclass) IS NOT TRUE THEN
    RAISE EXCEPTION 'ADVENTURE_PRIVATE_TABLE_RLS_DISABLED';
  END IF;

  INSERT INTO public.dnd_rooms(id,turn_no,gm_memory)
  VALUES(v_room_id,5,'{"revision":1,"quests":[],"clues":[],"decisions":[],"open_threads":[]}'::jsonb);

  INSERT INTO public.dnd_gm_update_v4_receipts(room_id,request_id,accepted_turn_no,mechanical_payload)
  VALUES(v_room_id,v_v4_receipt_id,4,'{"turn":4,"base_revision":0}'::jsonb);

  v_result := public.gm_adventure_initialize_cursor_v1(
    v_room_id,'raziel-revenge','1.0.0','node:prologue'
  );
  IF v_result->>'status'<>'created_or_existing'
     OR v_result->'cursor'->>'active_node_id'<>'node:prologue'
     OR v_result->'cursor'->>'revision'<>'0' THEN
    RAISE EXCEPTION 'ADVENTURE_CURSOR_INITIALIZE_FAILED: %',v_result;
  END IF;

  -- Re-initialization of the same package must not rewind the current cursor.
  v_cursor := public.gm_adventure_initialize_cursor_v1(
    v_room_id,'raziel-revenge','1.0.0','node:other-start'
  );
  IF v_cursor->>'status'<>'existing'
     OR v_cursor->'cursor'->>'active_node_id'<>'node:prologue' THEN
    RAISE EXCEPTION 'ADVENTURE_CURSOR_REINITIALIZATION_RESET_OR_FAILED: %',v_cursor;
  END IF;

  v_cursor := public.gm_adventure_get_cursor_v1(v_room_id);
  IF v_cursor->>'status'<>'found'
     OR v_cursor->'cursor'->>'package_id'<>'raziel-revenge' THEN
    RAISE EXCEPTION 'ADVENTURE_CURSOR_READ_FAILED: %',v_cursor;
  END IF;

  v_plan := jsonb_build_object(
    'protocol','GM_ADVENTURE_TRANSITION_COMMIT_V1',
    'schema_version',1,
    'commit_id',v_commit_id,
    'room_id',v_room_id,
    'package_id','raziel-revenge',
    'package_version','1.0.0',
    'transition_id','transition:leave-prologue',
    'from_node_id','node:prologue',
    'to_node_id','node:crossroads',
    'evidence_turn_no',4,
    'evidence_operation_ids',jsonb_build_array(11,12),
    'satisfied_requirement_ids',jsonb_build_array('req:clue','req:roll'),
    'matched_canonical_refs',jsonb_build_array('clue:sealed-letter'),
    'v4_receipt_id',v_v4_receipt_id,
    'expected_room_turn_no',5,
    'expected_memory_revision',1,
    'expected_cursor_revision',0,
    'next_cursor_revision',1,
    'expected_active_node_id','node:prologue',
    'next_active_node_id','node:crossroads'
  );

  v_result := public.gm_adventure_commit_transition_v1(v_room_id,v_plan);
  IF v_result->>'status'<>'committed'
     OR v_result->'cursor'->>'active_node_id'<>'node:crossroads'
     OR v_result->'cursor'->>'revision'<>'1'
     OR v_result->'receipt'->>'status'<>'applied' THEN
    RAISE EXCEPTION 'ADVENTURE_TRANSITION_COMMIT_FAILED: %',v_result;
  END IF;

  IF (SELECT count(*) FROM gm_adventure.transition_receipts WHERE room_id=v_room_id)<>1
     OR (SELECT revision FROM gm_adventure.cursors WHERE room_id=v_room_id)<>1
     OR (SELECT active_node_id FROM gm_adventure.cursors WHERE room_id=v_room_id)<>'node:crossroads' THEN
    RAISE EXCEPTION 'ADVENTURE_TRANSITION_ATOMIC_STATE_INVALID';
  END IF;

  v_read_receipt := public.gm_adventure_get_transition_receipt_v1(v_room_id,v_commit_id);
  IF v_read_receipt->>'status'<>'found'
     OR v_read_receipt->'receipt'->>'commit_id'<>v_commit_id::text
     OR v_read_receipt->'receipt'->>'protocol'<>'GM_ADVENTURE_TRANSITION_RECEIPT_V1'
     OR v_read_receipt->'receipt'->>'expected_revision'<>'0'
     OR v_read_receipt->'receipt'->>'committed_revision'<>'1' THEN
    RAISE EXCEPTION 'ADVENTURE_TRANSITION_RECEIPT_READBACK_FAILED: %',v_read_receipt;
  END IF;

  -- The transition commit must not alter GM_UPDATE_V4 room turn or memory.
  IF (SELECT turn_no FROM public.dnd_rooms WHERE id=v_room_id)<>5
     OR (SELECT gm_memory->>'revision' FROM public.dnd_rooms WHERE id=v_room_id)<>'1' THEN
    RAISE EXCEPTION 'ADVENTURE_TRANSITION_MUTATED_CANONICAL_ROOM_STATE';
  END IF;

  v_replay := public.gm_adventure_commit_transition_v1(v_room_id,v_plan);
  IF v_replay->>'status'<>'idempotent_replay'
     OR v_replay->>'idempotent_replay'<>'true'
     OR v_replay->'receipt'->>'commit_id'<>v_commit_id::text
     OR (SELECT revision FROM gm_adventure.cursors WHERE room_id=v_room_id)<>1 THEN
    RAISE EXCEPTION 'ADVENTURE_TRANSITION_IDEMPOTENT_REPLAY_FAILED: %',v_replay;
  END IF;

  v_conflict := public.gm_adventure_commit_transition_v1(
    v_room_id,
    jsonb_set(v_plan,'{satisfied_requirement_ids}',jsonb_build_array('req:changed'))
  );
  IF v_conflict->>'status'<>'idempotency_conflict' THEN
    RAISE EXCEPTION 'ADVENTURE_TRANSITION_IDEMPOTENCY_CONFLICT_NOT_DETECTED: %',v_conflict;
  END IF;

  -- A new commit ID with the old revision cannot apply a second transition.
  v_stale := public.gm_adventure_commit_transition_v1(
    v_room_id,
    jsonb_set(v_plan,'{commit_id}',to_jsonb('20000000-0000-4000-8000-000000000102'::text))
  );
  IF v_stale->>'status'<>'conflict'
     OR v_stale->>'error_code'<>'ADVENTURE_COMMIT_CURSOR_STALE' THEN
    RAISE EXCEPTION 'ADVENTURE_STALE_CURSOR_NOT_REJECTED: %',v_stale;
  END IF;

  -- The commit RPC cannot advance on an absent V4 durable receipt.
  v_plan := jsonb_set(v_plan,'{commit_id}',to_jsonb('20000000-0000-4000-8000-000000000103'::text));
  v_plan := jsonb_set(v_plan,'{from_node_id}',to_jsonb('node:crossroads'::text));
  v_plan := jsonb_set(v_plan,'{expected_active_node_id}',to_jsonb('node:crossroads'::text));
  v_plan := jsonb_set(v_plan,'{to_node_id}',to_jsonb('node:finale'::text));
  v_plan := jsonb_set(v_plan,'{next_active_node_id}',to_jsonb('node:finale'::text));
  v_plan := jsonb_set(v_plan,'{expected_cursor_revision}',to_jsonb(1));
  v_plan := jsonb_set(v_plan,'{next_cursor_revision}',to_jsonb(2));
  v_plan := jsonb_set(v_plan,'{v4_receipt_id}',to_jsonb('30000000-0000-4000-8000-000000000199'::text));
  v_missing_v4 := public.gm_adventure_commit_transition_v1(v_room_id,v_plan);
  IF v_missing_v4->>'status'<>'rejected'
     OR v_missing_v4->>'error_code'<>'ADVENTURE_COMMIT_V4_RECEIPT_MISSING_OR_MISMATCHED' THEN
    RAISE EXCEPTION 'ADVENTURE_MISSING_V4_RECEIPT_NOT_REJECTED: %',v_missing_v4;
  END IF;

  -- A package version change cannot silently replace an active room cursor.
  v_conflict := public.gm_adventure_initialize_cursor_v1(
    v_room_id,'raziel-revenge','2.0.0','node:prologue'
  );
  IF v_conflict->>'status'<>'conflict' THEN
    RAISE EXCEPTION 'ADVENTURE_PACKAGE_REBIND_NOT_REJECTED: %',v_conflict;
  END IF;

  v_caught := false;
  BEGIN
    UPDATE gm_adventure.transition_receipts
       SET status='tampered'
     WHERE room_id=v_room_id AND commit_id='20000000-0000-4000-8000-000000000101';
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM='GM_ADVENTURE_TRANSITION_RECEIPT_IMMUTABLE';
  END;
  IF NOT v_caught THEN
    RAISE EXCEPTION 'ADVENTURE_RECEIPT_UPDATE_WAS_NOT_BLOCKED';
  END IF;

  v_caught := false;
  BEGIN
    DELETE FROM gm_adventure.transition_receipts
     WHERE room_id=v_room_id AND commit_id='20000000-0000-4000-8000-000000000101';
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM='GM_ADVENTURE_TRANSITION_RECEIPT_IMMUTABLE';
  END;
  IF NOT v_caught THEN
    RAISE EXCEPTION 'ADVENTURE_RECEIPT_DELETE_WAS_NOT_BLOCKED';
  END IF;

  RAISE NOTICE 'ADVENTURE_TRANSITION_COMMIT_ACCEPTANCE_PASS';
END;
$test$;
ROLLBACK;
