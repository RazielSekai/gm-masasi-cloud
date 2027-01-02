-- D&D 5e 2014 College of Valor: automatic medium-armor, shield and martial-weapon proficiency.
-- The proficiency is derived from the GM-approved Bard subclass; client-supplied
-- proficiency arrays are not trusted for this class feature.
BEGIN;

CREATE OR REPLACE FUNCTION gm_s02.bard_is_college_of_valor_2014(p_character jsonb)
RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
SECURITY DEFINER
SET search_path=pg_catalog
AS $fn$
DECLARE
  v_class text;
  v_level integer;
  v_subclass text;
BEGIN
  IF jsonb_typeof(p_character) IS DISTINCT FROM 'object' THEN
    RETURN false;
  END IF;

  v_class:=translate(lower(btrim(coalesce(p_character->>'class',''))),'çğıöşü','cgiosu');
  IF v_class NOT IN ('bard','ozan','buyucu ozan')
     OR coalesce(p_character->>'level','') !~ '^[1-9][0-9]?$' THEN
    RETURN false;
  END IF;
  v_level:=(p_character->>'level')::integer;
  IF v_level NOT BETWEEN 3 AND 20 THEN RETURN false; END IF;

  v_subclass:=translate(lower(btrim(concat_ws(' ',
    coalesce(p_character->>'subclass',''),
    coalesce(p_character->>'subclassName',''),
    coalesce(p_character->>'subclassId',''),
    coalesce(p_character #>> '{classChoices,bard,subclass}','')
  ))),'çğıöşü','cgiosu');

  RETURN v_subclass IN (
      'valor','cesaret','cesaret koleji','yigitlik','yigitlik koleji',
      'college of valor','the college of valor'
    )
    OR position('college of valor' IN v_subclass)>0
    OR position('cesaret koleji' IN v_subclass)>0
    OR position('yigitlik koleji' IN v_subclass)>0;
END;
$fn$;

ALTER FUNCTION gm_s02.bard_is_college_of_valor_2014(jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.bard_is_college_of_valor_2014(jsonb)
  FROM PUBLIC,anon,authenticated,service_role;

-- Keep Extra Attack on the shared 2014 Attack-action budget, but use the
-- same approved Valor subclass classifier as the armor/weapon proficiency rules.
DO $patch_bard_valor_extra_attack$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=replace(
    pg_get_functiondef('gm_s02.attack_action_attack_count_2014(jsonb)'::regprocedure),
    E'\\r',''
  );
  v_old:=E'  IF v_class IN (''bard'',''ozan'') AND v_level>=6 THEN\\n'
    ||E'    v_subclass:=translate(lower(btrim(concat_ws('' '',\\n'
    ||E'      coalesce(p_character->>''subclass'',''''),\\n'
    ||E'      coalesce(p_character->>''subclassName'',''''),\\n'
    ||E'      coalesce(p_character #>> ''{classChoices,bard,subclass}'','''')\\n'
    ||E'    ))),''çğıöşü'',''cgiosu'');\\n'
    ||E'    IF v_subclass=''valor''\\n'
    ||E'       OR position(''college of valor'' IN v_subclass)>0\\n'
    ||E'       OR position(''yigitlik koleji'' IN v_subclass)>0 THEN\\n'
    ||E'      RETURN 2;\\n'
    ||E'    END IF;\\n'
    ||E'  END IF;';
  v_new:=E'  IF v_class IN (''bard'',''ozan'') AND v_level>=6\\n'
    ||E'     AND gm_s02.bard_is_college_of_valor_2014(p_character) THEN\\n'
    ||E'    RETURN 2;\\n'
    ||E'  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_VALOR_EXTRA_ATTACK_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_bard_valor_extra_attack$;

DO $patch_bard_valor_armor_rules$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=replace(
    pg_get_functiondef('gm_s02.character_armor_rule_state(jsonb)'::regprocedure),
    E'\r',''
  );

  v_old:=E'      WHEN ''medium'' THEN v_class IN (\n'
    || E'        ''barbarian'',''barbar'',''cleric'',''rahip'',''druid'',\n'
    || E'        ''fighter'',''savaşçı'',''savasci'',''paladin'',''ranger'',''korucu''\n'
    || E'      )';
  v_new:=v_old||E' OR gm_s02.bard_is_college_of_valor_2014(p_character)';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_VALOR_MEDIUM_ARMOR_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'    v_class_shield := v_class IN (\n'
    || E'      ''barbarian'',''barbar'',''cleric'',''rahip'',''druid'',\n'
    || E'      ''fighter'',''savaşçı'',''savasci'',''paladin'',''ranger'',''korucu''\n'
    || E'    );';
  v_new:=E'    v_class_shield := v_class IN (\n'
    || E'      ''barbarian'',''barbar'',''cleric'',''rahip'',''druid'',\n'
    || E'      ''fighter'',''savaşçı'',''savasci'',''paladin'',''ranger'',''korucu''\n'
    || E'    ) OR gm_s02.bard_is_college_of_valor_2014(p_character);';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_VALOR_SHIELD_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_bard_valor_armor_rules$;

DO $patch_bard_valor_weapon_rules$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=replace(
    pg_get_functiondef('public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure),
    E'\r',''
  );

  v_old:=E'      WHEN lower(coalesce(v_sheet->>''class'','''')) IN (''bard'',''ozan'',''büyücü ozan'')\n'
    || E'        THEN v_weapon_category IN (''basit'',''simple'')\n'
    || E'          OR lower(v_weapon_name) IN (''el arbaleti'',''hand crossbow'',''uzun kılıç'',''longsword'',''rapier'',''kısa kılıç'',''shortsword'')';
  v_new:=v_old||E'\n          OR (gm_s02.bard_is_college_of_valor_2014(v_sheet)\n'
    || E'              AND v_weapon_category IN (''askeri'',''martial''))';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_VALOR_MARTIAL_WEAPON_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_bard_valor_weapon_rules$;

COMMENT ON FUNCTION gm_s02.bard_is_college_of_valor_2014(jsonb)
  IS 'D&D 5e 2014 College of Valor (Cesaret Koleji) automatic subclass proficiency gate; level 3+ only.';
NOTIFY pgrst,'reload schema';
COMMIT;
