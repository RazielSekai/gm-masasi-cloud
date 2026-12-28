BEGIN;

-- One server-owned interpretation of 2014 armor proficiency and Stealth rules.
-- Read the current persisted character for equipment changes; ability/level
-- approval remains governed by the existing S-02 roll-signature contract.
CREATE OR REPLACE FUNCTION gm_s02.character_armor_rule_state(p_character jsonb)
RETURNS jsonb
LANGUAGE plpgsql
IMMUTABLE
SET search_path = 'pg_catalog'
AS $function$
DECLARE
  v_items jsonb := CASE
    WHEN jsonb_typeof(p_character #> '{inventoryState,items}') = 'array'
      THEN p_character #> '{inventoryState,items}'
    ELSE '[]'::jsonb
  END;
  v_item jsonb;
  v_armor jsonb := NULL;
  v_shield jsonb := NULL;
  v_snapshot jsonb := '{}'::jsonb;
  v_effects jsonb := '{}'::jsonb;
  v_armor_type text := '';
  v_class text := lower(coalesce(p_character->>'class',''));
  v_explicit_armor boolean := false;
  v_explicit_shield boolean := false;
  v_class_armor boolean := false;
  v_class_shield boolean := false;
  v_armor_proficient boolean := true;
  v_shield_proficient boolean := true;
  v_stealth_disadvantage boolean := false;
BEGIN
  FOR v_item IN SELECT value FROM jsonb_array_elements(v_items) AS x(value)
  LOOP
    IF v_item->>'equippedSlot' = 'armor' THEN
      v_armor := v_item;
    ELSIF v_item->>'equippedSlot' = 'shield' THEN
      v_shield := v_item;
    END IF;
  END LOOP;

  IF v_armor IS NOT NULL THEN
    v_snapshot := CASE
      WHEN jsonb_typeof(v_armor->'snapshot') = 'object' THEN v_armor->'snapshot'
      ELSE '{}'::jsonb
    END;
    v_effects := coalesce(v_snapshot->'effects','{}'::jsonb)
      || coalesce(v_armor->'appliedEffects','{}'::jsonb);

    v_armor_type := lower(coalesce(v_snapshot->>'armorType',v_armor->>'armorType',''));
    IF v_armor_type = '' THEN
      v_armor_type := CASE coalesce(v_snapshot->>'weaponKindCode',v_armor->>'weaponKindCode','')
        WHEN 'LA' THEN 'hafif'
        WHEN 'MA' THEN 'orta'
        WHEN 'HA' THEN 'ağır'
        ELSE ''
      END;
    END IF;
    v_armor_type := CASE
      WHEN v_armor_type IN ('hafif','light','light armor','hafif zırh') THEN 'light'
      WHEN v_armor_type IN ('orta','medium','medium armor','orta zırh') THEN 'medium'
      WHEN v_armor_type IN ('ağır','agir','heavy','heavy armor','ağır zırh','agir zirh') THEN 'heavy'
      ELSE ''
    END;

    v_class_armor := CASE v_armor_type
      WHEN 'light' THEN v_class IN (
        'barbarian','barbar','bard','ozan','cleric','rahip','druid',
        'fighter','savaşçı','savasci','paladin','ranger','korucu',
        'rogue','haydut','warlock','sehhar'
      )
      WHEN 'medium' THEN v_class IN (
        'barbarian','barbar','cleric','rahip','druid',
        'fighter','savaşçı','savasci','paladin','ranger','korucu'
      )
      WHEN 'heavy' THEN v_class IN (
        'fighter','savaşçı','savasci','paladin'
      )
      ELSE true
    END;

    v_explicit_armor :=
      EXISTS (
        SELECT 1
          FROM jsonb_array_elements_text(
            CASE WHEN jsonb_typeof(p_character->'armorProficiencies') = 'array'
              THEN p_character->'armorProficiencies' ELSE '[]'::jsonb END
          ) p(value)
         WHERE lower(p.value) IN ('all','tüm zırhlar','tum zirhlar','tüm','tum','light armor','medium armor','heavy armor','hafif zırh','orta zırh','ağır zırh','agir zirh')
            OR lower(p.value) = v_armor_type
            OR lower(p.value) = CASE v_armor_type
              WHEN 'light' THEN 'hafif'
              WHEN 'medium' THEN 'orta'
              WHEN 'heavy' THEN 'ağır'
              ELSE ''
            END
      )
      OR EXISTS (
        SELECT 1
          FROM jsonb_array_elements_text(
            CASE WHEN jsonb_typeof(p_character->'classArmorProficiencies') = 'array'
              THEN p_character->'classArmorProficiencies' ELSE '[]'::jsonb END
          ) p(value)
         WHERE lower(p.value) IN ('all','tüm zırhlar','tum zirhlar','tüm','tum','light armor','medium armor','heavy armor','hafif zırh','orta zırh','ağır zırh','agir zirh')
            OR lower(p.value) = v_armor_type
            OR lower(p.value) = CASE v_armor_type
              WHEN 'light' THEN 'hafif'
              WHEN 'medium' THEN 'orta'
              WHEN 'heavy' THEN 'ağır'
              ELSE ''
            END
      );

    v_armor_proficient := v_class_armor OR v_explicit_armor;

    -- Keep compatibility with older saved item snapshots created before the
    -- catalog began preserving Kanguen's stealth field.
    v_stealth_disadvantage :=
      coalesce((v_snapshot->>'stealthDisadvantage')::boolean,false)
      OR coalesce((v_snapshot->>'stealth')::boolean,false)
      OR lower(coalesce(v_snapshot->>'name',v_armor->>'name','')) IN (
        'dolgu zırh','pullu zırh','halka örmeli zırh','örme zırh',
        'yarı plaka zırh','plaka zırh','lamellar zırh','dikenli zırh'
      );
    IF coalesce((v_effects->>'noStealthDisadvantage')::boolean,false) THEN
      v_stealth_disadvantage := false;
    END IF;
  END IF;

  IF v_shield IS NOT NULL THEN
    v_class_shield := v_class IN (
      'barbarian','barbar','cleric','rahip','druid',
      'fighter','savaşçı','savasci','paladin','ranger','korucu'
    );
    v_explicit_shield :=
      EXISTS (
        SELECT 1
          FROM jsonb_array_elements_text(
            CASE WHEN jsonb_typeof(p_character->'armorProficiencies') = 'array'
              THEN p_character->'armorProficiencies' ELSE '[]'::jsonb END
          ) p(value)
         WHERE lower(p.value) IN ('shield','kalkan','all','tüm zırhlar','tum zirhlar','tüm','tum')
      )
      OR EXISTS (
        SELECT 1
          FROM jsonb_array_elements_text(
            CASE WHEN jsonb_typeof(p_character->'classArmorProficiencies') = 'array'
              THEN p_character->'classArmorProficiencies' ELSE '[]'::jsonb END
          ) p(value)
         WHERE lower(p.value) IN ('shield','kalkan','all','tüm zırhlar','tum zirhlar','tüm','tum')
      );
    v_shield_proficient := v_class_shield OR v_explicit_shield;
  END IF;

  IF v_armor IS NOT NULL THEN
    -- Unknown armor snapshots fail closed unless the character has an explicit grant.
    v_armor_proficient := v_explicit_armor OR (v_armor_type <> '' AND v_class_armor);
  ELSE
    v_armor_proficient := true;
  END IF;
  IF v_shield IS NULL THEN v_shield_proficient := true; END IF;

  RETURN jsonb_build_object(
    'armor_proficient',v_armor_proficient,
    'shield_proficient',v_shield_proficient,
    'untrained_armor',v_armor IS NOT NULL AND NOT v_armor_proficient,
    'untrained_shield',v_shield IS NOT NULL AND NOT v_shield_proficient,
    'stealth_disadvantage',v_stealth_disadvantage,
    'spellcasting_blocked',
      (v_armor IS NOT NULL AND v_armor_type <> '' AND NOT v_armor_proficient)
      OR (v_shield IS NOT NULL AND NOT v_shield_proficient)
  );
END;
$function$;

CREATE OR REPLACE FUNCTION gm_s02.character_armor_roll_disadvantage(
  p_character jsonb,
  p_ability text,
  p_skill text DEFAULT NULL
)
RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
SET search_path = 'pg_catalog'
AS $function$
DECLARE
  v_state jsonb := gm_s02.character_armor_rule_state(p_character);
  v_ability text := lower(coalesce(p_ability,''));
  v_skill text := lower(coalesce(p_skill,''));
BEGIN
  IF v_ability IN ('str','dex')
     AND (coalesce((v_state->>'untrained_armor')::boolean,false)
       OR coalesce((v_state->>'untrained_shield')::boolean,false)) THEN
    RETURN true;
  END IF;
  RETURN v_ability='dex'
    AND v_skill='stealth'
    AND coalesce((v_state->>'stealth_disadvantage')::boolean,false);
END;
$function$;

ALTER FUNCTION gm_s02.character_armor_rule_state(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_armor_roll_disadvantage(jsonb,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.character_armor_rule_state(jsonb) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION gm_s02.character_armor_roll_disadvantage(jsonb,text,text) FROM PUBLIC,anon,authenticated;

-- Derive check/save/initiative disadvantage from the persisted current loadout.
-- No client-supplied mode or character inventory is trusted.
DO $patch_s02_gm_request$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition := replace(
    pg_get_functiondef('public.s02_roll_gm_request(text,text,text,text,integer)'::regprocedure),
    E'\r',''
  );

  v_old := E'  v_skill text;\n  v_player_count integer;';
  v_new := E'  v_skill text;\n  v_player_count integer;\n  v_character jsonb;\n  v_armor_rule_disadvantage boolean := false;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_ARMOR_ROLL_VARIABLE_ANCHOR_NOT_FOUND';
  END IF;
  v_definition := replace(v_definition,v_old,v_new);

  v_old := E'  if not found or v_binding.approved_sheet is null\n'
        || E'     or gm_s02.character_roll_signature(\n'
        || E'          (select p.character from public.dnd_players p\n'
        || E'            where p.id = v_member and p.room_id = v_room.id)\n'
        || E'        ) is distinct from gm_s02.character_roll_signature(v_binding.approved_sheet) then\n'
        || E'    raise exception ''Karakter için güncel Oyun Yöneticisi onayı gerekli'';\n'
        || E'  end if;';
  v_new := v_old || E'\n'
        || E'  select p.character into v_character\n'
        || E'    from public.dnd_players p\n'
        || E'   where p.id=v_member and p.room_id=v_room.id;\n'
        || E'  v_armor_rule_disadvantage := gm_s02.character_armor_roll_disadvantage(v_character,v_ability,v_skill);';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_ARMOR_ROLL_APPROVAL_ANCHOR_NOT_FOUND';
  END IF;
  v_definition := replace(v_definition,v_old,v_new);

  v_old := E'    v_ability, v_skill, ''normal'', now()+interval ''5 minutes'',';
  v_new := E'    v_ability, v_skill,\n'
        || E'    CASE WHEN v_armor_rule_disadvantage THEN ''disadvantage'' ELSE ''normal'' END,\n'
        || E'    now()+interval ''5 minutes'',';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_ARMOR_ROLL_PERMIT_MODE_ANCHOR_NOT_FOUND';
  END IF;
  v_definition := replace(v_definition,v_old,v_new);

  v_old := E'  v_result := v_result || jsonb_build_object(\n'
        || E'    ''dc'',v_dc,''request_kind'',p_request_kind,''roll_message'',v_log_text\n'
        || E'  );';
  v_new := E'  v_result := v_result || jsonb_build_object(\n'
        || E'    ''dc'',v_dc,''request_kind'',p_request_kind,''roll_message'',v_log_text,\n'
        || E'    ''armor_rule_disadvantage'',v_armor_rule_disadvantage\n'
        || E'  );';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_ARMOR_ROLL_RESULT_ANCHOR_NOT_FOUND';
  END IF;
  v_definition := replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_s02_gm_request$;

-- Apply the same server-derived rule to the authoritative weapon attack receipt.
DO $patch_s02_weapon_attack$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  IF to_regprocedure('public.s02_roll_gm_weapon_attack_v1(text,text,integer)') IS NULL THEN
    RAISE NOTICE 'S02 weapon attack RPC is not installed in this isolated fixture; attack integration will be checked by the V5 attack workflow.';
    RETURN;
  END IF;

  v_definition := replace(
    pg_get_functiondef('public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure),
    E'\r',''
  );

  v_old := E'  v_dueling boolean := false;';
  v_new := E'  v_dueling boolean := false;\n  v_armor_rule_disadvantage boolean := false;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_WEAPON_ARMOR_VARIABLE_ANCHOR_NOT_FOUND';
  END IF;
  v_definition := replace(v_definition,v_old,v_new);

  v_old := E'  v_modifier:=floor((v_score-10)::numeric/2)::integer;\n'
        || E'  v_proficiency:=2+floor((v_level-1)::numeric/4)::integer;';
  v_new := v_old || E'\n'
        || E'  v_armor_rule_disadvantage := gm_s02.character_armor_roll_disadvantage(v_sheet,v_ability,NULL);\n'
        || E'  IF v_armor_rule_disadvantage THEN\n'
        || E'    v_mode := CASE WHEN v_mode=''advantage'' THEN ''normal'' ELSE ''disadvantage'' END;\n'
        || E'  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_WEAPON_ARMOR_MODE_ANCHOR_NOT_FOUND';
  END IF;
  v_definition := replace(v_definition,v_old,v_new);

  v_old := E'      ''mode'',v_mode,''encounter_id'',v_encounter.encounter_id,';
  v_new := E'      ''mode'',v_mode,''armor_rule_disadvantage'',v_armor_rule_disadvantage,\n'
        || E'      ''encounter_id'',v_encounter.encounter_id,';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_WEAPON_ARMOR_RESULT_ANCHOR_NOT_FOUND';
  END IF;
  v_definition := replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_s02_weapon_attack$;

NOTIFY pgrst,'reload schema';
COMMIT;
