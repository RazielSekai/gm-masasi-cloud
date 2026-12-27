-- S-02 GM-authored ability-check and saving-throw markers, isolated to the V5 disposable fixture.
-- Uses the same V4 + S-02 PostgreSQL 17 fixture as s02-initiative-receipts.sql.

DO $check_requests$
DECLARE
  v_room_id uuid := '10000000-0000-4000-8000-000000000001';
  v_player_one uuid := '20000000-0000-4000-8000-000000000001';
  v_player_two uuid := '20000000-0000-4000-8000-000000000002';
  v_user_one uuid := '71000000-0000-4000-8000-000000000001';
  v_user_two uuid := '71000000-0000-4000-8000-000000000002';
  v_message_id bigint;
  v_roll_one jsonb;
  v_roll_one_again jsonb;
  v_roll_two jsonb;
  v_roll_messages_before integer;
  v_roll_messages_after integer;
  v_check_rows integer;
  v_receipts integer;
  v_caught boolean;
  v_stale_roll jsonb;
  v_stale_revision bigint;
  v_stale_approved_revision bigint;
  v_stale_sheet jsonb;
BEGIN
  IF to_regprocedure('public.s02_roll_gm_request(text,text,text,text,integer)') IS NULL THEN
    RAISE EXCEPTION 'S02_GM_CHECK_REQUEST_FUNCTION_MISSING';
  END IF;
  IF NOT has_function_privilege(
       'authenticated','public.s02_roll_gm_request(text,text,text,text,integer)','EXECUTE'
     )
     OR has_function_privilege(
       'anon','public.s02_roll_gm_request(text,text,text,text,integer)','EXECUTE'
     )
     OR has_table_privilege('authenticated','gm_s02.roll_requests','SELECT')
     OR has_table_privilege('anon','gm_s02.roll_requests','SELECT') THEN
    RAISE EXCEPTION 'S02_GM_CHECK_REQUEST_PRIVILEGE_BOUNDARY_INVALID';
  END IF;

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES (
    v_room_id,0,NULL,'gm',
    'GM iki ayrı oyuncuya farklı kontroller verdi.' || E'\n' ||
    '[[ZAR_ISTEGI:' || v_player_one::text || ':wis:10:kontrol:perception]]' || E'\n' ||
    '[[ZAR_ISTEGI:' || v_player_two::text || ':con:12:kurtarma]]',
    'party'
  )
  RETURNING id INTO v_message_id;

  SELECT count(*)::integer INTO v_roll_messages_before
    FROM public.dnd_messages
   WHERE room_id=v_room_id AND kind='roll';

  -- Player one's targeted Wisdom (Perception) check.
  PERFORM set_config('request.jwt.claim.sub',v_user_one::text,true);
  v_roll_one := public.s02_roll_gm_request(
    'GME2E01','fixture-invite-key-not-a-secret','wis','check',0
  );
  IF v_roll_one->>'request_kind'<>'check'
     OR (v_roll_one->>'gm_message_id')::bigint<>v_message_id
     OR (v_roll_one->>'marker_index')::integer<>0
     OR v_roll_one->'result'->>'ability'<>'wis'
     OR v_roll_one->'result'->>'skill'<>'perception'
     OR v_roll_one->'result'->>'dc'<>'10'
     OR v_roll_one->>'receipt_id' IS NULL THEN
    RAISE EXCEPTION 'S02_TARGETED_SKILL_CHECK_RECEIPT_INVALID: %',v_roll_one;
  END IF;

  -- The same player, GM message and marker must replay the exact same receipt.
  v_roll_one_again := public.s02_roll_gm_request(
    'GME2E01','fixture-invite-key-not-a-secret','wis','check',0
  );
  IF v_roll_one_again->>'receipt_id'<>v_roll_one->>'receipt_id'
     OR v_roll_one_again->'result'->>'total'<>v_roll_one->'result'->>'total' THEN
    RAISE EXCEPTION 'S02_TARGETED_CHECK_RETRY_DREW_A_NEW_RESULT';
  END IF;

  -- A player cannot consume the other player's marker, even with its ability code.
  v_caught := false;
  BEGIN
    PERFORM public.s02_roll_gm_request(
      'GME2E01','fixture-invite-key-not-a-secret','con','check',1
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM='Bu oyuncu ve özellik için geçerli bir GM zar isteği bulunamadı';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_PLAYER_CONSUMED_ANOTHER_PLAYERS_CHECK'; END IF;

  -- A player cannot change the requested ability.
  v_caught := false;
  BEGIN
    PERFORM public.s02_roll_gm_request(
      'GME2E01','fixture-invite-key-not-a-secret','int','check',0
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM='Bu oyuncu ve özellik için geçerli bir GM zar isteği bulunamadı';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_CHECK_ABILITY_TAMPERING_ACCEPTED'; END IF;

  -- Player two consumes their own Constitution saving-throw marker.
  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  v_roll_two := public.s02_roll_gm_request(
    'GME2E01','fixture-invite-key-not-a-secret','con','check',1
  );
  IF v_roll_two->>'request_kind'<>'check'
     OR (v_roll_two->>'gm_message_id')::bigint<>v_message_id
     OR (v_roll_two->>'marker_index')::integer<>1
     OR v_roll_two->'result'->>'ability'<>'con'
     OR coalesce(v_roll_two->'result'->>'skill','')<>''
     OR v_roll_two->'result'->>'dc'<>'12'
     OR v_roll_two->>'receipt_id' IS NULL THEN
    RAISE EXCEPTION 'S02_TARGETED_SAVING_THROW_RECEIPT_INVALID: %',v_roll_two;
  END IF;

  SELECT count(*)::integer INTO v_check_rows
    FROM gm_s02.roll_requests
   WHERE room_id=v_room_id AND gm_message_id=v_message_id
     AND request_kind='check';
  IF v_check_rows<>2 THEN
    RAISE EXCEPTION 'S02_CHECK_DUPLICATE_OR_FAILED_ATTEMPT_CREATED_EXTRA_ROWS: %',v_check_rows;
  END IF;

  SELECT count(*)::integer INTO v_receipts
    FROM gm_s02.roll_requests rr
    JOIN gm_s02.receipts r ON r.permit_id=rr.permit_id
   WHERE rr.room_id=v_room_id AND rr.gm_message_id=v_message_id
     AND rr.request_kind='check' AND r.consumed_at IS NOT NULL;
  IF v_receipts<>2 THEN
    RAISE EXCEPTION 'S02_CHECK_RECEIPTS_NOT_CONSUMED_EXACTLY_ONCE: %',v_receipts;
  END IF;

  SELECT count(*)::integer INTO v_roll_messages_after
    FROM public.dnd_messages
   WHERE room_id=v_room_id AND kind='roll';
  IF v_roll_messages_after<>v_roll_messages_before+2 THEN
    RAISE EXCEPTION 'S02_CHECK_REPLAY_CREATED_EXTRA_ROLL_MESSAGES: before %, after %',
      v_roll_messages_before,v_roll_messages_after;
  END IF;

  -- Invalid ability/skill combinations must fail before creating a permit or receipt.
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES (
    v_room_id,0,NULL,'gm',
    'Geçersiz beceri eşleşmesi.' || E'\n' ||
    '[[ZAR_ISTEGI:' || v_player_one::text || ':str:10:kontrol:perception]]',
    'party'
  );
  PERFORM set_config('request.jwt.claim.sub',v_user_one::text,true);
  v_caught := false;
  BEGIN
    PERFORM public.s02_roll_gm_request(
      'GME2E01','fixture-invite-key-not-a-secret','str','check',0
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM='Bu oyuncu ve özellik için geçerli bir GM zar isteği bulunamadı';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_INVALID_ABILITY_SKILL_PAIR_ACCEPTED'; END IF;

  -- Unscoped markers are not accepted in a multiplayer room.
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES (
    v_room_id,0,NULL,'gm',
    'Hedefi belirtilmemiş kontrol.' || E'\n' ||
    '[[ZAR_ISTEGI:wis:10:kontrol]]',
    'party'
  );
  v_caught := false;
  BEGIN
    PERFORM public.s02_roll_gm_request(
      'GME2E01','fixture-invite-key-not-a-secret','wis','check',0
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM='Bu oyuncu ve özellik için geçerli bir GM zar isteği bulunamadı';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_UNSCOPED_MULTIPLAYER_CHECK_ACCEPTED'; END IF;

  SELECT count(*)::integer INTO v_check_rows
    FROM gm_s02.roll_requests
   WHERE room_id=v_room_id AND request_kind='check';
  IF v_check_rows<>2 THEN
    RAISE EXCEPTION 'S02_INVALID_CHECK_ATTEMPTS_WROTE_RECEIPTS: %',v_check_rows;
  END IF;

  -- A change to AC/loadout marks the full sheet stale but retains the last
  -- approved snapshot. Ability checks and saving throws still work when the
  -- actual roll inputs (level and ability scores) are unchanged.
  UPDATE public.dnd_players
     SET character = jsonb_set(
       jsonb_set(
         jsonb_set(character,'{ac}','13'::jsonb,true),
         '{acSource}','"Deri Zırh"'::jsonb,true
       ),
       '{inventoryState,items}',
       '[{"instanceId":"s02-loadout-test","catalogId":"phb:leather-armor","name":"Deri Zırh","quantity":1,"equippedSlot":"armor","snapshot":{"id":"phb:leather-armor","name":"Deri Zırh"}}]'::jsonb,
       true
     )
   WHERE id=v_player_one;

  SELECT revision,approved_revision,approved_sheet
    INTO v_stale_revision,v_stale_approved_revision,v_stale_sheet
    FROM gm_s02.bindings
   WHERE room_id=v_room_id AND member_id=v_player_one;
  IF v_stale_sheet IS NULL OR v_stale_revision IS NOT DISTINCT FROM v_stale_approved_revision THEN
    RAISE EXCEPTION 'S02_LOADOUT_CHANGE_DID_NOT_PRESERVE_STALE_APPROVAL_SNAPSHOT';
  END IF;

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES (
    v_room_id,0,NULL,'gm',
    'Loadout changed; a Wisdom check remains available.' || E'\\n' ||
    '[[ZAR_ISTEGI:' || v_player_one::text || ':wis:11:kontrol]]',
    'party'
  );
  PERFORM set_config('request.jwt.claim.sub',v_user_one::text,true);
  v_stale_roll := public.s02_roll_gm_request(
    'GME2E01','fixture-invite-key-not-a-secret','wis','check',NULL
  );
  IF v_stale_roll->'result'->>'ability'<>'wis'
     OR v_stale_roll->'result'->>'dc'<>'11'
     OR v_stale_roll->>'receipt_id' IS NULL THEN
    RAISE EXCEPTION 'S02_LOADOUT_CHANGE_BLOCKED_CORE_ROLL: %',v_stale_roll;
  END IF;

  SELECT count(*)::integer INTO v_check_rows
    FROM gm_s02.roll_requests
   WHERE room_id=v_room_id AND request_kind='check';
  IF v_check_rows<>3 THEN
    RAISE EXCEPTION 'S02_LOADOUT_CHANGE_DID_NOT_CREATE_EXACTLY_ONE_CHECK_RECEIPT: %',v_check_rows;
  END IF;

  -- Actual roll inputs remain protected: an unreviewed ability-score change
  -- must still block the check rather than silently using stale values.
  UPDATE public.dnd_players
     SET character = jsonb_set(character,'{abilityScores,wis}','12'::jsonb,true)
   WHERE id=v_player_one;

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES (
    v_room_id,0,NULL,'gm',
    'Ability score changed; review is required.' || E'\\n' ||
    '[[ZAR_ISTEGI:' || v_player_one::text || ':wis:12:kontrol]]',
    'party'
  );

  v_caught := false;
  BEGIN
    PERFORM public.s02_roll_gm_request(
      'GME2E01','fixture-invite-key-not-a-secret','wis','check',NULL
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM='Karakter için güncel Oyun Yöneticisi onayı gerekli';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN
    RAISE EXCEPTION 'S02_UNREVIEWED_ABILITY_SCORE_CHANGE_WAS_ALLOWED_TO_ROLL';
  END IF;

  SELECT count(*)::integer INTO v_check_rows
    FROM gm_s02.roll_requests
   WHERE room_id=v_room_id AND request_kind='check';
  IF v_check_rows<>3 THEN
    RAISE EXCEPTION 'S02_BLOCKED_CORE_ROLL_CREATED_A_RECEIPT: %',v_check_rows;
  END IF;
END;
$check_requests$;
