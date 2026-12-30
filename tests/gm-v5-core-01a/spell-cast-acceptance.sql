-- V5 atomic spell cast acceptance.
-- Runs only against the disposable mixed V4 + S-02 + V5 PostgreSQL fixture.
DO $spell_cast$
DECLARE
  v_room uuid := '16000000-0000-4000-8000-000000000001';
  v_gm uuid := '70000000-0000-4000-8000-000000000001';
  v_pc uuid := '16400000-0000-4000-8000-000000000001';
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_binding record;
  v_state gm_combat.combatant_states%ROWTYPE;
  v_order_index integer;
  v_turn_id uuid;
  v_test record;
  v_effects jsonb;
  v_attacks jsonb;
  v_result jsonb;
  v_duplicate jsonb;
  v_before_hp integer;
  v_after_hp integer;
  v_before_slots jsonb;
  v_before_concentration text;
  v_before_event_count integer;
  v_caught boolean;
  v_spellcasting jsonb;
  v_room_row public.dnd_rooms%ROWTYPE;
  v_s02_result jsonb;
  v_marker text;
  v_room_code text;
  v_room_invite text;
  v_spell_receipt_id uuid;
  v_engine_context jsonb;
  v_attempt integer;
  v_expected_roll_count integer;
  v_save_result jsonb;
  v_save_context jsonb;
  v_save_receipt_id uuid;
  v_save_effect_id text;
  v_expected_save_dc integer;
  v_expected_save_total integer;
  v_expected_save_bonus integer;
  v_expected_save_natural integer;
  v_expected_save_prof integer;
BEGIN
  IF to_regclass('gm_combat.spell_catalog_v1') IS NULL
     OR to_regprocedure('public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb)') IS NULL
     OR to_regprocedure('public.gm_v5_cast_spell_owner_v3(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb,uuid)') IS NULL
     OR to_regprocedure('public.gm_v5_cast_spell_owner_v3(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb,uuid)') IS NULL
     OR to_regprocedure('public.s02_roll_gm_spell_attack_v1(text,text,integer)') IS NULL
     OR to_regprocedure('public.gm_v5_get_spell_engine_context_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,uuid,uuid,text)') IS NULL
     OR to_regprocedure('public.gm_v5_get_spell_engine_context_v3(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,uuid,uuid,text)') IS NULL
     OR to_regprocedure('public.s02_roll_gm_spell_save_v1(text,text,integer)') IS NULL
     OR to_regprocedure('public.gm_v5_get_spell_save_receipt_context_v1(uuid,uuid,uuid,uuid,bigint,bigint)') IS NULL
     OR to_regprocedure('gm_combat.has_saving_throw_proficiency_2014(jsonb,text)') IS NULL
     OR to_regprocedure('gm_combat.saving_throw_bonus_2014(jsonb,text)') IS NULL
     OR to_regclass('gm_s02.spell_roll_receipts') IS NULL
     OR to_regprocedure('gm_combat.spell_slot_total_v1(text,text,integer,integer,jsonb)') IS NULL THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_RPC_SURFACE_MISSING';
  END IF;

  -- The migration imports verified 2014 catalogue recipes only, not review workpacks.
  IF (SELECT count(*) FROM gm_combat.spell_catalog_v1 WHERE status='verified' AND ruleset='dnd5e-2014')<90
     OR EXISTS(SELECT 1 FROM gm_combat.spell_catalog_v1 WHERE ruleset<>'dnd5e-2014' OR status<>'verified') THEN
    RAISE EXCEPTION 'V5_SPELL_CATALOG_VERIFICATION_OR_RULESET_INVALID';
  END IF;
  IF gm_combat.spell_slot_total_v1('Wizard',NULL,1,1,'{}'::jsonb)<>2
     OR gm_combat.spell_slot_total_v1('Paladin',NULL,2,1,'{}'::jsonb)<>2
     OR gm_combat.spell_slot_total_v1('Fighter','eldritch_knight',3,1,'{}'::jsonb)<>2
     OR gm_combat.spell_slot_total_v1('Fighter','eldritch_knight',19,4,'{}'::jsonb)<>2
     OR gm_combat.spell_slot_total_v1('Fighter','eldritch_knight',19,3,'{}'::jsonb)<>3
     OR gm_combat.spell_slot_total_v1('Rogue','arcane_trickster',16,4,'{}'::jsonb)<>1
     OR gm_combat.spell_slot_total_v1('Rogue','arcane_trickster',2,1,'{}'::jsonb)<>0
     OR gm_combat.spell_slot_total_v1('Warlock',NULL,17,5,'{}'::jsonb)<>4
     OR gm_combat.spell_slot_total_v1('Warlock',NULL,17,4,'{}'::jsonb)<>0 THEN
    RAISE EXCEPTION 'V5_2014_CLASS_SLOT_PROGRESSION_INVALID';
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND status='active' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'V5_SPELL_CAST_ACTIVE_ENCOUNTER_MISSING'; END IF;

  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room AND member_id=v_pc FOR UPDATE;
  IF NOT FOUND OR v_binding.revision IS DISTINCT FROM v_binding.approved_revision
     OR v_binding.approved_sheet->>'class'<>'Wizard' THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_APPROVED_PC_FIXTURE_INVALID';
  END IF;

  -- Make PC 1 the authoritative current actor for this isolated acceptance path.
  SELECT (entry.ordinality-1)::integer INTO v_order_index
    FROM jsonb_array_elements(v_encounter.initiative_state->'order')
      WITH ORDINALITY AS entry(value,ordinality)
   WHERE entry.value->>'actor_id'=v_pc::text;
  IF v_order_index IS NULL THEN RAISE EXCEPTION 'V5_SPELL_CAST_PC_MISSING_FROM_INITIATIVE'; END IF;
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
   WHERE encounter_id=v_encounter.encounter_id AND room_id=v_room
   RETURNING * INTO v_encounter;

  UPDATE gm_combat.turn_economy
     SET turn_id=v_turn_id,actor_id=v_pc::text,turn_index=v_order_index,
         action_used=false,bonus_action_used=false,reaction_used=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE encounter_id=v_encounter.encounter_id AND room_id=v_room
   RETURNING * INTO v_turn;
  IF NOT FOUND THEN RAISE EXCEPTION 'V5_SPELL_CAST_TURN_ECONOMY_FIXTURE_MISSING'; END IF;

  -- A synthetic test catalogue recipe exercises bonus-action and concentration
  -- transitions without claiming those effect types are enabled in production.
  FOR v_test IN
    SELECT * FROM (VALUES
      ('test_bonus_cantrip','Test bonus action cantrip',0,'bonus_action',false,
       'test_bonus_attack','test_bonus_damage','acid','1d6'),
      ('test_concentration_cantrip','Test concentration cantrip',0,'action',true,
       'test_concentration_attack','test_concentration_damage','cold','1d6'),
      ('test_concentration_cantrip_2','Test replacement concentration cantrip',0,'action',true,
       'test_concentration_attack_2','test_concentration_damage_2','cold','1d6'),
      ('test_rollback_spell','Test rollback spell',1,'action',true,
       'test_rollback_attack','test_rollback_damage','necrotic','1d8')
    ) AS test(spell_id,name_tr,spell_level,casting_time_kind,concentration,
              attack_effect_id,damage_effect_id,damage_type,damage_dice)
  LOOP
    INSERT INTO gm_combat.spell_catalog_v1(
      spell_id,name_tr,spell_level,casting_time_kind,concentration,ritual,
      components,material,effect_recipes,status,ruleset
    ) VALUES (
      v_test.spell_id,v_test.name_tr,v_test.spell_level,v_test.casting_time_kind,
      v_test.concentration,false,
      jsonb_build_object('verbal',true,'somatic',true,'material',false),
      jsonb_build_object('required',false,'description_tr',NULL,'cost_gp',NULL,'consumed',false),
      jsonb_build_array(
        jsonb_build_object(
          'effect_id',v_test.attack_effect_id,'kind','attack',
          'trigger',jsonb_build_object('event_type','spell_cast','actor_role','caster','activation','automatic'),
          'target',jsonb_build_object('entity_type','creature','role','selected_target',
            'count',jsonb_build_object('minimum',1,'maximum',1,'unit','creatures'),
            'range',NULL,'area',NULL),
          'attack',jsonb_build_object('type','ranged_spell_attack','attacks_per_cast',1)
        ),
        jsonb_build_object(
          'effect_id',v_test.damage_effect_id,'kind','damage',
          'trigger',jsonb_build_object('event_type','attack_resolved','actor_role','attacker',
            'activation','automatic',
            'conditions',jsonb_build_object('attack_outcome','hit','saving_throw_outcome',NULL,
              'movement',NULL,'area',NULL,'resource',NULL,'check_kind',NULL,'use_count',NULL),
            'armed_by_effect_id',v_test.attack_effect_id,'consume_on_trigger',true),
          'target',jsonb_build_object('entity_type','creature','role','original_target',
            'count',NULL,'range',NULL,'area',NULL),
          'damage',jsonb_build_object('dice',v_test.damage_dice,'type',v_test.damage_type,
            'per_slot_level',NULL,'per_character_level','[]'::jsonb,'on_hit',NULL)
        )
      ),
      'verified','dnd5e-2014'
    )
    ON CONFLICT(spell_id) DO UPDATE SET
      name_tr=EXCLUDED.name_tr,spell_level=EXCLUDED.spell_level,
      casting_time_kind=EXCLUDED.casting_time_kind,concentration=EXCLUDED.concentration,
      components=EXCLUDED.components,material=EXCLUDED.material,
      effect_recipes=EXCLUDED.effect_recipes,status='verified',ruleset='dnd5e-2014';
  END LOOP;

  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id='npc:bandit';
  IF NOT FOUND OR v_state.hit_points<>11 OR v_state.armor_class<>12 THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_BANDIT_FIXTURE_INVALID: %',row_to_json(v_state);
  END IF;
  -- Keep the target alive for the later second-slot acceptance case.
  UPDATE gm_combat.combatant_states
     SET hit_points=100,maximum_hit_points=100
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id='npc:bandit';
  v_before_hp:=100;
  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  v_room_code:=v_room_row.room_code;
  v_room_invite:=v_room_row.invite_key;
  -- S-02 member() resolves auth.uid() through bindings.user_id, not player.id.
  PERFORM set_config('request.jwt.claim.sub','71000000-0000-4000-8000-000000000001',true);

  -- S-02 performs the d20 and damage rolls from the verified 2014 recipe.
  FOR v_attempt IN 1..10 LOOP
    v_marker:=format('[[BUYU_SALDIRISI:%s:%s:%s:%s:1:necrotic:advantage]]',
      v_pc::text,'npc:bandit','inflict_wounds','inflict_wounds_attack');
    INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
    VALUES(v_room,v_room_row.turn_no-1,NULL,'gm','Yara Aç. '||v_marker,'party');
    v_s02_result:=public.s02_roll_gm_spell_attack_v1(v_room_code,v_room_invite,0);
    EXIT WHEN (v_s02_result->'result'->>'hit')::boolean;
  END LOOP;
  IF v_s02_result->'result'->>'roll_kind'<>'spell_attack'
     OR NOT coalesce((v_s02_result->'result'->>'hit')::boolean,false)
     OR jsonb_array_length(v_s02_result->'result'->'dice')<>2
     OR jsonb_array_length(v_s02_result->'result'->'damage_dice')=0
     OR (v_s02_result->'result'->>'damage_dice_total')::integer<>
        (SELECT coalesce(sum(value::integer),0)
           FROM jsonb_array_elements_text(v_s02_result->'result'->'damage_dice') dice(value)) THEN
    RAISE EXCEPTION 'S02_SPELL_ATTACK_ROLL_RECEIPT_INVALID: %',v_s02_result;
  END IF;
  v_spell_receipt_id:=(v_s02_result->>'receipt_id')::uuid;
  v_expected_roll_count:=CASE WHEN (v_s02_result->'result'->>'hit')::boolean THEN 2 ELSE 1 END;

  -- The real S-02 receipt, approved character sheet, live turn, and target
  -- snapshots must be readable by the Spell Engine without mutating combat.
  v_engine_context:=public.gm_v5_get_spell_engine_context_v3(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_binding.revision,v_turn.revision,
    v_pc,'inflict_wounds',1,v_spell_receipt_id,
    '67000000-0000-4000-8000-000000000001',
    'sha256:'||repeat('c',64)
  );
  IF v_engine_context->>'status'<>'ready'
     OR v_engine_context->'catalog_row'->>'spell_id'<>'inflict_wounds'
     OR v_engine_context->'receipt'->>'id' IS DISTINCT FROM v_spell_receipt_id::text
     OR v_engine_context->'target_state'->>'actor_id' IS DISTINCT FROM 'npc:bandit'
     OR jsonb_array_length(v_engine_context->'roll_receipts') <> v_expected_roll_count
     OR EXISTS (
       SELECT 1 FROM jsonb_array_elements(v_engine_context->'roll_receipts') r
        WHERE r->>'target_id'<>'npc:bandit'
          OR (r->>'target_state_revision')::bigint <>
             (v_engine_context->'target_state'->>'state_revision')::bigint
          OR r->>'spell_id'<>'inflict_wounds'
          OR (r->>'encounter_revision')::bigint<>v_encounter.revision
          OR (r->>'sheet_revision')::bigint<>v_binding.revision
     ) THEN
    RAISE EXCEPTION 'V5_SPELL_ENGINE_CONTEXT_READ_FAILED: %',v_engine_context;
  END IF;

  UPDATE gm_s02.spell_roll_receipts SET turn_no=turn_no+1
   WHERE parent_receipt_id=v_spell_receipt_id AND kind='attack';
  v_engine_context:=public.gm_v5_get_spell_engine_context_v3(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_binding.revision,v_turn.revision,
    v_pc,'inflict_wounds',1,v_spell_receipt_id,
    '67000000-0000-4000-8000-000000000001','sha256:'||repeat('c',64)
  );
  IF v_engine_context->>'status'<>'conflict'
     OR v_engine_context->>'error_code'<>'SPELL_ROLL_RECEIPT_PROVENANCE_MISMATCH' THEN
    RAISE EXCEPTION 'V5_SPELL_CONTEXT_TURN_BINDING_NOT_ENFORCED: %',v_engine_context;
  END IF;
  UPDATE gm_s02.spell_roll_receipts
     SET turn_no=(SELECT turn_no FROM gm_s02.receipts WHERE id=v_spell_receipt_id)
   WHERE parent_receipt_id=v_spell_receipt_id AND kind='attack';

  UPDATE gm_s02.spell_roll_receipts SET dice='[20]'::jsonb
   WHERE parent_receipt_id=v_spell_receipt_id AND kind='damage';
  v_engine_context:=public.gm_v5_get_spell_engine_context_v3(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_binding.revision,v_turn.revision,
    v_pc,'inflict_wounds',1,v_spell_receipt_id,
    '67000000-0000-4000-8000-000000000001','sha256:'||repeat('c',64)
  );
  IF v_engine_context->>'status'<>'conflict'
     OR v_engine_context->>'error_code'<>'SPELL_ROLL_DAMAGE_SNAPSHOT_MISMATCH' THEN
    RAISE EXCEPTION 'V5_SPELL_CONTEXT_DAMAGE_DICE_BINDING_NOT_ENFORCED: %',v_engine_context;
  END IF;
  UPDATE gm_s02.spell_roll_receipts r
     SET dice=coalesce(parent.result->'damage_dice','[]'::jsonb)
    FROM gm_s02.receipts parent
   WHERE r.parent_receipt_id=v_spell_receipt_id
     AND parent.id=r.parent_receipt_id AND r.kind='damage';

  -- An active Rage blocks the complete spell owner route, including spells
  -- carrying a valid S-02 attack receipt. Rejection must spend no slot/action,
  -- consume no receipt and emit no domain event.
  UPDATE gm_combat.combatant_states
     SET resource_snapshot=coalesce(resource_snapshot,'{}'::jsonb)
       || jsonb_build_object('barbarian_rage',jsonb_build_object(
            'active',true,'benefits_active',true,'damage_bonus',2))
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_pc::text;
  SELECT coalesce(character->'spellcasting'->'usedSlots','{}'::jsonb)
    INTO v_before_slots FROM public.dnd_players
   WHERE id=v_pc AND room_id=v_room;
  SELECT count(*) INTO v_before_event_count
    FROM gm_combat.domain_events WHERE room_id=v_room;
  v_result:=public.gm_v5_cast_spell_owner_v3(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_binding.revision,v_turn.revision,
    v_gm,v_pc,
    '62000000-0000-4000-8000-000000000120',
    '63000000-0000-4000-8000-000000000120',
    '64000000-0000-4000-8000-000000000120',
    'spell-cast:rage-blocked:acceptance-01',
    'sha256:'||repeat('f',64),
    'inflict_wounds',1,true,'[]'::jsonb,'[]'::jsonb,v_spell_receipt_id
  );
  IF v_result->>'status'<>'rejected'
     OR v_result->>'error_code'<>'SPELL_CAST_WHILE_RAGING' THEN
    RAISE EXCEPTION 'V5_RAGE_DID_NOT_BLOCK_SPELL_CAST: %',v_result;
  END IF;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  SELECT character->'spellcasting' INTO v_spellcasting
    FROM public.dnd_players WHERE id=v_pc AND room_id=v_room;
  IF coalesce(v_spellcasting->'usedSlots','{}'::jsonb) IS DISTINCT FROM v_before_slots
     OR v_turn.action_used OR v_turn.bonus_action_used
     OR (SELECT count(*) FROM gm_combat.domain_events WHERE room_id=v_room)<>v_before_event_count
     OR EXISTS(SELECT 1 FROM gm_s02.receipts
       WHERE id=v_spell_receipt_id AND spell_cast_applied_at IS NOT NULL) THEN
    RAISE EXCEPTION 'V5_RAGE_REJECTED_CAST_SPENT_RESOURCES_OR_RECEIPT';
  END IF;
  UPDATE gm_combat.combatant_states
     SET resource_snapshot=coalesce(resource_snapshot,'{}'::jsonb)-'barbarian_rage'
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_pc::text;

  -- The old GM-attested route must not bypass S-02 for an immediate spell attack.
  v_result:=public.gm_v5_cast_spell_owner_v3(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_binding.revision,v_turn.revision,
    v_gm,v_pc,
    '62000000-0000-4000-8000-000000000109',
    '63000000-0000-4000-8000-000000000109',
    '64000000-0000-4000-8000-000000000109',
    'spell-cast:raw-attack-without-receipt',
    'sha256:'||repeat('9',64),
    'inflict_wounds',1,true,
    jsonb_build_array(jsonb_build_object(
      'effect_id','inflict_wounds_attack','attack_instance_id','inflict_wounds_attack:attack:1',
      'target_actor_id','npc:bandit','natural',20,'total',999
    )),
    jsonb_build_array(jsonb_build_object(
      'effect_id','inflict_wounds_damage','target_actor_id','npc:bandit',
      'amount',999,'damage_type','necrotic','attack_instance_id','inflict_wounds_attack:attack:1'
    )),
    NULL
  );
  IF v_result->>'status'<>'rejected'
     OR v_result->>'error_code'<>'S02_SPELL_ATTACK_RECEIPT_REQUIRED' THEN
    RAISE EXCEPTION 'V5_RAW_SPELL_ATTACK_TOTALS_BYPASSED_S02: %',v_result;
  END IF;

  -- Same message/marker returns the same receipt; it does not roll again.
  v_duplicate:=public.s02_roll_gm_spell_attack_v1(v_room_code,v_room_invite,0);
  IF v_duplicate->>'receipt_id' IS DISTINCT FROM v_s02_result->>'receipt_id'
     OR v_duplicate->'result' IS DISTINCT FROM v_s02_result->'result' THEN
    RAISE EXCEPTION 'S02_SPELL_ATTACK_DUPLICATE_REROLLED: %',v_duplicate;
  END IF;

  -- The owner receives only the receipt ID. Client/GM totals are empty.
  v_attacks:='[]'::jsonb;
  v_effects:='[]'::jsonb;
  v_result:=public.gm_v5_cast_spell_owner_v3(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_binding.revision,v_turn.revision,
    v_gm,v_pc,
    '62000000-0000-4000-8000-000000000101',
    '63000000-0000-4000-8000-000000000101',
    '64000000-0000-4000-8000-000000000101',
    'spell-cast:inflict-wounds:acceptance-01',
    'sha256:'||repeat('a',64),
    'inflict_wounds',1,true,v_attacks,v_effects,v_spell_receipt_id
  );
  IF v_result->>'status'<>'committed'
     OR v_result->>'spell_id'<>'inflict_wounds'
     OR (v_result->>'resulting_revision')::bigint<>v_encounter.revision+2
     OR jsonb_array_length(v_result->'committed_event_ids')<>2 THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_ATOMIC_COMMIT_FAILED: %',v_result;
  END IF;

  SELECT character->'spellcasting' INTO v_spellcasting
    FROM public.dnd_players WHERE id=v_pc AND room_id=v_room;
  IF (v_spellcasting->'usedSlots'->>'1')::integer<>1
     OR v_spellcasting->>'concentration'<>'' THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_SLOT_OR_NONCONCENTRATION_STATE_INVALID: %',v_spellcasting;
  END IF;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE encounter_id=v_encounter.encounter_id AND room_id=v_room;
  IF NOT v_turn.action_used OR NOT v_turn.leveled_spell_cast
     OR v_turn.bonus_action_spell_cast OR v_turn.bonus_action_used THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_ACTION_ECONOMY_NOT_COMMITTED: %',row_to_json(v_turn);
  END IF;
  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id='npc:bandit';
  IF v_state.hit_points<>greatest(0,v_before_hp-(v_s02_result->'result'->>'damage_total')::integer) THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_FOLLOWUP_DAMAGE_NOT_ATOMICALLY_APPLIED: %',row_to_json(v_state);
  END IF;
  IF EXISTS (
     SELECT 1 FROM gm_s02.spell_roll_receipts r
      WHERE r.parent_receipt_id=v_spell_receipt_id
        AND (r.operation_id IS DISTINCT FROM '63000000-0000-4000-8000-000000000101'::uuid
          OR r.request_digest IS DISTINCT FROM 'sha256:'||repeat('a',64)
          OR r.applied_at IS NULL)
   ) OR (SELECT count(*) FROM gm_s02.spell_roll_receipts
          WHERE parent_receipt_id=v_spell_receipt_id) <> v_expected_roll_count THEN
     RAISE EXCEPTION 'V5_TYPED_SPELL_ROLLS_NOT_BOUND_TO_OPERATION';
   END IF;
   -- The persisted receipt shape admits target-bound typed 2014 saving throws.
   SELECT * INTO v_state FROM gm_combat.combatant_states
    WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id='npc:bandit';
   INSERT INTO gm_s02.spell_roll_receipts(
     parent_receipt_id,room_id,member_id,encounter_id,encounter_revision,
     sheet_revision,turn_no,spell_id,effect_id,kind,scope,target_actor_id,
     target_state_revision,ability,save_dc,natural_roll,total,dice,success,

     caster_member_id,caster_sheet_revision,caster_state_revision
   ) VALUES (
     v_spell_receipt_id,v_room,v_pc,v_encounter.encounter_id,v_encounter.revision,
     v_binding.revision,(SELECT turn_no FROM public.dnd_rooms WHERE id=v_room),
     'inflict_wounds','save_receipt_contract_test','saving_throw','target',
     'npc:bandit',v_state.state_revision,'dex',12,14,15,'[14]'::jsonb,true,

     v_pc,v_binding.revision,

     (SELECT state_revision FROM gm_combat.combatant_states

       WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc::text)

     );
   IF NOT EXISTS (
     SELECT 1 FROM gm_s02.spell_roll_receipts
      WHERE parent_receipt_id=v_spell_receipt_id
        AND kind='saving_throw' AND effect_id='save_receipt_contract_test'
        AND ability='dex' AND save_dc=12 AND success=true
        AND target_actor_id='npc:bandit'
   ) THEN RAISE EXCEPTION 'V5_TYPED_SPELL_SAVE_RECEIPT_NOT_STORED'; END IF;
   DELETE FROM gm_s02.spell_roll_receipts
    WHERE parent_receipt_id=v_spell_receipt_id AND effect_id='save_receipt_contract_test';

  IF v_result->>'roll_authority'<>'s02_server'
     OR v_result->>'s02_spell_receipt_id' IS DISTINCT FROM v_spell_receipt_id::text THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_DID_NOT_BIND_S02_RECEIPT: %',v_result;
  END IF;
  IF NOT EXISTS(SELECT 1 FROM gm_combat.domain_events
      WHERE operation_id='63000000-0000-4000-8000-000000000101'
        AND event_type='combat.spell.cast')
     OR NOT EXISTS(SELECT 1 FROM gm_combat.transactional_outbox o
       JOIN gm_combat.domain_events e ON e.event_id=o.event_id
      WHERE e.operation_id='63000000-0000-4000-8000-000000000101'
        AND o.topic='combat.spell.cast') THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_EVENT_OR_OUTBOX_MISSING';
  END IF;

  -- Typed child replay must reject a changed turn binding.
  UPDATE gm_s02.spell_roll_receipts SET turn_no=turn_no+1
   WHERE parent_receipt_id=v_spell_receipt_id AND kind='attack';
  v_duplicate:=public.gm_v5_cast_spell_owner_v3(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_binding.revision,v_turn.revision,v_gm,v_pc,
    '62000000-0000-4000-8000-000000000101','63000000-0000-4000-8000-000000000101',
    '65000000-0000-4000-8000-000000000101','spell-cast:inflict-wounds:acceptance-01',
    'sha256:'||repeat('a',64),'inflict_wounds',1,true,'[]'::jsonb,'[]'::jsonb,v_spell_receipt_id
  );
  IF v_duplicate->>'status'<>'conflict'
     OR v_duplicate->>'error_code'<>'S02_SPELL_ATTACK_TYPED_PROVENANCE_INVALID' THEN
    RAISE EXCEPTION 'V5_TYPED_SPELL_ATTACK_TURN_BINDING_NOT_ENFORCED: %',v_duplicate;
  END IF;
  UPDATE gm_s02.spell_roll_receipts SET turn_no=(SELECT turn_no FROM gm_s02.receipts WHERE id=v_spell_receipt_id)
   WHERE parent_receipt_id=v_spell_receipt_id AND kind='attack';

  UPDATE gm_s02.spell_roll_receipts SET room_id=gen_random_uuid()
   WHERE parent_receipt_id=v_spell_receipt_id AND kind='attack';
  v_duplicate:=public.gm_v5_cast_spell_owner_v3(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_binding.revision,v_turn.revision,v_gm,v_pc,
    '62000000-0000-4000-8000-000000000101','63000000-0000-4000-8000-000000000101',
    '65000000-0000-4000-8000-000000000101','spell-cast:inflict-wounds:acceptance-01',
    'sha256:'||repeat('a',64),'inflict_wounds',1,true,'[]'::jsonb,'[]'::jsonb,v_spell_receipt_id
  );
  IF v_duplicate->>'status'<>'conflict'
     OR v_duplicate->>'error_code'<>'S02_SPELL_ATTACK_TYPED_PROVENANCE_INVALID' THEN
    RAISE EXCEPTION 'V5_TYPED_SPELL_ATTACK_ROOM_BINDING_NOT_ENFORCED: %',v_duplicate;
  END IF;
  UPDATE gm_s02.spell_roll_receipts
     SET room_id=(SELECT room_id FROM gm_s02.receipts WHERE id=v_spell_receipt_id)
   WHERE parent_receipt_id=v_spell_receipt_id AND kind='attack';

  UPDATE gm_s02.spell_roll_receipts SET dice='[20]'::jsonb
   WHERE parent_receipt_id=v_spell_receipt_id AND kind='damage';
  v_duplicate:=public.gm_v5_cast_spell_owner_v3(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_binding.revision,v_turn.revision,v_gm,v_pc,
    '62000000-0000-4000-8000-000000000101','63000000-0000-4000-8000-000000000101',
    '65000000-0000-4000-8000-000000000101','spell-cast:inflict-wounds:acceptance-01',
    'sha256:'||repeat('a',64),'inflict_wounds',1,true,'[]'::jsonb,'[]'::jsonb,v_spell_receipt_id
  );
  IF v_duplicate->>'status'<>'conflict'
     OR v_duplicate->>'error_code'<>'S02_SPELL_DAMAGE_TYPED_PROVENANCE_INVALID' THEN
    RAISE EXCEPTION 'V5_TYPED_SPELL_DAMAGE_DICE_BINDING_NOT_ENFORCED: %',v_duplicate;
  END IF;
  UPDATE gm_s02.spell_roll_receipts r
     SET dice=coalesce(parent.result->'damage_dice','[]'::jsonb)
    FROM gm_s02.receipts parent
   WHERE r.parent_receipt_id=v_spell_receipt_id
     AND parent.id=r.parent_receipt_id AND r.kind='damage';

  -- Idempotent replay returns the exact result and never consumes another slot,
  -- action or hit point.
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND status='active';
  SELECT * INTO v_binding FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE encounter_id=v_encounter.encounter_id AND room_id=v_room;
  v_duplicate:=public.gm_v5_cast_spell_owner_v3(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_binding.revision,v_turn.revision,
    v_gm,v_pc,
    '62000000-0000-4000-8000-000000000101',
    '63000000-0000-4000-8000-000000000101',
    '65000000-0000-4000-8000-000000000101',
    'spell-cast:inflict-wounds:acceptance-01',
    'sha256:'||repeat('a',64),
    'inflict_wounds',1,true,'[]'::jsonb,'[]'::jsonb,v_spell_receipt_id
  );
  IF v_duplicate->>'status'<>'duplicate'
     OR v_duplicate->>'result_id' IS DISTINCT FROM v_result->>'result_id' THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_IDEMPOTENT_REPLAY_INVALID: %',v_duplicate;
  END IF;
  v_duplicate:=public.gm_v5_cast_spell_owner_v3(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_binding.revision,v_turn.revision,
    v_gm,v_pc,
    '62000000-0000-4000-8000-000000000110',
    '63000000-0000-4000-8000-000000000110',
    '65000000-0000-4000-8000-000000000110',
    'spell-cast:reuse-spell-receipt',
    'sha256:'||repeat('b',64),
    'inflict_wounds',1,true,'[]'::jsonb,'[]'::jsonb,v_spell_receipt_id
  );
  IF v_duplicate->>'status'<>'conflict'
     OR v_duplicate->>'error_code'<>'S02_SPELL_ATTACK_RECEIPT_ALREADY_CONSUMED' THEN
    RAISE EXCEPTION 'V5_SPELL_RECEIPT_REUSED_BY_DIFFERENT_OPERATION: %',v_duplicate;
  END IF;
  SELECT character->'spellcasting' INTO v_spellcasting
    FROM public.dnd_players WHERE id=v_pc AND room_id=v_room;
  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id='npc:bandit';
  IF (v_spellcasting->'usedSlots'->>'1')::integer<>1
     OR v_state.hit_points<>greatest(0,v_before_hp-(v_s02_result->'result'->>'damage_total')::integer) THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_IDEMPOTENT_REPLAY_DOUBLE_APPLIED';
  END IF;

  -- Spend the Wizard's second level-1 slot on a new turn. The zero damage
  -- amount keeps the bandit fixture stable while still testing resource commit.
  v_turn_id:=gen_random_uuid();
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(initiative_state,'{turn_id}',to_jsonb(v_turn_id::text),true),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE encounter_id=v_encounter.encounter_id AND room_id=v_room
   RETURNING * INTO v_encounter;
  UPDATE gm_combat.turn_economy
     SET turn_id=v_turn_id,action_used=false,bonus_action_used=false,reaction_used=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE encounter_id=v_encounter.encounter_id AND room_id=v_room
   RETURNING * INTO v_turn;
  -- A second distinct GM marker gets its own server roll receipt on the new turn.
  SELECT * INTO v_room_row FROM public.dnd_rooms WHERE id=v_room;
  v_marker:=format('[[BUYU_SALDIRISI:%s:%s:%s:%s:1:necrotic:advantage]]',
    v_pc::text,'npc:bandit','inflict_wounds','inflict_wounds_attack');
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm','Yara Aç. '||v_marker,'party');
  v_s02_result:=public.s02_roll_gm_spell_attack_v1(v_room_code,v_room_invite,0);
  IF v_s02_result->'result'->>'roll_kind'<>'spell_attack' THEN
    RAISE EXCEPTION 'S02_SECOND_SLOT_SPELL_RECEIPT_INVALID: %',v_s02_result;
  END IF;
  v_spell_receipt_id:=(v_s02_result->>'receipt_id')::uuid;
  v_result:=public.gm_v5_cast_spell_owner_v3(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_binding.revision,v_turn.revision,
    v_gm,v_pc,
    '62000000-0000-4000-8000-000000000108',
    '63000000-0000-4000-8000-000000000108',
    '64000000-0000-4000-8000-000000000108',
    'spell-cast:inflict-wounds:second-slot',
    'sha256:'||repeat('8',64),
    'inflict_wounds',1,true,'[]'::jsonb,'[]'::jsonb,v_spell_receipt_id
  );
  IF v_result->>'status'<>'committed' THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_SECOND_SLOT_COMMIT_FAILED: %',v_result;
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters WHERE room_id=v_room AND status='active';
  SELECT * INTO v_binding FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE encounter_id=v_encounter.encounter_id AND room_id=v_room;
  SELECT character->'spellcasting' INTO v_spellcasting
    FROM public.dnd_players WHERE id=v_pc AND room_id=v_room;
  IF (v_spellcasting->'usedSlots'->>'1')::integer<>2 THEN
    RAISE EXCEPTION 'V5_WIZARD_LEVEL_ONE_SECOND_SLOT_NOT_CONSUMED: %',v_spellcasting;
  END IF;

  -- No available first-level slot must fail closed before spending action or revision.
  v_result:=public.gm_v5_cast_spell_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_binding.revision,v_turn.revision,
    v_gm,v_pc,
    '62000000-0000-4000-8000-000000000102',
    '63000000-0000-4000-8000-000000000102',
    '64000000-0000-4000-8000-000000000102',
    'spell-cast:inflict-wounds:acceptance-02',
    'sha256:'||repeat('b',64),
    'inflict_wounds',1,true,v_attacks,v_effects
  );
  IF v_result->>'error_code'<>'NO_SPELL_SLOT_AVAILABLE' THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_EMPTY_SLOT_WAS_NOT_REJECTED: %',v_result;
  END IF;

  -- Begin a fresh turn; bonus-action cantrip sets the BA spell marker, not action.
  v_turn_id:=gen_random_uuid();
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(initiative_state,'{turn_id}',to_jsonb(v_turn_id::text),true),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE encounter_id=v_encounter.encounter_id AND room_id=v_room
   RETURNING * INTO v_encounter;
  UPDATE gm_combat.turn_economy
     SET turn_id=v_turn_id,action_used=false,bonus_action_used=false,reaction_used=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE encounter_id=v_encounter.encounter_id AND room_id=v_room
   RETURNING * INTO v_turn;

  v_attacks:=jsonb_build_array(jsonb_build_object(
    'effect_id','test_bonus_attack','attack_instance_id','test_bonus_attack:attack:1',
    'target_actor_id','npc:bandit','natural',13,'total',15
  ));
  v_effects:=jsonb_build_array(jsonb_build_object(
    'effect_id','test_bonus_damage','target_actor_id','npc:bandit','amount',1,
    'damage_type','acid','attack_instance_id','test_bonus_attack:attack:1'
  ));
  v_result:=public.gm_v5_cast_spell_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_binding.revision,v_turn.revision,
    v_gm,v_pc,
    '62000000-0000-4000-8000-000000000103',
    '63000000-0000-4000-8000-000000000103',
    '64000000-0000-4000-8000-000000000103',
    'spell-cast:test-bonus-cantrip-01',
    'sha256:'||repeat('c',64),
    'test_bonus_cantrip',0,true,v_attacks,v_effects
  );
  IF v_result->>'status'<>'committed' THEN
    RAISE EXCEPTION 'V5_BONUS_ACTION_CANTRIP_COMMIT_FAILED: %',v_result;
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND status='active';
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE encounter_id=v_encounter.encounter_id AND room_id=v_room;
  IF v_turn.action_used OR NOT v_turn.bonus_action_used
     OR NOT v_turn.bonus_action_spell_cast OR v_turn.leveled_spell_cast
     OR v_turn.action_spell_cast THEN
    RAISE EXCEPTION 'V5_BONUS_ACTION_SPELL_MARKERS_INVALID: %',row_to_json(v_turn);
  END IF;

  -- A leveled action spell after a BA spell is prohibited, but an action cantrip is allowed.
  SELECT character->'spellcasting' INTO v_spellcasting
    FROM public.dnd_players WHERE id=v_pc AND room_id=v_room;
  UPDATE public.dnd_players
     SET character=jsonb_set(character,'{spellcasting,usedSlots}','{}'::jsonb,true)
   WHERE id=v_pc AND room_id=v_room;
  SELECT * INTO v_binding FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc;
  v_attacks:=jsonb_build_array(jsonb_build_object(
    'effect_id','inflict_wounds_attack','attack_instance_id','inflict_wounds_attack:attack:1',
    'target_actor_id','npc:bandit','natural',13,'total',15
  ));
  v_effects:=jsonb_build_array(jsonb_build_object(
    'effect_id','inflict_wounds_damage','target_actor_id','npc:bandit','amount',1,
    'damage_type','necrotic','attack_instance_id','inflict_wounds_attack:attack:1'
  ));
  v_result:=public.gm_v5_cast_spell_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_binding.revision,v_turn.revision,
    v_gm,v_pc,
    '62000000-0000-4000-8000-000000000104',
    '63000000-0000-4000-8000-000000000104',
    '64000000-0000-4000-8000-000000000104',
    'spell-cast:restricted-levelled-after-ba',
    'sha256:'||repeat('d',64),
    'inflict_wounds',1,true,v_attacks,v_effects
  );
  IF v_result->>'error_code'<>'BONUS_ACTION_SPELL_RESTRICTION' THEN
    RAISE EXCEPTION 'V5_BONUS_ACTION_LEVELLED_SPELL_RESTRICTION_MISSING: %',v_result;
  END IF;

  -- Same turn: an action cantrip is legal and a concentration cantrip may replace
  -- the previous concentration marker atomically.
  v_attacks:=jsonb_build_array(jsonb_build_object(
    'effect_id','test_concentration_attack','attack_instance_id','test_concentration_attack:attack:1',
    'target_actor_id','npc:bandit','natural',13,'total',15
  ));
  v_effects:=jsonb_build_array(jsonb_build_object(
    'effect_id','test_concentration_damage','target_actor_id','npc:bandit','amount',1,
    'damage_type','cold','attack_instance_id','test_concentration_attack:attack:1'
  ));
  v_result:=public.gm_v5_cast_spell_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_binding.revision,v_turn.revision,
    v_gm,v_pc,
    '62000000-0000-4000-8000-000000000105',
    '63000000-0000-4000-8000-000000000105',
    '64000000-0000-4000-8000-000000000105',
    'spell-cast:test-concentration-cantrip-01',
    'sha256:'||repeat('e',64),
    'test_concentration_cantrip',0,true,v_attacks,v_effects
  );
  IF v_result->>'status'<>'committed' THEN
    RAISE EXCEPTION 'V5_ACTION_CANTRIP_AFTER_BA_SPELL_FAILED: %',v_result;
  END IF;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE encounter_id=v_encounter.encounter_id AND room_id=v_room;
  IF NOT v_turn.action_spell_cast THEN
    RAISE EXCEPTION 'V5_ACTION_CANTRIP_DID_NOT_SET_ACTION_SPELL_MARKER';
  END IF;
  SELECT character->'spellcasting' INTO v_spellcasting
    FROM public.dnd_players WHERE id=v_pc AND room_id=v_room;
  IF v_spellcasting->>'concentration'<>'test_concentration_cantrip' THEN
    RAISE EXCEPTION 'V5_CONCENTRATION_MARKER_NOT_SET';
  END IF;

  -- New turn, then a second concentration spell replaces the first marker.
  v_turn_id:=gen_random_uuid();
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(initiative_state,'{turn_id}',to_jsonb(v_turn_id::text),true),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE encounter_id=v_encounter.encounter_id AND room_id=v_room
   RETURNING * INTO v_encounter;
  UPDATE gm_combat.turn_economy
     SET turn_id=v_turn_id,action_used=false,bonus_action_used=false,reaction_used=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE encounter_id=v_encounter.encounter_id AND room_id=v_room
   RETURNING * INTO v_turn;
  v_attacks:=jsonb_build_array(jsonb_build_object(
    'effect_id','test_concentration_attack_2','attack_instance_id','test_concentration_attack_2:attack:1',
    'target_actor_id','npc:bandit','natural',13,'total',15
  ));
  v_effects:=jsonb_build_array(jsonb_build_object(
    'effect_id','test_concentration_damage_2','target_actor_id','npc:bandit','amount',1,
    'damage_type','cold','attack_instance_id','test_concentration_attack_2:attack:1'
  ));
  v_result:=public.gm_v5_cast_spell_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_binding.revision,v_turn.revision,
    v_gm,v_pc,
    '62000000-0000-4000-8000-000000000106',
    '63000000-0000-4000-8000-000000000106',
    '64000000-0000-4000-8000-000000000106',
    'spell-cast:test-concentration-cantrip-02',
    'sha256:'||repeat('f',64),
    'test_concentration_cantrip_2',0,true,v_attacks,v_effects
  );
  IF v_result->>'status'<>'committed'
     OR v_result->'receipt'->>'replaced_concentration'<>'test_concentration_cantrip' THEN
    RAISE EXCEPTION 'V5_CONCENTRATION_REPLACEMENT_NOT_COMMITTED: %',v_result;
  END IF;
  SELECT character->'spellcasting' INTO v_spellcasting
    FROM public.dnd_players WHERE id=v_pc AND room_id=v_room;
  IF v_spellcasting->>'concentration'<>'test_concentration_cantrip_2' THEN
    RAISE EXCEPTION 'V5_CONCENTRATION_REPLACEMENT_MARKER_INVALID';
  END IF;

  -- A bonus-action spell is prohibited after any spell with an action casting
  -- time, including an action cantrip. A non-spell action does not set this flag.
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND status='active';
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE encounter_id=v_encounter.encounter_id AND room_id=v_room;
  v_attacks:=jsonb_build_array(jsonb_build_object(
    'effect_id','test_bonus_attack','attack_instance_id','test_bonus_attack:attack:1',
    'target_actor_id','npc:bandit','natural',13,'total',15
  ));
  v_effects:=jsonb_build_array(jsonb_build_object(
    'effect_id','test_bonus_damage','target_actor_id','npc:bandit','amount',1,
    'damage_type','acid','attack_instance_id','test_bonus_attack:attack:1'
  ));
  v_result:=public.gm_v5_cast_spell_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_binding.revision,v_turn.revision,
    v_gm,v_pc,
    '62000000-0000-4000-8000-000000000109',
    '63000000-0000-4000-8000-000000000109',
    '64000000-0000-4000-8000-000000000109',
    'spell-cast:bonus-after-action-spell',
    'sha256:'||repeat('9',64),
    'test_bonus_cantrip',0,true,v_attacks,v_effects
  );
  IF v_result->>'error_code'<>'BONUS_ACTION_SPELL_RESTRICTION' THEN
    RAISE EXCEPTION 'V5_ACTION_SPELL_THEN_BONUS_ACTION_SPELL_NOT_REJECTED: %',v_result;
  END IF;

  -- Transaction rollback: fail the nested combat outbox insert after resources,
  -- action economy, concentration and the child combat projection have been written.
  v_turn_id:=gen_random_uuid();
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(initiative_state,'{turn_id}',to_jsonb(v_turn_id::text),true),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE encounter_id=v_encounter.encounter_id AND room_id=v_room
   RETURNING * INTO v_encounter;
  UPDATE gm_combat.turn_economy
     SET turn_id=v_turn_id,action_used=false,bonus_action_used=false,reaction_used=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE encounter_id=v_encounter.encounter_id AND room_id=v_room
   RETURNING * INTO v_turn;
  UPDATE public.dnd_players
     SET character=jsonb_set(character,'{spellcasting,usedSlots}','{}'::jsonb,true)
   WHERE id=v_pc AND room_id=v_room;

  SELECT character->'spellcasting' INTO v_spellcasting
    FROM public.dnd_players WHERE id=v_pc AND room_id=v_room;
  v_before_slots:=v_spellcasting->'usedSlots';
  v_before_concentration:=v_spellcasting->>'concentration';
  SELECT hit_points INTO v_before_hp FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id='npc:bandit';
  SELECT count(*) INTO v_before_event_count FROM gm_combat.domain_events
   WHERE operation_id='63000000-0000-4000-8000-000000000107';

  CREATE OR REPLACE FUNCTION pg_temp.fail_spell_cast_outbox_v1()
  RETURNS trigger LANGUAGE plpgsql AS $fn$
  BEGIN
    IF NEW.topic='combat.damage.applied' THEN
      RAISE EXCEPTION 'SPELL_TEST_OUTBOX_FAILURE';
    END IF;
    RETURN NEW;
  END;
  $fn$;
  CREATE TRIGGER spell_cast_test_fail_damage_outbox
    BEFORE INSERT ON gm_combat.transactional_outbox
    FOR EACH ROW WHEN (NEW.topic='combat.damage.applied')
    EXECUTE FUNCTION pg_temp.fail_spell_cast_outbox_v1();

  v_attacks:=jsonb_build_array(jsonb_build_object(
    'effect_id','test_rollback_attack','attack_instance_id','test_rollback_attack:attack:1',
    'target_actor_id','npc:bandit','natural',13,'total',15
  ));
  v_effects:=jsonb_build_array(jsonb_build_object(
    'effect_id','test_rollback_damage','target_actor_id','npc:bandit','amount',2,
    'damage_type','necrotic','attack_instance_id','test_rollback_attack:attack:1'
  ));
  v_caught:=false;
  BEGIN
    PERFORM public.gm_v5_cast_spell_v1(
      v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
      v_encounter.revision,v_binding.revision,v_turn.revision,
      v_gm,v_pc,
      '62000000-0000-4000-8000-000000000107',
      '63000000-0000-4000-8000-000000000107',
      '64000000-0000-4000-8000-000000000107',
      'spell-cast:test-atomic-rollback',
      'sha256:'||repeat('1',64),
      'test_rollback_spell',1,true,v_attacks,v_effects
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='SPELL_TEST_OUTBOX_FAILURE';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  DROP TRIGGER spell_cast_test_fail_damage_outbox ON gm_combat.transactional_outbox;
  IF NOT v_caught THEN RAISE EXCEPTION 'V5_SPELL_CAST_CHILD_OUTBOX_FAILURE_DID_NOT_ABORT'; END IF;

  SELECT character->'spellcasting' INTO v_spellcasting
    FROM public.dnd_players WHERE id=v_pc AND room_id=v_room;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE encounter_id=v_encounter.encounter_id AND room_id=v_room;
  SELECT hit_points INTO v_after_hp FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id='npc:bandit';
  IF v_spellcasting->'usedSlots' IS DISTINCT FROM v_before_slots
     OR v_spellcasting->>'concentration' IS DISTINCT FROM v_before_concentration
     OR v_turn.action_used OR v_turn.leveled_spell_cast
     OR v_after_hp IS DISTINCT FROM v_before_hp
     OR EXISTS(SELECT 1 FROM gm_combat.owner_command_receipts
        WHERE room_id=v_room AND operation_id='63000000-0000-4000-8000-000000000107')
     OR (SELECT count(*) FROM gm_combat.domain_events
        WHERE operation_id='63000000-0000-4000-8000-000000000107')<>v_before_event_count THEN
    RAISE EXCEPTION 'V5_SPELL_CAST_ATOMIC_ROLLBACK_INCOMPLETE';
  END IF;

  -- GM marker -> approved character snapshots -> S-02 saving-throw receipt.
  SELECT recipe.value->>'effect_id' INTO v_save_effect_id
    FROM gm_combat.spell_catalog_v1 spell,
         jsonb_array_elements(spell.effect_recipes) recipe(value)
   WHERE spell.spell_id='sacred_flame' AND spell.status='verified'
     AND spell.ruleset='dnd5e-2014' AND recipe.value->>'kind'='damage'
     AND recipe.value->'save' IS NOT NULL
     AND recipe.value->'trigger'->>'event_type'='spell_cast'
     AND recipe.value->'target'->>'role'='selected_target'
   LIMIT 1;
  IF v_save_effect_id IS NULL THEN RAISE EXCEPTION 'S02_TEST_SAVE_SPELL_EFFECT_MISSING'; END IF;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_row.turn_no-1,NULL,'gm',
    'Kutsal Alev. [[BUYU_KURTARMA:'||v_pc::text||':'||v_pc::text||
    ':sacred_flame:'||v_save_effect_id||']]','party');

  v_save_result:=public.s02_roll_gm_spell_save_v1(v_room_code,v_room_invite,0);
  v_save_receipt_id:=(v_save_result->>'receipt_id')::uuid;
  IF v_save_result->>'status'<>'resolved'
     OR v_save_result->'result'->>'roll_kind'<>'spell_saving_throw'
     OR v_save_result->'result'->>'spell_id'<>'sacred_flame'
     OR v_save_result->'result'->>'ability'<>'dex'
     OR v_save_result->'result'->>'target_actor_id'<>v_pc::text
     OR v_save_receipt_id IS NULL
     OR jsonb_array_length(v_save_result->'result'->'dice') NOT BETWEEN 1 AND 2 THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_RESULT_INVALID: %',v_save_result;
  END IF;

  v_expected_save_prof:=2+floor(((v_binding.approved_sheet->>'level')::integer-1)::numeric/4)::integer;
  v_expected_save_bonus:=
    floor(((v_binding.approved_sheet->'abilityScores'->>'dex')::integer-10)::numeric/2)::integer
    + CASE WHEN gm_combat.has_saving_throw_proficiency_2014(v_binding.approved_sheet,'dex')
        THEN v_expected_save_prof ELSE 0 END
    + gm_combat.saving_throw_bonus_2014(v_binding.approved_sheet,'dex');
  v_expected_save_dc:=
    8 + floor(((v_binding.approved_sheet->'abilityScores'->>'int')::integer-10)::numeric/2)::integer
      + 2 + floor(((v_binding.approved_sheet->>'level')::integer-1)::numeric/4)::integer;
  v_expected_save_natural:=(v_save_result->'result'->>'natural')::integer;
  v_expected_save_total:=(v_save_result->'result'->>'total')::integer;
  IF (v_save_result->'result'->>'save_dc')::integer<>v_expected_save_dc
     OR v_expected_save_total<>v_expected_save_natural+v_expected_save_bonus
     OR (v_save_result->'result'->>'success')::boolean IS DISTINCT FROM
       (NOT coalesce((v_save_result->'result'->>'auto_failure')::boolean,false)
        AND v_expected_save_total>=v_expected_save_dc) THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_2014_DC_OR_BONUS_INVALID: %',v_save_result;
  END IF;

  -- A repeated click returns the original result; it does not roll a second d20.
  v_duplicate:=public.s02_roll_gm_spell_save_v1(v_room_code,v_room_invite,0);
  IF v_duplicate->>'receipt_id' IS DISTINCT FROM v_save_receipt_id::text
     OR v_duplicate->'result' IS DISTINCT FROM v_save_result->'result' THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_DUPLICATE_REROLLED: %',v_duplicate;
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id;
  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc::text;
  v_save_context:=public.gm_v5_get_spell_save_receipt_context_v1(
    v_room,v_encounter.encounter_id,v_pc,v_save_receipt_id,
    v_encounter.revision,v_state.state_revision
  );
  IF v_save_context->>'status'<>'ready'
     OR v_save_context->>'spell_id'<>'sacred_flame'
     OR v_save_context->'roll_receipt'->>'kind'<>'saving_throw'
     OR v_save_context->'roll_receipt'->>'target_state_revision'<>v_state.state_revision::text
     OR v_save_context->'roll_receipt'->>'caster_member_id'<>v_pc::text THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_TYPED_CONTEXT_INVALID: %',v_save_context;
  END IF;
  v_save_context:=public.gm_v5_get_spell_save_receipt_context_v1(
    v_room,v_encounter.encounter_id,v_pc,v_save_receipt_id,
    v_encounter.revision,v_state.state_revision+1
  );
  IF v_save_context->>'status'<>'conflict'
     OR v_save_context->>'error_code'<>'SPELL_SAVE_TARGET_OR_CASTER_SNAPSHOT_CHANGED' THEN
    RAISE EXCEPTION 'S02_SPELL_SAVE_STALE_TARGET_REVISION_ACCEPTED: %',v_save_context;
  END IF;
END;
$spell_cast$;
