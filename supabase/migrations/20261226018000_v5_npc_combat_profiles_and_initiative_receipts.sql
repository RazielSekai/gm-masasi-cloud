-- V5 NPC combat profile persistence + S-02-owned NPC initiative receipts.
-- Additive only. CI applies this migration to disposable PostgreSQL 17.
-- Live Supabase is intentionally untouched.
--
-- Trust boundary:
-- 1) Runtime authenticates the GM and signs the owner request.
-- 2) Combat Owner validates NPC_COMBAT_PROFILE_V1 (including canonical A16.16
--    statBlock, JCS content digest, 2014 ruleset and GM approval principal).
-- 3) These service_role-only RPCs persist that validated profile and let S-02
--    create/read an immutable NPC d20 receipt. No client-side dice are accepted.

BEGIN;

CREATE TABLE IF NOT EXISTS gm_combat.npc_combat_profiles (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  actor_id text NOT NULL CHECK (actor_id ~ '^npc:[a-z0-9][a-z0-9_-]{1,78}$'),
  revision integer NOT NULL CHECK (revision >= 1),
  content_digest text NOT NULL CHECK (content_digest ~ '^sha256:[0-9a-f]{64}$'),
  profile jsonb NOT NULL CHECK (jsonb_typeof(profile) = 'object'),
  approved_by uuid NOT NULL,
  approved_at timestamptz NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (room_id,actor_id,revision),
  UNIQUE (room_id,actor_id,content_digest),
  CHECK (profile->>'actorId' = actor_id),
  CHECK (profile->>'contentDigest' = content_digest),
  CHECK ((profile->>'revision')::integer = revision)
);

CREATE TABLE IF NOT EXISTS gm_combat.npc_initiative_receipts (
  receipt_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  encounter_id uuid NOT NULL REFERENCES gm_combat.encounters(encounter_id) ON DELETE RESTRICT,
  encounter_revision bigint NOT NULL CHECK (encounter_revision >= 1),
  actor_id text NOT NULL CHECK (actor_id ~ '^npc:[a-z0-9][a-z0-9_-]{1,78}$'),
  profile_revision integer NOT NULL CHECK (profile_revision >= 1),
  profile_digest text NOT NULL CHECK (profile_digest ~ '^sha256:[0-9a-f]{64}$'),
  dex_score integer NOT NULL CHECK (dex_score BETWEEN 1 AND 30),
  dex_modifier integer NOT NULL CHECK (dex_modifier BETWEEN -5 AND 10),
  natural_roll integer NOT NULL CHECK (natural_roll BETWEEN 1 AND 20),
  initiative_total integer GENERATED ALWAYS AS (natural_roll + dex_modifier) STORED,
  operation_id uuid NOT NULL,
  rolled_by uuid NOT NULL,
  rolled_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE (encounter_id,actor_id),
  UNIQUE (room_id,operation_id),
  FOREIGN KEY (room_id,actor_id,profile_revision)
    REFERENCES gm_combat.npc_combat_profiles(room_id,actor_id,revision)
    ON DELETE RESTRICT
);

ALTER TABLE gm_combat.npc_combat_profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE gm_combat.npc_initiative_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_combat.npc_combat_profiles FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON TABLE gm_combat.npc_initiative_receipts FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.gm_v5_put_npc_combat_profile_v1(
  p_room_id uuid,
  p_encounter_id uuid,
  p_gm_user_id uuid,
  p_profile jsonb
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_combat
AS $function$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_actor_id text;
  v_revision integer;
  v_digest text;
  v_dex integer;
  v_ac integer;
  v_hp_current integer;
  v_hp_maximum integer;
  v_hp_temporary integer;
  v_latest integer;
  v_existing gm_combat.npc_combat_profiles%ROWTYPE;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_NPC_PROFILE_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_encounter_id IS NULL OR p_gm_user_id IS NULL
     OR jsonb_typeof(p_profile) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'V5_NPC_PROFILE_INPUT_INVALID';
  END IF;

  v_actor_id := p_profile->>'actorId';
  v_revision := CASE WHEN coalesce(p_profile->>'revision','') ~ '^[0-9]{1,9}$'
    THEN (p_profile->>'revision')::integer ELSE NULL END;
  v_digest := p_profile->>'contentDigest';
  v_dex := CASE WHEN jsonb_typeof(p_profile #> '{statBlock,abilityScores,dex}')='number'
      AND (p_profile #>> '{statBlock,abilityScores,dex}') ~ '^[0-9]{1,2}
  IF p_profile->>'schemaVersion' IS DISTINCT FROM '1'
     OR p_profile->>'roomId' IS DISTINCT FROM p_room_id::text
     OR v_actor_id IS NULL OR v_actor_id !~ '^npc:[a-z0-9][a-z0-9_-]{1,78}$'
     OR p_profile->>'ruleset' IS DISTINCT FROM 'dnd5e-2014'
     OR coalesce(p_profile->>'entityKind','') NOT IN ('npc','monster','summon')
     OR coalesce(length(trim(p_profile->>'name')),0) NOT BETWEEN 1 AND 100
     OR v_revision IS NULL OR v_revision < 1
     OR v_digest IS NULL OR v_digest !~ '^sha256:[0-9a-f]{64}$'
     OR v_dex IS NULL OR v_dex NOT BETWEEN 1 AND 30
     OR v_ac IS NULL OR v_ac NOT BETWEEN 0 AND 40
     OR v_hp_current IS NULL OR v_hp_maximum IS NULL OR v_hp_temporary IS NULL
     OR v_hp_maximum NOT BETWEEN 1 AND 99999
     OR v_hp_current NOT BETWEEN 0 AND v_hp_maximum
     OR v_hp_temporary NOT BETWEEN 0 AND 99999
     OR jsonb_typeof(p_profile->'statBlock') IS DISTINCT FROM 'object'
     OR jsonb_typeof(p_profile->'provenance') IS DISTINCT FROM 'object'
     OR p_profile #>> '{provenance,ruleset}' IS DISTINCT FROM 'dnd5e-2014'
     OR p_profile #>> '{approval,status}' IS DISTINCT FROM 'approved'
     OR p_profile #>> '{approval,approvedBy}' IS DISTINCT FROM p_gm_user_id::text
     OR p_profile #>> '{approval,approvedDigest}' IS DISTINCT FROM v_digest
     OR coalesce(p_profile #>> '{approval,approvedAt}','') = ''
     OR p_profile #>> '{approval,approvedAt}' !~ '^20[0-9]{2}-[0-9]{2}-[0-9]{2}T' THEN
    RAISE EXCEPTION 'V5_NPC_PROFILE_NOT_GM_APPROVED_OR_INVALID';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id
   FOR UPDATE;
  IF NOT FOUND OR v_encounter.created_by IS DISTINCT FROM p_gm_user_id
     OR v_encounter.status NOT IN ('collecting_initiative','active','paused')
     OR NOT EXISTS (
       SELECT 1 FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs') n(value)
        WHERE n.value->>'actor_id'=v_actor_id
     ) THEN
    RAISE EXCEPTION 'V5_NPC_PROFILE_ACTOR_NOT_IN_GM_ENCOUNTER';
  END IF;

  SELECT * INTO v_existing
    FROM gm_combat.npc_combat_profiles
   WHERE room_id=p_room_id AND actor_id=v_actor_id AND revision=v_revision;
  IF FOUND THEN
    IF v_existing.content_digest=v_digest AND v_existing.profile=p_profile
       AND v_existing.approved_by=p_gm_user_id THEN
      RETURN jsonb_build_object('status','duplicate','actor_id',v_actor_id,
        'revision',v_revision,'content_digest',v_digest);
    END IF;
    RAISE EXCEPTION 'V5_NPC_PROFILE_REVISION_IMMUTABLE';
  END IF;

  SELECT coalesce(max(revision),0) INTO v_latest
    FROM gm_combat.npc_combat_profiles
   WHERE room_id=p_room_id AND actor_id=v_actor_id;
  IF v_revision <> v_latest + 1 THEN
    RAISE EXCEPTION 'V5_NPC_PROFILE_REVISION_CONFLICT';
  END IF;

  INSERT INTO gm_combat.npc_combat_profiles(
    room_id,actor_id,revision,content_digest,profile,approved_by,approved_at
  ) VALUES (
    p_room_id,v_actor_id,v_revision,v_digest,p_profile,p_gm_user_id,
    (p_profile #>> '{approval,approvedAt}')::timestamptz
  );

  RETURN jsonb_build_object('status','committed','actor_id',v_actor_id,
    'revision',v_revision,'content_digest',v_digest);
END;
$function$;

CREATE OR REPLACE FUNCTION public.s02_roll_npc_initiative_v1(
  p_room_id uuid,
  p_encounter_id uuid,
  p_encounter_revision bigint,
  p_gm_user_id uuid,
  p_actor_id text,
  p_profile_revision integer,
  p_profile_digest text,
  p_operation_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_combat
AS $function$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_profile gm_combat.npc_combat_profiles%ROWTYPE;
  v_existing gm_combat.npc_initiative_receipts%ROWTYPE;
  v_dex integer;
  v_modifier integer;
  v_natural integer;
  v_receipt gm_combat.npc_initiative_receipts%ROWTYPE;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'S02_NPC_DICE_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_encounter_id IS NULL OR p_encounter_revision IS NULL
     OR p_gm_user_id IS NULL OR p_actor_id IS NULL
     OR p_actor_id !~ '^npc:[a-z0-9][a-z0-9_-]{1,78}$'
     OR p_profile_revision IS NULL OR p_profile_digest IS NULL
     OR p_profile_digest !~ '^sha256:[0-9a-f]{64}$'
     OR p_operation_id IS NULL THEN
    RAISE EXCEPTION 'S02_NPC_INITIATIVE_INPUT_INVALID';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id
   FOR UPDATE;
  IF NOT FOUND OR v_encounter.created_by IS DISTINCT FROM p_gm_user_id
     OR v_encounter.status <> 'collecting_initiative'
     OR v_encounter.revision IS DISTINCT FROM p_encounter_revision
     OR NOT EXISTS (
       SELECT 1 FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs') n(value)
        WHERE n.value->>'actor_id'=p_actor_id
     ) THEN
    RAISE EXCEPTION 'S02_NPC_INITIATIVE_ENCOUNTER_OR_GM_MISMATCH';
  END IF;

  SELECT * INTO v_profile
    FROM gm_combat.npc_combat_profiles
   WHERE room_id=p_room_id AND actor_id=p_actor_id
     AND revision=p_profile_revision AND content_digest=p_profile_digest
     AND approved_by=p_gm_user_id
   FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_NPC_INITIATIVE_PROFILE_NOT_APPROVED'; END IF;

  v_dex := (v_profile.profile #>> '{statBlock,abilityScores,dex}')::integer;
  v_modifier := floor((v_dex-10)::numeric/2)::integer;
  SELECT * INTO v_existing
    FROM gm_combat.npc_initiative_receipts
   WHERE encounter_id=p_encounter_id AND actor_id=p_actor_id;
  IF FOUND THEN
    IF v_existing.operation_id=p_operation_id
       AND v_existing.profile_revision=p_profile_revision
       AND v_existing.profile_digest=p_profile_digest
       AND v_existing.encounter_revision=p_encounter_revision THEN
      RETURN jsonb_build_object(
        'status','duplicate','receipt_id',v_existing.receipt_id,'room_id',v_existing.room_id,
        'encounter_id',v_existing.encounter_id,'encounter_revision',v_existing.encounter_revision,
        'actor_id',v_existing.actor_id,'profile_revision',v_existing.profile_revision,
        'profile_digest',v_existing.profile_digest,'dex_score',v_existing.dex_score,
        'dex_modifier',v_existing.dex_modifier,'natural',v_existing.natural_roll,
        'initiative_total',v_existing.initiative_total
      );
    END IF;
    RAISE EXCEPTION 'S02_NPC_INITIATIVE_ALREADY_ROLLED';
  END IF;

  SELECT * INTO v_existing FROM gm_combat.npc_initiative_receipts
   WHERE room_id=p_room_id AND operation_id=p_operation_id;
  IF FOUND THEN RAISE EXCEPTION 'S02_NPC_INITIATIVE_OPERATION_REUSED'; END IF;

  v_natural := 1 + floor(random()*20)::integer;
  INSERT INTO gm_combat.npc_initiative_receipts(
    room_id,encounter_id,encounter_revision,actor_id,profile_revision,
    profile_digest,dex_score,dex_modifier,natural_roll,operation_id,rolled_by
  ) VALUES (
    p_room_id,p_encounter_id,p_encounter_revision,p_actor_id,p_profile_revision,
    p_profile_digest,v_dex,v_modifier,v_natural,p_operation_id,p_gm_user_id
  ) RETURNING * INTO v_receipt;

  RETURN jsonb_build_object(
    'status','ready','receipt_id',v_receipt.receipt_id,'room_id',v_receipt.room_id,
    'encounter_id',v_receipt.encounter_id,'encounter_revision',v_receipt.encounter_revision,
    'actor_id',v_receipt.actor_id,'profile_revision',v_receipt.profile_revision,
    'profile_digest',v_receipt.profile_digest,'dex_score',v_receipt.dex_score,
    'dex_modifier',v_receipt.dex_modifier,'natural',v_receipt.natural_roll,
    'initiative_total',v_receipt.initiative_total
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.s02_get_npc_initiative_receipts_v1(
  p_room_id uuid,
  p_encounter_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_combat
AS $function$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_expected integer;
  v_received integer;
  v_results jsonb;
  v_missing jsonb;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'S02_NPC_RECEIPT_READ_SERVICE_REQUIRED';
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','not_found'); END IF;

  SELECT count(*)::integer INTO v_expected
    FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs');
  SELECT coalesce(jsonb_agg(jsonb_build_object(
      'actor_id',r.actor_id,'receipt_id',r.receipt_id,
      'encounter_revision',r.encounter_revision,'profile_revision',r.profile_revision,
      'profile_digest',r.profile_digest,'dex_score',r.dex_score,
      'dex_modifier',r.dex_modifier,'natural',r.natural,
      'initiative_total',r.initiative_total
    ) ORDER BY r.actor_id),'[]'::jsonb),count(*)::integer
    INTO v_results,v_received
    FROM gm_combat.npc_initiative_receipts r
   WHERE r.encounter_id=p_encounter_id AND r.room_id=p_room_id
     AND EXISTS (
       SELECT 1 FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs') n(value)
        WHERE n.value->>'actor_id'=r.actor_id
     );

  SELECT coalesce(jsonb_agg(n.value->>'actor_id' ORDER BY n.value->>'actor_id'),'[]'::jsonb)
    INTO v_missing
    FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs') n(value)
   WHERE NOT EXISTS (
     SELECT 1 FROM gm_combat.npc_initiative_receipts r
      WHERE r.encounter_id=p_encounter_id AND r.room_id=p_room_id
        AND r.actor_id=n.value->>'actor_id'
   );

  RETURN jsonb_build_object(
    'status',CASE WHEN v_received=v_expected THEN 'ready' ELSE 'pending' END,
    'encounter_id',p_encounter_id,'encounter_revision',v_encounter.revision,
    'expected_count',v_expected,'received_count',v_received,
    'missing_actor_ids',v_missing,'results',v_results
  );
END;
$function$;

ALTER TABLE gm_combat.npc_combat_profiles OWNER TO postgres;
ALTER TABLE gm_combat.npc_initiative_receipts OWNER TO postgres;
ALTER FUNCTION public.gm_v5_put_npc_combat_profile_v1(uuid,uuid,uuid,jsonb) OWNER TO postgres;
ALTER FUNCTION public.s02_roll_npc_initiative_v1(uuid,uuid,bigint,uuid,text,integer,text,uuid) OWNER TO postgres;
ALTER FUNCTION public.s02_get_npc_initiative_receipts_v1(uuid,uuid) OWNER TO postgres;

REVOKE ALL ON FUNCTION public.gm_v5_put_npc_combat_profile_v1(uuid,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.s02_roll_npc_initiative_v1(uuid,uuid,bigint,uuid,text,integer,text,uuid) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.s02_get_npc_initiative_receipts_v1(uuid,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_put_npc_combat_profile_v1(uuid,uuid,uuid,jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.s02_roll_npc_initiative_v1(uuid,uuid,bigint,uuid,text,integer,text,uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.s02_get_npc_initiative_receipts_v1(uuid,uuid) TO service_role;

NOTIFY pgrst,'reload schema';
COMMIT;

    THEN (p_profile #>> '{statBlock,abilityScores,dex}')::integer ELSE NULL END;
  v_ac := CASE WHEN jsonb_typeof(p_profile #> '{statBlock,armorClass}')='number'
      AND (p_profile #>> '{statBlock,armorClass}') ~ '^[0-9]{1,2}
  IF p_profile->>'schemaVersion' IS DISTINCT FROM '1'
     OR p_profile->>'roomId' IS DISTINCT FROM p_room_id::text
     OR v_actor_id IS NULL OR v_actor_id !~ '^npc:[a-z0-9][a-z0-9_-]{1,78}$'
     OR p_profile->>'ruleset' IS DISTINCT FROM 'dnd5e-2014'
     OR p_profile->>'entityKind' NOT IN ('npc','monster','summon')
     OR coalesce(length(trim(p_profile->>'name')),0) NOT BETWEEN 1 AND 100
     OR v_revision IS NULL OR v_revision < 1
     OR v_digest IS NULL OR v_digest !~ '^sha256:[0-9a-f]{64}$'
     OR v_dex IS NULL OR v_dex NOT BETWEEN 1 AND 30
     OR jsonb_typeof(p_profile->'statBlock') IS DISTINCT FROM 'object'
     OR jsonb_typeof(p_profile->'provenance') IS DISTINCT FROM 'object'
     OR p_profile #>> '{provenance,ruleset}' IS DISTINCT FROM 'dnd5e-2014'
     OR p_profile #>> '{approval,status}' IS DISTINCT FROM 'approved'
     OR p_profile #>> '{approval,approvedBy}' IS DISTINCT FROM p_gm_user_id::text
     OR p_profile #>> '{approval,approvedDigest}' IS DISTINCT FROM v_digest
     OR coalesce(p_profile #>> '{approval,approvedAt}','') = ''
     OR p_profile #>> '{approval,approvedAt}' !~ '^20[0-9]{2}-[0-9]{2}-[0-9]{2}T' THEN
    RAISE EXCEPTION 'V5_NPC_PROFILE_NOT_GM_APPROVED_OR_INVALID';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id
   FOR UPDATE;
  IF NOT FOUND OR v_encounter.created_by IS DISTINCT FROM p_gm_user_id
     OR v_encounter.status NOT IN ('collecting_initiative','active','paused')
     OR NOT EXISTS (
       SELECT 1 FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs') n(value)
        WHERE n.value->>'actor_id'=v_actor_id
     ) THEN
    RAISE EXCEPTION 'V5_NPC_PROFILE_ACTOR_NOT_IN_GM_ENCOUNTER';
  END IF;

  SELECT * INTO v_existing
    FROM gm_combat.npc_combat_profiles
   WHERE room_id=p_room_id AND actor_id=v_actor_id AND revision=v_revision;
  IF FOUND THEN
    IF v_existing.content_digest=v_digest AND v_existing.profile=p_profile
       AND v_existing.approved_by=p_gm_user_id THEN
      RETURN jsonb_build_object('status','duplicate','actor_id',v_actor_id,
        'revision',v_revision,'content_digest',v_digest);
    END IF;
    RAISE EXCEPTION 'V5_NPC_PROFILE_REVISION_IMMUTABLE';
  END IF;

  SELECT coalesce(max(revision),0) INTO v_latest
    FROM gm_combat.npc_combat_profiles
   WHERE room_id=p_room_id AND actor_id=v_actor_id;
  IF v_revision <> v_latest + 1 THEN
    RAISE EXCEPTION 'V5_NPC_PROFILE_REVISION_CONFLICT';
  END IF;

  INSERT INTO gm_combat.npc_combat_profiles(
    room_id,actor_id,revision,content_digest,profile,approved_by,approved_at
  ) VALUES (
    p_room_id,v_actor_id,v_revision,v_digest,p_profile,p_gm_user_id,
    (p_profile #>> '{approval,approvedAt}')::timestamptz
  );

  RETURN jsonb_build_object('status','committed','actor_id',v_actor_id,
    'revision',v_revision,'content_digest',v_digest);
END;
$function$;

CREATE OR REPLACE FUNCTION public.s02_roll_npc_initiative_v1(
  p_room_id uuid,
  p_encounter_id uuid,
  p_encounter_revision bigint,
  p_gm_user_id uuid,
  p_actor_id text,
  p_profile_revision integer,
  p_profile_digest text,
  p_operation_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_combat
AS $function$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_profile gm_combat.npc_combat_profiles%ROWTYPE;
  v_existing gm_combat.npc_initiative_receipts%ROWTYPE;
  v_dex integer;
  v_modifier integer;
  v_natural integer;
  v_receipt gm_combat.npc_initiative_receipts%ROWTYPE;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'S02_NPC_DICE_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_encounter_id IS NULL OR p_encounter_revision IS NULL
     OR p_gm_user_id IS NULL OR p_actor_id IS NULL
     OR p_actor_id !~ '^npc:[a-z0-9][a-z0-9_-]{1,78}$'
     OR p_profile_revision IS NULL OR p_profile_digest IS NULL
     OR p_profile_digest !~ '^sha256:[0-9a-f]{64}$'
     OR p_operation_id IS NULL THEN
    RAISE EXCEPTION 'S02_NPC_INITIATIVE_INPUT_INVALID';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id
   FOR UPDATE;
  IF NOT FOUND OR v_encounter.created_by IS DISTINCT FROM p_gm_user_id
     OR v_encounter.status <> 'collecting_initiative'
     OR v_encounter.revision IS DISTINCT FROM p_encounter_revision
     OR NOT EXISTS (
       SELECT 1 FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs') n(value)
        WHERE n.value->>'actor_id'=p_actor_id
     ) THEN
    RAISE EXCEPTION 'S02_NPC_INITIATIVE_ENCOUNTER_OR_GM_MISMATCH';
  END IF;

  SELECT * INTO v_profile
    FROM gm_combat.npc_combat_profiles
   WHERE room_id=p_room_id AND actor_id=p_actor_id
     AND revision=p_profile_revision AND content_digest=p_profile_digest
     AND approved_by=p_gm_user_id
   FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_NPC_INITIATIVE_PROFILE_NOT_APPROVED'; END IF;

  v_dex := (v_profile.profile #>> '{statBlock,abilityScores,dex}')::integer;
  v_modifier := floor((v_dex-10)::numeric/2)::integer;
  SELECT * INTO v_existing
    FROM gm_combat.npc_initiative_receipts
   WHERE encounter_id=p_encounter_id AND actor_id=p_actor_id;
  IF FOUND THEN
    IF v_existing.operation_id=p_operation_id
       AND v_existing.profile_revision=p_profile_revision
       AND v_existing.profile_digest=p_profile_digest
       AND v_existing.encounter_revision=p_encounter_revision THEN
      RETURN jsonb_build_object(
        'status','duplicate','receipt_id',v_existing.receipt_id,'room_id',v_existing.room_id,
        'encounter_id',v_existing.encounter_id,'encounter_revision',v_existing.encounter_revision,
        'actor_id',v_existing.actor_id,'profile_revision',v_existing.profile_revision,
        'profile_digest',v_existing.profile_digest,'dex_score',v_existing.dex_score,
        'dex_modifier',v_existing.dex_modifier,'natural',v_existing.natural,
        'initiative_total',v_existing.initiative_total
      );
    END IF;
    RAISE EXCEPTION 'S02_NPC_INITIATIVE_ALREADY_ROLLED';
  END IF;

  SELECT * INTO v_existing FROM gm_combat.npc_initiative_receipts
   WHERE room_id=p_room_id AND operation_id=p_operation_id;
  IF FOUND THEN RAISE EXCEPTION 'S02_NPC_INITIATIVE_OPERATION_REUSED'; END IF;

  v_natural := 1 + floor(random()*20)::integer;
  INSERT INTO gm_combat.npc_initiative_receipts(
    room_id,encounter_id,encounter_revision,actor_id,profile_revision,
    profile_digest,dex_score,dex_modifier,natural,operation_id,rolled_by
  ) VALUES (
    p_room_id,p_encounter_id,p_encounter_revision,p_actor_id,p_profile_revision,
    p_profile_digest,v_dex,v_modifier,v_natural,p_operation_id,p_gm_user_id
  ) RETURNING * INTO v_receipt;

  RETURN jsonb_build_object(
    'status','ready','receipt_id',v_receipt.receipt_id,'room_id',v_receipt.room_id,
    'encounter_id',v_receipt.encounter_id,'encounter_revision',v_receipt.encounter_revision,
    'actor_id',v_receipt.actor_id,'profile_revision',v_receipt.profile_revision,
    'profile_digest',v_receipt.profile_digest,'dex_score',v_receipt.dex_score,
    'dex_modifier',v_receipt.dex_modifier,'natural',v_receipt.natural,
    'initiative_total',v_receipt.initiative_total
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.s02_get_npc_initiative_receipts_v1(
  p_room_id uuid,
  p_encounter_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_combat
AS $function$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_expected integer;
  v_received integer;
  v_results jsonb;
  v_missing jsonb;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'S02_NPC_RECEIPT_READ_SERVICE_REQUIRED';
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','not_found'); END IF;

  SELECT count(*)::integer INTO v_expected
    FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs');
  SELECT coalesce(jsonb_agg(jsonb_build_object(
      'actor_id',r.actor_id,'receipt_id',r.receipt_id,
      'encounter_revision',r.encounter_revision,'profile_revision',r.profile_revision,
      'profile_digest',r.profile_digest,'dex_score',r.dex_score,
      'dex_modifier',r.dex_modifier,'natural',r.natural,
      'initiative_total',r.initiative_total
    ) ORDER BY r.actor_id),'[]'::jsonb),count(*)::integer
    INTO v_results,v_received
    FROM gm_combat.npc_initiative_receipts r
   WHERE r.encounter_id=p_encounter_id AND r.room_id=p_room_id
     AND EXISTS (
       SELECT 1 FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs') n(value)
        WHERE n.value->>'actor_id'=r.actor_id
     );

  SELECT coalesce(jsonb_agg(n.value->>'actor_id' ORDER BY n.value->>'actor_id'),'[]'::jsonb)
    INTO v_missing
    FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs') n(value)
   WHERE NOT EXISTS (
     SELECT 1 FROM gm_combat.npc_initiative_receipts r
      WHERE r.encounter_id=p_encounter_id AND r.room_id=p_room_id
        AND r.actor_id=n.value->>'actor_id'
   );

  RETURN jsonb_build_object(
    'status',CASE WHEN v_received=v_expected THEN 'ready' ELSE 'pending' END,
    'encounter_id',p_encounter_id,'encounter_revision',v_encounter.revision,
    'expected_count',v_expected,'received_count',v_received,
    'missing_actor_ids',v_missing,'results',v_results
  );
END;
$function$;

ALTER TABLE gm_combat.npc_combat_profiles OWNER TO postgres;
ALTER TABLE gm_combat.npc_initiative_receipts OWNER TO postgres;
ALTER FUNCTION public.gm_v5_put_npc_combat_profile_v1(uuid,uuid,uuid,jsonb) OWNER TO postgres;
ALTER FUNCTION public.s02_roll_npc_initiative_v1(uuid,uuid,bigint,uuid,text,integer,text,uuid) OWNER TO postgres;
ALTER FUNCTION public.s02_get_npc_initiative_receipts_v1(uuid,uuid) OWNER TO postgres;

REVOKE ALL ON FUNCTION public.gm_v5_put_npc_combat_profile_v1(uuid,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.s02_roll_npc_initiative_v1(uuid,uuid,bigint,uuid,text,integer,text,uuid) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.s02_get_npc_initiative_receipts_v1(uuid,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_put_npc_combat_profile_v1(uuid,uuid,uuid,jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.s02_roll_npc_initiative_v1(uuid,uuid,bigint,uuid,text,integer,text,uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.s02_get_npc_initiative_receipts_v1(uuid,uuid) TO service_role;

NOTIFY pgrst,'reload schema';
COMMIT;

    THEN (p_profile #>> '{statBlock,armorClass}')::integer ELSE NULL END;
  v_hp_current := CASE WHEN jsonb_typeof(p_profile #> '{statBlock,hitPoints,current}')='number'
      AND (p_profile #>> '{statBlock,hitPoints,current}') ~ '^[0-9]{1,5}
  IF p_profile->>'schemaVersion' IS DISTINCT FROM '1'
     OR p_profile->>'roomId' IS DISTINCT FROM p_room_id::text
     OR v_actor_id IS NULL OR v_actor_id !~ '^npc:[a-z0-9][a-z0-9_-]{1,78}$'
     OR p_profile->>'ruleset' IS DISTINCT FROM 'dnd5e-2014'
     OR p_profile->>'entityKind' NOT IN ('npc','monster','summon')
     OR coalesce(length(trim(p_profile->>'name')),0) NOT BETWEEN 1 AND 100
     OR v_revision IS NULL OR v_revision < 1
     OR v_digest IS NULL OR v_digest !~ '^sha256:[0-9a-f]{64}$'
     OR v_dex IS NULL OR v_dex NOT BETWEEN 1 AND 30
     OR jsonb_typeof(p_profile->'statBlock') IS DISTINCT FROM 'object'
     OR jsonb_typeof(p_profile->'provenance') IS DISTINCT FROM 'object'
     OR p_profile #>> '{provenance,ruleset}' IS DISTINCT FROM 'dnd5e-2014'
     OR p_profile #>> '{approval,status}' IS DISTINCT FROM 'approved'
     OR p_profile #>> '{approval,approvedBy}' IS DISTINCT FROM p_gm_user_id::text
     OR p_profile #>> '{approval,approvedDigest}' IS DISTINCT FROM v_digest
     OR coalesce(p_profile #>> '{approval,approvedAt}','') = ''
     OR p_profile #>> '{approval,approvedAt}' !~ '^20[0-9]{2}-[0-9]{2}-[0-9]{2}T' THEN
    RAISE EXCEPTION 'V5_NPC_PROFILE_NOT_GM_APPROVED_OR_INVALID';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id
   FOR UPDATE;
  IF NOT FOUND OR v_encounter.created_by IS DISTINCT FROM p_gm_user_id
     OR v_encounter.status NOT IN ('collecting_initiative','active','paused')
     OR NOT EXISTS (
       SELECT 1 FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs') n(value)
        WHERE n.value->>'actor_id'=v_actor_id
     ) THEN
    RAISE EXCEPTION 'V5_NPC_PROFILE_ACTOR_NOT_IN_GM_ENCOUNTER';
  END IF;

  SELECT * INTO v_existing
    FROM gm_combat.npc_combat_profiles
   WHERE room_id=p_room_id AND actor_id=v_actor_id AND revision=v_revision;
  IF FOUND THEN
    IF v_existing.content_digest=v_digest AND v_existing.profile=p_profile
       AND v_existing.approved_by=p_gm_user_id THEN
      RETURN jsonb_build_object('status','duplicate','actor_id',v_actor_id,
        'revision',v_revision,'content_digest',v_digest);
    END IF;
    RAISE EXCEPTION 'V5_NPC_PROFILE_REVISION_IMMUTABLE';
  END IF;

  SELECT coalesce(max(revision),0) INTO v_latest
    FROM gm_combat.npc_combat_profiles
   WHERE room_id=p_room_id AND actor_id=v_actor_id;
  IF v_revision <> v_latest + 1 THEN
    RAISE EXCEPTION 'V5_NPC_PROFILE_REVISION_CONFLICT';
  END IF;

  INSERT INTO gm_combat.npc_combat_profiles(
    room_id,actor_id,revision,content_digest,profile,approved_by,approved_at
  ) VALUES (
    p_room_id,v_actor_id,v_revision,v_digest,p_profile,p_gm_user_id,
    (p_profile #>> '{approval,approvedAt}')::timestamptz
  );

  RETURN jsonb_build_object('status','committed','actor_id',v_actor_id,
    'revision',v_revision,'content_digest',v_digest);
END;
$function$;

CREATE OR REPLACE FUNCTION public.s02_roll_npc_initiative_v1(
  p_room_id uuid,
  p_encounter_id uuid,
  p_encounter_revision bigint,
  p_gm_user_id uuid,
  p_actor_id text,
  p_profile_revision integer,
  p_profile_digest text,
  p_operation_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_combat
AS $function$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_profile gm_combat.npc_combat_profiles%ROWTYPE;
  v_existing gm_combat.npc_initiative_receipts%ROWTYPE;
  v_dex integer;
  v_modifier integer;
  v_natural integer;
  v_receipt gm_combat.npc_initiative_receipts%ROWTYPE;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'S02_NPC_DICE_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_encounter_id IS NULL OR p_encounter_revision IS NULL
     OR p_gm_user_id IS NULL OR p_actor_id IS NULL
     OR p_actor_id !~ '^npc:[a-z0-9][a-z0-9_-]{1,78}$'
     OR p_profile_revision IS NULL OR p_profile_digest IS NULL
     OR p_profile_digest !~ '^sha256:[0-9a-f]{64}$'
     OR p_operation_id IS NULL THEN
    RAISE EXCEPTION 'S02_NPC_INITIATIVE_INPUT_INVALID';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id
   FOR UPDATE;
  IF NOT FOUND OR v_encounter.created_by IS DISTINCT FROM p_gm_user_id
     OR v_encounter.status <> 'collecting_initiative'
     OR v_encounter.revision IS DISTINCT FROM p_encounter_revision
     OR NOT EXISTS (
       SELECT 1 FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs') n(value)
        WHERE n.value->>'actor_id'=p_actor_id
     ) THEN
    RAISE EXCEPTION 'S02_NPC_INITIATIVE_ENCOUNTER_OR_GM_MISMATCH';
  END IF;

  SELECT * INTO v_profile
    FROM gm_combat.npc_combat_profiles
   WHERE room_id=p_room_id AND actor_id=p_actor_id
     AND revision=p_profile_revision AND content_digest=p_profile_digest
     AND approved_by=p_gm_user_id
   FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_NPC_INITIATIVE_PROFILE_NOT_APPROVED'; END IF;

  v_dex := (v_profile.profile #>> '{statBlock,abilityScores,dex}')::integer;
  v_modifier := floor((v_dex-10)::numeric/2)::integer;
  SELECT * INTO v_existing
    FROM gm_combat.npc_initiative_receipts
   WHERE encounter_id=p_encounter_id AND actor_id=p_actor_id;
  IF FOUND THEN
    IF v_existing.operation_id=p_operation_id
       AND v_existing.profile_revision=p_profile_revision
       AND v_existing.profile_digest=p_profile_digest
       AND v_existing.encounter_revision=p_encounter_revision THEN
      RETURN jsonb_build_object(
        'status','duplicate','receipt_id',v_existing.receipt_id,'room_id',v_existing.room_id,
        'encounter_id',v_existing.encounter_id,'encounter_revision',v_existing.encounter_revision,
        'actor_id',v_existing.actor_id,'profile_revision',v_existing.profile_revision,
        'profile_digest',v_existing.profile_digest,'dex_score',v_existing.dex_score,
        'dex_modifier',v_existing.dex_modifier,'natural',v_existing.natural,
        'initiative_total',v_existing.initiative_total
      );
    END IF;
    RAISE EXCEPTION 'S02_NPC_INITIATIVE_ALREADY_ROLLED';
  END IF;

  SELECT * INTO v_existing FROM gm_combat.npc_initiative_receipts
   WHERE room_id=p_room_id AND operation_id=p_operation_id;
  IF FOUND THEN RAISE EXCEPTION 'S02_NPC_INITIATIVE_OPERATION_REUSED'; END IF;

  v_natural := 1 + floor(random()*20)::integer;
  INSERT INTO gm_combat.npc_initiative_receipts(
    room_id,encounter_id,encounter_revision,actor_id,profile_revision,
    profile_digest,dex_score,dex_modifier,natural,operation_id,rolled_by
  ) VALUES (
    p_room_id,p_encounter_id,p_encounter_revision,p_actor_id,p_profile_revision,
    p_profile_digest,v_dex,v_modifier,v_natural,p_operation_id,p_gm_user_id
  ) RETURNING * INTO v_receipt;

  RETURN jsonb_build_object(
    'status','ready','receipt_id',v_receipt.receipt_id,'room_id',v_receipt.room_id,
    'encounter_id',v_receipt.encounter_id,'encounter_revision',v_receipt.encounter_revision,
    'actor_id',v_receipt.actor_id,'profile_revision',v_receipt.profile_revision,
    'profile_digest',v_receipt.profile_digest,'dex_score',v_receipt.dex_score,
    'dex_modifier',v_receipt.dex_modifier,'natural',v_receipt.natural,
    'initiative_total',v_receipt.initiative_total
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.s02_get_npc_initiative_receipts_v1(
  p_room_id uuid,
  p_encounter_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_combat
AS $function$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_expected integer;
  v_received integer;
  v_results jsonb;
  v_missing jsonb;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'S02_NPC_RECEIPT_READ_SERVICE_REQUIRED';
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','not_found'); END IF;

  SELECT count(*)::integer INTO v_expected
    FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs');
  SELECT coalesce(jsonb_agg(jsonb_build_object(
      'actor_id',r.actor_id,'receipt_id',r.receipt_id,
      'encounter_revision',r.encounter_revision,'profile_revision',r.profile_revision,
      'profile_digest',r.profile_digest,'dex_score',r.dex_score,
      'dex_modifier',r.dex_modifier,'natural',r.natural,
      'initiative_total',r.initiative_total
    ) ORDER BY r.actor_id),'[]'::jsonb),count(*)::integer
    INTO v_results,v_received
    FROM gm_combat.npc_initiative_receipts r
   WHERE r.encounter_id=p_encounter_id AND r.room_id=p_room_id
     AND EXISTS (
       SELECT 1 FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs') n(value)
        WHERE n.value->>'actor_id'=r.actor_id
     );

  SELECT coalesce(jsonb_agg(n.value->>'actor_id' ORDER BY n.value->>'actor_id'),'[]'::jsonb)
    INTO v_missing
    FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs') n(value)
   WHERE NOT EXISTS (
     SELECT 1 FROM gm_combat.npc_initiative_receipts r
      WHERE r.encounter_id=p_encounter_id AND r.room_id=p_room_id
        AND r.actor_id=n.value->>'actor_id'
   );

  RETURN jsonb_build_object(
    'status',CASE WHEN v_received=v_expected THEN 'ready' ELSE 'pending' END,
    'encounter_id',p_encounter_id,'encounter_revision',v_encounter.revision,
    'expected_count',v_expected,'received_count',v_received,
    'missing_actor_ids',v_missing,'results',v_results
  );
END;
$function$;

ALTER TABLE gm_combat.npc_combat_profiles OWNER TO postgres;
ALTER TABLE gm_combat.npc_initiative_receipts OWNER TO postgres;
ALTER FUNCTION public.gm_v5_put_npc_combat_profile_v1(uuid,uuid,uuid,jsonb) OWNER TO postgres;
ALTER FUNCTION public.s02_roll_npc_initiative_v1(uuid,uuid,bigint,uuid,text,integer,text,uuid) OWNER TO postgres;
ALTER FUNCTION public.s02_get_npc_initiative_receipts_v1(uuid,uuid) OWNER TO postgres;

REVOKE ALL ON FUNCTION public.gm_v5_put_npc_combat_profile_v1(uuid,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.s02_roll_npc_initiative_v1(uuid,uuid,bigint,uuid,text,integer,text,uuid) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.s02_get_npc_initiative_receipts_v1(uuid,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_put_npc_combat_profile_v1(uuid,uuid,uuid,jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.s02_roll_npc_initiative_v1(uuid,uuid,bigint,uuid,text,integer,text,uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.s02_get_npc_initiative_receipts_v1(uuid,uuid) TO service_role;

NOTIFY pgrst,'reload schema';
COMMIT;

    THEN (p_profile #>> '{statBlock,hitPoints,current}')::integer ELSE NULL END;
  v_hp_maximum := CASE WHEN jsonb_typeof(p_profile #> '{statBlock,hitPoints,maximum}')='number'
      AND (p_profile #>> '{statBlock,hitPoints,maximum}') ~ '^[0-9]{1,5}
  IF p_profile->>'schemaVersion' IS DISTINCT FROM '1'
     OR p_profile->>'roomId' IS DISTINCT FROM p_room_id::text
     OR v_actor_id IS NULL OR v_actor_id !~ '^npc:[a-z0-9][a-z0-9_-]{1,78}$'
     OR p_profile->>'ruleset' IS DISTINCT FROM 'dnd5e-2014'
     OR p_profile->>'entityKind' NOT IN ('npc','monster','summon')
     OR coalesce(length(trim(p_profile->>'name')),0) NOT BETWEEN 1 AND 100
     OR v_revision IS NULL OR v_revision < 1
     OR v_digest IS NULL OR v_digest !~ '^sha256:[0-9a-f]{64}$'
     OR v_dex IS NULL OR v_dex NOT BETWEEN 1 AND 30
     OR jsonb_typeof(p_profile->'statBlock') IS DISTINCT FROM 'object'
     OR jsonb_typeof(p_profile->'provenance') IS DISTINCT FROM 'object'
     OR p_profile #>> '{provenance,ruleset}' IS DISTINCT FROM 'dnd5e-2014'
     OR p_profile #>> '{approval,status}' IS DISTINCT FROM 'approved'
     OR p_profile #>> '{approval,approvedBy}' IS DISTINCT FROM p_gm_user_id::text
     OR p_profile #>> '{approval,approvedDigest}' IS DISTINCT FROM v_digest
     OR coalesce(p_profile #>> '{approval,approvedAt}','') = ''
     OR p_profile #>> '{approval,approvedAt}' !~ '^20[0-9]{2}-[0-9]{2}-[0-9]{2}T' THEN
    RAISE EXCEPTION 'V5_NPC_PROFILE_NOT_GM_APPROVED_OR_INVALID';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id
   FOR UPDATE;
  IF NOT FOUND OR v_encounter.created_by IS DISTINCT FROM p_gm_user_id
     OR v_encounter.status NOT IN ('collecting_initiative','active','paused')
     OR NOT EXISTS (
       SELECT 1 FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs') n(value)
        WHERE n.value->>'actor_id'=v_actor_id
     ) THEN
    RAISE EXCEPTION 'V5_NPC_PROFILE_ACTOR_NOT_IN_GM_ENCOUNTER';
  END IF;

  SELECT * INTO v_existing
    FROM gm_combat.npc_combat_profiles
   WHERE room_id=p_room_id AND actor_id=v_actor_id AND revision=v_revision;
  IF FOUND THEN
    IF v_existing.content_digest=v_digest AND v_existing.profile=p_profile
       AND v_existing.approved_by=p_gm_user_id THEN
      RETURN jsonb_build_object('status','duplicate','actor_id',v_actor_id,
        'revision',v_revision,'content_digest',v_digest);
    END IF;
    RAISE EXCEPTION 'V5_NPC_PROFILE_REVISION_IMMUTABLE';
  END IF;

  SELECT coalesce(max(revision),0) INTO v_latest
    FROM gm_combat.npc_combat_profiles
   WHERE room_id=p_room_id AND actor_id=v_actor_id;
  IF v_revision <> v_latest + 1 THEN
    RAISE EXCEPTION 'V5_NPC_PROFILE_REVISION_CONFLICT';
  END IF;

  INSERT INTO gm_combat.npc_combat_profiles(
    room_id,actor_id,revision,content_digest,profile,approved_by,approved_at
  ) VALUES (
    p_room_id,v_actor_id,v_revision,v_digest,p_profile,p_gm_user_id,
    (p_profile #>> '{approval,approvedAt}')::timestamptz
  );

  RETURN jsonb_build_object('status','committed','actor_id',v_actor_id,
    'revision',v_revision,'content_digest',v_digest);
END;
$function$;

CREATE OR REPLACE FUNCTION public.s02_roll_npc_initiative_v1(
  p_room_id uuid,
  p_encounter_id uuid,
  p_encounter_revision bigint,
  p_gm_user_id uuid,
  p_actor_id text,
  p_profile_revision integer,
  p_profile_digest text,
  p_operation_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_combat
AS $function$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_profile gm_combat.npc_combat_profiles%ROWTYPE;
  v_existing gm_combat.npc_initiative_receipts%ROWTYPE;
  v_dex integer;
  v_modifier integer;
  v_natural integer;
  v_receipt gm_combat.npc_initiative_receipts%ROWTYPE;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'S02_NPC_DICE_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_encounter_id IS NULL OR p_encounter_revision IS NULL
     OR p_gm_user_id IS NULL OR p_actor_id IS NULL
     OR p_actor_id !~ '^npc:[a-z0-9][a-z0-9_-]{1,78}$'
     OR p_profile_revision IS NULL OR p_profile_digest IS NULL
     OR p_profile_digest !~ '^sha256:[0-9a-f]{64}$'
     OR p_operation_id IS NULL THEN
    RAISE EXCEPTION 'S02_NPC_INITIATIVE_INPUT_INVALID';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id
   FOR UPDATE;
  IF NOT FOUND OR v_encounter.created_by IS DISTINCT FROM p_gm_user_id
     OR v_encounter.status <> 'collecting_initiative'
     OR v_encounter.revision IS DISTINCT FROM p_encounter_revision
     OR NOT EXISTS (
       SELECT 1 FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs') n(value)
        WHERE n.value->>'actor_id'=p_actor_id
     ) THEN
    RAISE EXCEPTION 'S02_NPC_INITIATIVE_ENCOUNTER_OR_GM_MISMATCH';
  END IF;

  SELECT * INTO v_profile
    FROM gm_combat.npc_combat_profiles
   WHERE room_id=p_room_id AND actor_id=p_actor_id
     AND revision=p_profile_revision AND content_digest=p_profile_digest
     AND approved_by=p_gm_user_id
   FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_NPC_INITIATIVE_PROFILE_NOT_APPROVED'; END IF;

  v_dex := (v_profile.profile #>> '{statBlock,abilityScores,dex}')::integer;
  v_modifier := floor((v_dex-10)::numeric/2)::integer;
  SELECT * INTO v_existing
    FROM gm_combat.npc_initiative_receipts
   WHERE encounter_id=p_encounter_id AND actor_id=p_actor_id;
  IF FOUND THEN
    IF v_existing.operation_id=p_operation_id
       AND v_existing.profile_revision=p_profile_revision
       AND v_existing.profile_digest=p_profile_digest
       AND v_existing.encounter_revision=p_encounter_revision THEN
      RETURN jsonb_build_object(
        'status','duplicate','receipt_id',v_existing.receipt_id,'room_id',v_existing.room_id,
        'encounter_id',v_existing.encounter_id,'encounter_revision',v_existing.encounter_revision,
        'actor_id',v_existing.actor_id,'profile_revision',v_existing.profile_revision,
        'profile_digest',v_existing.profile_digest,'dex_score',v_existing.dex_score,
        'dex_modifier',v_existing.dex_modifier,'natural',v_existing.natural,
        'initiative_total',v_existing.initiative_total
      );
    END IF;
    RAISE EXCEPTION 'S02_NPC_INITIATIVE_ALREADY_ROLLED';
  END IF;

  SELECT * INTO v_existing FROM gm_combat.npc_initiative_receipts
   WHERE room_id=p_room_id AND operation_id=p_operation_id;
  IF FOUND THEN RAISE EXCEPTION 'S02_NPC_INITIATIVE_OPERATION_REUSED'; END IF;

  v_natural := 1 + floor(random()*20)::integer;
  INSERT INTO gm_combat.npc_initiative_receipts(
    room_id,encounter_id,encounter_revision,actor_id,profile_revision,
    profile_digest,dex_score,dex_modifier,natural,operation_id,rolled_by
  ) VALUES (
    p_room_id,p_encounter_id,p_encounter_revision,p_actor_id,p_profile_revision,
    p_profile_digest,v_dex,v_modifier,v_natural,p_operation_id,p_gm_user_id
  ) RETURNING * INTO v_receipt;

  RETURN jsonb_build_object(
    'status','ready','receipt_id',v_receipt.receipt_id,'room_id',v_receipt.room_id,
    'encounter_id',v_receipt.encounter_id,'encounter_revision',v_receipt.encounter_revision,
    'actor_id',v_receipt.actor_id,'profile_revision',v_receipt.profile_revision,
    'profile_digest',v_receipt.profile_digest,'dex_score',v_receipt.dex_score,
    'dex_modifier',v_receipt.dex_modifier,'natural',v_receipt.natural,
    'initiative_total',v_receipt.initiative_total
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.s02_get_npc_initiative_receipts_v1(
  p_room_id uuid,
  p_encounter_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_combat
AS $function$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_expected integer;
  v_received integer;
  v_results jsonb;
  v_missing jsonb;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'S02_NPC_RECEIPT_READ_SERVICE_REQUIRED';
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','not_found'); END IF;

  SELECT count(*)::integer INTO v_expected
    FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs');
  SELECT coalesce(jsonb_agg(jsonb_build_object(
      'actor_id',r.actor_id,'receipt_id',r.receipt_id,
      'encounter_revision',r.encounter_revision,'profile_revision',r.profile_revision,
      'profile_digest',r.profile_digest,'dex_score',r.dex_score,
      'dex_modifier',r.dex_modifier,'natural',r.natural,
      'initiative_total',r.initiative_total
    ) ORDER BY r.actor_id),'[]'::jsonb),count(*)::integer
    INTO v_results,v_received
    FROM gm_combat.npc_initiative_receipts r
   WHERE r.encounter_id=p_encounter_id AND r.room_id=p_room_id
     AND EXISTS (
       SELECT 1 FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs') n(value)
        WHERE n.value->>'actor_id'=r.actor_id
     );

  SELECT coalesce(jsonb_agg(n.value->>'actor_id' ORDER BY n.value->>'actor_id'),'[]'::jsonb)
    INTO v_missing
    FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs') n(value)
   WHERE NOT EXISTS (
     SELECT 1 FROM gm_combat.npc_initiative_receipts r
      WHERE r.encounter_id=p_encounter_id AND r.room_id=p_room_id
        AND r.actor_id=n.value->>'actor_id'
   );

  RETURN jsonb_build_object(
    'status',CASE WHEN v_received=v_expected THEN 'ready' ELSE 'pending' END,
    'encounter_id',p_encounter_id,'encounter_revision',v_encounter.revision,
    'expected_count',v_expected,'received_count',v_received,
    'missing_actor_ids',v_missing,'results',v_results
  );
END;
$function$;

ALTER TABLE gm_combat.npc_combat_profiles OWNER TO postgres;
ALTER TABLE gm_combat.npc_initiative_receipts OWNER TO postgres;
ALTER FUNCTION public.gm_v5_put_npc_combat_profile_v1(uuid,uuid,uuid,jsonb) OWNER TO postgres;
ALTER FUNCTION public.s02_roll_npc_initiative_v1(uuid,uuid,bigint,uuid,text,integer,text,uuid) OWNER TO postgres;
ALTER FUNCTION public.s02_get_npc_initiative_receipts_v1(uuid,uuid) OWNER TO postgres;

REVOKE ALL ON FUNCTION public.gm_v5_put_npc_combat_profile_v1(uuid,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.s02_roll_npc_initiative_v1(uuid,uuid,bigint,uuid,text,integer,text,uuid) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.s02_get_npc_initiative_receipts_v1(uuid,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_put_npc_combat_profile_v1(uuid,uuid,uuid,jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.s02_roll_npc_initiative_v1(uuid,uuid,bigint,uuid,text,integer,text,uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.s02_get_npc_initiative_receipts_v1(uuid,uuid) TO service_role;

NOTIFY pgrst,'reload schema';
COMMIT;

    THEN (p_profile #>> '{statBlock,hitPoints,maximum}')::integer ELSE NULL END;
  v_hp_temporary := CASE WHEN jsonb_typeof(p_profile #> '{statBlock,hitPoints,temporary}')='number'
      AND (p_profile #>> '{statBlock,hitPoints,temporary}') ~ '^[0-9]{1,5}
  IF p_profile->>'schemaVersion' IS DISTINCT FROM '1'
     OR p_profile->>'roomId' IS DISTINCT FROM p_room_id::text
     OR v_actor_id IS NULL OR v_actor_id !~ '^npc:[a-z0-9][a-z0-9_-]{1,78}$'
     OR p_profile->>'ruleset' IS DISTINCT FROM 'dnd5e-2014'
     OR p_profile->>'entityKind' NOT IN ('npc','monster','summon')
     OR coalesce(length(trim(p_profile->>'name')),0) NOT BETWEEN 1 AND 100
     OR v_revision IS NULL OR v_revision < 1
     OR v_digest IS NULL OR v_digest !~ '^sha256:[0-9a-f]{64}$'
     OR v_dex IS NULL OR v_dex NOT BETWEEN 1 AND 30
     OR jsonb_typeof(p_profile->'statBlock') IS DISTINCT FROM 'object'
     OR jsonb_typeof(p_profile->'provenance') IS DISTINCT FROM 'object'
     OR p_profile #>> '{provenance,ruleset}' IS DISTINCT FROM 'dnd5e-2014'
     OR p_profile #>> '{approval,status}' IS DISTINCT FROM 'approved'
     OR p_profile #>> '{approval,approvedBy}' IS DISTINCT FROM p_gm_user_id::text
     OR p_profile #>> '{approval,approvedDigest}' IS DISTINCT FROM v_digest
     OR coalesce(p_profile #>> '{approval,approvedAt}','') = ''
     OR p_profile #>> '{approval,approvedAt}' !~ '^20[0-9]{2}-[0-9]{2}-[0-9]{2}T' THEN
    RAISE EXCEPTION 'V5_NPC_PROFILE_NOT_GM_APPROVED_OR_INVALID';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id
   FOR UPDATE;
  IF NOT FOUND OR v_encounter.created_by IS DISTINCT FROM p_gm_user_id
     OR v_encounter.status NOT IN ('collecting_initiative','active','paused')
     OR NOT EXISTS (
       SELECT 1 FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs') n(value)
        WHERE n.value->>'actor_id'=v_actor_id
     ) THEN
    RAISE EXCEPTION 'V5_NPC_PROFILE_ACTOR_NOT_IN_GM_ENCOUNTER';
  END IF;

  SELECT * INTO v_existing
    FROM gm_combat.npc_combat_profiles
   WHERE room_id=p_room_id AND actor_id=v_actor_id AND revision=v_revision;
  IF FOUND THEN
    IF v_existing.content_digest=v_digest AND v_existing.profile=p_profile
       AND v_existing.approved_by=p_gm_user_id THEN
      RETURN jsonb_build_object('status','duplicate','actor_id',v_actor_id,
        'revision',v_revision,'content_digest',v_digest);
    END IF;
    RAISE EXCEPTION 'V5_NPC_PROFILE_REVISION_IMMUTABLE';
  END IF;

  SELECT coalesce(max(revision),0) INTO v_latest
    FROM gm_combat.npc_combat_profiles
   WHERE room_id=p_room_id AND actor_id=v_actor_id;
  IF v_revision <> v_latest + 1 THEN
    RAISE EXCEPTION 'V5_NPC_PROFILE_REVISION_CONFLICT';
  END IF;

  INSERT INTO gm_combat.npc_combat_profiles(
    room_id,actor_id,revision,content_digest,profile,approved_by,approved_at
  ) VALUES (
    p_room_id,v_actor_id,v_revision,v_digest,p_profile,p_gm_user_id,
    (p_profile #>> '{approval,approvedAt}')::timestamptz
  );

  RETURN jsonb_build_object('status','committed','actor_id',v_actor_id,
    'revision',v_revision,'content_digest',v_digest);
END;
$function$;

CREATE OR REPLACE FUNCTION public.s02_roll_npc_initiative_v1(
  p_room_id uuid,
  p_encounter_id uuid,
  p_encounter_revision bigint,
  p_gm_user_id uuid,
  p_actor_id text,
  p_profile_revision integer,
  p_profile_digest text,
  p_operation_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_combat
AS $function$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_profile gm_combat.npc_combat_profiles%ROWTYPE;
  v_existing gm_combat.npc_initiative_receipts%ROWTYPE;
  v_dex integer;
  v_modifier integer;
  v_natural integer;
  v_receipt gm_combat.npc_initiative_receipts%ROWTYPE;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'S02_NPC_DICE_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_encounter_id IS NULL OR p_encounter_revision IS NULL
     OR p_gm_user_id IS NULL OR p_actor_id IS NULL
     OR p_actor_id !~ '^npc:[a-z0-9][a-z0-9_-]{1,78}$'
     OR p_profile_revision IS NULL OR p_profile_digest IS NULL
     OR p_profile_digest !~ '^sha256:[0-9a-f]{64}$'
     OR p_operation_id IS NULL THEN
    RAISE EXCEPTION 'S02_NPC_INITIATIVE_INPUT_INVALID';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id
   FOR UPDATE;
  IF NOT FOUND OR v_encounter.created_by IS DISTINCT FROM p_gm_user_id
     OR v_encounter.status <> 'collecting_initiative'
     OR v_encounter.revision IS DISTINCT FROM p_encounter_revision
     OR NOT EXISTS (
       SELECT 1 FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs') n(value)
        WHERE n.value->>'actor_id'=p_actor_id
     ) THEN
    RAISE EXCEPTION 'S02_NPC_INITIATIVE_ENCOUNTER_OR_GM_MISMATCH';
  END IF;

  SELECT * INTO v_profile
    FROM gm_combat.npc_combat_profiles
   WHERE room_id=p_room_id AND actor_id=p_actor_id
     AND revision=p_profile_revision AND content_digest=p_profile_digest
     AND approved_by=p_gm_user_id
   FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_NPC_INITIATIVE_PROFILE_NOT_APPROVED'; END IF;

  v_dex := (v_profile.profile #>> '{statBlock,abilityScores,dex}')::integer;
  v_modifier := floor((v_dex-10)::numeric/2)::integer;
  SELECT * INTO v_existing
    FROM gm_combat.npc_initiative_receipts
   WHERE encounter_id=p_encounter_id AND actor_id=p_actor_id;
  IF FOUND THEN
    IF v_existing.operation_id=p_operation_id
       AND v_existing.profile_revision=p_profile_revision
       AND v_existing.profile_digest=p_profile_digest
       AND v_existing.encounter_revision=p_encounter_revision THEN
      RETURN jsonb_build_object(
        'status','duplicate','receipt_id',v_existing.receipt_id,'room_id',v_existing.room_id,
        'encounter_id',v_existing.encounter_id,'encounter_revision',v_existing.encounter_revision,
        'actor_id',v_existing.actor_id,'profile_revision',v_existing.profile_revision,
        'profile_digest',v_existing.profile_digest,'dex_score',v_existing.dex_score,
        'dex_modifier',v_existing.dex_modifier,'natural',v_existing.natural,
        'initiative_total',v_existing.initiative_total
      );
    END IF;
    RAISE EXCEPTION 'S02_NPC_INITIATIVE_ALREADY_ROLLED';
  END IF;

  SELECT * INTO v_existing FROM gm_combat.npc_initiative_receipts
   WHERE room_id=p_room_id AND operation_id=p_operation_id;
  IF FOUND THEN RAISE EXCEPTION 'S02_NPC_INITIATIVE_OPERATION_REUSED'; END IF;

  v_natural := 1 + floor(random()*20)::integer;
  INSERT INTO gm_combat.npc_initiative_receipts(
    room_id,encounter_id,encounter_revision,actor_id,profile_revision,
    profile_digest,dex_score,dex_modifier,natural,operation_id,rolled_by
  ) VALUES (
    p_room_id,p_encounter_id,p_encounter_revision,p_actor_id,p_profile_revision,
    p_profile_digest,v_dex,v_modifier,v_natural,p_operation_id,p_gm_user_id
  ) RETURNING * INTO v_receipt;

  RETURN jsonb_build_object(
    'status','ready','receipt_id',v_receipt.receipt_id,'room_id',v_receipt.room_id,
    'encounter_id',v_receipt.encounter_id,'encounter_revision',v_receipt.encounter_revision,
    'actor_id',v_receipt.actor_id,'profile_revision',v_receipt.profile_revision,
    'profile_digest',v_receipt.profile_digest,'dex_score',v_receipt.dex_score,
    'dex_modifier',v_receipt.dex_modifier,'natural',v_receipt.natural,
    'initiative_total',v_receipt.initiative_total
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.s02_get_npc_initiative_receipts_v1(
  p_room_id uuid,
  p_encounter_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_combat
AS $function$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_expected integer;
  v_received integer;
  v_results jsonb;
  v_missing jsonb;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'S02_NPC_RECEIPT_READ_SERVICE_REQUIRED';
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','not_found'); END IF;

  SELECT count(*)::integer INTO v_expected
    FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs');
  SELECT coalesce(jsonb_agg(jsonb_build_object(
      'actor_id',r.actor_id,'receipt_id',r.receipt_id,
      'encounter_revision',r.encounter_revision,'profile_revision',r.profile_revision,
      'profile_digest',r.profile_digest,'dex_score',r.dex_score,
      'dex_modifier',r.dex_modifier,'natural',r.natural,
      'initiative_total',r.initiative_total
    ) ORDER BY r.actor_id),'[]'::jsonb),count(*)::integer
    INTO v_results,v_received
    FROM gm_combat.npc_initiative_receipts r
   WHERE r.encounter_id=p_encounter_id AND r.room_id=p_room_id
     AND EXISTS (
       SELECT 1 FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs') n(value)
        WHERE n.value->>'actor_id'=r.actor_id
     );

  SELECT coalesce(jsonb_agg(n.value->>'actor_id' ORDER BY n.value->>'actor_id'),'[]'::jsonb)
    INTO v_missing
    FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs') n(value)
   WHERE NOT EXISTS (
     SELECT 1 FROM gm_combat.npc_initiative_receipts r
      WHERE r.encounter_id=p_encounter_id AND r.room_id=p_room_id
        AND r.actor_id=n.value->>'actor_id'
   );

  RETURN jsonb_build_object(
    'status',CASE WHEN v_received=v_expected THEN 'ready' ELSE 'pending' END,
    'encounter_id',p_encounter_id,'encounter_revision',v_encounter.revision,
    'expected_count',v_expected,'received_count',v_received,
    'missing_actor_ids',v_missing,'results',v_results
  );
END;
$function$;

ALTER TABLE gm_combat.npc_combat_profiles OWNER TO postgres;
ALTER TABLE gm_combat.npc_initiative_receipts OWNER TO postgres;
ALTER FUNCTION public.gm_v5_put_npc_combat_profile_v1(uuid,uuid,uuid,jsonb) OWNER TO postgres;
ALTER FUNCTION public.s02_roll_npc_initiative_v1(uuid,uuid,bigint,uuid,text,integer,text,uuid) OWNER TO postgres;
ALTER FUNCTION public.s02_get_npc_initiative_receipts_v1(uuid,uuid) OWNER TO postgres;

REVOKE ALL ON FUNCTION public.gm_v5_put_npc_combat_profile_v1(uuid,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.s02_roll_npc_initiative_v1(uuid,uuid,bigint,uuid,text,integer,text,uuid) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.s02_get_npc_initiative_receipts_v1(uuid,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_put_npc_combat_profile_v1(uuid,uuid,uuid,jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.s02_roll_npc_initiative_v1(uuid,uuid,bigint,uuid,text,integer,text,uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.s02_get_npc_initiative_receipts_v1(uuid,uuid) TO service_role;

NOTIFY pgrst,'reload schema';
COMMIT;

    THEN (p_profile #>> '{statBlock,hitPoints,temporary}')::integer ELSE NULL END;

  IF p_profile->>'schemaVersion' IS DISTINCT FROM '1'
     OR p_profile->>'roomId' IS DISTINCT FROM p_room_id::text
     OR v_actor_id IS NULL OR v_actor_id !~ '^npc:[a-z0-9][a-z0-9_-]{1,78}$'
     OR p_profile->>'ruleset' IS DISTINCT FROM 'dnd5e-2014'
     OR p_profile->>'entityKind' NOT IN ('npc','monster','summon')
     OR coalesce(length(trim(p_profile->>'name')),0) NOT BETWEEN 1 AND 100
     OR v_revision IS NULL OR v_revision < 1
     OR v_digest IS NULL OR v_digest !~ '^sha256:[0-9a-f]{64}$'
     OR v_dex IS NULL OR v_dex NOT BETWEEN 1 AND 30
     OR jsonb_typeof(p_profile->'statBlock') IS DISTINCT FROM 'object'
     OR jsonb_typeof(p_profile->'provenance') IS DISTINCT FROM 'object'
     OR p_profile #>> '{provenance,ruleset}' IS DISTINCT FROM 'dnd5e-2014'
     OR p_profile #>> '{approval,status}' IS DISTINCT FROM 'approved'
     OR p_profile #>> '{approval,approvedBy}' IS DISTINCT FROM p_gm_user_id::text
     OR p_profile #>> '{approval,approvedDigest}' IS DISTINCT FROM v_digest
     OR coalesce(p_profile #>> '{approval,approvedAt}','') = ''
     OR p_profile #>> '{approval,approvedAt}' !~ '^20[0-9]{2}-[0-9]{2}-[0-9]{2}T' THEN
    RAISE EXCEPTION 'V5_NPC_PROFILE_NOT_GM_APPROVED_OR_INVALID';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id
   FOR UPDATE;
  IF NOT FOUND OR v_encounter.created_by IS DISTINCT FROM p_gm_user_id
     OR v_encounter.status NOT IN ('collecting_initiative','active','paused')
     OR NOT EXISTS (
       SELECT 1 FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs') n(value)
        WHERE n.value->>'actor_id'=v_actor_id
     ) THEN
    RAISE EXCEPTION 'V5_NPC_PROFILE_ACTOR_NOT_IN_GM_ENCOUNTER';
  END IF;

  SELECT * INTO v_existing
    FROM gm_combat.npc_combat_profiles
   WHERE room_id=p_room_id AND actor_id=v_actor_id AND revision=v_revision;
  IF FOUND THEN
    IF v_existing.content_digest=v_digest AND v_existing.profile=p_profile
       AND v_existing.approved_by=p_gm_user_id THEN
      RETURN jsonb_build_object('status','duplicate','actor_id',v_actor_id,
        'revision',v_revision,'content_digest',v_digest);
    END IF;
    RAISE EXCEPTION 'V5_NPC_PROFILE_REVISION_IMMUTABLE';
  END IF;

  SELECT coalesce(max(revision),0) INTO v_latest
    FROM gm_combat.npc_combat_profiles
   WHERE room_id=p_room_id AND actor_id=v_actor_id;
  IF v_revision <> v_latest + 1 THEN
    RAISE EXCEPTION 'V5_NPC_PROFILE_REVISION_CONFLICT';
  END IF;

  INSERT INTO gm_combat.npc_combat_profiles(
    room_id,actor_id,revision,content_digest,profile,approved_by,approved_at
  ) VALUES (
    p_room_id,v_actor_id,v_revision,v_digest,p_profile,p_gm_user_id,
    (p_profile #>> '{approval,approvedAt}')::timestamptz
  );

  RETURN jsonb_build_object('status','committed','actor_id',v_actor_id,
    'revision',v_revision,'content_digest',v_digest);
END;
$function$;

CREATE OR REPLACE FUNCTION public.s02_roll_npc_initiative_v1(
  p_room_id uuid,
  p_encounter_id uuid,
  p_encounter_revision bigint,
  p_gm_user_id uuid,
  p_actor_id text,
  p_profile_revision integer,
  p_profile_digest text,
  p_operation_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_combat
AS $function$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_profile gm_combat.npc_combat_profiles%ROWTYPE;
  v_existing gm_combat.npc_initiative_receipts%ROWTYPE;
  v_dex integer;
  v_modifier integer;
  v_natural integer;
  v_receipt gm_combat.npc_initiative_receipts%ROWTYPE;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'S02_NPC_DICE_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_encounter_id IS NULL OR p_encounter_revision IS NULL
     OR p_gm_user_id IS NULL OR p_actor_id IS NULL
     OR p_actor_id !~ '^npc:[a-z0-9][a-z0-9_-]{1,78}$'
     OR p_profile_revision IS NULL OR p_profile_digest IS NULL
     OR p_profile_digest !~ '^sha256:[0-9a-f]{64}$'
     OR p_operation_id IS NULL THEN
    RAISE EXCEPTION 'S02_NPC_INITIATIVE_INPUT_INVALID';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id
   FOR UPDATE;
  IF NOT FOUND OR v_encounter.created_by IS DISTINCT FROM p_gm_user_id
     OR v_encounter.status <> 'collecting_initiative'
     OR v_encounter.revision IS DISTINCT FROM p_encounter_revision
     OR NOT EXISTS (
       SELECT 1 FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs') n(value)
        WHERE n.value->>'actor_id'=p_actor_id
     ) THEN
    RAISE EXCEPTION 'S02_NPC_INITIATIVE_ENCOUNTER_OR_GM_MISMATCH';
  END IF;

  SELECT * INTO v_profile
    FROM gm_combat.npc_combat_profiles
   WHERE room_id=p_room_id AND actor_id=p_actor_id
     AND revision=p_profile_revision AND content_digest=p_profile_digest
     AND approved_by=p_gm_user_id
   FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_NPC_INITIATIVE_PROFILE_NOT_APPROVED'; END IF;

  v_dex := (v_profile.profile #>> '{statBlock,abilityScores,dex}')::integer;
  v_modifier := floor((v_dex-10)::numeric/2)::integer;
  SELECT * INTO v_existing
    FROM gm_combat.npc_initiative_receipts
   WHERE encounter_id=p_encounter_id AND actor_id=p_actor_id;
  IF FOUND THEN
    IF v_existing.operation_id=p_operation_id
       AND v_existing.profile_revision=p_profile_revision
       AND v_existing.profile_digest=p_profile_digest
       AND v_existing.encounter_revision=p_encounter_revision THEN
      RETURN jsonb_build_object(
        'status','duplicate','receipt_id',v_existing.receipt_id,'room_id',v_existing.room_id,
        'encounter_id',v_existing.encounter_id,'encounter_revision',v_existing.encounter_revision,
        'actor_id',v_existing.actor_id,'profile_revision',v_existing.profile_revision,
        'profile_digest',v_existing.profile_digest,'dex_score',v_existing.dex_score,
        'dex_modifier',v_existing.dex_modifier,'natural',v_existing.natural,
        'initiative_total',v_existing.initiative_total
      );
    END IF;
    RAISE EXCEPTION 'S02_NPC_INITIATIVE_ALREADY_ROLLED';
  END IF;

  SELECT * INTO v_existing FROM gm_combat.npc_initiative_receipts
   WHERE room_id=p_room_id AND operation_id=p_operation_id;
  IF FOUND THEN RAISE EXCEPTION 'S02_NPC_INITIATIVE_OPERATION_REUSED'; END IF;

  v_natural := 1 + floor(random()*20)::integer;
  INSERT INTO gm_combat.npc_initiative_receipts(
    room_id,encounter_id,encounter_revision,actor_id,profile_revision,
    profile_digest,dex_score,dex_modifier,natural,operation_id,rolled_by
  ) VALUES (
    p_room_id,p_encounter_id,p_encounter_revision,p_actor_id,p_profile_revision,
    p_profile_digest,v_dex,v_modifier,v_natural,p_operation_id,p_gm_user_id
  ) RETURNING * INTO v_receipt;

  RETURN jsonb_build_object(
    'status','ready','receipt_id',v_receipt.receipt_id,'room_id',v_receipt.room_id,
    'encounter_id',v_receipt.encounter_id,'encounter_revision',v_receipt.encounter_revision,
    'actor_id',v_receipt.actor_id,'profile_revision',v_receipt.profile_revision,
    'profile_digest',v_receipt.profile_digest,'dex_score',v_receipt.dex_score,
    'dex_modifier',v_receipt.dex_modifier,'natural',v_receipt.natural,
    'initiative_total',v_receipt.initiative_total
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.s02_get_npc_initiative_receipts_v1(
  p_room_id uuid,
  p_encounter_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_combat
AS $function$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_expected integer;
  v_received integer;
  v_results jsonb;
  v_missing jsonb;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'S02_NPC_RECEIPT_READ_SERVICE_REQUIRED';
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','not_found'); END IF;

  SELECT count(*)::integer INTO v_expected
    FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs');
  SELECT coalesce(jsonb_agg(jsonb_build_object(
      'actor_id',r.actor_id,'receipt_id',r.receipt_id,
      'encounter_revision',r.encounter_revision,'profile_revision',r.profile_revision,
      'profile_digest',r.profile_digest,'dex_score',r.dex_score,
      'dex_modifier',r.dex_modifier,'natural',r.natural,
      'initiative_total',r.initiative_total
    ) ORDER BY r.actor_id),'[]'::jsonb),count(*)::integer
    INTO v_results,v_received
    FROM gm_combat.npc_initiative_receipts r
   WHERE r.encounter_id=p_encounter_id AND r.room_id=p_room_id
     AND EXISTS (
       SELECT 1 FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs') n(value)
        WHERE n.value->>'actor_id'=r.actor_id
     );

  SELECT coalesce(jsonb_agg(n.value->>'actor_id' ORDER BY n.value->>'actor_id'),'[]'::jsonb)
    INTO v_missing
    FROM jsonb_array_elements(v_encounter.roster_snapshot->'npcs') n(value)
   WHERE NOT EXISTS (
     SELECT 1 FROM gm_combat.npc_initiative_receipts r
      WHERE r.encounter_id=p_encounter_id AND r.room_id=p_room_id
        AND r.actor_id=n.value->>'actor_id'
   );

  RETURN jsonb_build_object(
    'status',CASE WHEN v_received=v_expected THEN 'ready' ELSE 'pending' END,
    'encounter_id',p_encounter_id,'encounter_revision',v_encounter.revision,
    'expected_count',v_expected,'received_count',v_received,
    'missing_actor_ids',v_missing,'results',v_results
  );
END;
$function$;

ALTER TABLE gm_combat.npc_combat_profiles OWNER TO postgres;
ALTER TABLE gm_combat.npc_initiative_receipts OWNER TO postgres;
ALTER FUNCTION public.gm_v5_put_npc_combat_profile_v1(uuid,uuid,uuid,jsonb) OWNER TO postgres;
ALTER FUNCTION public.s02_roll_npc_initiative_v1(uuid,uuid,bigint,uuid,text,integer,text,uuid) OWNER TO postgres;
ALTER FUNCTION public.s02_get_npc_initiative_receipts_v1(uuid,uuid) OWNER TO postgres;

REVOKE ALL ON FUNCTION public.gm_v5_put_npc_combat_profile_v1(uuid,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.s02_roll_npc_initiative_v1(uuid,uuid,bigint,uuid,text,integer,text,uuid) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.s02_get_npc_initiative_receipts_v1(uuid,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_put_npc_combat_profile_v1(uuid,uuid,uuid,jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.s02_roll_npc_initiative_v1(uuid,uuid,bigint,uuid,text,integer,text,uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.s02_get_npc_initiative_receipts_v1(uuid,uuid) TO service_role;

NOTIFY pgrst,'reload schema';
COMMIT;
