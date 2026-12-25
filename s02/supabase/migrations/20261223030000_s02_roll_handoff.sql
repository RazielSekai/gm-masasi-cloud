-- Store the GM-approved text for delivery to its owner. Earlier permits must be reissued.
begin;
alter table gm_s02.permits add column approved_content text;

create or replace function public.s02_authorize(p_code text,p_gm_key text,p_member uuid,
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
    expires_at,content_hash,sheet_revision,approved_content)
    values(r,p_member,p_action,t,p_ability,p_skill,p_mode,now()+interval '5 minutes',
      encode(sha256(convert_to(trim(p_content),'UTF8')),'hex'),v,trim(p_content)) returning id into i;
  return i;
end $$;

-- Resolve only an unambiguous, current permit owned by the authenticated player.
-- The existing roll RPC still validates the permit and produces the roll.
create function public.s02_resolve_roll_permit(p_code text,p_ability text)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare r public.dnd_rooms:=gm_s02.room(p_code); m uuid:=gm_s02.member(r.id);
  ids uuid[]; q gm_s02.permits;
begin
  select array_agg(p.id order by p.id) into ids
    from gm_s02.permits p join gm_s02.bindings b on b.member_id=p.member_id and b.room_id=p.room_id
    where p.room_id=r.id and p.member_id=m and p.ability=p_ability
      and p.turn_no=r.turn_no and p.expires_at>now() and p.revoked_at is null
      and p.approved_content is not null and b.approved_sheet is not null
      and b.approved_revision=b.revision and p.sheet_revision=b.revision
      and not exists(select 1 from gm_s02.receipts e where e.permit_id=p.id and e.consumed_at is not null);
  if coalesce(cardinality(ids),0)=0 then raise exception 'Bu yetenek için güncel GM izni bulunamadı'; end if;
  if cardinality(ids)<>1 then raise exception 'Birden fazla GM izni var; S-02 panelinden doğru izni seçin'; end if;
  select * into q from gm_s02.permits where id=ids[1];
  return jsonb_build_object('permit_id',q.id,'content',q.approved_content);
end $$;
revoke all on function public.s02_resolve_roll_permit(text,text) from public,anon;
grant execute on function public.s02_resolve_roll_permit(text,text) to authenticated;
commit;
