-- GM Masası V5 — private Runtime/Combat owner table defense-in-depth.
-- All tables remain owner-only. Edge functions call public SECURITY DEFINER RPCs;
-- the function owner (postgres) retains access because FORCE ROW LEVEL SECURITY
-- is intentionally not enabled. Do not add client-facing policies here.
BEGIN;

DO $preflight$
DECLARE
  v_missing text[];
BEGIN
  SELECT array_agg(required.table_name)
    INTO v_missing
    FROM (VALUES
      ('gm_runtime','room_scopes'),
      ('gm_runtime','operations'),
      ('gm_runtime','outbox_delivery_ledger'),
      ('gm_combat','encounters'),
      ('gm_combat','owner_command_receipts'),
      ('gm_combat','domain_events'),
      ('gm_combat','transactional_outbox'),
      ('gm_combat','trusted_runtime_keys'),
      ('gm_combat','npc_combat_profiles'),
      ('gm_combat','npc_initiative_receipts')
    ) AS required(schema_name,table_name)
   WHERE to_regclass(format('%I.%I',required.schema_name,required.table_name)) IS NULL;

  IF v_missing IS NOT NULL THEN
    RAISE EXCEPTION 'V5_PRIVATE_OWNER_RLS_TABLES_MISSING: %', array_to_string(v_missing, ', ');
  END IF;

  IF EXISTS (
    SELECT 1
      FROM pg_proc p
      JOIN pg_namespace n ON n.oid=p.pronamespace
     WHERE n.nspname IN ('gm_runtime','gm_combat')
       AND (NOT p.prosecdef OR p.proowner <> (SELECT oid FROM pg_roles WHERE rolname='postgres'))
  ) THEN
    RAISE EXCEPTION 'V5_PRIVATE_OWNER_RLS_REQUIRES_POSTGRES_SECURITY_DEFINER_ROUTINES';
  END IF;

  IF EXISTS (
    SELECT 1
      FROM pg_class c
      JOIN pg_namespace n ON n.oid=c.relnamespace
     WHERE n.nspname IN ('gm_runtime','gm_combat')
       AND c.relkind='r'
       AND c.relowner <> (SELECT oid FROM pg_roles WHERE rolname='postgres')
  ) THEN
    RAISE EXCEPTION 'V5_PRIVATE_OWNER_RLS_TABLE_OWNER_MISMATCH';
  END IF;
END;
$preflight$;

REVOKE ALL ON SCHEMA gm_runtime, gm_combat FROM PUBLIC, anon, authenticated;
GRANT USAGE ON SCHEMA gm_runtime, gm_combat TO service_role;

REVOKE ALL ON ALL TABLES IN SCHEMA gm_runtime, gm_combat
  FROM PUBLIC, anon, authenticated, service_role;

DO $enable_rls$
DECLARE
  v_table record;
BEGIN
  FOR v_table IN
    SELECT n.nspname AS schema_name, c.relname AS table_name
      FROM pg_class c
      JOIN pg_namespace n ON n.oid=c.relnamespace
     WHERE n.nspname IN ('gm_runtime','gm_combat')
       AND c.relkind='r'
     ORDER BY n.nspname,c.relname
  LOOP
    EXECUTE format('ALTER TABLE %I.%I ENABLE ROW LEVEL SECURITY',
      v_table.schema_name,v_table.table_name);
  END LOOP;
END;
$enable_rls$;

-- No policies are added. Direct client access stays denied. Owner RPCs use
-- SECURITY DEFINER functions owned by postgres; FORCE RLS is not set.
COMMIT;
