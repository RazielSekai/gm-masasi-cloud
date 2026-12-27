-- Normalize V5 service-role guards to Supabase's compatibility helper.
-- auth.role() reads both the legacy dotted GUC and request.jwt.claims JSON.
-- This preserves the service_role-only boundary while supporting current PostgREST.

BEGIN;

DO $migration$
DECLARE
  v_function record;
  v_definition text;
  v_updated integer := 0;
BEGIN
  FOR v_function IN
    SELECT p.oid
      FROM pg_proc p
      JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE p.prokind = 'f'
       AND n.nspname IN ('gm_runtime', 'gm_combat', 'public')
       AND pg_get_functiondef(p.oid) ILIKE '%current_setting(''request.jwt.claim.role'', true)%'
  LOOP
    v_definition := pg_get_functiondef(v_function.oid);
    v_definition := replace(
      v_definition,
      'current_setting(''request.jwt.claim.role'', true)',
      'auth.role()'
    );
    EXECUTE v_definition;
    v_updated := v_updated + 1;
  END LOOP;

  RAISE NOTICE 'Updated % service-role guarded functions to auth.role()', v_updated;
END;
$migration$;

NOTIFY pgrst, 'reload schema';
COMMIT;
