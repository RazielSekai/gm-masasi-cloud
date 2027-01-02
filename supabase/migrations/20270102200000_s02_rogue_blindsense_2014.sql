-- D&D 5e 2014 Rogue Blindsense. The private query returns only nearby
-- hidden/invisible enemy locations to the bound level-14+ Rogue who can hear.
BEGIN;

CREATE OR REPLACE FUNCTION public.s02_get_rogue_blindsense_2014(
  p_code text,
  p_invite text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_rogue gm_combat.combatant_states%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_target record;
  v_distance jsonb;
  v_targets jsonb:='[]'::jsonb;
  v_distance_ft integer;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_ROGUE_BLINDSENSE_AUTHENTICATED_REQUIRED';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_ROGUE_BLINDSENSE_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=auth.uid();

  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','not_eligible','targets','[]'::jsonb);
  END IF;

  IF translate(lower(coalesce(v_binding.approved_sheet->>'class',v_binding.approved_sheet->>'className','')),'çğıöşü','cgiosu')
       NOT IN ('rogue','duzenbaz')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[0-9]{1,2}$'
     OR (v_binding.approved_sheet->>'level')::integer NOT BETWEEN 14 AND 20 THEN
    RETURN jsonb_build_object('status','not_eligible','targets','[]'::jsonb);
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC,created_at DESC,encounter_id LIMIT 1;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','none','targets','[]'::jsonb);
  END IF;

  SELECT * INTO v_rogue FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player';
  IF NOT FOUND OR v_rogue.hit_points<=0
     OR v_rogue.source_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','not_eligible','targets','[]'::jsonb);
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_rogue.conditions,'[]'::jsonb)) c(value)
     WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))='deafened'
  ) THEN
    RETURN jsonb_build_object('status','none','reason','deafened','targets','[]'::jsonb);
  END IF;

  SELECT * INTO v_scene FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
     AND scene_json #>> '{meta,combatEncounterId}'=v_encounter.encounter_id::text;
  IF NOT FOUND OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN jsonb_build_object('status','unavailable','error_code','S02_ROGUE_BLINDSENSE_SCENE_UNAVAILABLE',
      'targets','[]'::jsonb);
  END IF;

  -- Hidden and invisible enemies are not globally exposed. The exact positions
  -- are returned only to the authenticated Rogue bound above.
  FOR v_target IN
    SELECT c.actor_id,c.display_name,c.conditions,e.value AS token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
      JOIN gm_combat.combatant_states c
        ON c.room_id=v_room.id AND c.encounter_id=v_encounter.encounter_id
       AND c.actor_id=e.value->>'actorId'
     WHERE e.value->>'kind'='enemy'
       AND c.actor_id<>v_member::text
       AND c.hit_points>0
       AND (
         EXISTS (
           SELECT 1 FROM jsonb_array_elements(coalesce(c.conditions,'[]'::jsonb)) condition(value)
            WHERE lower(coalesce(condition.value->>'condition_id',condition.value->>'conditionId',
              condition.value #>> '{}')) IN ('hidden','invisible')
         )
         OR lower(coalesce(e.value->>'visibility','visible')) IN ('hidden','invisible')
       )
     ORDER BY c.actor_id
  LOOP
    v_distance:=gm_s02.scene_grid_distance_internal_2014(
      v_room.id,v_encounter.encounter_id,v_member::text,v_target.actor_id
    );
    IF v_distance->>'status'='ok'
       AND coalesce(v_distance->>'distance_feet','') ~ '^[0-9]+$' THEN
      v_distance_ft:=(v_distance->>'distance_feet')::integer;
      IF v_distance_ft<=10 THEN
        v_targets:=v_targets||jsonb_build_array(jsonb_build_object(
          'actor_id',v_target.actor_id,
          'name',v_target.display_name,
          'x',(v_target.token->>'x')::integer,
          'y',(v_target.token->>'y')::integer,
          'distance_feet',v_distance_ft,
          'sense',CASE
            WHEN EXISTS (
              SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) condition(value)
               WHERE lower(coalesce(condition.value->>'condition_id',condition.value->>'conditionId',
                 condition.value #>> '{}'))='invisible'
            ) OR lower(coalesce(v_target.token->>'visibility',''))='invisible'
            THEN 'invisible' ELSE 'hidden' END
        ));
      END IF;
    END IF;
  END LOOP;

  RETURN jsonb_build_object(
    'status',CASE WHEN jsonb_array_length(v_targets)>0 THEN 'ok' ELSE 'none' END,
    'feature','blindsense','range_feet',10,'targets',v_targets
  );
END;
$fn$;

ALTER FUNCTION public.s02_get_rogue_blindsense_2014(text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_get_rogue_blindsense_2014(text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_get_rogue_blindsense_2014(text,text) TO authenticated;

COMMIT;
