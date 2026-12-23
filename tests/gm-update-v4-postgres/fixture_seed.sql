-- Synthetic-only fixture for the isolated PostgreSQL 17 V3/V4 acceptance workflow.
-- Contains no production or player data.
BEGIN;

INSERT INTO public.dnd_rooms
  (id,room_code,invite_key,gm_key,room_name,turn_no,world_state,gm_memory)
VALUES
  ('10000000-0000-4000-8000-000000000001',
   'GME2E01',
   'fixture-invite-key-not-a-secret',
   'fixture-gm-key-not-a-secret',
   'Synthetic V4 Acceptance Room',
   1,
   'Synthetic world state before V4 acceptance.',
   '{
     "version":1,
     "revision":0,
     "campaign":"Synthetic campaign summary before V4 acceptance.",
     "scene":"Synthetic test scene.",
     "game_time_seconds":0,
     "travel_days_elapsed":0,
     "npcs":[],
     "quests":[],
     "clues":[],
     "decisions":[],
     "open_threads":[],
     "character_facts":[]
   }'::jsonb);

INSERT INTO public.dnd_players(id,room_id,display_name,role,character)
VALUES
  ('20000000-0000-4000-8000-000000000001',
   '10000000-0000-4000-8000-000000000001',
   'V4 Fixture Player One',
   'player',
   '{
     "class":"Fighter","race":"Human","level":1,"xp":0,
     "hitDie":10,"maxHp":10,"hp":10,"tempHp":0,
     "baseAbilityScores":{"str":10,"dex":10,"con":10,"int":10,"wis":10,"cha":10},
     "abilityScores":{"str":10,"dex":10,"con":10,"int":10,"wis":10,"cha":10},
     "racialBonuses":{"str":0,"dex":0,"con":0,"int":0,"wis":0,"cha":0},
     "asiBonuses":{"str":0,"dex":0,"con":0,"int":0,"wis":0,"cha":0},
     "classFeatureBonuses":{"str":0,"dex":0,"con":0,"int":0,"wis":0,"cha":0},
     "inventoryState":{
       "version":1,
       "currency":{"cp":0,"sp":0,"ep":0,"gp":5,"pp":0},
       "items":[],
       "appliedOps":[]
     },
     "inventory":"",
     "conditions":[]
   }'::jsonb),
  ('20000000-0000-4000-8000-000000000002',
   '10000000-0000-4000-8000-000000000001',
   'V4 Fixture Player Two',
   'player',
   '{
     "class":"Fighter","race":"Human","level":1,"xp":0,
     "hitDie":10,"maxHp":10,"hp":10,"tempHp":0,
     "baseAbilityScores":{"str":10,"dex":10,"con":10,"int":10,"wis":10,"cha":10},
     "abilityScores":{"str":10,"dex":10,"con":10,"int":10,"wis":10,"cha":10},
     "racialBonuses":{"str":0,"dex":0,"con":0,"int":0,"wis":0,"cha":0},
     "asiBonuses":{"str":0,"dex":0,"con":0,"int":0,"wis":0,"cha":0},
     "classFeatureBonuses":{"str":0,"dex":0,"con":0,"int":0,"wis":0,"cha":0},
     "inventoryState":{
       "version":1,
       "currency":{"cp":0,"sp":0,"ep":0,"gp":0,"pp":0},
       "items":[],
       "appliedOps":[]
     },
     "inventory":"",
     "conditions":[]
   }'::jsonb);

COMMIT;
