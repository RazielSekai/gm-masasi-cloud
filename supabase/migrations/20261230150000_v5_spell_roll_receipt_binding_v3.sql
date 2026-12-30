-- Strict V3 binding for typed S-02 spell roll receipts.
-- V2 remains the atomic writer; V3 adds room/member/turn/die-face provenance checks.
BEGIN;

CREATE OR REPLACE FUNCTION public.gm_v5_get_spell_engine_context_v3(
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_caster_member_id uuid,p_spell_id text,p_slot_level integer,p_s02_receipt_id uuid,
  p_operation_id uuid,p_request_digest text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_base jsonb;
  v_roll jsonb;
  v_rows jsonb;
  v_expected integer;
  v_all_count integer;
  v_turn integer;
  v_target text;
  v_target_revision bigint;
BEGIN
  v_base:=public.gm_v5_get_spell_engine_context_v2(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,
    p_expected_revision,p_expected_character_revision,p_expected_turn_revision,
    p_caster_member_id,p_spell_id,p_slot_level,p_s02_receipt_id,p_operation_id,p_request_digest
  );
  IF v_base->>'status'<>'ready' THEN RETURN v_base; END IF;

  v_roll:=v_base->'receipt'->'result';
  v_rows:=coalesce(v_base->'roll_receipts','[]'::jsonb);
  v_expected:=CASE WHEN coalesce((v_roll->>'hit')::boolean,false) THEN 2 ELSE 1 END;
  v_turn:=(v_roll->>'turn_no')::integer;
  v_target:=v_roll->>'target_actor_id';
  v_target_revision:=(v_base->'target_state'->>'state_revision')::bigint;
  SELECT count(*) INTO v_all_count FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_receipt_id;
  IF v_all_count<>v_expected THEN
    RETURN jsonb_build_object('status','conflict','error_code','SPELL_ROLL_RECEIPT_SET_INVALID');
  END IF;

  IF jsonb_typeof(v_rows)<>'array' OR jsonb_array_length(v_rows)<>v_expected
     OR (SELECT count(*) FROM jsonb_array_elements(v_rows) r(value) WHERE value->>'kind'='attack')<>1
     OR (SELECT count(*) FROM jsonb_array_elements(v_rows) r(value) WHERE value->>'kind'='damage')<>v_expected-1
     OR EXISTS (
       SELECT 1 FROM jsonb_array_elements(v_rows) r(value)
        WHERE value->>'room_id' IS DISTINCT FROM p_room_id::text
           OR value->>'member_id' IS DISTINCT FROM p_caster_member_id::text
           OR value->>'parent_receipt_id' IS DISTINCT FROM p_s02_receipt_id::text
           OR value->>'spell_id' IS DISTINCT FROM p_spell_id
           OR value->>'encounter_id' IS DISTINCT FROM p_encounter_id::text
           OR coalesce(value->>'encounter_revision','') !~ '^[0-9]+$'
           OR (value->>'encounter_revision')::bigint IS DISTINCT FROM p_expected_revision
           OR coalesce(value->>'sheet_revision','') !~ '^[0-9]+$'
           OR (value->>'sheet_revision')::bigint IS DISTINCT FROM p_expected_character_revision
           OR coalesce(value->>'turn_no','') !~ '^[0-9]+$'
           OR (value->>'turn_no')::integer IS DISTINCT FROM v_turn
           OR value->>'target_id' IS DISTINCT FROM v_target
           OR coalesce(value->>'target_state_revision','') !~ '^[0-9]+$'
           OR (value->>'target_state_revision')::bigint IS DISTINCT FROM v_target_revision
           OR NOT (
             (value->>'operation_id' IS NULL AND value->>'request_digest' IS NULL AND value->>'applied_at' IS NULL)
             OR
             (value->>'operation_id'=p_operation_id::text
               AND value->>'request_digest'=p_request_digest AND value->>'applied_at' IS NOT NULL)
           )
     ) THEN
    RETURN jsonb_build_object('status','conflict','error_code','SPELL_ROLL_RECEIPT_PROVENANCE_MISMATCH');
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(v_rows) r(value)
     WHERE value->>'kind'='attack'
       AND value->>'effect_id' IS NOT DISTINCT FROM v_roll->>'effect_id'
       AND value->>'scope'='attack_instance'
       AND value->>'attack_instance_id'=v_roll->>'effect_id'||':attack:1'
       AND (value->>'natural')::integer IS NOT DISTINCT FROM (v_roll->>'natural')::integer
       AND (value->>'total')::integer IS NOT DISTINCT FROM (v_roll->>'total')::integer
       AND value->'dice' IS NOT DISTINCT FROM coalesce(v_roll->'dice','[]'::jsonb)
  ) THEN
    RETURN jsonb_build_object('status','conflict','error_code','SPELL_ROLL_ATTACK_SNAPSHOT_MISMATCH');
  END IF;
  IF v_expected=2 AND NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(v_rows) r(value)
     WHERE value->>'kind'='damage'
       AND value->>'effect_id' IS NOT DISTINCT FROM v_roll->>'damage_effect_id'
       AND value->>'scope'='attack_instance'
       AND value->>'attack_instance_id'=v_roll->>'effect_id'||':attack:1'
       AND (value->>'total')::integer IS NOT DISTINCT FROM (v_roll->>'damage_total')::integer
       AND value->>'dice_expression' IS NOT DISTINCT FROM v_roll->>'damage_dice_formula'
       AND value->'dice' IS NOT DISTINCT FROM coalesce(v_roll->'damage_dice','[]'::jsonb)
       AND (value->>'critical')::boolean IS NOT DISTINCT FROM (v_roll->>'critical')::boolean
  ) THEN
    RETURN jsonb_build_object('status','conflict','error_code','SPELL_ROLL_DAMAGE_SNAPSHOT_MISMATCH');
  END IF;
  RETURN v_base;
END;
$fn$;

CREATE OR REPLACE FUNCTION public.gm_v5_cast_spell_owner_v3(
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_gm_user_id uuid,p_caster_member_id uuid,p_command_id uuid,p_operation_id uuid,p_request_id uuid,
  p_idempotency_key text,p_request_digest text,p_spell_id text,p_slot_level integer,
  p_components_validated boolean,p_attack_results jsonb,p_effects jsonb,p_s02_receipt_id uuid
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_parent gm_s02.receipts%ROWTYPE;
  v_roll jsonb;
  v_attack gm_s02.spell_roll_receipts%ROWTYPE;
  v_damage gm_s02.spell_roll_receipts%ROWTYPE;
  v_expected integer;
  v_count integer;
  v_result jsonb;
BEGIN
  IF p_s02_receipt_id IS NULL THEN
    RETURN public.gm_v5_cast_spell_owner_v2(
      p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
      p_expected_character_revision,p_expected_turn_revision,p_gm_user_id,
      p_caster_member_id,p_command_id,p_operation_id,p_request_id,p_idempotency_key,
      p_request_digest,p_spell_id,p_slot_level,p_components_validated,p_attack_results,
      p_effects,p_s02_receipt_id
    );
  END IF;

  SELECT * INTO v_parent FROM gm_s02.receipts
   WHERE id=p_s02_receipt_id AND room_id=p_room_id AND member_id=p_caster_member_id
   FOR UPDATE;
  IF NOT FOUND THEN
    RETURN public.gm_v5_cast_spell_owner_v2(
      p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
      p_expected_character_revision,p_expected_turn_revision,p_gm_user_id,
      p_caster_member_id,p_command_id,p_operation_id,p_request_id,p_idempotency_key,
      p_request_digest,p_spell_id,p_slot_level,p_components_validated,p_attack_results,
      p_effects,p_s02_receipt_id
    );
  END IF;

  v_roll:=v_parent.result;
  IF v_parent.spell_cast_applied_at IS NOT NULL
     AND v_parent.spell_cast_operation_id IS DISTINCT FROM p_operation_id THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_ATTACK_RECEIPT_ALREADY_CONSUMED');
  END IF;
  IF v_parent.spell_cast_applied_at IS NOT NULL
     AND v_parent.spell_cast_request_digest IS DISTINCT FROM p_request_digest THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_ATTACK_OPERATION_DIGEST_MISMATCH');
  END IF;

  -- Replay validates the immutable child receipts against the original parent
  -- receipt before returning the prior committed result. Live encounter/target
  -- revisions may have advanced after the first cast, so use parent snapshot values.
  IF v_parent.spell_cast_applied_at IS NOT NULL THEN
    v_expected:=CASE WHEN coalesce((v_roll->>'hit')::boolean,false) THEN 2 ELSE 1 END;
    SELECT count(*) INTO v_count FROM gm_s02.spell_roll_receipts
     WHERE parent_receipt_id=p_s02_receipt_id;
    IF v_count<>v_expected THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
        'error_code','S02_SPELL_ROLL_RECEIPT_SET_INVALID');
    END IF;

    SELECT * INTO v_attack FROM gm_s02.spell_roll_receipts
     WHERE parent_receipt_id=p_s02_receipt_id AND kind='attack' FOR UPDATE;
    IF NOT FOUND OR v_attack.room_id IS DISTINCT FROM p_room_id
       OR v_attack.member_id IS DISTINCT FROM p_caster_member_id
       OR v_attack.spell_id IS DISTINCT FROM p_spell_id
       OR v_attack.effect_id IS DISTINCT FROM v_roll->>'effect_id'
       OR v_attack.turn_no IS DISTINCT FROM v_parent.turn_no
       OR v_attack.encounter_id IS DISTINCT FROM (v_roll->>'encounter_id')::uuid
       OR v_attack.encounter_revision IS DISTINCT FROM (v_roll->>'encounter_revision')::bigint
       OR v_attack.sheet_revision IS DISTINCT FROM (v_roll->>'sheet_revision')::bigint
       OR v_attack.target_actor_id IS DISTINCT FROM v_roll->>'target_actor_id'
       OR v_attack.scope<>'attack_instance'
       OR v_attack.attack_instance_id IS DISTINCT FROM v_roll->>'effect_id'||':attack:1'
       OR v_attack.natural_roll IS DISTINCT FROM (v_roll->>'natural')::integer
       OR v_attack.total IS DISTINCT FROM (v_roll->>'total')::integer
       OR v_attack.dice IS DISTINCT FROM coalesce(v_roll->'dice','[]'::jsonb)
       OR v_attack.operation_id IS DISTINCT FROM p_operation_id
       OR v_attack.request_digest IS DISTINCT FROM p_request_digest
       OR v_attack.applied_at IS NULL THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
        'error_code','S02_SPELL_ATTACK_TYPED_PROVENANCE_INVALID');
    END IF;

    IF v_expected=2 THEN
      SELECT * INTO v_damage FROM gm_s02.spell_roll_receipts
       WHERE parent_receipt_id=p_s02_receipt_id AND kind='damage' FOR UPDATE;
      IF NOT FOUND OR v_damage.room_id IS DISTINCT FROM p_room_id
         OR v_damage.member_id IS DISTINCT FROM p_caster_member_id
         OR v_damage.spell_id IS DISTINCT FROM p_spell_id
         OR v_damage.effect_id IS DISTINCT FROM v_roll->>'damage_effect_id'
         OR v_damage.turn_no IS DISTINCT FROM v_parent.turn_no
         OR v_damage.encounter_id IS DISTINCT FROM (v_roll->>'encounter_id')::uuid
         OR v_damage.encounter_revision IS DISTINCT FROM (v_roll->>'encounter_revision')::bigint
         OR v_damage.sheet_revision IS DISTINCT FROM (v_roll->>'sheet_revision')::bigint
         OR v_damage.target_actor_id IS DISTINCT FROM v_attack.target_actor_id
         OR v_damage.target_state_revision IS DISTINCT FROM v_attack.target_state_revision
         OR v_damage.scope<>'attack_instance'
         OR v_damage.attack_instance_id IS DISTINCT FROM v_attack.attack_instance_id
         OR v_damage.total IS DISTINCT FROM (v_roll->>'damage_total')::integer
         OR v_damage.dice_expression IS DISTINCT FROM v_roll->>'damage_dice_formula'
         OR v_damage.dice IS DISTINCT FROM coalesce(v_roll->'damage_dice','[]'::jsonb)
         OR v_damage.critical IS DISTINCT FROM (v_roll->>'critical')::boolean
         OR v_damage.operation_id IS DISTINCT FROM p_operation_id
         OR v_damage.request_digest IS DISTINCT FROM p_request_digest
         OR v_damage.applied_at IS NULL THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
          'error_code','S02_SPELL_DAMAGE_TYPED_PROVENANCE_INVALID');
      END IF;
    END IF;

    RETURN public.gm_v5_cast_spell_owner_v2(
      p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
      p_expected_character_revision,p_expected_turn_revision,p_gm_user_id,
      p_caster_member_id,p_command_id,p_operation_id,p_request_id,p_idempotency_key,
      p_request_digest,p_spell_id,p_slot_level,p_components_validated,p_attack_results,
      p_effects,p_s02_receipt_id
    );
  END IF;

  v_expected:=CASE WHEN coalesce((v_roll->>'hit')::boolean,false) THEN 2 ELSE 1 END;
  SELECT count(*) INTO v_count FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_receipt_id;
  IF v_count<>v_expected THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_ROLL_RECEIPT_SET_INVALID');
  END IF;

  SELECT * INTO v_attack FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_receipt_id
     AND kind='attack' FOR UPDATE;
  IF NOT FOUND OR v_attack.room_id IS DISTINCT FROM p_room_id
     OR v_attack.member_id IS DISTINCT FROM p_caster_member_id
     OR v_attack.spell_id IS DISTINCT FROM p_spell_id
     OR v_attack.effect_id IS DISTINCT FROM v_roll->>'effect_id'
     OR v_attack.turn_no IS DISTINCT FROM v_parent.turn_no
     OR v_attack.encounter_id IS DISTINCT FROM p_encounter_id
     OR v_attack.encounter_revision IS DISTINCT FROM p_expected_revision
     OR v_attack.sheet_revision IS DISTINCT FROM p_expected_character_revision
     OR v_attack.target_actor_id IS DISTINCT FROM v_roll->>'target_actor_id'
     OR v_attack.scope<>'attack_instance'
     OR v_attack.attack_instance_id IS DISTINCT FROM v_roll->>'effect_id'||':attack:1'
     OR v_attack.natural_roll IS DISTINCT FROM (v_roll->>'natural')::integer
     OR v_attack.total IS DISTINCT FROM (v_roll->>'total')::integer
     OR v_attack.dice IS DISTINCT FROM coalesce(v_roll->'dice','[]'::jsonb)
     OR (v_attack.operation_id IS NULL AND
         (v_attack.request_digest IS NOT NULL OR v_attack.applied_at IS NOT NULL))
     OR (v_attack.operation_id IS NOT NULL AND
         (v_attack.operation_id IS DISTINCT FROM p_operation_id
          OR v_attack.request_digest IS DISTINCT FROM p_request_digest OR v_attack.applied_at IS NULL)) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_ATTACK_TYPED_PROVENANCE_INVALID');
  END IF;

  IF v_expected=2 THEN
    SELECT * INTO v_damage FROM gm_s02.spell_roll_receipts
     WHERE parent_receipt_id=p_s02_receipt_id
       AND kind='damage' FOR UPDATE;
    IF NOT FOUND OR v_damage.room_id IS DISTINCT FROM p_room_id
       OR v_damage.member_id IS DISTINCT FROM p_caster_member_id
       OR v_damage.spell_id IS DISTINCT FROM p_spell_id
       OR v_damage.effect_id IS DISTINCT FROM v_roll->>'damage_effect_id'
       OR v_damage.turn_no IS DISTINCT FROM v_parent.turn_no
       OR v_damage.encounter_id IS DISTINCT FROM p_encounter_id
       OR v_damage.encounter_revision IS DISTINCT FROM p_expected_revision
       OR v_damage.sheet_revision IS DISTINCT FROM p_expected_character_revision
       OR v_damage.target_actor_id IS DISTINCT FROM v_attack.target_actor_id
       OR v_damage.target_state_revision IS DISTINCT FROM v_attack.target_state_revision
       OR v_damage.scope<>'attack_instance'
       OR v_damage.attack_instance_id IS DISTINCT FROM v_attack.attack_instance_id
       OR v_damage.total IS DISTINCT FROM (v_roll->>'damage_total')::integer
       OR v_damage.dice_expression IS DISTINCT FROM v_roll->>'damage_dice_formula'
       OR v_damage.dice IS DISTINCT FROM coalesce(v_roll->'damage_dice','[]'::jsonb)
       OR v_damage.critical IS DISTINCT FROM (v_roll->>'critical')::boolean
       OR (v_damage.operation_id IS NULL AND
           (v_damage.request_digest IS NOT NULL OR v_damage.applied_at IS NOT NULL))
       OR (v_damage.operation_id IS NOT NULL AND
           (v_damage.operation_id IS DISTINCT FROM p_operation_id
            OR v_damage.request_digest IS DISTINCT FROM p_request_digest OR v_damage.applied_at IS NULL)) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
        'error_code','S02_SPELL_DAMAGE_TYPED_PROVENANCE_INVALID');
    END IF;
  END IF;

  v_result:=public.gm_v5_cast_spell_owner_v2(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
    p_expected_character_revision,p_expected_turn_revision,p_gm_user_id,
    p_caster_member_id,p_command_id,p_operation_id,p_request_id,p_idempotency_key,
    p_request_digest,p_spell_id,p_slot_level,p_components_validated,p_attack_results,
    p_effects,p_s02_receipt_id
  );
  RETURN v_result;
END;
$fn$;

ALTER FUNCTION public.gm_v5_get_spell_engine_context_v3(
  uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,uuid,uuid,text
) OWNER TO postgres;
ALTER FUNCTION public.gm_v5_cast_spell_owner_v3(
  uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb,uuid
) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_get_spell_engine_context_v3(
  uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,uuid,uuid,text
) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_owner_v3(
  uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb,uuid
) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_get_spell_engine_context_v3(
  uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,uuid,uuid,text
) TO service_role;
GRANT EXECUTE ON FUNCTION public.gm_v5_cast_spell_owner_v3(
  uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb,uuid
) TO service_role;

COMMIT;
