-- Data-free compatibility overlay based on the live S-01 schema inspected on 2026-12-22.
-- Run after s02/fixture.sql and before S-02 migrations.
-- It tightens the five S-01 tables to the live column/nullability/check/FK shape,
-- then installs the actual live S-01 snapshot/projection function bodies.
-- No production data or credentials are copied into this file.

\set ON_ERROR_STOP on

-- The live room table has a GM member pointer and creation timestamp.
alter table public.dnd_rooms
  add column if not exists gm_member_id uuid,
  add column if not exists created_at timestamptz not null default now();
alter table public.dnd_rooms alter column room_name set not null;
alter table public.dnd_rooms alter column turn_no set default 1;
alter table public.dnd_rooms alter column turn_no set not null;
alter table public.dnd_rooms alter column world_state set default '';
update public.dnd_rooms set world_state='' where world_state is null;
alter table public.dnd_rooms alter column world_state set not null;
alter table public.dnd_rooms alter column gm_memory set default '{}'::jsonb;
alter table public.dnd_rooms alter column gm_memory set not null;

-- Match production player constraints and cascading room ownership.
alter table public.dnd_players alter column room_id set not null;
alter table public.dnd_players alter column display_name set not null;
alter table public.dnd_players alter column role set default 'player';
alter table public.dnd_players alter column role set not null;
alter table public.dnd_players alter column character set default '{}'::jsonb;
alter table public.dnd_players alter column character set not null;
alter table public.dnd_players alter column created_at set default now();
alter table public.dnd_players alter column created_at set not null;
alter table public.dnd_players drop constraint if exists dnd_players_room_id_fkey;
alter table public.dnd_players drop constraint if exists dnd_players_role_check;
alter table public.dnd_players add constraint dnd_players_role_check
  check (role in ('gm','player'));
alter table public.dnd_players drop constraint if exists dnd_players_room_id_fkey;
alter table public.dnd_players add constraint dnd_players_room_id_fkey
  foreign key (room_id) references public.dnd_rooms(id) on delete cascade;

-- Match production message nullability, kind check and FK behavior.
alter table public.dnd_messages alter column room_id set not null;
alter table public.dnd_messages alter column turn_no set not null;
alter table public.dnd_messages alter column kind set not null;
alter table public.dnd_messages alter column content set not null;
alter table public.dnd_messages alter column created_at set default now();
alter table public.dnd_messages alter column created_at set not null;
alter table public.dnd_messages drop constraint if exists dnd_messages_room_id_fkey;
alter table public.dnd_messages drop constraint if exists dnd_messages_player_id_fkey;
alter table public.dnd_messages drop constraint if exists dnd_messages_kind_check;
alter table public.dnd_messages add constraint dnd_messages_kind_check
  check (kind in ('action','gm','roll','chat'));
alter table public.dnd_messages drop constraint if exists dnd_messages_room_id_fkey;
alter table public.dnd_messages add constraint dnd_messages_room_id_fkey
  foreign key (room_id) references public.dnd_rooms(id) on delete cascade;
alter table public.dnd_messages drop constraint if exists dnd_messages_player_id_fkey;
alter table public.dnd_messages add constraint dnd_messages_player_id_fkey
  foreign key (player_id) references public.dnd_players(id) on delete set null;

-- Match production atlas constraints and per-room key uniqueness.
alter table public.dnd_atlas_entries alter column room_id set not null;
alter table public.dnd_atlas_entries alter column entry_key set not null;
alter table public.dnd_atlas_entries alter column entry_type set not null;
alter table public.dnd_atlas_entries alter column name set not null;
alter table public.dnd_atlas_entries alter column summary set default '';
alter table public.dnd_atlas_entries alter column summary set not null;
alter table public.dnd_atlas_entries alter column details set default '';
alter table public.dnd_atlas_entries alter column details set not null;
alter table public.dnd_atlas_entries alter column status set default '';
alter table public.dnd_atlas_entries alter column status set not null;
alter table public.dnd_atlas_entries alter column updated_turn set default 0;
alter table public.dnd_atlas_entries alter column updated_turn set not null;
alter table public.dnd_atlas_entries alter column quotes set default '[]'::jsonb;
alter table public.dnd_atlas_entries alter column quotes set not null;
alter table public.dnd_atlas_entries alter column created_at set default now();
alter table public.dnd_atlas_entries alter column created_at set not null;
alter table public.dnd_atlas_entries alter column updated_at set default now();
alter table public.dnd_atlas_entries alter column updated_at set not null;
alter table public.dnd_atlas_entries drop constraint if exists dnd_atlas_entries_room_id_fkey;
alter table public.dnd_atlas_entries drop constraint if exists dnd_atlas_entries_entry_type_check;
alter table public.dnd_atlas_entries add constraint dnd_atlas_entries_entry_type_check
  check (entry_type in ('npc','place'));
alter table public.dnd_atlas_entries drop constraint if exists dnd_atlas_entries_key_format;
alter table public.dnd_atlas_entries add constraint dnd_atlas_entries_key_format
  check (entry_key ~ '^(npc|place):[a-z0-9]+(-[a-z0-9]+)*$');
alter table public.dnd_atlas_entries drop constraint if exists dnd_atlas_entries_name_length;
alter table public.dnd_atlas_entries add constraint dnd_atlas_entries_name_length
  check (char_length(name) between 1 and 80);
alter table public.dnd_atlas_entries drop constraint if exists dnd_atlas_entries_summary_length;
alter table public.dnd_atlas_entries add constraint dnd_atlas_entries_summary_length
  check (char_length(summary) <= 280);
alter table public.dnd_atlas_entries drop constraint if exists dnd_atlas_entries_details_length;
alter table public.dnd_atlas_entries add constraint dnd_atlas_entries_details_length
  check (char_length(details) <= 1200);
alter table public.dnd_atlas_entries drop constraint if exists dnd_atlas_entries_status_length;
alter table public.dnd_atlas_entries add constraint dnd_atlas_entries_status_length
  check (char_length(status) <= 100);
alter table public.dnd_atlas_entries drop constraint if exists dnd_atlas_entries_room_key;
alter table public.dnd_atlas_entries add constraint dnd_atlas_entries_room_key
  unique (room_id,entry_key);
alter table public.dnd_atlas_entries drop constraint if exists dnd_atlas_entries_room_id_fkey;
alter table public.dnd_atlas_entries add constraint dnd_atlas_entries_room_id_fkey
  foreign key (room_id) references public.dnd_rooms(id) on delete cascade;

-- Match production journal NOT NULL, key/type/length checks and unique key.
alter table public.dnd_campaign_journal alter column room_id set not null;
alter table public.dnd_campaign_journal alter column event_key set not null;
alter table public.dnd_campaign_journal alter column chapter_key set not null;
alter table public.dnd_campaign_journal alter column chapter_title set not null;
alter table public.dnd_campaign_journal alter column event_type set not null;
alter table public.dnd_campaign_journal alter column title set not null;
alter table public.dnd_campaign_journal alter column summary set not null;
alter table public.dnd_campaign_journal alter column details set default '';
alter table public.dnd_campaign_journal alter column details set not null;
alter table public.dnd_campaign_journal alter column turn_no set default 0;
alter table public.dnd_campaign_journal alter column turn_no set not null;
alter table public.dnd_campaign_journal alter column full_text set default '';
alter table public.dnd_campaign_journal alter column full_text set not null;
alter table public.dnd_campaign_journal alter column created_at set default now();
alter table public.dnd_campaign_journal alter column created_at set not null;
alter table public.dnd_campaign_journal alter column updated_at set default now();
alter table public.dnd_campaign_journal alter column updated_at set not null;
alter table public.dnd_campaign_journal drop constraint if exists dnd_campaign_journal_room_id_fkey;
alter table public.dnd_campaign_journal drop constraint if exists dnd_campaign_journal_event_key_format;
alter table public.dnd_campaign_journal add constraint dnd_campaign_journal_event_key_format
  check (event_key ~ '^[a-z0-9]+(-[a-z0-9]+)*$');
alter table public.dnd_campaign_journal drop constraint if exists dnd_campaign_journal_chapter_key_format;
alter table public.dnd_campaign_journal add constraint dnd_campaign_journal_chapter_key_format
  check (chapter_key ~ '^[a-z0-9]+(-[a-z0-9]+)*$');
alter table public.dnd_campaign_journal drop constraint if exists dnd_campaign_journal_event_type_check;
alter table public.dnd_campaign_journal add constraint dnd_campaign_journal_event_type_check
  check (event_type in ('battle','conversation','discovery','decision','development','other'));
alter table public.dnd_campaign_journal drop constraint if exists dnd_campaign_journal_lengths;
alter table public.dnd_campaign_journal add constraint dnd_campaign_journal_lengths
  check (char_length(chapter_title) between 1 and 100
     and char_length(title) between 1 and 90
     and char_length(summary) between 1 and 220
     and char_length(details) <= 500);
alter table public.dnd_campaign_journal drop constraint if exists dnd_campaign_journal_room_event;
alter table public.dnd_campaign_journal add constraint dnd_campaign_journal_room_event
  unique (room_id,event_key);
alter table public.dnd_campaign_journal drop constraint if exists dnd_campaign_journal_room_id_fkey;
alter table public.dnd_campaign_journal add constraint dnd_campaign_journal_room_id_fkey
  foreign key (room_id) references public.dnd_rooms(id) on delete cascade;

alter table public.dnd_rooms drop constraint if exists dnd_rooms_gm_member_fk;
alter table public.dnd_rooms add constraint dnd_rooms_gm_member_fk
  foreign key (gm_member_id) references public.dnd_players(id)
  deferrable initially deferred;

-- S-01 base snapshot function, copied from the live database definition.
create or replace function gm_private.get_snapshot_base_v1(p_room_code text,p_invite_key text)
returns jsonb language plpgsql security definer
set search_path to 'pg_catalog','public','gm_private'
as $function$
declare
  v_room public.dnd_rooms%rowtype;
  v_players jsonb;
  v_messages jsonb;
  v_atlas jsonb;
  v_journal jsonb;
begin
  select * into v_room from public.dnd_rooms
   where room_code=upper(btrim(p_room_code)) and invite_key=btrim(p_invite_key);
  if v_room.id is null then raise exception 'Oda bulunamadi veya davet anahtari hatali.'; end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id',p.id,'display_name',p.display_name,'role',p.role,
    'character',p.character,'created_at',p.created_at) order by p.created_at),'[]'::jsonb)
    into v_players from public.dnd_players p where p.room_id=v_room.id;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id',q.id,'turn_no',q.turn_no,'player_id',q.player_id,'kind',q.kind,
    'content',q.content,'created_at',q.created_at) order by q.id),'[]'::jsonb)
    into v_messages from (
      select * from public.dnd_messages where room_id=v_room.id order by id desc limit 80
    ) q;

  select coalesce(jsonb_agg(jsonb_build_object(
    'entry_key',a.entry_key,'entry_type',a.entry_type,'name',a.name,
    'summary',a.summary,'details',a.details,'status',a.status,
    'quotes',coalesce(a.quotes,'[]'::jsonb),'updated_turn',a.updated_turn)
    order by a.updated_at desc,a.name),'[]'::jsonb)
    into v_atlas from (
      select * from public.dnd_atlas_entries where room_id=v_room.id
      order by updated_at desc limit 100
    ) a;

  select coalesce(jsonb_agg(jsonb_build_object(
    'event_key',j.event_key,'chapter_key',j.chapter_key,'chapter_title',j.chapter_title,
    'event_type',j.event_type,'title',j.title,'summary',j.summary,'details',j.details,
    'source_message_id',j.source_message_id,'turn_no',j.turn_no,
    'created_at',j.created_at,'updated_at',j.updated_at)
    order by j.turn_no desc,j.updated_at desc),'[]'::jsonb)
    into v_journal from (
      select * from public.dnd_campaign_journal
       where room_id=v_room.id and source_message_id is null
         and event_key not like 'arsiv-gm-%'
         and turn_no>=greatest(0,coalesce(v_room.turn_no,0)-9)
         and turn_no<=coalesce(v_room.turn_no,0)
       order by turn_no desc,updated_at desc limit 30
    ) j;

  return jsonb_build_object(
    'room',jsonb_build_object('id',v_room.id,'room_code',v_room.room_code,
      'room_name',v_room.room_name,'turn_no',v_room.turn_no,
      'world_state',v_room.world_state,'gm_memory',coalesce(v_room.gm_memory,'{}'::jsonb),
      'created_at',v_room.created_at),
    'players',v_players,'messages',v_messages,'atlas',v_atlas,'journal',v_journal
  );
end;
$function$;

-- S-01 public projection function, copied from the live database definition.
create or replace function gm_private.project_public_state_v1(p_memory jsonb)
returns jsonb language plpgsql immutable set search_path to 'pg_catalog'
as $function$
declare
  v_memory jsonb:=case when jsonb_typeof(p_memory)='object' then p_memory else '{}'::jsonb end;
  v_quests jsonb:='[]'::jsonb; v_q jsonb; v_step jsonb; v_steps jsonb; v_rewards jsonb;
  v_combat_src jsonb; v_raw_order jsonb:='[]'::jsonb; v_order jsonb:='[]'::jsonb; v_item jsonb;
  v_bonus jsonb:='[]'::jsonb; v_reaction jsonb:=null; v_reaction_src jsonb;
  v_reaction_options jsonb:='[]'::jsonb;
  v_actor_type text; v_actor_id text; v_actor_name text; v_roll integer; v_mod integer; v_total integer;
  v_raw_turn_index integer:=0; v_current_actor_id text; v_current_actor_name text;
  v_visible_turn_index integer:=null; v_visible_count integer:=0; v_active boolean:=false;
  v_round integer:=0; v_turn_id text:=''; v_game_time numeric:=0;
begin
  if jsonb_typeof(v_memory->'quests')='array' then
    for v_q in select value from jsonb_array_elements(v_memory->'quests') as q(value)
    loop
      if v_q->>'scope' is distinct from 'party' then continue; end if;
      v_steps:='[]'::jsonb;
      if jsonb_typeof(v_q->'steps')='array' then
        for v_step in select value from jsonb_array_elements(v_q->'steps') as s(value)
        loop
          v_steps:=v_steps||jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
            'id',v_step->'id','title',v_step->'title',
            'description',coalesce(v_step->'description',v_step->'summary',v_step->'objective'),
            'status',v_step->'status',
            'progress_current',coalesce(v_step->'progress_current',v_step->'current',v_step #> '{progress,current}'),
            'progress_target',coalesce(v_step->'progress_target',v_step->'target',v_step #> '{progress,target}'),
            'progress_label',coalesce(v_step->'progress_label',v_step->'counter_label'),
            'xp_reward',coalesce(v_step->'xp_reward',v_step->'xpReward'),
            'reward_claimed_player_ids',case when jsonb_typeof(v_step->'reward_claimed_player_ids')='array'
              then v_step->'reward_claimed_player_ids' else '[]'::jsonb end
          )));
        end loop;
      end if;
      v_rewards:=jsonb_strip_nulls(jsonb_build_object(
        'xp',v_q #> '{rewards,xp}','gold',v_q #> '{rewards,gold}',
        'items',case when jsonb_typeof(v_q #> '{rewards,items}')='array' then v_q #> '{rewards,items}' else null end
      ));
      v_quests:=v_quests||jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
        'id',coalesce(v_q->'id',v_q->'key',v_q->'quest_id'),
        'title',coalesce(v_q->'title',v_q->'name'),
        'description',coalesce(v_q->'description',v_q->'summary',v_q->'goal'),
        'scope','party','status',coalesce(v_q->'status',v_q->'state'),
        'issuer_name',coalesce(v_q->'issuer_name',v_q->'giver_name'),
        'issuer_location',coalesce(v_q->'issuer_location',v_q->'giver_location'),
        'target_location',coalesce(v_q->'target_location',v_q->'destination',v_q->'location'),
        'participant_player_ids',case when jsonb_typeof(v_q->'participant_player_ids')='array'
          then v_q->'participant_player_ids' else '[]'::jsonb end,
        'active_step_id',coalesce(v_q->'active_step_id',v_q->'current_step_id'),
        'created_turn',coalesce(v_q->'created_turn',v_q->'createdTurn'),
        'steps',v_steps,'rewards',v_rewards,
        'reward_claimed_player_ids',case when jsonb_typeof(v_q->'reward_claimed_player_ids')='array'
          then v_q->'reward_claimed_player_ids' else '[]'::jsonb end
      )));
    end loop;
  end if;

  v_combat_src:=v_memory->'combat';
  if jsonb_typeof(v_combat_src)='object' and v_combat_src->>'active'='true' then
    if jsonb_typeof(v_combat_src->'order')='array' then v_raw_order:=v_combat_src->'order'; end if;
    if coalesce(v_combat_src->>'turnIndex','') ~ '^[0-9]+$' then
      v_raw_turn_index:=(v_combat_src->>'turnIndex')::integer;
    end if;
    v_current_actor_id:=nullif(btrim(coalesce(v_combat_src->>'currentActorId',
      v_raw_order->v_raw_turn_index->>'actorId','')),'');
    v_turn_id:=coalesce(v_combat_src->>'turnId','');
    if coalesce(v_combat_src->>'round','') ~ '^[0-9]+$' then
      v_round:=greatest(1,(v_combat_src->>'round')::integer);
    else v_round:=1; end if;

    for v_item in select value from jsonb_array_elements(v_raw_order) as x(value)
    loop
      v_actor_type:=v_item->>'actorType';
      v_actor_id:=nullif(btrim(coalesce(v_item->>'actorId','')),'');
      v_actor_name:=nullif(btrim(coalesce(v_item->>'actorName','')),'');
      if v_actor_id is null or v_actor_name is null then continue; end if;
      if not (v_actor_type='player' or (v_actor_type='npc' and v_item->>'awareOfParty'='true')) then continue; end if;
      v_roll:=case when coalesce(v_item->>'initiativeRoll','') ~ '^-?[0-9]+$'
        then (v_item->>'initiativeRoll')::integer else null end;
      v_mod:=case when coalesce(v_item->>'initiativeModifier','') ~ '^-?[0-9]+$'
        then (v_item->>'initiativeModifier')::integer else null end;
      v_total:=case
        when coalesce(v_item->>'initiativeTotal','') ~ '^-?[0-9]+$' then (v_item->>'initiativeTotal')::integer
        when v_roll is not null and v_mod is not null then v_roll+v_mod else null end;
      v_order:=v_order||jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
        'actorId',v_actor_id,'actorName',v_actor_name,'actorType',v_actor_type,
        'awareOfParty',true,
        'hostileToParty',case when v_actor_type='npc' and v_item->>'hostileToParty'='true' then true else null end,
        'initiativeTotal',v_total
      )));
      if v_actor_id=v_current_actor_id then
        v_visible_turn_index:=v_visible_count; v_current_actor_name:=v_actor_name;
      end if;
      v_visible_count:=v_visible_count+1;
    end loop;

    if v_visible_count>0 and v_visible_turn_index is not null then v_active:=true; end if;
    if v_active then
      select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
        'playerId',b->'playerId','actionId',b->'actionId','id',b->'id',
        'label',b->'label','prompt',b->'prompt','source',b->'source'
      )) order by ord),'[]'::jsonb)
        into v_bonus
        from jsonb_array_elements(case when jsonb_typeof(v_combat_src->'bonusOptions')='array'
          then v_combat_src->'bonusOptions' else '[]'::jsonb end) with ordinality as x(b,ord);

      v_reaction_src:=v_combat_src->'reactionWindow';
      if jsonb_typeof(v_reaction_src)='object' then
        select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
          'id',o->'id','label',o->'label','prompt',o->'prompt','kind',o->'kind','spellId',o->'spellId'
        )) order by ord),'[]'::jsonb)
          into v_reaction_options
          from jsonb_array_elements(case when jsonb_typeof(v_reaction_src->'options')='array'
            then v_reaction_src->'options' else '[]'::jsonb end) with ordinality as x(o,ord);

        if jsonb_typeof(v_reaction_src->'playerId')='string'
           and btrim(coalesce(v_reaction_src->>'trigger',''))<>'' and jsonb_array_length(v_reaction_options)>0 then
          v_reaction:=jsonb_strip_nulls(jsonb_build_object(
            'id',v_reaction_src->'id','playerId',v_reaction_src->'playerId',
            'trigger',v_reaction_src->'trigger','options',v_reaction_options
          ));
        end if;
      end if;
    end if;
  end if;

  if coalesce(v_memory->>'game_time_seconds','') ~ '^[0-9]+([.][0-9]+)?$' then
    v_game_time:=(v_memory->>'game_time_seconds')::numeric;
  end if;

  return jsonb_build_object(
    'game_time_seconds',v_game_time,'quests',v_quests,
    'combat',case when v_active then jsonb_build_object(
      'active',true,'round',v_round,'order',v_order,'turnIndex',v_visible_turn_index,
      'currentActorId',v_current_actor_id,'currentActorName',v_current_actor_name,
      'turnId',v_turn_id,'bonusOptions',v_bonus,'reactionWindow',v_reaction
    ) else jsonb_build_object(
      'active',false,'round',0,'order','[]'::jsonb,'turnIndex',0,
      'currentActorId','','currentActorName','','turnId',v_turn_id,
      'bonusOptions','[]'::jsonb,'reactionWindow',null
    ) end
  );
end;
$function$;

-- Public S-01 snapshot is a safe projection of the private base snapshot.
create or replace function public.dnd_get_player_snapshot_v1(p_room_code text,p_invite_key text)
returns jsonb language plpgsql security definer
set search_path to 'pg_catalog','public','gm_private'
as $function$
declare
  v_snapshot jsonb; v_memory jsonb; v_room jsonb; v_revision integer:=0;
begin
  v_snapshot:=gm_private.get_snapshot_base_v1(p_room_code,p_invite_key);
  v_memory:=v_snapshot #> '{room,gm_memory}';
  if jsonb_typeof(v_memory) is distinct from 'object' then v_memory:='{}'::jsonb; end if;
  if coalesce(v_memory->>'revision','') ~ '^[0-9]+$' then
    v_revision:=(v_memory->>'revision')::integer;
  end if;
  v_room:=(v_snapshot->'room'-'gm_memory')||jsonb_build_object(
    'memory_revision',v_revision,'public_state',gm_private.project_public_state_v1(v_memory)
  );
  return jsonb_set(v_snapshot,'{room}',v_room,true);
end;
$function$;

