-- D&D 5e 2014: authoritative Hit Dice spending / long-rest recovery.
-- The player chooses the number of dice; PostgreSQL rolls them and commits
-- HP + spent dice + class rest resources atomically and idempotently.
BEGIN;

CREATE TABLE IF NOT EXISTS gm_s02.character_rest_commits (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  rest_request_id text NOT NULL CHECK (length(rest_request_id) BETWEEN 1 AND 120),
  rest_kind text NOT NULL CHECK (rest_kind IN ('short','long')),
  result jsonb NOT NULL DEFAULT '{}'::jsonb,
  committed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (room_id, member_id, rest_request_id)
);

ALTER TABLE gm_s02.character_rest_commits ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.character_rest_commits FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE gm_s02.character_rest_commits FROM service_role;

-- Rest timestamps are live play state, not part of the character sheet approval.
-- Otherwise saving lastLongRestAt would invalidate the approval needed by the
-- next class-resource rest operation.
CREATE OR REPLACE FUNCTION gm_s02.character_approval_signature(p_character jsonb)
RETURNS jsonb
LANGUAGE sql
IMMUTABLE
SET search_path TO 'pg_catalog'
AS $signature$
  SELECT jsonb_build_object(
    'contract_version', 1,
    'sheet',
    CASE
      WHEN jsonb_typeof(p_character) IS DISTINCT FROM 'object' THEN p_character
      ELSE
        (
          p_character - ARRAY[
            'name','age','gender','avatarDataUrl','appearanceDescription',
            'backstory','motivation','personality','ideals','bonds','flaws',
            'hp','maxHp','tempHp','xp','conditions','inventory',
            'levelUpState','turnEconomy','classResources','restLog'
          ]::text[]
        )
        || jsonb_build_object(
          'inventoryState',
          CASE
            WHEN NOT (p_character ? 'inventoryState') THEN '{}'::jsonb
            WHEN jsonb_typeof(p_character->'inventoryState')='object' THEN
              (p_character->'inventoryState') - ARRAY[
                'currency','appliedOps','eventLog','eventSequence',
                'processedEvents','lastExecutionPlan','updatedAt',
                'hitDiceSpent','longevityPotionUses'
              ]::text[]
            ELSE jsonb_build_object('_s02_invalid_value',p_character->'inventoryState')
          END,
          'spellcasting',
          CASE
            WHEN NOT (p_character ? 'spellcasting') THEN '{}'::jsonb
            WHEN jsonb_typeof(p_character->'spellcasting')='object' THEN
              (p_character->'spellcasting') - ARRAY[
                'usedSlots','arcaneRecoveryUsed','usedArcanum',
                'sorceryPoints','concentration','concentrationDurationMultiplier',
                'concentrationStartedAt','updatedAt'
              ]::text[]
            ELSE jsonb_build_object('_s02_invalid_value',p_character->'spellcasting')
          END
        )
    END
  );
$signature$;

-- Character rest timestamps are server-owned; ordinary sheet saves cannot
-- backdate or advance the 24-hour long-rest cooldown.
CREATE OR REPLACE FUNCTION gm_s02.guard_character_rest_log_v1()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog'
AS $guard$
BEGIN
  IF current_setting('gm_s02.rest_log_authorized',true) IS DISTINCT FROM 'on'
     AND OLD.character->'restLog' IS DISTINCT FROM NEW.character->'restLog' THEN
    NEW.character := jsonb_set(
      coalesce(NEW.character,'{}'::jsonb),
      '{restLog}',
      coalesce(OLD.character->'restLog','{}'::jsonb),
      true
    );
  END IF;
  RETURN NEW;
END;
$guard$;

ALTER FUNCTION gm_s02.guard_character_rest_log_v1() OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.guard_character_rest_log_v1() FROM PUBLIC,anon,authenticated;

DROP TRIGGER IF EXISTS gm_s02_guard_character_rest_log_v1 ON public.dnd_players;
CREATE TRIGGER gm_s02_guard_character_rest_log_v1
BEFORE UPDATE OF character ON public.dnd_players
FOR EACH ROW EXECUTE FUNCTION gm_s02.guard_character_rest_log_v1();

DO $patch$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition := pg_get_functiondef(
    'public.s02_apply_class_feature_rest_v1(text,text,text)'::regprocedure
  );

  -- The standalone UI sends these protocol records through dnd_submit_chat,
  -- which stores them as kind='chat'. Keep this function on the same contract.
  v_definition := replace(v_definition, 'm.kind=''action''', 'm.kind IN (''action'',''chat'')');

  -- Extend the class allow-list using a short literal that is stable
  -- across PostgreSQL's pg_get_functiondef formatting.
  v_old := $old$'fighter','savasci','paladin','barbarian','barbar'$old$;
  v_new := $new$'barbarian','barbar','bard','cleric','druid','fighter','savasci',
    'monk','paladin','ranger','rogue','sorcerer','warlock','wizard'$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_CLASS_GUARD_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition,v_old,v_new);

  -- Add state required for one atomic, auditable Hit Die rest commit.
  v_old := '  v_player public.dnd_players%ROWTYPE;';
  v_new := v_old || E'
  v_applied_data jsonb;
  v_rest_result jsonb;
  v_character jsonb;
  v_inventory jsonb;
  v_hit_die integer;
  v_hit_dice jsonb;
  v_total_hit_dice integer := 0;
  v_spent_hit_dice jsonb;
  v_spent_raw jsonb;
  v_spent_storage jsonb;
  v_selection jsonb;
  v_rest_count integer := 0;
  v_spent_total integer := 0;
  v_spent_total_before integer := 0;
  v_selected_count integer;
  v_spent_count integer;
  v_die_count integer;
  v_die_key text;
  v_die_item jsonb;
  v_die_faces integer;
  v_die_spent integer;
  v_hp_before integer;
  v_hp_after integer;
  v_max_hp integer;
  v_con_score integer;
  v_con_modifier integer;
  v_roll integer;
  v_heal integer;
  v_healed integer := 0;
  v_rolls jsonb := ''[]''::jsonb;
  v_i integer;
  v_rest_at timestamptz;
  v_last_long_rest_at timestamptz;
  v_last_long_rest_text text;
  v_rest_log jsonb;
  v_durable boolean := false;
  v_class_resources jsonb;
  v_resource_key text;
  v_resource jsonb;';
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_DECLARATION_ANCHOR_MISSING';
  END IF;
  IF position('v_applied_data jsonb;' IN v_definition) = 0 THEN
    v_definition := replace(v_definition, v_old, v_new);
  END IF;

  -- Capture the authenticated player's applied event, including their chosen
  -- number of Hit Dice. The roll itself is never accepted from the client.
  v_old := $old$
  IF NOT v_applied THEN RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_PLAYER_NOT_APPLIED'; END IF;
$old$;
  v_new := $new$
  IF NOT v_applied THEN
    RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_PLAYER_NOT_APPLIED';
  END IF;

  SELECT substring(m.content FROM char_length('[[GM_REST_V1:')+1
           FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb
    INTO v_applied_data
    FROM public.dnd_messages m
   WHERE m.room_id=v_room.id AND m.kind IN ('action','chat') AND m.player_id=v_member
     AND right(m.content,2)=']]'
     AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
     AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
          FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'action'='applied'
     AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
          FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'requestId'=p_request_id
     AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
          FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'playerId'=v_member::text
   ORDER BY m.id DESC LIMIT 1;
  IF v_applied_data IS NULL THEN
    RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_APPLIED_EVENT_NOT_FOUND';
  END IF;
$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_APPLIED_EVENT_ANCHOR_MISSING';
  END IF;
  IF position('S02_CLASS_FEATURE_REST_APPLIED_EVENT_NOT_FOUND' IN v_definition) = 0 THEN
    v_definition := replace(v_definition, v_old, v_new);
  END IF;

  -- Perform the mechanical part only after party approval, this player's
  -- applied event, and the no-active-combat gate have all passed.
  v_old := $old$
  IF EXISTS (
    SELECT 1 FROM gm_combat.encounters
     WHERE room_id=v_room.id AND status IN ('collecting_initiative','active','paused')
  ) THEN RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_COMBAT_ACTIVE'; END IF;
$old$;
  v_new := $new$
  IF EXISTS (
    SELECT 1 FROM gm_combat.encounters
     WHERE room_id=v_room.id AND status IN ('collecting_initiative','active','paused')
  ) THEN RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_COMBAT_ACTIVE'; END IF;

  -- Serialise repeat requests on the already-locked S-02 binding. A duplicate
  -- returns its original result and cannot heal or recover another Hit Die.
  SELECT result INTO v_rest_result
    FROM gm_s02.character_rest_commits
   WHERE room_id=v_room.id AND member_id=v_member
     AND rest_request_id=p_request_id
   FOR UPDATE;
  IF FOUND THEN
    RETURN v_rest_result || jsonb_build_object('status','duplicate');
  END IF;

  SELECT * INTO v_player
    FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player'
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_HIT_DICE_REST_PLAYER_NOT_FOUND'; END IF;
  v_character := coalesce(v_player.character,'{}'::jsonb);
  v_inventory := CASE WHEN jsonb_typeof(v_character->'inventoryState')='object'
                      THEN v_character->'inventoryState' ELSE '{}'::jsonb END;

  v_hit_die := CASE
    WHEN coalesce(v_character->>'hitDie','') ~ '^(6|8|10|12)

  v_con_score := CASE
    WHEN coalesce(v_character->'abilityScores'->>'con','') ~ '^[0-9]{1,2}$'
      THEN (v_character->'abilityScores'->>'con')::integer
    WHEN coalesce(v_binding.approved_sheet->'abilityScores'->>'constitution','') ~ '^[0-9]{1,2}$'
      THEN (v_binding.approved_sheet->'abilityScores'->>'constitution')::integer
    WHEN coalesce(v_binding.approved_sheet->'abilityScores'->>'con','') ~ '^[0-9]{1,2}$'
      THEN (v_binding.approved_sheet->'abilityScores'->>'con')::integer
    ELSE 10
  END;
  IF v_con_score NOT BETWEEN 3 AND 24 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_CONSTITUTION_INVALID';
  END IF;
  v_con_modifier := floor((v_con_score-10)::numeric/2)::integer;

  -- Durable (Sağlam) sets the minimum Hit Die recovery to max(2, 2 × CON mod).
  SELECT EXISTS (
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_character->'featChoices')='array'
             THEN v_character->'featChoices' ELSE '[]'::jsonb END
      ) AS feat(value)
     WHERE lower(translate(coalesce(
       feat.value->>'featId',feat.value->>'id',feat.value->>'legacyId',
       feat.value->>'featName',feat.value->>'name',''
     ),'çğıöşü','cgiosu')) IN
       ('durable','saglam','feat phb 2014 durable','feat_phb_2014_durable')
    UNION ALL
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_character->'asiChoices')='array'
             THEN v_character->'asiChoices' ELSE '[]'::jsonb END
      ) AS feat(value)
     WHERE feat.value->>'type'='feat'
       AND lower(translate(coalesce(
         feat.value->>'featId',feat.value->>'id',feat.value->>'legacyId',
         feat.value->>'featName',feat.value->>'name',''
       ),'çğıöşü','cgiosu')) IN
         ('durable','saglam','feat phb 2014 durable','feat_phb_2014_durable')
    UNION ALL
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_binding.approved_sheet->'featChoices')='array'
             THEN v_binding.approved_sheet->'featChoices' ELSE '[]'::jsonb END
      ) AS feat(value)
     WHERE lower(translate(coalesce(
       feat.value->>'featId',feat.value->>'id',feat.value->>'legacyId',
       feat.value->>'featName',feat.value->>'name',''
     ),'çğıöşü','cgiosu')) IN
       ('durable','saglam','feat phb 2014 durable','feat_phb_2014_durable')
    UNION ALL
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_binding.approved_sheet->'asiChoices')='array'
             THEN v_binding.approved_sheet->'asiChoices' ELSE '[]'::jsonb END
      ) AS feat(value)
     WHERE feat.value->>'type'='feat'
       AND lower(translate(coalesce(
         feat.value->>'featId',feat.value->>'id',feat.value->>'legacyId',
         feat.value->>'featName',feat.value->>'name',''
       ),'çğıöşü','cgiosu')) IN
         ('durable','saglam','feat phb 2014 durable','feat_phb_2014_durable')
  ) INTO v_durable;

  v_selection := '{}'::jsonb;
  IF v_request_data->>'kind'='short' AND v_applied_data ? 'hitDiceToSpend' THEN
    IF jsonb_typeof(v_applied_data->'hitDiceToSpend') IS DISTINCT FROM 'object' THEN
      RAISE EXCEPTION 'S02_HIT_DICE_REST_SELECTION_INVALID';
    END IF;
    v_selection := v_applied_data->'hitDiceToSpend';
  ELSIF v_request_data->>'kind'='long' AND v_applied_data ? 'hitDiceToRecover' THEN
    IF jsonb_typeof(v_applied_data->'hitDiceToRecover') IS DISTINCT FROM 'object' THEN
      RAISE EXCEPTION 'S02_HIT_DICE_REST_SELECTION_INVALID';
    END IF;
    v_selection := v_applied_data->'hitDiceToRecover';
  ELSIF v_applied_data ? 'hitDiceCount' THEN
    IF jsonb_typeof(v_applied_data->'hitDiceCount') IS DISTINCT FROM 'number'
       OR (v_applied_data->>'hitDiceCount')::numeric
          <> trunc((v_applied_data->>'hitDiceCount')::numeric) THEN
      RAISE EXCEPTION 'S02_HIT_DICE_REST_COUNT_INVALID';
    END IF;
    v_selection := jsonb_build_object(
      'd'||v_hit_die::text,
      greatest(0,(v_applied_data->>'hitDiceCount')::integer)
    );
  END IF;
  FOR v_die_key,v_die_item IN SELECT key,value FROM jsonb_each(v_selection)
  LOOP
    IF NOT (v_hit_dice ? v_die_key)
       OR jsonb_typeof(v_die_item) IS DISTINCT FROM 'number'
       OR (v_die_item::text)::numeric <> trunc((v_die_item::text)::numeric)
       OR (v_die_item::text)::integer < 0 THEN
      RAISE EXCEPTION 'S02_HIT_DICE_REST_SELECTION_INVALID';
    END IF;
    v_selected_count := (v_die_item::text)::integer;
    v_rest_count := v_rest_count + v_selected_count;
    IF v_request_data->>'kind'='short'
       AND v_selected_count > (v_hit_dice->>v_die_key)::integer
                            - coalesce((v_spent_hit_dice->>v_die_key)::integer,0) THEN
      RAISE EXCEPTION 'S02_HIT_DICE_REST_NOT_ENOUGH_UNSPENT_DICE: %',v_die_key;
    END IF;
    IF v_request_data->>'kind'='long'
       AND v_selected_count > coalesce((v_spent_hit_dice->>v_die_key)::integer,0) THEN
      RAISE EXCEPTION 'S02_LONG_REST_HIT_DICE_RECOVERY_INVALID: %',v_die_key;
    END IF;
  END LOOP;
  IF v_rest_count > v_total_hit_dice THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_COUNT_INVALID';
  END IF;

  v_rest_at := clock_timestamp();
  IF v_request_data->>'kind'='long' THEN
    v_last_long_rest_text := coalesce(
      nullif(v_character->'restLog'->>'lastLongRestAt',''),
      CASE WHEN v_character->'restLog'->>'lastRest'='long'
           THEN nullif(v_character->'restLog'->>'lastRestAt','') END
    );
    IF v_last_long_rest_text IS NOT NULL THEN
      BEGIN
        v_last_long_rest_at := v_last_long_rest_text::timestamptz;
      EXCEPTION WHEN OTHERS THEN
        v_last_long_rest_at := NULL;
      END;
      IF v_last_long_rest_at IS NOT NULL
         AND v_last_long_rest_at > v_rest_at - interval '24 hours' THEN
        RAISE EXCEPTION 'S02_LONG_REST_24_HOUR_LIMIT';
      END IF;
    END IF;
  END IF;

  IF v_request_data->>'kind'='short' THEN
    FOR v_die_key,v_die_item IN SELECT key,value FROM jsonb_each(v_selection)
    LOOP
      v_die_faces := substring(v_die_key FROM 2)::integer;
      v_die_count := (v_die_item::text)::integer;
      FOR v_i IN 1..v_die_count LOOP
        v_roll := floor(random()*v_die_faces)::integer+1;
        v_heal := CASE WHEN v_durable
                       THEN greatest(2,2*v_con_modifier,v_roll+v_con_modifier)
                       ELSE greatest(0,v_roll+v_con_modifier) END;
        v_healed := v_healed+v_heal;
        v_rolls := v_rolls || jsonb_build_array(jsonb_build_object(
          'die',v_die_key,'roll',v_roll,
          'constitution_modifier',v_con_modifier,'durable',v_durable,'healing',v_heal
        ));
      END LOOP;
      v_die_spent := coalesce((v_spent_hit_dice->>v_die_key)::integer,0)+v_die_count;
      v_spent_hit_dice := jsonb_set(v_spent_hit_dice,ARRAY[v_die_key],to_jsonb(v_die_spent),true);
    END LOOP;
    v_hp_after := least(v_max_hp,v_hp_before+v_healed);
  ELSE
    IF v_hp_before<1 THEN
      RAISE EXCEPTION 'S02_LONG_REST_REQUIRES_ONE_HIT_POINT';
    END IF;
    IF v_rest_count>greatest(1,floor(v_total_hit_dice::numeric/2)::integer) THEN
      RAISE EXCEPTION 'S02_LONG_REST_HIT_DICE_RECOVERY_INVALID';
    END IF;
    FOR v_die_key,v_die_item IN SELECT key,value FROM jsonb_each(v_selection)
    LOOP
      v_die_count := (v_die_item::text)::integer;
      v_die_spent := coalesce((v_spent_hit_dice->>v_die_key)::integer,0)-v_die_count;
      v_spent_hit_dice := jsonb_set(v_spent_hit_dice,ARRAY[v_die_key],to_jsonb(v_die_spent),true);
    END LOOP;
    v_hp_after := v_max_hp;
  END IF;

  -- Keep scalar storage for legacy one-die characters. Multiclass characters
  -- persist an independent spent balance for each die type.
  IF jsonb_object_length(v_hit_dice)=1 THEN
    SELECT to_jsonb(coalesce((v_spent_hit_dice->>keys.die_key)::integer,0))
      INTO v_spent_storage
      FROM jsonb_object_keys(v_hit_dice) AS keys(die_key);
  ELSE
    v_spent_storage := v_spent_hit_dice;
  END IF;
  v_inventory := jsonb_set(v_inventory,'{hitDiceSpent}',v_spent_storage,true);
  v_character := jsonb_set(v_character,'{hitDiceSpent}',v_spent_storage,true);
  v_character := jsonb_set(v_character,'{hp}',to_jsonb(v_hp_after),true);
  v_character := jsonb_set(v_character,'{inventoryState}',v_inventory,true);
  v_rest_log := CASE WHEN jsonb_typeof(v_character->'restLog')='object'
                     THEN v_character->'restLog' ELSE '{}'::jsonb END;
  v_rest_log := v_rest_log || jsonb_build_object(
    'lastRest',v_request_data->>'kind',
    'lastRestAt',v_rest_at::text,
    'partyRestRequestId',p_request_id
  );
  IF v_request_data->>'kind'='long' THEN
    v_rest_log := v_rest_log || jsonb_build_object('lastLongRestAt',v_rest_at::text);
  END IF;
  v_character := jsonb_set(v_character,'{restLog}',v_rest_log,true);

  -- Reset every projected class resource from its 2014 recharge cadence.
  -- Class-specific branches below still update their dedicated receipt/state tables.
  v_class_resources := CASE
    WHEN jsonb_typeof(v_character->'classResources')='object'
      THEN v_character->'classResources'
    ELSE '{}'::jsonb
  END;
  FOR v_resource_key, v_resource IN
    SELECT key, value FROM jsonb_each(v_class_resources)
  LOOP
    IF v_request_data->>'kind'='long'
       OR v_resource->>'recharge' IN ('short_rest','short_or_long_rest') THEN
      IF jsonb_typeof(v_resource->'max')='number' THEN
        v_resource := jsonb_set(v_resource,'{current}',v_resource->'max',true);
      ELSIF jsonb_typeof(v_resource->'max')='null' THEN
        v_resource := jsonb_set(v_resource,'{current}','null'::jsonb,true);
      END IF;
      v_class_resources := jsonb_set(v_class_resources,ARRAY[v_resource_key],v_resource,true);
    END IF;
  END LOOP;
  v_character := jsonb_set(v_character,'{classResources}',v_class_resources,true);

  -- The two HP guards only allow this validated, server-owned rest result.
  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  PERFORM set_config('gm_death2014.applying','on',true);
  PERFORM set_config('gm_s02.rest_log_authorized','on',true);
  UPDATE public.dnd_players
     SET character=v_character
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  PERFORM set_config('gm_combat.hp_write_authorized','off',true);
  PERFORM set_config('gm_death2014.applying','off',true);
  PERFORM set_config('gm_s02.rest_log_authorized','off',true);

  IF v_request_data->>'kind'='short' AND v_rest_count>0 THEN
    INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content)
    VALUES (v_room.id,v_room.turn_no,v_member,'roll',
      format('Can Zarları · %s zar · Dayanıklılık %s · %s',
        v_rest_count,v_con_modifier,v_rolls::text));
  END IF;

  v_rest_result := jsonb_build_object(
    'status','committed','rest_request_id',p_request_id,
    'rest_kind',v_request_data->>'kind',
    'hp_before',v_hp_before,'hp_after',v_hp_after,
    'max_hp',v_max_hp,'hit_die',v_hit_die,
    'hit_dice_count',v_rest_count,
    'hit_dice_spent_before',v_spent_total_before,
    'hit_dice_spent_after',(SELECT coalesce(sum((value::text)::integer),0) FROM jsonb_each(v_spent_hit_dice)),
    'hit_dice_spent_by_die_after',v_spent_hit_dice,
    'hit_dice_rolls',v_rolls,'hit_points_restored',v_healed
  );
  INSERT INTO gm_s02.character_rest_commits(
    room_id,member_id,rest_request_id,rest_kind,result
  ) VALUES (v_room.id,v_member,p_request_id,v_request_data->>'kind',v_rest_result);

$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_COMBAT_GATE_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  -- Barbarian short rest / Paladin short rest are valid HP+HD rest commits even
  -- though those classes do not recharge Rage / Lay on Hands on a short rest.
  v_old := $old$
      RETURN jsonb_build_object('status','ignored','feature_key','barbarian_rage','reset_kind','long_rest','rest_request_id',p_request_id);
$old$;
  v_new := $new$
      RETURN v_rest_result || jsonb_build_object('feature_key','hit_dice','resource_status','ignored','reset_kind','long_rest');
$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_BARBARIAN_SHORT_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  v_old := $old$
      RETURN jsonb_build_object(
        'status','ignored','feature_key','lay_on_hands',
        'reset_kind','long_rest','rest_request_id',p_request_id
      );
$old$;
  v_new := $new$
      RETURN v_rest_result || jsonb_build_object('feature_key','hit_dice','resource_status','ignored','reset_kind','long_rest');
$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_PALADIN_SHORT_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  -- Only Fighters receive Second Wind from this common rest writer. Other
  -- classes still commit HP / Hit Dice above, then return without Fighter data.
  v_old := $old$
  INSERT INTO gm_s02.class_feature_resources(
$old$;
  v_new := $new$
  IF v_class NOT IN ('fighter','savasci') THEN
    RETURN v_rest_result;
  END IF;

  INSERT INTO gm_s02.class_feature_resources(
$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_FIGHTER_BRANCH_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  v_old := $old$
  RETURN jsonb_build_object('status','committed','feature_key','second_wind',
    'uses_remaining',1,'reset_kind','short_or_long_rest','rest_request_id',p_request_id);
$old$;
  v_new := $new$
  RETURN v_rest_result || jsonb_build_object('feature_key','second_wind',
    'uses_remaining',1,'reset_kind','short_or_long_rest');
$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_SECOND_WIND_RETURN_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  -- Complete the base result for all class-specific branches (Rage and Lay on
  -- Hands) with the same rest proof, without changing their resource rules.
  v_old := $old$
    RETURN jsonb_build_object('status','committed','feature_key','barbarian_rage','maximum_uses',v_rage_uses,
      'uses_remaining',v_rage_uses,'reset_kind','long_rest','rest_request_id',p_request_id);
$old$;
  v_new := $new$
    RETURN v_rest_result || jsonb_build_object('feature_key','barbarian_rage','maximum_uses',v_rage_uses,
      'uses_remaining',v_rage_uses,'reset_kind','long_rest');
$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_BARBARIAN_LONG_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  v_old := $old$
    RETURN jsonb_build_object(
      'status','committed','feature_key','lay_on_hands',
      'points_max',v_level*5,'points_remaining',v_level*5,
      'reset_kind','long_rest','rest_request_id',p_request_id
    );
$old$;
  v_new := $new$
    RETURN v_rest_result || jsonb_build_object(
      'feature_key','lay_on_hands',
      'points_max',v_level*5,'points_remaining',v_level*5,
      'reset_kind','long_rest'
    );
$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_PALADIN_LONG_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  EXECUTE v_definition;
END
$patch$;

ALTER FUNCTION public.s02_apply_class_feature_rest_v1(text,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_apply_class_feature_rest_v1(text,text,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.s02_apply_class_feature_rest_v1(text,text,text) TO authenticated;

-- Legacy S-02 save remains available for cached authenticated clients, but
-- it cannot write live HP, Hit Die balances or progression metadata. The
-- new JWT-verified gm-character-save Edge Function owns those projections.
CREATE OR REPLACE FUNCTION public.s02_save(
  p_code text,
  p_invite text,
  p_character jsonb
) RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog'
AS $legacy_save$
DECLARE
  v_room public.dnd_rooms;
  v_member uuid;
  v_existing jsonb;
  v_after jsonb;
  v_old_inventory jsonb;
  v_new_inventory jsonb;
  v_saved boolean;
  v_preserve_runtime boolean := false;
  v_old_hp integer;
  v_new_max_hp integer;
  v_field text;
  v_server_fields text[] := ARRAY[
    'hitDie','hitDice','hitDiceSpent','hpGains',
    'classProgressionV1','classLevels','classOrder',
    'classResources','resources','proficiencyBonus',
    'savingThrowProficiencies','restLog','tempHp','conditions'
  ];
BEGIN
  IF p_character IS NULL OR jsonb_typeof(p_character) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'Karakter verisi JSON nesnesi olmalı.';
  END IF;

  v_room := gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM trim(p_invite) THEN
    RAISE EXCEPTION 'Oda doğrulanamadı';
  END IF;
  v_member := gm_s02.member(v_room.id);

  SELECT coalesce(character,'{}'::jsonb)
    INTO v_existing
    FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player'
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Karakter kaydı bulunamadı'; END IF;

  v_preserve_runtime :=
    jsonb_typeof(v_existing->'hp')='number'
    AND jsonb_typeof(v_existing->'maxHp')='number';
  IF v_preserve_runtime THEN
    v_old_hp := (v_existing->>'hp')::integer;
    FOREACH v_field IN ARRAY v_server_fields LOOP
      IF v_existing ? v_field THEN
        p_character := jsonb_set(p_character,ARRAY[v_field],v_existing->v_field,true);
      ELSE
        p_character := p_character - v_field;
      END IF;
    END LOOP;

    -- Hit Dice spent lives in inventoryState on older character records.
    v_old_inventory := CASE WHEN jsonb_typeof(v_existing->'inventoryState')='object'
                            THEN v_existing->'inventoryState' ELSE '{}'::jsonb END;
    v_new_inventory := CASE WHEN jsonb_typeof(p_character->'inventoryState')='object'
                            THEN p_character->'inventoryState' ELSE '{}'::jsonb END;
    IF v_old_inventory ? 'hitDiceSpent' THEN
      v_new_inventory := jsonb_set(
        v_new_inventory,'{hitDiceSpent}',v_old_inventory->'hitDiceSpent',true
      );
    ELSE
      v_new_inventory := v_new_inventory - 'hitDiceSpent';
    END IF;
    p_character := jsonb_set(p_character,'{inventoryState}',v_new_inventory,true);

    -- Prevent the legacy V4 validator's historical max-HP delta from
    -- restoring current HP. It may still derive the new maximum from CON.
    PERFORM set_config('gm_combat.hp_write_authorized','on',true);
    PERFORM set_config('gm_death2014.applying','on',true);
  END IF;

  v_saved := public.dnd_save_character_v4(
    p_code,p_invite,v_member,p_character
  );
  IF NOT coalesce(v_saved,false) THEN
    PERFORM set_config('gm_combat.hp_write_authorized','off',true);
    PERFORM set_config('gm_death2014.applying','off',true);
    RETURN false;
  END IF;

  IF v_preserve_runtime THEN
    SELECT coalesce(character,'{}'::jsonb)
      INTO v_after
      FROM public.dnd_players
     WHERE id=v_member AND room_id=v_room.id AND role='player'
     FOR UPDATE;

    v_new_max_hp := CASE
      WHEN coalesce(v_after->>'maxHp','') ~ '^[0-9]+$'
        THEN greatest(1,(v_after->>'maxHp')::integer)
      ELSE greatest(1,(v_existing->>'maxHp')::integer)
    END;
    v_after := jsonb_set(
      v_after,'{hp}',to_jsonb(least(greatest(0,v_old_hp),v_new_max_hp)),true
    );
    UPDATE public.dnd_players
       SET character=v_after
     WHERE id=v_member AND room_id=v_room.id AND role='player';

    PERFORM set_config('gm_combat.hp_write_authorized','off',true);
    PERFORM set_config('gm_death2014.applying','off',true);
  END IF;

  RETURN true;
END;
$legacy_save$;

ALTER FUNCTION public.s02_save(text,text,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_save(text,text,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.s02_save(text,text,jsonb) TO authenticated;

NOTIFY pgrst, 'reload schema';
COMMIT;

      THEN (v_character->>'hitDie')::integer
    WHEN v_class='barbarian' OR v_class='barbar' THEN 12
    WHEN v_class IN ('fighter','savasci','paladin','ranger') THEN 10
    WHEN v_class IN ('sorcerer','wizard') THEN 6
    ELSE 8
  END;
  v_hit_dice := CASE
    WHEN jsonb_typeof(v_character->'hitDice')='object' THEN v_character->'hitDice'
    WHEN jsonb_typeof(v_character->'classProgressionV1'->'hitDice')='object'
      THEN v_character->'classProgressionV1'->'hitDice'
    ELSE jsonb_build_object('d'||v_hit_die::text,v_level)
  END;
  FOR v_die_key,v_die_item IN SELECT key,value FROM jsonb_each(v_hit_dice)
  LOOP
    IF v_die_key !~ '^d(6|8|10|12)

  v_con_score := CASE
    WHEN coalesce(v_character->'abilityScores'->>'con','') ~ '^[0-9]{1,2}$'
      THEN (v_character->'abilityScores'->>'con')::integer
    WHEN coalesce(v_binding.approved_sheet->'abilityScores'->>'constitution','') ~ '^[0-9]{1,2}$'
      THEN (v_binding.approved_sheet->'abilityScores'->>'constitution')::integer
    WHEN coalesce(v_binding.approved_sheet->'abilityScores'->>'con','') ~ '^[0-9]{1,2}$'
      THEN (v_binding.approved_sheet->'abilityScores'->>'con')::integer
    ELSE 10
  END;
  IF v_con_score NOT BETWEEN 3 AND 24 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_CONSTITUTION_INVALID';
  END IF;
  v_con_modifier := floor((v_con_score-10)::numeric/2)::integer;

  -- Durable (Sağlam) sets the minimum Hit Die recovery to max(2, 2 × CON mod).
  SELECT EXISTS (
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_character->'featChoices')='array'
             THEN v_character->'featChoices' ELSE '[]'::jsonb END
      ) AS feat(value)
     WHERE lower(translate(coalesce(
       feat.value->>'featId',feat.value->>'id',feat.value->>'legacyId',
       feat.value->>'featName',feat.value->>'name',''
     ),'çğıöşü','cgiosu')) IN
       ('durable','saglam','feat phb 2014 durable','feat_phb_2014_durable')
    UNION ALL
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_character->'asiChoices')='array'
             THEN v_character->'asiChoices' ELSE '[]'::jsonb END
      ) AS feat(value)
     WHERE feat.value->>'type'='feat'
       AND lower(translate(coalesce(
         feat.value->>'featId',feat.value->>'id',feat.value->>'legacyId',
         feat.value->>'featName',feat.value->>'name',''
       ),'çğıöşü','cgiosu')) IN
         ('durable','saglam','feat phb 2014 durable','feat_phb_2014_durable')
    UNION ALL
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_binding.approved_sheet->'featChoices')='array'
             THEN v_binding.approved_sheet->'featChoices' ELSE '[]'::jsonb END
      ) AS feat(value)
     WHERE lower(translate(coalesce(
       feat.value->>'featId',feat.value->>'id',feat.value->>'legacyId',
       feat.value->>'featName',feat.value->>'name',''
     ),'çğıöşü','cgiosu')) IN
       ('durable','saglam','feat phb 2014 durable','feat_phb_2014_durable')
    UNION ALL
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_binding.approved_sheet->'asiChoices')='array'
             THEN v_binding.approved_sheet->'asiChoices' ELSE '[]'::jsonb END
      ) AS feat(value)
     WHERE feat.value->>'type'='feat'
       AND lower(translate(coalesce(
         feat.value->>'featId',feat.value->>'id',feat.value->>'legacyId',
         feat.value->>'featName',feat.value->>'name',''
       ),'çğıöşü','cgiosu')) IN
         ('durable','saglam','feat phb 2014 durable','feat_phb_2014_durable')
  ) INTO v_durable;

  IF v_applied_data ? 'hitDiceCount'
     AND jsonb_typeof(v_applied_data->'hitDiceCount') IS DISTINCT FROM 'number' THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_COUNT_INVALID';
  END IF;
  IF coalesce(nullif(v_applied_data->>'hitDiceCount','')::numeric,0)
       <> trunc(coalesce(nullif(v_applied_data->>'hitDiceCount','')::numeric,0))
     OR coalesce(nullif(v_applied_data->>'hitDiceCount','')::numeric,0) < 0
     OR coalesce(nullif(v_applied_data->>'hitDiceCount','')::numeric,0) > v_total_hit_dice THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_COUNT_INVALID';
  END IF;
  v_rest_count := coalesce(nullif(v_applied_data->>'hitDiceCount','')::numeric,0)::integer;
  IF v_rest_count NOT BETWEEN 0 AND v_total_hit_dice THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_COUNT_INVALID';
  END IF;

  v_rest_at := clock_timestamp();
  IF v_request_data->>'kind'='long' THEN
    v_last_long_rest_text := coalesce(
      nullif(v_character->'restLog'->>'lastLongRestAt',''),
      CASE WHEN v_character->'restLog'->>'lastRest'='long'
           THEN nullif(v_character->'restLog'->>'lastRestAt','') END
    );
    IF v_last_long_rest_text IS NOT NULL THEN
      BEGIN
        v_last_long_rest_at := v_last_long_rest_text::timestamptz;
      EXCEPTION WHEN OTHERS THEN
        v_last_long_rest_at := NULL;
      END;
      IF v_last_long_rest_at IS NOT NULL
         AND v_last_long_rest_at > v_rest_at - interval '24 hours' THEN
        RAISE EXCEPTION 'S02_LONG_REST_24_HOUR_LIMIT';
      END IF;
    END IF;
  END IF;

  IF v_request_data->>'kind'='short' THEN
    IF v_rest_count > v_total_hit_dice-v_spent_hit_dice THEN
      RAISE EXCEPTION 'S02_HIT_DICE_REST_NOT_ENOUGH_UNSPENT_DICE';
    END IF;
    FOR v_i IN 1..v_rest_count LOOP
      v_roll := floor(random()*v_hit_die)::integer+1;
      v_heal := CASE WHEN v_durable
                     THEN greatest(2,2*v_con_modifier,v_roll+v_con_modifier)
                     ELSE greatest(0,v_roll+v_con_modifier) END;
      v_healed := v_healed+v_heal;
      v_rolls := v_rolls || jsonb_build_array(jsonb_build_object(
        'die','d'||v_hit_die::text,'roll',v_roll,
        'constitution_modifier',v_con_modifier,'durable',v_durable,'healing',v_heal
      ));
    END LOOP;
    v_hp_after := least(v_max_hp,v_hp_before+v_healed);
    v_spent_hit_dice := v_spent_hit_dice+v_rest_count;
  ELSE
    IF v_hp_before<1 THEN
      RAISE EXCEPTION 'S02_LONG_REST_REQUIRES_ONE_HIT_POINT';
    END IF;
    IF v_rest_count>greatest(1,floor(v_total_hit_dice::numeric/2)::integer)
       OR v_rest_count>v_spent_hit_dice THEN
      RAISE EXCEPTION 'S02_LONG_REST_HIT_DICE_RECOVERY_INVALID';
    END IF;
    v_hp_after := v_max_hp;
    v_spent_hit_dice := v_spent_hit_dice-v_rest_count;
  END IF;

  -- Preserve all other inventory/runtime data; only the server-owned Hit Die
  -- count and HP are committed here.
  v_inventory := jsonb_set(v_inventory,'{hitDiceSpent}',to_jsonb(v_spent_hit_dice),true);
  v_character := jsonb_set(v_character,'{hp}',to_jsonb(v_hp_after),true);
  v_character := jsonb_set(v_character,'{inventoryState}',v_inventory,true);
  v_rest_log := CASE WHEN jsonb_typeof(v_character->'restLog')='object'
                     THEN v_character->'restLog' ELSE '{}'::jsonb END;
  v_rest_log := v_rest_log || jsonb_build_object(
    'lastRest',v_request_data->>'kind',
    'lastRestAt',v_rest_at::text,
    'partyRestRequestId',p_request_id
  );
  IF v_request_data->>'kind'='long' THEN
    v_rest_log := v_rest_log || jsonb_build_object('lastLongRestAt',v_rest_at::text);
  END IF;
  v_character := jsonb_set(v_character,'{restLog}',v_rest_log,true);

  -- Reset every projected class resource from its 2014 recharge cadence.
  -- Class-specific branches below still update their dedicated receipt/state tables.
  v_class_resources := CASE
    WHEN jsonb_typeof(v_character->'classResources')='object'
      THEN v_character->'classResources'
    ELSE '{}'::jsonb
  END;
  FOR v_resource_key, v_resource IN
    SELECT key, value FROM jsonb_each(v_class_resources)
  LOOP
    IF v_request_data->>'kind'='long'
       OR v_resource->>'recharge' IN ('short_rest','short_or_long_rest') THEN
      IF jsonb_typeof(v_resource->'max')='number' THEN
        v_resource := jsonb_set(v_resource,'{current}',v_resource->'max',true);
      ELSIF jsonb_typeof(v_resource->'max')='null' THEN
        v_resource := jsonb_set(v_resource,'{current}','null'::jsonb,true);
      END IF;
      v_class_resources := jsonb_set(v_class_resources,ARRAY[v_resource_key],v_resource,true);
    END IF;
  END LOOP;
  v_character := jsonb_set(v_character,'{classResources}',v_class_resources,true);

  -- The two HP guards only allow this validated, server-owned rest result.
  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  PERFORM set_config('gm_death2014.applying','on',true);
  PERFORM set_config('gm_s02.rest_log_authorized','on',true);
  UPDATE public.dnd_players
     SET character=v_character
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  PERFORM set_config('gm_combat.hp_write_authorized','off',true);
  PERFORM set_config('gm_death2014.applying','off',true);
  PERFORM set_config('gm_s02.rest_log_authorized','off',true);

  IF v_request_data->>'kind'='short' AND v_rest_count>0 THEN
    INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content)
    VALUES (v_room.id,v_room.turn_no,v_member,'roll',
      format('Can Zarları · %s × d%s · Dayanıklılık %s · %s zar sonucu',
        v_rest_count,v_hit_die,v_con_modifier,v_rolls::text));
  END IF;

  v_rest_result := jsonb_build_object(
    'status','committed','rest_request_id',p_request_id,
    'rest_kind',v_request_data->>'kind',
    'hp_before',v_hp_before,'hp_after',v_hp_after,
    'max_hp',v_max_hp,'hit_die',v_hit_die,
    'hit_dice_count',v_rest_count,
    'hit_dice_spent_before',CASE WHEN v_request_data->>'kind'='short'
                                 THEN v_spent_hit_dice-v_rest_count
                                 ELSE v_spent_hit_dice+v_rest_count END,
    'hit_dice_spent_after',v_spent_hit_dice,
    'hit_dice_rolls',v_rolls,'hit_points_restored',v_healed
  );
  INSERT INTO gm_s02.character_rest_commits(
    room_id,member_id,rest_request_id,rest_kind,result
  ) VALUES (v_room.id,v_member,p_request_id,v_request_data->>'kind',v_rest_result);

$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_COMBAT_GATE_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  -- Barbarian short rest / Paladin short rest are valid HP+HD rest commits even
  -- though those classes do not recharge Rage / Lay on Hands on a short rest.
  v_old := $old$
      RETURN jsonb_build_object('status','ignored','feature_key','barbarian_rage','reset_kind','long_rest','rest_request_id',p_request_id);
$old$;
  v_new := $new$
      RETURN v_rest_result || jsonb_build_object('feature_key','hit_dice','resource_status','ignored','reset_kind','long_rest');
$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_BARBARIAN_SHORT_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  v_old := $old$
      RETURN jsonb_build_object(
        'status','ignored','feature_key','lay_on_hands',
        'reset_kind','long_rest','rest_request_id',p_request_id
      );
$old$;
  v_new := $new$
      RETURN v_rest_result || jsonb_build_object('feature_key','hit_dice','resource_status','ignored','reset_kind','long_rest');
$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_PALADIN_SHORT_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  -- Only Fighters receive Second Wind from this common rest writer. Other
  -- classes still commit HP / Hit Dice above, then return without Fighter data.
  v_old := $old$
  INSERT INTO gm_s02.class_feature_resources(
$old$;
  v_new := $new$
  IF v_class NOT IN ('fighter','savasci') THEN
    RETURN v_rest_result;
  END IF;

  INSERT INTO gm_s02.class_feature_resources(
$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_FIGHTER_BRANCH_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  v_old := $old$
  RETURN jsonb_build_object('status','committed','feature_key','second_wind',
    'uses_remaining',1,'reset_kind','short_or_long_rest','rest_request_id',p_request_id);
$old$;
  v_new := $new$
  RETURN v_rest_result || jsonb_build_object('feature_key','second_wind',
    'uses_remaining',1,'reset_kind','short_or_long_rest');
$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_SECOND_WIND_RETURN_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  -- Complete the base result for all class-specific branches (Rage and Lay on
  -- Hands) with the same rest proof, without changing their resource rules.
  v_old := $old$
    RETURN jsonb_build_object('status','committed','feature_key','barbarian_rage','maximum_uses',v_rage_uses,
      'uses_remaining',v_rage_uses,'reset_kind','long_rest','rest_request_id',p_request_id);
$old$;
  v_new := $new$
    RETURN v_rest_result || jsonb_build_object('feature_key','barbarian_rage','maximum_uses',v_rage_uses,
      'uses_remaining',v_rage_uses,'reset_kind','long_rest');
$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_BARBARIAN_LONG_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  v_old := $old$
    RETURN jsonb_build_object(
      'status','committed','feature_key','lay_on_hands',
      'points_max',v_level*5,'points_remaining',v_level*5,
      'reset_kind','long_rest','rest_request_id',p_request_id
    );
$old$;
  v_new := $new$
    RETURN v_rest_result || jsonb_build_object(
      'feature_key','lay_on_hands',
      'points_max',v_level*5,'points_remaining',v_level*5,
      'reset_kind','long_rest'
    );
$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_PALADIN_LONG_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  EXECUTE v_definition;
END
$patch$;

ALTER FUNCTION public.s02_apply_class_feature_rest_v1(text,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_apply_class_feature_rest_v1(text,text,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.s02_apply_class_feature_rest_v1(text,text,text) TO authenticated;

-- Legacy S-02 save remains available for cached authenticated clients, but
-- it cannot write live HP, Hit Die balances or progression metadata. The
-- new JWT-verified gm-character-save Edge Function owns those projections.
CREATE OR REPLACE FUNCTION public.s02_save(
  p_code text,
  p_invite text,
  p_character jsonb
) RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog'
AS $legacy_save$
DECLARE
  v_room public.dnd_rooms;
  v_member uuid;
  v_existing jsonb;
  v_after jsonb;
  v_old_inventory jsonb;
  v_new_inventory jsonb;
  v_saved boolean;
  v_preserve_runtime boolean := false;
  v_old_hp integer;
  v_new_max_hp integer;
  v_field text;
  v_server_fields text[] := ARRAY[
    'hitDie','hitDice','hitDiceSpent','hpGains',
    'classProgressionV1','classLevels','classOrder',
    'classResources','resources','proficiencyBonus',
    'savingThrowProficiencies','restLog','tempHp','conditions'
  ];
BEGIN
  IF p_character IS NULL OR jsonb_typeof(p_character) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'Karakter verisi JSON nesnesi olmalı.';
  END IF;

  v_room := gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM trim(p_invite) THEN
    RAISE EXCEPTION 'Oda doğrulanamadı';
  END IF;
  v_member := gm_s02.member(v_room.id);

  SELECT coalesce(character,'{}'::jsonb)
    INTO v_existing
    FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player'
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Karakter kaydı bulunamadı'; END IF;

  v_preserve_runtime :=
    jsonb_typeof(v_existing->'hp')='number'
    AND jsonb_typeof(v_existing->'maxHp')='number';
  IF v_preserve_runtime THEN
    v_old_hp := (v_existing->>'hp')::integer;
    FOREACH v_field IN ARRAY v_server_fields LOOP
      IF v_existing ? v_field THEN
        p_character := jsonb_set(p_character,ARRAY[v_field],v_existing->v_field,true);
      ELSE
        p_character := p_character - v_field;
      END IF;
    END LOOP;

    -- Hit Dice spent lives in inventoryState on older character records.
    v_old_inventory := CASE WHEN jsonb_typeof(v_existing->'inventoryState')='object'
                            THEN v_existing->'inventoryState' ELSE '{}'::jsonb END;
    v_new_inventory := CASE WHEN jsonb_typeof(p_character->'inventoryState')='object'
                            THEN p_character->'inventoryState' ELSE '{}'::jsonb END;
    IF v_old_inventory ? 'hitDiceSpent' THEN
      v_new_inventory := jsonb_set(
        v_new_inventory,'{hitDiceSpent}',v_old_inventory->'hitDiceSpent',true
      );
    ELSE
      v_new_inventory := v_new_inventory - 'hitDiceSpent';
    END IF;
    p_character := jsonb_set(p_character,'{inventoryState}',v_new_inventory,true);

    -- Prevent the legacy V4 validator's historical max-HP delta from
    -- restoring current HP. It may still derive the new maximum from CON.
    PERFORM set_config('gm_combat.hp_write_authorized','on',true);
    PERFORM set_config('gm_death2014.applying','on',true);
  END IF;

  v_saved := public.dnd_save_character_v4(
    p_code,p_invite,v_member,p_character
  );
  IF NOT coalesce(v_saved,false) THEN
    PERFORM set_config('gm_combat.hp_write_authorized','off',true);
    PERFORM set_config('gm_death2014.applying','off',true);
    RETURN false;
  END IF;

  IF v_preserve_runtime THEN
    SELECT coalesce(character,'{}'::jsonb)
      INTO v_after
      FROM public.dnd_players
     WHERE id=v_member AND room_id=v_room.id AND role='player'
     FOR UPDATE;

    v_new_max_hp := CASE
      WHEN coalesce(v_after->>'maxHp','') ~ '^[0-9]+$'
        THEN greatest(1,(v_after->>'maxHp')::integer)
      ELSE greatest(1,(v_existing->>'maxHp')::integer)
    END;
    v_after := jsonb_set(
      v_after,'{hp}',to_jsonb(least(greatest(0,v_old_hp),v_new_max_hp)),true
    );
    UPDATE public.dnd_players
       SET character=v_after
     WHERE id=v_member AND room_id=v_room.id AND role='player';

    PERFORM set_config('gm_combat.hp_write_authorized','off',true);
    PERFORM set_config('gm_death2014.applying','off',true);
  END IF;

  RETURN true;
END;
$legacy_save$;

ALTER FUNCTION public.s02_save(text,text,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_save(text,text,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.s02_save(text,text,jsonb) TO authenticated;

NOTIFY pgrst, 'reload schema';
COMMIT;

       OR jsonb_typeof(v_die_item) IS DISTINCT FROM 'number'
       OR (v_die_item::text)::numeric <> trunc((v_die_item::text)::numeric)
       OR (v_die_item::text)::integer < 1
       OR (v_die_item::text)::integer > 20 THEN
      RAISE EXCEPTION 'S02_HIT_DICE_POOL_INVALID';
    END IF;
    v_total_hit_dice := v_total_hit_dice + (v_die_item::text)::integer;
  END LOOP;
  IF v_total_hit_dice <> v_level OR v_total_hit_dice NOT BETWEEN 1 AND 20 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_POOL_LEVEL_MISMATCH';
  END IF;

  v_hp_before := CASE WHEN coalesce(v_character->>'hp','') ~ '^[0-9]+

  v_con_score := CASE
    WHEN coalesce(v_character->'abilityScores'->>'con','') ~ '^[0-9]{1,2}$'
      THEN (v_character->'abilityScores'->>'con')::integer
    WHEN coalesce(v_binding.approved_sheet->'abilityScores'->>'constitution','') ~ '^[0-9]{1,2}$'
      THEN (v_binding.approved_sheet->'abilityScores'->>'constitution')::integer
    WHEN coalesce(v_binding.approved_sheet->'abilityScores'->>'con','') ~ '^[0-9]{1,2}$'
      THEN (v_binding.approved_sheet->'abilityScores'->>'con')::integer
    ELSE 10
  END;
  IF v_con_score NOT BETWEEN 3 AND 24 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_CONSTITUTION_INVALID';
  END IF;
  v_con_modifier := floor((v_con_score-10)::numeric/2)::integer;

  -- Durable (Sağlam) sets the minimum Hit Die recovery to max(2, 2 × CON mod).
  SELECT EXISTS (
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_character->'featChoices')='array'
             THEN v_character->'featChoices' ELSE '[]'::jsonb END
      ) AS feat(value)
     WHERE lower(translate(coalesce(
       feat.value->>'featId',feat.value->>'id',feat.value->>'legacyId',
       feat.value->>'featName',feat.value->>'name',''
     ),'çğıöşü','cgiosu')) IN
       ('durable','saglam','feat phb 2014 durable','feat_phb_2014_durable')
    UNION ALL
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_character->'asiChoices')='array'
             THEN v_character->'asiChoices' ELSE '[]'::jsonb END
      ) AS feat(value)
     WHERE feat.value->>'type'='feat'
       AND lower(translate(coalesce(
         feat.value->>'featId',feat.value->>'id',feat.value->>'legacyId',
         feat.value->>'featName',feat.value->>'name',''
       ),'çğıöşü','cgiosu')) IN
         ('durable','saglam','feat phb 2014 durable','feat_phb_2014_durable')
    UNION ALL
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_binding.approved_sheet->'featChoices')='array'
             THEN v_binding.approved_sheet->'featChoices' ELSE '[]'::jsonb END
      ) AS feat(value)
     WHERE lower(translate(coalesce(
       feat.value->>'featId',feat.value->>'id',feat.value->>'legacyId',
       feat.value->>'featName',feat.value->>'name',''
     ),'çğıöşü','cgiosu')) IN
       ('durable','saglam','feat phb 2014 durable','feat_phb_2014_durable')
    UNION ALL
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_binding.approved_sheet->'asiChoices')='array'
             THEN v_binding.approved_sheet->'asiChoices' ELSE '[]'::jsonb END
      ) AS feat(value)
     WHERE feat.value->>'type'='feat'
       AND lower(translate(coalesce(
         feat.value->>'featId',feat.value->>'id',feat.value->>'legacyId',
         feat.value->>'featName',feat.value->>'name',''
       ),'çğıöşü','cgiosu')) IN
         ('durable','saglam','feat phb 2014 durable','feat_phb_2014_durable')
  ) INTO v_durable;

  IF v_applied_data ? 'hitDiceCount'
     AND jsonb_typeof(v_applied_data->'hitDiceCount') IS DISTINCT FROM 'number' THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_COUNT_INVALID';
  END IF;
  IF coalesce(nullif(v_applied_data->>'hitDiceCount','')::numeric,0)
       <> trunc(coalesce(nullif(v_applied_data->>'hitDiceCount','')::numeric,0))
     OR coalesce(nullif(v_applied_data->>'hitDiceCount','')::numeric,0) < 0
     OR coalesce(nullif(v_applied_data->>'hitDiceCount','')::numeric,0) > v_total_hit_dice THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_COUNT_INVALID';
  END IF;
  v_rest_count := coalesce(nullif(v_applied_data->>'hitDiceCount','')::numeric,0)::integer;
  IF v_rest_count NOT BETWEEN 0 AND v_total_hit_dice THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_COUNT_INVALID';
  END IF;

  v_rest_at := clock_timestamp();
  IF v_request_data->>'kind'='long' THEN
    v_last_long_rest_text := coalesce(
      nullif(v_character->'restLog'->>'lastLongRestAt',''),
      CASE WHEN v_character->'restLog'->>'lastRest'='long'
           THEN nullif(v_character->'restLog'->>'lastRestAt','') END
    );
    IF v_last_long_rest_text IS NOT NULL THEN
      BEGIN
        v_last_long_rest_at := v_last_long_rest_text::timestamptz;
      EXCEPTION WHEN OTHERS THEN
        v_last_long_rest_at := NULL;
      END;
      IF v_last_long_rest_at IS NOT NULL
         AND v_last_long_rest_at > v_rest_at - interval '24 hours' THEN
        RAISE EXCEPTION 'S02_LONG_REST_24_HOUR_LIMIT';
      END IF;
    END IF;
  END IF;

  IF v_request_data->>'kind'='short' THEN
    IF v_rest_count > v_total_hit_dice-v_spent_hit_dice THEN
      RAISE EXCEPTION 'S02_HIT_DICE_REST_NOT_ENOUGH_UNSPENT_DICE';
    END IF;
    FOR v_i IN 1..v_rest_count LOOP
      v_roll := floor(random()*v_hit_die)::integer+1;
      v_heal := CASE WHEN v_durable
                     THEN greatest(2,2*v_con_modifier,v_roll+v_con_modifier)
                     ELSE greatest(0,v_roll+v_con_modifier) END;
      v_healed := v_healed+v_heal;
      v_rolls := v_rolls || jsonb_build_array(jsonb_build_object(
        'die','d'||v_hit_die::text,'roll',v_roll,
        'constitution_modifier',v_con_modifier,'durable',v_durable,'healing',v_heal
      ));
    END LOOP;
    v_hp_after := least(v_max_hp,v_hp_before+v_healed);
    v_spent_hit_dice := v_spent_hit_dice+v_rest_count;
  ELSE
    IF v_hp_before<1 THEN
      RAISE EXCEPTION 'S02_LONG_REST_REQUIRES_ONE_HIT_POINT';
    END IF;
    IF v_rest_count>greatest(1,floor(v_total_hit_dice::numeric/2)::integer)
       OR v_rest_count>v_spent_hit_dice THEN
      RAISE EXCEPTION 'S02_LONG_REST_HIT_DICE_RECOVERY_INVALID';
    END IF;
    v_hp_after := v_max_hp;
    v_spent_hit_dice := v_spent_hit_dice-v_rest_count;
  END IF;

  -- Preserve all other inventory/runtime data; only the server-owned Hit Die
  -- count and HP are committed here.
  v_inventory := jsonb_set(v_inventory,'{hitDiceSpent}',to_jsonb(v_spent_hit_dice),true);
  v_character := jsonb_set(v_character,'{hp}',to_jsonb(v_hp_after),true);
  v_character := jsonb_set(v_character,'{inventoryState}',v_inventory,true);
  v_rest_log := CASE WHEN jsonb_typeof(v_character->'restLog')='object'
                     THEN v_character->'restLog' ELSE '{}'::jsonb END;
  v_rest_log := v_rest_log || jsonb_build_object(
    'lastRest',v_request_data->>'kind',
    'lastRestAt',v_rest_at::text,
    'partyRestRequestId',p_request_id
  );
  IF v_request_data->>'kind'='long' THEN
    v_rest_log := v_rest_log || jsonb_build_object('lastLongRestAt',v_rest_at::text);
  END IF;
  v_character := jsonb_set(v_character,'{restLog}',v_rest_log,true);

  -- Reset every projected class resource from its 2014 recharge cadence.
  -- Class-specific branches below still update their dedicated receipt/state tables.
  v_class_resources := CASE
    WHEN jsonb_typeof(v_character->'classResources')='object'
      THEN v_character->'classResources'
    ELSE '{}'::jsonb
  END;
  FOR v_resource_key, v_resource IN
    SELECT key, value FROM jsonb_each(v_class_resources)
  LOOP
    IF v_request_data->>'kind'='long'
       OR v_resource->>'recharge' IN ('short_rest','short_or_long_rest') THEN
      IF jsonb_typeof(v_resource->'max')='number' THEN
        v_resource := jsonb_set(v_resource,'{current}',v_resource->'max',true);
      ELSIF jsonb_typeof(v_resource->'max')='null' THEN
        v_resource := jsonb_set(v_resource,'{current}','null'::jsonb,true);
      END IF;
      v_class_resources := jsonb_set(v_class_resources,ARRAY[v_resource_key],v_resource,true);
    END IF;
  END LOOP;
  v_character := jsonb_set(v_character,'{classResources}',v_class_resources,true);

  -- The two HP guards only allow this validated, server-owned rest result.
  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  PERFORM set_config('gm_death2014.applying','on',true);
  PERFORM set_config('gm_s02.rest_log_authorized','on',true);
  UPDATE public.dnd_players
     SET character=v_character
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  PERFORM set_config('gm_combat.hp_write_authorized','off',true);
  PERFORM set_config('gm_death2014.applying','off',true);
  PERFORM set_config('gm_s02.rest_log_authorized','off',true);

  IF v_request_data->>'kind'='short' AND v_rest_count>0 THEN
    INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content)
    VALUES (v_room.id,v_room.turn_no,v_member,'roll',
      format('Can Zarları · %s × d%s · Dayanıklılık %s · %s zar sonucu',
        v_rest_count,v_hit_die,v_con_modifier,v_rolls::text));
  END IF;

  v_rest_result := jsonb_build_object(
    'status','committed','rest_request_id',p_request_id,
    'rest_kind',v_request_data->>'kind',
    'hp_before',v_hp_before,'hp_after',v_hp_after,
    'max_hp',v_max_hp,'hit_die',v_hit_die,
    'hit_dice_count',v_rest_count,
    'hit_dice_spent_before',CASE WHEN v_request_data->>'kind'='short'
                                 THEN v_spent_hit_dice-v_rest_count
                                 ELSE v_spent_hit_dice+v_rest_count END,
    'hit_dice_spent_after',v_spent_hit_dice,
    'hit_dice_rolls',v_rolls,'hit_points_restored',v_healed
  );
  INSERT INTO gm_s02.character_rest_commits(
    room_id,member_id,rest_request_id,rest_kind,result
  ) VALUES (v_room.id,v_member,p_request_id,v_request_data->>'kind',v_rest_result);

$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_COMBAT_GATE_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  -- Barbarian short rest / Paladin short rest are valid HP+HD rest commits even
  -- though those classes do not recharge Rage / Lay on Hands on a short rest.
  v_old := $old$
      RETURN jsonb_build_object('status','ignored','feature_key','barbarian_rage','reset_kind','long_rest','rest_request_id',p_request_id);
$old$;
  v_new := $new$
      RETURN v_rest_result || jsonb_build_object('feature_key','hit_dice','resource_status','ignored','reset_kind','long_rest');
$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_BARBARIAN_SHORT_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  v_old := $old$
      RETURN jsonb_build_object(
        'status','ignored','feature_key','lay_on_hands',
        'reset_kind','long_rest','rest_request_id',p_request_id
      );
$old$;
  v_new := $new$
      RETURN v_rest_result || jsonb_build_object('feature_key','hit_dice','resource_status','ignored','reset_kind','long_rest');
$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_PALADIN_SHORT_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  -- Only Fighters receive Second Wind from this common rest writer. Other
  -- classes still commit HP / Hit Dice above, then return without Fighter data.
  v_old := $old$
  INSERT INTO gm_s02.class_feature_resources(
$old$;
  v_new := $new$
  IF v_class NOT IN ('fighter','savasci') THEN
    RETURN v_rest_result;
  END IF;

  INSERT INTO gm_s02.class_feature_resources(
$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_FIGHTER_BRANCH_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  v_old := $old$
  RETURN jsonb_build_object('status','committed','feature_key','second_wind',
    'uses_remaining',1,'reset_kind','short_or_long_rest','rest_request_id',p_request_id);
$old$;
  v_new := $new$
  RETURN v_rest_result || jsonb_build_object('feature_key','second_wind',
    'uses_remaining',1,'reset_kind','short_or_long_rest');
$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_SECOND_WIND_RETURN_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  -- Complete the base result for all class-specific branches (Rage and Lay on
  -- Hands) with the same rest proof, without changing their resource rules.
  v_old := $old$
    RETURN jsonb_build_object('status','committed','feature_key','barbarian_rage','maximum_uses',v_rage_uses,
      'uses_remaining',v_rage_uses,'reset_kind','long_rest','rest_request_id',p_request_id);
$old$;
  v_new := $new$
    RETURN v_rest_result || jsonb_build_object('feature_key','barbarian_rage','maximum_uses',v_rage_uses,
      'uses_remaining',v_rage_uses,'reset_kind','long_rest');
$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_BARBARIAN_LONG_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  v_old := $old$
    RETURN jsonb_build_object(
      'status','committed','feature_key','lay_on_hands',
      'points_max',v_level*5,'points_remaining',v_level*5,
      'reset_kind','long_rest','rest_request_id',p_request_id
    );
$old$;
  v_new := $new$
    RETURN v_rest_result || jsonb_build_object(
      'feature_key','lay_on_hands',
      'points_max',v_level*5,'points_remaining',v_level*5,
      'reset_kind','long_rest'
    );
$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_PALADIN_LONG_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  EXECUTE v_definition;
END
$patch$;

ALTER FUNCTION public.s02_apply_class_feature_rest_v1(text,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_apply_class_feature_rest_v1(text,text,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.s02_apply_class_feature_rest_v1(text,text,text) TO authenticated;

-- Legacy S-02 save remains available for cached authenticated clients, but
-- it cannot write live HP, Hit Die balances or progression metadata. The
-- new JWT-verified gm-character-save Edge Function owns those projections.
CREATE OR REPLACE FUNCTION public.s02_save(
  p_code text,
  p_invite text,
  p_character jsonb
) RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog'
AS $legacy_save$
DECLARE
  v_room public.dnd_rooms;
  v_member uuid;
  v_existing jsonb;
  v_after jsonb;
  v_old_inventory jsonb;
  v_new_inventory jsonb;
  v_saved boolean;
  v_preserve_runtime boolean := false;
  v_old_hp integer;
  v_new_max_hp integer;
  v_field text;
  v_server_fields text[] := ARRAY[
    'hitDie','hitDice','hitDiceSpent','hpGains',
    'classProgressionV1','classLevels','classOrder',
    'classResources','resources','proficiencyBonus',
    'savingThrowProficiencies','restLog','tempHp','conditions'
  ];
BEGIN
  IF p_character IS NULL OR jsonb_typeof(p_character) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'Karakter verisi JSON nesnesi olmalı.';
  END IF;

  v_room := gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM trim(p_invite) THEN
    RAISE EXCEPTION 'Oda doğrulanamadı';
  END IF;
  v_member := gm_s02.member(v_room.id);

  SELECT coalesce(character,'{}'::jsonb)
    INTO v_existing
    FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player'
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Karakter kaydı bulunamadı'; END IF;

  v_preserve_runtime :=
    jsonb_typeof(v_existing->'hp')='number'
    AND jsonb_typeof(v_existing->'maxHp')='number';
  IF v_preserve_runtime THEN
    v_old_hp := (v_existing->>'hp')::integer;
    FOREACH v_field IN ARRAY v_server_fields LOOP
      IF v_existing ? v_field THEN
        p_character := jsonb_set(p_character,ARRAY[v_field],v_existing->v_field,true);
      ELSE
        p_character := p_character - v_field;
      END IF;
    END LOOP;

    -- Hit Dice spent lives in inventoryState on older character records.
    v_old_inventory := CASE WHEN jsonb_typeof(v_existing->'inventoryState')='object'
                            THEN v_existing->'inventoryState' ELSE '{}'::jsonb END;
    v_new_inventory := CASE WHEN jsonb_typeof(p_character->'inventoryState')='object'
                            THEN p_character->'inventoryState' ELSE '{}'::jsonb END;
    IF v_old_inventory ? 'hitDiceSpent' THEN
      v_new_inventory := jsonb_set(
        v_new_inventory,'{hitDiceSpent}',v_old_inventory->'hitDiceSpent',true
      );
    ELSE
      v_new_inventory := v_new_inventory - 'hitDiceSpent';
    END IF;
    p_character := jsonb_set(p_character,'{inventoryState}',v_new_inventory,true);

    -- Prevent the legacy V4 validator's historical max-HP delta from
    -- restoring current HP. It may still derive the new maximum from CON.
    PERFORM set_config('gm_combat.hp_write_authorized','on',true);
    PERFORM set_config('gm_death2014.applying','on',true);
  END IF;

  v_saved := public.dnd_save_character_v4(
    p_code,p_invite,v_member,p_character
  );
  IF NOT coalesce(v_saved,false) THEN
    PERFORM set_config('gm_combat.hp_write_authorized','off',true);
    PERFORM set_config('gm_death2014.applying','off',true);
    RETURN false;
  END IF;

  IF v_preserve_runtime THEN
    SELECT coalesce(character,'{}'::jsonb)
      INTO v_after
      FROM public.dnd_players
     WHERE id=v_member AND room_id=v_room.id AND role='player'
     FOR UPDATE;

    v_new_max_hp := CASE
      WHEN coalesce(v_after->>'maxHp','') ~ '^[0-9]+$'
        THEN greatest(1,(v_after->>'maxHp')::integer)
      ELSE greatest(1,(v_existing->>'maxHp')::integer)
    END;
    v_after := jsonb_set(
      v_after,'{hp}',to_jsonb(least(greatest(0,v_old_hp),v_new_max_hp)),true
    );
    UPDATE public.dnd_players
       SET character=v_after
     WHERE id=v_member AND room_id=v_room.id AND role='player';

    PERFORM set_config('gm_combat.hp_write_authorized','off',true);
    PERFORM set_config('gm_death2014.applying','off',true);
  END IF;

  RETURN true;
END;
$legacy_save$;

ALTER FUNCTION public.s02_save(text,text,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_save(text,text,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.s02_save(text,text,jsonb) TO authenticated;

NOTIFY pgrst, 'reload schema';
COMMIT;

                      THEN (v_character->>'hp')::integer ELSE 0 END;
  v_max_hp := CASE WHEN coalesce(v_character->>'maxHp','') ~ '^[0-9]+

  v_con_score := CASE
    WHEN coalesce(v_character->'abilityScores'->>'con','') ~ '^[0-9]{1,2}$'
      THEN (v_character->'abilityScores'->>'con')::integer
    WHEN coalesce(v_binding.approved_sheet->'abilityScores'->>'constitution','') ~ '^[0-9]{1,2}$'
      THEN (v_binding.approved_sheet->'abilityScores'->>'constitution')::integer
    WHEN coalesce(v_binding.approved_sheet->'abilityScores'->>'con','') ~ '^[0-9]{1,2}$'
      THEN (v_binding.approved_sheet->'abilityScores'->>'con')::integer
    ELSE 10
  END;
  IF v_con_score NOT BETWEEN 3 AND 24 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_CONSTITUTION_INVALID';
  END IF;
  v_con_modifier := floor((v_con_score-10)::numeric/2)::integer;

  -- Durable (Sağlam) sets the minimum Hit Die recovery to max(2, 2 × CON mod).
  SELECT EXISTS (
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_character->'featChoices')='array'
             THEN v_character->'featChoices' ELSE '[]'::jsonb END
      ) AS feat(value)
     WHERE lower(translate(coalesce(
       feat.value->>'featId',feat.value->>'id',feat.value->>'legacyId',
       feat.value->>'featName',feat.value->>'name',''
     ),'çğıöşü','cgiosu')) IN
       ('durable','saglam','feat phb 2014 durable','feat_phb_2014_durable')
    UNION ALL
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_character->'asiChoices')='array'
             THEN v_character->'asiChoices' ELSE '[]'::jsonb END
      ) AS feat(value)
     WHERE feat.value->>'type'='feat'
       AND lower(translate(coalesce(
         feat.value->>'featId',feat.value->>'id',feat.value->>'legacyId',
         feat.value->>'featName',feat.value->>'name',''
       ),'çğıöşü','cgiosu')) IN
         ('durable','saglam','feat phb 2014 durable','feat_phb_2014_durable')
    UNION ALL
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_binding.approved_sheet->'featChoices')='array'
             THEN v_binding.approved_sheet->'featChoices' ELSE '[]'::jsonb END
      ) AS feat(value)
     WHERE lower(translate(coalesce(
       feat.value->>'featId',feat.value->>'id',feat.value->>'legacyId',
       feat.value->>'featName',feat.value->>'name',''
     ),'çğıöşü','cgiosu')) IN
       ('durable','saglam','feat phb 2014 durable','feat_phb_2014_durable')
    UNION ALL
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_binding.approved_sheet->'asiChoices')='array'
             THEN v_binding.approved_sheet->'asiChoices' ELSE '[]'::jsonb END
      ) AS feat(value)
     WHERE feat.value->>'type'='feat'
       AND lower(translate(coalesce(
         feat.value->>'featId',feat.value->>'id',feat.value->>'legacyId',
         feat.value->>'featName',feat.value->>'name',''
       ),'çğıöşü','cgiosu')) IN
         ('durable','saglam','feat phb 2014 durable','feat_phb_2014_durable')
  ) INTO v_durable;

  IF v_applied_data ? 'hitDiceCount'
     AND jsonb_typeof(v_applied_data->'hitDiceCount') IS DISTINCT FROM 'number' THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_COUNT_INVALID';
  END IF;
  IF coalesce(nullif(v_applied_data->>'hitDiceCount','')::numeric,0)
       <> trunc(coalesce(nullif(v_applied_data->>'hitDiceCount','')::numeric,0))
     OR coalesce(nullif(v_applied_data->>'hitDiceCount','')::numeric,0) < 0
     OR coalesce(nullif(v_applied_data->>'hitDiceCount','')::numeric,0) > v_total_hit_dice THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_COUNT_INVALID';
  END IF;
  v_rest_count := coalesce(nullif(v_applied_data->>'hitDiceCount','')::numeric,0)::integer;
  IF v_rest_count NOT BETWEEN 0 AND v_total_hit_dice THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_COUNT_INVALID';
  END IF;

  v_rest_at := clock_timestamp();
  IF v_request_data->>'kind'='long' THEN
    v_last_long_rest_text := coalesce(
      nullif(v_character->'restLog'->>'lastLongRestAt',''),
      CASE WHEN v_character->'restLog'->>'lastRest'='long'
           THEN nullif(v_character->'restLog'->>'lastRestAt','') END
    );
    IF v_last_long_rest_text IS NOT NULL THEN
      BEGIN
        v_last_long_rest_at := v_last_long_rest_text::timestamptz;
      EXCEPTION WHEN OTHERS THEN
        v_last_long_rest_at := NULL;
      END;
      IF v_last_long_rest_at IS NOT NULL
         AND v_last_long_rest_at > v_rest_at - interval '24 hours' THEN
        RAISE EXCEPTION 'S02_LONG_REST_24_HOUR_LIMIT';
      END IF;
    END IF;
  END IF;

  IF v_request_data->>'kind'='short' THEN
    IF v_rest_count > v_total_hit_dice-v_spent_hit_dice THEN
      RAISE EXCEPTION 'S02_HIT_DICE_REST_NOT_ENOUGH_UNSPENT_DICE';
    END IF;
    FOR v_i IN 1..v_rest_count LOOP
      v_roll := floor(random()*v_hit_die)::integer+1;
      v_heal := CASE WHEN v_durable
                     THEN greatest(2,2*v_con_modifier,v_roll+v_con_modifier)
                     ELSE greatest(0,v_roll+v_con_modifier) END;
      v_healed := v_healed+v_heal;
      v_rolls := v_rolls || jsonb_build_array(jsonb_build_object(
        'die','d'||v_hit_die::text,'roll',v_roll,
        'constitution_modifier',v_con_modifier,'durable',v_durable,'healing',v_heal
      ));
    END LOOP;
    v_hp_after := least(v_max_hp,v_hp_before+v_healed);
    v_spent_hit_dice := v_spent_hit_dice+v_rest_count;
  ELSE
    IF v_hp_before<1 THEN
      RAISE EXCEPTION 'S02_LONG_REST_REQUIRES_ONE_HIT_POINT';
    END IF;
    IF v_rest_count>greatest(1,floor(v_total_hit_dice::numeric/2)::integer)
       OR v_rest_count>v_spent_hit_dice THEN
      RAISE EXCEPTION 'S02_LONG_REST_HIT_DICE_RECOVERY_INVALID';
    END IF;
    v_hp_after := v_max_hp;
    v_spent_hit_dice := v_spent_hit_dice-v_rest_count;
  END IF;

  -- Preserve all other inventory/runtime data; only the server-owned Hit Die
  -- count and HP are committed here.
  v_inventory := jsonb_set(v_inventory,'{hitDiceSpent}',to_jsonb(v_spent_hit_dice),true);
  v_character := jsonb_set(v_character,'{hp}',to_jsonb(v_hp_after),true);
  v_character := jsonb_set(v_character,'{inventoryState}',v_inventory,true);
  v_rest_log := CASE WHEN jsonb_typeof(v_character->'restLog')='object'
                     THEN v_character->'restLog' ELSE '{}'::jsonb END;
  v_rest_log := v_rest_log || jsonb_build_object(
    'lastRest',v_request_data->>'kind',
    'lastRestAt',v_rest_at::text,
    'partyRestRequestId',p_request_id
  );
  IF v_request_data->>'kind'='long' THEN
    v_rest_log := v_rest_log || jsonb_build_object('lastLongRestAt',v_rest_at::text);
  END IF;
  v_character := jsonb_set(v_character,'{restLog}',v_rest_log,true);

  -- Reset every projected class resource from its 2014 recharge cadence.
  -- Class-specific branches below still update their dedicated receipt/state tables.
  v_class_resources := CASE
    WHEN jsonb_typeof(v_character->'classResources')='object'
      THEN v_character->'classResources'
    ELSE '{}'::jsonb
  END;
  FOR v_resource_key, v_resource IN
    SELECT key, value FROM jsonb_each(v_class_resources)
  LOOP
    IF v_request_data->>'kind'='long'
       OR v_resource->>'recharge' IN ('short_rest','short_or_long_rest') THEN
      IF jsonb_typeof(v_resource->'max')='number' THEN
        v_resource := jsonb_set(v_resource,'{current}',v_resource->'max',true);
      ELSIF jsonb_typeof(v_resource->'max')='null' THEN
        v_resource := jsonb_set(v_resource,'{current}','null'::jsonb,true);
      END IF;
      v_class_resources := jsonb_set(v_class_resources,ARRAY[v_resource_key],v_resource,true);
    END IF;
  END LOOP;
  v_character := jsonb_set(v_character,'{classResources}',v_class_resources,true);

  -- The two HP guards only allow this validated, server-owned rest result.
  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  PERFORM set_config('gm_death2014.applying','on',true);
  PERFORM set_config('gm_s02.rest_log_authorized','on',true);
  UPDATE public.dnd_players
     SET character=v_character
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  PERFORM set_config('gm_combat.hp_write_authorized','off',true);
  PERFORM set_config('gm_death2014.applying','off',true);
  PERFORM set_config('gm_s02.rest_log_authorized','off',true);

  IF v_request_data->>'kind'='short' AND v_rest_count>0 THEN
    INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content)
    VALUES (v_room.id,v_room.turn_no,v_member,'roll',
      format('Can Zarları · %s × d%s · Dayanıklılık %s · %s zar sonucu',
        v_rest_count,v_hit_die,v_con_modifier,v_rolls::text));
  END IF;

  v_rest_result := jsonb_build_object(
    'status','committed','rest_request_id',p_request_id,
    'rest_kind',v_request_data->>'kind',
    'hp_before',v_hp_before,'hp_after',v_hp_after,
    'max_hp',v_max_hp,'hit_die',v_hit_die,
    'hit_dice_count',v_rest_count,
    'hit_dice_spent_before',CASE WHEN v_request_data->>'kind'='short'
                                 THEN v_spent_hit_dice-v_rest_count
                                 ELSE v_spent_hit_dice+v_rest_count END,
    'hit_dice_spent_after',v_spent_hit_dice,
    'hit_dice_rolls',v_rolls,'hit_points_restored',v_healed
  );
  INSERT INTO gm_s02.character_rest_commits(
    room_id,member_id,rest_request_id,rest_kind,result
  ) VALUES (v_room.id,v_member,p_request_id,v_request_data->>'kind',v_rest_result);

$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_COMBAT_GATE_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  -- Barbarian short rest / Paladin short rest are valid HP+HD rest commits even
  -- though those classes do not recharge Rage / Lay on Hands on a short rest.
  v_old := $old$
      RETURN jsonb_build_object('status','ignored','feature_key','barbarian_rage','reset_kind','long_rest','rest_request_id',p_request_id);
$old$;
  v_new := $new$
      RETURN v_rest_result || jsonb_build_object('feature_key','hit_dice','resource_status','ignored','reset_kind','long_rest');
$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_BARBARIAN_SHORT_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  v_old := $old$
      RETURN jsonb_build_object(
        'status','ignored','feature_key','lay_on_hands',
        'reset_kind','long_rest','rest_request_id',p_request_id
      );
$old$;
  v_new := $new$
      RETURN v_rest_result || jsonb_build_object('feature_key','hit_dice','resource_status','ignored','reset_kind','long_rest');
$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_PALADIN_SHORT_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  -- Only Fighters receive Second Wind from this common rest writer. Other
  -- classes still commit HP / Hit Dice above, then return without Fighter data.
  v_old := $old$
  INSERT INTO gm_s02.class_feature_resources(
$old$;
  v_new := $new$
  IF v_class NOT IN ('fighter','savasci') THEN
    RETURN v_rest_result;
  END IF;

  INSERT INTO gm_s02.class_feature_resources(
$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_FIGHTER_BRANCH_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  v_old := $old$
  RETURN jsonb_build_object('status','committed','feature_key','second_wind',
    'uses_remaining',1,'reset_kind','short_or_long_rest','rest_request_id',p_request_id);
$old$;
  v_new := $new$
  RETURN v_rest_result || jsonb_build_object('feature_key','second_wind',
    'uses_remaining',1,'reset_kind','short_or_long_rest');
$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_SECOND_WIND_RETURN_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  -- Complete the base result for all class-specific branches (Rage and Lay on
  -- Hands) with the same rest proof, without changing their resource rules.
  v_old := $old$
    RETURN jsonb_build_object('status','committed','feature_key','barbarian_rage','maximum_uses',v_rage_uses,
      'uses_remaining',v_rage_uses,'reset_kind','long_rest','rest_request_id',p_request_id);
$old$;
  v_new := $new$
    RETURN v_rest_result || jsonb_build_object('feature_key','barbarian_rage','maximum_uses',v_rage_uses,
      'uses_remaining',v_rage_uses,'reset_kind','long_rest');
$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_BARBARIAN_LONG_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  v_old := $old$
    RETURN jsonb_build_object(
      'status','committed','feature_key','lay_on_hands',
      'points_max',v_level*5,'points_remaining',v_level*5,
      'reset_kind','long_rest','rest_request_id',p_request_id
    );
$old$;
  v_new := $new$
    RETURN v_rest_result || jsonb_build_object(
      'feature_key','lay_on_hands',
      'points_max',v_level*5,'points_remaining',v_level*5,
      'reset_kind','long_rest'
    );
$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_PALADIN_LONG_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  EXECUTE v_definition;
END
$patch$;

ALTER FUNCTION public.s02_apply_class_feature_rest_v1(text,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_apply_class_feature_rest_v1(text,text,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.s02_apply_class_feature_rest_v1(text,text,text) TO authenticated;

-- Legacy S-02 save remains available for cached authenticated clients, but
-- it cannot write live HP, Hit Die balances or progression metadata. The
-- new JWT-verified gm-character-save Edge Function owns those projections.
CREATE OR REPLACE FUNCTION public.s02_save(
  p_code text,
  p_invite text,
  p_character jsonb
) RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog'
AS $legacy_save$
DECLARE
  v_room public.dnd_rooms;
  v_member uuid;
  v_existing jsonb;
  v_after jsonb;
  v_old_inventory jsonb;
  v_new_inventory jsonb;
  v_saved boolean;
  v_preserve_runtime boolean := false;
  v_old_hp integer;
  v_new_max_hp integer;
  v_field text;
  v_server_fields text[] := ARRAY[
    'hitDie','hitDice','hitDiceSpent','hpGains',
    'classProgressionV1','classLevels','classOrder',
    'classResources','resources','proficiencyBonus',
    'savingThrowProficiencies','restLog','tempHp','conditions'
  ];
BEGIN
  IF p_character IS NULL OR jsonb_typeof(p_character) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'Karakter verisi JSON nesnesi olmalı.';
  END IF;

  v_room := gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM trim(p_invite) THEN
    RAISE EXCEPTION 'Oda doğrulanamadı';
  END IF;
  v_member := gm_s02.member(v_room.id);

  SELECT coalesce(character,'{}'::jsonb)
    INTO v_existing
    FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player'
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Karakter kaydı bulunamadı'; END IF;

  v_preserve_runtime :=
    jsonb_typeof(v_existing->'hp')='number'
    AND jsonb_typeof(v_existing->'maxHp')='number';
  IF v_preserve_runtime THEN
    v_old_hp := (v_existing->>'hp')::integer;
    FOREACH v_field IN ARRAY v_server_fields LOOP
      IF v_existing ? v_field THEN
        p_character := jsonb_set(p_character,ARRAY[v_field],v_existing->v_field,true);
      ELSE
        p_character := p_character - v_field;
      END IF;
    END LOOP;

    -- Hit Dice spent lives in inventoryState on older character records.
    v_old_inventory := CASE WHEN jsonb_typeof(v_existing->'inventoryState')='object'
                            THEN v_existing->'inventoryState' ELSE '{}'::jsonb END;
    v_new_inventory := CASE WHEN jsonb_typeof(p_character->'inventoryState')='object'
                            THEN p_character->'inventoryState' ELSE '{}'::jsonb END;
    IF v_old_inventory ? 'hitDiceSpent' THEN
      v_new_inventory := jsonb_set(
        v_new_inventory,'{hitDiceSpent}',v_old_inventory->'hitDiceSpent',true
      );
    ELSE
      v_new_inventory := v_new_inventory - 'hitDiceSpent';
    END IF;
    p_character := jsonb_set(p_character,'{inventoryState}',v_new_inventory,true);

    -- Prevent the legacy V4 validator's historical max-HP delta from
    -- restoring current HP. It may still derive the new maximum from CON.
    PERFORM set_config('gm_combat.hp_write_authorized','on',true);
    PERFORM set_config('gm_death2014.applying','on',true);
  END IF;

  v_saved := public.dnd_save_character_v4(
    p_code,p_invite,v_member,p_character
  );
  IF NOT coalesce(v_saved,false) THEN
    PERFORM set_config('gm_combat.hp_write_authorized','off',true);
    PERFORM set_config('gm_death2014.applying','off',true);
    RETURN false;
  END IF;

  IF v_preserve_runtime THEN
    SELECT coalesce(character,'{}'::jsonb)
      INTO v_after
      FROM public.dnd_players
     WHERE id=v_member AND room_id=v_room.id AND role='player'
     FOR UPDATE;

    v_new_max_hp := CASE
      WHEN coalesce(v_after->>'maxHp','') ~ '^[0-9]+$'
        THEN greatest(1,(v_after->>'maxHp')::integer)
      ELSE greatest(1,(v_existing->>'maxHp')::integer)
    END;
    v_after := jsonb_set(
      v_after,'{hp}',to_jsonb(least(greatest(0,v_old_hp),v_new_max_hp)),true
    );
    UPDATE public.dnd_players
       SET character=v_after
     WHERE id=v_member AND room_id=v_room.id AND role='player';

    PERFORM set_config('gm_combat.hp_write_authorized','off',true);
    PERFORM set_config('gm_death2014.applying','off',true);
  END IF;

  RETURN true;
END;
$legacy_save$;

ALTER FUNCTION public.s02_save(text,text,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_save(text,text,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.s02_save(text,text,jsonb) TO authenticated;

NOTIFY pgrst, 'reload schema';
COMMIT;

                   THEN (v_character->>'maxHp')::integer ELSE 0 END;
  IF v_max_hp < 1 OR v_hp_before < 0 OR v_hp_before > v_max_hp THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_HP_STATE_INVALID';
  END IF;

  v_spent_raw := CASE
    WHEN jsonb_typeof(v_character->'hitDiceSpent') IS NOT NULL
      THEN v_character->'hitDiceSpent'
    WHEN jsonb_typeof(v_inventory->'hitDiceSpent') IS NOT NULL
      THEN v_inventory->'hitDiceSpent'
    ELSE '0'::jsonb
  END;
  IF jsonb_typeof(v_spent_raw)='object' THEN
    v_spent_hit_dice := v_spent_raw;
  ELSIF jsonb_typeof(v_spent_raw)='number'
        AND (v_spent_raw::text)::numeric = trunc((v_spent_raw::text)::numeric)
        AND (v_spent_raw::text)::integer >= 0 THEN
    -- Legacy scalar balances belong to the character's original/primary Hit Die.
    v_spent_hit_dice := jsonb_build_object('d'||v_hit_die::text,(v_spent_raw::text)::integer);
  ELSE
    RAISE EXCEPTION 'S02_HIT_DICE_REST_SPENT_POOL_INVALID';
  END IF;

  FOR v_die_key,v_die_item IN SELECT key,value FROM jsonb_each(v_spent_hit_dice)
  LOOP
    IF NOT (v_hit_dice ? v_die_key)
       OR jsonb_typeof(v_die_item) IS DISTINCT FROM 'number'
       OR (v_die_item::text)::numeric <> trunc((v_die_item::text)::numeric)
       OR (v_die_item::text)::integer < 0
       OR (v_die_item::text)::integer > (v_hit_dice->>v_die_key)::integer THEN
      RAISE EXCEPTION 'S02_HIT_DICE_REST_SPENT_POOL_INVALID';
    END IF;
  END LOOP;
  FOR v_die_key,v_die_item IN SELECT key,value FROM jsonb_each(v_hit_dice)
  LOOP
    v_spent_count := coalesce((v_spent_hit_dice->>v_die_key)::integer,0);
    v_spent_hit_dice := jsonb_set(v_spent_hit_dice,ARRAY[v_die_key],to_jsonb(v_spent_count),true);
    v_spent_total := v_spent_total + v_spent_count;
  END LOOP;
  v_spent_total_before := v_spent_total;

  v_con_score := CASE
    WHEN coalesce(v_character->'abilityScores'->>'con','') ~ '^[0-9]{1,2}$'
      THEN (v_character->'abilityScores'->>'con')::integer
    WHEN coalesce(v_binding.approved_sheet->'abilityScores'->>'constitution','') ~ '^[0-9]{1,2}$'
      THEN (v_binding.approved_sheet->'abilityScores'->>'constitution')::integer
    WHEN coalesce(v_binding.approved_sheet->'abilityScores'->>'con','') ~ '^[0-9]{1,2}$'
      THEN (v_binding.approved_sheet->'abilityScores'->>'con')::integer
    ELSE 10
  END;
  IF v_con_score NOT BETWEEN 3 AND 24 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_CONSTITUTION_INVALID';
  END IF;
  v_con_modifier := floor((v_con_score-10)::numeric/2)::integer;

  -- Durable (Sağlam) sets the minimum Hit Die recovery to max(2, 2 × CON mod).
  SELECT EXISTS (
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_character->'featChoices')='array'
             THEN v_character->'featChoices' ELSE '[]'::jsonb END
      ) AS feat(value)
     WHERE lower(translate(coalesce(
       feat.value->>'featId',feat.value->>'id',feat.value->>'legacyId',
       feat.value->>'featName',feat.value->>'name',''
     ),'çğıöşü','cgiosu')) IN
       ('durable','saglam','feat phb 2014 durable','feat_phb_2014_durable')
    UNION ALL
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_character->'asiChoices')='array'
             THEN v_character->'asiChoices' ELSE '[]'::jsonb END
      ) AS feat(value)
     WHERE feat.value->>'type'='feat'
       AND lower(translate(coalesce(
         feat.value->>'featId',feat.value->>'id',feat.value->>'legacyId',
         feat.value->>'featName',feat.value->>'name',''
       ),'çğıöşü','cgiosu')) IN
         ('durable','saglam','feat phb 2014 durable','feat_phb_2014_durable')
    UNION ALL
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_binding.approved_sheet->'featChoices')='array'
             THEN v_binding.approved_sheet->'featChoices' ELSE '[]'::jsonb END
      ) AS feat(value)
     WHERE lower(translate(coalesce(
       feat.value->>'featId',feat.value->>'id',feat.value->>'legacyId',
       feat.value->>'featName',feat.value->>'name',''
     ),'çğıöşü','cgiosu')) IN
       ('durable','saglam','feat phb 2014 durable','feat_phb_2014_durable')
    UNION ALL
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_binding.approved_sheet->'asiChoices')='array'
             THEN v_binding.approved_sheet->'asiChoices' ELSE '[]'::jsonb END
      ) AS feat(value)
     WHERE feat.value->>'type'='feat'
       AND lower(translate(coalesce(
         feat.value->>'featId',feat.value->>'id',feat.value->>'legacyId',
         feat.value->>'featName',feat.value->>'name',''
       ),'çğıöşü','cgiosu')) IN
         ('durable','saglam','feat phb 2014 durable','feat_phb_2014_durable')
  ) INTO v_durable;

  IF v_applied_data ? 'hitDiceCount'
     AND jsonb_typeof(v_applied_data->'hitDiceCount') IS DISTINCT FROM 'number' THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_COUNT_INVALID';
  END IF;
  IF coalesce(nullif(v_applied_data->>'hitDiceCount','')::numeric,0)
       <> trunc(coalesce(nullif(v_applied_data->>'hitDiceCount','')::numeric,0))
     OR coalesce(nullif(v_applied_data->>'hitDiceCount','')::numeric,0) < 0
     OR coalesce(nullif(v_applied_data->>'hitDiceCount','')::numeric,0) > v_total_hit_dice THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_COUNT_INVALID';
  END IF;
  v_rest_count := coalesce(nullif(v_applied_data->>'hitDiceCount','')::numeric,0)::integer;
  IF v_rest_count NOT BETWEEN 0 AND v_total_hit_dice THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_COUNT_INVALID';
  END IF;

  v_rest_at := clock_timestamp();
  IF v_request_data->>'kind'='long' THEN
    v_last_long_rest_text := coalesce(
      nullif(v_character->'restLog'->>'lastLongRestAt',''),
      CASE WHEN v_character->'restLog'->>'lastRest'='long'
           THEN nullif(v_character->'restLog'->>'lastRestAt','') END
    );
    IF v_last_long_rest_text IS NOT NULL THEN
      BEGIN
        v_last_long_rest_at := v_last_long_rest_text::timestamptz;
      EXCEPTION WHEN OTHERS THEN
        v_last_long_rest_at := NULL;
      END;
      IF v_last_long_rest_at IS NOT NULL
         AND v_last_long_rest_at > v_rest_at - interval '24 hours' THEN
        RAISE EXCEPTION 'S02_LONG_REST_24_HOUR_LIMIT';
      END IF;
    END IF;
  END IF;

  IF v_request_data->>'kind'='short' THEN
    IF v_rest_count > v_total_hit_dice-v_spent_hit_dice THEN
      RAISE EXCEPTION 'S02_HIT_DICE_REST_NOT_ENOUGH_UNSPENT_DICE';
    END IF;
    FOR v_i IN 1..v_rest_count LOOP
      v_roll := floor(random()*v_hit_die)::integer+1;
      v_heal := CASE WHEN v_durable
                     THEN greatest(2,2*v_con_modifier,v_roll+v_con_modifier)
                     ELSE greatest(0,v_roll+v_con_modifier) END;
      v_healed := v_healed+v_heal;
      v_rolls := v_rolls || jsonb_build_array(jsonb_build_object(
        'die','d'||v_hit_die::text,'roll',v_roll,
        'constitution_modifier',v_con_modifier,'durable',v_durable,'healing',v_heal
      ));
    END LOOP;
    v_hp_after := least(v_max_hp,v_hp_before+v_healed);
    v_spent_hit_dice := v_spent_hit_dice+v_rest_count;
  ELSE
    IF v_hp_before<1 THEN
      RAISE EXCEPTION 'S02_LONG_REST_REQUIRES_ONE_HIT_POINT';
    END IF;
    IF v_rest_count>greatest(1,floor(v_total_hit_dice::numeric/2)::integer)
       OR v_rest_count>v_spent_hit_dice THEN
      RAISE EXCEPTION 'S02_LONG_REST_HIT_DICE_RECOVERY_INVALID';
    END IF;
    v_hp_after := v_max_hp;
    v_spent_hit_dice := v_spent_hit_dice-v_rest_count;
  END IF;

  -- Preserve all other inventory/runtime data; only the server-owned Hit Die
  -- count and HP are committed here.
  v_inventory := jsonb_set(v_inventory,'{hitDiceSpent}',to_jsonb(v_spent_hit_dice),true);
  v_character := jsonb_set(v_character,'{hp}',to_jsonb(v_hp_after),true);
  v_character := jsonb_set(v_character,'{inventoryState}',v_inventory,true);
  v_rest_log := CASE WHEN jsonb_typeof(v_character->'restLog')='object'
                     THEN v_character->'restLog' ELSE '{}'::jsonb END;
  v_rest_log := v_rest_log || jsonb_build_object(
    'lastRest',v_request_data->>'kind',
    'lastRestAt',v_rest_at::text,
    'partyRestRequestId',p_request_id
  );
  IF v_request_data->>'kind'='long' THEN
    v_rest_log := v_rest_log || jsonb_build_object('lastLongRestAt',v_rest_at::text);
  END IF;
  v_character := jsonb_set(v_character,'{restLog}',v_rest_log,true);

  -- Reset every projected class resource from its 2014 recharge cadence.
  -- Class-specific branches below still update their dedicated receipt/state tables.
  v_class_resources := CASE
    WHEN jsonb_typeof(v_character->'classResources')='object'
      THEN v_character->'classResources'
    ELSE '{}'::jsonb
  END;
  FOR v_resource_key, v_resource IN
    SELECT key, value FROM jsonb_each(v_class_resources)
  LOOP
    IF v_request_data->>'kind'='long'
       OR v_resource->>'recharge' IN ('short_rest','short_or_long_rest') THEN
      IF jsonb_typeof(v_resource->'max')='number' THEN
        v_resource := jsonb_set(v_resource,'{current}',v_resource->'max',true);
      ELSIF jsonb_typeof(v_resource->'max')='null' THEN
        v_resource := jsonb_set(v_resource,'{current}','null'::jsonb,true);
      END IF;
      v_class_resources := jsonb_set(v_class_resources,ARRAY[v_resource_key],v_resource,true);
    END IF;
  END LOOP;
  v_character := jsonb_set(v_character,'{classResources}',v_class_resources,true);

  -- The two HP guards only allow this validated, server-owned rest result.
  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  PERFORM set_config('gm_death2014.applying','on',true);
  PERFORM set_config('gm_s02.rest_log_authorized','on',true);
  UPDATE public.dnd_players
     SET character=v_character
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  PERFORM set_config('gm_combat.hp_write_authorized','off',true);
  PERFORM set_config('gm_death2014.applying','off',true);
  PERFORM set_config('gm_s02.rest_log_authorized','off',true);

  IF v_request_data->>'kind'='short' AND v_rest_count>0 THEN
    INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content)
    VALUES (v_room.id,v_room.turn_no,v_member,'roll',
      format('Can Zarları · %s × d%s · Dayanıklılık %s · %s zar sonucu',
        v_rest_count,v_hit_die,v_con_modifier,v_rolls::text));
  END IF;

  v_rest_result := jsonb_build_object(
    'status','committed','rest_request_id',p_request_id,
    'rest_kind',v_request_data->>'kind',
    'hp_before',v_hp_before,'hp_after',v_hp_after,
    'max_hp',v_max_hp,'hit_die',v_hit_die,
    'hit_dice_count',v_rest_count,
    'hit_dice_spent_before',CASE WHEN v_request_data->>'kind'='short'
                                 THEN v_spent_hit_dice-v_rest_count
                                 ELSE v_spent_hit_dice+v_rest_count END,
    'hit_dice_spent_after',v_spent_hit_dice,
    'hit_dice_rolls',v_rolls,'hit_points_restored',v_healed
  );
  INSERT INTO gm_s02.character_rest_commits(
    room_id,member_id,rest_request_id,rest_kind,result
  ) VALUES (v_room.id,v_member,p_request_id,v_request_data->>'kind',v_rest_result);

$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_COMBAT_GATE_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  -- Barbarian short rest / Paladin short rest are valid HP+HD rest commits even
  -- though those classes do not recharge Rage / Lay on Hands on a short rest.
  v_old := $old$
      RETURN jsonb_build_object('status','ignored','feature_key','barbarian_rage','reset_kind','long_rest','rest_request_id',p_request_id);
$old$;
  v_new := $new$
      RETURN v_rest_result || jsonb_build_object('feature_key','hit_dice','resource_status','ignored','reset_kind','long_rest');
$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_BARBARIAN_SHORT_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  v_old := $old$
      RETURN jsonb_build_object(
        'status','ignored','feature_key','lay_on_hands',
        'reset_kind','long_rest','rest_request_id',p_request_id
      );
$old$;
  v_new := $new$
      RETURN v_rest_result || jsonb_build_object('feature_key','hit_dice','resource_status','ignored','reset_kind','long_rest');
$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_PALADIN_SHORT_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  -- Only Fighters receive Second Wind from this common rest writer. Other
  -- classes still commit HP / Hit Dice above, then return without Fighter data.
  v_old := $old$
  INSERT INTO gm_s02.class_feature_resources(
$old$;
  v_new := $new$
  IF v_class NOT IN ('fighter','savasci') THEN
    RETURN v_rest_result;
  END IF;

  INSERT INTO gm_s02.class_feature_resources(
$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_FIGHTER_BRANCH_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  v_old := $old$
  RETURN jsonb_build_object('status','committed','feature_key','second_wind',
    'uses_remaining',1,'reset_kind','short_or_long_rest','rest_request_id',p_request_id);
$old$;
  v_new := $new$
  RETURN v_rest_result || jsonb_build_object('feature_key','second_wind',
    'uses_remaining',1,'reset_kind','short_or_long_rest');
$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_SECOND_WIND_RETURN_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  -- Complete the base result for all class-specific branches (Rage and Lay on
  -- Hands) with the same rest proof, without changing their resource rules.
  v_old := $old$
    RETURN jsonb_build_object('status','committed','feature_key','barbarian_rage','maximum_uses',v_rage_uses,
      'uses_remaining',v_rage_uses,'reset_kind','long_rest','rest_request_id',p_request_id);
$old$;
  v_new := $new$
    RETURN v_rest_result || jsonb_build_object('feature_key','barbarian_rage','maximum_uses',v_rage_uses,
      'uses_remaining',v_rage_uses,'reset_kind','long_rest');
$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_BARBARIAN_LONG_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  v_old := $old$
    RETURN jsonb_build_object(
      'status','committed','feature_key','lay_on_hands',
      'points_max',v_level*5,'points_remaining',v_level*5,
      'reset_kind','long_rest','rest_request_id',p_request_id
    );
$old$;
  v_new := $new$
    RETURN v_rest_result || jsonb_build_object(
      'feature_key','lay_on_hands',
      'points_max',v_level*5,'points_remaining',v_level*5,
      'reset_kind','long_rest'
    );
$new$;
  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_HIT_DICE_REST_PALADIN_LONG_ANCHOR_MISSING';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  EXECUTE v_definition;
END
$patch$;

ALTER FUNCTION public.s02_apply_class_feature_rest_v1(text,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_apply_class_feature_rest_v1(text,text,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.s02_apply_class_feature_rest_v1(text,text,text) TO authenticated;

-- Legacy S-02 save remains available for cached authenticated clients, but
-- it cannot write live HP, Hit Die balances or progression metadata. The
-- new JWT-verified gm-character-save Edge Function owns those projections.
CREATE OR REPLACE FUNCTION public.s02_save(
  p_code text,
  p_invite text,
  p_character jsonb
) RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog'
AS $legacy_save$
DECLARE
  v_room public.dnd_rooms;
  v_member uuid;
  v_existing jsonb;
  v_after jsonb;
  v_old_inventory jsonb;
  v_new_inventory jsonb;
  v_saved boolean;
  v_preserve_runtime boolean := false;
  v_old_hp integer;
  v_new_max_hp integer;
  v_field text;
  v_server_fields text[] := ARRAY[
    'hitDie','hitDice','hitDiceSpent','hpGains',
    'classProgressionV1','classLevels','classOrder',
    'classResources','resources','proficiencyBonus',
    'savingThrowProficiencies','restLog','tempHp','conditions'
  ];
BEGIN
  IF p_character IS NULL OR jsonb_typeof(p_character) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'Karakter verisi JSON nesnesi olmalı.';
  END IF;

  v_room := gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM trim(p_invite) THEN
    RAISE EXCEPTION 'Oda doğrulanamadı';
  END IF;
  v_member := gm_s02.member(v_room.id);

  SELECT coalesce(character,'{}'::jsonb)
    INTO v_existing
    FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player'
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Karakter kaydı bulunamadı'; END IF;

  v_preserve_runtime :=
    jsonb_typeof(v_existing->'hp')='number'
    AND jsonb_typeof(v_existing->'maxHp')='number';
  IF v_preserve_runtime THEN
    v_old_hp := (v_existing->>'hp')::integer;
    FOREACH v_field IN ARRAY v_server_fields LOOP
      IF v_existing ? v_field THEN
        p_character := jsonb_set(p_character,ARRAY[v_field],v_existing->v_field,true);
      ELSE
        p_character := p_character - v_field;
      END IF;
    END LOOP;

    -- Hit Dice spent lives in inventoryState on older character records.
    v_old_inventory := CASE WHEN jsonb_typeof(v_existing->'inventoryState')='object'
                            THEN v_existing->'inventoryState' ELSE '{}'::jsonb END;
    v_new_inventory := CASE WHEN jsonb_typeof(p_character->'inventoryState')='object'
                            THEN p_character->'inventoryState' ELSE '{}'::jsonb END;
    IF v_old_inventory ? 'hitDiceSpent' THEN
      v_new_inventory := jsonb_set(
        v_new_inventory,'{hitDiceSpent}',v_old_inventory->'hitDiceSpent',true
      );
    ELSE
      v_new_inventory := v_new_inventory - 'hitDiceSpent';
    END IF;
    p_character := jsonb_set(p_character,'{inventoryState}',v_new_inventory,true);

    -- Prevent the legacy V4 validator's historical max-HP delta from
    -- restoring current HP. It may still derive the new maximum from CON.
    PERFORM set_config('gm_combat.hp_write_authorized','on',true);
    PERFORM set_config('gm_death2014.applying','on',true);
  END IF;

  v_saved := public.dnd_save_character_v4(
    p_code,p_invite,v_member,p_character
  );
  IF NOT coalesce(v_saved,false) THEN
    PERFORM set_config('gm_combat.hp_write_authorized','off',true);
    PERFORM set_config('gm_death2014.applying','off',true);
    RETURN false;
  END IF;

  IF v_preserve_runtime THEN
    SELECT coalesce(character,'{}'::jsonb)
      INTO v_after
      FROM public.dnd_players
     WHERE id=v_member AND room_id=v_room.id AND role='player'
     FOR UPDATE;

    v_new_max_hp := CASE
      WHEN coalesce(v_after->>'maxHp','') ~ '^[0-9]+$'
        THEN greatest(1,(v_after->>'maxHp')::integer)
      ELSE greatest(1,(v_existing->>'maxHp')::integer)
    END;
    v_after := jsonb_set(
      v_after,'{hp}',to_jsonb(least(greatest(0,v_old_hp),v_new_max_hp)),true
    );
    UPDATE public.dnd_players
       SET character=v_after
     WHERE id=v_member AND room_id=v_room.id AND role='player';

    PERFORM set_config('gm_combat.hp_write_authorized','off',true);
    PERFORM set_config('gm_death2014.applying','off',true);
  END IF;

  RETURN true;
END;
$legacy_save$;

ALTER FUNCTION public.s02_save(text,text,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_save(text,text,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.s02_save(text,text,jsonb) TO authenticated;

NOTIFY pgrst, 'reload schema';
COMMIT;
