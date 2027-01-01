-- D&D 5e 2014 Monk: Stillness of Mind (level 7).
-- End one Charmed or Frightened condition on the Monk using the action.
-- No Ki is spent. The condition is removed only through Combat Owner.
BEGIN;

CREATE TABLE gm_s02.monk_stillness_of_mind_receipts_2014 (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  encounter_id uuid NOT NULL REFERENCES gm_combat.encounters(encounter_id) ON DELETE RESTRICT,
  request_id uuid NOT NULL,
  request_digest text NOT NULL CHECK (request_digest ~ '^sha256:[0-9a-f]{64}$'),
  result jsonb NOT NULL CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY(room_id,member_id,request_id)
);
ALTER TABLE gm_s02.monk_stillness_of_mind_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.monk_stillness_of_mind_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.monk_stillness_of_mind_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_monk_stillness_of_mind_v1(
  p_code text,
  p_invite text,
  p_request_id uuid,
  p_expected_encounter_revision bigint,
  p_expected_turn_revision bigint,
  p_condition_id text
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
  v_existing gm_s02.monk_stillness_of_mind_receipts_2014%ROWTYPE;
  v_condition_id text;
  v_condition_key text;
  v_condition_aliases text[];
  v_request_digest text;
  v_idempotency_key text;
  v_owner_digest text;
  v_old_role text;
  v_owner_result jsonb;
  v_encounter_revision bigint;
  v_turn_revision bigint;
  v_event_sequence integer;
  v_event_id uuid:=gen_random_uuid();
  v_operation_id uuid:=gen_random_uuid();
  v_command_id uuid:=gen_random_uuid();
  v_owner_request_id uuid:=gen_random_uuid();
  v_now timestamptz:=clock_timestamp();
  v_result jsonb;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR auth.uid() IS NULL THEN
    RAISE EXCEPTION 'S02_MONK_STILLNESS_AUTHENTICATED_USER_REQUIRED';
  END IF;
  IF p_request_id IS NULL
     OR p_expected_encounter_revision IS NULL OR p_expected_encounter_revision<1
     OR p_expected_turn_revision IS NULL OR p_expected_turn_revision<1
     OR lower(btrim(coalesce(p_condition_id,''))) NOT IN ('charmed','frightened') THEN
    RAISE EXCEPTION 'S02_MONK_STILLNESS_INPUT_INVALID';
  END IF;

  v_condition_id:=lower(btrim(p_condition_id));
  IF v_condition_id='charmed' THEN
    v_condition_aliases:=ARRAY['charmed','cezbedilme','cezbedilmis','cezbedilen'];
  ELSE
    v_condition_aliases:=ARRAY['frightened','korkma','korkmus','korkutulma','korkutulmus'];
  END IF;

  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_STILLNESS_ROOM_INVITE_INVALID');
  END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=gm_s02.uid();

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended(
    'gm_combat:monk-stillness:'||v_room.id::text||':'||p_request_id::text,0));

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
   ORDER BY updated_at DESC,created_at DESC,encounter_id
   LIMIT 1 FOR UPDATE;
  IF NOT FOUND OR coalesce(v_encounter.initiative_state->>'status','')<>'active' THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_STILLNESS_ACTIVE_ENCOUNTER_REQUIRED');
  END IF;

  v_request_digest:='sha256:'||encode(sha256(convert_to(jsonb_build_object(
    'encounter_id',v_encounter.encounter_id,
    'expected_encounter_revision',p_expected_encounter_revision,
    'expected_turn_revision',p_expected_turn_revision,
    'condition_id',v_condition_id,
    'feature','monk_stillness_of_mind'
  )::text,'UTF8')),'hex');

  SELECT * INTO v_existing
    FROM gm_s02.monk_stillness_of_mind_receipts_2014
   WHERE room_id=v_room.id AND member_id=v_member AND request_id=p_request_id
   FOR UPDATE;
  IF FOUND THEN
    IF v_existing.request_digest<>v_request_digest THEN
      RETURN jsonb_build_object('status','conflict','error_code','S02_MONK_STILLNESS_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN v_existing.result||jsonb_build_object('idempotent_replay',true);
  END IF;

  IF v_encounter.revision IS DISTINCT FROM p_expected_encounter_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_MONK_STILLNESS_ENCOUNTER_REVISION_MISMATCH');
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_STILLNESS_APPROVED_SHEET_REQUIRED');
  END IF;
  IF lower(translate(coalesce(v_binding.approved_sheet->>'class',''),'çğıöşü','cgiosu'))
       NOT IN ('monk','kesis','kesish') THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_STILLNESS_MONK_REQUIRED');
  END IF;
  IF coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$'
     OR (v_binding.approved_sheet->>'level')::integer NOT BETWEEN 7 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_STILLNESS_LEVEL_REQUIRED');
  END IF;

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
   FOR UPDATE;
  IF NOT FOUND OR v_turn.actor_id<>v_member::text
     OR v_turn.turn_id IS NULL
     OR v_turn.revision IS DISTINCT FROM p_expected_turn_revision
     OR coalesce(v_encounter.initiative_state->>'current_actor_id',
          v_encounter.initiative_state->'order'->v_turn.turn_index->>'actor_id')<>v_member::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_STILLNESS_NOT_CURRENT_TURN');
  END IF;
  IF v_turn.action_used THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_STILLNESS_ACTION_ALREADY_SPENT');
  END IF;

  SELECT * INTO v_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  IF NOT FOUND OR v_state.source_revision IS DISTINCT FROM v_binding.revision
     OR v_state.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_STILLNESS_COMBATANT_UNAVAILABLE');
  END IF;
  IF jsonb_typeof(coalesce(v_state.conditions,'[]'::jsonb)) IS DISTINCT FROM 'array' THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_STILLNESS_CONDITION_STATE_INVALID');
  END IF;
  IF EXISTS (
    SELECT 1
      FROM jsonb_array_elements(coalesce(v_state.conditions,'[]'::jsonb)) c(value)
     WHERE translate(lower(coalesce(
       c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'
     )),'çğıöşü','cgiosu')
       IN ('incapacitated','unconscious','paralyzed','petrified','stunned',
           'etkisiz','bilincsiz','felcli','sersemlemis')
  ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_STILLNESS_ACTOR_CANNOT_ACT');
  END IF;

  SELECT lower(btrim(coalesce(
      c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'
    )))
    INTO v_condition_key
    FROM jsonb_array_elements(coalesce(v_state.conditions,'[]'::jsonb)) c(value)
   WHERE translate(lower(btrim(coalesce(
      c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'
    ))),'çğıöşü','cgiosu')=ANY(v_condition_aliases)
   LIMIT 1;
  IF v_condition_key IS NULL OR v_condition_key='' THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_STILLNESS_NO_MATCHING_CONDITION');
  END IF;

  -- Combat Owner owns all condition changes and syncs combat, player and approved sheets.
  v_idempotency_key:='monk-stillness-of-mind:'||p_request_id::text||':'||v_condition_id;
  v_owner_digest:='sha256:'||encode(sha256(convert_to(
    v_idempotency_key||':'||v_condition_key,'UTF8'
  )),'hex');
  v_old_role:=current_setting('request.jwt.claim.role',true);
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_owner_result:=public.gm_v5_apply_combat_effects_v1(
    v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_encounter.created_by,
    v_command_id,v_operation_id,v_owner_request_id,
    v_idempotency_key,v_owner_digest,
    jsonb_build_array(jsonb_build_object(
      'type','condition_remove',
      'target_actor_id',v_member::text,
      'source_actor_id',v_member::text,
      'condition_id',v_condition_key
    ))
  );
  PERFORM set_config('request.jwt.claim.role',
    coalesce(nullif(v_old_role,''),'authenticated'),true);
  IF v_owner_result->>'status' NOT IN ('committed','duplicate') THEN
    RAISE EXCEPTION 'S02_MONK_STILLNESS_COMBAT_OWNER_FAILED: %',v_owner_result;
  END IF;

  v_encounter_revision:=coalesce(
    nullif(v_owner_result->>'resulting_revision','')::bigint,v_encounter.revision+1
  );
  UPDATE gm_combat.turn_economy
     SET action_used=true,revision=revision+1,updated_at=v_now
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND turn_id=v_turn.turn_id
     AND revision=p_expected_turn_revision AND action_used=false
   RETURNING revision INTO v_turn_revision;
  IF v_turn_revision IS NULL THEN
    RAISE EXCEPTION 'S02_MONK_STILLNESS_ACTION_COMMIT_CONFLICT';
  END IF;

  v_result:=jsonb_build_object(
    'status','committed',
    'feature_key','monk_stillness_of_mind',
    'feature_outcome','condition_ended',
    'condition_id',v_condition_id,
    'condition_value_removed',v_condition_key,
    'action_used',true,
    'ki_spent',0,
    'turn_id',v_turn.turn_id,
    'turn_revision',v_turn_revision,
    'encounter_revision',v_encounter_revision,
    'owner_result',v_owner_result
  );

  SELECT coalesce(max(sequence_no),0)+1 INTO v_event_sequence
    FROM gm_combat.domain_events
   WHERE aggregate_id=v_encounter.encounter_id
     AND aggregate_revision=v_encounter_revision;
  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES (
    v_event_id,v_operation_id,v_command_id,v_encounter.encounter_id,
    v_encounter.world_id,v_encounter.campaign_id,v_room.id,
    v_encounter_revision,v_event_sequence,'combat.class_feature.monk_stillness_of_mind.applied',
    v_result,'room'
  );
  INSERT INTO gm_combat.transactional_outbox(
    event_id,aggregate_id,world_id,campaign_id,room_id,aggregate_revision,topic,payload,status
  ) VALUES (
    v_event_id,v_encounter.encounter_id,v_encounter.world_id,v_encounter.campaign_id,
    v_room.id,v_encounter_revision,'combat.class_feature.monk_stillness_of_mind.applied',
    jsonb_build_object('event_id',v_event_id,'encounter_id',v_encounter.encounter_id,
      'aggregate_revision',v_encounter_revision,
      'event_type','combat.class_feature.monk_stillness_of_mind.applied','result',v_result),
    'pending'
  );

  INSERT INTO gm_s02.monk_stillness_of_mind_receipts_2014(
    room_id,member_id,encounter_id,request_id,request_digest,result
  ) VALUES (
    v_room.id,v_member,v_encounter.encounter_id,p_request_id,v_request_digest,v_result
  );
  RETURN v_result;
END;
$function$;

ALTER FUNCTION public.s02_monk_stillness_of_mind_v1(text,text,uuid,bigint,bigint,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_monk_stillness_of_mind_v1(text,text,uuid,bigint,bigint,text)
  FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_monk_stillness_of_mind_v1(text,text,uuid,bigint,bigint,text)
  TO authenticated;

COMMIT;
