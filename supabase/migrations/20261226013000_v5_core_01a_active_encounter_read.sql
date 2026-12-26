-- CORE-01A read-only active encounter projection for GM reconnect.
-- This RPC exposes only the requested room/world/campaign encounter snapshot.

BEGIN;

CREATE OR REPLACE FUNCTION gm_combat.get_active_encounter_v1(
  p_room_id uuid,
  p_world_id uuid,
  p_campaign_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, gm_combat, gm_runtime
AS $function$
DECLARE
  v_row gm_combat.encounters%ROWTYPE;
BEGIN
  IF current_setting('request.jwt.claim.role', true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_COMBAT_OWNER_SERVICE_REQUIRED';
  END IF;

  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL THEN
    RAISE EXCEPTION 'V5_ACTIVE_ENCOUNTER_SCOPE_REQUIRED';
  END IF;

  IF NOT EXISTS (
    SELECT 1
      FROM gm_runtime.room_scopes
     WHERE room_id=p_room_id
       AND world_id=p_world_id
       AND campaign_id=p_campaign_id
  ) THEN
    RETURN jsonb_build_object(
      'status','rejected',
      'error_code','SCOPE_MISMATCH'
    );
  END IF;

  SELECT *
    INTO v_row
    FROM gm_combat.encounters
   WHERE room_id=p_room_id
     AND world_id=p_world_id
     AND campaign_id=p_campaign_id
     AND status IN ('collecting_initiative','active','paused')
   ORDER BY created_at DESC, encounter_id
   LIMIT 1;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'contract_version','GM_OWNER_RESULT_V1',
      'status','not_found',
      'room_id',p_room_id,
      'world_id',p_world_id,
      'campaign_id',p_campaign_id,
      'encounter',NULL
    );
  END IF;

  RETURN jsonb_build_object(
    'contract_version','GM_OWNER_RESULT_V1',
    'status','found',
    'room_id',v_row.room_id,
    'world_id',v_row.world_id,
    'campaign_id',v_row.campaign_id,
    'encounter',jsonb_build_object(
      'encounter_id',v_row.encounter_id,
      'status',v_row.status,
      'revision',v_row.revision,
      'roster_snapshot',v_row.roster_snapshot,
      'source_scene_revision',v_row.source_scene_revision,
      'created_by',v_row.created_by,
      'created_at',v_row.created_at,
      'updated_at',v_row.updated_at
    )
  );
END;
$function$;

ALTER FUNCTION gm_combat.get_active_encounter_v1(uuid,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_combat.get_active_encounter_v1(uuid,uuid,uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION gm_combat.get_active_encounter_v1(uuid,uuid,uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.gm_v5_get_active_encounter_v1(
  p_room_id uuid,
  p_world_id uuid,
  p_campaign_id uuid
) RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_runtime, gm_combat
AS $function$
  SELECT gm_combat.get_active_encounter_v1(p_room_id,p_world_id,p_campaign_id);
$function$;

ALTER FUNCTION public.gm_v5_get_active_encounter_v1(uuid,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_get_active_encounter_v1(uuid,uuid,uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_get_active_encounter_v1(uuid,uuid,uuid) TO service_role;

NOTIFY pgrst, 'reload schema';
COMMIT;
