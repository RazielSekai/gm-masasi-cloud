BEGIN;

-- PHB 2014 Crossbow Expert ignores the Loading property of crossbows.
-- The exemption is derived from the GM-approved sheet and server-computed proficiency.
CREATE OR REPLACE FUNCTION gm_s02.character_ignores_crossbow_loading_2014(
  p_character jsonb,
  p_weapon jsonb,
  p_weapon_proficient boolean
) RETURNS boolean
LANGUAGE sql
IMMUTABLE
SET search_path='pg_catalog'
AS $function$
  SELECT coalesce(p_weapon_proficient,false)
     AND coalesce(p_weapon #>> '{snapshot,category}',p_weapon->>'category','')='weapon'
     AND (
       translate(lower(concat_ws(' ',
         coalesce(p_weapon->>'name',''),
         coalesce(p_weapon->>'catalogId',''),
         coalesce(p_weapon->>'id',''),
         coalesce(p_weapon #>> '{snapshot,name}',''),
         coalesce(p_weapon #>> '{snapshot,weaponSourceName}',''),
         coalesce(p_weapon #>> '{snapshot,id}','')
       )),'çğıöşü','cgiosu') LIKE '%crossbow%'
       OR translate(lower(concat_ws(' ',
         coalesce(p_weapon->>'name',''),
         coalesce(p_weapon->>'catalogId',''),
         coalesce(p_weapon->>'id',''),
         coalesce(p_weapon #>> '{snapshot,name}',''),
         coalesce(p_weapon #>> '{snapshot,weaponSourceName}',''),
         coalesce(p_weapon #>> '{snapshot,id}','')
       )),'çğıöşü','cgiosu') LIKE '%arbalet%'
     )
     AND (
       EXISTS (
         SELECT 1
           FROM jsonb_array_elements(
             CASE WHEN jsonb_typeof(p_character->'featChoices')='array'
               THEN p_character->'featChoices' ELSE '[]'::jsonb END
           ) feat(value)
          WHERE coalesce(feat.value->>'featId','')='feat_phb_2014_crossbow_expert'
             OR coalesce(feat.value->>'id','')='feat_phb_2014_crossbow_expert'
             OR coalesce(feat.value->>'legacyId','')='crossbow_expert'
             OR translate(lower(coalesce(feat.value->>'featName',feat.value->>'name','')),
                  'çğıöşü','cgiosu') IN ('crossbow expert','arbalet uzmani')
       )
       OR EXISTS (
         SELECT 1
           FROM jsonb_array_elements(
             CASE WHEN jsonb_typeof(p_character->'asiChoices')='array'
               THEN p_character->'asiChoices' ELSE '[]'::jsonb END
           ) feat(value)
          WHERE coalesce(feat.value->>'type','')='feat'
            AND (
              coalesce(feat.value->>'featId','')='feat_phb_2014_crossbow_expert'
              OR coalesce(feat.value->>'id','')='feat_phb_2014_crossbow_expert'
              OR coalesce(feat.value->>'legacyId','')='crossbow_expert'
              OR translate(lower(coalesce(feat.value->>'featName',feat.value->>'name','')),
                   'çğıöşü','cgiosu') IN ('crossbow expert','arbalet uzmani')
            )
       )
       OR (
         lower(coalesce(p_character->>'race',''))='human'
         AND lower(coalesce(p_character->>'raceVariant',''))='variant'
         AND (
           coalesce(p_character->>'humanFeat','')='feat_phb_2014_crossbow_expert'
           OR coalesce(p_character->>'humanFeat','')='crossbow_expert'
           OR translate(lower(coalesce(p_character->>'humanFeat','')),
                'çğıöşü','cgiosu') IN ('crossbow expert','arbalet uzmani')
         )
       )
     );
$function$;

ALTER FUNCTION gm_s02.character_ignores_crossbow_loading_2014(jsonb,jsonb,boolean) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.character_ignores_crossbow_loading_2014(jsonb,jsonb,boolean)
  FROM PUBLIC,anon,authenticated,service_role;

-- Replace the server-derived Loading evidence without changing the attack receipt contract.
DO $patch_s02_crossbow_expert_loading$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  IF to_regprocedure('public.s02_roll_gm_weapon_attack_v1(text,text,integer)') IS NULL THEN
    RAISE EXCEPTION 'S02_CROSSBOW_EXPERT_ATTACK_RPC_REQUIRED';
  END IF;

  v_definition:=replace(
    pg_get_functiondef('public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure),
    E'\r',''
  );

  v_old:=E'    v_weapon_loading:=gm_s02.weapon_has_loading_property(v_weapon);';
  v_new:=E'    v_weapon_loading:=gm_s02.weapon_has_loading_property(v_weapon)\n'
    ||E'      AND NOT gm_s02.character_ignores_crossbow_loading_2014(v_sheet,v_weapon,v_proficient);';

  IF position(v_old IN v_definition)>0 THEN
    v_definition:=replace(v_definition,v_old,v_new);
  ELSIF position('character_ignores_crossbow_loading_2014(v_sheet,v_weapon,v_proficient)' IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_CROSSBOW_EXPERT_LOADING_ANCHOR_NOT_FOUND';
  END IF;

  -- The pre-roll guard must honor the same exemption as the committed receipt.
  v_old:='      IF gm_s02.weapon_has_loading_property(v_weapon)'||chr(10)
    ||'         AND v_weapon_id=ANY(coalesce(v_turn_attack_action_loading_weapon_ids,ARRAY[]::text[])) THEN';
  v_new:='      IF gm_s02.weapon_has_loading_property(v_weapon)'||chr(10)
    ||'         AND NOT gm_s02.character_ignores_crossbow_loading_2014(v_sheet,v_weapon,true)'||chr(10)
    ||'         AND v_weapon_id=ANY(coalesce(v_turn_attack_action_loading_weapon_ids,ARRAY[]::text[])) THEN';

  IF position(v_old IN v_definition)>0 THEN
    v_definition:=replace(v_definition,v_old,v_new);
  ELSIF position('NOT gm_s02.character_ignores_crossbow_loading_2014(v_sheet,v_weapon,v_proficient)' IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_CROSSBOW_EXPERT_LOADING_GUARD_ANCHOR_NOT_FOUND';
  END IF;

  -- The early gate runs before v_proficient is calculated. It lets only the feat +
  -- crossbow combination reach the later check; the real proficiency is enforced
  -- immediately before dice are generated.
  v_old:='  v_natural_a:=1+floor(random()*20)::integer;';
  v_new:='  IF gm_s02.weapon_has_loading_property(v_weapon)'||chr(10)
    ||'     AND v_weapon_id=ANY(coalesce(v_turn_attack_action_loading_weapon_ids,ARRAY[]::text[]))'||chr(10)
    ||'     AND NOT gm_s02.character_ignores_crossbow_loading_2014(v_sheet,v_weapon,v_proficient) THEN'||chr(10)
    ||'    RAISE EXCEPTION ''S02_ATTACK_LOADING_PROPERTY_LIMIT_REACHED'';'||chr(10)
    ||'  END IF;'||chr(10)||v_old;

  IF position(v_old IN v_definition)>0 THEN
    v_definition:=replace(v_definition,v_old,v_new);
  ELSIF position('AND NOT gm_s02.character_ignores_crossbow_loading_2014(v_sheet,v_weapon,v_proficient) THEN' IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_CROSSBOW_EXPERT_PROFICIENCY_GUARD_ANCHOR_NOT_FOUND';
  END IF;

  EXECUTE v_definition;
END;
$patch_s02_crossbow_expert_loading$;

NOTIFY pgrst,'reload schema';
COMMIT;
