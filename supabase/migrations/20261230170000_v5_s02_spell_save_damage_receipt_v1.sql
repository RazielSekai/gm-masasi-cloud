-- S-02 spell-save producer issues a paired, server-rolled damage child receipt.
-- Base damage dice only in this first slice; higher-slot and character scaling fail closed.
BEGIN;
CREATE OR REPLACE FUNCTION public.s02_roll_gm_spell_save_v1(
  p_code text,p_invite text,p_marker_index integer DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_target_player public.dnd_players%ROWTYPE;
  v_caster_player public.dnd_players%ROWTYPE;
  v_target_binding gm_s02.bindings%ROWTYPE;
  v_caster_binding gm_s02.bindings%ROWTYPE;
  v_gm_message public.dnd_messages%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_caster gm_combat.combatant_states%ROWTYPE;
  v_spell gm_combat.spell_catalog_v1%ROWTYPE;
  v_effect jsonb;
  v_match text[];
  v_ordinality bigint;
  v_marker_index integer:=-1;
  v_marker_count integer:=0;
  v_caster_member_id uuid;
  v_spell_id text;
  v_effect_id text;
  v_save_ability text;
  v_caster_sheet jsonb;
  v_target_sheet jsonb;
  v_spellcasting jsonb;
  v_caster_class text;
  v_caster_subclass text;
  v_caster_level integer;
  v_caster_ability text;
  v_caster_score integer;
  v_caster_modifier integer;
  v_caster_proficiency integer;
  v_save_dc integer;
  v_target_level integer;
  v_target_score integer;
  v_target_modifier integer;
  v_target_proficiency integer;
  v_target_proficient boolean;
  v_save_bonus integer;
  v_natural_a integer;
  v_natural_b integer;
  v_natural integer;
  v_total integer;
  v_success boolean;
  v_dice jsonb;
  v_advantage boolean:=false;
  v_disadvantage boolean:=false;
  v_auto_fail boolean:=false;
  v_mode text:='normal';
  v_action_id uuid:=gen_random_uuid();
  v_permit_id uuid:=gen_random_uuid();
  v_receipt_id uuid:=gen_random_uuid();
  v_permit_content text;
  v_result jsonb;
  v_output jsonb;
  v_message text;
  v_existing jsonb;
  v_damage_formula text;
  v_damage_dice_match text[];
  v_damage_count integer;
  v_damage_sides integer;
  v_damage_die integer;
  v_damage_dice jsonb:='[]'::jsonb;
  v_damage_total integer:=0;
  v_damage_type text;
  v_damage_scale jsonb;
BEGIN
  IF p_marker_index IS NOT NULL AND p_marker_index<0 THEN RAISE EXCEPTION 'S02_SPELL_SAVE_MARKER_INDEX_INVALID'; END IF;
  SELECT * INTO v_room FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite) FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_member:=gm_s02.member(v_room.id);
  SELECT * INTO v_gm_message FROM public.dnd_messages
   WHERE room_id=v_room.id AND kind='gm' ORDER BY id DESC LIMIT 1 FOR UPDATE;
  IF v_gm_message.id IS NULL OR v_gm_message.turn_no<>v_room.turn_no-1 THEN
    RAISE EXCEPTION 'S02_CURRENT_GM_SPELL_SAVE_MARKER_REQUIRED';
  END IF;

  FOR v_match,v_ordinality IN
    SELECT captures,ordinality
      FROM regexp_matches(v_gm_message.content,
        '\[\[BUYU_KURTARMA:([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}):([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}):([a-z0-9_]{1,100}):([a-z0-9_]{1,120})\]\]','gi'
      ) WITH ORDINALITY AS marker(captures,ordinality)
     ORDER BY ordinality
  LOOP
    IF v_match[1]::uuid<>v_member THEN CONTINUE; END IF;
    IF p_marker_index IS NOT NULL AND (v_ordinality-1)::integer<>p_marker_index THEN CONTINUE; END IF;
    v_marker_count:=v_marker_count+1;
    IF v_marker_index>=0 THEN CONTINUE; END IF;
    v_marker_index:=(v_ordinality-1)::integer;
    v_caster_member_id:=v_match[2]::uuid;
    v_spell_id:=lower(v_match[3]);
    v_effect_id:=lower(v_match[4]);
  END LOOP;
  IF v_marker_index<0 THEN RAISE EXCEPTION 'S02_PLAYER_SPELL_SAVE_MARKER_NOT_FOUND'; END IF;
  IF p_marker_index IS NULL AND v_marker_count>1 THEN RAISE EXCEPTION 'S02_SPELL_SAVE_MARKER_INDEX_REQUIRED'; END IF;

  SELECT rpc_result INTO v_existing FROM gm_s02.roll_requests
   WHERE room_id=v_room.id AND member_id=v_member AND gm_message_id=v_gm_message.id
     AND request_kind='spell_saving_throw' AND marker_index=v_marker_index FOR UPDATE;
  IF FOUND THEN RETURN v_existing; END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active' AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC LIMIT 1 FOR UPDATE;
  IF NOT FOUND OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM v_caster_member_id::text THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_CASTER_NOT_CURRENT_ACTOR';
  END IF;

  PERFORM 1 FROM gm_s02.bindings WHERE room_id=v_room.id
   AND member_id IN (v_member,v_caster_member_id) ORDER BY member_id FOR UPDATE;
  SELECT * INTO v_target_binding FROM gm_s02.bindings WHERE room_id=v_room.id AND member_id=v_member;
  SELECT * INTO v_caster_binding FROM gm_s02.bindings WHERE room_id=v_room.id AND member_id=v_caster_member_id;
  IF v_target_binding.room_id IS NULL OR v_caster_binding.room_id IS NULL
     OR v_target_binding.approved_sheet IS NULL OR v_caster_binding.approved_sheet IS NULL
     OR v_target_binding.revision IS DISTINCT FROM v_target_binding.approved_revision
     OR v_caster_binding.revision IS DISTINCT FROM v_caster_binding.approved_revision THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_APPROVED_SHEETS_REQUIRED';
  END IF;

  SELECT * INTO v_target_player FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player' FOR UPDATE;
  SELECT * INTO v_caster_player FROM public.dnd_players
   WHERE id=v_caster_member_id AND room_id=v_room.id AND role='player' FOR UPDATE;
  IF v_target_player.id IS NULL OR v_caster_player.id IS NULL
     OR gm_s02.character_roll_signature(v_target_player.character)
       IS DISTINCT FROM gm_s02.character_roll_signature(v_target_binding.approved_sheet)
     OR gm_s02.character_roll_signature(v_caster_player.character)
       IS DISTINCT FROM gm_s02.character_roll_signature(v_caster_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_CHARACTER_REVIEW_REQUIRED';
  END IF;

  SELECT * INTO v_spell FROM gm_combat.spell_catalog_v1
   WHERE spell_id=v_spell_id AND status='verified' AND ruleset='dnd5e-2014' FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_SPELL_SAVE_VERIFIED_2014_SPELL_REQUIRED'; END IF;
  SELECT value INTO v_effect FROM jsonb_array_elements(v_spell.effect_recipes) AS recipe(value)
   WHERE value->>'effect_id'=v_effect_id AND value->>'kind'='damage'
     AND value->'save' IS NOT NULL AND value->'save'<>'null'::jsonb
     AND value->'trigger'->>'event_type'='spell_cast' AND value->'trigger'->>'actor_role'='caster'
     AND value->'target'->>'entity_type'='creature' AND value->'target'->>'role'='selected_target'
     AND coalesce(value->'target'->'count'->>'minimum','')='1'
     AND coalesce(value->'target'->'count'->>'maximum','')='1'
     AND (value->'target'->'area' IS NULL OR value->'target'->'area'='null'::jsonb)
   LIMIT 1;
  IF v_effect IS NULL THEN RAISE EXCEPTION 'S02_SPELL_SAVE_SINGLE_TARGET_RECIPE_REQUIRED'; END IF;
  v_save_ability:=gm_combat.normalize_ability_2014(v_effect->'save'->>'ability');
  v_damage_type:=lower(v_effect->'damage'->>'type');
  IF v_damage_type IS NULL OR v_damage_type !~ '^[a-z_]{1,24}
  v_caster_sheet:=v_caster_binding.approved_sheet;
  v_target_sheet:=v_target_binding.approved_sheet;
  IF coalesce(v_caster_sheet->>'level','') !~ '^[1-9][0-9]?$'
     OR coalesce(v_target_sheet->>'level','') !~ '^[1-9][0-9]?$'
     OR jsonb_typeof(v_caster_sheet->'abilityScores') IS DISTINCT FROM 'object'
     OR jsonb_typeof(v_target_sheet->'abilityScores') IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_CHARACTER_SNAPSHOT_INVALID';
  END IF;
  v_caster_level:=(v_caster_sheet->>'level')::integer;
  v_target_level:=(v_target_sheet->>'level')::integer;
  IF v_caster_level NOT BETWEEN 1 AND 20 OR v_target_level NOT BETWEEN 1 AND 20 THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_CHARACTER_LEVEL_INVALID';
  END IF;

  -- Use the highest canonical per-character damage tier at or below the
  -- server-approved caster level. No client-supplied level/formula is accepted.
  v_damage_formula:=v_effect->'damage'->>'dice';
  IF jsonb_typeof(v_effect->'damage'->'per_character_level')='array'
     AND jsonb_array_length(v_effect->'damage'->'per_character_level')>0 THEN
    SELECT scale.value INTO v_damage_scale
      FROM jsonb_array_elements(v_effect->'damage'->'per_character_level') AS scale(value)
     WHERE coalesce(scale.value->>'at_level','') ~ '^[0-9]+
  v_spellcasting:=coalesce(v_caster_sheet->'spellcasting','{}'::jsonb);
  v_caster_class:=regexp_replace(translate(lower(coalesce(v_caster_sheet->>'class',v_caster_sheet->>'className','')),'çğıöşü','cgiosu'),'[^a-z0-9]','','g');
  v_caster_subclass:=regexp_replace(lower(coalesce(v_caster_sheet->>'subclass','')),'[^a-z0-9]','','g');
  v_caster_ability:=gm_combat.normalize_ability_2014(coalesce(nullif(v_spellcasting->>'castingAbility',''),
    CASE v_caster_class
      WHEN 'bard' THEN 'cha' WHEN 'cleric' THEN 'wis' WHEN 'druid' THEN 'wis'
      WHEN 'paladin' THEN 'cha' WHEN 'ranger' THEN 'wis' WHEN 'sorcerer' THEN 'cha'
      WHEN 'warlock' THEN 'cha' WHEN 'sehhar' THEN 'cha' WHEN 'wizard' THEN 'int'
      WHEN 'fighter' THEN CASE WHEN v_caster_subclass='eldritchknight' THEN 'int' END
      WHEN 'rogue' THEN CASE WHEN v_caster_subclass='arcanetrickster' THEN 'int' END
    END));
  IF v_caster_ability IS NULL
     OR coalesce(v_caster_sheet->'abilityScores'->>v_caster_ability,'') !~ '^[0-9]{1,2}$' THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_CASTER_ABILITY_UNAVAILABLE';
  END IF;
  v_caster_score:=(v_caster_sheet->'abilityScores'->>v_caster_ability)::integer;
  IF v_caster_score NOT BETWEEN 3 AND 30 THEN RAISE EXCEPTION 'S02_SPELL_SAVE_CASTER_ABILITY_INVALID'; END IF;
  v_caster_modifier:=floor((v_caster_score-10)::numeric/2)::integer;
  v_caster_proficiency:=2+floor((v_caster_level-1)::numeric/4)::integer;
  v_save_dc:=8+v_caster_modifier+v_caster_proficiency;

  IF coalesce(v_target_sheet->'abilityScores'->>v_save_ability,'') !~ '^[0-9]{1,2}$' THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_TARGET_ABILITY_UNAVAILABLE';
  END IF;
  v_target_score:=(v_target_sheet->'abilityScores'->>v_save_ability)::integer;
  IF v_target_score NOT BETWEEN 3 AND 30 THEN RAISE EXCEPTION 'S02_SPELL_SAVE_TARGET_ABILITY_INVALID'; END IF;
  v_target_modifier:=floor((v_target_score-10)::numeric/2)::integer;
  v_target_proficiency:=2+floor((v_target_level-1)::numeric/4)::integer;
  v_target_proficient:=gm_combat.has_saving_throw_proficiency_2014(v_target_sheet,v_save_ability);
  v_save_bonus:=gm_combat.saving_throw_bonus_2014(v_target_sheet,v_save_ability);

  PERFORM 1 FROM gm_combat.combatant_states WHERE room_id=v_room.id
   AND encounter_id=v_encounter.encounter_id
   AND actor_id IN (v_member::text,v_caster_member_id::text)
   ORDER BY actor_id FOR UPDATE;
  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id AND actor_id=v_member::text;
  SELECT * INTO v_caster FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id AND actor_id=v_caster_member_id::text;
  IF v_target.actor_id IS NULL OR v_target.actor_type<>'player'
     OR v_caster.actor_id IS NULL OR v_caster.actor_type<>'player' THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_PLAYER_COMBATANTS_REQUIRED';
  END IF;
  IF v_target.source_revision IS DISTINCT FROM v_target_binding.revision
     OR v_caster.source_revision IS DISTINCT FROM v_caster_binding.revision THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_COMBATANT_SHEET_REVISION_CHANGED';
  END IF;

  -- Restrained DEX saves have disadvantage; petrified STR/DEX saves have advantage.
  -- Paralyzed, stunned and unconscious targets automatically fail STR/DEX saves.
  v_advantage:=v_save_ability IN ('str','dex') AND EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) AS cond(value)
     WHERE lower(coalesce(cond.value->>'condition_id',cond.value->>'conditionId',cond.value #>> '{}'))='petrified');
  v_disadvantage:=v_save_ability='dex' AND EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) AS cond(value)
     WHERE lower(coalesce(cond.value->>'condition_id',cond.value->>'conditionId',cond.value #>> '{}'))='restrained');
  v_auto_fail:=v_save_ability IN ('str','dex') AND EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) AS cond(value)
     WHERE lower(coalesce(cond.value->>'condition_id',cond.value->>'conditionId',cond.value #>> '{}'))
       IN ('paralyzed','stunned','unconscious'));
  IF v_advantage AND v_disadvantage THEN v_advantage:=false; v_disadvantage:=false; END IF;
  v_natural_a:=1+floor(random()*20)::integer;
  IF v_advantage OR v_disadvantage THEN
    v_natural_b:=1+floor(random()*20)::integer;
    v_natural:=CASE WHEN v_advantage THEN greatest(v_natural_a,v_natural_b) ELSE least(v_natural_a,v_natural_b) END;
    v_dice:=jsonb_build_array(v_natural_a,v_natural_b);
    v_mode:=CASE WHEN v_advantage THEN 'advantage' ELSE 'disadvantage' END;
  ELSE
    v_natural:=v_natural_a;
    v_dice:=jsonb_build_array(v_natural_a);
  END IF;
  v_total:=v_natural+v_target_modifier+
    CASE WHEN v_target_proficient THEN v_target_proficiency ELSE 0 END+v_save_bonus;
  v_success:=NOT v_auto_fail AND v_total>=v_save_dc;

  v_permit_content:=format('GM_SPELL_SAVE:%s:%s:%s:%s:%s:%s:%s:%s',
    v_gm_message.id,v_marker_index,v_member,v_caster_member_id,v_spell_id,
    v_effect_id,v_encounter.revision,v_target_binding.revision);
  INSERT INTO gm_s02.permits(
    id,room_id,member_id,action_id,turn_no,ability,skill,mode,expires_at,content_hash,sheet_revision
  ) VALUES (
    v_permit_id,v_room.id,v_member,v_action_id,v_room.turn_no,v_save_ability,NULL,v_mode,
    clock_timestamp()+interval '5 minutes',
    encode(sha256(convert_to(trim(v_permit_content),'UTF8')),'hex'),v_target_binding.revision
  );

  v_result:=jsonb_build_object(
    'roll_kind','spell_saving_throw','spell_id',v_spell_id,'effect_id',v_effect_id,
    'caster_member_id',v_caster_member_id,'caster_sheet_revision',v_caster_binding.revision,
    'caster_state_revision',v_caster.state_revision,
    'target_actor_id',v_member::text,'target_state_revision',v_target.state_revision,
    'encounter_id',v_encounter.encounter_id,'encounter_revision',v_encounter.revision,
    'sheet_revision',v_target_binding.revision,'ability',v_save_ability,'save_dc',v_save_dc,
    'dice',v_dice,'natural',v_natural,'ability_modifier',v_target_modifier,
    'proficient',v_target_proficient,'proficiency_bonus',v_target_proficiency,
    'saving_throw_bonus',v_save_bonus,'total',v_total,'success',v_success,
    'auto_failure',v_auto_fail,'mode',v_mode,'roll_authority','s02_server'
  );
  INSERT INTO gm_s02.receipts(id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at)
  VALUES(v_receipt_id,v_permit_id,v_room.id,v_member,v_action_id,v_room.turn_no,
    v_result,clock_timestamp()+interval '1 year',clock_timestamp());

  INSERT INTO gm_s02.spell_roll_receipts(
    parent_receipt_id,room_id,member_id,encounter_id,encounter_revision,
    sheet_revision,turn_no,spell_id,effect_id,kind,scope,target_actor_id,
    target_state_revision,dice_expression,critical,total,dice
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_encounter.encounter_id,v_encounter.revision,
    v_target_binding.revision,v_room.turn_no,v_spell_id,v_effect_id,'damage','target',
    v_member::text,v_target.state_revision,v_damage_formula,false,v_damage_total,v_damage_dice
  );

  v_message:=format('Büyü kurtulma atışı · %s · %s kurtarması · DC %s · D20 [%s] · %s%s = %s · %s',
    v_spell.name_tr,
    CASE v_save_ability WHEN 'str' THEN 'Güç' WHEN 'dex' THEN 'Çeviklik'
      WHEN 'con' THEN 'Dayanıklılık' WHEN 'int' THEN 'Zekâ' WHEN 'wis' THEN 'Bilgelik' ELSE 'Karizma' END,
    v_save_dc,array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_dice)),', '),
    CASE WHEN v_total-v_natural>=0 THEN '+' ELSE '' END,v_total-v_natural,v_total,
    CASE WHEN v_auto_fail THEN 'DURUM NEDENİYLE BAŞARISIZ'
      WHEN v_success THEN 'BAŞARILI' ELSE 'BAŞARISIZ' END);
  v_message:=v_message||format(' · Hasar [%s] = %s %s',
    array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_damage_dice)),', '),
    v_damage_total,v_damage_type);
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_message,'party');

  v_output:=jsonb_build_object('status','resolved','request_kind','spell_saving_throw',
    'gm_message_id',v_gm_message.id,'marker_index',v_marker_index,
    'receipt_id',v_receipt_id,'permit_id',v_permit_id,'result',v_result,
    'damage_receipt',jsonb_build_object('kind','damage','dice_expression',v_damage_formula,
      'total',v_damage_total,'dice',v_damage_dice,'critical',false),'roll_message',v_message);
  INSERT INTO gm_s02.roll_requests(room_id,member_id,gm_message_id,request_kind,marker_index,permit_id,rpc_result)
  VALUES(v_room.id,v_member,v_gm_message.id,'spell_saving_throw',v_marker_index,v_permit_id,v_output);
  RETURN v_output;
END;
$fn$;

ALTER FUNCTION public.s02_roll_gm_spell_save_v1(text,text,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_roll_gm_spell_save_v1(text,text,integer) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_spell_save_v1(text,text,integer) TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;
 THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_DAMAGE_TYPE_INVALID';
  END IF;
  IF v_save_ability IS NULL THEN RAISE EXCEPTION 'S02_SPELL_SAVE_ABILITY_INVALID'; END IF;

  v_caster_sheet:=v_caster_binding.approved_sheet;
  v_target_sheet:=v_target_binding.approved_sheet;
  IF coalesce(v_caster_sheet->>'level','') !~ '^[1-9][0-9]?$'
     OR coalesce(v_target_sheet->>'level','') !~ '^[1-9][0-9]?$'
     OR jsonb_typeof(v_caster_sheet->'abilityScores') IS DISTINCT FROM 'object'
     OR jsonb_typeof(v_target_sheet->'abilityScores') IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_CHARACTER_SNAPSHOT_INVALID';
  END IF;
  v_caster_level:=(v_caster_sheet->>'level')::integer;
  v_target_level:=(v_target_sheet->>'level')::integer;
  IF v_caster_level NOT BETWEEN 1 AND 20 OR v_target_level NOT BETWEEN 1 AND 20 THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_CHARACTER_LEVEL_INVALID';
  END IF;

  v_spellcasting:=coalesce(v_caster_sheet->'spellcasting','{}'::jsonb);
  v_caster_class:=regexp_replace(translate(lower(coalesce(v_caster_sheet->>'class',v_caster_sheet->>'className','')),'çğıöşü','cgiosu'),'[^a-z0-9]','','g');
  v_caster_subclass:=regexp_replace(lower(coalesce(v_caster_sheet->>'subclass','')),'[^a-z0-9]','','g');
  v_caster_ability:=gm_combat.normalize_ability_2014(coalesce(nullif(v_spellcasting->>'castingAbility',''),
    CASE v_caster_class
      WHEN 'bard' THEN 'cha' WHEN 'cleric' THEN 'wis' WHEN 'druid' THEN 'wis'
      WHEN 'paladin' THEN 'cha' WHEN 'ranger' THEN 'wis' WHEN 'sorcerer' THEN 'cha'
      WHEN 'warlock' THEN 'cha' WHEN 'sehhar' THEN 'cha' WHEN 'wizard' THEN 'int'
      WHEN 'fighter' THEN CASE WHEN v_caster_subclass='eldritchknight' THEN 'int' END
      WHEN 'rogue' THEN CASE WHEN v_caster_subclass='arcanetrickster' THEN 'int' END
    END));
  IF v_caster_ability IS NULL
     OR coalesce(v_caster_sheet->'abilityScores'->>v_caster_ability,'') !~ '^[0-9]{1,2}$' THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_CASTER_ABILITY_UNAVAILABLE';
  END IF;
  v_caster_score:=(v_caster_sheet->'abilityScores'->>v_caster_ability)::integer;
  IF v_caster_score NOT BETWEEN 3 AND 30 THEN RAISE EXCEPTION 'S02_SPELL_SAVE_CASTER_ABILITY_INVALID'; END IF;
  v_caster_modifier:=floor((v_caster_score-10)::numeric/2)::integer;
  v_caster_proficiency:=2+floor((v_caster_level-1)::numeric/4)::integer;
  v_save_dc:=8+v_caster_modifier+v_caster_proficiency;

  IF coalesce(v_target_sheet->'abilityScores'->>v_save_ability,'') !~ '^[0-9]{1,2}$' THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_TARGET_ABILITY_UNAVAILABLE';
  END IF;
  v_target_score:=(v_target_sheet->'abilityScores'->>v_save_ability)::integer;
  IF v_target_score NOT BETWEEN 3 AND 30 THEN RAISE EXCEPTION 'S02_SPELL_SAVE_TARGET_ABILITY_INVALID'; END IF;
  v_target_modifier:=floor((v_target_score-10)::numeric/2)::integer;
  v_target_proficiency:=2+floor((v_target_level-1)::numeric/4)::integer;
  v_target_proficient:=gm_combat.has_saving_throw_proficiency_2014(v_target_sheet,v_save_ability);
  v_save_bonus:=gm_combat.saving_throw_bonus_2014(v_target_sheet,v_save_ability);

  PERFORM 1 FROM gm_combat.combatant_states WHERE room_id=v_room.id
   AND encounter_id=v_encounter.encounter_id
   AND actor_id IN (v_member::text,v_caster_member_id::text)
   ORDER BY actor_id FOR UPDATE;
  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id AND actor_id=v_member::text;
  SELECT * INTO v_caster FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id AND actor_id=v_caster_member_id::text;
  IF v_target.actor_id IS NULL OR v_target.actor_type<>'player'
     OR v_caster.actor_id IS NULL OR v_caster.actor_type<>'player' THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_PLAYER_COMBATANTS_REQUIRED';
  END IF;
  IF v_target.source_revision IS DISTINCT FROM v_target_binding.revision
     OR v_caster.source_revision IS DISTINCT FROM v_caster_binding.revision THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_COMBATANT_SHEET_REVISION_CHANGED';
  END IF;

  -- Restrained DEX saves have disadvantage; petrified STR/DEX saves have advantage.
  -- Paralyzed, stunned and unconscious targets automatically fail STR/DEX saves.
  v_advantage:=v_save_ability IN ('str','dex') AND EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) AS cond(value)
     WHERE lower(coalesce(cond.value->>'condition_id',cond.value->>'conditionId',cond.value #>> '{}'))='petrified');
  v_disadvantage:=v_save_ability='dex' AND EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) AS cond(value)
     WHERE lower(coalesce(cond.value->>'condition_id',cond.value->>'conditionId',cond.value #>> '{}'))='restrained');
  v_auto_fail:=v_save_ability IN ('str','dex') AND EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) AS cond(value)
     WHERE lower(coalesce(cond.value->>'condition_id',cond.value->>'conditionId',cond.value #>> '{}'))
       IN ('paralyzed','stunned','unconscious'));
  IF v_advantage AND v_disadvantage THEN v_advantage:=false; v_disadvantage:=false; END IF;
  v_natural_a:=1+floor(random()*20)::integer;
  IF v_advantage OR v_disadvantage THEN
    v_natural_b:=1+floor(random()*20)::integer;
    v_natural:=CASE WHEN v_advantage THEN greatest(v_natural_a,v_natural_b) ELSE least(v_natural_a,v_natural_b) END;
    v_dice:=jsonb_build_array(v_natural_a,v_natural_b);
    v_mode:=CASE WHEN v_advantage THEN 'advantage' ELSE 'disadvantage' END;
  ELSE
    v_natural:=v_natural_a;
    v_dice:=jsonb_build_array(v_natural_a);
  END IF;
  v_total:=v_natural+v_target_modifier+
    CASE WHEN v_target_proficient THEN v_target_proficiency ELSE 0 END+v_save_bonus;
  v_success:=NOT v_auto_fail AND v_total>=v_save_dc;

  v_permit_content:=format('GM_SPELL_SAVE:%s:%s:%s:%s:%s:%s:%s:%s',
    v_gm_message.id,v_marker_index,v_member,v_caster_member_id,v_spell_id,
    v_effect_id,v_encounter.revision,v_target_binding.revision);
  INSERT INTO gm_s02.permits(
    id,room_id,member_id,action_id,turn_no,ability,skill,mode,expires_at,content_hash,sheet_revision
  ) VALUES (
    v_permit_id,v_room.id,v_member,v_action_id,v_room.turn_no,v_save_ability,NULL,v_mode,
    clock_timestamp()+interval '5 minutes',
    encode(sha256(convert_to(trim(v_permit_content),'UTF8')),'hex'),v_target_binding.revision
  );

  v_result:=jsonb_build_object(
    'roll_kind','spell_saving_throw','spell_id',v_spell_id,'effect_id',v_effect_id,
    'caster_member_id',v_caster_member_id,'caster_sheet_revision',v_caster_binding.revision,
    'caster_state_revision',v_caster.state_revision,
    'target_actor_id',v_member::text,'target_state_revision',v_target.state_revision,
    'encounter_id',v_encounter.encounter_id,'encounter_revision',v_encounter.revision,
    'sheet_revision',v_target_binding.revision,'ability',v_save_ability,'save_dc',v_save_dc,
    'dice',v_dice,'natural',v_natural,'ability_modifier',v_target_modifier,
    'proficient',v_target_proficient,'proficiency_bonus',v_target_proficiency,
    'saving_throw_bonus',v_save_bonus,'total',v_total,'success',v_success,
    'auto_failure',v_auto_fail,'mode',v_mode,'roll_authority','s02_server'
  );
  INSERT INTO gm_s02.receipts(id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at)
  VALUES(v_receipt_id,v_permit_id,v_room.id,v_member,v_action_id,v_room.turn_no,
    v_result,clock_timestamp()+interval '1 year',clock_timestamp());

  INSERT INTO gm_s02.spell_roll_receipts(
    parent_receipt_id,room_id,member_id,encounter_id,encounter_revision,
    sheet_revision,turn_no,spell_id,effect_id,kind,scope,target_actor_id,
    target_state_revision,dice_expression,critical,total,dice
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_encounter.encounter_id,v_encounter.revision,
    v_target_binding.revision,v_room.turn_no,v_spell_id,v_effect_id,'damage','target',
    v_member::text,v_target.state_revision,v_damage_formula,false,v_damage_total,v_damage_dice
  );

  v_message:=format('Büyü kurtulma atışı · %s · %s kurtarması · DC %s · D20 [%s] · %s%s = %s · %s',
    v_spell.name_tr,
    CASE v_save_ability WHEN 'str' THEN 'Güç' WHEN 'dex' THEN 'Çeviklik'
      WHEN 'con' THEN 'Dayanıklılık' WHEN 'int' THEN 'Zekâ' WHEN 'wis' THEN 'Bilgelik' ELSE 'Karizma' END,
    v_save_dc,array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_dice)),', '),
    CASE WHEN v_total-v_natural>=0 THEN '+' ELSE '' END,v_total-v_natural,v_total,
    CASE WHEN v_auto_fail THEN 'DURUM NEDENİYLE BAŞARISIZ'
      WHEN v_success THEN 'BAŞARILI' ELSE 'BAŞARISIZ' END);
  v_message:=v_message||format(' · Hasar [%s] = %s %s',
    array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_damage_dice)),', '),
    v_damage_total,v_damage_type);
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_message,'party');

  v_output:=jsonb_build_object('status','resolved','request_kind','spell_saving_throw',
    'gm_message_id',v_gm_message.id,'marker_index',v_marker_index,
    'receipt_id',v_receipt_id,'permit_id',v_permit_id,'result',v_result,
    'damage_receipt',jsonb_build_object('kind','damage','dice_expression',v_damage_formula,
      'total',v_damage_total,'dice',v_damage_dice,'critical',false),'roll_message',v_message);
  INSERT INTO gm_s02.roll_requests(room_id,member_id,gm_message_id,request_kind,marker_index,permit_id,rpc_result)
  VALUES(v_room.id,v_member,v_gm_message.id,'spell_saving_throw',v_marker_index,v_permit_id,v_output);
  RETURN v_output;
END;
$fn$;

ALTER FUNCTION public.s02_roll_gm_spell_save_v1(text,text,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_roll_gm_spell_save_v1(text,text,integer) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_spell_save_v1(text,text,integer) TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;

       AND (scale.value->>'at_level')::integer<=v_caster_level
     ORDER BY (scale.value->>'at_level')::integer DESC
     LIMIT 1;
    IF v_damage_scale IS NULL THEN RAISE EXCEPTION 'S02_SPELL_SAVE_CHARACTER_DAMAGE_TIER_MISSING'; END IF;
    v_damage_formula:=v_damage_scale->>'dice';
  END IF;
  IF v_effect->'damage'->'per_slot_level' IS NOT NULL
     AND v_effect->'damage'->'per_slot_level'<>'null'::jsonb THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_UPCAST_DAMAGE_UNSUPPORTED';
  END IF;
  v_damage_dice_match:=regexp_match(v_damage_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)
  v_spellcasting:=coalesce(v_caster_sheet->'spellcasting','{}'::jsonb);
  v_caster_class:=regexp_replace(translate(lower(coalesce(v_caster_sheet->>'class',v_caster_sheet->>'className','')),'çğıöşü','cgiosu'),'[^a-z0-9]','','g');
  v_caster_subclass:=regexp_replace(lower(coalesce(v_caster_sheet->>'subclass','')),'[^a-z0-9]','','g');
  v_caster_ability:=gm_combat.normalize_ability_2014(coalesce(nullif(v_spellcasting->>'castingAbility',''),
    CASE v_caster_class
      WHEN 'bard' THEN 'cha' WHEN 'cleric' THEN 'wis' WHEN 'druid' THEN 'wis'
      WHEN 'paladin' THEN 'cha' WHEN 'ranger' THEN 'wis' WHEN 'sorcerer' THEN 'cha'
      WHEN 'warlock' THEN 'cha' WHEN 'sehhar' THEN 'cha' WHEN 'wizard' THEN 'int'
      WHEN 'fighter' THEN CASE WHEN v_caster_subclass='eldritchknight' THEN 'int' END
      WHEN 'rogue' THEN CASE WHEN v_caster_subclass='arcanetrickster' THEN 'int' END
    END));
  IF v_caster_ability IS NULL
     OR coalesce(v_caster_sheet->'abilityScores'->>v_caster_ability,'') !~ '^[0-9]{1,2}$' THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_CASTER_ABILITY_UNAVAILABLE';
  END IF;
  v_caster_score:=(v_caster_sheet->'abilityScores'->>v_caster_ability)::integer;
  IF v_caster_score NOT BETWEEN 3 AND 30 THEN RAISE EXCEPTION 'S02_SPELL_SAVE_CASTER_ABILITY_INVALID'; END IF;
  v_caster_modifier:=floor((v_caster_score-10)::numeric/2)::integer;
  v_caster_proficiency:=2+floor((v_caster_level-1)::numeric/4)::integer;
  v_save_dc:=8+v_caster_modifier+v_caster_proficiency;

  IF coalesce(v_target_sheet->'abilityScores'->>v_save_ability,'') !~ '^[0-9]{1,2}$' THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_TARGET_ABILITY_UNAVAILABLE';
  END IF;
  v_target_score:=(v_target_sheet->'abilityScores'->>v_save_ability)::integer;
  IF v_target_score NOT BETWEEN 3 AND 30 THEN RAISE EXCEPTION 'S02_SPELL_SAVE_TARGET_ABILITY_INVALID'; END IF;
  v_target_modifier:=floor((v_target_score-10)::numeric/2)::integer;
  v_target_proficiency:=2+floor((v_target_level-1)::numeric/4)::integer;
  v_target_proficient:=gm_combat.has_saving_throw_proficiency_2014(v_target_sheet,v_save_ability);
  v_save_bonus:=gm_combat.saving_throw_bonus_2014(v_target_sheet,v_save_ability);

  PERFORM 1 FROM gm_combat.combatant_states WHERE room_id=v_room.id
   AND encounter_id=v_encounter.encounter_id
   AND actor_id IN (v_member::text,v_caster_member_id::text)
   ORDER BY actor_id FOR UPDATE;
  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id AND actor_id=v_member::text;
  SELECT * INTO v_caster FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id AND actor_id=v_caster_member_id::text;
  IF v_target.actor_id IS NULL OR v_target.actor_type<>'player'
     OR v_caster.actor_id IS NULL OR v_caster.actor_type<>'player' THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_PLAYER_COMBATANTS_REQUIRED';
  END IF;
  IF v_target.source_revision IS DISTINCT FROM v_target_binding.revision
     OR v_caster.source_revision IS DISTINCT FROM v_caster_binding.revision THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_COMBATANT_SHEET_REVISION_CHANGED';
  END IF;

  -- Restrained DEX saves have disadvantage; petrified STR/DEX saves have advantage.
  -- Paralyzed, stunned and unconscious targets automatically fail STR/DEX saves.
  v_advantage:=v_save_ability IN ('str','dex') AND EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) AS cond(value)
     WHERE lower(coalesce(cond.value->>'condition_id',cond.value->>'conditionId',cond.value #>> '{}'))='petrified');
  v_disadvantage:=v_save_ability='dex' AND EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) AS cond(value)
     WHERE lower(coalesce(cond.value->>'condition_id',cond.value->>'conditionId',cond.value #>> '{}'))='restrained');
  v_auto_fail:=v_save_ability IN ('str','dex') AND EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) AS cond(value)
     WHERE lower(coalesce(cond.value->>'condition_id',cond.value->>'conditionId',cond.value #>> '{}'))
       IN ('paralyzed','stunned','unconscious'));
  IF v_advantage AND v_disadvantage THEN v_advantage:=false; v_disadvantage:=false; END IF;
  v_natural_a:=1+floor(random()*20)::integer;
  IF v_advantage OR v_disadvantage THEN
    v_natural_b:=1+floor(random()*20)::integer;
    v_natural:=CASE WHEN v_advantage THEN greatest(v_natural_a,v_natural_b) ELSE least(v_natural_a,v_natural_b) END;
    v_dice:=jsonb_build_array(v_natural_a,v_natural_b);
    v_mode:=CASE WHEN v_advantage THEN 'advantage' ELSE 'disadvantage' END;
  ELSE
    v_natural:=v_natural_a;
    v_dice:=jsonb_build_array(v_natural_a);
  END IF;
  v_total:=v_natural+v_target_modifier+
    CASE WHEN v_target_proficient THEN v_target_proficiency ELSE 0 END+v_save_bonus;
  v_success:=NOT v_auto_fail AND v_total>=v_save_dc;

  v_permit_content:=format('GM_SPELL_SAVE:%s:%s:%s:%s:%s:%s:%s:%s',
    v_gm_message.id,v_marker_index,v_member,v_caster_member_id,v_spell_id,
    v_effect_id,v_encounter.revision,v_target_binding.revision);
  INSERT INTO gm_s02.permits(
    id,room_id,member_id,action_id,turn_no,ability,skill,mode,expires_at,content_hash,sheet_revision
  ) VALUES (
    v_permit_id,v_room.id,v_member,v_action_id,v_room.turn_no,v_save_ability,NULL,v_mode,
    clock_timestamp()+interval '5 minutes',
    encode(sha256(convert_to(trim(v_permit_content),'UTF8')),'hex'),v_target_binding.revision
  );

  v_result:=jsonb_build_object(
    'roll_kind','spell_saving_throw','spell_id',v_spell_id,'effect_id',v_effect_id,
    'caster_member_id',v_caster_member_id,'caster_sheet_revision',v_caster_binding.revision,
    'caster_state_revision',v_caster.state_revision,
    'target_actor_id',v_member::text,'target_state_revision',v_target.state_revision,
    'encounter_id',v_encounter.encounter_id,'encounter_revision',v_encounter.revision,
    'sheet_revision',v_target_binding.revision,'ability',v_save_ability,'save_dc',v_save_dc,
    'dice',v_dice,'natural',v_natural,'ability_modifier',v_target_modifier,
    'proficient',v_target_proficient,'proficiency_bonus',v_target_proficiency,
    'saving_throw_bonus',v_save_bonus,'total',v_total,'success',v_success,
    'auto_failure',v_auto_fail,'mode',v_mode,'roll_authority','s02_server'
  );
  INSERT INTO gm_s02.receipts(id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at)
  VALUES(v_receipt_id,v_permit_id,v_room.id,v_member,v_action_id,v_room.turn_no,
    v_result,clock_timestamp()+interval '1 year',clock_timestamp());

  INSERT INTO gm_s02.spell_roll_receipts(
    parent_receipt_id,room_id,member_id,encounter_id,encounter_revision,
    sheet_revision,turn_no,spell_id,effect_id,kind,scope,target_actor_id,
    target_state_revision,dice_expression,critical,total,dice
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_encounter.encounter_id,v_encounter.revision,
    v_target_binding.revision,v_room.turn_no,v_spell_id,v_effect_id,'damage','target',
    v_member::text,v_target.state_revision,v_damage_formula,false,v_damage_total,v_damage_dice
  );

  v_message:=format('Büyü kurtulma atışı · %s · %s kurtarması · DC %s · D20 [%s] · %s%s = %s · %s',
    v_spell.name_tr,
    CASE v_save_ability WHEN 'str' THEN 'Güç' WHEN 'dex' THEN 'Çeviklik'
      WHEN 'con' THEN 'Dayanıklılık' WHEN 'int' THEN 'Zekâ' WHEN 'wis' THEN 'Bilgelik' ELSE 'Karizma' END,
    v_save_dc,array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_dice)),', '),
    CASE WHEN v_total-v_natural>=0 THEN '+' ELSE '' END,v_total-v_natural,v_total,
    CASE WHEN v_auto_fail THEN 'DURUM NEDENİYLE BAŞARISIZ'
      WHEN v_success THEN 'BAŞARILI' ELSE 'BAŞARISIZ' END);
  v_message:=v_message||format(' · Hasar [%s] = %s %s',
    array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_damage_dice)),', '),
    v_damage_total,v_damage_type);
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_message,'party');

  v_output:=jsonb_build_object('status','resolved','request_kind','spell_saving_throw',
    'gm_message_id',v_gm_message.id,'marker_index',v_marker_index,
    'receipt_id',v_receipt_id,'permit_id',v_permit_id,'result',v_result,
    'damage_receipt',jsonb_build_object('kind','damage','dice_expression',v_damage_formula,
      'total',v_damage_total,'dice',v_damage_dice,'critical',false),'roll_message',v_message);
  INSERT INTO gm_s02.roll_requests(room_id,member_id,gm_message_id,request_kind,marker_index,permit_id,rpc_result)
  VALUES(v_room.id,v_member,v_gm_message.id,'spell_saving_throw',v_marker_index,v_permit_id,v_output);
  RETURN v_output;
END;
$fn$;

ALTER FUNCTION public.s02_roll_gm_spell_save_v1(text,text,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_roll_gm_spell_save_v1(text,text,integer) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_spell_save_v1(text,text,integer) TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;
 THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_DAMAGE_TYPE_INVALID';
  END IF;
  IF v_save_ability IS NULL THEN RAISE EXCEPTION 'S02_SPELL_SAVE_ABILITY_INVALID'; END IF;

  v_caster_sheet:=v_caster_binding.approved_sheet;
  v_target_sheet:=v_target_binding.approved_sheet;
  IF coalesce(v_caster_sheet->>'level','') !~ '^[1-9][0-9]?$'
     OR coalesce(v_target_sheet->>'level','') !~ '^[1-9][0-9]?$'
     OR jsonb_typeof(v_caster_sheet->'abilityScores') IS DISTINCT FROM 'object'
     OR jsonb_typeof(v_target_sheet->'abilityScores') IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_CHARACTER_SNAPSHOT_INVALID';
  END IF;
  v_caster_level:=(v_caster_sheet->>'level')::integer;
  v_target_level:=(v_target_sheet->>'level')::integer;
  IF v_caster_level NOT BETWEEN 1 AND 20 OR v_target_level NOT BETWEEN 1 AND 20 THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_CHARACTER_LEVEL_INVALID';
  END IF;

  v_spellcasting:=coalesce(v_caster_sheet->'spellcasting','{}'::jsonb);
  v_caster_class:=regexp_replace(translate(lower(coalesce(v_caster_sheet->>'class',v_caster_sheet->>'className','')),'çğıöşü','cgiosu'),'[^a-z0-9]','','g');
  v_caster_subclass:=regexp_replace(lower(coalesce(v_caster_sheet->>'subclass','')),'[^a-z0-9]','','g');
  v_caster_ability:=gm_combat.normalize_ability_2014(coalesce(nullif(v_spellcasting->>'castingAbility',''),
    CASE v_caster_class
      WHEN 'bard' THEN 'cha' WHEN 'cleric' THEN 'wis' WHEN 'druid' THEN 'wis'
      WHEN 'paladin' THEN 'cha' WHEN 'ranger' THEN 'wis' WHEN 'sorcerer' THEN 'cha'
      WHEN 'warlock' THEN 'cha' WHEN 'sehhar' THEN 'cha' WHEN 'wizard' THEN 'int'
      WHEN 'fighter' THEN CASE WHEN v_caster_subclass='eldritchknight' THEN 'int' END
      WHEN 'rogue' THEN CASE WHEN v_caster_subclass='arcanetrickster' THEN 'int' END
    END));
  IF v_caster_ability IS NULL
     OR coalesce(v_caster_sheet->'abilityScores'->>v_caster_ability,'') !~ '^[0-9]{1,2}$' THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_CASTER_ABILITY_UNAVAILABLE';
  END IF;
  v_caster_score:=(v_caster_sheet->'abilityScores'->>v_caster_ability)::integer;
  IF v_caster_score NOT BETWEEN 3 AND 30 THEN RAISE EXCEPTION 'S02_SPELL_SAVE_CASTER_ABILITY_INVALID'; END IF;
  v_caster_modifier:=floor((v_caster_score-10)::numeric/2)::integer;
  v_caster_proficiency:=2+floor((v_caster_level-1)::numeric/4)::integer;
  v_save_dc:=8+v_caster_modifier+v_caster_proficiency;

  IF coalesce(v_target_sheet->'abilityScores'->>v_save_ability,'') !~ '^[0-9]{1,2}$' THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_TARGET_ABILITY_UNAVAILABLE';
  END IF;
  v_target_score:=(v_target_sheet->'abilityScores'->>v_save_ability)::integer;
  IF v_target_score NOT BETWEEN 3 AND 30 THEN RAISE EXCEPTION 'S02_SPELL_SAVE_TARGET_ABILITY_INVALID'; END IF;
  v_target_modifier:=floor((v_target_score-10)::numeric/2)::integer;
  v_target_proficiency:=2+floor((v_target_level-1)::numeric/4)::integer;
  v_target_proficient:=gm_combat.has_saving_throw_proficiency_2014(v_target_sheet,v_save_ability);
  v_save_bonus:=gm_combat.saving_throw_bonus_2014(v_target_sheet,v_save_ability);

  PERFORM 1 FROM gm_combat.combatant_states WHERE room_id=v_room.id
   AND encounter_id=v_encounter.encounter_id
   AND actor_id IN (v_member::text,v_caster_member_id::text)
   ORDER BY actor_id FOR UPDATE;
  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id AND actor_id=v_member::text;
  SELECT * INTO v_caster FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id AND actor_id=v_caster_member_id::text;
  IF v_target.actor_id IS NULL OR v_target.actor_type<>'player'
     OR v_caster.actor_id IS NULL OR v_caster.actor_type<>'player' THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_PLAYER_COMBATANTS_REQUIRED';
  END IF;
  IF v_target.source_revision IS DISTINCT FROM v_target_binding.revision
     OR v_caster.source_revision IS DISTINCT FROM v_caster_binding.revision THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_COMBATANT_SHEET_REVISION_CHANGED';
  END IF;

  -- Restrained DEX saves have disadvantage; petrified STR/DEX saves have advantage.
  -- Paralyzed, stunned and unconscious targets automatically fail STR/DEX saves.
  v_advantage:=v_save_ability IN ('str','dex') AND EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) AS cond(value)
     WHERE lower(coalesce(cond.value->>'condition_id',cond.value->>'conditionId',cond.value #>> '{}'))='petrified');
  v_disadvantage:=v_save_ability='dex' AND EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) AS cond(value)
     WHERE lower(coalesce(cond.value->>'condition_id',cond.value->>'conditionId',cond.value #>> '{}'))='restrained');
  v_auto_fail:=v_save_ability IN ('str','dex') AND EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) AS cond(value)
     WHERE lower(coalesce(cond.value->>'condition_id',cond.value->>'conditionId',cond.value #>> '{}'))
       IN ('paralyzed','stunned','unconscious'));
  IF v_advantage AND v_disadvantage THEN v_advantage:=false; v_disadvantage:=false; END IF;
  v_natural_a:=1+floor(random()*20)::integer;
  IF v_advantage OR v_disadvantage THEN
    v_natural_b:=1+floor(random()*20)::integer;
    v_natural:=CASE WHEN v_advantage THEN greatest(v_natural_a,v_natural_b) ELSE least(v_natural_a,v_natural_b) END;
    v_dice:=jsonb_build_array(v_natural_a,v_natural_b);
    v_mode:=CASE WHEN v_advantage THEN 'advantage' ELSE 'disadvantage' END;
  ELSE
    v_natural:=v_natural_a;
    v_dice:=jsonb_build_array(v_natural_a);
  END IF;
  v_total:=v_natural+v_target_modifier+
    CASE WHEN v_target_proficient THEN v_target_proficiency ELSE 0 END+v_save_bonus;
  v_success:=NOT v_auto_fail AND v_total>=v_save_dc;

  v_permit_content:=format('GM_SPELL_SAVE:%s:%s:%s:%s:%s:%s:%s:%s',
    v_gm_message.id,v_marker_index,v_member,v_caster_member_id,v_spell_id,
    v_effect_id,v_encounter.revision,v_target_binding.revision);
  INSERT INTO gm_s02.permits(
    id,room_id,member_id,action_id,turn_no,ability,skill,mode,expires_at,content_hash,sheet_revision
  ) VALUES (
    v_permit_id,v_room.id,v_member,v_action_id,v_room.turn_no,v_save_ability,NULL,v_mode,
    clock_timestamp()+interval '5 minutes',
    encode(sha256(convert_to(trim(v_permit_content),'UTF8')),'hex'),v_target_binding.revision
  );

  v_result:=jsonb_build_object(
    'roll_kind','spell_saving_throw','spell_id',v_spell_id,'effect_id',v_effect_id,
    'caster_member_id',v_caster_member_id,'caster_sheet_revision',v_caster_binding.revision,
    'caster_state_revision',v_caster.state_revision,
    'target_actor_id',v_member::text,'target_state_revision',v_target.state_revision,
    'encounter_id',v_encounter.encounter_id,'encounter_revision',v_encounter.revision,
    'sheet_revision',v_target_binding.revision,'ability',v_save_ability,'save_dc',v_save_dc,
    'dice',v_dice,'natural',v_natural,'ability_modifier',v_target_modifier,
    'proficient',v_target_proficient,'proficiency_bonus',v_target_proficiency,
    'saving_throw_bonus',v_save_bonus,'total',v_total,'success',v_success,
    'auto_failure',v_auto_fail,'mode',v_mode,'roll_authority','s02_server'
  );
  INSERT INTO gm_s02.receipts(id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at)
  VALUES(v_receipt_id,v_permit_id,v_room.id,v_member,v_action_id,v_room.turn_no,
    v_result,clock_timestamp()+interval '1 year',clock_timestamp());

  INSERT INTO gm_s02.spell_roll_receipts(
    parent_receipt_id,room_id,member_id,encounter_id,encounter_revision,
    sheet_revision,turn_no,spell_id,effect_id,kind,scope,target_actor_id,
    target_state_revision,dice_expression,critical,total,dice
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_encounter.encounter_id,v_encounter.revision,
    v_target_binding.revision,v_room.turn_no,v_spell_id,v_effect_id,'damage','target',
    v_member::text,v_target.state_revision,v_damage_formula,false,v_damage_total,v_damage_dice
  );

  v_message:=format('Büyü kurtulma atışı · %s · %s kurtarması · DC %s · D20 [%s] · %s%s = %s · %s',
    v_spell.name_tr,
    CASE v_save_ability WHEN 'str' THEN 'Güç' WHEN 'dex' THEN 'Çeviklik'
      WHEN 'con' THEN 'Dayanıklılık' WHEN 'int' THEN 'Zekâ' WHEN 'wis' THEN 'Bilgelik' ELSE 'Karizma' END,
    v_save_dc,array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_dice)),', '),
    CASE WHEN v_total-v_natural>=0 THEN '+' ELSE '' END,v_total-v_natural,v_total,
    CASE WHEN v_auto_fail THEN 'DURUM NEDENİYLE BAŞARISIZ'
      WHEN v_success THEN 'BAŞARILI' ELSE 'BAŞARISIZ' END);
  v_message:=v_message||format(' · Hasar [%s] = %s %s',
    array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_damage_dice)),', '),
    v_damage_total,v_damage_type);
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_message,'party');

  v_output:=jsonb_build_object('status','resolved','request_kind','spell_saving_throw',
    'gm_message_id',v_gm_message.id,'marker_index',v_marker_index,
    'receipt_id',v_receipt_id,'permit_id',v_permit_id,'result',v_result,
    'damage_receipt',jsonb_build_object('kind','damage','dice_expression',v_damage_formula,
      'total',v_damage_total,'dice',v_damage_dice,'critical',false),'roll_message',v_message);
  INSERT INTO gm_s02.roll_requests(room_id,member_id,gm_message_id,request_kind,marker_index,permit_id,rpc_result)
  VALUES(v_room.id,v_member,v_gm_message.id,'spell_saving_throw',v_marker_index,v_permit_id,v_output);
  RETURN v_output;
END;
$fn$;

ALTER FUNCTION public.s02_roll_gm_spell_save_v1(text,text,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_roll_gm_spell_save_v1(text,text,integer) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_spell_save_v1(text,text,integer) TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;
);
  IF v_damage_dice_match IS NULL THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_DAMAGE_FORMULA_UNSUPPORTED';
  END IF;
  v_damage_count:=v_damage_dice_match[1]::integer;
  v_damage_sides:=v_damage_dice_match[2]::integer;
  FOR v_ordinality IN 1..v_damage_count LOOP
    v_damage_die:=1+floor(random()*v_damage_sides)::integer;
    v_damage_total:=v_damage_total+v_damage_die;
    v_damage_dice:=v_damage_dice||jsonb_build_array(v_damage_die);
  END LOOP;

  v_spellcasting:=coalesce(v_caster_sheet->'spellcasting','{}'::jsonb);
  v_caster_class:=regexp_replace(translate(lower(coalesce(v_caster_sheet->>'class',v_caster_sheet->>'className','')),'çğıöşü','cgiosu'),'[^a-z0-9]','','g');
  v_caster_subclass:=regexp_replace(lower(coalesce(v_caster_sheet->>'subclass','')),'[^a-z0-9]','','g');
  v_caster_ability:=gm_combat.normalize_ability_2014(coalesce(nullif(v_spellcasting->>'castingAbility',''),
    CASE v_caster_class
      WHEN 'bard' THEN 'cha' WHEN 'cleric' THEN 'wis' WHEN 'druid' THEN 'wis'
      WHEN 'paladin' THEN 'cha' WHEN 'ranger' THEN 'wis' WHEN 'sorcerer' THEN 'cha'
      WHEN 'warlock' THEN 'cha' WHEN 'sehhar' THEN 'cha' WHEN 'wizard' THEN 'int'
      WHEN 'fighter' THEN CASE WHEN v_caster_subclass='eldritchknight' THEN 'int' END
      WHEN 'rogue' THEN CASE WHEN v_caster_subclass='arcanetrickster' THEN 'int' END
    END));
  IF v_caster_ability IS NULL
     OR coalesce(v_caster_sheet->'abilityScores'->>v_caster_ability,'') !~ '^[0-9]{1,2}$' THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_CASTER_ABILITY_UNAVAILABLE';
  END IF;
  v_caster_score:=(v_caster_sheet->'abilityScores'->>v_caster_ability)::integer;
  IF v_caster_score NOT BETWEEN 3 AND 30 THEN RAISE EXCEPTION 'S02_SPELL_SAVE_CASTER_ABILITY_INVALID'; END IF;
  v_caster_modifier:=floor((v_caster_score-10)::numeric/2)::integer;
  v_caster_proficiency:=2+floor((v_caster_level-1)::numeric/4)::integer;
  v_save_dc:=8+v_caster_modifier+v_caster_proficiency;

  IF coalesce(v_target_sheet->'abilityScores'->>v_save_ability,'') !~ '^[0-9]{1,2}$' THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_TARGET_ABILITY_UNAVAILABLE';
  END IF;
  v_target_score:=(v_target_sheet->'abilityScores'->>v_save_ability)::integer;
  IF v_target_score NOT BETWEEN 3 AND 30 THEN RAISE EXCEPTION 'S02_SPELL_SAVE_TARGET_ABILITY_INVALID'; END IF;
  v_target_modifier:=floor((v_target_score-10)::numeric/2)::integer;
  v_target_proficiency:=2+floor((v_target_level-1)::numeric/4)::integer;
  v_target_proficient:=gm_combat.has_saving_throw_proficiency_2014(v_target_sheet,v_save_ability);
  v_save_bonus:=gm_combat.saving_throw_bonus_2014(v_target_sheet,v_save_ability);

  PERFORM 1 FROM gm_combat.combatant_states WHERE room_id=v_room.id
   AND encounter_id=v_encounter.encounter_id
   AND actor_id IN (v_member::text,v_caster_member_id::text)
   ORDER BY actor_id FOR UPDATE;
  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id AND actor_id=v_member::text;
  SELECT * INTO v_caster FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id AND actor_id=v_caster_member_id::text;
  IF v_target.actor_id IS NULL OR v_target.actor_type<>'player'
     OR v_caster.actor_id IS NULL OR v_caster.actor_type<>'player' THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_PLAYER_COMBATANTS_REQUIRED';
  END IF;
  IF v_target.source_revision IS DISTINCT FROM v_target_binding.revision
     OR v_caster.source_revision IS DISTINCT FROM v_caster_binding.revision THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_COMBATANT_SHEET_REVISION_CHANGED';
  END IF;

  -- Restrained DEX saves have disadvantage; petrified STR/DEX saves have advantage.
  -- Paralyzed, stunned and unconscious targets automatically fail STR/DEX saves.
  v_advantage:=v_save_ability IN ('str','dex') AND EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) AS cond(value)
     WHERE lower(coalesce(cond.value->>'condition_id',cond.value->>'conditionId',cond.value #>> '{}'))='petrified');
  v_disadvantage:=v_save_ability='dex' AND EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) AS cond(value)
     WHERE lower(coalesce(cond.value->>'condition_id',cond.value->>'conditionId',cond.value #>> '{}'))='restrained');
  v_auto_fail:=v_save_ability IN ('str','dex') AND EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) AS cond(value)
     WHERE lower(coalesce(cond.value->>'condition_id',cond.value->>'conditionId',cond.value #>> '{}'))
       IN ('paralyzed','stunned','unconscious'));
  IF v_advantage AND v_disadvantage THEN v_advantage:=false; v_disadvantage:=false; END IF;
  v_natural_a:=1+floor(random()*20)::integer;
  IF v_advantage OR v_disadvantage THEN
    v_natural_b:=1+floor(random()*20)::integer;
    v_natural:=CASE WHEN v_advantage THEN greatest(v_natural_a,v_natural_b) ELSE least(v_natural_a,v_natural_b) END;
    v_dice:=jsonb_build_array(v_natural_a,v_natural_b);
    v_mode:=CASE WHEN v_advantage THEN 'advantage' ELSE 'disadvantage' END;
  ELSE
    v_natural:=v_natural_a;
    v_dice:=jsonb_build_array(v_natural_a);
  END IF;
  v_total:=v_natural+v_target_modifier+
    CASE WHEN v_target_proficient THEN v_target_proficiency ELSE 0 END+v_save_bonus;
  v_success:=NOT v_auto_fail AND v_total>=v_save_dc;

  v_permit_content:=format('GM_SPELL_SAVE:%s:%s:%s:%s:%s:%s:%s:%s',
    v_gm_message.id,v_marker_index,v_member,v_caster_member_id,v_spell_id,
    v_effect_id,v_encounter.revision,v_target_binding.revision);
  INSERT INTO gm_s02.permits(
    id,room_id,member_id,action_id,turn_no,ability,skill,mode,expires_at,content_hash,sheet_revision
  ) VALUES (
    v_permit_id,v_room.id,v_member,v_action_id,v_room.turn_no,v_save_ability,NULL,v_mode,
    clock_timestamp()+interval '5 minutes',
    encode(sha256(convert_to(trim(v_permit_content),'UTF8')),'hex'),v_target_binding.revision
  );

  v_result:=jsonb_build_object(
    'roll_kind','spell_saving_throw','spell_id',v_spell_id,'effect_id',v_effect_id,
    'caster_member_id',v_caster_member_id,'caster_sheet_revision',v_caster_binding.revision,
    'caster_state_revision',v_caster.state_revision,
    'target_actor_id',v_member::text,'target_state_revision',v_target.state_revision,
    'encounter_id',v_encounter.encounter_id,'encounter_revision',v_encounter.revision,
    'sheet_revision',v_target_binding.revision,'ability',v_save_ability,'save_dc',v_save_dc,
    'dice',v_dice,'natural',v_natural,'ability_modifier',v_target_modifier,
    'proficient',v_target_proficient,'proficiency_bonus',v_target_proficiency,
    'saving_throw_bonus',v_save_bonus,'total',v_total,'success',v_success,
    'auto_failure',v_auto_fail,'mode',v_mode,'roll_authority','s02_server'
  );
  INSERT INTO gm_s02.receipts(id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at)
  VALUES(v_receipt_id,v_permit_id,v_room.id,v_member,v_action_id,v_room.turn_no,
    v_result,clock_timestamp()+interval '1 year',clock_timestamp());

  INSERT INTO gm_s02.spell_roll_receipts(
    parent_receipt_id,room_id,member_id,encounter_id,encounter_revision,
    sheet_revision,turn_no,spell_id,effect_id,kind,scope,target_actor_id,
    target_state_revision,dice_expression,critical,total,dice
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_encounter.encounter_id,v_encounter.revision,
    v_target_binding.revision,v_room.turn_no,v_spell_id,v_effect_id,'damage','target',
    v_member::text,v_target.state_revision,v_damage_formula,false,v_damage_total,v_damage_dice
  );

  v_message:=format('Büyü kurtulma atışı · %s · %s kurtarması · DC %s · D20 [%s] · %s%s = %s · %s',
    v_spell.name_tr,
    CASE v_save_ability WHEN 'str' THEN 'Güç' WHEN 'dex' THEN 'Çeviklik'
      WHEN 'con' THEN 'Dayanıklılık' WHEN 'int' THEN 'Zekâ' WHEN 'wis' THEN 'Bilgelik' ELSE 'Karizma' END,
    v_save_dc,array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_dice)),', '),
    CASE WHEN v_total-v_natural>=0 THEN '+' ELSE '' END,v_total-v_natural,v_total,
    CASE WHEN v_auto_fail THEN 'DURUM NEDENİYLE BAŞARISIZ'
      WHEN v_success THEN 'BAŞARILI' ELSE 'BAŞARISIZ' END);
  v_message:=v_message||format(' · Hasar [%s] = %s %s',
    array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_damage_dice)),', '),
    v_damage_total,v_damage_type);
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_message,'party');

  v_output:=jsonb_build_object('status','resolved','request_kind','spell_saving_throw',
    'gm_message_id',v_gm_message.id,'marker_index',v_marker_index,
    'receipt_id',v_receipt_id,'permit_id',v_permit_id,'result',v_result,
    'damage_receipt',jsonb_build_object('kind','damage','dice_expression',v_damage_formula,
      'total',v_damage_total,'dice',v_damage_dice,'critical',false),'roll_message',v_message);
  INSERT INTO gm_s02.roll_requests(room_id,member_id,gm_message_id,request_kind,marker_index,permit_id,rpc_result)
  VALUES(v_room.id,v_member,v_gm_message.id,'spell_saving_throw',v_marker_index,v_permit_id,v_output);
  RETURN v_output;
END;
$fn$;

ALTER FUNCTION public.s02_roll_gm_spell_save_v1(text,text,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_roll_gm_spell_save_v1(text,text,integer) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_spell_save_v1(text,text,integer) TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;
 THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_DAMAGE_TYPE_INVALID';
  END IF;
  IF v_save_ability IS NULL THEN RAISE EXCEPTION 'S02_SPELL_SAVE_ABILITY_INVALID'; END IF;

  v_caster_sheet:=v_caster_binding.approved_sheet;
  v_target_sheet:=v_target_binding.approved_sheet;
  IF coalesce(v_caster_sheet->>'level','') !~ '^[1-9][0-9]?$'
     OR coalesce(v_target_sheet->>'level','') !~ '^[1-9][0-9]?$'
     OR jsonb_typeof(v_caster_sheet->'abilityScores') IS DISTINCT FROM 'object'
     OR jsonb_typeof(v_target_sheet->'abilityScores') IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_CHARACTER_SNAPSHOT_INVALID';
  END IF;
  v_caster_level:=(v_caster_sheet->>'level')::integer;
  v_target_level:=(v_target_sheet->>'level')::integer;
  IF v_caster_level NOT BETWEEN 1 AND 20 OR v_target_level NOT BETWEEN 1 AND 20 THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_CHARACTER_LEVEL_INVALID';
  END IF;

  v_spellcasting:=coalesce(v_caster_sheet->'spellcasting','{}'::jsonb);
  v_caster_class:=regexp_replace(translate(lower(coalesce(v_caster_sheet->>'class',v_caster_sheet->>'className','')),'çğıöşü','cgiosu'),'[^a-z0-9]','','g');
  v_caster_subclass:=regexp_replace(lower(coalesce(v_caster_sheet->>'subclass','')),'[^a-z0-9]','','g');
  v_caster_ability:=gm_combat.normalize_ability_2014(coalesce(nullif(v_spellcasting->>'castingAbility',''),
    CASE v_caster_class
      WHEN 'bard' THEN 'cha' WHEN 'cleric' THEN 'wis' WHEN 'druid' THEN 'wis'
      WHEN 'paladin' THEN 'cha' WHEN 'ranger' THEN 'wis' WHEN 'sorcerer' THEN 'cha'
      WHEN 'warlock' THEN 'cha' WHEN 'sehhar' THEN 'cha' WHEN 'wizard' THEN 'int'
      WHEN 'fighter' THEN CASE WHEN v_caster_subclass='eldritchknight' THEN 'int' END
      WHEN 'rogue' THEN CASE WHEN v_caster_subclass='arcanetrickster' THEN 'int' END
    END));
  IF v_caster_ability IS NULL
     OR coalesce(v_caster_sheet->'abilityScores'->>v_caster_ability,'') !~ '^[0-9]{1,2}$' THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_CASTER_ABILITY_UNAVAILABLE';
  END IF;
  v_caster_score:=(v_caster_sheet->'abilityScores'->>v_caster_ability)::integer;
  IF v_caster_score NOT BETWEEN 3 AND 30 THEN RAISE EXCEPTION 'S02_SPELL_SAVE_CASTER_ABILITY_INVALID'; END IF;
  v_caster_modifier:=floor((v_caster_score-10)::numeric/2)::integer;
  v_caster_proficiency:=2+floor((v_caster_level-1)::numeric/4)::integer;
  v_save_dc:=8+v_caster_modifier+v_caster_proficiency;

  IF coalesce(v_target_sheet->'abilityScores'->>v_save_ability,'') !~ '^[0-9]{1,2}$' THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_TARGET_ABILITY_UNAVAILABLE';
  END IF;
  v_target_score:=(v_target_sheet->'abilityScores'->>v_save_ability)::integer;
  IF v_target_score NOT BETWEEN 3 AND 30 THEN RAISE EXCEPTION 'S02_SPELL_SAVE_TARGET_ABILITY_INVALID'; END IF;
  v_target_modifier:=floor((v_target_score-10)::numeric/2)::integer;
  v_target_proficiency:=2+floor((v_target_level-1)::numeric/4)::integer;
  v_target_proficient:=gm_combat.has_saving_throw_proficiency_2014(v_target_sheet,v_save_ability);
  v_save_bonus:=gm_combat.saving_throw_bonus_2014(v_target_sheet,v_save_ability);

  PERFORM 1 FROM gm_combat.combatant_states WHERE room_id=v_room.id
   AND encounter_id=v_encounter.encounter_id
   AND actor_id IN (v_member::text,v_caster_member_id::text)
   ORDER BY actor_id FOR UPDATE;
  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id AND actor_id=v_member::text;
  SELECT * INTO v_caster FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id AND actor_id=v_caster_member_id::text;
  IF v_target.actor_id IS NULL OR v_target.actor_type<>'player'
     OR v_caster.actor_id IS NULL OR v_caster.actor_type<>'player' THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_PLAYER_COMBATANTS_REQUIRED';
  END IF;
  IF v_target.source_revision IS DISTINCT FROM v_target_binding.revision
     OR v_caster.source_revision IS DISTINCT FROM v_caster_binding.revision THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_COMBATANT_SHEET_REVISION_CHANGED';
  END IF;

  -- Restrained DEX saves have disadvantage; petrified STR/DEX saves have advantage.
  -- Paralyzed, stunned and unconscious targets automatically fail STR/DEX saves.
  v_advantage:=v_save_ability IN ('str','dex') AND EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) AS cond(value)
     WHERE lower(coalesce(cond.value->>'condition_id',cond.value->>'conditionId',cond.value #>> '{}'))='petrified');
  v_disadvantage:=v_save_ability='dex' AND EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) AS cond(value)
     WHERE lower(coalesce(cond.value->>'condition_id',cond.value->>'conditionId',cond.value #>> '{}'))='restrained');
  v_auto_fail:=v_save_ability IN ('str','dex') AND EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) AS cond(value)
     WHERE lower(coalesce(cond.value->>'condition_id',cond.value->>'conditionId',cond.value #>> '{}'))
       IN ('paralyzed','stunned','unconscious'));
  IF v_advantage AND v_disadvantage THEN v_advantage:=false; v_disadvantage:=false; END IF;
  v_natural_a:=1+floor(random()*20)::integer;
  IF v_advantage OR v_disadvantage THEN
    v_natural_b:=1+floor(random()*20)::integer;
    v_natural:=CASE WHEN v_advantage THEN greatest(v_natural_a,v_natural_b) ELSE least(v_natural_a,v_natural_b) END;
    v_dice:=jsonb_build_array(v_natural_a,v_natural_b);
    v_mode:=CASE WHEN v_advantage THEN 'advantage' ELSE 'disadvantage' END;
  ELSE
    v_natural:=v_natural_a;
    v_dice:=jsonb_build_array(v_natural_a);
  END IF;
  v_total:=v_natural+v_target_modifier+
    CASE WHEN v_target_proficient THEN v_target_proficiency ELSE 0 END+v_save_bonus;
  v_success:=NOT v_auto_fail AND v_total>=v_save_dc;

  v_permit_content:=format('GM_SPELL_SAVE:%s:%s:%s:%s:%s:%s:%s:%s',
    v_gm_message.id,v_marker_index,v_member,v_caster_member_id,v_spell_id,
    v_effect_id,v_encounter.revision,v_target_binding.revision);
  INSERT INTO gm_s02.permits(
    id,room_id,member_id,action_id,turn_no,ability,skill,mode,expires_at,content_hash,sheet_revision
  ) VALUES (
    v_permit_id,v_room.id,v_member,v_action_id,v_room.turn_no,v_save_ability,NULL,v_mode,
    clock_timestamp()+interval '5 minutes',
    encode(sha256(convert_to(trim(v_permit_content),'UTF8')),'hex'),v_target_binding.revision
  );

  v_result:=jsonb_build_object(
    'roll_kind','spell_saving_throw','spell_id',v_spell_id,'effect_id',v_effect_id,
    'caster_member_id',v_caster_member_id,'caster_sheet_revision',v_caster_binding.revision,
    'caster_state_revision',v_caster.state_revision,
    'target_actor_id',v_member::text,'target_state_revision',v_target.state_revision,
    'encounter_id',v_encounter.encounter_id,'encounter_revision',v_encounter.revision,
    'sheet_revision',v_target_binding.revision,'ability',v_save_ability,'save_dc',v_save_dc,
    'dice',v_dice,'natural',v_natural,'ability_modifier',v_target_modifier,
    'proficient',v_target_proficient,'proficiency_bonus',v_target_proficiency,
    'saving_throw_bonus',v_save_bonus,'total',v_total,'success',v_success,
    'auto_failure',v_auto_fail,'mode',v_mode,'roll_authority','s02_server'
  );
  INSERT INTO gm_s02.receipts(id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at)
  VALUES(v_receipt_id,v_permit_id,v_room.id,v_member,v_action_id,v_room.turn_no,
    v_result,clock_timestamp()+interval '1 year',clock_timestamp());

  INSERT INTO gm_s02.spell_roll_receipts(
    parent_receipt_id,room_id,member_id,encounter_id,encounter_revision,
    sheet_revision,turn_no,spell_id,effect_id,kind,scope,target_actor_id,
    target_state_revision,dice_expression,critical,total,dice
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_encounter.encounter_id,v_encounter.revision,
    v_target_binding.revision,v_room.turn_no,v_spell_id,v_effect_id,'damage','target',
    v_member::text,v_target.state_revision,v_damage_formula,false,v_damage_total,v_damage_dice
  );

  v_message:=format('Büyü kurtulma atışı · %s · %s kurtarması · DC %s · D20 [%s] · %s%s = %s · %s',
    v_spell.name_tr,
    CASE v_save_ability WHEN 'str' THEN 'Güç' WHEN 'dex' THEN 'Çeviklik'
      WHEN 'con' THEN 'Dayanıklılık' WHEN 'int' THEN 'Zekâ' WHEN 'wis' THEN 'Bilgelik' ELSE 'Karizma' END,
    v_save_dc,array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_dice)),', '),
    CASE WHEN v_total-v_natural>=0 THEN '+' ELSE '' END,v_total-v_natural,v_total,
    CASE WHEN v_auto_fail THEN 'DURUM NEDENİYLE BAŞARISIZ'
      WHEN v_success THEN 'BAŞARILI' ELSE 'BAŞARISIZ' END);
  v_message:=v_message||format(' · Hasar [%s] = %s %s',
    array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_damage_dice)),', '),
    v_damage_total,v_damage_type);
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_message,'party');

  v_output:=jsonb_build_object('status','resolved','request_kind','spell_saving_throw',
    'gm_message_id',v_gm_message.id,'marker_index',v_marker_index,
    'receipt_id',v_receipt_id,'permit_id',v_permit_id,'result',v_result,
    'damage_receipt',jsonb_build_object('kind','damage','dice_expression',v_damage_formula,
      'total',v_damage_total,'dice',v_damage_dice,'critical',false),'roll_message',v_message);
  INSERT INTO gm_s02.roll_requests(room_id,member_id,gm_message_id,request_kind,marker_index,permit_id,rpc_result)
  VALUES(v_room.id,v_member,v_gm_message.id,'spell_saving_throw',v_marker_index,v_permit_id,v_output);
  RETURN v_output;
END;
$fn$;

ALTER FUNCTION public.s02_roll_gm_spell_save_v1(text,text,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_roll_gm_spell_save_v1(text,text,integer) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_spell_save_v1(text,text,integer) TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;
