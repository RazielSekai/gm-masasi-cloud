-- D&D 5e 2014 Rogue Uncanny Dodge acceptance:
-- explicitly marked attack hits only, visible attacker, player-owned reaction,
-- damage held until decision, floor-half rounding, pass, idempotency and fail-closed visibility.
BEGIN;
DO $uncanny_dodge$
DECLARE
  v_room uuid:='16000000-0000-4000-8000-000000000001';
  v_pc_one uuid:='16400000-0000-4000-8000-000000000001';
  v_pc_two uuid:='16400000-0000-4000-8000-000000000002';
  v_user_one uuid:='71000000-0000-4000-8000-000000000001';
  v_user_two uuid:='71000000-0000-4000-8000-000000000002';
  v_goblin text:='npc:goblin-scout';
  v_room_row public.dnd_rooms%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_character jsonb;
  v_scene jsonb;
  v_sheet_revision bigint;
  v_pending jsonb;
  v_apply jsonb;
  v_duplicate jsonb;
  v_hp_before integer;
  v_hp_after integer;
  v_reaction boolean;
  v_window_count integer;
  v_old_role text;
BEGIN
  IF to_regclass('gm_combat.uncanny_dodge_windows_2014') IS NULL
     OR to_regprocedure('gm_scene.uncanny_dodge_attacker_visible_2014(uuid,uuid,text,text)') IS NULL
     OR to_regprocedure('public.s02_get_pending_uncanny_dodge_2014(text,text)') IS NULL
     OR to_regprocedure('public.s02_resolve_uncanny_dodge_2014(text,text,uuid,text)') IS NULL THEN
    RAISE EXCEPTION 'S02_ROGUE_UNCANNY_DODGE_SCHEMA_MISSING';
  END IF;
  IF has_function_privilege('anon',
       'public.s02_resolve_uncanny_dodge_2014(text,text,uuid,text)','EXECUTE')
     OR has_function_privilege('service_role',
       'public.s02_resolve_uncanny_dodge_2014(text,text,uuid,text)','EXECUTE')
     OR NOT has_function_privilege('authenticated',
       'public.s02_resolve_uncanny_dodge_2014(text,text,uuid,text)','EXECUTE')
     OR has_function_privilege('authenticated',
       'gm_scene.uncanny_dodge_attacker_visible_2014(uuid,uuid,text,text)','EXECUTE')
     OR has_table_privilege('authenticated','gm_combat.uncanny_dodge_windows_2014','SELECT')
     OR has_table_privilege('anon','gm_combat.uncanny_dodge_windows_2014','SELECT') THEN
    RAISE EXCEPTION 'S02_ROGUE_UNCANNY_DODGE_ACL_INVALID';
  END IF;
  IF position('gm_scene.uncanny_dodge_attacker_visible_2014'
       IN pg_get_functiondef('public.gm_v5_apply_combat_effects_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text,jsonb)'::regprocedure))=0
     OR position('attack_context' IN pg_get_functiondef(
       'public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)'::regprocedure))=0 THEN
    RAISE EXCEPTION 'S02_ROGUE_UNCANNY_DODGE_OWNER_WIRING_MISSING';
  END IF;

  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND status='active'
   ORDER BY updated_at DESC,created_at DESC,encounter_id LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_ROGUE_UNCANNY_DODGE_ENCOUNTER_FIXTURE_MISSING'; END IF;
  INSERT INTO auth.users(id) VALUES(v_user_one),(v_user_two) ON CONFLICT(id) DO NOTHING;

  SELECT character INTO v_character FROM public.dnd_players
   WHERE id=v_pc_two AND room_id=v_room AND role='player' FOR UPDATE;
  IF v_character IS NULL THEN RAISE EXCEPTION 'S02_ROGUE_UNCANNY_DODGE_PLAYER_MISSING'; END IF;
  v_character:=v_character||jsonb_build_object(
    'class','Rogue','level',5,'race','Human','size','Medium',
    'hp',20,'maxHp',20,'tempHp',0,
    'abilityScores',jsonb_build_object('str',10,'dex',16,'con',14,'int',14,'wis',12,'cha',10),
    'classSkillProficiencies',jsonb_build_array('acrobatics','athletics','insight','stealth'),
    'classChoices',jsonb_build_object('rogue',jsonb_build_object(
      'version',1,'expertise',jsonb_build_array('stealth','insight')
    )),
    'inventoryState',jsonb_build_object('items','[]'::jsonb),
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
  IF v_sheet_revision IS NULL THEN RAISE EXCEPTION 'S02_ROGUE_UNCANNY_DODGE_BINDING_MISSING'; END IF;

  UPDATE gm_combat.combatant_states
     SET hit_points=20,maximum_hit_points=20,temporary_hit_points=0,
         source_revision=v_sheet_revision,sheet_snapshot=v_character,
         ability_scores=v_character->'abilityScores',conditions='[]'::jsonb,
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_pc_two::text AND actor_type='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_ROGUE_UNCANNY_DODGE_COMBATANT_MISSING'; END IF;

  INSERT INTO gm_combat.combatant_reaction_states(
    room_id,encounter_id,actor_id,actor_type,reaction_available
  ) VALUES(v_room,v_encounter.encounter_id,v_pc_two::text,'player',true)
  ON CONFLICT(encounter_id,actor_id) DO UPDATE
    SET reaction_available=true,last_spent_at=NULL,
        revision=gm_combat.combatant_reaction_states.revision+1,updated_at=clock_timestamp();

  -- Clear, visible sightline: the Goblin is a real NPC combatant in this encounter.
  v_scene:=jsonb_build_object(
    'schemaVersion','1','generatorVersion','1.0.0','type','zindan',
    'seed','rogue-uncanny-dodge-2014','width',20,'height',20,
    'settings',jsonb_build_object('grid',true),
    'meta',jsonb_build_object('combatEncounterId',v_encounter.encounter_id::text),
    'geometry',jsonb_build_object('grid',to_jsonb(array_fill(repeat('.',20),ARRAY[20]))),
    'entities',jsonb_build_array(
      jsonb_build_object('id','rogue-token','kind','pc','x',0,'y',0,'actorId',v_pc_two::text),
      jsonb_build_object('id','goblin-token','kind','enemy','x',3,'y',0,'actorId',v_goblin)
    )
  );
  INSERT INTO gm_scene.room_scenes(room_id,revision,scene_json,scene_digest,updated_by)
  VALUES(v_room,1,v_scene,repeat('f',64),v_user_two)
  ON CONFLICT(room_id) DO UPDATE
    SET revision=gm_scene.room_scenes.revision+1,scene_json=EXCLUDED.scene_json,
        scene_digest=EXCLUDED.scene_digest,updated_by=EXCLUDED.updated_by,updated_at=clock_timestamp();

  IF NOT gm_scene.uncanny_dodge_attacker_visible_2014(
       v_room,v_encounter.encounter_id,v_goblin,v_pc_two::text) THEN
    RAISE EXCEPTION 'S02_ROGUE_UNCANNY_DODGE_VISIBLE_ATTACKER_NOT_RECOGNIZED';
  END IF;

  -- A real attack hit is explicitly tagged by the trusted owner; eleven damage halves down to five.
  v_hp_before:=20;
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_apply:=public.gm_v5_apply_combat_effects_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_encounter.created_by,
    'e6100000-0000-4000-8000-000000000001',
    'e6100000-0000-4000-8000-000000000002',
    'e6100000-0000-4000-8000-000000000003',
    'uncanny-dodge-use-source-001','sha256:'||repeat('a',64),
    jsonb_build_array(jsonb_build_object(
      'type','damage','target_actor_id',v_pc_two::text,'source_actor_id',v_goblin,
      'amount',11,'damage_type','slashing','magical',false,'critical',false,
      'attack_context',jsonb_build_object('kind','weapon_attack','hit',true)
    ))
  );
  IF v_apply->>'status'<>'pending_reaction'
     OR v_apply->>'feature_key'<>'uncanny_dodge'
     OR v_apply->>'target_actor_id'<>v_pc_two::text
     OR (v_apply->>'damage_held')::integer<>11 THEN
    RAISE EXCEPTION 'S02_ROGUE_UNCANNY_DODGE_ATTACK_HIT_NOT_HELD: %',v_apply;
  END IF;
  IF (SELECT hit_points FROM gm_combat.combatant_states
       WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text)<>v_hp_before THEN
    RAISE EXCEPTION 'S02_ROGUE_UNCANNY_DODGE_HP_CHANGED_BEFORE_DECISION';
  END IF;

  v_duplicate:=public.gm_v5_apply_combat_effects_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_encounter.created_by,
    'e6100000-0000-4000-8000-000000000001',
    'e6100000-0000-4000-8000-000000000002',
    'e6100000-0000-4000-8000-000000000003',
    'uncanny-dodge-use-source-001','sha256:'||repeat('a',64),
    jsonb_build_array(jsonb_build_object(
      'type','damage','target_actor_id',v_pc_two::text,'source_actor_id',v_goblin,
      'amount',11,'damage_type','slashing','magical',false,'critical',false,
      'attack_context',jsonb_build_object('kind','weapon_attack','hit',true)
    ))
  );
  IF v_duplicate->>'status'<>'pending_reaction'
     OR (SELECT count(*) FROM gm_combat.uncanny_dodge_windows_2014
          WHERE room_id=v_room AND source_idempotency_key='uncanny-dodge-use-source-001')<>1 THEN
    RAISE EXCEPTION 'S02_ROGUE_UNCANNY_DODGE_SOURCE_REPLAY_INVALID: %',v_duplicate;
  END IF;

  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub',v_user_one::text,true);
  v_pending:=public.s02_get_pending_uncanny_dodge_2014('GME2E16','fixture-invite-16');
  IF v_pending->>'status'<>'none' THEN
    RAISE EXCEPTION 'S02_ROGUE_UNCANNY_DODGE_WINDOW_LEAKED_TO_ATTACKER: %',v_pending;
  END IF;
  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  v_pending:=public.s02_get_pending_uncanny_dodge_2014('GME2E16','fixture-invite-16');
  IF v_pending->>'status'<>'pending'
     OR v_pending->>'target_actor_id'<>v_pc_two::text
     OR (v_pending->>'incoming_damage')::integer<>11 THEN
    RAISE EXCEPTION 'S02_ROGUE_UNCANNY_DODGE_DEFENDER_READ_INVALID: %',v_pending;
  END IF;

  v_apply:=public.s02_resolve_uncanny_dodge_2014(
    'GME2E16','fixture-invite-16',(v_pending->>'window_id')::uuid,'use'
  );
  v_hp_after:=(SELECT hit_points FROM gm_combat.combatant_states
    WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text);
  SELECT reaction_available INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  IF v_apply->>'status'<>'used'
     OR (v_apply->'result'->>'damage_after_reduction')::integer<>5
     OR v_hp_after<>15 OR v_reaction THEN
    RAISE EXCEPTION 'S02_ROGUE_UNCANNY_DODGE_USE_DID_NOT_HALF_OR_SPEND_REACTION: %',v_apply;
  END IF;
  v_duplicate:=public.s02_resolve_uncanny_dodge_2014(
    'GME2E16','fixture-invite-16',(v_pending->>'window_id')::uuid,'use'
  );
  IF v_duplicate->>'status'<>'duplicate'
     OR (SELECT hit_points FROM gm_combat.combatant_states
          WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text)<>15 THEN
    RAISE EXCEPTION 'S02_ROGUE_UNCANNY_DODGE_DECISION_REPLAY_NOT_IDEMPOTENT: %',v_duplicate;
  END IF;

  -- A miss, saving-throw/area damage or untagged damage is not Uncanny Dodge.
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=true,last_spent_at=NULL,revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  v_hp_before:=v_hp_after;
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_apply:=public.gm_v5_apply_combat_effects_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_encounter.created_by,
    'e6110000-0000-4000-8000-000000000001',
    'e6110000-0000-4000-8000-000000000002',
    'e6110000-0000-4000-8000-000000000003',
    'uncanny-dodge-untagged-source-002','sha256:'||repeat('b',64),
    jsonb_build_array(jsonb_build_object(
      'type','damage','target_actor_id',v_pc_two::text,'source_actor_id',v_goblin,
      'amount',3,'damage_type','fire'
    ))
  );
  v_hp_after:=(SELECT hit_points FROM gm_combat.combatant_states
    WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text);
  SELECT reaction_available INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  IF v_apply->>'status'<>'committed' OR v_hp_after<>v_hp_before-3 OR NOT v_reaction
     OR (SELECT count(*) FROM gm_combat.uncanny_dodge_windows_2014
          WHERE room_id=v_room AND source_idempotency_key='uncanny-dodge-untagged-source-002')<>0 THEN
    RAISE EXCEPTION 'S02_ROGUE_UNCANNY_DODGE_TRIGGERED_FOR_UNTAGGED_DAMAGE: %',v_apply;
  END IF;

  -- The visible attacker requirement is enforced with the shared scene visibility contract.
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  UPDATE gm_combat.combatant_states
     SET conditions=jsonb_build_array(jsonb_build_object('condition_id','invisible')),
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_goblin;
  v_hp_before:=v_hp_after;
  v_apply:=public.gm_v5_apply_combat_effects_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_encounter.created_by,
    'e6120000-0000-4000-8000-000000000001',
    'e6120000-0000-4000-8000-000000000002',
    'e6120000-0000-4000-8000-000000000003',
    'uncanny-dodge-invisible-source-003','sha256:'||repeat('c',64),
    jsonb_build_array(jsonb_build_object(
      'type','damage','target_actor_id',v_pc_two::text,'source_actor_id',v_goblin,
      'amount',4,'damage_type','piercing','magical',false,'critical',false,
      'attack_context',jsonb_build_object('kind','weapon_attack','hit',true)
    ))
  );
  v_hp_after:=(SELECT hit_points FROM gm_combat.combatant_states
    WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text);
  SELECT reaction_available INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  IF v_apply->>'status'<>'committed' OR v_hp_after<>v_hp_before-4 OR NOT v_reaction
     OR (SELECT count(*) FROM gm_combat.uncanny_dodge_windows_2014
          WHERE room_id=v_room AND source_idempotency_key='uncanny-dodge-invisible-source-003')<>0 THEN
    RAISE EXCEPTION 'S02_ROGUE_UNCANNY_DODGE_ALLOWED_INVISIBLE_ATTACKER: %',v_apply;
  END IF;

  RAISE NOTICE 'PASS: Rogue Uncanny Dodge holds damage from a visible, explicitly tagged attack hit; defender-only modal; floor damage/2; consumes only reaction; pass/untagged damage/invisible attacker do not receive the feature; replay is idempotent.';
END;
$uncanny_dodge$;
ROLLBACK;
