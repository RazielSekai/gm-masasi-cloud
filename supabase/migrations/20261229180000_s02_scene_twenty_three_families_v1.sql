-- Extend the server-authoritative scene document allowlist to all 23 scene families (15 existing + 8 new).
-- Existing scene types, JSON schema version and revision/idempotency protocol remain unchanged.
BEGIN;

CREATE OR REPLACE FUNCTION public.s02_scene_save_v1(p_code text, p_invite text, p_gm_key text, p_request_id uuid, p_expected_revision bigint, p_scene jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'gm_s02', 'gm_scene'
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
    WHEN 'kale' THEN ARRAY['moat','wall','walls','towers','gate','gatehouse','keep','courtyard','barracks','stables','bridge','flags','well','siegeEngines','entrances']
    WHEN 'maden' THEN ARRAY['chambers','tunnels','tracks','supportFrames','carts','oreVeins','shafts','pools','crystals','props','entrances']
    WHEN 'kanalizasyon' THEN ARRAY['channels','walkways','chambers','grates','pipes','bridges','gates','ladders','debris','vents','entrances']
    WHEN 'buyucu_kulesi' THEN ARRAY['cx','cy','outerR','innerR','rooms','walls','shelves','desks','crystals','runes','windows','portal','stairs','entrances']
    WHEN 'bataklik' THEN ARRAY['pools','islands','channels','reeds','deadTrees','logs','boardwalks','hummocks','entrances']
    WHEN 'col' THEN ARRAY['dunes','canyon','oasis','pools','rocks','palms','tents','trail','well','entrances']
    WHEN 'tundra' THEN ARRAY['snowDrifts','iceFields','frozenLake','crevasses','caveMouths','rocks','pines','tracks','camp','entrances']
    WHEN 'harabe' THEN ARRAY['streets','plazas','structures','brokenWalls','columns','debris','overgrowth','statues','wells','entrances']
    WHEN 'gemi' THEN ARRAY['hull','deck','rooms','walls','doors','masts','sails','rigging','hatches','wheel','cannons','cargo','entrances']
    WHEN 'malikane' THEN ARRAY['grounds','courtyard','mainHall','wings','rooms','walls','doors','windows','stairs','gardens','fountain','serviceCorridors','entrances']
    WHEN 'kale_alti_zindan' THEN ARRAY['grid','rooms','corridors','cells','gates','guardPosts','oubliettes','tortureChamber','chapel','crypts','staircases','escapeTunnels','waterChannels','entrances']
    WHEN 'tarikat_mabedi' THEN ARRAY['bounds','rooms','passages','secretEntrances','ritualHall','altar','idol','initiation','cells','archive','guardPosts','braziers','runes','escapeRoutes','entrances']
    ELSE NULL
  END;

  IF p_scene->>'schemaVersion' IS DISTINCT FROM '1'
     OR coalesce(p_scene->>'generatorVersion','') !~ '^[0-9]+\.[0-9]+\.[0-9]+$'
     OR v_scene_type IS NULL
     OR v_scene_type NOT IN ('orman','magara','han','zindan','koy','mahalle','pazar','tapinak','demirci','mezarlik','liman','kale','maden','kanalizasyon','buyucu_kulesi','bataklik','col','tundra','harabe','gemi','malikane','kale_alti_zindan','tarikat_mabedi')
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
      OR EXISTS (
        SELECT 1 FROM jsonb_object_keys(
          CASE WHEN jsonb_typeof(entity.value)='object' THEN entity.value ELSE '{}'::jsonb END
        ) AS field(key)
        WHERE field.key NOT IN ('id','kind','name','x','y','actorId','avatar','type','assetId','assetVersion','rotation','variant','state','parentId','surfaceId')
      )
      OR (entity.value ? 'name' AND (jsonb_typeof(entity.value->'name') IS DISTINCT FROM 'string' OR char_length(entity.value->>'name')>60))
      OR (entity.value ? 'actorId' AND (
           jsonb_typeof(entity.value->'actorId') IS DISTINCT FROM 'string'
           OR char_length(entity.value->>'actorId') NOT BETWEEN 1 AND 84
           OR translate(lower(entity.value->>'actorId'),'abcdefghijklmnopqrstuvwxyz0123456789_:-','') <> ''
           OR entity.value->>'kind'='object'))
      OR (entity.value ? 'type' AND (
           entity.value->>'kind' IS DISTINCT FROM 'object'
           OR entity.value->>'type' NOT IN ('chest','table','door','tree','rock','pillar','stairs','altar','fireplace','barrel')))
      OR (entity.value ? 'avatar' AND (
           jsonb_typeof(entity.value->'avatar') IS DISTINCT FROM 'string'
           OR char_length(entity.value->>'avatar') > 200100
           OR coalesce(entity.value->>'avatar','') !~ ('^data:image/(png|jpeg|webp);base64,[A-Za-z0-9+/=]+' || chr(36))
      ))
      OR coalesce(entity.value->>'kind','') NOT IN ('pc','ally','neutral','enemy','object')
      OR jsonb_typeof(entity.value->'x') IS DISTINCT FROM 'number'
      OR jsonb_typeof(entity.value->'y') IS DISTINCT FROM 'number'
      OR (entity.value ? 'assetId' AND (
           EXISTS (SELECT 1 FROM jsonb_object_keys(entity.value) AS field(key)
                    WHERE field.key NOT IN ('id','kind','name','x','y','assetId','assetVersion','rotation','variant','state','parentId','surfaceId'))
           OR entity.value->>'kind' IS DISTINCT FROM 'object'
           OR char_length(coalesce(entity.value->>'assetVersion','')) NOT BETWEEN 1 AND 32
           OR translate(coalesce(entity.value->>'assetVersion',''),'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-','') <> ''
           OR jsonb_typeof(entity.value->'rotation') NOT IN ('number','null')
           OR jsonb_typeof(entity.value->'state') NOT IN ('object','null')
           OR (entity.value ? 'variant' AND (char_length(coalesce(entity.value->>'variant','')) NOT BETWEEN 1 AND 96
                OR translate(coalesce(entity.value->>'variant',''),'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-','') <> ''))
           OR entity.value ? 'file'
           OR entity.value ? 'assetData'
           OR entity.value ? 'assetBase64'
           OR entity.value ? 'imageData'
           OR entity.value ? 'imageBase64'
           OR (entity.value ? 'avatar' AND coalesce(entity.value->>'avatar','') LIKE 'data:image/%')
      ))
      OR (entity.value ? 'assetVersion' AND NOT (entity.value ? 'assetId'))
      OR (entity.value ? 'parentId' AND (char_length(coalesce(entity.value->>'parentId','')) NOT BETWEEN 1 AND 64
           OR translate(coalesce(entity.value->>'parentId',''),'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-','') <> ''))
      OR (entity.value ? 'surfaceId' AND (char_length(coalesce(entity.value->>'surfaceId','')) NOT BETWEEN 1 AND 64
           OR translate(coalesce(entity.value->>'surfaceId',''),'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-','') <> ''))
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
       OR (
         asset.asset_json ? 'allowedRotations'
         AND NOT (asset.asset_json->'allowedRotations' @> jsonb_build_array(mod(mod(coalesce((entity.value->>'rotation')::numeric,(asset.asset_json->>'defaultRotation')::numeric),360)+360,360)))
       )
       OR (
         (entity.value->'state') ? 'assetState'
         AND NOT (coalesce(asset.asset_json->'stateOptions','[]'::jsonb) @> jsonb_build_array(entity.value->'state'->'assetState'))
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
$function$
;

COMMIT;
