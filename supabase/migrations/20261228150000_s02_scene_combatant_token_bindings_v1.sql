-- Bind visual scene tokens to validated V5 combatants.
-- Optional actorId keeps all existing scene documents backward compatible.
BEGIN;

CREATE OR REPLACE FUNCTION gm_scene.validate_combatant_token_bindings_v1()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,gm_scene,gm_combat
AS $function$
DECLARE
  v_encounter_id uuid;
  v_bound_count integer := 0;
  v_invalid_count integer := 0;
  v_duplicate_count integer := 0;
  v_bound_encounter_id text;
BEGIN
  IF jsonb_typeof(NEW.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN NEW;
  END IF;

  SELECT count(*) INTO v_invalid_count
    FROM jsonb_array_elements(NEW.scene_json->'entities') e
   WHERE e ? 'actorId'
     AND jsonb_typeof(e->'actorId') IS DISTINCT FROM 'string';
  IF v_invalid_count > 0 THEN
    RAISE EXCEPTION 'S02_SCENE_ACTOR_BINDING_ID_INVALID';
  END IF;

  SELECT count(*) INTO v_bound_count
    FROM jsonb_array_elements(NEW.scene_json->'entities') e
   WHERE nullif(btrim(e->>'actorId'),'') IS NOT NULL;

  -- Legacy and decorative-only scenes have no actor mapping and remain valid.
  IF v_bound_count=0 THEN
    RETURN NEW;
  END IF;

  SELECT encounter_id INTO v_encounter_id
    FROM gm_combat.encounters
   WHERE room_id=NEW.room_id
     AND status='active'
   ORDER BY updated_at DESC,created_at DESC,encounter_id
   LIMIT 1;
  IF v_encounter_id IS NULL THEN
    RAISE EXCEPTION 'S02_SCENE_ACTOR_BINDING_REQUIRES_ACTIVE_ENCOUNTER';
  END IF;

  v_bound_encounter_id:=NEW.scene_json #>> '{meta,combatEncounterId}';
  IF v_bound_encounter_id IS DISTINCT FROM v_encounter_id::text THEN
    RAISE EXCEPTION 'S02_SCENE_ACTOR_BINDING_ENCOUNTER_MISMATCH';
  END IF;

  SELECT count(*) INTO v_duplicate_count
    FROM (
      SELECT e->>'actorId' AS actor_id
        FROM jsonb_array_elements(NEW.scene_json->'entities') e
       WHERE nullif(btrim(e->>'actorId'),'') IS NOT NULL
       GROUP BY e->>'actorId'
      HAVING count(*)>1
    ) duplicates;
  IF v_duplicate_count>0 THEN
    RAISE EXCEPTION 'S02_SCENE_ACTOR_BINDING_DUPLICATE_ACTOR';
  END IF;

  SELECT count(*) INTO v_invalid_count
    FROM jsonb_array_elements(NEW.scene_json->'entities') e
    LEFT JOIN gm_combat.combatant_states c
      ON c.room_id=NEW.room_id
     AND c.encounter_id=v_encounter_id
     AND c.actor_id=e->>'actorId'
   WHERE nullif(btrim(e->>'actorId'),'') IS NOT NULL
     AND (
       c.actor_id IS NULL
       OR NOT (
         (c.actor_type='player' AND e->>'kind'='pc')
         OR
         (c.actor_type='npc' AND e->>'kind' IN ('ally','neutral','enemy'))
       )
     );
  IF v_invalid_count>0 THEN
    RAISE EXCEPTION 'S02_SCENE_ACTOR_BINDING_COMBATANT_NOT_FOUND_OR_KIND_MISMATCH';
  END IF;

  RETURN NEW;
END;
$function$;

ALTER FUNCTION gm_scene.validate_combatant_token_bindings_v1() OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.validate_combatant_token_bindings_v1() FROM PUBLIC,anon,authenticated,service_role;

DROP TRIGGER IF EXISTS gm_scene_validate_combatant_token_bindings_v1 ON gm_scene.room_scenes;
CREATE TRIGGER gm_scene_validate_combatant_token_bindings_v1
BEFORE INSERT OR UPDATE OF scene_json ON gm_scene.room_scenes
FOR EACH ROW
EXECUTE FUNCTION gm_scene.validate_combatant_token_bindings_v1();

-- GM-only roster projection for the scene editor. The client never invents
-- combatant IDs; it selects from this active, server-owned encounter snapshot.
CREATE OR REPLACE FUNCTION public.s02_scene_actor_roster_v1(
  p_code text,
  p_invite text,
  p_gm_key text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $function$
DECLARE
  v_room public.dnd_rooms;
  v_member uuid;
  v_encounter_id uuid;
  v_encounter_revision bigint;
  v_actors jsonb;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_SCENE_AUTHENTICATED_USER_REQUIRED';
  END IF;

  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_SCENE_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  IF v_room.gm_key IS DISTINCT FROM btrim(coalesce(p_gm_key,'')) THEN
    RAISE EXCEPTION 'S02_SCENE_GM_PERMISSION_REQUIRED';
  END IF;

  SELECT encounter_id,revision
    INTO v_encounter_id,v_encounter_revision
    FROM gm_combat.encounters
   WHERE room_id=v_room.id
     AND status='active'
   ORDER BY updated_at DESC,created_at DESC,encounter_id
   LIMIT 1;

  IF v_encounter_id IS NULL THEN
    RETURN jsonb_build_object(
      'status','no_active_encounter',
      'room_id',v_room.id,
      'actors','[]'::jsonb
    );
  END IF;

  SELECT coalesce(jsonb_agg(
    jsonb_build_object(
      'actor_id',actor_id,
      'actor_type',actor_type,
      'display_name',display_name
    ) ORDER BY actor_type,display_name,actor_id
  ),'[]'::jsonb)
    INTO v_actors
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id
     AND encounter_id=v_encounter_id;

  RETURN jsonb_build_object(
    'status','ok',
    'room_id',v_room.id,
    'encounter_id',v_encounter_id,
    'encounter_revision',v_encounter_revision,
    'actors',v_actors
  );
END;
$function$;

ALTER FUNCTION public.s02_scene_actor_roster_v1(text,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_scene_actor_roster_v1(text,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.s02_scene_actor_roster_v1(text,text,text) TO authenticated;

NOTIFY pgrst,'reload schema';
COMMIT;
