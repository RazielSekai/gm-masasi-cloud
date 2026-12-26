-- GM Masası V5 CORE-01A — Encounter Shell
-- Additive only. Never applied to a live Supabase project by this change.
-- Runtime owns root operations. Combat owns encounter aggregate, owner receipts,
-- domain events and its transactional outbox.

BEGIN;

CREATE SCHEMA IF NOT EXISTS gm_runtime AUTHORIZATION postgres;
CREATE SCHEMA IF NOT EXISTS gm_combat AUTHORIZATION postgres;

REVOKE ALL ON SCHEMA gm_runtime FROM PUBLIC, anon, authenticated;
REVOKE ALL ON SCHEMA gm_combat FROM PUBLIC, anon, authenticated;
GRANT USAGE ON SCHEMA gm_runtime TO service_role;
GRANT USAGE ON SCHEMA gm_combat TO service_role;

-- CORE-01A bootstrap scope: one stable V5 world + campaign identity per legacy room.
-- This is a provisional mapping, not a shared-world/cross-room campaign model.
CREATE TABLE IF NOT EXISTS gm_runtime.room_scopes (
  room_id uuid PRIMARY KEY REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  world_id uuid NOT NULL UNIQUE,
  campaign_id uuid NOT NULL UNIQUE,
  scope_source text NOT NULL DEFAULT 'core01a_room_bootstrap'
    CHECK (scope_source = 'core01a_room_bootstrap'),
  scope_status text NOT NULL DEFAULT 'provisional'
    CHECK (scope_status = 'provisional'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CONSTRAINT gm_runtime_room_scope_triplet_uq UNIQUE (room_id,world_id,campaign_id)
);

CREATE TABLE IF NOT EXISTS gm_runtime.operations (
  operation_id uuid PRIMARY KEY,
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  world_id uuid NOT NULL,
  campaign_id uuid NOT NULL,
  principal_user_id uuid NOT NULL,
  command_type text NOT NULL CHECK (command_type = 'encounter.create'),
  idempotency_key text NOT NULL CHECK (length(idempotency_key) BETWEEN 8 AND 180),
  root_request_digest text NOT NULL CHECK (root_request_digest ~ '^sha256:[0-9a-f]{64}$'),
  owner_command_id uuid NOT NULL,
  owner_request_digest text CHECK (owner_request_digest IS NULL OR owner_request_digest ~ '^sha256:[0-9a-f]{64}$'),
  status text NOT NULL DEFAULT 'accepted'
    CHECK (status IN ('accepted','pending','committed','conflict','rejected','failure')),
  owner_dispatched_at timestamptz,
  owner_result jsonb,
  root_result jsonb,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CONSTRAINT gm_runtime_operations_room_idempotency_uq UNIQUE (room_id, idempotency_key),
  CONSTRAINT gm_runtime_operations_owner_command_uq UNIQUE (owner_command_id)
);

CREATE INDEX IF NOT EXISTS gm_runtime_operations_room_created_idx
  ON gm_runtime.operations(room_id, created_at DESC);

CREATE TABLE IF NOT EXISTS gm_runtime.outbox_delivery_ledger (
  delivery_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  operation_id uuid NOT NULL REFERENCES gm_runtime.operations(operation_id) ON DELETE RESTRICT,
  event_id uuid NOT NULL,
  consumer_id text NOT NULL CHECK (length(consumer_id) BETWEEN 1 AND 120),
  attempt_no integer NOT NULL DEFAULT 0 CHECK (attempt_no >= 0),
  status text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending','leased','delivered','retryable_failure','dead_letter')),
  lease_until timestamptz,
  observed_owner_result_id uuid,
  last_error_code text,
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CONSTRAINT gm_runtime_delivery_consumer_event_uq UNIQUE (consumer_id, event_id)
);

CREATE TABLE IF NOT EXISTS gm_combat.encounters (
  encounter_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  world_id uuid NOT NULL,
  campaign_id uuid NOT NULL,
  status text NOT NULL DEFAULT 'collecting_initiative'
    CHECK (status IN ('collecting_initiative','active','paused','ended','cancelled')),
  revision bigint NOT NULL DEFAULT 1 CHECK (revision >= 1),
  roster_snapshot jsonb NOT NULL CHECK (jsonb_typeof(roster_snapshot) = 'object'),
  source_scene_revision bigint,
  created_by uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

CREATE UNIQUE INDEX IF NOT EXISTS gm_combat_one_active_encounter_per_room_uq
  ON gm_combat.encounters(room_id)
  WHERE status IN ('collecting_initiative','active','paused');

CREATE INDEX IF NOT EXISTS gm_combat_encounters_room_created_idx
  ON gm_combat.encounters(room_id, created_at DESC);

CREATE TABLE IF NOT EXISTS gm_combat.owner_command_receipts (
  command_id uuid PRIMARY KEY,
  operation_id uuid NOT NULL,
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  world_id uuid NOT NULL,
  campaign_id uuid NOT NULL,
  request_id uuid NOT NULL,
  idempotency_key text NOT NULL CHECK (length(idempotency_key) BETWEEN 8 AND 180),
  request_digest text NOT NULL CHECK (request_digest ~ '^sha256:[0-9a-f]{64}$'),
  status text NOT NULL CHECK (status IN ('committed','rejected','conflict')),
  result_id uuid NOT NULL UNIQUE,
  resulting_revision bigint,
  committed_event_ids uuid[] NOT NULL DEFAULT ARRAY[]::uuid[],
  receipt jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CONSTRAINT gm_combat_owner_room_idempotency_uq UNIQUE (room_id, idempotency_key)
);

CREATE TABLE IF NOT EXISTS gm_combat.domain_events (
  event_id uuid PRIMARY KEY,
  operation_id uuid NOT NULL,
  command_id uuid NOT NULL REFERENCES gm_combat.owner_command_receipts(command_id)
    DEFERRABLE INITIALLY DEFERRED,
  aggregate_id uuid NOT NULL REFERENCES gm_combat.encounters(encounter_id) ON DELETE RESTRICT,
  world_id uuid NOT NULL,
  campaign_id uuid NOT NULL,
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  aggregate_revision bigint NOT NULL CHECK (aggregate_revision >= 1),
  sequence_no integer NOT NULL CHECK (sequence_no >= 1),
  event_type text NOT NULL,
  payload jsonb NOT NULL CHECK (jsonb_typeof(payload) = 'object'),
  visibility text NOT NULL DEFAULT 'room'
    CHECK (visibility IN ('room','gm_only','actor_only')),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CONSTRAINT gm_combat_domain_event_sequence_uq UNIQUE (aggregate_id, aggregate_revision, sequence_no)
);

CREATE TABLE IF NOT EXISTS gm_combat.transactional_outbox (
  outbox_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  event_id uuid NOT NULL UNIQUE REFERENCES gm_combat.domain_events(event_id) ON DELETE RESTRICT,
  aggregate_id uuid NOT NULL,
  world_id uuid NOT NULL,
  campaign_id uuid NOT NULL,
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  aggregate_revision bigint NOT NULL,
  topic text NOT NULL,
  payload jsonb NOT NULL CHECK (jsonb_typeof(payload) = 'object'),
  status text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending','leased','delivered','dead_letter')),
  attempt_count integer NOT NULL DEFAULT 0 CHECK (attempt_count >= 0),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

CREATE OR REPLACE FUNCTION gm_runtime.ensure_room_scope_v1(
  p_room_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, gm_runtime, public
AS $function$
DECLARE
  v_scope gm_runtime.room_scopes%ROWTYPE;
BEGIN
  IF current_setting('request.jwt.claim.role', true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_RUNTIME_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR NOT EXISTS (SELECT 1 FROM public.dnd_rooms WHERE id=p_room_id) THEN
    RAISE EXCEPTION 'V5_ROOM_NOT_FOUND';
  END IF;

  INSERT INTO gm_runtime.room_scopes(room_id,world_id,campaign_id)
  VALUES (p_room_id,gen_random_uuid(),gen_random_uuid())
  ON CONFLICT (room_id) DO NOTHING;

  SELECT * INTO v_scope FROM gm_runtime.room_scopes WHERE room_id=p_room_id;
  RETURN jsonb_build_object(
    'room_id',v_scope.room_id,'world_id',v_scope.world_id,'campaign_id',v_scope.campaign_id,
    'scope_source',v_scope.scope_source,'scope_status',v_scope.scope_status
  );
END;
$function$;

REVOKE ALL ON ALL TABLES IN SCHEMA gm_runtime FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON ALL TABLES IN SCHEMA gm_combat FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION gm_runtime.begin_operation_v1(
  p_operation_id uuid,
  p_room_id uuid,
  p_world_id uuid,
  p_campaign_id uuid,
  p_principal_user_id uuid,
  p_command_type text,
  p_idempotency_key text,
  p_root_request_digest text,
  p_owner_command_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, gm_runtime, public
AS $function$
DECLARE
  v_existing gm_runtime.operations%ROWTYPE;
BEGIN
  IF current_setting('request.jwt.claim.role', true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_RUNTIME_SERVICE_REQUIRED';
  END IF;
  IF p_operation_id IS NULL OR p_room_id IS NULL OR p_world_id IS NULL
     OR p_campaign_id IS NULL OR p_principal_user_id IS NULL
     OR p_owner_command_id IS NULL OR p_command_type IS DISTINCT FROM 'encounter.create'
     OR p_idempotency_key IS NULL OR length(p_idempotency_key) NOT BETWEEN 8 AND 180
     OR p_root_request_digest IS NULL OR p_root_request_digest !~ '^sha256:[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'V5_ROOT_REQUEST_INVALID';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM gm_runtime.room_scopes
     WHERE room_id=p_room_id AND world_id=p_world_id AND campaign_id=p_campaign_id
  ) THEN RAISE EXCEPTION 'V5_SCOPE_MISMATCH'; END IF;

  PERFORM pg_advisory_xact_lock(
    hashtextextended('gm_runtime:' || p_room_id::text || ':' || p_idempotency_key, 0)
  );

  SELECT * INTO v_existing
    FROM gm_runtime.operations
   WHERE room_id = p_room_id AND idempotency_key = p_idempotency_key
   FOR UPDATE;

  IF FOUND THEN
    IF v_existing.root_request_digest <> p_root_request_digest
       OR v_existing.operation_id <> p_operation_id
       OR v_existing.world_id <> p_world_id
       OR v_existing.campaign_id <> p_campaign_id THEN
      RETURN jsonb_build_object('status','conflict','error_code','ROOT_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN jsonb_build_object(
      'status','duplicate',
      'operation_id',v_existing.operation_id,
      'owner_command_id',v_existing.owner_command_id,
      'owner_request_digest',v_existing.owner_request_digest,
      'root_request_digest',v_existing.root_request_digest,
      'root_result',v_existing.root_result,
      'owner_result',v_existing.owner_result
    );
  END IF;

  INSERT INTO gm_runtime.operations(
    operation_id, room_id, world_id, campaign_id, principal_user_id, command_type,
    idempotency_key, root_request_digest, owner_command_id, status
  ) VALUES (
    p_operation_id, p_room_id, p_world_id, p_campaign_id, p_principal_user_id,
    p_command_type, p_idempotency_key, p_root_request_digest, p_owner_command_id, 'accepted'
  );

  RETURN jsonb_build_object(
    'status','accepted',
    'operation_id',p_operation_id,
    'owner_command_id',p_owner_command_id,
    'root_request_digest',p_root_request_digest
  );
END;
$function$;

CREATE OR REPLACE FUNCTION gm_runtime.mark_owner_dispatched_v1(
  p_operation_id uuid,
  p_owner_request_digest text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, gm_runtime
AS $function$
DECLARE
  v_row gm_runtime.operations%ROWTYPE;
BEGIN
  IF current_setting('request.jwt.claim.role', true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_RUNTIME_SERVICE_REQUIRED';
  END IF;
  IF p_owner_request_digest IS NULL OR p_owner_request_digest !~ '^sha256:[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'V5_OWNER_DIGEST_INVALID';
  END IF;

  UPDATE gm_runtime.operations
     SET owner_request_digest = COALESCE(owner_request_digest, p_owner_request_digest),
         owner_dispatched_at = COALESCE(owner_dispatched_at, clock_timestamp()),
         status = CASE WHEN status = 'accepted' THEN 'pending' ELSE status END,
         updated_at = clock_timestamp()
   WHERE operation_id = p_operation_id
   RETURNING * INTO v_row;

  IF NOT FOUND THEN RAISE EXCEPTION 'V5_ROOT_OPERATION_NOT_FOUND'; END IF;
  IF v_row.owner_request_digest <> p_owner_request_digest THEN
    RAISE EXCEPTION 'V5_OWNER_DIGEST_CHANGED';
  END IF;

  RETURN jsonb_build_object('status',v_row.status,'operation_id',v_row.operation_id,
    'owner_command_id',v_row.owner_command_id,'owner_request_digest',v_row.owner_request_digest);
END;
$function$;

CREATE OR REPLACE FUNCTION gm_runtime.finish_operation_v1(
  p_operation_id uuid,
  p_owner_result jsonb,
  p_root_result jsonb
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, gm_runtime
AS $function$
DECLARE
  v_status text;
  v_row gm_runtime.operations%ROWTYPE;
BEGIN
  IF current_setting('request.jwt.claim.role', true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_RUNTIME_SERVICE_REQUIRED';
  END IF;
  IF jsonb_typeof(p_owner_result) IS DISTINCT FROM 'object'
     OR jsonb_typeof(p_root_result) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'V5_RESULT_OBJECT_REQUIRED';
  END IF;

  v_status := CASE p_owner_result->>'status'
    WHEN 'committed' THEN 'committed'
    WHEN 'duplicate' THEN 'committed'
    WHEN 'conflict' THEN 'conflict'
    WHEN 'rejected' THEN 'rejected'
    WHEN 'pending' THEN 'pending'
    ELSE 'failure'
  END;

  UPDATE gm_runtime.operations
     SET status = v_status,
         owner_result = p_owner_result,
         root_result = p_root_result,
         updated_at = clock_timestamp()
   WHERE operation_id = p_operation_id
   RETURNING * INTO v_row;

  IF NOT FOUND THEN RAISE EXCEPTION 'V5_ROOT_OPERATION_NOT_FOUND'; END IF;
  RETURN jsonb_build_object('status',v_row.status,'operation_id',v_row.operation_id,
    'root_result',v_row.root_result,'owner_result',v_row.owner_result);
END;
$function$;

CREATE OR REPLACE FUNCTION gm_runtime.query_operation_v1(
  p_operation_id uuid,
  p_room_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, gm_runtime
AS $function$
DECLARE
  v_row gm_runtime.operations%ROWTYPE;
BEGIN
  IF current_setting('request.jwt.claim.role', true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_RUNTIME_SERVICE_REQUIRED';
  END IF;

  SELECT * INTO v_row
    FROM gm_runtime.operations
   WHERE operation_id = p_operation_id AND room_id = p_room_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','not_found','operation_id',p_operation_id);
  END IF;
  RETURN jsonb_build_object(
    'status',v_row.status,
    'operation_id',v_row.operation_id,
    'world_id',v_row.world_id,
    'campaign_id',v_row.campaign_id,
    'root_request_digest',v_row.root_request_digest,
    'owner_command_id',v_row.owner_command_id,
    'owner_request_digest',v_row.owner_request_digest,
    'owner_result',v_row.owner_result,
    'root_result',v_row.root_result,
    'owner_dispatched',v_row.owner_dispatched_at IS NOT NULL
  );
END;
$function$;

CREATE OR REPLACE FUNCTION gm_combat.create_encounter_v1(
  p_room_id uuid,
  p_world_id uuid,
  p_campaign_id uuid,
  p_actor_user_id uuid,
  p_command_id uuid,
  p_operation_id uuid,
  p_request_id uuid,
  p_idempotency_key text,
  p_request_digest text,
  p_expected_revision bigint,
  p_npc_ids text[] DEFAULT ARRAY[]::text[]
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, gm_combat, public
AS $function$
DECLARE
  v_existing gm_combat.owner_command_receipts%ROWTYPE;
  v_player_count integer;
  v_players jsonb;
  v_encounter_id uuid;
  v_event_id uuid;
  v_result_id uuid;
  v_receipt jsonb;
BEGIN
  IF current_setting('request.jwt.claim.role', true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_COMBAT_OWNER_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL
     OR p_actor_user_id IS NULL OR p_command_id IS NULL
     OR p_operation_id IS NULL OR p_request_id IS NULL
     OR p_idempotency_key IS NULL OR length(p_idempotency_key) NOT BETWEEN 8 AND 180
     OR p_request_digest IS NULL OR p_request_digest !~ '^sha256:[0-9a-f]{64}$'
     OR p_expected_revision IS NOT NULL THEN
    RAISE EXCEPTION 'V5_ENCOUNTER_COMMAND_INVALID';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM gm_runtime.room_scopes
     WHERE room_id=p_room_id AND world_id=p_world_id AND campaign_id=p_campaign_id
  ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','SCOPE_MISMATCH');
  END IF;
  IF coalesce(array_length(p_npc_ids,1),0) > 0 THEN
    RAISE EXCEPTION 'NPC_SELECTION_SOURCE_NOT_READY';
  END IF;

  PERFORM pg_advisory_xact_lock(
    hashtextextended('gm_combat:room:' || p_room_id::text, 0)
  );
  PERFORM pg_advisory_xact_lock(
    hashtextextended('gm_combat:idem:' || p_room_id::text || ':' || p_idempotency_key, 0)
  );

  SELECT * INTO v_existing
    FROM gm_combat.owner_command_receipts
   WHERE room_id = p_room_id AND idempotency_key = p_idempotency_key
   FOR UPDATE;

  IF FOUND THEN
    IF v_existing.request_digest <> p_request_digest
       OR v_existing.command_id <> p_command_id THEN
      RETURN jsonb_build_object('status','conflict','error_code','IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN jsonb_build_object(
      'contract_version','GM_OWNER_RESULT_V1',
      'status','duplicate',
      'request_id',p_request_id,
      'original_request_id',v_existing.request_id,
      'command_id',v_existing.command_id,
      'operation_id',v_existing.operation_id,
      'request_digest',v_existing.request_digest,
      'result_id',v_existing.result_id,
      'resulting_revision',v_existing.resulting_revision,
      'committed_event_ids',to_jsonb(v_existing.committed_event_ids),
      'receipt',v_existing.receipt,
      'retry_policy',jsonb_build_object(
        'retryable',false,'same_command_only',true,'action','do_not_retry','retry_after_ms',null
      )
    );
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.dnd_rooms WHERE id = p_room_id) THEN
    RETURN jsonb_build_object('status','rejected','error_code','ROOM_NOT_FOUND');
  END IF;

  SELECT count(*),
         coalesce(jsonb_agg(
           jsonb_build_object(
             'actor_id',p.id::text,
             'display_name',p.display_name,
             'actor_type','player'
           ) ORDER BY p.created_at,p.id
         ),'[]'::jsonb)
    INTO v_player_count,v_players
    FROM public.dnd_players p
   WHERE p.room_id = p_room_id AND p.role = 'player';

  IF v_player_count < 1 OR v_player_count > 8 THEN
    RETURN jsonb_build_object('status','rejected','error_code','PLAYER_ROSTER_LIMIT',
      'player_count',v_player_count,'allowed_min',1,'allowed_max',8);
  END IF;

  IF EXISTS (
    SELECT 1 FROM gm_combat.encounters
     WHERE room_id = p_room_id AND status IN ('collecting_initiative','active','paused')
  ) THEN
    RETURN jsonb_build_object('status','conflict','error_code','ACTIVE_ENCOUNTER_EXISTS');
  END IF;

  v_encounter_id := gen_random_uuid();
  v_event_id := gen_random_uuid();
  v_result_id := gen_random_uuid();

  INSERT INTO gm_combat.encounters(
    encounter_id,room_id,world_id,campaign_id,status,revision,roster_snapshot,
    source_scene_revision,created_by
  ) VALUES (
    v_encounter_id,p_room_id,p_world_id,p_campaign_id,'collecting_initiative',1,
    jsonb_build_object('players',v_players,'npcs','[]'::jsonb,'source','dnd_players.id'),
    NULL,p_actor_user_id
  );

  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES (
    v_event_id,p_operation_id,p_command_id,v_encounter_id,p_world_id,p_campaign_id,p_room_id,
    1,1,'combat.encounter_created',
    jsonb_build_object(
      'encounter_id',v_encounter_id,
      'world_id',p_world_id,
      'campaign_id',p_campaign_id,
      'room_id',p_room_id,
      'status','collecting_initiative',
      'revision',1,
      'player_actor_ids',coalesce((
        SELECT jsonb_agg((x.value->>'actor_id') ORDER BY x.value->>'actor_id')
          FROM jsonb_array_elements(v_players) AS x(value)
      ),'[]'::jsonb),
      'npc_actor_ids','[]'::jsonb
    ),
    'room'
  );

  INSERT INTO gm_combat.transactional_outbox(
    event_id,aggregate_id,world_id,campaign_id,room_id,aggregate_revision,topic,payload,status
  ) VALUES (
    v_event_id,v_encounter_id,p_world_id,p_campaign_id,p_room_id,1,'combat.encounter_created',
    jsonb_build_object('event_id',v_event_id,'encounter_id',v_encounter_id,
      'world_id',p_world_id,'campaign_id',p_campaign_id,'room_id',p_room_id,
      'operation_id',p_operation_id,'aggregate_revision',1,
      'event_type','combat.encounter_created'),
    'pending'
  );

  v_receipt := jsonb_build_object(
    'encounter_id',v_encounter_id,
    'room_id',p_room_id,
    'world_id',p_world_id,
    'campaign_id',p_campaign_id,
    'status','collecting_initiative',
    'revision',1,
    'roster',jsonb_build_object('players',v_players,'npcs','[]'::jsonb),
    'source_scene_revision',NULL
  );

  INSERT INTO gm_combat.owner_command_receipts(
    command_id,operation_id,room_id,world_id,campaign_id,request_id,
    idempotency_key,request_digest,status,result_id,resulting_revision,committed_event_ids,receipt
  ) VALUES (
    p_command_id,p_operation_id,p_room_id,p_world_id,p_campaign_id,p_request_id,
    p_idempotency_key,p_request_digest,
    'committed',v_result_id,1,ARRAY[v_event_id],v_receipt
  );

  RETURN jsonb_build_object(
    'contract_version','GM_OWNER_RESULT_V1',
    'status','committed',
    'request_id',p_request_id,
    'command_id',p_command_id,
    'operation_id',p_operation_id,
    'request_digest',p_request_digest,
    'result_id',v_result_id,
    'owner_engine','combat',
    'resulting_revision',1,
    'committed_event_ids',jsonb_build_array(v_event_id),
    'receipt',v_receipt,
    'error_code',NULL,
    'retry_policy',jsonb_build_object(
      'retryable',false,'same_command_only',true,'action','do_not_retry','retry_after_ms',NULL
    ),
    'completed_at',clock_timestamp()
  );
END;
$function$;

CREATE OR REPLACE FUNCTION gm_combat.query_result_v1(
  p_room_id uuid,
  p_command_id uuid,
  p_idempotency_key text,
  p_request_digest text
) RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = pg_catalog, gm_combat
AS $function$
DECLARE
  v_row gm_combat.owner_command_receipts%ROWTYPE;
BEGIN
  IF current_setting('request.jwt.claim.role', true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_COMBAT_OWNER_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_command_id IS NULL OR p_idempotency_key IS NULL
     OR p_request_digest IS NULL OR p_request_digest !~ '^sha256:[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'V5_QUERY_RESULT_REQUEST_INVALID';
  END IF;

  -- Same transaction-scoped lock as execution: absence is observed only after
  -- any in-flight execution for this exact idempotency key releases its lock.
  PERFORM pg_advisory_xact_lock(
    hashtextextended('gm_combat:idem:' || p_room_id::text || ':' || p_idempotency_key, 0)
  );

  SELECT * INTO v_row
    FROM gm_combat.owner_command_receipts
   WHERE room_id = p_room_id AND idempotency_key = p_idempotency_key;

  IF NOT FOUND THEN
    -- A missing receipt is not, by itself, proof that a command was never
    -- dispatched or is not still in flight. Keep the root operation pending.
    RETURN jsonb_build_object(
      'contract_version','GM_OWNER_RESULT_V1',
      'status','pending',
      'command_id',p_command_id,
      'request_digest',p_request_digest,
      'receipt_state','absent_at_locked_lookup',
      'retry_policy',jsonb_build_object(
        'retryable',false,'same_command_only',true,'action','query_result','retry_after_ms',0
      )
    );
  END IF;

  IF v_row.command_id <> p_command_id OR v_row.request_digest <> p_request_digest THEN
    RETURN jsonb_build_object('status','conflict','error_code','IDEMPOTENCY_KEY_REUSE');
  END IF;

  RETURN jsonb_build_object(
    'contract_version','GM_OWNER_RESULT_V1',
    'status',v_row.status,
    'command_id',v_row.command_id,
    'operation_id',v_row.operation_id,
    'request_digest',v_row.request_digest,
    'result_id',v_row.result_id,
    'resulting_revision',v_row.resulting_revision,
    'committed_event_ids',to_jsonb(v_row.committed_event_ids),
    'receipt',v_row.receipt,
    'retry_policy',jsonb_build_object(
      'retryable',false,'same_command_only',true,'action','query_result','retry_after_ms',0
    )
  );
END;
$function$;

CREATE TABLE IF NOT EXISTS gm_combat.trusted_runtime_keys (
  key_id text PRIMARY KEY CHECK (key_id ~ '^[A-Za-z0-9._-]{1,120}
ALTER TABLE gm_runtime.outbox_delivery_ledger OWNER TO postgres;
ALTER TABLE gm_combat.encounters OWNER TO postgres;
ALTER TABLE gm_combat.owner_command_receipts OWNER TO postgres;
ALTER TABLE gm_combat.domain_events OWNER TO postgres;
ALTER TABLE gm_combat.transactional_outbox OWNER TO postgres;
ALTER TABLE gm_combat.trusted_runtime_keys OWNER TO postgres;

ALTER FUNCTION gm_runtime.ensure_room_scope_v1(uuid) OWNER TO postgres;
ALTER FUNCTION gm_runtime.begin_operation_v1(uuid,uuid,uuid,uuid,uuid,text,text,text,uuid) OWNER TO postgres;
ALTER FUNCTION gm_runtime.mark_owner_dispatched_v1(uuid,text) OWNER TO postgres;
ALTER FUNCTION gm_runtime.finish_operation_v1(uuid,jsonb,jsonb) OWNER TO postgres;
ALTER FUNCTION gm_runtime.query_operation_v1(uuid,uuid) OWNER TO postgres;
ALTER FUNCTION gm_combat.create_encounter_v1(uuid,uuid,uuid,uuid,uuid,uuid,uuid,text,text,bigint,text[]) OWNER TO postgres;
ALTER FUNCTION gm_combat.query_result_v1(uuid,uuid,text,text) OWNER TO postgres;
ALTER FUNCTION gm_combat.register_runtime_verification_key_v1(text,text,jsonb,timestamptz,timestamptz) OWNER TO postgres;
ALTER FUNCTION gm_combat.set_runtime_verification_key_status_v1(text,text) OWNER TO postgres;
ALTER FUNCTION gm_combat.get_runtime_verification_key_v1(text) OWNER TO postgres;

REVOKE ALL ON FUNCTION gm_runtime.ensure_room_scope_v1(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION gm_runtime.begin_operation_v1(uuid,uuid,uuid,uuid,uuid,text,text,text,uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION gm_runtime.mark_owner_dispatched_v1(uuid,text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION gm_runtime.finish_operation_v1(uuid,jsonb,jsonb) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION gm_runtime.query_operation_v1(uuid,uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION gm_combat.create_encounter_v1(uuid,uuid,uuid,uuid,uuid,uuid,uuid,text,text,bigint,text[]) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION gm_combat.query_result_v1(uuid,uuid,text,text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION gm_combat.register_runtime_verification_key_v1(text,text,jsonb,timestamptz,timestamptz) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION gm_combat.set_runtime_verification_key_status_v1(text,text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION gm_combat.get_runtime_verification_key_v1(text) FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION gm_runtime.ensure_room_scope_v1(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION gm_runtime.begin_operation_v1(uuid,uuid,uuid,uuid,uuid,text,text,text,uuid) TO service_role;
GRANT EXECUTE ON FUNCTION gm_runtime.mark_owner_dispatched_v1(uuid,text) TO service_role;
GRANT EXECUTE ON FUNCTION gm_runtime.finish_operation_v1(uuid,jsonb,jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION gm_runtime.query_operation_v1(uuid,uuid) TO service_role;
GRANT EXECUTE ON FUNCTION gm_combat.create_encounter_v1(uuid,uuid,uuid,uuid,uuid,uuid,uuid,text,text,bigint,text[]) TO service_role;
GRANT EXECUTE ON FUNCTION gm_combat.query_result_v1(uuid,uuid,text,text) TO service_role;
GRANT EXECUTE ON FUNCTION gm_combat.register_runtime_verification_key_v1(text,text,jsonb,timestamptz,timestamptz) TO service_role;
GRANT EXECUTE ON FUNCTION gm_combat.set_runtime_verification_key_status_v1(text,text) TO service_role;
GRANT EXECUTE ON FUNCTION gm_combat.get_runtime_verification_key_v1(text) TO service_role;

COMMIT;
),
  algorithm text NOT NULL CHECK (algorithm IN ('EdDSA','ES256')),
  public_jwk jsonb NOT NULL CHECK (
    jsonb_typeof(public_jwk) = 'object'
    AND NOT (public_jwk ? 'd')
    AND (
      (algorithm = 'EdDSA' AND public_jwk->>'kty' = 'OKP' AND public_jwk->>'crv' = 'Ed25519')
      OR
      (algorithm = 'ES256' AND public_jwk->>'kty' = 'EC' AND public_jwk->>'crv' = 'P-256')
    )
  ),
  status text NOT NULL DEFAULT 'active'
    CHECK (status IN ('active','overlap','revoked','retired')),
  not_before timestamptz NOT NULL DEFAULT clock_timestamp(),
  not_after timestamptz,
  revoked_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CHECK (not_after IS NULL OR not_after > not_before),
  CHECK ((status = 'revoked') = (revoked_at IS NOT NULL))
);

CREATE OR REPLACE FUNCTION gm_combat.register_runtime_verification_key_v1(
  p_key_id text,
  p_algorithm text,
  p_public_jwk jsonb,
  p_not_before timestamptz DEFAULT clock_timestamp(),
  p_not_after timestamptz DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, gm_combat
AS $function$
DECLARE
  v_row gm_combat.trusted_runtime_keys%ROWTYPE;
BEGIN
  IF current_setting('request.jwt.claim.role', true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_COMBAT_OWNER_SERVICE_REQUIRED';
  END IF;
  IF p_key_id IS NULL OR p_key_id !~ '^[A-Za-z0-9._-]{1,120}
ALTER TABLE gm_runtime.outbox_delivery_ledger OWNER TO postgres;
ALTER TABLE gm_combat.encounters OWNER TO postgres;
ALTER TABLE gm_combat.owner_command_receipts OWNER TO postgres;
ALTER TABLE gm_combat.domain_events OWNER TO postgres;
ALTER TABLE gm_combat.transactional_outbox OWNER TO postgres;

ALTER FUNCTION gm_runtime.ensure_room_scope_v1(uuid) OWNER TO postgres;
ALTER FUNCTION gm_runtime.begin_operation_v1(uuid,uuid,uuid,uuid,uuid,text,text,text,uuid) OWNER TO postgres;
ALTER FUNCTION gm_runtime.mark_owner_dispatched_v1(uuid,text) OWNER TO postgres;
ALTER FUNCTION gm_runtime.finish_operation_v1(uuid,jsonb,jsonb) OWNER TO postgres;
ALTER FUNCTION gm_runtime.query_operation_v1(uuid,uuid) OWNER TO postgres;
ALTER FUNCTION gm_combat.create_encounter_v1(uuid,uuid,uuid,uuid,uuid,uuid,uuid,text,text,bigint,text[]) OWNER TO postgres;
ALTER FUNCTION gm_combat.query_result_v1(uuid,uuid,text,text) OWNER TO postgres;

REVOKE ALL ON FUNCTION gm_runtime.ensure_room_scope_v1(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION gm_runtime.begin_operation_v1(uuid,uuid,uuid,uuid,uuid,text,text,text,uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION gm_runtime.mark_owner_dispatched_v1(uuid,text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION gm_runtime.finish_operation_v1(uuid,jsonb,jsonb) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION gm_runtime.query_operation_v1(uuid,uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION gm_combat.create_encounter_v1(uuid,uuid,uuid,uuid,uuid,uuid,uuid,text,text,bigint,text[]) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION gm_combat.query_result_v1(uuid,uuid,text,text) FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION gm_runtime.ensure_room_scope_v1(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION gm_runtime.begin_operation_v1(uuid,uuid,uuid,uuid,uuid,text,text,text,uuid) TO service_role;
GRANT EXECUTE ON FUNCTION gm_runtime.mark_owner_dispatched_v1(uuid,text) TO service_role;
GRANT EXECUTE ON FUNCTION gm_runtime.finish_operation_v1(uuid,jsonb,jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION gm_runtime.query_operation_v1(uuid,uuid) TO service_role;
GRANT EXECUTE ON FUNCTION gm_combat.create_encounter_v1(uuid,uuid,uuid,uuid,uuid,uuid,uuid,text,text,bigint,text[]) TO service_role;
GRANT EXECUTE ON FUNCTION gm_combat.query_result_v1(uuid,uuid,text,text) TO service_role;

COMMIT;

     OR p_algorithm NOT IN ('EdDSA','ES256')
     OR p_public_jwk IS NULL OR jsonb_typeof(p_public_jwk) IS DISTINCT FROM 'object'
     OR p_public_jwk ? 'd'
     OR (p_algorithm = 'EdDSA' AND (p_public_jwk->>'kty' <> 'OKP' OR p_public_jwk->>'crv' <> 'Ed25519'))
     OR (p_algorithm = 'ES256' AND (p_public_jwk->>'kty' <> 'EC' OR p_public_jwk->>'crv' <> 'P-256'))
     OR p_not_before IS NULL
     OR (p_not_after IS NOT NULL AND p_not_after <= p_not_before) THEN
    RAISE EXCEPTION 'V5_RUNTIME_KEY_INPUT_INVALID';
  END IF;

  INSERT INTO gm_combat.trusted_runtime_keys(key_id,algorithm,public_jwk,not_before,not_after)
  VALUES (p_key_id,p_algorithm,p_public_jwk,p_not_before,p_not_after)
  ON CONFLICT (key_id) DO NOTHING;

  SELECT * INTO v_row FROM gm_combat.trusted_runtime_keys WHERE key_id=p_key_id;
  IF v_row.algorithm <> p_algorithm OR v_row.public_jwk <> p_public_jwk
     OR v_row.not_before <> p_not_before OR v_row.not_after IS DISTINCT FROM p_not_after THEN
    RAISE EXCEPTION 'V5_RUNTIME_KEY_ID_IMMUTABLE';
  END IF;

  RETURN jsonb_build_object(
    'key_id',v_row.key_id,'algorithm',v_row.algorithm,'status',v_row.status,
    'not_before_ms',(extract(epoch FROM v_row.not_before)*1000)::bigint,
    'not_after_ms',CASE WHEN v_row.not_after IS NULL THEN NULL
      ELSE (extract(epoch FROM v_row.not_after)*1000)::bigint END
  );
END;
$function$;

CREATE OR REPLACE FUNCTION gm_combat.set_runtime_verification_key_status_v1(
  p_key_id text,
  p_status text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, gm_combat
AS $function$
DECLARE
  v_row gm_combat.trusted_runtime_keys%ROWTYPE;
BEGIN
  IF current_setting('request.jwt.claim.role', true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_COMBAT_OWNER_SERVICE_REQUIRED';
  END IF;
  IF p_status NOT IN ('active','overlap','revoked','retired') THEN
    RAISE EXCEPTION 'V5_RUNTIME_KEY_STATUS_INVALID';
  END IF;

  SELECT * INTO v_row FROM gm_combat.trusted_runtime_keys WHERE key_id=p_key_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'V5_RUNTIME_KEY_NOT_FOUND'; END IF;
  IF v_row.status IN ('revoked','retired') AND v_row.status <> p_status THEN
    RAISE EXCEPTION 'V5_RUNTIME_KEY_TERMINAL_STATUS';
  END IF;
  IF v_row.status = 'active' AND p_status = 'retired' THEN
    RAISE EXCEPTION 'V5_RUNTIME_KEY_ROTATION_REQUIRES_OVERLAP_OR_REVOKE';
  END IF;

  UPDATE gm_combat.trusted_runtime_keys
     SET status=p_status,
         revoked_at=CASE WHEN p_status='revoked' THEN coalesce(revoked_at,clock_timestamp())
                         ELSE revoked_at END
   WHERE key_id=p_key_id
   RETURNING * INTO v_row;

  RETURN jsonb_build_object(
    'key_id',v_row.key_id,'algorithm',v_row.algorithm,'status',v_row.status,
    'not_before_ms',(extract(epoch FROM v_row.not_before)*1000)::bigint,
    'not_after_ms',CASE WHEN v_row.not_after IS NULL THEN NULL
      ELSE (extract(epoch FROM v_row.not_after)*1000)::bigint END,
    'revoked_at',v_row.revoked_at
  );
END;
$function$;

CREATE OR REPLACE FUNCTION gm_combat.get_runtime_verification_key_v1(
  p_key_id text
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, gm_combat
AS $function$
DECLARE
  v_row gm_combat.trusted_runtime_keys%ROWTYPE;
BEGIN
  IF current_setting('request.jwt.claim.role', true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_COMBAT_OWNER_SERVICE_REQUIRED';
  END IF;
  SELECT * INTO v_row FROM gm_combat.trusted_runtime_keys WHERE key_id=p_key_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','not_found','key_id',p_key_id); END IF;
  RETURN jsonb_build_object(
    'status',v_row.status,'key_id',v_row.key_id,'algorithm',v_row.algorithm,
    'public_jwk',v_row.public_jwk,
    'not_before_ms',(extract(epoch FROM v_row.not_before)*1000)::bigint,
    'not_after_ms',CASE WHEN v_row.not_after IS NULL THEN NULL
      ELSE (extract(epoch FROM v_row.not_after)*1000)::bigint END,
    'revoked_at',v_row.revoked_at
  );
END;
$function$;

REVOKE ALL ON TABLE gm_combat.trusted_runtime_keys FROM PUBLIC, anon, authenticated, service_role;

ALTER TABLE gm_runtime.room_scopes OWNER TO postgres;
ALTER TABLE gm_runtime.operations OWNER TO postgres;
ALTER TABLE gm_runtime.outbox_delivery_ledger OWNER TO postgres;
ALTER TABLE gm_combat.encounters OWNER TO postgres;
ALTER TABLE gm_combat.owner_command_receipts OWNER TO postgres;
ALTER TABLE gm_combat.domain_events OWNER TO postgres;
ALTER TABLE gm_combat.transactional_outbox OWNER TO postgres;

ALTER FUNCTION gm_runtime.ensure_room_scope_v1(uuid) OWNER TO postgres;
ALTER FUNCTION gm_runtime.begin_operation_v1(uuid,uuid,uuid,uuid,uuid,text,text,text,uuid) OWNER TO postgres;
ALTER FUNCTION gm_runtime.mark_owner_dispatched_v1(uuid,text) OWNER TO postgres;
ALTER FUNCTION gm_runtime.finish_operation_v1(uuid,jsonb,jsonb) OWNER TO postgres;
ALTER FUNCTION gm_runtime.query_operation_v1(uuid,uuid) OWNER TO postgres;
ALTER FUNCTION gm_combat.create_encounter_v1(uuid,uuid,uuid,uuid,uuid,uuid,uuid,text,text,bigint,text[]) OWNER TO postgres;
ALTER FUNCTION gm_combat.query_result_v1(uuid,uuid,text,text) OWNER TO postgres;

REVOKE ALL ON FUNCTION gm_runtime.ensure_room_scope_v1(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION gm_runtime.begin_operation_v1(uuid,uuid,uuid,uuid,uuid,text,text,text,uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION gm_runtime.mark_owner_dispatched_v1(uuid,text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION gm_runtime.finish_operation_v1(uuid,jsonb,jsonb) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION gm_runtime.query_operation_v1(uuid,uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION gm_combat.create_encounter_v1(uuid,uuid,uuid,uuid,uuid,uuid,uuid,text,text,bigint,text[]) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION gm_combat.query_result_v1(uuid,uuid,text,text) FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION gm_runtime.ensure_room_scope_v1(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION gm_runtime.begin_operation_v1(uuid,uuid,uuid,uuid,uuid,text,text,text,uuid) TO service_role;
GRANT EXECUTE ON FUNCTION gm_runtime.mark_owner_dispatched_v1(uuid,text) TO service_role;
GRANT EXECUTE ON FUNCTION gm_runtime.finish_operation_v1(uuid,jsonb,jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION gm_runtime.query_operation_v1(uuid,uuid) TO service_role;
GRANT EXECUTE ON FUNCTION gm_combat.create_encounter_v1(uuid,uuid,uuid,uuid,uuid,uuid,uuid,text,text,bigint,text[]) TO service_role;
GRANT EXECUTE ON FUNCTION gm_combat.query_result_v1(uuid,uuid,text,text) TO service_role;

COMMIT;
