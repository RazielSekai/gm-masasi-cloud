#!/usr/bin/env bash
set -euo pipefail

room_id="10000000-0000-4000-8000-000000000102"
v4_receipt_id="30000000-0000-4000-8000-000000000102"

psql -X -v ON_ERROR_STOP=1 <<SQL
INSERT INTO public.dnd_rooms(id,room_code,world_state,turn_no,gm_memory)
VALUES ('$room_id','R102','',8,'{"revision":1,"quests":[],"clues":[],"decisions":[],"open_threads":[]}'::jsonb);
INSERT INTO public.dnd_gm_update_v4_receipts(room_id,request_id,accepted_turn_no,mechanical_payload)
VALUES ('$room_id','$v4_receipt_id',7,'{"turn":7,"base_revision":0}'::jsonb);
SELECT public.gm_adventure_initialize_cursor_v1(
  '$room_id','concurrency-contract','1.0.0','node:start'
);
SQL

out_a="$(mktemp)"
out_b="$(mktemp)"
trap 'rm -f "$out_a" "$out_b"' EXIT

commit_a="20000000-0000-4000-8000-000000000201"
commit_b="20000000-0000-4000-8000-000000000202"

make_plan() {
  local commit_id="$1"
  cat <<SQL
jsonb_build_object(
  'protocol','GM_ADVENTURE_TRANSITION_COMMIT_V1',
  'schema_version',1,
  'commit_id','$commit_id',
  'room_id','$room_id',
  'package_id','concurrency-contract',
  'package_version','1.0.0',
  'transition_id','transition:advance',
  'from_node_id','node:start',
  'to_node_id','node:next',
  'evidence_turn_no',7,
  'evidence_operation_ids',jsonb_build_array(71),
  'satisfied_requirement_ids',jsonb_build_array('req:proof'),
  'matched_canonical_refs',jsonb_build_array('clue:token'),
  'v4_receipt_id','$v4_receipt_id',
  'expected_room_turn_no',8,
  'expected_memory_revision',1,
  'expected_cursor_revision',0,
  'next_cursor_revision',1,
  'expected_active_node_id','node:start',
  'next_active_node_id','node:next'
)
SQL
}

plan_a="$(make_plan "$commit_a")"
plan_b="$(make_plan "$commit_b")"

psql -X -v ON_ERROR_STOP=1 -Atqc \
  "SELECT public.gm_adventure_commit_transition_v1('$room_id',$plan_a);" >"$out_a" 2>&1 &
pid_a=$!

psql -X -v ON_ERROR_STOP=1 -Atqc \
  "SELECT public.gm_adventure_commit_transition_v1('$room_id',$plan_b);" >"$out_b" 2>&1 &
pid_b=$!

wait "$pid_a"
wait "$pid_b"

committed="$(grep -h -o '"status": "committed"' "$out_a" "$out_b" | wc -l | tr -d ' ')"
conflict="$(grep -h -o '"status": "conflict"' "$out_a" "$out_b" | wc -l | tr -d ' ')"
cursor_revision="$(psql -X -Atqc "SELECT revision FROM gm_adventure.cursors WHERE room_id='$room_id';")"
receipt_count="$(psql -X -Atqc "SELECT count(*) FROM gm_adventure.transition_receipts WHERE room_id='$room_id';")"

test "$committed" = "1"
test "$conflict" = "1"
test "$cursor_revision" = "1"
test "$receipt_count" = "1"

echo "Adventure transition concurrency: PASS (one committed, one conflict, one receipt)"
