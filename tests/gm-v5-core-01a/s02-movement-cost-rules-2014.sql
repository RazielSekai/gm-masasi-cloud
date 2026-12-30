-- D&D 5e 2014 movement costs: difficult terrain + prone crawling.
-- Runs in the existing mixed S-02 / V5 CORE-01A fixture and rolls back all test state.
BEGIN;

DO $movement_cost_rules$
DECLARE
  v_room uuid := '16000000-0000-4000-8000-000000000001';
  v_pc_one uuid := '16400000-0000-4000-8000-000000000001';
  v_pc_two uuid := '16400000-0000-4000-8000-000000000002';
  v_gm_user uuid := '71000000-0000-4000-8000-000000000001';
  v_player_one uuid := '71000000-0000-4000-8000-000000000001';
  v_player_two uuid := '71000000-0000-4000-8000-000000000003';
  v_encounter gm_combat.encounters%ROWTYPE;
  v_scene jsonb;
  v_saved jsonb;
  v_move jsonb;
  v_bad_scene jsonb;
  v_scene_revision bigint;
  v_turn_revision bigint;
  v_encounter_revision bigint;
  v_message text;
BEGIN
  IF to_regprocedure('gm_scene.movement_step_cost_2014(jsonb,integer,integer,integer,integer,boolean)') IS NULL
     OR to_regprocedure('gm_scene.validate_movement_terrain_2014(jsonb)') IS NULL THEN
    RAISE EXCEPTION 'S02_MOVEMENT_COST_RULES_SCHEMA_MISSING';
  END IF;
  IF has_function_privilege('anon','gm_scene.movement_step_cost_2014(jsonb,integer,integer,integer,integer,boolean)','EXECUTE')
     OR has_function_privilege('authenticated','gm_scene.movement_step_cost_2014(jsonb,integer,integer,integer,integer,boolean)','EXECUTE')
     OR has_function_privilege('service_role','gm_scene.movement_step_cost_2014(jsonb,integer,integer,integer,integer,boolean)','EXECUTE')
     OR has_function_privilege('anon','gm_scene.validate_movement_terrain_2014(jsonb)','EXECUTE')
     OR has_function_privilege('authenticated','gm_scene.validate_movement_terrain_2014(jsonb)','EXECUTE')
     OR has_function_privilege('service_role','gm_scene.validate_movement_terrain_2014(jsonb)','EXECUTE') THEN
    RAISE EXCEPTION 'S02_MOVEMENT_COST_RULES_PRIVATE_HELPER_EXPOSED';
  END IF;

  INSERT INTO auth.users(id) VALUES(v_gm_user),(v_player_one),(v_player_two)
  ON CONFLICT(id) DO NOTHING;
  INSERT INTO gm_s02.bindings(room_id,member_id,user_id)
  VALUES(v_room,v_pc_one,v_player_one),(v_room,v_pc_two,v_player_two)
  ON CONFLICT(member_id) DO UPDATE SET room_id=EXCLUDED.room_id,user_id=EXCLUDED.user_id;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND status='active';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MOVEMENT_COST_ACTIVE_ENCOUNTER_MISSING'; END IF;

  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=coalesce(sheet_snapshot,'{}'::jsonb)
       ||jsonb_build_object('class','Rogue','level',2,'speed',30,'size','Medium'),
         movement_speed_ft=30,conditions='[]'::jsonb,
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_pc_one::text;
  UPDATE gm_s02.bindings
     SET approved_sheet=coalesce(approved_sheet,'{}'::jsonb)
       ||jsonb_build_object('class','Rogue','level',2,'speed',30,'size','Medium'),
         revision=revision+1,approved_revision=revision+1
   WHERE room_id=v_room AND member_id=v_pc_one;

  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(coalesce(initiative_state,'{}'::jsonb),
           '{current_actor_id}',to_jsonb(v_pc_one::text),true),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  v_encounter_revision:=v_encounter.revision;

  UPDATE gm_combat.turn_economy
     SET actor_id=v_pc_one::text,movement_remaining_ft=30,
         action_used=false,bonus_action_used=false,reaction_used=false,
         cunning_action_used=false,dash_movement_ft=0,diagonal_steps_used=0,
         disengage_active=false,revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING revision INTO v_turn_revision;

  v_scene:=jsonb_build_object(
    'schemaVersion',1,'generatorVersion','1.0.0','type','han',
    'seed','MOVEMENT-COST-2014','width',40,'height',28,
    'settings',jsonb_build_object('grid',true,'labels',true,'vignette',true),
    'geometry',jsonb_build_object(
      'building',jsonb_build_object(),'hall',jsonb_build_object(),'kitchen',jsonb_build_object(),
      'store',jsonb_build_object(),'walls','[]'::jsonb,'doors','[]'::jsonb,'windows','[]'::jsonb,
      'bar',jsonb_build_object(),'stools','[]'::jsonb,'fireplace',jsonb_build_object(),
      'oven',jsonb_build_object(),'tables','[]'::jsonb,'rugs','[]'::jsonb,
      'stairs','[]'::jsonb,'barrels','[]'::jsonb,
      'movementTerrain',jsonb_build_object('difficultCells',jsonb_build_array(
        jsonb_build_object('x',6,'y',5),jsonb_build_object('x',7,'y',5)
      ))
    ),
    'entities',jsonb_build_array(
      jsonb_build_object('id','movement-pc-one','kind','pc','name','Rogue','x',5,'y',5,'actorId',v_pc_one::text),
      jsonb_build_object('id','movement-pc-two','kind','pc','name','Other Player','x',15,'y',12,'actorId',v_pc_two::text)
    ),
    'meta',jsonb_build_object('nextId',3,'combatEncounterId',v_encounter.encounter_id::text)
  );

  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub',v_gm_user::text,true);
  SELECT coalesce(revision,0) INTO v_scene_revision
    FROM gm_scene.room_scenes WHERE room_id=v_room;
  v_scene_revision:=coalesce(v_scene_revision,0);
  v_saved:=public.s02_scene_save_v1(
    'GME2E16','fixture-invite-16','fixture-gm-16',
    '75300000-0000-4000-8000-000000000001',v_scene_revision,v_scene
  );
  IF v_saved->>'status'<>'saved' THEN
    RAISE EXCEPTION 'S02_MOVEMENT_COST_SCENE_SAVE_FAILED: %',v_saved;
  END IF;
  v_scene_revision:=(v_saved->>'revision')::bigint;

  IF gm_scene.movement_step_cost_2014(v_scene,6,5,1,5,false)<>10 THEN
    RAISE EXCEPTION 'S02_MOVEMENT_COST_DIFFICULT_TERRAIN_NOT_DOUBLED';
  END IF;
  IF gm_scene.movement_step_cost_2014(v_scene,6,5,2,5,false)<>10 THEN
    RAISE EXCEPTION 'S02_MOVEMENT_COST_DIFFICULT_TERRAIN_STACKED';
  END IF;
  IF gm_scene.movement_step_cost_2014(v_scene,6,5,1,10,true)<>30 THEN
    RAISE EXCEPTION 'S02_MOVEMENT_COST_PRONE_AND_DIFFICULT_NOT_TRIPLED';
  END IF;
  IF NOT gm_scene.is_prone_2014('[{"condition_id":"prone"}]'::jsonb)
     OR NOT gm_scene.is_prone_2014('["yere_serilmis"]'::jsonb)
     OR gm_scene.is_prone_2014('[]'::jsonb) THEN
    RAISE EXCEPTION 'S02_MOVEMENT_COST_PRONE_ALIAS_INVALID';
  END IF;

  v_bad_scene:=jsonb_set(v_scene,'{geometry,movementTerrain,difficultCells}',
    '[{"x":40,"y":5}]'::jsonb,true);
  BEGIN
    PERFORM gm_scene.validate_movement_terrain_2014(v_bad_scene);
    RAISE EXCEPTION 'S02_MOVEMENT_TERRAIN_OUT_OF_BOUNDS_ACCEPTED';
  EXCEPTION WHEN raise_exception THEN
    GET STACKED DIAGNOSTICS v_message=MESSAGE_TEXT;
    IF v_message<>'S02_MOVEMENT_TERRAIN_CELL_INVALID' THEN RAISE; END IF;
  END;

  PERFORM set_config('request.jwt.claim.sub',v_player_one::text,true);
  v_move:=public.s02_move_combatant_v1(
    'GME2E16','fixture-invite-16','75300000-0000-4000-8000-000000000002',
    v_encounter_revision,v_scene_revision,v_turn_revision,
    jsonb_build_array(jsonb_build_object('x',6,'y',5))
  );
  IF v_move->>'status'<>'committed'
     OR (v_move->>'movement_spent_ft')::integer<>10
     OR (v_move->>'movement_remaining_ft')::integer<>20 THEN
    RAISE EXCEPTION 'S02_MOVEMENT_COST_DIFFICULT_MOVE_FAILED: %',v_move;
  END IF;
  v_scene_revision:=(v_move->>'scene_revision')::bigint;
  v_turn_revision:=(v_move->>'turn_revision')::bigint;
  v_encounter_revision:=(v_move->>'encounter_revision')::bigint;

  UPDATE gm_combat.combatant_states
     SET conditions='[{"condition_id":"prone"}]'::jsonb,
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_pc_one::text;
  UPDATE gm_combat.turn_economy
     SET movement_remaining_ft=30,revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING revision INTO v_turn_revision;

  v_move:=public.s02_move_combatant_v1(
    'GME2E16','fixture-invite-16','75300000-0000-4000-8000-000000000003',
    v_encounter_revision,v_scene_revision,v_turn_revision,
    jsonb_build_array(jsonb_build_object('x',7,'y',5))
  );
  IF v_move->>'status'<>'committed'
     OR (v_move->>'movement_spent_ft')::integer<>15
     OR (v_move->>'movement_remaining_ft')::integer<>15 THEN
    RAISE EXCEPTION 'S02_MOVEMENT_COST_PRONE_DIFFICULT_MOVE_FAILED: %',v_move;
  END IF;
  v_scene_revision:=(v_move->>'scene_revision')::bigint;
  v_turn_revision:=(v_move->>'turn_revision')::bigint;
  v_encounter_revision:=(v_move->>'encounter_revision')::bigint;

  UPDATE gm_combat.turn_economy
     SET movement_remaining_ft=30,revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING revision INTO v_turn_revision;

  v_move:=public.s02_move_combatant_v1(
    'GME2E16','fixture-invite-16','75300000-0000-4000-8000-000000000004',
    v_encounter_revision,v_scene_revision,v_turn_revision,
    jsonb_build_array(jsonb_build_object('x',8,'y',5))
  );
  IF v_move->>'status'<>'committed'
     OR (v_move->>'movement_spent_ft')::integer<>10
     OR (v_move->>'movement_remaining_ft')::integer<>20 THEN
    RAISE EXCEPTION 'S02_MOVEMENT_COST_PRONE_CRAWL_MOVE_FAILED: %',v_move;
  END IF;

  RAISE NOTICE 'PASS: difficult terrain, prone crawl, combined 3x cost, non-stacking terrain, scene bounds, server preflight and OA resume cost agree.';
END;
$movement_cost_rules$;

ROLLBACK;
