-- GM Masası A16 - Yapılandırılmış envanter / GM eşya ödülü RPC'si
-- D&D 5e 2014 uyumlu item-state alanı dnd_players.character JSONB içinde saklanır.
-- Mevcut dnd_apply_gm_update_v2 akışı aynı transaction içinde çağrılır.
-- Canlı veritabanına uygulanmadan önce Supabase SQL Editor'de yedek alınması önerilir.

begin;

create or replace function public.dnd_apply_gm_update_v3(
  p_room_code text,
  p_gm_key text,
  p_reply text,
  p_update jsonb,
  p_world_state text default null
) returns jsonb
language plpgsql
security definer
set search_path = 'public', 'pg_temp'
as $$
declare
  v_v2_update jsonb;
  v_result jsonb;
  v_room_id uuid;
  v_op jsonb;
  v_op_id text;
  v_player_text text;
  v_player_id uuid;
  v_action text;
  v_item_id text;
  v_item_name text;
  v_quantity integer;
  v_snapshot jsonb;
  v_character jsonb;
  v_state jsonb;
  v_items jsonb;
  v_new_items jsonb;
  v_item jsonb;
  v_have integer;
  v_remaining integer;
  v_applied jsonb;
  v_applied_count integer := 0;
  v_skipped_count integer := 0;
  v_index integer := 0;
  v_instance_id text;
begin
  if p_update is null or jsonb_typeof(p_update) is distinct from 'object' then
    raise exception 'GM_UPDATE_V3 nesnesi bulunamadi.';
  end if;
  if p_update->>'protocol' is distinct from 'GM_UPDATE_V3' then
    raise exception 'Desteklenmeyen GM protokol surumu.';
  end if;
  if jsonb_typeof(coalesce(p_update->'inventory_ops', '[]'::jsonb)) is distinct from 'array'
     or jsonb_array_length(coalesce(p_update->'inventory_ops', '[]'::jsonb)) > 30 then
    raise exception 'inventory_ops bir liste olmali ve en fazla 30 islem icermeli.';
  end if;

  -- Existing V2 GM update remains the source of truth for story, XP/HP,
  -- campaign memory, Atlas and Journal. JSONB removes protocol-only inventory_ops.
  v_v2_update := (p_update - 'inventory_ops') || jsonb_build_object('protocol', 'GM_UPDATE_V2');
  v_result := public.dnd_apply_gm_update_v2(
    p_room_code,
    p_gm_key,
    p_reply,
    v_v2_update,
    p_world_state
  );

  select id into v_room_id
    from public.dnd_rooms
   where room_code = upper(trim(p_room_code))
     and gm_key = trim(p_gm_key);
  if v_room_id is null then
    raise exception 'Envanter islemi icin oda dogrulanamadi.';
  end if;

  for v_op in
    select value from jsonb_array_elements(coalesce(p_update->'inventory_ops', '[]'::jsonb))
  loop
    v_index := v_index + 1;
    if jsonb_typeof(v_op) is distinct from 'object' then
      raise exception 'Envanter islemi % bir JSON nesnesi olmali.', v_index;
    end if;

    v_op_id := lower(trim(coalesce(v_op->>'op_id', '')));
    v_player_text := lower(trim(coalesce(v_op->>'player_id', '')));
    v_action := lower(trim(coalesce(v_op->>'action', '')));
    v_item_id := lower(trim(coalesce(v_op->>'item_id', '')));
    v_item_name := trim(coalesce(v_op->>'name', ''));

    if v_op_id !~ '^[a-z0-9_-]{1,100}$' then
      raise exception 'Envanter islemi %: op_id gecersiz.', v_index;
    end if;
    if v_player_text !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
      raise exception 'Envanter islemi %: player_id UUID olmali.', v_index;
    end if;
    v_player_id := v_player_text::uuid;
    if v_action not in ('add', 'remove') then
      raise exception 'Envanter islemi %: action add veya remove olmali.', v_index;
    end if;
    if v_item_id !~ '^(phb|dmg|custom):[a-z0-9-]{1,64}$' then
      raise exception 'Envanter islemi %: item_id phb:, dmg: veya custom: ile baslamali.', v_index;
    end if;
    if char_length(v_item_name) > 100 or (v_action = 'add' and v_item_name = '') then
      raise exception 'Envanter islemi %: esya adi gerekli ve 100 karakteri asmamali.', v_index;
    end if;
    begin
      v_quantity := coalesce((v_op->>'quantity')::integer, 1);
    exception when others then
      raise exception 'Envanter islemi %: quantity tam sayi olmali.', v_index;
    end;
    if v_quantity < 1 or v_quantity > 99 then
      raise exception 'Envanter islemi %: quantity 1-99 arasinda olmali.', v_index;
    end if;

    v_snapshot := coalesce(v_op->'item_snapshot', '{}'::jsonb);
    if jsonb_typeof(v_snapshot) is distinct from 'object' or length(v_snapshot::text) > 8000 then
      raise exception 'Envanter islemi %: item_snapshot nesne olmali ve 8.000 karakteri asmamali.', v_index;
    end if;

    select character into v_character
      from public.dnd_players
     where id = v_player_id
       and room_id = v_room_id
       and role = 'player'
     for update;
    if not found then
      raise exception 'Envanter islemi %: oyuncu bu odada bulunamadi.', v_index;
    end if;
    v_character := coalesce(v_character, '{}'::jsonb);
    v_state := coalesce(v_character->'inventoryState', '{"version":1,"currency":{"cp":0,"sp":0,"ep":0,"gp":0,"pp":0},"items":[],"appliedOps":[]}'::jsonb);
    if jsonb_typeof(v_state) is distinct from 'object' then
      v_state := '{"version":1,"currency":{"cp":0,"sp":0,"ep":0,"gp":0,"pp":0},"items":[],"appliedOps":[]}'::jsonb;
    end if;
    v_items := coalesce(v_state->'items', '[]'::jsonb);
    if jsonb_typeof(v_items) is distinct from 'array' then
      raise exception 'Oyuncunun inventoryState.items alani liste degil; esya islemi durduruldu.';
    end if;
    v_applied := coalesce(v_state->'appliedOps', '[]'::jsonb);
    if jsonb_typeof(v_applied) is distinct from 'array' then v_applied := '[]'::jsonb; end if;

    if exists (
      select 1 from jsonb_array_elements_text(v_applied) as ops(value)
       where ops.value = v_op_id
    ) then
      v_skipped_count := v_skipped_count + 1;
      continue;
    end if;

    if v_action = 'add' then
      if jsonb_array_length(v_items) >= 200 then
        raise exception 'Oyuncunun envanterinde 200 esya kaydi siniri dolu.';
      end if;
      v_instance_id := 'gm-' || substr(md5(v_op_id || ':' || v_player_id::text), 1, 24);
      v_items := v_items || jsonb_build_array(jsonb_build_object(
        'instanceId', v_instance_id,
        'catalogId', v_item_id,
        'name', v_item_name,
        'quantity', v_quantity,
        'equippedSlot', '',
        'attuned', false,
        'identified', true,
        'charges', null,
        'uses', '{}'::jsonb,
        'notes', 'GM tarafindan odul olarak eklendi.',
        'appliedEffects', '{}'::jsonb,
        'appliedVariants', '[]'::jsonb,
        'snapshot', jsonb_strip_nulls(v_snapshot || jsonb_build_object('id', v_item_id, 'name', v_item_name))
      ));
    else
      v_remaining := v_quantity;
      v_new_items := '[]'::jsonb;
      for v_item in select value from jsonb_array_elements(v_items)
      loop
        if v_remaining > 0 and lower(coalesce(v_item->>'catalogId', v_item->>'catalog_id', '')) = v_item_id then
          v_have := greatest(0, coalesce((v_item->>'quantity')::integer, 1));
          if v_have > v_remaining then
            v_new_items := v_new_items || jsonb_build_array(jsonb_set(v_item, '{quantity}', to_jsonb(v_have - v_remaining), true));
            v_remaining := 0;
          else
            v_remaining := v_remaining - v_have;
          end if;
        else
          v_new_items := v_new_items || jsonb_build_array(v_item);
        end if;
      end loop;
      if v_remaining > 0 then
        raise exception 'Oyuncunun envanterinde % miktarinda % bulunmuyor.', v_quantity, v_item_name;
      end if;
      v_items := v_new_items;
    end if;

    v_applied := (v_applied || jsonb_build_array(v_op_id));
    if jsonb_array_length(v_applied) > 100 then
      v_applied := (
        select coalesce(jsonb_agg(value order by ord), '[]'::jsonb)
          from (
            select value, ord
              from jsonb_array_elements(v_applied) with ordinality as a(value, ord)
             order by ord desc
             limit 100
          ) recent
      );
    end if;
    v_state := jsonb_set(v_state, '{version}', '1'::jsonb, true);
    v_state := jsonb_set(v_state, '{items}', v_items, true);
    v_state := jsonb_set(v_state, '{appliedOps}', v_applied, true);
    v_state := jsonb_set(v_state, '{updatedAt}', to_jsonb(now()::text), true);

    update public.dnd_players
       set character = jsonb_set(v_character, '{inventoryState}', v_state, true)
     where id = v_player_id
       and room_id = v_room_id
       and role = 'player';
    v_applied_count := v_applied_count + 1;
  end loop;

  return coalesce(v_result, '{}'::jsonb) || jsonb_build_object(
    'protocol', 'GM_UPDATE_V3',
    'inventory_ops_applied', v_applied_count,
    'inventory_ops_deduplicated', v_skipped_count
  );
end;
$$;

alter function public.dnd_apply_gm_update_v3(text, text, text, jsonb, text) owner to postgres;
revoke all on function public.dnd_apply_gm_update_v3(text, text, text, jsonb, text) from public;
grant execute on function public.dnd_apply_gm_update_v3(text, text, text, jsonb, text) to anon, authenticated;

commit;

-- Do not run this migration twice as a separate transaction unless required;
-- CREATE OR REPLACE above is idempotent. Existing player JSONB remains intact.