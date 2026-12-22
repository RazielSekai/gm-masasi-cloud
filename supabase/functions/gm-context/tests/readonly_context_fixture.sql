\set ON_ERROR_STOP on

create role anon nologin;
create role authenticated nologin;

create table public.dnd_rooms (
  id uuid primary key,
  room_code text not null unique,
  gm_key text not null,
  turn_no integer not null default 1,
  gm_memory jsonb not null default '{}'::jsonb
);
create table public.dnd_players (
  id uuid primary key,
  room_id uuid not null references public.dnd_rooms(id),
  display_name text not null,
  role text not null default 'player',
  created_at timestamptz not null default now()
);
create table public.dnd_atlas_entries (
  id uuid primary key,
  room_id uuid not null references public.dnd_rooms(id),
  entry_key text not null,
  entry_type text not null,
  name text not null,
  summary text not null default '',
  details text not null default '',
  status text not null default '',
  quotes jsonb not null default '[]'::jsonb,
  updated_turn integer not null default 0
);
create table public.narrative_session_state (
  room_id uuid primary key references public.dnd_rooms(id),
  q_streak integer not null default 0,
  tension integer not null default 0,
  last_tone text,
  last_npc_reactions jsonb not null default '[]'::jsonb,
  active_hooks jsonb not null default '[]'::jsonb,
  resolved_hooks jsonb not null default '[]'::jsonb,
  active_scene_npc_ids jsonb not null default '[]'::jsonb,
  active_scene_fact_refs jsonb not null default '[]'::jsonb,
  last_applied_turn_no integer,
  last_travel_days_elapsed integer not null default 0,
  updated_at timestamptz not null default now()
);
create table public.narrative_npc_memory (
  room_id uuid not null references public.dnd_rooms(id),
  npc_id text not null,
  private_agenda text not null default '',
  known_fact_refs jsonb not null default '[]'::jsonb,
  unaware_fact_refs jsonb not null default '[]'::jsonb,
  updated_at timestamptz not null default now(),
  primary key(room_id,npc_id)
);
create table public.narrative_relationships (
  room_id uuid not null references public.dnd_rooms(id),
  npc_id text not null,
  player_id uuid not null references public.dnd_players(id),
  trust integer not null default 0,
  romance integer not null default 0,
  jealousy integer not null default 0,
  updated_at timestamptz not null default now(),
  primary key(room_id,npc_id,player_id)
);

create or replace function public.dnd_npc_key_from_name_a1632(p_name text)
returns text language sql immutable set search_path=pg_catalog as $$
  select case when nullif(trim(p_name),'') is null then null
              else 'npc:' || regexp_replace(lower(trim(p_name)), '[^a-z0-9]+', '-', 'g') end
$$;

insert into public.dnd_rooms(id,room_code,gm_key,turn_no,gm_memory) values
('10000000-0000-4000-8000-000000000001','CTX001','fixture-gm-key-001',7,
 '{"revision":12,"scene":"old mill","game_time_seconds":3600,"npcs":[{"id":"npc:watcher","name":"Watcher","status":"present","location":"old mill","in_scene":true,"facts":["saw the silver token"],"updated_turn":6}]}'),
('10000000-0000-4000-8000-000000000002','CTX002','fixture-gm-key-002',3,
 '{"revision":2,"scene":"market","npcs":[{"id":"npc:elsewhere","name":"Elsewhere"}]}');

insert into public.dnd_players(id,room_id,display_name,role,created_at) values
('20000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','Player One','player','2026-12-22T00:00:00Z'),
('20000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000002','Player Two','player','2026-12-22T00:01:00Z');

insert into public.dnd_atlas_entries(id,room_id,entry_key,entry_type,name,summary,details,status,quotes,updated_turn) values
('30000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','npc:watcher','npc','Watcher','profile summary','profile details','known', '["quote"]', 5);

insert into public.narrative_session_state(room_id,q_streak,tension,last_tone,last_npc_reactions,active_hooks,resolved_hooks,active_scene_npc_ids,active_scene_fact_refs,last_travel_days_elapsed,updated_at)
values('10000000-0000-4000-8000-000000000001',2,4,'tense','[]','["hook:old-promise"]','[]','["npc:stored-before-call"]','["clue:stored-before-call"]',1,'2026-12-20T10:00:00Z');

insert into public.narrative_npc_memory(room_id,npc_id,private_agenda,known_fact_refs,unaware_fact_refs,updated_at)
values('10000000-0000-4000-8000-000000000001','npc:watcher','Wants the copper token returned.','["clue:silver-token"]','["clue:sealed-letter"]','2026-12-20T10:01:00Z');

insert into public.narrative_relationships(room_id,npc_id,player_id,trust,romance,jealousy,updated_at)
values('10000000-0000-4000-8000-000000000001','npc:watcher','20000000-0000-4000-8000-000000000001',4,2,0,'2026-12-20T10:02:00Z');

alter table public.dnd_rooms enable row level security;
alter table public.dnd_players enable row level security;
alter table public.dnd_atlas_entries enable row level security;
alter table public.narrative_session_state enable row level security;
alter table public.narrative_npc_memory enable row level security;
alter table public.narrative_relationships enable row level security;
