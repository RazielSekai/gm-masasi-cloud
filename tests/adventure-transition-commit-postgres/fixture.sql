-- Focused disposable fixture for the Adventure Transition Commit V1 SQL contract.
-- This creates only the minimum V4-compatible tables needed by this test suite.
DO $roles$
BEGIN
  CREATE ROLE anon NOLOGIN;
EXCEPTION WHEN duplicate_object THEN NULL;
END;
$roles$;
DO $roles$
BEGIN
  CREATE ROLE authenticated NOLOGIN;
EXCEPTION WHEN duplicate_object THEN NULL;
END;
$roles$;
DO $roles$
BEGIN
  CREATE ROLE service_role NOLOGIN BYPASSRLS;
EXCEPTION WHEN duplicate_object THEN NULL;
END;
$roles$;

CREATE SCHEMA IF NOT EXISTS auth;
CREATE OR REPLACE FUNCTION auth.role()
RETURNS text
LANGUAGE sql
STABLE
AS $function$
  SELECT coalesce(
    nullif(current_setting('request.jwt.claim.role',true),''),
    nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'role'
  );
$function$;
GRANT USAGE ON SCHEMA auth TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION auth.role() TO anon, authenticated, service_role;

CREATE TABLE public.dnd_rooms (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_code text NOT NULL,
  gm_key text NOT NULL DEFAULT 'disposable-gm-key',
  room_name text NOT NULL DEFAULT 'Disposable room',
  world_state text NOT NULL DEFAULT '',
  turn_no integer NOT NULL DEFAULT 1,
  gm_memory jsonb NOT NULL DEFAULT '{}'::jsonb
);

CREATE TABLE public.dnd_players (
  id uuid PRIMARY KEY,
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  role text NOT NULL
);

CREATE TABLE public.dnd_messages (
  id bigint PRIMARY KEY,
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  turn_no integer NOT NULL,
  player_id uuid,
  kind text NOT NULL,
  content text NOT NULL DEFAULT ''
);

CREATE TABLE public.narrative_receipts (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  accepted_turn_no integer NOT NULL,
  status text NOT NULL DEFAULT 'applied',
  PRIMARY KEY(room_id,request_id)
);

CREATE TABLE public.dnd_memory_shadow_runs (
  id uuid PRIMARY KEY,
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  turn_no integer NOT NULL,
  status text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.dnd_memory_evidence_events (
  id uuid PRIMARY KEY,
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  shadow_run_id uuid NOT NULL REFERENCES public.dnd_memory_shadow_runs(id) ON DELETE CASCADE,
  event_index integer NOT NULL,
  operation_id integer NOT NULL,
  event_kind text NOT NULL,
  collection_name text NOT NULL,
  subject_key text NOT NULL,
  change_type text NOT NULL,
  label text NOT NULL DEFAULT '',
  claim text NOT NULL,
  basis text NOT NULL,
  proof_status text NOT NULL,
  evidence_message_ids bigint[] NOT NULL DEFAULT ARRAY[]::bigint[],
  inventory_event_seqs bigint[] NOT NULL DEFAULT ARRAY[]::bigint[],
  evidence_snapshot jsonb NOT NULL DEFAULT '{}'::jsonb
);

CREATE SCHEMA gm_s02;
CREATE TABLE gm_s02.roll_requests (
  room_id uuid NOT NULL,
  member_id uuid NOT NULL,
  gm_message_id bigint NOT NULL,
  request_kind text NOT NULL,
  marker_index integer NOT NULL,
  permit_id uuid NOT NULL PRIMARY KEY,
  rpc_result jsonb NOT NULL
);
CREATE TABLE gm_s02.receipts (
  id uuid PRIMARY KEY,
  permit_id uuid NOT NULL REFERENCES gm_s02.roll_requests(permit_id),
  room_id uuid NOT NULL,
  member_id uuid NOT NULL,
  turn_no integer NOT NULL,
  result jsonb NOT NULL,
  expires_at timestamptz,
  consumed_at timestamptz
);

CREATE TABLE IF NOT EXISTS public.dnd_inventory_op_receipts (
  room_id uuid NOT NULL,
  player_id uuid NOT NULL,
  op_id text NOT NULL,
  action text NOT NULL CHECK (action IN ('add','remove')),
  item_id text NOT NULL,
  quantity integer NOT NULL CHECK (quantity BETWEEN 1 AND 99),
  request_id uuid NOT NULL,
  PRIMARY KEY (room_id,op_id)
);

CREATE TABLE IF NOT EXISTS public.dnd_currency_ledger (
  room_id uuid NOT NULL,
  player_id uuid NOT NULL,
  counterparty_player_id uuid,
  op_id text NOT NULL,
  request_id uuid NOT NULL,
  action text NOT NULL CHECK (action IN ('credit','debit','transfer')),
  reason_code text NOT NULL,
  coins jsonb NOT NULL,
  bundle_id uuid,
  source_ref text,
  note text,
  PRIMARY KEY (room_id,op_id)
);

CREATE TABLE public.dnd_gm_update_v4_receipts (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  accepted_turn_no integer NOT NULL,
  mechanical_payload jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(room_id,request_id)
);
