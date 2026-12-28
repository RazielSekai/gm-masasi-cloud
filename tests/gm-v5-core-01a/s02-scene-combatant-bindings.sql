-- V5 scene token -> authoritative combatant binding acceptance.
-- Run after active V5 combatants and the scene token binding migration.
BEGIN;

DO $scene_combatant_bindings$
DECLARE
  v_room uuid := '16000000-0000-4000-8000-000000000001';
  v_pc_one uuid := '16400000-0000-4000-8000-000000000001';
  v_pc_two uuid := '16400000-0000-4000-8000-000000000002';
  v_gm_user uuid := '71000000-0000-4000-8000-000000000001';
  v_player_user uuid := '71000000-0000-4000-8000-000000000002';
  v_encounter gm_combat.encounters%ROWTYPE;
  v_npc_one text;
  v_npc_two text;
  v_roster jsonb;
  v_scene jsonb;
  v_saved jsonb;
  v_read jsonb;
  v_player_read jsonb;
  v_caught boolean;
BEGIN
  IF to_regprocedure('public.s02_scene_actor_roster_v1(text,text,text)') IS NULL
     OR to_regprocedure('public.s02_scene_read_gm_v1(text,text,text)') IS NULL
     OR to_regprocedure('public.s02_scene_save_v1(text,text,text,uuid,bigint,jsonb)') IS NULL
     OR to_regclass('gm_combat.combatant_states') IS NULL THEN
    RAISE EXCEPTION 'S02_SCENE_COMBATANT_BINDING_SURFACE_MISSING';
  END IF;

  -- S-02 room membership is auth-user -> dnd_players member, even for a GM
  -- who is also a player in this shared room.
  INSERT INTO auth.users(id) VALUES(v_gm_user),(v_player_user) ON CONFLICT(id) DO NOTHING;
  INSERT INTO gm_s02.bindings(room_id,member_id,user_id)
  VALUES(v_room,v_pc_one,v_gm_user),(v_room,v_pc_two,v_player_user)
  ON CONFLICT(member_id) DO UPDATE SET
    room_id=EXCLUDED.room_id,user_id=EXCLUDED.user_id;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room AND status='active';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'S02_SCENE_COMBATANT_ACTIVE_ENCOUNTER_MISSING';
  END IF;

  SELECT min(actor_id) FILTER (WHERE actor_type='npc'),
         max(actor_id) FILTER (WHERE actor_type='npc')
    INTO v_npc_one,v_npc_two
    FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  IF v_npc_one IS NULL OR v_npc_two IS NULL OR v_npc_one=v_npc_two THEN
    RAISE EXCEPTION 'S02_SCENE_COMBATANT_NPC_FIXTURE_INVALID: %, %',v_npc_one,v_npc_two;
  END IF;

  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub',v_gm_user::text,true);
  IF (SELECT count(*) FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc_one AND user_id=v_gm_user)<>1 THEN
    RAISE EXCEPTION 'S02_SCENE_COMBATANT_GM_MEMBERSHIP_FIXTURE_INVALID';
  END IF;

  v_roster:=public.s02_scene_actor_roster_v1(
    'GME2E16','fixture-invite-16','fixture-gm-16'
  );
  IF v_roster->>'status'<>'ok'
     OR (v_roster->>'encounter_id')::uuid<>v_encounter.encounter_id
     OR (SELECT count(*) FROM jsonb_array_elements(v_roster->'actors') a(value))<>4
     OR NOT EXISTS (
       SELECT 1 FROM jsonb_array_elements(v_roster->'actors') a(value)
        WHERE a.value->>'actor_id'=v_pc_one::text AND a.value->>'actor_type'='player'
     )
     OR NOT EXISTS (
       SELECT 1 FROM jsonb_array_elements(v_roster->'actors') a(value)
        WHERE a.value->>'actor_id'=v_npc_one AND a.value->>'actor_type'='npc'
     ) THEN
    RAISE EXCEPTION 'S02_SCENE_COMBATANT_ROSTER_PROJECTION_INVALID: %',v_roster;
  END IF;

  v_scene:=jsonb_build_object(
    'schemaVersion',1,
    'generatorVersion','1.0.0',
    'type','han',
    'seed','SCENE-COMBAT-BIND-001',
    'width',40,
    'height',28,
    'settings',jsonb_build_object('grid',true,'labels',true,'vignette',true),
    'geometry',jsonb_build_object(
      'building',jsonb_build_object(),
      'hall',jsonb_build_object(),
      'kitchen',jsonb_build_object(),
      'store',jsonb_build_object(),
      'walls','[]'::jsonb,
      'doors','[]'::jsonb,
      'windows','[]'::jsonb,
      'bar',jsonb_build_object(),
      'stools','[]'::jsonb,
      'fireplace',jsonb_build_object(),
      'oven',jsonb_build_object(),
      'tables','[]'::jsonb,
      'rugs','[]'::jsonb,
      'stairs','[]'::jsonb,
      'barrels','[]'::jsonb
    ),
    'entities',jsonb_build_array(
      jsonb_build_object('id','e-1','kind','pc','name','Raziel','x',5,'y',6,'actorId',v_pc_one::text),
      jsonb_build_object('id','e-2','kind','pc','name','Nero','x',7,'y',6,'actorId',v_pc_two::text),
      jsonb_build_object('id','e-3','kind','enemy','name','Düşman 1','x',12,'y',8,'actorId',v_npc_one)
    ),
    'meta',jsonb_build_object('nextId',4,'combatEncounterId',v_encounter.encounter_id::text)
  );

  v_saved:=public.s02_scene_save_v1(
    'GME2E16','fixture-invite-16','fixture-gm-16',
    '75000000-0000-4000-8000-000000000001',0,v_scene
  );
  IF v_saved->>'status'<>'saved' OR (v_saved->>'revision')::integer<>1 THEN
    RAISE EXCEPTION 'S02_SCENE_COMBATANT_BOUND_SAVE_FAILED: %',v_saved;
  END IF;

  v_read:=public.s02_scene_read_gm_v1('GME2E16','fixture-invite-16','fixture-gm-16');
  IF v_read->>'status'<>'ok'
     OR v_read->'scene'->'meta'->>'combatEncounterId'<>v_encounter.encounter_id::text
     OR v_read->'scene'->'entities'->0->>'actorId'<>v_pc_one::text
     OR v_read->'scene'->'entities'->2->>'actorId'<>v_npc_one THEN
    RAISE EXCEPTION 'S02_SCENE_COMBATANT_BINDING_READBACK_INVALID: %',v_read;
  END IF;

  -- The shared player projection must not reveal internal actor or encounter IDs.
  PERFORM set_config('request.jwt.claim.sub',v_player_user::text,true);
  v_player_read:=public.s02_scene_read_v1('GME2E16','fixture-invite-16');
  IF v_player_read->>'status'<>'ok'
     OR (v_player_read->'scene'->'meta') ? 'combatEncounterId'
     OR EXISTS (
       SELECT 1
         FROM jsonb_array_elements(v_player_read->'scene'->'entities') entity(value)
        WHERE entity.value ? 'actorId'
     ) THEN
    RAISE EXCEPTION 'S02_SCENE_PLAYER_READ_EXPOSED_COMBATANT_IDS: %',v_player_read;
  END IF;

  v_caught:=false;
  BEGIN
    PERFORM public.s02_scene_read_gm_v1(
      'GME2E16','fixture-invite-16','wrong-gm-key'
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_SCENE_GM_PERMISSION_REQUIRED';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_SCENE_GM_READ_ACCEPTED_INVALID_KEY'; END IF;
  PERFORM set_config('request.jwt.claim.sub',v_gm_user::text,true);

  -- A player or NPC can have only one map token in the same scene.
  v_caught:=false;
  BEGIN
    v_scene:=jsonb_set(v_scene,'{entities,1,actorId}',to_jsonb(v_pc_one::text),true);
    PERFORM public.s02_scene_save_v1(
      'GME2E16','fixture-invite-16','fixture-gm-16',
      '75000000-0000-4000-8000-000000000002',1,v_scene
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_SCENE_ACTOR_BINDING_DUPLICATE_ACTOR';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_SCENE_DUPLICATE_ACTOR_BINDING_ACCEPTED'; END IF;

  -- A syntactically plausible NPC ID is not accepted unless the active
  -- encounter's authoritative combatant table contains it.
  v_scene:=jsonb_build_object(
    'schemaVersion',1,'generatorVersion','1.0.0','type','han','seed','SCENE-COMBAT-BIND-002',
    'width',40,'height',28,
    'settings',jsonb_build_object('grid',true,'labels',true,'vignette',true),
    'geometry',jsonb_build_object(
      'building',jsonb_build_object(),'hall',jsonb_build_object(),'kitchen',jsonb_build_object(),
      'store',jsonb_build_object(),'walls','[]'::jsonb,'doors','[]'::jsonb,'windows','[]'::jsonb,
      'bar',jsonb_build_object(),'stools','[]'::jsonb,'fireplace',jsonb_build_object(),
      'oven',jsonb_build_object(),'tables','[]'::jsonb,'rugs','[]'::jsonb,
      'stairs','[]'::jsonb,'barrels','[]'::jsonb
    ),
    'entities',jsonb_build_array(
      jsonb_build_object('id','e-1','kind','enemy','name','Sahte NPC','x',3,'y',4,'actorId','npc:not-in-current-encounter')
    ),
    'meta',jsonb_build_object('nextId',2,'combatEncounterId',v_encounter.encounter_id::text)
  );
  v_caught:=false;
  BEGIN
    PERFORM public.s02_scene_save_v1(
      'GME2E16','fixture-invite-16','fixture-gm-16',
      '75000000-0000-4000-8000-000000000003',1,v_scene
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_SCENE_ACTOR_BINDING_COMBATANT_NOT_FOUND_OR_KIND_MISMATCH';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_SCENE_NONEXISTENT_NPC_BINDING_ACCEPTED'; END IF;

  -- A valid combatant ID with the wrong token kind is rejected as well.
  v_scene:=jsonb_build_object(
    'schemaVersion',1,'generatorVersion','1.0.0','type','han','seed','SCENE-COMBAT-BIND-003',
    'width',40,'height',28,
    'settings',jsonb_build_object('grid',true,'labels',true,'vignette',true),
    'geometry',jsonb_build_object(
      'building',jsonb_build_object(),'hall',jsonb_build_object(),'kitchen',jsonb_build_object(),
      'store',jsonb_build_object(),'walls','[]'::jsonb,'doors','[]'::jsonb,'windows','[]'::jsonb,
      'bar',jsonb_build_object(),'stools','[]'::jsonb,'fireplace',jsonb_build_object(),
      'oven',jsonb_build_object(),'tables','[]'::jsonb,'rugs','[]'::jsonb,
      'stairs','[]'::jsonb,'barrels','[]'::jsonb
    ),
    'entities',jsonb_build_array(
      jsonb_build_object('id','e-1','kind','pc','name','Sahte PC türü','x',3,'y',4,'actorId',v_npc_one)
    ),
    'meta',jsonb_build_object('nextId',2,'combatEncounterId',v_encounter.encounter_id::text)
  );
  v_caught:=false;
  BEGIN
    PERFORM public.s02_scene_save_v1(
      'GME2E16','fixture-invite-16','fixture-gm-16',
      '75000000-0000-4000-8000-000000000004',1,v_scene
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_SCENE_ACTOR_BINDING_COMBATANT_NOT_FOUND_OR_KIND_MISMATCH';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_SCENE_COMBATANT_KIND_MISMATCH_ACCEPTED'; END IF;

  -- A scene bound to a previous encounter cannot be silently reused by a
  -- different active encounter, even when actor IDs happen to overlap.
  v_scene:=v_read->'scene';
  v_scene:=jsonb_set(
    v_scene,'{meta,combatEncounterId}',
    to_jsonb('30000000-0000-4000-8000-000000000099'::text),true
  );
  v_caught:=false;
  BEGIN
    PERFORM public.s02_scene_save_v1(
      'GME2E16','fixture-invite-16','fixture-gm-16',
      '75000000-0000-4000-8000-000000000005',1,v_scene
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_SCENE_ACTOR_BINDING_ENCOUNTER_MISMATCH';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_SCENE_STALE_ENCOUNTER_BINDING_ACCEPTED'; END IF;

  -- The roster is deliberately GM-only; a wrong GM key never receives IDs.
  v_caught:=false;
  BEGIN
    PERFORM public.s02_scene_actor_roster_v1(
      'GME2E16','fixture-invite-16','wrong-gm-key'
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_SCENE_GM_PERMISSION_REQUIRED';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_SCENE_ACTOR_ROSTER_EXPOSED_WITHOUT_GM_KEY'; END IF;

  RAISE NOTICE 'PASS: GM scene tokens bind uniquely to active room combatants; invalid, stale, duplicate and wrong-kind actor IDs are rejected.';
END;
$scene_combatant_bindings$;

ROLLBACK;
