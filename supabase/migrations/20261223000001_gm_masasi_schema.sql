


SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;


CREATE SCHEMA IF NOT EXISTS "public";


ALTER SCHEMA "public" OWNER TO "pg_database_owner";


COMMENT ON SCHEMA "public" IS 'standard public schema';



CREATE OR REPLACE FUNCTION "public"."dnd_apply_gm_update_v1"("p_room_code" "text", "p_gm_key" "text", "p_reply" "text", "p_update" "jsonb", "p_world_state" "text" DEFAULT NULL::"text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
  v_room public.dnd_rooms%rowtype;
  v_update jsonb;
  v_player_id uuid;
  v_seen_ids uuid[] := array[]::uuid[];
  v_character jsonb;
  v_xp_old integer;
  v_xp_new integer;
  v_xp_delta integer;
  v_old_level integer;
  v_new_level integer;
  v_con_score integer;
  v_hit_die integer;
  v_old_max_hp integer;
  v_new_max_hp integer;
  v_old_hp integer;
  v_new_hp integer;
  v_hp_delta integer;
  v_temp_old integer;
  v_temp_new integer;
  v_damage integer;
  v_inventory text;
  v_item text;
  v_conditions jsonb;
  v_updated_count integer := 0;
  v_player_count integer;
  v_world_state text;
  v_class text;
  v_base jsonb;
  v_racial jsonb;
  v_asi jsonb;
  v_class_bonus jsonb;
  v_ability jsonb;
  v_key text;
  v_score integer;
begin
  select * into v_room from public.dnd_rooms
   where room_code = upper(trim(p_room_code)) and gm_key = trim(p_gm_key) for update;
  if v_room.id is null then raise exception 'GM anahtari hatali veya oda bulunamadi.'; end if;
  if coalesce(length(trim(p_reply)),0)=0 then raise exception 'GM anlatisi bos olamaz.'; end if;
  if p_update is null or jsonb_typeof(p_update) is distinct from 'object' or p_update->>'protocol' is distinct from 'GM_UPDATE_V1' then
    raise exception 'Gecerli GM_UPDATE_V1 nesnesi bulunamadi.';
  end if;
  if coalesce((p_update->>'turn')::integer,-1) <> v_room.turn_no then
    raise exception 'Bu GM yaniti bu turun degil. Mevcut tur: %, yanit turu: %.',v_room.turn_no,coalesce(p_update->>'turn','belirtilmemis');
  end if;
  if jsonb_typeof(p_update->'updates') is distinct from 'array' or jsonb_typeof(p_update->'world_state') is distinct from 'string' then
    raise exception 'GM_UPDATE_V1 updates array ve world_state metin olmali.';
  end if;
  if length(p_update->>'world_state')>12000 then raise exception 'Dunya durumu 12.000 karakteri asamaz.'; end if;
  select count(*) into v_player_count from public.dnd_players where room_id=v_room.id and role='player';
  if jsonb_array_length(p_update->'updates')<>v_player_count then raise exception 'Her oyuncu icin tam bir guncelleme satiri olmali. Beklenen: %, gelen: %.',v_player_count,jsonb_array_length(p_update->'updates'); end if;

  for v_update in select value from jsonb_array_elements(p_update->'updates') as updates(value) loop
    if jsonb_typeof(v_update) is distinct from 'object' then raise exception 'Her oyuncu guncellemesi JSON nesnesi olmali.'; end if;
    v_player_id:=nullif(v_update->>'player_id','')::uuid;
    if v_player_id is null then raise exception 'GM guncellemesinde player_id eksik.'; end if;
    if v_player_id=any(v_seen_ids) then raise exception 'Ayni oyuncu birden fazla kez guncellenemez: %.',v_player_id; end if;
    v_seen_ids:=array_append(v_seen_ids,v_player_id);
    select coalesce(character,'{}'::jsonb) into v_character from public.dnd_players
     where id=v_player_id and room_id=v_room.id and role='player' for update;
    if not found then raise exception 'GM guncellemesindeki oyuncu bu odada bulunamadi: %.',v_player_id; end if;

    v_xp_old:=greatest(0,coalesce(nullif(v_character->>'xp','')::integer,public.dnd_xp_threshold_for_level(nullif(v_character->>'level','')::integer),0));
    v_xp_delta:=coalesce(nullif(v_update->>'xp_delta','')::integer,0);
    if v_xp_delta < -999999 or v_xp_delta > 999999 then raise exception 'XP degisimi -999.999 ile +999.999 arasinda olmali.'; end if;
    if v_xp_old+v_xp_delta<0 then raise exception 'Toplam XP sifirin altina dusurulemez.'; end if;
    v_xp_new:=v_xp_old+v_xp_delta;
    v_old_level:=public.dnd_level_for_xp(v_xp_old);
    v_new_level:=public.dnd_level_for_xp(v_xp_new);

    v_class:=coalesce(v_character->>'class','');
    v_base:=coalesce(v_character->'baseAbilityScores','{}'::jsonb);
    v_racial:=coalesce(v_character->'racialBonuses','{"str":0,"dex":0,"con":0,"int":0,"wis":0,"cha":0}'::jsonb);
    v_asi:=coalesce(v_character->'asiBonuses','{"str":0,"dex":0,"con":0,"int":0,"wis":0,"cha":0}'::jsonb);
    v_class_bonus:=case when v_class='Barbarian' and v_new_level>=20
      then '{"str":4,"dex":0,"con":4,"int":0,"wis":0,"cha":0}'::jsonb
      else '{"str":0,"dex":0,"con":0,"int":0,"wis":0,"cha":0}'::jsonb end;
    v_ability:=coalesce(v_character->'abilityScores','{}'::jsonb);
    if jsonb_typeof(v_base)='object' then
      v_ability:='{}'::jsonb;
      foreach v_key in array array['str','dex','con','int','wis','cha'] loop
        v_score:=coalesce(nullif(v_base->>v_key,'')::integer,8)
          +coalesce(nullif(v_racial->>v_key,'')::integer,0)
          +coalesce(nullif(v_asi->>v_key,'')::integer,0)
          +coalesce(nullif(v_class_bonus->>v_key,'')::integer,0);
        v_ability:=v_ability||jsonb_build_object(v_key,v_score);
      end loop;
    end if;
    v_con_score:=greatest(3,least(case when v_class='Barbarian' and v_new_level>=20 then 24 else 20 end,
      coalesce(nullif(v_ability->>'con','')::integer,10)));
    v_hit_die:=coalesce(nullif(v_character->>'hitDie','')::integer,
      case v_class when 'Barbarian' then 12 when 'Fighter' then 10 when 'Paladin' then 10 when 'Ranger' then 10
        when 'Bard' then 8 when 'Cleric' then 8 when 'Druid' then 8 when 'Monk' then 8 when 'Rogue' then 8 when 'Warlock' then 8
        when 'Sorcerer' then 6 when 'Wizard' then 6 else 8 end);
    if v_hit_die not in (6,8,10,12) then v_hit_die:=8; end if;
    v_old_max_hp:=greatest(1,coalesce(nullif(v_character->>'maxHp','')::integer,public.dnd_calculated_max_hp(v_old_level,v_con_score,v_hit_die)));
    v_new_max_hp:=public.dnd_calculated_max_hp(v_new_level,v_con_score,v_hit_die);
    v_old_hp:=greatest(0,coalesce(nullif(v_character->>'hp','')::integer,v_old_max_hp));
    v_new_hp:=least(v_new_max_hp,greatest(0,v_old_hp+(v_new_max_hp-v_old_max_hp)));

    v_hp_delta:=coalesce(nullif(v_update->>'hp_delta','')::integer,0);
    if v_hp_delta < -5000 or v_hp_delta > 5000 then raise exception 'Can degisimi -5.000 ile +5.000 arasinda olmali.'; end if;
    v_temp_old:=greatest(0,least(999,coalesce(nullif(v_character->>'tempHp','')::integer,0)));
    v_temp_new:=v_temp_old;
    if v_hp_delta<0 then
      v_damage:=-v_hp_delta;
      if v_temp_new>0 then if v_temp_new>=v_damage then v_temp_new:=v_temp_new-v_damage;v_damage:=0; else v_damage:=v_damage-v_temp_new;v_temp_new:=0;end if;end if;
      v_new_hp:=greatest(0,v_new_hp-v_damage);
    elsif v_hp_delta>0 then v_new_hp:=least(v_new_max_hp,v_new_hp+v_hp_delta); end if;
    if v_update ? 'temp_hp_set' and jsonb_typeof(v_update->'temp_hp_set')<>'null' then
      v_temp_new:=(v_update->>'temp_hp_set')::integer;
      if v_temp_new<0 or v_temp_new>999 then raise exception 'Gecici can 0 ile 999 arasinda olmali.'; end if;
    end if;

    v_inventory:=coalesce(v_character->>'inventory','');
    if v_update ? 'inventory_remove' then
      if jsonb_typeof(v_update->'inventory_remove') is distinct from 'array' then raise exception 'inventory_remove bir metin dizisi olmali.'; end if;
      for v_item in select jsonb_array_elements_text(v_update->'inventory_remove') loop
        if length(trim(v_item))=0 or length(v_item)>180 then raise exception 'Envanter oge metni 1-180 karakter olmali.'; end if;
        select coalesce(string_agg(lines.line,E'\n' order by lines.ord),'') into v_inventory
          from regexp_split_to_table(v_inventory,E'\r?\n') with ordinality as lines(line,ord)
         where lower(trim(lines.line))<>lower(trim(v_item));
      end loop;
    end if;
    if v_update ? 'inventory_add' then
      if jsonb_typeof(v_update->'inventory_add') is distinct from 'array' then raise exception 'inventory_add bir metin dizisi olmali.'; end if;
      for v_item in select jsonb_array_elements_text(v_update->'inventory_add') loop
        if length(trim(v_item))=0 or length(v_item)>180 then raise exception 'Envanter oge metni 1-180 karakter olmali.'; end if;
        if not exists(select 1 from regexp_split_to_table(v_inventory,E'\r?\n') as lines(line) where lower(trim(lines.line))=lower(trim(v_item))) then
          v_inventory:=case when v_inventory='' then trim(v_item) else v_inventory||E'\n'||trim(v_item) end;
        end if;
      end loop;
    end if;

    v_conditions:=coalesce(v_character->'conditions','[]'::jsonb);
    if jsonb_typeof(v_conditions)<>'array' then v_conditions:='[]'::jsonb; end if;
    if v_update ? 'conditions_remove' then
      if jsonb_typeof(v_update->'conditions_remove') is distinct from 'array' then raise exception 'conditions_remove bir metin dizisi olmali.'; end if;
      for v_item in select jsonb_array_elements_text(v_update->'conditions_remove') loop
        if length(trim(v_item))=0 or length(v_item)>100 then raise exception 'Durum etkisi adi 1-100 karakter olmali.'; end if;
        select coalesce(jsonb_agg(to_jsonb(vals.value)),'[]'::jsonb) into v_conditions
          from jsonb_array_elements_text(v_conditions) as vals(value) where lower(vals.value)<>lower(trim(v_item));
      end loop;
    end if;
    if v_update ? 'conditions_add' then
      if jsonb_typeof(v_update->'conditions_add') is distinct from 'array' then raise exception 'conditions_add bir metin dizisi olmali.'; end if;
      for v_item in select jsonb_array_elements_text(v_update->'conditions_add') loop
        if length(trim(v_item))=0 or length(v_item)>100 then raise exception 'Durum etkisi adi 1-100 karakter olmali.'; end if;
        if not exists(select 1 from jsonb_array_elements_text(v_conditions) as vals(value) where lower(vals.value)=lower(trim(v_item))) then
          v_conditions:=v_conditions||jsonb_build_array(trim(v_item));
        end if;
      end loop;
    end if;

    update public.dnd_players set character=v_character||jsonb_build_object(
      'xp',v_xp_new,'level',v_new_level,'maxHp',v_new_max_hp,'hp',v_new_hp,'tempHp',v_temp_new,
      'hitDie',v_hit_die,'inventory',v_inventory,'conditions',v_conditions,
      'abilityScores',v_ability,'classFeatureBonuses',v_class_bonus
    ) where id=v_player_id and room_id=v_room.id and role='player';
    v_updated_count:=v_updated_count+1;
  end loop;

  if cardinality(v_seen_ids)<>v_player_count then raise exception 'Her oyuncu icin bir durum guncellemesi bulunmali.'; end if;
  v_world_state:=coalesce(nullif(trim(p_world_state),''),nullif(trim(p_update->>'world_state'),''),v_room.world_state);
  insert into public.dnd_messages(room_id,turn_no,player_id,kind,content)
  values(v_room.id,v_room.turn_no,null,'gm',trim(p_reply));
  update public.dnd_rooms set turn_no=turn_no+1,world_state=v_world_state where id=v_room.id;
  return jsonb_build_object('ok',true,'applied_turn',v_room.turn_no,'next_turn_no',v_room.turn_no+1,'characters_updated',v_updated_count);
end;
$$;


ALTER FUNCTION "public"."dnd_apply_gm_update_v1"("p_room_code" "text", "p_gm_key" "text", "p_reply" "text", "p_update" "jsonb", "p_world_state" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."dnd_apply_gm_update_v2"("p_room_code" "text", "p_gm_key" "text", "p_reply" "text", "p_update" "jsonb", "p_world_state" "text" DEFAULT NULL::"text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $_$
declare
  v_legacy_update jsonb;
  v_result jsonb;
  v_room_id uuid;
  v_entry jsonb;
  v_entry_key text;
  v_entry_type text;
  v_name text;
  v_summary text;
  v_details text;
  v_status text;
  v_quotes jsonb;
  v_atlas_count integer := 0;
  v_journal jsonb;
  v_event_key text;
  v_chapter_key text;
  v_chapter_title text;
  v_event_type text;
  v_event_title text;
  v_event_summary text;
  v_event_details text;
  v_journal_count integer := 0;
begin
  if p_update is null or jsonb_typeof(p_update) is distinct from 'object' then
    raise exception 'GM_UPDATE_V2 nesnesi bulunamadi.';
  end if;
  if p_update->>'protocol' is distinct from 'GM_UPDATE_V2' then
    raise exception 'Desteklenmeyen GM protokol surumu.';
  end if;
  if jsonb_typeof(p_update->'memory') is distinct from 'object' then
    raise exception 'GM_UPDATE_V2 memory alani bir JSON nesnesi olmali.';
  end if;
  if length((p_update->'memory')::text) > 10000 then
    raise exception 'Kampanya hafizasi 10.000 karakteri asamaz.';
  end if;
  if jsonb_typeof((p_update->'memory')->'campaign') is distinct from 'string'
     or jsonb_typeof((p_update->'memory')->'scene') is distinct from 'string' then
    raise exception 'Kampanya ve sahne ozeti metin olmali.';
  end if;
  if length((p_update->'memory')->>'campaign') > 800
     or length((p_update->'memory')->>'scene') > 800 then
    raise exception 'Kampanya ve sahne ozeti 800 karakteri asamaz.';
  end if;
  if jsonb_typeof((p_update->'memory')->'npcs') is distinct from 'array'
     or jsonb_typeof((p_update->'memory')->'quests') is distinct from 'array'
     or jsonb_typeof((p_update->'memory')->'clues') is distinct from 'array'
     or jsonb_typeof((p_update->'memory')->'decisions') is distinct from 'array'
     or jsonb_typeof((p_update->'memory')->'open_threads') is distinct from 'array'
     or jsonb_typeof((p_update->'memory')->'character_facts') is distinct from 'array' then
    raise exception 'Kampanya hafizasinin listeleri eksik veya gecersiz.';
  end if;
  if jsonb_array_length((p_update->'memory')->'npcs') > 16
     or jsonb_array_length((p_update->'memory')->'quests') > 10
     or jsonb_array_length((p_update->'memory')->'clues') > 14
     or jsonb_array_length((p_update->'memory')->'decisions') > 12
     or jsonb_array_length((p_update->'memory')->'open_threads') > 12
     or jsonb_array_length((p_update->'memory')->'character_facts') > 3 then
    raise exception 'Kampanya hafizasi kayit sinirini asti; eski veya cozulmus kayitlari sikistir.';
  end if;
  if jsonb_typeof(p_update->'narrative') is distinct from 'string'
     or coalesce(length(trim(p_update->>'narrative')), 0) = 0 then
    raise exception 'Tam hikaye narrative alaninda bulunmali.';
  end if;
  if char_length(trim(p_update->>'narrative')) > 2500 then
    raise exception 'Hikaye 2.500 karakter sinirini asamaz. Hedef uzunluk 1.800-2.200 karakter.';
  end if;
  if p_update ? 'world_state' and jsonb_typeof(p_update->'world_state') is distinct from 'string' then
    raise exception 'world_state verilmisse metin olmali.';
  end if;
  if length(coalesce(p_update->>'world_state','')) > 3000 then
    raise exception 'Dunya ozeti 3.000 karakteri asamaz; ayrintilari memory alaninda tut.';
  end if;
  if jsonb_typeof(coalesce(p_update->'atlas_updates','[]'::jsonb)) is distinct from 'array'
     or jsonb_array_length(coalesce(p_update->'atlas_updates','[]'::jsonb)) > 8 then
    raise exception 'atlas_updates bir liste olmali ve en fazla 8 kayit icermeli.';
  end if;
  if jsonb_typeof(coalesce(p_update->'journal_updates','[]'::jsonb)) is distinct from 'array'
     or jsonb_array_length(coalesce(p_update->'journal_updates','[]'::jsonb)) > 4 then
    raise exception 'journal_updates bir liste olmali ve en fazla 4 kayit icermeli.';
  end if;

  v_legacy_update := jsonb_build_object(
    'protocol', 'GM_UPDATE_V1',
    'turn', p_update->'turn',
    'narrative', p_update->'narrative',
    'updates', p_update->'updates',
    'world_state', to_jsonb(coalesce(nullif(p_update->>'world_state',''), nullif((p_update->'memory')->>'scene',''), ''))
  );

  -- V1 mevcut güvenli karakter güncellemelerini ve hikâye/tur kaydını aynı transaction içinde yapar.
  v_result := public.dnd_apply_gm_update_v1(
    p_room_code,
    p_gm_key,
    p_update->>'narrative',
    v_legacy_update,
    p_world_state
  );

  update public.dnd_rooms
     set gm_memory = p_update->'memory'
   where room_code = upper(trim(p_room_code))
     and gm_key = trim(p_gm_key)
  returning id into v_room_id;

  if v_room_id is null then
    raise exception 'GM hafizasi kaydedilemedi; oda dogrulanamadi.';
  end if;

  for v_entry in select value from jsonb_array_elements(coalesce(p_update->'atlas_updates','[]'::jsonb))
  loop
    if jsonb_typeof(v_entry) is distinct from 'object' then raise exception 'Kulliyat kaydi JSON nesnesi olmali.'; end if;
    v_entry_key := lower(trim(coalesce(v_entry->>'key','')));
    v_entry_type := trim(coalesce(v_entry->>'kind',''));
    v_name := trim(coalesce(v_entry->>'name',''));
    v_summary := trim(coalesce(v_entry->>'summary',''));
    v_details := trim(coalesce(v_entry->>'details',''));
    v_status := trim(coalesce(v_entry->>'status',''));
    v_quotes := coalesce(v_entry->'quotes','[]'::jsonb);

    if v_entry_type not in ('npc','place') then raise exception 'Kulliyat kind npc veya place olmali.'; end if;
    if v_entry_key !~ ('^' || v_entry_type || ':[a-z0-9]+(-[a-z0-9]+)*$') or length(v_entry_key) > 78 then
      raise exception 'Kulliyat key npc:slug veya place:slug biciminde olmali.';
    end if;
    if length(v_name) < 1 or length(v_name) > 80 or length(v_summary) < 1 or length(v_summary) > 280 then
      raise exception 'Kulliyat isim veya kisa tanitim uzunlugu gecersiz.';
    end if;
    if length(v_details) > 1200 or length(v_status) > 100 then raise exception 'Kulliyat ayrinti 1200, durum 100 karakteri asamaz.'; end if;
    if jsonb_typeof(v_quotes) is distinct from 'array' or jsonb_array_length(v_quotes) > 4
       or exists (select 1 from jsonb_array_elements(v_quotes) AS quote_rows(value) where jsonb_typeof(value) is distinct from 'string' or length(value #>> '{}') > 220 or length(trim(value #>> '{}')) = 0) then
      raise exception 'Kulliyat sozleri en fazla 4 adet olmali; her soz 220 karakteri asmamali.';
    end if;

    insert into public.dnd_atlas_entries
      (room_id, entry_key, entry_type, name, summary, details, status, quotes, updated_turn, updated_at)
    values
      (v_room_id, v_entry_key, v_entry_type, v_name, v_summary, v_details, v_status, v_quotes, coalesce((p_update->>'turn')::integer,0), now())
    on conflict (room_id, entry_key) do update set
      entry_type = excluded.entry_type,
      name = excluded.name,
      summary = excluded.summary,
      details = case when excluded.details <> '' then excluded.details else dnd_atlas_entries.details end,
      status = case when excluded.status <> '' then excluded.status else dnd_atlas_entries.status end,
      quotes = case when v_entry ? 'quotes' then excluded.quotes else dnd_atlas_entries.quotes end,
      updated_turn = greatest(dnd_atlas_entries.updated_turn, excluded.updated_turn),
      updated_at = now();
    v_atlas_count := v_atlas_count + 1;
  end loop;

  for v_journal in select value from jsonb_array_elements(coalesce(p_update->'journal_updates','[]'::jsonb))
  loop
    if jsonb_typeof(v_journal) is distinct from 'object' then raise exception 'Gunluk kaydi JSON nesnesi olmali.'; end if;
    v_event_key := lower(trim(coalesce(v_journal->>'event_key','')));
    v_chapter_key := lower(trim(coalesce(v_journal->>'chapter_key','')));
    v_chapter_title := trim(coalesce(v_journal->>'chapter_title',''));
    v_event_type := trim(coalesce(v_journal->>'kind','other'));
    v_event_title := trim(coalesce(v_journal->>'title',''));
    v_event_summary := trim(coalesce(v_journal->>'summary',''));
    v_event_details := trim(coalesce(v_journal->>'details',''));

    if v_event_key !~ '^[a-z0-9]+(-[a-z0-9]+)*$' or length(v_event_key) > 100 then raise exception 'Gunluk event_key kisa bir slug olmali.'; end if;
    if v_chapter_key !~ '^[a-z0-9]+(-[a-z0-9]+)*$' or length(v_chapter_key) > 80 then raise exception 'Gunluk chapter_key kisa bir slug olmali.'; end if;
    if v_event_type not in ('battle','conversation','discovery','decision','development','other') then raise exception 'Gecersiz gunluk olay turu.'; end if;
    if length(v_chapter_title) < 1 or length(v_chapter_title) > 100
       or length(v_event_title) < 1 or length(v_event_title) > 90
       or length(v_event_summary) < 1 or length(v_event_summary) > 220
       or length(v_event_details) > 500 then
      raise exception 'Gunluk alan uzunluk siniri asildi.';
    end if;

    insert into public.dnd_campaign_journal
      (room_id, event_key, chapter_key, chapter_title, event_type, title, summary, details, turn_no, updated_at)
    values
      (v_room_id, v_event_key, v_chapter_key, v_chapter_title, v_event_type, v_event_title, v_event_summary, v_event_details, coalesce((p_update->>'turn')::integer,0), now())
    on conflict (room_id, event_key) do update set
      chapter_key = excluded.chapter_key,
      chapter_title = excluded.chapter_title,
      event_type = excluded.event_type,
      title = excluded.title,
      summary = excluded.summary,
      details = excluded.details,
      turn_no = greatest(dnd_campaign_journal.turn_no, excluded.turn_no),
      updated_at = now();
    v_journal_count := v_journal_count + 1;
  end loop;

  return coalesce(v_result, '{}'::jsonb) || jsonb_build_object(
    'protocol', 'GM_UPDATE_V2',
    'memory_saved', true,
    'atlas_saved', v_atlas_count,
    'journal_saved', v_journal_count
  );
end;
$_$;


ALTER FUNCTION "public"."dnd_apply_gm_update_v2"("p_room_code" "text", "p_gm_key" "text", "p_reply" "text", "p_update" "jsonb", "p_world_state" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."dnd_calculated_max_hp"("p_level" integer, "p_con_score" integer, "p_hit_die" integer) RETURNS integer
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO 'public'
    AS $$
  select greatest(1, coalesce(p_hit_die, 8) + floor((coalesce(p_con_score, 10) - 10)::numeric / 2)::integer)
       + greatest(0, coalesce(p_level, 1) - 1)
         * greatest(1, floor(coalesce(p_hit_die, 8)::numeric / 2)::integer + 1
                      + floor((coalesce(p_con_score, 10) - 10)::numeric / 2)::integer);
$$;


ALTER FUNCTION "public"."dnd_calculated_max_hp"("p_level" integer, "p_con_score" integer, "p_hit_die" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."dnd_create_room"("p_room_name" "text", "p_player_name" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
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
$$;


ALTER FUNCTION "public"."dnd_create_room"("p_room_name" "text", "p_player_name" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."dnd_get_journal_archive"("p_room_code" "text", "p_invite_key" "text", "p_source_message_id" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_result jsonb;
begin
  select jsonb_build_object(
    'source_message_id', j.source_message_id,
    'chapter_title', j.chapter_title,
    'title', j.title,
    'full_text', j.full_text
  )
  into v_result
  from public.dnd_campaign_journal j
  join public.dnd_rooms r on r.id = j.room_id
  where r.room_code = upper(trim(p_room_code))
    and r.invite_key = trim(p_invite_key)
    and j.source_message_id = trim(p_source_message_id)
    and j.full_text <> '';

  if v_result is null then
    raise exception 'Arsiv anlatisi bulunamadi veya davet anahtari hatali.';
  end if;
  return v_result;
end;
$$;


ALTER FUNCTION "public"."dnd_get_journal_archive"("p_room_code" "text", "p_invite_key" "text", "p_source_message_id" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."dnd_get_snapshot"("p_room_code" "text", "p_invite_key" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_room public.dnd_rooms%rowtype;
  v_players jsonb;
  v_messages jsonb;
  v_atlas jsonb;
  v_journal jsonb;
begin
  select * into v_room
  from public.dnd_rooms
  where room_code = upper(trim(p_room_code)) and invite_key = trim(p_invite_key);

  if v_room.id is null then
    raise exception 'Oda bulunamadi veya davet anahtari hatali.';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', p.id,
    'display_name', p.display_name,
    'role', p.role,
    'character', p.character,
    'created_at', p.created_at
  ) order by p.created_at), '[]'::jsonb)
  into v_players
  from public.dnd_players p where p.room_id = v_room.id;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', q.id,
    'turn_no', q.turn_no,
    'player_id', q.player_id,
    'kind', q.kind,
    'content', q.content,
    'created_at', q.created_at
  ) order by q.id), '[]'::jsonb)
  into v_messages
  from (
    select * from public.dnd_messages
    where room_id = v_room.id
    order by id desc
    limit 80
  ) q;

  select coalesce(jsonb_agg(jsonb_build_object(
    'entry_key', a.entry_key,
    'entry_type', a.entry_type,
    'name', a.name,
    'summary', a.summary,
    'details', a.details,
    'status', a.status,
    'quotes', coalesce(a.quotes, '[]'::jsonb),
    'updated_turn', a.updated_turn
  ) order by a.updated_at desc, a.name), '[]'::jsonb)
  into v_atlas
  from (
    select * from public.dnd_atlas_entries
    where room_id = v_room.id
    order by updated_at desc
    limit 100
  ) a;

  select coalesce(jsonb_agg(jsonb_build_object(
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
  ) order by j.turn_no desc, j.updated_at desc), '[]'::jsonb)
  into v_journal
  from (
    select * from public.dnd_campaign_journal
    where room_id = v_room.id
    order by turn_no desc, updated_at desc
    limit 120
  ) j;

  return jsonb_build_object(
    'room', jsonb_build_object(
      'id', v_room.id,
      'room_code', v_room.room_code,
      'room_name', v_room.room_name,
      'turn_no', v_room.turn_no,
      'world_state', v_room.world_state,
      'gm_memory', coalesce(v_room.gm_memory, '{}'::jsonb),
      'created_at', v_room.created_at
    ),
    'players', v_players,
    'messages', v_messages,
    'atlas', v_atlas,
    'journal', v_journal
  );
end;
$$;


ALTER FUNCTION "public"."dnd_get_snapshot"("p_room_code" "text", "p_invite_key" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."dnd_join_room"("p_room_code" "text", "p_invite_key" "text", "p_display_name" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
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
$$;


ALTER FUNCTION "public"."dnd_join_room"("p_room_code" "text", "p_invite_key" "text", "p_display_name" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."dnd_level_for_xp"("p_xp" integer) RETURNS integer
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO 'public'
    AS $$
  select case
    when coalesce(p_xp, 0) >= 355000 then 20
    when coalesce(p_xp, 0) >= 305000 then 19
    when coalesce(p_xp, 0) >= 265000 then 18
    when coalesce(p_xp, 0) >= 225000 then 17
    when coalesce(p_xp, 0) >= 195000 then 16
    when coalesce(p_xp, 0) >= 165000 then 15
    when coalesce(p_xp, 0) >= 140000 then 14
    when coalesce(p_xp, 0) >= 120000 then 13
    when coalesce(p_xp, 0) >= 100000 then 12
    when coalesce(p_xp, 0) >= 85000 then 11
    when coalesce(p_xp, 0) >= 64000 then 10
    when coalesce(p_xp, 0) >= 48000 then 9
    when coalesce(p_xp, 0) >= 34000 then 8
    when coalesce(p_xp, 0) >= 23000 then 7
    when coalesce(p_xp, 0) >= 14000 then 6
    when coalesce(p_xp, 0) >= 6500 then 5
    when coalesce(p_xp, 0) >= 2700 then 4
    when coalesce(p_xp, 0) >= 900 then 3
    when coalesce(p_xp, 0) >= 300 then 2
    else 1
  end;
$$;


ALTER FUNCTION "public"."dnd_level_for_xp"("p_xp" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."dnd_publish_gm_reply"("p_room_code" "text", "p_gm_key" "text", "p_reply" "text", "p_world_state" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_room public.dnd_rooms%rowtype;
begin
  select * into v_room from public.dnd_rooms
  where room_code = upper(trim(p_room_code)) and gm_key = trim(p_gm_key);
  if v_room.id is null then raise exception 'GM anahtarı hatalı.'; end if;
  if coalesce(length(trim(p_reply)), 0) = 0 then raise exception 'GM yanıtı boş olamaz.'; end if;

  insert into public.dnd_messages(room_id, turn_no, player_id, kind, content)
  values (v_room.id, v_room.turn_no, v_room.gm_member_id, 'gm', trim(p_reply));

  update public.dnd_rooms
  set turn_no = turn_no + 1,
      world_state = coalesce(nullif(trim(p_world_state), ''), world_state)
  where id = v_room.id;

  return jsonb_build_object('ok', true, 'next_turn_no', v_room.turn_no + 1);
end;
$$;


ALTER FUNCTION "public"."dnd_publish_gm_reply"("p_room_code" "text", "p_gm_key" "text", "p_reply" "text", "p_world_state" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."dnd_publish_gm_reply_v2"("p_room_code" "text", "p_gm_key" "text", "p_reply" "text", "p_world_state" "text", "p_character_updates" "jsonb") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
  v_room public.dnd_rooms%rowtype;
  v_update jsonb;
  v_player_id uuid;
  v_character jsonb;
  v_xp_old integer;
  v_xp_new integer;
  v_xp_delta integer;
  v_old_level integer;
  v_new_level integer;
  v_con_score integer;
  v_hit_die integer;
  v_old_max_hp integer;
  v_new_max_hp integer;
  v_old_hp integer;
  v_hp_delta integer;
  v_new_hp integer;
  v_updated_count integer := 0;
begin
  select * into v_room
  from public.dnd_rooms
  where room_code = upper(trim(p_room_code)) and gm_key = trim(p_gm_key);

  if v_room.id is null then
    raise exception 'GM anahtarı hatalı veya oda bulunamadı.';
  end if;
  if coalesce(length(trim(p_reply)), 0) = 0 then
    raise exception 'GM yanıtı boş olamaz.';
  end if;
  if p_character_updates is null or jsonb_typeof(p_character_updates) <> 'array' then
    raise exception 'Karakter güncelleme listesi JSON array olmalıdır.';
  end if;

  -- Oyuncu karakterlerinin XP ve HP güncellemeleri, GM anahtarı doğrulandıktan sonra uygulanır.
  for v_update in
    select value from jsonb_array_elements(p_character_updates) as updates(value)
  loop
    v_player_id := nullif(v_update->>'player_id', '')::uuid;
    if v_player_id is null then
      raise exception 'GM durum bloğunda player_id eksik.';
    end if;

    select coalesce(character, '{}'::jsonb)
      into v_character
      from public.dnd_players
     where id = v_player_id and room_id = v_room.id and role = 'player';

    if not found then
      raise exception 'GM durum bloğundaki oyuncu bu odada bulunamadı: %', v_player_id;
    end if;

    v_xp_old := greatest(0, coalesce(nullif(v_character->>'xp', '')::integer, public.dnd_xp_threshold_for_level(nullif(v_character->>'level', '')::integer), 0));
    v_xp_delta := coalesce(nullif(v_update->>'xp_delta', '')::integer, 0);
    v_xp_new := greatest(0, v_xp_old + v_xp_delta);

    v_old_level := greatest(1, coalesce(nullif(v_character->>'level', '')::integer, public.dnd_level_for_xp(v_xp_old)));
    v_new_level := public.dnd_level_for_xp(v_xp_new);
    v_con_score := greatest(3, least(20, coalesce(nullif(v_character->'abilityScores'->>'con', '')::integer, 10)));

    v_hit_die := coalesce(nullif(v_character->>'hitDie', '')::integer,
      case coalesce(v_character->>'class', '')
        when 'Barbarian' then 12
        when 'Fighter' then 10
        when 'Paladin' then 10
        when 'Ranger' then 10
        when 'Bard' then 8
        when 'Cleric' then 8
        when 'Druid' then 8
        when 'Monk' then 8
        when 'Rogue' then 8
        when 'Warlock' then 8
        when 'Sorcerer' then 6
        when 'Wizard' then 6
        else 8
      end);
    if v_hit_die not in (6, 8, 10, 12) then v_hit_die := 8; end if;

    v_old_max_hp := coalesce(nullif(v_character->>'maxHp', '')::integer,
      public.dnd_calculated_max_hp(v_old_level, v_con_score, v_hit_die));
    v_new_max_hp := public.dnd_calculated_max_hp(v_new_level, v_con_score, v_hit_die);
    v_old_hp := greatest(0, coalesce(nullif(v_character->>'hp', '')::integer, v_old_max_hp));
    v_hp_delta := coalesce(nullif(v_update->>'hp_delta', '')::integer, 0);

    -- Seviye atlayınca artan maksimum can, mevcut cana da eklenir; ardından hasar/iyileştirme uygulanır.
    v_new_hp := least(v_new_max_hp, greatest(0, v_old_hp + (v_new_max_hp - v_old_max_hp) + v_hp_delta));

    update public.dnd_players
       set character = v_character || jsonb_build_object(
         'xp', v_xp_new,
         'level', v_new_level,
         'maxHp', v_new_max_hp,
         'hp', v_new_hp,
         'hitDie', v_hit_die
       )
     where id = v_player_id and room_id = v_room.id;

    v_updated_count := v_updated_count + 1;
  end loop;
  insert into public.dnd_messages(room_id, turn_no, player_id, kind, content)
  values (v_room.id, v_room.turn_no, null, 'gm', trim(p_reply));

  update public.dnd_rooms
     set turn_no = turn_no + 1,
         world_state = coalesce(nullif(trim(p_world_state), ''), world_state)
   where id = v_room.id;

  return jsonb_build_object(
    'ok', true,
    'next_turn_no', v_room.turn_no + 1,
    'characters_updated', v_updated_count
  );
end;
$$;


ALTER FUNCTION "public"."dnd_publish_gm_reply_v2"("p_room_code" "text", "p_gm_key" "text", "p_reply" "text", "p_world_state" "text", "p_character_updates" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."dnd_roll_ability_check"("p_room_code" "text", "p_invite_key" "text", "p_member_id" "uuid", "p_ability" "text", "p_add_proficiency" boolean DEFAULT false, "p_context" "text" DEFAULT ''::"text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
  v_room public.dnd_rooms%rowtype;
  v_display_name text;
  v_character jsonb;
  v_level integer;
  v_score integer;
  v_ability_modifier integer;
  v_proficiency_bonus integer;
  v_modifier integer;
  v_roll integer;
  v_total integer;
  v_context text;
  v_ability_label text;
  v_content text;
begin
  select * into v_room from public.dnd_rooms
   where room_code = upper(trim(p_room_code)) and invite_key = trim(p_invite_key);
  if v_room.id is null then raise exception 'Oda doğrulanamadı.'; end if;

  select display_name, coalesce(character, '{}'::jsonb)
    into v_display_name, v_character
    from public.dnd_players
   where id = p_member_id and room_id = v_room.id and role = 'player';
  if not found then raise exception 'Yetenek zarı atmak için odada bir oyuncu olmalısın.'; end if;

  if p_ability is null or p_ability not in ('str','dex','con','int','wis','cha') then
    raise exception 'Geçersiz yetenek seçimi.';
  end if;
  if coalesce(v_character->>'name','') = '' then
    raise exception 'Önce karakterini oluşturmalısın.';
  end if;

  v_score := nullif(v_character->'abilityScores'->>p_ability,'')::integer;
  if v_score is null or v_score < 3 or v_score > 20 then
    raise exception 'Karakterin bu yetenek için geçerli bir değere sahip değil.';
  end if;

  v_level := greatest(1, least(20, coalesce(nullif(v_character->>'level','')::integer,1)));
  v_ability_modifier := floor((v_score - 10)::numeric / 2)::integer;
  v_proficiency_bonus := floor((v_level - 1)::numeric / 4)::integer + 2;
  v_modifier := v_ability_modifier + case when coalesce(p_add_proficiency,false) then v_proficiency_bonus else 0 end;

  v_ability_label := case p_ability
    when 'str' then 'Güç'
    when 'dex' then 'Çeviklik'
    when 'con' then 'Dayanıklılık'
    when 'int' then 'Zekâ'
    when 'wis' then 'Bilgelik'
    when 'cha' then 'Karizma'
  end;
  v_roll := floor(random()*20)::integer + 1;
  v_total := v_roll + v_modifier;
  v_context := left(concat_ws(' · ',
    v_ability_label || ' yetenek kontrolü',
    nullif(trim(coalesce(p_context,'')),''),
    case when coalesce(p_add_proficiency,false) then 'Yeterlilik +' || v_proficiency_bonus else null end
  ), 180);

  v_content := format('🎲 %s: D20 [%s]%s · %s = %s',
    v_display_name,
    v_roll,
    case when v_modifier = 0 then ''
         when v_modifier > 0 then format(' + %s',v_modifier)
         else format(' − %s',abs(v_modifier)) end,
    v_context,
    v_total
  );

  insert into public.dnd_messages(room_id,turn_no,player_id,kind,content)
  values(v_room.id,v_room.turn_no,p_member_id,'roll',v_content);

  return jsonb_build_object(
    'roll',v_roll,
    'ability',p_ability,
    'ability_score',v_score,
    'ability_modifier',v_ability_modifier,
    'proficiency_bonus',case when coalesce(p_add_proficiency,false) then v_proficiency_bonus else 0 end,
    'modifier',v_modifier,
    'total',v_total,
    'content',v_content
  );
end;
$$;


ALTER FUNCTION "public"."dnd_roll_ability_check"("p_room_code" "text", "p_invite_key" "text", "p_member_id" "uuid", "p_ability" "text", "p_add_proficiency" boolean, "p_context" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."dnd_roll_dice"("p_room_code" "text", "p_invite_key" "text", "p_member_id" "uuid", "p_sides" integer, "p_count" integer, "p_modifier" integer DEFAULT 0, "p_context" "text" DEFAULT ''::"text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
  v_room public.dnd_rooms%rowtype;
  v_display_name text;
  v_rolls integer[] := '{}'::integer[];
  v_i integer;
  v_roll integer;
  v_sum integer := 0;
  v_modifier integer;
  v_total integer;
  v_context text;
  v_content text;
begin
  select * into v_room from public.dnd_rooms
   where room_code = upper(trim(p_room_code)) and invite_key = trim(p_invite_key);
  if v_room.id is null then raise exception 'Oda doğrulanamadı.'; end if;
  select display_name into v_display_name from public.dnd_players
   where id=p_member_id and room_id=v_room.id and role='player';
  if not found then raise exception 'Zar atmak için odada bir oyuncu olmalısın.'; end if;
  if p_sides not in (4,6,8,10,12,20,100) then raise exception 'Zar türü d4, d6, d8, d10, d12, d20 veya d100 olmalıdır.'; end if;
  if p_count is null or p_count < 1 or p_count > 10 then raise exception 'Bir seferde 1–10 zar atabilirsin.'; end if;
  v_modifier := greatest(-100,least(100,coalesce(p_modifier,0)));
  v_context := left(coalesce(trim(p_context),''),100);
  for v_i in 1..p_count loop
    v_roll := floor(random()*p_sides)::integer + 1;
    v_rolls := array_append(v_rolls,v_roll);
    v_sum := v_sum + v_roll;
  end loop;
  v_total := v_sum + v_modifier;
  v_content := format('🎲 %s: %s d%s → [%s]%s%s = %s',
    v_display_name, p_count, p_sides, array_to_string(v_rolls, ', '),
    case when v_modifier=0 then '' else format(' %s %s',case when v_modifier>0 then '+' else '−' end,abs(v_modifier)) end,
    case when v_context='' then '' else ' · '||v_context end, v_total);
  insert into public.dnd_messages(room_id,turn_no,player_id,kind,content)
  values(v_room.id,v_room.turn_no,p_member_id,'roll',v_content);
  return jsonb_build_object('rolls',to_jsonb(v_rolls),'modifier',v_modifier,'total',v_total,'content',v_content);
end;
$$;


ALTER FUNCTION "public"."dnd_roll_dice"("p_room_code" "text", "p_invite_key" "text", "p_member_id" "uuid", "p_sides" integer, "p_count" integer, "p_modifier" integer, "p_context" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."dnd_save_character"("p_room_code" "text", "p_invite_key" "text", "p_member_id" "uuid", "p_character" "jsonb") RETURNS boolean
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_room_id uuid;
begin
  select id into v_room_id from public.dnd_rooms
  where room_code = upper(trim(p_room_code)) and invite_key = trim(p_invite_key);
  if v_room_id is null then raise exception 'Oda doğrulanamadı.'; end if;

  update public.dnd_players
  set character = coalesce(p_character, '{}'::jsonb)
  where id = p_member_id and room_id = v_room_id and role = 'player';

  if not found then raise exception 'Karakter güncellenemedi.'; end if;
  return true;
end;
$$;


ALTER FUNCTION "public"."dnd_save_character"("p_room_code" "text", "p_invite_key" "text", "p_member_id" "uuid", "p_character" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."dnd_save_character_v2"("p_room_code" "text", "p_invite_key" "text", "p_member_id" "uuid", "p_character" "jsonb") RETURNS boolean
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $_$
declare
  v_room_id uuid;
  v_existing jsonb;
  v_xp integer;
  v_level integer;
  v_class text;
  v_race text;
  v_subclass text;
  v_subclass_name text;
  v_subclass_unlock integer;
  v_subclasses text[];
  v_asi_levels integer[];
  v_asi_choices jsonb;
  v_choice jsonb;
  v_choice_level integer;
  v_choice_type text;
  v_mode text;
  v_a text;
  v_b text;
  v_feat text;
  v_seen_levels integer[] := array[]::integer[];
  v_base jsonb;
  v_racial jsonb;
  v_asi jsonb := '{"str":0,"dex":0,"con":0,"int":0,"wis":0,"cha":0}'::jsonb;
  v_class_bonus jsonb := '{"str":0,"dex":0,"con":0,"int":0,"wis":0,"cha":0}'::jsonb;
  v_expected jsonb;
  v_ability jsonb;
  v_key text;
  v_score integer;
  v_point_cost integer;
  v_stat_count integer;
  v_ability_method text;
  v_hit_die integer;
  v_con_score integer;
  v_max_hp integer;
  v_hp integer;
  v_old_max_hp integer;
  v_old_con_score integer;
  v_old_hp integer;
  v_character jsonb;
  v_r1 text;
  v_r2 text;
  v_add integer;
begin
  if p_character is null or jsonb_typeof(p_character) is distinct from 'object' then
    raise exception 'Karakter verisi JSON nesnesi olmali.';
  end if;

  select id into v_room_id
    from public.dnd_rooms
   where room_code = upper(trim(p_room_code)) and invite_key = trim(p_invite_key);
  if v_room_id is null then raise exception 'Oda dogrulanamadi.'; end if;

  select coalesce(character, '{}'::jsonb) into v_existing
    from public.dnd_players
   where id = p_member_id and room_id = v_room_id and role = 'player';
  if not found then raise exception 'Karakter guncellenemedi.'; end if;

  -- XP oyuncu tarafindan degistirilemez; GM_UPDATE_V1 tek yetkili kaynaktir.
  v_xp := greatest(0, coalesce(
    nullif(v_existing->>'xp', '')::integer,
    public.dnd_xp_threshold_for_level(nullif(v_existing->>'level', '')::integer), 0));
  v_level := public.dnd_level_for_xp(v_xp);

  v_class := coalesce(p_character->>'class', v_existing->>'class', '');
  if coalesce(nullif(v_existing->>'class',''),'') <> '' and v_class is distinct from (v_existing->>'class') then
    raise exception 'Bu surumde karakter sinifi sonradan degistirilemez; coklu siniflandirma henuz desteklenmiyor.';
  end if;
  if v_class not in ('Barbarian','Bard','Cleric','Druid','Fighter','Monk','Paladin','Ranger','Rogue','Sorcerer','Warlock','Wizard') then
    raise exception 'Gecerli bir D&D 5e sinifi secilmelidir.';
  end if;
  v_race := coalesce(p_character->>'race', '');
  v_r1 := coalesce(p_character->>'racialBonus1', 'str');
  v_r2 := coalesce(p_character->>'racialBonus2', 'dex');

  v_base := case when jsonb_typeof(p_character->'baseAbilityScores') = 'object'
                 then p_character->'baseAbilityScores' else p_character->'abilityScores' end;
  v_ability := p_character->'abilityScores';
  if jsonb_typeof(v_base) is distinct from 'object' or jsonb_typeof(v_ability) is distinct from 'object' then
    raise exception 'Alti temel yetenek puani girilmelidir.';
  end if;

  select count(*) into v_stat_count from jsonb_each(v_base) e
   where e.key in ('str','dex','con','int','wis','cha');
  if v_stat_count <> 6 or (select count(*) from jsonb_each(v_base)) <> 6 then
    raise exception 'Temel dagilimda tam olarak STR, DEX, CON, INT, WIS ve CHA bulunmalidir.';
  end if;
  if exists (select 1 from jsonb_each_text(v_base) e
             where e.value !~ '^[0-9]+$' or e.value::integer < 8 or e.value::integer > 15) then
    raise exception 'Irk bonusu oncesi temel yetenek degerleri 8 ile 15 arasinda olmalidir.';
  end if;

  v_ability_method := coalesce(p_character->>'abilityMethod', 'pointbuy');
  if v_ability_method <> 'pointbuy' then
    raise exception 'Bu GM Masasi surumunde 27 puanlik Point Buy kullanilir.';
  end if;
  select coalesce(sum(case e.value::integer
    when 8 then 0 when 9 then 1 when 10 then 2 when 11 then 3
    when 12 then 4 when 13 then 5 when 14 then 7 when 15 then 9 else 99 end), 999)
    into v_point_cost from jsonb_each_text(v_base) e;
  if v_point_cost <> 27 then
    raise exception 'Point Buy tam 27 puan olmali (su an % puan harcandi).', v_point_cost;
  end if;

  -- Irk bonuslarini istemciden gelen deger yerine sunucu tarafinda tekrar hesapla.
  v_racial := '{"str":0,"dex":0,"con":0,"int":0,"wis":0,"cha":0}'::jsonb;
  case v_race
    when 'Human' then v_racial := '{"str":1,"dex":1,"con":1,"int":1,"wis":1,"cha":1}'::jsonb;
    when 'Hill Dwarf' then v_racial := '{"str":0,"dex":0,"con":2,"int":0,"wis":1,"cha":0}'::jsonb;
    when 'Mountain Dwarf' then v_racial := '{"str":2,"dex":0,"con":2,"int":0,"wis":0,"cha":0}'::jsonb;
    when 'High Elf' then v_racial := '{"str":0,"dex":2,"con":0,"int":1,"wis":0,"cha":0}'::jsonb;
    when 'Wood Elf' then v_racial := '{"str":0,"dex":2,"con":0,"int":0,"wis":1,"cha":0}'::jsonb;
    when 'Drow' then v_racial := '{"str":0,"dex":2,"con":0,"int":0,"wis":0,"cha":1}'::jsonb;
    when 'Lightfoot Halfling' then v_racial := '{"str":0,"dex":2,"con":0,"int":0,"wis":0,"cha":1}'::jsonb;
    when 'Stout Halfling' then v_racial := '{"str":0,"dex":2,"con":1,"int":0,"wis":0,"cha":0}'::jsonb;
    when 'Forest Gnome' then v_racial := '{"str":0,"dex":1,"con":0,"int":2,"wis":0,"cha":0}'::jsonb;
    when 'Rock Gnome' then v_racial := '{"str":0,"dex":0,"con":1,"int":2,"wis":0,"cha":0}'::jsonb;
    when 'Half-Orc' then v_racial := '{"str":2,"dex":0,"con":1,"int":0,"wis":0,"cha":0}'::jsonb;
    when 'Tiefling' then v_racial := '{"str":0,"dex":0,"con":0,"int":1,"wis":0,"cha":2}'::jsonb;
    when 'Dragonborn' then v_racial := '{"str":2,"dex":0,"con":0,"int":0,"wis":0,"cha":1}'::jsonb;
    when 'Half-Elf' then
      if v_r1 not in ('str','dex','con','int','wis') or v_r2 not in ('str','dex','con','int','wis') or v_r1 = v_r2 then
        raise exception 'Yari Elf, Karizma disinda birbirinden farkli iki +1 ozellik secmelidir.';
      end if;
      v_racial := jsonb_set(jsonb_set(jsonb_set(v_racial, '{cha}', '2'::jsonb), array[v_r1], '1'::jsonb), array[v_r2], '1'::jsonb);
    else raise exception 'Desteklenmeyen irk: %', coalesce(v_race, '(bos)');
  end case;

  -- Her sinifin 2014 PHB alt sinif acilma seviyesi ve ASI seviyeleri farklidir.
  v_subclass_unlock := case when v_class in ('Cleric','Sorcerer','Warlock') then 1
                            when v_class in ('Druid','Wizard') then 2 else 3 end;
  v_asi_levels := case
    when v_class = 'Fighter' then array[4,6,8,12,14,16,19]
    when v_class = 'Rogue' then array[4,8,10,12,16,19]
    else array[4,8,12,16,19] end;
  v_subclass := coalesce(p_character->>'subclass', '');
  v_subclass_name := trim(coalesce(p_character->>'subclassName', ''));
  -- Alt sinif secimi bir kez yapildiginda karakterin geri kalan ilerlemesinde degistirilemez.
  if coalesce(nullif(v_existing->>'subclass',''),'') <> ''
     and v_subclass is distinct from (v_existing->>'subclass') then
    raise exception 'Alt sinif secimi daha once kaydedilmis; temel kurallarda sonradan degistirilemez.';
  end if;
  if coalesce(v_existing->>'subclass','') = 'custom'
     and lower(trim(coalesce(v_existing->>'subclassName',''))) <> lower(v_subclass_name) then
    raise exception 'Ev yapimi hami/alt sinif adi kaydedildikten sonra degistirilemez.';
  end if;
  if v_level >= v_subclass_unlock and v_subclass = '' then
    raise exception 'Seviye % icin % secimi gerekli.', v_subclass_unlock,
      case v_class when 'Cleric' then 'Ilahi Alan' when 'Sorcerer' then 'Buyu Kokeni' when 'Warlock' then 'Diger Dunya Hamisi'
        when 'Druid' then 'Druid Cemberi' when 'Wizard' then 'Gizemli Gelenek' else 'Alt sinif' end;
  end if;
  if v_subclass <> '' and v_subclass <> 'custom' then
    v_subclasses := case v_class
      when 'Barbarian' then array['berserker','totem']
      when 'Bard' then array['lore','valor']
      when 'Cleric' then array['knowledge','life','light','nature','tempest','trickery','war']
      when 'Druid' then array['land','moon']
      when 'Fighter' then array['champion','battle_master','eldritch_knight']
      when 'Monk' then array['open_hand','shadow','four_elements']
      when 'Paladin' then array['devotion','ancients','vengeance']
      when 'Ranger' then array['hunter','beast_master']
      when 'Rogue' then array['thief','assassin','arcane_trickster']
      when 'Sorcerer' then array['draconic','wild_magic']
      when 'Warlock' then array['archfey','fiend','great_old_one','hexblade']
      when 'Wizard' then array['abjuration','conjuration','divination','enchantment','evocation','illusion','necromancy','transmutation']
      else array[]::text[] end;
    if not (v_subclass = any(v_subclasses)) then raise exception 'Secilen alt sinif bu sinifa ait degil.'; end if;
  elsif v_subclass = 'custom' then
    if v_subclass_name = '' then raise exception 'Ev yapimi alt sinif/hami icin bir ad girilmelidir.'; end if;
  elsif v_subclass <> '' then
    raise exception 'Gecersiz alt sinif secimi.';
  end if;

  -- ASI / Feat secimlerini tek tek dogrula ve bonuslari sunucuda yeniden topla.
  v_asi_choices := coalesce(p_character->'asiChoices', '[]'::jsonb);
  if jsonb_typeof(v_asi_choices) is distinct from 'array' then raise exception 'asiChoices bir JSON dizisi olmali.'; end if;
  if jsonb_array_length(v_asi_choices) > 7 then raise exception 'Cok fazla ASI/Feat secimi.'; end if;
  for v_choice in select value from jsonb_array_elements(v_asi_choices) as a(value) loop
    if jsonb_typeof(v_choice) is distinct from 'object' then raise exception 'ASI secimi JSON nesnesi olmali.'; end if;
    if coalesce(v_choice->>'level','') !~ '^[0-9]+$' then raise exception 'ASI seciminde seviye eksik veya gecersiz.'; end if;
    v_choice_level := (v_choice->>'level')::integer;
    if v_choice_level > v_level or not (v_choice_level = any(v_asi_levels)) then
      raise exception 'Seviye % bu sinif icin gecerli bir Yetenek Puani Artisi seviyesi degil.', v_choice_level;
    end if;
    if v_choice_level = any(v_seen_levels) then raise exception 'Seviye % icin birden fazla ASI/Feat secimi var.', v_choice_level; end if;
    v_seen_levels := array_append(v_seen_levels, v_choice_level);
    v_choice_type := coalesce(v_choice->>'type','');
    if v_choice_type = 'feat' then
      v_feat := trim(coalesce(v_choice->>'featName',''));
      if v_feat = '' or length(v_feat) > 100 then raise exception 'Feat secimi icin 1-100 karakterlik bir ad yaz.'; end if;
      v_a := coalesce(v_choice->>'featAbility','');
      if v_a <> '' then
        if v_a not in ('str','dex','con','int','wis','cha') then raise exception 'Feat ozellik artisi gecersiz.'; end if;
        v_asi := jsonb_set(v_asi, array[v_a], to_jsonb((v_asi->>v_a)::integer + 1), true);
      end if;
    elsif v_choice_type = 'ability' then
      v_mode := coalesce(v_choice->>'mode','');
      v_a := coalesce(v_choice->>'abilityA','');
      v_b := coalesce(v_choice->>'abilityB','');
      if v_a not in ('str','dex','con','int','wis','cha') then raise exception 'ASI icin ilk ozellik gecersiz.'; end if;
      if v_mode = 'plus2' then
        v_asi := jsonb_set(v_asi, array[v_a], to_jsonb((v_asi->>v_a)::integer + 2), true);
      elsif v_mode = 'plus1two' then
        if v_b not in ('str','dex','con','int','wis','cha') or v_a = v_b then raise exception 'Iki +1 secimi farkli ve gecerli ozellikler olmali.'; end if;
        v_asi := jsonb_set(v_asi, array[v_a], to_jsonb((v_asi->>v_a)::integer + 1), true);
        v_asi := jsonb_set(v_asi, array[v_b], to_jsonb((v_asi->>v_b)::integer + 1), true);
      else raise exception 'ASI modu plus2 veya plus1two olmali.';
      end if;
    else
      raise exception 'ASI secim tipi ability veya feat olmali.';
    end if;
  end loop;

  v_class_bonus := case when v_class = 'Barbarian' and v_level >= 20
    then '{"str":4,"dex":0,"con":4,"int":0,"wis":0,"cha":0}'::jsonb
    else '{"str":0,"dex":0,"con":0,"int":0,"wis":0,"cha":0}'::jsonb end;

  v_expected := '{}'::jsonb;
  foreach v_key in array array['str','dex','con','int','wis','cha'] loop
    v_score := (v_base->>v_key)::integer
      + (v_racial->>v_key)::integer
      + (v_asi->>v_key)::integer
      + (v_class_bonus->>v_key)::integer;
    if v_score > (case when v_class = 'Barbarian' and v_level >= 20 and v_key in ('str','con') then 24 else 20 end) then
      raise exception '% yetenek degeri izin verilen ust siniri asiyor.', upper(v_key);
    end if;
    v_expected := v_expected || jsonb_build_object(v_key, v_score);
  end loop;
  if v_ability is distinct from v_expected then
    raise exception 'Nihai yetenek degerleri temel puan + irk bonususu + kayitli ASI + sinif ozelligiyle eslesmiyor. Karakter sayfasini yenileyip yeniden kaydet.';
  end if;

  v_hit_die := case v_class when 'Barbarian' then 12 when 'Fighter' then 10 when 'Paladin' then 10 when 'Ranger' then 10
    when 'Bard' then 8 when 'Cleric' then 8 when 'Druid' then 8 when 'Monk' then 8 when 'Rogue' then 8 when 'Warlock' then 8
    when 'Sorcerer' then 6 when 'Wizard' then 6 else 8 end;
  v_con_score := greatest(3, least(case when v_class='Barbarian' and v_level>=20 then 24 else 20 end, (v_expected->>'con')::integer));
  v_max_hp := public.dnd_calculated_max_hp(v_level, v_con_score, v_hit_die);
  if v_existing ? 'maxHp' then
    v_old_con_score := greatest(3, least(case when v_class='Barbarian' and v_level>=20 then 24 else 20 end,
      coalesce(nullif(v_existing->'abilityScores'->>'con','')::integer, nullif(v_existing->'baseAbilityScores'->>'con','')::integer, 10)));
    v_old_max_hp := greatest(1, coalesce(nullif(v_existing->>'maxHp','')::integer, public.dnd_calculated_max_hp(v_level, v_old_con_score, v_hit_die)));
    v_old_hp := greatest(0, coalesce(nullif(p_character->>'hp','')::integer, nullif(v_existing->>'hp','')::integer, v_old_max_hp));
    -- CON modifieri artisi/azalisi, D&D 5e kuralina gore her kazanilmis seviye icin maksimum ve mevcut cani etkiler.
    v_hp := least(v_max_hp, greatest(0, v_old_hp + (v_max_hp - v_old_max_hp)));
  else
    v_hp := least(v_max_hp, greatest(0, coalesce(nullif(p_character->>'hp','')::integer, v_max_hp)));
  end if;
  v_character := p_character || jsonb_build_object(
    'xp',v_xp,'level',v_level,'hitDie',v_hit_die,'maxHp',v_max_hp,'hp',v_hp,
    'abilityMethod','pointbuy','racialBonuses',v_racial,'asiBonuses',v_asi,
    'classFeatureBonuses',v_class_bonus,'abilityScores',v_expected,
    'asiChoices',v_asi_choices,'featChoices',coalesce((select jsonb_agg(x.value) from jsonb_array_elements(v_asi_choices) x(value) where x.value->>'type'='feat'),'[]'::jsonb),
    'subclass',v_subclass,'subclassName',v_subclass_name
  );

  update public.dnd_players set character = v_character
   where id = p_member_id and room_id = v_room_id and role = 'player';
  return true;
end;
$_$;


ALTER FUNCTION "public"."dnd_save_character_v2"("p_room_code" "text", "p_invite_key" "text", "p_member_id" "uuid", "p_character" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."dnd_submit_action"("p_room_code" "text", "p_invite_key" "text", "p_member_id" "uuid", "p_content" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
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
$$;


ALTER FUNCTION "public"."dnd_submit_action"("p_room_code" "text", "p_invite_key" "text", "p_member_id" "uuid", "p_content" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."dnd_update_quick_stats"("p_room_code" "text", "p_invite_key" "text", "p_member_id" "uuid", "p_hp" integer, "p_xp" integer) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
declare
  v_room_id uuid;
  v_character jsonb;
  v_xp integer;
  v_level integer;
  v_con integer;
  v_hit_die integer;
  v_max_hp integer;
  v_hp integer;
begin
  select id into v_room_id from public.dnd_rooms
   where room_code = upper(trim(p_room_code)) and invite_key = trim(p_invite_key);
  if v_room_id is null then raise exception 'Oda doğrulanamadı.'; end if;

  select coalesce(character, '{}'::jsonb) into v_character
    from public.dnd_players
   where id = p_member_id and room_id = v_room_id and role = 'player';
  if not found then raise exception 'Oyuncu bu odada bulunamadı.'; end if;
  if p_xp is null or p_xp < 0 or p_xp > 99999999 then raise exception 'XP 0 ile 99.999.999 arasında olmalıdır.'; end if;
  if p_hp is null or p_hp < 0 then raise exception 'Can negatif olamaz.'; end if;

  v_xp := p_xp;
  v_level := public.dnd_level_for_xp(v_xp);
  v_con := greatest(3, least(20, coalesce(nullif(v_character->'abilityScores'->>'con','')::integer,10)));
  v_hit_die := coalesce(nullif(v_character->>'hitDie','')::integer, 8);
  if v_hit_die not in (6,8,10,12) then v_hit_die := 8; end if;
  v_max_hp := public.dnd_calculated_max_hp(v_level,v_con,v_hit_die);
  v_hp := least(v_max_hp,greatest(0,p_hp));
  v_character := v_character || jsonb_build_object(
    'xp',v_xp,'level',v_level,'hp',v_hp,'maxHp',v_max_hp,'hitDie',v_hit_die
  );
  update public.dnd_players set character=v_character
   where id=p_member_id and room_id=v_room_id and role='player';
  return jsonb_build_object('ok',true,'xp',v_xp,'level',v_level,'hp',v_hp,'maxHp',v_max_hp);
end;
$$;


ALTER FUNCTION "public"."dnd_update_quick_stats"("p_room_code" "text", "p_invite_key" "text", "p_member_id" "uuid", "p_hp" integer, "p_xp" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."dnd_xp_threshold_for_level"("p_level" integer) RETURNS integer
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO 'public'
    AS $$
  select case greatest(1, least(20, coalesce(p_level, 1)))
    when 20 then 355000 when 19 then 305000 when 18 then 265000 when 17 then 225000
    when 16 then 195000 when 15 then 165000 when 14 then 140000 when 13 then 120000
    when 12 then 100000 when 11 then 85000 when 10 then 64000 when 9 then 48000
    when 8 then 34000 when 7 then 23000 when 6 then 14000 when 5 then 6500
    when 4 then 2700 when 3 then 900 when 2 then 300 else 0 end;
$$;


ALTER FUNCTION "public"."dnd_xp_threshold_for_level"("p_level" integer) OWNER TO "postgres";

SET default_tablespace = '';

SET default_table_access_method = "heap";


CREATE TABLE IF NOT EXISTS "public"."dnd_atlas_entries" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "room_id" "uuid" NOT NULL,
    "entry_key" "text" NOT NULL,
    "entry_type" "text" NOT NULL,
    "name" "text" NOT NULL,
    "summary" "text" DEFAULT ''::"text" NOT NULL,
    "details" "text" DEFAULT ''::"text" NOT NULL,
    "status" "text" DEFAULT ''::"text" NOT NULL,
    "updated_turn" integer DEFAULT 0 NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "quotes" "jsonb" DEFAULT '[]'::"jsonb" NOT NULL,
    CONSTRAINT "dnd_atlas_entries_details_length" CHECK (("char_length"("details") <= 1200)),
    CONSTRAINT "dnd_atlas_entries_entry_type_check" CHECK (("entry_type" = ANY (ARRAY['npc'::"text", 'place'::"text"]))),
    CONSTRAINT "dnd_atlas_entries_key_format" CHECK (("entry_key" ~ '^(npc|place):[a-z0-9]+(-[a-z0-9]+)*$'::"text")),
    CONSTRAINT "dnd_atlas_entries_name_length" CHECK ((("char_length"("name") >= 1) AND ("char_length"("name") <= 80))),
    CONSTRAINT "dnd_atlas_entries_status_length" CHECK (("char_length"("status") <= 100)),
    CONSTRAINT "dnd_atlas_entries_summary_length" CHECK (("char_length"("summary") <= 280))
);


ALTER TABLE "public"."dnd_atlas_entries" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."dnd_campaign_journal" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "room_id" "uuid" NOT NULL,
    "event_key" "text" NOT NULL,
    "chapter_key" "text" NOT NULL,
    "chapter_title" "text" NOT NULL,
    "event_type" "text" NOT NULL,
    "title" "text" NOT NULL,
    "summary" "text" NOT NULL,
    "details" "text" DEFAULT ''::"text" NOT NULL,
    "turn_no" integer DEFAULT 0 NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "source_message_id" "text",
    "full_text" "text" DEFAULT ''::"text" NOT NULL,
    CONSTRAINT "dnd_campaign_journal_chapter_key_format" CHECK (("chapter_key" ~ '^[a-z0-9]+(-[a-z0-9]+)*$'::"text")),
    CONSTRAINT "dnd_campaign_journal_event_key_format" CHECK (("event_key" ~ '^[a-z0-9]+(-[a-z0-9]+)*$'::"text")),
    CONSTRAINT "dnd_campaign_journal_event_type_check" CHECK (("event_type" = ANY (ARRAY['battle'::"text", 'conversation'::"text", 'discovery'::"text", 'decision'::"text", 'development'::"text", 'other'::"text"]))),
    CONSTRAINT "dnd_campaign_journal_lengths" CHECK (((("char_length"("chapter_title") >= 1) AND ("char_length"("chapter_title") <= 100)) AND (("char_length"("title") >= 1) AND ("char_length"("title") <= 90)) AND (("char_length"("summary") >= 1) AND ("char_length"("summary") <= 220)) AND ("char_length"("details") <= 500)))
);


ALTER TABLE "public"."dnd_campaign_journal" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."dnd_messages" (
    "id" bigint NOT NULL,
    "room_id" "uuid" NOT NULL,
    "turn_no" integer NOT NULL,
    "player_id" "uuid",
    "kind" "text" NOT NULL,
    "content" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "dnd_messages_kind_check" CHECK (("kind" = ANY (ARRAY['action'::"text", 'gm'::"text", 'roll'::"text"])))
);


ALTER TABLE "public"."dnd_messages" OWNER TO "postgres";


ALTER TABLE "public"."dnd_messages" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "public"."dnd_messages_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."dnd_players" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "room_id" "uuid" NOT NULL,
    "display_name" "text" NOT NULL,
    "role" "text" DEFAULT 'player'::"text" NOT NULL,
    "character" "jsonb" DEFAULT '{}'::"jsonb" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "dnd_players_role_check" CHECK (("role" = ANY (ARRAY['gm'::"text", 'player'::"text"])))
);


ALTER TABLE "public"."dnd_players" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."dnd_rooms" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "room_code" "text" NOT NULL,
    "invite_key" "text" NOT NULL,
    "gm_key" "text" NOT NULL,
    "room_name" "text" NOT NULL,
    "gm_member_id" "uuid",
    "turn_no" integer DEFAULT 1 NOT NULL,
    "world_state" "text" DEFAULT ''::"text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "gm_memory" "jsonb" DEFAULT '{}'::"jsonb" NOT NULL
);


ALTER TABLE "public"."dnd_rooms" OWNER TO "postgres";


ALTER TABLE ONLY "public"."dnd_atlas_entries"
    ADD CONSTRAINT "dnd_atlas_entries_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."dnd_atlas_entries"
    ADD CONSTRAINT "dnd_atlas_entries_room_key" UNIQUE ("room_id", "entry_key");



ALTER TABLE ONLY "public"."dnd_campaign_journal"
    ADD CONSTRAINT "dnd_campaign_journal_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."dnd_campaign_journal"
    ADD CONSTRAINT "dnd_campaign_journal_room_event" UNIQUE ("room_id", "event_key");



ALTER TABLE ONLY "public"."dnd_messages"
    ADD CONSTRAINT "dnd_messages_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."dnd_players"
    ADD CONSTRAINT "dnd_players_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."dnd_rooms"
    ADD CONSTRAINT "dnd_rooms_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."dnd_rooms"
    ADD CONSTRAINT "dnd_rooms_room_code_key" UNIQUE ("room_code");



CREATE INDEX "dnd_atlas_entries_room_updated_idx" ON "public"."dnd_atlas_entries" USING "btree" ("room_id", "updated_at" DESC);



CREATE INDEX "dnd_campaign_journal_room_turn_idx" ON "public"."dnd_campaign_journal" USING "btree" ("room_id", "turn_no" DESC, "updated_at" DESC);



CREATE UNIQUE INDEX "dnd_campaign_journal_source_message_uidx" ON "public"."dnd_campaign_journal" USING "btree" ("room_id", "source_message_id") WHERE ("source_message_id" IS NOT NULL);



CREATE INDEX "dnd_messages_room_idx" ON "public"."dnd_messages" USING "btree" ("room_id", "id" DESC);



CREATE INDEX "dnd_players_room_idx" ON "public"."dnd_players" USING "btree" ("room_id", "created_at");



ALTER TABLE ONLY "public"."dnd_atlas_entries"
    ADD CONSTRAINT "dnd_atlas_entries_room_id_fkey" FOREIGN KEY ("room_id") REFERENCES "public"."dnd_rooms"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."dnd_campaign_journal"
    ADD CONSTRAINT "dnd_campaign_journal_room_id_fkey" FOREIGN KEY ("room_id") REFERENCES "public"."dnd_rooms"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."dnd_messages"
    ADD CONSTRAINT "dnd_messages_player_id_fkey" FOREIGN KEY ("player_id") REFERENCES "public"."dnd_players"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."dnd_messages"
    ADD CONSTRAINT "dnd_messages_room_id_fkey" FOREIGN KEY ("room_id") REFERENCES "public"."dnd_rooms"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."dnd_players"
    ADD CONSTRAINT "dnd_players_room_id_fkey" FOREIGN KEY ("room_id") REFERENCES "public"."dnd_rooms"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."dnd_rooms"
    ADD CONSTRAINT "dnd_rooms_gm_member_fk" FOREIGN KEY ("gm_member_id") REFERENCES "public"."dnd_players"("id") DEFERRABLE INITIALLY DEFERRED;



ALTER TABLE "public"."dnd_atlas_entries" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."dnd_campaign_journal" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."dnd_messages" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."dnd_players" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."dnd_rooms" ENABLE ROW LEVEL SECURITY;


GRANT USAGE ON SCHEMA "public" TO "postgres";
GRANT USAGE ON SCHEMA "public" TO "anon";
GRANT USAGE ON SCHEMA "public" TO "authenticated";
GRANT USAGE ON SCHEMA "public" TO "service_role";



REVOKE ALL ON FUNCTION "public"."dnd_apply_gm_update_v1"("p_room_code" "text", "p_gm_key" "text", "p_reply" "text", "p_update" "jsonb", "p_world_state" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."dnd_apply_gm_update_v1"("p_room_code" "text", "p_gm_key" "text", "p_reply" "text", "p_update" "jsonb", "p_world_state" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."dnd_apply_gm_update_v1"("p_room_code" "text", "p_gm_key" "text", "p_reply" "text", "p_update" "jsonb", "p_world_state" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."dnd_apply_gm_update_v2"("p_room_code" "text", "p_gm_key" "text", "p_reply" "text", "p_update" "jsonb", "p_world_state" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."dnd_apply_gm_update_v2"("p_room_code" "text", "p_gm_key" "text", "p_reply" "text", "p_update" "jsonb", "p_world_state" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."dnd_apply_gm_update_v2"("p_room_code" "text", "p_gm_key" "text", "p_reply" "text", "p_update" "jsonb", "p_world_state" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."dnd_calculated_max_hp"("p_level" integer, "p_con_score" integer, "p_hit_die" integer) FROM PUBLIC;



REVOKE ALL ON FUNCTION "public"."dnd_create_room"("p_room_name" "text", "p_player_name" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."dnd_create_room"("p_room_name" "text", "p_player_name" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."dnd_create_room"("p_room_name" "text", "p_player_name" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."dnd_get_journal_archive"("p_room_code" "text", "p_invite_key" "text", "p_source_message_id" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."dnd_get_journal_archive"("p_room_code" "text", "p_invite_key" "text", "p_source_message_id" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."dnd_get_journal_archive"("p_room_code" "text", "p_invite_key" "text", "p_source_message_id" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."dnd_get_snapshot"("p_room_code" "text", "p_invite_key" "text") FROM PUBLIC;GRANT ALL ON FUNCTION "public"."dnd_get_snapshot"("p_room_code" "text", "p_invite_key" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."dnd_get_snapshot"("p_room_code" "text", "p_invite_key" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."dnd_join_room"("p_room_code" "text", "p_invite_key" "text", "p_display_name" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."dnd_join_room"("p_room_code" "text", "p_invite_key" "text", "p_display_name" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."dnd_join_room"("p_room_code" "text", "p_invite_key" "text", "p_display_name" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."dnd_level_for_xp"("p_xp" integer) FROM PUBLIC;



REVOKE ALL ON FUNCTION "public"."dnd_publish_gm_reply"("p_room_code" "text", "p_gm_key" "text", "p_reply" "text", "p_world_state" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."dnd_publish_gm_reply"("p_room_code" "text", "p_gm_key" "text", "p_reply" "text", "p_world_state" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."dnd_publish_gm_reply"("p_room_code" "text", "p_gm_key" "text", "p_reply" "text", "p_world_state" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."dnd_publish_gm_reply_v2"("p_room_code" "text", "p_gm_key" "text", "p_reply" "text", "p_world_state" "text", "p_character_updates" "jsonb") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."dnd_publish_gm_reply_v2"("p_room_code" "text", "p_gm_key" "text", "p_reply" "text", "p_world_state" "text", "p_character_updates" "jsonb") TO "anon";
GRANT ALL ON FUNCTION "public"."dnd_publish_gm_reply_v2"("p_room_code" "text", "p_gm_key" "text", "p_reply" "text", "p_world_state" "text", "p_character_updates" "jsonb") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."dnd_roll_ability_check"("p_room_code" "text", "p_invite_key" "text", "p_member_id" "uuid", "p_ability" "text", "p_add_proficiency" boolean, "p_context" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."dnd_roll_ability_check"("p_room_code" "text", "p_invite_key" "text", "p_member_id" "uuid", "p_ability" "text", "p_add_proficiency" boolean, "p_context" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."dnd_roll_ability_check"("p_room_code" "text", "p_invite_key" "text", "p_member_id" "uuid", "p_ability" "text", "p_add_proficiency" boolean, "p_context" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."dnd_roll_dice"("p_room_code" "text", "p_invite_key" "text", "p_member_id" "uuid", "p_sides" integer, "p_count" integer, "p_modifier" integer, "p_context" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."dnd_roll_dice"("p_room_code" "text", "p_invite_key" "text", "p_member_id" "uuid", "p_sides" integer, "p_count" integer, "p_modifier" integer, "p_context" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."dnd_roll_dice"("p_room_code" "text", "p_invite_key" "text", "p_member_id" "uuid", "p_sides" integer, "p_count" integer, "p_modifier" integer, "p_context" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."dnd_save_character"("p_room_code" "text", "p_invite_key" "text", "p_member_id" "uuid", "p_character" "jsonb") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."dnd_save_character"("p_room_code" "text", "p_invite_key" "text", "p_member_id" "uuid", "p_character" "jsonb") TO "anon";
GRANT ALL ON FUNCTION "public"."dnd_save_character"("p_room_code" "text", "p_invite_key" "text", "p_member_id" "uuid", "p_character" "jsonb") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."dnd_save_character_v2"("p_room_code" "text", "p_invite_key" "text", "p_member_id" "uuid", "p_character" "jsonb") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."dnd_save_character_v2"("p_room_code" "text", "p_invite_key" "text", "p_member_id" "uuid", "p_character" "jsonb") TO "anon";
GRANT ALL ON FUNCTION "public"."dnd_save_character_v2"("p_room_code" "text", "p_invite_key" "text", "p_member_id" "uuid", "p_character" "jsonb") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."dnd_submit_action"("p_room_code" "text", "p_invite_key" "text", "p_member_id" "uuid", "p_content" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."dnd_submit_action"("p_room_code" "text", "p_invite_key" "text", "p_member_id" "uuid", "p_content" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."dnd_submit_action"("p_room_code" "text", "p_invite_key" "text", "p_member_id" "uuid", "p_content" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."dnd_update_quick_stats"("p_room_code" "text", "p_invite_key" "text", "p_member_id" "uuid", "p_hp" integer, "p_xp" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."dnd_update_quick_stats"("p_room_code" "text", "p_invite_key" "text", "p_member_id" "uuid", "p_hp" integer, "p_xp" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."dnd_update_quick_stats"("p_room_code" "text", "p_invite_key" "text", "p_member_id" "uuid", "p_hp" integer, "p_xp" integer) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."dnd_xp_threshold_for_level"("p_level" integer) FROM PUBLIC;



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."dnd_atlas_entries" TO "service_role";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."dnd_campaign_journal" TO "service_role";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."dnd_messages" TO "service_role";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."dnd_players" TO "service_role";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."dnd_rooms" TO "service_role";



ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "postgres";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "postgres";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLES TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLES TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLES TO "service_role";






