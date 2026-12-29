-- Harita Motoru v1.3.0: eleven scene families and server-owned versioned asset registry.
BEGIN;

CREATE TABLE IF NOT EXISTS gm_scene.asset_catalog (
  asset_id text NOT NULL CHECK (asset_id ~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,95}$'),
  asset_version text NOT NULL CHECK (asset_version ~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,31}$'),
  asset_json jsonb NOT NULL CHECK (jsonb_typeof(asset_json)='object'),
  published_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY(asset_id,asset_version),
  CHECK (asset_json->>'assetId'=asset_id),
  CHECK (asset_json->>'version'=asset_version)
);

ALTER TABLE gm_scene.asset_catalog OWNER TO postgres;
ALTER TABLE gm_scene.asset_catalog ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_scene.asset_catalog FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_scene_asset_manifest_publish_v1(
  p_manifest jsonb
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_scene
AS $function$
DECLARE
  v_invalid_count integer;
  v_duplicate_count integer;
  v_asset_count integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role' THEN
    RAISE EXCEPTION 'S02_SCENE_ASSET_SERVICE_REQUIRED';
  END IF;
  IF p_manifest IS NULL
     OR jsonb_typeof(p_manifest) IS DISTINCT FROM 'object'
     OR p_manifest->>'manifestVersion' IS DISTINCT FROM '1'
     OR octet_length(p_manifest::text) > 4194304
     OR EXISTS (SELECT 1 FROM jsonb_object_keys(p_manifest) AS root_key(key)
                 WHERE root_key.key NOT IN ('manifestVersion','assets'))
     OR jsonb_typeof(p_manifest->'assets') IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_manifest->'assets') > 5000 THEN
    RAISE EXCEPTION 'S02_SCENE_ASSET_MANIFEST_INVALID';
  END IF;

  SELECT count(*) INTO v_invalid_count
    FROM jsonb_array_elements(p_manifest->'assets') AS a(value)
   WHERE jsonb_typeof(a.value) IS DISTINCT FROM 'object'
      OR EXISTS (SELECT 1 FROM jsonb_object_keys(CASE WHEN jsonb_typeof(a.value)='object' THEN a.value ELSE '{}'::jsonb END) AS field(key)
                  WHERE field.key NOT IN ('assetId','version','name','category','file','format','widthPx','heightPx','footprintW','footprintH','anchor','defaultRotation','renderLayer','variants','tags','gameplayProperties'))
      OR coalesce(a.value->>'assetId','') !~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,95}$'
      OR coalesce(a.value->>'version','') !~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,31}$'
      OR coalesce(a.value->>'name','') = ''
      OR char_length(a.value->>'name') > 100
      OR coalesce(a.value->>'category','') = ''
      OR char_length(a.value->>'category') > 64
      OR coalesce(a.value->>'format','') NOT IN ('png','webp','svg')
      OR char_length(a.value->>'file') > 240
      OR coalesce(a.value->>'file','') !~ '^[A-Za-z0-9._/-]+\.(png|webp|svg)
      OR coalesce(a.value->>'file','') ~ '(^/|(^|/)\.\.?(/|$)|//)'
      OR lower(substring(coalesce(a.value->>'file','') from '\.([^.]+)$'))
           IS DISTINCT FROM lower(a.value->>'format')
      OR jsonb_typeof(a.value->'widthPx') IS DISTINCT FROM 'number'
      OR jsonb_typeof(a.value->'heightPx') IS DISTINCT FROM 'number'
      OR jsonb_typeof(a.value->'footprintW') IS DISTINCT FROM 'number'
      OR jsonb_typeof(a.value->'footprintH') IS DISTINCT FROM 'number'
      OR CASE WHEN jsonb_typeof(a.value->'widthPx')='number'
              THEN (a.value->>'widthPx')::numeric NOT BETWEEN 1 AND 8192
                   OR trunc((a.value->>'widthPx')::numeric)<>(a.value->>'widthPx')::numeric ELSE true END
      OR CASE WHEN jsonb_typeof(a.value->'heightPx')='number'
              THEN (a.value->>'heightPx')::numeric NOT BETWEEN 1 AND 8192
                   OR trunc((a.value->>'heightPx')::numeric)<>(a.value->>'heightPx')::numeric ELSE true END
      OR CASE WHEN jsonb_typeof(a.value->'footprintW')='number'
              THEN (a.value->>'footprintW')::numeric NOT BETWEEN 0.000001 AND 60 ELSE true END
      OR CASE WHEN jsonb_typeof(a.value->'footprintH')='number'
              THEN (a.value->>'footprintH')::numeric NOT BETWEEN 0.000001 AND 44 ELSE true END
      OR jsonb_typeof(a.value->'anchor') IS DISTINCT FROM 'object'
      OR jsonb_typeof(a.value->'anchor'->'x') IS DISTINCT FROM 'number'
      OR jsonb_typeof(a.value->'anchor'->'y') IS DISTINCT FROM 'number'
      OR CASE WHEN jsonb_typeof(a.value->'anchor'->'x')='number'
              THEN (a.value->'anchor'->>'x')::numeric NOT BETWEEN 0 AND 1 ELSE true END
      OR CASE WHEN jsonb_typeof(a.value->'anchor'->'y')='number'
              THEN (a.value->'anchor'->>'y')::numeric NOT BETWEEN 0 AND 1 ELSE true END
      OR jsonb_typeof(a.value->'defaultRotation') IS DISTINCT FROM 'number'
      OR coalesce(a.value->>'renderLayer','') NOT IN
           ('zemin-dekoru','fiziksel-nesne','yuzey-esyasi','karakter-tokeni','ust-katman')
      OR jsonb_typeof(a.value->'variants') IS DISTINCT FROM 'array'
      OR jsonb_array_length(CASE WHEN jsonb_typeof(a.value->'variants')='array'
                                 THEN a.value->'variants' ELSE '[]'::jsonb END) > 64
      OR jsonb_typeof(a.value->'tags') IS DISTINCT FROM 'array'
      OR jsonb_array_length(CASE WHEN jsonb_typeof(a.value->'tags')='array'
                                 THEN a.value->'tags' ELSE '[]'::jsonb END) > 64
      OR EXISTS (
        SELECT 1 FROM jsonb_array_elements(
          CASE WHEN jsonb_typeof(a.value->'tags')='array' THEN a.value->'tags' ELSE '[]'::jsonb END
        ) AS tag(value)
        WHERE jsonb_typeof(tag.value) IS DISTINCT FROM 'string' OR char_length(tag.value #>> '{}') > 48
      )
      OR jsonb_typeof(a.value->'gameplayProperties') IS DISTINCT FROM 'object'
      OR EXISTS (
        SELECT 1
          FROM jsonb_array_elements(
            CASE WHEN jsonb_typeof(a.value->'variants')='array'
                 THEN a.value->'variants' ELSE '[]'::jsonb END
          ) AS v(value)
         WHERE jsonb_typeof(v.value) IS DISTINCT FROM 'object'
            OR EXISTS (SELECT 1 FROM jsonb_object_keys(CASE WHEN jsonb_typeof(v.value)='object' THEN v.value ELSE '{}'::jsonb END) AS field(key)
                        WHERE field.key NOT IN ('id','file','format'))
            OR coalesce(v.value->>'id','') !~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,95}$'
            OR coalesce(v.value->>'format',a.value->>'format') NOT IN ('png','webp','svg')
            OR char_length(v.value->>'file') > 240
            OR coalesce(v.value->>'file','') !~ '^[A-Za-z0-9._/-]+\.(png|webp|svg)
            OR coalesce(v.value->>'file','') ~ '(^/|(^|/)\.\.?(/|$)|//)'
            OR lower(substring(coalesce(v.value->>'file','') from '\.([^.]+)$'))
                 IS DISTINCT FROM lower(coalesce(v.value->>'format',a.value->>'format'))
      )
      OR EXISTS (
        SELECT 1
          FROM (
            SELECT variant.value->>'id' AS variant_id
              FROM jsonb_array_elements(
                CASE WHEN jsonb_typeof(a.value->'variants')='array' THEN a.value->'variants' ELSE '[]'::jsonb END
              ) AS variant(value)
             GROUP BY variant.value->>'id'
            HAVING count(*) > 1
          ) AS duplicate_variants
      )
      OR EXISTS (
        SELECT 1
          FROM jsonb_each(
            CASE WHEN jsonb_typeof(a.value->'gameplayProperties')='object'
                 THEN a.value->'gameplayProperties' ELSE '{}'::jsonb END
          ) AS gp(key,value)
         WHERE gp.key NOT IN ('blocksMovement','blocksVision','providesCover',
                              'interactable','walkable','supportsItems','collisionFootprint')
            OR (gp.key IN ('blocksMovement','blocksVision','providesCover',
                           'interactable','walkable','supportsItems')
                AND jsonb_typeof(gp.value) IS DISTINCT FROM 'boolean')
            OR (gp.key='collisionFootprint' AND jsonb_typeof(gp.value) IS DISTINCT FROM 'object')
      )
      OR (
        a.value->'gameplayProperties' ? 'collisionFootprint'
        AND (
          EXISTS (SELECT 1 FROM jsonb_object_keys(CASE WHEN jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint')='object' THEN a.value->'gameplayProperties'->'collisionFootprint' ELSE '{}'::jsonb END) AS field(key)
                   WHERE field.key NOT IN ('x','y','w','h'))
          OR jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'x') IS DISTINCT FROM 'number'
          OR jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'y') IS DISTINCT FROM 'number'
          OR jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'w') IS DISTINCT FROM 'number'
          OR jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'h') IS DISTINCT FROM 'number'
          OR CASE WHEN jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'w')='number'
                  THEN (a.value->'gameplayProperties'->'collisionFootprint'->>'w')::numeric <= 0 ELSE true END
          OR CASE WHEN jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'x')='number'
                  THEN abs((a.value->'gameplayProperties'->'collisionFootprint'->>'x')::numeric) > 60 ELSE true END
          OR CASE WHEN jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'y')='number'
                  THEN abs((a.value->'gameplayProperties'->'collisionFootprint'->>'y')::numeric) > 44 ELSE true END
          OR CASE WHEN jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'w')='number'
                  THEN (a.value->'gameplayProperties'->'collisionFootprint'->>'w')::numeric NOT BETWEEN 0.000001 AND 60 ELSE true END
          OR CASE WHEN jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'h')='number'
                  THEN (a.value->'gameplayProperties'->'collisionFootprint'->>'h')::numeric NOT BETWEEN 0.000001 AND 44 ELSE true END
        )
      );

  IF v_invalid_count > 0 THEN
    RAISE EXCEPTION 'S02_SCENE_ASSET_MANIFEST_INVALID';
  END IF;

  SELECT count(*) INTO v_duplicate_count
    FROM (
      SELECT value->>'assetId',value->>'version'
        FROM jsonb_array_elements(p_manifest->'assets') AS a(value)
       GROUP BY value->>'assetId',value->>'version'
      HAVING count(*) > 1
    ) duplicates;
  IF v_duplicate_count > 0 THEN
    RAISE EXCEPTION 'S02_SCENE_ASSET_DUPLICATE_VERSION';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_scene:asset_catalog',0));
  IF EXISTS (
    SELECT 1
      FROM jsonb_array_elements(p_manifest->'assets') AS incoming(value)
      JOIN gm_scene.asset_catalog AS current
        ON current.asset_id=incoming.value->>'assetId'
       AND current.asset_version=incoming.value->>'version'
     WHERE current.asset_json IS DISTINCT FROM incoming.value
  ) THEN
    RAISE EXCEPTION 'S02_SCENE_ASSET_VERSION_IMMUTABLE';
  END IF;
  INSERT INTO gm_scene.asset_catalog(asset_id,asset_version,asset_json,published_at)
  SELECT value->>'assetId',value->>'version',value,clock_timestamp()
    FROM jsonb_array_elements(p_manifest->'assets') AS a(value)
  ON CONFLICT(asset_id,asset_version) DO NOTHING;

  GET DIAGNOSTICS v_asset_count = ROW_COUNT;
  RETURN jsonb_build_object(
    'status','published',
    'submitted_count',jsonb_array_length(p_manifest->'assets'),
    'inserted_or_updated_count',v_asset_count,
    'manifest_version',1
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.s02_scene_asset_manifest_read_v1(
  p_code text,
  p_invite text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_s02, gm_scene
AS $function$
DECLARE
  v_room public.dnd_rooms;
  v_member uuid;
  v_assets jsonb;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_SCENE_AUTHENTICATED_USER_REQUIRED';
  END IF;
  v_room := gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_SCENE_ROOM_INVITE_INVALID';
  END IF;
  v_member := gm_s02.member(v_room.id);
  SELECT coalesce(jsonb_agg(asset_json ORDER BY asset_id,asset_version),'[]'::jsonb)
    INTO v_assets
    FROM gm_scene.asset_catalog;
  RETURN jsonb_build_object(
    'status','ok',
    'manifestVersion',1,
    'member_id',v_member,
    'assets',v_assets
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.s02_scene_save_v1(
  p_code text,
  p_invite text,
  p_gm_key text,
  p_request_id uuid,
  p_expected_revision bigint,
  p_scene jsonb
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_s02, gm_scene
AS $function$
DECLARE
  v_room public.dnd_rooms;
  v_member uuid;
  v_current_revision bigint := 0;
  v_next_revision bigint;
  v_scene_digest text;
  v_request_digest text;
  v_existing_digest text;
  v_existing_result jsonb;
  v_result jsonb;
  v_scene_type text;
  v_geometry jsonb;
  v_expected_geometry_keys text[];
  v_entity_count integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_SCENE_AUTHENTICATED_USER_REQUIRED';
  END IF;
  IF p_request_id IS NULL OR p_expected_revision IS NULL OR p_expected_revision < 0 THEN
    RAISE EXCEPTION 'S02_SCENE_REQUEST_ID_OR_REVISION_INVALID';
  END IF;
  IF p_scene IS NULL OR jsonb_typeof(p_scene) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'S02_SCENE_DOCUMENT_INVALID';
  END IF;
  IF octet_length(p_scene::text) > 4194304 THEN
    RAISE EXCEPTION 'S02_SCENE_DOCUMENT_TOO_LARGE';
  END IF;

  v_scene_type := p_scene->>'type';
  v_geometry := p_scene->'geometry';
  v_expected_geometry_keys := CASE v_scene_type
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
    ELSE NULL
  END;

  IF p_scene->>'schemaVersion' IS DISTINCT FROM '1'
     OR coalesce(p_scene->>'generatorVersion','') !~ '^[0-9]+\.[0-9]+\.[0-9]+$'
     OR v_scene_type IS NULL
     OR v_scene_type NOT IN ('orman','magara','han','zindan','koy','mahalle','pazar','tapinak','demirci','mezarlik','liman')
     OR v_expected_geometry_keys IS NULL
     OR coalesce(p_scene->>'seed','')='' OR char_length(p_scene->>'seed')>64
     OR coalesce(p_scene->>'width','') !~ '^[0-9]+$'
     OR coalesce(p_scene->>'height','') !~ '^[0-9]+$'
     OR (p_scene->>'width')::integer NOT BETWEEN 24 AND 60
     OR (p_scene->>'height')::integer NOT BETWEEN 18 AND 44
     OR jsonb_typeof(v_geometry) IS DISTINCT FROM 'object'
     OR NOT (v_geometry ?& v_expected_geometry_keys)
     OR jsonb_typeof(p_scene->'entities') IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_scene->'entities') > 500 THEN
    RAISE EXCEPTION 'S02_SCENE_DOCUMENT_SCHEMA_INVALID';
  END IF;

  SELECT count(*) INTO v_entity_count
    FROM jsonb_array_elements(p_scene->'entities') AS entity(value)
   WHERE jsonb_typeof(entity.value) IS DISTINCT FROM 'object'
      OR coalesce(entity.value->>'id','') !~ '^[A-Za-z0-9_-]{1,64}$'
      OR coalesce(entity.value->>'kind','') NOT IN ('pc','ally','neutral','enemy','object')
      OR jsonb_typeof(entity.value->'x') IS DISTINCT FROM 'number'
      OR jsonb_typeof(entity.value->'y') IS DISTINCT FROM 'number'
      OR (entity.value ? 'assetId' AND (
           EXISTS (SELECT 1 FROM jsonb_object_keys(entity.value) AS field(key)
                    WHERE field.key NOT IN ('id','kind','name','x','y','assetId','assetVersion','rotation','variant','state','parentId','surfaceId'))
           OR entity.value->>'kind' IS DISTINCT FROM 'object'
           OR coalesce(entity.value->>'assetVersion','') !~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,31}$'
           OR jsonb_typeof(entity.value->'rotation') NOT IN ('number','null')
           OR jsonb_typeof(entity.value->'state') NOT IN ('object','null')
           OR coalesce(entity.value->>'variant','') !~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,95}$' AND entity.value ? 'variant'
           OR entity.value ? 'file'
           OR entity.value ? 'assetData'
           OR entity.value ? 'assetBase64'
           OR entity.value ? 'imageData'
           OR entity.value ? 'imageBase64'
           OR (entity.value ? 'avatar' AND coalesce(entity.value->>'avatar','') LIKE 'data:image/%')
      ))
      OR (entity.value ? 'assetVersion' AND NOT (entity.value ? 'assetId'))
      OR (entity.value ? 'parentId' AND coalesce(entity.value->>'parentId','') !~ '^[A-Za-z0-9_-]{1,64}$')
      OR (entity.value ? 'surfaceId' AND coalesce(entity.value->>'surfaceId','') !~ '^[A-Za-z0-9_-]{1,64}$')
      OR (entity.value ? 'parentId' AND entity.value ? 'surfaceId'
          AND entity.value->>'parentId' IS DISTINCT FROM entity.value->>'surfaceId');
  IF v_entity_count > 0 THEN
    RAISE EXCEPTION 'S02_SCENE_ENTITY_SCHEMA_INVALID';
  END IF;

  SELECT count(*) INTO v_entity_count
    FROM (
      SELECT value->>'id'
        FROM jsonb_array_elements(p_scene->'entities') AS entity(value)
       GROUP BY value->>'id'
      HAVING count(*) > 1
    ) duplicate_ids;
  IF v_entity_count > 0 THEN
    RAISE EXCEPTION 'S02_SCENE_ENTITY_DUPLICATE_ID';
  END IF;

  SELECT count(*) INTO v_entity_count
    FROM jsonb_array_elements(p_scene->'entities') AS entity(value)
    LEFT JOIN gm_scene.asset_catalog AS asset
      ON asset.asset_id=entity.value->>'assetId'
     AND asset.asset_version=entity.value->>'assetVersion'
   WHERE entity.value ? 'assetId'
     AND (
       asset.asset_id IS NULL
       OR (
         entity.value ? 'variant'
         AND NOT EXISTS (
           SELECT 1
             FROM jsonb_array_elements(
               CASE WHEN asset.asset_json IS NOT NULL
                    AND jsonb_typeof(asset.asset_json->'variants')='array'
                    THEN asset.asset_json->'variants' ELSE '[]'::jsonb END
             ) AS variant(value)
            WHERE variant.value->>'id'=entity.value->>'variant'
         )
       )
     );
  IF v_entity_count > 0 THEN
    RAISE EXCEPTION 'S02_SCENE_ASSET_REFERENCE_INVALID';
  END IF;

  SELECT count(*) INTO v_entity_count
    FROM jsonb_array_elements(p_scene->'entities') AS child(value)
   WHERE (child.value ? 'parentId' OR child.value ? 'surfaceId')
     AND (
       child.value->>'id'=coalesce(child.value->>'surfaceId',child.value->>'parentId')
       OR (
         child.value ? 'parentId'
         AND NOT EXISTS (
           SELECT 1
             FROM jsonb_array_elements(p_scene->'entities') AS parent(value)
             JOIN gm_scene.asset_catalog AS asset
               ON asset.asset_id=parent.value->>'assetId'
              AND asset.asset_version=parent.value->>'assetVersion'
            WHERE parent.value->>'id'=child.value->>'parentId'
              AND parent.value->>'kind'='object'
         )
       )
       OR (
         child.value ? 'surfaceId'
         AND NOT EXISTS (
           SELECT 1
             FROM jsonb_array_elements(p_scene->'entities') AS parent(value)
             JOIN gm_scene.asset_catalog AS asset
               ON asset.asset_id=parent.value->>'assetId'
              AND asset.asset_version=parent.value->>'assetVersion'
            WHERE parent.value->>'id'=child.value->>'surfaceId'
              AND parent.value->>'kind'='object'
              AND asset.asset_json->'gameplayProperties'->>'supportsItems'='true'
         )
       )
     );
  IF v_entity_count > 0 THEN
    RAISE EXCEPTION 'S02_SCENE_PARENT_OR_SURFACE_INVALID';
  END IF;

  WITH RECURSIVE object_parent_chain(start_id,current_id,visited,cycle) AS (
    SELECT entity.value->>'id',
           coalesce(entity.value->>'surfaceId',entity.value->>'parentId'),
           ARRAY[entity.value->>'id',coalesce(entity.value->>'surfaceId',entity.value->>'parentId')],
           entity.value->>'id'=coalesce(entity.value->>'surfaceId',entity.value->>'parentId')
      FROM jsonb_array_elements(p_scene->'entities') AS entity(value)
     WHERE (entity.value ? 'parentId' OR entity.value ? 'surfaceId')
    UNION ALL
    SELECT chain.start_id,
           coalesce(parent.value->>'surfaceId',parent.value->>'parentId'),
           chain.visited || coalesce(parent.value->>'surfaceId',parent.value->>'parentId'),
           coalesce(parent.value->>'surfaceId',parent.value->>'parentId') = ANY(chain.visited)
      FROM object_parent_chain AS chain
      JOIN jsonb_array_elements(p_scene->'entities') AS parent(value)
        ON parent.value->>'id'=chain.current_id
     WHERE NOT chain.cycle
       AND (parent.value ? 'parentId' OR parent.value ? 'surfaceId')
  )
  SELECT count(*) INTO v_entity_count FROM object_parent_chain WHERE cycle;
  IF v_entity_count > 0 THEN
    RAISE EXCEPTION 'S02_SCENE_PARENT_CYCLE_INVALID';
  END IF;

  v_room := gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_SCENE_ROOM_INVITE_INVALID';
  END IF;
  v_member := gm_s02.member(v_room.id);
  IF v_room.gm_key IS DISTINCT FROM btrim(coalesce(p_gm_key,'')) THEN
    RAISE EXCEPTION 'S02_SCENE_GM_PERMISSION_REQUIRED';
  END IF;

  v_scene_digest := encode(sha256(convert_to(p_scene::text,'UTF8')),'hex');
  v_request_digest := encode(sha256(convert_to(
    jsonb_build_object(
      'room_id',v_room.id,
      'expected_revision',p_expected_revision,
      'scene',p_scene
    )::text,'UTF8'
  )),'hex');

  PERFORM pg_advisory_xact_lock(hashtextextended(v_room.id::text||':gm-scene',0));

  SELECT request_digest,result
    INTO v_existing_digest,v_existing_result
    FROM gm_scene.scene_write_receipts
   WHERE room_id=v_room.id
     AND member_id=v_member
     AND request_id=p_request_id
   FOR UPDATE;
  IF FOUND THEN
    IF v_existing_digest IS DISTINCT FROM v_request_digest THEN
      RAISE EXCEPTION 'S02_SCENE_REQUEST_DIGEST_CONFLICT';
    END IF;
    RETURN v_existing_result||jsonb_build_object('idempotent_replay',true);
  END IF;

  SELECT revision INTO v_current_revision
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR UPDATE;
  v_current_revision := coalesce(v_current_revision,0);

  IF p_expected_revision <> v_current_revision THEN
    RETURN jsonb_build_object(
      'status','conflict',
      'room_id',v_room.id,
      'expected_revision',p_expected_revision,
      'current_revision',v_current_revision,
      'retryable',true
    );
  END IF;

  v_next_revision := v_current_revision + 1;

  INSERT INTO gm_scene.room_scenes(
    room_id,revision,scene_json,scene_digest,updated_by,updated_at
  ) VALUES (
    v_room.id,v_next_revision,p_scene,v_scene_digest,v_member,clock_timestamp()
  )
  ON CONFLICT(room_id) DO UPDATE SET
    revision=EXCLUDED.revision,
    scene_json=EXCLUDED.scene_json,
    scene_digest=EXCLUDED.scene_digest,
    updated_by=EXCLUDED.updated_by,
    updated_at=EXCLUDED.updated_at;

  INSERT INTO gm_scene.scene_revision_events(
    room_id,revision,request_id,member_id,scene_digest
  ) VALUES(v_room.id,v_next_revision,p_request_id,v_member,v_scene_digest);

  v_result := jsonb_build_object(
    'status','saved',
    'room_id',v_room.id,
    'member_id',v_member,
    'request_id',p_request_id,
    'revision',v_next_revision,
    'digest',v_scene_digest,
    'updated_at',clock_timestamp(),
    'idempotent_replay',false
  );

  INSERT INTO gm_scene.scene_write_receipts(
    room_id,member_id,request_id,request_digest,result
  ) VALUES(v_room.id,v_member,p_request_id,v_request_digest,v_result);

  RETURN v_result;
END;
$function$;

ALTER FUNCTION public.s02_scene_asset_manifest_publish_v1(jsonb) OWNER TO postgres;
ALTER FUNCTION public.s02_scene_asset_manifest_read_v1(text,text) OWNER TO postgres;
ALTER FUNCTION public.s02_scene_save_v1(text,text,text,uuid,bigint,jsonb) OWNER TO postgres;

REVOKE ALL ON FUNCTION public.s02_scene_asset_manifest_publish_v1(jsonb) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.s02_scene_asset_manifest_read_v1(text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.s02_scene_save_v1(text,text,text,uuid,bigint,jsonb) FROM PUBLIC,anon;

GRANT EXECUTE ON FUNCTION public.s02_scene_asset_manifest_publish_v1(jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.s02_scene_asset_manifest_read_v1(text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.s02_scene_save_v1(text,text,text,uuid,bigint,jsonb) TO authenticated;

COMMIT;

      OR coalesce(a.value->>'file','') ~ '(^/|(^|/)\.\.?(/|$)|//)'
      OR lower(substring(coalesce(a.value->>'file','') from '\.([^.]+)$'))
           IS DISTINCT FROM lower(a.value->>'format')
      OR jsonb_typeof(a.value->'widthPx') IS DISTINCT FROM 'number'
      OR jsonb_typeof(a.value->'heightPx') IS DISTINCT FROM 'number'
      OR jsonb_typeof(a.value->'footprintW') IS DISTINCT FROM 'number'
      OR jsonb_typeof(a.value->'footprintH') IS DISTINCT FROM 'number'
      OR CASE WHEN jsonb_typeof(a.value->'widthPx')='number'
              THEN (a.value->>'widthPx')::numeric NOT BETWEEN 1 AND 8192
                   OR trunc((a.value->>'widthPx')::numeric)<>(a.value->>'widthPx')::numeric ELSE true END
      OR CASE WHEN jsonb_typeof(a.value->'heightPx')='number'
              THEN (a.value->>'heightPx')::numeric NOT BETWEEN 1 AND 8192
                   OR trunc((a.value->>'heightPx')::numeric)<>(a.value->>'heightPx')::numeric ELSE true END
      OR CASE WHEN jsonb_typeof(a.value->'footprintW')='number'
              THEN (a.value->>'footprintW')::numeric NOT BETWEEN 0.000001 AND 60 ELSE true END
      OR CASE WHEN jsonb_typeof(a.value->'footprintH')='number'
              THEN (a.value->>'footprintH')::numeric NOT BETWEEN 0.000001 AND 44 ELSE true END
      OR jsonb_typeof(a.value->'anchor') IS DISTINCT FROM 'object'
      OR jsonb_typeof(a.value->'anchor'->'x') IS DISTINCT FROM 'number'
      OR jsonb_typeof(a.value->'anchor'->'y') IS DISTINCT FROM 'number'
      OR CASE WHEN jsonb_typeof(a.value->'anchor'->'x')='number'
              THEN (a.value->'anchor'->>'x')::numeric NOT BETWEEN 0 AND 1 ELSE true END
      OR CASE WHEN jsonb_typeof(a.value->'anchor'->'y')='number'
              THEN (a.value->'anchor'->>'y')::numeric NOT BETWEEN 0 AND 1 ELSE true END
      OR jsonb_typeof(a.value->'defaultRotation') IS DISTINCT FROM 'number'
      OR coalesce(a.value->>'renderLayer','') NOT IN
           ('zemin-dekoru','fiziksel-nesne','yuzey-esyasi','karakter-tokeni','ust-katman')
      OR jsonb_typeof(a.value->'variants') IS DISTINCT FROM 'array'
      OR jsonb_array_length(CASE WHEN jsonb_typeof(a.value->'variants')='array'
                                 THEN a.value->'variants' ELSE '[]'::jsonb END) > 64
      OR jsonb_typeof(a.value->'tags') IS DISTINCT FROM 'array'
      OR jsonb_array_length(CASE WHEN jsonb_typeof(a.value->'tags')='array'
                                 THEN a.value->'tags' ELSE '[]'::jsonb END) > 64
      OR EXISTS (
        SELECT 1 FROM jsonb_array_elements(
          CASE WHEN jsonb_typeof(a.value->'tags')='array' THEN a.value->'tags' ELSE '[]'::jsonb END
        ) AS tag(value)
        WHERE jsonb_typeof(tag.value) IS DISTINCT FROM 'string' OR char_length(tag.value #>> '{}') > 48
      )
      OR jsonb_typeof(a.value->'gameplayProperties') IS DISTINCT FROM 'object'
      OR EXISTS (
        SELECT 1
          FROM jsonb_array_elements(
            CASE WHEN jsonb_typeof(a.value->'variants')='array'
                 THEN a.value->'variants' ELSE '[]'::jsonb END
          ) AS v(value)
         WHERE jsonb_typeof(v.value) IS DISTINCT FROM 'object'
            OR EXISTS (SELECT 1 FROM jsonb_object_keys(CASE WHEN jsonb_typeof(v.value)='object' THEN v.value ELSE '{}'::jsonb END) AS field(key)
                        WHERE field.key NOT IN ('id','file','format'))
            OR coalesce(v.value->>'id','') !~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,95}$'
            OR coalesce(v.value->>'format',a.value->>'format') NOT IN ('png','webp','svg')
            OR char_length(v.value->>'file') > 240
            OR coalesce(v.value->>'file','') !~ '^[A-Za-z0-9._/-]+\.(png|webp|svg)
            OR coalesce(v.value->>'file','') ~ '(^/|(^|/)\.\.?(/|$)|//)'
            OR lower(substring(coalesce(v.value->>'file','') from '\.([^.]+)$'))
                 IS DISTINCT FROM lower(coalesce(v.value->>'format',a.value->>'format'))
      )
      OR EXISTS (
        SELECT 1
          FROM (
            SELECT variant.value->>'id' AS variant_id
              FROM jsonb_array_elements(
                CASE WHEN jsonb_typeof(a.value->'variants')='array' THEN a.value->'variants' ELSE '[]'::jsonb END
              ) AS variant(value)
             GROUP BY variant.value->>'id'
            HAVING count(*) > 1
          ) AS duplicate_variants
      )
      OR EXISTS (
        SELECT 1
          FROM jsonb_each(
            CASE WHEN jsonb_typeof(a.value->'gameplayProperties')='object'
                 THEN a.value->'gameplayProperties' ELSE '{}'::jsonb END
          ) AS gp(key,value)
         WHERE gp.key NOT IN ('blocksMovement','blocksVision','providesCover',
                              'interactable','walkable','supportsItems','collisionFootprint')
            OR (gp.key IN ('blocksMovement','blocksVision','providesCover',
                           'interactable','walkable','supportsItems')
                AND jsonb_typeof(gp.value) IS DISTINCT FROM 'boolean')
            OR (gp.key='collisionFootprint' AND jsonb_typeof(gp.value) IS DISTINCT FROM 'object')
      )
      OR (
        a.value->'gameplayProperties' ? 'collisionFootprint'
        AND (
          EXISTS (SELECT 1 FROM jsonb_object_keys(CASE WHEN jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint')='object' THEN a.value->'gameplayProperties'->'collisionFootprint' ELSE '{}'::jsonb END) AS field(key)
                   WHERE field.key NOT IN ('x','y','w','h'))
          OR jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'x') IS DISTINCT FROM 'number'
          OR jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'y') IS DISTINCT FROM 'number'
          OR jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'w') IS DISTINCT FROM 'number'
          OR jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'h') IS DISTINCT FROM 'number'
          OR CASE WHEN jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'w')='number'
                  THEN (a.value->'gameplayProperties'->'collisionFootprint'->>'w')::numeric <= 0 ELSE true END
          OR CASE WHEN jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'x')='number'
                  THEN abs((a.value->'gameplayProperties'->'collisionFootprint'->>'x')::numeric) > 60 ELSE true END
          OR CASE WHEN jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'y')='number'
                  THEN abs((a.value->'gameplayProperties'->'collisionFootprint'->>'y')::numeric) > 44 ELSE true END
          OR CASE WHEN jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'w')='number'
                  THEN (a.value->'gameplayProperties'->'collisionFootprint'->>'w')::numeric NOT BETWEEN 0.000001 AND 60 ELSE true END
          OR CASE WHEN jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'h')='number'
                  THEN (a.value->'gameplayProperties'->'collisionFootprint'->>'h')::numeric NOT BETWEEN 0.000001 AND 44 ELSE true END
        )
      );

  IF v_invalid_count > 0 THEN
    RAISE EXCEPTION 'S02_SCENE_ASSET_MANIFEST_INVALID';
  END IF;

  SELECT count(*) INTO v_duplicate_count
    FROM (
      SELECT value->>'assetId',value->>'version'
        FROM jsonb_array_elements(p_manifest->'assets') AS a(value)
       GROUP BY value->>'assetId',value->>'version'
      HAVING count(*) > 1
    ) duplicates;
  IF v_duplicate_count > 0 THEN
    RAISE EXCEPTION 'S02_SCENE_ASSET_DUPLICATE_VERSION';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_scene:asset_catalog',0));
  IF EXISTS (
    SELECT 1
      FROM jsonb_array_elements(p_manifest->'assets') AS incoming(value)
      JOIN gm_scene.asset_catalog AS current
        ON current.asset_id=incoming.value->>'assetId'
       AND current.asset_version=incoming.value->>'version'
     WHERE current.asset_json IS DISTINCT FROM incoming.value
  ) THEN
    RAISE EXCEPTION 'S02_SCENE_ASSET_VERSION_IMMUTABLE';
  END IF;
  INSERT INTO gm_scene.asset_catalog(asset_id,asset_version,asset_json,published_at)
  SELECT value->>'assetId',value->>'version',value,clock_timestamp()
    FROM jsonb_array_elements(p_manifest->'assets') AS a(value)
  ON CONFLICT(asset_id,asset_version) DO NOTHING;

  GET DIAGNOSTICS v_asset_count = ROW_COUNT;
  RETURN jsonb_build_object(
    'status','published',
    'submitted_count',jsonb_array_length(p_manifest->'assets'),
    'inserted_or_updated_count',v_asset_count,
    'manifest_version',1
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.s02_scene_asset_manifest_read_v1(
  p_code text,
  p_invite text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_s02, gm_scene
AS $function$
DECLARE
  v_room public.dnd_rooms;
  v_member uuid;
  v_assets jsonb;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_SCENE_AUTHENTICATED_USER_REQUIRED';
  END IF;
  v_room := gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_SCENE_ROOM_INVITE_INVALID';
  END IF;
  v_member := gm_s02.member(v_room.id);
  SELECT coalesce(jsonb_agg(asset_json ORDER BY asset_id,asset_version),'[]'::jsonb)
    INTO v_assets
    FROM gm_scene.asset_catalog;
  RETURN jsonb_build_object(
    'status','ok',
    'manifestVersion',1,
    'member_id',v_member,
    'assets',v_assets
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.s02_scene_save_v1(
  p_code text,
  p_invite text,
  p_gm_key text,
  p_request_id uuid,
  p_expected_revision bigint,
  p_scene jsonb
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_s02, gm_scene
AS $function$
DECLARE
  v_room public.dnd_rooms;
  v_member uuid;
  v_current_revision bigint := 0;
  v_next_revision bigint;
  v_scene_digest text;
  v_request_digest text;
  v_existing_digest text;
  v_existing_result jsonb;
  v_result jsonb;
  v_scene_type text;
  v_geometry jsonb;
  v_expected_geometry_keys text[];
  v_entity_count integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_SCENE_AUTHENTICATED_USER_REQUIRED';
  END IF;
  IF p_request_id IS NULL OR p_expected_revision IS NULL OR p_expected_revision < 0 THEN
    RAISE EXCEPTION 'S02_SCENE_REQUEST_ID_OR_REVISION_INVALID';
  END IF;
  IF p_scene IS NULL OR jsonb_typeof(p_scene) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'S02_SCENE_DOCUMENT_INVALID';
  END IF;
  IF octet_length(p_scene::text) > 4194304 THEN
    RAISE EXCEPTION 'S02_SCENE_DOCUMENT_TOO_LARGE';
  END IF;

  v_scene_type := p_scene->>'type';
  v_geometry := p_scene->'geometry';
  v_expected_geometry_keys := CASE v_scene_type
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
    ELSE NULL
  END;

  IF p_scene->>'schemaVersion' IS DISTINCT FROM '1'
     OR coalesce(p_scene->>'generatorVersion','') !~ '^[0-9]+\.[0-9]+\.[0-9]+$'
     OR v_scene_type IS NULL
     OR v_scene_type NOT IN ('orman','magara','han','zindan','koy','mahalle','pazar','tapinak','demirci','mezarlik','liman')
     OR v_expected_geometry_keys IS NULL
     OR coalesce(p_scene->>'seed','')='' OR char_length(p_scene->>'seed')>64
     OR coalesce(p_scene->>'width','') !~ '^[0-9]+$'
     OR coalesce(p_scene->>'height','') !~ '^[0-9]+$'
     OR (p_scene->>'width')::integer NOT BETWEEN 24 AND 60
     OR (p_scene->>'height')::integer NOT BETWEEN 18 AND 44
     OR jsonb_typeof(v_geometry) IS DISTINCT FROM 'object'
     OR NOT (v_geometry ?& v_expected_geometry_keys)
     OR jsonb_typeof(p_scene->'entities') IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_scene->'entities') > 500 THEN
    RAISE EXCEPTION 'S02_SCENE_DOCUMENT_SCHEMA_INVALID';
  END IF;

  SELECT count(*) INTO v_entity_count
    FROM jsonb_array_elements(p_scene->'entities') AS entity(value)
   WHERE jsonb_typeof(entity.value) IS DISTINCT FROM 'object'
      OR coalesce(entity.value->>'id','') !~ '^[A-Za-z0-9_-]{1,64}$'
      OR coalesce(entity.value->>'kind','') NOT IN ('pc','ally','neutral','enemy','object')
      OR jsonb_typeof(entity.value->'x') IS DISTINCT FROM 'number'
      OR jsonb_typeof(entity.value->'y') IS DISTINCT FROM 'number'
      OR (entity.value ? 'assetId' AND (
           EXISTS (SELECT 1 FROM jsonb_object_keys(entity.value) AS field(key)
                    WHERE field.key NOT IN ('id','kind','name','x','y','assetId','assetVersion','rotation','variant','state','parentId','surfaceId'))
           OR entity.value->>'kind' IS DISTINCT FROM 'object'
           OR coalesce(entity.value->>'assetVersion','') !~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,31}$'
           OR jsonb_typeof(entity.value->'rotation') NOT IN ('number','null')
           OR jsonb_typeof(entity.value->'state') NOT IN ('object','null')
           OR coalesce(entity.value->>'variant','') !~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,95}$' AND entity.value ? 'variant'
           OR entity.value ? 'file'
           OR entity.value ? 'assetData'
           OR entity.value ? 'assetBase64'
           OR entity.value ? 'imageData'
           OR entity.value ? 'imageBase64'
           OR (entity.value ? 'avatar' AND coalesce(entity.value->>'avatar','') LIKE 'data:image/%')
      ))
      OR (entity.value ? 'assetVersion' AND NOT (entity.value ? 'assetId'))
      OR (entity.value ? 'parentId' AND coalesce(entity.value->>'parentId','') !~ '^[A-Za-z0-9_-]{1,64}$')
      OR (entity.value ? 'surfaceId' AND coalesce(entity.value->>'surfaceId','') !~ '^[A-Za-z0-9_-]{1,64}$')
      OR (entity.value ? 'parentId' AND entity.value ? 'surfaceId'
          AND entity.value->>'parentId' IS DISTINCT FROM entity.value->>'surfaceId');
  IF v_entity_count > 0 THEN
    RAISE EXCEPTION 'S02_SCENE_ENTITY_SCHEMA_INVALID';
  END IF;

  SELECT count(*) INTO v_entity_count
    FROM (
      SELECT value->>'id'
        FROM jsonb_array_elements(p_scene->'entities') AS entity(value)
       GROUP BY value->>'id'
      HAVING count(*) > 1
    ) duplicate_ids;
  IF v_entity_count > 0 THEN
    RAISE EXCEPTION 'S02_SCENE_ENTITY_DUPLICATE_ID';
  END IF;

  SELECT count(*) INTO v_entity_count
    FROM jsonb_array_elements(p_scene->'entities') AS entity(value)
    LEFT JOIN gm_scene.asset_catalog AS asset
      ON asset.asset_id=entity.value->>'assetId'
     AND asset.asset_version=entity.value->>'assetVersion'
   WHERE entity.value ? 'assetId'
     AND (
       asset.asset_id IS NULL
       OR (
         entity.value ? 'variant'
         AND NOT EXISTS (
           SELECT 1
             FROM jsonb_array_elements(
               CASE WHEN asset.asset_json IS NOT NULL
                    AND jsonb_typeof(asset.asset_json->'variants')='array'
                    THEN asset.asset_json->'variants' ELSE '[]'::jsonb END
             ) AS variant(value)
            WHERE variant.value->>'id'=entity.value->>'variant'
         )
       )
     );
  IF v_entity_count > 0 THEN
    RAISE EXCEPTION 'S02_SCENE_ASSET_REFERENCE_INVALID';
  END IF;

  SELECT count(*) INTO v_entity_count
    FROM jsonb_array_elements(p_scene->'entities') AS child(value)
   WHERE (child.value ? 'parentId' OR child.value ? 'surfaceId')
     AND (
       child.value->>'id'=coalesce(child.value->>'surfaceId',child.value->>'parentId')
       OR (
         child.value ? 'parentId'
         AND NOT EXISTS (
           SELECT 1
             FROM jsonb_array_elements(p_scene->'entities') AS parent(value)
             JOIN gm_scene.asset_catalog AS asset
               ON asset.asset_id=parent.value->>'assetId'
              AND asset.asset_version=parent.value->>'assetVersion'
            WHERE parent.value->>'id'=child.value->>'parentId'
              AND parent.value->>'kind'='object'
         )
       )
       OR (
         child.value ? 'surfaceId'
         AND NOT EXISTS (
           SELECT 1
             FROM jsonb_array_elements(p_scene->'entities') AS parent(value)
             JOIN gm_scene.asset_catalog AS asset
               ON asset.asset_id=parent.value->>'assetId'
              AND asset.asset_version=parent.value->>'assetVersion'
            WHERE parent.value->>'id'=child.value->>'surfaceId'
              AND parent.value->>'kind'='object'
              AND asset.asset_json->'gameplayProperties'->>'supportsItems'='true'
         )
       )
     );
  IF v_entity_count > 0 THEN
    RAISE EXCEPTION 'S02_SCENE_PARENT_OR_SURFACE_INVALID';
  END IF;

  WITH RECURSIVE object_parent_chain(start_id,current_id,visited,cycle) AS (
    SELECT entity.value->>'id',
           coalesce(entity.value->>'surfaceId',entity.value->>'parentId'),
           ARRAY[entity.value->>'id',coalesce(entity.value->>'surfaceId',entity.value->>'parentId')],
           entity.value->>'id'=coalesce(entity.value->>'surfaceId',entity.value->>'parentId')
      FROM jsonb_array_elements(p_scene->'entities') AS entity(value)
     WHERE (entity.value ? 'parentId' OR entity.value ? 'surfaceId')
    UNION ALL
    SELECT chain.start_id,
           coalesce(parent.value->>'surfaceId',parent.value->>'parentId'),
           chain.visited || coalesce(parent.value->>'surfaceId',parent.value->>'parentId'),
           coalesce(parent.value->>'surfaceId',parent.value->>'parentId') = ANY(chain.visited)
      FROM object_parent_chain AS chain
      JOIN jsonb_array_elements(p_scene->'entities') AS parent(value)
        ON parent.value->>'id'=chain.current_id
     WHERE NOT chain.cycle
       AND (parent.value ? 'parentId' OR parent.value ? 'surfaceId')
  )
  SELECT count(*) INTO v_entity_count FROM object_parent_chain WHERE cycle;
  IF v_entity_count > 0 THEN
    RAISE EXCEPTION 'S02_SCENE_PARENT_CYCLE_INVALID';
  END IF;

  v_room := gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_SCENE_ROOM_INVITE_INVALID';
  END IF;
  v_member := gm_s02.member(v_room.id);
  IF v_room.gm_key IS DISTINCT FROM btrim(coalesce(p_gm_key,'')) THEN
    RAISE EXCEPTION 'S02_SCENE_GM_PERMISSION_REQUIRED';
  END IF;

  v_scene_digest := encode(sha256(convert_to(p_scene::text,'UTF8')),'hex');
  v_request_digest := encode(sha256(convert_to(
    jsonb_build_object(
      'room_id',v_room.id,
      'expected_revision',p_expected_revision,
      'scene',p_scene
    )::text,'UTF8'
  )),'hex');

  PERFORM pg_advisory_xact_lock(hashtextextended(v_room.id::text||':gm-scene',0));

  SELECT request_digest,result
    INTO v_existing_digest,v_existing_result
    FROM gm_scene.scene_write_receipts
   WHERE room_id=v_room.id
     AND member_id=v_member
     AND request_id=p_request_id
   FOR UPDATE;
  IF FOUND THEN
    IF v_existing_digest IS DISTINCT FROM v_request_digest THEN
      RAISE EXCEPTION 'S02_SCENE_REQUEST_DIGEST_CONFLICT';
    END IF;
    RETURN v_existing_result||jsonb_build_object('idempotent_replay',true);
  END IF;

  SELECT revision INTO v_current_revision
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR UPDATE;
  v_current_revision := coalesce(v_current_revision,0);

  IF p_expected_revision <> v_current_revision THEN
    RETURN jsonb_build_object(
      'status','conflict',
      'room_id',v_room.id,
      'expected_revision',p_expected_revision,
      'current_revision',v_current_revision,
      'retryable',true
    );
  END IF;

  v_next_revision := v_current_revision + 1;

  INSERT INTO gm_scene.room_scenes(
    room_id,revision,scene_json,scene_digest,updated_by,updated_at
  ) VALUES (
    v_room.id,v_next_revision,p_scene,v_scene_digest,v_member,clock_timestamp()
  )
  ON CONFLICT(room_id) DO UPDATE SET
    revision=EXCLUDED.revision,
    scene_json=EXCLUDED.scene_json,
    scene_digest=EXCLUDED.scene_digest,
    updated_by=EXCLUDED.updated_by,
    updated_at=EXCLUDED.updated_at;

  INSERT INTO gm_scene.scene_revision_events(
    room_id,revision,request_id,member_id,scene_digest
  ) VALUES(v_room.id,v_next_revision,p_request_id,v_member,v_scene_digest);

  v_result := jsonb_build_object(
    'status','saved',
    'room_id',v_room.id,
    'member_id',v_member,
    'request_id',p_request_id,
    'revision',v_next_revision,
    'digest',v_scene_digest,
    'updated_at',clock_timestamp(),
    'idempotent_replay',false
  );

  INSERT INTO gm_scene.scene_write_receipts(
    room_id,member_id,request_id,request_digest,result
  ) VALUES(v_room.id,v_member,p_request_id,v_request_digest,v_result);

  RETURN v_result;
END;
$function$;

ALTER FUNCTION public.s02_scene_asset_manifest_publish_v1(jsonb) OWNER TO postgres;
ALTER FUNCTION public.s02_scene_asset_manifest_read_v1(text,text) OWNER TO postgres;
ALTER FUNCTION public.s02_scene_save_v1(text,text,text,uuid,bigint,jsonb) OWNER TO postgres;

REVOKE ALL ON FUNCTION public.s02_scene_asset_manifest_publish_v1(jsonb) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.s02_scene_asset_manifest_read_v1(text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.s02_scene_save_v1(text,text,text,uuid,bigint,jsonb) FROM PUBLIC,anon;

GRANT EXECUTE ON FUNCTION public.s02_scene_asset_manifest_publish_v1(jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.s02_scene_asset_manifest_read_v1(text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.s02_scene_save_v1(text,text,text,uuid,bigint,jsonb) TO authenticated;

COMMIT;

            OR coalesce(v.value->>'file','') ~ '(^/|(^|/)\.\.?(/|$)|//)'
            OR lower(substring(coalesce(v.value->>'file','') from '\.([^.]+)$'))
                 IS DISTINCT FROM lower(coalesce(v.value->>'format',a.value->>'format'))
      )
      OR EXISTS (
        SELECT 1
          FROM (
            SELECT variant.value->>'id' AS variant_id
              FROM jsonb_array_elements(
                CASE WHEN jsonb_typeof(a.value->'variants')='array' THEN a.value->'variants' ELSE '[]'::jsonb END
              ) AS variant(value)
             GROUP BY variant.value->>'id'
            HAVING count(*) > 1
          ) AS duplicate_variants
      )
      OR EXISTS (
        SELECT 1
          FROM jsonb_each(
            CASE WHEN jsonb_typeof(a.value->'gameplayProperties')='object'
                 THEN a.value->'gameplayProperties' ELSE '{}'::jsonb END
          ) AS gp(key,value)
         WHERE gp.key NOT IN ('blocksMovement','blocksVision','providesCover',
                              'interactable','walkable','supportsItems','collisionFootprint')
            OR (gp.key IN ('blocksMovement','blocksVision','providesCover',
                           'interactable','walkable','supportsItems')
                AND jsonb_typeof(gp.value) IS DISTINCT FROM 'boolean')
            OR (gp.key='collisionFootprint' AND jsonb_typeof(gp.value) IS DISTINCT FROM 'object')
      )
      OR (
        a.value->'gameplayProperties' ? 'collisionFootprint'
        AND (
          EXISTS (SELECT 1 FROM jsonb_object_keys(CASE WHEN jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint')='object' THEN a.value->'gameplayProperties'->'collisionFootprint' ELSE '{}'::jsonb END) AS field(key)
                   WHERE field.key NOT IN ('x','y','w','h'))
          OR jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'x') IS DISTINCT FROM 'number'
          OR jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'y') IS DISTINCT FROM 'number'
          OR jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'w') IS DISTINCT FROM 'number'
          OR jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'h') IS DISTINCT FROM 'number'
          OR CASE WHEN jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'w')='number'
                  THEN (a.value->'gameplayProperties'->'collisionFootprint'->>'w')::numeric <= 0 ELSE true END
          OR CASE WHEN jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'x')='number'
                  THEN abs((a.value->'gameplayProperties'->'collisionFootprint'->>'x')::numeric) > 60 ELSE true END
          OR CASE WHEN jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'y')='number'
                  THEN abs((a.value->'gameplayProperties'->'collisionFootprint'->>'y')::numeric) > 44 ELSE true END
          OR CASE WHEN jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'w')='number'
                  THEN (a.value->'gameplayProperties'->'collisionFootprint'->>'w')::numeric NOT BETWEEN 0.000001 AND 60 ELSE true END
          OR CASE WHEN jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'h')='number'
                  THEN (a.value->'gameplayProperties'->'collisionFootprint'->>'h')::numeric NOT BETWEEN 0.000001 AND 44 ELSE true END
        )
      );

  IF v_invalid_count > 0 THEN
    RAISE EXCEPTION 'S02_SCENE_ASSET_MANIFEST_INVALID';
  END IF;

  SELECT count(*) INTO v_duplicate_count
    FROM (
      SELECT value->>'assetId',value->>'version'
        FROM jsonb_array_elements(p_manifest->'assets') AS a(value)
       GROUP BY value->>'assetId',value->>'version'
      HAVING count(*) > 1
    ) duplicates;
  IF v_duplicate_count > 0 THEN
    RAISE EXCEPTION 'S02_SCENE_ASSET_DUPLICATE_VERSION';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_scene:asset_catalog',0));
  IF EXISTS (
    SELECT 1
      FROM jsonb_array_elements(p_manifest->'assets') AS incoming(value)
      JOIN gm_scene.asset_catalog AS current
        ON current.asset_id=incoming.value->>'assetId'
       AND current.asset_version=incoming.value->>'version'
     WHERE current.asset_json IS DISTINCT FROM incoming.value
  ) THEN
    RAISE EXCEPTION 'S02_SCENE_ASSET_VERSION_IMMUTABLE';
  END IF;
  INSERT INTO gm_scene.asset_catalog(asset_id,asset_version,asset_json,published_at)
  SELECT value->>'assetId',value->>'version',value,clock_timestamp()
    FROM jsonb_array_elements(p_manifest->'assets') AS a(value)
  ON CONFLICT(asset_id,asset_version) DO NOTHING;

  GET DIAGNOSTICS v_asset_count = ROW_COUNT;
  RETURN jsonb_build_object(
    'status','published',
    'submitted_count',jsonb_array_length(p_manifest->'assets'),
    'inserted_or_updated_count',v_asset_count,
    'manifest_version',1
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.s02_scene_asset_manifest_read_v1(
  p_code text,
  p_invite text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_s02, gm_scene
AS $function$
DECLARE
  v_room public.dnd_rooms;
  v_member uuid;
  v_assets jsonb;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_SCENE_AUTHENTICATED_USER_REQUIRED';
  END IF;
  v_room := gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_SCENE_ROOM_INVITE_INVALID';
  END IF;
  v_member := gm_s02.member(v_room.id);
  SELECT coalesce(jsonb_agg(asset_json ORDER BY asset_id,asset_version),'[]'::jsonb)
    INTO v_assets
    FROM gm_scene.asset_catalog;
  RETURN jsonb_build_object(
    'status','ok',
    'manifestVersion',1,
    'member_id',v_member,
    'assets',v_assets
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.s02_scene_save_v1(
  p_code text,
  p_invite text,
  p_gm_key text,
  p_request_id uuid,
  p_expected_revision bigint,
  p_scene jsonb
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_s02, gm_scene
AS $function$
DECLARE
  v_room public.dnd_rooms;
  v_member uuid;
  v_current_revision bigint := 0;
  v_next_revision bigint;
  v_scene_digest text;
  v_request_digest text;
  v_existing_digest text;
  v_existing_result jsonb;
  v_result jsonb;
  v_scene_type text;
  v_geometry jsonb;
  v_expected_geometry_keys text[];
  v_entity_count integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_SCENE_AUTHENTICATED_USER_REQUIRED';
  END IF;
  IF p_request_id IS NULL OR p_expected_revision IS NULL OR p_expected_revision < 0 THEN
    RAISE EXCEPTION 'S02_SCENE_REQUEST_ID_OR_REVISION_INVALID';
  END IF;
  IF p_scene IS NULL OR jsonb_typeof(p_scene) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'S02_SCENE_DOCUMENT_INVALID';
  END IF;
  IF octet_length(p_scene::text) > 4194304 THEN
    RAISE EXCEPTION 'S02_SCENE_DOCUMENT_TOO_LARGE';
  END IF;

  v_scene_type := p_scene->>'type';
  v_geometry := p_scene->'geometry';
  v_expected_geometry_keys := CASE v_scene_type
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
    ELSE NULL
  END;

  IF p_scene->>'schemaVersion' IS DISTINCT FROM '1'
     OR coalesce(p_scene->>'generatorVersion','') !~ '^[0-9]+\.[0-9]+\.[0-9]+$'
     OR v_scene_type IS NULL
     OR v_scene_type NOT IN ('orman','magara','han','zindan','koy','mahalle','pazar','tapinak','demirci','mezarlik','liman')
     OR v_expected_geometry_keys IS NULL
     OR coalesce(p_scene->>'seed','')='' OR char_length(p_scene->>'seed')>64
     OR coalesce(p_scene->>'width','') !~ '^[0-9]+$'
     OR coalesce(p_scene->>'height','') !~ '^[0-9]+$'
     OR (p_scene->>'width')::integer NOT BETWEEN 24 AND 60
     OR (p_scene->>'height')::integer NOT BETWEEN 18 AND 44
     OR jsonb_typeof(v_geometry) IS DISTINCT FROM 'object'
     OR NOT (v_geometry ?& v_expected_geometry_keys)
     OR jsonb_typeof(p_scene->'entities') IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_scene->'entities') > 500 THEN
    RAISE EXCEPTION 'S02_SCENE_DOCUMENT_SCHEMA_INVALID';
  END IF;

  SELECT count(*) INTO v_entity_count
    FROM jsonb_array_elements(p_scene->'entities') AS entity(value)
   WHERE jsonb_typeof(entity.value) IS DISTINCT FROM 'object'
      OR coalesce(entity.value->>'id','') !~ '^[A-Za-z0-9_-]{1,64}$'
      OR coalesce(entity.value->>'kind','') NOT IN ('pc','ally','neutral','enemy','object')
      OR jsonb_typeof(entity.value->'x') IS DISTINCT FROM 'number'
      OR jsonb_typeof(entity.value->'y') IS DISTINCT FROM 'number'
      OR (entity.value ? 'assetId' AND (
           EXISTS (SELECT 1 FROM jsonb_object_keys(entity.value) AS field(key)
                    WHERE field.key NOT IN ('id','kind','name','x','y','assetId','assetVersion','rotation','variant','state','parentId','surfaceId'))
           OR entity.value->>'kind' IS DISTINCT FROM 'object'
           OR coalesce(entity.value->>'assetVersion','') !~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,31}$'
           OR jsonb_typeof(entity.value->'rotation') NOT IN ('number','null')
           OR jsonb_typeof(entity.value->'state') NOT IN ('object','null')
           OR coalesce(entity.value->>'variant','') !~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,95}$' AND entity.value ? 'variant'
           OR entity.value ? 'file'
           OR entity.value ? 'assetData'
           OR entity.value ? 'assetBase64'
           OR entity.value ? 'imageData'
           OR entity.value ? 'imageBase64'
           OR (entity.value ? 'avatar' AND coalesce(entity.value->>'avatar','') LIKE 'data:image/%')
      ))
      OR (entity.value ? 'assetVersion' AND NOT (entity.value ? 'assetId'))
      OR (entity.value ? 'parentId' AND coalesce(entity.value->>'parentId','') !~ '^[A-Za-z0-9_-]{1,64}$')
      OR (entity.value ? 'surfaceId' AND coalesce(entity.value->>'surfaceId','') !~ '^[A-Za-z0-9_-]{1,64}$')
      OR (entity.value ? 'parentId' AND entity.value ? 'surfaceId'
          AND entity.value->>'parentId' IS DISTINCT FROM entity.value->>'surfaceId');
  IF v_entity_count > 0 THEN
    RAISE EXCEPTION 'S02_SCENE_ENTITY_SCHEMA_INVALID';
  END IF;

  SELECT count(*) INTO v_entity_count
    FROM (
      SELECT value->>'id'
        FROM jsonb_array_elements(p_scene->'entities') AS entity(value)
       GROUP BY value->>'id'
      HAVING count(*) > 1
    ) duplicate_ids;
  IF v_entity_count > 0 THEN
    RAISE EXCEPTION 'S02_SCENE_ENTITY_DUPLICATE_ID';
  END IF;

  SELECT count(*) INTO v_entity_count
    FROM jsonb_array_elements(p_scene->'entities') AS entity(value)
    LEFT JOIN gm_scene.asset_catalog AS asset
      ON asset.asset_id=entity.value->>'assetId'
     AND asset.asset_version=entity.value->>'assetVersion'
   WHERE entity.value ? 'assetId'
     AND (
       asset.asset_id IS NULL
       OR (
         entity.value ? 'variant'
         AND NOT EXISTS (
           SELECT 1
             FROM jsonb_array_elements(
               CASE WHEN asset.asset_json IS NOT NULL
                    AND jsonb_typeof(asset.asset_json->'variants')='array'
                    THEN asset.asset_json->'variants' ELSE '[]'::jsonb END
             ) AS variant(value)
            WHERE variant.value->>'id'=entity.value->>'variant'
         )
       )
     );
  IF v_entity_count > 0 THEN
    RAISE EXCEPTION 'S02_SCENE_ASSET_REFERENCE_INVALID';
  END IF;

  SELECT count(*) INTO v_entity_count
    FROM jsonb_array_elements(p_scene->'entities') AS child(value)
   WHERE (child.value ? 'parentId' OR child.value ? 'surfaceId')
     AND (
       child.value->>'id'=coalesce(child.value->>'surfaceId',child.value->>'parentId')
       OR (
         child.value ? 'parentId'
         AND NOT EXISTS (
           SELECT 1
             FROM jsonb_array_elements(p_scene->'entities') AS parent(value)
             JOIN gm_scene.asset_catalog AS asset
               ON asset.asset_id=parent.value->>'assetId'
              AND asset.asset_version=parent.value->>'assetVersion'
            WHERE parent.value->>'id'=child.value->>'parentId'
              AND parent.value->>'kind'='object'
         )
       )
       OR (
         child.value ? 'surfaceId'
         AND NOT EXISTS (
           SELECT 1
             FROM jsonb_array_elements(p_scene->'entities') AS parent(value)
             JOIN gm_scene.asset_catalog AS asset
               ON asset.asset_id=parent.value->>'assetId'
              AND asset.asset_version=parent.value->>'assetVersion'
            WHERE parent.value->>'id'=child.value->>'surfaceId'
              AND parent.value->>'kind'='object'
              AND asset.asset_json->'gameplayProperties'->>'supportsItems'='true'
         )
       )
     );
  IF v_entity_count > 0 THEN
    RAISE EXCEPTION 'S02_SCENE_PARENT_OR_SURFACE_INVALID';
  END IF;

  WITH RECURSIVE object_parent_chain(start_id,current_id,visited,cycle) AS (
    SELECT entity.value->>'id',
           coalesce(entity.value->>'surfaceId',entity.value->>'parentId'),
           ARRAY[entity.value->>'id',coalesce(entity.value->>'surfaceId',entity.value->>'parentId')],
           entity.value->>'id'=coalesce(entity.value->>'surfaceId',entity.value->>'parentId')
      FROM jsonb_array_elements(p_scene->'entities') AS entity(value)
     WHERE (entity.value ? 'parentId' OR entity.value ? 'surfaceId')
    UNION ALL
    SELECT chain.start_id,
           coalesce(parent.value->>'surfaceId',parent.value->>'parentId'),
           chain.visited || coalesce(parent.value->>'surfaceId',parent.value->>'parentId'),
           coalesce(parent.value->>'surfaceId',parent.value->>'parentId') = ANY(chain.visited)
      FROM object_parent_chain AS chain
      JOIN jsonb_array_elements(p_scene->'entities') AS parent(value)
        ON parent.value->>'id'=chain.current_id
     WHERE NOT chain.cycle
       AND (parent.value ? 'parentId' OR parent.value ? 'surfaceId')
  )
  SELECT count(*) INTO v_entity_count FROM object_parent_chain WHERE cycle;
  IF v_entity_count > 0 THEN
    RAISE EXCEPTION 'S02_SCENE_PARENT_CYCLE_INVALID';
  END IF;

  v_room := gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_SCENE_ROOM_INVITE_INVALID';
  END IF;
  v_member := gm_s02.member(v_room.id);
  IF v_room.gm_key IS DISTINCT FROM btrim(coalesce(p_gm_key,'')) THEN
    RAISE EXCEPTION 'S02_SCENE_GM_PERMISSION_REQUIRED';
  END IF;

  v_scene_digest := encode(sha256(convert_to(p_scene::text,'UTF8')),'hex');
  v_request_digest := encode(sha256(convert_to(
    jsonb_build_object(
      'room_id',v_room.id,
      'expected_revision',p_expected_revision,
      'scene',p_scene
    )::text,'UTF8'
  )),'hex');

  PERFORM pg_advisory_xact_lock(hashtextextended(v_room.id::text||':gm-scene',0));

  SELECT request_digest,result
    INTO v_existing_digest,v_existing_result
    FROM gm_scene.scene_write_receipts
   WHERE room_id=v_room.id
     AND member_id=v_member
     AND request_id=p_request_id
   FOR UPDATE;
  IF FOUND THEN
    IF v_existing_digest IS DISTINCT FROM v_request_digest THEN
      RAISE EXCEPTION 'S02_SCENE_REQUEST_DIGEST_CONFLICT';
    END IF;
    RETURN v_existing_result||jsonb_build_object('idempotent_replay',true);
  END IF;

  SELECT revision INTO v_current_revision
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR UPDATE;
  v_current_revision := coalesce(v_current_revision,0);

  IF p_expected_revision <> v_current_revision THEN
    RETURN jsonb_build_object(
      'status','conflict',
      'room_id',v_room.id,
      'expected_revision',p_expected_revision,
      'current_revision',v_current_revision,
      'retryable',true
    );
  END IF;

  v_next_revision := v_current_revision + 1;

  INSERT INTO gm_scene.room_scenes(
    room_id,revision,scene_json,scene_digest,updated_by,updated_at
  ) VALUES (
    v_room.id,v_next_revision,p_scene,v_scene_digest,v_member,clock_timestamp()
  )
  ON CONFLICT(room_id) DO UPDATE SET
    revision=EXCLUDED.revision,
    scene_json=EXCLUDED.scene_json,
    scene_digest=EXCLUDED.scene_digest,
    updated_by=EXCLUDED.updated_by,
    updated_at=EXCLUDED.updated_at;

  INSERT INTO gm_scene.scene_revision_events(
    room_id,revision,request_id,member_id,scene_digest
  ) VALUES(v_room.id,v_next_revision,p_request_id,v_member,v_scene_digest);

  v_result := jsonb_build_object(
    'status','saved',
    'room_id',v_room.id,
    'member_id',v_member,
    'request_id',p_request_id,
    'revision',v_next_revision,
    'digest',v_scene_digest,
    'updated_at',clock_timestamp(),
    'idempotent_replay',false
  );

  INSERT INTO gm_scene.scene_write_receipts(
    room_id,member_id,request_id,request_digest,result
  ) VALUES(v_room.id,v_member,p_request_id,v_request_digest,v_result);

  RETURN v_result;
END;
$function$;

ALTER FUNCTION public.s02_scene_asset_manifest_publish_v1(jsonb) OWNER TO postgres;
ALTER FUNCTION public.s02_scene_asset_manifest_read_v1(text,text) OWNER TO postgres;
ALTER FUNCTION public.s02_scene_save_v1(text,text,text,uuid,bigint,jsonb) OWNER TO postgres;

REVOKE ALL ON FUNCTION public.s02_scene_asset_manifest_publish_v1(jsonb) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.s02_scene_asset_manifest_read_v1(text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.s02_scene_save_v1(text,text,text,uuid,bigint,jsonb) FROM PUBLIC,anon;

GRANT EXECUTE ON FUNCTION public.s02_scene_asset_manifest_publish_v1(jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.s02_scene_asset_manifest_read_v1(text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.s02_scene_save_v1(text,text,text,uuid,bigint,jsonb) TO authenticated;

COMMIT;

      OR coalesce(a.value->>'file','') ~ '(^/|(^|/)\.\.?(/|$)|//)'
      OR lower(substring(coalesce(a.value->>'file','') from '\.([^.]+)$'))
           IS DISTINCT FROM lower(a.value->>'format')
      OR jsonb_typeof(a.value->'widthPx') IS DISTINCT FROM 'number'
      OR jsonb_typeof(a.value->'heightPx') IS DISTINCT FROM 'number'
      OR jsonb_typeof(a.value->'footprintW') IS DISTINCT FROM 'number'
      OR jsonb_typeof(a.value->'footprintH') IS DISTINCT FROM 'number'
      OR CASE WHEN jsonb_typeof(a.value->'widthPx')='number'
              THEN (a.value->>'widthPx')::numeric NOT BETWEEN 1 AND 8192
                   OR trunc((a.value->>'widthPx')::numeric)<>(a.value->>'widthPx')::numeric ELSE true END
      OR CASE WHEN jsonb_typeof(a.value->'heightPx')='number'
              THEN (a.value->>'heightPx')::numeric NOT BETWEEN 1 AND 8192
                   OR trunc((a.value->>'heightPx')::numeric)<>(a.value->>'heightPx')::numeric ELSE true END
      OR CASE WHEN jsonb_typeof(a.value->'footprintW')='number'
              THEN (a.value->>'footprintW')::numeric NOT BETWEEN 0.000001 AND 60 ELSE true END
      OR CASE WHEN jsonb_typeof(a.value->'footprintH')='number'
              THEN (a.value->>'footprintH')::numeric NOT BETWEEN 0.000001 AND 44 ELSE true END
      OR jsonb_typeof(a.value->'anchor') IS DISTINCT FROM 'object'
      OR jsonb_typeof(a.value->'anchor'->'x') IS DISTINCT FROM 'number'
      OR jsonb_typeof(a.value->'anchor'->'y') IS DISTINCT FROM 'number'
      OR CASE WHEN jsonb_typeof(a.value->'anchor'->'x')='number'
              THEN (a.value->'anchor'->>'x')::numeric NOT BETWEEN 0 AND 1 ELSE true END
      OR CASE WHEN jsonb_typeof(a.value->'anchor'->'y')='number'
              THEN (a.value->'anchor'->>'y')::numeric NOT BETWEEN 0 AND 1 ELSE true END
      OR jsonb_typeof(a.value->'defaultRotation') IS DISTINCT FROM 'number'
      OR coalesce(a.value->>'renderLayer','') NOT IN
           ('zemin-dekoru','fiziksel-nesne','yuzey-esyasi','karakter-tokeni','ust-katman')
      OR jsonb_typeof(a.value->'variants') IS DISTINCT FROM 'array'
      OR jsonb_array_length(CASE WHEN jsonb_typeof(a.value->'variants')='array'
                                 THEN a.value->'variants' ELSE '[]'::jsonb END) > 64
      OR jsonb_typeof(a.value->'tags') IS DISTINCT FROM 'array'
      OR jsonb_array_length(CASE WHEN jsonb_typeof(a.value->'tags')='array'
                                 THEN a.value->'tags' ELSE '[]'::jsonb END) > 64
      OR EXISTS (
        SELECT 1 FROM jsonb_array_elements(
          CASE WHEN jsonb_typeof(a.value->'tags')='array' THEN a.value->'tags' ELSE '[]'::jsonb END
        ) AS tag(value)
        WHERE jsonb_typeof(tag.value) IS DISTINCT FROM 'string' OR char_length(tag.value #>> '{}') > 48
      )
      OR jsonb_typeof(a.value->'gameplayProperties') IS DISTINCT FROM 'object'
      OR EXISTS (
        SELECT 1
          FROM jsonb_array_elements(
            CASE WHEN jsonb_typeof(a.value->'variants')='array'
                 THEN a.value->'variants' ELSE '[]'::jsonb END
          ) AS v(value)
         WHERE jsonb_typeof(v.value) IS DISTINCT FROM 'object'
            OR EXISTS (SELECT 1 FROM jsonb_object_keys(CASE WHEN jsonb_typeof(v.value)='object' THEN v.value ELSE '{}'::jsonb END) AS field(key)
                        WHERE field.key NOT IN ('id','file','format'))
            OR coalesce(v.value->>'id','') !~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,95}$'
            OR coalesce(v.value->>'format',a.value->>'format') NOT IN ('png','webp','svg')
            OR char_length(v.value->>'file') > 240
            OR coalesce(v.value->>'file','') !~ '^[A-Za-z0-9._/-]+\.(png|webp|svg)
            OR coalesce(v.value->>'file','') ~ '(^/|(^|/)\.\.?(/|$)|//)'
            OR lower(substring(coalesce(v.value->>'file','') from '\.([^.]+)$'))
                 IS DISTINCT FROM lower(coalesce(v.value->>'format',a.value->>'format'))
      )
      OR EXISTS (
        SELECT 1
          FROM (
            SELECT variant.value->>'id' AS variant_id
              FROM jsonb_array_elements(
                CASE WHEN jsonb_typeof(a.value->'variants')='array' THEN a.value->'variants' ELSE '[]'::jsonb END
              ) AS variant(value)
             GROUP BY variant.value->>'id'
            HAVING count(*) > 1
          ) AS duplicate_variants
      )
      OR EXISTS (
        SELECT 1
          FROM jsonb_each(
            CASE WHEN jsonb_typeof(a.value->'gameplayProperties')='object'
                 THEN a.value->'gameplayProperties' ELSE '{}'::jsonb END
          ) AS gp(key,value)
         WHERE gp.key NOT IN ('blocksMovement','blocksVision','providesCover',
                              'interactable','walkable','supportsItems','collisionFootprint')
            OR (gp.key IN ('blocksMovement','blocksVision','providesCover',
                           'interactable','walkable','supportsItems')
                AND jsonb_typeof(gp.value) IS DISTINCT FROM 'boolean')
            OR (gp.key='collisionFootprint' AND jsonb_typeof(gp.value) IS DISTINCT FROM 'object')
      )
      OR (
        a.value->'gameplayProperties' ? 'collisionFootprint'
        AND (
          EXISTS (SELECT 1 FROM jsonb_object_keys(CASE WHEN jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint')='object' THEN a.value->'gameplayProperties'->'collisionFootprint' ELSE '{}'::jsonb END) AS field(key)
                   WHERE field.key NOT IN ('x','y','w','h'))
          OR jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'x') IS DISTINCT FROM 'number'
          OR jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'y') IS DISTINCT FROM 'number'
          OR jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'w') IS DISTINCT FROM 'number'
          OR jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'h') IS DISTINCT FROM 'number'
          OR CASE WHEN jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'w')='number'
                  THEN (a.value->'gameplayProperties'->'collisionFootprint'->>'w')::numeric <= 0 ELSE true END
          OR CASE WHEN jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'x')='number'
                  THEN abs((a.value->'gameplayProperties'->'collisionFootprint'->>'x')::numeric) > 60 ELSE true END
          OR CASE WHEN jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'y')='number'
                  THEN abs((a.value->'gameplayProperties'->'collisionFootprint'->>'y')::numeric) > 44 ELSE true END
          OR CASE WHEN jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'w')='number'
                  THEN (a.value->'gameplayProperties'->'collisionFootprint'->>'w')::numeric NOT BETWEEN 0.000001 AND 60 ELSE true END
          OR CASE WHEN jsonb_typeof(a.value->'gameplayProperties'->'collisionFootprint'->'h')='number'
                  THEN (a.value->'gameplayProperties'->'collisionFootprint'->>'h')::numeric NOT BETWEEN 0.000001 AND 44 ELSE true END
        )
      );

  IF v_invalid_count > 0 THEN
    RAISE EXCEPTION 'S02_SCENE_ASSET_MANIFEST_INVALID';
  END IF;

  SELECT count(*) INTO v_duplicate_count
    FROM (
      SELECT value->>'assetId',value->>'version'
        FROM jsonb_array_elements(p_manifest->'assets') AS a(value)
       GROUP BY value->>'assetId',value->>'version'
      HAVING count(*) > 1
    ) duplicates;
  IF v_duplicate_count > 0 THEN
    RAISE EXCEPTION 'S02_SCENE_ASSET_DUPLICATE_VERSION';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_scene:asset_catalog',0));
  IF EXISTS (
    SELECT 1
      FROM jsonb_array_elements(p_manifest->'assets') AS incoming(value)
      JOIN gm_scene.asset_catalog AS current
        ON current.asset_id=incoming.value->>'assetId'
       AND current.asset_version=incoming.value->>'version'
     WHERE current.asset_json IS DISTINCT FROM incoming.value
  ) THEN
    RAISE EXCEPTION 'S02_SCENE_ASSET_VERSION_IMMUTABLE';
  END IF;
  INSERT INTO gm_scene.asset_catalog(asset_id,asset_version,asset_json,published_at)
  SELECT value->>'assetId',value->>'version',value,clock_timestamp()
    FROM jsonb_array_elements(p_manifest->'assets') AS a(value)
  ON CONFLICT(asset_id,asset_version) DO NOTHING;

  GET DIAGNOSTICS v_asset_count = ROW_COUNT;
  RETURN jsonb_build_object(
    'status','published',
    'submitted_count',jsonb_array_length(p_manifest->'assets'),
    'inserted_or_updated_count',v_asset_count,
    'manifest_version',1
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.s02_scene_asset_manifest_read_v1(
  p_code text,
  p_invite text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_s02, gm_scene
AS $function$
DECLARE
  v_room public.dnd_rooms;
  v_member uuid;
  v_assets jsonb;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_SCENE_AUTHENTICATED_USER_REQUIRED';
  END IF;
  v_room := gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_SCENE_ROOM_INVITE_INVALID';
  END IF;
  v_member := gm_s02.member(v_room.id);
  SELECT coalesce(jsonb_agg(asset_json ORDER BY asset_id,asset_version),'[]'::jsonb)
    INTO v_assets
    FROM gm_scene.asset_catalog;
  RETURN jsonb_build_object(
    'status','ok',
    'manifestVersion',1,
    'member_id',v_member,
    'assets',v_assets
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.s02_scene_save_v1(
  p_code text,
  p_invite text,
  p_gm_key text,
  p_request_id uuid,
  p_expected_revision bigint,
  p_scene jsonb
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, gm_s02, gm_scene
AS $function$
DECLARE
  v_room public.dnd_rooms;
  v_member uuid;
  v_current_revision bigint := 0;
  v_next_revision bigint;
  v_scene_digest text;
  v_request_digest text;
  v_existing_digest text;
  v_existing_result jsonb;
  v_result jsonb;
  v_scene_type text;
  v_geometry jsonb;
  v_expected_geometry_keys text[];
  v_entity_count integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_SCENE_AUTHENTICATED_USER_REQUIRED';
  END IF;
  IF p_request_id IS NULL OR p_expected_revision IS NULL OR p_expected_revision < 0 THEN
    RAISE EXCEPTION 'S02_SCENE_REQUEST_ID_OR_REVISION_INVALID';
  END IF;
  IF p_scene IS NULL OR jsonb_typeof(p_scene) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'S02_SCENE_DOCUMENT_INVALID';
  END IF;
  IF octet_length(p_scene::text) > 4194304 THEN
    RAISE EXCEPTION 'S02_SCENE_DOCUMENT_TOO_LARGE';
  END IF;

  v_scene_type := p_scene->>'type';
  v_geometry := p_scene->'geometry';
  v_expected_geometry_keys := CASE v_scene_type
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
    ELSE NULL
  END;

  IF p_scene->>'schemaVersion' IS DISTINCT FROM '1'
     OR coalesce(p_scene->>'generatorVersion','') !~ '^[0-9]+\.[0-9]+\.[0-9]+$'
     OR v_scene_type IS NULL
     OR v_scene_type NOT IN ('orman','magara','han','zindan','koy','mahalle','pazar','tapinak','demirci','mezarlik','liman')
     OR v_expected_geometry_keys IS NULL
     OR coalesce(p_scene->>'seed','')='' OR char_length(p_scene->>'seed')>64
     OR coalesce(p_scene->>'width','') !~ '^[0-9]+$'
     OR coalesce(p_scene->>'height','') !~ '^[0-9]+$'
     OR (p_scene->>'width')::integer NOT BETWEEN 24 AND 60
     OR (p_scene->>'height')::integer NOT BETWEEN 18 AND 44
     OR jsonb_typeof(v_geometry) IS DISTINCT FROM 'object'
     OR NOT (v_geometry ?& v_expected_geometry_keys)
     OR jsonb_typeof(p_scene->'entities') IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_scene->'entities') > 500 THEN
    RAISE EXCEPTION 'S02_SCENE_DOCUMENT_SCHEMA_INVALID';
  END IF;

  SELECT count(*) INTO v_entity_count
    FROM jsonb_array_elements(p_scene->'entities') AS entity(value)
   WHERE jsonb_typeof(entity.value) IS DISTINCT FROM 'object'
      OR coalesce(entity.value->>'id','') !~ '^[A-Za-z0-9_-]{1,64}$'
      OR coalesce(entity.value->>'kind','') NOT IN ('pc','ally','neutral','enemy','object')
      OR jsonb_typeof(entity.value->'x') IS DISTINCT FROM 'number'
      OR jsonb_typeof(entity.value->'y') IS DISTINCT FROM 'number'
      OR (entity.value ? 'assetId' AND (
           EXISTS (SELECT 1 FROM jsonb_object_keys(entity.value) AS field(key)
                    WHERE field.key NOT IN ('id','kind','name','x','y','assetId','assetVersion','rotation','variant','state','parentId','surfaceId'))
           OR entity.value->>'kind' IS DISTINCT FROM 'object'
           OR coalesce(entity.value->>'assetVersion','') !~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,31}$'
           OR jsonb_typeof(entity.value->'rotation') NOT IN ('number','null')
           OR jsonb_typeof(entity.value->'state') NOT IN ('object','null')
           OR coalesce(entity.value->>'variant','') !~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,95}$' AND entity.value ? 'variant'
           OR entity.value ? 'file'
           OR entity.value ? 'assetData'
           OR entity.value ? 'assetBase64'
           OR entity.value ? 'imageData'
           OR entity.value ? 'imageBase64'
           OR (entity.value ? 'avatar' AND coalesce(entity.value->>'avatar','') LIKE 'data:image/%')
      ))
      OR (entity.value ? 'assetVersion' AND NOT (entity.value ? 'assetId'))
      OR (entity.value ? 'parentId' AND coalesce(entity.value->>'parentId','') !~ '^[A-Za-z0-9_-]{1,64}$')
      OR (entity.value ? 'surfaceId' AND coalesce(entity.value->>'surfaceId','') !~ '^[A-Za-z0-9_-]{1,64}$')
      OR (entity.value ? 'parentId' AND entity.value ? 'surfaceId'
          AND entity.value->>'parentId' IS DISTINCT FROM entity.value->>'surfaceId');
  IF v_entity_count > 0 THEN
    RAISE EXCEPTION 'S02_SCENE_ENTITY_SCHEMA_INVALID';
  END IF;

  SELECT count(*) INTO v_entity_count
    FROM (
      SELECT value->>'id'
        FROM jsonb_array_elements(p_scene->'entities') AS entity(value)
       GROUP BY value->>'id'
      HAVING count(*) > 1
    ) duplicate_ids;
  IF v_entity_count > 0 THEN
    RAISE EXCEPTION 'S02_SCENE_ENTITY_DUPLICATE_ID';
  END IF;

  SELECT count(*) INTO v_entity_count
    FROM jsonb_array_elements(p_scene->'entities') AS entity(value)
    LEFT JOIN gm_scene.asset_catalog AS asset
      ON asset.asset_id=entity.value->>'assetId'
     AND asset.asset_version=entity.value->>'assetVersion'
   WHERE entity.value ? 'assetId'
     AND (
       asset.asset_id IS NULL
       OR (
         entity.value ? 'variant'
         AND NOT EXISTS (
           SELECT 1
             FROM jsonb_array_elements(
               CASE WHEN asset.asset_json IS NOT NULL
                    AND jsonb_typeof(asset.asset_json->'variants')='array'
                    THEN asset.asset_json->'variants' ELSE '[]'::jsonb END
             ) AS variant(value)
            WHERE variant.value->>'id'=entity.value->>'variant'
         )
       )
     );
  IF v_entity_count > 0 THEN
    RAISE EXCEPTION 'S02_SCENE_ASSET_REFERENCE_INVALID';
  END IF;

  SELECT count(*) INTO v_entity_count
    FROM jsonb_array_elements(p_scene->'entities') AS child(value)
   WHERE (child.value ? 'parentId' OR child.value ? 'surfaceId')
     AND (
       child.value->>'id'=coalesce(child.value->>'surfaceId',child.value->>'parentId')
       OR (
         child.value ? 'parentId'
         AND NOT EXISTS (
           SELECT 1
             FROM jsonb_array_elements(p_scene->'entities') AS parent(value)
             JOIN gm_scene.asset_catalog AS asset
               ON asset.asset_id=parent.value->>'assetId'
              AND asset.asset_version=parent.value->>'assetVersion'
            WHERE parent.value->>'id'=child.value->>'parentId'
              AND parent.value->>'kind'='object'
         )
       )
       OR (
         child.value ? 'surfaceId'
         AND NOT EXISTS (
           SELECT 1
             FROM jsonb_array_elements(p_scene->'entities') AS parent(value)
             JOIN gm_scene.asset_catalog AS asset
               ON asset.asset_id=parent.value->>'assetId'
              AND asset.asset_version=parent.value->>'assetVersion'
            WHERE parent.value->>'id'=child.value->>'surfaceId'
              AND parent.value->>'kind'='object'
              AND asset.asset_json->'gameplayProperties'->>'supportsItems'='true'
         )
       )
     );
  IF v_entity_count > 0 THEN
    RAISE EXCEPTION 'S02_SCENE_PARENT_OR_SURFACE_INVALID';
  END IF;

  WITH RECURSIVE object_parent_chain(start_id,current_id,visited,cycle) AS (
    SELECT entity.value->>'id',
           coalesce(entity.value->>'surfaceId',entity.value->>'parentId'),
           ARRAY[entity.value->>'id',coalesce(entity.value->>'surfaceId',entity.value->>'parentId')],
           entity.value->>'id'=coalesce(entity.value->>'surfaceId',entity.value->>'parentId')
      FROM jsonb_array_elements(p_scene->'entities') AS entity(value)
     WHERE (entity.value ? 'parentId' OR entity.value ? 'surfaceId')
    UNION ALL
    SELECT chain.start_id,
           coalesce(parent.value->>'surfaceId',parent.value->>'parentId'),
           chain.visited || coalesce(parent.value->>'surfaceId',parent.value->>'parentId'),
           coalesce(parent.value->>'surfaceId',parent.value->>'parentId') = ANY(chain.visited)
      FROM object_parent_chain AS chain
      JOIN jsonb_array_elements(p_scene->'entities') AS parent(value)
        ON parent.value->>'id'=chain.current_id
     WHERE NOT chain.cycle
       AND (parent.value ? 'parentId' OR parent.value ? 'surfaceId')
  )
  SELECT count(*) INTO v_entity_count FROM object_parent_chain WHERE cycle;
  IF v_entity_count > 0 THEN
    RAISE EXCEPTION 'S02_SCENE_PARENT_CYCLE_INVALID';
  END IF;

  v_room := gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_SCENE_ROOM_INVITE_INVALID';
  END IF;
  v_member := gm_s02.member(v_room.id);
  IF v_room.gm_key IS DISTINCT FROM btrim(coalesce(p_gm_key,'')) THEN
    RAISE EXCEPTION 'S02_SCENE_GM_PERMISSION_REQUIRED';
  END IF;

  v_scene_digest := encode(sha256(convert_to(p_scene::text,'UTF8')),'hex');
  v_request_digest := encode(sha256(convert_to(
    jsonb_build_object(
      'room_id',v_room.id,
      'expected_revision',p_expected_revision,
      'scene',p_scene
    )::text,'UTF8'
  )),'hex');

  PERFORM pg_advisory_xact_lock(hashtextextended(v_room.id::text||':gm-scene',0));

  SELECT request_digest,result
    INTO v_existing_digest,v_existing_result
    FROM gm_scene.scene_write_receipts
   WHERE room_id=v_room.id
     AND member_id=v_member
     AND request_id=p_request_id
   FOR UPDATE;
  IF FOUND THEN
    IF v_existing_digest IS DISTINCT FROM v_request_digest THEN
      RAISE EXCEPTION 'S02_SCENE_REQUEST_DIGEST_CONFLICT';
    END IF;
    RETURN v_existing_result||jsonb_build_object('idempotent_replay',true);
  END IF;

  SELECT revision INTO v_current_revision
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR UPDATE;
  v_current_revision := coalesce(v_current_revision,0);

  IF p_expected_revision <> v_current_revision THEN
    RETURN jsonb_build_object(
      'status','conflict',
      'room_id',v_room.id,
      'expected_revision',p_expected_revision,
      'current_revision',v_current_revision,
      'retryable',true
    );
  END IF;

  v_next_revision := v_current_revision + 1;

  INSERT INTO gm_scene.room_scenes(
    room_id,revision,scene_json,scene_digest,updated_by,updated_at
  ) VALUES (
    v_room.id,v_next_revision,p_scene,v_scene_digest,v_member,clock_timestamp()
  )
  ON CONFLICT(room_id) DO UPDATE SET
    revision=EXCLUDED.revision,
    scene_json=EXCLUDED.scene_json,
    scene_digest=EXCLUDED.scene_digest,
    updated_by=EXCLUDED.updated_by,
    updated_at=EXCLUDED.updated_at;

  INSERT INTO gm_scene.scene_revision_events(
    room_id,revision,request_id,member_id,scene_digest
  ) VALUES(v_room.id,v_next_revision,p_request_id,v_member,v_scene_digest);

  v_result := jsonb_build_object(
    'status','saved',
    'room_id',v_room.id,
    'member_id',v_member,
    'request_id',p_request_id,
    'revision',v_next_revision,
    'digest',v_scene_digest,
    'updated_at',clock_timestamp(),
    'idempotent_replay',false
  );

  INSERT INTO gm_scene.scene_write_receipts(
    room_id,member_id,request_id,request_digest,result
  ) VALUES(v_room.id,v_member,p_request_id,v_request_digest,v_result);

  RETURN v_result;
END;
$function$;

ALTER FUNCTION public.s02_scene_asset_manifest_publish_v1(jsonb) OWNER TO postgres;
ALTER FUNCTION public.s02_scene_asset_manifest_read_v1(text,text) OWNER TO postgres;
ALTER FUNCTION public.s02_scene_save_v1(text,text,text,uuid,bigint,jsonb) OWNER TO postgres;

REVOKE ALL ON FUNCTION public.s02_scene_asset_manifest_publish_v1(jsonb) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.s02_scene_asset_manifest_read_v1(text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.s02_scene_save_v1(text,text,text,uuid,bigint,jsonb) FROM PUBLIC,anon;

GRANT EXECUTE ON FUNCTION public.s02_scene_asset_manifest_publish_v1(jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.s02_scene_asset_manifest_read_v1(text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.s02_scene_save_v1(text,text,text,uuid,bigint,jsonb) TO authenticated;

COMMIT;
