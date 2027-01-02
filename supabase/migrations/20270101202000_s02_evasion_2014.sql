-- D&D 5e 2014 Evasion: level 7 Monk and Rogue.
-- A Dexterity save that normally deals half damage on success and full on
-- failure becomes no damage on success and half damage on failure, unless
-- the target is incapacitated. This is applied only by trusted spell owners.
BEGIN;

CREATE OR REPLACE FUNCTION gm_combat.evasion_damage_outcome_2014(
  p_sheet jsonb,
  p_conditions jsonb,
  p_save_ability text,
  p_damage_on_success text,
  p_damage_on_failure text,
  p_save_success boolean
) RETURNS text
LANGUAGE plpgsql
IMMUTABLE
PARALLEL SAFE
SET search_path=pg_catalog
AS $fn$
DECLARE
  v_base_outcome text;
  v_class text;
  v_level integer;
  v_incapacitated boolean;
BEGIN
  IF p_save_success IS NULL THEN
    RETURN NULL;
  END IF;

  v_base_outcome:=CASE WHEN p_save_success
    THEN p_damage_on_success ELSE p_damage_on_failure END;

  IF gm_combat.normalize_ability_2014(p_save_ability) IS DISTINCT FROM 'dex'
     OR p_damage_on_success IS DISTINCT FROM 'half'
     OR p_damage_on_failure IS DISTINCT FROM 'full'
     OR jsonb_typeof(p_sheet) IS DISTINCT FROM 'object' THEN
    RETURN v_base_outcome;
  END IF;

  v_class:=translate(lower(btrim(coalesce(p_sheet->>'class',''))),'çğıöşü','cgiosu');
  IF v_class NOT IN ('monk','kesis','rogue','duzenbaz')
     OR coalesce(p_sheet->>'level','') !~ '^[0-9]{1,2}$' THEN
    RETURN v_base_outcome;
  END IF;
  v_level:=(p_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 7 AND 20 THEN
    RETURN v_base_outcome;
  END IF;

  SELECT EXISTS (
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(p_conditions)='array'
          THEN p_conditions ELSE '[]'::jsonb END
      ) c(value)
     WHERE regexp_replace(
       translate(lower(btrim(coalesce(
         c.value->>'condition_id',
         c.value->>'conditionId',
         c.value->>'name',
         c.value->>'label',
         c.value #>> '{}'
       ))),'çğıöşü','cgiosu'),
       '[^a-z0-9]','','g'
     ) = ANY(ARRAY[
       'incapacitated','unconscious','paralyzed','paralysed',
       'petrified','stunned',
       'etkisiz','bilincsiz','felcli','taslasmis','sersemlemis'
     ])
  ) INTO v_incapacitated;

  IF v_incapacitated THEN
    RETURN v_base_outcome;
  END IF;

  RETURN CASE WHEN p_save_success THEN 'none' ELSE 'half' END;
END;
$fn$;

ALTER FUNCTION gm_combat.evasion_damage_outcome_2014(jsonb,jsonb,text,text,text,boolean)
  OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_combat.evasion_damage_outcome_2014(jsonb,jsonb,text,text,text,boolean)
  FROM PUBLIC,anon,authenticated,service_role;

DO $patch_evasion$
DECLARE
  v_single_definition text;
  v_area_definition text;
  v_old_declaration text;
  v_new_declaration text;
  v_old_target_check text;
  v_new_target_check text;
  v_old_single_outcome text;
  v_new_single_outcome text;
  v_old_area_outcome text;
  v_new_area_outcome text;
  v_pos integer;
BEGIN
  SELECT pg_get_functiondef(
    'public.gm_v5_cast_spell_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,uuid,uuid,jsonb)'::regprocedure
  ) INTO v_single_definition;

  v_old_declaration:=$old$
  v_binding gm_s02.bindings%ROWTYPE;
  v_caster_level integer;
$old$;
  v_new_declaration:=$new$
  v_binding gm_s02.bindings%ROWTYPE;
  v_target_binding gm_s02.bindings%ROWTYPE;
  v_caster_level integer;
$new$;

  v_pos:=position(v_old_declaration IN v_single_definition);
  IF v_pos=0 OR position(v_old_declaration IN substring(v_single_definition FROM v_pos+length(v_old_declaration)))>0 THEN
    RAISE EXCEPTION 'S02_EVASION_SINGLE_OWNER_DECLARATION_PATCH_ANCHOR_INVALID';
  END IF;
  v_single_definition:=replace(v_single_definition,v_old_declaration,v_new_declaration);

  v_old_target_check:=$old$
  IF v_target.actor_id IS NULL OR v_target.actor_type<>'player'
     OR v_caster.actor_id IS NULL OR v_caster.actor_type<>'player'
     OR v_target.state_revision IS DISTINCT FROM v_save.target_state_revision
     OR v_caster.state_revision IS DISTINCT FROM v_save.caster_state_revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_SAVE_CASTER_OR_TARGET_CHANGED');
  END IF;

$old$;
  v_new_target_check:=$new$
  IF v_target.actor_id IS NULL OR v_target.actor_type<>'player'
     OR v_caster.actor_id IS NULL OR v_caster.actor_type<>'player'
     OR v_target.state_revision IS DISTINCT FROM v_save.target_state_revision
     OR v_caster.state_revision IS DISTINCT FROM v_save.caster_state_revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_SAVE_CASTER_OR_TARGET_CHANGED');
  END IF;

  SELECT * INTO v_target_binding
    FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_target_member_id
   FOR SHARE;
  IF NOT FOUND
     OR v_target_binding.revision IS DISTINCT FROM v_save.sheet_revision
     OR v_target_binding.approved_revision IS DISTINCT FROM v_target_binding.revision
     OR v_target.source_revision IS DISTINCT FROM v_target_binding.revision
     OR gm_s02.character_roll_signature(v_target.sheet_snapshot)
          IS DISTINCT FROM gm_s02.character_roll_signature(v_target_binding.approved_sheet) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_SAVE_TARGET_APPROVAL_CHANGED');
  END IF;

$new$;

  v_pos:=position(v_old_target_check IN v_single_definition);
  IF v_pos=0 OR position(v_old_target_check IN substring(v_single_definition FROM v_pos+length(v_old_target_check)))>0 THEN
    RAISE EXCEPTION 'S02_EVASION_SINGLE_OWNER_TARGET_PATCH_ANCHOR_INVALID';
  END IF;
  v_single_definition:=replace(v_single_definition,v_old_target_check,v_new_target_check);

  v_old_single_outcome:=$old$
  v_outcome:=CASE WHEN v_save.success
    THEN v_effect->'save'->>'damage_on_success'
    ELSE v_effect->'save'->>'damage_on_failure' END;
$old$;
  v_new_single_outcome:=$new$
  v_outcome:=gm_combat.evasion_damage_outcome_2014(
    v_target_binding.approved_sheet,v_target.conditions,v_save.ability,
    v_effect->'save'->>'damage_on_success',
    v_effect->'save'->>'damage_on_failure',v_save.success
  );
$new$;

  v_pos:=position(v_old_single_outcome IN v_single_definition);
  IF v_pos=0 OR position(v_old_single_outcome IN substring(v_single_definition FROM v_pos+length(v_old_single_outcome)))>0 THEN
    RAISE EXCEPTION 'S02_EVASION_SINGLE_OWNER_OUTCOME_PATCH_ANCHOR_INVALID';
  END IF;
  v_single_definition:=replace(v_single_definition,v_old_single_outcome,v_new_single_outcome);
  EXECUTE v_single_definition;

  SELECT pg_get_functiondef(
    'public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb)'::regprocedure
  ) INTO v_area_definition;

  v_old_area_outcome:=$old$
    v_outcome:=CASE WHEN v_save.success
      THEN v_effect->'save'->>'damage_on_success'
      ELSE v_effect->'save'->>'damage_on_failure' END;
$old$;
  v_new_area_outcome:=$new$
    v_outcome:=gm_combat.evasion_damage_outcome_2014(
      CASE WHEN v_target.actor_type='player'
        THEN v_target_binding.approved_sheet ELSE v_target.sheet_snapshot END,
      v_target.conditions,v_ability,
      v_effect->'save'->>'damage_on_success',
      v_effect->'save'->>'damage_on_failure',v_save.success
    );
$new$;

  v_pos:=position(v_old_area_outcome IN v_area_definition);
  IF v_pos=0 OR position(v_old_area_outcome IN substring(v_area_definition FROM v_pos+length(v_old_area_outcome)))>0 THEN
    RAISE EXCEPTION 'S02_EVASION_AREA_OWNER_OUTCOME_PATCH_ANCHOR_INVALID';
  END IF;
  v_area_definition:=replace(v_area_definition,v_old_area_outcome,v_new_area_outcome);
  EXECUTE v_area_definition;

  IF position('gm_combat.evasion_damage_outcome_2014' IN pg_get_functiondef(
       'public.gm_v5_cast_spell_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,uuid,uuid,jsonb)'::regprocedure
     ))=0
     OR position('gm_combat.evasion_damage_outcome_2014' IN pg_get_functiondef(
       'public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb)'::regprocedure
     ))=0 THEN
    RAISE EXCEPTION 'S02_EVASION_OWNER_INTEGRATION_PATCH_VERIFY_FAILED';
  END IF;
END;
$patch_evasion$;

COMMIT;
