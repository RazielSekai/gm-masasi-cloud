-- CORE-01A Runtime signer -> Combat public-key registry.
-- Additive and private. Runtime private keys never enter this schema.

BEGIN;

CREATE TABLE gm_combat.trusted_runtime_keys (
  key_id text PRIMARY KEY CHECK (key_id ~ '^[A-Za-z0-9._-]{1,120}$'),
  algorithm text NOT NULL CHECK (algorithm IN ('EdDSA','ES256')),
  public_jwk jsonb NOT NULL CHECK (
    jsonb_typeof(public_jwk) = 'object'
    AND NOT (public_jwk ? 'd')
    AND (
      (algorithm = 'EdDSA' AND public_jwk->>'kty' = 'OKP'
        AND public_jwk->>'crv' = 'Ed25519' AND public_jwk ? 'x')
      OR
      (algorithm = 'ES256' AND public_jwk->>'kty' = 'EC'
        AND public_jwk->>'crv' = 'P-256' AND public_jwk ? 'x' AND public_jwk ? 'y')
    )
  ),
  status text NOT NULL DEFAULT 'active'
    CHECK (status IN ('active','overlap','revoked','retired')),
  not_before timestamptz NOT NULL DEFAULT clock_timestamp(),
  not_after timestamptz,
  revoked_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CHECK (not_after IS NULL OR not_after > not_before),
  CHECK ((status = 'revoked') = (revoked_at IS NOT NULL))
);

REVOKE ALL ON TABLE gm_combat.trusted_runtime_keys FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION gm_combat.register_runtime_verification_key_v1(
  p_key_id text,
  p_algorithm text,
  p_public_jwk jsonb,
  p_not_before timestamptz DEFAULT clock_timestamp(),
  p_not_after timestamptz DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, gm_combat
AS $function$
DECLARE
  v_row gm_combat.trusted_runtime_keys%ROWTYPE;
BEGIN
  IF current_setting('request.jwt.claim.role', true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_COMBAT_OWNER_SERVICE_REQUIRED';
  END IF;

  IF p_key_id IS NULL OR p_key_id !~ '^[A-Za-z0-9._-]{1,120} OR jsonb_typeof(p_public_jwk) IS DISTINCT FROM 'object'
     OR p_public_jwk ? 'd'
     OR (p_algorithm = 'EdDSA' AND
       (p_public_jwk->>'kty' <> 'OKP' OR p_public_jwk->>'crv' <> 'Ed25519' OR NOT (p_public_jwk ? 'x')))
     OR (p_algorithm = 'ES256' AND
       (p_public_jwk->>'kty' <> 'EC' OR p_public_jwk->>'crv' <> 'P-256'
        OR NOT (p_public_jwk ? 'x') OR NOT (p_public_jwk ? 'y')))
     OR p_not_before IS NULL
     OR (p_not_after IS NOT NULL AND p_not_after <= p_not_before) THEN
    RAISE EXCEPTION 'V5_RUNTIME_KEY_INPUT_INVALID';
  END IF;

  SELECT * INTO v_row FROM gm_combat.trusted_runtime_keys WHERE key_id=p_key_id FOR UPDATE;
  IF FOUND THEN
    IF v_row.algorithm <> p_algorithm OR v_row.public_jwk <> p_public_jwk THEN
      RAISE EXCEPTION 'V5_RUNTIME_KEY_ID_IMMUTABLE';
    END IF;
  ELSE
    INSERT INTO gm_combat.trusted_runtime_keys(key_id,algorithm,public_jwk,not_before,not_after)
    VALUES (p_key_id,p_algorithm,p_public_jwk,p_not_before,p_not_after)
    RETURNING * INTO v_row;
  END IF;

  RETURN jsonb_build_object(
    'key_id',v_row.key_id,
    'algorithm',v_row.algorithm,
    'status',v_row.status,
    'not_before_ms',(extract(epoch FROM v_row.not_before)*1000)::bigint,
    'not_after_ms',CASE WHEN v_row.not_after IS NULL THEN NULL
      ELSE (extract(epoch FROM v_row.not_after)*1000)::bigint END
  );
END;
$function$;

CREATE OR REPLACE FUNCTION gm_combat.set_runtime_verification_key_status_v1(
  p_key_id text,
  p_status text,
  p_not_after timestamptz DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, gm_combat
AS $function$
DECLARE
  v_row gm_combat.trusted_runtime_keys%ROWTYPE;
BEGIN
  IF current_setting('request.jwt.claim.role', true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_COMBAT_OWNER_SERVICE_REQUIRED';
  END IF;
  IF p_status IS NULL OR p_status NOT IN ('active','overlap','revoked','retired') THEN
    RAISE EXCEPTION 'V5_RUNTIME_KEY_STATUS_INVALID';
  END IF;

  SELECT * INTO v_row FROM gm_combat.trusted_runtime_keys WHERE key_id=p_key_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'V5_RUNTIME_KEY_NOT_FOUND'; END IF;

  IF v_row.status IN ('revoked','retired') THEN
    IF v_row.status <> p_status THEN RAISE EXCEPTION 'V5_RUNTIME_KEY_TERMINAL_STATUS'; END IF;
    RETURN jsonb_build_object('key_id',v_row.key_id,'algorithm',v_row.algorithm,'status',v_row.status);
  END IF;
  IF v_row.status = p_status AND p_status IN ('active','overlap') THEN
    IF p_status = 'overlap' AND p_not_after IS DISTINCT FROM v_row.not_after THEN
      RAISE EXCEPTION 'V5_RUNTIME_KEY_OVERLAP_IMMUTABLE';
    END IF;
    RETURN jsonb_build_object('key_id',v_row.key_id,'algorithm',v_row.algorithm,'status',v_row.status);
  END IF;

  IF v_row.status = 'active' AND p_status NOT IN ('active','overlap','revoked') THEN
    RAISE EXCEPTION 'V5_RUNTIME_KEY_TRANSITION_INVALID';
  END IF;
  IF v_row.status = 'overlap' AND p_status NOT IN ('overlap','retired','revoked') THEN
    RAISE EXCEPTION 'V5_RUNTIME_KEY_TRANSITION_INVALID';
  END IF;

  IF p_status = 'overlap' THEN
    IF v_row.status <> 'active' OR p_not_after IS NULL
       OR p_not_after < clock_timestamp() + interval '150 seconds' THEN
      RAISE EXCEPTION 'V5_RUNTIME_KEY_OVERLAP_WINDOW_INVALID';
    END IF;
    UPDATE gm_combat.trusted_runtime_keys
       SET status='overlap', not_after=p_not_after
     WHERE key_id=p_key_id
     RETURNING * INTO v_row;
  ELSIF p_status = 'retired' THEN
    IF v_row.status <> 'overlap' OR v_row.not_after IS NULL
       OR clock_timestamp() < v_row.not_after THEN
      RAISE EXCEPTION 'V5_RUNTIME_KEY_OVERLAP_NOT_EXPIRED';
    END IF;
    UPDATE gm_combat.trusted_runtime_keys SET status='retired'
     WHERE key_id=p_key_id RETURNING * INTO v_row;
  ELSIF p_status = 'revoked' THEN
    UPDATE gm_combat.trusted_runtime_keys
       SET status='revoked', revoked_at=clock_timestamp()
     WHERE key_id=p_key_id RETURNING * INTO v_row;
  END IF;

  RETURN jsonb_build_object(
    'key_id',v_row.key_id,
    'algorithm',v_row.algorithm,
    'status',v_row.status,
    'not_before_ms',(extract(epoch FROM v_row.not_before)*1000)::bigint,
    'not_after_ms',CASE WHEN v_row.not_after IS NULL THEN NULL
      ELSE (extract(epoch FROM v_row.not_after)*1000)::bigint END,
    'revoked_at',v_row.revoked_at
  );
END;
$function$;

CREATE OR REPLACE FUNCTION gm_combat.get_runtime_verification_key_v1(
  p_key_id text
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, gm_combat
AS $function$
DECLARE
  v_row gm_combat.trusted_runtime_keys%ROWTYPE;
BEGIN
  IF current_setting('request.jwt.claim.role', true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_COMBAT_OWNER_SERVICE_REQUIRED';
  END IF;
  SELECT * INTO v_row FROM gm_combat.trusted_runtime_keys WHERE key_id=p_key_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','not_found','key_id',p_key_id); END IF;
  RETURN jsonb_build_object(
    'status',v_row.status,
    'key_id',v_row.key_id,
    'algorithm',v_row.algorithm,
    'public_jwk',v_row.public_jwk,
    'not_before_ms',(extract(epoch FROM v_row.not_before)*1000)::bigint,
    'not_after_ms',CASE WHEN v_row.not_after IS NULL THEN NULL
      ELSE (extract(epoch FROM v_row.not_after)*1000)::bigint END,
    'revoked_at',v_row.revoked_at
  );
END;
$function$;

ALTER TABLE gm_combat.trusted_runtime_keys OWNER TO postgres;
ALTER FUNCTION gm_combat.register_runtime_verification_key_v1(text,text,jsonb,timestamptz,timestamptz) OWNER TO postgres;
ALTER FUNCTION gm_combat.set_runtime_verification_key_status_v1(text,text,timestamptz) OWNER TO postgres;
ALTER FUNCTION gm_combat.get_runtime_verification_key_v1(text) OWNER TO postgres;

REVOKE ALL ON FUNCTION gm_combat.register_runtime_verification_key_v1(text,text,jsonb,timestamptz,timestamptz) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION gm_combat.set_runtime_verification_key_status_v1(text,text,timestamptz) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION gm_combat.get_runtime_verification_key_v1(text) FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION gm_combat.register_runtime_verification_key_v1(text,text,jsonb,timestamptz,timestamptz) TO service_role;
GRANT EXECUTE ON FUNCTION gm_combat.set_runtime_verification_key_status_v1(text,text,timestamptz) TO service_role;
GRANT EXECUTE ON FUNCTION gm_combat.get_runtime_verification_key_v1(text) TO service_role;

COMMIT;

     OR p_algorithm IS NULL OR p_algorithm NOT IN ('EdDSA','ES256')
     OR p_public_jwk IS NULL OR jsonb_typeof(p_public_jwk) IS DISTINCT FROM 'object'
     OR p_public_jwk ? 'd'
     OR (p_algorithm = 'EdDSA' AND
       (p_public_jwk->>'kty' <> 'OKP' OR p_public_jwk->>'crv' <> 'Ed25519' OR NOT (p_public_jwk ? 'x')))
     OR (p_algorithm = 'ES256' AND
       (p_public_jwk->>'kty' <> 'EC' OR p_public_jwk->>'crv' <> 'P-256'
        OR NOT (p_public_jwk ? 'x') OR NOT (p_public_jwk ? 'y')))
     OR p_not_before IS NULL
     OR (p_not_after IS NOT NULL AND p_not_after <= p_not_before) THEN
    RAISE EXCEPTION 'V5_RUNTIME_KEY_INPUT_INVALID';
  END IF;

  SELECT * INTO v_row FROM gm_combat.trusted_runtime_keys WHERE key_id=p_key_id FOR UPDATE;
  IF FOUND THEN
    IF v_row.algorithm <> p_algorithm OR v_row.public_jwk <> p_public_jwk THEN
      RAISE EXCEPTION 'V5_RUNTIME_KEY_ID_IMMUTABLE';
    END IF;
  ELSE
    INSERT INTO gm_combat.trusted_runtime_keys(key_id,algorithm,public_jwk,not_before,not_after)
    VALUES (p_key_id,p_algorithm,p_public_jwk,p_not_before,p_not_after)
    RETURNING * INTO v_row;
  END IF;

  RETURN jsonb_build_object(
    'key_id',v_row.key_id,
    'algorithm',v_row.algorithm,
    'status',v_row.status,
    'not_before_ms',(extract(epoch FROM v_row.not_before)*1000)::bigint,
    'not_after_ms',CASE WHEN v_row.not_after IS NULL THEN NULL
      ELSE (extract(epoch FROM v_row.not_after)*1000)::bigint END
  );
END;
$function$;

CREATE OR REPLACE FUNCTION gm_combat.set_runtime_verification_key_status_v1(
  p_key_id text,
  p_status text,
  p_not_after timestamptz DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, gm_combat
AS $function$
DECLARE
  v_row gm_combat.trusted_runtime_keys%ROWTYPE;
BEGIN
  IF current_setting('request.jwt.claim.role', true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_COMBAT_OWNER_SERVICE_REQUIRED';
  END IF;
  IF p_status NOT IN ('active','overlap','revoked','retired') THEN
    RAISE EXCEPTION 'V5_RUNTIME_KEY_STATUS_INVALID';
  END IF;

  SELECT * INTO v_row FROM gm_combat.trusted_runtime_keys WHERE key_id=p_key_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'V5_RUNTIME_KEY_NOT_FOUND'; END IF;

  IF v_row.status IN ('revoked','retired') THEN
    IF v_row.status <> p_status THEN RAISE EXCEPTION 'V5_RUNTIME_KEY_TERMINAL_STATUS'; END IF;
    RETURN jsonb_build_object('key_id',v_row.key_id,'algorithm',v_row.algorithm,'status',v_row.status);
  END IF;

  IF v_row.status = 'active' AND p_status NOT IN ('active','overlap','revoked') THEN
    RAISE EXCEPTION 'V5_RUNTIME_KEY_TRANSITION_INVALID';
  END IF;
  IF v_row.status = 'overlap' AND p_status NOT IN ('overlap','retired','revoked') THEN
    RAISE EXCEPTION 'V5_RUNTIME_KEY_TRANSITION_INVALID';
  END IF;

  IF p_status = 'overlap' THEN
    IF v_row.status <> 'active' OR p_not_after IS NULL
       OR p_not_after < clock_timestamp() + interval '150 seconds' THEN
      RAISE EXCEPTION 'V5_RUNTIME_KEY_OVERLAP_WINDOW_INVALID';
    END IF;
    UPDATE gm_combat.trusted_runtime_keys
       SET status='overlap', not_after=p_not_after
     WHERE key_id=p_key_id
     RETURNING * INTO v_row;
  ELSIF p_status = 'retired' THEN
    IF v_row.status <> 'overlap' OR v_row.not_after IS NULL
       OR clock_timestamp() < v_row.not_after THEN
      RAISE EXCEPTION 'V5_RUNTIME_KEY_OVERLAP_NOT_EXPIRED';
    END IF;
    UPDATE gm_combat.trusted_runtime_keys SET status='retired'
     WHERE key_id=p_key_id RETURNING * INTO v_row;
  ELSIF p_status = 'revoked' THEN
    UPDATE gm_combat.trusted_runtime_keys
       SET status='revoked', revoked_at=clock_timestamp()
     WHERE key_id=p_key_id RETURNING * INTO v_row;
  END IF;

  RETURN jsonb_build_object(
    'key_id',v_row.key_id,
    'algorithm',v_row.algorithm,
    'status',v_row.status,
    'not_before_ms',(extract(epoch FROM v_row.not_before)*1000)::bigint,
    'not_after_ms',CASE WHEN v_row.not_after IS NULL THEN NULL
      ELSE (extract(epoch FROM v_row.not_after)*1000)::bigint END,
    'revoked_at',v_row.revoked_at
  );
END;
$function$;

CREATE OR REPLACE FUNCTION gm_combat.get_runtime_verification_key_v1(
  p_key_id text
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, gm_combat
AS $function$
DECLARE
  v_row gm_combat.trusted_runtime_keys%ROWTYPE;
BEGIN
  IF current_setting('request.jwt.claim.role', true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_COMBAT_OWNER_SERVICE_REQUIRED';
  END IF;
  SELECT * INTO v_row FROM gm_combat.trusted_runtime_keys WHERE key_id=p_key_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','not_found','key_id',p_key_id); END IF;
  RETURN jsonb_build_object(
    'status',v_row.status,
    'key_id',v_row.key_id,
    'algorithm',v_row.algorithm,
    'public_jwk',v_row.public_jwk,
    'not_before_ms',(extract(epoch FROM v_row.not_before)*1000)::bigint,
    'not_after_ms',CASE WHEN v_row.not_after IS NULL THEN NULL
      ELSE (extract(epoch FROM v_row.not_after)*1000)::bigint END,
    'revoked_at',v_row.revoked_at
  );
END;
$function$;

ALTER TABLE gm_combat.trusted_runtime_keys OWNER TO postgres;
ALTER FUNCTION gm_combat.register_runtime_verification_key_v1(text,text,jsonb,timestamptz,timestamptz) OWNER TO postgres;
ALTER FUNCTION gm_combat.set_runtime_verification_key_status_v1(text,text,timestamptz) OWNER TO postgres;
ALTER FUNCTION gm_combat.get_runtime_verification_key_v1(text) OWNER TO postgres;

REVOKE ALL ON FUNCTION gm_combat.register_runtime_verification_key_v1(text,text,jsonb,timestamptz,timestamptz) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION gm_combat.set_runtime_verification_key_status_v1(text,text,timestamptz) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION gm_combat.get_runtime_verification_key_v1(text) FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION gm_combat.register_runtime_verification_key_v1(text,text,jsonb,timestamptz,timestamptz) TO service_role;
GRANT EXECUTE ON FUNCTION gm_combat.set_runtime_verification_key_status_v1(text,text,timestamptz) TO service_role;
GRANT EXECUTE ON FUNCTION gm_combat.get_runtime_verification_key_v1(text) TO service_role;

COMMIT;

     OR p_algorithm IS NULL OR p_algorithm NOT IN ('EdDSA','ES256')
     OR p_public_jwk IS NULL OR jsonb_typeof(p_public_jwk) IS DISTINCT FROM 'object'
     OR p_public_jwk ? 'd'
     OR (p_algorithm = 'EdDSA' AND
       (p_public_jwk->>'kty' <> 'OKP' OR p_public_jwk->>'crv' <> 'Ed25519' OR NOT (p_public_jwk ? 'x')))
     OR (p_algorithm = 'ES256' AND
       (p_public_jwk->>'kty' <> 'EC' OR p_public_jwk->>'crv' <> 'P-256'
        OR NOT (p_public_jwk ? 'x') OR NOT (p_public_jwk ? 'y')))
     OR p_not_before IS NULL
     OR (p_not_after IS NOT NULL AND p_not_after <= p_not_before) THEN
    RAISE EXCEPTION 'V5_RUNTIME_KEY_INPUT_INVALID';
  END IF;

  SELECT * INTO v_row FROM gm_combat.trusted_runtime_keys WHERE key_id=p_key_id FOR UPDATE;
  IF FOUND THEN
    IF v_row.algorithm <> p_algorithm OR v_row.public_jwk <> p_public_jwk THEN
      RAISE EXCEPTION 'V5_RUNTIME_KEY_ID_IMMUTABLE';
    END IF;
  ELSE
    INSERT INTO gm_combat.trusted_runtime_keys(key_id,algorithm,public_jwk,not_before,not_after)
    VALUES (p_key_id,p_algorithm,p_public_jwk,p_not_before,p_not_after)
    RETURNING * INTO v_row;
  END IF;

  RETURN jsonb_build_object(
    'key_id',v_row.key_id,
    'algorithm',v_row.algorithm,
    'status',v_row.status,
    'not_before_ms',(extract(epoch FROM v_row.not_before)*1000)::bigint,
    'not_after_ms',CASE WHEN v_row.not_after IS NULL THEN NULL
      ELSE (extract(epoch FROM v_row.not_after)*1000)::bigint END
  );
END;
$function$;

CREATE OR REPLACE FUNCTION gm_combat.set_runtime_verification_key_status_v1(
  p_key_id text,
  p_status text,
  p_not_after timestamptz DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, gm_combat
AS $function$
DECLARE
  v_row gm_combat.trusted_runtime_keys%ROWTYPE;
BEGIN
  IF current_setting('request.jwt.claim.role', true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_COMBAT_OWNER_SERVICE_REQUIRED';
  END IF;
  IF p_status IS NULL OR p_status NOT IN ('active','overlap','revoked','retired') THEN
    RAISE EXCEPTION 'V5_RUNTIME_KEY_STATUS_INVALID';
  END IF;

  SELECT * INTO v_row FROM gm_combat.trusted_runtime_keys WHERE key_id=p_key_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'V5_RUNTIME_KEY_NOT_FOUND'; END IF;

  IF v_row.status IN ('revoked','retired') THEN
    IF v_row.status <> p_status THEN RAISE EXCEPTION 'V5_RUNTIME_KEY_TERMINAL_STATUS'; END IF;
    RETURN jsonb_build_object('key_id',v_row.key_id,'algorithm',v_row.algorithm,'status',v_row.status);
  END IF;
  IF v_row.status = p_status AND p_status IN ('active','overlap') THEN
    IF p_status = 'overlap' AND p_not_after IS DISTINCT FROM v_row.not_after THEN
      RAISE EXCEPTION 'V5_RUNTIME_KEY_OVERLAP_IMMUTABLE';
    END IF;
    RETURN jsonb_build_object('key_id',v_row.key_id,'algorithm',v_row.algorithm,'status',v_row.status);
  END IF;

  IF v_row.status = 'active' AND p_status NOT IN ('active','overlap','revoked') THEN
    RAISE EXCEPTION 'V5_RUNTIME_KEY_TRANSITION_INVALID';
  END IF;
  IF v_row.status = 'overlap' AND p_status NOT IN ('overlap','retired','revoked') THEN
    RAISE EXCEPTION 'V5_RUNTIME_KEY_TRANSITION_INVALID';
  END IF;

  IF p_status = 'overlap' THEN
    IF v_row.status <> 'active' OR p_not_after IS NULL
       OR p_not_after < clock_timestamp() + interval '150 seconds' THEN
      RAISE EXCEPTION 'V5_RUNTIME_KEY_OVERLAP_WINDOW_INVALID';
    END IF;
    UPDATE gm_combat.trusted_runtime_keys
       SET status='overlap', not_after=p_not_after
     WHERE key_id=p_key_id
     RETURNING * INTO v_row;
  ELSIF p_status = 'retired' THEN
    IF v_row.status <> 'overlap' OR v_row.not_after IS NULL
       OR clock_timestamp() < v_row.not_after THEN
      RAISE EXCEPTION 'V5_RUNTIME_KEY_OVERLAP_NOT_EXPIRED';
    END IF;
    UPDATE gm_combat.trusted_runtime_keys SET status='retired'
     WHERE key_id=p_key_id RETURNING * INTO v_row;
  ELSIF p_status = 'revoked' THEN
    UPDATE gm_combat.trusted_runtime_keys
       SET status='revoked', revoked_at=clock_timestamp()
     WHERE key_id=p_key_id RETURNING * INTO v_row;
  END IF;

  RETURN jsonb_build_object(
    'key_id',v_row.key_id,
    'algorithm',v_row.algorithm,
    'status',v_row.status,
    'not_before_ms',(extract(epoch FROM v_row.not_before)*1000)::bigint,
    'not_after_ms',CASE WHEN v_row.not_after IS NULL THEN NULL
      ELSE (extract(epoch FROM v_row.not_after)*1000)::bigint END,
    'revoked_at',v_row.revoked_at
  );
END;
$function$;

CREATE OR REPLACE FUNCTION gm_combat.get_runtime_verification_key_v1(
  p_key_id text
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, gm_combat
AS $function$
DECLARE
  v_row gm_combat.trusted_runtime_keys%ROWTYPE;
BEGIN
  IF current_setting('request.jwt.claim.role', true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_COMBAT_OWNER_SERVICE_REQUIRED';
  END IF;
  SELECT * INTO v_row FROM gm_combat.trusted_runtime_keys WHERE key_id=p_key_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','not_found','key_id',p_key_id); END IF;
  RETURN jsonb_build_object(
    'status',v_row.status,
    'key_id',v_row.key_id,
    'algorithm',v_row.algorithm,
    'public_jwk',v_row.public_jwk,
    'not_before_ms',(extract(epoch FROM v_row.not_before)*1000)::bigint,
    'not_after_ms',CASE WHEN v_row.not_after IS NULL THEN NULL
      ELSE (extract(epoch FROM v_row.not_after)*1000)::bigint END,
    'revoked_at',v_row.revoked_at
  );
END;
$function$;

ALTER TABLE gm_combat.trusted_runtime_keys OWNER TO postgres;
ALTER FUNCTION gm_combat.register_runtime_verification_key_v1(text,text,jsonb,timestamptz,timestamptz) OWNER TO postgres;
ALTER FUNCTION gm_combat.set_runtime_verification_key_status_v1(text,text,timestamptz) OWNER TO postgres;
ALTER FUNCTION gm_combat.get_runtime_verification_key_v1(text) OWNER TO postgres;

REVOKE ALL ON FUNCTION gm_combat.register_runtime_verification_key_v1(text,text,jsonb,timestamptz,timestamptz) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION gm_combat.set_runtime_verification_key_status_v1(text,text,timestamptz) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION gm_combat.get_runtime_verification_key_v1(text) FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION gm_combat.register_runtime_verification_key_v1(text,text,jsonb,timestamptz,timestamptz) TO service_role;
GRANT EXECUTE ON FUNCTION gm_combat.set_runtime_verification_key_status_v1(text,text,timestamptz) TO service_role;
GRANT EXECUTE ON FUNCTION gm_combat.get_runtime_verification_key_v1(text) TO service_role;

COMMIT;

     OR p_algorithm IS NULL OR p_algorithm NOT IN ('EdDSA','ES256')
     OR p_public_jwk IS NULL OR jsonb_typeof(p_public_jwk) IS DISTINCT FROM 'object'
     OR p_public_jwk ? 'd'
     OR (p_algorithm = 'EdDSA' AND
       (p_public_jwk->>'kty' <> 'OKP' OR p_public_jwk->>'crv' <> 'Ed25519' OR NOT (p_public_jwk ? 'x')))
     OR (p_algorithm = 'ES256' AND
       (p_public_jwk->>'kty' <> 'EC' OR p_public_jwk->>'crv' <> 'P-256'
        OR NOT (p_public_jwk ? 'x') OR NOT (p_public_jwk ? 'y')))
     OR p_not_before IS NULL
     OR (p_not_after IS NOT NULL AND p_not_after <= p_not_before) THEN
    RAISE EXCEPTION 'V5_RUNTIME_KEY_INPUT_INVALID';
  END IF;

  SELECT * INTO v_row FROM gm_combat.trusted_runtime_keys WHERE key_id=p_key_id FOR UPDATE;
  IF FOUND THEN
    IF v_row.algorithm <> p_algorithm OR v_row.public_jwk <> p_public_jwk THEN
      RAISE EXCEPTION 'V5_RUNTIME_KEY_ID_IMMUTABLE';
    END IF;
  ELSE
    INSERT INTO gm_combat.trusted_runtime_keys(key_id,algorithm,public_jwk,not_before,not_after)
    VALUES (p_key_id,p_algorithm,p_public_jwk,p_not_before,p_not_after)
    RETURNING * INTO v_row;
  END IF;

  RETURN jsonb_build_object(
    'key_id',v_row.key_id,
    'algorithm',v_row.algorithm,
    'status',v_row.status,
    'not_before_ms',(extract(epoch FROM v_row.not_before)*1000)::bigint,
    'not_after_ms',CASE WHEN v_row.not_after IS NULL THEN NULL
      ELSE (extract(epoch FROM v_row.not_after)*1000)::bigint END
  );
END;
$function$;

CREATE OR REPLACE FUNCTION gm_combat.set_runtime_verification_key_status_v1(
  p_key_id text,
  p_status text,
  p_not_after timestamptz DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, gm_combat
AS $function$
DECLARE
  v_row gm_combat.trusted_runtime_keys%ROWTYPE;
BEGIN
  IF current_setting('request.jwt.claim.role', true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_COMBAT_OWNER_SERVICE_REQUIRED';
  END IF;
  IF p_status NOT IN ('active','overlap','revoked','retired') THEN
    RAISE EXCEPTION 'V5_RUNTIME_KEY_STATUS_INVALID';
  END IF;

  SELECT * INTO v_row FROM gm_combat.trusted_runtime_keys WHERE key_id=p_key_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'V5_RUNTIME_KEY_NOT_FOUND'; END IF;

  IF v_row.status IN ('revoked','retired') THEN
    IF v_row.status <> p_status THEN RAISE EXCEPTION 'V5_RUNTIME_KEY_TERMINAL_STATUS'; END IF;
    RETURN jsonb_build_object('key_id',v_row.key_id,'algorithm',v_row.algorithm,'status',v_row.status);
  END IF;

  IF v_row.status = 'active' AND p_status NOT IN ('active','overlap','revoked') THEN
    RAISE EXCEPTION 'V5_RUNTIME_KEY_TRANSITION_INVALID';
  END IF;
  IF v_row.status = 'overlap' AND p_status NOT IN ('overlap','retired','revoked') THEN
    RAISE EXCEPTION 'V5_RUNTIME_KEY_TRANSITION_INVALID';
  END IF;

  IF p_status = 'overlap' THEN
    IF v_row.status <> 'active' OR p_not_after IS NULL
       OR p_not_after < clock_timestamp() + interval '150 seconds' THEN
      RAISE EXCEPTION 'V5_RUNTIME_KEY_OVERLAP_WINDOW_INVALID';
    END IF;
    UPDATE gm_combat.trusted_runtime_keys
       SET status='overlap', not_after=p_not_after
     WHERE key_id=p_key_id
     RETURNING * INTO v_row;
  ELSIF p_status = 'retired' THEN
    IF v_row.status <> 'overlap' OR v_row.not_after IS NULL
       OR clock_timestamp() < v_row.not_after THEN
      RAISE EXCEPTION 'V5_RUNTIME_KEY_OVERLAP_NOT_EXPIRED';
    END IF;
    UPDATE gm_combat.trusted_runtime_keys SET status='retired'
     WHERE key_id=p_key_id RETURNING * INTO v_row;
  ELSIF p_status = 'revoked' THEN
    UPDATE gm_combat.trusted_runtime_keys
       SET status='revoked', revoked_at=clock_timestamp()
     WHERE key_id=p_key_id RETURNING * INTO v_row;
  END IF;

  RETURN jsonb_build_object(
    'key_id',v_row.key_id,
    'algorithm',v_row.algorithm,
    'status',v_row.status,
    'not_before_ms',(extract(epoch FROM v_row.not_before)*1000)::bigint,
    'not_after_ms',CASE WHEN v_row.not_after IS NULL THEN NULL
      ELSE (extract(epoch FROM v_row.not_after)*1000)::bigint END,
    'revoked_at',v_row.revoked_at
  );
END;
$function$;

CREATE OR REPLACE FUNCTION gm_combat.get_runtime_verification_key_v1(
  p_key_id text
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, gm_combat
AS $function$
DECLARE
  v_row gm_combat.trusted_runtime_keys%ROWTYPE;
BEGIN
  IF current_setting('request.jwt.claim.role', true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_COMBAT_OWNER_SERVICE_REQUIRED';
  END IF;
  SELECT * INTO v_row FROM gm_combat.trusted_runtime_keys WHERE key_id=p_key_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','not_found','key_id',p_key_id); END IF;
  RETURN jsonb_build_object(
    'status',v_row.status,
    'key_id',v_row.key_id,
    'algorithm',v_row.algorithm,
    'public_jwk',v_row.public_jwk,
    'not_before_ms',(extract(epoch FROM v_row.not_before)*1000)::bigint,
    'not_after_ms',CASE WHEN v_row.not_after IS NULL THEN NULL
      ELSE (extract(epoch FROM v_row.not_after)*1000)::bigint END,
    'revoked_at',v_row.revoked_at
  );
END;
$function$;

ALTER TABLE gm_combat.trusted_runtime_keys OWNER TO postgres;
ALTER FUNCTION gm_combat.register_runtime_verification_key_v1(text,text,jsonb,timestamptz,timestamptz) OWNER TO postgres;
ALTER FUNCTION gm_combat.set_runtime_verification_key_status_v1(text,text,timestamptz) OWNER TO postgres;
ALTER FUNCTION gm_combat.get_runtime_verification_key_v1(text) OWNER TO postgres;

REVOKE ALL ON FUNCTION gm_combat.register_runtime_verification_key_v1(text,text,jsonb,timestamptz,timestamptz) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION gm_combat.set_runtime_verification_key_status_v1(text,text,timestamptz) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION gm_combat.get_runtime_verification_key_v1(text) FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION gm_combat.register_runtime_verification_key_v1(text,text,jsonb,timestamptz,timestamptz) TO service_role;
GRANT EXECUTE ON FUNCTION gm_combat.set_runtime_verification_key_status_v1(text,text,timestamptz) TO service_role;
GRANT EXECUTE ON FUNCTION gm_combat.get_runtime_verification_key_v1(text) TO service_role;

COMMIT;
