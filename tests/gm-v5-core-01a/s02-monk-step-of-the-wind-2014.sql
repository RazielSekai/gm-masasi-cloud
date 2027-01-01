-- D&D 5e 2014 Monk Step of the Wind: Dash/Disengage, Ki, jump distance,
-- movement/OA integration, idempotency and turn-end expiry.
BEGIN;
DO $monk_step_of_the_wind$
DECLARE
  v_room uuid:='16000000-0000-4000-8000-000000000001';
  v_pc_one uuid:='16400000-0000-4000-8000-000000000001';
  v_pc_two uuid:='16400000-0000-4000-8000-000000000002';
  v_user_one uuid:='71000000-0000-4000-8000-000000000001';
  v_user_two uuid:='71000000-0000-4000-8000-000000000003';
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_character jsonb;
  v_sheet_revision bigint;
  v_result jsonb;
  v_duplicate jsonb;
  v_state jsonb;
  v_scene jsonb;
  v_saved jsonb;
  v_move jsonb;
  v_advance jsonb;
  v_order_index integer;
  v_scene_revision bigint;
  v_encounter_revision bigint;
  v_turn_revision bigint;
  v_movement_id uuid;
  v_windows integer;
  v_event_count integer;
  v_request_dash uuid:='eb100000-0000-4000-8000-000000000001';
  v_request_disengage uuid:='eb100000-0000-4000-8000-000000000002';
  v_request_restrained uuid:='eb100000-0000-4000-8000-000000000004';
  v_request_no_ki uuid:='eb100000-0000-4000-8000-000000000003';
  v_move_request uuid:='eb200000-0000-4000-8000-000000000001';
BEGIN
  IF to_regprocedure('public.s02_monk_step_of_the_wind_v1(text,text,uuid,bigint,bigint,text)') IS NULL
     OR to_regclass('gm_s02.monk_step_of_the_wind_receipts_2014') IS NULL
     OR NOT EXISTS (
       SELECT 1 FROM information_schema.columns
        WHERE table_schema='gm_combat' AND table_name='turn_economy'
          AND column_name='step_of_the_wind_used'
     )
     OR NOT EXISTS (
       SELECT 1 FROM information_schema.columns
        WHERE table_schema='gm_combat' AND table_name='turn_economy'
          AND column_name='jump_distance_multiplier'
     ) THEN
    RAISE EXCEPTION 'S02_MONK_STEP_WIND_SCHEMA_MISSING';
  END IF;
  IF has_function_privilege('anon',
       'public.s02_monk_step_of_the_wind_v1(text,text,uuid,bigint,bigint,text)','EXECUTE')
     OR has_function_privilege('service_role',
       'public.s02_monk_step_of_the_wind_v1(text,text,uuid,bigint,bigint,text)','EXECUTE')
     OR NOT has_function_privilege('authenticated',
       'public.s02_monk_step_of_the_wind_v1(text,text,uuid,bigint,bigint,text)','EXECUTE')
     OR has_table_privilege('authenticated','gm_s02.monk_step_of_the_wind_receipts_2014','SELECT') THEN
    RAISE EXCEPTION 'S02_MONK_STEP_WIND_PRIVILEGE_BOUNDARY_INVALID';
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND status='active'
   ORDER BY updated_at DESC,created_at DESC,encounter_id LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MONK_STEP_WIND_ACTIVE_FIXTURE_MISSING'; END IF;

  INSERT INTO auth.users(id) VALUES(v_user_one),(v_user_two) ON CONFLICT(id) DO NOTHING;
  INSERT INTO gm_s02.bindings(room_id,member_id,user_id)
  VALUES(v_room,v_pc_one,v_user_one),(v_room,v_pc_two,v_user_two)
  ON CONFLICT(member_id) DO UPDATE SET room_id=EXCLUDED.room_id,user_id=EXCLUDED.user_id;

  UPDATE public.dnd_players
     SET character=coalesce(character,'{}'::jsonb)||jsonb_build_object(
       'class','Monk','level',5,'race','Halfling','size','Small','hitDie',8,'speed',30,
       'abilityScores',jsonb_build_object('str',15,'dex',16,'con',14,'int',10,'wis',16,'cha',10),
       'inventoryState',jsonb_build_object('items','[]'::jsonb),
       'classResources',jsonb_build_object('monk.ki',
         jsonb_build_object('max',5,'current',5,'recharge','short_or_long_rest')),
       'conditions','[]'::jsonb
     )
   WHERE id=v_pc_one AND room_id=v_room AND role='player'
   RETURNING character INTO v_character;
  IF v_character IS NULL THEN RAISE EXCEPTION 'S02_MONK_STEP_WIND_PLAYER_FIXTURE_MISSING'; END IF;

  UPDATE gm_s02.bindings
     SET revision=revision+1,approved_revision=revision+1,approved_sheet=v_character
   WHERE room_id=v_room AND member_id=v_pc_one AND user_id=v_user_one
   RETURNING revision INTO v_sheet_revision;
  IF v_sheet_revision IS NULL THEN RAISE EXCEPTION 'S02_MONK_STEP_WIND_BINDING_FIXTURE_MISSING'; END IF;

  UPDATE gm_combat.combatant_states
     SET hit_points=20,maximum_hit_points=20,temporary_hit_points=0,armor_class=13,
         movement_speed_ft=30,ability_scores=v_character->'abilityScores',
         conditions='[]'::jsonb,dodge_active=false,source_revision=v_sheet_revision,
         sheet_snapshot=v_character,
         resource_snapshot=coalesce(resource_snapshot,'{}'::jsonb)
           ||jsonb_build_object('monk_ki',jsonb_build_object('current',5,'maximum',5,
             'recharge','short_or_long_rest')),
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_one::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MONK_STEP_WIND_COMBATANT_FIXTURE_MISSING'; END IF;

  UPDATE gm_combat.combatant_states
     SET conditions='[]'::jsonb,state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND actor_id IN ('npc:goblin-scout','npc:bandit');

  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=jsonb_set(
           jsonb_set(coalesce(sheet_snapshot,'{}'::jsonb),'{statBlock}',
             coalesce(sheet_snapshot->'statBlock','{}'::jsonb),true),
           '{statBlock,size}',
           to_jsonb(CASE actor_id WHEN 'npc:goblin-scout' THEN 'Small' ELSE 'Medium' END),
           true
         ),
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND actor_id IN ('npc:goblin-scout','npc:bandit');

  INSERT INTO gm_combat.combatant_reaction_states(
    room_id,encounter_id,actor_id,actor_type,reaction_available,
    last_spent_at,last_refreshed_round,last_refreshed_turn_index
  )
  SELECT c.room_id,c.encounter_id,c.actor_id,c.actor_type,true,NULL,1,0
    FROM gm_combat.combatant_states c
   WHERE c.room_id=v_room AND c.encounter_id=v_encounter.encounter_id
     AND c.actor_id IN ('npc:goblin-scout','npc:bandit')
  ON CONFLICT(encounter_id,actor_id) DO UPDATE
     SET reaction_available=true,last_spent_at=NULL,
         revision=gm_combat.combatant_reaction_states.revision+1,updated_at=clock_timestamp();

  INSERT INTO gm_combat.combatant_reaction_states(
    room_id,encounter_id,actor_id,actor_type,reaction_available,
    last_spent_at,last_refreshed_round,last_refreshed_turn_index
  )
  SELECT c.room_id,c.encounter_id,c.actor_id,c.actor_type,true,NULL,1,0
    FROM gm_combat.combatant_states c
   WHERE c.room_id=v_room AND c.encounter_id=v_encounter.encounter_id
     AND c.actor_id IN ('npc:goblin-scout','npc:bandit')
  ON CONFLICT(encounter_id,actor_id) DO UPDATE
     SET reaction_available=true,last_spent_at=NULL,
         revision=gm_combat.combatant_reaction_states.revision+1,updated_at=clock_timestamp();

  SELECT (entry.ordinality-1)::integer INTO v_order_index
    FROM jsonb_array_elements(v_encounter.initiative_state->'order')
         WITH ORDINALITY entry(value,ordinality)
   WHERE entry.value->>'actor_id'=v_pc_one::text;
  IF v_order_index IS NULL THEN RAISE EXCEPTION 'S02_MONK_STEP_WIND_ACTOR_NOT_IN_ORDER'; END IF;

  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(
           jsonb_set(coalesce(initiative_state,'{}'::jsonb),'{current_actor_id}',to_jsonb(v_pc_one::text),true),
           '{turn_index}',to_jsonb(v_order_index),true
         ),revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_encounter;

  UPDATE gm_combat.turn_economy
     SET actor_id=v_pc_one::text,turn_index=v_order_index,
         round_no=coalesce((v_encounter.initiative_state->>'round')::integer,1),
         turn_id=gen_random_uuid(),action_used=false,bonus_action_used=false,
         reaction_used=false,cunning_action_used=false,dash_movement_ft=0,
         movement_remaining_ft=30,diagonal_steps_used=0,disengage_active=false,
         step_of_the_wind_used=false,jump_distance_multiplier=1,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_turn;

  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub',v_user_one::text,true);

  -- Dash option: add one walking speed, spend one Ki and consume one bonus action.
  v_result:=public.s02_monk_step_of_the_wind_v1(
    'GME2E16','fixture-invite-16',v_request_dash,
    v_encounter.revision,v_turn.revision,'dash'
  );
  IF v_result->>'status'<>'committed'
     OR v_result->>'feature_outcome'<>'dash'
     OR v_result->>'ki_spent'<>'1'
     OR v_result->>'ki_remaining'<>'4'
     OR v_result->>'bonus_action_used'<>'true'
     OR v_result->>'step_of_the_wind_used'<>'true'
     OR v_result->>'dash_movement_ft'<>'30'
     OR v_result->>'movement_remaining_ft'<>'60'
     OR v_result->>'jump_distance_multiplier'<>'2'
     OR v_result->>'jump_long_running_start_ft'<>'30'
     OR v_result->>'jump_long_standing_ft'<>'15'
     OR v_result->>'jump_high_running_start_ft'<>'10'
     OR v_result->>'jump_high_standing_ft'<>'5' THEN
    RAISE EXCEPTION 'S02_MONK_STEP_WIND_DASH_RESULT_INVALID: %',v_result;
  END IF;

  v_duplicate:=public.s02_monk_step_of_the_wind_v1(
    'GME2E16','fixture-invite-16',v_request_dash,
    v_encounter.revision,v_turn.revision,'dash'
  );
  IF v_duplicate->>'status'<>'committed'
     OR v_duplicate->>'idempotent_replay'<>'true'
     OR v_duplicate->>'ki_remaining'<>'4'
     OR v_duplicate->>'turn_revision'<>v_result->>'turn_revision' THEN
    RAISE EXCEPTION 'S02_MONK_STEP_WIND_DASH_IDEMPOTENCY_FAILED: %',v_duplicate;
  END IF;

  v_state:=public.s02_get_player_turn_state_v1('GME2E16','fixture-invite-16');
  IF v_state->>'status'<>'ok'
     OR v_state->>'step_of_the_wind_used'<>'true'
     OR v_state->>'jump_distance_multiplier'<>'2'
     OR (v_state->>'jump_long_running_start_ft')::numeric<>30
     OR (v_state->>'jump_long_standing_ft')::numeric<>15
     OR (v_state->>'jump_high_running_start_ft')::numeric<>10
     OR (v_state->>'jump_high_standing_ft')::numeric<>5 THEN
    RAISE EXCEPTION 'S02_MONK_STEP_WIND_TURN_PROJECTION_INVALID: %',v_state;
  END IF;

  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  v_duplicate:=public.s02_monk_step_of_the_wind_v1(
    'GME2E16','fixture-invite-16',v_request_disengage,
    v_encounter.revision,v_turn.revision,'disengage'
  );
  IF v_duplicate->>'status'<>'rejected'
     OR v_duplicate->>'error_code'<>'S02_MONK_STEP_WIND_BONUS_ACTION_ALREADY_SPENT' THEN
    RAISE EXCEPTION 'S02_MONK_STEP_WIND_SECOND_BONUS_ACTION_ACCEPTED: %',v_duplicate;
  END IF;

  -- A restrained Monk has speed 0 and cannot gain extra movement from Dash.
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(
           jsonb_set(coalesce(initiative_state,'{}'::jsonb),'{current_actor_id}',to_jsonb(v_pc_one::text),true),
           '{turn_index}',to_jsonb(v_order_index),true
         ),revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_encounter;
  UPDATE gm_combat.turn_economy
     SET turn_id=gen_random_uuid(),actor_id=v_pc_one::text,turn_index=v_order_index,
         action_used=false,bonus_action_used=false,cunning_action_used=false,
         dash_movement_ft=0,movement_remaining_ft=30,diagonal_steps_used=0,
         disengage_active=false,step_of_the_wind_used=false,jump_distance_multiplier=1,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_turn;
  UPDATE gm_combat.combatant_states
     SET conditions=jsonb_build_array(jsonb_build_object('condition_id','restrained')),
         movement_speed_ft=30,state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_one::text;

  v_result:=public.s02_monk_step_of_the_wind_v1(
    'GME2E16','fixture-invite-16',v_request_restrained,
    v_encounter.revision,v_turn.revision,'dash'
  );
  IF v_result->>'status'<>'committed'
     OR v_result->>'dash_movement_ft'<>'0'
     OR v_result->>'movement_remaining_ft'<>'30'
     OR v_result->>'jump_distance_multiplier'<>'2'
     OR v_result->>'ki_remaining'<>'2'
     OR v_result->>'bonus_action_used'<>'true' THEN
    RAISE EXCEPTION 'S02_MONK_STEP_WIND_RESTRAINED_DASH_MOVEMENT_INVALID: %',v_result;
  END IF;
  UPDATE gm_combat.combatant_states
     SET conditions='[]'::jsonb,state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_one::text;

  -- Give the same Monk a fresh turn and a bound map with two hostile melee threats.
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(
           jsonb_set(coalesce(initiative_state,'{}'::jsonb),'{current_actor_id}',to_jsonb(v_pc_one::text),true),
           '{turn_index}',to_jsonb(v_order_index),true
         ),revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_encounter;
  UPDATE gm_combat.turn_economy
     SET turn_id=gen_random_uuid(),actor_id=v_pc_one::text,turn_index=v_order_index,
         action_used=false,bonus_action_used=false,cunning_action_used=false,
         dash_movement_ft=0,movement_remaining_ft=30,diagonal_steps_used=0,
         disengage_active=false,step_of_the_wind_used=false,jump_distance_multiplier=1,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_turn;

  v_scene:=jsonb_build_object(
    'schemaVersion',1,'generatorVersion','1.0.0','type','han',
    'seed','monk-step-wind-2014','width',40,'height',28,
    'settings',jsonb_build_object('grid',true,'labels',true,'vignette',true),
    'geometry',jsonb_build_object(
      'building',jsonb_build_object(),'hall',jsonb_build_object(),'kitchen',jsonb_build_object(),
      'store',jsonb_build_object(),'walls','[]'::jsonb,'doors','[]'::jsonb,'windows','[]'::jsonb,
      'bar',jsonb_build_object(),'stools','[]'::jsonb,'fireplace',jsonb_build_object(),
      'oven',jsonb_build_object(),'tables','[]'::jsonb,'rugs','[]'::jsonb,
      'stairs','[]'::jsonb,'barrels','[]'::jsonb
    ),
    'entities',jsonb_build_array(
      jsonb_build_object('id','step-wind-monk','kind','pc','name','Keşiş','x',5,'y',5,'actorId',v_pc_one::text),
      jsonb_build_object('id','step-wind-other','kind','pc','name','Müttefik','x',14,'y',12,'actorId',v_pc_two::text),
      jsonb_build_object('id','step-wind-goblin','kind','enemy','name','Goblin İzci','x',6,'y',5,'actorId','npc:goblin-scout'),
      jsonb_build_object('id','step-wind-bandit','kind','enemy','name','Haydut','x',5,'y',6,'actorId','npc:bandit')
    ),
    'meta',jsonb_build_object('nextId',5,'combatEncounterId',v_encounter.encounter_id::text)
  );
  v_saved:=public.s02_scene_save_v1(
    'GME2E16','fixture-invite-16','fixture-gm-16',
    'eb300000-0000-4000-8000-000000000001',
    coalesce((SELECT revision FROM gm_scene.room_scenes WHERE room_id=v_room),0),
    v_scene
  );
  IF v_saved->>'status'<>'saved' THEN
    RAISE EXCEPTION 'S02_MONK_STEP_WIND_SCENE_SETUP_FAILED: %',v_saved;
  END IF;
  v_scene_revision:=(v_saved->>'revision')::bigint;

  -- Disengage option: its turn flag is consumed by the real pending movement/OA owner.
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  v_result:=public.s02_monk_step_of_the_wind_v1(
    'GME2E16','fixture-invite-16',v_request_disengage,
    v_encounter.revision,v_turn.revision,'disengage'
  );
  IF v_result->>'status'<>'committed'
     OR v_result->>'feature_outcome'<>'disengage'
     OR v_result->>'disengage_active'<>'true'
     OR v_result->>'ki_remaining'<>'3'
     OR v_result->>'bonus_action_used'<>'true'
     OR v_result->>'dash_movement_ft'<>'0'
     OR v_result->>'movement_remaining_ft'<>'30'
     OR v_result->>'jump_distance_multiplier'<>'2' THEN
    RAISE EXCEPTION 'S02_MONK_STEP_WIND_DISENGAGE_RESULT_INVALID: %',v_result;
  END IF;

  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  v_move:=public.s02_move_combatant_v1(
    'GME2E16','fixture-invite-16',v_move_request,
    v_encounter.revision,v_scene_revision,v_turn.revision,
    jsonb_build_array(jsonb_build_object('x',4,'y',4))
  );
  IF v_move->>'status'<>'committed'
     OR v_move->'to'->>'x'<>'4'
     OR v_move->'to'->>'y'<>'4' THEN
    RAISE EXCEPTION 'S02_MONK_STEP_WIND_DISENGAGE_DID_NOT_SUPPRESS_OA: %',v_move;
  END IF;
  v_movement_id:=nullif(v_move->>'movement_id','')::uuid;
  SELECT count(*) INTO v_windows
    FROM gm_combat.opportunity_attack_windows_2014
   WHERE movement_id=v_movement_id;
  IF v_windows<>0 THEN
    RAISE EXCEPTION 'S02_MONK_STEP_WIND_DISENGAGE_CREATED_OA_WINDOWS';
  END IF;
  IF (SELECT uses_remaining FROM gm_s02.class_feature_resources
       WHERE room_id=v_room AND member_id=v_pc_one AND feature_key='monk_ki')<>3
     OR (SELECT (character #>> '{classResources,monk.ki,current}')::integer
           FROM public.dnd_players WHERE id=v_pc_one AND room_id=v_room)<>3
     OR (SELECT (approved_sheet #>> '{classResources,monk.ki,current}')::integer
           FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc_one)<>3
     OR (SELECT resource_snapshot #>> '{monk_ki,current}'
           FROM gm_combat.combatant_states WHERE room_id=v_room
             AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_one::text)<>'3' THEN
    RAISE EXCEPTION 'S02_MONK_STEP_WIND_KI_MIRRORS_NOT_SYNCHRONIZED';
  END IF;

  SELECT count(*) INTO v_event_count
    FROM gm_combat.domain_events
   WHERE room_id=v_room AND aggregate_id=v_encounter.encounter_id
     AND event_type='combat.class_feature.monk_step_of_the_wind.applied';
  IF v_event_count<>3 OR
     (SELECT count(*) FROM gm_combat.transactional_outbox
       WHERE room_id=v_room AND aggregate_id=v_encounter.encounter_id
         AND topic='combat.class_feature.monk_step_of_the_wind.applied')<>3 THEN
    RAISE EXCEPTION 'S02_MONK_STEP_WIND_EVENT_OUTBOX_INVALID';
  END IF;

  -- Start the next turn: Disengage, usage and the doubled jump range expire.
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  v_advance:=public.gm_v5_advance_turn_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_encounter.created_by,gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),
    'monk-step-wind-turn-reset:'||v_encounter.encounter_id::text,
    'sha256:'||repeat('c',64)
  );
  IF v_advance->>'status'<>'committed'
     OR (SELECT disengage_active FROM gm_combat.turn_economy
          WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id) IS DISTINCT FROM false
     OR (SELECT step_of_the_wind_used FROM gm_combat.turn_economy
          WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id) IS DISTINCT FROM false
     OR (SELECT jump_distance_multiplier FROM gm_combat.turn_economy
          WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id)<>1 THEN
    RAISE EXCEPTION 'S02_MONK_STEP_WIND_DID_NOT_EXPIRE_ON_NEXT_TURN: %',v_advance;
  END IF;

  -- Empty Ki cannot consume a bonus action.
  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=0,updated_at=clock_timestamp()
   WHERE room_id=v_room AND member_id=v_pc_one AND feature_key='monk_ki';
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(
       jsonb_set(coalesce(initiative_state,'{}'::jsonb),'{current_actor_id}',to_jsonb(v_pc_one::text),true),
       '{turn_index}',to_jsonb(v_order_index),true
     ),revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_encounter;
  UPDATE gm_combat.turn_economy
     SET actor_id=v_pc_one::text,turn_index=v_order_index,turn_id=gen_random_uuid(),
         bonus_action_used=false,step_of_the_wind_used=false,jump_distance_multiplier=1,
         disengage_active=false,revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_turn;
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub',v_user_one::text,true);
  v_duplicate:=public.s02_monk_step_of_the_wind_v1(
    'GME2E16','fixture-invite-16',v_request_no_ki,
    v_encounter.revision,v_turn.revision,'dash'
  );
  IF v_duplicate->>'status'<>'rejected'
     OR v_duplicate->>'error_code'<>'S02_MONK_STEP_WIND_NO_KI_REMAINING'
     OR (SELECT bonus_action_used FROM gm_combat.turn_economy
          WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id) IS DISTINCT FROM false
     OR (SELECT jump_distance_multiplier FROM gm_combat.turn_economy
          WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id)<>1 THEN
    RAISE EXCEPTION 'S02_MONK_STEP_WIND_EMPTY_KI_SIDE_EFFECT: %',v_duplicate;
  END IF;

  RAISE NOTICE 'PASS: Monk Step of the Wind Dash/Disengage, atomic Ki + bonus action, 2014 jump distances doubled, real movement opportunity windows suppressed, idempotent receipt and next-turn expiry.';
END;
$monk_step_of_the_wind$;
ROLLBACK;
