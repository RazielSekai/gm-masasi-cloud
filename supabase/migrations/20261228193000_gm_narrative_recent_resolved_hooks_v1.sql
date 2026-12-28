-- Keep a bounded per-turn resolution snapshot separate from the cumulative hook archive.
-- The narrator uses this one-turn snapshot to avoid immediately reopening resolved topics.
-- Existing resolved_hooks remains historical and is intentionally not backfilled.
BEGIN;

ALTER TABLE public.narrative_session_state
  ADD COLUMN IF NOT EXISTS last_resolved_hooks jsonb NOT NULL DEFAULT '[]'::jsonb;

DO $constraint$
BEGIN
  IF NOT EXISTS (
    SELECT 1
      FROM pg_constraint
     WHERE conrelid = 'public.narrative_session_state'::regclass
       AND conname = 'narrative_session_state_last_resolved_hooks_array'
  ) THEN
    ALTER TABLE public.narrative_session_state
      ADD CONSTRAINT narrative_session_state_last_resolved_hooks_array
      CHECK (jsonb_typeof(last_resolved_hooks) = 'array');
  END IF;
END;
$constraint$;

-- The canonical writer already validates NE V2 resolved_hooks as <=2 strings,
-- then stores the cumulative union in resolved_hooks. Add a separate assignment
-- from the current accepted NE payload; leave the historical union untouched.
DO $writer$
DECLARE
  v_definition text;
  v_needle text := $needle$           active_hooks=v_ne->'active_hooks',$needle$;
  v_replacement text := $replacement$           active_hooks=v_ne->'active_hooks',
           last_resolved_hooks=v_ne->'resolved_hooks',$replacement$;
  v_proc regprocedure := to_regprocedure('public.dnd_apply_gm_update_v4(text,text,text,jsonb,text)');
BEGIN
  IF v_proc IS NULL THEN
    RAISE EXCEPTION 'RECENT_RESOLVED_HOOKS_WRITER_NOT_FOUND';
  END IF;

  v_definition := pg_get_functiondef(v_proc);
  IF position(v_replacement IN v_definition) = 0 THEN
    IF position(v_needle IN v_definition) = 0 THEN
      RAISE EXCEPTION 'RECENT_RESOLVED_HOOKS_WRITER_PATCH_POINT_NOT_FOUND';
    END IF;
    v_definition := replace(v_definition, v_needle, v_replacement);
    EXECUTE v_definition;
  END IF;
END;
$writer$;

-- The late narrative retry re-enters V4 after the mechanical receipt was stored.
-- Write the per-turn snapshot only when this retry actually applies NE. A stale replay
-- must never roll a newer turn's snapshot backwards.
CREATE OR REPLACE FUNCTION public.dnd_apply_gm_update_v4_narrative_retry_v1(
  p_room_code text,
  p_gm_key text,
  p_request_id uuid,
  p_narrative text,
  p_ne jsonb
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public','pg_temp'
AS $function$
DECLARE
  v_room_id uuid;
  v_mechanical_payload jsonb;
  v_stored_narrative text;
  v_update jsonb;
  v_result jsonb;
BEGIN
  SELECT id INTO v_room_id
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_room_code)) AND gm_key=trim(p_gm_key)
   FOR UPDATE;
  IF v_room_id IS NULL THEN
    RAISE EXCEPTION 'NE_AUTH_REQUIRED: Oda veya GM anahtarı doğrulanamadı.';
  END IF;

  SELECT mechanical_payload INTO v_mechanical_payload
    FROM public.dnd_gm_update_v4_receipts
   WHERE room_id=v_room_id AND request_id=p_request_id
   FOR UPDATE;
  IF NOT FOUND OR v_mechanical_payload IS NULL THEN
    RAISE EXCEPTION 'Anlatı yeniden denemesi için saklanmış mekanik receipt bulunamadı.';
  END IF;

  v_stored_narrative:=v_mechanical_payload->>'narrative';
  IF public.dnd_strip_auto_roll_markers_a1632(v_stored_narrative)
       IS DISTINCT FROM btrim(coalesce(p_narrative,'')) THEN
    RAISE EXCEPTION 'Anlatı metni ilk mekanik istekteki metinle aynı değil; yalnızca ne düzeltmesi yeniden denenebilir.';
  END IF;

  v_update:=v_mechanical_payload || jsonb_build_object('ne',p_ne);
  v_result:=public.dnd_apply_gm_update_v4(
    p_room_code,
    p_gm_key,
    public.dnd_strip_auto_roll_markers_a1632(v_stored_narrative),
    v_update,
    NULL
  );

  IF v_result->>'narrative_status'='applied' THEN
    UPDATE public.narrative_session_state
       SET last_resolved_hooks=coalesce(p_ne->'resolved_hooks','[]'::jsonb)
     WHERE room_id=v_room_id;
  END IF;

  RETURN v_result;
END;
$function$;

ALTER FUNCTION public.dnd_apply_gm_update_v4_narrative_retry_v1(text,text,uuid,text,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.dnd_apply_gm_update_v4_narrative_retry_v1(text,text,uuid,text,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.dnd_apply_gm_update_v4_narrative_retry_v1(text,text,uuid,text,jsonb) TO anon,authenticated;

-- Preserve the read-only GM Context contract and expose the per-turn snapshot.
DO $reader$
DECLARE
  v_definition text;
  v_needle text := $needle$      'active_hooks',coalesce(v_session.active_hooks,'[]'::jsonb),'resolved_hooks',coalesce(v_session.resolved_hooks,'[]'::jsonb)),$needle$;
  v_replacement text := $replacement$      'active_hooks',coalesce(v_session.active_hooks,'[]'::jsonb),'last_resolved_hooks',coalesce(v_session.last_resolved_hooks,'[]'::jsonb),'resolved_hooks',coalesce(v_session.resolved_hooks,'[]'::jsonb)),$replacement$;
  v_proc regprocedure := to_regprocedure('public.dnd_get_narrative_context_read_v1(text,text,text[])');
BEGIN
  IF v_proc IS NULL THEN
    RAISE EXCEPTION 'RECENT_RESOLVED_HOOKS_READ_RPC_NOT_FOUND';
  END IF;

  v_definition := pg_get_functiondef(v_proc);
  IF position(v_replacement IN v_definition) = 0 THEN
    IF position(v_needle IN v_definition) = 0 THEN
      RAISE EXCEPTION 'RECENT_RESOLVED_HOOKS_READ_RPC_PATCH_POINT_NOT_FOUND';
    END IF;
    v_definition := replace(v_definition, v_needle, v_replacement);
    EXECUTE v_definition;
  END IF;
END;
$reader$;

COMMENT ON COLUMN public.narrative_session_state.last_resolved_hooks IS
  'Resolved hook list from the most recently accepted NE V2 turn; distinct from the cumulative resolved_hooks archive.';

NOTIFY pgrst, 'reload schema';
COMMIT;
