-- S-02 follow-up. Apply after the S-02 identity migration, in isolation first.
begin;
alter table gm_s02.bindings add column revision bigint not null default 0,
  add column approved_revision bigint;
alter table gm_s02.permits add column content_hash text,
  add column sheet_revision bigint, add column revoked_at timestamptz;
-- Earlier approvals and permits did not bind a revision or content.
update gm_s02.bindings set approved_sheet=null;
update gm_s02.permits set revoked_at=now();

create function gm_s02.invalidate_sheet() returns trigger
language plpgsql security definer set search_path=pg_catalog as $$
begin
  if new.character is distinct from old.character then
    update gm_s02.bindings set revision=revision+1, approved_sheet=null,
      approved_revision=null where member_id=new.id;
    update gm_s02.permits set revoked_at=now()
      where member_id=new.id and revoked_at is null;
  end if;
  return new;
end $$;
create trigger s02_invalidate_sheet after update of character on public.dnd_players
for each row execute function gm_s02.invalidate_sheet();

-- Existing approval RPC validates GM key and ranks and locks the player.
create function gm_s02.mark_revision() returns trigger
language plpgsql security definer set search_path=pg_catalog as $$
begin
  if new.approved_sheet is null then new.approved_revision:=null;
  else new.approved_revision:=new.revision; end if;
  update gm_s02.permits set revoked_at=now()
    where member_id=new.member_id and revoked_at is null;
  return new;
end $$;
create trigger s02_mark_revision before update of approved_sheet on gm_s02.bindings
for each row execute function gm_s02.mark_revision();

create function public.s02_reject_sheet(p_code text,p_gm_key text,p_member uuid)
returns void language plpgsql security definer set search_path=pg_catalog as $$
declare r uuid:=gm_s02.gm(p_code,p_gm_key);
begin
  update gm_s02.bindings set approved_sheet=null where room_id=r and member_id=p_member;
  if not found then raise exception 'Üyelik bulunamadı'; end if;
end $$;
create function public.s02_approve_v2(p_code text,p_gm_key text,p_member uuid,p_revision bigint,p_ranks jsonb)
returns void language plpgsql security definer set search_path=pg_catalog as $$
declare r uuid:=gm_s02.gm(p_code,p_gm_key); v bigint;
begin
  perform 1 from public.dnd_players where id=p_member and room_id=r for update;
  if not found then raise exception 'Üyelik bulunamadı'; end if;
  select revision into v from gm_s02.bindings where member_id=p_member and room_id=r for update;
  if not found or v is distinct from p_revision then raise exception 'Karakter değişti, yeniden inceleyin'; end if;
  perform public.s02_approve_sheet(p_code,p_gm_key,p_member,p_ranks);
end $$;
create function public.s02_review_sheet(p_code text,p_gm_key text,p_member uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare r uuid:=gm_s02.gm(p_code,p_gm_key); j jsonb;
begin
  select jsonb_build_object('character',p.character,'revision',b.revision,
    'approved',b.approved_sheet is not null and b.approved_revision=b.revision)
    into j from public.dnd_players p join gm_s02.bindings b on b.member_id=p.id
    where p.id=p_member and p.room_id=r and b.room_id=r;
  if j is null then raise exception 'Üyelik bulunamadı'; end if;
  return j;
end $$;
create function public.s02_revoke_permit(p_code text,p_gm_key text,p_permit uuid)
returns void language plpgsql security definer set search_path=pg_catalog as $$
declare r uuid:=gm_s02.gm(p_code,p_gm_key);
begin
  update gm_s02.permits set revoked_at=coalesce(revoked_at,now()) where room_id=r and id=p_permit;
  if not found then raise exception 'İzin bulunamadı'; end if;
end $$;
create function public.s02_authorize(p_code text,p_gm_key text,p_member uuid,
  p_action uuid,p_content text,p_ability text,p_skill text,p_mode text)
returns uuid language plpgsql security definer set search_path=pg_catalog as $$
declare r uuid:=gm_s02.gm(p_code,p_gm_key); v bigint; t integer; i uuid;
begin
  if p_action is null or coalesce(length(trim(p_content)),0) not between 1 and 1800 then
    raise exception 'Hamle geçersiz';
  end if;
  select revision into v from gm_s02.bindings where room_id=r and member_id=p_member
    and approved_sheet is not null and approved_revision=revision for update;
  if not found then raise exception 'Güncel karakter onayı gerekli'; end if;
  select turn_no into t from public.dnd_rooms where id=r;
  insert into gm_s02.permits(room_id,member_id,action_id,turn_no,ability,skill,mode,
    expires_at,content_hash,sheet_revision)
    values(r,p_member,p_action,t,p_ability,p_skill,p_mode,now()+interval '5 minutes',
      encode(sha256(convert_to(trim(p_content),'UTF8')),'hex'),v) returning id into i;
  return i;
end $$;
create function public.s02_roll_v2(p_code text,p_permit uuid,p_content text)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare r public.dnd_rooms:=gm_s02.room(p_code); m uuid:=gm_s02.member(r.id);
  q gm_s02.permits; b gm_s02.bindings; e gm_s02.receipts;
  c jsonb; score integer; lvl integer; rank integer:=0; ab integer; prof integer;
  a integer; d integer; chosen integer; res jsonb; rid uuid;
begin
  select * into r from public.dnd_rooms where id=r.id for share;
  select * into b from gm_s02.bindings where room_id=r.id and member_id=m for update;
  select * into q from gm_s02.permits where id=p_permit and room_id=r.id and member_id=m for update;
  if q.id is null or q.content_hash is distinct from encode(sha256(convert_to(trim(p_content),'UTF8')),'hex') then
    raise exception 'İzin veya hamle geçersiz';
  end if;
  select * into e from gm_s02.receipts where permit_id=q.id;
  if found then return jsonb_build_object('receipt_id',e.id,'action_id',e.action_id,'result',e.result); end if;
  if q.revoked_at is not null or q.expires_at<=now() or q.turn_no is distinct from r.turn_no
    or b.approved_sheet is null or b.approved_revision is distinct from b.revision
    or q.sheet_revision is distinct from b.revision then raise exception 'Güncel zar izni gerekli'; end if;
  c:=b.approved_sheet;
  if coalesce(c->'abilityScores'->>q.ability,'') !~ '^[0-9]{1,2}$'
    or coalesce(c->>'level','') !~ '^[0-9]{1,2}$' then raise exception 'Karakter geçersiz'; end if;
  score:=(c->'abilityScores'->>q.ability)::integer; lvl:=(c->>'level')::integer;
  if score not between 3 and 20 or lvl not between 1 and 20 then raise exception 'Karakter geçersiz'; end if;
  if q.skill is not null then
    if not(q.skill=any(array['acrobatics','animal_handling','arcana','athletics','deception','history','insight','intimidation','investigation','medicine','nature','perception','performance','persuasion','religion','sleight_of_hand','stealth','survival'])) then raise exception 'Beceri geçersiz'; end if;
    rank:=coalesce((c->'s02SkillRanks'->>q.skill)::integer,0);
    if rank not between 0 and 2 then raise exception 'Derece geçersiz'; end if;
  end if;
  ab:=floor((score-10)::numeric/2)::integer; prof:=2+floor((lvl-1)::numeric/4)::integer;
  a:=1+floor(random()*20)::integer;
  if q.mode<>'normal' then d:=1+floor(random()*20)::integer; end if;
  chosen:=case q.mode when 'advantage' then greatest(a,d) when 'disadvantage' then least(a,d) else a end;
  res:=jsonb_build_object('dice',case when d is null then jsonb_build_array(a) else jsonb_build_array(a,d) end,
    'natural',chosen,'natural_20',chosen=20,'natural_1',chosen=1,'ability',q.ability,
    'skill',q.skill,'ability_modifier',ab,'proficiency_bonus',prof,'rank',rank,
    'modifier',ab+prof*rank,'total',chosen+ab+prof*rank,'mode',q.mode);
  insert into gm_s02.receipts(permit_id,room_id,member_id,action_id,turn_no,result,expires_at)
    values(q.id,r.id,m,q.action_id,q.turn_no,res,q.expires_at) returning id into rid;
  return jsonb_build_object('receipt_id',rid,'action_id',q.action_id,'result',res);
end $$;
create function public.s02_recover(p_code text) returns jsonb
language plpgsql security definer set search_path=pg_catalog as $$
declare r uuid:=(gm_s02.room(p_code)).id; m uuid:=gm_s02.member(r); j jsonb;
begin
  select coalesce(jsonb_agg(jsonb_build_object('receipt_id',id,'permit_id',permit_id,
    'action_id',action_id,'result',result,'consumed_at',consumed_at,'expires_at',expires_at)), '[]'::jsonb)
    into j from gm_s02.receipts where room_id=r and member_id=m;
  return j;
end $$;
create function public.s02_submit_v2(p_code text,p_invite text,p_action uuid,p_receipt uuid,p_content text)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare r public.dnd_rooms:=gm_s02.room(p_code); m uuid:=gm_s02.member(r.id);
begin
  select * into r from public.dnd_rooms where id=r.id for share;
  perform 1 from gm_s02.bindings where room_id=r.id and member_id=m for update;
  update gm_s02.receipts e set consumed_at=now() from gm_s02.permits q, gm_s02.bindings b
    where e.id=p_receipt and e.permit_id=q.id and e.room_id=r.id and e.member_id=m
      and e.action_id=p_action and e.turn_no=r.turn_no and e.consumed_at is null
      and e.expires_at>now() and q.revoked_at is null
      and q.content_hash=encode(sha256(convert_to(trim(p_content),'UTF8')),'hex')
      and b.member_id=m and b.room_id=r.id and b.approved_sheet is not null
      and b.approved_revision=b.revision and q.sheet_revision=b.revision;
  if not found then raise exception 'Makbuz geçersiz'; end if;
  return public.dnd_submit_action(p_code,p_invite,m,p_content);
end $$;
create or replace function public.s02_snapshot(p_code text,p_invite text)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare r public.dnd_rooms:=gm_s02.room(p_code); m uuid; j jsonb; players jsonb;
begin
  m:=gm_s02.member(r.id);
  if r.invite_key is distinct from trim(p_invite) then raise exception 'Oda doğrulanamadı'; end if;
  j:=public.dnd_get_player_snapshot_v1(p_code,p_invite);
  select coalesce(jsonb_agg(case when p->>'id'=m::text then p else
    jsonb_build_object('id',p->'id','display_name',p->'display_name','role',p->'role') end),'[]'::jsonb)
    into players from jsonb_array_elements(coalesce(j->'players','[]'::jsonb)) p;
  return jsonb_set(j,'{players}',players)||jsonb_build_object('member_id',m);
end $$;
create function public.s02_gm_snapshot(p_code text,p_gm_key text)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare r public.dnd_rooms;
begin
  perform gm_s02.gm(p_code,p_gm_key);
  r:=gm_s02.room(p_code);
  return public.dnd_get_player_snapshot_v1(p_code,r.invite_key);
end $$;
-- Narrative text alone carries no server-confirmed roll result.
create function public.s02_action_text(p_code text,p_invite text,p_content text)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare r public.dnd_rooms:=gm_s02.room(p_code);
begin
  return public.dnd_submit_action(p_code,p_invite,gm_s02.member(r.id),p_content);
end $$;
create function public.s02_quick_stats(p_code text,p_invite text,p_hp integer,p_xp integer)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare r public.dnd_rooms:=gm_s02.room(p_code);
begin
  return public.dnd_update_quick_stats(p_code,p_invite,gm_s02.member(r.id),p_hp,p_xp);
end $$;
create function public.s02_journal(p_code text,p_invite text,p_source text)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare r public.dnd_rooms:=gm_s02.room(p_code);
begin
  perform gm_s02.member(r.id);
  return public.dnd_get_journal_archive(p_code,p_invite,p_source);
end $$;
create function public.s02_free_roll(p_code text,p_invite text,p_sides integer,p_count integer)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare r public.dnd_rooms:=gm_s02.room(p_code); m uuid:=gm_s02.member(r.id);
  a integer[]:='{}'; n integer; total integer:=0; i integer; msg text;
begin
  if r.invite_key is distinct from trim(p_invite) or p_sides not in (4,6,8,10,12,20,100)
    or p_count not between 1 and 10 or p_count is null or p_sides is null then
    raise exception 'Serbest zar geçersiz';
  end if;
  for i in 1..p_count loop
    n:=1+floor(random()*p_sides)::integer; a:=array_append(a,n); total:=total+n;
  end loop;
  msg:=format('Serbest zar · d%s [%s] = %s (mekanik onay yok)',p_sides,array_to_string(a,', '),total);
  insert into public.dnd_messages(room_id,turn_no,player_id,kind,content) values(r.id,r.turn_no,m,'roll',msg);
  return jsonb_build_object('rolls',to_jsonb(a),'modifier',0,'total',total,'content',msg);
end $$;
-- Close the earlier endpoints which lack content and revision binding.
revoke execute on function public.s02_permit(text,text,uuid,uuid,text,text,text),
  public.s02_roll(text,uuid,text), public.s02_submit(text,text,uuid,uuid,text),
  public.s02_approve_sheet(text,text,uuid,jsonb)
  from public,anon,authenticated;
revoke all on function public.s02_approve_v2(text,text,uuid,bigint,jsonb) from public,anon;
grant execute on function public.s02_approve_v2(text,text,uuid,bigint,jsonb) to authenticated;
revoke all on function public.s02_reject_sheet(text,text,uuid),
  public.s02_review_sheet(text,text,uuid),public.s02_revoke_permit(text,text,uuid),
  public.s02_authorize(text,text,uuid,uuid,text,text,text,text),
  public.s02_roll_v2(text,uuid,text),public.s02_recover(text),
  public.s02_submit_v2(text,text,uuid,uuid,text) from public,anon;
grant execute on function public.s02_reject_sheet(text,text,uuid),
  public.s02_review_sheet(text,text,uuid),public.s02_revoke_permit(text,text,uuid),
  public.s02_authorize(text,text,uuid,uuid,text,text,text,text),
  public.s02_roll_v2(text,uuid,text),public.s02_recover(text),
  public.s02_submit_v2(text,text,uuid,uuid,text) to authenticated;
revoke all on function public.s02_gm_snapshot(text,text),public.s02_action_text(text,text,text),
  public.s02_quick_stats(text,text,integer,integer),public.s02_journal(text,text,text) from public,anon;
grant execute on function public.s02_gm_snapshot(text,text),public.s02_action_text(text,text,text),
  public.s02_quick_stats(text,text,integer,integer),public.s02_journal(text,text,text) to authenticated;
revoke all on function public.s02_free_roll(text,text,integer,integer) from public,anon;
grant execute on function public.s02_free_roll(text,text,integer,integer) to authenticated;
-- Library keys are independent, 256-bit private credentials.
grant execute on function public.dnd_get_character_library(text),
  public.dnd_save_character_library(text,jsonb) to authenticated;
grant execute on function public.dnd_record_memory_shadow_v1(text,text,uuid,integer,integer,uuid,bigint,jsonb,jsonb,jsonb,jsonb,jsonb,text) to authenticated;
commit;
