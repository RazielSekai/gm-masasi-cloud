-- Run after fixture.sql and 20261228170100_adventure_transition_commit_v1.sql.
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
  v_context jsonb;
  v_package jsonb;
  v_package_result jsonb;
  v_package_read jsonb;
  v_package_conflict jsonb;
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
     AND NOT has_table_privilege('anon','gm_adventure.packages','SELECT')
     AND NOT has_table_privilege('authenticated','gm_adventure.packages','SELECT')
     AND NOT has_table_privilege('service_role','gm_adventure.packages','SELECT')
     AND NOT has_table_privilege('service_role','gm_adventure.packages','INSERT')
     AND has_function_privilege('service_role','public.gm_adventure_get_package_v1(text,text)','EXECUTE')
     AND has_function_privilege('service_role','public.gm_adventure_register_package_v1(jsonb)','EXECUTE')
     AND has_function_privilege('service_role','public.gm_adventure_get_cursor_v1(uuid)','EXECUTE')
     AND has_function_privilege('service_role','public.gm_adventure_get_transition_context_v1(uuid,integer)','EXECUTE')
     AND has_function_privilege('service_role','public.gm_adventure_get_transition_receipt_v1(uuid,uuid)','EXECUTE')
     AND has_function_privilege('service_role','public.gm_adventure_initialize_cursor_v1(uuid,text,text,text)','EXECUTE')
     AND has_function_privilege('service_role','public.gm_adventure_commit_transition_v1(uuid,jsonb)','EXECUTE')
     AND NOT has_function_privilege('anon','public.gm_adventure_commit_transition_v1(uuid,jsonb)','EXECUTE')
     AND NOT has_function_privilege('authenticated','public.gm_adventure_commit_transition_v1(uuid,jsonb)','EXECUTE')
     AND NOT has_function_privilege('anon','public.gm_adventure_get_transition_context_v1(uuid,integer)','EXECUTE')
     AND NOT has_function_privilege('authenticated','public.gm_adventure_get_transition_context_v1(uuid,integer)','EXECUTE')
     AND NOT has_function_privilege('anon','public.gm_adventure_get_package_v1(text,text)','EXECUTE')
     AND NOT has_function_privilege('authenticated','public.gm_adventure_get_package_v1(text,text)','EXECUTE')
     AND NOT has_function_privilege('anon','public.gm_adventure_register_package_v1(jsonb)','EXECUTE')
     AND NOT has_function_privilege('authenticated','public.gm_adventure_register_package_v1(jsonb)','EXECUTE') THEN
    NULL;
  ELSE
    RAISE EXCEPTION 'ADVENTURE_RPC_OR_TABLE_PRIVILEGE_BOUNDARY_INVALID';
  END IF;

  IF (SELECT relrowsecurity FROM pg_class WHERE oid='gm_adventure.cursors'::regclass) IS NOT TRUE
     OR (SELECT relrowsecurity FROM pg_class WHERE oid='gm_adventure.transition_receipts'::regclass) IS NOT TRUE
     OR (SELECT relrowsecurity FROM pg_class WHERE oid='gm_adventure.packages'::regclass) IS NOT TRUE THEN
    RAISE EXCEPTION 'ADVENTURE_PRIVATE_TABLE_RLS_DISABLED';
  END IF;

  v_package := jsonb_build_object(
    'protocol','GM_ADVENTURE_PACKAGE_V1',
    'schema_version',1,
    'package_id','registry-contract',
    'package_version','1.0.0',
    'title','Registry Contract',
    'start_node_id','node:start',
    'chapters',jsonb_build_array(
      jsonb_build_object(
        'chapter_id','chapter:first',
        'title','First Chapter',
        'nodes',jsonb_build_array(
          jsonb_build_object('node_id','node:start','title','Start')
        )
      )
    )
  );

  v_package_result := public.gm_adventure_register_package_v1(v_package);
  IF v_package_result->>'status'<>'registered_or_existing'
     OR v_package_result->>'package_id'<>'registry-contract' THEN
    RAISE EXCEPTION 'ADVENTURE_PACKAGE_REGISTER_FAILED: %',v_package_result;
  END IF;

  v_package_read := public.gm_adventure_get_package_v1('registry-contract','1.0.0');
  IF v_package_read->>'status'<>'found'
     OR v_package_read->'package' IS DISTINCT FROM v_package THEN
    RAISE EXCEPTION 'ADVENTURE_PACKAGE_READBACK_FAILED: %',v_package_read;
  END IF;

  v_package_result := public.gm_adventure_register_package_v1(v_package);
  IF v_package_result->>'status'<>'registered_or_existing' THEN
    RAISE EXCEPTION 'ADVENTURE_PACKAGE_EXACT_REGISTER_REPLAY_FAILED: %',v_package_result;
  END IF;

  v_package_conflict := public.gm_adventure_register_package_v1(
    jsonb_set(v_package,'{title}',to_jsonb('Changed Title'::text))
  );
  IF v_package_conflict->>'status'<>'conflict'
     OR v_package_conflict->>'error_code'<>'ADVENTURE_PACKAGE_VERSION_ALREADY_REGISTERED' THEN
    RAISE EXCEPTION 'ADVENTURE_PACKAGE_VERSION_MUTATION_NOT_REJECTED: %',v_package_conflict;
  END IF;

  v_package_conflict := public.gm_adventure_register_package_v1('{"not_a_package":true}'::jsonb);
  IF v_package_conflict->>'status'<>'rejected' THEN
    RAISE EXCEPTION 'ADVENTURE_PACKAGE_INVALID_ENVELOPE_NOT_REJECTED: %',v_package_conflict;
  END IF;

  INSERT INTO public.dnd_rooms(id,room_code,world_state,turn_no,gm_memory)
  VALUES(v_room_id,'R101','Kervan yolu',5,'{"revision":1,"quests":[],"clues":[],"decisions":[],"open_threads":[]}'::jsonb);

  INSERT INTO public.dnd_players(id,room_id,role)
  VALUES('40000000-0000-4000-8000-000000000101',v_room_id,'player');

  INSERT INTO public.dnd_messages(id,room_id,turn_no,player_id,kind,content)
  VALUES
    (41,v_room_id,4,'40000000-0000-4000-8000-000000000101','action','Mührü inceliyorum.'),
    (39,v_room_id,3,'40000000-0000-4000-8000-000000000101','action','Eski tur eylemi.');

  INSERT INTO public.narrative_receipts(room_id,request_id,accepted_turn_no,status)
  VALUES(v_room_id,v_v4_receipt_id,4,'applied');

  INSERT INTO public.dnd_gm_update_v4_receipts(room_id,request_id,accepted_turn_no,mechanical_payload)
  VALUES(v_room_id,v_v4_receipt_id,4,
    '{"turn":4,"base_revision":0,"memory":{"revision":1,"quests":[],"clues":[],"decisions":[],"open_threads":[]},"narrative":"Kervan yolu."}'::jsonb);

  INSERT INTO public.dnd_memory_shadow_runs(id,room_id,request_id,turn_no,status)
  VALUES
    ('50000000-0000-4000-8000-000000000101',v_room_id,v_v4_receipt_id,4,'applied'),
    ('50000000-0000-4000-8000-000000000102',v_room_id,v_v4_receipt_id,4,'previewed');

  INSERT INTO public.dnd_memory_evidence_events(
    id,room_id,shadow_run_id,event_index,operation_id,event_kind,collection_name,
    subject_key,change_type,label,claim,basis,proof_status,evidence_message_ids,evidence_snapshot
  ) VALUES (
    '60000000-0000-4000-8000-000000000101',v_room_id,
    '50000000-0000-4000-8000-000000000101',1,11,'clue','clues',
    'sealed-letter','added','Mühürlü mektup','Raziel mektubun mührünü fark etti.',
    'direct_message','source_confirmed',ARRAY[41]::bigint[],
    '{"turn_no":4,"messages":[{"id":41,"turn_no":4,"player_role":"player","kind":"action"}]}'::jsonb
  );

  INSERT INTO gm_s02.roll_requests(
    room_id,member_id,gm_message_id,request_kind,marker_index,permit_id,rpc_result
  ) VALUES (
    v_room_id,'40000000-0000-4000-8000-000000000101',40,'check',0,
    '70000000-0000-4000-8000-000000000101',
    '{"result":{"ability":"wis","skill":null,"dc":15,"total":18,"natural":12}}'::jsonb
  );
  INSERT INTO gm_s02.receipts(id,permit_id,room_id,member_id,turn_no,result,consumed_at)
  VALUES (
    '80000000-0000-4000-8000-000000000101',
    '70000000-0000-4000-8000-000000000101',
    v_room_id,'40000000-0000-4000-8000-000000000101',4,
    '{"total":18}'::jsonb,now()
  );

  -- NULL makes the server derive evidence_turn_no from room.turn_no - 1.
  v_context := public.gm_adventure_get_transition_context_v1(v_room_id,NULL);
  IF v_context->>'status'<>'found'
     OR v_context->'canonical_snapshot'->>'turn_no'<>'5'
     OR v_context->'canonical_snapshot'->>'memory_revision'<>'1'
     OR jsonb_array_length(v_context->'sources'->'player_messages')<>1
     OR v_context->'sources'->'player_messages'->0->>'id'<>'41'
     OR jsonb_array_length(v_context->'sources'->'check_receipts')<>1
     OR v_context->'sources'->'check_receipts'->0->>'receipt_id'<>'80000000-0000-4000-8000-000000000101'
     OR v_context->'sources'->'check_receipts'->0->'result'->>'success'<>'true'
     OR jsonb_array_length(v_context->'sources'->'memory_shadow_runs')<>1
     OR v_context->'sources'->'memory_shadow_runs'->0->>'status'<>'applied'
     OR jsonb_array_length(v_context->'sources'->'memory_shadow_runs'->0->'events')<>1
     OR jsonb_array_length(v_context->'sources'->'gm_update_receipts')<>1
     OR v_context->'sources'->'gm_update_receipts'->0->>'narrative_status'<>'applied' THEN
    RAISE EXCEPTION 'ADVENTURE_TRANSITION_CONTEXT_PROJECTION_FAILED: %',v_context;
  END IF;

  IF public.gm_adventure_get_transition_context_v1(v_room_id,5)->>'error_code'
       <>'ADVENTURE_CONTEXT_EVIDENCE_TURN_NOT_COMMITTED' THEN
    RAISE EXCEPTION 'ADVENTURE_FUTURE_EVIDENCE_TURN_NOT_REJECTED';
  END IF;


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

  v_caught := false;
  BEGIN
    UPDATE gm_adventure.packages
       SET package_payload=jsonb_set(package_payload,'{title}',to_jsonb('tampered'::text))
     WHERE package_id='registry-contract' AND package_version='1.0.0';
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM='GM_ADVENTURE_PACKAGE_IMMUTABLE';
  END;
  IF NOT v_caught THEN
    RAISE EXCEPTION 'ADVENTURE_PACKAGE_UPDATE_WAS_NOT_BLOCKED';
  END IF;

  v_caught := false;
  BEGIN
    DELETE FROM gm_adventure.packages
     WHERE package_id='registry-contract' AND package_version='1.0.0';
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM='GM_ADVENTURE_PACKAGE_IMMUTABLE';
  END;
  IF NOT v_caught THEN
    RAISE EXCEPTION 'ADVENTURE_PACKAGE_DELETE_WAS_NOT_BLOCKED';
  END IF;

  v_caught := false;
  BEGIN
    TRUNCATE gm_adventure.packages;
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM='GM_ADVENTURE_PACKAGE_TRUNCATE_FORBIDDEN';
  END;
  IF NOT v_caught THEN
    RAISE EXCEPTION 'ADVENTURE_PACKAGE_TRUNCATE_WAS_NOT_BLOCKED';
  END IF;

  RAISE NOTICE 'ADVENTURE_TRANSITION_COMMIT_ACCEPTANCE_PASS';
END;
$test$;
ROLLBACK;
