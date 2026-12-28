-- Regression acceptance for S-02: routine play-state writes preserve approval;
-- build/equipment changes mark the last approved snapshot stale without deleting it.
BEGIN;

DO $approval_state$
DECLARE
  v_room_id uuid := '10000000-0000-4000-8000-000000000001';
  v_player_one uuid := '20000000-0000-4000-8000-000000000001';
  v_player_two uuid := '20000000-0000-4000-8000-000000000002';
  v_user_one uuid := '71000000-0000-4000-8000-000000000001';
  v_user_two uuid := '71000000-0000-4000-8000-000000000002';
  v_permit_id uuid := gen_random_uuid();
  v_revision bigint;
  v_approved_revision bigint;
  v_approved boolean;
  v_revoked_at timestamptz;
  v_before_character jsonb;
  v_currency_variant jsonb;
BEGIN
  IF to_regprocedure('gm_s02.character_approval_signature(jsonb)') IS NULL THEN
    RAISE EXCEPTION 'S02_CHARACTER_APPROVAL_SIGNATURE_FUNCTION_MISSING';
  END IF;

  INSERT INTO auth.users(id)
  VALUES (v_user_one), (v_user_two)
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO gm_s02.bindings(
    room_id, member_id, user_id, approved_sheet, revision, approved_revision
  )
  SELECT
    p.room_id,
    p.id,
    CASE WHEN p.id = v_player_one THEN v_user_one ELSE v_user_two END,
    p.character || jsonb_build_object('s02SkillRanks', '{}'::jsonb),
    4,
    4
  FROM public.dnd_players p
  WHERE p.room_id = v_room_id
    AND p.id IN (v_player_one, v_player_two)
  ON CONFLICT (member_id) DO UPDATE SET
    room_id = EXCLUDED.room_id,
    user_id = EXCLUDED.user_id,
    approved_sheet = EXCLUDED.approved_sheet,
    revision = EXCLUDED.revision,
    approved_revision = EXCLUDED.approved_revision;

  IF (SELECT count(*) FROM gm_s02.bindings
       WHERE room_id = v_room_id AND member_id IN (v_player_one, v_player_two)) <> 2 THEN
    RAISE EXCEPTION 'S02_APPROVAL_FIXTURE_BINDINGS_MISSING';
  END IF;

  -- Currency and legacy display inventory are intentionally excluded from the
  -- approval signature, but real V4 writes still pass their own server guards.
  SELECT character INTO v_before_character
    FROM public.dnd_players
   WHERE id = v_player_one AND room_id = v_room_id;

  v_currency_variant := v_before_character
    || jsonb_build_object('inventory', E'Changed display inventory')
    || jsonb_build_object(
      'inventoryState',
      coalesce(v_before_character->'inventoryState', '{}'::jsonb)
        || jsonb_build_object(
          'currency', jsonb_build_object('cp', 0, 'sp', 0, 'ep', 0, 'gp', 999, 'pp', 0)
        )
    );

  IF gm_s02.character_approval_signature(v_before_character)
       IS DISTINCT FROM gm_s02.character_approval_signature(v_currency_variant) THEN
    RAISE EXCEPTION 'S02_RUNTIME_CURRENCY_OR_LEGACY_INVENTORY_CHANGED_APPROVAL_SIGNATURE';
  END IF;

  INSERT INTO gm_s02.permits(
    id, room_id, member_id, action_id, turn_no, ability, skill, mode,
    expires_at, content_hash, sheet_revision
  ) VALUES (
    v_permit_id, v_room_id, v_player_one, gen_random_uuid(), 1,
    'str', NULL, 'normal', now() + interval '5 minutes',
    repeat('a', 64), 4
  );

  -- A normal game turn may update current HP, temporary HP, XP, conditions,
  -- legacy inventory text, turn economy, story and resource counters.
  UPDATE public.dnd_players
     SET character = character || jsonb_build_object(
       'hp', 7,
       'maxHp', 12,
       'tempHp', 2,
       'classResources', jsonb_build_object('fighter.second_wind', jsonb_build_object('max', 1, 'current', 0)),
       'xp', 75,
       'conditions', jsonb_build_array('poisoned'),
       'backstory', 'Updated campaign memory.',
       'avatarDataUrl', 'data:image/png;base64,synthetic',
       'turnEconomy', jsonb_build_object('turnNumber', 3, 'actionAvailable', false),
       'spellcasting', jsonb_build_object(
         'usedSlots', jsonb_build_object('1', 1),
         'concentration', jsonb_build_object('spell', 'Hex'),
         'sorceryPoints', 1
       ),
       'inventoryState',
         coalesce(character->'inventoryState', '{}'::jsonb)
         || jsonb_build_object(
           'appliedOps', jsonb_build_array('operation-1'),
           'eventLog', jsonb_build_array(jsonb_build_object('type', 'currency')),
           'eventSequence', 1,
           'processedEvents', jsonb_build_array('event-1'),
           'lastExecutionPlan', jsonb_build_object('status', 'applied'),
           'updatedAt', '2026-12-27T00:00:00Z',
           'hitDiceSpent', 1,
           'longevityPotionUses', 1
         )
     )
   WHERE id = v_player_one AND room_id = v_room_id;

  SELECT revision, approved_revision,
         approved_sheet IS NOT NULL AND approved_revision = revision
    INTO v_revision, v_approved_revision, v_approved
    FROM gm_s02.bindings
   WHERE room_id = v_room_id AND member_id = v_player_one;

  IF v_revision <> 4 OR v_approved_revision <> 4 OR NOT v_approved THEN
    RAISE EXCEPTION 'S02_ROUTINE_GAME_STATE_INVALIDATED_APPROVAL: revision %, approved_revision %, approved %',
      v_revision, v_approved_revision, v_approved;
  END IF;

  SELECT revoked_at INTO v_revoked_at
    FROM gm_s02.permits WHERE id = v_permit_id;
  IF v_revoked_at IS NOT NULL THEN
    RAISE EXCEPTION 'S02_ROUTINE_GAME_STATE_REVOKED_VALID_PERMIT';
  END IF;

  -- Player two receives the same kind of runtime-only changes; both players
  -- must retain their current approval after ordinary game-state writes.
  UPDATE public.dnd_players
     SET character = character || jsonb_build_object(
       'hp', 8,
       'tempHp', 1,
       'conditions', jsonb_build_array('frightened'),
       'xp', 50,
       'turnEconomy', jsonb_build_object('turnNumber', 2, 'reactionAvailable', false),
       'personality', 'A new in-character note.'
     )
   WHERE id = v_player_two AND room_id = v_room_id;

  SELECT revision, approved_revision,
         approved_sheet IS NOT NULL AND approved_revision = revision
    INTO v_revision, v_approved_revision, v_approved
    FROM gm_s02.bindings
   WHERE room_id = v_room_id AND member_id = v_player_two;

  IF v_revision <> 4 OR v_approved_revision <> 4 OR NOT v_approved THEN
    RAISE EXCEPTION 'S02_SECOND_PLAYER_RUNTIME_UPDATE_INVALIDATED_APPROVAL';
  END IF;

  -- An actual ability-score/build edit still invalidates the approval and
  -- revokes permits, preserving the original S-02 security boundary.
  UPDATE public.dnd_players
     SET character = jsonb_set(character, '{abilityScores,str}', '12'::jsonb, true)
   WHERE id = v_player_one AND room_id = v_room_id;

  SELECT revision, approved_revision, approved_sheet IS NOT NULL
    INTO v_revision, v_approved_revision, v_approved
    FROM gm_s02.bindings
   WHERE room_id = v_room_id AND member_id = v_player_one;

  IF v_revision <> 5 OR v_approved_revision <> 4 OR NOT v_approved THEN
    RAISE EXCEPTION 'S02_MECHANICAL_ABILITY_EDIT_DID_NOT_MARK_SNAPSHOT_STALE';
  END IF;

  SELECT revoked_at INTO v_revoked_at
    FROM gm_s02.permits WHERE id = v_permit_id;
  IF v_revoked_at IS NULL THEN
    RAISE EXCEPTION 'S02_MECHANICAL_EDIT_DID_NOT_REVOKE_PERMIT';
  END IF;

  -- Re-approve the changed sheet, then change actual inventory/equipment.
  UPDATE gm_s02.bindings
     SET approved_sheet = (
       SELECT character || jsonb_build_object('s02SkillRanks', '{}'::jsonb)
         FROM public.dnd_players
        WHERE id = v_player_one AND room_id = v_room_id
     )
   WHERE room_id = v_room_id AND member_id = v_player_one;

  UPDATE public.dnd_players
     SET character = jsonb_set(
       character,
       '{inventoryState,items}',
       coalesce(character #> '{inventoryState,items}', '[]'::jsonb)
         || jsonb_build_array(jsonb_build_object(
           'instanceId', 'new-approved-item',
           'name', 'Test weapon',
           'quantity', 1,
           'equippedSlot', 'mainHand',
           'snapshot', jsonb_build_object('category', 'weapon')
         )),
       true
     )
   WHERE id = v_player_one AND room_id = v_room_id;

  SELECT revision, approved_revision, approved_sheet IS NOT NULL
    INTO v_revision, v_approved_revision, v_approved
    FROM gm_s02.bindings
   WHERE room_id = v_room_id AND member_id = v_player_one;

  IF v_revision <> 6 OR v_approved_revision <> 5 OR NOT v_approved THEN
    RAISE EXCEPTION 'S02_EQUIPMENT_CHANGE_DID_NOT_MARK_SNAPSHOT_STALE';
  END IF;

  -- Level and ability progression are still approval-sensitive.
  UPDATE public.dnd_players
     SET character = jsonb_set(character, '{level}', '2'::jsonb, true)
   WHERE id = v_player_two AND room_id = v_room_id;

  SELECT revision, approved_revision, approved_sheet IS NOT NULL
    INTO v_revision, v_approved_revision, v_approved
    FROM gm_s02.bindings
   WHERE room_id = v_room_id AND member_id = v_player_two;

  IF v_revision <> 5 OR v_approved_revision <> 4 OR NOT v_approved THEN
    RAISE EXCEPTION 'S02_LEVEL_CHANGE_DID_NOT_MARK_SNAPSHOT_STALE';
  END IF;

  RAISE NOTICE 'PASS: routine game state preserves approvals; ability, level and equipment changes retain a stale snapshot, advance the revision and revoke permits.';
END;
$approval_state$;

ROLLBACK;
