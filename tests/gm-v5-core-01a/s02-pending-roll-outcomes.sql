-- The GM may only receive consumed ability-check receipts for its own room.
-- A committed s02_roll_resolution decision removes that receipt from the pending projection.
DO $pending_roll_outcomes$
DECLARE
  v_room_id uuid := '10000000-0000-4000-8000-000000000001';
  v_result jsonb;
  v_after_ack jsonb;
  v_receipt_id uuid;
  v_count integer;
  v_caught boolean := false;
BEGIN
  IF to_regprocedure('public.dnd_get_gm_pending_roll_outcomes_v1(text,text,integer)') IS NULL THEN
    RAISE EXCEPTION 'S02_PENDING_ROLL_OUTCOME_RPC_MISSING';
  END IF;

  PERFORM set_config('request.jwt.claims','{"role":"authenticated","is_anonymous":false}',true);
  v_result := public.dnd_get_gm_pending_roll_outcomes_v1(
    'GME2E01','fixture-invite-key-not-a-secret',8
  );
  IF v_result->>'room_id' <> v_room_id::text
     OR jsonb_typeof(v_result->'outcomes') <> 'array' THEN
    RAISE EXCEPTION 'S02_PENDING_ROLL_OUTCOME_RESPONSE_INVALID: %',v_result;
  END IF;
  v_count := jsonb_array_length(v_result->'outcomes');
  IF v_count <> 3 THEN
    RAISE EXCEPTION 'S02_PENDING_ROLL_OUTCOME_COUNT_INVALID: expected 3, got %',v_count;
  END IF;

  v_receipt_id := (v_result->'outcomes'->0->>'receipt_id')::uuid;
  IF NOT (v_result->'outcomes'->0 ? 'player_id')
     OR NOT (v_result->'outcomes'->0 ? 'gm_prompt')
     OR NOT (v_result->'outcomes'->0->'result' ? 'total')
     OR NOT (v_result->'outcomes'->0->'result' ? 'success') THEN
    RAISE EXCEPTION 'S02_PENDING_ROLL_OUTCOME_MISSING_STRUCTURED_FIELDS';
  END IF;

  UPDATE public.dnd_rooms
     SET gm_memory = jsonb_set(
       coalesce(gm_memory,'{}'::jsonb),
       '{decisions}',
       coalesce(gm_memory->'decisions','[]'::jsonb) ||
       jsonb_build_array(jsonb_build_object(
         'id','s02-roll-' || v_receipt_id::text,
         'kind','s02_roll_resolution',
         'receipt_id',v_receipt_id::text
       )),
       true
     )
   WHERE id=v_room_id;

  v_after_ack := public.dnd_get_gm_pending_roll_outcomes_v1(
    'GME2E01','fixture-invite-key-not-a-secret',8
  );
  IF jsonb_array_length(v_after_ack->'outcomes') <> 2
     OR EXISTS (
       SELECT 1 FROM jsonb_array_elements(v_after_ack->'outcomes') x(value)
       WHERE x.value->>'receipt_id'=v_receipt_id::text
     ) THEN
    RAISE EXCEPTION 'S02_ACKNOWLEDGED_ROLL_RECEIPT_WAS_RETURNED_AGAIN: %',v_after_ack;
  END IF;

  PERFORM set_config('request.jwt.claims','{"role":"anon","is_anonymous":false}',true);
  BEGIN
    PERFORM public.dnd_get_gm_pending_roll_outcomes_v1(
      'GME2E01','fixture-invite-key-not-a-secret',8
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM='GM_ROLL_CONTEXT_AUTH_REQUIRED';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_PENDING_ROLL_OUTCOME_ALLOWED_ANON'; END IF;
END;
$pending_roll_outcomes$;
