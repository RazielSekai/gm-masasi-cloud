-- V5 Runtime private signing key is stored only in Supabase Vault.
-- The private key is never committed to Git or returned to browser clients.
BEGIN;

CREATE OR REPLACE FUNCTION public.gm_v5_read_runtime_private_jwk_v1()
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, vault
AS $function$
DECLARE
  v_secret text;
BEGIN
  IF current_setting('request.jwt.claim.role', true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_RUNTIME_SIGNING_SECRET_SERVICE_REQUIRED';
  END IF;

  SELECT decrypted_secret
    INTO v_secret
    FROM vault.decrypted_secrets
   WHERE name = 'gm_v5_runtime_private_jwk';

  IF v_secret IS NULL OR v_secret = '' THEN
    RAISE EXCEPTION 'V5_RUNTIME_SIGNING_SECRET_NOT_CONFIGURED';
  END IF;

  RETURN v_secret;
END;
$function$;

ALTER FUNCTION public.gm_v5_read_runtime_private_jwk_v1() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_read_runtime_private_jwk_v1() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_read_runtime_private_jwk_v1() TO service_role;

COMMIT;
