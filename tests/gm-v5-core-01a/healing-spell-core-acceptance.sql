-- V5 2014 healing cast-owner acceptance. No GM message parsing or narration markers.
-- S-02 receipt rows are synthetic test inputs so this suite tests the server-owned
-- spell/HP transaction independently from any chat or UI adapter.
BEGIN;
DO $healing_core$
DECLARE
  v_room uuid := '16000000-0000-4000-8000-000000000001';
  v_pc uuid := '16400000-0000-4000-8000-000000000001';
  v_enc gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_state gm_combat.combatant_states%ROWTYPE;
  v_room_row public.dnd_rooms%ROWTYPE;
  v_char jsonb;
  v_skill_ranks jsonb;
  v_order_index integer;
  v_turn_id uuid;
  v_action uuid;
  v_permit uuid;
  v_receipt uuid;
  v_roll jsonb;
  v_rpc_result jsonb;
  v_result jsonb;
  v_duplicate jsonb;
  v_hp integer;
  v_slot_1 integer;
  v_slot_2 integer;
  v_caught boolean := false;
  v_death gm_death2014.states%ROWTYPE;
BEGIN
  IF to_regclass('gm_death2014.states') IS NULL
     OR to_regprocedure('public.gm_v5_cast_spell_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb,uuid)') IS NULL
     OR to_regprocedure('public.gm_v5_apply_combat_effects_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text,jsonb)') IS NULL THEN
    RAISE EXCEPTION 'V5_HEALING_CORE_REQUIRED_RPC_OR_DEATH_SAVES_MISSING';
  END IF;

  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  IF NOT FOUND THEN RAISE EXCEPTION 'V5_HEALING_CORE_ROOM_FIXTURE_MISSING'; END IF;
  SELECT * INTO v_enc FROM gm_combat.encounters WHERE room_id=v_room AND status='active' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'V5_HEALING_CORE_ENCOUNTER_MISSING'; END IF;
  SELECT * INTO v_binding FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc FOR UPDATE;
  IF NOT FOUND OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_binding.approved_sheet->>'class'<>'Wizard' THEN
    RAISE EXCEPTION 'V5_HEALING_CORE_APPROVED_WIZARD_FIXTURE_INVALID';
  END IF;
  v_skill_ranks:=coalesce(v_binding.approved_sheet->'s02SkillRanks','{}'::jsonb);

  -- Deterministic level-3 Wizard fixture: INT 16, both healing spells known,
  -- 2nd-level upcast available, and a healthy creature to receive the first cast.
  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  UPDATE public.dnd_players
     SET character=coalesce(character,'{}'::jsonb)
       || jsonb_build_object(
         'level',3,'maxHp',20,'hp',2,'class','Wizard',
         'abilityScores',coalesce(character->'abilityScores','{}'::jsonb)||jsonb_build_object('int',16),
         'conditions','[]'::jsonb,
         'spellcasting',coalesce(character->'spellcasting','{}'::jsonb)||jsonb_build_object(
           'known',jsonb_build_array('cure_wounds','healing_word'),
           'usedSlots','{}'::jsonb,'castingAbility','int'
         )
       )
   WHERE id=v_pc AND room_id=v_room AND role='player';
  PERFORM set_config('gm_combat.hp_write_authorized','off',true);
  IF NOT FOUND THEN RAISE EXCEPTION 'V5_HEALING_CORE_PLAYER_FIXTURE_MISSING'; END IF;

  SELECT character INTO v_char FROM public.dnd_players WHERE id=v_pc AND room_id=v_room;
  UPDATE gm_s02.bindings
     SET approved_sheet=v_char||jsonb_build_object('s02SkillRanks',v_skill_ranks)
   WHERE room_id=v_room AND member_id=v_pc
     AND approved_revision=revision;
  SELECT * INTO v_binding FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc;
  IF NOT FOUND THEN RAISE EXCEPTION 'V5_HEALING_CORE_BINDING_SYNC_FAILED'; END IF;

  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  UPDATE gm_combat.combatant_states
     SET hit_points=2,maximum_hit_points=20,conditions='[]'::jsonb,
         sheet_snapshot=jsonb_set(
           coalesce(v_binding.approved_sheet,'{}'::jsonb),'{statBlock}',
           coalesce(v_binding.approved_sheet->'statBlock','{}'::jsonb)
             ||jsonb_build_object('creatureType','Humanoid'),true),
         source_revision=v_binding.revision,state_revision=state_revision+1
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id AND actor_id=v_pc::text;
  PERFORM set_config('gm_combat.hp_write_authorized','off',true);
  IF NOT FOUND THEN RAISE EXCEPTION 'V5_HEALING_CORE_PC_COMBATANT_MISSING'; END IF;

  -- Seed the player as the authoritative current actor using the same turn contract
  -- as the existing spell-cast acceptance suite.
  SELECT (entry.ordinality-1)::integer INTO v_order_index
    FROM jsonb_array_elements(v_enc.initiative_state->'order')
      WITH ORDINALITY AS entry(value,ordinality)
   WHERE entry.value->>'actor_id'=v_pc::text;
  IF v_order_index IS NULL THEN RAISE EXCEPTION 'V5_HEALING_CORE_PC_NOT_IN_INITIATIVE'; END IF;
  v_turn_id:=gen_random_uuid();
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(
       jsonb_set(
         jsonb_set(initiative_state,'{current_actor_id}',to_jsonb(v_pc::text),true),
         '{turn_index}',to_jsonb(v_order_index),true
       ),
       '{turn_id}',to_jsonb(v_turn_id::text),true
     ),
     revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id
   RETURNING * INTO v_enc;
  UPDATE gm_combat.turn_economy
     SET turn_id=v_turn_id,actor_id=v_pc::text,turn_index=v_order_index,
         action_used=false,bonus_action_used=false,reaction_used=false,
         action_spell_cast=false,bonus_action_spell_cast=false,leveled_spell_cast=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id AND actor_id=v_pc::text
   RETURNING * INTO v_turn;
  IF NOT FOUND THEN RAISE EXCEPTION 'V5_HEALING_CORE_TURN_ECONOMY_MISSING'; END IF;

  -- The owner must refuse a healing cast without an authoritative S-02 receipt.
  v_result:=public.gm_v5_cast_spell_owner_v1(
    v_room,v_enc.world_id,v_enc.campaign_id,v_enc.encounter_id,
    v_enc.revision,v_binding.revision,v_turn.revision,
    v_enc.created_by,v_pc,
    '62000000-0000-4000-8000-000000000301',
    '63000000-0000-4000-8000-000000000301',
    '64000000-0000-4000-8000-000000000301',
    'spell-cast:cure-wounds:no-receipt',
    'sha256:'||repeat('a',64),
    'cure_wounds',2,true,'[]'::jsonb,'[]'::jsonb,NULL
  );
  IF v_result->>'status'<>'rejected'
     OR v_result->>'error_code'<>'S02_SPELL_HEALING_RECEIPT_REQUIRED' THEN
    RAISE EXCEPTION 'V5_HEALING_CORE_CLIENT_AMOUNT_BYPASS_NOT_REJECTED: %',v_result;
  END IF;

  -- A test-only S-02 receipt models a server-rolled 2d8 + INT Cure Wounds
  -- (2nd-level slot). The cast owner revalidates it and commits slot + HP + action.
  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id AND actor_id=v_pc::text;
  v_action:=gen_random_uuid();v_permit:=gen_random_uuid();v_receipt:=gen_random_uuid();
  v_roll:=jsonb_build_object(
    'roll_kind','spell_healing','spell_id','cure_wounds',
    'effect_id','cure_wounds_touch_healing','slot_level',2,
    'healing_dice_formula','1d8','healing_dice',jsonb_build_array(1,1),
    'healing_dice_total',2,'healing_modifier',3,'healing_total',5,'ability','int',
    'target_actor_id',v_pc::text,'target_state_revision',v_state.state_revision,
    'encounter_id',v_enc.encounter_id,'encounter_revision',v_enc.revision,
    'sheet_revision',v_binding.revision,'turn_no',v_room_row.turn_no,
    'distance_feet',0,'scene_revision',NULL,'visible',true,'visibility','gm_attested'
  );
  INSERT INTO gm_s02.permits(id,room_id,member_id,action_id,turn_no,ability,skill,mode,
    expires_at,content_hash,sheet_revision)
  VALUES(v_permit,v_room,v_pc,v_action,v_room_row.turn_no,'int',NULL,'normal',
    now()+interval '5 minutes',encode(digest(convert_to(v_receipt::text,'UTF8'),'sha256'),'hex'),v_binding.revision);
  INSERT INTO gm_s02.receipts(id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at)
  VALUES(v_receipt,v_permit,v_room,v_pc,v_action,v_room_row.turn_no,v_roll,now()+interval '1 year',now());
  v_rpc_result:=jsonb_build_object('receipt_id',v_receipt,'request_kind','spell_healing','result',v_roll);
  INSERT INTO gm_s02.roll_requests(room_id,member_id,gm_message_id,request_kind,marker_index,permit_id,rpc_result)
  VALUES(v_room,v_pc,9100000001,'spell_healing',0,v_permit,v_rpc_result);

  v_result:=public.gm_v5_cast_spell_owner_v1(
    v_room,v_enc.world_id,v_enc.campaign_id,v_enc.encounter_id,
    v_enc.revision,v_binding.revision,v_turn.revision,
    v_enc.created_by,v_pc,
    '62000000-0000-4000-8000-000000000302',
    '63000000-0000-4000-8000-000000000302',
    '64000000-0000-4000-8000-000000000302',
    'spell-cast:cure-wounds:healing-core',
    'sha256:'||repeat('b',64),
    'cure_wounds',2,true,'[]'::jsonb,'[]'::jsonb,v_receipt
  );
  IF v_result->>'status'<>'committed' OR v_result->>'roll_authority'<>'s02_server' THEN
    RAISE EXCEPTION 'V5_HEALING_CORE_CURE_WOUNDS_NOT_COMMITTED: %',v_result;
  END IF;
  SELECT (character->>'hp')::integer,
         (character->'spellcasting'->'usedSlots'->>'2')::integer
    INTO v_hp,v_slot_2 FROM public.dnd_players WHERE id=v_pc AND room_id=v_room;
  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id AND actor_id=v_pc::text;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id AND actor_id=v_pc::text;
  IF v_hp<>7 OR v_state.hit_points<>7 OR v_slot_2<>1
     OR NOT v_turn.action_used OR v_turn.bonus_action_used THEN
    RAISE EXCEPTION 'V5_HEALING_CORE_CURE_WOUNDS_ATOMIC_HP_SLOT_ACTION_FAILED: hp=%, state=%, slot2=%, turn=%',
      v_hp,row_to_json(v_state),v_slot_2,row_to_json(v_turn);
  END IF;

  -- 2014 Cure Wounds has no effect on Undead or Constructs. Check the owner rejects
  -- an Undead target before attempting to consume a spell slot or action.
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=jsonb_set(
       coalesce(sheet_snapshot,'{}'::jsonb),'{statBlock}',
       coalesce(sheet_snapshot->'statBlock','{}'::jsonb)
         ||jsonb_build_object('creatureType','Undead'),true),
       state_revision=state_revision+1
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id AND actor_id=v_pc::text
   RETURNING * INTO v_state;
  SELECT * INTO v_enc FROM gm_combat.encounters WHERE room_id=v_room AND encounter_id=v_enc.encounter_id;
  SELECT * INTO v_binding FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id AND actor_id=v_pc::text;
  v_action:=gen_random_uuid();v_permit:=gen_random_uuid();v_receipt:=gen_random_uuid();
  v_roll:=jsonb_build_object(
    'roll_kind','spell_healing','spell_id','cure_wounds',
    'effect_id','cure_wounds_touch_healing','slot_level',1,
    'healing_dice_formula','1d8','healing_dice',jsonb_build_array(4),
    'healing_dice_total',4,'healing_modifier',3,'healing_total',7,'ability','int',
    'target_actor_id',v_pc::text,'target_state_revision',v_state.state_revision,
    'encounter_id',v_enc.encounter_id,'encounter_revision',v_enc.revision,
    'sheet_revision',v_binding.revision,'turn_no',v_room_row.turn_no,
    'distance_feet',0,'scene_revision',NULL,'visible',true,'visibility','gm_attested'
  );
  INSERT INTO gm_s02.permits(id,room_id,member_id,action_id,turn_no,ability,skill,mode,
    expires_at,content_hash,sheet_revision)
  VALUES(v_permit,v_room,v_pc,v_action,v_room_row.turn_no,'int',NULL,'normal',
    now()+interval '5 minutes',encode(digest(convert_to(v_receipt::text,'UTF8'),'sha256'),'hex'),v_binding.revision);
  INSERT INTO gm_s02.receipts(id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at)
  VALUES(v_receipt,v_permit,v_room,v_pc,v_action,v_room_row.turn_no,v_roll,now()+interval '1 year',now());
  v_rpc_result:=jsonb_build_object('receipt_id',v_receipt,'request_kind','spell_healing','result',v_roll);
  INSERT INTO gm_s02.roll_requests(room_id,member_id,gm_message_id,request_kind,marker_index,permit_id,rpc_result)
  VALUES(v_room,v_pc,9100000002,'spell_healing',0,v_permit,v_rpc_result);
  v_result:=public.gm_v5_cast_spell_owner_v1(
    v_room,v_enc.world_id,v_enc.campaign_id,v_enc.encounter_id,
    v_enc.revision,v_binding.revision,v_turn.revision,
    v_enc.created_by,v_pc,
    '62000000-0000-4000-8000-000000000303',
    '63000000-0000-4000-8000-000000000303',
    '64000000-0000-4000-8000-000000000303',
    'spell-cast:cure-wounds:undead-target',
    'sha256:'||repeat('c',64),
    'cure_wounds',1,true,'[]'::jsonb,'[]'::jsonb,v_receipt
  );
  IF v_result->>'status'<>'rejected'
     OR v_result->>'error_code'<>'S02_SPELL_HEALING_TARGET_IMMUNE_TYPE' THEN
    RAISE EXCEPTION 'V5_HEALING_CORE_UNDEAD_EXCEPTION_NOT_ENFORCED: %',v_result;
  END IF;

  -- Healing Word is a bonus-action spell and also obeys the 2014 bonus-action
  -- spell restriction. Begin a fresh turn and restore the fixture target to Humanoid.
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=jsonb_set(
       coalesce(sheet_snapshot,'{}'::jsonb),'{statBlock}',
       coalesce(sheet_snapshot->'statBlock','{}'::jsonb)
         ||jsonb_build_object('creatureType','Humanoid'),true),
       state_revision=state_revision+1
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id AND actor_id=v_pc::text
   RETURNING * INTO v_state;
  v_turn_id:=gen_random_uuid();
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(initiative_state,'{turn_id}',to_jsonb(v_turn_id::text),true),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id
   RETURNING * INTO v_enc;
  UPDATE gm_combat.turn_economy
     SET turn_id=v_turn_id,action_used=false,bonus_action_used=false,reaction_used=false,
         action_spell_cast=false,bonus_action_spell_cast=false,leveled_spell_cast=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id AND actor_id=v_pc::text
   RETURNING * INTO v_turn;

  SELECT * INTO v_binding FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc;
  v_action:=gen_random_uuid();v_permit:=gen_random_uuid();v_receipt:=gen_random_uuid();
  v_roll:=jsonb_build_object(
    'roll_kind','spell_healing','spell_id','healing_word',
    'effect_id','healing_word_heal','slot_level',1,
    'healing_dice_formula','1d4','healing_dice',jsonb_build_array(2),
    'healing_dice_total',2,'healing_modifier',3,'healing_total',5,'ability','int',
    'target_actor_id',v_pc::text,'target_state_revision',v_state.state_revision,
    'encounter_id',v_enc.encounter_id,'encounter_revision',v_enc.revision,
    'sheet_revision',v_binding.revision,'turn_no',v_room_row.turn_no,
    'distance_feet',0,'scene_revision',NULL,'visible',true,'visibility','gm_attested'
  );
  INSERT INTO gm_s02.permits(id,room_id,member_id,action_id,turn_no,ability,skill,mode,
    expires_at,content_hash,sheet_revision)
  VALUES(v_permit,v_room,v_pc,v_action,v_room_row.turn_no,'int',NULL,'normal',
    now()+interval '5 minutes',encode(digest(convert_to(v_receipt::text,'UTF8'),'sha256'),'hex'),v_binding.revision);
  INSERT INTO gm_s02.receipts(id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at)
  VALUES(v_receipt,v_permit,v_room,v_pc,v_action,v_room_row.turn_no,v_roll,now()+interval '1 year',now());
  v_rpc_result:=jsonb_build_object('receipt_id',v_receipt,'request_kind','spell_healing','result',v_roll);
  INSERT INTO gm_s02.roll_requests(room_id,member_id,gm_message_id,request_kind,marker_index,permit_id,rpc_result)
  VALUES(v_room,v_pc,9100000003,'spell_healing',0,v_permit,v_rpc_result);
  v_result:=public.gm_v5_cast_spell_owner_v1(
    v_room,v_enc.world_id,v_enc.campaign_id,v_enc.encounter_id,
    v_enc.revision,v_binding.revision,v_turn.revision,
    v_enc.created_by,v_pc,
    '62000000-0000-4000-8000-000000000304',
    '63000000-0000-4000-8000-000000000304',
    '64000000-0000-4000-8000-000000000304',
    'spell-cast:healing-word:healing-core',
    'sha256:'||repeat('d',64),
    'healing_word',1,true,'[]'::jsonb,'[]'::jsonb,v_receipt
  );
  IF v_result->>'status'<>'committed' THEN
    RAISE EXCEPTION 'V5_HEALING_CORE_HEALING_WORD_NOT_COMMITTED: %',v_result;
  END IF;
  SELECT (character->>'hp')::integer,
         (character->'spellcasting'->'usedSlots'->>'1')::integer
    INTO v_hp,v_slot_1 FROM public.dnd_players WHERE id=v_pc AND room_id=v_room;
  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id AND actor_id=v_pc::text;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id AND actor_id=v_pc::text;
  IF v_hp<>12 OR v_state.hit_points<>12 OR v_slot_1<>1
     OR v_turn.action_used OR NOT v_turn.bonus_action_used OR NOT v_turn.bonus_action_spell_cast THEN
    RAISE EXCEPTION 'V5_HEALING_CORE_HEALING_WORD_BONUS_ACTION_OR_HP_FAILED: hp=%, state=%, slot1=%, turn=%',
      v_hp,row_to_json(v_state),v_slot_1,row_to_json(v_turn);
  END IF;

  -- Positive healing restores a Death Saves-enrolled PC: failures reset,
  -- state becomes active, and unconsciousness is removed only when the
  -- Death Saves engine added that condition.
  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  UPDATE public.dnd_players
     SET character=jsonb_set(
       jsonb_set(coalesce(character,'{}'::jsonb),'{hp}','0'::jsonb,true),
       '{conditions}',jsonb_build_array('Bilinçsiz'),true)
   WHERE id=v_pc AND room_id=v_room;
  PERFORM set_config('gm_combat.hp_write_authorized','off',true);
  SELECT character INTO v_char FROM public.dnd_players WHERE id=v_pc AND room_id=v_room;
  UPDATE gm_s02.bindings
     SET approved_sheet=v_char||jsonb_build_object('s02SkillRanks',v_skill_ranks)
   WHERE room_id=v_room AND member_id=v_pc AND approved_revision=revision;
  SELECT * INTO v_binding FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc;
  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  UPDATE gm_combat.combatant_states
     SET hit_points=0,conditions=jsonb_build_array('Bilinçsiz'),
         sheet_snapshot=v_binding.approved_sheet,source_revision=v_binding.revision,
         state_revision=state_revision+1
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id AND actor_id=v_pc::text;
  PERFORM set_config('gm_combat.hp_write_authorized','off',true);
  INSERT INTO gm_death2014.states(room_id,member_id,status,successes,failures,revive_at,added_unconscious,revision)
  VALUES(v_room,v_pc,'dying',0,2,NULL,true,1)
  ON CONFLICT(member_id) DO UPDATE SET
    room_id=EXCLUDED.room_id,status='dying',successes=0,failures=2,
    revive_at=NULL,added_unconscious=true,revision=gm_death2014.states.revision+1;

  SELECT * INTO v_enc FROM gm_combat.encounters WHERE room_id=v_room AND encounter_id=v_enc.encounter_id;
  v_result:=public.gm_v5_apply_combat_effects_v1(
    v_room,v_enc.world_id,v_enc.campaign_id,v_enc.encounter_id,v_enc.revision,v_enc.created_by,
    '62000000-0000-4000-8000-000000000305',
    '63000000-0000-4000-8000-000000000305',
    '64000000-0000-4000-8000-000000000305',
    'combat-heal:death-save-recovery',
    'sha256:'||repeat('e',64),
    jsonb_build_array(jsonb_build_object(
      'type','healing','target_actor_id',v_pc::text,'source_actor_id',v_pc::text,'amount',7
    ))
  );
  IF v_result->>'status'<>'committed' THEN
    RAISE EXCEPTION 'V5_HEALING_CORE_DEATH_SAVE_HEALING_NOT_COMMITTED: %',v_result;
  END IF;
  SELECT * INTO v_death FROM gm_death2014.states WHERE room_id=v_room AND member_id=v_pc;
  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id AND actor_id=v_pc::text;
  SELECT (character->>'hp')::integer INTO v_hp FROM public.dnd_players WHERE id=v_pc AND room_id=v_room;
  IF v_death.status<>'active' OR v_death.successes<>0 OR v_death.failures<>0
     OR v_death.revive_at IS NOT NULL OR v_death.added_unconscious
     OR v_hp<>7 OR v_state.hit_points<>7
     OR v_state.conditions ? 'Bilinçsiz' THEN
    RAISE EXCEPTION 'V5_HEALING_CORE_DEATH_SAVE_RECOVERY_FAILED: death=%, hp=%, state=%',
      row_to_json(v_death),v_hp,row_to_json(v_state);
  END IF;
END;
$healing_core$;
ROLLBACK;
