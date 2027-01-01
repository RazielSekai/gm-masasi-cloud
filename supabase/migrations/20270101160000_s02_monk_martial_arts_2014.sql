-- D&D 5e 2014 Monk Martial Arts: ability/damage die, unarmed strike receipts,
-- and the free bonus-action unarmed strike after the Attack action.
BEGIN;

-- D&D 5e 2014 Monk Martial Arts weapon eligibility and scaling.
CREATE OR REPLACE FUNCTION gm_s02.is_2014_monk_weapon(p_weapon jsonb)
RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
SET search_path='pg_catalog'
AS $function$
DECLARE
  v_snapshot jsonb:=coalesce(p_weapon->'snapshot','{}'::jsonb);
  v_properties jsonb;
  v_category text;
  v_kind text;
  v_name text;
  v_slot text;
BEGIN
  IF jsonb_typeof(p_weapon) IS DISTINCT FROM 'object'
     OR jsonb_typeof(v_snapshot) IS DISTINCT FROM 'object'
     OR coalesce(v_snapshot->>'category',p_weapon->>'category','')<>'weapon' THEN
    RETURN false;
  END IF;
  v_properties:=coalesce(v_snapshot->'properties',p_weapon->'properties','[]'::jsonb);
  IF jsonb_typeof(v_properties) IS DISTINCT FROM 'array' THEN RETURN false; END IF;
  v_category:=translate(lower(btrim(coalesce(v_snapshot->>'weaponCategory',p_weapon->>'weaponCategory',''))),'çğıöşü','cgiosu');
  v_kind:=upper(btrim(coalesce(v_snapshot->>'weaponKindCode',p_weapon->>'weaponKindCode','')));
  v_slot:=lower(btrim(coalesce(p_weapon->>'equippedSlot','')));
  v_name:=translate(lower(btrim(coalesce(v_snapshot->>'weaponSourceName',v_snapshot->>'name',p_weapon->>'name',''))),'çğıöşü','cgiosu');

  IF v_kind='R' OR v_slot='rangedweapon' OR v_category IN ('ranged','menzilli')
     OR v_properties ? 'A' OR v_properties ? 'ammunition'
     OR v_properties ? 'H' OR v_properties ? 'heavy'
     OR v_properties ? '2H' OR v_properties ? 'two-handed'
     OR v_properties ? 'two_handed'
     OR (jsonb_typeof(p_weapon->'twoHanded')='boolean' AND coalesce((p_weapon->>'twoHanded')::boolean,false)) THEN
    RETURN false;
  END IF;
  IF v_name IN ('shortsword','kisa kilic') THEN RETURN true; END IF;
  RETURN v_category IN ('simple','basit') AND coalesce(v_kind,'M')<>'R';
END;
$function$;
ALTER FUNCTION gm_s02.is_2014_monk_weapon(jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.is_2014_monk_weapon(jsonb) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION gm_s02.monk_martial_arts_eligible_2014(p_character jsonb)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SET search_path='pg_catalog','gm_s02'
AS $function$
DECLARE
  v_class text;
  v_items jsonb;
  v_item jsonb;
  v_slot text;
  v_quantity text;
BEGIN
  IF jsonb_typeof(p_character) IS DISTINCT FROM 'object' THEN RETURN false; END IF;
  v_class:=translate(lower(btrim(coalesce(p_character->>'class',''))),'çğıöşü','cgiosu');
  IF v_class NOT IN ('monk','kesis') THEN RETURN false; END IF;
  v_items:=p_character #> '{inventoryState,items}';
  IF jsonb_typeof(v_items) IS DISTINCT FROM 'array' THEN RETURN false; END IF;

  FOR v_item IN SELECT value FROM jsonb_array_elements(v_items)
  LOOP
    v_slot:=lower(btrim(coalesce(v_item->>'equippedSlot','')));
    v_quantity:=coalesce(nullif(v_item->>'quantity',''),'1');
    IF v_quantity !~ '^[0-9]{1,4}$' OR v_quantity::integer<1 THEN CONTINUE; END IF;

    IF v_slot IN ('armor','shield')
       OR lower(btrim(coalesce(v_item #>> '{snapshot,category}',v_item->>'category',''))) IN ('armor','shield','zırh','zirh','kalkan') THEN
      RETURN false;
    END IF;

    IF v_slot IN ('mainhand','offhand','rangedweapon') THEN
      IF coalesce(v_item #>> '{snapshot,category}',v_item->>'category','')<>'weapon'
         OR NOT gm_s02.is_2014_monk_weapon(v_item) THEN
        RETURN false;
      END IF;
    END IF;
  END LOOP;
  RETURN true;
END;
$function$;
ALTER FUNCTION gm_s02.monk_martial_arts_eligible_2014(jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.monk_martial_arts_eligible_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION gm_s02.monk_martial_arts_die_sides_2014(p_level integer)
RETURNS integer
LANGUAGE sql
IMMUTABLE
SET search_path='pg_catalog'
AS $function$
  SELECT CASE
    WHEN p_level BETWEEN 1 AND 4 THEN 4
    WHEN p_level BETWEEN 5 AND 10 THEN 6
    WHEN p_level BETWEEN 11 AND 16 THEN 8
    WHEN p_level BETWEEN 17 AND 20 THEN 10
    ELSE 0 END;
$function$;
ALTER FUNCTION gm_s02.monk_martial_arts_die_sides_2014(integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.monk_martial_arts_die_sides_2014(integer) FROM PUBLIC,anon,authenticated,service_role;

DO $patch_2014_monk_martial_arts$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  SELECT pg_get_functiondef(
    'public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure
  ) INTO v_definition;

  v_old:=$decl_anchor$  v_sneak_attack_use boolean := current_setting('gm_s02.use_sneak_attack',true) IS DISTINCT FROM 'false';$decl_anchor$;
  v_new:=v_old||E'\n  v_unarmed_strike boolean:=false;\n  v_martial_arts_active boolean:=false;\n  v_monk_weapon boolean:=false;\n  v_martial_arts_die_sides integer:=0;';
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_DECLARATION_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$weapon_id_anchor$    v_weapon_id:=v_match[5];$weapon_id_anchor$;
  v_new:=v_old||E'\n    v_unarmed_strike:=(v_weapon_id=''unarmed_strike'');';
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_MARKER_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$early_attack_anchor$  IF v_action_used THEN
    SELECT item.value INTO v_weapon
      FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_sheet #> '{inventoryState,items}')='array'
        THEN v_sheet #> '{inventoryState,items}' ELSE '[]'::jsonb END) item(value)
     WHERE coalesce(item.value->>'instanceId',item.value->>'instance_id')=v_weapon_id
     LIMIT 1;
    IF v_weapon IS NULL THEN
      RAISE EXCEPTION 'S02_ATTACK_WEAPON_NOT_EQUIPPED';
    ELSIF v_weapon->>'equippedSlot'='offHand' THEN
      IF v_bonus_action_used THEN
        RAISE EXCEPTION 'S02_ATTACK_BONUS_ACTION_ALREADY_USED';
      END IF;
    ELSE
      IF v_turn_attack_action_attacks_remaining<1 THEN
        RAISE EXCEPTION 'S02_ATTACK_ACTION_ALREADY_USED';
      END IF;
      IF gm_s02.weapon_has_loading_property(v_weapon)
         AND NOT gm_s02.character_ignores_crossbow_loading_2014(v_sheet,v_weapon,true)
         AND v_weapon_id=ANY(coalesce(v_turn_attack_action_loading_weapon_ids,ARRAY[]::text[])) THEN
        RAISE EXCEPTION 'S02_ATTACK_LOADING_PROPERTY_LIMIT_REACHED';
      END IF;
    END IF;
  END IF;
$early_attack_anchor$;
  v_new:=$early_attack_replacement$  IF v_action_used THEN
    IF v_unarmed_strike THEN
      v_weapon:=jsonb_build_object(
      'instanceId','unarmed_strike','quantity',1,'equippedSlot','mainHand','twoHanded',false,
      'snapshot',jsonb_build_object(
        'category','weapon','name','Silahsız Saldırı','weaponSourceName','Unarmed Strike',
        'weaponCategory','simple','weaponKindCode','M','damage','1d4',
        'damageType','bludgeoning','properties','[]'::jsonb,'magical',false,'effects','{}'::jsonb
      )
    );
      IF v_turn_attack_action_attacks_remaining=0 THEN
        IF NOT gm_s02.monk_martial_arts_eligible_2014(v_sheet) THEN
          RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_BONUS_NOT_AVAILABLE';
        END IF;
        IF NOT EXISTS (
          SELECT 1
            FROM unnest(coalesce(v_turn_attack_action_weapon_instance_ids,ARRAY[]::text[])) used_weapon(instance_id)
           WHERE used_weapon.instance_id='unarmed_strike'
              OR EXISTS (
                SELECT 1
                  FROM jsonb_array_elements(coalesce(v_sheet #> '{inventoryState,items}','[]'::jsonb)) item(value)
                 WHERE coalesce(item.value->>'instanceId',item.value->>'instance_id')=used_weapon.instance_id
                   AND gm_s02.is_2014_monk_weapon(item.value)
              )
        ) THEN
          RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_ATTACK_ACTION_REQUIRES_MONK_WEAPON';
        END IF;
      END IF;
    ELSE
    SELECT item.value INTO v_weapon
      FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_sheet #> '{inventoryState,items}')='array'
        THEN v_sheet #> '{inventoryState,items}' ELSE '[]'::jsonb END) item(value)
     WHERE coalesce(item.value->>'instanceId',item.value->>'instance_id')=v_weapon_id
     LIMIT 1;
    IF v_weapon IS NULL THEN
      RAISE EXCEPTION 'S02_ATTACK_WEAPON_NOT_EQUIPPED';
    ELSIF v_weapon->>'equippedSlot'='offHand' THEN
      IF v_bonus_action_used THEN
        RAISE EXCEPTION 'S02_ATTACK_BONUS_ACTION_ALREADY_USED';
      END IF;
    ELSE
      IF v_turn_attack_action_attacks_remaining<1 THEN
        RAISE EXCEPTION 'S02_ATTACK_ACTION_ALREADY_USED';
      END IF;
      IF gm_s02.weapon_has_loading_property(v_weapon)
         AND NOT gm_s02.character_ignores_crossbow_loading_2014(v_sheet,v_weapon,true)
         AND v_weapon_id=ANY(coalesce(v_turn_attack_action_loading_weapon_ids,ARRAY[]::text[])) THEN
        RAISE EXCEPTION 'S02_ATTACK_LOADING_PROPERTY_LIMIT_REACHED';
      END IF;
    END IF;
    END IF;
  END IF;
$early_attack_replacement$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_EARLY_ATTACK_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$weapon_lookup_anchor$  SELECT wi.item INTO v_weapon
    FROM jsonb_array_elements(v_inventory->'items') AS wi(item)
   WHERE coalesce(wi.item->>'instanceId',wi.item->>'instance_id')=v_weapon_id
   LIMIT 1;
  IF v_weapon IS NULL OR coalesce((v_weapon->>'quantity')::integer,0)<1
     OR coalesce(v_weapon->>'equippedSlot','') NOT IN ('mainHand','rangedWeapon','offHand') THEN
    RAISE EXCEPTION 'S02_ATTACK_WEAPON_NOT_EQUIPPED';
  END IF;
$weapon_lookup_anchor$;
  v_new:=$weapon_lookup_replacement$  IF v_unarmed_strike THEN
    v_weapon:=jsonb_build_object(
      'instanceId','unarmed_strike','quantity',1,'equippedSlot','mainHand','twoHanded',false,
      'snapshot',jsonb_build_object(
        'category','weapon','name','Silahsız Saldırı','weaponSourceName','Unarmed Strike',
        'weaponCategory','simple','weaponKindCode','M','damage','1d4',
        'damageType','bludgeoning','properties','[]'::jsonb,'magical',false,'effects','{}'::jsonb
      )
    );
  ELSE
  SELECT wi.item INTO v_weapon
    FROM jsonb_array_elements(v_inventory->'items') AS wi(item)
   WHERE coalesce(wi.item->>'instanceId',wi.item->>'instance_id')=v_weapon_id
   LIMIT 1;
  IF v_weapon IS NULL OR coalesce((v_weapon->>'quantity')::integer,0)<1
     OR coalesce(v_weapon->>'equippedSlot','') NOT IN ('mainHand','rangedWeapon','offHand') THEN
    RAISE EXCEPTION 'S02_ATTACK_WEAPON_NOT_EQUIPPED';
  END IF;
  END IF;
$weapon_lookup_replacement$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_WEAPON_LOOKUP_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$weapon_properties_anchor$  IF jsonb_typeof(v_properties)<>'array' THEN RAISE EXCEPTION 'S02_ATTACK_WEAPON_PROPERTIES_INVALID'; END IF;$weapon_properties_anchor$;
  v_new:=v_old||E'\n  v_martial_arts_active:=gm_s02.monk_martial_arts_eligible_2014(v_sheet);\n  v_monk_weapon:=NOT v_unarmed_strike AND gm_s02.is_2014_monk_weapon(v_weapon);\n  v_martial_arts_die_sides:=gm_s02.monk_martial_arts_die_sides_2014(v_level);\n  IF v_unarmed_strike AND v_level>=6\n     AND translate(lower(btrim(coalesce(v_sheet->>''class'',''''))),''çğıöşü'',''cgiosu'') IN (''monk'',''kesis'') THEN\n    v_damage_magical:=true;\n  END IF;';
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_PROPERTIES_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$range_anchor$  v_range_limited:=v_ranged OR v_thrown_attack;$range_anchor$;
  v_new:=v_old||E'\n  IF v_unarmed_strike THEN\n'
    ||E'    v_range_grid:=gm_s02.scene_grid_distance_internal_2014(v_room.id,v_encounter.encounter_id,v_member::text,v_target_id);\n'
    ||E'    IF coalesce(v_range_grid->>''status'','''')<>''ok'' OR coalesce(v_range_grid->>''distance_feet'','''') !~ ''^[0-9]+$'' THEN\n'
    ||E'      RAISE EXCEPTION ''S02_ATTACK_UNARMED_GRID_DISTANCE_UNAVAILABLE'';\n'
    ||E'    END IF;\n'
    ||E'    v_target_distance_ft:=(v_range_grid->>''distance_feet'')::integer;\n'
    ||E'    IF v_target_distance_ft>5 THEN RAISE EXCEPTION ''S02_ATTACK_UNARMED_TARGET_OUTSIDE_REACH''; END IF;\n'
    ||E'  END IF;';
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_RANGE_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$bonus_action_anchor$  v_bonus_action_attack:=v_weapon->>'equippedSlot'='offHand';
  IF v_bonus_action_attack THEN
    IF NOT v_action_used THEN RAISE EXCEPTION 'S02_ATTACK_BONUS_ACTION_REQUIRES_ATTACK_ACTION'; END IF;
    IF v_bonus_action_used THEN RAISE EXCEPTION 'S02_ATTACK_BONUS_ACTION_ALREADY_USED'; END IF;
    IF NOT v_turn_two_weapon_attack_eligible
       OR (v_turn_attack_weapon_instance_id IS NULL AND cardinality(coalesce(v_turn_attack_action_weapon_instance_ids,ARRAY[]::text[]))=0)
       OR v_turn_attack_weapon_instance_id=v_weapon_id
       OR v_weapon_id=ANY(coalesce(v_turn_attack_action_weapon_instance_ids,ARRAY[]::text[])) THEN
      RAISE EXCEPTION 'S02_ATTACK_TWO_WEAPON_BONUS_NOT_ELIGIBLE';
    END IF;
    IF NOT gm_s02.weapon_is_melee_one_handed(v_weapon)
       OR (NOT gm_s02.character_has_dual_wielder_feat(v_sheet)
           AND NOT gm_s02.weapon_has_light_property(v_weapon)) THEN
      RAISE EXCEPTION 'S02_ATTACK_OFFHAND_WEAPON_INVALID';
    END IF;
  ELSE
    IF v_action_used AND v_turn_attack_action_attacks_remaining<1 THEN
      RAISE EXCEPTION 'S02_ATTACK_ACTION_ALREADY_USED';
    END IF;
  END IF;
$bonus_action_anchor$;
  v_new:=$bonus_action_replacement$  v_bonus_action_attack:=v_weapon->>'equippedSlot'='offHand'
    OR (v_unarmed_strike AND v_action_used AND v_turn_attack_action_attacks_remaining=0);
  IF v_bonus_action_attack THEN
    IF NOT v_action_used THEN RAISE EXCEPTION 'S02_ATTACK_BONUS_ACTION_REQUIRES_ATTACK_ACTION'; END IF;
    IF v_bonus_action_used THEN RAISE EXCEPTION 'S02_ATTACK_BONUS_ACTION_ALREADY_USED'; END IF;
    IF v_unarmed_strike THEN
      IF NOT v_martial_arts_active OR v_turn_attack_action_attacks_remaining<>0
         OR NOT EXISTS (
           SELECT 1
             FROM unnest(coalesce(v_turn_attack_action_weapon_instance_ids,ARRAY[]::text[])) used_weapon(instance_id)
            WHERE used_weapon.instance_id='unarmed_strike'
               OR EXISTS (
                 SELECT 1
                   FROM jsonb_array_elements(coalesce(v_sheet #> '{inventoryState,items}','[]'::jsonb)) item(value)
                  WHERE coalesce(item.value->>'instanceId',item.value->>'instance_id')=used_weapon.instance_id
                    AND gm_s02.is_2014_monk_weapon(item.value)
               )
         ) THEN
        RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_BONUS_ATTACK_NOT_ELIGIBLE';
      END IF;
    ELSE
      IF NOT v_turn_two_weapon_attack_eligible
         OR (v_turn_attack_weapon_instance_id IS NULL AND cardinality(coalesce(v_turn_attack_action_weapon_instance_ids,ARRAY[]::text[]))=0)
         OR v_turn_attack_weapon_instance_id=v_weapon_id
         OR v_weapon_id=ANY(coalesce(v_turn_attack_action_weapon_instance_ids,ARRAY[]::text[])) THEN
        RAISE EXCEPTION 'S02_ATTACK_TWO_WEAPON_BONUS_NOT_ELIGIBLE';
      END IF;
      IF NOT gm_s02.weapon_is_melee_one_handed(v_weapon)
         OR (NOT gm_s02.character_has_dual_wielder_feat(v_sheet)
             AND NOT gm_s02.weapon_has_light_property(v_weapon)) THEN
        RAISE EXCEPTION 'S02_ATTACK_OFFHAND_WEAPON_INVALID';
      END IF;
    END IF;
  ELSE
    IF v_action_used AND v_turn_attack_action_attacks_remaining<1 THEN
      RAISE EXCEPTION 'S02_ATTACK_ACTION_ALREADY_USED';
    END IF;
  END IF;
$bonus_action_replacement$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_BONUS_ACTION_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$ability_anchor$  v_ability:=CASE WHEN v_ranged THEN 'dex'
    WHEN v_finesse AND
      coalesce((v_sheet->'abilityScores'->>'dex')::integer,10)>
      coalesce((v_sheet->'abilityScores'->>'str')::integer,10) THEN 'dex'
    ELSE 'str' END;
$ability_anchor$;
  v_new:=$ability_replacement$  v_ability:=CASE
    WHEN v_martial_arts_active AND (v_unarmed_strike OR v_monk_weapon) THEN 'dex'
    WHEN v_ranged THEN 'dex'
    WHEN v_finesse AND
      coalesce((v_sheet->'abilityScores'->>'dex')::integer,10)>
      coalesce((v_sheet->'abilityScores'->>'str')::integer,10) THEN 'dex'
    ELSE 'str' END;
$ability_replacement$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_ABILITY_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$proficiency_anchor$  v_proficient:=EXISTS (
    SELECT 1 FROM jsonb_array_elements_text(coalesce(v_sheet->'weaponProficiencies','[]'::jsonb)) p(value)
     WHERE lower(p.value) IN ('all','tüm silahlar','tum silahlar')
        OR lower(p.value) LIKE '%'||lower(v_weapon_name)||'%'
        OR lower(p.value) LIKE '%'||lower(coalesce(v_snapshot->>'weaponSourceName',''))||'%'
  ) OR EXISTS (
    SELECT 1 FROM jsonb_array_elements_text(coalesce(v_sheet->'classWeaponProficiencies','[]'::jsonb)) p(value)
     WHERE lower(p.value) IN ('all','tüm silahlar','tum silahlar')
        OR lower(p.value) LIKE '%'||lower(v_weapon_name)||'%'
        OR lower(p.value) LIKE '%'||lower(coalesce(v_snapshot->>'weaponSourceName',''))||'%'
  );
$proficiency_anchor$;
  v_new:=$proficiency_replacement$  v_proficient:=v_unarmed_strike OR EXISTS (
    SELECT 1 FROM jsonb_array_elements_text(coalesce(v_sheet->'weaponProficiencies','[]'::jsonb)) p(value)
     WHERE lower(p.value) IN ('all','tüm silahlar','tum silahlar')
        OR lower(p.value) LIKE '%'||lower(v_weapon_name)||'%'
        OR lower(p.value) LIKE '%'||lower(coalesce(v_snapshot->>'weaponSourceName',''))||'%'
  ) OR EXISTS (
    SELECT 1 FROM jsonb_array_elements_text(coalesce(v_sheet->'classWeaponProficiencies','[]'::jsonb)) p(value)
     WHERE lower(p.value) IN ('all','tüm silahlar','tum silahlar')
        OR lower(p.value) LIKE '%'||lower(v_weapon_name)||'%'
        OR lower(p.value) LIKE '%'||lower(coalesce(v_snapshot->>'weaponSourceName',''))||'%'
  );
$proficiency_replacement$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_PROFICIENCY_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$two_weapon_anchor$    v_two_weapon_attack_eligible:=gm_s02.two_weapon_attack_eligible(v_sheet,v_weapon_id);$two_weapon_anchor$;
  v_new:=$two_weapon_replacement$    v_two_weapon_attack_eligible:=CASE WHEN v_unarmed_strike THEN false ELSE gm_s02.two_weapon_attack_eligible(v_sheet,v_weapon_id) END;$two_weapon_replacement$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_TWO_WEAPON_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$loading_anchor$    v_weapon_loading:=gm_s02.weapon_has_loading_property(v_weapon)$loading_anchor$;
  v_new:=$loading_replacement$    v_weapon_loading:=NOT v_unarmed_strike AND gm_s02.weapon_has_loading_property(v_weapon)$loading_replacement$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_LOADING_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$grip_anchor$  v_grip_state:=gm_s02.resolve_weapon_hand_usage(v_inventory,v_weapon);$grip_anchor$;
  v_new:=$grip_replacement$  IF v_unarmed_strike THEN
    v_grip_state:=jsonb_build_object('uses_two_hands',false,'versatile_grip',false);
  ELSE
    v_grip_state:=gm_s02.resolve_weapon_hand_usage(v_inventory,v_weapon);
  END IF;$grip_replacement$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_GRIP_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$dueling_anchor$  v_dueling:=NOT v_ranged AND NOT v_has_offhand AND NOT v_requires_two_hands
    AND v_weapon->>'equippedSlot'='mainHand'$dueling_anchor$;
  v_new:=$dueling_replacement$  v_dueling:=NOT v_unarmed_strike AND NOT v_ranged AND NOT v_has_offhand AND NOT v_requires_two_hands
    AND v_weapon->>'equippedSlot'='mainHand'$dueling_replacement$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_DUELING_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$damage_anchor$  v_damage_flat:=CASE WHEN v_bonus_action_attack AND NOT v_two_weapon_fighting
      THEN least(v_modifier,0) ELSE v_modifier END
    + CASE WHEN coalesce(v_weapon->'appliedEffects'->>'damageBonusFlat','') ~ '^-?[0-9]{1,3}$'
       THEN (v_weapon->'appliedEffects'->>'damageBonusFlat')::integer ELSE 0 END
    + CASE WHEN coalesce(v_snapshot->'effects'->>'damageBonusFlat','') ~ '^-?[0-9]{1,3}$'
       THEN (v_snapshot->'effects'->>'damageBonusFlat')::integer ELSE 0 END
    + CASE WHEN v_dueling THEN 2 ELSE 0 END;

  v_damage_formula:=coalesce(v_snapshot->>'damage','');
  IF v_versatile_grip AND coalesce(v_snapshot->>'versatileDamage','')<>'' THEN
    v_damage_formula:=v_snapshot->>'versatileDamage';
  END IF;
  v_dice_match:=regexp_match(v_damage_formula,'^([1-9][0-9]?)d([1-9][0-9]*)$');
  IF v_dice_match IS NULL THEN RAISE EXCEPTION 'S02_ATTACK_WEAPON_DAMAGE_FORMULA_UNSUPPORTED'; END IF;
  v_dice_count:=v_dice_match[1]::integer;
  v_dice_sides:=v_dice_match[2]::integer;
  IF v_dice_count>10 OR v_dice_sides NOT IN (4,6,8,10,12,20) THEN
    RAISE EXCEPTION 'S02_ATTACK_WEAPON_DAMAGE_FORMULA_UNSUPPORTED';
  END IF;

$damage_anchor$;
  v_new:=$damage_replacement$  v_damage_flat:=CASE
      WHEN v_unarmed_strike AND NOT v_martial_arts_active THEN 1+v_modifier
      WHEN v_bonus_action_attack AND NOT v_unarmed_strike AND NOT v_two_weapon_fighting
        THEN least(v_modifier,0)
      ELSE v_modifier END
    + CASE WHEN coalesce(v_weapon->'appliedEffects'->>'damageBonusFlat','') ~ '^-?[0-9]{1,3}$'
       THEN (v_weapon->'appliedEffects'->>'damageBonusFlat')::integer ELSE 0 END
    + CASE WHEN coalesce(v_snapshot->'effects'->>'damageBonusFlat','') ~ '^-?[0-9]{1,3}$'
       THEN (v_snapshot->'effects'->>'damageBonusFlat')::integer ELSE 0 END
    + CASE WHEN v_dueling THEN 2 ELSE 0 END;

  v_damage_formula:=coalesce(v_snapshot->>'damage','');
  IF v_versatile_grip AND coalesce(v_snapshot->>'versatileDamage','')<>'' THEN
    v_damage_formula:=v_snapshot->>'versatileDamage';
  END IF;
  IF v_martial_arts_active AND (v_unarmed_strike OR v_monk_weapon) THEN
    v_damage_formula:='1d'||v_martial_arts_die_sides::text;
  END IF;
  v_dice_match:=regexp_match(v_damage_formula,'^([1-9][0-9]?)d([1-9][0-9]*)$');
  IF v_dice_match IS NULL THEN RAISE EXCEPTION 'S02_ATTACK_WEAPON_DAMAGE_FORMULA_UNSUPPORTED'; END IF;
  v_dice_count:=v_dice_match[1]::integer;
  v_dice_sides:=v_dice_match[2]::integer;
  IF v_unarmed_strike AND NOT v_martial_arts_active THEN
    v_dice_count:=0;
  END IF;
  IF v_dice_count>10 OR v_dice_sides NOT IN (4,6,8,10,12,20) THEN
    RAISE EXCEPTION 'S02_ATTACK_WEAPON_DAMAGE_FORMULA_UNSUPPORTED';
  END IF;

$damage_replacement$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_DAMAGE_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$receipt_anchor$      'weapon_instance_id',v_weapon_id,'weapon_name',v_weapon_name,$receipt_anchor$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_RECEIPT_ANCHOR_MISSING'; END IF;

  v_old:=$receipt_finalize_anchor$  INSERT INTO gm_s02.receipts(id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at)$receipt_finalize_anchor$;
  v_new:=E'  v_request_result:=jsonb_set(v_request_result,''{result}'',\n'
    ||E'    (v_request_result->''result'')||jsonb_build_object(\n'
    ||E'      ''martial_arts_applied'',v_martial_arts_active AND (v_unarmed_strike OR v_monk_weapon),\n'
    ||E'      ''martial_arts_die'',CASE WHEN v_martial_arts_active AND (v_unarmed_strike OR v_monk_weapon) THEN ''d''||v_martial_arts_die_sides::text ELSE NULL END,\n'
    ||E'      ''unarmed_strike'',v_unarmed_strike,\n'
    ||E'      ''monk_bonus_unarmed_attack'',v_unarmed_strike AND v_bonus_action_attack\n'
    ||E'    ),true);\n' || v_old;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_RECEIPT_FINALIZE_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$formula_anchor$      'damage_dice_formula',v_damage_formula,$formula_anchor$;
  v_new:=$formula_replacement$      'damage_dice_formula',CASE WHEN v_unarmed_strike AND NOT v_martial_arts_active THEN '1+STR' ELSE v_damage_formula END,$formula_replacement$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_FORMULA_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_2014_monk_martial_arts$;

-- The normal attack receipt trigger treats every bonus-action attack as a
-- Two-Weapon Fighting strike. Allow the separate, server-approved Monk bonus
-- unarmed strike, but keep the same one-bonus-action-per-turn lock.
DO $patch_2014_monk_bonus_attack_owner$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  SELECT pg_get_functiondef(
    'gm_combat.consume_attack_action_before_receipt_apply_v1()'::regprocedure
  ) INTO v_definition;

  v_old:=$trigger_decl_anchor$  v_loading_ids text[];$trigger_decl_anchor$;
  v_new:=v_old||E'\n  v_monk_bonus_unarmed boolean:=false;';
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'S02_MONK_BONUS_TRIGGER_DECLARATION_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$trigger_validation_anchor$     OR coalesce(NEW.result->>'weapon_loading','false') NOT IN ('true','false') THEN$trigger_validation_anchor$;
  v_new:=$trigger_validation_replacement$     OR coalesce(NEW.result->>'weapon_loading','false') NOT IN ('true','false')
     OR coalesce(NEW.result->>'monk_bonus_unarmed_attack','false') NOT IN ('true','false') THEN$trigger_validation_replacement$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'S02_MONK_BONUS_TRIGGER_VALIDATION_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$trigger_flag_anchor$  v_bonus_action_attack:=(NEW.result->>'bonus_action_attack')::boolean;$trigger_flag_anchor$;
  v_new:=v_old||E'\n  v_monk_bonus_unarmed:=coalesce((NEW.result->>''monk_bonus_unarmed_attack'')::boolean,false);';
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'S02_MONK_BONUS_TRIGGER_FLAG_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$trigger_bonus_branch_anchor$  IF v_bonus_action_attack THEN
    IF NOT v_turn.action_used
       OR v_turn.bonus_action_used
       OR NOT v_turn.two_weapon_attack_eligible
       OR (
         v_turn.attack_action_weapon_instance_id IS NULL
         AND cardinality(v_weapon_ids)=0
       )
       OR v_weapon_instance_id IS NULL
       OR v_weapon_instance_id=v_turn.attack_action_weapon_instance_id
       OR v_weapon_instance_id=ANY(v_weapon_ids)
       OR v_two_weapon_eligible THEN
      RAISE EXCEPTION 'V5_TWO_WEAPON_BONUS_ACTION_NOT_ELIGIBLE';
    END IF;
    UPDATE gm_combat.turn_economy
       SET bonus_action_used=true,revision=revision+1,updated_at=clock_timestamp()
     WHERE encounter_id=v_encounter_id AND room_id=NEW.room_id;
$trigger_bonus_branch_anchor$;
  v_new:=$trigger_bonus_branch_replacement$  IF v_bonus_action_attack THEN
    IF v_monk_bonus_unarmed THEN
      IF NOT v_turn.action_used
         OR v_turn.bonus_action_used
         OR v_turn.attack_action_attacks_remaining<>0
         OR cardinality(v_weapon_ids)=0
         OR v_weapon_instance_id IS DISTINCT FROM 'unarmed_strike'
         OR v_two_weapon_eligible THEN
        RAISE EXCEPTION 'V5_MONK_MARTIAL_ARTS_BONUS_ACTION_NOT_ELIGIBLE';
      END IF;
    ELSE
      IF NOT v_turn.action_used
         OR v_turn.bonus_action_used
         OR NOT v_turn.two_weapon_attack_eligible
         OR (
           v_turn.attack_action_weapon_instance_id IS NULL
           AND cardinality(v_weapon_ids)=0
         )
         OR v_weapon_instance_id IS NULL
         OR v_weapon_instance_id=v_turn.attack_action_weapon_instance_id
         OR v_weapon_instance_id=ANY(v_weapon_ids)
         OR v_two_weapon_eligible THEN
        RAISE EXCEPTION 'V5_TWO_WEAPON_BONUS_ACTION_NOT_ELIGIBLE';
      END IF;
    END IF;
    UPDATE gm_combat.turn_economy
       SET bonus_action_used=true,revision=revision+1,updated_at=clock_timestamp()
     WHERE encounter_id=v_encounter_id AND room_id=NEW.room_id;
$trigger_bonus_branch_replacement$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'S02_MONK_BONUS_TRIGGER_BRANCH_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_2014_monk_bonus_attack_owner$;

ALTER FUNCTION public.s02_roll_gm_weapon_attack_v1(text,text,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_roll_gm_weapon_attack_v1(text,text,integer) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_weapon_attack_v1(text,text,integer) TO authenticated;

NOTIFY pgrst,'reload schema';

COMMIT;
