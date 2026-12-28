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

-- Recreate the canonical read-only GM Context RPC explicitly.
-- This avoids brittle pg_get_functiondef text matching across PostgreSQL formatting.
CREATE OR REPLACE FUNCTION public.dnd_get_narrative_context_read_v1(p_room_code text, p_gm_key text, p_npc_ids text[] DEFAULT ARRAY[]::text[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_room_id uuid;
  v_memory jsonb;
  v_turn_no integer;
  v_npc_id text;
  v_npcs jsonb := '[]'::jsonb;
  v_session public.narrative_session_state%ROWTYPE;
BEGIN
  IF coalesce(auth.jwt()->>'role','') NOT IN ('authenticated','service_role')
     OR coalesce(auth.jwt()->>'is_anonymous','false')='true' THEN
    RAISE EXCEPTION 'NE_READ_AUTH_REQUIRED: authenticated non-anonymous GM context is required.';
  END IF;

  SELECT id,turn_no,gm_memory INTO v_room_id,v_turn_no,v_memory
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_room_code)) AND gm_key=trim(p_gm_key);
  IF v_room_id IS NULL THEN RAISE EXCEPTION 'NE_AUTH_REQUIRED: Oda veya GM anahtarı doğrulanamadı.'; END IF;
  IF coalesce(array_length(p_npc_ids,1),0)>8 THEN RAISE EXCEPTION 'En fazla 8 aktif sahne NPC''si istenebilir.'; END IF;
  IF coalesce(array_length(p_npc_ids,1),0)<>(SELECT count(DISTINCT x) FROM unnest(coalesce(p_npc_ids,ARRAY[]::text[])) AS u(x)) THEN RAISE EXCEPTION 'Aktif sahne NPC kimlikleri tekrarlanamaz.'; END IF;

  FOREACH v_npc_id IN ARRAY coalesce(p_npc_ids,ARRAY[]::text[]) LOOP
    IF v_npc_id !~ '^npc:[a-z0-9]+(-[a-z0-9]+)*$' THEN
      RAISE EXCEPTION 'Geçersiz NPC kimliği: %',v_npc_id;
    END IF;
    IF NOT EXISTS (
      SELECT 1 FROM public.dnd_atlas_entries a
       WHERE a.room_id=v_room_id AND a.entry_type='npc' AND a.entry_key=v_npc_id
    ) AND NOT EXISTS (
      SELECT 1 FROM jsonb_array_elements(coalesce(v_memory->'npcs','[]'::jsonb)) n(value)
       WHERE coalesce(n.value->>'key',CASE WHEN n.value->>'id' LIKE 'npc:%' THEN n.value->>'id' END,
         CASE WHEN n.value->>'npc_id' LIKE 'npc:%' THEN n.value->>'npc_id' END,
         public.dnd_npc_key_from_name_a1632(n.value->>'name'))=v_npc_id
    ) THEN
      RAISE EXCEPTION 'NPC bu odanın GM hafızasında/Külliyatında bulunamadı: %',v_npc_id;
    END IF;
  END LOOP;

  -- Read-only: active-scene membership is maintained by the V4/NE scene projection.
  SELECT * INTO v_session FROM public.narrative_session_state WHERE room_id=v_room_id;

  SELECT coalesce(jsonb_agg(
    jsonb_build_object(
      'npc_id',ids.npc_id,
      'name',coalesce(a.name,ids_memory.memory_record->>'name',ids.npc_id),
      'profile',jsonb_build_object(
        'summary',coalesce(nullif(a.summary,''),nullif(ids_memory.memory_record->>'summary','')),
        'details',coalesce(nullif(a.details,''),nullif(ids_memory.memory_record->>'details','')),
        'status',coalesce(nullif(a.status,''),nullif(ids_memory.memory_record->>'status','')),
        'quotes',CASE
          WHEN jsonb_typeof(a.quotes)='array' THEN
            CASE WHEN jsonb_array_length(a.quotes)>0 THEN a.quotes
                 WHEN jsonb_typeof(ids_memory.memory_record->'quotes')='array' THEN ids_memory.memory_record->'quotes'
                 ELSE '[]'::jsonb END
          WHEN jsonb_typeof(ids_memory.memory_record->'quotes')='array' THEN ids_memory.memory_record->'quotes'
          ELSE '[]'::jsonb END,
        'memory_profile',coalesce(ids_memory.memory_record,'{}'::jsonb)
      ),
      -- Keep changeable story state separate from the Atlas identity/profile text.
      -- The memory record is not assumed current merely because it is structured;
      -- dated message evidence can supersede stale status/fact notes.
      'current_state',jsonb_build_object(
        'status',nullif(ids_memory.memory_record->>'status',''),
        'location',coalesce(nullif(ids_memory.memory_record->>'location',''),nullif(ids_memory.memory_record->>'last_location','')),
        'in_scene',CASE
          WHEN jsonb_typeof(ids_memory.memory_record->'in_scene')='boolean' THEN (ids_memory.memory_record->>'in_scene')::boolean
          WHEN jsonb_typeof(ids_memory.memory_record->'is_present')='boolean' THEN (ids_memory.memory_record->>'is_present')::boolean
          WHEN jsonb_typeof(ids_memory.memory_record->'present')='boolean' THEN (ids_memory.memory_record->>'present')::boolean
          ELSE false END,
        'facts',CASE
          WHEN jsonb_typeof(ids_memory.memory_record->'facts')='array' THEN ids_memory.memory_record->'facts'
          WHEN jsonb_typeof(ids_memory.memory_record->'facts')='string' THEN jsonb_build_array(ids_memory.memory_record->>'facts')
          ELSE '[]'::jsonb END,
        'legacy_atlas_status',nullif(a.status,''),
        'updated_turn',CASE
          WHEN coalesce(ids_memory.memory_record->>'updated_turn',ids_memory.memory_record->>'updatedTurn','') ~ '^[0-9]+$'
          THEN coalesce(ids_memory.memory_record->>'updated_turn',ids_memory.memory_record->>'updatedTurn')::integer
          ELSE NULL END
      ),
      'private_agenda',coalesce(m.private_agenda,''),
      'known_fact_refs',coalesce(m.known_fact_refs,'[]'::jsonb),
      'unaware_fact_refs',coalesce(m.unaware_fact_refs,'[]'::jsonb),
      'relationships',coalesce((
        SELECT jsonb_agg(jsonb_build_object(
          'player_id',p.id,'display_name',p.display_name,
          'trust',coalesce(r.trust,0),'romance',coalesce(r.romance,0),'jealousy',coalesce(r.jealousy,0)
        ) ORDER BY p.created_at)
        FROM public.dnd_players p
        LEFT JOIN public.narrative_relationships r
          ON r.room_id=p.room_id AND r.npc_id=ids.npc_id AND r.player_id=p.id
        WHERE p.room_id=v_room_id AND p.role='player'
      ),'[]'::jsonb)
    ) ORDER BY ids.npc_id
  ),'[]'::jsonb) INTO v_npcs
  FROM unnest(coalesce(p_npc_ids,ARRAY[]::text[])) AS ids(npc_id)
  LEFT JOIN public.dnd_atlas_entries a
    ON a.room_id=v_room_id AND a.entry_type='npc' AND a.entry_key=ids.npc_id
  LEFT JOIN LATERAL (
    SELECT n.value AS memory_record
      FROM jsonb_array_elements(coalesce(v_memory->'npcs','[]'::jsonb)) n(value)
     WHERE coalesce(n.value->>'key',CASE WHEN n.value->>'id' LIKE 'npc:%' THEN n.value->>'id' END,
       CASE WHEN n.value->>'npc_id' LIKE 'npc:%' THEN n.value->>'npc_id' END,
       public.dnd_npc_key_from_name_a1632(n.value->>'name'))=ids.npc_id
     LIMIT 1
  ) ids_memory ON true
  LEFT JOIN public.narrative_npc_memory m ON m.room_id=v_room_id AND m.npc_id=ids.npc_id;

  RETURN jsonb_build_object(
    'room_turn_no',v_turn_no,
    'session',jsonb_build_object('q_streak',coalesce(v_session.q_streak,0),'tension',coalesce(v_session.tension,0),'tone',v_session.last_tone,
      'npc_reactions',coalesce(v_session.last_npc_reactions,'[]'::jsonb),'last_travel_days_elapsed',coalesce(v_session.last_travel_days_elapsed,0),
      'active_hooks',coalesce(v_session.active_hooks,'[]'::jsonb),'last_resolved_hooks',coalesce(v_session.last_resolved_hooks,'[]'::jsonb),'resolved_hooks',coalesce(v_session.resolved_hooks,'[]'::jsonb)),
    'npc_context',v_npcs,
    'context_limits',jsonb_build_object('active_scene_npc_count',coalesce(array_length(p_npc_ids,1),0),
      'knowledge_scope','aktif sahne NPC + ipucu referansı + anlatıda NPC adı/ipucu adı/öğrenme fiili; görüş/işitme geometrisi değildir',
      'temporal_scope','profile kalıcı kimlik/kişilik kaynağıdır; current_state değişebilir ama eski olabilir; tarihli açık mesaj kanıtı daha eski tanışma/bilgi notuna üstün gelir')
  );
END;
$function$
;

ALTER FUNCTION public.dnd_get_narrative_context_read_v1(text,text,text[]) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.dnd_get_narrative_context_read_v1(text,text,text[])
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.dnd_get_narrative_context_read_v1(text,text,text[])
  TO authenticated, service_role;
COMMENT ON FUNCTION public.dnd_get_narrative_context_read_v1(text,text,text[])
  IS 'Read-only GM-authenticated NPC/session/relationship context. Does not mutate narrative_session_state; active-scene projection is owned by V4/NE writes.';

COMMENT ON COLUMN public.narrative_session_state.last_resolved_hooks IS
  'Resolved hook list from the most recently accepted NE V2 turn; distinct from the cumulative resolved_hooks archive.';

NOTIFY pgrst, 'reload schema';
COMMIT;
 THEN
      RAISE EXCEPTION 'Geçersiz NPC kimliği: %',v_npc_id;
    END IF;
    IF NOT EXISTS (
      SELECT 1 FROM public.dnd_atlas_entries a
       WHERE a.room_id=v_room_id AND a.entry_type='npc' AND a.entry_key=v_npc_id
    ) AND NOT EXISTS (
      SELECT 1 FROM jsonb_array_elements(coalesce(v_memory->'npcs','[]'::jsonb)) n(value)
       WHERE coalesce(n.value->>'key',CASE WHEN n.value->>'id' LIKE 'npc:%' THEN n.value->>'id' END,
         CASE WHEN n.value->>'npc_id' LIKE 'npc:%' THEN n.value->>'npc_id' END,
         public.dnd_npc_key_from_name_a1632(n.value->>'name'))=v_npc_id
    ) THEN
      RAISE EXCEPTION 'NPC bu odanın GM hafızasında/Külliyatında bulunamadı: %',v_npc_id;
    END IF;
  END LOOP;

  -- Read-only: active-scene membership is maintained by the V4/NE scene projection.
  SELECT * INTO v_session FROM public.narrative_session_state WHERE room_id=v_room_id;

  SELECT coalesce(jsonb_agg(
    jsonb_build_object(
      'npc_id',ids.npc_id,
      'name',coalesce(a.name,ids_memory.memory_record->>'name',ids.npc_id),
      'profile',jsonb_build_object(
        'summary',coalesce(nullif(a.summary,''),nullif(ids_memory.memory_record->>'summary','')),
        'details',coalesce(nullif(a.details,''),nullif(ids_memory.memory_record->>'details','')),
        'status',coalesce(nullif(a.status,''),nullif(ids_memory.memory_record->>'status','')),
        'quotes',CASE
          WHEN jsonb_typeof(a.quotes)='array' THEN
            CASE WHEN jsonb_array_length(a.quotes)>0 THEN a.quotes
                 WHEN jsonb_typeof(ids_memory.memory_record->'quotes')='array' THEN ids_memory.memory_record->'quotes'
                 ELSE '[]'::jsonb END
          WHEN jsonb_typeof(ids_memory.memory_record->'quotes')='array' THEN ids_memory.memory_record->'quotes'
          ELSE '[]'::jsonb END,
        'memory_profile',coalesce(ids_memory.memory_record,'{}'::jsonb)
      ),
      -- Keep changeable story state separate from the Atlas identity/profile text.
      -- The memory record is not assumed current merely because it is structured;
      -- dated message evidence can supersede stale status/fact notes.
      'current_state',jsonb_build_object(
        'status',nullif(ids_memory.memory_record->>'status',''),
        'location',coalesce(nullif(ids_memory.memory_record->>'location',''),nullif(ids_memory.memory_record->>'last_location','')),
        'in_scene',CASE
          WHEN jsonb_typeof(ids_memory.memory_record->'in_scene')='boolean' THEN (ids_memory.memory_record->>'in_scene')::boolean
          WHEN jsonb_typeof(ids_memory.memory_record->'is_present')='boolean' THEN (ids_memory.memory_record->>'is_present')::boolean
          WHEN jsonb_typeof(ids_memory.memory_record->'present')='boolean' THEN (ids_memory.memory_record->>'present')::boolean
          ELSE false END,
        'facts',CASE
          WHEN jsonb_typeof(ids_memory.memory_record->'facts')='array' THEN ids_memory.memory_record->'facts'
          WHEN jsonb_typeof(ids_memory.memory_record->'facts')='string' THEN jsonb_build_array(ids_memory.memory_record->>'facts')
          ELSE '[]'::jsonb END,
        'legacy_atlas_status',nullif(a.status,''),
        'updated_turn',CASE
          WHEN coalesce(ids_memory.memory_record->>'updated_turn',ids_memory.memory_record->>'updatedTurn','') ~ '^[0-9]+COMMENT ON COLUMN public.narrative_session_state.last_resolved_hooks IS
  'Resolved hook list from the most recently accepted NE V2 turn; distinct from the cumulative resolved_hooks archive.';

NOTIFY pgrst, 'reload schema';
COMMIT;

          THEN coalesce(ids_memory.memory_record->>'updated_turn',ids_memory.memory_record->>'updatedTurn')::integer
          ELSE NULL END
      ),
      'private_agenda',coalesce(m.private_agenda,''),
      'known_fact_refs',coalesce(m.known_fact_refs,'[]'::jsonb),
      'unaware_fact_refs',coalesce(m.unaware_fact_refs,'[]'::jsonb),
      'relationships',coalesce((
        SELECT jsonb_agg(jsonb_build_object(
          'player_id',p.id,'display_name',p.display_name,
          'trust',coalesce(r.trust,0),'romance',coalesce(r.romance,0),'jealousy',coalesce(r.jealousy,0)
        ) ORDER BY p.created_at)
        FROM public.dnd_players p
        LEFT JOIN public.narrative_relationships r
          ON r.room_id=p.room_id AND r.npc_id=ids.npc_id AND r.player_id=p.id
        WHERE p.room_id=v_room_id AND p.role='player'
      ),'[]'::jsonb)
    ) ORDER BY ids.npc_id
  ),'[]'::jsonb) INTO v_npcs
  FROM unnest(coalesce(p_npc_ids,ARRAY[]::text[])) AS ids(npc_id)
  LEFT JOIN public.dnd_atlas_entries a
    ON a.room_id=v_room_id AND a.entry_type='npc' AND a.entry_key=ids.npc_id
  LEFT JOIN LATERAL (
    SELECT n.value AS memory_record
      FROM jsonb_array_elements(coalesce(v_memory->'npcs','[]'::jsonb)) n(value)
     WHERE coalesce(n.value->>'key',CASE WHEN n.value->>'id' LIKE 'npc:%' THEN n.value->>'id' END,
       CASE WHEN n.value->>'npc_id' LIKE 'npc:%' THEN n.value->>'npc_id' END,
       public.dnd_npc_key_from_name_a1632(n.value->>'name'))=ids.npc_id
     LIMIT 1
  ) ids_memory ON true
  LEFT JOIN public.narrative_npc_memory m ON m.room_id=v_room_id AND m.npc_id=ids.npc_id;

  RETURN jsonb_build_object(
    'room_turn_no',v_turn_no,
    'session',jsonb_build_object('q_streak',coalesce(v_session.q_streak,0),'tension',coalesce(v_session.tension,0),'tone',v_session.last_tone,
      'npc_reactions',coalesce(v_session.last_npc_reactions,'[]'::jsonb),'last_travel_days_elapsed',coalesce(v_session.last_travel_days_elapsed,0),
      'active_hooks',coalesce(v_session.active_hooks,'[]'::jsonb),'last_resolved_hooks',coalesce(v_session.last_resolved_hooks,'[]'::jsonb),'resolved_hooks',coalesce(v_session.resolved_hooks,'[]'::jsonb)),
    'npc_context',v_npcs,
    'context_limits',jsonb_build_object('active_scene_npc_count',coalesce(array_length(p_npc_ids,1),0),
      'knowledge_scope','aktif sahne NPC + ipucu referansı + anlatıda NPC adı/ipucu adı/öğrenme fiili; görüş/işitme geometrisi değildir',
      'temporal_scope','profile kalıcı kimlik/kişilik kaynağıdır; current_state değişebilir ama eski olabilir; tarihli açık mesaj kanıtı daha eski tanışma/bilgi notuna üstün gelir')
  );
END;
$function$
;

ALTER FUNCTION public.dnd_get_narrative_context_read_v1(text,text,text[]) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.dnd_get_narrative_context_read_v1(text,text,text[])
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.dnd_get_narrative_context_read_v1(text,text,text[])
  TO authenticated, service_role;
COMMENT ON FUNCTION public.dnd_get_narrative_context_read_v1(text,text,text[])
  IS 'Read-only GM-authenticated NPC/session/relationship context. Does not mutate narrative_session_state; active-scene projection is owned by V4/NE writes.';

COMMENT ON COLUMN public.narrative_session_state.last_resolved_hooks IS
  'Resolved hook list from the most recently accepted NE V2 turn; distinct from the cumulative resolved_hooks archive.';

NOTIFY pgrst, 'reload schema';
COMMIT;
