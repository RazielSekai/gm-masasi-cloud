-- GM Masasi narrative audit v1
-- Cloud migration version of the locally accepted Audit V1 contract.
-- Apply only after the canonical V4 core, A16.32 and A16.34.7 are installed.
-- Does not alter public.narrative_receipts columns, constraints, indexes,
-- MD5 values, or existing rows. Does not read dnd_players.

BEGIN;

DO $role_preflight$
DECLARE
  v_role pg_roles%ROWTYPE;
BEGIN
  SELECT * INTO v_role FROM pg_roles WHERE rolname = 'gm_audit_definer';
  IF FOUND THEN
    IF v_role.rolcanlogin OR v_role.rolsuper OR v_role.rolbypassrls
       OR v_role.rolcreatedb OR v_role.rolcreaterole THEN
      RAISE EXCEPTION 'gm_audit_definer already exists with unsafe attributes';
    END IF;
  ELSE
    EXECUTE 'CREATE ROLE gm_audit_definer NOLOGIN NOINHERIT NOBYPASSRLS NOSUPERUSER NOCREATEDB NOCREATEROLE';
  END IF;

  IF to_regclass('public.narrative_receipts') IS NULL
     OR to_regclass('public.dnd_rooms') IS NULL
     OR to_regnamespace('gm_private') IS NULL THEN
    RAISE EXCEPTION 'Required GM Masasi objects are missing';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'extensions'
      AND p.proname = 'digest'
      AND pg_get_function_identity_arguments(p.oid) = 'bytea, text'
  ) THEN
    RAISE EXCEPTION 'extensions.digest(bytea,text) is missing';
  END IF;

  IF to_regclass('public.narrative_audit_events') IS NOT NULL THEN
    RAISE EXCEPTION 'public.narrative_audit_events already exists; inspect before retrying';
  END IF;

  IF EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename IN ('dnd_rooms','narrative_receipts')
      AND policyname IN (
        'p_gm_audit_room_scope_dnd_rooms_v1',
        'p_gm_audit_room_scope_narrative_receipts_v1'
      )
  ) THEN
    RAISE EXCEPTION 'A v1 audit RLS policy name already exists; inspect before retrying';
  END IF;
END;
$role_preflight$;

-- PostgreSQL requires explicit SET membership for function ownership transfer.
GRANT gm_audit_definer TO postgres WITH SET TRUE, INHERIT FALSE;

-- Required runtime schema access. CREATE is temporary and is revoked after
-- function ownership has been transferred.
GRANT USAGE ON SCHEMA public, gm_private TO gm_audit_definer;
GRANT CREATE ON SCHEMA public, gm_private TO gm_audit_definer;

-- RLS-scoped read access. The internal SECURITY DEFINER function sets this
-- transaction-local GUC only after verifying a service_role caller and room.
GRANT SELECT ON TABLE public.dnd_rooms, public.narrative_receipts TO gm_audit_definer;

CREATE POLICY p_gm_audit_room_scope_dnd_rooms_v1
  ON public.dnd_rooms
  FOR SELECT TO gm_audit_definer
  USING (id = nullif(current_setting('gm.audit_room_id', true), '')::uuid);

CREATE POLICY p_gm_audit_room_scope_narrative_receipts_v1
  ON public.narrative_receipts
  FOR SELECT TO gm_audit_definer
  USING (room_id = nullif(current_setting('gm.audit_room_id', true), '')::uuid);

-- Append-only audit store. No raw token, token hash, or raw exception text is stored.
CREATE TABLE public.narrative_audit_events (
  audit_event_id                 uuid PRIMARY KEY,
  room_id                        uuid,
  auth_verified                  boolean NOT NULL,
  auth_verification_source       text NOT NULL CHECK (
    auth_verification_source IN ('unverified','service_role_orchestrator')
  ),
  pre_auth_scope_class            text NOT NULL CHECK (
    pre_auth_scope_class IN ('none','missing_token','invalid_token','room_mismatch','server_verified')
  ),
  correlation_id                 uuid NOT NULL,
  request_id                     uuid,
  logical_turn_key                text,
  actor_scope                    text NOT NULL CHECK (
    actor_scope IN ('gm_orchestrator','client_v4','system')
  ),
  error_stage                    text NOT NULL CHECK (
    error_stage IN (
      'pre_auth','auth_scope','context_budget','schema_validation',
      'idempotency_check','perception_verification','v4_rpc_apply',
      'model_timeout_or_quota'
    )
  ),
  outcome                        text NOT NULL CHECK (
    outcome IN (
      'auth_required','duplicate_noop','schema_invalid_fail_open',
      'digest_conflict','logical_turn_conflict','storage_error',
      'quarantined','rejected'
    )
  ),
  mechanical_outcome             text NOT NULL CHECK (
    mechanical_outcome IN (
      'not_run','applied','replayed','failed_before_apply','rolled_back','skipped_pre_auth'
    )
  ),
  mechanical_fail_open_applied   boolean NOT NULL DEFAULT false,
  reason_code                    text NOT NULL CHECK (
    reason_code IN (
      'NE_REPLAYED','NE_DIGEST_CONFLICT','NE_LOGICAL_TURN_CONFLICT',
      'NE_SCHEMA_INVALID','NE_ATOMIC_STATE_REJECTED','NE_STORAGE_ERROR','NE_AUTH_REQUIRED'
    )
  ),
  detail_reason_code             text CHECK (
    detail_reason_code IS NULL
    OR detail_reason_code IN ('NE_AWARENESS_REJECTED','NE_REL_KEY_INVALID')
  ),
  raw_reason_class               text NOT NULL CHECK (
    raw_reason_class IN ('known_a16_32_top','known_atomic_detail','unknown_normalized','missing')
  ),
  digest_algorithm               text,
  digest_version                 text,
  candidate_digest               text,
  receipt_lookup_status          text NOT NULL CHECK (
    receipt_lookup_status IN (
      'not_checked_pre_auth','not_found','matched_by_request_id',
      'matched_by_logical_turn_key','receipt_table_unverified'
    )
  ),
  existing_receipt_request_id    uuid,
  existing_receipt_digest        text,
  existing_receipt_algorithm     text,
  existing_receipt_version       text,
  game_time_seconds              bigint CHECK (game_time_seconds IS NULL OR game_time_seconds >= 0),
  accepted_turn_no               integer CHECK (accepted_turn_no IS NULL OR accepted_turn_no > 0),
  base_revision                  bigint CHECK (base_revision IS NULL OR base_revision >= 0),
  payload_bytes                  integer CHECK (payload_bytes IS NULL OR payload_bytes >= 0),
  unicode_char_count             integer CHECK (unicode_char_count IS NULL OR unicode_char_count >= 0),
  truncated_context              boolean NOT NULL DEFAULT false,
  http_status_ref                smallint CHECK (http_status_ref IS NULL OR http_status_ref BETWEEN 100 AND 599),
  execution_role                 text NOT NULL,
  created_at                     timestamptz NOT NULL DEFAULT now(),

  CONSTRAINT chk_audit_room_auth_consistency CHECK (
    (auth_verified IS FALSE AND room_id IS NULL)
    OR (auth_verified IS TRUE AND room_id IS NOT NULL)
  ),
  CONSTRAINT chk_audit_auth_source_consistency CHECK (
    (auth_verified IS TRUE
      AND auth_verification_source = 'service_role_orchestrator'
      AND pre_auth_scope_class = 'server_verified')
    OR (auth_verified IS FALSE
      AND auth_verification_source = 'unverified'
      AND pre_auth_scope_class <> 'server_verified')
  ),
  -- CASE ensures every NULL combination returns TRUE or FALSE, never UNKNOWN.
  CONSTRAINT chk_audit_candidate_digest_strict_null CHECK (
    CASE
      WHEN digest_algorithm IS NULL THEN
        digest_version IS NULL AND candidate_digest IS NULL
      WHEN digest_algorithm = 'sha256' THEN
        digest_version IS NOT NULL
        AND candidate_digest IS NOT NULL
        AND candidate_digest ~ '^[0-9a-f]{64}$'
      WHEN digest_algorithm = 'md5_legacy_ref' THEN
        digest_version IS NOT NULL
        AND candidate_digest IS NOT NULL
        AND candidate_digest ~ '^[0-9a-f]{32}$'
      ELSE FALSE
    END
  ),
  CONSTRAINT chk_audit_existing_receipt_digest_strict_null CHECK (
    CASE
      WHEN existing_receipt_algorithm IS NULL THEN
        existing_receipt_digest IS NULL AND existing_receipt_version IS NULL
      WHEN existing_receipt_algorithm = 'sha256' THEN
        existing_receipt_version IS NOT NULL
        AND existing_receipt_digest IS NOT NULL
        AND existing_receipt_digest ~ '^[0-9a-f]{64}$'
      WHEN existing_receipt_algorithm = 'md5_legacy_ref' THEN
        existing_receipt_version IS NOT NULL
        AND existing_receipt_digest IS NOT NULL
        AND existing_receipt_digest ~ '^[0-9a-f]{32}$'
      ELSE FALSE
    END
  ),
  CONSTRAINT chk_audit_detail_reason_scope CHECK (
    reason_code = 'NE_ATOMIC_STATE_REJECTED' OR detail_reason_code IS NULL
  ),
  CONSTRAINT chk_audit_mechanical_fail_open_consistency CHECK (
    CASE
      WHEN mechanical_fail_open_applied IS FALSE THEN TRUE
      ELSE mechanical_outcome IN ('applied','replayed')
        AND reason_code IN (
          'NE_SCHEMA_INVALID','NE_ATOMIC_STATE_REJECTED',
          'NE_STORAGE_ERROR','NE_LOGICAL_TURN_CONFLICT'
        )
    END
  ),
  CONSTRAINT chk_audit_reason_outcome_matrix CHECK (
    CASE reason_code
      WHEN 'NE_AUTH_REQUIRED' THEN
        outcome = 'auth_required'
        AND mechanical_outcome IN ('skipped_pre_auth','failed_before_apply','not_run')
        AND mechanical_fail_open_applied IS FALSE
      WHEN 'NE_REPLAYED' THEN
        outcome = 'duplicate_noop'
        AND mechanical_outcome IN ('not_run','replayed')
        AND mechanical_fail_open_applied IS FALSE
      WHEN 'NE_DIGEST_CONFLICT' THEN
        outcome = 'digest_conflict'
        AND mechanical_fail_open_applied IS FALSE
      WHEN 'NE_LOGICAL_TURN_CONFLICT' THEN
        outcome = 'logical_turn_conflict'
      WHEN 'NE_SCHEMA_INVALID' THEN
        outcome = 'schema_invalid_fail_open'
        AND mechanical_outcome IN ('applied','replayed')
        AND mechanical_fail_open_applied IS TRUE
      WHEN 'NE_ATOMIC_STATE_REJECTED' THEN
        outcome IN ('rejected','quarantined')
        AND mechanical_outcome IN ('applied','replayed')
        AND mechanical_fail_open_applied IS TRUE
      WHEN 'NE_STORAGE_ERROR' THEN
        outcome = 'storage_error'
      ELSE FALSE
    END
  )
);

ALTER TABLE public.narrative_audit_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.narrative_audit_events FORCE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.narrative_audit_events FROM PUBLIC, anon, authenticated, service_role;
GRANT INSERT ON TABLE public.narrative_audit_events TO gm_audit_definer;

CREATE POLICY p_gm_audit_events_insert_v1
  ON public.narrative_audit_events
  FOR INSERT TO gm_audit_definer
  WITH CHECK (true);

CREATE INDEX narrative_audit_events_room_created_idx
  ON public.narrative_audit_events(room_id, created_at DESC);
CREATE INDEX narrative_audit_events_request_idx
  ON public.narrative_audit_events(room_id, request_id)
  WHERE request_id IS NOT NULL;

CREATE OR REPLACE FUNCTION gm_private.block_narrative_audit_mutation_v1()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
BEGIN
  RAISE EXCEPTION 'narrative_audit_events is append-only; % is forbidden', TG_OP
    USING ERRCODE = '55000';
END;
$function$;
ALTER FUNCTION gm_private.block_narrative_audit_mutation_v1() OWNER TO gm_audit_definer;
REVOKE ALL ON FUNCTION gm_private.block_narrative_audit_mutation_v1() FROM PUBLIC, anon, authenticated, service_role;

CREATE TRIGGER trg_narrative_audit_events_no_row_mutation_v1
  BEFORE UPDATE OR DELETE ON public.narrative_audit_events
  FOR EACH ROW EXECUTE FUNCTION gm_private.block_narrative_audit_mutation_v1();

CREATE TRIGGER trg_narrative_audit_events_no_truncate_v1
  BEFORE TRUNCATE ON public.narrative_audit_events
  FOR EACH STATEMENT EXECUTE FUNCTION gm_private.block_narrative_audit_mutation_v1();

CREATE OR REPLACE FUNCTION gm_private.record_narrative_audit_event_v1(
  p_verified_room_id             uuid,
  p_pre_auth_scope_class         text,
  p_correlation_id               uuid,
  p_request_id                   uuid,
  p_accepted_turn_no             integer,
  p_base_revision                bigint,
  p_game_time_seconds            bigint,
  p_actor_scope                  text,
  p_error_stage                  text,
  p_outcome                      text,
  p_mechanical_outcome           text,
  p_mechanical_fail_open_applied boolean,
  p_raw_reason_code              text,
  p_raw_detail_code              text,
  p_digest_algorithm             text,
  p_digest_version               text,
  p_candidate_digest             text,
  p_payload_bytes                integer,
  p_unicode_char_count           integer,
  p_truncated_context            boolean,
  p_http_status_ref              smallint
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
  v_audit_id             uuid := gen_random_uuid();
  v_jwt_role             text;
  v_auth_verified        boolean := false;
  v_auth_source          text := 'unverified';
  v_room_id              uuid := NULL;
  v_turn_key             text := NULL;
  v_scope_class          text;
  v_reason               text;
  v_detail               text := NULL;
  v_reason_class         text;
  v_outcome              text;
  v_mechanical_outcome   text;
  v_fail_open            boolean;
  v_receipt_status       text := 'not_checked_pre_auth';
  v_existing_req_id      uuid := NULL;
  v_existing_digest      text := NULL;
  v_existing_algorithm   text := NULL;
  v_existing_version     text := NULL;
  v_raw                  text := upper(btrim(coalesce(p_raw_reason_code,'')));
  v_raw_detail           text := upper(btrim(coalesce(p_raw_detail_code,'')));
BEGIN
  IF p_actor_scope IS NULL OR p_actor_scope NOT IN ('gm_orchestrator','client_v4','system') THEN
    RAISE EXCEPTION 'AUDIT_INVALID_ACTOR_SCOPE';
  END IF;
  IF p_error_stage IS NULL OR p_error_stage NOT IN (
    'pre_auth','auth_scope','context_budget','schema_validation',
    'idempotency_check','perception_verification','v4_rpc_apply','model_timeout_or_quota'
  ) THEN
    RAISE EXCEPTION 'AUDIT_INVALID_ERROR_STAGE';
  END IF;
  IF p_accepted_turn_no IS NOT NULL AND p_accepted_turn_no <= 0 THEN
    RAISE EXCEPTION 'AUDIT_INVALID_ACCEPTED_TURN_NO';
  END IF;
  IF coalesce(p_mechanical_outcome,'not_run') NOT IN (
    'not_run','applied','replayed','failed_before_apply','rolled_back','skipped_pre_auth'
  ) THEN
    RAISE EXCEPTION 'AUDIT_INVALID_MECHANICAL_OUTCOME';
  END IF;

  -- Clear any transaction-local room scope left by an earlier call in this transaction.
  PERFORM set_config('gm.audit_room_id', '', true);
  v_jwt_role := coalesce(
    nullif(current_setting('request.jwt.claim', true), '')::jsonb ->> 'role',
    nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role',
    ''
  );

  -- Only the trusted Edge Function service_role may submit a verified room.
  -- The room itself is visible under RLS only after the transaction-local scope is set.
  IF p_verified_room_id IS NOT NULL AND v_jwt_role = 'service_role' THEN
    PERFORM set_config('gm.audit_room_id', p_verified_room_id::text, true);
    SELECT r.id INTO v_room_id
      FROM public.dnd_rooms r
     WHERE r.id = p_verified_room_id;
    IF FOUND THEN
      v_auth_verified := true;
      v_auth_source := 'service_role_orchestrator';
    ELSE
      v_room_id := NULL;
    END IF;
  END IF;

  IF v_auth_verified THEN
    v_scope_class := 'server_verified';
  ELSE
    v_room_id := NULL;
    v_scope_class := CASE lower(btrim(coalesce(p_pre_auth_scope_class,'')))
      WHEN 'none' THEN 'none'
      WHEN 'missing_token' THEN 'missing_token'
      WHEN 'invalid_token' THEN 'invalid_token'
      WHEN 'room_mismatch' THEN 'room_mismatch'
      ELSE 'invalid_token'
    END;
  END IF;

  -- Normalize only documented A16.32 reason codes. Do not hash or persist
  -- arbitrary low-entropy reason strings or exception text.
  IF v_raw = '' THEN
    v_reason := 'NE_STORAGE_ERROR';
    v_reason_class := 'missing';
  ELSIF v_raw IN (
    'NE_REPLAYED','NE_DIGEST_CONFLICT','NE_LOGICAL_TURN_CONFLICT',
    'NE_SCHEMA_INVALID','NE_ATOMIC_STATE_REJECTED','NE_STORAGE_ERROR','NE_AUTH_REQUIRED'
  ) OR v_raw LIKE 'NE_ATOMIC_STATE_REJECTED:%' THEN
    v_reason := CASE WHEN v_raw LIKE 'NE_ATOMIC_STATE_REJECTED:%'
      THEN 'NE_ATOMIC_STATE_REJECTED' ELSE v_raw END;
    v_reason_class := 'known_a16_32_top';
  ELSIF v_raw IN ('NE_AWARENESS_REJECTED','NE_REL_KEY_INVALID') THEN
    v_reason := 'NE_ATOMIC_STATE_REJECTED';
    v_detail := v_raw;
    v_reason_class := 'known_atomic_detail';
  ELSE
    v_reason := 'NE_STORAGE_ERROR';
    v_reason_class := 'unknown_normalized';
  END IF;

  IF v_reason = 'NE_ATOMIC_STATE_REJECTED' AND v_detail IS NULL THEN
    IF v_raw_detail IN ('NE_AWARENESS_REJECTED','NE_REL_KEY_INVALID') THEN
      v_detail := v_raw_detail;
    END IF;
  END IF;

  -- A call without verified room scope is recorded only as pre-auth rejection.
  IF NOT v_auth_verified THEN
    v_reason := 'NE_AUTH_REQUIRED';
    v_detail := NULL;
  END IF;

  v_outcome := CASE v_reason
    WHEN 'NE_AUTH_REQUIRED' THEN 'auth_required'
    WHEN 'NE_REPLAYED' THEN 'duplicate_noop'
    WHEN 'NE_DIGEST_CONFLICT' THEN 'digest_conflict'
    WHEN 'NE_LOGICAL_TURN_CONFLICT' THEN 'logical_turn_conflict'
    WHEN 'NE_SCHEMA_INVALID' THEN 'schema_invalid_fail_open'
    WHEN 'NE_ATOMIC_STATE_REJECTED' THEN
      CASE WHEN p_outcome = 'quarantined' THEN 'quarantined' ELSE 'rejected' END
    ELSE 'storage_error'
  END;

  v_mechanical_outcome := coalesce(p_mechanical_outcome,'not_run');
  v_fail_open := coalesce(p_mechanical_fail_open_applied,false);
  IF NOT v_auth_verified THEN
    v_mechanical_outcome := 'skipped_pre_auth';
    v_fail_open := false;
  END IF;

  IF v_auth_verified AND p_accepted_turn_no IS NOT NULL THEN
    v_turn_key := format('%s:%s', v_room_id::text, p_accepted_turn_no::text);
  END IF;

  IF v_auth_verified THEN
    v_receipt_status := 'not_found';
    BEGIN
      IF v_reason = 'NE_LOGICAL_TURN_CONFLICT' AND v_turn_key IS NOT NULL THEN
        SELECT nr.request_id, nr.narrative_digest
          INTO v_existing_req_id, v_existing_digest
          FROM public.narrative_receipts nr
         WHERE nr.room_id = v_room_id
           AND nr.logical_turn_key = v_turn_key
           AND (p_request_id IS NULL OR nr.request_id <> p_request_id)
         LIMIT 1;
        IF FOUND THEN v_receipt_status := 'matched_by_logical_turn_key'; END IF;
      ELSIF p_request_id IS NOT NULL THEN
        SELECT nr.request_id, nr.narrative_digest
          INTO v_existing_req_id, v_existing_digest
          FROM public.narrative_receipts nr
         WHERE nr.room_id = v_room_id
           AND nr.request_id = p_request_id
         LIMIT 1;
        IF FOUND THEN v_receipt_status := 'matched_by_request_id'; END IF;
      END IF;

      IF v_existing_req_id IS NOT NULL THEN
        v_existing_algorithm := 'md5_legacy_ref';
        v_existing_version := 'a16_32_v1';
      END IF;
    EXCEPTION WHEN undefined_column OR undefined_table THEN
      v_receipt_status := 'receipt_table_unverified';
      v_existing_req_id := NULL;
      v_existing_digest := NULL;
      v_existing_algorithm := NULL;
      v_existing_version := NULL;
    END;
  END IF;

  INSERT INTO public.narrative_audit_events (
    audit_event_id, room_id, auth_verified, auth_verification_source,
    pre_auth_scope_class, correlation_id, request_id, logical_turn_key,
    actor_scope, error_stage, outcome, mechanical_outcome,
    mechanical_fail_open_applied, reason_code, detail_reason_code,
    raw_reason_class, digest_algorithm, digest_version, candidate_digest,
    receipt_lookup_status, existing_receipt_request_id,
    existing_receipt_digest, existing_receipt_algorithm, existing_receipt_version,
    game_time_seconds, accepted_turn_no, base_revision, payload_bytes,
    unicode_char_count, truncated_context, http_status_ref, execution_role
  ) VALUES (
    v_audit_id, v_room_id, v_auth_verified, v_auth_source,
    v_scope_class, coalesce(p_correlation_id, gen_random_uuid()),
    p_request_id, v_turn_key,
    p_actor_scope, p_error_stage, v_outcome, v_mechanical_outcome,
    v_fail_open, v_reason, v_detail, v_reason_class,
    CASE WHEN v_auth_verified THEN p_digest_algorithm ELSE NULL END,
    CASE WHEN v_auth_verified THEN p_digest_version ELSE NULL END,
    CASE WHEN v_auth_verified THEN p_candidate_digest ELSE NULL END,
    v_receipt_status, v_existing_req_id,
    v_existing_digest, v_existing_algorithm, v_existing_version,
    CASE WHEN v_auth_verified THEN p_game_time_seconds ELSE NULL END,
    CASE WHEN v_auth_verified THEN p_accepted_turn_no ELSE NULL END,
    CASE WHEN v_auth_verified THEN p_base_revision ELSE NULL END,
    p_payload_bytes, p_unicode_char_count, coalesce(p_truncated_context,false), p_http_status_ref,
    current_user::text
  );

  RETURN v_audit_id;
END;
$function$;

ALTER FUNCTION gm_private.record_narrative_audit_event_v1(
  uuid,text,uuid,uuid,integer,bigint,bigint,text,text,text,text,boolean,
  text,text,text,text,text,integer,integer,boolean,smallint
) OWNER TO gm_audit_definer;
SET LOCAL ROLE gm_audit_definer;
REVOKE ALL ON FUNCTION gm_private.record_narrative_audit_event_v1(
  uuid,text,uuid,uuid,integer,bigint,bigint,text,text,text,text,boolean,
  text,text,text,text,text,integer,integer,boolean,smallint
) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION gm_private.record_narrative_audit_event_v1(
  uuid,text,uuid,uuid,integer,bigint,bigint,text,text,text,text,boolean,
  text,text,text,text,text,integer,integer,boolean,smallint
) TO gm_audit_definer;
RESET ROLE;

CREATE OR REPLACE FUNCTION public.dnd_record_narrative_audit_event_v1(
  p_verified_room_id             uuid,
  p_pre_auth_scope_class         text,
  p_correlation_id               uuid,
  p_request_id                   uuid,
  p_accepted_turn_no             integer,
  p_base_revision                bigint,
  p_game_time_seconds            bigint,
  p_actor_scope                  text,
  p_error_stage                  text,
  p_outcome                      text,
  p_mechanical_outcome           text,
  p_mechanical_fail_open_applied boolean,
  p_raw_reason_code              text,
  p_raw_detail_code              text,
  p_digest_algorithm             text,
  p_digest_version               text,
  p_candidate_digest             text,
  p_payload_bytes                integer,
  p_unicode_char_count           integer,
  p_truncated_context            boolean,
  p_http_status_ref              smallint
)
RETURNS uuid
LANGUAGE sql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $function$
  SELECT gm_private.record_narrative_audit_event_v1(
    p_verified_room_id, p_pre_auth_scope_class, p_correlation_id,
    p_request_id, p_accepted_turn_no, p_base_revision, p_game_time_seconds,
    p_actor_scope, p_error_stage, p_outcome, p_mechanical_outcome,
    p_mechanical_fail_open_applied, p_raw_reason_code, p_raw_detail_code,
    p_digest_algorithm, p_digest_version, p_candidate_digest,
    p_payload_bytes, p_unicode_char_count, p_truncated_context,
    p_http_status_ref
  );
$function$;

ALTER FUNCTION public.dnd_record_narrative_audit_event_v1(
  uuid,text,uuid,uuid,integer,bigint,bigint,text,text,text,text,boolean,
  text,text,text,text,text,integer,integer,boolean,smallint
) OWNER TO gm_audit_definer;
SET LOCAL ROLE gm_audit_definer;
REVOKE ALL ON FUNCTION public.dnd_record_narrative_audit_event_v1(
  uuid,text,uuid,uuid,integer,bigint,bigint,text,text,text,text,boolean,
  text,text,text,text,text,integer,integer,boolean,smallint
) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.dnd_record_narrative_audit_event_v1(
  uuid,text,uuid,uuid,integer,bigint,bigint,text,text,text,text,boolean,
  text,text,text,text,text,integer,integer,boolean,smallint
) TO service_role;
RESET ROLE;

-- Temporary CREATE capability is no longer needed after ownership transfer.
REVOKE CREATE ON SCHEMA public, gm_private FROM gm_audit_definer;

COMMIT;
