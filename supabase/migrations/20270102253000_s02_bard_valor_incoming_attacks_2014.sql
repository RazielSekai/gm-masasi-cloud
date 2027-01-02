-- Read-only recipient picker for pending attacks aimed at a Valor Bard's
-- Combat Inspiration recipient. Only the recipient's own incoming attacks
-- are exposed; the caller must have a live Valor die and a free reaction.
BEGIN;

CREATE OR REPLACE FUNCTION public.s02_bard_valor_incoming_attacks_v1(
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
  v_encounter gm_combat.encounters%ROWTYPE;
  v_effect gm_s02.bardic_inspiration_effects_2014%ROWTYPE;
  v_source gm_s02.bindings%ROWTYPE;
  v_bard_state gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_items jsonb;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_BARD_VALOR_INCOMING_ATTACKS_AUTH_REQUIRED';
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
    RAISE EXCEPTION 'S02_BARD_VALOR_INCOMING_ATTACKS_CURRENT_VALOR_SOURCE_REQUIRED';
  END IF;

  SELECT * INTO v_effect
    FROM gm_s02.bardic_inspiration_effects_2014
   WHERE room_id=v_room.id AND target_member_id=v_member
     AND status='active' AND expires_at>clock_timestamp()
   ORDER BY granted_at DESC,id
   LIMIT 1 FOR SHARE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','none','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_source
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_effect.source_member_id
   FOR SHARE;
  IF NOT FOUND OR v_source.approved_sheet IS NULL
     OR v_source.approved_revision IS DISTINCT FROM v_source.revision
     OR v_source.revision IS DISTINCT FROM v_effect.source_sheet_revision
     OR NOT gm_s02.bard_is_college_of_valor_2014(v_source.approved_sheet) THEN
    RETURN jsonb_build_object('status','none','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND encounter_id=v_effect.encounter_id
     AND status='active' AND initiative_state->>'status'='active'
   FOR SHARE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','none','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_bard_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR SHARE;
  IF NOT FOUND OR v_bard_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_VALOR_INCOMING_ATTACKS_RECIPIENT_NOT_ACTIVE';
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR SHARE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT coalesce(jsonb_agg(q.item ORDER BY q.created_at DESC),'[]'::jsonb)
    INTO v_items
    FROM (
      SELECT
        rr.created_at,
        jsonb_build_object(
          'receipt_id',receipt.id,
          'attacker_member_id',rr.member_id,
          'attacker_name',coalesce(nullif(attacker.display_name,''),nullif(attacker.character->>'name',''),'Saldıran'),
          'weapon_name',coalesce(nullif(parsed.result->>'weapon_name',''),'Silah saldırısı'),
          'total',(parsed.result->>'total')::integer,
          'natural',(parsed.result->>'natural')::integer,
          'target_ac',(parsed.result->>'target_ac')::integer,
          'die_faces',v_effect.die_faces,
          'die','d'||v_effect.die_faces
        ) AS item
      FROM gm_s02.roll_requests rr
      JOIN gm_s02.receipts receipt
        ON receipt.room_id=rr.room_id
       AND receipt.member_id=rr.member_id
       AND receipt.permit_id=rr.permit_id
       AND receipt.id=(rr.rpc_result->>'receipt_id')::uuid
      JOIN public.dnd_players attacker
        ON attacker.id=rr.member_id AND attacker.room_id=rr.room_id
      CROSS JOIN LATERAL (SELECT rr.rpc_result->'result' AS result) parsed
      WHERE rr.room_id=v_room.id
        AND rr.member_id<>v_member
        AND rr.request_kind='attack'
        AND receipt.consumed_at IS NOT NULL
        AND receipt.v5_combat_applied_at IS NULL
        AND parsed.result->>'roll_kind'='weapon_attack'
        AND coalesce(parsed.result->>'encounter_id','')=v_encounter.encounter_id::text
        AND parsed.result->>'target_actor_id'=v_member::text
        AND coalesce(parsed.result->>'hit','')='true'
        AND coalesce(parsed.result->>'natural','') ~ '^(2|[3-9]|1[0-9])$'
        AND coalesce(parsed.result->>'total','') ~ '^-?[0-9]{1,5}$'
        AND coalesce(parsed.result->>'target_ac','') ~ '^[0-9]{1,3}$'
        AND NOT (parsed.result ? 'valor_combat_inspiration_bonus')
        AND NOT EXISTS (
          SELECT 1
            FROM jsonb_array_elements(
              CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
                THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
            ) decision(value)
           WHERE decision.value->>'kind'='s02_roll_resolution'
             AND decision.value->>'receipt_id'=receipt.id::text
        )
      ORDER BY rr.created_at DESC
      LIMIT 20
    ) q;

  RETURN jsonb_build_object(
    'status','ok','available',true,'die_faces',v_effect.die_faces,
    'die','d'||v_effect.die_faces,'items',v_items
  );
END;
$fn$;

ALTER FUNCTION public.s02_bard_valor_incoming_attacks_v1(text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_valor_incoming_attacks_v1(text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_valor_incoming_attacks_v1(text,text) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_valor_incoming_attacks_v1(text,text)
  IS 'Returns only unresolved weapon attacks against the authenticated Valor Bard inspiration recipient while their reaction and die remain available.';
NOTIFY pgrst,'reload schema';
COMMIT;
