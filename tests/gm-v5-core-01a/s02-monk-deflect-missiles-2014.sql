-- D&D 5e 2014 Monk Deflect Missiles acceptance:
-- hold ranged hit before HP, defender-only reaction, reduction, catch, 20/60-ft return throw,
-- Ki/reaction synchronization, pass path, and idempotent replay.
BEGIN;
DO $deflect_missiles$
DECLARE
  v_room uuid:='16000000-0000-4000-8000-000000000001';
  v_pc_one uuid:='16400000-0000-4000-8000-000000000001';
  v_pc_two uuid:='16400000-0000-4000-8000-000000000002';
  v_user_one uuid:='71000000-0000-4000-8000-000000000001';
  v_user_two uuid:='71000000-0000-4000-8000-000000000002';
  v_goblin text:='npc:goblin-scout';
  v_encounter gm_combat.encounters%ROWTYPE;
  v_room_row public.dnd_rooms%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_character jsonb;
  v_attacker_sheet jsonb;
  v_attacker_weapon jsonb;
  v_attacker_inventory jsonb;
  v_sheet_revision bigint;
  v_order_index integer;
  v_attack jsonb;
  v_roll_request jsonb;
  v_result jsonb;
  v_duplicate jsonb;
  v_pending jsonb;
  v_apply jsonb;
  v_scene jsonb;
  v_window_id uuid:='e5100000-0000-4000-8000-000000000001';
  v_receipt_id uuid:='e5200000-0000-4000-8000-000000000001';
  v_permit_id uuid:='e5300000-0000-4000-8000-000000000001';
  v_action_id uuid:='e5400000-0000-4000-8000-000000000001';
  v_message_id bigint;
  v_target_hp integer;
  v_hp_after integer;
  v_ki_after integer;
  v_window_count integer;
  v_pass_window uuid:='e5100000-0000-4000-8000-000000000002';
  v_pass_receipt uuid:='e5200000-0000-4000-8000-000000000002';
  v_pass_permit uuid:='e5300000-0000-4000-8000-000000000002';
  v_pass_action uuid:='e5400000-0000-4000-8000-000000000002';
  v_pass_message bigint;
  v_old_role text;
BEGIN
  IF to_regclass('gm_combat.deflect_missile_windows_2014') IS NULL
     OR to_regprocedure('public.s02_get_pending_deflect_missiles_2014(text,text)') IS NULL
     OR to_regprocedure('public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text)') IS NULL THEN
    RAISE EXCEPTION 'S02_MONK_DEFLECT_MISSILES_SCHEMA_MISSING';
  END IF;
  IF has_function_privilege('anon',
       'public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text)','EXECUTE')
     OR has_function_privilege('service_role',
       'public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text)','EXECUTE')
     OR NOT has_function_privilege('authenticated',
       'public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text)','EXECUTE') THEN
    RAISE EXCEPTION 'S02_MONK_DEFLECT_MISSILES_RESOLVER_ACL_INVALID';
  END IF;

  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND status='active'
   ORDER BY updated_at DESC,created_at DESC,encounter_id LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MONK_DEFLECT_MISSILES_ENCOUNTER_FIXTURE_MISSING'; END IF;
  INSERT INTO auth.users(id) VALUES(v_user_one),(v_user_two) ON CONFLICT(id) DO NOTHING;

  -- The defender is a level-3 Monk with an empty hand and a fresh reaction.
  SELECT character INTO v_character FROM public.dnd_players
   WHERE id=v_pc_two AND room_id=v_room AND role='player' FOR UPDATE;
  IF v_character IS NULL THEN RAISE EXCEPTION 'S02_MONK_DEFLECT_MISSILES_PLAYER_MISSING'; END IF;
  v_character:=v_character||jsonb_build_object(
    'class','Monk','level',3,'race','Halfling','size','Small',
    'hp',20,'maxHp',20,'tempHp',0,
    'abilityScores',jsonb_build_object('str',10,'dex',16,'con',14,'int',10,'wis',16,'cha',10),
    'inventoryState',jsonb_build_object('items','[]'::jsonb),
    'classResources',coalesce(v_character->'classResources','{}'::jsonb)
      ||jsonb_build_object('monk.ki',jsonb_build_object('max',3,'current',3,'recharge','short_or_long_rest')),
    'conditions','[]'::jsonb
  );
  -- Test fixture only: privileged PostgreSQL setup may seed HP before the combat owner is exercised.
  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  UPDATE public.dnd_players SET character=v_character
   WHERE id=v_pc_two AND room_id=v_room AND role='player';
  PERFORM set_config('gm_combat.hp_write_authorized','off',true);

  UPDATE gm_s02.bindings
     SET revision=revision+1,approved_revision=revision+1,approved_sheet=v_character
   WHERE room_id=v_room AND member_id=v_pc_two AND user_id=v_user_two
   RETURNING revision INTO v_sheet_revision;
  IF v_sheet_revision IS NULL THEN RAISE EXCEPTION 'S02_MONK_DEFLECT_MISSILES_BINDING_MISSING'; END IF;

  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room AND member_id=v_pc_one AND approved_sheet IS NOT NULL
     AND approved_revision=revision FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MONK_DEFLECT_MISSILES_ATTACKER_BINDING_MISSING'; END IF;

  -- Give the attacking PC1 a real approved, equipped ranged/thrown weapon instance.
  v_attacker_weapon:=jsonb_build_object(
    'instanceId','weapon-deflect-handaxe-pc1',
    'catalogId','phb:handaxe',
    'name','El Baltası',
    'quantity',1,
    'equippedSlot','mainHand',
    'twoHanded',false,
    'attuned',false,
    'snapshot',jsonb_build_object(
      'id','phb:handaxe','name','El Baltası','category','weapon',
      'weaponCategory','Simple','weaponKindCode','M',
      'damage','1d6','damageType','slashing',
      'properties',jsonb_build_array('F','L','T'),
      'range','20/60','effects',jsonb_build_object()
    )
  );
  v_attacker_inventory:=jsonb_build_object(
    'version',1,'weaponMode','ranged',
    'currency',jsonb_build_object('cp',0,'sp',0,'ep',0,'gp',0,'pp',0),
    'items',jsonb_build_array(v_attacker_weapon)
  );
  v_attacker_sheet:=v_binding.approved_sheet||jsonb_build_object('inventoryState',v_attacker_inventory);
  -- The approved S-02 sheet is the combat authority for this disposable fixture.
  UPDATE gm_s02.bindings SET approved_sheet=v_attacker_sheet
   WHERE room_id=v_room AND member_id=v_pc_one
   RETURNING * INTO v_binding;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MONK_DEFLECT_MISSILES_ATTACKER_SHEET_SYNC_FAILED'; END IF;
  v_attacker_sheet:=v_binding.approved_sheet;

  UPDATE gm_combat.combatant_states
     SET hit_points=20,maximum_hit_points=20,temporary_hit_points=0,armor_class=14,
         ability_scores=v_character->'abilityScores',conditions='[]'::jsonb,dodge_active=false,
         source_revision=v_sheet_revision,sheet_snapshot=v_character,
         resource_snapshot=coalesce(resource_snapshot,'{}'::jsonb)
           ||jsonb_build_object('monk_ki',jsonb_build_object('current',3,'maximum',3,'recharge','short_or_long_rest')),
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MONK_DEFLECT_MISSILES_COMBATANT_MISSING'; END IF;
  UPDATE gm_combat.combatant_states
     SET source_revision=v_binding.revision,sheet_snapshot=v_binding.approved_sheet,
         resource_snapshot=coalesce(resource_snapshot,'{}'::jsonb)
           ||jsonb_build_object('inventoryState',v_attacker_inventory),
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_one::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MONK_DEFLECT_MISSILES_ATTACKER_COMBATANT_MISSING'; END IF;

  DELETE FROM gm_s02.class_feature_resources
   WHERE room_id=v_room AND member_id=v_pc_two AND feature_key='monk_ki';
  INSERT INTO gm_s02.class_feature_resources(
    room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,source_revision
  ) VALUES(v_room,v_pc_two,'monk_ki',3,3,'short_or_long_rest',v_sheet_revision);

  SELECT (entry.ordinality-1)::integer INTO v_order_index
    FROM jsonb_array_elements(v_encounter.initiative_state->'order')
         WITH ORDINALITY entry(value,ordinality)
   WHERE entry.value->>'actor_id'=v_pc_one::text;
  IF v_order_index IS NULL THEN RAISE EXCEPTION 'S02_MONK_DEFLECT_MISSILES_ATTACKER_NOT_IN_ORDER'; END IF;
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
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_turn;
  IF v_turn.actor_id IS DISTINCT FROM v_pc_one::text THEN
    RAISE EXCEPTION 'S02_MONK_DEFLECT_MISSILES_ATTACK_TURN_FIXTURE_INVALID';
  END IF;

  INSERT INTO gm_combat.combatant_reaction_states(
    room_id,encounter_id,actor_id,actor_type,reaction_available
  ) VALUES(v_room,v_encounter.encounter_id,v_pc_two::text,'player',true)
  ON CONFLICT(encounter_id,actor_id) DO UPDATE
    SET reaction_available=true,last_spent_at=NULL,revision=gm_combat.combatant_reaction_states.revision+1,
        updated_at=clock_timestamp();

  -- A grid scene binds the Monk and return-throw target to the active encounter.
  v_scene:=jsonb_build_object(
    'schemaVersion','1','generatorVersion','1.0.0','type','zindan',
    'seed','monk-deflect-missiles-2014','width',20,'height',20,
    'settings',jsonb_build_object('grid',true),
    'meta',jsonb_build_object('combatEncounterId',v_encounter.encounter_id::text),
    'geometry',jsonb_build_object('grid',to_jsonb(array_fill(repeat('.',20),ARRAY[20]))),
    'entities',jsonb_build_array(
      jsonb_build_object('id','monk-token','kind','pc','x',0,'y',0,'actorId',v_pc_two::text),
      jsonb_build_object('id','attacker-token','kind','pc','x',10,'y',10,'actorId',v_pc_one::text),
      jsonb_build_object('id','goblin-token','kind','enemy','x',3,'y',0,'actorId',v_goblin)
    )
  );
  INSERT INTO gm_scene.room_scenes(room_id,revision,scene_json,scene_digest,updated_by)
  VALUES(v_room,1,v_scene,repeat('d',64),v_user_two)
  ON CONFLICT(room_id) DO UPDATE
    SET revision=gm_scene.room_scenes.revision+1,scene_json=EXCLUDED.scene_json,
        scene_digest=EXCLUDED.scene_digest,updated_by=EXCLUDED.updated_by,
        updated_at=clock_timestamp();

  SELECT hit_points INTO v_target_hp FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  IF v_target_hp<>20 THEN RAISE EXCEPTION 'S02_MONK_DEFLECT_MISSILES_HP_FIXTURE_INVALID'; END IF;

  -- Create a server-owned S-02 ranged weapon receipt. No client-provided damage is trusted.
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm','Test: El Baltası ile menzilli saldırı.','party')
  RETURNING id INTO v_message_id;
  v_attack:=jsonb_build_object(
    'roll_kind','weapon_attack','request_kind','attack',
    'encounter_id',v_encounter.encounter_id,'encounter_revision',v_encounter.revision,
    'sheet_revision',(SELECT revision FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc_one),
    'target_actor_id',v_pc_two::text,'hit',true,'critical',false,
    'damage_total',5,'damage_type','slashing','damage_magical',false,'damage_dice_formula','1d6',
    'weapon_instance_id','weapon-deflect-handaxe-pc1',
    'weapon_name','Handaxe','range_normal_ft',20,'range_long_ft',60,
    'range_band','normal','thrown_attack',true,'ammunition_required',false,
    'bonus_action_attack',false,'two_weapon_attack_eligible',false,
    'weapon_loading',false,'attack_action_attacks_total',1,
    'sneak_attack_applied',false
  );
  INSERT INTO gm_s02.permits(
    id,room_id,member_id,action_id,turn_no,ability,skill,mode,expires_at,content_hash,sheet_revision
  ) VALUES(v_permit_id,v_room,v_pc_one,v_action_id,v_room_row.turn_no,'dex',NULL,'normal',
    now()+interval '5 minutes',repeat('a',64),(v_attack->>'sheet_revision')::bigint);
  INSERT INTO gm_s02.receipts(
    id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at
  ) VALUES(v_receipt_id,v_permit_id,v_room,v_pc_one,v_action_id,v_room_row.turn_no,v_attack,
    now()+interval '1 year',now());
  v_roll_request:=jsonb_build_object(
    'request_kind','attack','receipt_id',v_receipt_id,'result',v_attack
  );
  INSERT INTO gm_s02.roll_requests(
    room_id,member_id,gm_message_id,request_kind,marker_index,permit_id,rpc_result
  ) VALUES(v_room,v_pc_one,v_message_id,'attack',0,v_permit_id,v_roll_request);

  PERFORM set_config('request.jwt.claim.role','service_role',true);
  PERFORM set_config('request.jwt.claim.sub',v_user_one::text,true);
  v_result:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_user_one,v_pc_one,
    'e5500000-0000-4000-8000-000000000001',
    'e5600000-0000-4000-8000-000000000001',
    'e5700000-0000-4000-8000-000000000001',
    'weapon-attack:'||v_receipt_id::text,
    'sha256:'||repeat('b',64),v_receipt_id
  );
  IF v_result->>'status'<>'pending_reaction'
     OR v_result->>'feature_key'<>'deflect_missiles'
     OR v_result->>'target_actor_id'<>v_pc_two::text
     OR (v_result->>'damage_held')::integer<>5 THEN
    RAISE EXCEPTION 'S02_MONK_DEFLECT_MISSILES_HIT_NOT_HELD: %',v_result;
  END IF;
  IF (SELECT hit_points FROM gm_combat.combatant_states
       WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text)<>v_target_hp THEN
    RAISE EXCEPTION 'S02_MONK_DEFLECT_MISSILES_DAMAGE_APPLIED_BEFORE_REACTION';
  END IF;
  SELECT count(*) INTO v_window_count FROM gm_combat.deflect_missile_windows_2014
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND status='pending'
     AND target_actor_id=v_pc_two::text AND attack_receipt_id=v_receipt_id;
  IF v_window_count<>1 THEN RAISE EXCEPTION 'S02_MONK_DEFLECT_MISSILES_WINDOW_NOT_UNIQUE'; END IF;

  -- A retry of the same attack receipt cannot open a second reaction window.
  v_duplicate:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_user_one,v_pc_one,
    'e5500000-0000-4000-8000-000000000001',
    'e5600000-0000-4000-8000-000000000001',
    'e5700000-0000-4000-8000-000000000001',
    'weapon-attack:'||v_receipt_id::text,
    'sha256:'||repeat('b',64),v_receipt_id
  );
  IF v_duplicate->>'status'<>'duplicate'
     OR (SELECT count(*) FROM gm_combat.deflect_missile_windows_2014
          WHERE attack_receipt_id=v_receipt_id)<>1 THEN
    RAISE EXCEPTION 'S02_MONK_DEFLECT_MISSILES_ATTACK_REPLAY_NOT_IDEMPOTENT: %',v_duplicate;
  END IF;

  -- Only the Monk may read and resolve this pending reaction.
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub',v_user_one::text,true);
  v_pending:=public.s02_get_pending_deflect_missiles_2014('GME2E16','fixture-invite-16');
  IF v_pending->>'status'<>'none' THEN
    RAISE EXCEPTION 'S02_MONK_DEFLECT_MISSILES_WINDOW_LEAKED_TO_ATTACKER: %',v_pending;
  END IF;
  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  v_pending:=public.s02_get_pending_deflect_missiles_2014('GME2E16','fixture-invite-16');
  IF v_pending->>'status'<>'pending'
     OR v_pending->>'window_id'<>v_result->>'window_id'
     OR v_pending->>'target_actor_id'<>v_pc_two::text THEN
    RAISE EXCEPTION 'S02_MONK_DEFLECT_MISSILES_DEFENDER_READ_INVALID: %',v_pending;
  END IF;

  v_apply:=public.s02_resolve_deflect_missiles_2014(
    'GME2E16','fixture-invite-16',(v_result->>'window_id')::uuid,'deflect',NULL
  );
  IF v_apply->>'status'<>'deflected'
     OR (v_apply->'result'->>'damage_after_reduction')::integer<>0
     OR v_apply->'result'->>'reaction_spent'<>'true' THEN
    RAISE EXCEPTION 'S02_MONK_DEFLECT_MISSILES_REDUCTION_INVALID: %',v_apply;
  END IF;
  IF (SELECT hit_points FROM gm_combat.combatant_states
       WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text)<>v_target_hp
     OR (SELECT reaction_available FROM gm_combat.combatant_reaction_states
          WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text)
     OR (SELECT v5_combat_apply_result->>'status' FROM gm_s02.receipts
          WHERE id=v_receipt_id AND room_id=v_room)<>'committed'
     OR (SELECT v5_combat_apply_result->'deflect_missiles'->>'decision' FROM gm_s02.receipts
          WHERE id=v_receipt_id AND room_id=v_room)<>'deflect' THEN
    RAISE EXCEPTION 'S02_MONK_DEFLECT_MISSILES_ZERO_DAMAGE_REACTION_OR_ATTACK_RECEIPT_FINALIZATION_INVALID';
  END IF;

  v_duplicate:=public.s02_resolve_deflect_missiles_2014(
    'GME2E16','fixture-invite-16',(v_result->>'window_id')::uuid,'deflect',NULL
  );
  IF v_duplicate->>'status'<>'duplicate' THEN
    RAISE EXCEPTION 'S02_MONK_DEFLECT_MISSILES_REDUCTION_REPLAY_INVALID: %',v_duplicate;
  END IF;

  v_result:=public.s02_resolve_deflect_missiles_2014(
    'GME2E16','fixture-invite-16',(v_result->>'window_id')::uuid,'catch',NULL
  );
  IF v_result->>'status'<>'caught'
     OR (SELECT caught FROM gm_combat.deflect_missile_windows_2014 WHERE window_id=(v_result->>'window_id')::uuid) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'S02_MONK_DEFLECT_MISSILES_CATCH_INVALID: %',v_result;
  END IF;

  v_result:=public.s02_resolve_deflect_missiles_2014(
    'GME2E16','fixture-invite-16',(v_result->>'window_id')::uuid,'throw',v_goblin
  );
  IF v_result->>'status'<>'thrown'
     OR v_result->'result'->>'normal_range_ft'<>'20'
     OR v_result->'result'->>'long_range_ft'<>'60'
     OR v_result->'result'->>'missile_damage_formula'<>'1d6'
     OR v_result->'result'->>'damage_dice_sides'<>'6'
     OR v_result->'result'->>'ki_spent'<>'1'
     OR v_result->'result'->>'ki_remaining'<>'2' THEN
    RAISE EXCEPTION 'S02_MONK_DEFLECT_MISSILES_RETURN_THROW_INVALID: %',v_result;
  END IF;
  SELECT uses_remaining INTO v_ki_after FROM gm_s02.class_feature_resources
   WHERE room_id=v_room AND member_id=v_pc_two AND feature_key='monk_ki';
  IF v_ki_after<>2
     OR (SELECT (character #>> '{classResources,monk.ki,current}')::integer
           FROM public.dnd_players WHERE id=v_pc_two AND room_id=v_room)<>2
     OR (SELECT (approved_sheet #>> '{classResources,monk.ki,current}')::integer
           FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc_two)<>2
     OR (SELECT (resource_snapshot #>> '{monk_ki,current}')::integer
           FROM gm_combat.combatant_states WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text)<>2 THEN
    RAISE EXCEPTION 'S02_MONK_DEFLECT_MISSILES_KI_SYNC_INVALID';
  END IF;
  v_duplicate:=public.s02_resolve_deflect_missiles_2014(
    'GME2E16','fixture-invite-16',(v_result->>'window_id')::uuid,'throw',v_goblin
  );
  IF v_duplicate->>'status'<>'duplicate'
     OR (SELECT uses_remaining FROM gm_s02.class_feature_resources
          WHERE room_id=v_room AND member_id=v_pc_two AND feature_key='monk_ki')<>2 THEN
    RAISE EXCEPTION 'S02_MONK_DEFLECT_MISSILES_THROW_REPLAY_SPENT_KI_TWICE: %',v_duplicate;
  END IF;

  -- A later round: the attacker receives a fresh Attack action; the Monk reaction refreshes.
  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=true,last_spent_at=NULL,revision=revision+1
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(
           jsonb_set(initiative_state,'{current_actor_id}',to_jsonb(v_pc_one::text),true),
           '{turn_index}',to_jsonb(v_order_index),true
         ),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_encounter;
  UPDATE gm_combat.turn_economy
     SET actor_id=v_pc_one::text,turn_index=v_order_index,
         turn_id=gen_random_uuid(),action_used=false,bonus_action_used=false,
         attack_action_attacks_total=1,attack_action_attacks_remaining=1,
         attack_action_weapon_instance_id=NULL,
         attack_action_weapon_instance_ids=ARRAY[]::text[],
         attack_action_loading_weapon_ids=ARRAY[]::text[],
         two_weapon_attack_eligible=false,sneak_attack_used=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MONK_DEFLECT_MISSILES_PASS_TURN_RESET_FAILED'; END IF;

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm','Test: El Baltası ile menzilli saldırı.','party')
  RETURNING id INTO v_pass_message;
  v_attack:=jsonb_build_object(
    'roll_kind','weapon_attack','request_kind','attack',
    'encounter_id',v_encounter.encounter_id,'encounter_revision',v_encounter.revision,
    'sheet_revision',(SELECT revision FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc_one),
    'target_actor_id',v_pc_two::text,'hit',true,'critical',false,
    'damage_total',2,'damage_type','slashing','damage_magical',false,'damage_dice_formula','1d6',
    'weapon_instance_id','weapon-deflect-handaxe-pc1',
    'weapon_name','Handaxe','range_normal_ft',20,'range_long_ft',60,
    'range_band','normal','thrown_attack',true,'ammunition_required',false,
    'bonus_action_attack',false,'two_weapon_attack_eligible',false,
    'weapon_loading',false,'attack_action_attacks_total',1,
    'sneak_attack_applied',false
  );
  INSERT INTO gm_s02.permits(
    id,room_id,member_id,action_id,turn_no,ability,skill,mode,expires_at,content_hash,sheet_revision
  ) VALUES(v_pass_permit,v_room,v_pc_one,v_pass_action,v_room_row.turn_no,'dex',NULL,'normal',
    now()+interval '5 minutes',repeat('c',64),(v_attack->>'sheet_revision')::bigint);
  INSERT INTO gm_s02.receipts(
    id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at
  ) VALUES(v_pass_receipt,v_pass_permit,v_room,v_pc_one,v_pass_action,v_room_row.turn_no,v_attack,
    now()+interval '1 year',now());
  INSERT INTO gm_s02.roll_requests(
    room_id,member_id,gm_message_id,request_kind,marker_index,permit_id,rpc_result
  ) VALUES(v_room,v_pc_one,v_pass_message,'attack',0,v_pass_permit,
    jsonb_build_object('request_kind','attack','receipt_id',v_pass_receipt,'result',v_attack));

  PERFORM set_config('request.jwt.claim.role','service_role',true);
  PERFORM set_config('request.jwt.claim.sub',v_user_one::text,true);
  v_result:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_user_one,v_pc_one,
    'e5500000-0000-4000-8000-000000000002',
    'e5600000-0000-4000-8000-000000000002',
    'e5700000-0000-4000-8000-000000000002',
    'weapon-attack:'||v_pass_receipt::text,
    'sha256:'||repeat('d',64),v_pass_receipt
  );
  IF v_result->>'status'<>'pending_reaction' THEN
    RAISE EXCEPTION 'S02_MONK_DEFLECT_MISSILES_PASS_WINDOW_NOT_OPENED: %',v_result;
  END IF;
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  v_target_hp:=(SELECT hit_points FROM gm_combat.combatant_states
    WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text);
  v_apply:=public.s02_resolve_deflect_missiles_2014(
    'GME2E16','fixture-invite-16',(v_result->>'window_id')::uuid,'pass',NULL
  );
  IF v_apply->>'status'<>'passed'
     OR (v_apply->'result'->>'damage_after_reduction')::integer<>2
     OR (SELECT hit_points FROM gm_combat.combatant_states
          WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text)<>v_target_hp-2
     OR NOT (SELECT reaction_available FROM gm_combat.combatant_reaction_states
          WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text) THEN
    RAISE EXCEPTION 'S02_MONK_DEFLECT_MISSILES_PASS_DID_NOT_APPLY_FULL_DAMAGE_OR_SPENT_REACTION: %',v_apply;
  END IF;

  -- GM/NPC ranged hit uses the generic Combat Owner path and has its own source-key replay guard.
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  v_target_hp:=(SELECT hit_points FROM gm_combat.combatant_states
    WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text);
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_apply:=public.gm_v5_apply_combat_effects_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_encounter.created_by,
    'e5800000-0000-4000-8000-000000000001',
    'e5800000-0000-4000-8000-000000000002',
    'e5800000-0000-4000-8000-000000000003',
    'deflect-gm-effect-unique-001','sha256:'||repeat('e',64),
    jsonb_build_array(jsonb_build_object(
      'type','damage','target_actor_id',v_pc_two::text,'source_actor_id',v_goblin,
      'amount',4,'damage_type','bludgeoning',
      'missile_context',jsonb_build_object(
        'attack_kind','ranged_weapon','missile_name','Taş',
        'missile_catchable',true,'weapon_name','Sapan','magical',false,'damage_dice_formula','1d4'
      )
    ))
  );
  IF v_apply->>'status'<>'pending_reaction'
     OR v_apply->>'feature_key'<>'deflect_missiles'
     OR v_apply->>'target_actor_id'<>v_pc_two::text
     OR (v_apply->>'damage_held')::integer<>4 THEN
    RAISE EXCEPTION 'S02_MONK_DEFLECT_MISSILES_GM_EFFECT_NOT_HELD: %',v_apply;
  END IF;
  IF (SELECT hit_points FROM gm_combat.combatant_states
       WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text)<>v_target_hp THEN
    RAISE EXCEPTION 'S02_MONK_DEFLECT_MISSILES_GM_EFFECT_DAMAGED_BEFORE_REACTION';
  END IF;
  v_duplicate:=public.gm_v5_apply_combat_effects_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_encounter.created_by,
    'e5800000-0000-4000-8000-000000000001',
    'e5800000-0000-4000-8000-000000000002',
    'e5800000-0000-4000-8000-000000000003',
    'deflect-gm-effect-unique-001','sha256:'||repeat('e',64),
    jsonb_build_array(jsonb_build_object(
      'type','damage','target_actor_id',v_pc_two::text,'source_actor_id',v_goblin,
      'amount',4,'damage_type','bludgeoning',
      'missile_context',jsonb_build_object(
        'attack_kind','ranged_weapon','missile_name','Taş',
        'missile_catchable',true,'weapon_name','Sapan','magical',false,'damage_dice_formula','1d4'
      )
    ))
  );
  IF v_duplicate->>'status'<>'pending_reaction'
     OR (SELECT count(*) FROM gm_combat.deflect_missile_windows_2014
          WHERE room_id=v_room AND source_idempotency_key='deflect-gm-effect-unique-001')<>1 THEN
    RAISE EXCEPTION 'S02_MONK_DEFLECT_MISSILES_GM_EFFECT_REPLAY_NOT_PENDING: %',v_duplicate;
  END IF;
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  v_pending:=public.s02_get_pending_deflect_missiles_2014('GME2E16','fixture-invite-16');
  v_result:=public.s02_resolve_deflect_missiles_2014(
    'GME2E16','fixture-invite-16',(v_pending->>'window_id')::uuid,'deflect',NULL
  );
  IF v_result->>'status'<>'deflected'
     OR (v_result->'result'->>'damage_after_reduction')::integer<>0 THEN
    RAISE EXCEPTION 'S02_MONK_DEFLECT_MISSILES_GM_EFFECT_DEFLECT_INVALID: %',v_result;
  END IF;
  v_result:=public.s02_resolve_deflect_missiles_2014(
    'GME2E16','fixture-invite-16',(v_pending->>'window_id')::uuid,'drop',NULL
  );
  IF v_result->>'status'<>'resolved' THEN
    RAISE EXCEPTION 'S02_MONK_DEFLECT_MISSILES_GM_EFFECT_DROP_INVALID: %',v_result;
  END IF;
  v_duplicate:=public.gm_v5_apply_combat_effects_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_encounter.created_by,
    'e5800000-0000-4000-8000-000000000001',
    'e5800000-0000-4000-8000-000000000002',
    'e5800000-0000-4000-8000-000000000003',
    'deflect-gm-effect-unique-001','sha256:'||repeat('e',64),
    jsonb_build_array(jsonb_build_object(
      'type','damage','target_actor_id',v_pc_two::text,'source_actor_id',v_goblin,
      'amount',4,'damage_type','bludgeoning',
      'missile_context',jsonb_build_object(
        'attack_kind','ranged_weapon','missile_name','Taş',
        'missile_catchable',true,'weapon_name','Sapan','magical',false,'damage_dice_formula','1d4'
      )
    ))
  );
  IF v_duplicate->>'status'<>'duplicate'
     OR (SELECT count(*) FROM gm_combat.deflect_missile_windows_2014
          WHERE room_id=v_room AND source_idempotency_key='deflect-gm-effect-unique-001')<>1
     OR (SELECT hit_points FROM gm_combat.combatant_states
          WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text)<>v_target_hp THEN
    RAISE EXCEPTION 'S02_MONK_DEFLECT_MISSILES_GM_EFFECT_FINAL_REPLAY_NOT_IDEMPOTENT: %',v_duplicate;
  END IF;

  RAISE NOTICE 'PASS: Deflect Missiles holds player and GM/NPC ranged hits, defender-only modal state, 1d10 + DEX + Monk level reduction, reaction spend, catch, 20/60-ft return throw, Ki sync, pass without reaction spend, and player/GM idempotent replay.';
END;
$deflect_missiles$;
ROLLBACK;
