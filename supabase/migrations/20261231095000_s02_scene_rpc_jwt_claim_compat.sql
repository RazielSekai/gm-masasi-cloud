-- Align all installed S-02 scene RPC role gates with current PostgREST JWT claim handling.
-- auth.role() supports both request.jwt.claim.role and request.jwt.claims JSON,
-- while retaining the existing authenticated-only boundary and all room/GM checks.
BEGIN;

DO $scene_jwt_claim_compat$
DECLARE
  v_signature text;
  v_function regprocedure;
  v_definition text;
  v_old_guard constant text :=
    'IF current_setting(''request.jwt.claim.role'',true) IS DISTINCT FROM ''authenticated'' THEN';
  v_new_guard constant text :=
    'IF auth.role() IS DISTINCT FROM ''authenticated'' THEN';
  v_occurrences integer;
  v_changed integer := 0;
  v_already_compatible integer := 0;
BEGIN
  FOREACH v_signature IN ARRAY ARRAY[
    'public.s02_scene_actor_roster_v1(text,text,text)',
    'public.s02_scene_asset_manifest_read_v1(text,text,text)',
    'public.s02_scene_grid_distance_v1(text,text,text,text,text)',
    'public.s02_scene_read_gm_v1(text,text,text)',
    'public.s02_scene_read_v1(text,text)',
    'public.s02_scene_save_v1(text,text,text,uuid,bigint,jsonb)'
  ] LOOP
    v_function := to_regprocedure(v_signature);

    -- The main CI path intentionally installs only its core scene RPC subset.
    -- The same migration also runs in production, where the optional GM roster
    -- and grid helpers are installed. Patch every function that exists.
    IF v_function IS NULL THEN
      CONTINUE;
    END IF;

    v_definition := pg_get_functiondef(v_function);
    v_occurrences :=
      (length(v_definition) - length(replace(v_definition, v_old_guard, '')))
      / length(v_old_guard);

    IF v_occurrences = 0 THEN
      IF position(v_new_guard IN v_definition) > 0 THEN
        v_already_compatible := v_already_compatible + 1;
        CONTINUE;
      END IF;
      RAISE EXCEPTION 'S02_SCENE_JWT_COMPAT_GUARD_NOT_FOUND: %', v_signature;
    END IF;

    IF v_occurrences <> 1 THEN
      RAISE EXCEPTION 'S02_SCENE_JWT_COMPAT_GUARD_COUNT_INVALID: % (% occurrences)',
        v_signature, v_occurrences;
    END IF;

    EXECUTE replace(v_definition, v_old_guard, v_new_guard);
    v_changed := v_changed + 1;
  END LOOP;

  IF v_changed + v_already_compatible = 0 THEN
    RAISE EXCEPTION 'S02_SCENE_JWT_COMPAT_NO_FUNCTIONS_FOUND';
  END IF;

  RAISE NOTICE 'S-02 modern JWT claim compatibility applied to % scene RPC(s); % already compatible.',
    v_changed, v_already_compatible;
END;
$scene_jwt_claim_compat$;

COMMIT;
