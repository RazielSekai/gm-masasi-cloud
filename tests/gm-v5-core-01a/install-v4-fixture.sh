#!/usr/bin/env bash
set -euo pipefail

: "${PGDATABASE:?Set PGDATABASE to a disposable PostgreSQL 17 database}"

psql -v ON_ERROR_STOP=1 -X -f tests/gm-update-v4-postgres/source/gm_masasi_schema.sql
psql -v ON_ERROR_STOP=1 -X -f tests/gm-update-v4-postgres/source/08_3_P0.sql
psql -v ON_ERROR_STOP=1 -X -f tests/gm-update-v4-postgres/source/08_4_level_progression.sql
psql -v ON_ERROR_STOP=1 -X -f tests/gm-update-v4-postgres/source/08_4_2_warlock_lock.sql
psql -v ON_ERROR_STOP=1 -X -f tests/gm-update-v4-postgres/source/A16_inventory_v3.sql
psql -v ON_ERROR_STOP=1 -X -f tests/gm-update-v4-postgres/source/gm_update_v4_core.sql
psql -v ON_ERROR_STOP=1 -X -f supabase/migrations/20261224011000_npc_personality_write_guard_v1.sql
psql -v ON_ERROR_STOP=1 -X -f tests/gm-update-v4-postgres/source/A16_32_narrative_wrapper.sql
psql -v ON_ERROR_STOP=1 -X -f supabase/migrations/20261222200000_gm_context_readonly_v1.sql
psql -v ON_ERROR_STOP=1 -X -f supabase/migrations/20261223013000_gm_memory_read_compat_v1.sql
psql -v ON_ERROR_STOP=1 -X -f supabase/migrations/20261224010000_npc_personality_context_v1.sql
psql -v ON_ERROR_STOP=1 -X -f tests/gm-update-v4-postgres/source/A16_34_7_memory_shadow.sql
psql -v ON_ERROR_STOP=1 -X -f supabase/migrations/20261226193733_gm_narrative_inventory_batch_isolation_v1.sql

# Minimal Supabase Auth claim adapters for the disposable fixture only.
psql -v ON_ERROR_STOP=1 -X <<'SQL'
CREATE SCHEMA IF NOT EXISTS auth;
CREATE OR REPLACE FUNCTION auth.uid()
RETURNS uuid LANGUAGE sql STABLE
AS $function$
  SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid;
$function$;
CREATE OR REPLACE FUNCTION auth.jwt()
RETURNS jsonb LANGUAGE sql STABLE
AS $function$
  SELECT coalesce(
    nullif(current_setting('request.jwt.claims', true), '')::jsonb,
    '{"role":"service_role","is_anonymous":false}'::jsonb
  );
$function$;
CREATE OR REPLACE FUNCTION auth.role()
RETURNS text LANGUAGE sql STABLE
AS $function$
  SELECT coalesce(
    nullif(current_setting('request.jwt.claim.role', true), ''),
    nullif(current_setting('request.jwt.claims', true), '')::jsonb->>'role'
  );
$function$;
GRANT USAGE ON SCHEMA auth TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION auth.uid() TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION auth.jwt() TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION auth.role() TO anon, authenticated, service_role;
SQL

# This V4 room-scoped GM authorization RPC is needed by the V5 Runtime.
psql -v ON_ERROR_STOP=1 -X -f supabase/migrations/20261223010000_gm_v4_orchestrator_roster.sql
psql -v ON_ERROR_STOP=1 -X -f tests/gm-update-v4-postgres/fixture_seed.sql

echo "Installed frozen V4 fixture and synthetic seed in ${PGDATABASE}"
