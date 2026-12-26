-- Save character narrative fields through the authenticated S-02 member binding.
-- This preserves all mechanical character data and only patches the seven story fields.

CREATE OR REPLACE FUNCTION public.dnd_save_character_story_v1(
  p_fields jsonb,
  p_invite_key text,
  p_member_id uuid,
  p_room_code text
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'gm_s02'
AS $function$
DECLARE
  v_room public.dnd_rooms;
  v_member_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Oturum doğrulanamadı.';
  END IF;

  IF p_fields IS NULL OR jsonb_typeof(p_fields) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'Hikâye alanları geçersiz.';
  END IF;

  IF octet_length(p_fields::text) > 50000 THEN
    RAISE EXCEPTION 'Hikâye alanları izin verilen toplam boyutu aşıyor.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM jsonb_object_keys(p_fields) AS k(key)
    WHERE k.key NOT IN (
      'appearanceDescription', 'backstory', 'motivation',
      'personality', 'ideals', 'bonds', 'flaws'
    )
  ) THEN
    RAISE EXCEPTION 'Hikâye kaydında izin verilmeyen alan var.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM jsonb_each(p_fields) AS e(key, value)
    WHERE jsonb_typeof(e.value) IS DISTINCT FROM 'string'
  ) THEN
    RAISE EXCEPTION 'Hikâye alanlarının tamamı metin olmalı.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM jsonb_each_text(p_fields) AS e(key, value)
    WHERE length(e.value) > CASE
      WHEN e.key = 'appearanceDescription' THEN 8000
      WHEN e.key = 'backstory' THEN 12000
      ELSE 4000
    END
  ) THEN
    RAISE EXCEPTION 'Hikâye alanlarından biri izin verilen karakter sınırını aşıyor.';
  END IF;

  v_room := gm_s02.room(p_room_code);

  IF v_room.invite_key IS DISTINCT FROM trim(coalesce(p_invite_key, '')) THEN
    RAISE EXCEPTION 'Oda daveti doğrulanamadı.';
  END IF;

  v_member_id := gm_s02.member(v_room.id);

  IF v_member_id IS DISTINCT FROM p_member_id THEN
    RAISE EXCEPTION 'Bu karakterin hikâyesini yalnızca bağlı oyuncu güncelleyebilir.';
  END IF;

  UPDATE public.dnd_players
  SET character = coalesce(character, '{}'::jsonb) || p_fields
  WHERE id = v_member_id
    AND room_id = v_room.id
    AND role = 'player';

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Karakter kaydı bulunamadı.';
  END IF;

  RETURN true;
END;
$function$;

REVOKE ALL ON FUNCTION public.dnd_save_character_story_v1(jsonb, text, uuid, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.dnd_save_character_story_v1(jsonb, text, uuid, text) FROM anon;
GRANT EXECUTE ON FUNCTION public.dnd_save_character_story_v1(jsonb, text, uuid, text) TO authenticated;

COMMENT ON FUNCTION public.dnd_save_character_story_v1(jsonb, text, uuid, text)
IS 'S-02 authenticated member-bound patch of character story fields only; mechanical character values are preserved.';

NOTIFY pgrst, 'reload schema';
