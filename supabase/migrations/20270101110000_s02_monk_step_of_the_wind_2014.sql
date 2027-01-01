-- D&D 5e 2014 Monk: Step of the Wind.
-- Dash/Disengage, Ki expenditure and doubled jump distance are one authenticated,
-- idempotent server transaction. Existing movement/OA owners consume disengage_active.
BEGIN;

ALTER TABLE gm_combat.turn_economy
  ADD COLUMN IF NOT EXISTS step_of_the_wind_used boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS jump_distance_multiplier smallint NOT NULL DEFAULT 1;

ALTER TABLE gm_combat.turn_economy
  DROP CONSTRAINT IF EXISTS turn_economy_jump_distance_multiplier_check;
ALTER TABLE gm_combat.turn_economy
  ADD CONSTRAINT turn_economy_jump_distance_multiplier_check
  CHECK (jump_distance_multiplier IN (1,2));

CREATE TABLE IF NOT EXISTS gm_s02.monk_step_of_the_wind_receipts_2014 (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  encounter_id uuid NOT NULL REFERENCES gm_combat.encounters(encounter_id) ON DELETE RESTRICT,
  request_id uuid NOT NULL,
  request_digest text NOT NULL CHECK (request_digest ~ '^sha256:[0-9a-f]{64}$'),
  result jsonb NOT NULL CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY(room_id,member_id,request_id)
);
ALTER TABLE gm_s02.monk_step_of_the_wind_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.monk_step_of_the_wind_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.monk_step_of_the_wind_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_monk_step_of_the_wind_v1(
  p_code text,
  p_invite text,
  p_request_id uuid,
  p_expected_encounter_revision bigint,
  p_expected_turn_revision bigint,
  p_option text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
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
  v_existing gm_s02.monk_step_of_the_wind_receipts_2014%ROWTYPE;
  v_character jsonb;
  v_ki_sheet jsonb;
  v_class text;
  v_level integer;
  v_initial_ki integer;
  v_new_uses integer;
  v_strength integer;
  v_strength_mod integer;
  v_bonus_ft integer;
  v_long_running integer;
  v_long_standing integer;
  v_high_running integer;
  v_high_standing integer;
  v_turn_revision bigint;
  v_encounter_revision bigint;
  v_request_digest text;
  v_event_id uuid:=gen_random_uuid();
  v_operation_id uuid:=gen_random_uuid();
  v_command_id uuid:=gen_random_uuid();
  v_result jsonb;
  v_now timestamptz:=clock_timestamp();
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_MONK_STEP_WIND_AUTHENTICATED_USER_REQUIRED';
  END IF;
  IF p_request_id IS NULL OR p_expected_encounter_revision IS NULL
     OR p_expected_encounter_revision<1 OR p_expected_turn_revision IS NULL
     OR p_expected_turn_revision<1 OR p_option NOT IN ('dash','disengage') THEN
    RAISE EXCEPTION 'S02_MONK_STEP_WIND_INPUT_INVALID';
  END IF;

  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=gm_s02.uid();

  PERFORM pg_advisory_xact_lock(hashtextextended(
    'gm_combat:room:'||v_room.id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended(
    'gm_combat:monk-step-wind:'||v_room.id::text||':'||p_request_id::text,0));

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
   ORDER BY updated_at DESC,created_at DESC,encounter_id
   LIMIT 1 FOR UPDATE;
  IF NOT FOUND OR coalesce(v_encounter.initiative_state->>'status','')<>'active' THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_MONK_STEP_WIND_ACTIVE_ENCOUNTER_REQUIRED');
  END IF;

  v_request_digest:='sha256:'||encode(sha256(convert_to(jsonb_build_object(
    'encounter_id',v_encounter.encounter_id,
    'expected_encounter_revision',p_expected_encounter_revision,
    'expected_turn_revision',p_expected_turn_revision,
    'option',p_option,'feature','monk_step_of_the_wind_2014'
  )::text,'UTF8')),'hex');

  SELECT * INTO v_existing
    FROM gm_s02.monk_step_of_the_wind_receipts_2014
   WHERE room_id=v_room.id AND member_id=v_member AND request_id=p_request_id
   FOR UPDATE;
  IF FOUND THEN
    IF v_existing.request_digest<>v_request_digest THEN
      RETURN jsonb_build_object('status','conflict',
        'error_code','S02_MONK_STEP_WIND_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN v_existing.result||jsonb_build_object('idempotent_replay',true);
  END IF;

  IF v_encounter.revision<>p_expected_encounter_revision THEN
    RETURN jsonb_build_object('status','conflict',
      'error_code','S02_MONK_STEP_WIND_ENCOUNTER_REVISION_MISMATCH');
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_MONK_STEP_WIND_APPROVED_SHEET_REQUIRED');
  END IF;

  v_class:=lower(translate(coalesce(v_binding.approved_sheet->>'class',''),'çğıöşü','cgiosu'));
  IF v_class NOT IN ('monk','kesis') THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_MONK_STEP_WIND_MONK_REQUIRED');
  END IF;
  IF coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_MONK_STEP_WIND_LEVEL_INVALID');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 2 AND 20 THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_MONK_STEP_WIND_LEVEL_TOO_LOW');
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
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_MONK_STEP_WIND_NOT_CURRENT_TURN');
  END IF;
  IF v_turn.bonus_action_used OR v_turn.step_of_the_wind_used THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_MONK_STEP_WIND_BONUS_ACTION_ALREADY_SPENT');
  END IF;

  SELECT * INTO v_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR v_state.actor_type<>'player'
     OR v_state.source_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','conflict',
      'error_code','S02_MONK_STEP_WIND_CHARACTER_REVISION_CHANGED');
  END IF;
  IF v_state.hit_points<=0 OR EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_state.conditions,'[]'::jsonb)) c(value)
     WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
       IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
  ) THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_MONK_STEP_WIND_ACTOR_CANNOT_ACT');
  END IF;

  v_ki_sheet:=coalesce(v_binding.approved_sheet->'classResources'->'monk.ki','{}'::jsonb);
  v_initial_ki:=v_level;
  IF coalesce(v_ki_sheet->>'current','') ~ '^[0-9]{1,2}$' THEN
    v_initial_ki:=(v_ki_sheet->>'current')::integer;
  END IF;
  IF v_initial_ki NOT BETWEEN 0 AND v_level THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_MONK_STEP_WIND_KI_SHEET_INVALID');
  END IF;

  INSERT INTO gm_s02.class_feature_resources(
    room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,source_revision
  ) VALUES(
    v_room.id,v_member,'monk_ki',v_level,v_initial_ki,'short_or_long_rest',v_binding.revision
  )
  ON CONFLICT(room_id,member_id,feature_key) DO UPDATE
    SET maximum_uses=EXCLUDED.maximum_uses,
        uses_remaining=least(gm_s02.class_feature_resources.uses_remaining,EXCLUDED.maximum_uses),
        reset_kind='short_or_long_rest',source_revision=EXCLUDED.source_revision,
        updated_at=clock_timestamp()
  RETURNING * INTO v_resource;

  IF v_resource.source_revision IS DISTINCT FROM v_binding.revision
     OR v_resource.maximum_uses IS DISTINCT FROM v_level
     OR v_resource.reset_kind IS DISTINCT FROM 'short_or_long_rest' THEN
    RETURN jsonb_build_object('status','conflict',
      'error_code','S02_MONK_STEP_WIND_KI_RESOURCE_INVALID');
  END IF;
  IF v_resource.uses_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_MONK_STEP_WIND_NO_KI_REMAINING');
  END IF;

  v_new_uses:=v_resource.uses_remaining-1;
  v_strength:=coalesce(nullif(v_state.ability_scores->>'str','')::integer,10);
  IF v_strength NOT BETWEEN 1 AND 30 THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_MONK_STEP_WIND_STRENGTH_INVALID');
  END IF;
  v_strength_mod:=floor((v_strength-10)/2.0)::integer;
  v_bonus_ft:=v_state.movement_speed_ft;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_state.conditions,'[]'::jsonb)) c(value)
     WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
       IN ('grappled','restrained')
  ) THEN
    v_bonus_ft:=0;
  END IF;

  -- PHB 2014 jump limits: long jump = STR score; high jump = 3 + STR modifier.
  -- A standing jump is half the running-start distance. Step of the Wind doubles each.
  v_long_running:=v_strength*2;
  v_long_standing:=floor(v_strength/2.0)::integer*2;
  v_high_running:=greatest(0,3+v_strength_mod)*2;
  v_high_standing:=floor(greatest(0,3+v_strength_mod)/2.0)::integer*2;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=v_new_uses,updated_at=v_now
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';

  UPDATE gm_combat.turn_economy
     SET bonus_action_used=true,
         step_of_the_wind_used=true,
         jump_distance_multiplier=2,
         disengage_active=disengage_active OR (p_option='disengage'),
         dash_movement_ft=dash_movement_ft+CASE WHEN p_option='dash' THEN v_bonus_ft ELSE 0 END,
         movement_remaining_ft=movement_remaining_ft+CASE WHEN p_option='dash' THEN v_bonus_ft ELSE 0 END,
         revision=revision+1,updated_at=v_now
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND turn_id=v_turn.turn_id
     AND bonus_action_used=false
   RETURNING revision INTO v_turn_revision;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'S02_MONK_STEP_WIND_BONUS_ACTION_ATOMIC_SPEND_FAILED';
  END IF;

  SELECT character INTO v_character
    FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player'
   FOR UPDATE;
  IF v_character IS NULL THEN
    RAISE EXCEPTION 'S02_MONK_STEP_WIND_PLAYER_CHARACTER_MISSING';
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

  UPDATE gm_s02.bindings
     SET approved_sheet=jsonb_set(
       coalesce(approved_sheet,'{}'::jsonb),'{classResources}',
       coalesce(approved_sheet->'classResources','{}'::jsonb)
         ||jsonb_build_object('monk.ki',jsonb_build_object(
           'max',v_level,'current',v_new_uses,'recharge','short_or_long_rest'
         )),true
     )
   WHERE room_id=v_room.id AND member_id=v_member AND user_id=v_user
     AND approved_revision=revision;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'S02_MONK_STEP_WIND_APPROVAL_SYNC_FAILED';
  END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       jsonb_set(
         coalesce(resource_snapshot,'{}'::jsonb),'{monk_ki}',
         jsonb_build_object('current',v_new_uses,'maximum',v_level,
           'recharge','short_or_long_rest','last_spent_turn_id',v_turn.turn_id),true
       ),'{monk_step_of_the_wind}',
       jsonb_build_object('used',true,'option',p_option,'jump_distance_multiplier',2,
         'turn_id',v_turn.turn_id),true
     ),
     state_revision=state_revision+1,updated_at=v_now
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'S02_MONK_STEP_WIND_COMBATANT_RESOURCE_SYNC_FAILED';
  END IF;

  v_encounter_revision:=v_encounter.revision+1;
  UPDATE gm_combat.encounters
     SET revision=v_encounter_revision,updated_at=v_now
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id;

  v_result:=jsonb_build_object(
    'status','committed','feature_key','monk_step_of_the_wind',
    'feature_outcome',p_option,'option',p_option,'request_id',p_request_id,
    'actor_id',v_member,'ki_spent',1,'ki_remaining',v_new_uses,'ki_maximum',v_level,
    'bonus_action_used',true,'step_of_the_wind_used',true,
    'disengage_active',p_option='disengage' OR v_turn.disengage_active,
    'dash_movement_ft',v_turn.dash_movement_ft+CASE WHEN p_option='dash' THEN v_bonus_ft ELSE 0 END,
    'movement_remaining_ft',v_turn.movement_remaining_ft+CASE WHEN p_option='dash' THEN v_bonus_ft ELSE 0 END,
    'jump_distance_multiplier',2,
    'jump_long_running_start_ft',v_long_running,
    'jump_long_standing_ft',v_long_standing,
    'jump_high_running_start_ft',v_high_running,
    'jump_high_standing_ft',v_high_standing,
    'turn_id',v_turn.turn_id,'turn_revision',v_turn_revision,
    'encounter_revision',v_encounter_revision,'idempotent_replay',false
  );

  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES(
    v_event_id,v_operation_id,v_command_id,v_encounter.encounter_id,
    v_encounter.world_id,v_encounter.campaign_id,v_room.id,
    v_encounter_revision,1,'combat.class_feature.monk_step_of_the_wind.applied',v_result,'room'
  );
  INSERT INTO gm_combat.transactional_outbox(
    event_id,aggregate_id,world_id,campaign_id,room_id,aggregate_revision,topic,payload,status
  ) VALUES(
    v_event_id,v_encounter.encounter_id,v_encounter.world_id,v_encounter.campaign_id,v_room.id,
    v_encounter_revision,'combat.class_feature.monk_step_of_the_wind.applied',
    jsonb_build_object('event_id',v_event_id,'encounter_id',v_encounter.encounter_id,
      'aggregate_revision',v_encounter_revision,
      'event_type','combat.class_feature.monk_step_of_the_wind.applied','result',v_result),
    'pending'
  );

  INSERT INTO gm_s02.monk_step_of_the_wind_receipts_2014(
    room_id,member_id,encounter_id,request_id,request_digest,result
  ) VALUES(v_room.id,v_member,v_encounter.encounter_id,p_request_id,v_request_digest,v_result);

  RETURN v_result;
END;
$function$;

ALTER FUNCTION public.s02_monk_step_of_the_wind_v1(text,text,uuid,bigint,bigint,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_monk_step_of_the_wind_v1(text,text,uuid,bigint,bigint,text)
  FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_monk_step_of_the_wind_v1(text,text,uuid,bigint,bigint,text)
  TO authenticated;

-- Reset the Monk feature and jump-distance multiplier when the next creature's turn starts.
DO $patch_step_of_the_wind_advance$
DECLARE
  v_definition text;
  v_old text:=E'         cunning_action_used=false,dash_movement_ft=0,diagonal_steps_used=0,\n         disengage_active=false,revision=revision+1,updated_at=v_now';
  v_new text:=E'         cunning_action_used=false,dash_movement_ft=0,diagonal_steps_used=0,\n'
    ||E'         disengage_active=false,step_of_the_wind_used=false,jump_distance_multiplier=1,\n'
    ||E'         revision=revision+1,updated_at=v_now';
BEGIN
  SELECT pg_get_functiondef(
    'public.gm_v5_advance_turn_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text)'::regprocedure
  ) INTO v_definition;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_STEP_WIND_ADVANCE_RESET_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_step_of_the_wind_advance$;

-- Extend the own-turn read model; no other combatant's jump/resource state is exposed.
DO $patch_step_of_the_wind_turn_state$
DECLARE
  v_definition text;
  v_old text:=E'    ''cunning_action_used'',v_turn.cunning_action_used,\n    ''disengage_active'',v_turn.disengage_active,\n';
  v_new text:=E'    ''cunning_action_used'',v_turn.cunning_action_used,\n'
    ||E'    ''disengage_active'',v_turn.disengage_active,\n'
    ||E'    ''step_of_the_wind_used'',v_turn.step_of_the_wind_used,\n'
    ||E'    ''jump_distance_multiplier'',v_turn.jump_distance_multiplier,\n'
    ||E'    ''jump_long_running_start_ft'',coalesce(nullif(v_state.ability_scores->>''str'','''')::integer,10)*v_turn.jump_distance_multiplier,\n'
    ||E'    ''jump_long_standing_ft'',floor(coalesce(nullif(v_state.ability_scores->>''str'','''')::integer,10)/2.0)::integer*v_turn.jump_distance_multiplier,\n'
    ||E'    ''jump_high_running_start_ft'',greatest(0,3+floor((coalesce(nullif(v_state.ability_scores->>''str'','''')::integer,10)-10)/2.0)::integer)*v_turn.jump_distance_multiplier,\n'
    ||E'    ''jump_high_standing_ft'',floor(greatest(0,3+floor((coalesce(nullif(v_state.ability_scores->>''str'','''')::integer,10)-10)/2.0)::integer)/2.0)::integer*v_turn.jump_distance_multiplier,\n';
BEGIN
  SELECT pg_get_functiondef(
    'public.s02_get_player_turn_state_v1(text,text)'::regprocedure
  ) INTO v_definition;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_STEP_WIND_TURN_STATE_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_step_of_the_wind_turn_state$;

NOTIFY pgrst,'reload schema';
COMMIT;
