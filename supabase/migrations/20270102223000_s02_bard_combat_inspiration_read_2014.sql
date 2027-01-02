-- Recipient-side read API for an active College of Valor Combat Inspiration die.
-- The endpoint reveals only the caller's own active effect and never returns
-- another player's private character sheet or resource data.
BEGIN;

CREATE OR REPLACE FUNCTION public.s02_bard_combat_inspiration_available_v1(
  p_code text,
  p_invite text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_effect gm_s02.bardic_inspiration_effects_2014%ROWTYPE;
  v_source gm_s02.bindings%ROWTYPE;
  v_combatant gm_combat.combatant_states%ROWTYPE;
  v_source_name text;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_READ_AUTH_REQUIRED';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;

  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);
  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RAISE EXCEPTION 'S02_CURRENT_GM_APPROVED_SHEET_REQUIRED';
  END IF;

  SELECT * INTO v_effect
    FROM gm_s02.bardic_inspiration_effects_2014
   WHERE room_id=v_room.id AND target_member_id=v_member
     AND status='active' AND expires_at>clock_timestamp()
   ORDER BY granted_at DESC,id
   LIMIT 1 FOR SHARE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','none','available',false);
  END IF;

  SELECT * INTO v_source
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_effect.source_member_id
   FOR SHARE;
  IF NOT FOUND OR v_source.approved_sheet IS NULL
     OR v_source.approved_revision IS DISTINCT FROM v_source.revision
     OR v_source.revision IS DISTINCT FROM v_effect.source_sheet_revision
     OR NOT gm_s02.bard_is_college_of_valor_2014(v_source.approved_sheet) THEN
    RETURN jsonb_build_object('status','none','available',false,'reason','valor_source_not_current');
  END IF;

  SELECT * INTO v_combatant
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_effect.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR SHARE;
  IF NOT FOUND OR v_combatant.hit_points<=0 THEN
    RETURN jsonb_build_object('status','none','available',false,'reason','recipient_not_active');
  END IF;

  SELECT coalesce(nullif(display_name,''),nullif(character->>'name',''),'Cesaret Koleji Ozanı')
    INTO v_source_name
    FROM public.dnd_players
   WHERE id=v_effect.source_member_id AND room_id=v_room.id;

  RETURN jsonb_build_object(
    'status','active','available',true,'effect_id',v_effect.id,
    'die_faces',v_effect.die_faces,'die','d'||v_effect.die_faces,
    'source_member_id',v_effect.source_member_id,'source_name',v_source_name,
    'expires_at',v_effect.expires_at,'encounter_id',v_effect.encounter_id,
    'target_member_id',v_member
  );
END;
$fn$;

ALTER FUNCTION public.s02_bard_combat_inspiration_available_v1(text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_combat_inspiration_available_v1(text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_combat_inspiration_available_v1(text,text) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_combat_inspiration_available_v1(text,text)
  IS 'Returns only the authenticated recipient’s own current Valor Combat Inspiration die; no character-sheet data is exposed.';
NOTIFY pgrst,'reload schema';
COMMIT;
