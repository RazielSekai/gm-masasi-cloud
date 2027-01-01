-- D&D 5e 2014 Monk Ki pool + Patient Defense (bonus-action Dodge).
BEGIN;

ALTER TABLE gm_s02.class_feature_resources
  DROP CONSTRAINT IF EXISTS class_feature_resources_feature_key_check;
ALTER TABLE gm_s02.class_feature_resources
  ADD CONSTRAINT class_feature_resources_feature_key_check
  CHECK (feature_key IN ('second_wind','barbarian_rage','monk_ki'));

ALTER TABLE gm_s02.class_feature_resources
  DROP CONSTRAINT IF EXISTS class_feature_resources_maximum_uses_check;
ALTER TABLE gm_s02.class_feature_resources
  ADD CONSTRAINT class_feature_resources_maximum_uses_check
  CHECK (maximum_uses BETWEEN 0 AND 20);

CREATE TABLE gm_s02.monk_patient_defense_receipts_2014 (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  encounter_id uuid NOT NULL REFERENCES gm_combat.encounters(encounter_id) ON DELETE RESTRICT,
  request_id uuid NOT NULL,
  request_digest text NOT NULL CHECK (request_digest ~ '^sha256:[0-9a-f]{64}$'),
  result jsonb NOT NULL CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY(room_id,member_id,request_id)
);
ALTER TABLE gm_s02.monk_patient_defense_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.monk_patient_defense_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.monk_patient_defense_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_monk_patient_defense_v1(
  p_code text,
  p_invite text,
  p_request_id uuid,
  p_expected_encounter_revision bigint,
  p_expected_turn_revision bigint
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $function$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_state gm_combat.combatant_states%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_existing gm_s02.monk_patient_defense_receipts_2014%ROWTYPE;
  v_character jsonb;
  v_approved_resources jsonb;
  v_ki_sheet jsonb;
  v_class text;
  v_level integer;
  v_initial_ki integer;
  v_new_uses integer;
  v_request_digest text;
  v_turn_revision bigint;
  v_encounter_revision bigint;
  v_event_id uuid:=gen_random_uuid();
  v_operation_id uuid:=gen_random_uuid();
  v_command_id uuid:=gen_random_uuid();
  v_result jsonb;
  v_now timestamptz:=clock_timestamp();
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_MONK_PATIENT_DEFENSE_AUTHENTICATED_USER_REQUIRED';
  END IF;
  IF p_request_id IS NULL OR p_expected_encounter_revision IS NULL
     OR p_expected_encounter_revision<1 OR p_expected_turn_revision IS NULL
     OR p_expected_turn_revision<1 THEN
    RAISE EXCEPTION 'S02_MONK_PATIENT_DEFENSE_INPUT_INVALID';
  END IF;

  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_MONK_PATIENT_DEFENSE_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=gm_s02.uid();

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended(
    'gm_combat:monk-patient-defense:'||v_room.id::text||':'||p_request_id::text,0));

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
   ORDER BY updated_at DESC,created_at DESC,encounter_id
   LIMIT 1 FOR UPDATE;
  IF NOT FOUND OR coalesce(v_encounter.initiative_state->>'status','')<>'active' THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_PATIENT_DEFENSE_ACTIVE_ENCOUNTER_REQUIRED');
  END IF;

  v_request_digest:='sha256:'||encode(sha256(convert_to(jsonb_build_object(
    'encounter_id',v_encounter.encounter_id,
    'expected_encounter_revision',p_expected_encounter_revision,
    'expected_turn_revision',p_expected_turn_revision,
    'feature','monk_patient_defense'
  )::text,'UTF8')),'hex');

  SELECT * INTO v_existing
    FROM gm_s02.monk_patient_defense_receipts_2014
   WHERE room_id=v_room.id AND member_id=v_member AND request_id=p_request_id
   FOR UPDATE;
  IF FOUND THEN
    IF v_existing.request_digest<>v_request_digest THEN
      RETURN jsonb_build_object('status','conflict','error_code','S02_MONK_PATIENT_DEFENSE_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN v_existing.result||jsonb_build_object('idempotent_replay',true);
  END IF;

  IF v_encounter.revision<>p_expected_encounter_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_MONK_PATIENT_DEFENSE_ENCOUNTER_REVISION_MISMATCH');
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_PATIENT_DEFENSE_APPROVED_SHEET_REQUIRED');
  END IF;

  v_class:=lower(translate(coalesce(v_binding.approved_sheet->>'class',''),'çğıöşü','cgiosu'));
  IF v_class NOT IN ('monk','kesis') THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_PATIENT_DEFENSE_MONK_REQUIRED');
  END IF;
  IF coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_PATIENT_DEFENSE_LEVEL_INVALID');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 2 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_PATIENT_DEFENSE_LEVEL_TOO_LOW');
  END IF;

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
   FOR UPDATE;
  IF NOT FOUND OR v_turn.actor_id<>v_member::text
     OR v_turn.turn_id IS NULL
     OR v_turn.revision<>p_expected_turn_revision
     OR coalesce(v_encounter.initiative_state->>'current_actor_id',
          v_encounter.initiative_state->'order'->v_turn.turn_index->>'actor_id')<>v_member::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_PATIENT_DEFENSE_NOT_CURRENT_TURN');
  END IF;
  IF v_turn.bonus_action_used THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_PATIENT_DEFENSE_BONUS_ACTION_ALREADY_SPENT');
  END IF;

  SELECT * INTO v_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR v_state.actor_type<>'player'
     OR v_state.source_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_MONK_PATIENT_DEFENSE_CHARACTER_REVISION_CHANGED');
  END IF;
  IF v_state.hit_points<=0 OR v_state.movement_speed_ft<=0 OR EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_state.conditions,'[]'::jsonb)) c(value)
     WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
       IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
  ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_PATIENT_DEFENSE_ACTOR_CANNOT_ACT');
  END IF;
  IF v_state.dodge_active THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_PATIENT_DEFENSE_DODGE_ALREADY_ACTIVE');
  END IF;

  v_ki_sheet:=coalesce(v_binding.approved_sheet->'classResources'->'monk.ki','{}'::jsonb);
  v_initial_ki:=v_level;
  IF coalesce(v_ki_sheet->>'current','') ~ '^[0-9]{1,2}$' THEN
    v_initial_ki:=(v_ki_sheet->>'current')::integer;
  END IF;
  IF v_initial_ki NOT BETWEEN 0 AND v_level THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_PATIENT_DEFENSE_KI_SHEET_INVALID');
  END IF;

  INSERT INTO gm_s02.class_feature_resources(
    room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,source_revision
  ) VALUES (
    v_room.id,v_member,'monk_ki',v_level,v_initial_ki,'short_or_long_rest',v_binding.revision
  )
  ON CONFLICT(room_id,member_id,feature_key) DO UPDATE
    SET maximum_uses=EXCLUDED.maximum_uses,
        uses_remaining=least(gm_s02.class_feature_resources.uses_remaining,EXCLUDED.maximum_uses),
        reset_kind='short_or_long_rest',
        source_revision=EXCLUDED.source_revision,
        updated_at=clock_timestamp()
  RETURNING * INTO v_resource;

  IF v_resource.source_revision IS DISTINCT FROM v_binding.revision
     OR v_resource.maximum_uses IS DISTINCT FROM v_level
     OR v_resource.reset_kind IS DISTINCT FROM 'short_or_long_rest' THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_MONK_PATIENT_DEFENSE_KI_RESOURCE_INVALID');
  END IF;
  IF v_resource.uses_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_PATIENT_DEFENSE_NO_KI_REMAINING');
  END IF;

  v_new_uses:=v_resource.uses_remaining-1;
  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=v_new_uses,updated_at=v_now
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';

  UPDATE gm_combat.combatant_states
     SET dodge_active=true,
         resource_snapshot=jsonb_set(
           coalesce(resource_snapshot,'{}'::jsonb),
           '{monk_ki}',
           jsonb_build_object('current',v_new_uses,'maximum',v_level,
             'recharge','short_or_long_rest','last_spent_turn_id',v_turn.turn_id),true
         ),
         state_revision=state_revision+1,updated_at=v_now
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id AND actor_id=v_member::text;

  UPDATE gm_combat.turn_economy
     SET bonus_action_used=true,revision=revision+1,updated_at=v_now
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND turn_id=v_turn.turn_id
   RETURNING revision INTO v_turn_revision;

  SELECT character INTO v_character
    FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player'
   FOR UPDATE;
  IF v_character IS NULL THEN
    RAISE EXCEPTION 'S02_MONK_PATIENT_DEFENSE_PLAYER_CHARACTER_MISSING';
  END IF;
  v_character:=jsonb_set(
    v_character,'{classResources}',
    coalesce(v_character->'classResources','{}'::jsonb)
      ||jsonb_build_object('monk.ki',jsonb_build_object(
        'max',v_level,'current',v_new_uses,'recharge','short_or_long_rest'
      )),true
  );
  UPDATE public.dnd_players SET character=v_character
   WHERE id=v_member AND room_id=v_room.id AND role='player';

  v_approved_resources:=coalesce(v_binding.approved_sheet->'classResources','{}'::jsonb)
    ||jsonb_build_object('monk.ki',jsonb_build_object(
      'max',v_level,'current',v_new_uses,'recharge','short_or_long_rest'
    ));
  UPDATE gm_s02.bindings
     SET approved_sheet=jsonb_set(
       coalesce(approved_sheet,'{}'::jsonb),'{classResources}',v_approved_resources,true
     )
   WHERE room_id=v_room.id AND member_id=v_member AND user_id=v_user
     AND approved_revision=revision;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MONK_PATIENT_DEFENSE_APPROVAL_SYNC_FAILED'; END IF;

  v_encounter_revision:=v_encounter.revision+1;
  UPDATE gm_combat.encounters
     SET revision=v_encounter_revision,updated_at=v_now
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id;

  v_result:=jsonb_build_object(
    'status','committed','request_id',p_request_id,
    'feature_key','monk_ki','feature_outcome','patient_defense','action','patient_defense',
    'actor_id',v_member,'ki_spent',1,'ki_remaining',v_new_uses,'ki_maximum',v_level,
    'bonus_action_used',true,'dodge_active',true,
    'duration','until_start_of_actor_next_turn','turn_id',v_turn.turn_id,
    'turn_revision',v_turn_revision,'encounter_revision',v_encounter_revision,
    'idempotent_replay',false
  );

  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES (
    v_event_id,v_operation_id,v_command_id,v_encounter.encounter_id,
    v_encounter.world_id,v_encounter.campaign_id,v_room.id,
    v_encounter_revision,1,'combat.class_feature.monk_patient_defense.applied',v_result,'room'
  );
  INSERT INTO gm_combat.transactional_outbox(
    event_id,aggregate_id,world_id,campaign_id,room_id,aggregate_revision,topic,payload,status
  ) VALUES (
    v_event_id,v_encounter.encounter_id,v_encounter.world_id,v_encounter.campaign_id,
    v_room.id,v_encounter_revision,'combat.class_feature.monk_patient_defense.applied',
    jsonb_build_object('event_id',v_event_id,'encounter_id',v_encounter.encounter_id,
      'aggregate_revision',v_encounter_revision,
      'event_type','combat.class_feature.monk_patient_defense.applied','result',v_result),
    'pending'
  );
  INSERT INTO gm_s02.monk_patient_defense_receipts_2014(
    room_id,member_id,encounter_id,request_id,request_digest,result
  ) VALUES(v_room.id,v_member,v_encounter.encounter_id,p_request_id,v_request_digest,v_result);

  RETURN v_result;
END;
$function$;

ALTER FUNCTION public.s02_monk_patient_defense_v1(text,text,uuid,bigint,bigint) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_monk_patient_defense_v1(text,text,uuid,bigint,bigint)
  FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_monk_patient_defense_v1(text,text,uuid,bigint,bigint)
  TO authenticated;

DO $patch_monk_rest$
DECLARE
  v_definition text;
  v_anchor text := $anchor$
  IF v_class NOT IN ('fighter','savasci') THEN
    RETURN v_rest_result;
  END IF;
$anchor$;
  v_replacement text := $replacement$
  IF v_class IN ('monk','kesis') THEN
    IF v_level<2 THEN
      RETURN v_rest_result||jsonb_build_object(
        'feature_key','monk_ki','resource_status','ignored','reset_kind','short_or_long_rest'
      );
    END IF;

    INSERT INTO gm_s02.class_feature_resources(
      room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,
      source_revision,last_rest_request_id
    ) VALUES (
      v_room.id,v_member,'monk_ki',v_level,v_level,'short_or_long_rest',
      v_binding.revision,p_request_id
    )
    ON CONFLICT(room_id,member_id,feature_key) DO UPDATE
      SET maximum_uses=EXCLUDED.maximum_uses,uses_remaining=EXCLUDED.maximum_uses,
          reset_kind='short_or_long_rest',source_revision=EXCLUDED.source_revision,
          last_rest_request_id=EXCLUDED.last_rest_request_id,updated_at=clock_timestamp()
    WHERE gm_s02.class_feature_resources.last_rest_request_id
          IS DISTINCT FROM EXCLUDED.last_rest_request_id;

    UPDATE public.dnd_players AS player
       SET character=jsonb_set(
         coalesce(player.character,'{}'::jsonb),'{classResources}',
         coalesce(player.character->'classResources','{}'::jsonb)
           ||jsonb_build_object('monk.ki',jsonb_build_object(
             'max',v_level,'current',v_level,'recharge','short_or_long_rest'
           )),true
       )
     WHERE player.id=v_member AND player.room_id=v_room.id AND player.role='player';

    UPDATE gm_s02.bindings
       SET approved_sheet=jsonb_set(
         coalesce(approved_sheet,'{}'::jsonb),'{classResources}',
         coalesce(approved_sheet->'classResources','{}'::jsonb)
           ||jsonb_build_object('monk.ki',jsonb_build_object(
             'max',v_level,'current',v_level,'recharge','short_or_long_rest'
           )),true
       )
     WHERE room_id=v_room.id AND member_id=v_member
       AND user_id=v_user AND approved_revision=revision;

    RETURN v_rest_result||jsonb_build_object(
      'feature_key','monk_ki','maximum_uses',v_level,
      'uses_remaining',v_level,'reset_kind','short_or_long_rest'
    );
  END IF;

  IF v_class NOT IN ('fighter','savasci') THEN
    RETURN v_rest_result;
  END IF;
$replacement$;
BEGIN
  SELECT pg_get_functiondef('public.s02_apply_class_feature_rest_v1(text,text,text)'::regprocedure)
    INTO v_definition;
  IF position(v_anchor IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_KI_REST_PATCH_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_anchor,v_replacement);
END;
$patch_monk_rest$;

COMMIT;
