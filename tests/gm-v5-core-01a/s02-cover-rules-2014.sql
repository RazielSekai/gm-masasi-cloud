-- D&D 5e 2014: GM-authored cover segments and server-owned attack/save modifiers.
-- Runs after the mixed S-02/V5 fixture and rolls all test state back.
BEGIN;

DO $cover_contract$
DECLARE
  v_room uuid:='16000000-0000-4000-8000-000000000001';
  v_pc_one uuid:='16400000-0000-4000-8000-000000000001';
  v_pc_two uuid:='16400000-0000-4000-8000-000000000002';
  v_gm_user uuid:='71000000-0000-4000-8000-000000000001';
  v_player_two uuid:='71000000-0000-4000-8000-000000000003';
  v_encounter gm_combat.encounters%ROWTYPE;
  v_scene jsonb;
  v_saved jsonb;
  v_cover jsonb;
  v_bad jsonb;
  v_scene_revision bigint;
  v_msg text;
  v_weapon_def text;
  v_spell_def text;
  v_save_def text;
BEGIN
  IF to_regprocedure('gm_scene.validate_cover_segments_2014(jsonb)') IS NULL
     OR to_regprocedure('gm_scene.cover_between_actors_2014(uuid,uuid,text,text)') IS NULL THEN
    RAISE EXCEPTION 'S02_COVER_SCHEMA_MISSING';
  END IF;
  IF has_function_privilege('anon','gm_scene.cover_between_actors_2014(uuid,uuid,text,text)','EXECUTE')
     OR has_function_privilege('authenticated','gm_scene.cover_between_actors_2014(uuid,uuid,text,text)','EXECUTE')
     OR has_function_privilege('service_role','gm_scene.cover_between_actors_2014(uuid,uuid,text,text)','EXECUTE')
     OR has_function_privilege('anon','gm_scene.validate_cover_segments_2014(jsonb)','EXECUTE')
     OR has_function_privilege('authenticated','gm_scene.validate_cover_segments_2014(jsonb)','EXECUTE')
     OR has_function_privilege('service_role','gm_scene.validate_cover_segments_2014(jsonb)','EXECUTE') THEN
    RAISE EXCEPTION 'S02_COVER_PRIVATE_HELPER_EXPOSED';
  END IF;

  v_weapon_def:=pg_get_functiondef('public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure);
  v_spell_def:=pg_get_functiondef('public.s02_roll_gm_spell_attack_v1(text,text,integer)'::regprocedure);
  v_save_def:=pg_get_functiondef('public.s02_roll_gm_spell_save_v1(text,text,integer)'::regprocedure);
  IF position('cover_between_actors_2014' IN v_weapon_def)=0
     OR position('cover_between_actors_2014' IN v_spell_def)=0
     OR position('cover_ac_bonus' IN v_weapon_def)=0
     OR position('cover_ac_bonus' IN v_spell_def)=0
     OR position('cover_between_actors_2014' IN v_save_def)=0
     OR position('siperden yarar sağlayamaz' IN lower(v_save_def))=0
     OR position('S02_SPELL_SAVE_TARGET_TOTAL_COVER' IN v_save_def)=0
     OR position('cover_between_actors_2014' IN pg_get_functiondef(
       'public.gm_v5_resolve_opportunity_attack_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,text)'::regprocedure
     ))=0
     OR position('total_cover' IN pg_get_functiondef(
       'public.gm_v5_resolve_opportunity_attack_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,text)'::regprocedure
     ))=0
     OR position('cover_ac_bonus' IN pg_get_functiondef(
       'public.gm_v5_resolve_opportunity_attack_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,text)'::regprocedure
     ))=0 THEN
    RAISE EXCEPTION 'S02_COVER_ROLL_OWNERS_NOT_BOUND';
  END IF;

  PERFORM gm_scene.validate_cover_segments_2014(jsonb_build_object(
    'width',40,'height',28,'geometry',jsonb_build_object('coverSegments',
      jsonb_build_array(jsonb_build_object(
        'x1',8,'y1',4,'x2',8,'y2',6,'level','three_quarters'
      ))
    )
  ));
  v_bad:=jsonb_build_object('width',40,'height',28,'geometry',jsonb_build_object(
    'coverSegments',jsonb_build_array(jsonb_build_object(
      'x1',41,'y1',4,'x2',41,'y2',6,'level','half'
    ))
  ));
  BEGIN
    PERFORM gm_scene.validate_cover_segments_2014(v_bad);
    RAISE EXCEPTION 'S02_COVER_OUT_OF_BOUNDS_ACCEPTED';
  EXCEPTION WHEN raise_exception THEN
    GET STACKED DIAGNOSTICS v_msg=MESSAGE_TEXT;
    IF v_msg<>'S02_COVER_SEGMENT_BOUNDS_INVALID' THEN RAISE; END IF;
  END;
  v_bad:=jsonb_build_object('width',40,'height',28,'geometry',jsonb_build_object(
    'coverSegments',jsonb_build_array(jsonb_build_object(
      'x1',8,'y1',4,'x2',8,'y2',6,'level','super_cover'
    ))
  ));
  BEGIN
    PERFORM gm_scene.validate_cover_segments_2014(v_bad);
    RAISE EXCEPTION 'S02_COVER_UNKNOWN_LEVEL_ACCEPTED';
  EXCEPTION WHEN raise_exception THEN
    GET STACKED DIAGNOSTICS v_msg=MESSAGE_TEXT;
    IF v_msg<>'S02_COVER_SEGMENT_INVALID' THEN RAISE; END IF;
  END;

  INSERT INTO auth.users(id) VALUES(v_gm_user),(v_player_two)
  ON CONFLICT(id) DO NOTHING;
  INSERT INTO gm_s02.bindings(room_id,member_id,user_id)
  VALUES(v_room,v_pc_one,v_gm_user),(v_room,v_pc_two,v_player_two)
  ON CONFLICT(member_id) DO UPDATE SET room_id=EXCLUDED.room_id,user_id=EXCLUDED.user_id;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND status='active';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_COVER_ACTIVE_ENCOUNTER_MISSING'; END IF;

  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=coalesce(sheet_snapshot,'{}'::jsonb)
       ||jsonb_build_object('class','Fighter','level',5,'speed',30,'size','Medium'),
         movement_speed_ft=30,hit_points=greatest(hit_points,10),
         conditions='[]'::jsonb,state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id
     AND actor_id IN (v_pc_one::text,v_pc_two::text);
  UPDATE gm_s02.bindings
     SET approved_sheet=coalesce(approved_sheet,'{}'::jsonb)
       ||jsonb_build_object('class','Fighter','level',5,'speed',30,'size','Medium'),
         revision=revision+1,approved_revision=revision+1
   WHERE room_id=v_room AND member_id IN (v_pc_one,v_pc_two);

  v_scene:=jsonb_build_object(
    'schemaVersion',1,'generatorVersion','1.0.0','type','han',
    'seed','COVER-2014','width',40,'height',28,
    'settings',jsonb_build_object('grid',true,'labels',true,'vignette',true),
    'geometry',jsonb_build_object(
      'building',jsonb_build_object(),'hall',jsonb_build_object(),'kitchen',jsonb_build_object(),
      'store',jsonb_build_object(),'walls','[]'::jsonb,'doors','[]'::jsonb,'windows','[]'::jsonb,
      'bar',jsonb_build_object(),'stools','[]'::jsonb,'fireplace',jsonb_build_object(),
      'oven',jsonb_build_object(),'tables','[]'::jsonb,'rugs','[]'::jsonb,
      'stairs','[]'::jsonb,'barrels','[]'::jsonb,
      'coverSegments',jsonb_build_array(jsonb_build_object(
        'x1',8,'y1',4,'x2',8,'y2',6,'level','three_quarters'
      ))
    ),
    'entities',jsonb_build_array(
      jsonb_build_object('id','cover-attacker','kind','pc','name','Attacker',
        'x',5,'y',5,'actorId',v_pc_one::text),
      jsonb_build_object('id','cover-target','kind','pc','name','Target',
        'x',10,'y',5,'actorId',v_pc_two::text)
    ),
    'meta',jsonb_build_object('nextId',3,'combatEncounterId',v_encounter.encounter_id::text)
  );

  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub',v_gm_user::text,true);
  SELECT coalesce(revision,0) INTO v_scene_revision
    FROM gm_scene.room_scenes WHERE room_id=v_room;
  v_saved:=public.s02_scene_save_v1(
    'GME2E16','fixture-invite-16','fixture-gm-16',
    '75300000-0000-4000-8000-000000000091',coalesce(v_scene_revision,0),v_scene
  );
  IF v_saved->>'status'<>'saved' THEN
    RAISE EXCEPTION 'S02_COVER_SCENE_SAVE_FAILED: %',v_saved;
  END IF;

  v_cover:=gm_scene.cover_between_actors_2014(
    v_room,v_encounter.encounter_id,v_pc_one::text,v_pc_two::text
  );
  IF v_cover->>'cover_level'<>'three_quarters'
     OR (v_cover->>'ac_bonus')::integer<>5
     OR (v_cover->>'dex_save_bonus')::integer<>5
     OR (v_cover->>'ray_count')::integer<>4
     OR (v_cover->>'blocked_lines')::integer<>4
     OR v_cover->>'cover_segment_level'<>'three_quarters' THEN
    RAISE EXCEPTION 'S02_COVER_THREE_QUARTERS_NOT_RESOLVED: %',v_cover;
  END IF;

  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(scene_json,'{geometry,coverSegments}',
       '[{"x1":8,"y1":4,"x2":8,"y2":6,"level":"half"}]'::jsonb,true)
   WHERE room_id=v_room;
  v_cover:=gm_scene.cover_between_actors_2014(
    v_room,v_encounter.encounter_id,v_pc_one::text,v_pc_two::text
  );
  IF v_cover->>'cover_level'<>'half'
     OR (v_cover->>'ac_bonus')::integer<>2
     OR (v_cover->>'dex_save_bonus')::integer<>2 THEN
    RAISE EXCEPTION 'S02_COVER_HALF_NOT_RESOLVED: %',v_cover;
  END IF;

  -- DMG corner rays: a line that blocks only one or two of the four target corners
  -- grants half cover even when its configured maximum is total cover.
  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(scene_json,'{geometry,coverSegments}',
       '[{"x1":7,"y1":4,"x2":7,"y2":5.75,"level":"total"}]'::jsonb,true)
   WHERE room_id=v_room;
  v_cover:=gm_scene.cover_between_actors_2014(
    v_room,v_encounter.encounter_id,v_pc_one::text,v_pc_two::text
  );
  IF v_cover->>'cover_level'<>'half'
     OR (v_cover->>'blocked_lines')::integer NOT IN (1,2)
     OR (v_cover->>'ray_count')::integer<>4
     OR v_cover->>'cover_segment_level'<>'total' THEN
    RAISE EXCEPTION 'S02_COVER_ONE_OR_TWO_CORNER_LINES_NOT_HALF: %',v_cover;
  END IF;

  -- The resolver checks every occupied target square; a Large target yields 4 x 4 candidate pairs.
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=jsonb_set(coalesce(sheet_snapshot,'{}'::jsonb),'{size}',to_jsonb('Large'::text),true),
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  v_cover:=gm_scene.cover_between_actors_2014(
    v_room,v_encounter.encounter_id,v_pc_one::text,v_pc_two::text
  );
  IF (v_cover->>'candidate_count')::integer<>16
     OR v_cover->>'target_square' IS NULL THEN
    RAISE EXCEPTION 'S02_COVER_LARGE_TARGET_SQUARE_SELECTION_FAILED: %',v_cover;
  END IF;
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=jsonb_set(coalesce(sheet_snapshot,'{}'::jsonb),'{size}',to_jsonb('Medium'::text),true),
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;

  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(scene_json,'{geometry,coverSegments}',
       '[{"x1":8,"y1":4,"x2":8,"y2":6,"level":"total"}]'::jsonb,true)
   WHERE room_id=v_room;
  v_cover:=gm_scene.cover_between_actors_2014(
    v_room,v_encounter.encounter_id,v_pc_one::text,v_pc_two::text
  );
  IF v_cover->>'cover_level'<>'total'
     OR (v_cover->>'ac_bonus')::integer<>0
     OR (v_cover->>'dex_save_bonus')::integer<>0 THEN
    RAISE EXCEPTION 'S02_COVER_TOTAL_NOT_RESOLVED: %',v_cover;
  END IF;

  -- Canonical D&D 5e 2014 Sacred Flame explicitly bypasses cover on its DEX save.
  IF NOT EXISTS (
    SELECT 1
      FROM gm_combat.spell_catalog_v1 spell,
           jsonb_array_elements(spell.effect_recipes) recipe(value)
     WHERE spell.spell_id='sacred_flame'
       AND recipe.value->>'effect_id'='sacred_flame_dexterity_save_radiant_damage'
       AND lower(coalesce(recipe.value #>> '{save,special_text}',''))
           LIKE '%siperden yarar sağlayamaz%'
  ) THEN
    RAISE EXCEPTION 'S02_COVER_SACRED_FLAME_EXCEPTION_MISSING_FROM_CATALOG';
  END IF;

  -- Legacy scenes with no cover metadata must preserve the prior combat path,
  -- even if their older scene payload has no cover-specific map dimensions.
  PERFORM gm_scene.validate_cover_segments_2014('{"geometry":{}}'::jsonb);
  UPDATE gm_scene.room_scenes
     SET scene_json=scene_json #- '{geometry,coverSegments}'
   WHERE room_id=v_room;
  v_cover:=gm_scene.cover_between_actors_2014(
    v_room,v_encounter.encounter_id,v_pc_one::text,v_pc_two::text
  );
  IF v_cover->>'cover_level'<>'none'
     OR coalesce((v_cover->>'ac_bonus')::integer,-1)<>0
     OR coalesce((v_cover->>'dex_save_bonus')::integer,-1)<>0 THEN
    RAISE EXCEPTION 'S02_COVER_LEGACY_SCENE_COMPATIBILITY_FAILED: %',v_cover;
  END IF;

  RAISE NOTICE 'PASS: GM scene save, bounds/level validation, 1/2 and 3/4 AC/Dex modifiers, total cover, server-only helpers and weapon/spell/save owner bindings.';
END;
$cover_contract$;

ROLLBACK;
