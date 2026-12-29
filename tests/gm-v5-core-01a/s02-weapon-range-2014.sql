-- D&D 5e 2014 authoritative ranged weapon range acceptance.
-- Requires the mixed V4 + S-02 + V5 fixture and the scene-grid distance owner.
BEGIN;

DO $weapon_range$
DECLARE
  v_room uuid := '16000000-0000-4000-8000-000000000001';
  v_pc_one uuid := '16400000-0000-4000-8000-000000000001';
  v_pc_two uuid := '16400000-0000-4000-8000-000000000002';
  v_goblin text := 'npc:goblin-scout';
  v_nearby_npc text;
  v_gm_user uuid := '71000000-0000-4000-8000-000000000001';
  v_player_two uuid := '71000000-0000-4000-8000-000000000003';
  v_room_row public.dnd_rooms%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_pc_one_sheet jsonb;
  v_pc_two_sheet jsonb;
  v_pc_one_original jsonb;
  v_pc_two_original jsonb;
  v_pc_one_approved_before jsonb;
  v_pc_two_approved_before jsonb;
  v_pc_one_state gm_combat.combatant_states%ROWTYPE;
  v_pc_two_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_nearby_state gm_combat.combatant_states%ROWTYPE;
  v_turn_budget gm_combat.turn_economy%ROWTYPE;
  v_encounter_original gm_combat.encounters%ROWTYPE;
  v_apply_result jsonb;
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
  v_debug_distance jsonb;
BEGIN
  IF to_regprocedure('public.s02_roll_gm_weapon_attack_v1(text,text,integer)') IS NULL
     OR to_regprocedure('public.s02_scene_grid_distance_v1(text,text,text,text,text)') IS NULL THEN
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
  v_encounter_original:=v_encounter;
  SELECT actor_id INTO v_nearby_npc
    FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND actor_type='npc' AND actor_id<>v_goblin AND hit_points>0
   ORDER BY actor_id LIMIT 1;
  IF v_nearby_npc IS NULL THEN RAISE EXCEPTION 'S02_WEAPON_RANGE_SECOND_LIVING_NPC_REQUIRED_FOR_THREAT_TEST'; END IF;

  -- Bind authenticated test users to the existing S-02 room members.
  -- The outer transaction is rolled back after this acceptance test.
  INSERT INTO auth.users(id) VALUES(v_gm_user),(v_player_two)
  ON CONFLICT(id) DO NOTHING;
  INSERT INTO gm_s02.bindings(room_id,member_id,user_id)
  VALUES(v_room,v_pc_one,v_gm_user),(v_room,v_pc_two,v_player_two)
  ON CONFLICT(member_id) DO UPDATE SET
    room_id=EXCLUDED.room_id,user_id=EXCLUDED.user_id;
  SELECT * INTO v_turn_budget FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_WEAPON_RANGE_TURN_BUDGET_MISSING'; END IF;
  SELECT * INTO v_pc_one_state FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_one::text FOR UPDATE;
  SELECT * INTO v_pc_two_state FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text FOR UPDATE;
  SELECT * INTO v_target_state FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_goblin FOR UPDATE;
  SELECT * INTO v_nearby_state FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_nearby_npc FOR UPDATE;
  IF v_pc_one_state.actor_id IS NULL OR v_pc_two_state.actor_id IS NULL OR v_target_state.actor_id IS NULL
     OR v_nearby_state.actor_id IS NULL THEN
    RAISE EXCEPTION 'S02_WEAPON_RANGE_COMBATANT_SNAPSHOT_MISSING';
  END IF;

  SELECT character INTO v_pc_one_sheet
    FROM public.dnd_players WHERE id=v_pc_one AND room_id=v_room AND role='player' FOR UPDATE;
  SELECT character INTO v_pc_two_sheet
    FROM public.dnd_players WHERE id=v_pc_two AND room_id=v_room AND role='player' FOR UPDATE;
  IF v_pc_one_sheet IS NULL OR v_pc_two_sheet IS NULL THEN
    RAISE EXCEPTION 'S02_WEAPON_RANGE_PLAYER_FIXTURE_MISSING';
  END IF;
  v_pc_one_original:=v_pc_one_sheet;
  v_pc_two_original:=v_pc_two_sheet;
  SELECT approved_sheet INTO v_pc_one_approved_before FROM gm_s02.bindings
   WHERE room_id=v_room AND member_id=v_pc_one;
  SELECT approved_sheet INTO v_pc_two_approved_before FROM gm_s02.bindings
   WHERE room_id=v_room AND member_id=v_pc_two;
  IF v_pc_one_approved_before IS NULL OR v_pc_two_approved_before IS NULL THEN
    RAISE EXCEPTION 'S02_WEAPON_RANGE_APPROVED_SHEETS_MISSING';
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
  UPDATE gm_s02.bindings SET approved_sheet=v_pc_one_sheet,
      revision=revision+1,approved_revision=revision+1
   WHERE room_id=v_room AND member_id=v_pc_one;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_WEAPON_RANGE_PC1_APPROVAL_MISSING'; END IF;
  UPDATE gm_s02.bindings SET approved_sheet=v_pc_two_sheet,
      revision=revision+1,approved_revision=revision+1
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

  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=jsonb_set(coalesce(sheet_snapshot,'{}'::jsonb),'{statBlock}',
           coalesce(sheet_snapshot->'statBlock','{}'::jsonb)||jsonb_build_object('size','Medium'),true),
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_nearby_npc;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_WEAPON_RANGE_TARGET_COMBATANT_MISSING'; END IF;

  -- A server-owned grid is required. The helper uses closest occupied squares,
  -- not client-supplied distance or an invented estimate.
  v_scene:=jsonb_build_object(
    'schemaVersion',1,'generatorVersion','1.0.0','type','han',
    'seed','weapon-range-2014-acceptance','width',80,'height',24,
    'settings',jsonb_build_object('grid',true),
    'meta',jsonb_build_object('combatEncounterId',v_encounter.encounter_id::text,'nextId',4),
    'geometry',jsonb_build_object('grid','[]'::jsonb,'walls','[]'::jsonb),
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
  PERFORM set_config('request.jwt.claim.sub',v_gm_user::text,true);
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

  -- Resolve and close the test receipt so later attack acceptance cannot inherit
  -- a pending S-02 receipt from this isolated range test.
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter_original.encounter_id;
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_apply_result:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_gm_user,v_pc_one,
    '65000000-0000-4000-8000-000000000021',
    '66000000-0000-4000-8000-000000000021',
    '67000000-0000-4000-8000-000000000021',
    'weapon-range-normal:'||(v_result->>'receipt_id'),
    'sha256:'||repeat('e',64),(v_result->>'receipt_id')::uuid
  );
  IF v_apply_result->>'status'<>'committed' THEN
    RAISE EXCEPTION 'S02_WEAPON_RANGE_NORMAL_RECEIPT_NOT_CLOSED: %',v_apply_result;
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
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub',v_player_two::text,true);
  PERFORM setseed(0.271828);
  v_result:=public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  IF v_result->'result'->>'target_distance_ft'<>'160'
     OR v_result->'result'->>'range_band'<>'long'
     OR v_result->'result'->>'range_disadvantage'<>'true'
     OR v_result->'result'->>'mode'<>'disadvantage'
     OR jsonb_array_length(v_result->'result'->'dice')<>2 THEN
    RAISE EXCEPTION 'S02_WEAPON_RANGE_LONG_BAND_DISADVANTAGE_INVALID: %',v_result;
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter_original.encounter_id;
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_apply_result:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_player_two,v_pc_two,
    '65000000-0000-4000-8000-000000000022',
    '66000000-0000-4000-8000-000000000022',
    '67000000-0000-4000-8000-000000000022',
    'weapon-range-long:'||(v_result->>'receipt_id'),
    'sha256:'||repeat('f',64),(v_result->>'receipt_id')::uuid
  );
  IF v_apply_result->>'status'<>'committed' THEN
    RAISE EXCEPTION 'S02_WEAPON_RANGE_LONG_RECEIPT_NOT_CLOSED: %',v_apply_result;
  END IF;


  -- The Thrown property on a melee weapon creates a ranged attack only once
  -- the target is outside melee reach. It still uses STR (or finesse), not
  -- the ranged-weapon DEX default.
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter_original.encounter_id;
  v_weapon_snapshot:=jsonb_build_object(
    'id','phb:javelin','name','Cirit','weaponSourceName','Javelin',
    'category','weapon','weaponCategory','Basit','weaponKindCode','M',
    'damage','1d6','damageType','piercing','properties',jsonb_build_array('T'),
    'range','30/120','magical',false
  );
  v_inventory_two:=jsonb_build_object(
    'version',1,'weaponMode','melee',
    'currency',jsonb_build_object('cp',0,'sp',0,'ep',0,'gp',0,'pp',0),
    'items',jsonb_build_array(jsonb_build_object(
      'instanceId','weapon-range-javelin-pc2','catalogId','phb:javelin',
      'name','Cirit','quantity',1,'equippedSlot','mainHand','twoHanded',false,
      'snapshot',v_weapon_snapshot
    ))
  );
  v_pc_two_sheet:=v_pc_two_sheet||jsonb_build_object(
    'weaponProficiencies',jsonb_build_array('Cirit','Javelin'),
    'inventoryState',v_inventory_two
  );
  UPDATE public.dnd_players SET character=v_pc_two_sheet WHERE id=v_pc_two AND room_id=v_room;
  UPDATE gm_s02.bindings
     SET approved_sheet=v_pc_two_sheet,revision=revision+1,approved_revision=revision+1
   WHERE room_id=v_room AND member_id=v_pc_two;
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=v_pc_two_sheet,
         resource_snapshot=jsonb_set(coalesce(resource_snapshot,'{}'::jsonb),'{inventoryState}',v_inventory_two,true),
         source_revision=(SELECT revision FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc_two),
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  UPDATE gm_combat.combatant_states
     SET conditions='[{"condition_id":"stunned"}]'::jsonb,
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_nearby_npc;
  UPDATE gm_combat.turn_economy
     SET actor_id=v_pc_two::text,turn_index=v_turn_index,
         action_used=false,bonus_action_used=false,reaction_used=false,
         two_weapon_attack_eligible=false,attack_action_weapon_instance_id=NULL,
         attack_action_attacks_total=1,attack_action_attacks_remaining=1,
         attack_action_loading_weapon_ids=ARRAY[]::text[],
         attack_action_weapon_instance_ids=ARRAY[]::text[],
         sneak_attack_used=false,revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(
       scene_json,'{entities}',
       jsonb_set(scene_json->'entities','{2,x}',to_jsonb(11),true)
       ||jsonb_build_array(
         jsonb_build_object('id','nearby-enemy','kind','enemy','name','Nearby hostile',
           'x',6,'y',15,'actorId',v_nearby_npc)
       ),true
     ),
     revision=revision+1,scene_digest=repeat('e',64),
     updated_by=v_gm_user,updated_at=clock_timestamp()
   WHERE room_id=v_room;
  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm',
    'Cirit fırlat; 30 fit menzilde ve yakındaki düşman sersemlemiş. '||
    format('[[SALDIRI_ISTEGI:%s:%s:%s:normal]]',v_pc_two::text,v_goblin,'weapon-range-javelin-pc2'),
    'party');
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub',v_player_two::text,true);
  v_debug_distance:=public.s02_scene_grid_distance_v1('GME2E16','fixture-invite-16','fixture-gm-16',v_pc_two::text,v_goblin);
  RAISE NOTICE 'JAVELIN_STUNNED TARGET DISTANCE: %',v_debug_distance;
  PERFORM setseed(0.414213);
  v_result:=public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  IF v_result->'result'->>'ability'<>'str'
     OR v_result->'result'->>'thrown_attack'<>'true'
     OR v_result->'result'->>'range_normal_ft'<>'30'
     OR v_result->'result'->>'range_long_ft'<>'120'
     OR v_result->'result'->>'target_distance_ft'<>'30'
     OR v_result->'result'->>'close_hostile_disadvantage'<>'false'
     OR v_result->'result'->>'mode'<>'normal' THEN
    RAISE EXCEPTION 'S02_WEAPON_THROWN_STRENGTH_OR_STUNNED_THREAT_RULE_INVALID: %',v_result;
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter_original.encounter_id;
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_apply_result:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_player_two,v_pc_two,
    '65000000-0000-4000-8000-000000000023',
    '66000000-0000-4000-8000-000000000023',
    '67000000-0000-4000-8000-000000000023',
    'weapon-range-javelin-stunned:'||(v_result->>'receipt_id'),
    'sha256:'||repeat('a',64),(v_result->>'receipt_id')::uuid
  );
  IF v_apply_result->>'status'<>'committed' THEN
    RAISE EXCEPTION 'S02_WEAPON_THROWN_STUNNED_THREAT_RECEIPT_NOT_CLOSED: %',v_apply_result;
  END IF;

  -- An adjacent, visible, non-incapacitated enemy imposes disadvantage on
  -- the thrown attack; a blocking wall removes visibility and removes it.
  UPDATE gm_combat.combatant_states
     SET conditions='[]'::jsonb,state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_nearby_npc;
  UPDATE gm_combat.turn_economy
     SET actor_id=v_pc_two::text,turn_index=v_turn_index,
         action_used=false,bonus_action_used=false,reaction_used=false,
         two_weapon_attack_eligible=false,attack_action_weapon_instance_id=NULL,
         attack_action_attacks_total=1,attack_action_attacks_remaining=1,
         attack_action_loading_weapon_ids=ARRAY[]::text[],
         attack_action_weapon_instance_ids=ARRAY[]::text[],
         sneak_attack_used=false,revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(scene_json,'{geometry,walls}',
           jsonb_build_array(jsonb_build_array(6,14,6,16)),true),
         revision=revision+1,scene_digest=repeat('f',64),
         updated_by=v_gm_user,updated_at=clock_timestamp()
   WHERE room_id=v_room;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm',
    'Cirit fırlat; yakındaki düşmanın görüş hattı duvarla kapanmış. '||
    format('[[SALDIRI_ISTEGI:%s:%s:%s:normal]]',v_pc_two::text,v_goblin,'weapon-range-javelin-pc2'),
    'party');
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub',v_player_two::text,true);
  v_debug_distance:=public.s02_scene_grid_distance_v1('GME2E16','fixture-invite-16','fixture-gm-16',v_pc_two::text,v_goblin);
  RAISE NOTICE 'JAVELIN_WALL TARGET DISTANCE: %',v_debug_distance;
  PERFORM setseed(0.57721);
  v_result:=public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  IF v_result->'result'->>'close_hostile_disadvantage'<>'false'
     OR v_result->'result'->>'mode'<>'normal' THEN
    RAISE EXCEPTION 'S02_WEAPON_THROWN_BLOCKED_HOSTILE_SIGHT_INVALID: %',v_result;
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter_original.encounter_id;
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_apply_result:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_player_two,v_pc_two,
    '65000000-0000-4000-8000-000000000024',
    '66000000-0000-4000-8000-000000000024',
    '67000000-0000-4000-8000-000000000024',
    'weapon-range-javelin-wall:'||(v_result->>'receipt_id'),
    'sha256:'||repeat('b',64),(v_result->>'receipt_id')::uuid
  );
  IF v_apply_result->>'status'<>'committed' THEN
    RAISE EXCEPTION 'S02_WEAPON_THROWN_BLOCKED_HOSTILE_RECEIPT_NOT_CLOSED: %',v_apply_result;
  END IF;

  -- With the wall removed, the same 5 ft hostile is visible and must force
  -- disadvantage on both attack dice.
  UPDATE gm_combat.turn_economy
     SET actor_id=v_pc_two::text,turn_index=v_turn_index,
         action_used=false,bonus_action_used=false,reaction_used=false,
         two_weapon_attack_eligible=false,attack_action_weapon_instance_id=NULL,
         attack_action_attacks_total=1,attack_action_attacks_remaining=1,
         attack_action_loading_weapon_ids=ARRAY[]::text[],
         attack_action_weapon_instance_ids=ARRAY[]::text[],
         sneak_attack_used=false,revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(scene_json,'{geometry,walls}','[]'::jsonb,true),
         revision=revision+1,scene_digest=repeat('a',64),
         updated_by=v_gm_user,updated_at=clock_timestamp()
   WHERE room_id=v_room;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm',
    'Cirit fırlat; yakındaki düşman görüş alanında. '||
    format('[[SALDIRI_ISTEGI:%s:%s:%s:normal]]',v_pc_two::text,v_goblin,'weapon-range-javelin-pc2'),
    'party');
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub',v_player_two::text,true);
  v_debug_distance:=public.s02_scene_grid_distance_v1('GME2E16','fixture-invite-16','fixture-gm-16',v_pc_two::text,v_goblin);
  RAISE NOTICE 'JAVELIN_VISIBLE TARGET DISTANCE: %',v_debug_distance;
  PERFORM setseed(0.618034);
  v_result:=public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  IF v_result->'result'->>'close_hostile_disadvantage'<>'true'
     OR v_result->'result'->>'mode'<>'disadvantage'
     OR jsonb_array_length(v_result->'result'->'dice')<>2
     OR NOT (v_result->'result'->'close_hostile_actor_ids' ? v_nearby_npc) THEN
    RAISE EXCEPTION 'S02_WEAPON_THROWN_CLOSE_HOSTILE_DISADVANTAGE_INVALID: %',v_result;
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter_original.encounter_id;
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_apply_result:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_player_two,v_pc_two,
    '65000000-0000-4000-8000-000000000025',
    '66000000-0000-4000-8000-000000000025',
    '67000000-0000-4000-8000-000000000025',
    'weapon-range-javelin-hostile:'||(v_result->>'receipt_id'),
    'sha256:'||repeat('c',64),(v_result->>'receipt_id')::uuid
  );
  IF v_apply_result->>'status'<>'committed' THEN
    RAISE EXCEPTION 'S02_WEAPON_THROWN_CLOSE_HOSTILE_RECEIPT_NOT_CLOSED: %',v_apply_result;
  END IF;

  -- A Reach weapon can hit at 10 ft but a target 15 ft away is outside reach.
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter_original.encounter_id;
  v_weapon_snapshot:=jsonb_build_object(
    'id','phb:whip','name','Kamçı','weaponSourceName','Whip',
    'category','weapon','weaponCategory','Askeri','weaponKindCode','M',
    'damage','1d4','damageType','slashing','properties',jsonb_build_array('F','R'),
    'range','','magical',false
  );
  v_inventory_two:=jsonb_build_object(
    'version',1,'weaponMode','melee',
    'currency',jsonb_build_object('cp',0,'sp',0,'ep',0,'gp',0,'pp',0),
    'items',jsonb_build_array(jsonb_build_object(
      'instanceId','weapon-range-whip-pc2','catalogId','phb:whip',
      'name','Kamçı','quantity',1,'equippedSlot','mainHand','twoHanded',false,
      'snapshot',v_weapon_snapshot
    ))
  );
  v_pc_two_sheet:=v_pc_two_sheet||jsonb_build_object(
    'weaponProficiencies',jsonb_build_array('Kamçı','Whip'),
    'inventoryState',v_inventory_two
  );
  UPDATE public.dnd_players SET character=v_pc_two_sheet WHERE id=v_pc_two AND room_id=v_room;
  UPDATE gm_s02.bindings
     SET approved_sheet=v_pc_two_sheet,revision=revision+1,approved_revision=revision+1
   WHERE room_id=v_room AND member_id=v_pc_two;
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=v_pc_two_sheet,
         resource_snapshot=jsonb_set(coalesce(resource_snapshot,'{}'::jsonb),'{inventoryState}',v_inventory_two,true),
         source_revision=(SELECT revision FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc_two),
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  UPDATE gm_combat.turn_economy
     SET actor_id=v_pc_two::text,turn_index=v_turn_index,
         action_used=false,bonus_action_used=false,reaction_used=false,
         two_weapon_attack_eligible=false,attack_action_weapon_instance_id=NULL,
         attack_action_attacks_total=1,attack_action_attacks_remaining=1,
         attack_action_loading_weapon_ids=ARRAY[]::text[],
         attack_action_weapon_instance_ids=ARRAY[]::text[],
         sneak_attack_used=false,revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(
       jsonb_set(scene_json,'{entities,2,x}',to_jsonb(7),true),
       '{entities,2,y}',to_jsonb(15),true
     ),
     revision=revision+1,scene_digest=repeat('d',64),
     updated_by=v_gm_user,updated_at=clock_timestamp()
   WHERE room_id=v_room;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm',
    'Kamçı ile 10 fit mesafedeki hedefe saldır. '||
    format('[[SALDIRI_ISTEGI:%s:%s:%s:normal]]',v_pc_two::text,v_goblin,'weapon-range-whip-pc2'),
    'party');
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub',v_player_two::text,true);
  v_debug_distance:=public.s02_scene_grid_distance_v1('GME2E16','fixture-invite-16','fixture-gm-16',v_pc_two::text,v_goblin);
  RAISE NOTICE 'WHIP_REACH_10 TARGET DISTANCE: %',v_debug_distance;
  PERFORM setseed(0.73205);
  v_result:=public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  IF v_result->'result'->>'attack_distance_ft'<>'10'
     OR v_result->'result'->>'melee_reach_ft'<>'10'
     OR v_result->'result'->>'thrown_attack'<>'false' THEN
    RAISE EXCEPTION 'S02_WEAPON_REACH_TEN_FEET_NOT_ACCEPTED: %',v_result;
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter_original.encounter_id;
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_apply_result:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_player_two,v_pc_two,
    '65000000-0000-4000-8000-000000000026',
    '66000000-0000-4000-8000-000000000026',
    '67000000-0000-4000-8000-000000000026',
    'weapon-range-whip-ten:'||(v_result->>'receipt_id'),
    'sha256:'||repeat('d',64),(v_result->>'receipt_id')::uuid
  );
  IF v_apply_result->>'status'<>'committed' THEN
    RAISE EXCEPTION 'S02_WEAPON_REACH_TEN_FEET_RECEIPT_NOT_CLOSED: %',v_apply_result;
  END IF;

  UPDATE gm_combat.turn_economy
     SET actor_id=v_pc_two::text,turn_index=v_turn_index,
         action_used=false,bonus_action_used=false,reaction_used=false,
         two_weapon_attack_eligible=false,attack_action_weapon_instance_id=NULL,
         attack_action_attacks_total=1,attack_action_attacks_remaining=1,
         attack_action_loading_weapon_ids=ARRAY[]::text[],
         attack_action_weapon_instance_ids=ARRAY[]::text[],
         sneak_attack_used=false,revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(scene_json,'{entities,2,x}',to_jsonb(8),true),
         revision=revision+1,scene_digest=repeat('b',64),
         updated_by=v_gm_user,updated_at=clock_timestamp()
   WHERE room_id=v_room;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm',
    'Kamçı ile 15 fit mesafedeki hedefe saldırmayı dene. '||
    format('[[SALDIRI_ISTEGI:%s:%s:%s:normal]]',v_pc_two::text,v_goblin,'weapon-range-whip-pc2'),
    'party');
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub',v_player_two::text,true);
  v_caught:=false;
  BEGIN
    PERFORM public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_ATTACK_MELEE_TARGET_OUTSIDE_REACH';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught
     OR (SELECT action_used FROM gm_combat.turn_economy
          WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text) THEN
    RAISE EXCEPTION 'S02_WEAPON_REACH_FIFTEEN_FEET_NOT_REJECTED_WITHOUT_SPEND';
  END IF;

  -- Restore the shared acceptance fixture so following CORE-01A tests start
  -- with their expected character, combatant, turn and scene state.
  UPDATE public.dnd_players SET character=v_pc_one_original WHERE id=v_pc_one AND room_id=v_room;
  UPDATE public.dnd_players SET character=v_pc_two_original WHERE id=v_pc_two AND room_id=v_room;
  UPDATE gm_s02.bindings SET approved_sheet=v_pc_one_approved_before
   WHERE room_id=v_room AND member_id=v_pc_one;
  UPDATE gm_s02.bindings SET approved_sheet=v_pc_two_approved_before
   WHERE room_id=v_room AND member_id=v_pc_two;
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=v_pc_one_state.sheet_snapshot,
         resource_snapshot=v_pc_one_state.resource_snapshot,
         source_revision=v_pc_one_state.source_revision,
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter_original.encounter_id AND actor_id=v_pc_one::text;
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=v_pc_two_state.sheet_snapshot,
         resource_snapshot=v_pc_two_state.resource_snapshot,
         source_revision=v_pc_two_state.source_revision,
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter_original.encounter_id AND actor_id=v_pc_two::text;
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=v_nearby_state.sheet_snapshot,
         resource_snapshot=v_nearby_state.resource_snapshot,
         conditions=v_nearby_state.conditions,
         source_revision=v_nearby_state.source_revision,
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter_original.encounter_id AND actor_id=v_nearby_npc;
  UPDATE gm_combat.combatant_states
     SET hit_points=v_target_state.hit_points,
         maximum_hit_points=v_target_state.maximum_hit_points,
         armor_class=v_target_state.armor_class,
         temporary_hit_points=v_target_state.temporary_hit_points,
         conditions=v_target_state.conditions,
         sheet_snapshot=v_target_state.sheet_snapshot,
         resource_snapshot=v_target_state.resource_snapshot,
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter_original.encounter_id AND actor_id=v_goblin;
  UPDATE gm_combat.turn_economy
     SET actor_id=v_turn_budget.actor_id,turn_index=v_turn_budget.turn_index,
         round_no=v_turn_budget.round_no,
         action_used=v_turn_budget.action_used,bonus_action_used=v_turn_budget.bonus_action_used,
         reaction_used=v_turn_budget.reaction_used,
         two_weapon_attack_eligible=v_turn_budget.two_weapon_attack_eligible,
         attack_action_weapon_instance_id=v_turn_budget.attack_action_weapon_instance_id,
         attack_action_attacks_total=v_turn_budget.attack_action_attacks_total,
         attack_action_attacks_remaining=v_turn_budget.attack_action_attacks_remaining,
         attack_action_loading_weapon_ids=v_turn_budget.attack_action_loading_weapon_ids,
         attack_action_weapon_instance_ids=v_turn_budget.attack_action_weapon_instance_ids,
         sneak_attack_used=v_turn_budget.sneak_attack_used,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter_original.encounter_id;
  UPDATE gm_combat.encounters
     SET initiative_state=v_encounter_original.initiative_state,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter_original.encounter_id;
  DELETE FROM gm_scene.room_scenes WHERE room_id=v_room;
END;
$weapon_range$;

ROLLBACK;
