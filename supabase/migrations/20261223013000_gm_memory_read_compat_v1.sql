CREATE OR REPLACE FUNCTION public.dnd_get_gm_memory_v1(
  p_room_code text,
  p_gm_key text
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO pg_catalog, public
AS $function$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_revision integer := 0;
BEGIN
  SELECT * INTO v_room
  FROM public.dnd_rooms
  WHERE room_code = upper(trim(p_room_code))
    AND gm_key = trim(p_gm_key);

  IF v_room.id IS NULL THEN
    RAISE EXCEPTION 'GM_MEMORY_AUTH_REQUIRED: room or GM key was not verified.';
  END IF;

  IF coalesce(v_room.gm_memory->>'revision','') ~ '^[0-9]+$' THEN
    v_revision := (v_room.gm_memory->>'revision')::integer;
  END IF;

  RETURN jsonb_build_object(
    'room_id',v_room.id,
    'room_code',v_room.room_code,
    'turn_no',v_room.turn_no,
    'memory_revision',v_revision,
    'world_state',v_room.world_state,
    'gm_memory',coalesce(v_room.gm_memory,'{}'::jsonb)
  );
END;
$function$;

ALTER FUNCTION public.dnd_get_gm_memory_v1(text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.dnd_get_gm_memory_v1(text,text)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.dnd_get_gm_memory_v1(text,text)
  TO authenticated;

NOTIFY pgrst, 'reload schema';