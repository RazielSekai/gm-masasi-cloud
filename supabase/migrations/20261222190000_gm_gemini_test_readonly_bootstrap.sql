-- GM Masasi Gemini E2E read-only bootstrap (TEST PROJECT ONLY).
-- This is a deliberately narrow schema for validating the read-only Gemini
-- context gateway against a brand-new isolated Supabase project.
-- It is NOT the full GM Masasi production schema and must never be applied
-- to the live project. It intentionally creates no V4/mechanics write RPCs.
--
-- Required order:
--   1) this bootstrap
--   2) 20261222200000_gm_context_readonly_v1.sql
--
-- Authenticated callers can execute only GM-key-gated STABLE read RPCs.
-- Direct table access is revoked and RLS is enabled.

BEGIN;

DO $fresh_database_guard$
BEGIN
  IF to_regclass('public.dnd_rooms') IS NOT NULL
     OR to_regclass('public.dnd_players') IS NOT NULL
     OR to_regclass('public.dnd_atlas_entries') IS NOT NULL
     OR to_regclass('public.narrative_session_state') IS NOT NULL THEN
    RAISE EXCEPTION 'Gemini test bootstrap expects a fresh isolated database; an application schema already exists.';
  END IF;
END;
$fresh_database_guard$;

CREATE TABLE public.dnd_rooms (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_code text NOT NULL UNIQUE CHECK (room_code ~ '^[A-Z0-9][A-Z0-9_-]{2,31}$'),
  gm_key text NOT NULL CHECK (char_length(gm_key) BETWEEN 32 AND 512),
  room_name text NOT NULL DEFAULT 'Gemini read-only test room',
  turn_no integer NOT NULL DEFAULT 1 CHECK (turn_no >= 0),
  world_state text NOT NULL DEFAULT '',
  gm_memory jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(gm_memory) = 'object'),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.dnd_players (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  display_name text NOT NULL,
  role text NOT NULL DEFAULT 'player' CHECK (role IN ('gm','player')),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX dnd_players_room_created_idx ON public.dnd_players(room_id,created_at);

CREATE TABLE public.dnd_messages (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  turn_no integer NOT NULL,
  player_id uuid REFERENCES public.dnd_players(id) ON DELETE SET NULL,
  kind text NOT NULL CHECK (kind IN ('action','gm','roll','chat')),
  content text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX dnd_messages_room_id_idx ON public.dnd_messages(room_id,id DESC);

CREATE TABLE public.dnd_atlas_entries (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  entry_key text NOT NULL CHECK (entry_key ~ '^(npc|place):[a-z0-9]+(-[a-z0-9]+)*$'),
  entry_type text NOT NULL CHECK (entry_type IN ('npc','place')),
  name text NOT NULL CHECK (char_length(name) BETWEEN 1 AND 80),
  summary text NOT NULL DEFAULT '' CHECK (char_length(summary) <= 280),
  details text NOT NULL DEFAULT '' CHECK (char_length(details) <= 1200),
  status text NOT NULL DEFAULT '' CHECK (char_length(status) <= 100),
  quotes jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(quotes)='array'),
  updated_turn integer NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(room_id,entry_key)
);
CREATE INDEX dnd_atlas_entries_room_updated_idx ON public.dnd_atlas_entries(room_id,updated_at DESC);

CREATE TABLE public.dnd_campaign_journal (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  event_key text NOT NULL,
  chapter_key text NOT NULL,
  chapter_title text NOT NULL,
  event_type text NOT NULL CHECK (event_type IN ('battle','conversation','discovery','decision','development','other')),
  title text NOT NULL,
  summary text NOT NULL,
  details text NOT NULL DEFAULT '',
  turn_no integer NOT NULL DEFAULT 0,
  source_message_id text,
  full_text text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(room_id,event_key)
);
CREATE UNIQUE INDEX dnd_campaign_journal_source_message_uidx
  ON public.dnd_campaign_journal(room_id,source_message_id)
  WHERE source_message_id IS NOT NULL;
CREATE INDEX dnd_campaign_journal_room_turn_idx
  ON public.dnd_campaign_journal(room_id,turn_no DESC,updated_at DESC);
CREATE INDEX dnd_campaign_journal_fulltext_gin_gemini_test
  ON public.dnd_campaign_journal
  USING gin(to_tsvector('simple',coalesce(title,'')||' '||coalesce(summary,'')||' '||coalesce(details,'')||' '||coalesce(full_text,'')));

CREATE TABLE public.narrative_session_state (
  room_id uuid PRIMARY KEY REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  q_streak integer NOT NULL DEFAULT 0 CHECK (q_streak BETWEEN 0 AND 1000),
  tension integer NOT NULL DEFAULT 0 CHECK (tension BETWEEN 0 AND 100),
  last_tone text CHECK (last_tone IS NULL OR last_tone IN ('cheerful','playful_flirt','tense','dramatic','melancholic','matter_of_fact')),
  last_npc_reactions jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(last_npc_reactions)='array'),
  active_hooks jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(active_hooks)='array'),
  resolved_hooks jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(resolved_hooks)='array'),
  active_scene_npc_ids jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(active_scene_npc_ids)='array'),
  active_scene_fact_refs jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(active_scene_fact_refs)='array'),
  last_applied_turn_no integer,
  last_travel_days_elapsed integer NOT NULL DEFAULT 0 CHECK (last_travel_days_elapsed >= 0),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.narrative_relationships (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  npc_id text NOT NULL CHECK (npc_id ~ '^npc:[a-z0-9]+(-[a-z0-9]+)*$'),
  player_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  trust integer NOT NULL DEFAULT 0 CHECK (trust BETWEEN -100 AND 100),
  romance integer NOT NULL DEFAULT 0 CHECK (romance BETWEEN -50 AND 100),
  jealousy integer NOT NULL DEFAULT 0 CHECK (jealousy BETWEEN 0 AND 100),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(room_id,npc_id,player_id)
);
CREATE INDEX narrative_relationships_room_player_idx ON public.narrative_relationships(room_id,player_id);
CREATE INDEX narrative_relationships_room_npc_idx ON public.narrative_relationships(room_id,npc_id);

CREATE TABLE public.narrative_npc_memory (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  npc_id text NOT NULL CHECK (npc_id ~ '^npc:[a-z0-9]+(-[a-z0-9]+)*$'),
  private_agenda text NOT NULL DEFAULT '' CHECK (char_length(private_agenda) <= 4000),
  known_fact_refs jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(known_fact_refs)='array'),
  unaware_fact_refs jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(unaware_fact_refs)='array'),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(room_id,npc_id)
);
CREATE INDEX narrative_npc_memory_room_updated_idx ON public.narrative_npc_memory(room_id,updated_at DESC);

CREATE TABLE public.dnd_gm_memory_archive (
  archive_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  collection text NOT NULL CHECK (collection IN ('campaign','scene','npcs','quests','clues','decisions','open_threads')),
  record_key text NOT NULL,
  record jsonb NOT NULL,
  source_revision integer NOT NULL DEFAULT 0,
  source_turn integer NOT NULL DEFAULT 0,
  archived_at timestamptz NOT NULL DEFAULT now(),
  record_fingerprint text NOT NULL,
  UNIQUE(room_id,collection,record_key,record_fingerprint)
);
CREATE INDEX dnd_gm_memory_archive_room_collection_time_idx
  ON public.dnd_gm_memory_archive(room_id,collection,archived_at DESC);
CREATE INDEX dnd_gm_memory_archive_search_idx
  ON public.dnd_gm_memory_archive USING gin(to_tsvector('simple',record::text));

-- Match the key format used by the A16.32 NPC identity helper.
CREATE OR REPLACE FUNCTION public.dnd_npc_key_from_name_a1632(p_name text)
RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path TO pg_catalog
AS $function$
  SELECT 'npc:' || coalesce(nullif(left(trim(both '-' from regexp_replace(
    lower(translate(coalesce(p_name,''),'ÇĞİÖŞÜçğıöşü','CGIOSUcgiosu')),'[^a-z0-9]+','-','g')),70),''),'kayit');
$function$;
REVOKE ALL ON FUNCTION public.dnd_npc_key_from_name_a1632(text) FROM PUBLIC,anon,authenticated;

-- Test-only equivalent of the existing A16.35 GM read contract.
-- It is STABLE and has no INSERT/UPDATE/DELETE path.
CREATE OR REPLACE FUNCTION public.dnd_get_gm_memory_v1(
  p_room_code text,
  p_gm_key text
) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path TO pg_catalog, public
AS $function$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_revision integer := 0;
BEGIN
  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code = upper(trim(p_room_code))
     AND gm_key = trim(p_gm_key);
  IF v_room.id IS NULL THEN
    RAISE EXCEPTION 'GM_MEMORY_AUTH_REQUIRED: room or GM key was not verified.';
  END IF;

  IF coalesce(v_room.gm_memory->>'revision','') ~ '^[0-9]+$' THEN
    v_revision := (v_room.gm_memory->>'revision')::integer;
  END IF;

  RETURN jsonb_build_object(
    'room_id',v_room.id,
    'room_code',v_room.room_code,
    'turn_no',v_room.turn_no,
    'memory_revision',v_revision,
    'world_state',v_room.world_state,
    'gm_memory',coalesce(v_room.gm_memory,'{}'::jsonb)
  );
END;
$function$;
ALTER FUNCTION public.dnd_get_gm_memory_v1(text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.dnd_get_gm_memory_v1(text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.dnd_get_gm_memory_v1(text,text) TO authenticated;

-- Read-only structured memory search. Historical rows are labeled archive;
-- active records are returned from the room's current gm_memory.
CREATE OR REPLACE FUNCTION public.dnd_search_gm_memory_archive_v1(
  p_room_code text,
  p_gm_key text,
  p_query text,
  p_limit integer DEFAULT 4
) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path TO pg_catalog, public
AS $function$
DECLARE
  v_room_id uuid;
  v_memory jsonb;
  v_turn integer;
  v_revision integer;
  v_terms text[];
  v_query text;
  v_records jsonb;
BEGIN
  SELECT id,gm_memory,turn_no INTO v_room_id,v_memory,v_turn
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_room_code)) AND gm_key=trim(p_gm_key);
  IF v_room_id IS NULL THEN
    RAISE EXCEPTION 'GM_MEMORY_AUTH_REQUIRED: room or GM key was not verified.';
  END IF;
  v_revision := CASE WHEN coalesce(v_memory->>'revision','') ~ '^[0-9]+$'
                     THEN (v_memory->>'revision')::integer ELSE 0 END;

  SELECT array_agg(term ORDER BY first_pos) INTO v_terms
    FROM (
      SELECT term,min(ord) AS first_pos
        FROM regexp_split_to_table(lower(coalesce(p_query,'')),'[^[:alnum:]_]+') WITH ORDINALITY AS split(term,ord)
       WHERE length(term)>=3
       GROUP BY term
       ORDER BY min(ord)
       LIMIT 12
    ) q;
  IF coalesce(array_length(v_terms,1),0)=0 THEN
    RETURN jsonb_build_object('records','[]'::jsonb,'count',0);
  END IF;
  SELECT string_agg(term||':*',' | ') INTO v_query FROM unnest(v_terms) AS terms(term);

  WITH active_records AS (
    SELECT c.collection,
      coalesce(nullif(e.value->>'id',''),nullif(e.value->>'key',''),nullif(e.value->>'quest_id',''),
        nullif(e.value->>'slug',''),nullif(e.value->>'title',''),nullif(e.value->>'name',''),
        'record:'||md5(e.value::text)) AS record_key,
      e.value AS record,v_revision AS source_revision,coalesce(v_turn,0) AS source_turn,
      statement_timestamp() AS recorded_at,'active'::text AS source
      FROM (VALUES ('npcs'),('quests'),('clues'),('decisions'),('open_threads')) AS c(collection)
      CROSS JOIN LATERAL jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_memory->c.collection)='array' THEN v_memory->c.collection ELSE '[]'::jsonb END
      ) AS e(value)
  ), matches AS (
    SELECT a.collection,a.record_key,a.record,a.source_revision,a.source_turn,a.archived_at AS recorded_at,
      'archive'::text AS source,
      ts_rank(to_tsvector('simple',a.record::text),to_tsquery('simple',v_query)) AS score
      FROM public.dnd_gm_memory_archive a
     WHERE a.room_id=v_room_id AND to_tsvector('simple',a.record::text) @@ to_tsquery('simple',v_query)
    UNION ALL
    SELECT a.collection,a.record_key,a.record,a.source_revision,a.source_turn,a.recorded_at,
      a.source,ts_rank(to_tsvector('simple',a.record::text),to_tsquery('simple',v_query)) AS score
      FROM active_records a
     WHERE to_tsvector('simple',a.record::text) @@ to_tsquery('simple',v_query)
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'collection',ranked.collection,'record_key',ranked.record_key,'record',ranked.record,
    'source_revision',ranked.source_revision,'source_turn',ranked.source_turn,
    'source',ranked.source,'archived_at',ranked.recorded_at,'score',ranked.score
  ) ORDER BY ranked.score DESC,(ranked.source='active') DESC,ranked.recorded_at DESC),'[]'::jsonb)
    INTO v_records
    FROM (
      SELECT * FROM matches
       ORDER BY score DESC,(source='active') DESC,recorded_at DESC
       LIMIT greatest(1,least(coalesce(p_limit,4),5))
    ) ranked;
  RETURN jsonb_build_object('records',v_records,'count',jsonb_array_length(v_records));
END;
$function$;
ALTER FUNCTION public.dnd_search_gm_memory_archive_v1(text,text,text,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.dnd_search_gm_memory_archive_v1(text,text,text,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.dnd_search_gm_memory_archive_v1(text,text,text,integer) TO authenticated;

-- Read-only story retrieval from the journal and archived player/GM messages.
CREATE OR REPLACE FUNCTION public.dnd_search_gm_story_archive_v1(
  p_room_code text,
  p_gm_key text,
  p_query text,
  p_limit integer DEFAULT 6
) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path TO pg_catalog, public
AS $function$
DECLARE
  v_room_id uuid;
  v_terms text[];
  v_query_text text;
  v_tsquery tsquery;
  v_records jsonb;
BEGIN
  SELECT id INTO v_room_id
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_room_code)) AND gm_key=trim(p_gm_key);
  IF v_room_id IS NULL THEN
    RAISE EXCEPTION 'GM_STORY_AUTH_REQUIRED: room or GM key was not verified.';
  END IF;

  SELECT array_agg(term ORDER BY first_pos) INTO v_terms
    FROM (
      SELECT term,min(ord) AS first_pos
        FROM regexp_split_to_table(lower(coalesce(p_query,'')),'[^[:alnum:]_]+') WITH ORDINALITY AS split(term,ord)
       WHERE length(term)>=3
         AND term NOT IN ('bir','ile','ama','icin','olan','olarak','sonra','once','cok','daha','kadar','gibi','sey','simdi','ben','sen','siz','biz','the','and','with','from','that')
       GROUP BY term
       ORDER BY min(ord)
       LIMIT 12
    ) q;
  IF coalesce(array_length(v_terms,1),0)=0 THEN
    RETURN jsonb_build_object('records','[]'::jsonb,'count',0);
  END IF;
  SELECT string_agg(term||':*',' | ') INTO v_query_text FROM unnest(v_terms) AS terms(term);
  v_tsquery := to_tsquery('simple',v_query_text);

  WITH journal_matches AS (
    SELECT
      'journal'::text AS source_type,
      j.event_key AS record_key,
      j.turn_no AS source_turn,
      j.created_at AS occurred_at,
      jsonb_build_object(
        'title',j.title,'chapter_title',j.chapter_title,'event_type',j.event_type,
        'summary',j.summary,'source_message_id',j.source_message_id
      ) AS record,
      ts_headline('simple',coalesce(j.title,'')||' '||coalesce(j.summary,'')||' '||coalesce(j.details,'')||' '||coalesce(j.full_text,''),v_tsquery,
        'StartSel=〔,StopSel=〕,MaxWords=48,MinWords=16,MaxFragments=2,FragmentDelimiter= … ') AS snippet,
      ts_rank_cd(to_tsvector('simple',coalesce(j.title,'')||' '||coalesce(j.summary,'')||' '||coalesce(j.details,'')||' '||coalesce(j.full_text,'')),v_tsquery) AS score
      FROM public.dnd_campaign_journal j
     WHERE j.room_id=v_room_id
       AND to_tsvector('simple',coalesce(j.title,'')||' '||coalesce(j.summary,'')||' '||coalesce(j.details,'')||' '||coalesce(j.full_text,'')) @@ v_tsquery
  ), message_matches AS (
    SELECT
      'message'::text AS source_type,
      m.id::text AS record_key,
      m.turn_no AS source_turn,
      m.created_at AS occurred_at,
      jsonb_build_object(
        'kind',m.kind,'player_id',m.player_id,'player_name',p.display_name,
        'summary',CASE m.kind WHEN 'gm' THEN 'GM narration archive' WHEN 'action' THEN 'Player action' WHEN 'roll' THEN 'Dice record' WHEN 'chat' THEN 'Chat message' ELSE 'Past message' END
      ) AS record,
      ts_headline('simple',m.content,v_tsquery,
        'StartSel=〔,StopSel=〕,MaxWords=42,MinWords=14,MaxFragments=2,FragmentDelimiter= … ') AS snippet,
      ts_rank_cd(to_tsvector('simple',m.content),v_tsquery) AS score
      FROM public.dnd_messages m
      LEFT JOIN public.dnd_players p ON p.id=m.player_id AND p.room_id=m.room_id
     WHERE m.room_id=v_room_id
       AND m.content<>''
       AND m.kind IN ('action','chat','roll','gm')
       AND (m.kind<>'gm' OR NOT EXISTS (
         SELECT 1 FROM public.dnd_campaign_journal j
          WHERE j.room_id=m.room_id AND j.source_message_id=m.id::text AND coalesce(j.full_text,'')<>''
       ))
       AND to_tsvector('simple',m.content) @@ v_tsquery
  ), combined AS (
    SELECT * FROM journal_matches
    UNION ALL
    SELECT * FROM message_matches
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'source_type',ranked.source_type,'record_key',ranked.record_key,
    'source_turn',ranked.source_turn,'occurred_at',ranked.occurred_at,
    'record',ranked.record,'snippet',ranked.snippet,'score',ranked.score
  ) ORDER BY ranked.score DESC,ranked.source_turn DESC,ranked.occurred_at DESC),'[]'::jsonb)
    INTO v_records
    FROM (
      SELECT * FROM combined
       ORDER BY score DESC,source_turn DESC,occurred_at DESC
       LIMIT greatest(1,least(coalesce(p_limit,6),8))
    ) ranked;
  RETURN jsonb_build_object('records',v_records,'count',jsonb_array_length(v_records));
END;
$function$;
ALTER FUNCTION public.dnd_search_gm_story_archive_v1(text,text,text,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.dnd_search_gm_story_archive_v1(text,text,text,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.dnd_search_gm_story_archive_v1(text,text,text,integer) TO authenticated;

-- Context source tables are invisible to direct anon/authenticated SELECT.
ALTER TABLE public.dnd_rooms ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.dnd_players ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.dnd_messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.dnd_atlas_entries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.dnd_campaign_journal ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.narrative_session_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.narrative_relationships ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.narrative_npc_memory ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.dnd_gm_memory_archive ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.dnd_rooms,public.dnd_players,public.dnd_messages,
  public.dnd_atlas_entries,public.dnd_campaign_journal,public.narrative_session_state,
  public.narrative_relationships,public.narrative_npc_memory,public.dnd_gm_memory_archive
  FROM PUBLIC,anon,authenticated;

COMMIT;
