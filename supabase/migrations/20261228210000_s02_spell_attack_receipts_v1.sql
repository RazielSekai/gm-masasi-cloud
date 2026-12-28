-- S-02 authoritative spell attack rolls and atomic V5 receipt consumption.
-- Attack spells no longer accept GM/client supplied d20 or damage totals.
BEGIN;

ALTER TABLE gm_s02.roll_requests
  DROP CONSTRAINT IF EXISTS roll_requests_request_kind_check;
ALTER TABLE gm_s02.roll_requests
  ADD CONSTRAINT roll_requests_request_kind_check
  CHECK (request_kind IN ('check','initiative','attack','spell_attack'));

ALTER TABLE gm_s02.receipts
  ADD COLUMN IF NOT EXISTS spell_cast_applied_at timestamptz,
  ADD COLUMN IF NOT EXISTS spell_cast_operation_id uuid,
  ADD COLUMN IF NOT EXISTS spell_cast_apply_result jsonb;

CREATE OR REPLACE FUNCTION public.s02_roll_gm_spell_attack_v1(
  p_code text,
  p_invite text,
  p_marker_index integer DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_message public.dnd_messages%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_attacker gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_spell gm_combat.spell_catalog_v1%ROWTYPE;
  v_match text[];
  v_ordinality bigint;
  v_marker integer := -1;
  v_target_id text;
  v_spell_id text;
  v_effect_id text;
  v_slot_level integer;
  v_selected_damage_type text;
  v_mode text;
  v_sheet jsonb;
  v_spellcasting jsonb;
  v_class text;
  v_subclass text;
  v_ability text;
  v_score integer;
  v_modifier integer;
  v_level integer;
  v_proficiency integer;
  v_recipe jsonb;
  v_damage_recipe jsonb;
  v_damage_formula text;
  v_slot_damage_formula text;
  v_dice_match text[];
  v_slot_dice_match text[];
  v_dice_count integer;
  v_dice_sides integer;
  v_extra_dice_count integer := 0;
  v_damage_dice_count integer := 0;
  v_natural_a integer;
  v_natural_b integer;
  v_die_roll integer;
  v_natural integer;
  v_dice jsonb := '[]'::jsonb;
  v_damage_dice jsonb := '[]'::jsonb;
  v_damage_sum integer := 0;
  v_damage_total integer := 0;
  v_attack_total integer;
  v_target_ac integer;
  v_hit boolean := false;
  v_critical boolean := false;
  v_action_id uuid;
  v_permit_id uuid;
  v_receipt_id uuid;
  v_request_result jsonb;
  v_output jsonb;
  v_message_text text;
BEGIN
  IF p_marker_index IS NOT NULL AND p_marker_index<0 THEN
    RAISE EXCEPTION 'S02_SPELL_ATTACK_MARKER_INDEX_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code))
     AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;

  v_member:=gm_s02.member(v_room.id);
  SELECT * INTO v_message
    FROM public.dnd_messages
   WHERE room_id=v_room.id AND kind='gm'
   ORDER BY id DESC LIMIT 1
   FOR UPDATE;
  IF v_message.id IS NULL OR v_message.turn_no<>v_room.turn_no-1 THEN
    RAISE EXCEPTION 'S02_CURRENT_GM_SPELL_ATTACK_MARKER_REQUIRED';
  END IF;

  FOR v_match,v_ordinality IN
    SELECT captures,ordinality
      FROM regexp_matches(
        v_message.content,
        '\[\[BUYU_SALDIRISI:([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}):((npc:[a-z0-9][a-z0-9_-]{1,78})|([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})):([a-z0-9_]{1,100}):([a-z0-9_]{1,120}):([0-9]):(acid|bludgeoning|cold|fire|force|lightning|necrotic|piercing|poison|psychic|radiant|slashing|thunder):(normal|advantage|disadvantage)\]\]',
        'gi'
      ) WITH ORDINALITY AS x(captures,ordinality)
     ORDER BY ordinality
  LOOP
    IF v_match[1]::uuid<>v_member THEN CONTINUE; END IF;
    IF p_marker_index IS NOT NULL AND (v_ordinality-1)::integer<>p_marker_index THEN CONTINUE; END IF;
    v_marker:=(v_ordinality-1)::integer;
    v_target_id:=v_match[2];
    v_spell_id:=lower(v_match[5]);
    v_effect_id:=lower(v_match[6]);
    v_slot_level:=v_match[7]::integer;
    v_selected_damage_type:=lower(v_match[8]);
    v_mode:=lower(v_match[9]);
    EXIT;
  END LOOP;
  IF v_marker<0 THEN RAISE EXCEPTION 'S02_NO_VALID_GM_SPELL_ATTACK_MARKER'; END IF;

  SELECT rpc_result INTO v_request_result
    FROM gm_s02.roll_requests
   WHERE room_id=v_room.id AND member_id=v_member
     AND gm_message_id=v_message.id AND request_kind='spell_attack'
     AND marker_index=v_marker
   FOR UPDATE;
  IF FOUND THEN RETURN v_request_result; END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR UPDATE;
  IF NOT FOUND OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RAISE EXCEPTION 'S02_CURRENT_GM_APPROVED_SHEET_REQUIRED';
  END IF;
  v_sheet:=v_binding.approved_sheet;
  IF jsonb_typeof(v_sheet->'abilityScores') IS DISTINCT FROM 'object'
     OR coalesce(v_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RAISE EXCEPTION 'S02_SPELL_ATTACK_APPROVED_SHEET_INVALID';
  END IF;
  v_level:=(v_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 1 AND 20 THEN RAISE EXCEPTION 'S02_SPELL_ATTACK_LEVEL_INVALID'; END IF;

  SELECT * INTO v_spell
    FROM gm_combat.spell_catalog_v1
   WHERE spell_id=v_spell_id AND status='verified' AND ruleset='dnd5e-2014'
   FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_SPELL_ATTACK_VERIFIED_SPELL_REQUIRED'; END IF;
  IF v_slot_level NOT BETWEEN v_spell.spell_level AND 9
     OR (v_spell.spell_level=0 AND v_slot_level<>0) THEN
    RAISE EXCEPTION 'S02_SPELL_ATTACK_SLOT_LEVEL_INVALID';
  END IF;

  SELECT value INTO v_recipe
    FROM jsonb_array_elements(v_spell.effect_recipes)
   WHERE value->>'effect_id'=v_effect_id
     AND value->>'kind'='attack'
   LIMIT 1;
  IF v_recipe IS NULL
     OR v_recipe->'trigger'->>'event_type'<>'spell_cast'
     OR v_recipe->'trigger'->>'actor_role'<>'caster'
     OR v_recipe->'target'->>'entity_type'<>'creature'
     OR v_recipe->'target'->>'role'<>'selected_target'
     OR coalesce(v_recipe->'target'->'count'->>'minimum','')<>'1'
     OR coalesce(v_recipe->'target'->'count'->>'maximum','')<>'1'
     OR coalesce(v_recipe->'attack'->>'attacks_per_cast','')<>'1'
     OR coalesce(v_recipe->'attack'->>'type','') NOT IN ('melee_spell_attack','ranged_spell_attack')
     OR (v_recipe->'target'->'area' IS NOT NULL AND v_recipe->'target'->'area'<>'null'::jsonb) THEN
    RAISE EXCEPTION 'S02_SPELL_ATTACK_RECIPE_UNSUPPORTED';
  END IF;

  -- Some catalogue entries carry damage on the attack recipe itself; others
  -- model hit damage as a separate original-target effect armed by that attack.
  IF v_recipe->'damage' IS NOT NULL AND v_recipe->'damage'<>'null'::jsonb THEN
    IF coalesce((v_recipe->'damage'->>'on_hit')::boolean,false) IS DISTINCT FROM true THEN
      RAISE EXCEPTION 'S02_SPELL_ATTACK_DAMAGE_TRIGGER_UNSUPPORTED';
    END IF;
    v_damage_recipe:=v_recipe;
  ELSE
    SELECT value INTO v_damage_recipe
      FROM jsonb_array_elements(v_spell.effect_recipes)
     WHERE value->>'kind'='damage'
       AND value->'trigger'->>'event_type'='attack_resolved'
       AND value->'trigger'->>'actor_role'='attacker'
       AND value->'trigger'->'conditions'->>'attack_outcome'='hit'
       AND value->'trigger'->>'armed_by_effect_id'=v_effect_id
       AND coalesce((value->'trigger'->>'consume_on_trigger')::boolean,false)
       AND value->'target'->>'role'='original_target'
     LIMIT 1;
  END IF;
  IF v_damage_recipe IS NULL OR v_damage_recipe->'damage' IS NULL
     OR v_damage_recipe->'damage'='null'::jsonb THEN
    RAISE EXCEPTION 'S02_SPELL_ATTACK_DAMAGE_RECIPE_REQUIRED';
  END IF;

  IF v_damage_recipe->'damage'->>'type' IS NOT NULL
     AND lower(v_damage_recipe->'damage'->>'type')<>v_selected_damage_type THEN
    RAISE EXCEPTION 'S02_SPELL_ATTACK_DAMAGE_TYPE_MISMATCH';
  END IF;
  IF v_damage_recipe->'damage'->>'type' IS NULL
     AND NOT (coalesce(v_damage_recipe->'details'->'damage_type_choice',
         v_recipe->'details'->'damage_type_choice','[]'::jsonb) @> jsonb_build_array(v_selected_damage_type)) THEN
    RAISE EXCEPTION 'S02_SPELL_ATTACK_DAMAGE_TYPE_CHOICE_INVALID';
  END IF;

  v_damage_formula:=v_damage_recipe->'damage'->>'dice';
  SELECT value->>'dice' INTO v_damage_formula
    FROM jsonb_array_elements(coalesce(v_damage_recipe->'damage'->'per_character_level','[]'::jsonb)) AS level_entry(value)
   WHERE coalesce(value->>'at_level','') ~ '^[0-9]+
    v_extra_dice_count:=v_slot_level-v_spell.spell_level;
  END IF;
  v_dice_match:=regexp_match(v_damage_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');
  IF v_dice_match IS NULL THEN RAISE EXCEPTION 'S02_SPELL_ATTACK_DAMAGE_FORMULA_UNSUPPORTED'; END IF;
  v_dice_count:=v_dice_match[1]::integer;
  v_dice_sides:=v_dice_match[2]::integer;
  IF v_extra_dice_count>0 THEN
    v_slot_dice_match:=regexp_match(v_slot_damage_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');
    IF v_slot_dice_match IS NULL OR v_slot_dice_match[2]::integer<>v_dice_sides THEN
      RAISE EXCEPTION 'S02_SPELL_ATTACK_UPCAST_FORMULA_UNSUPPORTED';
    END IF;
    v_dice_count:=v_dice_count+(v_slot_dice_match[1]::integer*v_extra_dice_count);
  END IF;
  IF v_dice_count NOT BETWEEN 1 AND 30 THEN
    RAISE EXCEPTION 'S02_SPELL_ATTACK_DAMAGE_DICE_LIMIT';
  END IF;

  v_spellcasting:=coalesce(v_sheet->'spellcasting','{}'::jsonb);
  v_class:=coalesce(v_sheet->>'class','');
  v_subclass:=lower(coalesce(v_sheet->>'subclass',''));
  v_ability:=lower(coalesce(nullif(v_spellcasting->>'castingAbility',''),
    CASE v_class
      WHEN 'Bard' THEN 'cha' WHEN 'Cleric' THEN 'wis' WHEN 'Druid' THEN 'wis'
      WHEN 'Paladin' THEN 'cha' WHEN 'Ranger' THEN 'wis' WHEN 'Sorcerer' THEN 'cha'
      WHEN 'Warlock' THEN 'cha' WHEN 'Wizard' THEN 'int'
      WHEN 'Fighter' THEN CASE WHEN v_subclass='eldritch_knight' THEN 'int' ELSE NULL END
      WHEN 'Rogue' THEN CASE WHEN v_subclass='arcane_trickster' THEN 'int' ELSE NULL END
      ELSE NULL END));
  IF v_ability IS NULL OR v_ability NOT IN ('str','dex','con','int','wis','cha')
     OR coalesce(v_sheet->'abilityScores'->>v_ability,'') !~ '^[0-9]{1,2}$' THEN
    RAISE EXCEPTION 'S02_SPELL_ATTACK_ABILITY_UNAVAILABLE';
  END IF;
  v_score:=(v_sheet->'abilityScores'->>v_ability)::integer;
  IF v_score NOT BETWEEN 3 AND 30 THEN RAISE EXCEPTION 'S02_SPELL_ATTACK_ABILITY_SCORE_INVALID'; END IF;
  v_modifier:=floor((v_score-10)::numeric/2)::integer;
  v_proficiency:=2+floor((v_level-1)::numeric/4)::integer;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_SPELL_ATTACK_ACTIVE_V5_ENCOUNTER_REQUIRED'; END IF;
  IF v_encounter.initiative_state->>'current_actor_id'<>v_member::text THEN
    RAISE EXCEPTION 'S02_SPELL_ATTACK_NOT_PLAYERS_TURN';
  END IF;

  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_SPELL_ATTACK_TURN_ECONOMY_NOT_INITIALIZED'; END IF;
  IF (v_spell.casting_time_kind='action' AND v_turn.action_used)
     OR (v_spell.casting_time_kind='bonus_action' AND v_turn.bonus_action_used)
     OR v_spell.casting_time_kind NOT IN ('action','bonus_action') THEN
    RAISE EXCEPTION 'S02_SPELL_ATTACK_ACTION_ECONOMY_UNAVAILABLE';
  END IF;

  SELECT * INTO v_attacker
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text FOR UPDATE;
  IF NOT FOUND OR v_attacker.actor_type<>'player' THEN
    RAISE EXCEPTION 'S02_SPELL_ATTACK_ACTOR_NOT_IN_ENCOUNTER';
  END IF;
  SELECT * INTO v_target
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_target_id FOR SHARE;
  IF NOT FOUND OR v_target.actor_id=v_member::text OR v_target.hit_points<=0
     OR EXISTS (
       SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) condition(value)
        WHERE lower(coalesce(condition.value->>'condition_id',
          condition.value->>'conditionId',condition.value #>> '{}'))='unconscious'
     ) THEN
    RAISE EXCEPTION 'S02_SPELL_ATTACK_TARGET_NOT_VALID';
  END IF;

  v_target_ac:=v_target.armor_class;
  v_natural_a:=1+floor(random()*20)::integer;
  v_natural_b:=CASE WHEN v_mode='normal' THEN NULL ELSE 1+floor(random()*20)::integer END;
  v_natural:=CASE v_mode WHEN 'advantage' THEN greatest(v_natural_a,v_natural_b)
    WHEN 'disadvantage' THEN least(v_natural_a,v_natural_b) ELSE v_natural_a END;
  v_attack_total:=v_natural+v_modifier+v_proficiency;
  v_critical:=v_natural=20;
  v_hit:=v_natural=20 OR (v_natural<>1 AND v_attack_total>=v_target_ac);
  v_dice:=CASE WHEN v_natural_b IS NULL THEN jsonb_build_array(v_natural_a)
    ELSE jsonb_build_array(v_natural_a,v_natural_b) END;

  IF v_hit THEN
    v_damage_dice_count:=v_dice_count*CASE WHEN v_critical THEN 2 ELSE 1 END;
    FOR v_ordinality IN 1..v_damage_dice_count LOOP
      v_die_roll:=1+floor(random()*v_dice_sides)::integer;
      v_damage_sum:=v_damage_sum+v_die_roll;
      v_damage_dice:=v_damage_dice||jsonb_build_array(v_die_roll);
    END LOOP;
    v_damage_total:=v_damage_sum;
  END IF;

  v_action_id:=gen_random_uuid();
  v_permit_id:=gen_random_uuid();
  INSERT INTO gm_s02.permits(
    id,room_id,member_id,action_id,turn_no,ability,skill,mode,
    expires_at,content_hash,sheet_revision
  ) VALUES (
    v_permit_id,v_room.id,v_member,v_action_id,v_room.turn_no,v_ability,NULL,v_mode,
    now()+interval '5 minutes',
    encode(sha256(convert_to(v_message.id::text||'|'||v_marker::text||'|'||v_member::text||'|'||
      v_target_id||'|'||v_spell_id||'|'||v_effect_id||'|'||v_slot_level::text,'UTF8')),'hex'),
    v_binding.revision
  );
  v_receipt_id:=gen_random_uuid();
  v_request_result:=jsonb_build_object(
    'receipt_id',v_receipt_id,'action_id',v_action_id,'permit_id',v_permit_id,
    'request_kind','spell_attack',
    'result',jsonb_build_object(
      'roll_kind','spell_attack',
      'spell_id',v_spell_id,'effect_id',v_effect_id,'damage_effect_id',v_damage_recipe->>'effect_id','slot_level',v_slot_level,
      'dice',v_dice,'natural',v_natural,'natural_20',v_critical,'natural_1',v_natural=1,
      'ability',v_ability,'ability_modifier',v_modifier,'proficiency_bonus',v_proficiency,
      'modifier',v_modifier+v_proficiency,'total',v_attack_total,
      'target_actor_id',v_target_id,'target_ac',v_target_ac,'hit',v_hit,'critical',v_critical,
      'damage_dice_formula',v_damage_formula,
      'damage_dice',v_damage_dice,'damage_dice_total',v_damage_sum,
      'damage_type',v_selected_damage_type,'damage_total',v_damage_total,
      'mode',v_mode,'encounter_id',v_encounter.encounter_id,
      'encounter_revision',v_encounter.revision,
      'sheet_revision',v_binding.revision,'turn_no',v_room.turn_no
    )
  );
  INSERT INTO gm_s02.receipts(
    id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at
  ) VALUES (
    v_receipt_id,v_permit_id,v_room.id,v_member,v_action_id,v_room.turn_no,
    v_request_result->'result',now()+interval '1 year',now()
  );
  v_message_text:=format('Büyü saldırısı · %s · D20 [%s] · %s%s = %s · Hedef AC %s · %s%s',
    v_spell.name_tr,
    array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_dice)),', '),
    CASE WHEN v_modifier+v_proficiency>=0 THEN '+' ELSE '−' END,
    abs(v_modifier+v_proficiency),v_attack_total,v_target_ac,
    CASE WHEN v_hit THEN 'İSABET' ELSE 'ISKA' END,
    CASE WHEN v_hit THEN format(' · Hasar [%s] = %s %s',
      array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_damage_dice)),', '),
      v_damage_total,v_selected_damage_type) ELSE '' END
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_message_text,'party');

  v_output:=v_request_result||jsonb_build_object(
    'request_kind','spell_attack','gm_message_id',v_message.id,
    'marker_index',v_marker,'roll_message',v_message_text
  );
  INSERT INTO gm_s02.roll_requests(
    room_id,member_id,gm_message_id,request_kind,marker_index,permit_id,rpc_result
  ) VALUES(v_room.id,v_member,v_message.id,'spell_attack',v_marker,v_permit_id,v_output);
  RETURN v_output;
END;
$fn$;

REVOKE ALL ON FUNCTION public.s02_roll_gm_spell_attack_v1(text,text,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_spell_attack_v1(text,text,integer) TO authenticated;

CREATE OR REPLACE FUNCTION public.gm_v5_cast_spell_owner_v1(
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
  v_spell gm_combat.spell_catalog_v1%ROWTYPE;
  v_receipt gm_s02.receipts%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_request jsonb;
  v_roll jsonb;
  v_attack_recipe jsonb;
  v_damage_recipe jsonb;
  v_attacks jsonb := '[]'::jsonb;
  v_effects jsonb := '[]'::jsonb;
  v_attack_instance text;
  v_target_id text;
  v_damage_total integer;
  v_damage_sum integer;
  v_result jsonb;
BEGIN
  SELECT * INTO v_spell
    FROM gm_combat.spell_catalog_v1
   WHERE spell_id=p_spell_id AND status='verified' AND ruleset='dnd5e-2014'
   FOR SHARE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','not_found',
      'error_code','SPELL_NOT_IN_VERIFIED_CATALOGUE');
  END IF;

  IF p_s02_receipt_id IS NULL THEN
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
       WHERE value->>'kind'='attack' AND value->'trigger'->>'event_type'='spell_cast'
    ) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','S02_SPELL_ATTACK_RECEIPT_REQUIRED');
    END IF;
    RETURN public.gm_v5_cast_spell_v1(
      p_room_id,p_world_id,p_campaign_id,p_encounter_id,
      p_expected_revision,p_expected_character_revision,p_expected_turn_revision,
      p_gm_user_id,p_caster_member_id,p_command_id,p_operation_id,p_request_id,
      p_idempotency_key,p_request_digest,p_spell_id,p_slot_level,
      p_components_validated,p_attack_results,p_effects
    );
  END IF;

  SELECT * INTO v_receipt
    FROM gm_s02.receipts
   WHERE id=p_s02_receipt_id AND room_id=p_room_id AND member_id=p_caster_member_id
   FOR UPDATE;
  IF NOT FOUND OR v_receipt.consumed_at IS NULL OR v_receipt.expires_at<=clock_timestamp() THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_RECEIPT_INVALID');
  END IF;

  IF v_receipt.spell_cast_applied_at IS NOT NULL THEN
    IF v_receipt.spell_cast_operation_id IS DISTINCT FROM p_operation_id THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
        'error_code','S02_SPELL_ATTACK_RECEIPT_ALREADY_CONSUMED');
    END IF;
    RETURN jsonb_set(coalesce(v_receipt.spell_cast_apply_result,
      jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','duplicate',
        'receipt_id',p_s02_receipt_id)),'{status}','"duplicate"'::jsonb,true)
      || jsonb_build_object('s02_spell_receipt_id',p_s02_receipt_id,'roll_authority','s02_server');
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_caster_member_id
   FOR UPDATE;
  IF NOT FOUND OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_binding.revision IS DISTINCT FROM p_expected_character_revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_ATTACK_CHARACTER_REVISION_CHANGED');
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND status='active'
   FOR UPDATE;
  IF NOT FOUND OR v_encounter.revision IS DISTINCT FROM p_expected_revision
     OR v_encounter.encounter_id IS DISTINCT FROM (v_receipt.result->>'encounter_id')::uuid
     OR (v_receipt.result->>'encounter_revision')::bigint IS DISTINCT FROM p_expected_revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_ATTACK_ENCOUNTER_REVISION_CHANGED');
  END IF;

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_caster_member_id::text
   FOR UPDATE;
  IF NOT FOUND OR v_turn.revision IS DISTINCT FROM p_expected_turn_revision
     OR v_turn.turn_id::text IS DISTINCT FROM v_encounter.initiative_state->>'turn_id'
     OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM p_caster_member_id::text THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_ATTACK_TURN_CHANGED');
  END IF;

  v_roll:=v_receipt.result;
  IF v_roll->>'roll_kind'<>'spell_attack'
     OR v_roll->>'spell_id' IS DISTINCT FROM p_spell_id
     OR (v_roll->>'slot_level')::integer IS DISTINCT FROM p_slot_level
     OR v_roll->>'encounter_id' IS DISTINCT FROM p_encounter_id::text
     OR (v_roll->>'sheet_revision')::bigint IS DISTINCT FROM v_binding.revision
     OR (v_roll->>'turn_no')::integer IS DISTINCT FROM v_receipt.turn_no
     OR v_receipt.turn_no IS DISTINCT FROM (SELECT turn_no FROM public.dnd_rooms WHERE id=p_room_id) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_RECEIPT_BINDING_INVALID');
  END IF;

  SELECT rpc_result INTO v_request
    FROM gm_s02.roll_requests
   WHERE room_id=p_room_id AND member_id=p_caster_member_id
     AND permit_id=v_receipt.permit_id AND request_kind='spell_attack'
   FOR UPDATE;
  IF v_request IS NULL
     OR v_request->>'request_kind'<>'spell_attack'
     OR (v_request->>'receipt_id')::uuid IS DISTINCT FROM p_s02_receipt_id
     OR v_request->'result' IS DISTINCT FROM v_receipt.result THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_REQUEST_RECEIPT_MISMATCH');
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM gm_s02.permits permit
     WHERE permit.id=v_receipt.permit_id AND permit.room_id=p_room_id
       AND permit.member_id=p_caster_member_id
       AND permit.sheet_revision=v_binding.revision
       AND permit.revoked_at IS NULL
  ) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_PERMIT_INVALID');
  END IF;

  SELECT value INTO v_attack_recipe
    FROM jsonb_array_elements(v_spell.effect_recipes)
   WHERE value->>'effect_id'=v_roll->>'effect_id'
     AND value->>'kind'='attack'
     AND value->'trigger'->>'event_type'='spell_cast'
   LIMIT 1;
  IF v_attack_recipe IS NULL THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_EFFECT_MISMATCH');
  END IF;
  SELECT value INTO v_damage_recipe
    FROM jsonb_array_elements(v_spell.effect_recipes)
   WHERE value->>'effect_id'=v_roll->>'damage_effect_id'
     AND ((value->>'kind'='attack' AND value->>'effect_id'=v_roll->>'effect_id')
       OR (value->>'kind'='damage'
         AND value->'trigger'->>'event_type'='attack_resolved'
         AND value->'trigger'->>'armed_by_effect_id'=v_roll->>'effect_id'
         AND value->'target'->>'role'='original_target'))
   LIMIT 1;
  IF v_damage_recipe IS NULL
     OR lower(coalesce(v_damage_recipe->'damage'->>'type',''))<>lower(coalesce(v_roll->>'damage_type','')) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_DAMAGE_EFFECT_MISMATCH');
  END IF;

  v_target_id:=v_roll->>'target_actor_id';
  IF NOT EXISTS (
    SELECT 1 FROM gm_combat.combatant_states target
     WHERE target.room_id=p_room_id AND target.encounter_id=p_encounter_id
       AND target.actor_id=v_target_id AND target.armor_class=(v_roll->>'target_ac')::integer
       AND target.hit_points>0
  ) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_ATTACK_TARGET_CHANGED');
  END IF;
  IF (v_roll->>'natural')::integer NOT BETWEEN 1 AND 20
     OR (v_roll->>'total')::integer<>(v_roll->>'natural')::integer+
       (v_roll->>'ability_modifier')::integer+(v_roll->>'proficiency_bonus')::integer
     OR coalesce(v_roll->>'damage_total','') !~ '^[0-9]{1,5}$'
     OR coalesce(v_roll->>'damage_dice_total','') !~ '^[0-9]{1,5}$' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_DICE_RESULT_INVALID');
  END IF;
  SELECT coalesce(sum(value::integer),0) INTO v_damage_sum
    FROM jsonb_array_elements_text(coalesce(v_roll->'damage_dice','[]'::jsonb)) dice(value);
  v_damage_total:=(v_roll->>'damage_total')::integer;
  IF v_damage_sum<>(v_roll->>'damage_dice_total')::integer THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_DAMAGE_TOTAL_INVALID');
  END IF;
  -- Hit/miss and natural-1/20 are independently rechecked by the cast owner
  -- against the same live AC and the approved spellcasting ability.
  IF (v_roll->>'hit')::boolean THEN
    IF v_damage_sum<>v_damage_total OR jsonb_array_length(v_roll->'damage_dice')=0 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','S02_SPELL_ATTACK_DAMAGE_TOTAL_INVALID');
    END IF;
  ELSIF v_damage_total<>0 OR jsonb_array_length(v_roll->'damage_dice')<>0 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_MISS_HAS_DAMAGE');
  END IF;

  v_attack_instance:=v_roll->>'effect_id'||':attack:1';
  v_attacks:=jsonb_build_array(jsonb_build_object(
    'effect_id',v_roll->>'effect_id',
    'attack_instance_id',v_attack_instance,
    'target_actor_id',v_target_id,
    'natural',(v_roll->>'natural')::integer,
    'total',(v_roll->>'total')::integer
  ));
  IF (v_roll->>'hit')::boolean THEN
    v_effects:=jsonb_build_array(jsonb_build_object(
      'effect_id',v_damage_recipe->>'effect_id',
      'target_actor_id',v_target_id,
      'amount',v_damage_total,
      'damage_type',lower(v_roll->>'damage_type'),
      'attack_instance_id',v_attack_instance
    ));
  END IF;

  v_result:=public.gm_v5_cast_spell_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,
    p_expected_revision,p_expected_character_revision,p_expected_turn_revision,
    p_gm_user_id,p_caster_member_id,p_command_id,p_operation_id,p_request_id,
    p_idempotency_key,p_request_digest,p_spell_id,p_slot_level,
    p_components_validated,v_attacks,v_effects
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN
    RETURN v_result;
  END IF;

  UPDATE gm_s02.receipts
     SET spell_cast_applied_at=clock_timestamp(),
         spell_cast_operation_id=p_operation_id,
         spell_cast_apply_result=v_result
   WHERE id=p_s02_receipt_id AND room_id=p_room_id AND member_id=p_caster_member_id;

  RETURN v_result||jsonb_build_object('s02_spell_receipt_id',p_s02_receipt_id,
    'roll_authority','s02_server','spell_attack',v_roll);
END;
$fn$;

ALTER FUNCTION public.gm_v5_cast_spell_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb,uuid)
  FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_cast_spell_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb,uuid)
  TO service_role;

-- Raw GM-attested attack totals are no longer callable by the service-role API.
-- The Combat Owner must call gm_v5_cast_spell_owner_v1, which requires an S-02
-- receipt for every immediate spell attack effect.
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb)
  FROM service_role;

NOTIFY pgrst,'reload schema';
COMMIT;

     AND (value->>'at_level')::integer<=v_level
     AND value->>'dice' IS NOT NULL
   ORDER BY (value->>'at_level')::integer DESC
   LIMIT 1;

  IF v_damage_formula IS NULL OR v_damage_formula='' THEN
    v_damage_formula:=v_damage_recipe->'damage'->>'dice';
  END IF;
  v_slot_damage_formula:=v_damage_recipe->'damage'->'per_slot_level'->>'dice';
  IF v_spell.spell_level>0 AND v_slot_level>v_spell.spell_level THEN
    v_extra_dice_count:=v_slot_level-v_spell.spell_level;
  END IF;
  v_dice_match:=regexp_match(v_damage_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');
  IF v_dice_match IS NULL THEN RAISE EXCEPTION 'S02_SPELL_ATTACK_DAMAGE_FORMULA_UNSUPPORTED'; END IF;
  v_dice_count:=v_dice_match[1]::integer;
  v_dice_sides:=v_dice_match[2]::integer;
  IF v_extra_dice_count>0 THEN
    v_slot_dice_match:=regexp_match(v_slot_damage_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');
    IF v_slot_dice_match IS NULL OR v_slot_dice_match[2]::integer<>v_dice_sides THEN
      RAISE EXCEPTION 'S02_SPELL_ATTACK_UPCAST_FORMULA_UNSUPPORTED';
    END IF;
    v_dice_count:=v_dice_count+(v_slot_dice_match[1]::integer*v_extra_dice_count);
  END IF;
  IF v_dice_count NOT BETWEEN 1 AND 30 THEN
    RAISE EXCEPTION 'S02_SPELL_ATTACK_DAMAGE_DICE_LIMIT';
  END IF;

  v_spellcasting:=coalesce(v_sheet->'spellcasting','{}'::jsonb);
  v_class:=coalesce(v_sheet->>'class','');
  v_subclass:=lower(coalesce(v_sheet->>'subclass',''));
  v_ability:=lower(coalesce(nullif(v_spellcasting->>'castingAbility',''),
    CASE v_class
      WHEN 'Bard' THEN 'cha' WHEN 'Cleric' THEN 'wis' WHEN 'Druid' THEN 'wis'
      WHEN 'Paladin' THEN 'cha' WHEN 'Ranger' THEN 'wis' WHEN 'Sorcerer' THEN 'cha'
      WHEN 'Warlock' THEN 'cha' WHEN 'Wizard' THEN 'int'
      WHEN 'Fighter' THEN CASE WHEN v_subclass='eldritch_knight' THEN 'int' ELSE NULL END
      WHEN 'Rogue' THEN CASE WHEN v_subclass='arcane_trickster' THEN 'int' ELSE NULL END
      ELSE NULL END));
  IF v_ability IS NULL OR v_ability NOT IN ('str','dex','con','int','wis','cha')
     OR coalesce(v_sheet->'abilityScores'->>v_ability,'') !~ '^[0-9]{1,2}$' THEN
    RAISE EXCEPTION 'S02_SPELL_ATTACK_ABILITY_UNAVAILABLE';
  END IF;
  v_score:=(v_sheet->'abilityScores'->>v_ability)::integer;
  IF v_score NOT BETWEEN 3 AND 30 THEN RAISE EXCEPTION 'S02_SPELL_ATTACK_ABILITY_SCORE_INVALID'; END IF;
  v_modifier:=floor((v_score-10)::numeric/2)::integer;
  v_proficiency:=2+floor((v_level-1)::numeric/4)::integer;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_SPELL_ATTACK_ACTIVE_V5_ENCOUNTER_REQUIRED'; END IF;
  IF v_encounter.initiative_state->>'current_actor_id'<>v_member::text THEN
    RAISE EXCEPTION 'S02_SPELL_ATTACK_NOT_PLAYERS_TURN';
  END IF;

  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_SPELL_ATTACK_TURN_ECONOMY_NOT_INITIALIZED'; END IF;
  IF (v_spell.casting_time_kind='action' AND v_turn.action_used)
     OR (v_spell.casting_time_kind='bonus_action' AND v_turn.bonus_action_used)
     OR v_spell.casting_time_kind NOT IN ('action','bonus_action') THEN
    RAISE EXCEPTION 'S02_SPELL_ATTACK_ACTION_ECONOMY_UNAVAILABLE';
  END IF;

  SELECT * INTO v_attacker
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text FOR UPDATE;
  IF NOT FOUND OR v_attacker.actor_type<>'player' THEN
    RAISE EXCEPTION 'S02_SPELL_ATTACK_ACTOR_NOT_IN_ENCOUNTER';
  END IF;
  SELECT * INTO v_target
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_target_id FOR SHARE;
  IF NOT FOUND OR v_target.actor_id=v_member::text OR v_target.hit_points<=0
     OR EXISTS (
       SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) condition(value)
        WHERE lower(coalesce(condition.value->>'condition_id',
          condition.value->>'conditionId',condition.value #>> '{}'))='unconscious'
     ) THEN
    RAISE EXCEPTION 'S02_SPELL_ATTACK_TARGET_NOT_VALID';
  END IF;

  v_target_ac:=v_target.armor_class;
  v_natural_a:=1+floor(random()*20)::integer;
  v_natural_b:=CASE WHEN v_mode='normal' THEN NULL ELSE 1+floor(random()*20)::integer END;
  v_natural:=CASE v_mode WHEN 'advantage' THEN greatest(v_natural_a,v_natural_b)
    WHEN 'disadvantage' THEN least(v_natural_a,v_natural_b) ELSE v_natural_a END;
  v_attack_total:=v_natural+v_modifier+v_proficiency;
  v_critical:=v_natural=20;
  v_hit:=v_natural=20 OR (v_natural<>1 AND v_attack_total>=v_target_ac);
  v_dice:=CASE WHEN v_natural_b IS NULL THEN jsonb_build_array(v_natural_a)
    ELSE jsonb_build_array(v_natural_a,v_natural_b) END;

  IF v_hit THEN
    v_damage_dice_count:=v_dice_count*CASE WHEN v_critical THEN 2 ELSE 1 END;
    FOR v_ordinality IN 1..v_damage_dice_count LOOP
      v_die_roll:=1+floor(random()*v_dice_sides)::integer;
      v_damage_sum:=v_damage_sum+v_die_roll;
      v_damage_dice:=v_damage_dice||jsonb_build_array(v_die_roll);
    END LOOP;
    v_damage_total:=v_damage_sum;
  END IF;

  v_action_id:=gen_random_uuid();
  v_permit_id:=gen_random_uuid();
  INSERT INTO gm_s02.permits(
    id,room_id,member_id,action_id,turn_no,ability,skill,mode,
    expires_at,content_hash,sheet_revision
  ) VALUES (
    v_permit_id,v_room.id,v_member,v_action_id,v_room.turn_no,v_ability,NULL,v_mode,
    now()+interval '5 minutes',
    encode(sha256(convert_to(v_message.id::text||'|'||v_marker::text||'|'||v_member::text||'|'||
      v_target_id||'|'||v_spell_id||'|'||v_effect_id||'|'||v_slot_level::text,'UTF8')),'hex'),
    v_binding.revision
  );
  v_receipt_id:=gen_random_uuid();
  v_request_result:=jsonb_build_object(
    'receipt_id',v_receipt_id,'action_id',v_action_id,'permit_id',v_permit_id,
    'request_kind','spell_attack',
    'result',jsonb_build_object(
      'roll_kind','spell_attack',
      'spell_id',v_spell_id,'effect_id',v_effect_id,'slot_level',v_slot_level,
      'dice',v_dice,'natural',v_natural,'natural_20',v_critical,'natural_1',v_natural=1,
      'ability',v_ability,'ability_modifier',v_modifier,'proficiency_bonus',v_proficiency,
      'modifier',v_modifier+v_proficiency,'total',v_attack_total,
      'target_actor_id',v_target_id,'target_ac',v_target_ac,'hit',v_hit,'critical',v_critical,
      'damage_dice_formula',v_damage_formula,
      'damage_dice',v_damage_dice,'damage_dice_total',v_damage_sum,
      'damage_type',v_selected_damage_type,'damage_total',v_damage_total,
      'mode',v_mode,'encounter_id',v_encounter.encounter_id,
      'encounter_revision',v_encounter.revision,
      'sheet_revision',v_binding.revision,'turn_no',v_room.turn_no
    )
  );
  INSERT INTO gm_s02.receipts(
    id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at
  ) VALUES (
    v_receipt_id,v_permit_id,v_room.id,v_member,v_action_id,v_room.turn_no,
    v_request_result->'result',now()+interval '1 year',now()
  );
  v_message_text:=format('Büyü saldırısı · %s · D20 [%s] · %s%s = %s · Hedef AC %s · %s%s',
    v_spell.name_tr,
    array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_dice)),', '),
    CASE WHEN v_modifier+v_proficiency>=0 THEN '+' ELSE '−' END,
    abs(v_modifier+v_proficiency),v_attack_total,v_target_ac,
    CASE WHEN v_hit THEN 'İSABET' ELSE 'ISKA' END,
    CASE WHEN v_hit THEN format(' · Hasar [%s] = %s %s',
      array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_damage_dice)),', '),
      v_damage_total,v_selected_damage_type) ELSE '' END
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_message_text,'party');

  v_output:=v_request_result||jsonb_build_object(
    'request_kind','spell_attack','gm_message_id',v_message.id,
    'marker_index',v_marker,'roll_message',v_message_text
  );
  INSERT INTO gm_s02.roll_requests(
    room_id,member_id,gm_message_id,request_kind,marker_index,permit_id,rpc_result
  ) VALUES(v_room.id,v_member,v_message.id,'spell_attack',v_marker,v_permit_id,v_output);
  RETURN v_output;
END;
$fn$;

REVOKE ALL ON FUNCTION public.s02_roll_gm_spell_attack_v1(text,text,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_spell_attack_v1(text,text,integer) TO authenticated;

CREATE OR REPLACE FUNCTION public.gm_v5_cast_spell_owner_v1(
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
  v_spell gm_combat.spell_catalog_v1%ROWTYPE;
  v_receipt gm_s02.receipts%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_request jsonb;
  v_roll jsonb;
  v_attack_recipe jsonb;
  v_damage_recipe jsonb;
  v_attacks jsonb := '[]'::jsonb;
  v_effects jsonb := '[]'::jsonb;
  v_attack_instance text;
  v_target_id text;
  v_damage_total integer;
  v_damage_sum integer;
  v_result jsonb;
BEGIN
  SELECT * INTO v_spell
    FROM gm_combat.spell_catalog_v1
   WHERE spell_id=p_spell_id AND status='verified' AND ruleset='dnd5e-2014'
   FOR SHARE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','not_found',
      'error_code','SPELL_NOT_IN_VERIFIED_CATALOGUE');
  END IF;

  IF p_s02_receipt_id IS NULL THEN
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
       WHERE value->>'kind'='attack' AND value->'trigger'->>'event_type'='spell_cast'
    ) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','S02_SPELL_ATTACK_RECEIPT_REQUIRED');
    END IF;
    RETURN public.gm_v5_cast_spell_v1(
      p_room_id,p_world_id,p_campaign_id,p_encounter_id,
      p_expected_revision,p_expected_character_revision,p_expected_turn_revision,
      p_gm_user_id,p_caster_member_id,p_command_id,p_operation_id,p_request_id,
      p_idempotency_key,p_request_digest,p_spell_id,p_slot_level,
      p_components_validated,p_attack_results,p_effects
    );
  END IF;

  SELECT * INTO v_receipt
    FROM gm_s02.receipts
   WHERE id=p_s02_receipt_id AND room_id=p_room_id AND member_id=p_caster_member_id
   FOR UPDATE;
  IF NOT FOUND OR v_receipt.consumed_at IS NULL OR v_receipt.expires_at<=clock_timestamp() THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_RECEIPT_INVALID');
  END IF;

  IF v_receipt.spell_cast_applied_at IS NOT NULL THEN
    IF v_receipt.spell_cast_operation_id IS DISTINCT FROM p_operation_id THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
        'error_code','S02_SPELL_ATTACK_RECEIPT_ALREADY_CONSUMED');
    END IF;
    RETURN coalesce(v_receipt.spell_cast_apply_result,
      jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','duplicate',
        'receipt_id',p_s02_receipt_id));
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_caster_member_id
   FOR UPDATE;
  IF NOT FOUND OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_binding.revision IS DISTINCT FROM p_expected_character_revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_ATTACK_CHARACTER_REVISION_CHANGED');
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND status='active'
   FOR UPDATE;
  IF NOT FOUND OR v_encounter.revision IS DISTINCT FROM p_expected_revision
     OR v_encounter.encounter_id IS DISTINCT FROM (v_receipt.result->>'encounter_id')::uuid
     OR (v_receipt.result->>'encounter_revision')::bigint IS DISTINCT FROM p_expected_revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_ATTACK_ENCOUNTER_REVISION_CHANGED');
  END IF;

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_caster_member_id::text
   FOR UPDATE;
  IF NOT FOUND OR v_turn.revision IS DISTINCT FROM p_expected_turn_revision
     OR v_turn.turn_id::text IS DISTINCT FROM v_encounter.initiative_state->>'turn_id'
     OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM p_caster_member_id::text THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_ATTACK_TURN_CHANGED');
  END IF;

  v_roll:=v_receipt.result;
  IF v_roll->>'roll_kind'<>'spell_attack'
     OR v_roll->>'spell_id' IS DISTINCT FROM p_spell_id
     OR (v_roll->>'slot_level')::integer IS DISTINCT FROM p_slot_level
     OR v_roll->>'encounter_id' IS DISTINCT FROM p_encounter_id::text
     OR (v_roll->>'sheet_revision')::bigint IS DISTINCT FROM v_binding.revision
     OR (v_roll->>'turn_no')::integer IS DISTINCT FROM v_receipt.turn_no
     OR v_receipt.turn_no IS DISTINCT FROM (SELECT turn_no FROM public.dnd_rooms WHERE id=p_room_id) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_RECEIPT_BINDING_INVALID');
  END IF;

  SELECT rpc_result INTO v_request
    FROM gm_s02.roll_requests
   WHERE room_id=p_room_id AND member_id=p_caster_member_id
     AND permit_id=v_receipt.permit_id AND request_kind='spell_attack'
   FOR UPDATE;
  IF v_request IS NULL
     OR v_request->>'request_kind'<>'spell_attack'
     OR (v_request->>'receipt_id')::uuid IS DISTINCT FROM p_s02_receipt_id
     OR v_request->'result' IS DISTINCT FROM v_receipt.result THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_REQUEST_RECEIPT_MISMATCH');
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM gm_s02.permits permit
     WHERE permit.id=v_receipt.permit_id AND permit.room_id=p_room_id
       AND permit.member_id=p_caster_member_id
       AND permit.sheet_revision=v_binding.revision
       AND permit.revoked_at IS NULL
  ) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_PERMIT_INVALID');
  END IF;

  SELECT value INTO v_attack_recipe
    FROM jsonb_array_elements(v_spell.effect_recipes)
   WHERE value->>'effect_id'=v_roll->>'effect_id'
     AND value->>'kind'='attack'
     AND value->'trigger'->>'event_type'='spell_cast'
   LIMIT 1;
  IF v_attack_recipe IS NULL THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_EFFECT_MISMATCH');
  END IF;
  SELECT value INTO v_damage_recipe
    FROM jsonb_array_elements(v_spell.effect_recipes)
   WHERE value->>'kind'='damage'
     AND value->'trigger'->>'event_type'='attack_resolved'
     AND value->'trigger'->>'armed_by_effect_id'=v_roll->>'effect_id'
     AND value->'target'->>'role'='original_target'
   LIMIT 1;
  IF v_damage_recipe IS NULL
     OR lower(coalesce(v_damage_recipe->'damage'->>'type',''))<>lower(coalesce(v_roll->>'damage_type','')) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_DAMAGE_EFFECT_MISMATCH');
  END IF;

  v_target_id:=v_roll->>'target_actor_id';
  IF NOT EXISTS (
    SELECT 1 FROM gm_combat.combatant_states target
     WHERE target.room_id=p_room_id AND target.encounter_id=p_encounter_id
       AND target.actor_id=v_target_id AND target.armor_class=(v_roll->>'target_ac')::integer
       AND target.hit_points>0
  ) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_ATTACK_TARGET_CHANGED');
  END IF;
  IF (v_roll->>'natural')::integer NOT BETWEEN 1 AND 20
     OR (v_roll->>'total')::integer<>(v_roll->>'natural')::integer+
       (v_roll->>'ability_modifier')::integer+(v_roll->>'proficiency_bonus')::integer
     OR coalesce(v_roll->>'damage_total','') !~ '^[0-9]{1,5}$'
     OR coalesce(v_roll->>'damage_dice_total','') !~ '^[0-9]{1,5}$' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_DICE_RESULT_INVALID');
  END IF;
  SELECT coalesce(sum(value::integer),0) INTO v_damage_sum
    FROM jsonb_array_elements_text(coalesce(v_roll->'damage_dice','[]'::jsonb)) dice(value);
  v_damage_total:=(v_roll->>'damage_total')::integer;
  IF v_damage_sum<>(v_roll->>'damage_dice_total')::integer THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_DAMAGE_TOTAL_INVALID');
  END IF;
  -- Hit/miss and natural-1/20 are independently rechecked by the cast owner
  -- against the same live AC and the approved spellcasting ability.
  IF (v_roll->>'hit')::boolean THEN
    IF v_damage_sum<>v_damage_total OR jsonb_array_length(v_roll->'damage_dice')=0 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','S02_SPELL_ATTACK_DAMAGE_TOTAL_INVALID');
    END IF;
  ELSIF v_damage_total<>0 OR jsonb_array_length(v_roll->'damage_dice')<>0 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_MISS_HAS_DAMAGE');
  END IF;

  v_attack_instance:=v_roll->>'effect_id'||':attack:1';
  v_attacks:=jsonb_build_array(jsonb_build_object(
    'effect_id',v_roll->>'effect_id',
    'attack_instance_id',v_attack_instance,
    'target_actor_id',v_target_id,
    'natural',(v_roll->>'natural')::integer,
    'total',(v_roll->>'total')::integer
  ));
  IF (v_roll->>'hit')::boolean THEN
    v_effects:=jsonb_build_array(jsonb_build_object(
      'effect_id',v_damage_recipe->>'effect_id',
      'target_actor_id',v_target_id,
      'amount',v_damage_total,
      'damage_type',lower(v_roll->>'damage_type'),
      'attack_instance_id',v_attack_instance
    ));
  END IF;

  v_result:=public.gm_v5_cast_spell_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,
    p_expected_revision,p_expected_character_revision,p_expected_turn_revision,
    p_gm_user_id,p_caster_member_id,p_command_id,p_operation_id,p_request_id,
    p_idempotency_key,p_request_digest,p_spell_id,p_slot_level,
    p_components_validated,v_attacks,v_effects
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN
    RETURN v_result;
  END IF;

  UPDATE gm_s02.receipts
     SET spell_cast_applied_at=clock_timestamp(),
         spell_cast_operation_id=p_operation_id,
         spell_cast_apply_result=v_result
   WHERE id=p_s02_receipt_id AND room_id=p_room_id AND member_id=p_caster_member_id;

  RETURN v_result||jsonb_build_object('s02_spell_receipt_id',p_s02_receipt_id,
    'roll_authority','s02_server','spell_attack',v_roll);
END;
$fn$;

ALTER FUNCTION public.gm_v5_cast_spell_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb,uuid)
  FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_cast_spell_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb,uuid)
  TO service_role;

-- Raw GM-attested attack totals are no longer callable by the service-role API.
-- The Combat Owner must call gm_v5_cast_spell_owner_v1, which requires an S-02
-- receipt for every immediate spell attack effect.
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb)
  FROM service_role;

NOTIFY pgrst,'reload schema';
COMMIT;

     AND (value->>'at_level')::integer<=v_level
     AND value->>'dice' IS NOT NULL
   ORDER BY (value->>'at_level')::integer DESC
   LIMIT 1;
  IF v_damage_formula IS NULL OR v_damage_formula='' THEN
    v_damage_formula:=v_damage_recipe->'damage'->>'dice';
  END IF;
  v_slot_damage_formula:=v_damage_recipe->'damage'->'per_slot_level'->>'dice';
  IF v_spell.spell_level>0 AND v_slot_level>v_spell.spell_level THEN
    v_extra_dice_count:=v_slot_level-v_spell.spell_level;
  END IF;
  v_dice_match:=regexp_match(v_damage_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');
  IF v_dice_match IS NULL THEN RAISE EXCEPTION 'S02_SPELL_ATTACK_DAMAGE_FORMULA_UNSUPPORTED'; END IF;
  v_dice_count:=v_dice_match[1]::integer;
  v_dice_sides:=v_dice_match[2]::integer;
  IF v_extra_dice_count>0 THEN
    v_slot_dice_match:=regexp_match(v_slot_damage_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');
    IF v_slot_dice_match IS NULL OR v_slot_dice_match[2]::integer<>v_dice_sides THEN
      RAISE EXCEPTION 'S02_SPELL_ATTACK_UPCAST_FORMULA_UNSUPPORTED';
    END IF;
    v_dice_count:=v_dice_count+(v_slot_dice_match[1]::integer*v_extra_dice_count);
  END IF;
  IF v_dice_count NOT BETWEEN 1 AND 30 THEN
    RAISE EXCEPTION 'S02_SPELL_ATTACK_DAMAGE_DICE_LIMIT';
  END IF;

  v_spellcasting:=coalesce(v_sheet->'spellcasting','{}'::jsonb);
  v_class:=coalesce(v_sheet->>'class','');
  v_subclass:=lower(coalesce(v_sheet->>'subclass',''));
  v_ability:=lower(coalesce(nullif(v_spellcasting->>'castingAbility',''),
    CASE v_class
      WHEN 'Bard' THEN 'cha' WHEN 'Cleric' THEN 'wis' WHEN 'Druid' THEN 'wis'
      WHEN 'Paladin' THEN 'cha' WHEN 'Ranger' THEN 'wis' WHEN 'Sorcerer' THEN 'cha'
      WHEN 'Warlock' THEN 'cha' WHEN 'Wizard' THEN 'int'
      WHEN 'Fighter' THEN CASE WHEN v_subclass='eldritch_knight' THEN 'int' ELSE NULL END
      WHEN 'Rogue' THEN CASE WHEN v_subclass='arcane_trickster' THEN 'int' ELSE NULL END
      ELSE NULL END));
  IF v_ability IS NULL OR v_ability NOT IN ('str','dex','con','int','wis','cha')
     OR coalesce(v_sheet->'abilityScores'->>v_ability,'') !~ '^[0-9]{1,2}$' THEN
    RAISE EXCEPTION 'S02_SPELL_ATTACK_ABILITY_UNAVAILABLE';
  END IF;
  v_score:=(v_sheet->'abilityScores'->>v_ability)::integer;
  IF v_score NOT BETWEEN 3 AND 30 THEN RAISE EXCEPTION 'S02_SPELL_ATTACK_ABILITY_SCORE_INVALID'; END IF;
  v_modifier:=floor((v_score-10)::numeric/2)::integer;
  v_proficiency:=2+floor((v_level-1)::numeric/4)::integer;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_SPELL_ATTACK_ACTIVE_V5_ENCOUNTER_REQUIRED'; END IF;
  IF v_encounter.initiative_state->>'current_actor_id'<>v_member::text THEN
    RAISE EXCEPTION 'S02_SPELL_ATTACK_NOT_PLAYERS_TURN';
  END IF;

  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_SPELL_ATTACK_TURN_ECONOMY_NOT_INITIALIZED'; END IF;
  IF (v_spell.casting_time_kind='action' AND v_turn.action_used)
     OR (v_spell.casting_time_kind='bonus_action' AND v_turn.bonus_action_used)
     OR v_spell.casting_time_kind NOT IN ('action','bonus_action') THEN
    RAISE EXCEPTION 'S02_SPELL_ATTACK_ACTION_ECONOMY_UNAVAILABLE';
  END IF;

  SELECT * INTO v_attacker
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text FOR UPDATE;
  IF NOT FOUND OR v_attacker.actor_type<>'player' THEN
    RAISE EXCEPTION 'S02_SPELL_ATTACK_ACTOR_NOT_IN_ENCOUNTER';
  END IF;
  SELECT * INTO v_target
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_target_id FOR SHARE;
  IF NOT FOUND OR v_target.actor_id=v_member::text OR v_target.hit_points<=0
     OR EXISTS (
       SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) condition(value)
        WHERE lower(coalesce(condition.value->>'condition_id',
          condition.value->>'conditionId',condition.value #>> '{}'))='unconscious'
     ) THEN
    RAISE EXCEPTION 'S02_SPELL_ATTACK_TARGET_NOT_VALID';
  END IF;

  v_target_ac:=v_target.armor_class;
  v_natural_a:=1+floor(random()*20)::integer;
  v_natural_b:=CASE WHEN v_mode='normal' THEN NULL ELSE 1+floor(random()*20)::integer END;
  v_natural:=CASE v_mode WHEN 'advantage' THEN greatest(v_natural_a,v_natural_b)
    WHEN 'disadvantage' THEN least(v_natural_a,v_natural_b) ELSE v_natural_a END;
  v_attack_total:=v_natural+v_modifier+v_proficiency;
  v_critical:=v_natural=20;
  v_hit:=v_natural=20 OR (v_natural<>1 AND v_attack_total>=v_target_ac);
  v_dice:=CASE WHEN v_natural_b IS NULL THEN jsonb_build_array(v_natural_a)
    ELSE jsonb_build_array(v_natural_a,v_natural_b) END;

  IF v_hit THEN
    v_damage_dice_count:=v_dice_count*CASE WHEN v_critical THEN 2 ELSE 1 END;
    FOR v_ordinality IN 1..v_damage_dice_count LOOP
      v_die_roll:=1+floor(random()*v_dice_sides)::integer;
      v_damage_sum:=v_damage_sum+v_die_roll;
      v_damage_dice:=v_damage_dice||jsonb_build_array(v_die_roll);
    END LOOP;
    v_damage_total:=v_damage_sum;
  END IF;

  v_action_id:=gen_random_uuid();
  v_permit_id:=gen_random_uuid();
  INSERT INTO gm_s02.permits(
    id,room_id,member_id,action_id,turn_no,ability,skill,mode,
    expires_at,content_hash,sheet_revision
  ) VALUES (
    v_permit_id,v_room.id,v_member,v_action_id,v_room.turn_no,v_ability,NULL,v_mode,
    now()+interval '5 minutes',
    encode(sha256(convert_to(v_message.id::text||'|'||v_marker::text||'|'||v_member::text||'|'||
      v_target_id||'|'||v_spell_id||'|'||v_effect_id||'|'||v_slot_level::text,'UTF8')),'hex'),
    v_binding.revision
  );
  v_receipt_id:=gen_random_uuid();
  v_request_result:=jsonb_build_object(
    'receipt_id',v_receipt_id,'action_id',v_action_id,'permit_id',v_permit_id,
    'request_kind','spell_attack',
    'result',jsonb_build_object(
      'roll_kind','spell_attack',
      'spell_id',v_spell_id,'effect_id',v_effect_id,'damage_effect_id',v_damage_recipe->>'effect_id','slot_level',v_slot_level,
      'dice',v_dice,'natural',v_natural,'natural_20',v_critical,'natural_1',v_natural=1,
      'ability',v_ability,'ability_modifier',v_modifier,'proficiency_bonus',v_proficiency,
      'modifier',v_modifier+v_proficiency,'total',v_attack_total,
      'target_actor_id',v_target_id,'target_ac',v_target_ac,'hit',v_hit,'critical',v_critical,
      'damage_dice_formula',v_damage_formula,
      'damage_dice',v_damage_dice,'damage_dice_total',v_damage_sum,
      'damage_type',v_selected_damage_type,'damage_total',v_damage_total,
      'mode',v_mode,'encounter_id',v_encounter.encounter_id,
      'encounter_revision',v_encounter.revision,
      'sheet_revision',v_binding.revision,'turn_no',v_room.turn_no
    )
  );
  INSERT INTO gm_s02.receipts(
    id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at
  ) VALUES (
    v_receipt_id,v_permit_id,v_room.id,v_member,v_action_id,v_room.turn_no,
    v_request_result->'result',now()+interval '1 year',now()
  );
  v_message_text:=format('Büyü saldırısı · %s · D20 [%s] · %s%s = %s · Hedef AC %s · %s%s',
    v_spell.name_tr,
    array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_dice)),', '),
    CASE WHEN v_modifier+v_proficiency>=0 THEN '+' ELSE '−' END,
    abs(v_modifier+v_proficiency),v_attack_total,v_target_ac,
    CASE WHEN v_hit THEN 'İSABET' ELSE 'ISKA' END,
    CASE WHEN v_hit THEN format(' · Hasar [%s] = %s %s',
      array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_damage_dice)),', '),
      v_damage_total,v_selected_damage_type) ELSE '' END
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_message_text,'party');

  v_output:=v_request_result||jsonb_build_object(
    'request_kind','spell_attack','gm_message_id',v_message.id,
    'marker_index',v_marker,'roll_message',v_message_text
  );
  INSERT INTO gm_s02.roll_requests(
    room_id,member_id,gm_message_id,request_kind,marker_index,permit_id,rpc_result
  ) VALUES(v_room.id,v_member,v_message.id,'spell_attack',v_marker,v_permit_id,v_output);
  RETURN v_output;
END;
$fn$;

REVOKE ALL ON FUNCTION public.s02_roll_gm_spell_attack_v1(text,text,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_spell_attack_v1(text,text,integer) TO authenticated;

CREATE OR REPLACE FUNCTION public.gm_v5_cast_spell_owner_v1(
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
  v_spell gm_combat.spell_catalog_v1%ROWTYPE;
  v_receipt gm_s02.receipts%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_request jsonb;
  v_roll jsonb;
  v_attack_recipe jsonb;
  v_damage_recipe jsonb;
  v_attacks jsonb := '[]'::jsonb;
  v_effects jsonb := '[]'::jsonb;
  v_attack_instance text;
  v_target_id text;
  v_damage_total integer;
  v_damage_sum integer;
  v_result jsonb;
BEGIN
  SELECT * INTO v_spell
    FROM gm_combat.spell_catalog_v1
   WHERE spell_id=p_spell_id AND status='verified' AND ruleset='dnd5e-2014'
   FOR SHARE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','not_found',
      'error_code','SPELL_NOT_IN_VERIFIED_CATALOGUE');
  END IF;

  IF p_s02_receipt_id IS NULL THEN
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
       WHERE value->>'kind'='attack' AND value->'trigger'->>'event_type'='spell_cast'
    ) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','S02_SPELL_ATTACK_RECEIPT_REQUIRED');
    END IF;
    RETURN public.gm_v5_cast_spell_v1(
      p_room_id,p_world_id,p_campaign_id,p_encounter_id,
      p_expected_revision,p_expected_character_revision,p_expected_turn_revision,
      p_gm_user_id,p_caster_member_id,p_command_id,p_operation_id,p_request_id,
      p_idempotency_key,p_request_digest,p_spell_id,p_slot_level,
      p_components_validated,p_attack_results,p_effects
    );
  END IF;

  SELECT * INTO v_receipt
    FROM gm_s02.receipts
   WHERE id=p_s02_receipt_id AND room_id=p_room_id AND member_id=p_caster_member_id
   FOR UPDATE;
  IF NOT FOUND OR v_receipt.consumed_at IS NULL OR v_receipt.expires_at<=clock_timestamp() THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_RECEIPT_INVALID');
  END IF;

  IF v_receipt.spell_cast_applied_at IS NOT NULL THEN
    IF v_receipt.spell_cast_operation_id IS DISTINCT FROM p_operation_id THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
        'error_code','S02_SPELL_ATTACK_RECEIPT_ALREADY_CONSUMED');
    END IF;
    RETURN jsonb_set(coalesce(v_receipt.spell_cast_apply_result,
      jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','duplicate',
        'receipt_id',p_s02_receipt_id)),'{status}','"duplicate"'::jsonb,true)
      || jsonb_build_object('s02_spell_receipt_id',p_s02_receipt_id,'roll_authority','s02_server');
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_caster_member_id
   FOR UPDATE;
  IF NOT FOUND OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_binding.revision IS DISTINCT FROM p_expected_character_revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_ATTACK_CHARACTER_REVISION_CHANGED');
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND status='active'
   FOR UPDATE;
  IF NOT FOUND OR v_encounter.revision IS DISTINCT FROM p_expected_revision
     OR v_encounter.encounter_id IS DISTINCT FROM (v_receipt.result->>'encounter_id')::uuid
     OR (v_receipt.result->>'encounter_revision')::bigint IS DISTINCT FROM p_expected_revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_ATTACK_ENCOUNTER_REVISION_CHANGED');
  END IF;

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_caster_member_id::text
   FOR UPDATE;
  IF NOT FOUND OR v_turn.revision IS DISTINCT FROM p_expected_turn_revision
     OR v_turn.turn_id::text IS DISTINCT FROM v_encounter.initiative_state->>'turn_id'
     OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM p_caster_member_id::text THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_ATTACK_TURN_CHANGED');
  END IF;

  v_roll:=v_receipt.result;
  IF v_roll->>'roll_kind'<>'spell_attack'
     OR v_roll->>'spell_id' IS DISTINCT FROM p_spell_id
     OR (v_roll->>'slot_level')::integer IS DISTINCT FROM p_slot_level
     OR v_roll->>'encounter_id' IS DISTINCT FROM p_encounter_id::text
     OR (v_roll->>'sheet_revision')::bigint IS DISTINCT FROM v_binding.revision
     OR (v_roll->>'turn_no')::integer IS DISTINCT FROM v_receipt.turn_no
     OR v_receipt.turn_no IS DISTINCT FROM (SELECT turn_no FROM public.dnd_rooms WHERE id=p_room_id) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_RECEIPT_BINDING_INVALID');
  END IF;

  SELECT rpc_result INTO v_request
    FROM gm_s02.roll_requests
   WHERE room_id=p_room_id AND member_id=p_caster_member_id
     AND permit_id=v_receipt.permit_id AND request_kind='spell_attack'
   FOR UPDATE;
  IF v_request IS NULL
     OR v_request->>'request_kind'<>'spell_attack'
     OR (v_request->>'receipt_id')::uuid IS DISTINCT FROM p_s02_receipt_id
     OR v_request->'result' IS DISTINCT FROM v_receipt.result THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_REQUEST_RECEIPT_MISMATCH');
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM gm_s02.permits permit
     WHERE permit.id=v_receipt.permit_id AND permit.room_id=p_room_id
       AND permit.member_id=p_caster_member_id
       AND permit.sheet_revision=v_binding.revision
       AND permit.revoked_at IS NULL
  ) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_PERMIT_INVALID');
  END IF;

  SELECT value INTO v_attack_recipe
    FROM jsonb_array_elements(v_spell.effect_recipes)
   WHERE value->>'effect_id'=v_roll->>'effect_id'
     AND value->>'kind'='attack'
     AND value->'trigger'->>'event_type'='spell_cast'
   LIMIT 1;
  IF v_attack_recipe IS NULL THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_EFFECT_MISMATCH');
  END IF;
  SELECT value INTO v_damage_recipe
    FROM jsonb_array_elements(v_spell.effect_recipes)
   WHERE value->>'effect_id'=v_roll->>'damage_effect_id'
     AND ((value->>'kind'='attack' AND value->>'effect_id'=v_roll->>'effect_id')
       OR (value->>'kind'='damage'
         AND value->'trigger'->>'event_type'='attack_resolved'
         AND value->'trigger'->>'armed_by_effect_id'=v_roll->>'effect_id'
         AND value->'target'->>'role'='original_target'))
   LIMIT 1;
  IF v_damage_recipe IS NULL
     OR lower(coalesce(v_damage_recipe->'damage'->>'type',''))<>lower(coalesce(v_roll->>'damage_type','')) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_DAMAGE_EFFECT_MISMATCH');
  END IF;

  v_target_id:=v_roll->>'target_actor_id';
  IF NOT EXISTS (
    SELECT 1 FROM gm_combat.combatant_states target
     WHERE target.room_id=p_room_id AND target.encounter_id=p_encounter_id
       AND target.actor_id=v_target_id AND target.armor_class=(v_roll->>'target_ac')::integer
       AND target.hit_points>0
  ) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_ATTACK_TARGET_CHANGED');
  END IF;
  IF (v_roll->>'natural')::integer NOT BETWEEN 1 AND 20
     OR (v_roll->>'total')::integer<>(v_roll->>'natural')::integer+
       (v_roll->>'ability_modifier')::integer+(v_roll->>'proficiency_bonus')::integer
     OR coalesce(v_roll->>'damage_total','') !~ '^[0-9]{1,5}$'
     OR coalesce(v_roll->>'damage_dice_total','') !~ '^[0-9]{1,5}$' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_DICE_RESULT_INVALID');
  END IF;
  SELECT coalesce(sum(value::integer),0) INTO v_damage_sum
    FROM jsonb_array_elements_text(coalesce(v_roll->'damage_dice','[]'::jsonb)) dice(value);
  v_damage_total:=(v_roll->>'damage_total')::integer;
  IF v_damage_sum<>(v_roll->>'damage_dice_total')::integer THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_DAMAGE_TOTAL_INVALID');
  END IF;
  -- Hit/miss and natural-1/20 are independently rechecked by the cast owner
  -- against the same live AC and the approved spellcasting ability.
  IF (v_roll->>'hit')::boolean THEN
    IF v_damage_sum<>v_damage_total OR jsonb_array_length(v_roll->'damage_dice')=0 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','S02_SPELL_ATTACK_DAMAGE_TOTAL_INVALID');
    END IF;
  ELSIF v_damage_total<>0 OR jsonb_array_length(v_roll->'damage_dice')<>0 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_MISS_HAS_DAMAGE');
  END IF;

  v_attack_instance:=v_roll->>'effect_id'||':attack:1';
  v_attacks:=jsonb_build_array(jsonb_build_object(
    'effect_id',v_roll->>'effect_id',
    'attack_instance_id',v_attack_instance,
    'target_actor_id',v_target_id,
    'natural',(v_roll->>'natural')::integer,
    'total',(v_roll->>'total')::integer
  ));
  IF (v_roll->>'hit')::boolean THEN
    v_effects:=jsonb_build_array(jsonb_build_object(
      'effect_id',v_damage_recipe->>'effect_id',
      'target_actor_id',v_target_id,
      'amount',v_damage_total,
      'damage_type',lower(v_roll->>'damage_type'),
      'attack_instance_id',v_attack_instance
    ));
  END IF;

  v_result:=public.gm_v5_cast_spell_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,
    p_expected_revision,p_expected_character_revision,p_expected_turn_revision,
    p_gm_user_id,p_caster_member_id,p_command_id,p_operation_id,p_request_id,
    p_idempotency_key,p_request_digest,p_spell_id,p_slot_level,
    p_components_validated,v_attacks,v_effects
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN
    RETURN v_result;
  END IF;

  UPDATE gm_s02.receipts
     SET spell_cast_applied_at=clock_timestamp(),
         spell_cast_operation_id=p_operation_id,
         spell_cast_apply_result=v_result
   WHERE id=p_s02_receipt_id AND room_id=p_room_id AND member_id=p_caster_member_id;

  RETURN v_result||jsonb_build_object('s02_spell_receipt_id',p_s02_receipt_id,
    'roll_authority','s02_server','spell_attack',v_roll);
END;
$fn$;

ALTER FUNCTION public.gm_v5_cast_spell_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb,uuid)
  FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_cast_spell_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb,uuid)
  TO service_role;

-- Raw GM-attested attack totals are no longer callable by the service-role API.
-- The Combat Owner must call gm_v5_cast_spell_owner_v1, which requires an S-02
-- receipt for every immediate spell attack effect.
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb)
  FROM service_role;

NOTIFY pgrst,'reload schema';
COMMIT;

     AND (value->>'at_level')::integer<=v_level
     AND value->>'dice' IS NOT NULL
   ORDER BY (value->>'at_level')::integer DESC
   LIMIT 1;

  IF v_damage_formula IS NULL OR v_damage_formula='' THEN
    v_damage_formula:=v_damage_recipe->'damage'->>'dice';
  END IF;
  v_slot_damage_formula:=v_damage_recipe->'damage'->'per_slot_level'->>'dice';
  IF v_spell.spell_level>0 AND v_slot_level>v_spell.spell_level THEN
    v_extra_dice_count:=v_slot_level-v_spell.spell_level;
  END IF;
  v_dice_match:=regexp_match(v_damage_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');
  IF v_dice_match IS NULL THEN RAISE EXCEPTION 'S02_SPELL_ATTACK_DAMAGE_FORMULA_UNSUPPORTED'; END IF;
  v_dice_count:=v_dice_match[1]::integer;
  v_dice_sides:=v_dice_match[2]::integer;
  IF v_extra_dice_count>0 THEN
    v_slot_dice_match:=regexp_match(v_slot_damage_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');
    IF v_slot_dice_match IS NULL OR v_slot_dice_match[2]::integer<>v_dice_sides THEN
      RAISE EXCEPTION 'S02_SPELL_ATTACK_UPCAST_FORMULA_UNSUPPORTED';
    END IF;
    v_dice_count:=v_dice_count+(v_slot_dice_match[1]::integer*v_extra_dice_count);
  END IF;
  IF v_dice_count NOT BETWEEN 1 AND 30 THEN
    RAISE EXCEPTION 'S02_SPELL_ATTACK_DAMAGE_DICE_LIMIT';
  END IF;

  v_spellcasting:=coalesce(v_sheet->'spellcasting','{}'::jsonb);
  v_class:=coalesce(v_sheet->>'class','');
  v_subclass:=lower(coalesce(v_sheet->>'subclass',''));
  v_ability:=lower(coalesce(nullif(v_spellcasting->>'castingAbility',''),
    CASE v_class
      WHEN 'Bard' THEN 'cha' WHEN 'Cleric' THEN 'wis' WHEN 'Druid' THEN 'wis'
      WHEN 'Paladin' THEN 'cha' WHEN 'Ranger' THEN 'wis' WHEN 'Sorcerer' THEN 'cha'
      WHEN 'Warlock' THEN 'cha' WHEN 'Wizard' THEN 'int'
      WHEN 'Fighter' THEN CASE WHEN v_subclass='eldritch_knight' THEN 'int' ELSE NULL END
      WHEN 'Rogue' THEN CASE WHEN v_subclass='arcane_trickster' THEN 'int' ELSE NULL END
      ELSE NULL END));
  IF v_ability IS NULL OR v_ability NOT IN ('str','dex','con','int','wis','cha')
     OR coalesce(v_sheet->'abilityScores'->>v_ability,'') !~ '^[0-9]{1,2}$' THEN
    RAISE EXCEPTION 'S02_SPELL_ATTACK_ABILITY_UNAVAILABLE';
  END IF;
  v_score:=(v_sheet->'abilityScores'->>v_ability)::integer;
  IF v_score NOT BETWEEN 3 AND 30 THEN RAISE EXCEPTION 'S02_SPELL_ATTACK_ABILITY_SCORE_INVALID'; END IF;
  v_modifier:=floor((v_score-10)::numeric/2)::integer;
  v_proficiency:=2+floor((v_level-1)::numeric/4)::integer;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_SPELL_ATTACK_ACTIVE_V5_ENCOUNTER_REQUIRED'; END IF;
  IF v_encounter.initiative_state->>'current_actor_id'<>v_member::text THEN
    RAISE EXCEPTION 'S02_SPELL_ATTACK_NOT_PLAYERS_TURN';
  END IF;

  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_SPELL_ATTACK_TURN_ECONOMY_NOT_INITIALIZED'; END IF;
  IF (v_spell.casting_time_kind='action' AND v_turn.action_used)
     OR (v_spell.casting_time_kind='bonus_action' AND v_turn.bonus_action_used)
     OR v_spell.casting_time_kind NOT IN ('action','bonus_action') THEN
    RAISE EXCEPTION 'S02_SPELL_ATTACK_ACTION_ECONOMY_UNAVAILABLE';
  END IF;

  SELECT * INTO v_attacker
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text FOR UPDATE;
  IF NOT FOUND OR v_attacker.actor_type<>'player' THEN
    RAISE EXCEPTION 'S02_SPELL_ATTACK_ACTOR_NOT_IN_ENCOUNTER';
  END IF;
  SELECT * INTO v_target
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_target_id FOR SHARE;
  IF NOT FOUND OR v_target.actor_id=v_member::text OR v_target.hit_points<=0
     OR EXISTS (
       SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) condition(value)
        WHERE lower(coalesce(condition.value->>'condition_id',
          condition.value->>'conditionId',condition.value #>> '{}'))='unconscious'
     ) THEN
    RAISE EXCEPTION 'S02_SPELL_ATTACK_TARGET_NOT_VALID';
  END IF;

  v_target_ac:=v_target.armor_class;
  v_natural_a:=1+floor(random()*20)::integer;
  v_natural_b:=CASE WHEN v_mode='normal' THEN NULL ELSE 1+floor(random()*20)::integer END;
  v_natural:=CASE v_mode WHEN 'advantage' THEN greatest(v_natural_a,v_natural_b)
    WHEN 'disadvantage' THEN least(v_natural_a,v_natural_b) ELSE v_natural_a END;
  v_attack_total:=v_natural+v_modifier+v_proficiency;
  v_critical:=v_natural=20;
  v_hit:=v_natural=20 OR (v_natural<>1 AND v_attack_total>=v_target_ac);
  v_dice:=CASE WHEN v_natural_b IS NULL THEN jsonb_build_array(v_natural_a)
    ELSE jsonb_build_array(v_natural_a,v_natural_b) END;

  IF v_hit THEN
    v_damage_dice_count:=v_dice_count*CASE WHEN v_critical THEN 2 ELSE 1 END;
    FOR v_ordinality IN 1..v_damage_dice_count LOOP
      v_die_roll:=1+floor(random()*v_dice_sides)::integer;
      v_damage_sum:=v_damage_sum+v_die_roll;
      v_damage_dice:=v_damage_dice||jsonb_build_array(v_die_roll);
    END LOOP;
    v_damage_total:=v_damage_sum;
  END IF;

  v_action_id:=gen_random_uuid();
  v_permit_id:=gen_random_uuid();
  INSERT INTO gm_s02.permits(
    id,room_id,member_id,action_id,turn_no,ability,skill,mode,
    expires_at,content_hash,sheet_revision
  ) VALUES (
    v_permit_id,v_room.id,v_member,v_action_id,v_room.turn_no,v_ability,NULL,v_mode,
    now()+interval '5 minutes',
    encode(sha256(convert_to(v_message.id::text||'|'||v_marker::text||'|'||v_member::text||'|'||
      v_target_id||'|'||v_spell_id||'|'||v_effect_id||'|'||v_slot_level::text,'UTF8')),'hex'),
    v_binding.revision
  );
  v_receipt_id:=gen_random_uuid();
  v_request_result:=jsonb_build_object(
    'receipt_id',v_receipt_id,'action_id',v_action_id,'permit_id',v_permit_id,
    'request_kind','spell_attack',
    'result',jsonb_build_object(
      'roll_kind','spell_attack',
      'spell_id',v_spell_id,'effect_id',v_effect_id,'slot_level',v_slot_level,
      'dice',v_dice,'natural',v_natural,'natural_20',v_critical,'natural_1',v_natural=1,
      'ability',v_ability,'ability_modifier',v_modifier,'proficiency_bonus',v_proficiency,
      'modifier',v_modifier+v_proficiency,'total',v_attack_total,
      'target_actor_id',v_target_id,'target_ac',v_target_ac,'hit',v_hit,'critical',v_critical,
      'damage_dice_formula',v_damage_formula,
      'damage_dice',v_damage_dice,'damage_dice_total',v_damage_sum,
      'damage_type',v_selected_damage_type,'damage_total',v_damage_total,
      'mode',v_mode,'encounter_id',v_encounter.encounter_id,
      'encounter_revision',v_encounter.revision,
      'sheet_revision',v_binding.revision,'turn_no',v_room.turn_no
    )
  );
  INSERT INTO gm_s02.receipts(
    id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at
  ) VALUES (
    v_receipt_id,v_permit_id,v_room.id,v_member,v_action_id,v_room.turn_no,
    v_request_result->'result',now()+interval '1 year',now()
  );
  v_message_text:=format('Büyü saldırısı · %s · D20 [%s] · %s%s = %s · Hedef AC %s · %s%s',
    v_spell.name_tr,
    array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_dice)),', '),
    CASE WHEN v_modifier+v_proficiency>=0 THEN '+' ELSE '−' END,
    abs(v_modifier+v_proficiency),v_attack_total,v_target_ac,
    CASE WHEN v_hit THEN 'İSABET' ELSE 'ISKA' END,
    CASE WHEN v_hit THEN format(' · Hasar [%s] = %s %s',
      array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_damage_dice)),', '),
      v_damage_total,v_selected_damage_type) ELSE '' END
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_message_text,'party');

  v_output:=v_request_result||jsonb_build_object(
    'request_kind','spell_attack','gm_message_id',v_message.id,
    'marker_index',v_marker,'roll_message',v_message_text
  );
  INSERT INTO gm_s02.roll_requests(
    room_id,member_id,gm_message_id,request_kind,marker_index,permit_id,rpc_result
  ) VALUES(v_room.id,v_member,v_message.id,'spell_attack',v_marker,v_permit_id,v_output);
  RETURN v_output;
END;
$fn$;

REVOKE ALL ON FUNCTION public.s02_roll_gm_spell_attack_v1(text,text,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_spell_attack_v1(text,text,integer) TO authenticated;

CREATE OR REPLACE FUNCTION public.gm_v5_cast_spell_owner_v1(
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
  v_spell gm_combat.spell_catalog_v1%ROWTYPE;
  v_receipt gm_s02.receipts%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_request jsonb;
  v_roll jsonb;
  v_attack_recipe jsonb;
  v_damage_recipe jsonb;
  v_attacks jsonb := '[]'::jsonb;
  v_effects jsonb := '[]'::jsonb;
  v_attack_instance text;
  v_target_id text;
  v_damage_total integer;
  v_damage_sum integer;
  v_result jsonb;
BEGIN
  SELECT * INTO v_spell
    FROM gm_combat.spell_catalog_v1
   WHERE spell_id=p_spell_id AND status='verified' AND ruleset='dnd5e-2014'
   FOR SHARE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','not_found',
      'error_code','SPELL_NOT_IN_VERIFIED_CATALOGUE');
  END IF;

  IF p_s02_receipt_id IS NULL THEN
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
       WHERE value->>'kind'='attack' AND value->'trigger'->>'event_type'='spell_cast'
    ) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','S02_SPELL_ATTACK_RECEIPT_REQUIRED');
    END IF;
    RETURN public.gm_v5_cast_spell_v1(
      p_room_id,p_world_id,p_campaign_id,p_encounter_id,
      p_expected_revision,p_expected_character_revision,p_expected_turn_revision,
      p_gm_user_id,p_caster_member_id,p_command_id,p_operation_id,p_request_id,
      p_idempotency_key,p_request_digest,p_spell_id,p_slot_level,
      p_components_validated,p_attack_results,p_effects
    );
  END IF;

  SELECT * INTO v_receipt
    FROM gm_s02.receipts
   WHERE id=p_s02_receipt_id AND room_id=p_room_id AND member_id=p_caster_member_id
   FOR UPDATE;
  IF NOT FOUND OR v_receipt.consumed_at IS NULL OR v_receipt.expires_at<=clock_timestamp() THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_RECEIPT_INVALID');
  END IF;

  IF v_receipt.spell_cast_applied_at IS NOT NULL THEN
    IF v_receipt.spell_cast_operation_id IS DISTINCT FROM p_operation_id THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
        'error_code','S02_SPELL_ATTACK_RECEIPT_ALREADY_CONSUMED');
    END IF;
    RETURN coalesce(v_receipt.spell_cast_apply_result,
      jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','duplicate',
        'receipt_id',p_s02_receipt_id));
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_caster_member_id
   FOR UPDATE;
  IF NOT FOUND OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_binding.revision IS DISTINCT FROM p_expected_character_revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_ATTACK_CHARACTER_REVISION_CHANGED');
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND status='active'
   FOR UPDATE;
  IF NOT FOUND OR v_encounter.revision IS DISTINCT FROM p_expected_revision
     OR v_encounter.encounter_id IS DISTINCT FROM (v_receipt.result->>'encounter_id')::uuid
     OR (v_receipt.result->>'encounter_revision')::bigint IS DISTINCT FROM p_expected_revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_ATTACK_ENCOUNTER_REVISION_CHANGED');
  END IF;

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_caster_member_id::text
   FOR UPDATE;
  IF NOT FOUND OR v_turn.revision IS DISTINCT FROM p_expected_turn_revision
     OR v_turn.turn_id::text IS DISTINCT FROM v_encounter.initiative_state->>'turn_id'
     OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM p_caster_member_id::text THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_ATTACK_TURN_CHANGED');
  END IF;

  v_roll:=v_receipt.result;
  IF v_roll->>'roll_kind'<>'spell_attack'
     OR v_roll->>'spell_id' IS DISTINCT FROM p_spell_id
     OR (v_roll->>'slot_level')::integer IS DISTINCT FROM p_slot_level
     OR v_roll->>'encounter_id' IS DISTINCT FROM p_encounter_id::text
     OR (v_roll->>'sheet_revision')::bigint IS DISTINCT FROM v_binding.revision
     OR (v_roll->>'turn_no')::integer IS DISTINCT FROM v_receipt.turn_no
     OR v_receipt.turn_no IS DISTINCT FROM (SELECT turn_no FROM public.dnd_rooms WHERE id=p_room_id) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_RECEIPT_BINDING_INVALID');
  END IF;

  SELECT rpc_result INTO v_request
    FROM gm_s02.roll_requests
   WHERE room_id=p_room_id AND member_id=p_caster_member_id
     AND permit_id=v_receipt.permit_id AND request_kind='spell_attack'
   FOR UPDATE;
  IF v_request IS NULL
     OR v_request->>'request_kind'<>'spell_attack'
     OR (v_request->>'receipt_id')::uuid IS DISTINCT FROM p_s02_receipt_id
     OR v_request->'result' IS DISTINCT FROM v_receipt.result THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_REQUEST_RECEIPT_MISMATCH');
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM gm_s02.permits permit
     WHERE permit.id=v_receipt.permit_id AND permit.room_id=p_room_id
       AND permit.member_id=p_caster_member_id
       AND permit.sheet_revision=v_binding.revision
       AND permit.revoked_at IS NULL
  ) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_PERMIT_INVALID');
  END IF;

  SELECT value INTO v_attack_recipe
    FROM jsonb_array_elements(v_spell.effect_recipes)
   WHERE value->>'effect_id'=v_roll->>'effect_id'
     AND value->>'kind'='attack'
     AND value->'trigger'->>'event_type'='spell_cast'
   LIMIT 1;
  IF v_attack_recipe IS NULL THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_EFFECT_MISMATCH');
  END IF;
  SELECT value INTO v_damage_recipe
    FROM jsonb_array_elements(v_spell.effect_recipes)
   WHERE value->>'kind'='damage'
     AND value->'trigger'->>'event_type'='attack_resolved'
     AND value->'trigger'->>'armed_by_effect_id'=v_roll->>'effect_id'
     AND value->'target'->>'role'='original_target'
   LIMIT 1;
  IF v_damage_recipe IS NULL
     OR lower(coalesce(v_damage_recipe->'damage'->>'type',''))<>lower(coalesce(v_roll->>'damage_type','')) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_DAMAGE_EFFECT_MISMATCH');
  END IF;

  v_target_id:=v_roll->>'target_actor_id';
  IF NOT EXISTS (
    SELECT 1 FROM gm_combat.combatant_states target
     WHERE target.room_id=p_room_id AND target.encounter_id=p_encounter_id
       AND target.actor_id=v_target_id AND target.armor_class=(v_roll->>'target_ac')::integer
       AND target.hit_points>0
  ) THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_ATTACK_TARGET_CHANGED');
  END IF;
  IF (v_roll->>'natural')::integer NOT BETWEEN 1 AND 20
     OR (v_roll->>'total')::integer<>(v_roll->>'natural')::integer+
       (v_roll->>'ability_modifier')::integer+(v_roll->>'proficiency_bonus')::integer
     OR coalesce(v_roll->>'damage_total','') !~ '^[0-9]{1,5}$'
     OR coalesce(v_roll->>'damage_dice_total','') !~ '^[0-9]{1,5}$' THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_DICE_RESULT_INVALID');
  END IF;
  SELECT coalesce(sum(value::integer),0) INTO v_damage_sum
    FROM jsonb_array_elements_text(coalesce(v_roll->'damage_dice','[]'::jsonb)) dice(value);
  v_damage_total:=(v_roll->>'damage_total')::integer;
  IF v_damage_sum<>(v_roll->>'damage_dice_total')::integer THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_DAMAGE_TOTAL_INVALID');
  END IF;
  -- Hit/miss and natural-1/20 are independently rechecked by the cast owner
  -- against the same live AC and the approved spellcasting ability.
  IF (v_roll->>'hit')::boolean THEN
    IF v_damage_sum<>v_damage_total OR jsonb_array_length(v_roll->'damage_dice')=0 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','S02_SPELL_ATTACK_DAMAGE_TOTAL_INVALID');
    END IF;
  ELSIF v_damage_total<>0 OR jsonb_array_length(v_roll->'damage_dice')<>0 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_MISS_HAS_DAMAGE');
  END IF;

  v_attack_instance:=v_roll->>'effect_id'||':attack:1';
  v_attacks:=jsonb_build_array(jsonb_build_object(
    'effect_id',v_roll->>'effect_id',
    'attack_instance_id',v_attack_instance,
    'target_actor_id',v_target_id,
    'natural',(v_roll->>'natural')::integer,
    'total',(v_roll->>'total')::integer
  ));
  IF (v_roll->>'hit')::boolean THEN
    v_effects:=jsonb_build_array(jsonb_build_object(
      'effect_id',v_damage_recipe->>'effect_id',
      'target_actor_id',v_target_id,
      'amount',v_damage_total,
      'damage_type',lower(v_roll->>'damage_type'),
      'attack_instance_id',v_attack_instance
    ));
  END IF;

  v_result:=public.gm_v5_cast_spell_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,
    p_expected_revision,p_expected_character_revision,p_expected_turn_revision,
    p_gm_user_id,p_caster_member_id,p_command_id,p_operation_id,p_request_id,
    p_idempotency_key,p_request_digest,p_spell_id,p_slot_level,
    p_components_validated,v_attacks,v_effects
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN
    RETURN v_result;
  END IF;

  UPDATE gm_s02.receipts
     SET spell_cast_applied_at=clock_timestamp(),
         spell_cast_operation_id=p_operation_id,
         spell_cast_apply_result=v_result
   WHERE id=p_s02_receipt_id AND room_id=p_room_id AND member_id=p_caster_member_id;

  RETURN v_result||jsonb_build_object('s02_spell_receipt_id',p_s02_receipt_id,
    'roll_authority','s02_server','spell_attack',v_roll);
END;
$fn$;

ALTER FUNCTION public.gm_v5_cast_spell_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb,uuid)
  FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_cast_spell_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb,uuid)
  TO service_role;

-- Raw GM-attested attack totals are no longer callable by the service-role API.
-- The Combat Owner must call gm_v5_cast_spell_owner_v1, which requires an S-02
-- receipt for every immediate spell attack effect.
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb)
  FROM service_role;

NOTIFY pgrst,'reload schema';
COMMIT;
