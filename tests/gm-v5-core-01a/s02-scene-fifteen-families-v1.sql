-- Acceptance for the all 23 GM Scene Engine 1.5.0 families.
-- Run after 20261229180000_s02_scene_twenty_three_families_v1.sql and the canonical S-02 fixture.
DO $scene_twenty_three_families$
DECLARE
  v_types text[] := ARRAY['orman','magara','han','zindan','koy','mahalle','pazar','tapinak','demirci','mezarlik','liman','kale','maden','kanalizasyon','buyucu_kulesi','bataklik','col','tundra','harabe','gemi','malikane','kale_alti_zindan','tarikat_mabedi'];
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
    RAISE EXCEPTION 'S02_SCENE_23_FAMILY_RPC_SURFACE_MISSING';
  END IF;

  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub','71000000-0000-4000-8000-000000000001',true);

  v_read := public.s02_scene_read_v1('GME2E16','fixture-invite-16');
  IF v_read->>'status' <> 'ok' THEN
    RAISE EXCEPTION 'S02_SCENE_23_FAMILY_BASELINE_READ_FAILED: %',v_read;
  END IF;
  v_revision := coalesce((v_read->>'revision')::bigint,0);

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
    END;

    SELECT jsonb_object_agg(k,'[]'::jsonb) INTO v_geometry
      FROM unnest(v_keys) AS key_list(k);

    IF (SELECT count(*) FROM jsonb_object_keys(v_geometry)) <> cardinality(v_keys) THEN
      RAISE EXCEPTION 'S02_SCENE_23_FAMILY_GEOMETRY_KEYS_INCOMPLETE (%): %',v_type,v_geometry;
    END IF;

    v_scene := jsonb_build_object(
      'schemaVersion',1,
      'generatorVersion','1.5.0',
      'type',v_type,
      'seed','SCENE-23-'||v_type,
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
      RAISE EXCEPTION 'S02_SCENE_23_FAMILY_SAVE_FAILED (%): %',v_type,v_result;
    END IF;
    v_revision := (v_result->>'revision')::bigint;

    v_read := public.s02_scene_read_v1('GME2E16','fixture-invite-16');
    IF v_read->>'status' <> 'ok'
       OR v_read->'scene'->>'type' IS DISTINCT FROM v_type
       OR v_read->'scene'->>'generatorVersion' IS DISTINCT FROM '1.5.0'
       OR v_read->>'revision' IS DISTINCT FROM v_revision::text THEN
      RAISE EXCEPTION 'S02_SCENE_23_FAMILY_ROUNDTRIP_FAILED (%): %',v_type,v_read;
    END IF;
  END LOOP;

  RAISE NOTICE 'S-02 accepts and round-trips all 23 scene families at generator 1.5.0.';
END;
$scene_twenty_three_families$;
