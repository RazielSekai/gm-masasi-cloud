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
psql -v ON_ERROR_STOP=1 -X -f supabase/migrations/20261224010000_npc_personality_context_v1.sql
psql -v ON_ERROR_STOP=1 -X -f tests/gm-update-v4-postgres/source/A16_34_7_memory_shadow.sql
psql -v ON_ERROR_STOP=1 -X -f supabase/migrations/20261225110000_gm_narrative_inventory_batch_isolation_v1.sql
psql -v ON_ERROR_STOP=1 -X -f tests/gm-update-v4-postgres/fixture_seed.sql

echo "Installed frozen V4 fixture and synthetic seed in ${PGDATABASE}"
