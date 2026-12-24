-- GM Masası V4 orchestrator: expose only the canonical player roster to the
-- authenticated GM Edge Function. Room code + GM key are verified in SQL.
-- No character payload, inventory, secrets, or private NPC data is returned.
begin;

create or replace function public.dnd_get_gm_player_roster_v1(
  p_room_code text,
  p_gm_key text
) returns jsonb
language plpgsql
stable
security definer
set search_path to pg_catalog, public
as $function$
declare
  v_room_id uuid;
  v_players jsonb;
begin
  select r.id into v_room_id
    from public.dnd_rooms r
   where r.room_code = upper(trim(p_room_code))
     and r.gm_key = trim(p_gm_key);

  if v_room_id is null then
    raise exception 'GM_ROSTER_AUTH_REQUIRED: room or GM key was not verified.';
  end if;

  select coalesce(jsonb_agg(
    jsonb_build_object('id', p.id, 'display_name', p.display_name)
    order by p.created_at, p.id
  ), '[]'::jsonb)
    into v_players
    from public.dnd_players p
   where p.room_id = v_room_id
     and p.role = 'player';

  return jsonb_build_object('room_id', v_room_id, 'players', v_players);
end;
$function$;

alter function public.dnd_get_gm_player_roster_v1(text, text) owner to postgres;
revoke all on function public.dnd_get_gm_player_roster_v1(text, text) from public;
grant execute on function public.dnd_get_gm_player_roster_v1(text, text) to anon, authenticated;

commit;
-- Explicit ACL hardening: only authenticated users may execute roster RPC.
REVOKE ALL PRIVILEGES ON FUNCTION public.dnd_get_gm_player_roster_v1(text, text)
FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.dnd_get_gm_player_roster_v1(text, text)
TO authenticated;

-- ROSTER RPC SECURITY HARDENING V2
CREATE OR REPLACE FUNCTION public.dnd_get_gm_player_roster_v1(
    p_room_code text,
    p_gm_key text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog
AS $function$
DECLARE
    v_room_id uuid;
    v_players jsonb;
BEGIN
    IF auth.uid() IS NULL
       OR COALESCE((auth.jwt() ->> 'is_anonymous')::boolean, false) THEN
        RAISE EXCEPTION
            'GM_ROSTER_AUTH_REQUIRED: permanent authenticated user required.';
    END IF;

    SELECT r.id
      INTO v_room_id
      FROM public.dnd_rooms r
     WHERE r.room_code = upper(trim(p_room_code))
       AND r.gm_key = trim(p_gm_key);

    IF v_room_id IS NULL THEN
        RAISE EXCEPTION
            'GM_ROSTER_KEY_REJECTED: room or GM key was not verified.';
    END IF;

    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'id', p.id,
                'display_name', p.display_name
            )
            ORDER BY p.created_at, p.id
        ),
        '[]'::jsonb
    )
    INTO v_players
    FROM public.dnd_players p
    WHERE p.room_id = v_room_id
      AND p.role = 'player';

    RETURN jsonb_build_object(
        'room_id', v_room_id,
        'players', v_players
    );
END
$function$;

REVOKE ALL PRIVILEGES
ON FUNCTION public.dnd_get_gm_player_roster_v1(text, text)
FROM PUBLIC, anon, authenticated;

GRANT EXECUTE
ON FUNCTION public.dnd_get_gm_player_roster_v1(text, text)
TO authenticated;
