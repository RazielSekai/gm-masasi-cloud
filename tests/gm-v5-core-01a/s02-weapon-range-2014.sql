-- D&D 5e 2014 authoritative ranged/thrown weapon range acceptance.
-- Requires the mixed V4 + S-02 + V5 fixture and the scene-grid distance owner.
DO $weapon_range$
DECLARE
  v_room uuid := '16000000-0000-4000-8000-000000000001';
  v_pc_one uuid := '16400000-0000-4000-8000-000000000001';
  v_pc_two uuid := '16400000-0000-4000-8000-000000000002';
  v_goblin text := 'npc:goblin-scout';
  v_gm_user uuid := '71000000-0000-4000-8000-000000000001';
  v_room_row public.dnd_rooms%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_pc_one_sheet jsonb;
  v_pc_two_sheet jsonb;
  v_weapon_snapshot jsonb;
  v_inventory_one jsonb;
  v_inventory_two jsonb;
  v_ammunition jsonb;
  v_scene jsonb;
  v_result jsonb;
  v_gm_message_id bigint;
  v_marker text;
  v_turn_index integer;
  v_caught boolean;
BEGIN
  IF to_regprocedure('public.s02_roll_gm_weapon_attack_v1(text,text,integer)') IS NULL
     OR to_regprocedure('gm_s02.scene_grid_distance_internal_2014(uuid,uuid,text,text)') IS NULL THEN
    RAISE EXCEPTION 'S02_WEAPON_RANGE_REQUIRED_FUNCTIONS_MISSING';
  END IF;
  IF NOT has_function_privilege('authenticated',
       'public.s02_roll_gm_weapon_attack_v1(text,text,integer)','EXECUTE')
     OR has_function_privilege('anon',
       'public.s02_roll_gm_weapon_attack_v1(text,text,integer)','EXECUTE') THEN
    RAISE EXCEPTION 'S02_WEAPON_RANGE_ATTACK_RPC_PRIVILEGE_BOUNDARY_INVALID';
  END IF;

  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND status='active'
   ORDER BY updated_at DESC LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_WEAPON_RANGE_ACTIVE_ENCOUNTER_MISSING'; END IF;

  SELECT character INTO v_pc_one_sheet
    FROM public.dnd_players WHERE id=v_pc_one AND room_id=v_room AND role='player' FOR UPDATE;
  SELECT character INTO v_pc_two_sheet
    FROM public.dnd_players WHERE id=v_pc_two AND room_id=v_room AND role='player' FOR UPDATE;
  IF v_pc_one_sheet IS NULL OR v_pc_two_sheet IS NULL THEN
    RAISE EXCEPTION 'S02_WEAPON_RANGE_PLAYER_FIXTURE_MISSING';
  END IF;

  v_weapon_snapshot:=jsonb_build_object(
    'id','phb:shortbow',
    'name','Kısa Yay',
    'weaponSourceName','Shortbow',
    'category','weapon',
    'weaponCategory','Basit',
    'weaponKindCode','R',
    'damage','1d6',
    'damageType','piercing',
    'properties',jsonb_build_array('A','2H'),
    'range','80/320',
    'magical',false
  );
  v_ammunition:=jsonb_build_object(
    'instanceId','ammo-range-arrows',
    'catalogId','phb:arrows-20',
    'name','Ok (20)',
    'quantity',20,
    'equippedSlot','',
    'snapshot',jsonb_build_object(
      'id','phb:arrows-20',
      'name','Ok (20)',
      'weaponSourceName','Arrows (20)',
      'category','ammunition'
    )
  );

  v_inventory_one:=jsonb_build_object(
    'version',1,'weaponMode','ranged',
    'currency',jsonb_build_object('cp',0,'sp',0,'ep',0,'gp',0,'pp',0),
    'items',jsonb_build_array(
      jsonb_build_object(
        'instanceId','weapon-range-shortbow-pc1',
        'catalogId','phb:shortbow',
        'name','Kısa Yay',
        'quantity',1,
        'equippedSlot','rangedWeapon',
        'twoHanded',true,
        'snapshot',v_weapon_snapshot
      ),
      v_ammunition
    )
  );
  v_inventory_two:=jsonb_set(
    v_inventory_one,
    '{items,0,instanceId}',
    to_jsonb('weapon-range-shortbow-pc2'::text),
    true
  );
  v_inventory_two:=jsonb_set(
    v_inventory_two,
    '{items,1,instanceId}',
    to_jsonb('ammo-range-arrows-pc2'::text),
    true
  );

  v_pc_one_sheet:=v_pc_one_sheet||jsonb_build_object(
    'class','Ranger','race','Human','size','Medium','level',4,
    'abilityScores',jsonb_build_object('str',10,'dex',16,'con',14,'int',10,'wis',12,'cha',14),
    'weaponProficiencies',jsonb_build_array('Kısa Yay','Shortbow'),
    'classWeaponProficiencies','[]'::jsonb,
    'inventoryState',v_inventory_one
  );
  v_pc_two_sheet:=v_pc_two_sheet||jsonb_build_object(
    'class','Ranger','race','Human','size','Medium','level',4,
    'abilityScores',jsonb_build_object('str',10,'dex',16,'con',14,'int',10,'wis',12,'cha',14),
    'weaponProficiencies',jsonb_build_array('Kısa Yay','Shortbow'),
    'classWeaponProficiencies','[]'::jsonb,
    'inventoryState',v_inventory_two
  );

  UPDATE public.dnd_players SET character=v_pc_one_sheet
   WHERE id=v_pc_one AND room_id=v_room AND role='player';
  UPDATE public.dnd_players SET character=v_pc_two_sheet
   WHERE id=v_pc_two AND room_id=v_room AND role='player';
  UPDATE gm_s02.bindings SET approved_sheet=v_pc_one_sheet
   WHERE room_id=v_room AND member_id=v_pc_one;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_WEAPON_RANGE_PC1_APPROVAL_MISSING'; END IF;
  UPDATE gm_s02.bindings SET approved_sheet=v_pc_two_sheet
   WHERE room_id=v_room AND member_id=v_pc_two;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_WEAPON_RANGE_PC2_APPROVAL_MISSING'; END IF;

  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=v_pc_one_sheet,
         resource_snapshot=coalesce(resource_snapshot,'{}'::jsonb)||jsonb_build_object('inventoryState',v_inventory_one),
         source_revision=(SELECT revision FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc_one),
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_one::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_WEAPON_RANGE_PC1_COMBATANT_MISSING'; END IF;
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=v_pc_two_sheet,
         resource_snapshot=coalesce(resource_snapshot,'{}'::jsonb)||jsonb_build_object('inventoryState',v_inventory_two),
         source_revision=(SELECT revision FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc_two),
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_WEAPON_RANGE_PC2_COMBATANT_MISSING'; END IF;
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=coalesce(sheet_snapshot,'{}'::jsonb)||jsonb_build_object('size','Medium'),
         hit_points=500,maximum_hit_points=500,armor_class=30,
         conditions='[]'::jsonb,state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_goblin;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_WEAPON_RANGE_TARGET_COMBATANT_MISSING'; END IF;

  -- A server-owned grid is required. The helper uses closest occupied squares,
  -- not client-supplied distance or an invented estimate.
  v_scene:=jsonb_build_object(
    'schemaVersion',1,'generatorVersion','1.0.0','type','zindan',
    'seed','weapon-range-2014-acceptance','width',80,'height',24,
    'settings',jsonb_build_object('grid',true),
    'meta',jsonb_build_object('combatEncounterId',v_encounter.encounter_id::text,'nextId',4),
    'geometry',jsonb_build_object('grid','[]'::jsonb),
    'entities',jsonb_build_array(
      jsonb_build_object('id','pc-one','kind','pc','name','PC 1','x',5,'y',5,'actorId',v_pc_one::text),
      jsonb_build_object('id','pc-two','kind','pc','name','PC 2','x',5,'y',15,'actorId',v_pc_two::text),
      jsonb_build_object('id','goblin','kind','enemy','name','Goblin','x',70,'y',5,'actorId',v_goblin)
    )
  );
  INSERT INTO gm_scene.room_scenes(room_id,revision,scene_json,scene_digest,updated_by)
  VALUES(v_room,1,v_scene,repeat('a',64),v_gm_user)
  ON CONFLICT(room_id) DO UPDATE
    SET revision=gm_scene.room_scenes.revision+1,
        scene_json=EXCLUDED.scene_json,
        scene_digest=EXCLUDED.scene_digest,
        updated_by=EXCLUDED.updated_by,
        updated_at=clock_timestamp();

  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub',v_gm_user::text,true);

  -- Select PC 1 as the active actor.
  SELECT (entry.ordinality-1)::integer INTO v_turn_index
    FROM gm_combat.encounters e,
         jsonb_array_elements(e.initiative_state->'order') WITH ORDINALITY entry(value,ordinality)
   WHERE e.room_id=v_room AND e.encounter_id=v_encounter.encounter_id
     AND entry.value->>'actor_id'=v_pc_one::text;
  IF v_turn_index IS NULL THEN RAISE EXCEPTION 'S02_WEAPON_RANGE_PC1_NOT_IN_INITIATIVE'; END IF;
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(
       jsonb_set(initiative_state,'{current_actor_id}',to_jsonb(v_pc_one::text),true),
       '{turn_index}',to_jsonb(v_turn_index),true
     ),revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  UPDATE gm_combat.turn_economy
     SET actor_id=v_pc_one::text,turn_index=v_turn_index,
         action_used=false,bonus_action_used=false,reaction_used=false,
         two_weapon_attack_eligible=false,attack_action_weapon_instance_id=NULL,
         attack_action_attacks_total=1,attack_action_attacks_remaining=1,
         attack_action_loading_weapon_ids=ARRAY[]::text[],
         attack_action_weapon_instance_ids=ARRAY[]::text[],
         sneak_attack_used=false,revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_WEAPON_RANGE_PC1_TURN_BUDGET_MISSING'; END IF;

  -- Missing scene must fail closed before a roll receipt or action is created.
  DELETE FROM gm_scene.room_scenes WHERE room_id=v_room;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm',
    'Kısa Yay ile hedefe saldır. '||
    format('[[SALDIRI_ISTEGI:%s:%s:%s:normal]]',v_pc_one::text,v_goblin,'weapon-range-shortbow-pc1'),
    'party')
  RETURNING id INTO v_gm_message_id;
  PERFORM set_config('request.jwt.claim.sub',v_pc_one::text,true);
  v_caught:=false;
  BEGIN
    PERFORM public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_ATTACK_RANGED_GRID_DISTANCE_UNAVAILABLE';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_WEAPON_RANGE_ACCEPTED_ATTACK_WITHOUT_SCENE_GRID'; END IF;
  IF EXISTS (SELECT 1 FROM gm_s02.roll_requests
      WHERE room_id=v_room AND member_id=v_pc_one AND gm_message_id=v_gm_message_id AND request_kind='attack')
     OR (SELECT action_used FROM gm_combat.turn_economy
          WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_one::text) THEN
    RAISE EXCEPTION 'S02_WEAPON_RANGE_MISSING_GRID_CREATED_RECEIPT_OR_SPENT_ACTION';
  END IF;

  -- Reinstall the grid. 325 ft is beyond the Shortbow's 320 ft long range.
  INSERT INTO gm_scene.room_scenes(room_id,revision,scene_json,scene_digest,updated_by)
  VALUES(v_room,2,v_scene,repeat('b',64),v_gm_user)
  ON CONFLICT(room_id) DO UPDATE
    SET revision=gm_scene.room_scenes.revision+1,
        scene_json=EXCLUDED.scene_json,scene_digest=EXCLUDED.scene_digest,
        updated_by=EXCLUDED.updated_by,updated_at=clock_timestamp();
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm',
    'Kısa Yay ile uzun menzilin ötesindeki hedefe saldır. '||
    format('[[SALDIRI_ISTEGI:%s:%s:%s:normal]]',v_pc_one::text,v_goblin,'weapon-range-shortbow-pc1'),
    'party')
  RETURNING id INTO v_gm_message_id;
  v_caught:=false;
  BEGIN
    PERFORM public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_ATTACK_OUTSIDE_LONG_RANGE';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_WEAPON_RANGE_ACCEPTED_BEYOND_LONG_RANGE'; END IF;
  IF EXISTS (SELECT 1 FROM gm_s02.roll_requests
      WHERE room_id=v_room AND member_id=v_pc_one AND gm_message_id=v_gm_message_id AND request_kind='attack')
     OR (SELECT action_used FROM gm_combat.turn_economy
          WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_one::text) THEN
    RAISE EXCEPTION 'S02_WEAPON_RANGE_LONG_RANGE_REJECTION_CREATED_RECEIPT_OR_SPENT_ACTION';
  END IF;

  -- Exactly 80 ft is still normal range: no range disadvantage.
  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(scene_json,'{entities,2,x}',to_jsonb(21),true),
         revision=revision+1,scene_digest=repeat('c',64),updated_by=v_gm_user,updated_at=clock_timestamp()
   WHERE room_id=v_room;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm',
    'Kısa Yay ile normal menzilin sınırında saldır. '||
    format('[[SALDIRI_ISTEGI:%s:%s:%s:normal]]',v_pc_one::text,v_goblin,'weapon-range-shortbow-pc1'),
    'party')
  RETURNING id INTO v_gm_message_id;
  PERFORM setseed(0.314159);
  v_result:=public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  IF v_result->'result'->>'range_normal_ft'<>'80'
     OR v_result->'result'->>'range_long_ft'<>'320'
     OR v_result->'result'->>'target_distance_ft'<>'80'
     OR v_result->'result'->>'range_band'<>'normal'
     OR v_result->'result'->>'range_disadvantage'<>'false'
     OR v_result->'result'->>'mode'<>'normal' THEN
    RAISE EXCEPTION 'S02_WEAPON_RANGE_NORMAL_BOUNDARY_RECEIPT_INVALID: %',v_result;
  END IF;

  -- PC 2 attacks from 160 ft: beyond normal range but inside long range.
  -- This applies disadvantage and returns two d20s; no client distance is used.
  SELECT (entry.ordinality-1)::integer INTO v_turn_index
    FROM gm_combat.encounters e,
         jsonb_array_elements(e.initiative_state->'order') WITH ORDINALITY entry(value,ordinality)
   WHERE e.room_id=v_room AND e.encounter_id=v_encounter.encounter_id
     AND entry.value->>'actor_id'=v_pc_two::text;
  IF v_turn_index IS NULL THEN RAISE EXCEPTION 'S02_WEAPON_RANGE_PC2_NOT_IN_INITIATIVE'; END IF;
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(
       jsonb_set(initiative_state,'{current_actor_id}',to_jsonb(v_pc_two::text),true),
       '{turn_index}',to_jsonb(v_turn_index),true
     ),revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  UPDATE gm_combat.turn_economy
     SET actor_id=v_pc_two::text,turn_index=v_turn_index,
         action_used=false,bonus_action_used=false,reaction_used=false,
         two_weapon_attack_eligible=false,attack_action_weapon_instance_id=NULL,
         attack_action_attacks_total=1,attack_action_attacks_remaining=1,
         attack_action_loading_weapon_ids=ARRAY[]::text[],
         attack_action_weapon_instance_ids=ARRAY[]::text[],
         sneak_attack_used=false,revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_WEAPON_RANGE_PC2_TURN_BUDGET_MISSING'; END IF;
  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(
           jsonb_set(scene_json,'{entities,2,x}',to_jsonb(37),true),
           '{entities,2,y}',to_jsonb(15),true
         ),
         revision=revision+1,scene_digest=repeat('d',64),
         updated_by=v_gm_user,updated_at=clock_timestamp()
   WHERE room_id=v_room;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm',
    'Kısa Yay ile uzun menzil aralığındaki hedefe saldır. '||
    format('[[SALDIRI_ISTEGI:%s:%s:%s:normal]]',v_pc_two::text,v_goblin,'weapon-range-shortbow-pc2'),
    'party')
  RETURNING id INTO v_gm_message_id;
  PERFORM set_config('request.jwt.claim.sub',v_pc_two::text,true);
  PERFORM setseed(0.271828);
  v_result:=public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  IF v_result->'result'->>'target_distance_ft'<>'160'
     OR v_result->'result'->>'range_band'<>'long'
     OR v_result->'result'->>'range_disadvantage'<>'true'
     OR v_result->'result'->>'mode'<>'disadvantage'
     OR jsonb_array_length(v_result->'result'->'dice')<>2 THEN
    RAISE EXCEPTION 'S02_WEAPON_RANGE_LONG_BAND_DISADVANTAGE_INVALID: %',v_result;
  END IF;
END;
$weapon_range$;
