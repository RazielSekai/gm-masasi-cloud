-- CORE-01A disposable PostgreSQL 17 acceptance.
-- Run only after the frozen V4 fixture has passed and the V5 migration is installed.
DO $accept$
DECLARE
  v_room_id uuid := '10000000-0000-4000-8000-000000000001';
  v_actor_user uuid := '70000000-0000-4000-8000-000000000001';
  v_operation uuid := '71000000-0000-4000-8000-000000000001';
  v_command uuid := '72000000-0000-4000-8000-000000000001';
  v_request uuid := '73000000-0000-4000-8000-000000000001';
  v_result jsonb;
  v_duplicate jsonb;
  v_conflict jsonb;
  v_query jsonb;
  v_missing jsonb;
  v_before jsonb;
  v_after jsonb;
  v_count integer;
  v_caught boolean;
  v_root jsonb;
  v_root_duplicate jsonb;
  v_root_conflict jsonb;
  v_scope jsonb;
  v_world_id uuid;
  v_campaign_id uuid;
  v_root_digest text := 'sha256:' || repeat('a',64);
  v_owner_digest text := 'sha256:' || repeat('b',64);
BEGIN
  IF to_regprocedure('public.gm_v5_begin_operation_v1(uuid,uuid,uuid,uuid,uuid,text,text,text,uuid)') IS NULL
     OR to_regprocedure('public.gm_v5_ensure_room_scope_v1(uuid)') IS NULL
     OR to_regprocedure('public.gm_v5_mark_owner_dispatched_v1(uuid,text)') IS NULL
     OR to_regprocedure('public.gm_v5_finish_operation_v1(uuid,jsonb,jsonb)') IS NULL
     OR to_regprocedure('public.gm_v5_query_operation_v1(uuid,uuid)') IS NULL
     OR to_regprocedure('public.gm_v5_create_encounter_v1(uuid,uuid,uuid,uuid,uuid,uuid,uuid,text,text,bigint,text[])') IS NULL
     OR to_regprocedure('public.gm_v5_query_result_v1(uuid,uuid,text,text)') IS NULL THEN
    RAISE EXCEPTION 'V5_CORE_01A_PUBLIC_RPC_BRIDGES_MISSING';
  END IF;

  IF NOT has_function_privilege(
       'service_role',
       'public.gm_v5_create_encounter_v1(uuid,uuid,uuid,uuid,uuid,uuid,uuid,text,text,bigint,text[])',
       'EXECUTE'
     )
     OR has_function_privilege(
       'anon',
       'public.gm_v5_create_encounter_v1(uuid,uuid,uuid,uuid,uuid,uuid,uuid,text,text,bigint,text[])',
       'EXECUTE'
     )
     OR has_table_privilege('anon','gm_combat.encounters','SELECT')
     OR has_table_privilege('service_role','gm_combat.encounters','SELECT')
     OR has_schema_privilege('anon','gm_combat','USAGE') THEN
    RAISE EXCEPTION 'V5_PUBLIC_RPC_PRIVILEGE_BOUNDARY_INVALID';
  END IF;

  -- A room is given stable V5 world/campaign scope IDs, separate from its room ID.
  v_scope := public.gm_v5_ensure_room_scope_v1(v_room_id);
  v_world_id := (v_scope->>'world_id')::uuid;
  v_campaign_id := (v_scope->>'campaign_id')::uuid;
  IF public.gm_v5_ensure_room_scope_v1(v_room_id)->>'world_id' <> v_world_id::text
     OR public.gm_v5_ensure_room_scope_v1(v_room_id)->>'campaign_id' <> v_campaign_id::text THEN
    RAISE EXCEPTION 'V5_ROOM_SCOPE_BOOTSTRAP_NOT_STABLE';
  END IF;

  -- Root Runtime ledger is separate from Combat owner data.
  v_root := public.gm_v5_begin_operation_v1(
    v_operation,v_room_id,v_world_id,v_campaign_id,v_actor_user,'encounter.create',
    'v5-root-idem-0001',v_root_digest,v_command
  );
  IF v_root->>'status' <> 'accepted' THEN
    RAISE EXCEPTION 'V5_ROOT_BEGIN_FAILED: %',v_root;
  END IF;

  v_root_duplicate := public.gm_v5_begin_operation_v1(
    v_operation,v_room_id,v_world_id,v_campaign_id,v_actor_user,'encounter.create',
    'v5-root-idem-0001',v_root_digest,v_command
  );
  IF v_root_duplicate->>'status' <> 'duplicate' THEN
    RAISE EXCEPTION 'V5_ROOT_DUPLICATE_NOT_REPLAYED: %',v_root_duplicate;
  END IF;

  v_root_conflict := public.gm_v5_begin_operation_v1(
    v_operation,v_room_id,v_world_id,v_campaign_id,v_actor_user,'encounter.create',
    'v5-root-idem-0001','sha256:' || repeat('c',64),v_command
  );
  IF v_root_conflict->>'status' <> 'conflict' THEN
    RAISE EXCEPTION 'V5_ROOT_DIGEST_CONFLICT_NOT_REJECTED: %',v_root_conflict;
  END IF;

  -- Combat owner commits its aggregate, event, outbox and receipt atomically.
  v_result := public.gm_v5_create_encounter_v1(
    v_room_id,v_world_id,v_campaign_id,v_actor_user,v_command,v_operation,v_request,
    'v5-owner-idem-0001',v_owner_digest,NULL,ARRAY[]::text[]
  );
  IF v_result->>'status' <> 'committed' THEN
    RAISE EXCEPTION 'V5_ENCOUNTER_CREATE_FAILED: %',v_result;
  END IF;
  IF v_result->'receipt'->>'status' <> 'collecting_initiative' THEN
    RAISE EXCEPTION 'V5_ENCOUNTER_NOT_COLLECTING_INITIATIVE: %',v_result;
  END IF;
  IF jsonb_array_length(v_result->'receipt'->'roster'->'players') <> 2
     OR jsonb_array_length(v_result->'receipt'->'roster'->'npcs') <> 1
     OR v_result->'receipt'->'roster'->'npcs'->0->>'actor_id' <> 'npc:deneme-tuccari'
     OR v_result->'receipt'->>'source_memory_revision' IS DISTINCT FROM (
          SELECT gm_memory->>'revision' FROM public.dnd_rooms WHERE id=v_room_id
        )
     OR v_result->'receipt'->>'source_npc_selection_updated_at' IS NULL THEN
    RAISE EXCEPTION 'V5_ENCOUNTER_ROSTER_SNAPSHOT_INVALID: %',v_result->'receipt';
  END IF;

  IF NOT EXISTS (
       SELECT 1 FROM gm_combat.domain_events
        WHERE operation_id=v_operation
          AND payload->'npc_actor_ids' = jsonb_build_array('npc:deneme-tuccari')
          AND payload->>'source_memory_revision' = (
            SELECT gm_memory->>'revision' FROM public.dnd_rooms WHERE id=v_room_id
          )
     )
     OR NOT EXISTS (
       SELECT 1 FROM gm_combat.transactional_outbox
        WHERE aggregate_id=(v_result->'receipt'->>'encounter_id')::uuid
          AND payload->'npc_actor_ids' = jsonb_build_array('npc:deneme-tuccari')
          AND payload->>'source_memory_revision' = (
            SELECT gm_memory->>'revision' FROM public.dnd_rooms WHERE id=v_room_id
          )
     ) THEN
    RAISE EXCEPTION 'V5_SELECTED_NPC_EVENT_OUTBOX_SNAPSHOT_MISMATCH';
  END IF;
  IF (SELECT count(*) FROM gm_combat.encounters WHERE room_id=v_room_id) <> 1
     OR (SELECT count(*) FROM gm_combat.owner_command_receipts WHERE operation_id=v_operation) <> 1
     OR (SELECT count(*) FROM gm_combat.domain_events WHERE operation_id=v_operation) <> 1
     OR (SELECT count(*) FROM gm_combat.transactional_outbox WHERE aggregate_id=(v_result->'receipt'->>'encounter_id')::uuid) <> 1
     OR NOT EXISTS (SELECT 1 FROM gm_combat.encounters
                     WHERE room_id=v_room_id AND world_id=v_world_id AND campaign_id=v_campaign_id)
     OR NOT EXISTS (SELECT 1 FROM gm_combat.domain_events
                     WHERE operation_id=v_operation AND world_id=v_world_id AND campaign_id=v_campaign_id)
     OR NOT EXISTS (SELECT 1 FROM gm_combat.transactional_outbox
                     WHERE aggregate_id=(v_result->'receipt'->>'encounter_id')::uuid
                       AND world_id=v_world_id AND campaign_id=v_campaign_id)
     OR NOT EXISTS (SELECT 1 FROM gm_combat.owner_command_receipts
                     WHERE operation_id=v_operation AND world_id=v_world_id AND campaign_id=v_campaign_id) THEN
    RAISE EXCEPTION 'V5_ATOMIC_COMMIT_ROWS_MISSING_OR_SCOPE_MISMATCH';
  END IF;

  -- Same command + key + digest returns the original receipt without another write.
  v_duplicate := public.gm_v5_create_encounter_v1(
    v_room_id,v_world_id,v_campaign_id,v_actor_user,v_command,v_operation,'73000000-0000-4000-8000-000000000002',
    'v5-owner-idem-0001',v_owner_digest,NULL,ARRAY[]::text[]
  );
  IF v_duplicate->>'status' <> 'duplicate'
     OR v_duplicate->>'result_id' <> v_result->>'result_id'
     OR v_duplicate->>'original_request_id' <> v_request::text THEN
    RAISE EXCEPTION 'V5_OWNER_DUPLICATE_NOT_REPLAYED: %',v_duplicate;
  END IF;

  v_conflict := public.gm_v5_create_encounter_v1(
    v_room_id,v_world_id,v_campaign_id,v_actor_user,'72000000-0000-4000-8000-000000000002',v_operation,
    '73000000-0000-4000-8000-000000000003',
    'v5-owner-idem-0001','sha256:' || repeat('c',64),NULL,ARRAY[]::text[]
  );
  IF v_conflict->>'status' <> 'conflict' THEN
    RAISE EXCEPTION 'V5_OWNER_DIGEST_CONFLICT_NOT_REJECTED: %',v_conflict;
  END IF;

  -- Same room may not receive a second active encounter in CORE-01A.
  v_conflict := public.gm_v5_create_encounter_v1(
    v_room_id,v_world_id,v_campaign_id,v_actor_user,'72000000-0000-4000-8000-000000000003',
    '71000000-0000-4000-8000-000000000002',
    '73000000-0000-4000-8000-000000000004',
    'v5-owner-idem-active-conflict','sha256:' || repeat('d',64),NULL,ARRAY[]::text[]
  );
  IF v_conflict->>'status' <> 'conflict'
     OR v_conflict->>'error_code' <> 'ACTIVE_ENCOUNTER_EXISTS' THEN
    RAISE EXCEPTION 'V5_SECOND_ACTIVE_ENCOUNTER_NOT_REJECTED: %',v_conflict;
  END IF;

  -- Client-provided NPC identities always fail closed; the owner derives active NPCs from GM memory.
  v_caught := false;
  BEGIN
    PERFORM public.gm_v5_create_encounter_v1(
      v_room_id,v_world_id,v_campaign_id,v_actor_user,'72000000-0000-4000-8000-000000000004',
      '71000000-0000-4000-8000-000000000003',
      '73000000-0000-4000-8000-000000000005',
      'v5-owner-idem-npc-blocked','sha256:' || repeat('e',64),NULL,ARRAY['npc:not-authorized']::text[]
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM = 'CLIENT_NPC_SELECTION_NOT_ALLOWED';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'V5_UNVERIFIED_NPC_ROSTER_WAS_ACCEPTED'; END IF;

  -- query_result is read-only and uses the exact same owner idempotency lock.
  SELECT jsonb_build_object(
    'encounters',(SELECT count(*) FROM gm_combat.encounters),
    'receipts',(SELECT count(*) FROM gm_combat.owner_command_receipts),
    'events',(SELECT count(*) FROM gm_combat.domain_events),
    'outbox',(SELECT count(*) FROM gm_combat.transactional_outbox)
  ) INTO v_before;

  v_query := public.gm_v5_query_result_v1(v_room_id,v_command,'v5-owner-idem-0001',v_owner_digest);
  IF v_query->>'status' <> 'committed'
     OR v_query->>'result_id' <> v_result->>'result_id' THEN
    RAISE EXCEPTION 'V5_OWNER_QUERY_RESULT_FAILED: %',v_query;
  END IF;

  v_missing := public.gm_v5_query_result_v1(
    v_room_id,'72000000-0000-4000-8000-000000000099',
    'v5-owner-idem-absent','sha256:' || repeat('f',64)
  );
  IF v_missing->>'status' <> 'pending'
     OR v_missing->>'receipt_state' <> 'absent_at_locked_lookup'
     OR v_missing ? 'non_execution_proven_at' THEN
    RAISE EXCEPTION 'V5_ABSENT_RECEIPT_MUST_REMAIN_PENDING: %',v_missing;
  END IF;

  SELECT jsonb_build_object(
    'encounters',(SELECT count(*) FROM gm_combat.encounters),
    'receipts',(SELECT count(*) FROM gm_combat.owner_command_receipts),
    'events',(SELECT count(*) FROM gm_combat.domain_events),
    'outbox',(SELECT count(*) FROM gm_combat.transactional_outbox)
  ) INTO v_after;
  IF v_before <> v_after THEN RAISE EXCEPTION 'V5_QUERY_RESULT_WROTE_DATA'; END IF;

  -- Runtime observes owner receipt; no owner tables are written by Runtime.
  v_root := public.gm_v5_query_operation_v1(v_operation,v_room_id);
  IF v_root->>'world_id' <> v_world_id::text OR v_root->>'campaign_id' <> v_campaign_id::text THEN
    RAISE EXCEPTION 'V5_ROOT_SCOPE_NOT_PERSISTED: %',v_root;
  END IF;
  PERFORM public.gm_v5_mark_owner_dispatched_v1(v_operation,v_owner_digest);
  v_root := public.gm_v5_finish_operation_v1(
    v_operation,
    jsonb_build_object('status','committed','result_id',v_result->>'result_id'),
    jsonb_build_object('protocol','GM_GAME_RESULT_V1','status','committed','operation_id',v_operation)
  );
  IF v_root->>'status' <> 'committed'
     OR (SELECT status FROM gm_runtime.operations WHERE operation_id=v_operation) <> 'committed' THEN
    RAISE EXCEPTION 'V5_ROOT_FINISH_FAILED: %',v_root;
  END IF;

  IF (SELECT count(*) FROM gm_runtime.operations WHERE operation_id=v_operation) <> 1
     OR (SELECT count(*) FROM gm_combat.owner_command_receipts WHERE operation_id=v_operation) <> 1 THEN
    RAISE EXCEPTION 'V5_ROOT_OWNER_LEDGER_SEPARATION_FAILED';
  END IF;

  -- Empty player roster is rejected.
  INSERT INTO public.dnd_rooms(id,room_code,invite_key,gm_key,room_name)
  VALUES ('10000000-0000-4000-8000-000000000009','GME2E00','fixture-invite-0','fixture-gm-0','V5 empty roster room');
  v_scope := public.gm_v5_ensure_room_scope_v1('10000000-0000-4000-8000-000000000009');
  v_result := public.gm_v5_create_encounter_v1(
    '10000000-0000-4000-8000-000000000009',(v_scope->>'world_id')::uuid,(v_scope->>'campaign_id')::uuid,v_actor_user,
    '72000000-0000-4000-8000-000000000009','71000000-0000-4000-8000-000000000009',
    '73000000-0000-4000-8000-000000000009','v5-owner-empty-roster','sha256:' || repeat('1',64),NULL,ARRAY[]::text[]
  );
  IF v_result->>'status' <> 'rejected' OR v_result->>'error_code' <> 'PLAYER_ROSTER_LIMIT' THEN
    RAISE EXCEPTION 'V5_EMPTY_ROSTER_NOT_REJECTED: %',v_result;
  END IF;

  -- Nine players are rejected by the V5 limit; V4 limits are not modified.
  INSERT INTO public.dnd_rooms(id,room_code,invite_key,gm_key,room_name)
  VALUES ('10000000-0000-4000-8000-000000000010','GME2E09','fixture-invite-9','fixture-gm-9','V5 nine player room');
  INSERT INTO public.dnd_players(room_id,display_name,role)
  SELECT '10000000-0000-4000-8000-000000000010',
         'V5 Overflow Player ' || n,'player'
    FROM generate_series(1,9) AS n;
  v_scope := public.gm_v5_ensure_room_scope_v1('10000000-0000-4000-8000-000000000010');
  v_result := public.gm_v5_create_encounter_v1(
    '10000000-0000-4000-8000-000000000010',(v_scope->>'world_id')::uuid,(v_scope->>'campaign_id')::uuid,v_actor_user,
    '72000000-0000-4000-8000-000000000010','71000000-0000-4000-8000-000000000010',
    '73000000-0000-4000-8000-000000000010','v5-owner-nine-players','sha256:' || repeat('2',64),NULL,ARRAY[]::text[]
  );
  IF v_result->>'status' <> 'rejected' OR v_result->>'error_code' <> 'PLAYER_ROSTER_LIMIT'
     OR (v_result->>'player_count')::integer <> 9 THEN
    RAISE EXCEPTION 'V5_NINE_PLAYER_ROSTER_NOT_REJECTED: %',v_result;
  END IF;
END;
$accept$;

-- Failure injection proves encounter + event + receipt + outbox are all-or-none.
CREATE SCHEMA IF NOT EXISTS v5_test;
CREATE OR REPLACE FUNCTION v5_test.reject_outbox_insert()
RETURNS trigger LANGUAGE plpgsql AS $function$
BEGIN
  RAISE EXCEPTION 'V5_TEST_FORCED_OUTBOX_FAILURE';
END;
$function$;
CREATE TRIGGER v5_test_fail_outbox
BEFORE INSERT ON gm_combat.transactional_outbox
FOR EACH ROW EXECUTE FUNCTION v5_test.reject_outbox_insert();

DO $atomicity$
DECLARE
  v_room_id uuid := '10000000-0000-4000-8000-000000000011';
  v_operation uuid := '71000000-0000-4000-8000-000000000011';
  v_command uuid := '72000000-0000-4000-8000-000000000011';
  v_caught boolean := false;
  v_scope jsonb;
BEGIN
  INSERT INTO public.dnd_rooms(id,room_code,invite_key,gm_key,room_name)
  VALUES (v_room_id,'GME2E11','fixture-invite-11','fixture-gm-11','V5 atomic rollback room');
  INSERT INTO public.dnd_players(room_id,display_name,role)
  VALUES (v_room_id,'V5 Atomicity Player','player');

  v_scope := public.gm_v5_ensure_room_scope_v1(v_room_id);
  BEGIN
    PERFORM public.gm_v5_create_encounter_v1(
      v_room_id,(v_scope->>'world_id')::uuid,(v_scope->>'campaign_id')::uuid,
      '70000000-0000-4000-8000-000000000001',
      v_command,v_operation,'73000000-0000-4000-8000-000000000011',
      'v5-owner-atomic-fail','sha256:' || repeat('3',64),NULL,ARRAY[]::text[]
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM = 'V5_TEST_FORCED_OUTBOX_FAILURE';
    IF NOT v_caught THEN RAISE; END IF;
  END;

  IF NOT v_caught THEN RAISE EXCEPTION 'V5_FAILURE_INJECTION_DID_NOT_FIRE'; END IF;
  IF EXISTS (SELECT 1 FROM gm_combat.encounters WHERE room_id=v_room_id)
     OR EXISTS (SELECT 1 FROM gm_combat.owner_command_receipts WHERE operation_id=v_operation)
     OR EXISTS (SELECT 1 FROM gm_combat.domain_events WHERE operation_id=v_operation)
     OR EXISTS (SELECT 1 FROM gm_combat.transactional_outbox WHERE payload->>'operation_id'=v_operation::text) THEN
    RAISE EXCEPTION 'V5_ATOMICITY_PARTIAL_COMMIT_DETECTED';
  END IF;
END;
$atomicity$;

DROP TRIGGER v5_test_fail_outbox ON gm_combat.transactional_outbox;
DROP FUNCTION v5_test.reject_outbox_insert();
DROP SCHEMA v5_test;
