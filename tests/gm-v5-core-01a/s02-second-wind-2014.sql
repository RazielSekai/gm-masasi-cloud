-- D&D 5e 2014 Fighter Second Wind: isolated end-to-end S-02/Combat Owner acceptance.
-- Run after npc-roster.sql and npc-initiative-receipts.sql in disposable PostgreSQL 17.
DO $second_wind$
DECLARE
  v_room uuid := '16000000-0000-4000-8000-000000000001';
  v_gm uuid := '70000000-0000-4000-8000-000000000001';
  v_player_one uuid := '16400000-0000-4000-8000-000000000001';
  v_player_two uuid := '16400000-0000-4000-8000-000000000002';
  v_user_one uuid := '71000000-0000-4000-8000-000000000001';
  v_user_two uuid := '71000000-0000-4000-8000-000000000002';
  v_world uuid;
  v_campaign uuid;
  v_encounter uuid;
  v_revision bigint;
  v_sheet_revision bigint;
  v_turn_id uuid;
  v_roll jsonb;
  v_roll_duplicate jsonb;
  v_apply jsonb;
  v_apply_duplicate jsonb;
  v_apply_replay jsonb;
  v_rest jsonb;
  v_signature_before jsonb;
  v_signature_after jsonb;
  v_resource_remaining integer;
  v_hp integer;
  v_max_hp integer;
  v_expected_healing integer;
  v_expected_healed integer;
  v_receipt_id uuid;
  v_caught boolean;
  v_room_turn integer;
  v_hit_dice_spent integer;
  v_hp_before_rest integer;
  v_rest_id text := 'second-wind-rest-short-001';
  v_long_rest_id text := 'second-wind-rest-long-001';
  v_zero_hp_rest_id text := 'second-wind-rest-zero-hp-001';
  v_rapid_rest_id text := 'second-wind-rest-rapid-001';
  v_eleven_dice_rest_id text := 'second-wind-rest-eleven-dice-001';
  v_typed_dice_rest_id text := 'second-wind-rest-typed-dice-001';
  v_typed_long_rest_id text := 'second-wind-rest-typed-long-001';
BEGIN
  IF to_regprocedure('public.s02_roll_gm_second_wind_v1(text,text)') IS NULL
     OR to_regprocedure('public.gm_v5_apply_s02_second_wind_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)') IS NULL
     OR to_regprocedure('public.s02_apply_class_feature_rest_v1(text,text,text)') IS NULL
     OR to_regclass('gm_s02.class_feature_resources') IS NULL
     OR to_regclass('gm_s02.second_wind_receipts') IS NULL THEN
    RAISE EXCEPTION 'S02_SECOND_WIND_RPC_SURFACE_MISSING';
  END IF;

  SELECT world_id,campaign_id
    INTO v_world,v_campaign
    FROM gm_runtime.room_scopes
   WHERE room_id=v_room;
  SELECT encounter_id,revision
    INTO v_encounter,v_revision
    FROM gm_combat.encounters
   WHERE room_id=v_room AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY created_at DESC LIMIT 1;
  IF v_world IS NULL OR v_campaign IS NULL OR v_encounter IS NULL THEN
    RAISE EXCEPTION 'S02_SECOND_WIND_ACTIVE_FIXTURE_MISSING';
  END IF;

  -- Deterministically make the Fighter the active actor in this disposable fixture.
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(initiative_state,'{current_actor_id}',to_jsonb(v_player_two::text)),
         updated_at=clock_timestamp()
   WHERE encounter_id=v_encounter AND room_id=v_room;
  UPDATE gm_combat.turn_economy
     SET actor_id=v_player_two::text,bonus_action_used=false
   WHERE encounter_id=v_encounter AND room_id=v_room;
  SELECT turn_id INTO v_turn_id
    FROM gm_combat.turn_economy
   WHERE encounter_id=v_encounter AND room_id=v_room AND actor_id=v_player_two::text;
  IF v_turn_id IS NULL THEN RAISE EXCEPTION 'S02_SECOND_WIND_TURN_FIXTURE_MISSING'; END IF;

  SELECT revision INTO v_sheet_revision
    FROM gm_s02.bindings
   WHERE room_id=v_room AND member_id=v_player_two
     AND approved_sheet IS NOT NULL
     AND approved_revision=revision;
  IF v_sheet_revision IS NULL THEN RAISE EXCEPTION 'S02_SECOND_WIND_APPROVED_FIGHTER_MISSING'; END IF;

  -- Give the Fighter missing HP so the test proves an actual persisted heal.
  -- This fixture-only override is normally reserved to Combat Owner.
  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  UPDATE public.dnd_players
     SET character=jsonb_set(
       jsonb_set(
         jsonb_set(
           jsonb_set(coalesce(character,'{}'::jsonb),'{hp}','4'::jsonb,true),
           '{maxHp}','20'::jsonb,true
         ),
         '{hitDie}','10'::jsonb,true
       ),
       '{inventoryState}',
       coalesce(character->'inventoryState','{}'::jsonb) ||
         jsonb_build_object('hitDiceSpent',0),
       true
     ) || jsonb_build_object(
       'abilityScores',
       coalesce(character->'abilityScores','{}'::jsonb) || jsonb_build_object('con',14)
     ) || jsonb_build_object(
       'featChoices',
       jsonb_build_array(jsonb_build_object(
         'featId','feat_phb_2014_durable','featName','Sağlam'
       ))
     )
   WHERE id=v_player_two AND room_id=v_room;
  PERFORM set_config('gm_combat.hp_write_authorized','off',true);
  UPDATE gm_s02.bindings AS binding
     SET approved_sheet=player.character
    FROM public.dnd_players AS player
   WHERE binding.room_id=v_room AND binding.member_id=v_player_two
     AND player.room_id=binding.room_id AND player.id=binding.member_id;
  -- Align the combatant source revision with the approved HP snapshot changed above.
  UPDATE gm_combat.combatant_states AS actor
     SET source_revision=binding.revision
    FROM gm_s02.bindings AS binding
   WHERE actor.room_id=v_room AND actor.encounter_id=v_encounter
     AND actor.actor_id=v_player_two::text
     AND binding.room_id=v_room AND binding.member_id=v_player_two;
  UPDATE gm_combat.combatant_states
     SET hit_points=4,maximum_hit_points=20
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text;

  -- A non-Fighter cannot request this class feature.
  PERFORM set_config('request.jwt.claim.sub',v_user_one::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  v_caught:=false;
  BEGIN
    PERFORM public.s02_roll_gm_second_wind_v1('GME2E16','fixture-invite-16');
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_SECOND_WIND_FIGHTER_REQUIRED';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_SECOND_WIND_NON_FIGHTER_ACCEPTED'; END IF;

  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);

  INSERT INTO gm_s02.class_feature_resources(
    room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,source_revision
  ) VALUES (v_room,v_player_two,'second_wind',1,1,'short_or_long_rest',v_sheet_revision)
  ON CONFLICT (room_id,member_id,feature_key) DO UPDATE
    SET maximum_uses=1,uses_remaining=1,reset_kind='short_or_long_rest',
        source_revision=EXCLUDED.source_revision;

  -- Spending the bonus action blocks the feature before a die receipt is created.
  UPDATE gm_combat.turn_economy SET bonus_action_used=true
   WHERE encounter_id=v_encounter AND room_id=v_room AND actor_id=v_player_two::text;
  v_caught:=false;
  BEGIN
    PERFORM public.s02_roll_gm_second_wind_v1('GME2E16','fixture-invite-16');
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_SECOND_WIND_BONUS_ACTION_ALREADY_USED';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_SECOND_WIND_IGNORED_SPENT_BONUS_ACTION'; END IF;

  UPDATE gm_combat.turn_economy SET bonus_action_used=false
   WHERE encounter_id=v_encounter AND room_id=v_room AND actor_id=v_player_two::text;

  -- An exhausted class-feature balance blocks creation of a new S-02 receipt.
  UPDATE gm_s02.class_feature_resources SET uses_remaining=0
   WHERE room_id=v_room AND member_id=v_player_two AND feature_key='second_wind';
  v_caught:=false;
  BEGIN
    PERFORM public.s02_roll_gm_second_wind_v1('GME2E16','fixture-invite-16');
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_SECOND_WIND_NO_USES_REMAINING';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_SECOND_WIND_IGNORED_EMPTY_RESOURCE'; END IF;

  UPDATE gm_s02.class_feature_resources SET uses_remaining=1
   WHERE room_id=v_room AND member_id=v_player_two AND feature_key='second_wind';

  -- Incapacitated characters and characters at 0 HP cannot use a bonus action.
  UPDATE gm_combat.combatant_states
     SET conditions=jsonb_build_array(jsonb_build_object('condition_id','unconscious'))
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  v_caught:=false;
  BEGIN
    PERFORM public.s02_roll_gm_second_wind_v1('GME2E16','fixture-invite-16');
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_SECOND_WIND_ACTOR_CANNOT_ACT';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_SECOND_WIND_INCAPACITATED_ACTOR_ACCEPTED'; END IF;

  UPDATE gm_combat.combatant_states
     SET conditions='[]'::jsonb,hit_points=0
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  v_caught:=false;
  BEGIN
    PERFORM public.s02_roll_gm_second_wind_v1('GME2E16','fixture-invite-16');
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_SECOND_WIND_ACTOR_CANNOT_ACT';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_SECOND_WIND_ZERO_HP_ACTOR_ACCEPTED'; END IF;

  UPDATE gm_combat.combatant_states
     SET hit_points=4
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text;

  v_roll:=public.s02_roll_gm_second_wind_v1('GME2E16','fixture-invite-16');
  IF v_roll->>'status'<>'ready'
     OR v_roll->'result'->>'roll_kind'<>'class_feature'
     OR v_roll->'result'->>'feature_key'<>'second_wind'
     OR v_roll->'result'->>'die'<>'d10'
     OR (v_roll->'result'->>'roll')::integer NOT BETWEEN 1 AND 10
     OR (v_roll->'result'->>'class_level')::integer<>1
     OR (v_roll->'result'->>'healing_amount')::integer<>
        (v_roll->'result'->>'roll')::integer+1
     OR v_roll->'result'->>'turn_id'<>v_turn_id::text
     OR v_roll->'result'->>'target_actor_id'<>v_player_two::text THEN
    RAISE EXCEPTION 'S02_SECOND_WIND_ROLL_RECEIPT_INVALID: %',v_roll;
  END IF;
  v_receipt_id:=(v_roll->>'receipt_id')::uuid;
  v_expected_healing:=(v_roll->'result'->>'healing_amount')::integer;
  v_expected_healed:=least(v_expected_healing,16);

  -- Retrying the S-02 endpoint returns the exact same die result and receipt.
  v_roll_duplicate:=public.s02_roll_gm_second_wind_v1('GME2E16','fixture-invite-16');
  IF v_roll_duplicate->>'receipt_id'<>v_receipt_id::text
     OR v_roll_duplicate->'result'->>'roll'<>v_roll->'result'->>'roll'
     OR v_roll_duplicate->'result'->>'healing_amount'<>v_roll->'result'->>'healing_amount' THEN
    RAISE EXCEPTION 'S02_SECOND_WIND_ROLL_REPLAY_CHANGED_RESULT: first=% second=%',v_roll,v_roll_duplicate;
  END IF;

  -- Combat Owner verifies the signed receipt, then atomically consumes:
  -- class-feature use + bonus action + authoritative HP healing.
  v_apply:=public.gm_v5_apply_s02_second_wind_receipt_v1(
    v_room,v_world,v_campaign,v_encounter,v_revision,
    v_user_two,v_player_two,
    'a1000000-0000-4000-8000-000000000001',
    'a2000000-0000-4000-8000-000000000001',
    'a3000000-0000-4000-8000-000000000001',
    'second-wind-apply:'||v_receipt_id::text,
    'sha256:'||repeat('d',64),
    v_receipt_id
  );
  IF v_apply->>'status'<>'committed'
     OR v_apply->>'feature_key'<>'second_wind'
     OR (v_apply->>'healing_amount')::integer<>v_expected_healing
     OR (v_apply->>'healed_amount')::integer<>v_expected_healed THEN
    RAISE EXCEPTION 'V5_SECOND_WIND_COMBAT_APPLICATION_FAILED: %',v_apply;
  END IF;

  SELECT hit_points,maximum_hit_points INTO v_hp,v_max_hp
    FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  IF v_hp<>4+v_expected_healed OR v_max_hp<>20 THEN
    RAISE EXCEPTION 'V5_SECOND_WIND_COMBATANT_HP_NOT_HEALED: hp=% max=% expected=%',v_hp,v_max_hp,4+v_expected_healed;
  END IF;
  IF (SELECT (character->>'hp')::integer FROM public.dnd_players WHERE id=v_player_two)<>v_hp THEN
    RAISE EXCEPTION 'V5_SECOND_WIND_PLAYER_CHARACTER_HP_NOT_SYNCED';
  END IF;
  SELECT uses_remaining INTO v_resource_remaining
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room AND member_id=v_player_two AND feature_key='second_wind';
  IF v_resource_remaining<>0 THEN
    RAISE EXCEPTION 'V5_SECOND_WIND_RESOURCE_NOT_CONSUMED: %',v_resource_remaining;
  END IF;
  IF (SELECT character->'classResources'->'fighter.second_wind'->>'current'
        FROM public.dnd_players WHERE id=v_player_two) IS DISTINCT FROM '0'
     OR (SELECT character->'classResources'->'fighter.second_wind'->>'max'
        FROM public.dnd_players WHERE id=v_player_two) IS DISTINCT FROM '1' THEN
    RAISE EXCEPTION 'V5_SECOND_WIND_CHARACTER_RESOURCE_NOT_SYNCED_AFTER_SPEND';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM gm_combat.turn_economy
     WHERE encounter_id=v_encounter AND room_id=v_room
       AND actor_id=v_player_two::text AND bonus_action_used
  ) THEN
    RAISE EXCEPTION 'V5_SECOND_WIND_BONUS_ACTION_NOT_CONSUMED';
  END IF;

  -- The same command is idempotent: neither HP nor the combat revision moves again.
  v_revision:=(SELECT revision FROM gm_combat.encounters WHERE encounter_id=v_encounter);
  v_apply_duplicate:=public.gm_v5_apply_s02_second_wind_receipt_v1(
    v_room,v_world,v_campaign,v_encounter,v_revision,
    v_user_two,v_player_two,
    'a1000000-0000-4000-8000-000000000001',
    'a2000000-0000-4000-8000-000000000001',
    'a3000000-0000-4000-8000-000000000001',
    'second-wind-apply:'||v_receipt_id::text,
    'sha256:'||repeat('d',64),
    v_receipt_id
  );
  IF v_apply_duplicate->>'status'<>'duplicate' THEN
    RAISE EXCEPTION 'V5_SECOND_WIND_APPLY_REPLAY_NOT_DUPLICATE: %',v_apply_duplicate;
  END IF;
  IF (SELECT hit_points FROM gm_combat.combatant_states
       WHERE encounter_id=v_encounter AND actor_id=v_player_two::text)<>v_hp THEN
    RAISE EXCEPTION 'V5_SECOND_WIND_DUPLICATE_HEALED_TWICE';
  END IF;

  -- Reusing an already-applied receipt with a new operation is rejected.
  v_apply_replay:=public.gm_v5_apply_s02_second_wind_receipt_v1(
    v_room,v_world,v_campaign,v_encounter,v_revision,
    v_user_two,v_player_two,
    'a1000000-0000-4000-8000-000000000002',
    'a2000000-0000-4000-8000-000000000002',
    'a3000000-0000-4000-8000-000000000002',
    'second-wind-replay-new-operation:'||v_receipt_id::text,
    'sha256:'||repeat('e',64),
    v_receipt_id
  );
  IF v_apply_replay->>'status'<>'conflict'
     OR v_apply_replay->>'error_code'<>'V5_S02_SECOND_WIND_RECEIPT_ALREADY_APPLIED' THEN
    RAISE EXCEPTION 'V5_SECOND_WIND_NEW_OPERATION_REPLAY_NOT_REJECTED: %',v_apply_replay;
  END IF;

  -- A short rest can replenish the once-per-rest use only after every other
  -- room player has approved and this player has recorded their own application.
  UPDATE gm_combat.encounters SET status='ended',updated_at=clock_timestamp()
   WHERE encounter_id=v_encounter AND room_id=v_room;
  SELECT turn_no INTO v_room_turn FROM public.dnd_rooms WHERE id=v_room;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES
  (v_room,v_room_turn,v_player_one,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','request','id',v_rest_id,'kind','short',
      'requesterId',v_player_one::text
    )::text||']]','party'),
  (v_room,v_room_turn,v_player_two,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','approve','requestId',v_rest_id,
      'playerId',v_player_two::text
    )::text||']]','party'),
  (v_room,v_room_turn,v_player_two,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','applied','requestId',v_rest_id,
      'playerId',v_player_two::text,'hitDiceCount',1
    )::text||']]','party');

  SELECT (character->>'hp')::integer,(character->>'maxHp')::integer
    INTO v_hp_before_rest,v_max_hp
    FROM public.dnd_players WHERE id=v_player_two;
  v_rest:=public.s02_apply_class_feature_rest_v1('GME2E16','fixture-invite-16',v_rest_id);
  IF v_rest->>'status'<>'committed'
     OR v_rest->>'feature_key'<>'second_wind'
     OR v_rest->>'hit_dice_count'<>'1'
     OR jsonb_array_length(v_rest->'hit_dice_rolls')<>1
     OR (SELECT uses_remaining FROM gm_s02.class_feature_resources
          WHERE room_id=v_room AND member_id=v_player_two AND feature_key='second_wind')<>1
     OR (SELECT last_rest_request_id FROM gm_s02.class_feature_resources
          WHERE room_id=v_room AND member_id=v_player_two AND feature_key='second_wind')<>v_rest_id THEN
    RAISE EXCEPTION 'S02_SECOND_WIND_SHORT_REST_RESET_FAILED: %',v_rest;
  END IF;

  IF (v_rest->'hit_dice_rolls'->0->>'durable')::boolean IS NOT TRUE
     OR (v_rest->'hit_dice_rolls'->0->>'healing')::integer
        <> greatest(4,(v_rest->'hit_dice_rolls'->0->>'roll')::integer+2) THEN
    RAISE EXCEPTION 'S02_DURABLE_HIT_DIE_MINIMUM_FAILED: %',v_rest->'hit_dice_rolls';
  END IF;

  SELECT (character->>'hp')::integer,
         (character->'inventoryState'->>'hitDiceSpent')::integer
    INTO v_hp,v_hit_dice_spent
    FROM public.dnd_players WHERE id=v_player_two;
  v_expected_healed := least(
    v_max_hp,
    v_hp_before_rest + (v_rest->'hit_dice_rolls'->0->>'healing')::integer
  );
  IF v_hp<>v_expected_healed OR v_hit_dice_spent<>1 THEN
    RAISE EXCEPTION 'S02_HIT_DIE_SHORT_REST_NOT_COMMITTED: hp=% expected=% before=% spent=%',
      v_hp,v_expected_healed,v_hp_before_rest,v_hit_dice_spent;
  END IF;
  IF (SELECT character->'classResources'->'fighter.second_wind'->>'current'
        FROM public.dnd_players WHERE id=v_player_two) IS DISTINCT FROM '1'
     OR (SELECT character->'classResources'->'fighter.second_wind'->>'max'
        FROM public.dnd_players WHERE id=v_player_two) IS DISTINCT FROM '1' THEN
    RAISE EXCEPTION 'V5_SECOND_WIND_CHARACTER_RESOURCE_NOT_SYNCED_AFTER_REST';
  END IF;

  v_rest:=public.s02_apply_class_feature_rest_v1('GME2E16','fixture-invite-16',v_rest_id);
  IF v_rest->>'status'<>'duplicate' THEN
    RAISE EXCEPTION 'S02_HIT_DIE_REST_DUPLICATE_NOT_IDEMPOTENT: %',v_rest;
  END IF;
  IF (SELECT uses_remaining FROM gm_s02.class_feature_resources
       WHERE room_id=v_room AND member_id=v_player_two AND feature_key='second_wind')<>1 THEN
    RAISE EXCEPTION 'S02_SECOND_WIND_REST_REPLAY_CHANGED_RESOURCE';
  END IF;
  IF (SELECT (character->'inventoryState'->>'hitDiceSpent')::integer
        FROM public.dnd_players WHERE id=v_player_two)<>1 THEN
    RAISE EXCEPTION 'S02_HIT_DIE_REST_REPLAY_SPENT_AN_EXTRA_DIE';
  END IF;

  -- A character who starts a long rest at 0 HP cannot receive its benefits.
  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  UPDATE public.dnd_players SET character=jsonb_set(character,'{hp}','0'::jsonb,true)
   WHERE id=v_player_two AND room_id=v_room;
  PERFORM set_config('gm_combat.hp_write_authorized','off',true);
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES
  (v_room,v_room_turn,v_player_one,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','request','id',v_zero_hp_rest_id,'kind','long',
      'requesterId',v_player_one::text
    )::text||']]','party'),
  (v_room,v_room_turn,v_player_two,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','approve','requestId',v_zero_hp_rest_id,
      'playerId',v_player_two::text
    )::text||']]','party'),
  (v_room,v_room_turn,v_player_two,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','applied','requestId',v_zero_hp_rest_id,
      'playerId',v_player_two::text,'hitDiceCount',0
    )::text||']]','party');
  v_caught:=false;
  BEGIN
    PERFORM public.s02_apply_class_feature_rest_v1('GME2E16','fixture-invite-16',v_zero_hp_rest_id);
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_LONG_REST_REQUIRES_ONE_HIT_POINT';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught OR
     (SELECT (character->>'hp')::integer FROM public.dnd_players WHERE id=v_player_two)<>0 THEN
    RAISE EXCEPTION 'S02_LONG_REST_ZERO_HP_GUARD_FAILED';
  END IF;

  -- Restore this fixture to positive HP; the rejected rest consumed nothing.
  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  UPDATE public.dnd_players SET character=jsonb_set(character,'{hp}','4'::jsonb,true)
   WHERE id=v_player_two AND room_id=v_room;
  PERFORM set_config('gm_combat.hp_write_authorized','off',true);

  -- Long rest restores HP and the selected one of the spent Hit Dice.
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES
  (v_room,v_room_turn,v_player_one,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','request','id',v_long_rest_id,'kind','long',
      'requesterId',v_player_one::text
    )::text||']]','party'),
  (v_room,v_room_turn,v_player_two,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','approve','requestId',v_long_rest_id,
      'playerId',v_player_two::text
    )::text||']]','party'),
  (v_room,v_room_turn,v_player_two,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','applied','requestId',v_long_rest_id,
      'playerId',v_player_two::text,'hitDiceCount',1
    )::text||']]','party');
  v_rest:=public.s02_apply_class_feature_rest_v1('GME2E16','fixture-invite-16',v_long_rest_id);
  SELECT (character->>'hp')::integer,
         (character->'inventoryState'->>'hitDiceSpent')::integer
    INTO v_hp,v_hit_dice_spent
    FROM public.dnd_players WHERE id=v_player_two;
  IF v_rest->>'status'<>'committed'
     OR v_rest->>'rest_kind'<>'long'
     OR v_hp<>20 OR v_hit_dice_spent<>0 THEN
    RAISE EXCEPTION 'S02_LONG_REST_HP_OR_HIT_DICE_RECOVERY_FAILED: result=% hp=% spent=%',
      v_rest,v_hp,v_hit_dice_spent;
  END IF;

  -- The server-owned rest timestamp must not invalidate character approval.
  IF NOT EXISTS(
    SELECT 1 FROM gm_s02.bindings
     WHERE room_id=v_room AND member_id=v_player_two
       AND approved_sheet IS NOT NULL AND approved_revision=revision
  ) THEN
    RAISE EXCEPTION 'S02_REST_TIMESTAMP_INVALIDATED_CHARACTER_APPROVAL';
  END IF;

  -- A normal character write cannot backdate the server-owned rest clock.
  UPDATE public.dnd_players
     SET character=jsonb_set(
       character,
       '{restLog,lastLongRestAt}',
       to_jsonb('2000-01-01T00:00:00.000Z'::text),
       true
     )
   WHERE id=v_player_two AND room_id=v_room;
  IF (SELECT character->'restLog'->>'lastLongRestAt'
        FROM public.dnd_players WHERE id=v_player_two)='2000-01-01T00:00:00.000Z'
     OR NOT EXISTS(
       SELECT 1 FROM gm_s02.bindings
        WHERE room_id=v_room AND member_id=v_player_two
          AND approved_revision=revision
     ) THEN
    RAISE EXCEPTION 'S02_REST_CLOCK_CLIENT_TAMPERING_WAS_NOT_BLOCKED';
  END IF;

  -- A separate long-rest request inside 24 hours cannot grant a second benefit.
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES
  (v_room,v_room_turn,v_player_one,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','request','id',v_rapid_rest_id,'kind','long',
      'requesterId',v_player_one::text
    )::text||']]','party'),
  (v_room,v_room_turn,v_player_two,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','approve','requestId',v_rapid_rest_id,
      'playerId',v_player_two::text
    )::text||']]','party'),
  (v_room,v_room_turn,v_player_two,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','applied','requestId',v_rapid_rest_id,
      'playerId',v_player_two::text,'hitDiceCount',0
    )::text||']]','party');
  v_caught:=false;
  BEGIN
    PERFORM public.s02_apply_class_feature_rest_v1('GME2E16','fixture-invite-16',v_rapid_rest_id);
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_LONG_REST_24_HOUR_LIMIT';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught OR
     (SELECT (character->>'hp')::integer FROM public.dnd_players WHERE id=v_player_two)<>20 THEN
    RAISE EXCEPTION 'S02_LONG_REST_24_HOUR_LIMIT_FAILED';
  END IF;

  -- At level 20 the character may spend eleven Hit Dice in one short rest.
  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  UPDATE public.dnd_players
     SET character=jsonb_set(
       jsonb_set(
         jsonb_set(coalesce(character,'{}'::jsonb),'{level}','20'::jsonb,true),
         '{hp}','4'::jsonb,true
       ),
       '{maxHp}','200'::jsonb,true
     )
   WHERE id=v_player_two AND room_id=v_room;
  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),
       '{inventoryState}',
       coalesce(character->'inventoryState','{}'::jsonb) ||
         jsonb_build_object('hitDiceSpent',0),
       true
     )
   WHERE id=v_player_two AND room_id=v_room;
  PERFORM set_config('gm_combat.hp_write_authorized','off',true);
  UPDATE gm_s02.bindings AS binding
     SET approved_sheet=player.character
    FROM public.dnd_players AS player
   WHERE binding.room_id=v_room AND binding.member_id=v_player_two
     AND player.room_id=binding.room_id AND player.id=binding.member_id;

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES
  (v_room,v_room_turn,v_player_one,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','request','id',v_eleven_dice_rest_id,'kind','short',
      'requesterId',v_player_one::text
    )::text||']]','party'),
  (v_room,v_room_turn,v_player_two,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','approve','requestId',v_eleven_dice_rest_id,
      'playerId',v_player_two::text
    )::text||']]','party'),
  (v_room,v_room_turn,v_player_two,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','applied','requestId',v_eleven_dice_rest_id,
      'playerId',v_player_two::text,'hitDiceCount',11
    )::text||']]','party');
  v_rest:=public.s02_apply_class_feature_rest_v1('GME2E16','fixture-invite-16',v_eleven_dice_rest_id);
  SELECT (character->'inventoryState'->>'hitDiceSpent')::integer
    INTO v_hit_dice_spent
    FROM public.dnd_players WHERE id=v_player_two;
  IF v_rest->>'status'<>'committed'
     OR v_rest->>'hit_dice_count'<>'11'
     OR jsonb_array_length(v_rest->'hit_dice_rolls')<>11
     OR v_hit_dice_spent<>11 THEN
    RAISE EXCEPTION 'S02_LEVEL_20_MUST_SPEND_ELEVEN_HIT_DICE: result=% spent=%',v_rest,v_hit_dice_spent;
  END IF;
  -- A multiclass character keeps d10 and d8 Hit Dice in independent pools.
  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  UPDATE public.dnd_players
     SET character=jsonb_set(
       jsonb_set(
         coalesce(character,'{}'::jsonb),
         '{hitDice}',
         '{"d10":2,"d8":18}'::jsonb,
         true
       ),
       '{hp}','4'::jsonb,true
     )
   WHERE id=v_player_two AND room_id=v_room;
  UPDATE public.dnd_players
     SET character=jsonb_set(
       jsonb_set(
         coalesce(character,'{}'::jsonb),
         '{hitDiceSpent}',
         '{"d10":1,"d8":2}'::jsonb,
         true
       ),
       '{inventoryState}',
       coalesce(character->'inventoryState','{}'::jsonb) ||
         jsonb_build_object('hitDiceSpent','{"d10":1,"d8":2}'::jsonb),
       true
     )
   WHERE id=v_player_two AND room_id=v_room;
  PERFORM set_config('gm_combat.hp_write_authorized','off',true);
  -- This fixture emulates GM approval of the newly assigned d10/d8 pools.
  UPDATE gm_s02.bindings AS binding
     SET approved_sheet=player.character,
         approved_revision=binding.revision
    FROM public.dnd_players AS player
   WHERE binding.room_id=v_room AND binding.member_id=v_player_two
     AND player.id=v_player_two AND player.room_id=v_room;

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES
  (v_room,v_room_turn,v_player_one,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','request','id',v_typed_dice_rest_id,'kind','short',
      'requesterId',v_player_one::text
    )::text||']]','party'),
  (v_room,v_room_turn,v_player_two,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','approve','requestId',v_typed_dice_rest_id,
      'playerId',v_player_two::text
    )::text||']]','party'),
  (v_room,v_room_turn,v_player_two,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','applied','requestId',v_typed_dice_rest_id,
      'playerId',v_player_two::text,
      'hitDiceToSpend',jsonb_build_object('d10',1,'d8',1)
    )::text||']]','party');
  v_rest:=public.s02_apply_class_feature_rest_v1('GME2E16','fixture-invite-16',v_typed_dice_rest_id);
  IF v_rest->>'status'<>'committed'
     OR v_rest->>'hit_dice_count'<>'2'
     OR jsonb_array_length(v_rest->'hit_dice_rolls')<>2
     OR NOT EXISTS (
       SELECT 1 FROM jsonb_array_elements(v_rest->'hit_dice_rolls') roll
        WHERE roll->>'die'='d10'
     )
     OR NOT EXISTS (
       SELECT 1 FROM jsonb_array_elements(v_rest->'hit_dice_rolls') roll
        WHERE roll->>'die'='d8'
     )
     OR (SELECT character->'hitDiceSpent'->>'d10'
           FROM public.dnd_players WHERE id=v_player_two)<>'2'
     OR (SELECT character->'hitDiceSpent'->>'d8'
           FROM public.dnd_players WHERE id=v_player_two)<>'3'
     OR (SELECT character->'inventoryState'->'hitDiceSpent'->>'d10'
           FROM public.dnd_players WHERE id=v_player_two)<>'2'
     OR (SELECT character->'inventoryState'->'hitDiceSpent'->>'d8'
           FROM public.dnd_players WHERE id=v_player_two)<>'3' THEN
    RAISE EXCEPTION 'S02_MULTICLASS_HIT_DICE_POOLS_NOT_INDEPENDENT: %',v_rest;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM gm_s02.bindings
     WHERE room_id=v_room AND member_id=v_player_two
       AND approved_sheet IS NOT NULL AND approved_revision=revision
  ) THEN
    RAISE EXCEPTION 'S02_HIT_DICE_BALANCE_INVALIDATED_GM_APPROVAL';
  END IF;

  -- Long rest recovers selected dice by their original die size, within half
  -- of the character's total Hit Dice pool, and the same request is idempotent.
  PERFORM set_config('gm_s02.rest_log_authorized','on',true);
  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),
       '{restLog,lastLongRestAt}',
       to_jsonb('2000-01-01T00:00:00.000Z'::text),
       true
     )
   WHERE id=v_player_two AND room_id=v_room;
  PERFORM set_config('gm_s02.rest_log_authorized','off',true);

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES
  (v_room,v_room_turn,v_player_one,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','request','id',v_typed_long_rest_id,'kind','long',
      'requesterId',v_player_one::text
    )::text||']]','party'),
  (v_room,v_room_turn,v_player_two,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','approve','requestId',v_typed_long_rest_id,
      'playerId',v_player_two::text
    )::text||']]','party'),
  (v_room,v_room_turn,v_player_two,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','applied','requestId',v_typed_long_rest_id,
      'playerId',v_player_two::text,
      'hitDiceToRecover',jsonb_build_object('d10',1,'d8',1)
    )::text||']]','party');
  SELECT gm_s02.character_approval_signature(character)
    INTO v_signature_before
    FROM public.dnd_players WHERE id=v_player_two;
  v_rest:=public.s02_apply_class_feature_rest_v1('GME2E16','fixture-invite-16',v_typed_long_rest_id);
  IF v_rest->>'status'<>'committed'
     OR v_rest->>'rest_kind'<>'long'
     OR v_rest->>'hit_dice_count'<>'2'
     OR (SELECT (character->>'hp')::integer FROM public.dnd_players WHERE id=v_player_two)<>200
     OR (SELECT character->'hitDiceSpent'->>'d10' FROM public.dnd_players WHERE id=v_player_two)<>'1'
     OR (SELECT character->'hitDiceSpent'->>'d8' FROM public.dnd_players WHERE id=v_player_two)<>'2'
     OR (SELECT character->'inventoryState'->'hitDiceSpent'->>'d10' FROM public.dnd_players WHERE id=v_player_two)<>'1'
     OR (SELECT character->'inventoryState'->'hitDiceSpent'->>'d8' FROM public.dnd_players WHERE id=v_player_two)<>'2' THEN
    RAISE EXCEPTION 'S02_MULTICLASS_LONG_REST_DICE_RECOVERY_FAILED: %',v_rest;
  END IF;

  SELECT gm_s02.character_approval_signature(character)
    INTO v_signature_after
    FROM public.dnd_players WHERE id=v_player_two;
  IF v_signature_after IS DISTINCT FROM v_signature_before THEN
    RAISE EXCEPTION 'S02_TYPED_LONG_REST_CHANGED_APPROVAL_SIGNATURE: before=% after=%',
      v_signature_before,v_signature_after;
  END IF;
  IF NOT EXISTS(
    SELECT 1 FROM gm_s02.bindings
     WHERE room_id=v_room AND member_id=v_player_two
       AND approved_sheet IS NOT NULL AND approved_revision=revision
  ) THEN
    RAISE EXCEPTION 'S02_TYPED_LONG_REST_INVALIDATED_GM_APPROVAL';
  END IF;

  -- Duplicate replay must return the first commit without requiring a fresh
  -- sheet approval and without spending or recovering another Hit Die.
  v_rest:=public.s02_apply_class_feature_rest_v1('GME2E16','fixture-invite-16',v_typed_long_rest_id);
  IF v_rest->>'status'<>'duplicate'
     OR (SELECT character->'hitDiceSpent'->>'d10' FROM public.dnd_players WHERE id=v_player_two)<>'1'
     OR (SELECT character->'hitDiceSpent'->>'d8' FROM public.dnd_players WHERE id=v_player_two)<>'2' THEN
    RAISE EXCEPTION 'S02_MULTICLASS_LONG_REST_REPLAY_RECOVERED_EXTRA_DICE: %',v_rest;
  END IF;

END;
$second_wind$;
