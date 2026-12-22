\set ON_ERROR_STOP on

begin;

do $$
declare
  v_result jsonb;
  v_updated timestamptz;
  v_stored_ids jsonb;
  v_function_volatility "char";
  v_sig oid := 'public.dnd_get_narrative_context_read_v1(text,text,text[])'::regprocedure;
  v_error boolean;
begin
  select updated_at, active_scene_npc_ids into v_updated, v_stored_ids
    from public.narrative_session_state
   where room_id='10000000-0000-4000-8000-000000000001';

  v_result := public.dnd_get_narrative_context_read_v1(
    'CTX001','fixture-gm-key-001',array['npc:watcher']
  );

  if v_result #>> '{npc_context,0,private_agenda}' is distinct from 'Wants the copper token returned.' then
    raise exception 'private agenda was not returned';
  end if;
  if v_result #> '{npc_context,0,known_fact_refs}' is distinct from '["clue:silver-token"]'::jsonb then
    raise exception 'known_fact_refs were not preserved';
  end if;
  if v_result #>> '{npc_context,0,current_state,facts,0}' is distinct from 'saw the silver token' then
    raise exception 'active GM-memory NPC facts were not returned';
  end if;
  if v_result #>> '{npc_context,0,relationships,0,trust}' is distinct from '4' then
    raise exception 'room relationship was not returned';
  end if;
  if v_result #>> '{context_limits,side_effects}' is distinct from 'false' then
    raise exception 'side effect contract missing';
  end if;

  if (select updated_at from public.narrative_session_state where room_id='10000000-0000-4000-8000-000000000001') <> v_updated then
    raise exception 'read-only RPC changed narrative_session_state.updated_at';
  end if;
  if (select active_scene_npc_ids from public.narrative_session_state where room_id='10000000-0000-4000-8000-000000000001') <> v_stored_ids then
    raise exception 'read-only RPC changed active_scene_npc_ids';
  end if;

  select p.provolatile into v_function_volatility from pg_proc p where p.oid=v_sig;
  if v_function_volatility <> 's' then raise exception 'function must be STABLE'; end if;
  if has_function_privilege('anon',v_sig,'EXECUTE') then raise exception 'anon must not execute the SECURITY DEFINER RPC'; end if;
  if not has_function_privilege('authenticated',v_sig,'EXECUTE') then raise exception 'authenticated must execute the RPC'; end if;

  v_error := false;
  begin
    perform public.dnd_get_narrative_context_read_v1('CTX001','wrong-key',array['npc:watcher']);
  exception when others then
    if sqlerrm like 'GM_CONTEXT_AUTH_REQUIRED:%' then v_error := true; else raise; end if;
  end;
  if not v_error then raise exception 'wrong GM key was accepted'; end if;

  v_error := false;
  begin
    perform public.dnd_get_narrative_context_read_v1('CTX001','fixture-gm-key-001',array['npc:elsewhere']);
  exception when others then
    if sqlerrm = 'NPC identifier is not present in this room.' then v_error := true; else raise; end if;
  end;
  if not v_error then raise exception 'cross-room NPC id was accepted'; end if;

  v_error := false;
  begin
    perform public.dnd_get_narrative_context_read_v1('CTX001','fixture-gm-key-001',array['npc:watcher','npc:watcher']);
  exception when others then
    if sqlerrm = 'NPC identifiers must be unique.' then v_error := true; else raise; end if;
  end;
  if not v_error then raise exception 'duplicate NPC ids were accepted'; end if;

  v_error := false;
  begin
    perform public.dnd_get_narrative_context_read_v1('CTX001','fixture-gm-key-001',array[
      'npc:a','npc:b','npc:c','npc:d','npc:e','npc:f','npc:g','npc:h','npc:i'
    ]);
  exception when others then
    if sqlerrm = 'At most eight NPC identifiers may be requested.' then v_error := true; else raise; end if;
  end;
  if not v_error then raise exception 'more than eight NPC ids were accepted'; end if;

  v_error := false;
  begin
    perform public.dnd_get_narrative_context_read_v1('CTX001','fixture-gm-key-001',array['not-an-npc-id']);
  exception when others then
    if sqlerrm = 'Invalid NPC identifier.' then v_error := true; else raise; end if;
  end;
  if not v_error then raise exception 'malformed NPC id was accepted'; end if;

  -- A missing narrative session remains missing after a context read.
  v_result := public.dnd_get_narrative_context_read_v1(
    'CTX002','fixture-gm-key-002',array['npc:elsewhere']
  );
  if v_result #>> '{session,q_streak}' is distinct from '0' then
    raise exception 'missing narrative session did not return a safe default';
  end if;
  if exists (select 1 from public.narrative_session_state where room_id='10000000-0000-4000-8000-000000000002') then
    raise exception 'read-only RPC inserted a missing narrative session row';
  end if;

  raise notice 'read-only narrative context acceptance passed';
end $$;

rollback;
