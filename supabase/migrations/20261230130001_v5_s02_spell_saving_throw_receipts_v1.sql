-- S-02 2014 spell saving throws for single-target player-character effects.
-- GM markers bind caster, target, verified spell and effect. DC/bonuses are server-derived.
BEGIN;

ALTER TABLE gm_s02.roll_requests
  DROP CONSTRAINT IF EXISTS roll_requests_request_kind_check;
ALTER TABLE gm_s02.roll_requests
  ADD CONSTRAINT roll_requests_request_kind_check
  CHECK (request_kind IN ('check','initiative','attack','spell_attack','spell_healing','spell_saving_throw'));

ALTER TABLE gm_s02.spell_roll_receipts
  ADD COLUMN IF NOT EXISTS caster_member_id uuid,
  ADD COLUMN IF NOT EXISTS caster_sheet_revision bigint,
  ADD COLUMN IF NOT EXISTS caster_state_revision bigint;
ALTER TABLE gm_s02.spell_roll_receipts
  DROP CONSTRAINT IF EXISTS spell_roll_receipts_total_check;
ALTER TABLE gm_s02.spell_roll_receipts
  ADD CONSTRAINT spell_roll_receipts_total_check
  CHECK (total IS NULL OR total BETWEEN -100 AND 100000);

DO $constraint$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint
    WHERE conname='spell_roll_receipts_save_caster_binding_v1'
      AND conrelid='gm_s02.spell_roll_receipts'::regclass) THEN
    ALTER TABLE gm_s02.spell_roll_receipts
      ADD CONSTRAINT spell_roll_receipts_save_caster_binding_v1
      CHECK (kind<>'saving_throw' OR
        (caster_member_id IS NOT NULL AND caster_sheet_revision IS NOT NULL
         AND caster_sheet_revision>=0 AND caster_state_revision IS NOT NULL
         AND caster_state_revision>0));
  END IF;
END;
$constraint$;

CREATE OR REPLACE FUNCTION gm_combat.normalize_ability_2014(p_ability text)
RETURNS text LANGUAGE sql IMMUTABLE SECURITY DEFINER SET search_path=pg_catalog
AS $fn$
  SELECT CASE translate(lower(coalesce(p_ability,'')),'çğıöşü','cgiosu')
    WHEN 'str' THEN 'str' WHEN 'strength' THEN 'str' WHEN 'guc' THEN 'str'
    WHEN 'dex' THEN 'dex' WHEN 'dexterity' THEN 'dex' WHEN 'ceviklik' THEN 'dex'
    WHEN 'con' THEN 'con' WHEN 'constitution' THEN 'con' WHEN 'dayaniklilik' THEN 'con'
    WHEN 'int' THEN 'int' WHEN 'intelligence' THEN 'int' WHEN 'zeka' THEN 'int'
    WHEN 'wis' THEN 'wis' WHEN 'wisdom' THEN 'wis' WHEN 'bilgelik' THEN 'wis'
    WHEN 'cha' THEN 'cha' WHEN 'charisma' THEN 'cha' WHEN 'karizma' THEN 'cha'
    ELSE NULL END;
$fn$;

CREATE OR REPLACE FUNCTION gm_combat.has_saving_throw_proficiency_2014(
  p_sheet jsonb,p_ability text
) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE SECURITY DEFINER SET search_path=pg_catalog,gm_combat
AS $fn$
DECLARE
  v_ability text:=gm_combat.normalize_ability_2014(p_ability);
  v_prof jsonb;
  v_class text;
  v_has boolean:=false;
  v_feats jsonb;
  v_choice jsonb;
BEGIN
  IF v_ability IS NULL OR jsonb_typeof(p_sheet) IS DISTINCT FROM 'object' THEN RETURN false; END IF;
  v_prof:=coalesce(
    p_sheet #> '{classProgressionV1,sheet,savingThrowProficiencies}',
    p_sheet #> '{classProgressionV1,savingThrowProficiencies}',
    p_sheet->'savingThrowProficiencies'
  );
  IF jsonb_typeof(v_prof)='array' THEN
    SELECT EXISTS (SELECT 1 FROM jsonb_array_elements_text(v_prof) AS item(value)
      WHERE gm_combat.normalize_ability_2014(item.value)=v_ability) INTO v_has;
  ELSE
    v_class:=regexp_replace(
      translate(lower(coalesce(p_sheet->>'class',p_sheet->>'className','')),'çğıöşü','cgiosu'),
      '[^a-z0-9]','','g');
    v_has :=
      (v_class IN ('barbarian','barbar') AND v_ability IN ('str','con')) OR
      (v_class IN ('bard','ozan') AND v_ability IN ('dex','cha')) OR
      (v_class IN ('cleric','rahip') AND v_ability IN ('wis','cha')) OR
      (v_class IN ('druid','dogarahibi') AND v_ability IN ('int','wis')) OR
      (v_class IN ('fighter','savasci') AND v_ability IN ('str','con')) OR
      (v_class IN ('monk','kesis') AND v_ability IN ('str','dex')) OR
      (v_class='paladin' AND v_ability IN ('wis','cha')) OR
      (v_class IN ('ranger','izci','korucu','avci') AND v_ability IN ('str','dex')) OR
      (v_class IN ('rogue','duzenbaz') AND v_ability IN ('dex','int')) OR
      (v_class IN ('sorcerer','buyucuasli') AND v_ability IN ('con','cha')) OR
      (v_class IN ('warlock','sehhar') AND v_ability IN ('wis','cha')) OR
      (v_class IN ('wizard','buyucu') AND v_ability IN ('int','wis'));
  END IF;
  IF v_has THEN RETURN true; END IF;

  v_feats:=CASE WHEN jsonb_typeof(p_sheet->'featChoices')='array'
    THEN p_sheet->'featChoices' ELSE '[]'::jsonb END;
  IF jsonb_typeof(p_sheet->'asiChoices')='array' THEN
    SELECT coalesce(jsonb_agg(value),'[]'::jsonb) INTO v_feats
      FROM (
        SELECT value FROM jsonb_array_elements(v_feats)
        UNION ALL SELECT value FROM jsonb_array_elements(p_sheet->'asiChoices') WHERE value->>'type'='feat'
      ) AS feat_rows;
  END IF;
  FOR v_choice IN SELECT value FROM jsonb_array_elements(v_feats)
  LOOP
    IF lower(coalesce(v_choice->>'featId',v_choice->>'feat_id','')) IN
         ('feat_phb_2014_resilient','resilient','feat_resilient')
       OR lower(coalesce(v_choice->>'featName',v_choice->>'name','')) LIKE '%resilient%'
       OR lower(coalesce(v_choice->>'featName',v_choice->>'name','')) LIKE '%dirençli%' THEN
      IF gm_combat.normalize_ability_2014(coalesce(v_choice->>'featAbility',v_choice->>'ability'))=v_ability
      THEN RETURN true; END IF;
    END IF;
  END LOOP;
  RETURN false;
END;
$fn$;

CREATE OR REPLACE FUNCTION gm_combat.saving_throw_bonus_2014(
  p_sheet jsonb,p_ability text
) RETURNS integer
LANGUAGE plpgsql IMMUTABLE SECURITY DEFINER SET search_path=pg_catalog,gm_combat
AS $fn$
DECLARE
  v_ability text:=gm_combat.normalize_ability_2014(p_ability);
  v_long text;
  v_bonuses jsonb;
  v_value jsonb;
  v_text text;
BEGIN
  IF v_ability IS NULL THEN RETURN 0; END IF;
  v_long:=CASE v_ability WHEN 'str' THEN 'strength' WHEN 'dex' THEN 'dexterity'
    WHEN 'con' THEN 'constitution' WHEN 'int' THEN 'intelligence'
    WHEN 'wis' THEN 'wisdom' ELSE 'charisma' END;
  v_bonuses:=coalesce(p_sheet->'savingThrowBonuses',
    p_sheet #> '{classProgressionV1,sheet,savingThrowBonuses}');
  IF jsonb_typeof(v_bonuses)='object' THEN
    v_value:=coalesce(v_bonuses->v_ability,v_bonuses->v_long);
  ELSIF jsonb_typeof(v_bonuses)='array' THEN
    SELECT item.value INTO v_value FROM jsonb_array_elements(v_bonuses) AS item(value)
     WHERE gm_combat.normalize_ability_2014(coalesce(item.value->>'ability',
       item.value->>'abilityId',item.value->>'save'))=v_ability LIMIT 1;
  END IF;
  IF v_value IS NULL THEN RETURN 0; END IF;
  v_text:=CASE WHEN jsonb_typeof(v_value)='object'
    THEN coalesce(v_value->>'bonus',v_value->>'value',v_value->>'amount',v_value->>'modifier')
    ELSE v_value #>> '{}' END;
  IF coalesce(v_text,'') !~ '^-?[0-9]{1,3}$' THEN RETURN 0; END IF;
  RETURN least(50,greatest(-50,v_text::integer));
END;
$fn$;

ALTER FUNCTION gm_combat.normalize_ability_2014(text) OWNER TO postgres;
ALTER FUNCTION gm_combat.has_saving_throw_proficiency_2014(jsonb,text) OWNER TO postgres;
ALTER FUNCTION gm_combat.saving_throw_bonus_2014(jsonb,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_combat.normalize_ability_2014(text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_combat.has_saving_throw_proficiency_2014(jsonb,text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_combat.saving_throw_bonus_2014(jsonb,text) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION gm_s02.project_spell_saving_throw_receipt_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,gm_s02,gm_combat
AS $fn$
DECLARE v_state gm_combat.combatant_states%ROWTYPE;
BEGIN
  IF NEW.result->>'roll_kind' IS DISTINCT FROM 'spell_saving_throw' THEN RETURN NEW; END IF;
  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE room_id=NEW.room_id AND encounter_id=(NEW.result->>'encounter_id')::uuid
     AND actor_id=NEW.result->>'target_actor_id' FOR SHARE;
  IF NOT FOUND OR v_state.actor_type<>'player'
     OR v_state.state_revision IS DISTINCT FROM (NEW.result->>'target_state_revision')::bigint THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_TARGET_SNAPSHOT_CHANGED';
  END IF;
  INSERT INTO gm_s02.spell_roll_receipts(
    parent_receipt_id,room_id,member_id,encounter_id,encounter_revision,
    sheet_revision,turn_no,spell_id,effect_id,kind,scope,target_actor_id,
    target_state_revision,ability,save_dc,natural_roll,total,dice,success,
    caster_member_id,caster_sheet_revision,caster_state_revision
  ) VALUES (
    NEW.id,NEW.room_id,NEW.member_id,(NEW.result->>'encounter_id')::uuid,
    (NEW.result->>'encounter_revision')::bigint,(NEW.result->>'sheet_revision')::bigint,
    NEW.turn_no,NEW.result->>'spell_id',NEW.result->>'effect_id','saving_throw','target',
    NEW.result->>'target_actor_id',(NEW.result->>'target_state_revision')::bigint,
    NEW.result->>'ability',(NEW.result->>'save_dc')::integer,
    (NEW.result->>'natural')::integer,(NEW.result->>'total')::integer,
    coalesce(NEW.result->'dice','[]'::jsonb),(NEW.result->>'success')::boolean,
    (NEW.result->>'caster_member_id')::uuid,(NEW.result->>'caster_sheet_revision')::bigint,
    (NEW.result->>'caster_state_revision')::bigint
  );
  RETURN NEW;
END;
$fn$;
ALTER FUNCTION gm_s02.project_spell_saving_throw_receipt_v1() OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.project_spell_saving_throw_receipt_v1()
  FROM PUBLIC,anon,authenticated,service_role;
DROP TRIGGER IF EXISTS s02_spell_saving_throw_receipt_project_v1 ON gm_s02.receipts;
CREATE TRIGGER s02_spell_saving_throw_receipt_project_v1
AFTER INSERT ON gm_s02.receipts FOR EACH ROW
EXECUTE FUNCTION gm_s02.project_spell_saving_throw_receipt_v1();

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

  v_message:=format('Büyü kurtulma atışı · %s · %s kurtarması · DC %s · D20 [%s] · %s%s = %s · %s',
    v_spell.name_tr,
    CASE v_save_ability WHEN 'str' THEN 'Güç' WHEN 'dex' THEN 'Çeviklik'
      WHEN 'con' THEN 'Dayanıklılık' WHEN 'int' THEN 'Zekâ' WHEN 'wis' THEN 'Bilgelik' ELSE 'Karizma' END,
    v_save_dc,array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_dice)),', '),
    CASE WHEN v_total-v_natural>=0 THEN '+' ELSE '' END,v_total-v_natural,v_total,
    CASE WHEN v_auto_fail THEN 'DURUM NEDENİYLE BAŞARISIZ'
      WHEN v_success THEN 'BAŞARILI' ELSE 'BAŞARISIZ' END);
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_message,'party');

  v_output:=jsonb_build_object('status','resolved','request_kind','spell_saving_throw',
    'gm_message_id',v_gm_message.id,'marker_index',v_marker_index,
    'receipt_id',v_receipt_id,'permit_id',v_permit_id,'result',v_result,'roll_message',v_message);
  INSERT INTO gm_s02.roll_requests(room_id,member_id,gm_message_id,request_kind,marker_index,permit_id,rpc_result)
  VALUES(v_room.id,v_member,v_gm_message.id,'spell_saving_throw',v_marker_index,v_permit_id,v_output);
  RETURN v_output;
END;
$fn$;

ALTER FUNCTION public.s02_roll_gm_spell_save_v1(text,text,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_roll_gm_spell_save_v1(text,text,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_spell_save_v1(text,text,integer) TO authenticated;

CREATE OR REPLACE FUNCTION public.gm_v5_get_spell_save_receipt_context_v1(
  p_room_id uuid,p_encounter_id uuid,p_target_member_id uuid,p_s02_receipt_id uuid,
  p_expected_encounter_revision bigint,p_expected_target_state_revision bigint
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_parent gm_s02.receipts%ROWTYPE;
  v_child gm_s02.spell_roll_receipts%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_caster gm_combat.combatant_states%ROWTYPE;
  v_caster_binding gm_s02.bindings%ROWTYPE;
  v_spell gm_combat.spell_catalog_v1%ROWTYPE;
  v_effect jsonb;
  v_catalog_save_ability text;
BEGIN
  SELECT * INTO v_parent FROM gm_s02.receipts
   WHERE id=p_s02_receipt_id AND room_id=p_room_id AND member_id=p_target_member_id;
  IF NOT FOUND OR v_parent.consumed_at IS NULL OR v_parent.expires_at<=clock_timestamp()
     OR v_parent.result->>'roll_kind'<>'spell_saving_throw' THEN
    RETURN jsonb_build_object('status','rejected','error_code','SPELL_SAVE_RECEIPT_NOT_FOUND');
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND status='active';
  IF NOT FOUND OR v_encounter.revision IS DISTINCT FROM p_expected_encounter_revision
     OR v_parent.result->>'encounter_id' IS DISTINCT FROM p_encounter_id::text
     OR (v_parent.result->>'encounter_revision')::bigint IS DISTINCT FROM p_expected_encounter_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','SPELL_SAVE_ENCOUNTER_REVISION_CHANGED');
  END IF;
  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_target_member_id::text;
  SELECT * INTO v_caster FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=v_parent.result->>'caster_member_id';
  IF v_target.actor_id IS NULL OR v_caster.actor_id IS NULL
     OR v_target.state_revision IS DISTINCT FROM p_expected_target_state_revision
     OR v_target.state_revision IS DISTINCT FROM (v_parent.result->>'target_state_revision')::bigint
     OR v_caster.state_revision IS DISTINCT FROM (v_parent.result->>'caster_state_revision')::bigint THEN
    RETURN jsonb_build_object('status','conflict','error_code','SPELL_SAVE_TARGET_OR_CASTER_SNAPSHOT_CHANGED');
  END IF;
  SELECT * INTO v_spell FROM gm_combat.spell_catalog_v1
   WHERE spell_id=v_parent.result->>'spell_id' AND status='verified' AND ruleset='dnd5e-2014';
  IF NOT FOUND THEN RETURN jsonb_build_object('status','rejected','error_code','SPELL_SAVE_CATALOG_NOT_VERIFIED'); END IF;
  SELECT value INTO v_effect FROM jsonb_array_elements(v_spell.effect_recipes) AS recipe(value)
   WHERE value->>'effect_id'=v_parent.result->>'effect_id'
     AND value->'save' IS NOT NULL AND value->'save'<>'null' LIMIT 1;
  v_catalog_save_ability:=gm_combat.normalize_ability_2014(v_effect->'save'->>'ability');
  IF v_effect IS NULL OR v_catalog_save_ability IS DISTINCT FROM v_parent.result->>'ability' THEN
    RETURN jsonb_build_object('status','rejected','error_code','SPELL_SAVE_EFFECT_BINDING_INVALID');
  END IF;
  SELECT * INTO v_caster_binding FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=(v_parent.result->>'caster_member_id')::uuid;
  IF NOT FOUND OR v_caster_binding.revision IS DISTINCT FROM v_caster_binding.approved_revision
     OR v_caster_binding.revision IS DISTINCT FROM (v_parent.result->>'caster_sheet_revision')::bigint THEN
    RETURN jsonb_build_object('status','conflict','error_code','SPELL_SAVE_CASTER_SHEET_CHANGED');
  END IF;
  SELECT * INTO v_child FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_receipt_id AND room_id=p_room_id
     AND member_id=p_target_member_id AND kind='saving_throw' FOR SHARE;
  IF NOT FOUND OR v_child.effect_id IS DISTINCT FROM v_parent.result->>'effect_id'
     OR v_child.spell_id IS DISTINCT FROM v_parent.result->>'spell_id'
     OR v_child.target_actor_id IS DISTINCT FROM p_target_member_id::text
     OR v_child.target_state_revision IS DISTINCT FROM v_target.state_revision
     OR v_child.caster_member_id IS DISTINCT FROM (v_parent.result->>'caster_member_id')::uuid
     OR v_child.caster_sheet_revision IS DISTINCT FROM (v_parent.result->>'caster_sheet_revision')::bigint
     OR v_child.caster_state_revision IS DISTINCT FROM v_caster.state_revision
     OR v_child.ability IS DISTINCT FROM v_parent.result->>'ability'
     OR v_child.save_dc IS DISTINCT FROM (v_parent.result->>'save_dc')::integer
     OR v_child.total IS DISTINCT FROM (v_parent.result->>'total')::integer
     OR v_child.success IS DISTINCT FROM (v_parent.result->>'success')::boolean THEN
    RETURN jsonb_build_object('status','conflict','error_code','SPELL_SAVE_TYPED_RECEIPT_MISMATCH');
  END IF;
  RETURN jsonb_build_object(
    'status','ready','spell_id',v_parent.result->>'spell_id',
    'effect_id',v_parent.result->>'effect_id','caster_member_id',v_parent.result->>'caster_member_id',
    'caster_sheet_revision',v_parent.result->>'caster_sheet_revision',
    'target_id',v_target.actor_id,'target_state_revision',v_target.state_revision,
    'encounter_id',v_encounter.encounter_id,'encounter_revision',v_encounter.revision,
    'save_dc',v_child.save_dc,
    'roll_receipt',jsonb_build_object(
      'receipt_id',v_child.receipt_id,'parent_receipt_id',v_child.parent_receipt_id,
      'spell_id',v_child.spell_id,'effect_id',v_child.effect_id,'kind',v_child.kind,
      'scope',v_child.scope,'target_id',v_child.target_actor_id,
      'target_state_revision',v_child.target_state_revision,'ability',v_child.ability,
      'dc',v_child.save_dc,'natural',v_child.natural_roll,'total',v_child.total,
      'dice',v_child.dice,'success',v_child.success,'operation_id',v_child.operation_id,
      'request_digest',v_child.request_digest,'applied_at',v_child.applied_at
    )
  );
END;
$fn$;

ALTER FUNCTION public.gm_v5_get_spell_save_receipt_context_v1(uuid,uuid,uuid,uuid,bigint,bigint)
  OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_get_spell_save_receipt_context_v1(uuid,uuid,uuid,uuid,bigint,bigint)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.gm_v5_get_spell_save_receipt_context_v1(uuid,uuid,uuid,uuid,bigint,bigint)
  TO service_role;

COMMIT;
