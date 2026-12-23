-- GM Masası GM_UPDATE_V4 çekirdek migration
-- Kapsam:
--   * Envanterin otoriter kaydı dnd_players.character.inventoryState içinde kalır.
--   * Her eşya değişikliği sunucu tarafındaki dnd_inventory_events günlüğüne yazılır.
--   * GM yalnızca son tüketilmemiş olay paketini alır; başarıyla uygulanan V4 yanıtı paketi tüketir.
--   * Para bakiyesi oyuncu karakter kaydıyla değiştirilemez; yalnızca currency_ops üzerinden güncellenir.
--   * GM_UPDATE_V3, mevcut güvenli karakter/hafıza uygulama motoru olarak aynı transaction içinde çağrılır.
-- NOT: Bu dosya gerçek Supabase projesinde henüz çalıştırılmamıştır.

begin;

DO $precheck$
BEGIN
  IF to_regclass('public.dnd_rooms') IS NULL OR to_regclass('public.dnd_players') IS NULL THEN
    RAISE EXCEPTION 'Önce GM Masası temel şeması (dnd_rooms / dnd_players) kurulmalı.';
  END IF;
  IF to_regprocedure('public.dnd_save_character_v3(text,text,uuid,jsonb)') IS NULL THEN
    RAISE EXCEPTION 'Önce 08.4.2 karakter kayıt migration''ı kurulmalı: dnd_save_character_v3 bulunamadı.';
  END IF;
  IF to_regprocedure('public.dnd_apply_gm_update_v3(text,text,text,jsonb,text)') IS NULL THEN
    RAISE EXCEPTION 'GM_UPDATE_V4, eşya işlemlerinde mevcut GM_UPDATE_V3 motorunu çağırır. dnd_apply_gm_update_v3(text,text,text,jsonb,text) bulunamadı.';
  END IF;
END;
$precheck$;

-- Sunucu tarafında saklanan envanter olayları. Asıl sahiplik ve eşya kayıtları
-- dnd_players.character.inventoryState.items içindedir; bu tablo yalnızca fark günlüğüdür.
CREATE TABLE IF NOT EXISTS public.dnd_inventory_events (
  event_seq bigserial PRIMARY KEY,
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  player_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  event_type text NOT NULL,
  item_instance_id text,
  before_state jsonb,
  after_state jsonb,
  event_payload jsonb NOT NULL DEFAULT '{}'::jsonb,
  source text NOT NULL DEFAULT 'character_save',
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS dnd_inventory_events_room_seq_idx
  ON public.dnd_inventory_events(room_id,event_seq);
CREATE INDEX IF NOT EXISTS dnd_inventory_events_player_seq_idx
  ON public.dnd_inventory_events(player_id,event_seq);

-- GM'nin daha önce verdiği veya aldığı eşya işlemlerinin op_id defteri.
-- V3'ün karakter JSONB içindeki son 100 appliedOps listesi de başlangıçta içeri alınır.
CREATE TABLE IF NOT EXISTS public.dnd_inventory_op_receipts (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  player_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  op_id text NOT NULL,
  action text NOT NULL,
  item_id text,
  quantity integer,
  request_id uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(room_id,op_id)
);
INSERT INTO public.dnd_inventory_op_receipts(room_id,player_id,op_id,action,item_id,quantity,request_id)
SELECT p.room_id,p.id,ops.value,'legacy_applied',NULL,NULL,NULL
FROM public.dnd_players p
CROSS JOIN LATERAL jsonb_array_elements_text(
  CASE WHEN jsonb_typeof(p.character #> '{inventoryState,appliedOps}')='array'
       THEN p.character #> '{inventoryState,appliedOps}' ELSE '[]'::jsonb END
) AS ops(value)
ON CONFLICT(room_id,op_id) DO NOTHING;

-- Her odanın GM tarafından son tüketilmiş envanter olayı.
CREATE TABLE IF NOT EXISTS public.dnd_gm_inventory_cursors (
  room_id uuid PRIMARY KEY REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  last_seq bigint NOT NULL DEFAULT 0 CHECK (last_seq >= 0),
  updated_at timestamptz NOT NULL DEFAULT now()
);
INSERT INTO public.dnd_gm_inventory_cursors(room_id,last_seq)
SELECT id,0 FROM public.dnd_rooms
ON CONFLICT(room_id) DO NOTHING;

-- Her kopyalanan aktarım tek bir sunucu batch kimliği alır. Sonraki kopya eskisini
-- geçersiz kılar; cevap yalnızca tam olarak gördüğü batch'i tüketebilir.
CREATE TABLE IF NOT EXISTS public.dnd_gm_inventory_batches (
  batch_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  from_seq bigint NOT NULL CHECK (from_seq >= 0),
  through_seq bigint NOT NULL CHECK (through_seq >= from_seq),
  created_at timestamptz NOT NULL DEFAULT now(),
  superseded_at timestamptz,
  consumed_at timestamptz
);
CREATE INDEX IF NOT EXISTS dnd_gm_inventory_batches_room_created_idx
  ON public.dnd_gm_inventory_batches(room_id,created_at DESC);

-- Para hareket defteri: karakter JSONB'sindeki bakiye anlık görüntüdür, bu tablo
-- ise her ödül/harcama/transferin değişmez işlem geçmişidir.
CREATE TABLE IF NOT EXISTS public.dnd_currency_ledger (
  entry_id bigserial PRIMARY KEY,
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  player_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  counterparty_player_id uuid REFERENCES public.dnd_players(id) ON DELETE SET NULL,
  op_id text NOT NULL,
  request_id uuid,
  action text NOT NULL CHECK (action IN ('opening_balance','credit','debit','transfer')),
  reason_code text NOT NULL,
  coins jsonb NOT NULL DEFAULT '{}'::jsonb,
  bundle_id text,
  source_ref text,
  note text,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT dnd_currency_ledger_room_op_unique UNIQUE(room_id,op_id)
);
CREATE INDEX IF NOT EXISTS dnd_currency_ledger_player_created_idx
  ON public.dnd_currency_ledger(player_id,created_at DESC);

-- GM_UPDATE_V4 idempotency receipts: aynı yanıt yeniden gönderilirse ikinci kez işlenmez.
CREATE TABLE IF NOT EXISTS public.dnd_gm_update_v4_receipts (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  payload_hash text NOT NULL,
  result jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(room_id,request_id)
);

REVOKE ALL ON TABLE public.dnd_inventory_events FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.dnd_inventory_op_receipts FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.dnd_gm_inventory_cursors FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.dnd_gm_inventory_batches FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.dnd_currency_ledger FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.dnd_gm_update_v4_receipts FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.dnd_character_currency_v4(p_character jsonb)
RETURNS jsonb
LANGUAGE sql
IMMUTABLE
SET search_path TO 'public','pg_temp'
AS $function$
  SELECT jsonb_build_object(
    'cp',coalesce(nullif(p_character #>> '{inventoryState,currency,cp}','')::bigint,0),
    'sp',coalesce(nullif(p_character #>> '{inventoryState,currency,sp}','')::bigint,0),
    'ep',coalesce(nullif(p_character #>> '{inventoryState,currency,ep}','')::bigint,0),
    'gp',coalesce(nullif(p_character #>> '{inventoryState,currency,gp}','')::bigint,0),
    'pp',coalesce(nullif(p_character #>> '{inventoryState,currency,pp}','')::bigint,0)
  );
$function$;

CREATE OR REPLACE FUNCTION public.dnd_inventory_payload_v4(p_character jsonb)
RETURNS jsonb
LANGUAGE sql
IMMUTABLE
SET search_path TO 'public','pg_temp'
AS $function$
  SELECT jsonb_build_object(
    'items',CASE WHEN jsonb_typeof(p_character #> '{inventoryState,items}')='array'
                THEN p_character #> '{inventoryState,items}' ELSE '[]'::jsonb END,
    'currency',public.dnd_character_currency_v4(p_character),
    'weapon_mode',coalesce(p_character #> '{inventoryState,weaponMode}','null'::jsonb),
    'active_effects',coalesce(p_character #> '{inventoryState,activeEffects}','[]'::jsonb)
  );
$function$;

-- İlk V4 senkronizasyonunda mevcut durum bir kez gönderilir. Sonraki turlarda
-- yalnızca trigger tarafından yakalanan farklar gönderilir.
INSERT INTO public.dnd_inventory_events(
  room_id,player_id,event_type,event_payload,source
)
SELECT p.room_id,p.id,'initial_snapshot',public.dnd_inventory_payload_v4(p.character),'v4_migration_baseline'
FROM public.dnd_players p
WHERE p.role='player'
  AND NOT EXISTS (
    SELECT 1 FROM public.dnd_inventory_events e
    WHERE e.room_id=p.room_id AND e.player_id=p.id
      AND e.event_type='initial_snapshot' AND e.source='v4_migration_baseline'
  );

-- Oyuncu kayıtlarında daha önce bulunan para, defterin açılış bakiyesi olarak
-- bir kez kaydedilir. Bakiyeler character JSONB içinde korunur.
INSERT INTO public.dnd_currency_ledger(
  room_id,player_id,op_id,action,reason_code,coins,source_ref,note
)
SELECT p.room_id,p.id,'opening-balance:'||p.id::text,'opening_balance','opening_balance',
       public.dnd_character_currency_v4(p.character),'v4_migration','V4 kurulumu öncesi mevcut kayıtlı bakiye'
FROM public.dnd_players p
WHERE p.role='player'
  AND (
    coalesce((public.dnd_character_currency_v4(p.character)->>'cp')::bigint,0)<>0 OR
    coalesce((public.dnd_character_currency_v4(p.character)->>'sp')::bigint,0)<>0 OR
    coalesce((public.dnd_character_currency_v4(p.character)->>'ep')::bigint,0)<>0 OR
    coalesce((public.dnd_character_currency_v4(p.character)->>'gp')::bigint,0)<>0 OR
    coalesce((public.dnd_character_currency_v4(p.character)->>'pp')::bigint,0)<>0
  )
ON CONFLICT(room_id,op_id) DO NOTHING;

-- Envanter değişikliklerini bütün karakter-yazma yollarında yakala.
-- GM_UPDATE_V4 içindeki GM kaynaklı değişiklikler aynı yanıtta bilindiğinden
-- transaction-local işaretle atlanır; oyuncu kayıtları ise olay günlüğüne eklenir.
CREATE OR REPLACE FUNCTION public.dnd_capture_inventory_events_v4()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public','pg_temp'
AS $function$
DECLARE
  v_old_inventory jsonb;
  v_new_inventory jsonb;
  v_old_items jsonb;
  v_new_items jsonb;
  v_diff record;
  v_event_type text;
BEGIN
  IF current_setting('gmmasasi.v4_skip_inventory_events',true)='on' THEN
    RETURN NEW;
  END IF;
  IF NEW.role IS DISTINCT FROM 'player' THEN
    RETURN NEW;
  END IF;

  v_new_inventory:=coalesce(NEW.character->'inventoryState','{}'::jsonb);
  IF TG_OP='INSERT' THEN
    INSERT INTO public.dnd_inventory_events(room_id,player_id,event_type,event_payload,source)
    VALUES(NEW.room_id,NEW.id,'initial_snapshot',public.dnd_inventory_payload_v4(NEW.character),'player_character_insert');
    RETURN NEW;
  END IF;

  v_old_inventory:=coalesce(OLD.character->'inventoryState','{}'::jsonb);
  IF v_old_inventory IS NOT DISTINCT FROM v_new_inventory THEN
    RETURN NEW;
  END IF;

  -- Oyuncu kayıt RPC'si üzerinden para bakiyesi düzenlenemez. GM işlemi
  -- transaction-local skip işaretiyle ayrı, denetlenmiş yoldan geçer.
  IF public.dnd_character_currency_v4(OLD.character) IS DISTINCT FROM public.dnd_character_currency_v4(NEW.character) THEN
    RAISE EXCEPTION 'Para bakiyesi oyuncu karakter kaydı üzerinden değiştirilemez; Oyun Yöneticisi para işlemi gerekir.';
  END IF;

  v_old_items:=CASE WHEN jsonb_typeof(v_old_inventory->'items')='array' THEN v_old_inventory->'items' ELSE '[]'::jsonb END;
  v_new_items:=CASE WHEN jsonb_typeof(v_new_inventory->'items')='array' THEN v_new_inventory->'items' ELSE '[]'::jsonb END;

  FOR v_diff IN
    WITH old_items AS (
      SELECT coalesce(e.item->>'instanceId',e.item->>'instance_id',e.item->>'id','legacy:'||md5(e.item::text)) AS item_key,e.item
      FROM jsonb_array_elements(v_old_items) AS e(item)
    ),
    new_items AS (
      SELECT coalesce(e.item->>'instanceId',e.item->>'instance_id',e.item->>'id','legacy:'||md5(e.item::text)) AS item_key,e.item
      FROM jsonb_array_elements(v_new_items) AS e(item)
    )
    SELECT coalesce(n.item_key,o.item_key) AS item_key,o.item AS before_item,n.item AS after_item
    FROM old_items o FULL OUTER JOIN new_items n USING(item_key)
    WHERE o.item IS DISTINCT FROM n.item
  LOOP
    v_event_type:=CASE WHEN v_diff.before_item IS NULL THEN 'item_added'
                       WHEN v_diff.after_item IS NULL THEN 'item_removed'
                       ELSE 'item_changed' END;
    INSERT INTO public.dnd_inventory_events(
      room_id,player_id,event_type,item_instance_id,before_state,after_state,event_payload,source
    ) VALUES (
      NEW.room_id,NEW.id,v_event_type,v_diff.item_key,v_diff.before_item,v_diff.after_item,
      jsonb_build_object('item_instance_id',v_diff.item_key,'before',v_diff.before_item,'after',v_diff.after_item),
      'player_character_save'
    );
  END LOOP;

  IF v_old_inventory->'weaponMode' IS DISTINCT FROM v_new_inventory->'weaponMode' THEN
    INSERT INTO public.dnd_inventory_events(room_id,player_id,event_type,before_state,after_state,event_payload,source)
    VALUES(NEW.room_id,NEW.id,'weapon_mode_changed',v_old_inventory->'weaponMode',v_new_inventory->'weaponMode',
      jsonb_build_object('before',v_old_inventory->'weaponMode','after',v_new_inventory->'weaponMode'),'player_character_save');
  END IF;
  IF v_old_inventory->'activeEffects' IS DISTINCT FROM v_new_inventory->'activeEffects' THEN
    INSERT INTO public.dnd_inventory_events(room_id,player_id,event_type,before_state,after_state,event_payload,source)
    VALUES(NEW.room_id,NEW.id,'active_effects_changed',v_old_inventory->'activeEffects',v_new_inventory->'activeEffects',
      jsonb_build_object('before',v_old_inventory->'activeEffects','after',v_new_inventory->'activeEffects'),'player_character_save');
  END IF;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS dnd_capture_inventory_events_v4_insert_trigger ON public.dnd_players;
DROP TRIGGER IF EXISTS dnd_capture_inventory_events_v4_update_trigger ON public.dnd_players;
CREATE TRIGGER dnd_capture_inventory_events_v4_insert_trigger
AFTER INSERT ON public.dnd_players
FOR EACH ROW EXECUTE FUNCTION public.dnd_capture_inventory_events_v4();
CREATE TRIGGER dnd_capture_inventory_events_v4_update_trigger
AFTER UPDATE OF character ON public.dnd_players
FOR EACH ROW EXECUTE FUNCTION public.dnd_capture_inventory_events_v4();

ALTER FUNCTION public.dnd_capture_inventory_events_v4() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.dnd_capture_inventory_events_v4() FROM PUBLIC,anon,authenticated;

-- Karakter kayıt yolu: eşya değişiklikleri trigger ile kaydedilir; para alanı
-- oyuncudan gelen JSONB ile değiştirilemez.
CREATE OR REPLACE FUNCTION public.dnd_save_character_v4(
  p_room_code text,
  p_invite_key text,
  p_member_id uuid,
  p_character jsonb
) RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public','pg_temp'
AS $function$
DECLARE
  v_room_id uuid;
  v_before jsonb;
  v_before_currency jsonb;
  v_after_currency jsonb;
  v_saved boolean;
BEGIN
  SELECT id INTO v_room_id
  FROM public.dnd_rooms
  WHERE room_code=upper(trim(p_room_code)) AND invite_key=trim(p_invite_key);
  IF v_room_id IS NULL THEN
    RAISE EXCEPTION 'Oda bulunamadı veya davet anahtarı hatalı.';
  END IF;

  SELECT character INTO v_before
  FROM public.dnd_players
  WHERE id=p_member_id AND room_id=v_room_id AND role='player'
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Karakter kaydı bulunamadı veya bu oyuncuya ait değil.';
  END IF;

  v_before_currency:=public.dnd_character_currency_v4(v_before);
  v_after_currency:=public.dnd_character_currency_v4(p_character);
  IF v_before_currency IS DISTINCT FROM v_after_currency THEN
    RAISE EXCEPTION 'Para bakiyesi oyuncu tarafından değiştirilemez. Ödül ve harcamalar Oyun Yöneticisi tarafından işlenir.';
  END IF;

  v_saved:=public.dnd_save_character_v3(p_room_code,p_invite_key,p_member_id,p_character);
  RETURN coalesce(v_saved,false);
END;
$function$;
ALTER FUNCTION public.dnd_save_character_v4(text,text,uuid,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.dnd_save_character_v4(text,text,uuid,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.dnd_save_character_v4(text,text,uuid,jsonb) TO anon,authenticated;

-- Eski doğrudan karakter kayıt RPC'si para korumasını atlamasın.
REVOKE ALL ON FUNCTION public.dnd_save_character_v3(text,text,uuid,jsonb) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.dnd_save_character_v3(text,text,uuid,jsonb) FROM anon,authenticated;

DO $revoke_legacy_character_saves$
BEGIN
  IF to_regprocedure('public.dnd_save_character_v2(text,text,uuid,jsonb)') IS NOT NULL THEN
    EXECUTE 'REVOKE ALL ON FUNCTION public.dnd_save_character_v2(text,text,uuid,jsonb) FROM PUBLIC,anon,authenticated';
  END IF;
  IF to_regprocedure('public.dnd_save_character_v1(text,text,uuid,jsonb)') IS NOT NULL THEN
    EXECUTE 'REVOKE ALL ON FUNCTION public.dnd_save_character_v1(text,text,uuid,jsonb) FROM PUBLIC,anon,authenticated';
  END IF;
END;
$revoke_legacy_character_saves$;

-- GM'nin kopyalanan son V4 aktarımı için bekleyen sunucu olaylarını getirir.
-- GM normal turlarda yalnızca cursor sonrasındaki olayları alır.
-- Yeni GM_START_V4 için p_force_snapshot=true mevcut tam envanteri bir kez döndürür;
-- batch ancak kopyalama başarılı olduktan sonra ack RPC'siyle tüketilir.
DROP FUNCTION IF EXISTS public.dnd_get_gm_inventory_delta_v4(text,text);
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
  WHERE room_id=v_room_id AND consumed_at IS NULL AND superseded_at IS NULL;

  INSERT INTO public.dnd_gm_inventory_batches(room_id,from_seq,through_seq)
  VALUES(v_room_id,v_cursor,v_through)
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

-- GM_START_V4 kopyalandıktan sonra bu batch'i tüketir. Daha sonraki oyuncu
-- değişiklikleri daha yüksek event_seq ile kalır ve normal turda gönderilir.
CREATE OR REPLACE FUNCTION public.dnd_ack_gm_inventory_batch_v4(
  p_room_code text,
  p_gm_key text,
  p_batch_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public','pg_temp'
AS $function$
DECLARE
  v_room_id uuid;
  v_batch record;
BEGIN
  SELECT id INTO v_room_id
  FROM public.dnd_rooms
  WHERE room_code=upper(trim(p_room_code)) AND gm_key=trim(p_gm_key);
  IF v_room_id IS NULL THEN
    RAISE EXCEPTION 'Oda bulunamadı veya Oyun Yöneticisi anahtarı hatalı.';
  END IF;
  SELECT * INTO v_batch
  FROM public.dnd_gm_inventory_batches
  WHERE batch_id=p_batch_id AND room_id=v_room_id
    AND consumed_at IS NULL AND superseded_at IS NULL
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Envanter başlangıç paketi geçersiz veya daha önce tüketilmiş.';
  END IF;
  UPDATE public.dnd_gm_inventory_cursors
  SET last_seq=greatest(last_seq,v_batch.through_seq),updated_at=now()
  WHERE room_id=v_room_id;
  UPDATE public.dnd_gm_inventory_batches SET consumed_at=now()
  WHERE batch_id=p_batch_id AND room_id=v_room_id;
  RETURN jsonb_build_object('acknowledged',true,'batch_id',p_batch_id,'through_seq',v_batch.through_seq);
END;
$function$;
ALTER FUNCTION public.dnd_ack_gm_inventory_batch_v4(text,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.dnd_ack_gm_inventory_batch_v4(text,text,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.dnd_ack_gm_inventory_batch_v4(text,text,uuid) TO anon,authenticated;

-- Tek V4 yanıtı içinde V3 karakter/hafıza değişiklikleri, currency_ops ve
-- envanter olay imleci tek PostgreSQL transaction'ında uygulanır.
CREATE OR REPLACE FUNCTION public.dnd_apply_gm_update_v4(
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
BEGIN
  IF p_update IS NULL OR jsonb_typeof(p_update) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'GM_UPDATE_V4 nesne gövdesi gerekli.';
  END IF;
  IF p_update->>'protocol' IS DISTINCT FROM 'GM_UPDATE_V4' OR (p_update->>'schema_version')::integer IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'GM_UPDATE_V4 protocol/schema_version uyuşmuyor.';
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

  -- Yalnızca bu paket hazırlanırken görülen envanter olaylarını tüket.
  UPDATE public.dnd_gm_inventory_cursors
  SET last_seq=v_batch_through,updated_at=now()
  WHERE room_id=v_room_id AND last_seq<=v_batch_through;
  UPDATE public.dnd_gm_inventory_batches SET consumed_at=now()
  WHERE batch_id=v_batch_id AND room_id=v_room_id;

  v_v3_result:=coalesce(v_v3_result,'{}'::jsonb)||jsonb_build_object(
    'protocol','GM_UPDATE_V4','currency_ops_applied',v_applied,
    'inventory_events_consumed_through_seq',v_batch_through,'request_id',v_request_id
  );
  INSERT INTO public.dnd_gm_update_v4_receipts(room_id,request_id,payload_hash,result)
  VALUES(v_room_id,v_request_id,v_payload_hash,v_v3_result);
  RETURN v_v3_result;
END;
$function$;
ALTER FUNCTION public.dnd_apply_gm_update_v4(text,text,text,jsonb,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.dnd_apply_gm_update_v4(text,text,text,jsonb,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.dnd_apply_gm_update_v4(text,text,text,jsonb,text) TO anon,authenticated;

COMMIT;

-- Migration sonrası salt okunur kontroller:
-- SELECT to_regprocedure('public.dnd_save_character_v4(text,text,uuid,jsonb)') IS NOT NULL AS save_v4_exists,
--        to_regprocedure('public.dnd_get_gm_inventory_delta_v4(text,text)') IS NOT NULL AS inventory_delta_exists,
--        to_regprocedure('public.dnd_apply_gm_update_v4(text,text,text,jsonb,text)') IS NOT NULL AS update_v4_exists,
--        has_function_privilege('anon','public.dnd_save_character_v3(text,text,uuid,jsonb)','EXECUTE') AS old_player_save_is_revoked;
-- SELECT to_regprocedure('public.dnd_ack_gm_inventory_batch_v4(text,text,uuid)') IS NOT NULL AS handoff_ack_exists;