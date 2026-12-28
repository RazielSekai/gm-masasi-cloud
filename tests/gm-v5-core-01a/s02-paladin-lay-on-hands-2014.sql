-- D&D 5e 2014 Paladin Lay on Hands: isolated S-02/Combat Owner acceptance.
-- Run after npc-roster.sql, npc-initiative-receipts.sql and both class-feature migrations.
DO $lay_on_hands$
DECLARE
  v_room uuid := '16000000-0000-4000-8000-000000000001';
  v_player_one uuid := '16400000-0000-4000-8000-000000000001';
  v_player_two uuid := '16400000-0000-4000-8000-000000000002';
  v_user_one uuid := '71000000-0000-4000-8000-000000000001';
  v_user_two uuid := '71000000-0000-4000-8000-000000000002';
  v_world uuid;
  v_campaign uuid;
  v_encounter uuid;
  v_revision bigint;
  v_sheet_revision bigint;
  v_turn_id uuid;
  v_request jsonb;
  v_request_duplicate jsonb;
  v_apply jsonb;
  v_apply_duplicate jsonb;
  v_apply_replay jsonb;
  v_rest jsonb;
  v_points integer;
  v_hp integer;
  v_receipt_id uuid;
  v_caught boolean;
  v_room_turn integer;
  v_short_rest_id text := 'lay-on-hands-short-rest-001';
  v_long_rest_id text := 'lay-on-hands-long-rest-001';
BEGIN
  IF to_regprocedure('public.s02_request_gm_lay_on_hands_v1(text,text,text,integer)') IS NULL
     OR to_regprocedure('public.gm_v5_apply_s02_lay_on_hands_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)') IS NULL
     OR to_regprocedure('public.s02_apply_class_feature_rest_v1(text,text,text)') IS NULL
     OR to_regclass('gm_s02.lay_on_hands_receipts') IS NULL THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_RPC_SURFACE_MISSING';
  END IF;

  SELECT world_id,campaign_id INTO v_world,v_campaign
    FROM gm_runtime.room_scopes WHERE room_id=v_room;
  SELECT encounter_id,revision INTO v_encounter,v_revision
    FROM gm_combat.encounters
   WHERE room_id=v_room AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY created_at DESC LIMIT 1;
  IF v_world IS NULL OR v_campaign IS NULL OR v_encounter IS NULL THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_ACTIVE_FIXTURE_MISSING';
  END IF;

  -- Use player two as the Paladin, player one as a 0-HP ally target.
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(initiative_state,'{current_actor_id}',to_jsonb(v_player_two::text)),
         updated_at=clock_timestamp()
   WHERE encounter_id=v_encounter AND room_id=v_room;
  UPDATE gm_combat.turn_economy
     SET actor_id=v_player_two::text,action_used=false
   WHERE encounter_id=v_encounter AND room_id=v_room;

  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  UPDATE public.dnd_players
     SET character=jsonb_set(
       jsonb_set(
         jsonb_set(
           jsonb_set(
             jsonb_set(
               coalesce(character,'{}'::jsonb),
               '{class}','"Rogue"'::jsonb,true
             ),
             '{level}','1'::jsonb,true
           ),
           '{hp}','0'::jsonb,true
         ),
         '{maxHp}','10'::jsonb,true
       ),
       '{conditions}',jsonb_build_array(jsonb_build_object('condition_id','unconscious')),true
     )
   WHERE id=v_player_one AND room_id=v_room;

  -- The Paladin is conscious and able to act; only the ally target is unconscious.
  UPDATE public.dnd_players
     SET character=jsonb_set(
       jsonb_set(
         jsonb_set(
           jsonb_set(
             jsonb_set(
               jsonb_set(
                 coalesce(character,'{}'::jsonb),
                 '{class}','"Paladin"'::jsonb,true
               ),
               '{level}','3'::jsonb,true
             ),
             '{hp}','10'::jsonb,true
           ),
           '{maxHp}','20'::jsonb,true
         ),
         '{conditions}','[]'::jsonb,true
       ),
       '{classResources}',
       coalesce(character->'classResources','{}'::jsonb) ||
         jsonb_build_object('paladin.lay_on_hands',
           jsonb_build_object('max',15,'current',15,'recharge','long_rest')),
       true
     )
   WHERE id=v_player_two AND room_id=v_room;
  UPDATE public.dnd_players
     SET character=jsonb_set(coalesce(character,'{}'::jsonb),'{size}','"Medium"'::jsonb,true)
   WHERE room_id=v_room AND id IN (v_player_one,v_player_two);
  PERFORM set_config('gm_combat.hp_write_authorized','off',true);

  -- Reapprove after all test-only character mutations so binding and Combatant
  -- snapshot revision are identical; a stale approval must block the real RPC.
  UPDATE gm_s02.bindings AS binding
     SET approved_sheet=player.character ||
       jsonb_build_object('s02SkillRanks',coalesce(player.character->'s02SkillRanks','{}'::jsonb))
    FROM public.dnd_players AS player
   WHERE binding.room_id=v_room AND binding.member_id=player.id
     AND binding.member_id IN (v_player_one,v_player_two)
     AND player.room_id=v_room AND player.role='player';

  -- Keep both combatant projections on the same approved S-02 sheet revision.
  UPDATE gm_combat.combatant_states AS state
     SET hit_points=CASE WHEN state.actor_id=v_player_two::text THEN 10 ELSE 0 END,
         maximum_hit_points=CASE WHEN state.actor_id=v_player_two::text THEN 20 ELSE 10 END,
         conditions=CASE WHEN state.actor_id=v_player_two::text THEN '[]'::jsonb
           ELSE jsonb_build_array(jsonb_build_object('condition_id','unconscious')) END,
         source_revision=binding.revision,
         sheet_snapshot=binding.approved_sheet
    FROM gm_s02.bindings AS binding
   WHERE state.room_id=v_room AND state.encounter_id=v_encounter
     AND state.actor_id IN (v_player_one::text,v_player_two::text)
     AND binding.room_id=v_room AND binding.member_id=state.actor_id::uuid
     AND binding.approved_sheet IS NOT NULL
     AND binding.approved_revision=binding.revision;


  -- The Paladin starts 15 ft from the target; range is checked from the server-owned scene.
  INSERT INTO gm_scene.room_scenes(room_id,revision,scene_json,scene_digest,updated_by)
  VALUES (
    v_room,1,
    jsonb_build_object(
      'schemaVersion','1','generatorVersion','1.0.0','type','zindan',
      'seed','paladin-touch-range-fixture','width',24,'height',18,
      'settings',jsonb_build_object('grid',true),
      'meta',jsonb_build_object('combatEncounterId',v_encounter::text),
      'geometry',jsonb_build_object('grid','[]'::jsonb),
      'entities',jsonb_build_array(
        jsonb_build_object('id','paladin-token','kind','pc','x',0,'y',0,'actorId',v_player_two::text),
        jsonb_build_object('id','target-token','kind','pc','x',3,'y',0,'actorId',v_player_one::text)
      )
    ),
    repeat('a',64),v_user_two
  );

  SELECT revision INTO v_sheet_revision
    FROM gm_s02.bindings
   WHERE room_id=v_room AND member_id=v_player_two
     AND approved_sheet IS NOT NULL AND approved_revision=revision;
  SELECT turn_id INTO v_turn_id
    FROM gm_combat.turn_economy
   WHERE encounter_id=v_encounter AND room_id=v_room AND actor_id=v_player_two::text;
  IF v_sheet_revision IS NULL OR v_turn_id IS NULL THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_APPROVED_PALADIN_OR_TURN_MISSING';
  END IF;

  -- A non-Paladin cannot request this feature.
  PERFORM set_config('request.jwt.claim.sub',v_user_one::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  v_caught:=false;
  BEGIN
    PERFORM public.s02_request_gm_lay_on_hands_v1(
      'GME2E16','fixture-invite-16',v_player_one::text,5
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_LAY_ON_HANDS_PALADIN_REQUIRED';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_NON_PALADIN_ACCEPTED'; END IF;

  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);


  -- Lay on Hands is touch range: 15 ft must fail closed before creating a receipt.
  v_caught:=false;
  BEGIN
    PERFORM public.s02_request_gm_lay_on_hands_v1(
      'GME2E16','fixture-invite-16',v_player_one::text,5
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_LAY_ON_HANDS_TARGET_OUT_OF_REACH';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_ACCEPTED_TARGET_OUTSIDE_TOUCH_RANGE'; END IF;

  -- Move the target to one 5-foot square away for the subsequent valid receipt.
  UPDATE gm_scene.room_scenes
     SET revision=revision+1,
         scene_json=jsonb_set(scene_json,'{entities,1,x}','1'::jsonb,true),
         scene_digest=repeat('b',64),updated_at=clock_timestamp()
   WHERE room_id=v_room;

  -- A dead creature is not a valid Lay on Hands target, even at 0 HP.
  UPDATE gm_combat.combatant_states
     SET conditions=jsonb_build_array(jsonb_build_object('condition_id','dead'))
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_one::text;
  v_caught:=false;
  BEGIN
    PERFORM public.s02_request_gm_lay_on_hands_v1(
      'GME2E16','fixture-invite-16',v_player_one::text,5
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_LAY_ON_HANDS_TARGET_DEAD';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_DEAD_TARGET_ACCEPTED'; END IF;
  UPDATE gm_combat.combatant_states
     SET conditions=jsonb_build_array(jsonb_build_object('condition_id','unconscious'))
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_one::text;

  -- Spending the main action blocks a receipt before the resource is touched.
  UPDATE gm_combat.turn_economy SET action_used=true
   WHERE encounter_id=v_encounter AND room_id=v_room AND actor_id=v_player_two::text;
  v_caught:=false;
  BEGIN
    PERFORM public.s02_request_gm_lay_on_hands_v1(
      'GME2E16','fixture-invite-16',v_player_one::text,8
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_LAY_ON_HANDS_ACTION_ALREADY_USED';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_IGNORED_SPENT_ACTION'; END IF;
  UPDATE gm_combat.turn_economy SET action_used=false
   WHERE encounter_id=v_encounter AND room_id=v_room AND actor_id=v_player_two::text;

  -- 2014 Lay on Hands may restore an unconscious 0-HP ally.
  v_request:=public.s02_request_gm_lay_on_hands_v1(
    'GME2E16','fixture-invite-16',v_player_one::text,8
  );
  IF v_request->>'status'<>'ready'
     OR v_request->'result'->>'feature_key'<>'lay_on_hands'
     OR v_request->'result'->>'target_actor_id'<>v_player_one::text
     OR (v_request->'result'->>'points_spent')::integer<>8
     OR (v_request->'result'->>'healing_amount')::integer<>8
     OR v_request->'result'->>'turn_id'<>v_turn_id::text THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_RECEIPT_INVALID: %',v_request;
  END IF;
  v_receipt_id:=(v_request->>'receipt_id')::uuid;

  -- The S-02 request is idempotent: same turn gives the same receipt.
  v_request_duplicate:=public.s02_request_gm_lay_on_hands_v1(
    'GME2E16','fixture-invite-16',v_player_one::text,8
  );
  IF v_request_duplicate->>'receipt_id'<>v_receipt_id::text
     OR v_request_duplicate->'result'->>'points_spent'<>'8' THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_REQUEST_REPLAY_CHANGED_RECEIPT';
  END IF;

  -- Recheck touch range at commit time: moving the target after the S-02 receipt
  -- must block healing and preserve the pool/action until the same receipt is retried in reach.
  UPDATE gm_scene.room_scenes
     SET revision=revision+1,
         scene_json=jsonb_set(scene_json,'{entities,1,x}','3'::jsonb,true),
         scene_digest=repeat('c',64),updated_at=clock_timestamp()
   WHERE room_id=v_room;
  v_apply:=public.gm_v5_apply_s02_lay_on_hands_receipt_v1(
    v_room,v_world,v_campaign,v_encounter,v_revision,
    v_user_two,v_player_two,
    'a1000000-0000-4000-8000-000000000011',
    'a2000000-0000-4000-8000-000000000011',
    'a3000000-0000-4000-8000-000000000011',
    'lay-on-hands-apply:'||v_receipt_id::text,
    'sha256:'||repeat('d',64),
    v_receipt_id
  );
  IF v_apply->>'status'<>'rejected'
     OR v_apply->>'error_code'<>'V5_S02_LAY_ON_HANDS_TARGET_OUT_OF_REACH' THEN
    RAISE EXCEPTION 'V5_LAY_ON_HANDS_COMMIT_DID_NOT_RECHECK_TOUCH_RANGE: %',v_apply;
  END IF;
  UPDATE gm_scene.room_scenes
     SET revision=revision+1,
         scene_json=jsonb_set(scene_json,'{entities,1,x}','1'::jsonb,true),
         scene_digest=repeat('d',64),updated_at=clock_timestamp()
   WHERE room_id=v_room;

  v_apply:=public.gm_v5_apply_s02_lay_on_hands_receipt_v1(
    v_room,v_world,v_campaign,v_encounter,v_revision,
    v_user_two,v_player_two,
    'a1000000-0000-4000-8000-000000000011',
    'a2000000-0000-4000-8000-000000000011',
    'a3000000-0000-4000-8000-000000000011',
    'lay-on-hands-apply:'||v_receipt_id::text,
    'sha256:'||repeat('d',64),
    v_receipt_id
  );
  IF v_apply->>'status'<>'committed'
     OR v_apply->>'feature_key'<>'lay_on_hands'
     OR (v_apply->>'healing_amount')::integer<>8
     OR (v_apply->>'healed_amount')::integer<>8
     OR (v_apply->>'points_remaining')::integer<>7 THEN
    RAISE EXCEPTION 'V5_LAY_ON_HANDS_COMBAT_APPLICATION_FAILED: %',v_apply;
  END IF;

  SELECT hit_points INTO v_hp
    FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_one::text;
  IF v_hp<>8 THEN RAISE EXCEPTION 'V5_LAY_ON_HANDS_TARGET_HP_NOT_HEALED: %',v_hp; END IF;
  IF EXISTS (
    SELECT 1 FROM gm_combat.combatant_states state,
      LATERAL jsonb_array_elements(state.conditions) condition(value)
     WHERE state.room_id=v_room AND state.encounter_id=v_encounter
       AND state.actor_id=v_player_one::text
       AND lower(coalesce(condition.value->>'condition_id',
         condition.value->>'conditionId',condition.value #>> '{}'))='unconscious'
  ) THEN RAISE EXCEPTION 'V5_LAY_ON_HANDS_UNCONSCIOUS_CONDITION_NOT_REMOVED'; END IF;
  IF EXISTS (
    SELECT 1 FROM public.dnd_players player,
      LATERAL jsonb_array_elements(coalesce(player.character->'conditions','[]'::jsonb)) condition(value)
     WHERE player.id=v_player_one
       AND lower(coalesce(condition.value->>'condition_id',
         condition.value->>'conditionId',condition.value #>> '{}'))='unconscious'
  ) THEN RAISE EXCEPTION 'V5_LAY_ON_HANDS_CHARACTER_UNCONSCIOUS_NOT_SYNCED'; END IF;
  IF (SELECT (character->>'hp')::integer FROM public.dnd_players WHERE id=v_player_one)<>v_hp THEN
    RAISE EXCEPTION 'V5_LAY_ON_HANDS_TARGET_CHARACTER_HP_NOT_SYNCED';
  END IF;
  IF (SELECT character->'classResources'->'paladin.lay_on_hands'->>'current'
        FROM public.dnd_players WHERE id=v_player_two) IS DISTINCT FROM '7'
     OR (SELECT character->'classResources'->'paladin.lay_on_hands'->>'max'
        FROM public.dnd_players WHERE id=v_player_two) IS DISTINCT FROM '15' THEN
    RAISE EXCEPTION 'V5_LAY_ON_HANDS_POOL_NOT_CONSUMED';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM gm_combat.turn_economy
     WHERE encounter_id=v_encounter AND room_id=v_room
       AND actor_id=v_player_two::text AND action_used
  ) THEN RAISE EXCEPTION 'V5_LAY_ON_HANDS_ACTION_NOT_CONSUMED'; END IF;

  v_revision:=(SELECT revision FROM gm_combat.encounters WHERE encounter_id=v_encounter);
  v_apply_duplicate:=public.gm_v5_apply_s02_lay_on_hands_receipt_v1(
    v_room,v_world,v_campaign,v_encounter,v_revision,
    v_user_two,v_player_two,
    'a1000000-0000-4000-8000-000000000011',
    'a2000000-0000-4000-8000-000000000011',
    'a3000000-0000-4000-8000-000000000011',
    'lay-on-hands-apply:'||v_receipt_id::text,
    'sha256:'||repeat('d',64),
    v_receipt_id
  );
  IF v_apply_duplicate->>'status'<>'duplicate' THEN
    RAISE EXCEPTION 'V5_LAY_ON_HANDS_APPLY_REPLAY_NOT_DUPLICATE: %',v_apply_duplicate;
  END IF;
  IF (SELECT hit_points FROM gm_combat.combatant_states
       WHERE encounter_id=v_encounter AND actor_id=v_player_one::text)<>v_hp THEN
    RAISE EXCEPTION 'V5_LAY_ON_HANDS_DUPLICATE_HEALED_TWICE';
  END IF;

  v_apply_replay:=public.gm_v5_apply_s02_lay_on_hands_receipt_v1(
    v_room,v_world,v_campaign,v_encounter,v_revision,
    v_user_two,v_player_two,
    'a1000000-0000-4000-8000-000000000012',
    'a2000000-0000-4000-8000-000000000012',
    'a3000000-0000-4000-8000-000000000012',
    'lay-on-hands-replay-new-operation:'||v_receipt_id::text,
    'sha256:'||repeat('e',64),
    v_receipt_id
  );
  IF v_apply_replay->>'status'<>'conflict'
     OR v_apply_replay->>'error_code'<>'V5_S02_LAY_ON_HANDS_RECEIPT_ALREADY_APPLIED' THEN
    RAISE EXCEPTION 'V5_LAY_ON_HANDS_NEW_OPERATION_REPLAY_NOT_REJECTED: %',v_apply_replay;
  END IF;

  UPDATE gm_combat.encounters SET status='ended',updated_at=clock_timestamp()
   WHERE encounter_id=v_encounter AND room_id=v_room;
  SELECT turn_no INTO v_room_turn FROM public.dnd_rooms WHERE id=v_room;

  -- A short rest does not refill the Paladin's pool.
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES
  (v_room,v_room_turn,v_player_one,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','request','id',v_short_rest_id,'kind','short',
      'requesterId',v_player_one::text
    )::text||']]','party'),
  (v_room,v_room_turn,v_player_two,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','approve','requestId',v_short_rest_id,
      'playerId',v_player_two::text
    )::text||']]','party'),
  (v_room,v_room_turn,v_player_two,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','applied','requestId',v_short_rest_id,
      'playerId',v_player_two::text
    )::text||']]','party');
  v_rest:=public.s02_apply_class_feature_rest_v1('GME2E16','fixture-invite-16',v_short_rest_id);
  IF v_rest->>'status'<>'ignored' OR v_rest->>'feature_key'<>'lay_on_hands'
     OR (SELECT character->'classResources'->'paladin.lay_on_hands'->>'current'
          FROM public.dnd_players WHERE id=v_player_two) IS DISTINCT FROM '7' THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_SHORT_REST_WRONGLY_RESET_POOL: %',v_rest;
  END IF;

  -- A long rest refills the pool to Paladin level x 5.
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES
  (v_room,v_room_turn,v_player_one,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','request','id',v_long_rest_id,'kind','long',
      'requesterId',v_player_one::text
    )::text||']]','party'),
  (v_room,v_room_turn,v_player_two,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','approve','requestId',v_long_rest_id,
      'playerId',v_player_two::text
    )::text||']]','party'),
  (v_room,v_room_turn,v_player_two,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','applied','requestId',v_long_rest_id,
      'playerId',v_player_two::text
    )::text||']]','party');
  v_rest:=public.s02_apply_class_feature_rest_v1('GME2E16','fixture-invite-16',v_long_rest_id);
  IF v_rest->>'status'<>'committed'
     OR v_rest->>'feature_key'<>'lay_on_hands'
     OR (v_rest->>'points_remaining')::integer<>15
     OR (SELECT character->'classResources'->'paladin.lay_on_hands'->>'current'
          FROM public.dnd_players WHERE id=v_player_two) IS DISTINCT FROM '15' THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_LONG_REST_RESET_FAILED: %',v_rest;
  END IF;
  PERFORM public.s02_apply_class_feature_rest_v1('GME2E16','fixture-invite-16',v_long_rest_id);
  IF (SELECT character->'classResources'->'paladin.lay_on_hands'->>'current'
       FROM public.dnd_players WHERE id=v_player_two) IS DISTINCT FROM '15' THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_REST_REPLAY_CHANGED_POOL';
  END IF;
END;
$lay_on_hands$;
