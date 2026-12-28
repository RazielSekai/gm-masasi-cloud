BEGIN;

-- Small characters have disadvantage with Heavy weapons under the 2014 PHB.
-- Size is derived from the approved character sheet; no client mode flag is trusted.
CREATE OR REPLACE FUNCTION gm_s02.character_size_category(p_character jsonb)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
SET search_path = 'pg_catalog'
AS $function$
DECLARE
  v_size text := lower(btrim(coalesce(p_character->>'size','')));
  v_race text := lower(btrim(split_part(coalesce(
    p_character->>'race',
    p_character->>'species',
    p_character->>'ancestry',
    ''
  ),'·',1)));
BEGIN
  IF v_size IN ('minik','tiny') THEN RETURN 'tiny'; END IF;
  IF v_size IN ('küçük','kucuk','small') THEN RETURN 'small'; END IF;
  IF v_size IN ('orta','medium') THEN RETURN 'medium'; END IF;
  IF v_size IN ('büyük','buyuk','large') THEN RETURN 'large'; END IF;
  IF v_size IN ('çok büyük','cok buyuk','huge') THEN RETURN 'huge'; END IF;
  IF v_size IN ('devasa','gargantuan') THEN RETURN 'gargantuan'; END IF;

  -- Supported 2014 character lineages that are Small in the canonical catalog.
  IF v_race IN ('halfling','buçukluk','bucukluk','gnome','gnom','goblin','kobold') THEN
    RETURN 'small';
  END IF;

  -- Do not infer a custom lineage's size from its name.
  RETURN 'unknown';
END;
$function$;

CREATE OR REPLACE FUNCTION gm_s02.heavy_weapon_size_disadvantage(
  p_character jsonb,
  p_weapon jsonb
)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
SET search_path = 'pg_catalog','gm_s02'
AS $function$
  SELECT gm_s02.character_size_category(p_character) = 'small'
     AND EXISTS (
       SELECT 1
         FROM jsonb_array_elements_text(
           CASE
             WHEN jsonb_typeof(p_weapon #> '{snapshot,properties}') = 'array'
               THEN p_weapon #> '{snapshot,properties}'
             WHEN jsonb_typeof(p_weapon->'properties') = 'array'
               THEN p_weapon->'properties'
             ELSE '[]'::jsonb
           END
         ) property(value)
        WHERE upper(property.value) IN ('H','HEAVY','AĞIR','AGIR')
     );
$function$;

CREATE OR REPLACE FUNCTION gm_s02.resolve_attack_roll_mode(
  p_requested_mode text,
  p_has_disadvantage boolean
)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
SET search_path = 'pg_catalog'
AS $function$
DECLARE
  v_mode text := lower(coalesce(p_requested_mode,''));
BEGIN
  IF v_mode NOT IN ('normal','advantage','disadvantage') THEN
    RAISE EXCEPTION 'S02_ATTACK_ROLL_MODE_INVALID';
  END IF;
  IF NOT coalesce(p_has_disadvantage,false) THEN
    RETURN v_mode;
  END IF;
  IF v_mode='advantage' THEN RETURN 'normal'; END IF;
  RETURN 'disadvantage';
END;
$function$;

ALTER FUNCTION gm_s02.character_size_category(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.heavy_weapon_size_disadvantage(jsonb,jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.resolve_attack_roll_mode(text,boolean) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.character_size_category(jsonb) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION gm_s02.heavy_weapon_size_disadvantage(jsonb,jsonb) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION gm_s02.resolve_attack_roll_mode(text,boolean) FROM PUBLIC,anon,authenticated;

DO $patch_s02_heavy_weapon_size$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  IF to_regprocedure('public.s02_roll_gm_weapon_attack_v1(text,text,integer)') IS NULL THEN
    RAISE EXCEPTION 'S02_HEAVY_WEAPON_ATTACK_RPC_REQUIRED';
  END IF;

  v_definition := replace(
    pg_get_functiondef('public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure),
    E'\r',''
  );

  -- Preserve the unmodified GM-requested mode. All server-derived rule
  -- disadvantages are combined once, so advantage/disadvantage cancel correctly.
  v_old := E'  v_armor_rule_disadvantage boolean := false;';
  v_new := v_old || E'\n  v_requested_mode text := ''normal'';\n'
        || E'  v_heavy_weapon_rule_disadvantage boolean := false;\n'
        || E'  v_creature_size text := ''unknown'';';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_HEAVY_WEAPON_VARIABLE_ANCHOR_NOT_FOUND';
  END IF;
  v_definition := replace(v_definition,v_old,v_new);

  v_old := E'  v_mode:=lower(v_match[6]);';
  v_new := v_old || E'\n  v_requested_mode:=v_mode;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_HEAVY_WEAPON_REQUESTED_MODE_ANCHOR_NOT_FOUND';
  END IF;
  v_definition := replace(v_definition,v_old,v_new);

  v_old := E'  v_armor_rule_disadvantage := gm_s02.character_armor_roll_disadvantage(v_sheet,v_ability,NULL);\n'
        || E'  IF v_armor_rule_disadvantage THEN\n'
        || E'    v_mode := CASE WHEN v_mode=''advantage'' THEN ''normal'' ELSE ''disadvantage'' END;\n'
        || E'  END IF;';
  v_new := v_old || E'\n'
        || E'  v_creature_size := gm_s02.character_size_category(v_sheet);\n'
        || E'  v_heavy_weapon_rule_disadvantage := gm_s02.heavy_weapon_size_disadvantage(v_sheet,v_weapon);\n'
        || E'  v_mode := gm_s02.resolve_attack_roll_mode(\n'
        || E'    v_requested_mode,\n'
        || E'    v_armor_rule_disadvantage OR v_heavy_weapon_rule_disadvantage\n'
        || E'  );';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_HEAVY_WEAPON_MODE_ANCHOR_NOT_FOUND';
  END IF;
  v_definition := replace(v_definition,v_old,v_new);

  v_old := E'      ''mode'',v_mode,''armor_rule_disadvantage'',v_armor_rule_disadvantage,\n'
        || E'      ''encounter_id'',v_encounter.encounter_id,';
  v_new := E'      ''mode'',v_mode,''armor_rule_disadvantage'',v_armor_rule_disadvantage,\n'
        || E'      ''heavy_weapon_rule_disadvantage'',v_heavy_weapon_rule_disadvantage,\n'
        || E'      ''creature_size'',v_creature_size,\n'
        || E'      ''encounter_id'',v_encounter.encounter_id,';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_HEAVY_WEAPON_RESULT_ANCHOR_NOT_FOUND';
  END IF;
  v_definition := replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_s02_heavy_weapon_size$;

NOTIFY pgrst,'reload schema';
COMMIT;
