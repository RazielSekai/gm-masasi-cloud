-- Isolated A16.35.0 fixture. Ephemeral CI database only; never production.
CREATE TABLE public.dnd_rooms (
  id uuid PRIMARY KEY, room_code text UNIQUE NOT NULL, gm_key text NOT NULL,
  turn_no integer NOT NULL DEFAULT 0, gm_memory jsonb NOT NULL DEFAULT '{}'::jsonb
);
CREATE TABLE public.dnd_atlas_entries (
  room_id uuid NOT NULL, entry_type text NOT NULL, entry_key text NOT NULL,
  name text, summary text, details text, status text, quotes jsonb,
  PRIMARY KEY(room_id,entry_type,entry_key)
);
CREATE TABLE public.narrative_session_state (
  room_id uuid PRIMARY KEY,
  active_scene_npc_ids jsonb NOT NULL DEFAULT '[]'::jsonb,
  active_scene_fact_refs jsonb NOT NULL DEFAULT '[]'::jsonb,
  updated_at timestamptz NOT NULL DEFAULT now(),
  q_streak integer NOT NULL DEFAULT 0,
  tension integer NOT NULL DEFAULT 0,
  last_tone text,
  last_npc_reactions jsonb NOT NULL DEFAULT '[]'::jsonb,
  last_travel_days_elapsed integer,
  active_hooks jsonb NOT NULL DEFAULT '[]'::jsonb,
  resolved_hooks jsonb NOT NULL DEFAULT '[]'::jsonb
);
CREATE TABLE public.narrative_npc_memory (
  room_id uuid NOT NULL, npc_id text NOT NULL,
  private_agenda text NOT NULL DEFAULT '',
  known_fact_refs jsonb NOT NULL DEFAULT '[]'::jsonb,
  unaware_fact_refs jsonb NOT NULL DEFAULT '[]'::jsonb,
  PRIMARY KEY(room_id,npc_id)
);
CREATE TABLE public.dnd_players (
  id uuid PRIMARY KEY, room_id uuid NOT NULL, role text NOT NULL,
  display_name text NOT NULL, created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE public.narrative_relationships (
  room_id uuid NOT NULL, npc_id text NOT NULL, player_id uuid NOT NULL,
  trust numeric NOT NULL DEFAULT 0, romance numeric NOT NULL DEFAULT 0,
  jealousy numeric NOT NULL DEFAULT 0,
  PRIMARY KEY(room_id,npc_id,player_id)
);

CREATE OR REPLACE FUNCTION public.dnd_npc_key_from_name_a1632(p_name text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT 'npc:' || coalesce(nullif(left(trim(both '-' from regexp_replace(
    lower(translate(coalesce(p_name,''),'ÇĞİÖŞÜçğıöşü','CGIOSUcgiosu')),'[^a-z0-9]+','-','g')),70),''),'kayit');
$function$
;
CREATE OR REPLACE FUNCTION public.dnd_get_narrative_context_v1(p_room_code text, p_gm_key text, p_npc_ids text[] DEFAULT ARRAY[]::text[])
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
    'session',jsonb_build_object('q_streak',v_session.q_streak,'tension',v_session.tension,'tone',v_session.last_tone,
      'npc_reactions',v_session.last_npc_reactions,'last_travel_days_elapsed',v_session.last_travel_days_elapsed,
      'active_hooks',v_session.active_hooks,'resolved_hooks',v_session.resolved_hooks),
    'npc_context',v_npcs,
    'context_limits',jsonb_build_object('active_scene_npc_count',coalesce(array_length(p_npc_ids,1),0),
      'knowledge_scope','aktif sahne NPC + ipucu referansı + anlatıda NPC adı/ipucu adı/öğrenme fiili; görüş/işitme geometrisi değildir',
      'temporal_scope','profile kalıcı kimlik/kişilik kaynağıdır; current_state değişebilir ama eski olabilir; tarihli açık mesaj kanıtı daha eski tanışma/bilgi notuna üstün gelir')
  );
END;
$function$
;

INSERT INTO public.dnd_rooms(id,room_code,gm_key,turn_no,gm_memory)
VALUES(
 '00000000-0000-4000-8000-000000003501',
 'TST3501',
 'isolated-a1635-test-key-not-production',
 4,
 '{"version":1,"revision":0,"scene":"Gümrük binasının arka salonu. Gece nöbeti.","clues":[{"id":"clue_sealed_archive","title":"Kilitli arşiv odası"}],"npcs":[{"key":"npc:odran","id":"npc:odran","name":"Odran","status":"Gümrük binasında gece nöbetinde.","location":"Gümrük binası","in_scene":true,"updated_turn":4,"race":"İnsan","age":"46","gender":"Erkek","role":"Gümrük binası gece nöbetçisi","personality":"Ketum, yorgun, kuralcı, kolay güvenmeyen.","motivation":"Nöbetini sorunsuz tamamlamak ve başını derde sokmamak.","voice":"Kısa, doğrudan, resmî ve temkinli.","facts":["Gece nöbetinde yan kapıya iki kez vurulduğunu duydu.","Kapı aralığından çamurlu botlu birinin içeri girdiğini gördü; yüzünü seçemedi."],"quotes":["Nöbet defterine yazmadıysam, olmuş sayılmaz."]}]}'::jsonb
);
INSERT INTO public.dnd_atlas_entries(room_id,entry_type,entry_key,name,summary,details,status,quotes)
VALUES(
 '00000000-0000-4000-8000-000000003501',
 'npc','npc:odran','Odran',
 'Gümrük binasının gece nöbetçisi.',
 'İşini ciddiye alır; yorgunken daha da ketumlaşır.',
 'Nöbetçi.',
 '["Nöbet defterine yazmadıysam, olmuş sayılmaz."]'::jsonb
);
INSERT INTO public.dnd_players(id,room_id,role,display_name)
VALUES(
 '00000000-0000-4000-8000-000000003502',
 '00000000-0000-4000-8000-000000003501',
 'player','Kaan'
);
