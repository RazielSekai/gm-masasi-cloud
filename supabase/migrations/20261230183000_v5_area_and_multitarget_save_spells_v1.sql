-- D&D 5e 2014 area / multi-target saving-throw spells.
-- This first slice is one-effect shared-damage recipes with GM-signed targets.
BEGIN;
-- Strict scene-to-encounter target projection for self-centered 2014 grid areas.
CREATE OR REPLACE FUNCTION gm_s02.scene_self_area_target_ids_2014(
 p_room_id uuid,p_encounter_id uuid,p_caster_actor_id text,p_radius_cells integer,p_exclude_caster boolean
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,gm_scene,gm_combat,gm_s02
AS $function$
DECLARE
 v_scene gm_scene.room_scenes%ROWTYPE;
 v_combatant_count integer;
 v_token_count integer;
 v_distinct_token_count integer;
 v_actor_id text;
 v_distance jsonb;
 v_target_ids text[]:=ARRAY[]::text[];
BEGIN
 IF p_room_id IS NULL OR p_encounter_id IS NULL OR coalesce(btrim(p_caster_actor_id),'')=''
    OR p_radius_cells NOT BETWEEN 1 AND 12 OR p_exclude_caster IS NULL THEN
  RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_AREA_INPUT_INVALID');
 END IF;
 SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=p_room_id FOR SHARE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_AREA_NO_SCENE'); END IF;
 IF v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM p_encounter_id::text THEN
  RETURN jsonb_build_object('status','conflict','error_code','S02_SCENE_AREA_ENCOUNTER_MISMATCH','scene_revision',v_scene.revision);
 END IF;
 IF v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
    OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
  RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_AREA_GRID_REQUIRED','scene_revision',v_scene.revision);
 END IF;
 SELECT count(*) INTO v_combatant_count FROM gm_combat.combatant_states
  WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_type IN ('player','npc');
 SELECT count(*) INTO v_token_count FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
  WHERE nullif(btrim(e.value->>'actorId'),'') IS NOT NULL;
 SELECT count(DISTINCT e.value->>'actorId') INTO v_distinct_token_count
  FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
  WHERE nullif(btrim(e.value->>'actorId'),'') IS NOT NULL;
 IF v_combatant_count<1 OR v_token_count<>v_combatant_count OR v_distinct_token_count<>v_token_count
    OR EXISTS (
      SELECT 1 FROM gm_combat.combatant_states c
       WHERE c.room_id=p_room_id AND c.encounter_id=p_encounter_id AND c.actor_type IN ('player','npc')
         AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
                          WHERE e.value->>'actorId'=c.actor_id)
    )
    OR EXISTS (
      SELECT 1 FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE nullif(btrim(e.value->>'actorId'),'') IS NOT NULL
         AND NOT EXISTS (SELECT 1 FROM gm_combat.combatant_states c
                          WHERE c.room_id=p_room_id AND c.encounter_id=p_encounter_id
                            AND c.actor_id=e.value->>'actorId' AND c.actor_type IN ('player','npc'))
    ) THEN
  RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_AREA_ROSTER_NOT_EXACT','scene_revision',v_scene.revision);
 END IF;
 FOR v_actor_id IN
  SELECT actor_id FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_type IN ('player','npc')
   ORDER BY actor_id
 LOOP
  IF p_exclude_caster AND v_actor_id=p_caster_actor_id THEN CONTINUE; END IF;
  IF v_actor_id=p_caster_actor_id THEN
   v_target_ids:=array_append(v_target_ids,v_actor_id);
   CONTINUE;
  END IF;
  v_distance:=gm_s02.scene_grid_distance_internal_2014(p_room_id,p_encounter_id,p_caster_actor_id,v_actor_id);
  IF v_distance->>'status' IS DISTINCT FROM 'ok'
     OR coalesce(v_distance->>'scene_revision','') !~ '^[1-9][0-9]*
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_expected_scene_revision bigint,p_caster_member_id uuid,p_spell_id text,p_slot_level integer,p_effect_id text,
  p_target_actor_ids text[],p_operation_id uuid,p_request_digest text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_scene,gm_combat,gm_s02
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_scene_targets jsonb;
  v_derived_target_ids text[];
  v_target_actor_ids text[];
  v_area_radius_feet integer;
  v_area_radius_cells integer;
  v_area_exclude_caster boolean;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_spell gm_combat.spell_catalog_v1%ROWTYPE;
  v_effect jsonb;
  v_parent gm_s02.receipts%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_caster_player public.dnd_players%ROWTYPE;
  v_caster gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_target_player public.dnd_players%ROWTYPE;
  v_npc gm_combat.npc_combat_profiles%ROWTYPE;
  v_target_binding gm_s02.bindings%ROWTYPE;
  v_caster_sheet jsonb;
  v_target_sheet jsonb;
  v_spellcasting jsonb;
  v_created_slots jsonb;
  v_used_slots jsonb;
  v_resources jsonb;
  v_class text;
  v_subclass text;
  v_caster_level integer;
  v_caster_ability text;
  v_caster_score integer;
  v_caster_modifier integer;
  v_proficiency integer;
  v_save_ability text;
  v_save_dc integer;
  v_damage_formula text;
  v_scale jsonb;
  v_formula_match text[];
  v_damage_count integer;
  v_damage_sides integer;
  v_damage_die integer;
  v_damage_index integer;
  v_damage_total integer:=0;
  v_damage_dice jsonb:='[]'::jsonb;
  v_damage_receipt_id uuid:=gen_random_uuid();
  v_receipt_id uuid:=gen_random_uuid();
  v_permit_id uuid:=gen_random_uuid();
  v_target_receipt_id uuid;
  v_target_id text;
  v_target_sheet_revision bigint;
  v_target_level integer;
  v_ability_long text;
  v_ability_text text;
  v_ability_score integer;
  v_ability_modifier integer;
  v_target_proficient boolean;
  v_target_save_bonus integer;
  v_target_save_bonus_text text;
  v_target_natural_a integer;
  v_target_natural_b integer;
  v_target_natural integer;
  v_target_total integer;
  v_target_success boolean;
  v_target_auto_failure boolean;
  v_advantage boolean;
  v_disadvantage boolean;
  v_roll_mode text;
  v_target_dice jsonb;
  v_target_results jsonb:='[]'::jsonb;
  v_target_states jsonb:='[]'::jsonb;
  v_roll_receipts jsonb:='[]'::jsonb;
  v_response jsonb;
  v_existing jsonb;
  v_permit_content text;
  v_now timestamptz:=clock_timestamp();
  v_target_count integer;
  v_minimum integer;
  v_maximum integer;
  v_area boolean;
  v_save_display text;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'S02_SPELL_AREA_SAVE_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL
     OR p_encounter_id IS NULL OR p_caster_member_id IS NULL
     OR p_operation_id IS NULL OR coalesce(p_request_digest,'') !~ '^sha256:[0-9a-f]{64}$'
     OR coalesce(p_spell_id,'') !~ '^[a-z0-9]+(?:_[a-z0-9]+)*$'
     OR coalesce(p_effect_id,'') !~ '^[a-z0-9_]{1,120}$'
     OR p_slot_level NOT BETWEEN 0 AND 9
     OR p_expected_revision IS NULL OR p_expected_revision<1
     OR p_expected_character_revision IS NULL OR p_expected_character_revision<1
     OR p_expected_turn_revision IS NULL OR p_expected_turn_revision<1
     OR p_expected_scene_revision IS NULL OR p_expected_scene_revision<1
     OR coalesce(cardinality(p_target_actor_ids),0)<1
     OR cardinality(p_target_actor_ids)>100
     OR EXISTS(SELECT 1 FROM unnest(p_target_actor_ids) x(value)
       WHERE coalesce(length(value),0) NOT BETWEEN 1 AND 100)
     OR cardinality(p_target_actor_ids)<>(
       SELECT count(DISTINCT value) FROM unnest(p_target_actor_ids) x(value))
  THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_SAVE_INPUT_INVALID');
  END IF;

  SELECT array_agg(value ORDER BY value) INTO v_target_actor_ids FROM unnest(p_target_actor_ids) x(value);
  PERFORM pg_advisory_xact_lock(hashtextextended('gm_s02:spell-area-save:'||p_operation_id::text,0));
  SELECT * INTO v_room FROM public.dnd_rooms WHERE id=p_room_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_SAVE_ROOM_INVALID');
  END IF;

  -- The operation UUID is also the S-02 action UUID. This unique root receipt
  -- makes preflight retries reuse the same server dice instead of rerolling.
  SELECT * INTO v_parent FROM gm_s02.receipts
   WHERE room_id=p_room_id AND member_id=p_caster_member_id AND action_id=p_operation_id
   FOR UPDATE;
  IF FOUND THEN
    IF v_parent.result->>'request_digest' IS DISTINCT FROM p_request_digest
       OR v_parent.result->>'spell_id' IS DISTINCT FROM p_spell_id
       OR v_parent.result->>'effect_id' IS DISTINCT FROM p_effect_id
       OR v_parent.result->'target_actor_ids' IS DISTINCT FROM to_jsonb(v_target_actor_ids) THEN
      RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_SAVE_OPERATION_REUSE');
    END IF;
    RETURN v_parent.result;
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=p_room_id AND world_id=p_world_id AND campaign_id=p_campaign_id
     AND encounter_id=p_encounter_id AND status='active' FOR SHARE;
  IF NOT FOUND OR v_encounter.revision IS DISTINCT FROM p_expected_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_SAVE_ENCOUNTER_CHANGED');
  END IF;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id FOR SHARE;
  IF NOT FOUND OR v_turn.revision IS DISTINCT FROM p_expected_turn_revision
     OR v_turn.actor_id IS DISTINCT FROM p_caster_member_id::text
     OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM p_caster_member_id::text THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_SAVE_TURN_CHANGED');
  END IF;

  SELECT * INTO v_caster_player FROM public.dnd_players
   WHERE id=p_caster_member_id AND room_id=p_room_id AND role='player' FOR SHARE;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_caster_member_id FOR SHARE;
  SELECT * INTO v_caster FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_caster_member_id::text FOR SHARE;
  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=p_room_id FOR SHARE;
  IF NOT FOUND OR v_scene.revision IS DISTINCT FROM p_expected_scene_revision
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM p_encounter_id::text THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_SCENE_REVISION_CHANGED');
  END IF;
  IF v_caster_player.id IS NULL OR v_binding.member_id IS NULL
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_binding.revision IS DISTINCT FROM p_expected_character_revision
     OR gm_s02.character_roll_signature(v_caster_player.character)
        IS DISTINCT FROM gm_s02.character_roll_signature(v_binding.approved_sheet)
     OR v_caster.actor_id IS NULL OR v_caster.actor_type<>'player'
     OR v_caster.source_revision IS DISTINCT FROM v_binding.revision
     OR v_caster.state_revision<1 THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_SAVE_CASTER_NOT_APPROVED');
  END IF;

  SELECT * INTO v_spell FROM gm_combat.spell_catalog_v1
   WHERE spell_id=p_spell_id AND status='verified' AND ruleset='dnd5e-2014' FOR SHARE;
  IF NOT FOUND OR v_spell.spell_level IS DISTINCT FROM p_slot_level
     OR jsonb_typeof(v_spell.effect_recipes) IS DISTINCT FROM 'array'
     OR jsonb_array_length(v_spell.effect_recipes)<>1 THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_SAVE_BASE_RECIPE_REQUIRED');
  END IF;
  SELECT value INTO v_effect FROM jsonb_array_elements(v_spell.effect_recipes)
   WHERE value->>'effect_id'=p_effect_id AND value->>'kind'='damage'
     AND value->'save' IS NOT NULL AND value->'save'<>'null'::jsonb;
  IF v_effect IS NULL OR v_effect->'trigger'->>'event_type'<>'spell_cast'
     OR coalesce(v_effect->'target'->>'entity_type','')<>'creature'
     OR coalesce(v_effect->'save'->>'damage_on_success','') NOT IN ('none','half','full')
     OR coalesce(v_effect->'save'->>'damage_on_failure','') NOT IN ('none','half','full')
     OR (v_effect->'damage'->'per_slot_level' IS NOT NULL
         AND v_effect->'damage'->'per_slot_level'<>'null'::jsonb)
  THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_SAVE_RECIPE_UNSUPPORTED');
  END IF;

  v_area:=v_effect->'target'->>'role'='all_eligible_creatures'
    AND jsonb_typeof(v_effect->'target'->'area')='object';
  IF v_area THEN
    v_area_radius_feet:=NULL;
    v_area_exclude_caster:=coalesce((v_effect->'details'->>'caster_excluded')::boolean,false);
    IF v_effect->'target'->'area'->>'kind'='self'
       AND v_effect->'target'->'area'->>'shape'='sphere'
       AND v_effect->'target'->'area'->'area_size'->>'unit'='feet'
       AND coalesce(v_effect->'target'->'area'->'area_size'->>'radius','') ~ '^[1-9][0-9]?

  v_caster_sheet:=v_binding.approved_sheet;
  IF coalesce(v_caster_sheet->>'level','') !~ '^[1-9][0-9]?$'
     OR jsonb_typeof(v_caster_sheet->'abilityScores') IS DISTINCT FROM 'object' THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_SNAPSHOT_INVALID');
  END IF;
  v_caster_level:=(v_caster_sheet->>'level')::integer;
  IF v_caster_level NOT BETWEEN 1 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_LEVEL_INVALID');
  END IF;
  v_spellcasting:=coalesce(v_caster_sheet->'spellcasting','{}'::jsonb);
  IF jsonb_typeof(v_spellcasting)<>'object' THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_SPELLCASTING_INVALID');
  END IF;
  v_class:=coalesce(v_caster_sheet->>'class',v_caster_sheet->>'className','');
  v_subclass:=lower(coalesce(v_caster_sheet->>'subclass',''));
  v_created_slots:=coalesce(v_spellcasting->'createdSlots','{}'::jsonb);
  v_used_slots:=coalesce(v_spellcasting->'usedSlots','{}'::jsonb);
  IF p_slot_level>0 THEN
    IF jsonb_typeof(v_created_slots)<>'object' OR jsonb_typeof(v_used_slots)<>'object'
       OR coalesce(v_used_slots->>p_slot_level::text,'0') !~ '^[0-9]{1,3}$' THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_SLOT_COUNTERS_INVALID');
    END IF;
    v_resources:=jsonb_build_object('kind',CASE WHEN lower(v_class) IN ('warlock','sehhar')
       THEN 'pact_magic' ELSE 'spell_slot' END,
       'slot_level',p_slot_level,
       'slot_total',gm_combat.spell_slot_total_v1(v_class,v_subclass,v_caster_level,p_slot_level,v_created_slots),
       'slot_used',coalesce((v_used_slots->>p_slot_level::text)::integer,0));
    IF (v_resources->>'slot_total')::integer<1
       OR (v_resources->>'slot_used')::integer>=(v_resources->>'slot_total')::integer THEN
      RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_NO_SLOT_AVAILABLE');
    END IF;
  ELSE
    v_resources:=jsonb_build_object('kind','cantrip','slot_level',0,'slot_total',0,'slot_used',0);
  END IF;

  v_class:=regexp_replace(translate(lower(v_class),'çğıöşü','cgiosu'),'[^a-z0-9]','','g');
  v_caster_ability:=gm_combat.normalize_ability_2014(coalesce(nullif(v_spellcasting->>'castingAbility',''),
    CASE v_class WHEN 'bard' THEN 'cha' WHEN 'cleric' THEN 'wis' WHEN 'druid' THEN 'wis'
      WHEN 'paladin' THEN 'cha' WHEN 'ranger' THEN 'wis' WHEN 'sorcerer' THEN 'cha'
      WHEN 'warlock' THEN 'cha' WHEN 'sehhar' THEN 'cha' WHEN 'wizard' THEN 'int'
      WHEN 'fighter' THEN CASE WHEN regexp_replace(lower(coalesce(v_caster_sheet->>'subclass','')),'[^a-z0-9]','','g')='eldritchknight' THEN 'int' END
      WHEN 'rogue' THEN CASE WHEN regexp_replace(lower(coalesce(v_caster_sheet->>'subclass','')),'[^a-z0-9]','','g')='arcanetrickster' THEN 'int' END
    END));
  v_ability_long:=CASE v_caster_ability WHEN 'str' THEN 'strength' WHEN 'dex' THEN 'dexterity'
    WHEN 'con' THEN 'constitution' WHEN 'int' THEN 'intelligence' WHEN 'wis' THEN 'wisdom'
    WHEN 'cha' THEN 'charisma' END;
  IF v_caster_ability IS NULL OR coalesce(v_caster_sheet->'abilityScores'->>v_caster_ability,
      v_caster_sheet->'abilityScores'->>v_ability_long,'') !~ '^[0-9]{1,2}$' THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_CASTER_ABILITY_UNAVAILABLE');
  END IF;
  v_caster_score:=coalesce(v_caster_sheet->'abilityScores'->>v_caster_ability,
    v_caster_sheet->'abilityScores'->>v_ability_long)::integer;
  IF v_caster_score NOT BETWEEN 3 AND 30 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_ABILITY_INVALID');
  END IF;
  v_caster_modifier:=floor((v_caster_score-10)::numeric/2)::integer;
  v_proficiency:=2+floor((v_caster_level-1)::numeric/4)::integer;
  v_save_ability:=gm_combat.normalize_ability_2014(v_effect->'save'->>'ability');
  IF v_save_ability IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_SAVE_ABILITY_INVALID');
  END IF;
  v_save_dc:=8+v_caster_modifier+v_proficiency;

  v_damage_formula:=v_effect->'damage'->>'dice';
  IF jsonb_typeof(v_effect->'damage'->'per_character_level')='array'
     AND jsonb_array_length(v_effect->'damage'->'per_character_level')>0 THEN
    SELECT value INTO v_scale FROM jsonb_array_elements(v_effect->'damage'->'per_character_level')
     WHERE coalesce(value->>'at_level','') ~ '^[0-9]+$'
       AND (value->>'at_level')::integer<=v_caster_level
     ORDER BY (value->>'at_level')::integer DESC LIMIT 1;
    IF v_scale IS NULL THEN
      RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_DAMAGE_SCALING_UNAVAILABLE');
    END IF;
    v_damage_formula:=v_scale->>'dice';
  END IF;
  v_formula_match:=regexp_match(v_damage_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');
  IF v_formula_match IS NULL THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_DAMAGE_FORMULA_UNSUPPORTED');
  END IF;
  v_damage_count:=v_formula_match[1]::integer;
  v_damage_sides:=v_formula_match[2]::integer;

  v_permit_content:=format('GM_SPELL_AREA_SAVE:%s:%s:%s:%s:%s:%s:%s:%s:%s',
    p_operation_id,p_room_id,p_caster_member_id,p_encounter_id,p_spell_id,p_effect_id,
    p_request_digest,p_expected_scene_revision,array_to_string(v_target_actor_ids,','));
  INSERT INTO gm_s02.permits(
    id,room_id,member_id,action_id,turn_no,ability,skill,mode,expires_at,content_hash,sheet_revision
  ) VALUES (
    v_permit_id,p_room_id,p_caster_member_id,p_operation_id,v_room.turn_no,v_save_ability,NULL,'normal',
    v_now+interval '5 minutes',
    encode(sha256(convert_to(trim(v_permit_content),'UTF8')),'hex'),v_binding.revision
  );
  INSERT INTO gm_s02.receipts(
    id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at
  ) VALUES (
    v_receipt_id,v_permit_id,p_room_id,p_caster_member_id,p_operation_id,v_room.turn_no,
    jsonb_build_object('roll_kind','spell_area_saving_throw','request_digest',p_request_digest),
    v_now+interval '1 year',v_now
  );

  -- Exactly one server damage roll is shared by the entire spell effect.
  FOR v_damage_index IN 1..v_damage_count LOOP
    v_damage_die:=1+floor(random()*v_damage_sides)::integer;
    v_damage_total:=v_damage_total+v_damage_die;
    v_damage_dice:=v_damage_dice||jsonb_build_array(v_damage_die);
  END LOOP;
  INSERT INTO gm_s02.spell_roll_receipts(
    receipt_id,parent_receipt_id,room_id,member_id,encounter_id,encounter_revision,
    sheet_revision,turn_no,spell_id,effect_id,kind,scope,target_actor_id,target_state_revision,
    caster_member_id,caster_sheet_revision,caster_state_revision,
    dice_expression,critical,total,dice
  ) VALUES (
    v_damage_receipt_id,v_receipt_id,p_room_id,p_caster_member_id,p_encounter_id,v_encounter.revision,
    v_binding.revision,v_room.turn_no,p_spell_id,p_effect_id,'damage','effect',
    'effect:'||p_effect_id,v_caster.state_revision,p_caster_member_id,v_binding.revision,
    v_caster.state_revision,v_damage_formula,false,v_damage_total,v_damage_dice
  );
  v_roll_receipts:=jsonb_build_array(jsonb_build_object(
    'receipt_id',v_damage_receipt_id,'effect_id',p_effect_id,'spell_id',p_spell_id,
    'kind','damage','scope','effect','target_id',NULL,
    'target_state_revision',v_caster.state_revision,
    'dice_expression',v_damage_formula,'critical',false,
    'total',v_damage_total,'dice',v_damage_dice
  ));

  FOR v_target_id IN SELECT value FROM unnest(v_target_actor_ids) x(value)
  LOOP
    SELECT * INTO v_target FROM gm_combat.combatant_states
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_target_id FOR SHARE;
    IF NOT FOUND OR v_target.actor_type NOT IN ('player','npc') OR v_target.source_revision<1
       OR v_target.state_revision<1 OR jsonb_typeof(v_target.ability_scores) IS DISTINCT FROM 'object' THEN
      RAISE EXCEPTION 'S02_SPELL_AREA_TARGET_NOT_VERIFIED:%',v_target_id;
    END IF;

    IF v_target.actor_type='player' THEN
      IF v_target_id !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' THEN
        RAISE EXCEPTION 'S02_SPELL_AREA_PLAYER_ID_INVALID:%',v_target_id;
      END IF;
      SELECT * INTO v_target_player FROM public.dnd_players
       WHERE id=v_target_id::uuid AND room_id=p_room_id AND role='player' FOR SHARE;
      SELECT * INTO v_target_binding FROM gm_s02.bindings
       WHERE room_id=p_room_id AND member_id=v_target_id::uuid FOR SHARE;
      IF v_target_player.id IS NULL OR v_target_binding.member_id IS NULL
         OR v_target_binding.approved_sheet IS NULL
         OR v_target_binding.revision IS DISTINCT FROM v_target_binding.approved_revision
         OR gm_s02.character_roll_signature(v_target_player.character)
            IS DISTINCT FROM gm_s02.character_roll_signature(v_target_binding.approved_sheet)
         OR v_target.source_revision IS DISTINCT FROM v_target_binding.revision THEN
        RAISE EXCEPTION 'S02_SPELL_AREA_PLAYER_APPROVAL_CHANGED:%',v_target_id;
      END IF;
      v_target_sheet:=v_target_binding.approved_sheet;
      v_target_sheet_revision:=v_target_binding.revision;
    ELSE
      SELECT * INTO v_npc FROM gm_combat.npc_combat_profiles
       WHERE room_id=p_room_id AND actor_id=v_target_id
         AND revision=v_target.source_revision AND approved_at IS NOT NULL FOR SHARE;
      IF NOT FOUND OR v_target.sheet_snapshot IS DISTINCT FROM v_npc.profile THEN
        RAISE EXCEPTION 'S02_SPELL_AREA_NPC_PROFILE_NOT_APPROVED:%',v_target_id;
      END IF;
      v_target_sheet:=coalesce(v_npc.profile->'statBlock','{}'::jsonb);
      v_target_sheet_revision:=v_npc.revision;
    END IF;

    v_ability_long:=CASE v_save_ability WHEN 'str' THEN 'strength' WHEN 'dex' THEN 'dexterity'
      WHEN 'con' THEN 'constitution' WHEN 'int' THEN 'intelligence' WHEN 'wis' THEN 'wisdom'
      WHEN 'cha' THEN 'charisma' END;
    v_ability_text:=coalesce(v_target_sheet->'abilityScores'->>v_save_ability,
      v_target_sheet->'abilityScores'->>v_ability_long,
      v_target.ability_scores->>v_save_ability,
      v_target.ability_scores->>v_ability_long);
    IF coalesce(v_ability_text,'') !~ '^[0-9]{1,2}$' THEN
      RAISE EXCEPTION 'S02_SPELL_AREA_TARGET_ABILITY_UNAVAILABLE:%',v_target_id;
    END IF;
    v_ability_score:=v_ability_text::integer;
    IF v_ability_score NOT BETWEEN 3 AND 30 THEN
      RAISE EXCEPTION 'S02_SPELL_AREA_TARGET_ABILITY_INVALID:%',v_target_id;
    END IF;
    v_ability_modifier:=floor((v_ability_score-10)::numeric/2)::integer;
    v_target_proficient:=false;
    IF v_target.actor_type='player' THEN
      v_target_level:=CASE WHEN coalesce(v_target_sheet->>'level','') ~ '^[1-9][0-9]?$'
        THEN (v_target_sheet->>'level')::integer ELSE 1 END;
      v_target_proficient:=gm_combat.has_saving_throw_proficiency_2014(v_target_sheet,v_save_ability);
      v_target_save_bonus:=v_ability_modifier
        + CASE WHEN v_target_proficient THEN 2+floor((v_target_level-1)::numeric/4)::integer ELSE 0 END
        + gm_combat.saving_throw_bonus_2014(v_target_sheet,v_save_ability);
    ELSE
      -- NPC profiles store their explicit final save bonuses in statBlock.savingThrowBonuses.
      -- Missing entries mean an unproficient ability check: ability modifier only, never guessed proficiency.
      v_target_save_bonus_text:=coalesce(
        v_target_sheet->'savingThrowBonuses'->>v_save_ability,
        v_target_sheet->'savingThrowBonuses'->>v_ability_long);
      IF v_target_save_bonus_text IS NOT NULL THEN
        IF v_target_save_bonus_text !~ '^-?[0-9]{1,2}$'
           OR v_target_save_bonus_text::integer NOT BETWEEN -5 AND 20 THEN
          RAISE EXCEPTION 'S02_SPELL_AREA_NPC_SAVE_BONUS_INVALID:%',v_target_id;
        END IF;
        v_target_save_bonus:=v_target_save_bonus_text::integer;
        v_target_proficient:=true;
      ELSE
        RAISE EXCEPTION 'S02_SPELL_AREA_NPC_SAVE_BONUS_REQUIRED:%',v_target_id;
      END IF;
    END IF;

    v_advantage:=v_save_ability IN ('str','dex') AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))='petrified');
    v_disadvantage:=v_save_ability='dex' AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))='restrained');
    v_target_auto_failure:=v_save_ability IN ('str','dex') AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('paralyzed','stunned','unconscious'));
    IF v_advantage AND v_disadvantage THEN
      v_advantage:=false; v_disadvantage:=false;
    END IF;
    v_target_natural_a:=1+floor(random()*20)::integer;
    v_target_natural_b:=NULL;
    v_roll_mode:='normal';
    IF v_advantage OR v_disadvantage THEN
      v_target_natural_b:=1+floor(random()*20)::integer;
      v_target_natural:=CASE WHEN v_advantage
        THEN greatest(v_target_natural_a,v_target_natural_b)
        ELSE least(v_target_natural_a,v_target_natural_b) END;
      v_target_dice:=jsonb_build_array(v_target_natural_a,v_target_natural_b);
      v_roll_mode:=CASE WHEN v_advantage THEN 'advantage' ELSE 'disadvantage' END;
    ELSE
      v_target_natural:=v_target_natural_a;
      v_target_dice:=jsonb_build_array(v_target_natural_a);
    END IF;
    v_target_total:=v_target_natural+v_target_save_bonus;
    v_target_success:=NOT v_target_auto_failure AND v_target_total>=v_save_dc;
    v_target_receipt_id:=gen_random_uuid();
    INSERT INTO gm_s02.spell_roll_receipts(
      receipt_id,parent_receipt_id,room_id,member_id,encounter_id,encounter_revision,
      sheet_revision,turn_no,spell_id,effect_id,kind,scope,target_actor_id,target_state_revision,
      caster_member_id,caster_sheet_revision,caster_state_revision,
      ability,save_dc,natural_roll,total,dice,success
    ) VALUES (
      v_target_receipt_id,v_receipt_id,p_room_id,p_caster_member_id,p_encounter_id,v_encounter.revision,
      v_target_sheet_revision,v_room.turn_no,p_spell_id,p_effect_id,'saving_throw','target',v_target_id,
      v_target.state_revision,p_caster_member_id,v_binding.revision,v_caster.state_revision,
      v_save_ability,v_save_dc,v_target_natural,v_target_total,v_target_dice,v_target_success
    );

    v_target_results:=v_target_results||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_target_receipt_id,'target_id',v_target_id,
      'target_state_revision',v_target.state_revision,'sheet_revision',v_target_sheet_revision,
      'ability',v_save_ability,'save_dc',v_save_dc,'natural',v_target_natural,
      'total',v_target_total,'success',v_target_success,'auto_failure',v_target_auto_failure,
      'proficient',v_target_proficient,'save_bonus',v_target_save_bonus,'dice',v_target_dice,'mode',v_roll_mode
    ));
    v_target_states:=v_target_states||jsonb_build_array(jsonb_build_object(
      'actor_id',v_target_id,'actor_type',v_target.actor_type,
      'armor_class',v_target.armor_class,'state_revision',v_target.state_revision,
      'source_revision',v_target.source_revision,'display_name',v_target.display_name
    ));
    v_roll_receipts:=v_roll_receipts||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_target_receipt_id,'effect_id',p_effect_id,'spell_id',p_spell_id,
      'kind','saving_throw','scope','target','target_id',v_target_id,
      'target_state_revision',v_target.state_revision,'sheet_revision',v_target_sheet_revision,
      'ability',v_save_ability,'dc',v_save_dc,'natural',v_target_natural,
      'total',v_target_total,'success',v_target_success,'auto_failure',v_target_auto_failure,
      'dice',v_target_dice,'mode',v_roll_mode
    ));
  END LOOP;

  v_response:=jsonb_build_object(
    'status','ready','receipt_id',v_receipt_id,'request_digest',p_request_digest,
    'roll_kind','spell_area_saving_throw','spell_id',p_spell_id,'effect_id',p_effect_id,
    'caster_member_id',p_caster_member_id,'caster_sheet_revision',v_binding.revision,
    'caster_state_revision',v_caster.state_revision,
    'encounter_id',p_encounter_id,'encounter_revision',v_encounter.revision,
    'target_actor_ids',to_jsonb(v_target_actor_ids),
    'scene_revision',v_scene.revision,
    'target_selection','server_scene_authoritative',
    'catalog_row',to_jsonb(v_spell),'approved_sheet',v_binding.approved_sheet,
    'encounter',jsonb_build_object('encounter_id',v_encounter.encounter_id,
      'revision',v_encounter.revision,'initiative_state',v_encounter.initiative_state),
    'turn',jsonb_build_object('turn_id',v_turn.turn_id,'revision',v_turn.revision,
      'action_used',v_turn.action_used,'bonus_action_used',v_turn.bonus_action_used,
      'reaction_used',v_turn.reaction_used),
    'caster_state',jsonb_build_object('actor_id',v_caster.actor_id,'actor_type',v_caster.actor_type,
      'armor_class',v_caster.armor_class,'source_revision',v_caster.source_revision,
      'state_revision',v_caster.state_revision),
    'target_states',v_target_states,
    'resources',v_resources,
    'save_ability',v_save_ability,'save_dc',v_save_dc,
    'target_results',v_target_results,
    'damage_context',jsonb_build_object(
      'receipt_id',v_damage_receipt_id,'effect_id',p_effect_id,'spell_id',p_spell_id,
      'kind','damage','scope','effect','target_id',NULL,
      'target_state_revision',v_caster.state_revision,
      'dice_expression',v_damage_formula,'critical',false,
      'total',v_damage_total,'dice',v_damage_dice
    ),
    'roll_receipts',v_roll_receipts,
    'engine_context',jsonb_build_object('caster_level',v_caster_level,
      'character_revision',v_binding.revision,'turn_revision',v_turn.revision)
  );
  UPDATE gm_s02.receipts SET result=v_response WHERE id=v_receipt_id;
  RETURN v_response;
END;
$fn$;
ALTER FUNCTION public.s02_roll_gm_spell_area_save_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_roll_gm_spell_area_save_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_spell_area_save_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text) TO service_role;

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
  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
  LOOP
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
     OR coalesce(cardinality(p_target_actor_ids),0)<1 OR cardinality(p_target_actor_ids)>100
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

  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=p_room_id FOR SHARE;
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
  IF NOT FOUND OR v_spell.spell_level IS DISTINCT FROM p_slot_level
     OR jsonb_typeof(v_spell.effect_recipes) IS DISTINCT FROM 'array'
     OR jsonb_array_length(v_spell.effect_recipes)<>1 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_AREA_SAVE_CATALOG_RECIPE_INVALID');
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
         AND v_effect->'damage'->'per_slot_level'<>'null'::jsonb) THEN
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
    v_names:=array_append(v_names,format('%s: %s (%s; DC %s)',
      v_name,CASE WHEN v_save.success THEN 'başarılı' ELSE 'başarısız' END,
      v_save.total,v_save.save_dc));
  END LOOP;

  PERFORM set_config('gm_combat.save_receipt_validated','batch',true);
  v_result:=public.gm_v5_cast_spell_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
    p_expected_character_revision,p_expected_turn_revision,p_gm_user_id,
    p_caster_member_id,p_command_id,p_operation_id,p_request_id,p_idempotency_key,
    p_request_digest,p_spell_id,p_slot_level,p_components_validated,'[]'::jsonb,p_effects
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN RETURN v_result; END IF;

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

  v_message:='Alan büyüsü kurtulma atışları · '||array_to_string(v_names,' | ')
    ||' · Ortak hasar: '||v_damage.dice_expression||' = '||v_damage.total
    ||' '||coalesce(v_effect->'damage'->>'type','hasar')||'.';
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
NOTIFY pgrst,'reload schema';
COMMIT;

     OR (v_distance->>'scene_revision')::bigint IS DISTINCT FROM v_scene.revision
     OR coalesce(v_distance->>'distance_cells','') !~ '^[0-9]+
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_caster_member_id uuid,p_spell_id text,p_slot_level integer,p_effect_id text,
  p_target_actor_ids text[],p_operation_id uuid,p_request_digest text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_spell gm_combat.spell_catalog_v1%ROWTYPE;
  v_effect jsonb;
  v_parent gm_s02.receipts%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_caster_player public.dnd_players%ROWTYPE;
  v_caster gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_target_player public.dnd_players%ROWTYPE;
  v_npc gm_combat.npc_combat_profiles%ROWTYPE;
  v_target_binding gm_s02.bindings%ROWTYPE;
  v_caster_sheet jsonb;
  v_target_sheet jsonb;
  v_spellcasting jsonb;
  v_created_slots jsonb;
  v_used_slots jsonb;
  v_resources jsonb;
  v_class text;
  v_subclass text;
  v_caster_level integer;
  v_caster_ability text;
  v_caster_score integer;
  v_caster_modifier integer;
  v_proficiency integer;
  v_save_ability text;
  v_save_dc integer;
  v_damage_formula text;
  v_scale jsonb;
  v_formula_match text[];
  v_damage_count integer;
  v_damage_sides integer;
  v_damage_die integer;
  v_damage_index integer;
  v_damage_total integer:=0;
  v_damage_dice jsonb:='[]'::jsonb;
  v_damage_receipt_id uuid:=gen_random_uuid();
  v_receipt_id uuid:=gen_random_uuid();
  v_permit_id uuid:=gen_random_uuid();
  v_target_receipt_id uuid;
  v_target_id text;
  v_target_sheet_revision bigint;
  v_target_level integer;
  v_ability_long text;
  v_ability_text text;
  v_ability_score integer;
  v_ability_modifier integer;
  v_target_proficient boolean;
  v_target_save_bonus integer;
  v_target_save_bonus_text text;
  v_target_natural_a integer;
  v_target_natural_b integer;
  v_target_natural integer;
  v_target_total integer;
  v_target_success boolean;
  v_target_auto_failure boolean;
  v_advantage boolean;
  v_disadvantage boolean;
  v_roll_mode text;
  v_target_dice jsonb;
  v_target_results jsonb:='[]'::jsonb;
  v_target_states jsonb:='[]'::jsonb;
  v_roll_receipts jsonb:='[]'::jsonb;
  v_response jsonb;
  v_existing jsonb;
  v_permit_content text;
  v_now timestamptz:=clock_timestamp();
  v_target_count integer;
  v_minimum integer;
  v_maximum integer;
  v_area boolean;
  v_save_display text;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'S02_SPELL_AREA_SAVE_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL
     OR p_encounter_id IS NULL OR p_caster_member_id IS NULL
     OR p_operation_id IS NULL OR coalesce(p_request_digest,'') !~ '^sha256:[0-9a-f]{64}$'
     OR coalesce(p_spell_id,'') !~ '^[a-z0-9]+(?:_[a-z0-9]+)*$'
     OR coalesce(p_effect_id,'') !~ '^[a-z0-9_]{1,120}$'
     OR p_slot_level NOT BETWEEN 0 AND 9
     OR p_expected_revision IS NULL OR p_expected_revision<1
     OR p_expected_character_revision IS NULL OR p_expected_character_revision<1
     OR p_expected_turn_revision IS NULL OR p_expected_turn_revision<1
     OR coalesce(cardinality(p_target_actor_ids),0)<1
     OR cardinality(p_target_actor_ids)>100
     OR EXISTS(SELECT 1 FROM unnest(p_target_actor_ids) x(value)
       WHERE coalesce(length(value),0) NOT BETWEEN 1 AND 100)
     OR cardinality(p_target_actor_ids)<>(
       SELECT count(DISTINCT value) FROM unnest(p_target_actor_ids) x(value))
  THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_SAVE_INPUT_INVALID');
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_s02:spell-area-save:'||p_operation_id::text,0));
  SELECT * INTO v_room FROM public.dnd_rooms WHERE id=p_room_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_SAVE_ROOM_INVALID');
  END IF;

  -- The operation UUID is also the S-02 action UUID. This unique root receipt
  -- makes preflight retries reuse the same server dice instead of rerolling.
  SELECT * INTO v_parent FROM gm_s02.receipts
   WHERE room_id=p_room_id AND member_id=p_caster_member_id AND action_id=p_operation_id
   FOR UPDATE;
  IF FOUND THEN
    IF v_parent.result->>'request_digest' IS DISTINCT FROM p_request_digest
       OR v_parent.result->>'spell_id' IS DISTINCT FROM p_spell_id
       OR v_parent.result->>'effect_id' IS DISTINCT FROM p_effect_id
       OR v_parent.result->'target_actor_ids' IS DISTINCT FROM to_jsonb(p_target_actor_ids) THEN
      RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_SAVE_OPERATION_REUSE');
    END IF;
    RETURN v_parent.result;
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=p_room_id AND world_id=p_world_id AND campaign_id=p_campaign_id
     AND encounter_id=p_encounter_id AND status='active' FOR SHARE;
  IF NOT FOUND OR v_encounter.revision IS DISTINCT FROM p_expected_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_SAVE_ENCOUNTER_CHANGED');
  END IF;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id FOR SHARE;
  IF NOT FOUND OR v_turn.revision IS DISTINCT FROM p_expected_turn_revision
     OR v_turn.actor_id IS DISTINCT FROM p_caster_member_id::text
     OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM p_caster_member_id::text THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_SAVE_TURN_CHANGED');
  END IF;

  SELECT * INTO v_caster_player FROM public.dnd_players
   WHERE id=p_caster_member_id AND room_id=p_room_id AND role='player' FOR SHARE;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_caster_member_id FOR SHARE;
  SELECT * INTO v_caster FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_caster_member_id::text FOR SHARE;
  IF v_caster_player.id IS NULL OR v_binding.member_id IS NULL
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_binding.revision IS DISTINCT FROM p_expected_character_revision
     OR gm_s02.character_roll_signature(v_caster_player.character)
        IS DISTINCT FROM gm_s02.character_roll_signature(v_binding.approved_sheet)
     OR v_caster.actor_id IS NULL OR v_caster.actor_type<>'player'
     OR v_caster.source_revision IS DISTINCT FROM v_binding.revision
     OR v_caster.state_revision<1 THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_SAVE_CASTER_NOT_APPROVED');
  END IF;

  SELECT * INTO v_spell FROM gm_combat.spell_catalog_v1
   WHERE spell_id=p_spell_id AND status='verified' AND ruleset='dnd5e-2014' FOR SHARE;
  IF NOT FOUND OR v_spell.spell_level IS DISTINCT FROM p_slot_level
     OR jsonb_typeof(v_spell.effect_recipes) IS DISTINCT FROM 'array'
     OR jsonb_array_length(v_spell.effect_recipes)<>1 THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_SAVE_BASE_RECIPE_REQUIRED');
  END IF;
  SELECT value INTO v_effect FROM jsonb_array_elements(v_spell.effect_recipes)
   WHERE value->>'effect_id'=p_effect_id AND value->>'kind'='damage'
     AND value->'save' IS NOT NULL AND value->'save'<>'null'::jsonb;
  IF v_effect IS NULL OR v_effect->'trigger'->>'event_type'<>'spell_cast'
     OR coalesce(v_effect->'target'->>'entity_type','')<>'creature'
     OR coalesce(v_effect->'save'->>'damage_on_success','') NOT IN ('none','half','full')
     OR coalesce(v_effect->'save'->>'damage_on_failure','') NOT IN ('none','half','full')
     OR (v_effect->'damage'->'per_slot_level' IS NOT NULL
         AND v_effect->'damage'->'per_slot_level'<>'null'::jsonb)
  THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_SAVE_RECIPE_UNSUPPORTED');
  END IF;

  v_area:=v_effect->'target'->>'role'='all_eligible_creatures'
    AND jsonb_typeof(v_effect->'target'->'area')='object';
  IF NOT v_area THEN
    IF v_effect->'target'->>'role'<>'selected_target'
       OR v_effect->'target'->'count'->>'unit'<>'creatures'
       OR coalesce(v_effect->'target'->'count'->>'minimum','') !~ '^[1-9][0-9]?$'
       OR coalesce(v_effect->'target'->'count'->>'maximum','') !~ '^[2-9][0-9]?$'
    THEN
      RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_OR_MULTITARGET_RECIPE_REQUIRED');
    END IF;
    v_minimum:=(v_effect->'target'->'count'->>'minimum')::integer;
    v_maximum:=(v_effect->'target'->'count'->>'maximum')::integer;
    IF cardinality(p_target_actor_ids)<v_minimum OR cardinality(p_target_actor_ids)>v_maximum THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_MULTITARGET_COUNT_INVALID');
    END IF;
  END IF;

  v_caster_sheet:=v_binding.approved_sheet;
  IF coalesce(v_caster_sheet->>'level','') !~ '^[1-9][0-9]?$'
     OR jsonb_typeof(v_caster_sheet->'abilityScores') IS DISTINCT FROM 'object' THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_SNAPSHOT_INVALID');
  END IF;
  v_caster_level:=(v_caster_sheet->>'level')::integer;
  IF v_caster_level NOT BETWEEN 1 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_LEVEL_INVALID');
  END IF;
  v_spellcasting:=coalesce(v_caster_sheet->'spellcasting','{}'::jsonb);
  IF jsonb_typeof(v_spellcasting)<>'object' THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_SPELLCASTING_INVALID');
  END IF;
  v_class:=coalesce(v_caster_sheet->>'class',v_caster_sheet->>'className','');
  v_subclass:=lower(coalesce(v_caster_sheet->>'subclass',''));
  v_created_slots:=coalesce(v_spellcasting->'createdSlots','{}'::jsonb);
  v_used_slots:=coalesce(v_spellcasting->'usedSlots','{}'::jsonb);
  IF p_slot_level>0 THEN
    IF jsonb_typeof(v_created_slots)<>'object' OR jsonb_typeof(v_used_slots)<>'object'
       OR coalesce(v_used_slots->>p_slot_level::text,'0') !~ '^[0-9]{1,3}$' THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_SLOT_COUNTERS_INVALID');
    END IF;
    v_resources:=jsonb_build_object('kind',CASE WHEN lower(v_class) IN ('warlock','sehhar')
       THEN 'pact_magic' ELSE 'spell_slot' END,
       'slot_level',p_slot_level,
       'slot_total',gm_combat.spell_slot_total_v1(v_class,v_subclass,v_caster_level,p_slot_level,v_created_slots),
       'slot_used',coalesce((v_used_slots->>p_slot_level::text)::integer,0));
    IF (v_resources->>'slot_total')::integer<1
       OR (v_resources->>'slot_used')::integer>=(v_resources->>'slot_total')::integer THEN
      RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_NO_SLOT_AVAILABLE');
    END IF;
  ELSE
    v_resources:=jsonb_build_object('kind','cantrip','slot_level',0,'slot_total',0,'slot_used',0);
  END IF;

  v_class:=regexp_replace(translate(lower(v_class),'çğıöşü','cgiosu'),'[^a-z0-9]','','g');
  v_caster_ability:=gm_combat.normalize_ability_2014(coalesce(nullif(v_spellcasting->>'castingAbility',''),
    CASE v_class WHEN 'bard' THEN 'cha' WHEN 'cleric' THEN 'wis' WHEN 'druid' THEN 'wis'
      WHEN 'paladin' THEN 'cha' WHEN 'ranger' THEN 'wis' WHEN 'sorcerer' THEN 'cha'
      WHEN 'warlock' THEN 'cha' WHEN 'sehhar' THEN 'cha' WHEN 'wizard' THEN 'int'
      WHEN 'fighter' THEN CASE WHEN regexp_replace(lower(coalesce(v_caster_sheet->>'subclass','')),'[^a-z0-9]','','g')='eldritchknight' THEN 'int' END
      WHEN 'rogue' THEN CASE WHEN regexp_replace(lower(coalesce(v_caster_sheet->>'subclass','')),'[^a-z0-9]','','g')='arcanetrickster' THEN 'int' END
    END));
  v_ability_long:=CASE v_caster_ability WHEN 'str' THEN 'strength' WHEN 'dex' THEN 'dexterity'
    WHEN 'con' THEN 'constitution' WHEN 'int' THEN 'intelligence' WHEN 'wis' THEN 'wisdom'
    WHEN 'cha' THEN 'charisma' END;
  IF v_caster_ability IS NULL OR coalesce(v_caster_sheet->'abilityScores'->>v_caster_ability,
      v_caster_sheet->'abilityScores'->>v_ability_long,'') !~ '^[0-9]{1,2}$' THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_CASTER_ABILITY_UNAVAILABLE');
  END IF;
  v_caster_score:=coalesce(v_caster_sheet->'abilityScores'->>v_caster_ability,
    v_caster_sheet->'abilityScores'->>v_ability_long)::integer;
  IF v_caster_score NOT BETWEEN 3 AND 30 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_ABILITY_INVALID');
  END IF;
  v_caster_modifier:=floor((v_caster_score-10)::numeric/2)::integer;
  v_proficiency:=2+floor((v_caster_level-1)::numeric/4)::integer;
  v_save_ability:=gm_combat.normalize_ability_2014(v_effect->'save'->>'ability');
  IF v_save_ability IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_SAVE_ABILITY_INVALID');
  END IF;
  v_save_dc:=8+v_caster_modifier+v_proficiency;

  v_damage_formula:=v_effect->'damage'->>'dice';
  IF jsonb_typeof(v_effect->'damage'->'per_character_level')='array'
     AND jsonb_array_length(v_effect->'damage'->'per_character_level')>0 THEN
    SELECT value INTO v_scale FROM jsonb_array_elements(v_effect->'damage'->'per_character_level')
     WHERE coalesce(value->>'at_level','') ~ '^[0-9]+$'
       AND (value->>'at_level')::integer<=v_caster_level
     ORDER BY (value->>'at_level')::integer DESC LIMIT 1;
    IF v_scale IS NULL THEN
      RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_DAMAGE_SCALING_UNAVAILABLE');
    END IF;
    v_damage_formula:=v_scale->>'dice';
  END IF;
  v_formula_match:=regexp_match(v_damage_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');
  IF v_formula_match IS NULL THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_DAMAGE_FORMULA_UNSUPPORTED');
  END IF;
  v_damage_count:=v_formula_match[1]::integer;
  v_damage_sides:=v_formula_match[2]::integer;

  v_permit_content:=format('GM_SPELL_AREA_SAVE:%s:%s:%s:%s:%s:%s:%s:%s',
    p_operation_id,p_room_id,p_caster_member_id,p_encounter_id,p_spell_id,p_effect_id,
    p_request_digest,array_to_string(p_target_actor_ids,','));
  INSERT INTO gm_s02.permits(
    id,room_id,member_id,action_id,turn_no,ability,skill,mode,expires_at,content_hash,sheet_revision
  ) VALUES (
    v_permit_id,p_room_id,p_caster_member_id,p_operation_id,v_room.turn_no,v_save_ability,NULL,'normal',
    v_now+interval '5 minutes',
    encode(sha256(convert_to(trim(v_permit_content),'UTF8')),'hex'),v_binding.revision
  );
  INSERT INTO gm_s02.receipts(
    id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at
  ) VALUES (
    v_receipt_id,v_permit_id,p_room_id,p_caster_member_id,p_operation_id,v_room.turn_no,
    jsonb_build_object('roll_kind','spell_area_saving_throw','request_digest',p_request_digest),
    v_now+interval '1 year',v_now
  );

  -- Exactly one server damage roll is shared by the entire spell effect.
  FOR v_damage_index IN 1..v_damage_count LOOP
    v_damage_die:=1+floor(random()*v_damage_sides)::integer;
    v_damage_total:=v_damage_total+v_damage_die;
    v_damage_dice:=v_damage_dice||jsonb_build_array(v_damage_die);
  END LOOP;
  INSERT INTO gm_s02.spell_roll_receipts(
    receipt_id,parent_receipt_id,room_id,member_id,encounter_id,encounter_revision,
    sheet_revision,turn_no,spell_id,effect_id,kind,scope,target_actor_id,target_state_revision,
    caster_member_id,caster_sheet_revision,caster_state_revision,
    dice_expression,critical,total,dice
  ) VALUES (
    v_damage_receipt_id,v_receipt_id,p_room_id,p_caster_member_id,p_encounter_id,v_encounter.revision,
    v_binding.revision,v_room.turn_no,p_spell_id,p_effect_id,'damage','effect',
    'effect:'||p_effect_id,v_caster.state_revision,p_caster_member_id,v_binding.revision,
    v_caster.state_revision,v_damage_formula,false,v_damage_total,v_damage_dice
  );
  v_roll_receipts:=jsonb_build_array(jsonb_build_object(
    'receipt_id',v_damage_receipt_id,'effect_id',p_effect_id,'spell_id',p_spell_id,
    'kind','damage','scope','effect','target_id',NULL,
    'target_state_revision',v_caster.state_revision,
    'dice_expression',v_damage_formula,'critical',false,
    'total',v_damage_total,'dice',v_damage_dice
  ));

  FOR v_target_id IN SELECT value FROM unnest(p_target_actor_ids) x(value) ORDER BY array_position(p_target_actor_ids,value)
  LOOP
    SELECT * INTO v_target FROM gm_combat.combatant_states
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_target_id FOR SHARE;
    IF NOT FOUND OR v_target.actor_type NOT IN ('player','npc') OR v_target.source_revision<1
       OR v_target.state_revision<1 OR jsonb_typeof(v_target.ability_scores) IS DISTINCT FROM 'object' THEN
      RAISE EXCEPTION 'S02_SPELL_AREA_TARGET_NOT_VERIFIED:%',v_target_id;
    END IF;

    IF v_target.actor_type='player' THEN
      IF v_target_id !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' THEN
        RAISE EXCEPTION 'S02_SPELL_AREA_PLAYER_ID_INVALID:%',v_target_id;
      END IF;
      SELECT * INTO v_target_player FROM public.dnd_players
       WHERE id=v_target_id::uuid AND room_id=p_room_id AND role='player' FOR SHARE;
      SELECT * INTO v_target_binding FROM gm_s02.bindings
       WHERE room_id=p_room_id AND member_id=v_target_id::uuid FOR SHARE;
      IF v_target_player.id IS NULL OR v_target_binding.member_id IS NULL
         OR v_target_binding.approved_sheet IS NULL
         OR v_target_binding.revision IS DISTINCT FROM v_target_binding.approved_revision
         OR gm_s02.character_roll_signature(v_target_player.character)
            IS DISTINCT FROM gm_s02.character_roll_signature(v_target_binding.approved_sheet)
         OR v_target.source_revision IS DISTINCT FROM v_target_binding.revision THEN
        RAISE EXCEPTION 'S02_SPELL_AREA_PLAYER_APPROVAL_CHANGED:%',v_target_id;
      END IF;
      v_target_sheet:=v_target_binding.approved_sheet;
      v_target_sheet_revision:=v_target_binding.revision;
    ELSE
      SELECT * INTO v_npc FROM gm_combat.npc_combat_profiles
       WHERE room_id=p_room_id AND actor_id=v_target_id
         AND revision=v_target.source_revision AND approved_at IS NOT NULL FOR SHARE;
      IF NOT FOUND OR v_target.sheet_snapshot IS DISTINCT FROM v_npc.profile THEN
        RAISE EXCEPTION 'S02_SPELL_AREA_NPC_PROFILE_NOT_APPROVED:%',v_target_id;
      END IF;
      v_target_sheet:=coalesce(v_npc.profile->'statBlock','{}'::jsonb);
      v_target_sheet_revision:=v_npc.revision;
    END IF;

    v_ability_long:=CASE v_save_ability WHEN 'str' THEN 'strength' WHEN 'dex' THEN 'dexterity'
      WHEN 'con' THEN 'constitution' WHEN 'int' THEN 'intelligence' WHEN 'wis' THEN 'wisdom'
      WHEN 'cha' THEN 'charisma' END;
    v_ability_text:=coalesce(v_target_sheet->'abilityScores'->>v_save_ability,
      v_target_sheet->'abilityScores'->>v_ability_long,
      v_target.ability_scores->>v_save_ability,
      v_target.ability_scores->>v_ability_long);
    IF coalesce(v_ability_text,'') !~ '^[0-9]{1,2}$' THEN
      RAISE EXCEPTION 'S02_SPELL_AREA_TARGET_ABILITY_UNAVAILABLE:%',v_target_id;
    END IF;
    v_ability_score:=v_ability_text::integer;
    IF v_ability_score NOT BETWEEN 3 AND 30 THEN
      RAISE EXCEPTION 'S02_SPELL_AREA_TARGET_ABILITY_INVALID:%',v_target_id;
    END IF;
    v_ability_modifier:=floor((v_ability_score-10)::numeric/2)::integer;
    v_target_proficient:=false;
    IF v_target.actor_type='player' THEN
      v_target_level:=CASE WHEN coalesce(v_target_sheet->>'level','') ~ '^[1-9][0-9]?$'
        THEN (v_target_sheet->>'level')::integer ELSE 1 END;
      v_target_proficient:=gm_combat.has_saving_throw_proficiency_2014(v_target_sheet,v_save_ability);
      v_target_save_bonus:=v_ability_modifier
        + CASE WHEN v_target_proficient THEN 2+floor((v_target_level-1)::numeric/4)::integer ELSE 0 END
        + gm_combat.saving_throw_bonus_2014(v_target_sheet,v_save_ability);
    ELSE
      -- NPC profiles store their explicit final save bonuses in statBlock.savingThrowBonuses.
      -- Missing entries mean an unproficient ability check: ability modifier only, never guessed proficiency.
      v_target_save_bonus_text:=coalesce(
        v_target_sheet->'savingThrowBonuses'->>v_save_ability,
        v_target_sheet->'savingThrowBonuses'->>v_ability_long);
      IF v_target_save_bonus_text IS NOT NULL THEN
        IF v_target_save_bonus_text !~ '^-?[0-9]{1,2}$'
           OR v_target_save_bonus_text::integer NOT BETWEEN -5 AND 20 THEN
          RAISE EXCEPTION 'S02_SPELL_AREA_NPC_SAVE_BONUS_INVALID:%',v_target_id;
        END IF;
        v_target_save_bonus:=v_target_save_bonus_text::integer;
        v_target_proficient:=true;
      ELSE
        RAISE EXCEPTION 'S02_SPELL_AREA_NPC_SAVE_BONUS_REQUIRED:%',v_target_id;
      END IF;
    END IF;

    v_advantage:=v_save_ability IN ('str','dex') AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))='petrified');
    v_disadvantage:=v_save_ability='dex' AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))='restrained');
    v_target_auto_failure:=v_save_ability IN ('str','dex') AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('paralyzed','stunned','unconscious'));
    IF v_advantage AND v_disadvantage THEN
      v_advantage:=false; v_disadvantage:=false;
    END IF;
    v_target_natural_a:=1+floor(random()*20)::integer;
    v_target_natural_b:=NULL;
    v_roll_mode:='normal';
    IF v_advantage OR v_disadvantage THEN
      v_target_natural_b:=1+floor(random()*20)::integer;
      v_target_natural:=CASE WHEN v_advantage
        THEN greatest(v_target_natural_a,v_target_natural_b)
        ELSE least(v_target_natural_a,v_target_natural_b) END;
      v_target_dice:=jsonb_build_array(v_target_natural_a,v_target_natural_b);
      v_roll_mode:=CASE WHEN v_advantage THEN 'advantage' ELSE 'disadvantage' END;
    ELSE
      v_target_natural:=v_target_natural_a;
      v_target_dice:=jsonb_build_array(v_target_natural_a);
    END IF;
    v_target_total:=v_target_natural+v_target_save_bonus;
    v_target_success:=NOT v_target_auto_failure AND v_target_total>=v_save_dc;
    v_target_receipt_id:=gen_random_uuid();
    INSERT INTO gm_s02.spell_roll_receipts(
      receipt_id,parent_receipt_id,room_id,member_id,encounter_id,encounter_revision,
      sheet_revision,turn_no,spell_id,effect_id,kind,scope,target_actor_id,target_state_revision,
      caster_member_id,caster_sheet_revision,caster_state_revision,
      ability,save_dc,natural_roll,total,dice,success
    ) VALUES (
      v_target_receipt_id,v_receipt_id,p_room_id,p_caster_member_id,p_encounter_id,v_encounter.revision,
      v_target_sheet_revision,v_room.turn_no,p_spell_id,p_effect_id,'saving_throw','target',v_target_id,
      v_target.state_revision,p_caster_member_id,v_binding.revision,v_caster.state_revision,
      v_save_ability,v_save_dc,v_target_natural,v_target_total,v_target_dice,v_target_success
    );

    v_target_results:=v_target_results||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_target_receipt_id,'target_id',v_target_id,
      'target_state_revision',v_target.state_revision,'sheet_revision',v_target_sheet_revision,
      'ability',v_save_ability,'save_dc',v_save_dc,'natural',v_target_natural,
      'total',v_target_total,'success',v_target_success,'auto_failure',v_target_auto_failure,
      'proficient',v_target_proficient,'save_bonus',v_target_save_bonus,'dice',v_target_dice,'mode',v_roll_mode
    ));
    v_target_states:=v_target_states||jsonb_build_array(jsonb_build_object(
      'actor_id',v_target_id,'actor_type',v_target.actor_type,
      'armor_class',v_target.armor_class,'state_revision',v_target.state_revision,
      'source_revision',v_target.source_revision,'display_name',v_target.display_name
    ));
    v_roll_receipts:=v_roll_receipts||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_target_receipt_id,'effect_id',p_effect_id,'spell_id',p_spell_id,
      'kind','saving_throw','scope','target','target_id',v_target_id,
      'target_state_revision',v_target.state_revision,'sheet_revision',v_target_sheet_revision,
      'ability',v_save_ability,'dc',v_save_dc,'natural',v_target_natural,
      'total',v_target_total,'success',v_target_success,'auto_failure',v_target_auto_failure,
      'dice',v_target_dice,'mode',v_roll_mode
    ));
  END LOOP;

  v_response:=jsonb_build_object(
    'status','ready','receipt_id',v_receipt_id,'request_digest',p_request_digest,
    'roll_kind','spell_area_saving_throw','spell_id',p_spell_id,'effect_id',p_effect_id,
    'caster_member_id',p_caster_member_id,'caster_sheet_revision',v_binding.revision,
    'caster_state_revision',v_caster.state_revision,
    'encounter_id',p_encounter_id,'encounter_revision',v_encounter.revision,
    'target_actor_ids',to_jsonb(p_target_actor_ids),
    'catalog_row',to_jsonb(v_spell),'approved_sheet',v_binding.approved_sheet,
    'encounter',jsonb_build_object('encounter_id',v_encounter.encounter_id,
      'revision',v_encounter.revision,'initiative_state',v_encounter.initiative_state),
    'turn',jsonb_build_object('turn_id',v_turn.turn_id,'revision',v_turn.revision,
      'action_used',v_turn.action_used,'bonus_action_used',v_turn.bonus_action_used,
      'reaction_used',v_turn.reaction_used),
    'caster_state',jsonb_build_object('actor_id',v_caster.actor_id,'actor_type',v_caster.actor_type,
      'armor_class',v_caster.armor_class,'source_revision',v_caster.source_revision,
      'state_revision',v_caster.state_revision),
    'target_states',v_target_states,
    'resources',v_resources,
    'save_ability',v_save_ability,'save_dc',v_save_dc,
    'target_results',v_target_results,
    'damage_context',jsonb_build_object(
      'receipt_id',v_damage_receipt_id,'effect_id',p_effect_id,'spell_id',p_spell_id,
      'kind','damage','scope','effect','target_id',NULL,
      'target_state_revision',v_caster.state_revision,
      'dice_expression',v_damage_formula,'critical',false,
      'total',v_damage_total,'dice',v_damage_dice
    ),
    'roll_receipts',v_roll_receipts,
    'engine_context',jsonb_build_object('caster_level',v_caster_level,
      'character_revision',v_binding.revision,'turn_revision',v_turn.revision)
  );
  UPDATE gm_s02.receipts SET result=v_response WHERE id=v_receipt_id;
  RETURN v_response;
END;
$fn$;
ALTER FUNCTION public.s02_roll_gm_spell_area_save_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_roll_gm_spell_area_save_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_spell_area_save_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text) TO service_role;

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
  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
  LOOP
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


CREATE OR REPLACE FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_gm_user_id uuid,p_caster_member_id uuid,p_command_id uuid,p_operation_id uuid,p_request_id uuid,
  p_idempotency_key text,p_request_digest text,p_spell_id text,p_slot_level integer,
  p_components_validated boolean,p_target_actor_ids text[],p_s02_area_receipt_id uuid,p_effects jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_parent gm_s02.receipts%ROWTYPE;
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
     OR coalesce(cardinality(p_target_actor_ids),0)<1 OR cardinality(p_target_actor_ids)>100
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
  IF NOT FOUND OR v_spell.spell_level IS DISTINCT FROM p_slot_level
     OR jsonb_typeof(v_spell.effect_recipes) IS DISTINCT FROM 'array'
     OR jsonb_array_length(v_spell.effect_recipes)<>1 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_AREA_SAVE_CATALOG_RECIPE_INVALID');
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
         AND v_effect->'damage'->'per_slot_level'<>'null'::jsonb) THEN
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
    v_names:=array_append(v_names,format('%s: %s (%s; DC %s)',
      v_name,CASE WHEN v_save.success THEN 'başarılı' ELSE 'başarısız' END,
      v_save.total,v_save.save_dc));
  END LOOP;

  PERFORM set_config('gm_combat.save_receipt_validated','batch',true);
  v_result:=public.gm_v5_cast_spell_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
    p_expected_character_revision,p_expected_turn_revision,p_gm_user_id,
    p_caster_member_id,p_command_id,p_operation_id,p_request_id,p_idempotency_key,
    p_request_digest,p_spell_id,p_slot_level,p_components_validated,'[]'::jsonb,p_effects
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN RETURN v_result; END IF;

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

  v_message:='Alan büyüsü kurtulma atışları · '||array_to_string(v_names,' | ')
    ||' · Ortak hasar: '||v_damage.dice_expression||' = '||v_damage.total
    ||' '||coalesce(v_effect->'damage'->>'type','hasar')||'.';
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
NOTIFY pgrst,'reload schema';
COMMIT;
 THEN
   RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_AREA_TOKEN_INVALID',
     'actor_id',v_actor_id,'scene_revision',v_scene.revision);
  END IF;
  IF (v_distance->>'distance_cells')::integer<=p_radius_cells THEN
   v_target_ids:=array_append(v_target_ids,v_actor_id);
  END IF;
 END LOOP;
 RETURN jsonb_build_object('status','ready','scene_revision',v_scene.revision,'target_actor_ids',to_jsonb(v_target_ids),
  'target_selection','server_scene_authoritative','distance_rule','2014_grid_nearest_occupied_square');
END;
$function$;
ALTER FUNCTION gm_s02.scene_self_area_target_ids_2014(uuid,uuid,text,integer,boolean) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.scene_self_area_target_ids_2014(uuid,uuid,text,integer,boolean)
 FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_roll_gm_spell_area_save_v1(
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_caster_member_id uuid,p_spell_id text,p_slot_level integer,p_effect_id text,
  p_target_actor_ids text[],p_operation_id uuid,p_request_digest text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_spell gm_combat.spell_catalog_v1%ROWTYPE;
  v_effect jsonb;
  v_parent gm_s02.receipts%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_caster_player public.dnd_players%ROWTYPE;
  v_caster gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_target_player public.dnd_players%ROWTYPE;
  v_npc gm_combat.npc_combat_profiles%ROWTYPE;
  v_target_binding gm_s02.bindings%ROWTYPE;
  v_caster_sheet jsonb;
  v_target_sheet jsonb;
  v_spellcasting jsonb;
  v_created_slots jsonb;
  v_used_slots jsonb;
  v_resources jsonb;
  v_class text;
  v_subclass text;
  v_caster_level integer;
  v_caster_ability text;
  v_caster_score integer;
  v_caster_modifier integer;
  v_proficiency integer;
  v_save_ability text;
  v_save_dc integer;
  v_damage_formula text;
  v_scale jsonb;
  v_formula_match text[];
  v_damage_count integer;
  v_damage_sides integer;
  v_damage_die integer;
  v_damage_index integer;
  v_damage_total integer:=0;
  v_damage_dice jsonb:='[]'::jsonb;
  v_damage_receipt_id uuid:=gen_random_uuid();
  v_receipt_id uuid:=gen_random_uuid();
  v_permit_id uuid:=gen_random_uuid();
  v_target_receipt_id uuid;
  v_target_id text;
  v_target_sheet_revision bigint;
  v_target_level integer;
  v_ability_long text;
  v_ability_text text;
  v_ability_score integer;
  v_ability_modifier integer;
  v_target_proficient boolean;
  v_target_save_bonus integer;
  v_target_save_bonus_text text;
  v_target_natural_a integer;
  v_target_natural_b integer;
  v_target_natural integer;
  v_target_total integer;
  v_target_success boolean;
  v_target_auto_failure boolean;
  v_advantage boolean;
  v_disadvantage boolean;
  v_roll_mode text;
  v_target_dice jsonb;
  v_target_results jsonb:='[]'::jsonb;
  v_target_states jsonb:='[]'::jsonb;
  v_roll_receipts jsonb:='[]'::jsonb;
  v_response jsonb;
  v_existing jsonb;
  v_permit_content text;
  v_now timestamptz:=clock_timestamp();
  v_target_count integer;
  v_minimum integer;
  v_maximum integer;
  v_area boolean;
  v_save_display text;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'S02_SPELL_AREA_SAVE_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL
     OR p_encounter_id IS NULL OR p_caster_member_id IS NULL
     OR p_operation_id IS NULL OR coalesce(p_request_digest,'') !~ '^sha256:[0-9a-f]{64}$'
     OR coalesce(p_spell_id,'') !~ '^[a-z0-9]+(?:_[a-z0-9]+)*$'
     OR coalesce(p_effect_id,'') !~ '^[a-z0-9_]{1,120}$'
     OR p_slot_level NOT BETWEEN 0 AND 9
     OR p_expected_revision IS NULL OR p_expected_revision<1
     OR p_expected_character_revision IS NULL OR p_expected_character_revision<1
     OR p_expected_turn_revision IS NULL OR p_expected_turn_revision<1
     OR coalesce(cardinality(p_target_actor_ids),0)<1
     OR cardinality(p_target_actor_ids)>100
     OR EXISTS(SELECT 1 FROM unnest(p_target_actor_ids) x(value)
       WHERE coalesce(length(value),0) NOT BETWEEN 1 AND 100)
     OR cardinality(p_target_actor_ids)<>(
       SELECT count(DISTINCT value) FROM unnest(p_target_actor_ids) x(value))
  THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_SAVE_INPUT_INVALID');
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_s02:spell-area-save:'||p_operation_id::text,0));
  SELECT * INTO v_room FROM public.dnd_rooms WHERE id=p_room_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_SAVE_ROOM_INVALID');
  END IF;

  -- The operation UUID is also the S-02 action UUID. This unique root receipt
  -- makes preflight retries reuse the same server dice instead of rerolling.
  SELECT * INTO v_parent FROM gm_s02.receipts
   WHERE room_id=p_room_id AND member_id=p_caster_member_id AND action_id=p_operation_id
   FOR UPDATE;
  IF FOUND THEN
    IF v_parent.result->>'request_digest' IS DISTINCT FROM p_request_digest
       OR v_parent.result->>'spell_id' IS DISTINCT FROM p_spell_id
       OR v_parent.result->>'effect_id' IS DISTINCT FROM p_effect_id
       OR v_parent.result->'target_actor_ids' IS DISTINCT FROM to_jsonb(p_target_actor_ids) THEN
      RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_SAVE_OPERATION_REUSE');
    END IF;
    RETURN v_parent.result;
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=p_room_id AND world_id=p_world_id AND campaign_id=p_campaign_id
     AND encounter_id=p_encounter_id AND status='active' FOR SHARE;
  IF NOT FOUND OR v_encounter.revision IS DISTINCT FROM p_expected_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_SAVE_ENCOUNTER_CHANGED');
  END IF;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id FOR SHARE;
  IF NOT FOUND OR v_turn.revision IS DISTINCT FROM p_expected_turn_revision
     OR v_turn.actor_id IS DISTINCT FROM p_caster_member_id::text
     OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM p_caster_member_id::text THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_SAVE_TURN_CHANGED');
  END IF;

  SELECT * INTO v_caster_player FROM public.dnd_players
   WHERE id=p_caster_member_id AND room_id=p_room_id AND role='player' FOR SHARE;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_caster_member_id FOR SHARE;
  SELECT * INTO v_caster FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_caster_member_id::text FOR SHARE;
  IF v_caster_player.id IS NULL OR v_binding.member_id IS NULL
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_binding.revision IS DISTINCT FROM p_expected_character_revision
     OR gm_s02.character_roll_signature(v_caster_player.character)
        IS DISTINCT FROM gm_s02.character_roll_signature(v_binding.approved_sheet)
     OR v_caster.actor_id IS NULL OR v_caster.actor_type<>'player'
     OR v_caster.source_revision IS DISTINCT FROM v_binding.revision
     OR v_caster.state_revision<1 THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_SAVE_CASTER_NOT_APPROVED');
  END IF;

  SELECT * INTO v_spell FROM gm_combat.spell_catalog_v1
   WHERE spell_id=p_spell_id AND status='verified' AND ruleset='dnd5e-2014' FOR SHARE;
  IF NOT FOUND OR v_spell.spell_level IS DISTINCT FROM p_slot_level
     OR jsonb_typeof(v_spell.effect_recipes) IS DISTINCT FROM 'array'
     OR jsonb_array_length(v_spell.effect_recipes)<>1 THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_SAVE_BASE_RECIPE_REQUIRED');
  END IF;
  SELECT value INTO v_effect FROM jsonb_array_elements(v_spell.effect_recipes)
   WHERE value->>'effect_id'=p_effect_id AND value->>'kind'='damage'
     AND value->'save' IS NOT NULL AND value->'save'<>'null'::jsonb;
  IF v_effect IS NULL OR v_effect->'trigger'->>'event_type'<>'spell_cast'
     OR coalesce(v_effect->'target'->>'entity_type','')<>'creature'
     OR coalesce(v_effect->'save'->>'damage_on_success','') NOT IN ('none','half','full')
     OR coalesce(v_effect->'save'->>'damage_on_failure','') NOT IN ('none','half','full')
     OR (v_effect->'damage'->'per_slot_level' IS NOT NULL
         AND v_effect->'damage'->'per_slot_level'<>'null'::jsonb)
  THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_SAVE_RECIPE_UNSUPPORTED');
  END IF;

  v_area:=v_effect->'target'->>'role'='all_eligible_creatures'
    AND jsonb_typeof(v_effect->'target'->'area')='object';
  IF NOT v_area THEN
    IF v_effect->'target'->>'role'<>'selected_target'
       OR v_effect->'target'->'count'->>'unit'<>'creatures'
       OR coalesce(v_effect->'target'->'count'->>'minimum','') !~ '^[1-9][0-9]?$'
       OR coalesce(v_effect->'target'->'count'->>'maximum','') !~ '^[2-9][0-9]?$'
    THEN
      RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_OR_MULTITARGET_RECIPE_REQUIRED');
    END IF;
    v_minimum:=(v_effect->'target'->'count'->>'minimum')::integer;
    v_maximum:=(v_effect->'target'->'count'->>'maximum')::integer;
    IF cardinality(p_target_actor_ids)<v_minimum OR cardinality(p_target_actor_ids)>v_maximum THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_MULTITARGET_COUNT_INVALID');
    END IF;
  END IF;

  v_caster_sheet:=v_binding.approved_sheet;
  IF coalesce(v_caster_sheet->>'level','') !~ '^[1-9][0-9]?$'
     OR jsonb_typeof(v_caster_sheet->'abilityScores') IS DISTINCT FROM 'object' THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_SNAPSHOT_INVALID');
  END IF;
  v_caster_level:=(v_caster_sheet->>'level')::integer;
  IF v_caster_level NOT BETWEEN 1 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_LEVEL_INVALID');
  END IF;
  v_spellcasting:=coalesce(v_caster_sheet->'spellcasting','{}'::jsonb);
  IF jsonb_typeof(v_spellcasting)<>'object' THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_SPELLCASTING_INVALID');
  END IF;
  v_class:=coalesce(v_caster_sheet->>'class',v_caster_sheet->>'className','');
  v_subclass:=lower(coalesce(v_caster_sheet->>'subclass',''));
  v_created_slots:=coalesce(v_spellcasting->'createdSlots','{}'::jsonb);
  v_used_slots:=coalesce(v_spellcasting->'usedSlots','{}'::jsonb);
  IF p_slot_level>0 THEN
    IF jsonb_typeof(v_created_slots)<>'object' OR jsonb_typeof(v_used_slots)<>'object'
       OR coalesce(v_used_slots->>p_slot_level::text,'0') !~ '^[0-9]{1,3}$' THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_SLOT_COUNTERS_INVALID');
    END IF;
    v_resources:=jsonb_build_object('kind',CASE WHEN lower(v_class) IN ('warlock','sehhar')
       THEN 'pact_magic' ELSE 'spell_slot' END,
       'slot_level',p_slot_level,
       'slot_total',gm_combat.spell_slot_total_v1(v_class,v_subclass,v_caster_level,p_slot_level,v_created_slots),
       'slot_used',coalesce((v_used_slots->>p_slot_level::text)::integer,0));
    IF (v_resources->>'slot_total')::integer<1
       OR (v_resources->>'slot_used')::integer>=(v_resources->>'slot_total')::integer THEN
      RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_NO_SLOT_AVAILABLE');
    END IF;
  ELSE
    v_resources:=jsonb_build_object('kind','cantrip','slot_level',0,'slot_total',0,'slot_used',0);
  END IF;

  v_class:=regexp_replace(translate(lower(v_class),'çğıöşü','cgiosu'),'[^a-z0-9]','','g');
  v_caster_ability:=gm_combat.normalize_ability_2014(coalesce(nullif(v_spellcasting->>'castingAbility',''),
    CASE v_class WHEN 'bard' THEN 'cha' WHEN 'cleric' THEN 'wis' WHEN 'druid' THEN 'wis'
      WHEN 'paladin' THEN 'cha' WHEN 'ranger' THEN 'wis' WHEN 'sorcerer' THEN 'cha'
      WHEN 'warlock' THEN 'cha' WHEN 'sehhar' THEN 'cha' WHEN 'wizard' THEN 'int'
      WHEN 'fighter' THEN CASE WHEN regexp_replace(lower(coalesce(v_caster_sheet->>'subclass','')),'[^a-z0-9]','','g')='eldritchknight' THEN 'int' END
      WHEN 'rogue' THEN CASE WHEN regexp_replace(lower(coalesce(v_caster_sheet->>'subclass','')),'[^a-z0-9]','','g')='arcanetrickster' THEN 'int' END
    END));
  v_ability_long:=CASE v_caster_ability WHEN 'str' THEN 'strength' WHEN 'dex' THEN 'dexterity'
    WHEN 'con' THEN 'constitution' WHEN 'int' THEN 'intelligence' WHEN 'wis' THEN 'wisdom'
    WHEN 'cha' THEN 'charisma' END;
  IF v_caster_ability IS NULL OR coalesce(v_caster_sheet->'abilityScores'->>v_caster_ability,
      v_caster_sheet->'abilityScores'->>v_ability_long,'') !~ '^[0-9]{1,2}$' THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_CASTER_ABILITY_UNAVAILABLE');
  END IF;
  v_caster_score:=coalesce(v_caster_sheet->'abilityScores'->>v_caster_ability,
    v_caster_sheet->'abilityScores'->>v_ability_long)::integer;
  IF v_caster_score NOT BETWEEN 3 AND 30 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_ABILITY_INVALID');
  END IF;
  v_caster_modifier:=floor((v_caster_score-10)::numeric/2)::integer;
  v_proficiency:=2+floor((v_caster_level-1)::numeric/4)::integer;
  v_save_ability:=gm_combat.normalize_ability_2014(v_effect->'save'->>'ability');
  IF v_save_ability IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_SAVE_ABILITY_INVALID');
  END IF;
  v_save_dc:=8+v_caster_modifier+v_proficiency;

  v_damage_formula:=v_effect->'damage'->>'dice';
  IF jsonb_typeof(v_effect->'damage'->'per_character_level')='array'
     AND jsonb_array_length(v_effect->'damage'->'per_character_level')>0 THEN
    SELECT value INTO v_scale FROM jsonb_array_elements(v_effect->'damage'->'per_character_level')
     WHERE coalesce(value->>'at_level','') ~ '^[0-9]+$'
       AND (value->>'at_level')::integer<=v_caster_level
     ORDER BY (value->>'at_level')::integer DESC LIMIT 1;
    IF v_scale IS NULL THEN
      RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_DAMAGE_SCALING_UNAVAILABLE');
    END IF;
    v_damage_formula:=v_scale->>'dice';
  END IF;
  v_formula_match:=regexp_match(v_damage_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');
  IF v_formula_match IS NULL THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_DAMAGE_FORMULA_UNSUPPORTED');
  END IF;
  v_damage_count:=v_formula_match[1]::integer;
  v_damage_sides:=v_formula_match[2]::integer;

  v_permit_content:=format('GM_SPELL_AREA_SAVE:%s:%s:%s:%s:%s:%s:%s:%s',
    p_operation_id,p_room_id,p_caster_member_id,p_encounter_id,p_spell_id,p_effect_id,
    p_request_digest,array_to_string(p_target_actor_ids,','));
  INSERT INTO gm_s02.permits(
    id,room_id,member_id,action_id,turn_no,ability,skill,mode,expires_at,content_hash,sheet_revision
  ) VALUES (
    v_permit_id,p_room_id,p_caster_member_id,p_operation_id,v_room.turn_no,v_save_ability,NULL,'normal',
    v_now+interval '5 minutes',
    encode(sha256(convert_to(trim(v_permit_content),'UTF8')),'hex'),v_binding.revision
  );
  INSERT INTO gm_s02.receipts(
    id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at
  ) VALUES (
    v_receipt_id,v_permit_id,p_room_id,p_caster_member_id,p_operation_id,v_room.turn_no,
    jsonb_build_object('roll_kind','spell_area_saving_throw','request_digest',p_request_digest),
    v_now+interval '1 year',v_now
  );

  -- Exactly one server damage roll is shared by the entire spell effect.
  FOR v_damage_index IN 1..v_damage_count LOOP
    v_damage_die:=1+floor(random()*v_damage_sides)::integer;
    v_damage_total:=v_damage_total+v_damage_die;
    v_damage_dice:=v_damage_dice||jsonb_build_array(v_damage_die);
  END LOOP;
  INSERT INTO gm_s02.spell_roll_receipts(
    receipt_id,parent_receipt_id,room_id,member_id,encounter_id,encounter_revision,
    sheet_revision,turn_no,spell_id,effect_id,kind,scope,target_actor_id,target_state_revision,
    caster_member_id,caster_sheet_revision,caster_state_revision,
    dice_expression,critical,total,dice
  ) VALUES (
    v_damage_receipt_id,v_receipt_id,p_room_id,p_caster_member_id,p_encounter_id,v_encounter.revision,
    v_binding.revision,v_room.turn_no,p_spell_id,p_effect_id,'damage','effect',
    'effect:'||p_effect_id,v_caster.state_revision,p_caster_member_id,v_binding.revision,
    v_caster.state_revision,v_damage_formula,false,v_damage_total,v_damage_dice
  );
  v_roll_receipts:=jsonb_build_array(jsonb_build_object(
    'receipt_id',v_damage_receipt_id,'effect_id',p_effect_id,'spell_id',p_spell_id,
    'kind','damage','scope','effect','target_id',NULL,
    'target_state_revision',v_caster.state_revision,
    'dice_expression',v_damage_formula,'critical',false,
    'total',v_damage_total,'dice',v_damage_dice
  ));

  FOR v_target_id IN SELECT value FROM unnest(p_target_actor_ids) x(value) ORDER BY array_position(p_target_actor_ids,value)
  LOOP
    SELECT * INTO v_target FROM gm_combat.combatant_states
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_target_id FOR SHARE;
    IF NOT FOUND OR v_target.actor_type NOT IN ('player','npc') OR v_target.source_revision<1
       OR v_target.state_revision<1 OR jsonb_typeof(v_target.ability_scores) IS DISTINCT FROM 'object' THEN
      RAISE EXCEPTION 'S02_SPELL_AREA_TARGET_NOT_VERIFIED:%',v_target_id;
    END IF;

    IF v_target.actor_type='player' THEN
      IF v_target_id !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' THEN
        RAISE EXCEPTION 'S02_SPELL_AREA_PLAYER_ID_INVALID:%',v_target_id;
      END IF;
      SELECT * INTO v_target_player FROM public.dnd_players
       WHERE id=v_target_id::uuid AND room_id=p_room_id AND role='player' FOR SHARE;
      SELECT * INTO v_target_binding FROM gm_s02.bindings
       WHERE room_id=p_room_id AND member_id=v_target_id::uuid FOR SHARE;
      IF v_target_player.id IS NULL OR v_target_binding.member_id IS NULL
         OR v_target_binding.approved_sheet IS NULL
         OR v_target_binding.revision IS DISTINCT FROM v_target_binding.approved_revision
         OR gm_s02.character_roll_signature(v_target_player.character)
            IS DISTINCT FROM gm_s02.character_roll_signature(v_target_binding.approved_sheet)
         OR v_target.source_revision IS DISTINCT FROM v_target_binding.revision THEN
        RAISE EXCEPTION 'S02_SPELL_AREA_PLAYER_APPROVAL_CHANGED:%',v_target_id;
      END IF;
      v_target_sheet:=v_target_binding.approved_sheet;
      v_target_sheet_revision:=v_target_binding.revision;
    ELSE
      SELECT * INTO v_npc FROM gm_combat.npc_combat_profiles
       WHERE room_id=p_room_id AND actor_id=v_target_id
         AND revision=v_target.source_revision AND approved_at IS NOT NULL FOR SHARE;
      IF NOT FOUND OR v_target.sheet_snapshot IS DISTINCT FROM v_npc.profile THEN
        RAISE EXCEPTION 'S02_SPELL_AREA_NPC_PROFILE_NOT_APPROVED:%',v_target_id;
      END IF;
      v_target_sheet:=coalesce(v_npc.profile->'statBlock','{}'::jsonb);
      v_target_sheet_revision:=v_npc.revision;
    END IF;

    v_ability_long:=CASE v_save_ability WHEN 'str' THEN 'strength' WHEN 'dex' THEN 'dexterity'
      WHEN 'con' THEN 'constitution' WHEN 'int' THEN 'intelligence' WHEN 'wis' THEN 'wisdom'
      WHEN 'cha' THEN 'charisma' END;
    v_ability_text:=coalesce(v_target_sheet->'abilityScores'->>v_save_ability,
      v_target_sheet->'abilityScores'->>v_ability_long,
      v_target.ability_scores->>v_save_ability,
      v_target.ability_scores->>v_ability_long);
    IF coalesce(v_ability_text,'') !~ '^[0-9]{1,2}$' THEN
      RAISE EXCEPTION 'S02_SPELL_AREA_TARGET_ABILITY_UNAVAILABLE:%',v_target_id;
    END IF;
    v_ability_score:=v_ability_text::integer;
    IF v_ability_score NOT BETWEEN 3 AND 30 THEN
      RAISE EXCEPTION 'S02_SPELL_AREA_TARGET_ABILITY_INVALID:%',v_target_id;
    END IF;
    v_ability_modifier:=floor((v_ability_score-10)::numeric/2)::integer;
    v_target_proficient:=false;
    IF v_target.actor_type='player' THEN
      v_target_level:=CASE WHEN coalesce(v_target_sheet->>'level','') ~ '^[1-9][0-9]?$'
        THEN (v_target_sheet->>'level')::integer ELSE 1 END;
      v_target_proficient:=gm_combat.has_saving_throw_proficiency_2014(v_target_sheet,v_save_ability);
      v_target_save_bonus:=v_ability_modifier
        + CASE WHEN v_target_proficient THEN 2+floor((v_target_level-1)::numeric/4)::integer ELSE 0 END
        + gm_combat.saving_throw_bonus_2014(v_target_sheet,v_save_ability);
    ELSE
      -- NPC profiles store their explicit final save bonuses in statBlock.savingThrowBonuses.
      -- Missing entries mean an unproficient ability check: ability modifier only, never guessed proficiency.
      v_target_save_bonus_text:=coalesce(
        v_target_sheet->'savingThrowBonuses'->>v_save_ability,
        v_target_sheet->'savingThrowBonuses'->>v_ability_long);
      IF v_target_save_bonus_text IS NOT NULL THEN
        IF v_target_save_bonus_text !~ '^-?[0-9]{1,2}$'
           OR v_target_save_bonus_text::integer NOT BETWEEN -5 AND 20 THEN
          RAISE EXCEPTION 'S02_SPELL_AREA_NPC_SAVE_BONUS_INVALID:%',v_target_id;
        END IF;
        v_target_save_bonus:=v_target_save_bonus_text::integer;
        v_target_proficient:=true;
      ELSE
        RAISE EXCEPTION 'S02_SPELL_AREA_NPC_SAVE_BONUS_REQUIRED:%',v_target_id;
      END IF;
    END IF;

    v_advantage:=v_save_ability IN ('str','dex') AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))='petrified');
    v_disadvantage:=v_save_ability='dex' AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))='restrained');
    v_target_auto_failure:=v_save_ability IN ('str','dex') AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('paralyzed','stunned','unconscious'));
    IF v_advantage AND v_disadvantage THEN
      v_advantage:=false; v_disadvantage:=false;
    END IF;
    v_target_natural_a:=1+floor(random()*20)::integer;
    v_target_natural_b:=NULL;
    v_roll_mode:='normal';
    IF v_advantage OR v_disadvantage THEN
      v_target_natural_b:=1+floor(random()*20)::integer;
      v_target_natural:=CASE WHEN v_advantage
        THEN greatest(v_target_natural_a,v_target_natural_b)
        ELSE least(v_target_natural_a,v_target_natural_b) END;
      v_target_dice:=jsonb_build_array(v_target_natural_a,v_target_natural_b);
      v_roll_mode:=CASE WHEN v_advantage THEN 'advantage' ELSE 'disadvantage' END;
    ELSE
      v_target_natural:=v_target_natural_a;
      v_target_dice:=jsonb_build_array(v_target_natural_a);
    END IF;
    v_target_total:=v_target_natural+v_target_save_bonus;
    v_target_success:=NOT v_target_auto_failure AND v_target_total>=v_save_dc;
    v_target_receipt_id:=gen_random_uuid();
    INSERT INTO gm_s02.spell_roll_receipts(
      receipt_id,parent_receipt_id,room_id,member_id,encounter_id,encounter_revision,
      sheet_revision,turn_no,spell_id,effect_id,kind,scope,target_actor_id,target_state_revision,
      caster_member_id,caster_sheet_revision,caster_state_revision,
      ability,save_dc,natural_roll,total,dice,success
    ) VALUES (
      v_target_receipt_id,v_receipt_id,p_room_id,p_caster_member_id,p_encounter_id,v_encounter.revision,
      v_target_sheet_revision,v_room.turn_no,p_spell_id,p_effect_id,'saving_throw','target',v_target_id,
      v_target.state_revision,p_caster_member_id,v_binding.revision,v_caster.state_revision,
      v_save_ability,v_save_dc,v_target_natural,v_target_total,v_target_dice,v_target_success
    );

    v_target_results:=v_target_results||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_target_receipt_id,'target_id',v_target_id,
      'target_state_revision',v_target.state_revision,'sheet_revision',v_target_sheet_revision,
      'ability',v_save_ability,'save_dc',v_save_dc,'natural',v_target_natural,
      'total',v_target_total,'success',v_target_success,'auto_failure',v_target_auto_failure,
      'proficient',v_target_proficient,'save_bonus',v_target_save_bonus,'dice',v_target_dice,'mode',v_roll_mode
    ));
    v_target_states:=v_target_states||jsonb_build_array(jsonb_build_object(
      'actor_id',v_target_id,'actor_type',v_target.actor_type,
      'armor_class',v_target.armor_class,'state_revision',v_target.state_revision,
      'source_revision',v_target.source_revision,'display_name',v_target.display_name
    ));
    v_roll_receipts:=v_roll_receipts||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_target_receipt_id,'effect_id',p_effect_id,'spell_id',p_spell_id,
      'kind','saving_throw','scope','target','target_id',v_target_id,
      'target_state_revision',v_target.state_revision,'sheet_revision',v_target_sheet_revision,
      'ability',v_save_ability,'dc',v_save_dc,'natural',v_target_natural,
      'total',v_target_total,'success',v_target_success,'auto_failure',v_target_auto_failure,
      'dice',v_target_dice,'mode',v_roll_mode
    ));
  END LOOP;

  v_response:=jsonb_build_object(
    'status','ready','receipt_id',v_receipt_id,'request_digest',p_request_digest,
    'roll_kind','spell_area_saving_throw','spell_id',p_spell_id,'effect_id',p_effect_id,
    'caster_member_id',p_caster_member_id,'caster_sheet_revision',v_binding.revision,
    'caster_state_revision',v_caster.state_revision,
    'encounter_id',p_encounter_id,'encounter_revision',v_encounter.revision,
    'target_actor_ids',to_jsonb(p_target_actor_ids),
    'catalog_row',to_jsonb(v_spell),'approved_sheet',v_binding.approved_sheet,
    'encounter',jsonb_build_object('encounter_id',v_encounter.encounter_id,
      'revision',v_encounter.revision,'initiative_state',v_encounter.initiative_state),
    'turn',jsonb_build_object('turn_id',v_turn.turn_id,'revision',v_turn.revision,
      'action_used',v_turn.action_used,'bonus_action_used',v_turn.bonus_action_used,
      'reaction_used',v_turn.reaction_used),
    'caster_state',jsonb_build_object('actor_id',v_caster.actor_id,'actor_type',v_caster.actor_type,
      'armor_class',v_caster.armor_class,'source_revision',v_caster.source_revision,
      'state_revision',v_caster.state_revision),
    'target_states',v_target_states,
    'resources',v_resources,
    'save_ability',v_save_ability,'save_dc',v_save_dc,
    'target_results',v_target_results,
    'damage_context',jsonb_build_object(
      'receipt_id',v_damage_receipt_id,'effect_id',p_effect_id,'spell_id',p_spell_id,
      'kind','damage','scope','effect','target_id',NULL,
      'target_state_revision',v_caster.state_revision,
      'dice_expression',v_damage_formula,'critical',false,
      'total',v_damage_total,'dice',v_damage_dice
    ),
    'roll_receipts',v_roll_receipts,
    'engine_context',jsonb_build_object('caster_level',v_caster_level,
      'character_revision',v_binding.revision,'turn_revision',v_turn.revision)
  );
  UPDATE gm_s02.receipts SET result=v_response WHERE id=v_receipt_id;
  RETURN v_response;
END;
$fn$;
ALTER FUNCTION public.s02_roll_gm_spell_area_save_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_roll_gm_spell_area_save_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_spell_area_save_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text) TO service_role;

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
  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
  LOOP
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


CREATE OR REPLACE FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_gm_user_id uuid,p_caster_member_id uuid,p_command_id uuid,p_operation_id uuid,p_request_id uuid,
  p_idempotency_key text,p_request_digest text,p_spell_id text,p_slot_level integer,
  p_components_validated boolean,p_target_actor_ids text[],p_s02_area_receipt_id uuid,p_effects jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_parent gm_s02.receipts%ROWTYPE;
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
     OR coalesce(cardinality(p_target_actor_ids),0)<1 OR cardinality(p_target_actor_ids)>100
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
  IF NOT FOUND OR v_spell.spell_level IS DISTINCT FROM p_slot_level
     OR jsonb_typeof(v_spell.effect_recipes) IS DISTINCT FROM 'array'
     OR jsonb_array_length(v_spell.effect_recipes)<>1 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_AREA_SAVE_CATALOG_RECIPE_INVALID');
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
         AND v_effect->'damage'->'per_slot_level'<>'null'::jsonb) THEN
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
    v_names:=array_append(v_names,format('%s: %s (%s; DC %s)',
      v_name,CASE WHEN v_save.success THEN 'başarılı' ELSE 'başarısız' END,
      v_save.total,v_save.save_dc));
  END LOOP;

  PERFORM set_config('gm_combat.save_receipt_validated','batch',true);
  v_result:=public.gm_v5_cast_spell_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
    p_expected_character_revision,p_expected_turn_revision,p_gm_user_id,
    p_caster_member_id,p_command_id,p_operation_id,p_request_id,p_idempotency_key,
    p_request_digest,p_spell_id,p_slot_level,p_components_validated,'[]'::jsonb,p_effects
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN RETURN v_result; END IF;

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

  v_message:='Alan büyüsü kurtulma atışları · '||array_to_string(v_names,' | ')
    ||' · Ortak hasar: '||v_damage.dice_expression||' = '||v_damage.total
    ||' '||coalesce(v_effect->'damage'->>'type','hasar')||'.';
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
NOTIFY pgrst,'reload schema';
COMMIT;
 THEN
      v_area_radius_feet:=(v_effect->'target'->'area'->'area_size'->>'radius')::integer;
    ELSIF v_effect->'target'->'area'->>'kind'='special'
       AND coalesce(v_effect->'details'->>'range_is_5_feet_not_a_5_foot_radius_area','false')='true'
       AND v_effect->'target'->'range'->>'unit'='feet'
       AND v_effect->'target'->'range'->>'distance'='5' THEN
      v_area_radius_feet:=5;
      v_area_exclude_caster:=coalesce((v_effect->'details'->>'caster_excluded')::boolean,false);
    ELSE
      RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_SHAPE_OR_VISIBILITY_UNSUPPORTED');
    END IF;
    IF v_area_radius_feet NOT BETWEEN 5 AND 60 OR mod(v_area_radius_feet,5)<>0 THEN
      RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_RADIUS_GRID_UNSUPPORTED');
    END IF;
    v_area_radius_cells:=v_area_radius_feet/5;
    v_scene_targets:=gm_s02.scene_self_area_target_ids_2014(
      p_room_id,p_encounter_id,p_caster_member_id::text,v_area_radius_cells,v_area_exclude_caster
    );
    IF v_scene_targets->>'status' IS DISTINCT FROM 'ready'
       OR coalesce(v_scene_targets->>'scene_revision','') !~ '^[1-9][0-9]*

  v_caster_sheet:=v_binding.approved_sheet;
  IF coalesce(v_caster_sheet->>'level','') !~ '^[1-9][0-9]?$'
     OR jsonb_typeof(v_caster_sheet->'abilityScores') IS DISTINCT FROM 'object' THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_SNAPSHOT_INVALID');
  END IF;
  v_caster_level:=(v_caster_sheet->>'level')::integer;
  IF v_caster_level NOT BETWEEN 1 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_LEVEL_INVALID');
  END IF;
  v_spellcasting:=coalesce(v_caster_sheet->'spellcasting','{}'::jsonb);
  IF jsonb_typeof(v_spellcasting)<>'object' THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_SPELLCASTING_INVALID');
  END IF;
  v_class:=coalesce(v_caster_sheet->>'class',v_caster_sheet->>'className','');
  v_subclass:=lower(coalesce(v_caster_sheet->>'subclass',''));
  v_created_slots:=coalesce(v_spellcasting->'createdSlots','{}'::jsonb);
  v_used_slots:=coalesce(v_spellcasting->'usedSlots','{}'::jsonb);
  IF p_slot_level>0 THEN
    IF jsonb_typeof(v_created_slots)<>'object' OR jsonb_typeof(v_used_slots)<>'object'
       OR coalesce(v_used_slots->>p_slot_level::text,'0') !~ '^[0-9]{1,3}$' THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_SLOT_COUNTERS_INVALID');
    END IF;
    v_resources:=jsonb_build_object('kind',CASE WHEN lower(v_class) IN ('warlock','sehhar')
       THEN 'pact_magic' ELSE 'spell_slot' END,
       'slot_level',p_slot_level,
       'slot_total',gm_combat.spell_slot_total_v1(v_class,v_subclass,v_caster_level,p_slot_level,v_created_slots),
       'slot_used',coalesce((v_used_slots->>p_slot_level::text)::integer,0));
    IF (v_resources->>'slot_total')::integer<1
       OR (v_resources->>'slot_used')::integer>=(v_resources->>'slot_total')::integer THEN
      RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_NO_SLOT_AVAILABLE');
    END IF;
  ELSE
    v_resources:=jsonb_build_object('kind','cantrip','slot_level',0,'slot_total',0,'slot_used',0);
  END IF;

  v_class:=regexp_replace(translate(lower(v_class),'çğıöşü','cgiosu'),'[^a-z0-9]','','g');
  v_caster_ability:=gm_combat.normalize_ability_2014(coalesce(nullif(v_spellcasting->>'castingAbility',''),
    CASE v_class WHEN 'bard' THEN 'cha' WHEN 'cleric' THEN 'wis' WHEN 'druid' THEN 'wis'
      WHEN 'paladin' THEN 'cha' WHEN 'ranger' THEN 'wis' WHEN 'sorcerer' THEN 'cha'
      WHEN 'warlock' THEN 'cha' WHEN 'sehhar' THEN 'cha' WHEN 'wizard' THEN 'int'
      WHEN 'fighter' THEN CASE WHEN regexp_replace(lower(coalesce(v_caster_sheet->>'subclass','')),'[^a-z0-9]','','g')='eldritchknight' THEN 'int' END
      WHEN 'rogue' THEN CASE WHEN regexp_replace(lower(coalesce(v_caster_sheet->>'subclass','')),'[^a-z0-9]','','g')='arcanetrickster' THEN 'int' END
    END));
  v_ability_long:=CASE v_caster_ability WHEN 'str' THEN 'strength' WHEN 'dex' THEN 'dexterity'
    WHEN 'con' THEN 'constitution' WHEN 'int' THEN 'intelligence' WHEN 'wis' THEN 'wisdom'
    WHEN 'cha' THEN 'charisma' END;
  IF v_caster_ability IS NULL OR coalesce(v_caster_sheet->'abilityScores'->>v_caster_ability,
      v_caster_sheet->'abilityScores'->>v_ability_long,'') !~ '^[0-9]{1,2}$' THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_CASTER_ABILITY_UNAVAILABLE');
  END IF;
  v_caster_score:=coalesce(v_caster_sheet->'abilityScores'->>v_caster_ability,
    v_caster_sheet->'abilityScores'->>v_ability_long)::integer;
  IF v_caster_score NOT BETWEEN 3 AND 30 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_ABILITY_INVALID');
  END IF;
  v_caster_modifier:=floor((v_caster_score-10)::numeric/2)::integer;
  v_proficiency:=2+floor((v_caster_level-1)::numeric/4)::integer;
  v_save_ability:=gm_combat.normalize_ability_2014(v_effect->'save'->>'ability');
  IF v_save_ability IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_SAVE_ABILITY_INVALID');
  END IF;
  v_save_dc:=8+v_caster_modifier+v_proficiency;

  v_damage_formula:=v_effect->'damage'->>'dice';
  IF jsonb_typeof(v_effect->'damage'->'per_character_level')='array'
     AND jsonb_array_length(v_effect->'damage'->'per_character_level')>0 THEN
    SELECT value INTO v_scale FROM jsonb_array_elements(v_effect->'damage'->'per_character_level')
     WHERE coalesce(value->>'at_level','') ~ '^[0-9]+$'
       AND (value->>'at_level')::integer<=v_caster_level
     ORDER BY (value->>'at_level')::integer DESC LIMIT 1;
    IF v_scale IS NULL THEN
      RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_DAMAGE_SCALING_UNAVAILABLE');
    END IF;
    v_damage_formula:=v_scale->>'dice';
  END IF;
  v_formula_match:=regexp_match(v_damage_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');
  IF v_formula_match IS NULL THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_DAMAGE_FORMULA_UNSUPPORTED');
  END IF;
  v_damage_count:=v_formula_match[1]::integer;
  v_damage_sides:=v_formula_match[2]::integer;

  v_permit_content:=format('GM_SPELL_AREA_SAVE:%s:%s:%s:%s:%s:%s:%s:%s',
    p_operation_id,p_room_id,p_caster_member_id,p_encounter_id,p_spell_id,p_effect_id,
    p_request_digest,array_to_string(p_target_actor_ids,','));
  INSERT INTO gm_s02.permits(
    id,room_id,member_id,action_id,turn_no,ability,skill,mode,expires_at,content_hash,sheet_revision
  ) VALUES (
    v_permit_id,p_room_id,p_caster_member_id,p_operation_id,v_room.turn_no,v_save_ability,NULL,'normal',
    v_now+interval '5 minutes',
    encode(sha256(convert_to(trim(v_permit_content),'UTF8')),'hex'),v_binding.revision
  );
  INSERT INTO gm_s02.receipts(
    id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at
  ) VALUES (
    v_receipt_id,v_permit_id,p_room_id,p_caster_member_id,p_operation_id,v_room.turn_no,
    jsonb_build_object('roll_kind','spell_area_saving_throw','request_digest',p_request_digest),
    v_now+interval '1 year',v_now
  );

  -- Exactly one server damage roll is shared by the entire spell effect.
  FOR v_damage_index IN 1..v_damage_count LOOP
    v_damage_die:=1+floor(random()*v_damage_sides)::integer;
    v_damage_total:=v_damage_total+v_damage_die;
    v_damage_dice:=v_damage_dice||jsonb_build_array(v_damage_die);
  END LOOP;
  INSERT INTO gm_s02.spell_roll_receipts(
    receipt_id,parent_receipt_id,room_id,member_id,encounter_id,encounter_revision,
    sheet_revision,turn_no,spell_id,effect_id,kind,scope,target_actor_id,target_state_revision,
    caster_member_id,caster_sheet_revision,caster_state_revision,
    dice_expression,critical,total,dice
  ) VALUES (
    v_damage_receipt_id,v_receipt_id,p_room_id,p_caster_member_id,p_encounter_id,v_encounter.revision,
    v_binding.revision,v_room.turn_no,p_spell_id,p_effect_id,'damage','effect',
    'effect:'||p_effect_id,v_caster.state_revision,p_caster_member_id,v_binding.revision,
    v_caster.state_revision,v_damage_formula,false,v_damage_total,v_damage_dice
  );
  v_roll_receipts:=jsonb_build_array(jsonb_build_object(
    'receipt_id',v_damage_receipt_id,'effect_id',p_effect_id,'spell_id',p_spell_id,
    'kind','damage','scope','effect','target_id',NULL,
    'target_state_revision',v_caster.state_revision,
    'dice_expression',v_damage_formula,'critical',false,
    'total',v_damage_total,'dice',v_damage_dice
  ));

  FOR v_target_id IN SELECT value FROM unnest(p_target_actor_ids) x(value) ORDER BY array_position(p_target_actor_ids,value)
  LOOP
    SELECT * INTO v_target FROM gm_combat.combatant_states
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_target_id FOR SHARE;
    IF NOT FOUND OR v_target.actor_type NOT IN ('player','npc') OR v_target.source_revision<1
       OR v_target.state_revision<1 OR jsonb_typeof(v_target.ability_scores) IS DISTINCT FROM 'object' THEN
      RAISE EXCEPTION 'S02_SPELL_AREA_TARGET_NOT_VERIFIED:%',v_target_id;
    END IF;

    IF v_target.actor_type='player' THEN
      IF v_target_id !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' THEN
        RAISE EXCEPTION 'S02_SPELL_AREA_PLAYER_ID_INVALID:%',v_target_id;
      END IF;
      SELECT * INTO v_target_player FROM public.dnd_players
       WHERE id=v_target_id::uuid AND room_id=p_room_id AND role='player' FOR SHARE;
      SELECT * INTO v_target_binding FROM gm_s02.bindings
       WHERE room_id=p_room_id AND member_id=v_target_id::uuid FOR SHARE;
      IF v_target_player.id IS NULL OR v_target_binding.member_id IS NULL
         OR v_target_binding.approved_sheet IS NULL
         OR v_target_binding.revision IS DISTINCT FROM v_target_binding.approved_revision
         OR gm_s02.character_roll_signature(v_target_player.character)
            IS DISTINCT FROM gm_s02.character_roll_signature(v_target_binding.approved_sheet)
         OR v_target.source_revision IS DISTINCT FROM v_target_binding.revision THEN
        RAISE EXCEPTION 'S02_SPELL_AREA_PLAYER_APPROVAL_CHANGED:%',v_target_id;
      END IF;
      v_target_sheet:=v_target_binding.approved_sheet;
      v_target_sheet_revision:=v_target_binding.revision;
    ELSE
      SELECT * INTO v_npc FROM gm_combat.npc_combat_profiles
       WHERE room_id=p_room_id AND actor_id=v_target_id
         AND revision=v_target.source_revision AND approved_at IS NOT NULL FOR SHARE;
      IF NOT FOUND OR v_target.sheet_snapshot IS DISTINCT FROM v_npc.profile THEN
        RAISE EXCEPTION 'S02_SPELL_AREA_NPC_PROFILE_NOT_APPROVED:%',v_target_id;
      END IF;
      v_target_sheet:=coalesce(v_npc.profile->'statBlock','{}'::jsonb);
      v_target_sheet_revision:=v_npc.revision;
    END IF;

    v_ability_long:=CASE v_save_ability WHEN 'str' THEN 'strength' WHEN 'dex' THEN 'dexterity'
      WHEN 'con' THEN 'constitution' WHEN 'int' THEN 'intelligence' WHEN 'wis' THEN 'wisdom'
      WHEN 'cha' THEN 'charisma' END;
    v_ability_text:=coalesce(v_target_sheet->'abilityScores'->>v_save_ability,
      v_target_sheet->'abilityScores'->>v_ability_long,
      v_target.ability_scores->>v_save_ability,
      v_target.ability_scores->>v_ability_long);
    IF coalesce(v_ability_text,'') !~ '^[0-9]{1,2}$' THEN
      RAISE EXCEPTION 'S02_SPELL_AREA_TARGET_ABILITY_UNAVAILABLE:%',v_target_id;
    END IF;
    v_ability_score:=v_ability_text::integer;
    IF v_ability_score NOT BETWEEN 3 AND 30 THEN
      RAISE EXCEPTION 'S02_SPELL_AREA_TARGET_ABILITY_INVALID:%',v_target_id;
    END IF;
    v_ability_modifier:=floor((v_ability_score-10)::numeric/2)::integer;
    v_target_proficient:=false;
    IF v_target.actor_type='player' THEN
      v_target_level:=CASE WHEN coalesce(v_target_sheet->>'level','') ~ '^[1-9][0-9]?$'
        THEN (v_target_sheet->>'level')::integer ELSE 1 END;
      v_target_proficient:=gm_combat.has_saving_throw_proficiency_2014(v_target_sheet,v_save_ability);
      v_target_save_bonus:=v_ability_modifier
        + CASE WHEN v_target_proficient THEN 2+floor((v_target_level-1)::numeric/4)::integer ELSE 0 END
        + gm_combat.saving_throw_bonus_2014(v_target_sheet,v_save_ability);
    ELSE
      -- NPC profiles store their explicit final save bonuses in statBlock.savingThrowBonuses.
      -- Missing entries mean an unproficient ability check: ability modifier only, never guessed proficiency.
      v_target_save_bonus_text:=coalesce(
        v_target_sheet->'savingThrowBonuses'->>v_save_ability,
        v_target_sheet->'savingThrowBonuses'->>v_ability_long);
      IF v_target_save_bonus_text IS NOT NULL THEN
        IF v_target_save_bonus_text !~ '^-?[0-9]{1,2}$'
           OR v_target_save_bonus_text::integer NOT BETWEEN -5 AND 20 THEN
          RAISE EXCEPTION 'S02_SPELL_AREA_NPC_SAVE_BONUS_INVALID:%',v_target_id;
        END IF;
        v_target_save_bonus:=v_target_save_bonus_text::integer;
        v_target_proficient:=true;
      ELSE
        RAISE EXCEPTION 'S02_SPELL_AREA_NPC_SAVE_BONUS_REQUIRED:%',v_target_id;
      END IF;
    END IF;

    v_advantage:=v_save_ability IN ('str','dex') AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))='petrified');
    v_disadvantage:=v_save_ability='dex' AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))='restrained');
    v_target_auto_failure:=v_save_ability IN ('str','dex') AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('paralyzed','stunned','unconscious'));
    IF v_advantage AND v_disadvantage THEN
      v_advantage:=false; v_disadvantage:=false;
    END IF;
    v_target_natural_a:=1+floor(random()*20)::integer;
    v_target_natural_b:=NULL;
    v_roll_mode:='normal';
    IF v_advantage OR v_disadvantage THEN
      v_target_natural_b:=1+floor(random()*20)::integer;
      v_target_natural:=CASE WHEN v_advantage
        THEN greatest(v_target_natural_a,v_target_natural_b)
        ELSE least(v_target_natural_a,v_target_natural_b) END;
      v_target_dice:=jsonb_build_array(v_target_natural_a,v_target_natural_b);
      v_roll_mode:=CASE WHEN v_advantage THEN 'advantage' ELSE 'disadvantage' END;
    ELSE
      v_target_natural:=v_target_natural_a;
      v_target_dice:=jsonb_build_array(v_target_natural_a);
    END IF;
    v_target_total:=v_target_natural+v_target_save_bonus;
    v_target_success:=NOT v_target_auto_failure AND v_target_total>=v_save_dc;
    v_target_receipt_id:=gen_random_uuid();
    INSERT INTO gm_s02.spell_roll_receipts(
      receipt_id,parent_receipt_id,room_id,member_id,encounter_id,encounter_revision,
      sheet_revision,turn_no,spell_id,effect_id,kind,scope,target_actor_id,target_state_revision,
      caster_member_id,caster_sheet_revision,caster_state_revision,
      ability,save_dc,natural_roll,total,dice,success
    ) VALUES (
      v_target_receipt_id,v_receipt_id,p_room_id,p_caster_member_id,p_encounter_id,v_encounter.revision,
      v_target_sheet_revision,v_room.turn_no,p_spell_id,p_effect_id,'saving_throw','target',v_target_id,
      v_target.state_revision,p_caster_member_id,v_binding.revision,v_caster.state_revision,
      v_save_ability,v_save_dc,v_target_natural,v_target_total,v_target_dice,v_target_success
    );

    v_target_results:=v_target_results||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_target_receipt_id,'target_id',v_target_id,
      'target_state_revision',v_target.state_revision,'sheet_revision',v_target_sheet_revision,
      'ability',v_save_ability,'save_dc',v_save_dc,'natural',v_target_natural,
      'total',v_target_total,'success',v_target_success,'auto_failure',v_target_auto_failure,
      'proficient',v_target_proficient,'save_bonus',v_target_save_bonus,'dice',v_target_dice,'mode',v_roll_mode
    ));
    v_target_states:=v_target_states||jsonb_build_array(jsonb_build_object(
      'actor_id',v_target_id,'actor_type',v_target.actor_type,
      'armor_class',v_target.armor_class,'state_revision',v_target.state_revision,
      'source_revision',v_target.source_revision,'display_name',v_target.display_name
    ));
    v_roll_receipts:=v_roll_receipts||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_target_receipt_id,'effect_id',p_effect_id,'spell_id',p_spell_id,
      'kind','saving_throw','scope','target','target_id',v_target_id,
      'target_state_revision',v_target.state_revision,'sheet_revision',v_target_sheet_revision,
      'ability',v_save_ability,'dc',v_save_dc,'natural',v_target_natural,
      'total',v_target_total,'success',v_target_success,'auto_failure',v_target_auto_failure,
      'dice',v_target_dice,'mode',v_roll_mode
    ));
  END LOOP;

  v_response:=jsonb_build_object(
    'status','ready','receipt_id',v_receipt_id,'request_digest',p_request_digest,
    'roll_kind','spell_area_saving_throw','spell_id',p_spell_id,'effect_id',p_effect_id,
    'caster_member_id',p_caster_member_id,'caster_sheet_revision',v_binding.revision,
    'caster_state_revision',v_caster.state_revision,
    'encounter_id',p_encounter_id,'encounter_revision',v_encounter.revision,
    'target_actor_ids',to_jsonb(p_target_actor_ids),
    'catalog_row',to_jsonb(v_spell),'approved_sheet',v_binding.approved_sheet,
    'encounter',jsonb_build_object('encounter_id',v_encounter.encounter_id,
      'revision',v_encounter.revision,'initiative_state',v_encounter.initiative_state),
    'turn',jsonb_build_object('turn_id',v_turn.turn_id,'revision',v_turn.revision,
      'action_used',v_turn.action_used,'bonus_action_used',v_turn.bonus_action_used,
      'reaction_used',v_turn.reaction_used),
    'caster_state',jsonb_build_object('actor_id',v_caster.actor_id,'actor_type',v_caster.actor_type,
      'armor_class',v_caster.armor_class,'source_revision',v_caster.source_revision,
      'state_revision',v_caster.state_revision),
    'target_states',v_target_states,
    'resources',v_resources,
    'save_ability',v_save_ability,'save_dc',v_save_dc,
    'target_results',v_target_results,
    'damage_context',jsonb_build_object(
      'receipt_id',v_damage_receipt_id,'effect_id',p_effect_id,'spell_id',p_spell_id,
      'kind','damage','scope','effect','target_id',NULL,
      'target_state_revision',v_caster.state_revision,
      'dice_expression',v_damage_formula,'critical',false,
      'total',v_damage_total,'dice',v_damage_dice
    ),
    'roll_receipts',v_roll_receipts,
    'engine_context',jsonb_build_object('caster_level',v_caster_level,
      'character_revision',v_binding.revision,'turn_revision',v_turn.revision)
  );
  UPDATE gm_s02.receipts SET result=v_response WHERE id=v_receipt_id;
  RETURN v_response;
END;
$fn$;
ALTER FUNCTION public.s02_roll_gm_spell_area_save_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_roll_gm_spell_area_save_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_spell_area_save_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text) TO service_role;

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
  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
  LOOP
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


CREATE OR REPLACE FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_gm_user_id uuid,p_caster_member_id uuid,p_command_id uuid,p_operation_id uuid,p_request_id uuid,
  p_idempotency_key text,p_request_digest text,p_spell_id text,p_slot_level integer,
  p_components_validated boolean,p_target_actor_ids text[],p_s02_area_receipt_id uuid,p_effects jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_parent gm_s02.receipts%ROWTYPE;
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
     OR coalesce(cardinality(p_target_actor_ids),0)<1 OR cardinality(p_target_actor_ids)>100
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
  IF NOT FOUND OR v_spell.spell_level IS DISTINCT FROM p_slot_level
     OR jsonb_typeof(v_spell.effect_recipes) IS DISTINCT FROM 'array'
     OR jsonb_array_length(v_spell.effect_recipes)<>1 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_AREA_SAVE_CATALOG_RECIPE_INVALID');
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
         AND v_effect->'damage'->'per_slot_level'<>'null'::jsonb) THEN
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
    v_names:=array_append(v_names,format('%s: %s (%s; DC %s)',
      v_name,CASE WHEN v_save.success THEN 'başarılı' ELSE 'başarısız' END,
      v_save.total,v_save.save_dc));
  END LOOP;

  PERFORM set_config('gm_combat.save_receipt_validated','batch',true);
  v_result:=public.gm_v5_cast_spell_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
    p_expected_character_revision,p_expected_turn_revision,p_gm_user_id,
    p_caster_member_id,p_command_id,p_operation_id,p_request_id,p_idempotency_key,
    p_request_digest,p_spell_id,p_slot_level,p_components_validated,'[]'::jsonb,p_effects
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN RETURN v_result; END IF;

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

  v_message:='Alan büyüsü kurtulma atışları · '||array_to_string(v_names,' | ')
    ||' · Ortak hasar: '||v_damage.dice_expression||' = '||v_damage.total
    ||' '||coalesce(v_effect->'damage'->>'type','hasar')||'.';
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
NOTIFY pgrst,'reload schema';
COMMIT;

     OR (v_distance->>'scene_revision')::bigint IS DISTINCT FROM v_scene.revision
     OR coalesce(v_distance->>'distance_cells','') !~ '^[0-9]+
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_caster_member_id uuid,p_spell_id text,p_slot_level integer,p_effect_id text,
  p_target_actor_ids text[],p_operation_id uuid,p_request_digest text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_spell gm_combat.spell_catalog_v1%ROWTYPE;
  v_effect jsonb;
  v_parent gm_s02.receipts%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_caster_player public.dnd_players%ROWTYPE;
  v_caster gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_target_player public.dnd_players%ROWTYPE;
  v_npc gm_combat.npc_combat_profiles%ROWTYPE;
  v_target_binding gm_s02.bindings%ROWTYPE;
  v_caster_sheet jsonb;
  v_target_sheet jsonb;
  v_spellcasting jsonb;
  v_created_slots jsonb;
  v_used_slots jsonb;
  v_resources jsonb;
  v_class text;
  v_subclass text;
  v_caster_level integer;
  v_caster_ability text;
  v_caster_score integer;
  v_caster_modifier integer;
  v_proficiency integer;
  v_save_ability text;
  v_save_dc integer;
  v_damage_formula text;
  v_scale jsonb;
  v_formula_match text[];
  v_damage_count integer;
  v_damage_sides integer;
  v_damage_die integer;
  v_damage_index integer;
  v_damage_total integer:=0;
  v_damage_dice jsonb:='[]'::jsonb;
  v_damage_receipt_id uuid:=gen_random_uuid();
  v_receipt_id uuid:=gen_random_uuid();
  v_permit_id uuid:=gen_random_uuid();
  v_target_receipt_id uuid;
  v_target_id text;
  v_target_sheet_revision bigint;
  v_target_level integer;
  v_ability_long text;
  v_ability_text text;
  v_ability_score integer;
  v_ability_modifier integer;
  v_target_proficient boolean;
  v_target_save_bonus integer;
  v_target_save_bonus_text text;
  v_target_natural_a integer;
  v_target_natural_b integer;
  v_target_natural integer;
  v_target_total integer;
  v_target_success boolean;
  v_target_auto_failure boolean;
  v_advantage boolean;
  v_disadvantage boolean;
  v_roll_mode text;
  v_target_dice jsonb;
  v_target_results jsonb:='[]'::jsonb;
  v_target_states jsonb:='[]'::jsonb;
  v_roll_receipts jsonb:='[]'::jsonb;
  v_response jsonb;
  v_existing jsonb;
  v_permit_content text;
  v_now timestamptz:=clock_timestamp();
  v_target_count integer;
  v_minimum integer;
  v_maximum integer;
  v_area boolean;
  v_save_display text;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'S02_SPELL_AREA_SAVE_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL
     OR p_encounter_id IS NULL OR p_caster_member_id IS NULL
     OR p_operation_id IS NULL OR coalesce(p_request_digest,'') !~ '^sha256:[0-9a-f]{64}$'
     OR coalesce(p_spell_id,'') !~ '^[a-z0-9]+(?:_[a-z0-9]+)*$'
     OR coalesce(p_effect_id,'') !~ '^[a-z0-9_]{1,120}$'
     OR p_slot_level NOT BETWEEN 0 AND 9
     OR p_expected_revision IS NULL OR p_expected_revision<1
     OR p_expected_character_revision IS NULL OR p_expected_character_revision<1
     OR p_expected_turn_revision IS NULL OR p_expected_turn_revision<1
     OR coalesce(cardinality(p_target_actor_ids),0)<1
     OR cardinality(p_target_actor_ids)>100
     OR EXISTS(SELECT 1 FROM unnest(p_target_actor_ids) x(value)
       WHERE coalesce(length(value),0) NOT BETWEEN 1 AND 100)
     OR cardinality(p_target_actor_ids)<>(
       SELECT count(DISTINCT value) FROM unnest(p_target_actor_ids) x(value))
  THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_SAVE_INPUT_INVALID');
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_s02:spell-area-save:'||p_operation_id::text,0));
  SELECT * INTO v_room FROM public.dnd_rooms WHERE id=p_room_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_SAVE_ROOM_INVALID');
  END IF;

  -- The operation UUID is also the S-02 action UUID. This unique root receipt
  -- makes preflight retries reuse the same server dice instead of rerolling.
  SELECT * INTO v_parent FROM gm_s02.receipts
   WHERE room_id=p_room_id AND member_id=p_caster_member_id AND action_id=p_operation_id
   FOR UPDATE;
  IF FOUND THEN
    IF v_parent.result->>'request_digest' IS DISTINCT FROM p_request_digest
       OR v_parent.result->>'spell_id' IS DISTINCT FROM p_spell_id
       OR v_parent.result->>'effect_id' IS DISTINCT FROM p_effect_id
       OR v_parent.result->'target_actor_ids' IS DISTINCT FROM to_jsonb(p_target_actor_ids) THEN
      RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_SAVE_OPERATION_REUSE');
    END IF;
    RETURN v_parent.result;
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=p_room_id AND world_id=p_world_id AND campaign_id=p_campaign_id
     AND encounter_id=p_encounter_id AND status='active' FOR SHARE;
  IF NOT FOUND OR v_encounter.revision IS DISTINCT FROM p_expected_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_SAVE_ENCOUNTER_CHANGED');
  END IF;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id FOR SHARE;
  IF NOT FOUND OR v_turn.revision IS DISTINCT FROM p_expected_turn_revision
     OR v_turn.actor_id IS DISTINCT FROM p_caster_member_id::text
     OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM p_caster_member_id::text THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_SAVE_TURN_CHANGED');
  END IF;

  SELECT * INTO v_caster_player FROM public.dnd_players
   WHERE id=p_caster_member_id AND room_id=p_room_id AND role='player' FOR SHARE;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_caster_member_id FOR SHARE;
  SELECT * INTO v_caster FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_caster_member_id::text FOR SHARE;
  IF v_caster_player.id IS NULL OR v_binding.member_id IS NULL
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_binding.revision IS DISTINCT FROM p_expected_character_revision
     OR gm_s02.character_roll_signature(v_caster_player.character)
        IS DISTINCT FROM gm_s02.character_roll_signature(v_binding.approved_sheet)
     OR v_caster.actor_id IS NULL OR v_caster.actor_type<>'player'
     OR v_caster.source_revision IS DISTINCT FROM v_binding.revision
     OR v_caster.state_revision<1 THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_SAVE_CASTER_NOT_APPROVED');
  END IF;

  SELECT * INTO v_spell FROM gm_combat.spell_catalog_v1
   WHERE spell_id=p_spell_id AND status='verified' AND ruleset='dnd5e-2014' FOR SHARE;
  IF NOT FOUND OR v_spell.spell_level IS DISTINCT FROM p_slot_level
     OR jsonb_typeof(v_spell.effect_recipes) IS DISTINCT FROM 'array'
     OR jsonb_array_length(v_spell.effect_recipes)<>1 THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_SAVE_BASE_RECIPE_REQUIRED');
  END IF;
  SELECT value INTO v_effect FROM jsonb_array_elements(v_spell.effect_recipes)
   WHERE value->>'effect_id'=p_effect_id AND value->>'kind'='damage'
     AND value->'save' IS NOT NULL AND value->'save'<>'null'::jsonb;
  IF v_effect IS NULL OR v_effect->'trigger'->>'event_type'<>'spell_cast'
     OR coalesce(v_effect->'target'->>'entity_type','')<>'creature'
     OR coalesce(v_effect->'save'->>'damage_on_success','') NOT IN ('none','half','full')
     OR coalesce(v_effect->'save'->>'damage_on_failure','') NOT IN ('none','half','full')
     OR (v_effect->'damage'->'per_slot_level' IS NOT NULL
         AND v_effect->'damage'->'per_slot_level'<>'null'::jsonb)
  THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_SAVE_RECIPE_UNSUPPORTED');
  END IF;

  v_area:=v_effect->'target'->>'role'='all_eligible_creatures'
    AND jsonb_typeof(v_effect->'target'->'area')='object';
  IF NOT v_area THEN
    IF v_effect->'target'->>'role'<>'selected_target'
       OR v_effect->'target'->'count'->>'unit'<>'creatures'
       OR coalesce(v_effect->'target'->'count'->>'minimum','') !~ '^[1-9][0-9]?$'
       OR coalesce(v_effect->'target'->'count'->>'maximum','') !~ '^[2-9][0-9]?$'
    THEN
      RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_OR_MULTITARGET_RECIPE_REQUIRED');
    END IF;
    v_minimum:=(v_effect->'target'->'count'->>'minimum')::integer;
    v_maximum:=(v_effect->'target'->'count'->>'maximum')::integer;
    IF cardinality(p_target_actor_ids)<v_minimum OR cardinality(p_target_actor_ids)>v_maximum THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_MULTITARGET_COUNT_INVALID');
    END IF;
  END IF;

  v_caster_sheet:=v_binding.approved_sheet;
  IF coalesce(v_caster_sheet->>'level','') !~ '^[1-9][0-9]?$'
     OR jsonb_typeof(v_caster_sheet->'abilityScores') IS DISTINCT FROM 'object' THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_SNAPSHOT_INVALID');
  END IF;
  v_caster_level:=(v_caster_sheet->>'level')::integer;
  IF v_caster_level NOT BETWEEN 1 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_LEVEL_INVALID');
  END IF;
  v_spellcasting:=coalesce(v_caster_sheet->'spellcasting','{}'::jsonb);
  IF jsonb_typeof(v_spellcasting)<>'object' THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_SPELLCASTING_INVALID');
  END IF;
  v_class:=coalesce(v_caster_sheet->>'class',v_caster_sheet->>'className','');
  v_subclass:=lower(coalesce(v_caster_sheet->>'subclass',''));
  v_created_slots:=coalesce(v_spellcasting->'createdSlots','{}'::jsonb);
  v_used_slots:=coalesce(v_spellcasting->'usedSlots','{}'::jsonb);
  IF p_slot_level>0 THEN
    IF jsonb_typeof(v_created_slots)<>'object' OR jsonb_typeof(v_used_slots)<>'object'
       OR coalesce(v_used_slots->>p_slot_level::text,'0') !~ '^[0-9]{1,3}$' THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_SLOT_COUNTERS_INVALID');
    END IF;
    v_resources:=jsonb_build_object('kind',CASE WHEN lower(v_class) IN ('warlock','sehhar')
       THEN 'pact_magic' ELSE 'spell_slot' END,
       'slot_level',p_slot_level,
       'slot_total',gm_combat.spell_slot_total_v1(v_class,v_subclass,v_caster_level,p_slot_level,v_created_slots),
       'slot_used',coalesce((v_used_slots->>p_slot_level::text)::integer,0));
    IF (v_resources->>'slot_total')::integer<1
       OR (v_resources->>'slot_used')::integer>=(v_resources->>'slot_total')::integer THEN
      RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_NO_SLOT_AVAILABLE');
    END IF;
  ELSE
    v_resources:=jsonb_build_object('kind','cantrip','slot_level',0,'slot_total',0,'slot_used',0);
  END IF;

  v_class:=regexp_replace(translate(lower(v_class),'çğıöşü','cgiosu'),'[^a-z0-9]','','g');
  v_caster_ability:=gm_combat.normalize_ability_2014(coalesce(nullif(v_spellcasting->>'castingAbility',''),
    CASE v_class WHEN 'bard' THEN 'cha' WHEN 'cleric' THEN 'wis' WHEN 'druid' THEN 'wis'
      WHEN 'paladin' THEN 'cha' WHEN 'ranger' THEN 'wis' WHEN 'sorcerer' THEN 'cha'
      WHEN 'warlock' THEN 'cha' WHEN 'sehhar' THEN 'cha' WHEN 'wizard' THEN 'int'
      WHEN 'fighter' THEN CASE WHEN regexp_replace(lower(coalesce(v_caster_sheet->>'subclass','')),'[^a-z0-9]','','g')='eldritchknight' THEN 'int' END
      WHEN 'rogue' THEN CASE WHEN regexp_replace(lower(coalesce(v_caster_sheet->>'subclass','')),'[^a-z0-9]','','g')='arcanetrickster' THEN 'int' END
    END));
  v_ability_long:=CASE v_caster_ability WHEN 'str' THEN 'strength' WHEN 'dex' THEN 'dexterity'
    WHEN 'con' THEN 'constitution' WHEN 'int' THEN 'intelligence' WHEN 'wis' THEN 'wisdom'
    WHEN 'cha' THEN 'charisma' END;
  IF v_caster_ability IS NULL OR coalesce(v_caster_sheet->'abilityScores'->>v_caster_ability,
      v_caster_sheet->'abilityScores'->>v_ability_long,'') !~ '^[0-9]{1,2}$' THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_CASTER_ABILITY_UNAVAILABLE');
  END IF;
  v_caster_score:=coalesce(v_caster_sheet->'abilityScores'->>v_caster_ability,
    v_caster_sheet->'abilityScores'->>v_ability_long)::integer;
  IF v_caster_score NOT BETWEEN 3 AND 30 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_ABILITY_INVALID');
  END IF;
  v_caster_modifier:=floor((v_caster_score-10)::numeric/2)::integer;
  v_proficiency:=2+floor((v_caster_level-1)::numeric/4)::integer;
  v_save_ability:=gm_combat.normalize_ability_2014(v_effect->'save'->>'ability');
  IF v_save_ability IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_SAVE_ABILITY_INVALID');
  END IF;
  v_save_dc:=8+v_caster_modifier+v_proficiency;

  v_damage_formula:=v_effect->'damage'->>'dice';
  IF jsonb_typeof(v_effect->'damage'->'per_character_level')='array'
     AND jsonb_array_length(v_effect->'damage'->'per_character_level')>0 THEN
    SELECT value INTO v_scale FROM jsonb_array_elements(v_effect->'damage'->'per_character_level')
     WHERE coalesce(value->>'at_level','') ~ '^[0-9]+$'
       AND (value->>'at_level')::integer<=v_caster_level
     ORDER BY (value->>'at_level')::integer DESC LIMIT 1;
    IF v_scale IS NULL THEN
      RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_DAMAGE_SCALING_UNAVAILABLE');
    END IF;
    v_damage_formula:=v_scale->>'dice';
  END IF;
  v_formula_match:=regexp_match(v_damage_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');
  IF v_formula_match IS NULL THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_DAMAGE_FORMULA_UNSUPPORTED');
  END IF;
  v_damage_count:=v_formula_match[1]::integer;
  v_damage_sides:=v_formula_match[2]::integer;

  v_permit_content:=format('GM_SPELL_AREA_SAVE:%s:%s:%s:%s:%s:%s:%s:%s',
    p_operation_id,p_room_id,p_caster_member_id,p_encounter_id,p_spell_id,p_effect_id,
    p_request_digest,array_to_string(p_target_actor_ids,','));
  INSERT INTO gm_s02.permits(
    id,room_id,member_id,action_id,turn_no,ability,skill,mode,expires_at,content_hash,sheet_revision
  ) VALUES (
    v_permit_id,p_room_id,p_caster_member_id,p_operation_id,v_room.turn_no,v_save_ability,NULL,'normal',
    v_now+interval '5 minutes',
    encode(sha256(convert_to(trim(v_permit_content),'UTF8')),'hex'),v_binding.revision
  );
  INSERT INTO gm_s02.receipts(
    id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at
  ) VALUES (
    v_receipt_id,v_permit_id,p_room_id,p_caster_member_id,p_operation_id,v_room.turn_no,
    jsonb_build_object('roll_kind','spell_area_saving_throw','request_digest',p_request_digest),
    v_now+interval '1 year',v_now
  );

  -- Exactly one server damage roll is shared by the entire spell effect.
  FOR v_damage_index IN 1..v_damage_count LOOP
    v_damage_die:=1+floor(random()*v_damage_sides)::integer;
    v_damage_total:=v_damage_total+v_damage_die;
    v_damage_dice:=v_damage_dice||jsonb_build_array(v_damage_die);
  END LOOP;
  INSERT INTO gm_s02.spell_roll_receipts(
    receipt_id,parent_receipt_id,room_id,member_id,encounter_id,encounter_revision,
    sheet_revision,turn_no,spell_id,effect_id,kind,scope,target_actor_id,target_state_revision,
    caster_member_id,caster_sheet_revision,caster_state_revision,
    dice_expression,critical,total,dice
  ) VALUES (
    v_damage_receipt_id,v_receipt_id,p_room_id,p_caster_member_id,p_encounter_id,v_encounter.revision,
    v_binding.revision,v_room.turn_no,p_spell_id,p_effect_id,'damage','effect',
    'effect:'||p_effect_id,v_caster.state_revision,p_caster_member_id,v_binding.revision,
    v_caster.state_revision,v_damage_formula,false,v_damage_total,v_damage_dice
  );
  v_roll_receipts:=jsonb_build_array(jsonb_build_object(
    'receipt_id',v_damage_receipt_id,'effect_id',p_effect_id,'spell_id',p_spell_id,
    'kind','damage','scope','effect','target_id',NULL,
    'target_state_revision',v_caster.state_revision,
    'dice_expression',v_damage_formula,'critical',false,
    'total',v_damage_total,'dice',v_damage_dice
  ));

  FOR v_target_id IN SELECT value FROM unnest(p_target_actor_ids) x(value) ORDER BY array_position(p_target_actor_ids,value)
  LOOP
    SELECT * INTO v_target FROM gm_combat.combatant_states
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_target_id FOR SHARE;
    IF NOT FOUND OR v_target.actor_type NOT IN ('player','npc') OR v_target.source_revision<1
       OR v_target.state_revision<1 OR jsonb_typeof(v_target.ability_scores) IS DISTINCT FROM 'object' THEN
      RAISE EXCEPTION 'S02_SPELL_AREA_TARGET_NOT_VERIFIED:%',v_target_id;
    END IF;

    IF v_target.actor_type='player' THEN
      IF v_target_id !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' THEN
        RAISE EXCEPTION 'S02_SPELL_AREA_PLAYER_ID_INVALID:%',v_target_id;
      END IF;
      SELECT * INTO v_target_player FROM public.dnd_players
       WHERE id=v_target_id::uuid AND room_id=p_room_id AND role='player' FOR SHARE;
      SELECT * INTO v_target_binding FROM gm_s02.bindings
       WHERE room_id=p_room_id AND member_id=v_target_id::uuid FOR SHARE;
      IF v_target_player.id IS NULL OR v_target_binding.member_id IS NULL
         OR v_target_binding.approved_sheet IS NULL
         OR v_target_binding.revision IS DISTINCT FROM v_target_binding.approved_revision
         OR gm_s02.character_roll_signature(v_target_player.character)
            IS DISTINCT FROM gm_s02.character_roll_signature(v_target_binding.approved_sheet)
         OR v_target.source_revision IS DISTINCT FROM v_target_binding.revision THEN
        RAISE EXCEPTION 'S02_SPELL_AREA_PLAYER_APPROVAL_CHANGED:%',v_target_id;
      END IF;
      v_target_sheet:=v_target_binding.approved_sheet;
      v_target_sheet_revision:=v_target_binding.revision;
    ELSE
      SELECT * INTO v_npc FROM gm_combat.npc_combat_profiles
       WHERE room_id=p_room_id AND actor_id=v_target_id
         AND revision=v_target.source_revision AND approved_at IS NOT NULL FOR SHARE;
      IF NOT FOUND OR v_target.sheet_snapshot IS DISTINCT FROM v_npc.profile THEN
        RAISE EXCEPTION 'S02_SPELL_AREA_NPC_PROFILE_NOT_APPROVED:%',v_target_id;
      END IF;
      v_target_sheet:=coalesce(v_npc.profile->'statBlock','{}'::jsonb);
      v_target_sheet_revision:=v_npc.revision;
    END IF;

    v_ability_long:=CASE v_save_ability WHEN 'str' THEN 'strength' WHEN 'dex' THEN 'dexterity'
      WHEN 'con' THEN 'constitution' WHEN 'int' THEN 'intelligence' WHEN 'wis' THEN 'wisdom'
      WHEN 'cha' THEN 'charisma' END;
    v_ability_text:=coalesce(v_target_sheet->'abilityScores'->>v_save_ability,
      v_target_sheet->'abilityScores'->>v_ability_long,
      v_target.ability_scores->>v_save_ability,
      v_target.ability_scores->>v_ability_long);
    IF coalesce(v_ability_text,'') !~ '^[0-9]{1,2}$' THEN
      RAISE EXCEPTION 'S02_SPELL_AREA_TARGET_ABILITY_UNAVAILABLE:%',v_target_id;
    END IF;
    v_ability_score:=v_ability_text::integer;
    IF v_ability_score NOT BETWEEN 3 AND 30 THEN
      RAISE EXCEPTION 'S02_SPELL_AREA_TARGET_ABILITY_INVALID:%',v_target_id;
    END IF;
    v_ability_modifier:=floor((v_ability_score-10)::numeric/2)::integer;
    v_target_proficient:=false;
    IF v_target.actor_type='player' THEN
      v_target_level:=CASE WHEN coalesce(v_target_sheet->>'level','') ~ '^[1-9][0-9]?$'
        THEN (v_target_sheet->>'level')::integer ELSE 1 END;
      v_target_proficient:=gm_combat.has_saving_throw_proficiency_2014(v_target_sheet,v_save_ability);
      v_target_save_bonus:=v_ability_modifier
        + CASE WHEN v_target_proficient THEN 2+floor((v_target_level-1)::numeric/4)::integer ELSE 0 END
        + gm_combat.saving_throw_bonus_2014(v_target_sheet,v_save_ability);
    ELSE
      -- NPC profiles store their explicit final save bonuses in statBlock.savingThrowBonuses.
      -- Missing entries mean an unproficient ability check: ability modifier only, never guessed proficiency.
      v_target_save_bonus_text:=coalesce(
        v_target_sheet->'savingThrowBonuses'->>v_save_ability,
        v_target_sheet->'savingThrowBonuses'->>v_ability_long);
      IF v_target_save_bonus_text IS NOT NULL THEN
        IF v_target_save_bonus_text !~ '^-?[0-9]{1,2}$'
           OR v_target_save_bonus_text::integer NOT BETWEEN -5 AND 20 THEN
          RAISE EXCEPTION 'S02_SPELL_AREA_NPC_SAVE_BONUS_INVALID:%',v_target_id;
        END IF;
        v_target_save_bonus:=v_target_save_bonus_text::integer;
        v_target_proficient:=true;
      ELSE
        RAISE EXCEPTION 'S02_SPELL_AREA_NPC_SAVE_BONUS_REQUIRED:%',v_target_id;
      END IF;
    END IF;

    v_advantage:=v_save_ability IN ('str','dex') AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))='petrified');
    v_disadvantage:=v_save_ability='dex' AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))='restrained');
    v_target_auto_failure:=v_save_ability IN ('str','dex') AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('paralyzed','stunned','unconscious'));
    IF v_advantage AND v_disadvantage THEN
      v_advantage:=false; v_disadvantage:=false;
    END IF;
    v_target_natural_a:=1+floor(random()*20)::integer;
    v_target_natural_b:=NULL;
    v_roll_mode:='normal';
    IF v_advantage OR v_disadvantage THEN
      v_target_natural_b:=1+floor(random()*20)::integer;
      v_target_natural:=CASE WHEN v_advantage
        THEN greatest(v_target_natural_a,v_target_natural_b)
        ELSE least(v_target_natural_a,v_target_natural_b) END;
      v_target_dice:=jsonb_build_array(v_target_natural_a,v_target_natural_b);
      v_roll_mode:=CASE WHEN v_advantage THEN 'advantage' ELSE 'disadvantage' END;
    ELSE
      v_target_natural:=v_target_natural_a;
      v_target_dice:=jsonb_build_array(v_target_natural_a);
    END IF;
    v_target_total:=v_target_natural+v_target_save_bonus;
    v_target_success:=NOT v_target_auto_failure AND v_target_total>=v_save_dc;
    v_target_receipt_id:=gen_random_uuid();
    INSERT INTO gm_s02.spell_roll_receipts(
      receipt_id,parent_receipt_id,room_id,member_id,encounter_id,encounter_revision,
      sheet_revision,turn_no,spell_id,effect_id,kind,scope,target_actor_id,target_state_revision,
      caster_member_id,caster_sheet_revision,caster_state_revision,
      ability,save_dc,natural_roll,total,dice,success
    ) VALUES (
      v_target_receipt_id,v_receipt_id,p_room_id,p_caster_member_id,p_encounter_id,v_encounter.revision,
      v_target_sheet_revision,v_room.turn_no,p_spell_id,p_effect_id,'saving_throw','target',v_target_id,
      v_target.state_revision,p_caster_member_id,v_binding.revision,v_caster.state_revision,
      v_save_ability,v_save_dc,v_target_natural,v_target_total,v_target_dice,v_target_success
    );

    v_target_results:=v_target_results||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_target_receipt_id,'target_id',v_target_id,
      'target_state_revision',v_target.state_revision,'sheet_revision',v_target_sheet_revision,
      'ability',v_save_ability,'save_dc',v_save_dc,'natural',v_target_natural,
      'total',v_target_total,'success',v_target_success,'auto_failure',v_target_auto_failure,
      'proficient',v_target_proficient,'save_bonus',v_target_save_bonus,'dice',v_target_dice,'mode',v_roll_mode
    ));
    v_target_states:=v_target_states||jsonb_build_array(jsonb_build_object(
      'actor_id',v_target_id,'actor_type',v_target.actor_type,
      'armor_class',v_target.armor_class,'state_revision',v_target.state_revision,
      'source_revision',v_target.source_revision,'display_name',v_target.display_name
    ));
    v_roll_receipts:=v_roll_receipts||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_target_receipt_id,'effect_id',p_effect_id,'spell_id',p_spell_id,
      'kind','saving_throw','scope','target','target_id',v_target_id,
      'target_state_revision',v_target.state_revision,'sheet_revision',v_target_sheet_revision,
      'ability',v_save_ability,'dc',v_save_dc,'natural',v_target_natural,
      'total',v_target_total,'success',v_target_success,'auto_failure',v_target_auto_failure,
      'dice',v_target_dice,'mode',v_roll_mode
    ));
  END LOOP;

  v_response:=jsonb_build_object(
    'status','ready','receipt_id',v_receipt_id,'request_digest',p_request_digest,
    'roll_kind','spell_area_saving_throw','spell_id',p_spell_id,'effect_id',p_effect_id,
    'caster_member_id',p_caster_member_id,'caster_sheet_revision',v_binding.revision,
    'caster_state_revision',v_caster.state_revision,
    'encounter_id',p_encounter_id,'encounter_revision',v_encounter.revision,
    'target_actor_ids',to_jsonb(p_target_actor_ids),
    'catalog_row',to_jsonb(v_spell),'approved_sheet',v_binding.approved_sheet,
    'encounter',jsonb_build_object('encounter_id',v_encounter.encounter_id,
      'revision',v_encounter.revision,'initiative_state',v_encounter.initiative_state),
    'turn',jsonb_build_object('turn_id',v_turn.turn_id,'revision',v_turn.revision,
      'action_used',v_turn.action_used,'bonus_action_used',v_turn.bonus_action_used,
      'reaction_used',v_turn.reaction_used),
    'caster_state',jsonb_build_object('actor_id',v_caster.actor_id,'actor_type',v_caster.actor_type,
      'armor_class',v_caster.armor_class,'source_revision',v_caster.source_revision,
      'state_revision',v_caster.state_revision),
    'target_states',v_target_states,
    'resources',v_resources,
    'save_ability',v_save_ability,'save_dc',v_save_dc,
    'target_results',v_target_results,
    'damage_context',jsonb_build_object(
      'receipt_id',v_damage_receipt_id,'effect_id',p_effect_id,'spell_id',p_spell_id,
      'kind','damage','scope','effect','target_id',NULL,
      'target_state_revision',v_caster.state_revision,
      'dice_expression',v_damage_formula,'critical',false,
      'total',v_damage_total,'dice',v_damage_dice
    ),
    'roll_receipts',v_roll_receipts,
    'engine_context',jsonb_build_object('caster_level',v_caster_level,
      'character_revision',v_binding.revision,'turn_revision',v_turn.revision)
  );
  UPDATE gm_s02.receipts SET result=v_response WHERE id=v_receipt_id;
  RETURN v_response;
END;
$fn$;
ALTER FUNCTION public.s02_roll_gm_spell_area_save_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_roll_gm_spell_area_save_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_spell_area_save_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text) TO service_role;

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
  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
  LOOP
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


CREATE OR REPLACE FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_gm_user_id uuid,p_caster_member_id uuid,p_command_id uuid,p_operation_id uuid,p_request_id uuid,
  p_idempotency_key text,p_request_digest text,p_spell_id text,p_slot_level integer,
  p_components_validated boolean,p_target_actor_ids text[],p_s02_area_receipt_id uuid,p_effects jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_parent gm_s02.receipts%ROWTYPE;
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
     OR coalesce(cardinality(p_target_actor_ids),0)<1 OR cardinality(p_target_actor_ids)>100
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
  IF NOT FOUND OR v_spell.spell_level IS DISTINCT FROM p_slot_level
     OR jsonb_typeof(v_spell.effect_recipes) IS DISTINCT FROM 'array'
     OR jsonb_array_length(v_spell.effect_recipes)<>1 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_AREA_SAVE_CATALOG_RECIPE_INVALID');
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
         AND v_effect->'damage'->'per_slot_level'<>'null'::jsonb) THEN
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
    v_names:=array_append(v_names,format('%s: %s (%s; DC %s)',
      v_name,CASE WHEN v_save.success THEN 'başarılı' ELSE 'başarısız' END,
      v_save.total,v_save.save_dc));
  END LOOP;

  PERFORM set_config('gm_combat.save_receipt_validated','batch',true);
  v_result:=public.gm_v5_cast_spell_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
    p_expected_character_revision,p_expected_turn_revision,p_gm_user_id,
    p_caster_member_id,p_command_id,p_operation_id,p_request_id,p_idempotency_key,
    p_request_digest,p_spell_id,p_slot_level,p_components_validated,'[]'::jsonb,p_effects
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN RETURN v_result; END IF;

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

  v_message:='Alan büyüsü kurtulma atışları · '||array_to_string(v_names,' | ')
    ||' · Ortak hasar: '||v_damage.dice_expression||' = '||v_damage.total
    ||' '||coalesce(v_effect->'damage'->>'type','hasar')||'.';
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
NOTIFY pgrst,'reload schema';
COMMIT;
 THEN
   RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_AREA_TOKEN_INVALID',
     'actor_id',v_actor_id,'scene_revision',v_scene.revision);
  END IF;
  IF (v_distance->>'distance_cells')::integer<=p_radius_cells THEN
   v_target_ids:=array_append(v_target_ids,v_actor_id);
  END IF;
 END LOOP;
 RETURN jsonb_build_object('status','ready','scene_revision',v_scene.revision,'target_actor_ids',to_jsonb(v_target_ids),
  'target_selection','server_scene_authoritative','distance_rule','2014_grid_nearest_occupied_square');
END;
$function$;
ALTER FUNCTION gm_s02.scene_self_area_target_ids_2014(uuid,uuid,text,integer,boolean) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.scene_self_area_target_ids_2014(uuid,uuid,text,integer,boolean)
 FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_roll_gm_spell_area_save_v1(
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_caster_member_id uuid,p_spell_id text,p_slot_level integer,p_effect_id text,
  p_target_actor_ids text[],p_operation_id uuid,p_request_digest text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_spell gm_combat.spell_catalog_v1%ROWTYPE;
  v_effect jsonb;
  v_parent gm_s02.receipts%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_caster_player public.dnd_players%ROWTYPE;
  v_caster gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_target_player public.dnd_players%ROWTYPE;
  v_npc gm_combat.npc_combat_profiles%ROWTYPE;
  v_target_binding gm_s02.bindings%ROWTYPE;
  v_caster_sheet jsonb;
  v_target_sheet jsonb;
  v_spellcasting jsonb;
  v_created_slots jsonb;
  v_used_slots jsonb;
  v_resources jsonb;
  v_class text;
  v_subclass text;
  v_caster_level integer;
  v_caster_ability text;
  v_caster_score integer;
  v_caster_modifier integer;
  v_proficiency integer;
  v_save_ability text;
  v_save_dc integer;
  v_damage_formula text;
  v_scale jsonb;
  v_formula_match text[];
  v_damage_count integer;
  v_damage_sides integer;
  v_damage_die integer;
  v_damage_index integer;
  v_damage_total integer:=0;
  v_damage_dice jsonb:='[]'::jsonb;
  v_damage_receipt_id uuid:=gen_random_uuid();
  v_receipt_id uuid:=gen_random_uuid();
  v_permit_id uuid:=gen_random_uuid();
  v_target_receipt_id uuid;
  v_target_id text;
  v_target_sheet_revision bigint;
  v_target_level integer;
  v_ability_long text;
  v_ability_text text;
  v_ability_score integer;
  v_ability_modifier integer;
  v_target_proficient boolean;
  v_target_save_bonus integer;
  v_target_save_bonus_text text;
  v_target_natural_a integer;
  v_target_natural_b integer;
  v_target_natural integer;
  v_target_total integer;
  v_target_success boolean;
  v_target_auto_failure boolean;
  v_advantage boolean;
  v_disadvantage boolean;
  v_roll_mode text;
  v_target_dice jsonb;
  v_target_results jsonb:='[]'::jsonb;
  v_target_states jsonb:='[]'::jsonb;
  v_roll_receipts jsonb:='[]'::jsonb;
  v_response jsonb;
  v_existing jsonb;
  v_permit_content text;
  v_now timestamptz:=clock_timestamp();
  v_target_count integer;
  v_minimum integer;
  v_maximum integer;
  v_area boolean;
  v_save_display text;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'S02_SPELL_AREA_SAVE_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL
     OR p_encounter_id IS NULL OR p_caster_member_id IS NULL
     OR p_operation_id IS NULL OR coalesce(p_request_digest,'') !~ '^sha256:[0-9a-f]{64}$'
     OR coalesce(p_spell_id,'') !~ '^[a-z0-9]+(?:_[a-z0-9]+)*$'
     OR coalesce(p_effect_id,'') !~ '^[a-z0-9_]{1,120}$'
     OR p_slot_level NOT BETWEEN 0 AND 9
     OR p_expected_revision IS NULL OR p_expected_revision<1
     OR p_expected_character_revision IS NULL OR p_expected_character_revision<1
     OR p_expected_turn_revision IS NULL OR p_expected_turn_revision<1
     OR coalesce(cardinality(p_target_actor_ids),0)<1
     OR cardinality(p_target_actor_ids)>100
     OR EXISTS(SELECT 1 FROM unnest(p_target_actor_ids) x(value)
       WHERE coalesce(length(value),0) NOT BETWEEN 1 AND 100)
     OR cardinality(p_target_actor_ids)<>(
       SELECT count(DISTINCT value) FROM unnest(p_target_actor_ids) x(value))
  THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_SAVE_INPUT_INVALID');
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_s02:spell-area-save:'||p_operation_id::text,0));
  SELECT * INTO v_room FROM public.dnd_rooms WHERE id=p_room_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_SAVE_ROOM_INVALID');
  END IF;

  -- The operation UUID is also the S-02 action UUID. This unique root receipt
  -- makes preflight retries reuse the same server dice instead of rerolling.
  SELECT * INTO v_parent FROM gm_s02.receipts
   WHERE room_id=p_room_id AND member_id=p_caster_member_id AND action_id=p_operation_id
   FOR UPDATE;
  IF FOUND THEN
    IF v_parent.result->>'request_digest' IS DISTINCT FROM p_request_digest
       OR v_parent.result->>'spell_id' IS DISTINCT FROM p_spell_id
       OR v_parent.result->>'effect_id' IS DISTINCT FROM p_effect_id
       OR v_parent.result->'target_actor_ids' IS DISTINCT FROM to_jsonb(p_target_actor_ids) THEN
      RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_SAVE_OPERATION_REUSE');
    END IF;
    RETURN v_parent.result;
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=p_room_id AND world_id=p_world_id AND campaign_id=p_campaign_id
     AND encounter_id=p_encounter_id AND status='active' FOR SHARE;
  IF NOT FOUND OR v_encounter.revision IS DISTINCT FROM p_expected_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_SAVE_ENCOUNTER_CHANGED');
  END IF;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id FOR SHARE;
  IF NOT FOUND OR v_turn.revision IS DISTINCT FROM p_expected_turn_revision
     OR v_turn.actor_id IS DISTINCT FROM p_caster_member_id::text
     OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM p_caster_member_id::text THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_SAVE_TURN_CHANGED');
  END IF;

  SELECT * INTO v_caster_player FROM public.dnd_players
   WHERE id=p_caster_member_id AND room_id=p_room_id AND role='player' FOR SHARE;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_caster_member_id FOR SHARE;
  SELECT * INTO v_caster FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_caster_member_id::text FOR SHARE;
  IF v_caster_player.id IS NULL OR v_binding.member_id IS NULL
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_binding.revision IS DISTINCT FROM p_expected_character_revision
     OR gm_s02.character_roll_signature(v_caster_player.character)
        IS DISTINCT FROM gm_s02.character_roll_signature(v_binding.approved_sheet)
     OR v_caster.actor_id IS NULL OR v_caster.actor_type<>'player'
     OR v_caster.source_revision IS DISTINCT FROM v_binding.revision
     OR v_caster.state_revision<1 THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_SAVE_CASTER_NOT_APPROVED');
  END IF;

  SELECT * INTO v_spell FROM gm_combat.spell_catalog_v1
   WHERE spell_id=p_spell_id AND status='verified' AND ruleset='dnd5e-2014' FOR SHARE;
  IF NOT FOUND OR v_spell.spell_level IS DISTINCT FROM p_slot_level
     OR jsonb_typeof(v_spell.effect_recipes) IS DISTINCT FROM 'array'
     OR jsonb_array_length(v_spell.effect_recipes)<>1 THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_SAVE_BASE_RECIPE_REQUIRED');
  END IF;
  SELECT value INTO v_effect FROM jsonb_array_elements(v_spell.effect_recipes)
   WHERE value->>'effect_id'=p_effect_id AND value->>'kind'='damage'
     AND value->'save' IS NOT NULL AND value->'save'<>'null'::jsonb;
  IF v_effect IS NULL OR v_effect->'trigger'->>'event_type'<>'spell_cast'
     OR coalesce(v_effect->'target'->>'entity_type','')<>'creature'
     OR coalesce(v_effect->'save'->>'damage_on_success','') NOT IN ('none','half','full')
     OR coalesce(v_effect->'save'->>'damage_on_failure','') NOT IN ('none','half','full')
     OR (v_effect->'damage'->'per_slot_level' IS NOT NULL
         AND v_effect->'damage'->'per_slot_level'<>'null'::jsonb)
  THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_SAVE_RECIPE_UNSUPPORTED');
  END IF;

  v_area:=v_effect->'target'->>'role'='all_eligible_creatures'
    AND jsonb_typeof(v_effect->'target'->'area')='object';
  IF NOT v_area THEN
    IF v_effect->'target'->>'role'<>'selected_target'
       OR v_effect->'target'->'count'->>'unit'<>'creatures'
       OR coalesce(v_effect->'target'->'count'->>'minimum','') !~ '^[1-9][0-9]?$'
       OR coalesce(v_effect->'target'->'count'->>'maximum','') !~ '^[2-9][0-9]?$'
    THEN
      RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_OR_MULTITARGET_RECIPE_REQUIRED');
    END IF;
    v_minimum:=(v_effect->'target'->'count'->>'minimum')::integer;
    v_maximum:=(v_effect->'target'->'count'->>'maximum')::integer;
    IF cardinality(p_target_actor_ids)<v_minimum OR cardinality(p_target_actor_ids)>v_maximum THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_MULTITARGET_COUNT_INVALID');
    END IF;
  END IF;

  v_caster_sheet:=v_binding.approved_sheet;
  IF coalesce(v_caster_sheet->>'level','') !~ '^[1-9][0-9]?$'
     OR jsonb_typeof(v_caster_sheet->'abilityScores') IS DISTINCT FROM 'object' THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_SNAPSHOT_INVALID');
  END IF;
  v_caster_level:=(v_caster_sheet->>'level')::integer;
  IF v_caster_level NOT BETWEEN 1 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_LEVEL_INVALID');
  END IF;
  v_spellcasting:=coalesce(v_caster_sheet->'spellcasting','{}'::jsonb);
  IF jsonb_typeof(v_spellcasting)<>'object' THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_SPELLCASTING_INVALID');
  END IF;
  v_class:=coalesce(v_caster_sheet->>'class',v_caster_sheet->>'className','');
  v_subclass:=lower(coalesce(v_caster_sheet->>'subclass',''));
  v_created_slots:=coalesce(v_spellcasting->'createdSlots','{}'::jsonb);
  v_used_slots:=coalesce(v_spellcasting->'usedSlots','{}'::jsonb);
  IF p_slot_level>0 THEN
    IF jsonb_typeof(v_created_slots)<>'object' OR jsonb_typeof(v_used_slots)<>'object'
       OR coalesce(v_used_slots->>p_slot_level::text,'0') !~ '^[0-9]{1,3}$' THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_SLOT_COUNTERS_INVALID');
    END IF;
    v_resources:=jsonb_build_object('kind',CASE WHEN lower(v_class) IN ('warlock','sehhar')
       THEN 'pact_magic' ELSE 'spell_slot' END,
       'slot_level',p_slot_level,
       'slot_total',gm_combat.spell_slot_total_v1(v_class,v_subclass,v_caster_level,p_slot_level,v_created_slots),
       'slot_used',coalesce((v_used_slots->>p_slot_level::text)::integer,0));
    IF (v_resources->>'slot_total')::integer<1
       OR (v_resources->>'slot_used')::integer>=(v_resources->>'slot_total')::integer THEN
      RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_NO_SLOT_AVAILABLE');
    END IF;
  ELSE
    v_resources:=jsonb_build_object('kind','cantrip','slot_level',0,'slot_total',0,'slot_used',0);
  END IF;

  v_class:=regexp_replace(translate(lower(v_class),'çğıöşü','cgiosu'),'[^a-z0-9]','','g');
  v_caster_ability:=gm_combat.normalize_ability_2014(coalesce(nullif(v_spellcasting->>'castingAbility',''),
    CASE v_class WHEN 'bard' THEN 'cha' WHEN 'cleric' THEN 'wis' WHEN 'druid' THEN 'wis'
      WHEN 'paladin' THEN 'cha' WHEN 'ranger' THEN 'wis' WHEN 'sorcerer' THEN 'cha'
      WHEN 'warlock' THEN 'cha' WHEN 'sehhar' THEN 'cha' WHEN 'wizard' THEN 'int'
      WHEN 'fighter' THEN CASE WHEN regexp_replace(lower(coalesce(v_caster_sheet->>'subclass','')),'[^a-z0-9]','','g')='eldritchknight' THEN 'int' END
      WHEN 'rogue' THEN CASE WHEN regexp_replace(lower(coalesce(v_caster_sheet->>'subclass','')),'[^a-z0-9]','','g')='arcanetrickster' THEN 'int' END
    END));
  v_ability_long:=CASE v_caster_ability WHEN 'str' THEN 'strength' WHEN 'dex' THEN 'dexterity'
    WHEN 'con' THEN 'constitution' WHEN 'int' THEN 'intelligence' WHEN 'wis' THEN 'wisdom'
    WHEN 'cha' THEN 'charisma' END;
  IF v_caster_ability IS NULL OR coalesce(v_caster_sheet->'abilityScores'->>v_caster_ability,
      v_caster_sheet->'abilityScores'->>v_ability_long,'') !~ '^[0-9]{1,2}$' THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_CASTER_ABILITY_UNAVAILABLE');
  END IF;
  v_caster_score:=coalesce(v_caster_sheet->'abilityScores'->>v_caster_ability,
    v_caster_sheet->'abilityScores'->>v_ability_long)::integer;
  IF v_caster_score NOT BETWEEN 3 AND 30 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_ABILITY_INVALID');
  END IF;
  v_caster_modifier:=floor((v_caster_score-10)::numeric/2)::integer;
  v_proficiency:=2+floor((v_caster_level-1)::numeric/4)::integer;
  v_save_ability:=gm_combat.normalize_ability_2014(v_effect->'save'->>'ability');
  IF v_save_ability IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_SAVE_ABILITY_INVALID');
  END IF;
  v_save_dc:=8+v_caster_modifier+v_proficiency;

  v_damage_formula:=v_effect->'damage'->>'dice';
  IF jsonb_typeof(v_effect->'damage'->'per_character_level')='array'
     AND jsonb_array_length(v_effect->'damage'->'per_character_level')>0 THEN
    SELECT value INTO v_scale FROM jsonb_array_elements(v_effect->'damage'->'per_character_level')
     WHERE coalesce(value->>'at_level','') ~ '^[0-9]+$'
       AND (value->>'at_level')::integer<=v_caster_level
     ORDER BY (value->>'at_level')::integer DESC LIMIT 1;
    IF v_scale IS NULL THEN
      RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_DAMAGE_SCALING_UNAVAILABLE');
    END IF;
    v_damage_formula:=v_scale->>'dice';
  END IF;
  v_formula_match:=regexp_match(v_damage_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');
  IF v_formula_match IS NULL THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_DAMAGE_FORMULA_UNSUPPORTED');
  END IF;
  v_damage_count:=v_formula_match[1]::integer;
  v_damage_sides:=v_formula_match[2]::integer;

  v_permit_content:=format('GM_SPELL_AREA_SAVE:%s:%s:%s:%s:%s:%s:%s:%s',
    p_operation_id,p_room_id,p_caster_member_id,p_encounter_id,p_spell_id,p_effect_id,
    p_request_digest,array_to_string(p_target_actor_ids,','));
  INSERT INTO gm_s02.permits(
    id,room_id,member_id,action_id,turn_no,ability,skill,mode,expires_at,content_hash,sheet_revision
  ) VALUES (
    v_permit_id,p_room_id,p_caster_member_id,p_operation_id,v_room.turn_no,v_save_ability,NULL,'normal',
    v_now+interval '5 minutes',
    encode(sha256(convert_to(trim(v_permit_content),'UTF8')),'hex'),v_binding.revision
  );
  INSERT INTO gm_s02.receipts(
    id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at
  ) VALUES (
    v_receipt_id,v_permit_id,p_room_id,p_caster_member_id,p_operation_id,v_room.turn_no,
    jsonb_build_object('roll_kind','spell_area_saving_throw','request_digest',p_request_digest),
    v_now+interval '1 year',v_now
  );

  -- Exactly one server damage roll is shared by the entire spell effect.
  FOR v_damage_index IN 1..v_damage_count LOOP
    v_damage_die:=1+floor(random()*v_damage_sides)::integer;
    v_damage_total:=v_damage_total+v_damage_die;
    v_damage_dice:=v_damage_dice||jsonb_build_array(v_damage_die);
  END LOOP;
  INSERT INTO gm_s02.spell_roll_receipts(
    receipt_id,parent_receipt_id,room_id,member_id,encounter_id,encounter_revision,
    sheet_revision,turn_no,spell_id,effect_id,kind,scope,target_actor_id,target_state_revision,
    caster_member_id,caster_sheet_revision,caster_state_revision,
    dice_expression,critical,total,dice
  ) VALUES (
    v_damage_receipt_id,v_receipt_id,p_room_id,p_caster_member_id,p_encounter_id,v_encounter.revision,
    v_binding.revision,v_room.turn_no,p_spell_id,p_effect_id,'damage','effect',
    'effect:'||p_effect_id,v_caster.state_revision,p_caster_member_id,v_binding.revision,
    v_caster.state_revision,v_damage_formula,false,v_damage_total,v_damage_dice
  );
  v_roll_receipts:=jsonb_build_array(jsonb_build_object(
    'receipt_id',v_damage_receipt_id,'effect_id',p_effect_id,'spell_id',p_spell_id,
    'kind','damage','scope','effect','target_id',NULL,
    'target_state_revision',v_caster.state_revision,
    'dice_expression',v_damage_formula,'critical',false,
    'total',v_damage_total,'dice',v_damage_dice
  ));

  FOR v_target_id IN SELECT value FROM unnest(p_target_actor_ids) x(value) ORDER BY array_position(p_target_actor_ids,value)
  LOOP
    SELECT * INTO v_target FROM gm_combat.combatant_states
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_target_id FOR SHARE;
    IF NOT FOUND OR v_target.actor_type NOT IN ('player','npc') OR v_target.source_revision<1
       OR v_target.state_revision<1 OR jsonb_typeof(v_target.ability_scores) IS DISTINCT FROM 'object' THEN
      RAISE EXCEPTION 'S02_SPELL_AREA_TARGET_NOT_VERIFIED:%',v_target_id;
    END IF;

    IF v_target.actor_type='player' THEN
      IF v_target_id !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' THEN
        RAISE EXCEPTION 'S02_SPELL_AREA_PLAYER_ID_INVALID:%',v_target_id;
      END IF;
      SELECT * INTO v_target_player FROM public.dnd_players
       WHERE id=v_target_id::uuid AND room_id=p_room_id AND role='player' FOR SHARE;
      SELECT * INTO v_target_binding FROM gm_s02.bindings
       WHERE room_id=p_room_id AND member_id=v_target_id::uuid FOR SHARE;
      IF v_target_player.id IS NULL OR v_target_binding.member_id IS NULL
         OR v_target_binding.approved_sheet IS NULL
         OR v_target_binding.revision IS DISTINCT FROM v_target_binding.approved_revision
         OR gm_s02.character_roll_signature(v_target_player.character)
            IS DISTINCT FROM gm_s02.character_roll_signature(v_target_binding.approved_sheet)
         OR v_target.source_revision IS DISTINCT FROM v_target_binding.revision THEN
        RAISE EXCEPTION 'S02_SPELL_AREA_PLAYER_APPROVAL_CHANGED:%',v_target_id;
      END IF;
      v_target_sheet:=v_target_binding.approved_sheet;
      v_target_sheet_revision:=v_target_binding.revision;
    ELSE
      SELECT * INTO v_npc FROM gm_combat.npc_combat_profiles
       WHERE room_id=p_room_id AND actor_id=v_target_id
         AND revision=v_target.source_revision AND approved_at IS NOT NULL FOR SHARE;
      IF NOT FOUND OR v_target.sheet_snapshot IS DISTINCT FROM v_npc.profile THEN
        RAISE EXCEPTION 'S02_SPELL_AREA_NPC_PROFILE_NOT_APPROVED:%',v_target_id;
      END IF;
      v_target_sheet:=coalesce(v_npc.profile->'statBlock','{}'::jsonb);
      v_target_sheet_revision:=v_npc.revision;
    END IF;

    v_ability_long:=CASE v_save_ability WHEN 'str' THEN 'strength' WHEN 'dex' THEN 'dexterity'
      WHEN 'con' THEN 'constitution' WHEN 'int' THEN 'intelligence' WHEN 'wis' THEN 'wisdom'
      WHEN 'cha' THEN 'charisma' END;
    v_ability_text:=coalesce(v_target_sheet->'abilityScores'->>v_save_ability,
      v_target_sheet->'abilityScores'->>v_ability_long,
      v_target.ability_scores->>v_save_ability,
      v_target.ability_scores->>v_ability_long);
    IF coalesce(v_ability_text,'') !~ '^[0-9]{1,2}$' THEN
      RAISE EXCEPTION 'S02_SPELL_AREA_TARGET_ABILITY_UNAVAILABLE:%',v_target_id;
    END IF;
    v_ability_score:=v_ability_text::integer;
    IF v_ability_score NOT BETWEEN 3 AND 30 THEN
      RAISE EXCEPTION 'S02_SPELL_AREA_TARGET_ABILITY_INVALID:%',v_target_id;
    END IF;
    v_ability_modifier:=floor((v_ability_score-10)::numeric/2)::integer;
    v_target_proficient:=false;
    IF v_target.actor_type='player' THEN
      v_target_level:=CASE WHEN coalesce(v_target_sheet->>'level','') ~ '^[1-9][0-9]?$'
        THEN (v_target_sheet->>'level')::integer ELSE 1 END;
      v_target_proficient:=gm_combat.has_saving_throw_proficiency_2014(v_target_sheet,v_save_ability);
      v_target_save_bonus:=v_ability_modifier
        + CASE WHEN v_target_proficient THEN 2+floor((v_target_level-1)::numeric/4)::integer ELSE 0 END
        + gm_combat.saving_throw_bonus_2014(v_target_sheet,v_save_ability);
    ELSE
      -- NPC profiles store their explicit final save bonuses in statBlock.savingThrowBonuses.
      -- Missing entries mean an unproficient ability check: ability modifier only, never guessed proficiency.
      v_target_save_bonus_text:=coalesce(
        v_target_sheet->'savingThrowBonuses'->>v_save_ability,
        v_target_sheet->'savingThrowBonuses'->>v_ability_long);
      IF v_target_save_bonus_text IS NOT NULL THEN
        IF v_target_save_bonus_text !~ '^-?[0-9]{1,2}$'
           OR v_target_save_bonus_text::integer NOT BETWEEN -5 AND 20 THEN
          RAISE EXCEPTION 'S02_SPELL_AREA_NPC_SAVE_BONUS_INVALID:%',v_target_id;
        END IF;
        v_target_save_bonus:=v_target_save_bonus_text::integer;
        v_target_proficient:=true;
      ELSE
        RAISE EXCEPTION 'S02_SPELL_AREA_NPC_SAVE_BONUS_REQUIRED:%',v_target_id;
      END IF;
    END IF;

    v_advantage:=v_save_ability IN ('str','dex') AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))='petrified');
    v_disadvantage:=v_save_ability='dex' AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))='restrained');
    v_target_auto_failure:=v_save_ability IN ('str','dex') AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('paralyzed','stunned','unconscious'));
    IF v_advantage AND v_disadvantage THEN
      v_advantage:=false; v_disadvantage:=false;
    END IF;
    v_target_natural_a:=1+floor(random()*20)::integer;
    v_target_natural_b:=NULL;
    v_roll_mode:='normal';
    IF v_advantage OR v_disadvantage THEN
      v_target_natural_b:=1+floor(random()*20)::integer;
      v_target_natural:=CASE WHEN v_advantage
        THEN greatest(v_target_natural_a,v_target_natural_b)
        ELSE least(v_target_natural_a,v_target_natural_b) END;
      v_target_dice:=jsonb_build_array(v_target_natural_a,v_target_natural_b);
      v_roll_mode:=CASE WHEN v_advantage THEN 'advantage' ELSE 'disadvantage' END;
    ELSE
      v_target_natural:=v_target_natural_a;
      v_target_dice:=jsonb_build_array(v_target_natural_a);
    END IF;
    v_target_total:=v_target_natural+v_target_save_bonus;
    v_target_success:=NOT v_target_auto_failure AND v_target_total>=v_save_dc;
    v_target_receipt_id:=gen_random_uuid();
    INSERT INTO gm_s02.spell_roll_receipts(
      receipt_id,parent_receipt_id,room_id,member_id,encounter_id,encounter_revision,
      sheet_revision,turn_no,spell_id,effect_id,kind,scope,target_actor_id,target_state_revision,
      caster_member_id,caster_sheet_revision,caster_state_revision,
      ability,save_dc,natural_roll,total,dice,success
    ) VALUES (
      v_target_receipt_id,v_receipt_id,p_room_id,p_caster_member_id,p_encounter_id,v_encounter.revision,
      v_target_sheet_revision,v_room.turn_no,p_spell_id,p_effect_id,'saving_throw','target',v_target_id,
      v_target.state_revision,p_caster_member_id,v_binding.revision,v_caster.state_revision,
      v_save_ability,v_save_dc,v_target_natural,v_target_total,v_target_dice,v_target_success
    );

    v_target_results:=v_target_results||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_target_receipt_id,'target_id',v_target_id,
      'target_state_revision',v_target.state_revision,'sheet_revision',v_target_sheet_revision,
      'ability',v_save_ability,'save_dc',v_save_dc,'natural',v_target_natural,
      'total',v_target_total,'success',v_target_success,'auto_failure',v_target_auto_failure,
      'proficient',v_target_proficient,'save_bonus',v_target_save_bonus,'dice',v_target_dice,'mode',v_roll_mode
    ));
    v_target_states:=v_target_states||jsonb_build_array(jsonb_build_object(
      'actor_id',v_target_id,'actor_type',v_target.actor_type,
      'armor_class',v_target.armor_class,'state_revision',v_target.state_revision,
      'source_revision',v_target.source_revision,'display_name',v_target.display_name
    ));
    v_roll_receipts:=v_roll_receipts||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_target_receipt_id,'effect_id',p_effect_id,'spell_id',p_spell_id,
      'kind','saving_throw','scope','target','target_id',v_target_id,
      'target_state_revision',v_target.state_revision,'sheet_revision',v_target_sheet_revision,
      'ability',v_save_ability,'dc',v_save_dc,'natural',v_target_natural,
      'total',v_target_total,'success',v_target_success,'auto_failure',v_target_auto_failure,
      'dice',v_target_dice,'mode',v_roll_mode
    ));
  END LOOP;

  v_response:=jsonb_build_object(
    'status','ready','receipt_id',v_receipt_id,'request_digest',p_request_digest,
    'roll_kind','spell_area_saving_throw','spell_id',p_spell_id,'effect_id',p_effect_id,
    'caster_member_id',p_caster_member_id,'caster_sheet_revision',v_binding.revision,
    'caster_state_revision',v_caster.state_revision,
    'encounter_id',p_encounter_id,'encounter_revision',v_encounter.revision,
    'target_actor_ids',to_jsonb(p_target_actor_ids),
    'catalog_row',to_jsonb(v_spell),'approved_sheet',v_binding.approved_sheet,
    'encounter',jsonb_build_object('encounter_id',v_encounter.encounter_id,
      'revision',v_encounter.revision,'initiative_state',v_encounter.initiative_state),
    'turn',jsonb_build_object('turn_id',v_turn.turn_id,'revision',v_turn.revision,
      'action_used',v_turn.action_used,'bonus_action_used',v_turn.bonus_action_used,
      'reaction_used',v_turn.reaction_used),
    'caster_state',jsonb_build_object('actor_id',v_caster.actor_id,'actor_type',v_caster.actor_type,
      'armor_class',v_caster.armor_class,'source_revision',v_caster.source_revision,
      'state_revision',v_caster.state_revision),
    'target_states',v_target_states,
    'resources',v_resources,
    'save_ability',v_save_ability,'save_dc',v_save_dc,
    'target_results',v_target_results,
    'damage_context',jsonb_build_object(
      'receipt_id',v_damage_receipt_id,'effect_id',p_effect_id,'spell_id',p_spell_id,
      'kind','damage','scope','effect','target_id',NULL,
      'target_state_revision',v_caster.state_revision,
      'dice_expression',v_damage_formula,'critical',false,
      'total',v_damage_total,'dice',v_damage_dice
    ),
    'roll_receipts',v_roll_receipts,
    'engine_context',jsonb_build_object('caster_level',v_caster_level,
      'character_revision',v_binding.revision,'turn_revision',v_turn.revision)
  );
  UPDATE gm_s02.receipts SET result=v_response WHERE id=v_receipt_id;
  RETURN v_response;
END;
$fn$;
ALTER FUNCTION public.s02_roll_gm_spell_area_save_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_roll_gm_spell_area_save_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_spell_area_save_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text) TO service_role;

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
  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
  LOOP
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


CREATE OR REPLACE FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_gm_user_id uuid,p_caster_member_id uuid,p_command_id uuid,p_operation_id uuid,p_request_id uuid,
  p_idempotency_key text,p_request_digest text,p_spell_id text,p_slot_level integer,
  p_components_validated boolean,p_target_actor_ids text[],p_s02_area_receipt_id uuid,p_effects jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_parent gm_s02.receipts%ROWTYPE;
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
     OR coalesce(cardinality(p_target_actor_ids),0)<1 OR cardinality(p_target_actor_ids)>100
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
  IF NOT FOUND OR v_spell.spell_level IS DISTINCT FROM p_slot_level
     OR jsonb_typeof(v_spell.effect_recipes) IS DISTINCT FROM 'array'
     OR jsonb_array_length(v_spell.effect_recipes)<>1 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_AREA_SAVE_CATALOG_RECIPE_INVALID');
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
         AND v_effect->'damage'->'per_slot_level'<>'null'::jsonb) THEN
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
    v_names:=array_append(v_names,format('%s: %s (%s; DC %s)',
      v_name,CASE WHEN v_save.success THEN 'başarılı' ELSE 'başarısız' END,
      v_save.total,v_save.save_dc));
  END LOOP;

  PERFORM set_config('gm_combat.save_receipt_validated','batch',true);
  v_result:=public.gm_v5_cast_spell_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
    p_expected_character_revision,p_expected_turn_revision,p_gm_user_id,
    p_caster_member_id,p_command_id,p_operation_id,p_request_id,p_idempotency_key,
    p_request_digest,p_spell_id,p_slot_level,p_components_validated,'[]'::jsonb,p_effects
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN RETURN v_result; END IF;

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

  v_message:='Alan büyüsü kurtulma atışları · '||array_to_string(v_names,' | ')
    ||' · Ortak hasar: '||v_damage.dice_expression||' = '||v_damage.total
    ||' '||coalesce(v_effect->'damage'->>'type','hasar')||'.';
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
NOTIFY pgrst,'reload schema';
COMMIT;

       OR (v_scene_targets->>'scene_revision')::bigint IS DISTINCT FROM v_scene.revision THEN
      RETURN jsonb_build_object('status','conflict',
        'error_code',coalesce(v_scene_targets->>'error_code','S02_SCENE_AREA_TARGETS_UNAVAILABLE'),
        'scene_revision',v_scene.revision);
    END IF;
    SELECT coalesce(array_agg(value ORDER BY value),ARRAY[]::text[])
      INTO v_derived_target_ids FROM jsonb_array_elements_text(v_scene_targets->'target_actor_ids') x(value);
    IF v_derived_target_ids IS DISTINCT FROM v_target_actor_ids THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_TARGET_SET_NOT_SCENE_DERIVED',
        'scene_revision',v_scene.revision,'expected_target_actor_ids',to_jsonb(v_derived_target_ids));
    END IF;
  ELSE
    RETURN jsonb_build_object('status','unsupported',
      'error_code','S02_SPELL_MULTITARGET_LINE_OF_EFFECT_UNSUPPORTED','scene_revision',v_scene.revision);
  END IF;

  v_caster_sheet:=v_binding.approved_sheet;
  IF coalesce(v_caster_sheet->>'level','') !~ '^[1-9][0-9]?$'
     OR jsonb_typeof(v_caster_sheet->'abilityScores') IS DISTINCT FROM 'object' THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_SNAPSHOT_INVALID');
  END IF;
  v_caster_level:=(v_caster_sheet->>'level')::integer;
  IF v_caster_level NOT BETWEEN 1 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_LEVEL_INVALID');
  END IF;
  v_spellcasting:=coalesce(v_caster_sheet->'spellcasting','{}'::jsonb);
  IF jsonb_typeof(v_spellcasting)<>'object' THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_SPELLCASTING_INVALID');
  END IF;
  v_class:=coalesce(v_caster_sheet->>'class',v_caster_sheet->>'className','');
  v_subclass:=lower(coalesce(v_caster_sheet->>'subclass',''));
  v_created_slots:=coalesce(v_spellcasting->'createdSlots','{}'::jsonb);
  v_used_slots:=coalesce(v_spellcasting->'usedSlots','{}'::jsonb);
  IF p_slot_level>0 THEN
    IF jsonb_typeof(v_created_slots)<>'object' OR jsonb_typeof(v_used_slots)<>'object'
       OR coalesce(v_used_slots->>p_slot_level::text,'0') !~ '^[0-9]{1,3}$' THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_SLOT_COUNTERS_INVALID');
    END IF;
    v_resources:=jsonb_build_object('kind',CASE WHEN lower(v_class) IN ('warlock','sehhar')
       THEN 'pact_magic' ELSE 'spell_slot' END,
       'slot_level',p_slot_level,
       'slot_total',gm_combat.spell_slot_total_v1(v_class,v_subclass,v_caster_level,p_slot_level,v_created_slots),
       'slot_used',coalesce((v_used_slots->>p_slot_level::text)::integer,0));
    IF (v_resources->>'slot_total')::integer<1
       OR (v_resources->>'slot_used')::integer>=(v_resources->>'slot_total')::integer THEN
      RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_NO_SLOT_AVAILABLE');
    END IF;
  ELSE
    v_resources:=jsonb_build_object('kind','cantrip','slot_level',0,'slot_total',0,'slot_used',0);
  END IF;

  v_class:=regexp_replace(translate(lower(v_class),'çğıöşü','cgiosu'),'[^a-z0-9]','','g');
  v_caster_ability:=gm_combat.normalize_ability_2014(coalesce(nullif(v_spellcasting->>'castingAbility',''),
    CASE v_class WHEN 'bard' THEN 'cha' WHEN 'cleric' THEN 'wis' WHEN 'druid' THEN 'wis'
      WHEN 'paladin' THEN 'cha' WHEN 'ranger' THEN 'wis' WHEN 'sorcerer' THEN 'cha'
      WHEN 'warlock' THEN 'cha' WHEN 'sehhar' THEN 'cha' WHEN 'wizard' THEN 'int'
      WHEN 'fighter' THEN CASE WHEN regexp_replace(lower(coalesce(v_caster_sheet->>'subclass','')),'[^a-z0-9]','','g')='eldritchknight' THEN 'int' END
      WHEN 'rogue' THEN CASE WHEN regexp_replace(lower(coalesce(v_caster_sheet->>'subclass','')),'[^a-z0-9]','','g')='arcanetrickster' THEN 'int' END
    END));
  v_ability_long:=CASE v_caster_ability WHEN 'str' THEN 'strength' WHEN 'dex' THEN 'dexterity'
    WHEN 'con' THEN 'constitution' WHEN 'int' THEN 'intelligence' WHEN 'wis' THEN 'wisdom'
    WHEN 'cha' THEN 'charisma' END;
  IF v_caster_ability IS NULL OR coalesce(v_caster_sheet->'abilityScores'->>v_caster_ability,
      v_caster_sheet->'abilityScores'->>v_ability_long,'') !~ '^[0-9]{1,2}$' THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_CASTER_ABILITY_UNAVAILABLE');
  END IF;
  v_caster_score:=coalesce(v_caster_sheet->'abilityScores'->>v_caster_ability,
    v_caster_sheet->'abilityScores'->>v_ability_long)::integer;
  IF v_caster_score NOT BETWEEN 3 AND 30 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_ABILITY_INVALID');
  END IF;
  v_caster_modifier:=floor((v_caster_score-10)::numeric/2)::integer;
  v_proficiency:=2+floor((v_caster_level-1)::numeric/4)::integer;
  v_save_ability:=gm_combat.normalize_ability_2014(v_effect->'save'->>'ability');
  IF v_save_ability IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_SAVE_ABILITY_INVALID');
  END IF;
  v_save_dc:=8+v_caster_modifier+v_proficiency;

  v_damage_formula:=v_effect->'damage'->>'dice';
  IF jsonb_typeof(v_effect->'damage'->'per_character_level')='array'
     AND jsonb_array_length(v_effect->'damage'->'per_character_level')>0 THEN
    SELECT value INTO v_scale FROM jsonb_array_elements(v_effect->'damage'->'per_character_level')
     WHERE coalesce(value->>'at_level','') ~ '^[0-9]+$'
       AND (value->>'at_level')::integer<=v_caster_level
     ORDER BY (value->>'at_level')::integer DESC LIMIT 1;
    IF v_scale IS NULL THEN
      RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_DAMAGE_SCALING_UNAVAILABLE');
    END IF;
    v_damage_formula:=v_scale->>'dice';
  END IF;
  v_formula_match:=regexp_match(v_damage_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');
  IF v_formula_match IS NULL THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_DAMAGE_FORMULA_UNSUPPORTED');
  END IF;
  v_damage_count:=v_formula_match[1]::integer;
  v_damage_sides:=v_formula_match[2]::integer;

  v_permit_content:=format('GM_SPELL_AREA_SAVE:%s:%s:%s:%s:%s:%s:%s:%s',
    p_operation_id,p_room_id,p_caster_member_id,p_encounter_id,p_spell_id,p_effect_id,
    p_request_digest,array_to_string(p_target_actor_ids,','));
  INSERT INTO gm_s02.permits(
    id,room_id,member_id,action_id,turn_no,ability,skill,mode,expires_at,content_hash,sheet_revision
  ) VALUES (
    v_permit_id,p_room_id,p_caster_member_id,p_operation_id,v_room.turn_no,v_save_ability,NULL,'normal',
    v_now+interval '5 minutes',
    encode(sha256(convert_to(trim(v_permit_content),'UTF8')),'hex'),v_binding.revision
  );
  INSERT INTO gm_s02.receipts(
    id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at
  ) VALUES (
    v_receipt_id,v_permit_id,p_room_id,p_caster_member_id,p_operation_id,v_room.turn_no,
    jsonb_build_object('roll_kind','spell_area_saving_throw','request_digest',p_request_digest),
    v_now+interval '1 year',v_now
  );

  -- Exactly one server damage roll is shared by the entire spell effect.
  FOR v_damage_index IN 1..v_damage_count LOOP
    v_damage_die:=1+floor(random()*v_damage_sides)::integer;
    v_damage_total:=v_damage_total+v_damage_die;
    v_damage_dice:=v_damage_dice||jsonb_build_array(v_damage_die);
  END LOOP;
  INSERT INTO gm_s02.spell_roll_receipts(
    receipt_id,parent_receipt_id,room_id,member_id,encounter_id,encounter_revision,
    sheet_revision,turn_no,spell_id,effect_id,kind,scope,target_actor_id,target_state_revision,
    caster_member_id,caster_sheet_revision,caster_state_revision,
    dice_expression,critical,total,dice
  ) VALUES (
    v_damage_receipt_id,v_receipt_id,p_room_id,p_caster_member_id,p_encounter_id,v_encounter.revision,
    v_binding.revision,v_room.turn_no,p_spell_id,p_effect_id,'damage','effect',
    'effect:'||p_effect_id,v_caster.state_revision,p_caster_member_id,v_binding.revision,
    v_caster.state_revision,v_damage_formula,false,v_damage_total,v_damage_dice
  );
  v_roll_receipts:=jsonb_build_array(jsonb_build_object(
    'receipt_id',v_damage_receipt_id,'effect_id',p_effect_id,'spell_id',p_spell_id,
    'kind','damage','scope','effect','target_id',NULL,
    'target_state_revision',v_caster.state_revision,
    'dice_expression',v_damage_formula,'critical',false,
    'total',v_damage_total,'dice',v_damage_dice
  ));

  FOR v_target_id IN SELECT value FROM unnest(p_target_actor_ids) x(value) ORDER BY array_position(p_target_actor_ids,value)
  LOOP
    SELECT * INTO v_target FROM gm_combat.combatant_states
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_target_id FOR SHARE;
    IF NOT FOUND OR v_target.actor_type NOT IN ('player','npc') OR v_target.source_revision<1
       OR v_target.state_revision<1 OR jsonb_typeof(v_target.ability_scores) IS DISTINCT FROM 'object' THEN
      RAISE EXCEPTION 'S02_SPELL_AREA_TARGET_NOT_VERIFIED:%',v_target_id;
    END IF;

    IF v_target.actor_type='player' THEN
      IF v_target_id !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' THEN
        RAISE EXCEPTION 'S02_SPELL_AREA_PLAYER_ID_INVALID:%',v_target_id;
      END IF;
      SELECT * INTO v_target_player FROM public.dnd_players
       WHERE id=v_target_id::uuid AND room_id=p_room_id AND role='player' FOR SHARE;
      SELECT * INTO v_target_binding FROM gm_s02.bindings
       WHERE room_id=p_room_id AND member_id=v_target_id::uuid FOR SHARE;
      IF v_target_player.id IS NULL OR v_target_binding.member_id IS NULL
         OR v_target_binding.approved_sheet IS NULL
         OR v_target_binding.revision IS DISTINCT FROM v_target_binding.approved_revision
         OR gm_s02.character_roll_signature(v_target_player.character)
            IS DISTINCT FROM gm_s02.character_roll_signature(v_target_binding.approved_sheet)
         OR v_target.source_revision IS DISTINCT FROM v_target_binding.revision THEN
        RAISE EXCEPTION 'S02_SPELL_AREA_PLAYER_APPROVAL_CHANGED:%',v_target_id;
      END IF;
      v_target_sheet:=v_target_binding.approved_sheet;
      v_target_sheet_revision:=v_target_binding.revision;
    ELSE
      SELECT * INTO v_npc FROM gm_combat.npc_combat_profiles
       WHERE room_id=p_room_id AND actor_id=v_target_id
         AND revision=v_target.source_revision AND approved_at IS NOT NULL FOR SHARE;
      IF NOT FOUND OR v_target.sheet_snapshot IS DISTINCT FROM v_npc.profile THEN
        RAISE EXCEPTION 'S02_SPELL_AREA_NPC_PROFILE_NOT_APPROVED:%',v_target_id;
      END IF;
      v_target_sheet:=coalesce(v_npc.profile->'statBlock','{}'::jsonb);
      v_target_sheet_revision:=v_npc.revision;
    END IF;

    v_ability_long:=CASE v_save_ability WHEN 'str' THEN 'strength' WHEN 'dex' THEN 'dexterity'
      WHEN 'con' THEN 'constitution' WHEN 'int' THEN 'intelligence' WHEN 'wis' THEN 'wisdom'
      WHEN 'cha' THEN 'charisma' END;
    v_ability_text:=coalesce(v_target_sheet->'abilityScores'->>v_save_ability,
      v_target_sheet->'abilityScores'->>v_ability_long,
      v_target.ability_scores->>v_save_ability,
      v_target.ability_scores->>v_ability_long);
    IF coalesce(v_ability_text,'') !~ '^[0-9]{1,2}$' THEN
      RAISE EXCEPTION 'S02_SPELL_AREA_TARGET_ABILITY_UNAVAILABLE:%',v_target_id;
    END IF;
    v_ability_score:=v_ability_text::integer;
    IF v_ability_score NOT BETWEEN 3 AND 30 THEN
      RAISE EXCEPTION 'S02_SPELL_AREA_TARGET_ABILITY_INVALID:%',v_target_id;
    END IF;
    v_ability_modifier:=floor((v_ability_score-10)::numeric/2)::integer;
    v_target_proficient:=false;
    IF v_target.actor_type='player' THEN
      v_target_level:=CASE WHEN coalesce(v_target_sheet->>'level','') ~ '^[1-9][0-9]?$'
        THEN (v_target_sheet->>'level')::integer ELSE 1 END;
      v_target_proficient:=gm_combat.has_saving_throw_proficiency_2014(v_target_sheet,v_save_ability);
      v_target_save_bonus:=v_ability_modifier
        + CASE WHEN v_target_proficient THEN 2+floor((v_target_level-1)::numeric/4)::integer ELSE 0 END
        + gm_combat.saving_throw_bonus_2014(v_target_sheet,v_save_ability);
    ELSE
      -- NPC profiles store their explicit final save bonuses in statBlock.savingThrowBonuses.
      -- Missing entries mean an unproficient ability check: ability modifier only, never guessed proficiency.
      v_target_save_bonus_text:=coalesce(
        v_target_sheet->'savingThrowBonuses'->>v_save_ability,
        v_target_sheet->'savingThrowBonuses'->>v_ability_long);
      IF v_target_save_bonus_text IS NOT NULL THEN
        IF v_target_save_bonus_text !~ '^-?[0-9]{1,2}$'
           OR v_target_save_bonus_text::integer NOT BETWEEN -5 AND 20 THEN
          RAISE EXCEPTION 'S02_SPELL_AREA_NPC_SAVE_BONUS_INVALID:%',v_target_id;
        END IF;
        v_target_save_bonus:=v_target_save_bonus_text::integer;
        v_target_proficient:=true;
      ELSE
        RAISE EXCEPTION 'S02_SPELL_AREA_NPC_SAVE_BONUS_REQUIRED:%',v_target_id;
      END IF;
    END IF;

    v_advantage:=v_save_ability IN ('str','dex') AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))='petrified');
    v_disadvantage:=v_save_ability='dex' AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))='restrained');
    v_target_auto_failure:=v_save_ability IN ('str','dex') AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('paralyzed','stunned','unconscious'));
    IF v_advantage AND v_disadvantage THEN
      v_advantage:=false; v_disadvantage:=false;
    END IF;
    v_target_natural_a:=1+floor(random()*20)::integer;
    v_target_natural_b:=NULL;
    v_roll_mode:='normal';
    IF v_advantage OR v_disadvantage THEN
      v_target_natural_b:=1+floor(random()*20)::integer;
      v_target_natural:=CASE WHEN v_advantage
        THEN greatest(v_target_natural_a,v_target_natural_b)
        ELSE least(v_target_natural_a,v_target_natural_b) END;
      v_target_dice:=jsonb_build_array(v_target_natural_a,v_target_natural_b);
      v_roll_mode:=CASE WHEN v_advantage THEN 'advantage' ELSE 'disadvantage' END;
    ELSE
      v_target_natural:=v_target_natural_a;
      v_target_dice:=jsonb_build_array(v_target_natural_a);
    END IF;
    v_target_total:=v_target_natural+v_target_save_bonus;
    v_target_success:=NOT v_target_auto_failure AND v_target_total>=v_save_dc;
    v_target_receipt_id:=gen_random_uuid();
    INSERT INTO gm_s02.spell_roll_receipts(
      receipt_id,parent_receipt_id,room_id,member_id,encounter_id,encounter_revision,
      sheet_revision,turn_no,spell_id,effect_id,kind,scope,target_actor_id,target_state_revision,
      caster_member_id,caster_sheet_revision,caster_state_revision,
      ability,save_dc,natural_roll,total,dice,success
    ) VALUES (
      v_target_receipt_id,v_receipt_id,p_room_id,p_caster_member_id,p_encounter_id,v_encounter.revision,
      v_target_sheet_revision,v_room.turn_no,p_spell_id,p_effect_id,'saving_throw','target',v_target_id,
      v_target.state_revision,p_caster_member_id,v_binding.revision,v_caster.state_revision,
      v_save_ability,v_save_dc,v_target_natural,v_target_total,v_target_dice,v_target_success
    );

    v_target_results:=v_target_results||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_target_receipt_id,'target_id',v_target_id,
      'target_state_revision',v_target.state_revision,'sheet_revision',v_target_sheet_revision,
      'ability',v_save_ability,'save_dc',v_save_dc,'natural',v_target_natural,
      'total',v_target_total,'success',v_target_success,'auto_failure',v_target_auto_failure,
      'proficient',v_target_proficient,'save_bonus',v_target_save_bonus,'dice',v_target_dice,'mode',v_roll_mode
    ));
    v_target_states:=v_target_states||jsonb_build_array(jsonb_build_object(
      'actor_id',v_target_id,'actor_type',v_target.actor_type,
      'armor_class',v_target.armor_class,'state_revision',v_target.state_revision,
      'source_revision',v_target.source_revision,'display_name',v_target.display_name
    ));
    v_roll_receipts:=v_roll_receipts||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_target_receipt_id,'effect_id',p_effect_id,'spell_id',p_spell_id,
      'kind','saving_throw','scope','target','target_id',v_target_id,
      'target_state_revision',v_target.state_revision,'sheet_revision',v_target_sheet_revision,
      'ability',v_save_ability,'dc',v_save_dc,'natural',v_target_natural,
      'total',v_target_total,'success',v_target_success,'auto_failure',v_target_auto_failure,
      'dice',v_target_dice,'mode',v_roll_mode
    ));
  END LOOP;

  v_response:=jsonb_build_object(
    'status','ready','receipt_id',v_receipt_id,'request_digest',p_request_digest,
    'roll_kind','spell_area_saving_throw','spell_id',p_spell_id,'effect_id',p_effect_id,
    'caster_member_id',p_caster_member_id,'caster_sheet_revision',v_binding.revision,
    'caster_state_revision',v_caster.state_revision,
    'encounter_id',p_encounter_id,'encounter_revision',v_encounter.revision,
    'target_actor_ids',to_jsonb(p_target_actor_ids),
    'catalog_row',to_jsonb(v_spell),'approved_sheet',v_binding.approved_sheet,
    'encounter',jsonb_build_object('encounter_id',v_encounter.encounter_id,
      'revision',v_encounter.revision,'initiative_state',v_encounter.initiative_state),
    'turn',jsonb_build_object('turn_id',v_turn.turn_id,'revision',v_turn.revision,
      'action_used',v_turn.action_used,'bonus_action_used',v_turn.bonus_action_used,
      'reaction_used',v_turn.reaction_used),
    'caster_state',jsonb_build_object('actor_id',v_caster.actor_id,'actor_type',v_caster.actor_type,
      'armor_class',v_caster.armor_class,'source_revision',v_caster.source_revision,
      'state_revision',v_caster.state_revision),
    'target_states',v_target_states,
    'resources',v_resources,
    'save_ability',v_save_ability,'save_dc',v_save_dc,
    'target_results',v_target_results,
    'damage_context',jsonb_build_object(
      'receipt_id',v_damage_receipt_id,'effect_id',p_effect_id,'spell_id',p_spell_id,
      'kind','damage','scope','effect','target_id',NULL,
      'target_state_revision',v_caster.state_revision,
      'dice_expression',v_damage_formula,'critical',false,
      'total',v_damage_total,'dice',v_damage_dice
    ),
    'roll_receipts',v_roll_receipts,
    'engine_context',jsonb_build_object('caster_level',v_caster_level,
      'character_revision',v_binding.revision,'turn_revision',v_turn.revision)
  );
  UPDATE gm_s02.receipts SET result=v_response WHERE id=v_receipt_id;
  RETURN v_response;
END;
$fn$;
ALTER FUNCTION public.s02_roll_gm_spell_area_save_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_roll_gm_spell_area_save_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_spell_area_save_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text) TO service_role;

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
  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
  LOOP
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


CREATE OR REPLACE FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_gm_user_id uuid,p_caster_member_id uuid,p_command_id uuid,p_operation_id uuid,p_request_id uuid,
  p_idempotency_key text,p_request_digest text,p_spell_id text,p_slot_level integer,
  p_components_validated boolean,p_target_actor_ids text[],p_s02_area_receipt_id uuid,p_effects jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_parent gm_s02.receipts%ROWTYPE;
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
     OR coalesce(cardinality(p_target_actor_ids),0)<1 OR cardinality(p_target_actor_ids)>100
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
  IF NOT FOUND OR v_spell.spell_level IS DISTINCT FROM p_slot_level
     OR jsonb_typeof(v_spell.effect_recipes) IS DISTINCT FROM 'array'
     OR jsonb_array_length(v_spell.effect_recipes)<>1 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_AREA_SAVE_CATALOG_RECIPE_INVALID');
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
         AND v_effect->'damage'->'per_slot_level'<>'null'::jsonb) THEN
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
    v_names:=array_append(v_names,format('%s: %s (%s; DC %s)',
      v_name,CASE WHEN v_save.success THEN 'başarılı' ELSE 'başarısız' END,
      v_save.total,v_save.save_dc));
  END LOOP;

  PERFORM set_config('gm_combat.save_receipt_validated','batch',true);
  v_result:=public.gm_v5_cast_spell_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
    p_expected_character_revision,p_expected_turn_revision,p_gm_user_id,
    p_caster_member_id,p_command_id,p_operation_id,p_request_id,p_idempotency_key,
    p_request_digest,p_spell_id,p_slot_level,p_components_validated,'[]'::jsonb,p_effects
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN RETURN v_result; END IF;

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

  v_message:='Alan büyüsü kurtulma atışları · '||array_to_string(v_names,' | ')
    ||' · Ortak hasar: '||v_damage.dice_expression||' = '||v_damage.total
    ||' '||coalesce(v_effect->'damage'->>'type','hasar')||'.';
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
NOTIFY pgrst,'reload schema';
COMMIT;

     OR (v_distance->>'scene_revision')::bigint IS DISTINCT FROM v_scene.revision
     OR coalesce(v_distance->>'distance_cells','') !~ '^[0-9]+
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_caster_member_id uuid,p_spell_id text,p_slot_level integer,p_effect_id text,
  p_target_actor_ids text[],p_operation_id uuid,p_request_digest text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_spell gm_combat.spell_catalog_v1%ROWTYPE;
  v_effect jsonb;
  v_parent gm_s02.receipts%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_caster_player public.dnd_players%ROWTYPE;
  v_caster gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_target_player public.dnd_players%ROWTYPE;
  v_npc gm_combat.npc_combat_profiles%ROWTYPE;
  v_target_binding gm_s02.bindings%ROWTYPE;
  v_caster_sheet jsonb;
  v_target_sheet jsonb;
  v_spellcasting jsonb;
  v_created_slots jsonb;
  v_used_slots jsonb;
  v_resources jsonb;
  v_class text;
  v_subclass text;
  v_caster_level integer;
  v_caster_ability text;
  v_caster_score integer;
  v_caster_modifier integer;
  v_proficiency integer;
  v_save_ability text;
  v_save_dc integer;
  v_damage_formula text;
  v_scale jsonb;
  v_formula_match text[];
  v_damage_count integer;
  v_damage_sides integer;
  v_damage_die integer;
  v_damage_index integer;
  v_damage_total integer:=0;
  v_damage_dice jsonb:='[]'::jsonb;
  v_damage_receipt_id uuid:=gen_random_uuid();
  v_receipt_id uuid:=gen_random_uuid();
  v_permit_id uuid:=gen_random_uuid();
  v_target_receipt_id uuid;
  v_target_id text;
  v_target_sheet_revision bigint;
  v_target_level integer;
  v_ability_long text;
  v_ability_text text;
  v_ability_score integer;
  v_ability_modifier integer;
  v_target_proficient boolean;
  v_target_save_bonus integer;
  v_target_save_bonus_text text;
  v_target_natural_a integer;
  v_target_natural_b integer;
  v_target_natural integer;
  v_target_total integer;
  v_target_success boolean;
  v_target_auto_failure boolean;
  v_advantage boolean;
  v_disadvantage boolean;
  v_roll_mode text;
  v_target_dice jsonb;
  v_target_results jsonb:='[]'::jsonb;
  v_target_states jsonb:='[]'::jsonb;
  v_roll_receipts jsonb:='[]'::jsonb;
  v_response jsonb;
  v_existing jsonb;
  v_permit_content text;
  v_now timestamptz:=clock_timestamp();
  v_target_count integer;
  v_minimum integer;
  v_maximum integer;
  v_area boolean;
  v_save_display text;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'S02_SPELL_AREA_SAVE_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL
     OR p_encounter_id IS NULL OR p_caster_member_id IS NULL
     OR p_operation_id IS NULL OR coalesce(p_request_digest,'') !~ '^sha256:[0-9a-f]{64}$'
     OR coalesce(p_spell_id,'') !~ '^[a-z0-9]+(?:_[a-z0-9]+)*$'
     OR coalesce(p_effect_id,'') !~ '^[a-z0-9_]{1,120}$'
     OR p_slot_level NOT BETWEEN 0 AND 9
     OR p_expected_revision IS NULL OR p_expected_revision<1
     OR p_expected_character_revision IS NULL OR p_expected_character_revision<1
     OR p_expected_turn_revision IS NULL OR p_expected_turn_revision<1
     OR coalesce(cardinality(p_target_actor_ids),0)<1
     OR cardinality(p_target_actor_ids)>100
     OR EXISTS(SELECT 1 FROM unnest(p_target_actor_ids) x(value)
       WHERE coalesce(length(value),0) NOT BETWEEN 1 AND 100)
     OR cardinality(p_target_actor_ids)<>(
       SELECT count(DISTINCT value) FROM unnest(p_target_actor_ids) x(value))
  THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_SAVE_INPUT_INVALID');
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_s02:spell-area-save:'||p_operation_id::text,0));
  SELECT * INTO v_room FROM public.dnd_rooms WHERE id=p_room_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_SAVE_ROOM_INVALID');
  END IF;

  -- The operation UUID is also the S-02 action UUID. This unique root receipt
  -- makes preflight retries reuse the same server dice instead of rerolling.
  SELECT * INTO v_parent FROM gm_s02.receipts
   WHERE room_id=p_room_id AND member_id=p_caster_member_id AND action_id=p_operation_id
   FOR UPDATE;
  IF FOUND THEN
    IF v_parent.result->>'request_digest' IS DISTINCT FROM p_request_digest
       OR v_parent.result->>'spell_id' IS DISTINCT FROM p_spell_id
       OR v_parent.result->>'effect_id' IS DISTINCT FROM p_effect_id
       OR v_parent.result->'target_actor_ids' IS DISTINCT FROM to_jsonb(p_target_actor_ids) THEN
      RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_SAVE_OPERATION_REUSE');
    END IF;
    RETURN v_parent.result;
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=p_room_id AND world_id=p_world_id AND campaign_id=p_campaign_id
     AND encounter_id=p_encounter_id AND status='active' FOR SHARE;
  IF NOT FOUND OR v_encounter.revision IS DISTINCT FROM p_expected_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_SAVE_ENCOUNTER_CHANGED');
  END IF;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id FOR SHARE;
  IF NOT FOUND OR v_turn.revision IS DISTINCT FROM p_expected_turn_revision
     OR v_turn.actor_id IS DISTINCT FROM p_caster_member_id::text
     OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM p_caster_member_id::text THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_SAVE_TURN_CHANGED');
  END IF;

  SELECT * INTO v_caster_player FROM public.dnd_players
   WHERE id=p_caster_member_id AND room_id=p_room_id AND role='player' FOR SHARE;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_caster_member_id FOR SHARE;
  SELECT * INTO v_caster FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_caster_member_id::text FOR SHARE;
  IF v_caster_player.id IS NULL OR v_binding.member_id IS NULL
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_binding.revision IS DISTINCT FROM p_expected_character_revision
     OR gm_s02.character_roll_signature(v_caster_player.character)
        IS DISTINCT FROM gm_s02.character_roll_signature(v_binding.approved_sheet)
     OR v_caster.actor_id IS NULL OR v_caster.actor_type<>'player'
     OR v_caster.source_revision IS DISTINCT FROM v_binding.revision
     OR v_caster.state_revision<1 THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_SAVE_CASTER_NOT_APPROVED');
  END IF;

  SELECT * INTO v_spell FROM gm_combat.spell_catalog_v1
   WHERE spell_id=p_spell_id AND status='verified' AND ruleset='dnd5e-2014' FOR SHARE;
  IF NOT FOUND OR v_spell.spell_level IS DISTINCT FROM p_slot_level
     OR jsonb_typeof(v_spell.effect_recipes) IS DISTINCT FROM 'array'
     OR jsonb_array_length(v_spell.effect_recipes)<>1 THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_SAVE_BASE_RECIPE_REQUIRED');
  END IF;
  SELECT value INTO v_effect FROM jsonb_array_elements(v_spell.effect_recipes)
   WHERE value->>'effect_id'=p_effect_id AND value->>'kind'='damage'
     AND value->'save' IS NOT NULL AND value->'save'<>'null'::jsonb;
  IF v_effect IS NULL OR v_effect->'trigger'->>'event_type'<>'spell_cast'
     OR coalesce(v_effect->'target'->>'entity_type','')<>'creature'
     OR coalesce(v_effect->'save'->>'damage_on_success','') NOT IN ('none','half','full')
     OR coalesce(v_effect->'save'->>'damage_on_failure','') NOT IN ('none','half','full')
     OR (v_effect->'damage'->'per_slot_level' IS NOT NULL
         AND v_effect->'damage'->'per_slot_level'<>'null'::jsonb)
  THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_SAVE_RECIPE_UNSUPPORTED');
  END IF;

  v_area:=v_effect->'target'->>'role'='all_eligible_creatures'
    AND jsonb_typeof(v_effect->'target'->'area')='object';
  IF NOT v_area THEN
    IF v_effect->'target'->>'role'<>'selected_target'
       OR v_effect->'target'->'count'->>'unit'<>'creatures'
       OR coalesce(v_effect->'target'->'count'->>'minimum','') !~ '^[1-9][0-9]?$'
       OR coalesce(v_effect->'target'->'count'->>'maximum','') !~ '^[2-9][0-9]?$'
    THEN
      RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_OR_MULTITARGET_RECIPE_REQUIRED');
    END IF;
    v_minimum:=(v_effect->'target'->'count'->>'minimum')::integer;
    v_maximum:=(v_effect->'target'->'count'->>'maximum')::integer;
    IF cardinality(p_target_actor_ids)<v_minimum OR cardinality(p_target_actor_ids)>v_maximum THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_MULTITARGET_COUNT_INVALID');
    END IF;
  END IF;

  v_caster_sheet:=v_binding.approved_sheet;
  IF coalesce(v_caster_sheet->>'level','') !~ '^[1-9][0-9]?$'
     OR jsonb_typeof(v_caster_sheet->'abilityScores') IS DISTINCT FROM 'object' THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_SNAPSHOT_INVALID');
  END IF;
  v_caster_level:=(v_caster_sheet->>'level')::integer;
  IF v_caster_level NOT BETWEEN 1 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_LEVEL_INVALID');
  END IF;
  v_spellcasting:=coalesce(v_caster_sheet->'spellcasting','{}'::jsonb);
  IF jsonb_typeof(v_spellcasting)<>'object' THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_SPELLCASTING_INVALID');
  END IF;
  v_class:=coalesce(v_caster_sheet->>'class',v_caster_sheet->>'className','');
  v_subclass:=lower(coalesce(v_caster_sheet->>'subclass',''));
  v_created_slots:=coalesce(v_spellcasting->'createdSlots','{}'::jsonb);
  v_used_slots:=coalesce(v_spellcasting->'usedSlots','{}'::jsonb);
  IF p_slot_level>0 THEN
    IF jsonb_typeof(v_created_slots)<>'object' OR jsonb_typeof(v_used_slots)<>'object'
       OR coalesce(v_used_slots->>p_slot_level::text,'0') !~ '^[0-9]{1,3}$' THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_SLOT_COUNTERS_INVALID');
    END IF;
    v_resources:=jsonb_build_object('kind',CASE WHEN lower(v_class) IN ('warlock','sehhar')
       THEN 'pact_magic' ELSE 'spell_slot' END,
       'slot_level',p_slot_level,
       'slot_total',gm_combat.spell_slot_total_v1(v_class,v_subclass,v_caster_level,p_slot_level,v_created_slots),
       'slot_used',coalesce((v_used_slots->>p_slot_level::text)::integer,0));
    IF (v_resources->>'slot_total')::integer<1
       OR (v_resources->>'slot_used')::integer>=(v_resources->>'slot_total')::integer THEN
      RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_NO_SLOT_AVAILABLE');
    END IF;
  ELSE
    v_resources:=jsonb_build_object('kind','cantrip','slot_level',0,'slot_total',0,'slot_used',0);
  END IF;

  v_class:=regexp_replace(translate(lower(v_class),'çğıöşü','cgiosu'),'[^a-z0-9]','','g');
  v_caster_ability:=gm_combat.normalize_ability_2014(coalesce(nullif(v_spellcasting->>'castingAbility',''),
    CASE v_class WHEN 'bard' THEN 'cha' WHEN 'cleric' THEN 'wis' WHEN 'druid' THEN 'wis'
      WHEN 'paladin' THEN 'cha' WHEN 'ranger' THEN 'wis' WHEN 'sorcerer' THEN 'cha'
      WHEN 'warlock' THEN 'cha' WHEN 'sehhar' THEN 'cha' WHEN 'wizard' THEN 'int'
      WHEN 'fighter' THEN CASE WHEN regexp_replace(lower(coalesce(v_caster_sheet->>'subclass','')),'[^a-z0-9]','','g')='eldritchknight' THEN 'int' END
      WHEN 'rogue' THEN CASE WHEN regexp_replace(lower(coalesce(v_caster_sheet->>'subclass','')),'[^a-z0-9]','','g')='arcanetrickster' THEN 'int' END
    END));
  v_ability_long:=CASE v_caster_ability WHEN 'str' THEN 'strength' WHEN 'dex' THEN 'dexterity'
    WHEN 'con' THEN 'constitution' WHEN 'int' THEN 'intelligence' WHEN 'wis' THEN 'wisdom'
    WHEN 'cha' THEN 'charisma' END;
  IF v_caster_ability IS NULL OR coalesce(v_caster_sheet->'abilityScores'->>v_caster_ability,
      v_caster_sheet->'abilityScores'->>v_ability_long,'') !~ '^[0-9]{1,2}$' THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_CASTER_ABILITY_UNAVAILABLE');
  END IF;
  v_caster_score:=coalesce(v_caster_sheet->'abilityScores'->>v_caster_ability,
    v_caster_sheet->'abilityScores'->>v_ability_long)::integer;
  IF v_caster_score NOT BETWEEN 3 AND 30 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_ABILITY_INVALID');
  END IF;
  v_caster_modifier:=floor((v_caster_score-10)::numeric/2)::integer;
  v_proficiency:=2+floor((v_caster_level-1)::numeric/4)::integer;
  v_save_ability:=gm_combat.normalize_ability_2014(v_effect->'save'->>'ability');
  IF v_save_ability IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_SAVE_ABILITY_INVALID');
  END IF;
  v_save_dc:=8+v_caster_modifier+v_proficiency;

  v_damage_formula:=v_effect->'damage'->>'dice';
  IF jsonb_typeof(v_effect->'damage'->'per_character_level')='array'
     AND jsonb_array_length(v_effect->'damage'->'per_character_level')>0 THEN
    SELECT value INTO v_scale FROM jsonb_array_elements(v_effect->'damage'->'per_character_level')
     WHERE coalesce(value->>'at_level','') ~ '^[0-9]+$'
       AND (value->>'at_level')::integer<=v_caster_level
     ORDER BY (value->>'at_level')::integer DESC LIMIT 1;
    IF v_scale IS NULL THEN
      RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_DAMAGE_SCALING_UNAVAILABLE');
    END IF;
    v_damage_formula:=v_scale->>'dice';
  END IF;
  v_formula_match:=regexp_match(v_damage_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');
  IF v_formula_match IS NULL THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_DAMAGE_FORMULA_UNSUPPORTED');
  END IF;
  v_damage_count:=v_formula_match[1]::integer;
  v_damage_sides:=v_formula_match[2]::integer;

  v_permit_content:=format('GM_SPELL_AREA_SAVE:%s:%s:%s:%s:%s:%s:%s:%s',
    p_operation_id,p_room_id,p_caster_member_id,p_encounter_id,p_spell_id,p_effect_id,
    p_request_digest,array_to_string(p_target_actor_ids,','));
  INSERT INTO gm_s02.permits(
    id,room_id,member_id,action_id,turn_no,ability,skill,mode,expires_at,content_hash,sheet_revision
  ) VALUES (
    v_permit_id,p_room_id,p_caster_member_id,p_operation_id,v_room.turn_no,v_save_ability,NULL,'normal',
    v_now+interval '5 minutes',
    encode(sha256(convert_to(trim(v_permit_content),'UTF8')),'hex'),v_binding.revision
  );
  INSERT INTO gm_s02.receipts(
    id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at
  ) VALUES (
    v_receipt_id,v_permit_id,p_room_id,p_caster_member_id,p_operation_id,v_room.turn_no,
    jsonb_build_object('roll_kind','spell_area_saving_throw','request_digest',p_request_digest),
    v_now+interval '1 year',v_now
  );

  -- Exactly one server damage roll is shared by the entire spell effect.
  FOR v_damage_index IN 1..v_damage_count LOOP
    v_damage_die:=1+floor(random()*v_damage_sides)::integer;
    v_damage_total:=v_damage_total+v_damage_die;
    v_damage_dice:=v_damage_dice||jsonb_build_array(v_damage_die);
  END LOOP;
  INSERT INTO gm_s02.spell_roll_receipts(
    receipt_id,parent_receipt_id,room_id,member_id,encounter_id,encounter_revision,
    sheet_revision,turn_no,spell_id,effect_id,kind,scope,target_actor_id,target_state_revision,
    caster_member_id,caster_sheet_revision,caster_state_revision,
    dice_expression,critical,total,dice
  ) VALUES (
    v_damage_receipt_id,v_receipt_id,p_room_id,p_caster_member_id,p_encounter_id,v_encounter.revision,
    v_binding.revision,v_room.turn_no,p_spell_id,p_effect_id,'damage','effect',
    'effect:'||p_effect_id,v_caster.state_revision,p_caster_member_id,v_binding.revision,
    v_caster.state_revision,v_damage_formula,false,v_damage_total,v_damage_dice
  );
  v_roll_receipts:=jsonb_build_array(jsonb_build_object(
    'receipt_id',v_damage_receipt_id,'effect_id',p_effect_id,'spell_id',p_spell_id,
    'kind','damage','scope','effect','target_id',NULL,
    'target_state_revision',v_caster.state_revision,
    'dice_expression',v_damage_formula,'critical',false,
    'total',v_damage_total,'dice',v_damage_dice
  ));

  FOR v_target_id IN SELECT value FROM unnest(p_target_actor_ids) x(value) ORDER BY array_position(p_target_actor_ids,value)
  LOOP
    SELECT * INTO v_target FROM gm_combat.combatant_states
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_target_id FOR SHARE;
    IF NOT FOUND OR v_target.actor_type NOT IN ('player','npc') OR v_target.source_revision<1
       OR v_target.state_revision<1 OR jsonb_typeof(v_target.ability_scores) IS DISTINCT FROM 'object' THEN
      RAISE EXCEPTION 'S02_SPELL_AREA_TARGET_NOT_VERIFIED:%',v_target_id;
    END IF;

    IF v_target.actor_type='player' THEN
      IF v_target_id !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' THEN
        RAISE EXCEPTION 'S02_SPELL_AREA_PLAYER_ID_INVALID:%',v_target_id;
      END IF;
      SELECT * INTO v_target_player FROM public.dnd_players
       WHERE id=v_target_id::uuid AND room_id=p_room_id AND role='player' FOR SHARE;
      SELECT * INTO v_target_binding FROM gm_s02.bindings
       WHERE room_id=p_room_id AND member_id=v_target_id::uuid FOR SHARE;
      IF v_target_player.id IS NULL OR v_target_binding.member_id IS NULL
         OR v_target_binding.approved_sheet IS NULL
         OR v_target_binding.revision IS DISTINCT FROM v_target_binding.approved_revision
         OR gm_s02.character_roll_signature(v_target_player.character)
            IS DISTINCT FROM gm_s02.character_roll_signature(v_target_binding.approved_sheet)
         OR v_target.source_revision IS DISTINCT FROM v_target_binding.revision THEN
        RAISE EXCEPTION 'S02_SPELL_AREA_PLAYER_APPROVAL_CHANGED:%',v_target_id;
      END IF;
      v_target_sheet:=v_target_binding.approved_sheet;
      v_target_sheet_revision:=v_target_binding.revision;
    ELSE
      SELECT * INTO v_npc FROM gm_combat.npc_combat_profiles
       WHERE room_id=p_room_id AND actor_id=v_target_id
         AND revision=v_target.source_revision AND approved_at IS NOT NULL FOR SHARE;
      IF NOT FOUND OR v_target.sheet_snapshot IS DISTINCT FROM v_npc.profile THEN
        RAISE EXCEPTION 'S02_SPELL_AREA_NPC_PROFILE_NOT_APPROVED:%',v_target_id;
      END IF;
      v_target_sheet:=coalesce(v_npc.profile->'statBlock','{}'::jsonb);
      v_target_sheet_revision:=v_npc.revision;
    END IF;

    v_ability_long:=CASE v_save_ability WHEN 'str' THEN 'strength' WHEN 'dex' THEN 'dexterity'
      WHEN 'con' THEN 'constitution' WHEN 'int' THEN 'intelligence' WHEN 'wis' THEN 'wisdom'
      WHEN 'cha' THEN 'charisma' END;
    v_ability_text:=coalesce(v_target_sheet->'abilityScores'->>v_save_ability,
      v_target_sheet->'abilityScores'->>v_ability_long,
      v_target.ability_scores->>v_save_ability,
      v_target.ability_scores->>v_ability_long);
    IF coalesce(v_ability_text,'') !~ '^[0-9]{1,2}$' THEN
      RAISE EXCEPTION 'S02_SPELL_AREA_TARGET_ABILITY_UNAVAILABLE:%',v_target_id;
    END IF;
    v_ability_score:=v_ability_text::integer;
    IF v_ability_score NOT BETWEEN 3 AND 30 THEN
      RAISE EXCEPTION 'S02_SPELL_AREA_TARGET_ABILITY_INVALID:%',v_target_id;
    END IF;
    v_ability_modifier:=floor((v_ability_score-10)::numeric/2)::integer;
    v_target_proficient:=false;
    IF v_target.actor_type='player' THEN
      v_target_level:=CASE WHEN coalesce(v_target_sheet->>'level','') ~ '^[1-9][0-9]?$'
        THEN (v_target_sheet->>'level')::integer ELSE 1 END;
      v_target_proficient:=gm_combat.has_saving_throw_proficiency_2014(v_target_sheet,v_save_ability);
      v_target_save_bonus:=v_ability_modifier
        + CASE WHEN v_target_proficient THEN 2+floor((v_target_level-1)::numeric/4)::integer ELSE 0 END
        + gm_combat.saving_throw_bonus_2014(v_target_sheet,v_save_ability);
    ELSE
      -- NPC profiles store their explicit final save bonuses in statBlock.savingThrowBonuses.
      -- Missing entries mean an unproficient ability check: ability modifier only, never guessed proficiency.
      v_target_save_bonus_text:=coalesce(
        v_target_sheet->'savingThrowBonuses'->>v_save_ability,
        v_target_sheet->'savingThrowBonuses'->>v_ability_long);
      IF v_target_save_bonus_text IS NOT NULL THEN
        IF v_target_save_bonus_text !~ '^-?[0-9]{1,2}$'
           OR v_target_save_bonus_text::integer NOT BETWEEN -5 AND 20 THEN
          RAISE EXCEPTION 'S02_SPELL_AREA_NPC_SAVE_BONUS_INVALID:%',v_target_id;
        END IF;
        v_target_save_bonus:=v_target_save_bonus_text::integer;
        v_target_proficient:=true;
      ELSE
        RAISE EXCEPTION 'S02_SPELL_AREA_NPC_SAVE_BONUS_REQUIRED:%',v_target_id;
      END IF;
    END IF;

    v_advantage:=v_save_ability IN ('str','dex') AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))='petrified');
    v_disadvantage:=v_save_ability='dex' AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))='restrained');
    v_target_auto_failure:=v_save_ability IN ('str','dex') AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('paralyzed','stunned','unconscious'));
    IF v_advantage AND v_disadvantage THEN
      v_advantage:=false; v_disadvantage:=false;
    END IF;
    v_target_natural_a:=1+floor(random()*20)::integer;
    v_target_natural_b:=NULL;
    v_roll_mode:='normal';
    IF v_advantage OR v_disadvantage THEN
      v_target_natural_b:=1+floor(random()*20)::integer;
      v_target_natural:=CASE WHEN v_advantage
        THEN greatest(v_target_natural_a,v_target_natural_b)
        ELSE least(v_target_natural_a,v_target_natural_b) END;
      v_target_dice:=jsonb_build_array(v_target_natural_a,v_target_natural_b);
      v_roll_mode:=CASE WHEN v_advantage THEN 'advantage' ELSE 'disadvantage' END;
    ELSE
      v_target_natural:=v_target_natural_a;
      v_target_dice:=jsonb_build_array(v_target_natural_a);
    END IF;
    v_target_total:=v_target_natural+v_target_save_bonus;
    v_target_success:=NOT v_target_auto_failure AND v_target_total>=v_save_dc;
    v_target_receipt_id:=gen_random_uuid();
    INSERT INTO gm_s02.spell_roll_receipts(
      receipt_id,parent_receipt_id,room_id,member_id,encounter_id,encounter_revision,
      sheet_revision,turn_no,spell_id,effect_id,kind,scope,target_actor_id,target_state_revision,
      caster_member_id,caster_sheet_revision,caster_state_revision,
      ability,save_dc,natural_roll,total,dice,success
    ) VALUES (
      v_target_receipt_id,v_receipt_id,p_room_id,p_caster_member_id,p_encounter_id,v_encounter.revision,
      v_target_sheet_revision,v_room.turn_no,p_spell_id,p_effect_id,'saving_throw','target',v_target_id,
      v_target.state_revision,p_caster_member_id,v_binding.revision,v_caster.state_revision,
      v_save_ability,v_save_dc,v_target_natural,v_target_total,v_target_dice,v_target_success
    );

    v_target_results:=v_target_results||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_target_receipt_id,'target_id',v_target_id,
      'target_state_revision',v_target.state_revision,'sheet_revision',v_target_sheet_revision,
      'ability',v_save_ability,'save_dc',v_save_dc,'natural',v_target_natural,
      'total',v_target_total,'success',v_target_success,'auto_failure',v_target_auto_failure,
      'proficient',v_target_proficient,'save_bonus',v_target_save_bonus,'dice',v_target_dice,'mode',v_roll_mode
    ));
    v_target_states:=v_target_states||jsonb_build_array(jsonb_build_object(
      'actor_id',v_target_id,'actor_type',v_target.actor_type,
      'armor_class',v_target.armor_class,'state_revision',v_target.state_revision,
      'source_revision',v_target.source_revision,'display_name',v_target.display_name
    ));
    v_roll_receipts:=v_roll_receipts||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_target_receipt_id,'effect_id',p_effect_id,'spell_id',p_spell_id,
      'kind','saving_throw','scope','target','target_id',v_target_id,
      'target_state_revision',v_target.state_revision,'sheet_revision',v_target_sheet_revision,
      'ability',v_save_ability,'dc',v_save_dc,'natural',v_target_natural,
      'total',v_target_total,'success',v_target_success,'auto_failure',v_target_auto_failure,
      'dice',v_target_dice,'mode',v_roll_mode
    ));
  END LOOP;

  v_response:=jsonb_build_object(
    'status','ready','receipt_id',v_receipt_id,'request_digest',p_request_digest,
    'roll_kind','spell_area_saving_throw','spell_id',p_spell_id,'effect_id',p_effect_id,
    'caster_member_id',p_caster_member_id,'caster_sheet_revision',v_binding.revision,
    'caster_state_revision',v_caster.state_revision,
    'encounter_id',p_encounter_id,'encounter_revision',v_encounter.revision,
    'target_actor_ids',to_jsonb(p_target_actor_ids),
    'catalog_row',to_jsonb(v_spell),'approved_sheet',v_binding.approved_sheet,
    'encounter',jsonb_build_object('encounter_id',v_encounter.encounter_id,
      'revision',v_encounter.revision,'initiative_state',v_encounter.initiative_state),
    'turn',jsonb_build_object('turn_id',v_turn.turn_id,'revision',v_turn.revision,
      'action_used',v_turn.action_used,'bonus_action_used',v_turn.bonus_action_used,
      'reaction_used',v_turn.reaction_used),
    'caster_state',jsonb_build_object('actor_id',v_caster.actor_id,'actor_type',v_caster.actor_type,
      'armor_class',v_caster.armor_class,'source_revision',v_caster.source_revision,
      'state_revision',v_caster.state_revision),
    'target_states',v_target_states,
    'resources',v_resources,
    'save_ability',v_save_ability,'save_dc',v_save_dc,
    'target_results',v_target_results,
    'damage_context',jsonb_build_object(
      'receipt_id',v_damage_receipt_id,'effect_id',p_effect_id,'spell_id',p_spell_id,
      'kind','damage','scope','effect','target_id',NULL,
      'target_state_revision',v_caster.state_revision,
      'dice_expression',v_damage_formula,'critical',false,
      'total',v_damage_total,'dice',v_damage_dice
    ),
    'roll_receipts',v_roll_receipts,
    'engine_context',jsonb_build_object('caster_level',v_caster_level,
      'character_revision',v_binding.revision,'turn_revision',v_turn.revision)
  );
  UPDATE gm_s02.receipts SET result=v_response WHERE id=v_receipt_id;
  RETURN v_response;
END;
$fn$;
ALTER FUNCTION public.s02_roll_gm_spell_area_save_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_roll_gm_spell_area_save_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_spell_area_save_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text) TO service_role;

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
  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
  LOOP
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


CREATE OR REPLACE FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_gm_user_id uuid,p_caster_member_id uuid,p_command_id uuid,p_operation_id uuid,p_request_id uuid,
  p_idempotency_key text,p_request_digest text,p_spell_id text,p_slot_level integer,
  p_components_validated boolean,p_target_actor_ids text[],p_s02_area_receipt_id uuid,p_effects jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_parent gm_s02.receipts%ROWTYPE;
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
     OR coalesce(cardinality(p_target_actor_ids),0)<1 OR cardinality(p_target_actor_ids)>100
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
  IF NOT FOUND OR v_spell.spell_level IS DISTINCT FROM p_slot_level
     OR jsonb_typeof(v_spell.effect_recipes) IS DISTINCT FROM 'array'
     OR jsonb_array_length(v_spell.effect_recipes)<>1 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_AREA_SAVE_CATALOG_RECIPE_INVALID');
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
         AND v_effect->'damage'->'per_slot_level'<>'null'::jsonb) THEN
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
    v_names:=array_append(v_names,format('%s: %s (%s; DC %s)',
      v_name,CASE WHEN v_save.success THEN 'başarılı' ELSE 'başarısız' END,
      v_save.total,v_save.save_dc));
  END LOOP;

  PERFORM set_config('gm_combat.save_receipt_validated','batch',true);
  v_result:=public.gm_v5_cast_spell_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
    p_expected_character_revision,p_expected_turn_revision,p_gm_user_id,
    p_caster_member_id,p_command_id,p_operation_id,p_request_id,p_idempotency_key,
    p_request_digest,p_spell_id,p_slot_level,p_components_validated,'[]'::jsonb,p_effects
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN RETURN v_result; END IF;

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

  v_message:='Alan büyüsü kurtulma atışları · '||array_to_string(v_names,' | ')
    ||' · Ortak hasar: '||v_damage.dice_expression||' = '||v_damage.total
    ||' '||coalesce(v_effect->'damage'->>'type','hasar')||'.';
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
NOTIFY pgrst,'reload schema';
COMMIT;
 THEN
   RETURN jsonb_build_object('status','rejected','error_code','S02_SCENE_AREA_TOKEN_INVALID',
     'actor_id',v_actor_id,'scene_revision',v_scene.revision);
  END IF;
  IF (v_distance->>'distance_cells')::integer<=p_radius_cells THEN
   v_target_ids:=array_append(v_target_ids,v_actor_id);
  END IF;
 END LOOP;
 RETURN jsonb_build_object('status','ready','scene_revision',v_scene.revision,'target_actor_ids',to_jsonb(v_target_ids),
  'target_selection','server_scene_authoritative','distance_rule','2014_grid_nearest_occupied_square');
END;
$function$;
ALTER FUNCTION gm_s02.scene_self_area_target_ids_2014(uuid,uuid,text,integer,boolean) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.scene_self_area_target_ids_2014(uuid,uuid,text,integer,boolean)
 FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_roll_gm_spell_area_save_v1(
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_caster_member_id uuid,p_spell_id text,p_slot_level integer,p_effect_id text,
  p_target_actor_ids text[],p_operation_id uuid,p_request_digest text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_spell gm_combat.spell_catalog_v1%ROWTYPE;
  v_effect jsonb;
  v_parent gm_s02.receipts%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_caster_player public.dnd_players%ROWTYPE;
  v_caster gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_target_player public.dnd_players%ROWTYPE;
  v_npc gm_combat.npc_combat_profiles%ROWTYPE;
  v_target_binding gm_s02.bindings%ROWTYPE;
  v_caster_sheet jsonb;
  v_target_sheet jsonb;
  v_spellcasting jsonb;
  v_created_slots jsonb;
  v_used_slots jsonb;
  v_resources jsonb;
  v_class text;
  v_subclass text;
  v_caster_level integer;
  v_caster_ability text;
  v_caster_score integer;
  v_caster_modifier integer;
  v_proficiency integer;
  v_save_ability text;
  v_save_dc integer;
  v_damage_formula text;
  v_scale jsonb;
  v_formula_match text[];
  v_damage_count integer;
  v_damage_sides integer;
  v_damage_die integer;
  v_damage_index integer;
  v_damage_total integer:=0;
  v_damage_dice jsonb:='[]'::jsonb;
  v_damage_receipt_id uuid:=gen_random_uuid();
  v_receipt_id uuid:=gen_random_uuid();
  v_permit_id uuid:=gen_random_uuid();
  v_target_receipt_id uuid;
  v_target_id text;
  v_target_sheet_revision bigint;
  v_target_level integer;
  v_ability_long text;
  v_ability_text text;
  v_ability_score integer;
  v_ability_modifier integer;
  v_target_proficient boolean;
  v_target_save_bonus integer;
  v_target_save_bonus_text text;
  v_target_natural_a integer;
  v_target_natural_b integer;
  v_target_natural integer;
  v_target_total integer;
  v_target_success boolean;
  v_target_auto_failure boolean;
  v_advantage boolean;
  v_disadvantage boolean;
  v_roll_mode text;
  v_target_dice jsonb;
  v_target_results jsonb:='[]'::jsonb;
  v_target_states jsonb:='[]'::jsonb;
  v_roll_receipts jsonb:='[]'::jsonb;
  v_response jsonb;
  v_existing jsonb;
  v_permit_content text;
  v_now timestamptz:=clock_timestamp();
  v_target_count integer;
  v_minimum integer;
  v_maximum integer;
  v_area boolean;
  v_save_display text;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'S02_SPELL_AREA_SAVE_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL
     OR p_encounter_id IS NULL OR p_caster_member_id IS NULL
     OR p_operation_id IS NULL OR coalesce(p_request_digest,'') !~ '^sha256:[0-9a-f]{64}$'
     OR coalesce(p_spell_id,'') !~ '^[a-z0-9]+(?:_[a-z0-9]+)*$'
     OR coalesce(p_effect_id,'') !~ '^[a-z0-9_]{1,120}$'
     OR p_slot_level NOT BETWEEN 0 AND 9
     OR p_expected_revision IS NULL OR p_expected_revision<1
     OR p_expected_character_revision IS NULL OR p_expected_character_revision<1
     OR p_expected_turn_revision IS NULL OR p_expected_turn_revision<1
     OR coalesce(cardinality(p_target_actor_ids),0)<1
     OR cardinality(p_target_actor_ids)>100
     OR EXISTS(SELECT 1 FROM unnest(p_target_actor_ids) x(value)
       WHERE coalesce(length(value),0) NOT BETWEEN 1 AND 100)
     OR cardinality(p_target_actor_ids)<>(
       SELECT count(DISTINCT value) FROM unnest(p_target_actor_ids) x(value))
  THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_SAVE_INPUT_INVALID');
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_s02:spell-area-save:'||p_operation_id::text,0));
  SELECT * INTO v_room FROM public.dnd_rooms WHERE id=p_room_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_SAVE_ROOM_INVALID');
  END IF;

  -- The operation UUID is also the S-02 action UUID. This unique root receipt
  -- makes preflight retries reuse the same server dice instead of rerolling.
  SELECT * INTO v_parent FROM gm_s02.receipts
   WHERE room_id=p_room_id AND member_id=p_caster_member_id AND action_id=p_operation_id
   FOR UPDATE;
  IF FOUND THEN
    IF v_parent.result->>'request_digest' IS DISTINCT FROM p_request_digest
       OR v_parent.result->>'spell_id' IS DISTINCT FROM p_spell_id
       OR v_parent.result->>'effect_id' IS DISTINCT FROM p_effect_id
       OR v_parent.result->'target_actor_ids' IS DISTINCT FROM to_jsonb(p_target_actor_ids) THEN
      RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_SAVE_OPERATION_REUSE');
    END IF;
    RETURN v_parent.result;
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=p_room_id AND world_id=p_world_id AND campaign_id=p_campaign_id
     AND encounter_id=p_encounter_id AND status='active' FOR SHARE;
  IF NOT FOUND OR v_encounter.revision IS DISTINCT FROM p_expected_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_SAVE_ENCOUNTER_CHANGED');
  END IF;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id FOR SHARE;
  IF NOT FOUND OR v_turn.revision IS DISTINCT FROM p_expected_turn_revision
     OR v_turn.actor_id IS DISTINCT FROM p_caster_member_id::text
     OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM p_caster_member_id::text THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_SAVE_TURN_CHANGED');
  END IF;

  SELECT * INTO v_caster_player FROM public.dnd_players
   WHERE id=p_caster_member_id AND room_id=p_room_id AND role='player' FOR SHARE;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_caster_member_id FOR SHARE;
  SELECT * INTO v_caster FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_caster_member_id::text FOR SHARE;
  IF v_caster_player.id IS NULL OR v_binding.member_id IS NULL
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_binding.revision IS DISTINCT FROM p_expected_character_revision
     OR gm_s02.character_roll_signature(v_caster_player.character)
        IS DISTINCT FROM gm_s02.character_roll_signature(v_binding.approved_sheet)
     OR v_caster.actor_id IS NULL OR v_caster.actor_type<>'player'
     OR v_caster.source_revision IS DISTINCT FROM v_binding.revision
     OR v_caster.state_revision<1 THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_SAVE_CASTER_NOT_APPROVED');
  END IF;

  SELECT * INTO v_spell FROM gm_combat.spell_catalog_v1
   WHERE spell_id=p_spell_id AND status='verified' AND ruleset='dnd5e-2014' FOR SHARE;
  IF NOT FOUND OR v_spell.spell_level IS DISTINCT FROM p_slot_level
     OR jsonb_typeof(v_spell.effect_recipes) IS DISTINCT FROM 'array'
     OR jsonb_array_length(v_spell.effect_recipes)<>1 THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_SAVE_BASE_RECIPE_REQUIRED');
  END IF;
  SELECT value INTO v_effect FROM jsonb_array_elements(v_spell.effect_recipes)
   WHERE value->>'effect_id'=p_effect_id AND value->>'kind'='damage'
     AND value->'save' IS NOT NULL AND value->'save'<>'null'::jsonb;
  IF v_effect IS NULL OR v_effect->'trigger'->>'event_type'<>'spell_cast'
     OR coalesce(v_effect->'target'->>'entity_type','')<>'creature'
     OR coalesce(v_effect->'save'->>'damage_on_success','') NOT IN ('none','half','full')
     OR coalesce(v_effect->'save'->>'damage_on_failure','') NOT IN ('none','half','full')
     OR (v_effect->'damage'->'per_slot_level' IS NOT NULL
         AND v_effect->'damage'->'per_slot_level'<>'null'::jsonb)
  THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_SAVE_RECIPE_UNSUPPORTED');
  END IF;

  v_area:=v_effect->'target'->>'role'='all_eligible_creatures'
    AND jsonb_typeof(v_effect->'target'->'area')='object';
  IF NOT v_area THEN
    IF v_effect->'target'->>'role'<>'selected_target'
       OR v_effect->'target'->'count'->>'unit'<>'creatures'
       OR coalesce(v_effect->'target'->'count'->>'minimum','') !~ '^[1-9][0-9]?$'
       OR coalesce(v_effect->'target'->'count'->>'maximum','') !~ '^[2-9][0-9]?$'
    THEN
      RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_OR_MULTITARGET_RECIPE_REQUIRED');
    END IF;
    v_minimum:=(v_effect->'target'->'count'->>'minimum')::integer;
    v_maximum:=(v_effect->'target'->'count'->>'maximum')::integer;
    IF cardinality(p_target_actor_ids)<v_minimum OR cardinality(p_target_actor_ids)>v_maximum THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_MULTITARGET_COUNT_INVALID');
    END IF;
  END IF;

  v_caster_sheet:=v_binding.approved_sheet;
  IF coalesce(v_caster_sheet->>'level','') !~ '^[1-9][0-9]?$'
     OR jsonb_typeof(v_caster_sheet->'abilityScores') IS DISTINCT FROM 'object' THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_SNAPSHOT_INVALID');
  END IF;
  v_caster_level:=(v_caster_sheet->>'level')::integer;
  IF v_caster_level NOT BETWEEN 1 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_LEVEL_INVALID');
  END IF;
  v_spellcasting:=coalesce(v_caster_sheet->'spellcasting','{}'::jsonb);
  IF jsonb_typeof(v_spellcasting)<>'object' THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_SPELLCASTING_INVALID');
  END IF;
  v_class:=coalesce(v_caster_sheet->>'class',v_caster_sheet->>'className','');
  v_subclass:=lower(coalesce(v_caster_sheet->>'subclass',''));
  v_created_slots:=coalesce(v_spellcasting->'createdSlots','{}'::jsonb);
  v_used_slots:=coalesce(v_spellcasting->'usedSlots','{}'::jsonb);
  IF p_slot_level>0 THEN
    IF jsonb_typeof(v_created_slots)<>'object' OR jsonb_typeof(v_used_slots)<>'object'
       OR coalesce(v_used_slots->>p_slot_level::text,'0') !~ '^[0-9]{1,3}$' THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_SLOT_COUNTERS_INVALID');
    END IF;
    v_resources:=jsonb_build_object('kind',CASE WHEN lower(v_class) IN ('warlock','sehhar')
       THEN 'pact_magic' ELSE 'spell_slot' END,
       'slot_level',p_slot_level,
       'slot_total',gm_combat.spell_slot_total_v1(v_class,v_subclass,v_caster_level,p_slot_level,v_created_slots),
       'slot_used',coalesce((v_used_slots->>p_slot_level::text)::integer,0));
    IF (v_resources->>'slot_total')::integer<1
       OR (v_resources->>'slot_used')::integer>=(v_resources->>'slot_total')::integer THEN
      RETURN jsonb_build_object('status','conflict','error_code','S02_SPELL_AREA_NO_SLOT_AVAILABLE');
    END IF;
  ELSE
    v_resources:=jsonb_build_object('kind','cantrip','slot_level',0,'slot_total',0,'slot_used',0);
  END IF;

  v_class:=regexp_replace(translate(lower(v_class),'çğıöşü','cgiosu'),'[^a-z0-9]','','g');
  v_caster_ability:=gm_combat.normalize_ability_2014(coalesce(nullif(v_spellcasting->>'castingAbility',''),
    CASE v_class WHEN 'bard' THEN 'cha' WHEN 'cleric' THEN 'wis' WHEN 'druid' THEN 'wis'
      WHEN 'paladin' THEN 'cha' WHEN 'ranger' THEN 'wis' WHEN 'sorcerer' THEN 'cha'
      WHEN 'warlock' THEN 'cha' WHEN 'sehhar' THEN 'cha' WHEN 'wizard' THEN 'int'
      WHEN 'fighter' THEN CASE WHEN regexp_replace(lower(coalesce(v_caster_sheet->>'subclass','')),'[^a-z0-9]','','g')='eldritchknight' THEN 'int' END
      WHEN 'rogue' THEN CASE WHEN regexp_replace(lower(coalesce(v_caster_sheet->>'subclass','')),'[^a-z0-9]','','g')='arcanetrickster' THEN 'int' END
    END));
  v_ability_long:=CASE v_caster_ability WHEN 'str' THEN 'strength' WHEN 'dex' THEN 'dexterity'
    WHEN 'con' THEN 'constitution' WHEN 'int' THEN 'intelligence' WHEN 'wis' THEN 'wisdom'
    WHEN 'cha' THEN 'charisma' END;
  IF v_caster_ability IS NULL OR coalesce(v_caster_sheet->'abilityScores'->>v_caster_ability,
      v_caster_sheet->'abilityScores'->>v_ability_long,'') !~ '^[0-9]{1,2}$' THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_CASTER_ABILITY_UNAVAILABLE');
  END IF;
  v_caster_score:=coalesce(v_caster_sheet->'abilityScores'->>v_caster_ability,
    v_caster_sheet->'abilityScores'->>v_ability_long)::integer;
  IF v_caster_score NOT BETWEEN 3 AND 30 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CASTER_ABILITY_INVALID');
  END IF;
  v_caster_modifier:=floor((v_caster_score-10)::numeric/2)::integer;
  v_proficiency:=2+floor((v_caster_level-1)::numeric/4)::integer;
  v_save_ability:=gm_combat.normalize_ability_2014(v_effect->'save'->>'ability');
  IF v_save_ability IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_SAVE_ABILITY_INVALID');
  END IF;
  v_save_dc:=8+v_caster_modifier+v_proficiency;

  v_damage_formula:=v_effect->'damage'->>'dice';
  IF jsonb_typeof(v_effect->'damage'->'per_character_level')='array'
     AND jsonb_array_length(v_effect->'damage'->'per_character_level')>0 THEN
    SELECT value INTO v_scale FROM jsonb_array_elements(v_effect->'damage'->'per_character_level')
     WHERE coalesce(value->>'at_level','') ~ '^[0-9]+$'
       AND (value->>'at_level')::integer<=v_caster_level
     ORDER BY (value->>'at_level')::integer DESC LIMIT 1;
    IF v_scale IS NULL THEN
      RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_DAMAGE_SCALING_UNAVAILABLE');
    END IF;
    v_damage_formula:=v_scale->>'dice';
  END IF;
  v_formula_match:=regexp_match(v_damage_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');
  IF v_formula_match IS NULL THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_DAMAGE_FORMULA_UNSUPPORTED');
  END IF;
  v_damage_count:=v_formula_match[1]::integer;
  v_damage_sides:=v_formula_match[2]::integer;

  v_permit_content:=format('GM_SPELL_AREA_SAVE:%s:%s:%s:%s:%s:%s:%s:%s',
    p_operation_id,p_room_id,p_caster_member_id,p_encounter_id,p_spell_id,p_effect_id,
    p_request_digest,array_to_string(p_target_actor_ids,','));
  INSERT INTO gm_s02.permits(
    id,room_id,member_id,action_id,turn_no,ability,skill,mode,expires_at,content_hash,sheet_revision
  ) VALUES (
    v_permit_id,p_room_id,p_caster_member_id,p_operation_id,v_room.turn_no,v_save_ability,NULL,'normal',
    v_now+interval '5 minutes',
    encode(sha256(convert_to(trim(v_permit_content),'UTF8')),'hex'),v_binding.revision
  );
  INSERT INTO gm_s02.receipts(
    id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at
  ) VALUES (
    v_receipt_id,v_permit_id,p_room_id,p_caster_member_id,p_operation_id,v_room.turn_no,
    jsonb_build_object('roll_kind','spell_area_saving_throw','request_digest',p_request_digest),
    v_now+interval '1 year',v_now
  );

  -- Exactly one server damage roll is shared by the entire spell effect.
  FOR v_damage_index IN 1..v_damage_count LOOP
    v_damage_die:=1+floor(random()*v_damage_sides)::integer;
    v_damage_total:=v_damage_total+v_damage_die;
    v_damage_dice:=v_damage_dice||jsonb_build_array(v_damage_die);
  END LOOP;
  INSERT INTO gm_s02.spell_roll_receipts(
    receipt_id,parent_receipt_id,room_id,member_id,encounter_id,encounter_revision,
    sheet_revision,turn_no,spell_id,effect_id,kind,scope,target_actor_id,target_state_revision,
    caster_member_id,caster_sheet_revision,caster_state_revision,
    dice_expression,critical,total,dice
  ) VALUES (
    v_damage_receipt_id,v_receipt_id,p_room_id,p_caster_member_id,p_encounter_id,v_encounter.revision,
    v_binding.revision,v_room.turn_no,p_spell_id,p_effect_id,'damage','effect',
    'effect:'||p_effect_id,v_caster.state_revision,p_caster_member_id,v_binding.revision,
    v_caster.state_revision,v_damage_formula,false,v_damage_total,v_damage_dice
  );
  v_roll_receipts:=jsonb_build_array(jsonb_build_object(
    'receipt_id',v_damage_receipt_id,'effect_id',p_effect_id,'spell_id',p_spell_id,
    'kind','damage','scope','effect','target_id',NULL,
    'target_state_revision',v_caster.state_revision,
    'dice_expression',v_damage_formula,'critical',false,
    'total',v_damage_total,'dice',v_damage_dice
  ));

  FOR v_target_id IN SELECT value FROM unnest(p_target_actor_ids) x(value) ORDER BY array_position(p_target_actor_ids,value)
  LOOP
    SELECT * INTO v_target FROM gm_combat.combatant_states
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_target_id FOR SHARE;
    IF NOT FOUND OR v_target.actor_type NOT IN ('player','npc') OR v_target.source_revision<1
       OR v_target.state_revision<1 OR jsonb_typeof(v_target.ability_scores) IS DISTINCT FROM 'object' THEN
      RAISE EXCEPTION 'S02_SPELL_AREA_TARGET_NOT_VERIFIED:%',v_target_id;
    END IF;

    IF v_target.actor_type='player' THEN
      IF v_target_id !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' THEN
        RAISE EXCEPTION 'S02_SPELL_AREA_PLAYER_ID_INVALID:%',v_target_id;
      END IF;
      SELECT * INTO v_target_player FROM public.dnd_players
       WHERE id=v_target_id::uuid AND room_id=p_room_id AND role='player' FOR SHARE;
      SELECT * INTO v_target_binding FROM gm_s02.bindings
       WHERE room_id=p_room_id AND member_id=v_target_id::uuid FOR SHARE;
      IF v_target_player.id IS NULL OR v_target_binding.member_id IS NULL
         OR v_target_binding.approved_sheet IS NULL
         OR v_target_binding.revision IS DISTINCT FROM v_target_binding.approved_revision
         OR gm_s02.character_roll_signature(v_target_player.character)
            IS DISTINCT FROM gm_s02.character_roll_signature(v_target_binding.approved_sheet)
         OR v_target.source_revision IS DISTINCT FROM v_target_binding.revision THEN
        RAISE EXCEPTION 'S02_SPELL_AREA_PLAYER_APPROVAL_CHANGED:%',v_target_id;
      END IF;
      v_target_sheet:=v_target_binding.approved_sheet;
      v_target_sheet_revision:=v_target_binding.revision;
    ELSE
      SELECT * INTO v_npc FROM gm_combat.npc_combat_profiles
       WHERE room_id=p_room_id AND actor_id=v_target_id
         AND revision=v_target.source_revision AND approved_at IS NOT NULL FOR SHARE;
      IF NOT FOUND OR v_target.sheet_snapshot IS DISTINCT FROM v_npc.profile THEN
        RAISE EXCEPTION 'S02_SPELL_AREA_NPC_PROFILE_NOT_APPROVED:%',v_target_id;
      END IF;
      v_target_sheet:=coalesce(v_npc.profile->'statBlock','{}'::jsonb);
      v_target_sheet_revision:=v_npc.revision;
    END IF;

    v_ability_long:=CASE v_save_ability WHEN 'str' THEN 'strength' WHEN 'dex' THEN 'dexterity'
      WHEN 'con' THEN 'constitution' WHEN 'int' THEN 'intelligence' WHEN 'wis' THEN 'wisdom'
      WHEN 'cha' THEN 'charisma' END;
    v_ability_text:=coalesce(v_target_sheet->'abilityScores'->>v_save_ability,
      v_target_sheet->'abilityScores'->>v_ability_long,
      v_target.ability_scores->>v_save_ability,
      v_target.ability_scores->>v_ability_long);
    IF coalesce(v_ability_text,'') !~ '^[0-9]{1,2}$' THEN
      RAISE EXCEPTION 'S02_SPELL_AREA_TARGET_ABILITY_UNAVAILABLE:%',v_target_id;
    END IF;
    v_ability_score:=v_ability_text::integer;
    IF v_ability_score NOT BETWEEN 3 AND 30 THEN
      RAISE EXCEPTION 'S02_SPELL_AREA_TARGET_ABILITY_INVALID:%',v_target_id;
    END IF;
    v_ability_modifier:=floor((v_ability_score-10)::numeric/2)::integer;
    v_target_proficient:=false;
    IF v_target.actor_type='player' THEN
      v_target_level:=CASE WHEN coalesce(v_target_sheet->>'level','') ~ '^[1-9][0-9]?$'
        THEN (v_target_sheet->>'level')::integer ELSE 1 END;
      v_target_proficient:=gm_combat.has_saving_throw_proficiency_2014(v_target_sheet,v_save_ability);
      v_target_save_bonus:=v_ability_modifier
        + CASE WHEN v_target_proficient THEN 2+floor((v_target_level-1)::numeric/4)::integer ELSE 0 END
        + gm_combat.saving_throw_bonus_2014(v_target_sheet,v_save_ability);
    ELSE
      -- NPC profiles store their explicit final save bonuses in statBlock.savingThrowBonuses.
      -- Missing entries mean an unproficient ability check: ability modifier only, never guessed proficiency.
      v_target_save_bonus_text:=coalesce(
        v_target_sheet->'savingThrowBonuses'->>v_save_ability,
        v_target_sheet->'savingThrowBonuses'->>v_ability_long);
      IF v_target_save_bonus_text IS NOT NULL THEN
        IF v_target_save_bonus_text !~ '^-?[0-9]{1,2}$'
           OR v_target_save_bonus_text::integer NOT BETWEEN -5 AND 20 THEN
          RAISE EXCEPTION 'S02_SPELL_AREA_NPC_SAVE_BONUS_INVALID:%',v_target_id;
        END IF;
        v_target_save_bonus:=v_target_save_bonus_text::integer;
        v_target_proficient:=true;
      ELSE
        RAISE EXCEPTION 'S02_SPELL_AREA_NPC_SAVE_BONUS_REQUIRED:%',v_target_id;
      END IF;
    END IF;

    v_advantage:=v_save_ability IN ('str','dex') AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))='petrified');
    v_disadvantage:=v_save_ability='dex' AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))='restrained');
    v_target_auto_failure:=v_save_ability IN ('str','dex') AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('paralyzed','stunned','unconscious'));
    IF v_advantage AND v_disadvantage THEN
      v_advantage:=false; v_disadvantage:=false;
    END IF;
    v_target_natural_a:=1+floor(random()*20)::integer;
    v_target_natural_b:=NULL;
    v_roll_mode:='normal';
    IF v_advantage OR v_disadvantage THEN
      v_target_natural_b:=1+floor(random()*20)::integer;
      v_target_natural:=CASE WHEN v_advantage
        THEN greatest(v_target_natural_a,v_target_natural_b)
        ELSE least(v_target_natural_a,v_target_natural_b) END;
      v_target_dice:=jsonb_build_array(v_target_natural_a,v_target_natural_b);
      v_roll_mode:=CASE WHEN v_advantage THEN 'advantage' ELSE 'disadvantage' END;
    ELSE
      v_target_natural:=v_target_natural_a;
      v_target_dice:=jsonb_build_array(v_target_natural_a);
    END IF;
    v_target_total:=v_target_natural+v_target_save_bonus;
    v_target_success:=NOT v_target_auto_failure AND v_target_total>=v_save_dc;
    v_target_receipt_id:=gen_random_uuid();
    INSERT INTO gm_s02.spell_roll_receipts(
      receipt_id,parent_receipt_id,room_id,member_id,encounter_id,encounter_revision,
      sheet_revision,turn_no,spell_id,effect_id,kind,scope,target_actor_id,target_state_revision,
      caster_member_id,caster_sheet_revision,caster_state_revision,
      ability,save_dc,natural_roll,total,dice,success
    ) VALUES (
      v_target_receipt_id,v_receipt_id,p_room_id,p_caster_member_id,p_encounter_id,v_encounter.revision,
      v_target_sheet_revision,v_room.turn_no,p_spell_id,p_effect_id,'saving_throw','target',v_target_id,
      v_target.state_revision,p_caster_member_id,v_binding.revision,v_caster.state_revision,
      v_save_ability,v_save_dc,v_target_natural,v_target_total,v_target_dice,v_target_success
    );

    v_target_results:=v_target_results||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_target_receipt_id,'target_id',v_target_id,
      'target_state_revision',v_target.state_revision,'sheet_revision',v_target_sheet_revision,
      'ability',v_save_ability,'save_dc',v_save_dc,'natural',v_target_natural,
      'total',v_target_total,'success',v_target_success,'auto_failure',v_target_auto_failure,
      'proficient',v_target_proficient,'save_bonus',v_target_save_bonus,'dice',v_target_dice,'mode',v_roll_mode
    ));
    v_target_states:=v_target_states||jsonb_build_array(jsonb_build_object(
      'actor_id',v_target_id,'actor_type',v_target.actor_type,
      'armor_class',v_target.armor_class,'state_revision',v_target.state_revision,
      'source_revision',v_target.source_revision,'display_name',v_target.display_name
    ));
    v_roll_receipts:=v_roll_receipts||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_target_receipt_id,'effect_id',p_effect_id,'spell_id',p_spell_id,
      'kind','saving_throw','scope','target','target_id',v_target_id,
      'target_state_revision',v_target.state_revision,'sheet_revision',v_target_sheet_revision,
      'ability',v_save_ability,'dc',v_save_dc,'natural',v_target_natural,
      'total',v_target_total,'success',v_target_success,'auto_failure',v_target_auto_failure,
      'dice',v_target_dice,'mode',v_roll_mode
    ));
  END LOOP;

  v_response:=jsonb_build_object(
    'status','ready','receipt_id',v_receipt_id,'request_digest',p_request_digest,
    'roll_kind','spell_area_saving_throw','spell_id',p_spell_id,'effect_id',p_effect_id,
    'caster_member_id',p_caster_member_id,'caster_sheet_revision',v_binding.revision,
    'caster_state_revision',v_caster.state_revision,
    'encounter_id',p_encounter_id,'encounter_revision',v_encounter.revision,
    'target_actor_ids',to_jsonb(p_target_actor_ids),
    'catalog_row',to_jsonb(v_spell),'approved_sheet',v_binding.approved_sheet,
    'encounter',jsonb_build_object('encounter_id',v_encounter.encounter_id,
      'revision',v_encounter.revision,'initiative_state',v_encounter.initiative_state),
    'turn',jsonb_build_object('turn_id',v_turn.turn_id,'revision',v_turn.revision,
      'action_used',v_turn.action_used,'bonus_action_used',v_turn.bonus_action_used,
      'reaction_used',v_turn.reaction_used),
    'caster_state',jsonb_build_object('actor_id',v_caster.actor_id,'actor_type',v_caster.actor_type,
      'armor_class',v_caster.armor_class,'source_revision',v_caster.source_revision,
      'state_revision',v_caster.state_revision),
    'target_states',v_target_states,
    'resources',v_resources,
    'save_ability',v_save_ability,'save_dc',v_save_dc,
    'target_results',v_target_results,
    'damage_context',jsonb_build_object(
      'receipt_id',v_damage_receipt_id,'effect_id',p_effect_id,'spell_id',p_spell_id,
      'kind','damage','scope','effect','target_id',NULL,
      'target_state_revision',v_caster.state_revision,
      'dice_expression',v_damage_formula,'critical',false,
      'total',v_damage_total,'dice',v_damage_dice
    ),
    'roll_receipts',v_roll_receipts,
    'engine_context',jsonb_build_object('caster_level',v_caster_level,
      'character_revision',v_binding.revision,'turn_revision',v_turn.revision)
  );
  UPDATE gm_s02.receipts SET result=v_response WHERE id=v_receipt_id;
  RETURN v_response;
END;
$fn$;
ALTER FUNCTION public.s02_roll_gm_spell_area_save_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_roll_gm_spell_area_save_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_spell_area_save_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text) TO service_role;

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
  FOR v_recipe IN SELECT value FROM jsonb_array_elements(v_spell.effect_recipes)
  LOOP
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


CREATE OR REPLACE FUNCTION public.gm_v5_cast_spell_area_save_owner_v1(
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_gm_user_id uuid,p_caster_member_id uuid,p_command_id uuid,p_operation_id uuid,p_request_id uuid,
  p_idempotency_key text,p_request_digest text,p_spell_id text,p_slot_level integer,
  p_components_validated boolean,p_target_actor_ids text[],p_s02_area_receipt_id uuid,p_effects jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_parent gm_s02.receipts%ROWTYPE;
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
     OR coalesce(cardinality(p_target_actor_ids),0)<1 OR cardinality(p_target_actor_ids)>100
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
  IF NOT FOUND OR v_spell.spell_level IS DISTINCT FROM p_slot_level
     OR jsonb_typeof(v_spell.effect_recipes) IS DISTINCT FROM 'array'
     OR jsonb_array_length(v_spell.effect_recipes)<>1 THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','unsupported',
      'error_code','SPELL_AREA_SAVE_CATALOG_RECIPE_INVALID');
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
         AND v_effect->'damage'->'per_slot_level'<>'null'::jsonb) THEN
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
    v_names:=array_append(v_names,format('%s: %s (%s; DC %s)',
      v_name,CASE WHEN v_save.success THEN 'başarılı' ELSE 'başarısız' END,
      v_save.total,v_save.save_dc));
  END LOOP;

  PERFORM set_config('gm_combat.save_receipt_validated','batch',true);
  v_result:=public.gm_v5_cast_spell_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
    p_expected_character_revision,p_expected_turn_revision,p_gm_user_id,
    p_caster_member_id,p_command_id,p_operation_id,p_request_id,p_idempotency_key,
    p_request_digest,p_spell_id,p_slot_level,p_components_validated,'[]'::jsonb,p_effects
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN RETURN v_result; END IF;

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

  v_message:='Alan büyüsü kurtulma atışları · '||array_to_string(v_names,' | ')
    ||' · Ortak hasar: '||v_damage.dice_expression||' = '||v_damage.total
    ||' '||coalesce(v_effect->'damage'->>'type','hasar')||'.';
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
NOTIFY pgrst,'reload schema';
COMMIT;
