-- CORE-01A PostgREST bridge.
-- Runtime/Combat data tables remain in private schemas. Only service_role can
-- execute these public-schema RPC shims, allowing Supabase REST to route calls.

BEGIN;

CREATE OR REPLACE FUNCTION public.gm_v5_ensure_room_scope_v1(p_room_id uuid)
RETURNS jsonb
LANGUAGE sql
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_runtime, gm_combat
AS $function$
  SELECT gm_runtime.ensure_room_scope_v1(p_room_id);
$function$;

CREATE OR REPLACE FUNCTION public.gm_v5_begin_operation_v1(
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
LANGUAGE sql
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_runtime, gm_combat
AS $function$
  SELECT gm_runtime.begin_operation_v1(
    p_operation_id,p_room_id,p_world_id,p_campaign_id,p_principal_user_id,
    p_command_type,p_idempotency_key,p_root_request_digest,p_owner_command_id
  );
$function$;

CREATE OR REPLACE FUNCTION public.gm_v5_mark_owner_dispatched_v1(
  p_operation_id uuid,
  p_owner_request_digest text
) RETURNS jsonb
LANGUAGE sql
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_runtime, gm_combat
AS $function$
  SELECT gm_runtime.mark_owner_dispatched_v1(p_operation_id,p_owner_request_digest);
$function$;

CREATE OR REPLACE FUNCTION public.gm_v5_finish_operation_v1(
  p_operation_id uuid,
  p_owner_result jsonb,
  p_root_result jsonb
) RETURNS jsonb
LANGUAGE sql
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_runtime, gm_combat
AS $function$
  SELECT gm_runtime.finish_operation_v1(p_operation_id,p_owner_result,p_root_result);
$function$;

CREATE OR REPLACE FUNCTION public.gm_v5_query_operation_v1(
  p_operation_id uuid,
  p_room_id uuid
) RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_runtime, gm_combat
AS $function$
  SELECT gm_runtime.query_operation_v1(p_operation_id,p_room_id);
$function$;

CREATE OR REPLACE FUNCTION public.gm_v5_create_encounter_v1(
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
  p_npc_ids text[]
) RETURNS jsonb
LANGUAGE sql
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_runtime, gm_combat
AS $function$
  SELECT gm_combat.create_encounter_v1(
    p_room_id,p_world_id,p_campaign_id,p_actor_user_id,p_command_id,
    p_operation_id,p_request_id,p_idempotency_key,p_request_digest,
    p_expected_revision,p_npc_ids
  );
$function$;

CREATE OR REPLACE FUNCTION public.gm_v5_query_result_v1(
  p_room_id uuid,
  p_command_id uuid,
  p_idempotency_key text,
  p_request_digest text
) RETURNS jsonb
LANGUAGE sql
VOLATILE
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_runtime, gm_combat
AS $function$
  SELECT gm_combat.query_result_v1(
    p_room_id,p_command_id,p_idempotency_key,p_request_digest
  );
$function$;

CREATE OR REPLACE FUNCTION public.gm_v5_register_runtime_verification_key_v1(
  p_key_id text,
  p_algorithm text,
  p_public_jwk jsonb,
  p_not_before timestamptz DEFAULT clock_timestamp(),
  p_not_after timestamptz DEFAULT NULL
) RETURNS jsonb
LANGUAGE sql
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_runtime, gm_combat
AS $function$
  SELECT gm_combat.register_runtime_verification_key_v1(
    p_key_id,p_algorithm,p_public_jwk,p_not_before,p_not_after
  );
$function$;

CREATE OR REPLACE FUNCTION public.gm_v5_set_runtime_verification_key_status_v1(
  p_key_id text,
  p_status text,
  p_not_after timestamptz DEFAULT NULL
) RETURNS jsonb
LANGUAGE sql
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_runtime, gm_combat
AS $function$
  SELECT gm_combat.set_runtime_verification_key_status_v1(
    p_key_id,p_status,p_not_after
  );
$function$;

CREATE OR REPLACE FUNCTION public.gm_v5_get_runtime_verification_key_v1(
  p_key_id text
) RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_runtime, gm_combat
AS $function$
  SELECT gm_combat.get_runtime_verification_key_v1(p_key_id);
$function$;

ALTER FUNCTION public.gm_v5_ensure_room_scope_v1(uuid) OWNER TO postgres;
ALTER FUNCTION public.gm_v5_begin_operation_v1(uuid,uuid,uuid,uuid,uuid,text,text,text,uuid) OWNER TO postgres;
ALTER FUNCTION public.gm_v5_mark_owner_dispatched_v1(uuid,text) OWNER TO postgres;
ALTER FUNCTION public.gm_v5_finish_operation_v1(uuid,jsonb,jsonb) OWNER TO postgres;
ALTER FUNCTION public.gm_v5_query_operation_v1(uuid,uuid) OWNER TO postgres;
ALTER FUNCTION public.gm_v5_create_encounter_v1(uuid,uuid,uuid,uuid,uuid,uuid,uuid,text,text,bigint,text[]) OWNER TO postgres;
ALTER FUNCTION public.gm_v5_query_result_v1(uuid,uuid,text,text) OWNER TO postgres;
ALTER FUNCTION public.gm_v5_register_runtime_verification_key_v1(text,text,jsonb,timestamptz,timestamptz) OWNER TO postgres;
ALTER FUNCTION public.gm_v5_set_runtime_verification_key_status_v1(text,text,timestamptz) OWNER TO postgres;
ALTER FUNCTION public.gm_v5_get_runtime_verification_key_v1(text) OWNER TO postgres;

REVOKE ALL ON FUNCTION public.gm_v5_ensure_room_scope_v1(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.gm_v5_begin_operation_v1(uuid,uuid,uuid,uuid,uuid,text,text,text,uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.gm_v5_mark_owner_dispatched_v1(uuid,text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.gm_v5_finish_operation_v1(uuid,jsonb,jsonb) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.gm_v5_query_operation_v1(uuid,uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.gm_v5_create_encounter_v1(uuid,uuid,uuid,uuid,uuid,uuid,uuid,text,text,bigint,text[]) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.gm_v5_query_result_v1(uuid,uuid,text,text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.gm_v5_register_runtime_verification_key_v1(text,text,jsonb,timestamptz,timestamptz) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.gm_v5_set_runtime_verification_key_status_v1(text,text,timestamptz) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.gm_v5_get_runtime_verification_key_v1(text) FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.gm_v5_ensure_room_scope_v1(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.gm_v5_begin_operation_v1(uuid,uuid,uuid,uuid,uuid,text,text,text,uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.gm_v5_mark_owner_dispatched_v1(uuid,text) TO service_role;
GRANT EXECUTE ON FUNCTION public.gm_v5_finish_operation_v1(uuid,jsonb,jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.gm_v5_query_operation_v1(uuid,uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.gm_v5_create_encounter_v1(uuid,uuid,uuid,uuid,uuid,uuid,uuid,text,text,bigint,text[]) TO service_role;
GRANT EXECUTE ON FUNCTION public.gm_v5_query_result_v1(uuid,uuid,text,text) TO service_role;
GRANT EXECUTE ON FUNCTION public.gm_v5_register_runtime_verification_key_v1(text,text,jsonb,timestamptz,timestamptz) TO service_role;
GRANT EXECUTE ON FUNCTION public.gm_v5_set_runtime_verification_key_status_v1(text,text,timestamptz) TO service_role;
GRANT EXECUTE ON FUNCTION public.gm_v5_get_runtime_verification_key_v1(text) TO service_role;

-- Notify PostgREST after commit so the public RPC bridge functions enter its schema cache.
NOTIFY pgrst, 'reload schema';

COMMIT;
