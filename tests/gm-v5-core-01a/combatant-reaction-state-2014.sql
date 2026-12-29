-- D&D 5e 2014 per-combatant reaction state acceptance.
-- Run after the V5 authoritative combat state and NPC initiative receipts are installed.
BEGIN;

DO $reaction_state$
DECLARE
  v_room uuid := '16000000-0000-4000-8000-000000000001';
  v_pc_one uuid := '16400000-0000-4000-8000-000000000001';
  v_player_user uuid;
  v_second_encounter uuid := '16500000-0000-4000-8000-000000000101';
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn_state jsonb;
  v_actor_current text;
  v_actor_one text;
  v_actor_two text;
  v_actor_three text;
  v_initial_count integer;
  v_available_count integer;
  v_available_actor text;
  v_second_state boolean;
BEGIN
  IF to_regclass('gm_combat.combatant_reaction_states') IS NULL
     OR to_regprocedure('gm_combat.seed_combatant_reaction_state_2014()') IS NULL
     OR to_regprocedure('gm_combat.refresh_combatant_reaction_on_turn_start_2014()') IS NULL THEN
    RAISE EXCEPTION 'COMBATANT_REACTION_STATE_SCHEMA_MISSING';
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND status='active'
   ORDER BY updated_at DESC,created_at DESC,encounter_id LIMIT 1;
  IF NOT FOUND OR v_encounter.initiative_state IS NULL THEN
    RAISE EXCEPTION 'COMBATANT_REACTION_ACTIVE_FIXTURE_MISSING';
  END IF;

  SELECT count(*) INTO v_initial_count
    FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  IF v_initial_count<>4 THEN
    RAISE EXCEPTION 'COMBATANT_REACTION_FIXTURE_EXPECTED_FOUR_COMBATANTS_GOT_%',v_initial_count;
  END IF;

  SELECT count(*) INTO v_available_count
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND reaction_available;
  IF v_available_count<>4
     OR (SELECT count(*) FROM gm_combat.combatant_reaction_states
          WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id)<>4 THEN
    RAISE EXCEPTION 'COMBATANT_REACTION_INITIAL_SEED_INVALID';
  END IF;

  IF has_table_privilege('anon','gm_combat.combatant_reaction_states','SELECT')
     OR has_table_privilege('authenticated','gm_combat.combatant_reaction_states','SELECT')
     OR has_table_privilege('service_role','gm_combat.combatant_reaction_states','SELECT') THEN
    RAISE EXCEPTION 'COMBATANT_REACTION_DIRECT_TABLE_READ_MUST_REMAIN_PRIVATE';
  END IF;

  v_actor_current:=coalesce(
    nullif(v_encounter.initiative_state->>'current_actor_id',''),
    v_encounter.initiative_state->'order'
      ->coalesce(nullif(v_encounter.initiative_state->>'turn_index','')::integer,0)
      ->>'actor_id'
  );
  SELECT actor_id INTO v_actor_one
    FROM gm_combat.combatant_reaction_states
   WHERE encounter_id=v_encounter.encounter_id AND actor_id<>v_actor_current
   ORDER BY actor_id LIMIT 1;
  SELECT actor_id INTO v_actor_two
    FROM gm_combat.combatant_reaction_states
   WHERE encounter_id=v_encounter.encounter_id
     AND actor_id<>v_actor_one
   ORDER BY actor_id LIMIT 1;
  SELECT actor_id INTO v_actor_three
    FROM gm_combat.combatant_reaction_states
   WHERE encounter_id=v_encounter.encounter_id
     AND actor_id<>v_actor_one AND actor_id<>v_actor_two
   ORDER BY actor_id LIMIT 1;

  IF v_actor_current IS NULL OR v_actor_one IS NULL
     OR v_actor_two IS NULL OR v_actor_three IS NULL
     OR v_actor_one=v_actor_two OR v_actor_two=v_actor_three THEN
    RAISE EXCEPTION 'COMBATANT_REACTION_TURN_ACTOR_FIXTURE_INVALID';
  END IF;

  -- Spend every reaction. Starting one creature's turn must refresh only that creature.
  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;

  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(initiative_state,'{current_actor_id}',to_jsonb(v_actor_one),true),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;

  SELECT count(*),min(actor_id) INTO v_available_count,v_available_actor
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND reaction_available;
  IF v_available_count<>1 OR v_available_actor<>v_actor_one THEN
    RAISE EXCEPTION 'COMBATANT_REACTION_REFRESH_MUST_TARGET_ONLY_NEW_TURN_ACTOR';
  END IF;

  -- A reaction spent by actor one stays spent when actor two starts their turn.
  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE encounter_id=v_encounter.encounter_id AND actor_id=v_actor_one;
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(initiative_state,'{current_actor_id}',to_jsonb(v_actor_two),true),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;

  IF (SELECT reaction_available FROM gm_combat.combatant_reaction_states
       WHERE encounter_id=v_encounter.encounter_id AND actor_id=v_actor_one)
     OR NOT (SELECT reaction_available FROM gm_combat.combatant_reaction_states
       WHERE encounter_id=v_encounter.encounter_id AND actor_id=v_actor_two) THEN
    RAISE EXCEPTION 'COMBATANT_REACTION_OTHER_ACTOR_TURN_RESET_SPENT_REACTION';
  END IF;

  -- The original actor regains its reaction only when its own turn starts again.
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(initiative_state,'{current_actor_id}',to_jsonb(v_actor_one),true),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;

  IF NOT (SELECT reaction_available FROM gm_combat.combatant_reaction_states
       WHERE encounter_id=v_encounter.encounter_id AND actor_id=v_actor_one)
     OR NOT (SELECT reaction_available FROM gm_combat.combatant_reaction_states
       WHERE encounter_id=v_encounter.encounter_id AND actor_id=v_actor_two)
     OR (SELECT count(*) FROM gm_combat.combatant_reaction_states
       WHERE encounter_id=v_encounter.encounter_id AND reaction_available)<>2 THEN
    RAISE EXCEPTION 'COMBATANT_REACTION_NEXT_OWN_TURN_REFRESH_INVALID';
  END IF;

  -- Reuse the room without violating its one-live-encounter invariant: this second
  -- encounter is historical/ended, but proves reaction identity includes encounter_id.
  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE encounter_id=v_encounter.encounter_id AND actor_id=v_pc_one::text;

  INSERT INTO gm_combat.encounters(
    encounter_id,room_id,world_id,campaign_id,status,revision,roster_snapshot,created_by
  ) VALUES (
    v_second_encounter,v_encounter.room_id,v_encounter.world_id,v_encounter.campaign_id,
    'ended',1,v_encounter.roster_snapshot,v_encounter.created_by
  );

  INSERT INTO gm_combat.combatant_states(
    room_id,encounter_id,actor_id,actor_type,display_name,
    hit_points,maximum_hit_points,temporary_hit_points,armor_class,
    ability_scores,defenses,conditions,source_revision,state_revision,
    sheet_snapshot,resource_snapshot,movement_speed_ft
  )
  SELECT room_id,v_second_encounter,actor_id,actor_type,display_name,
         hit_points,maximum_hit_points,temporary_hit_points,armor_class,
         ability_scores,defenses,conditions,source_revision,state_revision,
         sheet_snapshot,resource_snapshot,movement_speed_ft
    FROM gm_combat.combatant_states
   WHERE encounter_id=v_encounter.encounter_id AND actor_id=v_pc_one::text;

  INSERT INTO gm_combat.combatant_reaction_states(
    room_id,encounter_id,actor_id,actor_type,reaction_available
  )
  SELECT room_id,encounter_id,actor_id,actor_type,true
    FROM gm_combat.combatant_states
   WHERE encounter_id=v_second_encounter AND actor_id=v_pc_one::text;

  IF (SELECT reaction_available FROM gm_combat.combatant_reaction_states
       WHERE encounter_id=v_encounter.encounter_id AND actor_id=v_pc_one::text)
       IS DISTINCT FROM false
     OR (SELECT reaction_available FROM gm_combat.combatant_reaction_states
       WHERE encounter_id=v_second_encounter AND actor_id=v_pc_one::text)
       IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'COMBATANT_REACTION_ENCOUNTER_SCOPE_ISOLATION_FAILED';
  END IF;

  -- The existing player turn read now reports the member's encounter-scoped reaction.
  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE encounter_id=v_encounter.encounter_id AND actor_id=v_pc_one::text;
  UPDATE gm_combat.turn_economy
     SET reaction_used=false,revision=revision+1,updated_at=clock_timestamp()
   WHERE encounter_id=v_encounter.encounter_id;

  SELECT user_id INTO v_player_user
    FROM gm_s02.bindings
   WHERE room_id=v_room AND member_id=v_pc_one;
  IF v_player_user IS NULL THEN
    RAISE EXCEPTION 'COMBATANT_REACTION_PLAYER_AUTH_BINDING_MISSING';
  END IF;
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  -- JWT subject is the Auth user id; the RPC resolves it to the bound character.
  PERFORM set_config('request.jwt.claim.sub',v_player_user::text,true);
  v_turn_state:=public.s02_get_player_turn_state_v1('GME2E16','fixture-invite-16');
  IF v_turn_state->>'status'<>'ok'
     OR v_turn_state->>'reaction_available'<>'false'
     OR v_turn_state->>'reaction_used'<>'true' THEN
    RAISE EXCEPTION 'COMBATANT_REACTION_PLAYER_READ_DID_NOT_USE_INDEPENDENT_STATE: %',v_turn_state;
  END IF;

  IF (SELECT reaction_available FROM gm_combat.combatant_reaction_states
       WHERE encounter_id=v_second_encounter AND actor_id=v_pc_one::text) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'COMBATANT_REACTION_SECOND_ENCOUNTER_STATE_WAS_MUTATED';
  END IF;
END;
$reaction_state$;

ROLLBACK;
