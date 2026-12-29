-- D&D 5e 2014 Extra Attack + Loading acceptance.
-- Requires the canonical V4/S-02/V5 mixed fixture and weapon attack receipt workflow.
DO $extra_attack_loading$
DECLARE
  v_room uuid := '16000000-0000-4000-8000-000000000001';
  v_pc_one uuid := '16400000-0000-4000-8000-000000000001';
  v_pc_two uuid := '16400000-0000-4000-8000-000000000002';
  v_goblin text := 'npc:goblin-scout';
  v_room_row public.dnd_rooms%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_pc_sheet jsonb;
  v_inventory jsonb;
  v_crossbow_snapshot jsonb;
  v_ammo_stack jsonb;
  v_turn_index integer;
  v_marker text;
  v_gm_message_id bigint;
  v_result jsonb;
  v_apply jsonb;
  v_caught boolean;
  v_count integer;
  v_remaining integer;
  v_loading_ids text[];
  v_next_actor text;
  v_turn_revision bigint;
  v_turn_result jsonb;
  v_ammo_count integer;
  v_scene jsonb;
BEGIN
  IF to_regprocedure('gm_s02.attack_action_attack_count_2014(jsonb)') IS NULL
     OR to_regprocedure('gm_s02.weapon_has_loading_property(jsonb)') IS NULL
     OR to_regprocedure('gm_s02.character_ignores_crossbow_loading_2014(jsonb,jsonb,boolean)') IS NULL
     OR to_regprocedure('public.s02_roll_gm_weapon_attack_v1(text,text,integer)') IS NULL THEN
    RAISE EXCEPTION 'S02_EXTRA_ATTACK_LOADING_MIGRATION_MISSING';
  END IF;

  -- 2014 PHB class and subclass progression; no 2024 or unverified multiclass inference.
  IF gm_s02.attack_action_attack_count_2014(jsonb_build_object('class','Fighter','level',4))<>1
     OR gm_s02.attack_action_attack_count_2014(jsonb_build_object('class','Fighter','level',5))<>2
     OR gm_s02.attack_action_attack_count_2014(jsonb_build_object('class','Fighter','level',11))<>3
     OR gm_s02.attack_action_attack_count_2014(jsonb_build_object('class','Fighter','level',20))<>4
     OR gm_s02.attack_action_attack_count_2014(jsonb_build_object('class','Barbarian','level',5))<>2
     OR gm_s02.attack_action_attack_count_2014(jsonb_build_object('class','Monk','level',5))<>2
     OR gm_s02.attack_action_attack_count_2014(jsonb_build_object('class','Paladin','level',5))<>2
     OR gm_s02.attack_action_attack_count_2014(jsonb_build_object('class','Ranger','level',5))<>2
     OR gm_s02.attack_action_attack_count_2014(jsonb_build_object('class','Rogue','level',20))<>1 THEN
    RAISE EXCEPTION 'S02_2014_EXTRA_ATTACK_CLASS_LEVEL_PROGRESSION_INVALID';
  END IF;
  IF gm_s02.attack_action_attack_count_2014(jsonb_build_object(
       'class','Bard','level',6,'subclass','valor'
     ))<>2
     OR gm_s02.attack_action_attack_count_2014(jsonb_build_object(
       'class','Bard','level',6,'subclass','lore'
     ))<>1 THEN
    RAISE EXCEPTION 'S02_2014_VALOR_BARD_EXTRA_ATTACK_INVALID';
  END IF;
  IF gm_s02.attack_action_attack_count_2014(jsonb_build_object(
       'class','Warlock','level',5,
       'classChoices',jsonb_build_object('warlock',jsonb_build_object(
         'pactBoon','blade','invocations',jsonb_build_array('thirsting_blade')
       ))
     ))<>2
     OR gm_s02.attack_action_attack_count_2014(jsonb_build_object(
       'class','Warlock','level',5,
       'classChoices',jsonb_build_object('warlock',jsonb_build_object(
         'pactBoon','chain','invocations',jsonb_build_array('thirsting_blade')
       ))
     ))<>1 THEN
    RAISE EXCEPTION 'S02_2014_THIRSTING_BLADE_PACT_PREREQUISITE_INVALID';
  END IF;
  IF NOT gm_s02.weapon_has_loading_property(jsonb_build_object(
       'snapshot',jsonb_build_object('properties',jsonb_build_array('A','LD','2H'))
     ))
     OR gm_s02.weapon_has_loading_property(jsonb_build_object(
       'snapshot',jsonb_build_object('properties',jsonb_build_array('A','H','2H'))
     )) THEN
    RAISE EXCEPTION 'S02_LOADING_WEAPON_PROPERTY_RESOLUTION_INVALID';
  END IF;

  v_crossbow_snapshot:=jsonb_build_object(
    'category','weapon','weaponSourceName','Heavy Crossbow','range','100/400',
    'properties',jsonb_build_array('A','LD','2H')
  );
  IF NOT gm_s02.character_ignores_crossbow_loading_2014(
       jsonb_build_object('featChoices',jsonb_build_array(jsonb_build_object(
         'featId','feat_phb_2014_crossbow_expert','featName','Arbalet Uzmanı'
       ))),
       jsonb_build_object('name','Ağır Arbalet','snapshot',v_crossbow_snapshot),true
     )
     OR NOT gm_s02.character_ignores_crossbow_loading_2014(
       jsonb_build_object('asiChoices',jsonb_build_array(jsonb_build_object(
         'type','feat','featName','Arbalet Uzmanı'
       ))),
       jsonb_build_object('name','Heavy Crossbow','snapshot',v_crossbow_snapshot),true
     )
     OR NOT gm_s02.character_ignores_crossbow_loading_2014(
       jsonb_build_object('race','Human','raceVariant','variant','humanFeat','feat_phb_2014_crossbow_expert'),
       jsonb_build_object('name','Heavy Crossbow','snapshot',v_crossbow_snapshot),true
     )
     OR gm_s02.character_ignores_crossbow_loading_2014(
       jsonb_build_object('featChoices',jsonb_build_array(jsonb_build_object(
         'featId','feat_phb_2014_crossbow_expert'
       ))),
       jsonb_build_object('name','Heavy Crossbow','snapshot',v_crossbow_snapshot),false
     )
     OR gm_s02.character_ignores_crossbow_loading_2014(
       jsonb_build_object('featChoices',jsonb_build_array(jsonb_build_object(
         'featId','feat_phb_2014_crossbow_expert'
       ))),
       jsonb_build_object('name','Blowgun','snapshot',jsonb_build_object(
         'category','weapon','weaponSourceName','Blowgun'
       )),true
     ) THEN
    RAISE EXCEPTION 'S02_2014_CROSSBOW_EXPERT_LOADING_EXEMPTION_INVALID';
  END IF;

  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND status='active';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_EXTRA_ATTACK_ACTIVE_ENCOUNTER_MISSING'; END IF;

  -- Bind every combatant to a scene token so the 2014 ranged-weapon range
  -- owner can derive distance from authoritative occupied grid squares.
  v_scene:=jsonb_build_object(
    'schemaVersion',1,'generatorVersion','1.0.0','type','zindan',
    'seed','extra-attack-loading-range-fixture','width',80,'height',24,
    'settings',jsonb_build_object('grid',true),
    'meta',jsonb_build_object('combatEncounterId',v_encounter.encounter_id::text,'nextId',4),
    'geometry',jsonb_build_object('grid','[]'::jsonb),
    'entities',jsonb_build_array(
      jsonb_build_object('id','pc-one','kind','pc','name','PC 1','x',5,'y',5,'actorId',v_pc_one::text),
      jsonb_build_object('id','pc-two','kind','pc','name','PC 2','x',5,'y',15,'actorId',v_pc_two::text),
      jsonb_build_object('id','goblin','kind','enemy','name','Goblin','x',20,'y',15,'actorId',v_goblin)
    )
  );
  INSERT INTO gm_scene.room_scenes(room_id,revision,scene_json,scene_digest,updated_by)
  VALUES(v_room,1,v_scene,repeat('a',64),'71000000-0000-4000-8000-000000000001')
  ON CONFLICT(room_id) DO UPDATE
    SET revision=gm_scene.room_scenes.revision+1,
        scene_json=EXCLUDED.scene_json,
        scene_digest=EXCLUDED.scene_digest,
        updated_by=EXCLUDED.updated_by,
        updated_at=clock_timestamp();

  -- Integration: Fighter 11 gets three separately committed greatsword attacks.
  SELECT character INTO v_pc_sheet
    FROM public.dnd_players
   WHERE id=v_pc_one AND room_id=v_room AND role='player'
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_EXTRA_ATTACK_PLAYER_ONE_MISSING'; END IF;

  v_inventory:=jsonb_build_object(
    'version',1,'weaponMode','melee',
    'currency',jsonb_build_object('cp',0,'sp',0,'ep',0,'gp',0,'pp',0),
    'items',jsonb_build_array(
      jsonb_build_object(
        'instanceId','weapon-greatsword-fighter11','catalogId','phb:greatsword',
        'name','Büyük Kılıç','quantity',1,'equippedSlot','mainHand','twoHanded',true,
        'attuned',false,
        'snapshot',jsonb_build_object(
          'id','phb:greatsword','name','Büyük Kılıç','weaponSourceName','Greatsword',
          'category','weapon','weaponCategory','Martial','weaponKindCode','M',
          'damage','2d6','damageType','S','properties',jsonb_build_array('H','2H'),
          'effects',jsonb_build_object()
        )
      )
    )
  );
  v_pc_sheet:=v_pc_sheet||jsonb_build_object(
    'class','Fighter','level',11,'race','Human','size','Orta',
    'abilityScores',jsonb_build_object('str',16,'dex',14,'con',14,'int',10,'wis',10,'cha',10),
    'weaponProficiencies',jsonb_build_array('Greatsword','Büyük Kılıç'),
    'classWeaponProficiencies','[]'::jsonb,
    'armorProficiencies',jsonb_build_array('light','medium','heavy','shield'),
    'classArmorProficiencies','[]'::jsonb,
    'fightingStyle','',
    'featChoices','[]'::jsonb,
    'inventoryState',v_inventory
  );
  UPDATE public.dnd_players SET character=v_pc_sheet
   WHERE id=v_pc_one AND room_id=v_room;
  UPDATE gm_s02.bindings SET approved_sheet=v_pc_sheet,approved_revision=revision
   WHERE room_id=v_room AND member_id=v_pc_one;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_EXTRA_ATTACK_PLAYER_ONE_APPROVAL_FAILED'; END IF;

  SELECT (entry.ordinality-1)::integer INTO v_turn_index
    FROM gm_combat.encounters e,
         jsonb_array_elements(e.initiative_state->'order') WITH ORDINALITY entry(value,ordinality)
   WHERE e.room_id=v_room AND e.encounter_id=v_encounter.encounter_id
     AND entry.value->>'actor_id'=v_pc_one::text;
  IF v_turn_index IS NULL THEN RAISE EXCEPTION 'S02_EXTRA_ATTACK_PLAYER_ONE_NOT_IN_ORDER'; END IF;

  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(
       jsonb_set(initiative_state,'{current_actor_id}',to_jsonb(v_pc_one::text),true),
       '{turn_index}',to_jsonb(v_turn_index),true
     ),
     revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  UPDATE gm_combat.turn_economy
     SET actor_id=v_pc_one::text,turn_index=v_turn_index,
         action_used=false,bonus_action_used=false,reaction_used=false,
         two_weapon_attack_eligible=false,attack_action_weapon_instance_id=NULL,
         attack_action_attacks_total=1,attack_action_attacks_remaining=0,
         attack_action_loading_weapon_ids=ARRAY[]::text[],
         attack_action_weapon_instance_ids=ARRAY[]::text[],
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_EXTRA_ATTACK_PLAYER_ONE_TURN_RESET_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=v_pc_sheet,
         resource_snapshot=jsonb_build_object(
           'spellcasting',coalesce(v_pc_sheet->'spellcasting','{}'::jsonb),
           'inventoryState',v_inventory,
           'turnEconomy',coalesce(v_pc_sheet->'turnEconomy','{}'::jsonb)
         ),
         source_revision=(SELECT revision FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc_one),
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_one::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_EXTRA_ATTACK_PLAYER_ONE_COMBATANT_MISSING'; END IF;
  UPDATE gm_combat.combatant_states
     SET armor_class=1,hit_points=100,maximum_hit_points=100,conditions='[]'::jsonb,
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_goblin;

  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub','71000000-0000-4000-8000-000000000001',true);

  -- Attack 1: the signed receipt reports the canonical three-attacks action budget.
  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  v_marker:=format('[[SALDIRI_ISTEGI:%s:%s:%s:normal]]',
    v_pc_one::text,v_goblin,'weapon-greatsword-fighter11');
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm','Savaşçı ilk Büyük Kılıç saldırısı. '||v_marker,'party');
  v_result:=public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  IF v_result->'result'->>'attack_action_attacks_total'<>'3'
     OR v_result->'result'->>'weapon_loading'<>'false'
     OR v_result->'result'->>'bonus_action_attack'<>'false' THEN
    RAISE EXCEPTION 'S02_FIGHTER11_FIRST_ATTACK_RECEIPT_INVALID: %',v_result;
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  v_apply:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,'71000000-0000-4000-8000-000000000001',v_pc_one,
    '65000000-0000-4000-8000-000000000011',
    '66000000-0000-4000-8000-000000000011',
    '67000000-0000-4000-8000-000000000011',
    'fighter11-extra-attack-1:'||(v_result->>'receipt_id'),
    'sha256:'||repeat('a',64),(v_result->>'receipt_id')::uuid
  );
  IF v_apply->>'status'<>'committed' THEN
    RAISE EXCEPTION 'V5_FIGHTER11_ATTACK_ONE_NOT_COMMITTED: %',v_apply;
  END IF;
  SELECT attack_action_attacks_total,attack_action_attacks_remaining
    INTO v_count,v_remaining
    FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_one::text;
  IF v_count<>3 OR v_remaining<>2 THEN
    RAISE EXCEPTION 'V5_FIGHTER11_ATTACK_COUNT_AFTER_FIRST_INVALID: total=% remaining=%',v_count,v_remaining;
  END IF;

  -- Attack 2: the same non-Loading weapon remains available within this action.
  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  v_marker:=format('[[SALDIRI_ISTEGI:%s:%s:%s:normal]]',
    v_pc_one::text,v_goblin,'weapon-greatsword-fighter11');
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm','Savaşçı ikinci Büyük Kılıç saldırısı. '||v_marker,'party');
  v_result:=public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  IF v_result->'result'->>'attack_action_attacks_total'<>'3' THEN
    RAISE EXCEPTION 'S02_FIGHTER11_SECOND_ATTACK_RECEIPT_INVALID: %',v_result;
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  v_apply:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,'71000000-0000-4000-8000-000000000001',v_pc_one,
    '65000000-0000-4000-8000-000000000012',
    '66000000-0000-4000-8000-000000000012',
    '67000000-0000-4000-8000-000000000012',
    'fighter11-extra-attack-2:'||(v_result->>'receipt_id'),
    'sha256:'||repeat('b',64),(v_result->>'receipt_id')::uuid
  );
  IF v_apply->>'status'<>'committed' THEN
    RAISE EXCEPTION 'V5_FIGHTER11_ATTACK_TWO_NOT_COMMITTED: %',v_apply;
  END IF;
  SELECT attack_action_attacks_remaining INTO v_remaining
    FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_one::text;
  IF v_remaining<>1 THEN RAISE EXCEPTION 'V5_FIGHTER11_ATTACK_TWO_REMAINING_INVALID: %',v_remaining; END IF;

  -- Attack 3: the final granted attack is available, then the budget reaches zero.
  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  v_marker:=format('[[SALDIRI_ISTEGI:%s:%s:%s:normal]]',
    v_pc_one::text,v_goblin,'weapon-greatsword-fighter11');
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm','Savaşçı üçüncü Büyük Kılıç saldırısı. '||v_marker,'party');
  v_result:=public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  v_apply:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,'71000000-0000-4000-8000-000000000001',v_pc_one,
    '65000000-0000-4000-8000-000000000013',
    '66000000-0000-4000-8000-000000000013',
    '67000000-0000-4000-8000-000000000013',
    'fighter11-extra-attack-3:'||(v_result->>'receipt_id'),
    'sha256:'||repeat('c',64),(v_result->>'receipt_id')::uuid
  );
  IF v_apply->>'status'<>'committed' THEN
    RAISE EXCEPTION 'V5_FIGHTER11_ATTACK_THREE_NOT_COMMITTED: %',v_apply;
  END IF;
  SELECT attack_action_attacks_remaining INTO v_remaining
    FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_one::text;
  IF v_remaining<>0 THEN RAISE EXCEPTION 'V5_FIGHTER11_ATTACK_THREE_REMAINING_INVALID: %',v_remaining; END IF;

  -- Attack 4: the same Attack action cannot exceed the Fighter 11 three-attack budget.
  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  v_marker:=format('[[SALDIRI_ISTEGI:%s:%s:%s:normal]]',
    v_pc_one::text,v_goblin,'weapon-greatsword-fighter11');
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm','Savaşçı dördüncü Büyük Kılıç saldırısını deniyor. '||v_marker,'party');
  v_caught:=false;
  BEGIN
    PERFORM public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_ATTACK_ACTION_ALREADY_USED';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_FIGHTER11_FOURTH_ATTACK_ACCEPTED'; END IF;

  -- Separate turn: a Fighter 5 may make two Attack-action attacks, but the same
  -- Loading crossbow can fire only one bolt in that action.
  SELECT character INTO v_pc_sheet
    FROM public.dnd_players
   WHERE id=v_pc_two AND room_id=v_room AND role='player'
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_LOADING_PLAYER_TWO_MISSING'; END IF;

  v_crossbow_snapshot:=jsonb_build_object(
    'id','phb:heavy-crossbow','name','Ağır Arbalet','weaponSourceName','Heavy Crossbow',
    'category','weapon','weaponCategory','Martial','weaponKindCode','R',
    'damage','1d10','damageType','P','range','100/400',
    'properties',jsonb_build_array('A','H','LD','2H'),
    'effects',jsonb_build_object()
  );
  v_ammo_stack:=jsonb_build_object(
    'instanceId','ammo-crossbow-bolts-extra-attack','catalogId','phb:crossbow-bolts-20',
    'name','Arbalet Oku (20)','quantity',20,'equippedSlot','',
    'snapshot',jsonb_build_object(
      'id','phb:crossbow-bolts-20','name','Arbalet Oku (20)',
      'category','ammunition','weaponSourceName','Crossbow Bolts (20)',
      'weight',1,'effects',jsonb_build_object()
    )
  );
  v_inventory:=jsonb_build_object(
    'version',1,'weaponMode','ranged',
    'currency',jsonb_build_object('cp',0,'sp',0,'ep',0,'gp',0,'pp',0),
    'items',jsonb_build_array(
      jsonb_build_object(
        'instanceId','weapon-heavy-crossbow-extra-attack','catalogId','phb:heavy-crossbow',
        'name','Ağır Arbalet','quantity',1,'equippedSlot','rangedWeapon','twoHanded',false,
        'attuned',false,'snapshot',v_crossbow_snapshot
      ),
      v_ammo_stack
    )
  );
  v_pc_sheet:=v_pc_sheet||jsonb_build_object(
    'class','Fighter','level',5,'race','Human','size','Orta',
    'abilityScores',jsonb_build_object('str',12,'dex',16,'con',14,'int',10,'wis',12,'cha',10),
    'weaponProficiencies',jsonb_build_array('Heavy Crossbow','Ağır Arbalet'),
    'classWeaponProficiencies','[]'::jsonb,
    'armorProficiencies',jsonb_build_array('light','medium','heavy','shield'),
    'classArmorProficiencies','[]'::jsonb,
    'fightingStyle','Archery',
    'featChoices','[]'::jsonb,
    'inventoryState',v_inventory
  );
  UPDATE public.dnd_players SET character=v_pc_sheet
   WHERE id=v_pc_two AND room_id=v_room;
  UPDATE gm_s02.bindings SET approved_sheet=v_pc_sheet,approved_revision=revision
   WHERE room_id=v_room AND member_id=v_pc_two;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_LOADING_PLAYER_TWO_APPROVAL_FAILED'; END IF;

  SELECT (entry.ordinality-1)::integer INTO v_turn_index
    FROM gm_combat.encounters e,
         jsonb_array_elements(e.initiative_state->'order') WITH ORDINALITY entry(value,ordinality)
   WHERE e.room_id=v_room AND e.encounter_id=v_encounter.encounter_id
     AND entry.value->>'actor_id'=v_pc_two::text;
  IF v_turn_index IS NULL THEN RAISE EXCEPTION 'S02_LOADING_PLAYER_TWO_NOT_IN_ORDER'; END IF;
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(
       jsonb_set(initiative_state,'{current_actor_id}',to_jsonb(v_pc_two::text),true),
       '{turn_index}',to_jsonb(v_turn_index),true
     ),
     revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  UPDATE gm_combat.turn_economy
     SET actor_id=v_pc_two::text,turn_index=v_turn_index,
         action_used=false,bonus_action_used=false,reaction_used=false,
         two_weapon_attack_eligible=false,attack_action_weapon_instance_id=NULL,
         attack_action_attacks_total=1,attack_action_attacks_remaining=0,
         attack_action_loading_weapon_ids=ARRAY[]::text[],
         attack_action_weapon_instance_ids=ARRAY[]::text[],
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_LOADING_PLAYER_TWO_TURN_RESET_FAILED'; END IF;
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=v_pc_sheet,
         resource_snapshot=jsonb_build_object(
           'spellcasting',coalesce(v_pc_sheet->'spellcasting','{}'::jsonb),
           'inventoryState',v_inventory,
           'turnEconomy',coalesce(v_pc_sheet->'turnEconomy','{}'::jsonb)
         ),
         source_revision=(SELECT revision FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc_two),
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_LOADING_PLAYER_TWO_COMBATANT_MISSING'; END IF;
  UPDATE gm_combat.combatant_states
     SET armor_class=1,hit_points=100,maximum_hit_points=100,conditions='[]'::jsonb,
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_goblin;

  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub','71000000-0000-4000-8000-000000000002',true);
  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  v_marker:=format('[[SALDIRI_ISTEGI:%s:%s:%s:normal]]',
    v_pc_two::text,v_goblin,'weapon-heavy-crossbow-extra-attack');
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm','Ağır Arbalet ile Ekstra Saldırı testi. '||v_marker,'party');
  v_result:=public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  IF v_result->'result'->>'attack_action_attacks_total'<>'2'
     OR v_result->'result'->>'weapon_loading'<>'true' THEN
    RAISE EXCEPTION 'S02_FIGHTER5_LOADING_ATTACK_RECEIPT_INVALID: %',v_result;
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  v_apply:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,'71000000-0000-4000-8000-000000000002',v_pc_two,
    '65000000-0000-4000-8000-000000000021',
    '66000000-0000-4000-8000-000000000021',
    '67000000-0000-4000-8000-000000000021',
    'fighter5-loading-crossbow:'||(v_result->>'receipt_id'),
    'sha256:'||repeat('d',64),(v_result->>'receipt_id')::uuid
  );
  IF v_apply->>'status'<>'committed'
     OR v_apply->'ammunition_consumed'->>'instance_id'<>'ammo-crossbow-bolts-extra-attack'
     OR (v_apply->'ammunition_consumed'->>'quantity_consumed')::integer<>1 THEN
    RAISE EXCEPTION 'V5_FIGHTER5_LOADING_ATTACK_NOT_COMMITTED_OR_AMMO_NOT_CONSUMED: %',v_apply;
  END IF;
  SELECT (item.value->>'quantity')::integer INTO v_ammo_count
    FROM public.dnd_players p,
         jsonb_array_elements(p.character #> '{inventoryState,items}') item(value)
   WHERE p.id=v_pc_two AND item.value->>'instanceId'='ammo-crossbow-bolts-extra-attack';
  IF v_ammo_count IS DISTINCT FROM 19 THEN RAISE EXCEPTION 'V5_LOADING_PLAYER_AMMO_NOT_CONSUMED: %',v_ammo_count; END IF;
  SELECT (item.value->>'quantity')::integer INTO v_ammo_count
    FROM gm_s02.bindings b,
         jsonb_array_elements(b.approved_sheet #> '{inventoryState,items}') item(value)
   WHERE b.room_id=v_room AND b.member_id=v_pc_two
     AND item.value->>'instanceId'='ammo-crossbow-bolts-extra-attack';
  IF v_ammo_count IS DISTINCT FROM 19 THEN RAISE EXCEPTION 'V5_LOADING_APPROVED_AMMO_NOT_CONSUMED: %',v_ammo_count; END IF;
  SELECT (item.value->>'quantity')::integer INTO v_ammo_count
    FROM gm_combat.combatant_states c,
         jsonb_array_elements(c.sheet_snapshot #> '{inventoryState,items}') item(value)
   WHERE c.room_id=v_room AND c.encounter_id=v_encounter.encounter_id
     AND c.actor_id=v_pc_two::text AND item.value->>'instanceId'='ammo-crossbow-bolts-extra-attack';
  IF v_ammo_count IS DISTINCT FROM 19 THEN RAISE EXCEPTION 'V5_LOADING_COMBAT_SHEET_AMMO_NOT_CONSUMED: %',v_ammo_count; END IF;
  SELECT (item.value->>'quantity')::integer INTO v_ammo_count
    FROM gm_combat.combatant_states c,
         jsonb_array_elements(c.resource_snapshot #> '{inventoryState,items}') item(value)
   WHERE c.room_id=v_room AND c.encounter_id=v_encounter.encounter_id
     AND c.actor_id=v_pc_two::text AND item.value->>'instanceId'='ammo-crossbow-bolts-extra-attack';
  IF v_ammo_count IS DISTINCT FROM 19 THEN RAISE EXCEPTION 'V5_LOADING_RESOURCE_AMMO_NOT_CONSUMED: %',v_ammo_count; END IF;

  SELECT attack_action_attacks_total,attack_action_attacks_remaining,
         attack_action_loading_weapon_ids
    INTO v_count,v_remaining,v_loading_ids
    FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  IF v_count<>2 OR v_remaining<>1
     OR NOT ('weapon-heavy-crossbow-extra-attack'=ANY(v_loading_ids)) THEN
    RAISE EXCEPTION 'V5_LOADING_ATTACK_BUDGET_OR_WEAPON_EVIDENCE_INVALID: total=% remaining=% loading=%',
      v_count,v_remaining,v_loading_ids;
  END IF;

  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  v_marker:=format('[[SALDIRI_ISTEGI:%s:%s:%s:normal]]',
    v_pc_two::text,v_goblin,'weapon-heavy-crossbow-extra-attack');
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm','Aynı Ağır Arbalet ile ikinci saldırı denemesi. '||v_marker,'party');
  v_caught:=false;
  BEGIN
    PERFORM public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_ATTACK_LOADING_PROPERTY_LIMIT_REACHED';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_LOADING_CROSSBOW_FIRED_TWICE_IN_ONE_ATTACK_ACTION'; END IF;

  SELECT attack_action_attacks_remaining,attack_action_loading_weapon_ids
    INTO v_remaining,v_loading_ids
    FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  IF v_remaining<>1 OR cardinality(v_loading_ids)<>1 THEN
    RAISE EXCEPTION 'S02_LOADING_REJECTION_SPENT_EXTRA_ATTACK: remaining=% loading=%',
      v_remaining,v_loading_ids;
  END IF;
  SELECT count(*) INTO v_count
    FROM gm_s02.receipts
   WHERE room_id=v_room AND member_id=v_pc_two
     AND result->>'encounter_id'=v_encounter.encounter_id::text
     AND result->>'roll_kind'='weapon_attack'
     AND result->>'weapon_instance_id'='weapon-heavy-crossbow-extra-attack';
  IF v_count<>1 THEN RAISE EXCEPTION 'S02_LOADING_REJECTION_CREATED_EXTRA_RECEIPT: %',v_count; END IF;
  SELECT (item.value->>'quantity')::integer INTO v_ammo_count
    FROM public.dnd_players p,
         jsonb_array_elements(p.character #> '{inventoryState,items}') item(value)
   WHERE p.id=v_pc_two AND item.value->>'instanceId'='ammo-crossbow-bolts-extra-attack';
  IF v_ammo_count IS DISTINCT FROM 19 THEN RAISE EXCEPTION 'V5_LOADING_REJECTION_CONSUMED_EXTRA_AMMO: %',v_ammo_count; END IF;

  -- PHB 2014 Crossbow Expert ignores Loading on a proficient crossbow.
  -- It does not waive ammunition consumption: each committed shot still spends one bolt.
  SELECT character INTO v_pc_sheet
    FROM public.dnd_players
   WHERE id=v_pc_two AND room_id=v_room AND role='player'
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_CROSSBOW_EXPERT_PLAYER_MISSING'; END IF;
  v_pc_sheet:=jsonb_set(v_pc_sheet,'{featChoices}',jsonb_build_array(jsonb_build_object(
    'featId','feat_phb_2014_crossbow_expert','featName','Arbalet Uzmanı'
  )),true);

  UPDATE public.dnd_players SET character=v_pc_sheet
   WHERE id=v_pc_two AND room_id=v_room;
  UPDATE gm_s02.bindings
     SET approved_sheet=v_pc_sheet,approved_revision=revision
   WHERE room_id=v_room AND member_id=v_pc_two;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_CROSSBOW_EXPERT_APPROVAL_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=v_pc_sheet,
         resource_snapshot=jsonb_build_object(
           'spellcasting',coalesce(v_pc_sheet->'spellcasting','{}'::jsonb),
           'inventoryState',v_pc_sheet->'inventoryState',
           'turnEconomy',coalesce(v_pc_sheet->'turnEconomy','{}'::jsonb)
         ),
         source_revision=(SELECT revision FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc_two),
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_CROSSBOW_EXPERT_COMBATANT_SYNC_FAILED'; END IF;

  -- Reset this test actor's turn budget to isolate the feat-specific second action.
  UPDATE gm_combat.turn_economy
     SET action_used=false,bonus_action_used=false,reaction_used=false,
         two_weapon_attack_eligible=false,attack_action_weapon_instance_id=NULL,
         attack_action_attacks_total=1,attack_action_attacks_remaining=0,
         attack_action_loading_weapon_ids=ARRAY[]::text[],
         attack_action_weapon_instance_ids=ARRAY[]::text[],
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_CROSSBOW_EXPERT_TURN_RESET_FAILED'; END IF;

  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  v_marker:=format('[[SALDIRI_ISTEGI:%s:%s:%s:normal]]',
    v_pc_two::text,v_goblin,'weapon-heavy-crossbow-extra-attack');
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm','Arbalet Uzmanı ilk Ağır Arbalet atışı. '||v_marker,'party');
  v_result:=public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  IF v_result->'result'->>'attack_action_attacks_total'<>'2'
     OR v_result->'result'->>'weapon_loading'<>'false' THEN
    RAISE EXCEPTION 'S02_CROSSBOW_EXPERT_FIRST_ATTACK_RECEIPT_INVALID: %',v_result;
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  v_apply:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,'71000000-0000-4000-8000-000000000002',v_pc_two,
    '65000000-0000-4000-8000-000000000022',
    '66000000-0000-4000-8000-000000000022',
    '67000000-0000-4000-8000-000000000022',
    'crossbow-expert-loading-first:'||(v_result->>'receipt_id'),
    'sha256:'||repeat('f',64),(v_result->>'receipt_id')::uuid
  );
  IF v_apply->>'status'<>'committed'
     OR v_apply->'ammunition_consumed'->>'instance_id'<>'ammo-crossbow-bolts-extra-attack'
     OR (v_apply->'ammunition_consumed'->>'quantity_consumed')::integer<>1 THEN
    RAISE EXCEPTION 'V5_CROSSBOW_EXPERT_FIRST_ATTACK_OR_AMMO_COMMIT_FAILED: %',v_apply;
  END IF;

  SELECT attack_action_attacks_remaining,attack_action_loading_weapon_ids
    INTO v_remaining,v_loading_ids
    FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  IF v_remaining<>1 OR cardinality(v_loading_ids)<>0 THEN
    RAISE EXCEPTION 'V5_CROSSBOW_EXPERT_FIRST_ATTACK_BUDGET_INVALID: remaining=% loading=%',
      v_remaining,v_loading_ids;
  END IF;

  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  v_marker:=format('[[SALDIRI_ISTEGI:%s:%s:%s:normal]]',
    v_pc_two::text,v_goblin,'weapon-heavy-crossbow-extra-attack');
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm','Arbalet Uzmanı aynı Ağır Arbalet ile ikinci atışı yapar. '||v_marker,'party');
  v_result:=public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  IF v_result->'result'->>'attack_action_attacks_total'<>'2'
     OR v_result->'result'->>'weapon_loading'<>'false' THEN
    RAISE EXCEPTION 'S02_CROSSBOW_EXPERT_SECOND_ATTACK_RECEIPT_INVALID: %',v_result;
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  v_apply:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,'71000000-0000-4000-8000-000000000002',v_pc_two,
    '65000000-0000-4000-8000-000000000023',
    '66000000-0000-4000-8000-000000000023',
    '67000000-0000-4000-8000-000000000023',
    'crossbow-expert-loading-second:'||(v_result->>'receipt_id'),
    'sha256:'||repeat('8',64),(v_result->>'receipt_id')::uuid
  );
  IF v_apply->>'status'<>'committed'
     OR v_apply->'ammunition_consumed'->>'instance_id'<>'ammo-crossbow-bolts-extra-attack'
     OR (v_apply->'ammunition_consumed'->>'quantity_consumed')::integer<>1 THEN
    RAISE EXCEPTION 'V5_CROSSBOW_EXPERT_SECOND_ATTACK_OR_AMMO_COMMIT_FAILED: %',v_apply;
  END IF;

  SELECT (item.value->>'quantity')::integer INTO v_ammo_count
    FROM public.dnd_players p,
         jsonb_array_elements(p.character #> '{inventoryState,items}') item(value)
   WHERE p.id=v_pc_two AND item.value->>'instanceId'='ammo-crossbow-bolts-extra-attack';
  IF v_ammo_count IS DISTINCT FROM 17 THEN
    RAISE EXCEPTION 'V5_CROSSBOW_EXPERT_PLAYER_AMMO_NOT_CONSUMED_PER_SHOT: %',v_ammo_count;
  END IF;
  SELECT (item.value->>'quantity')::integer INTO v_ammo_count
    FROM gm_s02.bindings b,
         jsonb_array_elements(b.approved_sheet #> '{inventoryState,items}') item(value)
   WHERE b.room_id=v_room AND b.member_id=v_pc_two
     AND item.value->>'instanceId'='ammo-crossbow-bolts-extra-attack';
  IF v_ammo_count IS DISTINCT FROM 17 THEN
    RAISE EXCEPTION 'V5_CROSSBOW_EXPERT_APPROVED_AMMO_NOT_SYNCED: %',v_ammo_count;
  END IF;

  SELECT attack_action_attacks_total,attack_action_attacks_remaining,attack_action_loading_weapon_ids
    INTO v_count,v_remaining,v_loading_ids
    FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  IF v_count<>2 OR v_remaining<>0 OR cardinality(v_loading_ids)<>0 THEN
    RAISE EXCEPTION 'V5_CROSSBOW_EXPERT_ATTACK_BUDGET_INVALID: total=% remaining=% loading=%',
      v_count,v_remaining,v_loading_ids;
  END IF;

  -- Crossbow Expert does not grant crossbow proficiency. A Valor Bard has
  -- Extra Attack but is not proficient with a Heavy Crossbow; Loading must still
  -- stop the second shot even though the feat itself is present.
  SELECT character INTO v_pc_sheet
    FROM public.dnd_players
   WHERE id=v_pc_two AND room_id=v_room AND role='player'
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_CROSSBOW_EXPERT_NONPROFICIENT_PLAYER_MISSING'; END IF;
  v_pc_sheet:=jsonb_set(v_pc_sheet,'{class}',to_jsonb('Bard'::text),true);
  v_pc_sheet:=jsonb_set(v_pc_sheet,'{level}',to_jsonb(6),true);
  v_pc_sheet:=jsonb_set(v_pc_sheet,'{subclass}',to_jsonb('valor'::text),true);
  v_pc_sheet:=jsonb_set(v_pc_sheet,'{subclassName}',to_jsonb('College of Valor'::text),true);
  v_pc_sheet:=jsonb_set(v_pc_sheet,'{fightingStyle}',to_jsonb(''::text),true);
  v_pc_sheet:=jsonb_set(v_pc_sheet,'{weaponProficiencies}','[]'::jsonb,true);
  v_pc_sheet:=jsonb_set(v_pc_sheet,'{classWeaponProficiencies}','[]'::jsonb,true);

  UPDATE public.dnd_players SET character=v_pc_sheet
   WHERE id=v_pc_two AND room_id=v_room;
  UPDATE gm_s02.bindings
     SET approved_sheet=v_pc_sheet,approved_revision=revision
   WHERE room_id=v_room AND member_id=v_pc_two;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_CROSSBOW_EXPERT_NONPROFICIENT_APPROVAL_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=v_pc_sheet,
         resource_snapshot=jsonb_build_object(
           'spellcasting',coalesce(v_pc_sheet->'spellcasting','{}'::jsonb),
           'inventoryState',v_pc_sheet->'inventoryState',
           'turnEconomy',coalesce(v_pc_sheet->'turnEconomy','{}'::jsonb)
         ),
         source_revision=(SELECT revision FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc_two),
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_CROSSBOW_EXPERT_NONPROFICIENT_COMBATANT_SYNC_FAILED'; END IF;

  UPDATE gm_combat.turn_economy
     SET action_used=false,bonus_action_used=false,reaction_used=false,
         two_weapon_attack_eligible=false,attack_action_weapon_instance_id=NULL,
         attack_action_attacks_total=1,attack_action_attacks_remaining=0,
         attack_action_loading_weapon_ids=ARRAY[]::text[],
         attack_action_weapon_instance_ids=ARRAY[]::text[],
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_CROSSBOW_EXPERT_NONPROFICIENT_TURN_RESET_FAILED'; END IF;

  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  v_marker:=format('[[SALDIRI_ISTEGI:%s:%s:%s:normal]]',
    v_pc_two::text,v_goblin,'weapon-heavy-crossbow-extra-attack');
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm','Uzmanlığı olmayan Yiğitlik Ozanı ilk Ağır Arbalet atışını yapar. '||v_marker,'party');
  v_result:=public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  IF v_result->'result'->>'attack_action_attacks_total'<>'2'
     OR v_result->'result'->>'weapon_loading'<>'true' THEN
    RAISE EXCEPTION 'S02_CROSSBOW_EXPERT_NONPROFICIENT_FIRST_ATTACK_INVALID: %',v_result;
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  v_apply:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,'71000000-0000-4000-8000-000000000002',v_pc_two,
    '65000000-0000-4000-8000-000000000024',
    '66000000-0000-4000-8000-000000000024',
    '67000000-0000-4000-8000-000000000024',
    'crossbow-expert-nonproficient-first:'||(v_result->>'receipt_id'),
    'sha256:'||repeat('9',64),(v_result->>'receipt_id')::uuid
  );
  IF v_apply->>'status'<>'committed'
     OR v_apply->'ammunition_consumed'->>'instance_id'<>'ammo-crossbow-bolts-extra-attack'
     OR (v_apply->'ammunition_consumed'->>'quantity_consumed')::integer<>1 THEN
    RAISE EXCEPTION 'V5_CROSSBOW_EXPERT_NONPROFICIENT_FIRST_ATTACK_COMMIT_FAILED: %',v_apply;
  END IF;

  SELECT count(*) INTO v_count
    FROM gm_s02.receipts
   WHERE room_id=v_room AND member_id=v_pc_two
     AND result->>'encounter_id'=v_encounter.encounter_id::text
     AND result->>'weapon_instance_id'='weapon-heavy-crossbow-extra-attack';

  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  v_marker:=format('[[SALDIRI_ISTEGI:%s:%s:%s:normal]]',
    v_pc_two::text,v_goblin,'weapon-heavy-crossbow-extra-attack');
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm','Uzmanlığı olmayan Arbalet Uzmanı ikinci atışı deniyor. '||v_marker,'party');
  v_caught:=false;
  BEGIN
    PERFORM public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_ATTACK_LOADING_PROPERTY_LIMIT_REACHED';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN
    RAISE EXCEPTION 'S02_CROSSBOW_EXPERT_WRONGLY_IGNORED_LOADING_WITHOUT_PROFICIENCY';
  END IF;

  SELECT count(*) INTO v_remaining
    FROM gm_s02.receipts
   WHERE room_id=v_room AND member_id=v_pc_two
     AND result->>'encounter_id'=v_encounter.encounter_id::text
     AND result->>'weapon_instance_id'='weapon-heavy-crossbow-extra-attack';
  IF v_remaining<>v_count THEN
    RAISE EXCEPTION 'S02_CROSSBOW_EXPERT_REJECTED_ATTACK_CREATED_RECEIPT: before=% after=%',
      v_count,v_remaining;
  END IF;

  SELECT (item.value->>'quantity')::integer INTO v_ammo_count
    FROM public.dnd_players p,
         jsonb_array_elements(p.character #> '{inventoryState,items}') item(value)
   WHERE p.id=v_pc_two AND item.value->>'instanceId'='ammo-crossbow-bolts-extra-attack';
  IF v_ammo_count IS DISTINCT FROM 16 THEN
    RAISE EXCEPTION 'V5_CROSSBOW_EXPERT_REJECTED_ATTACK_CONSUMED_AMMO: %',v_ammo_count;
  END IF;

  -- GM turn advance must clear every Attack-action and Loading marker, not merely
  -- reset the generic action_used boolean.
  v_next_actor:=v_encounter.initiative_state->'order'->((v_turn_index+1) %
    jsonb_array_length(v_encounter.initiative_state->'order'))->>'actor_id';
  v_turn_revision:=(v_apply->>'resulting_revision')::bigint;
  v_turn_result:=public.gm_v5_advance_turn_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_turn_revision,v_encounter.created_by,
    '68000000-0000-4000-8000-000000000021',
    '69000000-0000-4000-8000-000000000021',
    '6a000000-0000-4000-8000-000000000021',
    'extra-attack-loading-turn:'||(v_result->>'receipt_id'),
    'sha256:'||repeat('e',64)
  );
  IF v_turn_result->>'status'<>'committed'
     OR v_turn_result->'receipt'->>'current_actor_id' IS DISTINCT FROM v_next_actor THEN
    RAISE EXCEPTION 'V5_EXTRA_ATTACK_LOADING_TURN_ADVANCE_FAILED: %',v_turn_result;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM gm_combat.turn_economy
     WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_next_actor
       AND action_used=false AND bonus_action_used=false AND reaction_used=false
       AND two_weapon_attack_eligible=false
       AND attack_action_weapon_instance_id IS NULL
       AND attack_action_attacks_total=1 AND attack_action_attacks_remaining=0
       AND cardinality(attack_action_loading_weapon_ids)=0
       AND cardinality(attack_action_weapon_instance_ids)=0
  ) THEN
    RAISE EXCEPTION 'V5_EXTRA_ATTACK_LOADING_TURN_BUDGET_NOT_RESET';
  END IF;
END;
$extra_attack_loading$;
