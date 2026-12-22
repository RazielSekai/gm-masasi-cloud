-- S-01 Stage 2 acceptance Canary
-- Run ONLY after every participant has switched to the same SHA-verified standalone HTML and Stage 2 cutover has been applied.
-- Uses disposable room BDFC71. If the room is missing or nonempty, aborts before writes.
-- The final deliberate exception rolls back every temporary mutation.

DO $$
DECLARE
  v_code constant text := 'BDFC71';
  v_room public.dnd_rooms%ROWTYPE;
  v_player jsonb;
  v_gm jsonb;
  v_bad_key_rejected boolean := false;
  v_private_marker text := 'S01_STAGE2_PRIVATE_NPC_BDFC71';
  v_personal_marker text := 'S01_STAGE2_PERSONAL_QUEST_BDFC71';
  v_party_marker text := 'S01_STAGE2_PARTY_QUEST_BDFC71';
  v_hidden_actor text := 'S01_STAGE2_UNAWARE_ENEMY_BDFC71';
  v_visible_actor text := 'S01_STAGE2_AWARE_ENEMY_BDFC71';
  v_no_gm_memory boolean;
  v_private_absent boolean;
  v_personal_absent boolean;
  v_party_present boolean;
  v_unaware_absent boolean;
  v_aware_present boolean;
  v_roll_absent boolean;
  v_modifier_absent boolean;
  v_gm_memory_present boolean;
BEGIN
  SELECT * INTO v_room
  FROM public.dnd_rooms
  WHERE room_code = upper(v_code)
  FOR UPDATE;

  IF NOT FOUND THEN RAISE EXCEPTION 'TEST_ROOM_NOT_FOUND'; END IF;
  IF COALESCE(v_room.gm_memory, '{}'::jsonb) <> '{}'::jsonb THEN
    RAISE EXCEPTION 'TEST_ROOM_MEMORY_NOT_EMPTY; refusing temporary write';
  END IF;

  UPDATE public.dnd_rooms
  SET gm_memory = jsonb_build_object(
    'version', 1,
    'revision', 7,
    'game_time_seconds', 12345,
    'npcs', jsonb_build_array(jsonb_build_object(
      'id', 'npc:private-test',
      'name', 'Private Canary NPC',
      'facts', jsonb_build_array(v_private_marker),
      'details', v_private_marker,
      'status', v_private_marker
    )),
    'quests', jsonb_build_array(
      jsonb_build_object(
        'id', 'quest:public-test', 'title', v_party_marker,
        'description', 'Public party test', 'scope', 'party',
        'status', 'in_progress', 'participant_player_ids', jsonb_build_array('member-a'),
        'steps', '[]'::jsonb, 'rewards', '{}'::jsonb
      ),
      jsonb_build_object(
        'id', 'quest:personal-test', 'title', v_personal_marker,
        'description', v_personal_marker, 'scope', 'personal',
        'status', 'in_progress', 'owner_player_id', 'other-member',
        'steps', '[]'::jsonb, 'rewards', '{}'::jsonb
      )
    ),
    'combat', jsonb_build_object(
      'active', true, 'round', 1, 'turnIndex', 0, 'turnId', 'canary-turn',
      'currentActorId', 'player:canary',
      'order', jsonb_build_array(
        jsonb_build_object(
          'actorId', 'player:canary', 'actorName', 'Canary Player',
          'actorType', 'player', 'initiativeRoll', 12,
          'initiativeModifier', 2, 'initiativeTotal', 14, 'awareOfParty', true
        ),
        jsonb_build_object(
          'actorId', 'npc:unaware', 'actorName', v_hidden_actor,
          'actorType', 'npc', 'initiativeRoll', 19,
          'initiativeModifier', 5, 'initiativeTotal', 24,
          'awareOfParty', false, 'hostileToParty', true
        ),
        jsonb_build_object(
          'actorId', 'npc:aware', 'actorName', v_visible_actor,
          'actorType', 'npc', 'initiativeRoll', 10,
          'initiativeModifier', 1, 'initiativeTotal', 11,
          'awareOfParty', true, 'hostileToParty', true
        )
      )
    )
  )
  WHERE id = v_room.id;

  -- Verify the old RPC name is now a safe alias.
  v_player := public.dnd_get_snapshot(v_code, v_room.invite_key);
  v_gm := public.dnd_get_gm_memory_v1(v_code, v_room.gm_key);

  v_no_gm_memory := (v_player #> '{room,gm_memory}') IS NULL;
  v_private_absent := position(v_private_marker in v_player::text) = 0;
  v_personal_absent := position(v_personal_marker in v_player::text) = 0;
  v_party_present := position(v_party_marker in v_player::text) > 0;
  v_unaware_absent := position(v_hidden_actor in v_player::text) = 0;
  v_aware_present := position(v_visible_actor in v_player::text) > 0;
  v_roll_absent := (v_player #> '{room,public_state,combat,order,0,initiativeRoll}') IS NULL;
  v_modifier_absent := (v_player #> '{room,public_state,combat,order,0,initiativeModifier}') IS NULL;
  v_gm_memory_present := position(v_private_marker in COALESCE(v_gm->'gm_memory', '{}'::jsonb)::text) > 0;

  BEGIN
    PERFORM public.dnd_get_gm_memory_v1(v_code, 'INVALID_STAGE2_GM_KEY');
    v_bad_key_rejected := false;
  EXCEPTION WHEN OTHERS THEN
    v_bad_key_rejected := true;
  END;

  IF NOT (v_no_gm_memory AND v_private_absent AND v_personal_absent
          AND v_party_present AND v_unaware_absent AND v_aware_present
          AND v_roll_absent AND v_modifier_absent AND v_gm_memory_present
          AND v_bad_key_rejected) THEN
    RAISE EXCEPTION 'S01_STAGE2_ASSERTION_FAILED: no_gm_memory=%, private_absent=%, personal_absent=%, party_present=%, unaware_absent=%, aware_present=%, initiative_roll_absent=%, initiative_modifier_absent=%, gm_memory_present=%, invalid_key_rejected=%',
      v_no_gm_memory, v_private_absent, v_personal_absent, v_party_present,
      v_unaware_absent, v_aware_present, v_roll_absent, v_modifier_absent,
      v_gm_memory_present, v_bad_key_rejected;
  END IF;

  RAISE EXCEPTION 'S01_STAGE2_TEST_OK - FULL ROLLBACK: legacy_snapshot_private_data_absent=%, party_quest_present=%, unaware_enemy_absent=%, aware_enemy_present=%, initiative_details_hidden=%, gm_full_memory_preserved=%, invalid_gm_key_rejected=%',
    v_no_gm_memory AND v_private_absent AND v_personal_absent,
    v_party_present, v_unaware_absent, v_aware_present,
    v_roll_absent AND v_modifier_absent, v_gm_memory_present, v_bad_key_rejected;
END $$;
