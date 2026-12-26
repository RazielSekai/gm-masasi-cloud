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
  v_caught boolean;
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
END;
$npc_dice$;
