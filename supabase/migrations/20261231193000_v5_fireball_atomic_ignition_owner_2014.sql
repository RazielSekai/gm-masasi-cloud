BEGIN;
DO $fireball_owner_v1$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef('public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb)'::regprocedure);

  -- Permit zero creature saves only for the two explicitly supported area/object bundles.
  v_old:="     OR (coalesce(cardinality(p_target_actor_ids),0)<1 AND p_spell_id<>'burning_hands')";
  v_new:="     OR (coalesce(cardinality(p_target_actor_ids),0)<1 AND p_spell_id NOT IN ('burning_hands','fireball'))";
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OWNER_EMPTY_TARGET_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- Normalize the empty target list in the parent receipt comparison.
  v_old:="     OR v_parent.result->>'target_actor_ids' IS DISTINCT FROM to_jsonb(p_target_actor_ids)::text";
  v_new:="     OR coalesce(v_parent.result->'target_actor_ids','[]'::jsonb) IS DISTINCT FROM to_jsonb(coalesce(p_target_actor_ids,ARRAY[]::text[]))";
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OWNER_PARENT_TARGET_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- Exactly two recipes for Burning Hands and Fireball; all other spells retain one.
  v_old:="     OR (p_spell_id='burning_hands' AND jsonb_array_length(v_spell.effect_recipes)<>2)"||E'\n'||
         "     OR (p_spell_id<>'burning_hands' AND jsonb_array_length(v_spell.effect_recipes)<>1) THEN";
  v_new:="     OR (p_spell_id IN ('burning_hands','fireball') AND jsonb_array_length(v_spell.effect_recipes)<>2)"||E'\n'||
         "     OR (p_spell_id NOT IN ('burning_hands','fireball') AND jsonb_array_length(v_spell.effect_recipes)<>1) THEN";
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OWNER_RECIPE_COUNT_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- Validate the Fireball object-ignition recipe as a precise 20-foot point sphere.
  v_old:="  IF p_spell_id='burning_hands' THEN"||E'\n'||
         "    IF v_parent.result->>'area_shape' IS DISTINCT FROM 'cone'";
  v_new:="  IF p_spell_id='fireball' AND NOT EXISTS ("||E'\n'||
         "    SELECT 1 FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)"||E'\n'||
         "    WHERE recipe.value->>'effect_id'='fireball_ignite_unattended_flammable_objects'"||E'\n'||
         "      AND recipe.value->>'kind'='object_ignition'"||E'\n'||
         "      AND recipe.value->'trigger'->>'event_type'='spell_cast'"||E'\n'||
         "      AND recipe.value->'trigger'->>'actor_role'='caster'"||E'\n'||
         "      AND recipe.value->'trigger'->>'activation'='automatic'"||E'\n'||
         "      AND recipe.value->'target'->>'entity_type'='object'"||E'\n'||
         "      AND recipe.value->'target'->>'role'='affected_object'"||E'\n'||
         "      AND recipe.value->'target'->'area'->>'kind'='point'"||E'\n'||
         "      AND recipe.value->'target'->'area'->>'shape'='sphere'"||E'\n'||
         "      AND recipe.value->'target'->'area'->'area_size'->>'unit'='feet'"||E'\n'||
         "      AND recipe.value->'target'->'area'->'area_size'->>'radius'='20'"||E'\n'||
         "      AND recipe.value->'details'->>'excludes_worn_objects'='true'"||E'\n'||
         "      AND recipe.value->'details'->>'excludes_carried_objects'='true'"||E'\n'||
         "      AND recipe.value->'details'->>'ignites_flammable_objects'='true'"||E'\n'||
         "  ) THEN"||E'\n'||
         "    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',"||E'\n'||
         "      'error_code','SPELL_AREA_SAVE_FIREBALL_OBJECT_RECIPE_INVALID');"||E'\n'||
         "  END IF;"||E'\n'||
         "  IF p_spell_id='fireball' THEN"||E'\n'||
         "    IF v_parent.result->>'area_shape' IS DISTINCT FROM 'sphere'"||E'\n'||
         "       OR v_parent.result->>'object_target_policy' IS DISTINCT FROM 'asset_flammable_true_unworn_uncarried_unburned'"||E'\n'||
         "       OR jsonb_typeof(v_parent.result->'area_origin') IS DISTINCT FROM 'object'"||E'\n'||
         "       OR v_parent.result->'area_origin'->>'kind' IS DISTINCT FROM 'point'"||E'\n'||
         "       OR coalesce(v_parent.result->'area_origin'->>'radius_cells','') IS DISTINCT FROM '4'"||E'\n'||
         "       OR coalesce(v_parent.result->'area_origin'->>'x','') !~ '^[0-9]{1,3}$'"||E'\n'||
         "       OR coalesce(v_parent.result->'area_origin'->>'y','') !~ '^[0-9]{1,3}$'"||E'\n'||
         "       OR jsonb_typeof(v_parent.result->'object_entity_ids') IS DISTINCT FROM 'array' THEN"||E'\n'||
         "      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',"||E'\n'||
         "        'error_code','SPELL_AREA_SAVE_FIREBALL_OBJECT_RECEIPT_INVALID');"||E'\n'||
         "    END IF;"||E'\n'||
         "    v_area_origin_x:=(v_parent.result->'area_origin'->>'x')::integer;"||E'\n'||
         "    v_area_origin_y:=(v_parent.result->'area_origin'->>'y')::integer;"||E'\n'||
         "    SELECT coalesce(array_agg(value ORDER BY value),ARRAY[]::text[]) INTO v_object_ids"||E'\n'||
         "      FROM jsonb_array_elements_text(v_parent.result->'object_entity_ids') x(value);"||E'\n'||
         "    IF cardinality(v_object_ids)<>(SELECT count(DISTINCT value) FROM unnest(v_object_ids) x(value)) THEN"||E'\n'||
         "      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',"||E'\n'||
         "        'error_code','SPELL_AREA_SAVE_OBJECT_TARGET_DUPLICATE');"||E'\n'||
         "    END IF;"||E'\n'||
         "    v_object_selection:=gm_s02.scene_point_sphere_flammable_object_ids_2014("||E'\n'||
         "      p_room_id,p_encounter_id,p_caster_member_id::text,4,30,v_area_origin_x,v_area_origin_y"||E'\n'||
         "    );"||E'\n'||
         "    IF v_object_selection->>'status' IS DISTINCT FROM 'ready'"||E'\n'||
         "       OR coalesce(v_object_selection->>'scene_revision','') !~ '^[1-9][0-9]*$'"||E'\n'||
         "       OR (v_object_selection->>'scene_revision')::bigint IS DISTINCT FROM v_scene.revision"||E'\n'||
         "       OR v_object_selection->'object_entity_ids' IS DISTINCT FROM to_jsonb(v_object_ids) THEN"||E'\n'||
         "      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',"||E'\n'||
         "        'error_code','SPELL_AREA_SAVE_FIREBALL_OBJECT_TARGET_SET_CHANGED');"||E'\n'||
         "    END IF;"||E'\n'||
         "  END IF;"||E'\n'||
         "  IF p_spell_id='burning_hands' THEN"||E'\n'||
         "    IF v_parent.result->>'area_shape' IS DISTINCT FROM 'cone'";
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OWNER_OBJECT_VALIDATION_INSERT_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- Exclude any object list for non-ignition spells.
  v_old:="  ELSE"||E'\n'||
         "    IF jsonb_typeof(v_parent.result->'object_entity_ids')='array'"||E'\n'||
         "       AND jsonb_array_length(v_parent.result->'object_entity_ids')>0 THEN";
  v_new:="  ELSIF p_spell_id NOT IN ('burning_hands','fireball') THEN"||E'\n'||
         "    IF jsonb_typeof(v_parent.result->'object_entity_ids')='array'"||E'\n'||
         "       AND jsonb_array_length(v_parent.result->'object_entity_ids')>0 THEN";
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OWNER_UNEXPECTED_OBJECT_GUARD_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:="         AND p_spell_id<>'burning_hands' THEN";
  v_new:="         AND p_spell_id NOT IN ('burning_hands','fireball') THEN";
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OWNER_SLOT_SCALE_GUARD_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- Apply slot scaling only for the exact Fireball and Burning Hands formulas.
  v_old:="  IF p_spell_id='burning_hands' THEN"||E'\\n'||
         "    v_base_match:=regexp_match(v_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)

  -- Validate Fireball's exact typed damage profile before generic dice handling.
  v_old:="  v_match:=regexp_match(v_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');";
  v_new:="  IF p_spell_id='fireball' AND (v_effect->'damage'->>'type'<>'fire'"||E'\n'||
         "      OR v_base_match IS NULL OR v_base_match[1]<>'8' OR v_base_match[2]<>'6'"||E'\n'||
         "      OR v_slot_scale->>'dice'<>'1d6' OR v_slot_scale->>'type'<>'fire'"||E'\n'||
         "      OR p_slot_level<v_spell.spell_level) THEN"||E'\n'||
         "    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',"||E'\n'||
         "      'error_code','SPELL_AREA_SAVE_FIREBALL_DAMAGE_SCALING_INVALID');"||E'\n'||
         "  END IF;"||E'\n'||
         "  v_match:=regexp_match(v_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');";
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OWNER_DAMAGE_ASSERT_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- The atomic scene write supports both object-ignition spell ids. Keep the
  -- ignition source id explicit so the resulting scene state is auditable.
  v_old:="  IF p_spell_id='burning_hands' AND cardinality(v_object_ids)>0 THEN";
  v_new:="  IF p_spell_id IN ('burning_hands','fireball') AND cardinality(v_object_ids)>0 THEN";
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OWNER_ATOMIC_SCENE_WRITE_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:="              '{ignitedBy}',to_jsonb('burning_hands'::text),true";
  v_new:="              '{ignitedBy}',to_jsonb(p_spell_id),true";
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OWNER_IGNITION_SOURCE_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:="       AND entity.value->'state'->>'ignitedBy'='burning_hands';";
  v_new:="       AND entity.value->'state'->>'ignitedBy'=p_spell_id;";
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OWNER_IGNITION_CHECK_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:="  IF p_spell_id='burning_hands' THEN"||E'\n'||
         "    v_message:=v_message||' · Tutuşan nesne: '||cardinality(v_object_ids)||'.';";
  v_new:="  IF p_spell_id IN ('burning_hands','fireball') THEN"||E'\n'||
         "    v_message:=v_message||' · Tutuşan nesne: '||cardinality(v_object_ids)||'.';";
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OWNER_MESSAGE_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$fireball_owner_v1$;

ALTER FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb) TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;
);";
  v_new:="  IF p_spell_id IN ('burning_hands','fireball') THEN"||E'\\n'||
         "    v_base_match:=regexp_match(v_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)

  -- Validate Fireball's exact typed damage profile before generic dice handling.
  v_old:="  v_match:=regexp_match(v_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');";
  v_new:="  IF p_spell_id='fireball' AND (v_effect->'damage'->>'type'<>'fire'"||E'\n'||
         "      OR v_base_match IS NULL OR v_base_match[1]<>'8' OR v_base_match[2]<>'6'"||E'\n'||
         "      OR v_slot_scale->>'dice'<>'1d6' OR v_slot_scale->>'type'<>'fire'"||E'\n'||
         "      OR p_slot_level<v_spell.spell_level) THEN"||E'\n'||
         "    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',"||E'\n'||
         "      'error_code','SPELL_AREA_SAVE_FIREBALL_DAMAGE_SCALING_INVALID');"||E'\n'||
         "  END IF;"||E'\n'||
         "  v_match:=regexp_match(v_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');";
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OWNER_DAMAGE_ASSERT_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- The atomic scene write supports both object-ignition spell ids. Keep the
  -- ignition source id explicit so the resulting scene state is auditable.
  v_old:="  IF p_spell_id='burning_hands' AND cardinality(v_object_ids)>0 THEN";
  v_new:="  IF p_spell_id IN ('burning_hands','fireball') AND cardinality(v_object_ids)>0 THEN";
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OWNER_ATOMIC_SCENE_WRITE_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:="              '{ignitedBy}',to_jsonb('burning_hands'::text),true";
  v_new:="              '{ignitedBy}',to_jsonb(p_spell_id),true";
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OWNER_IGNITION_SOURCE_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:="       AND entity.value->'state'->>'ignitedBy'='burning_hands';";
  v_new:="       AND entity.value->'state'->>'ignitedBy'=p_spell_id;";
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OWNER_IGNITION_CHECK_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:="  IF p_spell_id='burning_hands' THEN"||E'\n'||
         "    v_message:=v_message||' · Tutuşan nesne: '||cardinality(v_object_ids)||'.';";
  v_new:="  IF p_spell_id IN ('burning_hands','fireball') THEN"||E'\n'||
         "    v_message:=v_message||' · Tutuşan nesne: '||cardinality(v_object_ids)||'.';";
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OWNER_MESSAGE_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$fireball_owner_v1$;

ALTER FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb) TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;
);";
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OWNER_SLOT_SCALE_BRANCH_NOT_FOUND'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- Validate Fireball's exact typed damage profile before generic dice handling.
  v_old:="  v_match:=regexp_match(v_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');";
  v_new:="  IF p_spell_id='fireball' AND (v_effect->'damage'->>'type'<>'fire'"||E'\n'||
         "      OR v_base_match IS NULL OR v_base_match[1]<>'8' OR v_base_match[2]<>'6'"||E'\n'||
         "      OR v_slot_scale->>'dice'<>'1d6' OR v_slot_scale->>'type'<>'fire'"||E'\n'||
         "      OR p_slot_level<v_spell.spell_level) THEN"||E'\n'||
         "    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',"||E'\n'||
         "      'error_code','SPELL_AREA_SAVE_FIREBALL_DAMAGE_SCALING_INVALID');"||E'\n'||
         "  END IF;"||E'\n'||
         "  v_match:=regexp_match(v_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');";
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OWNER_DAMAGE_ASSERT_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- The atomic scene write supports both object-ignition spell ids. Keep the
  -- ignition source id explicit so the resulting scene state is auditable.
  v_old:="  IF p_spell_id='burning_hands' AND cardinality(v_object_ids)>0 THEN";
  v_new:="  IF p_spell_id IN ('burning_hands','fireball') AND cardinality(v_object_ids)>0 THEN";
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OWNER_ATOMIC_SCENE_WRITE_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:="              '{ignitedBy}',to_jsonb('burning_hands'::text),true";
  v_new:="              '{ignitedBy}',to_jsonb(p_spell_id),true";
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OWNER_IGNITION_SOURCE_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:="       AND entity.value->'state'->>'ignitedBy'='burning_hands';";
  v_new:="       AND entity.value->'state'->>'ignitedBy'=p_spell_id;";
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OWNER_IGNITION_CHECK_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:="  IF p_spell_id='burning_hands' THEN"||E'\n'||
         "    v_message:=v_message||' · Tutuşan nesne: '||cardinality(v_object_ids)||'.';";
  v_new:="  IF p_spell_id IN ('burning_hands','fireball') THEN"||E'\n'||
         "    v_message:=v_message||' · Tutuşan nesne: '||cardinality(v_object_ids)||'.';";
  IF position(v_old in v_definition)=0 THEN RAISE EXCEPTION 'FIREBALL_OWNER_MESSAGE_PATCH_FAILED'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$fireball_owner_v1$;

ALTER FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb) TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;
