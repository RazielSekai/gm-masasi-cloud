BEGIN;

CREATE OR REPLACE FUNCTION gm_s02.weapon_ammunition_family(p_weapon jsonb)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
SET search_path=pg_catalog
AS $fn$
DECLARE
  v_properties jsonb := coalesce(p_weapon->'properties','[]'::jsonb);
  v_name text;
BEGIN
  IF jsonb_typeof(v_properties)<>'array' THEN
    RAISE EXCEPTION 'S02_ATTACK_WEAPON_PROPERTIES_INVALID';
  END IF;
  IF NOT (v_properties ? 'A') THEN RETURN ''; END IF;

  v_name:=regexp_replace(
    translate(lower(concat_ws(' ',
      p_weapon->>'weaponSourceName',
      p_weapon->>'name'
    )),'ıçöşğü','icossu'),
    '[^a-z0-9]+',' ','g'
  );
  IF v_name LIKE '%blowgun%' OR v_name LIKE '%uflemeli tufek%' THEN
    RETURN 'blowgun_needle';
  ELSIF v_name LIKE '%crossbow%' OR v_name LIKE '%arbalet%' THEN
    RETURN 'crossbow_bolt';
  ELSIF v_name LIKE '%longbow%' OR v_name LIKE '%shortbow%'
     OR v_name ~ '(^| )bow($| )' OR v_name LIKE '%yay%' THEN
    RETURN 'arrow';
  ELSIF v_name LIKE '%sling%' OR v_name LIKE '%sapan%' THEN
    RETURN 'sling_bullet';
  END IF;
  RETURN 'unknown';
END;
$fn$;

CREATE OR REPLACE FUNCTION gm_s02.ammunition_family(p_ammunition jsonb)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
SET search_path=pg_catalog
AS $fn$
DECLARE
  v_category text;
  v_name text;
BEGIN
  v_category:=lower(coalesce(
    p_ammunition #>> '{snapshot,category}',
    p_ammunition->>'category',
    ''
  ));
  IF v_category<>'ammunition' THEN RETURN ''; END IF;
  v_name:=regexp_replace(
    translate(lower(concat_ws(' ',
      p_ammunition #>> '{snapshot,weaponSourceName}',
      p_ammunition->>'weaponSourceName',
      p_ammunition #>> '{snapshot,name}',
      p_ammunition->>'name',
      p_ammunition->>'catalogId'
    )),'ıçöşğü','icossu'),
    '[^a-z0-9]+',' ','g'
  );
  IF v_name LIKE '%blowgun needle%' OR v_name LIKE '%uflemeli tufek igne%'
     OR v_name LIKE '%igne tufek%' THEN
    RETURN 'blowgun_needle';
  ELSIF v_name LIKE '%crossbow bolt%' OR v_name LIKE '%arbalet oku%'
     OR v_name LIKE '%arbalet civata%' OR v_name LIKE '%civata%' THEN
    RETURN 'crossbow_bolt';
  ELSIF v_name LIKE '%sling bullet%' OR v_name LIKE '%sapan tasi%'
     OR v_name LIKE '%sapan mermi%' THEN
    RETURN 'sling_bullet';
  ELSIF v_name ~ '(^| )arrows?( |$)' OR v_name ~ '(^| )ok(lar)?( |$)' THEN
    RETURN 'arrow';
  END IF;
  RETURN '';
END;
$fn$;

CREATE OR REPLACE FUNCTION gm_s02.find_weapon_ammunition(
  p_inventory jsonb,
  p_weapon jsonb
) RETURNS jsonb
LANGUAGE plpgsql
IMMUTABLE
SET search_path=pg_catalog,gm_s02
AS $fn$
DECLARE
  v_family text;
  v_item jsonb;
BEGIN
  v_family:=gm_s02.weapon_ammunition_family(p_weapon);
  IF v_family='' THEN RETURN NULL; END IF;
  IF v_family='unknown' THEN RAISE EXCEPTION 'S02_ATTACK_AMMUNITION_FAMILY_UNSUPPORTED'; END IF;
  IF jsonb_typeof(p_inventory->'items') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_ATTACK_INVENTORY_SNAPSHOT_REQUIRED';
  END IF;
  SELECT x.value INTO v_item
    FROM jsonb_array_elements(p_inventory->'items') WITH ORDINALITY x(value,ordinality)
   WHERE gm_s02.ammunition_family(x.value)=v_family
     AND coalesce(x.value->>'quantity','0') ~ '^[0-9]+$'
     AND (x.value->>'quantity')::integer>0
   ORDER BY x.ordinality
   LIMIT 1;
  RETURN v_item;
END;
$fn$;

CREATE OR REPLACE FUNCTION gm_s02.character_size_category(p_character jsonb)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
SET search_path=pg_catalog
AS $fn$
DECLARE
  v_size text;
  v_race text;
BEGIN
  IF jsonb_typeof(p_character->'size')='string' THEN
    v_size:=regexp_replace(translate(lower(p_character->>'size'),'ıçöşğü','icossu'),'[^a-z]+','','g');
  ELSIF jsonb_typeof(p_character->'size')='object' THEN
    v_size:=regexp_replace(translate(lower(coalesce(p_character #>> '{size,category}',p_character #>> '{size,name}','')),'ıçöşğü','icossu'),'[^a-z]+','','g');
  ELSE
    v_size:=regexp_replace(translate(lower(coalesce(p_character->>'sizeCategory',p_character->>'raceSize','')),'ıçöşğü','icossu'),'[^a-z]+','','g');
  END IF;
  IF v_size IN ('small','kucuk') THEN RETURN 'small'; END IF;
  IF v_size IN ('medium','orta') THEN RETURN 'medium'; END IF;
  IF v_size IN ('large','buyuk') THEN RETURN 'large'; END IF;
  IF v_size IN ('tiny','minik') THEN RETURN 'tiny'; END IF;
  IF v_size IN ('huge','cokbuyuk') THEN RETURN 'huge'; END IF;
  IF v_size IN ('gargantuan','devasa') THEN RETURN 'gargantuan'; END IF;

  v_race:=regexp_replace(
    translate(lower(coalesce(p_character->>'race',p_character->>'species','')),'ıçöşğü','icossu'),
    '[^a-z]+','','g'
  );
  IF v_race IN ('halfling','bucukluk','gnome','gnom','goblin','kobold','fairy','peri') THEN
    RETURN 'small';
  END IF;
  IF v_race IN (
    'human','insan','dwarf','cuce','elf','highelf','woodelf','darkelf',
    'yarield','halfelf','halforc','yariork','tiefling','dragonborn','ejderdogan',
    'aasimar','genasi','goliath','aarakocra','kenku','lizardfolk','yuan ti',
    'triton','tortle','firbolg','bugbear','hobgoblin','orc','tabaxi','satyr','yuanti',
    'shifter','warforged','changeling','kalashtar','harengon','owlin'
  ) THEN
    RETURN 'medium';
  END IF;
  RETURN NULL;
END;
$fn$;

CREATE OR REPLACE FUNCTION gm_s02.character_weapon_heavy_disadvantage(
  p_character jsonb,
  p_weapon jsonb
) RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
SET search_path=pg_catalog,gm_s02
AS $fn$
BEGIN
  IF NOT (coalesce(p_weapon->'properties','[]'::jsonb) ? 'H') THEN RETURN false; END IF;
  RETURN gm_s02.character_size_category(p_character)='small';
END;
$fn$;

ALTER FUNCTION gm_s02.weapon_ammunition_family(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.ammunition_family(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.find_weapon_ammunition(jsonb,jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_size_category(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_weapon_heavy_disadvantage(jsonb,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.weapon_ammunition_family(jsonb) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION gm_s02.ammunition_family(jsonb) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION gm_s02.find_weapon_ammunition(jsonb,jsonb) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION gm_s02.character_size_category(jsonb) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION gm_s02.character_weapon_heavy_disadvantage(jsonb,jsonb) FROM PUBLIC,anon,authenticated;

-- Patch the authoritative attack receipt only after the original V5 endpoint
-- and the armor-roll patch are present. The player never submits an ammo ID,
-- character size, or disadvantage flag: all are derived from the approved sheet.
DO $patch_weapon_rules$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  IF to_regprocedure('public.s02_roll_gm_weapon_attack_v1(text,text,integer)') IS NULL THEN
    RAISE NOTICE 'S-02 weapon attack RPC not installed in this fixture; helpers installed for the mixed V5 fixture.';
    RETURN;
  END IF;

  v_definition:=replace(
    pg_get_functiondef('public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure),
    E'\r',''
  );

  v_old:=E'  v_armor_rule_disadvantage boolean := false;';
  v_new:=v_old||E'\n  v_weapon_rule_disadvantage boolean := false;\n  v_wielder_size text;\n  v_ammunition_family text := '''';\n  v_ammunition jsonb;\n  v_ammunition_instance_id text := '''';\n  v_ammunition_name text := '''';';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_WEAPON_RULE_VARIABLE_ANCHOR_NOT_FOUND';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF jsonb_typeof(v_properties)<>''array'' THEN RAISE EXCEPTION ''S02_ATTACK_WEAPON_PROPERTIES_INVALID''; END IF;';
  v_new:=v_old||E'\n  v_ammunition_family:=gm_s02.weapon_ammunition_family(v_snapshot);\n'
    ||E'  IF v_ammunition_family=''unknown'' THEN RAISE EXCEPTION ''S02_ATTACK_AMMUNITION_FAMILY_UNSUPPORTED''; END IF;\n'
    ||E'  IF v_ammunition_family<>'''' THEN\n'
    ||E'    v_ammunition:=gm_s02.find_weapon_ammunition(v_inventory,v_snapshot);\n'
    ||E'    IF v_ammunition IS NULL THEN\n'
    ||E'      IF EXISTS (SELECT 1 FROM jsonb_array_elements(v_inventory->''items'') x(value)\n'
    ||E'          WHERE gm_s02.ammunition_family(x.value)<>''''\n'
    ||E'            AND coalesce(x.value->>''quantity'',''0'') ~ ''^[0-9]+$''\n'
    ||E'            AND (x.value->>''quantity'')::integer>0) THEN\n'
    ||E'        RAISE EXCEPTION ''S02_ATTACK_AMMUNITION_TYPE_MISMATCH'';\n'
    ||E'      END IF;\n'
    ||E'      RAISE EXCEPTION ''S02_ATTACK_AMMUNITION_REQUIRED'';\n'
    ||E'    END IF;\n'
    ||E'    v_ammunition_instance_id:=coalesce(v_ammunition->>''instanceId'',v_ammunition->>''instance_id'','''');\n'
    ||E'    v_ammunition_name:=left(coalesce(v_ammunition #>> ''{snapshot,name}'',v_ammunition->>''name'',''Mühimmat''),100);\n'
    ||E'  END IF;\n'
    ||E'  v_wielder_size:=gm_s02.character_size_category(v_sheet);\n'
    ||E'  IF v_properties ? ''H'' AND v_wielder_size IS NULL THEN RAISE EXCEPTION ''S02_ATTACK_WIELDER_SIZE_REQUIRED''; END IF;\n'
    ||E'  v_weapon_rule_disadvantage:=gm_s02.character_weapon_heavy_disadvantage(v_sheet,v_snapshot);';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_WEAPON_RULE_PROPERTIES_ANCHOR_NOT_FOUND';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  v_armor_rule_disadvantage := gm_s02.character_armor_roll_disadvantage(v_sheet,v_ability,NULL);\n'
    ||E'  IF v_armor_rule_disadvantage THEN\n'
    ||E'    v_mode := CASE WHEN v_mode=''advantage'' THEN ''normal'' ELSE ''disadvantage'' END;\n'
    ||E'  END IF;';
  v_new:=E'  v_armor_rule_disadvantage := gm_s02.character_armor_roll_disadvantage(v_sheet,v_ability,NULL);\n'
    ||E'  IF v_armor_rule_disadvantage OR v_weapon_rule_disadvantage THEN\n'
    ||E'    v_mode := CASE WHEN v_mode=''advantage'' THEN ''normal'' ELSE ''disadvantage'' END;\n'
    ||E'  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_WEAPON_RULE_MODE_ANCHOR_NOT_FOUND';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'      ''mode'',v_mode,''armor_rule_disadvantage'',v_armor_rule_disadvantage,\n'
    ||E'      ''encounter_id'',v_encounter.encounter_id,';
  v_new:=E'      ''mode'',v_mode,''armor_rule_disadvantage'',v_armor_rule_disadvantage,\n'
    ||E'      ''weapon_rule_disadvantage'',v_weapon_rule_disadvantage,\n'
    ||E'      ''wielder_size'',coalesce(v_wielder_size,''unknown''),\n'
    ||E'      ''ammunition_instance_id'',nullif(v_ammunition_instance_id,''''),\n'
    ||E'      ''ammunition_name'',nullif(v_ammunition_name,''''),\n'
    ||E'      ''ammunition_required'',(v_ammunition_family<>''''),\n'
    ||E'      ''ammunition_family'',nullif(v_ammunition_family,''unknown''),\n'
    ||E'      ''encounter_id'',v_encounter.encounter_id,';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_WEAPON_RULE_RESULT_ANCHOR_NOT_FOUND';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_weapon_rules$;

NOTIFY pgrst,'reload schema';
COMMIT;
