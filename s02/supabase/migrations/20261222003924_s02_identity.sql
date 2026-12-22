-- S-02. Apply only after anonymous Auth is enabled and the client is deployed.
-- Existing S-01 objects and migrations remain unchanged.
begin;
create schema if not exists gm_s02;
revoke all on schema gm_s02 from public, anon, authenticated;

create table gm_s02.bindings (
  room_id uuid not null references public.dnd_rooms(id) on delete cascade,
  member_id uuid primary key references public.dnd_players(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  approved_sheet jsonb,
  unique(room_id,user_id)
);
create table gm_s02.claims (
  member_id uuid primary key references public.dnd_players(id) on delete cascade,
  token_hash text not null unique,
  expires_at timestamptz not null
);
create table gm_s02.permits (
  id uuid primary key default gen_random_uuid(),
  room_id uuid not null references public.dnd_rooms(id) on delete cascade,
  member_id uuid not null references public.dnd_players(id) on delete cascade,
  action_id uuid not null,
  turn_no integer not null,
  ability text not null check (ability in ('str','dex','con','int','wis','cha')),
  skill text,
  mode text not null check (mode in ('normal','advantage','disadvantage')),
  expires_at timestamptz not null
);
create table gm_s02.receipts (
  id uuid primary key default gen_random_uuid(),
  permit_id uuid not null unique references gm_s02.permits(id),
  room_id uuid not null references public.dnd_rooms(id) on delete cascade,
  member_id uuid not null references public.dnd_players(id) on delete cascade,
  action_id uuid not null,
  turn_no integer not null,
  result jsonb not null,
  expires_at timestamptz not null,
  consumed_at timestamptz,
  unique(room_id,member_id,action_id,turn_no)
);
alter table gm_s02.bindings enable row level security;
alter table gm_s02.claims enable row level security;
alter table gm_s02.permits enable row level security;
alter table gm_s02.receipts enable row level security;

create function gm_s02.uid() returns uuid language plpgsql
set search_path = pg_catalog as $$
declare u uuid := auth.uid();
begin
  if u is null then raise exception 'Oturum gerekli'; end if;
  return u;
end $$;
create function gm_s02.member(r uuid) returns uuid language plpgsql
set search_path = pg_catalog as $$
declare m uuid;
begin
  select b.member_id into m from gm_s02.bindings b
    join public.dnd_players p on p.id=b.member_id and p.room_id=b.room_id
    where b.room_id=r and b.user_id=gm_s02.uid() and p.role='player';
  if m is null then raise exception 'Üyelik doğrulanamadı'; end if;
  return m;
end $$;
create function gm_s02.room(code text) returns public.dnd_rooms language plpgsql
set search_path = pg_catalog as $$
declare r public.dnd_rooms;
begin
  select * into r from public.dnd_rooms where room_code=upper(trim(code));
  if r.id is null then raise exception 'Oda doğrulanamadı'; end if;
  return r;
end $$;
create function gm_s02.gm(code text, key text) returns uuid language plpgsql
set search_path = pg_catalog as $$
declare r public.dnd_rooms := gm_s02.room(code);
begin
  if key is null or key='' or r.gm_key is distinct from key then
    raise exception 'Oyun yöneticisi doğrulanamadı';
  end if;
  return r.id;
end $$;

create function public.s02_create_room(p_name text,p_player_name text)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare u uuid := gm_s02.uid(); j jsonb;
begin
  j:=public.dnd_create_room(p_name,p_player_name);
  insert into gm_s02.bindings(room_id,member_id,user_id)
    values((j->>'room_id')::uuid,(j->>'member_id')::uuid,u);
  return j;
end $$;
create function public.s02_join(p_code text,p_invite text,p_name text)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare u uuid := gm_s02.uid(); r public.dnd_rooms; m uuid; j jsonb;
begin
  select * into r from public.dnd_rooms
    where room_code=upper(trim(p_code)) and invite_key=trim(p_invite) for update;
  if r.id is null then raise exception 'Oda doğrulanamadı'; end if;
  select member_id into m from gm_s02.bindings where room_id=r.id and user_id=u;
  if m is not null then return jsonb_build_object('room_id',r.id,'member_id',m,'role','player'); end if;
  j:=public.dnd_join_room(p_code,p_invite,p_name);
  insert into gm_s02.bindings(room_id,member_id,user_id)
    values(r.id,(j->>'member_id')::uuid,u);
  return j;
end $$;
-- A GM must verify the claimant out of band before sharing this one-time token.
create function public.s02_issue_claim(p_code text,p_gm_key text,p_member uuid)
returns text language plpgsql security definer set search_path=pg_catalog as $$
declare r uuid := gm_s02.gm(p_code,p_gm_key);
  t text := gen_random_uuid()::text || gen_random_uuid()::text;
begin
  perform 1 from public.dnd_players where id=p_member and room_id=r and role='player' for update;
  if not found or exists(select 1 from gm_s02.bindings where member_id=p_member) then
    raise exception 'Üye taşınamaz';
  end if;
  insert into gm_s02.claims values(p_member,encode(sha256(convert_to(t,'UTF8')),'hex'),now()+interval '15 minutes')
    on conflict(member_id) do update set token_hash=excluded.token_hash,expires_at=excluded.expires_at;
  return t;
end $$;
create function public.s02_claim(p_code text,p_token text)
returns uuid language plpgsql security definer set search_path=pg_catalog as $$
declare u uuid := gm_s02.uid(); r uuid := (gm_s02.room(p_code)).id; m uuid;
begin
  delete from gm_s02.claims c using public.dnd_players p
    where c.member_id=p.id and p.room_id=r and p.role='player'
      and c.token_hash=encode(sha256(convert_to(p_token,'UTF8')),'hex')
      and c.expires_at>now() returning c.member_id into m;
  if m is null then raise exception 'Taşıma anahtarı geçersiz'; end if;
  insert into gm_s02.bindings(room_id,member_id,user_id) values(r,m,u);
  return m;
end $$;
create function public.s02_snapshot(p_code text,p_invite text)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare r public.dnd_rooms := gm_s02.room(p_code); m uuid; j jsonb;
begin
  m:=gm_s02.member(r.id);
  if r.invite_key is distinct from trim(p_invite) then raise exception 'Oda doğrulanamadı'; end if;
  j:=public.dnd_get_player_snapshot_v1(p_code,p_invite);
  return j || jsonb_build_object('member_id',m);
end $$;
create function public.s02_save(p_code text,p_invite text,p_character jsonb)
returns boolean language plpgsql security definer set search_path=pg_catalog as $$
declare r public.dnd_rooms := gm_s02.room(p_code); m uuid;
begin
  m:=gm_s02.member(r.id);
  return public.dnd_save_character_v4(p_code,p_invite,m,p_character);
end $$;
create function public.s02_chat(p_code text,p_invite text,p_content text)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare r public.dnd_rooms := gm_s02.room(p_code);
begin
  return public.dnd_submit_chat(p_code,p_invite,gm_s02.member(r.id),p_content);
end $$;
-- The GM explicitly approves the mechanics of a saved sheet. Subsequent
-- player edits cannot change this copy used by the dice service.
create function public.s02_approve_sheet(p_code text,p_gm_key text,p_member uuid,p_ranks jsonb)
returns void language plpgsql security definer set search_path=pg_catalog as $$
declare r uuid := gm_s02.gm(p_code,p_gm_key); c jsonb;
begin
  if jsonb_typeof(p_ranks) is distinct from 'object' then raise exception 'Beceri dereceleri gerekli'; end if;
  if exists(select 1 from jsonb_each(p_ranks) x where
    x.key not in ('acrobatics','animal_handling','arcana','athletics','deception','history','insight','intimidation','investigation','medicine','nature','perception','performance','persuasion','religion','sleight_of_hand','stealth','survival')
    or x.value not in ('0'::jsonb,'1'::jsonb,'2'::jsonb)) then raise exception 'Beceri derecesi geçersiz'; end if;
  select character into c from public.dnd_players where id=p_member and room_id=r and role='player' for update;
  if c is null or jsonb_typeof(c) <> 'object' then raise exception 'Karakter bulunamadı'; end if;
  update gm_s02.bindings set approved_sheet=c || jsonb_build_object('s02SkillRanks',p_ranks) where room_id=r and member_id=p_member;
  if not found then raise exception 'Üyelik bulunamadı'; end if;
end $$;
create function public.s02_permit(p_code text,p_gm_key text,p_member uuid,
  p_action uuid,p_ability text,p_skill text,p_mode text)
returns uuid language plpgsql security definer set search_path=pg_catalog as $$
declare r uuid := gm_s02.gm(p_code,p_gm_key); t integer; i uuid;
begin
  select turn_no into t from public.dnd_rooms where id=r;
  if p_action is null or not exists(select 1 from gm_s02.bindings where room_id=r and member_id=p_member) then
    raise exception 'Üyelik bulunamadı';
  end if;
  insert into gm_s02.permits(room_id,member_id,action_id,turn_no,ability,skill,mode,expires_at)
    values(r,p_member,p_action,t,p_ability,p_skill,p_mode,now()+interval '5 minutes') returning id into i;
  return i;
end $$;
create function public.s02_roll(p_code text,p_permit uuid,p_ability text default null)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare r public.dnd_rooms := gm_s02.room(p_code); m uuid; q gm_s02.permits;
  c jsonb; score integer; lvl integer; rank integer:=0; ab integer; prof integer;
  a integer; b integer; chosen integer; res jsonb; rid uuid;
begin
  m:=gm_s02.member(r.id);
  select * into q from gm_s02.permits where id=p_permit and room_id=r.id and member_id=m for update;
  if q.id is null or q.expires_at<=now() or q.turn_no is distinct from r.turn_no then raise exception 'Zar izni geçersiz'; end if;
  if p_ability is not null and p_ability<>q.ability then raise exception 'İzin farklı bir yetenek için'; end if;
  if exists(select 1 from gm_s02.receipts where permit_id=q.id) then raise exception 'Zar zaten atıldı'; end if;
  select approved_sheet into c from gm_s02.bindings where room_id=r.id and member_id=m;
  if coalesce(c->'abilityScores'->>q.ability,'') !~ '^( [0-9]+|[0-9]+)$' or
     coalesce(c->>'level','') !~ '^[0-9]{1,2}$' then raise exception 'Onaylı karakter gerekli'; end if;
  score:=(c->'abilityScores'->>q.ability)::integer; lvl:=(c->>'level')::integer;
  if score not between 3 and 20 or lvl not between 1 and 20 then raise exception 'Karakter değeri geçersiz'; end if;
  if q.skill is not null then
    if not (q.skill = any(array['acrobatics','animal_handling','arcana','athletics','deception','history','insight','intimidation','investigation','medicine','nature','perception','performance','persuasion','religion','sleight_of_hand','stealth','survival'])) then
      raise exception 'Beceri geçersiz';
    end if;
    if jsonb_typeof(c->'s02SkillRanks'->q.skill)='number' then
      rank:=(c->'s02SkillRanks'->>q.skill)::integer;
    end if;
    if rank not between 0 and 2 then raise exception 'Yetkinlik geçersiz'; end if;
  end if;
  ab:=floor((score-10)::numeric/2)::integer; prof:=2+floor((lvl-1)::numeric/4)::integer;
  a:=1+floor(random()*20)::integer;
  if q.mode <> 'normal' then b:=1+floor(random()*20)::integer; end if;
  chosen:=case q.mode when 'advantage' then greatest(a,b) when 'disadvantage' then least(a,b) else a end;
  res:=jsonb_build_object('dice',case when b is null then jsonb_build_array(a) else jsonb_build_array(a,b) end,
    'natural',chosen,'natural_20',chosen=20,'natural_1',chosen=1,'ability',q.ability,'skill',q.skill,
    'ability_modifier',ab,'proficiency_bonus',prof,'rank',rank,'modifier',ab+prof*rank,
    'total',chosen+ab+prof*rank,'mode',q.mode);
  insert into gm_s02.receipts(permit_id,room_id,member_id,action_id,turn_no,result,expires_at)
    values(q.id,r.id,m,q.action_id,q.turn_no,res,least(q.expires_at,now()+interval '5 minutes')) returning id into rid;
  return jsonb_build_object('receipt_id',rid,'action_id',q.action_id,'result',res);
end $$;
create function public.s02_submit(p_code text,p_invite text,p_action uuid,p_receipt uuid,p_content text)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare r public.dnd_rooms := gm_s02.room(p_code); m uuid;
begin
  m:=gm_s02.member(r.id);
  update gm_s02.receipts set consumed_at=now()
    where id=p_receipt and room_id=r.id and member_id=m and action_id=p_action
      and turn_no=r.turn_no and expires_at>now() and consumed_at is null;
  if not found then raise exception 'Zar makbuzu geçersiz veya kullanılmış'; end if;
  return public.dnd_submit_action(p_code,p_invite,m,p_content);
end $$;

-- Disable legacy endpoints and direct table access. GM endpoints retain
-- their independent GM-key validation. Review the deployment guide first.
do $$
declare f record; t record;
begin
  for f in select p.oid::regprocedure sig,p.proname name from pg_proc p
    join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.proname like 'dnd\_%' escape '\'
  loop
    execute format('revoke all on function %s from public, anon, authenticated',f.sig);
    if f.name in ('dnd_apply_gm_update_v4','dnd_get_gm_memory_v1','dnd_publish_gm_reply_v2',
      'dnd_get_gm_inventory_delta_v4','dnd_ack_gm_inventory_batch_v4',
      'dnd_get_gm_update_v4_narrative_retry_status_v1','dnd_apply_gm_update_v4_narrative_retry_v1',
      'dnd_get_narrative_context_v1','dnd_set_narrative_npc_private_agenda_v1',
      'dnd_get_memory_shadow_history_v1','dnd_search_gm_memory_archive_v1','dnd_search_gm_story_archive_v1')
    then execute format('grant execute on function %s to authenticated',f.sig); end if;
  end loop;
  for t in select tablename from pg_tables where schemaname='public' and tablename like 'dnd\_%' escape '\'
  loop execute format('revoke all on table public.%I from public, anon, authenticated',t.tablename); end loop;
  for f in select p.oid::regprocedure sig from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.proname like 's02\_%' escape '\'
  loop
    execute format('revoke all on function %s from public, anon',f.sig);
    execute format('grant execute on function %s to authenticated',f.sig);
  end loop;
end $$;
commit;

