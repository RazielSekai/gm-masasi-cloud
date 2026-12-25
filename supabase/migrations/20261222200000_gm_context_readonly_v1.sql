-- GM Context Gateway V1: strictly read-only narrative context retrieval.
-- The legacy dnd_get_narrative_context_v1 is intentionally not used here:
-- it updates narrative_session_state.active_scene_* as part of the read call.
-- This function returns the same context shape without changing any row.

begin;

create or replace function public.dnd_get_narrative_context_read_v1(
  p_room_code text,
  p_gm_key text,
  p_npc_ids text[] default array[]::text[]
)
returns jsonb
language plpgsql
stable
security definer
set search_path to pg_catalog, public
as $function$
declare
  v_room_id uuid;
  v_memory jsonb := '{}'::jsonb;
  v_turn_no integer := 0;
  v_npc_id text;
  v_session public.narrative_session_state%rowtype;
  v_npcs jsonb := '[]'::jsonb;
  v_requested text[] := coalesce(p_npc_ids, array[]::text[]);
begin
  select r.id, r.turn_no, coalesce(r.gm_memory, '{}'::jsonb)
    into v_room_id, v_turn_no, v_memory
    from public.dnd_rooms r
   where r.room_code = upper(trim(p_room_code))
     and r.gm_key = trim(p_gm_key);

  if v_room_id is null then
    raise exception 'GM_CONTEXT_AUTH_REQUIRED: room or GM key was not verified.';
  end if;

  if coalesce(array_length(v_requested, 1), 0) > 8 then
    raise exception 'At most eight NPC identifiers may be requested.';
  end if;

  if coalesce(array_length(v_requested, 1), 0) <>
     (select count(distinct x) from unnest(v_requested) as u(x)) then
    raise exception 'NPC identifiers must be unique.';
  end if;

  foreach v_npc_id in array v_requested loop
    if v_npc_id !~ '^npc:[a-z0-9]+(-[a-z0-9]+)*$' then
      raise exception 'Invalid NPC identifier.';
    end if;

    if not exists (
      select 1
        from public.dnd_atlas_entries a
       where a.room_id = v_room_id
         and a.entry_type = 'npc'
         and a.entry_key = v_npc_id
    ) and not exists (
      select 1
        from jsonb_array_elements(
          case when jsonb_typeof(v_memory->'npcs') = 'array'
               then v_memory->'npcs' else '[]'::jsonb end
        ) as n(value)
       where coalesce(
         n.value->>'key',
         case when n.value->>'id' like 'npc:%' then n.value->>'id' end,
         case when n.value->>'npc_id' like 'npc:%' then n.value->>'npc_id' end,
         public.dnd_npc_key_from_name_a1632(n.value->>'name')
       ) = v_npc_id
    ) then
      raise exception 'NPC identifier is not present in this room.';
    end if;
  end loop;

  -- A SELECT only. Unlike the legacy function, this does not insert a default
  -- session row or update active_scene_npc_ids / active_scene_fact_refs.
  select s.* into v_session
    from public.narrative_session_state s
   where s.room_id = v_room_id;

  select coalesce(jsonb_agg(
    jsonb_build_object(
      'npc_id', ids.npc_id,
      'name', coalesce(a.name, memory_row.record->>'name', ids.npc_id),
      'profile', jsonb_build_object(
        'summary', coalesce(nullif(a.summary, ''), nullif(memory_row.record->>'summary', '')),
        'details', coalesce(nullif(a.details, ''), nullif(memory_row.record->>'details', '')),
        'status', coalesce(nullif(a.status, ''), nullif(memory_row.record->>'status', '')),
        'quotes', case
          when jsonb_typeof(a.quotes) = 'array' then
            case when jsonb_array_length(a.quotes) > 0 then a.quotes
                 when jsonb_typeof(memory_row.record->'quotes') = 'array' then memory_row.record->'quotes'
                 else '[]'::jsonb end
          when jsonb_typeof(memory_row.record->'quotes') = 'array' then memory_row.record->'quotes'
          else '[]'::jsonb end,
        'memory_profile', coalesce(memory_row.record, '{}'::jsonb)
      ),
      'current_state', jsonb_build_object(
        'status', nullif(memory_row.record->>'status', ''),
        'location', coalesce(nullif(memory_row.record->>'location', ''), nullif(memory_row.record->>'last_location', '')),
        'in_scene', case
          when jsonb_typeof(memory_row.record->'in_scene') = 'boolean' then (memory_row.record->>'in_scene')::boolean
          when jsonb_typeof(memory_row.record->'is_present') = 'boolean' then (memory_row.record->>'is_present')::boolean
          when jsonb_typeof(memory_row.record->'present') = 'boolean' then (memory_row.record->>'present')::boolean
          else false end,
        'facts', case
          when jsonb_typeof(memory_row.record->'facts') = 'array' then memory_row.record->'facts'
          when jsonb_typeof(memory_row.record->'facts') = 'string' then jsonb_build_array(memory_row.record->>'facts')
          else '[]'::jsonb end,
        'legacy_atlas_status', nullif(a.status, ''),
        'updated_turn', case
          when coalesce(memory_row.record->>'updated_turn', memory_row.record->>'updatedTurn', '') ~ '^[0-9]+$'
          then coalesce(memory_row.record->>'updated_turn', memory_row.record->>'updatedTurn')::integer
          else null end
      ),
      'private_agenda', coalesce(nm.private_agenda, ''),
      'known_fact_refs', coalesce(nm.known_fact_refs, '[]'::jsonb),
      'unaware_fact_refs', coalesce(nm.unaware_fact_refs, '[]'::jsonb),
      'relationships', coalesce((
        select jsonb_agg(jsonb_build_object(
          'player_id', p.id,
          'display_name', p.display_name,
          'trust', coalesce(rel.trust, 0),
          'romance', coalesce(rel.romance, 0),
          'jealousy', coalesce(rel.jealousy, 0)
        ) order by p.created_at)
          from public.dnd_players p
          left join public.narrative_relationships rel
            on rel.room_id = p.room_id
           and rel.npc_id = ids.npc_id
           and rel.player_id = p.id
         where p.room_id = v_room_id
           and p.role = 'player'
      ), '[]'::jsonb)
    ) order by ids.npc_id
  ), '[]'::jsonb)
    into v_npcs
    from unnest(v_requested) as ids(npc_id)
    left join public.dnd_atlas_entries a
      on a.room_id = v_room_id
     and a.entry_type = 'npc'
     and a.entry_key = ids.npc_id
    left join lateral (
      select n.value as record
        from jsonb_array_elements(
          case when jsonb_typeof(v_memory->'npcs') = 'array'
               then v_memory->'npcs' else '[]'::jsonb end
        ) as n(value)
       where coalesce(
         n.value->>'key',
         case when n.value->>'id' like 'npc:%' then n.value->>'id' end,
         case when n.value->>'npc_id' like 'npc:%' then n.value->>'npc_id' end,
         public.dnd_npc_key_from_name_a1632(n.value->>'name')
       ) = ids.npc_id
       limit 1
    ) memory_row on true
    left join public.narrative_npc_memory nm
      on nm.room_id = v_room_id
     and nm.npc_id = ids.npc_id;

  return jsonb_build_object(
    'room_turn_no', v_turn_no,
    'session', jsonb_build_object(
      'q_streak', coalesce(v_session.q_streak, 0),
      'tension', coalesce(v_session.tension, 0),
      'tone', v_session.last_tone,
      'npc_reactions', coalesce(v_session.last_npc_reactions, '[]'::jsonb),
      'last_travel_days_elapsed', coalesce(v_session.last_travel_days_elapsed, 0),
   'active_hooks', coalesce(v_session.active_hooks, '[]'::jsonb),
      'resolved_hooks', coalesce(v_session.resolved_hooks, '[]'::jsonb),
      'stored_active_scene_npc_ids', coalesce(v_session.active_scene_npc_ids, '[]'::jsonb),
      'stored_active_scene_fact_refs', coalesce(v_session.active_scene_fact_refs, '[]'::jsonb)
    ),
    'npc_context', v_npcs,
    'context_limits', jsonb_build_object(
      'active_scene_npc_count', coalesce(array_length(v_requested, 1), 0),
      'knowledge_scope', 'NPC known/unaware references are returned as stored; scene mention and absence of a record are not proof of knowledge or unawareness.',
      'temporal_scope', 'Profile is identity context; current_state can be stale and must be checked against dated evidence.',
      'side_effects', false,
      'stored_scene_state_changed', false
    )
  );
end;
$function$;

-- SECURITY DEFINER functions in public are not left executable by PUBLIC/anon.
revoke all on function public.dnd_get_narrative_context_read_v1(text, text, text[]) from public;
revoke all on function public.dnd_get_narrative_context_read_v1(text, text, text[]) from anon;
grant execute on function public.dnd_get_narrative_context_read_v1(text, text, text[]) to authenticated;

commit;
