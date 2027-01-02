-- D&D 5e 2014 Rogue Stroke of Luck acceptance.
-- Exercises both eligible uses, natural-1 rescue, no critical-hit upgrade,
-- idempotent receipts, saving-throw exclusion, and short/long rest wiring.
BEGIN;
DO $rogue_stroke_of_luck$
DECLARE
  v_room uuid:='16000000-0000-4000-8000-000000000001';
  v_member uuid:='16400000-0000-4000-8000-000000000002';
  v_user uuid:='71000000-0000-4000-8000-000000000002';
  v_room_row public.dnd_rooms%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_sheet jsonb;
  v_revision bigint;
  v_turn_id uuid:=gen_random_uuid();
  v_turn_no integer;
  v_gm_message_id bigint;
  v_ability_permit uuid:=gen_random_uuid();
  v_ability_receipt uuid:=gen_random_uuid();
  v_attack_permit uuid:=gen_random_uuid();
  v_attack_receipt uuid:=gen_random_uuid();
  v_save_permit uuid:=gen_random_uuid();
  v_save_receipt uuid:=gen_random_uuid();
  v_hit_permit uuid:=gen_random_uuid();
  v_hit_receipt uuid:=gen_random_uuid();
  v_request_id uuid:=gen_random_uuid();
  v_result jsonb;
  v_duplicate jsonb;
  v_attack_result jsonb;
  v_expected_damage_dice jsonb;
  v_remaining integer;
  v_resource_check text;
  v_rest_def text;
  v_constraint text;
BEGIN
  IF to_regprocedure('public.s02_rogue_stroke_of_luck_2014(text,text,uuid,uuid,text)') IS NULL
     OR to_regclass('gm_s02.rogue_stroke_of_luck_decisions_2014') IS NULL THEN
    RAISE EXCEPTION 'S02_ROGUE_STROKE_OF_LUCK_SURFACE_MISSING';
  END IF;
  IF NOT has_function_privilege('authenticated',
       'public.s02_rogue_stroke_of_luck_2014(text,text,uuid,uuid,text)','EXECUTE')
     OR has_function_privilege('anon',
       'public.s02_rogue_stroke_of_luck_2014(text,text,uuid,uuid,text)','EXECUTE')
     OR has_function_privilege('service_role',
       'public.s02_rogue_stroke_of_luck_2014(text,text,uuid,uuid,text)','EXECUTE')
     OR has_table_privilege('authenticated','gm_s02.rogue_stroke_of_luck_decisions_2014','SELECT')
     OR has_table_privilege('anon','gm_s02.rogue_stroke_of_luck_decisions_2014','SELECT') THEN
    RAISE EXCEPTION 'S02_ROGUE_STROKE_OF_LUCK_ACL_INVALID';
  END IF;
  SELECT pg_get_constraintdef(oid) INTO v_constraint
    FROM pg_constraint
   WHERE conrelid='gm_s02.class_feature_resources'::regclass
     AND conname='class_feature_resources_feature_key_check';
  IF v_constraint IS NULL OR v_constraint NOT LIKE '%rogue_stroke_of_luck%'
     OR v_constraint NOT LIKE '%fighter_action_surge%'
     OR v_constraint NOT LIKE '%bardic_inspiration%' THEN
    RAISE EXCEPTION 'S02_ROGUE_STROKE_OF_LUCK_RESOURCE_CONSTRAINT_REGRESSION: %',v_constraint;
  END IF;

  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_ROGUE_STROKE_ROOM_FIXTURE_MISSING'; END IF;
  v_turn_no:=v_room_row.turn_no;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND status='active'
   ORDER BY updated_at DESC,created_at DESC,encounter_id LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_ROGUE_STROKE_ACTIVE_ENCOUNTER_FIXTURE_MISSING'; END IF;

  SELECT b.approved_sheet,b.revision INTO v_sheet,v_revision
    FROM gm_s02.bindings b
   WHERE b.room_id=v_room AND b.member_id=v_member AND b.user_id=v_user
   FOR UPDATE;
  IF v_sheet IS NULL THEN RAISE EXCEPTION 'S02_ROGUE_STROKE_BINDING_FIXTURE_MISSING'; END IF;
  v_sheet:=v_sheet||jsonb_build_object(
    'class','Rogue','level',20,
    'abilityScores',coalesce(v_sheet->'abilityScores','{}'::jsonb)
      ||jsonb_build_object('dex',16,'wis',12,'str',10,'con',14,'int',12,'cha',10),
    'inventoryState',jsonb_build_object('items','[]'::jsonb),
    'classResources',coalesce(v_sheet->'classResources','{}'::jsonb)
      ||jsonb_build_object('rogue.stroke_of_luck',
        jsonb_build_object('max',1,'current',1,'recharge','short_or_long_rest'))
  );
  UPDATE gm_s02.bindings
     SET approved_sheet=v_sheet,revision=revision+1,approved_revision=revision+1
   WHERE room_id=v_room AND member_id=v_member AND user_id=v_user
   RETURNING revision INTO v_revision;
  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  UPDATE public.dnd_players
     SET character=v_sheet
   WHERE id=v_member AND room_id=v_room AND role='player';
  PERFORM set_config('gm_combat.hp_write_authorized','off',true);
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=v_sheet,source_revision=v_revision,
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  SELECT id INTO v_gm_message_id FROM public.dnd_messages
   WHERE room_id=v_room ORDER BY id DESC LIMIT 1;
  IF v_gm_message_id IS NULL THEN
    INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
    VALUES(v_room,v_turn_no,v_member,'gm','Stroke of Luck acceptance fixture','party')
    RETURNING id INTO v_gm_message_id;
  END IF;

  INSERT INTO gm_s02.class_feature_resources(
    room_id,member_id,feature_key,maximum_uses,uses_remaining,
    reset_kind,source_revision
  ) VALUES(v_room,v_member,'rogue_stroke_of_luck',1,1,'short_or_long_rest',v_revision)
  ON CONFLICT(room_id,member_id,feature_key) DO UPDATE
    SET maximum_uses=1,uses_remaining=1,reset_kind='short_or_long_rest',
        source_revision=EXCLUDED.source_revision,updated_at=clock_timestamp();

  -- Failed skill check: the d20 becomes 20, total is recalculated, and the
  -- persisted S-02 receipt and its request projection are both updated.
  INSERT INTO gm_s02.permits(
    id,room_id,member_id,action_id,turn_no,ability,skill,mode,
    expires_at,content_hash,sheet_revision,is_saving_throw
  ) VALUES(
    v_ability_permit,v_room,v_member,gen_random_uuid(),v_turn_no,'dex','stealth','normal',
    now()+interval '5 minutes',repeat('a',64),v_revision,false
  );
  INSERT INTO gm_s02.receipts(
    id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at
  ) VALUES(
    v_ability_receipt,v_ability_permit,v_room,v_member,
    (SELECT action_id FROM gm_s02.permits WHERE id=v_ability_permit),
    v_turn_no,
    jsonb_build_object('natural',4,'dice','[4]'::jsonb,'ability','dex','skill','stealth',
      'modifier',5,'total',9,'saving_throw',false,'rank',2),
    now()+interval '1 year',now()
  );
  INSERT INTO gm_s02.roll_requests(
    room_id,member_id,gm_message_id,request_kind,marker_index,permit_id,rpc_result
  ) VALUES(
    v_room,v_member,v_gm_message_id,'check',991,v_ability_permit,
    jsonb_build_object('receipt_id',v_ability_receipt,'request_kind','check',
      'result',jsonb_build_object('natural',4,'dice','[4]'::jsonb,'ability','dex',
        'skill','stealth','modifier',5,'total',9,'dc',20,'save_kind','kontrol',
        'success',null,'saving_throw',false))
  );

  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub',v_user::text,true);
  v_result:=public.s02_rogue_stroke_of_luck_2014(
    'GME2E16','fixture-invite-16',v_request_id,v_ability_receipt,'ability_success'
  );
  IF v_result->>'status'<>'used'
     OR v_result #>> '{roll_result,natural}'<>'20'
     OR v_result #>> '{roll_result,total}'<>'25'
     OR v_result #>> '{roll_result,success}'<>'true'
     OR v_result #>> '{roll_result,stroke_of_luck_applied}'<>'true'
     OR (v_result->>'uses_remaining')::integer<>0 THEN
    RAISE EXCEPTION 'S02_ROGUE_STROKE_FAILED_ABILITY_CHECK_NOT_TURNED_TO_20: %',v_result;
  END IF;
  IF (SELECT result->>'natural' FROM gm_s02.receipts WHERE id=v_ability_receipt)<>'20'
     OR (SELECT rpc_result #>> '{result,total}' FROM gm_s02.roll_requests
          WHERE room_id=v_room AND member_id=v_member AND permit_id=v_ability_permit)<>'25' THEN
    RAISE EXCEPTION 'S02_ROGUE_STROKE_ABILITY_RECEIPT_AND_REQUEST_NOT_SYNCED';
  END IF;
  v_duplicate:=public.s02_rogue_stroke_of_luck_2014(
    'GME2E16','fixture-invite-16',v_request_id,v_ability_receipt,'ability_success'
  );
  IF v_duplicate->>'status'<>'duplicate'
     OR v_duplicate #>> '{roll_result,natural}'<>'20' THEN
    RAISE EXCEPTION 'S02_ROGUE_STROKE_ABILITY_REPLAY_NOT_IDEMPOTENT: %',v_duplicate;
  END IF;

  -- A saving throw can never be upgraded by Stroke of Luck.
  UPDATE gm_s02.class_feature_resources SET uses_remaining=1
   WHERE room_id=v_room AND member_id=v_member AND feature_key='rogue_stroke_of_luck';
  INSERT INTO gm_s02.permits(
    id,room_id,member_id,action_id,turn_no,ability,skill,mode,
    expires_at,content_hash,sheet_revision,is_saving_throw
  ) VALUES(
    v_save_permit,v_room,v_member,gen_random_uuid(),v_turn_no,'wis',NULL,'normal',
    now()+interval '5 minutes',repeat('b',64),v_revision,true
  );
  INSERT INTO gm_s02.receipts(
    id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at
  ) VALUES(
    v_save_receipt,v_save_permit,v_room,v_member,
    (SELECT action_id FROM gm_s02.permits WHERE id=v_save_permit),
    v_turn_no,jsonb_build_object('natural',3,'dice','[3]'::jsonb,
      'ability','wis','modifier',1,'total',4,'saving_throw',true),
    now()+interval '1 year',now()
  );
  INSERT INTO gm_s02.roll_requests(
    room_id,member_id,gm_message_id,request_kind,marker_index,permit_id,rpc_result
  ) VALUES(
    v_room,v_member,v_gm_message_id,'check',992,v_save_permit,
    jsonb_build_object('receipt_id',v_save_receipt,'request_kind','check',
      'result',jsonb_build_object('natural',3,'ability','wis','modifier',1,
        'total',4,'dc',15,'save_kind','kurtarma','success',false))
  );
  v_result:=public.s02_rogue_stroke_of_luck_2014(
    'GME2E16','fixture-invite-16',gen_random_uuid(),v_save_receipt,'ability_success'
  );
  IF v_result->>'status'<>'rejected'
     OR v_result->>'error_code'<>'S02_ROGUE_STROKE_FAILED_ABILITY_CHECK_REQUIRED' THEN
    RAISE EXCEPTION 'S02_ROGUE_STROKE_ALLOWED_SAVING_THROW: %',v_result;
  END IF;
  SELECT uses_remaining INTO v_remaining FROM gm_s02.class_feature_resources
   WHERE room_id=v_room AND member_id=v_member AND feature_key='rogue_stroke_of_luck';
  IF v_remaining<>1 THEN RAISE EXCEPTION 'S02_ROGUE_STROKE_INVALID_SAVE_SPENT_RESOURCE'; END IF;

  -- A missed weapon attack can be rescued, including a natural 1. It remains a
  -- normal hit (not a critical hit), and the service V5 owner receives real damage dice.
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(coalesce(initiative_state,'{}'::jsonb),
       '{current_actor_id}',to_jsonb(v_member::text),true),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_encounter;
  UPDATE gm_combat.turn_economy
     SET actor_id=v_member::text,turn_id=v_turn_id,sneak_attack_used=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING turn_id INTO v_turn_id;
  IF v_turn_id IS NULL THEN RAISE EXCEPTION 'S02_ROGUE_STROKE_TURN_FIXTURE_MISSING'; END IF;

  UPDATE gm_s02.class_feature_resources SET uses_remaining=1
   WHERE room_id=v_room AND member_id=v_member AND feature_key='rogue_stroke_of_luck';
  INSERT INTO gm_s02.permits(
    id,room_id,member_id,action_id,turn_no,ability,skill,mode,
    expires_at,content_hash,sheet_revision,is_saving_throw
  ) VALUES(
    v_attack_permit,v_room,v_member,gen_random_uuid(),v_turn_no,'dex',NULL,'normal',
    now()+interval '5 minutes',repeat('c',64),v_revision,false
  );
  v_attack_result:=jsonb_build_object(
    'roll_kind','weapon_attack','request_kind','attack',
    'dice','[1]'::jsonb,'natural',1,'natural_1',true,'natural_20',false,
    'modifier',4,'total',5,'target_actor_id','npc:stroke-target','target_ac',17,
    'hit',false,'critical',false,'weapon_instance_id','stroke-dagger-fixture',
    'weapon_name','Hançer','damage_dice_formula','1d4','damage_dice','[]'::jsonb,
    'damage_dice_total',0,'damage_flat_bonus',2,'damage_total',0,
    'damage_type','piercing','damage_magical',false,'sneak_attack_selected',false,
    'sneak_attack_eligible',false,'sneak_attack_applied',false,
    'sneak_attack_dice','[]'::jsonb,'sneak_attack_dice_total',0,
    'sneak_attack_dice_count',0,'mode','normal','melee_weapon_attack',true,
    'range_normal_ft',20,'thrown_attack',false,'turn_id',v_turn_id,
    'encounter_id',v_encounter.encounter_id,'encounter_revision',v_encounter.revision,
    'sheet_revision',v_revision
  );
  INSERT INTO gm_s02.receipts(
    id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at
  ) VALUES(
    v_attack_receipt,v_attack_permit,v_room,v_member,
    (SELECT action_id FROM gm_s02.permits WHERE id=v_attack_permit),
    v_turn_no,v_attack_result,now()+interval '1 year',now()
  );
  INSERT INTO gm_s02.roll_requests(
    room_id,member_id,gm_message_id,request_kind,marker_index,permit_id,rpc_result
  ) VALUES(
    v_room,v_member,v_gm_message_id,'attack',993,v_attack_permit,
    jsonb_build_object('receipt_id',v_attack_receipt,'request_kind','attack',
      'result',v_attack_result)
  );

  v_request_id:=gen_random_uuid();
  v_result:=public.s02_rogue_stroke_of_luck_2014(
    'GME2E16','fixture-invite-16',v_request_id,v_attack_receipt,'attack_hit'
  );
  IF v_result->>'status'<>'used'
     OR v_result #>> '{attack_result,hit}'<>'true'
     OR v_result #>> '{attack_result,critical}'<>'false'
     OR v_result #>> '{attack_result,natural_1}'<>'true'
     OR v_result #>> '{attack_result,stroke_of_luck_applied}'<>'true'
     OR jsonb_array_length(v_result #> '{attack_result,damage_dice}')<>1
     OR (v_result #>> '{attack_result,damage_total}')::integer<3
     OR (v_result->>'uses_remaining')::integer<>0 THEN
    RAISE EXCEPTION 'S02_ROGUE_STROKE_NATURAL_ONE_ATTACK_NOT_RESCUED: %',v_result;
  END IF;
  v_duplicate:=public.s02_rogue_stroke_of_luck_2014(
    'GME2E16','fixture-invite-16',v_request_id,v_attack_receipt,'attack_hit'
  );
  IF v_duplicate->>'status'<>'duplicate'
     OR v_duplicate #>> '{attack_result,damage_total}'
        IS DISTINCT FROM v_result #>> '{attack_result,damage_total}' THEN
    RAISE EXCEPTION 'S02_ROGUE_STROKE_ATTACK_REPLAY_REROLLED_DAMAGE: %',v_duplicate;
  END IF;
  IF (SELECT result->>'hit' FROM gm_s02.receipts WHERE id=v_attack_receipt)<>'true'
     OR (SELECT rpc_result #>> '{result,hit}' FROM gm_s02.roll_requests
          WHERE room_id=v_room AND member_id=v_member AND permit_id=v_attack_permit)<>'true' THEN
    RAISE EXCEPTION 'S02_ROGUE_STROKE_ATTACK_RECEIPT_AND_REQUEST_NOT_SYNCED';
  END IF;

  -- A successful hit is not eligible. The resource is restored to simulate a
  -- separate rest cycle; the real rest owner patch is asserted below.
  UPDATE gm_s02.class_feature_resources SET uses_remaining=1
   WHERE room_id=v_room AND member_id=v_member AND feature_key='rogue_stroke_of_luck';
  v_attack_result:=v_attack_result||jsonb_build_object('hit',true,'natural_1',false);
  INSERT INTO gm_s02.permits(
    id,room_id,member_id,action_id,turn_no,ability,skill,mode,
    expires_at,content_hash,sheet_revision,is_saving_throw
  ) VALUES(
    v_hit_permit,v_room,v_member,gen_random_uuid(),v_turn_no,'dex',NULL,'normal',
    now()+interval '5 minutes',repeat('d',64),v_revision,false
  );
  INSERT INTO gm_s02.receipts(
    id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at
  ) VALUES(
    v_hit_receipt,v_hit_permit,v_room,v_member,
    (SELECT action_id FROM gm_s02.permits WHERE id=v_hit_permit),
    v_turn_no,v_attack_result,now()+interval '1 year',now()
  );
  INSERT INTO gm_s02.roll_requests(
    room_id,member_id,gm_message_id,request_kind,marker_index,permit_id,rpc_result
  ) VALUES(
    v_room,v_member,v_gm_message_id,'attack',994,v_hit_permit,
    jsonb_build_object('receipt_id',v_hit_receipt,'request_kind','attack',
      'result',v_attack_result)
  );
  v_result:=public.s02_rogue_stroke_of_luck_2014(
    'GME2E16','fixture-invite-16',gen_random_uuid(),v_hit_receipt,'attack_hit'
  );
  IF v_result->>'status'<>'rejected'
     OR v_result->>'error_code'<>'S02_ROGUE_STROKE_MISSED_WEAPON_ATTACK_REQUIRED' THEN
    RAISE EXCEPTION 'S02_ROGUE_STROKE_CHANGED_AN_EXISTING_HIT: %',v_result;
  END IF;
  SELECT uses_remaining INTO v_remaining FROM gm_s02.class_feature_resources
   WHERE room_id=v_room AND member_id=v_member AND feature_key='rogue_stroke_of_luck';
  IF v_remaining<>1 THEN RAISE EXCEPTION 'S02_ROGUE_STROKE_EXISTING_HIT_SPENT_RESOURCE'; END IF;

  v_rest_def:=pg_get_functiondef(
    'public.s02_apply_class_feature_rest_v1(text,text,text)'::regprocedure
  );
  IF position('rogue.stroke_of_luck' IN v_rest_def)=0
     OR position('short_or_long_rest' IN v_rest_def)=0
     OR position('v_request_data->>''kind'' IN (''short'',''long'')' IN v_rest_def)=0 THEN
    RAISE EXCEPTION 'S02_ROGUE_STROKE_SHORT_AND_LONG_REST_REFRESH_MISSING';
  END IF;

  RAISE NOTICE 'PASS: level-20 Rogue turns failed ability checks into a natural 20; natural-1 weapon misses become normal hits with fresh damage; saving throws and existing hits are excluded; receipts are synchronized/idempotent; short and long rest restore the resource.';
END;
$rogue_stroke_of_luck$;
ROLLBACK;
