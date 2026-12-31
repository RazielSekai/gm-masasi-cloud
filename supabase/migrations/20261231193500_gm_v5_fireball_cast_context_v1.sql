BEGIN;

CREATE OR REPLACE FUNCTION public.gm_v5_get_fireball_cast_context_v1(
  p_room_id uuid,
  p_world_id uuid,
  p_campaign_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02,gm_scene
AS $fn$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_caster gm_combat.combatant_states%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_caster_member_id uuid;
  v_scene_width integer;
  v_scene_height integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIREBALL_CAST_CONTEXT_SERVICE_REQUIRED');
  END IF;

  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIREBALL_CAST_CONTEXT_SCOPE_INVALID');
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=p_room_id
     AND world_id=p_world_id
     AND campaign_id=p_campaign_id
     AND status='active'
   ORDER BY updated_at DESC
   LIMIT 1
   FOR SHARE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','not_found','error_code','FIREBALL_CAST_CONTEXT_NO_ACTIVE_ENCOUNTER');
  END IF;

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE room_id=p_room_id
     AND encounter_id=v_encounter.encounter_id
   FOR SHARE;

  IF NOT FOUND OR coalesce(v_turn.actor_id,'')='' THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIREBALL_CAST_CONTEXT_ACTIVE_TURN_NOT_PLAYER');
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id::text=v_turn.actor_id
   FOR SHARE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIREBALL_CAST_CONTEXT_ACTIVE_ACTOR_NOT_BOUND_PLAYER');
  END IF;
  v_caster_member_id:=v_binding.member_id;

  SELECT * INTO v_caster
    FROM gm_combat.combatant_states
   WHERE room_id=p_room_id
     AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_turn.actor_id
   FOR SHARE;

  IF v_binding.member_id IS NULL OR v_binding.approved_sheet IS NULL
     OR v_binding.revision IS NULL OR v_binding.revision<1
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_caster.actor_id IS NULL OR v_caster.actor_type<>'player'
     OR v_caster.source_revision IS DISTINCT FROM v_binding.revision
     OR v_caster.state_revision IS NULL OR v_caster.state_revision<1 THEN
    RETURN jsonb_build_object('status','conflict','error_code','FIREBALL_CAST_CONTEXT_CASTER_NOT_APPROVED');
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=p_room_id
   FOR SHARE;

  IF NOT FOUND OR v_scene.revision IS NULL OR v_scene.revision<1
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array'
     OR coalesce(v_scene.scene_json->>'width','') !~ '^[1-9][0-9]?
    'status','ready',
    'encounter_id',v_encounter.encounter_id,
    'encounter_revision',v_encounter.revision,
    'turn_id',v_turn.turn_id,
    'turn_revision',v_turn.revision,
    'active_actor_id',v_turn.actor_id,
    'caster_member_id',v_caster_member_id,
    'character_revision',v_binding.revision,
    'caster_state_revision',v_caster.state_revision,
    'scene_revision',v_scene.revision,
    'scene_width',nullif(v_scene.scene_json->>'width','')::integer,
    'scene_height',nullif(v_scene.scene_json->>'height','')::integer,
    'round_no',v_turn.round_no,
    'turn_index',v_turn.turn_index,
    'action_used',v_turn.action_used,
    'bonus_action_used',v_turn.bonus_action_used,
    'leveled_spell_cast',v_turn.leveled_spell_cast
  );
END;
$fn$;

ALTER FUNCTION public.gm_v5_get_fireball_cast_context_v1(uuid,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_get_fireball_cast_context_v1(uuid,uuid,uuid)
  FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_get_fireball_cast_context_v1(uuid,uuid,uuid)
  TO service_role;

NOTIFY pgrst,'reload schema';
COMMIT;

     OR coalesce(v_scene.scene_json->>'height','') !~ '^[1-9][0-9]?
    'status','ready',
    'encounter_id',v_encounter.encounter_id,
    'encounter_revision',v_encounter.revision,
    'turn_id',v_turn.turn_id,
    'turn_revision',v_turn.revision,
    'active_actor_id',v_turn.actor_id,
    'caster_member_id',v_caster_member_id,
    'character_revision',v_binding.revision,
    'caster_state_revision',v_caster.state_revision,
    'scene_revision',v_scene.revision,
    'scene_width',nullif(v_scene.scene_json->>'width','')::integer,
    'scene_height',nullif(v_scene.scene_json->>'height','')::integer,
    'round_no',v_turn.round_no,
    'turn_index',v_turn.turn_index,
    'action_used',v_turn.action_used,
    'bonus_action_used',v_turn.bonus_action_used,
    'leveled_spell_cast',v_turn.leveled_spell_cast
  );
END;
$fn$;

ALTER FUNCTION public.gm_v5_get_fireball_cast_context_v1(uuid,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_get_fireball_cast_context_v1(uuid,uuid,uuid)
  FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_get_fireball_cast_context_v1(uuid,uuid,uuid)
  TO service_role;

NOTIFY pgrst,'reload schema';
COMMIT;
 THEN
    RETURN jsonb_build_object('status','conflict','error_code','FIREBALL_CAST_CONTEXT_SCENE_NOT_READY');
  END IF;
  v_scene_width:=(v_scene.scene_json->>'width')::integer;
  v_scene_height:=(v_scene.scene_json->>'height')::integer;
  IF v_scene_width NOT BETWEEN 1 AND 60 OR v_scene_height NOT BETWEEN 1 AND 44 THEN
    RETURN jsonb_build_object('status','unsupported','error_code','FIREBALL_CAST_CONTEXT_GRID_DIMENSIONS_UNSUPPORTED');
  END IF;

  RETURN jsonb_build_object(
    'status','ready',
    'encounter_id',v_encounter.encounter_id,
    'encounter_revision',v_encounter.revision,
    'turn_id',v_turn.turn_id,
    'turn_revision',v_turn.revision,
    'active_actor_id',v_turn.actor_id,
    'caster_member_id',v_caster_member_id,
    'character_revision',v_binding.revision,
    'caster_state_revision',v_caster.state_revision,
    'scene_revision',v_scene.revision,
    'scene_width',v_scene_width,
    'scene_height',v_scene_height,
    'round_no',v_turn.round_no,
    'turn_index',v_turn.turn_index,
    'action_used',v_turn.action_used,
    'bonus_action_used',v_turn.bonus_action_used,
    'leveled_spell_cast',v_turn.leveled_spell_cast
  );
END;
$fn$;

ALTER FUNCTION public.gm_v5_get_fireball_cast_context_v1(uuid,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_get_fireball_cast_context_v1(uuid,uuid,uuid)
  FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_get_fireball_cast_context_v1(uuid,uuid,uuid)
  TO service_role;

NOTIFY pgrst,'reload schema';
COMMIT;
