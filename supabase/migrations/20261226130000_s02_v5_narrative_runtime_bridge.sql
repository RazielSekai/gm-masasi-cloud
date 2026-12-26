-- S-02 to V5 Narrative Runtime bridge.
-- Public RPC reveals only the caller's own room/member binding.
-- Privileged RPC returns the room GM key only to trusted server-role Edge Functions.
BEGIN;

CREATE OR REPLACE FUNCTION public.s02_get_runtime_membership_v1(
  p_code text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog'
AS $function$
DECLARE
  v_room public.dnd_rooms;
  v_member uuid;
BEGIN
  v_room := gm_s02.room(p_code);
  v_member := gm_s02.member(v_room.id);

  RETURN jsonb_build_object(
    'room_id',v_room.id,
    'room_code',v_room.room_code,
    'member_id',v_member,
    'role','player'
  );
END;
$function$;

ALTER FUNCTION public.s02_get_runtime_membership_v1(text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_get_runtime_membership_v1(text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_get_runtime_membership_v1(text) TO authenticated;

CREATE OR REPLACE FUNCTION public.s02_get_runtime_room_context_v1(
  p_code text,
  p_user_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog'
AS $function$
DECLARE
  v_room public.dnd_rooms;
  v_member uuid;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    RAISE EXCEPTION 'S02_RUNTIME_SERVER_ROLE_REQUIRED';
  END IF;
  IF p_user_id IS NULL THEN
    RAISE EXCEPTION 'S02_RUNTIME_USER_REQUIRED';
  END IF;

  SELECT r.*
    INTO v_room
    FROM public.dnd_rooms r
   WHERE r.room_code=upper(btrim(coalesce(p_code,'')))
     AND EXISTS(
       SELECT 1
         FROM gm_s02.bindings b
         JOIN public.dnd_players p
           ON p.id=b.member_id
          AND p.room_id=r.id
          AND p.role='player'
        WHERE b.room_id=r.id
          AND b.user_id=p_user_id
     );

  IF v_room.id IS NULL THEN
    RETURN jsonb_build_object('status','not_a_room_member');
  END IF;

  SELECT b.member_id
    INTO v_member
    FROM gm_s02.bindings b
    JOIN public.dnd_players p
      ON p.id=b.member_id
     AND p.room_id=b.room_id
     AND p.role='player'
   WHERE b.room_id=v_room.id
     AND b.user_id=p_user_id;

  RETURN jsonb_build_object(
    'status','ok',
    'room_id',v_room.id,
    'room_code',v_room.room_code,
    'member_id',v_member,
    'user_id',p_user_id,
    'gm_key',v_room.gm_key,
    'turn_no',v_room.turn_no
  );
END;
$function$;

ALTER FUNCTION public.s02_get_runtime_room_context_v1(text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_get_runtime_room_context_v1(text,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.s02_get_runtime_room_context_v1(text,uuid) TO service_role;

-- The internal Runtime/Orchestrator and GM Context use a narrow allowlist
-- of room-key-validated GM RPCs under service_role. No table privileges are granted.
DO $bridge_acl$
DECLARE
  v_function record;
BEGIN
  FOR v_function IN
    SELECT p.oid::regprocedure AS signature
      FROM pg_proc p
      JOIN pg_namespace n ON n.oid=p.pronamespace
     WHERE n.nspname='public'
       AND p.proname = ANY(ARRAY[
         'dnd_get_gm_memory_v1',
         'dnd_get_gm_player_roster_v1',
         'dnd_get_narrative_context_read_v1',
         'dnd_search_gm_memory_archive_v1',
         'dnd_search_gm_story_archive_v1',
         'dnd_get_gm_narrative_batch_v4',
         'dnd_record_memory_shadow_v1',
         'dnd_apply_gm_update_v4',
         'dnd_get_gm_update_v4_receipt_status_v1'
       ])
  LOOP
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role',v_function.signature);
  END LOOP;
END;
$bridge_acl$;

COMMIT;
