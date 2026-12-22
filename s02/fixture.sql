-- S-02 test baseline: read-only schema/function contract captured from live S-01.
-- Source: production PostgreSQL 17.x, S-01 migration history:
-- 20261221232944, 20261221233043, 20261221233319.
-- No production rows, room credentials, or player data are copied.
-- The S-01 snapshot/projector/archive functions below are the exact live definitions.
-- Out-of-scope helpers used by S-02's broader test suite are explicitly marked test stubs.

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

-- Relevant production table contracts (columns, nullability, checks and unique keys).
create table public.dnd_rooms(
  id uuid primary key default gen_random_uuid(),
  room_code text not null unique,
  invite_key text not null,
  gm_key text not null,
  room_name text not null,
  gm_member_id uuid,
  turn_no integer not null default 1,
  world_state text not null default '',
  created_at timestamptz not null default now(),
  gm_memory jsonb not null default '{}'::jsonb
);

create table public.dnd_players(
  id uuid primary key default gen_random_uuid(),
  room_id uuid not null references public.dnd_rooms(id) on delete cascade,
  display_name text not null,
  role text not null default 'player' check (role in ('gm','player')),
  character jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
alter table public.dnd_rooms
  add constraint dnd_rooms_gm_member_fk
  foreign key (gm_member_id) references public.dnd_players(id)
  deferrable initially deferred;

create table public.dnd_messages(
  id bigint generated always as identity primary key,
  room_id uuid not null references public.dnd_rooms(id) on delete cascade,
  turn_no integer not null,
  player_id uuid references public.dnd_players(id) on delete set null,
  kind text not null check (kind in ('action','gm','roll','chat')),
  content text not null,
  created_at timestamptz not null default now()
);
create index dnd_messages_room_idx on public.dnd_messages(room_id,id desc);

create table public.dnd_atlas_entries(
  id uuid primary key default gen_random_uuid(),
  room_id uuid not null references public.dnd_rooms(id) on delete cascade,
  entry_key text not null check (entry_key ~ '^(npc|place):[a-z0-9]+(-[a-z0-9]+)*$'),
  entry_type text not null check (entry_type in ('npc','place')),
  name text not null check (char_length(name) between 1 and 80),
  summary text not null default '' check (char_length(summary)<=280),
  details text not null default '' check (char_length(details)<=1200),
  status text not null default '' check (char_length(status)<=100),
  updated_turn integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  quotes jsonb not null default '[]'::jsonb,
  unique(room_id,entry_key)
);
create index dnd_atlas_entries_room_updated_idx
  on public.dnd_atlas_entries(room_id,updated_at desc);

create table public.dnd_campaign_journal(
  id uuid primary key default gen_random_uuid(),
  room_id uuid not null references public.dnd_rooms(id) on delete cascade,
  event_key text not null check (event_key ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  chapter_key text not null check (chapter_key ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  chapter_title text not null,
  event_type text not null check (event_type in ('battle','conversation','discovery','decision','development','other')),
  title text not null,
  summary text not null,
  details text not null default '',
  turn_no integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  source_message_id text,
  full_text text not null default '',
  check (
    char_length(chapter_title) between 1 and 100
    and char_length(title) between 1 and 90
    and char_length(summary) between 1 and 220
    and char_length(details)<=500
  ),
  unique(room_id,event_key)
);
create unique index dnd_campaign_journal_source_message_uidx
  on public.dnd_campaign_journal(room_id,source_message_id)
  where source_message_id is not null;
create index dnd_campaign_journal_room_turn_idx
  on public.dnd_campaign_journal(room_id,turn_no desc,updated_at desc);

-- Remaining live S-01 query indexes for player ordering and text search.
create index dnd_players_room_idx
  on public.dnd_players(room_id,created_at);
create index dnd_messages_content_gin_a1634
  on public.dnd_messages using gin(to_tsvector('simple'::regconfig,content));
create index dnd_campaign_journal_fulltext_gin_a1634
  on public.dnd_campaign_journal using gin(
    to_tsvector('simple'::regconfig,
      ((((((coalesce(title,''::text)||' '::text)||coalesce(summary,''::text))||' '::text)
        ||coalesce(details,''::text))||' '::text)||coalesce(full_text,''::text))
    )
  );
create index dnd_campaign_journal_room_curated_recent_idx
  on public.dnd_campaign_journal(room_id,turn_no desc,updated_at desc)
  where source_message_id is null;

create table public.dnd_character_libraries(
  owner_key_hash text primary key check (owner_key_hash ~ '^[a-f0-9]{64}$'),
  characters jsonb not null default '[]'::jsonb
    check (jsonb_typeof(characters)='array' and jsonb_array_length(characters)<=3),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Production enables RLS on these tables and has no client-facing table policies.
alter table public.dnd_rooms enable row level security;
alter table public.dnd_players enable row level security;
alter table public.dnd_messages enable row level security;
alter table public.dnd_atlas_entries enable row level security;
alter table public.dnd_campaign_journal enable row level security;
alter table public.dnd_character_libraries enable row level security;

-- Exact production S-01 baseline functions.
CREATE OR REPLACE FUNCTION gm_private.get_snapshot_base_v1(p_room_code text, p_invite_key text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'gm_private'
AS $function$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_players jsonb;
  v_messages jsonb;
  v_atlas jsonb;
  v_journal jsonb;
BEGIN
  SELECT * INTO v_room
  FROM public.dnd_rooms
  WHERE room_code = UPPER(BTRIM(p_room_code))
    AND invite_key = BTRIM(p_invite_key);

  IF v_room.id IS NULL THEN
    RAISE EXCEPTION 'Oda bulunamadi veya davet anahtari hatali.';
  END IF;

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'id', p.id,
    'display_name', p.display_name,
    'role', p.role,
    'character', p.character,
    'created_at', p.created_at
  ) ORDER BY p.created_at), '[]'::jsonb)
  INTO v_players
  FROM public.dnd_players p
  WHERE p.room_id = v_room.id;

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'id', q.id,
    'turn_no', q.turn_no,
    'player_id', q.player_id,
    'kind', q.kind,
    'content', q.content,
    'created_at', q.created_at
  ) ORDER BY q.id), '[]'::jsonb)
  INTO v_messages
  FROM (
    SELECT * FROM public.dnd_messages
    WHERE room_id = v_room.id
    ORDER BY id DESC
    LIMIT 80
  ) q;

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'entry_key', a.entry_key,
    'entry_type', a.entry_type,
    'name', a.name,
    'summary', a.summary,
    'details', a.details,
    'status', a.status,
    'quotes', COALESCE(a.quotes, '[]'::jsonb),
    'updated_turn', a.updated_turn
  ) ORDER BY a.updated_at DESC, a.name), '[]'::jsonb)
  INTO v_atlas
  FROM (
    SELECT * FROM public.dnd_atlas_entries
    WHERE room_id = v_room.id
    ORDER BY updated_at DESC
    LIMIT 100
  ) a;

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'event_key', j.event_key,
    'chapter_key', j.chapter_key,
    'chapter_title', j.chapter_title,
    'event_type', j.event_type,
    'title', j.title,
    'summary', j.summary,
    'details', j.details,
    'source_message_id', j.source_message_id,
    'turn_no', j.turn_no,
    'created_at', j.created_at,
    'updated_at', j.updated_at
  ) ORDER BY j.turn_no DESC, j.updated_at DESC), '[]'::jsonb)
  INTO v_journal
  FROM (
    SELECT * FROM public.dnd_campaign_journal
    WHERE room_id = v_room.id
      AND source_message_id IS NULL
      AND event_key NOT LIKE 'arsiv-gm-%'
      AND turn_no >= GREATEST(0, COALESCE(v_room.turn_no, 0) - 9)
      AND turn_no <= COALESCE(v_room.turn_no, 0)
    ORDER BY turn_no DESC, updated_at DESC
    LIMIT 30
  ) j;

  RETURN jsonb_build_object(
    'room', jsonb_build_object(
      'id', v_room.id,
      'room_code', v_room.room_code,
      'room_name', v_room.room_name,
      'turn_no', v_room.turn_no,
      'world_state', v_room.world_state,
      'gm_memory', COALESCE(v_room.gm_memory, '{}'::jsonb),
      'created_at', v_room.created_at
    ),
    'players', v_players,
    'messages', v_messages,
    'atlas', v_atlas,
    'journal', v_journal
  );
END;
$function$;


CREATE OR REPLACE FUNCTION gm_private.project_public_state_v1(p_memory jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE
  v_memory jsonb := CASE WHEN jsonb_typeof(p_memory) = 'object' THEN p_memory ELSE '{}'::jsonb END;
  v_quests jsonb := '[]'::jsonb;
  v_q jsonb;
  v_step jsonb;
  v_steps jsonb;
  v_rewards jsonb;
  v_combat_src jsonb;
  v_raw_order jsonb := '[]'::jsonb;
  v_order jsonb := '[]'::jsonb;
  v_item jsonb;
  v_bonus jsonb := '[]'::jsonb;
  v_reaction jsonb := NULL;
  v_reaction_src jsonb;
  v_reaction_options jsonb := '[]'::jsonb;
  v_actor_type text;
  v_actor_id text;
  v_actor_name text;
  v_roll integer;
  v_mod integer;
  v_total integer;
  v_raw_turn_index integer := 0;
  v_current_actor_id text;
  v_current_actor_name text;
  v_visible_turn_index integer := NULL;
  v_visible_count integer := 0;
  v_active boolean := false;
  v_round integer := 0;
  v_turn_id text := '';
  v_game_time numeric := 0;
BEGIN
  IF jsonb_typeof(v_memory->'quests') = 'array' THEN
    FOR v_q IN SELECT value FROM jsonb_array_elements(v_memory->'quests') AS q(value)
    LOOP
      IF v_q->>'scope' IS DISTINCT FROM 'party' THEN CONTINUE; END IF;
      v_steps := '[]'::jsonb;
      IF jsonb_typeof(v_q->'steps') = 'array' THEN
        FOR v_step IN SELECT value FROM jsonb_array_elements(v_q->'steps') AS s(value)
        LOOP
          v_steps := v_steps || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
            'id',v_step->'id',
            'title',v_step->'title',
            'description',COALESCE(v_step->'description',v_step->'summary',v_step->'objective'),
            'status',v_step->'status',
            'progress_current',COALESCE(v_step->'progress_current',v_step->'current',v_step #> '{progress,current}'),
            'progress_target',COALESCE(v_step->'progress_target',v_step->'target',v_step #> '{progress,target}'),
            'progress_label',COALESCE(v_step->'progress_label',v_step->'counter_label'),
            'xp_reward',COALESCE(v_step->'xp_reward',v_step->'xpReward'),
            'reward_claimed_player_ids',CASE WHEN jsonb_typeof(v_step->'reward_claimed_player_ids')='array' THEN v_step->'reward_claimed_player_ids' ELSE '[]'::jsonb END
          )));
        END LOOP;
      END IF;
      v_rewards := jsonb_strip_nulls(jsonb_build_object(
        'xp',v_q #> '{rewards,xp}',
        'gold',v_q #> '{rewards,gold}',
        'items',CASE WHEN jsonb_typeof(v_q #> '{rewards,items}')='array' THEN v_q #> '{rewards,items}' ELSE NULL END
      ));
      v_quests := v_quests || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
        'id',COALESCE(v_q->'id',v_q->'key',v_q->'quest_id'),
        'title',COALESCE(v_q->'title',v_q->'name'),
        'description',COALESCE(v_q->'description',v_q->'summary',v_q->'goal'),
        'scope','party',
        'status',COALESCE(v_q->'status',v_q->'state'),
        'issuer_name',COALESCE(v_q->'issuer_name',v_q->'giver_name'),
        'issuer_location',COALESCE(v_q->'issuer_location',v_q->'giver_location'),
        'target_location',COALESCE(v_q->'target_location',v_q->'destination',v_q->'location'),
        'participant_player_ids',CASE WHEN jsonb_typeof(v_q->'participant_player_ids')='array' THEN v_q->'participant_player_ids' ELSE '[]'::jsonb END,
        'active_step_id',COALESCE(v_q->'active_step_id',v_q->'current_step_id'),
        'created_turn',COALESCE(v_q->'created_turn',v_q->'createdTurn'),
        'steps',v_steps,
        'rewards',v_rewards,
        'reward_claimed_player_ids',CASE WHEN jsonb_typeof(v_q->'reward_claimed_player_ids')='array' THEN v_q->'reward_claimed_player_ids' ELSE '[]'::jsonb END
      )));
    END LOOP;
  END IF;

  v_combat_src := v_memory->'combat';
  IF jsonb_typeof(v_combat_src)='object' AND v_combat_src->>'active'='true' THEN
    IF jsonb_typeof(v_combat_src->'order')='array' THEN v_raw_order:=v_combat_src->'order'; END IF;
    IF COALESCE(v_combat_src->>'turnIndex','') ~ '^[0-9]+$' THEN v_raw_turn_index:=(v_combat_src->>'turnIndex')::integer; END IF;
    v_current_actor_id:=NULLIF(BTRIM(COALESCE(v_combat_src->>'currentActorId',v_raw_order->v_raw_turn_index->>'actorId','')),'');
    v_turn_id:=COALESCE(v_combat_src->>'turnId','');
    IF COALESCE(v_combat_src->>'round','') ~ '^[0-9]+$' THEN v_round:=GREATEST(1,(v_combat_src->>'round')::integer); ELSE v_round:=1; END IF;

    FOR v_item IN SELECT value FROM jsonb_array_elements(v_raw_order) AS x(value)
    LOOP
      v_actor_type:=v_item->>'actorType';
      v_actor_id:=NULLIF(BTRIM(COALESCE(v_item->>'actorId','')),'');
      v_actor_name:=NULLIF(BTRIM(COALESCE(v_item->>'actorName','')),'');
      IF v_actor_id IS NULL OR v_actor_name IS NULL THEN CONTINUE; END IF;
      IF NOT (v_actor_type='player' OR (v_actor_type='npc' AND v_item->>'awareOfParty'='true')) THEN CONTINUE; END IF;

      v_roll:=CASE WHEN COALESCE(v_item->>'initiativeRoll','') ~ '^-?[0-9]+$' THEN (v_item->>'initiativeRoll')::integer ELSE NULL END;
      v_mod:=CASE WHEN COALESCE(v_item->>'initiativeModifier','') ~ '^-?[0-9]+$' THEN (v_item->>'initiativeModifier')::integer ELSE NULL END;
      v_total:=CASE
        WHEN COALESCE(v_item->>'initiativeTotal','') ~ '^-?[0-9]+$' THEN (v_item->>'initiativeTotal')::integer
        WHEN v_roll IS NOT NULL AND v_mod IS NOT NULL THEN v_roll+v_mod
        ELSE NULL END;

      -- Only the resulting initiative total is public. Roll and modifier together could reveal a creature's Dex modifier.
      v_order:=v_order || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
        'actorId',v_actor_id,
        'actorName',v_actor_name,
        'actorType',v_actor_type,
        'awareOfParty',true,
        'hostileToParty',CASE WHEN v_actor_type='npc' AND v_item->>'hostileToParty'='true' THEN true ELSE NULL END,
        'initiativeTotal',v_total
      )));
      IF v_actor_id=v_current_actor_id THEN
        v_visible_turn_index:=v_visible_count;
        v_current_actor_name:=v_actor_name;
      END IF;
      v_visible_count:=v_visible_count+1;
    END LOOP;

    IF v_visible_count>0 AND v_visible_turn_index IS NOT NULL THEN v_active:=true; END IF;

    IF v_active THEN
      SELECT COALESCE(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
        'playerId',b->'playerId','actionId',b->'actionId','id',b->'id',
        'label',b->'label','prompt',b->'prompt','source',b->'source'
      )) ORDER BY ord),'[]'::jsonb)
      INTO v_bonus
      FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_combat_src->'bonusOptions')='array' THEN v_combat_src->'bonusOptions' ELSE '[]'::jsonb END)
        WITH ORDINALITY AS x(b,ord);

      v_reaction_src:=v_combat_src->'reactionWindow';
      IF jsonb_typeof(v_reaction_src)='object' THEN
        SELECT COALESCE(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
          'id',o->'id','label',o->'label','prompt',o->'prompt','kind',o->'kind','spellId',o->'spellId'
        )) ORDER BY ord),'[]'::jsonb)
        INTO v_reaction_options
        FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_reaction_src->'options')='array' THEN v_reaction_src->'options' ELSE '[]'::jsonb END)
          WITH ORDINALITY AS x(o,ord);

        IF jsonb_typeof(v_reaction_src->'playerId')='string'
           AND BTRIM(COALESCE(v_reaction_src->>'trigger',''))<>''
           AND jsonb_array_length(v_reaction_options)>0 THEN
          v_reaction:=jsonb_strip_nulls(jsonb_build_object(
            'id',v_reaction_src->'id','playerId',v_reaction_src->'playerId',
            'trigger',v_reaction_src->'trigger','options',v_reaction_options
          ));
        END IF;
      END IF;
    END IF;
  END IF;

  IF COALESCE(v_memory->>'game_time_seconds','') ~ '^[0-9]+([.][0-9]+)?$' THEN
    v_game_time:=(v_memory->>'game_time_seconds')::numeric;
  END IF;

  RETURN jsonb_build_object(
    'game_time_seconds',v_game_time,
    'quests',v_quests,
    'combat',CASE WHEN v_active THEN jsonb_build_object(
      'active',true,'round',v_round,'order',v_order,'turnIndex',v_visible_turn_index,
      'currentActorId',v_current_actor_id,'currentActorName',v_current_actor_name,
      'turnId',v_turn_id,'bonusOptions',v_bonus,'reactionWindow',v_reaction
    ) ELSE jsonb_build_object(
      'active',false,'round',0,'order','[]'::jsonb,'turnIndex',0,
      'currentActorId','','currentActorName','','turnId',v_turn_id,
      'bonusOptions','[]'::jsonb,'reactionWindow',NULL
    ) END
  );
END;
$function$;


CREATE OR REPLACE FUNCTION public.dnd_get_player_snapshot_v1(p_room_code text, p_invite_key text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'gm_private'
AS $function$
DECLARE
  v_snapshot jsonb;
  v_memory jsonb;
  v_room jsonb;
  v_revision integer := 0;
BEGIN
  v_snapshot := gm_private.get_snapshot_base_v1(p_room_code, p_invite_key);
  v_memory := v_snapshot #> '{room,gm_memory}';
  IF jsonb_typeof(v_memory) IS DISTINCT FROM 'object' THEN
    v_memory := '{}'::jsonb;
  END IF;

  IF COALESCE(v_memory->>'revision', '') ~ '^[0-9]+$' THEN
    v_revision := (v_memory->>'revision')::integer;
  END IF;

  v_room := ((v_snapshot->'room') - 'gm_memory') || jsonb_build_object(
    'memory_revision', v_revision,
    'public_state', gm_private.project_public_state_v1(v_memory)
  );

  RETURN jsonb_set(v_snapshot, '{room}', v_room, true);
END;
$function$;


CREATE OR REPLACE FUNCTION public.dnd_get_journal_archive(p_room_code text, p_invite_key text, p_source_message_id text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE
  v_result jsonb;
BEGIN
  SELECT jsonb_build_object(
    'source_message_id', j.source_message_id,
    'chapter_title', j.chapter_title,
    'title', j.title,
    'full_text', j.full_text
  )
  INTO v_result
  FROM public.dnd_campaign_journal j
  JOIN public.dnd_rooms r
    ON r.id = j.room_id
  JOIN public.dnd_messages m
    ON m.room_id = j.room_id
   AND m.id::text = j.source_message_id
   AND m.kind = 'gm'
   AND m.content = j.full_text
  WHERE r.room_code = UPPER(BTRIM(p_room_code))
    AND r.invite_key = BTRIM(p_invite_key)
    AND j.source_message_id = BTRIM(p_source_message_id)
    AND j.full_text <> '';

  IF v_result IS NULL THEN
    RAISE EXCEPTION 'Arsiv anlatisi bulunamadi veya davet anahtari hatali.';
  END IF;

  RETURN v_result;
END;
$function$;


-- Exact production room and player write entry points used by S-02 identity.
CREATE OR REPLACE FUNCTION public.dnd_create_room(p_room_name text, p_player_name text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_room_id uuid;
  v_player_id uuid;
  v_code text;
  v_invite_key text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 20);
  v_gm_key text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 24);
begin
  if coalesce(length(trim(p_room_name)), 0) = 0 or coalesce(length(trim(p_player_name)), 0) = 0 then
    raise exception 'Oda adı ve oyuncu adı boş olamaz.';
  end if;

  loop
    v_code := substr(upper(replace(gen_random_uuid()::text, '-', '')), 1, 6);
    exit when not exists (select 1 from public.dnd_rooms where room_code = v_code);
  end loop;

  insert into public.dnd_rooms(room_code, invite_key, gm_key, room_name)
  values (v_code, v_invite_key, v_gm_key, trim(p_room_name))
  returning id into v_room_id;

  insert into public.dnd_players(room_id, display_name, role)
  values (v_room_id, trim(p_player_name), 'player')
  returning id into v_player_id;

  return jsonb_build_object(
    'room_id', v_room_id,
    'room_code', v_code,
    'invite_key', v_invite_key,
    'gm_key', v_gm_key,
    'member_id', v_player_id,
    'role', 'player'
  );
end;
$function$;


CREATE OR REPLACE FUNCTION public.dnd_join_room(p_room_code text, p_invite_key text, p_display_name text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_room_id uuid;
  v_member_id uuid;
begin
  if coalesce(length(trim(p_display_name)), 0) = 0 then
    raise exception 'Oyuncu adı boş olamaz.';
  end if;

  select id into v_room_id
  from public.dnd_rooms
  where room_code = upper(trim(p_room_code)) and invite_key = trim(p_invite_key);

  if v_room_id is null then
    raise exception 'Oda kodu veya davet anahtarı hatalı.';
  end if;

  if (select count(*) from public.dnd_players where room_id = v_room_id and role = 'player') >= 3 then
    raise exception 'Bu oda üç oyuncu kapasitesine ulaştı.';
  end if;

  insert into public.dnd_players(room_id, display_name, role)
  values (v_room_id, trim(p_display_name), 'player')
  returning id into v_member_id;

  return jsonb_build_object('room_id', v_room_id, 'member_id', v_member_id, 'role', 'player');
end;
$function$;


CREATE OR REPLACE FUNCTION public.dnd_submit_chat(p_room_code text, p_invite_key text, p_member_id uuid, p_content text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_room public.dnd_rooms%rowtype;
  v_content text := trim(coalesce(p_content, ''));
begin
  select *
    into v_room
    from public.dnd_rooms
   where room_code = upper(trim(coalesce(p_room_code, '')))
     and invite_key = trim(coalesce(p_invite_key, ''));

  if v_room.id is null then
    raise exception 'Oda doğrulanamadı.';
  end if;

  if v_content = '' then
    raise exception 'Konuşma boş olamaz.';
  end if;

  if length(v_content) > 1800 then
    raise exception 'Konuşma 1.800 karakteri aşamaz.';
  end if;

  if not exists (
    select 1
      from public.dnd_players
     where id = p_member_id
       and room_id = v_room.id
       and role = 'player'
  ) then
    raise exception 'Bu odada konuşma gönderme yetkin yok.';
  end if;

  insert into public.dnd_messages (room_id, turn_no, player_id, kind, content)
  values (v_room.id, v_room.turn_no, p_member_id, 'chat', v_content);

  return jsonb_build_object('ok', true, 'turn_no', v_room.turn_no);
end;
$function$;


CREATE OR REPLACE FUNCTION public.dnd_submit_action(p_room_code text, p_invite_key text, p_member_id uuid, p_content text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_room public.dnd_rooms%rowtype;
  v_existing_id bigint;
begin
  select * into v_room from public.dnd_rooms
  where room_code = upper(trim(p_room_code)) and invite_key = trim(p_invite_key);
  if v_room.id is null then raise exception 'Oda doğrulanamadı.'; end if;
  if coalesce(length(trim(p_content)), 0) = 0 then raise exception 'Hamle metni boş olamaz.'; end if;
  if not exists (select 1 from public.dnd_players where id = p_member_id and room_id = v_room.id and role = 'player') then
    raise exception 'Bu oyuncu bu odada bulunmuyor.';
  end if;

  select id into v_existing_id from public.dnd_messages
  where room_id = v_room.id and turn_no = v_room.turn_no and player_id = p_member_id and kind = 'action'
  order by id desc limit 1;

  if v_existing_id is null then
    insert into public.dnd_messages(room_id, turn_no, player_id, kind, content)
    values (v_room.id, v_room.turn_no, p_member_id, 'action', trim(p_content));
  else
    update public.dnd_messages set content = trim(p_content), created_at = now() where id = v_existing_id;
  end if;

  return jsonb_build_object('ok', true, 'turn_no', v_room.turn_no);
end;
$function$;


-- Exact production GM-memory read RPC (read-only definition copied on 2026-12-22).
create or replace function public.dnd_get_gm_memory_v1(p_room_code text,p_gm_key text)
returns jsonb
language plpgsql
security definer
set search_path to 'pg_catalog','public'
as $function$
declare
  v_room public.dnd_rooms%rowtype;
  v_revision integer:=0;
begin
  select * into v_room
  from public.dnd_rooms
  where room_code=upper(btrim(p_room_code))
    and gm_key=btrim(p_gm_key);

  if v_room.id is null then
    raise exception 'GM hafizasi icin oda veya GM anahtari hatali.';
  end if;

  if coalesce(v_room.gm_memory->>'revision','') ~ '^[0-9]+
-- the visibility suite does not claim to verify inventory, HP/XP, library-key or memory-shadow logic.
create function public.dnd_save_character_v4(
  p_room_code text,p_invite_key text,p_member_id uuid,p_character jsonb
) returns boolean
language plpgsql security definer set search_path=public,pg_temp as $$
declare v_room_id uuid;
begin
  select id into v_room_id from public.dnd_rooms
   where room_code=upper(trim(p_room_code)) and invite_key=trim(p_invite_key);
  if v_room_id is null then raise exception 'Oda'; end if;
  update public.dnd_players set character=p_character
   where id=p_member_id and room_id=v_room_id and role='player';
  if not found then raise exception 'Oyuncu'; end if;
  return true;
end $$;

create function public.dnd_get_character_library(p_library_key text)
returns jsonb language sql security definer set search_path=pg_catalog
as $$ select '[]'::jsonb $$;
create function public.dnd_save_character_library(p_library_key text,p_characters jsonb)
returns jsonb language sql security definer set search_path=pg_catalog
as $$ select p_characters $$;
create function public.dnd_update_quick_stats(
  p_room_code text,p_invite_key text,p_member_id uuid,p_hp integer,p_xp integer
) returns jsonb language sql security definer set search_path=pg_catalog
as $$ select '{}'::jsonb $$;
create function public.dnd_record_memory_shadow_v1(
  text,text,uuid,integer,integer,jsonb,jsonb,jsonb,jsonb,jsonb,text
) returns jsonb language sql security definer set search_path=pg_catalog
as $$ select '{}'::jsonb $$;
 then
    v_revision:=(v_room.gm_memory->>'revision')::integer;
  end if;

  return jsonb_build_object(
    'room_id',v_room.id,
    'room_code',v_room.room_code,
    'turn_no',v_room.turn_no,
    'memory_revision',v_revision,
    'gm_memory',coalesce(v_room.gm_memory,'{}'::jsonb)
  );
end;
$function$;

-- Test-only stand-ins for non-visibility mechanics. Their signatures match production;
-- the visibility suite does not claim to verify inventory, HP/XP, library-key or memory-shadow logic.
create function public.dnd_save_character_v4(
  p_room_code text,p_invite_key text,p_member_id uuid,p_character jsonb
) returns boolean
language plpgsql security definer set search_path=public,pg_temp as $$
declare v_room_id uuid;
begin
  select id into v_room_id from public.dnd_rooms
   where room_code=upper(trim(p_room_code)) and invite_key=trim(p_invite_key);
  if v_room_id is null then raise exception 'Oda'; end if;
  update public.dnd_players set character=p_character
   where id=p_member_id and room_id=v_room_id and role='player';
  if not found then raise exception 'Oyuncu'; end if;
  return true;
end $$;

create function public.dnd_get_character_library(p_library_key text)
returns jsonb language sql security definer set search_path=pg_catalog
as $$ select '[]'::jsonb $$;
create function public.dnd_save_character_library(p_library_key text,p_characters jsonb)
returns jsonb language sql security definer set search_path=pg_catalog
as $$ select p_characters $$;
create function public.dnd_update_quick_stats(
  p_room_code text,p_invite_key text,p_member_id uuid,p_hp integer,p_xp integer
) returns jsonb language sql security definer set search_path=pg_catalog
as $$ select '{}'::jsonb $$;
create function public.dnd_record_memory_shadow_v1(
  text,text,uuid,integer,integer,jsonb,jsonb,jsonb,jsonb,jsonb,text
) returns jsonb language sql security definer set search_path=pg_catalog
as $$ select '{}'::jsonb $$;
