-- D&D 5e 2014 Rogue Cunning Action and player-authoritative movement acceptance.
-- Run after V5 combat state, scene storage/binding, scene grid and Sneak Attack migrations.
BEGIN;

DO $rogue_cunning_movement$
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
  v_duplicate jsonb;
  v_dash jsonb;
  v_dash_duplicate jsonb;
  v_unavailable jsonb;
  v_turn_state jsonb;
  v_denied jsonb;
  v_pc_token jsonb;
  v_turn_revision bigint;
  v_scene_revision bigint;
  v_encounter_revision bigint;
  v_before_remaining integer;
  v_advance jsonb;
  v_rage_state jsonb;
  v_spell_flags jsonb;
  v_sneak_attack_reset boolean;
  v_active_actor text;
BEGIN
  IF to_regprocedure('public.s02_move_combatant_v1(text,text,uuid,bigint,bigint,bigint,jsonb)') IS NULL
     OR to_regprocedure('public.s02_rogue_cunning_action_v1(text,text,uuid,bigint,bigint,text)') IS NULL
     OR to_regclass('gm_scene.movement_write_receipts') IS NULL
     OR to_regclass('gm_combat.cunning_action_receipts') IS NULL THEN
    RAISE EXCEPTION 'S02_ROGUE_CUNNING_MOVEMENT_SURFACE_MISSING';
  END IF;

  INSERT INTO auth.users(id) VALUES(v_gm_user),(v_player_one),(v_player_two)
  ON CONFLICT(id) DO NOTHING;
  INSERT INTO gm_s02.bindings(room_id,member_id,user_id)
  VALUES(v_room,v_pc_one,v_player_one),(v_room,v_pc_two,v_player_two)
  ON CONFLICT(member_id) DO UPDATE SET
    room_id=EXCLUDED.room_id,user_id=EXCLUDED.user_id;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND status='active';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_ROGUE_CUNNING_ACTIVE_ENCOUNTER_MISSING'; END IF;

  -- The fixture PC becomes a level-2 Rogue only in this rolled-back acceptance transaction.
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=coalesce(sheet_snapshot,'{}'::jsonb)
       || jsonb_build_object('class','Rogue','level',2,'speed',30,'size','Medium'),
         movement_speed_ft=30,state_revision=state_revision+1
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_pc_one::text;
  UPDATE gm_s02.bindings
     SET approved_sheet=coalesce(approved_sheet,'{}'::jsonb)
       || jsonb_build_object('class','Rogue','level',2,'speed',30,'size','Medium'),
         revision=revision+1,approved_revision=revision+1
   WHERE room_id=v_room AND member_id=v_pc_one;

  UPDATE gm_combat.combatant_states
     SET source_revision=(SELECT revision FROM gm_s02.bindings
                           WHERE room_id=v_room AND member_id=v_pc_one),
         sheet_snapshot=(SELECT approved_sheet FROM gm_s02.bindings
                          WHERE room_id=v_room AND member_id=v_pc_one),
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_pc_one::text;

  -- New combatants must inherit the approved walking speed (not the 30 ft default).
  INSERT INTO gm_combat.combatant_states(
    room_id,encounter_id,actor_id,actor_type,display_name,
    hit_points,maximum_hit_points,armor_class,ability_scores,
    conditions,source_revision,state_revision,sheet_snapshot,resource_snapshot
  ) VALUES (
    v_room,v_encounter.encounter_id,'npc:speed-fixture','npc','Speed Fixture',
    8,8,12,'{"str":10,"dex":10,"con":10,"int":10,"wis":10,"cha":10}'::jsonb,
    '[]'::jsonb,1,1,'{"speed":"35 ft"}'::jsonb,'{}'::jsonb
  );
  IF (SELECT movement_speed_ft FROM gm_combat.combatant_states
       WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
         AND actor_id='npc:speed-fixture')<>35 THEN
    RAISE EXCEPTION 'S02_ROGUE_CUNNING_NEW_COMBATANT_SPEED_NOT_SEEDED';
  END IF;

  -- Pin the active turn to PC 1 so all movement authority is tested against a known actor.
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(coalesce(initiative_state,'{}'::jsonb),
           '{current_actor_id}',to_jsonb(v_pc_one::text),true),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  UPDATE gm_combat.turn_economy
     SET actor_id=v_pc_one::text,movement_remaining_ft=30,
         action_used=false,bonus_action_used=false,reaction_used=false,
         cunning_action_used=false,dash_movement_ft=0,diagonal_steps_used=0,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING revision INTO v_turn_revision;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;

  -- GM-owned scene setup. The player movement RPC never accepts actorId or GM credentials.
  v_scene:=jsonb_build_object(
    'schemaVersion',1,'generatorVersion','1.0.0','type','han',
    'seed','CUNNING-MOVE-2014','width',40,'height',28,
    'settings',jsonb_build_object('grid',true,'labels',true,'vignette',true),
    'geometry',jsonb_build_object(
      'building',jsonb_build_object(),'hall',jsonb_build_object(),'kitchen',jsonb_build_object(),
      'store',jsonb_build_object(),'walls','[]'::jsonb,'doors','[]'::jsonb,'windows','[]'::jsonb,
      'bar',jsonb_build_object(),'stools','[]'::jsonb,'fireplace',jsonb_build_object(),
      'oven',jsonb_build_object(),'tables','[]'::jsonb,'rugs','[]'::jsonb,
      'stairs','[]'::jsonb,'barrels','[]'::jsonb
    ),
    'entities',jsonb_build_array(
      jsonb_build_object('id','pc-one','kind','pc','name','Rogue','x',5,'y',7,'actorId',v_pc_one::text),
      jsonb_build_object('id','pc-two','kind','pc','name','Other Player','x',13,'y',12,'actorId',v_pc_two::text),
      jsonb_build_object('id','object-one','kind','object','name','Crate','x',18,'y',17)
    ),
    'meta',jsonb_build_object('nextId',4,'combatEncounterId',v_encounter.encounter_id::text)
  );

  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub',v_gm_user::text,true);
  v_saved:=public.s02_scene_save_v1(
    'GME2E16','fixture-invite-16','fixture-gm-16',
    '75200000-0000-4000-8000-000000000001',0,v_scene
  );
  IF v_saved->>'status'<>'saved' OR (v_saved->>'revision')::bigint<>1 THEN
    RAISE EXCEPTION 'S02_ROGUE_CUNNING_SCENE_SETUP_FAILED: %',v_saved;
  END IF;
  v_scene_revision:=1;
  v_encounter_revision:=v_encounter.revision;

  PERFORM set_config('request.jwt.claim.sub',v_player_one::text,true);

  v_turn_state:=public.s02_get_player_turn_state_v1('GME2E16','fixture-invite-16');
  IF v_turn_state->>'status'<>'ok'
     OR v_turn_state->>'member_id'<>v_pc_one::text
     OR v_turn_state->>'is_current_turn'<>'true'
     OR v_turn_state->>'own_token_bound'<>'true'
     OR v_turn_state->'own_token'->>'x'<>'5'
     OR v_turn_state->'own_token'->>'y'<>'7'
     OR (v_turn_state::text LIKE '%'||v_pc_two::text||'%') THEN
    RAISE EXCEPTION 'S02_ROGUE_CUNNING_PLAYER_TURN_READ_SCOPE_INVALID: %',v_turn_state;
  END IF;
  IF has_function_privilege('anon',
       'public.s02_get_player_turn_state_v1(text,text)'::regprocedure,'EXECUTE') THEN
    RAISE EXCEPTION 'S02_ROGUE_CUNNING_PLAYER_TURN_READ_ANON_GRANT_FORBIDDEN';
  END IF;

  -- 35 ft exceeds the normal 30 ft turn budget. No scene, turn or encounter write is allowed.
  v_move:=public.s02_move_combatant_v1(
    'GME2E16','fixture-invite-16','75200000-0000-4000-8000-000000000002',
    v_encounter_revision,v_scene_revision,v_turn_revision,
    jsonb_build_array(
      jsonb_build_object('x',6,'y',7),jsonb_build_object('x',7,'y',7),
      jsonb_build_object('x',8,'y',7),jsonb_build_object('x',9,'y',7),
      jsonb_build_object('x',10,'y',7),jsonb_build_object('x',11,'y',7),
      jsonb_build_object('x',12,'y',7)
    )
  );
  IF v_move->>'status'<>'rejected' OR v_move->>'error_code'<>'S02_MOVE_BUDGET_EXCEEDED' THEN
    RAISE EXCEPTION 'S02_ROGUE_CUNNING_MOVEMENT_BUDGET_NOT_ENFORCED: %',v_move;
  END IF;

  -- Five-foot orthogonal plus first diagonal step costs 10 ft.
  v_move:=public.s02_move_combatant_v1(
    'GME2E16','fixture-invite-16','75200000-0000-4000-8000-000000000003',
    v_encounter_revision,v_scene_revision,v_turn_revision,
    jsonb_build_array(jsonb_build_object('x',6,'y',7),jsonb_build_object('x',7,'y',8))
  );
  IF v_move->>'status'<>'committed'
     OR (v_move->>'movement_spent_ft')::integer<>10
     OR (v_move->>'movement_remaining_ft')::integer<>20
     OR (v_move->>'scene_revision')::integer<>2 THEN
    RAISE EXCEPTION 'S02_ROGUE_CUNNING_MOVEMENT_COMMIT_INVALID: %',v_move;
  END IF;
  v_scene_revision:=2;
  v_turn_revision:=(v_move->>'turn_revision')::bigint;
  v_encounter_revision:=(v_move->>'encounter_revision')::bigint;

  -- A network retry replays the same result and cannot spend movement twice.
  v_duplicate:=public.s02_move_combatant_v1(
    'GME2E16','fixture-invite-16','75200000-0000-4000-8000-000000000003',
    (SELECT revision FROM gm_combat.encounters WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id)-1,
    1,
    (v_turn_revision-1),
    jsonb_build_array(jsonb_build_object('x',6,'y',7),jsonb_build_object('x',7,'y',8))
  );
  IF v_duplicate->>'status'<>'committed'
     OR v_duplicate->>'idempotent_replay'<>'true'
     OR (v_duplicate->>'movement_remaining_ft')::integer<>20 THEN
    RAISE EXCEPTION 'S02_ROGUE_CUNNING_MOVEMENT_IDEMPOTENCY_FAILED: %',v_duplicate;
  END IF;

  -- Another authenticated player cannot move PC 1 by changing a client-supplied actor ID:
  -- the RPC has no actor ID parameter and derives PC 2 from the S-02 session.
  PERFORM set_config('request.jwt.claim.sub',v_player_two::text,true);
  v_denied:=public.s02_move_combatant_v1(
    'GME2E16','fixture-invite-16','75200000-0000-4000-8000-000000000004',
    v_encounter_revision,v_scene_revision,v_turn_revision,
    jsonb_build_array(jsonb_build_object('x',12,'y',12))
  );
  IF v_denied->>'status'<>'rejected'
     OR v_denied->>'error_code'<>'S02_MOVE_NOT_CURRENT_TURN' THEN
    RAISE EXCEPTION 'S02_ROGUE_CUNNING_MOVEMENT_ACTOR_SPOOF_ACCEPTED: %',v_denied;
  END IF;

  -- Return as PC 1 and have the GM place a wall. Crossing it must be rejected server-side.
  PERFORM set_config('request.jwt.claim.sub',v_gm_user::text,true);
  SELECT scene_json INTO v_scene FROM gm_scene.room_scenes WHERE room_id=v_room;
  v_scene:=jsonb_set(v_scene,'{geometry,walls}','[[8,7,8,10]]'::jsonb,true);
  v_saved:=public.s02_scene_save_v1(
    'GME2E16','fixture-invite-16','fixture-gm-16',
    '75200000-0000-4000-8000-000000000005',v_scene_revision,v_scene
  );
  IF v_saved->>'status'<>'saved' THEN
    RAISE EXCEPTION 'S02_ROGUE_CUNNING_WALL_SETUP_FAILED: %',v_saved;
  END IF;
  v_scene_revision:=(v_saved->>'revision')::bigint;
  PERFORM set_config('request.jwt.claim.sub',v_player_one::text,true);
  v_denied:=public.s02_move_combatant_v1(
    'GME2E16','fixture-invite-16','75200000-0000-4000-8000-000000000006',
    v_encounter_revision,v_scene_revision,v_turn_revision,
    jsonb_build_array(jsonb_build_object('x',8,'y',8))
  );
  IF v_denied->>'status'<>'rejected' OR v_denied->>'error_code'<>'S02_MOVE_WALL_BLOCKED' THEN
    RAISE EXCEPTION 'S02_ROGUE_CUNNING_WALL_CROSSING_ACCEPTED: %',v_denied;
  END IF;

  -- Cunning Action: Hide rolls Dexterity (Stealth) from the approved sheet and commits
  -- the hidden condition only on success. This scene has no hostile observers.
  v_unavailable:=public.s02_rogue_cunning_action_v1(
    'GME2E16','fixture-invite-16','75200000-0000-4000-8000-000000000007',
    v_encounter_revision,v_turn_revision,'hide'
  );
  IF v_unavailable->>'status'<>'committed'
     OR v_unavailable->>'hidden'<>'true'
     OR (v_unavailable->'stealth_check'->>'ability')<>'dex'
     OR coalesce((v_unavailable->'stealth_check'->>'total')::integer,0)<1
     OR v_unavailable->>'bonus_action_used'<>'true' THEN
    RAISE EXCEPTION 'S02_ROGUE_CUNNING_HIDE_NOT_COMMITTED: %',v_unavailable;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM gm_combat.combatant_states c,
      LATERAL jsonb_array_elements(coalesce(c.conditions,'[]'::jsonb)) condition(value)
     WHERE c.room_id=v_room AND c.encounter_id=v_encounter.encounter_id
       AND c.actor_id=v_pc_one::text
       AND condition.value->>'condition_id'='hidden'
       AND condition.value->>'applied_by'='rogue-cunning-action-hide-2014'
  ) THEN
    RAISE EXCEPTION 'S02_ROGUE_CUNNING_HIDE_CONDITION_NOT_APPLIED';
  END IF;
  v_encounter_revision:=(v_unavailable->>'encounter_revision')::bigint;
  v_turn_revision:=(v_unavailable->>'turn_revision')::bigint;
  UPDATE gm_combat.combatant_states SET conditions='[]'::jsonb,
    state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_pc_one::text;
  UPDATE gm_combat.turn_economy
     SET bonus_action_used=false,cunning_action_used=false,disengage_active=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING revision INTO v_turn_revision;

  v_unavailable:=public.s02_rogue_cunning_action_v1(
    'GME2E16','fixture-invite-16','75200000-0000-4000-8000-000000000008',
    v_encounter_revision,v_turn_revision,'disengage'
  );
  IF v_unavailable->>'status'<>'committed'
     OR v_unavailable->>'disengage_active'<>'true'
     OR v_unavailable->>'bonus_action_used'<>'true' THEN
    RAISE EXCEPTION 'S02_ROGUE_CUNNING_DISENGAGE_NOT_COMMITTED: %',v_unavailable;
  END IF;
  v_encounter_revision:=(v_unavailable->>'encounter_revision')::bigint;
  -- Isolate subsequent Dash/turn-economy assertions from this Disengage proof.
  UPDATE gm_combat.turn_economy
     SET bonus_action_used=false,cunning_action_used=false,disengage_active=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING revision INTO v_turn_revision;

  -- Incapacitation prevents a bonus action; rejection must not spend the turn resource.
  UPDATE gm_combat.combatant_states
     SET conditions='[{"condition_id":"stunned"}]'::jsonb,
         state_revision=state_revision+1
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_pc_one::text;
  v_denied:=public.s02_rogue_cunning_action_v1(
    'GME2E16','fixture-invite-16','75200000-0000-4000-8000-000000000011',
    v_encounter_revision,v_turn_revision,'dash'
  );
  IF v_denied->>'status'<>'rejected'
     OR v_denied->>'error_code'<>'S02_CUNNING_ACTION_INCAPACITATED'
     OR (SELECT bonus_action_used FROM gm_combat.turn_economy
          WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id) THEN
    RAISE EXCEPTION 'S02_ROGUE_CUNNING_INCAPACITATED_ACTION_NOT_BLOCKED: %',v_denied;
  END IF;
  UPDATE gm_combat.combatant_states
     SET conditions='[]'::jsonb,state_revision=state_revision+1
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_pc_one::text;

  -- Cunning Action: Dash spends the bonus action and adds the Rogue's walking speed once.
  v_before_remaining:=20;
  v_dash:=public.s02_rogue_cunning_action_v1(
    'GME2E16','fixture-invite-16','75200000-0000-4000-8000-000000000009',
    v_encounter_revision,v_turn_revision,'dash'
  );
  IF v_dash->>'status'<>'committed'
     OR (v_dash->>'dash_movement_ft')::integer<>30
     OR (v_dash->>'movement_remaining_ft')::integer<>v_before_remaining+30
     OR v_dash->>'bonus_action_used'<>'true' THEN
    RAISE EXCEPTION 'S02_ROGUE_CUNNING_DASH_COMMIT_INVALID: %',v_dash;
  END IF;
  v_encounter_revision:=(v_dash->>'encounter_revision')::bigint;
  v_turn_revision:=(v_dash->>'turn_revision')::bigint;
  v_turn_state:=public.s02_get_player_turn_state_v1('GME2E16','fixture-invite-16');
  IF v_turn_state->>'status'<>'ok'
     OR v_turn_state->>'bonus_action_used'<>'true'
     OR v_turn_state->>'cunning_action_used'<>'true'
     OR (v_turn_state->>'movement_remaining_ft')::integer<>50
     OR (v_turn_state->>'turn_revision')::bigint<>v_turn_revision THEN
    RAISE EXCEPTION 'S02_ROGUE_CUNNING_PLAYER_TURN_READ_NOT_UPDATED: %',v_turn_state;
  END IF;

  v_dash_duplicate:=public.s02_rogue_cunning_action_v1(
    'GME2E16','fixture-invite-16','75200000-0000-4000-8000-000000000009',
    (v_encounter_revision-1),(v_turn_revision-1),'dash'
  );
  IF v_dash_duplicate->>'status'<>'committed'
     OR v_dash_duplicate->>'idempotent_replay'<>'true'
     OR (v_dash_duplicate->>'movement_remaining_ft')::integer<>50 THEN
    RAISE EXCEPTION 'S02_ROGUE_CUNNING_DASH_IDEMPOTENCY_FAILED: %',v_dash_duplicate;
  END IF;

  v_denied:=public.s02_rogue_cunning_action_v1(
    'GME2E16','fixture-invite-16','75200000-0000-4000-8000-000000000010',
    v_encounter_revision,v_turn_revision,'dash'
  );
  IF v_denied->>'status'<>'rejected'
     OR v_denied->>'error_code'<>'S02_CUNNING_ACTION_BONUS_ACTION_SPENT' THEN
    RAISE EXCEPTION 'S02_ROGUE_CUNNING_SECOND_BONUS_ACTION_ACCEPTED: %',v_denied;
  END IF;

  -- Advancing a turn must preserve Rage continuation and reset Sneak Attack.
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  SELECT actor_id INTO v_active_actor FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  IF v_active_actor<>v_pc_one::text THEN
    RAISE EXCEPTION 'S02_ROGUE_CUNNING_LIFECYCLE_FIXTURE_ACTOR_NOT_PC1: %',v_active_actor;
  END IF;
  UPDATE gm_combat.combatant_states
     SET resource_snapshot=coalesce(resource_snapshot,'{}'::jsonb)||jsonb_build_object(
       'barbarian_rage',jsonb_build_object(
         'active',true,'benefits_active',true,'started_round',1,
         'hostile_attack_since_turn_start',true,'damage_taken_since_turn_start',false
       )
     ),
         state_revision=state_revision+1
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_pc_one::text;
  UPDATE gm_combat.turn_economy
     SET sneak_attack_used=true,action_spell_cast=true,
         bonus_action_spell_cast=true,leveled_spell_cast=true
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_advance:=public.gm_v5_advance_turn_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_gm,gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),
    'rogue-cunning-lifecycle-advance','sha256:'||repeat('a',64)
  );
  IF v_advance->>'status'<>'committed' THEN
    RAISE EXCEPTION 'S02_ROGUE_CUNNING_TURN_ADVANCE_FAILED: %',v_advance;
  END IF;
  SELECT sneak_attack_used INTO v_sneak_attack_reset
    FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  SELECT resource_snapshot->'barbarian_rage' INTO v_rage_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_pc_one::text;
  SELECT jsonb_build_object(
       'action_spell_cast',action_spell_cast,
       'bonus_action_spell_cast',bonus_action_spell_cast,
       'leveled_spell_cast',leveled_spell_cast
     ) INTO v_spell_flags
    FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  IF coalesce(v_sneak_attack_reset,true)<>false
     OR v_rage_state->>'active'<>'true'
     OR v_rage_state->>'hostile_attack_since_turn_start'<>'false'
     OR v_rage_state->>'damage_taken_since_turn_start'<>'false'
     OR v_spell_flags->>'action_spell_cast'<>'false'
     OR v_spell_flags->>'bonus_action_spell_cast'<>'false'
     OR v_spell_flags->>'leveled_spell_cast'<>'false' THEN
    RAISE EXCEPTION 'S02_ROGUE_CUNNING_TURN_ADVANCE_REGRESSED_CLASS_LIFECYCLE: sneak=% rage=% spell=%',
      v_sneak_attack_reset,v_rage_state,v_spell_flags;
  END IF;

  RAISE NOTICE 'PASS: player-owned movement, 2014 diagonal costs, collision/wall checks, idempotency, Cunning Action Dash and Rage/Sneak Attack turn lifecycle are authoritative; Hide/Disengage fail closed.';
END;
$rogue_cunning_movement$;

ROLLBACK;
