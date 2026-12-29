-- Player-authenticated 2014 Cure Wounds / Healing Word receipts.
-- No GM chat marker, story message, or narrative bridge is read or written.
BEGIN;

CREATE OR REPLACE FUNCTION public.s02_roll_gm_spell_healing_direct_v1(
 p_code text,p_invite text,p_spell_id text,p_slot_level integer,
 p_target_actor_id text,p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
 v_room public.dnd_rooms%ROWTYPE; v_member uuid;
 v_binding gm_s02.bindings%ROWTYPE; v_enc gm_combat.encounters%ROWTYPE;
 v_caster gm_combat.combatant_states%ROWTYPE; v_target gm_combat.combatant_states%ROWTYPE;
 v_turn gm_combat.turn_economy%ROWTYPE; v_spell gm_combat.spell_catalog_v1%ROWTYPE;
 v_target_id text; v_spell_id text; v_effect_id text; v_slot integer; v_sheet jsonb; v_sc jsonb;
 v_synthetic_message_id bigint; v_created_slots jsonb; v_used_slots jsonb;
 v_slot_total integer; v_slot_used integer; v_scene gm_scene.room_scenes%ROWTYPE;
 v_grid jsonb; v_grid_line text; v_from_token jsonb; v_to_token jsonb;
 v_width integer; v_height integer; v_x1 integer; v_y1 integer; v_x2 integer; v_y2 integer;
 v_x integer; v_y integer; v_dx integer; v_dy integer; v_sx integer; v_sy integer;
 v_err integer; v_e2 integer; v_step integer; v_blocked boolean;
 v_class text; v_subclass text; v_ability text; v_score integer; v_mod integer; v_level integer;
 v_recipe jsonb; v_formula text; v_upcast text; v_dm text[]; v_um text[];
 v_dice_count integer; v_sides integer; v_extra integer:=0; v_dice jsonb:='[]'::jsonb;
 v_sum integer:=0; v_die integer; v_i integer; v_total integer:=0;
 v_target_kind text; v_distance jsonb; v_feet integer:=0; v_scene_rev bigint;
 v_range_kind text; v_range_ft integer; v_action uuid; v_permit uuid; v_receipt uuid;
 v_result jsonb; v_output jsonb; v_hash text;
BEGIN
 IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
    OR p_request_id IS NULL OR p_target_actor_id IS NULL
    OR nullif(btrim(p_target_actor_id),'') IS NULL
    OR p_spell_id NOT IN ('cure_wounds','healing_word')
    OR p_slot_level NOT BETWEEN 1 AND 9 THEN
  RAISE EXCEPTION 'S02_DIRECT_SPELL_HEALING_INPUT_INVALID';
 END IF;
 SELECT * INTO v_room FROM public.dnd_rooms
  WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite) FOR SHARE;
 IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
 v_member:=gm_s02.member(v_room.id);
 v_spell_id:=lower(p_spell_id); v_slot:=p_slot_level; v_target_id:=p_target_actor_id;
 v_synthetic_message_id:=-1-(hashtextextended(p_request_id::text,0) & 9223372036854775806::bigint);
 SELECT rpc_result INTO v_output FROM gm_s02.roll_requests
  WHERE room_id=v_room.id AND member_id=v_member
    AND gm_message_id=v_synthetic_message_id
    AND request_kind='spell_healing' AND marker_index=0
  FOR UPDATE;
 IF FOUND THEN
  IF v_output->>'direct_request_id' IS DISTINCT FROM p_request_id::text THEN
   RAISE EXCEPTION 'S02_DIRECT_SPELL_HEALING_REQUEST_KEY_COLLISION';
  END IF;
  RETURN v_output;
 END IF;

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
 IF NOT FOUND OR v_turn.turn_id::text IS DISTINCT FROM v_enc.initiative_state->>'turn_id' THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_TURN_ECONOMY_STALE';
 END IF;
 IF v_spell.casting_time_kind='action' THEN
  IF v_turn.action_used OR (v_slot>0 AND v_turn.bonus_action_spell_cast) THEN
   RAISE EXCEPTION 'S02_SPELL_HEALING_ACTION_ECONOMY_UNAVAILABLE';
  END IF;
 ELSE
  IF v_turn.bonus_action_used OR v_turn.action_spell_cast OR v_turn.leveled_spell_cast THEN
   RAISE EXCEPTION 'S02_SPELL_HEALING_ACTION_ECONOMY_UNAVAILABLE';
  END IF;
 END IF;
 v_created_slots:=coalesce(v_sc->'createdSlots','{}'::jsonb);
 v_used_slots:=coalesce(v_sc->'usedSlots','{}'::jsonb);
 IF jsonb_typeof(v_created_slots) IS DISTINCT FROM 'object'
    OR jsonb_typeof(v_used_slots) IS DISTINCT FROM 'object'
    OR coalesce(v_used_slots->>v_slot::text,'0') !~ '^[0-9]{1,3}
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
 IF v_target.actor_type='npc' AND v_target_kind='' THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_TARGET_TYPE_UNKNOWN';
 END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(
    CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END) c(value)
   WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))='dead') THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_TARGET_DEAD';
 END IF;
 IF coalesce(v_caster.resource_snapshot #>> '{barbarian_rage,active}','false')='true' THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_WHILE_RAGING';
 END IF;
 IF v_target_id=v_member::text THEN
  v_feet:=0; v_scene_rev:=NULL;
 ELSE
  v_distance:=gm_s02.scene_grid_distance_internal_2014(
    v_room.id,v_enc.encounter_id,v_member::text,v_target_id);
  IF v_distance->>'status'<>'ok' THEN
   RAISE EXCEPTION 'S02_SPELL_HEALING_SCENE_DISTANCE_UNAVAILABLE: %',v_distance->>'status';
  END IF;
  v_feet:=(v_distance->>'distance_feet')::integer;
  v_scene_rev:=(v_distance->>'scene_revision')::bigint;
 END IF;
 v_range_kind:=coalesce(v_recipe->'target'->'range'->>'kind','');
 IF v_range_kind='touch' THEN v_range_ft:=5;
 ELSIF v_range_kind='point' AND coalesce(v_recipe->'target'->'range'->>'distance','') ~ '^[0-9]+

 FOR v_i IN 1..v_dice_count LOOP
  v_die:=1+floor(random()*v_sides)::integer; v_sum:=v_sum+v_die; v_dice:=v_dice||jsonb_build_array(v_die);
 END LOOP;
 v_total:=greatest(0,v_sum+v_mod);
 v_action:=gen_random_uuid(); v_permit:=gen_random_uuid();
 v_hash:=encode(sha256(convert_to(p_request_id::text||'|'||v_room.id::text||'|'||v_member::text||'|'||
  v_target_id||'|'||v_spell_id||'|'||v_effect_id||'|'||v_slot::text||'|'||
  v_binding.revision::text||'|'||v_target.state_revision::text||'|'||v_turn.revision::text,'UTF8')),'hex');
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
   'scene_revision',v_scene_rev,'turn_revision',v_turn.revision,
   'visible',true,'visibility','s02_scene_los'));
 INSERT INTO gm_s02.receipts(id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at)
 VALUES(v_receipt,v_permit,v_room.id,v_member,v_action,v_room.turn_no,v_result->'result',now()+interval '1 year',now());
 v_output:=jsonb_build_object(
  'status','ready','receipt_id',v_receipt,'action_id',v_action,'permit_id',v_permit,
  'request_kind','spell_healing','direct_request_id',p_request_id,
  'result',v_result->'result'
 );
 INSERT INTO gm_s02.roll_requests(room_id,member_id,gm_message_id,request_kind,marker_index,permit_id,rpc_result)
 VALUES(v_room.id,v_member,v_synthetic_message_id,'spell_healing',0,v_permit,v_output);
 RETURN v_output;
END;
$fn$;
 THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_SLOT_COUNTERS_INVALID';
 END IF;
 v_slot_used:=coalesce((v_used_slots->>v_slot::text)::integer,0);
 v_slot_total:=gm_combat.spell_slot_total_v1(v_class,v_subclass,v_level,v_slot,v_created_slots);
 IF v_slot_total<1 OR v_slot_used>=v_slot_total THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_NO_SLOT_AVAILABLE';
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

  THEN v_range_ft:=(v_recipe->'target'->'range'->>'distance')::integer;
 ELSE RAISE EXCEPTION 'S02_SPELL_HEALING_RANGE_UNSUPPORTED'; END IF;
 IF v_feet>v_range_ft THEN RAISE EXCEPTION 'S02_SPELL_HEALING_TARGET_OUT_OF_RANGE'; END IF;

 -- Non-self targets require server-verifiable grid line of sight. Fail closed
 -- when the scene lacks a cell grid rather than trusting a browser visibility flag.
 IF v_target_id<>v_member::text THEN
  SELECT * INTO v_scene FROM gm_scene.room_scenes
   WHERE room_id=v_room.id FOR SHARE;
  IF NOT FOUND OR v_scene.revision IS DISTINCT FROM v_scene_rev
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true' THEN
   RAISE EXCEPTION 'S02_SPELL_HEALING_LOS_UNVERIFIABLE';
  END IF;
  v_grid:=v_scene.scene_json #> '{geometry,grid}';
  IF jsonb_typeof(v_grid) IS DISTINCT FROM 'array'
     OR coalesce(v_scene.scene_json->>'width','') !~ '^[0-9]+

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
 THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_SLOT_COUNTERS_INVALID';
 END IF;
 v_slot_used:=coalesce((v_used_slots->>v_slot::text)::integer,0);
 v_slot_total:=gm_combat.spell_slot_total_v1(v_class,v_subclass,v_level,v_slot,v_created_slots);
 IF v_slot_total<1 OR v_slot_used>=v_slot_total THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_NO_SLOT_AVAILABLE';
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

     OR coalesce(v_scene.scene_json->>'height','') !~ '^[0-9]+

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
 THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_SLOT_COUNTERS_INVALID';
 END IF;
 v_slot_used:=coalesce((v_used_slots->>v_slot::text)::integer,0);
 v_slot_total:=gm_combat.spell_slot_total_v1(v_class,v_subclass,v_level,v_slot,v_created_slots);
 IF v_slot_total<1 OR v_slot_used>=v_slot_total THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_NO_SLOT_AVAILABLE';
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
 THEN
   RAISE EXCEPTION 'S02_SPELL_HEALING_LOS_UNVERIFIABLE';
  END IF;
  v_width:=(v_scene.scene_json->>'width')::integer;
  v_height:=(v_scene.scene_json->>'height')::integer;
  SELECT value INTO v_from_token FROM jsonb_array_elements(v_scene.scene_json->'entities')
   WHERE value->>'actorId'=v_member::text LIMIT 1;
  SELECT value INTO v_to_token FROM jsonb_array_elements(v_scene.scene_json->'entities')
   WHERE value->>'actorId'=v_target_id LIMIT 1;
  IF v_from_token IS NULL OR v_to_token IS NULL
     OR coalesce(v_from_token->>'x','') !~ '^[0-9]+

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
 THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_SLOT_COUNTERS_INVALID';
 END IF;
 v_slot_used:=coalesce((v_used_slots->>v_slot::text)::integer,0);
 v_slot_total:=gm_combat.spell_slot_total_v1(v_class,v_subclass,v_level,v_slot,v_created_slots);
 IF v_slot_total<1 OR v_slot_used>=v_slot_total THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_NO_SLOT_AVAILABLE';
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

     OR coalesce(v_from_token->>'y','') !~ '^[0-9]+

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
 THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_SLOT_COUNTERS_INVALID';
 END IF;
 v_slot_used:=coalesce((v_used_slots->>v_slot::text)::integer,0);
 v_slot_total:=gm_combat.spell_slot_total_v1(v_class,v_subclass,v_level,v_slot,v_created_slots);
 IF v_slot_total<1 OR v_slot_used>=v_slot_total THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_NO_SLOT_AVAILABLE';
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

     OR coalesce(v_to_token->>'x','') !~ '^[0-9]+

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
 THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_SLOT_COUNTERS_INVALID';
 END IF;
 v_slot_used:=coalesce((v_used_slots->>v_slot::text)::integer,0);
 v_slot_total:=gm_combat.spell_slot_total_v1(v_class,v_subclass,v_level,v_slot,v_created_slots);
 IF v_slot_total<1 OR v_slot_used>=v_slot_total THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_NO_SLOT_AVAILABLE';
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

     OR coalesce(v_to_token->>'y','') !~ '^[0-9]+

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
 THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_SLOT_COUNTERS_INVALID';
 END IF;
 v_slot_used:=coalesce((v_used_slots->>v_slot::text)::integer,0);
 v_slot_total:=gm_combat.spell_slot_total_v1(v_class,v_subclass,v_level,v_slot,v_created_slots);
 IF v_slot_total<1 OR v_slot_used>=v_slot_total THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_NO_SLOT_AVAILABLE';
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
 THEN
   RAISE EXCEPTION 'S02_SPELL_HEALING_LOS_UNVERIFIABLE';
  END IF;
  v_x1:=(v_from_token->>'x')::integer; v_y1:=(v_from_token->>'y')::integer;
  v_x2:=(v_to_token->>'x')::integer; v_y2:=(v_to_token->>'y')::integer;
  IF v_x1<0 OR v_y1<0 OR v_x2<0 OR v_y2<0
     OR v_x1>=v_width OR v_x2>=v_width OR v_y1>=v_height OR v_y2>=v_height THEN
   RAISE EXCEPTION 'S02_SPELL_HEALING_LOS_UNVERIFIABLE';
  END IF;
  v_dx:=abs(v_x2-v_x1); v_sx:=CASE WHEN v_x1<v_x2 THEN 1 ELSE -1 END;
  v_dy:=-abs(v_y2-v_y1); v_sy:=CASE WHEN v_y1<v_y2 THEN 1 ELSE -1 END;
  v_err:=v_dx+v_dy; v_x:=v_x1; v_y:=v_y1; v_step:=0;
  LOOP
   EXIT WHEN v_x=v_x2 AND v_y=v_y2;
   v_e2:=2*v_err;
   IF v_e2>=v_dy THEN v_err:=v_err+v_dy; v_x:=v_x+v_sx; END IF;
   IF v_e2<=v_dx THEN v_err:=v_err+v_dx; v_y:=v_y+v_sy; END IF;
   v_step:=v_step+1;
   IF v_step>greatest(v_width,v_height)*2 THEN
    RAISE EXCEPTION 'S02_SPELL_HEALING_LOS_UNVERIFIABLE';
   END IF;
   IF v_x=v_x2 AND v_y=v_y2 THEN EXIT; END IF;
   SELECT value INTO v_grid_line FROM jsonb_array_elements(v_grid) WITH ORDINALITY g(value,ord)
    WHERE ord=v_y+1;
   IF v_grid_line IS NULL OR char_length(v_grid_line)<>v_width
      OR substring(v_grid_line from v_x+1 for 1)='#' THEN
    RAISE EXCEPTION 'S02_SPELL_HEALING_LINE_OF_SIGHT_BLOCKED';
   END IF;
   SELECT EXISTS(
    SELECT 1 FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
     WHERE e.value->>'kind'='object'
       AND coalesce(e.value->>'type','') IN ('door','tree','rock','pillar','chest')
       AND (e.value->>'x') ~ '^[0-9]+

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
 THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_SLOT_COUNTERS_INVALID';
 END IF;
 v_slot_used:=coalesce((v_used_slots->>v_slot::text)::integer,0);
 v_slot_total:=gm_combat.spell_slot_total_v1(v_class,v_subclass,v_level,v_slot,v_created_slots);
 IF v_slot_total<1 OR v_slot_used>=v_slot_total THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_NO_SLOT_AVAILABLE';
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
 AND (e.value->>'y') ~ '^[0-9]+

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
 THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_SLOT_COUNTERS_INVALID';
 END IF;
 v_slot_used:=coalesce((v_used_slots->>v_slot::text)::integer,0);
 v_slot_total:=gm_combat.spell_slot_total_v1(v_class,v_subclass,v_level,v_slot,v_created_slots);
 IF v_slot_total<1 OR v_slot_used>=v_slot_total THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_NO_SLOT_AVAILABLE';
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

       AND (e.value->>'x')::integer=v_x AND (e.value->>'y')::integer=v_y
   ) INTO v_blocked;
   IF v_blocked THEN RAISE EXCEPTION 'S02_SPELL_HEALING_LINE_OF_SIGHT_BLOCKED'; END IF;
  END LOOP;
 END IF;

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
 THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_SLOT_COUNTERS_INVALID';
 END IF;
 v_slot_used:=coalesce((v_used_slots->>v_slot::text)::integer,0);
 v_slot_total:=gm_combat.spell_slot_total_v1(v_class,v_subclass,v_level,v_slot,v_created_slots);
 IF v_slot_total<1 OR v_slot_used>=v_slot_total THEN
  RAISE EXCEPTION 'S02_SPELL_HEALING_NO_SLOT_AVAILABLE';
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


REVOKE ALL ON FUNCTION public.s02_roll_gm_spell_healing_direct_v1(text,text,text,integer,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_spell_healing_direct_v1(text,text,text,integer,text,uuid) TO authenticated;

-- The Combat Owner accepts this visibility token only after re-reading the
-- S-02 permit, receipt and request row generated by the function above.
DO $visibility_patch$
DECLARE
 v_def text;
 v_old text := $old$IF coalesce(v_roll->>'visibility','')<>'gm_attested'
       OR coalesce((v_roll->>'visible')::boolean,false) IS DISTINCT FROM true THEN$old$;
 v_new text := $new$IF coalesce(v_roll->>'visibility','') NOT IN ('gm_attested','s02_scene_los')
       OR coalesce((v_roll->>'visible')::boolean,false) IS DISTINCT FROM true THEN$new$;
 v_count integer;
BEGIN
 SELECT pg_get_functiondef('public.gm_v5_cast_spell_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb,uuid)'::regprocedure)
  INTO v_def;
 v_count:=(length(v_def)-length(replace(v_def,v_old,'')))/length(v_old);
 IF v_count<>1 THEN RAISE EXCEPTION 'SPELL_HEALING_VISIBILITY_PATCH_SOURCE_MISMATCH: %',v_count; END IF;
 v_def:=replace(v_def,v_old,v_new);
 EXECUTE v_def;
END;
$visibility_patch$;

NOTIFY pgrst,'reload schema';
COMMIT;
