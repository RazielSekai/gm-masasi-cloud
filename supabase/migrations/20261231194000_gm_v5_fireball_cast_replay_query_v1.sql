BEGIN;

CREATE OR REPLACE FUNCTION public.gm_v5_get_fireball_cast_replay_v1(
  p_room_id uuid,
  p_s02_receipt_id uuid,
  p_operation_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02
AS $fn$
DECLARE
  v_parent gm_s02.receipts%ROWTYPE;
  v_result jsonb;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIREBALL_REPLAY_SERVICE_REQUIRED');
  END IF;

  IF p_room_id IS NULL OR p_s02_receipt_id IS NULL OR p_operation_id IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIREBALL_REPLAY_SCOPE_INVALID');
  END IF;

  SELECT * INTO v_parent
    FROM gm_s02.receipts
   WHERE id=p_s02_receipt_id
     AND room_id=p_room_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','not_found','error_code','FIREBALL_REPLAY_RECEIPT_NOT_FOUND');
  END IF;

  IF v_parent.action_id IS DISTINCT FROM p_operation_id
     OR v_parent.result->>'spell_id' IS DISTINCT FROM 'fireball' THEN
    RETURN jsonb_build_object('status','conflict','error_code','FIREBALL_REPLAY_RECEIPT_BINDING_MISMATCH');
  END IF;

  IF v_parent.spell_cast_applied_at IS NULL THEN
    RETURN jsonb_build_object('status','not_found','error_code','FIREBALL_REPLAY_NOT_COMMITTED');
  END IF;

  IF v_parent.spell_cast_operation_id IS DISTINCT FROM p_operation_id
     OR coalesce(v_parent.spell_cast_request_digest,'') !~ '^sha256:[0-9a-f]{64}$'
     OR jsonb_typeof(v_parent.spell_cast_apply_result) IS DISTINCT FROM 'object' THEN
    RETURN jsonb_build_object('status','conflict','error_code','FIREBALL_REPLAY_COMMITTED_STATE_INVALID');
  END IF;

  v_result:=v_parent.spell_cast_apply_result||jsonb_build_object(
    'save_receipt_id',p_s02_receipt_id,
    'target_actor_ids',coalesce(v_parent.result->'target_actor_ids','[]'::jsonb),
    'target_save_results',coalesce(v_parent.result->'target_results','[]'::jsonb),
    'replayed',true
  );

  RETURN jsonb_build_object(
    'status','duplicate',
    'operation_id',p_operation_id,
    'spell_id','fireball',
    'slot_level',coalesce((v_parent.result->>'slot_level')::integer,3),
    'result',v_result
  );
END;
$fn$;

ALTER FUNCTION public.gm_v5_get_fireball_cast_replay_v1(uuid,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_get_fireball_cast_replay_v1(uuid,uuid,uuid)
  FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_get_fireball_cast_replay_v1(uuid,uuid,uuid)
  TO service_role;

NOTIFY pgrst,'reload schema';
COMMIT;
