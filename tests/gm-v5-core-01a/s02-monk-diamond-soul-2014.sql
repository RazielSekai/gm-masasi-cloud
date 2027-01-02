-- D&D 5e 2014 Monk Diamond Soul contract checks.
BEGIN;
DO $diamond_soul$
DECLARE
  v_monk_13 jsonb:=jsonb_build_object('class','Monk','level',13,
    'abilityScores',jsonb_build_object('str',10,'dex',10,'con',10,'int',10,'wis',10,'cha',10));
  v_monk_14 jsonb:=jsonb_build_object('class','Monk','level',14,
    'abilityScores',jsonb_build_object('str',10,'dex',10,'con',10,'int',10,'wis',10,'cha',10));
  v_ability text;
BEGIN
  IF to_regprocedure('public.s02_monk_diamond_soul_reroll_v1(text,text,uuid,uuid)') IS NULL
     OR to_regclass('gm_s02.monk_diamond_soul_receipts_2014') IS NULL
     OR NOT EXISTS (SELECT 1 FROM information_schema.columns
       WHERE table_schema='gm_s02' AND table_name='permits' AND column_name='is_saving_throw') THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_SCHEMA_MISSING';
  END IF;
  IF position('gm_combat.has_saving_throw_proficiency_2014' IN
       pg_get_functiondef('public.s02_roll_v2(text,uuid,text)'::regprocedure))=0
     OR position('is_saving_throw' IN
       pg_get_functiondef('public.s02_roll_gm_request(text,text,text,text,integer)'::regprocedure))=0
     OR position('gm_combat.has_saving_throw_proficiency_2014' IN
       pg_get_functiondef('gm_combat.has_constitution_save_proficiency_2014(jsonb)'::regprocedure))=0 THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_COMMON_S02_SAVE_ROLL_NOT_INTEGRATED';
  END IF;
  FOREACH v_ability IN ARRAY ARRAY['str','dex','con','int','wis','cha'] LOOP
    IF NOT gm_combat.has_saving_throw_proficiency_2014(v_monk_14,v_ability) THEN
      RAISE EXCEPTION 'DIAMOND_SOUL_LEVEL_14_MISSING_PROFICIENCY: %',v_ability;
    END IF;
  END LOOP;
  IF NOT gm_combat.has_saving_throw_proficiency_2014(v_monk_13,'str')
     OR NOT gm_combat.has_saving_throw_proficiency_2014(v_monk_13,'dex') THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_MUST_PRESERVE_BASE_MONK_PROFICIENCIES';
  END IF;
  FOREACH v_ability IN ARRAY ARRAY['con','int','wis','cha'] LOOP
    IF gm_combat.has_saving_throw_proficiency_2014(v_monk_13,v_ability) THEN
      RAISE EXCEPTION 'DIAMOND_SOUL_GRANTED_BEFORE_LEVEL_14: %',v_ability;
    END IF;
  END LOOP;
  IF has_function_privilege('anon',
       'public.s02_monk_diamond_soul_reroll_v1(text,text,uuid,uuid)','EXECUTE')
     OR has_function_privilege('service_role',
       'public.s02_monk_diamond_soul_reroll_v1(text,text,uuid,uuid)','EXECUTE')
     OR NOT has_function_privilege('authenticated',
       'public.s02_monk_diamond_soul_reroll_v1(text,text,uuid,uuid)','EXECUTE')
     OR has_table_privilege('authenticated','gm_s02.monk_diamond_soul_receipts_2014','SELECT')
     OR has_table_privilege('anon','gm_s02.monk_diamond_soul_receipts_2014','SELECT') THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_ACL_INVALID';
  END IF;
END;
$diamond_soul$;

DO $diamond_soul_e2e$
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
  v_ki integer;
  v_message_id bigint;
  v_request_id uuid:='6a000000-0000-4000-8000-000000000001';
BEGIN
  PERFORM set_config('request.jwt.claim.sub',v_user::text,true);
  SELECT approved_sheet INTO v_sheet FROM gm_s02.bindings
   WHERE room_id=v_room_id AND member_id=v_member FOR UPDATE;
  IF v_sheet IS NULL THEN RAISE EXCEPTION 'DIAMOND_SOUL_E2E_BINDING_MISSING'; END IF;
  v_sheet:=v_sheet||jsonb_build_object(
    'class','Monk','level',14,
    'abilityScores',coalesce(v_sheet->'abilityScores','{}'::jsonb)||jsonb_build_object('con',10),
    'classResources',coalesce(v_sheet->'classResources','{}'::jsonb)||
      jsonb_build_object('monk.ki',jsonb_build_object('max',14,'current',14,'recharge','short_or_long_rest'))
  );
  SELECT character INTO v_character FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room_id AND role='player' FOR UPDATE;
  v_character:=v_character||jsonb_build_object(
    'class','Monk','level',14,
    'abilityScores',v_sheet->'abilityScores',
    'classResources',v_sheet->'classResources'
  );
  -- Updating the player sheet invalidates its old approval; approve the new
  -- snapshot only after that trigger has advanced the binding revision.
  UPDATE public.dnd_players SET character=v_character
   WHERE id=v_member AND room_id=v_room_id AND role='player';
  UPDATE gm_s02.bindings SET approved_sheet=v_sheet,approved_revision=revision
   WHERE room_id=v_room_id AND member_id=v_member;

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room_id,0,NULL,'gm',
    'Keşiş için Dayanıklılık kurtarışı.'||E'\n'||
    '[[ZAR_ISTEGI:'||v_member::text||':con:99:kurtarma]]','party')
  RETURNING id INTO v_message_id;

  v_roll:=public.s02_roll_gm_request(
    'GME2E01','fixture-invite-key-not-a-secret','con','check',0
  );
  IF v_roll->'result'->>'saving_throw'<>'true'
     OR v_roll->'result'->>'proficient'<>'true'
     OR v_roll->'result'->>'proficiency_bonus'<>'5'
     OR v_roll->'result'->>'success'<>'false'
     OR v_roll->>'receipt_id' IS NULL
     OR (v_roll->'result'->>'dc')::integer<>99 THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_INITIAL_SAVE_NOT_PROFICIENT_OR_FAILED: %',v_roll;
  END IF;
  v_receipt_id:=(v_roll->>'receipt_id')::uuid;

  v_reroll:=public.s02_monk_diamond_soul_reroll_v1(
    'GME2E01','fixture-invite-key-not-a-secret',v_receipt_id,v_request_id
  );
  IF v_reroll->>'status'<>'committed'
     OR v_reroll->>'feature_key'<>'monk_diamond_soul'
     OR v_reroll->>'ki_spent'<>'1'
     OR v_reroll->>'ki_remaining'<>'13'
     OR v_reroll->>'second_roll_is_final'<>'true' THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_REROLL_NOT_COMMITTED: %',v_reroll;
  END IF;

  v_replay:=public.s02_monk_diamond_soul_reroll_v1(
    'GME2E01','fixture-invite-key-not-a-secret',v_receipt_id,v_request_id
  );
  v_retry_new_key:=public.s02_monk_diamond_soul_reroll_v1(
    'GME2E01','fixture-invite-key-not-a-secret',v_receipt_id,
    '6a000000-0000-4000-8000-000000000002'::uuid
  );
  IF v_replay->>'idempotent_replay'<>'true'
     OR v_retry_new_key->>'idempotent_replay'<>'true' THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_REROLL_REPLAY_NOT_IDEMPOTENT: %, %',v_replay,v_retry_new_key;
  END IF;

  SELECT uses_remaining INTO v_ki FROM gm_s02.class_feature_resources
   WHERE room_id=v_room_id AND member_id=v_member AND feature_key='monk_ki';
  IF v_ki<>13 THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_KI_SPENT_MORE_THAN_ONCE: %',v_ki;
  END IF;
  IF (SELECT result->>'total' FROM gm_s02.receipts WHERE id=v_receipt_id)
       IS DISTINCT FROM v_reroll->>'total' THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_PARENT_RECEIPT_NOT_UPDATED';
  END IF;
END;
$diamond_soul_e2e$;

ROLLBACK;
