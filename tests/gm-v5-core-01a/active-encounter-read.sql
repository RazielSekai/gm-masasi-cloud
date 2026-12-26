-- CORE-01A active encounter reconnect projection.
DO $read$
DECLARE
  v_room_id uuid := '10000000-0000-4000-8000-000000000001';
  v_scope gm_runtime.room_scopes%ROWTYPE;
  v_result jsonb;
  v_before jsonb;
  v_after jsonb;
  v_scope_result jsonb;
  v_scope_count_before integer;
  v_scope_count_after integer;
  v_empty_room uuid := '10000000-0000-4000-8000-000000000015';
BEGIN
  IF to_regprocedure('public.gm_v5_get_active_encounter_v1(uuid,uuid,uuid)') IS NULL
     OR to_regprocedure('public.gm_v5_get_room_scope_v1(uuid)') IS NULL THEN
    RAISE EXCEPTION 'V5_ACTIVE_ENCOUNTER_OR_SCOPE_READ_RPC_MISSING';
  END IF;
  IF NOT has_function_privilege(
       'service_role','public.gm_v5_get_active_encounter_v1(uuid,uuid,uuid)','EXECUTE'
     )
     OR has_function_privilege(
       'anon','public.gm_v5_get_active_encounter_v1(uuid,uuid,uuid)','EXECUTE'
     )
     OR NOT has_function_privilege('service_role','public.gm_v5_get_room_scope_v1(uuid)','EXECUTE')
     OR has_function_privilege('authenticated','public.gm_v5_get_room_scope_v1(uuid)','EXECUTE') THEN
    RAISE EXCEPTION 'V5_ACTIVE_ENCOUNTER_READ_PRIVILEGE_BOUNDARY_INVALID';
  END IF;

  SELECT * INTO v_scope FROM gm_runtime.room_scopes WHERE room_id=v_room_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'V5_ACTIVE_ENCOUNTER_TEST_SCOPE_MISSING'; END IF;

  -- A read-only scope lookup on a legacy room with no mapping must not bootstrap one.
  INSERT INTO public.dnd_rooms(id,room_code,invite_key,gm_key,room_name)
  VALUES (v_empty_room,'GME2E15','fixture-invite-15','fixture-gm-15','V5 empty scope lookup room');
  SELECT count(*) INTO v_scope_count_before FROM gm_runtime.room_scopes;
  v_scope_result := public.gm_v5_get_room_scope_v1(v_empty_room);
  SELECT count(*) INTO v_scope_count_after FROM gm_runtime.room_scopes;
  IF v_scope_result->>'status' <> 'not_found'
     OR v_scope_result->>'room_id' <> v_empty_room::text
     OR v_scope_count_before <> v_scope_count_after
     OR EXISTS (SELECT 1 FROM gm_runtime.room_scopes WHERE room_id=v_empty_room) THEN
    RAISE EXCEPTION 'V5_READ_ONLY_ROOM_SCOPE_LOOKUP_CREATED_OR_RETURNED_SCOPE: %',v_scope_result;
  END IF;

  SELECT jsonb_build_object(
    'encounters',(SELECT count(*) FROM gm_combat.encounters),
    'receipts',(SELECT count(*) FROM gm_combat.owner_command_receipts),
    'events',(SELECT count(*) FROM gm_combat.domain_events),
    'outbox',(SELECT count(*) FROM gm_combat.transactional_outbox)
  ) INTO v_before;

  v_result := public.gm_v5_get_active_encounter_v1(
    v_room_id,v_scope.world_id,v_scope.campaign_id
  );
  IF v_result->>'status' <> 'found'
     OR v_result->'encounter'->>'status' <> 'collecting_initiative'
     OR (v_result->'encounter'->>'revision')::bigint <> 1
     OR jsonb_array_length(v_result->'encounter'->'roster_snapshot'->'players') <> 2
     OR jsonb_array_length(v_result->'encounter'->'roster_snapshot'->'npcs') <> 1
     OR v_result->'encounter'->'roster_snapshot'->'npcs'->0->>'actor_id' <> 'npc:deneme-tuccari'
     OR v_result->'encounter'->>'source_memory_revision' IS DISTINCT FROM (
          SELECT gm_memory->>'revision' FROM public.dnd_rooms WHERE id=v_room_id
        )
     OR v_result->'encounter'->>'source_npc_selection_updated_at' IS NULL THEN
    RAISE EXCEPTION 'V5_ACTIVE_ENCOUNTER_READ_RESULT_INVALID: %',v_result;
  END IF;

  SELECT jsonb_build_object(
    'encounters',(SELECT count(*) FROM gm_combat.encounters),
    'receipts',(SELECT count(*) FROM gm_combat.owner_command_receipts),
    'events',(SELECT count(*) FROM gm_combat.domain_events),
    'outbox',(SELECT count(*) FROM gm_combat.transactional_outbox)
  ) INTO v_after;
  IF v_before <> v_after THEN
    RAISE EXCEPTION 'V5_ACTIVE_ENCOUNTER_READ_MUST_NOT_WRITE';
  END IF;
END;
$read$;
