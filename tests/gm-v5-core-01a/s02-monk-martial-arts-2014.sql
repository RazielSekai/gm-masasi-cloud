-- D&D 5e 2014 Monk Martial Arts acceptance:
-- Monk weapon Dexterity/die, unarmed strike, Extra Attack sequencing,
-- free bonus unarmed strike, reach, armor fallback, and Ki-Empowered Strikes.
BEGIN;
DO $monk_martial_arts$
DECLARE
  v_room uuid:='16000000-0000-4000-8000-000000000001';
  v_pc_one uuid:='16400000-0000-4000-8000-000000000001';
  v_pc_two uuid:='16400000-0000-4000-8000-000000000002';
  v_user_one uuid:='71000000-0000-4000-8000-000000000001';
  v_user_two uuid:='71000000-0000-4000-8000-000000000002';
  v_goblin text:='npc:goblin-scout';
  v_encounter gm_combat.encounters%ROWTYPE;
  v_encounter_id uuid;
  v_world uuid;
  v_campaign uuid;
  v_gm uuid:='70000000-0000-4000-8000-000000000001';
  v_display_monk text;
  v_display_target text;
  v_target_character jsonb;
  v_target_sheet_revision bigint;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_character jsonb;
  v_dagger jsonb;
  v_shortsword jsonb;
  v_longsword jsonb;
  v_ranged_weapon jsonb;
  v_shield jsonb;
  v_armor jsonb;
  v_order_index integer;
  v_sheet_revision bigint;
  v_scene jsonb;
  v_marker text;
  v_room_turn integer;
  v_result jsonb;
  v_apply jsonb;
  v_caught boolean;
  v_hp_before integer;
  v_hp_after integer;
  v_empty_inventory jsonb;
  v_dagger_plus_unarmed jsonb;
  v_apply_request_1 uuid:='ea210000-0000-4000-8000-000000000001';
  v_apply_command_1 uuid:='ea310000-0000-4000-8000-000000000001';
  v_apply_operation_1 uuid:='ea410000-0000-4000-8000-000000000001';
  v_apply_request_2 uuid:='ea210000-0000-4000-8000-000000000002';
  v_apply_command_2 uuid:='ea310000-0000-4000-8000-000000000002';
  v_apply_operation_2 uuid:='ea410000-0000-4000-8000-000000000002';
  v_apply_request_3 uuid:='ea210000-0000-4000-8000-000000000003';
  v_apply_command_3 uuid:='ea310000-0000-4000-8000-000000000003';
  v_apply_operation_3 uuid:='ea410000-0000-4000-8000-000000000003';
  v_apply_request_4 uuid:='ea210000-0000-4000-8000-000000000004';
  v_apply_command_4 uuid:='ea310000-0000-4000-8000-000000000004';
  v_apply_operation_4 uuid:='ea410000-0000-4000-8000-000000000004';
  v_apply_request_5 uuid:='ea210000-0000-4000-8000-000000000005';
  v_apply_command_5 uuid:='ea310000-0000-4000-8000-000000000005';
  v_apply_operation_5 uuid:='ea410000-0000-4000-8000-000000000005';
BEGIN
  IF to_regprocedure('public.s02_roll_gm_weapon_attack_v1(text,text,integer)') IS NULL
     OR to_regprocedure('gm_s02.is_2014_monk_weapon(jsonb)') IS NULL
     OR to_regprocedure('gm_s02.monk_martial_arts_eligible_2014(jsonb)') IS NULL
     OR to_regprocedure('gm_s02.monk_martial_arts_die_sides_2014(integer)') IS NULL
     OR NOT has_function_privilege('authenticated',
       'public.s02_roll_gm_weapon_attack_v1(text,text,integer)','EXECUTE')
     OR has_function_privilege('anon',
       'public.s02_roll_gm_weapon_attack_v1(text,text,integer)','EXECUTE')
     OR has_function_privilege('anon','gm_s02.is_2014_monk_weapon(jsonb)','EXECUTE')
     OR has_function_privilege('authenticated','gm_s02.is_2014_monk_weapon(jsonb)','EXECUTE') THEN
    RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_RPC_OR_ACL_MISSING';
  END IF;

  IF gm_s02.monk_martial_arts_die_sides_2014(1)<>4
     OR gm_s02.monk_martial_arts_die_sides_2014(4)<>4
     OR gm_s02.monk_martial_arts_die_sides_2014(5)<>6
     OR gm_s02.monk_martial_arts_die_sides_2014(10)<>6
     OR gm_s02.monk_martial_arts_die_sides_2014(11)<>8
     OR gm_s02.monk_martial_arts_die_sides_2014(16)<>8
     OR gm_s02.monk_martial_arts_die_sides_2014(17)<>10
     OR gm_s02.monk_martial_arts_die_sides_2014(20)<>10
     OR gm_s02.monk_martial_arts_die_sides_2014(21)<>0 THEN
    RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_DIE_PROGRESSION_INVALID';
  END IF;

  v_dagger:=jsonb_build_object(
    'instanceId','weapon-dagger-monk-ma-001','quantity',1,'equippedSlot','mainHand','twoHanded',false,
    'snapshot',jsonb_build_object('category','weapon','name','Hançer','weaponSourceName','Dagger',
      'weaponCategory','basit','weaponKindCode','M','damage','1d4','damageType','piercing',
      'properties',jsonb_build_array('F','L','T'),'magical',false,'effects','{}'::jsonb)
  );
  v_shortsword:=jsonb_build_object(
    'instanceId','weapon-shortsword-monk-ma-001','quantity',1,'equippedSlot','mainHand','twoHanded',false,
    'snapshot',jsonb_build_object('category','weapon','name','Kısa Kılıç','weaponSourceName','Shortsword',
      'weaponCategory','askeri','weaponKindCode','M','damage','1d6','damageType','piercing',
      'properties',jsonb_build_array('F','L'),'magical',false)
  );
  v_longsword:=jsonb_build_object(
    'instanceId','weapon-longsword-monk-ma-001','quantity',1,'equippedSlot','offHand','twoHanded',false,
    'snapshot',jsonb_build_object('category','weapon','name','Uzun Kılıç','weaponSourceName','Longsword',
      'weaponCategory','askeri','weaponKindCode','M','damage','1d8','damageType','slashing',
      'properties',jsonb_build_array('V'),'magical',false)
  );
  v_ranged_weapon:=jsonb_build_object(
    'instanceId','weapon-sling-monk-ma-001','quantity',1,'equippedSlot','rangedWeapon',
    'snapshot',jsonb_build_object('category','weapon','name','Sapan','weaponSourceName','Sling',
      'weaponCategory','basit','weaponKindCode','R','damage','1d4','damageType','bludgeoning',
      'properties',jsonb_build_array('A'),'magical',false)
  );
  v_shield:=jsonb_build_object('instanceId','shield-monk-ma-001','quantity',1,'equippedSlot','shield',
    'snapshot',jsonb_build_object('category','shield','name','Kalkan'));
  v_armor:=jsonb_build_object('instanceId','armor-monk-ma-001','quantity',1,'equippedSlot','armor',
    'snapshot',jsonb_build_object('category','armor','name','Hafif Zırh','ac',12,'armorType','light'));

  IF NOT gm_s02.is_2014_monk_weapon(v_dagger)
     OR NOT gm_s02.is_2014_monk_weapon(v_shortsword)
     OR gm_s02.is_2014_monk_weapon(v_longsword)
     OR gm_s02.is_2014_monk_weapon(v_ranged_weapon) THEN
    RAISE EXCEPTION 'S02_MONK_WEAPON_2014_CLASSIFICATION_INVALID';
  END IF;
  v_longsword:=jsonb_set(v_longsword,'{twoHanded}','true'::jsonb,true);
  IF gm_s02.is_2014_monk_weapon(v_longsword) THEN
    RAISE EXCEPTION 'S02_MONK_WEAPON_FIXED_TWO_HANDED_RESTRICTION_MISSING';
  END IF;
  v_longsword:=jsonb_set(v_longsword,'{twoHanded}','false'::jsonb,true);

  v_character:=jsonb_build_object('class','Monk','level',6,
    'inventoryState',jsonb_build_object('items',jsonb_build_array(v_dagger)),
    'abilityScores',jsonb_build_object('str',10,'dex',16,'con',14,'int',10,'wis',16,'cha',10),
    'speed',40);
  IF gm_s02.character_armor_class_2014(v_character)<>16 THEN
    RAISE EXCEPTION 'S02_MONK_UNARMORED_DEFENSE_AC_INVALID';
  END IF;
  IF gm_s02.character_armor_class_2014(jsonb_set(v_character,
       '{inventoryState,items}',jsonb_build_array(v_armor),true))<>15 THEN
    RAISE EXCEPTION 'S02_MONK_UNARMORED_DEFENSE_ARMOR_SUPPRESSION_INVALID';
  END IF;
  IF gm_s02.character_armor_class_2014(jsonb_set(v_character,
       '{inventoryState,items}',jsonb_build_array(v_shield),true))<>15 THEN
    RAISE EXCEPTION 'S02_MONK_UNARMORED_DEFENSE_SHIELD_SUPPRESSION_INVALID';
  END IF;
  IF NOT gm_s02.monk_martial_arts_eligible_2014(v_character)
     OR NOT gm_s02.monk_martial_arts_eligible_2014(jsonb_set(v_character,
        '{inventoryState,items}','[]'::jsonb,true))
     OR gm_s02.monk_martial_arts_eligible_2014(jsonb_set(v_character,
        '{inventoryState,items}',jsonb_build_array(v_dagger,v_longsword),true))
     OR gm_s02.monk_martial_arts_eligible_2014(jsonb_set(v_character,
        '{inventoryState,items}',jsonb_build_array(v_dagger,v_shield),true))
     OR gm_s02.monk_martial_arts_eligible_2014(jsonb_set(v_character,
        '{inventoryState,items}',jsonb_build_array(v_armor),true))
     OR gm_s02.monk_martial_arts_eligible_2014(jsonb_set(v_character,'{class}',to_jsonb('Fighter'::text),true)) THEN
    RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_EQUIPMENT_GATES_INVALID';
  END IF;

  -- Build an isolated encounter inside this rollback-only transaction.
  -- Previous CORE-01A feature tests intentionally roll back their synthetic combat.
  SELECT world_id,campaign_id INTO v_world,v_campaign
    FROM gm_runtime.room_scopes WHERE room_id=v_room;
  IF v_world IS NULL OR v_campaign IS NULL THEN
    RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_FIXTURE_SCOPE_MISSING';
  END IF;
  INSERT INTO auth.users(id) VALUES(v_user_one),(v_user_two),(v_gm)
    ON CONFLICT(id) DO NOTHING;

  UPDATE public.dnd_players
     SET character=coalesce(character,'{}'::jsonb)||jsonb_build_object(
       'class','Monk','level',6,'race','Halfling','size','Small','hitDie',8,'speed',40,
       'abilityScores',jsonb_build_object('str',10,'dex',16,'con',14,'int',10,'wis',16,'cha',10),
       'inventoryState',jsonb_build_object('items',jsonb_build_array(v_dagger)),
       'classResources',jsonb_build_object('monk.ki',
         jsonb_build_object('max',6,'current',6,'recharge','short_or_long_rest')),
       'conditions','[]'::jsonb
     )
   WHERE id=v_pc_two AND room_id=v_room AND role='player'
   RETURNING character INTO v_character;
  IF v_character IS NULL THEN RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_PLAYER_FIXTURE_MISSING'; END IF;

  UPDATE gm_s02.bindings
     SET revision=revision+1,approved_revision=revision+1,approved_sheet=v_character
   WHERE room_id=v_room AND member_id=v_pc_two AND user_id=v_user_two
   RETURNING revision INTO v_sheet_revision;
  IF v_sheet_revision IS NULL THEN RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_BINDING_FIXTURE_MISSING'; END IF;

  UPDATE public.dnd_players
     SET character=coalesce(character,'{}'::jsonb)||jsonb_build_object(
       'class','Wizard','level',5,'race','Human','size','Medium','hitDie',6,'speed',30,
       'abilityScores',jsonb_build_object('str',10,'dex',10,'con',10,'int',16,'wis',12,'cha',10),
       'inventoryState',jsonb_build_object('items','[]'::jsonb),
       'conditions','[]'::jsonb
     )
   WHERE id=v_pc_one AND room_id=v_room AND role='player'
   RETURNING character INTO v_target_character;
  IF v_target_character IS NULL THEN RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_TARGET_PLAYER_MISSING'; END IF;

  UPDATE gm_s02.bindings
     SET revision=revision+1,approved_revision=revision+1,approved_sheet=v_target_character
   WHERE room_id=v_room AND member_id=v_pc_one AND user_id=v_user_one
   RETURNING revision INTO v_target_sheet_revision;
  IF v_target_sheet_revision IS NULL THEN RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_TARGET_BINDING_MISSING'; END IF;

  SELECT display_name INTO v_display_monk FROM public.dnd_players
   WHERE id=v_pc_two AND room_id=v_room AND role='player';
  SELECT display_name INTO v_display_target FROM public.dnd_players
   WHERE id=v_pc_one AND room_id=v_room AND role='player';

  UPDATE gm_combat.encounters
     SET status='ended',updated_at=clock_timestamp()
   WHERE room_id=v_room AND status IN ('collecting_initiative','active','paused');

  v_encounter_id:=gen_random_uuid();
  INSERT INTO gm_combat.encounters(
    encounter_id,room_id,world_id,campaign_id,status,revision,
    roster_snapshot,created_by,initiative_state
  ) VALUES (
    v_encounter_id,v_room,v_world,v_campaign,'active',1,
    jsonb_build_object(
      'players',jsonb_build_array(
        jsonb_build_object('actor_id',v_pc_two::text),
        jsonb_build_object('actor_id',v_pc_one::text)
      ),
      'npcs',jsonb_build_array(jsonb_build_object('actor_id',v_goblin))
    ),
    v_gm,
    jsonb_build_object(
      'status','active','round',1,'turn_index',0,
      'current_actor_id',v_pc_two::text,
      'order',jsonb_build_array(
        jsonb_build_object('actor_id',v_pc_two::text,'actor_type','player',
          'display_name',coalesce(v_display_monk,'Monk Test Player'),
          'initiative_roll',18,'initiative_modifier',0,'initiative_total',18),
        jsonb_build_object('actor_id',v_pc_one::text,'actor_type','player',
          'display_name',coalesce(v_display_target,'Wizard Test Player'),
          'initiative_roll',15,'initiative_modifier',0,'initiative_total',15),
        jsonb_build_object('actor_id',v_goblin,'actor_type','npc',
          'display_name','Goblin Scout','initiative_roll',12,'initiative_modifier',0,'initiative_total',12)
      )
    )
  ) RETURNING * INTO v_encounter;

  INSERT INTO gm_combat.combatant_states(
    room_id,encounter_id,actor_id,actor_type,display_name,
    hit_points,maximum_hit_points,temporary_hit_points,armor_class,
    ability_scores,conditions,source_revision,state_revision,
    sheet_snapshot,resource_snapshot
  ) VALUES
    (v_room,v_encounter.encounter_id,v_pc_two::text,'player',
      coalesce(v_display_monk,'Monk Test Player'),20,20,0,16,
      v_character->'abilityScores','[]'::jsonb,v_sheet_revision,1,v_character,
      jsonb_build_object('spellcasting',coalesce(v_character->'spellcasting','{}'::jsonb),
        'monk_ki',jsonb_build_object('current',6,'maximum',6,'recharge','short_or_long_rest'))),
    (v_room,v_encounter.encounter_id,v_pc_one::text,'player',
      coalesce(v_display_target,'Wizard Test Player'),20,20,0,14,
      v_target_character->'abilityScores','[]'::jsonb,v_target_sheet_revision,1,v_target_character,
      '{}'::jsonb),
    (v_room,v_encounter.encounter_id,v_goblin,'npc','Goblin Scout',30,30,0,1,
      jsonb_build_object('str',10,'dex',10,'con',10,'int',10,'wis',10,'cha',10),
      '[]'::jsonb,1,1,
      jsonb_build_object('statBlock',jsonb_build_object(
        'size','Small','abilityScores',jsonb_build_object('str',10,'dex',10,'con',10,'int',10,'wis',10,'cha',10))),
      '{}'::jsonb);

  IF (SELECT movement_speed_ft FROM gm_combat.combatant_states
       WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text)<>40 THEN
    RAISE EXCEPTION 'S02_MONK_UNARMORED_MOVEMENT_DID_NOT_REACH_COMBATANT_STATE';
  END IF;
  IF (SELECT movement_speed_ft FROM gm_combat.combatant_states
       WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_one::text)<>30 THEN
    RAISE EXCEPTION 'S02_BASE_WALKING_SPEED_SYNC_INVALID';
  END IF;

  SELECT (entry.ordinality-1)::integer INTO v_order_index
    FROM jsonb_array_elements(v_encounter.initiative_state->'order')
         WITH ORDINALITY entry(value,ordinality)
   WHERE entry.value->>'actor_id'=v_pc_two::text;
  IF v_order_index IS NULL THEN RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_ACTOR_NOT_IN_ORDER'; END IF;

  UPDATE gm_combat.combatant_states
     SET hit_points=20,maximum_hit_points=20,temporary_hit_points=0,armor_class=16,
         ability_scores=v_character->'abilityScores',conditions='[]'::jsonb,dodge_active=false,
         source_revision=v_sheet_revision,sheet_snapshot=v_character,
         resource_snapshot=coalesce(resource_snapshot,'{}'::jsonb)
           ||jsonb_build_object('monk_ki',jsonb_build_object('current',6,'maximum',6,
             'recharge','short_or_long_rest'))
           ||jsonb_build_object('spellcasting',coalesce(v_character->'spellcasting','{}'::jsonb)),
         state_revision=state_revision+1
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_COMBATANT_FIXTURE_MISSING'; END IF;

  UPDATE gm_combat.combatant_states
     SET hit_points=30,maximum_hit_points=30,temporary_hit_points=0,armor_class=1,
         conditions='[]'::jsonb,dodge_active=false,
         sheet_snapshot=jsonb_build_object('statBlock',jsonb_build_object('size','Small')),
         state_revision=state_revision+1
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_goblin;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_TARGET_FIXTURE_MISSING'; END IF;

  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(
           jsonb_set(coalesce(initiative_state,'{}'::jsonb),'{current_actor_id}',to_jsonb(v_pc_two::text),true),
           '{turn_index}',to_jsonb(v_order_index),true
         ),revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_encounter;

  v_scene:=jsonb_build_object(
    'schemaVersion','1','generatorVersion','1.0.0','type','zindan',
    'seed','monk-martial-arts-2014','width',20,'height',20,
    'settings',jsonb_build_object('grid',true),
    'meta',jsonb_build_object('combatEncounterId',v_encounter.encounter_id::text),
    'geometry',jsonb_build_object('grid',to_jsonb(array_fill(repeat('.',20),ARRAY[20]))),
    'entities',jsonb_build_array(
      jsonb_build_object('id','monk-token','kind','pc','x',0,'y',0,'actorId',v_pc_two::text),
      jsonb_build_object('id','other-pc-token','kind','pc','x',10,'y',10,'actorId',v_pc_one::text),
      jsonb_build_object('id','goblin-token','kind','enemy','x',1,'y',0,'actorId',v_goblin)
    )
  );
  INSERT INTO gm_scene.room_scenes(room_id,revision,scene_json,scene_digest,updated_by)
  VALUES(v_room,1,v_scene,repeat('d',64),v_user_two)
  ON CONFLICT(room_id) DO UPDATE
    SET revision=gm_scene.room_scenes.revision+1,scene_json=EXCLUDED.scene_json,
        scene_digest=EXCLUDED.scene_digest,updated_by=EXCLUDED.updated_by,
        updated_at=clock_timestamp();

  UPDATE gm_combat.turn_economy
     SET actor_id=v_pc_two::text,turn_index=v_order_index,
         round_no=coalesce((v_encounter.initiative_state->>'round')::integer,1),
         turn_id=gen_random_uuid(),action_used=false,bonus_action_used=false,
         attack_action_attacks_total=2,attack_action_attacks_remaining=2,
         attack_action_weapon_instance_ids=ARRAY[]::text[],
         attack_action_loading_weapon_ids=ARRAY[]::text[],
         attack_action_weapon_instance_id=NULL,
         two_weapon_attack_eligible=false,sneak_attack_used=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_turn;
  IF v_turn.turn_id IS NULL THEN
    INSERT INTO gm_combat.turn_economy(
      room_id,encounter_id,turn_id,round_no,turn_index,actor_id,
      action_used,bonus_action_used,reaction_used,movement_remaining_ft,
      revision,attack_action_attacks_total,attack_action_attacks_remaining,
      attack_action_weapon_instance_ids,attack_action_loading_weapon_ids
    ) VALUES(
      v_room,v_encounter.encounter_id,gen_random_uuid(),1,v_order_index,v_pc_two::text,
      false,false,false,40,1,2,2,ARRAY[]::text[],ARRAY[]::text[]
    ) RETURNING * INTO v_turn;
  END IF;
  IF v_turn.turn_id IS NULL THEN RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_TURN_FIXTURE_MISSING'; END IF;

  SELECT turn_no INTO v_room_turn FROM public.dnd_rooms WHERE id=v_room;
  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM setseed(0.37);

  -- First attack: the equipped simple melee Monk weapon uses DEX and the d6
  -- Martial Arts die, even though the dagger's native damage die is d4.
  v_marker:=format('[[SALDIRI_ISTEGI:%s:%s:%s:normal]]',
    v_pc_two::text,v_goblin,'weapon-dagger-monk-ma-001');
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_turn-1,NULL,'gm','Hançer ile saldır. '||v_marker,'party');
  v_result:=public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  IF v_result->>'receipt_id' IS NULL
     OR v_result #>> '{result,ability}'<>'dex'
     OR v_result #>> '{result,modifier}'<>'6'
     OR v_result #>> '{result,damage_dice_formula}'<>'1d6'
     OR v_result #>> '{result,damage_flat_bonus}'<>'3'
     OR v_result #>> '{result,martial_arts_applied}'<>'true'
     OR v_result #>> '{result,damage_magical}'<>'false' THEN
    RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_MONK_WEAPON_RECEIPT_INVALID: %',v_result;
  END IF;
  v_apply:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_user_two,v_pc_two,
    'ea310000-0000-4000-8000-000000000001',
    'ea410000-0000-4000-8000-000000000001',
    'ea210000-0000-4000-8000-000000000001',
    'monk-ma-attack-action-weapon-001',
    'sha256:'||repeat('a',64),(v_result->>'receipt_id')::uuid
  );
  IF v_apply->>'status'<>'committed' THEN
    RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_WEAPON_OWNER_APPLY_FAILED: %',v_apply;
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  IF NOT v_turn.action_used OR v_turn.attack_action_attacks_remaining<>1
     OR NOT ('weapon-dagger-monk-ma-001'=ANY(v_turn.attack_action_weapon_instance_ids)) THEN
    RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_FIRST_ATTACK_ACTION_NOT_CONSUMED';
  END IF;

  -- A free-hand strike inside Extra Attack is still part of the Attack action,
  -- not the bonus-action Martial Arts strike.
  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(scene_json,'{entities,2,x}','3'::jsonb,true),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room;
  v_marker:=format('[[SALDIRI_ISTEGI:%s:%s:%s:normal]]',
    v_pc_two::text,v_goblin,'unarmed_strike');
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_turn-1,NULL,'gm','Silahsız saldırı yap. '||v_marker,'party');
  v_caught:=false;
  BEGIN
    PERFORM public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_ATTACK_UNARMED_TARGET_OUTSIDE_REACH';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught
     OR (SELECT attack_action_attacks_remaining FROM gm_combat.turn_economy
          WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id)<>1 THEN
    RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_UNARMED_RANGE_GUARD_INVALID';
  END IF;

  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(scene_json,'{entities,2,x}','1'::jsonb,true),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room;
  v_marker:=format('[[SALDIRI_ISTEGI:%s:%s:%s:normal]]',
    v_pc_two::text,v_goblin,'unarmed_strike');
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_turn-1,NULL,'gm','Ekstra Saldırı içinde silahsız vuruş. '||v_marker,'party');
  v_result:=public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  IF v_result->>'receipt_id' IS NULL
     OR v_result #>> '{result,ability}'<>'dex'
     OR v_result #>> '{result,modifier}'<>'6'
     OR v_result #>> '{result,damage_dice_formula}'<>'1d6'
     OR v_result #>> '{result,damage_flat_bonus}'<>'3'
     OR v_result #>> '{result,martial_arts_applied}'<>'true'
     OR v_result #>> '{result,unarmed_strike}'<>'true'
     OR v_result #>> '{result,bonus_action_attack}'<>'false'
     OR v_result #>> '{result,damage_magical}'<>'true' THEN
    RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_UNARMED_ATTACK_ACTION_RECEIPT_INVALID: %',v_result;
  END IF;
  v_apply:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_user_two,v_pc_two,
    'ea310000-0000-4000-8000-000000000002',
    'ea410000-0000-4000-8000-000000000002',
    'ea210000-0000-4000-8000-000000000002',
    'monk-ma-attack-action-unarmed-002',
    'sha256:'||repeat('b',64),(v_result->>'receipt_id')::uuid
  );
  IF v_apply->>'status'<>'committed' THEN
    RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_UNARMED_OWNER_APPLY_FAILED: %',v_apply;
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  IF NOT v_turn.action_used OR v_turn.attack_action_attacks_remaining<>0
     OR NOT ('unarmed_strike'=ANY(v_turn.attack_action_weapon_instance_ids)) THEN
    RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_EXTRA_ATTACK_NOT_COMPLETED';
  END IF;

  -- After all Attack-action attacks, one additional unarmed strike costs the
  -- bonus action but no Ki. It competes with Flurry for that same bonus action.
  v_marker:=format('[[SALDIRI_ISTEGI:%s:%s:%s:normal]]',
    v_pc_two::text,v_goblin,'unarmed_strike');
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_turn-1,NULL,'gm','Dövüş Sanatları bonus silahsız saldırısı. '||v_marker,'party');
  v_result:=public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  IF v_result->>'receipt_id' IS NULL
     OR v_result #>> '{result,ability}'<>'dex'
     OR v_result #>> '{result,damage_dice_formula}'<>'1d6'
     OR v_result #>> '{result,martial_arts_applied}'<>'true'
     OR v_result #>> '{result,bonus_action_attack}'<>'true'
     OR v_result #>> '{result,monk_bonus_unarmed_attack}'<>'true'
     OR v_result #>> '{result,action_cost}'<>'bonus_action'
     OR v_result #>> '{result,damage_magical}'<>'true' THEN
    RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_BONUS_UNARMED_RECEIPT_INVALID: %',v_result;
  END IF;
  v_apply:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_user_two,v_pc_two,
    'ea310000-0000-4000-8000-000000000003',
    'ea410000-0000-4000-8000-000000000003',
    'ea210000-0000-4000-8000-000000000003',
    'monk-ma-free-bonus-unarmed-003',
    'sha256:'||repeat('c',64),(v_result->>'receipt_id')::uuid
  );
  IF v_apply->>'status'<>'committed' THEN
    RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_BONUS_UNARMED_OWNER_APPLY_FAILED: %',v_apply;
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  IF NOT v_turn.bonus_action_used OR v_turn.attack_action_attacks_remaining<>0
     OR (SELECT (approved_sheet #>> '{classResources,monk.ki,current}')::integer
           FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc_two)<>6
     OR (SELECT resource_snapshot #>> '{monk_ki,current}'
           FROM gm_combat.combatant_states WHERE room_id=v_room
             AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text)<>'6' THEN
    RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_BONUS_ACTION_OR_KI_SYNC_INVALID';
  END IF;

  v_marker:=format('[[SALDIRI_ISTEGI:%s:%s:%s:normal]]',
    v_pc_two::text,v_goblin,'unarmed_strike');
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_turn-1,NULL,'gm','İkinci bonus silahsız saldırı denemesi. '||v_marker,'party');
  v_caught:=false;
  BEGIN
    PERFORM public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_ATTACK_BONUS_ACTION_ALREADY_USED';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_BONUS_ACTION_SPENT_TWICE'; END IF;

  -- Armor disables Martial Arts, but an unarmed strike remains legal: 1 + STR.
  UPDATE public.dnd_players
     SET character=jsonb_set(character,'{inventoryState,items}',jsonb_build_array(v_armor),true)
   WHERE id=v_pc_two AND room_id=v_room AND role='player'
   RETURNING character INTO v_character;
  IF v_character IS NULL THEN RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_ARMOR_CHARACTER_MISSING'; END IF;
  UPDATE gm_s02.bindings
     SET revision=revision+1,approved_revision=revision+1,approved_sheet=v_character
   WHERE room_id=v_room AND member_id=v_pc_two AND user_id=v_user_two
   RETURNING revision INTO v_sheet_revision;
  IF v_sheet_revision IS NULL THEN RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_ARMOR_BINDING_MISSING'; END IF;
  UPDATE gm_combat.combatant_states
     SET source_revision=v_sheet_revision,sheet_snapshot=v_character,
         ability_scores=v_character->'abilityScores',
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  UPDATE gm_combat.encounters
     SET revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_encounter;
  UPDATE gm_combat.turn_economy
     SET turn_id=gen_random_uuid(),action_used=false,bonus_action_used=false,
         attack_action_attacks_total=2,attack_action_attacks_remaining=2,
         attack_action_weapon_instance_ids=ARRAY[]::text[],
         attack_action_loading_weapon_ids=ARRAY[]::text[],
         attack_action_weapon_instance_id=NULL,
         two_weapon_attack_eligible=false,sneak_attack_used=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_turn;
  v_marker:=format('[[SALDIRI_ISTEGI:%s:%s:%s:normal]]',
    v_pc_two::text,v_goblin,'unarmed_strike');
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_turn-1,NULL,'gm','Zırhlıyken silahsız saldırı. '||v_marker,'party');
  v_result:=public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  IF v_result #>> '{result,ability}'<>'str'
     OR v_result #>> '{result,damage_dice_formula}'<>'1+STR'
     OR v_result #>> '{result,damage_flat_bonus}'<>'1'
     OR v_result #>> '{result,martial_arts_applied}'<>'false'
     OR v_result #>> '{result,damage_magical}'<>'true'
     OR jsonb_array_length(v_result #> '{result,damage_dice}')<>0 THEN
    RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_ARMOR_FALLBACK_INVALID: %',v_result;
  END IF;
  -- Consume this test receipt through Combat Owner so the next test attack
  -- cannot trip the production pending-receipt guard.
  v_apply:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_user_two,v_pc_two,
    'ea310000-0000-4000-8000-000000000005',
    'ea410000-0000-4000-8000-000000000005',
    'ea210000-0000-4000-8000-000000000005',
    'monk-ma-armor-fallback-005',
    'sha256:'||repeat('e',64),(v_result->>'receipt_id')::uuid
  );
  IF v_apply->>'status'<>'committed' THEN
    RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_ARMOR_FALLBACK_OWNER_APPLY_FAILED: %',v_apply;
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;

  -- Ki-Empowered Strikes is a Monk level-6 feature, not a generic
  -- character-level flag. A non-Monk level-6 character stays nonmagical.
  v_character:=jsonb_set(v_character,'{class}',to_jsonb('Fighter'::text),true);
  v_character:=jsonb_set(v_character,'{inventoryState,items}','[]'::jsonb,true);
  UPDATE public.dnd_players SET character=v_character
   WHERE id=v_pc_two AND room_id=v_room AND role='player';
  UPDATE gm_s02.bindings
     SET revision=revision+1,approved_revision=revision+1,approved_sheet=v_character
   WHERE room_id=v_room AND member_id=v_pc_two AND user_id=v_user_two
   RETURNING revision INTO v_sheet_revision;
  IF v_sheet_revision IS NULL THEN RAISE EXCEPTION 'S02_MONK_MARTIAL_ARTS_NONMONK_BINDING_MISSING'; END IF;
  UPDATE gm_combat.combatant_states
     SET source_revision=v_sheet_revision,sheet_snapshot=v_character,
         ability_scores=v_character->'abilityScores',
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  UPDATE gm_combat.encounters
     SET revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_encounter;
  UPDATE gm_combat.turn_economy
     SET turn_id=gen_random_uuid(),action_used=false,bonus_action_used=false,
         attack_action_attacks_total=2,attack_action_attacks_remaining=2,
         attack_action_weapon_instance_ids=ARRAY[]::text[],
         attack_action_loading_weapon_ids=ARRAY[]::text[],
         attack_action_weapon_instance_id=NULL,
         two_weapon_attack_eligible=false,sneak_attack_used=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_turn;

  v_marker:=format('[[SALDIRI_ISTEGI:%s:%s:%s:normal]]',
    v_pc_two::text,v_goblin,'unarmed_strike');
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_turn-1,NULL,'gm','Savaşçının silahsız saldırısı. '||v_marker,'party');
  v_result:=public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  IF v_result #>> '{result,ability}'<>'str'
     OR v_result #>> '{result,damage_dice_formula}'<>'1+STR'
     OR v_result #>> '{result,damage_flat_bonus}'<>'1'
     OR v_result #>> '{result,martial_arts_applied}'<>'false'
     OR v_result #>> '{result,damage_magical}'<>'false' THEN
    RAISE EXCEPTION 'S02_NONMONK_UNARMED_STRIKE_RULES_INVALID: %',v_result;
  END IF;

  RAISE NOTICE 'PASS: 2014 Monk weapons and unarmed strikes use DEX/Martial Arts die when eligible; Extra Attack remains action-costed; free bonus unarmed strike is a separate shared bonus-action spend; armor falls back to 1+STR; only level-6 Monks gain magical unarmed strikes.';
END;
$monk_martial_arts$;
ROLLBACK;
