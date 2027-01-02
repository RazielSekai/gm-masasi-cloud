-- D&D 5e 2014 Fighter Indomitable contract and end-to-end reroll acceptance.
BEGIN;
DO $fighter_indomitable_contract$
DECLARE
  v_fighter_8 jsonb:=jsonb_build_object('class','Fighter','level',8,'abilityScores',
    jsonb_build_object('str',10,'dex',10,'con',10,'int',10,'wis',10,'cha',10));
  v_fighter_9 jsonb:=jsonb_build_object('class','Fighter','level',9,'abilityScores',
    jsonb_build_object('str',10,'dex',10,'con',10,'int',10,'wis',10,'cha',10));
  v_ability text;
BEGIN
  IF to_regprocedure('public.s02_fighter_indomitable_reroll_v1(text,text,uuid,uuid)') IS NULL
     OR to_regclass('gm_s02.fighter_indomitable_reroll_receipts_2014') IS NULL
     OR to_regprocedure('gm_s02.fighter_indomitable_uses_2014(integer)') IS NULL THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_SCHEMA_MISSING';
  END IF;
  IF gm_s02.fighter_indomitable_uses_2014(8)<>0
     OR gm_s02.fighter_indomitable_uses_2014(9)<>1
     OR gm_s02.fighter_indomitable_uses_2014(12)<>1
     OR gm_s02.fighter_indomitable_uses_2014(13)<>2
     OR gm_s02.fighter_indomitable_uses_2014(16)<>2
     OR gm_s02.fighter_indomitable_uses_2014(17)<>3
     OR gm_s02.fighter_indomitable_uses_2014(20)<>3 THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_LEVEL_USE_PROGRESSION_INVALID';
  END IF;
  IF gm_s02.fighter_action_surge_level_2014(jsonb_build_object(
       'class','Wizard','level',14,
       'classLevels',jsonb_build_array(
         jsonb_build_object('class','Fighter','level',9),
         jsonb_build_object('class','Wizard','level',5)
       )))<>9 THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_MULTICLASS_LEVEL_INVALID';
  END IF;
  IF NOT gm_combat.has_saving_throw_proficiency_2014(v_fighter_9,'str')
     OR NOT gm_combat.has_saving_throw_proficiency_2014(v_fighter_9,'con') THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_BASE_SAVE_PROFICIENCIES_MISSING';
  END IF;
  FOREACH v_ability IN ARRAY ARRAY['dex','int','wis','cha'] LOOP
    IF gm_combat.has_saving_throw_proficiency_2014(v_fighter_9,v_ability) THEN
      RAISE EXCEPTION 'FIGHTER_INDOMITABLE_GRANTED_UNTRAINED_SAVE_PROFICIENCY: %',v_ability;
    END IF;
  END LOOP;
  IF has_function_privilege('anon',
       'public.s02_fighter_indomitable_reroll_v1(text,text,uuid,uuid)','EXECUTE')
     OR has_function_privilege('service_role',
       'public.s02_fighter_indomitable_reroll_v1(text,text,uuid,uuid)','EXECUTE')
     OR NOT has_function_privilege('authenticated',
       'public.s02_fighter_indomitable_reroll_v1(text,text,uuid,uuid)','EXECUTE')
     OR has_table_privilege('authenticated','gm_s02.fighter_indomitable_reroll_receipts_2014','SELECT')
     OR has_table_privilege('anon','gm_s02.fighter_indomitable_reroll_receipts_2014','SELECT')
     OR NOT (SELECT relrowsecurity FROM pg_class
       WHERE oid='gm_s02.fighter_indomitable_reroll_receipts_2014'::regclass) THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_ACL_INVALID';
  END IF;
  IF position('short_or_long_rest' IN
       pg_get_functiondef('public.s02_fighter_indomitable_reroll_v1(text,text,uuid,uuid)'::regprocedure))>0 THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_MUST_NOT_RESET_ON_SHORT_REST';
  END IF;
END;
$fighter_indomitable_contract$;

DO $fighter_indomitable_e2e$
DECLARE
  v_room_id uuid:='10000000-0000-4000-8000-000000000001';
  v_member uuid:='20000000-0000-4000-8000-000000000001';
  v_user uuid:='71000000-0000-4000-8000-000000000001';
  v_sheet jsonb;
  v_character jsonb;
  v_roll jsonb;
  v_reroll jsonb;
  v_replay jsonb;
  v_retry_new_key jsonb;
  v_receipt_id uuid;
  v_uses integer;
  v_message_id bigint;
  v_request_id uuid:='6c000000-0000-4000-8000-000000000001';
BEGIN
  PERFORM set_config('request.jwt.claim.sub',v_user::text,true);
  SELECT approved_sheet INTO v_sheet FROM gm_s02.bindings
   WHERE room_id=v_room_id AND member_id=v_member FOR UPDATE;
  IF v_sheet IS NULL THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_E2E_BINDING_MISSING'; END IF;
  v_sheet:=v_sheet||jsonb_build_object(
    'class','Fighter','level',9,
    'classLevels',jsonb_build_array(jsonb_build_object('class','Fighter','level',9)),
    'abilityScores',coalesce(v_sheet->'abilityScores','{}'::jsonb)||jsonb_build_object('con',10),
    'classResources',coalesce(v_sheet->'classResources','{}'::jsonb)||
      jsonb_build_object('fighter.indomitable',jsonb_build_object('max',1,'current',1,'recharge','long_rest'))
  );
  SELECT character INTO v_character FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room_id AND role='player' FOR UPDATE;
  v_character:=v_character||jsonb_build_object(
    'class','Fighter','level',9,
    'classLevels',v_sheet->'classLevels',
    'abilityScores',v_sheet->'abilityScores',
    'classResources',v_sheet->'classResources'
  );
  UPDATE public.dnd_players SET character=v_character
   WHERE id=v_member AND room_id=v_room_id AND role='player';
  UPDATE gm_s02.bindings SET approved_sheet=v_sheet,approved_revision=revision
   WHERE room_id=v_room_id AND member_id=v_member;

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room_id,0,NULL,'gm',
    'Savaşçı için Dayanıklılık kurtarışı.'||E'\n'||
    '[[ZAR_ISTEGI:'||v_member::text||':con:99:kurtarma]]','party')
  RETURNING id INTO v_message_id;

  v_roll:=public.s02_roll_gm_request(
    'GME2E01','fixture-invite-key-not-a-secret','con','check',0
  );
  IF v_roll->'result'->>'saving_throw'<>'true'
     OR v_roll->'result'->>'proficient'<>'true'
     OR v_roll->'result'->>'proficiency_bonus'<>'4'
     OR v_roll->'result'->>'success'<>'false'
     OR v_roll->>'receipt_id' IS NULL
     OR (v_roll->'result'->>'dc')::integer<>99 THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_INITIAL_SAVE_NOT_PROFICIENT_OR_FAILED: %',v_roll;
  END IF;
  v_receipt_id:=(v_roll->>'receipt_id')::uuid;

  v_reroll:=public.s02_fighter_indomitable_reroll_v1(
    'GME2E01','fixture-invite-key-not-a-secret',v_receipt_id,v_request_id
  );
  IF v_reroll->>'status'<>'committed'
     OR v_reroll->>'feature_key'<>'fighter_indomitable'
     OR v_reroll->>'uses_spent'<>'1'
     OR v_reroll->>'uses_remaining'<>'0'
     OR v_reroll->>'proficient'<>'true'
     OR v_reroll->>'second_roll_is_final'<>'true' THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_REROLL_NOT_COMMITTED: %',v_reroll;
  END IF;

  v_replay:=public.s02_fighter_indomitable_reroll_v1(
    'GME2E01','fixture-invite-key-not-a-secret',v_receipt_id,v_request_id
  );
  v_retry_new_key:=public.s02_fighter_indomitable_reroll_v1(
    'GME2E01','fixture-invite-key-not-a-secret',v_receipt_id,
    '6c000000-0000-4000-8000-000000000002'::uuid
  );
  IF v_replay->>'idempotent_replay'<>'true'
     OR v_retry_new_key->>'idempotent_replay'<>'true' THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_REROLL_REPLAY_NOT_IDEMPOTENT: %, %',v_replay,v_retry_new_key;
  END IF;

  SELECT uses_remaining INTO v_uses FROM gm_s02.class_feature_resources
   WHERE room_id=v_room_id AND member_id=v_member AND feature_key='fighter_indomitable';
  IF v_uses<>0 OR (SELECT reset_kind FROM gm_s02.class_feature_resources
      WHERE room_id=v_room_id AND member_id=v_member AND feature_key='fighter_indomitable')<>'long_rest' THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_RESOURCE_SPENT_OR_RESET_INCORRECTLY: %',v_uses;
  END IF;
  IF (SELECT result->>'total' FROM gm_s02.receipts WHERE id=v_receipt_id)
       IS DISTINCT FROM v_reroll->>'total'
     OR (SELECT result->'fighter_indomitable'->>'uses_spent'
           FROM gm_s02.receipts WHERE id=v_receipt_id) IS DISTINCT FROM '1' THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_PARENT_RECEIPT_NOT_UPDATED';
  END IF;
END;
$fighter_indomitable_e2e$;

ROLLBACK;
