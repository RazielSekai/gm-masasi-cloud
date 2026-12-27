-- Read-only projection of consumed S-02 check receipts that the GM has not
-- yet acknowledged in the same durable GM_UPDATE_V4 memory transaction.
BEGIN;

CREATE OR REPLACE FUNCTION public.dnd_get_gm_pending_roll_outcomes_v1(
  p_room_code text,
  p_gm_key text,
  p_limit integer DEFAULT 8
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'gm_s02', 'pg_temp'
AS $function$
DECLARE
  v_room_id uuid;
  v_turn_no integer;
  v_memory jsonb;
  v_outcomes jsonb := '[]'::jsonb;
BEGIN
  IF coalesce(auth.jwt()->>'role','') NOT IN ('authenticated','service_role')
     OR coalesce(auth.jwt()->>'is_anonymous','false')='true' THEN
    RAISE EXCEPTION 'GM_ROLL_CONTEXT_AUTH_REQUIRED';
  END IF;

  IF p_limit IS NULL OR p_limit < 1 OR p_limit > 8 THEN
    RAISE EXCEPTION 'GM_ROLL_CONTEXT_LIMIT_INVALID';
  END IF;

  SELECT id,turn_no,gm_memory
    INTO v_room_id,v_turn_no,v_memory
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_room_code))
     AND gm_key=trim(p_gm_key);

  IF v_room_id IS NULL THEN
    RAISE EXCEPTION 'NE_AUTH_REQUIRED: Oda veya GM anahtarı doğrulanamadı.';
  END IF;

  SELECT coalesce(jsonb_agg(q.payload ORDER BY q.consumed_at DESC),'[]'::jsonb)
    INTO v_outcomes
    FROM (
      SELECT
        r.consumed_at,
        jsonb_build_object(
          'receipt_id',r.id,
          'player_id',r.member_id,
          'turn_no',r.turn_no,
          'request_kind',rr.request_kind,
          'gm_message_id',rr.gm_message_id,
          'marker_index',rr.marker_index,
          'result',jsonb_build_object(
            'ability',x.result->>'ability',
            'skill',x.result->'skill',
            'dc',(x.result->>'dc')::integer,
            'natural',CASE WHEN coalesce(x.result->>'natural','') ~ '^-?[0-9]+$' THEN (x.result->>'natural')::integer ELSE NULL END,
            'modifier',CASE WHEN coalesce(x.result->>'modifier','') ~ '^-?[0-9]+$' THEN (x.result->>'modifier')::integer ELSE NULL END,
            'total',(x.result->>'total')::integer,
            'success',(x.result->>'total')::integer >= (x.result->>'dc')::integer,
            'roll_message',x.result->>'roll_message'
          ),
          'gm_prompt',left(coalesce(gm.content,''),4000)
        ) AS payload
      FROM gm_s02.roll_requests rr
      JOIN gm_s02.receipts r
        ON r.permit_id=rr.permit_id
       AND r.room_id=rr.room_id
       AND r.member_id=rr.member_id
      CROSS JOIN LATERAL (SELECT rr.rpc_result->'result' AS result) x
      LEFT JOIN public.dnd_messages gm
        ON gm.id=rr.gm_message_id
       AND gm.room_id=rr.room_id
       AND gm.kind='gm'
      WHERE rr.room_id=v_room_id
        AND rr.request_kind='check'
        AND r.consumed_at IS NOT NULL
        -- Only the latest consumed check turn per player can be pending. Older
        -- receipts belong to completed narrative turns and must not replay.
        AND r.turn_no = (
          SELECT max(r_latest.turn_no)
            FROM gm_s02.roll_requests rr_latest
            JOIN gm_s02.receipts r_latest
              ON r_latest.permit_id=rr_latest.permit_id
             AND r_latest.room_id=rr_latest.room_id
             AND r_latest.member_id=rr_latest.member_id
           WHERE rr_latest.room_id=rr.room_id
             AND rr_latest.member_id=rr.member_id
             AND rr_latest.request_kind='check'
             AND r_latest.consumed_at IS NOT NULL
        )
        AND jsonb_typeof(x.result)='object'
        AND coalesce(x.result->>'ability','') IN ('str','dex','con','int','wis','cha')
        AND coalesce(x.result->>'dc','') ~ '^[0-9]+$'
        AND coalesce(x.result->>'total','') ~ '^-?[0-9]+$'
        AND NOT EXISTS (
          SELECT 1
            FROM jsonb_array_elements(
              CASE WHEN jsonb_typeof(v_memory->'decisions')='array'
                   THEN v_memory->'decisions' ELSE '[]'::jsonb END
            ) decision(value)
           WHERE decision.value->>'kind'='s02_roll_resolution'
             AND decision.value->>'receipt_id'=r.id::text
        )
      ORDER BY r.consumed_at DESC
      LIMIT p_limit
    ) q;

  RETURN jsonb_build_object(
    'room_id',v_room_id,
    'turn_no',v_turn_no,
    'outcomes',coalesce(v_outcomes,'[]'::jsonb)
  );
END;
$function$;

ALTER FUNCTION public.dnd_get_gm_pending_roll_outcomes_v1(text,text,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.dnd_get_gm_pending_roll_outcomes_v1(text,text,integer)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.dnd_get_gm_pending_roll_outcomes_v1(text,text,integer)
  TO authenticated, service_role;

COMMENT ON FUNCTION public.dnd_get_gm_pending_roll_outcomes_v1(text,text,integer)
  IS 'Read-only GM-authenticated projection of consumed S-02 ability-check receipts not yet acknowledged by a committed V4 decision record.';

NOTIFY pgrst, 'reload schema';
COMMIT;
