\set ON_ERROR_STOP on

BEGIN;

DO $$
DECLARE
  v_result jsonb;
  v_updated timestamptz;
  v_stored_ids jsonb;
  v_function_volatility "char";
  v_sig oid := 'public.dnd_get_narrative_context_read_v1(text,text,text[])'::regprocedure;
  v_error boolean;
BEGIN
  SELECT updated_at,active_scene_npc_ids INTO v_updated,v_stored_ids
    FROM public.narrative_session_state
   WHERE room_id='10000000-0000-4000-8000-000000000001';

  v_result := public.dnd_get_narrative_context_read_v1(
    'CTX001','fixture-ctx001-key-000000000000000000000000000000000001',ARRAY['npc:watcher']
  );

  IF v_result #>> '{npc_context,0,private_agenda}' IS DISTINCT FROM 'Wants the copper token returned.' THEN
    RAISE EXCEPTION 'private agenda was not returned';
  END IF;
  IF v_result #> '{npc_context,0,known_fact_refs}' IS DISTINCT FROM '["clue:silver-token"]'::jsonb THEN
    RAISE EXCEPTION 'known_fact_refs were not preserved';
  END IF;
  IF v_result #>> '{npc_context,0,current_state,facts,0}' IS DISTINCT FROM 'saw the silver token' THEN
    RAISE EXCEPTION 'active GM-memory NPC facts were not returned';
  END IF;
  IF v_result #>> '{npc_context,0,relationships,0,trust}' IS DISTINCT FROM '4' THEN
    RAISE EXCEPTION 'room relationship was not returned';
  END IF;
  IF v_result #>> '{context_limits,side_effects}' IS DISTINCT FROM 'false' THEN
    RAISE EXCEPTION 'side effect contract missing';
  END IF;

  IF (SELECT updated_at FROM public.narrative_session_state WHERE room_id='10000000-0000-4000-8000-000000000001') <> v_updated THEN
    RAISE EXCEPTION 'read-only RPC changed narrative_session_state.updated_at';
  END IF;
  IF (SELECT active_scene_npc_ids FROM public.narrative_session_state WHERE room_id='10000000-0000-4000-8000-000000000001') <> v_stored_ids THEN
    RAISE EXCEPTION 'read-only RPC changed active_scene_npc_ids';
  END IF;

  SELECT p.provolatile INTO v_function_volatility FROM pg_proc p WHERE p.oid=v_sig;
  IF v_function_volatility <> 's' THEN RAISE EXCEPTION 'function must be STABLE'; END IF;
  IF has_function_privilege('anon',v_sig,'EXECUTE') THEN RAISE EXCEPTION 'anon must not execute the SECURITY DEFINER RPC'; END IF;
  IF NOT has_function_privilege('authenticated',v_sig,'EXECUTE') THEN RAISE EXCEPTION 'authenticated must execute the RPC'; END IF;

  v_error := false;
  BEGIN
    PERFORM public.dnd_get_narrative_context_read_v1('CTX001','wrong-key',ARRAY['npc:watcher']);
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE 'GM_CONTEXT_AUTH_REQUIRED:%' THEN v_error := true; ELSE RAISE; END IF;
  END;
  IF NOT v_error THEN RAISE EXCEPTION 'wrong GM key was accepted'; END IF;

  v_error := false;
  BEGIN
    PERFORM public.dnd_get_narrative_context_read_v1('CTX001','fixture-ctx001-key-000000000000000000000000000000000001',ARRAY['npc:elsewhere']);
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM = 'NPC identifier is not present in this room.' THEN v_error := true; ELSE RAISE; END IF;
  END;
  IF NOT v_error THEN RAISE EXCEPTION 'cross-room NPC id was accepted'; END IF;

  v_error := false;
  BEGIN
    PERFORM public.dnd_get_narrative_context_read_v1('CTX001','fixture-ctx001-key-000000000000000000000000000000000001',ARRAY['npc:watcher','npc:watcher']);
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM = 'NPC identifiers must be unique.' THEN v_error := true; ELSE RAISE; END IF;
  END;
  IF NOT v_error THEN RAISE EXCEPTION 'duplicate NPC ids were accepted'; END IF;

  v_error := false;
  BEGIN
    PERFORM public.dnd_get_narrative_context_read_v1('CTX001','fixture-ctx001-key-000000000000000000000000000000000001',ARRAY[
      'npc:a','npc:b','npc:c','npc:d','npc:e','npc:f','npc:g','npc:h','npc:i'
    ]);
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM = 'At most eight NPC identifiers may be requested.' THEN v_error := true; ELSE RAISE; END IF;
  END;
  IF NOT v_error THEN RAISE EXCEPTION 'more than eight NPC ids were accepted'; END IF;

  v_error := false;
  BEGIN
    PERFORM public.dnd_get_narrative_context_read_v1('CTX001','fixture-ctx001-key-000000000000000000000000000000000001',ARRAY['not-an-npc-id']);
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM = 'Invalid NPC identifier.' THEN v_error := true; ELSE RAISE; END IF;
  END;
  IF NOT v_error THEN RAISE EXCEPTION 'malformed NPC id was accepted'; END IF;

  v_result := public.dnd_get_narrative_context_read_v1(
    'CTX002','fixture-ctx002-key-000000000000000000000000000000000002',ARRAY['npc:elsewhere']
  );
  IF v_result #>> '{session,q_streak}' IS DISTINCT FROM '0' THEN
    RAISE EXCEPTION 'missing narrative session did not return a safe default';
  END IF;
  IF EXISTS (SELECT 1 FROM public.narrative_session_state WHERE room_id='10000000-0000-4000-8000-000000000002') THEN
    RAISE EXCEPTION 'read-only RPC inserted a missing narrative session row';
  END IF;

  RAISE NOTICE 'read-only narrative context acceptance passed';
END $$;

ROLLBACK;
