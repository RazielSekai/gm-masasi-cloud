import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

const here = dirname(fileURLToPath(import.meta.url));
const read = (name) => readFileSync(join(here, name), 'utf8');
const migration = read('02_stage2_legacy_snapshot_cutover.sql');
const verify = read('04_verify_stage2_cutover.sql');
const canary = read('03_stage2_acceptance_canary.sql');

test('legacy RPC keeps exact signature and delegates to the safe player projection', () => {
  assert.match(migration, /CREATE\s+OR\s+REPLACE\s+FUNCTION\s+public\.dnd_get_snapshot\s*\(\s*p_room_code\s+text\s*,\s*p_invite_key\s+text\s*\)/i);
  assert.match(migration, /SECURITY\s+INVOKER/i);
  assert.match(migration, /public\.dnd_get_player_snapshot_v1\s*\(\s*p_room_code\s*,\s*p_invite_key\s*\)/i);
  assert.doesNotMatch(migration, /SECURITY\s+DEFINER/i);
});

test('wrapper removes PUBLIC execute and grants only the client roles used by the app', () => {
  assert.match(migration, /REVOKE\s+ALL\s+ON\s+FUNCTION\s+public\.dnd_get_snapshot\s*\(text,\s*text\)\s+FROM\s+PUBLIC,\s*anon,\s*authenticated/i);
  assert.match(migration, /GRANT\s+EXECUTE\s+ON\s+FUNCTION\s+public\.dnd_get_snapshot\s*\(text,\s*text\)\s+TO\s+anon,\s*authenticated/i);
});

test('read-only verifier checks privileges and response shape without writes', () => {
  assert.match(verify, /NOT\s+p\.prosecdef/i);
  assert.match(verify, /grantee\s*=\s*0/i);
  assert.match(verify, /has_function_privilege\('anon'/i);
  assert.match(verify, /has_function_privilege\('authenticated'/i);
  assert.match(verify, /public\.dnd_get_snapshot\(v_room_code,\s*v_invite_key\)/i);
  assert.match(verify, /public\.dnd_get_player_snapshot_v1\(v_room_code,\s*v_invite_key\)/i);
  assert.match(verify, /room,gm_memory/i);
  assert.match(verify, /room,public_state/i);
  assert.doesNotMatch(verify, /\b(INSERT|UPDATE|DELETE|TRUNCATE)\s+INTO?\b/i);
});

test('acceptance canary is isolated to BDFC71 and ends with transaction rollback', () => {
  assert.match(canary, /v_code\s+constant\s+text\s*:=\s*'BDFC71'/i);
  assert.match(canary, /coalesce\(v_room\.gm_memory,\s*'\{\}'::jsonb\)\s*<>\s*'\{\}'::jsonb/i);
  assert.match(canary, /S01_STAGE2_TEST_OK\s*-\s*FULL ROLLBACK/i);
  assert.match(canary, /raise\s+exception\s+'S01_STAGE2_TEST_OK/i);
  assert.doesNotMatch(canary, /330776|3665A5/i);
});
