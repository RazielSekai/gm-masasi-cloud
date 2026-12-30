-- D&D 5e 2014 Opportunity Attacks: server-owned movement pause, GM choice,
-- reaction spending, movement continuation, Disengage suppression and turn guard.
BEGIN;

DO $opportunity_attack_2014$
DECLARE
  v_room uuid := '16000000-0000-4000-8000-000000000001';
  v_pc_one uuid := '16400000-0000-4000-8000-000000000001';
  v_pc_two uuid := '16400000-0000-4000-8000-000000000002';
  v_gm uuid := '70000000-0000-4000-8000-000000000001';
  v_gm_user uuid := '71000000-0000-4000-8000-000000000001';
  v_player_one uuid := '71000000-0000-4000-8000-000000000001';
  v_player_two uuid := '71000000-0000-4000-8000-000000000003';
  v_encounter gm_combat.encounters%ROWTYPE;
  v_scene jsonb;
  v_saved jsonb;
  v_move jsonb;
  v_pending jsonb;
  v_resolve_one jsonb;
  v_resolve_two jsonb;
  v_duplicate jsonb;
  v_advance jsonb;
  v_disengage jsonb;
  v_turn jsonb;
  v_movement_id uuid;
  v_attack_window_id uuid;
  v_pass_window_id uuid;
  v_attack_actor text;
  v_pass_actor text;
  v_attack_result jsonb;
  v_hp_before integer;
  v_hp_after integer;
  v_reaction_available boolean;
  v_scene_revision bigint;
  v_encounter_revision bigint;
  v_turn_revision bigint;
  v_receipt_result jsonb;
  v_window_count integer;
BEGIN
  IF to_regclass('gm_combat.pending_movements_2014') IS NULL
     OR to_regclass('gm_combat.opportunity_attack_windows_2014') IS NULL
     OR to_regprocedure('public.gm_v5_get_pending_opportunity_attacks_v1(uuid,uuid,uuid)') IS NULL
     OR to_regprocedure('public.gm_v5_resolve_opportunity_attack_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,text)') IS NULL THEN
    RAISE EXCEPTION 'S02_OA_2014_SCHEMA_OR_RPC_MISSING';
  END IF;
  IF NOT has_function_privilege('service_role',
       'public.gm_v5_resolve_opportunity_attack_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,text)','EXECUTE')
     OR has_function_privilege('authenticated',
       'public.gm_v5_resolve_opportunity_attack_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,text)','EXECUTE')
     OR has_function_privilege('anon',
       'public.gm_v5_resolve_opportunity_attack_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,text)','EXECUTE')
     OR has_table_privilege('authenticated','gm_combat.pending_movements_2014','SELECT')
     OR has_table_privilege('authenticated','gm_combat.opportunity_attack_windows_2014','SELECT') THEN
    RAISE EXCEPTION 'S02_OA_2014_PRIVILEGE_BOUNDARY_INVALID';
  END IF;

  INSERT INTO auth.users(id) VALUES(v_gm_user),(v_player_one),(v_player_two)
  ON CONFLICT(id) DO NOTHING;
  INSERT INTO gm_s02.bindings(room_id,member_id,user_id)
  VALUES(v_room,v_pc_one,v_player_one),(v_room,v_pc_two,v_player_two)
  ON CONFLICT(member_id) DO UPDATE SET room_id=EXCLUDED.room_id,user_id=EXCLUDED.user_id;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND status='active';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_OA_2014_ACTIVE_ENCOUNTER_MISSING'; END IF;

  IF (SELECT count(*) FROM gm_combat.combatant_states
       WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id) < 4 THEN
    RAISE EXCEPTION 'S02_OA_2014_PC_NPC_ROSTER_MISSING';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM gm_combat.combatant_states
       WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
         AND actor_id='npc:goblin-scout')
     OR NOT EXISTS (SELECT 1 FROM gm_combat.combatant_states
       WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
         AND actor_id='npc:bandit') THEN
    RAISE EXCEPTION 'S02_OA_2014_NPC_TEST_ROSTER_MISSING';
  END IF;

  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=coalesce(sheet_snapshot,'{}'::jsonb)
       ||jsonb_build_object('class','Rogue','level',2,'speed',30,'size','Medium'),
         movement_speed_ft=30,state_revision=state_revision+1
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_pc_one::text;
  UPDATE gm_s02.bindings
     SET approved_sheet=coalesce(approved_sheet,'{}'::jsonb)
       ||jsonb_build_object('class','Rogue','level',2,'speed',30,'size','Medium'),
         revision=revision+1,approved_revision=revision+1
   WHERE room_id=v_room AND member_id=v_pc_one;

  UPDATE gm_combat.combatant_states
     SET conditions='[]'::jsonb,state_revision=state_revision+1
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND actor_id IN ('npc:goblin-scout','npc:bandit');

  -- The fixture's approved NPC records omit size by default; bind the canonical
  -- 2014 creature sizes before testing reach exits (Goblin Small, Bandit Medium).
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=jsonb_set(
           jsonb_set(coalesce(sheet_snapshot,'{}'::jsonb),'{statBlock}',
             coalesce(sheet_snapshot->'statBlock','{}'::jsonb),true),
           '{statBlock,size}',
           to_jsonb(CASE actor_id WHEN 'npc:goblin-scout' THEN 'Small' ELSE 'Medium' END),
           true
         ),
         state_revision=state_revision+1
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

  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(coalesce(initiative_state,'{}'::jsonb),
           '{current_actor_id}',to_jsonb(v_pc_one::text),true),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  UPDATE gm_combat.turn_economy
     SET actor_id=v_pc_one::text,movement_remaining_ft=30,
         action_used=false,bonus_action_used=false,reaction_used=false,
         cunning_action_used=false,dash_movement_ft=0,diagonal_steps_used=0,
         disengage_active=false,revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING revision INTO v_turn_revision;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  v_encounter_revision:=v_encounter.revision;

  -- Clear map geometry and place two hostile creatures one square away from the mover.
  v_scene:=jsonb_build_object(
    'schemaVersion',1,'generatorVersion','1.0.0','type','han',
    'seed','OA-2014-ACCEPTANCE','width',40,'height',28,
    'settings',jsonb_build_object('grid',true,'labels',true,'vignette',true),
    'geometry',jsonb_build_object(
      'building',jsonb_build_object(),'hall',jsonb_build_object(),'kitchen',jsonb_build_object(),
      'store',jsonb_build_object(),'walls','[]'::jsonb,'doors','[]'::jsonb,'windows','[]'::jsonb,
      'bar',jsonb_build_object(),'stools','[]'::jsonb,'fireplace',jsonb_build_object(),
      'oven',jsonb_build_object(),'tables','[]'::jsonb,'rugs','[]'::jsonb,
      'stairs','[]'::jsonb,'barrels','[]'::jsonb
    ),
    'entities',jsonb_build_array(
      jsonb_build_object('id','oa-mover','kind','pc','name','Rogue','x',5,'y',5,'actorId',v_pc_one::text),
      jsonb_build_object('id','oa-other-pc','kind','pc','name','Other Player','x',14,'y',12,'actorId',v_pc_two::text),
      jsonb_build_object('id','oa-goblin','kind','enemy','name','Goblin Scout','x',6,'y',5,'actorId','npc:goblin-scout'),
      jsonb_build_object('id','oa-bandit','kind','enemy','name','Bandit','x',5,'y',6,'actorId','npc:bandit')
    ),
    'meta',jsonb_build_object('nextId',5,'combatEncounterId',v_encounter.encounter_id::text)
  );
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub',v_gm_user::text,true);
  v_saved:=public.s02_scene_save_v1(
    'GME2E16','fixture-invite-16','fixture-gm-16',
    '75300000-0000-4000-8000-000000000001',
    coalesce((SELECT revision FROM gm_scene.room_scenes WHERE room_id=v_room),0),
    v_scene
  );
  IF v_saved->>'status'<>'saved' THEN RAISE EXCEPTION 'S02_OA_2014_SCENE_SETUP_FAILED: %',v_saved; END IF;
  v_scene_revision:=(v_saved->>'revision')::bigint;

  -- PC 1 is Dodging; a visible opportunity attacker must roll with disadvantage.
  UPDATE gm_combat.combatant_states
     SET dodge_active=true,state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_pc_one::text;
  IF gm_scene.dodge_attack_disadvantage_2014(
       v_room,v_encounter.encounter_id,v_pc_one::text,'npc:goblin-scout'
     ) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'S02_OA_2014_DODGING_MOVER_CANNOT_SEE_VISIBLE_ATTACKER';
  END IF;

  -- A voluntary one-square diagonal exit leaves both hostile creatures' 5 ft reach.
  PERFORM set_config('request.jwt.claim.sub',v_player_one::text,true);
  v_move:=public.s02_move_combatant_v1(
    'GME2E16','fixture-invite-16','75300000-0000-4000-8000-000000000002',
    v_encounter_revision,v_scene_revision,v_turn_revision,
    jsonb_build_array(jsonb_build_object('x',4,'y',4))
  );
  IF v_move->>'status'<>'reaction_pending'
     OR jsonb_array_length(v_move->'pending_windows')<>2
     OR v_move->'position'->>'x'<>'5' OR v_move->'position'->>'y'<>'5'
     OR v_move->>'movement_spent_ft'<>'0' THEN
    RAISE EXCEPTION 'S02_OA_2014_MOVE_DID_NOT_PAUSE_AT_REACH_EXIT: %',v_move;
  END IF;
  v_movement_id:=(v_move->>'movement_id')::uuid;
  v_encounter_revision:=(v_move->>'encounter_revision')::bigint;

  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_pending:=public.gm_v5_get_pending_opportunity_attacks_v1(
    v_room,v_encounter.encounter_id,v_gm
  );
  IF v_pending->>'status'<>'pending'
     OR jsonb_array_length(v_pending->'windows')<>2
     OR v_pending->'movement'->>'movement_id'<>v_movement_id::text THEN
    RAISE EXCEPTION 'S02_OA_2014_GM_PENDING_WINDOW_READ_INVALID: %',v_pending;
  END IF;

  -- The turn owner cannot skip a still-pending opportunity decision.
  v_advance:=public.gm_v5_advance_turn_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter_revision,v_gm,gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),
    'oa-pending-turn-advance:'||v_encounter.encounter_id::text,
    'sha256:'||repeat('d',64)
  );
  IF v_advance->>'status'<>'conflict'
     OR v_advance->>'error_code'<>'V5_TURN_ADVANCE_OPPORTUNITY_WINDOW_PENDING' THEN
    RAISE EXCEPTION 'S02_OA_2014_TURN_ADVANCED_DURING_PENDING_REACTION: %',v_advance;
  END IF;

  v_attack_window_id:=(v_pending->'windows'->0->>'window_id')::uuid;
  v_pass_window_id:=(v_pending->'windows'->1->>'window_id')::uuid;
  v_attack_actor:=v_pending->'windows'->0->>'attacker_actor_id';
  v_pass_actor:=v_pending->'windows'->1->>'attacker_actor_id';
  SELECT hit_points INTO v_hp_before FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_one::text;

  -- The GM selects attack; the server rolls the NPC attack and atomically spends its reaction.
  v_resolve_one:=public.gm_v5_resolve_opportunity_attack_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter_revision,v_gm,v_attack_window_id,'attack'
  );
  IF v_resolve_one->>'status'<>'reaction_pending'
     OR v_resolve_one->'attack_result'->>'attack_type'<>'opportunity_attack'
     OR (v_resolve_one->'attack_result'->>'natural')::integer NOT BETWEEN 1 AND 20
     OR v_resolve_one->'attack_result'->>'roll_mode'<>'disadvantage'
     OR jsonb_array_length(v_resolve_one->'attack_result'->'dice')<>2
     OR (v_resolve_one->'attack_result'->>'natural')::integer <>
        least((v_resolve_one->'attack_result'->'dice'->>0)::integer,
              (v_resolve_one->'attack_result'->'dice'->>1)::integer) THEN
    RAISE EXCEPTION 'S02_OA_2014_ATTACK_DECISION_INVALID: %',v_resolve_one;
  END IF;
  IF (SELECT reaction_available FROM gm_combat.combatant_reaction_states
       WHERE encounter_id=v_encounter.encounter_id AND actor_id=v_attack_actor) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'S02_OA_2014_ATTACK_DID_NOT_SPEND_REACTION';
  END IF;
  IF (SELECT reaction_available FROM gm_combat.combatant_reaction_states
       WHERE encounter_id=v_encounter.encounter_id AND actor_id=v_pass_actor) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'S02_OA_2014_ONE_ATTACK_SPENT_ANOTHER_CREATURE_REACTION';
  END IF;
  IF (SELECT scene_json #>> '{entities,0,x}' FROM gm_scene.room_scenes WHERE room_id=v_room)<>'5'
     OR (SELECT scene_json #>> '{entities,0,y}' FROM gm_scene.room_scenes WHERE room_id=v_room)<>'5' THEN
    RAISE EXCEPTION 'S02_OA_2014_MOVER_ADVANCED_BEFORE_ALL_REACTIONS';
  END IF;

  -- The second creature passes. Pass does not spend its reaction; movement now resumes.
  SELECT revision INTO v_encounter_revision FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  v_resolve_two:=public.gm_v5_resolve_opportunity_attack_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter_revision,v_gm,v_pass_window_id,'pass'
  );
  IF v_resolve_two->>'status'<>'committed'
     OR v_resolve_two->'continuation'->>'status'<>'committed' THEN
    RAISE EXCEPTION 'S02_OA_2014_PASS_DID_NOT_RESUME_MOVEMENT: %',v_resolve_two;
  END IF;
  IF (SELECT reaction_available FROM gm_combat.combatant_reaction_states
       WHERE encounter_id=v_encounter.encounter_id AND actor_id=v_pass_actor) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'S02_OA_2014_PASS_CONSUMED_REACTION';
  END IF;
  IF (SELECT scene_json #>> '{entities,0,x}' FROM gm_scene.room_scenes WHERE room_id=v_room)<>'4'
     OR (SELECT scene_json #>> '{entities,0,y}' FROM gm_scene.room_scenes WHERE room_id=v_room)<>'4' THEN
    RAISE EXCEPTION 'S02_OA_2014_MOVEMENT_DID_NOT_RESUME_TO_DESTINATION';
  END IF;
  SELECT hit_points INTO v_hp_after FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_one::text;
  IF v_hp_after>v_hp_before THEN RAISE EXCEPTION 'S02_OA_2014_ATTACK_INCREASED_TARGET_HP'; END IF;

  -- Same window/request is idempotent: a retry cannot roll or damage a second time.
  SELECT revision INTO v_encounter_revision FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  v_duplicate:=public.gm_v5_resolve_opportunity_attack_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter_revision,v_gm,v_attack_window_id,'attack'
  );
  SELECT hit_points INTO v_hp_before FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_one::text;
  IF v_duplicate->>'status'<>'duplicate' OR v_hp_before<>v_hp_after THEN
    RAISE EXCEPTION 'S02_OA_2014_RETRY_APPLIED_ATTACK_TWICE: %',v_duplicate;
  END IF;

  -- Reposition via GM scene write and prove Disengage suppresses all triggers for the turn.
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  SELECT scene_json,revision INTO v_scene,v_scene_revision
    FROM gm_scene.room_scenes WHERE room_id=v_room;
  v_scene:=jsonb_set(
    jsonb_set(v_scene,'{entities,0,x}','5'::jsonb,true),
    '{entities,0,y}','5'::jsonb,true
  );
  v_saved:=public.s02_scene_save_v1(
    'GME2E16','fixture-invite-16','fixture-gm-16',
    '75300000-0000-4000-8000-000000000003',v_scene_revision,v_scene
  );
  IF v_saved->>'status'<>'saved' THEN RAISE EXCEPTION 'S02_OA_2014_REPOSITION_FAILED: %',v_saved; END IF;
  v_scene_revision:=(v_saved->>'revision')::bigint;
  UPDATE gm_combat.turn_economy
     SET movement_remaining_ft=30,diagonal_steps_used=0,
         bonus_action_used=false,cunning_action_used=false,disengage_active=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING revision INTO v_turn_revision;
  SELECT revision INTO v_encounter_revision FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;

  PERFORM set_config('request.jwt.claim.sub',v_player_one::text,true);
  IF gm_s02.member(v_room) IS DISTINCT FROM v_pc_one THEN
    RAISE EXCEPTION 'S02_OA_2014_ROGUE_MEMBER_BINDING_MISMATCH: %',gm_s02.member(v_room);
  END IF;
  -- The Cunning Action owner intentionally reads the authoritative combatant snapshot.
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=coalesce(sheet_snapshot,'{}'::jsonb)
           ||jsonb_build_object('class','Rogue','level',2,'speed',30,'size','Medium'),
         state_revision=state_revision+1
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND actor_id=gm_s02.member(v_room)::text;
  IF NOT EXISTS (
    SELECT 1 FROM gm_combat.combatant_states
     WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
       AND actor_id=gm_s02.member(v_room)::text
       AND lower(coalesce(sheet_snapshot->>'class',''))='rogue'
       AND sheet_snapshot->>'level'='2'
  ) THEN
    RAISE EXCEPTION 'S02_OA_2014_ROGUE_COMBATANT_SNAPSHOT_INVALID';
  END IF;
  v_disengage:=public.s02_rogue_cunning_action_v1(
    'GME2E16','fixture-invite-16','75300000-0000-4000-8000-000000000004',
    v_encounter_revision,v_turn_revision,'disengage'
  );
  IF v_disengage->>'status'<>'committed'
     OR v_disengage->>'disengage_active'<>'true'
     OR v_disengage->>'bonus_action_used'<>'true' THEN
    RAISE EXCEPTION 'S02_OA_2014_CUNNING_DISENGAGE_NOT_COMMITTED: %',v_disengage;
  END IF;
  v_encounter_revision:=(v_disengage->>'encounter_revision')::bigint;
  v_turn_revision:=(v_disengage->>'turn_revision')::bigint;

  v_move:=public.s02_move_combatant_v1(
    'GME2E16','fixture-invite-16','75300000-0000-4000-8000-000000000005',
    v_encounter_revision,v_scene_revision,v_turn_revision,
    jsonb_build_array(jsonb_build_object('x',4,'y',4))
  );
  IF v_move->>'status'<>'committed' THEN
    RAISE EXCEPTION 'S02_OA_2014_DISENGAGE_DID_NOT_SUPPRESS_TRIGGERS: %',v_move;
  END IF;
  v_movement_id:=(v_move->>'movement_id')::uuid;
  SELECT count(*) INTO v_window_count FROM gm_combat.opportunity_attack_windows_2014
   WHERE movement_id=v_movement_id;
  IF v_window_count<>0 THEN RAISE EXCEPTION 'S02_OA_2014_DISENGAGE_CREATED_OPPORTUNITY_WINDOWS'; END IF;

  -- Beginning the next turn clears Disengage. No reaction window may be bypassed.
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  v_advance:=public.gm_v5_advance_turn_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_gm,gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),
    'oa-disengage-reset:'||v_encounter.encounter_id::text,
    'sha256:'||repeat('e',64)
  );
  IF v_advance->>'status'<>'committed'
     OR (SELECT disengage_active FROM gm_combat.turn_economy
          WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'S02_OA_2014_DISENGAGE_DID_NOT_RESET_ON_NEXT_TURN: %',v_advance;
  END IF;

  RAISE NOTICE 'PASS: D&D 5e 2014 opportunity attacks pause voluntary movement at reach exits, resolve PC/NPC reactions one by one, use server attack/damage, preserve pass reaction, resume movement, block turn advance, and honor Cunning Action Disengage.';
END;
$opportunity_attack_2014$;


-- D&D 5e 2014 Dodge action owner: action spend, combatant-scoped persistence,
-- idempotent receipt, next-own-turn expiry and early cancellation.
DO $dodge_action_2014$
DECLARE
  v_room uuid := '16000000-0000-4000-8000-000000000001';
  v_pc_one uuid := '16400000-0000-4000-8000-000000000001';
  v_pc_two uuid := '16400000-0000-4000-8000-000000000002';
  v_player_one uuid := '71000000-0000-4000-8000-000000000001';
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_result jsonb;
  v_duplicate jsonb;
  v_player_state jsonb;
  v_request_id uuid:='75300000-0000-4000-8000-000000000011';
  v_encounter_revision bigint;
  v_turn_revision bigint;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema='gm_combat' AND table_name='combatant_states'
       AND column_name='dodge_active'
  ) OR to_regprocedure('public.s02_dodge_action_v1(text,text,uuid,bigint,bigint)') IS NULL THEN
    RAISE EXCEPTION 'S02_DODGE_2014_SCHEMA_OR_RPC_MISSING';
  END IF;
  IF NOT has_function_privilege('authenticated',
       'public.s02_dodge_action_v1(text,text,uuid,bigint,bigint)','EXECUTE')
     OR has_function_privilege('anon',
       'public.s02_dodge_action_v1(text,text,uuid,bigint,bigint)','EXECUTE')
     OR has_function_privilege('service_role',
       'public.s02_dodge_action_v1(text,text,uuid,bigint,bigint)','EXECUTE')
     OR has_table_privilege('authenticated','gm_combat.dodge_action_receipts_2014','SELECT') THEN
    RAISE EXCEPTION 'S02_DODGE_2014_PRIVILEGE_BOUNDARY_INVALID';
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND status='active';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_DODGE_2014_ENCOUNTER_MISSING'; END IF;
  IF NOT EXISTS (SELECT 1 FROM gm_s02.bindings
      WHERE room_id=v_room AND member_id=v_pc_one AND user_id=v_player_one) THEN
    RAISE EXCEPTION 'S02_DODGE_2014_PLAYER_BINDING_MISSING';
  END IF;

  -- Give PC 1 a fresh server-owned turn; PC 2 remains an intervening turn.
  UPDATE gm_combat.combatant_states
     SET conditions='[]'::jsonb,hit_points=greatest(hit_points,1),
         movement_speed_ft=30,dodge_active=false,
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_pc_one::text;
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(coalesce(initiative_state,'{}'::jsonb),
           '{current_actor_id}',to_jsonb(v_pc_one::text),true),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_encounter;
  UPDATE gm_combat.turn_economy
     SET turn_id=gen_random_uuid(),actor_id=v_pc_one::text,
         action_used=false,bonus_action_used=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_turn;
  v_encounter_revision:=v_encounter.revision;
  v_turn_revision:=v_turn.revision;

  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub',v_player_one::text,true);
  IF gm_s02.member(v_room) IS DISTINCT FROM v_pc_one THEN
    RAISE EXCEPTION 'S02_DODGE_2014_AUTHENTICATED_MEMBER_MISMATCH';
  END IF;

  v_result:=public.s02_dodge_action_v1(
    'GME2E16','fixture-invite-16',v_request_id,
    v_encounter_revision,v_turn_revision
  );
  IF v_result->>'status'<>'committed'
     OR v_result->>'dodge_active'<>'true'
     OR v_result->>'action_used'<>'true'
     OR v_result->>'duration'<>'until_start_of_actor_next_turn' THEN
    RAISE EXCEPTION 'S02_DODGE_2014_ACTION_NOT_COMMITTED: %',v_result;
  END IF;
  IF (SELECT dodge_active FROM gm_combat.combatant_states
       WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
         AND actor_id=v_pc_one::text) IS DISTINCT FROM true
     OR (SELECT action_used FROM gm_combat.turn_economy
       WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'S02_DODGE_2014_STATE_OR_ACTION_COST_NOT_APPLIED';
  END IF;

  v_duplicate:=public.s02_dodge_action_v1(
    'GME2E16','fixture-invite-16',v_request_id,
    v_encounter_revision,v_turn_revision
  );
  IF v_duplicate->>'status'<>'committed'
     OR v_duplicate->>'idempotent_replay'<>'true' THEN
    RAISE EXCEPTION 'S02_DODGE_2014_REPLAY_NOT_IDEMPOTENT: %',v_duplicate;
  END IF;

  SELECT revision INTO v_encounter_revision FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  SELECT revision INTO v_turn_revision FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  v_result:=public.s02_dodge_action_v1(
    'GME2E16','fixture-invite-16','75300000-0000-4000-8000-000000000012',
    v_encounter_revision,v_turn_revision
  );
  IF v_result->>'status'<>'rejected'
     OR v_result->>'error_code'<>'S02_DODGE_ACTION_ALREADY_SPENT' THEN
    RAISE EXCEPTION 'S02_DODGE_2014_SECOND_ACTION_NOT_REJECTED: %',v_result;
  END IF;

  v_player_state:=public.s02_get_player_turn_state_v1('GME2E16','fixture-invite-16');
  IF v_player_state->>'status'<>'ok'
     OR v_player_state->>'dodge_active'<>'true' THEN
    RAISE EXCEPTION 'S02_DODGE_2014_PLAYER_READ_MODEL_MISSING: %',v_player_state;
  END IF;

  -- An intervening combatant's turn must not clear PC 1's Dodge.
  UPDATE gm_combat.turn_economy
     SET turn_id=gen_random_uuid(),actor_id=v_pc_two::text,
         action_used=false,bonus_action_used=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  IF (SELECT dodge_active FROM gm_combat.combatant_states
       WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
         AND actor_id=v_pc_one::text) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'S02_DODGE_2014_CLEARED_ON_OTHER_ACTOR_TURN';
  END IF;

  -- It expires when PC 1's own next turn starts.
  UPDATE gm_combat.turn_economy
     SET turn_id=gen_random_uuid(),actor_id=v_pc_one::text,
         action_used=false,bonus_action_used=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  IF (SELECT dodge_active FROM gm_combat.combatant_states
       WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
         AND actor_id=v_pc_one::text) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'S02_DODGE_2014_NOT_CLEARED_ON_OWN_NEXT_TURN';
  END IF;

  -- Incapacitation or speed 0 ends an already-active Dodge immediately.
  UPDATE gm_combat.combatant_states
     SET dodge_active=true,state_revision=state_revision+1
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_pc_one::text;
  UPDATE gm_combat.combatant_states
     SET conditions=jsonb_build_array(jsonb_build_object('condition_id','unconscious')),
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_pc_one::text;
  IF (SELECT dodge_active FROM gm_combat.combatant_states
       WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
         AND actor_id=v_pc_one::text) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'S02_DODGE_2014_NOT_CANCELLED_ON_INCAPACITATION';
  END IF;
  UPDATE gm_combat.combatant_states
     SET conditions='[]'::jsonb,dodge_active=true,
         movement_speed_ft=30,state_revision=state_revision+1
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_pc_one::text;
  UPDATE gm_combat.combatant_states
     SET movement_speed_ft=0,state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_pc_one::text;
  IF (SELECT dodge_active FROM gm_combat.combatant_states
       WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
         AND actor_id=v_pc_one::text) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'S02_DODGE_2014_NOT_CANCELLED_ON_ZERO_SPEED';
  END IF;

  RAISE NOTICE 'PASS: D&D 5e 2014 Dodge spends the Attack action once, persists on its combatant through intervening turns, expires at the start of its own next turn, replays idempotently, and ends on incapacitation or speed 0.';
END;
$dodge_action_2014$;


-- The Dodge effects must reach the actual attack and saving-throw roll owners.
DO $dodge_roll_effects_2014$
DECLARE
  v_room uuid := '16000000-0000-4000-8000-000000000001';
  v_pc uuid := '16400000-0000-4000-8000-000000000001';
  v_user uuid := '71000000-0000-4000-8000-000000000001';
  v_encounter gm_combat.encounters%ROWTYPE;
  v_roll jsonb;
  v_definition text;
  v_turn_no integer;
  v_sheet jsonb;
BEGIN
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND status='active';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_DODGE_ROLLS_2014_ENCOUNTER_MISSING'; END IF;

  -- Verify the three distinct production attack owners are actually patched:
  -- player weapon attack, player spell attack, and GM-resolved opportunity attack.
  v_definition:=pg_get_functiondef('public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure);
  IF position('dodge_attack_disadvantage_2014' IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_DODGE_WEAPON_ATTACK_OWNER_NOT_BOUND';
  END IF;
  v_definition:=pg_get_functiondef('public.s02_roll_gm_spell_attack_v1(text,text,integer)'::regprocedure);
  IF position('dodge_attack_disadvantage_2014' IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_DODGE_SPELL_ATTACK_OWNER_NOT_BOUND';
  END IF;
  v_definition:=pg_get_functiondef(
    'public.gm_v5_resolve_opportunity_attack_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,text)'::regprocedure
  );
  IF position('dodge_attack_disadvantage_2014' IN v_definition)=0
     OR position('v_dodge_disadvantage' IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_DODGE_OPPORTUNITY_ATTACK_OWNER_NOT_BOUND';
  END IF;
  v_definition:=pg_get_functiondef('public.s02_roll_gm_spell_save_v1(text,text,integer)'::regprocedure);
  IF position('v_target.dodge_active' IN v_definition)=0
     OR position('v_advantage:=true' IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_DODGE_SPELL_SAVE_OWNER_NOT_BOUND';
  END IF;
  v_definition:=pg_get_functiondef('public.s02_roll_gm_request(text,text,text,text,integer)'::regprocedure);
  IF position('v_dodge_dex_advantage' IN v_definition)=0
     OR position('dodge_dex_advantage' IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_DODGE_GENERAL_DEX_SAVE_OWNER_NOT_BOUND';
  END IF;

  -- Prove the shared visibility predicate: visible target qualifies, an Invisible
  -- attacker cannot be seen, and a Blinded dodger cannot see the attacker.
  UPDATE gm_combat.combatant_states
     SET conditions='[]'::jsonb,dodge_active=true,hit_points=greatest(hit_points,1),
         movement_speed_ft=30,state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc::text;
  UPDATE gm_combat.combatant_states
     SET conditions='[]'::jsonb,state_revision=state_revision+1
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND actor_id='npc:goblin-scout';
  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(coalesce(scene_json,'{}'::jsonb),'{settings,grid}','false'::jsonb,true),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room;
  IF gm_scene.dodge_attack_disadvantage_2014(
       v_room,v_encounter.encounter_id,v_pc::text,'npc:goblin-scout'
     ) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'S02_DODGE_VISIBLE_ATTACKER_NOT_DISADVANTAGED';
  END IF;
  UPDATE gm_combat.combatant_states
     SET conditions=jsonb_build_array(jsonb_build_object('condition_id','invisible')),
         state_revision=state_revision+1
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND actor_id='npc:goblin-scout';
  IF gm_scene.dodge_attack_disadvantage_2014(
       v_room,v_encounter.encounter_id,v_pc::text,'npc:goblin-scout'
     ) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'S02_DODGE_INVISIBLE_ATTACKER_WRONGLY_SEEN';
  END IF;
  UPDATE gm_combat.combatant_states
     SET conditions='[]'::jsonb,state_revision=state_revision+1
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND actor_id='npc:goblin-scout';
  UPDATE gm_combat.combatant_states
     SET conditions=jsonb_build_array(jsonb_build_object('condition_id','blinded')),
         state_revision=state_revision+1
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc::text;
  IF gm_scene.dodge_attack_disadvantage_2014(
       v_room,v_encounter.encounter_id,v_pc::text,'npc:goblin-scout'
     ) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'S02_DODGE_BLINDED_DEFENDER_WRONGLY_SEES_ATTACKER';
  END IF;

  -- Make the approved sheet explicitly free of armor penalties so Dodge's
  -- DEX-save advantage can be observed as two d20s.
  SELECT character INTO v_sheet FROM public.dnd_players
   WHERE id=v_pc AND room_id=v_room;
  IF v_sheet IS NULL THEN RAISE EXCEPTION 'S02_DODGE_PLAYER_SHEET_MISSING'; END IF;
  v_sheet:=coalesce(v_sheet,'{}'::jsonb)||jsonb_build_object(
    'inventoryState',coalesce(v_sheet->'inventoryState','{}'::jsonb)
      ||jsonb_build_object('items','[]'::jsonb)
  );
  UPDATE public.dnd_players SET character=v_sheet WHERE id=v_pc AND room_id=v_room;
  UPDATE gm_s02.bindings SET approved_sheet=v_sheet
   WHERE room_id=v_room AND member_id=v_pc AND approved_revision=revision;
  IF NOT FOUND OR gm_s02.character_armor_roll_disadvantage(v_sheet,'dex',NULL) THEN
    RAISE EXCEPTION 'S02_DODGE_TEST_SHEET_STILL_HAS_ARMOR_DISADVANTAGE';
  END IF;

  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub',v_user::text,true);
  IF gm_s02.member(v_room) IS DISTINCT FROM v_pc THEN
    RAISE EXCEPTION 'S02_DODGE_SAVE_PLAYER_MEMBER_MISMATCH';
  END IF;
  SELECT turn_no INTO v_turn_no FROM public.dnd_rooms WHERE id=v_room;

  -- First: Dodge alone grants advantage on a Dexterity saving throw.
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES (
    v_room,coalesce(v_turn_no,0)-1,NULL,'gm',
    'Siper Al test kurtarması.'||E'\n'||
    '[[ZAR_ISTEGI:'||v_pc::text||':dex:10:kurtarma]]',
    'party'
  );
  v_roll:=public.s02_roll_gm_request(
    'GME2E16','fixture-invite-16','dex','check',0
  );
  IF v_roll->'result'->>'ability'<>'dex'
     OR v_roll->'result'->>'dc'<>'10'
     OR v_roll->'result'->>'roll_mode'<>'advantage'
     OR v_roll->'result'->>'dodge_dex_advantage'<>'true'
     OR v_roll->'result'->>'armor_rule_disadvantage'<>'false'
     OR jsonb_array_length(v_roll->'result'->'dice')<>2 THEN
    RAISE EXCEPTION 'S02_DODGE_DEX_SAVING_THROW_NO_ADVANTAGE: %',v_roll;
  END IF;

  -- Second: an untrained medium armor penalty cancels Dodge's advantage (one d20).
  v_sheet:=v_sheet||jsonb_build_object(
    'inventoryState',coalesce(v_sheet->'inventoryState','{}'::jsonb)
      ||jsonb_build_object('items',jsonb_build_array(jsonb_build_object(
        'instanceId','dodge-test-medium-armor','name','Örme Zırh','quantity',1,
        'equippedSlot','armor','snapshot',jsonb_build_object(
          'name','Örme Zırh','category','armor','armorType','Orta'
        )
      )))
  );
  UPDATE public.dnd_players SET character=v_sheet WHERE id=v_pc AND room_id=v_room;
  UPDATE gm_s02.bindings SET approved_sheet=v_sheet
   WHERE room_id=v_room AND member_id=v_pc AND approved_revision=revision;
  IF NOT FOUND OR NOT gm_s02.character_armor_roll_disadvantage(v_sheet,'dex',NULL) THEN
    RAISE EXCEPTION 'S02_DODGE_TEST_MEDIUM_ARMOR_DISADVANTAGE_NOT_ESTABLISHED';
  END IF;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES (
    v_room,coalesce(v_turn_no,0)-1,NULL,'gm',
    'Siper Al ve zırh dezavantajı iptal testi.'||E'\n'||
    '[[ZAR_ISTEGI:'||v_pc::text||':dex:10:kurtarma]]',
    'party'
  );
  v_roll:=public.s02_roll_gm_request(
    'GME2E16','fixture-invite-16','dex','check',0
  );
  IF v_roll->'result'->>'dodge_dex_advantage'<>'true'
     OR v_roll->'result'->>'armor_rule_disadvantage'<>'true'
     OR v_roll->'result'->>'roll_mode'<>'normal'
     OR jsonb_array_length(v_roll->'result'->'dice')<>1 THEN
    RAISE EXCEPTION 'S02_DODGE_ADVANTAGE_DISADVANTAGE_CANCELLATION_INVALID: %',v_roll;
  END IF;

  -- Third: restore an unarmored sheet. Dodge does not help an ordinary DEX check.
  v_sheet:=v_sheet||jsonb_build_object(
    'inventoryState',coalesce(v_sheet->'inventoryState','{}'::jsonb)
      ||jsonb_build_object('items','[]'::jsonb)
  );
  UPDATE public.dnd_players SET character=v_sheet WHERE id=v_pc AND room_id=v_room;
  UPDATE gm_s02.bindings SET approved_sheet=v_sheet
   WHERE room_id=v_room AND member_id=v_pc AND approved_revision=revision;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_DODGE_TEST_UNARMORED_APPROVAL_FAILED'; END IF;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES (
    v_room,coalesce(v_turn_no,0)-1,NULL,'gm',
    'Siper Al test yetenek kontrolü.'||E'\n'||
    '[[ZAR_ISTEGI:'||v_pc::text||':dex:10:kontrol:acrobatics]]',
    'party'
  );
  v_roll:=public.s02_roll_gm_request(
    'GME2E16','fixture-invite-16','dex','check',0
  );
  IF v_roll->'result'->>'ability'<>'dex'
     OR coalesce(v_roll->'result'->>'skill','')<>'acrobatics'
     OR v_roll->'result'->>'dodge_dex_advantage'<>'false'
     OR v_roll->'result'->>'roll_mode'<>'normal'
     OR jsonb_array_length(v_roll->'result'->'dice')<>1 THEN
    RAISE EXCEPTION 'S02_DODGE_WRONGLY_AFFECTED_DEX_ABILITY_CHECK: %',v_roll;
  END IF;

END;
$dodge_roll_effects_2014$;

ROLLBACK;
