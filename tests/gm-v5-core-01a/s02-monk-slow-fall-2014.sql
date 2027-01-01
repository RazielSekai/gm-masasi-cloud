-- D&D 5e 2014 Monk Slow Fall acceptance:
-- explicit GM fall context, held HP damage, 5 x Monk level reduction,
-- defender-owned reaction, no Ki spend, pass path and idempotent replay.
BEGIN;
DO $slow_fall$
DECLARE
  v_room uuid:='16000000-0000-4000-8000-000000000001';
  v_pc_one uuid:='16400000-0000-4000-8000-000000000001';
  v_pc_two uuid:='16400000-0000-4000-8000-000000000002';
  v_user_one uuid:='71000000-0000-4000-8000-000000000001';
  v_user_two uuid:='71000000-0000-4000-8000-000000000002';
  v_goblin text:='npc:goblin-scout';
  v_room_row public.dnd_rooms%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_character jsonb;
  v_sheet_revision bigint;
  v_window_id uuid;
  v_pending jsonb;
  v_apply jsonb;
  v_duplicate jsonb;
  v_hp_before integer;
  v_hp_after integer;
  v_ki_before integer;
  v_reaction_available boolean;
  v_old_role text;
  v_caught boolean;
BEGIN
  IF to_regclass('gm_combat.slow_fall_windows_2014') IS NULL
     OR to_regprocedure('public.s02_get_pending_slow_fall_2014(text,text)') IS NULL
     OR to_regprocedure('public.s02_resolve_slow_fall_2014(text,text,uuid,text)') IS NULL THEN
    RAISE EXCEPTION 'S02_MONK_SLOW_FALL_SCHEMA_MISSING';
  END IF;
  IF has_function_privilege('anon',
       'public.s02_resolve_slow_fall_2014(text,text,uuid,text)','EXECUTE')
     OR has_function_privilege('service_role',
       'public.s02_resolve_slow_fall_2014(text,text,uuid,text)','EXECUTE')
     OR NOT has_function_privilege('authenticated',
       'public.s02_resolve_slow_fall_2014(text,text,uuid,text)','EXECUTE')
     OR has_table_privilege('authenticated','gm_combat.slow_fall_windows_2014','SELECT') THEN
    RAISE EXCEPTION 'S02_MONK_SLOW_FALL_ACL_INVALID';
  END IF;

  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND status='active'
   ORDER BY updated_at DESC,created_at DESC,encounter_id LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MONK_SLOW_FALL_ENCOUNTER_FIXTURE_MISSING'; END IF;
  INSERT INTO auth.users(id) VALUES(v_user_one),(v_user_two) ON CONFLICT(id) DO NOTHING;

  SELECT character INTO v_character FROM public.dnd_players
   WHERE id=v_pc_two AND room_id=v_room AND role='player' FOR UPDATE;
  IF v_character IS NULL THEN RAISE EXCEPTION 'S02_MONK_SLOW_FALL_PLAYER_MISSING'; END IF;
  v_character:=v_character||jsonb_build_object(
    'class','Monk','level',4,'race','Halfling','size','Small',
    'hp',20,'maxHp',20,'tempHp',0,'speed',35,
    'abilityScores',jsonb_build_object('str',10,'dex',16,'con',14,'int',10,'wis',16,'cha',10),
    'inventoryState',jsonb_build_object('items','[]'::jsonb),
    'classResources',coalesce(v_character->'classResources','{}'::jsonb)
      ||jsonb_build_object('monk.ki',jsonb_build_object('max',4,'current',4,'recharge','short_or_long_rest')),
    'conditions','[]'::jsonb
  );
  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  UPDATE public.dnd_players SET character=v_character
   WHERE id=v_pc_two AND room_id=v_room AND role='player';
  PERFORM set_config('gm_combat.hp_write_authorized','off',true);

  UPDATE gm_s02.bindings
     SET revision=revision+1,approved_revision=revision+1,approved_sheet=v_character
   WHERE room_id=v_room AND member_id=v_pc_two AND user_id=v_user_two
   RETURNING revision INTO v_sheet_revision;
  IF v_sheet_revision IS NULL THEN RAISE EXCEPTION 'S02_MONK_SLOW_FALL_BINDING_MISSING'; END IF;

  UPDATE gm_combat.combatant_states
     SET hit_points=20,maximum_hit_points=20,temporary_hit_points=0,
         source_revision=v_sheet_revision,sheet_snapshot=v_character,
         ability_scores=v_character->'abilityScores',conditions='[]'::jsonb,
         resource_snapshot=coalesce(resource_snapshot,'{}'::jsonb)
           ||jsonb_build_object('monk_ki',jsonb_build_object('current',4,'maximum',4,
             'recharge','short_or_long_rest')),
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_pc_two::text AND actor_type='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MONK_SLOW_FALL_COMBATANT_MISSING'; END IF;

  DELETE FROM gm_s02.class_feature_resources
   WHERE room_id=v_room AND member_id=v_pc_two AND feature_key='monk_ki';
  INSERT INTO gm_s02.class_feature_resources(
    room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,source_revision
  ) VALUES(v_room,v_pc_two,'monk_ki',4,4,'short_or_long_rest',v_sheet_revision);

  INSERT INTO gm_combat.combatant_reaction_states(
    room_id,encounter_id,actor_id,actor_type,reaction_available
  ) VALUES(v_room,v_encounter.encounter_id,v_pc_two::text,'player',true)
  ON CONFLICT(encounter_id,actor_id) DO UPDATE
    SET reaction_available=true,last_spent_at=NULL,
        revision=gm_combat.combatant_reaction_states.revision+1,updated_at=clock_timestamp();

  v_hp_before:=(SELECT hit_points FROM gm_combat.combatant_states
    WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text);
  v_ki_before:=(SELECT uses_remaining FROM gm_s02.class_feature_resources
    WHERE room_id=v_room AND member_id=v_pc_two AND feature_key='monk_ki');

  -- Explicit 50-foot fall with 25 rolled bludgeoning damage. The server holds
  -- this damage while the Monk decides whether to spend the reaction.
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_apply:=public.gm_v5_apply_combat_effects_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_encounter.created_by,
    'e5900000-0000-4000-8000-000000000001',
    'e5900000-0000-4000-8000-000000000002',
    'e5900000-0000-4000-8000-000000000003',
    'slow-fall-use-source-001','sha256:'||repeat('a',64),
    jsonb_build_array(jsonb_build_object(
      'type','damage','target_actor_id',v_pc_two::text,'source_actor_id',v_goblin,
      'amount',25,'damage_type','bludgeoning',
      'fall_context',jsonb_build_object('kind','fall_damage','fall_distance_ft',50)
    ))
  );
  IF v_apply->>'status'<>'pending_reaction'
     OR v_apply->>'feature_key'<>'slow_fall'
     OR v_apply->>'target_actor_id'<>v_pc_two::text
     OR (v_apply->>'damage_held')::integer<>25
     OR (v_apply->>'maximum_reduction')::integer<>20 THEN
    RAISE EXCEPTION 'S02_MONK_SLOW_FALL_DAMAGE_NOT_HELD: %',v_apply;
  END IF;
  IF (SELECT hit_points FROM gm_combat.combatant_states
       WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text)<>v_hp_before THEN
    RAISE EXCEPTION 'S02_MONK_SLOW_FALL_HP_CHANGED_BEFORE_DECISION';
  END IF;

  -- Replaying the original GM command returns the same pending window and does
  -- not create a second window or apply damage.
  v_duplicate:=public.gm_v5_apply_combat_effects_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_encounter.created_by,
    'e5900000-0000-4000-8000-000000000001',
    'e5900000-0000-4000-8000-000000000002',
    'e5900000-0000-4000-8000-000000000003',
    'slow-fall-use-source-001','sha256:'||repeat('a',64),
    jsonb_build_array(jsonb_build_object(
      'type','damage','target_actor_id',v_pc_two::text,'source_actor_id',v_goblin,
      'amount',25,'damage_type','bludgeoning',
      'fall_context',jsonb_build_object('kind','fall_damage','fall_distance_ft',50)
    ))
  );
  IF v_duplicate->>'status'<>'pending_reaction'
     OR (SELECT count(*) FROM gm_combat.slow_fall_windows_2014
          WHERE room_id=v_room AND source_idempotency_key='slow-fall-use-source-001')<>1 THEN
    RAISE EXCEPTION 'S02_MONK_SLOW_FALL_SOURCE_REPLAY_INVALID: %',v_duplicate;
  END IF;

  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  v_pending:=public.s02_get_pending_slow_fall_2014('GME2E16','fixture-invite-16');
  IF v_pending->>'status'<>'pending'
     OR (v_pending->>'incoming_damage')::integer<>25
     OR (v_pending->>'fall_distance_ft')::integer<>50
     OR (v_pending->>'maximum_reduction')::integer<>20 THEN
    RAISE EXCEPTION 'S02_MONK_SLOW_FALL_PLAYER_WINDOW_INVALID: %',v_pending;
  END IF;
  v_window_id:=(v_pending->>'window_id')::uuid;

  -- NULL must never be interpreted as an implicit "pass" decision.
  v_caught:=false;
  BEGIN
    PERFORM public.s02_resolve_slow_fall_2014(
      'GME2E16','fixture-invite-16',v_window_id,NULL
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_SLOW_FALL_INPUT_INVALID';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN
    RAISE EXCEPTION 'S02_MONK_SLOW_FALL_NULL_DECISION_ACCEPTED';
  END IF;

  v_apply:=public.s02_resolve_slow_fall_2014(
    'GME2E16','fixture-invite-16',v_window_id,'use'
  );
  v_hp_after:=(SELECT hit_points FROM gm_combat.combatant_states
    WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text);
  SELECT reaction_available INTO v_reaction_available
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  IF v_apply->>'status'<>'used'
     OR (v_apply->'result'->>'damage_reduction')::integer<>20
     OR (v_apply->'result'->>'damage_after_reduction')::integer<>5
     OR v_hp_after<>v_hp_before-5
     OR v_reaction_available
     OR (SELECT uses_remaining FROM gm_s02.class_feature_resources
          WHERE room_id=v_room AND member_id=v_pc_two AND feature_key='monk_ki')<>v_ki_before THEN
    RAISE EXCEPTION 'S02_MONK_SLOW_FALL_USE_DID_NOT_REDUCE_DAMAGE_OR_SPENT_WRONG_RESOURCE: %',v_apply;
  END IF;

  -- Same decision is idempotent; the opposite decision cannot be applied later.
  v_duplicate:=public.s02_resolve_slow_fall_2014(
    'GME2E16','fixture-invite-16',v_window_id,'use'
  );
  IF v_duplicate->>'status'<>'duplicate'
     OR (SELECT hit_points FROM gm_combat.combatant_states
          WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text)<>v_hp_after THEN
    RAISE EXCEPTION 'S02_MONK_SLOW_FALL_DECISION_REPLAY_NOT_IDEMPOTENT: %',v_duplicate;
  END IF;
  v_duplicate:=public.s02_resolve_slow_fall_2014(
    'GME2E16','fixture-invite-16',v_window_id,'pass'
  );
  IF v_duplicate->>'status'<>'conflict' THEN
    RAISE EXCEPTION 'S02_MONK_SLOW_FALL_DECISION_CHANGED_AFTER_COMMIT: %',v_duplicate;
  END IF;

  -- Declining the reaction applies all fall damage and leaves the reaction ready.
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  INSERT INTO gm_combat.combatant_reaction_states(
    room_id,encounter_id,actor_id,actor_type,reaction_available
  ) VALUES(v_room,v_encounter.encounter_id,v_pc_two::text,'player',true)
  ON CONFLICT(encounter_id,actor_id) DO UPDATE
    SET reaction_available=true,last_spent_at=NULL,
        revision=gm_combat.combatant_reaction_states.revision+1,updated_at=clock_timestamp();

  v_hp_before:=v_hp_after;
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_apply:=public.gm_v5_apply_combat_effects_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_encounter.created_by,
    'e5910000-0000-4000-8000-000000000001',
    'e5910000-0000-4000-8000-000000000002',
    'e5910000-0000-4000-8000-000000000003',
    'slow-fall-pass-source-002','sha256:'||repeat('b',64),
    jsonb_build_array(jsonb_build_object(
      'type','damage','target_actor_id',v_pc_two::text,'source_actor_id',v_goblin,
      'amount',11,'damage_type','bludgeoning',
      'fall_context',jsonb_build_object('kind','fall_damage','fall_distance_ft',30)
    ))
  );
  IF v_apply->>'status'<>'pending_reaction' THEN
    RAISE EXCEPTION 'S02_MONK_SLOW_FALL_PASS_WINDOW_NOT_OPENED: %',v_apply;
  END IF;
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  v_apply:=public.s02_resolve_slow_fall_2014(
    'GME2E16','fixture-invite-16',(v_apply->>'window_id')::uuid,'pass'
  );
  v_hp_after:=(SELECT hit_points FROM gm_combat.combatant_states
    WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text);
  SELECT reaction_available INTO v_reaction_available
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  IF v_apply->>'status'<>'passed'
     OR (v_apply->'result'->>'damage_reduction')::integer<>0
     OR (v_apply->'result'->>'damage_after_reduction')::integer<>11
     OR v_hp_after<>v_hp_before-11
     OR NOT v_reaction_available
     OR (SELECT uses_remaining FROM gm_s02.class_feature_resources
          WHERE room_id=v_room AND member_id=v_pc_two AND feature_key='monk_ki')<>v_ki_before THEN
    RAISE EXCEPTION 'S02_MONK_SLOW_FALL_PASS_DID_NOT_APPLY_FULL_DAMAGE_OR_SPENT_REACTION: %',v_apply;
  END IF;

  -- No reaction available means the normal fall damage is applied immediately.
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  v_hp_before:=v_hp_after;
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_apply:=public.gm_v5_apply_combat_effects_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_encounter.created_by,
    'e5920000-0000-4000-8000-000000000001',
    'e5920000-0000-4000-8000-000000000002',
    'e5920000-0000-4000-8000-000000000003',
    'slow-fall-no-reaction-source-003','sha256:'||repeat('c',64),
    jsonb_build_array(jsonb_build_object(
      'type','damage','target_actor_id',v_pc_two::text,'source_actor_id',v_goblin,
      'amount',3,'damage_type','bludgeoning',
      'fall_context',jsonb_build_object('kind','fall_damage','fall_distance_ft',20)
    ))
  );
  v_hp_after:=(SELECT hit_points FROM gm_combat.combatant_states
    WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text);
  IF v_apply->>'status'<>'committed' OR v_hp_after<>v_hp_before-3
     OR (SELECT count(*) FROM gm_combat.slow_fall_windows_2014
          WHERE room_id=v_room AND source_idempotency_key='slow-fall-no-reaction-source-003')<>0 THEN
    RAISE EXCEPTION 'S02_MONK_SLOW_FALL_NO_REACTION_DID_NOT_APPLY_NORMALLY: %',v_apply;
  END IF;

  RAISE NOTICE 'PASS: explicit fall context opens a defender-only Slow Fall reaction; level 4 reduces by up to 20; HP waits for decision; use consumes only reaction, pass preserves reaction and takes full damage; no Ki spent; no reaction applies normal damage; source and decision replay are idempotent.';
END;
$slow_fall$;
ROLLBACK;
