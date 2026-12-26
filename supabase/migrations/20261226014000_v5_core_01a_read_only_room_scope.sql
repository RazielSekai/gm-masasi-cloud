-- CORE-01A read-only room scope lookup for query commands.
-- Unlike ensure_room_scope_v1, this function never creates or updates a scope row.

BEGIN;

CREATE OR REPLACE FUNCTION gm_runtime.get_room_scope_v1(
  p_room_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, gm_runtime
AS $function$
DECLARE
  v_scope gm_runtime.room_scopes%ROWTYPE;
BEGIN
  IF current_setting('request.jwt.claim.role', true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_RUNTIME_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL THEN RAISE EXCEPTION 'V5_ROOM_ID_REQUIRED'; END IF;

  SELECT * INTO v_scope
    FROM gm_runtime.room_scopes
   WHERE room_id=p_room_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','not_found','room_id',p_room_id);
  END IF;

  RETURN jsonb_build_object(
    'status','found',
    'room_id',v_scope.room_id,
    'world_id',v_scope.world_id,
    'campaign_id',v_scope.campaign_id,
    'scope_source',v_scope.scope_source,
    'scope_status',v_scope.scope_status
  );
END;
$function$;

ALTER FUNCTION gm_runtime.get_room_scope_v1(uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_runtime.get_room_scope_v1(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION gm_runtime.get_room_scope_v1(uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.gm_v5_get_room_scope_v1(
  p_room_id uuid
) RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_runtime
AS $function$
  SELECT gm_runtime.get_room_scope_v1(p_room_id);
$function$;

ALTER FUNCTION public.gm_v5_get_room_scope_v1(uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_get_room_scope_v1(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_get_room_scope_v1(uuid) TO service_role;

NOTIFY pgrst, 'reload schema';
COMMIT;
