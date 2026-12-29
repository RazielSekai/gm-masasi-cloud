-- Adventure Transition Commit V1
-- Branch-only implementation. Apply only after review in a disposable database.
-- The adventure cursor is independent from GM_UPDATE_V4 memory and room turn.
BEGIN;

DO $preflight$
BEGIN
  IF to_regclass('public.dnd_rooms') IS NULL THEN
    RAISE EXCEPTION 'ADVENTURE_COMMIT_REQUIRES_DND_ROOMS';
  END IF;
  IF to_regclass('public.dnd_gm_update_v4_receipts') IS NULL THEN
    RAISE EXCEPTION 'ADVENTURE_COMMIT_REQUIRES_V4_RECEIPTS';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema='public' AND table_name='dnd_rooms' AND column_name='gm_memory'
  ) OR NOT EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema='public' AND table_name='dnd_rooms' AND column_name='turn_no'
  ) THEN
    RAISE EXCEPTION 'ADVENTURE_COMMIT_ROOM_SNAPSHOT_COLUMNS_MISSING';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema='public' AND table_name='dnd_gm_update_v4_receipts' AND column_name='accepted_turn_no'
  ) OR NOT EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema='public' AND table_name='dnd_gm_update_v4_receipts' AND column_name='mechanical_payload'
  ) THEN
    RAISE EXCEPTION 'ADVENTURE_COMMIT_V4_RECEIPT_COLUMNS_MISSING';
  END IF;
  IF to_regprocedure('auth.role()') IS NULL THEN
    RAISE EXCEPTION 'ADVENTURE_COMMIT_AUTH_ROLE_HELPER_MISSING';
  END IF;
  IF to_regclass('public.dnd_messages') IS NULL
     OR to_regclass('public.dnd_players') IS NULL
     OR to_regclass('public.dnd_memory_shadow_runs') IS NULL
     OR to_regclass('public.dnd_memory_evidence_events') IS NULL
     OR to_regclass('public.narrative_receipts') IS NULL
     OR to_regclass('gm_s02.roll_requests') IS NULL
     OR to_regclass('gm_s02.receipts') IS NULL THEN
    RAISE EXCEPTION 'ADVENTURE_CONTEXT_SOURCE_TABLES_MISSING';
  END IF;
END;
$preflight$;

CREATE SCHEMA IF NOT EXISTS gm_adventure;
ALTER SCHEMA gm_adventure OWNER TO postgres;
REVOKE ALL ON SCHEMA gm_adventure FROM PUBLIC, anon, authenticated;
GRANT USAGE ON SCHEMA gm_adventure TO service_role;

CREATE TABLE gm_adventure.cursors (
  room_id uuid PRIMARY KEY REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  protocol text NOT NULL DEFAULT 'GM_ADVENTURE_CURSOR_V1'
    CHECK (protocol='GM_ADVENTURE_CURSOR_V1'),
  schema_version smallint NOT NULL DEFAULT 1 CHECK (schema_version=1),
  package_id text NOT NULL CHECK (package_id ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  package_version text NOT NULL CHECK (package_version ~ '^[0-9]+[.][0-9]+[.][0-9]+([-+][0-9A-Za-z.-]+)?$'),
  active_node_id text NOT NULL CHECK (active_node_id ~ '^node:[a-z0-9]+(-[a-z0-9]+)*$'),
  revision bigint NOT NULL DEFAULT 0 CHECK (revision >= 0 AND revision <= 9007199254740991),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE gm_adventure.transition_receipts (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  commit_id uuid NOT NULL,
  protocol text NOT NULL DEFAULT 'GM_ADVENTURE_TRANSITION_RECEIPT_V1'
    CHECK (protocol='GM_ADVENTURE_TRANSITION_RECEIPT_V1'),
  schema_version smallint NOT NULL DEFAULT 1 CHECK (schema_version=1),
  package_id text NOT NULL,
  package_version text NOT NULL,
  transition_id text NOT NULL,
  from_node_id text NOT NULL,
  to_node_id text NOT NULL,
  evidence_turn_no integer NOT NULL CHECK (evidence_turn_no >= 0),
  expected_cursor_revision bigint NOT NULL CHECK (expected_cursor_revision >= 0),
  committed_revision bigint NOT NULL CHECK (committed_revision = expected_cursor_revision + 1),
  evidence_operation_ids jsonb NOT NULL CHECK (jsonb_typeof(evidence_operation_ids)='array'),
  satisfied_requirement_ids jsonb NOT NULL CHECK (jsonb_typeof(satisfied_requirement_ids)='array'),
  matched_canonical_refs jsonb NOT NULL CHECK (jsonb_typeof(matched_canonical_refs)='array'),
  v4_receipt_id uuid NOT NULL,
  memory_revision integer NOT NULL CHECK (memory_revision > 0),
  intent jsonb NOT NULL CHECK (jsonb_typeof(intent)='object'),
  result jsonb NOT NULL CHECK (jsonb_typeof(result)='object'),
  status text NOT NULL DEFAULT 'applied' CHECK (status='applied'),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(room_id,commit_id),
  CONSTRAINT gm_adventure_receipt_room_revision_unique UNIQUE(room_id,committed_revision)
);

CREATE INDEX gm_adventure_receipts_room_turn_idx
  ON gm_adventure.transition_receipts(room_id,evidence_turn_no DESC);

CREATE TABLE gm_adventure.packages (
  package_id text NOT NULL CHECK (package_id ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  package_version text NOT NULL CHECK (package_version ~ '^[0-9]+[.][0-9]+[.][0-9]+([-+][0-9A-Za-z.-]+)?$'),
  package_payload jsonb NOT NULL CHECK (
    pg_catalog.jsonb_typeof(package_payload)='object'
    AND package_payload->>'protocol'='GM_ADVENTURE_PACKAGE_V1'
    AND package_payload->'schema_version'='1'::jsonb
    AND package_payload->>'package_id'=package_id
    AND package_payload->>'package_version'=package_version
    AND pg_catalog.jsonb_typeof(package_payload->'chapters')='array'
    AND pg_catalog.octet_length(package_payload::text)<=256000
  ),
  registered_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(package_id,package_version)
);

ALTER TABLE gm_adventure.cursors ENABLE ROW LEVEL SECURITY;
ALTER TABLE gm_adventure.transition_receipts ENABLE ROW LEVEL SECURITY;
ALTER TABLE gm_adventure.packages ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON ALL TABLES IN SCHEMA gm_adventure FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA gm_adventure FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION gm_adventure.prevent_receipt_mutation_v1()
RETURNS trigger
LANGUAGE plpgsql
SET search_path=''
AS $trigger$
BEGIN
  -- Parent room deletion is allowed to cascade and remove that room's history.
  IF TG_OP='DELETE' AND pg_catalog.pg_trigger_depth()>1 THEN
    RETURN OLD;
  END IF;
  RAISE EXCEPTION 'GM_ADVENTURE_TRANSITION_RECEIPT_IMMUTABLE';
END;
$trigger$;
ALTER FUNCTION gm_adventure.prevent_receipt_mutation_v1() OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_adventure.prevent_receipt_mutation_v1() FROM PUBLIC, anon, authenticated, service_role;

CREATE TRIGGER gm_adventure_transition_receipts_immutable
BEFORE UPDATE OR DELETE ON gm_adventure.transition_receipts
FOR EACH ROW EXECUTE FUNCTION gm_adventure.prevent_receipt_mutation_v1();

CREATE OR REPLACE FUNCTION gm_adventure.prevent_receipt_truncate_v1()
RETURNS trigger
LANGUAGE plpgsql
SET search_path=''
AS $trigger$
BEGIN
  RAISE EXCEPTION 'GM_ADVENTURE_TRANSITION_RECEIPT_TRUNCATE_FORBIDDEN';
END;
$trigger$;
ALTER FUNCTION gm_adventure.prevent_receipt_truncate_v1() OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_adventure.prevent_receipt_truncate_v1() FROM PUBLIC, anon, authenticated, service_role;

CREATE TRIGGER gm_adventure_transition_receipts_no_truncate
BEFORE TRUNCATE ON gm_adventure.transition_receipts
FOR EACH STATEMENT EXECUTE FUNCTION gm_adventure.prevent_receipt_truncate_v1();

-- Public RPC bridge: service_role only. Tables remain private and have no direct grants.
CREATE OR REPLACE FUNCTION public.gm_adventure_get_cursor_v1(p_room_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  v_cursor gm_adventure.cursors%ROWTYPE;
BEGIN
  IF coalesce(auth.role(),'') IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'GM_ADVENTURE_SERVICE_ROLE_REQUIRED';
  END IF;
  IF p_room_id IS NULL THEN
    RAISE EXCEPTION 'GM_ADVENTURE_ROOM_ID_REQUIRED';
  END IF;

  SELECT * INTO v_cursor
    FROM gm_adventure.cursors
   WHERE room_id=p_room_id;

  IF NOT FOUND THEN
    RETURN pg_catalog.jsonb_build_object('status','not_found','room_id',p_room_id);
  END IF;

  RETURN pg_catalog.jsonb_build_object(
    'status','found',
    'cursor',pg_catalog.jsonb_build_object(
      'protocol',v_cursor.protocol,
      'schema_version',v_cursor.schema_version,
      'room_id',v_cursor.room_id,
      'package_id',v_cursor.package_id,
      'package_version',v_cursor.package_version,
      'active_node_id',v_cursor.active_node_id,
      'revision',v_cursor.revision
    )
  );
END;
$function$;
ALTER FUNCTION public.gm_adventure_get_cursor_v1(uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_adventure_get_cursor_v1(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.gm_adventure_get_cursor_v1(uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.gm_adventure_get_transition_receipt_v1(
  p_room_id uuid,
  p_commit_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  v_receipt gm_adventure.transition_receipts%ROWTYPE;
BEGIN
  IF coalesce(auth.role(),'') IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'GM_ADVENTURE_SERVICE_ROLE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_commit_id IS NULL THEN
    RAISE EXCEPTION 'GM_ADVENTURE_RECEIPT_LOOKUP_KEYS_REQUIRED';
  END IF;

  SELECT * INTO v_receipt
    FROM gm_adventure.transition_receipts
   WHERE room_id=p_room_id AND commit_id=p_commit_id;

  IF NOT FOUND THEN
    RETURN pg_catalog.jsonb_build_object(
      'status','not_found','room_id',p_room_id,'commit_id',p_commit_id
    );
  END IF;

  RETURN pg_catalog.jsonb_build_object(
    'status','found',
    'receipt',v_receipt.result->'receipt'
  );
END;
$function$;
ALTER FUNCTION public.gm_adventure_get_transition_receipt_v1(uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_adventure_get_transition_receipt_v1(uuid,uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.gm_adventure_get_transition_receipt_v1(uuid,uuid) TO service_role;

-- Server-only, read-only evidence and canonical-state projection.
-- The caller supplies only an authenticated room UUID and evidence turn;
-- all source rows are selected from that room by this function.
CREATE OR REPLACE FUNCTION public.gm_adventure_get_transition_context_v1(
  p_room_id uuid,
  p_evidence_turn_no integer DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_evidence_turn_no integer;
  v_memory_revision integer := 0;
  v_player_messages jsonb := '[]'::jsonb;
  v_check_receipts jsonb := '[]'::jsonb;
  v_memory_shadow_runs jsonb := '[]'::jsonb;
  v_gm_update_receipts jsonb := '[]'::jsonb;
  v_inventory_op_receipts jsonb := '[]'::jsonb;
  v_currency_ledger jsonb := '[]'::jsonb;
BEGIN
  IF coalesce(auth.role(),'') IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'GM_ADVENTURE_SERVICE_ROLE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR (p_evidence_turn_no IS NOT NULL AND p_evidence_turn_no<0) THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_CONTEXT_INPUT_INVALID');
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE id=p_room_id;
  IF NOT FOUND THEN
    RETURN pg_catalog.jsonb_build_object('status','not_found','error_code','ADVENTURE_CONTEXT_ROOM_NOT_FOUND');
  END IF;
  v_evidence_turn_no := coalesce(p_evidence_turn_no,v_room.turn_no-1);
  IF v_evidence_turn_no<0 OR v_evidence_turn_no>=v_room.turn_no THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_CONTEXT_EVIDENCE_TURN_NOT_COMMITTED');
  END IF;

  IF coalesce(v_room.gm_memory->>'revision','') ~ '^[0-9]+$' THEN
    v_memory_revision := (v_room.gm_memory->>'revision')::integer;
  END IF;

  SELECT coalesce(pg_catalog.jsonb_agg(q.item ORDER BY q.id),'[]'::jsonb)
    INTO v_player_messages
    FROM (
      SELECT m.id,
        pg_catalog.jsonb_build_object(
          'id',m.id,
          'room_id',m.room_id,
          'turn_no',m.turn_no,
          'player_id',m.player_id,
          'player_role',p.role,
          'kind',m.kind
        ) AS item
      FROM public.dnd_messages m
      JOIN public.dnd_players p
        ON p.id=m.player_id AND p.room_id=m.room_id AND p.role='player'
      WHERE m.room_id=p_room_id
        AND m.turn_no=v_evidence_turn_no
        AND m.kind IN ('action','chat')
        AND m.player_id IS NOT NULL
      ORDER BY m.id
      LIMIT 201
    ) q;

  SELECT coalesce(pg_catalog.jsonb_agg(q.item ORDER BY q.consumed_at DESC),'[]'::jsonb)
    INTO v_check_receipts
    FROM (
      SELECT r.consumed_at,
        pg_catalog.jsonb_build_object(
          'receipt_id',r.id,
          'room_id',r.room_id,
          'player_id',r.member_id,
          'turn_no',r.turn_no,
          'request_kind',rr.request_kind,
          'gm_message_id',rr.gm_message_id,
          'result',pg_catalog.jsonb_build_object(
            'ability',rr.rpc_result #>> '{result,ability}',
            'skill',rr.rpc_result #> '{result,skill}',
            'dc',(rr.rpc_result #>> '{result,dc}')::integer,
            'total',(rr.rpc_result #>> '{result,total}')::integer,
            'success',(rr.rpc_result #>> '{result,total}')::integer >=
                      (rr.rpc_result #>> '{result,dc}')::integer,
            'natural',CASE
              WHEN coalesce(rr.rpc_result #>> '{result,natural}','') ~ '^-?[0-9]+$'
                THEN (rr.rpc_result #>> '{result,natural}')::integer
              ELSE NULL END
          )
        ) AS item
      FROM gm_s02.roll_requests rr
      JOIN gm_s02.receipts r
        ON r.permit_id=rr.permit_id
       AND r.room_id=rr.room_id
       AND r.member_id=rr.member_id
      WHERE rr.room_id=p_room_id
        AND rr.request_kind='check'
        AND r.turn_no=v_evidence_turn_no
        AND r.consumed_at IS NOT NULL
        AND pg_catalog.jsonb_typeof(rr.rpc_result #> '{result}')='object'
        AND coalesce(rr.rpc_result #>> '{result,ability}','') IN ('str','dex','con','int','wis','cha')
        AND coalesce(rr.rpc_result #>> '{result,dc}','') ~ '^[0-9]+$'
        AND coalesce(rr.rpc_result #>> '{result,total}','') ~ '^-?[0-9]+$'
        AND (rr.rpc_result #>> '{result,dc}')::integer BETWEEN 1 AND 30
      ORDER BY r.consumed_at DESC
      LIMIT 201
    ) q;

  SELECT coalesce(pg_catalog.jsonb_agg(q.item ORDER BY q.created_at DESC),'[]'::jsonb)
    INTO v_memory_shadow_runs
    FROM (
      SELECT r.created_at,
        pg_catalog.jsonb_build_object(
          'run_id',r.id,
          'room_id',r.room_id,
          'turn_no',r.turn_no,
          'status',r.status,
          'events',coalesce((
            SELECT pg_catalog.jsonb_agg(e.item ORDER BY e.event_index)
            FROM (
              SELECT ev.event_index,
                pg_catalog.jsonb_build_object(
                  'operation_id',ev.operation_id,
                  'event_kind',ev.event_kind,
                  'collection',ev.collection_name,
                  'subject_key',ev.subject_key,
                  'change_type',ev.change_type,
                  'label',ev.label,
                  'claim',ev.claim,
                  'basis',ev.basis,
                  'proof_status',ev.proof_status,
                  'evidence_message_ids',pg_catalog.to_jsonb(ev.evidence_message_ids),
                  'inventory_event_seqs',pg_catalog.to_jsonb(ev.inventory_event_seqs),
                  'evidence_snapshot',ev.evidence_snapshot
                ) AS item
              FROM public.dnd_memory_evidence_events ev
              WHERE ev.shadow_run_id=r.id
              ORDER BY ev.event_index
            ) e
          ),'[]'::jsonb)
        ) AS item
      FROM public.dnd_memory_shadow_runs r
      WHERE r.room_id=p_room_id
        AND r.turn_no=v_evidence_turn_no
        AND r.status='applied'
      ORDER BY r.created_at DESC
      LIMIT 201
    ) q;

  SELECT coalesce(pg_catalog.jsonb_agg(q.item ORDER BY q.request_id),'[]'::jsonb)
    INTO v_gm_update_receipts
    FROM (
      SELECT r.request_id,
        pg_catalog.jsonb_build_object(
          'request_id',r.request_id,
          'room_id',r.room_id,
          'found',true,
          'replayable',true,
          'mechanical_status','replayed',
          'narrative_status','applied',
          'turn',r.accepted_turn_no,
          'memory_revision',
            CASE
              WHEN coalesce(r.mechanical_payload->>'base_revision','') ~ '^[0-9]+$'
                THEN (r.mechanical_payload->>'base_revision')::integer+1
              ELSE NULL
            END
        ) AS item
      FROM public.dnd_gm_update_v4_receipts r
      JOIN public.narrative_receipts nr
        ON nr.room_id=r.room_id
       AND nr.request_id=r.request_id
       AND nr.accepted_turn_no=r.accepted_turn_no
       AND nr.status='applied'
      WHERE r.room_id=p_room_id
        AND r.accepted_turn_no=v_evidence_turn_no
        AND pg_catalog.jsonb_typeof(r.mechanical_payload)='object'
        AND coalesce(r.mechanical_payload->>'narrative','')<>''
        AND coalesce(r.mechanical_payload->>'base_revision','') ~ '^[0-9]+$'
      ORDER BY r.request_id
      LIMIT 201
    ) q;

  -- Item and currency proofs require the matching accepted V4 request and
  -- the applied narrative receipt for the same committed evidence turn.
  SELECT coalesce(pg_catalog.jsonb_agg(q.item ORDER BY q.request_id,q.op_id),'[]'::jsonb)
    INTO v_inventory_op_receipts
    FROM (
      SELECT r.request_id,r.op_id,
        pg_catalog.jsonb_build_object(
          'request_id',r.request_id,
          'op_id',r.op_id,
          'action',r.action,
          'item_id',r.item_id,
          'quantity',r.quantity
        ) AS item
      FROM public.dnd_inventory_op_receipts r
      JOIN public.dnd_gm_update_v4_receipts vr
        ON vr.room_id=r.room_id AND vr.request_id=r.request_id
      JOIN public.narrative_receipts nr
        ON nr.room_id=vr.room_id
       AND nr.request_id=vr.request_id
       AND nr.accepted_turn_no=vr.accepted_turn_no
       AND nr.status='applied'
      WHERE r.room_id=p_room_id
        AND vr.accepted_turn_no=v_evidence_turn_no
        AND pg_catalog.jsonb_typeof(vr.mechanical_payload)='object'
        AND coalesce(vr.mechanical_payload->>'narrative','')<>''
        AND coalesce(vr.mechanical_payload->>'base_revision','') ~ '^[0-9]+$'
      ORDER BY r.request_id,r.op_id
      LIMIT 201
    ) q;

  SELECT coalesce(pg_catalog.jsonb_agg(q.item ORDER BY q.request_id,q.op_id),'[]'::jsonb)
    INTO v_currency_ledger
    FROM (
      SELECT l.request_id,l.op_id,
        pg_catalog.jsonb_build_object(
          'request_id',l.request_id,
          'op_id',l.op_id,
          'action',l.action,
          'reason_code',l.reason_code,
          'coins',l.coins
        ) AS item
      FROM public.dnd_currency_ledger l
      JOIN public.dnd_gm_update_v4_receipts vr
        ON vr.room_id=l.room_id AND vr.request_id=l.request_id
      JOIN public.narrative_receipts nr
        ON nr.room_id=vr.room_id
       AND nr.request_id=vr.request_id
       AND nr.accepted_turn_no=vr.accepted_turn_no
       AND nr.status='applied'
      WHERE l.room_id=p_room_id
        AND vr.accepted_turn_no=v_evidence_turn_no
        AND pg_catalog.jsonb_typeof(vr.mechanical_payload)='object'
        AND coalesce(vr.mechanical_payload->>'narrative','')<>''
        AND coalesce(vr.mechanical_payload->>'base_revision','') ~ '^[0-9]+$'
      ORDER BY l.request_id,l.op_id
      LIMIT 201
    ) q;

  RETURN pg_catalog.jsonb_build_object(
    'status','found',
    'room_id',p_room_id,
    'evidence_turn_no',v_evidence_turn_no,
    'canonical_snapshot',pg_catalog.jsonb_build_object(
      'room_id',v_room.id,
      'room_code',v_room.room_code,
      'turn_no',v_room.turn_no,
      'memory_revision',v_memory_revision,
      'world_state',v_room.world_state,
      'gm_memory',coalesce(v_room.gm_memory,'{}'::jsonb)
    ),
    'sources',pg_catalog.jsonb_build_object(
      'room_id',p_room_id,
      'player_messages',v_player_messages,
      'check_receipts',v_check_receipts,
      'memory_shadow_runs',v_memory_shadow_runs,
      'gm_update_receipts',v_gm_update_receipts,
      'inventory_op_receipts',v_inventory_op_receipts,
      'currency_ledger',v_currency_ledger
    )
  );
END;
$function$;
ALTER FUNCTION public.gm_adventure_get_transition_context_v1(uuid,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_adventure_get_transition_context_v1(uuid,integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.gm_adventure_get_transition_context_v1(uuid,integer) TO service_role;

CREATE OR REPLACE FUNCTION public.gm_adventure_initialize_cursor_v1(
  p_room_id uuid,
  p_package_id text,
  p_package_version text,
  p_start_node_id text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  v_cursor gm_adventure.cursors%ROWTYPE;
BEGIN
  IF coalesce(auth.role(),'') IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'GM_ADVENTURE_SERVICE_ROLE_REQUIRED';
  END IF;
  IF p_room_id IS NULL
     OR p_package_id IS NULL OR p_package_id !~ '^[a-z0-9]+(-[a-z0-9]+)*$'
     OR p_package_version IS NULL OR p_package_version !~ '^[0-9]+[.][0-9]+[.][0-9]+([-+][0-9A-Za-z.-]+)?$'
     OR p_start_node_id IS NULL OR p_start_node_id !~ '^node:[a-z0-9]+(-[a-z0-9]+)*$' THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_CURSOR_INIT_INPUT_INVALID');
  END IF;

  PERFORM 1 FROM public.dnd_rooms WHERE id=p_room_id FOR UPDATE;
  IF NOT FOUND THEN
    RETURN pg_catalog.jsonb_build_object('status','not_found','room_id',p_room_id);
  END IF;

  INSERT INTO gm_adventure.cursors(room_id,package_id,package_version,active_node_id,revision)
  VALUES(p_room_id,p_package_id,p_package_version,p_start_node_id,0)
  ON CONFLICT(room_id) DO NOTHING;

  SELECT * INTO v_cursor
    FROM gm_adventure.cursors
   WHERE room_id=p_room_id
   FOR UPDATE;

  IF v_cursor.package_id IS DISTINCT FROM p_package_id
     OR v_cursor.package_version IS DISTINCT FROM p_package_version THEN
    RETURN pg_catalog.jsonb_build_object(
      'status','conflict','error_code','ADVENTURE_CURSOR_ALREADY_BOUND_TO_ANOTHER_PACKAGE',
      'cursor',pg_catalog.jsonb_build_object(
        'protocol',v_cursor.protocol,'schema_version',v_cursor.schema_version,
        'room_id',v_cursor.room_id,'package_id',v_cursor.package_id,
        'package_version',v_cursor.package_version,'active_node_id',v_cursor.active_node_id,
        'revision',v_cursor.revision
      )
    );
  END IF;

  RETURN pg_catalog.jsonb_build_object(
    'status',CASE WHEN v_cursor.revision=0 AND v_cursor.active_node_id=p_start_node_id THEN 'created_or_existing' ELSE 'existing' END,
    'cursor',pg_catalog.jsonb_build_object(
      'protocol',v_cursor.protocol,'schema_version',v_cursor.schema_version,
      'room_id',v_cursor.room_id,'package_id',v_cursor.package_id,
      'package_version',v_cursor.package_version,'active_node_id',v_cursor.active_node_id,
      'revision',v_cursor.revision
    )
  );
END;
$function$;
ALTER FUNCTION public.gm_adventure_initialize_cursor_v1(uuid,text,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_adventure_initialize_cursor_v1(uuid,text,text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.gm_adventure_initialize_cursor_v1(uuid,text,text,text) TO service_role;

CREATE OR REPLACE FUNCTION public.gm_adventure_commit_transition_v1(
  p_expected_room_id uuid,
  p_plan jsonb
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  v_keys text[] := ARRAY[
    'protocol','schema_version','commit_id','room_id','package_id','package_version',
    'transition_id','from_node_id','to_node_id','evidence_turn_no',
    'evidence_operation_ids','satisfied_requirement_ids','matched_canonical_refs',
    'v4_receipt_id','expected_room_turn_no','expected_memory_revision',
    'expected_cursor_revision','next_cursor_revision','expected_active_node_id','next_active_node_id'
  ];
  v_room public.dnd_rooms%ROWTYPE;
  v_cursor gm_adventure.cursors%ROWTYPE;
  v_existing gm_adventure.transition_receipts%ROWTYPE;
  v_commit_id uuid;
  v_plan_room_id uuid;
  v_v4_receipt_id uuid;
  v_expected_turn integer;
  v_memory_revision integer;
  v_base_revision integer;
  v_evidence_turn integer;
  v_expected_cursor_revision bigint;
  v_next_cursor_revision bigint;
  v_operation_count integer;
  v_requirement_count integer;
  v_ref_count integer;
  v_intent jsonb;
  v_receipt jsonb;
  v_result jsonb;
  v_affected integer;
BEGIN
  IF coalesce(auth.role(),'') IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'GM_ADVENTURE_SERVICE_ROLE_REQUIRED';
  END IF;

  IF p_expected_room_id IS NULL OR pg_catalog.jsonb_typeof(p_plan) IS DISTINCT FROM 'object' THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_COMMIT_PLAN_INVALID');
  END IF;
  IF (SELECT pg_catalog.count(*) FROM pg_catalog.jsonb_object_keys(p_plan)) <> pg_catalog.cardinality(v_keys)
     OR EXISTS (SELECT 1 FROM pg_catalog.unnest(v_keys) k(key) WHERE NOT (p_plan ? k.key))
     OR EXISTS (SELECT 1 FROM pg_catalog.jsonb_object_keys(p_plan) k(key) WHERE NOT (k.key = ANY(v_keys))) THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_COMMIT_PLAN_KEYS_INVALID');
  END IF;

  IF pg_catalog.jsonb_typeof(p_plan->'protocol') IS DISTINCT FROM 'string'
     OR p_plan->>'protocol' IS DISTINCT FROM 'GM_ADVENTURE_TRANSITION_COMMIT_V1'
     OR p_plan->'schema_version' IS DISTINCT FROM '1'::jsonb
     OR pg_catalog.jsonb_typeof(p_plan->'room_id') IS DISTINCT FROM 'string'
     OR p_plan->>'room_id' IS DISTINCT FROM p_expected_room_id::text
     OR pg_catalog.jsonb_typeof(p_plan->'package_id') IS DISTINCT FROM 'string'
     OR coalesce(p_plan->>'package_id','') !~ '^[a-z0-9]+(-[a-z0-9]+)*$'
     OR pg_catalog.jsonb_typeof(p_plan->'package_version') IS DISTINCT FROM 'string'
     OR coalesce(p_plan->>'package_version','') !~ '^[0-9]+[.][0-9]+[.][0-9]+([-+][0-9A-Za-z.-]+)?$'
     OR pg_catalog.jsonb_typeof(p_plan->'transition_id') IS DISTINCT FROM 'string'
     OR coalesce(p_plan->>'transition_id','') !~ '^transition:[a-z0-9]+(-[a-z0-9]+)*$'
     OR pg_catalog.jsonb_typeof(p_plan->'from_node_id') IS DISTINCT FROM 'string'
     OR coalesce(p_plan->>'from_node_id','') !~ '^node:[a-z0-9]+(-[a-z0-9]+)*$'
     OR pg_catalog.jsonb_typeof(p_plan->'to_node_id') IS DISTINCT FROM 'string'
     OR coalesce(p_plan->>'to_node_id','') !~ '^node:[a-z0-9]+(-[a-z0-9]+)*$'
     OR pg_catalog.jsonb_typeof(p_plan->'expected_active_node_id') IS DISTINCT FROM 'string'
     OR p_plan->>'expected_active_node_id' IS DISTINCT FROM p_plan->>'from_node_id'
     OR pg_catalog.jsonb_typeof(p_plan->'next_active_node_id') IS DISTINCT FROM 'string'
     OR p_plan->>'next_active_node_id' IS DISTINCT FROM p_plan->>'to_node_id' THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_COMMIT_PLAN_IDENTITY_INVALID');
  END IF;

  IF coalesce(p_plan->>'commit_id','') !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$'
     OR coalesce(p_plan->>'v4_receipt_id','') !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$'
     OR pg_catalog.jsonb_typeof(p_plan->'evidence_turn_no') IS DISTINCT FROM 'number'
     OR pg_catalog.jsonb_typeof(p_plan->'expected_room_turn_no') IS DISTINCT FROM 'number'
     OR pg_catalog.jsonb_typeof(p_plan->'expected_memory_revision') IS DISTINCT FROM 'number'
     OR pg_catalog.jsonb_typeof(p_plan->'expected_cursor_revision') IS DISTINCT FROM 'number'
     OR pg_catalog.jsonb_typeof(p_plan->'next_cursor_revision') IS DISTINCT FROM 'number'
     OR coalesce(p_plan->>'evidence_turn_no','') !~ '^[0-9]+$'
     OR coalesce(p_plan->>'expected_room_turn_no','') !~ '^[0-9]+$'
     OR coalesce(p_plan->>'expected_memory_revision','') !~ '^[0-9]+$'
     OR coalesce(p_plan->>'expected_cursor_revision','') !~ '^[0-9]+$'
     OR coalesce(p_plan->>'next_cursor_revision','') !~ '^[0-9]+$'
     OR p_plan->'evidence_operation_ids' IS NULL
     OR pg_catalog.jsonb_typeof(p_plan->'evidence_operation_ids') IS DISTINCT FROM 'array'
     OR p_plan->'satisfied_requirement_ids' IS NULL
     OR pg_catalog.jsonb_typeof(p_plan->'satisfied_requirement_ids') IS DISTINCT FROM 'array'
     OR p_plan->'matched_canonical_refs' IS NULL
     OR pg_catalog.jsonb_typeof(p_plan->'matched_canonical_refs') IS DISTINCT FROM 'array' THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_COMMIT_PLAN_FIELDS_INVALID');
  END IF;

  BEGIN
    v_commit_id := (p_plan->>'commit_id')::uuid;
    v_plan_room_id := (p_plan->>'room_id')::uuid;
    v_v4_receipt_id := (p_plan->>'v4_receipt_id')::uuid;
    v_evidence_turn := (p_plan->>'evidence_turn_no')::integer;
    v_expected_turn := (p_plan->>'expected_room_turn_no')::integer;
    v_memory_revision := (p_plan->>'expected_memory_revision')::integer;
    v_expected_cursor_revision := (p_plan->>'expected_cursor_revision')::bigint;
    v_next_cursor_revision := (p_plan->>'next_cursor_revision')::bigint;
  EXCEPTION WHEN OTHERS THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_COMMIT_PLAN_NUMBER_OUT_OF_RANGE');
  END;

  IF v_plan_room_id IS DISTINCT FROM p_expected_room_id
     OR v_evidence_turn<0 OR v_expected_turn<>v_evidence_turn+1
     OR v_expected_turn<1 OR v_memory_revision<1
     OR v_expected_cursor_revision<0 OR v_next_cursor_revision<>v_expected_cursor_revision+1
     OR v_expected_cursor_revision>=9007199254740991
     OR v_next_cursor_revision>9007199254740991 THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_COMMIT_PLAN_REVISION_INVALID');
  END IF;

  v_operation_count := pg_catalog.jsonb_array_length(p_plan->'evidence_operation_ids');
  IF v_operation_count<1 OR v_operation_count>32
     OR EXISTS (
       SELECT 1 FROM pg_catalog.jsonb_array_elements(p_plan->'evidence_operation_ids') x(value)
        WHERE pg_catalog.jsonb_typeof(x.value) IS DISTINCT FROM 'number'
           OR CASE WHEN pg_catalog.jsonb_typeof(x.value)='number'
                   THEN (x.value::text)::numeric <= 0
                     OR (x.value::text)::numeric <> pg_catalog.trunc((x.value::text)::numeric)
                     OR (x.value::text)::numeric > 9007199254740991
                   ELSE false END
     )
     OR (SELECT pg_catalog.count(*) FROM pg_catalog.jsonb_array_elements(p_plan->'evidence_operation_ids')) <>
        (SELECT pg_catalog.count(DISTINCT CASE WHEN pg_catalog.jsonb_typeof(x.value)='number'
                                                THEN (x.value::text)::numeric END)
           FROM pg_catalog.jsonb_array_elements(p_plan->'evidence_operation_ids') x(value)) THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_COMMIT_OPERATION_IDS_INVALID');
  END IF;

  v_requirement_count := pg_catalog.jsonb_array_length(p_plan->'satisfied_requirement_ids');
  IF v_requirement_count<1 OR v_requirement_count>12
     OR EXISTS (
       SELECT 1 FROM pg_catalog.jsonb_array_elements(p_plan->'satisfied_requirement_ids') x(value)
        WHERE pg_catalog.jsonb_typeof(x.value) IS DISTINCT FROM 'string'
           OR pg_catalog.length(x.value #>> '{}') NOT BETWEEN 1 AND 120
     )
     OR (SELECT pg_catalog.count(*) FROM pg_catalog.jsonb_array_elements_text(p_plan->'satisfied_requirement_ids')) <>
        (SELECT pg_catalog.count(DISTINCT x.value) FROM pg_catalog.jsonb_array_elements_text(p_plan->'satisfied_requirement_ids') x(value)) THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_COMMIT_REQUIREMENT_IDS_INVALID');
  END IF;

  v_ref_count := pg_catalog.jsonb_array_length(p_plan->'matched_canonical_refs');
  IF v_ref_count>12
     OR EXISTS (
       SELECT 1 FROM pg_catalog.jsonb_array_elements(p_plan->'matched_canonical_refs') x(value)
        WHERE pg_catalog.jsonb_typeof(x.value) IS DISTINCT FROM 'string'
           OR pg_catalog.length(x.value #>> '{}') NOT BETWEEN 1 AND 180
     )
     OR (SELECT pg_catalog.count(*) FROM pg_catalog.jsonb_array_elements_text(p_plan->'matched_canonical_refs')) <>
        (SELECT pg_catalog.count(DISTINCT x.value) FROM pg_catalog.jsonb_array_elements_text(p_plan->'matched_canonical_refs') x(value)) THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_COMMIT_CANONICAL_REFS_INVALID');
  END IF;

  -- Serialize all commits for this room. A receipt lookup precedes stale room/cursor
  -- checks so an exact retry can replay after later turns have already completed.
  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE id=p_expected_room_id
   FOR UPDATE;
  IF NOT FOUND THEN
    RETURN pg_catalog.jsonb_build_object('status','not_found','error_code','ADVENTURE_COMMIT_ROOM_NOT_FOUND');
  END IF;

  v_intent := p_plan;
  SELECT * INTO v_existing
    FROM gm_adventure.transition_receipts
   WHERE room_id=p_expected_room_id AND commit_id=v_commit_id
   FOR UPDATE;
  IF FOUND THEN
    IF v_existing.intent IS DISTINCT FROM v_intent THEN
      RETURN pg_catalog.jsonb_build_object(
        'status','idempotency_conflict','error_code','ADVENTURE_COMMIT_IDEMPOTENCY_KEY_REUSE',
        'commit_id',v_commit_id
      );
    END IF;
    RETURN v_existing.result || pg_catalog.jsonb_build_object('status','idempotent_replay','idempotent_replay',true);
  END IF;

  IF v_room.turn_no IS DISTINCT FROM v_expected_turn
     OR (CASE
          WHEN coalesce(v_room.gm_memory->>'revision','') ~ '^[0-9]+$'
            THEN (v_room.gm_memory->>'revision')::numeric
          ELSE NULL
        END) IS DISTINCT FROM v_memory_revision::numeric THEN
    RETURN pg_catalog.jsonb_build_object(
      'status','conflict','error_code','ADVENTURE_COMMIT_ROOM_SNAPSHOT_STALE',
      'current_turn_no',v_room.turn_no,
      'current_memory_revision',v_room.gm_memory->>'revision'
    );
  END IF;

  -- A matching V4 durable commit must be bound to this evidence turn and revision.
  SELECT CASE
           WHEN coalesce(r.mechanical_payload->>'base_revision','') ~ '^[0-9]+$'
             THEN (r.mechanical_payload->>'base_revision')::numeric + 1
           ELSE NULL
         END
    INTO v_base_revision
    FROM public.dnd_gm_update_v4_receipts r
   WHERE r.room_id=p_expected_room_id
     AND r.request_id=v_v4_receipt_id
     AND r.accepted_turn_no=v_evidence_turn;
  IF NOT FOUND OR v_base_revision IS DISTINCT FROM v_memory_revision::numeric THEN
    RETURN pg_catalog.jsonb_build_object(
      'status','rejected','error_code','ADVENTURE_COMMIT_V4_RECEIPT_MISSING_OR_MISMATCHED'
    );
  END IF;

  SELECT * INTO v_cursor
    FROM gm_adventure.cursors
   WHERE room_id=p_expected_room_id
   FOR UPDATE;
  IF NOT FOUND THEN
    RETURN pg_catalog.jsonb_build_object('status','conflict','error_code','ADVENTURE_COMMIT_CURSOR_NOT_INITIALIZED');
  END IF;

  IF v_cursor.package_id IS DISTINCT FROM p_plan->>'package_id'
     OR v_cursor.package_version IS DISTINCT FROM p_plan->>'package_version'
     OR v_cursor.active_node_id IS DISTINCT FROM p_plan->>'expected_active_node_id'
     OR v_cursor.revision IS DISTINCT FROM v_expected_cursor_revision THEN
    RETURN pg_catalog.jsonb_build_object(
      'status','conflict','error_code','ADVENTURE_COMMIT_CURSOR_STALE',
      'current_cursor',pg_catalog.jsonb_build_object(
        'protocol',v_cursor.protocol,'schema_version',v_cursor.schema_version,
        'room_id',v_cursor.room_id,'package_id',v_cursor.package_id,
        'package_version',v_cursor.package_version,'active_node_id',v_cursor.active_node_id,
        'revision',v_cursor.revision
      )
    );
  END IF;

  UPDATE gm_adventure.cursors
     SET active_node_id=p_plan->>'next_active_node_id',
         revision=v_next_cursor_revision,
         updated_at=pg_catalog.clock_timestamp()
   WHERE room_id=p_expected_room_id
     AND package_id=p_plan->>'package_id'
     AND package_version=p_plan->>'package_version'
     AND active_node_id=p_plan->>'expected_active_node_id'
     AND revision=v_expected_cursor_revision;
  GET DIAGNOSTICS v_affected = ROW_COUNT;
  IF v_affected<>1 THEN
    RETURN pg_catalog.jsonb_build_object('status','conflict','error_code','ADVENTURE_COMMIT_CURSOR_COMPARE_AND_SWAP_FAILED');
  END IF;

  v_receipt := pg_catalog.jsonb_build_object(
    'protocol','GM_ADVENTURE_TRANSITION_RECEIPT_V1',
    'schema_version',1,
    'commit_id',v_commit_id,
    'room_id',p_expected_room_id,
    'package_id',p_plan->>'package_id',
    'package_version',p_plan->>'package_version',
    'transition_id',p_plan->>'transition_id',
    'from_node_id',p_plan->>'from_node_id',
    'to_node_id',p_plan->>'to_node_id',
    'evidence_turn_no',v_evidence_turn,
    'expected_revision',v_expected_cursor_revision,
    'committed_revision',v_next_cursor_revision,
    'evidence_operation_ids',p_plan->'evidence_operation_ids',
    'v4_receipt_id',v_v4_receipt_id,
    'memory_revision',v_memory_revision,
    'status','applied'
  );

  v_result := pg_catalog.jsonb_build_object(
    'status','committed',
    'cursor',pg_catalog.jsonb_build_object(
      'protocol','GM_ADVENTURE_CURSOR_V1',
      'schema_version',1,
      'room_id',p_expected_room_id,
      'package_id',p_plan->>'package_id',
      'package_version',p_plan->>'package_version',
      'active_node_id',p_plan->>'next_active_node_id',
      'revision',v_next_cursor_revision
    ),
    'receipt',v_receipt
  );

  INSERT INTO gm_adventure.transition_receipts(
    room_id,commit_id,package_id,package_version,transition_id,from_node_id,to_node_id,
    evidence_turn_no,expected_cursor_revision,committed_revision,evidence_operation_ids,
    satisfied_requirement_ids,matched_canonical_refs,v4_receipt_id,memory_revision,
    intent,result,status
  ) VALUES (
    p_expected_room_id,v_commit_id,p_plan->>'package_id',p_plan->>'package_version',
    p_plan->>'transition_id',p_plan->>'from_node_id',p_plan->>'to_node_id',
    v_evidence_turn,v_expected_cursor_revision,v_next_cursor_revision,
    p_plan->'evidence_operation_ids',p_plan->'satisfied_requirement_ids',
    p_plan->'matched_canonical_refs',v_v4_receipt_id,v_memory_revision,
    v_intent,v_result,'applied'
  );

  RETURN v_result;
END;
$function$;
ALTER FUNCTION public.gm_adventure_commit_transition_v1(uuid,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_adventure_commit_transition_v1(uuid,jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.gm_adventure_commit_transition_v1(uuid,jsonb) TO service_role;

COMMENT ON SCHEMA gm_adventure IS 'Private GM Masası adventure cursor and immutable transition receipts.';
COMMENT ON TABLE gm_adventure.cursors IS 'One versioned active adventure cursor per room; independent from GM_UPDATE_V4 memory.';
COMMENT ON TABLE gm_adventure.transition_receipts IS 'Append-only transition commit receipts, unique per room commit ID and committed cursor revision.';

CREATE OR REPLACE FUNCTION gm_adventure.prevent_package_mutation_v1()
RETURNS trigger
LANGUAGE plpgsql
SET search_path=''
AS $trigger$
BEGIN
  RAISE EXCEPTION 'GM_ADVENTURE_PACKAGE_IMMUTABLE';
END;
$trigger$;
ALTER FUNCTION gm_adventure.prevent_package_mutation_v1() OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_adventure.prevent_package_mutation_v1() FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION gm_adventure.prevent_package_truncate_v1()
RETURNS trigger
LANGUAGE plpgsql
SET search_path=''
AS $trigger$
BEGIN
  RAISE EXCEPTION 'GM_ADVENTURE_PACKAGE_TRUNCATE_FORBIDDEN';
END;
$trigger$;
ALTER FUNCTION gm_adventure.prevent_package_truncate_v1() OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_adventure.prevent_package_truncate_v1() FROM PUBLIC, anon, authenticated, service_role;

CREATE TRIGGER gm_adventure_packages_immutable
BEFORE UPDATE OR DELETE ON gm_adventure.packages
FOR EACH ROW EXECUTE FUNCTION gm_adventure.prevent_package_mutation_v1();

CREATE TRIGGER gm_adventure_packages_no_truncate
BEFORE TRUNCATE ON gm_adventure.packages
FOR EACH STATEMENT EXECUTE FUNCTION gm_adventure.prevent_package_truncate_v1();

CREATE OR REPLACE FUNCTION public.gm_adventure_get_package_v1(
  p_package_id text,
  p_package_version text
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  v_package jsonb;
BEGIN
  IF coalesce(auth.role(),'') IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'GM_ADVENTURE_SERVICE_ROLE_REQUIRED';
  END IF;
  IF p_package_id IS NULL OR p_package_id !~ '^[a-z0-9]+(-[a-z0-9]+)*$'
     OR p_package_version IS NULL
     OR p_package_version !~ '^[0-9]+[.][0-9]+[.][0-9]+([-+][0-9A-Za-z.-]+)?$' THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_PACKAGE_LOOKUP_KEYS_INVALID');
  END IF;

  SELECT package_payload INTO v_package
    FROM gm_adventure.packages
   WHERE package_id=p_package_id AND package_version=p_package_version;

  IF NOT FOUND THEN
    RETURN pg_catalog.jsonb_build_object(
      'status','not_found','package_id',p_package_id,'package_version',p_package_version
    );
  END IF;

  RETURN pg_catalog.jsonb_build_object(
    'status','found','package',v_package
  );
END;
$function$;
ALTER FUNCTION public.gm_adventure_get_package_v1(text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_adventure_get_package_v1(text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.gm_adventure_get_package_v1(text,text) TO service_role;

CREATE OR REPLACE FUNCTION public.gm_adventure_register_package_v1(
  p_package jsonb
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  v_package_id text;
  v_package_version text;
  v_existing jsonb;
BEGIN
  IF coalesce(auth.role(),'') IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'GM_ADVENTURE_SERVICE_ROLE_REQUIRED';
  END IF;
  IF pg_catalog.jsonb_typeof(p_package) IS DISTINCT FROM 'object'
     OR pg_catalog.jsonb_typeof(p_package->'schema_version') IS DISTINCT FROM 'number'
     OR p_package->'schema_version' IS DISTINCT FROM '1'::jsonb
     OR p_package->>'protocol' IS DISTINCT FROM 'GM_ADVENTURE_PACKAGE_V1'
     OR pg_catalog.jsonb_typeof(p_package->'chapters') IS DISTINCT FROM 'array'
     OR coalesce(p_package->>'start_node_id','') !~ '^node:[a-z0-9]+(-[a-z0-9]+)*$'
     OR pg_catalog.octet_length(p_package::text)>256000 THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_PACKAGE_ENVELOPE_INVALID');
  END IF;

  v_package_id := p_package->>'package_id';
  v_package_version := p_package->>'package_version';
  IF coalesce(v_package_id,'') !~ '^[a-z0-9]+(-[a-z0-9]+)*$'
     OR coalesce(v_package_version,'') !~ '^[0-9]+[.][0-9]+[.][0-9]+([-+][0-9A-Za-z.-]+)?$' THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_PACKAGE_IDENTITY_INVALID');
  END IF;

  INSERT INTO gm_adventure.packages(package_id,package_version,package_payload)
  VALUES(v_package_id,v_package_version,p_package)
  ON CONFLICT(package_id,package_version) DO NOTHING;

  SELECT package_payload INTO v_existing
    FROM gm_adventure.packages
   WHERE package_id=v_package_id AND package_version=v_package_version;

  IF v_existing IS DISTINCT FROM p_package THEN
    RETURN pg_catalog.jsonb_build_object(
      'status','conflict','error_code','ADVENTURE_PACKAGE_VERSION_ALREADY_REGISTERED',
      'package_id',v_package_id,'package_version',v_package_version
    );
  END IF;

  RETURN pg_catalog.jsonb_build_object(
    'status','registered_or_existing',
    'package_id',v_package_id,
    'package_version',v_package_version
  );
END;
$function$;
ALTER FUNCTION public.gm_adventure_register_package_v1(jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_adventure_register_package_v1(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.gm_adventure_register_package_v1(jsonb) TO service_role;

NOTIFY pgrst, 'reload schema';
COMMIT;
