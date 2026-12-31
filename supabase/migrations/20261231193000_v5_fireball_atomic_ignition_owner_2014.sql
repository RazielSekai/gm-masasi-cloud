BEGIN;

-- Extend the existing owner RPC without weakening its transaction, idempotency,
-- S-02 receipt, encounter, actor, or resource checks. Every patch is fail-closed
-- against the exact previously reviewed Burning Hands owner function body.

DO $fireball_owner_v1$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb)'::regprocedure
  );

  -- Allow the authoritative Fireball area receipt to contain zero creature saves.
  v_old := $old$     OR (coalesce(cardinality(p_target_actor_ids),0)<1 AND p_spell_id<>'burning_hands')$old$;
  v_new := $new$     OR (coalesce(cardinality(p_target_actor_ids),0)<1 AND p_spell_id NOT IN ('burning_hands','fireball'))$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OWNER_EMPTY_TARGET_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- Parent receipt target IDs are compared as arrays, with an explicit empty array.
  v_old := $old$     OR v_parent.result->>'target_actor_ids' IS DISTINCT FROM to_jsonb(p_target_actor_ids)::text$old$;
  v_new := $new$     OR (p_spell_id<>'fireball' AND coalesce(v_parent.result->'target_actor_ids','[]'::jsonb) IS DISTINCT FROM to_jsonb(coalesce(p_target_actor_ids,ARRAY[]::text[])))
     OR (p_spell_id='fireball' AND jsonb_typeof(v_parent.result->'target_actor_ids') IS DISTINCT FROM 'array')$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OWNER_PARENT_TARGET_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- Two typed recipes are permitted only for the two explicitly supported bundles.
  v_old := $old$     OR (p_spell_id='burning_hands' AND jsonb_array_length(v_spell.effect_recipes)<>2)
     OR (p_spell_id<>'burning_hands' AND jsonb_array_length(v_spell.effect_recipes)<>1) THEN$old$;
  v_new := $new$     OR (p_spell_id IN ('burning_hands','fireball') AND jsonb_array_length(v_spell.effect_recipes)<>2)
     OR (p_spell_id NOT IN ('burning_hands','fireball') AND jsonb_array_length(v_spell.effect_recipes)<>1) THEN$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OWNER_RECIPE_COUNT_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- Verify the exact object ignition effect before inspecting the S-02 receipt.
  v_old := $old$  IF p_spell_id='burning_hands' THEN
    IF v_parent.result->>'area_shape' IS DISTINCT FROM 'cone'$old$;
  v_new := $new$  IF p_spell_id='fireball' AND NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
    WHERE recipe.value->>'effect_id'='fireball_ignite_unattended_flammable_objects'
      AND recipe.value->>'kind'='object_ignition'
      AND recipe.value->'trigger'->>'event_type'='spell_cast'
      AND recipe.value->'trigger'->>'actor_role'='caster'
      AND recipe.value->'trigger'->>'activation'='automatic'
      AND recipe.value->'target'->>'entity_type'='object'
      AND recipe.value->'target'->>'role'='affected_object'
      AND recipe.value->'target'->'area'->>'kind'='point'
      AND recipe.value->'target'->'area'->>'shape'='sphere'
      AND recipe.value->'target'->'area'->'area_size'->>'unit'='feet'
      AND recipe.value->'target'->'area'->'area_size'->>'radius'='20'
      AND recipe.value->'details'->>'excludes_worn_objects'='true'
      AND recipe.value->'details'->>'excludes_carried_objects'='true'
      AND recipe.value->'details'->>'ignites_flammable_objects'='true'
  ) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_AREA_SAVE_FIREBALL_OBJECT_RECIPE_INVALID');
  END IF;
  IF p_spell_id='fireball' THEN
    IF v_parent.result->>'area_shape' IS DISTINCT FROM 'sphere'
       OR v_parent.result->>'area_propagation' IS DISTINCT FROM 'fireball_corner_spread_grid_flood_fill'
       OR jsonb_typeof(v_parent.result->'target_actor_ids') IS DISTINCT FROM 'array'
       OR v_parent.result->>'object_target_policy' IS DISTINCT FROM 'asset_flammable_true_unworn_uncarried_unburned'
       OR jsonb_typeof(v_parent.result->'area_origin') IS DISTINCT FROM 'object'
       OR v_parent.result->'area_origin'->>'kind' IS DISTINCT FROM 'point'
       OR coalesce(v_parent.result->'area_origin'->>'radius_cells','') IS DISTINCT FROM '4'
       OR coalesce(v_parent.result->'area_origin'->>'x','') !~ '^[0-9]{1,3}$'
       OR coalesce(v_parent.result->'area_origin'->>'y','') !~ '^[0-9]{1,3}$'
       OR jsonb_typeof(v_parent.result->'object_entity_ids') IS DISTINCT FROM 'array' THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_AREA_SAVE_FIREBALL_OBJECT_RECEIPT_INVALID');
    END IF;
    v_area_origin_x:=(v_parent.result->'area_origin'->>'x')::integer;
    v_area_origin_y:=(v_parent.result->'area_origin'->>'y')::integer;
    SELECT coalesce(array_agg(value ORDER BY value),ARRAY[]::text[]) INTO v_object_ids
      FROM jsonb_array_elements_text(v_parent.result->'object_entity_ids') x(value);
    IF cardinality(v_object_ids)<>(SELECT count(DISTINCT value) FROM unnest(v_object_ids) x(value)) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SPELL_AREA_SAVE_OBJECT_TARGET_DUPLICATE');
    END IF;
    v_object_selection:=gm_s02.scene_point_sphere_flammable_object_ids_2014(
      p_room_id,p_encounter_id,p_caster_member_id::text,4,30,v_area_origin_x,v_area_origin_y
    );
    IF v_object_selection->>'status' IS DISTINCT FROM 'ready'
       OR coalesce(v_object_selection->>'scene_revision','') !~ '^[1-9][0-9]*$'
       OR (v_object_selection->>'scene_revision')::bigint IS DISTINCT FROM v_scene.revision
       OR v_object_selection->>'area_propagation' IS DISTINCT FROM 'fireball_corner_spread_grid_flood_fill'
       OR v_object_selection->'target_actor_ids' IS DISTINCT FROM v_parent.result->'target_actor_ids'
       OR v_object_selection->'object_entity_ids' IS DISTINCT FROM to_jsonb(v_object_ids) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
        'error_code','SPELL_AREA_SAVE_FIREBALL_OBJECT_TARGET_SET_CHANGED');
    END IF;
  END IF;
  IF p_spell_id='burning_hands' THEN
    IF v_parent.result->>'area_shape' IS DISTINCT FROM 'cone'$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OWNER_OBJECT_VALIDATION_INSERT_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- Only non-ignition spells are forbidden from returning object target IDs.
  v_old := $old$  ELSE
    IF jsonb_typeof(v_parent.result->'object_entity_ids')='array'
       AND jsonb_array_length(v_parent.result->'object_entity_ids')>0 THEN$old$;
  v_new := $new$  ELSIF p_spell_id NOT IN ('burning_hands','fireball') THEN
    IF jsonb_typeof(v_parent.result->'object_entity_ids')='array'
       AND jsonb_array_length(v_parent.result->'object_entity_ids')>0 THEN$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OWNER_UNEXPECTED_OBJECT_GUARD_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old := $old$         AND p_spell_id<>'burning_hands' THEN$old$;
  v_new := $new$         AND p_spell_id NOT IN ('burning_hands','fireball') THEN$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OWNER_SLOT_SCALE_GUARD_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- Slot upcasting uses the existing guarded formula calculation for both bundles.
  -- This unique anchor changes the scaling branch only; the cone geometry branch is untouched.
  v_old := $old$  IF p_spell_id='burning_hands' THEN
    v_base_match:=regexp_match(v_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');$old$;
  v_new := $new$  IF p_spell_id IN ('burning_hands','fireball') THEN
    v_base_match:=regexp_match(v_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OWNER_SLOT_SCALE_BRANCH_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old := $old$  v_match:=regexp_match(v_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');$old$;
  v_new := $new$  IF p_spell_id='fireball' AND (
       v_effect->'damage'->>'type'<>'fire'
       OR v_effect->'save'->>'ability'<>'dexterity'
       OR v_effect->'save'->>'damage_on_success'<>'half'
       OR v_effect->'save'->>'damage_on_failure'<>'full'
       OR v_effect->'target'->>'role'<>'all_eligible_creatures'
       OR v_effect->'target'->'area'->>'kind'<>'point'
       OR v_effect->'target'->'area'->>'shape'<>'sphere'
       OR v_effect->'target'->'area'->'area_size'->>'radius'<>'20'
       OR v_effect->'target'->'area'->'area_size'->>'unit'<>'feet'
       OR v_effect->'target'->'range'->>'kind'<>'point'
       OR v_effect->'target'->'range'->>'distance'<>'150'
       OR v_effect->'target'->'range'->>'unit'<>'feet'
       OR v_base_match IS NULL OR v_base_match[1]<>'8' OR v_base_match[2]<>'6'
       OR v_slot_scale->>'dice'<>'1d6' OR v_slot_scale->>'type'<>'fire'
       OR p_slot_level<v_spell.spell_level
     ) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_AREA_SAVE_FIREBALL_DAMAGE_SCALING_INVALID');
  END IF;
  v_match:=regexp_match(v_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OWNER_DAMAGE_ASSERT_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- Commit the scene mutation inside the same owner transaction as spell-slot,
  -- effect and receipt writes; retain the actual spell id in scene provenance.
  v_old := $old$  IF p_spell_id='burning_hands' AND cardinality(v_object_ids)>0 THEN$old$;
  v_new := $new$  IF p_spell_id IN ('burning_hands','fireball') AND cardinality(v_object_ids)>0 THEN$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OWNER_ATOMIC_SCENE_WRITE_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old := $old$              '{ignitedBy}',to_jsonb('burning_hands'::text),true$old$;
  v_new := $new$              '{ignitedBy}',to_jsonb(p_spell_id),true$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OWNER_IGNITION_SOURCE_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old := $old$       AND entity.value->'state'->>'ignitedBy'='burning_hands';$old$;
  v_new := $new$       AND entity.value->'state'->>'ignitedBy'=p_spell_id;$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OWNER_IGNITION_CHECK_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old := $old$  IF p_spell_id='burning_hands' THEN
    v_message:=v_message||' · Tutuşan nesne: '||cardinality(v_object_ids)||'.';$old$;
  v_new := $new$  IF p_spell_id IN ('burning_hands','fireball') THEN
    v_message:=v_message||' · Tutuşan nesne: '||cardinality(v_object_ids)||'.';$new$;
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OWNER_MESSAGE_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$fireball_owner_v1$;

ALTER FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(
 uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb
) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(
 uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb
) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(
 uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb
) TO service_role;


-- The area-save owner delegates the resource/action/effect commit to the generic
-- spell owner. Permit Fireball's exact two-recipe bundle there as well; keep all
-- other object_ignition recipes unsupported.
DO $fireball_generic_spell_owner_v1$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb)'::regprocedure
  );

  v_old:=$old$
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
$old$;
  v_new:=$new$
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
  ELSIF p_spell_id='fireball' THEN
    IF jsonb_array_length(v_spell.effect_recipes)<>2
       OR (SELECT count(*) FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
            WHERE recipe.value->>'kind'='damage'
              AND recipe.value->>'effect_id'='fireball_creature_save_damage'
              AND recipe.value->'target'->>'entity_type'='creature'
              AND recipe.value->'target'->>'role'='all_eligible_creatures'
              AND recipe.value->'target'->'area'->>'kind'='point'
              AND recipe.value->'target'->'area'->>'shape'='sphere'
              AND recipe.value->'target'->'area'->'area_size'->>'radius'='20'
              AND recipe.value->'target'->'range'->>'distance'='150'
              AND recipe.value->'save'->>'ability'='dexterity'
              AND recipe.value->'damage'->>'dice'='8d6'
              AND recipe.value->'damage'->>'type'='fire'
              AND recipe.value->'damage'->'per_slot_level'->>'dice'='1d6')<>1
       OR (SELECT count(*) FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
            WHERE recipe.value->>'kind'='object_ignition'
              AND recipe.value->>'effect_id'='fireball_ignite_unattended_flammable_objects'
              AND recipe.value->'target'->>'entity_type'='object'
              AND recipe.value->'target'->>'role'='affected_object'
              AND recipe.value->'target'->'area'->>'kind'='point'
              AND recipe.value->'target'->'area'->>'shape'='sphere'
              AND recipe.value->'target'->'area'->'area_size'->>'radius'='20'
              AND recipe.value->'trigger'->>'event_type'='spell_cast'
              AND recipe.value->'trigger'->>'actor_role'='caster'
              AND recipe.value->'details'->>'excludes_worn_objects'='true'
              AND recipe.value->'details'->>'excludes_carried_objects'='true'
              AND recipe.value->'details'->>'ignites_flammable_objects'='true')<>1 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','FIREBALL_EFFECT_BUNDLE_INVALID');
    END IF;
  ELSIF EXISTS (
    SELECT 1 FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
     WHERE recipe.value->>'kind'='object_ignition'
  ) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_OBJECT_IGNITION_UNSUPPORTED');
  END IF;
$new$;
  IF position(v_old in v_definition)=0 THEN
    RAISE EXCEPTION 'FIREBALL_GENERIC_BUNDLE_PATCH_FAILED';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$    IF v_recipe->>'kind'='object_ignition' THEN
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
    END IF;$old$;
  v_new:=$new$    IF v_recipe->>'kind'='object_ignition' THEN
      IF (p_spell_id='burning_hands' AND (
           v_recipe->>'effect_id'<>'burning_hands_ignite_flammable_objects'
           OR v_recipe->'target'->>'entity_type'<>'object'
           OR v_recipe->'target'->>'role'<>'affected_object'
           OR v_recipe->'target'->'area'->>'kind'<>'self'
           OR v_recipe->'target'->'area'->>'shape'<>'cone'
           OR v_recipe->'target'->'area'->'area_size'->>'unit'<>'feet'
           OR v_recipe->'target'->'area'->'area_size'->>'length'<>'15'
         ))
         OR (p_spell_id='fireball' AND (
           v_recipe->>'effect_id'<>'fireball_ignite_unattended_flammable_objects'
           OR v_recipe->'target'->>'entity_type'<>'object'
           OR v_recipe->'target'->>'role'<>'affected_object'
           OR v_recipe->'target'->'area'->>'kind'<>'point'
           OR v_recipe->'target'->'area'->>'shape'<>'sphere'
           OR v_recipe->'target'->'area'->'area_size'->>'unit'<>'feet'
           OR v_recipe->'target'->'area'->'area_size'->>'radius'<>'20'
         ))
         OR p_spell_id NOT IN ('burning_hands','fireball')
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
    END IF;$new$;
  IF position(v_old in v_definition)=0 THEN
    RAISE EXCEPTION 'FIREBALL_GENERIC_OBJECT_RECIPE_PATCH_FAILED';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$    IF coalesce(v_recipe->>'kind','') NOT IN ('attack','damage')
       OR coalesce(v_recipe->'target'->>'entity_type','')<>'creature'$old$;
  v_new:=$new$    IF coalesce(v_recipe->>'kind','') NOT IN ('attack','damage','object_ignition')
       OR (v_recipe->>'kind'<>'object_ignition' AND coalesce(v_recipe->'target'->>'entity_type','')<>'creature')
$new$;
  IF position(v_old in v_definition)=0 THEN
    RAISE EXCEPTION 'FIREBALL_GENERIC_EFFECT_KIND_PATCH_FAILED';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$    IF v_recipe->>'kind'='damage' AND v_recipe->'trigger'->>'event_type'='spell_cast'
       AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v_effect_results) x(value)
         WHERE x.value->>'effect_id'=v_recipe->>'effect_id') THEN$old$;
  v_new:=$new$    IF v_recipe->>'kind'='damage' AND v_recipe->'trigger'->>'event_type'='spell_cast'
       AND NOT (p_spell_id='fireball' AND jsonb_array_length(p_effects)=0)
       AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v_effect_results) x(value)
         WHERE x.value->>'effect_id'=v_recipe->>'effect_id') THEN$new$;
  IF position(v_old in v_definition)=0 THEN
    RAISE EXCEPTION 'FIREBALL_GENERIC_ZERO_CREATURE_DAMAGE_PATCH_FAILED';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
  LOOP
    IF coalesce(v_recipe->>'kind','') NOT IN ('attack','damage') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_EFFECT_HANDLER_UNSUPPORTED','effect_id',v_recipe->>'effect_id',
        'effect_kind',v_recipe->>'kind');
    END IF;$old$;
  v_new:=$new$  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
  LOOP
    IF coalesce(v_recipe->>'kind','') NOT IN ('attack','damage','object_ignition') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_EFFECT_HANDLER_UNSUPPORTED','effect_id',v_recipe->>'effect_id',
        'effect_kind',v_recipe->>'kind');
    END IF;$new$;
  IF position(v_old in v_definition)=0 THEN
    RAISE EXCEPTION 'FIREBALL_GENERIC_FINAL_EFFECT_KIND_PATCH_FAILED';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$fireball_generic_spell_owner_v1$;


NOTIFY pgrst,'reload schema';
COMMIT;
