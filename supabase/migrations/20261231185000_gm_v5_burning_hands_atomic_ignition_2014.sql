-- Atomic Burning Hands object ignition shares the transaction with creature damage, resources and receipts.
BEGIN;

ALTER TABLE gm_scene.scene_revision_events
  DROP CONSTRAINT IF EXISTS scene_revision_events_event_kind_check;
ALTER TABLE gm_scene.scene_revision_events
  ADD CONSTRAINT scene_revision_events_event_kind_check
  CHECK (event_kind IN ('scene.saved','scene.spell_ignition'));

CREATE OR REPLACE FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_gm_user_id uuid,p_caster_member_id uuid,p_command_id uuid,p_operation_id uuid,p_request_id uuid,
  p_idempotency_key text,p_request_digest text,p_spell_id text,p_slot_level integer,
  p_components_validated boolean,p_target_actor_ids text[],p_s02_area_receipt_id uuid,p_effects jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_scene,gm_combat,gm_s02
AS $fn$
DECLARE
  v_parent gm_s02.receipts%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_caster gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_target_binding gm_s02.bindings%ROWTYPE;
  v_target_player public.dnd_players%ROWTYPE;
  v_npc gm_combat.npc_combat_profiles%ROWTYPE;
  v_spell gm_combat.spell_catalog_v1%ROWTYPE;
  v_effect jsonb;
  v_save gm_s02.spell_roll_receipts%ROWTYPE;
  v_damage gm_s02.spell_roll_receipts%ROWTYPE;
  v_target_result jsonb;
  v_effect_input jsonb;
  v_ability text;
  v_formula text;
  v_scale jsonb;
  v_match text[];
  v_dice_count integer;
  v_dice_total integer;
  v_dice_valid boolean;
  v_save_count integer;
  v_damage_count integer;
  v_target_id text;
  v_expected_amount integer;
  v_outcome text;
  v_name text;
  v_names text[]:=ARRAY[]::text[];
  v_result jsonb;
  v_message text;
  v_row_count integer;
  v_object_ids text[]:=ARRAY[]::text[];
  v_object_selection jsonb;
  v_area_direction text;
  v_area_origin_x integer;
  v_area_origin_y integer;
  v_scene_json_new jsonb;
  v_scene_digest text;
  v_next_scene_revision bigint;
  v_ignited_object_count integer;
  v_base_match text[];
  v_slot_match text[];
  v_slot_scale jsonb;
  v_now timestamptz:=clock_timestamp();
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_SPELL_AREA_SAVE_OWNER_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL OR p_encounter_id IS NULL
     OR p_gm_user_id IS NULL OR p_caster_member_id IS NULL OR p_command_id IS NULL
     OR p_operation_id IS NULL OR p_request_id IS NULL
     OR coalesce(p_idempotency_key,'') !~ '^[A-Za-z0-9._:-]{8,180}$'
     OR coalesce(p_request_digest,'') !~ '^sha256:[0-9a-f]{64}$'
     OR coalesce(p_spell_id,'') !~ '^[a-z0-9]+(?:_[a-z0-9]+)*$'
     OR p_slot_level NOT BETWEEN 0 AND 9 OR p_components_validated IS DISTINCT FROM true
     OR p_s02_area_receipt_id IS NULL
     OR (coalesce(cardinality(p_target_actor_ids),0)<1 AND p_spell_id<>'burning_hands')
     OR coalesce(cardinality(p_target_actor_ids),0)>100
     OR jsonb_typeof(p_effects) IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_effects)<>cardinality(p_target_actor_ids)
     OR cardinality(p_target_actor_ids)<>(SELECT count(DISTINCT value) FROM unnest(p_target_actor_ids) x(value))
     OR (SELECT count(DISTINCT value->>'target_actor_id') FROM jsonb_array_elements(p_effects) x(value))
         <>cardinality(p_target_actor_ids) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_AREA_SAVE_OWNER_INPUT_INVALID');
  END IF;

  SELECT * INTO v_parent FROM gm_s02.receipts
   WHERE id=p_s02_area_receipt_id AND room_id=p_room_id
     AND member_id=p_caster_member_id AND action_id=p_operation_id
   FOR UPDATE;
  IF NOT FOUND OR v_parent.consumed_at IS NULL OR v_parent.expires_at<=clock_timestamp()
     OR v_parent.result->>'status'<>'ready'
     OR v_parent.result->>'roll_kind'<>'spell_area_saving_throw'
     OR v_parent.result->>'request_digest' IS DISTINCT FROM p_request_digest
     OR v_parent.result->>'spell_id' IS DISTINCT FROM p_spell_id
     OR v_parent.result->>'caster_member_id' IS DISTINCT FROM p_caster_member_id::text
     OR v_parent.result->>'target_actor_ids' IS DISTINCT FROM to_jsonb(p_target_actor_ids)::text
     OR v_parent.action_id IS DISTINCT FROM p_operation_id THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_AREA_SAVE_PARENT_INVALID');
  END IF;

  IF v_parent.spell_cast_applied_at IS NOT NULL THEN
    IF v_parent.spell_cast_operation_id IS DISTINCT FROM p_operation_id
       OR v_parent.spell_cast_request_digest IS DISTINCT FROM p_request_digest
       OR v_parent.spell_cast_apply_result IS NULL THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
        'error_code','S02_SPELL_AREA_SAVE_ALREADY_CONSUMED');
    END IF;
    RETURN v_parent.spell_cast_apply_result||
      jsonb_build_object('save_receipt_id',p_s02_area_receipt_id,
        'target_actor_ids',to_jsonb(p_target_actor_ids),'replayed',true);
  END IF;
  IF v_parent.spell_cast_operation_id IS NOT NULL
     OR v_parent.spell_cast_request_digest IS NOT NULL
     OR v_parent.spell_cast_apply_result IS NOT NULL THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_AREA_SAVE_PARTIAL_STATE');
  END IF;

  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=p_room_id FOR UPDATE;
  IF NOT FOUND OR coalesce(v_parent.result->>'scene_revision','') !~ '^[1-9][0-9]*$'
     OR v_scene.revision IS DISTINCT FROM (v_parent.result->>'scene_revision')::bigint
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM p_encounter_id::text THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_AREA_SAVE_SCENE_REVISION_CHANGED');
  END IF;

  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_caster_member_id FOR SHARE;
  SELECT * INTO v_caster FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_caster_member_id::text FOR UPDATE;
  IF v_binding.room_id IS NULL OR v_binding.approved_sheet IS NULL
     OR v_binding.revision IS DISTINCT FROM p_expected_character_revision
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_caster.actor_id IS NULL OR v_caster.actor_type<>'player'
     OR v_caster.source_revision IS DISTINCT FROM v_binding.revision
     OR v_caster.state_revision IS DISTINCT FROM (v_parent.result->>'caster_state_revision')::bigint
     OR v_binding.revision IS DISTINCT FROM (v_parent.result->>'caster_sheet_revision')::bigint THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_AREA_SAVE_CASTER_REVISION_CHANGED');
  END IF;

  SELECT * INTO v_spell FROM gm_combat.spell_catalog_v1
   WHERE spell_id=p_spell_id AND status='verified' AND ruleset='dnd5e-2014' FOR SHARE;
  IF NOT FOUND OR v_spell.spell_level>p_slot_level OR p_slot_level>9
     OR jsonb_typeof(v_spell.effect_recipes) IS DISTINCT FROM 'array'
     OR (p_spell_id='burning_hands' AND jsonb_array_length(v_spell.effect_recipes)<>2)
     OR (p_spell_id<>'burning_hands' AND jsonb_array_length(v_spell.effect_recipes)<>1) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_AREA_SAVE_CATALOG_RECIPE_INVALID');
  END IF;
  IF p_spell_id='burning_hands' AND NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
    WHERE recipe.value->>'effect_id'='burning_hands_ignite_flammable_objects'
      AND recipe.value->>'kind'='object_ignition'
      AND recipe.value->'target'->>'entity_type'='object'
      AND recipe.value->'target'->>'role'='affected_object'
      AND recipe.value->'target'->'area'->>'kind'='self'
      AND recipe.value->'target'->'area'->>'shape'='cone'
      AND recipe.value->'target'->'area'->'area_size'->>'unit'='feet'
      AND recipe.value->'target'->'area'->'area_size'->>'length'='15'
      AND recipe.value->'details'->>'excludes_worn_objects'='true'
      AND recipe.value->'details'->>'excludes_carried_objects'='true'
      AND recipe.value->'details'->>'ignites_flammable_objects'='true'
      AND recipe.value->'trigger'->>'event_type'='spell_cast'
      AND recipe.value->'trigger'->>'actor_role'='caster'
      AND recipe.value->'trigger'->>'activation'='automatic'
  ) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_AREA_SAVE_OBJECT_RECIPE_INVALID');
  END IF;
  IF p_spell_id='burning_hands' THEN
    IF v_parent.result->>'area_shape' IS DISTINCT FROM 'cone'
       OR v_parent.result->>'object_target_policy' IS DISTINCT FROM 'asset_flammable_true_unworn_uncarried_unburned'
       OR coalesce(v_parent.result->>'area_direction','') NOT IN
         ('north','north_east','east','south_east','south','south_west','west','north_west')
       OR coalesce(v_parent.result->>'area_length_cells','') IS DISTINCT FROM '3'
       OR jsonb_typeof(v_parent.result->'area_origin') IS DISTINCT FROM 'array'
       OR jsonb_array_length(v_parent.result->'area_origin')<>2
       OR coalesce(v_parent.result->'area_origin'->>0,'') !~ '^[0-9]{1,3}$'
       OR coalesce(v_parent.result->'area_origin'->>1,'') !~ '^[0-9]{1,3}$'
       OR jsonb_typeof(v_parent.result->'object_entity_ids') IS DISTINCT FROM 'array' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_AREA_SAVE_OBJECT_TARGET_RECEIPT_INVALID');
    END IF;
    v_area_direction:=v_parent.result->>'area_direction';
    v_area_origin_x:=(v_parent.result->'area_origin'->>0)::integer;
    v_area_origin_y:=(v_parent.result->'area_origin'->>1)::integer;
    SELECT coalesce(array_agg(value ORDER BY value),ARRAY[]::text[])
      INTO v_object_ids FROM jsonb_array_elements_text(v_parent.result->'object_entity_ids') x(value);
    IF cardinality(v_object_ids)<>(SELECT count(DISTINCT value) FROM unnest(v_object_ids) x(value)) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_AREA_SAVE_OBJECT_TARGET_DUPLICATE');
    END IF;
    v_object_selection:=gm_s02.scene_self_cone_flammable_object_ids_2014(
      p_room_id,p_encounter_id,p_caster_member_id::text,3,
      v_area_direction,v_area_origin_x,v_area_origin_y
    );
    IF v_object_selection->>'status' IS DISTINCT FROM 'ready'
       OR coalesce(v_object_selection->>'scene_revision','') !~ '^[1-9][0-9]*$'
       OR (v_object_selection->>'scene_revision')::bigint IS DISTINCT FROM v_scene.revision
       OR v_object_selection->'object_entity_ids' IS DISTINCT FROM to_jsonb(v_object_ids) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
        'error_code','SPELL_AREA_SAVE_OBJECT_TARGET_SET_CHANGED');
    END IF;
  ELSE
    IF jsonb_typeof(v_parent.result->'object_entity_ids')='array'
       AND jsonb_array_length(v_parent.result->'object_entity_ids')>0 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_AREA_SAVE_UNEXPECTED_OBJECT_TARGETS');
    END IF;
  END IF;

  SELECT value INTO v_effect FROM jsonb_array_elements(v_spell.effect_recipes)
   WHERE value->>'effect_id'=v_parent.result->>'effect_id' AND value->>'kind'='damage';
  IF v_effect IS NULL OR v_effect->'save' IS NULL OR v_effect->'save'='null'::jsonb
     OR v_effect->'trigger'->>'event_type'<>'spell_cast'
     OR v_effect->'trigger'->>'actor_role'<>'caster'
     OR v_effect->'target'->>'entity_type'<>'creature'
     OR coalesce(v_effect->'save'->>'damage_on_success','') NOT IN ('none','half','full')
     OR coalesce(v_effect->'save'->>'damage_on_failure','') NOT IN ('none','half','full')
     OR NOT ((v_effect->'target'->>'role'='all_eligible_creatures'
               AND jsonb_typeof(v_effect->'target'->'area')='object')
          OR (v_effect->'target'->>'role'='selected_target'
               AND v_effect->'target'->'count'->>'unit'='creatures'
               AND coalesce(v_effect->'target'->'count'->>'maximum','') ~ '^[2-9][0-9]?$'))
     OR (v_effect->'damage'->'per_slot_level' IS NOT NULL
         AND v_effect->'damage'->'per_slot_level'<>'null'::jsonb)
         AND p_spell_id<>'burning_hands' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_AREA_SAVE_RECIPE_UNSUPPORTED');
  END IF;

  v_formula:=v_effect->'damage'->>'dice';
  IF jsonb_typeof(v_effect->'damage'->'per_character_level')='array'
     AND jsonb_array_length(v_effect->'damage'->'per_character_level')>0 THEN
    SELECT value INTO v_scale FROM jsonb_array_elements(v_effect->'damage'->'per_character_level')
     WHERE coalesce(value->>'at_level','') ~ '^[0-9]+$'
       AND (value->>'at_level')::integer<=(v_parent.result->'engine_context'->>'caster_level')::integer
     ORDER BY (value->>'at_level')::integer DESC LIMIT 1;
    IF v_scale IS NULL THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_AREA_SAVE_CHARACTER_SCALING_INVALID');
    END IF;
    v_formula:=v_scale->>'dice';
  END IF;
  IF p_spell_id='burning_hands' THEN
    IF v_effect->'damage'->>'type' IS DISTINCT FROM 'fire'
       OR v_effect->'damage'->>'dice' IS DISTINCT FROM '3d6'
       OR v_effect->'damage'->'per_slot_level'->>'type' IS DISTINCT FROM 'fire'
       OR v_effect->'damage'->'per_slot_level'->>'dice' IS DISTINCT FROM '1d6'
       OR v_effect->'save'->>'ability' IS DISTINCT FROM 'dexterity' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_AREA_SAVE_BURNING_HANDS_RECIPE_INVALID');
    END IF;
    v_base_match:=regexp_match(v_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');
    v_slot_scale:=v_effect->'damage'->'per_slot_level';
    IF v_base_match IS NULL OR jsonb_typeof(v_slot_scale) IS DISTINCT FROM 'object'
       OR coalesce(v_slot_scale->>'type','')<>coalesce(v_effect->'damage'->>'type','') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_AREA_SAVE_SLOT_SCALING_INVALID');
    END IF;
    v_slot_match:=regexp_match(v_slot_scale->>'dice','^([1-9][0-9]?)d(4|6|8|10|12|20)$');
    IF v_slot_match IS NULL OR v_slot_match[2]<>v_base_match[2]
       OR p_slot_level<v_spell.spell_level THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_AREA_SAVE_SLOT_SCALING_INVALID');
    END IF;
    v_formula:=((v_base_match[1]::integer
      +(p_slot_level-v_spell.spell_level)*v_slot_match[1]::integer))::text||'d'||v_base_match[2];
  END IF;
  v_match:=regexp_match(v_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');
  IF v_match IS NULL THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_AREA_SAVE_DAMAGE_FORMULA_INVALID');
  END IF;

  SELECT * INTO v_damage FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_area_receipt_id AND room_id=p_room_id
     AND member_id=p_caster_member_id AND spell_id=p_spell_id
     AND effect_id=v_effect->>'effect_id' AND kind='damage' AND scope='effect'
     AND target_actor_id='effect:'||(v_effect->>'effect_id')
   FOR UPDATE;
  IF NOT FOUND OR v_damage.caster_member_id IS DISTINCT FROM p_caster_member_id
     OR v_damage.caster_sheet_revision IS DISTINCT FROM v_binding.revision
     OR v_damage.caster_state_revision IS DISTINCT FROM v_caster.state_revision
     OR v_damage.target_state_revision IS DISTINCT FROM v_caster.state_revision
     OR v_damage.sheet_revision IS DISTINCT FROM v_binding.revision
     OR v_damage.encounter_id IS DISTINCT FROM p_encounter_id
     OR v_damage.encounter_revision IS DISTINCT FROM p_expected_revision
     OR v_damage.critical IS DISTINCT FROM false
     OR v_damage.dice_expression IS DISTINCT FROM v_formula
     OR v_damage.total IS NULL THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_AREA_SHARED_DAMAGE_RECEIPT_INVALID');
  END IF;
  SELECT count(*),
         coalesce(sum(CASE WHEN d.value ~ '^[0-9]+$' THEN d.value::integer ELSE 0 END),0),
         coalesce(bool_and(CASE WHEN d.value ~ '^[0-9]+$'
           THEN d.value::integer BETWEEN 1 AND (v_match[2])::integer ELSE false END),false)
    INTO v_dice_count,v_dice_total,v_dice_valid
    FROM jsonb_array_elements_text(v_damage.dice) d(value);
  IF NOT v_dice_valid OR v_dice_count<>(v_match[1])::integer
     OR v_dice_total IS DISTINCT FROM v_damage.total THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_AREA_SHARED_DAMAGE_DICE_INVALID');
  END IF;

  SELECT count(*) INTO v_save_count FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_area_receipt_id AND room_id=p_room_id
     AND member_id=p_caster_member_id AND spell_id=p_spell_id
     AND effect_id=v_effect->>'effect_id' AND kind='saving_throw' AND scope='target';
  SELECT count(*) INTO v_damage_count FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_area_receipt_id AND room_id=p_room_id
     AND member_id=p_caster_member_id AND spell_id=p_spell_id
     AND effect_id=v_effect->>'effect_id' AND kind='damage' AND scope='effect';
  IF v_save_count<>cardinality(p_target_actor_ids) OR v_damage_count<>1 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_AREA_SAVE_RECEIPT_SET_INCOMPLETE');
  END IF;

  v_ability:=gm_combat.normalize_ability_2014(v_effect->'save'->>'ability');
  IF v_ability IS NULL OR v_parent.result->>'save_ability' IS DISTINCT FROM v_ability THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_AREA_SAVE_ABILITY_MISMATCH');
  END IF;

  FOR v_target_id IN SELECT value FROM unnest(p_target_actor_ids) x(value)
  LOOP
    SELECT * INTO v_save FROM gm_s02.spell_roll_receipts
     WHERE parent_receipt_id=p_s02_area_receipt_id AND room_id=p_room_id
       AND member_id=p_caster_member_id AND spell_id=p_spell_id
       AND effect_id=v_effect->>'effect_id' AND kind='saving_throw'
       AND scope='target' AND target_actor_id=v_target_id
     FOR UPDATE;
    IF NOT FOUND OR v_save.ability IS DISTINCT FROM v_ability
       OR v_save.save_dc IS DISTINCT FROM (v_parent.result->>'save_dc')::integer
       OR v_save.caster_member_id IS DISTINCT FROM p_caster_member_id
       OR v_save.caster_sheet_revision IS DISTINCT FROM v_binding.revision
       OR v_save.caster_state_revision IS DISTINCT FROM v_caster.state_revision
       OR v_save.encounter_id IS DISTINCT FROM p_encounter_id
       OR v_save.encounter_revision IS DISTINCT FROM p_expected_revision
       OR v_save.success IS NULL OR v_save.natural_roll NOT BETWEEN 1 AND 20 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_AREA_TARGET_SAVE_RECEIPT_INVALID','target_id',v_target_id);
    END IF;

    SELECT * INTO v_target FROM gm_combat.combatant_states
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_target_id
     FOR UPDATE;
    IF NOT FOUND OR v_target.actor_type NOT IN ('player','npc')
       OR v_target.state_revision IS DISTINCT FROM v_save.target_state_revision
       OR v_target.source_revision IS DISTINCT FROM v_save.sheet_revision THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
        'error_code','SPELL_AREA_TARGET_REVISION_CHANGED','target_id',v_target_id);
    END IF;
    IF v_target.actor_type='player' THEN
      SELECT * INTO v_target_player FROM public.dnd_players
       WHERE id=v_target_id::uuid AND room_id=p_room_id AND role='player' FOR SHARE;
      SELECT * INTO v_target_binding FROM gm_s02.bindings
       WHERE room_id=p_room_id AND member_id=v_target_id::uuid FOR SHARE;
      IF v_target_player.id IS NULL OR v_target_binding.member_id IS NULL
         OR v_target_binding.revision IS DISTINCT FROM v_save.sheet_revision
         OR v_target_binding.approved_revision IS DISTINCT FROM v_target_binding.revision
         OR gm_s02.character_roll_signature(v_target_player.character)
              IS DISTINCT FROM gm_s02.character_roll_signature(v_target_binding.approved_sheet) THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
          'error_code','SPELL_AREA_TARGET_PLAYER_APPROVAL_CHANGED','target_id',v_target_id);
      END IF;
    ELSE
      SELECT * INTO v_npc FROM gm_combat.npc_combat_profiles
       WHERE room_id=p_room_id AND actor_id=v_target_id
         AND revision=v_target.source_revision AND approved_at IS NOT NULL FOR SHARE;
      IF NOT FOUND OR v_target.sheet_snapshot IS DISTINCT FROM v_npc.profile THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
          'error_code','SPELL_AREA_TARGET_NPC_PROFILE_CHANGED','target_id',v_target_id);
      END IF;
    END IF;

    SELECT value INTO v_target_result FROM jsonb_array_elements(v_parent.result->'target_results')
     WHERE value->>'target_id'=v_target_id;
    IF v_target_result IS NULL
       OR v_target_result->>'receipt_id' IS DISTINCT FROM v_save.receipt_id::text
       OR v_target_result->>'ability' IS DISTINCT FROM v_save.ability
       OR (v_target_result->>'save_dc')::integer IS DISTINCT FROM v_save.save_dc
       OR (v_target_result->>'target_state_revision')::bigint IS DISTINCT FROM v_save.target_state_revision
       OR (v_target_result->>'sheet_revision')::bigint IS DISTINCT FROM v_save.sheet_revision
       OR (v_target_result->>'natural')::integer IS DISTINCT FROM v_save.natural_roll
       OR (v_target_result->>'total')::integer IS DISTINCT FROM v_save.total
       OR (v_target_result->>'success')::boolean IS DISTINCT FROM v_save.success
       OR (coalesce((v_target_result->>'auto_failure')::boolean,false)
           AND v_save.success IS DISTINCT FROM false)
       OR (NOT coalesce((v_target_result->>'auto_failure')::boolean,false)
           AND v_save.success IS DISTINCT FROM (v_save.total>=v_save.save_dc)) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_AREA_TARGET_SAVE_RESULT_BINDING_INVALID','target_id',v_target_id);
    END IF;

    v_outcome:=CASE WHEN v_save.success
      THEN v_effect->'save'->>'damage_on_success'
      ELSE v_effect->'save'->>'damage_on_failure' END;
    v_expected_amount:=CASE v_outcome WHEN 'none' THEN 0
      WHEN 'half' THEN floor(v_damage.total/2.0)::integer
      WHEN 'full' THEN v_damage.total ELSE -1 END;
    SELECT value INTO v_effect_input FROM jsonb_array_elements(p_effects)
     WHERE value->>'target_actor_id'=v_target_id;
    IF v_effect_input IS NULL
       OR (SELECT count(*) FROM jsonb_array_elements(p_effects)
            WHERE value->>'target_actor_id'=v_target_id)<>1
       OR (SELECT count(*) FROM jsonb_object_keys(v_effect_input))<>4
       OR v_effect_input->>'effect_id' IS DISTINCT FROM v_effect->>'effect_id'
       OR v_effect_input->>'damage_type' IS DISTINCT FROM v_effect->'damage'->>'type'
       OR coalesce(v_effect_input->>'amount','') !~ '^[0-9]{1,5}$'
       OR (v_effect_input->>'amount')::integer IS DISTINCT FROM v_expected_amount THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_AREA_TARGET_EFFECT_DRAFT_MISMATCH','target_id',v_target_id);
    END IF;

    v_name:=coalesce(v_target.display_name,v_target_id);
    v_names:=array_append(v_names,
      v_name||': '||(CASE WHEN v_save.success THEN 'başarılı' ELSE 'başarısız' END)||
      ' ('||v_save.total::text||', DC '||v_save.save_dc::text||')');
  END LOOP;

  PERFORM set_config('gm_combat.save_receipt_validated','batch',true);
  v_result:=public.gm_v5_cast_spell_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
    p_expected_character_revision,p_expected_turn_revision,p_gm_user_id,
    p_caster_member_id,p_command_id,p_operation_id,p_request_id,p_idempotency_key,
    p_request_digest,p_spell_id,p_slot_level,p_components_validated,'[]'::jsonb,p_effects
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN RETURN v_result; END IF;

  IF p_spell_id='burning_hands' AND cardinality(v_object_ids)>0 THEN
    SELECT jsonb_set(
      v_scene.scene_json,
      '{entities}',
      coalesce(jsonb_agg(
        CASE WHEN entity.value->>'id'=ANY(v_object_ids) THEN
          jsonb_set(
            entity.value,
            '{state}',
            jsonb_set(
              jsonb_set(coalesce(entity.value->'state','{}'::jsonb),
                '{burning}','true'::jsonb,true),
              '{ignitedBy}',to_jsonb('burning_hands'::text),true
            ),
            true
          )
        ELSE entity.value END
        ORDER BY entity.ordinality
      ),'[]'::jsonb),
      true
    )
    INTO v_scene_json_new
    FROM jsonb_array_elements(v_scene.scene_json->'entities')
      WITH ORDINALITY AS entity(value,ordinality);

    SELECT count(*) INTO v_ignited_object_count
      FROM jsonb_array_elements(v_scene_json_new->'entities') entity(value)
     WHERE entity.value->>'id'=ANY(v_object_ids)
       AND entity.value->'state'->>'burning'='true'
       AND entity.value->'state'->>'ignitedBy'='burning_hands';
    IF v_ignited_object_count<>cardinality(v_object_ids) THEN
      RAISE EXCEPTION 'SPELL_AREA_OBJECT_IGNITION_SCENE_WRITE_SET_INCOMPLETE';
    END IF;

    v_next_scene_revision:=v_scene.revision+1;
    v_scene_digest:=encode(sha256(convert_to(v_scene_json_new::text,'UTF8')),'hex');
    UPDATE gm_scene.room_scenes
       SET revision=v_next_scene_revision,scene_json=v_scene_json_new,
           scene_digest=v_scene_digest,updated_by=p_caster_member_id,updated_at=v_now
     WHERE room_id=p_room_id AND revision=v_scene.revision;
    IF NOT FOUND THEN RAISE EXCEPTION 'SPELL_AREA_OBJECT_IGNITION_SCENE_REVISION_RACE'; END IF;

    INSERT INTO gm_scene.scene_revision_events(
      room_id,revision,request_id,member_id,scene_digest,event_kind
    ) VALUES (
      p_room_id,v_next_scene_revision,p_request_id,p_caster_member_id,
      v_scene_digest,'scene.spell_ignition'
    );
  ELSE
    v_next_scene_revision:=v_scene.revision;
  END IF;

  v_result:=v_result||jsonb_build_object(
    'ignited_object_entity_ids',to_jsonb(v_object_ids),
    'ignited_object_count',cardinality(v_object_ids),
    'scene_revision',v_next_scene_revision
  );

  UPDATE gm_s02.spell_roll_receipts SET operation_id=p_operation_id,
    request_digest=p_request_digest,applied_at=v_now
   WHERE parent_receipt_id=p_s02_area_receipt_id
     AND operation_id IS NULL AND request_digest IS NULL AND applied_at IS NULL;
  GET DIAGNOSTICS v_row_count = ROW_COUNT;
  IF v_row_count<>cardinality(p_target_actor_ids)+1 THEN
    RAISE EXCEPTION 'S02_SPELL_AREA_RECEIPT_CONSUMPTION_ATOMICITY_FAILED';
  END IF;

  UPDATE gm_s02.receipts SET spell_cast_applied_at=v_now,
    spell_cast_operation_id=p_operation_id,spell_cast_request_digest=p_request_digest,
    spell_cast_apply_result=v_result
   WHERE id=p_s02_area_receipt_id AND spell_cast_applied_at IS NULL
     AND spell_cast_operation_id IS NULL AND spell_cast_request_digest IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_SPELL_AREA_PARENT_CONSUMPTION_RACE'; END IF;

  v_message:='Alan büyüsü kurtulma atışları · '||coalesce(nullif(array_to_string(v_names,' | '),''),'Kurtarma hedefi yok')
    ||' · Ortak hasar: '||v_damage.dice_expression||' = '||v_damage.total
    ||' '||coalesce(v_effect->'damage'->>'type','hasar')||'.';
  IF p_spell_id='burning_hands' THEN
    v_message:=v_message||' · Tutuşan nesne: '||cardinality(v_object_ids)||'.';
  END IF;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(p_room_id,(SELECT turn_no FROM public.dnd_rooms WHERE id=p_room_id),
    p_caster_member_id,'roll',v_message,'party');

  RETURN v_result||jsonb_build_object('save_receipt_id',p_s02_area_receipt_id,
    'damage_receipt_id',v_damage.receipt_id,'target_actor_ids',to_jsonb(p_target_actor_ids),
    'target_save_results',v_parent.result->'target_results','shared_damage',v_damage.total,
    'replayed',false);
END;
$fn$;


ALTER FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb) TO service_role;

CREATE OR REPLACE FUNCTION public.gm_v5_cast_spell_v1(
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_gm_user_id uuid,p_caster_member_id uuid,p_command_id uuid,p_operation_id uuid,p_request_id uuid,
  p_idempotency_key text,p_request_digest text,p_spell_id text,p_slot_level integer,
  p_components_validated boolean,p_attack_results jsonb,p_effects jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_existing gm_combat.owner_command_receipts%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_player public.dnd_players%ROWTYPE;
  v_binding record;
  v_caster_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_spell gm_combat.spell_catalog_v1%ROWTYPE;
  v_spellcasting jsonb;
  v_used_slots jsonb;
  v_created_slots jsonb;
  v_new_spellcasting jsonb;
  v_character jsonb;
  v_class text;
  v_subclass text;
  v_character_level integer;
  v_spell_level integer;
  v_spell_access boolean:=false;
  v_has_components boolean:=false;
  v_old_concentration text;
  v_new_revision bigint;
  v_post_effect_revision bigint;
  v_child_result jsonb;
  v_child_effects jsonb:='[]'::jsonb;
  v_normalized_attacks jsonb:='[]'::jsonb;
  v_attack_input jsonb;
  v_effect_input jsonb;
  v_recipe jsonb;
  v_source_recipe jsonb;
  v_trigger jsonb;
  v_attack_match jsonb;
  v_effect_id text;
  v_target_id text;
  v_attack_instance_id text;
  v_attack_index integer;
  v_natural integer;
  v_total integer;
  v_target_ac integer;
  v_spell_ability text;
  v_ability_score integer;
  v_ability_modifier integer;
  v_proficiency integer;
  v_hit boolean;
  v_critical boolean;
  v_amount integer;
  v_damage_type text;
  v_slot_total integer;
  v_slot_used integer;
  v_turn_action boolean;
  v_turn_bonus boolean;
  v_spell_event_id uuid:=gen_random_uuid();
  v_result_id uuid:=gen_random_uuid();
  v_child_command_id uuid:=gen_random_uuid();
  v_child_idempotency text;
  v_event_ids uuid[]:=ARRAY[]::uuid[];
  v_child_event_ids uuid[]:=ARRAY[]::uuid[];
  v_event_payload jsonb;
  v_receipt jsonb;
  v_effect_results jsonb:='[]'::jsonb;
  v_now timestamptz:=clock_timestamp();
  v_seen_effect_ids text[]:=ARRAY[]::text[];
  v_seen_effect_targets text[]:=ARRAY[]::text[];
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL OR p_encounter_id IS NULL
     OR p_expected_revision IS NULL OR p_expected_revision<1
     OR p_expected_character_revision IS NULL OR p_expected_character_revision<1
     OR p_expected_turn_revision IS NULL OR p_expected_turn_revision<1
     OR p_gm_user_id IS NULL OR p_caster_member_id IS NULL
     OR p_command_id IS NULL OR p_operation_id IS NULL OR p_request_id IS NULL
     OR p_idempotency_key IS NULL OR length(p_idempotency_key) NOT BETWEEN 8 AND 180
     OR p_request_digest IS NULL OR p_request_digest !~ '^sha256:[0-9a-f]{64}$'
     OR p_spell_id IS NULL OR p_spell_id !~ '^[a-z0-9]+(?:_[a-z0-9]+)*$'
     OR p_slot_level IS NULL OR p_slot_level NOT BETWEEN 0 AND 9
     OR p_components_validated IS DISTINCT FROM true
     OR jsonb_typeof(p_attack_results) IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_attack_results)>20
     OR jsonb_typeof(p_effects) IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_effects)>100 THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_INPUT_INVALID';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||p_room_id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended(
    'gm_combat:spell-cast:'||p_room_id::text||':'||p_idempotency_key,0));
  SELECT * INTO v_existing FROM gm_combat.owner_command_receipts
   WHERE room_id=p_room_id AND idempotency_key=p_idempotency_key FOR UPDATE;
  IF FOUND THEN
    IF v_existing.request_digest<>p_request_digest OR v_existing.command_id<>p_command_id
       OR v_existing.operation_id<>p_operation_id THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
        'error_code','SPELL_CAST_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN jsonb_build_object(
      'contract_version','GM_OWNER_RESULT_V1','status','duplicate',
      'request_id',p_request_id,'original_request_id',v_existing.request_id,
      'command_id',v_existing.command_id,'operation_id',v_existing.operation_id,
      'request_digest',v_existing.request_digest,'result_id',v_existing.result_id,
      'resulting_revision',v_existing.resulting_revision,
      'committed_event_ids',to_jsonb(v_existing.committed_event_ids),
      'receipt',v_existing.receipt,
      'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
        'action','query_operation','retry_after_ms',0)
    );
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id FOR UPDATE;
  IF NOT FOUND OR v_encounter.created_by IS DISTINCT FROM p_gm_user_id
     OR v_encounter.world_id IS DISTINCT FROM p_world_id
     OR v_encounter.campaign_id IS DISTINCT FROM p_campaign_id
     OR v_encounter.status IS DISTINCT FROM 'active'
     OR v_encounter.revision IS DISTINCT FROM p_expected_revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_CAST_ENCOUNTER_REVISION_MISMATCH',
      'current_revision',v_encounter.revision);
  END IF;

  SELECT * INTO v_player FROM public.dnd_players
   WHERE id=p_caster_member_id AND room_id=p_room_id AND role='player' FOR UPDATE;
  IF NOT FOUND OR jsonb_typeof(v_player.character) IS DISTINCT FROM 'object' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_CASTER_NOT_IN_ROOM');
  END IF;
  v_character:=v_player.character;

  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_caster_member_id FOR UPDATE;
  IF NOT FOUND OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_binding.revision IS DISTINCT FROM p_expected_character_revision
     OR v_binding.approved_sheet->'abilityScores' IS DISTINCT FROM v_character->'abilityScores' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_CAST_CHARACTER_APPROVAL_OR_REVISION_MISMATCH');
  END IF;

  SELECT * INTO v_caster_state FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_caster_member_id::text FOR UPDATE;
  IF NOT FOUND OR v_caster_state.actor_type<>'player'
     OR v_caster_state.source_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_CAST_COMBATANT_REVISION_MISMATCH');
  END IF;

  -- D&D 5e 2014: Rage ends concentration and prohibits spellcasting until it ends.
  -- This check lives in the atomic owner path, not the UI or S-02 receipt adapter.
  IF coalesce((v_caster_state.resource_snapshot #>> '{barbarian_rage,active}')::boolean,false) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_WHILE_RAGING');
  END IF;

  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id FOR UPDATE;
  IF NOT FOUND OR v_turn.revision IS DISTINCT FROM p_expected_turn_revision
     OR v_turn.actor_id IS DISTINCT FROM p_caster_member_id::text
     OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM p_caster_member_id::text THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_CAST_TURN_OR_REVISION_MISMATCH',
      'current_turn_revision',v_turn.revision);
  END IF;

  SELECT * INTO v_spell FROM gm_combat.spell_catalog_v1
   WHERE spell_id=p_spell_id AND status='verified' AND ruleset='dnd5e-2014';
  IF NOT FOUND THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_NOT_VERIFIED_IN_2014_CATALOG');
  END IF;
  IF v_spell.casting_time_kind NOT IN ('action','bonus_action') THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_CASTING_TIME_UNSUPPORTED');
  END IF;
  IF coalesce(v_spell.material->>'consumed','false')='true' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_CONSUMED_MATERIAL_OWNER_REQUIRED');
  END IF;

  v_spellcasting:=coalesce(v_character->'spellcasting','{}'::jsonb);
  IF jsonb_typeof(v_spellcasting) IS DISTINCT FROM 'object' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_CHARACTER_SPELLCASTING_INVALID');
  END IF;
  v_class:=coalesce(v_character->>'class',v_binding.approved_sheet->>'class','');
  v_subclass:=coalesce(v_character->>'subclass',v_binding.approved_sheet->>'subclass','');
  IF coalesce(v_character->>'level','') !~ '^[0-9]{1,2}$' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_CHARACTER_LEVEL_INVALID');
  END IF;
  v_character_level:=(v_character->>'level')::integer;
  IF v_character_level NOT BETWEEN 1 AND 20 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_CHARACTER_LEVEL_INVALID');
  END IF;
  v_spell_level:=v_spell.spell_level;
  IF (v_spell_level=0 AND p_slot_level<>0)
     OR (v_spell_level>0 AND p_slot_level<v_spell_level) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_SLOT_LEVEL_INVALID');
  END IF;

  v_spell_access:=
    (v_spell_level=0 AND (coalesce(v_spellcasting->'cantrips','[]'::jsonb) ? p_spell_id
      OR coalesce(v_spellcasting->>'raceCantrip','')=p_spell_id))
    OR (v_spell_level>0 AND (
      coalesce(v_spellcasting->'known','[]'::jsonb) ? p_spell_id
      OR coalesce(v_spellcasting->'prepared','[]'::jsonb) ? p_spell_id
      OR coalesce(v_spellcasting->'bonusPrepared','[]'::jsonb) ? p_spell_id
      OR coalesce(v_spellcasting->'magicalSecrets','[]'::jsonb) ? p_spell_id
    ));
  IF NOT v_spell_access THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_NOT_KNOWN_OR_PREPARED');
  END IF;

  v_has_components:=coalesce((v_spell.components->>'verbal')::boolean,false)
    OR coalesce((v_spell.components->>'somatic')::boolean,false)
    OR coalesce((v_spell.material->>'required')::boolean,false);
  IF v_has_components AND p_components_validated IS DISTINCT FROM true THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_COMPONENTS_NOT_VALIDATED');
  END IF;

  IF v_spell_level>0 THEN
    v_created_slots:=coalesce(v_spellcasting->'createdSlots','{}'::jsonb);
    v_used_slots:=coalesce(v_spellcasting->'usedSlots','{}'::jsonb);
    IF jsonb_typeof(v_created_slots) IS DISTINCT FROM 'object'
       OR jsonb_typeof(v_used_slots) IS DISTINCT FROM 'object'
       OR coalesce(v_used_slots->>p_slot_level::text,'0') !~ '^[0-9]{1,3}$' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_SLOT_COUNTERS_INVALID');
    END IF;
    v_slot_used:=coalesce((v_used_slots->>p_slot_level::text)::integer,0);
    v_slot_total:=gm_combat.spell_slot_total_v1(v_class,v_subclass,v_character_level,p_slot_level,v_created_slots);
    IF v_slot_total<1 OR v_slot_used>=v_slot_total THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','NO_SPELL_SLOT_AVAILABLE','slot_level',p_slot_level);
    END IF;
  END IF;

  IF v_spell.casting_time_kind='action' THEN
    IF v_turn.action_used THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ACTION_ALREADY_USED');
    END IF;
    IF v_spell_level>0 AND v_turn.bonus_action_spell_cast THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','BONUS_ACTION_SPELL_RESTRICTION');
    END IF;
  ELSE
    IF v_turn.bonus_action_used THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_BONUS_ACTION_ALREADY_USED');
    END IF;
    IF v_turn.action_spell_cast OR v_turn.leveled_spell_cast THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','BONUS_ACTION_SPELL_RESTRICTION');
    END IF;
  END IF;

  IF jsonb_typeof(v_spell.effect_recipes) IS DISTINCT FROM 'array'
     OR jsonb_array_length(v_spell.effect_recipes)<1 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_EFFECT_RECIPE_MISSING');
  END IF;
  IF p_spell_id='burning_hands' THEN
    IF jsonb_array_length(v_spell.effect_recipes)<>2
       OR (SELECT count(*) FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
            WHERE recipe.value->>'kind'='damage'
              AND recipe.value->>'effect_id'='burning_hands_cone_dexterity_save_fire_damage')<>1
       OR (SELECT count(*) FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
            WHERE recipe.value->>'kind'='object_ignition'
              AND recipe.value->>'effect_id'='burning_hands_ignite_flammable_objects')<>1 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','BURNING_HANDS_EFFECT_BUNDLE_INVALID');
    END IF;
  ELSIF EXISTS (
    SELECT 1 FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
     WHERE recipe.value->>'kind'='object_ignition'
  ) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_OBJECT_IGNITION_UNSUPPORTED');
  END IF;

  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
  LOOP
    IF v_recipe->>'kind'='object_ignition' THEN
      IF p_spell_id<>'burning_hands'
         OR v_recipe->>'effect_id'<>'burning_hands_ignite_flammable_objects'
         OR v_recipe->'target'->>'entity_type'<>'object'
         OR v_recipe->'target'->>'role'<>'affected_object'
         OR v_recipe->'target'->'area'->>'kind'<>'self'
         OR v_recipe->'target'->'area'->>'shape'<>'cone'
         OR v_recipe->'target'->'area'->'area_size'->>'unit'<>'feet'
         OR v_recipe->'target'->'area'->'area_size'->>'length'<>'15'
         OR v_recipe->'details'->>'excludes_worn_objects'<>'true'
         OR v_recipe->'details'->>'excludes_carried_objects'<>'true'
         OR v_recipe->'details'->>'ignites_flammable_objects'<>'true'
         OR v_recipe->'trigger'->>'event_type'<>'spell_cast'
         OR v_recipe->'trigger'->>'actor_role'<>'caster'
         OR v_recipe->'trigger'->>'activation'<>'automatic' THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
          'error_code','SPELL_OBJECT_IGNITION_RECIPE_INVALID');
      END IF;
      CONTINUE;
    END IF;
    IF coalesce(v_recipe->>'kind','') NOT IN ('attack','damage')
       OR coalesce(v_recipe->'target'->>'entity_type','')<>'creature'
       OR coalesce(v_recipe->'target'->>'role','') NOT IN ('selected_target','original_target','all_eligible_creatures')
       OR ((v_recipe->'target'->'area' IS NOT NULL AND v_recipe->'target'->'area'<>'null'::jsonb)
          AND current_setting('gm_combat.save_receipt_validated',true) IS DISTINCT FROM 'batch')
       OR (v_recipe->'target'->>'role'='all_eligible_creatures'
          AND current_setting('gm_combat.save_receipt_validated',true) IS DISTINCT FROM 'batch')
       OR (v_recipe->'save' IS NOT NULL AND v_recipe->'save'<>'null'::jsonb AND current_setting('gm_combat.save_receipt_validated',true) IS DISTINCT FROM 'on')
       OR (v_recipe->'details' IS NOT NULL AND v_recipe->'details'<>'null'::jsonb
          AND v_recipe->'details'<>'{}'::jsonb)
       OR v_recipe->'trigger' IS NULL THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_EFFECT_HANDLER_UNSUPPORTED','effect_id',v_recipe->>'effect_id',
        'effect_kind',v_recipe->>'kind');
    END IF;
    IF v_recipe->>'kind'='attack'
       AND (v_recipe->'trigger'->>'event_type'<>'spell_cast'
         OR v_recipe->'target'->>'role'<>'selected_target'
         OR coalesce(v_recipe->'target'->'count'->>'minimum','0')<>'1'
         OR coalesce(v_recipe->'target'->'count'->>'maximum','0')<>'1'
         OR jsonb_typeof(v_recipe->'attack') IS DISTINCT FROM 'object'
         OR coalesce((v_recipe->'attack'->>'attacks_per_cast')::integer,1)<>1
         OR (v_recipe->'scaling' IS NOT NULL AND v_recipe->'scaling'<>'null'::jsonb
            AND jsonb_typeof(v_recipe->'scaling')<>'array')
         OR coalesce(jsonb_array_length(CASE WHEN jsonb_typeof(v_recipe->'scaling')='array'
             THEN v_recipe->'scaling' ELSE '[]'::jsonb END),0)>0) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_ATTACK_RECIPE_UNSUPPORTED','effect_id',v_recipe->>'effect_id');
    END IF;
    IF v_recipe->>'kind'='damage' AND v_recipe->'trigger'->>'event_type' NOT IN ('spell_cast','attack_resolved') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_DAMAGE_TRIGGER_UNSUPPORTED','effect_id',v_recipe->>'effect_id');
    END IF;
  END LOOP;

  v_spell_ability:=lower(coalesce(nullif(v_spellcasting->>'castingAbility',''),
    CASE v_class
      WHEN 'Bard' THEN 'cha' WHEN 'Cleric' THEN 'wis' WHEN 'Druid' THEN 'wis'
      WHEN 'Paladin' THEN 'cha' WHEN 'Ranger' THEN 'wis' WHEN 'Sorcerer' THEN 'cha'
      WHEN 'Warlock' THEN 'cha' WHEN 'Wizard' THEN 'int'
      WHEN 'Fighter' THEN CASE WHEN v_subclass='eldritch_knight' THEN 'int' ELSE NULL END
      WHEN 'Rogue' THEN CASE WHEN v_subclass='arcane_trickster' THEN 'int' ELSE NULL END
      ELSE NULL END));
  IF v_spell_ability IS NOT NULL AND v_spell_ability NOT IN ('str','dex','con','int','wis','cha') THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CASTING_ABILITY_INVALID');
  END IF;
  v_proficiency:=2+floor((v_character_level-1)::numeric/4)::integer;

  FOR v_attack_input IN SELECT value FROM jsonb_array_elements(p_attack_results)
  LOOP
    IF jsonb_typeof(v_attack_input) IS DISTINCT FROM 'object'
       OR (SELECT count(*) FROM jsonb_object_keys(v_attack_input))<>5
       OR NOT (v_attack_input ?& ARRAY['effect_id','attack_instance_id','target_actor_id','natural','total']) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_RESULT_INVALID');
    END IF;
    v_effect_id:=v_attack_input->>'effect_id';
    v_attack_instance_id:=v_attack_input->>'attack_instance_id';
    v_target_id:=v_attack_input->>'target_actor_id';
    IF v_effect_id IS NULL OR v_attack_instance_id IS NULL OR v_target_id IS NULL
       OR coalesce(v_attack_input->>'natural','') !~ '^[0-9]{1,2}$'
       OR coalesce(v_attack_input->>'total','') !~ '^[0-9]{1,5}$' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_RESULT_INVALID');
    END IF;
    v_natural:=(v_attack_input->>'natural')::integer;
    v_total:=(v_attack_input->>'total')::integer;
    IF v_natural NOT BETWEEN 1 AND 20 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_NATURAL_INVALID');
    END IF;
    SELECT value INTO v_source_recipe FROM jsonb_array_elements(v_spell.effect_recipes)
      WHERE value->>'effect_id'=v_effect_id AND value->>'kind'='attack';
    IF v_source_recipe IS NULL OR v_source_recipe->'trigger'->>'event_type'<>'spell_cast'
       OR v_source_recipe->'target'->>'role'<>'selected_target' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_SOURCE_EFFECT_INVALID');
    END IF;
    IF v_attack_instance_id IS DISTINCT FROM v_effect_id||':attack:1'
       OR EXISTS(SELECT 1 FROM jsonb_array_elements(v_normalized_attacks) a(value)
          WHERE a.value->>'effect_id'=v_effect_id
             OR a.value->>'attack_instance_id'=v_attack_instance_id) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_INSTANCE_ID_INVALID');
    END IF;
    v_attack_index:=substring(v_attack_instance_id from length(v_effect_id)+9)::integer;
    SELECT * INTO v_target_state FROM gm_combat.combatant_states
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_target_id FOR SHARE;
    IF NOT FOUND OR v_target_state.actor_type NOT IN ('player','npc') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_TARGET_NOT_IN_ENCOUNTER');
    END IF;
    v_target_ac:=v_target_state.armor_class;
    IF v_spell_ability IS NULL
       OR coalesce(v_binding.approved_sheet->'abilityScores'->>v_spell_ability,'') !~ '^[0-9]{1,2}$' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_ATTACK_ABILITY_UNAVAILABLE');
    END IF;
    v_ability_score:=(v_binding.approved_sheet->'abilityScores'->>v_spell_ability)::integer;
    IF v_ability_score NOT BETWEEN 3 AND 30 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_ABILITY_SCORE_INVALID');
    END IF;
    v_ability_modifier:=floor((v_ability_score-10)::numeric/2)::integer;
    IF v_total<>v_natural+v_ability_modifier+v_proficiency THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_TOTAL_MISMATCH');
    END IF;
    v_hit:=v_natural<>1 AND (v_natural=20 OR v_total>=v_target_ac);
    v_critical:=v_natural=20;
    v_normalized_attacks:=v_normalized_attacks||jsonb_build_array(jsonb_build_object(
      'effect_id',v_effect_id,'attack_instance_id',v_attack_instance_id,'target_actor_id',v_target_id,
      'natural',v_natural,'total',v_total,'target_ac',v_target_ac,
      'outcome',CASE WHEN v_hit THEN 'hit' ELSE 'miss' END,'critical',v_critical,
      'ability',v_spell_ability,'ability_modifier',v_ability_modifier,'proficiency_bonus',v_proficiency,
      'roll_authority','gm_attested'
    ));
  END LOOP;

  -- Every immediate attack recipe must have exactly one GM-attested first attack.
  -- This v1 cast owner rejects scaled/multi-beam recipes rather than accepting
  -- missing or extra attack results.
  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
    WHERE value->>'kind'='attack' AND value->'trigger'->>'event_type'='spell_cast'
  LOOP
    IF (SELECT count(*) FROM jsonb_array_elements(v_normalized_attacks) a(value)
         WHERE a.value->>'effect_id'=v_recipe->>'effect_id')<>1 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_RESULT_SET_INCOMPLETE','effect_id',v_recipe->>'effect_id');
    END IF;
  END LOOP;

  FOR v_effect_input IN SELECT value FROM jsonb_array_elements(p_effects)
  LOOP
    IF jsonb_typeof(v_effect_input) IS DISTINCT FROM 'object'
       OR (SELECT count(*) FROM jsonb_object_keys(v_effect_input)) NOT BETWEEN 4 AND 5
       OR NOT (v_effect_input ?& ARRAY['effect_id','target_actor_id','amount','damage_type'])
       OR coalesce(v_effect_input->>'amount','') !~ '^[0-9]{1,5}$'
       OR (v_effect_input->>'amount')::integer>99999
       OR coalesce(v_effect_input->>'damage_type','') !~ '^[a-z_]{1,24}$' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_EFFECT_DRAFT_INVALID');
    END IF;
    v_effect_id:=v_effect_input->>'effect_id';
    v_target_id:=v_effect_input->>'target_actor_id';
    v_amount:=(v_effect_input->>'amount')::integer;
    v_damage_type:=lower(v_effect_input->>'damage_type');
    SELECT value INTO v_recipe FROM jsonb_array_elements(v_spell.effect_recipes)
      WHERE value->>'effect_id'=v_effect_id;
    IF v_recipe IS NULL OR v_recipe->>'kind' NOT IN ('damage','attack')
       OR v_recipe->'damage' IS NULL OR v_recipe->'damage'='null'::jsonb
       OR lower(coalesce(v_recipe->'damage'->>'type',''))<>v_damage_type
       OR coalesce(v_recipe->'target'->>'entity_type','')<>'creature'
       OR (v_recipe->'save' IS NOT NULL AND v_recipe->'save'<>'null'::jsonb AND current_setting('gm_combat.save_receipt_validated',true) IS DISTINCT FROM 'on')
       OR (v_recipe->'target'->'area' IS NOT NULL AND v_recipe->'target'->'area'<>'null'::jsonb) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_DAMAGE_EFFECT_NOT_SUPPORTED','effect_id',v_effect_id);
    END IF;
    v_trigger:=v_recipe->'trigger';
    IF v_trigger->>'event_type'='attack_resolved' THEN
      IF v_recipe->>'kind'<>'damage'
         OR v_recipe->'target'->>'role'<>'original_target'
         OR v_trigger->>'actor_role'<>'attacker'
         OR v_trigger->>'activation'<>'automatic'
         OR v_trigger->'conditions'->>'attack_outcome'<>'hit'
         OR coalesce((v_trigger->>'consume_on_trigger')::boolean,false) IS DISTINCT FROM true
         OR NOT (v_effect_input ? 'attack_instance_id') THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
          'error_code','SPELL_ATTACK_FOLLOWUP_RECIPE_UNSUPPORTED','effect_id',v_effect_id);
      END IF;
      v_attack_instance_id:=v_effect_input->>'attack_instance_id';
      SELECT value INTO v_attack_match FROM jsonb_array_elements(v_normalized_attacks)
       WHERE value->>'attack_instance_id'=v_attack_instance_id
         AND value->>'target_actor_id'=v_target_id
         AND value->>'effect_id'=v_trigger->>'armed_by_effect_id'
         AND value->>'outcome'='hit';
      IF v_attack_match IS NULL THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
          'error_code','SPELL_DAMAGE_WITHOUT_VERIFIED_HIT','effect_id',v_effect_id);
      END IF;
    ELSIF v_trigger->>'event_type'='spell_cast' THEN
      IF current_setting('gm_combat.save_receipt_validated',true)='batch' THEN
        IF v_recipe->'save' IS NULL OR v_recipe->'save'='null'::jsonb
           OR NOT ((v_recipe->'target'->>'role'='all_eligible_creatures'
                    AND jsonb_typeof(v_recipe->'target'->'area')='object')
               OR (v_recipe->'target'->>'role'='selected_target'
                    AND v_recipe->'target'->'count'->>'unit'='creatures'
                    AND coalesce(v_recipe->'target'->'count'->>'maximum','') ~ '^[2-9][0-9]?$')) THEN
          RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
            'error_code','SPELL_AREA_SAVE_TARGET_RECIPE_UNSUPPORTED','effect_id',v_effect_id);
        END IF;
      ELSIF v_recipe->'target'->>'role'<>'selected_target'
         OR coalesce(v_recipe->'target'->'count'->>'minimum','0')<>'1'
         OR coalesce(v_recipe->'target'->'count'->>'maximum','0')<>'1' THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
          'error_code','SPELL_DIRECT_DAMAGE_TARGET_UNSUPPORTED','effect_id',v_effect_id);
      END IF;
      v_attack_instance_id:=NULL;
      IF v_recipe->>'kind'='attack' THEN
        SELECT value INTO v_attack_match FROM jsonb_array_elements(v_normalized_attacks)
         WHERE value->>'effect_id'=v_effect_id AND value->>'target_actor_id'=v_target_id
           AND value->>'outcome'='hit';
        IF v_attack_match IS NULL OR v_attack_match->>'attack_instance_id'
           IS DISTINCT FROM v_effect_input->>'attack_instance_id' THEN
          RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
            'error_code','SPELL_DAMAGE_WITHOUT_VERIFIED_HIT','effect_id',v_effect_id);
        END IF;
        v_attack_instance_id:=v_effect_input->>'attack_instance_id';
      END IF;
    ELSE
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_DAMAGE_TRIGGER_UNSUPPORTED','effect_id',v_effect_id);
    END IF;

    IF v_target_id IS NULL OR length(v_target_id) NOT BETWEEN 1 AND 100 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_DAMAGE_TARGET_INVALID');
    END IF;
    IF current_setting('gm_combat.save_receipt_validated',true)='batch' THEN
      IF (v_effect_id||':'||v_target_id)=ANY(v_seen_effect_targets) THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
          'error_code','SPELL_AREA_DUPLICATE_EFFECT_TARGET');
      END IF;
      v_seen_effect_targets:=array_append(v_seen_effect_targets,v_effect_id||':'||v_target_id);
    ELSE
      IF v_effect_id=ANY(v_seen_effect_ids) THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
          'error_code','SPELL_MULTITARGET_EFFECT_UNSUPPORTED');
      END IF;
      v_seen_effect_ids:=array_append(v_seen_effect_ids,v_effect_id);
    END IF;
    v_child_effects:=v_child_effects||jsonb_build_array(jsonb_build_object(
      'type','damage','target_actor_id',v_target_id,'source_actor_id',p_caster_member_id::text,
      'amount',v_amount,'damage_type',v_damage_type,'magical',true
    ));
    v_effect_results:=v_effect_results||jsonb_build_array(jsonb_build_object(
      'effect_id',v_effect_id,'target_actor_id',v_target_id,'amount',v_amount,
      'damage_type',v_damage_type,'attack_instance_id',v_attack_instance_id
    ));
  END LOOP;

  -- Every effect must have an implemented handler; a hit-triggered damage
  -- child cannot be silently omitted from the committed cast.
  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
  LOOP
    IF coalesce(v_recipe->>'kind','') NOT IN ('attack','damage') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_EFFECT_HANDLER_UNSUPPORTED','effect_id',v_recipe->>'effect_id',
        'effect_kind',v_recipe->>'kind');
    END IF;
    IF v_recipe->>'kind'='damage' AND v_recipe->'trigger'->>'event_type'='spell_cast'
       AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v_effect_results) x(value)
         WHERE x.value->>'effect_id'=v_recipe->>'effect_id') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_REQUIRED_DAMAGE_EFFECT_MISSING','effect_id',v_recipe->>'effect_id');
    END IF;
    IF v_recipe->>'kind'='damage' AND v_recipe->'trigger'->>'event_type'='attack_resolved'
       AND EXISTS(SELECT 1 FROM jsonb_array_elements(v_normalized_attacks) a(value)
         WHERE a.value->>'effect_id'=v_recipe->'trigger'->>'armed_by_effect_id'
           AND a.value->>'outcome'='hit')
       AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v_effect_results) x(value)
         WHERE x.value->>'effect_id'=v_recipe->>'effect_id') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_REQUIRED_DAMAGE_EFFECT_MISSING','effect_id',v_recipe->>'effect_id');
    END IF;
    IF v_recipe->>'kind'='attack' AND v_recipe->'damage' IS NOT NULL
       AND v_recipe->'damage'<>'null'::jsonb
       AND EXISTS(SELECT 1 FROM jsonb_array_elements(v_normalized_attacks) a(value)
         WHERE a.value->>'effect_id'=v_recipe->>'effect_id' AND a.value->>'outcome'='hit')
       AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v_effect_results) x(value)
         WHERE x.value->>'effect_id'=v_recipe->>'effect_id') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_REQUIRED_DAMAGE_EFFECT_MISSING','effect_id',v_recipe->>'effect_id');
    END IF;
  END LOOP;

  IF v_spell.casting_time_kind='action' THEN
    v_turn_action:=true; v_turn_bonus:=false;
  ELSE
    v_turn_action:=false; v_turn_bonus:=true;
  END IF;
  v_old_concentration:=nullif(v_spellcasting->>'concentration','');
  v_new_spellcasting:=v_spellcasting;
  IF v_spell_level>0 THEN
    v_used_slots:=jsonb_set(v_used_slots,ARRAY[p_slot_level::text],to_jsonb(v_slot_used+1),true);
    v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{usedSlots}',v_used_slots,true);
  END IF;
  IF v_spell.concentration THEN
    v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{concentration}',to_jsonb(p_spell_id),true);
    v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{concentrationStartedAt}',to_jsonb(v_now::text),true);
    v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{concentrationDurationMultiplier}','1'::jsonb,true);
  END IF;
  v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{updatedAt}',to_jsonb(v_now::text),true);
  -- The player row remains locked FOR UPDATE from the start of this operation.
  -- Preserve its complete verified JSON document, patching only spellcasting;
  -- the table guard is bypassed only by this transaction-local owner marker.
  v_character:=jsonb_set(v_character,'{spellcasting}',v_new_spellcasting,true);
  IF jsonb_typeof(v_character) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_CHARACTER_PATCH_INVALID: base_type=%, next_spellcasting_type=%, computed_type=%, spellcasting_type=%, used_slots_type=%',
      jsonb_typeof(v_player.character),jsonb_typeof(v_new_spellcasting),
      jsonb_typeof(jsonb_set(v_player.character,'{spellcasting}',v_new_spellcasting,true)),
      jsonb_typeof(v_spellcasting),jsonb_typeof(v_used_slots);
  END IF;
  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  UPDATE public.dnd_players
     SET character=v_character
   WHERE id=p_caster_member_id AND room_id=p_room_id;

  UPDATE gm_combat.turn_economy
     SET action_used=CASE WHEN v_turn_action THEN true ELSE action_used END,
         bonus_action_used=CASE WHEN v_turn_bonus THEN true ELSE bonus_action_used END,
         bonus_action_spell_cast=CASE WHEN v_turn_bonus THEN true ELSE bonus_action_spell_cast END,
         leveled_spell_cast=CASE WHEN v_spell_level>0 THEN true ELSE leveled_spell_cast END,
         action_spell_cast=CASE WHEN v_turn_action THEN true ELSE action_spell_cast END,
         revision=revision+1,updated_at=v_now
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id;

  IF jsonb_array_length(v_child_effects)>0 THEN
    v_child_idempotency:=left(p_idempotency_key,145)||':spell-effects';
    v_child_result:=public.gm_v5_apply_combat_effects_v1(
      p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,p_gm_user_id,
      v_child_command_id,p_operation_id,gen_random_uuid(),v_child_idempotency,
      p_request_digest,v_child_effects
    );
    IF v_child_result->>'status'<>'committed' THEN
      RAISE EXCEPTION 'V5_SPELL_CAST_CHILD_EFFECT_COMMIT_FAILED: %',v_child_result->>'error_code';
    END IF;
    SELECT coalesce(array_agg(value::uuid),'{}'::uuid[]) INTO v_child_event_ids
      FROM jsonb_array_elements_text(v_child_result->'committed_event_ids') e(value);
    v_post_effect_revision:=(v_child_result->>'resulting_revision')::bigint;
  ELSE
    v_post_effect_revision:=p_expected_revision;
  END IF;

  SELECT * INTO v_caster_state FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_caster_member_id::text FOR UPDATE;
  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(coalesce(resource_snapshot,'{}'::jsonb),
           '{spellcasting}',v_new_spellcasting,true),
         state_revision=state_revision+1,updated_at=v_now
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_caster_member_id::text;

  v_new_revision:=v_post_effect_revision+1;
  UPDATE gm_combat.encounters SET revision=v_new_revision,updated_at=v_now
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id;

  v_spell_event_id:=gen_random_uuid();
  v_event_payload:=jsonb_build_object(
    'operation_id',p_operation_id,'caster_member_id',p_caster_member_id,
    'spell_id',p_spell_id,'spell_name_tr',v_spell.name_tr,'spell_level',v_spell_level,
    'slot_level',p_slot_level,'slot_consumed',v_spell_level>0,
    'casting_time',v_spell.casting_time_kind,'concentration',v_spell.concentration,
    'replaced_concentration',v_old_concentration,
    'concentration_now',CASE WHEN v_spell.concentration THEN p_spell_id ELSE v_old_concentration END,
    'attack_results',v_normalized_attacks,'effects',v_effect_results,
    'component_validation','gm_attested','status','committed'
  );
  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES (
    v_spell_event_id,p_operation_id,p_command_id,p_encounter_id,p_world_id,p_campaign_id,p_room_id,
    v_new_revision,1,'combat.spell.cast',v_event_payload,'room'
  );
  INSERT INTO gm_combat.transactional_outbox(
    event_id,aggregate_id,world_id,campaign_id,room_id,aggregate_revision,topic,payload,status
  ) VALUES (
    v_spell_event_id,p_encounter_id,p_world_id,p_campaign_id,p_room_id,v_new_revision,
    'combat.spell.cast',
    jsonb_build_object('event_id',v_spell_event_id,'encounter_id',p_encounter_id,
      'aggregate_revision',v_new_revision,'event_type','combat.spell.cast','spell_cast',v_event_payload),
    'pending'
  );

  v_event_ids:=v_child_event_ids||ARRAY[v_spell_event_id];
  v_receipt:=jsonb_build_object(
    'status','committed','operation_id',p_operation_id,'spell_id',p_spell_id,
    'caster_member_id',p_caster_member_id,'spell_level',v_spell_level,'slot_level',p_slot_level,
    'slot_consumed',v_spell_level>0,'casting_time',v_spell.casting_time_kind,
    'replaced_concentration',v_old_concentration,
    'concentration',CASE WHEN v_spell.concentration THEN p_spell_id ELSE v_old_concentration END,
    'attack_results',v_normalized_attacks,'effects',v_effect_results,
    'child_effect_result',v_child_result,'resulting_revision',v_new_revision
  );
  INSERT INTO gm_combat.owner_command_receipts(
    command_id,operation_id,room_id,world_id,campaign_id,request_id,
    idempotency_key,request_digest,status,result_id,resulting_revision,
    committed_event_ids,receipt
  ) VALUES (
    p_command_id,p_operation_id,p_room_id,p_world_id,p_campaign_id,p_request_id,
    p_idempotency_key,p_request_digest,'committed',v_result_id,v_new_revision,
    v_event_ids,v_receipt
  );

  RETURN jsonb_build_object(
    'contract_version','GM_OWNER_RESULT_V1','status','committed',
    'request_id',p_request_id,'command_id',p_command_id,'operation_id',p_operation_id,
    'request_digest',p_request_digest,'result_id',v_result_id,'owner_engine','combat',
    'spell_id',p_spell_id,'slot_level',p_slot_level,'resulting_revision',v_new_revision,
    'committed_event_ids',to_jsonb(v_event_ids),'receipt',v_receipt,
    'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
      'action','query_operation','retry_after_ms',0),
    'completed_at',v_now
  );
END;
$fn$;

ALTER FUNCTION public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb) TO service_role;

NOTIFY pgrst,'reload schema';
COMMIT;
);
    v_slot_scale:=v_effect->'damage'->'per_slot_level';
    IF v_base_match IS NULL OR jsonb_typeof(v_slot_scale) IS DISTINCT FROM 'object'
       OR coalesce(v_slot_scale->>'type','')<>coalesce(v_effect->'damage'->>'type','') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_AREA_SAVE_SLOT_SCALING_INVALID');
    END IF;
    v_slot_match:=regexp_match(v_slot_scale->>'dice','^([1-9][0-9]?)d(4|6|8|10|12|20)$');
    IF v_slot_match IS NULL OR v_slot_match[2]<>v_base_match[2]
       OR p_slot_level<v_spell.spell_level THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_AREA_SAVE_SLOT_SCALING_INVALID');
    END IF;
    v_formula:=((v_base_match[1]::integer
      +(p_slot_level-v_spell.spell_level)*v_slot_match[1]::integer))::text||'d'||v_base_match[2];
  END IF;
  v_match:=regexp_match(v_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');
  IF v_match IS NULL THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_AREA_SAVE_DAMAGE_FORMULA_INVALID');
  END IF;

  SELECT * INTO v_damage FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_area_receipt_id AND room_id=p_room_id
     AND member_id=p_caster_member_id AND spell_id=p_spell_id
     AND effect_id=v_effect->>'effect_id' AND kind='damage' AND scope='effect'
     AND target_actor_id='effect:'||(v_effect->>'effect_id')
   FOR UPDATE;
  IF NOT FOUND OR v_damage.caster_member_id IS DISTINCT FROM p_caster_member_id
     OR v_damage.caster_sheet_revision IS DISTINCT FROM v_binding.revision
     OR v_damage.caster_state_revision IS DISTINCT FROM v_caster.state_revision
     OR v_damage.target_state_revision IS DISTINCT FROM v_caster.state_revision
     OR v_damage.sheet_revision IS DISTINCT FROM v_binding.revision
     OR v_damage.encounter_id IS DISTINCT FROM p_encounter_id
     OR v_damage.encounter_revision IS DISTINCT FROM p_expected_revision
     OR v_damage.critical IS DISTINCT FROM false
     OR v_damage.dice_expression IS DISTINCT FROM v_formula
     OR v_damage.total IS NULL THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_AREA_SHARED_DAMAGE_RECEIPT_INVALID');
  END IF;
  SELECT count(*),
         coalesce(sum(CASE WHEN d.value ~ '^[0-9]+$' THEN d.value::integer ELSE 0 END),0),
         coalesce(bool_and(CASE WHEN d.value ~ '^[0-9]+$'
           THEN d.value::integer BETWEEN 1 AND (v_match[2])::integer ELSE false END),false)
    INTO v_dice_count,v_dice_total,v_dice_valid
    FROM jsonb_array_elements_text(v_damage.dice) d(value);
  IF NOT v_dice_valid OR v_dice_count<>(v_match[1])::integer
     OR v_dice_total IS DISTINCT FROM v_damage.total THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_AREA_SHARED_DAMAGE_DICE_INVALID');
  END IF;

  SELECT count(*) INTO v_save_count FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_area_receipt_id AND room_id=p_room_id
     AND member_id=p_caster_member_id AND spell_id=p_spell_id
     AND effect_id=v_effect->>'effect_id' AND kind='saving_throw' AND scope='target';
  SELECT count(*) INTO v_damage_count FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_area_receipt_id AND room_id=p_room_id
     AND member_id=p_caster_member_id AND spell_id=p_spell_id
     AND effect_id=v_effect->>'effect_id' AND kind='damage' AND scope='effect';
  IF v_save_count<>cardinality(p_target_actor_ids) OR v_damage_count<>1 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_AREA_SAVE_RECEIPT_SET_INCOMPLETE');
  END IF;

  v_ability:=gm_combat.normalize_ability_2014(v_effect->'save'->>'ability');
  IF v_ability IS NULL OR v_parent.result->>'save_ability' IS DISTINCT FROM v_ability THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_AREA_SAVE_ABILITY_MISMATCH');
  END IF;

  FOR v_target_id IN SELECT value FROM unnest(p_target_actor_ids) x(value)
  LOOP
    SELECT * INTO v_save FROM gm_s02.spell_roll_receipts
     WHERE parent_receipt_id=p_s02_area_receipt_id AND room_id=p_room_id
       AND member_id=p_caster_member_id AND spell_id=p_spell_id
       AND effect_id=v_effect->>'effect_id' AND kind='saving_throw'
       AND scope='target' AND target_actor_id=v_target_id
     FOR UPDATE;
    IF NOT FOUND OR v_save.ability IS DISTINCT FROM v_ability
       OR v_save.save_dc IS DISTINCT FROM (v_parent.result->>'save_dc')::integer
       OR v_save.caster_member_id IS DISTINCT FROM p_caster_member_id
       OR v_save.caster_sheet_revision IS DISTINCT FROM v_binding.revision
       OR v_save.caster_state_revision IS DISTINCT FROM v_caster.state_revision
       OR v_save.encounter_id IS DISTINCT FROM p_encounter_id
       OR v_save.encounter_revision IS DISTINCT FROM p_expected_revision
       OR v_save.success IS NULL OR v_save.natural_roll NOT BETWEEN 1 AND 20 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_AREA_TARGET_SAVE_RECEIPT_INVALID','target_id',v_target_id);
    END IF;

    SELECT * INTO v_target FROM gm_combat.combatant_states
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_target_id
     FOR UPDATE;
    IF NOT FOUND OR v_target.actor_type NOT IN ('player','npc')
       OR v_target.state_revision IS DISTINCT FROM v_save.target_state_revision
       OR v_target.source_revision IS DISTINCT FROM v_save.sheet_revision THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
        'error_code','SPELL_AREA_TARGET_REVISION_CHANGED','target_id',v_target_id);
    END IF;
    IF v_target.actor_type='player' THEN
      SELECT * INTO v_target_player FROM public.dnd_players
       WHERE id=v_target_id::uuid AND room_id=p_room_id AND role='player' FOR SHARE;
      SELECT * INTO v_target_binding FROM gm_s02.bindings
       WHERE room_id=p_room_id AND member_id=v_target_id::uuid FOR SHARE;
      IF v_target_player.id IS NULL OR v_target_binding.member_id IS NULL
         OR v_target_binding.revision IS DISTINCT FROM v_save.sheet_revision
         OR v_target_binding.approved_revision IS DISTINCT FROM v_target_binding.revision
         OR gm_s02.character_roll_signature(v_target_player.character)
              IS DISTINCT FROM gm_s02.character_roll_signature(v_target_binding.approved_sheet) THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
          'error_code','SPELL_AREA_TARGET_PLAYER_APPROVAL_CHANGED','target_id',v_target_id);
      END IF;
    ELSE
      SELECT * INTO v_npc FROM gm_combat.npc_combat_profiles
       WHERE room_id=p_room_id AND actor_id=v_target_id
         AND revision=v_target.source_revision AND approved_at IS NOT NULL FOR SHARE;
      IF NOT FOUND OR v_target.sheet_snapshot IS DISTINCT FROM v_npc.profile THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
          'error_code','SPELL_AREA_TARGET_NPC_PROFILE_CHANGED','target_id',v_target_id);
      END IF;
    END IF;

    SELECT value INTO v_target_result FROM jsonb_array_elements(v_parent.result->'target_results')
     WHERE value->>'target_id'=v_target_id;
    IF v_target_result IS NULL
       OR v_target_result->>'receipt_id' IS DISTINCT FROM v_save.receipt_id::text
       OR v_target_result->>'ability' IS DISTINCT FROM v_save.ability
       OR (v_target_result->>'save_dc')::integer IS DISTINCT FROM v_save.save_dc
       OR (v_target_result->>'target_state_revision')::bigint IS DISTINCT FROM v_save.target_state_revision
       OR (v_target_result->>'sheet_revision')::bigint IS DISTINCT FROM v_save.sheet_revision
       OR (v_target_result->>'natural')::integer IS DISTINCT FROM v_save.natural_roll
       OR (v_target_result->>'total')::integer IS DISTINCT FROM v_save.total
       OR (v_target_result->>'success')::boolean IS DISTINCT FROM v_save.success
       OR (coalesce((v_target_result->>'auto_failure')::boolean,false)
           AND v_save.success IS DISTINCT FROM false)
       OR (NOT coalesce((v_target_result->>'auto_failure')::boolean,false)
           AND v_save.success IS DISTINCT FROM (v_save.total>=v_save.save_dc)) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_AREA_TARGET_SAVE_RESULT_BINDING_INVALID','target_id',v_target_id);
    END IF;

    v_outcome:=CASE WHEN v_save.success
      THEN v_effect->'save'->>'damage_on_success'
      ELSE v_effect->'save'->>'damage_on_failure' END;
    v_expected_amount:=CASE v_outcome WHEN 'none' THEN 0
      WHEN 'half' THEN floor(v_damage.total/2.0)::integer
      WHEN 'full' THEN v_damage.total ELSE -1 END;
    SELECT value INTO v_effect_input FROM jsonb_array_elements(p_effects)
     WHERE value->>'target_actor_id'=v_target_id;
    IF v_effect_input IS NULL
       OR (SELECT count(*) FROM jsonb_array_elements(p_effects)
            WHERE value->>'target_actor_id'=v_target_id)<>1
       OR (SELECT count(*) FROM jsonb_object_keys(v_effect_input))<>4
       OR v_effect_input->>'effect_id' IS DISTINCT FROM v_effect->>'effect_id'
       OR v_effect_input->>'damage_type' IS DISTINCT FROM v_effect->'damage'->>'type'
       OR coalesce(v_effect_input->>'amount','') !~ '^[0-9]{1,5}$'
       OR (v_effect_input->>'amount')::integer IS DISTINCT FROM v_expected_amount THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_AREA_TARGET_EFFECT_DRAFT_MISMATCH','target_id',v_target_id);
    END IF;

    v_name:=coalesce(v_target.display_name,v_target_id);
    v_names:=array_append(v_names,
      v_name||': '||(CASE WHEN v_save.success THEN 'başarılı' ELSE 'başarısız' END)||
      ' ('||v_save.total::text||', DC '||v_save.save_dc::text||')');
  END LOOP;

  PERFORM set_config('gm_combat.save_receipt_validated','batch',true);
  v_result:=public.gm_v5_cast_spell_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
    p_expected_character_revision,p_expected_turn_revision,p_gm_user_id,
    p_caster_member_id,p_command_id,p_operation_id,p_request_id,p_idempotency_key,
    p_request_digest,p_spell_id,p_slot_level,p_components_validated,'[]'::jsonb,p_effects
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN RETURN v_result; END IF;

  IF p_spell_id='burning_hands' AND cardinality(v_object_ids)>0 THEN
    SELECT jsonb_set(
      v_scene.scene_json,
      '{entities}',
      coalesce(jsonb_agg(
        CASE WHEN entity.value->>'id'=ANY(v_object_ids) THEN
          jsonb_set(
            entity.value,
            '{state}',
            jsonb_set(
              jsonb_set(coalesce(entity.value->'state','{}'::jsonb),
                '{burning}','true'::jsonb,true),
              '{ignitedBy}',to_jsonb('burning_hands'::text),true
            ),
            true
          )
        ELSE entity.value END
        ORDER BY entity.ordinality
      ),'[]'::jsonb),
      true
    )
    INTO v_scene_json_new
    FROM jsonb_array_elements(v_scene.scene_json->'entities')
      WITH ORDINALITY AS entity(value,ordinality);

    SELECT count(*) INTO v_ignited_object_count
      FROM jsonb_array_elements(v_scene_json_new->'entities') entity(value)
     WHERE entity.value->>'id'=ANY(v_object_ids)
       AND entity.value->'state'->>'burning'='true'
       AND entity.value->'state'->>'ignitedBy'='burning_hands';
    IF v_ignited_object_count<>cardinality(v_object_ids) THEN
      RAISE EXCEPTION 'SPELL_AREA_OBJECT_IGNITION_SCENE_WRITE_SET_INCOMPLETE';
    END IF;

    v_next_scene_revision:=v_scene.revision+1;
    v_scene_digest:=encode(sha256(convert_to(v_scene_json_new::text,'UTF8')),'hex');
    UPDATE gm_scene.room_scenes
       SET revision=v_next_scene_revision,scene_json=v_scene_json_new,
           scene_digest=v_scene_digest,updated_by=p_caster_member_id,updated_at=v_now
     WHERE room_id=p_room_id AND revision=v_scene.revision;
    IF NOT FOUND THEN RAISE EXCEPTION 'SPELL_AREA_OBJECT_IGNITION_SCENE_REVISION_RACE'; END IF;

    INSERT INTO gm_scene.scene_revision_events(
      room_id,revision,request_id,member_id,scene_digest,event_kind
    ) VALUES (
      p_room_id,v_next_scene_revision,p_request_id,p_caster_member_id,
      v_scene_digest,'scene.spell_ignition'
    );
  ELSE
    v_next_scene_revision:=v_scene.revision;
  END IF;

  v_result:=v_result||jsonb_build_object(
    'ignited_object_entity_ids',to_jsonb(v_object_ids),
    'ignited_object_count',cardinality(v_object_ids),
    'scene_revision',v_next_scene_revision
  );

  UPDATE gm_s02.spell_roll_receipts SET operation_id=p_operation_id,
    request_digest=p_request_digest,applied_at=v_now
   WHERE parent_receipt_id=p_s02_area_receipt_id
     AND operation_id IS NULL AND request_digest IS NULL AND applied_at IS NULL;
  GET DIAGNOSTICS v_row_count = ROW_COUNT;
  IF v_row_count<>cardinality(p_target_actor_ids)+1 THEN
    RAISE EXCEPTION 'S02_SPELL_AREA_RECEIPT_CONSUMPTION_ATOMICITY_FAILED';
  END IF;

  UPDATE gm_s02.receipts SET spell_cast_applied_at=v_now,
    spell_cast_operation_id=p_operation_id,spell_cast_request_digest=p_request_digest,
    spell_cast_apply_result=v_result
   WHERE id=p_s02_area_receipt_id AND spell_cast_applied_at IS NULL
     AND spell_cast_operation_id IS NULL AND spell_cast_request_digest IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_SPELL_AREA_PARENT_CONSUMPTION_RACE'; END IF;

  v_message:='Alan büyüsü kurtulma atışları · '||coalesce(nullif(array_to_string(v_names,' | '),''),'Kurtarma hedefi yok')
    ||' · Ortak hasar: '||v_damage.dice_expression||' = '||v_damage.total
    ||' '||coalesce(v_effect->'damage'->>'type','hasar')||'.';
  IF p_spell_id='burning_hands' THEN
    v_message:=v_message||' · Tutuşan nesne: '||cardinality(v_object_ids)||'.';
  END IF;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(p_room_id,(SELECT turn_no FROM public.dnd_rooms WHERE id=p_room_id),
    p_caster_member_id,'roll',v_message,'party');

  RETURN v_result||jsonb_build_object('save_receipt_id',p_s02_area_receipt_id,
    'damage_receipt_id',v_damage.receipt_id,'target_actor_ids',to_jsonb(p_target_actor_ids),
    'target_save_results',v_parent.result->'target_results','shared_damage',v_damage.total,
    'replayed',false);
END;
$fn$;


ALTER FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb) TO service_role;

CREATE OR REPLACE FUNCTION public.gm_v5_cast_spell_v1(
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_gm_user_id uuid,p_caster_member_id uuid,p_command_id uuid,p_operation_id uuid,p_request_id uuid,
  p_idempotency_key text,p_request_digest text,p_spell_id text,p_slot_level integer,
  p_components_validated boolean,p_attack_results jsonb,p_effects jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_existing gm_combat.owner_command_receipts%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_player public.dnd_players%ROWTYPE;
  v_binding record;
  v_caster_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_spell gm_combat.spell_catalog_v1%ROWTYPE;
  v_spellcasting jsonb;
  v_used_slots jsonb;
  v_created_slots jsonb;
  v_new_spellcasting jsonb;
  v_character jsonb;
  v_class text;
  v_subclass text;
  v_character_level integer;
  v_spell_level integer;
  v_spell_access boolean:=false;
  v_has_components boolean:=false;
  v_old_concentration text;
  v_new_revision bigint;
  v_post_effect_revision bigint;
  v_child_result jsonb;
  v_child_effects jsonb:='[]'::jsonb;
  v_normalized_attacks jsonb:='[]'::jsonb;
  v_attack_input jsonb;
  v_effect_input jsonb;
  v_recipe jsonb;
  v_source_recipe jsonb;
  v_trigger jsonb;
  v_attack_match jsonb;
  v_effect_id text;
  v_target_id text;
  v_attack_instance_id text;
  v_attack_index integer;
  v_natural integer;
  v_total integer;
  v_target_ac integer;
  v_spell_ability text;
  v_ability_score integer;
  v_ability_modifier integer;
  v_proficiency integer;
  v_hit boolean;
  v_critical boolean;
  v_amount integer;
  v_damage_type text;
  v_slot_total integer;
  v_slot_used integer;
  v_turn_action boolean;
  v_turn_bonus boolean;
  v_spell_event_id uuid:=gen_random_uuid();
  v_result_id uuid:=gen_random_uuid();
  v_child_command_id uuid:=gen_random_uuid();
  v_child_idempotency text;
  v_event_ids uuid[]:=ARRAY[]::uuid[];
  v_child_event_ids uuid[]:=ARRAY[]::uuid[];
  v_event_payload jsonb;
  v_receipt jsonb;
  v_effect_results jsonb:='[]'::jsonb;
  v_now timestamptz:=clock_timestamp();
  v_seen_effect_ids text[]:=ARRAY[]::text[];
  v_seen_effect_targets text[]:=ARRAY[]::text[];
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL OR p_encounter_id IS NULL
     OR p_expected_revision IS NULL OR p_expected_revision<1
     OR p_expected_character_revision IS NULL OR p_expected_character_revision<1
     OR p_expected_turn_revision IS NULL OR p_expected_turn_revision<1
     OR p_gm_user_id IS NULL OR p_caster_member_id IS NULL
     OR p_command_id IS NULL OR p_operation_id IS NULL OR p_request_id IS NULL
     OR p_idempotency_key IS NULL OR length(p_idempotency_key) NOT BETWEEN 8 AND 180
     OR p_request_digest IS NULL OR p_request_digest !~ '^sha256:[0-9a-f]{64}$'
     OR p_spell_id IS NULL OR p_spell_id !~ '^[a-z0-9]+(?:_[a-z0-9]+)*$'
     OR p_slot_level IS NULL OR p_slot_level NOT BETWEEN 0 AND 9
     OR p_components_validated IS DISTINCT FROM true
     OR jsonb_typeof(p_attack_results) IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_attack_results)>20
     OR jsonb_typeof(p_effects) IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_effects)>100 THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_INPUT_INVALID';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||p_room_id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended(
    'gm_combat:spell-cast:'||p_room_id::text||':'||p_idempotency_key,0));
  SELECT * INTO v_existing FROM gm_combat.owner_command_receipts
   WHERE room_id=p_room_id AND idempotency_key=p_idempotency_key FOR UPDATE;
  IF FOUND THEN
    IF v_existing.request_digest<>p_request_digest OR v_existing.command_id<>p_command_id
       OR v_existing.operation_id<>p_operation_id THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
        'error_code','SPELL_CAST_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN jsonb_build_object(
      'contract_version','GM_OWNER_RESULT_V1','status','duplicate',
      'request_id',p_request_id,'original_request_id',v_existing.request_id,
      'command_id',v_existing.command_id,'operation_id',v_existing.operation_id,
      'request_digest',v_existing.request_digest,'result_id',v_existing.result_id,
      'resulting_revision',v_existing.resulting_revision,
      'committed_event_ids',to_jsonb(v_existing.committed_event_ids),
      'receipt',v_existing.receipt,
      'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
        'action','query_operation','retry_after_ms',0)
    );
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id FOR UPDATE;
  IF NOT FOUND OR v_encounter.created_by IS DISTINCT FROM p_gm_user_id
     OR v_encounter.world_id IS DISTINCT FROM p_world_id
     OR v_encounter.campaign_id IS DISTINCT FROM p_campaign_id
     OR v_encounter.status IS DISTINCT FROM 'active'
     OR v_encounter.revision IS DISTINCT FROM p_expected_revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_CAST_ENCOUNTER_REVISION_MISMATCH',
      'current_revision',v_encounter.revision);
  END IF;

  SELECT * INTO v_player FROM public.dnd_players
   WHERE id=p_caster_member_id AND room_id=p_room_id AND role='player' FOR UPDATE;
  IF NOT FOUND OR jsonb_typeof(v_player.character) IS DISTINCT FROM 'object' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_CASTER_NOT_IN_ROOM');
  END IF;
  v_character:=v_player.character;

  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_caster_member_id FOR UPDATE;
  IF NOT FOUND OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_binding.revision IS DISTINCT FROM p_expected_character_revision
     OR v_binding.approved_sheet->'abilityScores' IS DISTINCT FROM v_character->'abilityScores' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_CAST_CHARACTER_APPROVAL_OR_REVISION_MISMATCH');
  END IF;

  SELECT * INTO v_caster_state FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_caster_member_id::text FOR UPDATE;
  IF NOT FOUND OR v_caster_state.actor_type<>'player'
     OR v_caster_state.source_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_CAST_COMBATANT_REVISION_MISMATCH');
  END IF;

  -- D&D 5e 2014: Rage ends concentration and prohibits spellcasting until it ends.
  -- This check lives in the atomic owner path, not the UI or S-02 receipt adapter.
  IF coalesce((v_caster_state.resource_snapshot #>> '{barbarian_rage,active}')::boolean,false) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_WHILE_RAGING');
  END IF;

  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id FOR UPDATE;
  IF NOT FOUND OR v_turn.revision IS DISTINCT FROM p_expected_turn_revision
     OR v_turn.actor_id IS DISTINCT FROM p_caster_member_id::text
     OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM p_caster_member_id::text THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_CAST_TURN_OR_REVISION_MISMATCH',
      'current_turn_revision',v_turn.revision);
  END IF;

  SELECT * INTO v_spell FROM gm_combat.spell_catalog_v1
   WHERE spell_id=p_spell_id AND status='verified' AND ruleset='dnd5e-2014';
  IF NOT FOUND THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_NOT_VERIFIED_IN_2014_CATALOG');
  END IF;
  IF v_spell.casting_time_kind NOT IN ('action','bonus_action') THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_CASTING_TIME_UNSUPPORTED');
  END IF;
  IF coalesce(v_spell.material->>'consumed','false')='true' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_CONSUMED_MATERIAL_OWNER_REQUIRED');
  END IF;

  v_spellcasting:=coalesce(v_character->'spellcasting','{}'::jsonb);
  IF jsonb_typeof(v_spellcasting) IS DISTINCT FROM 'object' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_CHARACTER_SPELLCASTING_INVALID');
  END IF;
  v_class:=coalesce(v_character->>'class',v_binding.approved_sheet->>'class','');
  v_subclass:=coalesce(v_character->>'subclass',v_binding.approved_sheet->>'subclass','');
  IF coalesce(v_character->>'level','') !~ '^[0-9]{1,2}$' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_CHARACTER_LEVEL_INVALID');
  END IF;
  v_character_level:=(v_character->>'level')::integer;
  IF v_character_level NOT BETWEEN 1 AND 20 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_CHARACTER_LEVEL_INVALID');
  END IF;
  v_spell_level:=v_spell.spell_level;
  IF (v_spell_level=0 AND p_slot_level<>0)
     OR (v_spell_level>0 AND p_slot_level<v_spell_level) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_SLOT_LEVEL_INVALID');
  END IF;

  v_spell_access:=
    (v_spell_level=0 AND (coalesce(v_spellcasting->'cantrips','[]'::jsonb) ? p_spell_id
      OR coalesce(v_spellcasting->>'raceCantrip','')=p_spell_id))
    OR (v_spell_level>0 AND (
      coalesce(v_spellcasting->'known','[]'::jsonb) ? p_spell_id
      OR coalesce(v_spellcasting->'prepared','[]'::jsonb) ? p_spell_id
      OR coalesce(v_spellcasting->'bonusPrepared','[]'::jsonb) ? p_spell_id
      OR coalesce(v_spellcasting->'magicalSecrets','[]'::jsonb) ? p_spell_id
    ));
  IF NOT v_spell_access THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_NOT_KNOWN_OR_PREPARED');
  END IF;

  v_has_components:=coalesce((v_spell.components->>'verbal')::boolean,false)
    OR coalesce((v_spell.components->>'somatic')::boolean,false)
    OR coalesce((v_spell.material->>'required')::boolean,false);
  IF v_has_components AND p_components_validated IS DISTINCT FROM true THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_COMPONENTS_NOT_VALIDATED');
  END IF;

  IF v_spell_level>0 THEN
    v_created_slots:=coalesce(v_spellcasting->'createdSlots','{}'::jsonb);
    v_used_slots:=coalesce(v_spellcasting->'usedSlots','{}'::jsonb);
    IF jsonb_typeof(v_created_slots) IS DISTINCT FROM 'object'
       OR jsonb_typeof(v_used_slots) IS DISTINCT FROM 'object'
       OR coalesce(v_used_slots->>p_slot_level::text,'0') !~ '^[0-9]{1,3}$' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_SLOT_COUNTERS_INVALID');
    END IF;
    v_slot_used:=coalesce((v_used_slots->>p_slot_level::text)::integer,0);
    v_slot_total:=gm_combat.spell_slot_total_v1(v_class,v_subclass,v_character_level,p_slot_level,v_created_slots);
    IF v_slot_total<1 OR v_slot_used>=v_slot_total THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','NO_SPELL_SLOT_AVAILABLE','slot_level',p_slot_level);
    END IF;
  END IF;

  IF v_spell.casting_time_kind='action' THEN
    IF v_turn.action_used THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ACTION_ALREADY_USED');
    END IF;
    IF v_spell_level>0 AND v_turn.bonus_action_spell_cast THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','BONUS_ACTION_SPELL_RESTRICTION');
    END IF;
  ELSE
    IF v_turn.bonus_action_used THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_BONUS_ACTION_ALREADY_USED');
    END IF;
    IF v_turn.action_spell_cast OR v_turn.leveled_spell_cast THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','BONUS_ACTION_SPELL_RESTRICTION');
    END IF;
  END IF;

  IF jsonb_typeof(v_spell.effect_recipes) IS DISTINCT FROM 'array'
     OR jsonb_array_length(v_spell.effect_recipes)<1 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_EFFECT_RECIPE_MISSING');
  END IF;
  IF p_spell_id='burning_hands' THEN
    IF jsonb_array_length(v_spell.effect_recipes)<>2
       OR (SELECT count(*) FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
            WHERE recipe.value->>'kind'='damage'
              AND recipe.value->>'effect_id'='burning_hands_cone_dexterity_save_fire_damage')<>1
       OR (SELECT count(*) FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
            WHERE recipe.value->>'kind'='object_ignition'
              AND recipe.value->>'effect_id'='burning_hands_ignite_flammable_objects')<>1 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','BURNING_HANDS_EFFECT_BUNDLE_INVALID');
    END IF;
  ELSIF EXISTS (
    SELECT 1 FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
     WHERE recipe.value->>'kind'='object_ignition'
  ) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_OBJECT_IGNITION_UNSUPPORTED');
  END IF;

  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
  LOOP
    IF v_recipe->>'kind'='object_ignition' THEN
      IF p_spell_id<>'burning_hands'
         OR v_recipe->>'effect_id'<>'burning_hands_ignite_flammable_objects'
         OR v_recipe->'target'->>'entity_type'<>'object'
         OR v_recipe->'target'->>'role'<>'affected_object'
         OR v_recipe->'target'->'area'->>'kind'<>'self'
         OR v_recipe->'target'->'area'->>'shape'<>'cone'
         OR v_recipe->'target'->'area'->'area_size'->>'unit'<>'feet'
         OR v_recipe->'target'->'area'->'area_size'->>'length'<>'15'
         OR v_recipe->'details'->>'excludes_worn_objects'<>'true'
         OR v_recipe->'details'->>'excludes_carried_objects'<>'true'
         OR v_recipe->'details'->>'ignites_flammable_objects'<>'true'
         OR v_recipe->'trigger'->>'event_type'<>'spell_cast'
         OR v_recipe->'trigger'->>'actor_role'<>'caster'
         OR v_recipe->'trigger'->>'activation'<>'automatic' THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
          'error_code','SPELL_OBJECT_IGNITION_RECIPE_INVALID');
      END IF;
      CONTINUE;
    END IF;
    IF coalesce(v_recipe->>'kind','') NOT IN ('attack','damage')
       OR coalesce(v_recipe->'target'->>'entity_type','')<>'creature'
       OR coalesce(v_recipe->'target'->>'role','') NOT IN ('selected_target','original_target','all_eligible_creatures')
       OR ((v_recipe->'target'->'area' IS NOT NULL AND v_recipe->'target'->'area'<>'null'::jsonb)
          AND current_setting('gm_combat.save_receipt_validated',true) IS DISTINCT FROM 'batch')
       OR (v_recipe->'target'->>'role'='all_eligible_creatures'
          AND current_setting('gm_combat.save_receipt_validated',true) IS DISTINCT FROM 'batch')
       OR (v_recipe->'save' IS NOT NULL AND v_recipe->'save'<>'null'::jsonb AND current_setting('gm_combat.save_receipt_validated',true) IS DISTINCT FROM 'on')
       OR (v_recipe->'details' IS NOT NULL AND v_recipe->'details'<>'null'::jsonb
          AND v_recipe->'details'<>'{}'::jsonb)
       OR v_recipe->'trigger' IS NULL THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_EFFECT_HANDLER_UNSUPPORTED','effect_id',v_recipe->>'effect_id',
        'effect_kind',v_recipe->>'kind');
    END IF;
    IF v_recipe->>'kind'='attack'
       AND (v_recipe->'trigger'->>'event_type'<>'spell_cast'
         OR v_recipe->'target'->>'role'<>'selected_target'
         OR coalesce(v_recipe->'target'->'count'->>'minimum','0')<>'1'
         OR coalesce(v_recipe->'target'->'count'->>'maximum','0')<>'1'
         OR jsonb_typeof(v_recipe->'attack') IS DISTINCT FROM 'object'
         OR coalesce((v_recipe->'attack'->>'attacks_per_cast')::integer,1)<>1
         OR (v_recipe->'scaling' IS NOT NULL AND v_recipe->'scaling'<>'null'::jsonb
            AND jsonb_typeof(v_recipe->'scaling')<>'array')
         OR coalesce(jsonb_array_length(CASE WHEN jsonb_typeof(v_recipe->'scaling')='array'
             THEN v_recipe->'scaling' ELSE '[]'::jsonb END),0)>0) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_ATTACK_RECIPE_UNSUPPORTED','effect_id',v_recipe->>'effect_id');
    END IF;
    IF v_recipe->>'kind'='damage' AND v_recipe->'trigger'->>'event_type' NOT IN ('spell_cast','attack_resolved') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_DAMAGE_TRIGGER_UNSUPPORTED','effect_id',v_recipe->>'effect_id');
    END IF;
  END LOOP;

  v_spell_ability:=lower(coalesce(nullif(v_spellcasting->>'castingAbility',''),
    CASE v_class
      WHEN 'Bard' THEN 'cha' WHEN 'Cleric' THEN 'wis' WHEN 'Druid' THEN 'wis'
      WHEN 'Paladin' THEN 'cha' WHEN 'Ranger' THEN 'wis' WHEN 'Sorcerer' THEN 'cha'
      WHEN 'Warlock' THEN 'cha' WHEN 'Wizard' THEN 'int'
      WHEN 'Fighter' THEN CASE WHEN v_subclass='eldritch_knight' THEN 'int' ELSE NULL END
      WHEN 'Rogue' THEN CASE WHEN v_subclass='arcane_trickster' THEN 'int' ELSE NULL END
      ELSE NULL END));
  IF v_spell_ability IS NOT NULL AND v_spell_ability NOT IN ('str','dex','con','int','wis','cha') THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CASTING_ABILITY_INVALID');
  END IF;
  v_proficiency:=2+floor((v_character_level-1)::numeric/4)::integer;

  FOR v_attack_input IN SELECT value FROM jsonb_array_elements(p_attack_results)
  LOOP
    IF jsonb_typeof(v_attack_input) IS DISTINCT FROM 'object'
       OR (SELECT count(*) FROM jsonb_object_keys(v_attack_input))<>5
       OR NOT (v_attack_input ?& ARRAY['effect_id','attack_instance_id','target_actor_id','natural','total']) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_RESULT_INVALID');
    END IF;
    v_effect_id:=v_attack_input->>'effect_id';
    v_attack_instance_id:=v_attack_input->>'attack_instance_id';
    v_target_id:=v_attack_input->>'target_actor_id';
    IF v_effect_id IS NULL OR v_attack_instance_id IS NULL OR v_target_id IS NULL
       OR coalesce(v_attack_input->>'natural','') !~ '^[0-9]{1,2}$'
       OR coalesce(v_attack_input->>'total','') !~ '^[0-9]{1,5}$' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_RESULT_INVALID');
    END IF;
    v_natural:=(v_attack_input->>'natural')::integer;
    v_total:=(v_attack_input->>'total')::integer;
    IF v_natural NOT BETWEEN 1 AND 20 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_NATURAL_INVALID');
    END IF;
    SELECT value INTO v_source_recipe FROM jsonb_array_elements(v_spell.effect_recipes)
      WHERE value->>'effect_id'=v_effect_id AND value->>'kind'='attack';
    IF v_source_recipe IS NULL OR v_source_recipe->'trigger'->>'event_type'<>'spell_cast'
       OR v_source_recipe->'target'->>'role'<>'selected_target' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_SOURCE_EFFECT_INVALID');
    END IF;
    IF v_attack_instance_id IS DISTINCT FROM v_effect_id||':attack:1'
       OR EXISTS(SELECT 1 FROM jsonb_array_elements(v_normalized_attacks) a(value)
          WHERE a.value->>'effect_id'=v_effect_id
             OR a.value->>'attack_instance_id'=v_attack_instance_id) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_INSTANCE_ID_INVALID');
    END IF;
    v_attack_index:=substring(v_attack_instance_id from length(v_effect_id)+9)::integer;
    SELECT * INTO v_target_state FROM gm_combat.combatant_states
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_target_id FOR SHARE;
    IF NOT FOUND OR v_target_state.actor_type NOT IN ('player','npc') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_TARGET_NOT_IN_ENCOUNTER');
    END IF;
    v_target_ac:=v_target_state.armor_class;
    IF v_spell_ability IS NULL
       OR coalesce(v_binding.approved_sheet->'abilityScores'->>v_spell_ability,'') !~ '^[0-9]{1,2}$' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_ATTACK_ABILITY_UNAVAILABLE');
    END IF;
    v_ability_score:=(v_binding.approved_sheet->'abilityScores'->>v_spell_ability)::integer;
    IF v_ability_score NOT BETWEEN 3 AND 30 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_ABILITY_SCORE_INVALID');
    END IF;
    v_ability_modifier:=floor((v_ability_score-10)::numeric/2)::integer;
    IF v_total<>v_natural+v_ability_modifier+v_proficiency THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_TOTAL_MISMATCH');
    END IF;
    v_hit:=v_natural<>1 AND (v_natural=20 OR v_total>=v_target_ac);
    v_critical:=v_natural=20;
    v_normalized_attacks:=v_normalized_attacks||jsonb_build_array(jsonb_build_object(
      'effect_id',v_effect_id,'attack_instance_id',v_attack_instance_id,'target_actor_id',v_target_id,
      'natural',v_natural,'total',v_total,'target_ac',v_target_ac,
      'outcome',CASE WHEN v_hit THEN 'hit' ELSE 'miss' END,'critical',v_critical,
      'ability',v_spell_ability,'ability_modifier',v_ability_modifier,'proficiency_bonus',v_proficiency,
      'roll_authority','gm_attested'
    ));
  END LOOP;

  -- Every immediate attack recipe must have exactly one GM-attested first attack.
  -- This v1 cast owner rejects scaled/multi-beam recipes rather than accepting
  -- missing or extra attack results.
  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
    WHERE value->>'kind'='attack' AND value->'trigger'->>'event_type'='spell_cast'
  LOOP
    IF (SELECT count(*) FROM jsonb_array_elements(v_normalized_attacks) a(value)
         WHERE a.value->>'effect_id'=v_recipe->>'effect_id')<>1 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_RESULT_SET_INCOMPLETE','effect_id',v_recipe->>'effect_id');
    END IF;
  END LOOP;

  FOR v_effect_input IN SELECT value FROM jsonb_array_elements(p_effects)
  LOOP
    IF jsonb_typeof(v_effect_input) IS DISTINCT FROM 'object'
       OR (SELECT count(*) FROM jsonb_object_keys(v_effect_input)) NOT BETWEEN 4 AND 5
       OR NOT (v_effect_input ?& ARRAY['effect_id','target_actor_id','amount','damage_type'])
       OR coalesce(v_effect_input->>'amount','') !~ '^[0-9]{1,5}$'
       OR (v_effect_input->>'amount')::integer>99999
       OR coalesce(v_effect_input->>'damage_type','') !~ '^[a-z_]{1,24}$' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_EFFECT_DRAFT_INVALID');
    END IF;
    v_effect_id:=v_effect_input->>'effect_id';
    v_target_id:=v_effect_input->>'target_actor_id';
    v_amount:=(v_effect_input->>'amount')::integer;
    v_damage_type:=lower(v_effect_input->>'damage_type');
    SELECT value INTO v_recipe FROM jsonb_array_elements(v_spell.effect_recipes)
      WHERE value->>'effect_id'=v_effect_id;
    IF v_recipe IS NULL OR v_recipe->>'kind' NOT IN ('damage','attack')
       OR v_recipe->'damage' IS NULL OR v_recipe->'damage'='null'::jsonb
       OR lower(coalesce(v_recipe->'damage'->>'type',''))<>v_damage_type
       OR coalesce(v_recipe->'target'->>'entity_type','')<>'creature'
       OR (v_recipe->'save' IS NOT NULL AND v_recipe->'save'<>'null'::jsonb AND current_setting('gm_combat.save_receipt_validated',true) IS DISTINCT FROM 'on')
       OR (v_recipe->'target'->'area' IS NOT NULL AND v_recipe->'target'->'area'<>'null'::jsonb) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_DAMAGE_EFFECT_NOT_SUPPORTED','effect_id',v_effect_id);
    END IF;
    v_trigger:=v_recipe->'trigger';
    IF v_trigger->>'event_type'='attack_resolved' THEN
      IF v_recipe->>'kind'<>'damage'
         OR v_recipe->'target'->>'role'<>'original_target'
         OR v_trigger->>'actor_role'<>'attacker'
         OR v_trigger->>'activation'<>'automatic'
         OR v_trigger->'conditions'->>'attack_outcome'<>'hit'
         OR coalesce((v_trigger->>'consume_on_trigger')::boolean,false) IS DISTINCT FROM true
         OR NOT (v_effect_input ? 'attack_instance_id') THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
          'error_code','SPELL_ATTACK_FOLLOWUP_RECIPE_UNSUPPORTED','effect_id',v_effect_id);
      END IF;
      v_attack_instance_id:=v_effect_input->>'attack_instance_id';
      SELECT value INTO v_attack_match FROM jsonb_array_elements(v_normalized_attacks)
       WHERE value->>'attack_instance_id'=v_attack_instance_id
         AND value->>'target_actor_id'=v_target_id
         AND value->>'effect_id'=v_trigger->>'armed_by_effect_id'
         AND value->>'outcome'='hit';
      IF v_attack_match IS NULL THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
          'error_code','SPELL_DAMAGE_WITHOUT_VERIFIED_HIT','effect_id',v_effect_id);
      END IF;
    ELSIF v_trigger->>'event_type'='spell_cast' THEN
      IF current_setting('gm_combat.save_receipt_validated',true)='batch' THEN
        IF v_recipe->'save' IS NULL OR v_recipe->'save'='null'::jsonb
           OR NOT ((v_recipe->'target'->>'role'='all_eligible_creatures'
                    AND jsonb_typeof(v_recipe->'target'->'area')='object')
               OR (v_recipe->'target'->>'role'='selected_target'
                    AND v_recipe->'target'->'count'->>'unit'='creatures'
                    AND coalesce(v_recipe->'target'->'count'->>'maximum','') ~ '^[2-9][0-9]?$')) THEN
          RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
            'error_code','SPELL_AREA_SAVE_TARGET_RECIPE_UNSUPPORTED','effect_id',v_effect_id);
        END IF;
      ELSIF v_recipe->'target'->>'role'<>'selected_target'
         OR coalesce(v_recipe->'target'->'count'->>'minimum','0')<>'1'
         OR coalesce(v_recipe->'target'->'count'->>'maximum','0')<>'1' THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
          'error_code','SPELL_DIRECT_DAMAGE_TARGET_UNSUPPORTED','effect_id',v_effect_id);
      END IF;
      v_attack_instance_id:=NULL;
      IF v_recipe->>'kind'='attack' THEN
        SELECT value INTO v_attack_match FROM jsonb_array_elements(v_normalized_attacks)
         WHERE value->>'effect_id'=v_effect_id AND value->>'target_actor_id'=v_target_id
           AND value->>'outcome'='hit';
        IF v_attack_match IS NULL OR v_attack_match->>'attack_instance_id'
           IS DISTINCT FROM v_effect_input->>'attack_instance_id' THEN
          RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
            'error_code','SPELL_DAMAGE_WITHOUT_VERIFIED_HIT','effect_id',v_effect_id);
        END IF;
        v_attack_instance_id:=v_effect_input->>'attack_instance_id';
      END IF;
    ELSE
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_DAMAGE_TRIGGER_UNSUPPORTED','effect_id',v_effect_id);
    END IF;

    IF v_target_id IS NULL OR length(v_target_id) NOT BETWEEN 1 AND 100 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_DAMAGE_TARGET_INVALID');
    END IF;
    IF current_setting('gm_combat.save_receipt_validated',true)='batch' THEN
      IF (v_effect_id||':'||v_target_id)=ANY(v_seen_effect_targets) THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
          'error_code','SPELL_AREA_DUPLICATE_EFFECT_TARGET');
      END IF;
      v_seen_effect_targets:=array_append(v_seen_effect_targets,v_effect_id||':'||v_target_id);
    ELSE
      IF v_effect_id=ANY(v_seen_effect_ids) THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
          'error_code','SPELL_MULTITARGET_EFFECT_UNSUPPORTED');
      END IF;
      v_seen_effect_ids:=array_append(v_seen_effect_ids,v_effect_id);
    END IF;
    v_child_effects:=v_child_effects||jsonb_build_array(jsonb_build_object(
      'type','damage','target_actor_id',v_target_id,'source_actor_id',p_caster_member_id::text,
      'amount',v_amount,'damage_type',v_damage_type,'magical',true
    ));
    v_effect_results:=v_effect_results||jsonb_build_array(jsonb_build_object(
      'effect_id',v_effect_id,'target_actor_id',v_target_id,'amount',v_amount,
      'damage_type',v_damage_type,'attack_instance_id',v_attack_instance_id
    ));
  END LOOP;

  -- Every effect must have an implemented handler; a hit-triggered damage
  -- child cannot be silently omitted from the committed cast.
  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
  LOOP
    IF coalesce(v_recipe->>'kind','') NOT IN ('attack','damage') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_EFFECT_HANDLER_UNSUPPORTED','effect_id',v_recipe->>'effect_id',
        'effect_kind',v_recipe->>'kind');
    END IF;
    IF v_recipe->>'kind'='damage' AND v_recipe->'trigger'->>'event_type'='spell_cast'
       AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v_effect_results) x(value)
         WHERE x.value->>'effect_id'=v_recipe->>'effect_id') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_REQUIRED_DAMAGE_EFFECT_MISSING','effect_id',v_recipe->>'effect_id');
    END IF;
    IF v_recipe->>'kind'='damage' AND v_recipe->'trigger'->>'event_type'='attack_resolved'
       AND EXISTS(SELECT 1 FROM jsonb_array_elements(v_normalized_attacks) a(value)
         WHERE a.value->>'effect_id'=v_recipe->'trigger'->>'armed_by_effect_id'
           AND a.value->>'outcome'='hit')
       AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v_effect_results) x(value)
         WHERE x.value->>'effect_id'=v_recipe->>'effect_id') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_REQUIRED_DAMAGE_EFFECT_MISSING','effect_id',v_recipe->>'effect_id');
    END IF;
    IF v_recipe->>'kind'='attack' AND v_recipe->'damage' IS NOT NULL
       AND v_recipe->'damage'<>'null'::jsonb
       AND EXISTS(SELECT 1 FROM jsonb_array_elements(v_normalized_attacks) a(value)
         WHERE a.value->>'effect_id'=v_recipe->>'effect_id' AND a.value->>'outcome'='hit')
       AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v_effect_results) x(value)
         WHERE x.value->>'effect_id'=v_recipe->>'effect_id') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_REQUIRED_DAMAGE_EFFECT_MISSING','effect_id',v_recipe->>'effect_id');
    END IF;
  END LOOP;

  IF v_spell.casting_time_kind='action' THEN
    v_turn_action:=true; v_turn_bonus:=false;
  ELSE
    v_turn_action:=false; v_turn_bonus:=true;
  END IF;
  v_old_concentration:=nullif(v_spellcasting->>'concentration','');
  v_new_spellcasting:=v_spellcasting;
  IF v_spell_level>0 THEN
    v_used_slots:=jsonb_set(v_used_slots,ARRAY[p_slot_level::text],to_jsonb(v_slot_used+1),true);
    v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{usedSlots}',v_used_slots,true);
  END IF;
  IF v_spell.concentration THEN
    v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{concentration}',to_jsonb(p_spell_id),true);
    v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{concentrationStartedAt}',to_jsonb(v_now::text),true);
    v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{concentrationDurationMultiplier}','1'::jsonb,true);
  END IF;
  v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{updatedAt}',to_jsonb(v_now::text),true);
  -- The player row remains locked FOR UPDATE from the start of this operation.
  -- Preserve its complete verified JSON document, patching only spellcasting;
  -- the table guard is bypassed only by this transaction-local owner marker.
  v_character:=jsonb_set(v_character,'{spellcasting}',v_new_spellcasting,true);
  IF jsonb_typeof(v_character) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_CHARACTER_PATCH_INVALID: base_type=%, next_spellcasting_type=%, computed_type=%, spellcasting_type=%, used_slots_type=%',
      jsonb_typeof(v_player.character),jsonb_typeof(v_new_spellcasting),
      jsonb_typeof(jsonb_set(v_player.character,'{spellcasting}',v_new_spellcasting,true)),
      jsonb_typeof(v_spellcasting),jsonb_typeof(v_used_slots);
  END IF;
  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  UPDATE public.dnd_players
     SET character=v_character
   WHERE id=p_caster_member_id AND room_id=p_room_id;

  UPDATE gm_combat.turn_economy
     SET action_used=CASE WHEN v_turn_action THEN true ELSE action_used END,
         bonus_action_used=CASE WHEN v_turn_bonus THEN true ELSE bonus_action_used END,
         bonus_action_spell_cast=CASE WHEN v_turn_bonus THEN true ELSE bonus_action_spell_cast END,
         leveled_spell_cast=CASE WHEN v_spell_level>0 THEN true ELSE leveled_spell_cast END,
         action_spell_cast=CASE WHEN v_turn_action THEN true ELSE action_spell_cast END,
         revision=revision+1,updated_at=v_now
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id;

  IF jsonb_array_length(v_child_effects)>0 THEN
    v_child_idempotency:=left(p_idempotency_key,145)||':spell-effects';
    v_child_result:=public.gm_v5_apply_combat_effects_v1(
      p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,p_gm_user_id,
      v_child_command_id,p_operation_id,gen_random_uuid(),v_child_idempotency,
      p_request_digest,v_child_effects
    );
    IF v_child_result->>'status'<>'committed' THEN
      RAISE EXCEPTION 'V5_SPELL_CAST_CHILD_EFFECT_COMMIT_FAILED: %',v_child_result->>'error_code';
    END IF;
    SELECT coalesce(array_agg(value::uuid),'{}'::uuid[]) INTO v_child_event_ids
      FROM jsonb_array_elements_text(v_child_result->'committed_event_ids') e(value);
    v_post_effect_revision:=(v_child_result->>'resulting_revision')::bigint;
  ELSE
    v_post_effect_revision:=p_expected_revision;
  END IF;

  SELECT * INTO v_caster_state FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_caster_member_id::text FOR UPDATE;
  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(coalesce(resource_snapshot,'{}'::jsonb),
           '{spellcasting}',v_new_spellcasting,true),
         state_revision=state_revision+1,updated_at=v_now
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_caster_member_id::text;

  v_new_revision:=v_post_effect_revision+1;
  UPDATE gm_combat.encounters SET revision=v_new_revision,updated_at=v_now
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id;

  v_spell_event_id:=gen_random_uuid();
  v_event_payload:=jsonb_build_object(
    'operation_id',p_operation_id,'caster_member_id',p_caster_member_id,
    'spell_id',p_spell_id,'spell_name_tr',v_spell.name_tr,'spell_level',v_spell_level,
    'slot_level',p_slot_level,'slot_consumed',v_spell_level>0,
    'casting_time',v_spell.casting_time_kind,'concentration',v_spell.concentration,
    'replaced_concentration',v_old_concentration,
    'concentration_now',CASE WHEN v_spell.concentration THEN p_spell_id ELSE v_old_concentration END,
    'attack_results',v_normalized_attacks,'effects',v_effect_results,
    'component_validation','gm_attested','status','committed'
  );
  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES (
    v_spell_event_id,p_operation_id,p_command_id,p_encounter_id,p_world_id,p_campaign_id,p_room_id,
    v_new_revision,1,'combat.spell.cast',v_event_payload,'room'
  );
  INSERT INTO gm_combat.transactional_outbox(
    event_id,aggregate_id,world_id,campaign_id,room_id,aggregate_revision,topic,payload,status
  ) VALUES (
    v_spell_event_id,p_encounter_id,p_world_id,p_campaign_id,p_room_id,v_new_revision,
    'combat.spell.cast',
    jsonb_build_object('event_id',v_spell_event_id,'encounter_id',p_encounter_id,
      'aggregate_revision',v_new_revision,'event_type','combat.spell.cast','spell_cast',v_event_payload),
    'pending'
  );

  v_event_ids:=v_child_event_ids||ARRAY[v_spell_event_id];
  v_receipt:=jsonb_build_object(
    'status','committed','operation_id',p_operation_id,'spell_id',p_spell_id,
    'caster_member_id',p_caster_member_id,'spell_level',v_spell_level,'slot_level',p_slot_level,
    'slot_consumed',v_spell_level>0,'casting_time',v_spell.casting_time_kind,
    'replaced_concentration',v_old_concentration,
    'concentration',CASE WHEN v_spell.concentration THEN p_spell_id ELSE v_old_concentration END,
    'attack_results',v_normalized_attacks,'effects',v_effect_results,
    'child_effect_result',v_child_result,'resulting_revision',v_new_revision
  );
  INSERT INTO gm_combat.owner_command_receipts(
    command_id,operation_id,room_id,world_id,campaign_id,request_id,
    idempotency_key,request_digest,status,result_id,resulting_revision,
    committed_event_ids,receipt
  ) VALUES (
    p_command_id,p_operation_id,p_room_id,p_world_id,p_campaign_id,p_request_id,
    p_idempotency_key,p_request_digest,'committed',v_result_id,v_new_revision,
    v_event_ids,v_receipt
  );

  RETURN jsonb_build_object(
    'contract_version','GM_OWNER_RESULT_V1','status','committed',
    'request_id',p_request_id,'command_id',p_command_id,'operation_id',p_operation_id,
    'request_digest',p_request_digest,'result_id',v_result_id,'owner_engine','combat',
    'spell_id',p_spell_id,'slot_level',p_slot_level,'resulting_revision',v_new_revision,
    'committed_event_ids',to_jsonb(v_event_ids),'receipt',v_receipt,
    'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
      'action','query_operation','retry_after_ms',0),
    'completed_at',v_now
  );
END;
$fn$;

ALTER FUNCTION public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb) TO service_role;

NOTIFY pgrst,'reload schema';
COMMIT;
);
    v_slot_scale:=v_effect->'damage'->'per_slot_level';
    IF v_base_match IS NULL OR jsonb_typeof(v_slot_scale) IS DISTINCT FROM 'object'
       OR coalesce(v_slot_scale->>'type','')<>coalesce(v_effect->'damage'->>'type','') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_AREA_SAVE_SLOT_SCALING_INVALID');
    END IF;
    v_slot_match:=regexp_match(v_slot_scale->>'dice','^([1-9][0-9]?)d(4|6|8|10|12|20)$');
    IF v_slot_match IS NULL OR v_slot_match[2]<>v_base_match[2]
       OR p_slot_level<v_spell.spell_level THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_AREA_SAVE_SLOT_SCALING_INVALID');
    END IF;
    v_formula:=((v_base_match[1]::integer
      +(p_slot_level-v_spell.spell_level)*v_slot_match[1]::integer))::text||'d'||v_base_match[2];
  END IF;
  v_match:=regexp_match(v_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');
  IF v_match IS NULL THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_AREA_SAVE_DAMAGE_FORMULA_INVALID');
  END IF;

  SELECT * INTO v_damage FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_area_receipt_id AND room_id=p_room_id
     AND member_id=p_caster_member_id AND spell_id=p_spell_id
     AND effect_id=v_effect->>'effect_id' AND kind='damage' AND scope='effect'
     AND target_actor_id='effect:'||(v_effect->>'effect_id')
   FOR UPDATE;
  IF NOT FOUND OR v_damage.caster_member_id IS DISTINCT FROM p_caster_member_id
     OR v_damage.caster_sheet_revision IS DISTINCT FROM v_binding.revision
     OR v_damage.caster_state_revision IS DISTINCT FROM v_caster.state_revision
     OR v_damage.target_state_revision IS DISTINCT FROM v_caster.state_revision
     OR v_damage.sheet_revision IS DISTINCT FROM v_binding.revision
     OR v_damage.encounter_id IS DISTINCT FROM p_encounter_id
     OR v_damage.encounter_revision IS DISTINCT FROM p_expected_revision
     OR v_damage.critical IS DISTINCT FROM false
     OR v_damage.dice_expression IS DISTINCT FROM v_formula
     OR v_damage.total IS NULL THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_AREA_SHARED_DAMAGE_RECEIPT_INVALID');
  END IF;
  SELECT count(*),
         coalesce(sum(CASE WHEN d.value ~ '^[0-9]+$' THEN d.value::integer ELSE 0 END),0),
         coalesce(bool_and(CASE WHEN d.value ~ '^[0-9]+$'
           THEN d.value::integer BETWEEN 1 AND (v_match[2])::integer ELSE false END),false)
    INTO v_dice_count,v_dice_total,v_dice_valid
    FROM jsonb_array_elements_text(v_damage.dice) d(value);
  IF NOT v_dice_valid OR v_dice_count<>(v_match[1])::integer
     OR v_dice_total IS DISTINCT FROM v_damage.total THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_AREA_SHARED_DAMAGE_DICE_INVALID');
  END IF;

  SELECT count(*) INTO v_save_count FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_area_receipt_id AND room_id=p_room_id
     AND member_id=p_caster_member_id AND spell_id=p_spell_id
     AND effect_id=v_effect->>'effect_id' AND kind='saving_throw' AND scope='target';
  SELECT count(*) INTO v_damage_count FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_area_receipt_id AND room_id=p_room_id
     AND member_id=p_caster_member_id AND spell_id=p_spell_id
     AND effect_id=v_effect->>'effect_id' AND kind='damage' AND scope='effect';
  IF v_save_count<>cardinality(p_target_actor_ids) OR v_damage_count<>1 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_AREA_SAVE_RECEIPT_SET_INCOMPLETE');
  END IF;

  v_ability:=gm_combat.normalize_ability_2014(v_effect->'save'->>'ability');
  IF v_ability IS NULL OR v_parent.result->>'save_ability' IS DISTINCT FROM v_ability THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_AREA_SAVE_ABILITY_MISMATCH');
  END IF;

  FOR v_target_id IN SELECT value FROM unnest(p_target_actor_ids) x(value)
  LOOP
    SELECT * INTO v_save FROM gm_s02.spell_roll_receipts
     WHERE parent_receipt_id=p_s02_area_receipt_id AND room_id=p_room_id
       AND member_id=p_caster_member_id AND spell_id=p_spell_id
       AND effect_id=v_effect->>'effect_id' AND kind='saving_throw'
       AND scope='target' AND target_actor_id=v_target_id
     FOR UPDATE;
    IF NOT FOUND OR v_save.ability IS DISTINCT FROM v_ability
       OR v_save.save_dc IS DISTINCT FROM (v_parent.result->>'save_dc')::integer
       OR v_save.caster_member_id IS DISTINCT FROM p_caster_member_id
       OR v_save.caster_sheet_revision IS DISTINCT FROM v_binding.revision
       OR v_save.caster_state_revision IS DISTINCT FROM v_caster.state_revision
       OR v_save.encounter_id IS DISTINCT FROM p_encounter_id
       OR v_save.encounter_revision IS DISTINCT FROM p_expected_revision
       OR v_save.success IS NULL OR v_save.natural_roll NOT BETWEEN 1 AND 20 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_AREA_TARGET_SAVE_RECEIPT_INVALID','target_id',v_target_id);
    END IF;

    SELECT * INTO v_target FROM gm_combat.combatant_states
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_target_id
     FOR UPDATE;
    IF NOT FOUND OR v_target.actor_type NOT IN ('player','npc')
       OR v_target.state_revision IS DISTINCT FROM v_save.target_state_revision
       OR v_target.source_revision IS DISTINCT FROM v_save.sheet_revision THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
        'error_code','SPELL_AREA_TARGET_REVISION_CHANGED','target_id',v_target_id);
    END IF;
    IF v_target.actor_type='player' THEN
      SELECT * INTO v_target_player FROM public.dnd_players
       WHERE id=v_target_id::uuid AND room_id=p_room_id AND role='player' FOR SHARE;
      SELECT * INTO v_target_binding FROM gm_s02.bindings
       WHERE room_id=p_room_id AND member_id=v_target_id::uuid FOR SHARE;
      IF v_target_player.id IS NULL OR v_target_binding.member_id IS NULL
         OR v_target_binding.revision IS DISTINCT FROM v_save.sheet_revision
         OR v_target_binding.approved_revision IS DISTINCT FROM v_target_binding.revision
         OR gm_s02.character_roll_signature(v_target_player.character)
              IS DISTINCT FROM gm_s02.character_roll_signature(v_target_binding.approved_sheet) THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
          'error_code','SPELL_AREA_TARGET_PLAYER_APPROVAL_CHANGED','target_id',v_target_id);
      END IF;
    ELSE
      SELECT * INTO v_npc FROM gm_combat.npc_combat_profiles
       WHERE room_id=p_room_id AND actor_id=v_target_id
         AND revision=v_target.source_revision AND approved_at IS NOT NULL FOR SHARE;
      IF NOT FOUND OR v_target.sheet_snapshot IS DISTINCT FROM v_npc.profile THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
          'error_code','SPELL_AREA_TARGET_NPC_PROFILE_CHANGED','target_id',v_target_id);
      END IF;
    END IF;

    SELECT value INTO v_target_result FROM jsonb_array_elements(v_parent.result->'target_results')
     WHERE value->>'target_id'=v_target_id;
    IF v_target_result IS NULL
       OR v_target_result->>'receipt_id' IS DISTINCT FROM v_save.receipt_id::text
       OR v_target_result->>'ability' IS DISTINCT FROM v_save.ability
       OR (v_target_result->>'save_dc')::integer IS DISTINCT FROM v_save.save_dc
       OR (v_target_result->>'target_state_revision')::bigint IS DISTINCT FROM v_save.target_state_revision
       OR (v_target_result->>'sheet_revision')::bigint IS DISTINCT FROM v_save.sheet_revision
       OR (v_target_result->>'natural')::integer IS DISTINCT FROM v_save.natural_roll
       OR (v_target_result->>'total')::integer IS DISTINCT FROM v_save.total
       OR (v_target_result->>'success')::boolean IS DISTINCT FROM v_save.success
       OR (coalesce((v_target_result->>'auto_failure')::boolean,false)
           AND v_save.success IS DISTINCT FROM false)
       OR (NOT coalesce((v_target_result->>'auto_failure')::boolean,false)
           AND v_save.success IS DISTINCT FROM (v_save.total>=v_save.save_dc)) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_AREA_TARGET_SAVE_RESULT_BINDING_INVALID','target_id',v_target_id);
    END IF;

    v_outcome:=CASE WHEN v_save.success
      THEN v_effect->'save'->>'damage_on_success'
      ELSE v_effect->'save'->>'damage_on_failure' END;
    v_expected_amount:=CASE v_outcome WHEN 'none' THEN 0
      WHEN 'half' THEN floor(v_damage.total/2.0)::integer
      WHEN 'full' THEN v_damage.total ELSE -1 END;
    SELECT value INTO v_effect_input FROM jsonb_array_elements(p_effects)
     WHERE value->>'target_actor_id'=v_target_id;
    IF v_effect_input IS NULL
       OR (SELECT count(*) FROM jsonb_array_elements(p_effects)
            WHERE value->>'target_actor_id'=v_target_id)<>1
       OR (SELECT count(*) FROM jsonb_object_keys(v_effect_input))<>4
       OR v_effect_input->>'effect_id' IS DISTINCT FROM v_effect->>'effect_id'
       OR v_effect_input->>'damage_type' IS DISTINCT FROM v_effect->'damage'->>'type'
       OR coalesce(v_effect_input->>'amount','') !~ '^[0-9]{1,5}$'
       OR (v_effect_input->>'amount')::integer IS DISTINCT FROM v_expected_amount THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_AREA_TARGET_EFFECT_DRAFT_MISMATCH','target_id',v_target_id);
    END IF;

    v_name:=coalesce(v_target.display_name,v_target_id);
    v_names:=array_append(v_names,
      v_name||': '||(CASE WHEN v_save.success THEN 'başarılı' ELSE 'başarısız' END)||
      ' ('||v_save.total::text||', DC '||v_save.save_dc::text||')');
  END LOOP;

  PERFORM set_config('gm_combat.save_receipt_validated','batch',true);
  v_result:=public.gm_v5_cast_spell_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
    p_expected_character_revision,p_expected_turn_revision,p_gm_user_id,
    p_caster_member_id,p_command_id,p_operation_id,p_request_id,p_idempotency_key,
    p_request_digest,p_spell_id,p_slot_level,p_components_validated,'[]'::jsonb,p_effects
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN RETURN v_result; END IF;

  IF p_spell_id='burning_hands' AND cardinality(v_object_ids)>0 THEN
    SELECT jsonb_set(
      v_scene.scene_json,
      '{entities}',
      coalesce(jsonb_agg(
        CASE WHEN entity.value->>'id'=ANY(v_object_ids) THEN
          jsonb_set(
            entity.value,
            '{state}',
            jsonb_set(
              jsonb_set(coalesce(entity.value->'state','{}'::jsonb),
                '{burning}','true'::jsonb,true),
              '{ignitedBy}',to_jsonb('burning_hands'::text),true
            ),
            true
          )
        ELSE entity.value END
        ORDER BY entity.ordinality
      ),'[]'::jsonb),
      true
    )
    INTO v_scene_json_new
    FROM jsonb_array_elements(v_scene.scene_json->'entities')
      WITH ORDINALITY AS entity(value,ordinality);

    SELECT count(*) INTO v_ignited_object_count
      FROM jsonb_array_elements(v_scene_json_new->'entities') entity(value)
     WHERE entity.value->>'id'=ANY(v_object_ids)
       AND entity.value->'state'->>'burning'='true'
       AND entity.value->'state'->>'ignitedBy'='burning_hands';
    IF v_ignited_object_count<>cardinality(v_object_ids) THEN
      RAISE EXCEPTION 'SPELL_AREA_OBJECT_IGNITION_SCENE_WRITE_SET_INCOMPLETE';
    END IF;

    v_next_scene_revision:=v_scene.revision+1;
    v_scene_digest:=encode(sha256(convert_to(v_scene_json_new::text,'UTF8')),'hex');
    UPDATE gm_scene.room_scenes
       SET revision=v_next_scene_revision,scene_json=v_scene_json_new,
           scene_digest=v_scene_digest,updated_by=p_caster_member_id,updated_at=v_now
     WHERE room_id=p_room_id AND revision=v_scene.revision;
    IF NOT FOUND THEN RAISE EXCEPTION 'SPELL_AREA_OBJECT_IGNITION_SCENE_REVISION_RACE'; END IF;

    INSERT INTO gm_scene.scene_revision_events(
      room_id,revision,request_id,member_id,scene_digest,event_kind
    ) VALUES (
      p_room_id,v_next_scene_revision,p_request_id,p_caster_member_id,
      v_scene_digest,'scene.spell_ignition'
    );
  ELSE
    v_next_scene_revision:=v_scene.revision;
  END IF;

  v_result:=v_result||jsonb_build_object(
    'ignited_object_entity_ids',to_jsonb(v_object_ids),
    'ignited_object_count',cardinality(v_object_ids),
    'scene_revision',v_next_scene_revision
  );

  UPDATE gm_s02.spell_roll_receipts SET operation_id=p_operation_id,
    request_digest=p_request_digest,applied_at=v_now
   WHERE parent_receipt_id=p_s02_area_receipt_id
     AND operation_id IS NULL AND request_digest IS NULL AND applied_at IS NULL;
  GET DIAGNOSTICS v_row_count = ROW_COUNT;
  IF v_row_count<>cardinality(p_target_actor_ids)+1 THEN
    RAISE EXCEPTION 'S02_SPELL_AREA_RECEIPT_CONSUMPTION_ATOMICITY_FAILED';
  END IF;

  UPDATE gm_s02.receipts SET spell_cast_applied_at=v_now,
    spell_cast_operation_id=p_operation_id,spell_cast_request_digest=p_request_digest,
    spell_cast_apply_result=v_result
   WHERE id=p_s02_area_receipt_id AND spell_cast_applied_at IS NULL
     AND spell_cast_operation_id IS NULL AND spell_cast_request_digest IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_SPELL_AREA_PARENT_CONSUMPTION_RACE'; END IF;

  v_message:='Alan büyüsü kurtulma atışları · '||coalesce(nullif(array_to_string(v_names,' | '),''),'Kurtarma hedefi yok')
    ||' · Ortak hasar: '||v_damage.dice_expression||' = '||v_damage.total
    ||' '||coalesce(v_effect->'damage'->>'type','hasar')||'.';
  IF p_spell_id='burning_hands' THEN
    v_message:=v_message||' · Tutuşan nesne: '||cardinality(v_object_ids)||'.';
  END IF;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(p_room_id,(SELECT turn_no FROM public.dnd_rooms WHERE id=p_room_id),
    p_caster_member_id,'roll',v_message,'party');

  RETURN v_result||jsonb_build_object('save_receipt_id',p_s02_area_receipt_id,
    'damage_receipt_id',v_damage.receipt_id,'target_actor_ids',to_jsonb(p_target_actor_ids),
    'target_save_results',v_parent.result->'target_results','shared_damage',v_damage.total,
    'replayed',false);
END;
$fn$;


ALTER FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb) TO service_role;

CREATE OR REPLACE FUNCTION public.gm_v5_cast_spell_v1(
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_gm_user_id uuid,p_caster_member_id uuid,p_command_id uuid,p_operation_id uuid,p_request_id uuid,
  p_idempotency_key text,p_request_digest text,p_spell_id text,p_slot_level integer,
  p_components_validated boolean,p_attack_results jsonb,p_effects jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_existing gm_combat.owner_command_receipts%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_player public.dnd_players%ROWTYPE;
  v_binding record;
  v_caster_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_spell gm_combat.spell_catalog_v1%ROWTYPE;
  v_spellcasting jsonb;
  v_used_slots jsonb;
  v_created_slots jsonb;
  v_new_spellcasting jsonb;
  v_character jsonb;
  v_class text;
  v_subclass text;
  v_character_level integer;
  v_spell_level integer;
  v_spell_access boolean:=false;
  v_has_components boolean:=false;
  v_old_concentration text;
  v_new_revision bigint;
  v_post_effect_revision bigint;
  v_child_result jsonb;
  v_child_effects jsonb:='[]'::jsonb;
  v_normalized_attacks jsonb:='[]'::jsonb;
  v_attack_input jsonb;
  v_effect_input jsonb;
  v_recipe jsonb;
  v_source_recipe jsonb;
  v_trigger jsonb;
  v_attack_match jsonb;
  v_effect_id text;
  v_target_id text;
  v_attack_instance_id text;
  v_attack_index integer;
  v_natural integer;
  v_total integer;
  v_target_ac integer;
  v_spell_ability text;
  v_ability_score integer;
  v_ability_modifier integer;
  v_proficiency integer;
  v_hit boolean;
  v_critical boolean;
  v_amount integer;
  v_damage_type text;
  v_slot_total integer;
  v_slot_used integer;
  v_turn_action boolean;
  v_turn_bonus boolean;
  v_spell_event_id uuid:=gen_random_uuid();
  v_result_id uuid:=gen_random_uuid();
  v_child_command_id uuid:=gen_random_uuid();
  v_child_idempotency text;
  v_event_ids uuid[]:=ARRAY[]::uuid[];
  v_child_event_ids uuid[]:=ARRAY[]::uuid[];
  v_event_payload jsonb;
  v_receipt jsonb;
  v_effect_results jsonb:='[]'::jsonb;
  v_now timestamptz:=clock_timestamp();
  v_seen_effect_ids text[]:=ARRAY[]::text[];
  v_seen_effect_targets text[]:=ARRAY[]::text[];
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL OR p_encounter_id IS NULL
     OR p_expected_revision IS NULL OR p_expected_revision<1
     OR p_expected_character_revision IS NULL OR p_expected_character_revision<1
     OR p_expected_turn_revision IS NULL OR p_expected_turn_revision<1
     OR p_gm_user_id IS NULL OR p_caster_member_id IS NULL
     OR p_command_id IS NULL OR p_operation_id IS NULL OR p_request_id IS NULL
     OR p_idempotency_key IS NULL OR length(p_idempotency_key) NOT BETWEEN 8 AND 180
     OR p_request_digest IS NULL OR p_request_digest !~ '^sha256:[0-9a-f]{64}$'
     OR p_spell_id IS NULL OR p_spell_id !~ '^[a-z0-9]+(?:_[a-z0-9]+)*$'
     OR p_slot_level IS NULL OR p_slot_level NOT BETWEEN 0 AND 9
     OR p_components_validated IS DISTINCT FROM true
     OR jsonb_typeof(p_attack_results) IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_attack_results)>20
     OR jsonb_typeof(p_effects) IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_effects)>100 THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_INPUT_INVALID';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||p_room_id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended(
    'gm_combat:spell-cast:'||p_room_id::text||':'||p_idempotency_key,0));
  SELECT * INTO v_existing FROM gm_combat.owner_command_receipts
   WHERE room_id=p_room_id AND idempotency_key=p_idempotency_key FOR UPDATE;
  IF FOUND THEN
    IF v_existing.request_digest<>p_request_digest OR v_existing.command_id<>p_command_id
       OR v_existing.operation_id<>p_operation_id THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
        'error_code','SPELL_CAST_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN jsonb_build_object(
      'contract_version','GM_OWNER_RESULT_V1','status','duplicate',
      'request_id',p_request_id,'original_request_id',v_existing.request_id,
      'command_id',v_existing.command_id,'operation_id',v_existing.operation_id,
      'request_digest',v_existing.request_digest,'result_id',v_existing.result_id,
      'resulting_revision',v_existing.resulting_revision,
      'committed_event_ids',to_jsonb(v_existing.committed_event_ids),
      'receipt',v_existing.receipt,
      'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
        'action','query_operation','retry_after_ms',0)
    );
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id FOR UPDATE;
  IF NOT FOUND OR v_encounter.created_by IS DISTINCT FROM p_gm_user_id
     OR v_encounter.world_id IS DISTINCT FROM p_world_id
     OR v_encounter.campaign_id IS DISTINCT FROM p_campaign_id
     OR v_encounter.status IS DISTINCT FROM 'active'
     OR v_encounter.revision IS DISTINCT FROM p_expected_revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_CAST_ENCOUNTER_REVISION_MISMATCH',
      'current_revision',v_encounter.revision);
  END IF;

  SELECT * INTO v_player FROM public.dnd_players
   WHERE id=p_caster_member_id AND room_id=p_room_id AND role='player' FOR UPDATE;
  IF NOT FOUND OR jsonb_typeof(v_player.character) IS DISTINCT FROM 'object' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_CASTER_NOT_IN_ROOM');
  END IF;
  v_character:=v_player.character;

  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_caster_member_id FOR UPDATE;
  IF NOT FOUND OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_binding.revision IS DISTINCT FROM p_expected_character_revision
     OR v_binding.approved_sheet->'abilityScores' IS DISTINCT FROM v_character->'abilityScores' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_CAST_CHARACTER_APPROVAL_OR_REVISION_MISMATCH');
  END IF;

  SELECT * INTO v_caster_state FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_caster_member_id::text FOR UPDATE;
  IF NOT FOUND OR v_caster_state.actor_type<>'player'
     OR v_caster_state.source_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_CAST_COMBATANT_REVISION_MISMATCH');
  END IF;

  -- D&D 5e 2014: Rage ends concentration and prohibits spellcasting until it ends.
  -- This check lives in the atomic owner path, not the UI or S-02 receipt adapter.
  IF coalesce((v_caster_state.resource_snapshot #>> '{barbarian_rage,active}')::boolean,false) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_WHILE_RAGING');
  END IF;

  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id FOR UPDATE;
  IF NOT FOUND OR v_turn.revision IS DISTINCT FROM p_expected_turn_revision
     OR v_turn.actor_id IS DISTINCT FROM p_caster_member_id::text
     OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM p_caster_member_id::text THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_CAST_TURN_OR_REVISION_MISMATCH',
      'current_turn_revision',v_turn.revision);
  END IF;

  SELECT * INTO v_spell FROM gm_combat.spell_catalog_v1
   WHERE spell_id=p_spell_id AND status='verified' AND ruleset='dnd5e-2014';
  IF NOT FOUND THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_NOT_VERIFIED_IN_2014_CATALOG');
  END IF;
  IF v_spell.casting_time_kind NOT IN ('action','bonus_action') THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_CASTING_TIME_UNSUPPORTED');
  END IF;
  IF coalesce(v_spell.material->>'consumed','false')='true' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_CONSUMED_MATERIAL_OWNER_REQUIRED');
  END IF;

  v_spellcasting:=coalesce(v_character->'spellcasting','{}'::jsonb);
  IF jsonb_typeof(v_spellcasting) IS DISTINCT FROM 'object' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_CHARACTER_SPELLCASTING_INVALID');
  END IF;
  v_class:=coalesce(v_character->>'class',v_binding.approved_sheet->>'class','');
  v_subclass:=coalesce(v_character->>'subclass',v_binding.approved_sheet->>'subclass','');
  IF coalesce(v_character->>'level','') !~ '^[0-9]{1,2}$' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_CHARACTER_LEVEL_INVALID');
  END IF;
  v_character_level:=(v_character->>'level')::integer;
  IF v_character_level NOT BETWEEN 1 AND 20 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_CHARACTER_LEVEL_INVALID');
  END IF;
  v_spell_level:=v_spell.spell_level;
  IF (v_spell_level=0 AND p_slot_level<>0)
     OR (v_spell_level>0 AND p_slot_level<v_spell_level) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_SLOT_LEVEL_INVALID');
  END IF;

  v_spell_access:=
    (v_spell_level=0 AND (coalesce(v_spellcasting->'cantrips','[]'::jsonb) ? p_spell_id
      OR coalesce(v_spellcasting->>'raceCantrip','')=p_spell_id))
    OR (v_spell_level>0 AND (
      coalesce(v_spellcasting->'known','[]'::jsonb) ? p_spell_id
      OR coalesce(v_spellcasting->'prepared','[]'::jsonb) ? p_spell_id
      OR coalesce(v_spellcasting->'bonusPrepared','[]'::jsonb) ? p_spell_id
      OR coalesce(v_spellcasting->'magicalSecrets','[]'::jsonb) ? p_spell_id
    ));
  IF NOT v_spell_access THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_NOT_KNOWN_OR_PREPARED');
  END IF;

  v_has_components:=coalesce((v_spell.components->>'verbal')::boolean,false)
    OR coalesce((v_spell.components->>'somatic')::boolean,false)
    OR coalesce((v_spell.material->>'required')::boolean,false);
  IF v_has_components AND p_components_validated IS DISTINCT FROM true THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_COMPONENTS_NOT_VALIDATED');
  END IF;

  IF v_spell_level>0 THEN
    v_created_slots:=coalesce(v_spellcasting->'createdSlots','{}'::jsonb);
    v_used_slots:=coalesce(v_spellcasting->'usedSlots','{}'::jsonb);
    IF jsonb_typeof(v_created_slots) IS DISTINCT FROM 'object'
       OR jsonb_typeof(v_used_slots) IS DISTINCT FROM 'object'
       OR coalesce(v_used_slots->>p_slot_level::text,'0') !~ '^[0-9]{1,3}$' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_SLOT_COUNTERS_INVALID');
    END IF;
    v_slot_used:=coalesce((v_used_slots->>p_slot_level::text)::integer,0);
    v_slot_total:=gm_combat.spell_slot_total_v1(v_class,v_subclass,v_character_level,p_slot_level,v_created_slots);
    IF v_slot_total<1 OR v_slot_used>=v_slot_total THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','NO_SPELL_SLOT_AVAILABLE','slot_level',p_slot_level);
    END IF;
  END IF;

  IF v_spell.casting_time_kind='action' THEN
    IF v_turn.action_used THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ACTION_ALREADY_USED');
    END IF;
    IF v_spell_level>0 AND v_turn.bonus_action_spell_cast THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','BONUS_ACTION_SPELL_RESTRICTION');
    END IF;
  ELSE
    IF v_turn.bonus_action_used THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_BONUS_ACTION_ALREADY_USED');
    END IF;
    IF v_turn.action_spell_cast OR v_turn.leveled_spell_cast THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','BONUS_ACTION_SPELL_RESTRICTION');
    END IF;
  END IF;

  IF jsonb_typeof(v_spell.effect_recipes) IS DISTINCT FROM 'array'
     OR jsonb_array_length(v_spell.effect_recipes)<1 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_EFFECT_RECIPE_MISSING');
  END IF;
  IF p_spell_id='burning_hands' THEN
    IF jsonb_array_length(v_spell.effect_recipes)<>2
       OR (SELECT count(*) FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
            WHERE recipe.value->>'kind'='damage'
              AND recipe.value->>'effect_id'='burning_hands_cone_dexterity_save_fire_damage')<>1
       OR (SELECT count(*) FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
            WHERE recipe.value->>'kind'='object_ignition'
              AND recipe.value->>'effect_id'='burning_hands_ignite_flammable_objects')<>1 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','BURNING_HANDS_EFFECT_BUNDLE_INVALID');
    END IF;
  ELSIF EXISTS (
    SELECT 1 FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
     WHERE recipe.value->>'kind'='object_ignition'
  ) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_OBJECT_IGNITION_UNSUPPORTED');
  END IF;

  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
  LOOP
    IF v_recipe->>'kind'='object_ignition' THEN
      IF p_spell_id<>'burning_hands'
         OR v_recipe->>'effect_id'<>'burning_hands_ignite_flammable_objects'
         OR v_recipe->'target'->>'entity_type'<>'object'
         OR v_recipe->'target'->>'role'<>'affected_object'
         OR v_recipe->'target'->'area'->>'kind'<>'self'
         OR v_recipe->'target'->'area'->>'shape'<>'cone'
         OR v_recipe->'target'->'area'->'area_size'->>'unit'<>'feet'
         OR v_recipe->'target'->'area'->'area_size'->>'length'<>'15'
         OR v_recipe->'details'->>'excludes_worn_objects'<>'true'
         OR v_recipe->'details'->>'excludes_carried_objects'<>'true'
         OR v_recipe->'details'->>'ignites_flammable_objects'<>'true'
         OR v_recipe->'trigger'->>'event_type'<>'spell_cast'
         OR v_recipe->'trigger'->>'actor_role'<>'caster'
         OR v_recipe->'trigger'->>'activation'<>'automatic' THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
          'error_code','SPELL_OBJECT_IGNITION_RECIPE_INVALID');
      END IF;
      CONTINUE;
    END IF;
    IF coalesce(v_recipe->>'kind','') NOT IN ('attack','damage')
       OR coalesce(v_recipe->'target'->>'entity_type','')<>'creature'
       OR coalesce(v_recipe->'target'->>'role','') NOT IN ('selected_target','original_target','all_eligible_creatures')
       OR ((v_recipe->'target'->'area' IS NOT NULL AND v_recipe->'target'->'area'<>'null'::jsonb)
          AND current_setting('gm_combat.save_receipt_validated',true) IS DISTINCT FROM 'batch')
       OR (v_recipe->'target'->>'role'='all_eligible_creatures'
          AND current_setting('gm_combat.save_receipt_validated',true) IS DISTINCT FROM 'batch')
       OR (v_recipe->'save' IS NOT NULL AND v_recipe->'save'<>'null'::jsonb AND current_setting('gm_combat.save_receipt_validated',true) IS DISTINCT FROM 'on')
       OR (v_recipe->'details' IS NOT NULL AND v_recipe->'details'<>'null'::jsonb
          AND v_recipe->'details'<>'{}'::jsonb)
       OR v_recipe->'trigger' IS NULL THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_EFFECT_HANDLER_UNSUPPORTED','effect_id',v_recipe->>'effect_id',
        'effect_kind',v_recipe->>'kind');
    END IF;
    IF v_recipe->>'kind'='attack'
       AND (v_recipe->'trigger'->>'event_type'<>'spell_cast'
         OR v_recipe->'target'->>'role'<>'selected_target'
         OR coalesce(v_recipe->'target'->'count'->>'minimum','0')<>'1'
         OR coalesce(v_recipe->'target'->'count'->>'maximum','0')<>'1'
         OR jsonb_typeof(v_recipe->'attack') IS DISTINCT FROM 'object'
         OR coalesce((v_recipe->'attack'->>'attacks_per_cast')::integer,1)<>1
         OR (v_recipe->'scaling' IS NOT NULL AND v_recipe->'scaling'<>'null'::jsonb
            AND jsonb_typeof(v_recipe->'scaling')<>'array')
         OR coalesce(jsonb_array_length(CASE WHEN jsonb_typeof(v_recipe->'scaling')='array'
             THEN v_recipe->'scaling' ELSE '[]'::jsonb END),0)>0) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_ATTACK_RECIPE_UNSUPPORTED','effect_id',v_recipe->>'effect_id');
    END IF;
    IF v_recipe->>'kind'='damage' AND v_recipe->'trigger'->>'event_type' NOT IN ('spell_cast','attack_resolved') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_DAMAGE_TRIGGER_UNSUPPORTED','effect_id',v_recipe->>'effect_id');
    END IF;
  END LOOP;

  v_spell_ability:=lower(coalesce(nullif(v_spellcasting->>'castingAbility',''),
    CASE v_class
      WHEN 'Bard' THEN 'cha' WHEN 'Cleric' THEN 'wis' WHEN 'Druid' THEN 'wis'
      WHEN 'Paladin' THEN 'cha' WHEN 'Ranger' THEN 'wis' WHEN 'Sorcerer' THEN 'cha'
      WHEN 'Warlock' THEN 'cha' WHEN 'Wizard' THEN 'int'
      WHEN 'Fighter' THEN CASE WHEN v_subclass='eldritch_knight' THEN 'int' ELSE NULL END
      WHEN 'Rogue' THEN CASE WHEN v_subclass='arcane_trickster' THEN 'int' ELSE NULL END
      ELSE NULL END));
  IF v_spell_ability IS NOT NULL AND v_spell_ability NOT IN ('str','dex','con','int','wis','cha') THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CASTING_ABILITY_INVALID');
  END IF;
  v_proficiency:=2+floor((v_character_level-1)::numeric/4)::integer;

  FOR v_attack_input IN SELECT value FROM jsonb_array_elements(p_attack_results)
  LOOP
    IF jsonb_typeof(v_attack_input) IS DISTINCT FROM 'object'
       OR (SELECT count(*) FROM jsonb_object_keys(v_attack_input))<>5
       OR NOT (v_attack_input ?& ARRAY['effect_id','attack_instance_id','target_actor_id','natural','total']) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_RESULT_INVALID');
    END IF;
    v_effect_id:=v_attack_input->>'effect_id';
    v_attack_instance_id:=v_attack_input->>'attack_instance_id';
    v_target_id:=v_attack_input->>'target_actor_id';
    IF v_effect_id IS NULL OR v_attack_instance_id IS NULL OR v_target_id IS NULL
       OR coalesce(v_attack_input->>'natural','') !~ '^[0-9]{1,2}$'
       OR coalesce(v_attack_input->>'total','') !~ '^[0-9]{1,5}$' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_RESULT_INVALID');
    END IF;
    v_natural:=(v_attack_input->>'natural')::integer;
    v_total:=(v_attack_input->>'total')::integer;
    IF v_natural NOT BETWEEN 1 AND 20 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_NATURAL_INVALID');
    END IF;
    SELECT value INTO v_source_recipe FROM jsonb_array_elements(v_spell.effect_recipes)
      WHERE value->>'effect_id'=v_effect_id AND value->>'kind'='attack';
    IF v_source_recipe IS NULL OR v_source_recipe->'trigger'->>'event_type'<>'spell_cast'
       OR v_source_recipe->'target'->>'role'<>'selected_target' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_SOURCE_EFFECT_INVALID');
    END IF;
    IF v_attack_instance_id IS DISTINCT FROM v_effect_id||':attack:1'
       OR EXISTS(SELECT 1 FROM jsonb_array_elements(v_normalized_attacks) a(value)
          WHERE a.value->>'effect_id'=v_effect_id
             OR a.value->>'attack_instance_id'=v_attack_instance_id) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_INSTANCE_ID_INVALID');
    END IF;
    v_attack_index:=substring(v_attack_instance_id from length(v_effect_id)+9)::integer;
    SELECT * INTO v_target_state FROM gm_combat.combatant_states
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_target_id FOR SHARE;
    IF NOT FOUND OR v_target_state.actor_type NOT IN ('player','npc') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_TARGET_NOT_IN_ENCOUNTER');
    END IF;
    v_target_ac:=v_target_state.armor_class;
    IF v_spell_ability IS NULL
       OR coalesce(v_binding.approved_sheet->'abilityScores'->>v_spell_ability,'') !~ '^[0-9]{1,2}$' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_ATTACK_ABILITY_UNAVAILABLE');
    END IF;
    v_ability_score:=(v_binding.approved_sheet->'abilityScores'->>v_spell_ability)::integer;
    IF v_ability_score NOT BETWEEN 3 AND 30 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_ABILITY_SCORE_INVALID');
    END IF;
    v_ability_modifier:=floor((v_ability_score-10)::numeric/2)::integer;
    IF v_total<>v_natural+v_ability_modifier+v_proficiency THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_TOTAL_MISMATCH');
    END IF;
    v_hit:=v_natural<>1 AND (v_natural=20 OR v_total>=v_target_ac);
    v_critical:=v_natural=20;
    v_normalized_attacks:=v_normalized_attacks||jsonb_build_array(jsonb_build_object(
      'effect_id',v_effect_id,'attack_instance_id',v_attack_instance_id,'target_actor_id',v_target_id,
      'natural',v_natural,'total',v_total,'target_ac',v_target_ac,
      'outcome',CASE WHEN v_hit THEN 'hit' ELSE 'miss' END,'critical',v_critical,
      'ability',v_spell_ability,'ability_modifier',v_ability_modifier,'proficiency_bonus',v_proficiency,
      'roll_authority','gm_attested'
    ));
  END LOOP;

  -- Every immediate attack recipe must have exactly one GM-attested first attack.
  -- This v1 cast owner rejects scaled/multi-beam recipes rather than accepting
  -- missing or extra attack results.
  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
    WHERE value->>'kind'='attack' AND value->'trigger'->>'event_type'='spell_cast'
  LOOP
    IF (SELECT count(*) FROM jsonb_array_elements(v_normalized_attacks) a(value)
         WHERE a.value->>'effect_id'=v_recipe->>'effect_id')<>1 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_RESULT_SET_INCOMPLETE','effect_id',v_recipe->>'effect_id');
    END IF;
  END LOOP;

  FOR v_effect_input IN SELECT value FROM jsonb_array_elements(p_effects)
  LOOP
    IF jsonb_typeof(v_effect_input) IS DISTINCT FROM 'object'
       OR (SELECT count(*) FROM jsonb_object_keys(v_effect_input)) NOT BETWEEN 4 AND 5
       OR NOT (v_effect_input ?& ARRAY['effect_id','target_actor_id','amount','damage_type'])
       OR coalesce(v_effect_input->>'amount','') !~ '^[0-9]{1,5}$'
       OR (v_effect_input->>'amount')::integer>99999
       OR coalesce(v_effect_input->>'damage_type','') !~ '^[a-z_]{1,24}$' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_EFFECT_DRAFT_INVALID');
    END IF;
    v_effect_id:=v_effect_input->>'effect_id';
    v_target_id:=v_effect_input->>'target_actor_id';
    v_amount:=(v_effect_input->>'amount')::integer;
    v_damage_type:=lower(v_effect_input->>'damage_type');
    SELECT value INTO v_recipe FROM jsonb_array_elements(v_spell.effect_recipes)
      WHERE value->>'effect_id'=v_effect_id;
    IF v_recipe IS NULL OR v_recipe->>'kind' NOT IN ('damage','attack')
       OR v_recipe->'damage' IS NULL OR v_recipe->'damage'='null'::jsonb
       OR lower(coalesce(v_recipe->'damage'->>'type',''))<>v_damage_type
       OR coalesce(v_recipe->'target'->>'entity_type','')<>'creature'
       OR (v_recipe->'save' IS NOT NULL AND v_recipe->'save'<>'null'::jsonb AND current_setting('gm_combat.save_receipt_validated',true) IS DISTINCT FROM 'on')
       OR (v_recipe->'target'->'area' IS NOT NULL AND v_recipe->'target'->'area'<>'null'::jsonb) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_DAMAGE_EFFECT_NOT_SUPPORTED','effect_id',v_effect_id);
    END IF;
    v_trigger:=v_recipe->'trigger';
    IF v_trigger->>'event_type'='attack_resolved' THEN
      IF v_recipe->>'kind'<>'damage'
         OR v_recipe->'target'->>'role'<>'original_target'
         OR v_trigger->>'actor_role'<>'attacker'
         OR v_trigger->>'activation'<>'automatic'
         OR v_trigger->'conditions'->>'attack_outcome'<>'hit'
         OR coalesce((v_trigger->>'consume_on_trigger')::boolean,false) IS DISTINCT FROM true
         OR NOT (v_effect_input ? 'attack_instance_id') THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
          'error_code','SPELL_ATTACK_FOLLOWUP_RECIPE_UNSUPPORTED','effect_id',v_effect_id);
      END IF;
      v_attack_instance_id:=v_effect_input->>'attack_instance_id';
      SELECT value INTO v_attack_match FROM jsonb_array_elements(v_normalized_attacks)
       WHERE value->>'attack_instance_id'=v_attack_instance_id
         AND value->>'target_actor_id'=v_target_id
         AND value->>'effect_id'=v_trigger->>'armed_by_effect_id'
         AND value->>'outcome'='hit';
      IF v_attack_match IS NULL THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
          'error_code','SPELL_DAMAGE_WITHOUT_VERIFIED_HIT','effect_id',v_effect_id);
      END IF;
    ELSIF v_trigger->>'event_type'='spell_cast' THEN
      IF current_setting('gm_combat.save_receipt_validated',true)='batch' THEN
        IF v_recipe->'save' IS NULL OR v_recipe->'save'='null'::jsonb
           OR NOT ((v_recipe->'target'->>'role'='all_eligible_creatures'
                    AND jsonb_typeof(v_recipe->'target'->'area')='object')
               OR (v_recipe->'target'->>'role'='selected_target'
                    AND v_recipe->'target'->'count'->>'unit'='creatures'
                    AND coalesce(v_recipe->'target'->'count'->>'maximum','') ~ '^[2-9][0-9]?$')) THEN
          RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
            'error_code','SPELL_AREA_SAVE_TARGET_RECIPE_UNSUPPORTED','effect_id',v_effect_id);
        END IF;
      ELSIF v_recipe->'target'->>'role'<>'selected_target'
         OR coalesce(v_recipe->'target'->'count'->>'minimum','0')<>'1'
         OR coalesce(v_recipe->'target'->'count'->>'maximum','0')<>'1' THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
          'error_code','SPELL_DIRECT_DAMAGE_TARGET_UNSUPPORTED','effect_id',v_effect_id);
      END IF;
      v_attack_instance_id:=NULL;
      IF v_recipe->>'kind'='attack' THEN
        SELECT value INTO v_attack_match FROM jsonb_array_elements(v_normalized_attacks)
         WHERE value->>'effect_id'=v_effect_id AND value->>'target_actor_id'=v_target_id
           AND value->>'outcome'='hit';
        IF v_attack_match IS NULL OR v_attack_match->>'attack_instance_id'
           IS DISTINCT FROM v_effect_input->>'attack_instance_id' THEN
          RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
            'error_code','SPELL_DAMAGE_WITHOUT_VERIFIED_HIT','effect_id',v_effect_id);
        END IF;
        v_attack_instance_id:=v_effect_input->>'attack_instance_id';
      END IF;
    ELSE
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_DAMAGE_TRIGGER_UNSUPPORTED','effect_id',v_effect_id);
    END IF;

    IF v_target_id IS NULL OR length(v_target_id) NOT BETWEEN 1 AND 100 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_DAMAGE_TARGET_INVALID');
    END IF;
    IF current_setting('gm_combat.save_receipt_validated',true)='batch' THEN
      IF (v_effect_id||':'||v_target_id)=ANY(v_seen_effect_targets) THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
          'error_code','SPELL_AREA_DUPLICATE_EFFECT_TARGET');
      END IF;
      v_seen_effect_targets:=array_append(v_seen_effect_targets,v_effect_id||':'||v_target_id);
    ELSE
      IF v_effect_id=ANY(v_seen_effect_ids) THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
          'error_code','SPELL_MULTITARGET_EFFECT_UNSUPPORTED');
      END IF;
      v_seen_effect_ids:=array_append(v_seen_effect_ids,v_effect_id);
    END IF;
    v_child_effects:=v_child_effects||jsonb_build_array(jsonb_build_object(
      'type','damage','target_actor_id',v_target_id,'source_actor_id',p_caster_member_id::text,
      'amount',v_amount,'damage_type',v_damage_type,'magical',true
    ));
    v_effect_results:=v_effect_results||jsonb_build_array(jsonb_build_object(
      'effect_id',v_effect_id,'target_actor_id',v_target_id,'amount',v_amount,
      'damage_type',v_damage_type,'attack_instance_id',v_attack_instance_id
    ));
  END LOOP;

  -- Every effect must have an implemented handler; a hit-triggered damage
  -- child cannot be silently omitted from the committed cast.
  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
  LOOP
    IF coalesce(v_recipe->>'kind','') NOT IN ('attack','damage') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_EFFECT_HANDLER_UNSUPPORTED','effect_id',v_recipe->>'effect_id',
        'effect_kind',v_recipe->>'kind');
    END IF;
    IF v_recipe->>'kind'='damage' AND v_recipe->'trigger'->>'event_type'='spell_cast'
       AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v_effect_results) x(value)
         WHERE x.value->>'effect_id'=v_recipe->>'effect_id') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_REQUIRED_DAMAGE_EFFECT_MISSING','effect_id',v_recipe->>'effect_id');
    END IF;
    IF v_recipe->>'kind'='damage' AND v_recipe->'trigger'->>'event_type'='attack_resolved'
       AND EXISTS(SELECT 1 FROM jsonb_array_elements(v_normalized_attacks) a(value)
         WHERE a.value->>'effect_id'=v_recipe->'trigger'->>'armed_by_effect_id'
           AND a.value->>'outcome'='hit')
       AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v_effect_results) x(value)
         WHERE x.value->>'effect_id'=v_recipe->>'effect_id') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_REQUIRED_DAMAGE_EFFECT_MISSING','effect_id',v_recipe->>'effect_id');
    END IF;
    IF v_recipe->>'kind'='attack' AND v_recipe->'damage' IS NOT NULL
       AND v_recipe->'damage'<>'null'::jsonb
       AND EXISTS(SELECT 1 FROM jsonb_array_elements(v_normalized_attacks) a(value)
         WHERE a.value->>'effect_id'=v_recipe->>'effect_id' AND a.value->>'outcome'='hit')
       AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v_effect_results) x(value)
         WHERE x.value->>'effect_id'=v_recipe->>'effect_id') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_REQUIRED_DAMAGE_EFFECT_MISSING','effect_id',v_recipe->>'effect_id');
    END IF;
  END LOOP;

  IF v_spell.casting_time_kind='action' THEN
    v_turn_action:=true; v_turn_bonus:=false;
  ELSE
    v_turn_action:=false; v_turn_bonus:=true;
  END IF;
  v_old_concentration:=nullif(v_spellcasting->>'concentration','');
  v_new_spellcasting:=v_spellcasting;
  IF v_spell_level>0 THEN
    v_used_slots:=jsonb_set(v_used_slots,ARRAY[p_slot_level::text],to_jsonb(v_slot_used+1),true);
    v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{usedSlots}',v_used_slots,true);
  END IF;
  IF v_spell.concentration THEN
    v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{concentration}',to_jsonb(p_spell_id),true);
    v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{concentrationStartedAt}',to_jsonb(v_now::text),true);
    v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{concentrationDurationMultiplier}','1'::jsonb,true);
  END IF;
  v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{updatedAt}',to_jsonb(v_now::text),true);
  -- The player row remains locked FOR UPDATE from the start of this operation.
  -- Preserve its complete verified JSON document, patching only spellcasting;
  -- the table guard is bypassed only by this transaction-local owner marker.
  v_character:=jsonb_set(v_character,'{spellcasting}',v_new_spellcasting,true);
  IF jsonb_typeof(v_character) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_CHARACTER_PATCH_INVALID: base_type=%, next_spellcasting_type=%, computed_type=%, spellcasting_type=%, used_slots_type=%',
      jsonb_typeof(v_player.character),jsonb_typeof(v_new_spellcasting),
      jsonb_typeof(jsonb_set(v_player.character,'{spellcasting}',v_new_spellcasting,true)),
      jsonb_typeof(v_spellcasting),jsonb_typeof(v_used_slots);
  END IF;
  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  UPDATE public.dnd_players
     SET character=v_character
   WHERE id=p_caster_member_id AND room_id=p_room_id;

  UPDATE gm_combat.turn_economy
     SET action_used=CASE WHEN v_turn_action THEN true ELSE action_used END,
         bonus_action_used=CASE WHEN v_turn_bonus THEN true ELSE bonus_action_used END,
         bonus_action_spell_cast=CASE WHEN v_turn_bonus THEN true ELSE bonus_action_spell_cast END,
         leveled_spell_cast=CASE WHEN v_spell_level>0 THEN true ELSE leveled_spell_cast END,
         action_spell_cast=CASE WHEN v_turn_action THEN true ELSE action_spell_cast END,
         revision=revision+1,updated_at=v_now
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id;

  IF jsonb_array_length(v_child_effects)>0 THEN
    v_child_idempotency:=left(p_idempotency_key,145)||':spell-effects';
    v_child_result:=public.gm_v5_apply_combat_effects_v1(
      p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,p_gm_user_id,
      v_child_command_id,p_operation_id,gen_random_uuid(),v_child_idempotency,
      p_request_digest,v_child_effects
    );
    IF v_child_result->>'status'<>'committed' THEN
      RAISE EXCEPTION 'V5_SPELL_CAST_CHILD_EFFECT_COMMIT_FAILED: %',v_child_result->>'error_code';
    END IF;
    SELECT coalesce(array_agg(value::uuid),'{}'::uuid[]) INTO v_child_event_ids
      FROM jsonb_array_elements_text(v_child_result->'committed_event_ids') e(value);
    v_post_effect_revision:=(v_child_result->>'resulting_revision')::bigint;
  ELSE
    v_post_effect_revision:=p_expected_revision;
  END IF;

  SELECT * INTO v_caster_state FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_caster_member_id::text FOR UPDATE;
  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(coalesce(resource_snapshot,'{}'::jsonb),
           '{spellcasting}',v_new_spellcasting,true),
         state_revision=state_revision+1,updated_at=v_now
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_caster_member_id::text;

  v_new_revision:=v_post_effect_revision+1;
  UPDATE gm_combat.encounters SET revision=v_new_revision,updated_at=v_now
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id;

  v_spell_event_id:=gen_random_uuid();
  v_event_payload:=jsonb_build_object(
    'operation_id',p_operation_id,'caster_member_id',p_caster_member_id,
    'spell_id',p_spell_id,'spell_name_tr',v_spell.name_tr,'spell_level',v_spell_level,
    'slot_level',p_slot_level,'slot_consumed',v_spell_level>0,
    'casting_time',v_spell.casting_time_kind,'concentration',v_spell.concentration,
    'replaced_concentration',v_old_concentration,
    'concentration_now',CASE WHEN v_spell.concentration THEN p_spell_id ELSE v_old_concentration END,
    'attack_results',v_normalized_attacks,'effects',v_effect_results,
    'component_validation','gm_attested','status','committed'
  );
  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES (
    v_spell_event_id,p_operation_id,p_command_id,p_encounter_id,p_world_id,p_campaign_id,p_room_id,
    v_new_revision,1,'combat.spell.cast',v_event_payload,'room'
  );
  INSERT INTO gm_combat.transactional_outbox(
    event_id,aggregate_id,world_id,campaign_id,room_id,aggregate_revision,topic,payload,status
  ) VALUES (
    v_spell_event_id,p_encounter_id,p_world_id,p_campaign_id,p_room_id,v_new_revision,
    'combat.spell.cast',
    jsonb_build_object('event_id',v_spell_event_id,'encounter_id',p_encounter_id,
      'aggregate_revision',v_new_revision,'event_type','combat.spell.cast','spell_cast',v_event_payload),
    'pending'
  );

  v_event_ids:=v_child_event_ids||ARRAY[v_spell_event_id];
  v_receipt:=jsonb_build_object(
    'status','committed','operation_id',p_operation_id,'spell_id',p_spell_id,
    'caster_member_id',p_caster_member_id,'spell_level',v_spell_level,'slot_level',p_slot_level,
    'slot_consumed',v_spell_level>0,'casting_time',v_spell.casting_time_kind,
    'replaced_concentration',v_old_concentration,
    'concentration',CASE WHEN v_spell.concentration THEN p_spell_id ELSE v_old_concentration END,
    'attack_results',v_normalized_attacks,'effects',v_effect_results,
    'child_effect_result',v_child_result,'resulting_revision',v_new_revision
  );
  INSERT INTO gm_combat.owner_command_receipts(
    command_id,operation_id,room_id,world_id,campaign_id,request_id,
    idempotency_key,request_digest,status,result_id,resulting_revision,
    committed_event_ids,receipt
  ) VALUES (
    p_command_id,p_operation_id,p_room_id,p_world_id,p_campaign_id,p_request_id,
    p_idempotency_key,p_request_digest,'committed',v_result_id,v_new_revision,
    v_event_ids,v_receipt
  );

  RETURN jsonb_build_object(
    'contract_version','GM_OWNER_RESULT_V1','status','committed',
    'request_id',p_request_id,'command_id',p_command_id,'operation_id',p_operation_id,
    'request_digest',p_request_digest,'result_id',v_result_id,'owner_engine','combat',
    'spell_id',p_spell_id,'slot_level',p_slot_level,'resulting_revision',v_new_revision,
    'committed_event_ids',to_jsonb(v_event_ids),'receipt',v_receipt,
    'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
      'action','query_operation','retry_after_ms',0),
    'completed_at',v_now
  );
END;
$fn$;

ALTER FUNCTION public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb) TO service_role;

NOTIFY pgrst,'reload schema';
COMMIT;
);
    v_slot_scale:=v_effect->'damage'->'per_slot_level';
    IF v_base_match IS NULL OR jsonb_typeof(v_slot_scale) IS DISTINCT FROM 'object'
       OR coalesce(v_slot_scale->>'type','')<>coalesce(v_effect->'damage'->>'type','') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_AREA_SAVE_SLOT_SCALING_INVALID');
    END IF;
    v_slot_match:=regexp_match(v_slot_scale->>'dice','^([1-9][0-9]?)d(4|6|8|10|12|20)$');
    IF v_slot_match IS NULL OR v_slot_match[2]<>v_base_match[2]
       OR p_slot_level<v_spell.spell_level THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_AREA_SAVE_SLOT_SCALING_INVALID');
    END IF;
    v_formula:=((v_base_match[1]::integer
      +(p_slot_level-v_spell.spell_level)*v_slot_match[1]::integer))::text||'d'||v_base_match[2];
  END IF;
  v_match:=regexp_match(v_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');
  IF v_match IS NULL THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_AREA_SAVE_DAMAGE_FORMULA_INVALID');
  END IF;

  SELECT * INTO v_damage FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_area_receipt_id AND room_id=p_room_id
     AND member_id=p_caster_member_id AND spell_id=p_spell_id
     AND effect_id=v_effect->>'effect_id' AND kind='damage' AND scope='effect'
     AND target_actor_id='effect:'||(v_effect->>'effect_id')
   FOR UPDATE;
  IF NOT FOUND OR v_damage.caster_member_id IS DISTINCT FROM p_caster_member_id
     OR v_damage.caster_sheet_revision IS DISTINCT FROM v_binding.revision
     OR v_damage.caster_state_revision IS DISTINCT FROM v_caster.state_revision
     OR v_damage.target_state_revision IS DISTINCT FROM v_caster.state_revision
     OR v_damage.sheet_revision IS DISTINCT FROM v_binding.revision
     OR v_damage.encounter_id IS DISTINCT FROM p_encounter_id
     OR v_damage.encounter_revision IS DISTINCT FROM p_expected_revision
     OR v_damage.critical IS DISTINCT FROM false
     OR v_damage.dice_expression IS DISTINCT FROM v_formula
     OR v_damage.total IS NULL THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_AREA_SHARED_DAMAGE_RECEIPT_INVALID');
  END IF;
  SELECT count(*),
         coalesce(sum(CASE WHEN d.value ~ '^[0-9]+$' THEN d.value::integer ELSE 0 END),0),
         coalesce(bool_and(CASE WHEN d.value ~ '^[0-9]+$'
           THEN d.value::integer BETWEEN 1 AND (v_match[2])::integer ELSE false END),false)
    INTO v_dice_count,v_dice_total,v_dice_valid
    FROM jsonb_array_elements_text(v_damage.dice) d(value);
  IF NOT v_dice_valid OR v_dice_count<>(v_match[1])::integer
     OR v_dice_total IS DISTINCT FROM v_damage.total THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_AREA_SHARED_DAMAGE_DICE_INVALID');
  END IF;

  SELECT count(*) INTO v_save_count FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_area_receipt_id AND room_id=p_room_id
     AND member_id=p_caster_member_id AND spell_id=p_spell_id
     AND effect_id=v_effect->>'effect_id' AND kind='saving_throw' AND scope='target';
  SELECT count(*) INTO v_damage_count FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_area_receipt_id AND room_id=p_room_id
     AND member_id=p_caster_member_id AND spell_id=p_spell_id
     AND effect_id=v_effect->>'effect_id' AND kind='damage' AND scope='effect';
  IF v_save_count<>cardinality(p_target_actor_ids) OR v_damage_count<>1 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_AREA_SAVE_RECEIPT_SET_INCOMPLETE');
  END IF;

  v_ability:=gm_combat.normalize_ability_2014(v_effect->'save'->>'ability');
  IF v_ability IS NULL OR v_parent.result->>'save_ability' IS DISTINCT FROM v_ability THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_AREA_SAVE_ABILITY_MISMATCH');
  END IF;

  FOR v_target_id IN SELECT value FROM unnest(p_target_actor_ids) x(value)
  LOOP
    SELECT * INTO v_save FROM gm_s02.spell_roll_receipts
     WHERE parent_receipt_id=p_s02_area_receipt_id AND room_id=p_room_id
       AND member_id=p_caster_member_id AND spell_id=p_spell_id
       AND effect_id=v_effect->>'effect_id' AND kind='saving_throw'
       AND scope='target' AND target_actor_id=v_target_id
     FOR UPDATE;
    IF NOT FOUND OR v_save.ability IS DISTINCT FROM v_ability
       OR v_save.save_dc IS DISTINCT FROM (v_parent.result->>'save_dc')::integer
       OR v_save.caster_member_id IS DISTINCT FROM p_caster_member_id
       OR v_save.caster_sheet_revision IS DISTINCT FROM v_binding.revision
       OR v_save.caster_state_revision IS DISTINCT FROM v_caster.state_revision
       OR v_save.encounter_id IS DISTINCT FROM p_encounter_id
       OR v_save.encounter_revision IS DISTINCT FROM p_expected_revision
       OR v_save.success IS NULL OR v_save.natural_roll NOT BETWEEN 1 AND 20 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_AREA_TARGET_SAVE_RECEIPT_INVALID','target_id',v_target_id);
    END IF;

    SELECT * INTO v_target FROM gm_combat.combatant_states
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_target_id
     FOR UPDATE;
    IF NOT FOUND OR v_target.actor_type NOT IN ('player','npc')
       OR v_target.state_revision IS DISTINCT FROM v_save.target_state_revision
       OR v_target.source_revision IS DISTINCT FROM v_save.sheet_revision THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
        'error_code','SPELL_AREA_TARGET_REVISION_CHANGED','target_id',v_target_id);
    END IF;
    IF v_target.actor_type='player' THEN
      SELECT * INTO v_target_player FROM public.dnd_players
       WHERE id=v_target_id::uuid AND room_id=p_room_id AND role='player' FOR SHARE;
      SELECT * INTO v_target_binding FROM gm_s02.bindings
       WHERE room_id=p_room_id AND member_id=v_target_id::uuid FOR SHARE;
      IF v_target_player.id IS NULL OR v_target_binding.member_id IS NULL
         OR v_target_binding.revision IS DISTINCT FROM v_save.sheet_revision
         OR v_target_binding.approved_revision IS DISTINCT FROM v_target_binding.revision
         OR gm_s02.character_roll_signature(v_target_player.character)
              IS DISTINCT FROM gm_s02.character_roll_signature(v_target_binding.approved_sheet) THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
          'error_code','SPELL_AREA_TARGET_PLAYER_APPROVAL_CHANGED','target_id',v_target_id);
      END IF;
    ELSE
      SELECT * INTO v_npc FROM gm_combat.npc_combat_profiles
       WHERE room_id=p_room_id AND actor_id=v_target_id
         AND revision=v_target.source_revision AND approved_at IS NOT NULL FOR SHARE;
      IF NOT FOUND OR v_target.sheet_snapshot IS DISTINCT FROM v_npc.profile THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
          'error_code','SPELL_AREA_TARGET_NPC_PROFILE_CHANGED','target_id',v_target_id);
      END IF;
    END IF;

    SELECT value INTO v_target_result FROM jsonb_array_elements(v_parent.result->'target_results')
     WHERE value->>'target_id'=v_target_id;
    IF v_target_result IS NULL
       OR v_target_result->>'receipt_id' IS DISTINCT FROM v_save.receipt_id::text
       OR v_target_result->>'ability' IS DISTINCT FROM v_save.ability
       OR (v_target_result->>'save_dc')::integer IS DISTINCT FROM v_save.save_dc
       OR (v_target_result->>'target_state_revision')::bigint IS DISTINCT FROM v_save.target_state_revision
       OR (v_target_result->>'sheet_revision')::bigint IS DISTINCT FROM v_save.sheet_revision
       OR (v_target_result->>'natural')::integer IS DISTINCT FROM v_save.natural_roll
       OR (v_target_result->>'total')::integer IS DISTINCT FROM v_save.total
       OR (v_target_result->>'success')::boolean IS DISTINCT FROM v_save.success
       OR (coalesce((v_target_result->>'auto_failure')::boolean,false)
           AND v_save.success IS DISTINCT FROM false)
       OR (NOT coalesce((v_target_result->>'auto_failure')::boolean,false)
           AND v_save.success IS DISTINCT FROM (v_save.total>=v_save.save_dc)) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_AREA_TARGET_SAVE_RESULT_BINDING_INVALID','target_id',v_target_id);
    END IF;

    v_outcome:=CASE WHEN v_save.success
      THEN v_effect->'save'->>'damage_on_success'
      ELSE v_effect->'save'->>'damage_on_failure' END;
    v_expected_amount:=CASE v_outcome WHEN 'none' THEN 0
      WHEN 'half' THEN floor(v_damage.total/2.0)::integer
      WHEN 'full' THEN v_damage.total ELSE -1 END;
    SELECT value INTO v_effect_input FROM jsonb_array_elements(p_effects)
     WHERE value->>'target_actor_id'=v_target_id;
    IF v_effect_input IS NULL
       OR (SELECT count(*) FROM jsonb_array_elements(p_effects)
            WHERE value->>'target_actor_id'=v_target_id)<>1
       OR (SELECT count(*) FROM jsonb_object_keys(v_effect_input))<>4
       OR v_effect_input->>'effect_id' IS DISTINCT FROM v_effect->>'effect_id'
       OR v_effect_input->>'damage_type' IS DISTINCT FROM v_effect->'damage'->>'type'
       OR coalesce(v_effect_input->>'amount','') !~ '^[0-9]{1,5}$'
       OR (v_effect_input->>'amount')::integer IS DISTINCT FROM v_expected_amount THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_AREA_TARGET_EFFECT_DRAFT_MISMATCH','target_id',v_target_id);
    END IF;

    v_name:=coalesce(v_target.display_name,v_target_id);
    v_names:=array_append(v_names,
      v_name||': '||(CASE WHEN v_save.success THEN 'başarılı' ELSE 'başarısız' END)||
      ' ('||v_save.total::text||', DC '||v_save.save_dc::text||')');
  END LOOP;

  PERFORM set_config('gm_combat.save_receipt_validated','batch',true);
  v_result:=public.gm_v5_cast_spell_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
    p_expected_character_revision,p_expected_turn_revision,p_gm_user_id,
    p_caster_member_id,p_command_id,p_operation_id,p_request_id,p_idempotency_key,
    p_request_digest,p_spell_id,p_slot_level,p_components_validated,'[]'::jsonb,p_effects
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN RETURN v_result; END IF;

  IF p_spell_id='burning_hands' AND cardinality(v_object_ids)>0 THEN
    SELECT jsonb_set(
      v_scene.scene_json,
      '{entities}',
      coalesce(jsonb_agg(
        CASE WHEN entity.value->>'id'=ANY(v_object_ids) THEN
          jsonb_set(
            entity.value,
            '{state}',
            jsonb_set(
              jsonb_set(coalesce(entity.value->'state','{}'::jsonb),
                '{burning}','true'::jsonb,true),
              '{ignitedBy}',to_jsonb('burning_hands'::text),true
            ),
            true
          )
        ELSE entity.value END
        ORDER BY entity.ordinality
      ),'[]'::jsonb),
      true
    )
    INTO v_scene_json_new
    FROM jsonb_array_elements(v_scene.scene_json->'entities')
      WITH ORDINALITY AS entity(value,ordinality);

    SELECT count(*) INTO v_ignited_object_count
      FROM jsonb_array_elements(v_scene_json_new->'entities') entity(value)
     WHERE entity.value->>'id'=ANY(v_object_ids)
       AND entity.value->'state'->>'burning'='true'
       AND entity.value->'state'->>'ignitedBy'='burning_hands';
    IF v_ignited_object_count<>cardinality(v_object_ids) THEN
      RAISE EXCEPTION 'SPELL_AREA_OBJECT_IGNITION_SCENE_WRITE_SET_INCOMPLETE';
    END IF;

    v_next_scene_revision:=v_scene.revision+1;
    v_scene_digest:=encode(sha256(convert_to(v_scene_json_new::text,'UTF8')),'hex');
    UPDATE gm_scene.room_scenes
       SET revision=v_next_scene_revision,scene_json=v_scene_json_new,
           scene_digest=v_scene_digest,updated_by=p_caster_member_id,updated_at=v_now
     WHERE room_id=p_room_id AND revision=v_scene.revision;
    IF NOT FOUND THEN RAISE EXCEPTION 'SPELL_AREA_OBJECT_IGNITION_SCENE_REVISION_RACE'; END IF;

    INSERT INTO gm_scene.scene_revision_events(
      room_id,revision,request_id,member_id,scene_digest,event_kind
    ) VALUES (
      p_room_id,v_next_scene_revision,p_request_id,p_caster_member_id,
      v_scene_digest,'scene.spell_ignition'
    );
  ELSE
    v_next_scene_revision:=v_scene.revision;
  END IF;

  v_result:=v_result||jsonb_build_object(
    'ignited_object_entity_ids',to_jsonb(v_object_ids),
    'ignited_object_count',cardinality(v_object_ids),
    'scene_revision',v_next_scene_revision
  );

  UPDATE gm_s02.spell_roll_receipts SET operation_id=p_operation_id,
    request_digest=p_request_digest,applied_at=v_now
   WHERE parent_receipt_id=p_s02_area_receipt_id
     AND operation_id IS NULL AND request_digest IS NULL AND applied_at IS NULL;
  GET DIAGNOSTICS v_row_count = ROW_COUNT;
  IF v_row_count<>cardinality(p_target_actor_ids)+1 THEN
    RAISE EXCEPTION 'S02_SPELL_AREA_RECEIPT_CONSUMPTION_ATOMICITY_FAILED';
  END IF;

  UPDATE gm_s02.receipts SET spell_cast_applied_at=v_now,
    spell_cast_operation_id=p_operation_id,spell_cast_request_digest=p_request_digest,
    spell_cast_apply_result=v_result
   WHERE id=p_s02_area_receipt_id AND spell_cast_applied_at IS NULL
     AND spell_cast_operation_id IS NULL AND spell_cast_request_digest IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_SPELL_AREA_PARENT_CONSUMPTION_RACE'; END IF;

  v_message:='Alan büyüsü kurtulma atışları · '||coalesce(nullif(array_to_string(v_names,' | '),''),'Kurtarma hedefi yok')
    ||' · Ortak hasar: '||v_damage.dice_expression||' = '||v_damage.total
    ||' '||coalesce(v_effect->'damage'->>'type','hasar')||'.';
  IF p_spell_id='burning_hands' THEN
    v_message:=v_message||' · Tutuşan nesne: '||cardinality(v_object_ids)||'.';
  END IF;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(p_room_id,(SELECT turn_no FROM public.dnd_rooms WHERE id=p_room_id),
    p_caster_member_id,'roll',v_message,'party');

  RETURN v_result||jsonb_build_object('save_receipt_id',p_s02_area_receipt_id,
    'damage_receipt_id',v_damage.receipt_id,'target_actor_ids',to_jsonb(p_target_actor_ids),
    'target_save_results',v_parent.result->'target_results','shared_damage',v_damage.total,
    'replayed',false);
END;
$fn$;


ALTER FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb) TO service_role;

CREATE OR REPLACE FUNCTION public.gm_v5_cast_spell_v1(
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_gm_user_id uuid,p_caster_member_id uuid,p_command_id uuid,p_operation_id uuid,p_request_id uuid,
  p_idempotency_key text,p_request_digest text,p_spell_id text,p_slot_level integer,
  p_components_validated boolean,p_attack_results jsonb,p_effects jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_existing gm_combat.owner_command_receipts%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_player public.dnd_players%ROWTYPE;
  v_binding record;
  v_caster_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_spell gm_combat.spell_catalog_v1%ROWTYPE;
  v_spellcasting jsonb;
  v_used_slots jsonb;
  v_created_slots jsonb;
  v_new_spellcasting jsonb;
  v_character jsonb;
  v_class text;
  v_subclass text;
  v_character_level integer;
  v_spell_level integer;
  v_spell_access boolean:=false;
  v_has_components boolean:=false;
  v_old_concentration text;
  v_new_revision bigint;
  v_post_effect_revision bigint;
  v_child_result jsonb;
  v_child_effects jsonb:='[]'::jsonb;
  v_normalized_attacks jsonb:='[]'::jsonb;
  v_attack_input jsonb;
  v_effect_input jsonb;
  v_recipe jsonb;
  v_source_recipe jsonb;
  v_trigger jsonb;
  v_attack_match jsonb;
  v_effect_id text;
  v_target_id text;
  v_attack_instance_id text;
  v_attack_index integer;
  v_natural integer;
  v_total integer;
  v_target_ac integer;
  v_spell_ability text;
  v_ability_score integer;
  v_ability_modifier integer;
  v_proficiency integer;
  v_hit boolean;
  v_critical boolean;
  v_amount integer;
  v_damage_type text;
  v_slot_total integer;
  v_slot_used integer;
  v_turn_action boolean;
  v_turn_bonus boolean;
  v_spell_event_id uuid:=gen_random_uuid();
  v_result_id uuid:=gen_random_uuid();
  v_child_command_id uuid:=gen_random_uuid();
  v_child_idempotency text;
  v_event_ids uuid[]:=ARRAY[]::uuid[];
  v_child_event_ids uuid[]:=ARRAY[]::uuid[];
  v_event_payload jsonb;
  v_receipt jsonb;
  v_effect_results jsonb:='[]'::jsonb;
  v_now timestamptz:=clock_timestamp();
  v_seen_effect_ids text[]:=ARRAY[]::text[];
  v_seen_effect_targets text[]:=ARRAY[]::text[];
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL OR p_encounter_id IS NULL
     OR p_expected_revision IS NULL OR p_expected_revision<1
     OR p_expected_character_revision IS NULL OR p_expected_character_revision<1
     OR p_expected_turn_revision IS NULL OR p_expected_turn_revision<1
     OR p_gm_user_id IS NULL OR p_caster_member_id IS NULL
     OR p_command_id IS NULL OR p_operation_id IS NULL OR p_request_id IS NULL
     OR p_idempotency_key IS NULL OR length(p_idempotency_key) NOT BETWEEN 8 AND 180
     OR p_request_digest IS NULL OR p_request_digest !~ '^sha256:[0-9a-f]{64}$'
     OR p_spell_id IS NULL OR p_spell_id !~ '^[a-z0-9]+(?:_[a-z0-9]+)*$'
     OR p_slot_level IS NULL OR p_slot_level NOT BETWEEN 0 AND 9
     OR p_components_validated IS DISTINCT FROM true
     OR jsonb_typeof(p_attack_results) IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_attack_results)>20
     OR jsonb_typeof(p_effects) IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_effects)>100 THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_INPUT_INVALID';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||p_room_id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended(
    'gm_combat:spell-cast:'||p_room_id::text||':'||p_idempotency_key,0));
  SELECT * INTO v_existing FROM gm_combat.owner_command_receipts
   WHERE room_id=p_room_id AND idempotency_key=p_idempotency_key FOR UPDATE;
  IF FOUND THEN
    IF v_existing.request_digest<>p_request_digest OR v_existing.command_id<>p_command_id
       OR v_existing.operation_id<>p_operation_id THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
        'error_code','SPELL_CAST_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN jsonb_build_object(
      'contract_version','GM_OWNER_RESULT_V1','status','duplicate',
      'request_id',p_request_id,'original_request_id',v_existing.request_id,
      'command_id',v_existing.command_id,'operation_id',v_existing.operation_id,
      'request_digest',v_existing.request_digest,'result_id',v_existing.result_id,
      'resulting_revision',v_existing.resulting_revision,
      'committed_event_ids',to_jsonb(v_existing.committed_event_ids),
      'receipt',v_existing.receipt,
      'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
        'action','query_operation','retry_after_ms',0)
    );
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id FOR UPDATE;
  IF NOT FOUND OR v_encounter.created_by IS DISTINCT FROM p_gm_user_id
     OR v_encounter.world_id IS DISTINCT FROM p_world_id
     OR v_encounter.campaign_id IS DISTINCT FROM p_campaign_id
     OR v_encounter.status IS DISTINCT FROM 'active'
     OR v_encounter.revision IS DISTINCT FROM p_expected_revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_CAST_ENCOUNTER_REVISION_MISMATCH',
      'current_revision',v_encounter.revision);
  END IF;

  SELECT * INTO v_player FROM public.dnd_players
   WHERE id=p_caster_member_id AND room_id=p_room_id AND role='player' FOR UPDATE;
  IF NOT FOUND OR jsonb_typeof(v_player.character) IS DISTINCT FROM 'object' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_CASTER_NOT_IN_ROOM');
  END IF;
  v_character:=v_player.character;

  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_caster_member_id FOR UPDATE;
  IF NOT FOUND OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_binding.revision IS DISTINCT FROM p_expected_character_revision
     OR v_binding.approved_sheet->'abilityScores' IS DISTINCT FROM v_character->'abilityScores' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_CAST_CHARACTER_APPROVAL_OR_REVISION_MISMATCH');
  END IF;

  SELECT * INTO v_caster_state FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_caster_member_id::text FOR UPDATE;
  IF NOT FOUND OR v_caster_state.actor_type<>'player'
     OR v_caster_state.source_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_CAST_COMBATANT_REVISION_MISMATCH');
  END IF;

  -- D&D 5e 2014: Rage ends concentration and prohibits spellcasting until it ends.
  -- This check lives in the atomic owner path, not the UI or S-02 receipt adapter.
  IF coalesce((v_caster_state.resource_snapshot #>> '{barbarian_rage,active}')::boolean,false) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_WHILE_RAGING');
  END IF;

  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id FOR UPDATE;
  IF NOT FOUND OR v_turn.revision IS DISTINCT FROM p_expected_turn_revision
     OR v_turn.actor_id IS DISTINCT FROM p_caster_member_id::text
     OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM p_caster_member_id::text THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_CAST_TURN_OR_REVISION_MISMATCH',
      'current_turn_revision',v_turn.revision);
  END IF;

  SELECT * INTO v_spell FROM gm_combat.spell_catalog_v1
   WHERE spell_id=p_spell_id AND status='verified' AND ruleset='dnd5e-2014';
  IF NOT FOUND THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_NOT_VERIFIED_IN_2014_CATALOG');
  END IF;
  IF v_spell.casting_time_kind NOT IN ('action','bonus_action') THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_CASTING_TIME_UNSUPPORTED');
  END IF;
  IF coalesce(v_spell.material->>'consumed','false')='true' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_CONSUMED_MATERIAL_OWNER_REQUIRED');
  END IF;

  v_spellcasting:=coalesce(v_character->'spellcasting','{}'::jsonb);
  IF jsonb_typeof(v_spellcasting) IS DISTINCT FROM 'object' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_CHARACTER_SPELLCASTING_INVALID');
  END IF;
  v_class:=coalesce(v_character->>'class',v_binding.approved_sheet->>'class','');
  v_subclass:=coalesce(v_character->>'subclass',v_binding.approved_sheet->>'subclass','');
  IF coalesce(v_character->>'level','') !~ '^[0-9]{1,2}$' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_CHARACTER_LEVEL_INVALID');
  END IF;
  v_character_level:=(v_character->>'level')::integer;
  IF v_character_level NOT BETWEEN 1 AND 20 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_CHARACTER_LEVEL_INVALID');
  END IF;
  v_spell_level:=v_spell.spell_level;
  IF (v_spell_level=0 AND p_slot_level<>0)
     OR (v_spell_level>0 AND p_slot_level<v_spell_level) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_SLOT_LEVEL_INVALID');
  END IF;

  v_spell_access:=
    (v_spell_level=0 AND (coalesce(v_spellcasting->'cantrips','[]'::jsonb) ? p_spell_id
      OR coalesce(v_spellcasting->>'raceCantrip','')=p_spell_id))
    OR (v_spell_level>0 AND (
      coalesce(v_spellcasting->'known','[]'::jsonb) ? p_spell_id
      OR coalesce(v_spellcasting->'prepared','[]'::jsonb) ? p_spell_id
      OR coalesce(v_spellcasting->'bonusPrepared','[]'::jsonb) ? p_spell_id
      OR coalesce(v_spellcasting->'magicalSecrets','[]'::jsonb) ? p_spell_id
    ));
  IF NOT v_spell_access THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_NOT_KNOWN_OR_PREPARED');
  END IF;

  v_has_components:=coalesce((v_spell.components->>'verbal')::boolean,false)
    OR coalesce((v_spell.components->>'somatic')::boolean,false)
    OR coalesce((v_spell.material->>'required')::boolean,false);
  IF v_has_components AND p_components_validated IS DISTINCT FROM true THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_COMPONENTS_NOT_VALIDATED');
  END IF;

  IF v_spell_level>0 THEN
    v_created_slots:=coalesce(v_spellcasting->'createdSlots','{}'::jsonb);
    v_used_slots:=coalesce(v_spellcasting->'usedSlots','{}'::jsonb);
    IF jsonb_typeof(v_created_slots) IS DISTINCT FROM 'object'
       OR jsonb_typeof(v_used_slots) IS DISTINCT FROM 'object'
       OR coalesce(v_used_slots->>p_slot_level::text,'0') !~ '^[0-9]{1,3}$' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_SLOT_COUNTERS_INVALID');
    END IF;
    v_slot_used:=coalesce((v_used_slots->>p_slot_level::text)::integer,0);
    v_slot_total:=gm_combat.spell_slot_total_v1(v_class,v_subclass,v_character_level,p_slot_level,v_created_slots);
    IF v_slot_total<1 OR v_slot_used>=v_slot_total THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','NO_SPELL_SLOT_AVAILABLE','slot_level',p_slot_level);
    END IF;
  END IF;

  IF v_spell.casting_time_kind='action' THEN
    IF v_turn.action_used THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ACTION_ALREADY_USED');
    END IF;
    IF v_spell_level>0 AND v_turn.bonus_action_spell_cast THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','BONUS_ACTION_SPELL_RESTRICTION');
    END IF;
  ELSE
    IF v_turn.bonus_action_used THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_BONUS_ACTION_ALREADY_USED');
    END IF;
    IF v_turn.action_spell_cast OR v_turn.leveled_spell_cast THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','BONUS_ACTION_SPELL_RESTRICTION');
    END IF;
  END IF;

  IF jsonb_typeof(v_spell.effect_recipes) IS DISTINCT FROM 'array'
     OR jsonb_array_length(v_spell.effect_recipes)<1 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_EFFECT_RECIPE_MISSING');
  END IF;
  IF p_spell_id='burning_hands' THEN
    IF jsonb_array_length(v_spell.effect_recipes)<>2
       OR (SELECT count(*) FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
            WHERE recipe.value->>'kind'='damage'
              AND recipe.value->>'effect_id'='burning_hands_cone_dexterity_save_fire_damage')<>1
       OR (SELECT count(*) FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
            WHERE recipe.value->>'kind'='object_ignition'
              AND recipe.value->>'effect_id'='burning_hands_ignite_flammable_objects')<>1 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','BURNING_HANDS_EFFECT_BUNDLE_INVALID');
    END IF;
  ELSIF EXISTS (
    SELECT 1 FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
     WHERE recipe.value->>'kind'='object_ignition'
  ) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_OBJECT_IGNITION_UNSUPPORTED');
  END IF;

  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
  LOOP
    IF v_recipe->>'kind'='object_ignition' THEN
      IF p_spell_id<>'burning_hands'
         OR v_recipe->>'effect_id'<>'burning_hands_ignite_flammable_objects'
         OR v_recipe->'target'->>'entity_type'<>'object'
         OR v_recipe->'target'->>'role'<>'affected_object'
         OR v_recipe->'target'->'area'->>'kind'<>'self'
         OR v_recipe->'target'->'area'->>'shape'<>'cone'
         OR v_recipe->'target'->'area'->'area_size'->>'unit'<>'feet'
         OR v_recipe->'target'->'area'->'area_size'->>'length'<>'15'
         OR v_recipe->'details'->>'excludes_worn_objects'<>'true'
         OR v_recipe->'details'->>'excludes_carried_objects'<>'true'
         OR v_recipe->'details'->>'ignites_flammable_objects'<>'true'
         OR v_recipe->'trigger'->>'event_type'<>'spell_cast'
         OR v_recipe->'trigger'->>'actor_role'<>'caster'
         OR v_recipe->'trigger'->>'activation'<>'automatic' THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
          'error_code','SPELL_OBJECT_IGNITION_RECIPE_INVALID');
      END IF;
      CONTINUE;
    END IF;
    IF coalesce(v_recipe->>'kind','') NOT IN ('attack','damage')
       OR coalesce(v_recipe->'target'->>'entity_type','')<>'creature'
       OR coalesce(v_recipe->'target'->>'role','') NOT IN ('selected_target','original_target','all_eligible_creatures')
       OR ((v_recipe->'target'->'area' IS NOT NULL AND v_recipe->'target'->'area'<>'null'::jsonb)
          AND current_setting('gm_combat.save_receipt_validated',true) IS DISTINCT FROM 'batch')
       OR (v_recipe->'target'->>'role'='all_eligible_creatures'
          AND current_setting('gm_combat.save_receipt_validated',true) IS DISTINCT FROM 'batch')
       OR (v_recipe->'save' IS NOT NULL AND v_recipe->'save'<>'null'::jsonb AND current_setting('gm_combat.save_receipt_validated',true) IS DISTINCT FROM 'on')
       OR (v_recipe->'details' IS NOT NULL AND v_recipe->'details'<>'null'::jsonb
          AND v_recipe->'details'<>'{}'::jsonb)
       OR v_recipe->'trigger' IS NULL THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_EFFECT_HANDLER_UNSUPPORTED','effect_id',v_recipe->>'effect_id',
        'effect_kind',v_recipe->>'kind');
    END IF;
    IF v_recipe->>'kind'='attack'
       AND (v_recipe->'trigger'->>'event_type'<>'spell_cast'
         OR v_recipe->'target'->>'role'<>'selected_target'
         OR coalesce(v_recipe->'target'->'count'->>'minimum','0')<>'1'
         OR coalesce(v_recipe->'target'->'count'->>'maximum','0')<>'1'
         OR jsonb_typeof(v_recipe->'attack') IS DISTINCT FROM 'object'
         OR coalesce((v_recipe->'attack'->>'attacks_per_cast')::integer,1)<>1
         OR (v_recipe->'scaling' IS NOT NULL AND v_recipe->'scaling'<>'null'::jsonb
            AND jsonb_typeof(v_recipe->'scaling')<>'array')
         OR coalesce(jsonb_array_length(CASE WHEN jsonb_typeof(v_recipe->'scaling')='array'
             THEN v_recipe->'scaling' ELSE '[]'::jsonb END),0)>0) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_ATTACK_RECIPE_UNSUPPORTED','effect_id',v_recipe->>'effect_id');
    END IF;
    IF v_recipe->>'kind'='damage' AND v_recipe->'trigger'->>'event_type' NOT IN ('spell_cast','attack_resolved') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_DAMAGE_TRIGGER_UNSUPPORTED','effect_id',v_recipe->>'effect_id');
    END IF;
  END LOOP;

  v_spell_ability:=lower(coalesce(nullif(v_spellcasting->>'castingAbility',''),
    CASE v_class
      WHEN 'Bard' THEN 'cha' WHEN 'Cleric' THEN 'wis' WHEN 'Druid' THEN 'wis'
      WHEN 'Paladin' THEN 'cha' WHEN 'Ranger' THEN 'wis' WHEN 'Sorcerer' THEN 'cha'
      WHEN 'Warlock' THEN 'cha' WHEN 'Wizard' THEN 'int'
      WHEN 'Fighter' THEN CASE WHEN v_subclass='eldritch_knight' THEN 'int' ELSE NULL END
      WHEN 'Rogue' THEN CASE WHEN v_subclass='arcane_trickster' THEN 'int' ELSE NULL END
      ELSE NULL END));
  IF v_spell_ability IS NOT NULL AND v_spell_ability NOT IN ('str','dex','con','int','wis','cha') THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CASTING_ABILITY_INVALID');
  END IF;
  v_proficiency:=2+floor((v_character_level-1)::numeric/4)::integer;

  FOR v_attack_input IN SELECT value FROM jsonb_array_elements(p_attack_results)
  LOOP
    IF jsonb_typeof(v_attack_input) IS DISTINCT FROM 'object'
       OR (SELECT count(*) FROM jsonb_object_keys(v_attack_input))<>5
       OR NOT (v_attack_input ?& ARRAY['effect_id','attack_instance_id','target_actor_id','natural','total']) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_RESULT_INVALID');
    END IF;
    v_effect_id:=v_attack_input->>'effect_id';
    v_attack_instance_id:=v_attack_input->>'attack_instance_id';
    v_target_id:=v_attack_input->>'target_actor_id';
    IF v_effect_id IS NULL OR v_attack_instance_id IS NULL OR v_target_id IS NULL
       OR coalesce(v_attack_input->>'natural','') !~ '^[0-9]{1,2}$'
       OR coalesce(v_attack_input->>'total','') !~ '^[0-9]{1,5}$' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_RESULT_INVALID');
    END IF;
    v_natural:=(v_attack_input->>'natural')::integer;
    v_total:=(v_attack_input->>'total')::integer;
    IF v_natural NOT BETWEEN 1 AND 20 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_NATURAL_INVALID');
    END IF;
    SELECT value INTO v_source_recipe FROM jsonb_array_elements(v_spell.effect_recipes)
      WHERE value->>'effect_id'=v_effect_id AND value->>'kind'='attack';
    IF v_source_recipe IS NULL OR v_source_recipe->'trigger'->>'event_type'<>'spell_cast'
       OR v_source_recipe->'target'->>'role'<>'selected_target' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_SOURCE_EFFECT_INVALID');
    END IF;
    IF v_attack_instance_id IS DISTINCT FROM v_effect_id||':attack:1'
       OR EXISTS(SELECT 1 FROM jsonb_array_elements(v_normalized_attacks) a(value)
          WHERE a.value->>'effect_id'=v_effect_id
             OR a.value->>'attack_instance_id'=v_attack_instance_id) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_INSTANCE_ID_INVALID');
    END IF;
    v_attack_index:=substring(v_attack_instance_id from length(v_effect_id)+9)::integer;
    SELECT * INTO v_target_state FROM gm_combat.combatant_states
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_target_id FOR SHARE;
    IF NOT FOUND OR v_target_state.actor_type NOT IN ('player','npc') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_TARGET_NOT_IN_ENCOUNTER');
    END IF;
    v_target_ac:=v_target_state.armor_class;
    IF v_spell_ability IS NULL
       OR coalesce(v_binding.approved_sheet->'abilityScores'->>v_spell_ability,'') !~ '^[0-9]{1,2}$' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_ATTACK_ABILITY_UNAVAILABLE');
    END IF;
    v_ability_score:=(v_binding.approved_sheet->'abilityScores'->>v_spell_ability)::integer;
    IF v_ability_score NOT BETWEEN 3 AND 30 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_ABILITY_SCORE_INVALID');
    END IF;
    v_ability_modifier:=floor((v_ability_score-10)::numeric/2)::integer;
    IF v_total<>v_natural+v_ability_modifier+v_proficiency THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_TOTAL_MISMATCH');
    END IF;
    v_hit:=v_natural<>1 AND (v_natural=20 OR v_total>=v_target_ac);
    v_critical:=v_natural=20;
    v_normalized_attacks:=v_normalized_attacks||jsonb_build_array(jsonb_build_object(
      'effect_id',v_effect_id,'attack_instance_id',v_attack_instance_id,'target_actor_id',v_target_id,
      'natural',v_natural,'total',v_total,'target_ac',v_target_ac,
      'outcome',CASE WHEN v_hit THEN 'hit' ELSE 'miss' END,'critical',v_critical,
      'ability',v_spell_ability,'ability_modifier',v_ability_modifier,'proficiency_bonus',v_proficiency,
      'roll_authority','gm_attested'
    ));
  END LOOP;

  -- Every immediate attack recipe must have exactly one GM-attested first attack.
  -- This v1 cast owner rejects scaled/multi-beam recipes rather than accepting
  -- missing or extra attack results.
  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
    WHERE value->>'kind'='attack' AND value->'trigger'->>'event_type'='spell_cast'
  LOOP
    IF (SELECT count(*) FROM jsonb_array_elements(v_normalized_attacks) a(value)
         WHERE a.value->>'effect_id'=v_recipe->>'effect_id')<>1 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_RESULT_SET_INCOMPLETE','effect_id',v_recipe->>'effect_id');
    END IF;
  END LOOP;

  FOR v_effect_input IN SELECT value FROM jsonb_array_elements(p_effects)
  LOOP
    IF jsonb_typeof(v_effect_input) IS DISTINCT FROM 'object'
       OR (SELECT count(*) FROM jsonb_object_keys(v_effect_input)) NOT BETWEEN 4 AND 5
       OR NOT (v_effect_input ?& ARRAY['effect_id','target_actor_id','amount','damage_type'])
       OR coalesce(v_effect_input->>'amount','') !~ '^[0-9]{1,5}$'
       OR (v_effect_input->>'amount')::integer>99999
       OR coalesce(v_effect_input->>'damage_type','') !~ '^[a-z_]{1,24}$' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_EFFECT_DRAFT_INVALID');
    END IF;
    v_effect_id:=v_effect_input->>'effect_id';
    v_target_id:=v_effect_input->>'target_actor_id';
    v_amount:=(v_effect_input->>'amount')::integer;
    v_damage_type:=lower(v_effect_input->>'damage_type');
    SELECT value INTO v_recipe FROM jsonb_array_elements(v_spell.effect_recipes)
      WHERE value->>'effect_id'=v_effect_id;
    IF v_recipe IS NULL OR v_recipe->>'kind' NOT IN ('damage','attack')
       OR v_recipe->'damage' IS NULL OR v_recipe->'damage'='null'::jsonb
       OR lower(coalesce(v_recipe->'damage'->>'type',''))<>v_damage_type
       OR coalesce(v_recipe->'target'->>'entity_type','')<>'creature'
       OR (v_recipe->'save' IS NOT NULL AND v_recipe->'save'<>'null'::jsonb AND current_setting('gm_combat.save_receipt_validated',true) IS DISTINCT FROM 'on')
       OR (v_recipe->'target'->'area' IS NOT NULL AND v_recipe->'target'->'area'<>'null'::jsonb) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_DAMAGE_EFFECT_NOT_SUPPORTED','effect_id',v_effect_id);
    END IF;
    v_trigger:=v_recipe->'trigger';
    IF v_trigger->>'event_type'='attack_resolved' THEN
      IF v_recipe->>'kind'<>'damage'
         OR v_recipe->'target'->>'role'<>'original_target'
         OR v_trigger->>'actor_role'<>'attacker'
         OR v_trigger->>'activation'<>'automatic'
         OR v_trigger->'conditions'->>'attack_outcome'<>'hit'
         OR coalesce((v_trigger->>'consume_on_trigger')::boolean,false) IS DISTINCT FROM true
         OR NOT (v_effect_input ? 'attack_instance_id') THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
          'error_code','SPELL_ATTACK_FOLLOWUP_RECIPE_UNSUPPORTED','effect_id',v_effect_id);
      END IF;
      v_attack_instance_id:=v_effect_input->>'attack_instance_id';
      SELECT value INTO v_attack_match FROM jsonb_array_elements(v_normalized_attacks)
       WHERE value->>'attack_instance_id'=v_attack_instance_id
         AND value->>'target_actor_id'=v_target_id
         AND value->>'effect_id'=v_trigger->>'armed_by_effect_id'
         AND value->>'outcome'='hit';
      IF v_attack_match IS NULL THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
          'error_code','SPELL_DAMAGE_WITHOUT_VERIFIED_HIT','effect_id',v_effect_id);
      END IF;
    ELSIF v_trigger->>'event_type'='spell_cast' THEN
      IF current_setting('gm_combat.save_receipt_validated',true)='batch' THEN
        IF v_recipe->'save' IS NULL OR v_recipe->'save'='null'::jsonb
           OR NOT ((v_recipe->'target'->>'role'='all_eligible_creatures'
                    AND jsonb_typeof(v_recipe->'target'->'area')='object')
               OR (v_recipe->'target'->>'role'='selected_target'
                    AND v_recipe->'target'->'count'->>'unit'='creatures'
                    AND coalesce(v_recipe->'target'->'count'->>'maximum','') ~ '^[2-9][0-9]?$')) THEN
          RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
            'error_code','SPELL_AREA_SAVE_TARGET_RECIPE_UNSUPPORTED','effect_id',v_effect_id);
        END IF;
      ELSIF v_recipe->'target'->>'role'<>'selected_target'
         OR coalesce(v_recipe->'target'->'count'->>'minimum','0')<>'1'
         OR coalesce(v_recipe->'target'->'count'->>'maximum','0')<>'1' THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
          'error_code','SPELL_DIRECT_DAMAGE_TARGET_UNSUPPORTED','effect_id',v_effect_id);
      END IF;
      v_attack_instance_id:=NULL;
      IF v_recipe->>'kind'='attack' THEN
        SELECT value INTO v_attack_match FROM jsonb_array_elements(v_normalized_attacks)
         WHERE value->>'effect_id'=v_effect_id AND value->>'target_actor_id'=v_target_id
           AND value->>'outcome'='hit';
        IF v_attack_match IS NULL OR v_attack_match->>'attack_instance_id'
           IS DISTINCT FROM v_effect_input->>'attack_instance_id' THEN
          RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
            'error_code','SPELL_DAMAGE_WITHOUT_VERIFIED_HIT','effect_id',v_effect_id);
        END IF;
        v_attack_instance_id:=v_effect_input->>'attack_instance_id';
      END IF;
    ELSE
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_DAMAGE_TRIGGER_UNSUPPORTED','effect_id',v_effect_id);
    END IF;

    IF v_target_id IS NULL OR length(v_target_id) NOT BETWEEN 1 AND 100 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_DAMAGE_TARGET_INVALID');
    END IF;
    IF current_setting('gm_combat.save_receipt_validated',true)='batch' THEN
      IF (v_effect_id||':'||v_target_id)=ANY(v_seen_effect_targets) THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
          'error_code','SPELL_AREA_DUPLICATE_EFFECT_TARGET');
      END IF;
      v_seen_effect_targets:=array_append(v_seen_effect_targets,v_effect_id||':'||v_target_id);
    ELSE
      IF v_effect_id=ANY(v_seen_effect_ids) THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
          'error_code','SPELL_MULTITARGET_EFFECT_UNSUPPORTED');
      END IF;
      v_seen_effect_ids:=array_append(v_seen_effect_ids,v_effect_id);
    END IF;
    v_child_effects:=v_child_effects||jsonb_build_array(jsonb_build_object(
      'type','damage','target_actor_id',v_target_id,'source_actor_id',p_caster_member_id::text,
      'amount',v_amount,'damage_type',v_damage_type,'magical',true
    ));
    v_effect_results:=v_effect_results||jsonb_build_array(jsonb_build_object(
      'effect_id',v_effect_id,'target_actor_id',v_target_id,'amount',v_amount,
      'damage_type',v_damage_type,'attack_instance_id',v_attack_instance_id
    ));
  END LOOP;

  -- Every effect must have an implemented handler; a hit-triggered damage
  -- child cannot be silently omitted from the committed cast.
  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
  LOOP
    IF coalesce(v_recipe->>'kind','') NOT IN ('attack','damage') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_EFFECT_HANDLER_UNSUPPORTED','effect_id',v_recipe->>'effect_id',
        'effect_kind',v_recipe->>'kind');
    END IF;
    IF v_recipe->>'kind'='damage' AND v_recipe->'trigger'->>'event_type'='spell_cast'
       AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v_effect_results) x(value)
         WHERE x.value->>'effect_id'=v_recipe->>'effect_id') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_REQUIRED_DAMAGE_EFFECT_MISSING','effect_id',v_recipe->>'effect_id');
    END IF;
    IF v_recipe->>'kind'='damage' AND v_recipe->'trigger'->>'event_type'='attack_resolved'
       AND EXISTS(SELECT 1 FROM jsonb_array_elements(v_normalized_attacks) a(value)
         WHERE a.value->>'effect_id'=v_recipe->'trigger'->>'armed_by_effect_id'
           AND a.value->>'outcome'='hit')
       AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v_effect_results) x(value)
         WHERE x.value->>'effect_id'=v_recipe->>'effect_id') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_REQUIRED_DAMAGE_EFFECT_MISSING','effect_id',v_recipe->>'effect_id');
    END IF;
    IF v_recipe->>'kind'='attack' AND v_recipe->'damage' IS NOT NULL
       AND v_recipe->'damage'<>'null'::jsonb
       AND EXISTS(SELECT 1 FROM jsonb_array_elements(v_normalized_attacks) a(value)
         WHERE a.value->>'effect_id'=v_recipe->>'effect_id' AND a.value->>'outcome'='hit')
       AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v_effect_results) x(value)
         WHERE x.value->>'effect_id'=v_recipe->>'effect_id') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_REQUIRED_DAMAGE_EFFECT_MISSING','effect_id',v_recipe->>'effect_id');
    END IF;
  END LOOP;

  IF v_spell.casting_time_kind='action' THEN
    v_turn_action:=true; v_turn_bonus:=false;
  ELSE
    v_turn_action:=false; v_turn_bonus:=true;
  END IF;
  v_old_concentration:=nullif(v_spellcasting->>'concentration','');
  v_new_spellcasting:=v_spellcasting;
  IF v_spell_level>0 THEN
    v_used_slots:=jsonb_set(v_used_slots,ARRAY[p_slot_level::text],to_jsonb(v_slot_used+1),true);
    v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{usedSlots}',v_used_slots,true);
  END IF;
  IF v_spell.concentration THEN
    v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{concentration}',to_jsonb(p_spell_id),true);
    v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{concentrationStartedAt}',to_jsonb(v_now::text),true);
    v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{concentrationDurationMultiplier}','1'::jsonb,true);
  END IF;
  v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{updatedAt}',to_jsonb(v_now::text),true);
  -- The player row remains locked FOR UPDATE from the start of this operation.
  -- Preserve its complete verified JSON document, patching only spellcasting;
  -- the table guard is bypassed only by this transaction-local owner marker.
  v_character:=jsonb_set(v_character,'{spellcasting}',v_new_spellcasting,true);
  IF jsonb_typeof(v_character) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_CHARACTER_PATCH_INVALID: base_type=%, next_spellcasting_type=%, computed_type=%, spellcasting_type=%, used_slots_type=%',
      jsonb_typeof(v_player.character),jsonb_typeof(v_new_spellcasting),
      jsonb_typeof(jsonb_set(v_player.character,'{spellcasting}',v_new_spellcasting,true)),
      jsonb_typeof(v_spellcasting),jsonb_typeof(v_used_slots);
  END IF;
  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  UPDATE public.dnd_players
     SET character=v_character
   WHERE id=p_caster_member_id AND room_id=p_room_id;

  UPDATE gm_combat.turn_economy
     SET action_used=CASE WHEN v_turn_action THEN true ELSE action_used END,
         bonus_action_used=CASE WHEN v_turn_bonus THEN true ELSE bonus_action_used END,
         bonus_action_spell_cast=CASE WHEN v_turn_bonus THEN true ELSE bonus_action_spell_cast END,
         leveled_spell_cast=CASE WHEN v_spell_level>0 THEN true ELSE leveled_spell_cast END,
         action_spell_cast=CASE WHEN v_turn_action THEN true ELSE action_spell_cast END,
         revision=revision+1,updated_at=v_now
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id;

  IF jsonb_array_length(v_child_effects)>0 THEN
    v_child_idempotency:=left(p_idempotency_key,145)||':spell-effects';
    v_child_result:=public.gm_v5_apply_combat_effects_v1(
      p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,p_gm_user_id,
      v_child_command_id,p_operation_id,gen_random_uuid(),v_child_idempotency,
      p_request_digest,v_child_effects
    );
    IF v_child_result->>'status'<>'committed' THEN
      RAISE EXCEPTION 'V5_SPELL_CAST_CHILD_EFFECT_COMMIT_FAILED: %',v_child_result->>'error_code';
    END IF;
    SELECT coalesce(array_agg(value::uuid),'{}'::uuid[]) INTO v_child_event_ids
      FROM jsonb_array_elements_text(v_child_result->'committed_event_ids') e(value);
    v_post_effect_revision:=(v_child_result->>'resulting_revision')::bigint;
  ELSE
    v_post_effect_revision:=p_expected_revision;
  END IF;

  SELECT * INTO v_caster_state FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_caster_member_id::text FOR UPDATE;
  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(coalesce(resource_snapshot,'{}'::jsonb),
           '{spellcasting}',v_new_spellcasting,true),
         state_revision=state_revision+1,updated_at=v_now
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_caster_member_id::text;

  v_new_revision:=v_post_effect_revision+1;
  UPDATE gm_combat.encounters SET revision=v_new_revision,updated_at=v_now
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id;

  v_spell_event_id:=gen_random_uuid();
  v_event_payload:=jsonb_build_object(
    'operation_id',p_operation_id,'caster_member_id',p_caster_member_id,
    'spell_id',p_spell_id,'spell_name_tr',v_spell.name_tr,'spell_level',v_spell_level,
    'slot_level',p_slot_level,'slot_consumed',v_spell_level>0,
    'casting_time',v_spell.casting_time_kind,'concentration',v_spell.concentration,
    'replaced_concentration',v_old_concentration,
    'concentration_now',CASE WHEN v_spell.concentration THEN p_spell_id ELSE v_old_concentration END,
    'attack_results',v_normalized_attacks,'effects',v_effect_results,
    'component_validation','gm_attested','status','committed'
  );
  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES (
    v_spell_event_id,p_operation_id,p_command_id,p_encounter_id,p_world_id,p_campaign_id,p_room_id,
    v_new_revision,1,'combat.spell.cast',v_event_payload,'room'
  );
  INSERT INTO gm_combat.transactional_outbox(
    event_id,aggregate_id,world_id,campaign_id,room_id,aggregate_revision,topic,payload,status
  ) VALUES (
    v_spell_event_id,p_encounter_id,p_world_id,p_campaign_id,p_room_id,v_new_revision,
    'combat.spell.cast',
    jsonb_build_object('event_id',v_spell_event_id,'encounter_id',p_encounter_id,
      'aggregate_revision',v_new_revision,'event_type','combat.spell.cast','spell_cast',v_event_payload),
    'pending'
  );

  v_event_ids:=v_child_event_ids||ARRAY[v_spell_event_id];
  v_receipt:=jsonb_build_object(
    'status','committed','operation_id',p_operation_id,'spell_id',p_spell_id,
    'caster_member_id',p_caster_member_id,'spell_level',v_spell_level,'slot_level',p_slot_level,
    'slot_consumed',v_spell_level>0,'casting_time',v_spell.casting_time_kind,
    'replaced_concentration',v_old_concentration,
    'concentration',CASE WHEN v_spell.concentration THEN p_spell_id ELSE v_old_concentration END,
    'attack_results',v_normalized_attacks,'effects',v_effect_results,
    'child_effect_result',v_child_result,'resulting_revision',v_new_revision
  );
  INSERT INTO gm_combat.owner_command_receipts(
    command_id,operation_id,room_id,world_id,campaign_id,request_id,
    idempotency_key,request_digest,status,result_id,resulting_revision,
    committed_event_ids,receipt
  ) VALUES (
    p_command_id,p_operation_id,p_room_id,p_world_id,p_campaign_id,p_request_id,
    p_idempotency_key,p_request_digest,'committed',v_result_id,v_new_revision,
    v_event_ids,v_receipt
  );

  RETURN jsonb_build_object(
    'contract_version','GM_OWNER_RESULT_V1','status','committed',
    'request_id',p_request_id,'command_id',p_command_id,'operation_id',p_operation_id,
    'request_digest',p_request_digest,'result_id',v_result_id,'owner_engine','combat',
    'spell_id',p_spell_id,'slot_level',p_slot_level,'resulting_revision',v_new_revision,
    'committed_event_ids',to_jsonb(v_event_ids),'receipt',v_receipt,
    'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
      'action','query_operation','retry_after_ms',0),
    'completed_at',v_now
  );
END;
$fn$;

ALTER FUNCTION public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb) TO service_role;

NOTIFY pgrst,'reload schema';
COMMIT;
);
    v_slot_scale:=v_effect->'damage'->'per_slot_level';
    IF v_base_match IS NULL OR jsonb_typeof(v_slot_scale) IS DISTINCT FROM 'object'
       OR coalesce(v_slot_scale->>'type','')<>coalesce(v_effect->'damage'->>'type','') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_AREA_SAVE_SLOT_SCALING_INVALID');
    END IF;
    v_slot_match:=regexp_match(v_slot_scale->>'dice','^([1-9][0-9]?)d(4|6|8|10|12|20)$');
    IF v_slot_match IS NULL OR v_slot_match[2]<>v_base_match[2]
       OR p_slot_level<v_spell.spell_level THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_AREA_SAVE_SLOT_SCALING_INVALID');
    END IF;
    v_formula:=((v_base_match[1]::integer
      +(p_slot_level-v_spell.spell_level)*v_slot_match[1]::integer))::text||'d'||v_base_match[2];
  END IF;
  v_match:=regexp_match(v_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');
  IF v_match IS NULL THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_AREA_SAVE_DAMAGE_FORMULA_INVALID');
  END IF;

  SELECT * INTO v_damage FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_area_receipt_id AND room_id=p_room_id
     AND member_id=p_caster_member_id AND spell_id=p_spell_id
     AND effect_id=v_effect->>'effect_id' AND kind='damage' AND scope='effect'
     AND target_actor_id='effect:'||(v_effect->>'effect_id')
   FOR UPDATE;
  IF NOT FOUND OR v_damage.caster_member_id IS DISTINCT FROM p_caster_member_id
     OR v_damage.caster_sheet_revision IS DISTINCT FROM v_binding.revision
     OR v_damage.caster_state_revision IS DISTINCT FROM v_caster.state_revision
     OR v_damage.target_state_revision IS DISTINCT FROM v_caster.state_revision
     OR v_damage.sheet_revision IS DISTINCT FROM v_binding.revision
     OR v_damage.encounter_id IS DISTINCT FROM p_encounter_id
     OR v_damage.encounter_revision IS DISTINCT FROM p_expected_revision
     OR v_damage.critical IS DISTINCT FROM false
     OR v_damage.dice_expression IS DISTINCT FROM v_formula
     OR v_damage.total IS NULL THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_AREA_SHARED_DAMAGE_RECEIPT_INVALID');
  END IF;
  SELECT count(*),
         coalesce(sum(CASE WHEN d.value ~ '^[0-9]+$' THEN d.value::integer ELSE 0 END),0),
         coalesce(bool_and(CASE WHEN d.value ~ '^[0-9]+$'
           THEN d.value::integer BETWEEN 1 AND (v_match[2])::integer ELSE false END),false)
    INTO v_dice_count,v_dice_total,v_dice_valid
    FROM jsonb_array_elements_text(v_damage.dice) d(value);
  IF NOT v_dice_valid OR v_dice_count<>(v_match[1])::integer
     OR v_dice_total IS DISTINCT FROM v_damage.total THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_AREA_SHARED_DAMAGE_DICE_INVALID');
  END IF;

  SELECT count(*) INTO v_save_count FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_area_receipt_id AND room_id=p_room_id
     AND member_id=p_caster_member_id AND spell_id=p_spell_id
     AND effect_id=v_effect->>'effect_id' AND kind='saving_throw' AND scope='target';
  SELECT count(*) INTO v_damage_count FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_area_receipt_id AND room_id=p_room_id
     AND member_id=p_caster_member_id AND spell_id=p_spell_id
     AND effect_id=v_effect->>'effect_id' AND kind='damage' AND scope='effect';
  IF v_save_count<>cardinality(p_target_actor_ids) OR v_damage_count<>1 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_AREA_SAVE_RECEIPT_SET_INCOMPLETE');
  END IF;

  v_ability:=gm_combat.normalize_ability_2014(v_effect->'save'->>'ability');
  IF v_ability IS NULL OR v_parent.result->>'save_ability' IS DISTINCT FROM v_ability THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_AREA_SAVE_ABILITY_MISMATCH');
  END IF;

  FOR v_target_id IN SELECT value FROM unnest(p_target_actor_ids) x(value)
  LOOP
    SELECT * INTO v_save FROM gm_s02.spell_roll_receipts
     WHERE parent_receipt_id=p_s02_area_receipt_id AND room_id=p_room_id
       AND member_id=p_caster_member_id AND spell_id=p_spell_id
       AND effect_id=v_effect->>'effect_id' AND kind='saving_throw'
       AND scope='target' AND target_actor_id=v_target_id
     FOR UPDATE;
    IF NOT FOUND OR v_save.ability IS DISTINCT FROM v_ability
       OR v_save.save_dc IS DISTINCT FROM (v_parent.result->>'save_dc')::integer
       OR v_save.caster_member_id IS DISTINCT FROM p_caster_member_id
       OR v_save.caster_sheet_revision IS DISTINCT FROM v_binding.revision
       OR v_save.caster_state_revision IS DISTINCT FROM v_caster.state_revision
       OR v_save.encounter_id IS DISTINCT FROM p_encounter_id
       OR v_save.encounter_revision IS DISTINCT FROM p_expected_revision
       OR v_save.success IS NULL OR v_save.natural_roll NOT BETWEEN 1 AND 20 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_AREA_TARGET_SAVE_RECEIPT_INVALID','target_id',v_target_id);
    END IF;

    SELECT * INTO v_target FROM gm_combat.combatant_states
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_target_id
     FOR UPDATE;
    IF NOT FOUND OR v_target.actor_type NOT IN ('player','npc')
       OR v_target.state_revision IS DISTINCT FROM v_save.target_state_revision
       OR v_target.source_revision IS DISTINCT FROM v_save.sheet_revision THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
        'error_code','SPELL_AREA_TARGET_REVISION_CHANGED','target_id',v_target_id);
    END IF;
    IF v_target.actor_type='player' THEN
      SELECT * INTO v_target_player FROM public.dnd_players
       WHERE id=v_target_id::uuid AND room_id=p_room_id AND role='player' FOR SHARE;
      SELECT * INTO v_target_binding FROM gm_s02.bindings
       WHERE room_id=p_room_id AND member_id=v_target_id::uuid FOR SHARE;
      IF v_target_player.id IS NULL OR v_target_binding.member_id IS NULL
         OR v_target_binding.revision IS DISTINCT FROM v_save.sheet_revision
         OR v_target_binding.approved_revision IS DISTINCT FROM v_target_binding.revision
         OR gm_s02.character_roll_signature(v_target_player.character)
              IS DISTINCT FROM gm_s02.character_roll_signature(v_target_binding.approved_sheet) THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
          'error_code','SPELL_AREA_TARGET_PLAYER_APPROVAL_CHANGED','target_id',v_target_id);
      END IF;
    ELSE
      SELECT * INTO v_npc FROM gm_combat.npc_combat_profiles
       WHERE room_id=p_room_id AND actor_id=v_target_id
         AND revision=v_target.source_revision AND approved_at IS NOT NULL FOR SHARE;
      IF NOT FOUND OR v_target.sheet_snapshot IS DISTINCT FROM v_npc.profile THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
          'error_code','SPELL_AREA_TARGET_NPC_PROFILE_CHANGED','target_id',v_target_id);
      END IF;
    END IF;

    SELECT value INTO v_target_result FROM jsonb_array_elements(v_parent.result->'target_results')
     WHERE value->>'target_id'=v_target_id;
    IF v_target_result IS NULL
       OR v_target_result->>'receipt_id' IS DISTINCT FROM v_save.receipt_id::text
       OR v_target_result->>'ability' IS DISTINCT FROM v_save.ability
       OR (v_target_result->>'save_dc')::integer IS DISTINCT FROM v_save.save_dc
       OR (v_target_result->>'target_state_revision')::bigint IS DISTINCT FROM v_save.target_state_revision
       OR (v_target_result->>'sheet_revision')::bigint IS DISTINCT FROM v_save.sheet_revision
       OR (v_target_result->>'natural')::integer IS DISTINCT FROM v_save.natural_roll
       OR (v_target_result->>'total')::integer IS DISTINCT FROM v_save.total
       OR (v_target_result->>'success')::boolean IS DISTINCT FROM v_save.success
       OR (coalesce((v_target_result->>'auto_failure')::boolean,false)
           AND v_save.success IS DISTINCT FROM false)
       OR (NOT coalesce((v_target_result->>'auto_failure')::boolean,false)
           AND v_save.success IS DISTINCT FROM (v_save.total>=v_save.save_dc)) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_AREA_TARGET_SAVE_RESULT_BINDING_INVALID','target_id',v_target_id);
    END IF;

    v_outcome:=CASE WHEN v_save.success
      THEN v_effect->'save'->>'damage_on_success'
      ELSE v_effect->'save'->>'damage_on_failure' END;
    v_expected_amount:=CASE v_outcome WHEN 'none' THEN 0
      WHEN 'half' THEN floor(v_damage.total/2.0)::integer
      WHEN 'full' THEN v_damage.total ELSE -1 END;
    SELECT value INTO v_effect_input FROM jsonb_array_elements(p_effects)
     WHERE value->>'target_actor_id'=v_target_id;
    IF v_effect_input IS NULL
       OR (SELECT count(*) FROM jsonb_array_elements(p_effects)
            WHERE value->>'target_actor_id'=v_target_id)<>1
       OR (SELECT count(*) FROM jsonb_object_keys(v_effect_input))<>4
       OR v_effect_input->>'effect_id' IS DISTINCT FROM v_effect->>'effect_id'
       OR v_effect_input->>'damage_type' IS DISTINCT FROM v_effect->'damage'->>'type'
       OR coalesce(v_effect_input->>'amount','') !~ '^[0-9]{1,5}$'
       OR (v_effect_input->>'amount')::integer IS DISTINCT FROM v_expected_amount THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_AREA_TARGET_EFFECT_DRAFT_MISMATCH','target_id',v_target_id);
    END IF;

    v_name:=coalesce(v_target.display_name,v_target_id);
    v_names:=array_append(v_names,
      v_name||': '||(CASE WHEN v_save.success THEN 'başarılı' ELSE 'başarısız' END)||
      ' ('||v_save.total::text||', DC '||v_save.save_dc::text||')');
  END LOOP;

  PERFORM set_config('gm_combat.save_receipt_validated','batch',true);
  v_result:=public.gm_v5_cast_spell_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
    p_expected_character_revision,p_expected_turn_revision,p_gm_user_id,
    p_caster_member_id,p_command_id,p_operation_id,p_request_id,p_idempotency_key,
    p_request_digest,p_spell_id,p_slot_level,p_components_validated,'[]'::jsonb,p_effects
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN RETURN v_result; END IF;

  IF p_spell_id='burning_hands' AND cardinality(v_object_ids)>0 THEN
    SELECT jsonb_set(
      v_scene.scene_json,
      '{entities}',
      coalesce(jsonb_agg(
        CASE WHEN entity.value->>'id'=ANY(v_object_ids) THEN
          jsonb_set(
            entity.value,
            '{state}',
            jsonb_set(
              jsonb_set(coalesce(entity.value->'state','{}'::jsonb),
                '{burning}','true'::jsonb,true),
              '{ignitedBy}',to_jsonb('burning_hands'::text),true
            ),
            true
          )
        ELSE entity.value END
        ORDER BY entity.ordinality
      ),'[]'::jsonb),
      true
    )
    INTO v_scene_json_new
    FROM jsonb_array_elements(v_scene.scene_json->'entities')
      WITH ORDINALITY AS entity(value,ordinality);

    SELECT count(*) INTO v_ignited_object_count
      FROM jsonb_array_elements(v_scene_json_new->'entities') entity(value)
     WHERE entity.value->>'id'=ANY(v_object_ids)
       AND entity.value->'state'->>'burning'='true'
       AND entity.value->'state'->>'ignitedBy'='burning_hands';
    IF v_ignited_object_count<>cardinality(v_object_ids) THEN
      RAISE EXCEPTION 'SPELL_AREA_OBJECT_IGNITION_SCENE_WRITE_SET_INCOMPLETE';
    END IF;

    v_next_scene_revision:=v_scene.revision+1;
    v_scene_digest:=encode(sha256(convert_to(v_scene_json_new::text,'UTF8')),'hex');
    UPDATE gm_scene.room_scenes
       SET revision=v_next_scene_revision,scene_json=v_scene_json_new,
           scene_digest=v_scene_digest,updated_by=p_caster_member_id,updated_at=v_now
     WHERE room_id=p_room_id AND revision=v_scene.revision;
    IF NOT FOUND THEN RAISE EXCEPTION 'SPELL_AREA_OBJECT_IGNITION_SCENE_REVISION_RACE'; END IF;

    INSERT INTO gm_scene.scene_revision_events(
      room_id,revision,request_id,member_id,scene_digest,event_kind
    ) VALUES (
      p_room_id,v_next_scene_revision,p_request_id,p_caster_member_id,
      v_scene_digest,'scene.spell_ignition'
    );
  ELSE
    v_next_scene_revision:=v_scene.revision;
  END IF;

  v_result:=v_result||jsonb_build_object(
    'ignited_object_entity_ids',to_jsonb(v_object_ids),
    'ignited_object_count',cardinality(v_object_ids),
    'scene_revision',v_next_scene_revision
  );

  UPDATE gm_s02.spell_roll_receipts SET operation_id=p_operation_id,
    request_digest=p_request_digest,applied_at=v_now
   WHERE parent_receipt_id=p_s02_area_receipt_id
     AND operation_id IS NULL AND request_digest IS NULL AND applied_at IS NULL;
  GET DIAGNOSTICS v_row_count = ROW_COUNT;
  IF v_row_count<>cardinality(p_target_actor_ids)+1 THEN
    RAISE EXCEPTION 'S02_SPELL_AREA_RECEIPT_CONSUMPTION_ATOMICITY_FAILED';
  END IF;

  UPDATE gm_s02.receipts SET spell_cast_applied_at=v_now,
    spell_cast_operation_id=p_operation_id,spell_cast_request_digest=p_request_digest,
    spell_cast_apply_result=v_result
   WHERE id=p_s02_area_receipt_id AND spell_cast_applied_at IS NULL
     AND spell_cast_operation_id IS NULL AND spell_cast_request_digest IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_SPELL_AREA_PARENT_CONSUMPTION_RACE'; END IF;

  v_message:='Alan büyüsü kurtulma atışları · '||coalesce(nullif(array_to_string(v_names,' | '),''),'Kurtarma hedefi yok')
    ||' · Ortak hasar: '||v_damage.dice_expression||' = '||v_damage.total
    ||' '||coalesce(v_effect->'damage'->>'type','hasar')||'.';
  IF p_spell_id='burning_hands' THEN
    v_message:=v_message||' · Tutuşan nesne: '||cardinality(v_object_ids)||'.';
  END IF;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(p_room_id,(SELECT turn_no FROM public.dnd_rooms WHERE id=p_room_id),
    p_caster_member_id,'roll',v_message,'party');

  RETURN v_result||jsonb_build_object('save_receipt_id',p_s02_area_receipt_id,
    'damage_receipt_id',v_damage.receipt_id,'target_actor_ids',to_jsonb(p_target_actor_ids),
    'target_save_results',v_parent.result->'target_results','shared_damage',v_damage.total,
    'replayed',false);
END;
$fn$;


ALTER FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb) TO service_role;

CREATE OR REPLACE FUNCTION public.gm_v5_cast_spell_v1(
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_gm_user_id uuid,p_caster_member_id uuid,p_command_id uuid,p_operation_id uuid,p_request_id uuid,
  p_idempotency_key text,p_request_digest text,p_spell_id text,p_slot_level integer,
  p_components_validated boolean,p_attack_results jsonb,p_effects jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_existing gm_combat.owner_command_receipts%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_player public.dnd_players%ROWTYPE;
  v_binding record;
  v_caster_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_spell gm_combat.spell_catalog_v1%ROWTYPE;
  v_spellcasting jsonb;
  v_used_slots jsonb;
  v_created_slots jsonb;
  v_new_spellcasting jsonb;
  v_character jsonb;
  v_class text;
  v_subclass text;
  v_character_level integer;
  v_spell_level integer;
  v_spell_access boolean:=false;
  v_has_components boolean:=false;
  v_old_concentration text;
  v_new_revision bigint;
  v_post_effect_revision bigint;
  v_child_result jsonb;
  v_child_effects jsonb:='[]'::jsonb;
  v_normalized_attacks jsonb:='[]'::jsonb;
  v_attack_input jsonb;
  v_effect_input jsonb;
  v_recipe jsonb;
  v_source_recipe jsonb;
  v_trigger jsonb;
  v_attack_match jsonb;
  v_effect_id text;
  v_target_id text;
  v_attack_instance_id text;
  v_attack_index integer;
  v_natural integer;
  v_total integer;
  v_target_ac integer;
  v_spell_ability text;
  v_ability_score integer;
  v_ability_modifier integer;
  v_proficiency integer;
  v_hit boolean;
  v_critical boolean;
  v_amount integer;
  v_damage_type text;
  v_slot_total integer;
  v_slot_used integer;
  v_turn_action boolean;
  v_turn_bonus boolean;
  v_spell_event_id uuid:=gen_random_uuid();
  v_result_id uuid:=gen_random_uuid();
  v_child_command_id uuid:=gen_random_uuid();
  v_child_idempotency text;
  v_event_ids uuid[]:=ARRAY[]::uuid[];
  v_child_event_ids uuid[]:=ARRAY[]::uuid[];
  v_event_payload jsonb;
  v_receipt jsonb;
  v_effect_results jsonb:='[]'::jsonb;
  v_now timestamptz:=clock_timestamp();
  v_seen_effect_ids text[]:=ARRAY[]::text[];
  v_seen_effect_targets text[]:=ARRAY[]::text[];
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL OR p_encounter_id IS NULL
     OR p_expected_revision IS NULL OR p_expected_revision<1
     OR p_expected_character_revision IS NULL OR p_expected_character_revision<1
     OR p_expected_turn_revision IS NULL OR p_expected_turn_revision<1
     OR p_gm_user_id IS NULL OR p_caster_member_id IS NULL
     OR p_command_id IS NULL OR p_operation_id IS NULL OR p_request_id IS NULL
     OR p_idempotency_key IS NULL OR length(p_idempotency_key) NOT BETWEEN 8 AND 180
     OR p_request_digest IS NULL OR p_request_digest !~ '^sha256:[0-9a-f]{64}$'
     OR p_spell_id IS NULL OR p_spell_id !~ '^[a-z0-9]+(?:_[a-z0-9]+)*$'
     OR p_slot_level IS NULL OR p_slot_level NOT BETWEEN 0 AND 9
     OR p_components_validated IS DISTINCT FROM true
     OR jsonb_typeof(p_attack_results) IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_attack_results)>20
     OR jsonb_typeof(p_effects) IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_effects)>100 THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_INPUT_INVALID';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||p_room_id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended(
    'gm_combat:spell-cast:'||p_room_id::text||':'||p_idempotency_key,0));
  SELECT * INTO v_existing FROM gm_combat.owner_command_receipts
   WHERE room_id=p_room_id AND idempotency_key=p_idempotency_key FOR UPDATE;
  IF FOUND THEN
    IF v_existing.request_digest<>p_request_digest OR v_existing.command_id<>p_command_id
       OR v_existing.operation_id<>p_operation_id THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
        'error_code','SPELL_CAST_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN jsonb_build_object(
      'contract_version','GM_OWNER_RESULT_V1','status','duplicate',
      'request_id',p_request_id,'original_request_id',v_existing.request_id,
      'command_id',v_existing.command_id,'operation_id',v_existing.operation_id,
      'request_digest',v_existing.request_digest,'result_id',v_existing.result_id,
      'resulting_revision',v_existing.resulting_revision,
      'committed_event_ids',to_jsonb(v_existing.committed_event_ids),
      'receipt',v_existing.receipt,
      'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
        'action','query_operation','retry_after_ms',0)
    );
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id FOR UPDATE;
  IF NOT FOUND OR v_encounter.created_by IS DISTINCT FROM p_gm_user_id
     OR v_encounter.world_id IS DISTINCT FROM p_world_id
     OR v_encounter.campaign_id IS DISTINCT FROM p_campaign_id
     OR v_encounter.status IS DISTINCT FROM 'active'
     OR v_encounter.revision IS DISTINCT FROM p_expected_revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_CAST_ENCOUNTER_REVISION_MISMATCH',
      'current_revision',v_encounter.revision);
  END IF;

  SELECT * INTO v_player FROM public.dnd_players
   WHERE id=p_caster_member_id AND room_id=p_room_id AND role='player' FOR UPDATE;
  IF NOT FOUND OR jsonb_typeof(v_player.character) IS DISTINCT FROM 'object' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_CASTER_NOT_IN_ROOM');
  END IF;
  v_character:=v_player.character;

  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_caster_member_id FOR UPDATE;
  IF NOT FOUND OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_binding.revision IS DISTINCT FROM p_expected_character_revision
     OR v_binding.approved_sheet->'abilityScores' IS DISTINCT FROM v_character->'abilityScores' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_CAST_CHARACTER_APPROVAL_OR_REVISION_MISMATCH');
  END IF;

  SELECT * INTO v_caster_state FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_caster_member_id::text FOR UPDATE;
  IF NOT FOUND OR v_caster_state.actor_type<>'player'
     OR v_caster_state.source_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_CAST_COMBATANT_REVISION_MISMATCH');
  END IF;

  -- D&D 5e 2014: Rage ends concentration and prohibits spellcasting until it ends.
  -- This check lives in the atomic owner path, not the UI or S-02 receipt adapter.
  IF coalesce((v_caster_state.resource_snapshot #>> '{barbarian_rage,active}')::boolean,false) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_WHILE_RAGING');
  END IF;

  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id FOR UPDATE;
  IF NOT FOUND OR v_turn.revision IS DISTINCT FROM p_expected_turn_revision
     OR v_turn.actor_id IS DISTINCT FROM p_caster_member_id::text
     OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM p_caster_member_id::text THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_CAST_TURN_OR_REVISION_MISMATCH',
      'current_turn_revision',v_turn.revision);
  END IF;

  SELECT * INTO v_spell FROM gm_combat.spell_catalog_v1
   WHERE spell_id=p_spell_id AND status='verified' AND ruleset='dnd5e-2014';
  IF NOT FOUND THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_NOT_VERIFIED_IN_2014_CATALOG');
  END IF;
  IF v_spell.casting_time_kind NOT IN ('action','bonus_action') THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_CASTING_TIME_UNSUPPORTED');
  END IF;
  IF coalesce(v_spell.material->>'consumed','false')='true' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_CONSUMED_MATERIAL_OWNER_REQUIRED');
  END IF;

  v_spellcasting:=coalesce(v_character->'spellcasting','{}'::jsonb);
  IF jsonb_typeof(v_spellcasting) IS DISTINCT FROM 'object' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_CHARACTER_SPELLCASTING_INVALID');
  END IF;
  v_class:=coalesce(v_character->>'class',v_binding.approved_sheet->>'class','');
  v_subclass:=coalesce(v_character->>'subclass',v_binding.approved_sheet->>'subclass','');
  IF coalesce(v_character->>'level','') !~ '^[0-9]{1,2}$' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_CHARACTER_LEVEL_INVALID');
  END IF;
  v_character_level:=(v_character->>'level')::integer;
  IF v_character_level NOT BETWEEN 1 AND 20 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_CHARACTER_LEVEL_INVALID');
  END IF;
  v_spell_level:=v_spell.spell_level;
  IF (v_spell_level=0 AND p_slot_level<>0)
     OR (v_spell_level>0 AND p_slot_level<v_spell_level) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_SLOT_LEVEL_INVALID');
  END IF;

  v_spell_access:=
    (v_spell_level=0 AND (coalesce(v_spellcasting->'cantrips','[]'::jsonb) ? p_spell_id
      OR coalesce(v_spellcasting->>'raceCantrip','')=p_spell_id))
    OR (v_spell_level>0 AND (
      coalesce(v_spellcasting->'known','[]'::jsonb) ? p_spell_id
      OR coalesce(v_spellcasting->'prepared','[]'::jsonb) ? p_spell_id
      OR coalesce(v_spellcasting->'bonusPrepared','[]'::jsonb) ? p_spell_id
      OR coalesce(v_spellcasting->'magicalSecrets','[]'::jsonb) ? p_spell_id
    ));
  IF NOT v_spell_access THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_NOT_KNOWN_OR_PREPARED');
  END IF;

  v_has_components:=coalesce((v_spell.components->>'verbal')::boolean,false)
    OR coalesce((v_spell.components->>'somatic')::boolean,false)
    OR coalesce((v_spell.material->>'required')::boolean,false);
  IF v_has_components AND p_components_validated IS DISTINCT FROM true THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_COMPONENTS_NOT_VALIDATED');
  END IF;

  IF v_spell_level>0 THEN
    v_created_slots:=coalesce(v_spellcasting->'createdSlots','{}'::jsonb);
    v_used_slots:=coalesce(v_spellcasting->'usedSlots','{}'::jsonb);
    IF jsonb_typeof(v_created_slots) IS DISTINCT FROM 'object'
       OR jsonb_typeof(v_used_slots) IS DISTINCT FROM 'object'
       OR coalesce(v_used_slots->>p_slot_level::text,'0') !~ '^[0-9]{1,3}$' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_SLOT_COUNTERS_INVALID');
    END IF;
    v_slot_used:=coalesce((v_used_slots->>p_slot_level::text)::integer,0);
    v_slot_total:=gm_combat.spell_slot_total_v1(v_class,v_subclass,v_character_level,p_slot_level,v_created_slots);
    IF v_slot_total<1 OR v_slot_used>=v_slot_total THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','NO_SPELL_SLOT_AVAILABLE','slot_level',p_slot_level);
    END IF;
  END IF;

  IF v_spell.casting_time_kind='action' THEN
    IF v_turn.action_used THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ACTION_ALREADY_USED');
    END IF;
    IF v_spell_level>0 AND v_turn.bonus_action_spell_cast THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','BONUS_ACTION_SPELL_RESTRICTION');
    END IF;
  ELSE
    IF v_turn.bonus_action_used THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_BONUS_ACTION_ALREADY_USED');
    END IF;
    IF v_turn.action_spell_cast OR v_turn.leveled_spell_cast THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','BONUS_ACTION_SPELL_RESTRICTION');
    END IF;
  END IF;

  IF jsonb_typeof(v_spell.effect_recipes) IS DISTINCT FROM 'array'
     OR jsonb_array_length(v_spell.effect_recipes)<1 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_EFFECT_RECIPE_MISSING');
  END IF;
  IF p_spell_id='burning_hands' THEN
    IF jsonb_array_length(v_spell.effect_recipes)<>2
       OR (SELECT count(*) FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
            WHERE recipe.value->>'kind'='damage'
              AND recipe.value->>'effect_id'='burning_hands_cone_dexterity_save_fire_damage')<>1
       OR (SELECT count(*) FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
            WHERE recipe.value->>'kind'='object_ignition'
              AND recipe.value->>'effect_id'='burning_hands_ignite_flammable_objects')<>1 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','BURNING_HANDS_EFFECT_BUNDLE_INVALID');
    END IF;
  ELSIF EXISTS (
    SELECT 1 FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
     WHERE recipe.value->>'kind'='object_ignition'
  ) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_OBJECT_IGNITION_UNSUPPORTED');
  END IF;

  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
  LOOP
    IF v_recipe->>'kind'='object_ignition' THEN
      IF p_spell_id<>'burning_hands'
         OR v_recipe->>'effect_id'<>'burning_hands_ignite_flammable_objects'
         OR v_recipe->'target'->>'entity_type'<>'object'
         OR v_recipe->'target'->>'role'<>'affected_object'
         OR v_recipe->'target'->'area'->>'kind'<>'self'
         OR v_recipe->'target'->'area'->>'shape'<>'cone'
         OR v_recipe->'target'->'area'->'area_size'->>'unit'<>'feet'
         OR v_recipe->'target'->'area'->'area_size'->>'length'<>'15'
         OR v_recipe->'details'->>'excludes_worn_objects'<>'true'
         OR v_recipe->'details'->>'excludes_carried_objects'<>'true'
         OR v_recipe->'details'->>'ignites_flammable_objects'<>'true'
         OR v_recipe->'trigger'->>'event_type'<>'spell_cast'
         OR v_recipe->'trigger'->>'actor_role'<>'caster'
         OR v_recipe->'trigger'->>'activation'<>'automatic' THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
          'error_code','SPELL_OBJECT_IGNITION_RECIPE_INVALID');
      END IF;
      CONTINUE;
    END IF;
    IF coalesce(v_recipe->>'kind','') NOT IN ('attack','damage')
       OR coalesce(v_recipe->'target'->>'entity_type','')<>'creature'
       OR coalesce(v_recipe->'target'->>'role','') NOT IN ('selected_target','original_target','all_eligible_creatures')
       OR ((v_recipe->'target'->'area' IS NOT NULL AND v_recipe->'target'->'area'<>'null'::jsonb)
          AND current_setting('gm_combat.save_receipt_validated',true) IS DISTINCT FROM 'batch')
       OR (v_recipe->'target'->>'role'='all_eligible_creatures'
          AND current_setting('gm_combat.save_receipt_validated',true) IS DISTINCT FROM 'batch')
       OR (v_recipe->'save' IS NOT NULL AND v_recipe->'save'<>'null'::jsonb AND current_setting('gm_combat.save_receipt_validated',true) IS DISTINCT FROM 'on')
       OR (v_recipe->'details' IS NOT NULL AND v_recipe->'details'<>'null'::jsonb
          AND v_recipe->'details'<>'{}'::jsonb)
       OR v_recipe->'trigger' IS NULL THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_EFFECT_HANDLER_UNSUPPORTED','effect_id',v_recipe->>'effect_id',
        'effect_kind',v_recipe->>'kind');
    END IF;
    IF v_recipe->>'kind'='attack'
       AND (v_recipe->'trigger'->>'event_type'<>'spell_cast'
         OR v_recipe->'target'->>'role'<>'selected_target'
         OR coalesce(v_recipe->'target'->'count'->>'minimum','0')<>'1'
         OR coalesce(v_recipe->'target'->'count'->>'maximum','0')<>'1'
         OR jsonb_typeof(v_recipe->'attack') IS DISTINCT FROM 'object'
         OR coalesce((v_recipe->'attack'->>'attacks_per_cast')::integer,1)<>1
         OR (v_recipe->'scaling' IS NOT NULL AND v_recipe->'scaling'<>'null'::jsonb
            AND jsonb_typeof(v_recipe->'scaling')<>'array')
         OR coalesce(jsonb_array_length(CASE WHEN jsonb_typeof(v_recipe->'scaling')='array'
             THEN v_recipe->'scaling' ELSE '[]'::jsonb END),0)>0) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_ATTACK_RECIPE_UNSUPPORTED','effect_id',v_recipe->>'effect_id');
    END IF;
    IF v_recipe->>'kind'='damage' AND v_recipe->'trigger'->>'event_type' NOT IN ('spell_cast','attack_resolved') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_DAMAGE_TRIGGER_UNSUPPORTED','effect_id',v_recipe->>'effect_id');
    END IF;
  END LOOP;

  v_spell_ability:=lower(coalesce(nullif(v_spellcasting->>'castingAbility',''),
    CASE v_class
      WHEN 'Bard' THEN 'cha' WHEN 'Cleric' THEN 'wis' WHEN 'Druid' THEN 'wis'
      WHEN 'Paladin' THEN 'cha' WHEN 'Ranger' THEN 'wis' WHEN 'Sorcerer' THEN 'cha'
      WHEN 'Warlock' THEN 'cha' WHEN 'Wizard' THEN 'int'
      WHEN 'Fighter' THEN CASE WHEN v_subclass='eldritch_knight' THEN 'int' ELSE NULL END
      WHEN 'Rogue' THEN CASE WHEN v_subclass='arcane_trickster' THEN 'int' ELSE NULL END
      ELSE NULL END));
  IF v_spell_ability IS NOT NULL AND v_spell_ability NOT IN ('str','dex','con','int','wis','cha') THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CASTING_ABILITY_INVALID');
  END IF;
  v_proficiency:=2+floor((v_character_level-1)::numeric/4)::integer;

  FOR v_attack_input IN SELECT value FROM jsonb_array_elements(p_attack_results)
  LOOP
    IF jsonb_typeof(v_attack_input) IS DISTINCT FROM 'object'
       OR (SELECT count(*) FROM jsonb_object_keys(v_attack_input))<>5
       OR NOT (v_attack_input ?& ARRAY['effect_id','attack_instance_id','target_actor_id','natural','total']) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_RESULT_INVALID');
    END IF;
    v_effect_id:=v_attack_input->>'effect_id';
    v_attack_instance_id:=v_attack_input->>'attack_instance_id';
    v_target_id:=v_attack_input->>'target_actor_id';
    IF v_effect_id IS NULL OR v_attack_instance_id IS NULL OR v_target_id IS NULL
       OR coalesce(v_attack_input->>'natural','') !~ '^[0-9]{1,2}$'
       OR coalesce(v_attack_input->>'total','') !~ '^[0-9]{1,5}$' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_RESULT_INVALID');
    END IF;
    v_natural:=(v_attack_input->>'natural')::integer;
    v_total:=(v_attack_input->>'total')::integer;
    IF v_natural NOT BETWEEN 1 AND 20 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_NATURAL_INVALID');
    END IF;
    SELECT value INTO v_source_recipe FROM jsonb_array_elements(v_spell.effect_recipes)
      WHERE value->>'effect_id'=v_effect_id AND value->>'kind'='attack';
    IF v_source_recipe IS NULL OR v_source_recipe->'trigger'->>'event_type'<>'spell_cast'
       OR v_source_recipe->'target'->>'role'<>'selected_target' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_SOURCE_EFFECT_INVALID');
    END IF;
    IF v_attack_instance_id IS DISTINCT FROM v_effect_id||':attack:1'
       OR EXISTS(SELECT 1 FROM jsonb_array_elements(v_normalized_attacks) a(value)
          WHERE a.value->>'effect_id'=v_effect_id
             OR a.value->>'attack_instance_id'=v_attack_instance_id) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_INSTANCE_ID_INVALID');
    END IF;
    v_attack_index:=substring(v_attack_instance_id from length(v_effect_id)+9)::integer;
    SELECT * INTO v_target_state FROM gm_combat.combatant_states
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_target_id FOR SHARE;
    IF NOT FOUND OR v_target_state.actor_type NOT IN ('player','npc') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_TARGET_NOT_IN_ENCOUNTER');
    END IF;
    v_target_ac:=v_target_state.armor_class;
    IF v_spell_ability IS NULL
       OR coalesce(v_binding.approved_sheet->'abilityScores'->>v_spell_ability,'') !~ '^[0-9]{1,2}$' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_ATTACK_ABILITY_UNAVAILABLE');
    END IF;
    v_ability_score:=(v_binding.approved_sheet->'abilityScores'->>v_spell_ability)::integer;
    IF v_ability_score NOT BETWEEN 3 AND 30 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_ABILITY_SCORE_INVALID');
    END IF;
    v_ability_modifier:=floor((v_ability_score-10)::numeric/2)::integer;
    IF v_total<>v_natural+v_ability_modifier+v_proficiency THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_TOTAL_MISMATCH');
    END IF;
    v_hit:=v_natural<>1 AND (v_natural=20 OR v_total>=v_target_ac);
    v_critical:=v_natural=20;
    v_normalized_attacks:=v_normalized_attacks||jsonb_build_array(jsonb_build_object(
      'effect_id',v_effect_id,'attack_instance_id',v_attack_instance_id,'target_actor_id',v_target_id,
      'natural',v_natural,'total',v_total,'target_ac',v_target_ac,
      'outcome',CASE WHEN v_hit THEN 'hit' ELSE 'miss' END,'critical',v_critical,
      'ability',v_spell_ability,'ability_modifier',v_ability_modifier,'proficiency_bonus',v_proficiency,
      'roll_authority','gm_attested'
    ));
  END LOOP;

  -- Every immediate attack recipe must have exactly one GM-attested first attack.
  -- This v1 cast owner rejects scaled/multi-beam recipes rather than accepting
  -- missing or extra attack results.
  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
    WHERE value->>'kind'='attack' AND value->'trigger'->>'event_type'='spell_cast'
  LOOP
    IF (SELECT count(*) FROM jsonb_array_elements(v_normalized_attacks) a(value)
         WHERE a.value->>'effect_id'=v_recipe->>'effect_id')<>1 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_RESULT_SET_INCOMPLETE','effect_id',v_recipe->>'effect_id');
    END IF;
  END LOOP;

  FOR v_effect_input IN SELECT value FROM jsonb_array_elements(p_effects)
  LOOP
    IF jsonb_typeof(v_effect_input) IS DISTINCT FROM 'object'
       OR (SELECT count(*) FROM jsonb_object_keys(v_effect_input)) NOT BETWEEN 4 AND 5
       OR NOT (v_effect_input ?& ARRAY['effect_id','target_actor_id','amount','damage_type'])
       OR coalesce(v_effect_input->>'amount','') !~ '^[0-9]{1,5}$'
       OR (v_effect_input->>'amount')::integer>99999
       OR coalesce(v_effect_input->>'damage_type','') !~ '^[a-z_]{1,24}$' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_EFFECT_DRAFT_INVALID');
    END IF;
    v_effect_id:=v_effect_input->>'effect_id';
    v_target_id:=v_effect_input->>'target_actor_id';
    v_amount:=(v_effect_input->>'amount')::integer;
    v_damage_type:=lower(v_effect_input->>'damage_type');
    SELECT value INTO v_recipe FROM jsonb_array_elements(v_spell.effect_recipes)
      WHERE value->>'effect_id'=v_effect_id;
    IF v_recipe IS NULL OR v_recipe->>'kind' NOT IN ('damage','attack')
       OR v_recipe->'damage' IS NULL OR v_recipe->'damage'='null'::jsonb
       OR lower(coalesce(v_recipe->'damage'->>'type',''))<>v_damage_type
       OR coalesce(v_recipe->'target'->>'entity_type','')<>'creature'
       OR (v_recipe->'save' IS NOT NULL AND v_recipe->'save'<>'null'::jsonb AND current_setting('gm_combat.save_receipt_validated',true) IS DISTINCT FROM 'on')
       OR (v_recipe->'target'->'area' IS NOT NULL AND v_recipe->'target'->'area'<>'null'::jsonb) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_DAMAGE_EFFECT_NOT_SUPPORTED','effect_id',v_effect_id);
    END IF;
    v_trigger:=v_recipe->'trigger';
    IF v_trigger->>'event_type'='attack_resolved' THEN
      IF v_recipe->>'kind'<>'damage'
         OR v_recipe->'target'->>'role'<>'original_target'
         OR v_trigger->>'actor_role'<>'attacker'
         OR v_trigger->>'activation'<>'automatic'
         OR v_trigger->'conditions'->>'attack_outcome'<>'hit'
         OR coalesce((v_trigger->>'consume_on_trigger')::boolean,false) IS DISTINCT FROM true
         OR NOT (v_effect_input ? 'attack_instance_id') THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
          'error_code','SPELL_ATTACK_FOLLOWUP_RECIPE_UNSUPPORTED','effect_id',v_effect_id);
      END IF;
      v_attack_instance_id:=v_effect_input->>'attack_instance_id';
      SELECT value INTO v_attack_match FROM jsonb_array_elements(v_normalized_attacks)
       WHERE value->>'attack_instance_id'=v_attack_instance_id
         AND value->>'target_actor_id'=v_target_id
         AND value->>'effect_id'=v_trigger->>'armed_by_effect_id'
         AND value->>'outcome'='hit';
      IF v_attack_match IS NULL THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
          'error_code','SPELL_DAMAGE_WITHOUT_VERIFIED_HIT','effect_id',v_effect_id);
      END IF;
    ELSIF v_trigger->>'event_type'='spell_cast' THEN
      IF current_setting('gm_combat.save_receipt_validated',true)='batch' THEN
        IF v_recipe->'save' IS NULL OR v_recipe->'save'='null'::jsonb
           OR NOT ((v_recipe->'target'->>'role'='all_eligible_creatures'
                    AND jsonb_typeof(v_recipe->'target'->'area')='object')
               OR (v_recipe->'target'->>'role'='selected_target'
                    AND v_recipe->'target'->'count'->>'unit'='creatures'
                    AND coalesce(v_recipe->'target'->'count'->>'maximum','') ~ '^[2-9][0-9]?$')) THEN
          RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
            'error_code','SPELL_AREA_SAVE_TARGET_RECIPE_UNSUPPORTED','effect_id',v_effect_id);
        END IF;
      ELSIF v_recipe->'target'->>'role'<>'selected_target'
         OR coalesce(v_recipe->'target'->'count'->>'minimum','0')<>'1'
         OR coalesce(v_recipe->'target'->'count'->>'maximum','0')<>'1' THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
          'error_code','SPELL_DIRECT_DAMAGE_TARGET_UNSUPPORTED','effect_id',v_effect_id);
      END IF;
      v_attack_instance_id:=NULL;
      IF v_recipe->>'kind'='attack' THEN
        SELECT value INTO v_attack_match FROM jsonb_array_elements(v_normalized_attacks)
         WHERE value->>'effect_id'=v_effect_id AND value->>'target_actor_id'=v_target_id
           AND value->>'outcome'='hit';
        IF v_attack_match IS NULL OR v_attack_match->>'attack_instance_id'
           IS DISTINCT FROM v_effect_input->>'attack_instance_id' THEN
          RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
            'error_code','SPELL_DAMAGE_WITHOUT_VERIFIED_HIT','effect_id',v_effect_id);
        END IF;
        v_attack_instance_id:=v_effect_input->>'attack_instance_id';
      END IF;
    ELSE
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_DAMAGE_TRIGGER_UNSUPPORTED','effect_id',v_effect_id);
    END IF;

    IF v_target_id IS NULL OR length(v_target_id) NOT BETWEEN 1 AND 100 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_DAMAGE_TARGET_INVALID');
    END IF;
    IF current_setting('gm_combat.save_receipt_validated',true)='batch' THEN
      IF (v_effect_id||':'||v_target_id)=ANY(v_seen_effect_targets) THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
          'error_code','SPELL_AREA_DUPLICATE_EFFECT_TARGET');
      END IF;
      v_seen_effect_targets:=array_append(v_seen_effect_targets,v_effect_id||':'||v_target_id);
    ELSE
      IF v_effect_id=ANY(v_seen_effect_ids) THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
          'error_code','SPELL_MULTITARGET_EFFECT_UNSUPPORTED');
      END IF;
      v_seen_effect_ids:=array_append(v_seen_effect_ids,v_effect_id);
    END IF;
    v_child_effects:=v_child_effects||jsonb_build_array(jsonb_build_object(
      'type','damage','target_actor_id',v_target_id,'source_actor_id',p_caster_member_id::text,
      'amount',v_amount,'damage_type',v_damage_type,'magical',true
    ));
    v_effect_results:=v_effect_results||jsonb_build_array(jsonb_build_object(
      'effect_id',v_effect_id,'target_actor_id',v_target_id,'amount',v_amount,
      'damage_type',v_damage_type,'attack_instance_id',v_attack_instance_id
    ));
  END LOOP;

  -- Every effect must have an implemented handler; a hit-triggered damage
  -- child cannot be silently omitted from the committed cast.
  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
  LOOP
    IF coalesce(v_recipe->>'kind','') NOT IN ('attack','damage') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_EFFECT_HANDLER_UNSUPPORTED','effect_id',v_recipe->>'effect_id',
        'effect_kind',v_recipe->>'kind');
    END IF;
    IF v_recipe->>'kind'='damage' AND v_recipe->'trigger'->>'event_type'='spell_cast'
       AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v_effect_results) x(value)
         WHERE x.value->>'effect_id'=v_recipe->>'effect_id') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_REQUIRED_DAMAGE_EFFECT_MISSING','effect_id',v_recipe->>'effect_id');
    END IF;
    IF v_recipe->>'kind'='damage' AND v_recipe->'trigger'->>'event_type'='attack_resolved'
       AND EXISTS(SELECT 1 FROM jsonb_array_elements(v_normalized_attacks) a(value)
         WHERE a.value->>'effect_id'=v_recipe->'trigger'->>'armed_by_effect_id'
           AND a.value->>'outcome'='hit')
       AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v_effect_results) x(value)
         WHERE x.value->>'effect_id'=v_recipe->>'effect_id') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_REQUIRED_DAMAGE_EFFECT_MISSING','effect_id',v_recipe->>'effect_id');
    END IF;
    IF v_recipe->>'kind'='attack' AND v_recipe->'damage' IS NOT NULL
       AND v_recipe->'damage'<>'null'::jsonb
       AND EXISTS(SELECT 1 FROM jsonb_array_elements(v_normalized_attacks) a(value)
         WHERE a.value->>'effect_id'=v_recipe->>'effect_id' AND a.value->>'outcome'='hit')
       AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v_effect_results) x(value)
         WHERE x.value->>'effect_id'=v_recipe->>'effect_id') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_REQUIRED_DAMAGE_EFFECT_MISSING','effect_id',v_recipe->>'effect_id');
    END IF;
  END LOOP;

  IF v_spell.casting_time_kind='action' THEN
    v_turn_action:=true; v_turn_bonus:=false;
  ELSE
    v_turn_action:=false; v_turn_bonus:=true;
  END IF;
  v_old_concentration:=nullif(v_spellcasting->>'concentration','');
  v_new_spellcasting:=v_spellcasting;
  IF v_spell_level>0 THEN
    v_used_slots:=jsonb_set(v_used_slots,ARRAY[p_slot_level::text],to_jsonb(v_slot_used+1),true);
    v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{usedSlots}',v_used_slots,true);
  END IF;
  IF v_spell.concentration THEN
    v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{concentration}',to_jsonb(p_spell_id),true);
    v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{concentrationStartedAt}',to_jsonb(v_now::text),true);
    v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{concentrationDurationMultiplier}','1'::jsonb,true);
  END IF;
  v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{updatedAt}',to_jsonb(v_now::text),true);
  -- The player row remains locked FOR UPDATE from the start of this operation.
  -- Preserve its complete verified JSON document, patching only spellcasting;
  -- the table guard is bypassed only by this transaction-local owner marker.
  v_character:=jsonb_set(v_character,'{spellcasting}',v_new_spellcasting,true);
  IF jsonb_typeof(v_character) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_CHARACTER_PATCH_INVALID: base_type=%, next_spellcasting_type=%, computed_type=%, spellcasting_type=%, used_slots_type=%',
      jsonb_typeof(v_player.character),jsonb_typeof(v_new_spellcasting),
      jsonb_typeof(jsonb_set(v_player.character,'{spellcasting}',v_new_spellcasting,true)),
      jsonb_typeof(v_spellcasting),jsonb_typeof(v_used_slots);
  END IF;
  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  UPDATE public.dnd_players
     SET character=v_character
   WHERE id=p_caster_member_id AND room_id=p_room_id;

  UPDATE gm_combat.turn_economy
     SET action_used=CASE WHEN v_turn_action THEN true ELSE action_used END,
         bonus_action_used=CASE WHEN v_turn_bonus THEN true ELSE bonus_action_used END,
         bonus_action_spell_cast=CASE WHEN v_turn_bonus THEN true ELSE bonus_action_spell_cast END,
         leveled_spell_cast=CASE WHEN v_spell_level>0 THEN true ELSE leveled_spell_cast END,
         action_spell_cast=CASE WHEN v_turn_action THEN true ELSE action_spell_cast END,
         revision=revision+1,updated_at=v_now
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id;

  IF jsonb_array_length(v_child_effects)>0 THEN
    v_child_idempotency:=left(p_idempotency_key,145)||':spell-effects';
    v_child_result:=public.gm_v5_apply_combat_effects_v1(
      p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,p_gm_user_id,
      v_child_command_id,p_operation_id,gen_random_uuid(),v_child_idempotency,
      p_request_digest,v_child_effects
    );
    IF v_child_result->>'status'<>'committed' THEN
      RAISE EXCEPTION 'V5_SPELL_CAST_CHILD_EFFECT_COMMIT_FAILED: %',v_child_result->>'error_code';
    END IF;
    SELECT coalesce(array_agg(value::uuid),'{}'::uuid[]) INTO v_child_event_ids
      FROM jsonb_array_elements_text(v_child_result->'committed_event_ids') e(value);
    v_post_effect_revision:=(v_child_result->>'resulting_revision')::bigint;
  ELSE
    v_post_effect_revision:=p_expected_revision;
  END IF;

  SELECT * INTO v_caster_state FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_caster_member_id::text FOR UPDATE;
  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(coalesce(resource_snapshot,'{}'::jsonb),
           '{spellcasting}',v_new_spellcasting,true),
         state_revision=state_revision+1,updated_at=v_now
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_caster_member_id::text;

  v_new_revision:=v_post_effect_revision+1;
  UPDATE gm_combat.encounters SET revision=v_new_revision,updated_at=v_now
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id;

  v_spell_event_id:=gen_random_uuid();
  v_event_payload:=jsonb_build_object(
    'operation_id',p_operation_id,'caster_member_id',p_caster_member_id,
    'spell_id',p_spell_id,'spell_name_tr',v_spell.name_tr,'spell_level',v_spell_level,
    'slot_level',p_slot_level,'slot_consumed',v_spell_level>0,
    'casting_time',v_spell.casting_time_kind,'concentration',v_spell.concentration,
    'replaced_concentration',v_old_concentration,
    'concentration_now',CASE WHEN v_spell.concentration THEN p_spell_id ELSE v_old_concentration END,
    'attack_results',v_normalized_attacks,'effects',v_effect_results,
    'component_validation','gm_attested','status','committed'
  );
  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES (
    v_spell_event_id,p_operation_id,p_command_id,p_encounter_id,p_world_id,p_campaign_id,p_room_id,
    v_new_revision,1,'combat.spell.cast',v_event_payload,'room'
  );
  INSERT INTO gm_combat.transactional_outbox(
    event_id,aggregate_id,world_id,campaign_id,room_id,aggregate_revision,topic,payload,status
  ) VALUES (
    v_spell_event_id,p_encounter_id,p_world_id,p_campaign_id,p_room_id,v_new_revision,
    'combat.spell.cast',
    jsonb_build_object('event_id',v_spell_event_id,'encounter_id',p_encounter_id,
      'aggregate_revision',v_new_revision,'event_type','combat.spell.cast','spell_cast',v_event_payload),
    'pending'
  );

  v_event_ids:=v_child_event_ids||ARRAY[v_spell_event_id];
  v_receipt:=jsonb_build_object(
    'status','committed','operation_id',p_operation_id,'spell_id',p_spell_id,
    'caster_member_id',p_caster_member_id,'spell_level',v_spell_level,'slot_level',p_slot_level,
    'slot_consumed',v_spell_level>0,'casting_time',v_spell.casting_time_kind,
    'replaced_concentration',v_old_concentration,
    'concentration',CASE WHEN v_spell.concentration THEN p_spell_id ELSE v_old_concentration END,
    'attack_results',v_normalized_attacks,'effects',v_effect_results,
    'child_effect_result',v_child_result,'resulting_revision',v_new_revision
  );
  INSERT INTO gm_combat.owner_command_receipts(
    command_id,operation_id,room_id,world_id,campaign_id,request_id,
    idempotency_key,request_digest,status,result_id,resulting_revision,
    committed_event_ids,receipt
  ) VALUES (
    p_command_id,p_operation_id,p_room_id,p_world_id,p_campaign_id,p_request_id,
    p_idempotency_key,p_request_digest,'committed',v_result_id,v_new_revision,
    v_event_ids,v_receipt
  );

  RETURN jsonb_build_object(
    'contract_version','GM_OWNER_RESULT_V1','status','committed',
    'request_id',p_request_id,'command_id',p_command_id,'operation_id',p_operation_id,
    'request_digest',p_request_digest,'result_id',v_result_id,'owner_engine','combat',
    'spell_id',p_spell_id,'slot_level',p_slot_level,'resulting_revision',v_new_revision,
    'committed_event_ids',to_jsonb(v_event_ids),'receipt',v_receipt,
    'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
      'action','query_operation','retry_after_ms',0),
    'completed_at',v_now
  );
END;
$fn$;

ALTER FUNCTION public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb) TO service_role;

NOTIFY pgrst,'reload schema';
COMMIT;
);
    v_slot_scale:=v_effect->'damage'->'per_slot_level';
    IF v_base_match IS NULL OR jsonb_typeof(v_slot_scale) IS DISTINCT FROM 'object'
       OR coalesce(v_slot_scale->>'type','')<>coalesce(v_effect->'damage'->>'type','') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_AREA_SAVE_SLOT_SCALING_INVALID');
    END IF;
    v_slot_match:=regexp_match(v_slot_scale->>'dice','^([1-9][0-9]?)d(4|6|8|10|12|20)$');
    IF v_slot_match IS NULL OR v_slot_match[2]<>v_base_match[2]
       OR p_slot_level<v_spell.spell_level THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_AREA_SAVE_SLOT_SCALING_INVALID');
    END IF;
    v_formula:=((v_base_match[1]::integer
      +(p_slot_level-v_spell.spell_level)*v_slot_match[1]::integer))::text||'d'||v_base_match[2];
  END IF;
  v_match:=regexp_match(v_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');
  IF v_match IS NULL THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_AREA_SAVE_DAMAGE_FORMULA_INVALID');
  END IF;

  SELECT * INTO v_damage FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_area_receipt_id AND room_id=p_room_id
     AND member_id=p_caster_member_id AND spell_id=p_spell_id
     AND effect_id=v_effect->>'effect_id' AND kind='damage' AND scope='effect'
     AND target_actor_id='effect:'||(v_effect->>'effect_id')
   FOR UPDATE;
  IF NOT FOUND OR v_damage.caster_member_id IS DISTINCT FROM p_caster_member_id
     OR v_damage.caster_sheet_revision IS DISTINCT FROM v_binding.revision
     OR v_damage.caster_state_revision IS DISTINCT FROM v_caster.state_revision
     OR v_damage.target_state_revision IS DISTINCT FROM v_caster.state_revision
     OR v_damage.sheet_revision IS DISTINCT FROM v_binding.revision
     OR v_damage.encounter_id IS DISTINCT FROM p_encounter_id
     OR v_damage.encounter_revision IS DISTINCT FROM p_expected_revision
     OR v_damage.critical IS DISTINCT FROM false
     OR v_damage.dice_expression IS DISTINCT FROM v_formula
     OR v_damage.total IS NULL THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_AREA_SHARED_DAMAGE_RECEIPT_INVALID');
  END IF;
  SELECT count(*),
         coalesce(sum(CASE WHEN d.value ~ '^[0-9]+$' THEN d.value::integer ELSE 0 END),0),
         coalesce(bool_and(CASE WHEN d.value ~ '^[0-9]+$'
           THEN d.value::integer BETWEEN 1 AND (v_match[2])::integer ELSE false END),false)
    INTO v_dice_count,v_dice_total,v_dice_valid
    FROM jsonb_array_elements_text(v_damage.dice) d(value);
  IF NOT v_dice_valid OR v_dice_count<>(v_match[1])::integer
     OR v_dice_total IS DISTINCT FROM v_damage.total THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_AREA_SHARED_DAMAGE_DICE_INVALID');
  END IF;

  SELECT count(*) INTO v_save_count FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_area_receipt_id AND room_id=p_room_id
     AND member_id=p_caster_member_id AND spell_id=p_spell_id
     AND effect_id=v_effect->>'effect_id' AND kind='saving_throw' AND scope='target';
  SELECT count(*) INTO v_damage_count FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_area_receipt_id AND room_id=p_room_id
     AND member_id=p_caster_member_id AND spell_id=p_spell_id
     AND effect_id=v_effect->>'effect_id' AND kind='damage' AND scope='effect';
  IF v_save_count<>cardinality(p_target_actor_ids) OR v_damage_count<>1 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_AREA_SAVE_RECEIPT_SET_INCOMPLETE');
  END IF;

  v_ability:=gm_combat.normalize_ability_2014(v_effect->'save'->>'ability');
  IF v_ability IS NULL OR v_parent.result->>'save_ability' IS DISTINCT FROM v_ability THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_AREA_SAVE_ABILITY_MISMATCH');
  END IF;

  FOR v_target_id IN SELECT value FROM unnest(p_target_actor_ids) x(value)
  LOOP
    SELECT * INTO v_save FROM gm_s02.spell_roll_receipts
     WHERE parent_receipt_id=p_s02_area_receipt_id AND room_id=p_room_id
       AND member_id=p_caster_member_id AND spell_id=p_spell_id
       AND effect_id=v_effect->>'effect_id' AND kind='saving_throw'
       AND scope='target' AND target_actor_id=v_target_id
     FOR UPDATE;
    IF NOT FOUND OR v_save.ability IS DISTINCT FROM v_ability
       OR v_save.save_dc IS DISTINCT FROM (v_parent.result->>'save_dc')::integer
       OR v_save.caster_member_id IS DISTINCT FROM p_caster_member_id
       OR v_save.caster_sheet_revision IS DISTINCT FROM v_binding.revision
       OR v_save.caster_state_revision IS DISTINCT FROM v_caster.state_revision
       OR v_save.encounter_id IS DISTINCT FROM p_encounter_id
       OR v_save.encounter_revision IS DISTINCT FROM p_expected_revision
       OR v_save.success IS NULL OR v_save.natural_roll NOT BETWEEN 1 AND 20 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_AREA_TARGET_SAVE_RECEIPT_INVALID','target_id',v_target_id);
    END IF;

    SELECT * INTO v_target FROM gm_combat.combatant_states
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_target_id
     FOR UPDATE;
    IF NOT FOUND OR v_target.actor_type NOT IN ('player','npc')
       OR v_target.state_revision IS DISTINCT FROM v_save.target_state_revision
       OR v_target.source_revision IS DISTINCT FROM v_save.sheet_revision THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
        'error_code','SPELL_AREA_TARGET_REVISION_CHANGED','target_id',v_target_id);
    END IF;
    IF v_target.actor_type='player' THEN
      SELECT * INTO v_target_player FROM public.dnd_players
       WHERE id=v_target_id::uuid AND room_id=p_room_id AND role='player' FOR SHARE;
      SELECT * INTO v_target_binding FROM gm_s02.bindings
       WHERE room_id=p_room_id AND member_id=v_target_id::uuid FOR SHARE;
      IF v_target_player.id IS NULL OR v_target_binding.member_id IS NULL
         OR v_target_binding.revision IS DISTINCT FROM v_save.sheet_revision
         OR v_target_binding.approved_revision IS DISTINCT FROM v_target_binding.revision
         OR gm_s02.character_roll_signature(v_target_player.character)
              IS DISTINCT FROM gm_s02.character_roll_signature(v_target_binding.approved_sheet) THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
          'error_code','SPELL_AREA_TARGET_PLAYER_APPROVAL_CHANGED','target_id',v_target_id);
      END IF;
    ELSE
      SELECT * INTO v_npc FROM gm_combat.npc_combat_profiles
       WHERE room_id=p_room_id AND actor_id=v_target_id
         AND revision=v_target.source_revision AND approved_at IS NOT NULL FOR SHARE;
      IF NOT FOUND OR v_target.sheet_snapshot IS DISTINCT FROM v_npc.profile THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
          'error_code','SPELL_AREA_TARGET_NPC_PROFILE_CHANGED','target_id',v_target_id);
      END IF;
    END IF;

    SELECT value INTO v_target_result FROM jsonb_array_elements(v_parent.result->'target_results')
     WHERE value->>'target_id'=v_target_id;
    IF v_target_result IS NULL
       OR v_target_result->>'receipt_id' IS DISTINCT FROM v_save.receipt_id::text
       OR v_target_result->>'ability' IS DISTINCT FROM v_save.ability
       OR (v_target_result->>'save_dc')::integer IS DISTINCT FROM v_save.save_dc
       OR (v_target_result->>'target_state_revision')::bigint IS DISTINCT FROM v_save.target_state_revision
       OR (v_target_result->>'sheet_revision')::bigint IS DISTINCT FROM v_save.sheet_revision
       OR (v_target_result->>'natural')::integer IS DISTINCT FROM v_save.natural_roll
       OR (v_target_result->>'total')::integer IS DISTINCT FROM v_save.total
       OR (v_target_result->>'success')::boolean IS DISTINCT FROM v_save.success
       OR (coalesce((v_target_result->>'auto_failure')::boolean,false)
           AND v_save.success IS DISTINCT FROM false)
       OR (NOT coalesce((v_target_result->>'auto_failure')::boolean,false)
           AND v_save.success IS DISTINCT FROM (v_save.total>=v_save.save_dc)) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_AREA_TARGET_SAVE_RESULT_BINDING_INVALID','target_id',v_target_id);
    END IF;

    v_outcome:=CASE WHEN v_save.success
      THEN v_effect->'save'->>'damage_on_success'
      ELSE v_effect->'save'->>'damage_on_failure' END;
    v_expected_amount:=CASE v_outcome WHEN 'none' THEN 0
      WHEN 'half' THEN floor(v_damage.total/2.0)::integer
      WHEN 'full' THEN v_damage.total ELSE -1 END;
    SELECT value INTO v_effect_input FROM jsonb_array_elements(p_effects)
     WHERE value->>'target_actor_id'=v_target_id;
    IF v_effect_input IS NULL
       OR (SELECT count(*) FROM jsonb_array_elements(p_effects)
            WHERE value->>'target_actor_id'=v_target_id)<>1
       OR (SELECT count(*) FROM jsonb_object_keys(v_effect_input))<>4
       OR v_effect_input->>'effect_id' IS DISTINCT FROM v_effect->>'effect_id'
       OR v_effect_input->>'damage_type' IS DISTINCT FROM v_effect->'damage'->>'type'
       OR coalesce(v_effect_input->>'amount','') !~ '^[0-9]{1,5}$'
       OR (v_effect_input->>'amount')::integer IS DISTINCT FROM v_expected_amount THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_AREA_TARGET_EFFECT_DRAFT_MISMATCH','target_id',v_target_id);
    END IF;

    v_name:=coalesce(v_target.display_name,v_target_id);
    v_names:=array_append(v_names,
      v_name||': '||(CASE WHEN v_save.success THEN 'başarılı' ELSE 'başarısız' END)||
      ' ('||v_save.total::text||', DC '||v_save.save_dc::text||')');
  END LOOP;

  PERFORM set_config('gm_combat.save_receipt_validated','batch',true);
  v_result:=public.gm_v5_cast_spell_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
    p_expected_character_revision,p_expected_turn_revision,p_gm_user_id,
    p_caster_member_id,p_command_id,p_operation_id,p_request_id,p_idempotency_key,
    p_request_digest,p_spell_id,p_slot_level,p_components_validated,'[]'::jsonb,p_effects
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN RETURN v_result; END IF;

  IF p_spell_id='burning_hands' AND cardinality(v_object_ids)>0 THEN
    SELECT jsonb_set(
      v_scene.scene_json,
      '{entities}',
      coalesce(jsonb_agg(
        CASE WHEN entity.value->>'id'=ANY(v_object_ids) THEN
          jsonb_set(
            entity.value,
            '{state}',
            jsonb_set(
              jsonb_set(coalesce(entity.value->'state','{}'::jsonb),
                '{burning}','true'::jsonb,true),
              '{ignitedBy}',to_jsonb('burning_hands'::text),true
            ),
            true
          )
        ELSE entity.value END
        ORDER BY entity.ordinality
      ),'[]'::jsonb),
      true
    )
    INTO v_scene_json_new
    FROM jsonb_array_elements(v_scene.scene_json->'entities')
      WITH ORDINALITY AS entity(value,ordinality);

    SELECT count(*) INTO v_ignited_object_count
      FROM jsonb_array_elements(v_scene_json_new->'entities') entity(value)
     WHERE entity.value->>'id'=ANY(v_object_ids)
       AND entity.value->'state'->>'burning'='true'
       AND entity.value->'state'->>'ignitedBy'='burning_hands';
    IF v_ignited_object_count<>cardinality(v_object_ids) THEN
      RAISE EXCEPTION 'SPELL_AREA_OBJECT_IGNITION_SCENE_WRITE_SET_INCOMPLETE';
    END IF;

    v_next_scene_revision:=v_scene.revision+1;
    v_scene_digest:=encode(sha256(convert_to(v_scene_json_new::text,'UTF8')),'hex');
    UPDATE gm_scene.room_scenes
       SET revision=v_next_scene_revision,scene_json=v_scene_json_new,
           scene_digest=v_scene_digest,updated_by=p_caster_member_id,updated_at=v_now
     WHERE room_id=p_room_id AND revision=v_scene.revision;
    IF NOT FOUND THEN RAISE EXCEPTION 'SPELL_AREA_OBJECT_IGNITION_SCENE_REVISION_RACE'; END IF;

    INSERT INTO gm_scene.scene_revision_events(
      room_id,revision,request_id,member_id,scene_digest,event_kind
    ) VALUES (
      p_room_id,v_next_scene_revision,p_request_id,p_caster_member_id,
      v_scene_digest,'scene.spell_ignition'
    );
  ELSE
    v_next_scene_revision:=v_scene.revision;
  END IF;

  v_result:=v_result||jsonb_build_object(
    'ignited_object_entity_ids',to_jsonb(v_object_ids),
    'ignited_object_count',cardinality(v_object_ids),
    'scene_revision',v_next_scene_revision
  );

  UPDATE gm_s02.spell_roll_receipts SET operation_id=p_operation_id,
    request_digest=p_request_digest,applied_at=v_now
   WHERE parent_receipt_id=p_s02_area_receipt_id
     AND operation_id IS NULL AND request_digest IS NULL AND applied_at IS NULL;
  GET DIAGNOSTICS v_row_count = ROW_COUNT;
  IF v_row_count<>cardinality(p_target_actor_ids)+1 THEN
    RAISE EXCEPTION 'S02_SPELL_AREA_RECEIPT_CONSUMPTION_ATOMICITY_FAILED';
  END IF;

  UPDATE gm_s02.receipts SET spell_cast_applied_at=v_now,
    spell_cast_operation_id=p_operation_id,spell_cast_request_digest=p_request_digest,
    spell_cast_apply_result=v_result
   WHERE id=p_s02_area_receipt_id AND spell_cast_applied_at IS NULL
     AND spell_cast_operation_id IS NULL AND spell_cast_request_digest IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_SPELL_AREA_PARENT_CONSUMPTION_RACE'; END IF;

  v_message:='Alan büyüsü kurtulma atışları · '||coalesce(nullif(array_to_string(v_names,' | '),''),'Kurtarma hedefi yok')
    ||' · Ortak hasar: '||v_damage.dice_expression||' = '||v_damage.total
    ||' '||coalesce(v_effect->'damage'->>'type','hasar')||'.';
  IF p_spell_id='burning_hands' THEN
    v_message:=v_message||' · Tutuşan nesne: '||cardinality(v_object_ids)||'.';
  END IF;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(p_room_id,(SELECT turn_no FROM public.dnd_rooms WHERE id=p_room_id),
    p_caster_member_id,'roll',v_message,'party');

  RETURN v_result||jsonb_build_object('save_receipt_id',p_s02_area_receipt_id,
    'damage_receipt_id',v_damage.receipt_id,'target_actor_ids',to_jsonb(p_target_actor_ids),
    'target_save_results',v_parent.result->'target_results','shared_damage',v_damage.total,
    'replayed',false);
END;
$fn$;


ALTER FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb) TO service_role;

CREATE OR REPLACE FUNCTION public.gm_v5_cast_spell_v1(
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_gm_user_id uuid,p_caster_member_id uuid,p_command_id uuid,p_operation_id uuid,p_request_id uuid,
  p_idempotency_key text,p_request_digest text,p_spell_id text,p_slot_level integer,
  p_components_validated boolean,p_attack_results jsonb,p_effects jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_existing gm_combat.owner_command_receipts%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_player public.dnd_players%ROWTYPE;
  v_binding record;
  v_caster_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_spell gm_combat.spell_catalog_v1%ROWTYPE;
  v_spellcasting jsonb;
  v_used_slots jsonb;
  v_created_slots jsonb;
  v_new_spellcasting jsonb;
  v_character jsonb;
  v_class text;
  v_subclass text;
  v_character_level integer;
  v_spell_level integer;
  v_spell_access boolean:=false;
  v_has_components boolean:=false;
  v_old_concentration text;
  v_new_revision bigint;
  v_post_effect_revision bigint;
  v_child_result jsonb;
  v_child_effects jsonb:='[]'::jsonb;
  v_normalized_attacks jsonb:='[]'::jsonb;
  v_attack_input jsonb;
  v_effect_input jsonb;
  v_recipe jsonb;
  v_source_recipe jsonb;
  v_trigger jsonb;
  v_attack_match jsonb;
  v_effect_id text;
  v_target_id text;
  v_attack_instance_id text;
  v_attack_index integer;
  v_natural integer;
  v_total integer;
  v_target_ac integer;
  v_spell_ability text;
  v_ability_score integer;
  v_ability_modifier integer;
  v_proficiency integer;
  v_hit boolean;
  v_critical boolean;
  v_amount integer;
  v_damage_type text;
  v_slot_total integer;
  v_slot_used integer;
  v_turn_action boolean;
  v_turn_bonus boolean;
  v_spell_event_id uuid:=gen_random_uuid();
  v_result_id uuid:=gen_random_uuid();
  v_child_command_id uuid:=gen_random_uuid();
  v_child_idempotency text;
  v_event_ids uuid[]:=ARRAY[]::uuid[];
  v_child_event_ids uuid[]:=ARRAY[]::uuid[];
  v_event_payload jsonb;
  v_receipt jsonb;
  v_effect_results jsonb:='[]'::jsonb;
  v_now timestamptz:=clock_timestamp();
  v_seen_effect_ids text[]:=ARRAY[]::text[];
  v_seen_effect_targets text[]:=ARRAY[]::text[];
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL OR p_encounter_id IS NULL
     OR p_expected_revision IS NULL OR p_expected_revision<1
     OR p_expected_character_revision IS NULL OR p_expected_character_revision<1
     OR p_expected_turn_revision IS NULL OR p_expected_turn_revision<1
     OR p_gm_user_id IS NULL OR p_caster_member_id IS NULL
     OR p_command_id IS NULL OR p_operation_id IS NULL OR p_request_id IS NULL
     OR p_idempotency_key IS NULL OR length(p_idempotency_key) NOT BETWEEN 8 AND 180
     OR p_request_digest IS NULL OR p_request_digest !~ '^sha256:[0-9a-f]{64}$'
     OR p_spell_id IS NULL OR p_spell_id !~ '^[a-z0-9]+(?:_[a-z0-9]+)*$'
     OR p_slot_level IS NULL OR p_slot_level NOT BETWEEN 0 AND 9
     OR p_components_validated IS DISTINCT FROM true
     OR jsonb_typeof(p_attack_results) IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_attack_results)>20
     OR jsonb_typeof(p_effects) IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_effects)>100 THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_INPUT_INVALID';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||p_room_id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended(
    'gm_combat:spell-cast:'||p_room_id::text||':'||p_idempotency_key,0));
  SELECT * INTO v_existing FROM gm_combat.owner_command_receipts
   WHERE room_id=p_room_id AND idempotency_key=p_idempotency_key FOR UPDATE;
  IF FOUND THEN
    IF v_existing.request_digest<>p_request_digest OR v_existing.command_id<>p_command_id
       OR v_existing.operation_id<>p_operation_id THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
        'error_code','SPELL_CAST_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN jsonb_build_object(
      'contract_version','GM_OWNER_RESULT_V1','status','duplicate',
      'request_id',p_request_id,'original_request_id',v_existing.request_id,
      'command_id',v_existing.command_id,'operation_id',v_existing.operation_id,
      'request_digest',v_existing.request_digest,'result_id',v_existing.result_id,
      'resulting_revision',v_existing.resulting_revision,
      'committed_event_ids',to_jsonb(v_existing.committed_event_ids),
      'receipt',v_existing.receipt,
      'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
        'action','query_operation','retry_after_ms',0)
    );
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id FOR UPDATE;
  IF NOT FOUND OR v_encounter.created_by IS DISTINCT FROM p_gm_user_id
     OR v_encounter.world_id IS DISTINCT FROM p_world_id
     OR v_encounter.campaign_id IS DISTINCT FROM p_campaign_id
     OR v_encounter.status IS DISTINCT FROM 'active'
     OR v_encounter.revision IS DISTINCT FROM p_expected_revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_CAST_ENCOUNTER_REVISION_MISMATCH',
      'current_revision',v_encounter.revision);
  END IF;

  SELECT * INTO v_player FROM public.dnd_players
   WHERE id=p_caster_member_id AND room_id=p_room_id AND role='player' FOR UPDATE;
  IF NOT FOUND OR jsonb_typeof(v_player.character) IS DISTINCT FROM 'object' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_CASTER_NOT_IN_ROOM');
  END IF;
  v_character:=v_player.character;

  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_caster_member_id FOR UPDATE;
  IF NOT FOUND OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_binding.revision IS DISTINCT FROM p_expected_character_revision
     OR v_binding.approved_sheet->'abilityScores' IS DISTINCT FROM v_character->'abilityScores' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_CAST_CHARACTER_APPROVAL_OR_REVISION_MISMATCH');
  END IF;

  SELECT * INTO v_caster_state FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_caster_member_id::text FOR UPDATE;
  IF NOT FOUND OR v_caster_state.actor_type<>'player'
     OR v_caster_state.source_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_CAST_COMBATANT_REVISION_MISMATCH');
  END IF;

  -- D&D 5e 2014: Rage ends concentration and prohibits spellcasting until it ends.
  -- This check lives in the atomic owner path, not the UI or S-02 receipt adapter.
  IF coalesce((v_caster_state.resource_snapshot #>> '{barbarian_rage,active}')::boolean,false) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_WHILE_RAGING');
  END IF;

  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id FOR UPDATE;
  IF NOT FOUND OR v_turn.revision IS DISTINCT FROM p_expected_turn_revision
     OR v_turn.actor_id IS DISTINCT FROM p_caster_member_id::text
     OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM p_caster_member_id::text THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_CAST_TURN_OR_REVISION_MISMATCH',
      'current_turn_revision',v_turn.revision);
  END IF;

  SELECT * INTO v_spell FROM gm_combat.spell_catalog_v1
   WHERE spell_id=p_spell_id AND status='verified' AND ruleset='dnd5e-2014';
  IF NOT FOUND THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_NOT_VERIFIED_IN_2014_CATALOG');
  END IF;
  IF v_spell.casting_time_kind NOT IN ('action','bonus_action') THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_CASTING_TIME_UNSUPPORTED');
  END IF;
  IF coalesce(v_spell.material->>'consumed','false')='true' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_CONSUMED_MATERIAL_OWNER_REQUIRED');
  END IF;

  v_spellcasting:=coalesce(v_character->'spellcasting','{}'::jsonb);
  IF jsonb_typeof(v_spellcasting) IS DISTINCT FROM 'object' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_CHARACTER_SPELLCASTING_INVALID');
  END IF;
  v_class:=coalesce(v_character->>'class',v_binding.approved_sheet->>'class','');
  v_subclass:=coalesce(v_character->>'subclass',v_binding.approved_sheet->>'subclass','');
  IF coalesce(v_character->>'level','') !~ '^[0-9]{1,2}$' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_CHARACTER_LEVEL_INVALID');
  END IF;
  v_character_level:=(v_character->>'level')::integer;
  IF v_character_level NOT BETWEEN 1 AND 20 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_CHARACTER_LEVEL_INVALID');
  END IF;
  v_spell_level:=v_spell.spell_level;
  IF (v_spell_level=0 AND p_slot_level<>0)
     OR (v_spell_level>0 AND p_slot_level<v_spell_level) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_SLOT_LEVEL_INVALID');
  END IF;

  v_spell_access:=
    (v_spell_level=0 AND (coalesce(v_spellcasting->'cantrips','[]'::jsonb) ? p_spell_id
      OR coalesce(v_spellcasting->>'raceCantrip','')=p_spell_id))
    OR (v_spell_level>0 AND (
      coalesce(v_spellcasting->'known','[]'::jsonb) ? p_spell_id
      OR coalesce(v_spellcasting->'prepared','[]'::jsonb) ? p_spell_id
      OR coalesce(v_spellcasting->'bonusPrepared','[]'::jsonb) ? p_spell_id
      OR coalesce(v_spellcasting->'magicalSecrets','[]'::jsonb) ? p_spell_id
    ));
  IF NOT v_spell_access THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_NOT_KNOWN_OR_PREPARED');
  END IF;

  v_has_components:=coalesce((v_spell.components->>'verbal')::boolean,false)
    OR coalesce((v_spell.components->>'somatic')::boolean,false)
    OR coalesce((v_spell.material->>'required')::boolean,false);
  IF v_has_components AND p_components_validated IS DISTINCT FROM true THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_COMPONENTS_NOT_VALIDATED');
  END IF;

  IF v_spell_level>0 THEN
    v_created_slots:=coalesce(v_spellcasting->'createdSlots','{}'::jsonb);
    v_used_slots:=coalesce(v_spellcasting->'usedSlots','{}'::jsonb);
    IF jsonb_typeof(v_created_slots) IS DISTINCT FROM 'object'
       OR jsonb_typeof(v_used_slots) IS DISTINCT FROM 'object'
       OR coalesce(v_used_slots->>p_slot_level::text,'0') !~ '^[0-9]{1,3}$' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_SLOT_COUNTERS_INVALID');
    END IF;
    v_slot_used:=coalesce((v_used_slots->>p_slot_level::text)::integer,0);
    v_slot_total:=gm_combat.spell_slot_total_v1(v_class,v_subclass,v_character_level,p_slot_level,v_created_slots);
    IF v_slot_total<1 OR v_slot_used>=v_slot_total THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','NO_SPELL_SLOT_AVAILABLE','slot_level',p_slot_level);
    END IF;
  END IF;

  IF v_spell.casting_time_kind='action' THEN
    IF v_turn.action_used THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ACTION_ALREADY_USED');
    END IF;
    IF v_spell_level>0 AND v_turn.bonus_action_spell_cast THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','BONUS_ACTION_SPELL_RESTRICTION');
    END IF;
  ELSE
    IF v_turn.bonus_action_used THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_BONUS_ACTION_ALREADY_USED');
    END IF;
    IF v_turn.action_spell_cast OR v_turn.leveled_spell_cast THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','BONUS_ACTION_SPELL_RESTRICTION');
    END IF;
  END IF;

  IF jsonb_typeof(v_spell.effect_recipes) IS DISTINCT FROM 'array'
     OR jsonb_array_length(v_spell.effect_recipes)<1 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_EFFECT_RECIPE_MISSING');
  END IF;
  IF p_spell_id='burning_hands' THEN
    IF jsonb_array_length(v_spell.effect_recipes)<>2
       OR (SELECT count(*) FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
            WHERE recipe.value->>'kind'='damage'
              AND recipe.value->>'effect_id'='burning_hands_cone_dexterity_save_fire_damage')<>1
       OR (SELECT count(*) FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
            WHERE recipe.value->>'kind'='object_ignition'
              AND recipe.value->>'effect_id'='burning_hands_ignite_flammable_objects')<>1 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','BURNING_HANDS_EFFECT_BUNDLE_INVALID');
    END IF;
  ELSIF EXISTS (
    SELECT 1 FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
     WHERE recipe.value->>'kind'='object_ignition'
  ) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_OBJECT_IGNITION_UNSUPPORTED');
  END IF;

  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
  LOOP
    IF v_recipe->>'kind'='object_ignition' THEN
      IF p_spell_id<>'burning_hands'
         OR v_recipe->>'effect_id'<>'burning_hands_ignite_flammable_objects'
         OR v_recipe->'target'->>'entity_type'<>'object'
         OR v_recipe->'target'->>'role'<>'affected_object'
         OR v_recipe->'target'->'area'->>'kind'<>'self'
         OR v_recipe->'target'->'area'->>'shape'<>'cone'
         OR v_recipe->'target'->'area'->'area_size'->>'unit'<>'feet'
         OR v_recipe->'target'->'area'->'area_size'->>'length'<>'15'
         OR v_recipe->'details'->>'excludes_worn_objects'<>'true'
         OR v_recipe->'details'->>'excludes_carried_objects'<>'true'
         OR v_recipe->'details'->>'ignites_flammable_objects'<>'true'
         OR v_recipe->'trigger'->>'event_type'<>'spell_cast'
         OR v_recipe->'trigger'->>'actor_role'<>'caster'
         OR v_recipe->'trigger'->>'activation'<>'automatic' THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
          'error_code','SPELL_OBJECT_IGNITION_RECIPE_INVALID');
      END IF;
      CONTINUE;
    END IF;
    IF coalesce(v_recipe->>'kind','') NOT IN ('attack','damage')
       OR coalesce(v_recipe->'target'->>'entity_type','')<>'creature'
       OR coalesce(v_recipe->'target'->>'role','') NOT IN ('selected_target','original_target','all_eligible_creatures')
       OR ((v_recipe->'target'->'area' IS NOT NULL AND v_recipe->'target'->'area'<>'null'::jsonb)
          AND current_setting('gm_combat.save_receipt_validated',true) IS DISTINCT FROM 'batch')
       OR (v_recipe->'target'->>'role'='all_eligible_creatures'
          AND current_setting('gm_combat.save_receipt_validated',true) IS DISTINCT FROM 'batch')
       OR (v_recipe->'save' IS NOT NULL AND v_recipe->'save'<>'null'::jsonb AND current_setting('gm_combat.save_receipt_validated',true) IS DISTINCT FROM 'on')
       OR (v_recipe->'details' IS NOT NULL AND v_recipe->'details'<>'null'::jsonb
          AND v_recipe->'details'<>'{}'::jsonb)
       OR v_recipe->'trigger' IS NULL THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_EFFECT_HANDLER_UNSUPPORTED','effect_id',v_recipe->>'effect_id',
        'effect_kind',v_recipe->>'kind');
    END IF;
    IF v_recipe->>'kind'='attack'
       AND (v_recipe->'trigger'->>'event_type'<>'spell_cast'
         OR v_recipe->'target'->>'role'<>'selected_target'
         OR coalesce(v_recipe->'target'->'count'->>'minimum','0')<>'1'
         OR coalesce(v_recipe->'target'->'count'->>'maximum','0')<>'1'
         OR jsonb_typeof(v_recipe->'attack') IS DISTINCT FROM 'object'
         OR coalesce((v_recipe->'attack'->>'attacks_per_cast')::integer,1)<>1
         OR (v_recipe->'scaling' IS NOT NULL AND v_recipe->'scaling'<>'null'::jsonb
            AND jsonb_typeof(v_recipe->'scaling')<>'array')
         OR coalesce(jsonb_array_length(CASE WHEN jsonb_typeof(v_recipe->'scaling')='array'
             THEN v_recipe->'scaling' ELSE '[]'::jsonb END),0)>0) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_ATTACK_RECIPE_UNSUPPORTED','effect_id',v_recipe->>'effect_id');
    END IF;
    IF v_recipe->>'kind'='damage' AND v_recipe->'trigger'->>'event_type' NOT IN ('spell_cast','attack_resolved') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_DAMAGE_TRIGGER_UNSUPPORTED','effect_id',v_recipe->>'effect_id');
    END IF;
  END LOOP;

  v_spell_ability:=lower(coalesce(nullif(v_spellcasting->>'castingAbility',''),
    CASE v_class
      WHEN 'Bard' THEN 'cha' WHEN 'Cleric' THEN 'wis' WHEN 'Druid' THEN 'wis'
      WHEN 'Paladin' THEN 'cha' WHEN 'Ranger' THEN 'wis' WHEN 'Sorcerer' THEN 'cha'
      WHEN 'Warlock' THEN 'cha' WHEN 'Wizard' THEN 'int'
      WHEN 'Fighter' THEN CASE WHEN v_subclass='eldritch_knight' THEN 'int' ELSE NULL END
      WHEN 'Rogue' THEN CASE WHEN v_subclass='arcane_trickster' THEN 'int' ELSE NULL END
      ELSE NULL END));
  IF v_spell_ability IS NOT NULL AND v_spell_ability NOT IN ('str','dex','con','int','wis','cha') THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CASTING_ABILITY_INVALID');
  END IF;
  v_proficiency:=2+floor((v_character_level-1)::numeric/4)::integer;

  FOR v_attack_input IN SELECT value FROM jsonb_array_elements(p_attack_results)
  LOOP
    IF jsonb_typeof(v_attack_input) IS DISTINCT FROM 'object'
       OR (SELECT count(*) FROM jsonb_object_keys(v_attack_input))<>5
       OR NOT (v_attack_input ?& ARRAY['effect_id','attack_instance_id','target_actor_id','natural','total']) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_RESULT_INVALID');
    END IF;
    v_effect_id:=v_attack_input->>'effect_id';
    v_attack_instance_id:=v_attack_input->>'attack_instance_id';
    v_target_id:=v_attack_input->>'target_actor_id';
    IF v_effect_id IS NULL OR v_attack_instance_id IS NULL OR v_target_id IS NULL
       OR coalesce(v_attack_input->>'natural','') !~ '^[0-9]{1,2}$'
       OR coalesce(v_attack_input->>'total','') !~ '^[0-9]{1,5}$' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_RESULT_INVALID');
    END IF;
    v_natural:=(v_attack_input->>'natural')::integer;
    v_total:=(v_attack_input->>'total')::integer;
    IF v_natural NOT BETWEEN 1 AND 20 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_NATURAL_INVALID');
    END IF;
    SELECT value INTO v_source_recipe FROM jsonb_array_elements(v_spell.effect_recipes)
      WHERE value->>'effect_id'=v_effect_id AND value->>'kind'='attack';
    IF v_source_recipe IS NULL OR v_source_recipe->'trigger'->>'event_type'<>'spell_cast'
       OR v_source_recipe->'target'->>'role'<>'selected_target' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_SOURCE_EFFECT_INVALID');
    END IF;
    IF v_attack_instance_id IS DISTINCT FROM v_effect_id||':attack:1'
       OR EXISTS(SELECT 1 FROM jsonb_array_elements(v_normalized_attacks) a(value)
          WHERE a.value->>'effect_id'=v_effect_id
             OR a.value->>'attack_instance_id'=v_attack_instance_id) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_INSTANCE_ID_INVALID');
    END IF;
    v_attack_index:=substring(v_attack_instance_id from length(v_effect_id)+9)::integer;
    SELECT * INTO v_target_state FROM gm_combat.combatant_states
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_target_id FOR SHARE;
    IF NOT FOUND OR v_target_state.actor_type NOT IN ('player','npc') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_TARGET_NOT_IN_ENCOUNTER');
    END IF;
    v_target_ac:=v_target_state.armor_class;
    IF v_spell_ability IS NULL
       OR coalesce(v_binding.approved_sheet->'abilityScores'->>v_spell_ability,'') !~ '^[0-9]{1,2}$' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_ATTACK_ABILITY_UNAVAILABLE');
    END IF;
    v_ability_score:=(v_binding.approved_sheet->'abilityScores'->>v_spell_ability)::integer;
    IF v_ability_score NOT BETWEEN 3 AND 30 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_ABILITY_SCORE_INVALID');
    END IF;
    v_ability_modifier:=floor((v_ability_score-10)::numeric/2)::integer;
    IF v_total<>v_natural+v_ability_modifier+v_proficiency THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_TOTAL_MISMATCH');
    END IF;
    v_hit:=v_natural<>1 AND (v_natural=20 OR v_total>=v_target_ac);
    v_critical:=v_natural=20;
    v_normalized_attacks:=v_normalized_attacks||jsonb_build_array(jsonb_build_object(
      'effect_id',v_effect_id,'attack_instance_id',v_attack_instance_id,'target_actor_id',v_target_id,
      'natural',v_natural,'total',v_total,'target_ac',v_target_ac,
      'outcome',CASE WHEN v_hit THEN 'hit' ELSE 'miss' END,'critical',v_critical,
      'ability',v_spell_ability,'ability_modifier',v_ability_modifier,'proficiency_bonus',v_proficiency,
      'roll_authority','gm_attested'
    ));
  END LOOP;

  -- Every immediate attack recipe must have exactly one GM-attested first attack.
  -- This v1 cast owner rejects scaled/multi-beam recipes rather than accepting
  -- missing or extra attack results.
  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
    WHERE value->>'kind'='attack' AND value->'trigger'->>'event_type'='spell_cast'
  LOOP
    IF (SELECT count(*) FROM jsonb_array_elements(v_normalized_attacks) a(value)
         WHERE a.value->>'effect_id'=v_recipe->>'effect_id')<>1 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_RESULT_SET_INCOMPLETE','effect_id',v_recipe->>'effect_id');
    END IF;
  END LOOP;

  FOR v_effect_input IN SELECT value FROM jsonb_array_elements(p_effects)
  LOOP
    IF jsonb_typeof(v_effect_input) IS DISTINCT FROM 'object'
       OR (SELECT count(*) FROM jsonb_object_keys(v_effect_input)) NOT BETWEEN 4 AND 5
       OR NOT (v_effect_input ?& ARRAY['effect_id','target_actor_id','amount','damage_type'])
       OR coalesce(v_effect_input->>'amount','') !~ '^[0-9]{1,5}$'
       OR (v_effect_input->>'amount')::integer>99999
       OR coalesce(v_effect_input->>'damage_type','') !~ '^[a-z_]{1,24}$' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_EFFECT_DRAFT_INVALID');
    END IF;
    v_effect_id:=v_effect_input->>'effect_id';
    v_target_id:=v_effect_input->>'target_actor_id';
    v_amount:=(v_effect_input->>'amount')::integer;
    v_damage_type:=lower(v_effect_input->>'damage_type');
    SELECT value INTO v_recipe FROM jsonb_array_elements(v_spell.effect_recipes)
      WHERE value->>'effect_id'=v_effect_id;
    IF v_recipe IS NULL OR v_recipe->>'kind' NOT IN ('damage','attack')
       OR v_recipe->'damage' IS NULL OR v_recipe->'damage'='null'::jsonb
       OR lower(coalesce(v_recipe->'damage'->>'type',''))<>v_damage_type
       OR coalesce(v_recipe->'target'->>'entity_type','')<>'creature'
       OR (v_recipe->'save' IS NOT NULL AND v_recipe->'save'<>'null'::jsonb AND current_setting('gm_combat.save_receipt_validated',true) IS DISTINCT FROM 'on')
       OR (v_recipe->'target'->'area' IS NOT NULL AND v_recipe->'target'->'area'<>'null'::jsonb) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_DAMAGE_EFFECT_NOT_SUPPORTED','effect_id',v_effect_id);
    END IF;
    v_trigger:=v_recipe->'trigger';
    IF v_trigger->>'event_type'='attack_resolved' THEN
      IF v_recipe->>'kind'<>'damage'
         OR v_recipe->'target'->>'role'<>'original_target'
         OR v_trigger->>'actor_role'<>'attacker'
         OR v_trigger->>'activation'<>'automatic'
         OR v_trigger->'conditions'->>'attack_outcome'<>'hit'
         OR coalesce((v_trigger->>'consume_on_trigger')::boolean,false) IS DISTINCT FROM true
         OR NOT (v_effect_input ? 'attack_instance_id') THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
          'error_code','SPELL_ATTACK_FOLLOWUP_RECIPE_UNSUPPORTED','effect_id',v_effect_id);
      END IF;
      v_attack_instance_id:=v_effect_input->>'attack_instance_id';
      SELECT value INTO v_attack_match FROM jsonb_array_elements(v_normalized_attacks)
       WHERE value->>'attack_instance_id'=v_attack_instance_id
         AND value->>'target_actor_id'=v_target_id
         AND value->>'effect_id'=v_trigger->>'armed_by_effect_id'
         AND value->>'outcome'='hit';
      IF v_attack_match IS NULL THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
          'error_code','SPELL_DAMAGE_WITHOUT_VERIFIED_HIT','effect_id',v_effect_id);
      END IF;
    ELSIF v_trigger->>'event_type'='spell_cast' THEN
      IF current_setting('gm_combat.save_receipt_validated',true)='batch' THEN
        IF v_recipe->'save' IS NULL OR v_recipe->'save'='null'::jsonb
           OR NOT ((v_recipe->'target'->>'role'='all_eligible_creatures'
                    AND jsonb_typeof(v_recipe->'target'->'area')='object')
               OR (v_recipe->'target'->>'role'='selected_target'
                    AND v_recipe->'target'->'count'->>'unit'='creatures'
                    AND coalesce(v_recipe->'target'->'count'->>'maximum','') ~ '^[2-9][0-9]?$')) THEN
          RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
            'error_code','SPELL_AREA_SAVE_TARGET_RECIPE_UNSUPPORTED','effect_id',v_effect_id);
        END IF;
      ELSIF v_recipe->'target'->>'role'<>'selected_target'
         OR coalesce(v_recipe->'target'->'count'->>'minimum','0')<>'1'
         OR coalesce(v_recipe->'target'->'count'->>'maximum','0')<>'1' THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
          'error_code','SPELL_DIRECT_DAMAGE_TARGET_UNSUPPORTED','effect_id',v_effect_id);
      END IF;
      v_attack_instance_id:=NULL;
      IF v_recipe->>'kind'='attack' THEN
        SELECT value INTO v_attack_match FROM jsonb_array_elements(v_normalized_attacks)
         WHERE value->>'effect_id'=v_effect_id AND value->>'target_actor_id'=v_target_id
           AND value->>'outcome'='hit';
        IF v_attack_match IS NULL OR v_attack_match->>'attack_instance_id'
           IS DISTINCT FROM v_effect_input->>'attack_instance_id' THEN
          RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
            'error_code','SPELL_DAMAGE_WITHOUT_VERIFIED_HIT','effect_id',v_effect_id);
        END IF;
        v_attack_instance_id:=v_effect_input->>'attack_instance_id';
      END IF;
    ELSE
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_DAMAGE_TRIGGER_UNSUPPORTED','effect_id',v_effect_id);
    END IF;

    IF v_target_id IS NULL OR length(v_target_id) NOT BETWEEN 1 AND 100 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_DAMAGE_TARGET_INVALID');
    END IF;
    IF current_setting('gm_combat.save_receipt_validated',true)='batch' THEN
      IF (v_effect_id||':'||v_target_id)=ANY(v_seen_effect_targets) THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
          'error_code','SPELL_AREA_DUPLICATE_EFFECT_TARGET');
      END IF;
      v_seen_effect_targets:=array_append(v_seen_effect_targets,v_effect_id||':'||v_target_id);
    ELSE
      IF v_effect_id=ANY(v_seen_effect_ids) THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
          'error_code','SPELL_MULTITARGET_EFFECT_UNSUPPORTED');
      END IF;
      v_seen_effect_ids:=array_append(v_seen_effect_ids,v_effect_id);
    END IF;
    v_child_effects:=v_child_effects||jsonb_build_array(jsonb_build_object(
      'type','damage','target_actor_id',v_target_id,'source_actor_id',p_caster_member_id::text,
      'amount',v_amount,'damage_type',v_damage_type,'magical',true
    ));
    v_effect_results:=v_effect_results||jsonb_build_array(jsonb_build_object(
      'effect_id',v_effect_id,'target_actor_id',v_target_id,'amount',v_amount,
      'damage_type',v_damage_type,'attack_instance_id',v_attack_instance_id
    ));
  END LOOP;

  -- Every effect must have an implemented handler; a hit-triggered damage
  -- child cannot be silently omitted from the committed cast.
  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
  LOOP
    IF coalesce(v_recipe->>'kind','') NOT IN ('attack','damage') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_EFFECT_HANDLER_UNSUPPORTED','effect_id',v_recipe->>'effect_id',
        'effect_kind',v_recipe->>'kind');
    END IF;
    IF v_recipe->>'kind'='damage' AND v_recipe->'trigger'->>'event_type'='spell_cast'
       AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v_effect_results) x(value)
         WHERE x.value->>'effect_id'=v_recipe->>'effect_id') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_REQUIRED_DAMAGE_EFFECT_MISSING','effect_id',v_recipe->>'effect_id');
    END IF;
    IF v_recipe->>'kind'='damage' AND v_recipe->'trigger'->>'event_type'='attack_resolved'
       AND EXISTS(SELECT 1 FROM jsonb_array_elements(v_normalized_attacks) a(value)
         WHERE a.value->>'effect_id'=v_recipe->'trigger'->>'armed_by_effect_id'
           AND a.value->>'outcome'='hit')
       AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v_effect_results) x(value)
         WHERE x.value->>'effect_id'=v_recipe->>'effect_id') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_REQUIRED_DAMAGE_EFFECT_MISSING','effect_id',v_recipe->>'effect_id');
    END IF;
    IF v_recipe->>'kind'='attack' AND v_recipe->'damage' IS NOT NULL
       AND v_recipe->'damage'<>'null'::jsonb
       AND EXISTS(SELECT 1 FROM jsonb_array_elements(v_normalized_attacks) a(value)
         WHERE a.value->>'effect_id'=v_recipe->>'effect_id' AND a.value->>'outcome'='hit')
       AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v_effect_results) x(value)
         WHERE x.value->>'effect_id'=v_recipe->>'effect_id') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_REQUIRED_DAMAGE_EFFECT_MISSING','effect_id',v_recipe->>'effect_id');
    END IF;
  END LOOP;

  IF v_spell.casting_time_kind='action' THEN
    v_turn_action:=true; v_turn_bonus:=false;
  ELSE
    v_turn_action:=false; v_turn_bonus:=true;
  END IF;
  v_old_concentration:=nullif(v_spellcasting->>'concentration','');
  v_new_spellcasting:=v_spellcasting;
  IF v_spell_level>0 THEN
    v_used_slots:=jsonb_set(v_used_slots,ARRAY[p_slot_level::text],to_jsonb(v_slot_used+1),true);
    v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{usedSlots}',v_used_slots,true);
  END IF;
  IF v_spell.concentration THEN
    v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{concentration}',to_jsonb(p_spell_id),true);
    v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{concentrationStartedAt}',to_jsonb(v_now::text),true);
    v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{concentrationDurationMultiplier}','1'::jsonb,true);
  END IF;
  v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{updatedAt}',to_jsonb(v_now::text),true);
  -- The player row remains locked FOR UPDATE from the start of this operation.
  -- Preserve its complete verified JSON document, patching only spellcasting;
  -- the table guard is bypassed only by this transaction-local owner marker.
  v_character:=jsonb_set(v_character,'{spellcasting}',v_new_spellcasting,true);
  IF jsonb_typeof(v_character) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_CHARACTER_PATCH_INVALID: base_type=%, next_spellcasting_type=%, computed_type=%, spellcasting_type=%, used_slots_type=%',
      jsonb_typeof(v_player.character),jsonb_typeof(v_new_spellcasting),
      jsonb_typeof(jsonb_set(v_player.character,'{spellcasting}',v_new_spellcasting,true)),
      jsonb_typeof(v_spellcasting),jsonb_typeof(v_used_slots);
  END IF;
  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  UPDATE public.dnd_players
     SET character=v_character
   WHERE id=p_caster_member_id AND room_id=p_room_id;

  UPDATE gm_combat.turn_economy
     SET action_used=CASE WHEN v_turn_action THEN true ELSE action_used END,
         bonus_action_used=CASE WHEN v_turn_bonus THEN true ELSE bonus_action_used END,
         bonus_action_spell_cast=CASE WHEN v_turn_bonus THEN true ELSE bonus_action_spell_cast END,
         leveled_spell_cast=CASE WHEN v_spell_level>0 THEN true ELSE leveled_spell_cast END,
         action_spell_cast=CASE WHEN v_turn_action THEN true ELSE action_spell_cast END,
         revision=revision+1,updated_at=v_now
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id;

  IF jsonb_array_length(v_child_effects)>0 THEN
    v_child_idempotency:=left(p_idempotency_key,145)||':spell-effects';
    v_child_result:=public.gm_v5_apply_combat_effects_v1(
      p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,p_gm_user_id,
      v_child_command_id,p_operation_id,gen_random_uuid(),v_child_idempotency,
      p_request_digest,v_child_effects
    );
    IF v_child_result->>'status'<>'committed' THEN
      RAISE EXCEPTION 'V5_SPELL_CAST_CHILD_EFFECT_COMMIT_FAILED: %',v_child_result->>'error_code';
    END IF;
    SELECT coalesce(array_agg(value::uuid),'{}'::uuid[]) INTO v_child_event_ids
      FROM jsonb_array_elements_text(v_child_result->'committed_event_ids') e(value);
    v_post_effect_revision:=(v_child_result->>'resulting_revision')::bigint;
  ELSE
    v_post_effect_revision:=p_expected_revision;
  END IF;

  SELECT * INTO v_caster_state FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_caster_member_id::text FOR UPDATE;
  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(coalesce(resource_snapshot,'{}'::jsonb),
           '{spellcasting}',v_new_spellcasting,true),
         state_revision=state_revision+1,updated_at=v_now
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_caster_member_id::text;

  v_new_revision:=v_post_effect_revision+1;
  UPDATE gm_combat.encounters SET revision=v_new_revision,updated_at=v_now
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id;

  v_spell_event_id:=gen_random_uuid();
  v_event_payload:=jsonb_build_object(
    'operation_id',p_operation_id,'caster_member_id',p_caster_member_id,
    'spell_id',p_spell_id,'spell_name_tr',v_spell.name_tr,'spell_level',v_spell_level,
    'slot_level',p_slot_level,'slot_consumed',v_spell_level>0,
    'casting_time',v_spell.casting_time_kind,'concentration',v_spell.concentration,
    'replaced_concentration',v_old_concentration,
    'concentration_now',CASE WHEN v_spell.concentration THEN p_spell_id ELSE v_old_concentration END,
    'attack_results',v_normalized_attacks,'effects',v_effect_results,
    'component_validation','gm_attested','status','committed'
  );
  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES (
    v_spell_event_id,p_operation_id,p_command_id,p_encounter_id,p_world_id,p_campaign_id,p_room_id,
    v_new_revision,1,'combat.spell.cast',v_event_payload,'room'
  );
  INSERT INTO gm_combat.transactional_outbox(
    event_id,aggregate_id,world_id,campaign_id,room_id,aggregate_revision,topic,payload,status
  ) VALUES (
    v_spell_event_id,p_encounter_id,p_world_id,p_campaign_id,p_room_id,v_new_revision,
    'combat.spell.cast',
    jsonb_build_object('event_id',v_spell_event_id,'encounter_id',p_encounter_id,
      'aggregate_revision',v_new_revision,'event_type','combat.spell.cast','spell_cast',v_event_payload),
    'pending'
  );

  v_event_ids:=v_child_event_ids||ARRAY[v_spell_event_id];
  v_receipt:=jsonb_build_object(
    'status','committed','operation_id',p_operation_id,'spell_id',p_spell_id,
    'caster_member_id',p_caster_member_id,'spell_level',v_spell_level,'slot_level',p_slot_level,
    'slot_consumed',v_spell_level>0,'casting_time',v_spell.casting_time_kind,
    'replaced_concentration',v_old_concentration,
    'concentration',CASE WHEN v_spell.concentration THEN p_spell_id ELSE v_old_concentration END,
    'attack_results',v_normalized_attacks,'effects',v_effect_results,
    'child_effect_result',v_child_result,'resulting_revision',v_new_revision
  );
  INSERT INTO gm_combat.owner_command_receipts(
    command_id,operation_id,room_id,world_id,campaign_id,request_id,
    idempotency_key,request_digest,status,result_id,resulting_revision,
    committed_event_ids,receipt
  ) VALUES (
    p_command_id,p_operation_id,p_room_id,p_world_id,p_campaign_id,p_request_id,
    p_idempotency_key,p_request_digest,'committed',v_result_id,v_new_revision,
    v_event_ids,v_receipt
  );

  RETURN jsonb_build_object(
    'contract_version','GM_OWNER_RESULT_V1','status','committed',
    'request_id',p_request_id,'command_id',p_command_id,'operation_id',p_operation_id,
    'request_digest',p_request_digest,'result_id',v_result_id,'owner_engine','combat',
    'spell_id',p_spell_id,'slot_level',p_slot_level,'resulting_revision',v_new_revision,
    'committed_event_ids',to_jsonb(v_event_ids),'receipt',v_receipt,
    'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
      'action','query_operation','retry_after_ms',0),
    'completed_at',v_now
  );
END;
$fn$;

ALTER FUNCTION public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb) TO service_role;

NOTIFY pgrst,'reload schema';
COMMIT;
);
    v_slot_scale:=v_effect->'damage'->'per_slot_level';
    IF v_base_match IS NULL OR jsonb_typeof(v_slot_scale) IS DISTINCT FROM 'object'
       OR coalesce(v_slot_scale->>'type','')<>coalesce(v_effect->'damage'->>'type','') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_AREA_SAVE_SLOT_SCALING_INVALID');
    END IF;
    v_slot_match:=regexp_match(v_slot_scale->>'dice','^([1-9][0-9]?)d(4|6|8|10|12|20)$');
    IF v_slot_match IS NULL OR v_slot_match[2]<>v_base_match[2]
       OR p_slot_level<v_spell.spell_level THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_AREA_SAVE_SLOT_SCALING_INVALID');
    END IF;
    v_formula:=((v_base_match[1]::integer
      +(p_slot_level-v_spell.spell_level)*v_slot_match[1]::integer))::text||'d'||v_base_match[2];
  END IF;
  v_match:=regexp_match(v_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');
  IF v_match IS NULL THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_AREA_SAVE_DAMAGE_FORMULA_INVALID');
  END IF;

  SELECT * INTO v_damage FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_area_receipt_id AND room_id=p_room_id
     AND member_id=p_caster_member_id AND spell_id=p_spell_id
     AND effect_id=v_effect->>'effect_id' AND kind='damage' AND scope='effect'
     AND target_actor_id='effect:'||(v_effect->>'effect_id')
   FOR UPDATE;
  IF NOT FOUND OR v_damage.caster_member_id IS DISTINCT FROM p_caster_member_id
     OR v_damage.caster_sheet_revision IS DISTINCT FROM v_binding.revision
     OR v_damage.caster_state_revision IS DISTINCT FROM v_caster.state_revision
     OR v_damage.target_state_revision IS DISTINCT FROM v_caster.state_revision
     OR v_damage.sheet_revision IS DISTINCT FROM v_binding.revision
     OR v_damage.encounter_id IS DISTINCT FROM p_encounter_id
     OR v_damage.encounter_revision IS DISTINCT FROM p_expected_revision
     OR v_damage.critical IS DISTINCT FROM false
     OR v_damage.dice_expression IS DISTINCT FROM v_formula
     OR v_damage.total IS NULL THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_AREA_SHARED_DAMAGE_RECEIPT_INVALID');
  END IF;
  SELECT count(*),
         coalesce(sum(CASE WHEN d.value ~ '^[0-9]+$' THEN d.value::integer ELSE 0 END),0),
         coalesce(bool_and(CASE WHEN d.value ~ '^[0-9]+$'
           THEN d.value::integer BETWEEN 1 AND (v_match[2])::integer ELSE false END),false)
    INTO v_dice_count,v_dice_total,v_dice_valid
    FROM jsonb_array_elements_text(v_damage.dice) d(value);
  IF NOT v_dice_valid OR v_dice_count<>(v_match[1])::integer
     OR v_dice_total IS DISTINCT FROM v_damage.total THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_AREA_SHARED_DAMAGE_DICE_INVALID');
  END IF;

  SELECT count(*) INTO v_save_count FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_area_receipt_id AND room_id=p_room_id
     AND member_id=p_caster_member_id AND spell_id=p_spell_id
     AND effect_id=v_effect->>'effect_id' AND kind='saving_throw' AND scope='target';
  SELECT count(*) INTO v_damage_count FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_area_receipt_id AND room_id=p_room_id
     AND member_id=p_caster_member_id AND spell_id=p_spell_id
     AND effect_id=v_effect->>'effect_id' AND kind='damage' AND scope='effect';
  IF v_save_count<>cardinality(p_target_actor_ids) OR v_damage_count<>1 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_AREA_SAVE_RECEIPT_SET_INCOMPLETE');
  END IF;

  v_ability:=gm_combat.normalize_ability_2014(v_effect->'save'->>'ability');
  IF v_ability IS NULL OR v_parent.result->>'save_ability' IS DISTINCT FROM v_ability THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_AREA_SAVE_ABILITY_MISMATCH');
  END IF;

  FOR v_target_id IN SELECT value FROM unnest(p_target_actor_ids) x(value)
  LOOP
    SELECT * INTO v_save FROM gm_s02.spell_roll_receipts
     WHERE parent_receipt_id=p_s02_area_receipt_id AND room_id=p_room_id
       AND member_id=p_caster_member_id AND spell_id=p_spell_id
       AND effect_id=v_effect->>'effect_id' AND kind='saving_throw'
       AND scope='target' AND target_actor_id=v_target_id
     FOR UPDATE;
    IF NOT FOUND OR v_save.ability IS DISTINCT FROM v_ability
       OR v_save.save_dc IS DISTINCT FROM (v_parent.result->>'save_dc')::integer
       OR v_save.caster_member_id IS DISTINCT FROM p_caster_member_id
       OR v_save.caster_sheet_revision IS DISTINCT FROM v_binding.revision
       OR v_save.caster_state_revision IS DISTINCT FROM v_caster.state_revision
       OR v_save.encounter_id IS DISTINCT FROM p_encounter_id
       OR v_save.encounter_revision IS DISTINCT FROM p_expected_revision
       OR v_save.success IS NULL OR v_save.natural_roll NOT BETWEEN 1 AND 20 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_AREA_TARGET_SAVE_RECEIPT_INVALID','target_id',v_target_id);
    END IF;

    SELECT * INTO v_target FROM gm_combat.combatant_states
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_target_id
     FOR UPDATE;
    IF NOT FOUND OR v_target.actor_type NOT IN ('player','npc')
       OR v_target.state_revision IS DISTINCT FROM v_save.target_state_revision
       OR v_target.source_revision IS DISTINCT FROM v_save.sheet_revision THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
        'error_code','SPELL_AREA_TARGET_REVISION_CHANGED','target_id',v_target_id);
    END IF;
    IF v_target.actor_type='player' THEN
      SELECT * INTO v_target_player FROM public.dnd_players
       WHERE id=v_target_id::uuid AND room_id=p_room_id AND role='player' FOR SHARE;
      SELECT * INTO v_target_binding FROM gm_s02.bindings
       WHERE room_id=p_room_id AND member_id=v_target_id::uuid FOR SHARE;
      IF v_target_player.id IS NULL OR v_target_binding.member_id IS NULL
         OR v_target_binding.revision IS DISTINCT FROM v_save.sheet_revision
         OR v_target_binding.approved_revision IS DISTINCT FROM v_target_binding.revision
         OR gm_s02.character_roll_signature(v_target_player.character)
              IS DISTINCT FROM gm_s02.character_roll_signature(v_target_binding.approved_sheet) THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
          'error_code','SPELL_AREA_TARGET_PLAYER_APPROVAL_CHANGED','target_id',v_target_id);
      END IF;
    ELSE
      SELECT * INTO v_npc FROM gm_combat.npc_combat_profiles
       WHERE room_id=p_room_id AND actor_id=v_target_id
         AND revision=v_target.source_revision AND approved_at IS NOT NULL FOR SHARE;
      IF NOT FOUND OR v_target.sheet_snapshot IS DISTINCT FROM v_npc.profile THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
          'error_code','SPELL_AREA_TARGET_NPC_PROFILE_CHANGED','target_id',v_target_id);
      END IF;
    END IF;

    SELECT value INTO v_target_result FROM jsonb_array_elements(v_parent.result->'target_results')
     WHERE value->>'target_id'=v_target_id;
    IF v_target_result IS NULL
       OR v_target_result->>'receipt_id' IS DISTINCT FROM v_save.receipt_id::text
       OR v_target_result->>'ability' IS DISTINCT FROM v_save.ability
       OR (v_target_result->>'save_dc')::integer IS DISTINCT FROM v_save.save_dc
       OR (v_target_result->>'target_state_revision')::bigint IS DISTINCT FROM v_save.target_state_revision
       OR (v_target_result->>'sheet_revision')::bigint IS DISTINCT FROM v_save.sheet_revision
       OR (v_target_result->>'natural')::integer IS DISTINCT FROM v_save.natural_roll
       OR (v_target_result->>'total')::integer IS DISTINCT FROM v_save.total
       OR (v_target_result->>'success')::boolean IS DISTINCT FROM v_save.success
       OR (coalesce((v_target_result->>'auto_failure')::boolean,false)
           AND v_save.success IS DISTINCT FROM false)
       OR (NOT coalesce((v_target_result->>'auto_failure')::boolean,false)
           AND v_save.success IS DISTINCT FROM (v_save.total>=v_save.save_dc)) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_AREA_TARGET_SAVE_RESULT_BINDING_INVALID','target_id',v_target_id);
    END IF;

    v_outcome:=CASE WHEN v_save.success
      THEN v_effect->'save'->>'damage_on_success'
      ELSE v_effect->'save'->>'damage_on_failure' END;
    v_expected_amount:=CASE v_outcome WHEN 'none' THEN 0
      WHEN 'half' THEN floor(v_damage.total/2.0)::integer
      WHEN 'full' THEN v_damage.total ELSE -1 END;
    SELECT value INTO v_effect_input FROM jsonb_array_elements(p_effects)
     WHERE value->>'target_actor_id'=v_target_id;
    IF v_effect_input IS NULL
       OR (SELECT count(*) FROM jsonb_array_elements(p_effects)
            WHERE value->>'target_actor_id'=v_target_id)<>1
       OR (SELECT count(*) FROM jsonb_object_keys(v_effect_input))<>4
       OR v_effect_input->>'effect_id' IS DISTINCT FROM v_effect->>'effect_id'
       OR v_effect_input->>'damage_type' IS DISTINCT FROM v_effect->'damage'->>'type'
       OR coalesce(v_effect_input->>'amount','') !~ '^[0-9]{1,5}$'
       OR (v_effect_input->>'amount')::integer IS DISTINCT FROM v_expected_amount THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_AREA_TARGET_EFFECT_DRAFT_MISMATCH','target_id',v_target_id);
    END IF;

    v_name:=coalesce(v_target.display_name,v_target_id);
    v_names:=array_append(v_names,
      v_name||': '||(CASE WHEN v_save.success THEN 'başarılı' ELSE 'başarısız' END)||
      ' ('||v_save.total::text||', DC '||v_save.save_dc::text||')');
  END LOOP;

  PERFORM set_config('gm_combat.save_receipt_validated','batch',true);
  v_result:=public.gm_v5_cast_spell_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
    p_expected_character_revision,p_expected_turn_revision,p_gm_user_id,
    p_caster_member_id,p_command_id,p_operation_id,p_request_id,p_idempotency_key,
    p_request_digest,p_spell_id,p_slot_level,p_components_validated,'[]'::jsonb,p_effects
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN RETURN v_result; END IF;

  IF p_spell_id='burning_hands' AND cardinality(v_object_ids)>0 THEN
    SELECT jsonb_set(
      v_scene.scene_json,
      '{entities}',
      coalesce(jsonb_agg(
        CASE WHEN entity.value->>'id'=ANY(v_object_ids) THEN
          jsonb_set(
            entity.value,
            '{state}',
            jsonb_set(
              jsonb_set(coalesce(entity.value->'state','{}'::jsonb),
                '{burning}','true'::jsonb,true),
              '{ignitedBy}',to_jsonb('burning_hands'::text),true
            ),
            true
          )
        ELSE entity.value END
        ORDER BY entity.ordinality
      ),'[]'::jsonb),
      true
    )
    INTO v_scene_json_new
    FROM jsonb_array_elements(v_scene.scene_json->'entities')
      WITH ORDINALITY AS entity(value,ordinality);

    SELECT count(*) INTO v_ignited_object_count
      FROM jsonb_array_elements(v_scene_json_new->'entities') entity(value)
     WHERE entity.value->>'id'=ANY(v_object_ids)
       AND entity.value->'state'->>'burning'='true'
       AND entity.value->'state'->>'ignitedBy'='burning_hands';
    IF v_ignited_object_count<>cardinality(v_object_ids) THEN
      RAISE EXCEPTION 'SPELL_AREA_OBJECT_IGNITION_SCENE_WRITE_SET_INCOMPLETE';
    END IF;

    v_next_scene_revision:=v_scene.revision+1;
    v_scene_digest:=encode(sha256(convert_to(v_scene_json_new::text,'UTF8')),'hex');
    UPDATE gm_scene.room_scenes
       SET revision=v_next_scene_revision,scene_json=v_scene_json_new,
           scene_digest=v_scene_digest,updated_by=p_caster_member_id,updated_at=v_now
     WHERE room_id=p_room_id AND revision=v_scene.revision;
    IF NOT FOUND THEN RAISE EXCEPTION 'SPELL_AREA_OBJECT_IGNITION_SCENE_REVISION_RACE'; END IF;

    INSERT INTO gm_scene.scene_revision_events(
      room_id,revision,request_id,member_id,scene_digest,event_kind
    ) VALUES (
      p_room_id,v_next_scene_revision,p_request_id,p_caster_member_id,
      v_scene_digest,'scene.spell_ignition'
    );
  ELSE
    v_next_scene_revision:=v_scene.revision;
  END IF;

  v_result:=v_result||jsonb_build_object(
    'ignited_object_entity_ids',to_jsonb(v_object_ids),
    'ignited_object_count',cardinality(v_object_ids),
    'scene_revision',v_next_scene_revision
  );

  UPDATE gm_s02.spell_roll_receipts SET operation_id=p_operation_id,
    request_digest=p_request_digest,applied_at=v_now
   WHERE parent_receipt_id=p_s02_area_receipt_id
     AND operation_id IS NULL AND request_digest IS NULL AND applied_at IS NULL;
  GET DIAGNOSTICS v_row_count = ROW_COUNT;
  IF v_row_count<>cardinality(p_target_actor_ids)+1 THEN
    RAISE EXCEPTION 'S02_SPELL_AREA_RECEIPT_CONSUMPTION_ATOMICITY_FAILED';
  END IF;

  UPDATE gm_s02.receipts SET spell_cast_applied_at=v_now,
    spell_cast_operation_id=p_operation_id,spell_cast_request_digest=p_request_digest,
    spell_cast_apply_result=v_result
   WHERE id=p_s02_area_receipt_id AND spell_cast_applied_at IS NULL
     AND spell_cast_operation_id IS NULL AND spell_cast_request_digest IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_SPELL_AREA_PARENT_CONSUMPTION_RACE'; END IF;

  v_message:='Alan büyüsü kurtulma atışları · '||coalesce(nullif(array_to_string(v_names,' | '),''),'Kurtarma hedefi yok')
    ||' · Ortak hasar: '||v_damage.dice_expression||' = '||v_damage.total
    ||' '||coalesce(v_effect->'damage'->>'type','hasar')||'.';
  IF p_spell_id='burning_hands' THEN
    v_message:=v_message||' · Tutuşan nesne: '||cardinality(v_object_ids)||'.';
  END IF;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(p_room_id,(SELECT turn_no FROM public.dnd_rooms WHERE id=p_room_id),
    p_caster_member_id,'roll',v_message,'party');

  RETURN v_result||jsonb_build_object('save_receipt_id',p_s02_area_receipt_id,
    'damage_receipt_id',v_damage.receipt_id,'target_actor_ids',to_jsonb(p_target_actor_ids),
    'target_save_results',v_parent.result->'target_results','shared_damage',v_damage.total,
    'replayed',false);
END;
$fn$;


ALTER FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb) TO service_role;

CREATE OR REPLACE FUNCTION public.gm_v5_cast_spell_v1(
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_gm_user_id uuid,p_caster_member_id uuid,p_command_id uuid,p_operation_id uuid,p_request_id uuid,
  p_idempotency_key text,p_request_digest text,p_spell_id text,p_slot_level integer,
  p_components_validated boolean,p_attack_results jsonb,p_effects jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_existing gm_combat.owner_command_receipts%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_player public.dnd_players%ROWTYPE;
  v_binding record;
  v_caster_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_spell gm_combat.spell_catalog_v1%ROWTYPE;
  v_spellcasting jsonb;
  v_used_slots jsonb;
  v_created_slots jsonb;
  v_new_spellcasting jsonb;
  v_character jsonb;
  v_class text;
  v_subclass text;
  v_character_level integer;
  v_spell_level integer;
  v_spell_access boolean:=false;
  v_has_components boolean:=false;
  v_old_concentration text;
  v_new_revision bigint;
  v_post_effect_revision bigint;
  v_child_result jsonb;
  v_child_effects jsonb:='[]'::jsonb;
  v_normalized_attacks jsonb:='[]'::jsonb;
  v_attack_input jsonb;
  v_effect_input jsonb;
  v_recipe jsonb;
  v_source_recipe jsonb;
  v_trigger jsonb;
  v_attack_match jsonb;
  v_effect_id text;
  v_target_id text;
  v_attack_instance_id text;
  v_attack_index integer;
  v_natural integer;
  v_total integer;
  v_target_ac integer;
  v_spell_ability text;
  v_ability_score integer;
  v_ability_modifier integer;
  v_proficiency integer;
  v_hit boolean;
  v_critical boolean;
  v_amount integer;
  v_damage_type text;
  v_slot_total integer;
  v_slot_used integer;
  v_turn_action boolean;
  v_turn_bonus boolean;
  v_spell_event_id uuid:=gen_random_uuid();
  v_result_id uuid:=gen_random_uuid();
  v_child_command_id uuid:=gen_random_uuid();
  v_child_idempotency text;
  v_event_ids uuid[]:=ARRAY[]::uuid[];
  v_child_event_ids uuid[]:=ARRAY[]::uuid[];
  v_event_payload jsonb;
  v_receipt jsonb;
  v_effect_results jsonb:='[]'::jsonb;
  v_now timestamptz:=clock_timestamp();
  v_seen_effect_ids text[]:=ARRAY[]::text[];
  v_seen_effect_targets text[]:=ARRAY[]::text[];
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL OR p_encounter_id IS NULL
     OR p_expected_revision IS NULL OR p_expected_revision<1
     OR p_expected_character_revision IS NULL OR p_expected_character_revision<1
     OR p_expected_turn_revision IS NULL OR p_expected_turn_revision<1
     OR p_gm_user_id IS NULL OR p_caster_member_id IS NULL
     OR p_command_id IS NULL OR p_operation_id IS NULL OR p_request_id IS NULL
     OR p_idempotency_key IS NULL OR length(p_idempotency_key) NOT BETWEEN 8 AND 180
     OR p_request_digest IS NULL OR p_request_digest !~ '^sha256:[0-9a-f]{64}$'
     OR p_spell_id IS NULL OR p_spell_id !~ '^[a-z0-9]+(?:_[a-z0-9]+)*$'
     OR p_slot_level IS NULL OR p_slot_level NOT BETWEEN 0 AND 9
     OR p_components_validated IS DISTINCT FROM true
     OR jsonb_typeof(p_attack_results) IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_attack_results)>20
     OR jsonb_typeof(p_effects) IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_effects)>100 THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_INPUT_INVALID';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||p_room_id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended(
    'gm_combat:spell-cast:'||p_room_id::text||':'||p_idempotency_key,0));
  SELECT * INTO v_existing FROM gm_combat.owner_command_receipts
   WHERE room_id=p_room_id AND idempotency_key=p_idempotency_key FOR UPDATE;
  IF FOUND THEN
    IF v_existing.request_digest<>p_request_digest OR v_existing.command_id<>p_command_id
       OR v_existing.operation_id<>p_operation_id THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
        'error_code','SPELL_CAST_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN jsonb_build_object(
      'contract_version','GM_OWNER_RESULT_V1','status','duplicate',
      'request_id',p_request_id,'original_request_id',v_existing.request_id,
      'command_id',v_existing.command_id,'operation_id',v_existing.operation_id,
      'request_digest',v_existing.request_digest,'result_id',v_existing.result_id,
      'resulting_revision',v_existing.resulting_revision,
      'committed_event_ids',to_jsonb(v_existing.committed_event_ids),
      'receipt',v_existing.receipt,
      'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
        'action','query_operation','retry_after_ms',0)
    );
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id FOR UPDATE;
  IF NOT FOUND OR v_encounter.created_by IS DISTINCT FROM p_gm_user_id
     OR v_encounter.world_id IS DISTINCT FROM p_world_id
     OR v_encounter.campaign_id IS DISTINCT FROM p_campaign_id
     OR v_encounter.status IS DISTINCT FROM 'active'
     OR v_encounter.revision IS DISTINCT FROM p_expected_revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_CAST_ENCOUNTER_REVISION_MISMATCH',
      'current_revision',v_encounter.revision);
  END IF;

  SELECT * INTO v_player FROM public.dnd_players
   WHERE id=p_caster_member_id AND room_id=p_room_id AND role='player' FOR UPDATE;
  IF NOT FOUND OR jsonb_typeof(v_player.character) IS DISTINCT FROM 'object' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_CASTER_NOT_IN_ROOM');
  END IF;
  v_character:=v_player.character;

  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_caster_member_id FOR UPDATE;
  IF NOT FOUND OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_binding.revision IS DISTINCT FROM p_expected_character_revision
     OR v_binding.approved_sheet->'abilityScores' IS DISTINCT FROM v_character->'abilityScores' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_CAST_CHARACTER_APPROVAL_OR_REVISION_MISMATCH');
  END IF;

  SELECT * INTO v_caster_state FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_caster_member_id::text FOR UPDATE;
  IF NOT FOUND OR v_caster_state.actor_type<>'player'
     OR v_caster_state.source_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_CAST_COMBATANT_REVISION_MISMATCH');
  END IF;

  -- D&D 5e 2014: Rage ends concentration and prohibits spellcasting until it ends.
  -- This check lives in the atomic owner path, not the UI or S-02 receipt adapter.
  IF coalesce((v_caster_state.resource_snapshot #>> '{barbarian_rage,active}')::boolean,false) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_WHILE_RAGING');
  END IF;

  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id FOR UPDATE;
  IF NOT FOUND OR v_turn.revision IS DISTINCT FROM p_expected_turn_revision
     OR v_turn.actor_id IS DISTINCT FROM p_caster_member_id::text
     OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM p_caster_member_id::text THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_CAST_TURN_OR_REVISION_MISMATCH',
      'current_turn_revision',v_turn.revision);
  END IF;

  SELECT * INTO v_spell FROM gm_combat.spell_catalog_v1
   WHERE spell_id=p_spell_id AND status='verified' AND ruleset='dnd5e-2014';
  IF NOT FOUND THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_NOT_VERIFIED_IN_2014_CATALOG');
  END IF;
  IF v_spell.casting_time_kind NOT IN ('action','bonus_action') THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_CASTING_TIME_UNSUPPORTED');
  END IF;
  IF coalesce(v_spell.material->>'consumed','false')='true' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_CONSUMED_MATERIAL_OWNER_REQUIRED');
  END IF;

  v_spellcasting:=coalesce(v_character->'spellcasting','{}'::jsonb);
  IF jsonb_typeof(v_spellcasting) IS DISTINCT FROM 'object' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_CHARACTER_SPELLCASTING_INVALID');
  END IF;
  v_class:=coalesce(v_character->>'class',v_binding.approved_sheet->>'class','');
  v_subclass:=coalesce(v_character->>'subclass',v_binding.approved_sheet->>'subclass','');
  IF coalesce(v_character->>'level','') !~ '^[0-9]{1,2}$' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_CHARACTER_LEVEL_INVALID');
  END IF;
  v_character_level:=(v_character->>'level')::integer;
  IF v_character_level NOT BETWEEN 1 AND 20 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_CHARACTER_LEVEL_INVALID');
  END IF;
  v_spell_level:=v_spell.spell_level;
  IF (v_spell_level=0 AND p_slot_level<>0)
     OR (v_spell_level>0 AND p_slot_level<v_spell_level) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_SLOT_LEVEL_INVALID');
  END IF;

  v_spell_access:=
    (v_spell_level=0 AND (coalesce(v_spellcasting->'cantrips','[]'::jsonb) ? p_spell_id
      OR coalesce(v_spellcasting->>'raceCantrip','')=p_spell_id))
    OR (v_spell_level>0 AND (
      coalesce(v_spellcasting->'known','[]'::jsonb) ? p_spell_id
      OR coalesce(v_spellcasting->'prepared','[]'::jsonb) ? p_spell_id
      OR coalesce(v_spellcasting->'bonusPrepared','[]'::jsonb) ? p_spell_id
      OR coalesce(v_spellcasting->'magicalSecrets','[]'::jsonb) ? p_spell_id
    ));
  IF NOT v_spell_access THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_NOT_KNOWN_OR_PREPARED');
  END IF;

  v_has_components:=coalesce((v_spell.components->>'verbal')::boolean,false)
    OR coalesce((v_spell.components->>'somatic')::boolean,false)
    OR coalesce((v_spell.material->>'required')::boolean,false);
  IF v_has_components AND p_components_validated IS DISTINCT FROM true THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_COMPONENTS_NOT_VALIDATED');
  END IF;

  IF v_spell_level>0 THEN
    v_created_slots:=coalesce(v_spellcasting->'createdSlots','{}'::jsonb);
    v_used_slots:=coalesce(v_spellcasting->'usedSlots','{}'::jsonb);
    IF jsonb_typeof(v_created_slots) IS DISTINCT FROM 'object'
       OR jsonb_typeof(v_used_slots) IS DISTINCT FROM 'object'
       OR coalesce(v_used_slots->>p_slot_level::text,'0') !~ '^[0-9]{1,3}$' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_SLOT_COUNTERS_INVALID');
    END IF;
    v_slot_used:=coalesce((v_used_slots->>p_slot_level::text)::integer,0);
    v_slot_total:=gm_combat.spell_slot_total_v1(v_class,v_subclass,v_character_level,p_slot_level,v_created_slots);
    IF v_slot_total<1 OR v_slot_used>=v_slot_total THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','NO_SPELL_SLOT_AVAILABLE','slot_level',p_slot_level);
    END IF;
  END IF;

  IF v_spell.casting_time_kind='action' THEN
    IF v_turn.action_used THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ACTION_ALREADY_USED');
    END IF;
    IF v_spell_level>0 AND v_turn.bonus_action_spell_cast THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','BONUS_ACTION_SPELL_RESTRICTION');
    END IF;
  ELSE
    IF v_turn.bonus_action_used THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_BONUS_ACTION_ALREADY_USED');
    END IF;
    IF v_turn.action_spell_cast OR v_turn.leveled_spell_cast THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','BONUS_ACTION_SPELL_RESTRICTION');
    END IF;
  END IF;

  IF jsonb_typeof(v_spell.effect_recipes) IS DISTINCT FROM 'array'
     OR jsonb_array_length(v_spell.effect_recipes)<1 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_EFFECT_RECIPE_MISSING');
  END IF;
  IF p_spell_id='burning_hands' THEN
    IF jsonb_array_length(v_spell.effect_recipes)<>2
       OR (SELECT count(*) FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
            WHERE recipe.value->>'kind'='damage'
              AND recipe.value->>'effect_id'='burning_hands_cone_dexterity_save_fire_damage')<>1
       OR (SELECT count(*) FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
            WHERE recipe.value->>'kind'='object_ignition'
              AND recipe.value->>'effect_id'='burning_hands_ignite_flammable_objects')<>1 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','BURNING_HANDS_EFFECT_BUNDLE_INVALID');
    END IF;
  ELSIF EXISTS (
    SELECT 1 FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
     WHERE recipe.value->>'kind'='object_ignition'
  ) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_OBJECT_IGNITION_UNSUPPORTED');
  END IF;

  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
  LOOP
    IF v_recipe->>'kind'='object_ignition' THEN
      IF p_spell_id<>'burning_hands'
         OR v_recipe->>'effect_id'<>'burning_hands_ignite_flammable_objects'
         OR v_recipe->'target'->>'entity_type'<>'object'
         OR v_recipe->'target'->>'role'<>'affected_object'
         OR v_recipe->'target'->'area'->>'kind'<>'self'
         OR v_recipe->'target'->'area'->>'shape'<>'cone'
         OR v_recipe->'target'->'area'->'area_size'->>'unit'<>'feet'
         OR v_recipe->'target'->'area'->'area_size'->>'length'<>'15'
         OR v_recipe->'details'->>'excludes_worn_objects'<>'true'
         OR v_recipe->'details'->>'excludes_carried_objects'<>'true'
         OR v_recipe->'details'->>'ignites_flammable_objects'<>'true'
         OR v_recipe->'trigger'->>'event_type'<>'spell_cast'
         OR v_recipe->'trigger'->>'actor_role'<>'caster'
         OR v_recipe->'trigger'->>'activation'<>'automatic' THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
          'error_code','SPELL_OBJECT_IGNITION_RECIPE_INVALID');
      END IF;
      CONTINUE;
    END IF;
    IF coalesce(v_recipe->>'kind','') NOT IN ('attack','damage')
       OR coalesce(v_recipe->'target'->>'entity_type','')<>'creature'
       OR coalesce(v_recipe->'target'->>'role','') NOT IN ('selected_target','original_target','all_eligible_creatures')
       OR ((v_recipe->'target'->'area' IS NOT NULL AND v_recipe->'target'->'area'<>'null'::jsonb)
          AND current_setting('gm_combat.save_receipt_validated',true) IS DISTINCT FROM 'batch')
       OR (v_recipe->'target'->>'role'='all_eligible_creatures'
          AND current_setting('gm_combat.save_receipt_validated',true) IS DISTINCT FROM 'batch')
       OR (v_recipe->'save' IS NOT NULL AND v_recipe->'save'<>'null'::jsonb AND current_setting('gm_combat.save_receipt_validated',true) IS DISTINCT FROM 'on')
       OR (v_recipe->'details' IS NOT NULL AND v_recipe->'details'<>'null'::jsonb
          AND v_recipe->'details'<>'{}'::jsonb)
       OR v_recipe->'trigger' IS NULL THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_EFFECT_HANDLER_UNSUPPORTED','effect_id',v_recipe->>'effect_id',
        'effect_kind',v_recipe->>'kind');
    END IF;
    IF v_recipe->>'kind'='attack'
       AND (v_recipe->'trigger'->>'event_type'<>'spell_cast'
         OR v_recipe->'target'->>'role'<>'selected_target'
         OR coalesce(v_recipe->'target'->'count'->>'minimum','0')<>'1'
         OR coalesce(v_recipe->'target'->'count'->>'maximum','0')<>'1'
         OR jsonb_typeof(v_recipe->'attack') IS DISTINCT FROM 'object'
         OR coalesce((v_recipe->'attack'->>'attacks_per_cast')::integer,1)<>1
         OR (v_recipe->'scaling' IS NOT NULL AND v_recipe->'scaling'<>'null'::jsonb
            AND jsonb_typeof(v_recipe->'scaling')<>'array')
         OR coalesce(jsonb_array_length(CASE WHEN jsonb_typeof(v_recipe->'scaling')='array'
             THEN v_recipe->'scaling' ELSE '[]'::jsonb END),0)>0) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_ATTACK_RECIPE_UNSUPPORTED','effect_id',v_recipe->>'effect_id');
    END IF;
    IF v_recipe->>'kind'='damage' AND v_recipe->'trigger'->>'event_type' NOT IN ('spell_cast','attack_resolved') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_DAMAGE_TRIGGER_UNSUPPORTED','effect_id',v_recipe->>'effect_id');
    END IF;
  END LOOP;

  v_spell_ability:=lower(coalesce(nullif(v_spellcasting->>'castingAbility',''),
    CASE v_class
      WHEN 'Bard' THEN 'cha' WHEN 'Cleric' THEN 'wis' WHEN 'Druid' THEN 'wis'
      WHEN 'Paladin' THEN 'cha' WHEN 'Ranger' THEN 'wis' WHEN 'Sorcerer' THEN 'cha'
      WHEN 'Warlock' THEN 'cha' WHEN 'Wizard' THEN 'int'
      WHEN 'Fighter' THEN CASE WHEN v_subclass='eldritch_knight' THEN 'int' ELSE NULL END
      WHEN 'Rogue' THEN CASE WHEN v_subclass='arcane_trickster' THEN 'int' ELSE NULL END
      ELSE NULL END));
  IF v_spell_ability IS NOT NULL AND v_spell_ability NOT IN ('str','dex','con','int','wis','cha') THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CASTING_ABILITY_INVALID');
  END IF;
  v_proficiency:=2+floor((v_character_level-1)::numeric/4)::integer;

  FOR v_attack_input IN SELECT value FROM jsonb_array_elements(p_attack_results)
  LOOP
    IF jsonb_typeof(v_attack_input) IS DISTINCT FROM 'object'
       OR (SELECT count(*) FROM jsonb_object_keys(v_attack_input))<>5
       OR NOT (v_attack_input ?& ARRAY['effect_id','attack_instance_id','target_actor_id','natural','total']) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_RESULT_INVALID');
    END IF;
    v_effect_id:=v_attack_input->>'effect_id';
    v_attack_instance_id:=v_attack_input->>'attack_instance_id';
    v_target_id:=v_attack_input->>'target_actor_id';
    IF v_effect_id IS NULL OR v_attack_instance_id IS NULL OR v_target_id IS NULL
       OR coalesce(v_attack_input->>'natural','') !~ '^[0-9]{1,2}$'
       OR coalesce(v_attack_input->>'total','') !~ '^[0-9]{1,5}$' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_RESULT_INVALID');
    END IF;
    v_natural:=(v_attack_input->>'natural')::integer;
    v_total:=(v_attack_input->>'total')::integer;
    IF v_natural NOT BETWEEN 1 AND 20 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_NATURAL_INVALID');
    END IF;
    SELECT value INTO v_source_recipe FROM jsonb_array_elements(v_spell.effect_recipes)
      WHERE value->>'effect_id'=v_effect_id AND value->>'kind'='attack';
    IF v_source_recipe IS NULL OR v_source_recipe->'trigger'->>'event_type'<>'spell_cast'
       OR v_source_recipe->'target'->>'role'<>'selected_target' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_SOURCE_EFFECT_INVALID');
    END IF;
    IF v_attack_instance_id IS DISTINCT FROM v_effect_id||':attack:1'
       OR EXISTS(SELECT 1 FROM jsonb_array_elements(v_normalized_attacks) a(value)
          WHERE a.value->>'effect_id'=v_effect_id
             OR a.value->>'attack_instance_id'=v_attack_instance_id) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_INSTANCE_ID_INVALID');
    END IF;
    v_attack_index:=substring(v_attack_instance_id from length(v_effect_id)+9)::integer;
    SELECT * INTO v_target_state FROM gm_combat.combatant_states
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_target_id FOR SHARE;
    IF NOT FOUND OR v_target_state.actor_type NOT IN ('player','npc') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_TARGET_NOT_IN_ENCOUNTER');
    END IF;
    v_target_ac:=v_target_state.armor_class;
    IF v_spell_ability IS NULL
       OR coalesce(v_binding.approved_sheet->'abilityScores'->>v_spell_ability,'') !~ '^[0-9]{1,2}$' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_ATTACK_ABILITY_UNAVAILABLE');
    END IF;
    v_ability_score:=(v_binding.approved_sheet->'abilityScores'->>v_spell_ability)::integer;
    IF v_ability_score NOT BETWEEN 3 AND 30 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_ABILITY_SCORE_INVALID');
    END IF;
    v_ability_modifier:=floor((v_ability_score-10)::numeric/2)::integer;
    IF v_total<>v_natural+v_ability_modifier+v_proficiency THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_TOTAL_MISMATCH');
    END IF;
    v_hit:=v_natural<>1 AND (v_natural=20 OR v_total>=v_target_ac);
    v_critical:=v_natural=20;
    v_normalized_attacks:=v_normalized_attacks||jsonb_build_array(jsonb_build_object(
      'effect_id',v_effect_id,'attack_instance_id',v_attack_instance_id,'target_actor_id',v_target_id,
      'natural',v_natural,'total',v_total,'target_ac',v_target_ac,
      'outcome',CASE WHEN v_hit THEN 'hit' ELSE 'miss' END,'critical',v_critical,
      'ability',v_spell_ability,'ability_modifier',v_ability_modifier,'proficiency_bonus',v_proficiency,
      'roll_authority','gm_attested'
    ));
  END LOOP;

  -- Every immediate attack recipe must have exactly one GM-attested first attack.
  -- This v1 cast owner rejects scaled/multi-beam recipes rather than accepting
  -- missing or extra attack results.
  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
    WHERE value->>'kind'='attack' AND value->'trigger'->>'event_type'='spell_cast'
  LOOP
    IF (SELECT count(*) FROM jsonb_array_elements(v_normalized_attacks) a(value)
         WHERE a.value->>'effect_id'=v_recipe->>'effect_id')<>1 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_RESULT_SET_INCOMPLETE','effect_id',v_recipe->>'effect_id');
    END IF;
  END LOOP;

  FOR v_effect_input IN SELECT value FROM jsonb_array_elements(p_effects)
  LOOP
    IF jsonb_typeof(v_effect_input) IS DISTINCT FROM 'object'
       OR (SELECT count(*) FROM jsonb_object_keys(v_effect_input)) NOT BETWEEN 4 AND 5
       OR NOT (v_effect_input ?& ARRAY['effect_id','target_actor_id','amount','damage_type'])
       OR coalesce(v_effect_input->>'amount','') !~ '^[0-9]{1,5}$'
       OR (v_effect_input->>'amount')::integer>99999
       OR coalesce(v_effect_input->>'damage_type','') !~ '^[a-z_]{1,24}$' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_EFFECT_DRAFT_INVALID');
    END IF;
    v_effect_id:=v_effect_input->>'effect_id';
    v_target_id:=v_effect_input->>'target_actor_id';
    v_amount:=(v_effect_input->>'amount')::integer;
    v_damage_type:=lower(v_effect_input->>'damage_type');
    SELECT value INTO v_recipe FROM jsonb_array_elements(v_spell.effect_recipes)
      WHERE value->>'effect_id'=v_effect_id;
    IF v_recipe IS NULL OR v_recipe->>'kind' NOT IN ('damage','attack')
       OR v_recipe->'damage' IS NULL OR v_recipe->'damage'='null'::jsonb
       OR lower(coalesce(v_recipe->'damage'->>'type',''))<>v_damage_type
       OR coalesce(v_recipe->'target'->>'entity_type','')<>'creature'
       OR (v_recipe->'save' IS NOT NULL AND v_recipe->'save'<>'null'::jsonb AND current_setting('gm_combat.save_receipt_validated',true) IS DISTINCT FROM 'on')
       OR (v_recipe->'target'->'area' IS NOT NULL AND v_recipe->'target'->'area'<>'null'::jsonb) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_DAMAGE_EFFECT_NOT_SUPPORTED','effect_id',v_effect_id);
    END IF;
    v_trigger:=v_recipe->'trigger';
    IF v_trigger->>'event_type'='attack_resolved' THEN
      IF v_recipe->>'kind'<>'damage'
         OR v_recipe->'target'->>'role'<>'original_target'
         OR v_trigger->>'actor_role'<>'attacker'
         OR v_trigger->>'activation'<>'automatic'
         OR v_trigger->'conditions'->>'attack_outcome'<>'hit'
         OR coalesce((v_trigger->>'consume_on_trigger')::boolean,false) IS DISTINCT FROM true
         OR NOT (v_effect_input ? 'attack_instance_id') THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
          'error_code','SPELL_ATTACK_FOLLOWUP_RECIPE_UNSUPPORTED','effect_id',v_effect_id);
      END IF;
      v_attack_instance_id:=v_effect_input->>'attack_instance_id';
      SELECT value INTO v_attack_match FROM jsonb_array_elements(v_normalized_attacks)
       WHERE value->>'attack_instance_id'=v_attack_instance_id
         AND value->>'target_actor_id'=v_target_id
         AND value->>'effect_id'=v_trigger->>'armed_by_effect_id'
         AND value->>'outcome'='hit';
      IF v_attack_match IS NULL THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
          'error_code','SPELL_DAMAGE_WITHOUT_VERIFIED_HIT','effect_id',v_effect_id);
      END IF;
    ELSIF v_trigger->>'event_type'='spell_cast' THEN
      IF current_setting('gm_combat.save_receipt_validated',true)='batch' THEN
        IF v_recipe->'save' IS NULL OR v_recipe->'save'='null'::jsonb
           OR NOT ((v_recipe->'target'->>'role'='all_eligible_creatures'
                    AND jsonb_typeof(v_recipe->'target'->'area')='object')
               OR (v_recipe->'target'->>'role'='selected_target'
                    AND v_recipe->'target'->'count'->>'unit'='creatures'
                    AND coalesce(v_recipe->'target'->'count'->>'maximum','') ~ '^[2-9][0-9]?$')) THEN
          RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
            'error_code','SPELL_AREA_SAVE_TARGET_RECIPE_UNSUPPORTED','effect_id',v_effect_id);
        END IF;
      ELSIF v_recipe->'target'->>'role'<>'selected_target'
         OR coalesce(v_recipe->'target'->'count'->>'minimum','0')<>'1'
         OR coalesce(v_recipe->'target'->'count'->>'maximum','0')<>'1' THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
          'error_code','SPELL_DIRECT_DAMAGE_TARGET_UNSUPPORTED','effect_id',v_effect_id);
      END IF;
      v_attack_instance_id:=NULL;
      IF v_recipe->>'kind'='attack' THEN
        SELECT value INTO v_attack_match FROM jsonb_array_elements(v_normalized_attacks)
         WHERE value->>'effect_id'=v_effect_id AND value->>'target_actor_id'=v_target_id
           AND value->>'outcome'='hit';
        IF v_attack_match IS NULL OR v_attack_match->>'attack_instance_id'
           IS DISTINCT FROM v_effect_input->>'attack_instance_id' THEN
          RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
            'error_code','SPELL_DAMAGE_WITHOUT_VERIFIED_HIT','effect_id',v_effect_id);
        END IF;
        v_attack_instance_id:=v_effect_input->>'attack_instance_id';
      END IF;
    ELSE
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_DAMAGE_TRIGGER_UNSUPPORTED','effect_id',v_effect_id);
    END IF;

    IF v_target_id IS NULL OR length(v_target_id) NOT BETWEEN 1 AND 100 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_DAMAGE_TARGET_INVALID');
    END IF;
    IF current_setting('gm_combat.save_receipt_validated',true)='batch' THEN
      IF (v_effect_id||':'||v_target_id)=ANY(v_seen_effect_targets) THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
          'error_code','SPELL_AREA_DUPLICATE_EFFECT_TARGET');
      END IF;
      v_seen_effect_targets:=array_append(v_seen_effect_targets,v_effect_id||':'||v_target_id);
    ELSE
      IF v_effect_id=ANY(v_seen_effect_ids) THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
          'error_code','SPELL_MULTITARGET_EFFECT_UNSUPPORTED');
      END IF;
      v_seen_effect_ids:=array_append(v_seen_effect_ids,v_effect_id);
    END IF;
    v_child_effects:=v_child_effects||jsonb_build_array(jsonb_build_object(
      'type','damage','target_actor_id',v_target_id,'source_actor_id',p_caster_member_id::text,
      'amount',v_amount,'damage_type',v_damage_type,'magical',true
    ));
    v_effect_results:=v_effect_results||jsonb_build_array(jsonb_build_object(
      'effect_id',v_effect_id,'target_actor_id',v_target_id,'amount',v_amount,
      'damage_type',v_damage_type,'attack_instance_id',v_attack_instance_id
    ));
  END LOOP;

  -- Every effect must have an implemented handler; a hit-triggered damage
  -- child cannot be silently omitted from the committed cast.
  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
  LOOP
    IF coalesce(v_recipe->>'kind','') NOT IN ('attack','damage') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_EFFECT_HANDLER_UNSUPPORTED','effect_id',v_recipe->>'effect_id',
        'effect_kind',v_recipe->>'kind');
    END IF;
    IF v_recipe->>'kind'='damage' AND v_recipe->'trigger'->>'event_type'='spell_cast'
       AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v_effect_results) x(value)
         WHERE x.value->>'effect_id'=v_recipe->>'effect_id') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_REQUIRED_DAMAGE_EFFECT_MISSING','effect_id',v_recipe->>'effect_id');
    END IF;
    IF v_recipe->>'kind'='damage' AND v_recipe->'trigger'->>'event_type'='attack_resolved'
       AND EXISTS(SELECT 1 FROM jsonb_array_elements(v_normalized_attacks) a(value)
         WHERE a.value->>'effect_id'=v_recipe->'trigger'->>'armed_by_effect_id'
           AND a.value->>'outcome'='hit')
       AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v_effect_results) x(value)
         WHERE x.value->>'effect_id'=v_recipe->>'effect_id') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_REQUIRED_DAMAGE_EFFECT_MISSING','effect_id',v_recipe->>'effect_id');
    END IF;
    IF v_recipe->>'kind'='attack' AND v_recipe->'damage' IS NOT NULL
       AND v_recipe->'damage'<>'null'::jsonb
       AND EXISTS(SELECT 1 FROM jsonb_array_elements(v_normalized_attacks) a(value)
         WHERE a.value->>'effect_id'=v_recipe->>'effect_id' AND a.value->>'outcome'='hit')
       AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v_effect_results) x(value)
         WHERE x.value->>'effect_id'=v_recipe->>'effect_id') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_REQUIRED_DAMAGE_EFFECT_MISSING','effect_id',v_recipe->>'effect_id');
    END IF;
  END LOOP;

  IF v_spell.casting_time_kind='action' THEN
    v_turn_action:=true; v_turn_bonus:=false;
  ELSE
    v_turn_action:=false; v_turn_bonus:=true;
  END IF;
  v_old_concentration:=nullif(v_spellcasting->>'concentration','');
  v_new_spellcasting:=v_spellcasting;
  IF v_spell_level>0 THEN
    v_used_slots:=jsonb_set(v_used_slots,ARRAY[p_slot_level::text],to_jsonb(v_slot_used+1),true);
    v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{usedSlots}',v_used_slots,true);
  END IF;
  IF v_spell.concentration THEN
    v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{concentration}',to_jsonb(p_spell_id),true);
    v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{concentrationStartedAt}',to_jsonb(v_now::text),true);
    v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{concentrationDurationMultiplier}','1'::jsonb,true);
  END IF;
  v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{updatedAt}',to_jsonb(v_now::text),true);
  -- The player row remains locked FOR UPDATE from the start of this operation.
  -- Preserve its complete verified JSON document, patching only spellcasting;
  -- the table guard is bypassed only by this transaction-local owner marker.
  v_character:=jsonb_set(v_character,'{spellcasting}',v_new_spellcasting,true);
  IF jsonb_typeof(v_character) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_CHARACTER_PATCH_INVALID: base_type=%, next_spellcasting_type=%, computed_type=%, spellcasting_type=%, used_slots_type=%',
      jsonb_typeof(v_player.character),jsonb_typeof(v_new_spellcasting),
      jsonb_typeof(jsonb_set(v_player.character,'{spellcasting}',v_new_spellcasting,true)),
      jsonb_typeof(v_spellcasting),jsonb_typeof(v_used_slots);
  END IF;
  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  UPDATE public.dnd_players
     SET character=v_character
   WHERE id=p_caster_member_id AND room_id=p_room_id;

  UPDATE gm_combat.turn_economy
     SET action_used=CASE WHEN v_turn_action THEN true ELSE action_used END,
         bonus_action_used=CASE WHEN v_turn_bonus THEN true ELSE bonus_action_used END,
         bonus_action_spell_cast=CASE WHEN v_turn_bonus THEN true ELSE bonus_action_spell_cast END,
         leveled_spell_cast=CASE WHEN v_spell_level>0 THEN true ELSE leveled_spell_cast END,
         action_spell_cast=CASE WHEN v_turn_action THEN true ELSE action_spell_cast END,
         revision=revision+1,updated_at=v_now
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id;

  IF jsonb_array_length(v_child_effects)>0 THEN
    v_child_idempotency:=left(p_idempotency_key,145)||':spell-effects';
    v_child_result:=public.gm_v5_apply_combat_effects_v1(
      p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,p_gm_user_id,
      v_child_command_id,p_operation_id,gen_random_uuid(),v_child_idempotency,
      p_request_digest,v_child_effects
    );
    IF v_child_result->>'status'<>'committed' THEN
      RAISE EXCEPTION 'V5_SPELL_CAST_CHILD_EFFECT_COMMIT_FAILED: %',v_child_result->>'error_code';
    END IF;
    SELECT coalesce(array_agg(value::uuid),'{}'::uuid[]) INTO v_child_event_ids
      FROM jsonb_array_elements_text(v_child_result->'committed_event_ids') e(value);
    v_post_effect_revision:=(v_child_result->>'resulting_revision')::bigint;
  ELSE
    v_post_effect_revision:=p_expected_revision;
  END IF;

  SELECT * INTO v_caster_state FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_caster_member_id::text FOR UPDATE;
  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(coalesce(resource_snapshot,'{}'::jsonb),
           '{spellcasting}',v_new_spellcasting,true),
         state_revision=state_revision+1,updated_at=v_now
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_caster_member_id::text;

  v_new_revision:=v_post_effect_revision+1;
  UPDATE gm_combat.encounters SET revision=v_new_revision,updated_at=v_now
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id;

  v_spell_event_id:=gen_random_uuid();
  v_event_payload:=jsonb_build_object(
    'operation_id',p_operation_id,'caster_member_id',p_caster_member_id,
    'spell_id',p_spell_id,'spell_name_tr',v_spell.name_tr,'spell_level',v_spell_level,
    'slot_level',p_slot_level,'slot_consumed',v_spell_level>0,
    'casting_time',v_spell.casting_time_kind,'concentration',v_spell.concentration,
    'replaced_concentration',v_old_concentration,
    'concentration_now',CASE WHEN v_spell.concentration THEN p_spell_id ELSE v_old_concentration END,
    'attack_results',v_normalized_attacks,'effects',v_effect_results,
    'component_validation','gm_attested','status','committed'
  );
  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES (
    v_spell_event_id,p_operation_id,p_command_id,p_encounter_id,p_world_id,p_campaign_id,p_room_id,
    v_new_revision,1,'combat.spell.cast',v_event_payload,'room'
  );
  INSERT INTO gm_combat.transactional_outbox(
    event_id,aggregate_id,world_id,campaign_id,room_id,aggregate_revision,topic,payload,status
  ) VALUES (
    v_spell_event_id,p_encounter_id,p_world_id,p_campaign_id,p_room_id,v_new_revision,
    'combat.spell.cast',
    jsonb_build_object('event_id',v_spell_event_id,'encounter_id',p_encounter_id,
      'aggregate_revision',v_new_revision,'event_type','combat.spell.cast','spell_cast',v_event_payload),
    'pending'
  );

  v_event_ids:=v_child_event_ids||ARRAY[v_spell_event_id];
  v_receipt:=jsonb_build_object(
    'status','committed','operation_id',p_operation_id,'spell_id',p_spell_id,
    'caster_member_id',p_caster_member_id,'spell_level',v_spell_level,'slot_level',p_slot_level,
    'slot_consumed',v_spell_level>0,'casting_time',v_spell.casting_time_kind,
    'replaced_concentration',v_old_concentration,
    'concentration',CASE WHEN v_spell.concentration THEN p_spell_id ELSE v_old_concentration END,
    'attack_results',v_normalized_attacks,'effects',v_effect_results,
    'child_effect_result',v_child_result,'resulting_revision',v_new_revision
  );
  INSERT INTO gm_combat.owner_command_receipts(
    command_id,operation_id,room_id,world_id,campaign_id,request_id,
    idempotency_key,request_digest,status,result_id,resulting_revision,
    committed_event_ids,receipt
  ) VALUES (
    p_command_id,p_operation_id,p_room_id,p_world_id,p_campaign_id,p_request_id,
    p_idempotency_key,p_request_digest,'committed',v_result_id,v_new_revision,
    v_event_ids,v_receipt
  );

  RETURN jsonb_build_object(
    'contract_version','GM_OWNER_RESULT_V1','status','committed',
    'request_id',p_request_id,'command_id',p_command_id,'operation_id',p_operation_id,
    'request_digest',p_request_digest,'result_id',v_result_id,'owner_engine','combat',
    'spell_id',p_spell_id,'slot_level',p_slot_level,'resulting_revision',v_new_revision,
    'committed_event_ids',to_jsonb(v_event_ids),'receipt',v_receipt,
    'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
      'action','query_operation','retry_after_ms',0),
    'completed_at',v_now
  );
END;
$fn$;

ALTER FUNCTION public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb) TO service_role;

NOTIFY pgrst,'reload schema';
COMMIT;
);
    v_slot_scale:=v_effect->'damage'->'per_slot_level';
    IF v_base_match IS NULL OR jsonb_typeof(v_slot_scale) IS DISTINCT FROM 'object'
       OR coalesce(v_slot_scale->>'type','')<>coalesce(v_effect->'damage'->>'type','') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_AREA_SAVE_SLOT_SCALING_INVALID');
    END IF;
    v_slot_match:=regexp_match(v_slot_scale->>'dice','^([1-9][0-9]?)d(4|6|8|10|12|20)$');
    IF v_slot_match IS NULL OR v_slot_match[2]<>v_base_match[2]
       OR p_slot_level<v_spell.spell_level THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_AREA_SAVE_SLOT_SCALING_INVALID');
    END IF;
    v_formula:=((v_base_match[1]::integer
      +(p_slot_level-v_spell.spell_level)*v_slot_match[1]::integer))::text||'d'||v_base_match[2];
  END IF;
  v_match:=regexp_match(v_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');
  IF v_match IS NULL THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_AREA_SAVE_DAMAGE_FORMULA_INVALID');
  END IF;

  SELECT * INTO v_damage FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_area_receipt_id AND room_id=p_room_id
     AND member_id=p_caster_member_id AND spell_id=p_spell_id
     AND effect_id=v_effect->>'effect_id' AND kind='damage' AND scope='effect'
     AND target_actor_id='effect:'||(v_effect->>'effect_id')
   FOR UPDATE;
  IF NOT FOUND OR v_damage.caster_member_id IS DISTINCT FROM p_caster_member_id
     OR v_damage.caster_sheet_revision IS DISTINCT FROM v_binding.revision
     OR v_damage.caster_state_revision IS DISTINCT FROM v_caster.state_revision
     OR v_damage.target_state_revision IS DISTINCT FROM v_caster.state_revision
     OR v_damage.sheet_revision IS DISTINCT FROM v_binding.revision
     OR v_damage.encounter_id IS DISTINCT FROM p_encounter_id
     OR v_damage.encounter_revision IS DISTINCT FROM p_expected_revision
     OR v_damage.critical IS DISTINCT FROM false
     OR v_damage.dice_expression IS DISTINCT FROM v_formula
     OR v_damage.total IS NULL THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_AREA_SHARED_DAMAGE_RECEIPT_INVALID');
  END IF;
  SELECT count(*),
         coalesce(sum(CASE WHEN d.value ~ '^[0-9]+$' THEN d.value::integer ELSE 0 END),0),
         coalesce(bool_and(CASE WHEN d.value ~ '^[0-9]+$'
           THEN d.value::integer BETWEEN 1 AND (v_match[2])::integer ELSE false END),false)
    INTO v_dice_count,v_dice_total,v_dice_valid
    FROM jsonb_array_elements_text(v_damage.dice) d(value);
  IF NOT v_dice_valid OR v_dice_count<>(v_match[1])::integer
     OR v_dice_total IS DISTINCT FROM v_damage.total THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_AREA_SHARED_DAMAGE_DICE_INVALID');
  END IF;

  SELECT count(*) INTO v_save_count FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_area_receipt_id AND room_id=p_room_id
     AND member_id=p_caster_member_id AND spell_id=p_spell_id
     AND effect_id=v_effect->>'effect_id' AND kind='saving_throw' AND scope='target';
  SELECT count(*) INTO v_damage_count FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_area_receipt_id AND room_id=p_room_id
     AND member_id=p_caster_member_id AND spell_id=p_spell_id
     AND effect_id=v_effect->>'effect_id' AND kind='damage' AND scope='effect';
  IF v_save_count<>cardinality(p_target_actor_ids) OR v_damage_count<>1 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_AREA_SAVE_RECEIPT_SET_INCOMPLETE');
  END IF;

  v_ability:=gm_combat.normalize_ability_2014(v_effect->'save'->>'ability');
  IF v_ability IS NULL OR v_parent.result->>'save_ability' IS DISTINCT FROM v_ability THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_AREA_SAVE_ABILITY_MISMATCH');
  END IF;

  FOR v_target_id IN SELECT value FROM unnest(p_target_actor_ids) x(value)
  LOOP
    SELECT * INTO v_save FROM gm_s02.spell_roll_receipts
     WHERE parent_receipt_id=p_s02_area_receipt_id AND room_id=p_room_id
       AND member_id=p_caster_member_id AND spell_id=p_spell_id
       AND effect_id=v_effect->>'effect_id' AND kind='saving_throw'
       AND scope='target' AND target_actor_id=v_target_id
     FOR UPDATE;
    IF NOT FOUND OR v_save.ability IS DISTINCT FROM v_ability
       OR v_save.save_dc IS DISTINCT FROM (v_parent.result->>'save_dc')::integer
       OR v_save.caster_member_id IS DISTINCT FROM p_caster_member_id
       OR v_save.caster_sheet_revision IS DISTINCT FROM v_binding.revision
       OR v_save.caster_state_revision IS DISTINCT FROM v_caster.state_revision
       OR v_save.encounter_id IS DISTINCT FROM p_encounter_id
       OR v_save.encounter_revision IS DISTINCT FROM p_expected_revision
       OR v_save.success IS NULL OR v_save.natural_roll NOT BETWEEN 1 AND 20 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_AREA_TARGET_SAVE_RECEIPT_INVALID','target_id',v_target_id);
    END IF;

    SELECT * INTO v_target FROM gm_combat.combatant_states
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_target_id
     FOR UPDATE;
    IF NOT FOUND OR v_target.actor_type NOT IN ('player','npc')
       OR v_target.state_revision IS DISTINCT FROM v_save.target_state_revision
       OR v_target.source_revision IS DISTINCT FROM v_save.sheet_revision THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
        'error_code','SPELL_AREA_TARGET_REVISION_CHANGED','target_id',v_target_id);
    END IF;
    IF v_target.actor_type='player' THEN
      SELECT * INTO v_target_player FROM public.dnd_players
       WHERE id=v_target_id::uuid AND room_id=p_room_id AND role='player' FOR SHARE;
      SELECT * INTO v_target_binding FROM gm_s02.bindings
       WHERE room_id=p_room_id AND member_id=v_target_id::uuid FOR SHARE;
      IF v_target_player.id IS NULL OR v_target_binding.member_id IS NULL
         OR v_target_binding.revision IS DISTINCT FROM v_save.sheet_revision
         OR v_target_binding.approved_revision IS DISTINCT FROM v_target_binding.revision
         OR gm_s02.character_roll_signature(v_target_player.character)
              IS DISTINCT FROM gm_s02.character_roll_signature(v_target_binding.approved_sheet) THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
          'error_code','SPELL_AREA_TARGET_PLAYER_APPROVAL_CHANGED','target_id',v_target_id);
      END IF;
    ELSE
      SELECT * INTO v_npc FROM gm_combat.npc_combat_profiles
       WHERE room_id=p_room_id AND actor_id=v_target_id
         AND revision=v_target.source_revision AND approved_at IS NOT NULL FOR SHARE;
      IF NOT FOUND OR v_target.sheet_snapshot IS DISTINCT FROM v_npc.profile THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
          'error_code','SPELL_AREA_TARGET_NPC_PROFILE_CHANGED','target_id',v_target_id);
      END IF;
    END IF;

    SELECT value INTO v_target_result FROM jsonb_array_elements(v_parent.result->'target_results')
     WHERE value->>'target_id'=v_target_id;
    IF v_target_result IS NULL
       OR v_target_result->>'receipt_id' IS DISTINCT FROM v_save.receipt_id::text
       OR v_target_result->>'ability' IS DISTINCT FROM v_save.ability
       OR (v_target_result->>'save_dc')::integer IS DISTINCT FROM v_save.save_dc
       OR (v_target_result->>'target_state_revision')::bigint IS DISTINCT FROM v_save.target_state_revision
       OR (v_target_result->>'sheet_revision')::bigint IS DISTINCT FROM v_save.sheet_revision
       OR (v_target_result->>'natural')::integer IS DISTINCT FROM v_save.natural_roll
       OR (v_target_result->>'total')::integer IS DISTINCT FROM v_save.total
       OR (v_target_result->>'success')::boolean IS DISTINCT FROM v_save.success
       OR (coalesce((v_target_result->>'auto_failure')::boolean,false)
           AND v_save.success IS DISTINCT FROM false)
       OR (NOT coalesce((v_target_result->>'auto_failure')::boolean,false)
           AND v_save.success IS DISTINCT FROM (v_save.total>=v_save.save_dc)) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_AREA_TARGET_SAVE_RESULT_BINDING_INVALID','target_id',v_target_id);
    END IF;

    v_outcome:=CASE WHEN v_save.success
      THEN v_effect->'save'->>'damage_on_success'
      ELSE v_effect->'save'->>'damage_on_failure' END;
    v_expected_amount:=CASE v_outcome WHEN 'none' THEN 0
      WHEN 'half' THEN floor(v_damage.total/2.0)::integer
      WHEN 'full' THEN v_damage.total ELSE -1 END;
    SELECT value INTO v_effect_input FROM jsonb_array_elements(p_effects)
     WHERE value->>'target_actor_id'=v_target_id;
    IF v_effect_input IS NULL
       OR (SELECT count(*) FROM jsonb_array_elements(p_effects)
            WHERE value->>'target_actor_id'=v_target_id)<>1
       OR (SELECT count(*) FROM jsonb_object_keys(v_effect_input))<>4
       OR v_effect_input->>'effect_id' IS DISTINCT FROM v_effect->>'effect_id'
       OR v_effect_input->>'damage_type' IS DISTINCT FROM v_effect->'damage'->>'type'
       OR coalesce(v_effect_input->>'amount','') !~ '^[0-9]{1,5}$'
       OR (v_effect_input->>'amount')::integer IS DISTINCT FROM v_expected_amount THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_AREA_TARGET_EFFECT_DRAFT_MISMATCH','target_id',v_target_id);
    END IF;

    v_name:=coalesce(v_target.display_name,v_target_id);
    v_names:=array_append(v_names,
      v_name||': '||(CASE WHEN v_save.success THEN 'başarılı' ELSE 'başarısız' END)||
      ' ('||v_save.total::text||', DC '||v_save.save_dc::text||')');
  END LOOP;

  PERFORM set_config('gm_combat.save_receipt_validated','batch',true);
  v_result:=public.gm_v5_cast_spell_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
    p_expected_character_revision,p_expected_turn_revision,p_gm_user_id,
    p_caster_member_id,p_command_id,p_operation_id,p_request_id,p_idempotency_key,
    p_request_digest,p_spell_id,p_slot_level,p_components_validated,'[]'::jsonb,p_effects
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN RETURN v_result; END IF;

  IF p_spell_id='burning_hands' AND cardinality(v_object_ids)>0 THEN
    SELECT jsonb_set(
      v_scene.scene_json,
      '{entities}',
      coalesce(jsonb_agg(
        CASE WHEN entity.value->>'id'=ANY(v_object_ids) THEN
          jsonb_set(
            entity.value,
            '{state}',
            jsonb_set(
              jsonb_set(coalesce(entity.value->'state','{}'::jsonb),
                '{burning}','true'::jsonb,true),
              '{ignitedBy}',to_jsonb('burning_hands'::text),true
            ),
            true
          )
        ELSE entity.value END
        ORDER BY entity.ordinality
      ),'[]'::jsonb),
      true
    )
    INTO v_scene_json_new
    FROM jsonb_array_elements(v_scene.scene_json->'entities')
      WITH ORDINALITY AS entity(value,ordinality);

    SELECT count(*) INTO v_ignited_object_count
      FROM jsonb_array_elements(v_scene_json_new->'entities') entity(value)
     WHERE entity.value->>'id'=ANY(v_object_ids)
       AND entity.value->'state'->>'burning'='true'
       AND entity.value->'state'->>'ignitedBy'='burning_hands';
    IF v_ignited_object_count<>cardinality(v_object_ids) THEN
      RAISE EXCEPTION 'SPELL_AREA_OBJECT_IGNITION_SCENE_WRITE_SET_INCOMPLETE';
    END IF;

    v_next_scene_revision:=v_scene.revision+1;
    v_scene_digest:=encode(sha256(convert_to(v_scene_json_new::text,'UTF8')),'hex');
    UPDATE gm_scene.room_scenes
       SET revision=v_next_scene_revision,scene_json=v_scene_json_new,
           scene_digest=v_scene_digest,updated_by=p_caster_member_id,updated_at=v_now
     WHERE room_id=p_room_id AND revision=v_scene.revision;
    IF NOT FOUND THEN RAISE EXCEPTION 'SPELL_AREA_OBJECT_IGNITION_SCENE_REVISION_RACE'; END IF;

    INSERT INTO gm_scene.scene_revision_events(
      room_id,revision,request_id,member_id,scene_digest,event_kind
    ) VALUES (
      p_room_id,v_next_scene_revision,p_request_id,p_caster_member_id,
      v_scene_digest,'scene.spell_ignition'
    );
  ELSE
    v_next_scene_revision:=v_scene.revision;
  END IF;

  v_result:=v_result||jsonb_build_object(
    'ignited_object_entity_ids',to_jsonb(v_object_ids),
    'ignited_object_count',cardinality(v_object_ids),
    'scene_revision',v_next_scene_revision
  );

  UPDATE gm_s02.spell_roll_receipts SET operation_id=p_operation_id,
    request_digest=p_request_digest,applied_at=v_now
   WHERE parent_receipt_id=p_s02_area_receipt_id
     AND operation_id IS NULL AND request_digest IS NULL AND applied_at IS NULL;
  GET DIAGNOSTICS v_row_count = ROW_COUNT;
  IF v_row_count<>cardinality(p_target_actor_ids)+1 THEN
    RAISE EXCEPTION 'S02_SPELL_AREA_RECEIPT_CONSUMPTION_ATOMICITY_FAILED';
  END IF;

  UPDATE gm_s02.receipts SET spell_cast_applied_at=v_now,
    spell_cast_operation_id=p_operation_id,spell_cast_request_digest=p_request_digest,
    spell_cast_apply_result=v_result
   WHERE id=p_s02_area_receipt_id AND spell_cast_applied_at IS NULL
     AND spell_cast_operation_id IS NULL AND spell_cast_request_digest IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_SPELL_AREA_PARENT_CONSUMPTION_RACE'; END IF;

  v_message:='Alan büyüsü kurtulma atışları · '||coalesce(nullif(array_to_string(v_names,' | '),''),'Kurtarma hedefi yok')
    ||' · Ortak hasar: '||v_damage.dice_expression||' = '||v_damage.total
    ||' '||coalesce(v_effect->'damage'->>'type','hasar')||'.';
  IF p_spell_id='burning_hands' THEN
    v_message:=v_message||' · Tutuşan nesne: '||cardinality(v_object_ids)||'.';
  END IF;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(p_room_id,(SELECT turn_no FROM public.dnd_rooms WHERE id=p_room_id),
    p_caster_member_id,'roll',v_message,'party');

  RETURN v_result||jsonb_build_object('save_receipt_id',p_s02_area_receipt_id,
    'damage_receipt_id',v_damage.receipt_id,'target_actor_ids',to_jsonb(p_target_actor_ids),
    'target_save_results',v_parent.result->'target_results','shared_damage',v_damage.total,
    'replayed',false);
END;
$fn$;


ALTER FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb) TO service_role;

CREATE OR REPLACE FUNCTION public.gm_v5_cast_spell_v1(
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_gm_user_id uuid,p_caster_member_id uuid,p_command_id uuid,p_operation_id uuid,p_request_id uuid,
  p_idempotency_key text,p_request_digest text,p_spell_id text,p_slot_level integer,
  p_components_validated boolean,p_attack_results jsonb,p_effects jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_existing gm_combat.owner_command_receipts%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_player public.dnd_players%ROWTYPE;
  v_binding record;
  v_caster_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_spell gm_combat.spell_catalog_v1%ROWTYPE;
  v_spellcasting jsonb;
  v_used_slots jsonb;
  v_created_slots jsonb;
  v_new_spellcasting jsonb;
  v_character jsonb;
  v_class text;
  v_subclass text;
  v_character_level integer;
  v_spell_level integer;
  v_spell_access boolean:=false;
  v_has_components boolean:=false;
  v_old_concentration text;
  v_new_revision bigint;
  v_post_effect_revision bigint;
  v_child_result jsonb;
  v_child_effects jsonb:='[]'::jsonb;
  v_normalized_attacks jsonb:='[]'::jsonb;
  v_attack_input jsonb;
  v_effect_input jsonb;
  v_recipe jsonb;
  v_source_recipe jsonb;
  v_trigger jsonb;
  v_attack_match jsonb;
  v_effect_id text;
  v_target_id text;
  v_attack_instance_id text;
  v_attack_index integer;
  v_natural integer;
  v_total integer;
  v_target_ac integer;
  v_spell_ability text;
  v_ability_score integer;
  v_ability_modifier integer;
  v_proficiency integer;
  v_hit boolean;
  v_critical boolean;
  v_amount integer;
  v_damage_type text;
  v_slot_total integer;
  v_slot_used integer;
  v_turn_action boolean;
  v_turn_bonus boolean;
  v_spell_event_id uuid:=gen_random_uuid();
  v_result_id uuid:=gen_random_uuid();
  v_child_command_id uuid:=gen_random_uuid();
  v_child_idempotency text;
  v_event_ids uuid[]:=ARRAY[]::uuid[];
  v_child_event_ids uuid[]:=ARRAY[]::uuid[];
  v_event_payload jsonb;
  v_receipt jsonb;
  v_effect_results jsonb:='[]'::jsonb;
  v_now timestamptz:=clock_timestamp();
  v_seen_effect_ids text[]:=ARRAY[]::text[];
  v_seen_effect_targets text[]:=ARRAY[]::text[];
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL OR p_encounter_id IS NULL
     OR p_expected_revision IS NULL OR p_expected_revision<1
     OR p_expected_character_revision IS NULL OR p_expected_character_revision<1
     OR p_expected_turn_revision IS NULL OR p_expected_turn_revision<1
     OR p_gm_user_id IS NULL OR p_caster_member_id IS NULL
     OR p_command_id IS NULL OR p_operation_id IS NULL OR p_request_id IS NULL
     OR p_idempotency_key IS NULL OR length(p_idempotency_key) NOT BETWEEN 8 AND 180
     OR p_request_digest IS NULL OR p_request_digest !~ '^sha256:[0-9a-f]{64}$'
     OR p_spell_id IS NULL OR p_spell_id !~ '^[a-z0-9]+(?:_[a-z0-9]+)*$'
     OR p_slot_level IS NULL OR p_slot_level NOT BETWEEN 0 AND 9
     OR p_components_validated IS DISTINCT FROM true
     OR jsonb_typeof(p_attack_results) IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_attack_results)>20
     OR jsonb_typeof(p_effects) IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_effects)>100 THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_INPUT_INVALID';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||p_room_id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended(
    'gm_combat:spell-cast:'||p_room_id::text||':'||p_idempotency_key,0));
  SELECT * INTO v_existing FROM gm_combat.owner_command_receipts
   WHERE room_id=p_room_id AND idempotency_key=p_idempotency_key FOR UPDATE;
  IF FOUND THEN
    IF v_existing.request_digest<>p_request_digest OR v_existing.command_id<>p_command_id
       OR v_existing.operation_id<>p_operation_id THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
        'error_code','SPELL_CAST_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN jsonb_build_object(
      'contract_version','GM_OWNER_RESULT_V1','status','duplicate',
      'request_id',p_request_id,'original_request_id',v_existing.request_id,
      'command_id',v_existing.command_id,'operation_id',v_existing.operation_id,
      'request_digest',v_existing.request_digest,'result_id',v_existing.result_id,
      'resulting_revision',v_existing.resulting_revision,
      'committed_event_ids',to_jsonb(v_existing.committed_event_ids),
      'receipt',v_existing.receipt,
      'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
        'action','query_operation','retry_after_ms',0)
    );
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id FOR UPDATE;
  IF NOT FOUND OR v_encounter.created_by IS DISTINCT FROM p_gm_user_id
     OR v_encounter.world_id IS DISTINCT FROM p_world_id
     OR v_encounter.campaign_id IS DISTINCT FROM p_campaign_id
     OR v_encounter.status IS DISTINCT FROM 'active'
     OR v_encounter.revision IS DISTINCT FROM p_expected_revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_CAST_ENCOUNTER_REVISION_MISMATCH',
      'current_revision',v_encounter.revision);
  END IF;

  SELECT * INTO v_player FROM public.dnd_players
   WHERE id=p_caster_member_id AND room_id=p_room_id AND role='player' FOR UPDATE;
  IF NOT FOUND OR jsonb_typeof(v_player.character) IS DISTINCT FROM 'object' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_CASTER_NOT_IN_ROOM');
  END IF;
  v_character:=v_player.character;

  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_caster_member_id FOR UPDATE;
  IF NOT FOUND OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_binding.revision IS DISTINCT FROM p_expected_character_revision
     OR v_binding.approved_sheet->'abilityScores' IS DISTINCT FROM v_character->'abilityScores' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_CAST_CHARACTER_APPROVAL_OR_REVISION_MISMATCH');
  END IF;

  SELECT * INTO v_caster_state FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_caster_member_id::text FOR UPDATE;
  IF NOT FOUND OR v_caster_state.actor_type<>'player'
     OR v_caster_state.source_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_CAST_COMBATANT_REVISION_MISMATCH');
  END IF;

  -- D&D 5e 2014: Rage ends concentration and prohibits spellcasting until it ends.
  -- This check lives in the atomic owner path, not the UI or S-02 receipt adapter.
  IF coalesce((v_caster_state.resource_snapshot #>> '{barbarian_rage,active}')::boolean,false) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_WHILE_RAGING');
  END IF;

  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id FOR UPDATE;
  IF NOT FOUND OR v_turn.revision IS DISTINCT FROM p_expected_turn_revision
     OR v_turn.actor_id IS DISTINCT FROM p_caster_member_id::text
     OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM p_caster_member_id::text THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_CAST_TURN_OR_REVISION_MISMATCH',
      'current_turn_revision',v_turn.revision);
  END IF;

  SELECT * INTO v_spell FROM gm_combat.spell_catalog_v1
   WHERE spell_id=p_spell_id AND status='verified' AND ruleset='dnd5e-2014';
  IF NOT FOUND THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_NOT_VERIFIED_IN_2014_CATALOG');
  END IF;
  IF v_spell.casting_time_kind NOT IN ('action','bonus_action') THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_CASTING_TIME_UNSUPPORTED');
  END IF;
  IF coalesce(v_spell.material->>'consumed','false')='true' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_CONSUMED_MATERIAL_OWNER_REQUIRED');
  END IF;

  v_spellcasting:=coalesce(v_character->'spellcasting','{}'::jsonb);
  IF jsonb_typeof(v_spellcasting) IS DISTINCT FROM 'object' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_CHARACTER_SPELLCASTING_INVALID');
  END IF;
  v_class:=coalesce(v_character->>'class',v_binding.approved_sheet->>'class','');
  v_subclass:=coalesce(v_character->>'subclass',v_binding.approved_sheet->>'subclass','');
  IF coalesce(v_character->>'level','') !~ '^[0-9]{1,2}$' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_CHARACTER_LEVEL_INVALID');
  END IF;
  v_character_level:=(v_character->>'level')::integer;
  IF v_character_level NOT BETWEEN 1 AND 20 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CAST_CHARACTER_LEVEL_INVALID');
  END IF;
  v_spell_level:=v_spell.spell_level;
  IF (v_spell_level=0 AND p_slot_level<>0)
     OR (v_spell_level>0 AND p_slot_level<v_spell_level) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_SLOT_LEVEL_INVALID');
  END IF;

  v_spell_access:=
    (v_spell_level=0 AND (coalesce(v_spellcasting->'cantrips','[]'::jsonb) ? p_spell_id
      OR coalesce(v_spellcasting->>'raceCantrip','')=p_spell_id))
    OR (v_spell_level>0 AND (
      coalesce(v_spellcasting->'known','[]'::jsonb) ? p_spell_id
      OR coalesce(v_spellcasting->'prepared','[]'::jsonb) ? p_spell_id
      OR coalesce(v_spellcasting->'bonusPrepared','[]'::jsonb) ? p_spell_id
      OR coalesce(v_spellcasting->'magicalSecrets','[]'::jsonb) ? p_spell_id
    ));
  IF NOT v_spell_access THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_NOT_KNOWN_OR_PREPARED');
  END IF;

  v_has_components:=coalesce((v_spell.components->>'verbal')::boolean,false)
    OR coalesce((v_spell.components->>'somatic')::boolean,false)
    OR coalesce((v_spell.material->>'required')::boolean,false);
  IF v_has_components AND p_components_validated IS DISTINCT FROM true THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_COMPONENTS_NOT_VALIDATED');
  END IF;

  IF v_spell_level>0 THEN
    v_created_slots:=coalesce(v_spellcasting->'createdSlots','{}'::jsonb);
    v_used_slots:=coalesce(v_spellcasting->'usedSlots','{}'::jsonb);
    IF jsonb_typeof(v_created_slots) IS DISTINCT FROM 'object'
       OR jsonb_typeof(v_used_slots) IS DISTINCT FROM 'object'
       OR coalesce(v_used_slots->>p_slot_level::text,'0') !~ '^[0-9]{1,3}$' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_SLOT_COUNTERS_INVALID');
    END IF;
    v_slot_used:=coalesce((v_used_slots->>p_slot_level::text)::integer,0);
    v_slot_total:=gm_combat.spell_slot_total_v1(v_class,v_subclass,v_character_level,p_slot_level,v_created_slots);
    IF v_slot_total<1 OR v_slot_used>=v_slot_total THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','NO_SPELL_SLOT_AVAILABLE','slot_level',p_slot_level);
    END IF;
  END IF;

  IF v_spell.casting_time_kind='action' THEN
    IF v_turn.action_used THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ACTION_ALREADY_USED');
    END IF;
    IF v_spell_level>0 AND v_turn.bonus_action_spell_cast THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','BONUS_ACTION_SPELL_RESTRICTION');
    END IF;
  ELSE
    IF v_turn.bonus_action_used THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_BONUS_ACTION_ALREADY_USED');
    END IF;
    IF v_turn.action_spell_cast OR v_turn.leveled_spell_cast THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','BONUS_ACTION_SPELL_RESTRICTION');
    END IF;
  END IF;

  IF jsonb_typeof(v_spell.effect_recipes) IS DISTINCT FROM 'array'
     OR jsonb_array_length(v_spell.effect_recipes)<1 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_EFFECT_RECIPE_MISSING');
  END IF;
  IF p_spell_id='burning_hands' THEN
    IF jsonb_array_length(v_spell.effect_recipes)<>2
       OR (SELECT count(*) FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
            WHERE recipe.value->>'kind'='damage'
              AND recipe.value->>'effect_id'='burning_hands_cone_dexterity_save_fire_damage')<>1
       OR (SELECT count(*) FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
            WHERE recipe.value->>'kind'='object_ignition'
              AND recipe.value->>'effect_id'='burning_hands_ignite_flammable_objects')<>1 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','BURNING_HANDS_EFFECT_BUNDLE_INVALID');
    END IF;
  ELSIF EXISTS (
    SELECT 1 FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
     WHERE recipe.value->>'kind'='object_ignition'
  ) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_OBJECT_IGNITION_UNSUPPORTED');
  END IF;

  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
  LOOP
    IF v_recipe->>'kind'='object_ignition' THEN
      IF p_spell_id<>'burning_hands'
         OR v_recipe->>'effect_id'<>'burning_hands_ignite_flammable_objects'
         OR v_recipe->'target'->>'entity_type'<>'object'
         OR v_recipe->'target'->>'role'<>'affected_object'
         OR v_recipe->'target'->'area'->>'kind'<>'self'
         OR v_recipe->'target'->'area'->>'shape'<>'cone'
         OR v_recipe->'target'->'area'->'area_size'->>'unit'<>'feet'
         OR v_recipe->'target'->'area'->'area_size'->>'length'<>'15'
         OR v_recipe->'details'->>'excludes_worn_objects'<>'true'
         OR v_recipe->'details'->>'excludes_carried_objects'<>'true'
         OR v_recipe->'details'->>'ignites_flammable_objects'<>'true'
         OR v_recipe->'trigger'->>'event_type'<>'spell_cast'
         OR v_recipe->'trigger'->>'actor_role'<>'caster'
         OR v_recipe->'trigger'->>'activation'<>'automatic' THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
          'error_code','SPELL_OBJECT_IGNITION_RECIPE_INVALID');
      END IF;
      CONTINUE;
    END IF;
    IF coalesce(v_recipe->>'kind','') NOT IN ('attack','damage')
       OR coalesce(v_recipe->'target'->>'entity_type','')<>'creature'
       OR coalesce(v_recipe->'target'->>'role','') NOT IN ('selected_target','original_target','all_eligible_creatures')
       OR ((v_recipe->'target'->'area' IS NOT NULL AND v_recipe->'target'->'area'<>'null'::jsonb)
          AND current_setting('gm_combat.save_receipt_validated',true) IS DISTINCT FROM 'batch')
       OR (v_recipe->'target'->>'role'='all_eligible_creatures'
          AND current_setting('gm_combat.save_receipt_validated',true) IS DISTINCT FROM 'batch')
       OR (v_recipe->'save' IS NOT NULL AND v_recipe->'save'<>'null'::jsonb AND current_setting('gm_combat.save_receipt_validated',true) IS DISTINCT FROM 'on')
       OR (v_recipe->'details' IS NOT NULL AND v_recipe->'details'<>'null'::jsonb
          AND v_recipe->'details'<>'{}'::jsonb)
       OR v_recipe->'trigger' IS NULL THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_EFFECT_HANDLER_UNSUPPORTED','effect_id',v_recipe->>'effect_id',
        'effect_kind',v_recipe->>'kind');
    END IF;
    IF v_recipe->>'kind'='attack'
       AND (v_recipe->'trigger'->>'event_type'<>'spell_cast'
         OR v_recipe->'target'->>'role'<>'selected_target'
         OR coalesce(v_recipe->'target'->'count'->>'minimum','0')<>'1'
         OR coalesce(v_recipe->'target'->'count'->>'maximum','0')<>'1'
         OR jsonb_typeof(v_recipe->'attack') IS DISTINCT FROM 'object'
         OR coalesce((v_recipe->'attack'->>'attacks_per_cast')::integer,1)<>1
         OR (v_recipe->'scaling' IS NOT NULL AND v_recipe->'scaling'<>'null'::jsonb
            AND jsonb_typeof(v_recipe->'scaling')<>'array')
         OR coalesce(jsonb_array_length(CASE WHEN jsonb_typeof(v_recipe->'scaling')='array'
             THEN v_recipe->'scaling' ELSE '[]'::jsonb END),0)>0) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_ATTACK_RECIPE_UNSUPPORTED','effect_id',v_recipe->>'effect_id');
    END IF;
    IF v_recipe->>'kind'='damage' AND v_recipe->'trigger'->>'event_type' NOT IN ('spell_cast','attack_resolved') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_DAMAGE_TRIGGER_UNSUPPORTED','effect_id',v_recipe->>'effect_id');
    END IF;
  END LOOP;

  v_spell_ability:=lower(coalesce(nullif(v_spellcasting->>'castingAbility',''),
    CASE v_class
      WHEN 'Bard' THEN 'cha' WHEN 'Cleric' THEN 'wis' WHEN 'Druid' THEN 'wis'
      WHEN 'Paladin' THEN 'cha' WHEN 'Ranger' THEN 'wis' WHEN 'Sorcerer' THEN 'cha'
      WHEN 'Warlock' THEN 'cha' WHEN 'Wizard' THEN 'int'
      WHEN 'Fighter' THEN CASE WHEN v_subclass='eldritch_knight' THEN 'int' ELSE NULL END
      WHEN 'Rogue' THEN CASE WHEN v_subclass='arcane_trickster' THEN 'int' ELSE NULL END
      ELSE NULL END));
  IF v_spell_ability IS NOT NULL AND v_spell_ability NOT IN ('str','dex','con','int','wis','cha') THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_CASTING_ABILITY_INVALID');
  END IF;
  v_proficiency:=2+floor((v_character_level-1)::numeric/4)::integer;

  FOR v_attack_input IN SELECT value FROM jsonb_array_elements(p_attack_results)
  LOOP
    IF jsonb_typeof(v_attack_input) IS DISTINCT FROM 'object'
       OR (SELECT count(*) FROM jsonb_object_keys(v_attack_input))<>5
       OR NOT (v_attack_input ?& ARRAY['effect_id','attack_instance_id','target_actor_id','natural','total']) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_RESULT_INVALID');
    END IF;
    v_effect_id:=v_attack_input->>'effect_id';
    v_attack_instance_id:=v_attack_input->>'attack_instance_id';
    v_target_id:=v_attack_input->>'target_actor_id';
    IF v_effect_id IS NULL OR v_attack_instance_id IS NULL OR v_target_id IS NULL
       OR coalesce(v_attack_input->>'natural','') !~ '^[0-9]{1,2}$'
       OR coalesce(v_attack_input->>'total','') !~ '^[0-9]{1,5}$' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_RESULT_INVALID');
    END IF;
    v_natural:=(v_attack_input->>'natural')::integer;
    v_total:=(v_attack_input->>'total')::integer;
    IF v_natural NOT BETWEEN 1 AND 20 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_NATURAL_INVALID');
    END IF;
    SELECT value INTO v_source_recipe FROM jsonb_array_elements(v_spell.effect_recipes)
      WHERE value->>'effect_id'=v_effect_id AND value->>'kind'='attack';
    IF v_source_recipe IS NULL OR v_source_recipe->'trigger'->>'event_type'<>'spell_cast'
       OR v_source_recipe->'target'->>'role'<>'selected_target' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_SOURCE_EFFECT_INVALID');
    END IF;
    IF v_attack_instance_id IS DISTINCT FROM v_effect_id||':attack:1'
       OR EXISTS(SELECT 1 FROM jsonb_array_elements(v_normalized_attacks) a(value)
          WHERE a.value->>'effect_id'=v_effect_id
             OR a.value->>'attack_instance_id'=v_attack_instance_id) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_INSTANCE_ID_INVALID');
    END IF;
    v_attack_index:=substring(v_attack_instance_id from length(v_effect_id)+9)::integer;
    SELECT * INTO v_target_state FROM gm_combat.combatant_states
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_target_id FOR SHARE;
    IF NOT FOUND OR v_target_state.actor_type NOT IN ('player','npc') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_TARGET_NOT_IN_ENCOUNTER');
    END IF;
    v_target_ac:=v_target_state.armor_class;
    IF v_spell_ability IS NULL
       OR coalesce(v_binding.approved_sheet->'abilityScores'->>v_spell_ability,'') !~ '^[0-9]{1,2}$' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_ATTACK_ABILITY_UNAVAILABLE');
    END IF;
    v_ability_score:=(v_binding.approved_sheet->'abilityScores'->>v_spell_ability)::integer;
    IF v_ability_score NOT BETWEEN 3 AND 30 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_ABILITY_SCORE_INVALID');
    END IF;
    v_ability_modifier:=floor((v_ability_score-10)::numeric/2)::integer;
    IF v_total<>v_natural+v_ability_modifier+v_proficiency THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_TOTAL_MISMATCH');
    END IF;
    v_hit:=v_natural<>1 AND (v_natural=20 OR v_total>=v_target_ac);
    v_critical:=v_natural=20;
    v_normalized_attacks:=v_normalized_attacks||jsonb_build_array(jsonb_build_object(
      'effect_id',v_effect_id,'attack_instance_id',v_attack_instance_id,'target_actor_id',v_target_id,
      'natural',v_natural,'total',v_total,'target_ac',v_target_ac,
      'outcome',CASE WHEN v_hit THEN 'hit' ELSE 'miss' END,'critical',v_critical,
      'ability',v_spell_ability,'ability_modifier',v_ability_modifier,'proficiency_bonus',v_proficiency,
      'roll_authority','gm_attested'
    ));
  END LOOP;

  -- Every immediate attack recipe must have exactly one GM-attested first attack.
  -- This v1 cast owner rejects scaled/multi-beam recipes rather than accepting
  -- missing or extra attack results.
  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
    WHERE value->>'kind'='attack' AND value->'trigger'->>'event_type'='spell_cast'
  LOOP
    IF (SELECT count(*) FROM jsonb_array_elements(v_normalized_attacks) a(value)
         WHERE a.value->>'effect_id'=v_recipe->>'effect_id')<>1 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_ATTACK_RESULT_SET_INCOMPLETE','effect_id',v_recipe->>'effect_id');
    END IF;
  END LOOP;

  FOR v_effect_input IN SELECT value FROM jsonb_array_elements(p_effects)
  LOOP
    IF jsonb_typeof(v_effect_input) IS DISTINCT FROM 'object'
       OR (SELECT count(*) FROM jsonb_object_keys(v_effect_input)) NOT BETWEEN 4 AND 5
       OR NOT (v_effect_input ?& ARRAY['effect_id','target_actor_id','amount','damage_type'])
       OR coalesce(v_effect_input->>'amount','') !~ '^[0-9]{1,5}$'
       OR (v_effect_input->>'amount')::integer>99999
       OR coalesce(v_effect_input->>'damage_type','') !~ '^[a-z_]{1,24}$' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_EFFECT_DRAFT_INVALID');
    END IF;
    v_effect_id:=v_effect_input->>'effect_id';
    v_target_id:=v_effect_input->>'target_actor_id';
    v_amount:=(v_effect_input->>'amount')::integer;
    v_damage_type:=lower(v_effect_input->>'damage_type');
    SELECT value INTO v_recipe FROM jsonb_array_elements(v_spell.effect_recipes)
      WHERE value->>'effect_id'=v_effect_id;
    IF v_recipe IS NULL OR v_recipe->>'kind' NOT IN ('damage','attack')
       OR v_recipe->'damage' IS NULL OR v_recipe->'damage'='null'::jsonb
       OR lower(coalesce(v_recipe->'damage'->>'type',''))<>v_damage_type
       OR coalesce(v_recipe->'target'->>'entity_type','')<>'creature'
       OR (v_recipe->'save' IS NOT NULL AND v_recipe->'save'<>'null'::jsonb AND current_setting('gm_combat.save_receipt_validated',true) IS DISTINCT FROM 'on')
       OR (v_recipe->'target'->'area' IS NOT NULL AND v_recipe->'target'->'area'<>'null'::jsonb) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_DAMAGE_EFFECT_NOT_SUPPORTED','effect_id',v_effect_id);
    END IF;
    v_trigger:=v_recipe->'trigger';
    IF v_trigger->>'event_type'='attack_resolved' THEN
      IF v_recipe->>'kind'<>'damage'
         OR v_recipe->'target'->>'role'<>'original_target'
         OR v_trigger->>'actor_role'<>'attacker'
         OR v_trigger->>'activation'<>'automatic'
         OR v_trigger->'conditions'->>'attack_outcome'<>'hit'
         OR coalesce((v_trigger->>'consume_on_trigger')::boolean,false) IS DISTINCT FROM true
         OR NOT (v_effect_input ? 'attack_instance_id') THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
          'error_code','SPELL_ATTACK_FOLLOWUP_RECIPE_UNSUPPORTED','effect_id',v_effect_id);
      END IF;
      v_attack_instance_id:=v_effect_input->>'attack_instance_id';
      SELECT value INTO v_attack_match FROM jsonb_array_elements(v_normalized_attacks)
       WHERE value->>'attack_instance_id'=v_attack_instance_id
         AND value->>'target_actor_id'=v_target_id
         AND value->>'effect_id'=v_trigger->>'armed_by_effect_id'
         AND value->>'outcome'='hit';
      IF v_attack_match IS NULL THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
          'error_code','SPELL_DAMAGE_WITHOUT_VERIFIED_HIT','effect_id',v_effect_id);
      END IF;
    ELSIF v_trigger->>'event_type'='spell_cast' THEN
      IF current_setting('gm_combat.save_receipt_validated',true)='batch' THEN
        IF v_recipe->'save' IS NULL OR v_recipe->'save'='null'::jsonb
           OR NOT ((v_recipe->'target'->>'role'='all_eligible_creatures'
                    AND jsonb_typeof(v_recipe->'target'->'area')='object')
               OR (v_recipe->'target'->>'role'='selected_target'
                    AND v_recipe->'target'->'count'->>'unit'='creatures'
                    AND coalesce(v_recipe->'target'->'count'->>'maximum','') ~ '^[2-9][0-9]?$')) THEN
          RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
            'error_code','SPELL_AREA_SAVE_TARGET_RECIPE_UNSUPPORTED','effect_id',v_effect_id);
        END IF;
      ELSIF v_recipe->'target'->>'role'<>'selected_target'
         OR coalesce(v_recipe->'target'->'count'->>'minimum','0')<>'1'
         OR coalesce(v_recipe->'target'->'count'->>'maximum','0')<>'1' THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
          'error_code','SPELL_DIRECT_DAMAGE_TARGET_UNSUPPORTED','effect_id',v_effect_id);
      END IF;
      v_attack_instance_id:=NULL;
      IF v_recipe->>'kind'='attack' THEN
        SELECT value INTO v_attack_match FROM jsonb_array_elements(v_normalized_attacks)
         WHERE value->>'effect_id'=v_effect_id AND value->>'target_actor_id'=v_target_id
           AND value->>'outcome'='hit';
        IF v_attack_match IS NULL OR v_attack_match->>'attack_instance_id'
           IS DISTINCT FROM v_effect_input->>'attack_instance_id' THEN
          RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
            'error_code','SPELL_DAMAGE_WITHOUT_VERIFIED_HIT','effect_id',v_effect_id);
        END IF;
        v_attack_instance_id:=v_effect_input->>'attack_instance_id';
      END IF;
    ELSE
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_DAMAGE_TRIGGER_UNSUPPORTED','effect_id',v_effect_id);
    END IF;

    IF v_target_id IS NULL OR length(v_target_id) NOT BETWEEN 1 AND 100 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_DAMAGE_TARGET_INVALID');
    END IF;
    IF current_setting('gm_combat.save_receipt_validated',true)='batch' THEN
      IF (v_effect_id||':'||v_target_id)=ANY(v_seen_effect_targets) THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
          'error_code','SPELL_AREA_DUPLICATE_EFFECT_TARGET');
      END IF;
      v_seen_effect_targets:=array_append(v_seen_effect_targets,v_effect_id||':'||v_target_id);
    ELSE
      IF v_effect_id=ANY(v_seen_effect_ids) THEN
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
          'error_code','SPELL_MULTITARGET_EFFECT_UNSUPPORTED');
      END IF;
      v_seen_effect_ids:=array_append(v_seen_effect_ids,v_effect_id);
    END IF;
    v_child_effects:=v_child_effects||jsonb_build_array(jsonb_build_object(
      'type','damage','target_actor_id',v_target_id,'source_actor_id',p_caster_member_id::text,
      'amount',v_amount,'damage_type',v_damage_type,'magical',true
    ));
    v_effect_results:=v_effect_results||jsonb_build_array(jsonb_build_object(
      'effect_id',v_effect_id,'target_actor_id',v_target_id,'amount',v_amount,
      'damage_type',v_damage_type,'attack_instance_id',v_attack_instance_id
    ));
  END LOOP;

  -- Every effect must have an implemented handler; a hit-triggered damage
  -- child cannot be silently omitted from the committed cast.
  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
  LOOP
    IF coalesce(v_recipe->>'kind','') NOT IN ('attack','damage') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_EFFECT_HANDLER_UNSUPPORTED','effect_id',v_recipe->>'effect_id',
        'effect_kind',v_recipe->>'kind');
    END IF;
    IF v_recipe->>'kind'='damage' AND v_recipe->'trigger'->>'event_type'='spell_cast'
       AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v_effect_results) x(value)
         WHERE x.value->>'effect_id'=v_recipe->>'effect_id') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_REQUIRED_DAMAGE_EFFECT_MISSING','effect_id',v_recipe->>'effect_id');
    END IF;
    IF v_recipe->>'kind'='damage' AND v_recipe->'trigger'->>'event_type'='attack_resolved'
       AND EXISTS(SELECT 1 FROM jsonb_array_elements(v_normalized_attacks) a(value)
         WHERE a.value->>'effect_id'=v_recipe->'trigger'->>'armed_by_effect_id'
           AND a.value->>'outcome'='hit')
       AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v_effect_results) x(value)
         WHERE x.value->>'effect_id'=v_recipe->>'effect_id') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_REQUIRED_DAMAGE_EFFECT_MISSING','effect_id',v_recipe->>'effect_id');
    END IF;
    IF v_recipe->>'kind'='attack' AND v_recipe->'damage' IS NOT NULL
       AND v_recipe->'damage'<>'null'::jsonb
       AND EXISTS(SELECT 1 FROM jsonb_array_elements(v_normalized_attacks) a(value)
         WHERE a.value->>'effect_id'=v_recipe->>'effect_id' AND a.value->>'outcome'='hit')
       AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v_effect_results) x(value)
         WHERE x.value->>'effect_id'=v_recipe->>'effect_id') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_REQUIRED_DAMAGE_EFFECT_MISSING','effect_id',v_recipe->>'effect_id');
    END IF;
  END LOOP;

  IF v_spell.casting_time_kind='action' THEN
    v_turn_action:=true; v_turn_bonus:=false;
  ELSE
    v_turn_action:=false; v_turn_bonus:=true;
  END IF;
  v_old_concentration:=nullif(v_spellcasting->>'concentration','');
  v_new_spellcasting:=v_spellcasting;
  IF v_spell_level>0 THEN
    v_used_slots:=jsonb_set(v_used_slots,ARRAY[p_slot_level::text],to_jsonb(v_slot_used+1),true);
    v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{usedSlots}',v_used_slots,true);
  END IF;
  IF v_spell.concentration THEN
    v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{concentration}',to_jsonb(p_spell_id),true);
    v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{concentrationStartedAt}',to_jsonb(v_now::text),true);
    v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{concentrationDurationMultiplier}','1'::jsonb,true);
  END IF;
  v_new_spellcasting:=jsonb_set(v_new_spellcasting,'{updatedAt}',to_jsonb(v_now::text),true);
  -- The player row remains locked FOR UPDATE from the start of this operation.
  -- Preserve its complete verified JSON document, patching only spellcasting;
  -- the table guard is bypassed only by this transaction-local owner marker.
  v_character:=jsonb_set(v_character,'{spellcasting}',v_new_spellcasting,true);
  IF jsonb_typeof(v_character) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_CHARACTER_PATCH_INVALID: base_type=%, next_spellcasting_type=%, computed_type=%, spellcasting_type=%, used_slots_type=%',
      jsonb_typeof(v_player.character),jsonb_typeof(v_new_spellcasting),
      jsonb_typeof(jsonb_set(v_player.character,'{spellcasting}',v_new_spellcasting,true)),
      jsonb_typeof(v_spellcasting),jsonb_typeof(v_used_slots);
  END IF;
  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  UPDATE public.dnd_players
     SET character=v_character
   WHERE id=p_caster_member_id AND room_id=p_room_id;

  UPDATE gm_combat.turn_economy
     SET action_used=CASE WHEN v_turn_action THEN true ELSE action_used END,
         bonus_action_used=CASE WHEN v_turn_bonus THEN true ELSE bonus_action_used END,
         bonus_action_spell_cast=CASE WHEN v_turn_bonus THEN true ELSE bonus_action_spell_cast END,
         leveled_spell_cast=CASE WHEN v_spell_level>0 THEN true ELSE leveled_spell_cast END,
         action_spell_cast=CASE WHEN v_turn_action THEN true ELSE action_spell_cast END,
         revision=revision+1,updated_at=v_now
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id;

  IF jsonb_array_length(v_child_effects)>0 THEN
    v_child_idempotency:=left(p_idempotency_key,145)||':spell-effects';
    v_child_result:=public.gm_v5_apply_combat_effects_v1(
      p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,p_gm_user_id,
      v_child_command_id,p_operation_id,gen_random_uuid(),v_child_idempotency,
      p_request_digest,v_child_effects
    );
    IF v_child_result->>'status'<>'committed' THEN
      RAISE EXCEPTION 'V5_SPELL_CAST_CHILD_EFFECT_COMMIT_FAILED: %',v_child_result->>'error_code';
    END IF;
    SELECT coalesce(array_agg(value::uuid),'{}'::uuid[]) INTO v_child_event_ids
      FROM jsonb_array_elements_text(v_child_result->'committed_event_ids') e(value);
    v_post_effect_revision:=(v_child_result->>'resulting_revision')::bigint;
  ELSE
    v_post_effect_revision:=p_expected_revision;
  END IF;

  SELECT * INTO v_caster_state FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_caster_member_id::text FOR UPDATE;
  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(coalesce(resource_snapshot,'{}'::jsonb),
           '{spellcasting}',v_new_spellcasting,true),
         state_revision=state_revision+1,updated_at=v_now
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_caster_member_id::text;

  v_new_revision:=v_post_effect_revision+1;
  UPDATE gm_combat.encounters SET revision=v_new_revision,updated_at=v_now
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id;

  v_spell_event_id:=gen_random_uuid();
  v_event_payload:=jsonb_build_object(
    'operation_id',p_operation_id,'caster_member_id',p_caster_member_id,
    'spell_id',p_spell_id,'spell_name_tr',v_spell.name_tr,'spell_level',v_spell_level,
    'slot_level',p_slot_level,'slot_consumed',v_spell_level>0,
    'casting_time',v_spell.casting_time_kind,'concentration',v_spell.concentration,
    'replaced_concentration',v_old_concentration,
    'concentration_now',CASE WHEN v_spell.concentration THEN p_spell_id ELSE v_old_concentration END,
    'attack_results',v_normalized_attacks,'effects',v_effect_results,
    'component_validation','gm_attested','status','committed'
  );
  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES (
    v_spell_event_id,p_operation_id,p_command_id,p_encounter_id,p_world_id,p_campaign_id,p_room_id,
    v_new_revision,1,'combat.spell.cast',v_event_payload,'room'
  );
  INSERT INTO gm_combat.transactional_outbox(
    event_id,aggregate_id,world_id,campaign_id,room_id,aggregate_revision,topic,payload,status
  ) VALUES (
    v_spell_event_id,p_encounter_id,p_world_id,p_campaign_id,p_room_id,v_new_revision,
    'combat.spell.cast',
    jsonb_build_object('event_id',v_spell_event_id,'encounter_id',p_encounter_id,
      'aggregate_revision',v_new_revision,'event_type','combat.spell.cast','spell_cast',v_event_payload),
    'pending'
  );

  v_event_ids:=v_child_event_ids||ARRAY[v_spell_event_id];
  v_receipt:=jsonb_build_object(
    'status','committed','operation_id',p_operation_id,'spell_id',p_spell_id,
    'caster_member_id',p_caster_member_id,'spell_level',v_spell_level,'slot_level',p_slot_level,
    'slot_consumed',v_spell_level>0,'casting_time',v_spell.casting_time_kind,
    'replaced_concentration',v_old_concentration,
    'concentration',CASE WHEN v_spell.concentration THEN p_spell_id ELSE v_old_concentration END,
    'attack_results',v_normalized_attacks,'effects',v_effect_results,
    'child_effect_result',v_child_result,'resulting_revision',v_new_revision
  );
  INSERT INTO gm_combat.owner_command_receipts(
    command_id,operation_id,room_id,world_id,campaign_id,request_id,
    idempotency_key,request_digest,status,result_id,resulting_revision,
    committed_event_ids,receipt
  ) VALUES (
    p_command_id,p_operation_id,p_room_id,p_world_id,p_campaign_id,p_request_id,
    p_idempotency_key,p_request_digest,'committed',v_result_id,v_new_revision,
    v_event_ids,v_receipt
  );

  RETURN jsonb_build_object(
    'contract_version','GM_OWNER_RESULT_V1','status','committed',
    'request_id',p_request_id,'command_id',p_command_id,'operation_id',p_operation_id,
    'request_digest',p_request_digest,'result_id',v_result_id,'owner_engine','combat',
    'spell_id',p_spell_id,'slot_level',p_slot_level,'resulting_revision',v_new_revision,
    'committed_event_ids',to_jsonb(v_event_ids),'receipt',v_receipt,
    'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
      'action','query_operation','retry_after_ms',0),
    'completed_at',v_now
  );
END;
$fn$;

ALTER FUNCTION public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb) TO service_role;

NOTIFY pgrst,'reload schema';
COMMIT;
