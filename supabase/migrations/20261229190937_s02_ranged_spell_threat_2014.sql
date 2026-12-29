BEGIN;

-- D&D 5e 2014: ranged spell attacks have disadvantage while a visible,
-- non-incapacitated hostile is within 5 ft of the caster.
-- Uses the same authoritative scene and visibility owners as weapon attacks.
DO $patch_s02_ranged_spell_threat_2014$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  IF to_regprocedure('public.s02_roll_gm_spell_attack_v1(text,text,integer)') IS NULL
     OR to_regprocedure('public.s02_scene_grid_distance_v1(text,text,text,text,text)') IS NULL
     OR to_regprocedure('gm_scene.line_of_sight_clear_2014(jsonb,integer,integer,integer,integer)') IS NULL THEN
    RAISE EXCEPTION 'S02_RANGED_SPELL_THREAT_REQUIRED_OWNER_MISSING';
  END IF;

  v_definition:=replace(
    pg_get_functiondef('public.s02_roll_gm_spell_attack_v1(text,text,integer)'::regprocedure),
    E'\r',''
  );

  IF position('v_close_hostile_disadvantage boolean' IN v_definition)=0 THEN
    v_old:=E'  v_message_text text;';
    v_new:=v_old
      ||E'\n  v_spell_ranged_attack boolean:=false;'
      ||E'\n  v_close_hostile_disadvantage boolean:=false;'
      ||E'\n  v_close_hostile_actor_ids jsonb:=''[]''::jsonb;'
      ||E'\n  v_spell_scene gm_scene.room_scenes%ROWTYPE;'
      ||E'\n  v_spell_hostile record;'
      ||E'\n  v_spell_hostile_grid jsonb;'
      ||E'\n  v_spell_hostile_distance_ft integer;';
    IF position(v_old IN v_definition)=0 THEN
      RAISE EXCEPTION 'S02_RANGED_SPELL_THREAT_DECLARATION_ANCHOR_MISSING';
    END IF;
    v_definition:=replace(v_definition,v_old,v_new);
  END IF;

  IF position('-- DND2014_RANGED_SPELL_CLOSE_HOSTILE_V1' IN v_definition)=0 THEN
    v_old:=E'  v_target_ac:=v_target.armor_class;';
    v_new:=E'  -- DND2014_RANGED_SPELL_CLOSE_HOSTILE_V1: use server-owned visibility and grid distance.\n'
      ||E'  v_spell_ranged_attack:=coalesce(v_recipe->''attack''->>''type'','''')=''ranged_spell_attack'';\n'
      ||E'  IF v_spell_ranged_attack THEN\n'
      ||E'    SELECT * INTO v_spell_scene FROM gm_scene.room_scenes WHERE room_id=v_room.id;\n'
      ||E'    IF NOT FOUND OR jsonb_typeof(v_spell_scene.scene_json->''entities'') IS DISTINCT FROM ''array'' THEN\n'
      ||E'      RAISE EXCEPTION ''S02_SPELL_ATTACK_THREAT_SCENE_UNAVAILABLE'';\n'
      ||E'    END IF;\n'
      ||E'    FOR v_spell_hostile IN\n'
      ||E'      SELECT c.actor_id\n'
      ||E'        FROM jsonb_array_elements(v_spell_scene.scene_json->''entities'') e(value)\n'
      ||E'        JOIN gm_combat.combatant_states c\n'
      ||E'          ON c.room_id=v_room.id AND c.encounter_id=v_encounter.encounter_id\n'
      ||E'         AND c.actor_id=e.value->>''actorId''\n'
      ||E'       WHERE e.value->>''kind''=''enemy''\n'
      ||E'         AND c.hit_points>0\n'
      ||E'         AND NOT EXISTS (\n'
      ||E'           SELECT 1 FROM jsonb_array_elements(coalesce(c.conditions,''[]''::jsonb)) cond(value)\n'
      ||E'            WHERE lower(coalesce(cond.value->>''condition_id'',cond.value->>''conditionId'',cond.value #>> ''{}''))\n'
      ||E'              IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'',''blinded'')\n'
      ||E'         )\n'
      ||E'       ORDER BY c.actor_id\n'
      ||E'    LOOP\n'
      ||E'      v_spell_hostile_grid:=public.s02_scene_grid_distance_v1(\n'
      ||E'        v_room.room_code,v_room.invite_key,v_room.gm_key,v_member::text,v_spell_hostile.actor_id\n'
      ||E'      );\n'
      ||E'      IF coalesce(v_spell_hostile_grid->>''status'','''')<>''ok''\n'
      ||E'         OR coalesce(v_spell_hostile_grid->>''distance_feet'','''') !~ ''^[0-9]+$'' THEN\n'
      ||E'        RAISE EXCEPTION ''S02_SPELL_ATTACK_THREAT_DISTANCE_UNAVAILABLE actor=% detail=%'',\n'
      ||E'          v_spell_hostile.actor_id,v_spell_hostile_grid;\n'
      ||E'      END IF;\n'
      ||E'      v_spell_hostile_distance_ft:=(v_spell_hostile_grid->>''distance_feet'')::integer;\n'
      ||E'      IF v_spell_hostile_distance_ft<=5\n'
      ||E'         AND gm_scene.line_of_sight_clear_2014(\n'
      ||E'           v_spell_scene.scene_json,\n'
      ||E'           (v_spell_hostile_grid #>> ''{from_position,x}'')::integer,\n'
      ||E'           (v_spell_hostile_grid #>> ''{from_position,y}'')::integer,\n'
      ||E'           (v_spell_hostile_grid #>> ''{to_position,x}'')::integer,\n'
      ||E'           (v_spell_hostile_grid #>> ''{to_position,y}'')::integer\n'
      ||E'         ) THEN\n'
      ||E'        v_close_hostile_disadvantage:=true;\n'
      ||E'        v_close_hostile_actor_ids:=v_close_hostile_actor_ids||jsonb_build_array(v_spell_hostile.actor_id);\n'
      ||E'      END IF;\n'
      ||E'    END LOOP;\n'
      ||E'    v_mode:=gm_s02.resolve_attack_roll_mode(v_mode,v_close_hostile_disadvantage);\n'
      ||E'  END IF;\n'
      ||v_old;
    IF position(v_old IN v_definition)=0 THEN
      RAISE EXCEPTION 'S02_RANGED_SPELL_THREAT_ROLL_ANCHOR_MISSING';
    END IF;
    v_definition:=replace(v_definition,v_old,v_new);
  END IF;

  IF position('-- DND2014_RANGED_SPELL_THREAT_RESULT_V1' IN v_definition)=0 THEN
    v_old:=E'  INSERT INTO gm_s02.receipts(\n    id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at\n  ) VALUES (';
    v_new:=E'  -- DND2014_RANGED_SPELL_THREAT_RESULT_V1: retain visible hostile evidence on the signed receipt.\n'
      ||E'  v_request_result:=jsonb_set(v_request_result,''{result}'',\n'
      ||E'    (v_request_result->''result'')||jsonb_build_object(\n'
      ||E'      ''close_hostile_disadvantage'',v_close_hostile_disadvantage,\n'
      ||E'      ''close_hostile_actor_ids'',v_close_hostile_actor_ids\n'
      ||E'    ),true);\n'
      ||v_old;
    IF position(v_old IN v_definition)=0 THEN
      RAISE EXCEPTION 'S02_RANGED_SPELL_THREAT_RESULT_ANCHOR_MISSING';
    END IF;
    v_definition:=replace(v_definition,v_old,v_new);
  END IF;

  EXECUTE v_definition;
END;
$patch_s02_ranged_spell_threat_2014$;

NOTIFY pgrst,'reload schema';
COMMIT;
