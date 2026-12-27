-- Catch legacy service-role checks regardless of SQL whitespace formatting.
-- The first compatibility migration handled the spaced form; this one normalizes
-- the compact form as well, preserving the service_role-only check via auth.role().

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
       AND pg_get_functiondef(p.oid) ~ $pattern$current_setting\('request\.jwt\.claim\.role',\s*true\)$pattern$
  LOOP
    v_definition := pg_get_functiondef(v_function.oid);
    v_definition := regexp_replace(
      v_definition,
      $pattern$current_setting\('request\.jwt\.claim\.role',\s*true\)$pattern$,
      'auth.role()',
      'g'
    );
    EXECUTE v_definition;
    v_updated := v_updated + 1;
  END LOOP;

  RAISE NOTICE 'Updated % compact service-role guarded functions to auth.role()', v_updated;
END;
$migration$;

NOTIFY pgrst, 'reload schema';
COMMIT;
