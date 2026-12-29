BEGIN;

-- D&D 5e 2014: authoritative normal/long range for ranged weapon attacks.
-- Distance is derived from the active encounter's server-owned scene grid.
-- Unknown/missing scene geometry fails closed; client distance is never trusted.
DO $patch_s02_weapon_range_2014$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  IF to_regprocedure('public.s02_scene_grid_distance_v1(text,text,text,text,text)') IS NULL THEN
    RAISE EXCEPTION 'S02_WEAPON_RANGE_SCENE_GRID_DISTANCE_HELPER_REQUIRED';
  END IF;
  IF to_regprocedure('public.s02_roll_gm_weapon_attack_v1(text,text,integer)') IS NULL THEN
    RAISE EXCEPTION 'S02_WEAPON_RANGE_ATTACK_RPC_REQUIRED';
  END IF;

  v_definition := replace(
    pg_get_functiondef('public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure),
    E'\r',''
  );

  -- Keep the migration safe to reapply: each patch block is installed once.
  IF position('  v_weapon_range_text text' IN v_definition)=0 THEN
    v_old := E'  v_sneak_attack_dice jsonb:=''[]''::jsonb;';
    v_new := v_old
      || E'\n  v_range_limited boolean := false;'
      || E'\n  v_weapon_range_text text := '''';'
      || E'\n  v_range_normal_ft integer;'
      || E'\n  v_range_long_ft integer;'
      || E'\n  v_target_distance_ft integer;'
      || E'\n  v_range_grid jsonb;';
    IF position(v_old IN v_definition)=0 THEN
      RAISE EXCEPTION 'S02_WEAPON_RANGE_DECLARATION_ANCHOR_NOT_FOUND';
    END IF;
    v_definition := replace(v_definition,v_old,v_new);
  END IF;

  IF position('v_long_range_disadvantage boolean' IN v_definition)=0 THEN
    v_old := E'  v_range_grid jsonb;';
    v_new := v_old || E'\n  v_long_range_disadvantage boolean := false;';
    IF position(v_old IN v_definition)=0 THEN
      RAISE EXCEPTION 'S02_WEAPON_RANGE_LONG_DISADVANTAGE_DECLARATION_ANCHOR_NOT_FOUND';
    END IF;
    v_definition := replace(v_definition,v_old,v_new);
  END IF;

  IF position('-- DND2014_RANGE_ENFORCEMENT_V1' IN v_definition)=0 THEN
    v_old := E'  v_ranged:=v_weapon->>''equippedSlot''=''rangedWeapon''\n'
      || E'    OR v_properties ? ''A''\n'
      || E'    OR v_weapon_kind=''R''\n'
      || E'    OR lower(coalesce(v_snapshot->>''weaponCategory'','''')) IN (''ranged'',''menzilli'');';
    v_new := v_old || E'\n\n'
      || E'  -- DND2014_RANGE_ENFORCEMENT_V1: only ranged attack modes are checked.\n'
      || E'  v_range_limited:=v_ranged;\n'
      || E'  IF v_range_limited THEN\n'
      || E'    v_weapon_range_text:=btrim(coalesce(v_snapshot->>''range'',''''));\n'
      || E'    IF v_weapon_range_text !~ ''^[0-9]{1,4}/[0-9]{1,4}$'' THEN\n'
      || E'      RAISE EXCEPTION ''S02_ATTACK_WEAPON_RANGE_UNSUPPORTED'';\n'
      || E'    END IF;\n'
      || E'    v_range_normal_ft:=split_part(v_weapon_range_text,''/'',1)::integer;\n'
      || E'    v_range_long_ft:=split_part(v_weapon_range_text,''/'',2)::integer;\n'
      || E'    IF v_range_normal_ft<1 OR v_range_long_ft<v_range_normal_ft THEN\n'
      || E'      RAISE EXCEPTION ''S02_ATTACK_WEAPON_RANGE_INVALID'';\n'
      || E'    END IF;\n'
      || E'    v_range_grid:=public.s02_scene_grid_distance_v1(\n'
      || E'      v_room.room_code,v_room.invite_key,v_room.gm_key,v_member::text,v_target_id\n'
      || E'    );\n'
      || E'    IF coalesce(v_range_grid->>''status'','''')<>''ok''\n'
      || E'       OR coalesce(v_range_grid->>''distance_feet'','''') !~ ''^[0-9]+$'' THEN\n'
      || E'      RAISE EXCEPTION ''S02_ATTACK_RANGED_GRID_DISTANCE_UNAVAILABLE'';\n'
      || E'    END IF;\n'
      || E'    v_target_distance_ft:=(v_range_grid->>''distance_feet'')::integer;\n'
      || E'    IF v_target_distance_ft>v_range_long_ft THEN\n'
      || E'      RAISE EXCEPTION ''S02_ATTACK_OUTSIDE_LONG_RANGE'';\n'
      || E'    END IF;\n'
      || E'    v_long_range_disadvantage:=v_target_distance_ft>v_range_normal_ft;\n'
      || E'  END IF;';
    IF position(v_old IN v_definition)=0 THEN
      RAISE EXCEPTION 'S02_WEAPON_RANGE_CLASSIFICATION_ANCHOR_NOT_FOUND';
    END IF;
    v_definition := replace(v_definition,v_old,v_new);
  END IF;

  IF position('OR v_long_range_disadvantage' IN v_definition)=0 THEN
    v_old := E'    v_armor_rule_disadvantage OR v_heavy_weapon_rule_disadvantage';
    v_new := v_old || E' OR v_long_range_disadvantage';
    IF position(v_old IN v_definition)=0 THEN
      RAISE EXCEPTION 'S02_WEAPON_RANGE_MODE_ANCHOR_NOT_FOUND';
    END IF;
    v_definition := replace(v_definition,v_old,v_new);
  END IF;

  IF position('-- DND2014_RANGE_RESULT_V1' IN v_definition)=0 THEN
    v_old := E'  INSERT INTO gm_s02.receipts(id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at)';
    v_new := E'  -- DND2014_RANGE_RESULT_V1: add compact range evidence after the base result is built.\n'
      || E'  v_request_result:=jsonb_set(v_request_result,''{result}'',\n'
      || E'    (v_request_result->''result'')||jsonb_build_object(\n'
      || E'      ''range_normal_ft'',v_range_normal_ft,\n'
      || E'      ''range_long_ft'',v_range_long_ft,\n'
      || E'      ''target_distance_ft'',v_target_distance_ft,\n'
      || E'      ''range_disadvantage'',v_long_range_disadvantage,\n'
      || E'      ''range_band'',CASE WHEN NOT v_range_limited THEN ''not_applicable''\n'
      || E'        WHEN v_long_range_disadvantage THEN ''long'' ELSE ''normal'' END\n'
      || E'    ),true);\n'
      || E'  INSERT INTO gm_s02.receipts(id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at)';
    IF position(v_old IN v_definition)=0 THEN
      RAISE EXCEPTION 'S02_WEAPON_RANGE_RESULT_INSERT_ANCHOR_NOT_FOUND';
    END IF;
    v_definition := replace(v_definition,v_old,v_new);
  END IF;

  EXECUTE v_definition;
END;
$patch_s02_weapon_range_2014$;

ALTER FUNCTION public.s02_roll_gm_weapon_attack_v1(text,text,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_roll_gm_weapon_attack_v1(text,text,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_weapon_attack_v1(text,text,integer) TO authenticated;

NOTIFY pgrst,'reload schema';
COMMIT;
