-- S-02 owner API: read authoritative initiative receipts for the latest GM message.
-- This function never draws dice, consumes receipts, or mutates any row.
-- Only trusted server-side service_role callers (Combat Owner) can read this projection.

BEGIN;

CREATE OR REPLACE FUNCTION public.s02_get_gm_initiative_receipts_v1(
  p_room_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_s02
AS $function$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_message public.dnd_messages%ROWTYPE;
  v_expected_member_ids uuid[] := ARRAY[]::uuid[];
  v_results jsonb := '[]'::jsonb;
  v_missing_member_ids uuid[] := ARRAY[]::uuid[];
  v_expected_count integer := 0;
  v_received_count integer := 0;
  v_invalid_count integer := 0;
BEGIN
  IF current_setting('request.jwt.claim.role', true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'S02_SERVER_RECEIPT_READ_SERVICE_REQUIRED';
  END IF;

  IF p_room_id IS NULL THEN
    RAISE EXCEPTION 'S02_ROOM_ID_REQUIRED';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE id = p_room_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','not_found','room_id',p_room_id);
  END IF;

  SELECT * INTO v_message
    FROM public.dnd_messages
   WHERE room_id = p_room_id
     AND kind = 'gm'
   ORDER BY id DESC
   LIMIT 1;

  IF NOT FOUND OR v_message.turn_no <> v_room.turn_no - 1 THEN
    RETURN jsonb_build_object(
      'status','not_ready',
      'reason','NO_CURRENT_GM_MESSAGE',
      'room_id',p_room_id,
      'room_turn_no',v_room.turn_no,
      'gm_message_id',CASE WHEN v_message.id IS NULL THEN NULL ELSE v_message.id END
    );
  END IF;

  SELECT coalesce(
           array_agg((m.captures[1])::uuid ORDER BY m.ordinality),
           ARRAY[]::uuid[]
         )
    INTO v_expected_member_ids
    FROM regexp_matches(
      v_message.content,
      '\[\[INISIYATIF_ISTEGI:([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\]\]',
      'gi'
    ) WITH ORDINALITY AS m(captures,ordinality);

  v_expected_count := cardinality(v_expected_member_ids);

  IF v_expected_count = 0 THEN
    RETURN jsonb_build_object(
      'status','no_request',
      'reason','NO_INITIATIVE_MARKERS',
      'room_id',p_room_id,
      'gm_message_id',v_message.id,
      'room_turn_no',v_room.turn_no,
      'expected_count',0,
      'received_count',0,
      'expected_member_ids','[]'::jsonb,
      'results','[]'::jsonb
    );
  END IF;

  IF v_expected_count <> (
    SELECT count(DISTINCT expected_member_id)
      FROM unnest(v_expected_member_ids) AS x(expected_member_id)
  ) THEN
    RETURN jsonb_build_object(
      'status','rejected',
      'error_code','DUPLICATE_INITIATIVE_MARKER',
      'room_id',p_room_id,
      'gm_message_id',v_message.id,
      'expected_member_ids',to_jsonb(v_expected_member_ids)
    );
  END IF;

  IF EXISTS (
    SELECT 1
      FROM unnest(v_expected_member_ids) AS x(expected_member_id)
      LEFT JOIN public.dnd_players p
        ON p.id = x.expected_member_id
       AND p.room_id = p_room_id
       AND p.role = 'player'
     WHERE p.id IS NULL
  ) THEN
    RETURN jsonb_build_object(
      'status','rejected',
      'error_code','INITIATIVE_MARKER_PLAYER_NOT_IN_ROOM',
      'room_id',p_room_id,
      'gm_message_id',v_message.id,
      'expected_member_ids',to_jsonb(v_expected_member_ids)
    );
  END IF;

  SELECT count(*)::integer
    INTO v_invalid_count
    FROM gm_s02.roll_requests rr
   WHERE rr.room_id = p_room_id
     AND rr.gm_message_id = v_message.id
     AND rr.request_kind = 'initiative'
     AND (
       rr.marker_index < 0
       OR rr.marker_index >= v_expected_count
       OR v_expected_member_ids[rr.marker_index + 1] IS DISTINCT FROM rr.member_id
       OR NOT EXISTS (
         SELECT 1
           FROM gm_s02.receipts r
           JOIN gm_s02.permits p
             ON p.id = r.permit_id
           JOIN gm_s02.bindings b
             ON b.room_id = r.room_id
            AND b.member_id = r.member_id
          WHERE r.permit_id = rr.permit_id AND rr.rpc_result->>'receipt_id' = r.id::text
            AND r.permit_id = rr.permit_id
            AND r.room_id = rr.room_id
            AND r.member_id = rr.member_id
            AND r.action_id = p.action_id
            AND r.turn_no = v_room.turn_no
            AND r.consumed_at IS NOT NULL
            AND p.revoked_at IS NULL
            AND p.room_id = r.room_id
            AND p.member_id = r.member_id
            AND p.turn_no = v_room.turn_no
            AND p.ability = 'dex'
            AND p.skill IS NULL
            AND p.mode = 'normal'
            AND p.sheet_revision = b.revision
            AND b.approved_revision = b.revision
            AND b.approved_sheet IS NOT NULL
            AND rr.rpc_result->>'request_kind' = 'initiative'
            AND rr.rpc_result->>'gm_message_id' = v_message.id::text
            AND rr.rpc_result->>'marker_index' = rr.marker_index::text
            AND rr.rpc_result->>'action_id' = p.action_id::text
            AND r.result->>'ability' = 'dex'
            AND coalesce(r.result->>'skill','') = ''
            AND coalesce(r.result->>'mode','normal') = 'normal'
            AND coalesce(r.result->>'natural','') ~ '^[0-9]{1,2}$'
            AND (r.result->>'natural')::integer BETWEEN 1 AND 20
            AND coalesce(r.result->>'total','') ~ '^-?[0-9]{1,3}$'
            AND coalesce(r.result->>'modifier','') ~ '^-?[0-9]{1,3}$'
       )
     );

  IF v_invalid_count > 0 THEN
    RETURN jsonb_build_object(
      'status','rejected',
      'error_code','INVALID_S02_INITIATIVE_RECEIPT',
      'room_id',p_room_id,
      'gm_message_id',v_message.id,
      'invalid_receipt_count',v_invalid_count
    );
  END IF;

  SELECT coalesce(
           jsonb_agg(
             jsonb_build_object(
               'member_id',rr.member_id,
               'marker_index',rr.marker_index,
               'receipt_id',r.id,
               'action_id',r.action_id,
               'initiative_total',(r.result->>'total')::integer,
               'natural',(r.result->>'natural')::integer,
               'dex_modifier',(r.result->>'modifier')::integer,
                'dex_score',(b.approved_sheet #>> '{abilityScores,dex}')::integer,
               'dice',r.result->'dice',
               'turn_no',r.turn_no,
               'sheet_revision',p.sheet_revision
             )
             ORDER BY rr.marker_index
           ),
           '[]'::jsonb
         ),
         count(*)::integer
    INTO v_results,v_received_count
    FROM gm_s02.roll_requests rr
    JOIN gm_s02.receipts r
      ON r.permit_id = rr.permit_id AND rr.rpc_result->>'receipt_id' = r.id::text
     AND r.permit_id = rr.permit_id
     AND r.room_id = rr.room_id
     AND r.member_id = rr.member_id
    JOIN gm_s02.permits p
      ON p.id = r.permit_id
     AND p.action_id = r.action_id
    JOIN gm_s02.bindings b
      ON b.room_id = r.room_id
     AND b.member_id = r.member_id
   WHERE rr.room_id = p_room_id
     AND rr.gm_message_id = v_message.id
     AND rr.request_kind = 'initiative'
     AND rr.marker_index BETWEEN 0 AND v_expected_count - 1
     AND v_expected_member_ids[rr.marker_index + 1] = rr.member_id
     AND rr.rpc_result->>'request_kind' = 'initiative'
     AND rr.rpc_result->>'gm_message_id' = v_message.id::text
     AND rr.rpc_result->>'marker_index' = rr.marker_index::text
     AND rr.rpc_result->>'action_id' = p.action_id::text
     AND r.turn_no = v_room.turn_no
     AND r.consumed_at IS NOT NULL
     AND p.revoked_at IS NULL
     AND p.turn_no = v_room.turn_no
     AND p.ability = 'dex'
     AND p.skill IS NULL
     AND p.mode = 'normal'
     AND p.sheet_revision = b.revision
     AND b.approved_revision = b.revision
     AND b.approved_sheet IS NOT NULL
     AND r.result->>'ability' = 'dex'
     AND coalesce(r.result->>'skill','') = ''
     AND coalesce(r.result->>'mode','normal') = 'normal'
     AND (r.result->>'natural')::integer BETWEEN 1 AND 20;

  SELECT coalesce(array_agg(expected_member_id ORDER BY ordinal),ARRAY[]::uuid[])
    INTO v_missing_member_ids
    FROM unnest(v_expected_member_ids) WITH ORDINALITY AS expected(expected_member_id,ordinal)
   WHERE NOT EXISTS (
     SELECT 1
       FROM gm_s02.roll_requests rr
       JOIN gm_s02.receipts r
         ON r.permit_id = rr.permit_id AND rr.rpc_result->>'receipt_id' = r.id::text
        AND r.permit_id = rr.permit_id
       JOIN gm_s02.permits p ON p.id = r.permit_id
       JOIN gm_s02.bindings b ON b.room_id=r.room_id AND b.member_id=r.member_id
      WHERE rr.room_id = p_room_id
        AND rr.gm_message_id = v_message.id
        AND rr.request_kind = 'initiative'
        AND rr.member_id = expected.expected_member_id
        AND rr.marker_index = expected.ordinal - 1
        AND rr.rpc_result->>'request_kind' = 'initiative'
        AND rr.rpc_result->>'gm_message_id' = v_message.id::text
        AND rr.rpc_result->>'marker_index' = rr.marker_index::text
        AND rr.rpc_result->>'action_id' = p.action_id::text
        AND r.action_id = p.action_id
        AND r.turn_no = v_room.turn_no
        AND r.consumed_at IS NOT NULL
        AND p.revoked_at IS NULL
        AND p.turn_no = v_room.turn_no
        AND p.ability = 'dex'
        AND p.skill IS NULL
        AND p.mode = 'normal'
        AND p.sheet_revision = b.revision
        AND b.approved_revision = b.revision
        AND b.approved_sheet IS NOT NULL
        AND r.result->>'ability' = 'dex'
        AND coalesce(r.result->>'skill','') = ''
        AND coalesce(r.result->>'mode','normal') = 'normal'
        AND (r.result->>'natural')::integer BETWEEN 1 AND 20
        AND (r.result->>'total') ~ '^-?[0-9]{1,3}$'
        AND (r.result->>'modifier') ~ '^-?[0-9]{1,3}$'
   );

  RETURN jsonb_build_object(
    'status',CASE WHEN cardinality(v_missing_member_ids)=0 THEN 'ready' ELSE 'pending' END,
    'room_id',p_room_id,
    'gm_message_id',v_message.id,
    'gm_message_turn_no',v_message.turn_no,
    'room_turn_no',v_room.turn_no,
    'expected_count',v_expected_count,
    'received_count',v_received_count,
    'expected_member_ids',to_jsonb(v_expected_member_ids),
    'missing_member_ids',to_jsonb(v_missing_member_ids),
    'results',v_results
  );
END;
$function$;

ALTER FUNCTION public.s02_get_gm_initiative_receipts_v1(uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_get_gm_initiative_receipts_v1(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.s02_get_gm_initiative_receipts_v1(uuid) TO service_role;

NOTIFY pgrst, 'reload schema';
COMMIT;
