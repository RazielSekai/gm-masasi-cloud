-- D&D 5e 2014 Rogue Cunning Action: Hide. The server rolls Stealth from the
-- approved sheet, checks enemy sight lines and passive Perception, spends one bonus
-- action, and writes a hidden condition only when the check succeeds.
BEGIN;

DO $patch_rogue_cunning_hide_2014$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_rogue_cunning_action_v1(text,text,uuid,bigint,bigint,text)'::regprocedure
  );

  v_old:=E'  IF p_option=''hide'' THEN\n'
    ||E'    RETURN jsonb_build_object(''status'',''unavailable'',\n'
    ||E'      ''error_code'',''S02_CUNNING_ACTION_HIDE_REQUIRES_LINE_OF_SIGHT_AND_STEALTH_OWNER'');\n'
    ||E'  END IF;\n\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_ROGUE_CUNNING_HIDE_DISABLED_BRANCH_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,'');

  v_old:='  v_result jsonb;'||E'\n';
  v_new:=v_old
    ||E'  v_binding gm_s02.bindings%ROWTYPE;\n'
    ||E'  v_scene gm_scene.room_scenes%ROWTYPE;\n'
    ||E'  v_enemy record;\n'
    ||E'  v_enemy_wis integer;\n'
    ||E'  v_enemy_prof integer;\n'
    ||E'  v_enemy_rank integer;\n'
    ||E'  v_enemy_passive integer;\n'
    ||E'  v_max_passive integer:=0;\n'
    ||E'  v_dex integer;\n'
    ||E'  v_proficiency integer;\n'
    ||E'  v_stealth_rank integer:=0;\n'
    ||E'  v_rolled_natural integer;\n'
    ||E'  v_natural integer;\n'
    ||E'  v_stealth_total integer;\n'
    ||E'  v_reliable_talent boolean:=false;\n'
    ||E'  v_hide_success boolean:=false;\n'
    ||E'  v_conditions jsonb;\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_ROGUE_CUNNING_HIDE_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF EXISTS (\n'
    ||E'    SELECT 1 FROM jsonb_array_elements(coalesce(v_state.conditions,''[]''::jsonb)) condition(value)\n'
    ||E'     WHERE lower(coalesce(condition.value->>''condition_id'',\n'
    ||E'       condition.value->>''conditionId'',condition.value #>> ''{}''))\n'
    ||E'       IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')\n'
    ||E'  ) THEN\n'
    ||E'    RETURN jsonb_build_object(''status'',''rejected'',''error_code'',''S02_CUNNING_ACTION_INCAPACITATED'');\n'
    ||E'  END IF;\n\n'
    ||E'  v_bonus_ft:=CASE WHEN p_option=''dash'' THEN v_state.movement_speed_ft ELSE 0 END;\n';
  v_new:=E'  IF EXISTS (\n'
    ||E'    SELECT 1 FROM jsonb_array_elements(coalesce(v_state.conditions,''[]''::jsonb)) condition(value)\n'
    ||E'     WHERE lower(coalesce(condition.value->>''condition_id'',\n'
    ||E'       condition.value->>''conditionId'',condition.value #>> ''{}''))\n'
    ||E'       IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')\n'
    ||E'  ) THEN\n'
    ||E'    RETURN jsonb_build_object(''status'',''rejected'',''error_code'',''S02_CUNNING_ACTION_INCAPACITATED'');\n'
    ||E'  END IF;\n\n'
    ||E'  IF p_option=''hide'' THEN\n'
    ||E'    SELECT * INTO v_binding FROM gm_s02.bindings\n'
    ||E'     WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;\n'
    ||E'    IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM auth.uid()\n'
    ||E'       OR v_binding.approved_sheet IS NULL\n'
    ||E'       OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision\n'
    ||E'       OR v_state.source_revision IS DISTINCT FROM v_binding.revision THEN\n'
    ||E'      RETURN jsonb_build_object(''status'',''rejected'',''error_code'',''S02_CUNNING_ACTION_HIDE_APPROVED_SHEET_REQUIRED'');\n'
    ||E'    END IF;\n'
    ||E'    SELECT * INTO v_scene FROM gm_scene.room_scenes\n'
    ||E'     WHERE room_id=v_room.id\n'
    ||E'       AND scene_json #>> ''{meta,combatEncounterId}''=v_encounter.encounter_id::text FOR SHARE;\n'
    ||E'    IF NOT FOUND OR v_scene.scene_json #>> ''{settings,grid}'' IS DISTINCT FROM ''true''\n'
    ||E'       OR jsonb_typeof(v_scene.scene_json->''entities'') IS DISTINCT FROM ''array'' THEN\n'
    ||E'      RETURN jsonb_build_object(''status'',''rejected'',''error_code'',''S02_CUNNING_ACTION_HIDE_SCENE_REQUIRED'');\n'
    ||E'    END IF;\n'
    ||E'    IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->''entities'') e(value)\n'
    ||E'         WHERE e.value->>''actorId''=v_member::text)<>1 THEN\n'
    ||E'      RETURN jsonb_build_object(''status'',''rejected'',''error_code'',''S02_CUNNING_ACTION_HIDE_ROGUE_TOKEN_REQUIRED'');\n'
    ||E'    END IF;\n'
    ||E'    FOR v_enemy IN\n'
    ||E'      SELECT c.actor_id,c.sheet_snapshot,c.conditions\n'
    ||E'        FROM jsonb_array_elements(v_scene.scene_json->''entities'') e(value)\n'
    ||E'        JOIN gm_combat.combatant_states c\n'
    ||E'          ON c.room_id=v_room.id AND c.encounter_id=v_encounter.encounter_id\n'
    ||E'         AND c.actor_id=e.value->>''actorId''\n'
    ||E'       WHERE e.value->>''kind''=''enemy'' AND c.hit_points>0\n'
    ||E'         AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(c.conditions,''[]''::jsonb)) condition(value)\n'
    ||E'           WHERE lower(coalesce(condition.value->>''condition_id'',condition.value->>''conditionId'',condition.value #>> ''{}''))\n'
    ||E'             IN (''blinded'',''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned''))\n'
    ||E'       ORDER BY c.actor_id\n'
    ||E'    LOOP\n'
    ||E'      IF gm_scene.combatant_can_see_actor_2014(\n'
    ||E'           v_room.id,v_encounter.encounter_id,v_enemy.actor_id,v_member::text) THEN\n'
    ||E'        RETURN jsonb_build_object(''status'',''rejected'',''error_code'',''S02_CUNNING_ACTION_HIDE_VISIBLE_TO_ENEMY'',\n'
    ||E'          ''visible_enemy_actor_id'',v_enemy.actor_id);\n'
    ||E'      END IF;\n'
    ||E'      v_enemy_wis:=CASE\n'
    ||E'        WHEN coalesce(v_enemy.sheet_snapshot #>> ''{abilityScores,wis}'',v_enemy.sheet_snapshot #>> ''{abilityScores,wisdom}'','''') ~ ''^[0-9]{1,2}$''\n'
    ||E'          THEN coalesce(v_enemy.sheet_snapshot #>> ''{abilityScores,wis}'',v_enemy.sheet_snapshot #>> ''{abilityScores,wisdom}'')::integer\n'
    ||E'        ELSE 10 END;\n'
    ||E'      v_enemy_rank:=gm_s02.rogue_skill_rank_2014(v_enemy.sheet_snapshot,''perception'');\n'
    ||E'      v_enemy_prof:=CASE\n'
    ||E'        WHEN coalesce(v_enemy.sheet_snapshot->>''proficiencyBonus'','''') ~ ''^[0-9]{1,2}$'' THEN (v_enemy.sheet_snapshot->>''proficiencyBonus'')::integer\n'
    ||E'        WHEN coalesce(v_enemy.sheet_snapshot->>''level'','''') ~ ''^[1-9][0-9]?$'' THEN 2+floor(((v_enemy.sheet_snapshot->>''level'')::integer-1)::numeric/4)::integer\n'
    ||E'        ELSE 2 END;\n'
    ||E'      v_enemy_passive:=CASE\n'
    ||E'        WHEN coalesce(v_enemy.sheet_snapshot->>''passivePerception'',v_enemy.sheet_snapshot->>''passive_perception'',\n'
    ||E'          v_enemy.sheet_snapshot #>> ''{statBlock,passivePerception}'','''') ~ ''^[0-9]{1,3}$''\n'
    ||E'          THEN coalesce(v_enemy.sheet_snapshot->>''passivePerception'',v_enemy.sheet_snapshot->>''passive_perception'',\n'
    ||E'            v_enemy.sheet_snapshot #>> ''{statBlock,passivePerception}'')::integer\n'
    ||E'        ELSE 10+floor((v_enemy_wis-10)::numeric/2)::integer+(v_enemy_prof*v_enemy_rank) END;\n'
    ||E'      v_max_passive:=greatest(v_max_passive,v_enemy_passive);\n'
    ||E'    END LOOP;\n'
    ||E'    IF coalesce(v_binding.approved_sheet #>> ''{abilityScores,dex}'','''') !~ ''^[0-9]{1,2}$'' THEN\n'
    ||E'      RETURN jsonb_build_object(''status'',''rejected'',''error_code'',''S02_CUNNING_ACTION_HIDE_DEXTERITY_REQUIRED'');\n'
    ||E'    END IF;\n'
    ||E'    v_dex:=(v_binding.approved_sheet #>> ''{abilityScores,dex}'')::integer;\n'
    ||E'    v_stealth_rank:=gm_s02.rogue_skill_rank_2014(v_binding.approved_sheet,''stealth'');\n'    ||E'    IF NOT EXISTS (SELECT 1 FROM gm_s02.class_feature_resources r\n'
    ||E'      WHERE r.room_id=v_room.id AND r.member_id=v_member AND r.feature_key=''reliable_talent'') THEN\n'
    ||E'      v_stealth_rank:=greatest(v_stealth_rank,1);\n'
    ||E'    END IF;\n'
    ||E'    v_proficiency:=CASE\n'
    ||E'      WHEN coalesce(v_binding.approved_sheet->>''proficiencyBonus'','''') ~ ''^[0-9]{1,2}$'' THEN (v_binding.approved_sheet->>''proficiencyBonus'')::integer\n'
    ||E'      ELSE 2+floor(((v_binding.approved_sheet->>''level'')::integer-1)::numeric/4)::integer END;\n'
    ||E'    v_rolled_natural:=1+floor(random()*20)::integer;\n'
    ||E'    v_natural:=gm_s02.rogue_reliable_talent_natural_2014(v_binding.approved_sheet,v_stealth_rank,v_rolled_natural);\n'
    ||E'    v_reliable_talent:=(v_natural<>v_rolled_natural);\n'
    ||E'    v_stealth_total:=v_natural+floor((v_dex-10)::numeric/2)::integer+(v_proficiency*v_stealth_rank);\n'
    ||E'    v_hide_success:=v_stealth_total>=v_max_passive;\n'
    ||E'  END IF;\n\n'
    ||E'  v_bonus_ft:=CASE WHEN p_option=''dash'' THEN v_state.movement_speed_ft ELSE 0 END;\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_ROGUE_CUNNING_HIDE_CHECK_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  v_result:=jsonb_build_object(\n'
    ||E'    ''status'',''committed'',''feature'',''cunning_action'',''option'',p_option,\n'
    ||E'    ''request_id'',p_request_id,''actor_id'',v_member,''bonus_action_used'',true,\n'
    ||E'    ''dash_movement_ft'',v_bonus_ft,''disengage_active'',p_option=''disengage'',''movement_remaining_ft'',v_turn.movement_remaining_ft+v_bonus_ft,\n'
    ||E'    ''turn_revision'',v_turn_revision,''encounter_revision'',v_encounter_revision,\n'
    ||E'    ''idempotent_replay'',false\n'
    ||E'  );';
  v_new:=E'  IF p_option=''hide'' THEN\n'
    ||E'    SELECT coalesce(jsonb_agg(c.value),''[]''::jsonb) INTO v_conditions\n'
    ||E'      FROM jsonb_array_elements(coalesce(v_state.conditions,''[]''::jsonb)) c(value)\n'
    ||E'     WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))<>''hidden'';\n'
    ||E'    IF v_hide_success THEN\n'
    ||E'      v_conditions:=v_conditions||jsonb_build_array(jsonb_build_object(\n'
    ||E'        ''id'',p_request_id::text,''condition_id'',''hidden'',\n'
    ||E'        ''applied_by'',''rogue-cunning-action-hide-2014'',\n'
    ||E'        ''stealth_total'',v_stealth_total,''applied_turn_id'',v_turn.turn_id::text));\n'
    ||E'    END IF;\n'
    ||E'    UPDATE gm_combat.combatant_states SET conditions=v_conditions,\n'
    ||E'      state_revision=state_revision+1,updated_at=clock_timestamp()\n'
    ||E'     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id\n'
    ||E'       AND actor_id=v_member::text;\n'
    ||E'    IF NOT FOUND THEN RAISE EXCEPTION ''S02_CUNNING_ACTION_HIDE_STATE_WRITE_FAILED''; END IF;\n'
    ||E'  END IF;\n'
    ||E'  v_result:=jsonb_build_object(\n'
    ||E'    ''status'',''committed'',''feature'',''cunning_action'',''option'',p_option,\n'
    ||E'    ''request_id'',p_request_id,''actor_id'',v_member,''bonus_action_used'',true,\n'
    ||E'    ''dash_movement_ft'',v_bonus_ft,''disengage_active'',p_option=''disengage'',''movement_remaining_ft'',v_turn.movement_remaining_ft+v_bonus_ft,\n'
    ||E'    ''hidden'',CASE WHEN p_option=''hide'' THEN v_hide_success ELSE false END,\n'
    ||E'    ''stealth_check'',CASE WHEN p_option=''hide'' THEN jsonb_build_object(\n'
    ||E'      ''rolled_natural'',v_rolled_natural,''natural'',v_natural,\n'
    ||E'      ''reliable_talent_applied'',v_reliable_talent,''ability'',''dex'',\n'
    ||E'      ''ability_modifier'',floor((v_dex-10)::numeric/2)::integer,\n'
    ||E'      ''proficiency_bonus'',v_proficiency,''rank'',v_stealth_rank,\n'
    ||E'      ''modifier'',floor((v_dex-10)::numeric/2)::integer+(v_proficiency*v_stealth_rank),\n'
    ||E'      ''total'',v_stealth_total,''passive_perception'',v_max_passive,''hidden'',v_hide_success) ELSE NULL END,\n'
    ||E'    ''turn_revision'',v_turn_revision,''encounter_revision'',v_encounter_revision,\n'
    ||E'    ''idempotent_replay'',false\n'
    ||E'  );';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_ROGUE_CUNNING_HIDE_RESULT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='1,''rogue.cunning_action.dash'',v_result,''room''';
  v_new:='1,CASE WHEN p_option=''hide'' THEN ''rogue.cunning_action.hide'' ELSE ''rogue.cunning_action.dash'' END,v_result,''room''';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_ROGUE_CUNNING_HIDE_EVENT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'    ''rogue.cunning_action.dash'',\n'
    ||E'    jsonb_build_object(''event_id'',v_event_id,''encounter_id'',v_encounter.encounter_id,\n'
    ||E'      ''aggregate_revision'',v_encounter_revision,''event_type'',''rogue.cunning_action.dash'',''feature'',v_result),';
  v_new:=E'    CASE WHEN p_option=''hide'' THEN ''rogue.cunning_action.hide'' ELSE ''rogue.cunning_action.dash'' END,\n'
    ||E'    jsonb_build_object(''event_id'',v_event_id,''encounter_id'',v_encounter.encounter_id,\n'
    ||E'      ''aggregate_revision'',v_encounter_revision,''event_type'',\n'
    ||E'      CASE WHEN p_option=''hide'' THEN ''rogue.cunning_action.hide'' ELSE ''rogue.cunning_action.dash'' END,''feature'',v_result),';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_ROGUE_CUNNING_HIDE_OUTBOX_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_rogue_cunning_hide_2014$;

ALTER FUNCTION public.s02_rogue_cunning_action_v1(text,text,uuid,bigint,bigint,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_rogue_cunning_action_v1(text,text,uuid,bigint,bigint,text)
  FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_rogue_cunning_action_v1(text,text,uuid,bigint,bigint,text)
  TO authenticated;

NOTIFY pgrst,'reload schema';
COMMIT;
