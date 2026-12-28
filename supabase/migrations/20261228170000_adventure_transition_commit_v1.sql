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
  package_version text NOT NULL CHECK (package_version ~ '^[0-9]+\.[0-9]+\.[0-9]+([-+][0-9A-Za-z.-]+)?$'),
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

ALTER TABLE gm_adventure.cursors ENABLE ROW LEVEL SECURITY;
ALTER TABLE gm_adventure.transition_receipts ENABLE ROW LEVEL SECURITY;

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
     OR p_package_version IS NULL OR p_package_version !~ '^[0-9]+\.[0-9]+\.[0-9]+([-+][0-9A-Za-z.-]+)?$'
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
     OR coalesce(p_plan->>'package_version','') !~ '^[0-9]+\\.[0-9]+\\.[0-9]+([-+][0-9A-Za-z.-]+)?$'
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
     OR coalesce(p_plan->>'evidence_turn_no','') !~ '^[0-9]+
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
     OR CASE
          WHEN coalesce(v_room.gm_memory->>'revision','') ~ '^[0-9]+$'
            THEN (v_room.gm_memory->>'revision')::numeric
          ELSE NULL
        END IS DISTINCT FROM v_memory_revision::numeric THEN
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

NOTIFY pgrst, 'reload schema';
COMMIT;

     OR coalesce(p_plan->>'expected_room_turn_no','') !~ '^[0-9]+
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
           OR (x.value::text)::numeric <= 0
           OR (x.value::text)::numeric <> pg_catalog.trunc((x.value::text)::numeric)
           OR (x.value::text)::numeric > 9007199254740991
     )
     OR (SELECT pg_catalog.count(*) FROM pg_catalog.jsonb_array_elements(p_plan->'evidence_operation_ids')) <>
        (SELECT pg_catalog.count(DISTINCT (x.value::text)::numeric) FROM pg_catalog.jsonb_array_elements(p_plan->'evidence_operation_ids') x(value)) THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_COMMIT_OPERATION_IDS_INVALID');
  END IF;

  v_requirement_count := pg_catalog.jsonb_array_length(p_plan->'satisfied_requirement_ids');
  IF v_requirement_count<1 OR v_requirement_count>12
     OR EXISTS (
       SELECT 1 FROM pg_catalog.jsonb_array_elements_text(p_plan->'satisfied_requirement_ids') x(value)
        WHERE pg_catalog.length(x.value) NOT BETWEEN 1 AND 120
     )
     OR (SELECT pg_catalog.count(*) FROM pg_catalog.jsonb_array_elements_text(p_plan->'satisfied_requirement_ids')) <>
        (SELECT pg_catalog.count(DISTINCT x.value) FROM pg_catalog.jsonb_array_elements_text(p_plan->'satisfied_requirement_ids') x(value)) THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_COMMIT_REQUIREMENT_IDS_INVALID');
  END IF;

  v_ref_count := pg_catalog.jsonb_array_length(p_plan->'matched_canonical_refs');
  IF v_ref_count>12
     OR EXISTS (
       SELECT 1 FROM pg_catalog.jsonb_array_elements_text(p_plan->'matched_canonical_refs') x(value)
        WHERE pg_catalog.length(x.value) NOT BETWEEN 1 AND 180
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
     OR CASE
          WHEN coalesce(v_room.gm_memory->>'revision','') ~ '^[0-9]+$'
            THEN (v_room.gm_memory->>'revision')::numeric
          ELSE NULL
        END IS DISTINCT FROM v_memory_revision::numeric THEN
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

NOTIFY pgrst, 'reload schema';
COMMIT;

     OR coalesce(p_plan->>'expected_memory_revision','') !~ '^[0-9]+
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
           OR (x.value::text)::numeric <= 0
           OR (x.value::text)::numeric <> pg_catalog.trunc((x.value::text)::numeric)
           OR (x.value::text)::numeric > 9007199254740991
     )
     OR (SELECT pg_catalog.count(*) FROM pg_catalog.jsonb_array_elements(p_plan->'evidence_operation_ids')) <>
        (SELECT pg_catalog.count(DISTINCT (x.value::text)::numeric) FROM pg_catalog.jsonb_array_elements(p_plan->'evidence_operation_ids') x(value)) THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_COMMIT_OPERATION_IDS_INVALID');
  END IF;

  v_requirement_count := pg_catalog.jsonb_array_length(p_plan->'satisfied_requirement_ids');
  IF v_requirement_count<1 OR v_requirement_count>12
     OR EXISTS (
       SELECT 1 FROM pg_catalog.jsonb_array_elements_text(p_plan->'satisfied_requirement_ids') x(value)
        WHERE pg_catalog.length(x.value) NOT BETWEEN 1 AND 120
     )
     OR (SELECT pg_catalog.count(*) FROM pg_catalog.jsonb_array_elements_text(p_plan->'satisfied_requirement_ids')) <>
        (SELECT pg_catalog.count(DISTINCT x.value) FROM pg_catalog.jsonb_array_elements_text(p_plan->'satisfied_requirement_ids') x(value)) THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_COMMIT_REQUIREMENT_IDS_INVALID');
  END IF;

  v_ref_count := pg_catalog.jsonb_array_length(p_plan->'matched_canonical_refs');
  IF v_ref_count>12
     OR EXISTS (
       SELECT 1 FROM pg_catalog.jsonb_array_elements_text(p_plan->'matched_canonical_refs') x(value)
        WHERE pg_catalog.length(x.value) NOT BETWEEN 1 AND 180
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
     OR CASE
          WHEN coalesce(v_room.gm_memory->>'revision','') ~ '^[0-9]+$'
            THEN (v_room.gm_memory->>'revision')::numeric
          ELSE NULL
        END IS DISTINCT FROM v_memory_revision::numeric THEN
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

NOTIFY pgrst, 'reload schema';
COMMIT;

     OR coalesce(p_plan->>'expected_cursor_revision','') !~ '^[0-9]+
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
           OR (x.value::text)::numeric <= 0
           OR (x.value::text)::numeric <> pg_catalog.trunc((x.value::text)::numeric)
           OR (x.value::text)::numeric > 9007199254740991
     )
     OR (SELECT pg_catalog.count(*) FROM pg_catalog.jsonb_array_elements(p_plan->'evidence_operation_ids')) <>
        (SELECT pg_catalog.count(DISTINCT (x.value::text)::numeric) FROM pg_catalog.jsonb_array_elements(p_plan->'evidence_operation_ids') x(value)) THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_COMMIT_OPERATION_IDS_INVALID');
  END IF;

  v_requirement_count := pg_catalog.jsonb_array_length(p_plan->'satisfied_requirement_ids');
  IF v_requirement_count<1 OR v_requirement_count>12
     OR EXISTS (
       SELECT 1 FROM pg_catalog.jsonb_array_elements_text(p_plan->'satisfied_requirement_ids') x(value)
        WHERE pg_catalog.length(x.value) NOT BETWEEN 1 AND 120
     )
     OR (SELECT pg_catalog.count(*) FROM pg_catalog.jsonb_array_elements_text(p_plan->'satisfied_requirement_ids')) <>
        (SELECT pg_catalog.count(DISTINCT x.value) FROM pg_catalog.jsonb_array_elements_text(p_plan->'satisfied_requirement_ids') x(value)) THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_COMMIT_REQUIREMENT_IDS_INVALID');
  END IF;

  v_ref_count := pg_catalog.jsonb_array_length(p_plan->'matched_canonical_refs');
  IF v_ref_count>12
     OR EXISTS (
       SELECT 1 FROM pg_catalog.jsonb_array_elements_text(p_plan->'matched_canonical_refs') x(value)
        WHERE pg_catalog.length(x.value) NOT BETWEEN 1 AND 180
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
     OR CASE
          WHEN coalesce(v_room.gm_memory->>'revision','') ~ '^[0-9]+$'
            THEN (v_room.gm_memory->>'revision')::numeric
          ELSE NULL
        END IS DISTINCT FROM v_memory_revision::numeric THEN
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

NOTIFY pgrst, 'reload schema';
COMMIT;

     OR coalesce(p_plan->>'next_cursor_revision','') !~ '^[0-9]+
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
           OR (x.value::text)::numeric <= 0
           OR (x.value::text)::numeric <> pg_catalog.trunc((x.value::text)::numeric)
           OR (x.value::text)::numeric > 9007199254740991
     )
     OR (SELECT pg_catalog.count(*) FROM pg_catalog.jsonb_array_elements(p_plan->'evidence_operation_ids')) <>
        (SELECT pg_catalog.count(DISTINCT (x.value::text)::numeric) FROM pg_catalog.jsonb_array_elements(p_plan->'evidence_operation_ids') x(value)) THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_COMMIT_OPERATION_IDS_INVALID');
  END IF;

  v_requirement_count := pg_catalog.jsonb_array_length(p_plan->'satisfied_requirement_ids');
  IF v_requirement_count<1 OR v_requirement_count>12
     OR EXISTS (
       SELECT 1 FROM pg_catalog.jsonb_array_elements_text(p_plan->'satisfied_requirement_ids') x(value)
        WHERE pg_catalog.length(x.value) NOT BETWEEN 1 AND 120
     )
     OR (SELECT pg_catalog.count(*) FROM pg_catalog.jsonb_array_elements_text(p_plan->'satisfied_requirement_ids')) <>
        (SELECT pg_catalog.count(DISTINCT x.value) FROM pg_catalog.jsonb_array_elements_text(p_plan->'satisfied_requirement_ids') x(value)) THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_COMMIT_REQUIREMENT_IDS_INVALID');
  END IF;

  v_ref_count := pg_catalog.jsonb_array_length(p_plan->'matched_canonical_refs');
  IF v_ref_count>12
     OR EXISTS (
       SELECT 1 FROM pg_catalog.jsonb_array_elements_text(p_plan->'matched_canonical_refs') x(value)
        WHERE pg_catalog.length(x.value) NOT BETWEEN 1 AND 180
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
     OR CASE
          WHEN coalesce(v_room.gm_memory->>'revision','') ~ '^[0-9]+$'
            THEN (v_room.gm_memory->>'revision')::numeric
          ELSE NULL
        END IS DISTINCT FROM v_memory_revision::numeric THEN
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

NOTIFY pgrst, 'reload schema';
COMMIT;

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
           OR (x.value::text)::numeric <= 0
           OR (x.value::text)::numeric <> pg_catalog.trunc((x.value::text)::numeric)
           OR (x.value::text)::numeric > 9007199254740991
     )
     OR (SELECT pg_catalog.count(*) FROM pg_catalog.jsonb_array_elements(p_plan->'evidence_operation_ids')) <>
        (SELECT pg_catalog.count(DISTINCT (x.value::text)::numeric) FROM pg_catalog.jsonb_array_elements(p_plan->'evidence_operation_ids') x(value)) THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_COMMIT_OPERATION_IDS_INVALID');
  END IF;

  v_requirement_count := pg_catalog.jsonb_array_length(p_plan->'satisfied_requirement_ids');
  IF v_requirement_count<1 OR v_requirement_count>12
     OR EXISTS (
       SELECT 1 FROM pg_catalog.jsonb_array_elements_text(p_plan->'satisfied_requirement_ids') x(value)
        WHERE pg_catalog.length(x.value) NOT BETWEEN 1 AND 120
     )
     OR (SELECT pg_catalog.count(*) FROM pg_catalog.jsonb_array_elements_text(p_plan->'satisfied_requirement_ids')) <>
        (SELECT pg_catalog.count(DISTINCT x.value) FROM pg_catalog.jsonb_array_elements_text(p_plan->'satisfied_requirement_ids') x(value)) THEN
    RETURN pg_catalog.jsonb_build_object('status','rejected','error_code','ADVENTURE_COMMIT_REQUIREMENT_IDS_INVALID');
  END IF;

  v_ref_count := pg_catalog.jsonb_array_length(p_plan->'matched_canonical_refs');
  IF v_ref_count>12
     OR EXISTS (
       SELECT 1 FROM pg_catalog.jsonb_array_elements_text(p_plan->'matched_canonical_refs') x(value)
        WHERE pg_catalog.length(x.value) NOT BETWEEN 1 AND 180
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
     OR CASE
          WHEN coalesce(v_room.gm_memory->>'revision','') ~ '^[0-9]+$'
            THEN (v_room.gm_memory->>'revision')::numeric
          ELSE NULL
        END IS DISTINCT FROM v_memory_revision::numeric THEN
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

NOTIFY pgrst, 'reload schema';
COMMIT;
