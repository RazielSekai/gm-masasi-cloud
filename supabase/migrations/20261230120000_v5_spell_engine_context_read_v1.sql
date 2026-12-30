-- Server-side read context for the V5 Spell Engine/Resolver.
-- This function is deliberately read-only. The existing spell cast owner remains
-- the only writer and commits spell slots, action economy, HP and domain events atomically.
BEGIN;

CREATE OR REPLACE FUNCTION public.gm_v5_get_spell_engine_context_v1(
  p_room_id uuid,
  p_world_id uuid,
  p_campaign_id uuid,
  p_encounter_id uuid,
  p_expected_revision bigint,
  p_expected_character_revision bigint,
  p_expected_turn_revision bigint,
  p_caster_member_id uuid,
  p_spell_id text,
  p_slot_level integer,
  p_s02_receipt_id uuid,
  p_operation_id uuid,
  p_request_digest text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_combat, gm_s02
AS $fn$
DECLARE
  v_spell gm_combat.spell_catalog_v1%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_caster gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_receipt gm_s02.receipts%ROWTYPE;
  v_permit gm_s02.permits%ROWTYPE;
  v_roll_request gm_s02.roll_requests%ROWTYPE;
  v_room_turn_no integer;
  v_spellcasting jsonb;
  v_created_slots jsonb;
  v_used_slots jsonb;
  v_class text;
  v_subclass text;
  v_level integer;
  v_slot_total integer := 0;
  v_slot_used integer := 0;
  v_resource_kind text;
  v_target_id text;
  v_target_ac integer;
BEGIN
  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL
     OR p_encounter_id IS NULL OR p_caster_member_id IS NULL
     OR p_s02_receipt_id IS NULL OR p_operation_id IS NULL
     OR coalesce(p_spell_id,'') = '' OR coalesce(p_request_digest,'') = ''
     OR p_expected_revision < 1 OR p_expected_character_revision < 1
     OR p_expected_turn_revision < 1 OR p_slot_level NOT BETWEEN 0 AND 9 THEN
    RAISE EXCEPTION 'SPELL_ENGINE_CONTEXT_INPUT_INVALID';
  END IF;

  SELECT * INTO v_receipt
    FROM gm_s02.receipts
   WHERE id = p_s02_receipt_id
     AND room_id = p_room_id
     AND member_id = p_caster_member_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'SPELL_ENGINE_S02_RECEIPT_NOT_FOUND';
  END IF;

  -- A retry of the exact already-committed operation is allowed to reach the
  -- SQL owner's idempotent replay branch even though the live revision advanced.
  IF v_receipt.spell_cast_applied_at IS NOT NULL THEN
    IF v_receipt.spell_cast_operation_id = p_operation_id
       AND v_receipt.spell_cast_request_digest = p_request_digest THEN
      RETURN jsonb_build_object(
        'status','duplicate',
        'receipt_id',v_receipt.id,
        'operation_id',p_operation_id,
        'request_digest',p_request_digest
      );
    END IF;
    RAISE EXCEPTION 'SPELL_ENGINE_S02_RECEIPT_ALREADY_APPLIED';
  END IF;

  IF v_receipt.consumed_at IS NULL OR v_receipt.expires_at <= clock_timestamp()
     OR v_receipt.result->>'roll_kind' <> 'spell_attack'
     OR v_receipt.result->>'spell_id' IS DISTINCT FROM p_spell_id
     OR coalesce(v_receipt.result->>'slot_level','') !~ '^[0-9]+$'
     OR (v_receipt.result->>'slot_level')::integer IS DISTINCT FROM p_slot_level
     OR v_receipt.result->>'encounter_id' IS DISTINCT FROM p_encounter_id::text
     OR coalesce(v_receipt.result->>'encounter_revision','') !~ '^[0-9]+$'
     OR (v_receipt.result->>'encounter_revision')::bigint IS DISTINCT FROM p_expected_revision
     OR coalesce(v_receipt.result->>'sheet_revision','') !~ '^[0-9]+$'
     OR (v_receipt.result->>'sheet_revision')::bigint IS DISTINCT FROM p_expected_character_revision THEN
    RAISE EXCEPTION 'SPELL_ENGINE_S02_RECEIPT_BINDING_INVALID';
  END IF;

  SELECT * INTO v_permit
    FROM gm_s02.permits
   WHERE id = v_receipt.permit_id
     AND room_id = p_room_id
     AND member_id = p_caster_member_id;
  IF NOT FOUND OR v_permit.revoked_at IS NOT NULL
     OR v_permit.sheet_revision IS DISTINCT FROM p_expected_character_revision
     OR v_permit.action_id IS DISTINCT FROM v_receipt.action_id
     OR v_permit.turn_no IS DISTINCT FROM v_receipt.turn_no THEN
    RAISE EXCEPTION 'SPELL_ENGINE_S02_PERMIT_INVALID';
  END IF;

  SELECT * INTO v_roll_request
    FROM gm_s02.roll_requests
   WHERE room_id = p_room_id
     AND member_id = p_caster_member_id
     AND permit_id = v_receipt.permit_id
     AND request_kind = 'spell_attack';
  IF NOT FOUND
     OR v_roll_request.rpc_result->>'receipt_id' IS DISTINCT FROM v_receipt.id::text
     OR v_roll_request.rpc_result->'result' IS DISTINCT FROM v_receipt.result THEN
    RAISE EXCEPTION 'SPELL_ENGINE_S02_ROLL_REQUEST_RECEIPT_MISMATCH';
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id = p_room_id AND member_id = p_caster_member_id;
  IF NOT FOUND OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_binding.revision IS DISTINCT FROM p_expected_character_revision THEN
    RAISE EXCEPTION 'SPELL_ENGINE_APPROVED_SHEET_REVISION_CHANGED';
  END IF;

  SELECT * INTO v_spell
    FROM gm_combat.spell_catalog_v1
   WHERE spell_id = p_spell_id
     AND status = 'verified'
     AND ruleset = 'dnd5e-2014';
  IF NOT FOUND OR p_slot_level < v_spell.spell_level
     OR (v_spell.spell_level = 0 AND p_slot_level <> 0) THEN
    RAISE EXCEPTION 'SPELL_ENGINE_VERIFIED_2014_SPELL_REQUIRED';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id = p_room_id
     AND world_id = p_world_id
     AND campaign_id = p_campaign_id
     AND encounter_id = p_encounter_id
     AND status = 'active';
  IF NOT FOUND OR v_encounter.revision IS DISTINCT FROM p_expected_revision THEN
    RAISE EXCEPTION 'SPELL_ENGINE_ENCOUNTER_REVISION_CHANGED';
  END IF;

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE room_id = p_room_id
     AND encounter_id = p_encounter_id;
  IF NOT FOUND OR v_turn.revision IS DISTINCT FROM p_expected_turn_revision
     OR v_turn.actor_id IS DISTINCT FROM p_caster_member_id::text
     OR v_turn.turn_id::text IS DISTINCT FROM v_encounter.initiative_state->>'turn_id'
     OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM p_caster_member_id::text THEN
    RAISE EXCEPTION 'SPELL_ENGINE_TURN_REVISION_CHANGED';
  END IF;

  SELECT turn_no INTO v_room_turn_no FROM public.dnd_rooms WHERE id = p_room_id;
  IF v_room_turn_no IS NULL OR v_receipt.turn_no IS DISTINCT FROM v_room_turn_no THEN
    RAISE EXCEPTION 'SPELL_ENGINE_S02_TURN_EXPIRED';
  END IF;

  SELECT * INTO v_caster
    FROM gm_combat.combatant_states
   WHERE room_id = p_room_id
     AND encounter_id = p_encounter_id
     AND actor_id = p_caster_member_id::text;
  IF NOT FOUND OR v_caster.actor_type <> 'player'
     OR v_caster.source_revision IS DISTINCT FROM p_expected_character_revision THEN
    RAISE EXCEPTION 'SPELL_ENGINE_CASTER_SNAPSHOT_INVALID';
  END IF;

  v_target_id := v_receipt.result->>'target_actor_id';
  IF coalesce(v_target_id,'') = ''
     OR coalesce(v_receipt.result->>'target_ac','') !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'SPELL_ENGINE_S02_TARGET_RECEIPT_INVALID';
  END IF;
  v_target_ac := (v_receipt.result->>'target_ac')::integer;
  SELECT * INTO v_target
    FROM gm_combat.combatant_states
   WHERE room_id = p_room_id
     AND encounter_id = p_encounter_id
     AND actor_id = v_target_id;
  IF NOT FOUND OR v_target.actor_type NOT IN ('player','npc')
     OR v_target.actor_id = p_caster_member_id::text
     OR v_target.hit_points <= 0
     OR v_target.armor_class IS DISTINCT FROM v_target_ac THEN
    RAISE EXCEPTION 'SPELL_ENGINE_TARGET_SNAPSHOT_INVALID';
  END IF;

  v_spellcasting := coalesce(v_binding.approved_sheet->'spellcasting','{}'::jsonb);
  v_created_slots := coalesce(v_spellcasting->'createdSlots','{}'::jsonb);
  v_used_slots := coalesce(v_spellcasting->'usedSlots','{}'::jsonb);
  v_class := coalesce(v_binding.approved_sheet->>'class','');
  v_subclass := lower(coalesce(v_binding.approved_sheet->>'subclass',''));
  IF coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RAISE EXCEPTION 'SPELL_ENGINE_CASTER_LEVEL_INVALID';
  END IF;
  v_level := (v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 1 AND 20 THEN
    RAISE EXCEPTION 'SPELL_ENGINE_CASTER_LEVEL_INVALID';
  END IF;
  IF p_slot_level > 0 THEN
    IF jsonb_typeof(v_created_slots) <> 'object'
       OR jsonb_typeof(v_used_slots) <> 'object'
       OR coalesce(v_used_slots->>p_slot_level::text,'0') !~ '^[0-9]{1,3}$' THEN
      RAISE EXCEPTION 'SPELL_ENGINE_SLOT_COUNTERS_INVALID';
    END IF;
    v_slot_used := coalesce((v_used_slots->>p_slot_level::text)::integer,0);
    v_slot_total := gm_combat.spell_slot_total_v1(
      v_class, v_subclass, v_level, p_slot_level, v_created_slots
    );
    IF v_slot_total < 1 OR v_slot_used >= v_slot_total THEN
      RAISE EXCEPTION 'SPELL_ENGINE_NO_SLOT_AVAILABLE';
    END IF;
  END IF;
  v_resource_kind := CASE WHEN v_class = 'Warlock' THEN 'pact_magic' ELSE 'spell_slot' END;

  RETURN jsonb_build_object(
    'status','ready',
    'catalog_row',to_jsonb(v_spell),
    'approved_sheet',v_binding.approved_sheet,
    'encounter',jsonb_build_object(
      'encounter_id',v_encounter.encounter_id,
      'revision',v_encounter.revision,
      'initiative_state',v_encounter.initiative_state
    ),
    'turn',jsonb_build_object(
      'turn_id',v_turn.turn_id,
      'revision',v_turn.revision,
      'action_used',v_turn.action_used,
      'bonus_action_used',v_turn.bonus_action_used,
      'reaction_used',v_turn.reaction_used
    ),
    'caster_state',jsonb_build_object(
      'actor_id',v_caster.actor_id,
      'actor_type',v_caster.actor_type,
      'armor_class',v_caster.armor_class,
      'source_revision',v_caster.source_revision,
      'state_revision',v_caster.state_revision
    ),
    'target_state',jsonb_build_object(
      'actor_id',v_target.actor_id,
      'actor_type',v_target.actor_type,
      'armor_class',v_target.armor_class,
      'state_revision',v_target.state_revision
    ),
    'receipt',jsonb_build_object(
      'id',v_receipt.id,
      'result',v_receipt.result
    ),
    'resources',jsonb_build_object(
      'kind',v_resource_kind,
      'slot_level',p_slot_level,
      'slot_total',v_slot_total,
      'slot_used',v_slot_used,
      'slot_available',greatest(0,v_slot_total-v_slot_used)
    )
  );
END;
$fn$;

ALTER FUNCTION public.gm_v5_get_spell_engine_context_v1(
  uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,uuid,uuid,text
) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_get_spell_engine_context_v1(
  uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,uuid,uuid,text
) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.gm_v5_get_spell_engine_context_v1(
  uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,uuid,uuid,text
) TO service_role;

COMMIT;
