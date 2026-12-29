BEGIN;

-- Dynamic class resource balances are live play state, not part of the GM-approved
-- static character build. The derived progression sheet remains approval-sensitive.
CREATE OR REPLACE FUNCTION gm_s02.character_approval_signature(p_character jsonb)
RETURNS jsonb
LANGUAGE sql
IMMUTABLE
SET search_path = 'pg_catalog'
AS $function$
  SELECT jsonb_build_object(
    'contract_version', 1,
    'sheet',
    CASE
      WHEN jsonb_typeof(p_character) IS DISTINCT FROM 'object' THEN p_character
      ELSE
        (
          p_character - ARRAY[
            'name',
            'age',
            'gender',
            'avatarDataUrl',
            'appearanceDescription',
            'backstory',
            'motivation',
            'personality',
            'ideals',
            'bonds',
            'flaws',
            'hp',
            'maxHp',
            'tempHp',
            'xp',
            'conditions',
            'inventory',
            'levelUpState',
            'turnEconomy',
            'classResources'
          ]::text[]
        )
        || jsonb_build_object(
          'inventoryState',
          CASE
            WHEN NOT (p_character ? 'inventoryState') THEN '{}'::jsonb
            WHEN jsonb_typeof(p_character->'inventoryState') = 'object' THEN
              (p_character->'inventoryState') - ARRAY[
                'currency',
                'appliedOps',
                'eventLog',
                'eventSequence',
                'processedEvents',
                'lastExecutionPlan',
                'updatedAt',
                'hitDiceSpent',
                'longevityPotionUses'
              ]::text[]
            ELSE jsonb_build_object('_s02_invalid_value', p_character->'inventoryState')
          END,
          'spellcasting',
          CASE
            WHEN NOT (p_character ? 'spellcasting') THEN '{}'::jsonb
            WHEN jsonb_typeof(p_character->'spellcasting') = 'object' THEN
              (p_character->'spellcasting') - ARRAY[
                'usedSlots',
                'arcaneRecoveryUsed',
                'usedArcanum',
                'sorceryPoints',
                'concentration',
                'concentrationDurationMultiplier',
                'concentrationStartedAt',
                'updatedAt'
              ]::text[]
            ELSE jsonb_build_object('_s02_invalid_value', p_character->'spellcasting')
          END
        )
    END
  );
$function$;

REVOKE ALL ON FUNCTION gm_s02.character_approval_signature(jsonb)
  FROM PUBLIC, anon, authenticated;

-- The browser may only read the character bound to its authenticated S-02 member.
-- The digest is an optimistic concurrency token; no write lock is held during projection.
CREATE OR REPLACE FUNCTION public.s02_character_save_context_v1(
  p_code text,
  p_invite text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog
AS $function$
DECLARE
  v_room public.dnd_rooms;
  v_member uuid;
  v_character jsonb;
BEGIN
  v_room := gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM trim(p_invite) THEN
    RAISE EXCEPTION 'Oda doğrulanamadı';
  END IF;

  v_member := gm_s02.member(v_room.id);
  SELECT coalesce(p.character, '{}'::jsonb)
    INTO v_character
    FROM public.dnd_players p
   WHERE p.id = v_member
     AND p.room_id = v_room.id
     AND p.role = 'player';

  IF NOT FOUND THEN RAISE EXCEPTION 'Karakter kaydı bulunamadı'; END IF;

  RETURN jsonb_build_object(
    'member_id', v_member,
    'character', v_character,
    'character_digest', md5(v_character::text)
  );
END;
$function$;

ALTER FUNCTION public.s02_character_save_context_v1(text, text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_character_save_context_v1(text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.s02_character_save_context_v1(text, text) TO authenticated;

-- Only the Edge Function's service-role call can commit the server-derived progression.
-- It rechecks S-02 binding and the character digest while holding the player row lock.
CREATE OR REPLACE FUNCTION public.gm_s02_save_character_progression_v1(
  p_code text,
  p_invite text,
  p_user_id uuid,
  p_member_id uuid,
  p_expected_character_digest text,
  p_character jsonb,
  p_progression jsonb
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog
AS $function$
DECLARE
  v_room_id uuid;
  v_existing jsonb;
  v_saved jsonb;
  v_sheet jsonb;
  v_resources jsonb;
  v_saved_ok boolean;
  v_total_level integer;
  v_class_level integer;
  v_primary_class text;
  v_saved_class_key text;
  v_resource_key text;
  v_resource jsonb;
  v_max numeric;
  v_current numeric;
  v_hp integer;
  v_max_hp integer;
  v_hit_die integer;
  v_ack_text text;
  v_ack_level integer;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    RAISE EXCEPTION 'CHARACTER_SAVE_SERVICE_ROLE_REQUIRED' USING ERRCODE = '42501';
  END IF;

  IF p_user_id IS NULL OR p_member_id IS NULL
     OR p_expected_character_digest IS NULL
     OR p_expected_character_digest !~ '^[a-f0-9]{32}$' THEN
    RAISE EXCEPTION 'CHARACTER_SAVE_CONTEXT_INVALID' USING ERRCODE = '22023';
  END IF;
  IF p_character IS NULL OR jsonb_typeof(p_character) IS DISTINCT FROM 'object'
     OR p_progression IS NULL OR jsonb_typeof(p_progression) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'CHARACTER_SAVE_PAYLOAD_INVALID' USING ERRCODE = '22023';
  END IF;

  SELECT id INTO v_room_id
    FROM public.dnd_rooms
   WHERE room_code = upper(trim(p_code))
     AND invite_key = trim(p_invite)
   FOR UPDATE;
  IF v_room_id IS NULL THEN RAISE EXCEPTION 'Oda doğrulanamadı'; END IF;

  PERFORM 1
    FROM gm_s02.bindings b
    JOIN public.dnd_players p
      ON p.id = b.member_id
     AND p.room_id = b.room_id
     AND p.role = 'player'
   WHERE b.room_id = v_room_id
     AND b.member_id = p_member_id
     AND b.user_id = p_user_id
   FOR UPDATE OF b;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'CHARACTER_SAVE_MEMBER_BINDING_MISMATCH' USING ERRCODE = '42501';
  END IF;

  SELECT coalesce(character, '{}'::jsonb)
    INTO v_existing
    FROM public.dnd_players
   WHERE id = p_member_id
     AND room_id = v_room_id
     AND role = 'player'
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Karakter kaydı bulunamadı'; END IF;

  IF md5(v_existing::text) IS DISTINCT FROM p_expected_character_digest THEN
    RAISE EXCEPTION 'CHARACTER_REVISION_CONFLICT' USING ERRCODE = '40001';
  END IF;

  v_sheet := p_progression->'sheet';
  v_resources := p_progression->'resources';
  IF jsonb_typeof(v_sheet) IS DISTINCT FROM 'object'
     OR v_sheet->>'schemaVersion' IS DISTINCT FROM '1'
     OR v_sheet->>'ruleset' IS DISTINCT FROM 'D&D 5e 2014'
     OR jsonb_typeof(v_resources) IS DISTINCT FROM 'object'
     OR jsonb_typeof(v_sheet->'classLevels') IS DISTINCT FROM 'object'
     OR jsonb_typeof(v_sheet->'classOrder') IS DISTINCT FROM 'array'
     OR jsonb_typeof(v_sheet->'classes') IS DISTINCT FROM 'object'
     OR jsonb_typeof(v_sheet->'features') IS DISTINCT FROM 'array'
     OR jsonb_typeof(v_sheet->'pendingChoices') IS DISTINCT FROM 'array'
     OR jsonb_typeof(v_sheet->'abilityScores') IS DISTINCT FROM 'object'
     OR jsonb_typeof(v_sheet->'hitDice') IS DISTINCT FROM 'object'
     OR jsonb_typeof(v_sheet->'hitPointCalculation') IS DISTINCT FROM 'object'
     OR jsonb_typeof(v_sheet->'hp') IS DISTINCT FROM 'number'
     OR jsonb_typeof(v_sheet->'maxHp') IS DISTINCT FROM 'number'
     OR jsonb_typeof(v_sheet->'hitDie') IS DISTINCT FROM 'number' THEN
    RAISE EXCEPTION 'CHARACTER_PROGRESSION_ENVELOPE_INVALID' USING ERRCODE = '22023';
  END IF;

  IF jsonb_object_length(v_sheet->'classLevels') <> 1
     OR jsonb_array_length(v_sheet->'classOrder') <> 1 THEN
    RAISE EXCEPTION 'MULTICLASS_SAVE_NOT_YET_SUPPORTED' USING ERRCODE = '22023';
  END IF;

  v_primary_class := lower(trim(v_sheet->>'primaryClass'));
  IF v_primary_class NOT IN (
    'barbarian','bard','cleric','druid','fighter','monk',
    'paladin','ranger','rogue','sorcerer','warlock','wizard'
  ) THEN
    RAISE EXCEPTION 'CHARACTER_PRIMARY_CLASS_INVALID' USING ERRCODE = '22023';
  END IF;

  IF (v_sheet->'classOrder'->>0) IS DISTINCT FROM v_primary_class
     OR NOT (v_sheet->'classLevels' ? v_primary_class)
     OR coalesce(v_sheet->>'totalLevel','') !~ '^[0-9]{1,2}$'
     OR coalesce(v_sheet->'classLevels'->>v_primary_class,'') !~ '^[0-9]{1,2}$'
     OR coalesce(v_sheet->>'proficiencyBonus','') !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'CHARACTER_PROGRESSION_LEVEL_INVALID' USING ERRCODE = '22023';
  END IF;

  v_total_level := (v_sheet->>'totalLevel')::integer;
  v_class_level := (v_sheet->'classLevels'->>v_primary_class)::integer;
  IF v_total_level < 1 OR v_total_level > 20 OR v_class_level <> v_total_level THEN
    RAISE EXCEPTION 'CHARACTER_PROGRESSION_LEVEL_INVALID' USING ERRCODE = '22023';
  END IF;

  -- HP and Hit Dice are calculated by the canonical 2014 progression engine.
  -- The legacy save routine still validates the character, but its derived HP
  -- result is overwritten below by this revision-guarded server projection.
  v_hp := (v_sheet->>'hp')::integer;
  v_max_hp := (v_sheet->>'maxHp')::integer;
  v_hit_die := (v_sheet->>'hitDie')::integer;
  IF v_max_hp < 1 OR v_max_hp > 1000000
     OR v_hp < 0 OR v_hp > v_max_hp
     OR v_hit_die NOT IN (6,8,10,12)
     OR jsonb_typeof(p_character->'hp') IS DISTINCT FROM 'number'
     OR jsonb_typeof(p_character->'maxHp') IS DISTINCT FROM 'number'
     OR jsonb_typeof(p_character->'hitDie') IS DISTINCT FROM 'number'
     OR (p_character->>'hp')::integer <> v_hp
     OR (p_character->>'maxHp')::integer <> v_max_hp
     OR (p_character->>'hitDie')::integer <> v_hit_die THEN
    RAISE EXCEPTION 'CHARACTER_HP_PROJECTION_INVALID' USING ERRCODE = '22023';
  END IF;

  IF v_hit_die <> CASE v_primary_class
    WHEN 'barbarian' THEN 12
    WHEN 'fighter' THEN 10
    WHEN 'paladin' THEN 10
    WHEN 'ranger' THEN 10
    WHEN 'bard' THEN 8
    WHEN 'cleric' THEN 8
    WHEN 'druid' THEN 8
    WHEN 'monk' THEN 8
    WHEN 'rogue' THEN 8
    WHEN 'warlock' THEN 8
    WHEN 'sorcerer' THEN 6
    WHEN 'wizard' THEN 6
    ELSE 0
  END THEN
    RAISE EXCEPTION 'CHARACTER_HIT_DIE_CLASS_MISMATCH' USING ERRCODE = '22023';
  END IF;

  IF jsonb_object_length(v_sheet->'hitDice') <> 1
     OR jsonb_typeof(v_sheet->'hitDice'->('d' || v_hit_die::text)) IS DISTINCT FROM 'number'
     OR coalesce(v_sheet->'hitDice'->>('d' || v_hit_die::text),'') !~ '^[0-9]{1,2}
  IF v_ack_text IS NOT NULL AND v_ack_text ~ '^[0-9]{1,2}$' THEN
    v_ack_level := v_ack_text::integer;
    IF EXISTS (
      SELECT 1
        FROM jsonb_array_elements(v_sheet->'pendingChoices') AS pending(value)
       WHERE coalesce(pending.value->>'classLevel','') ~ '^[0-9]{1,2}$'
         AND (pending.value->>'classLevel')::integer = v_ack_level
    ) THEN
      RAISE EXCEPTION 'LEVEL_UP_CHOICES_PENDING' USING ERRCODE = '22023';
    END IF;
  END IF;

  -- Validate resource balances before any legacy character write.
  IF jsonb_object_length(v_resources) > 80 THEN
    RAISE EXCEPTION 'CHARACTER_RESOURCE_COUNT_INVALID' USING ERRCODE = '22023';
  END IF;
  FOR v_resource_key, v_resource IN SELECT key, value FROM jsonb_each(v_resources)
  LOOP
    IF v_resource_key !~ '^[a-z_]+\.[a-z_]+$'
       OR jsonb_typeof(v_resource) IS DISTINCT FROM 'object'
       OR NOT (v_resource ? 'max')
       OR NOT (v_resource ? 'current') THEN
      RAISE EXCEPTION 'CHARACTER_RESOURCE_ENTRY_INVALID' USING ERRCODE = '22023';
    END IF;

    IF jsonb_typeof(v_resource->'max') = 'number' THEN
      IF jsonb_typeof(v_resource->'current') IS DISTINCT FROM 'number' THEN
        RAISE EXCEPTION 'CHARACTER_RESOURCE_CURRENT_INVALID' USING ERRCODE = '22023';
      END IF;
      v_max := (v_resource->>'max')::numeric;
      v_current := (v_resource->>'current')::numeric;
      IF v_max < 0 OR v_max > 100000 OR v_current < 0 OR v_current > v_max THEN
        RAISE EXCEPTION 'CHARACTER_RESOURCE_BALANCE_INVALID' USING ERRCODE = '22023';
      END IF;
    ELSIF jsonb_typeof(v_resource->'max') = 'null' THEN
      IF jsonb_typeof(v_resource->'current') IS DISTINCT FROM 'null' THEN
        RAISE EXCEPTION 'CHARACTER_RESOURCE_UNLIMITED_INVALID' USING ERRCODE = '22023';
      END IF;
    ELSE
      RAISE EXCEPTION 'CHARACTER_RESOURCE_MAX_INVALID' USING ERRCODE = '22023';
    END IF;
  END LOOP;

  -- Legacy V4 -> V3 -> V2 remains the authoritative character validation and
  -- level-up queue. It continues to enforce the current single-class save rules.
  v_saved_ok := public.dnd_save_character_v4(
    p_code, p_invite, p_member_id, p_character
  );
  IF NOT coalesce(v_saved_ok, false) THEN
    RAISE EXCEPTION 'CHARACTER_SAVE_LEGACY_VALIDATION_FAILED';
  END IF;

  SELECT coalesce(character, '{}'::jsonb)
    INTO v_saved
    FROM public.dnd_players
   WHERE id = p_member_id
     AND room_id = v_room_id
     AND role = 'player'
   FOR UPDATE;

  IF coalesce(nullif(v_saved->>'level','')::integer, 0) <> v_total_level THEN
    RAISE EXCEPTION 'CHARACTER_PROGRESSION_XP_LEVEL_MISMATCH' USING ERRCODE = '22023';
  END IF;

  v_saved_class_key := CASE lower(trim(coalesce(v_saved->>'class','')))
    WHEN 'barbarian' THEN 'barbarian'
    WHEN 'bard' THEN 'bard'
    WHEN 'cleric' THEN 'cleric'
    WHEN 'druid' THEN 'druid'
    WHEN 'fighter' THEN 'fighter'
    WHEN 'monk' THEN 'monk'
    WHEN 'paladin' THEN 'paladin'
    WHEN 'ranger' THEN 'ranger'
    WHEN 'rogue' THEN 'rogue'
    WHEN 'sorcerer' THEN 'sorcerer'
    WHEN 'warlock' THEN 'warlock'
    WHEN 'wizard' THEN 'wizard'
    ELSE NULL
  END;
  IF v_saved_class_key IS DISTINCT FROM v_primary_class THEN
    RAISE EXCEPTION 'CHARACTER_PROGRESSION_CLASS_MISMATCH' USING ERRCODE = '22023';
  END IF;

  UPDATE public.dnd_players
     SET character = v_saved || jsonb_build_object(
       'classLevels', v_sheet->'classLevels',
       'classOrder', v_sheet->'classOrder',
       'classProgressionV1', v_sheet,
       'classResources', v_resources,
       'hp', v_hp,
       'maxHp', v_max_hp,
       'hitDie', v_hit_die,
       'hitDice', v_sheet->'hitDice',
       'proficiencyBonus', (v_sheet->>'proficiencyBonus')::integer,
       'savingThrowProficiencies', v_sheet->'savingThrowProficiencies'
     )
   WHERE id = p_member_id
     AND room_id = v_room_id
     AND role = 'player';

  RETURN jsonb_build_object(
    'status', 'committed',
    'member_id', p_member_id,
    'class', v_primary_class,
    'level', v_total_level,
    'class_progression_version', 1
  );
END;
$function$;

ALTER FUNCTION public.gm_s02_save_character_progression_v1(text,text,uuid,uuid,text,jsonb,jsonb)
  OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_s02_save_character_progression_v1(text,text,uuid,uuid,text,jsonb,jsonb)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.gm_s02_save_character_progression_v1(text,text,uuid,uuid,text,jsonb,jsonb)
  TO service_role;

-- Keep the authenticated legacy RPC available during the standalone-HTML
-- rollout. Already-opened and cached S-02 pages may still call it directly.
-- The new main-branch UI uses gm-character-save; after the client cutover is
-- verified, a separate hardening migration can revoke this compatibility path.
REVOKE ALL ON FUNCTION public.s02_save(text,text,jsonb)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.s02_save(text,text,jsonb)
  TO authenticated;

NOTIFY pgrst, 'reload schema';
COMMIT;

     OR (v_sheet->'hitDice'->>('d' || v_hit_die::text))::integer <> v_total_level THEN
    RAISE EXCEPTION 'CHARACTER_HIT_DICE_POOL_INVALID' USING ERRCODE = '22023';
  END IF;

  v_ack_text := nullif(trim(p_character->>'levelUpAcknowledgeLevel'), '');
  IF v_ack_text IS NOT NULL AND v_ack_text ~ '^[0-9]{1,2}$' THEN
    v_ack_level := v_ack_text::integer;
    IF EXISTS (
      SELECT 1
        FROM jsonb_array_elements(v_sheet->'pendingChoices') AS pending(value)
       WHERE coalesce(pending.value->>'classLevel','') ~ '^[0-9]{1,2}$'
         AND (pending.value->>'classLevel')::integer = v_ack_level
    ) THEN
      RAISE EXCEPTION 'LEVEL_UP_CHOICES_PENDING' USING ERRCODE = '22023';
    END IF;
  END IF;

  -- Validate resource balances before any legacy character write.
  IF jsonb_object_length(v_resources) > 80 THEN
    RAISE EXCEPTION 'CHARACTER_RESOURCE_COUNT_INVALID' USING ERRCODE = '22023';
  END IF;
  FOR v_resource_key, v_resource IN SELECT key, value FROM jsonb_each(v_resources)
  LOOP
    IF v_resource_key !~ '^[a-z_]+\.[a-z_]+$'
       OR jsonb_typeof(v_resource) IS DISTINCT FROM 'object'
       OR NOT (v_resource ? 'max')
       OR NOT (v_resource ? 'current') THEN
      RAISE EXCEPTION 'CHARACTER_RESOURCE_ENTRY_INVALID' USING ERRCODE = '22023';
    END IF;

    IF jsonb_typeof(v_resource->'max') = 'number' THEN
      IF jsonb_typeof(v_resource->'current') IS DISTINCT FROM 'number' THEN
        RAISE EXCEPTION 'CHARACTER_RESOURCE_CURRENT_INVALID' USING ERRCODE = '22023';
      END IF;
      v_max := (v_resource->>'max')::numeric;
      v_current := (v_resource->>'current')::numeric;
      IF v_max < 0 OR v_max > 100000 OR v_current < 0 OR v_current > v_max THEN
        RAISE EXCEPTION 'CHARACTER_RESOURCE_BALANCE_INVALID' USING ERRCODE = '22023';
      END IF;
    ELSIF jsonb_typeof(v_resource->'max') = 'null' THEN
      IF jsonb_typeof(v_resource->'current') IS DISTINCT FROM 'null' THEN
        RAISE EXCEPTION 'CHARACTER_RESOURCE_UNLIMITED_INVALID' USING ERRCODE = '22023';
      END IF;
    ELSE
      RAISE EXCEPTION 'CHARACTER_RESOURCE_MAX_INVALID' USING ERRCODE = '22023';
    END IF;
  END LOOP;

  -- Legacy V4 -> V3 -> V2 remains the authoritative character validation and
  -- level-up queue. It continues to enforce the current single-class save rules.
  v_saved_ok := public.dnd_save_character_v4(
    p_code, p_invite, p_member_id, p_character
  );
  IF NOT coalesce(v_saved_ok, false) THEN
    RAISE EXCEPTION 'CHARACTER_SAVE_LEGACY_VALIDATION_FAILED';
  END IF;

  SELECT coalesce(character, '{}'::jsonb)
    INTO v_saved
    FROM public.dnd_players
   WHERE id = p_member_id
     AND room_id = v_room_id
     AND role = 'player'
   FOR UPDATE;

  IF coalesce(nullif(v_saved->>'level','')::integer, 0) <> v_total_level THEN
    RAISE EXCEPTION 'CHARACTER_PROGRESSION_XP_LEVEL_MISMATCH' USING ERRCODE = '22023';
  END IF;

  v_saved_class_key := CASE lower(trim(coalesce(v_saved->>'class','')))
    WHEN 'barbarian' THEN 'barbarian'
    WHEN 'bard' THEN 'bard'
    WHEN 'cleric' THEN 'cleric'
    WHEN 'druid' THEN 'druid'
    WHEN 'fighter' THEN 'fighter'
    WHEN 'monk' THEN 'monk'
    WHEN 'paladin' THEN 'paladin'
    WHEN 'ranger' THEN 'ranger'
    WHEN 'rogue' THEN 'rogue'
    WHEN 'sorcerer' THEN 'sorcerer'
    WHEN 'warlock' THEN 'warlock'
    WHEN 'wizard' THEN 'wizard'
    ELSE NULL
  END;
  IF v_saved_class_key IS DISTINCT FROM v_primary_class THEN
    RAISE EXCEPTION 'CHARACTER_PROGRESSION_CLASS_MISMATCH' USING ERRCODE = '22023';
  END IF;

  UPDATE public.dnd_players
     SET character = v_saved || jsonb_build_object(
       'classLevels', v_sheet->'classLevels',
       'classOrder', v_sheet->'classOrder',
       'classProgressionV1', v_sheet,
       'classResources', v_resources,
       'hitDice', v_sheet->'hitDice',
       'proficiencyBonus', (v_sheet->>'proficiencyBonus')::integer,
       'savingThrowProficiencies', v_sheet->'savingThrowProficiencies'
     )
   WHERE id = p_member_id
     AND room_id = v_room_id
     AND role = 'player';

  RETURN jsonb_build_object(
    'status', 'committed',
    'member_id', p_member_id,
    'class', v_primary_class,
    'level', v_total_level,
    'class_progression_version', 1
  );
END;
$function$;

ALTER FUNCTION public.gm_s02_save_character_progression_v1(text,text,uuid,uuid,text,jsonb,jsonb)
  OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_s02_save_character_progression_v1(text,text,uuid,uuid,text,jsonb,jsonb)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.gm_s02_save_character_progression_v1(text,text,uuid,uuid,text,jsonb,jsonb)
  TO service_role;

-- Keep the authenticated legacy RPC available during the standalone-HTML
-- rollout. Already-opened and cached S-02 pages may still call it directly.
-- The new main-branch UI uses gm-character-save; after the client cutover is
-- verified, a separate hardening migration can revoke this compatibility path.
REVOKE ALL ON FUNCTION public.s02_save(text,text,jsonb)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.s02_save(text,text,jsonb)
  TO authenticated;

NOTIFY pgrst, 'reload schema';
COMMIT;
