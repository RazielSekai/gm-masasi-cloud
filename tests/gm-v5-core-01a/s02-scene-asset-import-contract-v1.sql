-- Acceptance for the source-library metadata extension on Asset Manifest V1.
DO $asset_import_contract$
DECLARE
  v_manifest jsonb;
  v_bad jsonb;
  v_saved jsonb;
  v_result jsonb;
  v_read jsonb;
  v_scene jsonb;
  v_geometry jsonb;
  v_revision bigint;
  v_caught boolean;
BEGIN
  IF to_regprocedure('public.s02_scene_asset_manifest_publish_v1(jsonb)') IS NULL
     OR to_regprocedure('public.s02_scene_save_v1(text,text,text,uuid,bigint,jsonb)') IS NULL THEN
    RAISE EXCEPTION 'SCENE_ASSET_IMPORT_RPC_MISSING';
  END IF;

  v_manifest := jsonb_build_object(
    'manifestVersion',1,
    'assets',jsonb_build_array(jsonb_build_object(
      'assetId','pipeline.asset-door','version','1.0.0',
      'name','Aktarim Test Kapısı','category','mimari/kapi',
      'file','assets/pipeline.asset-door/1.0.0/door.png','format','png',
      'widthPx',512,'heightPx',512,'footprintW',1,'footprintH',1,
      'visualFootprintW',1.5,'visualFootprintH',0.75,
      'anchor',jsonb_build_object('x',0.5,'y',0.5),
      'defaultRotation',0,'allowedRotations',jsonb_build_array(0,90),
      'placementType','wall_mount','renderLayer','fiziksel-nesne',
      'variants','[]'::jsonb,'stateOptions',jsonb_build_array('closed','open'),
      'tags',jsonb_build_array('kapı','duvar'),
      'gameplayProperties',jsonb_build_object(
        'blocksMovement',true,'blocksVision',true,'providesCover',true,
        'coverLevel','half','interactable',true,'walkable',false,'supportsItems',false
      )
    ))
  );

  -- Current PostgREST 17.x contract: the complete verified JWT claims are exposed as JSON.
  PERFORM set_config('request.jwt.claim.role','',true);
  PERFORM set_config('request.jwt.claims','{"role":"service_role"}',true);
  v_saved := public.s02_scene_asset_manifest_publish_v1(v_manifest);
  IF v_saved->>'status'<>'published' OR (v_saved->>'submitted_count')::integer<>1 THEN
    RAISE EXCEPTION 'SCENE_ASSET_IMPORT_MANIFEST_PUBLISH_FAILED: %',v_saved;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM gm_scene.asset_catalog
     WHERE asset_id='pipeline.asset-door' AND asset_version='1.0.0'
       AND asset_json->>'visualFootprintW'='1.5'
       AND asset_json->>'placementType'='wall_mount'
       AND asset_json->'allowedRotations'='[0,90]'::jsonb
       AND asset_json->'stateOptions'='["closed","open"]'::jsonb
       AND asset_json->'gameplayProperties'->>'coverLevel'='half'
  ) THEN
    RAISE EXCEPTION 'SCENE_ASSET_IMPORT_METADATA_NOT_PERSISTED';
  END IF;

  v_bad := jsonb_set(v_manifest,'{assets,0,placementType}','"portal"'::jsonb);
  v_caught := false;
  BEGIN
    PERFORM public.s02_scene_asset_manifest_publish_v1(v_bad);
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM='S02_SCENE_ASSET_MANIFEST_INVALID';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'SCENE_ASSET_INVALID_PLACEMENT_ACCEPTED'; END IF;

  v_bad := jsonb_set(v_manifest,'{assets,0,stateOptions}','["open","open"]'::jsonb);
  v_caught := false;
  BEGIN
    PERFORM public.s02_scene_asset_manifest_publish_v1(v_bad);
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM='S02_SCENE_ASSET_MANIFEST_INVALID';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'SCENE_ASSET_DUPLICATE_STATE_OPTION_ACCEPTED'; END IF;

  v_bad := jsonb_set(v_manifest,'{assets,0,gameplayProperties,coverLevel}','"quarter"'::jsonb);
  v_caught := false;
  BEGIN
    PERFORM public.s02_scene_asset_manifest_publish_v1(v_bad);
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM='S02_SCENE_ASSET_MANIFEST_INVALID';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'SCENE_ASSET_INVALID_COVER_LEVEL_ACCEPTED'; END IF;

  -- The room seeded by the base S-02 scene acceptance is reused for a server-side
  -- check of per-asset rotation and named state restrictions.
  -- A current-format authenticated JWT must not publish manifests.
  PERFORM set_config('request.jwt.claim.role','',true);
  PERFORM set_config('request.jwt.claims','{"role":"authenticated"}',true);
  v_caught := false;
  BEGIN
    PERFORM public.s02_scene_asset_manifest_publish_v1(v_manifest);
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM='S02_SCENE_ASSET_SERVICE_REQUIRED';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'SCENE_ASSET_AUTHENTICATED_MANIFEST_PUBLISH_ACCEPTED'; END IF;

  -- Legacy JWT claim settings remain accepted for backwards compatibility.
  PERFORM set_config('request.jwt.claims','',true);
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_result := public.s02_scene_asset_manifest_publish_v1(v_manifest);
  IF v_result->>'status'<>'published' THEN RAISE EXCEPTION 'SCENE_ASSET_LEGACY_SERVICE_ROLE_REPLAY_FAILED: %',v_result; END IF;

  -- Restore the legacy role slot for the existing S-02 scene-read RPC,
  -- which still checks request.jwt.claim.role directly.
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claims','{"role":"authenticated","sub":"71000000-0000-4000-8000-000000000001"}',true);
  PERFORM set_config('request.jwt.claim.sub','71000000-0000-4000-8000-000000000001',true);
  v_read := public.s02_scene_read_v1('GME2E16','fixture-invite-16');
  v_revision := (v_read->>'revision')::bigint;

  SELECT jsonb_object_agg(k,'[]'::jsonb) INTO v_geometry
    FROM unnest(ARRAY['building','hall','kitchen','store','walls','doors','windows','bar','stools','fireplace','oven','tables','rugs','stairs','barrels']) AS key_list(k);

  v_scene := jsonb_build_object(
    'schemaVersion',1,'generatorVersion','1.3.0','type','han','seed','ASSET-IMPORT-RESTRICTED',
    'width',40,'height',28,'settings',jsonb_build_object('grid',true,'labels',true,'vignette',true),'geometry',v_geometry,
    'entities',jsonb_build_array(jsonb_build_object(
      'id','e-1','kind','object','name','Kapı','x',10,'y',10,
      'assetId','pipeline.asset-door','assetVersion','1.0.0','rotation',0,
      'state',jsonb_build_object('assetState','closed')
    )),
    'meta',jsonb_build_object('nextId',2)
  );
  v_saved := public.s02_scene_save_v1('GME2E16','fixture-invite-16','fixture-gm-16',gen_random_uuid(),v_revision,v_scene);
  IF v_saved->>'status'<>'saved' THEN RAISE EXCEPTION 'SCENE_ASSET_ALLOWED_STATE_SAVE_FAILED: %',v_saved; END IF;

  v_read := public.s02_scene_read_v1('GME2E16','fixture-invite-16');
  v_revision := (v_read->>'revision')::bigint;
  v_bad := jsonb_set(v_scene,'{entities,0,rotation}','45'::jsonb);
  v_caught := false;
  BEGIN
    PERFORM public.s02_scene_save_v1('GME2E16','fixture-invite-16','fixture-gm-16',gen_random_uuid(),v_revision,v_bad);
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM='S02_SCENE_ASSET_REFERENCE_INVALID';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'SCENE_ASSET_DISALLOWED_ROTATION_ACCEPTED'; END IF;

  v_bad := jsonb_set(v_scene,'{entities,0,state,assetState}','"ajar"'::jsonb);
  v_caught := false;
  BEGIN
    PERFORM public.s02_scene_save_v1('GME2E16','fixture-invite-16','fixture-gm-16',gen_random_uuid(),v_revision,v_bad);
  EXCEPTION WHEN OTHERS THEN
    v_caught := SQLERRM='S02_SCENE_ASSET_REFERENCE_INVALID';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'SCENE_ASSET_UNDECLARED_STATE_ACCEPTED'; END IF;
END;
$asset_import_contract$;
