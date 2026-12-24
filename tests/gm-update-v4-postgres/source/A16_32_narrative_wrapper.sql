-- GM Masası A16.32 — Anlatı Motoru v1.1 entegrasyonu
-- Bu migration canlı Supabase'de otomatik çalıştırılmaz. Önce izole projede doğrulayın.
-- Mekanik V4 motoru mevcut fonksiyon olarak korunur; yeni wrapper yalnızca ne alanını
-- mekanik digest kapsamından çıkarır ve anlatı katmanını bağımsız değerlendirir.

BEGIN;

DO $a1632_precheck$
BEGIN
  IF to_regclass('public.dnd_rooms') IS NULL
     OR to_regclass('public.dnd_players') IS NULL
     OR to_regclass('public.dnd_atlas_entries') IS NULL
     OR to_regclass('public.dnd_gm_update_v4_receipts') IS NULL THEN
    RAISE EXCEPTION 'A16.32: dnd_rooms, dnd_players ve dnd_atlas_entries kurulmuş olmalı.';
  END IF;
  IF to_regprocedure('public.dnd_apply_gm_update_v4(text,text,text,jsonb,text)') IS NULL
     AND to_regprocedure('public.dnd_apply_gm_update_v4_mechanical_base(text,text,text,jsonb,text)') IS NULL THEN
    RAISE EXCEPTION 'A16.32: mevcut dnd_apply_gm_update_v4 RPC bulunamadı.';
  END IF;
END;
$a1632_precheck$;

-- Eski mekanik receipt'in payload_hash alanı, A16.31 parser'ı ne taşımadığı için
-- zaten mekanik gövdenin hash'idir. Yeni mekanik çağrı da ne alanını çıkardığından
-- legacy hash güvenle korunabilir; kanıtlanamayan bir hash dönüştürülmez.
ALTER TABLE public.dnd_gm_update_v4_receipts
  ADD COLUMN IF NOT EXISTS mechanical_digest text;
ALTER TABLE public.dnd_gm_update_v4_receipts
  ADD COLUMN IF NOT EXISTS accepted_turn_no integer;
ALTER TABLE public.dnd_gm_update_v4_receipts
  ADD COLUMN IF NOT EXISTS mechanical_payload jsonb;
UPDATE public.dnd_gm_update_v4_receipts
   SET mechanical_digest = payload_hash
 WHERE mechanical_digest IS NULL;
ALTER TABLE public.dnd_gm_update_v4_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.dnd_gm_update_v4_receipts FROM PUBLIC,anon,authenticated;

CREATE TABLE IF NOT EXISTS public.narrative_session_state (
  room_id uuid PRIMARY KEY REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  q_streak integer NOT NULL DEFAULT 0 CHECK (q_streak BETWEEN 0 AND 1000),
  tension integer NOT NULL DEFAULT 0 CHECK (tension BETWEEN 0 AND 100),
  last_tone text CHECK (last_tone IS NULL OR last_tone IN ('cheerful','playful_flirt','tense','dramatic','melancholic','matter_of_fact')),
  last_npc_reactions jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(last_npc_reactions)='array'),
  active_hooks jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(active_hooks) = 'array'),
  resolved_hooks jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(resolved_hooks) = 'array'),
  active_scene_npc_ids jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(active_scene_npc_ids) = 'array'),
  active_scene_fact_refs jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(active_scene_fact_refs) = 'array'),
  last_applied_turn_no integer,
  last_travel_days_elapsed integer NOT NULL DEFAULT 0 CHECK (last_travel_days_elapsed >= 0),
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.narrative_session_state ADD COLUMN IF NOT EXISTS last_tone text;
ALTER TABLE public.narrative_session_state ADD COLUMN IF NOT EXISTS last_npc_reactions jsonb NOT NULL DEFAULT '[]'::jsonb;

CREATE TABLE IF NOT EXISTS public.narrative_relationships (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  npc_id text NOT NULL CHECK (npc_id ~ '^npc:[a-z0-9]+(-[a-z0-9]+)*$'),
  player_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  trust integer NOT NULL DEFAULT 0 CHECK (trust BETWEEN -100 AND 100),
  romance integer NOT NULL DEFAULT 0 CHECK (romance BETWEEN -50 AND 100),
  jealousy integer NOT NULL DEFAULT 0 CHECK (jealousy BETWEEN 0 AND 100),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(room_id,npc_id,player_id)
);
CREATE INDEX IF NOT EXISTS narrative_relationships_room_player_idx
  ON public.narrative_relationships(room_id,player_id);
CREATE INDEX IF NOT EXISTS narrative_relationships_room_npc_idx
  ON public.narrative_relationships(room_id,npc_id);

CREATE TABLE IF NOT EXISTS public.narrative_npc_memory (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  npc_id text NOT NULL CHECK (npc_id ~ '^npc:[a-z0-9]+(-[a-z0-9]+)*$'),
  private_agenda text NOT NULL DEFAULT '' CHECK (char_length(private_agenda) <= 4000),
  known_fact_refs jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(known_fact_refs) = 'array'),
  unaware_fact_refs jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(unaware_fact_refs) = 'array'),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(room_id,npc_id)
);
CREATE INDEX IF NOT EXISTS narrative_npc_memory_room_updated_idx
  ON public.narrative_npc_memory(room_id,updated_at DESC);

CREATE TABLE IF NOT EXISTS public.narrative_receipts (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  mechanical_digest text NOT NULL,
  narrative_digest text NOT NULL,
  accepted_turn_no integer NOT NULL,
  logical_turn_key text NOT NULL,
  status text NOT NULL DEFAULT 'applied' CHECK (status = 'applied'),
  response_json jsonb NOT NULL DEFAULT '{}'::jsonb,
  applied_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(room_id,request_id),
  CONSTRAINT narrative_receipts_room_logical_turn_unique UNIQUE(room_id,logical_turn_key),
  CONSTRAINT narrative_receipts_room_turn_unique UNIQUE(room_id,accepted_turn_no)
);
CREATE INDEX IF NOT EXISTS narrative_receipts_room_created_idx
  ON public.narrative_receipts(room_id,applied_at DESC);

ALTER TABLE public.narrative_session_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.narrative_relationships ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.narrative_npc_memory ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.narrative_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.narrative_session_state FROM PUBLIC,anon,authenticated;
REVOKE ALL ON TABLE public.narrative_relationships FROM PUBLIC,anon,authenticated;
REVOKE ALL ON TABLE public.narrative_npc_memory FROM PUBLIC,anon,authenticated;
REVOKE ALL ON TABLE public.narrative_receipts FROM PUBLIC,anon,authenticated;

-- Şema yardımcıları: yalnızca SECURITY DEFINER RPC'leri tarafından kullanılır.
CREATE OR REPLACE FUNCTION public.dnd_json_object_keys_allowed_a1632(p_value jsonb,p_allowed text[])
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path TO 'public','pg_temp' AS $function$
  SELECT coalesce(jsonb_typeof(p_value)='object'
     AND NOT EXISTS (SELECT 1 FROM jsonb_object_keys(CASE WHEN jsonb_typeof(p_value)='object' THEN p_value ELSE '{}'::jsonb END) AS keys(key) WHERE NOT (keys.key = ANY(p_allowed))),false);
$function$;
REVOKE ALL ON FUNCTION public.dnd_json_object_keys_allowed_a1632(jsonb,text[]) FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION public.dnd_json_string_array_valid_a1632(p_value jsonb,p_max_items integer,p_max_length integer)
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path TO 'public','pg_temp' AS $function$
  SELECT coalesce(jsonb_typeof(p_value)='array'
     AND CASE WHEN jsonb_typeof(p_value)='array' THEN jsonb_array_length(p_value)<=p_max_items ELSE false END
     AND NOT EXISTS (
       SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p_value)='array' THEN p_value ELSE '[]'::jsonb END) AS e(value)
       WHERE jsonb_typeof(e.value) IS DISTINCT FROM 'string'
          OR char_length(btrim(e.value #>> '{}'))=0
          OR char_length(e.value #>> '{}')>p_max_length
     )
     AND (SELECT count(*)=count(DISTINCT e.value #>> '{}') FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p_value)='array' THEN p_value ELSE '[]'::jsonb END) AS e(value)),false);
$function$;
REVOKE ALL ON FUNCTION public.dnd_json_string_array_valid_a1632(jsonb,integer,integer) FROM PUBLIC,anon,authenticated;


CREATE OR REPLACE FUNCTION public.dnd_json_integer_valid_a1632(p_value jsonb,p_min bigint,p_max bigint)
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path TO 'public','pg_temp' AS $function$
  SELECT CASE WHEN jsonb_typeof(p_value)='number' THEN
    coalesce((p_value #>> '{}')::numeric = trunc((p_value #>> '{}')::numeric)
      AND (p_value #>> '{}')::numeric BETWEEN p_min AND p_max,false)
    ELSE false END;
$function$;
REVOKE ALL ON FUNCTION public.dnd_json_integer_valid_a1632(jsonb,bigint,bigint) FROM PUBLIC,anon,authenticated;


CREATE OR REPLACE FUNCTION public.dnd_npc_key_from_name_a1632(p_name text)
RETURNS text LANGUAGE sql IMMUTABLE SET search_path TO 'public','pg_temp' AS $function$
  SELECT 'npc:' || coalesce(nullif(left(trim(both '-' from regexp_replace(
    lower(translate(coalesce(p_name,''),'ÇĞİÖŞÜçğıöşü','CGIOSUcgiosu')),'[^a-z0-9]+','-','g')),70),''),'kayit');
$function$;
REVOKE ALL ON FUNCTION public.dnd_npc_key_from_name_a1632(text) FROM PUBLIC,anon,authenticated;


CREATE OR REPLACE FUNCTION public.dnd_strip_auto_roll_markers_a1632(p_text text)
RETURNS text LANGUAGE sql IMMUTABLE SET search_path TO 'public','pg_temp' AS $function$
  SELECT btrim(regexp_replace(coalesce(p_text,''),
    E'\\n\\n\\[\\[ZAR_ISTEGI:[A-Za-z0-9:_-]+\\]\\](\\n\\n\\[\\[ZAR_ISTEGI:[A-Za-z0-9:_-]+\\]\\])*$','', 'g'));
$function$;
REVOKE ALL ON FUNCTION public.dnd_strip_auto_roll_markers_a1632(text) FROM PUBLIC,anon,authenticated;

-- GM'ye özel okuma: aktif sahne NPC kimliklerini uygulamadan alır, bunları oda
-- kayıtlarına karşı doğrular ve yalnızca GM anahtarıyla özel hafızayı döndürür.
CREATE OR REPLACE FUNCTION public.dnd_get_narrative_context_v1(
  p_room_code text,
  p_gm_key text,
  p_npc_ids text[] DEFAULT ARRAY[]::text[]
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public','pg_temp'
AS $function$
DECLARE
  v_room_id uuid;
  v_memory jsonb;
  v_turn_no integer;
  v_npc_id text;
  v_fact_refs jsonb := '[]'::jsonb;
  v_npcs jsonb := '[]'::jsonb;
  v_session public.narrative_session_state%ROWTYPE;
BEGIN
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

  SELECT coalesce(jsonb_agg(DISTINCT ref),'[]'::jsonb) INTO v_fact_refs
    FROM (
      SELECT coalesce(c.value->>'id',c.value->>'key',c.value->>'clue_id') AS ref
        FROM jsonb_array_elements(coalesce(v_memory->'clues','[]'::jsonb)) c(value)
    ) f WHERE ref IS NOT NULL AND ref<>'';

  INSERT INTO public.narrative_session_state(room_id,active_scene_npc_ids,active_scene_fact_refs,updated_at)
  VALUES(v_room_id,to_jsonb(coalesce(p_npc_ids,ARRAY[]::text[])),v_fact_refs,now())
  ON CONFLICT(room_id) DO UPDATE SET
    active_scene_npc_ids=EXCLUDED.active_scene_npc_ids,
    active_scene_fact_refs=EXCLUDED.active_scene_fact_refs,
    updated_at=now();

  SELECT * INTO v_session FROM public.narrative_session_state WHERE room_id=v_room_id;

  SELECT coalesce(jsonb_agg(
    jsonb_build_object(
      'npc_id',ids.npc_id,
      'name',coalesce(a.name,ids_memory.memory_name,ids.npc_id),
      'profile',jsonb_build_object(
        'summary',coalesce(nullif(a.summary,''),nullif(ids_memory.memory_record->>'summary','')),
        'details',coalesce(nullif(a.details,''),nullif(ids_memory.memory_record->>'details','')),
        'status',coalesce(nullif(a.status,''),nullif(ids_memory.memory_record->>'status','')),
        'quotes',case
          when jsonb_typeof(a.quotes)='array' and jsonb_array_length(a.quotes)>0 then a.quotes
          when jsonb_typeof(ids_memory.memory_record->'quotes')='array' then ids_memory.memory_record->'quotes'
          else '[]'::jsonb end,
        'memory_profile',coalesce(ids_memory.memory_record,'{}'::jsonb)
      ),
      'current_state',jsonb_build_object(
        'status',nullif(ids_memory.memory_record->>'status',''),
        'location',coalesce(nullif(ids_memory.memory_record->>'location',''),nullif(ids_memory.memory_record->>'last_location','')),
        'in_scene',case
          when jsonb_typeof(ids_memory.memory_record->'in_scene')='boolean' then (ids_memory.memory_record->>'in_scene')::boolean
          when jsonb_typeof(ids_memory.memory_record->'is_present')='boolean' then (ids_memory.memory_record->>'is_present')::boolean
          when jsonb_typeof(ids_memory.memory_record->'present')='boolean' then (ids_memory.memory_record->>'present')::boolean
          else false end,
        'facts',case
          when jsonb_typeof(ids_memory.memory_record->'facts')='array' then ids_memory.memory_record->'facts'
          when jsonb_typeof(ids_memory.memory_record->'facts')='string' then jsonb_build_array(ids_memory.memory_record->>'facts')
          else '[]'::jsonb end,
        'updated_turn',case
          when jsonb_typeof(ids_memory.memory_record->'updated_turn')='number' then (ids_memory.memory_record->>'updated_turn')::integer
          when jsonb_typeof(ids_memory.memory_record->'updatedTurn')='number' then (ids_memory.memory_record->>'updatedTurn')::integer
          else null end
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
    SELECT n.value AS memory_record, n.value->>'name' AS memory_name
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_memory->'npcs')='array' THEN v_memory->'npcs' ELSE '[]'::jsonb END
      ) n(value)
     WHERE coalesce(n.value->>'key',CASE WHEN n.value->>'id' LIKE 'npc:%' THEN n.value->>'id' END,
       CASE WHEN n.value->>'npc_id' LIKE 'npc:%' THEN n.value->>'npc_id' END,
       public.dnd_npc_key_from_name_a1632(n.value->>'name'))=ids.npc_id
     LIMIT 1
  ) ids_memory ON true
  LEFT JOIN public.narrative_npc_memory m ON m.room_id=v_room_id AND m.npc_id=ids.npc_id;

  RETURN jsonb_build_object(
    'room_turn_no',v_turn_no,
    'session',jsonb_build_object('q_streak',v_session.q_streak,'tension',v_session.tension,'tone',v_session.last_tone,
      'npc_reactions',v_session.last_npc_reactions,'last_travel_days_elapsed',v_session.last_travel_days_elapsed,
      'active_hooks',v_session.active_hooks,'resolved_hooks',v_session.resolved_hooks),
    'npc_context',v_npcs,
    'context_limits',jsonb_build_object('active_scene_npc_count',coalesce(array_length(p_npc_ids,1),0),
      'knowledge_scope','aktif sahne NPC + ipucu referansı + anlatıda NPC adı/ipucu adı/öğrenme fiili; görüş/işitme geometrisi değildir')
  );
END;
$function$;
ALTER FUNCTION public.dnd_get_narrative_context_v1(text,text,text[]) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.dnd_get_narrative_context_v1(text,text,text[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.dnd_get_narrative_context_v1(text,text,text[]) TO anon,authenticated;

-- Özel gündemleri yalnızca GM anahtarıyla elle hazırlamak için dar kapsamlı RPC.
CREATE OR REPLACE FUNCTION public.dnd_set_narrative_npc_private_agenda_v1(
  p_room_code text,p_gm_key text,p_npc_id text,p_private_agenda text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public','pg_temp'
AS $function$
DECLARE v_room_id uuid; v_memory jsonb;
BEGIN
  SELECT id,gm_memory INTO v_room_id,v_memory FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_room_code)) AND gm_key=trim(p_gm_key);
  IF v_room_id IS NULL THEN RAISE EXCEPTION 'NE_AUTH_REQUIRED: Oda veya GM anahtarı doğrulanamadı.'; END IF;
  IF p_npc_id !~ '^npc:[a-z0-9]+(-[a-z0-9]+)*$' OR char_length(coalesce(p_private_agenda,''))>4000 THEN
    RAISE EXCEPTION 'NPC kimliği veya özel gündem metni geçersiz.';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM public.dnd_atlas_entries a WHERE a.room_id=v_room_id AND a.entry_type='npc' AND a.entry_key=p_npc_id)
     AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(v_memory->'npcs','[]'::jsonb)) n(value)
       WHERE coalesce(n.value->>'key',CASE WHEN n.value->>'id' LIKE 'npc:%' THEN n.value->>'id' END,
         CASE WHEN n.value->>'npc_id' LIKE 'npc:%' THEN n.value->>'npc_id' END,
         public.dnd_npc_key_from_name_a1632(n.value->>'name'))=p_npc_id) THEN
    RAISE EXCEPTION 'NPC bu odanın GM hafızasında/Külliyatında bulunamadı.';
  END IF;
  INSERT INTO public.narrative_npc_memory(room_id,npc_id,private_agenda)
  VALUES(v_room_id,p_npc_id,coalesce(p_private_agenda,''))
  ON CONFLICT(room_id,npc_id) DO UPDATE SET private_agenda=EXCLUDED.private_agenda,updated_at=now();
  RETURN jsonb_build_object('saved',true,'npc_id',p_npc_id);
END;
$function$;
ALTER FUNCTION public.dnd_set_narrative_npc_private_agenda_v1(text,text,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.dnd_set_narrative_npc_private_agenda_v1(text,text,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.dnd_set_narrative_npc_private_agenda_v1(text,text,text,text) TO anon,authenticated;

-- Mevcut V4 fonksiyonunu mekanik taban adıyla sakla. Bu fonksiyon aynı request_id
-- ve aynı mekanik payload için replay sonucunu döndürür; ne artık bu gövdeye dahil değil.
DO $a1632_rename$
BEGIN
  IF to_regprocedure('public.dnd_apply_gm_update_v4_mechanical_base(text,text,text,jsonb,text)') IS NULL THEN
    IF to_regprocedure('public.dnd_apply_gm_update_v4(text,text,text,jsonb,text)') IS NULL THEN
      RAISE EXCEPTION 'A16.32: V4 mekanik RPC yeniden adlandırılamadı; fonksiyon bulunamadı.';
    END IF;
    EXECUTE 'ALTER FUNCTION public.dnd_apply_gm_update_v4(text,text,text,jsonb,text) RENAME TO dnd_apply_gm_update_v4_mechanical_base';
  END IF;
END;
$a1632_rename$;
REVOKE ALL ON FUNCTION public.dnd_apply_gm_update_v4_mechanical_base(text,text,text,jsonb,text) FROM PUBLIC,anon,authenticated;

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

-- Eski tur/revizyon nedeniyle istemci normal parser'ı geçemediğinde, yalnızca aynı
-- request_id için önceden saklanmış mekanik gövdeden güvenli anlatı yeniden denemesi.
-- Status RPC hiçbir mekanik payload veya özel NPC metni döndürmez.
CREATE OR REPLACE FUNCTION public.dnd_get_gm_update_v4_narrative_retry_status_v1(
  p_room_code text,p_gm_key text,p_request_id uuid,p_narrative text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public','pg_temp'
AS $function$
DECLARE
  v_room_id uuid;
  v_receipt public.dnd_gm_update_v4_receipts%ROWTYPE;
  v_already_applied boolean := false;
BEGIN
  SELECT id INTO v_room_id FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_room_code)) AND gm_key=trim(p_gm_key);
  IF v_room_id IS NULL THEN RAISE EXCEPTION 'NE_AUTH_REQUIRED: Oda veya GM anahtarı doğrulanamadı.'; END IF;
  SELECT * INTO v_receipt FROM public.dnd_gm_update_v4_receipts
   WHERE room_id=v_room_id AND request_id=p_request_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('retryable',false,'reason','NO_MECHANICAL_RECEIPT'); END IF;
  SELECT EXISTS(SELECT 1 FROM public.narrative_receipts r WHERE r.room_id=v_room_id AND r.request_id=p_request_id)
    INTO v_already_applied;
  IF v_already_applied THEN RETURN jsonb_build_object('retryable',false,'reason','NARRATIVE_ALREADY_APPLIED'); END IF;
  IF v_receipt.mechanical_payload IS NULL THEN
    RETURN jsonb_build_object('retryable',false,'reason','LEGACY_RECEIPT_WITHOUT_RETRY_PAYLOAD');
  END IF;
  IF public.dnd_strip_auto_roll_markers_a1632(v_receipt.mechanical_payload->>'narrative') IS DISTINCT FROM btrim(coalesce(p_narrative,'')) THEN
    RETURN jsonb_build_object('retryable',false,'reason','NARRATIVE_TEXT_CHANGED');
  END IF;
  RETURN jsonb_build_object('retryable',true,'accepted_turn_no',v_receipt.accepted_turn_no,
    'mechanical_digest',coalesce(v_receipt.mechanical_digest,v_receipt.payload_hash));
END;
$function$;
ALTER FUNCTION public.dnd_get_gm_update_v4_narrative_retry_status_v1(text,text,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.dnd_get_gm_update_v4_narrative_retry_status_v1(text,text,uuid,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.dnd_get_gm_update_v4_narrative_retry_status_v1(text,text,uuid,text) TO anon,authenticated;

CREATE OR REPLACE FUNCTION public.dnd_apply_gm_update_v4_narrative_retry_v1(
  p_room_code text,p_gm_key text,p_request_id uuid,p_narrative text,p_ne jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public','pg_temp'
AS $function$
DECLARE
  v_room_id uuid;
  v_mechanical_payload jsonb;
  v_stored_narrative text;
  v_update jsonb;
BEGIN
  SELECT id INTO v_room_id FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_room_code)) AND gm_key=trim(p_gm_key)
   FOR UPDATE;
  IF v_room_id IS NULL THEN RAISE EXCEPTION 'NE_AUTH_REQUIRED: Oda veya GM anahtarı doğrulanamadı.'; END IF;
  SELECT mechanical_payload INTO v_mechanical_payload
    FROM public.dnd_gm_update_v4_receipts
   WHERE room_id=v_room_id AND request_id=p_request_id FOR UPDATE;
  IF NOT FOUND OR v_mechanical_payload IS NULL THEN
    RAISE EXCEPTION 'Anlatı yeniden denemesi için saklanmış mekanik receipt bulunamadı.';
  END IF;
  v_stored_narrative:=v_mechanical_payload->>'narrative';
  IF public.dnd_strip_auto_roll_markers_a1632(v_stored_narrative) IS DISTINCT FROM btrim(coalesce(p_narrative,'')) THEN
    RAISE EXCEPTION 'Anlatı metni ilk mekanik istekteki metinle aynı değil; yalnızca ne düzeltmesi yeniden denenebilir.';
  END IF;
  v_update:=v_mechanical_payload || jsonb_build_object('ne',p_ne);
  -- Wrapper mekanik receipt'i replay eder, sonra yalnızca anlatı alt işlemini çalıştırır.
  RETURN public.dnd_apply_gm_update_v4(p_room_code,p_gm_key,public.dnd_strip_auto_roll_markers_a1632(v_stored_narrative),v_update,NULL);
END;
$function$;
ALTER FUNCTION public.dnd_apply_gm_update_v4_narrative_retry_v1(text,text,uuid,text,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.dnd_apply_gm_update_v4_narrative_retry_v1(text,text,uuid,text,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.dnd_apply_gm_update_v4_narrative_retry_v1(text,text,uuid,text,jsonb) TO anon,authenticated;

COMMIT;

-- Salt okunur kurulum kontrolleri (izole ortamda çalıştırın):
-- SELECT to_regclass('public.narrative_session_state'),to_regclass('public.narrative_relationships'),
--        to_regclass('public.narrative_npc_memory'),to_regclass('public.narrative_receipts');
-- SELECT to_regprocedure('public.dnd_get_narrative_context_v1(text,text,text[])'),
--        to_regprocedure('public.dnd_set_narrative_npc_private_agenda_v1(text,text,text,text)'),
--        to_regprocedure('public.dnd_apply_gm_update_v4(text,text,text,jsonb,text)'),
--        to_regprocedure('public.dnd_get_gm_update_v4_narrative_retry_status_v1(text,text,uuid,text)'),
--        to_regprocedure('public.dnd_apply_gm_update_v4_narrative_retry_v1(text,text,uuid,text,jsonb)');
          then coalesce(ids_memory.memory_record->>'updated_turn',ids_memory.memory_record->>'updatedTurn')::integer
          else null end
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
    SELECT n.value->>'name' AS memory_name
      FROM jsonb_array_elements(coalesce(v_memory->'npcs','[]'::jsonb)) n(value)
     WHERE coalesce(n.value->>'key',CASE WHEN n.value->>'id' LIKE 'npc:%' THEN n.value->>'id' END,
       CASE WHEN n.value->>'npc_id' LIKE 'npc:%' THEN n.value->>'npc_id' END,
       public.dnd_npc_key_from_name_a1632(n.value->>'name'))=ids.npc_id
     LIMIT 1
  ) ids_memory ON true
  LEFT JOIN public.narrative_npc_memory m ON m.room_id=v_room_id AND m.npc_id=ids.npc_id;

  RETURN jsonb_build_object(
    'room_turn_no',v_turn_no,
    'session',jsonb_build_object('q_streak',v_session.q_streak,'tension',v_session.tension,'tone',v_session.last_tone,
      'npc_reactions',v_session.last_npc_reactions,'last_travel_days_elapsed',v_session.last_travel_days_elapsed,
      'active_hooks',v_session.active_hooks,'resolved_hooks',v_session.resolved_hooks),
    'npc_context',v_npcs,
    'context_limits',jsonb_build_object('active_scene_npc_count',coalesce(array_length(p_npc_ids,1),0),
      'knowledge_scope','aktif sahne NPC + ipucu referansı + anlatıda NPC adı/ipucu adı/öğrenme fiili; görüş/işitme geometrisi değildir')
  );
END;
$function$;
ALTER FUNCTION public.dnd_get_narrative_context_v1(text,text,text[]) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.dnd_get_narrative_context_v1(text,text,text[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.dnd_get_narrative_context_v1(text,text,text[]) TO anon,authenticated;

-- Özel gündemleri yalnızca GM anahtarıyla elle hazırlamak için dar kapsamlı RPC.
CREATE OR REPLACE FUNCTION public.dnd_set_narrative_npc_private_agenda_v1(
  p_room_code text,p_gm_key text,p_npc_id text,p_private_agenda text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public','pg_temp'
AS $function$
DECLARE v_room_id uuid; v_memory jsonb;
BEGIN
  SELECT id,gm_memory INTO v_room_id,v_memory FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_room_code)) AND gm_key=trim(p_gm_key);
  IF v_room_id IS NULL THEN RAISE EXCEPTION 'NE_AUTH_REQUIRED: Oda veya GM anahtarı doğrulanamadı.'; END IF;
  IF p_npc_id !~ '^npc:[a-z0-9]+(-[a-z0-9]+)*$' OR char_length(coalesce(p_private_agenda,''))>4000 THEN
    RAISE EXCEPTION 'NPC kimliği veya özel gündem metni geçersiz.';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM public.dnd_atlas_entries a WHERE a.room_id=v_room_id AND a.entry_type='npc' AND a.entry_key=p_npc_id)
     AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(v_memory->'npcs','[]'::jsonb)) n(value)
       WHERE coalesce(n.value->>'key',CASE WHEN n.value->>'id' LIKE 'npc:%' THEN n.value->>'id' END,
         CASE WHEN n.value->>'npc_id' LIKE 'npc:%' THEN n.value->>'npc_id' END,
         public.dnd_npc_key_from_name_a1632(n.value->>'name'))=p_npc_id) THEN
    RAISE EXCEPTION 'NPC bu odanın GM hafızasında/Külliyatında bulunamadı.';
  END IF;
  INSERT INTO public.narrative_npc_memory(room_id,npc_id,private_agenda)
  VALUES(v_room_id,p_npc_id,coalesce(p_private_agenda,''))
  ON CONFLICT(room_id,npc_id) DO UPDATE SET private_agenda=EXCLUDED.private_agenda,updated_at=now();
  RETURN jsonb_build_object('saved',true,'npc_id',p_npc_id);
END;
$function$;
ALTER FUNCTION public.dnd_set_narrative_npc_private_agenda_v1(text,text,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.dnd_set_narrative_npc_private_agenda_v1(text,text,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.dnd_set_narrative_npc_private_agenda_v1(text,text,text,text) TO anon,authenticated;

-- Mevcut V4 fonksiyonunu mekanik taban adıyla sakla. Bu fonksiyon aynı request_id
-- ve aynı mekanik payload için replay sonucunu döndürür; ne artık bu gövdeye dahil değil.
DO $a1632_rename$
BEGIN
  IF to_regprocedure('public.dnd_apply_gm_update_v4_mechanical_base(text,text,text,jsonb,text)') IS NULL THEN
    IF to_regprocedure('public.dnd_apply_gm_update_v4(text,text,text,jsonb,text)') IS NULL THEN
      RAISE EXCEPTION 'A16.32: V4 mekanik RPC yeniden adlandırılamadı; fonksiyon bulunamadı.';
    END IF;
    EXECUTE 'ALTER FUNCTION public.dnd_apply_gm_update_v4(text,text,text,jsonb,text) RENAME TO dnd_apply_gm_update_v4_mechanical_base';
  END IF;
END;
$a1632_rename$;
REVOKE ALL ON FUNCTION public.dnd_apply_gm_update_v4_mechanical_base(text,text,text,jsonb,text) FROM PUBLIC,anon,authenticated;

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

-- Eski tur/revizyon nedeniyle istemci normal parser'ı geçemediğinde, yalnızca aynı
-- request_id için önceden saklanmış mekanik gövdeden güvenli anlatı yeniden denemesi.
-- Status RPC hiçbir mekanik payload veya özel NPC metni döndürmez.
CREATE OR REPLACE FUNCTION public.dnd_get_gm_update_v4_narrative_retry_status_v1(
  p_room_code text,p_gm_key text,p_request_id uuid,p_narrative text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public','pg_temp'
AS $function$
DECLARE
  v_room_id uuid;
  v_receipt public.dnd_gm_update_v4_receipts%ROWTYPE;
  v_already_applied boolean := false;
BEGIN
  SELECT id INTO v_room_id FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_room_code)) AND gm_key=trim(p_gm_key);
  IF v_room_id IS NULL THEN RAISE EXCEPTION 'NE_AUTH_REQUIRED: Oda veya GM anahtarı doğrulanamadı.'; END IF;
  SELECT * INTO v_receipt FROM public.dnd_gm_update_v4_receipts
   WHERE room_id=v_room_id AND request_id=p_request_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('retryable',false,'reason','NO_MECHANICAL_RECEIPT'); END IF;
  SELECT EXISTS(SELECT 1 FROM public.narrative_receipts r WHERE r.room_id=v_room_id AND r.request_id=p_request_id)
    INTO v_already_applied;
  IF v_already_applied THEN RETURN jsonb_build_object('retryable',false,'reason','NARRATIVE_ALREADY_APPLIED'); END IF;
  IF v_receipt.mechanical_payload IS NULL THEN
    RETURN jsonb_build_object('retryable',false,'reason','LEGACY_RECEIPT_WITHOUT_RETRY_PAYLOAD');
  END IF;
  IF public.dnd_strip_auto_roll_markers_a1632(v_receipt.mechanical_payload->>'narrative') IS DISTINCT FROM btrim(coalesce(p_narrative,'')) THEN
    RETURN jsonb_build_object('retryable',false,'reason','NARRATIVE_TEXT_CHANGED');
  END IF;
  RETURN jsonb_build_object('retryable',true,'accepted_turn_no',v_receipt.accepted_turn_no,
    'mechanical_digest',coalesce(v_receipt.mechanical_digest,v_receipt.payload_hash));
END;
$function$;
ALTER FUNCTION public.dnd_get_gm_update_v4_narrative_retry_status_v1(text,text,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.dnd_get_gm_update_v4_narrative_retry_status_v1(text,text,uuid,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.dnd_get_gm_update_v4_narrative_retry_status_v1(text,text,uuid,text) TO anon,authenticated;

CREATE OR REPLACE FUNCTION public.dnd_apply_gm_update_v4_narrative_retry_v1(
  p_room_code text,p_gm_key text,p_request_id uuid,p_narrative text,p_ne jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public','pg_temp'
AS $function$
DECLARE
  v_room_id uuid;
  v_mechanical_payload jsonb;
  v_stored_narrative text;
  v_update jsonb;
BEGIN
  SELECT id INTO v_room_id FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_room_code)) AND gm_key=trim(p_gm_key)
   FOR UPDATE;
  IF v_room_id IS NULL THEN RAISE EXCEPTION 'NE_AUTH_REQUIRED: Oda veya GM anahtarı doğrulanamadı.'; END IF;
  SELECT mechanical_payload INTO v_mechanical_payload
    FROM public.dnd_gm_update_v4_receipts
   WHERE room_id=v_room_id AND request_id=p_request_id FOR UPDATE;
  IF NOT FOUND OR v_mechanical_payload IS NULL THEN
    RAISE EXCEPTION 'Anlatı yeniden denemesi için saklanmış mekanik receipt bulunamadı.';
  END IF;
  v_stored_narrative:=v_mechanical_payload->>'narrative';
  IF public.dnd_strip_auto_roll_markers_a1632(v_stored_narrative) IS DISTINCT FROM btrim(coalesce(p_narrative,'')) THEN
    RAISE EXCEPTION 'Anlatı metni ilk mekanik istekteki metinle aynı değil; yalnızca ne düzeltmesi yeniden denenebilir.';
  END IF;
  v_update:=v_mechanical_payload || jsonb_build_object('ne',p_ne);
  -- Wrapper mekanik receipt'i replay eder, sonra yalnızca anlatı alt işlemini çalıştırır.
  RETURN public.dnd_apply_gm_update_v4(p_room_code,p_gm_key,public.dnd_strip_auto_roll_markers_a1632(v_stored_narrative),v_update,NULL);
END;
$function$;
ALTER FUNCTION public.dnd_apply_gm_update_v4_narrative_retry_v1(text,text,uuid,text,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.dnd_apply_gm_update_v4_narrative_retry_v1(text,text,uuid,text,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.dnd_apply_gm_update_v4_narrative_retry_v1(text,text,uuid,text,jsonb) TO anon,authenticated;

COMMIT;

-- Salt okunur kurulum kontrolleri (izole ortamda çalıştırın):
-- SELECT to_regclass('public.narrative_session_state'),to_regclass('public.narrative_relationships'),
--        to_regclass('public.narrative_npc_memory'),to_regclass('public.narrative_receipts');
-- SELECT to_regprocedure('public.dnd_get_narrative_context_v1(text,text,text[])'),
--        to_regprocedure('public.dnd_set_narrative_npc_private_agenda_v1(text,text,text,text)'),
--        to_regprocedure('public.dnd_apply_gm_update_v4(text,text,text,jsonb,text)'),
--        to_regprocedure('public.dnd_get_gm_update_v4_narrative_retry_status_v1(text,text,uuid,text)'),
--        to_regprocedure('public.dnd_apply_gm_update_v4_narrative_retry_v1(text,text,uuid,text,jsonb)');