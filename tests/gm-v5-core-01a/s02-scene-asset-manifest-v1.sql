-- S-02 scene asset manifest and eleven scene-family persistence acceptance.
-- Run after the disposable S-02 fixture, scene storage migration and NPC fixture.
DO $scene_asset_acceptance$
DECLARE
  v_types text[] := ARRAY['orman','magara','han','zindan','koy','mahalle','pazar','tapinak','demirci','mezarlik','liman'];
  v_type text;
  v_keys text[];
  v_geometry jsonb;
  v_scene jsonb;
  v_result jsonb;
  v_read jsonb;
  v_manifest jsonb;
  v_manifest_read jsonb;
  v_revision bigint := 0;
  v_request uuid;
  v_caught boolean;
  v_bad_file jsonb;
BEGIN
  IF to_regclass('gm_scene.asset_catalog') IS NULL
     OR to_regprocedure('public.s02_scene_asset_manifest_publish_v1(jsonb)') IS NULL
     OR to_regprocedure('public.s02_scene_asset_manifest_read_v1(text,text,text)') IS NULL
     OR to_regprocedure('public.s02_scene_save_v1(text,text,text,uuid,bigint,jsonb)') IS NULL THEN
    RAISE EXCEPTION 'S02_SCENE_ASSET_RPC_SURFACE_MISSING';
  END IF;

  IF has_function_privilege('authenticated',
       'public.s02_scene_asset_manifest_publish_v1(jsonb)','EXECUTE')
     OR has_function_privilege('anon',
       'public.s02_scene_asset_manifest_publish_v1(jsonb)','EXECUTE')
     OR NOT has_function_privilege('service_role',
       'public.s02_scene_asset_manifest_publish_v1(jsonb)','EXECUTE')
     OR has_table_privilege('authenticated','gm_scene.asset_catalog','SELECT')
     OR has_table_privilege('service_role','gm_scene.asset_catalog','SELECT') THEN
    RAISE EXCEPTION 'S02_SCENE_ASSET_PRIVILEGE_BOUNDARY_INVALID';
  END IF;

  v_manifest := jsonb_build_object(
    'manifestVersion',1,
    'assets',jsonb_build_array(
      jsonb_build_object(
        'assetId','furniture.wood-table','version','1.0.0',
        'name','Ahşap Masa','category','mobilya',
        'file','assets/furniture/wood-table.webp','format','webp',
        'widthPx',512,'heightPx',256,'footprintW',2,'footprintH',1,
        'anchor',jsonb_build_object('x',0.5,'y',0.5),'defaultRotation',0,
        'renderLayer','fiziksel-nesne',
        'variants',jsonb_build_array(jsonb_build_object('id','oak','file','assets/furniture/wood-table-oak.webp','format','webp')),
        'tags',jsonb_build_array('masa','mobilya'),
        'gameplayProperties',jsonb_build_object('blocksMovement',true,'blocksVision',false,
          'providesCover',false,'interactable',true,'walkable',false,'supportsItems',true)
      ),
      jsonb_build_object(
        'assetId','decor.candle','version','1.0.0',
        'name','Mum','category','dekor',
        'file','assets/decor/candle.png','format','png',
        'widthPx',128,'heightPx',256,'footprintW',0.25,'footprintH',0.35,
        'anchor',jsonb_build_object('x',0.5,'y',0.5),'defaultRotation',0,
        'renderLayer','yuzey-esyasi','variants','[]'::jsonb,
        'tags',jsonb_build_array('mum'),
        'gameplayProperties',jsonb_build_object('blocksMovement',false,'blocksVision',false,
          'providesCover',false,'interactable',true,'walkable',false,'supportsItems',false)
      )
    )
  );

  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_result := public.s02_scene_asset_manifest_publish_v1(v_manifest);
  IF v_result->>'status' <> 'published'
     OR (v_result->>'submitted_count')::integer <> 2 THEN
    RAISE EXCEPTION 'S02_SCENE_ASSET_MANIFEST_PUBLISH_FAILED: %',v_result;
  END IF;

  -- Re-publishing the exact same immutable versions is idempotent.
  v_result := public.s02_scene_asset_manifest_publish_v1(v_manifest);
  IF v_result->>'status' <> 'published' THEN
    RAISE EXCEPTION 'S02_SCENE_ASSET_MANIFEST_REPLAY_FAILED: %',v_result;
  END IF;
  v_bad_file := jsonb_set(v_manifest,'{assets,0,file}','"assets/furniture/wood-table-v2.webp"'::jsonb);
  v_caught := false;
  BEGIN
    PERFORM public.s02_scene_asset_manifest_publish_v1(v_bad_file);
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM='S02_SCENE_ASSET_VERSION_IMMUTABLE';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_SCENE_ASSET_VERSION_MUTATION_ACCEPTED'; END IF;

  v_bad_file := jsonb_set(v_manifest,'{assets,0,unexpected}','true'::jsonb);
  v_caught := false;
  BEGIN
    PERFORM public.s02_scene_asset_manifest_publish_v1(v_bad_file);
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM='S02_SCENE_ASSET_MANIFEST_INVALID';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_SCENE_ASSET_UNKNOWN_FIELD_ACCEPTED'; END IF;

  v_bad_file := jsonb_set(v_manifest,'{assets,0,file}','"../../outside.webp"'::jsonb);
  v_caught := false;
  BEGIN
    PERFORM public.s02_scene_asset_manifest_publish_v1(v_bad_file);
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM='S02_SCENE_ASSET_MANIFEST_INVALID';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_SCENE_ASSET_TRAVERSAL_PATH_ACCEPTED'; END IF;

  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub','71000000-0000-4000-8000-000000000001',true);

  v_manifest_read := public.s02_scene_asset_manifest_read_v1('GME2E16','fixture-invite-16',NULL);
  IF v_manifest_read->>'status'<>'ok'
     OR v_manifest_read->>'manifestVersion'<>'1'
     OR jsonb_array_length(v_manifest_read->'assets')<>2 THEN
    RAISE EXCEPTION 'S02_SCENE_ASSET_MANIFEST_MEMBER_READ_FAILED: %',v_manifest_read;
  END IF;
  v_manifest_read := public.s02_scene_asset_manifest_read_v1('GME2E16','fixture-invite-16','fixture-gm-16');
  IF v_manifest_read->>'status'<>'ok'
     OR v_manifest_read->>'member_id' IS NOT NULL
     OR jsonb_array_length(v_manifest_read->'assets')<>2 THEN
    RAISE EXCEPTION 'S02_SCENE_ASSET_MANIFEST_GM_READ_FAILED: %',v_manifest_read;
  END IF;
  v_caught := false;
  BEGIN
    PERFORM public.s02_scene_asset_manifest_read_v1('GME2E16','fixture-invite-16','wrong-gm-key');
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM='S02_SCENE_GM_PERMISSION_REQUIRED';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_SCENE_ASSET_MANIFEST_WRONG_GM_KEY_ACCEPTED'; END IF;

  -- Current PostgREST stores JWT claims in request.jwt.claims JSON.
  -- Clear legacy scalar settings so this acceptance proves the modern path.
  PERFORM set_config('request.jwt.claim.role','',true);
  -- The isolated PostgreSQL CI fixture's auth.uid() shim reads the scalar sub
  -- claim; keep it set while role resolution is deliberately JSON-only.
  PERFORM set_config('request.jwt.claim.sub','71000000-0000-4000-8000-000000000001',true);
  PERFORM set_config(
    'request.jwt.claims',
    jsonb_build_object(
      'role','authenticated',
      'sub','71000000-0000-4000-8000-000000000001'
    )::text,
    true
  );

  v_manifest_read := public.s02_scene_asset_manifest_read_v1(
    'GME2E16','fixture-invite-16',NULL
  );
  IF v_manifest_read->>'status'<>'ok'
     OR jsonb_array_length(v_manifest_read->'assets')<>2 THEN
    RAISE EXCEPTION 'S02_SCENE_ASSET_MANIFEST_MODERN_JWT_READ_FAILED: %',v_manifest_read;
  END IF;

  -- The other installed scene RPCs must pass the role gate under JSON-only
  -- claims and then fail at their next expected validation/room check.
  v_caught := false;
  BEGIN
    PERFORM public.s02_scene_read_v1('NO-SUCH-ROOM','');
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM='Oda doğrulanamadı';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_SCENE_READ_MODERN_JWT_NOT_ACCEPTED'; END IF;

  IF to_regprocedure('public.s02_scene_read_gm_v1(text,text,text)') IS NOT NULL THEN
    v_caught := false;
    BEGIN
      PERFORM public.s02_scene_read_gm_v1('NO-SUCH-ROOM','','');
    EXCEPTION WHEN OTHERS THEN
      v_caught := SQLERRM='Oda doğrulanamadı';
      IF NOT v_caught THEN RAISE; END IF;
    END;
    IF NOT v_caught THEN RAISE EXCEPTION 'S02_SCENE_READ_GM_MODERN_JWT_NOT_ACCEPTED'; END IF;
  END IF;

  IF to_regprocedure('public.s02_scene_actor_roster_v1(text,text,text)') IS NOT NULL THEN
    v_caught := false;
    BEGIN
      PERFORM public.s02_scene_actor_roster_v1('NO-SUCH-ROOM','','');
    EXCEPTION WHEN OTHERS THEN
      v_caught := SQLERRM='Oda doğrulanamadı';
      IF NOT v_caught THEN RAISE; END IF;
    END;
    IF NOT v_caught THEN RAISE EXCEPTION 'S02_SCENE_ACTOR_ROSTER_MODERN_JWT_NOT_ACCEPTED'; END IF;
  END IF;

  IF to_regprocedure('public.s02_scene_grid_distance_v1(text,text,text,text,text)') IS NOT NULL THEN
    v_caught := false;
    BEGIN
      PERFORM public.s02_scene_grid_distance_v1('','', '', '', '');
    EXCEPTION WHEN OTHERS THEN
      v_caught := SQLERRM='S02_SCENE_GRID_DISTANCE_ACTOR_PAIR_INVALID';
      IF NOT v_caught THEN RAISE; END IF;
    END;
    IF NOT v_caught THEN RAISE EXCEPTION 'S02_SCENE_GRID_DISTANCE_MODERN_JWT_NOT_ACCEPTED'; END IF;
  END IF;

  v_caught := false;
  BEGIN
    PERFORM public.s02_scene_save_v1(
      'NO-SUCH-ROOM','','',gen_random_uuid(),0,'{}'::jsonb
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM='S02_SCENE_DOCUMENT_SCHEMA_INVALID';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_SCENE_SAVE_MODERN_JWT_NOT_ACCEPTED'; END IF;

  -- A non-authenticated JSON role remains rejected at the function boundary.
  PERFORM set_config('request.jwt.claims','{"role":"anon"}',true);
  v_caught := false;
  BEGIN
    PERFORM public.s02_scene_asset_manifest_read_v1('NO-SUCH-ROOM','','');
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM='S02_SCENE_AUTHENTICATED_USER_REQUIRED';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_SCENE_ASSET_MANIFEST_ANON_JSON_ROLE_ACCEPTED'; END IF;

  -- Restore authenticated JSON-only claims for the scene save/round-trip tests.
  PERFORM set_config(
    'request.jwt.claims',
    jsonb_build_object(
      'role','authenticated',
      'sub','71000000-0000-4000-8000-000000000001'
    )::text,
    true
  );

  FOREACH v_type IN ARRAY v_types LOOP
    v_keys := CASE v_type
      WHEN 'orman' THEN ARRAY['clearings','path','trees','bushes','rocks','stumps','flowers']
      WHEN 'magara' THEN ARRAY['grid','rooms','stalagmites','crystals','pebbles','puddles','dark']
      WHEN 'han' THEN ARRAY['building','hall','kitchen','store','walls','doors','windows','bar','stools','fireplace','oven','tables','rugs','stairs','barrels']
      WHEN 'zindan' THEN ARRAY['grid','rooms','doors','pillars','traps','chests','altar','tints']
      WHEN 'koy' THEN ARRAY['square','road','branches','houses','fences','fields','gardens','trees','well','lamps','hay','entrances']
      WHEN 'mahalle' THEN ARRAY['streets','blocks','buildings','courtyards','arcades','trees','lamps','drains','benches','entrances']
      WHEN 'pazar' THEN ARRAY['square','lanes','shops','stalls','carts','crates','lamps','fountain','banners','entrances']
      WHEN 'tapinak' THEN ARRAY['outer','nave','sanctuary','altar','pews','columns','windows','sideAltars','candles','lamps','banners','entrance','mosaic','steps']
      WHEN 'demirci' THEN ARRAY['room','forge','chimney','workbench','anvil','waterTrough','racks','windows','tools','coal','bars','wood','door','bellows','quenchBucket','entrances']
      WHEN 'mezarlik' THEN ARRAY['bounds','gate','walls','mausoleums','path','graves','statues','trees','shrubs','lamps','flowers','crypt','entrances']
      WHEN 'liman' THEN ARRAY['water','quay','docks','vessels','warehouse','fishMarket','crane','crates','barrels','bollards','lamps','shoreline','entrances']
    END;
    SELECT jsonb_object_agg(k,'[]'::jsonb) INTO v_geometry FROM unnest(v_keys) AS key_list(k);
    v_scene := jsonb_build_object(
      'schemaVersion',1,
      'generatorVersion',CASE WHEN v_type='orman' THEN '1.0.0' ELSE '1.3.0' END,
      'type',v_type,'seed','SCENE-DB-'||v_type,
      'width',40,'height',28,
      'settings',jsonb_build_object('grid',true,'labels',true,'vignette',true),
      'geometry',v_geometry,'entities','[]'::jsonb,
      'meta',jsonb_build_object('nextId',1)
    );
    v_request := gen_random_uuid();
    v_result := public.s02_scene_save_v1(
      'GME2E16','fixture-invite-16','fixture-gm-16',v_request,v_revision,v_scene
    );
    IF v_result->>'status'<>'saved' THEN
      RAISE EXCEPTION 'S02_SCENE_FAMILY_SAVE_FAILED (%): %',v_type,v_result;
    END IF;
    v_revision := (v_result->>'revision')::bigint;
    v_read := public.s02_scene_read_v1('GME2E16','fixture-invite-16');
    IF v_read->>'status'<>'ok'
       OR v_read->'scene'->>'type' IS DISTINCT FROM v_type
       OR v_read->>'revision' IS DISTINCT FROM v_revision::text THEN
      RAISE EXCEPTION 'S02_SCENE_FAMILY_ROUNDTRIP_FAILED (%): %',v_type,v_read;
    END IF;
  END LOOP;

  -- A table may carry a candle using local parent/surface coordinates.
  SELECT jsonb_object_agg(k,'[]'::jsonb) INTO v_geometry
    FROM unnest(ARRAY['building','hall','kitchen','store','walls','doors','windows','bar','stools','fireplace','oven','tables','rugs','stairs','barrels']) AS key_list(k);
  v_scene := jsonb_build_object(
    'schemaVersion',1,'generatorVersion','1.3.0','type','han',
    'seed','SCENE-ASSET-SURFACE','width',40,'height',28,
    'geometry',v_geometry,
    'entities',jsonb_build_array(
      jsonb_build_object('id','e-1','kind','object','name','Masa','x',15,'y',12,
        'assetId','furniture.wood-table','assetVersion','1.0.0','rotation',0),
      jsonb_build_object('id','e-2','kind','object','name','Mum','x',0.4,'y',0,
        'assetId','decor.candle','assetVersion','1.0.0','rotation',0,
        'parentId','e-1','surfaceId','e-1')
    ),
    'meta',jsonb_build_object('nextId',3)
  );
  v_request := gen_random_uuid();
  v_result := public.s02_scene_save_v1(
    'GME2E16','fixture-invite-16','fixture-gm-16',v_request,v_revision,v_scene
  );
  IF v_result->>'status'<>'saved' THEN
    RAISE EXCEPTION 'S02_SCENE_ASSET_SURFACE_SAVE_FAILED: %',v_result;
  END IF;
  v_revision := (v_result->>'revision')::bigint;
  v_result := public.s02_scene_save_v1(
    'GME2E16','fixture-invite-16','fixture-gm-16',v_request,v_revision-1,v_scene
  );
  IF v_result->>'status'<>'saved' OR v_result->>'idempotent_replay'<>'true' THEN
    RAISE EXCEPTION 'S02_SCENE_ASSET_SAVE_IDEMPOTENCY_FAILED: %',v_result;
  END IF;

  v_caught := false;
  BEGIN
    PERFORM public.s02_scene_save_v1(
      'GME2E16','fixture-invite-16','fixture-gm-16',gen_random_uuid(),v_revision,
      jsonb_set(v_scene,'{entities,0,assetVersion}','"9.9.9"'::jsonb)
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM='S02_SCENE_ASSET_REFERENCE_INVALID';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_SCENE_UNKNOWN_ASSET_VERSION_ACCEPTED'; END IF;

  v_caught := false;
  BEGIN
    PERFORM public.s02_scene_save_v1(
      'GME2E16','fixture-invite-16','fixture-gm-16',gen_random_uuid(),v_revision,
      jsonb_set(v_scene,'{entities,0,assetId}','"decor.candle"'::jsonb)
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM='S02_SCENE_PARENT_OR_SURFACE_INVALID';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_SCENE_UNSUPPORTED_SURFACE_ACCEPTED'; END IF;

  v_bad_file := jsonb_set(v_scene,'{entities,0,parentId}','"e-2"'::jsonb);
  v_bad_file := v_bad_file #- '{entities,1,surfaceId}';
  v_caught := false;
  BEGIN
    PERFORM public.s02_scene_save_v1(
      'GME2E16','fixture-invite-16','fixture-gm-16',gen_random_uuid(),v_revision,v_bad_file
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM='S02_SCENE_PARENT_CYCLE_INVALID';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_SCENE_PARENT_CYCLE_ACCEPTED'; END IF;

  v_caught := false;
  BEGIN
    PERFORM public.s02_scene_save_v1(
      'GME2E16','fixture-invite-16','fixture-gm-16',gen_random_uuid(),v_revision,
      jsonb_set(v_scene,'{entities,0,imageBase64}','"data:image/png;base64,AAAA"'::jsonb)
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM='S02_SCENE_ENTITY_SCHEMA_INVALID';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_SCENE_EMBEDDED_ASSET_DATA_ACCEPTED'; END IF;

  v_caught := false;
  BEGIN
    PERFORM public.s02_scene_save_v1(
      'GME2E16','fixture-invite-16','fixture-gm-16',gen_random_uuid(),v_revision,
      jsonb_set(v_scene,'{entities,0,customPayload}','"data:image/webp;base64,AAAA"'::jsonb)
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM='S02_SCENE_ENTITY_SCHEMA_INVALID';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_SCENE_UNKNOWN_ASSET_FIELD_ACCEPTED'; END IF;

  v_result := public.s02_scene_save_v1(
    'GME2E16','fixture-invite-16','fixture-gm-16',gen_random_uuid(),v_revision-1,v_scene
  );
  IF v_result->>'status'<>'conflict'
     OR v_result->>'current_revision' IS DISTINCT FROM v_revision::text THEN
    RAISE EXCEPTION 'S02_SCENE_STALE_REVISION_NOT_REJECTED: %',v_result;
  END IF;

  RAISE NOTICE 'S02 scene asset registry, 11 scene families, asset refs, support surfaces, replay and revision checks passed.';
END;
$scene_asset_acceptance$;
