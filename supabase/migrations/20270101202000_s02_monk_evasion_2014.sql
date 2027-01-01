-- D&D 5e 2014 Monk Evasion (level 7).
-- Applies passively to eligible Dexterity saves in both single-target and area
-- spell-save Combat Owner paths. No action, reaction, or Ki is spent.
BEGIN;

CREATE OR REPLACE FUNCTION gm_combat.monk_evasion_damage_2014(
  p_approved_sheet jsonb,
  p_conditions jsonb,
  p_save_ability text,
  p_damage_on_success text,
  p_damage_on_failure text,
  p_save_success boolean,
  p_damage_total integer,
  p_hit_points integer
) RETURNS jsonb
LANGUAGE plpgsql
IMMUTABLE
SET search_path=pg_catalog
AS $function$
DECLARE
  v_class text;
  v_level integer;
  v_level_text text;
  v_item jsonb;
  v_condition_text text;
  v_condition_key text;
  v_incapacitated boolean:=false;
  v_base_outcome text;
  v_outcome text;
  v_amount integer;
  v_applied boolean:=false;
BEGIN
  IF p_damage_total IS NULL OR p_damage_total<0 OR p_damage_total>100000
     OR p_save_success IS NULL
     OR coalesce(p_damage_on_success,'') NOT IN ('none','half','full')
     OR coalesce(p_damage_on_failure,'') NOT IN ('none','half','full') THEN
    RETURN jsonb_build_object('applied',false,'outcome',coalesce(
      CASE WHEN p_save_success THEN p_damage_on_success ELSE p_damage_on_failure END,'none'),
      'amount',0,'reason','invalid_input');
  END IF;

  v_base_outcome:=CASE WHEN p_save_success
    THEN p_damage_on_success ELSE p_damage_on_failure END;
  v_outcome:=v_base_outcome;
  v_amount:=CASE v_outcome
    WHEN 'none' THEN 0
    WHEN 'half' THEN floor(p_damage_total/2.0)::integer
    WHEN 'full' THEN p_damage_total
    ELSE 0 END;

  v_class:=translate(lower(btrim(coalesce(p_approved_sheet->>'class',''))),
    'çğıöşü','cgiosu');
  v_level_text:=coalesce(p_approved_sheet->>'level','');
  IF v_level_text ~ '^[0-9]{1,2}$' THEN v_level:=v_level_text::integer; END IF;

  IF v_class NOT IN ('monk','kesis','kesish')
     OR v_level IS NULL OR v_level NOT BETWEEN 7 AND 20
     OR gm_combat.normalize_ability_2014(p_save_ability) IS DISTINCT FROM 'dex'
     OR p_damage_on_success IS DISTINCT FROM 'half'
     OR p_hit_points IS NULL OR p_hit_points<=0
     OR p_conditions IS NOT NULL AND jsonb_typeof(p_conditions) IS DISTINCT FROM 'array' THEN
    RETURN jsonb_build_object('applied',false,'outcome',v_outcome,
      'amount',v_amount,'base_outcome',v_base_outcome,'reason','not_eligible');
  END IF;

  FOR v_item IN SELECT value FROM jsonb_array_elements(coalesce(p_conditions,'[]'::jsonb))
  LOOP
    v_condition_text:=CASE
      WHEN jsonb_typeof(v_item)='string' THEN v_item #>> '{}'
      WHEN jsonb_typeof(v_item)='object' THEN coalesce(
        v_item->>'condition_id',v_item->>'conditionId',v_item->>'condition',
        v_item->>'name',v_item->>'label',v_item->>'id',v_item->>'type'
      )
      ELSE NULL
    END;
    v_condition_key:=regexp_replace(
      translate(lower(btrim(coalesce(v_condition_text,''))),'çğıöşü','cgiosu'),
      '[^a-z0-9]','','g'
    );
    IF v_condition_key=ANY(ARRAY[
      'incapacitated','incapacitatedcondition','aciz','acizlik','etkisiz',
      'unconscious','bilincsiz','bilincikapali',
      'paralyzed','paralysed','felcli','felc',
      'petrified','taslasmis','taslasma',
      'stunned','sersemlemis','sersem'
    ]) THEN
      v_incapacitated:=true;
      EXIT;
    END IF;
  END LOOP;

  IF v_incapacitated THEN
    RETURN jsonb_build_object('applied',false,'outcome',v_outcome,
      'amount',v_amount,'base_outcome',v_base_outcome,'reason','incapacitated');
  END IF;

  v_outcome:=CASE WHEN p_save_success THEN 'none' ELSE 'half' END;
  v_amount:=CASE WHEN p_save_success THEN 0 ELSE floor(p_damage_total/2.0)::integer END;
  v_applied:=true;

  RETURN jsonb_build_object(
    'applied',v_applied,
    'outcome',v_outcome,
    'amount',v_amount,
    'base_outcome',v_base_outcome,
    'reason','monk_evasion'
  );
END;
$function$;

ALTER FUNCTION gm_combat.monk_evasion_damage_2014(jsonb,jsonb,text,text,text,boolean,integer,integer)
  OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_combat.monk_evasion_damage_2014(jsonb,jsonb,text,text,text,boolean,integer,integer)
  FROM PUBLIC,anon,authenticated,service_role;

DO $patch_single_owner$
DECLARE
  v_definition text;
  v_anchor text;
  v_replacement text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.gm_v5_cast_spell_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,uuid,uuid,jsonb)'::regprocedure
  );

  v_anchor:=$anchor$
  v_binding gm_s02.bindings%ROWTYPE;
  v_caster_level integer;
$anchor$;
  v_replacement:=$replacement$
  v_binding gm_s02.bindings%ROWTYPE;
  v_target_binding gm_s02.bindings%ROWTYPE;
  v_target_player public.dnd_players%ROWTYPE;
  v_caster_level integer;
$replacement$;
  IF length(v_definition)-length(replace(v_definition,v_anchor,''))<>length(v_anchor) THEN
    RAISE EXCEPTION 'MONK_EVASION_SINGLE_OWNER_DECLARATION_ANCHOR_MISMATCH';
  END IF;
  v_definition:=replace(v_definition,v_anchor,v_replacement);

  v_anchor:=$anchor$
  v_slot_formula text;
BEGIN
$anchor$;
  v_replacement:=$replacement$
  v_slot_formula text;
  v_base_amount integer;
  v_evasion_result jsonb;
  v_resolved_effects jsonb;
BEGIN
$replacement$;
  IF length(v_definition)-length(replace(v_definition,v_anchor,''))<>length(v_anchor) THEN
    RAISE EXCEPTION 'MONK_EVASION_SINGLE_OWNER_RESULT_DECLARATION_ANCHOR_MISMATCH';
  END IF;
  v_definition:=replace(v_definition,v_anchor,v_replacement);

  v_anchor:=$anchor$
  IF v_target.actor_id IS NULL OR v_target.actor_type<>'player'
     OR v_caster.actor_id IS NULL OR v_caster.actor_type<>'player'
     OR v_target.state_revision IS DISTINCT FROM v_save.target_state_revision
     OR v_caster.state_revision IS DISTINCT FROM v_save.caster_state_revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_SAVE_CASTER_OR_TARGET_CHANGED');
  END IF;

$anchor$;
  v_replacement:=$replacement$
  IF v_target.actor_id IS NULL OR v_target.actor_type<>'player'
     OR v_caster.actor_id IS NULL OR v_caster.actor_type<>'player'
     OR v_target.state_revision IS DISTINCT FROM v_save.target_state_revision
     OR v_caster.state_revision IS DISTINCT FROM v_save.caster_state_revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_SAVE_CASTER_OR_TARGET_CHANGED');
  END IF;

  SELECT * INTO v_target_player FROM public.dnd_players
   WHERE id=p_target_member_id AND room_id=p_room_id AND role='player' FOR SHARE;
  SELECT * INTO v_target_binding FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_target_member_id FOR SHARE;
  IF v_target_player.id IS NULL OR v_target_binding.member_id IS NULL
     OR v_target_binding.revision IS DISTINCT FROM v_save.sheet_revision
     OR v_target_binding.approved_revision IS DISTINCT FROM v_target_binding.revision
     OR gm_s02.character_roll_signature(v_target_player.character)
          IS DISTINCT FROM gm_s02.character_roll_signature(v_target_binding.approved_sheet) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SPELL_SAVE_TARGET_APPROVAL_CHANGED');
  END IF;

$replacement$;
  IF length(v_definition)-length(replace(v_definition,v_anchor,''))<>length(v_anchor) THEN
    RAISE EXCEPTION 'MONK_EVASION_SINGLE_OWNER_TARGET_ANCHOR_MISMATCH';
  END IF;
  v_definition:=replace(v_definition,v_anchor,v_replacement);

  v_anchor:=$anchor$
  v_amount:=CASE WHEN coalesce(p_effects->0->>'amount','') ~ '^[0-9]{1,5}$'
    THEN (p_effects->0->>'amount')::integer ELSE -1 END;
  IF p_effects->0->>'effect_id' IS DISTINCT FROM v_save.effect_id
     OR p_effects->0->>'target_actor_id' IS DISTINCT FROM p_target_member_id::text
     OR p_effects->0->>'damage_type' IS DISTINCT FROM v_effect->'damage'->>'type'
     OR v_amount<0 OR v_amount>v_damage.total
     OR (v_outcome='none' AND v_amount<>0)
     OR (v_outcome='full' AND v_amount<>v_damage.total)
     OR (v_outcome='half' AND v_amount<>floor(v_damage.total/2.0)::integer) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_SAVE_RESOLVER_EFFECT_MISMATCH');
  END IF;

  PERFORM set_config('gm_combat.save_receipt_validated','on',true);
$anchor$;
  v_replacement:=$replacement$
  v_amount:=CASE WHEN coalesce(p_effects->0->>'amount','') ~ '^[0-9]{1,5}$'
    THEN (p_effects->0->>'amount')::integer ELSE -1 END;
  v_base_amount:=CASE v_outcome WHEN 'none' THEN 0
    WHEN 'half' THEN floor(v_damage.total/2.0)::integer
    WHEN 'full' THEN v_damage.total ELSE -1 END;
  IF p_effects->0->>'effect_id' IS DISTINCT FROM v_save.effect_id
     OR p_effects->0->>'target_actor_id' IS DISTINCT FROM p_target_member_id::text
     OR p_effects->0->>'damage_type' IS DISTINCT FROM v_effect->'damage'->>'type'
     OR v_amount<0 OR v_amount IS DISTINCT FROM v_base_amount THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','SPELL_SAVE_RESOLVER_EFFECT_MISMATCH');
  END IF;

  v_evasion_result:=gm_combat.monk_evasion_damage_2014(
    v_target_binding.approved_sheet,v_target.conditions,v_save.ability,
    v_effect->'save'->>'damage_on_success',v_effect->'save'->>'damage_on_failure',
    v_save.success,v_damage.total,v_target.hit_points
  );
  IF coalesce((v_evasion_result->>'applied')::boolean,false) THEN
    v_outcome:=v_evasion_result->>'outcome';
    v_amount:=(v_evasion_result->>'amount')::integer;
  END IF;
  v_resolved_effects:=jsonb_set(p_effects,'{0,amount}',to_jsonb(v_amount),false);

  PERFORM set_config('gm_combat.save_receipt_validated','on',true);
$replacement$;
  IF length(v_definition)-length(replace(v_definition,v_anchor,''))<>length(v_anchor) THEN
    RAISE EXCEPTION 'MONK_EVASION_SINGLE_OWNER_OUTCOME_ANCHOR_MISMATCH';
  END IF;
  v_definition:=replace(v_definition,v_anchor,v_replacement);

  v_anchor:=$anchor$
    p_request_digest,p_spell_id,p_slot_level,p_components_validated,'[]'::jsonb,p_effects
$anchor$;
  v_replacement:=$replacement$
    p_request_digest,p_spell_id,p_slot_level,p_components_validated,'[]'::jsonb,v_resolved_effects
$replacement$;
  IF length(v_definition)-length(replace(v_definition,v_anchor,''))<>length(v_anchor) THEN
    RAISE EXCEPTION 'MONK_EVASION_SINGLE_OWNER_EFFECT_ANCHOR_MISMATCH';
  END IF;
  v_definition:=replace(v_definition,v_anchor,v_replacement);

  v_anchor:=$anchor$
    'save_success',v_save.success,'save_damage_outcome',v_outcome
$anchor$;
  v_replacement:=$replacement$
    'save_success',v_save.success,'save_damage_outcome',v_outcome,
    'evasion_applied',coalesce((v_evasion_result->>'applied')::boolean,false),
    'evasion_reason',v_evasion_result->>'reason'
$replacement$;
  IF length(v_definition)-length(replace(v_definition,v_anchor,''))<>length(v_anchor) THEN
    RAISE EXCEPTION 'MONK_EVASION_SINGLE_OWNER_RESPONSE_ANCHOR_MISMATCH';
  END IF;
  v_definition:=replace(v_definition,v_anchor,v_replacement);

  EXECUTE v_definition;
END;
$patch_single_owner$;

DO $patch_area_owner$
DECLARE
  v_definition text;
  v_anchor text;
  v_replacement text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb)'::regprocedure
  );

  v_anchor:=$anchor$
  v_expected_amount integer;
  v_outcome text;
$anchor$;
  v_replacement:=$replacement$
  v_expected_amount integer;
  v_base_expected_amount integer;
  v_outcome text;
  v_evasion_result jsonb;
  v_resolved_effects jsonb:='[]'::jsonb;
  v_evasion_target_ids text[]:=ARRAY[]::text[];
$replacement$;
  IF length(v_definition)-length(replace(v_definition,v_anchor,''))<>length(v_anchor) THEN
    RAISE EXCEPTION 'MONK_EVASION_AREA_OWNER_DECLARATION_ANCHOR_MISMATCH';
  END IF;
  v_definition:=replace(v_definition,v_anchor,v_replacement);

  v_anchor:=$anchor$
    SELECT * INTO v_target FROM gm_combat.combatant_states
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_target_id
     FOR UPDATE;
$anchor$;
  v_replacement:=$replacement$
    v_target_binding:=NULL;
    v_target_player:=NULL;
    SELECT * INTO v_target FROM gm_combat.combatant_states
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_target_id
     FOR UPDATE;
$replacement$;
  IF length(v_definition)-length(replace(v_definition,v_anchor,''))<>length(v_anchor) THEN
    RAISE EXCEPTION 'MONK_EVASION_AREA_OWNER_TARGET_RESET_ANCHOR_MISMATCH';
  END IF;
  v_definition:=replace(v_definition,v_anchor,v_replacement);

  v_anchor:=$anchor$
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

$anchor$;
  v_replacement:=$replacement$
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

    v_base_expected_amount:=v_expected_amount;
    v_evasion_result:=gm_combat.monk_evasion_damage_2014(
      CASE WHEN v_target.actor_type='player' THEN v_target_binding.approved_sheet ELSE NULL END,
      v_target.conditions,v_save.ability,
      v_effect->'save'->>'damage_on_success',v_effect->'save'->>'damage_on_failure',
      v_save.success,v_damage.total,v_target.hit_points
    );
    IF coalesce((v_evasion_result->>'applied')::boolean,false) THEN
      v_outcome:=v_evasion_result->>'outcome';
      v_expected_amount:=(v_evasion_result->>'amount')::integer;
      v_evasion_target_ids:=array_append(v_evasion_target_ids,v_target_id);
    ELSE
      v_expected_amount:=v_base_expected_amount;
    END IF;
    v_resolved_effects:=v_resolved_effects||jsonb_build_array(
      jsonb_set(v_effect_input,'{amount}',to_jsonb(v_expected_amount),false)
    );

$replacement$;
  IF length(v_definition)-length(replace(v_definition,v_anchor,''))<>length(v_anchor) THEN
    RAISE EXCEPTION 'MONK_EVASION_AREA_OWNER_OUTCOME_ANCHOR_MISMATCH';
  END IF;
  v_definition:=replace(v_definition,v_anchor,v_replacement);

  v_anchor:=$anchor$
    p_request_digest,p_spell_id,p_slot_level,p_components_validated,'[]'::jsonb,p_effects
$anchor$;
  v_replacement:=$replacement$
    p_request_digest,p_spell_id,p_slot_level,p_components_validated,'[]'::jsonb,v_resolved_effects
$replacement$;
  IF length(v_definition)-length(replace(v_definition,v_anchor,''))<>length(v_anchor) THEN
    RAISE EXCEPTION 'MONK_EVASION_AREA_OWNER_EFFECT_ANCHOR_MISMATCH';
  END IF;
  v_definition:=replace(v_definition,v_anchor,v_replacement);

  v_anchor:=$anchor$
    'replayed',false);
$anchor$;
  v_replacement:=$replacement$
    'replayed',false,'evasion_target_actor_ids',to_jsonb(v_evasion_target_ids),
    'evasion_applied',cardinality(v_evasion_target_ids)>0);
$replacement$;
  IF length(v_definition)-length(replace(v_definition,v_anchor,''))<>length(v_anchor) THEN
    RAISE EXCEPTION 'MONK_EVASION_AREA_OWNER_RESPONSE_ANCHOR_MISMATCH';
  END IF;
  v_definition:=replace(v_definition,v_anchor,v_replacement);

  EXECUTE v_definition;
END;
$patch_area_owner$;

NOTIFY pgrst,'reload schema';
COMMIT;
