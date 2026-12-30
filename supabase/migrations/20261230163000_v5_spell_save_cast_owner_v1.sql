-- V5 save-based spell cast context and atomic Owner.
-- Supports one selected player target with a typed S-02 saving-throw receipt.
-- Area and multi-target saves remain closed pending per-actor S-02 receipts.
BEGIN;

CREATE OR REPLACE FUNCTION public.gm_v5_get_spell_save_cast_context_v2(
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_caster_member_id uuid,p_spell_id text,p_slot_level integer,p_target_member_id uuid,
  p_s02_receipt_id uuid,p_operation_id uuid,p_request_digest text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,gm_combat,gm_s02
DECLARE
  v_parent gm_s02.receipts%ROWTYPE;
  v_child gm_s02.spell_roll_receipts%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_caster gm_combat.combatant_states%ROWTYPE;
  v_caster_binding gm_s02.bindings%ROWTYPE;
  v_target_binding gm_s02.bindings%ROWTYPE;
  v_player public.dnd_players%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_spell gm_combat.spell_catalog_v1%ROWTYPE;
  v_effect jsonb;
  v_base jsonb;
  v_catalog_save_ability text;
  v_spellcasting jsonb;
  v_class text;
  v_subclass text;
  v_character_level integer;
  v_slot_total integer;
  v_slot_used integer;
BEGIN
  v_base:=public.gm_v5_get_spell_engine_context_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
    p_expected_character_revision,p_expected_turn_revision,p_caster_member_id,
    p_spell_id,p_slot_level,NULL,p_operation_id,p_request_digest
  );
  IF v_base->>'status'<>'ready' THEN RETURN v_base; END IF;
  IF p_target_member_id IS NULL OR p_s02_receipt_id IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','SPELL_SAVE_CONTEXT_INPUT_INVALID');
  END IF;

  SELECT * INTO v_parent FROM gm_s02.receipts
   WHERE id=p_s02_receipt_id AND room_id=p_room_id AND member_id=p_target_member_id
   FOR SHARE;
  IF NOT FOUND OR v_parent.consumed_at IS NULL OR v_parent.expires_at<=clock_timestamp()
     OR v_parent.result->>'roll_kind'<>'spell_saving_throw'
     OR v_parent.result->>'spell_id' IS DISTINCT FROM p_spell_id
     OR v_parent.result->>'encounter_id' IS DISTINCT FROM p_encounter_id::text
     OR (v_parent.result->>'encounter_revision')::bigint IS DISTINCT FROM p_expected_revision
     OR (v_parent.result->>'caster_member_id')::uuid IS DISTINCT FROM p_caster_member_id
     OR v_parent.result->>'ability' IS NULL
     OR v_parent.result->>'save_dc' !~ '^[0-9]+
    RETURN jsonb_build_object('status','rejected','error_code','SPELL_SAVE_PARENT_INVALID');
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND status='active';
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id;
  SELECT * INTO v_caster FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_caster_member_id::text;
  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_target_member_id::text;
  IF v_encounter.revision IS DISTINCT FROM p_expected_revision
     OR v_turn.revision IS DISTINCT FROM p_expected_turn_revision
     OR v_turn.actor_id IS DISTINCT FROM p_caster_member_id::text
     OR v_caster.actor_type<>'player' OR v_target.actor_type<>'player'
     OR v_target.state_revision IS DISTINCT FROM (v_parent.result->>'target_state_revision')::bigint
     OR v_caster.state_revision IS DISTINCT FROM (v_parent.result->>'caster_state_revision')::bigint THEN
    RETURN jsonb_build_object('status','conflict','error_code','SPELL_SAVE_CAST_SNAPSHOT_CHANGED');
  END IF;
  IF v_parent.result->>'ability' IS DISTINCT FROM
     (SELECT value->'save'->>'ability' FROM gm_combat.spell_catalog_v1 c,
       LATERAL jsonb_array_elements(c.effect_recipes) e(value)
      WHERE c.spell_id=p_spell_id AND value->>'effect_id'=v_parent.result->>'effect_id') THEN
    RETURN jsonb_build_object('status','conflict','error_code','SPELL_SAVE_CATALOG_BINDING_CHANGED');
  END IF;

  SELECT * INTO v_caster_binding FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_caster_member_id;
  SELECT * INTO v_player FROM public.dnd_players
   WHERE room_id=p_room_id AND id=p_caster_member_id AND role='player';
  IF v_caster_binding.revision IS DISTINCT FROM p_expected_character_revision
     OR v_caster_binding.approved_revision IS DISTINCT FROM v_caster_binding.revision
     OR v_player.character IS DISTINCT FROM v_caster_binding.approved_sheet THEN
    RETURN jsonb_build_object('status','conflict','error_code','SPELL_SAVE_CASTER_APPROVAL_CHANGED');
  END IF;

  SELECT * INTO v_child FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_receipt_id AND room_id=p_room_id
     AND member_id=p_target_member_id AND kind='saving_throw';
  IF NOT FOUND OR v_child.effect_id IS DISTINCT FROM v_parent.result->>'effect_id'
     OR v_child.spell_id IS DISTINCT FROM p_spell_id
     OR v_child.target_actor_id IS DISTINCT FROM p_target_member_id::text
     OR v_child.target_state_revision IS DISTINCT FROM v_target.state_revision
     OR v_child.caster_member_id IS DISTINCT FROM p_caster_member_id
     OR v_child.caster_sheet_revision IS DISTINCT FROM p_expected_character_revision
     OR v_child.caster_state_revision IS DISTINCT FROM v_caster.state_revision
     OR v_child.ability IS DISTINCT FROM v_parent.result->>'ability'
     OR v_child.save_dc IS DISTINCT FROM (v_parent.result->>'save_dc')::integer
     OR v_child.total IS DISTINCT FROM (v_parent.result->>'total')::integer
     OR v_child.success IS DISTINCT FROM (v_parent.result->>'success')::boolean THEN
    RETURN jsonb_build_object('status','conflict','error_code','SPELL_SAVE_TYPED_RECEIPT_MISMATCH');
  END IF;

  SELECT value INTO v_effect FROM gm_combat.spell_catalog_v1 c,
    LATERAL jsonb_array_elements(c.effect_recipes) e(value)
   WHERE c.spell_id=p_spell_id AND c.status='verified' AND c.ruleset='dnd5e-2014'
     AND value->>'effect_id'=v_child.effect_id AND value->>'kind'='damage'
     AND value->'save' IS NOT NULL AND value->'save'<>'null'::jsonb;
  IF v_effect IS NULL OR v_effect->'save'->>'ability' IS DISTINCT FROM v_child.ability
     OR coalesce(v_effect->'target'->'count'->>'minimum','')<>'1'
     OR coalesce(v_effect->'target'->'count'->>'maximum','')<>'1'
     OR (v_effect->'target'->'area' IS NOT NULL AND v_effect->'target'->'area'<>'null'::jsonb) THEN
    RETURN jsonb_build_object('status','rejected','error_code','SPELL_SAVE_CATALOG_EFFECT_UNSUPPORTED');
  END IF;

  RETURN v_base||jsonb_build_object(
    'target_state',jsonb_build_object('actor_id',v_target.actor_id,'actor_type',v_target.actor_type,
      'armor_class',v_target.armor_class,'state_revision',v_target.state_revision),
    'save_context',jsonb_build_object(
      'status','ready','spell_id',p_spell_id,'effect_id',v_child.effect_id,'target_id',v_target.actor_id,
      'target_state_revision',v_target.state_revision,'save_dc',v_child.save_dc,
      'roll_receipt',jsonb_build_object(
        'receipt_id',v_child.receipt_id,'parent_receipt_id',v_child.parent_receipt_id,
        'spell_id',v_child.spell_id,'effect_id',v_child.effect_id,'kind',v_child.kind,
        'scope',v_child.scope,'target_id',v_child.target_actor_id,
        'target_state_revision',v_child.target_state_revision,'ability',v_child.ability,
        'dc',v_child.save_dc,'natural',v_child.natural_roll,'total',v_child.total,
        'dice',v_child.dice,'success',v_child.success,'operation_id',v_child.operation_id,
        'request_digest',v_child.request_digest,'applied_at',v_child.applied_at
      )
    )
  );
END;
$fn$;
CREATE OR REPLACE FUNCTION public.gm_v5_cast_spell_save_owner_v1(
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_gm_user_id uuid,p_caster_member_id uuid,p_command_id uuid,p_operation_id uuid,p_request_id uuid,
  p_idempotency_key text,p_request_digest text,p_spell_id text,p_slot_level integer,
  p_components_validated boolean,p_target_member_id uuid,p_s02_save_receipt_id uuid,p_effects jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_parent gm_s02.receipts%ROWTYPE;
  v_child gm_s02.spell_roll_receipts%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_caster gm_combat.combatant_states%ROWTYPE;
  v_result jsonb;
  v_effect jsonb;
  v_amount integer;
  v_success boolean;
  v_outcome text;
BEGIN
  IF p_target_member_id IS NULL OR p_s02_save_receipt_id IS NULL
     OR jsonb_typeof(p_effects) IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_effects)<>1 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_SAVE_OWNER_INPUT_INVALID');
  END IF;

  SELECT * INTO v_parent FROM gm_s02.receipts
   WHERE id=p_s02_save_receipt_id AND room_id=p_room_id AND member_id=p_target_member_id
   FOR UPDATE;
  IF NOT FOUND OR v_parent.consumed_at IS NULL OR v_parent.expires_at<=clock_timestamp()
     OR v_parent.result->>'roll_kind'<>'spell_saving_throw'
     OR v_parent.result->>'spell_id' IS DISTINCT FROM p_spell_id
     OR v_parent.result->>'encounter_id' IS DISTINCT FROM p_encounter_id::text
     OR (v_parent.result->>'encounter_revision')::bigint IS DISTINCT FROM p_expected_revision
     OR (v_parent.result->>'caster_member_id')::uuid IS DISTINCT FROM p_caster_member_id THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_SAVE_PARENT_INVALID');
  END IF;

  SELECT * INTO v_child FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_save_receipt_id AND room_id=p_room_id
     AND member_id=p_target_member_id AND kind='saving_throw' FOR UPDATE;
  IF NOT FOUND OR v_child.spell_id IS DISTINCT FROM p_spell_id
     OR v_child.effect_id IS DISTINCT FROM v_parent.result->>'effect_id'
     OR v_child.target_actor_id IS DISTINCT FROM p_target_member_id::text
     OR v_child.caster_member_id IS DISTINCT FROM p_caster_member_id
     OR v_child.caster_sheet_revision IS DISTINCT FROM (v_parent.result->>'caster_sheet_revision')::bigint
     OR v_child.caster_state_revision IS DISTINCT FROM (v_parent.result->>'caster_state_revision')::bigint
     OR v_child.ability IS DISTINCT FROM v_parent.result->>'ability'
     OR v_child.save_dc IS DISTINCT FROM (v_parent.result->>'save_dc')::integer
     OR v_child.total IS DISTINCT FROM (v_parent.result->>'total')::integer
     OR v_child.success IS DISTINCT FROM (v_parent.result->>'success')::boolean
     OR (v_child.operation_id IS NULL AND
       (v_child.request_digest IS NOT NULL OR v_child.applied_at IS NOT NULL))
     OR (v_child.operation_id IS NOT NULL AND
       (v_child.operation_id IS DISTINCT FROM p_operation_id
        OR v_child.request_digest IS DISTINCT FROM p_request_digest OR v_child.applied_at IS NULL)) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_SAVE_TYPED_RECEIPT_INVALID');
  END IF;

  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_target_member_id::text FOR UPDATE;
  SELECT * INTO v_caster FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_caster_member_id::text FOR UPDATE;
  IF v_target.actor_id IS NULL OR v_target.actor_type<>'player'
     OR v_caster.actor_id IS NULL OR v_caster.actor_type<>'player'
     OR v_target.state_revision IS DISTINCT FROM v_child.target_state_revision
     OR v_caster.state_revision IS DISTINCT FROM v_child.caster_state_revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_SAVE_TARGET_OR_CASTER_SNAPSHOT_CHANGED');
  END IF;

  SELECT value INTO v_effect FROM gm_combat.spell_catalog_v1 c,
    LATERAL jsonb_array_elements(c.effect_recipes) e(value)
   WHERE c.spell_id=p_spell_id AND c.status='verified' AND c.ruleset='dnd5e-2014'
     AND value->>'effect_id'=v_child.effect_id AND value->>'kind'='damage'
     AND value->'save' IS NOT NULL AND value->'save'<>'null'::jsonb;
  IF v_effect IS NULL OR v_effect->'save'->>'ability' IS DISTINCT FROM v_child.ability
     OR v_effect->'trigger'->>'event_type'<>'spell_cast'
     OR v_effect->'target'->>'role'<>'selected_target'
     OR (v_effect->'target'->'area' IS NOT NULL AND v_effect->'target'->'area'<>'null'::jsonb) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_SAVE_CATALOG_EFFECT_MISMATCH');
  END IF;

  v_success:=v_child.success;
  v_outcome:=CASE WHEN v_success THEN v_effect->'save'->>'damage_on_success'
    ELSE v_effect->'save'->>'damage_on_failure' END;
  IF v_outcome NOT IN ('none','half','full') THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_SAVE_DAMAGE_OUTCOME_NOT_TYPED');
  END IF;

  IF v_effect->'damage'->>'type' IS NULL
     OR coalesce(v_effect->'save'->>'damage_on_success','') NOT IN ('none','half','full')
     OR coalesce(v_effect->'save'->>'damage_on_failure','') NOT IN ('none','half','full') THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_SAVE_TYPED_OUTCOME_REQUIRED');
  END IF;
  v_amount:=CASE WHEN coalesce(p_effects->0->>'amount','') ~ '^[0-9]{1,5}
  IF p_effects->0->>'effect_id' IS DISTINCT FROM v_child.effect_id
     OR p_effects->0->>'target_actor_id' IS DISTINCT FROM p_target_member_id::text
     OR p_effects->0->>'damage_type' IS DISTINCT FROM v_effect->'damage'->>'type'
     OR v_amount<0 OR v_amount>99999
     OR (v_outcome='none' AND v_amount<>0)
     OR (v_outcome='full' AND v_amount=0 AND coalesce((v_effect->'damage'->>'dice') IS NOT NULL,false)) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_SAVE_RESOLVER_EFFECT_MISMATCH');
  END IF;

  -- Keep the receipt lock held while the canonical cast writer checks spell access,
  -- slot availability, turn economy, and commits the event/HP mutation atomically.
  v_result:=public.gm_v5_cast_spell_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
    p_expected_character_revision,p_expected_turn_revision,p_gm_user_id,
    p_caster_member_id,p_command_id,p_operation_id,p_request_id,p_idempotency_key,
    p_request_digest,p_spell_id,p_slot_level,p_components_validated,'[]'::jsonb,p_effects
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN RETURN v_result; END IF;

  UPDATE gm_s02.spell_roll_receipts SET operation_id=p_operation_id,
    request_digest=p_request_digest,applied_at=clock_timestamp()
   WHERE receipt_id=v_child.receipt_id
     AND operation_id IS NULL AND request_digest IS NULL AND applied_at IS NULL;
  RETURN v_result||jsonb_build_object('save_receipt_id',v_child.receipt_id,
    'save_success',v_success,'save_damage_outcome',v_outcome);
END;
$fn$;

ALTER FUNCTION public.gm_v5_get_spell_save_cast_context_v2(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,uuid,uuid,text) OWNER TO postgres;
ALTER FUNCTION public.gm_v5_cast_spell_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,uuid,uuid,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_get_spell_save_cast_context_v2(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_get_spell_save_cast_context_v2(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,uuid,uuid,text) TO service_role;
GRANT EXECUTE ON FUNCTION public.gm_v5_cast_spell_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,uuid,uuid,jsonb) TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;

     OR v_parent.result->>'total' !~ '^[0-9]+
    RETURN jsonb_build_object('status','rejected','error_code','SPELL_SAVE_PARENT_INVALID');
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND status='active';
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id;
  SELECT * INTO v_caster FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_caster_member_id::text;
  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_target_member_id::text;
  IF v_encounter.revision IS DISTINCT FROM p_expected_revision
     OR v_turn.revision IS DISTINCT FROM p_expected_turn_revision
     OR v_turn.actor_id IS DISTINCT FROM p_caster_member_id::text
     OR v_caster.actor_type<>'player' OR v_target.actor_type<>'player'
     OR v_target.state_revision IS DISTINCT FROM (v_parent.result->>'target_state_revision')::bigint
     OR v_caster.state_revision IS DISTINCT FROM (v_parent.result->>'caster_state_revision')::bigint THEN
    RETURN jsonb_build_object('status','conflict','error_code','SPELL_SAVE_CAST_SNAPSHOT_CHANGED');
  END IF;
  IF v_parent.result->>'ability' IS DISTINCT FROM
     (SELECT value->'save'->>'ability' FROM gm_combat.spell_catalog_v1 c,
       LATERAL jsonb_array_elements(c.effect_recipes) e(value)
      WHERE c.spell_id=p_spell_id AND value->>'effect_id'=v_parent.result->>'effect_id') THEN
    RETURN jsonb_build_object('status','conflict','error_code','SPELL_SAVE_CATALOG_BINDING_CHANGED');
  END IF;

  SELECT * INTO v_caster_binding FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_caster_member_id;
  SELECT * INTO v_player FROM public.dnd_players
   WHERE room_id=p_room_id AND id=p_caster_member_id AND role='player';
  IF v_caster_binding.revision IS DISTINCT FROM p_expected_character_revision
     OR v_caster_binding.approved_revision IS DISTINCT FROM v_caster_binding.revision
     OR v_player.character IS DISTINCT FROM v_caster_binding.approved_sheet THEN
    RETURN jsonb_build_object('status','conflict','error_code','SPELL_SAVE_CASTER_APPROVAL_CHANGED');
  END IF;

  SELECT * INTO v_child FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_receipt_id AND room_id=p_room_id
     AND member_id=p_target_member_id AND kind='saving_throw';
  IF NOT FOUND OR v_child.effect_id IS DISTINCT FROM v_parent.result->>'effect_id'
     OR v_child.spell_id IS DISTINCT FROM p_spell_id
     OR v_child.target_actor_id IS DISTINCT FROM p_target_member_id::text
     OR v_child.target_state_revision IS DISTINCT FROM v_target.state_revision
     OR v_child.caster_member_id IS DISTINCT FROM p_caster_member_id
     OR v_child.caster_sheet_revision IS DISTINCT FROM p_expected_character_revision
     OR v_child.caster_state_revision IS DISTINCT FROM v_caster.state_revision
     OR v_child.ability IS DISTINCT FROM v_parent.result->>'ability'
     OR v_child.save_dc IS DISTINCT FROM (v_parent.result->>'save_dc')::integer
     OR v_child.total IS DISTINCT FROM (v_parent.result->>'total')::integer
     OR v_child.success IS DISTINCT FROM (v_parent.result->>'success')::boolean THEN
    RETURN jsonb_build_object('status','conflict','error_code','SPELL_SAVE_TYPED_RECEIPT_MISMATCH');
  END IF;

  SELECT value INTO v_effect FROM gm_combat.spell_catalog_v1 c,
    LATERAL jsonb_array_elements(c.effect_recipes) e(value)
   WHERE c.spell_id=p_spell_id AND c.status='verified' AND c.ruleset='dnd5e-2014'
     AND value->>'effect_id'=v_child.effect_id AND value->>'kind'='damage'
     AND value->'save' IS NOT NULL AND value->'save'<>'null'::jsonb;
  IF v_effect IS NULL OR v_effect->'save'->>'ability' IS DISTINCT FROM v_child.ability
     OR coalesce(v_effect->'target'->'count'->>'minimum','')<>'1'
     OR coalesce(v_effect->'target'->'count'->>'maximum','')<>'1'
     OR (v_effect->'target'->'area' IS NOT NULL AND v_effect->'target'->'area'<>'null'::jsonb) THEN
    RETURN jsonb_build_object('status','rejected','error_code','SPELL_SAVE_CATALOG_EFFECT_UNSUPPORTED');
  END IF;

  RETURN v_base||jsonb_build_object(
    'target_state',jsonb_build_object('actor_id',v_target.actor_id,'actor_type',v_target.actor_type,
      'armor_class',v_target.armor_class,'state_revision',v_target.state_revision),
    'save_context',jsonb_build_object(
      'status','ready','spell_id',p_spell_id,'effect_id',v_child.effect_id,'target_id',v_target.actor_id,
      'target_state_revision',v_target.state_revision,'save_dc',v_child.save_dc,
      'roll_receipt',jsonb_build_object(
        'receipt_id',v_child.receipt_id,'parent_receipt_id',v_child.parent_receipt_id,
        'spell_id',v_child.spell_id,'effect_id',v_child.effect_id,'kind',v_child.kind,
        'scope',v_child.scope,'target_id',v_child.target_actor_id,
        'target_state_revision',v_child.target_state_revision,'ability',v_child.ability,
        'dc',v_child.save_dc,'natural',v_child.natural_roll,'total',v_child.total,
        'dice',v_child.dice,'success',v_child.success,'operation_id',v_child.operation_id,
        'request_digest',v_child.request_digest,'applied_at',v_child.applied_at
      )
    )
  );
END;
$fn$;
CREATE OR REPLACE FUNCTION public.gm_v5_cast_spell_save_owner_v1(
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_gm_user_id uuid,p_caster_member_id uuid,p_command_id uuid,p_operation_id uuid,p_request_id uuid,
  p_idempotency_key text,p_request_digest text,p_spell_id text,p_slot_level integer,
  p_components_validated boolean,p_target_member_id uuid,p_s02_save_receipt_id uuid,p_effects jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_parent gm_s02.receipts%ROWTYPE;
  v_child gm_s02.spell_roll_receipts%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_caster gm_combat.combatant_states%ROWTYPE;
  v_result jsonb;
  v_effect jsonb;
  v_amount integer;
  v_success boolean;
  v_outcome text;
BEGIN
  IF p_target_member_id IS NULL OR p_s02_save_receipt_id IS NULL
     OR jsonb_typeof(p_effects) IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_effects)<>1 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_SAVE_OWNER_INPUT_INVALID');
  END IF;

  SELECT * INTO v_parent FROM gm_s02.receipts
   WHERE id=p_s02_save_receipt_id AND room_id=p_room_id AND member_id=p_target_member_id
   FOR UPDATE;
  IF NOT FOUND OR v_parent.consumed_at IS NULL OR v_parent.expires_at<=clock_timestamp()
     OR v_parent.result->>'roll_kind'<>'spell_saving_throw'
     OR v_parent.result->>'spell_id' IS DISTINCT FROM p_spell_id
     OR v_parent.result->>'encounter_id' IS DISTINCT FROM p_encounter_id::text
     OR (v_parent.result->>'encounter_revision')::bigint IS DISTINCT FROM p_expected_revision
     OR (v_parent.result->>'caster_member_id')::uuid IS DISTINCT FROM p_caster_member_id THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_SAVE_PARENT_INVALID');
  END IF;

  SELECT * INTO v_child FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_save_receipt_id AND room_id=p_room_id
     AND member_id=p_target_member_id AND kind='saving_throw' FOR UPDATE;
  IF NOT FOUND OR v_child.spell_id IS DISTINCT FROM p_spell_id
     OR v_child.effect_id IS DISTINCT FROM v_parent.result->>'effect_id'
     OR v_child.target_actor_id IS DISTINCT FROM p_target_member_id::text
     OR v_child.caster_member_id IS DISTINCT FROM p_caster_member_id
     OR v_child.caster_sheet_revision IS DISTINCT FROM (v_parent.result->>'caster_sheet_revision')::bigint
     OR v_child.caster_state_revision IS DISTINCT FROM (v_parent.result->>'caster_state_revision')::bigint
     OR v_child.ability IS DISTINCT FROM v_parent.result->>'ability'
     OR v_child.save_dc IS DISTINCT FROM (v_parent.result->>'save_dc')::integer
     OR v_child.total IS DISTINCT FROM (v_parent.result->>'total')::integer
     OR v_child.success IS DISTINCT FROM (v_parent.result->>'success')::boolean
     OR (v_child.operation_id IS NOT NULL AND
       (v_child.operation_id IS DISTINCT FROM p_operation_id
        OR v_child.request_digest IS DISTINCT FROM p_request_digest OR v_child.applied_at IS NULL)) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_SAVE_TYPED_RECEIPT_INVALID');
  END IF;

  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_target_member_id::text FOR UPDATE;
  SELECT * INTO v_caster FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_caster_member_id::text FOR UPDATE;
  IF v_target.actor_id IS NULL OR v_target.actor_type<>'player'
     OR v_caster.actor_id IS NULL OR v_caster.actor_type<>'player'
     OR v_target.state_revision IS DISTINCT FROM v_child.target_state_revision
     OR v_caster.state_revision IS DISTINCT FROM v_child.caster_state_revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_SAVE_TARGET_OR_CASTER_SNAPSHOT_CHANGED');
  END IF;

  SELECT value INTO v_effect FROM gm_combat.spell_catalog_v1 c,
    LATERAL jsonb_array_elements(c.effect_recipes) e(value)
   WHERE c.spell_id=p_spell_id AND c.status='verified' AND c.ruleset='dnd5e-2014'
     AND value->>'effect_id'=v_child.effect_id AND value->>'kind'='damage'
     AND value->'save' IS NOT NULL AND value->'save'<>'null'::jsonb;
  IF v_effect IS NULL OR v_effect->'save'->>'ability' IS DISTINCT FROM v_child.ability
     OR v_effect->'trigger'->>'event_type'<>'spell_cast'
     OR v_effect->'target'->>'role'<>'selected_target'
     OR (v_effect->'target'->'area' IS NOT NULL AND v_effect->'target'->'area'<>'null'::jsonb) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_SAVE_CATALOG_EFFECT_MISMATCH');
  END IF;

  v_success:=v_child.success;
  v_outcome:=CASE WHEN v_success THEN v_effect->'save'->>'damage_on_success'
    ELSE v_effect->'save'->>'damage_on_failure' END;
  IF v_outcome NOT IN ('none','half','full') THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_SAVE_DAMAGE_OUTCOME_NOT_TYPED');
  END IF;

  v_amount:=CASE WHEN coalesce(p_effects->0->>'amount','') ~ '^[0-9]{1,5}$'
    THEN (p_effects->0->>'amount')::integer ELSE -1 END;
  IF p_effects->0->>'effect_id' IS DISTINCT FROM v_child.effect_id
     OR p_effects->0->>'target_actor_id' IS DISTINCT FROM p_target_member_id::text
     OR p_effects->0->>'damage_type' IS DISTINCT FROM v_effect->'damage'->>'type'
     OR v_amount<0 OR v_amount>99999
     OR (v_outcome='none' AND v_amount<>0)
     OR (v_outcome='full' AND v_amount=0 AND coalesce((v_effect->'damage'->>'dice') IS NOT NULL,false)) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_SAVE_RESOLVER_EFFECT_MISMATCH');
  END IF;

  v_result:=public.gm_v5_cast_spell_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
    p_expected_character_revision,p_expected_turn_revision,p_gm_user_id,
    p_caster_member_id,p_command_id,p_operation_id,p_request_id,p_idempotency_key,
    p_request_digest,p_spell_id,p_slot_level,p_components_validated,'[]'::jsonb,p_effects
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN RETURN v_result; END IF;

  UPDATE gm_s02.spell_roll_receipts SET operation_id=p_operation_id,
    request_digest=p_request_digest,applied_at=clock_timestamp()
   WHERE receipt_id=v_child.receipt_id
     AND operation_id IS NULL AND request_digest IS NULL AND applied_at IS NULL;
  RETURN v_result||jsonb_build_object('save_receipt_id',v_child.receipt_id,
    'save_success',v_success,'save_damage_outcome',v_outcome);
END;
$fn$;

ALTER FUNCTION public.gm_v5_get_spell_save_cast_context_v2(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,uuid,uuid,text) OWNER TO postgres;
ALTER FUNCTION public.gm_v5_cast_spell_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,uuid,uuid,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_get_spell_save_cast_context_v2(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_get_spell_save_cast_context_v2(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,uuid,uuid,text) TO service_role;
GRANT EXECUTE ON FUNCTION public.gm_v5_cast_spell_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,uuid,uuid,jsonb) TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;

     OR v_parent.result->>'success' NOT IN ('true','false') THEN
    RETURN jsonb_build_object('status','rejected','error_code','SPELL_SAVE_PARENT_INVALID');
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND status='active';
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id;
  SELECT * INTO v_caster FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_caster_member_id::text;
  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_target_member_id::text;
  IF v_encounter.revision IS DISTINCT FROM p_expected_revision
     OR v_turn.revision IS DISTINCT FROM p_expected_turn_revision
     OR v_turn.actor_id IS DISTINCT FROM p_caster_member_id::text
     OR v_caster.actor_type<>'player' OR v_target.actor_type<>'player'
     OR v_target.state_revision IS DISTINCT FROM (v_parent.result->>'target_state_revision')::bigint
     OR v_caster.state_revision IS DISTINCT FROM (v_parent.result->>'caster_state_revision')::bigint THEN
    RETURN jsonb_build_object('status','conflict','error_code','SPELL_SAVE_CAST_SNAPSHOT_CHANGED');
  END IF;
  IF v_parent.result->>'ability' IS DISTINCT FROM
     (SELECT value->'save'->>'ability' FROM gm_combat.spell_catalog_v1 c,
       LATERAL jsonb_array_elements(c.effect_recipes) e(value)
      WHERE c.spell_id=p_spell_id AND value->>'effect_id'=v_parent.result->>'effect_id') THEN
    RETURN jsonb_build_object('status','conflict','error_code','SPELL_SAVE_CATALOG_BINDING_CHANGED');
  END IF;

  SELECT * INTO v_caster_binding FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_caster_member_id;
  SELECT * INTO v_player FROM public.dnd_players
   WHERE room_id=p_room_id AND id=p_caster_member_id AND role='player';
  IF v_caster_binding.revision IS DISTINCT FROM p_expected_character_revision
     OR v_caster_binding.approved_revision IS DISTINCT FROM v_caster_binding.revision
     OR v_player.character IS DISTINCT FROM v_caster_binding.approved_sheet THEN
    RETURN jsonb_build_object('status','conflict','error_code','SPELL_SAVE_CASTER_APPROVAL_CHANGED');
  END IF;

  SELECT * INTO v_child FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_receipt_id AND room_id=p_room_id
     AND member_id=p_target_member_id AND kind='saving_throw';
  IF NOT FOUND OR v_child.effect_id IS DISTINCT FROM v_parent.result->>'effect_id'
     OR v_child.spell_id IS DISTINCT FROM p_spell_id
     OR v_child.target_actor_id IS DISTINCT FROM p_target_member_id::text
     OR v_child.target_state_revision IS DISTINCT FROM v_target.state_revision
     OR v_child.caster_member_id IS DISTINCT FROM p_caster_member_id
     OR v_child.caster_sheet_revision IS DISTINCT FROM p_expected_character_revision
     OR v_child.caster_state_revision IS DISTINCT FROM v_caster.state_revision
     OR v_child.ability IS DISTINCT FROM v_parent.result->>'ability'
     OR v_child.save_dc IS DISTINCT FROM (v_parent.result->>'save_dc')::integer
     OR v_child.total IS DISTINCT FROM (v_parent.result->>'total')::integer
     OR v_child.success IS DISTINCT FROM (v_parent.result->>'success')::boolean THEN
    RETURN jsonb_build_object('status','conflict','error_code','SPELL_SAVE_TYPED_RECEIPT_MISMATCH');
  END IF;

  SELECT value INTO v_effect FROM gm_combat.spell_catalog_v1 c,
    LATERAL jsonb_array_elements(c.effect_recipes) e(value)
   WHERE c.spell_id=p_spell_id AND c.status='verified' AND c.ruleset='dnd5e-2014'
     AND value->>'effect_id'=v_child.effect_id AND value->>'kind'='damage'
     AND value->'save' IS NOT NULL AND value->'save'<>'null'::jsonb;
  IF v_effect IS NULL OR v_effect->'save'->>'ability' IS DISTINCT FROM v_child.ability
     OR coalesce(v_effect->'target'->'count'->>'minimum','')<>'1'
     OR coalesce(v_effect->'target'->'count'->>'maximum','')<>'1'
     OR (v_effect->'target'->'area' IS NOT NULL AND v_effect->'target'->'area'<>'null'::jsonb) THEN
    RETURN jsonb_build_object('status','rejected','error_code','SPELL_SAVE_CATALOG_EFFECT_UNSUPPORTED');
  END IF;

  RETURN v_base||jsonb_build_object(
    'target_state',jsonb_build_object('actor_id',v_target.actor_id,'actor_type',v_target.actor_type,
      'armor_class',v_target.armor_class,'state_revision',v_target.state_revision),
    'save_context',jsonb_build_object(
      'status','ready','spell_id',p_spell_id,'effect_id',v_child.effect_id,'target_id',v_target.actor_id,
      'target_state_revision',v_target.state_revision,'save_dc',v_child.save_dc,
      'roll_receipt',jsonb_build_object(
        'receipt_id',v_child.receipt_id,'parent_receipt_id',v_child.parent_receipt_id,
        'spell_id',v_child.spell_id,'effect_id',v_child.effect_id,'kind',v_child.kind,
        'scope',v_child.scope,'target_id',v_child.target_actor_id,
        'target_state_revision',v_child.target_state_revision,'ability',v_child.ability,
        'dc',v_child.save_dc,'natural',v_child.natural_roll,'total',v_child.total,
        'dice',v_child.dice,'success',v_child.success,'operation_id',v_child.operation_id,
        'request_digest',v_child.request_digest,'applied_at',v_child.applied_at
      )
    )
  );
END;
$fn$;
CREATE OR REPLACE FUNCTION public.gm_v5_cast_spell_save_owner_v1(
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_gm_user_id uuid,p_caster_member_id uuid,p_command_id uuid,p_operation_id uuid,p_request_id uuid,
  p_idempotency_key text,p_request_digest text,p_spell_id text,p_slot_level integer,
  p_components_validated boolean,p_target_member_id uuid,p_s02_save_receipt_id uuid,p_effects jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_parent gm_s02.receipts%ROWTYPE;
  v_child gm_s02.spell_roll_receipts%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_caster gm_combat.combatant_states%ROWTYPE;
  v_result jsonb;
  v_effect jsonb;
  v_amount integer;
  v_success boolean;
  v_outcome text;
BEGIN
  IF p_target_member_id IS NULL OR p_s02_save_receipt_id IS NULL
     OR jsonb_typeof(p_effects) IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_effects)<>1 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_SAVE_OWNER_INPUT_INVALID');
  END IF;

  SELECT * INTO v_parent FROM gm_s02.receipts
   WHERE id=p_s02_save_receipt_id AND room_id=p_room_id AND member_id=p_target_member_id
   FOR UPDATE;
  IF NOT FOUND OR v_parent.consumed_at IS NULL OR v_parent.expires_at<=clock_timestamp()
     OR v_parent.result->>'roll_kind'<>'spell_saving_throw'
     OR v_parent.result->>'spell_id' IS DISTINCT FROM p_spell_id
     OR v_parent.result->>'encounter_id' IS DISTINCT FROM p_encounter_id::text
     OR (v_parent.result->>'encounter_revision')::bigint IS DISTINCT FROM p_expected_revision
     OR (v_parent.result->>'caster_member_id')::uuid IS DISTINCT FROM p_caster_member_id THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_SAVE_PARENT_INVALID');
  END IF;

  SELECT * INTO v_child FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_save_receipt_id AND room_id=p_room_id
     AND member_id=p_target_member_id AND kind='saving_throw' FOR UPDATE;
  IF NOT FOUND OR v_child.spell_id IS DISTINCT FROM p_spell_id
     OR v_child.effect_id IS DISTINCT FROM v_parent.result->>'effect_id'
     OR v_child.target_actor_id IS DISTINCT FROM p_target_member_id::text
     OR v_child.caster_member_id IS DISTINCT FROM p_caster_member_id
     OR v_child.caster_sheet_revision IS DISTINCT FROM (v_parent.result->>'caster_sheet_revision')::bigint
     OR v_child.caster_state_revision IS DISTINCT FROM (v_parent.result->>'caster_state_revision')::bigint
     OR v_child.ability IS DISTINCT FROM v_parent.result->>'ability'
     OR v_child.save_dc IS DISTINCT FROM (v_parent.result->>'save_dc')::integer
     OR v_child.total IS DISTINCT FROM (v_parent.result->>'total')::integer
     OR v_child.success IS DISTINCT FROM (v_parent.result->>'success')::boolean
     OR (v_child.operation_id IS NOT NULL AND
       (v_child.operation_id IS DISTINCT FROM p_operation_id
        OR v_child.request_digest IS DISTINCT FROM p_request_digest OR v_child.applied_at IS NULL)) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_SAVE_TYPED_RECEIPT_INVALID');
  END IF;

  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_target_member_id::text FOR UPDATE;
  SELECT * INTO v_caster FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_caster_member_id::text FOR UPDATE;
  IF v_target.actor_id IS NULL OR v_target.actor_type<>'player'
     OR v_caster.actor_id IS NULL OR v_caster.actor_type<>'player'
     OR v_target.state_revision IS DISTINCT FROM v_child.target_state_revision
     OR v_caster.state_revision IS DISTINCT FROM v_child.caster_state_revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_SAVE_TARGET_OR_CASTER_SNAPSHOT_CHANGED');
  END IF;

  SELECT value INTO v_effect FROM gm_combat.spell_catalog_v1 c,
    LATERAL jsonb_array_elements(c.effect_recipes) e(value)
   WHERE c.spell_id=p_spell_id AND c.status='verified' AND c.ruleset='dnd5e-2014'
     AND value->>'effect_id'=v_child.effect_id AND value->>'kind'='damage'
     AND value->'save' IS NOT NULL AND value->'save'<>'null'::jsonb;
  IF v_effect IS NULL OR v_effect->'save'->>'ability' IS DISTINCT FROM v_child.ability
     OR v_effect->'trigger'->>'event_type'<>'spell_cast'
     OR v_effect->'target'->>'role'<>'selected_target'
     OR (v_effect->'target'->'area' IS NOT NULL AND v_effect->'target'->'area'<>'null'::jsonb) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_SAVE_CATALOG_EFFECT_MISMATCH');
  END IF;

  v_success:=v_child.success;
  v_outcome:=CASE WHEN v_success THEN v_effect->'save'->>'damage_on_success'
    ELSE v_effect->'save'->>'damage_on_failure' END;
  IF v_outcome NOT IN ('none','half','full') THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_SAVE_DAMAGE_OUTCOME_NOT_TYPED');
  END IF;

  v_amount:=CASE WHEN coalesce(p_effects->0->>'amount','') ~ '^[0-9]{1,5}$'
    THEN (p_effects->0->>'amount')::integer ELSE -1 END;
  IF p_effects->0->>'effect_id' IS DISTINCT FROM v_child.effect_id
     OR p_effects->0->>'target_actor_id' IS DISTINCT FROM p_target_member_id::text
     OR p_effects->0->>'damage_type' IS DISTINCT FROM v_effect->'damage'->>'type'
     OR v_amount<0 OR v_amount>99999
     OR (v_outcome='none' AND v_amount<>0)
     OR (v_outcome='full' AND v_amount=0 AND coalesce((v_effect->'damage'->>'dice') IS NOT NULL,false)) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_SAVE_RESOLVER_EFFECT_MISMATCH');
  END IF;

  v_result:=public.gm_v5_cast_spell_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
    p_expected_character_revision,p_expected_turn_revision,p_gm_user_id,
    p_caster_member_id,p_command_id,p_operation_id,p_request_id,p_idempotency_key,
    p_request_digest,p_spell_id,p_slot_level,p_components_validated,'[]'::jsonb,p_effects
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN RETURN v_result; END IF;

  UPDATE gm_s02.spell_roll_receipts SET operation_id=p_operation_id,
    request_digest=p_request_digest,applied_at=clock_timestamp()
   WHERE receipt_id=v_child.receipt_id
     AND operation_id IS NULL AND request_digest IS NULL AND applied_at IS NULL;
  RETURN v_result||jsonb_build_object('save_receipt_id',v_child.receipt_id,
    'save_success',v_success,'save_damage_outcome',v_outcome);
END;
$fn$;

ALTER FUNCTION public.gm_v5_get_spell_save_cast_context_v2(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,uuid,uuid,text) OWNER TO postgres;
ALTER FUNCTION public.gm_v5_cast_spell_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,uuid,uuid,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_get_spell_save_cast_context_v2(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_get_spell_save_cast_context_v2(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,uuid,uuid,text) TO service_role;
GRANT EXECUTE ON FUNCTION public.gm_v5_cast_spell_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,uuid,uuid,jsonb) TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;

    THEN (p_effects->0->>'amount')::integer ELSE -1 END;
  IF p_effects->0->>'effect_id' IS DISTINCT FROM v_child.effect_id
     OR p_effects->0->>'target_actor_id' IS DISTINCT FROM p_target_member_id::text
     OR p_effects->0->>'damage_type' IS DISTINCT FROM v_effect->'damage'->>'type'
     OR v_amount<0 OR v_amount>99999
     OR (v_outcome='none' AND v_amount<>0)
     OR (v_outcome='full' AND v_amount=0 AND coalesce((v_effect->'damage'->>'dice') IS NOT NULL,false)) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_SAVE_RESOLVER_EFFECT_MISMATCH');
  END IF;

  v_result:=public.gm_v5_cast_spell_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
    p_expected_character_revision,p_expected_turn_revision,p_gm_user_id,
    p_caster_member_id,p_command_id,p_operation_id,p_request_id,p_idempotency_key,
    p_request_digest,p_spell_id,p_slot_level,p_components_validated,'[]'::jsonb,p_effects
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN RETURN v_result; END IF;

  UPDATE gm_s02.spell_roll_receipts SET operation_id=p_operation_id,
    request_digest=p_request_digest,applied_at=clock_timestamp()
   WHERE receipt_id=v_child.receipt_id
     AND operation_id IS NULL AND request_digest IS NULL AND applied_at IS NULL;
  RETURN v_result||jsonb_build_object('save_receipt_id',v_child.receipt_id,
    'save_success',v_success,'save_damage_outcome',v_outcome);
END;
$fn$;

ALTER FUNCTION public.gm_v5_get_spell_save_cast_context_v2(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,uuid,uuid,text) OWNER TO postgres;
ALTER FUNCTION public.gm_v5_cast_spell_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,uuid,uuid,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_get_spell_save_cast_context_v2(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_get_spell_save_cast_context_v2(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,uuid,uuid,text) TO service_role;
GRANT EXECUTE ON FUNCTION public.gm_v5_cast_spell_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,uuid,uuid,jsonb) TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;

     OR v_parent.result->>'total' !~ '^[0-9]+
    RETURN jsonb_build_object('status','rejected','error_code','SPELL_SAVE_PARENT_INVALID');
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND status='active';
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id;
  SELECT * INTO v_caster FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_caster_member_id::text;
  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_target_member_id::text;
  IF v_encounter.revision IS DISTINCT FROM p_expected_revision
     OR v_turn.revision IS DISTINCT FROM p_expected_turn_revision
     OR v_turn.actor_id IS DISTINCT FROM p_caster_member_id::text
     OR v_caster.actor_type<>'player' OR v_target.actor_type<>'player'
     OR v_target.state_revision IS DISTINCT FROM (v_parent.result->>'target_state_revision')::bigint
     OR v_caster.state_revision IS DISTINCT FROM (v_parent.result->>'caster_state_revision')::bigint THEN
    RETURN jsonb_build_object('status','conflict','error_code','SPELL_SAVE_CAST_SNAPSHOT_CHANGED');
  END IF;
  IF v_parent.result->>'ability' IS DISTINCT FROM
     (SELECT value->'save'->>'ability' FROM gm_combat.spell_catalog_v1 c,
       LATERAL jsonb_array_elements(c.effect_recipes) e(value)
      WHERE c.spell_id=p_spell_id AND value->>'effect_id'=v_parent.result->>'effect_id') THEN
    RETURN jsonb_build_object('status','conflict','error_code','SPELL_SAVE_CATALOG_BINDING_CHANGED');
  END IF;

  SELECT * INTO v_caster_binding FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_caster_member_id;
  SELECT * INTO v_player FROM public.dnd_players
   WHERE room_id=p_room_id AND id=p_caster_member_id AND role='player';
  IF v_caster_binding.revision IS DISTINCT FROM p_expected_character_revision
     OR v_caster_binding.approved_revision IS DISTINCT FROM v_caster_binding.revision
     OR v_player.character IS DISTINCT FROM v_caster_binding.approved_sheet THEN
    RETURN jsonb_build_object('status','conflict','error_code','SPELL_SAVE_CASTER_APPROVAL_CHANGED');
  END IF;

  SELECT * INTO v_child FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_receipt_id AND room_id=p_room_id
     AND member_id=p_target_member_id AND kind='saving_throw';
  IF NOT FOUND OR v_child.effect_id IS DISTINCT FROM v_parent.result->>'effect_id'
     OR v_child.spell_id IS DISTINCT FROM p_spell_id
     OR v_child.target_actor_id IS DISTINCT FROM p_target_member_id::text
     OR v_child.target_state_revision IS DISTINCT FROM v_target.state_revision
     OR v_child.caster_member_id IS DISTINCT FROM p_caster_member_id
     OR v_child.caster_sheet_revision IS DISTINCT FROM p_expected_character_revision
     OR v_child.caster_state_revision IS DISTINCT FROM v_caster.state_revision
     OR v_child.ability IS DISTINCT FROM v_parent.result->>'ability'
     OR v_child.save_dc IS DISTINCT FROM (v_parent.result->>'save_dc')::integer
     OR v_child.total IS DISTINCT FROM (v_parent.result->>'total')::integer
     OR v_child.success IS DISTINCT FROM (v_parent.result->>'success')::boolean THEN
    RETURN jsonb_build_object('status','conflict','error_code','SPELL_SAVE_TYPED_RECEIPT_MISMATCH');
  END IF;

  SELECT value INTO v_effect FROM gm_combat.spell_catalog_v1 c,
    LATERAL jsonb_array_elements(c.effect_recipes) e(value)
   WHERE c.spell_id=p_spell_id AND c.status='verified' AND c.ruleset='dnd5e-2014'
     AND value->>'effect_id'=v_child.effect_id AND value->>'kind'='damage'
     AND value->'save' IS NOT NULL AND value->'save'<>'null'::jsonb;
  IF v_effect IS NULL OR v_effect->'save'->>'ability' IS DISTINCT FROM v_child.ability
     OR coalesce(v_effect->'target'->'count'->>'minimum','')<>'1'
     OR coalesce(v_effect->'target'->'count'->>'maximum','')<>'1'
     OR (v_effect->'target'->'area' IS NOT NULL AND v_effect->'target'->'area'<>'null'::jsonb) THEN
    RETURN jsonb_build_object('status','rejected','error_code','SPELL_SAVE_CATALOG_EFFECT_UNSUPPORTED');
  END IF;

  RETURN v_base||jsonb_build_object(
    'target_state',jsonb_build_object('actor_id',v_target.actor_id,'actor_type',v_target.actor_type,
      'armor_class',v_target.armor_class,'state_revision',v_target.state_revision),
    'save_context',jsonb_build_object(
      'status','ready','spell_id',p_spell_id,'effect_id',v_child.effect_id,'target_id',v_target.actor_id,
      'target_state_revision',v_target.state_revision,'save_dc',v_child.save_dc,
      'roll_receipt',jsonb_build_object(
        'receipt_id',v_child.receipt_id,'parent_receipt_id',v_child.parent_receipt_id,
        'spell_id',v_child.spell_id,'effect_id',v_child.effect_id,'kind',v_child.kind,
        'scope',v_child.scope,'target_id',v_child.target_actor_id,
        'target_state_revision',v_child.target_state_revision,'ability',v_child.ability,
        'dc',v_child.save_dc,'natural',v_child.natural_roll,'total',v_child.total,
        'dice',v_child.dice,'success',v_child.success,'operation_id',v_child.operation_id,
        'request_digest',v_child.request_digest,'applied_at',v_child.applied_at
      )
    )
  );
END;
$fn$;
CREATE OR REPLACE FUNCTION public.gm_v5_cast_spell_save_owner_v1(
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_gm_user_id uuid,p_caster_member_id uuid,p_command_id uuid,p_operation_id uuid,p_request_id uuid,
  p_idempotency_key text,p_request_digest text,p_spell_id text,p_slot_level integer,
  p_components_validated boolean,p_target_member_id uuid,p_s02_save_receipt_id uuid,p_effects jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_parent gm_s02.receipts%ROWTYPE;
  v_child gm_s02.spell_roll_receipts%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_caster gm_combat.combatant_states%ROWTYPE;
  v_result jsonb;
  v_effect jsonb;
  v_amount integer;
  v_success boolean;
  v_outcome text;
BEGIN
  IF p_target_member_id IS NULL OR p_s02_save_receipt_id IS NULL
     OR jsonb_typeof(p_effects) IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_effects)<>1 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_SAVE_OWNER_INPUT_INVALID');
  END IF;

  SELECT * INTO v_parent FROM gm_s02.receipts
   WHERE id=p_s02_save_receipt_id AND room_id=p_room_id AND member_id=p_target_member_id
   FOR UPDATE;
  IF NOT FOUND OR v_parent.consumed_at IS NULL OR v_parent.expires_at<=clock_timestamp()
     OR v_parent.result->>'roll_kind'<>'spell_saving_throw'
     OR v_parent.result->>'spell_id' IS DISTINCT FROM p_spell_id
     OR v_parent.result->>'encounter_id' IS DISTINCT FROM p_encounter_id::text
     OR (v_parent.result->>'encounter_revision')::bigint IS DISTINCT FROM p_expected_revision
     OR (v_parent.result->>'caster_member_id')::uuid IS DISTINCT FROM p_caster_member_id THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_SAVE_PARENT_INVALID');
  END IF;

  SELECT * INTO v_child FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_save_receipt_id AND room_id=p_room_id
     AND member_id=p_target_member_id AND kind='saving_throw' FOR UPDATE;
  IF NOT FOUND OR v_child.spell_id IS DISTINCT FROM p_spell_id
     OR v_child.effect_id IS DISTINCT FROM v_parent.result->>'effect_id'
     OR v_child.target_actor_id IS DISTINCT FROM p_target_member_id::text
     OR v_child.caster_member_id IS DISTINCT FROM p_caster_member_id
     OR v_child.caster_sheet_revision IS DISTINCT FROM (v_parent.result->>'caster_sheet_revision')::bigint
     OR v_child.caster_state_revision IS DISTINCT FROM (v_parent.result->>'caster_state_revision')::bigint
     OR v_child.ability IS DISTINCT FROM v_parent.result->>'ability'
     OR v_child.save_dc IS DISTINCT FROM (v_parent.result->>'save_dc')::integer
     OR v_child.total IS DISTINCT FROM (v_parent.result->>'total')::integer
     OR v_child.success IS DISTINCT FROM (v_parent.result->>'success')::boolean
     OR (v_child.operation_id IS NOT NULL AND
       (v_child.operation_id IS DISTINCT FROM p_operation_id
        OR v_child.request_digest IS DISTINCT FROM p_request_digest OR v_child.applied_at IS NULL)) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_SAVE_TYPED_RECEIPT_INVALID');
  END IF;

  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_target_member_id::text FOR UPDATE;
  SELECT * INTO v_caster FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_caster_member_id::text FOR UPDATE;
  IF v_target.actor_id IS NULL OR v_target.actor_type<>'player'
     OR v_caster.actor_id IS NULL OR v_caster.actor_type<>'player'
     OR v_target.state_revision IS DISTINCT FROM v_child.target_state_revision
     OR v_caster.state_revision IS DISTINCT FROM v_child.caster_state_revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_SAVE_TARGET_OR_CASTER_SNAPSHOT_CHANGED');
  END IF;

  SELECT value INTO v_effect FROM gm_combat.spell_catalog_v1 c,
    LATERAL jsonb_array_elements(c.effect_recipes) e(value)
   WHERE c.spell_id=p_spell_id AND c.status='verified' AND c.ruleset='dnd5e-2014'
     AND value->>'effect_id'=v_child.effect_id AND value->>'kind'='damage'
     AND value->'save' IS NOT NULL AND value->'save'<>'null'::jsonb;
  IF v_effect IS NULL OR v_effect->'save'->>'ability' IS DISTINCT FROM v_child.ability
     OR v_effect->'trigger'->>'event_type'<>'spell_cast'
     OR v_effect->'target'->>'role'<>'selected_target'
     OR (v_effect->'target'->'area' IS NOT NULL AND v_effect->'target'->'area'<>'null'::jsonb) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_SAVE_CATALOG_EFFECT_MISMATCH');
  END IF;

  v_success:=v_child.success;
  v_outcome:=CASE WHEN v_success THEN v_effect->'save'->>'damage_on_success'
    ELSE v_effect->'save'->>'damage_on_failure' END;
  IF v_outcome NOT IN ('none','half','full') THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_SAVE_DAMAGE_OUTCOME_NOT_TYPED');
  END IF;

  v_amount:=CASE WHEN coalesce(p_effects->0->>'amount','') ~ '^[0-9]{1,5}$'
    THEN (p_effects->0->>'amount')::integer ELSE -1 END;
  IF p_effects->0->>'effect_id' IS DISTINCT FROM v_child.effect_id
     OR p_effects->0->>'target_actor_id' IS DISTINCT FROM p_target_member_id::text
     OR p_effects->0->>'damage_type' IS DISTINCT FROM v_effect->'damage'->>'type'
     OR v_amount<0 OR v_amount>99999
     OR (v_outcome='none' AND v_amount<>0)
     OR (v_outcome='full' AND v_amount=0 AND coalesce((v_effect->'damage'->>'dice') IS NOT NULL,false)) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_SAVE_RESOLVER_EFFECT_MISMATCH');
  END IF;

  v_result:=public.gm_v5_cast_spell_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
    p_expected_character_revision,p_expected_turn_revision,p_gm_user_id,
    p_caster_member_id,p_command_id,p_operation_id,p_request_id,p_idempotency_key,
    p_request_digest,p_spell_id,p_slot_level,p_components_validated,'[]'::jsonb,p_effects
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN RETURN v_result; END IF;

  UPDATE gm_s02.spell_roll_receipts SET operation_id=p_operation_id,
    request_digest=p_request_digest,applied_at=clock_timestamp()
   WHERE receipt_id=v_child.receipt_id
     AND operation_id IS NULL AND request_digest IS NULL AND applied_at IS NULL;
  RETURN v_result||jsonb_build_object('save_receipt_id',v_child.receipt_id,
    'save_success',v_success,'save_damage_outcome',v_outcome);
END;
$fn$;

ALTER FUNCTION public.gm_v5_get_spell_save_cast_context_v2(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,uuid,uuid,text) OWNER TO postgres;
ALTER FUNCTION public.gm_v5_cast_spell_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,uuid,uuid,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_get_spell_save_cast_context_v2(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_get_spell_save_cast_context_v2(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,uuid,uuid,text) TO service_role;
GRANT EXECUTE ON FUNCTION public.gm_v5_cast_spell_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,uuid,uuid,jsonb) TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;

     OR v_parent.result->>'success' NOT IN ('true','false') THEN
    RETURN jsonb_build_object('status','rejected','error_code','SPELL_SAVE_PARENT_INVALID');
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND status='active';
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id;
  SELECT * INTO v_caster FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_caster_member_id::text;
  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_target_member_id::text;
  IF v_encounter.revision IS DISTINCT FROM p_expected_revision
     OR v_turn.revision IS DISTINCT FROM p_expected_turn_revision
     OR v_turn.actor_id IS DISTINCT FROM p_caster_member_id::text
     OR v_caster.actor_type<>'player' OR v_target.actor_type<>'player'
     OR v_target.state_revision IS DISTINCT FROM (v_parent.result->>'target_state_revision')::bigint
     OR v_caster.state_revision IS DISTINCT FROM (v_parent.result->>'caster_state_revision')::bigint THEN
    RETURN jsonb_build_object('status','conflict','error_code','SPELL_SAVE_CAST_SNAPSHOT_CHANGED');
  END IF;
  IF v_parent.result->>'ability' IS DISTINCT FROM
     (SELECT value->'save'->>'ability' FROM gm_combat.spell_catalog_v1 c,
       LATERAL jsonb_array_elements(c.effect_recipes) e(value)
      WHERE c.spell_id=p_spell_id AND value->>'effect_id'=v_parent.result->>'effect_id') THEN
    RETURN jsonb_build_object('status','conflict','error_code','SPELL_SAVE_CATALOG_BINDING_CHANGED');
  END IF;

  SELECT * INTO v_caster_binding FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_caster_member_id;
  SELECT * INTO v_player FROM public.dnd_players
   WHERE room_id=p_room_id AND id=p_caster_member_id AND role='player';
  IF v_caster_binding.revision IS DISTINCT FROM p_expected_character_revision
     OR v_caster_binding.approved_revision IS DISTINCT FROM v_caster_binding.revision
     OR v_player.character IS DISTINCT FROM v_caster_binding.approved_sheet THEN
    RETURN jsonb_build_object('status','conflict','error_code','SPELL_SAVE_CASTER_APPROVAL_CHANGED');
  END IF;

  SELECT * INTO v_child FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_receipt_id AND room_id=p_room_id
     AND member_id=p_target_member_id AND kind='saving_throw';
  IF NOT FOUND OR v_child.effect_id IS DISTINCT FROM v_parent.result->>'effect_id'
     OR v_child.spell_id IS DISTINCT FROM p_spell_id
     OR v_child.target_actor_id IS DISTINCT FROM p_target_member_id::text
     OR v_child.target_state_revision IS DISTINCT FROM v_target.state_revision
     OR v_child.caster_member_id IS DISTINCT FROM p_caster_member_id
     OR v_child.caster_sheet_revision IS DISTINCT FROM p_expected_character_revision
     OR v_child.caster_state_revision IS DISTINCT FROM v_caster.state_revision
     OR v_child.ability IS DISTINCT FROM v_parent.result->>'ability'
     OR v_child.save_dc IS DISTINCT FROM (v_parent.result->>'save_dc')::integer
     OR v_child.total IS DISTINCT FROM (v_parent.result->>'total')::integer
     OR v_child.success IS DISTINCT FROM (v_parent.result->>'success')::boolean THEN
    RETURN jsonb_build_object('status','conflict','error_code','SPELL_SAVE_TYPED_RECEIPT_MISMATCH');
  END IF;

  SELECT value INTO v_effect FROM gm_combat.spell_catalog_v1 c,
    LATERAL jsonb_array_elements(c.effect_recipes) e(value)
   WHERE c.spell_id=p_spell_id AND c.status='verified' AND c.ruleset='dnd5e-2014'
     AND value->>'effect_id'=v_child.effect_id AND value->>'kind'='damage'
     AND value->'save' IS NOT NULL AND value->'save'<>'null'::jsonb;
  IF v_effect IS NULL OR v_effect->'save'->>'ability' IS DISTINCT FROM v_child.ability
     OR coalesce(v_effect->'target'->'count'->>'minimum','')<>'1'
     OR coalesce(v_effect->'target'->'count'->>'maximum','')<>'1'
     OR (v_effect->'target'->'area' IS NOT NULL AND v_effect->'target'->'area'<>'null'::jsonb) THEN
    RETURN jsonb_build_object('status','rejected','error_code','SPELL_SAVE_CATALOG_EFFECT_UNSUPPORTED');
  END IF;

  RETURN v_base||jsonb_build_object(
    'target_state',jsonb_build_object('actor_id',v_target.actor_id,'actor_type',v_target.actor_type,
      'armor_class',v_target.armor_class,'state_revision',v_target.state_revision),
    'save_context',jsonb_build_object(
      'status','ready','spell_id',p_spell_id,'effect_id',v_child.effect_id,'target_id',v_target.actor_id,
      'target_state_revision',v_target.state_revision,'save_dc',v_child.save_dc,
      'roll_receipt',jsonb_build_object(
        'receipt_id',v_child.receipt_id,'parent_receipt_id',v_child.parent_receipt_id,
        'spell_id',v_child.spell_id,'effect_id',v_child.effect_id,'kind',v_child.kind,
        'scope',v_child.scope,'target_id',v_child.target_actor_id,
        'target_state_revision',v_child.target_state_revision,'ability',v_child.ability,
        'dc',v_child.save_dc,'natural',v_child.natural_roll,'total',v_child.total,
        'dice',v_child.dice,'success',v_child.success,'operation_id',v_child.operation_id,
        'request_digest',v_child.request_digest,'applied_at',v_child.applied_at
      )
    )
  );
END;
$fn$;
CREATE OR REPLACE FUNCTION public.gm_v5_cast_spell_save_owner_v1(
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_gm_user_id uuid,p_caster_member_id uuid,p_command_id uuid,p_operation_id uuid,p_request_id uuid,
  p_idempotency_key text,p_request_digest text,p_spell_id text,p_slot_level integer,
  p_components_validated boolean,p_target_member_id uuid,p_s02_save_receipt_id uuid,p_effects jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_parent gm_s02.receipts%ROWTYPE;
  v_child gm_s02.spell_roll_receipts%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_caster gm_combat.combatant_states%ROWTYPE;
  v_result jsonb;
  v_effect jsonb;
  v_amount integer;
  v_success boolean;
  v_outcome text;
BEGIN
  IF p_target_member_id IS NULL OR p_s02_save_receipt_id IS NULL
     OR jsonb_typeof(p_effects) IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_effects)<>1 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_SAVE_OWNER_INPUT_INVALID');
  END IF;

  SELECT * INTO v_parent FROM gm_s02.receipts
   WHERE id=p_s02_save_receipt_id AND room_id=p_room_id AND member_id=p_target_member_id
   FOR UPDATE;
  IF NOT FOUND OR v_parent.consumed_at IS NULL OR v_parent.expires_at<=clock_timestamp()
     OR v_parent.result->>'roll_kind'<>'spell_saving_throw'
     OR v_parent.result->>'spell_id' IS DISTINCT FROM p_spell_id
     OR v_parent.result->>'encounter_id' IS DISTINCT FROM p_encounter_id::text
     OR (v_parent.result->>'encounter_revision')::bigint IS DISTINCT FROM p_expected_revision
     OR (v_parent.result->>'caster_member_id')::uuid IS DISTINCT FROM p_caster_member_id THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_SAVE_PARENT_INVALID');
  END IF;

  SELECT * INTO v_child FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_save_receipt_id AND room_id=p_room_id
     AND member_id=p_target_member_id AND kind='saving_throw' FOR UPDATE;
  IF NOT FOUND OR v_child.spell_id IS DISTINCT FROM p_spell_id
     OR v_child.effect_id IS DISTINCT FROM v_parent.result->>'effect_id'
     OR v_child.target_actor_id IS DISTINCT FROM p_target_member_id::text
     OR v_child.caster_member_id IS DISTINCT FROM p_caster_member_id
     OR v_child.caster_sheet_revision IS DISTINCT FROM (v_parent.result->>'caster_sheet_revision')::bigint
     OR v_child.caster_state_revision IS DISTINCT FROM (v_parent.result->>'caster_state_revision')::bigint
     OR v_child.ability IS DISTINCT FROM v_parent.result->>'ability'
     OR v_child.save_dc IS DISTINCT FROM (v_parent.result->>'save_dc')::integer
     OR v_child.total IS DISTINCT FROM (v_parent.result->>'total')::integer
     OR v_child.success IS DISTINCT FROM (v_parent.result->>'success')::boolean
     OR (v_child.operation_id IS NOT NULL AND
       (v_child.operation_id IS DISTINCT FROM p_operation_id
        OR v_child.request_digest IS DISTINCT FROM p_request_digest OR v_child.applied_at IS NULL)) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_SAVE_TYPED_RECEIPT_INVALID');
  END IF;

  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_target_member_id::text FOR UPDATE;
  SELECT * INTO v_caster FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_caster_member_id::text FOR UPDATE;
  IF v_target.actor_id IS NULL OR v_target.actor_type<>'player'
     OR v_caster.actor_id IS NULL OR v_caster.actor_type<>'player'
     OR v_target.state_revision IS DISTINCT FROM v_child.target_state_revision
     OR v_caster.state_revision IS DISTINCT FROM v_child.caster_state_revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_SAVE_TARGET_OR_CASTER_SNAPSHOT_CHANGED');
  END IF;

  SELECT value INTO v_effect FROM gm_combat.spell_catalog_v1 c,
    LATERAL jsonb_array_elements(c.effect_recipes) e(value)
   WHERE c.spell_id=p_spell_id AND c.status='verified' AND c.ruleset='dnd5e-2014'
     AND value->>'effect_id'=v_child.effect_id AND value->>'kind'='damage'
     AND value->'save' IS NOT NULL AND value->'save'<>'null'::jsonb;
  IF v_effect IS NULL OR v_effect->'save'->>'ability' IS DISTINCT FROM v_child.ability
     OR v_effect->'trigger'->>'event_type'<>'spell_cast'
     OR v_effect->'target'->>'role'<>'selected_target'
     OR (v_effect->'target'->'area' IS NOT NULL AND v_effect->'target'->'area'<>'null'::jsonb) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_SAVE_CATALOG_EFFECT_MISMATCH');
  END IF;

  v_success:=v_child.success;
  v_outcome:=CASE WHEN v_success THEN v_effect->'save'->>'damage_on_success'
    ELSE v_effect->'save'->>'damage_on_failure' END;
  IF v_outcome NOT IN ('none','half','full') THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_SAVE_DAMAGE_OUTCOME_NOT_TYPED');
  END IF;

  v_amount:=CASE WHEN coalesce(p_effects->0->>'amount','') ~ '^[0-9]{1,5}$'
    THEN (p_effects->0->>'amount')::integer ELSE -1 END;
  IF p_effects->0->>'effect_id' IS DISTINCT FROM v_child.effect_id
     OR p_effects->0->>'target_actor_id' IS DISTINCT FROM p_target_member_id::text
     OR p_effects->0->>'damage_type' IS DISTINCT FROM v_effect->'damage'->>'type'
     OR v_amount<0 OR v_amount>99999
     OR (v_outcome='none' AND v_amount<>0)
     OR (v_outcome='full' AND v_amount=0 AND coalesce((v_effect->'damage'->>'dice') IS NOT NULL,false)) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_SAVE_RESOLVER_EFFECT_MISMATCH');
  END IF;

  v_result:=public.gm_v5_cast_spell_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
    p_expected_character_revision,p_expected_turn_revision,p_gm_user_id,
    p_caster_member_id,p_command_id,p_operation_id,p_request_id,p_idempotency_key,
    p_request_digest,p_spell_id,p_slot_level,p_components_validated,'[]'::jsonb,p_effects
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN RETURN v_result; END IF;

  UPDATE gm_s02.spell_roll_receipts SET operation_id=p_operation_id,
    request_digest=p_request_digest,applied_at=clock_timestamp()
   WHERE receipt_id=v_child.receipt_id
     AND operation_id IS NULL AND request_digest IS NULL AND applied_at IS NULL;
  RETURN v_result||jsonb_build_object('save_receipt_id',v_child.receipt_id,
    'save_success',v_success,'save_damage_outcome',v_outcome);
END;
$fn$;

ALTER FUNCTION public.gm_v5_get_spell_save_cast_context_v2(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,uuid,uuid,text) OWNER TO postgres;
ALTER FUNCTION public.gm_v5_cast_spell_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,uuid,uuid,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_get_spell_save_cast_context_v2(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_get_spell_save_cast_context_v2(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,uuid,uuid,text) TO service_role;
GRANT EXECUTE ON FUNCTION public.gm_v5_cast_spell_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,uuid,uuid,jsonb) TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;
