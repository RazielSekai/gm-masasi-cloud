-- D&D 5e 2014 Fighter Indomitable concentration-save choice acceptance.
-- Uses the disposable CORE-01A fixture only; the entire test is rolled back.
BEGIN;
DO $fighter_indomitable_concentration$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_player public.dnd_players%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_state gm_combat.combatant_states%ROWTYPE;
  v_character jsonb;
  v_sheet jsonb;
  v_spellcasting jsonb;
  v_result jsonb;
  v_decision jsonb;
  v_replay jsonb;
  v_new_key_replay jsonb;
  v_pending gm_combat.pending_concentration_saves%ROWTYPE;
  v_room_id uuid:='16000000-0000-4000-8000-000000000001';
  v_member uuid:='16400000-0000-4000-8000-000000000002';
  v_user uuid:='71000000-0000-4000-8000-000000000002';
  v_gm uuid:='70000000-0000-4000-8000-000000000001';
  v_world uuid;
  v_campaign uuid;
  v_display_name text;
  v_revision bigint;
  v_event_id uuid;
  v_session_id uuid;
  v_save_id uuid;
  v_request_id uuid:='6d000000-0000-4000-8000-000000000001';
  v_uses integer;
  v_pass_request_id uuid:='6d000000-0000-4000-8000-000000000002';
  v_second_session_id uuid;
  v_second_save_id uuid;
BEGIN
  SELECT * INTO v_room FROM public.dnd_rooms WHERE id=v_room_id;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_ROOM_MISSING'; END IF;
  IF NOT has_function_privilege('authenticated',
       'public.s02_fighter_indomitable_concentration_decide_v1(text,text,uuid,uuid,boolean)','EXECUTE')
     OR has_function_privilege('anon',
       'public.s02_fighter_indomitable_concentration_decide_v1(text,text,uuid,uuid,boolean)','EXECUTE')
     OR has_function_privilege('service_role',
       'public.s02_fighter_indomitable_concentration_decide_v1(text,text,uuid,uuid,boolean)','EXECUTE')
     OR NOT has_function_privilege('authenticated',
       'public.s02_get_pending_concentration_saves_v1(text,text)','EXECUTE')
     OR has_function_privilege('anon',
       'public.s02_get_pending_concentration_saves_v1(text,text)','EXECUTE')
     OR has_function_privilege('service_role',
       'public.s02_get_pending_concentration_saves_v1(text,text)','EXECUTE')
     OR NOT (SELECT relrowsecurity FROM pg_class WHERE oid=
       'gm_s02.fighter_indomitable_concentration_receipts_2014'::regclass)
     OR has_table_privilege('authenticated','gm_s02.fighter_indomitable_concentration_receipts_2014','SELECT')
     OR has_table_privilege('anon','gm_s02.fighter_indomitable_concentration_receipts_2014','SELECT')
     OR has_table_privilege('service_role','gm_s02.fighter_indomitable_concentration_receipts_2014','SELECT') THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_ACL_INVALID';
  END IF;
  PERFORM set_config('request.jwt.claim.sub',v_user::text,true);

  -- This acceptance owns its disposable encounter. Earlier CORE-01A tests may
  -- end/replace active encounters in the shared room; never depend on their
  -- ordering or on a prior test's transient combatant state.
  SELECT * INTO v_player FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player' FOR UPDATE;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  SELECT world_id,campaign_id INTO v_world,v_campaign
    FROM gm_runtime.room_scopes WHERE room_id=v_room.id;
  SELECT display_name INTO v_display_name FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF v_player.id IS NULL OR v_binding.member_id IS NULL
     OR v_world IS NULL OR v_campaign IS NULL OR v_display_name IS NULL
     OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RAISE EXCEPTION
      'FIGHTER_INDOMITABLE_CONCENTRATION_MEMBER_FIXTURE_MISSING player=% binding=% world=% campaign=% display=%',
      v_player.id,v_binding.member_id,v_world,v_campaign,v_display_name;
  END IF;

  UPDATE gm_combat.encounters
     SET status='ended',updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND status IN ('collecting_initiative','active','paused');

  INSERT INTO gm_combat.encounters(
    encounter_id,room_id,world_id,campaign_id,status,revision,
    roster_snapshot,created_by,initiative_state
  ) VALUES (
    gen_random_uuid(),v_room.id,v_world,v_campaign,'active',1,
    jsonb_build_object('players',jsonb_build_array(
      jsonb_build_object('actor_id',v_member::text)),'npcs','[]'::jsonb),
    v_gm,
    jsonb_build_object(
      'status','active','round',1,'turn_index',0,
      'current_actor_id',v_member::text,
      'order',jsonb_build_array(jsonb_build_object(
        'actor_id',v_member::text,'actor_type','player',
        'display_name',v_display_name,'initiative_roll',12,
        'initiative_modifier',0,'initiative_total',12
      ))
    )
  ) RETURNING * INTO v_encounter;

  INSERT INTO gm_combat.combatant_states(
    room_id,encounter_id,actor_id,actor_type,display_name,
    hit_points,maximum_hit_points,temporary_hit_points,armor_class,
    ability_scores,conditions,source_revision,state_revision,
    sheet_snapshot,resource_snapshot
  ) VALUES (
    v_room.id,v_encounter.encounter_id,v_member::text,'player',v_display_name,
    1000,1000,0,16,v_player.character->'abilityScores','[]'::jsonb,
    v_binding.revision,1,v_binding.approved_sheet,
    jsonb_build_object('spellcasting','{}'::jsonb,
      'inventoryState',v_player.character->'inventoryState')
  ) RETURNING * INTO v_state;
  IF NOT EXISTS (SELECT 1 FROM gm_combat.spell_catalog_v1
    WHERE spell_id='dancing_lights' AND status='verified' AND concentration=true) THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_SPELL_NOT_VERIFIED';
  END IF;

  -- A level-13 Fighter with Yılmaz kullanımı and very low Constitution guarantees the DC-499 save fails.
  v_spellcasting:=coalesce(v_player.character->'spellcasting','{}'::jsonb)
    ||jsonb_build_object('concentration','dancing_lights',
      'concentrationStartedAt',clock_timestamp()::text,
      'concentrationDurationMultiplier',1);
  v_character:=v_player.character||jsonb_build_object(
    'class','Fighter','level',13,
    'classLevels',jsonb_build_array(jsonb_build_object('class','Fighter','level',13)),
    'abilityScores',coalesce(v_player.character->'abilityScores','{}'::jsonb)||
      jsonb_build_object('str',10,'dex',10,'con',3,'int',10,'wis',10,'cha',10),
    'classResources',coalesce(v_player.character->'classResources','{}'::jsonb)||
      jsonb_build_object('fighter.indomitable',jsonb_build_object(
        'max',2,'current',2,'recharge','long_rest')),
    'featChoices','[]'::jsonb
  )||jsonb_build_object('spellcasting',v_spellcasting);
  UPDATE public.dnd_players SET character=v_character
   WHERE id=v_member AND room_id=v_room.id RETURNING * INTO v_player;

  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  v_sheet:=v_player.character||jsonb_build_object(
    's02SkillRanks',coalesce(v_binding.approved_sheet->'s02SkillRanks','{}'::jsonb));
  UPDATE gm_s02.bindings SET approved_sheet=v_sheet,approved_revision=revision
   WHERE room_id=v_room.id AND member_id=v_member RETURNING * INTO v_binding;
  INSERT INTO gm_s02.class_feature_resources(
    room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,source_revision
  ) VALUES(v_room.id,v_member,'fighter_indomitable',2,2,'long_rest',v_binding.revision)
  ON CONFLICT(room_id,member_id,feature_key) DO UPDATE SET
    maximum_uses=2,uses_remaining=2,reset_kind='long_rest',
    source_revision=EXCLUDED.source_revision,updated_at=clock_timestamp();
  UPDATE gm_combat.combatant_states SET
    sheet_snapshot=v_sheet,source_revision=v_binding.revision,
    conditions='[]'::jsonb,hit_points=1000,maximum_hit_points=1000
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  -- Begin the concentration spell through the real lifecycle event bridge.
  UPDATE gm_combat.encounters SET revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
   RETURNING revision INTO v_revision;
  v_event_id:=gen_random_uuid();
  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES(
    v_event_id,gen_random_uuid(),gen_random_uuid(),v_encounter.encounter_id,
    v_encounter.world_id,v_encounter.campaign_id,v_room.id,v_revision,1,
    'combat.spell.cast',
    jsonb_build_object('caster_member_id',v_member,'spell_id','dancing_lights',
      'concentration',true,'concentration_now','dancing_lights'),
    'room'
  );
  SELECT concentration_id INTO v_session_id FROM gm_combat.concentration_sessions
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND caster_member_id=v_member AND spell_id='dancing_lights' AND status='active'
   ORDER BY started_at DESC LIMIT 1;
  IF v_session_id IS NULL THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_SESSION_NOT_STARTED'; END IF;

  -- Damage >= 999 creates a DC-499 concentration save; first roll must fail.
  UPDATE gm_combat.encounters SET revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
   RETURNING revision INTO v_revision;
  v_event_id:=gen_random_uuid();
  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES(
    v_event_id,gen_random_uuid(),gen_random_uuid(),v_encounter.encounter_id,
    v_encounter.world_id,v_encounter.campaign_id,v_room.id,v_revision,1,
    'combat.damage.applied',
    jsonb_build_object('effect',jsonb_build_object(
      'target_actor_id',v_member::text,'final_damage',999,'amount',999,'damage_type','fire')),
    'room'
  );
  SELECT save_id INTO v_save_id FROM gm_combat.pending_concentration_saves
   WHERE source_event_id=v_event_id AND caster_member_id=v_member;
  IF v_save_id IS NULL THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_SAVE_NOT_QUEUED'; END IF;
  IF (SELECT save_dc FROM gm_combat.pending_concentration_saves WHERE save_id=v_save_id)<>499 THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_SAVE_DC_INVALID';
  END IF;

  v_result:=public.s02_roll_concentration_save_v1(v_room.room_code,v_room.invite_key,v_save_id);
  IF v_result->>'status'<>'reroll_available'
     OR coalesce((v_result->>'success')::boolean,true)
     OR v_result->>'fighter_indomitable_reroll_available'<>'true'
     OR v_result->>'roll_kind'<>'concentration_save'
     OR jsonb_array_length(v_result->'dice')<>1 THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_REROLL_NOT_OFFERED: %',v_result;
  END IF;
  IF coalesce((SELECT character->'spellcasting'->>'concentration'
      FROM public.dnd_players WHERE id=v_member AND room_id=v_room.id),'')
       IS DISTINCT FROM 'dancing_lights'
     OR NOT EXISTS(SELECT 1 FROM gm_combat.concentration_sessions
       WHERE concentration_id=v_session_id AND status='active') THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_ENDED_BEFORE_DECISION';
  END IF;
  SELECT * INTO v_pending FROM gm_combat.pending_concentration_saves WHERE save_id=v_save_id;
  RAISE NOTICE 'YILMAZ_CONCENTRATION_PENDING_DIAGNOSTIC status=% resolved_at=% receipt_id=% result=%',
    v_pending.status,v_pending.resolved_at,v_pending.receipt_id,v_pending.result;
  IF v_pending.status<>'reroll_available' OR v_pending.resolved_at IS NOT NULL THEN
    RAISE EXCEPTION
      'FIGHTER_INDOMITABLE_CONCENTRATION_PENDING_STATE_INVALID status=% resolved_at=% result=%',
      v_pending.status,v_pending.resolved_at,v_pending.result;
  END IF;

  -- The actual reroll is also guaranteed to fail against DC 499; it still costs exactly 1 Yılmaz kullanımı.
  v_decision:=public.s02_fighter_indomitable_concentration_decide_v1(
    v_room.room_code,v_room.invite_key,v_save_id,v_request_id,true
  );
  IF v_decision->>'status'<>'resolved'
     OR v_decision->>'fighter_indomitable_decision'<>'rerolled'
     OR v_decision->>'uses_spent'<>'1'
     OR v_decision->>'uses_remaining'<>'1'
     OR v_decision->>'success'<>'false'
     OR v_decision->>'concentration_now'<>''
     OR v_decision->'fighter_indomitable'->>'second_roll_is_final'<>'true' THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_REROLL_RESULT_INVALID: %',v_decision;
  END IF;
  SELECT uses_remaining INTO v_uses FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable';
  IF v_uses<>1 THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_USE_NOT_SPENT_ONCE: %',v_uses; END IF;
  IF coalesce((SELECT character->'spellcasting'->>'concentration'
      FROM public.dnd_players WHERE id=v_member AND room_id=v_room.id),'')<>'' THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_FAILED_REROLL_DID_NOT_BREAK';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM gm_combat.concentration_sessions
    WHERE concentration_id=v_session_id AND status='broken'
      AND end_reason='concentration_save_failed') THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_SESSION_NOT_BROKEN_AFTER_FAILED_REROLL';
  END IF;
  v_replay:=public.s02_fighter_indomitable_concentration_decide_v1(
    v_room.room_code,v_room.invite_key,v_save_id,v_request_id,true
  );
  v_new_key_replay:=public.s02_fighter_indomitable_concentration_decide_v1(
    v_room.room_code,v_room.invite_key,v_save_id,
    '6d000000-0000-4000-8000-000000000003'::uuid,false
  );
  IF v_replay->>'idempotent_replay'<>'true'
     OR v_new_key_replay->>'idempotent_replay'<>'true' THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_REROLL_NOT_IDEMPOTENT: %, %',v_replay,v_new_key_replay;
  END IF;
  SELECT uses_remaining INTO v_uses FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable';
  IF v_uses<>1 THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_REPLAY_SPENT_USE: %',v_uses; END IF;

  -- A second save tests declining the feature: the same failed save is accepted,
  -- concentration breaks, and Yılmaz kullanım havuzu değişmeden kalır.
  SELECT * INTO v_player FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player' FOR UPDATE;
  v_spellcasting:=coalesce(v_player.character->'spellcasting','{}'::jsonb)
    ||jsonb_build_object('concentration','dancing_lights',
      'concentrationStartedAt',clock_timestamp()::text,
      'concentrationDurationMultiplier',1);
  v_character:=v_player.character||jsonb_build_object('spellcasting',v_spellcasting);
  UPDATE public.dnd_players SET character=v_character
   WHERE id=v_member AND room_id=v_room.id RETURNING * INTO v_player;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  v_sheet:=v_player.character||jsonb_build_object(
    's02SkillRanks',coalesce(v_binding.approved_sheet->'s02SkillRanks','{}'::jsonb));
  UPDATE gm_s02.bindings SET approved_sheet=v_sheet,approved_revision=revision
   WHERE room_id=v_room.id AND member_id=v_member RETURNING * INTO v_binding;
  UPDATE gm_combat.combatant_states SET sheet_snapshot=v_sheet,source_revision=v_binding.revision,
    conditions='[]'::jsonb,hit_points=1000,maximum_hit_points=1000
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id AND actor_id=v_member::text;

  UPDATE gm_combat.encounters SET revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
   RETURNING revision INTO v_revision;
  v_event_id:=gen_random_uuid();
  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES(
    v_event_id,gen_random_uuid(),gen_random_uuid(),v_encounter.encounter_id,
    v_encounter.world_id,v_encounter.campaign_id,v_room.id,v_revision,1,
    'combat.spell.cast',
    jsonb_build_object('caster_member_id',v_member,'spell_id','dancing_lights',
      'concentration',true,'concentration_now','dancing_lights'),
    'room'
  );
  SELECT concentration_id INTO v_second_session_id FROM gm_combat.concentration_sessions
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND caster_member_id=v_member AND spell_id='dancing_lights' AND status='active'
   ORDER BY started_at DESC LIMIT 1;
  IF v_second_session_id IS NULL THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_SECOND_SESSION_MISSING'; END IF;

  UPDATE gm_combat.encounters SET revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
   RETURNING revision INTO v_revision;
  v_event_id:=gen_random_uuid();
  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES(
    v_event_id,gen_random_uuid(),gen_random_uuid(),v_encounter.encounter_id,
    v_encounter.world_id,v_encounter.campaign_id,v_room.id,v_revision,1,
    'combat.damage.applied',
    jsonb_build_object('effect',jsonb_build_object(
      'target_actor_id',v_member::text,'final_damage',999,'amount',999,'damage_type','fire')),
    'room'
  );
  SELECT save_id INTO v_second_save_id FROM gm_combat.pending_concentration_saves
   WHERE source_event_id=v_event_id AND caster_member_id=v_member;
  IF v_second_save_id IS NULL THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_SECOND_SAVE_MISSING'; END IF;
  v_result:=public.s02_roll_concentration_save_v1(v_room.room_code,v_room.invite_key,v_second_save_id);
  IF v_result->>'status'<>'reroll_available' THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_SECOND_CHOICE_MISSING: %',v_result;
  END IF;
  v_decision:=public.s02_fighter_indomitable_concentration_decide_v1(
    v_room.room_code,v_room.invite_key,v_second_save_id,v_pass_request_id,false
  );
  IF v_decision->>'status'<>'resolved'
     OR v_decision->>'fighter_indomitable_decision'<>'accepted_failure'
     OR v_decision->>'uses_spent'<>'0'
     OR v_decision->>'success'<>'false' THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_DECLINE_RESULT_INVALID: %',v_decision;
  END IF;
  SELECT uses_remaining INTO v_uses FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable';
  IF v_uses<>1 THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_DECLINE_SPENT_USE: %',v_uses; END IF;
  IF NOT EXISTS(SELECT 1 FROM gm_combat.concentration_sessions
    WHERE concentration_id=v_second_session_id AND status='broken') THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_DECLINE_DID_NOT_BREAK_SESSION';
  END IF;
END;
$fighter_indomitable_concentration$;
ROLLBACK;
