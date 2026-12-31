-- Real PostgreSQL acceptance for V3/V4 + A16.32 + A16.34.7 + NE V2 scene projection.
-- This file is run only against an ephemeral PostgreSQL 17 CI service.
\ir ../../supabase/migrations/20261226100000_ne_v2_atomic_scene_projection_v1.sql
\ir ../../supabase/migrations/20261226120000_gm_v4_receipt_safe_readback_v1.sql
\ir ../../supabase/migrations/20261228105323_ne_v2_npc_private_agenda_seed_v1.sql
\ir ../../supabase/migrations/20261228193000_gm_narrative_recent_resolved_hooks_v1.sql
\ir ../../supabase/migrations/20261228194000_gm_narrative_scene_roster_read_v1.sql
DO $accept$
DECLARE
  v_room_id uuid := '10000000-0000-4000-8000-000000000001';
  v_player_one uuid := '20000000-0000-4000-8000-000000000001';
  v_player_two uuid := '20000000-0000-4000-8000-000000000002';
  v_memory_before jsonb;
  v_memory_after jsonb;
  v_memory_diff jsonb;
  v_events jsonb;
  v_batch jsonb;
  v_batch_id uuid;
  v_through bigint;
  v_shadow jsonb;
  v_update jsonb;
  v_result jsonb;
  v_replay jsonb;
  v_gp bigint;
  v_items integer;
  v_count integer;
  v_caught boolean;
  v_receipt_status text;
  v_last_seq bigint;
  v_batch_consumed timestamptz;
  v_revision text;
  v_character jsonb;
  v_personality_profile jsonb;
  v_personality_boundary_profile jsonb;
  v_personality_emoji_profile jsonb;
  v_personality_attempt jsonb;
  v_memory_attempt jsonb;
  v_personality_read jsonb;
  v_ne_invalid jsonb;
  v_ne_valid jsonb;
  v_session_state public.narrative_session_state%ROWTYPE;
  v_knowledge jsonb;
  v_private_agenda text;
  v_agenda_wrapper_definer boolean;
  v_agenda_wrapper_config text[];
  v_relationship public.narrative_relationships%ROWTYPE;
  v_safe_receipt_status jsonb;
  v_wrong_key_rejected boolean := false;
  v_turn_no integer;
  v_reply text := 'Deneme Tüccarı Kayıp Mühür bilgisini öğrendi. Kampanya özeti güncellendi.';
  v_reply_two text := 'The campaign fixture retry update is prepared for the isolated test.';
  v_request_one uuid := '30000000-0000-4000-8000-000000000001';
  v_request_two uuid := '30000000-0000-4000-8000-000000000002';
BEGIN
  SELECT p.prosecdef,p.proconfig
    INTO v_agenda_wrapper_definer,v_agenda_wrapper_config
    FROM pg_proc p
   WHERE p.oid=to_regprocedure('public.dnd_apply_gm_update_v4_with_npc_agendas(text,text,text,jsonb,text,jsonb)');
  IF coalesce(v_agenda_wrapper_definer,false) IS NOT TRUE
     OR NOT coalesce(v_agenda_wrapper_config,'{}'::text[]) @> ARRAY['search_path=""']::text[] THEN
    RAISE EXCEPTION 'NPC_PRIVATE_AGENDA_WRAPPER_SECURITY_CONFIG_INVALID: definer=%, config=%',
      v_agenda_wrapper_definer,v_agenda_wrapper_config;
  END IF;

  IF to_regprocedure('public.dnd_apply_gm_update_v4(text,text,text,jsonb,text)') IS NULL
     OR to_regprocedure('public.dnd_save_character_v4(text,text,uuid,jsonb)') IS NULL
     OR to_regprocedure('public.dnd_record_memory_shadow_v1(text,text,uuid,integer,integer,uuid,bigint,jsonb,jsonb,jsonb,jsonb,jsonb,text)') IS NULL THEN
    RAISE EXCEPTION 'V4_ACCEPTANCE_MIGRATIONS_MISSING';
  END IF;

  IF has_function_privilege('anon','public.dnd_save_character_v3(text,text,uuid,jsonb)','EXECUTE')
     OR has_function_privilege('authenticated','public.dnd_save_character_v3(text,text,uuid,jsonb)','EXECUTE') THEN
    RAISE EXCEPTION 'V4_LEGACY_CHARACTER_SAVE_STILL_EXECUTABLE';
  END IF;

  SELECT gm_memory INTO v_memory_before
    FROM public.dnd_rooms WHERE id=v_room_id;
  IF v_memory_before IS NULL OR v_memory_before->>'revision'<>'0' THEN
    RAISE EXCEPTION 'V4_FIXTURE_INITIAL_MEMORY_INVALID';
  END IF;

  v_personality_profile := jsonb_build_object(
    'version',1,
    'npc_id','npc:deneme-tuccari',
    'status','provisional',
    'temperament',jsonb_build_array('proud','calculating'),
    'moral_style',jsonb_build_array('self_serving'),
    'social_strategy',jsonb_build_array('transactional','manipulative'),
    'conflict_response',jsonb_build_array('bargain','deceive'),
    'deception_tendency','situational',
    'empathy_scope','selective',
    'primary_drive','Servet ve etki alanını büyütmek',
    'secondary_drive','Zayıf görünmemek',
    'fears',jsonb_build_array('Denetimi kaybetmek'),
    'vulnerabilities',jsonb_build_array('Kibir'),
    'boundaries',jsonb_build_array('Kendi hayatını küçük bir kazanç için riske atmaz'),
    'voice',jsonb_build_object('register','Resmî ve küçümseyici','rhythm','Kısa ve ölçülü'),
    'confidence','medium',
    'evidence',jsonb_build_object(
      'observed',jsonb_build_array('Hesabı peşin istedi.'),
      'inferred',jsonb_build_array('Pazarlıkta kontrolü seviyor.'),
      'unknown',jsonb_build_array('Servetinin gerçek kaynağı bilinmiyor.')
    ),
    'revision',1
  );
  -- Exactly 1,400 compact JSON characters. jsonb::text includes token spacing,
  -- so the DB guard must measure compact JSON without deleting spaces inside strings.
  v_personality_boundary_profile:=v_personality_profile || jsonb_build_object(
    'npc_id','npc:serialization-boundary',
    'primary_drive',repeat('a',120),
    'secondary_drive',repeat('b',120),
    'fears',jsonb_build_array(repeat('a',90),repeat('b',90),repeat('c',90)),
    'vulnerabilities',jsonb_build_array(repeat('d',90)),
    'boundaries',jsonb_build_array(repeat('g',100),repeat('h',48))
  );
  IF char_length(v_personality_boundary_profile::text)<=1400 THEN
    RAISE EXCEPTION 'NPC_PERSONALITY_JSONB_BOUNDARY_FIXTURE_NOT_OVERSIZED';
  END IF;
  IF NOT public.dnd_npc_personality_profile_valid_v1(
    v_personality_boundary_profile,'npc:serialization-boundary'
  ) THEN
    RAISE EXCEPTION 'NPC_PERSONALITY_VALID_COMPACT_PROFILE_REJECTED_BY_DATABASE_GUARD';
  END IF;
  -- One astral character occupies one PostgreSQL character but two JS UTF-16 units.
  -- Keep the Unicode code-point count at 1,400 while making JSON.stringify length 1,401.
  v_personality_emoji_profile:=jsonb_set(
    v_personality_boundary_profile,
    '{primary_drive}',
    to_jsonb('😀'||repeat('a',119)),
    false
  );
  IF public.dnd_npc_personality_profile_valid_v1(
    v_personality_emoji_profile,'npc:serialization-boundary'
  ) THEN
    RAISE EXCEPTION 'NPC_PERSONALITY_UTF16_SIZE_LIMIT_NOT_ENFORCED';
  END IF;
  v_memory_after := v_memory_before || jsonb_build_object(
    'revision',1,
    'campaign','Synthetic campaign summary updated by V4 acceptance.',
    'npcs',jsonb_build_array(jsonb_build_object(
      'id','npc:deneme-tuccari',
      'name','Deneme Tüccarı',
      'role','Kervan tüccarı',
      'in_scene',false,
      'status','Külkapanı Hanı',
      'updated_turn',1,
      'facts',jsonb_build_array('Hesabı peşin istedi.'),
      'personality_profile_v1',v_personality_profile
    ))
  );
  v_memory_diff := jsonb_build_object(
    'version',1,
    'operations',jsonb_build_array(jsonb_build_object(
      'operation_id',1,
      'collection','campaign',
      'subject_key','campaign',
      'change','updated'
    ))
  );
  v_events := jsonb_build_array(jsonb_build_object(
    'operation_id',1,
    'event_kind','campaign',
    'collection','campaign',
    'subject_key','campaign',
    'change_type','updated',
    'label','Synthetic campaign',
    'claim','Kampanya özeti güncellendi.',
    'basis','gm_narrative',
    'proof_present',true,
    'source_excerpt','Kampanya özeti güncellendi.'
  ));

  v_batch := public.dnd_get_gm_inventory_delta_v4('GME2E01','fixture-gm-key-not-a-secret',true);
  v_batch_id := (v_batch->>'batch_id')::uuid;
  v_through := (v_batch->>'through_seq')::bigint;
  IF v_batch_id IS NULL OR v_through IS NULL THEN RAISE EXCEPTION 'V4_INITIAL_INVENTORY_BATCH_MISSING'; END IF;

  v_shadow := public.dnd_record_memory_shadow_v1(
    'GME2E01','fixture-gm-key-not-a-secret',v_request_one,1,0,
    v_batch_id,v_through,v_memory_before,v_memory_after,v_memory_diff,'{}'::jsonb,v_events,v_reply
  );
  IF coalesce((v_shadow->>'saved')::boolean,false) IS NOT TRUE
     OR v_shadow->>'status'<>'previewed' THEN
    RAISE EXCEPTION 'V4_MEMORY_SHADOW_PREVIEW_FAILED: %',v_shadow;
  END IF;

  v_update := jsonb_build_object(
    'protocol','GM_UPDATE_V4',
    'schema_version',1,
    'request_id',v_request_one,
    'turn',1,
    'base_revision',0,
    'inventory_batch_id',v_batch_id,
    'inventory_events_through_seq',v_through,
    'narrative',v_reply,
    'memory',v_memory_after,
    'updates',jsonb_build_array(
      jsonb_build_object('player_id',v_player_one,'xp_delta',0,'hp_delta',0),
      jsonb_build_object('player_id',v_player_two,'xp_delta',0,'hp_delta',0)
    ),
    'inventory_ops',jsonb_build_array(jsonb_build_object(
      'op_id','fixture-item-op-001',
      'player_id',v_player_one,
      'action','add',
      'item_id','custom:fixture-sword',
      'name','Fixture Sword',
      'quantity',1,
      'item_snapshot','{}'::jsonb
    )),
    'currency_ops',jsonb_build_array(jsonb_build_object(
      'op_id','fixture-currency-op-001',
      'player_id',v_player_one,
      'action','credit',
      'reason_code','quest_reward',
      'coins',jsonb_build_object('gp',25)
    )),
    'character_ops','[]'::jsonb,
    'spell_ops','[]'::jsonb,
    'engine_events',jsonb_build_object('combat','[]'::jsonb,'map','[]'::jsonb),
    'atlas_updates','[]'::jsonb,
    'journal_updates','[]'::jsonb
  );

  -- First NE attempt deliberately references a clue that is not yet in the
  -- current GM memory. V4 mechanics must commit, NE must reject atomically,
  -- and the scene projection must already include the NPC from the committed memory.
  v_ne_invalid := jsonb_build_object(
    'v',2,'turn_id','tur-1','tone','tense',
    'active_scene_npc_ids',jsonb_build_array('npc:deneme-tuccari'),
    'active_hooks',jsonb_build_array('Mühürün izini sür'),
    'resolved_hooks',jsonb_build_array('Eski borç'),
    'telemetry_summary',jsonb_build_object(
      'ended_with_question',false,
      'npc_reactions',jsonb_build_array('Deneme Tüccarı sesini alçalttı.'),
      'tension_delta',7,'travel_days_elapsed',0
    ),
    'state_updates',jsonb_build_object(
      'relationship_deltas',jsonb_build_array(jsonb_build_object(
        'pair_npc_id','npc:deneme-tuccari','pair_player_id',v_player_one,
        'pair_trust_delta',4,'pair_romance_delta',0,'pair_jealousy_delta',1
      )),
      'npc_knowledge_updates',jsonb_build_array(jsonb_build_object(
        'knowledge_npc_id','npc:deneme-tuccari',
        'known_fact_refs',jsonb_build_array('clue:missing-from-scene'),
        'learned_fact_refs',jsonb_build_array('clue:missing-from-scene'),
        'unaware_fact_refs','[]'::jsonb
      ))
    )
  );
  v_update := v_update || jsonb_build_object('ne',v_ne_invalid);

  v_result := public.dnd_apply_gm_update_v4(
    'GME2E01','fixture-gm-key-not-a-secret',v_reply,v_update,
    'Synthetic world state after first V4 acceptance.'
  );
  IF v_result->>'mechanical_status'<>'applied'
     OR v_result->>'narrative_status'<>'rejected'
     OR v_result->>'narrative_code'<>'NE_ATOMIC_STATE_REJECTED'
     OR v_result->>'narrative_detail_code'<>'NE_AWARENESS_REJECTED' THEN
    RAISE EXCEPTION 'NE_V2_INVALID_AWARENESS_NOT_REJECTED_ATOMICALLY: %',v_result;
  END IF;

  SELECT * INTO v_session_state
    FROM public.narrative_session_state WHERE room_id=v_room_id;
  IF NOT FOUND
     OR v_session_state.active_scene_npc_ids IS DISTINCT FROM '["npc:deneme-tuccari"]'::jsonb
     OR v_session_state.active_scene_fact_refs IS DISTINCT FROM '[]'::jsonb THEN
    RAISE EXCEPTION 'NE_V2_SCENE_PROJECTION_NOT_REFRESHED_FROM_COMMITTED_MEMORY: %',v_session_state;
  END IF;
  IF EXISTS(SELECT 1 FROM public.narrative_receipts WHERE room_id=v_room_id AND request_id=v_request_one)
     OR EXISTS(SELECT 1 FROM public.narrative_relationships WHERE room_id=v_room_id AND npc_id='npc:deneme-tuccari' AND player_id=v_player_one)
     OR EXISTS(SELECT 1 FROM public.narrative_npc_memory WHERE room_id=v_room_id AND npc_id='npc:deneme-tuccari') THEN
    RAISE EXCEPTION 'NE_V2_REJECTED_SUBTRANSACTION_LEFT_PARTIAL_WRITES';
  END IF;

  -- The clue becomes authoritative in GM memory after the rejected attempt.
  -- Retry uses the stored mechanical receipt; the wrapper refreshes the scene
  -- projection from this latest snapshot before validating NE knowledge changes.
  UPDATE public.dnd_rooms
     SET gm_memory=gm_memory || jsonb_build_object(
       'clues',jsonb_build_array(jsonb_build_object(
         'id','clue:kayip-muhur','title','Kayıp Mühür'
       ))
     )
   WHERE id=v_room_id;

  v_ne_valid := jsonb_build_object(
    'v',2,'turn_id','tur-1','tone','tense',
    'active_scene_npc_ids',jsonb_build_array('npc:deneme-tuccari'),
    'active_hooks',jsonb_build_array('Mühürün izini sür'),
    'resolved_hooks',jsonb_build_array('Eski borç'),
    'telemetry_summary',jsonb_build_object(
      'ended_with_question',false,
      'npc_reactions',jsonb_build_array('Deneme Tüccarı sesini alçalttı.'),
      'tension_delta',7,'travel_days_elapsed',0
    ),
    'state_updates',jsonb_build_object(
      'relationship_deltas',jsonb_build_array(jsonb_build_object(
        'pair_npc_id','npc:deneme-tuccari','pair_player_id',v_player_one,
        'pair_trust_delta',4,'pair_romance_delta',0,'pair_jealousy_delta',1
      )),
      'npc_knowledge_updates',jsonb_build_array(jsonb_build_object(
        'knowledge_npc_id','npc:deneme-tuccari',
        'known_fact_refs',jsonb_build_array('clue:kayip-muhur'),
        'learned_fact_refs',jsonb_build_array('clue:kayip-muhur'),
        'unaware_fact_refs','[]'::jsonb
      ))
    )
  );

  v_result := public.dnd_apply_gm_update_v4_narrative_retry_v1(
    'GME2E01','fixture-gm-key-not-a-secret',v_request_one,v_reply,v_ne_valid
  );
  IF v_result->>'mechanical_status'<>'replayed'
     OR v_result->>'narrative_status'<>'applied' THEN
    RAISE EXCEPTION 'NE_V2_VALID_SCENE_AWARE_RETRY_FAILED: %',v_result;
  END IF;

  SELECT * INTO v_session_state
    FROM public.narrative_session_state WHERE room_id=v_room_id;
  IF v_session_state.active_scene_npc_ids IS DISTINCT FROM '["npc:deneme-tuccari"]'::jsonb
     OR v_session_state.active_scene_fact_refs IS DISTINCT FROM '["clue:kayip-muhur"]'::jsonb
     OR v_session_state.last_tone<>'tense'
     OR v_session_state.tension<>7
     OR v_session_state.active_hooks IS DISTINCT FROM '["Mühürün izini sür"]'::jsonb
     OR v_session_state.resolved_hooks IS DISTINCT FROM '["Eski borç"]'::jsonb
     OR v_session_state.last_resolved_hooks IS DISTINCT FROM '["Eski borç"]'::jsonb
     OR v_session_state.last_npc_reactions IS DISTINCT FROM '["Deneme Tüccarı sesini alçalttı."]'::jsonb
     OR v_session_state.last_travel_days_elapsed<>0 THEN
    RAISE EXCEPTION 'NE_V2_SESSION_STATE_NOT_PERSISTED: %',v_session_state;
  END IF;

  SELECT * INTO v_relationship
    FROM public.narrative_relationships
   WHERE room_id=v_room_id AND npc_id='npc:deneme-tuccari' AND player_id=v_player_one;
  IF NOT FOUND OR v_relationship.trust<>4 OR v_relationship.romance<>0 OR v_relationship.jealousy<>1 THEN
    RAISE EXCEPTION 'NE_V2_RELATIONSHIP_DELTA_NOT_PERSISTED: %',v_relationship;
  END IF;

  SELECT jsonb_build_object(
    'known',known_fact_refs,'unaware',unaware_fact_refs
  ) INTO v_knowledge
    FROM public.narrative_npc_memory
   WHERE room_id=v_room_id AND npc_id='npc:deneme-tuccari';
  IF v_knowledge IS DISTINCT FROM jsonb_build_object(
    'known',jsonb_build_array('clue:kayip-muhur'),'unaware','[]'::jsonb
  ) THEN
    RAISE EXCEPTION 'NE_V2_NPC_KNOWLEDGE_NOT_PERSISTED: %',v_knowledge;
  END IF;

  -- The public SECURITY DEFINER wrapper must not bypass the canonical GM-key gate.
  v_wrong_key_rejected := false;
  BEGIN
    PERFORM public.dnd_apply_gm_update_v4_with_npc_agendas(
      'GME2E01','definitely-wrong-gm-key',v_reply,v_update,
      'Synthetic world state after first V4 acceptance.',
      jsonb_build_array(jsonb_build_object(
        'npc_id','npc:deneme-tuccari',
        'private_agenda','Unauthorized caller must never persist this private agenda seed.'
      ))
    );
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%NE_AUTH_REQUIRED%' THEN
      v_wrong_key_rejected := true;
    ELSE
      RAISE;
    END IF;
  END;
  IF NOT v_wrong_key_rejected THEN
    RAISE EXCEPTION 'NPC_PRIVATE_AGENDA_WRAPPER_ACCEPTED_WRONG_GM_KEY';
  END IF;
  SELECT private_agenda INTO v_private_agenda
    FROM public.narrative_npc_memory
   WHERE room_id=v_room_id AND npc_id='npc:deneme-tuccari';
  IF coalesce(btrim(v_private_agenda),'')<>'' THEN
    RAISE EXCEPTION 'NPC_PRIVATE_AGENDA_WRAPPER_WRONG_KEY_WROTE_DATA: %',v_private_agenda;
  END IF;

  -- The agenda wrapper must seed a generated private agenda atomically with
  -- an idempotent V4/NE replay, while preserving later GM-authored overrides.
  v_update := v_update || jsonb_build_object('ne',v_ne_valid);
  v_result := public.dnd_apply_gm_update_v4_with_npc_agendas(
    'GME2E01','fixture-gm-key-not-a-secret',v_reply,v_update,
    'Synthetic world state after first V4 acceptance.',
    jsonb_build_array(jsonb_build_object(
      'npc_id','npc:deneme-tuccari',
      'private_agenda','Kuzey kervanlarının eski rotasını öğrenmek ve bu bilgiyi kendi ticaret ağını genişletmek için kullanmak istiyor. Önce Raziel ile güven kurup sorularını dolaylı yoldan soracak.'
    ))
  );
  IF v_result->>'mechanical_status'<>'replayed'
     OR v_result->>'narrative_status'<>'replayed'
     OR v_result->>'npc_private_agendas_seeded'<>'1' THEN
    RAISE EXCEPTION 'NE_V2_NPC_PRIVATE_AGENDA_NOT_SEEDED_ATOMICALLY: %',v_result;
  END IF;
  SELECT private_agenda INTO v_private_agenda
    FROM public.narrative_npc_memory
   WHERE room_id=v_room_id AND npc_id='npc:deneme-tuccari';
  IF v_private_agenda NOT LIKE 'Kuzey kervanlarının eski rotasını öğrenmek%' THEN
    RAISE EXCEPTION 'NE_V2_NPC_PRIVATE_AGENDA_NOT_PERSISTED: %',v_private_agenda;
  END IF;
  UPDATE public.narrative_npc_memory
     SET private_agenda='GM tarafından elle belirlenmiş, otomatik olarak değişmemesi gereken gündem.'
   WHERE room_id=v_room_id AND npc_id='npc:deneme-tuccari';
  v_result := public.dnd_apply_gm_update_v4_with_npc_agendas(
    'GME2E01','fixture-gm-key-not-a-secret',v_reply,v_update,
    'Synthetic world state after first V4 acceptance.',
    jsonb_build_array(jsonb_build_object(
      'npc_id','npc:deneme-tuccari',
      'private_agenda','Otomatik üretim bu GM gündemini ezmemeli.'
    ))
  );
  IF v_result->>'mechanical_status'<>'replayed'
     OR v_result->>'npc_private_agendas_seeded'<>'0' THEN
    RAISE EXCEPTION 'NE_V2_NPC_PRIVATE_AGENDA_REPLAY_REWRITTEN: %',v_result;
  END IF;
  SELECT private_agenda INTO v_private_agenda
    FROM public.narrative_npc_memory
   WHERE room_id=v_room_id AND npc_id='npc:deneme-tuccari';
  IF v_private_agenda<>'GM tarafından elle belirlenmiş, otomatik olarak değişmemesi gereken gündem.' THEN
    RAISE EXCEPTION 'NE_V2_GM_PRIVATE_AGENDA_WAS_OVERWRITTEN: %',v_private_agenda;
  END IF;

  IF NOT EXISTS(
    SELECT 1 FROM public.narrative_receipts
     WHERE room_id=v_room_id AND request_id=v_request_one
       AND status='applied' AND accepted_turn_no=1
  ) THEN
    RAISE EXCEPTION 'NE_V2_APPLIED_RECEIPT_MISSING';
  END IF;

  -- A repeated Orchestrator operation returns only the original player-facing
  -- narrative; it does not expose memory/mechanical payload or private NPC context.
  v_safe_receipt_status:=public.dnd_get_gm_update_v4_receipt_status_v1(
    'GME2E01','fixture-gm-key-not-a-secret',v_request_one
  );
  IF v_safe_receipt_status->>'found'<>'true'
     OR v_safe_receipt_status->>'replayable'<>'true'
     OR v_safe_receipt_status->>'narrative' IS DISTINCT FROM v_reply
     OR v_safe_receipt_status->>'mechanical_status'<>'replayed'
     OR v_safe_receipt_status->>'narrative_status'<>'applied'
     OR (v_safe_receipt_status ?| ARRAY['mechanical_payload','memory','gm_memory','npcs']) THEN
    RAISE EXCEPTION 'V4_SAFE_RECEIPT_REPLAY_INVALID: %',v_safe_receipt_status;
  END IF;
  BEGIN
    PERFORM public.dnd_get_gm_update_v4_receipt_status_v1(
      'GME2E01','wrong-gm-key-for-test',v_request_one
    );
  EXCEPTION WHEN OTHERS THEN
    v_wrong_key_rejected := SQLERRM LIKE 'NE_AUTH_REQUIRED:%';
  END;
  IF NOT v_wrong_key_rejected THEN
    RAISE EXCEPTION 'V4_SAFE_RECEIPT_LOOKUP_AUTH_BYPASS';
  END IF;

  -- Keep the accepted NE digest on the replay path below.
  v_update := jsonb_set(v_update,'{ne}',v_ne_valid,true);


  -- V4 hafızasına yazılan yapılandırılmış şahsiyet, S-02'nin kullandığı
  -- GM-özel narrative context RPC'sinden aynı NPC kimliğiyle geri okunmalıdır.
  v_personality_read:=public.dnd_get_narrative_context_read_v1(
    'GME2E01','fixture-gm-key-not-a-secret',ARRAY['npc:deneme-tuccari']::text[]
  );
  IF v_personality_read #>> '{npc_context,0,profile,memory_profile,personality_profile_v1,primary_drive}'
       IS DISTINCT FROM 'Servet ve etki alanını büyütmek' THEN
    RAISE EXCEPTION 'V4_NPC_PERSONALITY_PROFILE_READBACK_FAILED: %',v_personality_read;
  END IF;
  IF v_personality_read #> '{session,last_resolved_hooks}'
       IS DISTINCT FROM '["Eski borç"]'::jsonb THEN
    RAISE EXCEPTION 'NE_V2_RECENT_RESOLVED_HOOKS_READBACK_FAILED: %',v_personality_read;
  END IF;
  IF v_personality_read #>> '{npc_context,0,current_state,facts,0}'
       IS DISTINCT FROM 'Hesabı peşin istedi.' THEN
    RAISE EXCEPTION 'V4_NPC_FACT_READBACK_FAILED: %',v_personality_read;
  END IF;
  -- Memory presence is intentionally false here: the explicit Orchestrator
  -- selection, not a stale in_scene flag, defines the active narrative roster.
  IF v_personality_read #>> '{npc_context,0,current_state,in_scene}' IS DISTINCT FROM 'false'
     OR v_personality_read #> '{session,stored_active_scene_npc_ids}'
       IS DISTINCT FROM '["npc:deneme-tuccari"]'::jsonb
     OR v_personality_read #>> '{context_limits,active_scene_npc_count}' IS DISTINCT FROM '1' THEN
    RAISE EXCEPTION 'V4_NPC_SCENE_SELECTION_READBACK_FAILED: %',v_personality_read;
  END IF;

  -- Database trigger must reject silent personality rewrites even when a caller
  -- bypasses the S-02 browser-side validation and writes gm_memory directly.
  SELECT gm_memory INTO v_memory_before FROM public.dnd_rooms WHERE id=v_room_id;
  -- A first profile cannot skip revision 1.
  v_personality_attempt := v_personality_profile || jsonb_build_object(
    'npc_id','npc:invalid-first-revision',
    'revision',2
  );
  v_memory_attempt := jsonb_set(
    v_memory_before,
    '{npcs}',
    coalesce(v_memory_before->'npcs','[]'::jsonb) || jsonb_build_array(
      jsonb_build_object('id','npc:invalid-first-revision','personality_profile_v1',v_personality_attempt)
    ),
    true
  );
  v_caught := false;
  BEGIN
    UPDATE public.dnd_rooms SET gm_memory=v_memory_attempt WHERE id=v_room_id;
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM LIKE 'NPC_PERSONALITY_INITIAL_PROFILE_INVALID:%';
  END;
  IF NOT v_caught THEN
    RAISE EXCEPTION 'NPC_PERSONALITY_FIRST_PROFILE_REVISION_ACCEPTED: revision 2 was not rejected.';
  END IF;

  -- A first profile cannot begin in established status.
  v_personality_attempt := v_personality_profile || jsonb_build_object(
    'npc_id','npc:invalid-first-status',
    'status','established',
    'revision',1
  );
  v_memory_attempt := jsonb_set(
    v_memory_before,
    '{npcs}',
    coalesce(v_memory_before->'npcs','[]'::jsonb) || jsonb_build_array(
      jsonb_build_object('id','npc:invalid-first-status','personality_profile_v1',v_personality_attempt)
    ),
    true
  );
  v_caught := false;
  BEGIN
    UPDATE public.dnd_rooms SET gm_memory=v_memory_attempt WHERE id=v_room_id;
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM LIKE 'NPC_PERSONALITY_INITIAL_PROFILE_INVALID:%';
  END;
  IF NOT v_caught THEN
    RAISE EXCEPTION 'NPC_PERSONALITY_FIRST_PROFILE_STATUS_ACCEPTED: established first profile was not rejected.';
  END IF;
  v_personality_attempt:=v_personality_profile||jsonb_build_object(
    'primary_drive','Daha fazla servet, kanıtsız yeni yön');
  v_memory_attempt:=jsonb_set(v_memory_before,'{npcs,0,personality_profile_v1}',v_personality_attempt,false);
  v_caught:=false;
  BEGIN
    UPDATE public.dnd_rooms SET gm_memory=v_memory_attempt WHERE id=v_room_id;
  EXCEPTION WHEN OTHERS THEN
    v_caught:=true;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'NPC_PERSONALITY_DB_GUARD_ACCEPTED_UNAPPROVED_REWRITE'; END IF;

  -- A single new observation cannot authorize a personality revision.
  v_personality_attempt:=v_personality_profile||jsonb_build_object(
    'revision',2,
    'primary_drive','Daha fazla servet, tek olayla değiştirilemez',
    'evidence',(v_personality_profile->'evidence')||jsonb_build_object(
      'observed',(v_personality_profile #> '{evidence,observed}')||jsonb_build_array('Yalnızca bir yeni olay')
    )
  );
  v_memory_attempt:=jsonb_set(v_memory_before,'{npcs,0,personality_profile_v1}',v_personality_attempt,false);
  v_caught:=false;
  BEGIN
    UPDATE public.dnd_rooms SET gm_memory=v_memory_attempt WHERE id=v_room_id;
  EXCEPTION WHEN OTHERS THEN
    v_caught:=true;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'NPC_PERSONALITY_DB_GUARD_ACCEPTED_ONE_EVENT_REVISION'; END IF;

  -- A profiled NPC record cannot be removed from the room memory collection.
  v_memory_attempt:=jsonb_set(v_memory_before,'{npcs}','[]'::jsonb,false);
  v_caught:=false;
  BEGIN
    UPDATE public.dnd_rooms SET gm_memory=v_memory_attempt WHERE id=v_room_id;
  EXCEPTION WHEN OTHERS THEN
    v_caught:=true;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'NPC_PERSONALITY_DB_GUARD_ALLOWED_PROFILE_DELETION'; END IF;

  -- Two new observed events plus a meaningful stable-trait change allow a
  -- controlled provisional -> established revision.
  v_personality_attempt:=v_personality_profile||jsonb_build_object(
    'status','established',
    'revision',2,
    'temperament',jsonb_build_array('proud','resentful'),
    'evidence',(v_personality_profile->'evidence')||jsonb_build_object(
      'observed',(v_personality_profile #> '{evidence,observed}')||
        jsonb_build_array('İlk yeni ve tutarlı olay','İkinci yeni ve tutarlı olay')
    )
  );
  v_memory_attempt:=jsonb_set(v_memory_before,'{npcs,0,personality_profile_v1}',v_personality_attempt,false);
  UPDATE public.dnd_rooms SET gm_memory=v_memory_attempt WHERE id=v_room_id;
  v_personality_profile:=v_personality_attempt;
  v_personality_read:=public.dnd_get_narrative_context_read_v1(
    'GME2E01','fixture-gm-key-not-a-secret',ARRAY['npc:deneme-tuccari']::text[]
  );
  IF v_personality_read #>> '{npc_context,0,profile,memory_profile,personality_profile_v1,revision}' IS DISTINCT FROM '2'
     OR v_personality_read #>> '{npc_context,0,profile,memory_profile,personality_profile_v1,status}' IS DISTINCT FROM 'established' THEN
    RAISE EXCEPTION 'NPC_PERSONALITY_DB_GUARD_APPROVED_REVISION_READBACK_FAILED: %',v_personality_read;
  END IF;

  SELECT (character #>> '{inventoryState,currency,gp}')::bigint,
         jsonb_array_length(character #> '{inventoryState,items}')
    INTO v_gp,v_items
    FROM public.dnd_players WHERE id=v_player_one;
  IF v_gp<>30 OR v_items<>1 THEN RAISE EXCEPTION 'V4_ITEM_OR_CURRENCY_RESULT_INVALID'; END IF;

  SELECT count(*) INTO v_count FROM public.dnd_inventory_op_receipts
   WHERE room_id=v_room_id AND op_id='fixture-item-op-001';
  IF v_count<>1 THEN RAISE EXCEPTION 'V4_INVENTORY_OPERATION_RECEIPT_INVALID'; END IF;
  SELECT count(*) INTO v_count FROM public.dnd_currency_ledger
   WHERE room_id=v_room_id AND op_id='fixture-currency-op-001';
  IF v_count<>1 THEN RAISE EXCEPTION 'V4_CURRENCY_LEDGER_INVALID'; END IF;
  SELECT count(*) INTO v_count FROM public.dnd_gm_update_v4_receipts
   WHERE room_id=v_room_id AND request_id=v_request_one AND mechanical_payload IS NOT NULL;
  IF v_count<>1 THEN RAISE EXCEPTION 'V4_MECHANICAL_RECEIPT_INVALID'; END IF;
  SELECT status INTO v_receipt_status FROM public.dnd_memory_shadow_runs
   WHERE room_id=v_room_id AND request_id=v_request_one;
  IF v_receipt_status<>'applied' THEN RAISE EXCEPTION 'V4_SHADOW_NOT_MARKED_APPLIED'; END IF;
  SELECT proof_status INTO v_receipt_status FROM public.dnd_memory_evidence_events
   WHERE room_id=v_room_id AND operation_id=1;
  IF v_receipt_status<>'gm_authored' THEN RAISE EXCEPTION 'V4_GM_NARRATIVE_PROOF_STATUS_INVALID'; END IF;

  -- Player character save path cannot alter the server-owned currency ledger balance.
  SELECT character INTO v_character FROM public.dnd_players WHERE id=v_player_one;
  v_character:=jsonb_set(v_character,'{inventoryState,currency,gp}',to_jsonb(999::bigint),true);
  v_caught:=false;
  BEGIN
    PERFORM public.dnd_save_character_v4(
      'GME2E01','fixture-invite-key-not-a-secret',v_player_one,v_character
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught:=true;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'V4_PLAYER_CHARACTER_SAVE_CHANGED_CURRENCY'; END IF;
  SELECT (character #>> '{inventoryState,currency,gp}')::bigint
    INTO v_gp FROM public.dnd_players WHERE id=v_player_one;
  IF v_gp<>30 THEN RAISE EXCEPTION 'V4_PLAYER_CURRENCY_TAMPER_CHANGED_BALANCE'; END IF;

  SELECT last_seq INTO v_last_seq FROM public.dnd_gm_inventory_cursors WHERE room_id=v_room_id;
  SELECT consumed_at INTO v_batch_consumed FROM public.dnd_gm_inventory_batches WHERE batch_id=v_batch_id;
  IF v_last_seq<>v_through OR v_batch_consumed IS NULL THEN RAISE EXCEPTION 'V4_INVENTORY_BATCH_NOT_CONSUMED'; END IF;

  -- Same request + same payload must replay without reapplying money or items.
  v_replay := public.dnd_apply_gm_update_v4(
    'GME2E01','fixture-gm-key-not-a-secret',v_reply,v_update,
    'Synthetic world state after first V4 acceptance.'
  );
  IF v_replay->>'mechanical_status'<>'replayed'
     OR v_replay->>'narrative_status'<>'replayed'
     OR v_replay->>'narrative_code'<>'NE_REPLAYED'
     OR coalesce((v_replay->>'idempotent_replay')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'V4_AND_NE_V2_IDEMPOTENT_REPLAY_FAILED: %',v_replay;
  END IF;
  SELECT (character #>> '{inventoryState,currency,gp}')::bigint,
         jsonb_array_length(character #> '{inventoryState,items}')
    INTO v_gp,v_items FROM public.dnd_players WHERE id=v_player_one;
  SELECT count(*) INTO v_count FROM public.dnd_currency_ledger
   WHERE room_id=v_room_id AND op_id='fixture-currency-op-001';
  IF v_gp<>30 OR v_items<>1 OR v_count<>1 THEN RAISE EXCEPTION 'V4_REPLAY_DUPLICATED_SIDE_EFFECT'; END IF;

  -- Reusing an applied request_id with a different body must be rejected.
  v_caught := false;
  BEGIN
    PERFORM public.dnd_apply_gm_update_v4(
      'GME2E01','fixture-gm-key-not-a-secret',v_reply,
      v_update || jsonb_build_object('narrative','Different payload under the same request id.'),
      'Synthetic world state after first V4 acceptance.'
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught := true;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'V4_REQUEST_ID_DIGEST_CONFLICT_NOT_REJECTED'; END IF;
  SELECT count(*) INTO v_count FROM public.dnd_currency_ledger
   WHERE room_id=v_room_id AND op_id='fixture-currency-op-001';
  IF v_count<>1 THEN RAISE EXCEPTION 'V4_DIGEST_CONFLICT_CHANGED_LEDGER'; END IF;

  -- Prepare a second preview, then force insufficient balance after the V3 memory write.
  SELECT gm_memory INTO v_memory_before FROM public.dnd_rooms WHERE id=v_room_id;
  v_memory_after := v_memory_before || jsonb_build_object(
    'revision',2,
    'campaign','Synthetic campaign summary prepared for atomic rollback test.'
  );
  v_memory_diff := jsonb_build_object(
    'version',1,
    'operations',jsonb_build_array(jsonb_build_object(
      'operation_id',2,'collection','campaign','subject_key','campaign','change','updated'
    ))
  );
  v_events := jsonb_build_array(jsonb_build_object(
    'operation_id',2,'event_kind','campaign','collection','campaign',
    'subject_key','campaign','change_type','updated',
    'label','Rollback campaign',
    'claim','Campaign summary prepared for atomic rollback test.',
    'basis','gm_narrative','proof_present',true,
    'source_excerpt','campaign fixture retry'
  ));
  v_batch := public.dnd_get_gm_inventory_delta_v4('GME2E01','fixture-gm-key-not-a-secret',false);
  v_batch_id := (v_batch->>'batch_id')::uuid;
  v_through := (v_batch->>'through_seq')::bigint;
  v_shadow := public.dnd_record_memory_shadow_v1(
    'GME2E01','fixture-gm-key-not-a-secret',v_request_two,2,1,
    v_batch_id,v_through,v_memory_before,v_memory_after,v_memory_diff,'{}'::jsonb,v_events,v_reply_two
  );
  IF coalesce((v_shadow->>'saved')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'V4_SECOND_SHADOW_PREVIEW_FAILED';
  END IF;

  v_update := jsonb_build_object(
    'protocol','GM_UPDATE_V4','schema_version',1,
    'request_id',v_request_two,'turn',2,'base_revision',1,
    'inventory_batch_id',v_batch_id,'inventory_events_through_seq',v_through,
    'narrative',v_reply_two,'memory',v_memory_after,
    'updates',jsonb_build_array(
      jsonb_build_object('player_id',v_player_one,'xp_delta',0,'hp_delta',0),
      jsonb_build_object('player_id',v_player_two,'xp_delta',0,'hp_delta',0)
    ),
    'inventory_ops','[]'::jsonb,
    'currency_ops',jsonb_build_array(jsonb_build_object(
      'op_id','fixture-currency-op-insufficient',
      'player_id',v_player_one,'action','debit','reason_code','fine',
      'coins',jsonb_build_object('gp',999)
    )),
    'character_ops','[]'::jsonb,'spell_ops','[]'::jsonb,
    'engine_events',jsonb_build_object('combat','[]'::jsonb,'map','[]'::jsonb),
    'atlas_updates','[]'::jsonb,'journal_updates','[]'::jsonb,
    'ne',jsonb_build_object(
      'v',2,'turn_id','tur-2','tone','matter_of_fact',
      'active_scene_npc_ids',jsonb_build_array('npc:deneme-tuccari'),
      'active_hooks',jsonb_build_array('Kervan yükünün teslimi izlenecek'),
      'resolved_hooks',jsonb_build_array('Mühür teslim edildi'),
      'telemetry_summary',jsonb_build_object(
        'ended_with_question',false,
        'npc_reactions',jsonb_build_array('Deneme Tüccarı konuşmayı noktaladı.'),
        'tension_delta',-1,'travel_days_elapsed',0
      ),
      'state_updates',jsonb_build_object(
        'relationship_deltas','[]'::jsonb,
        'npc_knowledge_updates','[]'::jsonb
      )
    )
  );

  v_caught := false;
  BEGIN
    PERFORM public.dnd_apply_gm_update_v4(
      'GME2E01','fixture-gm-key-not-a-secret',v_reply_two,v_update,
      'Synthetic world state for rollback test.'
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught := true;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'V4_INSUFFICIENT_BALANCE_NOT_REJECTED'; END IF;

  SELECT * INTO v_session_state
    FROM public.narrative_session_state WHERE room_id=v_room_id;
  IF v_session_state.last_resolved_hooks IS DISTINCT FROM '["Eski borç"]'::jsonb THEN
    RAISE EXCEPTION 'NE_V2_FAILED_MECHANICAL_TURN_CHANGED_RECENT_RESOLUTIONS: %',v_session_state;
  END IF;

  SELECT gm_memory->>'revision',turn_no
    INTO v_revision,v_turn_no
    FROM public.dnd_rooms WHERE id=v_room_id;
  IF v_revision<>'1' OR v_turn_no<>2 THEN
    RAISE EXCEPTION 'V4_FAILED_CURRENCY_OPERATION_DID_NOT_ROLL_BACK_MEMORY_OR_TURN';
  END IF;
  SELECT (character #>> '{inventoryState,currency,gp}')::bigint
    INTO v_gp FROM public.dnd_players WHERE id=v_player_one;
  IF v_gp<>30 THEN RAISE EXCEPTION 'V4_FAILED_CURRENCY_OPERATION_CHANGED_BALANCE'; END IF;
  SELECT count(*) INTO v_count FROM public.dnd_currency_ledger
   WHERE room_id=v_room_id AND op_id='fixture-currency-op-insufficient';
  IF v_count<>0 THEN RAISE EXCEPTION 'V4_FAILED_CURRENCY_OPERATION_WROTE_LEDGER'; END IF;
  IF EXISTS(SELECT 1 FROM public.dnd_gm_update_v4_receipts WHERE room_id=v_room_id AND request_id=v_request_two) THEN
    RAISE EXCEPTION 'V4_FAILED_CURRENCY_OPERATION_WROTE_RECEIPT';
  END IF;
  SELECT consumed_at INTO v_batch_consumed FROM public.dnd_gm_inventory_batches WHERE batch_id=v_batch_id;
  IF v_batch_consumed IS NOT NULL THEN RAISE EXCEPTION 'V4_FAILED_CURRENCY_OPERATION_CONSUMED_BATCH'; END IF;
  SELECT status INTO v_receipt_status FROM public.dnd_memory_shadow_runs
   WHERE room_id=v_room_id AND request_id=v_request_two;
  IF v_receipt_status<>'previewed' THEN RAISE EXCEPTION 'V4_FAILED_APPLY_CHANGED_SHADOW_PREVIEW'; END IF;

  -- A failed transaction committed nothing; the same request can safely be corrected and retried.
  v_update := v_update || jsonb_build_object(
    'currency_ops',jsonb_build_array(jsonb_build_object(
      'op_id','fixture-currency-op-002',
      'player_id',v_player_two,'action','credit','reason_code','quest_reward',
      'coins',jsonb_build_object('gp',5)
    ))
  );
  v_result := public.dnd_apply_gm_update_v4(
    'GME2E01','fixture-gm-key-not-a-secret',v_reply_two,v_update,
    'Synthetic world state after retry.'
  );
  IF v_result->>'mechanical_status'<>'applied' THEN RAISE EXCEPTION 'V4_CORRECTED_RETRY_NOT_APPLIED: %',v_result; END IF;

  SELECT (character #>> '{inventoryState,currency,gp}')::bigint
    INTO v_gp FROM public.dnd_players WHERE id=v_player_two;
  IF v_gp<>5 THEN RAISE EXCEPTION 'V4_SECOND_PLAYER_CURRENCY_ISOLATION_FAILED'; END IF;

  SELECT * INTO v_session_state
    FROM public.narrative_session_state WHERE room_id=v_room_id;
  IF v_session_state.last_resolved_hooks IS DISTINCT FROM '["Mühür teslim edildi"]'::jsonb
     OR jsonb_array_length(v_session_state.resolved_hooks)<>2
     OR NOT (v_session_state.resolved_hooks @> '["Eski borç"]'::jsonb)
     OR NOT (v_session_state.resolved_hooks @> '["Mühür teslim edildi"]'::jsonb) THEN
    RAISE EXCEPTION 'NE_V2_LATEST_AND_CUMULATIVE_RESOLUTIONS_DIVERGED: %',v_session_state;
  END IF;

  v_personality_read:=public.dnd_get_narrative_context_read_v1(
    'GME2E01','fixture-gm-key-not-a-secret',ARRAY['npc:deneme-tuccari']::text[]
  );
  IF v_personality_read #> '{session,last_resolved_hooks}'
       IS DISTINCT FROM '["Mühür teslim edildi"]'::jsonb THEN
    RAISE EXCEPTION 'NE_V2_SECOND_TURN_RECENT_RESOLVED_RPC_READBACK_FAILED: %',v_personality_read;
  END IF;

  v_replay := public.dnd_apply_gm_update_v4(
    'GME2E01','fixture-gm-key-not-a-secret',v_reply_two,v_update,
    'Synthetic world state after retry.'
  );
  IF v_replay->>'mechanical_status'<>'replayed' THEN RAISE EXCEPTION 'V4_SECOND_IDEMPOTENT_REPLAY_FAILED'; END IF;
  SELECT count(*) INTO v_count FROM public.dnd_currency_ledger
   WHERE room_id=v_room_id AND op_id IN ('fixture-currency-op-001','fixture-currency-op-002');
  IF v_count<>2 THEN RAISE EXCEPTION 'V4_SECOND_REPLAY_DUPLICATED_LEDGER'; END IF;

  -- Stale memory revisions are rejected before any state mutation.
  v_caught := false;
  BEGIN
    PERFORM public.dnd_apply_gm_update_v4(
      'GME2E01','fixture-gm-key-not-a-secret',v_reply_two,
      v_update || jsonb_build_object(
        'request_id','30000000-0000-4000-8000-000000000003',
        'turn',3,
        'base_revision',0
      ),
      'Synthetic world state after retry.'
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught := true;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'V4_STALE_REVISION_NOT_REJECTED'; END IF;

  IF (SELECT count(*) FROM public.dnd_gm_update_v4_receipts WHERE room_id=v_room_id)<>2 THEN
    RAISE EXCEPTION 'V4_RECEIPT_COUNT_INVALID';
  END IF;
  IF (SELECT count(*) FROM public.dnd_memory_shadow_runs WHERE room_id=v_room_id AND status='applied')<>2 THEN
    RAISE EXCEPTION 'V4_APPLIED_SHADOW_COUNT_INVALID';
  END IF;

  -- A V4 write without a matching A16.34.7 preview must fail closed and roll back.
  SELECT gm_memory INTO v_memory_before FROM public.dnd_rooms WHERE id=v_room_id;
  v_memory_after:=v_memory_before || jsonb_build_object(
    'revision',3,
    'campaign','Synthetic campaign summary must not apply without shadow proof.'
  );
  v_batch:=public.dnd_get_gm_inventory_delta_v4('GME2E01','fixture-gm-key-not-a-secret',false);
  v_batch_id:=(v_batch->>'batch_id')::uuid;
  v_through:=(v_batch->>'through_seq')::bigint;
  v_update:=jsonb_build_object(
    'protocol','GM_UPDATE_V4','schema_version',1,
    'request_id','30000000-0000-4000-8000-000000000004',
    'turn',3,'base_revision',2,
    'inventory_batch_id',v_batch_id,'inventory_events_through_seq',v_through,
    'narrative','Unpreviewed V4 update must be rejected.',
    'memory',v_memory_after,
    'updates',jsonb_build_array(
      jsonb_build_object('player_id',v_player_one,'xp_delta',0,'hp_delta',0),
      jsonb_build_object('player_id',v_player_two,'xp_delta',0,'hp_delta',0)
    ),
    'inventory_ops','[]'::jsonb,'currency_ops','[]'::jsonb,
    'character_ops','[]'::jsonb,'spell_ops','[]'::jsonb,
    'engine_events',jsonb_build_object('combat','[]'::jsonb,'map','[]'::jsonb),
    'atlas_updates','[]'::jsonb,'journal_updates','[]'::jsonb
  );
  v_caught:=false;
  BEGIN
    PERFORM public.dnd_apply_gm_update_v4(
      'GME2E01','fixture-gm-key-not-a-secret',
      'Unpreviewed V4 update must be rejected.',v_update,
      'Synthetic world state for missing-shadow test.'
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught:=true;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'V4_WRITE_WITHOUT_SHADOW_PREVIEW_WAS_ACCEPTED'; END IF;
  SELECT gm_memory->>'revision',turn_no
    INTO v_revision,v_turn_no
    FROM public.dnd_rooms WHERE id=v_room_id;
  IF v_revision<>'2' OR v_turn_no<>3 THEN
    RAISE EXCEPTION 'V4_MISSING_SHADOW_DID_NOT_ROLL_BACK_MEMORY_OR_TURN';
  END IF;
  IF EXISTS(
    SELECT 1 FROM public.dnd_gm_update_v4_receipts
    WHERE room_id=v_room_id AND request_id='30000000-0000-4000-8000-000000000004'
  ) THEN RAISE EXCEPTION 'V4_MISSING_SHADOW_WROTE_RECEIPT'; END IF;
  SELECT consumed_at INTO v_batch_consumed FROM public.dnd_gm_inventory_batches WHERE batch_id=v_batch_id;
  IF v_batch_consumed IS NOT NULL THEN RAISE EXCEPTION 'V4_MISSING_SHADOW_CONSUMED_BATCH'; END IF;

  RAISE NOTICE 'PASS: V3/V4 real PostgreSQL apply, shadow proof required, player currency tamper blocked, inventory/currency ledger, idempotent replay, digest conflict, atomic rollback and stale revision.';

END
$accept$;
