-- D&D 5e 2014 Fighter Action Surge: resource, once-per-turn lock,
-- turn reset, second-action owner consumption, and private receipt ACL.
BEGIN;

DO $fighter_action_surge$
DECLARE
  v_room uuid := '16000000-0000-4000-8000-000000000001';
  v_player_one uuid := '16400000-0000-4000-8000-000000000001';
  v_player_two uuid := '16400000-0000-4000-8000-000000000002';
  v_user_one uuid := '71000000-0000-4000-8000-000000000001';
  v_user_two uuid := '71000000-0000-4000-8000-000000000002';
  v_gm uuid := '70000000-0000-4000-8000-000000000001';
  v_world uuid;
  v_campaign uuid;
  v_character jsonb;
  v_display_name text;
  v_encounter uuid;
  v_encounter_revision bigint;
  v_sheet_revision bigint;
  v_turn_id uuid;
  v_turn_revision bigint;
  v_new_turn_id uuid;
  v_result jsonb;
  v_duplicate jsonb;
  v_second_use jsonb;
  v_dodge jsonb;
  v_action_used boolean;
  v_surge_available boolean;
  v_surge_used boolean;
  v_maximum integer;
  v_remaining integer;
  v_indomitable_maximum integer;
  v_indomitable_remaining integer;
  v_caught boolean;
  v_room_turn integer;
  v_rest_result jsonb;
  v_fixture_rest_log jsonb;
BEGIN
  IF to_regprocedure('public.s02_fighter_action_surge_v1(text,text,uuid,bigint,bigint)') IS NULL
     OR to_regprocedure('public.s02_dodge_action_v1(text,text,uuid,bigint,bigint)') IS NULL
     OR to_regclass('gm_s02.fighter_action_surge_receipts_2014') IS NULL
     OR NOT EXISTS (
       SELECT 1 FROM information_schema.columns
        WHERE table_schema='gm_combat' AND table_name='turn_economy'
          AND column_name='fighter_action_surge_available'
     ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_RPC_OR_SCHEMA_MISSING';
  END IF;

  IF gm_s02.fighter_action_surge_uses_2014(1)<>0
     OR gm_s02.fighter_action_surge_uses_2014(2)<>1
     OR gm_s02.fighter_action_surge_uses_2014(16)<>1
     OR gm_s02.fighter_action_surge_uses_2014(17)<>2
     OR gm_s02.fighter_action_surge_uses_2014(20)<>2
     OR gm_s02.fighter_action_surge_level_2014(
       jsonb_build_object('class','Fighter','level',2))<>2
     OR gm_s02.fighter_action_surge_level_2014(
       jsonb_build_object('class','Rogue','level',20))<>0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_LEVEL_OR_USE_TABLE_INVALID';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
     WHERE conrelid='gm_s02.class_feature_resources'::regclass
       AND conname='class_feature_resources_feature_key_check'
       AND pg_get_constraintdef(oid) LIKE '%monk_ki%'
       AND pg_get_constraintdef(oid) LIKE '%fighter_action_surge%'
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_REMOVED_EXISTING_RESOURCE_KEYS';
  END IF;

  IF NOT has_function_privilege('authenticated',
       'public.s02_fighter_action_surge_v1(text,text,uuid,bigint,bigint)','EXECUTE')
     OR has_function_privilege('anon',
       'public.s02_fighter_action_surge_v1(text,text,uuid,bigint,bigint)','EXECUTE')
     OR has_table_privilege('authenticated',
       'gm_s02.fighter_action_surge_receipts_2014','SELECT') THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_ACL_INVALID';
  END IF;

  -- This slice creates its own rollback-only encounter. Earlier CORE-01A
  -- tests clean up their synthetic encounters, so no active combat is assumed.
  SELECT world_id,campaign_id INTO v_world,v_campaign
    FROM gm_runtime.room_scopes WHERE room_id=v_room;
  IF v_world IS NULL OR v_campaign IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_ROOM_SCOPE_MISSING';
  END IF;

  -- Use a test-only approved S-02 sheet for feature-level gating. Do not
  -- mutate the player's persistent Hit Dice projection just to model level 17.
  UPDATE gm_s02.bindings
     SET revision=revision+1,approved_revision=revision+1,
         approved_sheet=(coalesce(approved_sheet,'{}'::jsonb)-'classLevels')
           ||jsonb_build_object('class','Fighter','level',17)
   WHERE room_id=v_room AND member_id=v_player_two AND user_id=v_user_two
   RETURNING revision,approved_sheet INTO v_sheet_revision,v_character;
  IF v_sheet_revision IS NULL OR v_character IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_APPROVED_SHEET_MISSING';
  END IF;
  SELECT display_name INTO v_display_name
    FROM public.dnd_players
   WHERE id=v_player_two AND room_id=v_room AND role='player';
  IF v_display_name IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_PLAYER_FIXTURE_MISSING';
  END IF;

  UPDATE gm_combat.encounters
     SET status='ended',updated_at=clock_timestamp()
   WHERE room_id=v_room AND status IN ('collecting_initiative','active','paused');

  v_encounter:=gen_random_uuid();
  INSERT INTO gm_combat.encounters(
    encounter_id,room_id,world_id,campaign_id,status,revision,
    roster_snapshot,created_by,initiative_state
  ) VALUES (
    v_encounter,v_room,v_world,v_campaign,'active',1,
    jsonb_build_object('players',jsonb_build_array(
      jsonb_build_object('actor_id',v_player_two::text)),'npcs','[]'::jsonb),
    v_gm,
    jsonb_build_object(
      'status','active','round',2,'turn_index',0,
      'current_actor_id',v_player_two::text,
      'order',jsonb_build_array(jsonb_build_object(
        'actor_id',v_player_two::text,'actor_type','player',
        'display_name',coalesce(v_display_name,'Fighter Test Player'),
        'initiative_roll',12,'initiative_modifier',0,'initiative_total',12
      ))
    )
  ) RETURNING revision INTO v_encounter_revision;

  INSERT INTO gm_combat.combatant_states(
    room_id,encounter_id,actor_id,actor_type,display_name,
    hit_points,maximum_hit_points,temporary_hit_points,armor_class,
    ability_scores,conditions,source_revision,state_revision,
    sheet_snapshot,resource_snapshot
  ) VALUES (
    v_room,v_encounter,v_player_two::text,'player',
    coalesce(v_display_name,'Fighter Test Player'),20,20,0,16,
    v_character->'abilityScores','[]'::jsonb,v_sheet_revision,1,
    v_character,jsonb_build_object('spellcasting','{}'::jsonb,
      'inventoryState',v_character->'inventoryState')
  );

  SELECT turn_id INTO v_turn_id
    FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter
     AND actor_id=v_player_two::text;
  IF v_turn_id IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_TURN_FIXTURE_MISSING';
  END IF;

  UPDATE gm_combat.turn_economy
     SET actor_id=v_player_two::text,action_used=true,
         attack_action_attacks_total=1,attack_action_attacks_remaining=0,
         attack_action_weapon_instance_ids=ARRAY[]::text[],
         fighter_action_surge_available=false,fighter_action_surge_used=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter
   RETURNING revision INTO v_turn_revision;

  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);

  v_result:=public.s02_fighter_action_surge_v1(
    'GME2E16','fixture-invite-16',
    'f1700000-0000-4000-8000-000000000001',
    v_encounter_revision,v_turn_revision
  );
  IF v_result->>'status'<>'committed'
     OR (v_result->>'maximum_uses')::integer<>2
     OR (v_result->>'uses_remaining')::integer<>1
     OR v_result->>'action_surge_available'<>'true' THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_DID_NOT_COMMIT: %',v_result;
  END IF;

  SELECT action_used,fighter_action_surge_available,fighter_action_surge_used,revision
    INTO v_action_used,v_surge_available,v_surge_used,v_turn_revision
    FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter;
  IF NOT v_action_used OR NOT v_surge_available OR NOT v_surge_used THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_RESET_OR_FAILED_TO_GRANT_SEPARATE_ACTION';
  END IF;

  SELECT maximum_uses,uses_remaining
    INTO v_maximum,v_remaining
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room AND member_id=v_player_two
     AND feature_key='fighter_action_surge';
  IF v_maximum<>2 OR v_remaining<>1 THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_RESOURCE_NOT_SPENT_AT_LEVEL_17';
  END IF;

  v_duplicate:=public.s02_fighter_action_surge_v1(
    'GME2E16','fixture-invite-16',
    'f1700000-0000-4000-8000-000000000001',
    v_encounter_revision,v_turn_revision-1
  );
  IF v_duplicate->>'status'<>'duplicate' THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_REPLAY_NOT_IDEMPOTENT: %',v_duplicate;
  END IF;

  v_second_use:=public.s02_fighter_action_surge_v1(
    'GME2E16','fixture-invite-16',
    'f1700000-0000-4000-8000-000000000002',
    v_encounter_revision,v_turn_revision
  );
  IF v_second_use->>'error_code'<>'S02_FIGHTER_ACTION_SURGE_ALREADY_USED_THIS_TURN' THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_ALLOWED_SECOND_ACTIVATION_IN_TURN: %',v_second_use;
  END IF;

  -- Dodge is a full second action owner: it may spend the token after the
  -- normal action, and the owner consumes the token atomically with Dodge.
  v_dodge:=public.s02_dodge_action_v1(
    'GME2E16','fixture-invite-16',
    'd0d00000-0000-4000-8000-000000000001',
    v_encounter_revision,v_turn_revision
  );
  IF v_dodge->>'status'<>'committed' THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_DODGE_SECOND_ACTION_FAILED: %',v_dodge;
  END IF;

  SELECT action_used,fighter_action_surge_available,fighter_action_surge_used
    INTO v_action_used,v_surge_available,v_surge_used
    FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter;
  IF NOT v_action_used OR v_surge_available OR NOT v_surge_used THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_DODGE_DID_NOT_CONSUME_EXTRA_ACTION';
  END IF;

  -- The server action/receipt owners must all read the same extra-action token.
  IF position('fighter_action_surge_available' IN pg_get_functiondef(
       'public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure))=0
     OR position('fighter_action_surge_available' IN pg_get_functiondef(
       'gm_combat.consume_attack_action_before_receipt_apply_v1()'::regprocedure))=0
     OR position('fighter_action_surge_available' IN pg_get_functiondef(
       'public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb)'::regprocedure))=0
     OR position('fighter_action_surge_available' IN pg_get_functiondef(
       'public.s02_roll_gm_spell_attack_v1(text,text,integer)'::regprocedure))=0
     OR position('fighter_action_surge_available' IN pg_get_functiondef(
       'public.s02_dodge_action_v1(text,text,uuid,bigint,bigint)'::regprocedure))=0
     OR position('fighter_action_surge' IN pg_get_functiondef(
       'public.s02_apply_class_feature_rest_v1(text,text,text)'::regprocedure))=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_OWNER_PATCH_MISSING';
  END IF;

  v_new_turn_id:=gen_random_uuid();
  UPDATE gm_combat.turn_economy
     SET turn_id=v_new_turn_id,revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter;
  SELECT fighter_action_surge_available,fighter_action_surge_used
    INTO v_surge_available,v_surge_used
    FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter;
  IF v_surge_available OR v_surge_used THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_DID_NOT_RESET_ON_NEW_TURN';
  END IF;

  -- The unanimous-rest owner must restore both Action Surge uses at level 17
  -- after either rest length; test the real GM_REST_V1 request/vote/apply path.
  UPDATE gm_combat.encounters
     SET status='ended',updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter;

  -- The shared Hit Dice rest owner validates the approved level against the
  -- player's persisted Hit Dice pool. Align this rollback-only test character
  -- with its approved level-17 Fighter sheet before exercising the real rest RPC.
  UPDATE public.dnd_players
     SET character=jsonb_set(
       jsonb_set(
         jsonb_set(
           jsonb_set(
             coalesce(character,'{}'::jsonb),
             '{class}',to_jsonb('Fighter'::text),true
           ),
           '{level}',to_jsonb(17),true
         ),
         '{hitDie}',to_jsonb(10),true
       ),
       '{hitDice}',jsonb_build_object('d10',17),true
     ) || jsonb_build_object('hitDiceSpent',jsonb_build_object('d10',0))
   WHERE id=v_player_two AND room_id=v_room AND role='player';

  -- The character projection write advances the binding revision; re-approve
  -- the same synthetic level-17 sheet before exercising the rest owner.
  UPDATE gm_s02.bindings
     SET revision=revision+1,approved_revision=revision+1
   WHERE room_id=v_room AND member_id=v_player_two AND user_id=v_user_two
   RETURNING revision INTO v_sheet_revision;
  IF v_sheet_revision IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_REST_FIXTURE_REAPPROVAL_FAILED';
  END IF;

  -- Indomitable has its own long-rest-only pool; it must not follow Action Surge's
  -- short-or-long-rest cadence.
  INSERT INTO gm_s02.class_feature_resources(
    room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,source_revision,last_rest_request_id
  ) VALUES(v_room,v_player_two,'fighter_indomitable',3,0,'long_rest',v_sheet_revision,'fighter-indomitable-seed')
  ON CONFLICT(room_id,member_id,feature_key) DO UPDATE SET
    maximum_uses=EXCLUDED.maximum_uses,uses_remaining=0,reset_kind='long_rest',
    source_revision=EXCLUDED.source_revision,last_rest_request_id=EXCLUDED.last_rest_request_id,
    updated_at=clock_timestamp();
  UPDATE public.dnd_players player
     SET character=jsonb_set(
       coalesce(player.character,'{}'::jsonb),'{classResources}',
       coalesce(player.character->'classResources','{}'::jsonb)||
         jsonb_build_object('fighter.indomitable',
           jsonb_build_object('max',3,'current',0,'recharge','long_rest')),
       true)
   WHERE player.id=v_player_two AND player.room_id=v_room AND player.role='player';

  SELECT turn_no INTO v_room_turn FROM public.dnd_rooms WHERE id=v_room;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES
    (v_room,v_room_turn,v_player_two,'action',
      '[[GM_REST_V1:'||jsonb_build_object(
        'action','request','id','fighter-action-surge-short-001',
        'kind','short','requesterId',v_player_two::text
      )::text||']]','party'),
    (v_room,v_room_turn,v_player_one,'action',
      '[[GM_REST_V1:'||jsonb_build_object(
        'action','approve','requestId','fighter-action-surge-short-001',
        'playerId',v_player_one::text
      )::text||']]','party'),
    (v_room,v_room_turn,v_player_two,'action',
      '[[GM_REST_V1:'||jsonb_build_object(
        'action','applied','requestId','fighter-action-surge-short-001',
        'playerId',v_player_two::text
      )::text||']]','party');

  v_rest_result:=public.s02_apply_class_feature_rest_v1(
    'GME2E16','fixture-invite-16','fighter-action-surge-short-001'
  );
  IF v_rest_result->>'status'<>'committed'
     OR v_rest_result->>'feature_key'<>'second_wind'
     OR v_rest_result->>'reset_kind'<>'short_or_long_rest' THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_SHORT_REST_DID_NOT_RESTORE: %',v_rest_result;
  END IF;
  SELECT maximum_uses,uses_remaining INTO v_maximum,v_remaining
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room AND member_id=v_player_two
     AND feature_key='fighter_action_surge';
  IF v_maximum<>2 OR v_remaining<>2 THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_SHORT_REST_RESOURCE_STATE_INVALID';
  END IF;
  SELECT maximum_uses,uses_remaining INTO v_indomitable_maximum,v_indomitable_remaining
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room AND member_id=v_player_two AND feature_key='fighter_indomitable';
  IF v_indomitable_maximum<>3 OR v_indomitable_remaining<>0
     OR (SELECT character #>> '{classResources,fighter.indomitable,current}'
           FROM public.dnd_players WHERE id=v_player_two AND room_id=v_room)<>'0' THEN
    RAISE EXCEPTION 'S02_FIGHTER_INDOMITABLE_WRONGLY_RECHARGED_ON_SHORT_REST';
  END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=0,updated_at=clock_timestamp()
   WHERE room_id=v_room AND member_id=v_player_two
     AND feature_key='fighter_action_surge';
  UPDATE public.dnd_players player
     SET character=jsonb_set(
       coalesce(player.character,'{}'::jsonb),'{classResources}',
       coalesce(player.character->'classResources','{}'::jsonb)||
         jsonb_build_object('fighter.action_surge',
           jsonb_build_object('max',2,'current',0,'recharge','short_or_long_rest')),
       true)
   WHERE player.id=v_player_two AND player.room_id=v_room AND player.role='player';

  -- The production long-rest owner enforces 24 hours between long rests.
  -- Make this rollback-only fixture eligible without weakening that rule.
  PERFORM set_config('gm_s02.rest_log_authorized','on',true);
  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{restLog}',
       coalesce(character->'restLog','{}'::jsonb)||
         jsonb_build_object(
           'lastRest','long',
           'lastRestAt',(clock_timestamp()-interval '48 hours')::text,
           'lastLongRestAt',(clock_timestamp()-interval '48 hours')::text
         ),
       true)
   WHERE id=v_player_two AND room_id=v_room AND role='player'
   RETURNING character->'restLog' INTO v_fixture_rest_log;
  PERFORM set_config('gm_s02.rest_log_authorized','off',true);
  IF v_fixture_rest_log IS NULL
     OR coalesce(v_fixture_rest_log->>'lastLongRestAt','')=''
     OR (v_fixture_rest_log->>'lastLongRestAt')::timestamptz>clock_timestamp()-interval '24 hours'
     OR (v_fixture_rest_log->>'lastRestAt')::timestamptz>clock_timestamp()-interval '24 hours' THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_LONG_REST_FIXTURE_COOLDOWN_INVALID: %',v_fixture_rest_log;
  END IF;

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES
    (v_room,v_room_turn,v_player_two,'action',
      '[[GM_REST_V1:'||jsonb_build_object(
        'action','request','id','fighter-action-surge-long-001',
        'kind','long','requesterId',v_player_two::text
      )::text||']]','party'),
    (v_room,v_room_turn,v_player_one,'action',
      '[[GM_REST_V1:'||jsonb_build_object(
        'action','approve','requestId','fighter-action-surge-long-001',
        'playerId',v_player_one::text
      )::text||']]','party'),
    (v_room,v_room_turn,v_player_two,'action',
      '[[GM_REST_V1:'||jsonb_build_object(
        'action','applied','requestId','fighter-action-surge-long-001',
        'playerId',v_player_two::text
      )::text||']]','party');

  v_rest_result:=public.s02_apply_class_feature_rest_v1(
    'GME2E16','fixture-invite-16','fighter-action-surge-long-001'
  );
  IF v_rest_result->>'status'<>'committed'
     OR v_rest_result->>'feature_key'<>'second_wind'
     OR v_rest_result->>'reset_kind'<>'short_or_long_rest' THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_LONG_REST_DID_NOT_RESTORE: %',v_rest_result;
  END IF;
  SELECT maximum_uses,uses_remaining INTO v_maximum,v_remaining
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room AND member_id=v_player_two
     AND feature_key='fighter_action_surge';
  IF v_maximum<>2 OR v_remaining<>2 THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_LONG_REST_RESOURCE_STATE_INVALID';
  END IF;
  SELECT maximum_uses,uses_remaining INTO v_indomitable_maximum,v_indomitable_remaining
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room AND member_id=v_player_two AND feature_key='fighter_indomitable';
  IF v_indomitable_maximum<>3 OR v_indomitable_remaining<>3
     OR (SELECT character #>> '{classResources,fighter.indomitable,current}'
           FROM public.dnd_players WHERE id=v_player_two AND room_id=v_room)<>'3'
     OR (SELECT character #>> '{classResources,fighter.indomitable,recharge}'
           FROM public.dnd_players WHERE id=v_player_two AND room_id=v_room)<>'long_rest' THEN
    RAISE EXCEPTION 'S02_FIGHTER_INDOMITABLE_NOT_RESTORED_ON_LONG_REST';
  END IF;
END;
$fighter_action_surge$;

ROLLBACK;
