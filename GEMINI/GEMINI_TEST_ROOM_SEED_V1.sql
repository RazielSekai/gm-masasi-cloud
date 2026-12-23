-- Run ONCE in the isolated gm-masasi-gemini-test SQL Editor,
-- after both Gemini test migrations have been applied.
-- A fresh 64-hex-character GM key is generated in the database and returned
-- only in this query result. Save it locally; never commit or share it.
-- This is synthetic test data, unrelated to any live adventure.

BEGIN;

DO $seed_guard$
BEGIN
  IF EXISTS (SELECT 1 FROM public.dnd_rooms WHERE room_code='GME2E01') THEN
    RAISE EXCEPTION 'GME2E01 already exists; do not run this seed twice.';
  END IF;
END;
$seed_guard$;

WITH new_room AS (
  INSERT INTO public.dnd_rooms
    (room_code,gm_key,room_name,turn_no,world_state,gm_memory)
  VALUES (
    'GME2E01',
    replace(gen_random_uuid()::text || gen_random_uuid()::text,'-',''),
    'Gemini E2E Sentetik Test Odası',
    1,
    'Yalnızca Gemini entegrasyon testi için üretilmiş sentetik dünya.',
    jsonb_build_object(
      'version',1,
      'revision',1,
      'campaign','Sentetik Gemini entegrasyon kampanyası; gerçek macera verisi değildir.',
      'scene','Deneme geçidinde bronz bir mühür bulunmuştur.',
      'game_time_seconds',0,
      'travel_days_elapsed',0,
      'npcs',jsonb_build_array(jsonb_build_object(
        'id','npc:deneme-kervancisi',
        'name','Deneme Kervancısı',
        'status','active',
        'location','Deneme geçidi',
        'in_scene',true,
        'facts',jsonb_build_array('Bronze token canary caravan is a synthetic integration-test clue.'),
        'updated_turn',1
      )),
      'quests',jsonb_build_array(jsonb_build_object(
        'id','quest:bronze-token-canary',
        'title','Bronze token canary retrieval',
        'status','in_progress',
        'summary','Retrieve the synthetic bronze token canary.'
      )),
      'clues',jsonb_build_array(jsonb_build_object(
        'id','clue:bronze-token-canary-active',
        'title','Bronze token canary',
        'summary','A synthetic bronze token canary clue is active at the test crossing.'
      )),
      'decisions','[]'::jsonb,
      'open_threads','[]'::jsonb
    )
  )
  RETURNING id,room_code,gm_key
),
new_player AS (
  INSERT INTO public.dnd_players(room_id,display_name,role)
  SELECT id,'Gemini Test Oyuncusu','player' FROM new_room
  RETURNING id,room_id
),
npc_atlas AS (
  INSERT INTO public.dnd_atlas_entries
    (room_id,entry_key,entry_type,name,summary,details,status,quotes,updated_turn)
  SELECT r.id,'npc:deneme-kervancisi','npc','Deneme Kervancısı',
         'Yalnızca test için oluşturulmuş kervan NPC''si.',
         'Bu kayıt sentetiktir. Gerçek kampanya veya oyuncu bilgisi içermez.',
         'Deneme geçidinde; test sahnesinde hazır.',
         '[]'::jsonb,1
    FROM new_room r
  RETURNING id
),
narrative_session AS (
  INSERT INTO public.narrative_session_state
    (room_id,q_streak,tension,last_tone,last_npc_reactions,active_hooks,resolved_hooks,active_scene_npc_ids,active_scene_fact_refs,last_travel_days_elapsed)
  SELECT id,0,10,'matter_of_fact','[]'::jsonb,
         '["hook:bronze-token-canary"]'::jsonb,'[]'::jsonb,
         '["npc:deneme-kervancisi"]'::jsonb,
         '["clue:bronze-token-canary-active"]'::jsonb,0
    FROM new_room
  RETURNING room_id
),
npc_memory AS (
  INSERT INTO public.narrative_npc_memory
    (room_id,npc_id,private_agenda,known_fact_refs,unaware_fact_refs)
  SELECT id,'npc:deneme-kervancisi',
         'Bu yalnızca test verisidir; kervancı bronz mühür hakkındaki ipucunun farkındadır.',
         '["clue:bronze-token-canary-active"]'::jsonb,
         '[]'::jsonb
    FROM new_room
  RETURNING room_id
),
relationship AS (
  INSERT INTO public.narrative_relationships
    (room_id,npc_id,player_id,trust,romance,jealousy)
  SELECT r.id,'npc:deneme-kervancisi',p.id,5,0,0
    FROM new_room r CROSS JOIN new_player p
  RETURNING room_id
),
memory_archive AS (
  INSERT INTO public.dnd_gm_memory_archive
    (room_id,collection,record_key,record,source_revision,source_turn,record_fingerprint)
  SELECT id,'clues','clue:bronze-token-canary-archived',
         '{"title":"Bronze token canary archived clue","summary":"bronze token canary caravan historical evidence","details":"Synthetic record for isolated integration testing."}'::jsonb,
         1,1,md5('gemini-e2e-bronze-token-canary-archive')
    FROM new_room
  RETURNING archive_id
),
story_archive AS (
  INSERT INTO public.dnd_campaign_journal
    (room_id,event_key,chapter_key,chapter_title,event_type,title,summary,details,turn_no,source_message_id,full_text)
  SELECT id,'gemini-e2e-bronze-token-story','gemini-e2e-test','Gemini E2E Synthetic Chapter',
         'discovery','Bronze token canary caravan',
         'Synthetic archive note about the bronze token canary caravan.',
         'This entry exists only in the isolated Gemini test project.',
         1,'gemini-e2e-synthetic-message-1',
         'Synthetic test archive: the bronze token canary caravan passed the Deneme geçidi.'
    FROM new_room
  RETURNING id
)
SELECT room_code,gm_key
  FROM new_room;

COMMIT;
