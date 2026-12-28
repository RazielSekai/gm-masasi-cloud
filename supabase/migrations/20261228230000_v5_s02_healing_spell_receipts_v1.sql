-- V5 2014 healing spells: S-02 server rolls, target proof and atomic HP/death-save lifecycle.
-- Visibility is GM-attested; grid distance does not compute wall/line-of-sight obstruction.
BEGIN;
-- Function-body patches below are deliberately guarded: migration must fail closed
-- if the upstream function source changed or an expected anchor is not unique.
CREATE TEMP TABLE _gm_v5_healing_patch_session (id boolean) ON COMMIT DROP;
CREATE OR REPLACE FUNCTION pg_temp.gm_v5_healing_replace_expected(
 p_source text,p_old text,p_new text,p_expected_count integer DEFAULT 1
) RETURNS text
LANGUAGE plpgsql
AS $guard$
DECLARE v_count integer;
BEGIN
 IF p_old IS NULL OR p_old='' THEN
   RAISE EXCEPTION 'V5_HEALING_PATCH_EMPTY_SOURCE_ANCHOR';
 END IF;
 v_count:=(length(p_source)-length(replace(p_source,p_old,''))) / length(p_old);
 IF p_expected_count<1 OR v_count<>p_expected_count THEN
   RAISE EXCEPTION 'V5_HEALING_PATCH_SOURCE_ANCHOR_MISMATCH: expected % occurrence(s), found %: %',
     p_expected_count,v_count,left(p_old,160);
 END IF;
 RETURN replace(p_source,p_old,p_new);
END;
$guard$;
ALTER TABLE gm_s02.roll_requests DROP CONSTRAINT IF EXISTS roll_requests_request_kind_check;
ALTER TABLE gm_s02.roll_requests ADD CONSTRAINT roll_requests_request_kind_check
 CHECK(request_kind IN ('check','initiative','attack','spell_attack','spell_healing'));

CREATE OR REPLACE FUNCTION public.s02_roll_gm_spell_healing_v1(
 p_code text,p_invite text,p_marker_index integer DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
 v_room public.dnd_rooms%ROWTYPE; v_member uuid; v_msg public.dnd_messages%ROWTYPE;
 v_binding gm_s02.bindings%ROWTYPE; v_enc gm_combat.encounters%ROWTYPE;
 v_caster gm_combat.combatant_states%ROWTYPE; v_target gm_combat.combatant_states%ROWTYPE;
 v_turn gm_combat.turn_economy%ROWTYPE; v_spell gm_combat.spell_catalog_v1%ROWTYPE;
 v_m text[]; v_ord bigint; v_idx integer:=-1; v_target_id text; v_spell_id text;
 v_effect_id text; v_slot integer; v_visible boolean; v_sheet jsonb; v_sc jsonb;
 v_class text; v_subclass text; v_ability text; v_score integer; v_mod integer; v_level integer;
 v_recipe jsonb; v_formula text; v_upcast text; v_dm text[]; v_um text[];
 v_dice_count integer; v_sides integer; v_extra integer:=0; v_dice jsonb:='[]'::jsonb;
 v_sum integer:=0; v_die integer; v_i integer; v_total integer:=0;
 v_target_kind text; v_distance jsonb; v_feet integer:=0; v_scene_rev bigint;
 v_range_kind text; v_range_ft integer; v_action uuid; v_permit uuid; v_receipt uuid;
 v_result jsonb; v_output jsonb; v_text text; v_hash text;
BEGIN
 IF p_marker_index IS NOT NULL AND p_marker_index<0 THEN RAISE EXCEPTION 'S02_SPELL_HEALING_MARKER_INDEX_INVALID'; END IF;
 SELECT * INTO v_room FROM public.dnd_rooms
  WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite) FOR SHARE;
 IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
 v_member:=gm_s02.member(v_room.id);
 SELECT * INTO v_msg FROM public.dnd_messages
  WHERE room_id=v_room.id AND kind='gm' ORDER BY id DESC LIMIT 1 FOR UPDATE;
 IF v_msg.id IS NULL OR v_msg.turn_no<>v_room.turn_no-1 THEN
  RAISE EXCEPTION 'S02_CURRENT_GM_SPELL_HEALING_MARKER_REQUIRED';
 END IF;
 FOR v_m,v_ord IN
  SELECT captures,ordinality FROM regexp_matches(v_msg.content,
   '\[\[BUYU_HEAL:([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}):((npc:[a-z0-9][a-z0-9_-]{1,78})|([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})):([a-z0-9_]{1,100}):([a-z0-9_]{1,120}):([0-9]):(0|1)\]\]','gi')
   WITH ORDINALITY AS x(captures,ordinality) ORDER BY ordinality
 LOOP
  IF v_m[1]::uuid<>v_member THEN CONTINUE; END IF;
  IF p_marker_index IS NOT NULL AND (v_ord-1)::integer<>p_marker_index THEN CONTINUE; END IF;
  v_idx:=(v_ord-1)::integer; v_target_id:=v_m[2]; v_spell_id:=lower(v_m[5]);
  v_effect_id:=lower(v_m[6]); v_slot:=v_m[7]::integer; v_visible:=v_m[8]='1'; EXIT;
 END LOOP;
 IF v_idx<0 THEN RAISE EXCEPTION 'S02_NO_VALID_GM_SPELL_HEALING_MARKER'; END IF;
 IF NOT v_visible THEN RAISE EXCEPTION 'S02_HEALING_TARGET_NOT_GM_CONFIRMED_VISIBLE'; END IF;
 SELECT rpc_result INTO v_result FROM gm_s02.roll_requests
  WHERE room_id=v_room.id AND member_id=v_member AND gm_message_id=v_msg.id
    AND request_kind='spell_healing' AND marker_index=v_idx FOR UPDATE;
 IF FOUND THEN RETURN v_result; END IF;

 SELECT * INTO v_binding FROM gm_s02.bindings
  WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
 IF NOT FOUND OR v_binding.approved_sheet IS NULL
    OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
  RAISE EXCEPTION 'S02_CURRENT_GM_APPROVED_SHEET_REQUIRED';
 END IF;
 v_sheet:=v_binding.approved_sheet;
 IF jsonb_typeof(v_sheet->'abilityScores') IS DISTINCT FROM 'object'
    OR coalesce(v_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_APPROVED_SHEET_INVALID';
 END IF;
 v_level:=(v_sheet->>'level')::integer;
 IF v_level NOT BETWEEN 1 AND 20 THEN RAISE EXCEPTION 'S02_SPELL_HEALING_LEVEL_INVALID'; END IF;

 SELECT * INTO v_spell FROM gm_combat.spell_catalog_v1
  WHERE spell_id=v_spell_id AND status='verified' AND ruleset='dnd5e-2014' FOR SHARE;
 IF NOT FOUND OR v_spell.spell_level<1 OR v_slot NOT BETWEEN v_spell.spell_level AND 9 THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_VERIFIED_SPELL_OR_SLOT_INVALID';
 END IF;
 IF v_spell.casting_time_kind NOT IN ('action','bonus_action') THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_CASTING_TIME_UNSUPPORTED';
 END IF;
 v_sc:=coalesce(v_sheet->'spellcasting','{}'::jsonb);
 IF NOT (coalesce(v_sc->'known','[]'::jsonb) ? v_spell_id
     OR coalesce(v_sc->'prepared','[]'::jsonb) ? v_spell_id
     OR coalesce(v_sc->'bonusPrepared','[]'::jsonb) ? v_spell_id
     OR coalesce(v_sc->'magicalSecrets','[]'::jsonb) ? v_spell_id) THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_SPELL_NOT_KNOWN_OR_PREPARED';
 END IF;
 SELECT value INTO v_recipe FROM jsonb_array_elements(v_spell.effect_recipes)
  WHERE value->>'effect_id'=v_effect_id AND value->>'kind'='healing'
    AND value->'trigger'->>'event_type'='spell_cast' LIMIT 1;
 IF v_recipe IS NULL OR v_recipe->'trigger'->>'actor_role'<>'caster'
    OR v_recipe->'target'->>'entity_type'<>'creature'
    OR v_recipe->'target'->>'role'<>'selected_target'
    OR coalesce(v_recipe->'target'->'count'->>'minimum','')<>'1'
    OR coalesce(v_recipe->'target'->'count'->>'maximum','')<>'1'
    OR jsonb_typeof(v_recipe->'details') IS DISTINCT FROM 'object' THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_RECIPE_UNSUPPORTED';
 END IF;

 v_formula:=v_recipe->'details'->>'healing_dice';
 v_dm:=regexp_match(v_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');
 IF v_dm IS NULL THEN RAISE EXCEPTION 'S02_SPELL_HEALING_FORMULA_UNSUPPORTED'; END IF;
 v_dice_count:=v_dm[1]::integer; v_sides:=v_dm[2]::integer;
 IF v_slot>v_spell.spell_level THEN
  v_upcast:=coalesce(v_recipe->'details'->>'additional_healing_dice_per_slot_level_above_1',
                     v_recipe->'details'->>'upcast_dice_per_slot_level');
  v_um:=regexp_match(v_upcast,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');
  IF v_um IS NULL OR v_um[2]::integer<>v_sides THEN RAISE EXCEPTION 'S02_SPELL_HEALING_UPCAST_UNSUPPORTED'; END IF;
  v_extra:=(v_slot-v_spell.spell_level)*v_um[1]::integer; v_dice_count:=v_dice_count+v_extra;
 END IF;
 IF v_dice_count NOT BETWEEN 1 AND 30 THEN RAISE EXCEPTION 'S02_SPELL_HEALING_DICE_LIMIT'; END IF;

 v_class:=coalesce(v_sheet->>'class',''); v_subclass:=lower(coalesce(v_sheet->>'subclass',''));
 v_ability:=lower(coalesce(nullif(v_sc->>'castingAbility',''),
  CASE v_class WHEN 'Bard' THEN 'cha' WHEN 'Cleric' THEN 'wis' WHEN 'Druid' THEN 'wis'
   WHEN 'Paladin' THEN 'cha' WHEN 'Ranger' THEN 'wis' WHEN 'Sorcerer' THEN 'cha'
   WHEN 'Warlock' THEN 'cha' WHEN 'Wizard' THEN 'int'
   WHEN 'Fighter' THEN CASE WHEN v_subclass='eldritch_knight' THEN 'int' ELSE NULL END
   WHEN 'Rogue' THEN CASE WHEN v_subclass='arcane_trickster' THEN 'int' ELSE NULL END ELSE NULL END));
 IF v_ability IS NULL OR v_ability NOT IN ('str','dex','con','int','wis','cha')
    OR coalesce(v_sheet->'abilityScores'->>v_ability,'') !~ '^[0-9]{1,2}$' THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_ABILITY_UNAVAILABLE';
 END IF;
 v_score:=(v_sheet->'abilityScores'->>v_ability)::integer;
 IF v_score NOT BETWEEN 3 AND 30 THEN RAISE EXCEPTION 'S02_SPELL_HEALING_ABILITY_SCORE_INVALID'; END IF;
 v_mod:=floor((v_score-10)::numeric/2)::integer;

 SELECT * INTO v_enc FROM gm_combat.encounters
  WHERE room_id=v_room.id AND status='active' AND initiative_state->>'status'='active'
  ORDER BY updated_at DESC LIMIT 1 FOR UPDATE;
 IF NOT FOUND OR v_enc.initiative_state->>'current_actor_id'<>v_member::text THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_CURRENT_TURN_REQUIRED';
 END IF;
 SELECT * INTO v_turn FROM gm_combat.turn_economy
  WHERE room_id=v_room.id AND encounter_id=v_enc.encounter_id AND actor_id=v_member::text FOR UPDATE;
 IF NOT FOUND OR (v_spell.casting_time_kind='action' AND v_turn.action_used)
    OR (v_spell.casting_time_kind='bonus_action' AND (v_turn.bonus_action_used OR v_turn.action_spell_cast OR v_turn.leveled_spell_cast)) THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_ACTION_ECONOMY_UNAVAILABLE';
 END IF;
 SELECT * INTO v_caster FROM gm_combat.combatant_states
  WHERE room_id=v_room.id AND encounter_id=v_enc.encounter_id AND actor_id=v_member::text FOR UPDATE;
 IF NOT FOUND OR v_caster.actor_type<>'player' OR v_caster.hit_points<=0
    OR EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(v_caster.conditions,'[]'::jsonb)) c(value)
      WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
       IN ('unconscious','incapacitated','paralyzed','petrified','stunned')) THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_CASTER_UNABLE_TO_CAST';
 END IF;
 SELECT * INTO v_target FROM gm_combat.combatant_states
  WHERE room_id=v_room.id AND encounter_id=v_enc.encounter_id AND actor_id=v_target_id FOR SHARE;
 IF NOT FOUND OR v_target.actor_type NOT IN ('player','npc') THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_TARGET_NOT_IN_ENCOUNTER';
 END IF;
 v_target_kind:=lower(coalesce(v_target.sheet_snapshot #>> '{statBlock,creatureType}',
  v_target.sheet_snapshot->>'creatureType',v_target.sheet_snapshot->>'type',
  v_target.resource_snapshot->>'creatureType',v_target.resource_snapshot->>'type',''));
 IF v_spell_id IN ('healing_word','cure_wounds') AND v_target_kind ~ '(undead|construct)' THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_TARGET_IMMUNE_TYPE';
 END IF;
 IF v_target_id=v_member::text THEN
  v_feet:=0; v_scene_rev:=NULL;
 ELSE
  v_distance:=public.s02_scene_grid_distance_v1(v_room.room_code,v_room.invite_key,v_room.gm_key,
    v_member::text,v_target_id);
  IF v_distance->>'status'<>'ok' THEN
   RAISE EXCEPTION 'S02_SPELL_HEALING_SCENE_DISTANCE_UNAVAILABLE: %',v_distance->>'status';
  END IF;
  v_feet:=(v_distance->>'distance_feet')::integer;
  v_scene_rev:=(v_distance->>'scene_revision')::bigint;
 END IF;
 v_range_kind:=coalesce(v_recipe->'target'->'range'->>'kind','');
 IF v_range_kind='touch' THEN v_range_ft:=5;
 ELSIF v_range_kind='point' AND coalesce(v_recipe->'target'->'range'->>'distance','') ~ '^[0-9]+$'
  THEN v_range_ft:=(v_recipe->'target'->'range'->>'distance')::integer;
 ELSE RAISE EXCEPTION 'S02_SPELL_HEALING_RANGE_UNSUPPORTED'; END IF;
 IF v_feet>v_range_ft THEN RAISE EXCEPTION 'S02_SPELL_HEALING_TARGET_OUT_OF_RANGE'; END IF;

 FOR v_i IN 1..v_dice_count LOOP
  v_die:=1+floor(random()*v_sides)::integer; v_sum:=v_sum+v_die; v_dice:=v_dice||jsonb_build_array(v_die);
 END LOOP;
 v_total:=greatest(0,v_sum+v_mod);
 v_action:=gen_random_uuid(); v_permit:=gen_random_uuid();
 v_hash:=encode(sha256(convert_to(v_msg.id::text||'|'||v_idx::text||'|'||v_member::text||'|'||
  v_target_id||'|'||v_spell_id||'|'||v_effect_id||'|'||v_slot::text||'|'||
  v_binding.revision::text||'|'||v_target.state_revision::text,'UTF8')),'hex');
 INSERT INTO gm_s02.permits(id,room_id,member_id,action_id,turn_no,ability,skill,mode,
  expires_at,content_hash,sheet_revision)
 VALUES(v_permit,v_room.id,v_member,v_action,v_room.turn_no,v_ability,NULL,'normal',
  now()+interval '5 minutes',v_hash,v_binding.revision);
 v_receipt:=gen_random_uuid();
 v_result:=jsonb_build_object('receipt_id',v_receipt,'action_id',v_action,'permit_id',v_permit,
  'request_kind','spell_healing',
  'result',jsonb_build_object('roll_kind','spell_healing','spell_id',v_spell_id,'effect_id',v_effect_id,
   'slot_level',v_slot,'healing_dice_formula',v_formula,'healing_dice',v_dice,
   'healing_dice_total',v_sum,'healing_modifier',v_mod,'healing_total',v_total,'ability',v_ability,
   'target_actor_id',v_target_id,'target_state_revision',v_target.state_revision,
   'encounter_id',v_enc.encounter_id,'encounter_revision',v_enc.revision,
   'sheet_revision',v_binding.revision,'turn_no',v_room.turn_no,'distance_feet',v_feet,
   'scene_revision',v_scene_rev,'visible',true,'visibility','gm_attested'));
 INSERT INTO gm_s02.receipts(id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at)
 VALUES(v_receipt,v_permit,v_room.id,v_member,v_action,v_room.turn_no,v_result->'result',now()+interval '1 year',now());
 v_text:=format('Şifa büyüsü · %s · Zarlar [%s] + %s = %s HP · S-02 makbuzu: %s',v_spell.name_tr,
  array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_dice)),', '),
  CASE WHEN v_mod>=0 THEN '+' ELSE '−' END||abs(v_mod),v_total,v_receipt::text);
 INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
 VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_text,'party');
 v_output:=v_result||jsonb_build_object('request_kind','spell_healing','gm_message_id',v_msg.id,
  'marker_index',v_idx,'roll_message',v_text);
 INSERT INTO gm_s02.roll_requests(room_id,member_id,gm_message_id,request_kind,marker_index,permit_id,rpc_result)
 VALUES(v_room.id,v_member,v_msg.id,'spell_healing',v_idx,v_permit,v_output);
 RETURN v_output;
END;
$fn$;
REVOKE ALL ON FUNCTION public.s02_roll_gm_spell_healing_v1(text,text,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_spell_healing_v1(text,text,integer) TO authenticated;

DO $healing_patch$
DECLARE v_def text; v_start integer; v_stop integer; v_loop text := '  FOR v_effect_input IN SELECT value FROM jsonb_array_elements(p_effects)
  LOOP
    IF jsonb_typeof(v_effect_input) IS DISTINCT FROM ''object''
       OR NOT (v_effect_input ?& ARRAY[''effect_id'',''target_actor_id'',''amount''])
       OR coalesce(v_effect_input->>''amount'','''') !~ ''^[0-9]{1,5}$''
       OR (v_effect_input->>''amount'')::integer>99999 THEN
      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',''error_code'',''SPELL_EFFECT_DRAFT_INVALID'');
    END IF;
    v_effect_id:=v_effect_input->>''effect_id''; v_target_id:=v_effect_input->>''target_actor_id'';
    v_amount:=(v_effect_input->>''amount'')::integer;
    IF v_target_id IS NULL OR length(v_target_id) NOT BETWEEN 1 AND 100 THEN
      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',''error_code'',''SPELL_EFFECT_TARGET_INVALID'');
    END IF;
    SELECT value INTO v_recipe FROM jsonb_array_elements(v_spell.effect_recipes) WHERE value->>''effect_id''=v_effect_id;
    IF v_recipe IS NULL OR v_effect_id=ANY(v_seen_effect_ids) THEN
      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',''error_code'',''SPELL_EFFECT_RECIPE_OR_ID_INVALID'');
    END IF;
    IF v_recipe->>''kind''=''healing'' THEN
      IF (SELECT count(*) FROM jsonb_object_keys(v_effect_input))<>3
         OR v_recipe->''trigger''->>''event_type''<>''spell_cast''
         OR v_recipe->''target''->>''entity_type''<>''creature''
         OR v_recipe->''target''->>''role''<>''selected_target''
         OR coalesce(v_recipe->''target''->''count''->>''minimum'','''')<>''1''
         OR coalesce(v_recipe->''target''->''count''->>''maximum'','''')<>''1''
         OR jsonb_array_length(p_attack_results)<>0 THEN
        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''unsupported'',''error_code'',''SPELL_HEALING_EFFECT_INPUT_UNSUPPORTED'');
      END IF;
      SELECT * INTO v_target_state FROM gm_combat.combatant_states
       WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_target_id FOR SHARE;
      IF NOT FOUND OR v_target_state.actor_type NOT IN (''player'',''npc'') THEN
        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',''error_code'',''SPELL_HEALING_TARGET_NOT_IN_ENCOUNTER'');
      END IF;
      IF p_spell_id IN (''healing_word'',''cure_wounds'') AND lower(coalesce(v_target_state.sheet_snapshot #>> ''{statBlock,creatureType}'',
         v_target_state.sheet_snapshot->>''creatureType'',v_target_state.sheet_snapshot->>''type'',
         v_target_state.resource_snapshot->>''creatureType'',v_target_state.resource_snapshot->>''type'','''')) ~ ''(undead|construct)'' THEN
        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',''error_code'',''S02_SPELL_HEALING_TARGET_IMMUNE_TYPE'');
      END IF;
      v_seen_effect_ids:=array_append(v_seen_effect_ids,v_effect_id);
      v_child_effects:=v_child_effects||jsonb_build_array(jsonb_build_object(
        ''type'',''healing'',''target_actor_id'',v_target_id,''source_actor_id'',p_caster_member_id::text,''amount'',v_amount));
      v_effect_results:=v_effect_results||jsonb_build_array(jsonb_build_object(
        ''effect_id'',v_effect_id,''target_actor_id'',v_target_id,''amount'',v_amount,''effect_kind'',''healing''));
    ELSE
      IF (SELECT count(*) FROM jsonb_object_keys(v_effect_input)) NOT BETWEEN 4 AND 5
         OR NOT (v_effect_input ? ''damage_type'')
         OR coalesce(v_effect_input->>''damage_type'','''') !~ ''^[a-z_]{1,24}$'' THEN
        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',''error_code'',''SPELL_DAMAGE_EFFECT_DRAFT_INVALID'');
      END IF;
      v_damage_type:=lower(v_effect_input->>''damage_type'');
      IF v_recipe->>''kind'' NOT IN (''damage'',''attack'') OR v_recipe->''damage'' IS NULL
         OR v_recipe->''damage''=''null''::jsonb OR lower(coalesce(v_recipe->''damage''->>''type'',''''))<>v_damage_type
         OR coalesce(v_recipe->''target''->>''entity_type'','''')<>''creature''
         OR (v_recipe->''save'' IS NOT NULL AND v_recipe->''save''<>''null''::jsonb)
         OR (v_recipe->''target''->''area'' IS NOT NULL AND v_recipe->''target''->''area''<>''null''::jsonb) THEN
        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''unsupported'',''error_code'',''SPELL_DAMAGE_EFFECT_NOT_SUPPORTED'');
      END IF;
      v_trigger:=v_recipe->''trigger'';
      IF v_trigger->>''event_type''=''attack_resolved'' THEN
        IF v_recipe->>''kind''<>''damage'' OR v_recipe->''target''->>''role''<>''original_target''
           OR v_trigger->>''actor_role''<>''attacker'' OR v_trigger->>''activation''<>''automatic''
           OR v_trigger->''conditions''->>''attack_outcome''<>''hit''
           OR coalesce((v_trigger->>''consume_on_trigger'')::boolean,false) IS DISTINCT FROM true
           OR NOT (v_effect_input ? ''attack_instance_id'') THEN
          RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''unsupported'',''error_code'',''SPELL_ATTACK_FOLLOWUP_RECIPE_UNSUPPORTED'');
        END IF;
        v_attack_instance_id:=v_effect_input->>''attack_instance_id'';
        SELECT value INTO v_attack_match FROM jsonb_array_elements(v_normalized_attacks)
         WHERE value->>''attack_instance_id''=v_attack_instance_id AND value->>''target_actor_id''=v_target_id
           AND value->>''effect_id''=v_trigger->>''armed_by_effect_id'' AND value->>''outcome''=''hit'';
        IF v_attack_match IS NULL THEN
          RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',''error_code'',''SPELL_DAMAGE_WITHOUT_VERIFIED_HIT'');
        END IF;
      ELSIF v_trigger->>''event_type''=''spell_cast'' THEN
        IF v_recipe->''target''->>''role''<>''selected_target''
           OR coalesce(v_recipe->''target''->''count''->>''minimum'',''0'')<>''1''
           OR coalesce(v_recipe->''target''->''count''->>''maximum'',''0'')<>''1'' THEN
          RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''unsupported'',''error_code'',''SPELL_DIRECT_DAMAGE_TARGET_UNSUPPORTED'');
        END IF;
        v_attack_instance_id:=NULL;
        IF v_recipe->>''kind''=''attack'' THEN
          SELECT value INTO v_attack_match FROM jsonb_array_elements(v_normalized_attacks)
           WHERE value->>''effect_id''=v_effect_id AND value->>''target_actor_id''=v_target_id AND value->>''outcome''=''hit'';
          IF v_attack_match IS NULL OR v_attack_match->>''attack_instance_id'' IS DISTINCT FROM v_effect_input->>''attack_instance_id'' THEN
            RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',''error_code'',''SPELL_DAMAGE_WITHOUT_VERIFIED_HIT'');
          END IF;
          v_attack_instance_id:=v_effect_input->>''attack_instance_id'';
        END IF;
      ELSE
        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''unsupported'',''error_code'',''SPELL_DAMAGE_TRIGGER_UNSUPPORTED'');
      END IF;
      v_seen_effect_ids:=array_append(v_seen_effect_ids,v_effect_id);
      v_child_effects:=v_child_effects||jsonb_build_array(jsonb_build_object(
        ''type'',''damage'',''target_actor_id'',v_target_id,''source_actor_id'',p_caster_member_id::text,
        ''amount'',v_amount,''damage_type'',v_damage_type,''magical'',true));
      v_effect_results:=v_effect_results||jsonb_build_array(jsonb_build_object(
        ''effect_id'',v_effect_id,''target_actor_id'',v_target_id,''amount'',v_amount,
        ''damage_type'',v_damage_type,''attack_instance_id'',v_attack_instance_id));
    END IF;
  END LOOP;

';
BEGIN
 v_def:=pg_get_functiondef('public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb)'::regprocedure);
 v_def:=pg_temp.gm_v5_healing_replace_expected(v_def,$old$IF coalesce(v_recipe->>'kind','') NOT IN ('attack','damage')$old$,$new$IF coalesce(v_recipe->>'kind','') NOT IN ('attack','damage','healing')$new$,2);
 v_def:=pg_temp.gm_v5_healing_replace_expected(v_def,$old$OR (v_recipe->'details' IS NOT NULL AND v_recipe->'details'<>'null'::jsonb
          AND v_recipe->'details'<>'{}'::jsonb)$old$,
  $new$OR (v_recipe->>'kind'<>'healing' AND v_recipe->'details' IS NOT NULL
          AND v_recipe->'details'<>'null'::jsonb AND v_recipe->'details'<>'{}'::jsonb)$new$);
 v_def:=pg_temp.gm_v5_healing_replace_expected(v_def,
  $old$    IF v_recipe->>'kind'='damage' AND v_recipe->'trigger'->>'event_type' NOT IN ('spell_cast','attack_resolved') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_DAMAGE_TRIGGER_UNSUPPORTED','effect_id',v_recipe->>'effect_id');
    END IF;$old$,
  $new$    IF v_recipe->>'kind'='damage' AND v_recipe->'trigger'->>'event_type' NOT IN ('spell_cast','attack_resolved') THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_DAMAGE_TRIGGER_UNSUPPORTED','effect_id',v_recipe->>'effect_id');
    END IF;
    IF v_recipe->>'kind'='healing' AND (
      v_recipe->'trigger'->>'event_type'<>'spell_cast' OR v_recipe->'trigger'->>'actor_role'<>'caster'
      OR v_recipe->'target'->>'entity_type'<>'creature' OR v_recipe->'target'->>'role'<>'selected_target'
      OR coalesce(v_recipe->'target'->'count'->>'minimum','')<>'1'
      OR coalesce(v_recipe->'target'->'count'->>'maximum','')<>'1'
      OR jsonb_typeof(v_recipe->'details') IS DISTINCT FROM 'object'
      OR coalesce(v_recipe->'details'->>'healing_dice','') !~ '^[1-9][0-9]?d(4|6|8|10|12|20)$'
      OR (coalesce(v_recipe->'details'->>'healing_modifier_source','')<>'caster_spellcasting_ability_modifier'
          AND coalesce((v_recipe->'details'->>'adds_spellcasting_ability_modifier')::boolean,false) IS DISTINCT FROM true)
      OR coalesce(v_recipe->'target'->'range'->>'kind','') NOT IN ('touch','point')
    ) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
        'error_code','SPELL_HEALING_RECIPE_UNSUPPORTED','effect_id',v_recipe->>'effect_id');
    END IF;$new$);
 v_start:=position('  FOR v_effect_input IN SELECT value FROM jsonb_array_elements(p_effects)' in v_def);
 v_stop:=position('  -- Every effect must have an implemented handler;' in v_def);
 IF v_start=0 OR v_stop=0 OR v_stop<=v_start THEN RAISE EXCEPTION 'HEALING_CAST_EFFECT_LOOP_MARKER_MISSING'; END IF;
 v_def:=substring(v_def from 1 for v_start-1)||v_loop||substring(v_def from v_stop);
 v_def:=pg_temp.gm_v5_healing_replace_expected(v_def,$old$IF coalesce(v_recipe->>'kind','') NOT IN ('attack','damage') THEN$old$,
  $new$IF coalesce(v_recipe->>'kind','') NOT IN ('attack','damage','healing') THEN$new$);
 v_def:=pg_temp.gm_v5_healing_replace_expected(v_def,
  $old$    IF v_recipe->>'kind'='damage' AND v_recipe->'trigger'->>'event_type'='spell_cast'
       AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v_effect_results) x(value)
         WHERE x.value->>'effect_id'=v_recipe->>'effect_id') THEN$old$,
  $new$    IF v_recipe->>'kind' IN ('damage','healing') AND v_recipe->'trigger'->>'event_type'='spell_cast'
       AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v_effect_results) x(value)
         WHERE x.value->>'effect_id'=v_recipe->>'effect_id') THEN$new$);
 IF position('SPELL_HEALING_RECIPE_UNSUPPORTED' in v_def)=0 OR position('''healing''' in v_def)=0 THEN
  RAISE EXCEPTION 'HEALING_CAST_PATCH_INCOMPLETE';
 END IF;
 EXECUTE v_def;
END;
$healing_patch$;

DO $owner_healing_patch$
DECLARE v_def text; v_start integer; v_stop integer; v_owner text := '  IF v_roll->>''roll_kind''=''spell_healing'' THEN
    IF jsonb_typeof(p_attack_results) IS DISTINCT FROM ''array'' OR jsonb_array_length(p_attack_results)<>0
       OR jsonb_typeof(p_effects) IS DISTINCT FROM ''array'' OR jsonb_array_length(p_effects)<>0 THEN
      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',''error_code'',''S02_SPELL_HEALING_CLIENT_EFFECTS_FORBIDDEN'');
    END IF;
    SELECT value INTO v_healing_recipe FROM jsonb_array_elements(v_spell.effect_recipes)
     WHERE value->>''effect_id''=v_roll->>''effect_id'' AND value->>''kind''=''healing''
       AND value->''trigger''->>''event_type''=''spell_cast'' LIMIT 1;
    IF v_healing_recipe IS NULL OR v_healing_recipe->''target''->>''entity_type''<>''creature''
       OR v_healing_recipe->''target''->>''role''<>''selected_target''
       OR jsonb_typeof(v_healing_recipe->''details'') IS DISTINCT FROM ''object'' THEN
      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',''error_code'',''S02_SPELL_HEALING_RECIPE_MISMATCH'');
    END IF;
    v_target_id:=v_roll->>''target_actor_id'';
    SELECT * INTO v_target_state FROM gm_combat.combatant_states
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_target_id FOR UPDATE;
    IF NOT FOUND OR v_target_state.actor_type NOT IN (''player'',''npc'')
       OR v_target_state.state_revision IS DISTINCT FROM (v_roll->>''target_state_revision'')::bigint THEN
      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',''error_code'',''S02_SPELL_HEALING_TARGET_REVISION_CHANGED'');
    END IF;
    IF coalesce(v_roll->>''visibility'','''')<>''gm_attested''
       OR coalesce((v_roll->>''visible'')::boolean,false) IS DISTINCT FROM true THEN
      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',''error_code'',''S02_SPELL_HEALING_VISIBILITY_UNCONFIRMED'');
    END IF;
    IF v_target_id=p_caster_member_id::text THEN
      IF coalesce(v_roll->>''distance_feet'','''')<>''0''
         OR (v_roll->''scene_revision'' IS NOT NULL AND v_roll->''scene_revision''<>''null''::jsonb) THEN
        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',''error_code'',''S02_SPELL_HEALING_SELF_RANGE_INVALID'');
      END IF;
    ELSE
      SELECT revision INTO v_scene_revision FROM gm_scene.room_scenes WHERE room_id=p_room_id;
      IF NOT FOUND OR v_scene_revision IS DISTINCT FROM (v_roll->>''scene_revision'')::bigint THEN
        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',''error_code'',''S02_SPELL_HEALING_SCENE_REVISION_CHANGED'');
      END IF;
    END IF;
    v_target_kind:=lower(coalesce(v_target_state.sheet_snapshot #>> ''{statBlock,creatureType}'',
      v_target_state.sheet_snapshot->>''creatureType'',v_target_state.sheet_snapshot->>''type'',
      v_target_state.resource_snapshot->>''creatureType'',v_target_state.resource_snapshot->>''type'',''''));
    IF p_spell_id IN (''healing_word'',''cure_wounds'') AND v_target_kind ~ ''(undead|construct)'' THEN
      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',''error_code'',''S02_SPELL_HEALING_TARGET_IMMUNE_TYPE'');
    END IF;
    IF coalesce(v_roll->>''distance_feet'','''') !~ ''^[0-9]{1,4}$'' THEN
      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',''error_code'',''S02_SPELL_HEALING_DISTANCE_INVALID'');
    END IF;
    IF v_healing_recipe->''target''->''range''->>''kind''=''touch'' THEN
      IF (v_roll->>''distance_feet'')::integer>5 THEN
        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',''error_code'',''S02_CURE_WOUNDS_TARGET_OUT_OF_TOUCH_RANGE'');
      END IF;
    ELSIF v_healing_recipe->''target''->''range''->>''kind''=''point'' THEN
      IF (v_roll->>''distance_feet'')::integer>(v_healing_recipe->''target''->''range''->>''distance'')::integer THEN
        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',''error_code'',''S02_HEALING_WORD_TARGET_OUT_OF_RANGE'');
      END IF;
    ELSE
      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''unsupported'',''error_code'',''S02_SPELL_HEALING_RANGE_UNSUPPORTED'');
    END IF;
    v_healing_formula:=v_healing_recipe->''details''->>''healing_dice'';
    IF v_roll->>''healing_dice_formula'' IS DISTINCT FROM v_healing_formula THEN
      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',''error_code'',''S02_SPELL_HEALING_FORMULA_MISMATCH'');
    END IF;
    v_healing_formula_match:=regexp_match(v_healing_formula,''^([1-9][0-9]?)d(4|6|8|10|12|20)$'');
    IF v_healing_formula_match IS NULL THEN
      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''unsupported'',''error_code'',''S02_SPELL_HEALING_FORMULA_UNSUPPORTED'');
    END IF;
    v_healing_dice_count:=v_healing_formula_match[1]::integer;
    v_healing_dice_sides:=v_healing_formula_match[2]::integer;
    IF p_slot_level>v_spell.spell_level THEN
      v_healing_upcast_formula:=coalesce(v_healing_recipe->''details''->>''additional_healing_dice_per_slot_level_above_1'',
        v_healing_recipe->''details''->>''upcast_dice_per_slot_level'');
      v_healing_upcast_match:=regexp_match(v_healing_upcast_formula,''^([1-9][0-9]?)d(4|6|8|10|12|20)$'');
      IF v_healing_upcast_match IS NULL OR v_healing_upcast_match[2]::integer<>v_healing_dice_sides THEN
        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''unsupported'',''error_code'',''S02_SPELL_HEALING_UPCAST_FORMULA_UNSUPPORTED'');
      END IF;
      v_healing_dice_count:=v_healing_dice_count+(p_slot_level-v_spell.spell_level)*v_healing_upcast_match[1]::integer;
    END IF;
    IF v_healing_dice_count NOT BETWEEN 1 AND 30 OR jsonb_typeof(v_roll->''healing_dice'') IS DISTINCT FROM ''array''
       OR jsonb_array_length(v_roll->''healing_dice'')<>v_healing_dice_count
       OR coalesce(v_roll->>''healing_dice_total'','''') !~ ''^[0-9]{1,5}$''
       OR coalesce(v_roll->>''healing_modifier'','''') !~ ''^-?[0-9]{1,2}$''
       OR coalesce(v_roll->>''healing_total'','''') !~ ''^[0-9]{1,5}$'' THEN
      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',''error_code'',''S02_SPELL_HEALING_DICE_RESULT_INVALID'');
    END IF;
    IF EXISTS(SELECT 1 FROM jsonb_array_elements_text(v_roll->''healing_dice'') d(value)
      WHERE CASE WHEN d.value ~ ''^[0-9]{1,2}$'' THEN d.value::integer<1 OR d.value::integer>v_healing_dice_sides ELSE true END) THEN
      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',''error_code'',''S02_SPELL_HEALING_DIE_VALUE_INVALID'');
    END IF;
    SELECT coalesce(sum(value::integer),0) INTO v_healing_sum FROM jsonb_array_elements_text(v_roll->''healing_dice'') d(value);
    v_healing_spellcasting:=coalesce(v_binding.approved_sheet->''spellcasting'',''{}''::jsonb);
    v_healing_class:=coalesce(v_binding.approved_sheet->>''class'','''');
    v_healing_subclass:=lower(coalesce(v_binding.approved_sheet->>''subclass'',''''));
    v_healing_ability:=lower(coalesce(nullif(v_healing_spellcasting->>''castingAbility'',''''),
      CASE v_healing_class WHEN ''Bard'' THEN ''cha'' WHEN ''Cleric'' THEN ''wis'' WHEN ''Druid'' THEN ''wis''
       WHEN ''Paladin'' THEN ''cha'' WHEN ''Ranger'' THEN ''wis'' WHEN ''Sorcerer'' THEN ''cha'' WHEN ''Warlock'' THEN ''cha''
       WHEN ''Wizard'' THEN ''int'' WHEN ''Fighter'' THEN CASE WHEN v_healing_subclass=''eldritch_knight'' THEN ''int'' ELSE NULL END
       WHEN ''Rogue'' THEN CASE WHEN v_healing_subclass=''arcane_trickster'' THEN ''int'' ELSE NULL END ELSE NULL END));
    IF v_healing_ability IS NULL OR v_healing_ability NOT IN (''str'',''dex'',''con'',''int'',''wis'',''cha'')
       OR coalesce(v_binding.approved_sheet->''abilityScores''->>v_healing_ability,'''') !~ ''^[0-9]{1,2}$'' THEN
      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',''error_code'',''S02_SPELL_HEALING_ABILITY_UNAVAILABLE'');
    END IF;
    v_healing_score:=(v_binding.approved_sheet->''abilityScores''->>v_healing_ability)::integer;
    IF v_healing_score NOT BETWEEN 3 AND 30 THEN
      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',''error_code'',''S02_SPELL_HEALING_ABILITY_SCORE_INVALID'');
    END IF;
    v_healing_modifier:=floor((v_healing_score-10)::numeric/2)::integer;
    IF v_roll->>''ability'' IS DISTINCT FROM v_healing_ability
       OR (v_roll->>''healing_modifier'')::integer IS DISTINCT FROM v_healing_modifier
       OR (v_roll->>''healing_dice_total'')::integer IS DISTINCT FROM v_healing_sum
       OR (v_roll->>''healing_total'')::integer IS DISTINCT FROM greatest(0,v_healing_sum+v_healing_modifier) THEN
      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',''error_code'',''S02_SPELL_HEALING_TOTAL_MISMATCH'');
    END IF;
    v_healing_amount:=(v_roll->>''healing_total'')::integer;
    v_effects:=jsonb_build_array(jsonb_build_object(''effect_id'',v_roll->>''effect_id'',''target_actor_id'',v_target_id,''amount'',v_healing_amount));
  ELSE
SELECT value INTO v_attack_recipe
    FROM jsonb_array_elements(v_spell.effect_recipes)
   WHERE value->>''effect_id''=v_roll->>''effect_id''
     AND value->>''kind''=''attack''
     AND value->''trigger''->>''event_type''=''spell_cast''
   LIMIT 1;
  IF v_attack_recipe IS NULL THEN
    RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',
      ''error_code'',''S02_SPELL_ATTACK_EFFECT_MISMATCH'');
  END IF;
  SELECT value INTO v_damage_recipe
    FROM jsonb_array_elements(v_spell.effect_recipes)
   WHERE value->>''effect_id''=v_roll->>''damage_effect_id''
     AND ((value->>''kind''=''attack'' AND value->>''effect_id''=v_roll->>''effect_id'')
       OR (value->>''kind''=''damage''
         AND value->''trigger''->>''event_type''=''attack_resolved''
         AND value->''trigger''->>''armed_by_effect_id''=v_roll->>''effect_id''
         AND value->''target''->>''role''=''original_target''))
   LIMIT 1;
  IF v_damage_recipe IS NULL
     OR lower(coalesce(v_damage_recipe->''damage''->>''type'',''''))<>lower(coalesce(v_roll->>''damage_type'','''')) THEN
    RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',
      ''error_code'',''S02_SPELL_ATTACK_DAMAGE_EFFECT_MISMATCH'');
  END IF;

  v_target_id:=v_roll->>''target_actor_id'';
  IF NOT EXISTS (
    SELECT 1 FROM gm_combat.combatant_states target
     WHERE target.room_id=p_room_id AND target.encounter_id=p_encounter_id
       AND target.actor_id=v_target_id AND target.armor_class=(v_roll->>''target_ac'')::integer
       AND target.hit_points>0
  ) THEN
    RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',
      ''error_code'',''S02_SPELL_ATTACK_TARGET_CHANGED'');
  END IF;
  IF (v_roll->>''natural'')::integer NOT BETWEEN 1 AND 20
     OR (v_roll->>''total'')::integer<>(v_roll->>''natural'')::integer+
       (v_roll->>''ability_modifier'')::integer+(v_roll->>''proficiency_bonus'')::integer
     OR coalesce(v_roll->>''damage_total'','''') !~ ''^[0-9]{1,5}$''
     OR coalesce(v_roll->>''damage_dice_total'','''') !~ ''^[0-9]{1,5}$'' THEN
    RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',
      ''error_code'',''S02_SPELL_ATTACK_DICE_RESULT_INVALID'');
  END IF;
  SELECT coalesce(sum(value::integer),0) INTO v_damage_sum
    FROM jsonb_array_elements_text(coalesce(v_roll->''damage_dice'',''[]''::jsonb)) dice(value);
  v_damage_total:=(v_roll->>''damage_total'')::integer;
  IF v_damage_sum<>(v_roll->>''damage_dice_total'')::integer THEN
    RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',
      ''error_code'',''S02_SPELL_ATTACK_DAMAGE_TOTAL_INVALID'');
  END IF;
  -- Hit/miss and natural-1/20 are independently rechecked by the cast owner
  -- against the same live AC and the approved spellcasting ability.
  IF (v_roll->>''hit'')::boolean THEN
    IF v_damage_sum<>v_damage_total OR jsonb_array_length(v_roll->''damage_dice'')=0 THEN
      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',
        ''error_code'',''S02_SPELL_ATTACK_DAMAGE_TOTAL_INVALID'');
    END IF;
  ELSIF v_damage_total<>0 OR jsonb_array_length(v_roll->''damage_dice'')<>0 THEN
    RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',
      ''error_code'',''S02_SPELL_ATTACK_MISS_HAS_DAMAGE'');
  END IF;

  v_attack_instance:=v_roll->>''effect_id''||'':attack:1'';
  v_attacks:=jsonb_build_array(jsonb_build_object(
    ''effect_id'',v_roll->>''effect_id'',
    ''attack_instance_id'',v_attack_instance,
    ''target_actor_id'',v_target_id,
    ''natural'',(v_roll->>''natural'')::integer,
    ''total'',(v_roll->>''total'')::integer
  ));
  IF (v_roll->>''hit'')::boolean THEN
    v_effects:=jsonb_build_array(jsonb_build_object(
      ''effect_id'',v_damage_recipe->>''effect_id'',
      ''target_actor_id'',v_target_id,
      ''amount'',v_damage_total,
      ''damage_type'',lower(v_roll->>''damage_type''),
      ''attack_instance_id'',v_attack_instance
    ));
  END IF;  END IF;

';
BEGIN
 v_def:=pg_get_functiondef('public.gm_v5_cast_spell_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb,uuid)'::regprocedure);
 v_def:=pg_temp.gm_v5_healing_replace_expected(v_def,
  $old$       WHERE value->>'kind'='attack' AND value->'trigger'->>'event_type'='spell_cast'$old$,
  $new$       WHERE value->>'kind' IN ('attack','healing') AND value->'trigger'->>'event_type'='spell_cast'$new$);
 v_def:=pg_temp.gm_v5_healing_replace_expected(v_def,$old$  v_result jsonb;
BEGIN$old$,
  $new$  v_result jsonb;
  v_healing_recipe jsonb; v_healing_sum integer; v_healing_amount integer;
  v_healing_modifier integer; v_healing_score integer; v_healing_ability text;
  v_healing_class text; v_healing_subclass text; v_healing_formula text;
  v_healing_upcast_formula text; v_healing_formula_match text[]; v_healing_upcast_match text[];
  v_healing_dice_count integer; v_healing_dice_sides integer; v_healing_spellcasting jsonb;
  v_scene_revision bigint; v_target_state gm_combat.combatant_states%ROWTYPE; v_target_kind text;
BEGIN$new$);
 v_def:=pg_temp.gm_v5_healing_replace_expected(v_def,
  $old$  IF v_roll->>'roll_kind'<>'spell_attack'
     OR v_roll->>'spell_id' IS DISTINCT FROM p_spell_id$old$,
  $new$  IF v_roll->>'roll_kind' NOT IN ('spell_attack','spell_healing')
     OR v_roll->>'spell_id' IS DISTINCT FROM p_spell_id$new$);
 v_def:=pg_temp.gm_v5_healing_replace_expected(v_def,
  $old$   WHERE room_id=p_room_id AND member_id=p_caster_member_id
     AND permit_id=v_receipt.permit_id AND request_kind='spell_attack'
   FOR UPDATE;$old$,
  $new$   WHERE room_id=p_room_id AND member_id=p_caster_member_id AND permit_id=v_receipt.permit_id
     AND request_kind=(CASE WHEN v_roll->>'roll_kind'='spell_healing' THEN 'spell_healing' ELSE 'spell_attack' END)
   FOR UPDATE;$new$);
 v_def:=pg_temp.gm_v5_healing_replace_expected(v_def,
  $old$  IF v_request IS NULL
     OR v_request->>'request_kind'<>'spell_attack'$old$,
  $new$  IF v_request IS NULL
     OR v_request->>'request_kind'<>(CASE WHEN v_roll->>'roll_kind'='spell_healing' THEN 'spell_healing' ELSE 'spell_attack' END)$new$);
 v_def:=pg_temp.gm_v5_healing_replace_expected(v_def,
  $old$        'error_code','S02_SPELL_ATTACK_RECEIPT_REQUIRED');$old$,
  $new$        'error_code',CASE
          WHEN EXISTS (
            SELECT 1 FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
             WHERE value->>'kind'='healing' AND value->'trigger'->>'event_type'='spell_cast'
          ) THEN 'S02_SPELL_HEALING_RECEIPT_REQUIRED'
          ELSE 'S02_SPELL_ATTACK_RECEIPT_REQUIRED'
        END);$new$);
 v_start:=position('  SELECT value INTO v_attack_recipe' in v_def);
 v_stop:=position('  v_result:=public.gm_v5_cast_spell_v1(' in v_def);
 IF v_start=0 OR v_stop=0 OR v_stop<=v_start THEN RAISE EXCEPTION 'HEALING_OWNER_BLOCK_MARKER_MISSING'; END IF;
 v_def:=substring(v_def from 1 for v_start-1)||v_owner||substring(v_def from v_stop);
 IF position('S02_SPELL_HEALING_CLIENT_EFFECTS_FORBIDDEN' in v_def)=0 THEN RAISE EXCEPTION 'HEALING_OWNER_PATCH_INCOMPLETE'; END IF;
 EXECUTE v_def;
END;
$owner_healing_patch$;

DO $death_healing_patch$
DECLARE v_def text;
BEGIN
 v_def:=pg_get_functiondef('public.gm_v5_apply_combat_effects_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text,jsonb)'::regprocedure);
 v_def:=pg_temp.gm_v5_healing_replace_expected(v_def,$old$  v_skill_ranks jsonb;$old$,
  $new$  v_skill_ranks jsonb;
  v_death_enrolled boolean := false;
  v_death_added_unconscious boolean := false;
  v_death_previous_apply text;$new$);
 v_def:=pg_temp.gm_v5_healing_replace_expected(v_def,
  $old$    ELSIF v_effect_type='healing' THEN
      v_hp:=least(v_max_hp,v_hp+v_amount);
      v_one:=v_one || jsonb_build_object('amount',v_amount,'healed',v_hp-v_state.hit_points);$old$,
  $new$    ELSIF v_effect_type='healing' THEN
      IF v_amount>0 AND v_state.actor_type='player' AND to_regclass('gm_death2014.states') IS NOT NULL THEN
        IF EXISTS(SELECT 1 FROM gm_death2014.states WHERE room_id=p_room_id AND member_id=v_target::uuid AND status='dead') THEN
          RAISE EXCEPTION 'V5_HEALING_DEAD_TARGET_REQUIRES_RESURRECTION';
        END IF;
        SELECT added_unconscious INTO v_death_added_unconscious
          FROM gm_death2014.states WHERE room_id=p_room_id AND member_id=v_target::uuid FOR UPDATE;
        v_death_enrolled:=FOUND;
        IF v_death_enrolled AND v_death_added_unconscious THEN
          SELECT coalesce(jsonb_agg(c.value),'[]'::jsonb) INTO v_conditions
            FROM jsonb_array_elements(v_conditions) c(value)
           WHERE c.value IS DISTINCT FROM '"Bilinçsiz"'::jsonb;
        END IF;
      END IF;
      v_hp:=least(v_max_hp,v_hp+v_amount);
      v_one:=v_one || jsonb_build_object('amount',v_amount,'healed',v_hp-v_state.hit_points);$new$);
 v_def:=pg_temp.gm_v5_healing_replace_expected(v_def,
  $old$    IF v_state.actor_type='player' THEN
      PERFORM set_config('gm_combat.hp_write_authorized','on',true);$old$,
  $new$    IF v_state.actor_type='player' THEN
      IF v_effect_type='healing' AND v_amount>0 AND v_death_enrolled THEN
        v_death_previous_apply:=current_setting('gm_death2014.applying',true);
        PERFORM set_config('gm_death2014.applying','on',true);
      END IF;
      PERFORM set_config('gm_combat.hp_write_authorized','on',true);$new$);
 v_def:=pg_temp.gm_v5_healing_replace_expected(v_def,
  $old$      IF NOT FOUND THEN RAISE EXCEPTION 'V5_PC_S02_APPROVAL_SYNC_FAILED'; END IF;
      UPDATE gm_combat.combatant_states$old$,
  $new$      IF NOT FOUND THEN RAISE EXCEPTION 'V5_PC_S02_APPROVAL_SYNC_FAILED'; END IF;
      IF v_effect_type='healing' AND v_amount>0 AND v_death_enrolled THEN
        UPDATE gm_death2014.states
           SET status='active',successes=0,failures=0,revive_at=NULL,
               added_unconscious=CASE WHEN v_death_added_unconscious THEN false ELSE added_unconscious END,
               revision=revision+1
         WHERE room_id=p_room_id AND member_id=v_target::uuid;
        PERFORM set_config('gm_death2014.applying',coalesce(nullif(v_death_previous_apply,''),'off'),true);
      END IF;
      UPDATE gm_combat.combatant_states$new$);
 v_def:=pg_temp.gm_v5_healing_replace_expected(v_def,$old$    v_seq:=v_seq+1;$old$,
  $new$    v_death_enrolled:=false;
    v_death_added_unconscious:=false;
    v_death_previous_apply:=NULL;
    v_seq:=v_seq+1;$new$);
 IF position('V5_HEALING_DEAD_TARGET_REQUIRES_RESURRECTION' in v_def)=0
    OR position('gm_death2014.applying' in v_def)=0 THEN
  RAISE EXCEPTION 'DEATH_SAVE_HEALING_PATCH_INCOMPLETE';
 END IF;
 EXECUTE v_def;
END;
$death_healing_patch$;

NOTIFY pgrst,'reload schema';
COMMIT;
