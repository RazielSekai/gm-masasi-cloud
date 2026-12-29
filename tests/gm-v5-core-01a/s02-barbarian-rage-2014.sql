-- D&D 5e 2014 Barbarian Rage: S-02 receipt, Combat Owner state, resistance,
-- one-minute/turn lifecycle, long-rest-only resource reset and heavy armour.
DO $barbarian_rage$
DECLARE
  v_room uuid := '16000000-0000-4000-8000-000000000001';
  v_player_one uuid := '16400000-0000-4000-8000-000000000001';
  v_gm uuid := '70000000-0000-4000-8000-000000000001';
  v_player_two uuid := '16400000-0000-4000-8000-000000000002';
  v_user_one uuid := '71000000-0000-4000-8000-000000000001';
  v_user_two uuid := '71000000-0000-4000-8000-000000000002';
  v_world uuid;
  v_campaign uuid;
  v_encounter uuid;
  v_revision bigint;
  v_sheet_revision bigint;
  v_turn_id uuid;
  v_room_turn integer;
  v_roll jsonb;
  v_apply jsonb;
  v_duplicate jsonb;
  v_check jsonb;
  v_resource integer;
  v_hp_before integer;
  v_hp_after integer;
  v_receipt uuid;
  v_end_receipt uuid;
  v_long_rest_id text := 'barbarian-rage-rest-long-001';
BEGIN
  IF to_regprocedure('public.s02_roll_gm_barbarian_rage_v1(text,text,text)') IS NULL
     OR to_regprocedure('public.gm_v5_apply_s02_barbarian_rage_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)') IS NULL
     OR to_regclass('gm_s02.barbarian_rage_receipts') IS NULL THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RAGE_RPC_SURFACE_MISSING';
  END IF;

  SELECT world_id,campaign_id INTO v_world,v_campaign
    FROM gm_runtime.room_scopes WHERE room_id=v_room;
  SELECT encounter_id,revision INTO v_encounter,v_revision
    FROM gm_combat.encounters
   WHERE room_id=v_room ORDER BY created_at DESC LIMIT 1;
  IF v_world IS NULL OR v_campaign IS NULL OR v_encounter IS NULL THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RAGE_FIXTURE_SCOPE_MISSING';
  END IF;

  SELECT revision INTO v_sheet_revision
    FROM gm_s02.bindings
   WHERE room_id=v_room AND member_id=v_player_two
     AND approved_sheet IS NOT NULL AND approved_revision=revision;
  IF v_sheet_revision IS NULL THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RAGE_APPROVED_PLAYER_MISSING';
  END IF;

  -- The previous Second Wind acceptance ends the encounter. Reopen its
  -- synthetic fixture and convert the active player to a level-1 Barbarian.
  UPDATE gm_combat.encounters
     SET status='active',
         initiative_state=jsonb_set(
           coalesce(initiative_state,'{}'::jsonb),
           '{current_actor_id}',to_jsonb(v_player_two::text),true
         ),
         updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter;

  UPDATE gm_combat.turn_economy
     SET turn_id='b1000000-0000-4000-8000-000000000001',
         actor_id=v_player_two::text,
         round_no=2,
         bonus_action_used=false,
         action_used=false,
         reaction_used=false,
         updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter;
  SELECT turn_id INTO v_turn_id FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  IF v_turn_id IS NULL THEN RAISE EXCEPTION 'S02_BARBARIAN_RAGE_TURN_FIXTURE_MISSING'; END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       jsonb_set(
         jsonb_set(coalesce(character,'{}'::jsonb),'{class}','"Barbarian"'::jsonb,true),
         '{level}','1'::jsonb,true
       ),
       '{inventoryState}',jsonb_build_object('items','[]'::jsonb),true
     ),
     character=jsonb_set(coalesce(character,'{}'::jsonb),'{spellcasting}',
       jsonb_build_object('concentration','hex','concentrationStartedAt','before_rage'),true)
   WHERE id=v_player_two AND room_id=v_room AND role='player';
  UPDATE gm_s02.bindings
     SET approved_sheet=jsonb_set(
       jsonb_set(
         jsonb_set(coalesce(approved_sheet,'{}'::jsonb),'{class}','"Barbarian"'::jsonb,true),
         '{level}','1'::jsonb,true
       ),
       '{inventoryState}',jsonb_build_object('items','[]'::jsonb),true
     ),
     approved_sheet=jsonb_set(coalesce(approved_sheet,'{}'::jsonb),'{spellcasting}',
       jsonb_build_object('concentration','hex','concentrationStartedAt','before_rage'),true)
   WHERE room_id=v_room AND member_id=v_player_two AND approved_revision=revision;
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=jsonb_set(
       jsonb_set(
         jsonb_set(coalesce(sheet_snapshot,'{}'::jsonb),'{class}','"Barbarian"'::jsonb,true),
         '{level}','1'::jsonb,true
       ),
       '{inventoryState}',jsonb_build_object('items','[]'::jsonb),true
     ),
     resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb)-'barbarian_rage',
       '{spellcasting}',jsonb_build_object('concentration','hex','concentrationStartedAt','before_rage'),true
     ),
     source_revision=(SELECT revision FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_player_two)
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text;

  SELECT revision INTO v_revision FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter;

  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);

  -- A spent bonus action prevents an S-02 Rage receipt.
  UPDATE gm_combat.turn_economy SET bonus_action_used=true
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  BEGIN
    PERFORM public.s02_roll_gm_barbarian_rage_v1('GME2E16','fixture-invite-16','start');
    RAISE EXCEPTION 'S02_BARBARIAN_RAGE_SPENT_BONUS_ACTION_ACCEPTED';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM<>'S02_BARBARIAN_RAGE_BONUS_ACTION_ALREADY_USED' THEN RAISE; END IF;
  END;
  UPDATE gm_combat.turn_economy SET bonus_action_used=false
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text;

  -- An incapacitated Barbarian cannot enter Rage.
  UPDATE gm_combat.combatant_states
     SET conditions=jsonb_build_array(jsonb_build_object('condition_id','unconscious'))
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  BEGIN
    PERFORM public.s02_roll_gm_barbarian_rage_v1('GME2E16','fixture-invite-16','start');
    RAISE EXCEPTION 'S02_BARBARIAN_RAGE_INCAPACITATED_ACTOR_ACCEPTED';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM<>'S02_BARBARIAN_RAGE_ACTOR_CANNOT_ACT' THEN RAISE; END IF;
  END;
  UPDATE gm_combat.combatant_states SET conditions='[]'::jsonb
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text;

  -- S-02 creates a use pool and authoritative, immutable feature receipt.
  v_roll:=public.s02_roll_gm_barbarian_rage_v1('GME2E16','fixture-invite-16','start');
  IF v_roll->>'status'<>'ready'
     OR v_roll->'result'->>'feature_key'<>'barbarian_rage'
     OR v_roll->'result'->>'action'<>'start'
     OR (v_roll->'result'->>'maximum_uses')::integer<>2
     OR (v_roll->'result'->>'damage_bonus')::integer<>2
     OR v_roll->'result'->>'heavy_armor_worn'<>'false'
     OR v_roll->'result'->>'turn_id'<>v_turn_id::text THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RAGE_START_RECEIPT_INVALID: %',v_roll;
  END IF;
  v_receipt:=(v_roll->>'receipt_id')::uuid;

  -- Combat Owner atomically spends the use, bonus action and activates Rage.
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_apply:=public.gm_v5_apply_s02_barbarian_rage_receipt_v1(
    v_room,v_world,v_campaign,v_encounter,v_revision,
    v_user_two,v_player_two,
    'b2000000-0000-4000-8000-000000000001',
    'b3000000-0000-4000-8000-000000000001',
    'b4000000-0000-4000-8000-000000000001',
    'barbarian-rage-start:'||v_receipt::text,
    'sha256:'||repeat('a',64),
    v_receipt
  );
  IF v_apply->>'status'<>'committed'
     OR v_apply->>'feature_key'<>'barbarian_rage'
     OR v_apply->>'active'<>'true'
     OR v_apply->>'benefits_active'<>'true'
     OR (v_apply->>'uses_remaining')::integer<>1
     OR (v_apply->>'damage_bonus')::integer<>2 THEN
    RAISE EXCEPTION 'V5_BARBARIAN_RAGE_START_NOT_COMMITTED: %',v_apply;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM gm_combat.turn_economy
     WHERE room_id=v_room AND encounter_id=v_encounter
       AND actor_id=v_player_two::text AND turn_id=v_turn_id AND bonus_action_used
  ) THEN RAISE EXCEPTION 'V5_BARBARIAN_RAGE_BONUS_ACTION_NOT_CONSUMED'; END IF;
  IF coalesce((SELECT resource_snapshot #>> '{barbarian_rage,active}'
        FROM gm_combat.combatant_states
       WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text),'false')<>'true' THEN
    RAISE EXCEPTION 'V5_BARBARIAN_RAGE_STATE_NOT_ACTIVE';
  END IF;
  IF (SELECT uses_remaining FROM gm_s02.class_feature_resources
       WHERE room_id=v_room AND member_id=v_player_two AND feature_key='barbarian_rage')<>1 THEN
    RAISE EXCEPTION 'V5_BARBARIAN_RAGE_USE_NOT_CONSUMED';
  END IF;
  IF (SELECT character->'spellcasting'->>'concentration'
        FROM public.dnd_players WHERE id=v_player_two) IS NOT NULL
     OR (SELECT resource_snapshot #>> '{spellcasting,concentration}'
        FROM gm_combat.combatant_states
        WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text) IS NOT NULL THEN
    RAISE EXCEPTION 'V5_BARBARIAN_RAGE_DID_NOT_END_EXISTING_CONCENTRATION';
  END IF;

  -- A Strength saving throw requested by the GM gets two d20s while Rage
  -- benefits are active; the result is still issued by the canonical S-02 core.
  SELECT turn_no INTO v_room_turn FROM public.dnd_rooms WHERE id=v_room;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_turn-1,NULL,'gm',
    '[[ZAR_ISTEGI:'||v_player_two::text||':str:15:kurtarma]]','party');
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  v_check:=public.s02_roll_gm_request('GME2E16','fixture-invite-16','str','check',0);
  IF v_check->'result'->>'mode'<>'advantage'
     OR v_check->'result'->>'rage_strength_advantage'<>'true'
     OR jsonb_array_length(v_check->'result'->'dice')<>2 THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RAGE_STRENGTH_SAVE_ADVANTAGE_FAILED: %',v_check;
  END IF;
  PERFORM set_config('request.jwt.claim.role','service_role',true);


  -- Replaying the same signed owner command cannot consume another use.
  v_revision:=(SELECT revision FROM gm_combat.encounters WHERE encounter_id=v_encounter);
  v_duplicate:=public.gm_v5_apply_s02_barbarian_rage_receipt_v1(
    v_room,v_world,v_campaign,v_encounter,v_revision,
    v_user_two,v_player_two,
    'b2000000-0000-4000-8000-000000000001',
    'b3000000-0000-4000-8000-000000000001',
    'b4000000-0000-4000-8000-000000000001',
    'barbarian-rage-start:'||v_receipt::text,
    'sha256:'||repeat('a',64),
    v_receipt
  );
  IF v_duplicate->>'status'<>'duplicate'
     OR (SELECT uses_remaining FROM gm_s02.class_feature_resources
          WHERE room_id=v_room AND member_id=v_player_two AND feature_key='barbarian_rage')<>1 THEN
    RAISE EXCEPTION 'V5_BARBARIAN_RAGE_REPLAY_NOT_IDEMPOTENT: %',v_duplicate;
  END IF;

  -- Damage resistance is part of the Combat Owner damage resolver. Temporary
  -- HP is zero in this fixture, so 8 slashing damage must remove only 4 HP.
  SELECT hit_points INTO v_hp_before FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  v_revision:=(SELECT revision FROM gm_combat.encounters WHERE encounter_id=v_encounter);
  PERFORM public.gm_v5_apply_combat_effects_v1(
    v_room,v_world,v_campaign,v_encounter,v_revision,v_gm,
    'b5000000-0000-4000-8000-000000000001',
    'b6000000-0000-4000-8000-000000000001',
    'b7000000-0000-4000-8000-000000000001',
    'barbarian-rage-resistance:'||v_receipt::text,
    'sha256:'||repeat('b',64),
    jsonb_build_array(jsonb_build_object(
      'type','damage','target_actor_id',v_player_two::text,
      'amount',8,'damage_type','slashing','magical',false
    ))
  );
  SELECT hit_points INTO v_hp_after FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  IF v_hp_after<>v_hp_before-4 THEN
    RAISE EXCEPTION 'V5_BARBARIAN_RAGE_SLASHING_RESISTANCE_FAILED: before=% after=%',v_hp_before,v_hp_after;
  END IF;

  -- A new turn permits the player to end Rage as a bonus action.
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(
       coalesce(initiative_state,'{}'::jsonb),
       '{current_actor_id}',to_jsonb(v_player_two::text),true
     ),
     revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter;
  UPDATE gm_combat.turn_economy
     SET turn_id='b1000000-0000-4000-8000-000000000002',
         round_no=round_no+1,
         bonus_action_used=false,
         actor_id=v_player_two::text,
         updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter;
  SELECT turn_id INTO v_turn_id FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  v_revision:=(SELECT revision FROM gm_combat.encounters WHERE encounter_id=v_encounter);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  v_roll:=public.s02_roll_gm_barbarian_rage_v1('GME2E16','fixture-invite-16','end');
  IF v_roll->>'status'<>'ready' OR v_roll->'result'->>'action'<>'end' THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RAGE_END_RECEIPT_INVALID: %',v_roll;
  END IF;
  v_end_receipt:=(v_roll->>'receipt_id')::uuid;
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_apply:=public.gm_v5_apply_s02_barbarian_rage_receipt_v1(
    v_room,v_world,v_campaign,v_encounter,v_revision,
    v_user_two,v_player_two,
    'b2000000-0000-4000-8000-000000000002',
    'b3000000-0000-4000-8000-000000000002',
    'b4000000-0000-4000-8000-000000000002',
    'barbarian-rage-end:'||v_end_receipt::text,
    'sha256:'||repeat('c',64),
    v_end_receipt
  );
  IF v_apply->>'status'<>'committed' OR v_apply->>'active'<>'false' THEN
    RAISE EXCEPTION 'V5_BARBARIAN_RAGE_EARLY_END_FAILED: %',v_apply;
  END IF;

  -- A second turn activates Rage while wearing heavy armor. Activation still
  -- consumes a use and bonus action, but Strength advantage/damage/resistance
  -- are suppressed by the 2014 heavy-armor exception.
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(
       coalesce(initiative_state,'{}'::jsonb),
       '{current_actor_id}',to_jsonb(v_player_two::text),true
     ),
     revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter;
  UPDATE gm_combat.turn_economy
     SET turn_id='b1000000-0000-4000-8000-000000000003',
         round_no=round_no+1,bonus_action_used=false,actor_id=v_player_two::text,
         updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter;
  UPDATE public.dnd_players
     SET character=jsonb_set(coalesce(character,'{}'::jsonb),'{inventoryState}',
       jsonb_build_object('items',jsonb_build_array(jsonb_build_object(
         'equippedSlot','armor','snapshot',jsonb_build_object('armorType','heavy')
       ))),true)
   WHERE id=v_player_two AND room_id=v_room AND role='player';
  UPDATE gm_s02.bindings
     SET approved_sheet=jsonb_set(coalesce(approved_sheet,'{}'::jsonb),'{inventoryState}',
       jsonb_build_object('items',jsonb_build_array(jsonb_build_object(
         'equippedSlot','armor','snapshot',jsonb_build_object('armorType','heavy')
       ))),true)
   WHERE room_id=v_room AND member_id=v_player_two AND approved_revision=revision;
  SELECT revision INTO v_sheet_revision FROM gm_s02.bindings
   WHERE room_id=v_room AND member_id=v_player_two;
  UPDATE gm_combat.combatant_states
     SET source_revision=v_sheet_revision,
         sheet_snapshot=jsonb_set(coalesce(sheet_snapshot,'{}'::jsonb),'{inventoryState}',
           jsonb_build_object('items',jsonb_build_array(jsonb_build_object(
             'equippedSlot','armor','snapshot',jsonb_build_object('armorType','heavy')
           ))),true),
         updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  UPDATE gm_s02.class_feature_resources
     SET source_revision=v_sheet_revision
   WHERE room_id=v_room AND member_id=v_player_two AND feature_key='barbarian_rage';
  v_revision:=(SELECT revision FROM gm_combat.encounters WHERE room_id=v_room AND encounter_id=v_encounter);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  v_roll:=public.s02_roll_gm_barbarian_rage_v1('GME2E16','fixture-invite-16','start');
  IF v_roll->>'status'<>'ready'
     OR v_roll->'result'->>'heavy_armor_worn'<>'true' THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RAGE_HEAVY_ARMOR_START_FAILED: %',v_roll;
  END IF;
  v_receipt:=(v_roll->>'receipt_id')::uuid;
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_revision:=(SELECT revision FROM gm_combat.encounters WHERE room_id=v_room AND encounter_id=v_encounter);
  v_apply:=public.gm_v5_apply_s02_barbarian_rage_receipt_v1(
    v_room,v_world,v_campaign,v_encounter,v_revision,
    v_user_two,v_player_two,
    'b2000000-0000-4000-8000-000000000003',
    'b3000000-0000-4000-8000-000000000003',
    'b4000000-0000-4000-8000-000000000003',
    'barbarian-rage-heavy:'||v_receipt::text,
    'sha256:'||repeat('d',64),
    v_receipt
  );
  IF v_apply->>'status'<>'committed'
     OR v_apply->>'active'<>'true'
     OR v_apply->>'benefits_active'<>'false'
     OR (v_apply->>'damage_bonus')::integer<>0
     OR (v_apply->>'uses_remaining')::integer<>0 THEN
    RAISE EXCEPTION 'V5_BARBARIAN_RAGE_HEAVY_ARMOR_BENEFITS_NOT_SUPPRESSED: %',v_apply;
  END IF;
  SELECT turn_no INTO v_room_turn FROM public.dnd_rooms WHERE id=v_room;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_turn-1,NULL,'gm',
    '[[ZAR_ISTEGI:'||v_player_two::text||':str:15:kurtarma]]','party');
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  v_check:=public.s02_roll_gm_request('GME2E16','fixture-invite-16','str','check',0);
  IF v_check->'result'->>'mode'<>'normal'
     OR v_check->'result'->>'rage_strength_advantage'<>'false'
     OR jsonb_array_length(v_check->'result'->'dice')<>1 THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RAGE_HEAVY_ARMOR_STRENGTH_ADVANTAGE_NOT_SUPPRESSED: %',v_check;
  END IF;
  PERFORM set_config('request.jwt.claim.role','service_role',true);

  -- Long rest is the only reset. Re-activate the player only to complete
  -- the signed campaign rest request after this synthetic combat test.
  UPDATE gm_combat.encounters SET status='ended',updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter;
  UPDATE gm_s02.class_feature_resources SET uses_remaining=0
   WHERE room_id=v_room AND member_id=v_player_two AND feature_key='barbarian_rage';
  SELECT turn_no INTO v_room_turn FROM public.dnd_rooms WHERE id=v_room;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES
  (v_room,v_room_turn,v_player_two,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','request','id',v_long_rest_id,'kind','long',
      'requesterId',v_player_two::text
    )::text||']]','party'),
  (v_room,v_room_turn,v_player_one,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','approve','requestId',v_long_rest_id,
      'playerId',v_player_one::text
    )::text||']]','party'),
  (v_room,v_room_turn,v_player_two,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','applied','requestId',v_long_rest_id,
      'playerId',v_player_two::text
    )::text||']]','party');
  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  v_roll:=public.s02_apply_class_feature_rest_v1('GME2E16','fixture-invite-16',v_long_rest_id);
  IF v_roll->>'status'<>'committed'
     OR v_roll->>'feature_key'<>'barbarian_rage'
     OR (SELECT uses_remaining FROM gm_s02.class_feature_resources
          WHERE room_id=v_room AND member_id=v_player_two AND feature_key='barbarian_rage')<>2 THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RAGE_LONG_REST_RESET_FAILED: %',v_roll;
  END IF;
END;
$barbarian_rage$;
