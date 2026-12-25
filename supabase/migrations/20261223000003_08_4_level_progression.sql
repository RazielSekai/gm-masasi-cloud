-- GM Masasi 08.4 Aday — Kalici seviye-atlama adimlari
-- D&D 5e 2014. Bu migration canliya uygulanmadan once ayri bir Supabase test projesinde denenmelidir.
-- Yeni tablo olusturmaz; levelUpState karakter JSON'u icinde tutulur.

BEGIN;

-- Eski guvenli 08.3 fonksiyonlarini temel olarak sakla. Migration ikinci kez calistirilirsa yeniden isimlendirme yapma.
DO $migration$
BEGIN
  IF to_regprocedure('public.dnd_apply_gm_update_v1_084_base(text,text,text,jsonb,text)') IS NULL THEN
    IF to_regprocedure('public.dnd_apply_gm_update_v1(text,text,text,jsonb,text)') IS NULL THEN
      RAISE EXCEPTION '08.3 dnd_apply_gm_update_v1 bulunamadi; migration durduruldu.';
    END IF;
    EXECUTE 'ALTER FUNCTION public.dnd_apply_gm_update_v1(text,text,text,jsonb,text) RENAME TO dnd_apply_gm_update_v1_084_base';
  END IF;

  IF to_regprocedure('public.dnd_save_character_v2_084_base(text,text,uuid,jsonb)') IS NULL THEN
    IF to_regprocedure('public.dnd_save_character_v2(text,text,uuid,jsonb)') IS NULL THEN
      RAISE EXCEPTION '08.3 dnd_save_character_v2 bulunamadi; migration durduruldu.';
    END IF;
    EXECUTE 'ALTER FUNCTION public.dnd_save_character_v2(text,text,uuid,jsonb) RENAME TO dnd_save_character_v2_084_base';
  END IF;
END;
$migration$;

-- Temel fonksiyonlar yalnizca bu migration'in SECURITY DEFINER sarmalayicilari tarafindan cagrilir.
REVOKE ALL ON FUNCTION public.dnd_apply_gm_update_v1_084_base(text,text,text,jsonb,text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.dnd_save_character_v2_084_base(text,text,uuid,jsonb) FROM PUBLIC, anon, authenticated;

-- GM XP verdiginde, her yeni karakter seviyesi icin tek bir kalici bekleyen adim olustur.
-- GM_UPDATE_V2 de bu fonksiyonu kullandigi icin V1 ve V2 akislari ayni kuyruga yazilir.
CREATE OR REPLACE FUNCTION public.dnd_apply_gm_update_v1(
  p_room_code text,
  p_gm_key text,
  p_reply text,
  p_update jsonb,
  p_world_state text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_room_id uuid;
  v_turn_no integer;
  v_before jsonb := '[]'::jsonb;
  v_item jsonb;
  v_update_item jsonb;
  v_player_id uuid;
  v_old_character jsonb;
  v_character jsonb;
  v_state jsonb;
  v_pending jsonb;
  v_completed jsonb;
  v_old_level integer;
  v_new_level integer;
  v_level integer;
  v_result jsonb;
BEGIN
  SELECT id, turn_no INTO v_room_id, v_turn_no
  FROM public.dnd_rooms
  WHERE room_code = upper(trim(p_room_code)) AND gm_key = trim(p_gm_key);

  -- Yetki/format/tur kontrollerini eski ve zaten denetlenmis 08.3 fonksiyonuna birak.
  IF v_room_id IS NULL
     OR p_update IS NULL
     OR jsonb_typeof(p_update->'updates') IS DISTINCT FROM 'array' THEN
    RETURN public.dnd_apply_gm_update_v1_084_base(p_room_code,p_gm_key,p_reply,p_update,p_world_state);
  END IF;

  -- GM guncellemesi uygulanmadan once eski seviyeleri kilitli satirlardan oku.
  FOR v_update_item IN
    SELECT value FROM jsonb_array_elements(p_update->'updates') AS x(value)
  LOOP
    v_player_id := nullif(v_update_item->>'player_id','')::uuid;
    IF v_player_id IS NULL THEN
      RETURN public.dnd_apply_gm_update_v1_084_base(p_room_code,p_gm_key,p_reply,p_update,p_world_state);
    END IF;

    SELECT coalesce(character,'{}'::jsonb) INTO v_old_character
    FROM public.dnd_players
    WHERE id=v_player_id AND room_id=v_room_id AND role='player'
    FOR UPDATE;

    IF NOT FOUND THEN
      RETURN public.dnd_apply_gm_update_v1_084_base(p_room_code,p_gm_key,p_reply,p_update,p_world_state);
    END IF;

    v_old_level := public.dnd_level_for_xp(greatest(0,coalesce(
      nullif(v_old_character->>'xp','')::integer,
      public.dnd_xp_threshold_for_level(nullif(v_old_character->>'level','')::integer),0)));

    v_before := v_before || jsonb_build_array(jsonb_build_object(
      'player_id',v_player_id,
      'old_level',v_old_level
    ));
  END LOOP;

  v_result := public.dnd_apply_gm_update_v1_084_base(p_room_code,p_gm_key,p_reply,p_update,p_world_state);

  -- Yeni seviyeleri, GM guncellemesiyle ayni transaction icinde kuyruga ekle.
  FOR v_item IN SELECT value FROM jsonb_array_elements(v_before) AS b(value)
  LOOP
    v_player_id := (v_item->>'player_id')::uuid;
    v_old_level := greatest(1,least(20,coalesce((v_item->>'old_level')::integer,1)));

    SELECT coalesce(character,'{}'::jsonb) INTO v_character
    FROM public.dnd_players
    WHERE id=v_player_id AND room_id=v_room_id AND role='player'
    FOR UPDATE;

    IF NOT FOUND THEN
      CONTINUE;
    END IF;

    v_new_level := public.dnd_level_for_xp(greatest(0,coalesce(nullif(v_character->>'xp','')::integer,0)));
    v_state := CASE WHEN jsonb_typeof(v_character->'levelUpState')='object'
                    THEN v_character->'levelUpState' ELSE '{}'::jsonb END;
    v_pending := CASE WHEN jsonb_typeof(v_state->'pendingLevels')='array'
                      THEN v_state->'pendingLevels' ELSE '[]'::jsonb END;
    v_completed := CASE WHEN jsonb_typeof(v_state->'completedLevels')='array'
                        THEN v_state->'completedLevels' ELSE '[]'::jsonb END;

    IF v_new_level > v_old_level THEN
      FOR v_level IN (v_old_level+1)..v_new_level LOOP
        IF NOT EXISTS (
          SELECT 1 FROM jsonb_array_elements(v_pending) AS p(value)
          WHERE coalesce(nullif(p.value->>'level','')::integer,-1)=v_level
        ) AND NOT EXISTS (
          SELECT 1 FROM jsonb_array_elements(v_completed) AS c(value)
          WHERE CASE WHEN jsonb_typeof(c.value)='number' THEN (c.value::text)::integer
                     ELSE coalesce(nullif(c.value->>'level','')::integer,-1) END = v_level
        ) THEN
          v_pending := v_pending || jsonb_build_array(jsonb_build_object(
            'level',v_level,
            'createdTurn',v_turn_no,
            'source','gm_xp'
          ));
        END IF;
      END LOOP;
    END IF;

    v_state := jsonb_build_object(
      'version',1,
      'pendingLevels',v_pending,
      'completedLevels',v_completed,
      'lastKnownLevel',v_new_level
    );

    UPDATE public.dnd_players
    SET character = v_character || jsonb_build_object('levelUpState',v_state)
    WHERE id=v_player_id AND room_id=v_room_id AND role='player';
  END LOOP;

  RETURN v_result;
END;
$function$;

ALTER FUNCTION public.dnd_apply_gm_update_v1(text,text,text,jsonb,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.dnd_apply_gm_update_v1(text,text,text,jsonb,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.dnd_apply_gm_update_v1(text,text,text,jsonb,text) TO anon, authenticated;

-- Oyuncu karakter kaydederken yalnizca kendi en eski bekleyen seviye adimini tamamlayabilir.
-- Alt sinif ve ASI/Feat gereken seviyelerde ilgili secim sunucu tarafinda dogrulanir.
CREATE OR REPLACE FUNCTION public.dnd_save_character_v2(
  p_room_code text,
  p_invite_key text,
  p_member_id uuid,
  p_character jsonb
) RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_room_id uuid;
  v_existing jsonb;
  v_saved jsonb;
  v_payload jsonb;
  v_state jsonb;
  v_pending jsonb;
  v_pending_after jsonb := '[]'::jsonb;
  v_completed jsonb;
  v_ack_text text;
  v_ack_level integer;
  v_first_pending integer;
  v_class text;
  v_subclass text;
  v_subclass_unlock integer;
  v_asi_levels integer[];
  v_choice_exists boolean;
  v_item jsonb;
BEGIN
  IF p_character IS NULL OR jsonb_typeof(p_character) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'Karakter verisi JSON nesnesi olmali.';
  END IF;

  SELECT id INTO v_room_id
  FROM public.dnd_rooms
  WHERE room_code=upper(trim(p_room_code)) AND invite_key=trim(p_invite_key);
  IF v_room_id IS NULL THEN RAISE EXCEPTION 'Oda dogrulanamadi.'; END IF;

  SELECT coalesce(character,'{}'::jsonb) INTO v_existing
  FROM public.dnd_players
  WHERE id=p_member_id AND room_id=v_room_id AND role='player'
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Karakter guncellenemedi.'; END IF;

  v_state := CASE WHEN jsonb_typeof(v_existing->'levelUpState')='object'
                  THEN v_existing->'levelUpState' ELSE '{}'::jsonb END;
  v_pending := CASE WHEN jsonb_typeof(v_state->'pendingLevels')='array'
                    THEN v_state->'pendingLevels' ELSE '[]'::jsonb END;
  v_completed := CASE WHEN jsonb_typeof(v_state->'completedLevels')='array'
                      THEN v_state->'completedLevels' ELSE '[]'::jsonb END;
  v_pending_after := v_pending;

  v_ack_text := nullif(trim(p_character->>'levelUpAcknowledgeLevel'),'');
  IF v_ack_text IS NOT NULL THEN
    IF v_ack_text !~ '^[0-9]{1,2}$' THEN
      RAISE EXCEPTION 'Seviye adimi numarasi gecersiz.';
    END IF;
    v_ack_level := v_ack_text::integer;
    IF v_ack_level < 2 OR v_ack_level > 20 THEN
      RAISE EXCEPTION 'Seviye adimi 2 ile 20 arasinda olmali.';
    END IF;

    SELECT min((value->>'level')::integer) INTO v_first_pending
    FROM jsonb_array_elements(v_pending) AS q(value)
    WHERE coalesce(value->>'level','') ~ '^[0-9]{1,2}$';

    IF v_first_pending IS NULL THEN
      RAISE EXCEPTION 'Tamamlanmayi bekleyen bir seviye adimi yok.';
    END IF;
    IF v_ack_level <> v_first_pending THEN
      RAISE EXCEPTION 'Seviyeler sirayla tamamlanmali. Once seviye % adimini tamamla.',v_first_pending;
    END IF;
  END IF;

  -- Oyuncudan gelen state alanina guvenme; yalnizca sunucuda tutulmus kuyrugu koru.
  v_payload := p_character - 'levelUpState' - 'levelUpAcknowledgeLevel';
  PERFORM public.dnd_save_character_v2_084_base(p_room_code,p_invite_key,p_member_id,v_payload);

  SELECT coalesce(character,'{}'::jsonb) INTO v_saved
  FROM public.dnd_players
  WHERE id=p_member_id AND room_id=v_room_id AND role='player'
  FOR UPDATE;

  IF v_ack_level IS NOT NULL THEN
    v_class := coalesce(v_saved->>'class','');
    v_subclass := coalesce(v_saved->>'subclass','');
    v_subclass_unlock := CASE WHEN v_class IN ('Cleric','Sorcerer','Warlock') THEN 1
                              WHEN v_class IN ('Druid','Wizard') THEN 2 ELSE 3 END;
    v_asi_levels := CASE
      WHEN v_class='Fighter' THEN ARRAY[4,6,8,12,14,16,19]
      WHEN v_class='Rogue' THEN ARRAY[4,8,10,12,16,19]
      ELSE ARRAY[4,8,12,16,19] END;

    IF v_ack_level=v_subclass_unlock AND v_subclass='' THEN
      RAISE EXCEPTION 'Seviye % adimini tamamlamak icin once alt sinifini sec.',v_ack_level;
    END IF;

    IF v_ack_level=ANY(v_asi_levels) THEN
      SELECT EXISTS(
        SELECT 1 FROM jsonb_array_elements(coalesce(v_saved->'asiChoices','[]'::jsonb)) AS a(value)
        WHERE coalesce(a.value->>'level','') ~ '^[0-9]{1,2}$'
          AND (a.value->>'level')::integer=v_ack_level
      ) INTO v_choice_exists;
      IF NOT coalesce(v_choice_exists,false) THEN
        RAISE EXCEPTION 'Seviye % adimini tamamlamak icin Yetenek Puani Artisi veya Hüner secimini yap.',v_ack_level;
      END IF;
    END IF;

    SELECT coalesce(jsonb_agg(value ORDER BY (value->>'level')::integer),'[]'::jsonb)
    INTO v_pending_after
    FROM jsonb_array_elements(v_pending) AS q(value)
    WHERE (value->>'level')::integer <> v_ack_level;

    IF NOT EXISTS (
      SELECT 1 FROM jsonb_array_elements(v_completed) AS c(value)
      WHERE CASE WHEN jsonb_typeof(c.value)='number' THEN (c.value::text)::integer
                 ELSE coalesce(nullif(c.value->>'level','')::integer,-1) END = v_ack_level
    ) THEN
      v_completed := v_completed || jsonb_build_array(v_ack_level);
    END IF;
  END IF;

  v_state := jsonb_build_object(
    'version',1,
    'pendingLevels',v_pending_after,
    'completedLevels',v_completed,
    'lastKnownLevel',coalesce(nullif(v_saved->>'level','')::integer,1)
  );

  UPDATE public.dnd_players
  SET character = v_saved || jsonb_build_object('levelUpState',v_state)
  WHERE id=p_member_id AND room_id=v_room_id AND role='player';

  RETURN true;
END;
$function$;

ALTER FUNCTION public.dnd_save_character_v2(text,text,uuid,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.dnd_save_character_v2(text,text,uuid,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.dnd_save_character_v2(text,text,uuid,jsonb) TO anon, authenticated;

COMMIT;

-- Dogrulama sorgusu (salt okunur):
-- SELECT to_regprocedure('public.dnd_apply_gm_update_v1(text,text,text,jsonb,text)') IS NOT NULL AS gm_wrapper,
--        to_regprocedure('public.dnd_save_character_v2(text,text,uuid,jsonb)') IS NOT NULL AS save_wrapper,
--        to_regprocedure('public.dnd_apply_gm_update_v1_084_base(text,text,text,jsonb,text)') IS NOT NULL AS gm_base,
--        to_regprocedure('public.dnd_save_character_v2_084_base(text,text,uuid,jsonb)') IS NOT NULL AS save_base;