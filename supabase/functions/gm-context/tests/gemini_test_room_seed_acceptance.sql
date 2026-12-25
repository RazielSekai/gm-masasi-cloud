\set ON_ERROR_STOP on

BEGIN;

DO $$
DECLARE
  v_key text;
  v_memory jsonb;
  v_npc jsonb;
  v_memory_search jsonb;
  v_story_search jsonb;
BEGIN
  SELECT gm_key INTO STRICT v_key
    FROM public.dnd_rooms
   WHERE room_code='GME2E01';

  IF char_length(v_key) <> 64 THEN
    RAISE EXCEPTION 'synthetic GM key is not the expected 64-character value';
  END IF;

  IF (SELECT count(*) FROM public.dnd_players p
       JOIN public.dnd_rooms r ON r.id=p.room_id
       WHERE r.room_code='GME2E01' AND p.role='player') <> 1 THEN
    RAISE EXCEPTION 'synthetic test player is missing';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.dnd_atlas_entries a
     JOIN public.dnd_rooms r ON r.id=a.room_id
     WHERE r.room_code='GME2E01' AND a.entry_key='npc:deneme-kervancisi'
  ) THEN
    RAISE EXCEPTION 'synthetic NPC atlas record is missing';
  END IF;

  v_memory := public.dnd_get_gm_memory_v1('GME2E01',v_key);
  IF v_memory #>> '{gm_memory,scene}' IS DISTINCT FROM 'Deneme geçidinde bronz bir mühür bulunmuştur.' THEN
    RAISE EXCEPTION 'synthetic GM room did not return its scene memory';
  END IF;

  v_npc := public.dnd_get_narrative_context_read_v1('GME2E01',v_key,ARRAY['npc:deneme-kervancisi']);
  IF v_npc #>> '{npc_context,0,private_agenda}' IS DISTINCT FROM
    'Bu yalnızca test verisidir; kervancı bronz mühür hakkındaki ipucunun farkındadır.' THEN
    RAISE EXCEPTION 'synthetic NPC private context is missing';
  END IF;

  v_memory_search := public.dnd_search_gm_memory_archive_v1('GME2E01',v_key,'bronze token canary',5);
  IF jsonb_array_length(v_memory_search->'records') < 1 THEN
    RAISE EXCEPTION 'synthetic structured archive search failed';
  END IF;

  v_story_search := public.dnd_search_gm_story_archive_v1('GME2E01',v_key,'bronze token canary caravan',8);
  IF jsonb_array_length(v_story_search->'records') < 1 THEN
    RAISE EXCEPTION 'synthetic story archive search failed';
  END IF;

  RAISE NOTICE 'Gemini synthetic room seed acceptance passed';
END $$;

ROLLBACK;
