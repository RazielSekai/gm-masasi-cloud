-- S-02 approval signatures separate approved mechanics from live game-state updates.
-- HP, XP within the current level, conditions, narrative fields and resource counters
-- must not silently erase the GM's review of the character's actual build/equipment.

BEGIN;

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
            'turnEconomy'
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

CREATE OR REPLACE FUNCTION gm_s02.invalidate_sheet()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = 'pg_catalog'
AS $function$
BEGIN
  IF NEW.character IS DISTINCT FROM OLD.character
     AND gm_s02.character_approval_signature(NEW.character)
         IS DISTINCT FROM gm_s02.character_approval_signature(OLD.character) THEN
    UPDATE gm_s02.bindings
       SET revision = revision + 1,
           approved_sheet = NULL,
           approved_revision = NULL
     WHERE room_id = NEW.room_id
       AND member_id = NEW.id;

    UPDATE gm_s02.permits
       SET revoked_at = now()
     WHERE room_id = NEW.room_id
       AND member_id = NEW.id
       AND revoked_at IS NULL;
  END IF;

  RETURN NEW;
END;
$function$;

COMMENT ON FUNCTION gm_s02.character_approval_signature(jsonb)
IS 'Versioned S-02 signature of the approved character build. Excludes volatile game-state and narrative fields; equipment, abilities, level, class and spell-build changes remain approval-sensitive.';

COMMENT ON FUNCTION gm_s02.invalidate_sheet()
IS 'Invalidates S-02 approval only when the approved mechanical character signature changes, not for normal HP/XP/resource/story updates.';

NOTIFY pgrst, 'reload schema';

COMMIT;
