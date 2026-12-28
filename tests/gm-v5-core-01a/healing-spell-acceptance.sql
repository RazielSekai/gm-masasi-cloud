-- Authoritative 2014 Cure Wounds / Healing Word acceptance.
-- Runs in the disposable mixed V4 + S-02 + V5 database after scene and Death Saves migrations.
BEGIN;
DO $healing_spell$
DECLARE
  v_room uuid:='16000000-0000-4000-8000-000000000001';
  v_gm uuid:='70000000-0000-4000-8000-000000000001';
  v_pc uuid:='16400000-0000-4000-8000-000000000001';
  v_user uuid:='71000000-0000-4000-8000-000000000001';
  v_enc gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_order_index integer;
  v_binding gm_s02.bindings%ROWTYPE;
  v_state gm_combat.combatant_states%ROWTYPE;
  v_room_row public.dnd_rooms%ROWTYPE;
  v_char jsonb;
  v_skill_ranks jsonb;
  v_scene jsonb;
  v_scene_revision bigint;
  v_saved jsonb;
  v_marker text;
  v_roll jsonb;
  v_duplicate jsonb;
  v_result jsonb;
  v_before_hp integer;
  v_expected_hp integer;
  v_turn_id uuid;
  v_receipt uuid;
  v_caught boolean:=false;
  v_hp integer;
  v_death gm_death2014.states%ROWTYPE;
BEGIN
  IF to_regprocedure('public.s02_roll_gm_spell_healing_v1(text,text,integer)') IS NULL
     OR to_regprocedure('public.gm_v5_cast_spell_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb,uuid)') IS NULL
     OR to_regclass('gm_death2014.states') IS NULL THEN
    RAISE EXCEPTION 'V5_HEALING_SPELL_RPC_OR_DEATH_SAVE_SURFACE_MISSING';
  END IF;

  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  IF NOT FOUND THEN RAISE EXCEPTION 'V5_HEALING_SPELL_ROOM_FIXTURE_MISSING'; END IF;
  SELECT * INTO v_enc FROM gm_combat.encounters WHERE room_id=v_room AND status='active' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'V5_HEALING_SPELL_ENCOUNTER_MISSING'; END IF;
  SELECT * INTO v_binding FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc FOR UPDATE;
  IF NOT FOUND OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_binding.approved_sheet->>'class'<>'Wizard' THEN
    RAISE EXCEPTION 'V5_HEALING_SPELL_APPROVED_WIZARD_FIXTURE_INVALID';
  END IF;
  v_skill_ranks:=coalesce(v_binding.approved_sheet->'s02SkillRanks','{}'::jsonb);

  -- Give this disposable Wizard a deterministic approved ability and the
  -- verified 2014 healing spells. Level 3 permits a real 2nd-level upcast.
  -- This fixture write is scoped to setup; the flag is cleared immediately after it.
  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  UPDATE public.dnd_players
     SET character=jsonb_set(
       jsonb_set(
         jsonb_set(
           jsonb_set(
             jsonb_set(
               jsonb_set(coalesce(character,'{}'::jsonb),'{level}','3'::jsonb,true),
               '{abilityScores,int}','16'::jsonb,true),
             '{size}','"Medium"'::jsonb,true),
           '{hp}','5'::jsonb,true),
         '{spellcasting}',
         coalesce(character->'spellcasting','{}'::jsonb)
           || jsonb_build_object(
             'known',jsonb_build_array('cure_wounds','healing_word'),
             'usedSlots','{}'::jsonb,
             'castingAbility','int'
           ),true),
       '{conditions}','[]'::jsonb,true)
   WHERE id=v_pc AND room_id=v_room AND role='player';
  PERFORM set_config('gm_combat.hp_write_authorized','off',true);
  IF NOT FOUND THEN RAISE EXCEPTION 'V5_HEALING_SPELL_PLAYER_FIXTURE_MISSING'; END IF;
  SELECT character INTO v_char FROM public.dnd_players WHERE id=v_pc AND room_id=v_room;
  UPDATE gm_s02.bindings b
     SET approved_sheet=v_char||jsonb_build_object('s02SkillRanks',v_skill_ranks)
   WHERE b.room_id=v_room AND b.member_id=v_pc;
  SELECT * INTO v_binding FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc;
  UPDATE gm_combat.combatant_states
     SET hit_points=5,
         sheet_snapshot=jsonb_set(v_binding.approved_sheet,'{size}','"Medium"'::jsonb,true),
         source_revision=v_binding.revision,
         state_revision=state_revision+1,
         conditions='[]'::jsonb
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id AND actor_id=v_pc::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'V5_HEALING_SPELL_PC_COMBATANT_MISSING'; END IF;
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=jsonb_set(coalesce(sheet_snapshot,'{}'::jsonb),'{size}','"Medium"'::jsonb,true)
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id AND actor_id=v_pc::text;
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=jsonb_set(coalesce(sheet_snapshot,'{}'::jsonb),'{statBlock}',
       coalesce(sheet_snapshot->'statBlock','{}'::jsonb)||jsonb_build_object('size','Medium'),true)
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id AND actor_id='npc:bandit';

  -- Install a minimal, authoritative 5-foot grid: the caster is 25 feet
  -- from the bandit. Grid distance is measured by the existing S-02 scene RPC.
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub',v_user::text,true);
  SELECT coalesce(max(revision),0) INTO v_scene_revision
    FROM gm_scene.room_scenes WHERE room_id=v_room;
  v_scene:=jsonb_build_object(
    'schemaVersion',1,'generatorVersion','1.0.0','type','han',
    'seed','HEALING-SPELL-ACCEPTANCE','width',40,'height',28,
    'settings',jsonb_build_object('grid',true,'labels',true,'vignette',true),
    'geometry',jsonb_build_object(
      'building',jsonb_build_object(),'hall',jsonb_build_object(),'kitchen',jsonb_build_object(),
      'store',jsonb_build_object(),'walls','[]'::jsonb,'doors','[]'::jsonb,
      'windows','[]'::jsonb,'bar',jsonb_build_object(),'stools','[]'::jsonb,
      'fireplace',jsonb_build_object(),'oven',jsonb_build_object(),'tables','[]'::jsonb,
      'rugs','[]'::jsonb,'stairs','[]'::jsonb,'barrels','[]'::jsonb
    ),
    'entities',jsonb_build_array(
      jsonb_build_object('id','healer','kind','pc','name','Büyücü','x',5,'y',7,'actorId',v_pc::text),
      jsonb_build_object('id','patient','kind','enemy','name','Haydut','x',10,'y',10,'actorId','npc:bandit')
    ),
    'meta',jsonb_build_object('nextId',3,'combatEncounterId',v_enc.encounter_id::text)
  );
  v_saved:=public.s02_scene_save_v1(
    v_room_row.room_code,v_room_row.invite_key,v_room_row.gm_key,
    '75200000-0000-4000-8000-000000000001',v_scene_revision,v_scene
  );
  IF v_saved->>'status'<>'saved' THEN
    RAISE EXCEPTION 'V5_HEALING_SPELL_SCENE_SAVE_FAILED: %',v_saved;
  END IF;
  v_scene_revision:=(v_saved->>'revision')::bigint;

  -- Make the test Wizard the authoritative current actor, following the
  -- same per-encounter turn-economy fixture contract as spell-cast-acceptance.sql.
  SELECT (entry.ordinality-1)::integer INTO v_order_index
    FROM jsonb_array_elements(v_enc.initiative_state->'order')
      WITH ORDINALITY AS entry(value,ordinality)
   WHERE entry.value->>'actor_id'=v_pc::text;
  IF v_order_index IS NULL THEN RAISE EXCEPTION 'V5_HEALING_SPELL_PC_MISSING_FROM_INITIATIVE'; END IF;
  v_turn_id:=gen_random_uuid();
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(
       jsonb_set(
         jsonb_set(initiative_state,'{current_actor_id}',to_jsonb(v_pc::text),true),
         '{turn_index}',to_jsonb(v_order_index),true
       ),
       '{turn_id}',to_jsonb(v_turn_id::text),true
     ),
     revision=revision+1,updated_at=clock_timestamp()
   WHERE encounter_id=v_enc.encounter_id AND room_id=v_room
   RETURNING * INTO v_enc;
  UPDATE gm_combat.turn_economy
     SET turn_id=v_turn_id,actor_id=v_pc::text,turn_index=v_order_index,
         action_used=false,bonus_action_used=false,reaction_used=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE encounter_id=v_enc.encounter_id AND room_id=v_room
   RETURNING * INTO v_turn;
  IF NOT FOUND THEN RAISE EXCEPTION 'V5_HEALING_SPELL_TURN_ECONOMY_FIXTURE_MISSING'; END IF;

  -- A healing spell cannot pass using a GM/client-authored amount without a receipt.
  v_result:=public.gm_v5_cast_spell_owner_v1(
    v_room,v_enc.world_id,v_enc.campaign_id,v_enc.encounter_id,
    v_enc.revision,v_binding.revision,v_turn.revision,
    v_gm,v_pc,
    '62000000-0000-4000-8000-000000000201',
    '63000000-0000-4000-8000-000000000201',
    '64000000-0000-4000-8000-000000000201',
    'spell-cast:cure-wounds:no-receipt',
    'sha256:'||repeat('1',64),
    'cure_wounds',2,true,'[]'::jsonb,'[]'::jsonb,NULL
  );
  IF v_result->>'status'<>'rejected' OR v_result->>'error_code'<>'S02_SPELL_HEALING_RECEIPT_REQUIRED' THEN
    RAISE EXCEPTION 'V5_HEALING_SPELL_BYPASSED_S02_RECEIPT: %',v_result;
  END IF;

  -- Cure Wounds at 2nd level rolls 2d8 + the approved Wizard INT modifier.
  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  v_marker:=format('[[BUYU_HEAL:%s:%s:%s:%s:2:1]]',
    v_pc::text,v_pc::text,'cure_wounds','cure_wounds_touch_healing');
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm','Yaraları İyileştir. '||v_marker,'party');
  v_roll:=public.s02_roll_gm_spell_healing_v1(v_room_row.room_code,v_room_row.invite_key,0);
  IF v_roll->'result'->>'roll_kind'<>'spell_healing'
     OR v_roll->'result'->>'spell_id'<>'cure_wounds'
     OR jsonb_array_length(v_roll->'result'->'healing_dice')<>2
     OR (v_roll->'result'->>'healing_dice_total')::integer<>
        (SELECT sum(value::integer) FROM jsonb_array_elements_text(v_roll->'result'->'healing_dice') d(value))
     OR (v_roll->'result'->>'healing_modifier')::integer<>3
     OR (v_roll->'result'->>'healing_total')::integer<>
        (v_roll->'result'->>'healing_dice_total')::integer+3 THEN
    RAISE EXCEPTION 'S02_CURE_WOUNDS_UPCAST_RECEIPT_INVALID: %',v_roll;
  END IF;
  v_receipt:=(v_roll->>'receipt_id')::uuid;
  IF position(v_receipt::text in coalesce(v_roll->>'roll_message',''))=0 THEN
    RAISE EXCEPTION 'S02_CURE_WOUNDS_GM_CANNOT_READ_RECEIPT_ID';
  END IF;
  v_duplicate:=public.s02_roll_gm_spell_healing_v1(v_room_row.room_code,v_room_row.invite_key,0);
  IF v_duplicate->>'receipt_id' IS DISTINCT FROM v_receipt::text
     OR v_duplicate->'result' IS DISTINCT FROM v_roll->'result' THEN
    RAISE EXCEPTION 'S02_HEALING_RECEIPT_DUPLICATE_REROLLED: %',v_duplicate;
  END IF;

  SELECT * INTO v_enc FROM gm_combat.encounters WHERE room_id=v_room AND status='active';
  SELECT * INTO v_binding FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id AND actor_id=v_pc::text;
  SELECT hit_points,maximum_hit_points INTO v_before_hp,v_expected_hp
    FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id AND actor_id=v_pc::text;
  v_result:=public.gm_v5_cast_spell_owner_v1(
    v_room,v_enc.world_id,v_enc.campaign_id,v_enc.encounter_id,
    v_enc.revision,v_binding.revision,v_turn.revision,
    v_gm,v_pc,
    '62000000-0000-4000-8000-000000000202',
    '63000000-0000-4000-8000-000000000202',
    '64000000-0000-4000-8000-000000000202',
    'spell-cast:cure-wounds:upcast-acceptance',
    'sha256:'||repeat('2',64),
    'cure_wounds',2,true,'[]'::jsonb,'[]'::jsonb,v_receipt
  );
  IF v_result->>'status'<>'committed'
     OR v_result->>'roll_authority'<>'s02_server'
     OR v_result->>'s02_spell_receipt_id' IS DISTINCT FROM v_receipt::text THEN
    RAISE EXCEPTION 'V5_CURE_WOUNDS_ATOMIC_CAST_FAILED: %',v_result;
  END IF;
  v_expected_hp:=least(v_expected_hp,v_before_hp+(v_roll->'result'->>'healing_total')::integer);
  SELECT (character->>'hp')::integer INTO v_hp FROM public.dnd_players WHERE id=v_pc AND room_id=v_room;
  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id AND actor_id=v_pc::text;
  IF v_hp<>v_expected_hp OR v_state.hit_points<>v_expected_hp
     OR (SELECT (character->'spellcasting'->'usedSlots'->>'2')::integer FROM public.dnd_players WHERE id=v_pc AND room_id=v_room)<>1 THEN
    RAISE EXCEPTION 'V5_CURE_WOUNDS_HP_OR_SLOT_NOT_ATOMIC: pc_hp=%, state_hp=%, expected=%, slots=%',
      v_hp,v_state.hit_points,v_expected_hp,
      (SELECT character->'spellcasting'->'usedSlots' FROM public.dnd_players WHERE id=v_pc AND room_id=v_room);
  END IF;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id AND actor_id=v_pc::text;
  IF NOT v_turn.action_used OR NOT v_turn.leveled_spell_cast
     OR v_turn.bonus_action_used THEN
    RAISE EXCEPTION 'V5_CURE_WOUNDS_ACTION_ECONOMY_INVALID: %',row_to_json(v_turn);
  END IF;
  SELECT * INTO v_binding FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc;
  SELECT * INTO v_enc FROM gm_combat.encounters WHERE room_id=v_room AND status='active';
  SELECT * INTO v_turn FROM gm_combat.turn_economy WHERE room_id=v_room AND encounter_id=v_enc.encounter_id;
  v_duplicate:=public.gm_v5_cast_spell_owner_v1(
    v_room,v_enc.world_id,v_enc.campaign_id,v_enc.encounter_id,
    v_enc.revision,v_binding.revision,v_turn.revision,
    v_gm,v_pc,
    '62000000-0000-4000-8000-000000000202',
    '63000000-0000-4000-8000-000000000202',
    '64000000-0000-4000-8000-000000000202',
    'spell-cast:cure-wounds:upcast-acceptance',
    'sha256:'||repeat('2',64),
    'cure_wounds',2,true,'[]'::jsonb,'[]'::jsonb,v_receipt
  );
  IF v_duplicate->>'status'<>'duplicate' THEN
    RAISE EXCEPTION 'V5_CURE_WOUNDS_OWNER_REPLAY_NOT_IDEMPOTENT: %',v_duplicate;
  END IF;

  -- New turn: Healing Word targets a non-self combatant at 25 ft, and spends
  -- a bonus action rather than the action.
  v_turn_id:=gen_random_uuid();
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(initiative_state,'{turn_id}',to_jsonb(v_turn_id::text),true),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id
   RETURNING * INTO v_enc;
  UPDATE gm_combat.turn_economy
     SET turn_id=v_turn_id,action_used=false,bonus_action_used=false,reaction_used=false,
         action_spell_cast=false,bonus_action_spell_cast=false,leveled_spell_cast=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id AND actor_id=v_pc::text
   RETURNING * INTO v_turn;
  UPDATE gm_combat.combatant_states
     SET hit_points=1,state_revision=state_revision+1
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id AND actor_id='npc:bandit'
   RETURNING * INTO v_state;
  IF NOT FOUND THEN RAISE EXCEPTION 'V5_HEALING_WORD_BANDIT_FIXTURE_MISSING'; END IF;

  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  v_marker:=format('[[BUYU_HEAL:%s:%s:%s:%s:1:1]]',
    v_pc::text,'npc:bandit','healing_word','healing_word_heal');
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm','Şifalı Söz. '||v_marker,'party');
  v_roll:=public.s02_roll_gm_spell_healing_v1(v_room_row.room_code,v_room_row.invite_key,0);
  IF v_roll->'result'->>'roll_kind'<>'spell_healing'
     OR v_roll->'result'->>'spell_id'<>'healing_word'
     OR jsonb_array_length(v_roll->'result'->'healing_dice')<>1
     OR (v_roll->'result'->>'distance_feet')::integer<>25
     OR (v_roll->'result'->>'scene_revision')::bigint<>v_scene_revision THEN
    RAISE EXCEPTION 'S02_HEALING_WORD_60_FOOT_TARGET_RECEIPT_INVALID: %',v_roll;
  END IF;
  v_receipt:=(v_roll->>'receipt_id')::uuid;
  SELECT * INTO v_enc FROM gm_combat.encounters WHERE room_id=v_room AND status='active';
  SELECT * INTO v_binding FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id AND actor_id=v_pc::text;
  v_result:=public.gm_v5_cast_spell_owner_v1(
    v_room,v_enc.world_id,v_enc.campaign_id,v_enc.encounter_id,
    v_enc.revision,v_binding.revision,v_turn.revision,
    v_gm,v_pc,
    '62000000-0000-4000-8000-000000000203',
    '63000000-0000-4000-8000-000000000203',
    '64000000-0000-4000-8000-000000000203',
    'spell-cast:healing-word:acceptance',
    'sha256:'||repeat('3',64),
    'healing_word',1,true,'[]'::jsonb,'[]'::jsonb,v_receipt
  );
  IF v_result->>'status'<>'committed' THEN
    RAISE EXCEPTION 'V5_HEALING_WORD_ATOMIC_CAST_FAILED: %',v_result;
  END IF;
  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id AND actor_id='npc:bandit';
  IF v_state.hit_points<=1 OR v_state.hit_points>v_state.maximum_hit_points
     OR (SELECT action_used OR NOT bonus_action_used OR NOT bonus_action_spell_cast
           FROM gm_combat.turn_economy
          WHERE room_id=v_room AND encounter_id=v_enc.encounter_id AND actor_id=v_pc::text) THEN
    RAISE EXCEPTION 'V5_HEALING_WORD_EFFECT_OR_BONUS_ACTION_INVALID: %',row_to_json(v_state);
  END IF;

  -- Healing Word rejects a target whose verified combat profile says Undead.
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=jsonb_set(
       coalesce(sheet_snapshot,'{}'::jsonb),'{statBlock}',
       coalesce(sheet_snapshot->'statBlock','{}'::jsonb)||jsonb_build_object('creatureType','Undead'),true),
       state_revision=state_revision+1
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id AND actor_id='npc:bandit';
  v_turn_id:=gen_random_uuid();
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(initiative_state,'{turn_id}',to_jsonb(v_turn_id::text),true),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id
   RETURNING * INTO v_enc;
  UPDATE gm_combat.turn_economy
     SET turn_id=v_turn_id,action_used=false,bonus_action_used=false,reaction_used=false,
         action_spell_cast=false,bonus_action_spell_cast=false,leveled_spell_cast=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id AND actor_id=v_pc::text
   RETURNING * INTO v_turn;
  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  v_marker:=format('[[BUYU_HEAL:%s:%s:%s:%s:1:1]]',
    v_pc::text,'npc:bandit','healing_word','healing_word_heal');
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm','Şifalı Söz (bağışık hedef testi). '||v_marker,'party');
  BEGIN
    PERFORM public.s02_roll_gm_spell_healing_v1(v_room_row.room_code,v_room_row.invite_key,0);
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='S02_SPELL_HEALING_TARGET_IMMUNE_TYPE' THEN v_caught:=true; ELSE RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_HEALING_WORD_DID_NOT_REJECT_UNDEAD_TARGET'; END IF;

  -- Cure Wounds also has no effect on constructs under the 2014 PHB rule.
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=jsonb_set(
       coalesce(sheet_snapshot,'{}'::jsonb),'{statBlock}',
       coalesce(sheet_snapshot->'statBlock','{}'::jsonb)||jsonb_build_object('creatureType','Construct'),true),
       state_revision=state_revision+1
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id AND actor_id='npc:bandit';
  v_turn_id:=gen_random_uuid();
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(initiative_state,'{turn_id}',to_jsonb(v_turn_id::text),true),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id
   RETURNING * INTO v_enc;
  UPDATE gm_combat.turn_economy
     SET turn_id=v_turn_id,action_used=false,bonus_action_used=false,reaction_used=false,
         action_spell_cast=false,bonus_action_spell_cast=false,leveled_spell_cast=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id AND actor_id=v_pc::text;
  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  v_marker:=format('[[BUYU_HEAL:%s:%s:%s:%s:1:1]]',
    v_pc::text,'npc:bandit','cure_wounds','cure_wounds_touch_healing');
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm','Yaraları İyileştir (yapı bağışıklığı testi). '||v_marker,'party');
  v_caught:=false;
  BEGIN
    PERFORM public.s02_roll_gm_spell_healing_v1(v_room_row.room_code,v_room_row.invite_key,0);
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='S02_SPELL_HEALING_TARGET_IMMUNE_TYPE' THEN v_caught:=true; ELSE RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_CURE_WOUNDS_DID_NOT_REJECT_CONSTRUCT_TARGET'; END IF;

  -- A grid 100 ft away is rejected before any healing receipt is minted.
  v_scene:=jsonb_set(v_scene,'{entities,1,x}','30'::jsonb,true);
  v_saved:=public.s02_scene_save_v1(
    v_room_row.room_code,v_room_row.invite_key,v_room_row.gm_key,
    '75200000-0000-4000-8000-000000000002',v_scene_revision,v_scene
  );
  IF v_saved->>'status'<>'saved' THEN RAISE EXCEPTION 'V5_HEALING_WORD_RANGE_SCENE_UPDATE_FAILED: %',v_saved; END IF;
  v_scene_revision:=(v_saved->>'revision')::bigint;
  v_turn_id:=gen_random_uuid();
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(initiative_state,'{turn_id}',to_jsonb(v_turn_id::text),true),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id
   RETURNING * INTO v_enc;
  UPDATE gm_combat.turn_economy
     SET turn_id=v_turn_id,action_used=false,bonus_action_used=false,reaction_used=false,
         action_spell_cast=false,bonus_action_spell_cast=false,leveled_spell_cast=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id AND actor_id=v_pc::text
   RETURNING * INTO v_turn;
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=jsonb_set(
       coalesce(sheet_snapshot,'{}'::jsonb),'{statBlock}',
       coalesce(sheet_snapshot->'statBlock','{}'::jsonb)||jsonb_build_object('creatureType','Humanoid'),true),
       state_revision=state_revision+1
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id AND actor_id='npc:bandit';
  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  v_marker:=format('[[BUYU_HEAL:%s:%s:%s:%s:1:1]]',
    v_pc::text,'npc:bandit','healing_word','healing_word_heal');
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm','Şifalı Söz (menzil testi). '||v_marker,'party');
  v_caught:=false;
  BEGIN
    PERFORM public.s02_roll_gm_spell_healing_v1(v_room_row.room_code,v_room_row.invite_key,0);
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='S02_SPELL_HEALING_TARGET_OUT_OF_RANGE' THEN v_caught:=true; ELSE RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_HEALING_WORD_DID_NOT_REJECT_TARGET_OUT_OF_RANGE'; END IF;

  -- Healing a Death Saves-enrolled PC restores active status, resets saves,
  -- and removes unconsciousness only when the Death Saves engine introduced it.
  SELECT * INTO v_binding FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc;
  v_skill_ranks:=coalesce(v_binding.approved_sheet->'s02SkillRanks','{}'::jsonb);
  -- Test-only fixture seeding uses the same transaction-scoped authorization flag
  -- that the authoritative Combat Owner sets while projecting HP/conditions.
  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  UPDATE public.dnd_players
     SET character=jsonb_set(
       jsonb_set(coalesce(character,'{}'::jsonb),'{hp}','0'::jsonb,true),
       '{conditions}',jsonb_build_array('Bilinçsiz'),true)
   WHERE id=v_pc AND room_id=v_room;
  PERFORM set_config('gm_combat.hp_write_authorized','off',true);
  SELECT character INTO v_char FROM public.dnd_players WHERE id=v_pc AND room_id=v_room;
  UPDATE gm_s02.bindings b
     SET approved_sheet=v_char||jsonb_build_object('s02SkillRanks',v_skill_ranks)
   WHERE b.room_id=v_room AND b.member_id=v_pc;
  SELECT * INTO v_binding FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc;
  UPDATE gm_combat.combatant_states
     SET hit_points=0,conditions=jsonb_build_array('Bilinçsiz'),
         sheet_snapshot=v_binding.approved_sheet,source_revision=v_binding.revision,
         state_revision=state_revision+1
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id AND actor_id=v_pc::text;
  INSERT INTO gm_death2014.states(room_id,member_id,status,successes,failures,revive_at,added_unconscious,revision)
  VALUES(v_room,v_pc,'dying',0,2,NULL,true,1)
  ON CONFLICT(member_id) DO UPDATE SET
    room_id=EXCLUDED.room_id,status='dying',successes=0,failures=2,
    revive_at=NULL,added_unconscious=true,revision=gm_death2014.states.revision+1;

  SELECT * INTO v_enc FROM gm_combat.encounters WHERE room_id=v_room AND status='active';
  v_result:=public.gm_v5_apply_combat_effects_v1(
    v_room,v_enc.world_id,v_enc.campaign_id,v_enc.encounter_id,v_enc.revision,v_gm,
    '62000000-0000-4000-8000-000000000204',
    '63000000-0000-4000-8000-000000000204',
    '64000000-0000-4000-8000-000000000204',
    'combat-heal:death-save-recovery',
    'sha256:'||repeat('4',64),
    jsonb_build_array(jsonb_build_object(
      'type','healing','target_actor_id',v_pc::text,'source_actor_id',v_pc::text,'amount',7
    ))
  );
  IF v_result->>'status'<>'committed' THEN
    RAISE EXCEPTION 'V5_DEATH_SAVE_HEALING_EFFECT_COMMIT_FAILED: %',v_result;
  END IF;
  SELECT * INTO v_death FROM gm_death2014.states WHERE room_id=v_room AND member_id=v_pc;
  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_enc.encounter_id AND actor_id=v_pc::text;
  SELECT (character->>'hp')::integer INTO v_hp FROM public.dnd_players WHERE room_id=v_room AND id=v_pc;
  IF v_death.status<>'active' OR v_death.successes<>0 OR v_death.failures<>0
     OR v_death.revive_at IS NOT NULL OR v_death.added_unconscious
     OR v_hp<>7 OR v_state.hit_points<>7
     OR v_state.conditions ? 'Bilinçsiz' THEN
    RAISE EXCEPTION 'V5_DEATH_SAVE_HEALING_DID_NOT_RECOVER_PC: death=%, hp=%, state=%',
      row_to_json(v_death),v_hp,row_to_json(v_state);
  END IF;
END;
$healing_spell$;
ROLLBACK;
