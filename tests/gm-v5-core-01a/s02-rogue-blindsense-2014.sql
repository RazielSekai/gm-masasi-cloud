-- D&D 5e 2014 Rogue Blindsense privacy and range acceptance.
BEGIN;
DO $rogue_blindsense$
DECLARE
  v_room uuid:='16000000-0000-4000-8000-000000000001';
  v_pc_one uuid:='16400000-0000-4000-8000-000000000001';
  v_pc_two uuid:='16400000-0000-4000-8000-000000000002';
  v_user_one uuid:='71000000-0000-4000-8000-000000000001';
  v_user_two uuid:='71000000-0000-4000-8000-000000000002';
  v_goblin text:='npc:goblin-scout';
  v_room_row public.dnd_rooms%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_rogue jsonb;
  v_fighter jsonb;
  v_scene jsonb;
  v_revision bigint;
  v_result jsonb;
BEGIN
  IF to_regprocedure('public.s02_get_rogue_blindsense_2014(text,text)') IS NULL THEN
    RAISE EXCEPTION 'S02_ROGUE_BLINDSENSE_RPC_MISSING';
  END IF;
  IF NOT has_function_privilege('authenticated','public.s02_get_rogue_blindsense_2014(text,text)','EXECUTE')
     OR has_function_privilege('anon','public.s02_get_rogue_blindsense_2014(text,text)','EXECUTE')
     OR has_table_privilege('authenticated','gm_combat.combatant_states','SELECT') THEN
    RAISE EXCEPTION 'S02_ROGUE_BLINDSENSE_ACL_INVALID';
  END IF;

  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND status='active'
   ORDER BY updated_at DESC,created_at DESC,encounter_id LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_ROGUE_BLINDSENSE_ENCOUNTER_FIXTURE_MISSING'; END IF;
  INSERT INTO auth.users(id) VALUES(v_user_one),(v_user_two) ON CONFLICT(id) DO NOTHING;

  v_rogue:=jsonb_build_object(
    'name','Blindsense Rogue','class','Rogue','level',14,'race','Human','size','Medium',
    'hp',20,'maxHp',20,'abilityScores',jsonb_build_object('str',10,'dex',16,'con',14,'int',12,'wis',12,'cha',10),
    'classSkillProficiencies',jsonb_build_array('acrobatics','athletics','insight','stealth'),
    'classChoices',jsonb_build_object('rogue',jsonb_build_object('expertise',jsonb_build_array('stealth','insight'))),
    'conditions','[]'::jsonb
  );
  v_fighter:=jsonb_build_object(
    'name','Other Player','class','Fighter','level',5,'race','Human','size','Medium',
    'hp',20,'maxHp',20,'abilityScores',jsonb_build_object('str',16,'dex',12,'con',14,'int',10,'wis',10,'cha',10),
    'conditions','[]'::jsonb
  );

  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  UPDATE public.dnd_players SET character=v_rogue WHERE id=v_pc_two AND room_id=v_room AND role='player';
  UPDATE public.dnd_players SET character=v_fighter WHERE id=v_pc_one AND room_id=v_room AND role='player';
  PERFORM set_config('gm_combat.hp_write_authorized','off',true);

  UPDATE gm_s02.bindings SET revision=revision+1,approved_revision=revision+1,approved_sheet=v_rogue
   WHERE room_id=v_room AND member_id=v_pc_two AND user_id=v_user_two
   RETURNING revision INTO v_revision;
  IF v_revision IS NULL THEN RAISE EXCEPTION 'S02_ROGUE_BLINDSENSE_BINDING_MISSING'; END IF;
  UPDATE gm_s02.bindings SET revision=revision+1,approved_revision=revision+1,approved_sheet=v_fighter
   WHERE room_id=v_room AND member_id=v_pc_one AND user_id=v_user_one;

  UPDATE gm_combat.combatant_states SET hit_points=20,maximum_hit_points=20,
    source_revision=v_revision,sheet_snapshot=v_rogue,conditions='[]'::jsonb,
    state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  UPDATE gm_combat.combatant_states SET conditions=jsonb_build_array(jsonb_build_object('condition_id','invisible')),
    state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_goblin;

  v_scene:=jsonb_build_object(
    'schemaVersion','1','generatorVersion','1.0.0','type','zindan',
    'seed','rogue-blindsense-2014','width',20,'height',20,
    'settings',jsonb_build_object('grid',true),
    'meta',jsonb_build_object('combatEncounterId',v_encounter.encounter_id::text),
    'geometry',jsonb_build_object('grid',to_jsonb(array_fill(repeat('.',20),ARRAY[20]))),
    'entities',jsonb_build_array(
      jsonb_build_object('id','rogue-token','kind','pc','x',0,'y',0,'actorId',v_pc_two::text),
      jsonb_build_object('id','goblin-token','kind','enemy','x',2,'y',0,'actorId',v_goblin)
    )
  );
  INSERT INTO gm_scene.room_scenes(room_id,revision,scene_json,scene_digest,updated_by)
  VALUES(v_room,1,v_scene,repeat('e',64),v_user_two)
  ON CONFLICT(room_id) DO UPDATE SET revision=gm_scene.room_scenes.revision+1,
    scene_json=EXCLUDED.scene_json,scene_digest=EXCLUDED.scene_digest,updated_by=EXCLUDED.updated_by,
    updated_at=clock_timestamp();

  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub',v_user_one::text,true);
  v_result:=public.s02_get_rogue_blindsense_2014('GME2E16','fixture-invite-16');
  IF v_result->>'status'<>'not_eligible' OR jsonb_array_length(v_result->'targets')<>0 THEN
    RAISE EXCEPTION 'S02_ROGUE_BLINDSENSE_HIDDEN_POSITION_LEAKED_TO_NON_ROGUE: %',v_result;
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  v_result:=public.s02_get_rogue_blindsense_2014('GME2E16','fixture-invite-16');
  IF v_result->>'status'<>'ok' OR jsonb_array_length(v_result->'targets')<>1
     OR v_result #>> '{targets,0,actor_id}'<>v_goblin
     OR (v_result #>> '{targets,0,distance_feet}')::integer<>10
     OR (v_result #>> '{targets,0,x}')::integer<>2 THEN
    RAISE EXCEPTION 'S02_ROGUE_BLINDSENSE_INVISIBLE_WITHIN_10_FT_NOT_DETECTED: %',v_result;
  END IF;

  UPDATE gm_combat.combatant_states SET conditions=jsonb_build_array(jsonb_build_object('condition_id','deafened')),
    state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  v_result:=public.s02_get_rogue_blindsense_2014('GME2E16','fixture-invite-16');
  IF v_result->>'status'<>'none' OR v_result->>'reason'<>'deafened'
     OR jsonb_array_length(v_result->'targets')<>0 THEN
    RAISE EXCEPTION 'S02_ROGUE_BLINDSENSE_IGNORED_DEAFENED_CONDITION: %',v_result;
  END IF;

  UPDATE gm_combat.combatant_states SET conditions='[]'::jsonb,
    state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  UPDATE gm_combat.combatant_states SET conditions='[]'::jsonb,
    state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_goblin;
  v_scene:=jsonb_set(v_scene,'{entities,1,x}','3'::jsonb,true);
  UPDATE gm_scene.room_scenes SET scene_json=v_scene,revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room;
  v_result:=public.s02_get_rogue_blindsense_2014('GME2E16','fixture-invite-16');
  IF v_result->>'status'<>'none' OR jsonb_array_length(v_result->'targets')<>0 THEN
    RAISE EXCEPTION 'S02_ROGUE_BLINDSENSE_DETECTED_BEYOND_10_FT: %',v_result;
  END IF;

  RAISE NOTICE 'PASS: Blindsense reveals hidden/invisible enemy location at 10 feet only to the bound level-14+ Rogue who can hear; no party-wide leak, deafened blocks hearing, 15 feet is out of range.';
END;
$rogue_blindsense$;
ROLLBACK;
