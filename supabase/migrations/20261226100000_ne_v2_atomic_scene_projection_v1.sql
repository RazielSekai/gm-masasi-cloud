-- NE V2: refresh the scene-awareness projection atomically with a successful V4 write.
-- The read-only GM Context Gateway remains strictly read-only.
BEGIN;

CREATE OR REPLACE FUNCTION public.dnd_apply_gm_update_v4(
  p_room_code text,
  p_gm_key text,
  p_reply text,
  p_update jsonb,
  p_world_state text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public','pg_temp'
AS $function$
DECLARE
  v_room_id uuid;
  v_room_turn integer;
  v_memory jsonb;
  v_request_id uuid;
  v_accepted_turn integer;
  v_mechanical_update jsonb;
  v_mechanical_digest text;
  v_scene_npc_ids jsonb := '[]'::jsonb;
  v_scene_fact_refs jsonb := '[]'::jsonb;
  v_scene_projection_valid boolean := false;
  v_narrative_digest text;
  v_ne jsonb;
  v_mechanical_result jsonb;
  v_old_receipt public.dnd_gm_update_v4_receipts%ROWTYPE;
  v_old_narrative public.narrative_receipts%ROWTYPE;
  v_session public.narrative_session_state%ROWTYPE;
  v_logical_turn_key text;
  v_item jsonb;
  v_pair_npc text;
  v_pair_player uuid;
  v_trust integer;
  v_romance integer;
  v_jealousy integer;
  v_seen_pairs text[] := ARRAY[]::text[];
  v_seen_npcs text[] := ARRAY[]::text[];
  v_known jsonb;
  v_unaware jsonb;
  v_learned jsonb;
  v_ref text;
  v_npc_name text;
  v_fact_title text;
  v_reply_lower text;
  v_old_known jsonb;
  v_old_unaware jsonb;
  v_old_agenda text;
  v_q_before integer := 0;
  v_q_after integer := 0;
  v_ends_question boolean := false;
  v_combat_active boolean := false;
  v_narrative_status text := 'not_provided';
  v_narrative_code text := NULL;
  v_narrative_sqlstate text := NULL;
  v_narrative_detail_code text := NULL;
  v_narrative_result jsonb := '{}'::jsonb;
BEGIN
  -- Yetki ilk kapıdır. Yetkisiz istek mekanik ve anlatı işlemlerinin hiçbirine ulaşamaz.
  SELECT id,turn_no,gm_memory INTO v_room_id,v_room_turn,v_memory
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_room_code)) AND gm_key=trim(p_gm_key)
   FOR UPDATE;
  IF v_room_id IS NULL THEN RAISE EXCEPTION 'NE_AUTH_REQUIRED: Oda veya GM anahtarı doğrulanamadı.'; END IF;
  IF p_update IS NULL OR jsonb_typeof(p_update) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'GM_UPDATE_V4 nesne gövdesi gerekli.';
  END IF;
  BEGIN v_request_id:=(p_update->>'request_id')::uuid;
  EXCEPTION WHEN OTHERS THEN RAISE EXCEPTION 'GM_UPDATE_V4 request_id geçerli UUID olmalı.'; END;
  BEGIN v_accepted_turn:=(p_update->>'turn')::integer;
  EXCEPTION WHEN OTHERS THEN RAISE EXCEPTION 'GM_UPDATE_V4 turn tam sayı olmalı.'; END;

  v_mechanical_update := p_update - 'ne';
  v_mechanical_digest := md5(v_mechanical_update::text);
  v_logical_turn_key := v_room_id::text || ':' || v_accepted_turn::text;

  -- Daha önce farklı request_id ile uygulanmış aynı mantıksal anlatı turu.
  IF EXISTS (
    SELECT 1 FROM public.narrative_receipts r
     WHERE r.room_id=v_room_id AND r.accepted_turn_no=v_accepted_turn AND r.request_id<>v_request_id
  ) THEN
    RETURN jsonb_build_object('ok',false,'mechanical_status','not_applied',
      'narrative_status','conflict','narrative_code','NE_LOGICAL_TURN_CONFLICT');
  END IF;

  -- Eski V4 motoru yalnızca mekanik payload'ı görür. Böylece ne değişikliği
  -- mechanical receipt'i bozmaz; erken replay dönüşü wrapper içinde devam eder.
  v_mechanical_result := public.dnd_apply_gm_update_v4_mechanical_base(
    p_room_code,p_gm_key,p_reply,v_mechanical_update,p_world_state
  );

  v_ne := p_update->'ne';

  -- Scene projection update is atomic with the mechanical V4 write. The
  -- Orchestrator's server-validated NPC selection is authoritative when present.
  IF coalesce((v_mechanical_result->>'ok')::boolean,false) THEN
    IF jsonb_typeof(v_ne)='object' AND v_ne ? 'active_scene_npc_ids' THEN
      IF jsonb_typeof(v_ne->'active_scene_npc_ids')='array'
         AND jsonb_array_length(v_ne->'active_scene_npc_ids')<=8 THEN
        SELECT coalesce(jsonb_agg(to_jsonb(selected.npc_id) ORDER BY selected.ordinality),'[]'::jsonb),
               coalesce(bool_and(selected.valid),true)
          INTO v_scene_npc_ids,v_scene_projection_valid
          FROM (
            SELECT ids.value AS npc_id,ids.ordinality,
                   ids.value ~ '^npc:[a-z0-9]+(-[a-z0-9]+)*  UPDATE public.dnd_gm_update_v4_receipts
     SET mechanical_digest=coalesce(mechanical_digest,v_mechanical_digest),
         accepted_turn_no=coalesce(accepted_turn_no,v_accepted_turn),
         mechanical_payload=coalesce(mechanical_payload,v_mechanical_update)
   WHERE room_id=v_room_id AND request_id=v_request_id;

  IF NOT (p_update ? 'ne') THEN
    RETURN v_mechanical_result || jsonb_build_object(
      'mechanical_status',CASE WHEN coalesce((v_mechanical_result->>'idempotent_replay')::boolean,false) THEN 'replayed' ELSE 'applied' END,
      'narrative_status','not_provided'
    );
  END IF;

  v_ne := p_update->'ne';
  v_reply_lower := lower(public.dnd_strip_auto_roll_markers_a1632(p_reply));

  -- Anlatı alt işlemi. Beklenen şema/semantik hataları yakalanır; base V4 işlemi
  -- ve mekanik receipt dış blokta kaldığından korunur. Beklenmeyen anlatı depolama hataları kodlanarak fail-open döner.
  BEGIN
    IF jsonb_typeof(v_ne) IS DISTINCT FROM 'object'
       OR NOT public.dnd_json_object_keys_allowed_a1632(v_ne,ARRAY['v','turn_id','tone','active_hooks','resolved_hooks','telemetry_summary','state_updates','active_scene_npc_ids'])
       OR NOT (v_ne ?& ARRAY['v','turn_id','tone','active_hooks','resolved_hooks','telemetry_summary','state_updates']) THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF v_ne ? 'active_scene_npc_ids' THEN
      IF jsonb_typeof(v_ne->'active_scene_npc_ids') IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
      END IF;
      IF jsonb_array_length(v_ne->'active_scene_npc_ids')>8 THEN
        RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
      END IF;
      IF EXISTS(
        SELECT 1 FROM jsonb_array_elements_text(v_ne->'active_scene_npc_ids') AS ids(value)
         WHERE ids.value !~ '^npc:[a-z0-9]+(-[a-z0-9]+)*       OR jsonb_typeof(v_ne->'turn_id') IS DISTINCT FROM 'string' OR char_length(btrim(v_ne->>'turn_id'))<1 OR char_length(v_ne->>'turn_id')>120
       OR jsonb_typeof(v_ne->'tone') IS DISTINCT FROM 'string'
       OR coalesce(v_ne->>'tone','') NOT IN ('cheerful','playful_flirt','tense','dramatic','melancholic','matter_of_fact')
       OR NOT public.dnd_json_string_array_valid_a1632(v_ne->'active_hooks',3,200)
       OR NOT public.dnd_json_string_array_valid_a1632(v_ne->'resolved_hooks',2,200) THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF jsonb_typeof(v_ne->'telemetry_summary') IS DISTINCT FROM 'object'
       OR NOT public.dnd_json_object_keys_allowed_a1632(v_ne->'telemetry_summary',ARRAY['ended_with_question','npc_reactions','tension_delta','travel_days_elapsed','romance_delta','jealousy_delta','trust_delta'])
       OR NOT ((v_ne->'telemetry_summary') ?& ARRAY['ended_with_question','npc_reactions','tension_delta','travel_days_elapsed'])
       OR jsonb_typeof(v_ne #> '{telemetry_summary,ended_with_question}') IS DISTINCT FROM 'boolean'
       OR NOT public.dnd_json_string_array_valid_a1632(v_ne #> '{telemetry_summary,npc_reactions}',2,200) THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF NOT public.dnd_json_integer_valid_a1632(v_ne #> '{telemetry_summary,tension_delta}',-50,50)
       OR NOT public.dnd_json_integer_valid_a1632(v_ne #> '{telemetry_summary,travel_days_elapsed}',0,36500) THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF (v_ne #> '{telemetry_summary,romance_delta}') IS NOT NULL AND
       NOT public.dnd_json_integer_valid_a1632(v_ne #> '{telemetry_summary,romance_delta}',-30,30) THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF (v_ne #> '{telemetry_summary,jealousy_delta}') IS NOT NULL AND
       NOT public.dnd_json_integer_valid_a1632(v_ne #> '{telemetry_summary,jealousy_delta}',-30,50) THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF (v_ne #> '{telemetry_summary,trust_delta}') IS NOT NULL AND
       NOT public.dnd_json_integer_valid_a1632(v_ne #> '{telemetry_summary,trust_delta}',-50,50) THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;

    IF jsonb_typeof(v_ne->'state_updates') IS DISTINCT FROM 'object'
       OR NOT public.dnd_json_object_keys_allowed_a1632(v_ne->'state_updates',ARRAY['relationship_deltas','npc_knowledge_updates'])
       OR NOT ((v_ne->'state_updates') ?& ARRAY['relationship_deltas','npc_knowledge_updates']) THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF jsonb_typeof(v_ne #> '{state_updates,relationship_deltas}') IS DISTINCT FROM 'array' THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF jsonb_array_length(v_ne #> '{state_updates,relationship_deltas}') > 4 THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF jsonb_typeof(v_ne #> '{state_updates,npc_knowledge_updates}') IS DISTINCT FROM 'array' THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF jsonb_array_length(v_ne #> '{state_updates,npc_knowledge_updates}') > 2 THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;

    -- Schema pass. Request and logical-turn locks serialize all narrative writes.
    PERFORM pg_advisory_xact_lock(hashtextextended(v_room_id::text||':narrative-request:'||v_request_id::text,0));
    PERFORM pg_advisory_xact_lock(hashtextextended(v_room_id::text||':narrative-turn:'||v_accepted_turn::text,0));
    v_narrative_digest := md5(v_ne::text);

    SELECT * INTO v_old_narrative FROM public.narrative_receipts
     WHERE room_id=v_room_id AND request_id=v_request_id FOR UPDATE;
    IF FOUND THEN
      IF v_old_narrative.narrative_digest=v_narrative_digest THEN
        v_narrative_status:='replayed'; v_narrative_code:='NE_REPLAYED';
        v_narrative_result:=v_old_narrative.response_json;
      ELSE
        v_narrative_status:='conflict'; v_narrative_code:='NE_DIGEST_CONFLICT';
      END IF;
      RETURN v_mechanical_result || jsonb_build_object(
        'mechanical_status',CASE WHEN coalesce((v_mechanical_result->>'idempotent_replay')::boolean,false) THEN 'replayed' ELSE 'applied' END,
        'narrative_status',v_narrative_status,'narrative_code',v_narrative_code,'narrative_result',v_narrative_result
      );
    END IF;
    IF EXISTS(SELECT 1 FROM public.narrative_receipts r WHERE r.room_id=v_room_id AND r.logical_turn_key=v_logical_turn_key) THEN
      v_narrative_status:='conflict'; v_narrative_code:='NE_LOGICAL_TURN_CONFLICT';
      RETURN v_mechanical_result || jsonb_build_object(
        'mechanical_status',CASE WHEN coalesce((v_mechanical_result->>'idempotent_replay')::boolean,false) THEN 'replayed' ELSE 'applied' END,
        'narrative_status',v_narrative_status,'narrative_code',v_narrative_code
      );
    END IF;

    -- Semantik: bütün kayıtlar önce doğrulanır; tek hata tüm alt işlemi geri alır.
    SELECT * INTO v_session FROM public.narrative_session_state WHERE room_id=v_room_id FOR UPDATE;
    IF NOT FOUND THEN
      INSERT INTO public.narrative_session_state(room_id) VALUES(v_room_id) RETURNING * INTO v_session;
    END IF;

    FOR v_item IN SELECT value FROM jsonb_array_elements(v_ne #> '{state_updates,relationship_deltas}')
    LOOP
      IF jsonb_typeof(v_item) IS DISTINCT FROM 'object'
         OR NOT public.dnd_json_object_keys_allowed_a1632(v_item,ARRAY['pair_npc_id','pair_player_id','pair_trust_delta','pair_romance_delta','pair_jealousy_delta'])
         OR NOT (v_item ?& ARRAY['pair_npc_id','pair_player_id','pair_trust_delta','pair_romance_delta','pair_jealousy_delta'])
         OR jsonb_typeof(v_item->'pair_npc_id') IS DISTINCT FROM 'string' OR char_length(v_item->>'pair_npc_id')>100
         OR jsonb_typeof(v_item->'pair_player_id') IS DISTINCT FROM 'string'
         OR NOT public.dnd_json_integer_valid_a1632(v_item->'pair_trust_delta',-50,50)
         OR NOT public.dnd_json_integer_valid_a1632(v_item->'pair_romance_delta',-30,30)
         OR NOT public.dnd_json_integer_valid_a1632(v_item->'pair_jealousy_delta',-30,50) THEN
        RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
      END IF;
      v_pair_npc:=v_item->>'pair_npc_id';
      BEGIN v_pair_player:=(v_item->>'pair_player_id')::uuid;
      EXCEPTION WHEN OTHERS THEN RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_REL_KEY_INVALID'; END;
      v_trust:=(v_item->>'pair_trust_delta')::integer;
      v_romance:=(v_item->>'pair_romance_delta')::integer;
      v_jealousy:=(v_item->>'pair_jealousy_delta')::integer;
      IF v_trust NOT BETWEEN -50 AND 50 OR v_romance NOT BETWEEN -30 AND 30 OR v_jealousy NOT BETWEEN -30 AND 50 THEN
        RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
      END IF;
      IF v_pair_npc !~ '^npc:[a-z0-9]+(-[a-z0-9]+)*$'
         OR (NOT EXISTS(SELECT 1 FROM public.dnd_atlas_entries a WHERE a.room_id=v_room_id AND a.entry_type='npc' AND a.entry_key=v_pair_npc)
             AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(v_memory->'npcs','[]'::jsonb)) n(value)
               WHERE coalesce(n.value->>'key',CASE WHEN n.value->>'id' LIKE 'npc:%' THEN n.value->>'id' END,
                 CASE WHEN n.value->>'npc_id' LIKE 'npc:%' THEN n.value->>'npc_id' END,
                 public.dnd_npc_key_from_name_a1632(n.value->>'name'))=v_pair_npc))
         OR NOT EXISTS(SELECT 1 FROM public.dnd_players p WHERE p.id=v_pair_player AND p.room_id=v_room_id AND p.role='player') THEN
        RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_REL_KEY_INVALID';
      END IF;
      IF (v_pair_npc||':'||v_pair_player::text)=ANY(v_seen_pairs) THEN RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_ATOMIC_STATE_REJECTED: duplicate relationship pair'; END IF;
      v_seen_pairs:=array_append(v_seen_pairs,v_pair_npc||':'||v_pair_player::text);
    END LOOP;

    FOR v_item IN SELECT value FROM jsonb_array_elements(v_ne #> '{state_updates,npc_knowledge_updates}')
    LOOP
      IF jsonb_typeof(v_item) IS DISTINCT FROM 'object'
         OR NOT public.dnd_json_object_keys_allowed_a1632(v_item,ARRAY['knowledge_npc_id','known_fact_refs','learned_fact_refs','unaware_fact_refs'])
         OR NOT (v_item ?& ARRAY['knowledge_npc_id','known_fact_refs','learned_fact_refs','unaware_fact_refs'])
         OR jsonb_typeof(v_item->'knowledge_npc_id') IS DISTINCT FROM 'string'
         OR NOT public.dnd_json_string_array_valid_a1632(v_item->'known_fact_refs',80,160)
         OR NOT public.dnd_json_string_array_valid_a1632(v_item->'learned_fact_refs',40,160)
         OR NOT public.dnd_json_string_array_valid_a1632(v_item->'unaware_fact_refs',80,160) THEN
        RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
      END IF;
      v_pair_npc:=v_item->>'knowledge_npc_id';
      IF v_pair_npc !~ '^npc:[a-z0-9]+(-[a-z0-9]+)*$'
         OR v_pair_npc=ANY(v_seen_npcs)
         OR NOT (v_session.active_scene_npc_ids ? v_pair_npc)
         OR (NOT EXISTS(SELECT 1 FROM public.dnd_atlas_entries a WHERE a.room_id=v_room_id AND a.entry_type='npc' AND a.entry_key=v_pair_npc)
             AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(v_memory->'npcs','[]'::jsonb)) n(value)
               WHERE coalesce(n.value->>'key',CASE WHEN n.value->>'id' LIKE 'npc:%' THEN n.value->>'id' END,
                 CASE WHEN n.value->>'npc_id' LIKE 'npc:%' THEN n.value->>'npc_id' END,
                 public.dnd_npc_key_from_name_a1632(n.value->>'name'))=v_pair_npc)) THEN
        RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_AWARENESS_REJECTED';
      END IF;
      v_seen_npcs:=array_append(v_seen_npcs,v_pair_npc);
      FOR v_ref IN SELECT value #>> '{}' FROM jsonb_array_elements(v_item->'learned_fact_refs')
      LOOP
        IF NOT (v_session.active_scene_fact_refs ? v_ref) THEN
          RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_AWARENESS_REJECTED';
        END IF;
        SELECT a.name INTO v_npc_name FROM public.dnd_atlas_entries a
         WHERE a.room_id=v_room_id AND a.entry_type='npc' AND a.entry_key=v_pair_npc;
        IF v_npc_name IS NULL THEN
          SELECT n.value->>'name' INTO v_npc_name
            FROM jsonb_array_elements(coalesce(v_memory->'npcs','[]'::jsonb)) n(value)
           WHERE coalesce(n.value->>'key',CASE WHEN n.value->>'id' LIKE 'npc:%' THEN n.value->>'id' END,
             public.dnd_npc_key_from_name_a1632(n.value->>'name'))=v_pair_npc LIMIT 1;
        END IF;
        SELECT coalesce(c.value->>'title',c.value->>'name',c.value->>'label',c.value->>'summary')
          INTO v_fact_title
          FROM jsonb_array_elements(coalesce(v_memory->'clues','[]'::jsonb)) c(value)
         WHERE coalesce(c.value->>'id',c.value->>'key',c.value->>'clue_id')=v_ref LIMIT 1;
        -- Öğrenme ancak GM anlatısında NPC adı + ipucu adı + öğrenme/duyma/görme
        -- fiili açıkça bulunuyorsa kabul edilir. Bu metinsel kanıt; görüş/işitme geometrisi değildir.
        IF coalesce(v_npc_name,'')='' OR coalesce(v_fact_title,'')=''
           OR position(lower(v_npc_name) in v_reply_lower)=0
           OR position(lower(v_fact_title) in v_reply_lower)=0
           OR v_reply_lower !~ '(öğren|duy|gör|fark et|itiraf|açıkla|anlat|söyle)' THEN
          RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_AWARENESS_REJECTED';
        END IF;
      END LOOP;
      IF EXISTS (
        SELECT 1 FROM jsonb_array_elements_text(v_item->'known_fact_refs') k(value)
        JOIN jsonb_array_elements_text(v_item->'unaware_fact_refs') u(value) ON k.value=u.value
      ) OR EXISTS (
        SELECT 1 FROM jsonb_array_elements_text(v_item->'learned_fact_refs') k(value)
        JOIN jsonb_array_elements_text(v_item->'unaware_fact_refs') u(value) ON k.value=u.value
      ) THEN RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_AWARENESS_REJECTED'; END IF;

      SELECT known_fact_refs,unaware_fact_refs,private_agenda INTO v_old_known,v_old_unaware,v_old_agenda
        FROM public.narrative_npc_memory WHERE room_id=v_room_id AND npc_id=v_pair_npc FOR UPDATE;
      v_old_known:=coalesce(v_old_known,'[]'::jsonb);v_old_unaware:=coalesce(v_old_unaware,'[]'::jsonb);
      FOR v_ref IN SELECT value #>> '{}' FROM jsonb_array_elements(v_item->'known_fact_refs')
      LOOP
        IF NOT (v_old_known ? v_ref) AND NOT ((v_item->'learned_fact_refs') ? v_ref) THEN
          RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_AWARENESS_REJECTED';
        END IF;
      END LOOP;
      FOR v_ref IN SELECT value #>> '{}' FROM jsonb_array_elements(v_item->'unaware_fact_refs')
      LOOP
        IF NOT (v_session.active_scene_fact_refs ? v_ref) AND NOT (v_old_unaware ? v_ref) THEN
          RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_AWARENESS_REJECTED';
        END IF;
      END LOOP;
    END LOOP;

    -- Bütün semantik kontroller geçti. Şimdi kayıtlar yazılır; herhangi bir DB hatası
    -- bu iç BEGIN/EXCEPTION bloğunun alt işlemini tamamen geri alır.
    FOR v_item IN SELECT value FROM jsonb_array_elements(v_ne #> '{state_updates,relationship_deltas}')
    LOOP
      v_pair_npc:=v_item->>'pair_npc_id'; v_pair_player:=(v_item->>'pair_player_id')::uuid;
      INSERT INTO public.narrative_relationships(room_id,npc_id,player_id)
      VALUES(v_room_id,v_pair_npc,v_pair_player) ON CONFLICT(room_id,npc_id,player_id) DO NOTHING;
      UPDATE public.narrative_relationships
         SET trust=greatest(-100,least(100,trust+(v_item->>'pair_trust_delta')::integer)),
             romance=greatest(-50,least(100,romance+(v_item->>'pair_romance_delta')::integer)),
             jealousy=greatest(0,least(100,jealousy+(v_item->>'pair_jealousy_delta')::integer)),
             updated_at=now()
       WHERE room_id=v_room_id AND npc_id=v_pair_npc AND player_id=v_pair_player;
    END LOOP;

    FOR v_item IN SELECT value FROM jsonb_array_elements(v_ne #> '{state_updates,npc_knowledge_updates}')
    LOOP
      v_pair_npc:=v_item->>'knowledge_npc_id';
      SELECT known_fact_refs,unaware_fact_refs,private_agenda INTO v_old_known,v_old_unaware,v_old_agenda
        FROM public.narrative_npc_memory WHERE room_id=v_room_id AND npc_id=v_pair_npc FOR UPDATE;
      v_old_known:=coalesce(v_old_known,'[]'::jsonb);v_old_unaware:=coalesce(v_old_unaware,'[]'::jsonb);
      SELECT coalesce(jsonb_agg(DISTINCT value),'[]'::jsonb) INTO v_known
        FROM (SELECT jsonb_array_elements_text(v_old_known) AS value UNION ALL
              SELECT jsonb_array_elements_text(v_item->'learned_fact_refs') AS value) x;
      SELECT coalesce(jsonb_agg(DISTINCT value),'[]'::jsonb) INTO v_unaware
        FROM (SELECT jsonb_array_elements_text(v_old_unaware) AS value UNION ALL
              SELECT jsonb_array_elements_text(v_item->'unaware_fact_refs') AS value) x
       WHERE NOT (v_known ? value);
      INSERT INTO public.narrative_npc_memory(room_id,npc_id,private_agenda,known_fact_refs,unaware_fact_refs)
      VALUES(v_room_id,v_pair_npc,coalesce(v_old_agenda,''),v_known,v_unaware)
      ON CONFLICT(room_id,npc_id) DO UPDATE SET
        known_fact_refs=EXCLUDED.known_fact_refs,unaware_fact_refs=EXCLUDED.unaware_fact_refs,updated_at=now();
    END LOOP;

    v_narrative_digest := md5(v_ne::text);
    v_combat_active := jsonb_typeof(v_mechanical_update #> '{memory,combat}')='object'
                       AND coalesce((v_mechanical_update #>> '{memory,combat,active}')::boolean,false);
    v_ends_question := right(regexp_replace(public.dnd_strip_auto_roll_markers_a1632(p_reply),'[[:space:]"”’)]*$',''),1)='?';
    v_q_before:=v_session.q_streak;
    v_q_after:=CASE WHEN v_combat_active THEN 0 WHEN v_ends_question THEN least(1000,v_q_before+1) ELSE 0 END;

    UPDATE public.narrative_session_state
       SET q_streak=v_q_after,
           last_tone=v_ne->>'tone',
           last_npc_reactions=v_ne #> '{telemetry_summary,npc_reactions}',
           tension=greatest(0,least(100,tension+(v_ne #>> '{telemetry_summary,tension_delta}')::integer)),
           active_hooks=v_ne->'active_hooks',
           resolved_hooks=(SELECT coalesce(jsonb_agg(DISTINCT value),'[]'::jsonb)
                             FROM (SELECT jsonb_array_elements_text(resolved_hooks) AS value
                                   UNION ALL SELECT jsonb_array_elements_text(v_ne->'resolved_hooks') AS value) z),
           last_applied_turn_no=v_accepted_turn,
           last_travel_days_elapsed=(v_ne #>> '{telemetry_summary,travel_days_elapsed}')::integer,
           updated_at=now()
     WHERE room_id=v_room_id;

    v_narrative_result:=jsonb_build_object('q_streak_before',v_q_before,'q_streak_after',v_q_after,
      'relationships_applied',jsonb_array_length(v_ne #> '{state_updates,relationship_deltas}'),
      'npc_knowledge_applied',jsonb_array_length(v_ne #> '{state_updates,npc_knowledge_updates}'));
    INSERT INTO public.narrative_receipts(room_id,request_id,mechanical_digest,narrative_digest,
      accepted_turn_no,logical_turn_key,status,response_json)
    VALUES(v_room_id,v_request_id,v_mechanical_digest,v_narrative_digest,v_accepted_turn,
      v_logical_turn_key,'applied',v_narrative_result);
    v_narrative_status:='applied';
  EXCEPTION
    WHEN SQLSTATE 'PZ001' THEN
      v_narrative_status:='rejected'; v_narrative_code:='NE_SCHEMA_INVALID';
    WHEN SQLSTATE 'PZ002' THEN
      GET STACKED DIAGNOSTICS v_narrative_detail_code = MESSAGE_TEXT;
      v_narrative_status:='rejected'; v_narrative_code:='NE_ATOMIC_STATE_REJECTED';
    WHEN unique_violation THEN
      v_narrative_status:='conflict'; v_narrative_code:='NE_LOGICAL_TURN_CONFLICT';
    WHEN OTHERS THEN
      GET STACKED DIAGNOSTICS v_narrative_sqlstate = RETURNED_SQLSTATE;
      v_narrative_status:='failed_open'; v_narrative_code:='NE_STORAGE_ERROR';
  END;

  RETURN v_mechanical_result || jsonb_build_object(
    'mechanical_status',CASE WHEN coalesce((v_mechanical_result->>'idempotent_replay')::boolean,false) THEN 'replayed' ELSE 'applied' END,
    'mechanical_digest',v_mechanical_digest,
    'narrative_status',v_narrative_status,
    'narrative_code',v_narrative_code,
    'narrative_sqlstate',v_narrative_sqlstate,
    'narrative_detail_code',v_narrative_detail_code,
    'narrative_digest',v_narrative_digest,
    'narrative_result',v_narrative_result
  );
END;
$function$;

                   AND (
                     EXISTS(SELECT 1 FROM public.dnd_atlas_entries a
                       WHERE a.room_id=v_room_id AND a.entry_type='npc' AND a.entry_key=ids.value)
                     OR EXISTS(
                       SELECT 1 FROM jsonb_array_elements(
                         CASE WHEN jsonb_typeof(v_memory->'npcs')='array' THEN v_memory->'npcs' ELSE '[]'::jsonb END
                       ) n(value)
                       WHERE coalesce(n.value->>'key',
                         CASE WHEN n.value->>'id' LIKE 'npc:%' THEN n.value->>'id' END,
                         CASE WHEN n.value->>'npc_id' LIKE 'npc:%' THEN n.value->>'npc_id' END,
                         public.dnd_npc_key_from_name_a1632(n.value->>'name'))=ids.value
                     )
                   ) AS valid
              FROM jsonb_array_elements_text(v_ne->'active_scene_npc_ids')
                   WITH ORDINALITY AS ids(value,ordinality)
          ) selected;

        IF (SELECT count(*)=count(DISTINCT value)
              FROM jsonb_array_elements_text(v_ne->'active_scene_npc_ids') AS ids(value)) IS NOT TRUE THEN
          v_scene_projection_valid:=false;
        END IF;
      ELSE
        v_scene_projection_valid:=false;
      END IF;
    ELSE
      -- Compatibility for older direct V4 callers without a request-scoped roster.
      SELECT coalesce(jsonb_agg(to_jsonb(scene.npc_id) ORDER BY scene.ordinality),'[]'::jsonb)
        INTO v_scene_npc_ids
        FROM (
          SELECT candidate.npc_id,min(candidate.ordinality) AS ordinality
            FROM (
              SELECT n.ordinality,
                     (
                       SELECT ids.candidate
                         FROM (VALUES
                           (n.value->>'key',1),
                           (n.value->>'id',2),
                           (n.value->>'npc_id',3)
                         ) AS ids(candidate,priority)
                        WHERE left(ids.candidate,4)='npc:'
                          AND regexp_replace(ids.candidate,'^npc:[a-z0-9]+(-[a-z0-9]+)*','')=''
                        ORDER BY ids.priority
                        LIMIT 1
                     ) AS npc_id
                FROM jsonb_array_elements(
                  CASE WHEN jsonb_typeof(v_memory->'npcs')='array' THEN v_memory->'npcs' ELSE '[]'::jsonb END
                ) WITH ORDINALITY AS n(value,ordinality)
               WHERE n.value->'in_scene'='true'::jsonb
                  OR n.value->'is_present'='true'::jsonb
                  OR n.value->'present'='true'::jsonb
                  OR lower(coalesce(n.value->>'scene_presence',''))='present'
            ) candidate
           WHERE candidate.npc_id IS NOT NULL
           GROUP BY candidate.npc_id
           ORDER BY min(candidate.ordinality)
           LIMIT 8
        ) scene;
      v_scene_projection_valid:=true;
    END IF;

    SELECT coalesce(jsonb_agg(to_jsonb(facts.ref) ORDER BY facts.ref),'[]'::jsonb)
      INTO v_scene_fact_refs
      FROM (
        SELECT DISTINCT coalesce(c.value->>'id',c.value->>'key',c.value->>'clue_id') AS ref
          FROM jsonb_array_elements(
            CASE WHEN jsonb_typeof(v_memory->'clues')='array' THEN v_memory->'clues' ELSE '[]'::jsonb END
          ) AS c(value)
      ) facts
     WHERE nullif(btrim(facts.ref),'') IS NOT NULL;

    IF v_scene_projection_valid THEN
      INSERT INTO public.narrative_session_state(
        room_id,active_scene_npc_ids,active_scene_fact_refs,updated_at
      )
      VALUES(v_room_id,v_scene_npc_ids,v_scene_fact_refs,now())
      ON CONFLICT(room_id) DO UPDATE SET
        active_scene_npc_ids=EXCLUDED.active_scene_npc_ids,
        active_scene_fact_refs=EXCLUDED.active_scene_fact_refs,
        updated_at=EXCLUDED.updated_at;
    END IF;
  END IF;

  UPDATE public.dnd_gm_update_v4_receipts
     SET mechanical_digest=coalesce(mechanical_digest,v_mechanical_digest),
         accepted_turn_no=coalesce(accepted_turn_no,v_accepted_turn),
         mechanical_payload=coalesce(mechanical_payload,v_mechanical_update)
   WHERE room_id=v_room_id AND request_id=v_request_id;

  IF NOT (p_update ? 'ne') THEN
    RETURN v_mechanical_result || jsonb_build_object(
      'mechanical_status',CASE WHEN coalesce((v_mechanical_result->>'idempotent_replay')::boolean,false) THEN 'replayed' ELSE 'applied' END,
      'narrative_status','not_provided'
    );
  END IF;

  v_ne := p_update->'ne';
  v_reply_lower := lower(public.dnd_strip_auto_roll_markers_a1632(p_reply));

  -- Anlatı alt işlemi. Beklenen şema/semantik hataları yakalanır; base V4 işlemi
  -- ve mekanik receipt dış blokta kaldığından korunur. Beklenmeyen anlatı depolama hataları kodlanarak fail-open döner.
  BEGIN
    IF jsonb_typeof(v_ne) IS DISTINCT FROM 'object'
       OR NOT public.dnd_json_object_keys_allowed_a1632(v_ne,ARRAY['v','turn_id','tone','active_hooks','resolved_hooks','telemetry_summary','state_updates'])
       OR NOT (v_ne ?& ARRAY['v','turn_id','tone','active_hooks','resolved_hooks','telemetry_summary','state_updates']) THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF NOT public.dnd_json_integer_valid_a1632(v_ne->'v',2,2)
       OR jsonb_typeof(v_ne->'turn_id') IS DISTINCT FROM 'string' OR char_length(btrim(v_ne->>'turn_id'))<1 OR char_length(v_ne->>'turn_id')>120
       OR jsonb_typeof(v_ne->'tone') IS DISTINCT FROM 'string'
       OR coalesce(v_ne->>'tone','') NOT IN ('cheerful','playful_flirt','tense','dramatic','melancholic','matter_of_fact')
       OR NOT public.dnd_json_string_array_valid_a1632(v_ne->'active_hooks',3,200)
       OR NOT public.dnd_json_string_array_valid_a1632(v_ne->'resolved_hooks',2,200) THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF jsonb_typeof(v_ne->'telemetry_summary') IS DISTINCT FROM 'object'
       OR NOT public.dnd_json_object_keys_allowed_a1632(v_ne->'telemetry_summary',ARRAY['ended_with_question','npc_reactions','tension_delta','travel_days_elapsed','romance_delta','jealousy_delta','trust_delta'])
       OR NOT ((v_ne->'telemetry_summary') ?& ARRAY['ended_with_question','npc_reactions','tension_delta','travel_days_elapsed'])
       OR jsonb_typeof(v_ne #> '{telemetry_summary,ended_with_question}') IS DISTINCT FROM 'boolean'
       OR NOT public.dnd_json_string_array_valid_a1632(v_ne #> '{telemetry_summary,npc_reactions}',2,200) THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF NOT public.dnd_json_integer_valid_a1632(v_ne #> '{telemetry_summary,tension_delta}',-50,50)
       OR NOT public.dnd_json_integer_valid_a1632(v_ne #> '{telemetry_summary,travel_days_elapsed}',0,36500) THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF (v_ne #> '{telemetry_summary,romance_delta}') IS NOT NULL AND
       NOT public.dnd_json_integer_valid_a1632(v_ne #> '{telemetry_summary,romance_delta}',-30,30) THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF (v_ne #> '{telemetry_summary,jealousy_delta}') IS NOT NULL AND
       NOT public.dnd_json_integer_valid_a1632(v_ne #> '{telemetry_summary,jealousy_delta}',-30,50) THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF (v_ne #> '{telemetry_summary,trust_delta}') IS NOT NULL AND
       NOT public.dnd_json_integer_valid_a1632(v_ne #> '{telemetry_summary,trust_delta}',-50,50) THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;

    IF jsonb_typeof(v_ne->'state_updates') IS DISTINCT FROM 'object'
       OR NOT public.dnd_json_object_keys_allowed_a1632(v_ne->'state_updates',ARRAY['relationship_deltas','npc_knowledge_updates'])
       OR NOT ((v_ne->'state_updates') ?& ARRAY['relationship_deltas','npc_knowledge_updates']) THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF jsonb_typeof(v_ne #> '{state_updates,relationship_deltas}') IS DISTINCT FROM 'array' THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF jsonb_array_length(v_ne #> '{state_updates,relationship_deltas}') > 4 THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF jsonb_typeof(v_ne #> '{state_updates,npc_knowledge_updates}') IS DISTINCT FROM 'array' THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF jsonb_array_length(v_ne #> '{state_updates,npc_knowledge_updates}') > 2 THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;

    -- Schema pass. Request and logical-turn locks serialize all narrative writes.
    PERFORM pg_advisory_xact_lock(hashtextextended(v_room_id::text||':narrative-request:'||v_request_id::text,0));
    PERFORM pg_advisory_xact_lock(hashtextextended(v_room_id::text||':narrative-turn:'||v_accepted_turn::text,0));
    v_narrative_digest := md5(v_ne::text);

    SELECT * INTO v_old_narrative FROM public.narrative_receipts
     WHERE room_id=v_room_id AND request_id=v_request_id FOR UPDATE;
    IF FOUND THEN
      IF v_old_narrative.narrative_digest=v_narrative_digest THEN
        v_narrative_status:='replayed'; v_narrative_code:='NE_REPLAYED';
        v_narrative_result:=v_old_narrative.response_json;
      ELSE
        v_narrative_status:='conflict'; v_narrative_code:='NE_DIGEST_CONFLICT';
      END IF;
      RETURN v_mechanical_result || jsonb_build_object(
        'mechanical_status',CASE WHEN coalesce((v_mechanical_result->>'idempotent_replay')::boolean,false) THEN 'replayed' ELSE 'applied' END,
        'narrative_status',v_narrative_status,'narrative_code',v_narrative_code,'narrative_result',v_narrative_result
      );
    END IF;
    IF EXISTS(SELECT 1 FROM public.narrative_receipts r WHERE r.room_id=v_room_id AND r.logical_turn_key=v_logical_turn_key) THEN
      v_narrative_status:='conflict'; v_narrative_code:='NE_LOGICAL_TURN_CONFLICT';
      RETURN v_mechanical_result || jsonb_build_object(
        'mechanical_status',CASE WHEN coalesce((v_mechanical_result->>'idempotent_replay')::boolean,false) THEN 'replayed' ELSE 'applied' END,
        'narrative_status',v_narrative_status,'narrative_code',v_narrative_code
      );
    END IF;

    -- Semantik: bütün kayıtlar önce doğrulanır; tek hata tüm alt işlemi geri alır.
    SELECT * INTO v_session FROM public.narrative_session_state WHERE room_id=v_room_id FOR UPDATE;
    IF NOT FOUND THEN
      INSERT INTO public.narrative_session_state(room_id) VALUES(v_room_id) RETURNING * INTO v_session;
    END IF;

    FOR v_item IN SELECT value FROM jsonb_array_elements(v_ne #> '{state_updates,relationship_deltas}')
    LOOP
      IF jsonb_typeof(v_item) IS DISTINCT FROM 'object'
         OR NOT public.dnd_json_object_keys_allowed_a1632(v_item,ARRAY['pair_npc_id','pair_player_id','pair_trust_delta','pair_romance_delta','pair_jealousy_delta'])
         OR NOT (v_item ?& ARRAY['pair_npc_id','pair_player_id','pair_trust_delta','pair_romance_delta','pair_jealousy_delta'])
         OR jsonb_typeof(v_item->'pair_npc_id') IS DISTINCT FROM 'string' OR char_length(v_item->>'pair_npc_id')>100
         OR jsonb_typeof(v_item->'pair_player_id') IS DISTINCT FROM 'string'
         OR NOT public.dnd_json_integer_valid_a1632(v_item->'pair_trust_delta',-50,50)
         OR NOT public.dnd_json_integer_valid_a1632(v_item->'pair_romance_delta',-30,30)
         OR NOT public.dnd_json_integer_valid_a1632(v_item->'pair_jealousy_delta',-30,50) THEN
        RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
      END IF;
      v_pair_npc:=v_item->>'pair_npc_id';
      BEGIN v_pair_player:=(v_item->>'pair_player_id')::uuid;
      EXCEPTION WHEN OTHERS THEN RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_REL_KEY_INVALID'; END;
      v_trust:=(v_item->>'pair_trust_delta')::integer;
      v_romance:=(v_item->>'pair_romance_delta')::integer;
      v_jealousy:=(v_item->>'pair_jealousy_delta')::integer;
      IF v_trust NOT BETWEEN -50 AND 50 OR v_romance NOT BETWEEN -30 AND 30 OR v_jealousy NOT BETWEEN -30 AND 50 THEN
        RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
      END IF;
      IF v_pair_npc !~ '^npc:[a-z0-9]+(-[a-z0-9]+)*$'
         OR (NOT EXISTS(SELECT 1 FROM public.dnd_atlas_entries a WHERE a.room_id=v_room_id AND a.entry_type='npc' AND a.entry_key=v_pair_npc)
             AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(v_memory->'npcs','[]'::jsonb)) n(value)
               WHERE coalesce(n.value->>'key',CASE WHEN n.value->>'id' LIKE 'npc:%' THEN n.value->>'id' END,
                 CASE WHEN n.value->>'npc_id' LIKE 'npc:%' THEN n.value->>'npc_id' END,
                 public.dnd_npc_key_from_name_a1632(n.value->>'name'))=v_pair_npc))
         OR NOT EXISTS(SELECT 1 FROM public.dnd_players p WHERE p.id=v_pair_player AND p.room_id=v_room_id AND p.role='player') THEN
        RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_REL_KEY_INVALID';
      END IF;
      IF (v_pair_npc||':'||v_pair_player::text)=ANY(v_seen_pairs) THEN RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_ATOMIC_STATE_REJECTED: duplicate relationship pair'; END IF;
      v_seen_pairs:=array_append(v_seen_pairs,v_pair_npc||':'||v_pair_player::text);
    END LOOP;

    FOR v_item IN SELECT value FROM jsonb_array_elements(v_ne #> '{state_updates,npc_knowledge_updates}')
    LOOP
      IF jsonb_typeof(v_item) IS DISTINCT FROM 'object'
         OR NOT public.dnd_json_object_keys_allowed_a1632(v_item,ARRAY['knowledge_npc_id','known_fact_refs','learned_fact_refs','unaware_fact_refs'])
         OR NOT (v_item ?& ARRAY['knowledge_npc_id','known_fact_refs','learned_fact_refs','unaware_fact_refs'])
         OR jsonb_typeof(v_item->'knowledge_npc_id') IS DISTINCT FROM 'string'
         OR NOT public.dnd_json_string_array_valid_a1632(v_item->'known_fact_refs',80,160)
         OR NOT public.dnd_json_string_array_valid_a1632(v_item->'learned_fact_refs',40,160)
         OR NOT public.dnd_json_string_array_valid_a1632(v_item->'unaware_fact_refs',80,160) THEN
        RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
      END IF;
      v_pair_npc:=v_item->>'knowledge_npc_id';
      IF v_pair_npc !~ '^npc:[a-z0-9]+(-[a-z0-9]+)*$'
         OR v_pair_npc=ANY(v_seen_npcs)
         OR NOT (v_session.active_scene_npc_ids ? v_pair_npc)
         OR (NOT EXISTS(SELECT 1 FROM public.dnd_atlas_entries a WHERE a.room_id=v_room_id AND a.entry_type='npc' AND a.entry_key=v_pair_npc)
             AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(v_memory->'npcs','[]'::jsonb)) n(value)
               WHERE coalesce(n.value->>'key',CASE WHEN n.value->>'id' LIKE 'npc:%' THEN n.value->>'id' END,
                 CASE WHEN n.value->>'npc_id' LIKE 'npc:%' THEN n.value->>'npc_id' END,
                 public.dnd_npc_key_from_name_a1632(n.value->>'name'))=v_pair_npc)) THEN
        RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_AWARENESS_REJECTED';
      END IF;
      v_seen_npcs:=array_append(v_seen_npcs,v_pair_npc);
      FOR v_ref IN SELECT value #>> '{}' FROM jsonb_array_elements(v_item->'learned_fact_refs')
      LOOP
        IF NOT (v_session.active_scene_fact_refs ? v_ref) THEN
          RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_AWARENESS_REJECTED';
        END IF;
        SELECT a.name INTO v_npc_name FROM public.dnd_atlas_entries a
         WHERE a.room_id=v_room_id AND a.entry_type='npc' AND a.entry_key=v_pair_npc;
        IF v_npc_name IS NULL THEN
          SELECT n.value->>'name' INTO v_npc_name
            FROM jsonb_array_elements(coalesce(v_memory->'npcs','[]'::jsonb)) n(value)
           WHERE coalesce(n.value->>'key',CASE WHEN n.value->>'id' LIKE 'npc:%' THEN n.value->>'id' END,
             public.dnd_npc_key_from_name_a1632(n.value->>'name'))=v_pair_npc LIMIT 1;
        END IF;
        SELECT coalesce(c.value->>'title',c.value->>'name',c.value->>'label',c.value->>'summary')
          INTO v_fact_title
          FROM jsonb_array_elements(coalesce(v_memory->'clues','[]'::jsonb)) c(value)
         WHERE coalesce(c.value->>'id',c.value->>'key',c.value->>'clue_id')=v_ref LIMIT 1;
        -- Öğrenme ancak GM anlatısında NPC adı + ipucu adı + öğrenme/duyma/görme
        -- fiili açıkça bulunuyorsa kabul edilir. Bu metinsel kanıt; görüş/işitme geometrisi değildir.
        IF coalesce(v_npc_name,'')='' OR coalesce(v_fact_title,'')=''
           OR position(lower(v_npc_name) in v_reply_lower)=0
           OR position(lower(v_fact_title) in v_reply_lower)=0
           OR v_reply_lower !~ '(öğren|duy|gör|fark et|itiraf|açıkla|anlat|söyle)' THEN
          RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_AWARENESS_REJECTED';
        END IF;
      END LOOP;
      IF EXISTS (
        SELECT 1 FROM jsonb_array_elements_text(v_item->'known_fact_refs') k(value)
        JOIN jsonb_array_elements_text(v_item->'unaware_fact_refs') u(value) ON k.value=u.value
      ) OR EXISTS (
        SELECT 1 FROM jsonb_array_elements_text(v_item->'learned_fact_refs') k(value)
        JOIN jsonb_array_elements_text(v_item->'unaware_fact_refs') u(value) ON k.value=u.value
      ) THEN RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_AWARENESS_REJECTED'; END IF;

      SELECT known_fact_refs,unaware_fact_refs,private_agenda INTO v_old_known,v_old_unaware,v_old_agenda
        FROM public.narrative_npc_memory WHERE room_id=v_room_id AND npc_id=v_pair_npc FOR UPDATE;
      v_old_known:=coalesce(v_old_known,'[]'::jsonb);v_old_unaware:=coalesce(v_old_unaware,'[]'::jsonb);
      FOR v_ref IN SELECT value #>> '{}' FROM jsonb_array_elements(v_item->'known_fact_refs')
      LOOP
        IF NOT (v_old_known ? v_ref) AND NOT ((v_item->'learned_fact_refs') ? v_ref) THEN
          RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_AWARENESS_REJECTED';
        END IF;
      END LOOP;
      FOR v_ref IN SELECT value #>> '{}' FROM jsonb_array_elements(v_item->'unaware_fact_refs')
      LOOP
        IF NOT (v_session.active_scene_fact_refs ? v_ref) AND NOT (v_old_unaware ? v_ref) THEN
          RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_AWARENESS_REJECTED';
        END IF;
      END LOOP;
    END LOOP;

    -- Bütün semantik kontroller geçti. Şimdi kayıtlar yazılır; herhangi bir DB hatası
    -- bu iç BEGIN/EXCEPTION bloğunun alt işlemini tamamen geri alır.
    FOR v_item IN SELECT value FROM jsonb_array_elements(v_ne #> '{state_updates,relationship_deltas}')
    LOOP
      v_pair_npc:=v_item->>'pair_npc_id'; v_pair_player:=(v_item->>'pair_player_id')::uuid;
      INSERT INTO public.narrative_relationships(room_id,npc_id,player_id)
      VALUES(v_room_id,v_pair_npc,v_pair_player) ON CONFLICT(room_id,npc_id,player_id) DO NOTHING;
      UPDATE public.narrative_relationships
         SET trust=greatest(-100,least(100,trust+(v_item->>'pair_trust_delta')::integer)),
             romance=greatest(-50,least(100,romance+(v_item->>'pair_romance_delta')::integer)),
             jealousy=greatest(0,least(100,jealousy+(v_item->>'pair_jealousy_delta')::integer)),
             updated_at=now()
       WHERE room_id=v_room_id AND npc_id=v_pair_npc AND player_id=v_pair_player;
    END LOOP;

    FOR v_item IN SELECT value FROM jsonb_array_elements(v_ne #> '{state_updates,npc_knowledge_updates}')
    LOOP
      v_pair_npc:=v_item->>'knowledge_npc_id';
      SELECT known_fact_refs,unaware_fact_refs,private_agenda INTO v_old_known,v_old_unaware,v_old_agenda
        FROM public.narrative_npc_memory WHERE room_id=v_room_id AND npc_id=v_pair_npc FOR UPDATE;
      v_old_known:=coalesce(v_old_known,'[]'::jsonb);v_old_unaware:=coalesce(v_old_unaware,'[]'::jsonb);
      SELECT coalesce(jsonb_agg(DISTINCT value),'[]'::jsonb) INTO v_known
        FROM (SELECT jsonb_array_elements_text(v_old_known) AS value UNION ALL
              SELECT jsonb_array_elements_text(v_item->'learned_fact_refs') AS value) x;
      SELECT coalesce(jsonb_agg(DISTINCT value),'[]'::jsonb) INTO v_unaware
        FROM (SELECT jsonb_array_elements_text(v_old_unaware) AS value UNION ALL
              SELECT jsonb_array_elements_text(v_item->'unaware_fact_refs') AS value) x
       WHERE NOT (v_known ? value);
      INSERT INTO public.narrative_npc_memory(room_id,npc_id,private_agenda,known_fact_refs,unaware_fact_refs)
      VALUES(v_room_id,v_pair_npc,coalesce(v_old_agenda,''),v_known,v_unaware)
      ON CONFLICT(room_id,npc_id) DO UPDATE SET
        known_fact_refs=EXCLUDED.known_fact_refs,unaware_fact_refs=EXCLUDED.unaware_fact_refs,updated_at=now();
    END LOOP;

    v_narrative_digest := md5(v_ne::text);
    v_combat_active := jsonb_typeof(v_mechanical_update #> '{memory,combat}')='object'
                       AND coalesce((v_mechanical_update #>> '{memory,combat,active}')::boolean,false);
    v_ends_question := right(regexp_replace(public.dnd_strip_auto_roll_markers_a1632(p_reply),'[[:space:]"”’)]*$',''),1)='?';
    v_q_before:=v_session.q_streak;
    v_q_after:=CASE WHEN v_combat_active THEN 0 WHEN v_ends_question THEN least(1000,v_q_before+1) ELSE 0 END;

    UPDATE public.narrative_session_state
       SET q_streak=v_q_after,
           last_tone=v_ne->>'tone',
           last_npc_reactions=v_ne #> '{telemetry_summary,npc_reactions}',
           tension=greatest(0,least(100,tension+(v_ne #>> '{telemetry_summary,tension_delta}')::integer)),
           active_hooks=v_ne->'active_hooks',
           resolved_hooks=(SELECT coalesce(jsonb_agg(DISTINCT value),'[]'::jsonb)
                             FROM (SELECT jsonb_array_elements_text(resolved_hooks) AS value
                                   UNION ALL SELECT jsonb_array_elements_text(v_ne->'resolved_hooks') AS value) z),
           last_applied_turn_no=v_accepted_turn,
           last_travel_days_elapsed=(v_ne #>> '{telemetry_summary,travel_days_elapsed}')::integer,
           updated_at=now()
     WHERE room_id=v_room_id;

    v_narrative_result:=jsonb_build_object('q_streak_before',v_q_before,'q_streak_after',v_q_after,
      'relationships_applied',jsonb_array_length(v_ne #> '{state_updates,relationship_deltas}'),
      'npc_knowledge_applied',jsonb_array_length(v_ne #> '{state_updates,npc_knowledge_updates}'));
    INSERT INTO public.narrative_receipts(room_id,request_id,mechanical_digest,narrative_digest,
      accepted_turn_no,logical_turn_key,status,response_json)
    VALUES(v_room_id,v_request_id,v_mechanical_digest,v_narrative_digest,v_accepted_turn,
      v_logical_turn_key,'applied',v_narrative_result);
    v_narrative_status:='applied';
  EXCEPTION
    WHEN SQLSTATE 'PZ001' THEN
      v_narrative_status:='rejected'; v_narrative_code:='NE_SCHEMA_INVALID';
    WHEN SQLSTATE 'PZ002' THEN
      GET STACKED DIAGNOSTICS v_narrative_detail_code = MESSAGE_TEXT;
      v_narrative_status:='rejected'; v_narrative_code:='NE_ATOMIC_STATE_REJECTED';
    WHEN unique_violation THEN
      v_narrative_status:='conflict'; v_narrative_code:='NE_LOGICAL_TURN_CONFLICT';
    WHEN OTHERS THEN
      GET STACKED DIAGNOSTICS v_narrative_sqlstate = RETURNED_SQLSTATE;
      v_narrative_status:='failed_open'; v_narrative_code:='NE_STORAGE_ERROR';
  END;

  RETURN v_mechanical_result || jsonb_build_object(
    'mechanical_status',CASE WHEN coalesce((v_mechanical_result->>'idempotent_replay')::boolean,false) THEN 'replayed' ELSE 'applied' END,
    'mechanical_digest',v_mechanical_digest,
    'narrative_status',v_narrative_status,
    'narrative_code',v_narrative_code,
    'narrative_sqlstate',v_narrative_sqlstate,
    'narrative_detail_code',v_narrative_detail_code,
    'narrative_digest',v_narrative_digest,
    'narrative_result',v_narrative_result
  );
END;
$function$;

      ) OR (SELECT count(*)<>count(DISTINCT value)
              FROM jsonb_array_elements_text(v_ne->'active_scene_npc_ids') AS ids(value)) THEN
        RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
      END IF;
      IF EXISTS(
        SELECT 1 FROM jsonb_array_elements_text(v_ne->'active_scene_npc_ids') AS ids(value)
         WHERE NOT EXISTS(SELECT 1 FROM public.dnd_atlas_entries a
           WHERE a.room_id=v_room_id AND a.entry_type='npc' AND a.entry_key=ids.value)
           AND NOT EXISTS(
             SELECT 1 FROM jsonb_array_elements(
               CASE WHEN jsonb_typeof(v_memory->'npcs')='array' THEN v_memory->'npcs' ELSE '[]'::jsonb END
             ) n(value)
              WHERE coalesce(n.value->>'key',
                CASE WHEN n.value->>'id' LIKE 'npc:%' THEN n.value->>'id' END,
                CASE WHEN n.value->>'npc_id' LIKE 'npc:%' THEN n.value->>'npc_id' END,
                public.dnd_npc_key_from_name_a1632(n.value->>'name'))=ids.value
           )
      ) THEN
        RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_AWARENESS_REJECTED';
      END IF;
    END IF;

    IF NOT public.dnd_json_integer_valid_a1632(v_ne->'v',2,2)
       OR jsonb_typeof(v_ne->'turn_id') IS DISTINCT FROM 'string' OR char_length(btrim(v_ne->>'turn_id'))<1 OR char_length(v_ne->>'turn_id')>120
       OR jsonb_typeof(v_ne->'tone') IS DISTINCT FROM 'string'
       OR coalesce(v_ne->>'tone','') NOT IN ('cheerful','playful_flirt','tense','dramatic','melancholic','matter_of_fact')
       OR NOT public.dnd_json_string_array_valid_a1632(v_ne->'active_hooks',3,200)
       OR NOT public.dnd_json_string_array_valid_a1632(v_ne->'resolved_hooks',2,200) THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF jsonb_typeof(v_ne->'telemetry_summary') IS DISTINCT FROM 'object'
       OR NOT public.dnd_json_object_keys_allowed_a1632(v_ne->'telemetry_summary',ARRAY['ended_with_question','npc_reactions','tension_delta','travel_days_elapsed','romance_delta','jealousy_delta','trust_delta'])
       OR NOT ((v_ne->'telemetry_summary') ?& ARRAY['ended_with_question','npc_reactions','tension_delta','travel_days_elapsed'])
       OR jsonb_typeof(v_ne #> '{telemetry_summary,ended_with_question}') IS DISTINCT FROM 'boolean'
       OR NOT public.dnd_json_string_array_valid_a1632(v_ne #> '{telemetry_summary,npc_reactions}',2,200) THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF NOT public.dnd_json_integer_valid_a1632(v_ne #> '{telemetry_summary,tension_delta}',-50,50)
       OR NOT public.dnd_json_integer_valid_a1632(v_ne #> '{telemetry_summary,travel_days_elapsed}',0,36500) THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF (v_ne #> '{telemetry_summary,romance_delta}') IS NOT NULL AND
       NOT public.dnd_json_integer_valid_a1632(v_ne #> '{telemetry_summary,romance_delta}',-30,30) THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF (v_ne #> '{telemetry_summary,jealousy_delta}') IS NOT NULL AND
       NOT public.dnd_json_integer_valid_a1632(v_ne #> '{telemetry_summary,jealousy_delta}',-30,50) THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF (v_ne #> '{telemetry_summary,trust_delta}') IS NOT NULL AND
       NOT public.dnd_json_integer_valid_a1632(v_ne #> '{telemetry_summary,trust_delta}',-50,50) THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;

    IF jsonb_typeof(v_ne->'state_updates') IS DISTINCT FROM 'object'
       OR NOT public.dnd_json_object_keys_allowed_a1632(v_ne->'state_updates',ARRAY['relationship_deltas','npc_knowledge_updates'])
       OR NOT ((v_ne->'state_updates') ?& ARRAY['relationship_deltas','npc_knowledge_updates']) THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF jsonb_typeof(v_ne #> '{state_updates,relationship_deltas}') IS DISTINCT FROM 'array' THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF jsonb_array_length(v_ne #> '{state_updates,relationship_deltas}') > 4 THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF jsonb_typeof(v_ne #> '{state_updates,npc_knowledge_updates}') IS DISTINCT FROM 'array' THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF jsonb_array_length(v_ne #> '{state_updates,npc_knowledge_updates}') > 2 THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;

    -- Schema pass. Request and logical-turn locks serialize all narrative writes.
    PERFORM pg_advisory_xact_lock(hashtextextended(v_room_id::text||':narrative-request:'||v_request_id::text,0));
    PERFORM pg_advisory_xact_lock(hashtextextended(v_room_id::text||':narrative-turn:'||v_accepted_turn::text,0));
    v_narrative_digest := md5(v_ne::text);

    SELECT * INTO v_old_narrative FROM public.narrative_receipts
     WHERE room_id=v_room_id AND request_id=v_request_id FOR UPDATE;
    IF FOUND THEN
      IF v_old_narrative.narrative_digest=v_narrative_digest THEN
        v_narrative_status:='replayed'; v_narrative_code:='NE_REPLAYED';
        v_narrative_result:=v_old_narrative.response_json;
      ELSE
        v_narrative_status:='conflict'; v_narrative_code:='NE_DIGEST_CONFLICT';
      END IF;
      RETURN v_mechanical_result || jsonb_build_object(
        'mechanical_status',CASE WHEN coalesce((v_mechanical_result->>'idempotent_replay')::boolean,false) THEN 'replayed' ELSE 'applied' END,
        'narrative_status',v_narrative_status,'narrative_code',v_narrative_code,'narrative_result',v_narrative_result
      );
    END IF;
    IF EXISTS(SELECT 1 FROM public.narrative_receipts r WHERE r.room_id=v_room_id AND r.logical_turn_key=v_logical_turn_key) THEN
      v_narrative_status:='conflict'; v_narrative_code:='NE_LOGICAL_TURN_CONFLICT';
      RETURN v_mechanical_result || jsonb_build_object(
        'mechanical_status',CASE WHEN coalesce((v_mechanical_result->>'idempotent_replay')::boolean,false) THEN 'replayed' ELSE 'applied' END,
        'narrative_status',v_narrative_status,'narrative_code',v_narrative_code
      );
    END IF;

    -- Semantik: bütün kayıtlar önce doğrulanır; tek hata tüm alt işlemi geri alır.
    SELECT * INTO v_session FROM public.narrative_session_state WHERE room_id=v_room_id FOR UPDATE;
    IF NOT FOUND THEN
      INSERT INTO public.narrative_session_state(room_id) VALUES(v_room_id) RETURNING * INTO v_session;
    END IF;

    FOR v_item IN SELECT value FROM jsonb_array_elements(v_ne #> '{state_updates,relationship_deltas}')
    LOOP
      IF jsonb_typeof(v_item) IS DISTINCT FROM 'object'
         OR NOT public.dnd_json_object_keys_allowed_a1632(v_item,ARRAY['pair_npc_id','pair_player_id','pair_trust_delta','pair_romance_delta','pair_jealousy_delta'])
         OR NOT (v_item ?& ARRAY['pair_npc_id','pair_player_id','pair_trust_delta','pair_romance_delta','pair_jealousy_delta'])
         OR jsonb_typeof(v_item->'pair_npc_id') IS DISTINCT FROM 'string' OR char_length(v_item->>'pair_npc_id')>100
         OR jsonb_typeof(v_item->'pair_player_id') IS DISTINCT FROM 'string'
         OR NOT public.dnd_json_integer_valid_a1632(v_item->'pair_trust_delta',-50,50)
         OR NOT public.dnd_json_integer_valid_a1632(v_item->'pair_romance_delta',-30,30)
         OR NOT public.dnd_json_integer_valid_a1632(v_item->'pair_jealousy_delta',-30,50) THEN
        RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
      END IF;
      v_pair_npc:=v_item->>'pair_npc_id';
      BEGIN v_pair_player:=(v_item->>'pair_player_id')::uuid;
      EXCEPTION WHEN OTHERS THEN RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_REL_KEY_INVALID'; END;
      v_trust:=(v_item->>'pair_trust_delta')::integer;
      v_romance:=(v_item->>'pair_romance_delta')::integer;
      v_jealousy:=(v_item->>'pair_jealousy_delta')::integer;
      IF v_trust NOT BETWEEN -50 AND 50 OR v_romance NOT BETWEEN -30 AND 30 OR v_jealousy NOT BETWEEN -30 AND 50 THEN
        RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
      END IF;
      IF v_pair_npc !~ '^npc:[a-z0-9]+(-[a-z0-9]+)*$'
         OR (NOT EXISTS(SELECT 1 FROM public.dnd_atlas_entries a WHERE a.room_id=v_room_id AND a.entry_type='npc' AND a.entry_key=v_pair_npc)
             AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(v_memory->'npcs','[]'::jsonb)) n(value)
               WHERE coalesce(n.value->>'key',CASE WHEN n.value->>'id' LIKE 'npc:%' THEN n.value->>'id' END,
                 CASE WHEN n.value->>'npc_id' LIKE 'npc:%' THEN n.value->>'npc_id' END,
                 public.dnd_npc_key_from_name_a1632(n.value->>'name'))=v_pair_npc))
         OR NOT EXISTS(SELECT 1 FROM public.dnd_players p WHERE p.id=v_pair_player AND p.room_id=v_room_id AND p.role='player') THEN
        RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_REL_KEY_INVALID';
      END IF;
      IF (v_pair_npc||':'||v_pair_player::text)=ANY(v_seen_pairs) THEN RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_ATOMIC_STATE_REJECTED: duplicate relationship pair'; END IF;
      v_seen_pairs:=array_append(v_seen_pairs,v_pair_npc||':'||v_pair_player::text);
    END LOOP;

    FOR v_item IN SELECT value FROM jsonb_array_elements(v_ne #> '{state_updates,npc_knowledge_updates}')
    LOOP
      IF jsonb_typeof(v_item) IS DISTINCT FROM 'object'
         OR NOT public.dnd_json_object_keys_allowed_a1632(v_item,ARRAY['knowledge_npc_id','known_fact_refs','learned_fact_refs','unaware_fact_refs'])
         OR NOT (v_item ?& ARRAY['knowledge_npc_id','known_fact_refs','learned_fact_refs','unaware_fact_refs'])
         OR jsonb_typeof(v_item->'knowledge_npc_id') IS DISTINCT FROM 'string'
         OR NOT public.dnd_json_string_array_valid_a1632(v_item->'known_fact_refs',80,160)
         OR NOT public.dnd_json_string_array_valid_a1632(v_item->'learned_fact_refs',40,160)
         OR NOT public.dnd_json_string_array_valid_a1632(v_item->'unaware_fact_refs',80,160) THEN
        RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
      END IF;
      v_pair_npc:=v_item->>'knowledge_npc_id';
      IF v_pair_npc !~ '^npc:[a-z0-9]+(-[a-z0-9]+)*$'
         OR v_pair_npc=ANY(v_seen_npcs)
         OR NOT (v_session.active_scene_npc_ids ? v_pair_npc)
         OR (NOT EXISTS(SELECT 1 FROM public.dnd_atlas_entries a WHERE a.room_id=v_room_id AND a.entry_type='npc' AND a.entry_key=v_pair_npc)
             AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(v_memory->'npcs','[]'::jsonb)) n(value)
               WHERE coalesce(n.value->>'key',CASE WHEN n.value->>'id' LIKE 'npc:%' THEN n.value->>'id' END,
                 CASE WHEN n.value->>'npc_id' LIKE 'npc:%' THEN n.value->>'npc_id' END,
                 public.dnd_npc_key_from_name_a1632(n.value->>'name'))=v_pair_npc)) THEN
        RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_AWARENESS_REJECTED';
      END IF;
      v_seen_npcs:=array_append(v_seen_npcs,v_pair_npc);
      FOR v_ref IN SELECT value #>> '{}' FROM jsonb_array_elements(v_item->'learned_fact_refs')
      LOOP
        IF NOT (v_session.active_scene_fact_refs ? v_ref) THEN
          RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_AWARENESS_REJECTED';
        END IF;
        SELECT a.name INTO v_npc_name FROM public.dnd_atlas_entries a
         WHERE a.room_id=v_room_id AND a.entry_type='npc' AND a.entry_key=v_pair_npc;
        IF v_npc_name IS NULL THEN
          SELECT n.value->>'name' INTO v_npc_name
            FROM jsonb_array_elements(coalesce(v_memory->'npcs','[]'::jsonb)) n(value)
           WHERE coalesce(n.value->>'key',CASE WHEN n.value->>'id' LIKE 'npc:%' THEN n.value->>'id' END,
             public.dnd_npc_key_from_name_a1632(n.value->>'name'))=v_pair_npc LIMIT 1;
        END IF;
        SELECT coalesce(c.value->>'title',c.value->>'name',c.value->>'label',c.value->>'summary')
          INTO v_fact_title
          FROM jsonb_array_elements(coalesce(v_memory->'clues','[]'::jsonb)) c(value)
         WHERE coalesce(c.value->>'id',c.value->>'key',c.value->>'clue_id')=v_ref LIMIT 1;
        -- Öğrenme ancak GM anlatısında NPC adı + ipucu adı + öğrenme/duyma/görme
        -- fiili açıkça bulunuyorsa kabul edilir. Bu metinsel kanıt; görüş/işitme geometrisi değildir.
        IF coalesce(v_npc_name,'')='' OR coalesce(v_fact_title,'')=''
           OR position(lower(v_npc_name) in v_reply_lower)=0
           OR position(lower(v_fact_title) in v_reply_lower)=0
           OR v_reply_lower !~ '(öğren|duy|gör|fark et|itiraf|açıkla|anlat|söyle)' THEN
          RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_AWARENESS_REJECTED';
        END IF;
      END LOOP;
      IF EXISTS (
        SELECT 1 FROM jsonb_array_elements_text(v_item->'known_fact_refs') k(value)
        JOIN jsonb_array_elements_text(v_item->'unaware_fact_refs') u(value) ON k.value=u.value
      ) OR EXISTS (
        SELECT 1 FROM jsonb_array_elements_text(v_item->'learned_fact_refs') k(value)
        JOIN jsonb_array_elements_text(v_item->'unaware_fact_refs') u(value) ON k.value=u.value
      ) THEN RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_AWARENESS_REJECTED'; END IF;

      SELECT known_fact_refs,unaware_fact_refs,private_agenda INTO v_old_known,v_old_unaware,v_old_agenda
        FROM public.narrative_npc_memory WHERE room_id=v_room_id AND npc_id=v_pair_npc FOR UPDATE;
      v_old_known:=coalesce(v_old_known,'[]'::jsonb);v_old_unaware:=coalesce(v_old_unaware,'[]'::jsonb);
      FOR v_ref IN SELECT value #>> '{}' FROM jsonb_array_elements(v_item->'known_fact_refs')
      LOOP
        IF NOT (v_old_known ? v_ref) AND NOT ((v_item->'learned_fact_refs') ? v_ref) THEN
          RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_AWARENESS_REJECTED';
        END IF;
      END LOOP;
      FOR v_ref IN SELECT value #>> '{}' FROM jsonb_array_elements(v_item->'unaware_fact_refs')
      LOOP
        IF NOT (v_session.active_scene_fact_refs ? v_ref) AND NOT (v_old_unaware ? v_ref) THEN
          RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_AWARENESS_REJECTED';
        END IF;
      END LOOP;
    END LOOP;

    -- Bütün semantik kontroller geçti. Şimdi kayıtlar yazılır; herhangi bir DB hatası
    -- bu iç BEGIN/EXCEPTION bloğunun alt işlemini tamamen geri alır.
    FOR v_item IN SELECT value FROM jsonb_array_elements(v_ne #> '{state_updates,relationship_deltas}')
    LOOP
      v_pair_npc:=v_item->>'pair_npc_id'; v_pair_player:=(v_item->>'pair_player_id')::uuid;
      INSERT INTO public.narrative_relationships(room_id,npc_id,player_id)
      VALUES(v_room_id,v_pair_npc,v_pair_player) ON CONFLICT(room_id,npc_id,player_id) DO NOTHING;
      UPDATE public.narrative_relationships
         SET trust=greatest(-100,least(100,trust+(v_item->>'pair_trust_delta')::integer)),
             romance=greatest(-50,least(100,romance+(v_item->>'pair_romance_delta')::integer)),
             jealousy=greatest(0,least(100,jealousy+(v_item->>'pair_jealousy_delta')::integer)),
             updated_at=now()
       WHERE room_id=v_room_id AND npc_id=v_pair_npc AND player_id=v_pair_player;
    END LOOP;

    FOR v_item IN SELECT value FROM jsonb_array_elements(v_ne #> '{state_updates,npc_knowledge_updates}')
    LOOP
      v_pair_npc:=v_item->>'knowledge_npc_id';
      SELECT known_fact_refs,unaware_fact_refs,private_agenda INTO v_old_known,v_old_unaware,v_old_agenda
        FROM public.narrative_npc_memory WHERE room_id=v_room_id AND npc_id=v_pair_npc FOR UPDATE;
      v_old_known:=coalesce(v_old_known,'[]'::jsonb);v_old_unaware:=coalesce(v_old_unaware,'[]'::jsonb);
      SELECT coalesce(jsonb_agg(DISTINCT value),'[]'::jsonb) INTO v_known
        FROM (SELECT jsonb_array_elements_text(v_old_known) AS value UNION ALL
              SELECT jsonb_array_elements_text(v_item->'learned_fact_refs') AS value) x;
      SELECT coalesce(jsonb_agg(DISTINCT value),'[]'::jsonb) INTO v_unaware
        FROM (SELECT jsonb_array_elements_text(v_old_unaware) AS value UNION ALL
              SELECT jsonb_array_elements_text(v_item->'unaware_fact_refs') AS value) x
       WHERE NOT (v_known ? value);
      INSERT INTO public.narrative_npc_memory(room_id,npc_id,private_agenda,known_fact_refs,unaware_fact_refs)
      VALUES(v_room_id,v_pair_npc,coalesce(v_old_agenda,''),v_known,v_unaware)
      ON CONFLICT(room_id,npc_id) DO UPDATE SET
        known_fact_refs=EXCLUDED.known_fact_refs,unaware_fact_refs=EXCLUDED.unaware_fact_refs,updated_at=now();
    END LOOP;

    v_narrative_digest := md5(v_ne::text);
    v_combat_active := jsonb_typeof(v_mechanical_update #> '{memory,combat}')='object'
                       AND coalesce((v_mechanical_update #>> '{memory,combat,active}')::boolean,false);
    v_ends_question := right(regexp_replace(public.dnd_strip_auto_roll_markers_a1632(p_reply),'[[:space:]"”’)]*$',''),1)='?';
    v_q_before:=v_session.q_streak;
    v_q_after:=CASE WHEN v_combat_active THEN 0 WHEN v_ends_question THEN least(1000,v_q_before+1) ELSE 0 END;

    UPDATE public.narrative_session_state
       SET q_streak=v_q_after,
           last_tone=v_ne->>'tone',
           last_npc_reactions=v_ne #> '{telemetry_summary,npc_reactions}',
           tension=greatest(0,least(100,tension+(v_ne #>> '{telemetry_summary,tension_delta}')::integer)),
           active_hooks=v_ne->'active_hooks',
           resolved_hooks=(SELECT coalesce(jsonb_agg(DISTINCT value),'[]'::jsonb)
                             FROM (SELECT jsonb_array_elements_text(resolved_hooks) AS value
                                   UNION ALL SELECT jsonb_array_elements_text(v_ne->'resolved_hooks') AS value) z),
           last_applied_turn_no=v_accepted_turn,
           last_travel_days_elapsed=(v_ne #>> '{telemetry_summary,travel_days_elapsed}')::integer,
           updated_at=now()
     WHERE room_id=v_room_id;

    v_narrative_result:=jsonb_build_object('q_streak_before',v_q_before,'q_streak_after',v_q_after,
      'relationships_applied',jsonb_array_length(v_ne #> '{state_updates,relationship_deltas}'),
      'npc_knowledge_applied',jsonb_array_length(v_ne #> '{state_updates,npc_knowledge_updates}'));
    INSERT INTO public.narrative_receipts(room_id,request_id,mechanical_digest,narrative_digest,
      accepted_turn_no,logical_turn_key,status,response_json)
    VALUES(v_room_id,v_request_id,v_mechanical_digest,v_narrative_digest,v_accepted_turn,
      v_logical_turn_key,'applied',v_narrative_result);
    v_narrative_status:='applied';
  EXCEPTION
    WHEN SQLSTATE 'PZ001' THEN
      v_narrative_status:='rejected'; v_narrative_code:='NE_SCHEMA_INVALID';
    WHEN SQLSTATE 'PZ002' THEN
      GET STACKED DIAGNOSTICS v_narrative_detail_code = MESSAGE_TEXT;
      v_narrative_status:='rejected'; v_narrative_code:='NE_ATOMIC_STATE_REJECTED';
    WHEN unique_violation THEN
      v_narrative_status:='conflict'; v_narrative_code:='NE_LOGICAL_TURN_CONFLICT';
    WHEN OTHERS THEN
      GET STACKED DIAGNOSTICS v_narrative_sqlstate = RETURNED_SQLSTATE;
      v_narrative_status:='failed_open'; v_narrative_code:='NE_STORAGE_ERROR';
  END;

  RETURN v_mechanical_result || jsonb_build_object(
    'mechanical_status',CASE WHEN coalesce((v_mechanical_result->>'idempotent_replay')::boolean,false) THEN 'replayed' ELSE 'applied' END,
    'mechanical_digest',v_mechanical_digest,
    'narrative_status',v_narrative_status,
    'narrative_code',v_narrative_code,
    'narrative_sqlstate',v_narrative_sqlstate,
    'narrative_detail_code',v_narrative_detail_code,
    'narrative_digest',v_narrative_digest,
    'narrative_result',v_narrative_result
  );
END;
$function$;

                   AND (
                     EXISTS(SELECT 1 FROM public.dnd_atlas_entries a
                       WHERE a.room_id=v_room_id AND a.entry_type='npc' AND a.entry_key=ids.value)
                     OR EXISTS(
                       SELECT 1 FROM jsonb_array_elements(
                         CASE WHEN jsonb_typeof(v_memory->'npcs')='array' THEN v_memory->'npcs' ELSE '[]'::jsonb END
                       ) n(value)
                       WHERE coalesce(n.value->>'key',
                         CASE WHEN n.value->>'id' LIKE 'npc:%' THEN n.value->>'id' END,
                         CASE WHEN n.value->>'npc_id' LIKE 'npc:%' THEN n.value->>'npc_id' END,
                         public.dnd_npc_key_from_name_a1632(n.value->>'name'))=ids.value
                     )
                   ) AS valid
              FROM jsonb_array_elements_text(v_ne->'active_scene_npc_ids')
                   WITH ORDINALITY AS ids(value,ordinality)
          ) selected;

        IF (SELECT count(*)=count(DISTINCT value)
              FROM jsonb_array_elements_text(v_ne->'active_scene_npc_ids') AS ids(value)) IS NOT TRUE THEN
          v_scene_projection_valid:=false;
        END IF;
      ELSE
        v_scene_projection_valid:=false;
      END IF;
    ELSE
      -- Compatibility for older direct V4 callers without a request-scoped roster.
      SELECT coalesce(jsonb_agg(to_jsonb(scene.npc_id) ORDER BY scene.ordinality),'[]'::jsonb)
        INTO v_scene_npc_ids
        FROM (
          SELECT candidate.npc_id,min(candidate.ordinality) AS ordinality
            FROM (
              SELECT n.ordinality,
                     (
                       SELECT ids.candidate
                         FROM (VALUES
                           (n.value->>'key',1),
                           (n.value->>'id',2),
                           (n.value->>'npc_id',3)
                         ) AS ids(candidate,priority)
                        WHERE left(ids.candidate,4)='npc:'
                          AND regexp_replace(ids.candidate,'^npc:[a-z0-9]+(-[a-z0-9]+)*','')=''
                        ORDER BY ids.priority
                        LIMIT 1
                     ) AS npc_id
                FROM jsonb_array_elements(
                  CASE WHEN jsonb_typeof(v_memory->'npcs')='array' THEN v_memory->'npcs' ELSE '[]'::jsonb END
                ) WITH ORDINALITY AS n(value,ordinality)
               WHERE n.value->'in_scene'='true'::jsonb
                  OR n.value->'is_present'='true'::jsonb
                  OR n.value->'present'='true'::jsonb
                  OR lower(coalesce(n.value->>'scene_presence',''))='present'
            ) candidate
           WHERE candidate.npc_id IS NOT NULL
           GROUP BY candidate.npc_id
           ORDER BY min(candidate.ordinality)
           LIMIT 8
        ) scene;
      v_scene_projection_valid:=true;
    END IF;

    SELECT coalesce(jsonb_agg(to_jsonb(facts.ref) ORDER BY facts.ref),'[]'::jsonb)
      INTO v_scene_fact_refs
      FROM (
        SELECT DISTINCT coalesce(c.value->>'id',c.value->>'key',c.value->>'clue_id') AS ref
          FROM jsonb_array_elements(
            CASE WHEN jsonb_typeof(v_memory->'clues')='array' THEN v_memory->'clues' ELSE '[]'::jsonb END
          ) AS c(value)
      ) facts
     WHERE nullif(btrim(facts.ref),'') IS NOT NULL;

    IF v_scene_projection_valid THEN
      INSERT INTO public.narrative_session_state(
        room_id,active_scene_npc_ids,active_scene_fact_refs,updated_at
      )
      VALUES(v_room_id,v_scene_npc_ids,v_scene_fact_refs,now())
      ON CONFLICT(room_id) DO UPDATE SET
        active_scene_npc_ids=EXCLUDED.active_scene_npc_ids,
        active_scene_fact_refs=EXCLUDED.active_scene_fact_refs,
        updated_at=EXCLUDED.updated_at;
    END IF;
  END IF;

  UPDATE public.dnd_gm_update_v4_receipts
     SET mechanical_digest=coalesce(mechanical_digest,v_mechanical_digest),
         accepted_turn_no=coalesce(accepted_turn_no,v_accepted_turn),
         mechanical_payload=coalesce(mechanical_payload,v_mechanical_update)
   WHERE room_id=v_room_id AND request_id=v_request_id;

  IF NOT (p_update ? 'ne') THEN
    RETURN v_mechanical_result || jsonb_build_object(
      'mechanical_status',CASE WHEN coalesce((v_mechanical_result->>'idempotent_replay')::boolean,false) THEN 'replayed' ELSE 'applied' END,
      'narrative_status','not_provided'
    );
  END IF;

  v_ne := p_update->'ne';
  v_reply_lower := lower(public.dnd_strip_auto_roll_markers_a1632(p_reply));

  -- Anlatı alt işlemi. Beklenen şema/semantik hataları yakalanır; base V4 işlemi
  -- ve mekanik receipt dış blokta kaldığından korunur. Beklenmeyen anlatı depolama hataları kodlanarak fail-open döner.
  BEGIN
    IF jsonb_typeof(v_ne) IS DISTINCT FROM 'object'
       OR NOT public.dnd_json_object_keys_allowed_a1632(v_ne,ARRAY['v','turn_id','tone','active_hooks','resolved_hooks','telemetry_summary','state_updates'])
       OR NOT (v_ne ?& ARRAY['v','turn_id','tone','active_hooks','resolved_hooks','telemetry_summary','state_updates']) THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF NOT public.dnd_json_integer_valid_a1632(v_ne->'v',2,2)
       OR jsonb_typeof(v_ne->'turn_id') IS DISTINCT FROM 'string' OR char_length(btrim(v_ne->>'turn_id'))<1 OR char_length(v_ne->>'turn_id')>120
       OR jsonb_typeof(v_ne->'tone') IS DISTINCT FROM 'string'
       OR coalesce(v_ne->>'tone','') NOT IN ('cheerful','playful_flirt','tense','dramatic','melancholic','matter_of_fact')
       OR NOT public.dnd_json_string_array_valid_a1632(v_ne->'active_hooks',3,200)
       OR NOT public.dnd_json_string_array_valid_a1632(v_ne->'resolved_hooks',2,200) THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF jsonb_typeof(v_ne->'telemetry_summary') IS DISTINCT FROM 'object'
       OR NOT public.dnd_json_object_keys_allowed_a1632(v_ne->'telemetry_summary',ARRAY['ended_with_question','npc_reactions','tension_delta','travel_days_elapsed','romance_delta','jealousy_delta','trust_delta'])
       OR NOT ((v_ne->'telemetry_summary') ?& ARRAY['ended_with_question','npc_reactions','tension_delta','travel_days_elapsed'])
       OR jsonb_typeof(v_ne #> '{telemetry_summary,ended_with_question}') IS DISTINCT FROM 'boolean'
       OR NOT public.dnd_json_string_array_valid_a1632(v_ne #> '{telemetry_summary,npc_reactions}',2,200) THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF NOT public.dnd_json_integer_valid_a1632(v_ne #> '{telemetry_summary,tension_delta}',-50,50)
       OR NOT public.dnd_json_integer_valid_a1632(v_ne #> '{telemetry_summary,travel_days_elapsed}',0,36500) THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF (v_ne #> '{telemetry_summary,romance_delta}') IS NOT NULL AND
       NOT public.dnd_json_integer_valid_a1632(v_ne #> '{telemetry_summary,romance_delta}',-30,30) THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF (v_ne #> '{telemetry_summary,jealousy_delta}') IS NOT NULL AND
       NOT public.dnd_json_integer_valid_a1632(v_ne #> '{telemetry_summary,jealousy_delta}',-30,50) THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF (v_ne #> '{telemetry_summary,trust_delta}') IS NOT NULL AND
       NOT public.dnd_json_integer_valid_a1632(v_ne #> '{telemetry_summary,trust_delta}',-50,50) THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;

    IF jsonb_typeof(v_ne->'state_updates') IS DISTINCT FROM 'object'
       OR NOT public.dnd_json_object_keys_allowed_a1632(v_ne->'state_updates',ARRAY['relationship_deltas','npc_knowledge_updates'])
       OR NOT ((v_ne->'state_updates') ?& ARRAY['relationship_deltas','npc_knowledge_updates']) THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF jsonb_typeof(v_ne #> '{state_updates,relationship_deltas}') IS DISTINCT FROM 'array' THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF jsonb_array_length(v_ne #> '{state_updates,relationship_deltas}') > 4 THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF jsonb_typeof(v_ne #> '{state_updates,npc_knowledge_updates}') IS DISTINCT FROM 'array' THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;
    IF jsonb_array_length(v_ne #> '{state_updates,npc_knowledge_updates}') > 2 THEN
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
    END IF;

    -- Schema pass. Request and logical-turn locks serialize all narrative writes.
    PERFORM pg_advisory_xact_lock(hashtextextended(v_room_id::text||':narrative-request:'||v_request_id::text,0));
    PERFORM pg_advisory_xact_lock(hashtextextended(v_room_id::text||':narrative-turn:'||v_accepted_turn::text,0));
    v_narrative_digest := md5(v_ne::text);

    SELECT * INTO v_old_narrative FROM public.narrative_receipts
     WHERE room_id=v_room_id AND request_id=v_request_id FOR UPDATE;
    IF FOUND THEN
      IF v_old_narrative.narrative_digest=v_narrative_digest THEN
        v_narrative_status:='replayed'; v_narrative_code:='NE_REPLAYED';
        v_narrative_result:=v_old_narrative.response_json;
      ELSE
        v_narrative_status:='conflict'; v_narrative_code:='NE_DIGEST_CONFLICT';
      END IF;
      RETURN v_mechanical_result || jsonb_build_object(
        'mechanical_status',CASE WHEN coalesce((v_mechanical_result->>'idempotent_replay')::boolean,false) THEN 'replayed' ELSE 'applied' END,
        'narrative_status',v_narrative_status,'narrative_code',v_narrative_code,'narrative_result',v_narrative_result
      );
    END IF;
    IF EXISTS(SELECT 1 FROM public.narrative_receipts r WHERE r.room_id=v_room_id AND r.logical_turn_key=v_logical_turn_key) THEN
      v_narrative_status:='conflict'; v_narrative_code:='NE_LOGICAL_TURN_CONFLICT';
      RETURN v_mechanical_result || jsonb_build_object(
        'mechanical_status',CASE WHEN coalesce((v_mechanical_result->>'idempotent_replay')::boolean,false) THEN 'replayed' ELSE 'applied' END,
        'narrative_status',v_narrative_status,'narrative_code',v_narrative_code
      );
    END IF;

    -- Semantik: bütün kayıtlar önce doğrulanır; tek hata tüm alt işlemi geri alır.
    SELECT * INTO v_session FROM public.narrative_session_state WHERE room_id=v_room_id FOR UPDATE;
    IF NOT FOUND THEN
      INSERT INTO public.narrative_session_state(room_id) VALUES(v_room_id) RETURNING * INTO v_session;
    END IF;

    FOR v_item IN SELECT value FROM jsonb_array_elements(v_ne #> '{state_updates,relationship_deltas}')
    LOOP
      IF jsonb_typeof(v_item) IS DISTINCT FROM 'object'
         OR NOT public.dnd_json_object_keys_allowed_a1632(v_item,ARRAY['pair_npc_id','pair_player_id','pair_trust_delta','pair_romance_delta','pair_jealousy_delta'])
         OR NOT (v_item ?& ARRAY['pair_npc_id','pair_player_id','pair_trust_delta','pair_romance_delta','pair_jealousy_delta'])
         OR jsonb_typeof(v_item->'pair_npc_id') IS DISTINCT FROM 'string' OR char_length(v_item->>'pair_npc_id')>100
         OR jsonb_typeof(v_item->'pair_player_id') IS DISTINCT FROM 'string'
         OR NOT public.dnd_json_integer_valid_a1632(v_item->'pair_trust_delta',-50,50)
         OR NOT public.dnd_json_integer_valid_a1632(v_item->'pair_romance_delta',-30,30)
         OR NOT public.dnd_json_integer_valid_a1632(v_item->'pair_jealousy_delta',-30,50) THEN
        RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
      END IF;
      v_pair_npc:=v_item->>'pair_npc_id';
      BEGIN v_pair_player:=(v_item->>'pair_player_id')::uuid;
      EXCEPTION WHEN OTHERS THEN RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_REL_KEY_INVALID'; END;
      v_trust:=(v_item->>'pair_trust_delta')::integer;
      v_romance:=(v_item->>'pair_romance_delta')::integer;
      v_jealousy:=(v_item->>'pair_jealousy_delta')::integer;
      IF v_trust NOT BETWEEN -50 AND 50 OR v_romance NOT BETWEEN -30 AND 30 OR v_jealousy NOT BETWEEN -30 AND 50 THEN
        RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
      END IF;
      IF v_pair_npc !~ '^npc:[a-z0-9]+(-[a-z0-9]+)*$'
         OR (NOT EXISTS(SELECT 1 FROM public.dnd_atlas_entries a WHERE a.room_id=v_room_id AND a.entry_type='npc' AND a.entry_key=v_pair_npc)
             AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(v_memory->'npcs','[]'::jsonb)) n(value)
               WHERE coalesce(n.value->>'key',CASE WHEN n.value->>'id' LIKE 'npc:%' THEN n.value->>'id' END,
                 CASE WHEN n.value->>'npc_id' LIKE 'npc:%' THEN n.value->>'npc_id' END,
                 public.dnd_npc_key_from_name_a1632(n.value->>'name'))=v_pair_npc))
         OR NOT EXISTS(SELECT 1 FROM public.dnd_players p WHERE p.id=v_pair_player AND p.room_id=v_room_id AND p.role='player') THEN
        RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_REL_KEY_INVALID';
      END IF;
      IF (v_pair_npc||':'||v_pair_player::text)=ANY(v_seen_pairs) THEN RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_ATOMIC_STATE_REJECTED: duplicate relationship pair'; END IF;
      v_seen_pairs:=array_append(v_seen_pairs,v_pair_npc||':'||v_pair_player::text);
    END LOOP;

    FOR v_item IN SELECT value FROM jsonb_array_elements(v_ne #> '{state_updates,npc_knowledge_updates}')
    LOOP
      IF jsonb_typeof(v_item) IS DISTINCT FROM 'object'
         OR NOT public.dnd_json_object_keys_allowed_a1632(v_item,ARRAY['knowledge_npc_id','known_fact_refs','learned_fact_refs','unaware_fact_refs'])
         OR NOT (v_item ?& ARRAY['knowledge_npc_id','known_fact_refs','learned_fact_refs','unaware_fact_refs'])
         OR jsonb_typeof(v_item->'knowledge_npc_id') IS DISTINCT FROM 'string'
         OR NOT public.dnd_json_string_array_valid_a1632(v_item->'known_fact_refs',80,160)
         OR NOT public.dnd_json_string_array_valid_a1632(v_item->'learned_fact_refs',40,160)
         OR NOT public.dnd_json_string_array_valid_a1632(v_item->'unaware_fact_refs',80,160) THEN
        RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='NE_SCHEMA_INVALID';
      END IF;
      v_pair_npc:=v_item->>'knowledge_npc_id';
      IF v_pair_npc !~ '^npc:[a-z0-9]+(-[a-z0-9]+)*$'
         OR v_pair_npc=ANY(v_seen_npcs)
         OR NOT (v_session.active_scene_npc_ids ? v_pair_npc)
         OR (NOT EXISTS(SELECT 1 FROM public.dnd_atlas_entries a WHERE a.room_id=v_room_id AND a.entry_type='npc' AND a.entry_key=v_pair_npc)
             AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(v_memory->'npcs','[]'::jsonb)) n(value)
               WHERE coalesce(n.value->>'key',CASE WHEN n.value->>'id' LIKE 'npc:%' THEN n.value->>'id' END,
                 CASE WHEN n.value->>'npc_id' LIKE 'npc:%' THEN n.value->>'npc_id' END,
                 public.dnd_npc_key_from_name_a1632(n.value->>'name'))=v_pair_npc)) THEN
        RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_AWARENESS_REJECTED';
      END IF;
      v_seen_npcs:=array_append(v_seen_npcs,v_pair_npc);
      FOR v_ref IN SELECT value #>> '{}' FROM jsonb_array_elements(v_item->'learned_fact_refs')
      LOOP
        IF NOT (v_session.active_scene_fact_refs ? v_ref) THEN
          RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_AWARENESS_REJECTED';
        END IF;
        SELECT a.name INTO v_npc_name FROM public.dnd_atlas_entries a
         WHERE a.room_id=v_room_id AND a.entry_type='npc' AND a.entry_key=v_pair_npc;
        IF v_npc_name IS NULL THEN
          SELECT n.value->>'name' INTO v_npc_name
            FROM jsonb_array_elements(coalesce(v_memory->'npcs','[]'::jsonb)) n(value)
           WHERE coalesce(n.value->>'key',CASE WHEN n.value->>'id' LIKE 'npc:%' THEN n.value->>'id' END,
             public.dnd_npc_key_from_name_a1632(n.value->>'name'))=v_pair_npc LIMIT 1;
        END IF;
        SELECT coalesce(c.value->>'title',c.value->>'name',c.value->>'label',c.value->>'summary')
          INTO v_fact_title
          FROM jsonb_array_elements(coalesce(v_memory->'clues','[]'::jsonb)) c(value)
         WHERE coalesce(c.value->>'id',c.value->>'key',c.value->>'clue_id')=v_ref LIMIT 1;
        -- Öğrenme ancak GM anlatısında NPC adı + ipucu adı + öğrenme/duyma/görme
        -- fiili açıkça bulunuyorsa kabul edilir. Bu metinsel kanıt; görüş/işitme geometrisi değildir.
        IF coalesce(v_npc_name,'')='' OR coalesce(v_fact_title,'')=''
           OR position(lower(v_npc_name) in v_reply_lower)=0
           OR position(lower(v_fact_title) in v_reply_lower)=0
           OR v_reply_lower !~ '(öğren|duy|gör|fark et|itiraf|açıkla|anlat|söyle)' THEN
          RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_AWARENESS_REJECTED';
        END IF;
      END LOOP;
      IF EXISTS (
        SELECT 1 FROM jsonb_array_elements_text(v_item->'known_fact_refs') k(value)
        JOIN jsonb_array_elements_text(v_item->'unaware_fact_refs') u(value) ON k.value=u.value
      ) OR EXISTS (
        SELECT 1 FROM jsonb_array_elements_text(v_item->'learned_fact_refs') k(value)
        JOIN jsonb_array_elements_text(v_item->'unaware_fact_refs') u(value) ON k.value=u.value
      ) THEN RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_AWARENESS_REJECTED'; END IF;

      SELECT known_fact_refs,unaware_fact_refs,private_agenda INTO v_old_known,v_old_unaware,v_old_agenda
        FROM public.narrative_npc_memory WHERE room_id=v_room_id AND npc_id=v_pair_npc FOR UPDATE;
      v_old_known:=coalesce(v_old_known,'[]'::jsonb);v_old_unaware:=coalesce(v_old_unaware,'[]'::jsonb);
      FOR v_ref IN SELECT value #>> '{}' FROM jsonb_array_elements(v_item->'known_fact_refs')
      LOOP
        IF NOT (v_old_known ? v_ref) AND NOT ((v_item->'learned_fact_refs') ? v_ref) THEN
          RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_AWARENESS_REJECTED';
        END IF;
      END LOOP;
      FOR v_ref IN SELECT value #>> '{}' FROM jsonb_array_elements(v_item->'unaware_fact_refs')
      LOOP
        IF NOT (v_session.active_scene_fact_refs ? v_ref) AND NOT (v_old_unaware ? v_ref) THEN
          RAISE EXCEPTION USING ERRCODE='PZ002',MESSAGE='NE_AWARENESS_REJECTED';
        END IF;
      END LOOP;
    END LOOP;

    -- Bütün semantik kontroller geçti. Şimdi kayıtlar yazılır; herhangi bir DB hatası
    -- bu iç BEGIN/EXCEPTION bloğunun alt işlemini tamamen geri alır.
    FOR v_item IN SELECT value FROM jsonb_array_elements(v_ne #> '{state_updates,relationship_deltas}')
    LOOP
      v_pair_npc:=v_item->>'pair_npc_id'; v_pair_player:=(v_item->>'pair_player_id')::uuid;
      INSERT INTO public.narrative_relationships(room_id,npc_id,player_id)
      VALUES(v_room_id,v_pair_npc,v_pair_player) ON CONFLICT(room_id,npc_id,player_id) DO NOTHING;
      UPDATE public.narrative_relationships
         SET trust=greatest(-100,least(100,trust+(v_item->>'pair_trust_delta')::integer)),
             romance=greatest(-50,least(100,romance+(v_item->>'pair_romance_delta')::integer)),
             jealousy=greatest(0,least(100,jealousy+(v_item->>'pair_jealousy_delta')::integer)),
             updated_at=now()
       WHERE room_id=v_room_id AND npc_id=v_pair_npc AND player_id=v_pair_player;
    END LOOP;

    FOR v_item IN SELECT value FROM jsonb_array_elements(v_ne #> '{state_updates,npc_knowledge_updates}')
    LOOP
      v_pair_npc:=v_item->>'knowledge_npc_id';
      SELECT known_fact_refs,unaware_fact_refs,private_agenda INTO v_old_known,v_old_unaware,v_old_agenda
        FROM public.narrative_npc_memory WHERE room_id=v_room_id AND npc_id=v_pair_npc FOR UPDATE;
      v_old_known:=coalesce(v_old_known,'[]'::jsonb);v_old_unaware:=coalesce(v_old_unaware,'[]'::jsonb);
      SELECT coalesce(jsonb_agg(DISTINCT value),'[]'::jsonb) INTO v_known
        FROM (SELECT jsonb_array_elements_text(v_old_known) AS value UNION ALL
              SELECT jsonb_array_elements_text(v_item->'learned_fact_refs') AS value) x;
      SELECT coalesce(jsonb_agg(DISTINCT value),'[]'::jsonb) INTO v_unaware
        FROM (SELECT jsonb_array_elements_text(v_old_unaware) AS value UNION ALL
              SELECT jsonb_array_elements_text(v_item->'unaware_fact_refs') AS value) x
       WHERE NOT (v_known ? value);
      INSERT INTO public.narrative_npc_memory(room_id,npc_id,private_agenda,known_fact_refs,unaware_fact_refs)
      VALUES(v_room_id,v_pair_npc,coalesce(v_old_agenda,''),v_known,v_unaware)
      ON CONFLICT(room_id,npc_id) DO UPDATE SET
        known_fact_refs=EXCLUDED.known_fact_refs,unaware_fact_refs=EXCLUDED.unaware_fact_refs,updated_at=now();
    END LOOP;

    v_narrative_digest := md5(v_ne::text);
    v_combat_active := jsonb_typeof(v_mechanical_update #> '{memory,combat}')='object'
                       AND coalesce((v_mechanical_update #>> '{memory,combat,active}')::boolean,false);
    v_ends_question := right(regexp_replace(public.dnd_strip_auto_roll_markers_a1632(p_reply),'[[:space:]"”’)]*$',''),1)='?';
    v_q_before:=v_session.q_streak;
    v_q_after:=CASE WHEN v_combat_active THEN 0 WHEN v_ends_question THEN least(1000,v_q_before+1) ELSE 0 END;

    UPDATE public.narrative_session_state
       SET q_streak=v_q_after,
           last_tone=v_ne->>'tone',
           last_npc_reactions=v_ne #> '{telemetry_summary,npc_reactions}',
           tension=greatest(0,least(100,tension+(v_ne #>> '{telemetry_summary,tension_delta}')::integer)),
           active_hooks=v_ne->'active_hooks',
           resolved_hooks=(SELECT coalesce(jsonb_agg(DISTINCT value),'[]'::jsonb)
                             FROM (SELECT jsonb_array_elements_text(resolved_hooks) AS value
                                   UNION ALL SELECT jsonb_array_elements_text(v_ne->'resolved_hooks') AS value) z),
           last_applied_turn_no=v_accepted_turn,
           last_travel_days_elapsed=(v_ne #>> '{telemetry_summary,travel_days_elapsed}')::integer,
           updated_at=now()
     WHERE room_id=v_room_id;

    v_narrative_result:=jsonb_build_object('q_streak_before',v_q_before,'q_streak_after',v_q_after,
      'relationships_applied',jsonb_array_length(v_ne #> '{state_updates,relationship_deltas}'),
      'npc_knowledge_applied',jsonb_array_length(v_ne #> '{state_updates,npc_knowledge_updates}'));
    INSERT INTO public.narrative_receipts(room_id,request_id,mechanical_digest,narrative_digest,
      accepted_turn_no,logical_turn_key,status,response_json)
    VALUES(v_room_id,v_request_id,v_mechanical_digest,v_narrative_digest,v_accepted_turn,
      v_logical_turn_key,'applied',v_narrative_result);
    v_narrative_status:='applied';
  EXCEPTION
    WHEN SQLSTATE 'PZ001' THEN
      v_narrative_status:='rejected'; v_narrative_code:='NE_SCHEMA_INVALID';
    WHEN SQLSTATE 'PZ002' THEN
      GET STACKED DIAGNOSTICS v_narrative_detail_code = MESSAGE_TEXT;
      v_narrative_status:='rejected'; v_narrative_code:='NE_ATOMIC_STATE_REJECTED';
    WHEN unique_violation THEN
      v_narrative_status:='conflict'; v_narrative_code:='NE_LOGICAL_TURN_CONFLICT';
    WHEN OTHERS THEN
      GET STACKED DIAGNOSTICS v_narrative_sqlstate = RETURNED_SQLSTATE;
      v_narrative_status:='failed_open'; v_narrative_code:='NE_STORAGE_ERROR';
  END;

  RETURN v_mechanical_result || jsonb_build_object(
    'mechanical_status',CASE WHEN coalesce((v_mechanical_result->>'idempotent_replay')::boolean,false) THEN 'replayed' ELSE 'applied' END,
    'mechanical_digest',v_mechanical_digest,
    'narrative_status',v_narrative_status,
    'narrative_code',v_narrative_code,
    'narrative_sqlstate',v_narrative_sqlstate,
    'narrative_detail_code',v_narrative_detail_code,
    'narrative_digest',v_narrative_digest,
    'narrative_result',v_narrative_result
  );
END;
$function$;
ALTER FUNCTION public.dnd_apply_gm_update_v4(text,text,text,jsonb,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.dnd_apply_gm_update_v4(text,text,text,jsonb,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.dnd_apply_gm_update_v4(text,text,text,jsonb,text) TO anon,authenticated;

COMMIT;
