-- S-02: GM story-roll requests become one-click player rolls.
-- The GM key is required to create a permit. Players can only consume a permit
-- bound to their own authenticated membership, the exact action text and the
-- selected ability. Existing S-02 receipt/replay/revision checks remain active.

create unique index if not exists permits_room_member_action_uidx
  on gm_s02.permits(room_id, member_id, action_id);

alter table gm_s02.permits
  add column if not exists target_number integer,
  add column if not exists roll_kind text;

alter table public.dnd_messages
  add column if not exists s02_receipt_id uuid
  references gm_s02.receipts(id) on delete set null;

create unique index if not exists dnd_messages_s02_receipt_uidx
  on public.dnd_messages(s02_receipt_id)
  where s02_receipt_id is not null;

create or replace function public.s02_authorize_story_request(
  p_code text,
  p_gm_key text,
  p_member uuid,
  p_action uuid,
  p_content text,
  p_ability text,
  p_skill text,
  p_mode text,
  p_target_number integer,
  p_roll_kind text
) returns uuid
language plpgsql
security definer
set search_path to 'pg_catalog'
as $function$
declare
  v_room uuid := gm_s02.gm(p_code,p_gm_key);
  v_revision bigint;
  v_turn integer;
  v_hash text;
  v_existing gm_s02.permits%rowtype;
  v_permit uuid;
begin
  if p_action is null
     or coalesce(length(trim(p_content)),0) not between 1 and 1800
     or p_ability is null or p_ability not in ('str','dex','con','int','wis','cha')
     or p_mode is null or p_mode not in ('normal','advantage','disadvantage')
     or p_target_number is null or p_target_number not between 1 and 99
     or p_roll_kind is null or p_roll_kind not in ('kontrol','kurtarma')
     or (p_skill is not null and p_skill not in (
       'acrobatics','animal_handling','arcana','athletics','deception',
       'history','insight','intimidation','investigation','medicine',
       'nature','perception','performance','religion','sleight_of_hand',
       'stealth','survival'
     )) then
    raise exception 'Zar isteği geçersiz';
  end if;

  select revision into v_revision
    from gm_s02.bindings
   where room_id=v_room
     and member_id=p_member
     and approved_sheet is not null
     and approved_revision=revision
   for update;
  if not found then
    raise exception 'Oyuncunun güncel karakter onayı gerekli';
  end if;

  select turn_no into v_turn
    from public.dnd_rooms
   where id=v_room;

  v_hash:=encode(sha256(convert_to(trim(p_content),'UTF8')),'hex');

  select * into v_existing
    from gm_s02.permits
   where room_id=v_room and member_id=p_member and action_id=p_action
   for update;

  if found then
    if v_existing.turn_no is distinct from v_turn
       or v_existing.ability is distinct from p_ability
       or v_existing.skill is distinct from p_skill
       or v_existing.mode is distinct from p_mode
       or v_existing.target_number is distinct from p_target_number
       or v_existing.roll_kind is distinct from p_roll_kind
       or v_existing.content_hash is distinct from v_hash
       or v_existing.sheet_revision is distinct from v_revision then
      raise exception 'Zar isteği kimliği başka bir hamle veya karakter sürümü için kullanılmış';
    end if;
    return v_existing.id;
  end if;

  insert into gm_s02.permits(
    room_id,member_id,action_id,turn_no,ability,skill,mode,
    expires_at,content_hash,sheet_revision,target_number,roll_kind
  ) values (
    v_room,p_member,p_action,v_turn,p_ability,p_skill,p_mode,
    now()+interval '5 minutes',v_hash,v_revision,p_target_number,p_roll_kind
  )
  on conflict (room_id,member_id,action_id) do nothing
  returning id into v_permit;

  if v_permit is not null then
    return v_permit;
  end if;

  -- A concurrent retry may have created the same deterministic permit after
  -- the initial lookup. Re-read it and validate the complete request binding.
  select * into v_existing
    from gm_s02.permits
   where room_id=v_room and member_id=p_member and action_id=p_action
   for update;

  if not found
     or v_existing.turn_no is distinct from v_turn
     or v_existing.ability is distinct from p_ability
     or v_existing.skill is distinct from p_skill
     or v_existing.mode is distinct from p_mode
     or v_existing.target_number is distinct from p_target_number
     or v_existing.roll_kind is distinct from p_roll_kind
     or v_existing.content_hash is distinct from v_hash
     or v_existing.sheet_revision is distinct from v_revision then
    raise exception 'Eşzamanlı zar izni isteği başka bir bağlamla çakıştı';
  end if;

  return v_existing.id;
end
$function$;

create or replace function public.s02_roll_story_request(
  p_code text,
  p_action uuid,
  p_ability text
) returns jsonb
language plpgsql
security definer
set search_path to 'pg_catalog'
as $function$
declare
  v_room public.dnd_rooms%rowtype;
  v_member uuid;
  v_permit gm_s02.permits%rowtype;
  v_action_content text;
  v_roll_content text;
  v_result jsonb;
  v_receipt uuid;
  v_display_name text;
  v_ability_label text;
  v_skill_label text;
  v_dice text;
  v_modifier integer;
  v_total integer;
begin
  v_room:=gm_s02.room(p_code);
  v_member:=gm_s02.member(v_room.id);
  if p_ability is null or p_ability not in ('str','dex','con','int','wis','cha') then
    raise exception 'Yetenek geçersiz';
  end if;

  select * into v_permit
    from gm_s02.permits
   where room_id=v_room.id
     and member_id=v_member
     and action_id=p_action
   for update;

  if not found then
    raise exception 'Bu zar için Oyun Yöneticisi isteği bulunamadı';
  end if;
  if v_permit.ability is distinct from p_ability then
    raise exception 'Oyun Yöneticisi farklı bir yetenek istemiş';
  end if;

  select trim(msg.content) into v_action_content
    from public.dnd_messages msg
   where msg.room_id=v_room.id
     and msg.player_id=v_member
     and msg.kind='action'
     and encode(sha256(convert_to(trim(msg.content),'UTF8')),'hex')=v_permit.content_hash
   order by msg.id desc
   limit 1;

  if v_action_content is null then
    raise exception 'İzin verilen hamle metni bulunamadı';
  end if;

  v_result:=public.s02_roll_v2(p_code,v_permit.id,v_action_content);
  v_receipt:=(v_result->>'receipt_id')::uuid;

  select display_name into v_display_name
    from public.dnd_players
   where id=v_member and room_id=v_room.id;

  v_ability_label:=case v_permit.ability
    when 'str' then 'Kuvvet'
    when 'dex' then 'Çeviklik'
    when 'con' then 'Dayanıklılık'
    when 'int' then 'Zekâ'
    when 'wis' then 'Akıl'
    when 'cha' then 'Karizma'
  end;

  v_skill_label:=case v_permit.skill
    when 'acrobatics' then 'Akrobasi'
    when 'animal_handling' then 'Hayvan İdaresi'
    when 'arcana' then 'Gizem'
    when 'athletics' then 'Atletizm'
    when 'deception' then 'Aldatma'
    when 'history' then 'Tarih'
    when 'insight' then 'Sezgi'
    when 'intimidation' then 'Gözdağı'
    when 'investigation' then 'Araştırma'
    when 'medicine' then 'Tıp'
    when 'nature' then 'Doğa'
    when 'perception' then 'Algı'
    when 'performance' then 'Gösteri'
    when 'persuasion' then 'İkna'
    when 'religion' then 'Din'
    when 'sleight_of_hand' then 'El Çabukluğu'
    when 'stealth' then 'Gizlilik'
    when 'survival' then 'Hayatta Kalma'
  end;

  select string_agg(die,', ' order by ord)
    into v_dice
    from jsonb_array_elements_text(v_result#>'{result,dice}') with ordinality as dice(die,ord);

  v_modifier:=(v_result#>>'{result,modifier}')::integer;
  v_total:=(v_result#>>'{result,total}')::integer;

  v_roll_content:=format(
    '🎲 %s: %s · D20 [%s] · %s%s · Toplam %s · ZN %s',
    coalesce(v_display_name,'Oyuncu'),
    case when v_permit.roll_kind='kurtarma'
      then v_ability_label||' Kurtulma Zarı'
      else v_ability_label||coalesce(' ('||v_skill_label||')','')||' Kontrolü'
    end,
    coalesce(v_dice,'?'),
    case when v_permit.mode='advantage' then 'Avantaj' when v_permit.mode='disadvantage' then 'Dezavantaj' else 'Normal' end,
    case when v_modifier>0 then ' · +'||v_modifier::text when v_modifier<0 then ' · '||v_modifier::text else '' end,
    v_total,
    v_permit.target_number
  );

  insert into public.dnd_messages(room_id,turn_no,player_id,kind,content,s02_receipt_id)
  values(v_room.id,v_room.turn_no,v_member,'roll',v_roll_content,v_receipt)
  on conflict (s02_receipt_id) where s02_receipt_id is not null do nothing;

  update gm_s02.receipts
     set consumed_at=coalesce(consumed_at,now())
   where id=v_receipt and member_id=v_member and room_id=v_room.id;

  return v_result||jsonb_build_object(
    'content',v_action_content,
    'roll_message_content',v_roll_content,
    'target_number',v_permit.target_number,
    'roll_kind',v_permit.roll_kind
  );
end
$function$;

revoke all on function public.s02_authorize_story_request(text,text,uuid,uuid,text,text,text,text,integer,text) from public, anon;
revoke all on function public.s02_roll_story_request(text,uuid,text) from public, anon;
grant execute on function public.s02_authorize_story_request(text,text,uuid,uuid,text,text,text,text,integer,text) to authenticated;
grant execute on function public.s02_roll_story_request(text,uuid,text) to authenticated;

comment on function public.s02_authorize_story_request(text,text,uuid,uuid,text,text,text,text,integer,text)
  is 'Creates an idempotent one-use S-02 permit for a GM-authored story roll request, including check kind and target number.';
comment on function public.s02_roll_story_request(text,uuid,text)
  is 'Lets an authenticated member roll only their own GM-authorized story roll, without manual permit or action-text entry.';

notify pgrst, 'reload schema';
