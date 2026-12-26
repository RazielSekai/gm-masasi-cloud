-- GM Masası V5 branch migration. Requires the canonical S-02 identity, approval and visibility migrations.
-- Validate first against the disposable V4 + S-02 fixture. This commit does not apply it to live Supabase.
begin;
create schema gm_death2014;
revoke all on schema gm_death2014 from public,anon,authenticated;
create table gm_death2014.states (
  room_id uuid not null references public.dnd_rooms(id) on delete cascade,
  member_id uuid primary key references public.dnd_players(id) on delete cascade,
  status text not null check(status in ('active','dying','stable','dead')),
  successes integer not null check(successes between 0 and 2),
  failures integer not null check(failures between 0 and 3),
  revive_at bigint,
  added_unconscious boolean not null default false,
  revision bigint not null default 0
);
create table gm_death2014.events (
  room_id uuid not null references public.dnd_rooms(id) on delete cascade,
  member_id uuid not null references public.dnd_players(id) on delete cascade,
  event_id uuid not null,
  kind text not null,
  turn_id text,
  request jsonb not null,
  result jsonb not null,
  primary key(room_id,event_id)
);
create unique index one_death_save_per_turn on gm_death2014.events(room_id,member_id,turn_id)
  where kind='death_save';
alter table gm_death2014.states enable row level security;
alter table gm_death2014.events enable row level security;

-- Rejection sampling avoids modulo bias. UUID v4's first byte is random.
create function gm_death2014.die(sides integer) returns integer
language plpgsql volatile set search_path=pg_catalog as $$
declare n integer; ceiling integer;
begin
  if sides not in (4,20) or sides is null then raise exception 'Geçersiz zar'; end if;
  ceiling:=256-(256%sides);
  loop
    n:=get_byte(uuid_send(gen_random_uuid()),0);
    if n<ceiling then return 1+(n%sides); end if;
  end loop;
end $$;

-- Pure transition. die and delay_hours are supplied only by the server adapter.
create function gm_death2014.reduce(s jsonb,e jsonb) returns jsonb
language plpgsql immutable set search_path=pg_catalog as $$
declare
  hp integer; mx integer; tmp integer; st text; ok integer; bad integer;
  due bigint; clock_s bigint; amount integer; absorbed integer; d integer; delay integer;
  k text:=e->>'kind'; critical boolean;
begin
  if jsonb_typeof(s) is distinct from 'object' or jsonb_typeof(e) is distinct from 'object'
    or coalesce(s->>'hp','') !~ '^[0-9]{1,6}$'
    or coalesce(s->>'maxHp','') !~ '^[0-9]{1,6}$'
    or coalesce(s->>'tempHp','') !~ '^[0-9]{1,6}$'
    or coalesce(s->>'successes','') !~ '^[0-2]$'
    or coalesce(s->>'failures','') !~ '^[0-3]$'
    or coalesce(e->>'now','') !~ '^[0-9]{1,14}$' then raise exception 'Geçersiz durum'; end if;
  hp:=(s->>'hp')::integer; mx:=(s->>'maxHp')::integer; tmp:=(s->>'tempHp')::integer;
  st:=s->>'status'; ok:=(s->>'successes')::integer; bad:=(s->>'failures')::integer;
  clock_s:=(e->>'now')::bigint; due:=nullif(s->>'reviveAt','')::bigint;
  if mx<1 or hp>mx or st not in ('active','dying','stable','dead') or st is null
    or (st='active' and hp=0) or (st<>'active' and hp<>0)
    or (st='stable' and due is null) or (st<>'stable' and due is not null)
    or (st in ('active','stable') and (ok<>0 or bad<>0))
    or (st='dying' and (ok>=3 or bad>=3)) then raise exception 'Tutarsız durum'; end if;
  if k in ('damage','heal') then
    if coalesce(e->>'amount','') !~ '^[0-9]{1,6}$' then raise exception 'Miktar geçersiz'; end if;
    amount:=(e->>'amount')::integer;
  end if;
  if k='damage' then
    if jsonb_typeof(e->'critical') is distinct from 'boolean' then raise exception 'Kritik bilgisi gerekli'; end if;
    critical:=(e->>'critical')::boolean;
    if st<>'dead' and amount>0 then
      absorbed:=least(tmp,amount); tmp:=tmp-absorbed;
      if hp=0 then
        if amount>=mx then st:='dead';bad:=3;ok:=0;
        else
          if st='stable' then ok:=0;bad:=0;end if;
          bad:=least(3,bad+case when critical then 2 else 1 end);
          st:=case when bad>=3 then 'dead' else 'dying' end;
        end if;
        due:=null;
      else
        amount:=amount-absorbed;
        if amount>=hp then
          if amount-hp>=mx then st:='dead';bad:=3; else st:='dying';bad:=0;end if;
          hp:=0;ok:=0;due:=null;
        else hp:=hp-amount;end if;
      end if;
    end if;
  elsif k='heal' then
    if st='dead' then raise exception 'Ölü hedef sıradan iyileştirme alamaz'; end if;
    if amount>0 then hp:=least(mx,hp+amount);st:='active';ok:=0;bad:=0;due:=null;end if;
  elsif k='death_save' then
    if st<>'dying' or hp<>0 then raise exception 'Ölüm kurtarması beklenmiyor'; end if;
    if coalesce(e->>'die','') !~ '^(20|1[0-9]|[1-9])$' then raise exception 'Zar geçersiz'; end if;
    d:=(e->>'die')::integer;
    if d=20 then hp:=1;st:='active';ok:=0;bad:=0;due:=null;
    elsif d=1 then bad:=least(3,bad+2);
    elsif d>=10 then ok:=ok+1;
    else bad:=least(3,bad+1);end if;
    if bad>=3 then st:='dead';end if;
  elsif k in ('stabilize','medicine') then
    if st not in ('dying','stable') then raise exception 'Hedef dengelenemez'; end if;
    if k='medicine' and jsonb_typeof(e->'success') is distinct from 'boolean' then raise exception 'Kontrol sonucu gerekli'; end if;
    if st='dying' and (k='stabilize' or (e->>'success')::boolean) then ok:=3;end if;
  elsif k='advance' then
    if st='stable' and clock_s>=due then hp:=1;st:='active';ok:=0;bad:=0;due:=null;end if;
  else raise exception 'Bilinmeyen olay'; end if;
  if ok>=3 then
    if coalesce(e->>'delay_hours','') !~ '^[1-4]$' then raise exception '1d4 süresi gerekli'; end if;
    delay:=(e->>'delay_hours')::integer;st:='stable';ok:=0;bad:=0;due:=clock_s+delay*3600;
  end if;
  return jsonb_build_object('hp',hp,'maxHp',mx,'tempHp',tmp,'status',st,
    'successes',ok,'failures',bad,'reviveAt',due);
end $$;

-- Direct HP writes would lose critical/overflow information. Opted-in actors
-- must use the event adapter. Non-enrolled actors retain the existing flow.
create function gm_death2014.guard_hp() returns trigger
language plpgsql security definer set search_path=pg_catalog as $$
begin
  if exists(select 1 from gm_death2014.states where member_id=old.id)
    and coalesce(current_setting('gm_death2014.applying',true),'')<>'on'
    and (new.character->'hp' is distinct from old.character->'hp'
      or new.character->'maxHp' is distinct from old.character->'maxHp'
      or coalesce(new.character->'tempHp','0'::jsonb) is distinct from coalesce(old.character->'tempHp','0'::jsonb))
  then raise exception 'Ölüm sistemi etkin. Can değişikliği ölüm olayı üzerinden uygulanmalı.'; end if;
  if exists(select 1 from gm_death2014.states where member_id=old.id and status in ('dying','stable'))
    and coalesce(current_setting('gm_death2014.applying',true),'')<>'on'
    and not exists(select 1 from jsonb_array_elements_text(
      case when jsonb_typeof(new.character->'conditions')='array' then new.character->'conditions' else '[]'::jsonb end
    ) x where x in ('Bilinçsiz','Baygın','unconscious'))
  then raise exception 'Bilinçsiz durumu ölüm olayı üzerinden yönetilmeli.'; end if;
  return new;
end $$;
create trigger death2014_guard_hp before update of character on public.dnd_players
for each row execute function gm_death2014.guard_hp();

create function gm_death2014.clock(r uuid) returns bigint
language plpgsql stable set search_path=pg_catalog as $$
declare v text;
begin
  select gm_memory->>'game_time_seconds' into v from public.dnd_rooms where id=r;
  if v is null then return 0; end if;
  if v !~ '^[0-9]{1,14}$' then raise exception 'Oyun saati geçersiz'; end if;
  return v::bigint;
end $$;
create function gm_death2014.current_state(r uuid,m uuid) returns jsonb
language plpgsql stable set search_path=pg_catalog as $$
declare c jsonb; d gm_death2014.states;
begin
  select character into c from public.dnd_players where id=m and room_id=r and role='player';
  select * into d from gm_death2014.states where member_id=m and room_id=r;
  if c is null or d.member_id is null then raise exception 'Yönetilen oyuncu bulunamadı'; end if;
  return jsonb_build_object('hp',c->'hp','maxHp',c->'maxHp','tempHp',coalesce(c->'tempHp','0'::jsonb),
    'status',d.status,'successes',d.successes,'failures',d.failures,'reviveAt',d.revive_at,'revision',d.revision);
end $$;

-- Called only by the privileged RPCs below. Room -> player -> state lock order.
create function gm_death2014.apply(r uuid,m uuid,id uuid,request jsonb,turn_id text default null)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare c jsonb; d gm_death2014.states; old_state jsonb; nxt jsonb; ev gm_death2014.events;
  e jsonb; k text:=request->>'kind'; previous text; cond jsonb; added boolean;
begin
  if id is null or k is null then raise exception 'Olay kimliği gerekli'; end if;
  perform 1 from public.dnd_rooms where dnd_rooms.id=r for update;
  select character into c from public.dnd_players where public.dnd_players.id=m and room_id=r and role='player' for update;
  if not found then raise exception 'Oyuncu bulunamadı'; end if;
  select * into d from gm_death2014.states where member_id=m and room_id=r for update;
  if not found then raise exception 'Önce oyuncuyu etkinleştirin'; end if;
  select * into ev from gm_death2014.events where room_id=r and event_id=id;
  if found then
    if ev.member_id<>m or ev.request is distinct from request or ev.turn_id is distinct from apply.turn_id then
      raise exception 'Olay kimliği farklı bir istek için kullanılmış'; end if;
    return ev.result;
  end if;
  old_state:=gm_death2014.current_state(r,m);
  e:=request||jsonb_build_object('now',gm_death2014.clock(r));
  if k='death_save' then
    if turn_id is null or exists(select 1 from gm_death2014.events x where x.room_id=r and x.member_id=m
      and x.kind='death_save' and x.turn_id=apply.turn_id) then raise exception 'Bu turda zar zaten çözüldü'; end if;
    e:=e||jsonb_build_object('die',gm_death2014.die(20));
  end if;
  e:=e||jsonb_build_object('delay_hours',gm_death2014.die(4));
  nxt:=gm_death2014.reduce(old_state,e);
  cond:=coalesce(c->'conditions','[]'::jsonb); added:=d.added_unconscious;
  if jsonb_typeof(cond) is distinct from 'array' then raise exception 'Koşul listesi geçersiz'; end if;
  if nxt->>'status' in ('dying','stable') then
    if not exists(select 1 from jsonb_array_elements_text(cond) x where x in ('Bilinçsiz','Baygın','unconscious')) then
      cond:=cond||'["Bilinçsiz"]'::jsonb;added:=true;
    end if;
  elsif added then
    select coalesce(jsonb_agg(x),'[]'::jsonb) into cond from jsonb_array_elements(cond) x where x<>'"Bilinçsiz"'::jsonb;
    added:=false;
  end if;
  previous:=current_setting('gm_death2014.applying',true);
  perform set_config('gm_death2014.applying','on',true);
  update public.dnd_players set character=c||jsonb_build_object('hp',nxt->'hp','tempHp',nxt->'tempHp','conditions',cond)
    where public.dnd_players.id=m and room_id=r;
  perform set_config('gm_death2014.applying',coalesce(previous,'off'),true);
  update gm_death2014.states set status=nxt->>'status',successes=(nxt->>'successes')::integer,
    failures=(nxt->>'failures')::integer,revive_at=(nxt->>'reviveAt')::bigint,
    added_unconscious=added,revision=revision+1 where member_id=m;
  nxt:=gm_death2014.current_state(r,m)||jsonb_build_object('eventId',id,'kind',k);
  if k='death_save' then nxt:=nxt||jsonb_build_object('die',e->'die'); end if;
  insert into gm_death2014.events values(r,m,id,k,turn_id,request,nxt);
  return nxt;
end $$;

-- Resolve at the actual start of the authoritative combat turn. Recover stable
-- actors when the existing world clock reaches their scheduled time.
create function gm_death2014.on_room_update() returns trigger
language plpgsql security definer set search_path=pg_catalog as $$
declare target uuid; old_c jsonb:=old.gm_memory->'combat'; new_c jsonb:=new.gm_memory->'combat';
  tick bigint;
begin
  if new.gm_memory->'game_time_seconds' is distinct from old.gm_memory->'game_time_seconds'
    and exists(select 1 from gm_death2014.states where room_id=new.id and status='stable') then
    tick:=gm_death2014.clock(new.id);
    for target in select member_id from gm_death2014.states
      where room_id=new.id and status='stable' and revive_at<=tick order by member_id loop
      perform gm_death2014.apply(new.id,target,gen_random_uuid(),jsonb_build_object('kind','advance'));
    end loop;
  end if;
  if new_c->>'active'='true' and nullif(new_c->>'turnId','') is not null
    and (old_c->>'active' is distinct from 'true'
      or old_c->>'turnId' is distinct from new_c->>'turnId'
      or old_c->>'currentActorId' is distinct from new_c->>'currentActorId') then
    select member_id into target from gm_death2014.states
      where room_id=new.id and member_id::text=new_c->>'currentActorId' and status='dying';
    if found and not exists(select 1 from gm_death2014.events
      where room_id=new.id and member_id=target and kind='death_save' and turn_id=new_c->>'turnId') then
      perform gm_death2014.apply(new.id,target,gen_random_uuid(),
        jsonb_build_object('kind','death_save'),new_c->>'turnId');
    end if;
  end if;
  return new;
end $$;
create trigger death2014_room_clock after update of gm_memory on public.dnd_rooms
for each row execute function gm_death2014.on_room_update();

create function public.death2014_enroll(p_code text,p_gm_key text,p_member uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare r uuid:=gm_s02.gm(p_code,p_gm_key); c jsonb; hp integer; mx integer; tmp integer; cond jsonb;
begin
  perform 1 from public.dnd_rooms where id=r for update;
  select character into c from public.dnd_players where id=p_member and room_id=r and role='player' for update;
  if c is null or coalesce(c->>'hp','') !~ '^[0-9]{1,6}$'
    or coalesce(c->>'maxHp','') !~ '^[0-9]{1,6}$'
    or coalesce(c->>'tempHp','0') !~ '^[0-9]{1,6}$' then raise exception 'Karakter canı geçersiz'; end if;
  hp:=(c->>'hp')::integer;mx:=(c->>'maxHp')::integer;tmp:=coalesce((c->>'tempHp')::integer,0);
  if mx<1 or hp>mx then raise exception 'Karakter canı geçersiz'; end if;
  if exists(select 1 from gm_death2014.states where member_id=p_member) then
    return gm_death2014.current_state(r,p_member); end if;
  cond:=coalesce(c->'conditions','[]'::jsonb);
  if jsonb_typeof(cond)<>'array' then raise exception 'Koşullar geçersiz'; end if;
  insert into gm_death2014.states(room_id,member_id,status,successes,failures)
    values(r,p_member,case when hp>0 then 'active' else 'dying' end,0,0);
  if hp=0 and not exists(select 1 from jsonb_array_elements_text(cond) x where x in ('Bilinçsiz','Baygın','unconscious')) then
    perform set_config('gm_death2014.applying','on',true);
    update public.dnd_players set character=c||jsonb_build_object('conditions',cond||'["Bilinçsiz"]'::jsonb) where id=p_member;
    update gm_death2014.states set added_unconscious=true where member_id=p_member;
    perform set_config('gm_death2014.applying','off',true);
  end if;
  return gm_death2014.current_state(r,p_member);
end $$;

create function public.death2014_gm_event(p_code text,p_gm_key text,p_member uuid,p_event uuid,
  p_revision bigint,p_kind text,p_amount integer default null,p_critical boolean default false,p_receipt uuid default null)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare r uuid:=gm_s02.gm(p_code,p_gm_key); req jsonb; old gm_death2014.events;
  d gm_death2014.states; receipt_total integer;
begin
  if p_kind not in ('damage','heal','stabilize','medicine','advance') or p_kind is null then raise exception 'GM olayı geçersiz'; end if;
  if p_kind in ('damage','heal') and (p_amount is null or p_amount<0 or p_amount>999999) then raise exception 'Miktar geçersiz'; end if;
  req:=jsonb_build_object('kind',p_kind,'amount',p_amount,'critical',p_critical,'receipt',p_receipt);
  perform 1 from public.dnd_rooms where id=r for update;
  select * into old from gm_death2014.events where room_id=r and event_id=p_event;
  if found then
    if old.member_id<>p_member or (old.request-'success') is distinct from req then raise exception 'Olay çakışması'; end if;
    return old.result;
  end if;
  select * into d from gm_death2014.states where member_id=p_member and room_id=r for update;
  if not found or d.revision is distinct from p_revision then raise exception 'Durum sürümü değişti'; end if;
  if p_kind='medicine' then
    update gm_s02.receipts x set consumed_at=now() from gm_s02.permits q, public.dnd_rooms room
      where x.id=p_receipt and x.permit_id=q.id and x.room_id=r and q.room_id=r and room.id=r
        and x.turn_no=room.turn_no and x.consumed_at is null and x.expires_at>now()
        and q.revoked_at is null and q.ability='wis' and q.skill='medicine'
        and q.content_hash=encode(sha256(convert_to('death2014:medicine:'||p_member::text,'UTF8')),'hex')
        and exists(select 1 from gm_s02.bindings b where b.member_id=x.member_id and b.room_id=r
          and b.approved_sheet is not null and b.approved_revision=b.revision and q.sheet_revision=b.revision)
      returning (x.result->>'total')::integer into receipt_total;
    if not found then raise exception 'Doğrulanmış Tıp makbuzu gerekli'; end if;
    req:=req||jsonb_build_object('success',receipt_total>=10);
  end if;
  return gm_death2014.apply(r,p_member,p_event,req);
end $$;

create function public.death2014_turn_result(p_code text,p_turn text)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare r public.dnd_rooms:=gm_s02.room(p_code); m uuid:=gm_s02.member(r.id);
  c jsonb; old gm_death2014.events;
begin
  select * into r from public.dnd_rooms where id=r.id for share;
  c:=r.gm_memory->'combat';
  if c->>'active' is distinct from 'true' or nullif(p_turn,'') is null
    or c->>'turnId' is distinct from p_turn or c->>'currentActorId' is distinct from m::text then
    raise exception 'Oyuncunun etkin turu değil'; end if;
  select * into old from gm_death2014.events where room_id=r.id and member_id=m and kind='death_save' and turn_id=p_turn;
  if found then return old.result; end if;
  return null;
end $$;
create function public.death2014_status(p_code text) returns jsonb
language plpgsql security definer set search_path=pg_catalog as $$
declare r uuid:=(gm_s02.room(p_code)).id; m uuid:=gm_s02.member(r);
begin
  if not exists(select 1 from gm_death2014.states where room_id=r and member_id=m) then return null; end if;
  return gm_death2014.current_state(r,m);
end $$;
create function public.death2014_gm_status(p_code text,p_gm_key text,p_member uuid) returns jsonb
language plpgsql security definer set search_path=pg_catalog as $$
declare r uuid:=gm_s02.gm(p_code,p_gm_key);
begin
  return gm_death2014.current_state(r,p_member);
end $$;
revoke all on all functions in schema gm_death2014 from public,anon,authenticated;
revoke all on all tables in schema gm_death2014 from public,anon,authenticated;
revoke all on function public.death2014_enroll(text,text,uuid),
  public.death2014_gm_event(text,text,uuid,uuid,bigint,text,integer,boolean,uuid),
  public.death2014_turn_result(text,text),public.death2014_status(text),
  public.death2014_gm_status(text,text,uuid) from public,anon;
grant execute on function public.death2014_enroll(text,text,uuid),
  public.death2014_gm_event(text,text,uuid,uuid,bigint,text,integer,boolean,uuid),
  public.death2014_turn_result(text,text),public.death2014_status(text),
  public.death2014_gm_status(text,text,uuid) to authenticated;
commit;
