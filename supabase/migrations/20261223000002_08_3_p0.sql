-- GM Masası 08.3 — Irk/alt ırk ve XP yetki düzeltmesi
-- Bu migration mevcut tabloları veya karakter kayıtlarını silmez/değiştirmez.
-- Uygulamadan önce Supabase veritabanının gerçek verilerini içeren yedek alın.
BEGIN;

CREATE OR REPLACE FUNCTION public.dnd_racial_ability_bonuses(
  p_race text,
  p_race_variant text,
  p_bonus1 text DEFAULT 'str',
  p_bonus2 text DEFAULT 'dex'
) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE
SET search_path TO 'public'
AS $$
DECLARE
  v_race text := trim(coalesce(p_race, ''));
  v_variant text := trim(coalesce(p_race_variant, ''));
  v_key text;
  v_raw jsonb;
  v_str integer := 0; v_dex integer := 0; v_con integer := 0;
  v_int integer := 0; v_wis integer := 0; v_cha integer := 0;
  v_catalog jsonb := '{"Human:standard":{"str":1,"dex":1,"con":1,"int":1,"wis":1,"cha":1},"Human:variant":{"str":0,"dex":0,"con":0,"int":0,"wis":0,"cha":0},"Dwarf:hill":{"str":0,"dex":0,"con":2,"int":0,"wis":1,"cha":0},"Dwarf:mountain":{"str":2,"dex":0,"con":2,"int":0,"wis":0,"cha":0},"Dwarf:duergar":{"str":1,"dex":0,"con":2,"int":0,"wis":0,"cha":0},"Elf:high":{"str":0,"dex":2,"con":0,"int":1,"wis":0,"cha":0},"Elf:wood":{"str":0,"dex":2,"con":0,"int":0,"wis":1,"cha":0},"Elf:drow":{"str":0,"dex":2,"con":0,"int":0,"wis":0,"cha":1},"Elf:eladrin":{"str":0,"dex":2,"con":0,"int":0,"wis":0,"cha":1},"Elf:sea":{"str":0,"dex":2,"con":1,"int":0,"wis":0,"cha":0},"Elf:shadarKai":{"str":0,"dex":2,"con":1,"int":0,"wis":0,"cha":0},"Halfling:lightfoot":{"str":0,"dex":2,"con":0,"int":0,"wis":0,"cha":1},"Halfling:stout":{"str":0,"dex":2,"con":1,"int":0,"wis":0,"cha":0},"Gnome:forest":{"str":0,"dex":1,"con":0,"int":2,"wis":0,"cha":0},"Gnome:rock":{"str":0,"dex":0,"con":1,"int":2,"wis":0,"cha":0},"Gnome:deep":{"str":0,"dex":1,"con":0,"int":2,"wis":0,"cha":0},"Half-Elf:standard":{"str":0,"dex":0,"con":0,"int":0,"wis":0,"cha":2},"Half-Orc:standard":{"str":2,"dex":0,"con":1,"int":0,"wis":0,"cha":0},"Tiefling:asmodeus":{"str":0,"dex":0,"con":0,"int":1,"wis":0,"cha":2},"Tiefling:baalzebul":{"str":0,"dex":0,"con":0,"int":1,"wis":0,"cha":2},"Tiefling:dispater":{"str":0,"dex":1,"con":0,"int":0,"wis":0,"cha":2},"Tiefling:fierna":{"str":0,"dex":0,"con":0,"int":0,"wis":1,"cha":2},"Tiefling:glasya":{"str":0,"dex":1,"con":0,"int":0,"wis":0,"cha":2},"Tiefling:levistus":{"str":0,"dex":0,"con":1,"int":0,"wis":0,"cha":2},"Tiefling:mammon":{"str":0,"dex":0,"con":0,"int":1,"wis":0,"cha":2},"Tiefling:mephistopheles":{"str":0,"dex":0,"con":0,"int":1,"wis":0,"cha":2},"Tiefling:zariel":{"str":1,"dex":0,"con":0,"int":0,"wis":0,"cha":2},"Tiefling:feral":{"str":0,"dex":2,"con":0,"int":1,"wis":0,"cha":0},"Tiefling:devilsTongue":{"str":0,"dex":0,"con":0,"int":1,"wis":0,"cha":2},"Tiefling:hellfire":{"str":0,"dex":0,"con":0,"int":1,"wis":0,"cha":2},"Tiefling:winged":{"str":0,"dex":0,"con":0,"int":1,"wis":0,"cha":2},"Dragonborn:standard":{"str":2,"dex":0,"con":0,"int":0,"wis":0,"cha":1},"Aarakocra:standard":{"str":0,"dex":2,"con":0,"int":0,"wis":1,"cha":0},"Aasimar:protector":{"str":0,"dex":0,"con":0,"int":0,"wis":1,"cha":2},"Aasimar:scourge":{"str":0,"dex":0,"con":1,"int":0,"wis":0,"cha":2},"Aasimar:fallen":{"str":1,"dex":0,"con":0,"int":0,"wis":0,"cha":2},"Genasi:air":{"str":0,"dex":1,"con":2,"int":0,"wis":0,"cha":0},"Genasi:earth":{"str":1,"dex":0,"con":2,"int":0,"wis":0,"cha":0},"Genasi:fire":{"str":0,"dex":0,"con":2,"int":1,"wis":0,"cha":0},"Genasi:water":{"str":0,"dex":0,"con":2,"int":0,"wis":1,"cha":0},"Goliath:standard":{"str":2,"dex":0,"con":1,"int":0,"wis":0,"cha":0},"Bugbear:standard":{"str":2,"dex":1,"con":0,"int":0,"wis":0,"cha":0},"Firbolg:standard":{"str":1,"dex":0,"con":0,"int":0,"wis":2,"cha":0},"Goblin:standard":{"str":0,"dex":2,"con":1,"int":0,"wis":0,"cha":0},"Hobgoblin:standard":{"str":0,"dex":0,"con":2,"int":1,"wis":0,"cha":0},"Kenku:standard":{"str":0,"dex":2,"con":0,"int":0,"wis":1,"cha":0},"Kobold:standard":{"str":-2,"dex":2,"con":0,"int":0,"wis":0,"cha":0},"Lizardfolk:standard":{"str":0,"dex":0,"con":2,"int":0,"wis":1,"cha":0},"Orc:standard":{"str":2,"dex":0,"con":1,"int":0,"wis":0,"cha":0},"Tabaxi:standard":{"str":0,"dex":2,"con":0,"int":0,"wis":0,"cha":1},"Triton:standard":{"str":1,"dex":0,"con":1,"int":0,"wis":0,"cha":1},"Yuan-ti:pureblood":{"str":0,"dex":0,"con":0,"int":1,"wis":0,"cha":2},"Tortle:standard":{"str":2,"dex":0,"con":0,"int":0,"wis":1,"cha":0},"Dragonborn:black":{"str":2,"dex":0,"con":0,"int":0,"wis":0,"cha":1},"Dragonborn:blue":{"str":2,"dex":0,"con":0,"int":0,"wis":0,"cha":1},"Dragonborn:brass":{"str":2,"dex":0,"con":0,"int":0,"wis":0,"cha":1},"Dragonborn:bronze":{"str":2,"dex":0,"con":0,"int":0,"wis":0,"cha":1},"Dragonborn:copper":{"str":2,"dex":0,"con":0,"int":0,"wis":0,"cha":1},"Dragonborn:gold":{"str":2,"dex":0,"con":0,"int":0,"wis":0,"cha":1},"Dragonborn:green":{"str":2,"dex":0,"con":0,"int":0,"wis":0,"cha":1},"Dragonborn:red":{"str":2,"dex":0,"con":0,"int":0,"wis":0,"cha":1},"Dragonborn:silver":{"str":2,"dex":0,"con":0,"int":0,"wis":0,"cha":1},"Dragonborn:white":{"str":2,"dex":0,"con":0,"int":0,"wis":0,"cha":1}}'::jsonb;
BEGIN
  -- Geriye dönük tek alanlı karakter kayıtlarını yeni ırk/alt ırk şemasına dönüştür.
  CASE v_race
    WHEN 'Hill Dwarf' THEN v_race := 'Dwarf'; v_variant := 'hill';
    WHEN 'Mountain Dwarf' THEN v_race := 'Dwarf'; v_variant := 'mountain';
    WHEN 'High Elf' THEN v_race := 'Elf'; v_variant := 'high';
    WHEN 'Wood Elf' THEN v_race := 'Elf'; v_variant := 'wood';
    WHEN 'Drow' THEN v_race := 'Elf'; v_variant := 'drow';
    WHEN 'Lightfoot Halfling' THEN v_race := 'Halfling'; v_variant := 'lightfoot';
    WHEN 'Stout Halfling' THEN v_race := 'Halfling'; v_variant := 'stout';
    WHEN 'Forest Gnome' THEN v_race := 'Gnome'; v_variant := 'forest';
    WHEN 'Rock Gnome' THEN v_race := 'Gnome'; v_variant := 'rock';
    WHEN 'Tiefling' THEN v_race := 'Tiefling'; v_variant := 'asmodeus';
    WHEN 'Dragonborn' THEN v_race := 'Dragonborn'; v_variant := 'black';
    ELSE NULL;
  END CASE;
  IF v_variant = '' THEN
    v_variant := CASE v_race
      WHEN 'Human' THEN 'standard' WHEN 'Dwarf' THEN 'hill' WHEN 'Elf' THEN 'high'
      WHEN 'Halfling' THEN 'lightfoot' WHEN 'Gnome' THEN 'forest' WHEN 'Half-Elf' THEN 'standard'
      WHEN 'Half-Orc' THEN 'standard' WHEN 'Tiefling' THEN 'asmodeus' WHEN 'Dragonborn' THEN 'black'
      WHEN 'Aasimar' THEN 'protector' WHEN 'Genasi' THEN 'air' WHEN 'Yuan-ti' THEN 'pureblood'
      ELSE 'standard' END;
  END IF;

  -- Yarı Elf: CHA +2 ve diğer beş özellikten iki farklısına +1.
  IF v_race = 'Half-Elf' THEN
    IF p_bonus1 NOT IN ('str','dex','con','int','wis')
       OR p_bonus2 NOT IN ('str','dex','con','int','wis')
       OR p_bonus1 = p_bonus2 THEN
      RAISE EXCEPTION 'Yarı Elf, Karizma dışında birbirinden farklı iki +1 özellik seçmelidir.';
    END IF;
    v_cha := 2;
    IF p_bonus1='str' THEN v_str:=v_str+1; ELSIF p_bonus1='dex' THEN v_dex:=v_dex+1; ELSIF p_bonus1='con' THEN v_con:=v_con+1; ELSIF p_bonus1='int' THEN v_int:=v_int+1; ELSIF p_bonus1='wis' THEN v_wis:=v_wis+1; END IF;
    IF p_bonus2='str' THEN v_str:=v_str+1; ELSIF p_bonus2='dex' THEN v_dex:=v_dex+1; ELSIF p_bonus2='con' THEN v_con:=v_con+1; ELSIF p_bonus2='int' THEN v_int:=v_int+1; ELSIF p_bonus2='wis' THEN v_wis:=v_wis+1; END IF;
    RETURN jsonb_build_object('str',v_str,'dex',v_dex,'con',v_con,'int',v_int,'wis',v_wis,'cha',v_cha);
  END IF;

  -- Varyant İnsan: altı özellikten birbirinden farklı iki tanesine +1.
  IF v_race = 'Human' AND v_variant = 'variant' THEN
    IF p_bonus1 NOT IN ('str','dex','con','int','wis','cha')
       OR p_bonus2 NOT IN ('str','dex','con','int','wis','cha')
       OR p_bonus1 = p_bonus2 THEN
      RAISE EXCEPTION 'Varyant İnsan, birbirinden farklı iki özelliğe +1 vermelidir.';
    END IF;
    IF p_bonus1='str' THEN v_str:=v_str+1; ELSIF p_bonus1='dex' THEN v_dex:=v_dex+1; ELSIF p_bonus1='con' THEN v_con:=v_con+1; ELSIF p_bonus1='int' THEN v_int:=v_int+1; ELSIF p_bonus1='wis' THEN v_wis:=v_wis+1; ELSIF p_bonus1='cha' THEN v_cha:=v_cha+1; END IF;
    IF p_bonus2='str' THEN v_str:=v_str+1; ELSIF p_bonus2='dex' THEN v_dex:=v_dex+1; ELSIF p_bonus2='con' THEN v_con:=v_con+1; ELSIF p_bonus2='int' THEN v_int:=v_int+1; ELSIF p_bonus2='wis' THEN v_wis:=v_wis+1; ELSIF p_bonus2='cha' THEN v_cha:=v_cha+1; END IF;
    RETURN jsonb_build_object('str',v_str,'dex',v_dex,'con',v_con,'int',v_int,'wis',v_wis,'cha',v_cha);
  END IF;

  v_key := v_race || ':' || v_variant;
  IF (v_catalog -> v_key) IS NULL THEN
    v_variant := CASE v_race
      WHEN 'Human' THEN 'standard' WHEN 'Dwarf' THEN 'hill' WHEN 'Elf' THEN 'high'
      WHEN 'Halfling' THEN 'lightfoot' WHEN 'Gnome' THEN 'forest' WHEN 'Half-Elf' THEN 'standard'
      WHEN 'Half-Orc' THEN 'standard' WHEN 'Tiefling' THEN 'asmodeus' WHEN 'Dragonborn' THEN 'black'
      WHEN 'Aasimar' THEN 'protector' WHEN 'Genasi' THEN 'air' WHEN 'Yuan-ti' THEN 'pureblood'
      ELSE 'standard' END;
    v_key := v_race || ':' || v_variant;
  END IF;
  v_raw := v_catalog -> v_key;
  IF v_raw IS NULL THEN
    RAISE EXCEPTION 'Desteklenmeyen ırk/alt ırk: % / %', v_race, v_variant;
  END IF;
  RETURN jsonb_build_object(
    'str',coalesce((v_raw->>'str')::integer,0),
    'dex',coalesce((v_raw->>'dex')::integer,0),
    'con',coalesce((v_raw->>'con')::integer,0),
    'int',coalesce((v_raw->>'int')::integer,0),
    'wis',coalesce((v_raw->>'wis')::integer,0),
    'cha',coalesce((v_raw->>'cha')::integer,0)
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.dnd_calculated_character_hp(
  p_level integer, p_con_score integer, p_hit_die integer,
  p_race text, p_race_variant text
) RETURNS integer
LANGUAGE sql IMMUTABLE
SET search_path TO 'public'
AS $$
  SELECT public.dnd_calculated_max_hp(p_level,p_con_score,p_hit_die)
       + greatest(1,coalesce(p_level,1)) * CASE
           WHEN (p_race='Dwarf' AND coalesce(nullif(p_race_variant,''),'hill') NOT IN ('mountain','duergar')) OR p_race='Hill Dwarf' THEN 1
           ELSE 0
         END;
$$;

REVOKE ALL ON FUNCTION public.dnd_racial_ability_bonuses(text,text,text,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.dnd_calculated_character_hp(integer,integer,integer,text,text) FROM PUBLIC;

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
    v_old_max_hp:=greatest(1,coalesce(nullif(v_character->>'maxHp','')::integer,public.dnd_calculated_character_hp(v_old_level, v_con_score, v_hit_die, v_character->>'race', v_character->>'raceVariant')));
    v_new_max_hp:=public.dnd_calculated_character_hp(v_new_level, v_con_score, v_hit_die, v_character->>'race', v_character->>'raceVariant');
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
  v_race_variant text;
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
  v_race_variant := coalesce(nullif(trim(p_character->>'raceVariant'),''), '');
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

  -- Irk ve alt irk bonuslarini sunucu tarafinda katalogdan hesapla.
  v_racial := public.dnd_racial_ability_bonuses(v_race, v_race_variant, v_r1, v_r2);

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
      + coalesce((v_racial->>v_key)::integer,0)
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
  v_max_hp := public.dnd_calculated_character_hp(v_level, v_con_score, v_hit_die, v_race, v_race_variant);
  if v_existing ? 'maxHp' then
    v_old_con_score := greatest(3, least(case when v_class='Barbarian' and v_level>=20 then 24 else 20 end,
      coalesce(nullif(v_existing->'abilityScores'->>'con','')::integer, nullif(v_existing->'baseAbilityScores'->>'con','')::integer, 10)));
    v_old_max_hp := greatest(1, coalesce(nullif(v_existing->>'maxHp','')::integer, public.dnd_calculated_character_hp(v_level, v_old_con_score, v_hit_die, v_existing->>'race', v_existing->>'raceVariant')));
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
   where id = p_member_id and room_id = v_room_id and role = 'player'
   for update;
  if not found then raise exception 'Oyuncu bu odada bulunamadı.'; end if;
  if p_xp is null or p_xp < 0 or p_xp > 99999999 then raise exception 'XP 0 ile 99.999.999 arasında olmalıdır.'; end if;
  v_xp := greatest(0, coalesce(nullif(v_character->>'xp','')::integer, public.dnd_xp_threshold_for_level(nullif(v_character->>'level','')::integer), 0));
  if p_xp <> v_xp then raise exception 'Deneyim puanlarını yalnızca Oyun Yöneticisi değiştirebilir.'; end if;
  if p_hp is null or p_hp < 0 then raise exception 'Can negatif olamaz.'; end if;

  v_level := public.dnd_level_for_xp(v_xp);
  v_con := greatest(3, least(20, coalesce(nullif(v_character->'abilityScores'->>'con','')::integer,10)));
  v_hit_die := coalesce(nullif(v_character->>'hitDie','')::integer, 8);
  if v_hit_die not in (6,8,10,12) then v_hit_die := 8; end if;
  v_max_hp := public.dnd_calculated_character_hp(v_level,v_con,v_hit_die,v_character->>'race',v_character->>'raceVariant');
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

-- Eski ve artık kullanılmayan istemci karakter-kaydetme RPC'si XP dahil tüm JSON'u
-- doğrulamasız yazabildiğinden istemci rollerinden kapatılır. 08.3 HTML v2 RPC'sini kullanır.
REVOKE ALL ON FUNCTION public.dnd_save_character(text,text,uuid,jsonb) FROM PUBLIC, anon, authenticated;

COMMIT;