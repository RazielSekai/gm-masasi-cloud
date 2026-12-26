-- Verify V5 private owner table hardening.
-- Run after all V5 CORE-01A migrations and before the normal owner acceptance suite.
DO $test$
DECLARE
  v_bad text[];
  v_count integer;
BEGIN
  SELECT array_agg(format('%I.%I',n.nspname,c.relname))
    INTO v_bad
    FROM pg_class c
    JOIN pg_namespace n ON n.oid=c.relnamespace
   WHERE n.nspname IN ('gm_runtime','gm_combat')
     AND c.relkind='r'
     AND NOT c.relrowsecurity;

  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'V5_PRIVATE_OWNER_TABLE_WITHOUT_RLS: %',array_to_string(v_bad,', ');
  END IF;

  SELECT count(*) INTO v_count
    FROM pg_class c
    JOIN pg_namespace n ON n.oid=c.relnamespace
   WHERE n.nspname IN ('gm_runtime','gm_combat')
     AND c.relkind='r';
  IF v_count < 10 THEN
    RAISE EXCEPTION 'V5_PRIVATE_OWNER_TABLE_COUNT_UNEXPECTED: %',v_count;
  END IF;

  IF has_schema_privilege('anon','gm_runtime','USAGE')
     OR has_schema_privilege('authenticated','gm_runtime','USAGE')
     OR has_schema_privilege('anon','gm_combat','USAGE')
     OR has_schema_privilege('authenticated','gm_combat','USAGE') THEN
    RAISE EXCEPTION 'V5_PRIVATE_OWNER_SCHEMA_EXPOSED_TO_CLIENT_ROLE';
  END IF;

  IF has_schema_privilege('service_role','gm_runtime','USAGE') IS NOT TRUE
     OR has_schema_privilege('service_role','gm_combat','USAGE') IS NOT TRUE THEN
    RAISE EXCEPTION 'V5_OWNER_SERVICE_ROLE_SCHEMA_USAGE_MISSING';
  END IF;

  IF has_table_privilege('anon','gm_combat.encounters','SELECT')
     OR has_table_privilege('anon','gm_combat.encounters','INSERT')
     OR has_table_privilege('authenticated','gm_combat.encounters','SELECT')
     OR has_table_privilege('authenticated','gm_combat.encounters','UPDATE')
     OR has_table_privilege('service_role','gm_combat.encounters','SELECT')
     OR has_table_privilege('service_role','gm_combat.encounters','INSERT') THEN
    RAISE EXCEPTION 'V5_PRIVATE_OWNER_DIRECT_TABLE_GRANTS_PRESENT';
  END IF;

  IF EXISTS (
    SELECT 1 FROM pg_policies
     WHERE schemaname IN ('gm_runtime','gm_combat')
  ) THEN
    RAISE EXCEPTION 'V5_PRIVATE_OWNER_CLIENT_POLICY_UNEXPECTED';
  END IF;

  IF EXISTS (
    SELECT 1
      FROM pg_class c
      JOIN pg_namespace n ON n.oid=c.relnamespace
     WHERE n.nspname IN ('gm_runtime','gm_combat')
       AND c.relkind='r'
       AND (c.relowner <> (SELECT oid FROM pg_roles WHERE rolname='postgres')
         OR c.relforcerowsecurity)
  ) THEN
    RAISE EXCEPTION 'V5_PRIVATE_OWNER_SECURITY_DEFINER_BYPASS_CONTRACT_CHANGED';
  END IF;

  IF EXISTS (
    SELECT 1
      FROM pg_proc p
      JOIN pg_namespace n ON n.oid=p.pronamespace
     WHERE n.nspname IN ('gm_runtime','gm_combat')
       AND (NOT p.prosecdef OR p.proowner <> (SELECT oid FROM pg_roles WHERE rolname='postgres'))
  ) THEN
    RAISE EXCEPTION 'V5_PRIVATE_OWNER_ROUTINE_SECURITY_CONTRACT_CHANGED';
  END IF;
END;
$test$;
