-- GM Masasi 08.4.2 Aday: Sehhar cagrilarinda kalici secim kilidi ve kural ayrintilari.
-- Gereksinim: 08.4 temel migration'i uygulanmis olmali.
-- Bu migration dnd_save_character_v3 fonksiyonunu kendisi olusturur/gunceller; onceden var olmasi gerekmez.
-- Yeni tablo eklemez; mevcut dnd_players.character JSON alanini kullanir.
-- Oyuncunun classChoices.warlock.lockedAtLevel alani sunucu tarafinda yonetilir.

BEGIN;

DO $precheck$
BEGIN
  IF to_regclass('public.dnd_players') IS NULL THEN
    RAISE EXCEPTION 'dnd_players tablosu bulunamadi.';
  END IF;
  IF to_regprocedure('public.dnd_save_character_v2(text,text,uuid,jsonb)') IS NULL THEN
    RAISE EXCEPTION '08.4 once uygulanmali: dnd_save_character_v2 bulunamadi.';
  END IF;
  -- dnd_save_character_v3 icin on kontrol YOK: asagidaki CREATE OR REPLACE
  -- fonksiyonu yoksa olusturur, varsa 08.4.2 kilit mantigiyla gunceller.
END;
$precheck$;

-- 08.4.1 ile daha once cagrilarini kaydetmis karakterleri secim yaptiklari
-- mevcut Sehhar seviyesinde kilitle. Boyleyce guncelleme, onceki secimleri
-- geriye donuk olarak degistirme hakki dogurmaz.
UPDATE public.dnd_players p
SET character = jsonb_set(
  p.character,
  '{classChoices,warlock}',
  (p.character #> '{classChoices,warlock}') || jsonb_build_object(
    'version', 2,
    'lockedAtLevel', CASE
      WHEN coalesce(p.character->>'level','') ~ '^[0-9]{1,2}$'
        THEN greatest(1, least(20, (p.character->>'level')::integer))
      ELSE 1
    END
  ),
  true
)
WHERE p.role='player'
  AND p.character->>'class'='Warlock'
  AND jsonb_typeof(p.character #> '{classChoices,warlock}')='object'
  AND CASE
    WHEN jsonb_typeof(p.character #> '{classChoices,warlock,invocations}')='array'
      THEN jsonb_array_length(p.character #> '{classChoices,warlock,invocations}') > 0
    ELSE false
  END
  AND CASE
    WHEN coalesce(p.character #>> '{classChoices,warlock,lockedAtLevel}','') ~ '^[0-9]{1,2}$'
      THEN (p.character #>> '{classChoices,warlock,lockedAtLevel}')::integer NOT BETWEEN 1 AND 20
    ELSE true
  END;

CREATE OR REPLACE FUNCTION public.dnd_save_character_v3(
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
  v_existing_class text;
  v_class text;
  v_level integer;
  v_old_level integer;
  v_choices jsonb;
  v_old_choices jsonb;
  v_warlock jsonb;
  v_old_warlock jsonb;
  v_invocations jsonb;
  v_old_invocations jsonb;
  v_invocation_count integer;
  v_distinct_count integer;
  v_old_invocation_count integer;
  v_removed_count integer := 0;
  v_allowed_replacements integer := 0;
  v_expected_count integer;
  v_old_lock_level integer;
  v_lock_target integer;
  v_pact text;
  v_old_pact text;
  v_eldritch_blast boolean := false;
  v_bad_choice text;
  v_payload jsonb;
BEGIN
  IF p_character IS NULL OR jsonb_typeof(p_character) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'Karakter verisi JSON nesnesi olmali.';
  END IF;

  SELECT id INTO v_room_id
  FROM public.dnd_rooms
  WHERE room_code=upper(trim(p_room_code)) AND invite_key=trim(p_invite_key);
  IF v_room_id IS NULL THEN
    RAISE EXCEPTION 'Oda dogrulanamadi.';
  END IF;

  SELECT coalesce(character,'{}'::jsonb) INTO v_existing
  FROM public.dnd_players
  WHERE id=p_member_id AND room_id=v_room_id AND role='player'
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Karakter guncellenemedi.';
  END IF;

  v_existing_class := coalesce(v_existing->>'class','');
  v_class := coalesce(p_character->>'class','');

  -- Bu surumde coklu siniflama / sinif degistirme desteklenmiyor. Mevcut bir
  -- Sehhar karakterini baska sinifa cevirerek secim kilidini atlamayi engelle.
  IF v_existing_class='Warlock' AND v_class<>'Warlock' THEN
    RAISE EXCEPTION 'Bu karakterin sinifi Sehhar olarak kayitli. Sinif degisikligi bu surumde desteklenmiyor.';
  END IF;

  v_payload := p_character;

  IF v_class='Warlock' THEN
    IF coalesce(p_character->>'level','') !~ '^[0-9]{1,2}$' THEN
      RAISE EXCEPTION 'Sehhar seviyesi gecersiz.';
    END IF;
    v_level := (p_character->>'level')::integer;
    IF v_level < 1 OR v_level > 20 THEN
      RAISE EXCEPTION 'Sehhar seviyesi 1 ile 20 arasinda olmali.';
    END IF;
    v_old_level := CASE
      WHEN coalesce(v_existing->>'level','') ~ '^[0-9]{1,2}$'
        THEN greatest(1, least(20, (v_existing->>'level')::integer))
      ELSE 1
    END;

    v_choices := CASE WHEN jsonb_typeof(p_character->'classChoices')='object'
                      THEN p_character->'classChoices' ELSE '{}'::jsonb END;
    v_old_choices := CASE WHEN jsonb_typeof(v_existing->'classChoices')='object'
                          THEN v_existing->'classChoices' ELSE '{}'::jsonb END;
    v_warlock := CASE WHEN jsonb_typeof(v_choices->'warlock')='object'
                      THEN v_choices->'warlock' ELSE '{}'::jsonb END;
    v_old_warlock := CASE WHEN jsonb_typeof(v_old_choices->'warlock')='object'
                          THEN v_old_choices->'warlock' ELSE '{}'::jsonb END;

    v_invocations := CASE WHEN jsonb_typeof(v_warlock->'invocations')='array'
                          THEN v_warlock->'invocations' ELSE '[]'::jsonb END;
    v_old_invocations := CASE WHEN jsonb_typeof(v_old_warlock->'invocations')='array'
                              THEN v_old_warlock->'invocations' ELSE '[]'::jsonb END;
    IF jsonb_typeof(v_warlock->'invocations') IS NOT NULL
       AND jsonb_typeof(v_warlock->'invocations') IS DISTINCT FROM 'array' THEN
      RAISE EXCEPTION 'Esrarengiz Cagrilar listesi dizi olmali.';
    END IF;

    v_expected_count := CASE
      WHEN v_level >= 18 THEN 8
      WHEN v_level >= 15 THEN 7
      WHEN v_level >= 12 THEN 6
      WHEN v_level >= 9 THEN 5
      WHEN v_level >= 7 THEN 4
      WHEN v_level >= 5 THEN 3
      WHEN v_level >= 2 THEN 2
      ELSE 0
    END;

    SELECT count(*)::integer, count(DISTINCT value)::integer
      INTO v_invocation_count, v_distinct_count
    FROM jsonb_array_elements_text(v_invocations) AS x(value);

    IF v_invocation_count <> v_expected_count THEN
      RAISE EXCEPTION 'Sehhar % seviyede tam % Esrarengiz Cagri secmelidir; kayitli secim: %.',
        v_level, v_expected_count, v_invocation_count;
    END IF;
    IF v_distinct_count <> v_invocation_count THEN
      RAISE EXCEPTION 'Ayni Esrarengiz Cagri birden fazla kez secilemez.';
    END IF;

    -- Her yeni Sehhar seviyesi basina en fazla bir eski cagri degistirilebilir.
    -- Kilit seviyesini istemciden kabul etmiyoruz; eski kayittan okuyup basarili
    -- kayit sonrasi sunucuda ilerletiyoruz.
    v_old_invocation_count := jsonb_array_length(v_old_invocations);
    v_old_lock_level := CASE
      WHEN coalesce(v_old_warlock->>'lockedAtLevel','') ~ '^[0-9]{1,2}$'
       AND (v_old_warlock->>'lockedAtLevel')::integer BETWEEN 1 AND 20
        THEN (v_old_warlock->>'lockedAtLevel')::integer
      ELSE v_old_level
    END;

    SELECT count(*)::integer INTO v_removed_count
    FROM jsonb_array_elements_text(v_old_invocations) AS old_choice(value)
    WHERE NOT EXISTS (
      SELECT 1
      FROM jsonb_array_elements_text(v_invocations) AS new_choice(value)
      WHERE new_choice.value=old_choice.value
    );

    v_allowed_replacements := greatest(0, v_level-v_old_lock_level);
    IF v_removed_count > v_allowed_replacements THEN
      RAISE EXCEPTION 'Ayni seviyede Esrarengiz Cagrilar degistirilemez. % yeni Sehhar seviyesi icin en fazla % cagri degistirebilirsin; bu kayitta % cagri degistiriliyor.',
        greatest(0,v_level-v_old_lock_level), v_allowed_replacements, v_removed_count;
    END IF;

    IF jsonb_typeof(v_warlock->'eldritchBlastKnown') IS NOT NULL
       AND jsonb_typeof(v_warlock->'eldritchBlastKnown') IS DISTINCT FROM 'boolean' THEN
      RAISE EXCEPTION 'Uhrevi Patlama cantrip bilgisi true/false olmali.';
    END IF;
    v_eldritch_blast := coalesce((v_warlock->>'eldritchBlastKnown')::boolean,false);
    v_pact := coalesce(v_warlock->>'pactBoon','');
    v_old_pact := coalesce(v_old_warlock->>'pactBoon','');

    IF v_old_pact<>'' AND v_pact<>v_old_pact THEN
      RAISE EXCEPTION 'Pakt Hediyesi secildikten sonra degistirilemez.';
    END IF;
    IF v_level >= 3 AND v_pact NOT IN ('blade','chain','tome') THEN
      RAISE EXCEPTION '3. seviye Sehhar bir Pakt Hediyesi secmelidir.';
    END IF;
    IF v_level < 3 AND v_pact <> '' THEN
      RAISE EXCEPTION 'Pakt Hediyesi 3. seviyeden once secilemez.';
    END IF;

    -- 2014 Ana Oyuncu Kitabi Esrarengiz Cagri listesi ve on kosullar.
    SELECT x.value INTO v_bad_choice
    FROM jsonb_array_elements_text(v_invocations) AS x(value)
    LEFT JOIN (VALUES
      ('agonizing_blast',2,NULL,true),
      ('armor_of_shadows',2,NULL,false),
      ('ascendant_step',9,NULL,false),
      ('beast_speech',2,NULL,false),
      ('beguiling_influence',2,NULL,false),
      ('bewitching_whispers',7,NULL,false),
      ('book_of_ancient_secrets',2,'tome',false),
      ('chains_of_carceri',15,'chain',false),
      ('devils_sight',2,NULL,false),
      ('dreadful_word',7,NULL,false),
      ('eldritch_sight',2,NULL,false),
      ('eldritch_spear',2,NULL,true),
      ('eyes_of_rune_keeper',2,NULL,false),
      ('fiendish_vigor',2,NULL,false),
      ('gaze_of_two_minds',2,NULL,false),
      ('lifedrinker',12,'blade',false),
      ('mask_many_faces',2,NULL,false),
      ('master_myriad_forms',15,NULL,false),
      ('minions_chaos',9,NULL,false),
      ('mire_mind',5,NULL,false),
      ('misty_visions',2,NULL,false),
      ('one_with_shadows',5,NULL,false),
      ('otherworldly_leap',9,NULL,false),
      ('repelling_blast',2,NULL,true),
      ('sculptor_flesh',7,NULL,false),
      ('sign_ill_omen',5,NULL,false),
      ('thief_five_fates',2,NULL,false),
      ('thirsting_blade',5,'blade',false),
      ('visions_distant_realms',15,NULL,false),
      ('voice_chain_master',2,'chain',false),
      ('whispers_grave',9,NULL,false),
      ('witch_sight',15,NULL,false)
    ) AS d(id,min_level,required_pact,requires_blast)
      ON d.id=x.value
    WHERE d.id IS NULL
       OR v_level < d.min_level
       OR (d.required_pact IS NOT NULL AND v_pact <> d.required_pact)
       OR (d.requires_blast AND NOT v_eldritch_blast)
    LIMIT 1;

    IF v_bad_choice IS NOT NULL THEN
      RAISE EXCEPTION 'Esrarengiz Cagri secimi gecersiz veya on kosulu karsilanmiyor: %.', v_bad_choice;
    END IF;

    -- Ilk secim yapildiginda veya yeni bir Sehhar seviyesindeki gelisim
    -- kaydedildiginde bu seviye kilitlenir. Istemcinin gonderdigi marker yok sayilir.
    IF v_old_invocation_count=0 OR v_level>v_old_lock_level THEN
      v_lock_target := v_level;
    ELSE
      v_lock_target := v_old_lock_level;
    END IF;

    v_warlock := v_warlock || jsonb_build_object(
      'version', 2,
      'lockedAtLevel', v_lock_target
    );
    v_choices := v_choices || jsonb_build_object('warlock',v_warlock);
    v_payload := jsonb_set(p_character,'{classChoices}',v_choices,true);
  END IF;

  -- 08.4 tarafindaki seviye kuyrugu, sirali gelisim ve karakter kayit akisi korunur.
  RETURN public.dnd_save_character_v2(p_room_code,p_invite_key,p_member_id,v_payload);
END;
$function$;

ALTER FUNCTION public.dnd_save_character_v3(text,text,uuid,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.dnd_save_character_v3(text,text,uuid,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.dnd_save_character_v3(text,text,uuid,jsonb) TO anon, authenticated;
-- Oyuncu dogrudan v2 cagrisi ile v3 dogrulamasini atlayamasin.
REVOKE ALL ON FUNCTION public.dnd_save_character_v2(text,text,uuid,jsonb) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.dnd_save_character_v2(text,text,uuid,jsonb) FROM anon, authenticated;

COMMIT;

-- Migration sonrasi salt okunur kontrol:
-- SELECT to_regprocedure('public.dnd_save_character_v3(text,text,uuid,jsonb)') IS NOT NULL AS save_v3_exists,
--        has_function_privilege('anon','public.dnd_save_character_v3(text,text,uuid,jsonb)','EXECUTE') AS anon_can_save,
--        has_function_privilege('authenticated','public.dnd_save_character_v3(text,text,uuid,jsonb)','EXECUTE') AS authenticated_can_save,
--        has_function_privilege('anon','public.dnd_save_character_v2(text,text,uuid,jsonb)','EXECUTE') AS anon_cannot_bypass;