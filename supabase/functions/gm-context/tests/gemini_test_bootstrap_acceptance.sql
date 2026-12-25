\set ON_ERROR_STOP on

BEGIN;

DO $$
DECLARE
  v_memory jsonb;
  v_memory_search jsonb;
  v_story_search jsonb;
  v_sig oid;
  v_before_rooms bigint;
  v_before_archive bigint;
  v_before_journal bigint;
  v_fn text;
BEGIN
  IF to_regclass('public.dnd_rooms') IS NULL
     OR to_regclass('public.dnd_players') IS NULL
     OR to_regclass('public.dnd_atlas_entries') IS NULL
     OR to_regclass('public.dnd_gm_memory_archive') IS NULL
     OR to_regclass('public.narrative_session_state') IS NULL
     OR to_regclass('public.narrative_npc_memory') IS NULL
     OR to_regclass('public.narrative_relationships') IS NULL THEN
    RAISE EXCEPTION 'read-only bootstrap did not create the required tables';
  END IF;

  SELECT count(*) INTO v_before_rooms FROM public.dnd_rooms;
  SELECT count(*) INTO v_before_archive FROM public.dnd_gm_memory_archive;
  SELECT count(*) INTO v_before_journal FROM public.dnd_campaign_journal;

  v_memory := public.dnd_get_gm_memory_v1(
    'CTX001','fixture-ctx001-key-000000000000000000000000000000000001'
  );
  IF v_memory->>'room_code' IS DISTINCT FROM 'CTX001'
     OR v_memory->>'memory_revision' IS DISTINCT FROM '12'
     OR v_memory #>> '{gm_memory,scene}' IS DISTINCT FROM 'old mill' THEN
    RAISE EXCEPTION 'GM memory RPC returned an invalid shape';
  END IF;

  IF has_function_privilege('anon','public.dnd_get_gm_memory_v1(text,text)','EXECUTE') THEN
    RAISE EXCEPTION 'anon can execute the GM memory RPC';
  END IF;
  IF NOT has_function_privilege('authenticated','public.dnd_get_gm_memory_v1(text,text)','EXECUTE') THEN
    RAISE EXCEPTION 'authenticated cannot execute the GM memory RPC';
  END IF;

  v_memory_search := public.dnd_search_gm_memory_archive_v1(
    'CTX001','fixture-ctx001-key-000000000000000000000000000000000001','silver token',5
  );
  IF jsonb_array_length(v_memory_search->'records') < 1 THEN
    RAISE EXCEPTION 'structured memory search did not return the active clue';
  END IF;

  v_memory_search := public.dnd_search_gm_memory_archive_v1(
    'CTX001','fixture-ctx001-key-000000000000000000000000000000000001','bronze token canary caravan',5
  );
  IF NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(v_memory_search->'records') AS r(value)
     WHERE r.value->>'source'='archive'
  ) THEN
    RAISE EXCEPTION 'structured memory search did not return the archived clue';
  END IF;

  v_memory_search := public.dnd_search_gm_memory_archive_v1(
    'CTX002','fixture-ctx002-key-000000000000000000000000000000000002','bronze token canary caravan',5
  );
  IF jsonb_array_length(v_memory_search->'records') <> 0 THEN
    RAISE EXCEPTION 'structured memory search leaked rows across rooms';
  END IF;

  v_story_search := public.dnd_search_gm_story_archive_v1(
    'CTX001','fixture-ctx001-key-000000000000000000000000000000000001','bronze token canary caravan',8
  );
  IF jsonb_array_length(v_story_search->'records') < 1 THEN
    RAISE EXCEPTION 'story archive search did not find the synthetic journal/message';
  END IF;

  v_story_search := public.dnd_search_gm_story_archive_v1(
    'CTX002','fixture-ctx002-key-000000000000000000000000000000000002','bronze token canary caravan',8
  );
  IF jsonb_array_length(v_story_search->'records') <> 0 THEN
    RAISE EXCEPTION 'story archive search leaked rows across rooms';
  END IF;

  FOREACH v_fn IN ARRAY ARRAY[
    'public.dnd_get_gm_memory_v1(text,text)',
    'public.dnd_search_gm_memory_archive_v1(text,text,text,integer)',
    'public.dnd_search_gm_story_archive_v1(text,text,text,integer)',
    'public.dnd_get_narrative_context_read_v1(text,text,text[])'
  ] LOOP
    v_sig := v_fn::regprocedure;
    SELECT p.provolatile INTO STRICT v_fn
      FROM pg_proc p WHERE p.oid=v_sig;
    IF v_fn <> 's' THEN
      RAISE EXCEPTION 'read RPC is not STABLE: %',v_sig;
    END IF;
    IF has_function_privilege('anon',v_sig,'EXECUTE') THEN
      RAISE EXCEPTION 'anon can execute read RPC: %',v_sig;
    END IF;
    IF NOT has_function_privilege('authenticated',v_sig,'EXECUTE') THEN
      RAISE EXCEPTION 'authenticated cannot execute read RPC: %',v_sig;
    END IF;
  END LOOP;

  IF has_table_privilege('authenticated','public.dnd_rooms','SELECT')
     OR has_table_privilege('authenticated','public.dnd_gm_memory_archive','SELECT')
     OR has_table_privilege('anon','public.dnd_rooms','SELECT') THEN
    RAISE EXCEPTION 'direct table access is not revoked';
  END IF;
  IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid='public.dnd_rooms'::regclass)
     OR NOT (SELECT relrowsecurity FROM pg_class WHERE oid='public.narrative_npc_memory'::regclass) THEN
    RAISE EXCEPTION 'RLS is not enabled on source tables';
  END IF;

  IF to_regprocedure('public.dnd_apply_gm_update_v4(text,text,text,jsonb,text)') IS NOT NULL
     OR to_regprocedure('public.dnd_ack_gm_inventory_batch_v4(text,text,uuid)') IS NOT NULL THEN
    RAISE EXCEPTION 'test bootstrap unexpectedly installed a V4 write RPC';
  END IF;

  IF (SELECT count(*) FROM public.dnd_rooms) <> v_before_rooms
     OR (SELECT count(*) FROM public.dnd_gm_memory_archive) <> v_before_archive
     OR (SELECT count(*) FROM public.dnd_campaign_journal) <> v_before_journal THEN
    RAISE EXCEPTION 'read RPCs caused persistent table changes';
  END IF;

  RAISE NOTICE 'Gemini test bootstrap read-only acceptance passed';
END $$;

ROLLBACK;
