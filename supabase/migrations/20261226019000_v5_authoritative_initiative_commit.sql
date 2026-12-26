-- V5 authoritative initiative completion.
-- GM approval and S-02 receipts are verified before the encounter transitions
-- from collecting_initiative to active in one transaction.
BEGIN;

ALTER TABLE gm_combat.encounters
  ADD COLUMN IF NOT EXISTS initiative_state jsonb;

CREATE OR REPLACE FUNCTION public.gm_v5_get_npc_combat_profile_revision_v1(
  p_room_id uuid,p_encounter_id uuid,p_gm_user_id uuid,p_actor_id text,p_profile_digest text
) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat
AS $fn$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_next integer;
  v_existing gm_combat.npc_combat_profiles%ROWTYPE;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_NPC_PROFILE_REVISION_SERVICE_REQUIRED';
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id;
  IF NOT FOUND OR v_encounter.created_by IS DISTINCT FROM p_gm_user_id
     OR v_encounter.status<>'collecting_initiative'
     OR NOT EXISTS (
       SELECT 1 FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs') n(value)
        WHERE n.value->>'actor_id'=p_actor_id
     ) THEN
    RAISE EXCEPTION 'V5_NPC_PROFILE_REVISION_ENCOUNTER_INVALID';
  END IF;
  IF p_profile_digest IS NOT NULL AND p_profile_digest ~ '^sha256:[0-9a-f]{64}END;
$fn$;

CREATE OR REPLACE FUNCTION public.gm_v5_commit_initiative_v1(
  p_room_id uuid,
  p_encounter_id uuid,
  p_expected_revision bigint,
  p_gm_user_id uuid,
  p_command_id uuid,
  p_operation_id uuid,
  p_request_id uuid,
  p_idempotency_key text,
  p_request_digest text,
  p_order jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat
AS $fn$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_existing gm_combat.owner_command_receipts%ROWTYPE;
  v_player_receipts jsonb;
  v_npc_receipts jsonb;
  v_expected_players text[];
  v_expected_npcs text[];
  v_seen text[] := ARRAY[]::text[];
  v_order jsonb := '[]'::jsonb;
  v_item jsonb;
  v_player jsonb;
  v_npc gm_combat.npc_initiative_receipts%ROWTYPE;
  v_actor_id text;
  v_actor_type text;
  v_display_name text;
  v_natural integer;
  v_dex integer;
  v_modifier integer;
  v_total integer;
  v_receipt_id uuid;
  v_previous_total integer := NULL;
  v_previous_dex integer := NULL;
  v_expected_count integer;
  v_new_revision bigint;
  v_event_id uuid := gen_random_uuid();
  v_result_id uuid := gen_random_uuid();
  v_state jsonb;
  v_receipt jsonb;
  v_commit_at timestamptz := clock_timestamp();
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_INITIATIVE_COMMIT_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_encounter_id IS NULL OR p_expected_revision IS NULL
     OR p_expected_revision<1 OR p_gm_user_id IS NULL OR p_command_id IS NULL
     OR p_operation_id IS NULL OR p_request_id IS NULL
     OR p_idempotency_key IS NULL OR length(p_idempotency_key) NOT BETWEEN 8 AND 180
     OR p_request_digest IS NULL OR p_request_digest !~ '^sha256:[0-9a-f]{64}$'
     OR jsonb_typeof(p_order) IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_order)<2 OR jsonb_array_length(p_order)>16 THEN
    RAISE EXCEPTION 'V5_INITIATIVE_COMMIT_INPUT_INVALID';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(
    'gm_combat:initiative:' || p_room_id::text || ':' || p_encounter_id::text,0));

  SELECT * INTO v_existing FROM gm_combat.owner_command_receipts
   WHERE room_id=p_room_id AND idempotency_key=p_idempotency_key FOR UPDATE;
  IF FOUND THEN
    IF v_existing.request_digest<>p_request_digest OR v_existing.command_id<>p_command_id THEN
      RETURN jsonb_build_object('status','conflict','error_code','INITIATIVE_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN jsonb_build_object('status','duplicate','result_id',v_existing.result_id,
      'resulting_revision',v_existing.resulting_revision,'receipt',v_existing.receipt);
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id FOR UPDATE;
  IF NOT FOUND OR v_encounter.created_by IS DISTINCT FROM p_gm_user_id
     OR v_encounter.status<>'collecting_initiative'
     OR v_encounter.revision IS DISTINCT FROM p_expected_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','INITIATIVE_ENCOUNTER_REVISION_OR_GM_MISMATCH');
  END IF;

  SELECT coalesce(array_agg(x.value->>'actor_id' ORDER BY x.value->>'actor_id'),'{}'::text[])
    INTO v_expected_players
    FROM jsonb_array_elements(v_encounter.roster_snapshot->'players') x(value);
  SELECT coalesce(array_agg(x.value->>'actor_id' ORDER BY x.value->>'actor_id'),'{}'::text[])
    INTO v_expected_npcs
    FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs') x(value);
  v_expected_count := cardinality(v_expected_players)+cardinality(v_expected_npcs);
  IF v_expected_count<2 OR v_expected_count>16 OR jsonb_array_length(p_order)<>v_expected_count THEN
    RETURN jsonb_build_object('status','rejected','error_code','INITIATIVE_ORDER_ROSTER_SIZE_MISMATCH');
  END IF;

  v_player_receipts := public.s02_get_gm_initiative_receipts_v1(p_room_id);
  IF v_player_receipts->>'status'<>'ready'
     OR coalesce((v_player_receipts->>'expected_count')::integer,-1)<>cardinality(v_expected_players)
     OR coalesce((v_player_receipts->>'received_count')::integer,-1)<>cardinality(v_expected_players) THEN
    RETURN jsonb_build_object('status','pending','error_code','S02_PLAYER_INITIATIVE_RECEIPTS_INCOMPLETE',
      'player_receipts',v_player_receipts);
  END IF;

  SELECT count(*)::integer INTO v_expected_count
    FROM gm_combat.npc_initiative_receipts
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=ANY(v_expected_npcs);
  IF v_expected_count<>cardinality(v_expected_npcs) THEN
    RETURN jsonb_build_object('status','pending','error_code','S02_NPC_INITIATIVE_RECEIPTS_INCOMPLETE',
      'expected_npcs',cardinality(v_expected_npcs),'received_npcs',v_expected_count);
  END IF;

  FOR v_item IN SELECT value FROM jsonb_array_elements(p_order)
  LOOP
    IF jsonb_typeof(v_item) IS DISTINCT FROM 'object'
       OR jsonb_object_length(v_item)<>8
       OR NOT (v_item ?& ARRAY['actor_id','actor_type','display_name','natural','dex_score','dex_modifier','initiative_total','receipt_id']) THEN
      RAISE EXCEPTION 'V5_INITIATIVE_ORDER_ENTRY_INVALID';
    END IF;
    v_actor_id:=v_item->>'actor_id';
    v_actor_type:=v_item->>'actor_type';
    v_display_name:=left(btrim(coalesce(v_item->>'display_name','')),100);
    IF v_actor_id IS NULL OR v_actor_id=ANY(v_seen) OR v_display_name=''
       OR v_actor_type NOT IN ('player','npc')
       OR coalesce(v_item->>'natural','') !~ '^[0-9]{1,2}$'
       OR coalesce(v_item->>'dex_score','') !~ '^[0-9]{1,2}$'
       OR coalesce(v_item->>'dex_modifier','') !~ '^-?[0-9]{1,2}$'
       OR coalesce(v_item->>'initiative_total','') !~ '^-?[0-9]{1,3}$'
       OR coalesce(v_item->>'receipt_id','') !~ '^[0-9a-f-]{36}$' THEN
      RAISE EXCEPTION 'V5_INITIATIVE_ORDER_ENTRY_INVALID';
    END IF;
    v_natural:=(v_item->>'natural')::integer;
    v_dex:=(v_item->>'dex_score')::integer;
    v_modifier:=(v_item->>'dex_modifier')::integer;
    v_total:=(v_item->>'initiative_total')::integer;
    v_receipt_id:=(v_item->>'receipt_id')::uuid;
    IF v_natural NOT BETWEEN 1 AND 20 OR v_dex NOT BETWEEN 1 AND 30
       OR v_modifier<>floor((v_dex-10)::numeric/2)::integer
       OR v_total<>v_natural+v_modifier THEN
      RAISE EXCEPTION 'V5_INITIATIVE_ORDER_ARITHMETIC_INVALID';
    END IF;

    IF v_actor_type='player' THEN
      IF NOT v_actor_id=ANY(v_expected_players) THEN
        RAISE EXCEPTION 'V5_INITIATIVE_ORDER_ACTOR_NOT_IN_ROSTER';
      END IF;
      SELECT value INTO v_player
        FROM jsonb_array_elements(v_player_receipts->'results') x(value)
       WHERE x.value->>'member_id'=v_actor_id;
      IF v_player IS NULL
         OR v_player->>'receipt_id'<>v_receipt_id::text
         OR (v_player->>'natural')::integer<>v_natural
         OR (v_player->>'dex_score')::integer<>v_dex
         OR (v_player->>'dex_modifier')::integer<>v_modifier
         OR (v_player->>'initiative_total')::integer<>v_total THEN
        RAISE EXCEPTION 'V5_INITIATIVE_PLAYER_RECEIPT_MISMATCH';
      END IF;
      SELECT coalesce(x.value->>'display_name',v_actor_id) INTO v_display_name
        FROM jsonb_array_elements(v_encounter.roster_snapshot->'players') x(value)
       WHERE x.value->>'actor_id'=v_actor_id;
    ELSE
      IF NOT v_actor_id=ANY(v_expected_npcs) THEN
        RAISE EXCEPTION 'V5_INITIATIVE_ORDER_ACTOR_NOT_IN_ROSTER';
      END IF;
      SELECT * INTO v_npc FROM gm_combat.npc_initiative_receipts
       WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_actor_id;
      IF NOT FOUND OR v_npc.receipt_id<>v_receipt_id
         OR v_npc.encounter_revision<>p_expected_revision
         OR v_npc.natural_roll<>v_natural OR v_npc.dex_score<>v_dex
         OR v_npc.dex_modifier<>v_modifier OR v_npc.initiative_total<>v_total
         OR v_npc.rolled_by<>p_gm_user_id THEN
        RAISE EXCEPTION 'V5_INITIATIVE_NPC_RECEIPT_MISMATCH';
      END IF;
      SELECT coalesce(x.value->>'display_name',v_actor_id) INTO v_display_name
        FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs') x(value)
       WHERE x.value->>'actor_id'=v_actor_id;
    END IF;

    IF v_previous_total IS NOT NULL THEN
      IF v_previous_total<v_total OR (v_previous_total=v_total AND v_previous_dex<v_dex) THEN
        RAISE EXCEPTION 'V5_INITIATIVE_ORDER_NOT_SORTED';
      END IF;
      IF v_previous_total=v_total AND v_previous_dex=v_dex THEN
        RETURN jsonb_build_object('status','awaiting_tiebreak','error_code','INITIATIVE_TIE_REQUIRES_EXPLICIT_RESOLUTION');
      END IF;
    END IF;
    v_seen:=array_append(v_seen,v_actor_id);
    v_previous_total:=v_total;
    v_previous_dex:=v_dex;
    v_order:=v_order||jsonb_build_array(jsonb_build_object(
      'actor_id',v_actor_id,'actor_type',v_actor_type,'display_name',v_display_name,
      'natural',v_natural,'dex_score',v_dex,'dex_modifier',v_modifier,
      'initiative_total',v_total,'receipt_id',v_receipt_id));
  END LOOP;

  IF cardinality(v_seen)<>v_expected_count
     OR NOT (v_expected_players <@ v_seen)
     OR NOT (v_expected_npcs <@ v_seen) THEN
    RAISE EXCEPTION 'V5_INITIATIVE_ORDER_ROSTER_INCOMPLETE';
  END IF;

  v_new_revision:=v_encounter.revision+1;
  v_state:=jsonb_build_object(
    'status','active','round',1,'turn_index',0,
    'current_actor_id',v_order->0->>'actor_id',
    'order',v_order,'committed_at',v_commit_at,
    'source_encounter_revision',v_encounter.revision
  );
  UPDATE gm_combat.encounters
     SET status='active',initiative_state=v_state,
         revision=v_new_revision,updated_at=v_commit_at
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id;

  v_receipt:=jsonb_build_object(
    'encounter_id',p_encounter_id,'room_id',p_room_id,
    'status','active','revision',v_new_revision,'initiative_state',v_state
  );
  INSERT INTO gm_combat.owner_command_receipts(
    command_id,operation_id,room_id,world_id,campaign_id,request_id,
    idempotency_key,request_digest,status,result_id,resulting_revision,
    committed_event_ids,receipt
  ) VALUES (
    p_command_id,p_operation_id,p_room_id,v_encounter.world_id,v_encounter.campaign_id,
    p_request_id,p_idempotency_key,p_request_digest,'committed',v_result_id,
    v_new_revision,ARRAY[v_event_id],v_receipt
  );

  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES (
    v_event_id,p_operation_id,p_command_id,p_encounter_id,v_encounter.world_id,
    v_encounter.campaign_id,p_room_id,v_new_revision,1,'combat.initiative_committed',
    jsonb_build_object('encounter_id',p_encounter_id,'initiative_state',v_state),
    'room'
  );

  INSERT INTO gm_combat.transactional_outbox(
    event_id,aggregate_id,world_id,campaign_id,room_id,aggregate_revision,topic,payload,status
  ) VALUES (
    v_event_id,p_encounter_id,v_encounter.world_id,v_encounter.campaign_id,p_room_id,
    v_new_revision,'combat.initiative_committed',
    jsonb_build_object('event_id',v_event_id,'encounter_id',p_encounter_id,
      'room_id',p_room_id,'aggregate_revision',v_new_revision,
      'event_type','combat.initiative_committed','initiative_state',v_state),'pending'
  );

  RETURN jsonb_build_object('status','committed','result_id',v_result_id,
    'resulting_revision',v_new_revision,'receipt',v_receipt,'initiative_state',v_state);
END;
$fn$;

ALTER FUNCTION public.gm_v5_get_npc_combat_profile_revision_v1(uuid,uuid,uuid,text,text) OWNER TO postgres;
ALTER FUNCTION public.gm_v5_commit_initiative_v1(uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_get_npc_combat_profile_revision_v1(uuid,uuid,uuid,text,text) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.gm_v5_commit_initiative_v1(uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_get_npc_combat_profile_revision_v1(uuid,uuid,uuid,text,text) TO service_role;
GRANT EXECUTE ON FUNCTION public.gm_v5_commit_initiative_v1(uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text,jsonb) TO service_role;

CREATE OR REPLACE FUNCTION gm_combat.get_active_encounter_v1(
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid
) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=pg_catalog,gm_combat,gm_runtime
AS $fn$
DECLARE v_row gm_combat.encounters%ROWTYPE;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_COMBAT_OWNER_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL THEN
    RAISE EXCEPTION 'V5_ACTIVE_ENCOUNTER_SCOPE_REQUIRED';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM gm_runtime.room_scopes
    WHERE room_id=p_room_id AND world_id=p_world_id AND campaign_id=p_campaign_id) THEN
    RETURN jsonb_build_object('status','rejected','error_code','SCOPE_MISMATCH');
  END IF;
  SELECT * INTO v_row FROM gm_combat.encounters
   WHERE room_id=p_room_id AND world_id=p_world_id AND campaign_id=p_campaign_id
     AND status IN ('collecting_initiative','active','paused')
   ORDER BY created_at DESC,encounter_id LIMIT 1;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','not_found',
      'room_id',p_room_id,'world_id',p_world_id,'campaign_id',p_campaign_id,'encounter',NULL);
  END IF;
  RETURN jsonb_build_object(
    'contract_version','GM_OWNER_RESULT_V1','status','found',
    'room_id',v_row.room_id,'world_id',v_row.world_id,'campaign_id',v_row.campaign_id,
    'encounter',jsonb_build_object(
      'encounter_id',v_row.encounter_id,'status',v_row.status,'revision',v_row.revision,
      'roster_snapshot',v_row.roster_snapshot,'initiative_state',v_row.initiative_state,
      'source_scene_revision',v_row.source_scene_revision,
      'source_memory_revision',v_row.source_memory_revision,
      'source_npc_selection_updated_at',v_row.source_npc_selection_updated_at,
      'created_by',v_row.created_by,'created_at',v_row.created_at,'updated_at',v_row.updated_at
    )
  );
END;
$fn$;

ALTER FUNCTION gm_combat.get_active_encounter_v1(uuid,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_combat.get_active_encounter_v1(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION gm_combat.get_active_encounter_v1(uuid,uuid,uuid) TO service_role;

NOTIFY pgrst,'reload schema';
COMMIT;
 THEN
    SELECT * INTO v_existing FROM gm_combat.npc_combat_profiles
     WHERE room_id=p_room_id AND actor_id=p_actor_id
       AND content_digest=p_profile_digest AND approved_by=p_gm_user_id;
    IF FOUND THEN
      RETURN jsonb_build_object('status','existing','actor_id',p_actor_id,
        'next_revision',v_existing.revision,'existing_profile',v_existing.profile);
    END IF;
  END IF;
  SELECT coalesce(max(revision),0)+1 INTO v_next
    FROM gm_combat.npc_combat_profiles
   WHERE room_id=p_room_id AND actor_id=p_actor_id;
  RETURN jsonb_build_object('status','ready','actor_id',p_actor_id,'next_revision',v_next);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.gm_v5_commit_initiative_v1(
  p_room_id uuid,
  p_encounter_id uuid,
  p_expected_revision bigint,
  p_gm_user_id uuid,
  p_command_id uuid,
  p_operation_id uuid,
  p_request_id uuid,
  p_idempotency_key text,
  p_request_digest text,
  p_order jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat
AS $fn$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_existing gm_combat.owner_command_receipts%ROWTYPE;
  v_player_receipts jsonb;
  v_npc_receipts jsonb;
  v_expected_players text[];
  v_expected_npcs text[];
  v_seen text[] := ARRAY[]::text[];
  v_order jsonb := '[]'::jsonb;
  v_item jsonb;
  v_player jsonb;
  v_npc gm_combat.npc_initiative_receipts%ROWTYPE;
  v_actor_id text;
  v_actor_type text;
  v_display_name text;
  v_natural integer;
  v_dex integer;
  v_modifier integer;
  v_total integer;
  v_receipt_id uuid;
  v_previous_total integer := NULL;
  v_previous_dex integer := NULL;
  v_expected_count integer;
  v_new_revision bigint;
  v_event_id uuid := gen_random_uuid();
  v_result_id uuid := gen_random_uuid();
  v_state jsonb;
  v_receipt jsonb;
  v_commit_at timestamptz := clock_timestamp();
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_INITIATIVE_COMMIT_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_encounter_id IS NULL OR p_expected_revision IS NULL
     OR p_expected_revision<1 OR p_gm_user_id IS NULL OR p_command_id IS NULL
     OR p_operation_id IS NULL OR p_request_id IS NULL
     OR p_idempotency_key IS NULL OR length(p_idempotency_key) NOT BETWEEN 8 AND 180
     OR p_request_digest IS NULL OR p_request_digest !~ '^sha256:[0-9a-f]{64}$'
     OR jsonb_typeof(p_order) IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_order)<2 OR jsonb_array_length(p_order)>16 THEN
    RAISE EXCEPTION 'V5_INITIATIVE_COMMIT_INPUT_INVALID';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(
    'gm_combat:initiative:' || p_room_id::text || ':' || p_encounter_id::text,0));

  SELECT * INTO v_existing FROM gm_combat.owner_command_receipts
   WHERE room_id=p_room_id AND idempotency_key=p_idempotency_key FOR UPDATE;
  IF FOUND THEN
    IF v_existing.request_digest<>p_request_digest OR v_existing.command_id<>p_command_id THEN
      RETURN jsonb_build_object('status','conflict','error_code','INITIATIVE_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN jsonb_build_object('status','duplicate','result_id',v_existing.result_id,
      'resulting_revision',v_existing.resulting_revision,'receipt',v_existing.receipt);
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id FOR UPDATE;
  IF NOT FOUND OR v_encounter.created_by IS DISTINCT FROM p_gm_user_id
     OR v_encounter.status<>'collecting_initiative'
     OR v_encounter.revision IS DISTINCT FROM p_expected_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','INITIATIVE_ENCOUNTER_REVISION_OR_GM_MISMATCH');
  END IF;

  SELECT coalesce(array_agg(x.value->>'actor_id' ORDER BY x.value->>'actor_id'),'{}'::text[])
    INTO v_expected_players
    FROM jsonb_array_elements(v_encounter.roster_snapshot->'players') x(value);
  SELECT coalesce(array_agg(x.value->>'actor_id' ORDER BY x.value->>'actor_id'),'{}'::text[])
    INTO v_expected_npcs
    FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs') x(value);
  v_expected_count := cardinality(v_expected_players)+cardinality(v_expected_npcs);
  IF v_expected_count<2 OR v_expected_count>16 OR jsonb_array_length(p_order)<>v_expected_count THEN
    RETURN jsonb_build_object('status','rejected','error_code','INITIATIVE_ORDER_ROSTER_SIZE_MISMATCH');
  END IF;

  v_player_receipts := public.s02_get_gm_initiative_receipts_v1(p_room_id);
  IF v_player_receipts->>'status'<>'ready'
     OR coalesce((v_player_receipts->>'expected_count')::integer,-1)<>cardinality(v_expected_players)
     OR coalesce((v_player_receipts->>'received_count')::integer,-1)<>cardinality(v_expected_players) THEN
    RETURN jsonb_build_object('status','pending','error_code','S02_PLAYER_INITIATIVE_RECEIPTS_INCOMPLETE',
      'player_receipts',v_player_receipts);
  END IF;

  SELECT count(*)::integer INTO v_expected_count
    FROM gm_combat.npc_initiative_receipts
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=ANY(v_expected_npcs);
  IF v_expected_count<>cardinality(v_expected_npcs) THEN
    RETURN jsonb_build_object('status','pending','error_code','S02_NPC_INITIATIVE_RECEIPTS_INCOMPLETE',
      'expected_npcs',cardinality(v_expected_npcs),'received_npcs',v_expected_count);
  END IF;

  FOR v_item IN SELECT value FROM jsonb_array_elements(p_order)
  LOOP
    IF jsonb_typeof(v_item) IS DISTINCT FROM 'object'
       OR jsonb_object_length(v_item)<>8
       OR NOT (v_item ?& ARRAY['actor_id','actor_type','display_name','natural','dex_score','dex_modifier','initiative_total','receipt_id']) THEN
      RAISE EXCEPTION 'V5_INITIATIVE_ORDER_ENTRY_INVALID';
    END IF;
    v_actor_id:=v_item->>'actor_id';
    v_actor_type:=v_item->>'actor_type';
    v_display_name:=left(btrim(coalesce(v_item->>'display_name','')),100);
    IF v_actor_id IS NULL OR v_actor_id=ANY(v_seen) OR v_display_name=''
       OR v_actor_type NOT IN ('player','npc')
       OR coalesce(v_item->>'natural','') !~ '^[0-9]{1,2}$'
       OR coalesce(v_item->>'dex_score','') !~ '^[0-9]{1,2}$'
       OR coalesce(v_item->>'dex_modifier','') !~ '^-?[0-9]{1,2}$'
       OR coalesce(v_item->>'initiative_total','') !~ '^-?[0-9]{1,3}$'
       OR coalesce(v_item->>'receipt_id','') !~ '^[0-9a-f-]{36}$' THEN
      RAISE EXCEPTION 'V5_INITIATIVE_ORDER_ENTRY_INVALID';
    END IF;
    v_natural:=(v_item->>'natural')::integer;
    v_dex:=(v_item->>'dex_score')::integer;
    v_modifier:=(v_item->>'dex_modifier')::integer;
    v_total:=(v_item->>'initiative_total')::integer;
    v_receipt_id:=(v_item->>'receipt_id')::uuid;
    IF v_natural NOT BETWEEN 1 AND 20 OR v_dex NOT BETWEEN 1 AND 30
       OR v_modifier<>floor((v_dex-10)::numeric/2)::integer
       OR v_total<>v_natural+v_modifier THEN
      RAISE EXCEPTION 'V5_INITIATIVE_ORDER_ARITHMETIC_INVALID';
    END IF;

    IF v_actor_type='player' THEN
      IF NOT v_actor_id=ANY(v_expected_players) THEN
        RAISE EXCEPTION 'V5_INITIATIVE_ORDER_ACTOR_NOT_IN_ROSTER';
      END IF;
      SELECT value INTO v_player
        FROM jsonb_array_elements(v_player_receipts->'results') x(value)
       WHERE x.value->>'member_id'=v_actor_id;
      IF v_player IS NULL
         OR v_player->>'receipt_id'<>v_receipt_id::text
         OR (v_player->>'natural')::integer<>v_natural
         OR (v_player->>'dex_score')::integer<>v_dex
         OR (v_player->>'dex_modifier')::integer<>v_modifier
         OR (v_player->>'initiative_total')::integer<>v_total THEN
        RAISE EXCEPTION 'V5_INITIATIVE_PLAYER_RECEIPT_MISMATCH';
      END IF;
      SELECT coalesce(x.value->>'display_name',v_actor_id) INTO v_display_name
        FROM jsonb_array_elements(v_encounter.roster_snapshot->'players') x(value)
       WHERE x.value->>'actor_id'=v_actor_id;
    ELSE
      IF NOT v_actor_id=ANY(v_expected_npcs) THEN
        RAISE EXCEPTION 'V5_INITIATIVE_ORDER_ACTOR_NOT_IN_ROSTER';
      END IF;
      SELECT * INTO v_npc FROM gm_combat.npc_initiative_receipts
       WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_actor_id;
      IF NOT FOUND OR v_npc.receipt_id<>v_receipt_id
         OR v_npc.encounter_revision<>p_expected_revision
         OR v_npc.natural_roll<>v_natural OR v_npc.dex_score<>v_dex
         OR v_npc.dex_modifier<>v_modifier OR v_npc.initiative_total<>v_total
         OR v_npc.rolled_by<>p_gm_user_id THEN
        RAISE EXCEPTION 'V5_INITIATIVE_NPC_RECEIPT_MISMATCH';
      END IF;
      SELECT coalesce(x.value->>'display_name',v_actor_id) INTO v_display_name
        FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs') x(value)
       WHERE x.value->>'actor_id'=v_actor_id;
    END IF;

    IF v_previous_total IS NOT NULL THEN
      IF v_previous_total<v_total OR (v_previous_total=v_total AND v_previous_dex<v_dex) THEN
        RAISE EXCEPTION 'V5_INITIATIVE_ORDER_NOT_SORTED';
      END IF;
      IF v_previous_total=v_total AND v_previous_dex=v_dex THEN
        RETURN jsonb_build_object('status','awaiting_tiebreak','error_code','INITIATIVE_TIE_REQUIRES_EXPLICIT_RESOLUTION');
      END IF;
    END IF;
    v_seen:=array_append(v_seen,v_actor_id);
    v_previous_total:=v_total;
    v_previous_dex:=v_dex;
    v_order:=v_order||jsonb_build_array(jsonb_build_object(
      'actor_id',v_actor_id,'actor_type',v_actor_type,'display_name',v_display_name,
      'natural',v_natural,'dex_score',v_dex,'dex_modifier',v_modifier,
      'initiative_total',v_total,'receipt_id',v_receipt_id));
  END LOOP;

  IF cardinality(v_seen)<>v_expected_count
     OR NOT (v_expected_players <@ v_seen)
     OR NOT (v_expected_npcs <@ v_seen) THEN
    RAISE EXCEPTION 'V5_INITIATIVE_ORDER_ROSTER_INCOMPLETE';
  END IF;

  v_new_revision:=v_encounter.revision+1;
  v_state:=jsonb_build_object(
    'status','active','round',1,'turn_index',0,
    'current_actor_id',v_order->0->>'actor_id',
    'order',v_order,'committed_at',v_commit_at,
    'source_encounter_revision',v_encounter.revision
  );
  UPDATE gm_combat.encounters
     SET status='active',initiative_state=v_state,
         revision=v_new_revision,updated_at=v_commit_at
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id;

  v_receipt:=jsonb_build_object(
    'encounter_id',p_encounter_id,'room_id',p_room_id,
    'status','active','revision',v_new_revision,'initiative_state',v_state
  );
  INSERT INTO gm_combat.owner_command_receipts(
    command_id,operation_id,room_id,world_id,campaign_id,request_id,
    idempotency_key,request_digest,status,result_id,resulting_revision,
    committed_event_ids,receipt
  ) VALUES (
    p_command_id,p_operation_id,p_room_id,v_encounter.world_id,v_encounter.campaign_id,
    p_request_id,p_idempotency_key,p_request_digest,'committed',v_result_id,
    v_new_revision,ARRAY[v_event_id],v_receipt
  );

  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES (
    v_event_id,p_operation_id,p_command_id,p_encounter_id,v_encounter.world_id,
    v_encounter.campaign_id,p_room_id,v_new_revision,1,'combat.initiative_committed',
    jsonb_build_object('encounter_id',p_encounter_id,'initiative_state',v_state),
    'room'
  );

  INSERT INTO gm_combat.transactional_outbox(
    event_id,aggregate_id,world_id,campaign_id,room_id,aggregate_revision,topic,payload,status
  ) VALUES (
    v_event_id,p_encounter_id,v_encounter.world_id,v_encounter.campaign_id,p_room_id,
    v_new_revision,'combat.initiative_committed',
    jsonb_build_object('event_id',v_event_id,'encounter_id',p_encounter_id,
      'room_id',p_room_id,'aggregate_revision',v_new_revision,
      'event_type','combat.initiative_committed','initiative_state',v_state),'pending'
  );

  RETURN jsonb_build_object('status','committed','result_id',v_result_id,
    'resulting_revision',v_new_revision,'receipt',v_receipt,'initiative_state',v_state);
END;
$fn$;

ALTER FUNCTION public.gm_v5_get_npc_combat_profile_revision_v1(uuid,uuid,uuid,text) OWNER TO postgres;
ALTER FUNCTION public.gm_v5_commit_initiative_v1(uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_get_npc_combat_profile_revision_v1(uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.gm_v5_commit_initiative_v1(uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_get_npc_combat_profile_revision_v1(uuid,uuid,uuid,text) TO service_role;
GRANT EXECUTE ON FUNCTION public.gm_v5_commit_initiative_v1(uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text,jsonb) TO service_role;

NOTIFY pgrst,'reload schema';
COMMIT;
