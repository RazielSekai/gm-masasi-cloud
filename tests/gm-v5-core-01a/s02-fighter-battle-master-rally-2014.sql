-- D&D 5e 2014 Battle Master Superiority Dice and Rally:
-- class progression, learned-maneuver gate, bonus-action spend, temporary HP,
-- idempotent replay, short-rest refresh, and private receipt ACL.
BEGIN;

DO $fighter_battle_master_rally$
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
  v_player_character jsonb;
  v_display_name text;
  v_encounter uuid;
  v_encounter_revision bigint;
  v_sheet_revision bigint;
  v_turn_id uuid;
  v_turn_revision bigint;
  v_result jsonb;
  v_duplicate jsonb;
  v_second_use jsonb;
  v_maximum integer;
  v_remaining integer;
  v_roll integer;
  v_temp_hp integer;
  v_bonus_used boolean;
  v_room_turn integer;
  v_rest_result jsonb;
  v_fixture_rest_log jsonb;
BEGIN
  IF to_regprocedure('public.s02_fighter_battle_master_rally_v1(text,text,uuid,bigint,bigint)') IS NULL
     OR to_regclass('gm_s02.fighter_battle_master_maneuver_receipts_2014') IS NULL
     OR to_regprocedure('gm_s02.fighter_battle_master_level_2014(jsonb)') IS NULL
     OR to_regprocedure('gm_s02.fighter_battle_master_is_2014(jsonb)') IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_SCHEMA_OR_RPC_MISSING';
  END IF;

  IF gm_s02.fighter_battle_master_level_2014(
       jsonb_build_object('class','Fighter','level',5))<>5
     OR gm_s02.fighter_battle_master_level_2014(
       jsonb_build_object('class','Rogue','level',20))<>0
     OR gm_s02.fighter_battle_master_level_2014(
       jsonb_build_object('classLevels',jsonb_build_object('fighter',7,'rogue',3)))<>7
     OR gm_s02.fighter_battle_master_level_2014(
       jsonb_build_object('classLevels',jsonb_build_array(
         jsonb_build_object('class','Fighter','level',9),
         jsonb_build_object('class','Rogue','level',3))))<>9
     OR NOT gm_s02.fighter_battle_master_is_2014(
       jsonb_build_object('class','Fighter','level',5,'subclass','Savaş Üstadı'))
     OR gm_s02.fighter_battle_master_is_2014(
       jsonb_build_object('class','Fighter','level',5,'subclass','Şampiyon')) THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_CLASS_OR_SUBCLASS_PROGRESSION_INVALID';
  END IF;

  IF gm_s02.fighter_battle_master_maneuver_count_2014(2)<>0
     OR gm_s02.fighter_battle_master_maneuver_count_2014(3)<>3
     OR gm_s02.fighter_battle_master_maneuver_count_2014(7)<>5
     OR gm_s02.fighter_battle_master_maneuver_count_2014(10)<>7
     OR gm_s02.fighter_battle_master_maneuver_count_2014(15)<>9
     OR gm_s02.fighter_battle_master_dice_count_2014(2)<>0
     OR gm_s02.fighter_battle_master_dice_count_2014(3)<>4
     OR gm_s02.fighter_battle_master_dice_count_2014(7)<>5
     OR gm_s02.fighter_battle_master_dice_count_2014(14)<>5
     OR gm_s02.fighter_battle_master_dice_count_2014(15)<>6
     OR gm_s02.fighter_battle_master_die_sides_2014(9)<>8
     OR gm_s02.fighter_battle_master_die_sides_2014(10)<>10
     OR gm_s02.fighter_battle_master_die_sides_2014(17)<>10
     OR gm_s02.fighter_battle_master_die_sides_2014(18)<>12 THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_2014_DICE_OR_MANEUVER_TABLE_INVALID';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
     WHERE conrelid='gm_s02.class_feature_resources'::regclass
       AND conname='class_feature_resources_feature_key_check'
       AND pg_get_constraintdef(oid) LIKE '%monk_ki%'
       AND pg_get_constraintdef(oid) LIKE '%fighter_indomitable%'
       AND pg_get_constraintdef(oid) LIKE '%fighter_superiority_dice%'
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_RESOURCE_KEY_CONSTRAINT_INVALID';
  END IF;

  IF NOT has_function_privilege('authenticated',
       'public.s02_fighter_battle_master_rally_v1(text,text,uuid,bigint,bigint)','EXECUTE')
     OR has_function_privilege('anon',
       'public.s02_fighter_battle_master_rally_v1(text,text,uuid,bigint,bigint)','EXECUTE')
     OR has_table_privilege('authenticated',
       'gm_s02.fighter_battle_master_maneuver_receipts_2014','SELECT')
     OR has_table_privilege('anon',
       'gm_s02.fighter_battle_master_maneuver_receipts_2014','SELECT') THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_ACL_INVALID';
  END IF;

  SELECT world_id,campaign_id INTO v_world,v_campaign
    FROM gm_runtime.room_scopes WHERE room_id=v_room;
  IF v_world IS NULL OR v_campaign IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_ROOM_SCOPE_MISSING';
  END IF;

  UPDATE gm_combat.encounters
     SET status='ended',updated_at=clock_timestamp()
   WHERE room_id=v_room AND status IN ('collecting_initiative','active','paused');

  -- Keep the fixture self-contained: level 5 Battle Master with Rally learned.
  UPDATE gm_s02.bindings
     SET revision=revision+1,approved_revision=revision+1,
         approved_sheet=(coalesce(approved_sheet,'{}'::jsonb)-'classLevels')
           ||jsonb_build_object(
             'class','Fighter','level',5,
             'abilityScores',jsonb_build_object('str',14,'dex',12,'con',12,'cha',14),
             'classProgressionV1',jsonb_build_object('classes',jsonb_build_object(
               'fighter',jsonb_build_object('classLevel',5,'subclass','Savaş Üstadı',
                 'resources',jsonb_build_object('superiority_dice',
                   jsonb_build_object('max',4,'current',4,'recharge','short_or_long_rest','die','d8')))
             )),
             'classChoices',jsonb_build_object('fighter',jsonb_build_object(
               'maneuvers',jsonb_build_array('rally','precision_attack','parry')
             ))
           )
   WHERE room_id=v_room AND member_id=v_player_two AND user_id=v_user_two
   RETURNING revision,approved_sheet INTO v_sheet_revision,v_character;
  IF v_sheet_revision IS NULL OR v_character IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_APPROVED_SHEET_MISSING';
  END IF;

  UPDATE public.dnd_players
     SET character=(coalesce(character,'{}'::jsonb)
       ||jsonb_build_object(
         'class','Fighter','level',5,'subclass','Savaş Üstadı','subclassName','Savaş Üstadı',
         'hitDie',10,'hitDice',jsonb_build_object('d10',5),'hp',20,'maxHp',20,
         'hitDiceSpent',jsonb_build_object('d10',0),
         'abilityScores',jsonb_build_object('str',14,'dex',12,'con',12,'cha',14),
         'classChoices',jsonb_build_object('fighter',jsonb_build_object(
           'maneuvers',jsonb_build_array('rally','precision_attack','parry')
         )),
         'classResources',jsonb_build_object('fighter.superiority_dice',
           jsonb_build_object('max',4,'current',4,'recharge','short_or_long_rest','die','d8'))
       ))
   WHERE id=v_player_two AND room_id=v_room AND role='player';

  SELECT character INTO v_player_character
    FROM public.dnd_players
   WHERE id=v_player_two AND room_id=v_room AND role='player';
  IF v_player_character IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_PLAYER_CHARACTER_APPROVAL_SOURCE_MISSING';
  END IF;

  -- Updating the character intentionally invalidates the previous S-02 sheet.
  -- Re-approve the updated player projection before exercising the player RPC.
  UPDATE gm_s02.bindings
     SET revision=revision+1,
         approved_sheet=v_player_character||jsonb_build_object(
           's02SkillRanks',coalesce(approved_sheet->'s02SkillRanks','{}'::jsonb)
         )
   WHERE room_id=v_room AND member_id=v_player_two AND user_id=v_user_two
   RETURNING revision,approved_sheet INTO v_sheet_revision,v_character;
  IF v_sheet_revision IS NULL OR v_character IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_REAPPROVAL_FAILED';
  END IF;

  SELECT display_name INTO v_display_name
    FROM public.dnd_players
   WHERE id=v_player_two AND room_id=v_room AND role='player';
  IF v_display_name IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_PLAYER_FIXTURE_MISSING';
  END IF;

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
      'status','active','round',1,'turn_index',0,
      'current_actor_id',v_player_two::text,
      'order',jsonb_build_array(jsonb_build_object(
        'actor_id',v_player_two::text,'actor_type','player',
        'display_name',coalesce(v_display_name,'Battle Master Test Player'),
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
    coalesce(v_display_name,'Battle Master Test Player'),20,20,0,16,
    v_character->'abilityScores','[]'::jsonb,v_sheet_revision,1,
    v_character,jsonb_build_object('spellcasting','{}'::jsonb,
      'inventoryState',v_character->'inventoryState')
  );

  SELECT turn_id INTO v_turn_id
    FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter
     AND actor_id=v_player_two::text;
  IF v_turn_id IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_TURN_FIXTURE_MISSING';
  END IF;

  UPDATE gm_combat.turn_economy
     SET actor_id=v_player_two::text,bonus_action_used=false,
         action_used=false,revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter
   RETURNING revision INTO v_turn_revision;

  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  IF auth.uid() IS DISTINCT FROM v_user_two
     OR NOT EXISTS (
       SELECT 1 FROM gm_s02.bindings
        WHERE room_id=v_room AND member_id=v_player_two AND user_id=v_user_two
          AND approved_sheet IS NOT NULL AND approved_revision=revision
     ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_AUTH_OR_APPROVED_SHEET_FIXTURE_INVALID: auth_uid=%, user_id=%',
      auth.uid(),v_user_two;
  END IF;

  v_result:=public.s02_fighter_battle_master_rally_v1(
    'GME2E16','fixture-invite-16',
    'ba771100-0000-4000-8000-000000000001',
    v_encounter_revision,v_turn_revision
  );
  IF v_result->>'status'<>'committed'
     OR v_result->>'maneuver_id'<>'rally'
     OR v_result->>'superiority_die'<>'d8'
     OR (v_result->>'roll')::integer NOT BETWEEN 1 AND 8
     OR (v_result->>'temporary_hp_amount')::integer
        <> (v_result->>'roll')::integer + 2
     OR (v_result->>'uses_remaining')::integer<>3
     OR v_result->>'bonus_action_used'<>'true' THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_RALLY_DID_NOT_COMMIT: %',v_result;
  END IF;

  SELECT bonus_action_used INTO v_bonus_used
    FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter;
  SELECT temporary_hit_points INTO v_temp_hp
    FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter
     AND actor_id=v_player_two::text;
  IF NOT v_bonus_used OR v_temp_hp<>(v_result->>'temporary_hp_amount')::integer THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_RALLY_EFFECT_OR_BONUS_ACTION_NOT_APPLIED';
  END IF;

  SELECT maximum_uses,uses_remaining INTO v_maximum,v_remaining
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room AND member_id=v_player_two
     AND feature_key='fighter_superiority_dice';
  IF v_maximum<>4 OR v_remaining<>3
     OR (SELECT character #>> '{classResources,fighter.superiority_dice,current}'
           FROM public.dnd_players WHERE id=v_player_two AND room_id=v_room)<>'3' THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_SUPERIORITY_DIE_NOT_SPENT';
  END IF;

  v_duplicate:=public.s02_fighter_battle_master_rally_v1(
    'GME2E16','fixture-invite-16',
    'ba771100-0000-4000-8000-000000000001',
    v_encounter_revision,v_turn_revision
  );
  IF v_duplicate->>'status'<>'duplicate'
     OR (v_duplicate->>'uses_remaining')::integer<>3 THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_RALLY_REPLAY_NOT_IDEMPOTENT: %',v_duplicate;
  END IF;

  SELECT revision INTO v_turn_revision
    FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter;
  v_second_use:=public.s02_fighter_battle_master_rally_v1(
    'GME2E16','fixture-invite-16',
    'ba771100-0000-4000-8000-000000000002',
    (v_result->>'encounter_revision')::bigint,v_turn_revision
  );
  IF v_second_use->>'error_code'<>'S02_FIGHTER_BATTLE_MASTER_BONUS_ACTION_SPENT' THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_RALLY_ALLOWED_SECOND_BONUS_ACTION: %',v_second_use;
  END IF;

  -- End combat and use the production unanimous-rest path; the Superiority
  -- Dice row and player-facing projection must both refresh on a short rest.
  UPDATE gm_combat.encounters
     SET status='ended',updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{hitDiceSpent}',
       jsonb_build_object('d10',0),true)
   WHERE id=v_player_two AND room_id=v_room AND role='player';
  PERFORM set_config('gm_s02.rest_log_authorized','on',true);
  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{restLog}',
       coalesce(character->'restLog','{}'::jsonb)||jsonb_build_object(
         'lastRest','long',
         'lastRestAt',(clock_timestamp()-interval '48 hours')::text,
         'lastLongRestAt',(clock_timestamp()-interval '48 hours')::text
       ),true
     )
   WHERE id=v_player_two AND room_id=v_room AND role='player'
   RETURNING character->'restLog' INTO v_fixture_rest_log;
  PERFORM set_config('gm_s02.rest_log_authorized','off',true);
  IF v_fixture_rest_log IS NULL
     OR (v_fixture_rest_log->>'lastLongRestAt')::timestamptz>clock_timestamp()-interval '24 hours' THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_REST_LOG_FIXTURE_INVALID';
  END IF;

  UPDATE gm_s02.bindings
     SET revision=revision+1,approved_revision=revision+1
   WHERE room_id=v_room AND member_id=v_player_two AND user_id=v_user_two
   RETURNING revision INTO v_sheet_revision;
  IF v_sheet_revision IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_REST_FIXTURE_REAPPROVAL_FAILED';
  END IF;

  SELECT turn_no INTO v_room_turn FROM public.dnd_rooms WHERE id=v_room;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES
    (v_room,v_room_turn,v_player_two,'action',
      '[[GM_REST_V1:'||jsonb_build_object(
        'action','request','id','fighter-battle-master-short-001',
        'kind','short','requesterId',v_player_two::text
      )::text||']]','party'),
    (v_room,v_room_turn,v_player_one,'action',
      '[[GM_REST_V1:'||jsonb_build_object(
        'action','approve','requestId','fighter-battle-master-short-001',
        'playerId',v_player_one::text
      )::text||']]','party'),
    (v_room,v_room_turn,v_player_two,'action',
      '[[GM_REST_V1:'||jsonb_build_object(
        'action','applied','requestId','fighter-battle-master-short-001',
        'playerId',v_player_two::text
      )::text||']]','party');

  v_rest_result:=public.s02_apply_class_feature_rest_v1(
    'GME2E16','fixture-invite-16','fighter-battle-master-short-001'
  );
  IF v_rest_result->>'status'<>'committed'
     OR v_rest_result->>'feature_key'<>'second_wind'
     OR v_rest_result->>'reset_kind'<>'short_or_long_rest' THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_SHORT_REST_FAILED: %',v_rest_result;
  END IF;

  SELECT maximum_uses,uses_remaining INTO v_maximum,v_remaining
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room AND member_id=v_player_two
     AND feature_key='fighter_superiority_dice';
  IF v_maximum<>4 OR v_remaining<>4
     OR (SELECT character #>> '{classResources,fighter.superiority_dice,current}'
           FROM public.dnd_players WHERE id=v_player_two AND room_id=v_room)<>'4'
     OR (SELECT approved_sheet #>> '{classResources,fighter.superiority_dice,current}'
           FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_player_two)<>'4' THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_SUPERIORITY_DICE_NOT_RESTORED_ON_SHORT_REST';
  END IF;
END;
$fighter_battle_master_rally$;

ROLLBACK;
