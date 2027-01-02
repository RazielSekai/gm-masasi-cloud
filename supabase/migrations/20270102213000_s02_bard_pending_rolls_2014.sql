-- Read-only, room-scoped list of rolls a College of Lore Bard may still
-- affect with Cutting Words. Only minimal roll metadata is returned.
BEGIN;

CREATE OR REPLACE FUNCTION public.s02_bard_pending_rolls_v1(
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
  v_bard_state gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_items jsonb;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_BARD_PENDING_ROLLS_AUTH_REQUIRED';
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
  IF lower(translate(coalesce(v_binding.approved_sheet->>'class',''),'çğıöşü','cgiosu'))
       NOT IN ('bard','ozan','buyucu ozan')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$'
     OR (v_binding.approved_sheet->>'level')::integer<3
     OR lower(translate(coalesce(
       v_binding.approved_sheet->>'subclass',
       v_binding.approved_sheet->>'subclassName',
       v_binding.approved_sheet->>'subclassId',''
     ),'çğıöşü','cgiosu')) NOT IN
       ('lore','bilgi','bilgi koleji','college of lore','lore college') THEN
    RAISE EXCEPTION 'S02_BARD_PENDING_ROLLS_LORE_COLLEGE_REQUIRED';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC,created_at DESC,encounter_id
   LIMIT 1 FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_PENDING_ROLLS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;

  SELECT * INTO v_bard_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR SHARE;
  IF NOT FOUND OR v_bard_state.hit_points<=0
     OR EXISTS (
       SELECT 1 FROM jsonb_array_elements(
         CASE WHEN jsonb_typeof(v_bard_state.conditions)='array'
           THEN v_bard_state.conditions ELSE '[]'::jsonb END
       ) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
         c.value->>'displayName',c.value #>> '{}')) IN
         ('incapacitated','paralyzed','stunned','unconscious','petrified',
          'blinded','etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz',
          'taşlaşmış','kör')
     ) THEN
    RAISE EXCEPTION 'S02_BARD_PENDING_ROLLS_BARD_CANNOT_REACT';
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
          'roll_kind',CASE WHEN rr.request_kind='check' THEN 'ability_check'
            WHEN rr.rpc_result #>> '{result,damage_total}' IS NOT NULL
              AND rr.rpc_result #>> '{result,hit}'='true'
              THEN 'damage'
            ELSE 'attack' END,
          'request_kind',rr.request_kind,
          'member_id',rr.member_id,
          'member_name',coalesce(nullif(target.display_name,''),nullif(target.character->>'name',''),'Oyuncu'),
          'roll_label',CASE
            WHEN rr.request_kind='check' THEN coalesce(nullif(parsed.result->>'roll_message',''),'Yetenek kontrolü')
            WHEN parsed.result->>'roll_kind'='weapon_attack' THEN
              coalesce(nullif(parsed.result->>'weapon_name',''),'Silah saldırısı')
            ELSE 'Saldırı zarı' END,
          'total',CASE WHEN coalesce(parsed.result->>'total','') ~ '^-?[0-9]{1,5}$'
            THEN (parsed.result->>'total')::integer ELSE NULL END,
          'natural',CASE WHEN coalesce(parsed.result->>'natural','') ~ '^[0-9]{1,2}$'
            THEN (parsed.result->>'natural')::integer ELSE NULL END,
          'target_name',coalesce(nullif(target.display_name,''),nullif(target.character->>'name',''),'Oyuncu')
        ) AS item
      FROM gm_s02.roll_requests rr
      JOIN gm_s02.receipts receipt
        ON receipt.room_id=rr.room_id
       AND receipt.member_id=rr.member_id
       AND receipt.permit_id=rr.permit_id
       AND receipt.id=(rr.rpc_parsed.result->>'receipt_id')::uuid
      JOIN public.dnd_players target
        ON target.id=rr.member_id AND target.room_id=rr.room_id
      CROSS JOIN LATERAL (SELECT rr.rpc_result->'result' AS result) parsed
      WHERE rr.room_id=v_room.id
        AND rr.member_id<>v_member
        AND rr.request_kind IN ('check','attack')
        AND receipt.consumed_at IS NOT NULL
        AND (
          (rr.request_kind='check'
            AND position('yetenek kontrolü' IN lower(coalesce(parsed.result->>'roll_message','')))>0
            AND coalesce(parsed.result->>'total','') ~ '^-?[0-9]{1,5}$'
            AND coalesce(parsed.result->>'dc','') ~ '^[0-9]{1,2}$')
          OR
          (rr.request_kind='attack'
            AND parsed.result->>'roll_kind'='weapon_attack'
            AND coalesce(parsed.result->>'encounter_id','')=v_encounter.encounter_id::text
            AND coalesce(parsed.result->>'target_actor_id','')<>''
            AND coalesce(parsed.result->>'natural','') ~ '^(1[0-9]|[2-9])$'
            AND coalesce(parsed.result->>'total','') ~ '^-?[0-9]{1,5}$'
            AND coalesce(parsed.result->>'target_ac','') ~ '^[0-9]{1,3}$'
            AND receipt.v5_combat_applied_at IS NULL)
        )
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
    'status','ok','encounter_id',v_encounter.encounter_id,
    'items',v_items
  );
END;
$fn$;

ALTER FUNCTION public.s02_bard_pending_rolls_v1(text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_pending_rolls_v1(text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_pending_rolls_v1(text,text) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_pending_rolls_v1(text,text)
  IS 'College of Lore read-only picker for unresolved party ability checks and weapon attacks; returns minimal data for Cutting Words.';
NOTIFY pgrst,'reload schema';
COMMIT;
