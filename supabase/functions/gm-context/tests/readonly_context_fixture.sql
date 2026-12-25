\set ON_ERROR_STOP on

-- Data-only fixture. Schema and RPCs come from the migrations.
-- Synthetic test credentials are intentionally non-production placeholders.
INSERT INTO public.dnd_rooms(id,room_code,gm_key,room_name,turn_no,world_state,gm_memory) VALUES
('10000000-0000-4000-8000-000000000001','CTX001','fixture-ctx001-key-000000000000000000000000000000000001','Read-only context fixture one',7,'Synthetic test world',
 '{"revision":12,"campaign":"Synthetic isolated integration fixture","scene":"old mill","game_time_seconds":3600,"travel_days_elapsed":1,"npcs":[{"id":"npc:watcher","name":"Watcher","status":"present","location":"old mill","in_scene":true,"facts":["saw the silver token"],"updated_turn":6}],"quests":[{"id":"quest:watcher-token","title":"Recover the silver token","status":"in_progress"}],"clues":[{"id":"clue:silver-token","title":"Silver token","summary":"A silver token was seen at the old mill."}]}'),
('10000000-0000-4000-8000-000000000002','CTX002','fixture-ctx002-key-000000000000000000000000000000000002','Read-only context fixture two',3,'Synthetic second world',
 '{"revision":2,"campaign":"Second isolated fixture","scene":"market","npcs":[{"id":"npc:elsewhere","name":"Elsewhere"}]}');

INSERT INTO public.dnd_players(id,room_id,display_name,role,created_at) VALUES
('20000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','Player One','player','2026-12-22T00:00:00Z'),
('20000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000002','Player Two','player','2026-12-22T00:01:00Z');

INSERT INTO public.dnd_atlas_entries(id,room_id,entry_key,entry_type,name,summary,details,status,quotes,updated_turn) VALUES
('30000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','npc:watcher','npc','Watcher','profile summary','profile details','known','["quote"]',5);

INSERT INTO public.narrative_session_state(room_id,q_streak,tension,last_tone,last_npc_reactions,active_hooks,resolved_hooks,active_scene_npc_ids,active_scene_fact_refs,last_travel_days_elapsed,updated_at)
VALUES('10000000-0000-4000-8000-000000000001',2,4,'tense','[]','["hook:old-promise"]','[]','["npc:stored-before-call"]','["clue:stored-before-call"]',1,'2026-12-20T10:00:00Z');

INSERT INTO public.narrative_npc_memory(room_id,npc_id,private_agenda,known_fact_refs,unaware_fact_refs,updated_at)
VALUES('10000000-0000-4000-8000-000000000001','npc:watcher','Wants the copper token returned.','["clue:silver-token"]','["clue:sealed-letter"]','2026-12-20T10:01:00Z');

INSERT INTO public.narrative_relationships(room_id,npc_id,player_id,trust,romance,jealousy,updated_at)
VALUES('10000000-0000-4000-8000-000000000001','npc:watcher','20000000-0000-4000-8000-000000000001',4,2,0,'2026-12-20T10:02:00Z');

INSERT INTO public.dnd_gm_memory_archive(room_id,collection,record_key,record,source_revision,source_turn,record_fingerprint)
VALUES(
 '10000000-0000-4000-8000-000000000001',
 'clues',
 'clue:bronze-token-canary',
 '{"title":"Bronze token canary clue","summary":"bronze token canary caravan evidence","details":"Synthetic archived clue for isolated Gemini test."}',
 11,5,md5('synthetic-bronze-token-canary')
);

INSERT INTO public.dnd_campaign_journal(room_id,event_key,chapter_key,chapter_title,event_type,title,summary,details,turn_no,source_message_id,full_text)
VALUES(
 '10000000-0000-4000-8000-000000000001',
 'gemini-test-story-archive',
 'gemini-test-chapter',
 'Synthetic test chapter',
 'discovery',
 'Bronze token canary caravan',
 'A synthetic archive note records the bronze token canary caravan clue.',
 'Created only for the isolated Gemini integration test.',
 5,'synthetic-gemini-test-message-1',
 'Synthetic test archive: the bronze token canary caravan left a mark at the old mill.'
);

INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content)
VALUES(
 '10000000-0000-4000-8000-000000000001',
 5,
 '20000000-0000-4000-8000-000000000001',
 'action',
 'Synthetic test message referring to the bronze token canary caravan.'
);
