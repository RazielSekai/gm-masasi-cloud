-- Isolated PostgreSQL fixture for S-02. This is deliberately not a production-schema copy.
do $$ begin
  if not exists(select 1 from pg_roles where rolname='anon') then create role anon; end if;
  if not exists(select 1 from pg_roles where rolname='authenticated') then create role authenticated; end if;
end $$;
create schema if not exists auth;
create schema if not exists gm_private;
do $$ begin
  if to_regclass('auth.users') is null then
    execute 'create table auth.users(id uuid primary key)';
  end if;
  if to_regprocedure('auth.uid()') is null then
    execute $fn$create function auth.uid() returns uuid language sql stable as
      'select nullif(current_setting(''request.jwt.claim.sub'',true),'''')::uuid'$fn$;
  end if;
end $$;
create table public.dnd_rooms(
  id uuid primary key default gen_random_uuid(), room_code text unique not null,
  invite_key text not null, gm_key text not null, room_name text,
  turn_no integer not null default 0, world_state text,
  gm_memory jsonb not null default '{}'::jsonb
);
create table public.dnd_players(
  id uuid primary key default gen_random_uuid(), room_id uuid references public.dnd_rooms,
  display_name text, role text, character jsonb, created_at timestamptz not null default now()
);
create table public.dnd_messages(
  id bigint generated always as identity primary key,
  room_id uuid references public.dnd_rooms,
  player_id uuid references public.dnd_players,
  turn_no integer, kind text, content text, created_at timestamptz not null default now()
);
create table public.dnd_atlas_entries(
  id uuid primary key default gen_random_uuid(), room_id uuid references public.dnd_rooms,
  entry_key text, entry_type text, name text, summary text, details text,
  status text, quotes jsonb default '[]'::jsonb, updated_turn integer,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create table public.dnd_campaign_journal(
  id uuid primary key default gen_random_uuid(), room_id uuid references public.dnd_rooms,
  event_key text, chapter_key text, chapter_title text, event_type text,
  title text, summary text, details text, source_message_id text,
  full_text text, turn_no integer default 0,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create function public.dnd_create_room(p_room_name text,p_player_name text)
returns jsonb language plpgsql as $$
declare r uuid; m uuid; code text:=substr(gen_random_uuid()::text,1,6);
begin
  insert into public.dnd_rooms(room_code,invite_key,gm_key,room_name,world_state)
    values(upper(code),gen_random_uuid()::text,gen_random_uuid()::text,p_room_name,'private raw world state')
    returning id into r;
  insert into public.dnd_players(room_id,display_name,role) values(r,p_player_name,'player') returning id into m;
  return (select jsonb_build_object('room_id',r,'member_id',m,'room_code',room_code,
    'invite_key',invite_key,'gm_key',gm_key) from public.dnd_rooms where id=r);
end $$;
create function public.dnd_join_room(p_room_code text,p_invite_key text,p_display_name text)
returns jsonb language plpgsql as $$
declare r uuid; m uuid;
begin
  select id into r from public.dnd_rooms where room_code=upper(trim(p_room_code)) and invite_key=p_invite_key;
  if r is null then raise exception 'Oda'; end if;
  insert into public.dnd_players(room_id,display_name,role) values(r,p_display_name,'player') returning id into m;
  return jsonb_build_object('room_id',r,'member_id',m);
end $$;
create function public.dnd_save_character_v4(p_room_code text,p_invite_key text,p_member_id uuid,p_character jsonb)
returns boolean language plpgsql as $$
begin
  update public.dnd_players p set character=p_character from public.dnd_rooms r
    where p.id=p_member_id and p.room_id=r.id and r.room_code=upper(trim(p_room_code))
      and r.invite_key=p_invite_key;
  if not found then raise exception 'Oda'; end if;
  return true;
end $$;
create function public.dnd_submit_chat(p_room_code text,p_invite_key text,p_member_id uuid,p_content text)
returns jsonb language plpgsql as $$
declare r public.dnd_rooms;
begin
  select * into r from public.dnd_rooms where room_code=upper(trim(p_room_code)) and invite_key=p_invite_key;
  if r.id is null or not exists(select 1 from public.dnd_players where id=p_member_id and room_id=r.id)
    then raise exception 'Oda'; end if;
  insert into public.dnd_messages(room_id,player_id,turn_no,kind,content)
    values(r.id,p_member_id,r.turn_no,'chat',p_content);
  return '{"ok":true}'::jsonb;
end $$;
create function public.dnd_submit_action(p_room_code text,p_invite_key text,p_member_id uuid,p_content text)
returns jsonb language sql as $$
  select public.dnd_submit_chat(p_room_code,p_invite_key,p_member_id,p_content)
$$;
create function public.dnd_get_player_snapshot_v1(p_room_code text,p_invite_key text)
returns jsonb language plpgsql as $$
declare r public.dnd_rooms;
begin
  select * into r from public.dnd_rooms where room_code=upper(trim(p_room_code)) and invite_key=p_invite_key;
  if r.id is null then raise exception 'Oda'; end if;
  return jsonb_build_object(
    'room',jsonb_build_object('id',r.id,'room_code',r.room_code,'room_name',r.room_name,
      'turn_no',r.turn_no,'world_state',r.world_state,'public_state',coalesce(r.gm_memory->'public_state','{}'::jsonb)),
    'players',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'display_name',p.display_name,
      'role',p.role,'character',p.character,'created_at',p.created_at) order by p.created_at)
      from public.dnd_players p where p.room_id=r.id),'[]'::jsonb),
    'messages',coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'turn_no',m.turn_no,
      'player_id',m.player_id,'kind',m.kind,'content',m.content,'created_at',m.created_at) order by m.id)
      from public.dnd_messages m where m.room_id=r.id),'[]'::jsonb),
    'atlas',coalesce((select jsonb_agg(jsonb_build_object('entry_key',a.entry_key,'entry_type',a.entry_type,
      'name',a.name,'summary',a.summary,'details',a.details,'status',a.status,'quotes',a.quotes,
      'updated_turn',a.updated_turn) order by a.updated_at desc,a.name)
      from public.dnd_atlas_entries a where a.room_id=r.id),'[]'::jsonb),
    'journal',coalesce((select jsonb_agg(jsonb_build_object('event_key',j.event_key,'chapter_key',j.chapter_key,
      'chapter_title',j.chapter_title,'event_type',j.event_type,'title',j.title,'summary',j.summary,
      'details',j.details,'source_message_id',j.source_message_id,'turn_no',j.turn_no,
      'created_at',j.created_at,'updated_at',j.updated_at) order by j.turn_no desc,j.updated_at desc)
      from public.dnd_campaign_journal j where j.room_id=r.id and j.source_message_id is null),'[]'::jsonb)
  );
end $$;
create table public.dnd_character_libraries(owner_key_hash text primary key,characters jsonb,updated_at timestamptz);
create function public.dnd_get_character_library(p_library_key text) returns jsonb language sql as $$select '[]'::jsonb$$;
create function public.dnd_save_character_library(p_library_key text,p_characters jsonb) returns jsonb language sql as $$select p_characters$$;
create function public.dnd_update_quick_stats(p_room_code text,p_invite_key text,p_member_id uuid,p_hp integer,p_xp integer)
returns jsonb language sql as $$select '{}'::jsonb$$;
create function public.dnd_get_journal_archive(p_room_code text,p_invite_key text,p_source_message_id text)
returns jsonb language plpgsql as $$
declare out_json jsonb;
begin
  select jsonb_build_object('source_message_id',j.source_message_id,'chapter_title',j.chapter_title,
    'title',j.title,'full_text',j.full_text)
    into out_json
    from public.dnd_campaign_journal j
    join public.dnd_rooms r on r.id=j.room_id
    join public.dnd_messages m on m.room_id=j.room_id and m.id::text=j.source_message_id
      and m.kind='gm' and m.content=j.full_text
   where r.room_code=upper(trim(p_room_code)) and r.invite_key=trim(p_invite_key)
     and j.source_message_id=trim(p_source_message_id) and j.full_text<>'';
  if out_json is null then raise exception 'Arşiv bulunamadı'; end if;
  return out_json;
end $$;
create function public.dnd_record_memory_shadow_v1(text,text,uuid,integer,integer,jsonb,jsonb,jsonb,jsonb,jsonb,text)
returns jsonb language sql as $$select '{}'::jsonb$$;
