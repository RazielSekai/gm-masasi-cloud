-- V5 GM-approved NPC profile + S-02 initiative receipt acceptance.
-- Run only after npc-roster.sql and the V5 NPC initiative migration in disposable PostgreSQL.

DO $npc_dice$
DECLARE
  v_room uuid := '16000000-0000-4000-8000-000000000001';
  v_gm uuid := '70000000-0000-4000-8000-000000000001';
  v_encounter uuid;
  v_profile_a jsonb;
  v_profile_b jsonb;
  v_profile_result jsonb;
  v_roll_a jsonb;
  v_roll_a_duplicate jsonb;
  v_roll_b jsonb;
  v_read jsonb;
  v_player_read jsonb;
  v_player_one jsonb;
  v_player_two jsonb;
  v_order jsonb;
  v_commit jsonb;
  v_duplicate_commit jsonb;
  v_caught boolean;
  v_player_two_id uuid:='16400000-0000-4000-8000-000000000002';
  v_fighter_character jsonb;
  v_fighter_approved_sheet jsonb;
  v_monk_character jsonb;
  v_monk_approved_sheet jsonb;
  v_binding_revision bigint;
  v_ki_remaining integer;
  v_perfect_self_repeat jsonb;
BEGIN
  IF to_regprocedure('public.gm_v5_put_npc_combat_profile_v1(uuid,uuid,uuid,jsonb)') IS NULL
     OR to_regprocedure('public.s02_roll_npc_initiative_v1(uuid,uuid,bigint,uuid,text,integer,text,uuid)') IS NULL
     OR to_regprocedure('public.s02_get_npc_initiative_receipts_v1(uuid,uuid)') IS NULL THEN
    RAISE EXCEPTION 'V5_NPC_INITIATIVE_RPC_SURFACE_MISSING';
  END IF;

  IF NOT has_function_privilege('service_role',
       'public.s02_roll_npc_initiative_v1(uuid,uuid,bigint,uuid,text,integer,text,uuid)','EXECUTE')
     OR has_function_privilege('anon',
       'public.s02_roll_npc_initiative_v1(uuid,uuid,bigint,uuid,text,integer,text,uuid)','EXECUTE')
     OR has_table_privilege('anon','gm_combat.npc_initiative_receipts','SELECT')
     OR has_table_privilege('service_role','gm_combat.npc_initiative_receipts','SELECT') THEN
    RAISE EXCEPTION 'V5_NPC_DICE_PRIVILEGE_BOUNDARY_INVALID';
  END IF;
  IF to_regprocedure('gm_combat.apply_monk_perfect_self_on_initiative_2014(uuid,uuid)') IS NOT NULL
     AND (
       has_function_privilege('anon',
         'gm_combat.apply_monk_perfect_self_on_initiative_2014(uuid,uuid)','EXECUTE')
       OR has_function_privilege('authenticated',
         'gm_combat.apply_monk_perfect_self_on_initiative_2014(uuid,uuid)','EXECUTE')
       OR has_function_privilege('service_role',
         'gm_combat.apply_monk_perfect_self_on_initiative_2014(uuid,uuid)','EXECUTE')
     ) THEN
    RAISE EXCEPTION 'V5_MONK_PERFECT_SELF_PRIVATE_HELPER_EXECUTABLE';
  END IF;

  SELECT encounter_id INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room AND status='collecting_initiative';
  IF v_encounter IS NULL THEN RAISE EXCEPTION 'V5_NPC_DICE_ENCOUNTER_FIXTURE_MISSING'; END IF;

  v_profile_a := jsonb_build_object(
    'schemaVersion',1,'roomId',v_room,'actorId','npc:goblin-scout',
    'name','Goblin Scout','entityKind','monster','ruleset','dnd5e-2014',
    'revision',1,'contentDigest','sha256:' || repeat('a',64),
    'statBlock',jsonb_build_object('armorClass',15,
      'hitPoints',jsonb_build_object('current',7,'maximum',7,'temporary',0),
      'abilityScores',jsonb_build_object('str',8,'dex',14,'con',10,'int',10,'wis',8,'cha',8)),
    'provenance',jsonb_build_object('kind','gm_authored','sourceTitle','GM authored','ruleset','dnd5e-2014'),
    'approval',jsonb_build_object('status','approved','approvedBy',v_gm,
      'approvedAt','2026-12-26T10:00:00Z','approvedDigest','sha256:' || repeat('a',64))
  );
  v_profile_b := jsonb_build_object(
    'schemaVersion',1,'roomId',v_room,'actorId','npc:bandit',
    'name','Bandit','entityKind','monster','ruleset','dnd5e-2014',
    'revision',1,'contentDigest','sha256:' || repeat('b',64),
    'statBlock',jsonb_build_object('armorClass',12,
      'hitPoints',jsonb_build_object('current',11,'maximum',11,'temporary',0),
      'abilityScores',jsonb_build_object('str',11,'dex',12,'con',12,'int',10,'wis',10,'cha',10)),
    'provenance',jsonb_build_object('kind','gm_authored','sourceTitle','GM authored','ruleset','dnd5e-2014'),
    'approval',jsonb_build_object('status','approved','approvedBy',v_gm,
      'approvedAt','2026-12-26T10:00:00Z','approvedDigest','sha256:' || repeat('b',64))
  );

  v_profile_result := public.gm_v5_put_npc_combat_profile_v1(v_room,v_encounter,v_gm,v_profile_a);
  IF v_profile_result->>'status' <> 'committed' THEN
    RAISE EXCEPTION 'V5_NPC_PROFILE_PERSIST_FAILED: %',v_profile_result;
  END IF;
  v_profile_result := public.gm_v5_put_npc_combat_profile_v1(v_room,v_encounter,v_gm,v_profile_a);
  IF v_profile_result->>'status' <> 'duplicate' THEN
    RAISE EXCEPTION 'V5_NPC_PROFILE_IDEMPOTENCY_FAILED: %',v_profile_result;
  END IF;
  PERFORM public.gm_v5_put_npc_combat_profile_v1(v_room,v_encounter,v_gm,v_profile_b);

  v_caught := false;
  BEGIN
    PERFORM public.gm_v5_put_npc_combat_profile_v1(
      v_room,v_encounter,'90000000-0000-4000-8000-000000000009',v_profile_b
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM='V5_NPC_PROFILE_NOT_GM_APPROVED_OR_INVALID';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'V5_NPC_PROFILE_WRONG_GM_APPROVAL_ACCEPTED'; END IF;

  v_caught := false;
  BEGIN
    PERFORM public.gm_v5_put_npc_combat_profile_v1(
      v_room,v_encounter,v_gm,
      jsonb_set(v_profile_a,'{statBlock,abilityScores,dex}','0'::jsonb)
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM='V5_NPC_PROFILE_NOT_GM_APPROVED_OR_INVALID';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'V5_INVALID_NPC_DEX_ACCEPTED'; END IF;

  v_roll_a := public.s02_roll_npc_initiative_v1(
    v_room,v_encounter,1,v_gm,'npc:goblin-scout',1,'sha256:' || repeat('a',64),
    '50000000-0000-4000-8000-000000000001'
  );
  IF v_roll_a->>'status' <> 'ready'
     OR (v_roll_a->>'natural')::integer NOT BETWEEN 1 AND 20
     OR (v_roll_a->>'dex_score')::integer <> 14
     OR (v_roll_a->>'dex_modifier')::integer <> 2
     OR (v_roll_a->>'initiative_total')::integer <>
        (v_roll_a->>'natural')::integer + 2 THEN
    RAISE EXCEPTION 'V5_NPC_INITIATIVE_RECEIPT_INVALID: %',v_roll_a;
  END IF;

  v_roll_a_duplicate := public.s02_roll_npc_initiative_v1(
    v_room,v_encounter,1,v_gm,'npc:goblin-scout',1,'sha256:' || repeat('a',64),
    '50000000-0000-4000-8000-000000000001'
  );
  IF v_roll_a_duplicate->>'status' <> 'duplicate'
     OR v_roll_a_duplicate->>'receipt_id' <> v_roll_a->>'receipt_id'
     OR v_roll_a_duplicate->>'natural' <> v_roll_a->>'natural' THEN
    RAISE EXCEPTION 'V5_NPC_INITIATIVE_DUPLICATE_NOT_REPLAYED';
  END IF;

  v_caught := false;
  BEGIN
    PERFORM public.s02_roll_npc_initiative_v1(
      v_room,v_encounter,1,v_gm,'npc:goblin-scout',1,'sha256:' || repeat('a',64),
      '50000000-0000-4000-8000-000000000002'
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM='S02_NPC_INITIATIVE_ALREADY_ROLLED';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'V5_NPC_INITIATIVE_REROLL_WITHOUT_NEW_ENCOUNTER_ACCEPTED'; END IF;

  v_caught := false;
  BEGIN
    PERFORM public.s02_roll_npc_initiative_v1(
      v_room,v_encounter,2,v_gm,'npc:bandit',1,'sha256:' || repeat('b',64),
      '50000000-0000-4000-8000-000000000003'
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM='S02_NPC_INITIATIVE_ENCOUNTER_OR_GM_MISMATCH';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'V5_STALE_ENCOUNTER_REVISION_ACCEPTED'; END IF;

  v_roll_b := public.s02_roll_npc_initiative_v1(
    v_room,v_encounter,1,v_gm,'npc:bandit',1,'sha256:' || repeat('b',64),
    '50000000-0000-4000-8000-000000000004'
  );
  IF v_roll_b->>'status' <> 'ready' THEN
    RAISE EXCEPTION 'V5_SECOND_NPC_INITIATIVE_FAILED: %',v_roll_b;
  END IF;

  v_read := public.s02_get_npc_initiative_receipts_v1(v_room,v_encounter);
  IF v_read->>'status' <> 'ready'
     OR (v_read->>'expected_count')::integer <> 2
     OR (v_read->>'received_count')::integer <> 2
     OR jsonb_array_length(v_read->'results') <> 2
     OR jsonb_array_length(v_read->'missing_actor_ids') <> 0 THEN
    RAISE EXCEPTION 'V5_NPC_INITIATIVE_RECEIPT_READ_INVALID: %',v_read;
  END IF;

  -- S-02 initiative and V5 weapon tests share the same immutable,
  -- pre-encounter snapshot: a Small Halfling Wizard proficient with a Greatsword,
  -- but not proficient with padded armor. The DEX initiative is disadvantaged;
  -- the Heavy weapon size penalty is exercised by the attack-receipt acceptance.
  UPDATE public.dnd_players
     SET character=character||jsonb_build_object(
       'class','Wizard','level',1,
       'race','Halfling','raceVariant','lightfoot','size','Küçük',
       'abilityScores',jsonb_build_object('str',10,'dex',16,'con',10,'int',10,'wis',10,'cha',10),
       'spellcasting',jsonb_build_object(
         'version',3,'castingAbility','int',
         'cantrips',jsonb_build_array('test_bonus_cantrip','test_concentration_cantrip','test_concentration_cantrip_2'),
         'known','[]'::jsonb,'prepared',jsonb_build_array('inflict_wounds','test_rollback_spell'),
         'bonusPrepared','[]'::jsonb,'usedSlots','{}'::jsonb,'createdSlots','{}'::jsonb,
         'concentration','','concentrationStartedAt','',
         'concentrationDurationMultiplier',1
       ),
       'weaponProficiencies',jsonb_build_array('Büyük Kılıç','Greatsword'),
       'classWeaponProficiencies','[]'::jsonb,
       'armorProficiencies','[]'::jsonb,
       'classArmorProficiencies','[]'::jsonb,
       'ac',5,'hp',10,'maxHp',10,'tempHp',0,
       'inventoryState',jsonb_build_object(
         'version',1,'weaponMode','melee',
         'items',jsonb_build_array(
           jsonb_build_object(
             'instanceId','weapon-greatsword-001',
             'catalogId','phb:greatsword',
             'name','Büyük Kılıç',
             'quantity',1,
             'equippedSlot','mainHand',
             'attuned',false,
             'twoHanded',true,
             'snapshot',jsonb_build_object(
               'id','phb:greatsword','name','Büyük Kılıç','weaponSourceName','Greatsword',
               'category','weapon','weaponCategory','Askeri','weaponKindCode','M',
               'damage','2d6','damageType','S',
               'properties',jsonb_build_array('H','2H'),
               'magical',false,'effects',jsonb_build_object()
             ),
             'appliedEffects',jsonb_build_object()
           ),
           jsonb_build_object(
             'instanceId','armor-padded-001',
             'catalogId','phb:dolgu-zirh',
             'name','Dolgu Zırh',
             'quantity',1,
             'equippedSlot','armor',
             'attuned',false,
             'snapshot',jsonb_build_object(
               'id','phb:dolgu-zirh','name','Dolgu Zırh','category','armor',
               'armorType','Hafif','stealthDisadvantage',true,
               'weight',8,'ac',11,'effects',jsonb_build_object()
             ),
             'appliedEffects',jsonb_build_object()
           )
         )
       )
     )
   WHERE id='16400000-0000-4000-8000-000000000001' AND room_id=v_room;
  UPDATE public.dnd_players
     SET character=character||jsonb_build_object(
       'class','Fighter','level',1,
       'abilityScores',jsonb_build_object('str',10,'dex',18,'con',10,'int',10,'wis',10,'cha',10),
       'ac',1,'hp',10,'maxHp',10,'tempHp',0,
        'inventoryState',jsonb_build_object(
          'version',1,'weaponMode','melee',
          'items',jsonb_build_array(
            jsonb_build_object(
              'instanceId','shield-fighter-002','catalogId','phb:shield',
              'name','Kalkan','quantity',1,'equippedSlot','shield','attuned',false,
              'snapshot',jsonb_build_object('id','phb:shield','name','Kalkan','category','shield','ac',2,'effects',jsonb_build_object()),
              'appliedEffects',jsonb_build_object()
            )
          )
        )
     )
   WHERE id='16400000-0000-4000-8000-000000000002' AND room_id=v_room;
  SELECT character INTO v_fighter_character
    FROM public.dnd_players WHERE id=v_player_two_id AND room_id=v_room;

  -- Real S-02 player receipts are collected for the same immutable encounter.
  INSERT INTO auth.users(id) VALUES
    ('71000000-0000-4000-8000-000000000001'),
    ('71000000-0000-4000-8000-000000000002')
  ON CONFLICT (id) DO NOTHING;
  INSERT INTO gm_s02.bindings(
    room_id,member_id,user_id,approved_sheet,revision,approved_revision
  )
  SELECT v_room,p.id,u.user_id,p.character||jsonb_build_object('s02SkillRanks','{}'::jsonb),1,1
    FROM public.dnd_players p
    JOIN (VALUES
      ('16400000-0000-4000-8000-000000000001'::uuid,'71000000-0000-4000-8000-000000000001'::uuid),
      ('16400000-0000-4000-8000-000000000002'::uuid,'71000000-0000-4000-8000-000000000002'::uuid)
    ) u(member_id,user_id) ON u.member_id=p.id
   WHERE p.room_id=v_room AND p.role='player';

  IF to_regprocedure('gm_combat.apply_monk_perfect_self_on_initiative_2014(uuid,uuid)') IS NOT NULL THEN
    SELECT approved_sheet INTO v_fighter_approved_sheet
      FROM gm_s02.bindings
     WHERE room_id=v_room AND member_id=v_player_two_id;
    IF v_fighter_character IS NULL OR v_fighter_approved_sheet IS NULL THEN
      RAISE EXCEPTION 'V5_PERFECT_SELF_FIGHTER_RESTORE_SNAPSHOT_MISSING';
    END IF;
  
    -- The second PC is temporarily a level-20 Monk with zero Ki. The initiative
    -- commit must restore exactly four Ki before the active encounter is exposed.
    v_monk_character:=jsonb_set(
      v_fighter_character,'{classResources}',
      coalesce(v_fighter_character->'classResources','{}'::jsonb)
        ||jsonb_build_object('monk.ki',
          jsonb_build_object('max',20,'current',0,'recharge','short_or_long_rest')),
      true
    )||jsonb_build_object('class','Monk','level',20);
    UPDATE public.dnd_players SET character=v_monk_character
     WHERE id=v_player_two_id AND room_id=v_room;
    SELECT revision INTO v_binding_revision
      FROM gm_s02.bindings
     WHERE room_id=v_room AND member_id=v_player_two_id
     FOR UPDATE;
    IF v_binding_revision IS NULL THEN
      RAISE EXCEPTION 'V5_PERFECT_SELF_BINDING_FIXTURE_MISSING';
    END IF;
    v_monk_approved_sheet:=v_monk_character||jsonb_build_object(
      's02SkillRanks',coalesce(v_fighter_approved_sheet->'s02SkillRanks','{}'::jsonb));
    UPDATE gm_s02.bindings
       SET approved_sheet=v_monk_approved_sheet,approved_revision=revision
     WHERE room_id=v_room AND member_id=v_player_two_id
     RETURNING revision,approved_sheet INTO v_binding_revision,v_monk_approved_sheet;
    INSERT INTO gm_s02.class_feature_resources(
      room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,source_revision
    ) VALUES(v_room,v_player_two_id,'monk_ki',20,0,'short_or_long_rest',v_binding_revision)
    ON CONFLICT(room_id,member_id,feature_key) DO UPDATE
      SET maximum_uses=20,uses_remaining=0,reset_kind='short_or_long_rest',
          source_revision=EXCLUDED.source_revision,updated_at=clock_timestamp();
  
  
  END IF;

  INSERT INTO public.dnd_messages  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES (
    v_room,0,NULL,'gm',
    'İnisiyatif isteği' || E'\\n' ||
    '[[INISIYATIF_ISTEGI:16400000-0000-4000-8000-000000000001]]' || E'\\n' ||
    '[[INISIYATIF_ISTEGI:16400000-0000-4000-8000-000000000002]]',
    'party'
  );
  PERFORM set_config('request.jwt.claim.sub','71000000-0000-4000-8000-000000000001',true);
  v_player_one:=public.s02_roll_gm_request(
    'GME2E16','fixture-invite-16','dex','initiative',NULL
  );
  IF v_player_one->'result'->>'armor_rule_disadvantage'<>'true'
     OR jsonb_array_length(v_player_one->'result'->'dice')<>2 THEN
    RAISE EXCEPTION 'V5_NONPROFICIENT_ARMOR_INITIATIVE_NOT_DISADVANTAGED: %',v_player_one;
  END IF;
  PERFORM set_config('request.jwt.claim.sub','71000000-0000-4000-8000-000000000002',true);
  v_player_two:=public.s02_roll_gm_request(
    'GME2E16','fixture-invite-16','dex','initiative',NULL
  );
  v_player_read:=public.s02_get_gm_initiative_receipts_v1(v_room);
  IF v_player_read->>'status'<>'ready'
     OR (v_player_read->>'expected_count')::integer<>2
     OR (v_player_read->>'received_count')::integer<>2 THEN
    RAISE EXCEPTION 'V5_COMBINED_INITIATIVE_PLAYER_RECEIPTS_NOT_READY: %',v_player_read;
  END IF;

  -- The server-side order request is built only from the verified S-02 player
  -- read and the separately verified S-02 NPC receipt table.
  SELECT coalesce(jsonb_agg(jsonb_build_object(
      'actor_id',q.actor_id,'actor_type',q.actor_type,'display_name',q.display_name,
      'natural',q.natural,'dex_score',q.dex_score,'dex_modifier',q.dex_modifier,
      'initiative_total',q.initiative_total,'receipt_id',q.receipt_id
    ) ORDER BY q.initiative_total DESC,q.dex_score DESC),'[]'::jsonb)
    INTO v_order
    FROM (
      SELECT r.value->>'member_id' AS actor_id,'player'::text AS actor_type,
             p.display_name,
             (r.value->>'natural')::integer AS natural,
             (r.value->>'dex_score')::integer AS dex_score,
             (r.value->>'dex_modifier')::integer AS dex_modifier,
             (r.value->>'initiative_total')::integer AS initiative_total,
             (r.value->>'receipt_id')::uuid AS receipt_id
        FROM jsonb_array_elements(v_player_read->'results') r(value)
        JOIN public.dnd_players p ON p.id::text=r.value->>'member_id' AND p.room_id=v_room
      UNION ALL
      SELECT n.actor_id,'npc'::text,
             coalesce(s.value->>'display_name',n.actor_id),
             n.natural_roll,n.dex_score,n.dex_modifier,n.initiative_total,n.receipt_id
        FROM gm_combat.npc_initiative_receipts n
        JOIN LATERAL jsonb_array_elements(
          (SELECT roster_snapshot->'npcs' FROM gm_combat.encounters WHERE encounter_id=v_encounter)
        ) s(value) ON s.value->>'actor_id'=n.actor_id
       WHERE n.encounter_id=v_encounter AND n.room_id=v_room
    ) q;

  IF jsonb_array_length(v_order)<>4 THEN
    RAISE EXCEPTION 'V5_COMBINED_INITIATIVE_ORDER_ASSEMBLY_INVALID: %',v_order;
  END IF;
  v_commit:=public.gm_v5_commit_initiative_v1(
    v_room,v_encounter,1,v_gm,
    '52000000-0000-4000-8000-000000000001',
    '53000000-0000-4000-8000-000000000001',
    '54000000-0000-4000-8000-000000000001',
    'initiative-commit:'||v_encounter::text,
    'sha256:'||repeat('c',64),v_order
  );
  IF v_commit->>'status'<>'committed'
     OR v_commit->'initiative_state'->>'status'<>'active'
     OR jsonb_array_length(v_commit->'initiative_state'->'order')<>4 THEN
    RAISE EXCEPTION 'V5_COMBINED_INITIATIVE_ATOMIC_COMMIT_FAILED: %',v_commit;
  END IF;
  IF NOT EXISTS(
    SELECT 1 FROM gm_combat.encounters
     WHERE encounter_id=v_encounter AND status='active'
       AND initiative_state->>'status'='active'
       AND revision=2
  ) THEN
    RAISE EXCEPTION 'V5_ENCOUNTER_NOT_ACTIVATED_WITH_INITIATIVE';
  END IF;

  IF to_regprocedure('gm_combat.apply_monk_perfect_self_on_initiative_2014(uuid,uuid)') IS NOT NULL THEN
    IF jsonb_array_length(v_commit->'feature_results')<>1
       OR v_commit->'feature_results'->0->>'actor_id'<>v_player_two_id::text
       OR v_commit->'feature_results'->0->>'feature_key'<>'monk_perfect_self'
       OR v_commit->'feature_results'->0->>'ki_restored'<>'4'
       OR v_commit->'feature_results'->0->>'ki_remaining'<>'4' THEN
      RAISE EXCEPTION 'V5_MONK_PERFECT_SELF_RESULT_MISSING: %',v_commit->'feature_results';
    END IF;
    SELECT uses_remaining INTO v_ki_remaining
      FROM gm_s02.class_feature_resources
     WHERE room_id=v_room AND member_id=v_player_two_id AND feature_key='monk_ki';
    IF v_ki_remaining<>4
       OR (SELECT character #>> '{classResources,monk.ki,current}'
             FROM public.dnd_players WHERE id=v_player_two_id AND room_id=v_room)<>'4'
       OR (SELECT approved_sheet #>> '{classResources,monk.ki,current}'
             FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_player_two_id)<>'4'
       OR (SELECT resource_snapshot #>> '{monk_ki,current}'
             FROM gm_combat.combatant_states
            WHERE room_id=v_room AND encounter_id=v_encounter
              AND actor_id=v_player_two_id::text)<>'4'
       OR (SELECT sheet_snapshot #>> '{classResources,monk.ki,current}'
             FROM gm_combat.combatant_states
            WHERE room_id=v_room AND encounter_id=v_encounter
              AND actor_id=v_player_two_id::text)<>'4' THEN
      RAISE EXCEPTION 'V5_MONK_PERFECT_SELF_RESOURCE_PROJECTION_MISMATCH';
    END IF;
  
    -- A repeated call does not restore Ki again once any points are available.
    v_perfect_self_repeat:=gm_combat.apply_monk_perfect_self_on_initiative_2014(v_room,v_encounter);
    SELECT uses_remaining INTO v_ki_remaining
      FROM gm_s02.class_feature_resources
     WHERE room_id=v_room AND member_id=v_player_two_id AND feature_key='monk_ki';
    IF jsonb_array_length(v_perfect_self_repeat)<>0 OR v_ki_remaining<>4 THEN
      RAISE EXCEPTION 'V5_MONK_PERFECT_SELF_RESTORED_MORE_THAN_ONCE';
    END IF;
  
    -- Level 19 is not eligible: even at zero Ki, it must not receive a top-up.
    SELECT character INTO v_monk_character
      FROM public.dnd_players WHERE id=v_player_two_id AND room_id=v_room;
    v_monk_character:=jsonb_set(
      v_monk_character,'{classResources}',
      coalesce(v_monk_character->'classResources','{}'::jsonb)
        ||jsonb_build_object('monk.ki',
          jsonb_build_object('max',19,'current',0,'recharge','short_or_long_rest')),
      true
    )||jsonb_build_object('level',19);
    UPDATE public.dnd_players SET character=v_monk_character
     WHERE id=v_player_two_id AND room_id=v_room;
    SELECT revision INTO v_binding_revision
      FROM gm_s02.bindings
     WHERE room_id=v_room AND member_id=v_player_two_id FOR UPDATE;
    v_monk_approved_sheet:=v_monk_character||jsonb_build_object(
      's02SkillRanks',coalesce(v_fighter_approved_sheet->'s02SkillRanks','{}'::jsonb));
    UPDATE gm_s02.bindings SET approved_sheet=v_monk_approved_sheet,approved_revision=revision
     WHERE room_id=v_room AND member_id=v_player_two_id;
    UPDATE gm_s02.class_feature_resources
       SET maximum_uses=19,uses_remaining=0,source_revision=v_binding_revision,
           reset_kind='short_or_long_rest',updated_at=clock_timestamp()
     WHERE room_id=v_room AND member_id=v_player_two_id AND feature_key='monk_ki';
    UPDATE gm_combat.combatant_states
       SET sheet_snapshot=v_monk_approved_sheet,source_revision=v_binding_revision,
           resource_snapshot=jsonb_set(coalesce(resource_snapshot,'{}'::jsonb),'{monk_ki}',
             jsonb_build_object('current',0,'maximum',19,'recharge','short_or_long_rest'),true),
           state_revision=state_revision+1,updated_at=clock_timestamp()
     WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two_id::text;
    v_perfect_self_repeat:=gm_combat.apply_monk_perfect_self_on_initiative_2014(v_room,v_encounter);
    SELECT uses_remaining INTO v_ki_remaining
      FROM gm_s02.class_feature_resources
     WHERE room_id=v_room AND member_id=v_player_two_id AND feature_key='monk_ki';
    IF jsonb_array_length(v_perfect_self_repeat)<>0 OR v_ki_remaining<>0 THEN
      RAISE EXCEPTION 'V5_MONK_PERFECT_SELF_ACTIVATED_BEFORE_LEVEL_20';
    END IF;
  
    END IF;

  v_duplicate_commit:=public.gm_v5_commit_initiative_v1(
    v_room,v_encounter,1,v_gm,
    '52000000-0000-4000-8000-000000000001',
    '53000000-0000-4000-8000-000000000001',
    '54000000-0000-4000-8000-000000000001',
    'initiative-commit:'||v_encounter::text,
    'sha256:'||repeat('c',64),v_order
  );
  IF v_duplicate_commit->>'status'<>'duplicate'
     OR v_duplicate_commit->>'result_id'<>v_commit->>'result_id' THEN
    RAISE EXCEPTION 'V5_INITIATIVE_COMMIT_DUPLICATE_NOT_IDEMPOTENT: %',v_duplicate_commit;
  END IF;
  IF to_regprocedure('gm_combat.apply_monk_perfect_self_on_initiative_2014(uuid,uuid)') IS NOT NULL THEN
    SELECT uses_remaining INTO v_ki_remaining
      FROM gm_s02.class_feature_resources
     WHERE room_id=v_room AND member_id=v_player_two_id AND feature_key='monk_ki';
    IF v_ki_remaining<>0 THEN
      RAISE EXCEPTION 'V5_MONK_PERFECT_SELF_DUPLICATE_COMMIT_CHANGED_LEVEL_19_KI';
    END IF;
  
    -- Restore the shared Fighter fixture for downstream combat/weapon tests.
    UPDATE public.dnd_players SET character=v_fighter_character
     WHERE id=v_player_two_id AND room_id=v_room;
    SELECT revision INTO v_binding_revision
      FROM gm_s02.bindings
     WHERE room_id=v_room AND member_id=v_player_two_id
     FOR UPDATE;
    UPDATE gm_s02.bindings
       SET approved_sheet=v_fighter_approved_sheet,approved_revision=revision
     WHERE room_id=v_room AND member_id=v_player_two_id
     RETURNING revision INTO v_binding_revision;
    DELETE FROM gm_s02.class_feature_resources
     WHERE room_id=v_room AND member_id=v_player_two_id AND feature_key='monk_ki';
    UPDATE gm_combat.combatant_states
       SET sheet_snapshot=v_fighter_approved_sheet,
           ability_scores=v_fighter_approved_sheet->'abilityScores',
           source_revision=v_binding_revision,
           resource_snapshot=coalesce(resource_snapshot,'{}'::jsonb)-'monk_ki',
           state_revision=state_revision+1,
           updated_at=clock_timestamp()
     WHERE room_id=v_room AND encounter_id=v_encounter
       AND actor_id=v_player_two_id::text;
  
    END IF;

END;
$npc_dice$;