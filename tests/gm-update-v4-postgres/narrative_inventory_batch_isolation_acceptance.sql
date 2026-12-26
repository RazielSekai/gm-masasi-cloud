-- Isolated PostgreSQL acceptance for the V4 standard/narrative inventory lease split.
DO $batch_isolation$
DECLARE
  v_room_code text := 'GME2E01';
  v_gm_key text := 'fixture-gm-key-not-a-secret';
  v_cursor_before bigint;
  v_cursor_after bigint;
  v_standard_one jsonb;
  v_narrative jsonb;
  v_standard_two jsonb;
  v_standard_one_id uuid;
  v_narrative_id uuid;
  v_standard_two_id uuid;
BEGIN
  SELECT coalesce(max(c.last_seq),0) INTO v_cursor_before
  FROM public.dnd_gm_inventory_cursors c
  JOIN public.dnd_rooms r ON r.id=c.room_id
  WHERE r.room_code=v_room_code;

  v_standard_one := public.dnd_get_gm_inventory_delta_v4(v_room_code,v_gm_key,false);
  v_standard_one_id := (v_standard_one->>'batch_id')::uuid;

  v_narrative := public.dnd_get_gm_narrative_batch_v4(v_room_code,v_gm_key);
  v_narrative_id := (v_narrative->>'batch_id')::uuid;

  IF v_narrative->>'batch_kind' <> 'narrative'
     OR jsonb_array_length(v_narrative->'events') <> 0
     OR (v_narrative->>'event_count')::integer <> 0 THEN
    RAISE EXCEPTION 'NARRATIVE_BATCH_CONTRACT_INVALID: %',v_narrative;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.dnd_gm_inventory_batches
    WHERE batch_id=v_standard_one_id AND batch_kind='standard'
      AND superseded_at IS NULL AND consumed_at IS NULL
  ) THEN
    RAISE EXCEPTION 'NARRATIVE_BATCH_INVALIDATED_STANDARD_BATCH';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.dnd_gm_inventory_batches
    WHERE batch_id=v_narrative_id AND batch_kind='narrative'
      AND superseded_at IS NULL AND consumed_at IS NULL
  ) THEN
    RAISE EXCEPTION 'NARRATIVE_BATCH_NOT_ACTIVE';
  END IF;

  SELECT coalesce(max(c.last_seq),0) INTO v_cursor_after
  FROM public.dnd_gm_inventory_cursors c
  JOIN public.dnd_rooms r ON r.id=c.room_id
  WHERE r.room_code=v_room_code;
  IF v_cursor_after IS DISTINCT FROM v_cursor_before THEN
    RAISE EXCEPTION 'NARRATIVE_BATCH_ADVANCED_INVENTORY_CURSOR';
  END IF;

  v_standard_two := public.dnd_get_gm_inventory_delta_v4(v_room_code,v_gm_key,false);
  v_standard_two_id := (v_standard_two->>'batch_id')::uuid;

  IF NOT EXISTS (
    SELECT 1 FROM public.dnd_gm_inventory_batches
    WHERE batch_id=v_standard_one_id AND batch_kind='standard'
      AND superseded_at IS NOT NULL AND consumed_at IS NULL
  ) THEN
    RAISE EXCEPTION 'NEW_STANDARD_BATCH_DID_NOT_SUPERSEDE_OLD_STANDARD_BATCH';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.dnd_gm_inventory_batches
    WHERE batch_id=v_standard_two_id AND batch_kind='standard'
      AND superseded_at IS NULL AND consumed_at IS NULL
  ) THEN
    RAISE EXCEPTION 'NEW_STANDARD_BATCH_NOT_ACTIVE';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.dnd_gm_inventory_batches
    WHERE batch_id=v_narrative_id AND batch_kind='narrative'
      AND superseded_at IS NULL AND consumed_at IS NULL
  ) THEN
    RAISE EXCEPTION 'NEW_STANDARD_BATCH_INVALIDATED_NARRATIVE_BATCH';
  END IF;

  RAISE NOTICE 'PASS: narrator leases neither supersede standard leases nor advance the inventory cursor; new standard leases supersede only prior standard leases.';
END
$batch_isolation$;
