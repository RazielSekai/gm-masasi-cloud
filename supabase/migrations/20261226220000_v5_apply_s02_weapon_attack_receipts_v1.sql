-- V5 Combat Owner consumes a verified S-02 weapon attack receipt exactly once.
-- Damage is derived exclusively from the signed, S-02-owned receipt payload.
BEGIN;

ALTER TABLE gm_s02.receipts
  ADD COLUMN IF NOT EXISTS v5_combat_applied_at timestamptz,
  ADD COLUMN IF NOT EXISTS v5_combat_operation_id uuid,
  ADD COLUMN IF NOT EXISTS v5_combat_apply_result jsonb;

CREATE OR REPLACE FUNCTION public.gm_v5_apply_s02_weapon_attack_receipt_v1(
  p_room_id uuid,
  p_world_id uuid,
  p_campaign_id uuid,
  p_encounter_id uuid,
  p_expected_revision bigint,
  p_user_id uuid,
  p_member_id uuid,
  p_command_id uuid,
  p_operation_id uuid,
  p_request_id uuid,
  p_idempotency_key text,
  p_request_digest text,
  p_receipt_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_receipt gm_s02.receipts%ROWTYPE;
  v_binding record;
  v_attack jsonb;
  v_request jsonb;
  v_attacker gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_room_turn integer;
  v_hit boolean;
  v_damage integer;
  v_damage_type text;
  v_magical boolean;
  v_result jsonb;
  v_effects jsonb;
  v_idem text;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_S02_ATTACK_RECEIPT_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL
     OR p_encounter_id IS NULL OR p_expected_revision IS NULL OR p_expected_revision<1
     OR p_user_id IS NULL OR p_member_id IS NULL OR p_command_id IS NULL
     OR p_operation_id IS NULL OR p_request_id IS NULL OR p_receipt_id IS NULL
     OR p_idempotency_key IS NULL OR length(p_idempotency_key) NOT BETWEEN 8 AND 180
     OR p_request_digest IS NULL OR p_request_digest !~ '^sha256:[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'V5_S02_ATTACK_RECEIPT_INPUT_INVALID';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||p_room_id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:s02-attack:'||p_receipt_id::text,0));

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND world_id=p_world_id AND campaign_id=p_campaign_id
   FOR UPDATE;
  IF NOT FOUND OR v_encounter.status<>'active'
     OR v_encounter.created_by IS NULL THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_ATTACK_ENCOUNTER_NOT_ACTIVE');
  END IF;

  SELECT * INTO v_receipt
    FROM gm_s02.receipts
   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id
   FOR UPDATE;
  IF NOT FOUND OR v_receipt.consumed_at IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_ATTACK_RECEIPT_NOT_FOUND_OR_CONSUMED');
  END IF;

  IF v_receipt.v5_combat_applied_at IS NOT NULL THEN
    IF v_receipt.v5_combat_apply_result IS NULL
       OR v_receipt.v5_combat_operation_id IS DISTINCT FROM p_operation_id THEN
      RETURN jsonb_build_object('status','conflict','error_code','V5_S02_ATTACK_RECEIPT_ALREADY_CONSUMED');
    END IF;
    RETURN jsonb_build_object(
      'contract_version','GM_OWNER_RESULT_V1',
      'status','duplicate',
      'receipt_id',p_receipt_id,
      'original_operation_id',v_receipt.v5_combat_operation_id,
      'attack_outcome',CASE WHEN coalesce(v_receipt.result->>'hit','false')='true' THEN 'hit' ELSE 'miss' END,
      'attack_result',v_receipt.result,
      'combat_result',v_receipt.v5_combat_apply_result,
      'resulting_revision',v_receipt.v5_combat_apply_result->>'resulting_revision',
      'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
        'action','do_not_retry','retry_after_ms',null)
    );
  END IF;

  IF v_encounter.revision IS DISTINCT FROM p_expected_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_ATTACK_ENCOUNTER_REVISION_MISMATCH');
  END IF;

  SELECT user_id,approved_sheet,revision,approved_revision
    INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_member_id
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM p_user_id
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_ATTACK_PLAYER_BINDING_INVALID');
  END IF;

  SELECT rpc_result INTO v_request
    FROM gm_s02.roll_requests
   WHERE room_id=p_room_id AND member_id=p_member_id
     AND permit_id=v_receipt.permit_id AND request_kind='attack'
   FOR UPDATE;
  IF v_request IS NULL OR v_request->>'request_kind'<>'attack'
     OR (v_request->>'receipt_id')::uuid IS DISTINCT FROM p_receipt_id
     OR v_request->'result' IS DISTINCT FROM v_receipt.result THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_ATTACK_REQUEST_RECEIPT_MISMATCH');
  END IF;

  v_attack:=v_receipt.result;
  IF v_attack->>'roll_kind'<>'weapon_attack'
     OR v_attack->>'encounter_id'<>p_encounter_id::text
     OR coalesce(v_attack->>'encounter_revision','') !~ '^[0-9]+$'
     OR (v_attack->>'encounter_revision')::bigint<>p_expected_revision
     OR coalesce(v_attack->>'sheet_revision','') !~ '^[0-9]+$'
     OR (v_attack->>'sheet_revision')::bigint<>v_binding.revision
     OR v_attack->>'target_actor_id' IS NULL
     OR coalesce(v_attack->>'hit','') NOT IN ('true','false')
     OR coalesce(v_attack->>'damage_total','') !~ '^[0-9]{1,5}$' THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_ATTACK_RESULT_INVALID');
  END IF;

  SELECT turn_no INTO v_room_turn FROM public.dnd_rooms WHERE id=p_room_id;
  IF v_room_turn IS DISTINCT FROM v_receipt.turn_no
     OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM p_member_id::text THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_ATTACK_TURN_CHANGED');
  END IF;

  SELECT * INTO v_attacker
    FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_member_id::text
   FOR UPDATE;
  IF NOT FOUND OR v_attacker.actor_type<>'player'
     OR v_attacker.source_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_ATTACK_CHARACTER_REVISION_CHANGED');
  END IF;

  SELECT * INTO v_target
    FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=v_attack->>'target_actor_id'
   FOR UPDATE;
  IF NOT FOUND OR v_target.hit_points<=0 THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_ATTACK_TARGET_CHANGED');
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM gm_s02.permits q
     WHERE q.id=v_receipt.permit_id AND q.room_id=p_room_id
       AND q.member_id=p_member_id AND q.sheet_revision=v_binding.revision
       AND q.revoked_at IS NULL
  ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_ATTACK_PERMIT_INVALID');
  END IF;

  v_hit:=(v_attack->>'hit')::boolean;
  v_damage:=(v_attack->>'damage_total')::integer;
  v_damage_type:=lower(coalesce(v_attack->>'damage_type',''));
  IF v_damage_type NOT IN ('acid','bludgeoning','cold','fire','force','lightning',
    'necrotic','piercing','poison','psychic','radiant','slashing','thunder') THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_ATTACK_DAMAGE_TYPE_INVALID');
  END IF;
  v_magical:=coalesce((v_attack->>'damage_magical')::boolean,false);

  -- Zero damage records a resolved miss without changing HP. A hit uses the
  -- already-rolled total; the Combat Owner still applies defenses and temp HP.
  v_effects:=jsonb_build_array(jsonb_build_object(
    'type','damage',
    'target_actor_id',v_target.actor_id,
    'source_actor_id',p_member_id::text,
    'amount',CASE WHEN v_hit THEN v_damage ELSE 0 END,
    'damage_type',v_damage_type,
    'magical',v_magical
  ));

  v_result:=public.gm_v5_apply_combat_effects_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
    v_encounter.created_by,p_command_id,p_operation_id,p_request_id,
    p_idempotency_key,p_request_digest,v_effects
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN
    RETURN v_result;
  END IF;

  UPDATE gm_s02.receipts
     SET v5_combat_applied_at=clock_timestamp(),
         v5_combat_operation_id=p_operation_id,
         v5_combat_apply_result=v_result
   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;

  RETURN jsonb_build_object(
    'contract_version','GM_OWNER_RESULT_V1',
    'status',v_result->>'status',
    'receipt_id',p_receipt_id,
    'attack_outcome',CASE WHEN v_hit THEN 'hit' ELSE 'miss' END,
    'attack_result',v_attack,
    'combat_result',v_result,
    'resulting_revision',v_result->'resulting_revision',
    'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
      'action','query_operation','retry_after_ms',0)
  );
END;
$fn$;

ALTER FUNCTION public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid) TO service_role;

NOTIFY pgrst,'reload schema';
COMMIT;
