-- Acceptance for the four newly added GM Scene Engine 1.4.0 families.
-- Run after 20261229170000_s02_scene_fifteen_families_v1.sql and the canonical S-02 fixture.
DO $scene_fifteen_families$
DECLARE
  v_types text[] := ARRAY['kale','maden','kanalizasyon','buyucu_kulesi'];
  v_type text;
  v_keys text[];
  v_geometry jsonb;
  v_scene jsonb;
  v_result jsonb;
  v_read jsonb;
  v_revision bigint;
  v_request uuid;
BEGIN
  IF to_regprocedure('public.s02_scene_save_v1(text,text,text,uuid,bigint,jsonb)') IS NULL
     OR to_regprocedure('public.s02_scene_read_v1(text,text)') IS NULL THEN
    RAISE EXCEPTION 'S02_SCENE_15_FAMILY_RPC_SURFACE_MISSING';
  END IF;

  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub','71000000-0000-4000-8000-000000000001',true);

  v_read := public.s02_scene_read_v1('GME2E16','fixture-invite-16');
  IF v_read->>'status' <> 'ok' THEN
    RAISE EXCEPTION 'S02_SCENE_15_FAMILY_BASELINE_READ_FAILED: %',v_read;
  END IF;
  v_revision := coalesce((v_read->>'revision')::bigint,0);

  FOREACH v_type IN ARRAY v_types LOOP
    v_keys := CASE v_type
      WHEN 'kale' THEN ARRAY['moat','wall','walls','towers','gate','gatehouse','keep','courtyard','barracks','stables','bridge','flags','well','siegeEngines','entrances']
      WHEN 'maden' THEN ARRAY['chambers','tunnels','tracks','supportFrames','carts','oreVeins','shafts','pools','crystals','props','entrances']
      WHEN 'kanalizasyon' THEN ARRAY['channels','walkways','chambers','grates','pipes','bridges','gates','ladders','debris','vents','entrances']
      WHEN 'buyucu_kulesi' THEN ARRAY['cx','cy','outerR','innerR','rooms','walls','shelves','desks','crystals','runes','windows','portal','stairs','entrances']
    END;

    SELECT jsonb_object_agg(k,'[]'::jsonb) INTO v_geometry
      FROM unnest(v_keys) AS key_list(k);

    IF (SELECT count(*) FROM jsonb_object_keys(v_geometry)) <> cardinality(v_keys) THEN
      RAISE EXCEPTION 'S02_SCENE_15_FAMILY_GEOMETRY_KEYS_INCOMPLETE (%): %',v_type,v_geometry;
    END IF;

    v_scene := jsonb_build_object(
      'schemaVersion',1,
      'generatorVersion','1.4.0',
      'type',v_type,
      'seed','SCENE-15-'||v_type,
      'width',40,
      'height',28,
      'settings',jsonb_build_object('grid',true,'labels',true,'vignette',true),
      'geometry',v_geometry,
      'entities','[]'::jsonb,
      'meta',jsonb_build_object('nextId',1)
    );
    v_request := gen_random_uuid();
    v_result := public.s02_scene_save_v1(
      'GME2E16','fixture-invite-16','fixture-gm-16',
      v_request,v_revision,v_scene
    );
    IF v_result->>'status' <> 'saved' THEN
      RAISE EXCEPTION 'S02_SCENE_15_FAMILY_SAVE_FAILED (%): %',v_type,v_result;
    END IF;
    v_revision := (v_result->>'revision')::bigint;

    v_read := public.s02_scene_read_v1('GME2E16','fixture-invite-16');
    IF v_read->>'status' <> 'ok'
       OR v_read->'scene'->>'type' IS DISTINCT FROM v_type
       OR v_read->'scene'->>'generatorVersion' IS DISTINCT FROM '1.4.0'
       OR v_read->>'revision' IS DISTINCT FROM v_revision::text THEN
      RAISE EXCEPTION 'S02_SCENE_15_FAMILY_ROUNDTRIP_FAILED (%): %',v_type,v_read;
    END IF;
  END LOOP;

  RAISE NOTICE 'S-02 accepts and round-trips all four new 1.4.0 scene families.';
END;
$scene_fifteen_families$;
