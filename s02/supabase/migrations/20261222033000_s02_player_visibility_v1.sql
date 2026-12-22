-- S-02 Player Visibility Layer v1
-- Apply after 20261222003924_s02_identity.sql and 20261222010458_s02_approval_receipts.sql.
-- This migration does not change the S-02 identity model. It adds server-side
-- allow-list projection for per-player/private content.
begin;

-- GM narration is public to the party by default. Atlas and journal content
-- are private until explicitly published or assigned to one player.
alter table public.dnd_messages
  add column if not exists visibility text not null default 'party',
  add column if not exists recipient_player_id uuid references public.dnd_players(id) on delete cascade;

alter table public.dnd_atlas_entries
  add column if not exists visibility text not null default 'gm_only',
  add column if not exists owner_player_id uuid references public.dnd_players(id) on delete cascade,
  add column if not exists published_at timestamptz;

alter table public.dnd_campaign_journal
  add column if not exists visibility text not null default 'gm_only',
  add column if not exists owner_player_id uuid references public.dnd_players(id) on delete cascade,
  add column if not exists published_at timestamptz;

alter table public.dnd_rooms
  add column if not exists public_world_state text;

do $$
begin
  if not exists (select 1 from pg_constraint where conrelid='public.dnd_messages'::regclass and conname='dnd_messages_visibility_v1_check') then
    alter table public.dnd_messages add constraint dnd_messages_visibility_v1_check
      check (visibility in ('party','owner','gm_only')) not valid;
  end if;
  if not exists (select 1 from pg_constraint where conrelid='public.dnd_messages'::regclass and conname='dnd_messages_owner_visibility_v1_check') then
    alter table public.dnd_messages add constraint dnd_messages_owner_visibility_v1_check
      check (visibility <> 'owner' or recipient_player_id is not null) not valid;
  end if;
  if not exists (select 1 from pg_constraint where conrelid='public.dnd_atlas_entries'::regclass and conname='dnd_atlas_visibility_v1_check') then
    alter table public.dnd_atlas_entries add constraint dnd_atlas_visibility_v1_check
      check (visibility in ('party','owner','gm_only')) not valid;
  end if;
  if not exists (select 1 from pg_constraint where conrelid='public.dnd_atlas_entries'::regclass and conname='dnd_atlas_owner_visibility_v1_check') then
    alter table public.dnd_atlas_entries add constraint dnd_atlas_owner_visibility_v1_check
      check (visibility <> 'owner' or owner_player_id is not null) not valid;
  end if;
  if not exists (select 1 from pg_constraint where conrelid='public.dnd_campaign_journal'::regclass and conname='dnd_journal_visibility_v1_check') then
    alter table public.dnd_campaign_journal add constraint dnd_journal_visibility_v1_check
      check (visibility in ('party','owner','gm_only')) not valid;
  end if;
  if not exists (select 1 from pg_constraint where conrelid='public.dnd_campaign_journal'::regclass and conname='dnd_journal_owner_visibility_v1_check') then
    alter table public.dnd_campaign_journal add constraint dnd_journal_owner_visibility_v1_check
      check (visibility <> 'owner' or owner_player_id is not null) not valid;
  end if;
end $$;

alter table public.dnd_messages validate constraint dnd_messages_visibility_v1_check;
alter table public.dnd_messages validate constraint dnd_messages_owner_visibility_v1_check;
alter table public.dnd_atlas_entries validate constraint dnd_atlas_visibility_v1_check;
alter table public.dnd_atlas_entries validate constraint dnd_atlas_owner_visibility_v1_check;
alter table public.dnd_campaign_journal validate constraint dnd_journal_visibility_v1_check;
alter table public.dnd_campaign_journal validate constraint dnd_journal_owner_visibility_v1_check;

create index if not exists dnd_messages_room_visibility_v1_idx
  on public.dnd_messages(room_id,visibility,recipient_player_id,id desc);
create index if not exists dnd_atlas_room_visibility_v1_idx
  on public.dnd_atlas_entries(room_id,visibility,owner_player_id,updated_at desc);
create index if not exists dnd_journal_room_visibility_v1_idx
  on public.dnd_campaign_journal(room_id,visibility,owner_player_id,turn_no desc);

-- Only source-linked journal rows whose exact source is a party-visible GM
-- message are backfilled as party-visible. Source-less legacy rows stay gm_only.
update public.dnd_campaign_journal j
   set visibility='party',
       published_at=coalesce(j.published_at, m.created_at, now())
  from public.dnd_messages m
 where j.room_id=m.room_id
   and j.source_message_id=m.id::text
   and m.kind='gm'
   and m.visibility='party'
   and coalesce(j.full_text,'')<>''
   and j.full_text=m.content;

-- Per-player quest projection. It emits only an allow-list of fields and only
-- when scope=personal and owner_player_id is the authenticated member.
create or replace function gm_private.project_personal_quests_v1(p_memory jsonb,p_player_id uuid)
returns jsonb
language plpgsql
immutable
set search_path=pg_catalog
as $function$
declare
  v_result jsonb := '[]'::jsonb;
  v_q jsonb;
  v_step jsonb;
  v_steps jsonb;
  v_rewards jsonb;
begin
  if p_player_id is null or jsonb_typeof(p_memory->'quests') is distinct from 'array' then
    return v_result;
  end if;

  for v_q in select value from jsonb_array_elements(p_memory->'quests') as q(value)
  loop
    if v_q->>'scope' is distinct from 'personal'
       or v_q->>'owner_player_id' is distinct from p_player_id::text then
      continue;
    end if;

    v_steps := '[]'::jsonb;
    if jsonb_typeof(v_q->'steps')='array' then
      for v_step in select value from jsonb_array_elements(v_q->'steps') as s(value)
      loop
        v_steps := v_steps || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
          'id',v_step->'id',
          'title',v_step->'title',
          'description',coalesce(v_step->'description',v_step->'summary',v_step->'objective'),
          'status',v_step->'status',
          'progress_current',coalesce(v_step->'progress_current',v_step->'current',v_step #> '{progress,current}'),
          'progress_target',coalesce(v_step->'progress_target',v_step->'target',v_step #> '{progress,target}'),
          'progress_label',coalesce(v_step->'progress_label',v_step->'counter_label'),
          'xp_reward',coalesce(v_step->'xp_reward',v_step->'xpReward')
        )));
      end loop;
    end if;

    v_rewards := jsonb_strip_nulls(jsonb_build_object(
      'xp',v_q #> '{rewards,xp}',
      'gold',v_q #> '{rewards,gold}',
      'items',case when jsonb_typeof(v_q #> '{rewards,items}')='array' then v_q #> '{rewards,items}' else null end
    ));

    v_result := v_result || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
      'id',coalesce(v_q->'id',v_q->'key',v_q->'quest_id'),
      'title',coalesce(v_q->'title',v_q->'name'),
      'description',coalesce(v_q->'description',v_q->'summary',v_q->'goal'),
      'scope','personal',
      'status',coalesce(v_q->'status',v_q->'state'),
      'issuer_name',v_q->'issuer_name',
      'issuer_location',v_q->'issuer_location',
      'target_location',coalesce(v_q->'target_location',v_q->'destination',v_q->'location'),
      'participant_player_ids',jsonb_build_array(p_player_id::text),
      'active_step_id',coalesce(v_q->'active_step_id',v_q->'current_step_id'),
      'created_turn',coalesce(v_q->'created_turn',v_q->'createdTurn'),
      'steps',v_steps,
      'rewards',v_rewards,
      'reward_claimed_player_ids',jsonb_build_array(p_player_id::text)
    )));
  end loop;

  return v_result;
end;
$function$;

create or replace function public.s02_snapshot(p_code text,p_invite text)
returns jsonb
language plpgsql
security definer
set search_path=pg_catalog
as $function$
declare
  v_room public.dnd_rooms%rowtype;
  v_member uuid;
  v_snapshot jsonb;
  v_out jsonb;
  v_players jsonb;
  v_messages jsonb;
  v_atlas jsonb;
  v_journal jsonb;
  v_public_state jsonb;
  v_combat jsonb;
  v_personal_quests jsonb;
begin
  select * into v_room
    from public.dnd_rooms
   where room_code=upper(trim(p_code))
     and invite_key=trim(p_invite);

  if v_room.id is null then raise exception 'Oda veya davet anahtarı doğrulanamadı'; end if;
  v_member:=gm_s02.member(v_room.id);

  v_snapshot:=public.dnd_get_player_snapshot_v1(p_code,p_invite);
  if v_snapshot is null or jsonb_typeof(v_snapshot->'room') is distinct from 'object' then
    raise exception 'Güvenli oyuncu snapshot oluşturulamadı';
  end if;

  select coalesce(jsonb_agg(
    case when p->>'id'=v_member::text then p
         else jsonb_build_object('id',p->'id','display_name',p->'display_name','role',p->'role') end
  ),'[]'::jsonb)
    into v_players
    from jsonb_array_elements(coalesce(v_snapshot->'players','[]'::jsonb)) p;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id',m.id,
    'turn_no',m.turn_no,
    'player_id',m.player_id,
    'kind',m.kind,
    'content',m.content,
    'created_at',m.created_at
  ) order by m.id),'[]'::jsonb)
    into v_messages
    from (
      select * from public.dnd_messages
       where room_id=v_room.id
         and (visibility='party' or (visibility='owner' and recipient_player_id=v_member))
       order by id desc
       limit 80
    ) m;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id',a.id,
    'entry_key',a.entry_key,
    'entry_type',a.entry_type,
    'name',a.name,
    'summary',a.summary,
    'details',a.details,
    'status',a.status,
    'quotes',coalesce(a.quotes,'[]'::jsonb),
    'updated_turn',a.updated_turn
  ) order by a.updated_at desc,a.name),'[]'::jsonb)
    into v_atlas
    from (
      select * from public.dnd_atlas_entries
       where room_id=v_room.id
         and ((visibility='party' and published_at is not null)
           or (visibility='owner' and owner_player_id=v_member))
       order by updated_at desc
       limit 100
    ) a;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id',j.id,
    'event_key',j.event_key,
    'chapter_key',j.chapter_key,
    'chapter_title',j.chapter_title,
    'event_type',j.event_type,
    'title',j.title,
    'summary',j.summary,
    'details',j.details,
    'source_message_id',j.source_message_id,
    'turn_no',j.turn_no,
    'created_at',j.created_at,
    'updated_at',j.updated_at
  ) order by j.turn_no desc,j.updated_at desc),'[]'::jsonb)
    into v_journal
    from (
      select * from public.dnd_campaign_journal
       where room_id=v_room.id
         and source_message_id is null
         and turn_no>=greatest(0,coalesce(v_room.turn_no,0)-9)
         and turn_no<=coalesce(v_room.turn_no,0)
         and ((visibility='party' and published_at is not null)
           or (visibility='owner' and owner_player_id=v_member))
       order by turn_no desc,updated_at desc
       limit 30
    ) j;

  v_out:=jsonb_set(v_snapshot,'{players}',v_players,true);
  v_out:=jsonb_set(v_out,'{messages}',v_messages,true);
  v_out:=jsonb_set(v_out,'{atlas}',v_atlas,true);
  v_out:=jsonb_set(v_out,'{journal}',v_journal,true);

  -- Never return raw world_state to a player. GM must explicitly publish a
  -- separate public summary using s02_publish_world_state.
  v_out:=jsonb_set(
    v_out,
    '{room}',
    (coalesce(v_snapshot->'room','{}'::jsonb)-'gm_memory')
      || jsonb_build_object('world_state',coalesce(v_room.public_world_state,'')),
    true
  );

  v_public_state:=coalesce(v_snapshot #> '{room,public_state}','{}'::jsonb);
  v_personal_quests:=gm_private.project_personal_quests_v1(coalesce(v_room.gm_memory,'{}'::jsonb),v_member);
  v_public_state:=jsonb_set(
    v_public_state,
    '{quests}',
    coalesce(v_public_state->'quests','[]'::jsonb)||v_personal_quests,
    true
  );

  v_combat:=v_public_state->'combat';
  if jsonb_typeof(v_combat)='object' then
    v_combat:=jsonb_set(
      v_combat,
      '{bonusOptions}',
      coalesce((
        select jsonb_agg(opt)
          from jsonb_array_elements(case when jsonb_typeof(v_combat->'bonusOptions')='array'
                                          then v_combat->'bonusOptions' else '[]'::jsonb end) opt
         where opt->>'playerId'=v_member::text
      ),'[]'::jsonb),
      true
    );
    v_combat:=jsonb_set(
      v_combat,
      '{reactionWindow}',
      case when v_combat #>> '{reactionWindow,playerId}'=v_member::text
           then v_combat->'reactionWindow' else 'null'::jsonb end,
      true
    );
    v_public_state:=jsonb_set(v_public_state,'{combat}',v_combat,true);
  end if;

  v_out:=jsonb_set(v_out,'{room,public_state}',v_public_state,true);
  return v_out||jsonb_build_object('member_id',v_member);
end;
$function$;

create or replace function public.s02_journal(p_code text,p_invite text,p_source text)
returns jsonb
language plpgsql
security definer
set search_path=pg_catalog
as $function$
declare
  v_room public.dnd_rooms%rowtype;
  v_member uuid;
begin
  select * into v_room
    from public.dnd_rooms
   where room_code=upper(trim(p_code))
     and invite_key=trim(p_invite);
  if v_room.id is null then raise exception 'Oda veya davet anahtarı doğrulanamadı'; end if;
  v_member:=gm_s02.member(v_room.id);

  if not exists(
    select 1
      from public.dnd_campaign_journal j
      join public.dnd_messages m
        on m.room_id=j.room_id
       and m.id::text=j.source_message_id
       and m.kind='gm'
       and m.content=j.full_text
     where j.room_id=v_room.id
       and j.source_message_id=trim(p_source)
       and j.full_text<>''
       and (
         (j.visibility='party' and j.published_at is not null and m.visibility='party')
         or (j.visibility='owner' and j.owner_player_id=v_member)
       )
  ) then
    raise exception 'Arşiv kaydı bulunamadı veya bu oyuncuya açık değil';
  end if;

  return public.dnd_get_journal_archive(p_code,p_invite,p_source);
end;
$function$;

-- GM-only control plane for deliberate publication. The caller still has to
-- pass the room GM key; client-supplied player IDs never grant publication.
create or replace function public.s02_set_content_visibility(
  p_code text,p_gm_key text,p_kind text,p_record_id text,p_visibility text,p_owner_player_id uuid default null
)
returns boolean
language plpgsql
security definer
set search_path=pg_catalog
as $function$
declare
  v_room_id uuid:=gm_s02.gm(p_code,p_gm_key);
  v_count integer:=0;
begin
  if p_kind is null or p_visibility is null
     or p_kind not in ('message','atlas','journal')
     or p_visibility not in ('party','owner','gm_only')
     or coalesce(trim(p_record_id),'')='' then
    raise exception 'Görünürlük değişikliği geçersiz';
  end if;

  if p_visibility='owner' and not exists(
    select 1 from public.dnd_players p
     where p.id=p_owner_player_id and p.room_id=v_room_id and p.role='player'
  ) then
    raise exception 'Özel içeriğin sahibi bu odanın oyuncusu değil';
  end if;

  if p_kind='message' then
    update public.dnd_messages
       set visibility=p_visibility,
           recipient_player_id=case when p_visibility='owner' then p_owner_player_id else null end
     where room_id=v_room_id and id::text=p_record_id;
    get diagnostics v_count=row_count;
  elsif p_kind='atlas' then
    update public.dnd_atlas_entries
       set visibility=p_visibility,
           owner_player_id=case when p_visibility='owner' then p_owner_player_id else null end,
           published_at=case when p_visibility='party' then now() else null end
     where room_id=v_room_id and (id::text=p_record_id or entry_key=p_record_id);
    get diagnostics v_count=row_count;
  else
    update public.dnd_campaign_journal
       set visibility=p_visibility,
           owner_player_id=case when p_visibility='owner' then p_owner_player_id else null end,
           published_at=case when p_visibility='party' then now() else null end
     where room_id=v_room_id and (id::text=p_record_id or event_key=p_record_id);
    get diagnostics v_count=row_count;
  end if;

  if v_count<>1 then raise exception 'İçerik kaydı bulunamadı'; end if;
  return true;
end;
$function$;

create or replace function public.s02_publish_world_state(p_code text,p_gm_key text,p_public_world_state text)
returns boolean
language plpgsql
security definer
set search_path=pg_catalog
as $function$
declare v_room_id uuid:=gm_s02.gm(p_code,p_gm_key);
begin
  if length(coalesce(p_public_world_state,''))>8000 then
    raise exception 'Yayımlanacak dünya özeti 8000 karakteri aşamaz';
  end if;
  update public.dnd_rooms
     set public_world_state=nullif(trim(coalesce(p_public_world_state,'')),'')
   where id=v_room_id;
  return true;
end;
$function$;


-- GM-only visibility inventory for the standalone publication panel.
-- Deliberately returns metadata, not the full archived narration text.
create or replace function public.s02_gm_visibility_content(p_code text,p_gm_key text)
returns jsonb
language plpgsql
security definer
set search_path=pg_catalog
as $function$
declare
  v_room_id uuid:=gm_s02.gm(p_code,p_gm_key);
  v_messages jsonb;
  v_atlas jsonb;
  v_journal jsonb;
  v_players jsonb;
  v_public_world_state text;
begin
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',m.id::text,'key',m.kind||':'||m.id::text,'name',coalesce(m.kind,'message')||' · '||left(m.content,100),
    'summary',left(m.content,240),'kind',m.kind,'turn_no',m.turn_no,
    'visibility',m.visibility,'owner_player_id',m.recipient_player_id
  ) order by m.id desc),'[]'::jsonb)
  into v_messages
  from (
    select * from public.dnd_messages
     where room_id=v_room_id
     order by id desc
     limit 100
  ) m;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id',a.id::text,'key',a.entry_key,'name',a.name,'entry_type',a.entry_type,
    'summary',a.summary,'visibility',a.visibility,'owner_player_id',a.owner_player_id,
    'published_at',a.published_at,'updated_turn',a.updated_turn
  ) order by a.updated_at desc,a.name),'[]'::jsonb)
  into v_atlas
  from public.dnd_atlas_entries a
  where a.room_id=v_room_id;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id',j.id::text,'key',j.event_key,'name',j.title,'chapter_title',j.chapter_title,
    'event_type',j.event_type,'summary',j.summary,'visibility',j.visibility,
    'owner_player_id',j.owner_player_id,'published_at',j.published_at,
    'turn_no',j.turn_no,'has_archive',j.source_message_id is not null
  ) order by j.turn_no desc,j.updated_at desc),'[]'::jsonb)
  into v_journal
  from public.dnd_campaign_journal j
  where j.room_id=v_room_id;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id',p.id::text,'display_name',p.display_name
  ) order by p.created_at,p.display_name),'[]'::jsonb)
  into v_players
  from public.dnd_players p
  where p.room_id=v_room_id and p.role='player';

  select r.public_world_state into v_public_world_state
  from public.dnd_rooms r where r.id=v_room_id;

  return jsonb_build_object(
    'messages',v_messages,
    'atlas',v_atlas,
    'journal',v_journal,
    'players',v_players,
    'public_world_state',coalesce(v_public_world_state,'')
  );
end;
$function$;


revoke all on function gm_private.project_personal_quests_v1(jsonb,uuid) from public,anon,authenticated;
revoke all on function public.s02_journal(text,text,text) from public,anon;
grant execute on function public.s02_journal(text,text,text) to authenticated;
revoke all on function public.s02_set_content_visibility(text,text,text,text,text,uuid) from public,anon;
revoke all on function public.s02_publish_world_state(text,text,text) from public,anon;
revoke all on function public.s02_gm_visibility_content(text,text) from public,anon;
grant execute on function public.s02_set_content_visibility(text,text,text,text,text,uuid) to authenticated;
grant execute on function public.s02_publish_world_state(text,text,text) to authenticated;
grant execute on function public.s02_gm_visibility_content(text,text) to authenticated;

commit;
