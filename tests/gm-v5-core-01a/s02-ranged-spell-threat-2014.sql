-- D&D 5e 2014: ranged spell attacks inherit the visible close-hostile rule.
BEGIN;
DO $ranged_spell_threat$
DECLARE
  v_room uuid := '16000000-0000-4000-8000-000000000001';
  v_pc uuid := '16400000-0000-4000-8000-000000000001';
  v_target text := 'npc:bandit';
  v_nearby text;
  v_room_row public.dnd_rooms%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_nearby_state gm_combat.combatant_states%ROWTYPE;
  v_scene jsonb;
  v_result jsonb;
  v_marker text;
  v_turn_index integer;
BEGIN
  IF to_regprocedure('public.s02_roll_gm_spell_attack_v1(text,text,integer)') IS NULL
     OR to_regprocedure('gm_scene.line_of_sight_clear_2014(jsonb,integer,integer,integer,integer)') IS NULL THEN
    RAISE EXCEPTION 'S02_RANGED_SPELL_THREAT_RPC_SURFACE_MISSING';
  END IF;
  IF NOT has_function_privilege('authenticated',
       'public.s02_roll_gm_spell_attack_v1(text,text,integer)','EXECUTE')
     OR has_function_privilege('anon',
       'public.s02_roll_gm_spell_attack_v1(text,text,integer)','EXECUTE') THEN
    RAISE EXCEPTION 'S02_RANGED_SPELL_THREAT_PRIVILEGE_BOUNDARY_INVALID';
  END IF;

  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC LIMIT 1 FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_RANGED_SPELL_THREAT_ENCOUNTER_MISSING'; END IF;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room AND member_id=v_pc FOR UPDATE;
  IF NOT FOUND OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR coalesce(v_binding.approved_sheet->>'class','')<>'Wizard' THEN
    RAISE EXCEPTION 'S02_RANGED_SPELL_THREAT_APPROVED_WIZARD_REQUIRED';
  END IF;
  SELECT * INTO v_target_state FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_target FOR UPDATE;
  IF NOT FOUND OR v_target_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_RANGED_SPELL_THREAT_BANDIT_REQUIRED';
  END IF;
  SELECT actor_id INTO v_nearby FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND actor_type='npc' AND actor_id<>v_target AND hit_points>0
   ORDER BY actor_id LIMIT 1;
  IF v_nearby IS NULL THEN
    RAISE EXCEPTION 'S02_RANGED_SPELL_THREAT_SECOND_HOSTILE_REQUIRED';
  END IF;
  SELECT * INTO v_nearby_state FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_nearby FOR UPDATE;

  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=coalesce(sheet_snapshot,'{}'::jsonb)||jsonb_build_object('size','Medium'),
         hit_points=greatest(hit_points,10),maximum_hit_points=greatest(maximum_hit_points,10),
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_target;
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=jsonb_set(coalesce(sheet_snapshot,'{}'::jsonb),'{statBlock}',
           coalesce(sheet_snapshot->'statBlock','{}'::jsonb)||jsonb_build_object('size','Medium'),true),
         conditions='[]'::jsonb,state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_nearby;

  SELECT (entry.ordinality-1)::integer INTO v_turn_index
    FROM jsonb_array_elements(v_encounter.initiative_state->'order')
      WITH ORDINALITY entry(value,ordinality)
   WHERE entry.value->>'actor_id'=v_pc::text;
  IF v_turn_index IS NULL THEN RAISE EXCEPTION 'S02_RANGED_SPELL_THREAT_PC_NOT_IN_INITIATIVE'; END IF;
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(
       jsonb_set(initiative_state,'{current_actor_id}',to_jsonb(v_pc::text),true),
       '{turn_index}',to_jsonb(v_turn_index),true
     ),revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_encounter;
  UPDATE gm_combat.turn_economy
     SET actor_id=v_pc::text,turn_index=v_turn_index,
         action_used=false,bonus_action_used=false,reaction_used=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
   RETURNING * INTO v_turn;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_RANGED_SPELL_THREAT_TURN_BUDGET_MISSING'; END IF;

  v_scene:=jsonb_build_object(
    'schemaVersion',1,'generatorVersion','1.0.0','type','han',
    'seed','ranged-spell-threat-2014','width',20,'height',20,
    'settings',jsonb_build_object('grid',true),
    'meta',jsonb_build_object('combatEncounterId',v_encounter.encounter_id::text,'nextId',4),
    'geometry',jsonb_build_object('walls','[]'::jsonb),
    'entities',jsonb_build_array(
      jsonb_build_object('id','caster','kind','pc','name','Caster','x',5,'y',5,'actorId',v_pc::text),
      jsonb_build_object('id','target','kind','enemy','name','Bandit','x',7,'y',5,'actorId',v_target),
      jsonb_build_object('id','nearby','kind','enemy','name','Nearby hostile','x',5,'y',6,'actorId',v_nearby)
    )
  );
  INSERT INTO gm_scene.room_scenes(room_id,revision,scene_json,scene_digest,updated_by)
  VALUES(v_room,1,v_scene,repeat('a',64),v_binding.user_id)
  ON CONFLICT(room_id) DO UPDATE
    SET revision=gm_scene.room_scenes.revision+1,
        scene_json=EXCLUDED.scene_json,scene_digest=EXCLUDED.scene_digest,
        updated_by=EXCLUDED.updated_by,updated_at=clock_timestamp();

  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub',v_binding.user_id::text,true);

  -- Fire Bolt is a verified 2014 ranged spell attack. The hostile adjacent to
  -- the caster is visible and must impose disadvantage even though the target
  -- of this spell is 10 ft away.
  v_marker:=format('[[BUYU_SALDIRISI:%s:%s:fire_bolt:fire_bolt_creature_attack_damage:0:fire:normal]]',
    v_pc::text,v_target);
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm','Alev Oku. '||v_marker,'party');
  v_result:=public.s02_roll_gm_spell_attack_v1(v_room_row.room_code,v_room_row.invite_key,0);
  IF v_result->'result'->>'mode'<>'disadvantage'
     OR v_result->'result'->>'close_hostile_disadvantage'<>'true'
     OR jsonb_array_length(v_result->'result'->'dice')<>2
     OR NOT (v_result->'result'->'close_hostile_actor_ids' ? v_nearby) THEN
    RAISE EXCEPTION 'S02_RANGED_SPELL_CLOSE_HOSTILE_DISADVANTAGE_MISSING: %',v_result;
  END IF;

  -- The same hostile behind an opaque inn wall cannot impose the penalty.
  v_scene:=jsonb_set(v_scene,'{geometry,walls}',
    jsonb_build_array(jsonb_build_array(5,6,6,6)),true);
  UPDATE gm_scene.room_scenes
     SET revision=revision+1,scene_json=v_scene,
         scene_digest=encode(sha256(convert_to(v_scene::text,'UTF8')),'hex'),
         updated_by=v_binding.user_id,updated_at=clock_timestamp()
   WHERE room_id=v_room;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm','Alev Oku, görüş hattı kapalı. '||v_marker,'party');
  v_result:=public.s02_roll_gm_spell_attack_v1(v_room_row.room_code,v_room_row.invite_key,0);
  IF v_result->'result'->>'mode'<>'normal'
     OR v_result->'result'->>'close_hostile_disadvantage'<>'false'
     OR jsonb_array_length(v_result->'result'->'dice')<>1 THEN
    RAISE EXCEPTION 'S02_RANGED_SPELL_BLOCKED_HOSTILE_SIGHT_STILL_PENALIZED: %',v_result;
  END IF;

  RAISE NOTICE 'PASS: 2014 ranged spell attacks apply close-hostile disadvantage only to visible, non-incapacitated hostiles within 5 ft.';
END;
$ranged_spell_threat$;
ROLLBACK;
