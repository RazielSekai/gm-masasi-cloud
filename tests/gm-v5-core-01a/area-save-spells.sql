DO $assert$
DECLARE
  v_s02 regprocedure := to_regprocedure(
    'public.s02_roll_gm_spell_area_save_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text,text,integer,integer)'
  );
  v_point_s02 regprocedure := to_regprocedure(
    'public.s02_roll_gm_spell_area_save_v2(uuid,uuid,uuid,uuid,bigint,bigint,bigint,bigint,uuid,text,integer,text,text[],uuid,text,integer,integer)'
  );
  v_point_scene_helper regprocedure := to_regprocedure(
    'gm_s02.scene_point_sphere_area_target_ids_2014(uuid,uuid,text,integer,integer,integer,integer,boolean)'
  );
  v_fireball_area regprocedure := to_regprocedure(
    'gm_scene.fireball_area_reachable_cells_2014(jsonb,integer,integer,integer)'
  );
  v_fireball_selector regprocedure := to_regprocedure(
    'gm_s02.scene_fireball_point_sphere_area_target_ids_2014(uuid,uuid,text,integer,integer,integer,integer,boolean)'
  );
  v_point_cover_helper regprocedure := to_regprocedure(
    'gm_scene.cover_from_point_2014(uuid,uuid,integer,integer,integer,text)'
  );
  v_area_path_helper regprocedure := to_regprocedure(
    'gm_scene.area_effect_path_clear_2014(jsonb,integer,integer,integer,integer)'
  );
  v_owner regprocedure := to_regprocedure(
    'public.gm_v5_cast_spell_area_save_owner_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,text[],uuid,jsonb)'
  );
  v_fireball_context regprocedure := to_regprocedure(
    'public.gm_v5_get_fireball_cast_context_v1(uuid,uuid,uuid)'
  );
  v_fireball_replay regprocedure := to_regprocedure(
    'public.gm_v5_get_fireball_cast_replay_v1(uuid,uuid,uuid)'
  );
  v_scene_helper regprocedure := to_regprocedure(
    'gm_s02.scene_self_area_target_ids_2014(uuid,uuid,text,integer,boolean)'
  );
  v_generic regprocedure := to_regprocedure(
    'public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb)'
  );
  v_s02_definition text;
  v_owner_definition text;
  v_generic_definition text;
  v_scene_helper_definition text;
  v_fireball_context_definition text;
  v_fireball_replay_definition text;
  v_cover_function regprocedure := to_regprocedure('gm_scene.cover_between_actors_2014(uuid,uuid,text,text)');
  v_flammable_selector regprocedure := to_regprocedure(
    'gm_s02.scene_self_cone_flammable_object_ids_2014(uuid,uuid,text,integer,text,integer,integer)'
  );
  v_object_footprint regprocedure := to_regprocedure(
    'gm_s02.object_footprint_cell_intersects_2014(double precision,double precision,double precision,double precision,double precision,double precision,double precision,integer,integer)'
  );
  v_scene_event_constraint text;
BEGIN
  IF v_s02 IS NULL THEN
    RAISE EXCEPTION 'AREA_SAVE_S02_RECEIPT_RPC_MISSING';
  END IF;
  IF v_point_s02 IS NULL OR v_point_scene_helper IS NULL OR v_point_cover_helper IS NULL OR v_area_path_helper IS NULL THEN
    RAISE EXCEPTION 'AREA_SAVE_POINT_ORIGIN_V2_OBJECTS_MISSING';
  END IF;
  IF v_fireball_area IS NULL OR v_fireball_selector IS NULL THEN
    RAISE EXCEPTION 'FIREBALL_CORNER_SPREAD_HELPERS_MISSING';
  END IF;
  IF v_owner IS NULL THEN
    RAISE EXCEPTION 'AREA_SAVE_ATOMIC_OWNER_RPC_MISSING';
  END IF;
  IF v_fireball_context IS NULL THEN
    RAISE EXCEPTION 'FIREBALL_CAST_CONTEXT_RPC_MISSING';
  END IF;
  IF v_fireball_replay IS NULL THEN
    RAISE EXCEPTION 'FIREBALL_CAST_REPLAY_RPC_MISSING';
  END IF;
  IF has_function_privilege('anon',v_fireball_context,'EXECUTE')
     OR has_function_privilege('authenticated',v_fireball_context,'EXECUTE')
     OR NOT has_function_privilege('service_role',v_fireball_context,'EXECUTE') THEN
    RAISE EXCEPTION 'FIREBALL_CAST_CONTEXT_RPC_ACL_INVALID';
  END IF;
  IF has_function_privilege('anon',v_fireball_replay,'EXECUTE')
     OR has_function_privilege('authenticated',v_fireball_replay,'EXECUTE')
     OR NOT has_function_privilege('service_role',v_fireball_replay,'EXECUTE') THEN
    RAISE EXCEPTION 'FIREBALL_CAST_REPLAY_RPC_ACL_INVALID';
  END IF;
  IF v_scene_helper IS NULL THEN
    RAISE EXCEPTION 'AREA_SAVE_SCENE_TARGET_HELPER_MISSING';
  END IF;
  IF v_cover_function IS NULL THEN
    RAISE EXCEPTION 'AREA_SAVE_COVER_HELPER_MISSING';
  END IF;
  IF v_generic IS NULL THEN
    RAISE EXCEPTION 'AREA_SAVE_GENERIC_CAST_OWNER_MISSING';
  END IF;
  IF v_flammable_selector IS NULL OR v_object_footprint IS NULL THEN
    RAISE EXCEPTION 'BURNING_HANDS_OBJECT_TARGET_HELPERS_MISSING';
  END IF;
  IF has_function_privilege('anon',v_flammable_selector,'EXECUTE')
     OR has_function_privilege('authenticated',v_flammable_selector,'EXECUTE')
     OR has_function_privilege('service_role',v_flammable_selector,'EXECUTE')
     OR has_function_privilege('anon',v_object_footprint,'EXECUTE')
     OR has_function_privilege('authenticated',v_object_footprint,'EXECUTE')
     OR has_function_privilege('service_role',v_object_footprint,'EXECUTE') THEN
    RAISE EXCEPTION 'BURNING_HANDS_OBJECT_HELPER_ACL_INVALID';
  END IF;

  IF has_function_privilege('anon',v_s02,'EXECUTE')
     OR has_function_privilege('authenticated',v_s02,'EXECUTE')
     OR NOT has_function_privilege('service_role',v_s02,'EXECUTE') THEN
    RAISE EXCEPTION 'AREA_SAVE_S02_RECEIPT_RPC_ACL_INVALID';
  END IF;
  IF has_function_privilege('anon',v_owner,'EXECUTE')
     OR has_function_privilege('authenticated',v_owner,'EXECUTE')
     OR NOT has_function_privilege('service_role',v_owner,'EXECUTE') THEN
    RAISE EXCEPTION 'AREA_SAVE_OWNER_RPC_ACL_INVALID';
  END IF;
  IF has_function_privilege('anon',v_scene_helper,'EXECUTE') OR has_function_privilege('authenticated',v_scene_helper,'EXECUTE') OR has_function_privilege('service_role',v_scene_helper,'EXECUTE') THEN
    RAISE EXCEPTION 'AREA_SAVE_SCENE_HELPER_ACL_INVALID';
  END IF;
  IF has_function_privilege('anon',v_point_scene_helper,'EXECUTE') OR has_function_privilege('authenticated',v_point_scene_helper,'EXECUTE') OR has_function_privilege('service_role',v_point_scene_helper,'EXECUTE')
     OR has_function_privilege('anon',v_point_cover_helper,'EXECUTE') OR has_function_privilege('authenticated',v_point_cover_helper,'EXECUTE') OR has_function_privilege('service_role',v_point_cover_helper,'EXECUTE')
     OR has_function_privilege('anon',v_area_path_helper,'EXECUTE') OR has_function_privilege('authenticated',v_area_path_helper,'EXECUTE') OR has_function_privilege('service_role',v_area_path_helper,'EXECUTE')
     OR has_function_privilege('anon',v_fireball_area,'EXECUTE') OR has_function_privilege('authenticated',v_fireball_area,'EXECUTE') OR has_function_privilege('service_role',v_fireball_area,'EXECUTE')
     OR has_function_privilege('anon',v_fireball_selector,'EXECUTE') OR has_function_privilege('authenticated',v_fireball_selector,'EXECUTE') OR has_function_privilege('service_role',v_fireball_selector,'EXECUTE') THEN
    RAISE EXCEPTION 'AREA_SAVE_POINT_HELPER_ACL_INVALID';
  END IF;
  IF has_function_privilege('anon',v_point_s02,'EXECUTE')
     OR has_function_privilege('authenticated',v_point_s02,'EXECUTE')
     OR NOT has_function_privilege('service_role',v_point_s02,'EXECUTE') THEN
    RAISE EXCEPTION 'AREA_SAVE_POINT_RPC_ACL_INVALID';
  END IF;
  IF has_function_privilege('anon',v_cover_function,'EXECUTE') OR has_function_privilege('authenticated',v_cover_function,'EXECUTE') OR has_function_privilege('service_role',v_cover_function,'EXECUTE') THEN
    RAISE EXCEPTION 'AREA_SAVE_COVER_HELPER_ACL_INVALID';
  END IF;
  IF has_function_privilege('anon',v_generic,'EXECUTE')
     OR has_function_privilege('authenticated',v_generic,'EXECUTE')
     OR NOT has_function_privilege('service_role',v_generic,'EXECUTE') THEN
    RAISE EXCEPTION 'AREA_SAVE_GENERIC_CAST_RPC_ACL_INVALID';
  END IF;

  SELECT pg_get_functiondef(v_s02) INTO v_s02_definition;
  IF pg_get_functiondef(v_point_s02) NOT ILIKE '%scene_point_sphere_area_target_ids_2014%'
     OR pg_get_functiondef(v_point_s02) NOT ILIKE '%cover_from_point_2014%'
     OR pg_get_functiondef(v_point_s02) NOT ILIKE '%area_origin%'
     OR pg_get_functiondef(v_point_scene_helper) NOT ILIKE '%S02_SCENE_POINT_AREA_ORIGIN_NOT_REACHABLE%'
     OR pg_get_functiondef(v_point_scene_helper) NOT ILIKE '%total_cover_blocks_point_area%'
     OR pg_get_functiondef(v_fireball_area) NOT ILIKE '%fireball_corner_spread_grid_flood_fill%'
     OR pg_get_functiondef(v_fireball_selector) NOT ILIKE '%fireball_area_reachable_cells_2014%'
     OR pg_get_functiondef(v_fireball_selector) NOT ILIKE '%fireball_corner_spread_grid_flood_fill%' THEN
    RAISE EXCEPTION 'AREA_SAVE_POINT_ORIGIN_V2_CONTRACT_MISSING';
  END IF;
  SELECT pg_get_functiondef(v_owner) INTO v_owner_definition;
  SELECT pg_get_functiondef(v_generic) INTO v_generic_definition;
  SELECT pg_get_functiondef(v_scene_helper) INTO v_scene_helper_definition;
  SELECT pg_get_functiondef(v_fireball_context) INTO v_fireball_context_definition;
  SELECT pg_get_functiondef(v_fireball_replay) INTO v_fireball_replay_definition;
  SELECT pg_get_constraintdef(oid) INTO v_scene_event_constraint
    FROM pg_constraint
   WHERE conrelid='gm_scene.scene_revision_events'::regclass
     AND conname='scene_revision_events_event_kind_check';
  IF v_scene_event_constraint NOT ILIKE '%scene.saved%'
     OR v_scene_event_constraint NOT ILIKE '%scene.spell_ignition%' THEN
    RAISE EXCEPTION 'BURNING_HANDS_SCENE_EVENT_CONSTRAINT_MISSING';
  END IF;

  IF v_s02_definition NOT ILIKE '%SECURITY DEFINER%'
     OR v_s02_definition NOT ILIKE '%scope%'
     OR v_s02_definition NOT ILIKE '%saving_throw%'
     OR v_s02_definition NOT ILIKE '%target_actor_ids%'
     OR v_s02_definition NOT ILIKE '%scene_revision%'
     OR v_s02_definition NOT ILIKE '%S02_SPELL_AREA_TARGET_SET_NOT_SCENE_DERIVED%'
     OR v_s02_definition NOT ILIKE '%S02_SPELL_AREA_NPC_SAVE_BONUS_REQUIRED%'
     OR v_s02_definition NOT ILIKE '%cover_between_actors_2014%'
     OR v_s02_definition NOT ILIKE '%cover_dex_save_bonus%'
     OR v_s02_definition NOT ILIKE '%p_area_direction%'
     OR v_s02_definition NOT ILIKE '%scene_self_cone_flammable_object_ids_2014%'
     OR v_s02_definition NOT ILIKE '%object_entity_ids%' THEN
    RAISE EXCEPTION 'AREA_SAVE_S02_TYPED_TARGET_RECEIPT_CONTRACT_MISSING';
  END IF;
  IF v_owner_definition NOT ILIKE '%SECURITY DEFINER%'
     OR v_owner_definition NOT ILIKE '%spell_cast_applied_at%'
     OR v_owner_definition NOT ILIKE '%spell_cast_operation_id%'
     OR v_owner_definition NOT ILIKE '%spell_cast_apply_result%'
     OR v_owner_definition NOT ILIKE '%SPELL_AREA_SHARED_DAMAGE_RECEIPT_INVALID%'
     OR v_owner_definition NOT ILIKE '%SPELL_AREA_TARGET_SAVE_RECEIPT_INVALID%'
     OR v_owner_definition NOT ILIKE '%target_actor_ids%'
     OR v_owner_definition NOT ILIKE '%scene_self_cone_flammable_object_ids_2014%'
     OR v_owner_definition NOT ILIKE '%scene_point_sphere_flammable_object_ids_2014%'
     OR v_owner_definition NOT ILIKE '%fireball_corner_spread_grid_flood_fill%'
     OR v_owner_definition NOT ILIKE '%scene.spell_ignition%'
     OR v_owner_definition NOT ILIKE '%ignitedBy%' THEN
    RAISE EXCEPTION 'AREA_SAVE_ATOMIC_OWNER_VALIDATION_MISSING';
  END IF;
  IF v_scene_helper_definition NOT ILIKE '%gm_scene.room_scenes%' OR v_scene_helper_definition NOT ILIKE '%scene_grid_distance_internal_2014%' OR v_scene_helper_definition NOT ILIKE '%movement_cell_open_2014%' OR v_scene_helper_definition NOT ILIKE '%line_of_sight_clear_2014%' OR v_scene_helper_definition NOT ILIKE '%S02_SCENE_AREA_ROSTER_NOT_EXACT%' OR v_scene_helper_definition NOT ILIKE '%S02_SCENE_AREA_LINE_OF_EFFECT_UNSUPPORTED%'
     OR v_scene_helper_definition NOT ILIKE '%cover_between_actors_2014%' THEN
    RAISE EXCEPTION 'AREA_SAVE_SCENE_TARGET_DERIVATION_MISSING';
  END IF;
  IF v_owner_definition NOT ILIKE '%gm_scene.room_scenes%' OR v_owner_definition NOT ILIKE '%SPELL_AREA_SAVE_SCENE_REVISION_CHANGED%' THEN
    RAISE EXCEPTION 'AREA_SAVE_OWNER_SCENE_REVISION_GUARD_MISSING';
  END IF;
  IF v_fireball_context_definition NOT ILIKE '%gm_combat.turn_economy%'
     OR v_fireball_context_definition NOT ILIKE '%gm_s02.bindings%'
     OR v_fireball_context_definition NOT ILIKE '%approved_revision%'
     OR v_fireball_context_definition NOT ILIKE '%gm_scene.room_scenes%'
     OR v_fireball_context_definition NOT ILIKE '%leveled_spell_cast%'
     OR v_fireball_context_definition NOT ILIKE '%FIREBALL_CAST_CONTEXT_CASTER_NOT_APPROVED%'
     OR v_fireball_context_definition ILIKE '%FOR SHARE%' THEN
    RAISE EXCEPTION 'FIREBALL_CAST_CONTEXT_SCOPE_OR_TURN_GUARD_MISSING';
  END IF;
  IF v_fireball_replay_definition NOT ILIKE '%spell_cast_applied_at%'
     OR v_fireball_replay_definition NOT ILIKE '%spell_cast_operation_id%'
     OR v_fireball_replay_definition NOT ILIKE '%spell_cast_request_digest%'
     OR v_fireball_replay_definition NOT ILIKE '%spell_cast_apply_result%'
     OR v_fireball_replay_definition NOT ILIKE '%FIREBALL_REPLAY_RECEIPT_BINDING_MISMATCH%' THEN
    RAISE EXCEPTION 'FIREBALL_CAST_REPLAY_IDEMPOTENCY_GUARD_MISSING';
  END IF;
  IF v_generic_definition NOT ILIKE '%gm_combat.save_receipt_validated%'
     OR v_generic_definition NOT ILIKE '%all_eligible_creatures%'
     OR v_generic_definition NOT ILIKE '%v_seen_effect_targets%'
     OR v_generic_definition NOT ILIKE '%BURNING_HANDS_EFFECT_BUNDLE_INVALID%'
     OR v_generic_definition NOT ILIKE '%FIREBALL_EFFECT_BUNDLE_INVALID%'
     OR v_generic_definition NOT ILIKE '%fireball_ignite_unattended_flammable_objects%'
     OR v_generic_definition NOT ILIKE '%p_spell_id=''fireball'' AND v_recipe->>''kind''=''damage'' AND jsonb_array_length(p_effects)=0%'
     OR v_generic_definition NOT ILIKE '%object_ignition%' THEN
    RAISE EXCEPTION 'AREA_SAVE_GENERIC_CAST_BATCH_GUARD_MISSING';
  END IF;
END;
$assert$;

SELECT 'AREA_SAVE_RPC_ACL_AND_BATCH_CONTRACT_OK' AS result;


-- Behavioural acceptance against the active encounter and authoritative scene tokens.
-- This runs after npc-roster, NPC initiative, combat-state and scene geometry migrations.
BEGIN;
DO $area_scene_geometry$
DECLARE
  v_room uuid:='16000000-0000-4000-8000-000000000001';
  v_gm_user uuid:='71000000-0000-4000-8000-000000000001';
  v_encounter uuid;
  v_world_id uuid;
  v_campaign_id uuid;
  v_pc_caster text;
  v_pc_near text;
  v_npc_wall text;
  v_npc_clear text;
  v_scene jsonb;
  v_result jsonb;
  v_actual text[];
  v_expected text[];
  v_injected_rejected boolean:=false;
  v_trigger_error text;
  v_scene_revision bigint;
  v_cover jsonb;
  v_object_ids text[];
  v_fireball_result jsonb;
  v_fireball_area_debug jsonb;
  v_fireball_scene_debug jsonb;
  v_fireball_selector_definition text;
  v_fireball_objects jsonb;
  v_fireball_context jsonb;
  v_fireball_replay jsonb;
  v_updated integer;
BEGIN
  SELECT encounter_id,world_id,campaign_id
    INTO v_encounter,v_world_id,v_campaign_id
    FROM gm_combat.encounters
   WHERE room_id=v_room AND status='active'
   ORDER BY created_at DESC LIMIT 1;
  IF v_encounter IS NULL THEN
    RAISE EXCEPTION 'AREA_SAVE_SCENE_ACTIVE_ENCOUNTER_MISSING';
  END IF;

  SELECT min(actor_id) FILTER (WHERE actor_type='player'),
         max(actor_id) FILTER (WHERE actor_type='player'),
         min(actor_id) FILTER (WHERE actor_type='npc'),
         max(actor_id) FILTER (WHERE actor_type='npc')
    INTO v_pc_caster,v_pc_near,v_npc_wall,v_npc_clear
    FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter;
  IF v_pc_caster IS NULL OR v_pc_near IS NULL OR v_npc_wall IS NULL OR v_npc_clear IS NULL
     OR v_pc_caster=v_pc_near OR v_npc_wall=v_npc_clear
     OR (SELECT count(*) FROM gm_combat.combatant_states
          WHERE room_id=v_room AND encounter_id=v_encounter
            AND actor_type IN ('player','npc'))<>4 THEN
    RAISE EXCEPTION 'AREA_SAVE_SCENE_FIXTURE_ROSTER_INVALID';
  END IF;

  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=coalesce(sheet_snapshot,'{}'::jsonb)||jsonb_build_object('size','Medium')
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_type='player';
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=coalesce(sheet_snapshot,'{}'::jsonb)
       ||jsonb_build_object('statBlock',
          coalesce(sheet_snapshot->'statBlock','{}'::jsonb)||jsonb_build_object('size','Medium'))
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_type='npc';

  v_scene:=jsonb_build_object(
    'schemaVersion',1,
    'generatorVersion','1.5.0',
    'type','han',
    'seed','AREA-SAVE-LOS-ACCEPTANCE',
    'width',40,
    'height',28,
    'settings',jsonb_build_object('grid',true,'labels',true,'vignette',true),
    'geometry',jsonb_build_object(
      'walls',jsonb_build_array(jsonb_build_array(3,0,3,6)),
      'coverSegments',jsonb_build_array(jsonb_build_object('x1',2,'y1',3.5,'x2',3,'y2',3.5,'level','half')),
      'movementTerrain',jsonb_build_object('blockedCells','[]'::jsonb,'difficultCells','[]'::jsonb),
      'bar',jsonb_build_object(),
      'fireplace',jsonb_build_object(),
      'oven',jsonb_build_object(),
      'stairs',jsonb_build_object(),
      'stools','[]'::jsonb,
      'barrels','[]'::jsonb,
      'tables','[]'::jsonb
    ),
    'entities',jsonb_build_array(
      jsonb_build_object('id','area-caster','kind','pc','name','Area Caster','x',2,'y',2,'actorId',v_pc_caster),
      jsonb_build_object('id','near-player','kind','pc','name','Near Player','x',1,'y',2,'actorId',v_pc_near),
      jsonb_build_object('id','wall-hidden-npc','kind','enemy','name','Wall Hidden','x',3,'y',2,'actorId',v_npc_wall),
      jsonb_build_object('id','visible-npc','kind','enemy','name','Visible NPC','x',2,'y',4,'actorId',v_npc_clear)
    ),
    'meta',jsonb_build_object('combatEncounterId',v_encounter::text,'nextId',5)
  );

  INSERT INTO gm_scene.room_scenes(room_id,revision,scene_json,scene_digest,updated_by)
  VALUES(v_room,9,v_scene,repeat('a',64),v_gm_user)
  ON CONFLICT(room_id) DO UPDATE
    SET revision=EXCLUDED.revision,scene_json=EXCLUDED.scene_json,
        scene_digest=EXCLUDED.scene_digest,updated_by=EXCLUDED.updated_by,updated_at=clock_timestamp();

  SELECT pg_get_functiondef(
    'gm_s02.scene_fireball_point_sphere_area_target_ids_2014(uuid,uuid,text,integer,integer,integer,integer,boolean)'::regprocedure
  ) INTO v_fireball_selector_definition;
  IF v_fireball_selector_definition NOT ILIKE '%reachable_cell.value=jsonb_build_array(v_to_x,v_to_y)%'
     OR v_fireball_selector_definition ILIKE '%area_effect_path_clear_2014(v_scene.scene_json,p_origin_x,p_origin_y,v_to_x,v_to_y)%' THEN
    RAISE EXCEPTION 'FIREBALL_SELECTOR_CELL_FILTER_NOT_INSTALLED: %',v_fireball_selector_definition;
  END IF;

  -- Simulate the active player turn, not an NPC turn, while keeping the approved
  -- character binding and all server-side revisions intact.
  UPDATE gm_combat.turn_economy
     SET actor_id=v_pc_caster,
         action_used=false,
         bonus_action_used=false,
         action_spell_cast=false,
         leveled_spell_cast=false,
         revision=revision+1,
         updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter;
  GET DIAGNOSTICS v_updated=ROW_COUNT;
  IF v_updated<>1 THEN
    RAISE EXCEPTION 'FIREBALL_CAST_CONTEXT_TURN_FIXTURE_MISSING: %',v_updated;
  END IF;

  v_fireball_context:=public.gm_v5_get_fireball_cast_context_v1(v_room,v_world_id,v_campaign_id);
  IF v_fireball_context->>'status'<>'ready'
     OR v_fireball_context->>'encounter_id'<>v_encounter::text
     OR v_fireball_context->>'active_actor_id'<>v_pc_caster
     OR v_fireball_context->>'caster_member_id'<>v_pc_caster
     OR coalesce((v_fireball_context->>'character_revision')::bigint,0)<1
     OR coalesce((v_fireball_context->>'turn_revision')::bigint,0)<1
     OR coalesce((v_fireball_context->>'scene_revision')::bigint,0)<>(
       SELECT revision FROM gm_scene.room_scenes WHERE room_id=v_room
     )
     OR v_fireball_context->>'scene_width'<>'40'
     OR v_fireball_context->>'scene_height'<>'28'
     OR v_fireball_context->>'leveled_spell_cast'<>'false' THEN
    RAISE EXCEPTION 'FIREBALL_CAST_CONTEXT_PLAYER_TURN_OR_SCENE_INVALID: %',v_fireball_context;
  END IF;

  -- An unseen S-02 receipt is a clean first-attempt signal; a committed one is replayed.
  v_fireball_replay:=public.gm_v5_get_fireball_cast_replay_v1(
    v_room,'b1000000-0000-4000-8000-000000000099'::uuid,
    'b2000000-0000-4000-8000-000000000099'::uuid
  );
  IF v_fireball_replay->>'status'<>'not_found'
     OR v_fireball_replay->>'error_code'<>'FIREBALL_REPLAY_RECEIPT_NOT_FOUND' THEN
    RAISE EXCEPTION 'FIREBALL_FIRST_ATTEMPT_REPLAY_LOOKUP_INVALID: %',v_fireball_replay;
  END IF;

  -- NPC turns and mismatched world/campaign scope cannot obtain a cast context.
  UPDATE gm_combat.turn_economy
     SET actor_id=v_npc_wall,revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter;
  v_fireball_context:=public.gm_v5_get_fireball_cast_context_v1(v_room,v_world_id,v_campaign_id);
  IF v_fireball_context->>'status'<>'rejected'
     OR v_fireball_context->>'error_code'<>'FIREBALL_CAST_CONTEXT_ACTIVE_ACTOR_NOT_BOUND_PLAYER' THEN
    RAISE EXCEPTION 'FIREBALL_NPC_ACTIVE_TURN_WAS_ACCEPTED: %',v_fireball_context;
  END IF;

  UPDATE gm_combat.turn_economy
     SET actor_id=v_pc_caster,revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter;
  v_fireball_context:=public.gm_v5_get_fireball_cast_context_v1(v_room,gen_random_uuid(),v_campaign_id);
  IF v_fireball_context->>'status'<>'not_found'
     OR v_fireball_context->>'error_code'<>'FIREBALL_CAST_CONTEXT_NO_ACTIVE_ENCOUNTER' THEN
    RAISE EXCEPTION 'FIREBALL_CONTEXT_WRONG_WORLD_SCOPE_WAS_ACCEPTED: %',v_fireball_context;
  END IF;

  IF gm_scene.line_of_sight_clear_2014(v_scene,2,2,3,2) THEN
    RAISE EXCEPTION 'AREA_SAVE_WALL_DID_NOT_BLOCK_LINE_OF_EFFECT';
  END IF;
  IF NOT gm_scene.line_of_sight_clear_2014(v_scene,2,2,2,3) THEN
    RAISE EXCEPTION 'AREA_SAVE_CLEAR_LINE_OF_EFFECT_WAS_BLOCKED';
  END IF;

  -- Point-centred 15-foot sphere: the near PC and visible NPC are in the area;
  -- the NPC beyond the opaque wall is not. The caster is included by recipe choice.
  v_result:=gm_s02.scene_point_sphere_area_target_ids_2014(
    v_room,v_encounter,v_pc_caster,2,4,3,5,false
  );
  IF v_result->>'status'<>'ready'
     OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements_text(v_result->'target_actor_ids') x(value) WHERE value=v_pc_caster)
     OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements_text(v_result->'target_actor_ids') x(value) WHERE value=v_pc_near)
     OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements_text(v_result->'target_actor_ids') x(value) WHERE value=v_npc_clear)
     OR EXISTS (SELECT 1 FROM jsonb_array_elements_text(v_result->'target_actor_ids') x(value) WHERE value=v_npc_wall)
     OR v_result #>> '{area_origin,x}'<>'2'
     OR v_result #>> '{area_origin,y}'<>'4'
     OR v_result #>> '{area_origin,radius_cells}'<>'3' THEN
    RAISE EXCEPTION 'AREA_SAVE_POINT_SPHERE_TARGET_ORIGIN_OR_WALL_INVALID: %',v_result;
  END IF;

  -- Fireball's 2014 corner-spread exception includes a creature behind a short wall
  -- when an open route exists around its endpoint; ordinary spheres do not.
  v_fireball_result:=gm_s02.scene_fireball_point_sphere_area_target_ids_2014(
    v_room,v_encounter,v_pc_caster,2,4,4,30,false
  );
  IF v_fireball_result->>'status'<>'ready'
     OR v_fireball_result->>'area_shape'<>'sphere'
     OR v_fireball_result->>'area_propagation'<>'fireball_corner_spread_grid_flood_fill'
     OR NOT (v_fireball_result->'target_actor_ids' ? v_npc_wall)
     OR NOT (v_fireball_result->'target_actor_ids' ? v_npc_clear) THEN
    RAISE EXCEPTION 'FIREBALL_SHORT_WALL_CORNER_SPREAD_TARGET_MISSED: %',v_fireball_result;
  END IF;
  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(scene_json,'{geometry,walls}',
       jsonb_build_array(jsonb_build_array(3,0,3,28)),true),
       revision=revision+1,scene_digest=repeat('9',64)
   WHERE room_id=v_room;
  SELECT scene_json INTO v_fireball_scene_debug FROM gm_scene.room_scenes WHERE room_id=v_room;
  IF gm_scene.fireball_cell_edge_clear_2014(v_fireball_scene_debug,2,4,3,4)
     OR gm_scene.fireball_cell_edge_clear_2014(v_fireball_scene_debug,2,2,3,2) THEN
    RAISE EXCEPTION 'FIREBALL_DEBUG_SEALED_EDGE_WAS_CLEAR: walls=%',v_fireball_scene_debug #> '{geometry,walls}';
  END IF;
  v_fireball_area_debug:=gm_scene.fireball_area_reachable_cells_2014(v_fireball_scene_debug,2,4,4);
  IF v_fireball_area_debug->>'status'<>'ready'
     OR EXISTS (SELECT 1 FROM jsonb_array_elements(v_fireball_area_debug->'cells') AS c(value)
                 WHERE c.value=jsonb_build_array(3,4))
     OR EXISTS (SELECT 1 FROM jsonb_array_elements(v_fireball_area_debug->'cells') AS c(value)
                 WHERE c.value=jsonb_build_array(3,2)) THEN
    RAISE EXCEPTION 'FIREBALL_DEBUG_SEALED_FLOODFILL_INCORRECT: %',v_fireball_area_debug;
  END IF;
  v_fireball_result:=gm_s02.scene_fireball_point_sphere_area_target_ids_2014(
    v_room,v_encounter,v_pc_caster,2,4,4,30,false
  );
  IF v_fireball_result->>'status'<>'ready'
     OR v_fireball_result->'target_actor_ids' ? v_npc_wall THEN
    RAISE EXCEPTION 'FIREBALL_SEALED_WALL_DID_NOT_BLOCK_SPREAD: %',v_fireball_result;
  END IF;
  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(scene_json,'{geometry,walls}',
       jsonb_build_array(jsonb_build_array(3,0,3,6)),true),
       revision=revision+1,scene_digest=repeat('a',64)
   WHERE room_id=v_room;
  v_cover:=gm_scene.cover_from_point_2014(v_room,v_encounter,2,4,3,v_npc_clear);
  IF v_cover->>'status'<>'ok' OR (v_cover->>'ray_count')::integer<>4
     OR (v_cover->>'candidate_count')::integer<1 THEN
    RAISE EXCEPTION 'AREA_SAVE_POINT_COVER_RAYS_INVALID: %',v_cover;
  END IF;
  v_result:=gm_s02.scene_point_sphere_area_target_ids_2014(
    v_room,v_encounter,v_pc_caster,4,2,2,5,false
  );
  IF v_result->>'status'<>'rejected'
     OR v_result->>'error_code'<>'S02_SCENE_POINT_AREA_ORIGIN_NOT_REACHABLE' THEN
    RAISE EXCEPTION 'AREA_SAVE_POINT_ORIGIN_BEHIND_WALL_NOT_REJECTED: %',v_result;
  END IF;
  v_cover:=gm_scene.cover_between_actors_2014(v_room,v_encounter,v_pc_caster,v_npc_clear);
  IF v_cover->>'status'<>'ok' OR v_cover->>'cover_level'<>'half'
     OR (v_cover->>'dex_save_bonus')::integer<>2 THEN
    RAISE EXCEPTION 'AREA_SAVE_HALF_COVER_DEX_BONUS_INVALID: %',v_cover;
  END IF;
  v_cover:=gm_scene.cover_between_actors_2014(v_room,v_encounter,v_pc_caster,v_pc_near);
  IF v_cover->>'status'<>'ok' OR v_cover->>'cover_level'<>'none'
     OR (v_cover->>'dex_save_bonus')::integer<>0 THEN
    RAISE EXCEPTION 'AREA_SAVE_COVER_UNRELATED_RAY_INVALID: %',v_cover;
  END IF;

  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(scene_json,'{geometry,coverSegments,0,level}',to_jsonb('three_quarters'::text),true),
         revision=revision+1,scene_digest=repeat('f',64)
   WHERE room_id=v_room;
  v_cover:=gm_scene.cover_between_actors_2014(v_room,v_encounter,v_pc_caster,v_npc_clear);
  IF v_cover->>'status'<>'ok' OR v_cover->>'cover_level'<>'three_quarters'
     OR (v_cover->>'dex_save_bonus')::integer<>5 THEN
    RAISE EXCEPTION 'AREA_SAVE_THREE_QUARTERS_COVER_DEX_BONUS_INVALID: %',v_cover;
  END IF;

  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(scene_json,'{geometry,coverSegments,0,level}',to_jsonb('total'::text),true),
         revision=revision+1,scene_digest=repeat('f',64)
   WHERE room_id=v_room;
  v_cover:=gm_scene.cover_between_actors_2014(v_room,v_encounter,v_pc_caster,v_npc_clear);
  IF v_cover->>'status'<>'ok' OR v_cover->>'cover_level'<>'total' THEN
    RAISE EXCEPTION 'AREA_SAVE_TOTAL_COVER_PROJECTION_INVALID: %',v_cover;
  END IF;
  v_result:=gm_s02.scene_self_area_target_ids_2014(v_room,v_encounter,v_pc_caster,2,true);
  IF v_result->>'status'<>'ready'
     OR EXISTS (
       SELECT 1 FROM jsonb_array_elements_text(v_result->'target_actor_ids') x(value)
        WHERE value=v_npc_clear
     ) THEN
    RAISE EXCEPTION 'AREA_SAVE_TOTAL_COVER_TARGET_NOT_EXCLUDED: %',v_result;
  END IF;

  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(scene_json,'{geometry,coverSegments,0,level}',to_jsonb('half'::text),true),
         revision=revision+1,scene_digest=repeat('f',64)
   WHERE room_id=v_room;

  v_result:=gm_s02.scene_self_area_target_ids_2014(
    v_room,v_encounter,v_pc_caster,2,true
  );
  IF v_result->>'status'<>'ready' THEN
    RAISE EXCEPTION 'AREA_SAVE_SCENE_TARGET_PROJECTION_FAILED: %',v_result;
  END IF;
  SELECT coalesce(array_agg(value ORDER BY value),ARRAY[]::text[])
    INTO v_actual FROM jsonb_array_elements_text(v_result->'target_actor_ids') x(value);
  SELECT ARRAY(SELECT value FROM unnest(ARRAY[v_pc_near,v_npc_clear]::text[]) x(value) ORDER BY value)
    INTO v_expected;
  IF v_actual IS DISTINCT FROM v_expected
     OR v_actual @> ARRAY[v_npc_wall]::text[]
     OR v_actual @> ARRAY[v_pc_caster]::text[] THEN
    RAISE EXCEPTION 'AREA_SAVE_TARGET_SET_DID_NOT_RESPECT_WALL_OR_CASTER_EXCLUSION: actual=% expected=% result=%',
      v_actual,v_expected,v_result;
  END IF;

  -- Add authoritative scene objects for the Burning Hands cone target selector.
  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(scene_json,'{entities}',
       scene_json->'entities'||jsonb_build_array(
         jsonb_build_object('id','flammable-firewood','kind','object','name','Odun','x',1.5,'y',4.5,
           'assetId','gm.tundra.firewood_stack','assetVersion','1.0.0'),
         jsonb_build_object('id','carried-firewood','kind','object','name','Taşınan Odun','x',0.5,'y',4.5,
           'assetId','gm.tundra.firewood_stack','assetVersion','1.0.0',
           'state',jsonb_build_object('carried',true)),
         jsonb_build_object('id','worn-straw','kind','object','name','Giyilen Saman','x',1.5,'y',5.5,
           'assetId','gm.undercroft.straw_pallet_bundle','assetVersion','1.0.0',
           'state',jsonb_build_object('worn',true)),
         jsonb_build_object('id','corner-firewood','kind','object','name','Köşe Arkası Odun','x',3.5,'y',2.5,
           'assetId','gm.tundra.firewood_stack','assetVersion','1.0.0'),
         jsonb_build_object('id','flammable-outside','kind','object','name','Dışarıdaki Odun','x',6,'y',4,
           'assetId','gm.tundra.firewood_stack','assetVersion','1.0.0'),
         jsonb_build_object('id','nonflammable-lantern','kind','object','name','Fener','x',2.5,'y',5.5,
           'assetId','prop_camp_lantern_01','assetVersion','1.0.0')
       ),true),
       revision=revision+1,scene_digest=repeat('c',64),updated_at=clock_timestamp()
   WHERE room_id=v_room;

  v_result:=gm_s02.scene_self_cone_flammable_object_ids_2014(
    v_room,v_encounter,v_pc_caster,3,'south',2,3
  );
  IF v_result->>'status'<>'ready'
     OR v_result->>'object_target_policy'<>'asset_flammable_true_unworn_uncarried_unburned'
     OR v_result->>'area_direction'<>'south'
     OR v_result->'area_origin' IS DISTINCT FROM '[2,3]'::jsonb THEN
    RAISE EXCEPTION 'BURNING_HANDS_OBJECT_SELECTOR_NOT_READY: %',v_result;
  END IF;
  SELECT coalesce(array_agg(value ORDER BY value),ARRAY[]::text[])
    INTO v_object_ids
    FROM jsonb_array_elements_text(v_result->'object_entity_ids') x(value);
  IF v_object_ids IS DISTINCT FROM ARRAY['flammable-firewood']::text[] THEN
    RAISE EXCEPTION 'BURNING_HANDS_OBJECT_SELECTOR_INCLUDED_NON_FLAMMABLE_CARRIED_WORN_OR_OUTSIDE_OBJECT: %',v_result;
  END IF;

  SELECT scene_json INTO v_fireball_scene_debug FROM gm_scene.room_scenes WHERE room_id=v_room;
  v_fireball_area_debug:=gm_scene.fireball_area_reachable_cells_2014(v_fireball_scene_debug,2,4,4);
  IF v_fireball_area_debug->>'status'<>'ready'
     OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_fireball_area_debug->'cells') AS c(value)
                     WHERE c.value=jsonb_build_array(3,2)) THEN
    RAISE EXCEPTION 'FIREBALL_SHORT_WALL_CELL_NOT_REACHABLE: %',v_fireball_area_debug;
  END IF;
  v_fireball_objects:=gm_s02.scene_point_sphere_flammable_object_ids_2014(
    v_room,v_encounter,v_pc_caster,4,30,2,4
  );
  IF v_fireball_objects->>'status'<>'ready'
     OR v_fireball_objects->>'area_propagation'<>'fireball_corner_spread_grid_flood_fill'
     OR NOT (v_fireball_objects->'target_actor_ids' ? v_npc_wall)
     OR NOT (v_fireball_objects->'object_entity_ids' ? 'corner-firewood')
     OR (v_fireball_objects->'object_entity_ids' ? 'carried-firewood')
     OR (v_fireball_objects->'object_entity_ids' ? 'worn-straw')
     OR (v_fireball_objects->'object_entity_ids' ? 'nonflammable-lantern') THEN
    RAISE EXCEPTION 'FIREBALL_CORNER_OBJECT_SPREAD_TARGETS_INVALID: %',v_fireball_objects;
  END IF;
  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(scene_json,'{geometry,walls}',
       jsonb_build_array(jsonb_build_array(3,0,3,28)),true),
       revision=revision+1,scene_digest=repeat('8',64)
   WHERE room_id=v_room;
  v_fireball_objects:=gm_s02.scene_point_sphere_flammable_object_ids_2014(
    v_room,v_encounter,v_pc_caster,4,30,2,4
  );
  IF v_fireball_objects->>'status'<>'ready'
     OR v_fireball_objects->'object_entity_ids' ? 'corner-firewood' THEN
    RAISE EXCEPTION 'FIREBALL_SEALED_WALL_DID_NOT_BLOCK_OBJECT_IGNITION: %',v_fireball_objects;
  END IF;
  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(scene_json,'{geometry,walls}',
       jsonb_build_array(jsonb_build_array(3,0,3,6)),true),
       revision=revision+1,scene_digest=repeat('7',64)
   WHERE room_id=v_room;


  -- A blocked movement cell makes the candidate token invalid for the target set.
  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(scene_json,'{geometry,movementTerrain,blockedCells}',
       jsonb_build_array(jsonb_build_object('x',1,'y',2)),true),
         revision=revision+1,scene_digest=repeat('b',64)
   WHERE room_id=v_room;
  v_result:=gm_s02.scene_self_area_target_ids_2014(v_room,v_encounter,v_pc_caster,2,true);
  IF v_result->>'status'<>'rejected'
     OR v_result->>'error_code'<>'S02_SCENE_AREA_TARGET_TOKEN_BLOCKED' THEN
    RAISE EXCEPTION 'AREA_SAVE_BLOCKED_TARGET_TOKEN_NOT_REJECTED: %',v_result;
  END IF;

  -- The scene write trigger rejects a token not bound to the active encounter.
  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(scene_json,'{geometry,movementTerrain,blockedCells}','[]'::jsonb,true),
         revision=revision+1,scene_digest=repeat('c',64)
   WHERE room_id=v_room;
  SELECT revision INTO v_scene_revision FROM gm_scene.room_scenes WHERE room_id=v_room;
  BEGIN
    UPDATE gm_scene.room_scenes
       SET scene_json=jsonb_set(scene_json,'{entities}',
         (scene_json->'entities')||jsonb_build_array(
           jsonb_build_object('id','spoof-token','kind','enemy','name','Spoof','x',15,'y',15,'actorId','npc:spoofed')
         ),true),
           revision=revision+1,scene_digest=repeat('d',64)
     WHERE room_id=v_room;
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_trigger_error = MESSAGE_TEXT;
    v_injected_rejected:=v_trigger_error='S02_SCENE_ACTOR_BINDING_COMBATANT_NOT_FOUND_OR_KIND_MISMATCH';
  END;
  IF NOT v_injected_rejected THEN
    RAISE EXCEPTION 'AREA_SAVE_INJECTED_SCENE_TOKEN_NOT_REJECTED_BY_WRITE_GUARD: %',v_trigger_error;
  END IF;
  IF (SELECT revision FROM gm_scene.room_scenes WHERE room_id=v_room) IS DISTINCT FROM v_scene_revision
     OR EXISTS (
       SELECT 1 FROM gm_scene.room_scenes s,
         jsonb_array_elements(s.scene_json->'entities') e(value)
        WHERE s.room_id=v_room AND e.value->>'actorId'='npc:spoofed'
     ) THEN
    RAISE EXCEPTION 'AREA_SAVE_INVALID_SCENE_TOKEN_WRITE_WAS_NOT_ROLLED_BACK';
  END IF;

  -- A map family without tested LOS geometry never falls back to clear sight.
  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(scene_json,'{type}',to_jsonb('kale'::text),true),
         revision=revision+1,scene_digest=repeat('e',64)
   WHERE room_id=v_room;
  v_result:=gm_s02.scene_self_area_target_ids_2014(v_room,v_encounter,v_pc_caster,2,true);
  IF v_result->>'status'<>'unsupported'
     OR v_result->>'error_code'<>'S02_SCENE_AREA_LINE_OF_EFFECT_UNSUPPORTED' THEN
    RAISE EXCEPTION 'AREA_SAVE_UNSUPPORTED_SCENE_DID_NOT_FAIL_CLOSED: %',v_result;
  END IF;


  -- Reuse the exact active encounter fixture to prove direction, origin LOS and token exclusion.
  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(scene_json,'{type}',to_jsonb('han'::text),true),
         revision=revision+1,scene_digest=repeat('f',64)
   WHERE room_id=v_room;
  v_result:=gm_s02.scene_self_cone_target_ids_2014(v_room,v_encounter,v_pc_caster,2,'south',2,3);
  IF v_result->>'status'<>'ready'
     OR v_result->>'area_shape'<>'cone'
     OR v_result->>'area_direction'<>'south'
     OR v_result->>'cone_grid_policy'<>'origin_grid_intersection_positive_cell_overlap_with_origin_los_and_total_cover'
     OR coalesce((v_result->>'scene_revision')::bigint,0)<1
     OR v_result->'area_origin' IS DISTINCT FROM '[2,3]'::jsonb
     OR jsonb_typeof(v_result->'target_actor_ids') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'AREA_CONE_SCENE_TARGET_SELECTOR_NOT_READY: %',v_result;
  END IF;
  IF jsonb_array_length(v_result->'target_actor_ids')<>1
     OR NOT ((v_result->'target_actor_ids') ? v_npc_clear)
     OR (v_result->'target_actor_ids') ? v_pc_caster
     OR (v_result->'target_actor_ids') ? v_npc_wall
     OR (v_result->'target_actor_ids') ? v_pc_near THEN
    RAISE EXCEPTION 'AREA_CONE_SCENE_TARGETS_DID_NOT_RESPECT_DIRECTION_OR_WALL: %',v_result;
  END IF;
  -- The GM-selected origin must be a grid intersection inside the caster footprint.
  v_result:=gm_s02.scene_self_cone_target_ids_2014(v_room,v_encounter,v_pc_caster,2,'south',99,3);
  IF v_result->>'status'<>'rejected'
     OR v_result->>'error_code'<>'S02_SCENE_CONE_ORIGIN_OUTSIDE_CASTER_SPACE' THEN
    RAISE EXCEPTION 'AREA_CONE_OUTSIDE_CASTER_ORIGIN_NOT_REJECTED: %',v_result;
  END IF;

  RAISE NOTICE 'PASS: Burning Hands selects only uncarried, unworn, catalog-flammable object footprints inside the authoritative 15-foot cone; non-flammable, carried, worn and outside objects are excluded.';
  RAISE NOTICE 'PASS: area targets derive from the active roster; wall, total-cover and blocked-cell tokens are excluded; half/three-quarter cover give +2/+5 Dexterity save bonuses; roster injection and unsupported scene families fail closed.';
END;
$area_scene_geometry$;
ROLLBACK;


-- The direction is supplied by the cast command; no token-facing fallback is permitted.
DO $cone_area_geometry$
DECLARE
  v_cell regprocedure := to_regprocedure(
    'gm_s02.cone_cell_intersects_2014(double precision,double precision,integer,integer,integer,text)'
  );
  v_selector regprocedure := to_regprocedure(
    'gm_s02.scene_self_cone_target_ids_2014(uuid,uuid,text,integer,text,integer,integer)'
  );
  v_selector_definition text;
  v_selector_result jsonb;
  v_scene jsonb;
  v_los regprocedure := to_regprocedure(
    'gm_scene.area_line_of_effect_from_origin_2014(jsonb,integer,integer,integer,integer)'
  );
BEGIN
  IF v_cell IS NULL OR v_selector IS NULL OR v_los IS NULL THEN
    RAISE EXCEPTION 'AREA_CONE_GEOMETRY_HELPER_MISSING';
  END IF;
  IF has_function_privilege('anon',v_los,'EXECUTE')
     OR has_function_privilege('authenticated',v_los,'EXECUTE')
     OR has_function_privilege('service_role',v_los,'EXECUTE') THEN
    RAISE EXCEPTION 'AREA_CONE_LOS_HELPER_ACL_INVALID';
  END IF;

  IF has_function_privilege('anon',v_cell,'EXECUTE')
     OR has_function_privilege('authenticated',v_cell,'EXECUTE')
     OR has_function_privilege('service_role',v_cell,'EXECUTE') THEN
    RAISE EXCEPTION 'AREA_CONE_CELL_HELPER_ACL_INVALID';
  END IF;
  IF has_function_privilege('anon',v_selector,'EXECUTE')
     OR has_function_privilege('authenticated',v_selector,'EXECUTE')
     OR has_function_privilege('service_role',v_selector,'EXECUTE') THEN
    RAISE EXCEPTION 'AREA_CONE_TARGET_HELPER_ACL_INVALID';
  END IF;

  SELECT pg_get_functiondef(v_selector) INTO v_selector_definition;
  IF v_selector_definition NOT ILIKE '%SECURITY DEFINER%'
     OR v_selector_definition NOT ILIKE '%scene_self_area_target_ids_2014%'
     OR v_selector_definition NOT ILIKE '%cone_cell_intersects_2014%'
     OR v_selector_definition NOT ILIKE '%area_line_of_effect_from_origin_2014%'
     OR v_selector_definition NOT ILIKE '%server_scene_authoritative%' THEN
    RAISE EXCEPTION 'AREA_CONE_TARGET_HELPER_CONTRACT_MISSING';
  END IF;

  -- Cone width grows with forward distance; origin is a grid intersection (0,0).
  IF NOT gm_s02.cone_cell_intersects_2014(0,0,2,0,3,'east') THEN
    RAISE EXCEPTION 'AREA_CONE_EAST_INTERIOR_CELL_MISSED';
  END IF;
  IF gm_s02.cone_cell_intersects_2014(0,0,2,2,3,'east') THEN
    RAISE EXCEPTION 'AREA_CONE_EAST_OUTSIDE_CELL_INCLUDED';
  END IF;
  IF gm_s02.cone_cell_intersects_2014(0,0,3,0,3,'east') THEN
    RAISE EXCEPTION 'AREA_CONE_MAX_LENGTH_NOT_ENFORCED';
  END IF;
  IF NOT gm_s02.cone_cell_intersects_2014(0,0,0,-3,3,'north') THEN
    RAISE EXCEPTION 'AREA_CONE_NORTH_INTERIOR_CELL_MISSED';
  END IF;
  IF NOT gm_s02.cone_cell_intersects_2014(0,0,1,-2,3,'north_east') THEN
    RAISE EXCEPTION 'AREA_CONE_NORTH_EAST_INTERIOR_CELL_MISSED';
  END IF;
  IF NOT gm_s02.cone_cell_intersects_2014(0,0,1,1,3,'south_east') THEN
    RAISE EXCEPTION 'AREA_CONE_SOUTH_EAST_INTERIOR_CELL_MISSED';
  END IF;
  IF NOT gm_s02.cone_cell_intersects_2014(0,0,0,2,3,'south') THEN
    RAISE EXCEPTION 'AREA_CONE_SOUTH_INTERIOR_CELL_MISSED';
  END IF;
  IF NOT gm_s02.cone_cell_intersects_2014(0,0,-2,0,3,'south_west') THEN
    RAISE EXCEPTION 'AREA_CONE_SOUTH_WEST_INTERIOR_CELL_MISSED';
  END IF;
  IF NOT gm_s02.cone_cell_intersects_2014(0,0,-2,0,3,'west') THEN
    RAISE EXCEPTION 'AREA_CONE_WEST_INTERIOR_CELL_MISSED';
  END IF;
  IF NOT gm_s02.cone_cell_intersects_2014(0,0,-1,-2,3,'north_west') THEN
    RAISE EXCEPTION 'AREA_CONE_NORTH_WEST_INTERIOR_CELL_MISSED';
  END IF;
  IF gm_s02.cone_cell_intersects_2014(0,0,1,0,3,'north_east') THEN
    RAISE EXCEPTION 'AREA_CONE_DIAGONAL_SIDE_CELL_INCLUDED';
  END IF;
  IF NOT gm_s02.cone_cell_intersects_2014(0,0,0,0,3,'east') THEN
    RAISE EXCEPTION 'AREA_CONE_ORIGIN_SQUARE_OVERLAP_MISSED';
  END IF;

  BEGIN
    PERFORM gm_s02.cone_cell_intersects_2014(0,0,1,0,3,'up');
    RAISE EXCEPTION 'AREA_CONE_INVALID_DIRECTION_ACCEPTED';
  EXCEPTION WHEN SQLSTATE '22023' THEN
    NULL;
  END;
  BEGIN
    PERFORM gm_s02.cone_cell_intersects_2014(0,0,1,0,NULL,'east');
    RAISE EXCEPTION 'AREA_CONE_NULL_LENGTH_ACCEPTED';
  EXCEPTION WHEN SQLSTATE '22023' THEN
    NULL;
  END;
  v_selector_result:=gm_s02.scene_self_cone_target_ids_2014(
    '16000000-0000-4000-8000-000000000001',
    '16000000-0000-4000-8000-000000000001',
    'npc:test',2,'east',NULL,3
  );
  IF v_selector_result->>'status'<>'rejected'
     OR v_selector_result->>'error_code'<>'S02_SCENE_CONE_INPUT_INVALID' THEN
    RAISE EXCEPTION 'AREA_CONE_NULL_ORIGIN_ACCEPTED: %',v_selector_result;
  END IF;

  -- Total cover blocks a cone ray from the selected grid intersection; partial cover does not block line of effect.
  v_scene:=jsonb_build_object(
    'type','han',
    'width',24,
    'height',18,
    'settings',jsonb_build_object('grid',true),
    'geometry',jsonb_build_object(
      'walls','[]'::jsonb,
      'coverSegments',jsonb_build_array(
        jsonb_build_object('x1',2,'y1',3.5,'x2',3,'y2',3.5,'level','total')
      )
    )
  );
  IF gm_scene.area_line_of_effect_from_origin_2014(v_scene,2,3,2,4) THEN
    RAISE EXCEPTION 'AREA_CONE_TOTAL_COVER_DID_NOT_BLOCK_ORIGIN_RAY';
  END IF;
  v_scene:=jsonb_set(v_scene,'{geometry,coverSegments,0,level}',to_jsonb('half'::text),true);
  IF NOT gm_scene.area_line_of_effect_from_origin_2014(v_scene,2,3,2,4) THEN
    RAISE EXCEPTION 'AREA_CONE_PARTIAL_COVER_BLOCKED_LINE_OF_EFFECT';
  END IF;

  RAISE NOTICE 'PASS: all eight 2014 cone directions, triangular grid overlap, maximum length, fail-closed inputs and private helper ACLs.';
END;
$cone_area_geometry$;

-- The deployed Fireball catalogue row must match the pinned Kanguen PHB 2014 record.
DO $fireball_kanguen_catalogue_acceptance$
DECLARE
  v_spell gm_combat.spell_catalog_v1%ROWTYPE;
BEGIN
  SELECT * INTO v_spell
    FROM gm_combat.spell_catalog_v1
   WHERE spell_id='fireball';

  IF NOT FOUND
     OR v_spell.name_tr IS DISTINCT FROM 'Alevtopu'
     OR v_spell.spell_level IS DISTINCT FROM 3
     OR v_spell.casting_time_kind IS DISTINCT FROM 'action'
     OR v_spell.status IS DISTINCT FROM 'verified'
     OR v_spell.ruleset IS DISTINCT FROM 'dnd5e-2014'
     OR jsonb_array_length(v_spell.effect_recipes)<>2 THEN
    RAISE EXCEPTION 'FIREBALL_KANGUEN_CATALOGUE_ROW_INVALID';
  END IF;

  IF v_spell.effect_recipes->0->>'effect_id' IS DISTINCT FROM 'fireball_creature_save_damage'
     OR v_spell.effect_recipes->0->'save'->>'ability' IS DISTINCT FROM 'dexterity'
     OR v_spell.effect_recipes->0->'save'->>'damage_on_success' IS DISTINCT FROM 'half'
     OR v_spell.effect_recipes->0->'save'->>'damage_on_failure' IS DISTINCT FROM 'full'
     OR v_spell.effect_recipes->0->'damage'->>'dice' IS DISTINCT FROM '8d6'
     OR v_spell.effect_recipes->0->'damage'->>'type' IS DISTINCT FROM 'fire'
     OR v_spell.effect_recipes->0->'damage'->'per_slot_level'->>'dice' IS DISTINCT FROM '1d6'
     OR v_spell.effect_recipes->0->'target'->'range'->>'distance' IS DISTINCT FROM '150'
     OR v_spell.effect_recipes->0->'target'->'range'->>'unit' IS DISTINCT FROM 'feet'
     OR v_spell.effect_recipes->0->'target'->'area'->>'kind' IS DISTINCT FROM 'point'
     OR v_spell.effect_recipes->0->'target'->'area'->>'shape' IS DISTINCT FROM 'sphere'
     OR v_spell.effect_recipes->0->'target'->'area'->'area_size'->>'radius' IS DISTINCT FROM '20'
     OR v_spell.effect_recipes->0->'target'->'area'->'area_size'->>'unit' IS DISTINCT FROM 'feet'
     OR v_spell.effect_recipes->0->'trigger'->>'event_type' IS DISTINCT FROM 'spell_cast' THEN
    RAISE EXCEPTION 'FIREBALL_KANGUEN_CREATURE_RECIPE_INVALID';
  END IF;

  IF v_spell.effect_recipes->1->>'effect_id' IS DISTINCT FROM 'fireball_ignite_unattended_flammable_objects'
     OR v_spell.effect_recipes->1->>'kind' IS DISTINCT FROM 'object_ignition'
     OR v_spell.effect_recipes->1->'target'->>'entity_type' IS DISTINCT FROM 'object'
     OR v_spell.effect_recipes->1->'target'->>'role' IS DISTINCT FROM 'affected_object'
     OR v_spell.effect_recipes->1->'target'->'area'->>'kind' IS DISTINCT FROM 'point'
     OR v_spell.effect_recipes->1->'target'->'area'->>'shape' IS DISTINCT FROM 'sphere'
     OR v_spell.effect_recipes->1->'target'->'area'->'area_size'->>'radius' IS DISTINCT FROM '20'
     OR v_spell.effect_recipes->1->'details'->>'ignites_flammable_objects' IS DISTINCT FROM 'true'
     OR v_spell.effect_recipes->1->'details'->>'excludes_worn_objects' IS DISTINCT FROM 'true'
     OR v_spell.effect_recipes->1->'details'->>'excludes_carried_objects' IS DISTINCT FROM 'true'
     OR v_spell.effect_recipes->1->'trigger'->>'event_type' IS DISTINCT FROM 'spell_cast' THEN
    RAISE EXCEPTION 'FIREBALL_KANGUEN_OBJECT_IGNITION_RECIPE_INVALID';
  END IF;

  RAISE NOTICE 'PASS: Fireball is registered as Alevtopu from the pinned Kanguen 2014 data with creature-save and object-ignition effects.';
END
$fireball_kanguen_catalogue_acceptance$;
