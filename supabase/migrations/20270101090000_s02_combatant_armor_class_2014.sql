-- D&D 5e 2014: calculate player AC from the approved sheet and persisted equipped items.
CREATE OR REPLACE FUNCTION gm_s02.character_armor_ac_effect_values_2014(p_effects jsonb,p_mechanics jsonb)
RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE
SET search_path TO 'pg_catalog'
AS $function$
DECLARE
  v_legacy jsonb := CASE WHEN jsonb_typeof(p_effects)='object' THEN p_effects ELSE '{}'::jsonb END;
  v_mechanic jsonb; v_params jsonb; v_fields jsonb; v_pair record; v_number numeric;
  v_ac numeric:=0; v_has_ac boolean:=false;
  v_sets jsonb:='{}'::jsonb; v_bonuses jsonb:='{}'::jsonb;
  v_has_sets boolean:=false; v_has_bonuses boolean:=false;
BEGIN
  FOR v_mechanic IN
    SELECT value FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(p_mechanics)='array' THEN p_mechanics ELSE '[]'::jsonb END
    ) x(value)
  LOOP
    IF v_mechanic->>'phase' IS DISTINCT FROM 'passive' THEN CONTINUE; END IF;
    v_params:=CASE WHEN jsonb_typeof(v_mechanic->'parameters')='object'
      THEN v_mechanic->'parameters' ELSE '{}'::jsonb END;
    IF v_mechanic->>'kind'='ability_score' THEN
      IF jsonb_typeof(v_params->'statSet')='object' THEN
        v_has_sets:=true;
        FOR v_pair IN SELECT key,value FROM jsonb_each(v_params->'statSet')
        LOOP
          IF jsonb_typeof(v_pair.value)='number' OR
             (jsonb_typeof(v_pair.value)='string' AND v_pair.value #>> '{}' ~ '^-?[0-9]+(\.[0-9]+)?$') THEN
            v_number:=(v_pair.value #>> '{}')::numeric;
            v_sets:=jsonb_set(v_sets,ARRAY[v_pair.key],
              to_jsonb(greatest(coalesce((v_sets->>v_pair.key)::numeric,v_number),v_number)),true);
          END IF;
        END LOOP;
      END IF;
      IF jsonb_typeof(v_params->'statBonus')='object' THEN
        v_has_bonuses:=true;
        FOR v_pair IN SELECT key,value FROM jsonb_each(v_params->'statBonus')
        LOOP
          IF jsonb_typeof(v_pair.value)='number' OR
             (jsonb_typeof(v_pair.value)='string' AND v_pair.value #>> '{}' ~ '^-?[0-9]+(\.[0-9]+)?$') THEN
            v_number:=(v_pair.value #>> '{}')::numeric;
            v_bonuses:=jsonb_set(v_bonuses,ARRAY[v_pair.key],
              to_jsonb(coalesce((v_bonuses->>v_pair.key)::numeric,0)+v_number),true);
          END IF;
        END LOOP;
      END IF;
    ELSIF v_mechanic->>'kind'='modifier' AND v_params ? 'acBonus' THEN
      v_has_ac:=true;
      IF coalesce(v_params->>'acBonus','') ~ '^-?[0-9]+(\.[0-9]+)?$' THEN
        v_ac:=v_ac+(v_params->>'acBonus')::numeric;
      END IF;
    ELSIF v_mechanic->>'kind'='special' THEN
      v_fields:=CASE WHEN jsonb_typeof(v_params->'fields')='object'
        THEN v_params->'fields' ELSE '{}'::jsonb END;
      IF v_fields ? 'acBonus' THEN
        v_has_ac:=true;
        IF coalesce(v_fields->>'acBonus','') ~ '^-?[0-9]+(\.[0-9]+)?$' THEN
          v_ac:=v_ac+(v_fields->>'acBonus')::numeric;
        END IF;
      END IF;
      IF jsonb_typeof(v_fields->'statSet')='object' THEN
        v_has_sets:=true;
        FOR v_pair IN SELECT key,value FROM jsonb_each(v_fields->'statSet')
        LOOP
          IF jsonb_typeof(v_pair.value)='number' OR
             (jsonb_typeof(v_pair.value)='string' AND v_pair.value #>> '{}' ~ '^-?[0-9]+(\.[0-9]+)?$') THEN
            v_number:=(v_pair.value #>> '{}')::numeric;
            v_sets:=jsonb_set(v_sets,ARRAY[v_pair.key],
              to_jsonb(greatest(coalesce((v_sets->>v_pair.key)::numeric,v_number),v_number)),true);
          END IF;
        END LOOP;
      END IF;
      IF jsonb_typeof(v_fields->'statBonus')='object' THEN
        v_has_bonuses:=true;
        FOR v_pair IN SELECT key,value FROM jsonb_each(v_fields->'statBonus')
        LOOP
          IF jsonb_typeof(v_pair.value)='number' OR
             (jsonb_typeof(v_pair.value)='string' AND v_pair.value #>> '{}' ~ '^-?[0-9]+(\.[0-9]+)?$') THEN
            v_number:=(v_pair.value #>> '{}')::numeric;
            v_bonuses:=jsonb_set(v_bonuses,ARRAY[v_pair.key],
              to_jsonb(coalesce((v_bonuses->>v_pair.key)::numeric,0)+v_number),true);
          END IF;
        END LOOP;
      END IF;
    END IF;
  END LOOP;

  IF NOT v_has_ac AND coalesce(v_legacy->>'acBonus','') ~ '^-?[0-9]+(\.[0-9]+)?$' THEN
    v_ac:=(v_legacy->>'acBonus')::numeric;
  END IF;
  IF NOT v_has_sets AND jsonb_typeof(v_legacy->'statSet')='object' THEN v_sets:=v_legacy->'statSet'; END IF;
  IF NOT v_has_bonuses AND jsonb_typeof(v_legacy->'statBonus')='object' THEN v_bonuses:=v_legacy->'statBonus'; END IF;
  RETURN jsonb_build_object('acBonus',v_ac,'statSet',v_sets,'statBonus',v_bonuses);
END;
$function$;

CREATE OR REPLACE FUNCTION gm_s02.character_armor_class_2014(p_character jsonb)
RETURNS integer
LANGUAGE plpgsql IMMUTABLE
SET search_path TO 'pg_catalog'
AS $function$
DECLARE
  v_items jsonb := CASE WHEN jsonb_typeof(p_character #> '{inventoryState,items}')='array'
    THEN p_character #> '{inventoryState,items}' ELSE '[]'::jsonb END;
  v_active_effects jsonb := CASE WHEN jsonb_typeof(p_character #> '{inventoryState,activeEffects}')='array'
    THEN p_character #> '{inventoryState,activeEffects}' ELSE '[]'::jsonb END;
  v_item jsonb; v_snapshot jsonb; v_applied jsonb; v_effect jsonb; v_values jsonb;
  v_item_sets jsonb; v_item_bonuses jsonb; v_pair record;
  v_slot text; v_category text; v_weapon_mode text:=coalesce(p_character #>> '{inventoryState,weaponMode}','melee');
  v_armor jsonb:=NULL; v_shield jsonb:=NULL;
  v_armor_snapshot jsonb:='{}'::jsonb; v_shield_snapshot jsonb:='{}'::jsonb;
  v_armor_type text:=''; v_class text:=lower(coalesce(p_character->>'class',''));
  v_subclass text:=lower(coalesce(p_character->>'subclass','')); v_race text:=lower(coalesce(p_character->>'race',''));
  v_scores jsonb:=CASE WHEN jsonb_typeof(p_character->'abilityScores')='object'
    THEN p_character->'abilityScores' ELSE '{}'::jsonb END;
  v_sets jsonb:='{}'::jsonb; v_bonuses jsonb:='{}'::jsonb;
  v_dex numeric:=10; v_con numeric:=10; v_wis numeric:=10;
  v_dex_mod integer; v_con_mod integer; v_wis_mod integer;
  v_base_ac numeric:=10; v_shield_ac numeric:=0; v_item_ac_bonus numeric:=0;
  v_quantity numeric; v_requires_attunement boolean; v_style_text text;
BEGIN
  IF p_character IS NULL OR jsonb_typeof(p_character) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION '2014_ARMOR_CLASS_CHARACTER_INVALID';
  END IF;
  IF coalesce(v_scores->>'dex','') ~ '^-?[0-9]+(\.[0-9]+)?$' THEN v_dex:=(v_scores->>'dex')::numeric; END IF;
  IF coalesce(v_scores->>'con','') ~ '^-?[0-9]+(\.[0-9]+)?$' THEN v_con:=(v_scores->>'con')::numeric; END IF;
  IF coalesce(v_scores->>'wis','') ~ '^-?[0-9]+(\.[0-9]+)?$' THEN v_wis:=(v_scores->>'wis')::numeric; END IF;

  -- Match the first equipped armor/shield slot, as the current character UI does.
  FOR v_item IN
    SELECT value FROM jsonb_array_elements(v_items) WITH ORDINALITY AS x(value,ordinality)
    ORDER BY ordinality
  LOOP
    IF v_armor IS NULL AND v_item->>'equippedSlot'='armor' THEN v_armor:=v_item;
    ELSIF v_shield IS NULL AND v_item->>'equippedSlot'='shield' THEN v_shield:=v_item;
    END IF;
  END LOOP;

  -- Apply passive effects only from equipped, non-empty, attuned items.
  FOR v_item IN
    SELECT value FROM jsonb_array_elements(v_items) WITH ORDINALITY AS x(value,ordinality)
    ORDER BY ordinality
  LOOP
    v_slot:=coalesce(v_item->>'equippedSlot','');
    IF v_slot='' THEN CONTINUE; END IF;
    v_quantity:=1;
    IF coalesce(v_item->>'quantity','') ~ '^-?[0-9]+(\.[0-9]+)?$' THEN v_quantity:=(v_item->>'quantity')::numeric; END IF;
    IF v_quantity<=0 THEN CONTINUE; END IF;
    v_snapshot:=CASE WHEN jsonb_typeof(v_item->'snapshot')='object' THEN v_item->'snapshot' ELSE '{}'::jsonb END;
    v_applied:=CASE WHEN jsonb_typeof(v_item->'appliedEffects')='object' THEN v_item->'appliedEffects' ELSE '{}'::jsonb END;
    v_requires_attunement:=
      coalesce(v_snapshot->>'attunementRequired','false')='true'
      OR coalesce(v_snapshot #>> '{effects,requiresAttunement}','false')='true'
      OR coalesce(v_applied->>'requiresAttunement','false')='true';
    IF v_requires_attunement AND coalesce(v_item->>'attuned','false')<>'true' THEN CONTINUE; END IF;
    v_category:=coalesce(v_snapshot->>'category',v_item->>'category','gear');
    IF v_category='weapon' AND (
      (v_slot='rangedWeapon' AND v_weapon_mode<>'ranged')
      OR (v_slot IN ('mainHand','offHand') AND v_weapon_mode='ranged')
    ) THEN CONTINUE; END IF;

    v_values:=gm_s02.character_armor_ac_effect_values_2014(v_snapshot->'effects',v_snapshot->'mechanics');
    v_item_ac_bonus:=v_item_ac_bonus+coalesce((v_values->>'acBonus')::numeric,0);
    IF coalesce(v_applied->>'acBonus','') ~ '^-?[0-9]+(\.[0-9]+)?$' THEN
      v_item_ac_bonus:=v_item_ac_bonus+(v_applied->>'acBonus')::numeric;
    END IF;
    v_item_sets:=coalesce(v_values->'statSet','{}'::jsonb)||coalesce(v_applied->'statSet','{}'::jsonb);
    v_item_bonuses:=coalesce(v_values->'statBonus','{}'::jsonb)||coalesce(v_applied->'statBonus','{}'::jsonb);
    FOR v_pair IN SELECT key,value FROM jsonb_each(v_item_sets)
    LOOP
      IF jsonb_typeof(v_pair.value)='number' OR
         (jsonb_typeof(v_pair.value)='string' AND v_pair.value #>> '{}' ~ '^-?[0-9]+(\.[0-9]+)?$') THEN
        v_sets:=jsonb_set(v_sets,ARRAY[v_pair.key],
          to_jsonb(greatest(coalesce((v_sets->>v_pair.key)::numeric,0),(v_pair.value #>> '{}')::numeric)),true);
      END IF;
    END LOOP;
    FOR v_pair IN SELECT key,value FROM jsonb_each(v_item_bonuses)
    LOOP
      IF jsonb_typeof(v_pair.value)='number' OR
         (jsonb_typeof(v_pair.value)='string' AND v_pair.value #>> '{}' ~ '^-?[0-9]+(\.[0-9]+)?$') THEN
        v_bonuses:=jsonb_set(v_bonuses,ARRAY[v_pair.key],
          to_jsonb(coalesce((v_bonuses->>v_pair.key)::numeric,0)+(v_pair.value #>> '{}')::numeric),true);
      END IF;
    END LOOP;
  END LOOP;

  -- Active effects share the same passive effect projection.
  FOR v_effect IN SELECT value FROM jsonb_array_elements(v_active_effects) AS x(value)
  LOOP
    v_values:=gm_s02.character_armor_ac_effect_values_2014(v_effect->'effects',v_effect->'mechanics');
    v_item_ac_bonus:=v_item_ac_bonus+coalesce((v_values->>'acBonus')::numeric,0);
    FOR v_pair IN SELECT key,value FROM jsonb_each(coalesce(v_values->'statSet','{}'::jsonb))
    LOOP
      IF jsonb_typeof(v_pair.value)='number' OR
         (jsonb_typeof(v_pair.value)='string' AND v_pair.value #>> '{}' ~ '^-?[0-9]+(\.[0-9]+)?$') THEN
        v_sets:=jsonb_set(v_sets,ARRAY[v_pair.key],
          to_jsonb(greatest(coalesce((v_sets->>v_pair.key)::numeric,0),(v_pair.value #>> '{}')::numeric)),true);
      END IF;
    END LOOP;
    FOR v_pair IN SELECT key,value FROM jsonb_each(coalesce(v_values->'statBonus','{}'::jsonb))
    LOOP
      IF jsonb_typeof(v_pair.value)='number' OR
         (jsonb_typeof(v_pair.value)='string' AND v_pair.value #>> '{}' ~ '^-?[0-9]+(\.[0-9]+)?$') THEN
        v_bonuses:=jsonb_set(v_bonuses,ARRAY[v_pair.key],
          to_jsonb(coalesce((v_bonuses->>v_pair.key)::numeric,0)+(v_pair.value #>> '{}')::numeric),true);
      END IF;
    END LOOP;
  END LOOP;

  v_dex:=least(30,greatest(3,greatest(v_dex,coalesce(nullif(v_sets->>'dex','')::numeric,v_dex))
    +coalesce(nullif(v_bonuses->>'dex','')::numeric,0)));
  v_con:=least(30,greatest(3,greatest(v_con,coalesce(nullif(v_sets->>'con','')::numeric,v_con))
    +coalesce(nullif(v_bonuses->>'con','')::numeric,0)));
  v_wis:=least(30,greatest(3,greatest(v_wis,coalesce(nullif(v_sets->>'wis','')::numeric,v_wis))
    +coalesce(nullif(v_bonuses->>'wis','')::numeric,0)));
  v_dex_mod:=floor((v_dex-10)/2)::integer;
  v_con_mod:=floor((v_con-10)/2)::integer;
  v_wis_mod:=floor((v_wis-10)/2)::integer;

  IF v_armor IS NOT NULL THEN
    v_armor_snapshot:=CASE WHEN jsonb_typeof(v_armor->'snapshot')='object' THEN v_armor->'snapshot' ELSE '{}'::jsonb END;
    IF coalesce(v_armor_snapshot->>'ac',v_armor->>'ac','') ~ '^-?[0-9]+(\.[0-9]+)?$' THEN
      v_base_ac:=(coalesce(v_armor_snapshot->>'ac',v_armor->>'ac'))::numeric;
    ELSE v_base_ac:=10; END IF;
    IF v_base_ac=0 THEN v_base_ac:=10; END IF;
    v_armor_type:=lower(coalesce(v_armor_snapshot->>'armorType',v_armor->>'armorType',''));
    IF v_armor_type='' THEN
      v_armor_type:=CASE coalesce(v_armor_snapshot->>'weaponKindCode',v_armor->>'weaponKindCode','')
        WHEN 'LA' THEN 'light' WHEN 'MA' THEN 'medium' WHEN 'HA' THEN 'heavy' ELSE '' END;
    END IF;
    v_armor_type:=CASE
      WHEN v_armor_type IN ('hafif','light','light armor','hafif zırh') THEN 'light'
      WHEN v_armor_type IN ('orta','medium','medium armor','orta zırh') THEN 'medium'
      WHEN v_armor_type IN ('ağır','agir','heavy','heavy armor','ağır zırh','agir zirh') THEN 'heavy'
      ELSE '' END;
    IF v_armor_type='light' THEN v_base_ac:=v_base_ac+v_dex_mod;
    ELSIF v_armor_type='medium' THEN v_base_ac:=v_base_ac+least(v_dex_mod,2);
    END IF;
  ELSE
    v_base_ac:=10+v_dex_mod;
    IF v_class IN ('barbarian','barbar') THEN v_base_ac:=greatest(v_base_ac,10+v_dex_mod+v_con_mod); END IF;
    IF v_class IN ('monk','keşiş','keşis') AND v_shield IS NULL THEN v_base_ac:=greatest(v_base_ac,10+v_dex_mod+v_wis_mod); END IF;
    IF v_class IN ('sorcerer','sihirbaz') AND v_subclass='draconic' THEN v_base_ac:=greatest(v_base_ac,13+v_dex_mod); END IF;
    IF v_race IN ('lizardfolk','kertenkele halkı','kertenkele halki') THEN v_base_ac:=greatest(v_base_ac,13+v_dex_mod);
    ELSIF v_race IN ('tortle','kaplumbağa halkı','kaplumbaga halki') THEN v_base_ac:=greatest(v_base_ac,17);
    END IF;
  END IF;

  IF v_shield IS NOT NULL THEN
    v_shield_snapshot:=CASE WHEN jsonb_typeof(v_shield->'snapshot')='object' THEN v_shield->'snapshot' ELSE '{}'::jsonb END;
    IF coalesce(v_shield_snapshot->>'ac',v_shield->>'ac','') ~ '^-?[0-9]+(\.[0-9]+)?$'
       AND coalesce(v_shield_snapshot->>'ac',v_shield->>'ac')::numeric<>0 THEN
      v_shield_ac:=(coalesce(v_shield_snapshot->>'ac',v_shield->>'ac'))::numeric;
    ELSE v_shield_ac:=2; END IF;
    v_base_ac:=v_base_ac+v_shield_ac;
  END IF;

  v_style_text:=concat_ws(' ',p_character->>'fightingStyle',coalesce(p_character->'classChoices','{}'::jsonb)::text,p_character->>'features');
  IF v_armor IS NOT NULL AND (v_style_text ~* '(^|[^a-z])defense([^a-z]|$)' OR v_style_text ~* 'savunma tarz') THEN
    v_base_ac:=v_base_ac+1;
  END IF;
  RETURN round(v_base_ac+v_item_ac_bonus)::integer;
END;
$function$;

REVOKE ALL ON FUNCTION gm_s02.character_armor_ac_effect_values_2014(jsonb,jsonb) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION gm_s02.character_armor_class_2014(jsonb) FROM PUBLIC, anon, authenticated, service_role;

DO $armor_seed_patch$
DECLARE
  v_definition text;
  v_guard_fragment text := 'OR (v_character->>''ac'')::integer NOT BETWEEN 0 AND 40 THEN';
  v_old_assignment text := 'v_ac:=(v_character->>''ac'')::integer;';
  v_new_assignment text := $replacement$
v_ac:=gm_s02.character_armor_class_2014(
      coalesce(v_binding.approved_sheet,'{}'::jsonb)
      || jsonb_build_object('inventoryState',coalesce(v_character->'inventoryState','{}'::jsonb))
    );
    IF v_ac NOT BETWEEN 0 AND 40 THEN
      RAISE EXCEPTION 'V5_PC_COMBAT_ARMOR_CLASS_INVALID';
    END IF;
$replacement$;
BEGIN
  SELECT pg_get_functiondef('gm_combat.seed_encounter_combatants_v1()'::regprocedure) INTO v_definition;
  IF position(v_guard_fragment IN v_definition)=0 OR position(v_old_assignment IN v_definition)=0 THEN
    RAISE EXCEPTION 'V5_ARMOR_CLASS_SEED_PATCH_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_guard_fragment,'THEN');
  v_definition:=replace(v_definition,v_old_assignment,v_new_assignment);
  EXECUTE v_definition;
END;
$armor_seed_patch$;

COMMENT ON FUNCTION gm_s02.character_armor_class_2014(jsonb) IS
  'Server-authoritative D&D 5e 2014 AC projection from approved character stats and persisted equipped inventory; used when seeding V5 combatants.';
