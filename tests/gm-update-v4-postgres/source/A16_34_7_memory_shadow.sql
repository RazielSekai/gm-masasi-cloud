-- GM Masasi V4.1 / A16.34.7
-- Gölge denetimi ve kanıt/olay günlüğü.
-- Bu dosya HAZIRLANMIŞTIR; canlı veritabanına uygulanmamıştır.
-- Önkoşul: mevcut V4 tabloları dnd_rooms, dnd_messages,
-- dnd_players, dnd_inventory_events ve dnd_gm_update_v4_receipts.

DO $preflight$
BEGIN
  IF to_regclass('public.dnd_rooms') IS NULL
     OR to_regclass('public.dnd_messages') IS NULL
     OR to_regclass('public.dnd_players') IS NULL
     OR to_regclass('public.dnd_inventory_events') IS NULL
     OR to_regclass('public.dnd_gm_inventory_batches') IS NULL
     OR to_regclass('public.dnd_gm_update_v4_receipts') IS NULL THEN
    RAISE EXCEPTION 'A16.34.7 ÖNKOŞUL_EKSİK: mevcut GM Masası V4 tabloları bulunamadı.';
  END IF;
END;
$preflight$;

CREATE SCHEMA IF NOT EXISTS gm_private;
REVOKE ALL ON SCHEMA gm_private FROM PUBLIC, anon, authenticated;

CREATE TABLE IF NOT EXISTS public.dnd_memory_shadow_runs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  turn_no integer NOT NULL CHECK (turn_no >= 0),
  base_revision integer NOT NULL CHECK (base_revision >= 0),
  inventory_batch_id uuid,
  inventory_events_through_seq bigint,
  candidate_digest text NOT NULL CHECK (candidate_digest ~ '^[a-f0-9]{32}$'),
  memory_before jsonb NOT NULL CHECK (jsonb_typeof(memory_before) = 'object'),
  memory_after jsonb NOT NULL CHECK (jsonb_typeof(memory_after) = 'object'),
  memory_diff jsonb NOT NULL CHECK (jsonb_typeof(memory_diff) = 'object'),
  findings jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(findings) = 'object'),
  narrative text NOT NULL DEFAULT '',
  status text NOT NULL DEFAULT 'previewed'
    CHECK (status IN ('previewed','applied','superseded','stale')),
  created_at timestamptz NOT NULL DEFAULT now(),
  applied_at timestamptz,
  CONSTRAINT dnd_memory_shadow_runs_room_request_digest_uq
    UNIQUE (room_id, request_id, candidate_digest)
);

ALTER TABLE public.dnd_memory_shadow_runs
  ADD COLUMN IF NOT EXISTS inventory_batch_id uuid,
  ADD COLUMN IF NOT EXISTS inventory_events_through_seq bigint;

ALTER TABLE public.dnd_memory_shadow_runs
  DROP CONSTRAINT IF EXISTS dnd_memory_shadow_runs_status_check;
ALTER TABLE public.dnd_memory_shadow_runs
  ADD CONSTRAINT dnd_memory_shadow_runs_status_check
  CHECK (status IN ('previewed','applied','superseded','stale'));

DO $batch_meta_constraint$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid='public.dnd_memory_shadow_runs'::regclass
      AND conname='dnd_memory_shadow_runs_inventory_through_ck'
  ) THEN
    ALTER TABLE public.dnd_memory_shadow_runs
      ADD CONSTRAINT dnd_memory_shadow_runs_inventory_through_ck
      CHECK (inventory_events_through_seq IS NULL OR inventory_events_through_seq >= 0);
  END IF;
END;
$batch_meta_constraint$;

CREATE INDEX IF NOT EXISTS dnd_memory_shadow_runs_room_created_idx
  ON public.dnd_memory_shadow_runs(room_id, created_at DESC);
CREATE INDEX IF NOT EXISTS dnd_memory_shadow_runs_room_request_idx
  ON public.dnd_memory_shadow_runs(room_id, request_id);

CREATE TABLE IF NOT EXISTS public.dnd_memory_evidence_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  shadow_run_id uuid NOT NULL REFERENCES public.dnd_memory_shadow_runs(id) ON DELETE CASCADE,
  event_index integer NOT NULL CHECK (event_index > 0),
  operation_id integer NOT NULL CHECK (operation_id > 0),
  event_kind text NOT NULL CHECK (event_kind IN (
    'npc_record','npc_fact','npc_state','quest','clue','decision','open_thread',
    'campaign','scene','game_time','combat','other'
  )),
  collection_name text NOT NULL CHECK (char_length(collection_name) <= 32),
  subject_key text NOT NULL CHECK (char_length(subject_key) BETWEEN 1 AND 120),
  change_type text NOT NULL CHECK (change_type IN ('added','updated','removed','resolved')),
  label text NOT NULL DEFAULT '' CHECK (char_length(label) <= 180),
  claim text NOT NULL CHECK (char_length(claim) BETWEEN 1 AND 360),
  basis text NOT NULL CHECK (basis IN (
    'direct_message','roll_result','server_event','gm_narrative',
    'prior_memory','inference','unknown'
  )),
  proof_status text NOT NULL CHECK (proof_status IN (
    'source_confirmed','gm_authored','historical_reference','unverified','missing','orphan'
  )),
  evidence_message_ids bigint[] NOT NULL DEFAULT ARRAY[]::bigint[],
  inventory_event_seqs bigint[] NOT NULL DEFAULT ARRAY[]::bigint[],
  source_excerpt text,
  prior_memory_ref text,
  evidence_snapshot jsonb NOT NULL DEFAULT '{}'::jsonb
    CHECK (jsonb_typeof(evidence_snapshot) = 'object'),
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT dnd_memory_evidence_events_run_index_uq UNIQUE (shadow_run_id, event_index),
  CONSTRAINT dnd_memory_evidence_events_run_operation_uq UNIQUE (shadow_run_id, operation_id),
  CONSTRAINT dnd_memory_evidence_events_message_count_ck CHECK (cardinality(evidence_message_ids) <= 6),
  CONSTRAINT dnd_memory_evidence_events_inventory_count_ck CHECK (cardinality(inventory_event_seqs) <= 6),
  CONSTRAINT dnd_memory_evidence_events_source_excerpt_ck CHECK (source_excerpt IS NULL OR char_length(source_excerpt) <= 240),
  CONSTRAINT dnd_memory_evidence_events_prior_ref_ck CHECK (prior_memory_ref IS NULL OR char_length(prior_memory_ref) <= 120)
);

CREATE INDEX IF NOT EXISTS dnd_memory_evidence_events_run_idx
  ON public.dnd_memory_evidence_events(shadow_run_id, event_index);
CREATE INDEX IF NOT EXISTS dnd_memory_evidence_events_room_created_idx
  ON public.dnd_memory_evidence_events(room_id, created_at DESC);

-- Bu kayıtlar yalnızca doğrulanmış oda anahtarlı RPC'lerden yazılır/okunur.
ALTER TABLE public.dnd_memory_shadow_runs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.dnd_memory_evidence_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.dnd_memory_shadow_runs FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.dnd_memory_evidence_events FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION gm_private.guard_memory_shadow_run_update_v1()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog
AS $function$
BEGIN
  IF NEW.id IS DISTINCT FROM OLD.id
     OR NEW.room_id IS DISTINCT FROM OLD.room_id
     OR NEW.request_id IS DISTINCT FROM OLD.request_id
     OR NEW.turn_no IS DISTINCT FROM OLD.turn_no
     OR NEW.base_revision IS DISTINCT FROM OLD.base_revision
     OR NEW.inventory_batch_id IS DISTINCT FROM OLD.inventory_batch_id
     OR NEW.inventory_events_through_seq IS DISTINCT FROM OLD.inventory_events_through_seq
     OR NEW.candidate_digest IS DISTINCT FROM OLD.candidate_digest
     OR NEW.memory_before IS DISTINCT FROM OLD.memory_before
     OR NEW.memory_after IS DISTINCT FROM OLD.memory_after
     OR NEW.memory_diff IS DISTINCT FROM OLD.memory_diff
     OR NEW.findings IS DISTINCT FROM OLD.findings
     OR NEW.narrative IS DISTINCT FROM OLD.narrative
     OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
    RAISE EXCEPTION 'GÖLGE_KAYDI_DEĞİŞTİRİLEMEZ';
  END IF;
  IF NOT (
    OLD.status = 'previewed' AND NEW.status IN ('applied','superseded','stale')
  ) THEN
    RAISE EXCEPTION 'GÖLGE_KAYDI_DURUM_GEÇİŞİ_GEÇERSİZ';
  END IF;
  IF NEW.status = 'applied' AND NEW.applied_at IS NULL THEN
    RAISE EXCEPTION 'UYGULANAN_GÖLGE_KAYDININ_TARİHİ_OLMALI';
  END IF;
  IF NEW.status <> 'applied' AND NEW.applied_at IS DISTINCT FROM OLD.applied_at THEN
    RAISE EXCEPTION 'UYGULANMA_TARİHİ_YALNIZ_APPLIED_DURUMUNDA_YAZILIR';
  END IF;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION gm_private.guard_memory_evidence_append_only_v1()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog
AS $function$
BEGIN
  -- Oda/denetim kaydı silinirken FK zincirinin temizlenmesine izin ver;
  -- uygulama veya normal SQL oturumundan tekil olay değişikliği yine yasaktır.
  IF TG_OP = 'DELETE' AND pg_trigger_depth() > 1 THEN
    RETURN OLD;
  END IF;
  RAISE EXCEPTION 'KANIT_OLAYLARI_YALNIZCA_EKLENEBİLİR';
END;
$function$;

DROP TRIGGER IF EXISTS dnd_memory_shadow_runs_guard_update_v1
  ON public.dnd_memory_shadow_runs;
CREATE TRIGGER dnd_memory_shadow_runs_guard_update_v1
BEFORE UPDATE ON public.dnd_memory_shadow_runs
FOR EACH ROW EXECUTE FUNCTION gm_private.guard_memory_shadow_run_update_v1();

DROP TRIGGER IF EXISTS dnd_memory_evidence_events_append_only_v1
  ON public.dnd_memory_evidence_events;
CREATE TRIGGER dnd_memory_evidence_events_append_only_v1
BEFORE UPDATE OR DELETE ON public.dnd_memory_evidence_events
FOR EACH ROW EXECUTE FUNCTION gm_private.guard_memory_evidence_append_only_v1();

DROP FUNCTION IF EXISTS public.dnd_record_memory_shadow_v1(
  text,text,uuid,integer,integer,jsonb,jsonb,jsonb,jsonb,jsonb,text
);
DROP FUNCTION IF EXISTS gm_private.record_memory_shadow_v1(
  text,text,uuid,integer,integer,jsonb,jsonb,jsonb,jsonb,jsonb,text
);

CREATE OR REPLACE FUNCTION gm_private.record_memory_shadow_v1(
  p_room_code text,
  p_gm_key text,
  p_request_id uuid,
  p_turn_no integer,
  p_base_revision integer,
  p_inventory_batch_id uuid,
  p_inventory_events_through_seq bigint,
  p_memory_before jsonb,
  p_memory_after jsonb,
  p_memory_diff jsonb,
  p_findings jsonb,
  p_events jsonb,
  p_narrative text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog
AS $function$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_revision integer;
  v_digest text;
  v_existing public.dnd_memory_shadow_runs%ROWTYPE;
  v_inventory_batch public.dnd_gm_inventory_batches%ROWTYPE;
  v_run_id uuid;
  v_event jsonb;
  v_event_index integer := 0;
  v_operation_id integer;
  v_kind text;
  v_collection text;
  v_subject text;
  v_change text;
  v_label text;
  v_claim text;
  v_basis text;
  v_status text;
  v_message_ids bigint[];
  v_inventory_seqs bigint[];
  v_excerpt text;
  v_prior_ref text;
  v_proof_present boolean;
  v_snapshot jsonb;
  v_count integer;
  v_expected_ops integer;
BEGIN
  IF p_room_code IS NULL OR p_gm_key IS NULL OR btrim(p_gm_key) = '' THEN
    RAISE EXCEPTION 'GÖLGE_KAYDI_ODA_ANAHTARI_GEREKLİ';
  END IF;
  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code = upper(btrim(p_room_code))
     AND gm_key = btrim(p_gm_key)
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'GÖLGE_KAYDI_ODA_VEYA_ANAHTAR_HATALI'; END IF;

  IF p_request_id IS NULL OR p_turn_no IS NULL OR p_base_revision IS NULL THEN
    RAISE EXCEPTION 'GÖLGE_KAYDI_İSTEK_BİLGİSİ_EKSİK';
  END IF;
  IF p_turn_no <> v_room.turn_no THEN RAISE EXCEPTION 'GÖLGE_KAYDI_TUR_ESKİ'; END IF;
  v_revision := CASE
    WHEN coalesce(v_room.gm_memory->>'revision','') ~ '^[0-9]+$'
      THEN (v_room.gm_memory->>'revision')::integer
    ELSE 0 END;
  IF p_base_revision <> v_revision THEN RAISE EXCEPTION 'GÖLGE_KAYDI_HAFIZA_REVİZYONU_ESKİ'; END IF;
  IF jsonb_typeof(p_memory_before) <> 'object'
     OR jsonb_typeof(p_memory_after) <> 'object'
     OR jsonb_typeof(p_memory_diff) <> 'object'
     OR jsonb_typeof(p_findings) <> 'object'
     OR jsonb_typeof(p_events) <> 'array' THEN
    RAISE EXCEPTION 'GÖLGE_KAYDI_JSON_ŞEMASI_GEÇERSİZ';
  END IF;
  IF char_length(coalesce(p_narrative,'')) > 2500
     OR octet_length(p_memory_before::text) > 16000
     OR octet_length(p_memory_after::text) > 16000
     OR octet_length(p_memory_diff::text) > 60000
     OR octet_length(p_findings::text) > 30000
     OR jsonb_array_length(p_events) > 132
     OR octet_length(p_events::text) > 120000 THEN
    RAISE EXCEPTION 'GÖLGE_KAYDI_BOYUT_SINIRI_AŞILDI';
  END IF;
  IF coalesce(p_memory_before->>'revision','') <> p_base_revision::text THEN
    RAISE EXCEPTION 'GÖLGE_KAYDI_TEMEL_HAFIZA_REVİZYONU_UYUŞMUYOR';
  END IF;
  IF coalesce(p_memory_after->>'revision','') <> (p_base_revision + 1)::text THEN
    RAISE EXCEPTION 'GÖLGE_KAYDI_YENİ_HAFIZA_REVİZYONU_UYUŞMUYOR';
  END IF;
  IF coalesce(p_memory_diff->>'version','') <> '1'
     OR jsonb_typeof(p_memory_diff->'operations') <> 'array'
     OR jsonb_array_length(p_memory_diff->'operations') > 100 THEN
    RAISE EXCEPTION 'GÖLGE_KAYDI_FARK_ŞEMASI_GEÇERSİZ';
  END IF;

  v_digest := md5(jsonb_build_object(
    'memory_before',p_memory_before,
    'memory_after',p_memory_after,
    'memory_diff',p_memory_diff,
    'inventory_batch_id',p_inventory_batch_id,
    'inventory_events_through_seq',p_inventory_events_through_seq,
    'findings',p_findings,
    'events',p_events,
    'turn_no',p_turn_no,
    'base_revision',p_base_revision,
    'narrative',coalesce(p_narrative,'')
  )::text);

  SELECT * INTO v_existing
    FROM public.dnd_memory_shadow_runs
   WHERE room_id = v_room.id
     AND request_id = p_request_id
     AND candidate_digest = v_digest;
  IF FOUND THEN
    IF v_existing.status <> 'previewed' THEN
      RETURN jsonb_build_object(
        'saved',false,'reason','preview_not_active','run_id',v_existing.id,
        'status',v_existing.status,'candidate_digest',v_existing.candidate_digest,
        'idempotent_replay',true
      );
    END IF;
    SELECT * INTO v_inventory_batch
      FROM public.dnd_gm_inventory_batches
     WHERE batch_id=p_inventory_batch_id
       AND room_id=v_room.id
       AND through_seq=p_inventory_events_through_seq
       AND consumed_at IS NULL
       AND superseded_at IS NULL
     FOR SHARE;
    IF NOT FOUND THEN
      UPDATE public.dnd_memory_shadow_runs SET status='stale'
       WHERE id=v_existing.id AND status='previewed';
      RETURN jsonb_build_object(
        'saved',false,'reason','inventory_batch_stale','run_id',v_existing.id,
        'status','stale','candidate_digest',v_existing.candidate_digest,
        'idempotent_replay',true
      );
    END IF;
    RETURN jsonb_build_object(
      'saved',true,'run_id',v_existing.id,'status',v_existing.status,
      'candidate_digest',v_existing.candidate_digest,'idempotent_replay',true
    );
  END IF;

  IF p_inventory_batch_id IS NULL OR p_inventory_events_through_seq IS NULL
     OR p_inventory_events_through_seq < 0 THEN
    RAISE EXCEPTION 'GÖLGE_KAYDI_ENVANTER_PAKET_KİMLİĞİ_EKSİK';
  END IF;
  SELECT * INTO v_inventory_batch
    FROM public.dnd_gm_inventory_batches
   WHERE batch_id=p_inventory_batch_id
     AND room_id=v_room.id
     AND through_seq=p_inventory_events_through_seq
     AND consumed_at IS NULL
     AND superseded_at IS NULL
   FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'GÖLGE_KAYDI_ENVANTER_PAKETİ_ETKİN_DEĞİL_VEYA_İMLEÇ_UYUŞMUYOR';
  END IF;

  UPDATE public.dnd_memory_shadow_runs
     SET status = CASE
       WHEN turn_no <> p_turn_no OR base_revision <> p_base_revision THEN 'stale'
       ELSE 'superseded' END
   WHERE room_id = v_room.id AND status = 'previewed'
     AND (request_id <> p_request_id OR candidate_digest <> v_digest);

  INSERT INTO public.dnd_memory_shadow_runs(
    room_id,request_id,turn_no,base_revision,inventory_batch_id,inventory_events_through_seq,candidate_digest,
    memory_before,memory_after,memory_diff,findings,narrative,status
  ) VALUES (
    v_room.id,p_request_id,p_turn_no,p_base_revision,p_inventory_batch_id,p_inventory_events_through_seq,v_digest,
    p_memory_before,p_memory_after,p_memory_diff,p_findings,coalesce(p_narrative,''),'previewed'
  ) RETURNING id INTO v_run_id;

  FOR v_event IN SELECT value FROM jsonb_array_elements(p_events) AS e(value)
  LOOP
    v_event_index := v_event_index + 1;
    IF jsonb_typeof(v_event) <> 'object' THEN RAISE EXCEPTION 'GÖLGE_OLAY_%_NESNE_DEĞİL',v_event_index; END IF;
    v_operation_id := CASE WHEN coalesce(v_event->>'operation_id','') ~ '^[0-9]+$'
      THEN (v_event->>'operation_id')::integer ELSE NULL END;
    v_kind := coalesce(v_event->>'event_kind','other');
    v_collection := coalesce(v_event->>'collection','other');
    v_subject := btrim(coalesce(v_event->>'subject_key',''));
    v_change := coalesce(v_event->>'change_type','');
    v_label := left(coalesce(v_event->>'label',''),180);
    v_claim := left(btrim(coalesce(v_event->>'claim','')),360);
    v_basis := coalesce(v_event->>'basis','unknown');
    v_excerpt := nullif(left(btrim(coalesce(v_event->>'source_excerpt','')),240),'');
    v_prior_ref := nullif(left(btrim(coalesce(v_event->>'prior_memory_ref','')),120),'');
    IF jsonb_typeof(v_event->'proof_present') IS DISTINCT FROM 'boolean' THEN
      RAISE EXCEPTION 'GÖLGE_OLAY_%_PROOF_PRESENT_BOOLEAN_OLMALI',v_event_index;
    END IF;
    v_proof_present := (v_event->>'proof_present')::boolean;

    IF v_operation_id IS NULL OR v_operation_id <= 0
       OR v_kind NOT IN ('npc_record','npc_fact','npc_state','quest','clue','decision','open_thread','campaign','scene','game_time','combat','other')
       OR v_change NOT IN ('added','updated','removed','resolved')
       OR v_basis NOT IN ('direct_message','roll_result','server_event','gm_narrative','prior_memory','inference','unknown')
       OR v_subject = '' OR v_claim = '' THEN
      RAISE EXCEPTION 'GÖLGE_OLAY_%_ALANLARI_GEÇERSİZ',v_event_index;
    END IF;
    IF v_collection = 'proof_only' THEN
      IF v_operation_id < 1000 THEN
        RAISE EXCEPTION 'GÖLGE_OLAY_%_YETİM_KAYIT_ETİKETİ_GEÇERSİZ',v_event_index;
      END IF;
    ELSE
      IF NOT EXISTS (
        SELECT 1 FROM jsonb_array_elements(p_memory_diff->'operations') op(value)
        WHERE (op.value->>'operation_id') ~ '^[0-9]+$'
          AND (op.value->>'operation_id')::integer=v_operation_id
          AND (op.value->>'subject_key')=v_subject
          AND (op.value->>'change')=v_change
          AND coalesce(op.value->>'collection','')=v_collection
      ) THEN RAISE EXCEPTION 'GÖLGE_OLAY_%_GERÇEK_HAFIZA_FARKIYLA_EŞLEŞMİYOR',v_event_index; END IF;
    END IF;
    IF jsonb_typeof(coalesce(v_event->'evidence_message_ids','[]'::jsonb)) <> 'array'
       OR jsonb_typeof(coalesce(v_event->'inventory_event_seqs','[]'::jsonb)) <> 'array' THEN
      RAISE EXCEPTION 'GÖLGE_OLAY_%_KAYNAK_DİZİLERİ_GEÇERSİZ',v_event_index;
    END IF;
    IF jsonb_array_length(coalesce(v_event->'evidence_message_ids','[]'::jsonb)) > 6
       OR jsonb_array_length(coalesce(v_event->'inventory_event_seqs','[]'::jsonb)) > 6 THEN
      RAISE EXCEPTION 'GÖLGE_OLAY_%_KAYNAK_DİZİSİ_ÇOK_UZUN',v_event_index;
    END IF;
    SELECT coalesce(array_agg(x::bigint),'{}'::bigint[]) INTO v_message_ids
      FROM jsonb_array_elements_text(coalesce(v_event->'evidence_message_ids','[]'::jsonb)) t(x)
     WHERE x ~ '^[0-9]+$';
    SELECT coalesce(array_agg(x::bigint),'{}'::bigint[]) INTO v_inventory_seqs
      FROM jsonb_array_elements_text(coalesce(v_event->'inventory_event_seqs','[]'::jsonb)) t(x)
     WHERE x ~ '^[0-9]+$';
    IF cardinality(v_message_ids) <> jsonb_array_length(coalesce(v_event->'evidence_message_ids','[]'::jsonb))
       OR cardinality(v_inventory_seqs) <> jsonb_array_length(coalesce(v_event->'inventory_event_seqs','[]'::jsonb))
       OR cardinality(v_message_ids) <> cardinality(ARRAY(SELECT DISTINCT unnest(v_message_ids)))
       OR cardinality(v_inventory_seqs) <> cardinality(ARRAY(SELECT DISTINCT unnest(v_inventory_seqs))) THEN
      RAISE EXCEPTION 'GÖLGE_OLAY_%_KAYNAK_KİMLİKLERİ_GEÇERSİZ',v_event_index;
    END IF;

    v_snapshot := '{}'::jsonb;
    IF v_basis IN ('direct_message','roll_result') THEN
      IF cardinality(v_message_ids) = 0 OR cardinality(v_inventory_seqs) > 0
         OR v_excerpt IS NOT NULL OR v_prior_ref IS NOT NULL THEN
        RAISE EXCEPTION 'GÖLGE_OLAY_%_MESAJ_KAYNAĞI_EKSİK_VEYA_KARIŞIK',v_event_index;
      END IF;
      IF EXISTS (
        SELECT 1 FROM unnest(v_message_ids) AS ids(id)
        LEFT JOIN public.dnd_messages m ON m.id=ids.id AND m.room_id=v_room.id
        LEFT JOIN public.dnd_players source_player
          ON source_player.id=m.player_id AND source_player.room_id=v_room.id
        WHERE m.id IS NULL OR m.turn_no<>p_turn_no
          OR (v_basis='direct_message' AND (m.kind NOT IN ('action','chat') OR m.player_id IS NULL OR source_player.role IS DISTINCT FROM 'player'))
          OR (v_basis='roll_result' AND (m.kind<>'roll' OR m.player_id IS NULL OR source_player.role IS DISTINCT FROM 'player'))
      ) THEN RAISE EXCEPTION 'GÖLGE_OLAY_%_MESAJ_KAYNAĞI_ODA_TUR_VEYA_TÜRLE_UYUŞMUYOR',v_event_index; END IF;
      SELECT jsonb_build_object('messages',coalesce(jsonb_agg(jsonb_build_object(
        'id',m.id,'turn_no',m.turn_no,'kind',m.kind,'player_id',m.player_id,
        'player_name',p.display_name,'player_role',p.role,'excerpt',left(m.content,600),'created_at',m.created_at
      ) ORDER BY m.id),'[]'::jsonb)) INTO v_snapshot
      FROM public.dnd_messages m LEFT JOIN public.dnd_players p ON p.id=m.player_id
      WHERE m.room_id=v_room.id AND m.id=ANY(v_message_ids);
      v_status := 'source_confirmed';
    ELSIF v_basis='server_event' THEN
      IF cardinality(v_inventory_seqs)=0 OR cardinality(v_message_ids)>0
         OR v_excerpt IS NOT NULL OR v_prior_ref IS NOT NULL THEN
        RAISE EXCEPTION 'GÖLGE_OLAY_%_SUNUCU_OLAY_KAYNAĞI_EKSİK_VEYA_KARIŞIK',v_event_index;
      END IF;
      IF EXISTS (
        SELECT 1 FROM unnest(v_inventory_seqs) AS ids(seq)
        LEFT JOIN public.dnd_inventory_events e ON e.event_seq=ids.seq AND e.room_id=v_room.id
        LEFT JOIN public.dnd_players event_player ON event_player.id=e.player_id AND event_player.room_id=v_room.id
        WHERE e.event_seq IS NULL OR event_player.id IS NULL OR event_player.role<>'player'
           OR e.event_type='handoff_snapshot'
           OR ids.seq <= v_inventory_batch.from_seq
           OR ids.seq > v_inventory_batch.through_seq
      ) THEN RAISE EXCEPTION 'GÖLGE_OLAY_%_SUNUCU_OLAYI_BU_ENVANTER_PAKETİNDE_DEĞİL',v_event_index; END IF;
      SELECT jsonb_build_object('inventory_events',coalesce(jsonb_agg(jsonb_build_object(
        'event_seq',e.event_seq,'player_id',e.player_id,'player_name',event_player.display_name,'event_type',e.event_type,
        'item_instance_id',e.item_instance_id,'event_payload',e.event_payload,
        'created_at',e.created_at
      ) ORDER BY e.event_seq),'[]'::jsonb)) INTO v_snapshot
      FROM public.dnd_inventory_events e
      JOIN public.dnd_players event_player ON event_player.id=e.player_id AND event_player.room_id=v_room.id
      WHERE e.room_id=v_room.id AND e.event_seq=ANY(v_inventory_seqs);
      v_status := 'source_confirmed';
    ELSIF v_basis='gm_narrative' THEN
      IF cardinality(v_message_ids)>0 OR cardinality(v_inventory_seqs)>0
         OR v_prior_ref IS NOT NULL OR v_excerpt IS NULL OR char_length(v_excerpt)<8
         OR position(v_excerpt in regexp_replace(coalesce(p_narrative,''),'[[:space:]]+',' ','g'))=0 THEN
        RAISE EXCEPTION 'GÖLGE_OLAY_%_GM_ANLATI_ALINTISI_UYUŞMUYOR',v_event_index;
      END IF;
      v_snapshot := jsonb_build_object('narrative_excerpt',v_excerpt);
      v_status := 'gm_authored';
    ELSIF v_basis='prior_memory' THEN
      IF cardinality(v_message_ids)>0 OR cardinality(v_inventory_seqs)>0
         OR v_excerpt IS NOT NULL OR v_prior_ref IS NULL OR position(v_prior_ref in p_memory_before::text)=0 THEN
        RAISE EXCEPTION 'GÖLGE_OLAY_%_ÖNCEKİ_HAFIZA_REFERANSI_BULUNAMADI',v_event_index;
      END IF;
      v_snapshot := jsonb_build_object('prior_memory_ref',v_prior_ref);
      v_status := 'historical_reference';
    ELSE
      IF cardinality(v_message_ids)>0 OR cardinality(v_inventory_seqs)>0
         OR v_excerpt IS NOT NULL OR v_prior_ref IS NOT NULL THEN
        RAISE EXCEPTION 'GÖLGE_OLAY_%_DOĞRULANMAMIŞ_DAYANAK_KAYNAK_GÖSTEREMEZ',v_event_index;
      END IF;
      v_status := 'unverified';
    END IF;

    -- Durum, istemcinin proof_status alanına güvenilmeden sunucuda belirlenir.
    -- Eşleşmeyen kanıt 'orphan', hiç kanıt eşleşmeyen fark 'missing' olarak saklanır.
    IF v_collection = 'proof_only' THEN
      v_status := 'orphan';
    ELSIF NOT v_proof_present THEN
      IF v_basis <> 'unknown' OR cardinality(v_message_ids) > 0
         OR cardinality(v_inventory_seqs) > 0 OR v_excerpt IS NOT NULL OR v_prior_ref IS NOT NULL THEN
        RAISE EXCEPTION 'GÖLGE_OLAY_%_KANITSIZ_FARK_KAYNAK_GÖSTEREMEZ',v_event_index;
      END IF;
      v_status := 'missing';
    END IF;

    INSERT INTO public.dnd_memory_evidence_events(
      room_id,shadow_run_id,event_index,operation_id,event_kind,collection_name,
      subject_key,change_type,label,claim,basis,proof_status,evidence_message_ids,
      inventory_event_seqs,source_excerpt,prior_memory_ref,evidence_snapshot
    ) VALUES (
      v_room.id,v_run_id,v_event_index,v_operation_id,v_kind,v_collection,
      v_subject,v_change,v_label,v_claim,v_basis,v_status,v_message_ids,
      v_inventory_seqs,v_excerpt,v_prior_ref,coalesce(v_snapshot,'{}'::jsonb)
    );
  END LOOP;

  SELECT jsonb_array_length(p_memory_diff->'operations') INTO v_expected_ops;
  SELECT count(*) INTO v_count FROM public.dnd_memory_evidence_events
   WHERE shadow_run_id=v_run_id AND collection_name<>'proof_only';
  IF v_count <> v_expected_ops THEN
    RAISE EXCEPTION 'GÖLGE_OLAYLARI_HAFIZA_FARKLARIYLA_TAM_EŞLEŞMİYOR';
  END IF;

  RETURN jsonb_build_object(
    'saved',true,'run_id',v_run_id,'status','previewed',
    'candidate_digest',v_digest,'idempotent_replay',false,
    'event_count',v_event_index
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.dnd_record_memory_shadow_v1(
  p_room_code text,
  p_gm_key text,
  p_request_id uuid,
  p_turn_no integer,
  p_base_revision integer,
  p_inventory_batch_id uuid,
  p_inventory_events_through_seq bigint,
  p_memory_before jsonb,
  p_memory_after jsonb,
  p_memory_diff jsonb,
  p_findings jsonb,
  p_events jsonb,
  p_narrative text
)
RETURNS jsonb
LANGUAGE sql
SECURITY DEFINER
SET search_path = pg_catalog
AS $function$
  SELECT gm_private.record_memory_shadow_v1(
    p_room_code,p_gm_key,p_request_id,p_turn_no,p_base_revision,
    p_inventory_batch_id,p_inventory_events_through_seq,
    p_memory_before,p_memory_after,p_memory_diff,p_findings,p_events,p_narrative
  );
$function$;

CREATE OR REPLACE FUNCTION gm_private.get_memory_shadow_history_v1(
  p_room_code text,
  p_gm_key text,
  p_limit integer DEFAULT 8
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog
AS $function$
DECLARE
  v_room_id uuid;
  v_current_turn integer;
  v_current_revision integer;
  v_limit integer := greatest(1,least(coalesce(p_limit,8),20));
  v_runs jsonb;
BEGIN
  SELECT id,turn_no,CASE
    WHEN coalesce(gm_memory->>'revision','') ~ '^[0-9]+$' THEN (gm_memory->>'revision')::integer
    ELSE 0 END
    INTO v_room_id,v_current_turn,v_current_revision
    FROM public.dnd_rooms
   WHERE room_code=upper(btrim(p_room_code)) AND gm_key=btrim(p_gm_key);
  IF v_room_id IS NULL THEN RAISE EXCEPTION 'GÖLGE_GEÇMİŞİ_ODA_VEYA_ANAHTAR_HATALI'; END IF;

  SELECT coalesce(jsonb_agg(x.run_json ORDER BY x.created_at DESC),'[]'::jsonb)
    INTO v_runs
    FROM (
      SELECT r.created_at,
        jsonb_build_object(
          'run_id',r.id,'request_id',r.request_id,'turn_no',r.turn_no,
          'base_revision',r.base_revision,'inventory_batch_id',r.inventory_batch_id,
          'inventory_events_through_seq',r.inventory_events_through_seq,
          'candidate_digest',r.candidate_digest,
          'memory_diff',r.memory_diff,'findings',r.findings,
          'status',CASE WHEN r.status='previewed' AND (r.turn_no<>v_current_turn OR r.base_revision<>v_current_revision) THEN 'stale' ELSE r.status END,
          'created_at',r.created_at,'applied_at',r.applied_at,
          'events',coalesce((
            SELECT jsonb_agg(jsonb_build_object(
              'event_index',e.event_index,'operation_id',e.operation_id,
              'event_kind',e.event_kind,'collection',e.collection_name,
              'subject_key',e.subject_key,'change_type',e.change_type,
              'label',e.label,'claim',e.claim,'basis',e.basis,
              'proof_status',e.proof_status,'evidence_message_ids',e.evidence_message_ids,
              'inventory_event_seqs',e.inventory_event_seqs,'evidence_snapshot',e.evidence_snapshot
            ) ORDER BY e.event_index)
            FROM public.dnd_memory_evidence_events e WHERE e.shadow_run_id=r.id
          ),'[]'::jsonb)
        ) AS run_json
      FROM public.dnd_memory_shadow_runs r
      WHERE r.room_id=v_room_id
      ORDER BY r.created_at DESC
      LIMIT v_limit
    ) x;
  RETURN jsonb_build_object('runs',v_runs,'count',jsonb_array_length(v_runs));
END;
$function$;

CREATE OR REPLACE FUNCTION public.dnd_get_memory_shadow_history_v1(
  p_room_code text,
  p_gm_key text,
  p_limit integer DEFAULT 8
)
RETURNS jsonb
LANGUAGE sql
SECURITY DEFINER
SET search_path = pg_catalog
AS $function$
  SELECT gm_private.get_memory_shadow_history_v1(p_room_code,p_gm_key,p_limit);
$function$;

-- V4 motoru önce temel makbuzu ekler, ardından mechanical_payload alanını doldurur.
-- Gölge önizleme ancak SON yük ile hafıza içeriği birebir eşleşirse uygulanmış sayılır.
CREATE OR REPLACE FUNCTION gm_private.mark_memory_shadow_applied_v1()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog
AS $function$
DECLARE
  v_run public.dnd_memory_shadow_runs%ROWTYPE;
  v_live_memory jsonb;
  v_has_run boolean := false;
BEGIN
  IF NEW.mechanical_payload IS NULL OR jsonb_typeof(NEW.mechanical_payload) <> 'object' THEN
    RETURN NEW;
  END IF;

  SELECT * INTO v_run
    FROM public.dnd_memory_shadow_runs
   WHERE room_id=NEW.room_id AND request_id=NEW.request_id
   ORDER BY created_at DESC
   LIMIT 1
   FOR UPDATE;
  v_has_run := FOUND;
  -- Eski sürümlerin önceden tamamlanmış makbuzları mechanical_digest taşır;
  -- yeni bir makbuzda ise bu alan henüz boş olduğundan etkin gölge önizlemesi zorunludur.
  IF NOT v_has_run THEN
    IF OLD.mechanical_digest IS NULL
       AND OLD.accepted_turn_no IS NULL
       AND OLD.mechanical_payload IS NULL THEN
      RAISE EXCEPTION 'V4_GOLGE_DENETIM_KAYDI_GEREKLI';
    END IF;
    RETURN NEW;
  END IF;

  -- Başarıyla uygulanmış eski bir isteğin idempotent tekrarı, sonraki turların
  -- gm_memory değerini eski önizlemeyle kıyaslamaz; eski makbuzun değişmediğini doğrular.
  IF v_run.status='applied' THEN
    IF OLD.mechanical_payload IS NULL
       OR NEW.mechanical_payload IS DISTINCT FROM OLD.mechanical_payload
       OR NEW.accepted_turn_no IS DISTINCT FROM OLD.accepted_turn_no
       OR OLD.mechanical_payload->'memory' IS DISTINCT FROM v_run.memory_after
       OR OLD.accepted_turn_no IS DISTINCT FROM v_run.turn_no THEN
      RAISE EXCEPTION 'V4_GOLGE_MAKBUZ_HAFIZA_UYUSMAZLIĞI';
    END IF;
    RETURN NEW;
  END IF;

  SELECT gm_memory INTO v_live_memory
    FROM public.dnd_rooms WHERE id=NEW.room_id;

  IF v_run.status <> 'previewed' THEN
    RAISE EXCEPTION 'V4_GOLGE_ÖNİZLEME_ETKİN_DEĞİL';
  END IF;
  IF NEW.mechanical_payload->'memory' IS DISTINCT FROM v_run.memory_after
     OR v_live_memory IS DISTINCT FROM v_run.memory_after
     OR NEW.accepted_turn_no IS DISTINCT FROM v_run.turn_no
     OR coalesce((NEW.mechanical_payload->>'base_revision')::integer,-1) IS DISTINCT FROM v_run.base_revision THEN
    RAISE EXCEPTION 'V4_GOLGE_MAKBUZ_HAFIZA_UYUSMAZLIĞI';
  END IF;

  UPDATE public.dnd_memory_shadow_runs
     SET status='applied',applied_at=now()
   WHERE id=v_run.id AND status='previewed';
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS dnd_gm_receipt_mark_memory_shadow_applied_v1
  ON public.dnd_gm_update_v4_receipts;
DROP TRIGGER IF EXISTS dnd_gm_receipt_match_memory_shadow_applied_v1
  ON public.dnd_gm_update_v4_receipts;
CREATE TRIGGER dnd_gm_receipt_match_memory_shadow_applied_v1
AFTER UPDATE OF mechanical_payload ON public.dnd_gm_update_v4_receipts
FOR EACH ROW EXECUTE FUNCTION gm_private.mark_memory_shadow_applied_v1();

-- Public RPC'ler yalnızca oda anahtarını doğrulayan dar sarmalayıcılardır.
REVOKE ALL ON FUNCTION public.dnd_record_memory_shadow_v1(
  text,text,uuid,integer,integer,uuid,bigint,jsonb,jsonb,jsonb,jsonb,jsonb,text
) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.dnd_get_memory_shadow_history_v1(text,text,integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.dnd_record_memory_shadow_v1(
  text,text,uuid,integer,integer,uuid,bigint,jsonb,jsonb,jsonb,jsonb,jsonb,text
) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.dnd_get_memory_shadow_history_v1(text,text,integer)
  TO anon, authenticated;

REVOKE ALL ON FUNCTION gm_private.record_memory_shadow_v1(
  text,text,uuid,integer,integer,uuid,bigint,jsonb,jsonb,jsonb,jsonb,jsonb,text
) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION gm_private.get_memory_shadow_history_v1(text,text,integer)
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION gm_private.guard_memory_shadow_run_update_v1() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION gm_private.guard_memory_evidence_append_only_v1() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION gm_private.mark_memory_shadow_applied_v1() FROM PUBLIC, anon, authenticated;

COMMENT ON TABLE public.dnd_memory_shadow_runs IS
  'GM Masası A16.34.7: V4 bellek birleştirme sonucu için salt-okunur gölge denetim kayıtları.';
COMMENT ON TABLE public.dnd_memory_evidence_events IS
  'GM Masası A16.34.7: hafıza farklarını kaynak kimlikleri ve doğrulama sınıflarıyla bağlayan eklemeli olay günlüğü.';