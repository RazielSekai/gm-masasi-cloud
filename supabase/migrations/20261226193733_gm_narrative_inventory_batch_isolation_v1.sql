BEGIN;

-- Isolate narrator-only V4 writes from the normal GM inventory batch/cursor.
ALTER TABLE public.dnd_gm_inventory_batches
  ADD COLUMN IF NOT EXISTS batch_kind text NOT NULL DEFAULT 'standard';

DO $batch_kind_constraint$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
     WHERE conrelid='public.dnd_gm_inventory_batches'::regclass
       AND conname='dnd_gm_inventory_batches_batch_kind_check'
  ) THEN
    ALTER TABLE public.dnd_gm_inventory_batches
      ADD CONSTRAINT dnd_gm_inventory_batches_batch_kind_check
      CHECK (batch_kind IN ('standard','narrative'));
  END IF;
END;
$batch_kind_constraint$;

CREATE OR REPLACE FUNCTION public.dnd_get_gm_inventory_delta_v4(
  p_room_code text,
  p_gm_key text,
  p_force_snapshot boolean DEFAULT false
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public','pg_temp'
AS $function$
DECLARE
  v_room_id uuid;
  v_cursor bigint;
  v_through bigint;
  v_batch_id uuid;
  v_events jsonb;
BEGIN
  SELECT id INTO v_room_id
  FROM public.dnd_rooms
  WHERE room_code=upper(trim(p_room_code)) AND gm_key=trim(p_gm_key);
  IF v_room_id IS NULL THEN
    RAISE EXCEPTION 'Oda bulunamadı veya Oyun Yöneticisi anahtarı hatalı.';
  END IF;

  INSERT INTO public.dnd_gm_inventory_cursors(room_id,last_seq)
  VALUES(v_room_id,0) ON CONFLICT(room_id) DO NOTHING;
  SELECT last_seq INTO v_cursor
  FROM public.dnd_gm_inventory_cursors WHERE room_id=v_room_id FOR UPDATE;
  SELECT coalesce(max(event_seq),v_cursor) INTO v_through
  FROM public.dnd_inventory_events WHERE room_id=v_room_id;

  UPDATE public.dnd_gm_inventory_batches
  SET superseded_at=now()
  WHERE room_id=v_room_id AND batch_kind='standard' AND consumed_at IS NULL AND superseded_at IS NULL;

  INSERT INTO public.dnd_gm_inventory_batches(room_id,from_seq,through_seq,batch_kind)
  VALUES(v_room_id,v_cursor,v_through,'standard')
  RETURNING batch_id INTO v_batch_id;

  IF p_force_snapshot THEN
    SELECT coalesce(jsonb_agg(jsonb_build_object(
      'event_seq',v_through,'player_id',p.id,'player_name',p.display_name,
      'event_type','handoff_snapshot','item_instance_id',NULL,
      'before_state',NULL,'after_state',NULL,
      'event_payload',public.dnd_inventory_payload_v4(p.character),
      'created_at',now()
    ) ORDER BY p.created_at),'[]'::jsonb)
    INTO v_events
    FROM public.dnd_players p
    WHERE p.room_id=v_room_id AND p.role='player';
  ELSE
    SELECT coalesce(jsonb_agg(jsonb_build_object(
      'event_seq',e.event_seq,'player_id',e.player_id,'player_name',p.display_name,
      'event_type',e.event_type,'item_instance_id',e.item_instance_id,
      'before_state',e.before_state,'after_state',e.after_state,
      'event_payload',e.event_payload,'created_at',e.created_at
    ) ORDER BY e.event_seq),'[]'::jsonb)
    INTO v_events
    FROM public.dnd_inventory_events e
    JOIN public.dnd_players p ON p.id=e.player_id
    WHERE e.room_id=v_room_id AND e.event_seq>v_cursor AND e.event_seq<=v_through;
  END IF;

  RETURN jsonb_build_object(
    'batch_id',v_batch_id,'from_seq',v_cursor,'through_seq',v_through,
    'is_handoff_snapshot',p_force_snapshot,
    'events',v_events,'event_count',jsonb_array_length(v_events)
  );
END;
$function$;
ALTER FUNCTION public.dnd_get_gm_inventory_delta_v4(text,text,boolean) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.dnd_get_gm_inventory_delta_v4(text,text,boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.dnd_get_gm_inventory_delta_v4(text,text,boolean) TO anon,authenticated;

CREATE OR REPLACE FUNCTION public.dnd_get_gm_narrative_batch_v4(
  p_room_code text,
  p_gm_key text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public','pg_temp'
AS $function$
DECLARE
  v_room_id uuid;
  v_cursor bigint;
  v_through bigint;
  v_batch_id uuid;
BEGIN
  SELECT id INTO v_room_id
  FROM public.dnd_rooms
  WHERE room_code=upper(trim(p_room_code)) AND gm_key=trim(p_gm_key);
  IF v_room_id IS NULL THEN
    RAISE EXCEPTION 'Oda bulunamadı veya Oyun Yöneticisi anahtarı hatalı.';
  END IF;

  INSERT INTO public.dnd_gm_inventory_cursors(room_id,last_seq)
  VALUES(v_room_id,0) ON CONFLICT(room_id) DO NOTHING;
  SELECT last_seq INTO v_cursor
  FROM public.dnd_gm_inventory_cursors
  WHERE room_id=v_room_id
  FOR UPDATE;
  SELECT coalesce(max(event_seq),v_cursor) INTO v_through
  FROM public.dnd_inventory_events
  WHERE room_id=v_room_id;

  -- Crucially, do not mark any standard or other active batch superseded.
  INSERT INTO public.dnd_gm_inventory_batches(room_id,from_seq,through_seq,batch_kind)
  VALUES(v_room_id,v_cursor,v_through,'narrative')
  RETURNING batch_id INTO v_batch_id;

  RETURN jsonb_build_object(
    'batch_id',v_batch_id,
    'batch_kind','narrative',
    'from_seq',v_cursor,
    'through_seq',v_through,
    'is_handoff_snapshot',false,
    'events','[]'::jsonb,
    'event_count',0
  );
END;
$function$;
ALTER FUNCTION public.dnd_get_gm_narrative_batch_v4(text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.dnd_get_gm_narrative_batch_v4(text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.dnd_get_gm_narrative_batch_v4(text,text) TO anon,authenticated;

CREATE OR REPLACE FUNCTION public.dnd_apply_gm_update_v4_mechanical_base(
  p_room_code text,
  p_gm_key text,
  p_reply text,
  p_update jsonb,
  p_world_state text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public','pg_temp'
AS $function$
DECLARE
  v_room_id uuid;
  v_turn_no integer;
  v_memory jsonb;
  v_revision integer;
  v_request_id uuid;
  v_payload_hash text;
  v_existing_hash text;
  v_existing_result jsonb;
  v_batch_id uuid;
  v_batch_through bigint;
  v_batch record;
  v_cursor bigint;
  v_max_seq bigint;
  v_v3_update jsonb;
  v_v3_inventory_ops jsonb;
  v_v3_result jsonb;
  v_currency_ops jsonb;
  v_op jsonb;
  v_op_id text;
  v_inventory_op jsonb;
  v_action text;
  v_reason text;
  v_bundle_id text;
  v_player_id uuid;
  v_from_id uuid;
  v_to_id uuid;
  v_coins jsonb;
  v_delta jsonb;
  v_character jsonb;
  v_target_character jsonb;
  v_currency jsonb;
  v_new_currency jsonb;
  v_denom text;
  v_amount bigint;
  v_current bigint;
  v_new_amount bigint;
  v_seen_ops text[]:=ARRAY[]::text[];
  v_applied integer:=0;
  v_memory_payload jsonb;
  v_inventory_mode text := coalesce(p_update->>'inventory_mode','standard');
  v_consumed_through bigint;
BEGIN
  IF p_update IS NULL OR jsonb_typeof(p_update) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'GM_UPDATE_V4 nesne gövdesi gerekli.';
  END IF;
  IF p_update->>'protocol' IS DISTINCT FROM 'GM_UPDATE_V4' OR (p_update->>'schema_version')::integer IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'GM_UPDATE_V4 protocol/schema_version uyuşmuyor.';
  END IF;
  IF v_inventory_mode NOT IN ('standard','narrative_only') THEN
    RAISE EXCEPTION 'GM_UPDATE_V4 inventory_mode geçersiz.';
  END IF;
  BEGIN
    v_request_id:=(p_update->>'request_id')::uuid;
    v_batch_id:=(p_update->>'inventory_batch_id')::uuid;
  EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION 'GM_UPDATE_V4 request_id veya inventory_batch_id geçerli UUID olmalı.';
  END;
  v_payload_hash:=md5(p_update::text);

  SELECT id,turn_no,gm_memory INTO v_room_id,v_turn_no,v_memory
  FROM public.dnd_rooms
  WHERE room_code=upper(trim(p_room_code)) AND gm_key=trim(p_gm_key);
  IF v_room_id IS NULL THEN
    RAISE EXCEPTION 'Oda bulunamadı veya Oyun Yöneticisi anahtarı hatalı.';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(v_room_id::text||':'||v_request_id::text,0));
  SELECT payload_hash,result INTO v_existing_hash,v_existing_result
  FROM public.dnd_gm_update_v4_receipts
  WHERE room_id=v_room_id AND request_id=v_request_id
  FOR UPDATE;
  IF FOUND THEN
    IF v_existing_hash IS DISTINCT FROM v_payload_hash THEN
      RAISE EXCEPTION 'Bu request_id daha önce farklı bir GM_UPDATE_V4 gövdesiyle kullanılmış.';
    END IF;
    RETURN v_existing_result||jsonb_build_object('idempotent_replay',true);
  END IF;

  IF (p_update->>'turn')::integer IS DISTINCT FROM v_turn_no THEN
    RAISE EXCEPTION 'GM_UPDATE_V4 tur numarası güncel oda turuyla eşleşmiyor.';
  END IF;
  v_revision:=coalesce(nullif(v_memory->>'revision','')::integer,0);
  IF (p_update->>'base_revision')::integer IS DISTINCT FROM v_revision THEN
    RAISE EXCEPTION 'GM_UPDATE_V4 hafıza revizyonu güncel sunucu kaydıyla eşleşmiyor.';
  END IF;
  v_memory_payload:=p_update->'memory';
  IF jsonb_typeof(v_memory_payload) IS DISTINCT FROM 'object'
     OR coalesce((v_memory_payload->>'revision')::integer,-1)<>v_revision+1 THEN
    RAISE EXCEPTION 'GM_UPDATE_V4 yeni memory.rev değeri mevcut revizyonun tam bir üstü olmalı.';
  END IF;

  INSERT INTO public.dnd_gm_inventory_cursors(room_id,last_seq)
  VALUES(v_room_id,0) ON CONFLICT(room_id) DO NOTHING;
  SELECT last_seq INTO v_cursor
  FROM public.dnd_gm_inventory_cursors WHERE room_id=v_room_id FOR UPDATE;
  SELECT * INTO v_batch
  FROM public.dnd_gm_inventory_batches
  WHERE batch_id=v_batch_id AND room_id=v_room_id
    AND batch_kind=CASE WHEN v_inventory_mode='narrative_only' THEN 'narrative' ELSE 'standard' END
    AND superseded_at IS NULL AND consumed_at IS NULL
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Envanter aktarım batch kimliği geçersiz, eski veya daha önce tüketilmiş.';
  END IF;
  v_batch_through:=v_batch.through_seq;
  IF (p_update->>'inventory_events_through_seq')::bigint IS DISTINCT FROM v_batch_through THEN
    RAISE EXCEPTION 'Envanter olay imleci batch kaydıyla eşleşmiyor.';
  END IF;
  IF v_batch_through<v_cursor THEN
    RAISE EXCEPTION 'Envanter olay paketi sunucu imlecinden eski.';
  END IF;
  SELECT coalesce(max(event_seq),v_cursor) INTO v_max_seq
  FROM public.dnd_inventory_events WHERE room_id=v_room_id;
  IF v_batch_through>v_max_seq THEN
    RAISE EXCEPTION 'Envanter olay imleci sunucudaki son olayın ilerisinde.';
  END IF;

  IF jsonb_typeof(coalesce(p_update->'inventory_ops','[]'::jsonb)) IS DISTINCT FROM 'array'
     OR jsonb_array_length(coalesce(p_update->'inventory_ops','[]'::jsonb))>30 THEN
    RAISE EXCEPTION 'inventory_ops en fazla 30 işlem içeren liste olmalı.';
  END IF;
  IF jsonb_typeof(coalesce(p_update->'currency_ops','[]'::jsonb)) IS DISTINCT FROM 'array'
     OR jsonb_array_length(coalesce(p_update->'currency_ops','[]'::jsonb))>20 THEN
    RAISE EXCEPTION 'currency_ops en fazla 20 işlem içeren liste olmalı.';
  END IF;
  IF v_inventory_mode='narrative_only'
     AND (
       jsonb_array_length(coalesce(p_update->'inventory_ops','[]'::jsonb))<>0
       OR jsonb_array_length(coalesce(p_update->'currency_ops','[]'::jsonb))<>0
     ) THEN
    RAISE EXCEPTION 'narrative_only aktarımı envanter veya para işlemi taşıyamaz.';
  END IF;
  IF jsonb_array_length(coalesce(p_update->'character_ops','[]'::jsonb))<>0
     OR jsonb_array_length(coalesce(p_update #> '{spell_ops}','[]'::jsonb))<>0
     OR jsonb_array_length(coalesce(p_update #> '{engine_events,combat}','[]'::jsonb))<>0
     OR jsonb_array_length(coalesce(p_update #> '{engine_events,map}','[]'::jsonb))<>0 THEN
    RAISE EXCEPTION 'Bu çekirdek V4 migration''ında spell_ops ve engine_events boş olmalı.';
  END IF;

  -- V4 envanter operasyonlarının işlem kimlikleri ve alışveriş/satış bağları.
  FOR v_op IN SELECT value FROM jsonb_array_elements(coalesce(p_update->'inventory_ops','[]'::jsonb))
  LOOP
    v_op_id:=nullif(trim(v_op->>'op_id'),'');
    IF v_op_id IS NULL THEN RAISE EXCEPTION 'Her inventory_ops girdisi op_id taşımalı.'; END IF;
    IF v_op_id=ANY(v_seen_ops) THEN RAISE EXCEPTION 'inventory_ops op_id tekrarlanamaz: %',v_op_id; END IF;
    v_seen_ops:=array_append(v_seen_ops,v_op_id);
    IF EXISTS(SELECT 1 FROM public.dnd_inventory_op_receipts r WHERE r.room_id=v_room_id AND r.op_id=v_op_id) THEN
      RAISE EXCEPTION 'Eşya işlem kimliği daha önce kullanılmış: %',v_op_id;
    END IF;
  END LOOP;
  v_seen_ops:=ARRAY[]::text[];

  -- Currency işlemlerinin biçimi, oda içi oyuncuları ve op_id benzersizliği.
  FOR v_op IN SELECT value FROM jsonb_array_elements(coalesce(p_update->'currency_ops','[]'::jsonb))
  LOOP
    v_op_id:=nullif(trim(v_op->>'op_id'),'');
    IF v_op_id IS NULL THEN RAISE EXCEPTION 'Her currency_ops girdisi op_id taşımalı.'; END IF;
    IF v_op_id=ANY(v_seen_ops) THEN RAISE EXCEPTION 'currency_ops op_id tekrarlanamaz: %',v_op_id; END IF;
    v_seen_ops:=array_append(v_seen_ops,v_op_id);
    IF EXISTS(SELECT 1 FROM public.dnd_currency_ledger l WHERE l.room_id=v_room_id AND l.op_id=v_op_id) THEN
      RAISE EXCEPTION 'Para işlem kimliği daha önce kullanılmış: %',v_op_id;
    END IF;
    v_action:=coalesce(v_op->>'action','');
    v_reason:=coalesce(v_op->>'reason_code','other');
    IF v_action NOT IN ('credit','debit','transfer') THEN RAISE EXCEPTION 'Para işlemi action credit/debit/transfer olmalı.'; END IF;
    IF v_reason NOT IN ('quest_reward','loot','purchase','sale','refund','fine','transfer','other') THEN RAISE EXCEPTION 'Para işlemi reason_code geçersiz.'; END IF;
    IF v_action='transfer' AND v_reason<>'transfer' THEN RAISE EXCEPTION 'transfer action için reason_code=transfer olmalı.'; END IF;
    IF v_reason IN ('quest_reward','loot','sale','refund') AND v_action<>'credit' THEN RAISE EXCEPTION 'Bu para nedeni credit işlemi gerektirir: %',v_reason; END IF;
    IF v_reason IN ('purchase','fine') AND v_action<>'debit' THEN RAISE EXCEPTION 'Bu para nedeni debit işlemi gerektirir: %',v_reason; END IF;
    IF jsonb_typeof(v_op->'coins') IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'Para işlemi coins nesnesi içermeli.'; END IF;
    FOR v_denom IN SELECT jsonb_object_keys(v_op->'coins') LOOP
      IF v_denom NOT IN ('cp','sp','ep','gp','pp') THEN RAISE EXCEPTION 'Bilinmeyen para kupürü: %',v_denom; END IF;
      IF jsonb_typeof(v_op->'coins'->v_denom)<>'number' THEN RAISE EXCEPTION 'Para kupürü tam sayı olmalı: %',v_denom; END IF;
      IF (v_op->'coins'->>v_denom)::numeric<0 OR trunc((v_op->'coins'->>v_denom)::numeric)<>(v_op->'coins'->>v_denom)::numeric THEN
        RAISE EXCEPTION 'Para kupürü negatif olmayan tam sayı olmalı: %',v_denom;
      END IF;
    END LOOP;
    IF coalesce((v_op->'coins'->>'cp')::bigint,0)+coalesce((v_op->'coins'->>'sp')::bigint,0)+coalesce((v_op->'coins'->>'ep')::bigint,0)+coalesce((v_op->'coins'->>'gp')::bigint,0)+coalesce((v_op->'coins'->>'pp')::bigint,0)<=0 THEN
      RAISE EXCEPTION 'Sıfır tutarlı para işlemi uygulanamaz.';
    END IF;
    IF v_action='transfer' THEN
      v_from_id:=(v_op->>'from_player_id')::uuid;v_to_id:=(v_op->>'to_player_id')::uuid;
      IF v_from_id=v_to_id THEN RAISE EXCEPTION 'Oyuncu kendisine para transfer edemez.'; END IF;
      IF NOT EXISTS(SELECT 1 FROM public.dnd_players p WHERE p.id=v_from_id AND p.room_id=v_room_id AND p.role='player')
         OR NOT EXISTS(SELECT 1 FROM public.dnd_players p WHERE p.id=v_to_id AND p.room_id=v_room_id AND p.role='player') THEN
        RAISE EXCEPTION 'Para transferindeki oyunculardan biri bu odada bulunmuyor.';
      END IF;
    ELSE
      v_player_id:=(v_op->>'player_id')::uuid;
      IF NOT EXISTS(SELECT 1 FROM public.dnd_players p WHERE p.id=v_player_id AND p.room_id=v_room_id AND p.role='player') THEN
        RAISE EXCEPTION 'Para işlemindeki oyuncu bu odada bulunmuyor.';
      END IF;
    END IF;
    v_bundle_id:=coalesce(v_op->>'bundle_id','');
    IF v_reason='purchase' THEN
      IF v_action<>'debit' OR v_bundle_id='' OR NOT EXISTS(
        SELECT 1 FROM jsonb_array_elements(coalesce(p_update->'inventory_ops','[]'::jsonb)) i(value)
        WHERE i.value->>'bundle_id'=v_bundle_id AND i.value->>'player_id'=coalesce(v_op->>'player_id',v_op->>'from_player_id') AND i.value->>'action'='add'
      ) THEN RAISE EXCEPTION 'Alışveriş para düşümü, aynı bundle_id ile eşya ekleme işlemi gerektirir.'; END IF;
    ELSIF v_reason='sale' THEN
      IF v_action<>'credit' OR v_bundle_id='' OR NOT EXISTS(
        SELECT 1 FROM jsonb_array_elements(coalesce(p_update->'inventory_ops','[]'::jsonb)) i(value)
        WHERE i.value->>'bundle_id'=v_bundle_id AND i.value->>'player_id'=coalesce(v_op->>'player_id',v_op->>'from_player_id') AND i.value->>'action'='remove'
      ) THEN RAISE EXCEPTION 'Satış para alacağı, aynı bundle_id ile eşya çıkarma işlemi gerektirir.'; END IF;
    END IF;
  END LOOP;

  -- V3 RPC, boş inventory_ops listesinde de mevcut V2 hafıza motorunu çağırır;
  -- dolu listede aynı transaction içinde eşya işlemlerini ekler. V4 özel alanlarını
  -- (currency_ops, batch kimliği, engine_events) eski RPC'ye geçirme.
  SELECT coalesce(jsonb_agg(value-'bundle_id'),'[]'::jsonb) INTO v_v3_inventory_ops
  FROM jsonb_array_elements(coalesce(p_update->'inventory_ops','[]'::jsonb)) AS x(value);
  v_v3_update:=jsonb_build_object(
    'protocol','GM_UPDATE_V3',
    'turn',p_update->'turn',
    'narrative',p_update->'narrative',
    'updates',p_update->'updates',
    'inventory_ops',v_v3_inventory_ops,
    'memory',p_update->'memory',
    'atlas_updates',coalesce(p_update->'atlas_updates','[]'::jsonb),
    'journal_updates',coalesce(p_update->'journal_updates','[]'::jsonb)
  );

  PERFORM set_config('gmmasasi.v4_skip_inventory_events','on',true);
  v_v3_result:=public.dnd_apply_gm_update_v3(p_room_code,p_gm_key,p_reply,v_v3_update,p_world_state);

  FOR v_inventory_op IN SELECT value FROM jsonb_array_elements(coalesce(p_update->'inventory_ops','[]'::jsonb))
  LOOP
    INSERT INTO public.dnd_inventory_op_receipts(room_id,player_id,op_id,action,item_id,quantity,request_id)
    VALUES(v_room_id,(v_inventory_op->>'player_id')::uuid,lower(trim(v_inventory_op->>'op_id')),
      v_inventory_op->>'action',v_inventory_op->>'item_id',coalesce((v_inventory_op->>'quantity')::integer,1),v_request_id);
  END LOOP;

  -- Para işlemleri: önce bütün oyuncu satırlarını kilitle, sonra her op'u uygula.
  FOR v_op IN SELECT value FROM jsonb_array_elements(coalesce(p_update->'currency_ops','[]'::jsonb))
  LOOP
    v_op_id:=trim(v_op->>'op_id');v_action:=v_op->>'action';v_reason:=coalesce(v_op->>'reason_code','other');
    v_coins:=v_op->'coins';v_delta:=jsonb_build_object(
      'cp',coalesce((v_coins->>'cp')::bigint,0),'sp',coalesce((v_coins->>'sp')::bigint,0),
      'ep',coalesce((v_coins->>'ep')::bigint,0),'gp',coalesce((v_coins->>'gp')::bigint,0),
      'pp',coalesce((v_coins->>'pp')::bigint,0)
    );
    IF v_action='transfer' THEN
      v_from_id:=(v_op->>'from_player_id')::uuid;v_to_id:=(v_op->>'to_player_id')::uuid;
      PERFORM 1 FROM public.dnd_players
      WHERE room_id=v_room_id AND id IN (v_from_id,v_to_id)
      ORDER BY id FOR UPDATE;
      SELECT character INTO v_character FROM public.dnd_players WHERE id=v_from_id AND room_id=v_room_id;
      SELECT character INTO v_target_character FROM public.dnd_players WHERE id=v_to_id AND room_id=v_room_id;
      v_currency:=public.dnd_character_currency_v4(v_character);v_new_currency:=v_currency;
      FOR v_denom IN SELECT unnest(ARRAY['cp','sp','ep','gp','pp']) LOOP
        v_amount:=(v_delta->>v_denom)::bigint;v_current:=(v_currency->>v_denom)::bigint;v_new_amount:=v_current-v_amount;
        IF v_new_amount<0 THEN RAISE EXCEPTION 'Transfer için % bakiyesi yetersiz.',v_denom; END IF;
        v_new_currency:=jsonb_set(v_new_currency,ARRAY[v_denom],to_jsonb(v_new_amount),true);
      END LOOP;
      v_character:=jsonb_set(coalesce(v_character,'{}'::jsonb),'{inventoryState}',coalesce(v_character->'inventoryState','{}'::jsonb)||jsonb_build_object('currency',v_new_currency),true);
      v_currency:=public.dnd_character_currency_v4(v_target_character);v_new_currency:=v_currency;
      FOR v_denom IN SELECT unnest(ARRAY['cp','sp','ep','gp','pp']) LOOP
        v_amount:=(v_delta->>v_denom)::bigint;v_current:=(v_currency->>v_denom)::bigint;v_new_amount:=v_current+v_amount;
        v_new_currency:=jsonb_set(v_new_currency,ARRAY[v_denom],to_jsonb(v_new_amount),true);
      END LOOP;
      v_target_character:=jsonb_set(coalesce(v_target_character,'{}'::jsonb),'{inventoryState}',coalesce(v_target_character->'inventoryState','{}'::jsonb)||jsonb_build_object('currency',v_new_currency),true);
      UPDATE public.dnd_players SET character=v_character WHERE id=v_from_id AND room_id=v_room_id;
      UPDATE public.dnd_players SET character=v_target_character WHERE id=v_to_id AND room_id=v_room_id;
      INSERT INTO public.dnd_currency_ledger(room_id,player_id,counterparty_player_id,op_id,request_id,action,reason_code,coins,bundle_id,source_ref,note)
      VALUES(v_room_id,v_from_id,v_to_id,v_op_id,v_request_id,'transfer',v_reason,v_delta,nullif(v_bundle_id,''),nullif(v_op->>'source_ref',''),nullif(v_op->>'note',''));
    ELSE
      v_player_id:=(v_op->>'player_id')::uuid;
      SELECT character INTO v_character FROM public.dnd_players
      WHERE id=v_player_id AND room_id=v_room_id AND role='player' FOR UPDATE;
      v_currency:=public.dnd_character_currency_v4(v_character);v_new_currency:=v_currency;
      FOR v_denom IN SELECT unnest(ARRAY['cp','sp','ep','gp','pp']) LOOP
        v_amount:=(v_delta->>v_denom)::bigint;v_current:=(v_currency->>v_denom)::bigint;
        v_new_amount:=CASE WHEN v_action='credit' THEN v_current+v_amount ELSE v_current-v_amount END;
        IF v_new_amount<0 THEN RAISE EXCEPTION 'Para harcaması için % bakiyesi yetersiz.',v_denom; END IF;
        v_new_currency:=jsonb_set(v_new_currency,ARRAY[v_denom],to_jsonb(v_new_amount),true);
      END LOOP;
      v_character:=jsonb_set(coalesce(v_character,'{}'::jsonb),'{inventoryState}',coalesce(v_character->'inventoryState','{}'::jsonb)||jsonb_build_object('currency',v_new_currency),true);
      UPDATE public.dnd_players SET character=v_character WHERE id=v_player_id AND room_id=v_room_id;
      INSERT INTO public.dnd_currency_ledger(room_id,player_id,op_id,request_id,action,reason_code,coins,bundle_id,source_ref,note)
      VALUES(v_room_id,v_player_id,v_op_id,v_request_id,v_action,v_reason,v_delta,nullif(v_bundle_id,''),nullif(v_op->>'source_ref',''),nullif(v_op->>'note',''));
    END IF;
    v_applied:=v_applied+1;
  END LOOP;

  IF v_inventory_mode='narrative_only' THEN
    -- Retire only this narrator lease. The regular GM inventory cursor and
    -- any standard GM packet remain untouched and valid.
    UPDATE public.dnd_gm_inventory_batches SET consumed_at=now()
    WHERE batch_id=v_batch_id AND room_id=v_room_id;
    v_consumed_through:=v_cursor;
  ELSE
    UPDATE public.dnd_gm_inventory_cursors
    SET last_seq=v_batch_through,updated_at=now()
    WHERE room_id=v_room_id AND last_seq<=v_batch_through;
    UPDATE public.dnd_gm_inventory_batches SET consumed_at=now()
    WHERE batch_id=v_batch_id AND room_id=v_room_id;
    v_consumed_through:=v_batch_through;
  END IF;

  v_v3_result:=coalesce(v_v3_result,'{}'::jsonb)||jsonb_build_object(
    'protocol','GM_UPDATE_V4','currency_ops_applied',v_applied,
    'inventory_events_consumed_through_seq',v_consumed_through,
    'inventory_mode',v_inventory_mode,'request_id',v_request_id
  );
  INSERT INTO public.dnd_gm_update_v4_receipts(room_id,request_id,payload_hash,result)
  VALUES(v_room_id,v_request_id,v_payload_hash,v_v3_result);
  RETURN v_v3_result;
END;
$function$;
ALTER FUNCTION public.dnd_apply_gm_update_v4_mechanical_base(text,text,text,jsonb,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.dnd_apply_gm_update_v4_mechanical_base(text,text,text,jsonb,text) FROM PUBLIC,anon,authenticated;

COMMIT;
