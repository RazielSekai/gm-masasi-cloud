-- D&D 5e 2014 College of Valor: Combat Inspiration.
-- A recipient may add the active Valor Bard's Inspiration die to weapon damage,
-- or spend a reaction to add it to AC against one pending weapon attack.
BEGIN;

CREATE TABLE gm_s02.bard_combat_inspiration_receipts_2014 (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  roll_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  inspiration_effect_id uuid NOT NULL
    REFERENCES gm_s02.bardic_inspiration_effects_2014(id) ON DELETE RESTRICT,
  use_kind text NOT NULL CHECK (use_kind IN ('weapon_damage','armor_class')),
  die_faces integer NOT NULL CHECK (die_faces IN (6,8,10,12)),
  bonus integer NOT NULL CHECK (bonus BETWEEN 1 AND 12),
  result jsonb NOT NULL CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(room_id,member_id,request_id),
  UNIQUE(room_id,member_id,roll_receipt_id)
);
ALTER TABLE gm_s02.bard_combat_inspiration_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.bard_combat_inspiration_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.bard_combat_inspiration_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_bard_combat_inspiration_v1(
  p_code text,
  p_invite text,
  p_roll_receipt_id uuid,
  p_use_kind text,
  p_request_id uuid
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
  v_source_binding gm_s02.bindings%ROWTYPE;
  v_effect gm_s02.bardic_inspiration_effects_2014%ROWTYPE;
  v_existing gm_s02.bard_combat_inspiration_receipts_2014%ROWTYPE;
  v_request gm_s02.roll_requests%ROWTYPE;
  v_roll_receipt gm_s02.receipts%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_recipient_state gm_combat.combatant_states%ROWTYPE;
  v_other_state gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_result jsonb;
  v_new_result jsonb;
  v_output jsonb;
  v_die_faces integer;
  v_bonus integer;
  v_natural integer;
  v_total integer;
  v_old_ac integer;
  v_new_ac integer;
  v_old_damage integer;
  v_new_damage integer;
  v_new_hit boolean;
  v_attacker_member uuid;
  v_target_actor_id text;
  v_receipt_id uuid;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_roll_receipt_id IS NULL OR p_request_id IS NULL
     OR p_use_kind IS NULL
     OR p_use_kind NOT IN ('weapon_damage','armor_class') THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_AUTH_OR_INPUT_INVALID';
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
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RAISE EXCEPTION 'S02_CURRENT_GM_APPROVED_SHEET_REQUIRED';
  END IF;

  SELECT * INTO v_existing
    FROM gm_s02.bard_combat_inspiration_receipts_2014
   WHERE room_id=v_room.id AND member_id=v_member AND request_id=p_request_id
   FOR UPDATE;
  IF FOUND THEN
    IF v_existing.roll_receipt_id IS DISTINCT FROM p_roll_receipt_id
       OR v_existing.use_kind IS DISTINCT FROM p_use_kind THEN
      RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_REQUEST_ID_REUSED';
    END IF;
    RETURN jsonb_build_object(
      'status','duplicate','receipt_id',v_existing.id,
      'roll_receipt_id',v_existing.roll_receipt_id,
      'use_kind',v_existing.use_kind,'die_faces',v_existing.die_faces,
      'bonus',v_existing.bonus,'result',v_existing.result,
      'idempotent_replay',true
    );
  END IF;

  IF EXISTS (
    SELECT 1 FROM gm_s02.bard_combat_inspiration_receipts_2014
     WHERE room_id=v_room.id AND member_id=v_member
       AND roll_receipt_id=p_roll_receipt_id
  ) THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_ROLL_ALREADY_USED';
  END IF;

  SELECT * INTO v_effect
    FROM gm_s02.bardic_inspiration_effects_2014
   WHERE room_id=v_room.id AND target_member_id=v_member
     AND status='active' AND expires_at>clock_timestamp()
   FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_NO_ACTIVE_DIE';
  END IF;

  SELECT * INTO v_source_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_effect.source_member_id
   FOR SHARE;
  IF NOT FOUND OR v_source_binding.approved_sheet IS NULL
     OR v_source_binding.approved_revision IS DISTINCT FROM v_source_binding.revision
     OR v_source_binding.revision IS DISTINCT FROM v_effect.source_sheet_revision
     OR NOT gm_s02.bard_is_college_of_valor_2014(v_source_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_VALOR_SOURCE_REQUIRED';
  END IF;

  IF p_use_kind='weapon_damage' THEN
    SELECT * INTO v_request
      FROM gm_s02.roll_requests
     WHERE room_id=v_room.id AND member_id=v_member
       AND request_kind='attack'
       AND rpc_result->>'receipt_id'=p_roll_receipt_id::text
     FOR UPDATE;
  ELSE
    SELECT * INTO v_request
      FROM gm_s02.roll_requests
     WHERE room_id=v_room.id AND member_id<>v_member
       AND request_kind='attack'
       AND rpc_result->>'receipt_id'=p_roll_receipt_id::text
       AND rpc_result #>> '{result,target_actor_id}'=v_member::text
     FOR UPDATE;
  END IF;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_WEAPON_ATTACK_RECEIPT_REQUIRED';
  END IF;
  v_attacker_member:=v_request.member_id;

  SELECT * INTO v_roll_receipt
    FROM gm_s02.receipts
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_request.member_id AND permit_id=v_request.permit_id
   FOR UPDATE;
  IF NOT FOUND OR v_roll_receipt.consumed_at IS NULL
     OR v_roll_receipt.v5_combat_applied_at IS NOT NULL
     OR v_request.rpc_result->'result' IS DISTINCT FROM v_roll_receipt.result THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_PENDING_ATTACK_REQUIRED';
  END IF;

  IF EXISTS (
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
          THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
      ) decision(value)
     WHERE decision.value->>'kind'='s02_roll_resolution'
       AND decision.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_GM_ALREADY_RESOLVED_ROLL';
  END IF;

  v_result:=v_roll_receipt.result;
  IF jsonb_typeof(v_result) IS DISTINCT FROM 'object'
     OR v_result->>'roll_kind'<>'weapon_attack'
     OR v_result->>'request_kind'<>'attack'
     OR coalesce(v_result->>'encounter_id','') !~* '^[0-9a-f-]{36}$'
     OR coalesce(v_result->>'natural','') !~ '^(20|1[0-9]|[1-9])
     OR coalesce(v_result->>'total','') !~ '^-?[0-9]{1,5}$'
     OR coalesce(v_result->>'hit','') NOT IN ('true','false') THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_ATTACK_RESULT_INVALID';
  END IF;

  v_natural:=(v_result->>'natural')::integer;
  v_total:=(v_result->>'total')::integer;
  v_target_actor_id:=v_result->>'target_actor_id';
  IF p_use_kind='weapon_damage' THEN
    IF v_request.member_id IS DISTINCT FROM v_member
       OR v_result->>'hit'<>'true'
       OR v_result->>'damage_applied'<>'false'
       OR coalesce(v_result->>'damage_total','') !~ '^[0-9]{1,5}$'
       OR v_result ? 'valor_combat_inspiration_bonus' THEN
      RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_HIT_DAMAGE_REQUIRED';
    END IF;
    v_old_damage:=(v_result->>'damage_total')::integer;
  ELSE
    IF v_request.member_id=v_member
       OR v_target_actor_id IS DISTINCT FROM v_member::text
       OR coalesce(v_result->>'target_ac','') !~ '^[0-9]{1,3}

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id
     AND encounter_id=(v_result->>'encounter_id')::uuid
     AND status='active'
     AND initiative_state->>'status'='active'
   FOR UPDATE;
  IF NOT FOUND
     OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM v_attacker_member::text THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_ATTACK_TURN_REQUIRED';
  END IF;

  SELECT * INTO v_recipient_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  IF NOT FOUND OR v_recipient_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_RECIPIENT_NOT_IN_COMBAT';
  END IF;

  IF p_use_kind='weapon_damage' THEN
    IF v_target_actor_id IS NULL THEN
      RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_ATTACK_TARGET_REQUIRED';
    END IF;
    SELECT * INTO v_other_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_target_actor_id
     FOR SHARE;
  ELSE
    SELECT * INTO v_other_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_attacker_member::text AND actor_type='player'
     FOR SHARE;
  END IF;
  IF NOT FOUND OR v_other_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_OTHER_COMBATANT_REQUIRED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_recipient_state.conditions)='array'
        THEN v_recipient_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_RECIPIENT_CANNOT_ACT';
  END IF;

  IF p_use_kind='armor_class' THEN
    SELECT * INTO v_reaction
      FROM gm_combat.combatant_reaction_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_member::text
     FOR UPDATE;
    IF NOT FOUND OR NOT v_reaction.reaction_available THEN
      RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_REACTION_UNAVAILABLE';
    END IF;
  END IF;

  v_die_faces:=v_effect.die_faces;
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  IF p_use_kind='weapon_damage' THEN
    v_new_damage:=v_old_damage+v_bonus;
    v_new_result:=v_result||jsonb_build_object(
      'damage_total',v_new_damage,
      'valor_combat_inspiration_bonus',v_bonus,
      'valor_combat_inspiration_die_faces',v_die_faces,
      'valor_combat_inspiration_member_id',v_member
    );
  ELSE
    v_new_ac:=v_old_ac+v_bonus;
    v_new_hit:=(v_natural<>1 AND (v_natural=20 OR v_total>=v_new_ac));
    v_new_result:=v_result||jsonb_build_object(
      'target_ac',v_new_ac,
      'hit',v_new_hit,
      'critical',v_natural=20,
      'damage_dice',CASE WHEN v_new_hit THEN coalesce(v_result->'damage_dice','[]'::jsonb) ELSE '[]'::jsonb END,
      'damage_dice_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_dice_total')::integer,0) ELSE 0 END,
      'damage_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_total')::integer,0) ELSE 0 END,
      'damage_applied',false,
      'valor_combat_inspiration_bonus',v_bonus,
      'valor_combat_inspiration_die_faces',v_die_faces,
      'valor_combat_inspiration_member_id',v_member
    );
  END IF;

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_request.rpc_result||jsonb_build_object('result',v_new_result)
   WHERE room_id=v_room.id AND member_id=v_request.member_id
     AND permit_id=v_request.permit_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_REQUEST_SYNC_FAILED'; END IF;

  UPDATE gm_s02.receipts
     SET result=v_new_result
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_request.member_id AND permit_id=v_request.permit_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_RECEIPT_SYNC_FAILED'; END IF;

  IF p_use_kind='armor_class' THEN
    UPDATE gm_combat.combatant_reaction_states
       SET reaction_available=false,last_spent_at=clock_timestamp(),
           revision=revision+1,updated_at=clock_timestamp()
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_member::text AND reaction_available=true;
    IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_REACTION_RACE'; END IF;
  END IF;

  UPDATE gm_s02.bardic_inspiration_effects_2014
     SET status='consumed',used_at=clock_timestamp(),
         used_by_receipt_id=p_roll_receipt_id
   WHERE id=v_effect.id AND room_id=v_room.id
     AND target_member_id=v_member AND status='active';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_DIE_CONSUMPTION_RACE'; END IF;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.bard_combat_inspiration_receipts_2014(
    id,room_id,member_id,request_id,roll_receipt_id,inspiration_effect_id,
    use_kind,die_faces,bonus,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,p_request_id,p_roll_receipt_id,v_effect.id,
    p_use_kind,v_die_faces,v_bonus,v_new_result
  );

  v_output:=jsonb_build_object(
    'status','committed','receipt_id',v_receipt_id,
    'roll_receipt_id',p_roll_receipt_id,'inspiration_effect_id',v_effect.id,
    'use_kind',p_use_kind,'die',format('d%s',v_die_faces),
    'bonus',v_bonus,'reaction_spent',p_use_kind='armor_class',
    'result',v_new_result
  );
  RETURN v_output;
END;
$fn$;

ALTER FUNCTION public.s02_bard_combat_inspiration_v1(text,text,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_combat_inspiration_v1(text,text,uuid,text,uuid)
  FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_combat_inspiration_v1(text,text,uuid,text,uuid)
  TO authenticated;

COMMENT ON FUNCTION public.s02_bard_combat_inspiration_v1(text,text,uuid,text,uuid)
  IS 'College of Valor 2014 Combat Inspiration: add the granted die to weapon damage or increase AC against one pending weapon attack with a reaction; the die and receipt are committed atomically.';
NOTIFY pgrst,'reload schema';
COMMIT;

     OR coalesce(v_result->>'total','') !~ '^-?[0-9]{1,5}$'
     OR coalesce(v_result->>'hit','') NOT IN ('true','false') THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_ATTACK_RESULT_INVALID';
  END IF;

  v_natural:=(v_result->>'natural')::integer;
  v_total:=(v_result->>'total')::integer;
  v_target_actor_id:=v_result->>'target_actor_id';
  IF p_use_kind='weapon_damage' THEN
    IF v_request.member_id IS DISTINCT FROM v_member
       OR v_result->>'hit'<>'true'
       OR v_result->>'damage_applied'<>'false'
       OR coalesce(v_result->>'damage_total','') !~ '^[0-9]{1,5}$'
       OR v_result ? 'valor_combat_inspiration_bonus' THEN
      RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_HIT_DAMAGE_REQUIRED';
    END IF;
    v_old_damage:=(v_result->>'damage_total')::integer;
  ELSE
    IF v_request.member_id=v_member
       OR v_target_actor_id IS DISTINCT FROM v_member::text
       OR coalesce(v_result->>'target_ac','') !~ '^[0-9]{1,3}$'
       OR v_result ? 'valor_combat_inspiration_bonus' THEN
      RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_INCOMING_ATTACK_REQUIRED';
    END IF;
    v_old_ac:=(v_result->>'target_ac')::integer;
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id
     AND encounter_id=(v_result->>'encounter_id')::uuid
     AND status='active'
     AND initiative_state->>'status'='active'
   FOR UPDATE;
  IF NOT FOUND
     OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM v_attacker_member::text THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_ATTACK_TURN_REQUIRED';
  END IF;

  SELECT * INTO v_recipient_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  IF NOT FOUND OR v_recipient_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_RECIPIENT_NOT_IN_COMBAT';
  END IF;

  IF p_use_kind='weapon_damage' THEN
    IF v_target_actor_id IS NULL THEN
      RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_ATTACK_TARGET_REQUIRED';
    END IF;
    SELECT * INTO v_other_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_target_actor_id
     FOR SHARE;
  ELSE
    SELECT * INTO v_other_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_attacker_member::text AND actor_type='player'
     FOR SHARE;
  END IF;
  IF NOT FOUND OR v_other_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_OTHER_COMBATANT_REQUIRED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_recipient_state.conditions)='array'
        THEN v_recipient_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_RECIPIENT_CANNOT_ACT';
  END IF;

  IF p_use_kind='armor_class' THEN
    SELECT * INTO v_reaction
      FROM gm_combat.combatant_reaction_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_member::text
     FOR UPDATE;
    IF NOT FOUND OR NOT v_reaction.reaction_available THEN
      RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_REACTION_UNAVAILABLE';
    END IF;
  END IF;

  v_die_faces:=v_effect.die_faces;
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  IF p_use_kind='weapon_damage' THEN
    v_new_damage:=v_old_damage+v_bonus;
    v_new_result:=v_result||jsonb_build_object(
      'damage_total',v_new_damage,
      'valor_combat_inspiration_bonus',v_bonus,
      'valor_combat_inspiration_die_faces',v_die_faces,
      'valor_combat_inspiration_member_id',v_member
    );
  ELSE
    v_new_ac:=v_old_ac+v_bonus;
    v_new_hit:=(v_natural<>1 AND (v_natural=20 OR v_total>=v_new_ac));
    v_new_result:=v_result||jsonb_build_object(
      'target_ac',v_new_ac,
      'hit',v_new_hit,
      'critical',v_natural=20,
      'damage_dice',CASE WHEN v_new_hit THEN coalesce(v_result->'damage_dice','[]'::jsonb) ELSE '[]'::jsonb END,
      'damage_dice_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_dice_total')::integer,0) ELSE 0 END,
      'damage_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_total')::integer,0) ELSE 0 END,
      'damage_applied',false,
      'valor_combat_inspiration_bonus',v_bonus,
      'valor_combat_inspiration_die_faces',v_die_faces,
      'valor_combat_inspiration_member_id',v_member
    );
  END IF;

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_request.rpc_result||jsonb_build_object('result',v_new_result)
   WHERE room_id=v_room.id AND member_id=v_request.member_id
     AND permit_id=v_request.permit_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_REQUEST_SYNC_FAILED'; END IF;

  UPDATE gm_s02.receipts
     SET result=v_new_result
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_request.member_id AND permit_id=v_request.permit_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_RECEIPT_SYNC_FAILED'; END IF;

  IF p_use_kind='armor_class' THEN
    UPDATE gm_combat.combatant_reaction_states
       SET reaction_available=false,last_spent_at=clock_timestamp(),
           revision=revision+1,updated_at=clock_timestamp()
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_member::text AND reaction_available=true;
    IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_REACTION_RACE'; END IF;
  END IF;

  UPDATE gm_s02.bardic_inspiration_effects_2014
     SET status='consumed',used_at=clock_timestamp(),
         used_by_receipt_id=p_roll_receipt_id
   WHERE id=v_effect.id AND room_id=v_room.id
     AND target_member_id=v_member AND status='active';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_DIE_CONSUMPTION_RACE'; END IF;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.bard_combat_inspiration_receipts_2014(
    id,room_id,member_id,request_id,roll_receipt_id,inspiration_effect_id,
    use_kind,die_faces,bonus,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,p_request_id,p_roll_receipt_id,v_effect.id,
    p_use_kind,v_die_faces,v_bonus,v_new_result
  );

  v_output:=jsonb_build_object(
    'status','committed','receipt_id',v_receipt_id,
    'roll_receipt_id',p_roll_receipt_id,'inspiration_effect_id',v_effect.id,
    'use_kind',p_use_kind,'die',format('d%s',v_die_faces),
    'bonus',v_bonus,'reaction_spent',p_use_kind='armor_class',
    'result',v_new_result
  );
  RETURN v_output;
END;
$fn$;

ALTER FUNCTION public.s02_bard_combat_inspiration_v1(text,text,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_combat_inspiration_v1(text,text,uuid,text,uuid)
  FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_combat_inspiration_v1(text,text,uuid,text,uuid)
  TO authenticated;

COMMENT ON FUNCTION public.s02_bard_combat_inspiration_v1(text,text,uuid,text,uuid)
  IS 'College of Valor 2014 Combat Inspiration: add the granted die to weapon damage or increase AC against one pending weapon attack with a reaction; the die and receipt are committed atomically.';
NOTIFY pgrst,'reload schema';
COMMIT;

       OR v_result ? 'valor_combat_inspiration_bonus' THEN
      RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_INCOMING_ATTACK_REQUIRED';
    END IF;
    IF v_natural IN (1,20) THEN
      RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_AUTOMATIC_ATTACK_OUTCOME';
    END IF;
    v_old_ac:=(v_result->>'target_ac')::integer;
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id
     AND encounter_id=(v_result->>'encounter_id')::uuid
     AND status='active'
     AND initiative_state->>'status'='active'
   FOR UPDATE;
  IF NOT FOUND
     OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM v_attacker_member::text THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_ATTACK_TURN_REQUIRED';
  END IF;

  SELECT * INTO v_recipient_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  IF NOT FOUND OR v_recipient_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_RECIPIENT_NOT_IN_COMBAT';
  END IF;

  IF p_use_kind='weapon_damage' THEN
    IF v_target_actor_id IS NULL THEN
      RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_ATTACK_TARGET_REQUIRED';
    END IF;
    SELECT * INTO v_other_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_target_actor_id
     FOR SHARE;
  ELSE
    SELECT * INTO v_other_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_attacker_member::text AND actor_type='player'
     FOR SHARE;
  END IF;
  IF NOT FOUND OR v_other_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_OTHER_COMBATANT_REQUIRED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_recipient_state.conditions)='array'
        THEN v_recipient_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_RECIPIENT_CANNOT_ACT';
  END IF;

  IF p_use_kind='armor_class' THEN
    SELECT * INTO v_reaction
      FROM gm_combat.combatant_reaction_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_member::text
     FOR UPDATE;
    IF NOT FOUND OR NOT v_reaction.reaction_available THEN
      RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_REACTION_UNAVAILABLE';
    END IF;
  END IF;

  v_die_faces:=v_effect.die_faces;
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  IF p_use_kind='weapon_damage' THEN
    v_new_damage:=v_old_damage+v_bonus;
    v_new_result:=v_result||jsonb_build_object(
      'damage_total',v_new_damage,
      'valor_combat_inspiration_bonus',v_bonus,
      'valor_combat_inspiration_die_faces',v_die_faces,
      'valor_combat_inspiration_member_id',v_member
    );
  ELSE
    v_new_ac:=v_old_ac+v_bonus;
    v_new_hit:=(v_natural<>1 AND (v_natural=20 OR v_total>=v_new_ac));
    v_new_result:=v_result||jsonb_build_object(
      'target_ac',v_new_ac,
      'hit',v_new_hit,
      'critical',v_natural=20,
      'damage_dice',CASE WHEN v_new_hit THEN coalesce(v_result->'damage_dice','[]'::jsonb) ELSE '[]'::jsonb END,
      'damage_dice_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_dice_total')::integer,0) ELSE 0 END,
      'damage_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_total')::integer,0) ELSE 0 END,
      'damage_applied',false,
      'valor_combat_inspiration_bonus',v_bonus,
      'valor_combat_inspiration_die_faces',v_die_faces,
      'valor_combat_inspiration_member_id',v_member
    );
  END IF;

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_request.rpc_result||jsonb_build_object('result',v_new_result)
   WHERE room_id=v_room.id AND member_id=v_request.member_id
     AND permit_id=v_request.permit_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_REQUEST_SYNC_FAILED'; END IF;

  UPDATE gm_s02.receipts
     SET result=v_new_result
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_request.member_id AND permit_id=v_request.permit_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_RECEIPT_SYNC_FAILED'; END IF;

  IF p_use_kind='armor_class' THEN
    UPDATE gm_combat.combatant_reaction_states
       SET reaction_available=false,last_spent_at=clock_timestamp(),
           revision=revision+1,updated_at=clock_timestamp()
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_member::text AND reaction_available=true;
    IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_REACTION_RACE'; END IF;
  END IF;

  UPDATE gm_s02.bardic_inspiration_effects_2014
     SET status='consumed',used_at=clock_timestamp(),
         used_by_receipt_id=p_roll_receipt_id
   WHERE id=v_effect.id AND room_id=v_room.id
     AND target_member_id=v_member AND status='active';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_DIE_CONSUMPTION_RACE'; END IF;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.bard_combat_inspiration_receipts_2014(
    id,room_id,member_id,request_id,roll_receipt_id,inspiration_effect_id,
    use_kind,die_faces,bonus,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,p_request_id,p_roll_receipt_id,v_effect.id,
    p_use_kind,v_die_faces,v_bonus,v_new_result
  );

  v_output:=jsonb_build_object(
    'status','committed','receipt_id',v_receipt_id,
    'roll_receipt_id',p_roll_receipt_id,'inspiration_effect_id',v_effect.id,
    'use_kind',p_use_kind,'die',format('d%s',v_die_faces),
    'bonus',v_bonus,'reaction_spent',p_use_kind='armor_class',
    'result',v_new_result
  );
  RETURN v_output;
END;
$fn$;

ALTER FUNCTION public.s02_bard_combat_inspiration_v1(text,text,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_combat_inspiration_v1(text,text,uuid,text,uuid)
  FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_combat_inspiration_v1(text,text,uuid,text,uuid)
  TO authenticated;

COMMENT ON FUNCTION public.s02_bard_combat_inspiration_v1(text,text,uuid,text,uuid)
  IS 'College of Valor 2014 Combat Inspiration: add the granted die to weapon damage or increase AC against one pending weapon attack with a reaction; the die and receipt are committed atomically.';
NOTIFY pgrst,'reload schema';
COMMIT;

     OR coalesce(v_result->>'total','') !~ '^-?[0-9]{1,5}$'
     OR coalesce(v_result->>'hit','') NOT IN ('true','false') THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_ATTACK_RESULT_INVALID';
  END IF;

  v_natural:=(v_result->>'natural')::integer;
  v_total:=(v_result->>'total')::integer;
  v_target_actor_id:=v_result->>'target_actor_id';
  IF p_use_kind='weapon_damage' THEN
    IF v_request.member_id IS DISTINCT FROM v_member
       OR v_result->>'hit'<>'true'
       OR v_result->>'damage_applied'<>'false'
       OR coalesce(v_result->>'damage_total','') !~ '^[0-9]{1,5}$'
       OR v_result ? 'valor_combat_inspiration_bonus' THEN
      RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_HIT_DAMAGE_REQUIRED';
    END IF;
    v_old_damage:=(v_result->>'damage_total')::integer;
  ELSE
    IF v_request.member_id=v_member
       OR v_target_actor_id IS DISTINCT FROM v_member::text
       OR coalesce(v_result->>'target_ac','') !~ '^[0-9]{1,3}$'
       OR v_result ? 'valor_combat_inspiration_bonus' THEN
      RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_INCOMING_ATTACK_REQUIRED';
    END IF;
    v_old_ac:=(v_result->>'target_ac')::integer;
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id
     AND encounter_id=(v_result->>'encounter_id')::uuid
     AND status='active'
     AND initiative_state->>'status'='active'
   FOR UPDATE;
  IF NOT FOUND
     OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM v_attacker_member::text THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_ATTACK_TURN_REQUIRED';
  END IF;

  SELECT * INTO v_recipient_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  IF NOT FOUND OR v_recipient_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_RECIPIENT_NOT_IN_COMBAT';
  END IF;

  IF p_use_kind='weapon_damage' THEN
    IF v_target_actor_id IS NULL THEN
      RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_ATTACK_TARGET_REQUIRED';
    END IF;
    SELECT * INTO v_other_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_target_actor_id
     FOR SHARE;
  ELSE
    SELECT * INTO v_other_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_attacker_member::text AND actor_type='player'
     FOR SHARE;
  END IF;
  IF NOT FOUND OR v_other_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_OTHER_COMBATANT_REQUIRED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_recipient_state.conditions)='array'
        THEN v_recipient_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_RECIPIENT_CANNOT_ACT';
  END IF;

  IF p_use_kind='armor_class' THEN
    SELECT * INTO v_reaction
      FROM gm_combat.combatant_reaction_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_member::text
     FOR UPDATE;
    IF NOT FOUND OR NOT v_reaction.reaction_available THEN
      RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_REACTION_UNAVAILABLE';
    END IF;
  END IF;

  v_die_faces:=v_effect.die_faces;
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  IF p_use_kind='weapon_damage' THEN
    v_new_damage:=v_old_damage+v_bonus;
    v_new_result:=v_result||jsonb_build_object(
      'damage_total',v_new_damage,
      'valor_combat_inspiration_bonus',v_bonus,
      'valor_combat_inspiration_die_faces',v_die_faces,
      'valor_combat_inspiration_member_id',v_member
    );
  ELSE
    v_new_ac:=v_old_ac+v_bonus;
    v_new_hit:=(v_natural<>1 AND (v_natural=20 OR v_total>=v_new_ac));
    v_new_result:=v_result||jsonb_build_object(
      'target_ac',v_new_ac,
      'hit',v_new_hit,
      'critical',v_natural=20,
      'damage_dice',CASE WHEN v_new_hit THEN coalesce(v_result->'damage_dice','[]'::jsonb) ELSE '[]'::jsonb END,
      'damage_dice_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_dice_total')::integer,0) ELSE 0 END,
      'damage_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_total')::integer,0) ELSE 0 END,
      'damage_applied',false,
      'valor_combat_inspiration_bonus',v_bonus,
      'valor_combat_inspiration_die_faces',v_die_faces,
      'valor_combat_inspiration_member_id',v_member
    );
  END IF;

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_request.rpc_result||jsonb_build_object('result',v_new_result)
   WHERE room_id=v_room.id AND member_id=v_request.member_id
     AND permit_id=v_request.permit_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_REQUEST_SYNC_FAILED'; END IF;

  UPDATE gm_s02.receipts
     SET result=v_new_result
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_request.member_id AND permit_id=v_request.permit_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_RECEIPT_SYNC_FAILED'; END IF;

  IF p_use_kind='armor_class' THEN
    UPDATE gm_combat.combatant_reaction_states
       SET reaction_available=false,last_spent_at=clock_timestamp(),
           revision=revision+1,updated_at=clock_timestamp()
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_member::text AND reaction_available=true;
    IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_REACTION_RACE'; END IF;
  END IF;

  UPDATE gm_s02.bardic_inspiration_effects_2014
     SET status='consumed',used_at=clock_timestamp(),
         used_by_receipt_id=p_roll_receipt_id
   WHERE id=v_effect.id AND room_id=v_room.id
     AND target_member_id=v_member AND status='active';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_DIE_CONSUMPTION_RACE'; END IF;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.bard_combat_inspiration_receipts_2014(
    id,room_id,member_id,request_id,roll_receipt_id,inspiration_effect_id,
    use_kind,die_faces,bonus,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,p_request_id,p_roll_receipt_id,v_effect.id,
    p_use_kind,v_die_faces,v_bonus,v_new_result
  );

  v_output:=jsonb_build_object(
    'status','committed','receipt_id',v_receipt_id,
    'roll_receipt_id',p_roll_receipt_id,'inspiration_effect_id',v_effect.id,
    'use_kind',p_use_kind,'die',format('d%s',v_die_faces),
    'bonus',v_bonus,'reaction_spent',p_use_kind='armor_class',
    'result',v_new_result
  );
  RETURN v_output;
END;
$fn$;

ALTER FUNCTION public.s02_bard_combat_inspiration_v1(text,text,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_combat_inspiration_v1(text,text,uuid,text,uuid)
  FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_combat_inspiration_v1(text,text,uuid,text,uuid)
  TO authenticated;

COMMENT ON FUNCTION public.s02_bard_combat_inspiration_v1(text,text,uuid,text,uuid)
  IS 'College of Valor 2014 Combat Inspiration: add the granted die to weapon damage or increase AC against one pending weapon attack with a reaction; the die and receipt are committed atomically.';
NOTIFY pgrst,'reload schema';
COMMIT;
