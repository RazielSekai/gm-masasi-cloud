-- D&D 5e 2014 Dodge action: server-owned action cost and combatant-scoped duration.
BEGIN;

ALTER TABLE gm_combat.combatant_states
  ADD COLUMN IF NOT EXISTS dodge_active boolean NOT NULL DEFAULT false;
COMMENT ON COLUMN gm_combat.combatant_states.dodge_active IS
  'D&D 5e 2014 Dodge action remains active until this combatant next starts a turn, or the combatant becomes incapacitated / speed 0.';

CREATE TABLE IF NOT EXISTS gm_combat.dodge_action_receipts_2014 (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  member_id uuid NOT NULL,
  encounter_id uuid NOT NULL REFERENCES gm_combat.encounters(encounter_id) ON DELETE RESTRICT,
  request_id uuid NOT NULL,
  request_digest text NOT NULL CHECK (request_digest ~ '^sha256:[0-9a-f]{64}$'),
  result jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY(room_id,member_id,request_id)
);
ALTER TABLE gm_combat.dodge_action_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_combat.dodge_action_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_combat.dodge_action_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

-- Dodge belongs to the combatant, not to the currently-active turn row. Refresh it
-- only when that same combatant's next turn begins; intervening actors do not clear it.
CREATE OR REPLACE FUNCTION gm_combat.clear_dodge_on_turn_start_2014()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,gm_combat
AS $fn$
BEGIN
  IF NEW.turn_id IS DISTINCT FROM OLD.turn_id THEN
    UPDATE gm_combat.combatant_states
       SET dodge_active=false,state_revision=state_revision+1,updated_at=clock_timestamp()
     WHERE room_id=NEW.room_id AND encounter_id=NEW.encounter_id
       AND actor_id=NEW.actor_id AND dodge_active=true;
  END IF;
  RETURN NEW;
END;
$fn$;
ALTER FUNCTION gm_combat.clear_dodge_on_turn_start_2014() OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_combat.clear_dodge_on_turn_start_2014()
  FROM PUBLIC,anon,authenticated,service_role;
DROP TRIGGER IF EXISTS gm_combat_clear_dodge_on_turn_start_2014 ON gm_combat.turn_economy;
CREATE TRIGGER gm_combat_clear_dodge_on_turn_start_2014
AFTER UPDATE OF turn_id ON gm_combat.turn_economy
FOR EACH ROW WHEN (OLD.turn_id IS DISTINCT FROM NEW.turn_id)
EXECUTE FUNCTION gm_combat.clear_dodge_on_turn_start_2014();

-- The PHB 2014 Dodge benefits end immediately if the dodger becomes incapacitated
-- or has speed 0. Keep that lifecycle in the authoritative combatant state.
CREATE OR REPLACE FUNCTION gm_combat.cancel_dodge_when_disabled_2014()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,gm_combat
AS $fn$
BEGIN
  IF NEW.dodge_active AND (
    NEW.hit_points<=0 OR NEW.movement_speed_ft=0 OR EXISTS (
      SELECT 1
        FROM jsonb_array_elements(coalesce(NEW.conditions,'[]'::jsonb)) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
    )
  ) THEN
    UPDATE gm_combat.combatant_states
       SET dodge_active=false,state_revision=state_revision+1,updated_at=clock_timestamp()
     WHERE room_id=NEW.room_id AND encounter_id=NEW.encounter_id
       AND actor_id=NEW.actor_id AND dodge_active=true;
  END IF;
  RETURN NEW;
END;
$fn$;
ALTER FUNCTION gm_combat.cancel_dodge_when_disabled_2014() OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_combat.cancel_dodge_when_disabled_2014()
  FROM PUBLIC,anon,authenticated,service_role;
DROP TRIGGER IF EXISTS gm_combat_cancel_dodge_when_disabled_2014 ON gm_combat.combatant_states;
CREATE TRIGGER gm_combat_cancel_dodge_when_disabled_2014
AFTER UPDATE OF hit_points,conditions,movement_speed_ft ON gm_combat.combatant_states
FOR EACH ROW WHEN (NEW.dodge_active)
EXECUTE FUNCTION gm_combat.cancel_dodge_when_disabled_2014();

CREATE OR REPLACE FUNCTION public.s02_dodge_action_v1(
  p_code text,
  p_invite text,
  p_request_id uuid,
  p_expected_encounter_revision bigint,
  p_expected_turn_revision bigint
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $function$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_state gm_combat.combatant_states%ROWTYPE;
  v_existing gm_combat.dodge_action_receipts_2014%ROWTYPE;
  v_request_digest text;
  v_turn_revision bigint;
  v_encounter_revision bigint;
  v_event_id uuid:=gen_random_uuid();
  v_operation_id uuid:=gen_random_uuid();
  v_command_id uuid:=gen_random_uuid();
  v_result jsonb;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_DODGE_AUTHENTICATED_USER_REQUIRED';
  END IF;
  IF p_request_id IS NULL OR p_expected_encounter_revision IS NULL
     OR p_expected_encounter_revision<1 OR p_expected_turn_revision IS NULL
     OR p_expected_turn_revision<1 THEN
    RAISE EXCEPTION 'S02_DODGE_INPUT_INVALID';
  END IF;

  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_DODGE_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended(
    'gm_combat:dodge:'||v_room.id::text||':'||p_request_id::text,0));

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
   ORDER BY updated_at DESC,created_at DESC,encounter_id
   LIMIT 1 FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_DODGE_ACTIVE_ENCOUNTER_REQUIRED');
  END IF;

  v_request_digest:='sha256:'||encode(sha256(convert_to(jsonb_build_object(
    'encounter_id',v_encounter.encounter_id,
    'expected_encounter_revision',p_expected_encounter_revision,
    'expected_turn_revision',p_expected_turn_revision,
    'action','dodge'
  )::text,'UTF8')),'hex');
  SELECT * INTO v_existing FROM gm_combat.dodge_action_receipts_2014
   WHERE room_id=v_room.id AND member_id=v_member AND request_id=p_request_id FOR UPDATE;
  IF FOUND THEN
    IF v_existing.request_digest<>v_request_digest THEN
      RETURN jsonb_build_object('status','conflict','error_code','S02_DODGE_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN v_existing.result||jsonb_build_object('idempotent_replay',true);
  END IF;

  IF v_encounter.revision<>p_expected_encounter_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_DODGE_ENCOUNTER_REVISION_MISMATCH');
  END IF;

  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id FOR UPDATE;
  IF NOT FOUND OR v_turn.actor_id<>v_member::text
     OR v_turn.revision<>p_expected_turn_revision
     OR coalesce(v_encounter.initiative_state->>'current_actor_id',
          v_encounter.initiative_state->'order'->v_turn.turn_index->>'actor_id')<>v_member::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_DODGE_NOT_CURRENT_TURN');
  END IF;
  IF v_turn.action_used THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_DODGE_ACTION_ALREADY_SPENT');
  END IF;

  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text FOR UPDATE;
  IF NOT FOUND OR v_state.actor_type<>'player' THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_DODGE_PLAYER_COMBATANT_REQUIRED');
  END IF;
  IF v_state.hit_points<=0 OR v_state.movement_speed_ft<=0 OR EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_state.conditions,'[]'::jsonb)) c(value)
     WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
       IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
  ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_DODGE_INCAPACITATED_OR_SPEED_ZERO');
  END IF;
  IF v_state.dodge_active THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_DODGE_ALREADY_ACTIVE');
  END IF;

  UPDATE gm_combat.combatant_states
     SET dodge_active=true,state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;
  UPDATE gm_combat.turn_economy
     SET action_used=true,revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
   RETURNING revision INTO v_turn_revision;

  v_encounter_revision:=v_encounter.revision+1;
  UPDATE gm_combat.encounters
     SET revision=v_encounter_revision,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id;

  v_result:=jsonb_build_object(
    'status','committed','feature','dodge','action','dodge',
    'request_id',p_request_id,'actor_id',v_member,
    'action_used',true,'dodge_active',true,
    'duration','until_start_of_actor_next_turn',
    'turn_revision',v_turn_revision,'encounter_revision',v_encounter_revision,
    'idempotent_replay',false
  );
  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES (
    v_event_id,v_operation_id,v_command_id,v_encounter.encounter_id,
    v_encounter.world_id,v_encounter.campaign_id,v_room.id,
    v_encounter_revision,1,'combat.dodge_action.started',v_result,'room'
  );
  INSERT INTO gm_combat.transactional_outbox(
    event_id,aggregate_id,world_id,campaign_id,room_id,aggregate_revision,topic,payload,status
  ) VALUES (
    v_event_id,v_encounter.encounter_id,v_encounter.world_id,v_encounter.campaign_id,
    v_room.id,v_encounter_revision,'combat.dodge_action.started',
    jsonb_build_object('event_id',v_event_id,'encounter_id',v_encounter.encounter_id,
      'aggregate_revision',v_encounter_revision,'event_type','combat.dodge_action.started','feature',v_result),
    'pending'
  );
  INSERT INTO gm_combat.dodge_action_receipts_2014(room_id,member_id,encounter_id,request_id,request_digest,result)
  VALUES(v_room.id,v_member,v_encounter.encounter_id,p_request_id,v_request_digest,v_result);
  RETURN v_result;
END;
$function$;

ALTER FUNCTION public.s02_dodge_action_v1(text,text,uuid,bigint,bigint) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_dodge_action_v1(text,text,uuid,bigint,bigint)
  FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_dodge_action_v1(text,text,uuid,bigint,bigint)
  TO authenticated;

-- Read-model field: the client can display authoritative Dodge state after reconnect.
DO $patch_player_turn_state_dodge$
DECLARE
  v_definition text;
  v_old text:=E'''action_used'',v_turn.action_used,';
  v_new text:=E'''action_used'',v_turn.action_used,\n'
    ||E'    ''dodge_active'',coalesce(v_state.dodge_active,false),';
BEGIN
  v_definition:=replace(pg_get_functiondef(
    'public.s02_get_player_turn_state_v1(text,text)'::regprocedure
  ),E'\r','');
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_DODGE_TURN_STATE_PATCH_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_player_turn_state_dodge$;

NOTIFY pgrst,'reload schema';
COMMIT;
