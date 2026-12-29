-- Preserve complete original object-library metadata in the versioned scene asset registry.
-- This additive migration keeps the existing service-role boundary and immutable version checks.
BEGIN;

CREATE OR REPLACE FUNCTION public.s02_scene_asset_manifest_publish_v1(p_manifest jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'gm_scene'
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
                  WHERE field.key NOT IN ('assetId','version','name','category','file','format','widthPx','heightPx','footprintW','footprintH' ,'visualFootprintW','visualFootprintH','sourceFile','anchor','defaultRotation','allowedRotations','placementType','renderLayer','variants','stateOptions','tags','gameplayProperties','sourceMetadata'))
      OR char_length(coalesce(a.value->>'assetId','')) NOT BETWEEN 1 AND 96
      OR translate(coalesce(a.value->>'assetId',''),'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-','') <> ''
      OR char_length(coalesce(a.value->>'version','')) NOT BETWEEN 1 AND 32
      OR translate(coalesce(a.value->>'version',''),'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-','') <> ''
      OR coalesce(a.value->>'name','') = ''
      OR char_length(a.value->>'name') > 100
      OR coalesce(a.value->>'category','') = ''
      OR char_length(a.value->>'category') > 64
      OR coalesce(a.value->>'format','') NOT IN ('png','webp','svg')
      OR char_length(a.value->>'file') > 240
      OR coalesce(a.value->>'file','') !~ ('^[A-Za-z0-9._/-]+[.](png|webp|svg)' || chr(36))
      OR coalesce(a.value->>'file','') ~ '(^/|(^|/)[.][.]?(/|$)|//)'
      OR (a.value ? 'sourceFile' AND (jsonb_typeof(a.value->'sourceFile') IS DISTINCT FROM 'string'
           OR char_length(coalesce(a.value->>'sourceFile',''))>240
           OR coalesce(a.value->>'sourceFile','') !~ ('^[A-Za-z0-9._/-]+[.]svg' || chr(36))
           OR coalesce(a.value->>'sourceFile','') ~ '(^/|(^|/)[.][.]?(/|$)|//)'))
      OR (a.value ? 'sourceMetadata' AND (
           jsonb_typeof(a.value->'sourceMetadata') IS DISTINCT FROM 'object'
           OR octet_length((a.value->'sourceMetadata')::text) > 32768
      ))
      OR lower(substring(coalesce(a.value->>'file','') from '[.]([^.]+)$'))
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
      OR (a.value ? 'visualFootprintW') IS DISTINCT FROM (a.value ? 'visualFootprintH')
      OR CASE WHEN a.value ? 'visualFootprintW'
              THEN jsonb_typeof(a.value->'visualFootprintW') IS DISTINCT FROM 'number'
                OR (a.value->>'visualFootprintW')::numeric NOT BETWEEN 0.000001 AND 60
              ELSE false END
      OR CASE WHEN a.value ? 'visualFootprintH'
              THEN jsonb_typeof(a.value->'visualFootprintH') IS DISTINCT FROM 'number'
                OR (a.value->>'visualFootprintH')::numeric NOT BETWEEN 0.000001 AND 44
              ELSE false END
      OR coalesce(a.value->>'placementType','floor') NOT IN ('floor','wall','wall_mount','water','deck','roof','ceiling')
      OR (a.value ? 'allowedRotations' AND (
           jsonb_typeof(a.value->'allowedRotations') IS DISTINCT FROM 'array'
           OR jsonb_array_length(CASE WHEN jsonb_typeof(a.value->'allowedRotations')='array' THEN a.value->'allowedRotations' ELSE '[]'::jsonb END) NOT BETWEEN 1 AND 360
           OR EXISTS (
             SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(a.value->'allowedRotations')='array' THEN a.value->'allowedRotations' ELSE '[]'::jsonb END) AS rotation(value)
             WHERE jsonb_typeof(rotation.value) IS DISTINCT FROM 'number'
                OR trunc((rotation.value #>> '{}')::numeric)<>(rotation.value #>> '{}')::numeric
                OR (rotation.value #>> '{}')::numeric NOT BETWEEN 0 AND 359
           )
           OR EXISTS (
             SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(a.value->'allowedRotations')='array' THEN a.value->'allowedRotations' ELSE '[]'::jsonb END) AS rotation(value)
             GROUP BY rotation.value HAVING count(*)>1
           )
           OR NOT (a.value->'allowedRotations' @> jsonb_build_array(mod(mod((a.value->>'defaultRotation')::numeric,360)+360,360)))
      ))
      OR (a.value ? 'stateOptions' AND (
           jsonb_typeof(a.value->'stateOptions') IS DISTINCT FROM 'array'
           OR jsonb_array_length(CASE WHEN jsonb_typeof(a.value->'stateOptions')='array' THEN a.value->'stateOptions' ELSE '[]'::jsonb END)>64
           OR EXISTS (
             SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(a.value->'stateOptions')='array' THEN a.value->'stateOptions' ELSE '[]'::jsonb END) AS state_option(value)
             WHERE jsonb_typeof(state_option.value) IS DISTINCT FROM 'string'
                OR char_length(state_option.value #>> '{}') NOT BETWEEN 1 AND 96
                OR translate(state_option.value #>> '{}','ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-','')<>''
           )
           OR EXISTS (
             SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(a.value->'stateOptions')='array' THEN a.value->'stateOptions' ELSE '[]'::jsonb END) AS state_option(value)
             GROUP BY state_option.value HAVING count(*)>1
           )
      ))
      OR jsonb_typeof(a.value->'anchor') IS DISTINCT FROM 'object'
      OR EXISTS (SELECT 1 FROM jsonb_object_keys(CASE WHEN jsonb_typeof(a.value->'anchor')='object' THEN a.value->'anchor' ELSE '{}'::jsonb END) AS anchor_field(key)
                  WHERE anchor_field.key NOT IN ('x','y'))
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
            OR char_length(coalesce(v.value->>'id','')) NOT BETWEEN 1 AND 96
            OR translate(coalesce(v.value->>'id',''),'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-','') <> ''
            OR coalesce(v.value->>'format',a.value->>'format') NOT IN ('png','webp','svg')
            OR char_length(v.value->>'file') > 240
            OR coalesce(v.value->>'file','') !~ ('^[A-Za-z0-9._/-]+[.](png|webp|svg)' || chr(36))
            OR coalesce(v.value->>'file','') ~ '(^/|(^|/)[.][.]?(/|$)|//)'
            OR lower(substring(coalesce(v.value->>'file','') from '[.]([^.]+)$'))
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
                              'interactable','walkable','supportsItems','collisionFootprint','coverLevel')
            OR (gp.key IN ('blocksMovement','blocksVision','providesCover',
                           'interactable','walkable','supportsItems')
                AND jsonb_typeof(gp.value) IS DISTINCT FROM 'boolean')
            OR (gp.key='collisionFootprint' AND jsonb_typeof(gp.value) IS DISTINCT FROM 'object')
            OR (gp.key='coverLevel' AND (jsonb_typeof(gp.value) IS DISTINCT FROM 'string' OR gp.value #>> '{}' NOT IN ('none','half','three-quarters','full')))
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
$function$
;

COMMIT;
