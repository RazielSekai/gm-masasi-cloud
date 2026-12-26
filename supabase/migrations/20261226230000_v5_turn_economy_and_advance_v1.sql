-- V5: authoritative per-turn action budget and GM-controlled turn advance.
-- The first supported player combat action (main-hand weapon attack) consumes
-- the single Attack action. Bonus actions/reactions are tracked but not yet
-- granted to unsupported UI actions. Movement remains disabled until the map owner.
BEGIN;

CREATE TABLE IF NOT EXISTS gm_combat.turn_economy (
  encounter_id uuid PRIMARY KEY REFERENCES gm_combat.encounters(encounter_id) ON DELETE RESTRICT,
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  turn_id uuid NOT NULL DEFAULT gen_random_uuid(),
  round_no integer NOT NULL CHECK (round_no>=1),
  turn_index integer NOT NULL CHECK (turn_index>=0),
  actor_id text NOT NULL CHECK (length(actor_id) BETWEEN 1 AND 100),
  action_used boolean NOT NULL DEFAULT false,
  bonus_action_used boolean NOT NULL DEFAULT false,
  reaction_used boolean NOT NULL DEFAULT false,
  movement_remaining_ft integer NOT NULL DEFAULT 0 CHECK (movement_remaining_ft>=0),
  revision bigint NOT NULL DEFAULT 1 CHECK (revision>=1),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

ALTER TABLE gm_combat.turn_economy OWNER TO postgres;
REVOKE ALL ON TABLE gm_combat.turn_economy FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE gm_combat.turn_economy ENABLE ROW LEVEL SECURITY;

CREATE INDEX IF NOT EXISTS gm_combat_turn_economy_room_idx
  ON gm_combat.turn_economy(room_id,encounter_id,actor_id);

CREATE OR REPLACE FUNCTION gm_combat.seed_turn_economy_v1()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,gm_combat
AS $fn$
DECLARE
  v_order jsonb;
  v_actor_id text;
  v_round integer;
  v_turn_index integer;
BEGIN
  IF NEW.status<>'active' OR coalesce(NEW.initiative_state->>'status','')<>'active' THEN
    RETURN NEW;
  END IF;
  IF TG_OP='UPDATE' AND OLD.status='active' THEN RETURN NEW; END IF;
  IF EXISTS (SELECT 1 FROM gm_combat.turn_economy WHERE encounter_id=NEW.encounter_id) THEN
    RETURN NEW;
  END IF;

  v_order:=NEW.initiative_state->'order';
  IF jsonb_typeof(v_order) IS DISTINCT FROM 'array' OR jsonb_array_length(v_order)<1 THEN
    RAISE EXCEPTION 'V5_TURN_ECONOMY_INITIATIVE_ORDER_INVALID';
  END IF;
  v_round:=coalesce(nullif(NEW.initiative_state->>'round','')::integer,1);
  v_turn_index:=coalesce(nullif(NEW.initiative_state->>'turn_index','')::integer,0);
  v_actor_id:=coalesce(
    nullif(NEW.initiative_state->>'current_actor_id',''),
    v_order->v_turn_index->>'actor_id'
  );
  IF v_actor_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(v_order) entry(value)
     WHERE entry.value->>'actor_id'=v_actor_id
  ) THEN
    RAISE EXCEPTION 'V5_TURN_ECONOMY_CURRENT_ACTOR_INVALID';
  END IF;

  INSERT INTO gm_combat.turn_economy(
    encounter_id,room_id,round_no,turn_index,actor_id,
    action_used,bonus_action_used,reaction_used,movement_remaining_ft
  ) VALUES (
    NEW.encounter_id,NEW.room_id,v_round,v_turn_index,v_actor_id,
    false,false,false,0
  );
  RETURN NEW;
END;
$fn$;

ALTER FUNCTION gm_combat.seed_turn_economy_v1() OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_combat.seed_turn_economy_v1() FROM PUBLIC,anon,authenticated,service_role;

DROP TRIGGER IF EXISTS seed_turn_economy_after_initiative_v1 ON gm_combat.encounters;
CREATE TRIGGER seed_turn_economy_after_initiative_v1
AFTER INSERT OR UPDATE OF status,initiative_state ON gm_combat.encounters
FOR EACH ROW EXECUTE FUNCTION gm_combat.seed_turn_economy_v1();

-- Backfill an encounter that was already active when this additive migration installs.
INSERT INTO gm_combat.turn_economy(
  encounter_id,room_id,round_no,turn_index,actor_id,
  action_used,bonus_action_used,reaction_used,movement_remaining_ft
)
SELECT e.encounter_id,e.room_id,
  coalesce(nullif(e.initiative_state->>'round','')::integer,1),
  coalesce(nullif(e.initiative_state->>'turn_index','')::integer,0),
  coalesce(nullif(e.initiative_state->>'current_actor_id',''),
    e.initiative_state->'order'->0->>'actor_id'),
  false,false,false,0
FROM gm_combat.encounters e
WHERE e.status='active' AND e.initiative_state->>'status'='active'
  AND jsonb_typeof(e.initiative_state->'order')='array'
  AND jsonb_array_length(e.initiative_state->'order')>0
ON CONFLICT(encounter_id) DO NOTHING;

-- Consuming an S-02 weapon receipt consumes the one Attack action for this turn.
-- This BEFORE trigger runs in the same transaction as the Combat Owner HP commit.
CREATE OR REPLACE FUNCTION gm_combat.consume_attack_action_before_receipt_apply_v1()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,gm_combat
AS $fn$
DECLARE
  v_encounter_id uuid;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_current_actor text;
BEGIN
  IF OLD.v5_combat_applied_at IS NOT NULL OR NEW.v5_combat_applied_at IS NULL THEN
    RETURN NEW;
  END IF;
  IF coalesce(NEW.result->>'roll_kind','')<>'weapon_attack'
     OR coalesce(NEW.result->>'encounter_id','') !~* '^[0-9a-f-]{36}$' THEN
    RAISE EXCEPTION 'V5_ATTACK_ACTION_RECEIPT_INVALID';
  END IF;
  v_encounter_id:=(NEW.result->>'encounter_id')::uuid;

  SELECT actor_id,round_no,turn_index,action_used
    INTO v_turn.actor_id,v_turn.round_no,v_turn.turn_index,v_turn.action_used
    FROM gm_combat.turn_economy
   WHERE encounter_id=v_encounter_id AND room_id=NEW.room_id
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'V5_TURN_ECONOMY_NOT_INITIALIZED'; END IF;

  SELECT initiative_state->>'current_actor_id'
    INTO v_current_actor
    FROM gm_combat.encounters
   WHERE encounter_id=v_encounter_id AND room_id=NEW.room_id AND status='active'
   FOR UPDATE;
  IF v_current_actor IS DISTINCT FROM NEW.member_id::text
     OR v_turn.actor_id IS DISTINCT FROM NEW.member_id::text THEN
    RAISE EXCEPTION 'V5_ATTACK_ACTION_NOT_CURRENT_ACTOR';
  END IF;
  IF v_turn.action_used THEN
    RAISE EXCEPTION 'V5_ATTACK_ACTION_ALREADY_USED';
  END IF;

  UPDATE gm_combat.turn_economy
     SET action_used=true,revision=revision+1,updated_at=clock_timestamp()
   WHERE encounter_id=v_encounter_id AND room_id=NEW.room_id;
  RETURN NEW;
END;
$fn$;

ALTER FUNCTION gm_combat.consume_attack_action_before_receipt_apply_v1() OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_combat.consume_attack_action_before_receipt_apply_v1() FROM PUBLIC,anon,authenticated,service_role;

DROP TRIGGER IF EXISTS consume_attack_action_before_receipt_apply_v1 ON gm_s02.receipts;
CREATE TRIGGER consume_attack_action_before_receipt_apply_v1
BEFORE UPDATE OF v5_combat_applied_at ON gm_s02.receipts
FOR EACH ROW EXECUTE FUNCTION gm_combat.consume_attack_action_before_receipt_apply_v1();

CREATE OR REPLACE FUNCTION public.gm_v5_advance_turn_v1(
  p_room_id uuid,
  p_world_id uuid,
  p_campaign_id uuid,
  p_encounter_id uuid,
  p_expected_revision bigint,
  p_gm_user_id uuid,
  p_command_id uuid,
  p_operation_id uuid,
  p_request_id uuid,
  p_idempotency_key text,
  p_request_digest text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat
AS $fn$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_existing gm_combat.owner_command_receipts%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_order jsonb;
  v_order_count integer;
  v_next_index integer;
  v_next_actor text;
  v_next_round integer;
  v_next_turn_id uuid:=gen_random_uuid();
  v_new_revision bigint;
  v_event_id uuid:=gen_random_uuid();
  v_result_id uuid:=gen_random_uuid();
  v_receipt jsonb;
  v_now timestamptz:=clock_timestamp();
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_TURN_ADVANCE_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL
     OR p_encounter_id IS NULL OR p_expected_revision IS NULL OR p_expected_revision<1
     OR p_gm_user_id IS NULL OR p_command_id IS NULL OR p_operation_id IS NULL
     OR p_request_id IS NULL OR p_idempotency_key IS NULL
     OR length(p_idempotency_key) NOT BETWEEN 8 AND 180
     OR p_request_digest IS NULL OR p_request_digest !~ '^sha256:[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'V5_TURN_ADVANCE_INPUT_INVALID';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||p_room_id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended(
    'gm_combat:turn-advance:'||p_room_id::text||':'||p_idempotency_key,0));

  SELECT * INTO v_existing FROM gm_combat.owner_command_receipts
   WHERE room_id=p_room_id AND idempotency_key=p_idempotency_key
   FOR UPDATE;
  IF FOUND THEN
    IF v_existing.command_id<>p_command_id OR v_existing.request_digest<>p_request_digest THEN
      RETURN jsonb_build_object('status','conflict','error_code','V5_TURN_ADVANCE_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN jsonb_build_object(
      'contract_version','GM_OWNER_RESULT_V1','status','duplicate',
      'request_id',p_request_id,'original_request_id',v_existing.request_id,
      'command_id',v_existing.command_id,'operation_id',v_existing.operation_id,
      'result_id',v_existing.result_id,'resulting_revision',v_existing.resulting_revision,
      'receipt',v_existing.receipt,
      'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
        'action','do_not_retry','retry_after_ms',null)
    );
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id
     AND world_id=p_world_id AND campaign_id=p_campaign_id
   FOR UPDATE;
  IF NOT FOUND OR v_encounter.created_by IS DISTINCT FROM p_gm_user_id
     OR v_encounter.status IS DISTINCT FROM 'active'
     OR v_encounter.revision IS DISTINCT FROM p_expected_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_TURN_ADVANCE_ENCOUNTER_REVISION_OR_GM_MISMATCH');
  END IF;

  v_order:=v_encounter.initiative_state->'order';
  IF jsonb_typeof(v_order) IS DISTINCT FROM 'array' OR jsonb_array_length(v_order)<1 THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_TURN_ADVANCE_ORDER_INVALID');
  END IF;
  v_order_count:=jsonb_array_length(v_order);

  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id
   FOR UPDATE;
  IF NOT FOUND
     OR v_turn.actor_id IS DISTINCT FROM v_encounter.initiative_state->>'current_actor_id'
     OR v_turn.round_no IS DISTINCT FROM coalesce((v_encounter.initiative_state->>'round')::integer,1)
     OR v_turn.turn_index IS DISTINCT FROM coalesce((v_encounter.initiative_state->>'turn_index')::integer,0) THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_TURN_ADVANCE_ECONOMY_STATE_MISMATCH');
  END IF;

  v_next_index:=v_turn.turn_index+1;
  v_next_round:=v_turn.round_no;
  IF v_next_index>=v_order_count THEN
    v_next_index:=0;
    v_next_round:=v_next_round+1;
  END IF;
  v_next_actor:=v_order->v_next_index->>'actor_id';
  IF v_next_actor IS NULL OR NOT EXISTS (
    SELECT 1 FROM gm_combat.combatant_states
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_next_actor
  ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_TURN_ADVANCE_NEXT_ACTOR_INVALID');
  END IF;

  v_new_revision:=v_encounter.revision+1;
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(
       jsonb_set(
         jsonb_set(initiative_state,'{round}',to_jsonb(v_next_round),true),
         '{turn_index}',to_jsonb(v_next_index),true
       ),
       '{current_actor_id}',to_jsonb(v_next_actor),true
     ),
     revision=v_new_revision,updated_at=v_now
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id;

  UPDATE gm_combat.turn_economy
     SET turn_id=v_next_turn_id,round_no=v_next_round,turn_index=v_next_index,
         actor_id=v_next_actor,action_used=false,bonus_action_used=false,
         reaction_used=false,movement_remaining_ft=0,
         revision=revision+1,updated_at=v_now
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id;

  v_receipt:=jsonb_build_object(
    'encounter_id',p_encounter_id,'previous_actor_id',v_turn.actor_id,
    'current_actor_id',v_next_actor,'round',v_next_round,'turn_index',v_next_index,
    'turn_id',v_next_turn_id,'resulting_revision',v_new_revision,'status','committed'
  );

  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES (
    v_event_id,p_operation_id,p_command_id,p_encounter_id,p_world_id,p_campaign_id,p_room_id,
    v_new_revision,1,'combat.turn_advanced',v_receipt,'room'
  );
  INSERT INTO gm_combat.transactional_outbox(
    event_id,aggregate_id,world_id,campaign_id,room_id,aggregate_revision,topic,payload,status
  ) VALUES (
    v_event_id,p_encounter_id,p_world_id,p_campaign_id,p_room_id,v_new_revision,
    'combat.turn_advanced',jsonb_build_object('event_id',v_event_id,'encounter_id',p_encounter_id,
      'aggregate_revision',v_new_revision,'event_type','combat.turn_advanced',
      'turn',v_receipt),'pending'
  );
  INSERT INTO gm_combat.owner_command_receipts(
    command_id,operation_id,room_id,world_id,campaign_id,request_id,
    idempotency_key,request_digest,status,result_id,resulting_revision,
    committed_event_ids,receipt
  ) VALUES (
    p_command_id,p_operation_id,p_room_id,p_world_id,p_campaign_id,p_request_id,
    p_idempotency_key,p_request_digest,'committed',v_result_id,v_new_revision,
    ARRAY[v_event_id],v_receipt
  );

  RETURN jsonb_build_object(
    'contract_version','GM_OWNER_RESULT_V1','status','committed',
    'request_id',p_request_id,'command_id',p_command_id,'operation_id',p_operation_id,
    'result_id',v_result_id,'resulting_revision',v_new_revision,
    'committed_event_ids',jsonb_build_array(v_event_id),'receipt',v_receipt,
    'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
      'action','do_not_retry','retry_after_ms',null),'completed_at',v_now
  );
END;
$fn$;

ALTER FUNCTION public.gm_v5_advance_turn_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_advance_turn_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_advance_turn_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text) TO service_role;

NOTIFY pgrst,'reload schema';
COMMIT;
