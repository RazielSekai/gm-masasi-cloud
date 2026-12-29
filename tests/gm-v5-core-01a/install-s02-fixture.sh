#!/usr/bin/env bash
set -euo pipefail

: "\${PGDATABASE:?Set PGDATABASE to a disposable PostgreSQL 17 database}"

bash tests/gm-v5-core-01a/install-v4-fixture.sh

# Supabase Auth table stub for this disposable database only.
psql -v ON_ERROR_STOP=1 -X <<'SQL'
CREATE SCHEMA IF NOT EXISTS auth;
CREATE TABLE IF NOT EXISTS auth.users (
  id uuid PRIMARY KEY
);
SQL

# Apply the same S-02 identity, approval-receipt, visibility and GM roll pipeline
# used by the canonical app, against the disposable V4 contract fixture.
psql -v ON_ERROR_STOP=1 -X -f supabase/migrations/20261223015000_s01_snapshot_compat_for_s02.sql
psql -v ON_ERROR_STOP=1 -X -f supabase/migrations/20261223015001_s02_identity.sql
psql -v ON_ERROR_STOP=1 -X -f supabase/migrations/20261223015002_s01_character_library_0860.sql
psql -v ON_ERROR_STOP=1 -X -f supabase/migrations/20261223015003_s02_approval_receipts.sql
psql -v ON_ERROR_STOP=1 -X -f supabase/migrations/20261223015004_s02_player_visibility_v1.sql
psql -v ON_ERROR_STOP=1 -X -f supabase/migrations/20261225090000_s02_multi_player_gm_roll_requests_v1.sql
psql -v ON_ERROR_STOP=1 -X -f supabase/migrations/20261225091500_s02_roll_request_log_format_fix_v1.sql
psql -v ON_ERROR_STOP=1 -X -f supabase/migrations/20261226233216_s02_character_approval_runtime_state_v1.sql
psql -v ON_ERROR_STOP=1 -X -f supabase/migrations/20261227054759_s02_roll_request_format_placeholders_v2.sql
psql -v ON_ERROR_STOP=1 -X -f supabase/migrations/20261227070000_s02_core_rolls_after_loadout_change_v1.sql
psql -v ON_ERROR_STOP=1 -X -f supabase/migrations/20261228010000_equipment_armor_roll_rules_v1.sql
psql -v ON_ERROR_STOP=1 -X -f supabase/migrations/20261228135838_s02_ammunition_property_v1.sql
psql -v ON_ERROR_STOP=1 -X -f supabase/migrations/20261228110000_v5_consume_weapon_ammunition_v1.sql

# S-02's permission-tightening migration revokes unlisted legacy RPC grants.
# Reinstall the explicit V4 room-scoped Runtime roster RPC after it.
psql -v ON_ERROR_STOP=1 -X -f supabase/migrations/20261223010000_gm_v4_orchestrator_roster.sql

# Server-only S-02 receipt read contract consumed by V5 Combat Owner.
psql -v ON_ERROR_STOP=1 -X -f supabase/migrations/20261226015000_s02_gm_initiative_receipt_read_v1.sql
psql -v ON_ERROR_STOP=1 -X -f supabase/migrations/20261227071610_gm_s02_pending_roll_outcomes_v1.sql
psql -v ON_ERROR_STOP=1 -X -f supabase/migrations/20261228012000_s02_initiative_disadvantage_receipt_read_v1.sql
psql -v ON_ERROR_STOP=1 -X -f supabase/migrations/20261228200000_s02_character_progression_save_v1.sql
psql -v ON_ERROR_STOP=1 -X -f supabase/migrations/20261229120000_s02_character_hp_hitdice_projection_v1.sql

echo "Installed V4 + canonical S-02 initiative receipt pipeline in \${PGDATABASE}"
