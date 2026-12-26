-- Expose the read-only ability parity diagnostic to the currently bound S-02 player only.
-- Preserve the existing diagnostic implementation as a private helper.
-- Idempotently handle deployments where the private helper already exists.

DO $migration$
BEGIN
  IF to_regprocedure('gm_private.dnd_debug_character_ability_parity_internal_v1(text,text,uuid,jsonb)') IS NULL THEN
    IF to_regprocedure('gm_private.dnd_debug_character_ability_parity(text,text,uuid,jsonb)') IS NOT NULL THEN
      EXECUTE 'ALTER FUNCTION gm_private.dnd_debug_character_ability_parity(text,text,uuid,jsonb) RENAME TO dnd_debug_character_ability_parity_internal_v1';
    ELSIF to_regprocedure('public.dnd_debug_character_ability_parity(text,text,uuid,jsonb)') IS NOT NULL THEN
      EXECUTE 'ALTER FUNCTION public.dnd_debug_character_ability_parity(text,text,uuid,jsonb) SET SCHEMA gm_private';
      EXECUTE 'ALTER FUNCTION gm_private.dnd_debug_character_ability_parity(text,text,uuid,jsonb) RENAME TO dnd_debug_character_ability_parity_internal_v1';
    ELSE
      RAISE EXCEPTION 'Existing character ability parity diagnostic implementation was not found.';
    END IF;
  END IF;
END;
$migration$;

REVOKE ALL ON FUNCTION gm_private.dnd_debug_character_ability_parity_internal_v1(text, text, uuid, jsonb)
  FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.dnd_debug_character_ability_parity(
  p_room_code text,
  p_invite_key text,
  p_member_id uuid,
  p_character jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'gm_private', 'gm_s02'
AS $function$
DECLARE
  v_room public.dnd_rooms;
  v_bound_member_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Tanı için oyuncu oturumu doğrulanamadı.';
  END IF;

  v_room := gm_s02.room(p_room_code);
  IF v_room.invite_key IS DISTINCT FROM trim(coalesce(p_invite_key, '')) THEN
    RAISE EXCEPTION 'Oda daveti doğrulanamadı.';
  END IF;

  v_bound_member_id := gm_s02.member(v_room.id);
  IF v_bound_member_id IS DISTINCT FROM p_member_id THEN
    RAISE EXCEPTION 'Tanı yalnızca oturum açmış oyuncunun kendi karakterinde çalıştırılabilir.';
  END IF;

  RETURN gm_private.dnd_debug_character_ability_parity_internal_v1(
    p_room_code, p_invite_key, p_member_id, p_character
  );
END;
$function$;

ALTER FUNCTION public.dnd_debug_character_ability_parity(text, text, uuid, jsonb)
  OWNER TO postgres;

REVOKE ALL ON FUNCTION public.dnd_debug_character_ability_parity(text, text, uuid, jsonb)
  FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.dnd_debug_character_ability_parity(text, text, uuid, jsonb)
  TO authenticated;

NOTIFY pgrst, 'reload schema';
