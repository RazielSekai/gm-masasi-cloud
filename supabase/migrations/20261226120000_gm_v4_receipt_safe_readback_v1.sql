-- V4 narrative operation idempotency: expose only the already committed player-facing narrative.
-- Never return the full mechanical payload, private memory, or NPC profile data.
BEGIN;

CREATE OR REPLACE FUNCTION public.dnd_get_gm_update_v4_receipt_status_v1(
  p_room_code text,
  p_gm_key text,
  p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public','pg_temp'
AS $function$
DECLARE
  v_room_id uuid;
  v_narrative text;
  v_turn integer;
  v_base_revision integer;
  v_narrative_applied boolean := false;
BEGIN
  IF p_request_id IS NULL THEN
    RAISE EXCEPTION 'V4_RECEIPT_REQUEST_ID_REQUIRED';
  END IF;

  SELECT id INTO v_room_id
    FROM public.dnd_rooms
   WHERE room_code=upper(btrim(coalesce(p_room_code,'')))
     AND gm_key=btrim(coalesce(p_gm_key,''));
  IF v_room_id IS NULL THEN
    RAISE EXCEPTION 'NE_AUTH_REQUIRED: Oda veya GM anahtarı doğrulanamadı.';
  END IF;

  SELECT
    r.mechanical_payload->>'narrative',
    r.accepted_turn_no,
    CASE
      WHEN coalesce(r.mechanical_payload->>'base_revision','') ~ '^[0-9]+$'
      THEN (r.mechanical_payload->>'base_revision')::integer + 1
      ELSE NULL
    END
    INTO v_narrative,v_turn,v_base_revision
    FROM public.dnd_gm_update_v4_receipts r
   WHERE r.room_id=v_room_id
     AND r.request_id=p_request_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('found',false,'request_id',p_request_id);
  END IF;

  IF v_narrative IS NULL OR btrim(v_narrative)='' THEN
    RETURN jsonb_build_object(
      'found',true,'replayable',false,'request_id',p_request_id,
      'reason','COMMITTED_RECEIPT_WITHOUT_NARRATIVE'
    );
  END IF;

  SELECT EXISTS(
    SELECT 1 FROM public.narrative_receipts nr
     WHERE nr.room_id=v_room_id
       AND nr.request_id=p_request_id
  ) INTO v_narrative_applied;

  RETURN jsonb_build_object(
    'found',true,
    'replayable',true,
    'request_id',p_request_id,
    'narrative',v_narrative,
    'mechanical_status','replayed',
    'narrative_status',CASE WHEN v_narrative_applied THEN 'applied' ELSE 'not_recorded' END,
    'turn',v_turn,
    'memory_revision',v_base_revision
  );
END;
$function$;

ALTER FUNCTION public.dnd_get_gm_update_v4_receipt_status_v1(text,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.dnd_get_gm_update_v4_receipt_status_v1(text,text,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.dnd_get_gm_update_v4_receipt_status_v1(text,text,uuid) TO anon,authenticated;

COMMIT;
