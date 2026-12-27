-- S-02 authoritative multi-player initiative receipt read acceptance.
-- Runs only in a disposable PostgreSQL 17 database with the canonical S-02 migrations.

DO $initiative$
DECLARE
  v_room_id uuid := '10000000-0000-4000-8000-000000000001';
  v_player_one uuid := '20000000-0000-4000-8000-000000000001';
  v_player_two uuid := '20000000-0000-4000-8000-000000000002';
  v_user_one uuid := '71000000-0000-4000-8000-000000000001';
  v_user_two uuid := '71000000-0000-4000-8000-000000000002';
  v_gm_message_id bigint;
  v_roll_one jsonb;
  v_roll_one_again jsonb;
  v_roll_two jsonb;
  v_first_read jsonb;
  v_final_read jsonb;
  v_before jsonb;
  v_after jsonb;
  v_expected_total_one integer;
  v_expected_total_two integer;
  v_roll_count integer;
  v_message_count integer;
  v_caught boolean;
BEGIN
  IF to_regprocedure('public.s02_roll_gm_request(text,text,text,text,integer)') IS NULL
     OR to_regprocedure('public.s02_get_gm_initiative_receipts_v1(uuid)') IS NULL THEN
    RAISE EXCEPTION 'S02_INITIATIVE_RECEIPT_FUNCTIONS_MISSING';
  END IF;

  IF NOT has_function_privilege(
       'service_role','public.s02_get_gm_initiative_receipts_v1(uuid)','EXECUTE'
     )
     OR has_function_privilege(
       'authenticated','public.s02_get_gm_initiative_receipts_v1(uuid)','EXECUTE'
     )
     OR has_function_privilege(
       'anon','public.s02_get_gm_initiative_receipts_v1(uuid)','EXECUTE'
     ) THEN
    RAISE EXCEPTION 'S02_INITIATIVE_RECEIPT_READ_PRIVILEGE_BOUNDARY_INVALID';
  END IF;

  INSERT INTO auth.users(id) VALUES (v_user_one),(v_user_two);

  -- The live character rows must match the GM-approved initiative snapshots.
  -- The roll RPC now validates current DEX against the reviewed sheet before
  -- issuing an initiative permit.
  UPDATE public.dnd_players
     SET character = jsonb_set(character,'{abilityScores,dex}','14'::jsonb,true)
   WHERE id=v_player_one AND room_id=v_room_id;
  UPDATE public.dnd_players
     SET character = jsonb_set(character,'{abilityScores,dex}','18'::jsonb,true)
   WHERE id=v_player_two AND room_id=v_room_id;

  INSERT INTO gm_s02.bindings(
    room_id,member_id,user_id,approved_sheet,revision,approved_revision
  ) VALUES
    (v_room_id,v_player_one,v_user_one,
     '{"level":1,"abilityScores":{"str":10,"dex":14,"con":10,"int":10,"wis":10,"cha":10},"s02SkillRanks":{}}'::jsonb,
     1,1),
    (v_room_id,v_player_two,v_user_two,
     '{"level":1,"abilityScores":{"str":10,"dex":18,"con":10,"int":10,"wis":10,"cha":10},"s02SkillRanks":{}}'::jsonb,
     1,1);

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES (
    v_room_id,0,NULL,'gm',
    'Saldırı başladı. Her oyuncu kendi inisiyatifini atsın.' || E'\n' ||
    '[[INISIYATIF_ISTEGI:' || v_player_one::text || ']]' || E'\n' ||
    '[[INISIYATIF_ISTEGI:' || v_player_two::text || ']]',
    'party'
  )
  RETURNING id INTO v_gm_message_id;

  -- Player one rolls through the canonical S-02 public RPC; its server-side
  -- permit, receipt, log and roll_requests row are created by S-02 itself.
  PERFORM set_config('request.jwt.claim.sub',v_user_one::text,true);
  v_roll_one := public.s02_roll_gm_request(
    'GME2E01','fixture-invite-key-not-a-secret','dex','initiative',NULL
  );
  IF v_roll_one->>'request_kind' <> 'initiative'
     OR (v_roll_one->>'gm_message_id')::bigint <> v_gm_message_id
     OR (v_roll_one->>'marker_index')::integer <> 0
     OR v_roll_one->'result'->>'ability' <> 'dex' THEN
    RAISE EXCEPTION 'S02_FIRST_PLAYER_INITIATIVE_ROLL_INVALID: %',v_roll_one;
  END IF;
  v_expected_total_one := (v_roll_one->'result'->>'total')::integer;

  -- A partial batch remains pending, exposes the missing player, and does not
  -- invent a result for that player.
  SELECT jsonb_build_object(
    'roll_requests',(SELECT count(*) FROM gm_s02.roll_requests),
    'receipts',(SELECT count(*) FROM gm_s02.receipts),
    'permits',(SELECT count(*) FROM gm_s02.permits),
    'messages',(SELECT count(*) FROM public.dnd_messages)
  ) INTO v_before;

  v_first_read := public.s02_get_gm_initiative_receipts_v1(v_room_id);
  IF v_first_read->>'status' <> 'pending'
     OR (v_first_read->>'expected_count')::integer <> 2
     OR (v_first_read->>'received_count')::integer <> 1
     OR v_first_read->'results'->0->>'member_id' <> v_player_one::text
     OR v_first_read->'results'->0->>'initiative_total' <> v_expected_total_one::text
     OR v_first_read->'missing_member_ids' <> jsonb_build_array(v_player_two) THEN
    RAISE EXCEPTION 'S02_PARTIAL_INITIATIVE_READ_INVALID: %',v_first_read;
  END IF;

  SELECT jsonb_build_object(
    'roll_requests',(SELECT count(*) FROM gm_s02.roll_requests),
    'receipts',(SELECT count(*) FROM gm_s02.receipts),
    'permits',(SELECT count(*) FROM gm_s02.permits),
    'messages',(SELECT count(*) FROM public.dnd_messages)
  ) INTO v_after;
  IF v_before <> v_after THEN
    RAISE EXCEPTION 'S02_INITIATIVE_RECEIPT_READ_WROTE_DATA';
  END IF;

  -- Player two rolls using their own Auth identity.
  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  v_roll_two := public.s02_roll_gm_request(
    'GME2E01','fixture-invite-key-not-a-secret','dex','initiative',NULL
  );
  IF v_roll_two->>'request_kind' <> 'initiative'
     OR (v_roll_two->>'gm_message_id')::bigint <> v_gm_message_id
     OR (v_roll_two->>'marker_index')::integer <> 1 THEN
    RAISE EXCEPTION 'S02_SECOND_PLAYER_INITIATIVE_ROLL_INVALID: %',v_roll_two;
  END IF;
  v_expected_total_two := (v_roll_two->'result'->>'total')::integer;

  v_final_read := public.s02_get_gm_initiative_receipts_v1(v_room_id);
  IF v_final_read->>'status' <> 'ready'
     OR (v_final_read->>'expected_count')::integer <> 2
     OR (v_final_read->>'received_count')::integer <> 2
     OR jsonb_array_length(v_final_read->'results') <> 2
     OR v_final_read->'results'->0->>'member_id' <> v_player_one::text
     OR v_final_read->'results'->1->>'member_id' <> v_player_two::text
     OR v_final_read->'results'->0->>'initiative_total' <> v_expected_total_one::text
     OR v_final_read->'results'->1->>'initiative_total' <> v_expected_total_two::text
     OR v_final_read->'results'->0->>'dex_score' <> '14'
     OR v_final_read->'results'->1->>'dex_score' <> '18'
     OR v_final_read->'missing_member_ids' <> '[]'::jsonb THEN
    RAISE EXCEPTION 'S02_COMPLETE_INITIATIVE_READ_INVALID: %',v_final_read;
  END IF;

  -- A duplicate player request returns the same S-02 receipt; it cannot draw again.
  PERFORM set_config('request.jwt.claim.sub',v_user_one::text,true);
  v_roll_one_again := public.s02_roll_gm_request(
    'GME2E01','fixture-invite-key-not-a-secret','dex','initiative',NULL
  );
  IF v_roll_one_again->>'receipt_id' <> v_roll_one->>'receipt_id'
     OR v_roll_one_again->'result'->>'total' <> v_roll_one->'result'->>'total' THEN
    RAISE EXCEPTION 'S02_INITIATIVE_DUPLICATE_DREW_A_NEW_RESULT';
  END IF;

  SELECT count(*) INTO v_roll_count
    FROM gm_s02.roll_requests
   WHERE room_id=v_room_id AND gm_message_id=v_gm_message_id AND request_kind='initiative';
  SELECT count(*) INTO v_message_count
    FROM public.dnd_messages
   WHERE room_id=v_room_id AND kind='roll';
  IF v_roll_count <> 2 OR v_message_count <> 2 THEN
    RAISE EXCEPTION 'S02_INITIATIVE_DUPLICATE_CREATED_EXTRA_ROWS';
  END IF;

  -- A new GM reply invalidates the old message's initiative request set.
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES (v_room_id,0,NULL,'gm','Yeni GM yanıtı; önceki inisiyatif işaretleri artık güncel değil.','party');

  v_final_read := public.s02_get_gm_initiative_receipts_v1(v_room_id);
  IF v_final_read->>'status' <> 'no_request'
     OR v_final_read->>'reason' <> 'NO_INITIATIVE_MARKERS' THEN
    RAISE EXCEPTION 'S02_OLD_INITIATIVE_MESSAGE_WAS_REPLAYED: %',v_final_read;
  END IF;

  -- Malformed/unknown actor markers fail closed rather than becoming rolls.
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES (
    v_room_id,0,NULL,'gm',
    '[[INISIYATIF_ISTEGI:aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa]]','party'
  );

  v_final_read := public.s02_get_gm_initiative_receipts_v1(v_room_id);
  IF v_final_read->>'status' <> 'rejected'
     OR v_final_read->>'error_code' <> 'INITIATIVE_MARKER_PLAYER_NOT_IN_ROOM' THEN
    RAISE EXCEPTION 'S02_UNKNOWN_INITIATIVE_ACTOR_WAS_ACCEPTED: %',v_final_read;
  END IF;
END;
$initiative$;
