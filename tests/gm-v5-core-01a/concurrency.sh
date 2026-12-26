#!/usr/bin/env bash
set -euo pipefail

room_id="10000000-0000-4000-8000-000000000012"
psql -X -v ON_ERROR_STOP=1 -c "INSERT INTO public.dnd_rooms(id,room_code,invite_key,gm_key,room_name) VALUES ('$room_id','GME2E12','fixture-invite-12','fixture-gm-12','V5 concurrency room');"
psql -X -v ON_ERROR_STOP=1 -c "INSERT INTO public.dnd_players(room_id,display_name,role) VALUES ('$room_id','V5 Concurrency Player','player');"
world_id="$(psql -X -Atqc "SELECT gm_runtime.ensure_room_scope_v1('$room_id')->>'world_id';")"
campaign_id="$(psql -X -Atqc "SELECT gm_runtime.ensure_room_scope_v1('$room_id')->>'campaign_id';")"

out_a="$(mktemp)"
out_b="$(mktemp)"
trap 'rm -f "$out_a" "$out_b"' EXIT

psql -X -v ON_ERROR_STOP=1 -Atqc "SELECT gm_combat.create_encounter_v1(
  '$room_id','$world_id','$campaign_id','70000000-0000-4000-8000-000000000001',
  '72000000-0000-4000-8000-000000000021','71000000-0000-4000-8000-000000000021',
  '73000000-0000-4000-8000-000000000021','v5-concurrent-create-21','sha256:' || repeat('4',64),NULL,ARRAY[]::text[]
);" >"$out_a" 2>&1 &
pid_a=$!

psql -X -v ON_ERROR_STOP=1 -Atqc "SELECT gm_combat.create_encounter_v1(
  '$room_id','$world_id','$campaign_id','70000000-0000-4000-8000-000000000001',
  '72000000-0000-4000-8000-000000000022','71000000-0000-4000-8000-000000000022',
  '73000000-0000-4000-8000-000000000022','v5-concurrent-create-22','sha256:' || repeat('5',64),NULL,ARRAY[]::text[]
);" >"$out_b" 2>&1 &
pid_b=$!

wait "$pid_a"
wait "$pid_b"

committed="$(grep -h -o '"status": "committed"' "$out_a" "$out_b" | wc -l | tr -d ' ')"
conflict="$(grep -h -o '"status": "conflict"' "$out_a" "$out_b" | wc -l | tr -d ' ')"
encounters="$(psql -X -Atqc "SELECT count(*) FROM gm_combat.encounters WHERE room_id='$room_id' AND status IN ('collecting_initiative','active','paused');")"

test "$committed" = "1"
test "$conflict" = "1"
test "$encounters" = "1"
echo "CORE-01A concurrency: PASS (one committed, one conflict, one active encounter)"
