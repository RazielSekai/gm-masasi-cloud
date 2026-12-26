DO $keys$
DECLARE
  v_ed_jwk jsonb := jsonb_build_object(
    'kty','OKP',
    'crv','Ed25519',
    'x','AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
  );
  v_ec_jwk jsonb := jsonb_build_object(
    'kty','EC',
    'crv','P-256',
    'x','AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
    'y','BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB'
  );
  v_result jsonb;
  v_caught boolean;
  v_after timestamptz := clock_timestamp() + interval '5 minutes';
BEGIN
  IF to_regprocedure('public.gm_v5_register_runtime_verification_key_v1(text,text,jsonb,timestamptz,timestamptz)') IS NULL
     OR to_regprocedure('public.gm_v5_set_runtime_verification_key_status_v1(text,text,timestamptz)') IS NULL
     OR to_regprocedure('public.gm_v5_get_runtime_verification_key_v1(text)') IS NULL THEN
    RAISE EXCEPTION 'V5_RUNTIME_KEY_REGISTRY_FUNCTIONS_MISSING';
  END IF;

  -- Registration is idempotent for the same key ID and immutable public key.
  v_result := public.gm_v5_register_runtime_verification_key_v1(
    'runtime-test-key-01','EdDSA',v_ed_jwk
  );
  IF v_result->>'status' <> 'active' THEN
    RAISE EXCEPTION 'V5_RUNTIME_KEY_REGISTRATION_FAILED: %',v_result;
  END IF;
  v_result := public.gm_v5_register_runtime_verification_key_v1(
    'runtime-test-key-01','EdDSA',v_ed_jwk
  );
  IF v_result->>'status' <> 'active' THEN
    RAISE EXCEPTION 'V5_RUNTIME_KEY_DUPLICATE_REGISTRATION_FAILED: %',v_result;
  END IF;

  -- A key ID cannot be rebound to a different public key.
  v_caught := false;
  BEGIN
    PERFORM public.gm_v5_register_runtime_verification_key_v1(
      'runtime-test-key-01','EdDSA',
      jsonb_set(v_ed_jwk,'{x}',to_jsonb('BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB'::text))
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM = 'V5_RUNTIME_KEY_ID_IMMUTABLE';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'V5_RUNTIME_KEY_ID_REBIND_WAS_ACCEPTED'; END IF;

  v_result := public.gm_v5_get_runtime_verification_key_v1('runtime-test-key-01');
  IF v_result->>'status' <> 'active' OR v_result->'public_jwk' <> v_ed_jwk THEN
    RAISE EXCEPTION 'V5_RUNTIME_KEY_LOOKUP_FAILED: %',v_result;
  END IF;

  -- Rotation requires an overlap window long enough for max attestation TTL + clock skew.
  v_result := public.gm_v5_set_runtime_verification_key_status_v1(
    'runtime-test-key-01','overlap',v_after
  );
  IF v_result->>'status' <> 'overlap' OR v_result->>'not_after_ms' IS NULL THEN
    RAISE EXCEPTION 'V5_RUNTIME_KEY_OVERLAP_FAILED: %',v_result;
  END IF;

  -- Retiring early is forbidden.
  v_caught := false;
  BEGIN
    PERFORM public.gm_v5_set_runtime_verification_key_status_v1(
      'runtime-test-key-01','retired',NULL
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM = 'V5_RUNTIME_KEY_OVERLAP_NOT_EXPIRED';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'V5_RUNTIME_KEY_RETIRED_BEFORE_OVERLAP_EXPIRED'; END IF;

  -- Emergency revoke is immediate and terminal.
  v_result := public.gm_v5_set_runtime_verification_key_status_v1(
    'runtime-test-key-01','revoked',NULL
  );
  IF v_result->>'status' <> 'revoked' OR v_result->>'revoked_at' IS NULL THEN
    RAISE EXCEPTION 'V5_RUNTIME_KEY_REVOKE_FAILED: %',v_result;
  END IF;

  v_caught := false;
  BEGIN
    PERFORM public.gm_v5_set_runtime_verification_key_status_v1(
      'runtime-test-key-01','active',NULL
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM = 'V5_RUNTIME_KEY_TERMINAL_STATUS';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'V5_RUNTIME_REVOKED_KEY_REACTIVATION_WAS_ACCEPTED'; END IF;

  -- ES256 public JWKs must also be accepted without private material.
  v_result := public.gm_v5_register_runtime_verification_key_v1(
    'runtime-test-key-02','ES256',v_ec_jwk
  );
  IF v_result->>'algorithm' <> 'ES256' OR v_result->>'status' <> 'active' THEN
    RAISE EXCEPTION 'V5_ES256_PUBLIC_KEY_REGISTRATION_FAILED: %',v_result;
  END IF;
END;
$keys$;
