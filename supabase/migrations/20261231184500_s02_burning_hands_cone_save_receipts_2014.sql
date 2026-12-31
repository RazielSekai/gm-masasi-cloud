-- Extend the signed area-saving-throw receipt to explicit cone geometry and Burning Hands' object effect.
BEGIN;

DROP FUNCTION public.s02_roll_gm_spell_area_save_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text);

CREATE FUNCTION public.s02_roll_gm_spell_area_save_v1(
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_expected_scene_revision bigint,p_caster_member_id uuid,p_spell_id text,p_slot_level integer,p_effect_id text,
  p_target_actor_ids text[],p_operation_id uuid,p_request_digest text,
  p_area_direction text DEFAULT NULL,p_area_origin_x integer DEFAULT NULL,p_area_origin_y integer DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_scene,gm_combat,gm_s02
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_scene_targets jsonb;
  v_object_targets jsonb;
  v_derived_target_ids text[];
  v_derived_object_ids text[]:=ARRAY[]::text[];
  v_area_direction text;
  v_area_shape text;
  v_area_origin_x integer;
  v_area_origin_y integer;
  v_area_length_cells integer;
  v_slot_scale jsonb;
  v_base_match text[];
  v_slot_match text[];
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
     OR (coalesce(cardinality(p_target_actor_ids),0)<1 AND p_spell_id<>'burning_hands')
     OR coalesce(cardinality(p_target_actor_ids),0)>100
     OR (p_spell_id='burning_hands' AND (
          p_area_direction NOT IN ('north','north_east','east','south_east','south','south_west','west','north_west')
          OR p_area_origin_x IS NULL OR p_area_origin_y IS NULL))
     OR (p_spell_id<>'burning_hands' AND (
          p_area_direction IS NOT NULL OR p_area_origin_x IS NOT NULL OR p_area_origin_y IS NOT NULL))
     OR EXISTS(SELECT 1 FROM unnest(p_target_actor_ids) x(value)
       WHERE coalesce(length(value),0) NOT BETWEEN 1 AND 100)
     OR cardinality(p_target_actor_ids)<>(
       SELECT count(DISTINCT value) FROM unnest(p_target_actor_ids) x(value))
  THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_SAVE_INPUT_INVALID');
  END IF;

  SELECT coalesce(array_agg(value ORDER BY value),ARRAY[]::text[]) INTO v_target_actor_ids FROM unnest(p_target_actor_ids) x(value);
  v_area_direction:=p_area_direction;
  v_area_origin_x:=p_area_origin_x;
  v_area_origin_y:=p_area_origin_y;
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
  IF NOT FOUND OR v_spell.spell_level>p_slot_level
     OR p_slot_level>9
     OR jsonb_typeof(v_spell.effect_recipes) IS DISTINCT FROM 'array'
     OR (p_spell_id='burning_hands' AND jsonb_array_length(v_spell.effect_recipes)<>2)
     OR (p_spell_id<>'burning_hands' AND jsonb_array_length(v_spell.effect_recipes)<>1) THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_SAVE_BASE_RECIPE_REQUIRED');
  END IF;
  IF p_spell_id='burning_hands' AND NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
    WHERE recipe.value->>'effect_id'='burning_hands_ignite_flammable_objects'
      AND recipe.value->>'kind'='object_ignition'
      AND recipe.value->'target'->>'entity_type'='object'
      AND recipe.value->'target'->>'role'='affected_object'
      AND recipe.value->'target'->'area'->>'kind'='self'
      AND recipe.value->'target'->'area'->>'shape'='cone'
      AND recipe.value->'target'->'area'->'area_size'->>'length'='15'
      AND recipe.value->'details'->>'excludes_worn_objects'='true'
      AND recipe.value->'details'->>'excludes_carried_objects'='true'
      AND recipe.value->'details'->>'ignites_flammable_objects'='true'
      AND recipe.value->'trigger'->>'event_type'='spell_cast'
      AND recipe.value->'trigger'->>'actor_role'='caster'
  ) THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_BURNING_HANDS_OBJECT_RECIPE_INVALID');
  END IF;
  SELECT value INTO v_effect FROM jsonb_array_elements(v_spell.effect_recipes)
   WHERE value->>'effect_id'=p_effect_id AND value->>'kind'='damage'
     AND value->'save' IS NOT NULL AND value->'save'<>'null'::jsonb;
  IF v_effect IS NULL OR v_effect->'trigger'->>'event_type'<>'spell_cast'
     OR coalesce(v_effect->'target'->>'entity_type','')<>'creature'
     OR coalesce(v_effect->'save'->>'damage_on_success','') NOT IN ('none','half','full')
     OR coalesce(v_effect->'save'->>'damage_on_failure','') NOT IN ('none','half','full')
     OR ((v_effect->'damage'->'per_slot_level' IS NOT NULL
          AND v_effect->'damage'->'per_slot_level'<>'null'::jsonb)
         AND p_spell_id<>'burning_hands')
  THEN
    RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_SAVE_RECIPE_UNSUPPORTED');
  END IF;

  v_area:=v_effect->'target'->>'role'='all_eligible_creatures'
    AND jsonb_typeof(v_effect->'target'->'area')='object';
  IF v_area THEN
    v_area_radius_feet:=NULL;
    v_area_shape:=coalesce(v_effect->'target'->'area'->>'shape','');
    v_area_exclude_caster:=coalesce((v_effect->'details'->>'caster_excluded')::boolean,false);

    IF p_spell_id='burning_hands' THEN
      IF v_area_shape<>'cone'
         OR v_effect->'target'->'area'->>'kind'<>'self'
         OR v_effect->'target'->'area'->'area_size'->>'unit'<>'feet'
         OR v_effect->'target'->'area'->'area_size'->>'length'<>'15'
         OR coalesce(v_effect->'damage'->>'type','')<>'fire'
         OR v_save_ability<>'dexterity' THEN
        RETURN jsonb_build_object('status','unsupported','error_code','S02_BURNING_HANDS_CREATURE_RECIPE_INVALID');
      END IF;
      v_area_length_cells:=3;
      v_scene_targets:=gm_s02.scene_self_cone_target_ids_2014(
        p_room_id,p_encounter_id,p_caster_member_id::text,
        v_area_length_cells,p_area_direction,p_area_origin_x,p_area_origin_y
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
     WHERE coalesce(value->>'at_level','') ~ '^[0-9]+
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
    'area_shape',v_area_shape,
    'area_direction',p_area_direction,
    'area_origin',CASE WHEN p_area_direction IS NULL THEN NULL ELSE jsonb_build_array(p_area_origin_x,p_area_origin_y) END,
    'area_length_cells',v_area_length_cells,
    'object_entity_ids',to_jsonb(v_derived_object_ids),
    'object_target_policy',CASE WHEN p_spell_id='burning_hands' THEN 'asset_flammable_true_unworn_uncarried_unburned' ELSE NULL END,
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

         OR (v_scene_targets->>'scene_revision')::bigint IS DISTINCT FROM v_scene.revision THEN
        RETURN jsonb_build_object('status','conflict',
          'error_code',coalesce(v_scene_targets->>'error_code','S02_SCENE_CONE_TARGETS_UNAVAILABLE'),
          'scene_revision',v_scene.revision);
      END IF;
      v_object_targets:=gm_s02.scene_self_cone_flammable_object_ids_2014(
        p_room_id,p_encounter_id,p_caster_member_id::text,
        v_area_length_cells,p_area_direction,p_area_origin_x,p_area_origin_y
      );
      IF v_object_targets->>'status' IS DISTINCT FROM 'ready'
         OR coalesce(v_object_targets->>'scene_revision','') !~ '^[1-9][0-9]*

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

         OR (v_object_targets->>'scene_revision')::bigint IS DISTINCT FROM v_scene.revision THEN
        RETURN jsonb_build_object('status','conflict',
          'error_code',coalesce(v_object_targets->>'error_code','S02_SCENE_CONE_OBJECTS_UNAVAILABLE'),
          'scene_revision',v_scene.revision);
      END IF;
      v_derived_object_ids:=ARRAY(
        SELECT value FROM jsonb_array_elements_text(v_object_targets->'object_entity_ids') x(value)
        ORDER BY value
      );
    ELSE
      IF p_area_direction IS NOT NULL OR p_area_origin_x IS NOT NULL OR p_area_origin_y IS NOT NULL THEN
        RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CONE_FIELDS_ORPHANED');
      END IF;
      IF v_area_shape='sphere'
         AND v_effect->'target'->'area'->>'kind'='self'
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
 THEN
        v_area_radius_feet:=(v_effect->'target'->'area'->'area_size'->>'radius')::integer;
      ELSIF v_area_shape='sphere'
         AND v_effect->'target'->'area'->>'kind'='special'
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

         OR (v_scene_targets->>'scene_revision')::bigint IS DISTINCT FROM v_scene.revision THEN
        RETURN jsonb_build_object('status','conflict',
          'error_code',coalesce(v_scene_targets->>'error_code','S02_SCENE_AREA_TARGETS_UNAVAILABLE'),
          'scene_revision',v_scene.revision);
      END IF;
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

       AND (value->>'at_level')::integer<=v_caster_level
     ORDER BY (value->>'at_level')::integer DESC LIMIT 1;
    IF v_scale IS NULL THEN
      RETURN jsonb_build_object('status','unsupported','error_code','S02_SPELL_AREA_DAMAGE_SCALING_UNAVAILABLE');
    END IF;
    v_damage_formula:=v_scale->>'dice';
  END IF;
  IF p_spell_id='burning_hands' THEN
    v_base_match:=regexp_match(v_damage_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)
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

         OR (v_scene_targets->>'scene_revision')::bigint IS DISTINCT FROM v_scene.revision THEN
        RETURN jsonb_build_object('status','conflict',
          'error_code',coalesce(v_scene_targets->>'error_code','S02_SCENE_CONE_TARGETS_UNAVAILABLE'),
          'scene_revision',v_scene.revision);
      END IF;
      v_object_targets:=gm_s02.scene_self_cone_flammable_object_ids_2014(
        p_room_id,p_encounter_id,p_caster_member_id::text,
        v_area_length_cells,p_area_direction,p_area_origin_x,p_area_origin_y
      );
      IF v_object_targets->>'status' IS DISTINCT FROM 'ready'
         OR coalesce(v_object_targets->>'scene_revision','') !~ '^[1-9][0-9]*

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

         OR (v_object_targets->>'scene_revision')::bigint IS DISTINCT FROM v_scene.revision THEN
        RETURN jsonb_build_object('status','conflict',
          'error_code',coalesce(v_object_targets->>'error_code','S02_SCENE_CONE_OBJECTS_UNAVAILABLE'),
          'scene_revision',v_scene.revision);
      END IF;
      v_derived_object_ids:=ARRAY(
        SELECT value FROM jsonb_array_elements_text(v_object_targets->'object_entity_ids') x(value)
        ORDER BY value
      );
    ELSE
      IF p_area_direction IS NOT NULL OR p_area_origin_x IS NOT NULL OR p_area_origin_y IS NOT NULL THEN
        RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CONE_FIELDS_ORPHANED');
      END IF;
      IF v_area_shape='sphere'
         AND v_effect->'target'->'area'->>'kind'='self'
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
 THEN
        v_area_radius_feet:=(v_effect->'target'->'area'->'area_size'->>'radius')::integer;
      ELSIF v_area_shape='sphere'
         AND v_effect->'target'->'area'->>'kind'='special'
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

         OR (v_scene_targets->>'scene_revision')::bigint IS DISTINCT FROM v_scene.revision THEN
        RETURN jsonb_build_object('status','conflict',
          'error_code',coalesce(v_scene_targets->>'error_code','S02_SCENE_AREA_TARGETS_UNAVAILABLE'),
          'scene_revision',v_scene.revision);
      END IF;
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
);
    v_slot_scale:=v_effect->'damage'->'per_slot_level';
    IF v_base_match IS NULL OR jsonb_typeof(v_slot_scale) IS DISTINCT FROM 'object'
       OR coalesce(v_slot_scale->>'type','')<>coalesce(v_effect->'damage'->>'type','') THEN
      RETURN jsonb_build_object('status','unsupported','error_code','S02_BURNING_HANDS_SLOT_SCALING_INVALID');
    END IF;
    v_slot_match:=regexp_match(v_slot_scale->>'dice','^([1-9][0-9]?)d(4|6|8|10|12|20)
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

         OR (v_scene_targets->>'scene_revision')::bigint IS DISTINCT FROM v_scene.revision THEN
        RETURN jsonb_build_object('status','conflict',
          'error_code',coalesce(v_scene_targets->>'error_code','S02_SCENE_CONE_TARGETS_UNAVAILABLE'),
          'scene_revision',v_scene.revision);
      END IF;
      v_object_targets:=gm_s02.scene_self_cone_flammable_object_ids_2014(
        p_room_id,p_encounter_id,p_caster_member_id::text,
        v_area_length_cells,p_area_direction,p_area_origin_x,p_area_origin_y
      );
      IF v_object_targets->>'status' IS DISTINCT FROM 'ready'
         OR coalesce(v_object_targets->>'scene_revision','') !~ '^[1-9][0-9]*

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

         OR (v_object_targets->>'scene_revision')::bigint IS DISTINCT FROM v_scene.revision THEN
        RETURN jsonb_build_object('status','conflict',
          'error_code',coalesce(v_object_targets->>'error_code','S02_SCENE_CONE_OBJECTS_UNAVAILABLE'),
          'scene_revision',v_scene.revision);
      END IF;
      v_derived_object_ids:=ARRAY(
        SELECT value FROM jsonb_array_elements_text(v_object_targets->'object_entity_ids') x(value)
        ORDER BY value
      );
    ELSE
      IF p_area_direction IS NOT NULL OR p_area_origin_x IS NOT NULL OR p_area_origin_y IS NOT NULL THEN
        RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CONE_FIELDS_ORPHANED');
      END IF;
      IF v_area_shape='sphere'
         AND v_effect->'target'->'area'->>'kind'='self'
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
 THEN
        v_area_radius_feet:=(v_effect->'target'->'area'->'area_size'->>'radius')::integer;
      ELSIF v_area_shape='sphere'
         AND v_effect->'target'->'area'->>'kind'='special'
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

         OR (v_scene_targets->>'scene_revision')::bigint IS DISTINCT FROM v_scene.revision THEN
        RETURN jsonb_build_object('status','conflict',
          'error_code',coalesce(v_scene_targets->>'error_code','S02_SCENE_AREA_TARGETS_UNAVAILABLE'),
          'scene_revision',v_scene.revision);
      END IF;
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
);
    IF v_slot_match IS NULL OR v_slot_match[2]<>v_base_match[2]
       OR p_slot_level<v_spell.spell_level THEN
      RETURN jsonb_build_object('status','unsupported','error_code','S02_BURNING_HANDS_SLOT_SCALING_INVALID');
    END IF;
    v_damage_formula:=((v_base_match[1]::integer
      +(p_slot_level-v_spell.spell_level)*v_slot_match[1]::integer))::text||'d'||v_base_match[2];
  END IF;
  v_formula_match:=regexp_match(v_damage_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)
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

         OR (v_scene_targets->>'scene_revision')::bigint IS DISTINCT FROM v_scene.revision THEN
        RETURN jsonb_build_object('status','conflict',
          'error_code',coalesce(v_scene_targets->>'error_code','S02_SCENE_CONE_TARGETS_UNAVAILABLE'),
          'scene_revision',v_scene.revision);
      END IF;
      v_object_targets:=gm_s02.scene_self_cone_flammable_object_ids_2014(
        p_room_id,p_encounter_id,p_caster_member_id::text,
        v_area_length_cells,p_area_direction,p_area_origin_x,p_area_origin_y
      );
      IF v_object_targets->>'status' IS DISTINCT FROM 'ready'
         OR coalesce(v_object_targets->>'scene_revision','') !~ '^[1-9][0-9]*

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

         OR (v_object_targets->>'scene_revision')::bigint IS DISTINCT FROM v_scene.revision THEN
        RETURN jsonb_build_object('status','conflict',
          'error_code',coalesce(v_object_targets->>'error_code','S02_SCENE_CONE_OBJECTS_UNAVAILABLE'),
          'scene_revision',v_scene.revision);
      END IF;
      v_derived_object_ids:=ARRAY(
        SELECT value FROM jsonb_array_elements_text(v_object_targets->'object_entity_ids') x(value)
        ORDER BY value
      );
    ELSE
      IF p_area_direction IS NOT NULL OR p_area_origin_x IS NOT NULL OR p_area_origin_y IS NOT NULL THEN
        RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CONE_FIELDS_ORPHANED');
      END IF;
      IF v_area_shape='sphere'
         AND v_effect->'target'->'area'->>'kind'='self'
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
 THEN
        v_area_radius_feet:=(v_effect->'target'->'area'->'area_size'->>'radius')::integer;
      ELSIF v_area_shape='sphere'
         AND v_effect->'target'->'area'->>'kind'='special'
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

         OR (v_scene_targets->>'scene_revision')::bigint IS DISTINCT FROM v_scene.revision THEN
        RETURN jsonb_build_object('status','conflict',
          'error_code',coalesce(v_scene_targets->>'error_code','S02_SCENE_AREA_TARGETS_UNAVAILABLE'),
          'scene_revision',v_scene.revision);
      END IF;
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
);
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

         OR (v_scene_targets->>'scene_revision')::bigint IS DISTINCT FROM v_scene.revision THEN
        RETURN jsonb_build_object('status','conflict',
          'error_code',coalesce(v_scene_targets->>'error_code','S02_SCENE_CONE_TARGETS_UNAVAILABLE'),
          'scene_revision',v_scene.revision);
      END IF;
      v_object_targets:=gm_s02.scene_self_cone_flammable_object_ids_2014(
        p_room_id,p_encounter_id,p_caster_member_id::text,
        v_area_length_cells,p_area_direction,p_area_origin_x,p_area_origin_y
      );
      IF v_object_targets->>'status' IS DISTINCT FROM 'ready'
         OR coalesce(v_object_targets->>'scene_revision','') !~ '^[1-9][0-9]*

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

         OR (v_object_targets->>'scene_revision')::bigint IS DISTINCT FROM v_scene.revision THEN
        RETURN jsonb_build_object('status','conflict',
          'error_code',coalesce(v_object_targets->>'error_code','S02_SCENE_CONE_OBJECTS_UNAVAILABLE'),
          'scene_revision',v_scene.revision);
      END IF;
      v_derived_object_ids:=ARRAY(
        SELECT value FROM jsonb_array_elements_text(v_object_targets->'object_entity_ids') x(value)
        ORDER BY value
      );
    ELSE
      IF p_area_direction IS NOT NULL OR p_area_origin_x IS NOT NULL OR p_area_origin_y IS NOT NULL THEN
        RETURN jsonb_build_object('status','rejected','error_code','S02_SPELL_AREA_CONE_FIELDS_ORPHANED');
      END IF;
      IF v_area_shape='sphere'
         AND v_effect->'target'->'area'->>'kind'='self'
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
 THEN
        v_area_radius_feet:=(v_effect->'target'->'area'->'area_size'->>'radius')::integer;
      ELSIF v_area_shape='sphere'
         AND v_effect->'target'->'area'->>'kind'='special'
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

         OR (v_scene_targets->>'scene_revision')::bigint IS DISTINCT FROM v_scene.revision THEN
        RETURN jsonb_build_object('status','conflict',
          'error_code',coalesce(v_scene_targets->>'error_code','S02_SCENE_AREA_TARGETS_UNAVAILABLE'),
          'scene_revision',v_scene.revision);
      END IF;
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
ALTER FUNCTION public.s02_roll_gm_spell_area_save_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text,text,integer,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_roll_gm_spell_area_save_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text,text,integer,integer) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_spell_area_save_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text,text,integer,integer) TO service_role;

COMMIT;
