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
  v_caught boolean;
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

  SELECT encounter_id,revision
    INTO v_encounter,v_encounter_revision
    FROM gm_combat.encounters
   WHERE room_id=v_room AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC,created_at DESC,encounter_id
   LIMIT 1;
  IF v_encounter IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_ACTIVE_FIXTURE_MISSING';
  END IF;

  SELECT turn_id,revision
    INTO v_turn_id,v_turn_revision
    FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter;
  IF v_turn_id IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_TURN_FIXTURE_MISSING';
  END IF;

  SELECT revision INTO v_sheet_revision
    FROM gm_s02.bindings
   WHERE room_id=v_room AND member_id=v_player_two
     AND approved_sheet IS NOT NULL
     AND approved_revision=revision;
  IF v_sheet_revision IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_APPROVED_SHEET_MISSING';
  END IF;

  -- This disposable test player is treated as a level-17 Fighter so the test
  -- proves the two-per-rest pool while retaining the one-activation-per-turn rule.
  UPDATE gm_s02.bindings
     SET approved_sheet=(coalesce(approved_sheet,'{}'::jsonb)-'classLevels')
       ||jsonb_build_object('class','Fighter','level',17)
   WHERE room_id=v_room AND member_id=v_player_two
     AND approved_revision=revision;

  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(
       jsonb_set(coalesce(initiative_state,'{}'::jsonb),
         '{current_actor_id}',to_jsonb(v_player_two::text),true),
       '{turn_id}',to_jsonb(v_turn_id::text),true),
         updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter;
  UPDATE gm_combat.turn_economy
     SET actor_id=v_player_two::text,action_used=true,
         fighter_action_surge_available=false,fighter_action_surge_used=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter;
  UPDATE gm_combat.combatant_states
     SET hit_points=greatest(1,hit_points),movement_speed_ft=greatest(5,movement_speed_ft),
         conditions='[]'::jsonb,dodge_active=false
   WHERE room_id=v_room AND encounter_id=v_encounter
     AND actor_id=v_player_two::text;

  SELECT revision INTO v_turn_revision
    FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter;
  SELECT revision INTO v_encounter_revision
    FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter;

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
END;
$fighter_action_surge$;

ROLLBACK;
