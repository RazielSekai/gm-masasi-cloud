-- Production story-test subset: PostgREST RPCs for Runtime signing-key registry only.
-- No gm_runtime operations or encounter/combat-owner RPCs are exposed.
BEGIN;

CREATE OR REPLACE FUNCTION public.gm_v5_register_runtime_verification_key_v1(
  p_key_id text,
  p_algorithm text,
  p_public_jwk jsonb,
  p_not_before timestamptz DEFAULT clock_timestamp(),
  p_not_after timestamptz DEFAULT NULL
) RETURNS jsonb
LANGUAGE sql
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_combat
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
SET search_path = pg_catalog, public, gm_combat
AS $function$
  SELECT gm_combat.set_runtime_verification_key_status_v1(
    p_key_id,p_status,p_not_after
  );
$function$;

CREATE OR REPLACE FUNCTION public.gm_v5_get_runtime_verification_key_v1(p_key_id text)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_combat
AS $function$
  SELECT gm_combat.get_runtime_verification_key_v1(p_key_id);
$function$;

ALTER FUNCTION public.gm_v5_register_runtime_verification_key_v1(text,text,jsonb,timestamptz,timestamptz) OWNER TO postgres;
ALTER FUNCTION public.gm_v5_set_runtime_verification_key_status_v1(text,text,timestamptz) OWNER TO postgres;
ALTER FUNCTION public.gm_v5_get_runtime_verification_key_v1(text) OWNER TO postgres;

REVOKE ALL ON FUNCTION public.gm_v5_register_runtime_verification_key_v1(text,text,jsonb,timestamptz,timestamptz) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.gm_v5_set_runtime_verification_key_status_v1(text,text,timestamptz) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.gm_v5_get_runtime_verification_key_v1(text) FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.gm_v5_register_runtime_verification_key_v1(text,text,jsonb,timestamptz,timestamptz) TO service_role;
GRANT EXECUTE ON FUNCTION public.gm_v5_set_runtime_verification_key_v1(text,text,timestamptz) TO service_role;
GRANT EXECUTE ON FUNCTION public.gm_v5_get_runtime_verification_key_v1(text) TO service_role;

COMMIT;
