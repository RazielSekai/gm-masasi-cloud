-- Gemini GM Orchestrator: secure, minimal player roster RPC.
-- The deployed gm-orchestrator calls this endpoint before building player context.
-- Return only player ids and display names; never expose character or private state.

BEGIN;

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

ALTER FUNCTION public.dnd_get_gm_player_roster_v1(text, text) OWNER TO postgres;

REVOKE ALL PRIVILEGES
  ON FUNCTION public.dnd_get_gm_player_roster_v1(text, text)
  FROM PUBLIC, anon, authenticated;

GRANT EXECUTE
  ON FUNCTION public.dnd_get_gm_player_roster_v1(text, text)
  TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
