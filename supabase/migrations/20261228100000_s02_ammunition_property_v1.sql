BEGIN;

-- D&D 5e 2014 Ammunition property. Only property A requires ammunition;
-- weapon kind R alone (for example, Dart) is not enough.
CREATE OR REPLACE FUNCTION gm_s02.weapon_ammunition_family(p_weapon jsonb)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
SET search_path='pg_catalog'
AS $function$
DECLARE
  v_properties jsonb:=coalesce(p_weapon->'properties','[]'::jsonb);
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
    )),'ıçöşğü','icosgu'),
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
$function$;

CREATE OR REPLACE FUNCTION gm_s02.ammunition_family(p_ammunition jsonb)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
SET search_path='pg_catalog'
AS $function$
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
    )),'ıçöşğü','icosgu'),
    '[^a-z0-9]+',' ','g'
  );
  IF v_name LIKE '%blowgun needle%' OR v_name LIKE '%needle%'
     OR v_name LIKE '%uflemeli igne%' OR v_name LIKE '%igne tufek%' THEN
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
$function$;

CREATE OR REPLACE FUNCTION gm_s02.find_weapon_ammunition(
  p_inventory jsonb,
  p_weapon jsonb
) RETURNS jsonb
LANGUAGE plpgsql
IMMUTABLE
SET search_path='pg_catalog','gm_s02'
AS $function$
DECLARE
  v_family text;
  v_item jsonb;
BEGIN
  v_family:=gm_s02.weapon_ammunition_family(p_weapon);
  IF v_family='' THEN RETURN NULL; END IF;
  IF v_family='unknown' THEN
    RAISE EXCEPTION 'S02_ATTACK_AMMUNITION_FAMILY_UNSUPPORTED';
  END IF;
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
$function$;

ALTER FUNCTION gm_s02.weapon_ammunition_family(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.ammunition_family(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.find_weapon_ammunition(jsonb,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.weapon_ammunition_family(jsonb) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION gm_s02.ammunition_family(jsonb) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION gm_s02.find_weapon_ammunition(jsonb,jsonb) FROM PUBLIC,anon,authenticated;

-- The attack RPC is patched after the existing 2014 armor + Heavy-size patches.
-- It reads the approved sheet and binds one matching ammunition stack into the
-- signed receipt; no client-supplied ammo ID, family or boolean is trusted.
DO $patch_s02_ammunition$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  IF to_regprocedure('public.s02_roll_gm_weapon_attack_v1(text,text,integer)') IS NULL THEN
    RAISE NOTICE 'S-02 weapon attack RPC not installed in this isolated fixture; ammo helpers are installed for the mixed V5 fixture.';
    RETURN;
  END IF;

  v_definition:=replace(
    pg_get_functiondef('public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure),
    E'\r',''
  );

  v_old:=E'  v_creature_size text := ''unknown'';';
  v_new:=v_old||E'\n  v_ammunition_family text := '''';\n  v_ammunition jsonb;\n  v_ammunition_instance_id text := '''';\n  v_ammunition_name text := '''';\n  v_ammunition_required boolean := false;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_AMMUNITION_VARIABLE_ANCHOR_NOT_FOUND';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF jsonb_typeof(v_properties)<>''array'' THEN RAISE EXCEPTION ''S02_ATTACK_WEAPON_PROPERTIES_INVALID''; END IF;';
  v_new:=v_old||E'\n'
    ||E'  v_ammunition_family:=gm_s02.weapon_ammunition_family(v_snapshot);\n'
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
    ||E'    v_ammunition_required:=true;\n'
    ||E'    v_ammunition_instance_id:=coalesce(v_ammunition->>''instanceId'',v_ammunition->>''instance_id'','''');\n'
    ||E'    v_ammunition_name:=left(coalesce(v_ammunition #>> ''{snapshot,name}'',v_ammunition->>''name'',''Mühimmat''),100);\n'
    ||E'  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_AMMUNITION_PROPERTY_ANCHOR_NOT_FOUND';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'      ''creature_size'',v_creature_size,\n'
    ||E'      ''encounter_id'',v_encounter.encounter_id,';
  v_new:=E'      ''creature_size'',v_creature_size,\n'
    ||E'      ''ammunition_required'',v_ammunition_required,\n'
    ||E'      ''ammunition_family'',nullif(v_ammunition_family,''unknown''),\n'
    ||E'      ''ammunition_instance_id'',nullif(v_ammunition_instance_id,''''),\n'
    ||E'      ''ammunition_name'',nullif(v_ammunition_name,''''),\n'
    ||E'      ''encounter_id'',v_encounter.encounter_id,';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_AMMUNITION_RECEIPT_ANCHOR_NOT_FOUND';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  v_dice_match:=regexp_match(v_damage_formula,''^([1-9][0-9]?)d([2-9][0-9]*)

NOTIFY pgrst,'reload schema';
COMMIT;
');';
  v_new:=E'  v_dice_match:=regexp_match(v_damage_formula,''^([1-9][0-9]?)d([1-9][0-9]*)

NOTIFY pgrst,'reload schema';
COMMIT;
');';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_D10_DAMAGE_FORMULA_ANCHOR_NOT_FOUND';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_s02_ammunition$;

NOTIFY pgrst,'reload schema';
COMMIT;
